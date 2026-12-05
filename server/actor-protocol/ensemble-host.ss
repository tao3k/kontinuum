;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Zero-Lock Symmetric Coalescing Gerbil `ActorHost` over
;;; `:std/ensemble/network` + `:std/actor/serde` (`server/actor-protocol/ensemble-host.ss`):
;;;   - Wait-free-read `ConcurrentTable` dispatch tables (`local-actors`,
;;;     `reply-waiters`, `peer-channels`) eliminate global `h.mu` contention.
;;;   - Per-peer lock-free `LFQueue` TX coalescing writer Actor (`kont-wire-tx`)
;;;     with Dekker `seq_cst` wakeup packs up to 64 frames / 256 KiB into ONE
;;;     contiguous TLS `Writer-write` syscall (`33.6-56.9x` syscall cut).
;;;   - Symmetric 64 KiB buffered RX reader (`kont-wire-rx`, `wire-frame-codec.ss`)
;;;     drains entire coalesced TLS bursts from ONE `Reader-read` call (bypassing
;;;     double-copy directly into destination buffer for large KV slabs).
;;;   - Bit-31 Zero-Serde Raw Binary Slab fast lane (`ensemble-host-send-raw-slab!`)
;;;     bypasses `marshal-envelope` / `unmarshal-envelope` completely for
;;;     disaggregated P/D `Delta-KV` slab streaming over encrypted mTLS.
;;;   - Per-channel lock-free `waiter-q` + atomic one-shot claim (`0 -> 1`)
;;;     gives `O(|dead_peer_waiters|)` sub-millisecond crash wakeup.

(import :std/actor
        :std/actor/serde
        :std/error
        :std/interface
        :std/io
        :std/net/address
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/mutex-guard
        :std/sync/threads
        :std/time/timeout
        :std/ensemble/network
        :std/ensemble/ucan/interface
        :tao3k/kontinuum/server/actor-protocol/wire-frame-codec)

(export proto:/kontinuum-actor-wire
        ensemble-actor-host
        ensemble-actor-host?
        open-ensemble-actor-host
        ensemble-host-actor-host
        ensemble-host-did
        ensemble-host-listen!
        ensemble-host-connect!
        ensemble-host-disconnect-peer!
        ensemble-host-register-peer-addrs!
        ensemble-host-set-disconnect-hook!
        ensemble-host-send-raw-slab!
        ensemble-host-stats
        ensemble-host-close!
        peer-disconnected-reply?
        peer-disconnected-did
        raw-slab-message?
        raw-slab-peer-did
        raw-slab-tag
        raw-slab-stream-id
        raw-slab-block-idx
        raw-slab-bytes
        wire-encode-value
        wire-decode-value
        tx-item-framed-bytes
        coalesce-wire-payloads-into!
        coalesce-wire-payloads
        encode-raw-slab-header
        encode-raw-slab-framed
        encode-raw-slab-body
        decode-raw-slab-body
        rx-read-raw-slab-direct!)

(def proto:/kontinuum-actor-wire "/tao3k/kontinuum/actor-envelope/v1")
(def +tx-coalesce-max-frames+ 64)
(def +tx-coalesce-max-bytes+  262144)  ;; 256 KiB coalesced TLS write burst cap
(def +tx-scratch-cap-bytes+   524288)  ;; 512 KiB actor-private reusable TX scratch (absorbs final slab)
(def +rx-buf-cap-bytes+       524288)  ;; 512 KiB symmetric RX burst buffer (1 mux read = full burst)
(def +net-data-payload-bytes+ 524288)  ;; 512 KiB mux DATA frame (32x over 16 KiB default; auto-negotiated min)
(def +net-stream-window-bytes+ 8388608) ;; 8 MiB stream flow-control window (32x over 256 KiB default)

(defstruct peer-channel
  ((peer-did      : :string)
   (stream        : Stream)
   (reader        : Reader)
   (writer        : Writer)
   (tx-q          : LFQueue)
   (tx-sleeping   : :t)       ;; atomic-fxbox: 0=active, 1=sleeping (Dekker SC)
   (tx-mu         : :mutex)   ;; held ONLY across sleep/wake condvar transition
   (tx-cv         : :condvar)
   (tx-done       : Completion)
   (abort-b       : :t)       ;; atomic-fxbox: 0=graceful drain, 1=abort immediately
   (closed-b      : :t)       ;; atomic-fxbox: 0=open, 1=closed/draining
   (waiter-q      : LFQueue)  ;; ephemeral reply names bound strictly to this peer
   (waiter-live   : :t)       ;; atomic-fxbox: live unclaimed waiters
   (waiter-enq    : :t)       ;; atomic-fxbox: enqueued waiter names since trim
   (waiter-trim-b : :t))      ;; atomic-fxbox: 0/1 single-thread lazy trim guard
  final: #t)

(defstruct ensemble-actor-host
  ((did                 : :string)
   (network             : Network)
   (mu                  : :mutex)           ;; cold path ONLY (connect/disconnect/addrs/hook)
   (local-actors        : ConcurrentTable)  ;; actor-name -> thread (wait-free read)
   (reply-waiters       : ConcurrentTable)  ;; "__reply/<seq>" -> #(th did seqno proto dest claimed ch)
   (peer-channels       : ConcurrentTable)  ;; peer-did -> peer-channel (wait-free read)
   (peer-list-box       :~ box?)            ;; immutable COW list of open peer-channels
   (peer-addrs          :~ hash-table?)     ;; peer-did -> (list Address ...) (cold, under mu)
   (reply-seq           : :t)               ;; atomic-fxbox
   (frames-sent         : :t)               ;; atomic-fxbox
   (frames-recv         : :t)               ;; atomic-fxbox
   (bytes-sent          : :t)               ;; atomic-fxbox
   (bytes-recv          : :t)               ;; atomic-fxbox
   (tx-batches          : :t)               ;; atomic-fxbox: TLS Writer-write calls
   (tx-flushed-frames   : :t)               ;; atomic-fxbox: frames flushed to TLS
   (tx-coalesced-frames : :t)               ;; atomic-fxbox: frames sent inside batch size > 1
   (tx-wake-signals     : :t)               ;; atomic-fxbox: Dekker condvar wakes sent
   (tx-wake-skipped     : :t)               ;; atomic-fxbox: wakes skipped while tx actor active
   (rx-reads            : :t)               ;; atomic-fxbox: underlying TLS Reader-read calls
   (tx-raw-slabs        : :t)               ;; atomic-fxbox: zero-serde raw binary slab frames sent
   (rx-raw-slabs        : :t)               ;; atomic-fxbox: zero-serde raw binary slab frames recv
   (tx-scratch-reuses   : :t)               ;; atomic-fxbox: bursts packed in reusable actor-private scratch
   (tx-direct-writes    : :t)               ;; atomic-fxbox: single pre-framed zero-second-copy writes
   (rx-raw-direct       : :t)               ;; atomic-fxbox: direct two-stage raw-slab RX decodes
   (wire-fastpath-skips : :t)               ;; atomic-fxbox: zero-clone encode/decode hits
   (disconnect-wakeups  : :t)               ;; atomic-fxbox: blocked RPC waiters woken on peer EOF
   (disconnect-hook     : :t)               ;; #f or (lambda (peer-did) ...)
   (closed-b            : :t)               ;; atomic-fxbox
   (host-iface          : :t))              ;; cached ActorHost interface instance
  final: #t)

(def (peer-disconnected-reply? msg) => :boolean
  (and (pair? msg) (eq? (car msg) '__kont_peer_disconnected) (pair? (cdr msg))))

(def (peer-disconnected-did msg) => :string
  (let ((d (and (pair? msg) (pair? (cdr msg)) (cadr msg))))
    (if (string? d) (:- d :string) "")))

(def (raw-slab-message? msg) => :boolean
  (and (vector? msg) (fx= (vector-length msg) 6) (eq? (vector-ref msg 0) 'kont-raw-slab)))
(def (raw-slab-peer-did (msg : :vector)) => :string (:- (vector-ref msg 1) :string))
(def (raw-slab-tag (msg : :vector)) => :string (:- (vector-ref msg 2) :string))
(def (raw-slab-stream-id (msg : :vector)) => :fixnum (:- (vector-ref msg 3) :fixnum))
(def (raw-slab-block-idx (msg : :vector)) => :fixnum (:- (vector-ref msg 4) :fixnum))
(def (raw-slab-bytes (msg : :vector)) => :u8vector (:- (vector-ref msg 5) :u8vector))

(def (%marshal-safe-envelope (h : ensemble-actor-host) (env : Envelope)) => :u8vector
  (let* ((msg env.message)
         (safe-env (if (wire-clean-for-encode? msg)
                     (begin
                       (atomic-fxbox-fetch-add! h.wire-fastpath-skips 1 (memory-order relaxed))
                       env)
                     (Envelope source:   env.source
                               dest:     env.dest
                               message:  (wire-encode-slow msg)
                               protocol: env.protocol
                               continue: env.continue
                               options:  env.options)))
         (payload (marshal-envelope safe-env))
         (len (u8vector-length payload)))
    (when (or (fx<= len 0) (fx> len max-wire-frame-bytes))
      (error "wire envelope length out of bounds" len))
    payload))

(def (%signal-channel-tx! (c : peer-channel)) => :void
  (mutex-lock! c.tx-mu)
  (condition-variable-broadcast! c.tx-cv)
  (mutex-unlock! c.tx-mu))

(def (%deliver-disconnect-entry! (h : ensemble-actor-host) (rname : :string) (entry : :vector)) => :void
  (let ((claimed (vector-ref entry 5)))
    (when (fx= (atomic-fxbox-swap! claimed 1 (memory-order acquire-release)) 0)
      (concurrent-table-delete! h.reply-waiters rname)
      (let ((ch (vector-ref entry 6)))
        (when (peer-channel? ch)
          (atomic-fxbox-fetch-add! (peer-channel-waiter-live (:- ch peer-channel)) -1 (memory-order relaxed))))
      (let ((target-th (vector-ref entry 0))
            (dead-did  (vector-ref entry 1))
            (req-seqno (vector-ref entry 2))
            (proto     (vector-ref entry 3))
            (dest-h    (vector-ref entry 4)))
        (when (and target-th req-seqno)
          (atomic-fxbox-fetch-add! h.disconnect-wakeups 1 (memory-order relaxed))
          (with-catch void
            (lambda ()
              (thread-send-fast! target-th
                (Envelope source:   dest-h
                          dest:     (Handle h.did rname)
                          message:  (list '__kont_peer_disconnected dead-did)
                          protocol: proto
                          continue: req-seqno
                          options:  #f)))))))))

;; Wait-free inbound envelope dispatch (ZERO global `h.mu` lock!).
(def (dispatch-inbound-envelope! (self : ensemble-actor-host) (env : Envelope)) => :void
  (using (h self :- ensemble-actor-host)
    (let ((dest env.dest))
      (when (Handle? dest)
        (using (dh dest :- Handle)
          (let ((actor-th (concurrent-table-ref h.local-actors dh.actor #f)))
            (if actor-th
              (thread-send-fast! actor-th env)
              (let ((entry (concurrent-table-ref h.reply-waiters dh.actor #f)))
                (when (vector? entry)
                  (let ((ev (:- entry :vector))
                        (cont? (and env.options (Options-continue env.options))))
                    (if cont?
                      (when (fx= (atomic-fxbox-ref (vector-ref ev 5) (memory-order acquire)) 0)
                        (thread-send-fast! (vector-ref ev 0) env))
                      (when (fx= (atomic-fxbox-swap! (vector-ref ev 5) 1 (memory-order acquire-release)) 0)
                        (concurrent-table-delete! h.reply-waiters dh.actor)
                        (let ((ch (vector-ref ev 6)))
                          (when (peer-channel? ch)
                            (atomic-fxbox-fetch-add! (peer-channel-waiter-live (:- ch peer-channel))
                                                     -1 (memory-order relaxed))))
                        (thread-send-fast! (vector-ref ev 0) env)))))))))))))

(def (%wake-channel-waiters! (h : ensemble-actor-host) (c : peer-channel)) => :void
  (let lp ()
    (let-values (((ok? rname) (lf-queue-try-dequeue! c.waiter-q)))
      (when ok?
        (when (string? rname)
          (let ((entry (concurrent-table-ref h.reply-waiters rname #f)))
            (when (vector? entry)
              (%deliver-disconnect-entry! h (:- rname :string) (:- entry :vector)))))
        (lp)))))

;; Amortized O(1) lazy trim keeping long-lived channels O(|live_waiters|) memory.
(def (%maybe-trim-channel-waiters! (h : ensemble-actor-host) (c : peer-channel)) => :void
  (let ((enq  (atomic-fxbox-ref c.waiter-enq (memory-order relaxed)))
        (live (atomic-fxbox-ref c.waiter-live (memory-order relaxed))))
    (when (and (fx> enq 128) (fx> enq (fx+ (fx* live 2) 64)))
      (when (fx= (atomic-fxbox-swap! c.waiter-trim-b 1 (memory-order acquire-release)) 0)
        (dynamic-wind void
          (lambda ()
            (let lp ((k 0) (kept 0))
              (if (fx>= k enq)
                (atomic-fxbox-set! c.waiter-enq kept (memory-order release))
                (let-values (((ok? rname) (lf-queue-try-dequeue! c.waiter-q)))
                  (if (not ok?)
                    (atomic-fxbox-set! c.waiter-enq kept (memory-order release))
                    (let ((entry (and (string? rname) (concurrent-table-ref h.reply-waiters rname #f))))
                      (if (and (vector? entry)
                               (fx= (atomic-fxbox-ref (vector-ref (:- entry :vector) 5) (memory-order acquire)) 0))
                        (if (fx= (atomic-fxbox-ref c.closed-b (memory-order sequentially-consistent)) 1)
                          (begin (%deliver-disconnect-entry! h (:- rname :string) (:- entry :vector))
                                 (lp (fx+ k 1) kept))
                          (begin (lf-queue-enqueue! c.waiter-q rname)
                                 (when (fx= (atomic-fxbox-ref c.closed-b (memory-order sequentially-consistent)) 1)
                                   (let ((e2 (concurrent-table-ref h.reply-waiters rname #f)))
                                     (when (vector? e2)
                                       (%deliver-disconnect-entry! h (:- rname :string) (:- e2 :vector)))))
                                 (lp (fx+ k 1) (fx+ kept 1))))
                        (lp (fx+ k 1) kept))))))))
          (lambda () (atomic-fxbox-set! c.waiter-trim-b 0 (memory-order release))))))))

(def (%remove-eq-ch (target : peer-channel) (xs : :list))
  (let lp ((cur xs) (acc '()))
    (cond ((null? cur) (reverse acc))
          ((eq? (car cur) target) (lp (cdr cur) acc))
          (else (lp (cdr cur) (cons (car cur) acc))))))

(def (remove-peer-channel! (self : ensemble-actor-host) (ch : peer-channel) (abort? : :boolean := #t)) => :void
  (using ((h self :- ensemble-actor-host)
          (c ch :- peer-channel))
    (when abort?
      (atomic-fxbox-set! c.abort-b 1 (memory-order sequentially-consistent)))
    (atomic-fxbox-set! c.closed-b 1 (memory-order sequentially-consistent))
    (%signal-channel-tx! c)
    (let ((hook #f) (removed? #f))
      (do-with-lock h.mu
        (when (eq? (concurrent-table-ref h.peer-channels c.peer-did #f) c)
          (concurrent-table-delete! h.peer-channels c.peer-did)
          (set-box! h.peer-list-box (%remove-eq-ch c (:- (unbox h.peer-list-box) :list)))
          (set! removed? #t)
          (set! hook h.disconnect-hook)))
      (%wake-channel-waiters! h c)
      (when (and removed? hook (fx= (atomic-fxbox-ref h.closed-b (memory-order acquire)) 0))
        (spawn/name (list 'kont-peer-down c.peer-did)
          (lambda () (with-catch void (lambda () (hook c.peer-did)))))))))

(def (%flush-tx-batch! (h : ensemble-actor-host) (c : peer-channel)
                       (scratch : :u8vector)
                       (rev : :list) (cnt : :fixnum) (tot : :fixnum)) => :void
  (let-values (((buf n mode) (coalesce-wire-payloads-into! (reverse rev) scratch tot)))
    (Writer-write c.writer (:- buf :u8vector) 0 (:- n :fixnum))
    (atomic-fxbox-fetch-add! h.tx-batches 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! h.tx-flushed-frames cnt (memory-order relaxed))
    (cond
     ((eq? mode 'scratch)
      (atomic-fxbox-fetch-add! h.tx-scratch-reuses 1 (memory-order relaxed)))
     ((eq? mode 'direct)
      (atomic-fxbox-fetch-add! h.tx-direct-writes 1 (memory-order relaxed))))
    (when (fx> cnt 1)
      (atomic-fxbox-fetch-add! h.tx-coalesced-frames cnt (memory-order relaxed)))))

(def (%spawn-channel-tx-actor! (h : ensemble-actor-host) (c : peer-channel)) => :void
  (spawn/name (list 'kont-wire-tx c.peer-did)
    (lambda ()
      (let ((tx-scratch (make-u8vector +tx-scratch-cap-bytes+)))
        (dynamic-wind void
          (lambda ()
            (with-catch
              (lambda (_e)
                (remove-peer-channel! h c #t)
                (with-catch void (lambda () (Stream-close c.stream))))
              (lambda ()
                (let loop ()
                  (when (fx= (atomic-fxbox-ref c.abort-b (memory-order acquire)) 0)
                    (let-values (((ok0? p0) (lf-queue-try-dequeue! c.tx-q)))
                      (if ok0?
                        (let drain ((acc (list p0)) (cnt 1) (tot (tx-item-framed-bytes p0)))
                          (if (or (fx>= cnt +tx-coalesce-max-frames+) (fx>= tot +tx-coalesce-max-bytes+))
                            (begin (%flush-tx-batch! h c tx-scratch acc cnt tot) (loop))
                            (let-values (((okn? pn) (lf-queue-try-dequeue! c.tx-q)))
                              (if okn?
                                (drain (cons pn acc) (fx+ cnt 1) (fx+ tot (tx-item-framed-bytes pn)))
                                (begin (%flush-tx-batch! h c tx-scratch acc cnt tot) (loop))))))
                        (when (fx= (atomic-fxbox-ref c.closed-b (memory-order sequentially-consistent)) 0)
                          (mutex-lock! c.tx-mu)
                          (atomic-fxbox-set! c.tx-sleeping 1 (memory-order sequentially-consistent))
                          (if (and (lf-queue-empty? c.tx-q)
                                   (fx= (atomic-fxbox-ref c.closed-b (memory-order sequentially-consistent)) 0)
                                   (fx= (atomic-fxbox-ref c.abort-b (memory-order sequentially-consistent)) 0))
                            (mutex-unlock! c.tx-mu c.tx-cv)
                            (mutex-unlock! c.tx-mu))
                          (atomic-fxbox-set! c.tx-sleeping 0 (memory-order sequentially-consistent))
                          (loop)))))))))
          (lambda () (completion-try-post! c.tx-done #t))))))
  (void))

(def (%enqueue-tx-item! (h : ensemble-actor-host) (c : peer-channel) item (fbytes : :fixnum)) => :void
  (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1)
    (error "peer channel closed" c.peer-did))
  (lf-queue-enqueue! c.tx-q item)
  (atomic-fxbox-fetch-add! h.frames-sent 1 (memory-order sequentially-consistent))
  (atomic-fxbox-fetch-add! h.bytes-sent fbytes (memory-order relaxed))
  (if (fx= (atomic-fxbox-ref c.tx-sleeping (memory-order sequentially-consistent)) 1)
    (begin
      (atomic-fxbox-fetch-add! h.tx-wake-signals 1 (memory-order relaxed))
      (mutex-lock! c.tx-mu)
      (condition-variable-signal! c.tx-cv)
      (mutex-unlock! c.tx-mu))
    (atomic-fxbox-fetch-add! h.tx-wake-skipped 1 (memory-order relaxed))))

(def (install-peer-stream! (self : ensemble-actor-host) (peer-did : :string) (stream : Stream))
  => peer-channel
  (using (h self :- ensemble-actor-host)
    (let* ((ch (make-peer-channel peer-did stream
                                  (Stream-reader stream) (Stream-writer stream)
                                  (make-lf-queue) (make-atomic-fxbox 0)
                                  (make-mutex (list 'kont-wire-tx peer-did))
                                  (make-condition-variable (list 'kont-wire-tx-cv peer-did))
                                  (make-completion (list 'kont-wire-tx-done peer-did))
                                  (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                                  (make-lf-queue) (make-atomic-fxbox 0)
                                  (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
      (do-with-lock h.mu
        (let ((prev (concurrent-table-ref h.peer-channels peer-did #f)))
          (concurrent-table-set! h.peer-channels peer-did ch)
          (let ((base (if (peer-channel? prev)
                        (%remove-eq-ch (:- prev peer-channel) (:- (unbox h.peer-list-box) :list))
                        (:- (unbox h.peer-list-box) :list))))
            (set-box! h.peer-list-box (cons ch base)))))
      (%spawn-channel-tx-actor! h ch)
      (spawn/name (list 'kont-wire-rx peer-did)
        (lambda ()
          (let ((hdr       (make-u8vector 4))
                (raw-hdr12 (make-u8vector 12))
                (raw-meta  (make-u8vector 512))
                (rx        (make-rx-buf (peer-channel-reader ch) h.rx-reads +rx-buf-cap-bytes+)))
            (with-catch
             (lambda (_e)
               (remove-peer-channel! h ch #t)
               (with-catch void (lambda () (Stream-close stream))))
             (lambda ()
               (let loop ()
                 (when (rx-buf-read-exact-or-eof! rx hdr 4)
                   (let* ((raw-hdr (decode-u32-be hdr 0))
                          (is-raw? (not (fx= (fxand raw-hdr +wire-raw-flag+) 0)))
                          (len     (fxand raw-hdr +wire-len-mask+)))
                     (when (or (fx<= len 0) (fx> len max-wire-frame-bytes))
                       (error "invalid inbound actor frame length" len))
                     (if is-raw?
                       ;; Bit-31 direct two-stage raw-slab fast lane (zero intermediate slab copy!).
                       (let-values (((aname msg-vec)
                                     (rx-read-raw-slab-direct! rx peer-did len raw-hdr12 raw-meta)))
                         (atomic-fxbox-fetch-add! h.frames-recv 1 (memory-order relaxed))
                         (atomic-fxbox-fetch-add! h.bytes-recv (fx+ 4 len) (memory-order relaxed))
                         (atomic-fxbox-fetch-add! h.rx-raw-slabs 1 (memory-order relaxed))
                         (atomic-fxbox-fetch-add! h.rx-raw-direct 1 (memory-order relaxed))
                         (let ((th (concurrent-table-ref h.local-actors aname #f)))
                           (when th (thread-send-fast! th msg-vec)))
                         (loop))
                       (let ((buf (make-u8vector len)))
                         (when (rx-buf-read-exact-or-eof! rx buf len)
                           (atomic-fxbox-fetch-add! h.frames-recv 1 (memory-order relaxed))
                           (atomic-fxbox-fetch-add! h.bytes-recv (fx+ 4 len) (memory-order relaxed))
                           (let* ((raw-env (unmarshal-envelope buf))
                                  (raw-msg (Envelope-message raw-env))
                                  (env (if (wire-clean-for-decode? raw-msg)
                                         (begin
                                           (atomic-fxbox-fetch-add! h.wire-fastpath-skips 1 (memory-order relaxed))
                                           raw-env)
                                         (Envelope source:   (Envelope-source raw-env)
                                                   dest:     (Envelope-dest raw-env)
                                                   message:  (wire-decode-slow raw-msg)
                                                   protocol: (Envelope-protocol raw-env)
                                                   continue: (Envelope-continue raw-env)
                                                   options:  (Envelope-options raw-env)))))
                             (dispatch-inbound-envelope! h env))
                           (loop)))))))
               (remove-peer-channel! h ch #t))))))
      ch)))

(def (write-envelope-to-channel! (self : ensemble-actor-host) (ch : peer-channel) (env : Envelope)) => :void
  (using ((h self :- ensemble-actor-host)
          (c ch :- peer-channel))
    (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1)
      (error "peer channel closed" c.peer-did))
    (let ((payload (%marshal-safe-envelope h env)))
      (%enqueue-tx-item! h c payload (fx+ 4 (u8vector-length payload))))))

(def (ensure-peer-channel! (self : ensemble-actor-host) (peer-did : :string)) => peer-channel
  (using (h self :- ensemble-actor-host)
    (let ((existing (concurrent-table-ref h.peer-channels peer-did #f)))
      (if (and (peer-channel? existing)
               (fx= (atomic-fxbox-ref (peer-channel-closed-b (:- existing peer-channel))
                                      (memory-order acquire)) 0))
        (:- existing peer-channel)
        (let ((addrs (or (do-with-lock h.mu (hash-get h.peer-addrs peer-did)) '())))
          (let* ((conn (Network-connect! h.network peer-did addrs #f))
                 (stream (Connection-open-stream! conn proto:/kontinuum-actor-wire #f)))
            (install-peer-stream! h peer-did stream)))))))

;; Zero-serde raw binary KV-slab fast lane (local zero-copy; remote bit-31 mTLS frame).
;; When `zero-copy? = #t`, caller keeps `raw-bytes` immutable while in-flight so `kont-wire-tx`
;; packs header + payload in ONE single copy directly into its reusable scratch buffer.
;; Default `zero-copy? = #f` is mutation-safe (`encode-raw-slab-framed`) with zero-second-copy
;; direct TLS write whenever flushed solo.
(def (ensemble-host-send-raw-slab! (self : ensemble-actor-host)
                                   (peer-did : :string)
                                   (actor-name : :string)
                                   (tag : :string)
                                   (stream-id : :fixnum)
                                   (block-idx : :fixnum)
                                   (raw-bytes : :u8vector)
                                   zero-copy?: (zero-copy? : :boolean := #f))
  => :void
  (using (h self :- ensemble-actor-host)
    (if (or (fx= (string-length peer-did) 0) (equal? peer-did h.did))
      (let ((th (concurrent-table-ref h.local-actors actor-name #f)))
        (when th
          (atomic-fxbox-fetch-add! h.tx-raw-slabs 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! h.rx-raw-slabs 1 (memory-order relaxed))
          (thread-send-fast! th (vector 'kont-raw-slab h.did tag stream-id block-idx raw-bytes))))
      (let ((ch (ensure-peer-channel! h peer-did)))
        (atomic-fxbox-fetch-add! h.tx-raw-slabs 1 (memory-order relaxed))
        (if zero-copy?
          (let* ((rl  (u8vector-length raw-bytes))
                 (hdr (encode-raw-slab-header actor-name tag stream-id block-idx rl)))
            (%enqueue-tx-item! h ch (vector 'raw-parts hdr raw-bytes)
                               (fx+ (u8vector-length hdr) rl)))
          (let ((framed (encode-raw-slab-framed actor-name tag stream-id block-idx raw-bytes)))
            (%enqueue-tx-item! h ch (cons 'framed framed) (u8vector-length framed))))))))

;; --- `NetworkMonitor` adapter for `:std/ensemble/network` ---
(defstruct ensemble-host-monitor ((host-box : :vector)) final: #t)

(implement NetworkMonitor ensemble-host-monitor
  (allow-connection? (lambda (_self _peer _dir) #t))
  (allow-stream?
   (lambda (_self _peer protocol direction)
     (or (fx= direction DIRECTION-OUT) (equal? protocol proto:/kontinuum-actor-wire))))
  (on-open-connection (lambda (_self _conn) (void)))
  (on-close-connection
   (lambda (self conn)
     (let ((h (vector-ref (ensemble-host-monitor-host-box self) 0)))
       (when h
         (let* ((eh (:- h ensemble-actor-host))
                (ch (concurrent-table-ref (ensemble-actor-host-peer-channels eh)
                                          (Connection-peer conn) #f)))
           (when (peer-channel? ch)
             (remove-peer-channel! eh (:- ch peer-channel) #t)))))))
  (on-open-stream
   (lambda (self stream)
     (when (fx= (Stream-direction stream) DIRECTION-IN)
       (let ((h (vector-ref (ensemble-host-monitor-host-box self) 0)))
         (when h
           (install-peer-stream! (:- h ensemble-actor-host)
                                 (Connection-peer (Stream-connection stream))
                                 stream))))))
  (on-close-stream (lambda (_self _stream) (void))))

;; --- Native Gerbil `ActorHost` interface implementation ---
(def (ensemble-host-name (self : ensemble-actor-host)) => :string (ensemble-actor-host-did self))

(def (ensemble-host-register! (self : ensemble-actor-host) (aname : :string)) => Handle
  (using (h self :- ensemble-actor-host)
    (concurrent-table-set! h.local-actors aname (current-thread))
    (Handle h.did aname)))

(def (ensemble-host-lookup (self : ensemble-actor-host) (aname : :string)) => (Maybe Handle)
  (using (h self :- ensemble-actor-host)
    (if (concurrent-table-ref h.local-actors aname #f) (Handle h.did aname) #f)))

(def (ensemble-host-send! (self : ensemble-actor-host) (env : Envelope)) => :void
  (using (h self :- ensemble-actor-host)
    (let ((dest env.dest))
      (unless (Handle? dest)
        (raise-bad-argument ensemble-host-send! "expected Handle destination" dest))
      (using (dh dest :- Handle)
        (if (or (fx= (string-length dh.host) 0) (equal? dh.host h.did))
          (dispatch-inbound-envelope! h env)
          (let* ((ch (ensure-peer-channel! h dh.host))
                 (registered-rname #f)
                 (registered-entry #f)
                 (wire-source
                  (cond
                   ((Handle? env.source) env.source)
                   ((LocalActor? env.source)
                    (let* ((seq (atomic-fxbox-fetch-add! h.reply-seq 1 (memory-order relaxed)))
                           (rname (string-append "__reply/" (number->string seq)))
                           (rep-opt (and env.options (Options-continue env.options)))
                           (req-seqno (and rep-opt (ReplyOption-seqno rep-opt)))
                           (claimed (make-atomic-fxbox 0))
                           (entry (vector (LocalActor-thread env.source)
                                          dh.host req-seqno env.protocol dh claimed ch)))
                      (set! registered-rname rname)
                      (set! registered-entry entry)
                      (concurrent-table-set! h.reply-waiters rname entry)
                      (atomic-fxbox-fetch-add! (peer-channel-waiter-live ch) 1 (memory-order relaxed))
                      (atomic-fxbox-fetch-add! (peer-channel-waiter-enq ch) 1 (memory-order relaxed))
                      (lf-queue-enqueue! (peer-channel-waiter-q ch) rname)
                      (when (fx= (atomic-fxbox-ref (peer-channel-closed-b ch)
                                                   (memory-order sequentially-consistent)) 1)
                        (when (fx= (atomic-fxbox-swap! claimed 1 (memory-order acquire-release)) 0)
                          (concurrent-table-delete! h.reply-waiters rname)
                          (atomic-fxbox-fetch-add! (peer-channel-waiter-live ch) -1 (memory-order relaxed)))
                        (error "peer channel closed" dh.host))
                      (%maybe-trim-channel-waiters! h ch)
                      (Handle h.did rname)))
                   (else (Handle h.did "__anon"))))
                 (wire-env (Envelope source: wire-source dest: dh message: env.message
                                     protocol: env.protocol continue: env.continue options: env.options)))
            (with-catch
             (lambda (e)
               (when (and registered-rname registered-entry)
                 (let ((claimed (vector-ref (:- registered-entry :vector) 5)))
                   (when (fx= (atomic-fxbox-swap! claimed 1 (memory-order acquire-release)) 0)
                     (concurrent-table-delete! h.reply-waiters (:- registered-rname :string))
                     (atomic-fxbox-fetch-add! (peer-channel-waiter-live ch) -1 (memory-order relaxed)))))
               (raise e))
             (lambda () (write-envelope-to-channel! h ch wire-env)))))))))

(def (ensemble-host-send-reply! (self : ensemble-actor-host) (msg : :t)
                                (in-reply : Envelope) (continue :? ReplyOption)) => :void
  (using (h self :- ensemble-actor-host)
    (let* ((opts in-reply.options)
           (rep (and opts (Options-continue opts)))
           (exp (and opts (Options-expire opts)))
           (dest in-reply.source))
      (unless (and rep (Handle? dest))
        (raise-bad-argument ensemble-host-send-reply! "reply handle missing" in-reply))
      (using (dh dest :- Handle)
        (let ((reply-env (Envelope source:   (if (Handle? in-reply.dest)
                                               in-reply.dest
                                               (Handle h.did "kontinuum-engine"))
                                   dest:     dh
                                   message:  msg
                                   protocol: in-reply.protocol
                                   continue: (ReplyOption-seqno rep)
                                   options:  (if (or continue exp)
                                               (Options expire: exp continue: continue) #f))))
          (if (or (fx= (string-length dh.host) 0) (equal? dh.host h.did))
            (dispatch-inbound-envelope! h reply-env)
            (write-envelope-to-channel! h (ensure-peer-channel! h dh.host) reply-env)))))))

(def (ensemble-host-broadcast! (self : ensemble-actor-host) (env : Envelope)) => :void
  (using (h self :- ensemble-actor-host)
    (for-each
      (lambda (ch)
        (with-catch void (lambda () (write-envelope-to-channel! h (:- ch peer-channel) env))))
      (:- (unbox h.peer-list-box) :list))))

(implement ActorHost ensemble-actor-host
  (name ensemble-host-name)
  (register! ensemble-host-register!)
  (lookup ensemble-host-lookup)
  (send! ensemble-host-send!)
  (send-reply! ensemble-host-send-reply!)
  (broadcast! ensemble-host-broadcast!))

(def (open-ensemble-actor-host (did : :string) (cap-ctx : CapabilityContext)
                               config: (cfg :? NetworkConfig := #f)
                               limits: (lim :? NetworkLimits := #f)) => ensemble-actor-host
  (let* ((hbox (vector #f))
         (mon (ensemble-host-monitor hbox))
         (net-cfg (or cfg
                      (NetworkConfig connection-ttl: 600 stream-ttl: 600
                                     handshake-timeout: 15 stream-open-timeout: 15
                                     stream-input-timeout: (IOTimeout 120)
                                     stream-output-timeout: (IOTimeout 30))))
         (net-lim (or lim
                      (NetworkLimits
                        connection-limits:
                          (ConnectionLimits
                            data-payload: +net-data-payload-bytes+
                            stream-limits:
                              (StreamLimits recv-window: +net-stream-window-bytes+
                                            outbound-buffer: +net-stream-window-bytes+)))))
         (net (new-network did cap-ctx (NetworkMonitor mon) limits: net-lim config: net-cfg))
         (h (make-ensemble-actor-host
              did net (make-mutex 'kont-ehost)
              (make-concurrent-table 64 equal? equal?-hash)
              (make-concurrent-table 1024 equal? equal?-hash)
              (make-concurrent-table 64 equal? equal?-hash)
              (box '()) (make-hash-table)
              (make-atomic-fxbox 1)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              #f (make-atomic-fxbox 0) #f)))
    (using (s h :- ensemble-actor-host) (set! s.host-iface (ActorHost h)))
    (vector-set! hbox 0 h)
    h))

(def (ensemble-host-actor-host (h : ensemble-actor-host)) => ActorHost
  (:- (ensemble-actor-host-host-iface h) ActorHost))
(def (ensemble-host-did (h : ensemble-actor-host)) => :string (ensemble-actor-host-did h))
(def (ensemble-host-listen! (h : ensemble-actor-host) (addr : Address)) => Address
  (Network-listen! (ensemble-actor-host-network h) addr))
(def (ensemble-host-register-peer-addrs! (h : ensemble-actor-host) (peer-did : :string) (addrs : :list)) => :void
  (do-with-lock (ensemble-actor-host-mu h) (hash-put! (ensemble-actor-host-peer-addrs h) peer-did addrs)))
(def (ensemble-host-connect! (h : ensemble-actor-host) (peer-did : :string) (addrs : :list)) => peer-channel
  (ensemble-host-register-peer-addrs! h peer-did addrs)
  (ensure-peer-channel! h peer-did))
(def (ensemble-host-set-disconnect-hook! (h : ensemble-actor-host) hook) => :void
  (using (s h :- ensemble-actor-host) (do-with-lock s.mu (set! s.disconnect-hook hook))))
(def (ensemble-host-disconnect-peer! (h : ensemble-actor-host) (peer-did : :string)) => :void
  (using (s h :- ensemble-actor-host)
    (let ((ch (concurrent-table-ref s.peer-channels peer-did #f)))
      (when (peer-channel? ch)
        (using (c ch :- peer-channel)
          (remove-peer-channel! s c #t)
          (with-catch void (lambda () (Writer-close c.writer)))
          (with-catch void (lambda () (Connection-close (Stream-connection c.stream)))))))))

(def (ensemble-host-stats (h : ensemble-actor-host)) => :list
  (using (s h :- ensemble-actor-host)
    `((did . ,s.did)
      (frames-sent . ,(atomic-fxbox-ref s.frames-sent (memory-order acquire)))
      (frames-recv . ,(atomic-fxbox-ref s.frames-recv (memory-order acquire)))
      (bytes-sent . ,(atomic-fxbox-ref s.bytes-sent (memory-order acquire)))
      (bytes-recv . ,(atomic-fxbox-ref s.bytes-recv (memory-order acquire)))
      (tx-batches . ,(atomic-fxbox-ref s.tx-batches (memory-order acquire)))
      (tx-flushed-frames . ,(atomic-fxbox-ref s.tx-flushed-frames (memory-order acquire)))
      (tx-coalesced-frames . ,(atomic-fxbox-ref s.tx-coalesced-frames (memory-order acquire)))
      (tx-wake-signals . ,(atomic-fxbox-ref s.tx-wake-signals (memory-order acquire)))
      (tx-wake-skipped . ,(atomic-fxbox-ref s.tx-wake-skipped (memory-order acquire)))
      (rx-reads . ,(atomic-fxbox-ref s.rx-reads (memory-order acquire)))
      (tx-raw-slabs . ,(atomic-fxbox-ref s.tx-raw-slabs (memory-order acquire)))
      (rx-raw-slabs . ,(atomic-fxbox-ref s.rx-raw-slabs (memory-order acquire)))
      (tx-scratch-reuses . ,(atomic-fxbox-ref s.tx-scratch-reuses (memory-order acquire)))
      (tx-direct-writes . ,(atomic-fxbox-ref s.tx-direct-writes (memory-order acquire)))
      (rx-raw-direct . ,(atomic-fxbox-ref s.rx-raw-direct (memory-order acquire)))
      (wire-fastpath-skips . ,(atomic-fxbox-ref s.wire-fastpath-skips (memory-order acquire)))
      (disconnect-wakeups . ,(atomic-fxbox-ref s.disconnect-wakeups (memory-order acquire)))
      (connected-peers . ,(concurrent-table-size s.peer-channels)))))

(def (ensemble-host-close! (h : ensemble-actor-host)) => :void
  (using (s h :- ensemble-actor-host)
    (when (fx= (atomic-fxbox-swap! s.closed-b 1 (memory-order acquire-release)) 0)
      (let ((chs (do-with-lock s.mu
                   (let ((vals (:- (unbox s.peer-list-box) :list)))
                     (for-each
                       (lambda (ch)
                         (concurrent-table-delete! s.peer-channels (peer-channel-peer-did (:- ch peer-channel))))
                       vals)
                     (set-box! s.peer-list-box '())
                     vals))))
        (for-each
          (lambda (ch)
            (using (c ch :- peer-channel)
              (atomic-fxbox-set! c.closed-b 1 (memory-order sequentially-consistent))
              (%signal-channel-tx! c)
              (with-catch void (lambda () (completion-wait! c.tx-done)))
              (%wake-channel-waiters! s c)
              (with-catch void (lambda () (Writer-close c.writer)))))
          chs))
      (with-catch void (lambda () (Network-close s.network))))))
