;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Zero-Lock Coalescing Gerbil `ActorHost` over `:std/ensemble/network`
;;; + `:std/actor/serde` (`server/actor-protocol/ensemble-host.ss`,
;;; `KontinuumDistributedActorCluster`):
;;;   - Wait-free-read `ConcurrentTable` dispatch tables (`local-actors`,
;;;     `reply-waiters`, `peer-channels`) eliminate the global `h.mu` bottleneck
;;;     on every inbound and outbound binary actor frame (`T_ipc`, `T_sync`).
;;;   - Per-peer lock-free `LFQueue` TX coalescing writer Actor (`kont-wire-tx`)
;;;     with Dekker-safe SC wakeup packs concurrent frame bursts (up to 64 frames
;;;     / 256 KiB) into ONE contiguous `[4B len][payload]...` TLS `Writer-write`
;;;     syscall with zero sender mutex blocking and zero artificial batch delay.
;;;   - Single-pass zero-clone wire codec fast path skips `Envelope` / list /
;;;     vector cloning on dotted-pair-free actor protocol frames (`O(N)` linear
;;;     slow path when dotted pairs / alists are present).
;;;   - Per-channel lock-free `waiter-q` + atomic one-shot claim (`0 -> 1`)
;;;     gives `O(|dead_peer_waiters|)` sub-millisecond crash wakeup with zero
;;;     double-wakeups and zero missed wakeups (`CrashResilientDistributedRace`).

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
        :std/ensemble/ucan/interface)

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
        ensemble-host-stats
        ensemble-host-close!
        peer-disconnected-reply?
        peer-disconnected-did
        wire-encode-value
        wire-decode-value
        coalesce-wire-payloads)

(def proto:/kontinuum-actor-wire "/tao3k/kontinuum/actor-envelope/v1")
(def max-wire-frame-bytes 16777216) ;; 16 MiB safety cap per binary Envelope
(def +tx-coalesce-max-frames+ 64)
(def +tx-coalesce-max-bytes+ 262144) ;; 256 KiB max coalesced TLS write burst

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
   (waiter-live   : :t)       ;; atomic-fxbox: live un-claimed waiters
   (waiter-enq    : :t)       ;; atomic-fxbox: total enqueued waiter names since trim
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
   (wire-fastpath-skips : :t)               ;; atomic-fxbox: zero-clone encode/decode hits
   (disconnect-wakeups  : :t)               ;; atomic-fxbox: blocked RPC waiters woken on peer EOF
   (disconnect-hook     : :t)               ;; #f or (lambda (peer-did) ...)
   (closed-b            : :t)               ;; atomic-fxbox
   (host-iface          : :t))              ;; cached ActorHost interface instance
  final: #t)

(def (peer-disconnected-reply? msg)
  => :boolean
  (and (pair? msg) (eq? (car msg) '__kont_peer_disconnected) (pair? (cdr msg))))

(def (peer-disconnected-did msg)
  => :string
  (let ((d (and (pair? msg) (pair? (cdr msg)) (cadr msg))))
    (if (string? d) (:- d :string) "")))

;; Single-pass zero-allocation cleanliness checks for `:std/actor/serde`.
;; Dotted pairs (`(a . b)`) are encoded as `(__kont_pair a b)`; clean proper
;; lists and vectors bypass cloning completely (O(N) linear, zero heap churn).
(def (%wire-pair-tag? v) => :boolean
  (and (pair? v) (eq? (car v) '__kont_pair)
       (pair? (cdr v)) (pair? (cddr v)) (null? (cdddr v))))

(def (%wire-clean-for-encode? v) => :boolean
  (cond
   ((pair? v)
    (let lp ((cur v)) => :boolean
      (cond ((null? cur) #t)
            ((pair? cur) (and (%wire-clean-for-encode? (car cur)) (lp (cdr cur))))
            (else #f))))
   ((vector? v)
    (let ((n (vector-length v)))
      (let lp ((i 0)) => :boolean
        (or (fx>= i n) (and (%wire-clean-for-encode? (vector-ref v i)) (lp (fx+ i 1)))))))
   (else #t)))

(def (%wire-clean-for-decode? v) => :boolean
  (cond
   ((pair? v)
    (and (not (%wire-pair-tag? v))
         (let lp ((cur v)) => :boolean
           (cond ((null? cur) #t)
                 ((pair? cur) (and (%wire-clean-for-decode? (car cur)) (lp (cdr cur))))
                 (else (%wire-clean-for-decode? cur))))))
   ((vector? v)
    (let ((n (vector-length v)))
      (let lp ((i 0)) => :boolean
        (or (fx>= i n) (and (%wire-clean-for-decode? (vector-ref v i)) (lp (fx+ i 1)))))))
   (else #t)))

(def (%map-vec-sharing v clean? xform)
  (if (clean? v)
    v
    (let* ((n (vector-length v)) (out (make-vector n)))
      (let lp ((i 0))
        (when (fx< i n) (vector-set! out i (xform (vector-ref v i))) (lp (fx+ i 1))))
      out)))

(def (%wire-encode-slow v)
  (cond
   ((pair? v)
    (if (%wire-clean-for-encode? v)
      v
      (let lp ((cur v) (rev '()))
        (cond
         ((null? cur) (reverse rev))
         ((pair? cur) (lp (cdr cur) (cons (%wire-encode-slow (car cur)) rev)))
         (else
          (let flp ((rs rev) (acc (%wire-encode-slow cur)))
            (if (null? rs) acc (flp (cdr rs) (list '__kont_pair (car rs) acc)))))))))
   ((vector? v) (%map-vec-sharing v %wire-clean-for-encode? %wire-encode-slow))
   (else v)))

(def (%wire-decode-slow v)
  (cond
   ((pair? v)
    (cond
     ((%wire-pair-tag? v) (cons (%wire-decode-slow (cadr v)) (%wire-decode-slow (caddr v))))
     ((%wire-clean-for-decode? v) v)
     (else
      (let lp ((cur v) (rev '()))
        (cond
         ((null? cur) (reverse rev))
         ((pair? cur) (lp (cdr cur) (cons (%wire-decode-slow (car cur)) rev)))
         (else
          (let flp ((rs rev) (acc (%wire-decode-slow cur)))
            (if (null? rs) acc (flp (cdr rs) (cons (car rs) acc))))))))))
   ((vector? v) (%map-vec-sharing v %wire-clean-for-decode? %wire-decode-slow))
   (else v)))

(def (wire-encode-value v) (if (%wire-clean-for-encode? v) v (%wire-encode-slow v)))
(def (wire-decode-value v) (if (%wire-clean-for-decode? v) v (%wire-decode-slow v)))

(def (%write-u32-be! (buf : :u8vector) (off : :fixnum) (len : :fixnum))
  => :void
  (u8vector-set! buf off (fxand (fxarithmetic-shift-right len 24) #xff))
  (u8vector-set! buf (fx+ off 1) (fxand (fxarithmetic-shift-right len 16) #xff))
  (u8vector-set! buf (fx+ off 2) (fxand (fxarithmetic-shift-right len 8) #xff))
  (u8vector-set! buf (fx+ off 3) (fxand len #xff)))

;; Pack a non-empty list of payload `u8vector`s into ONE contiguous framed
;; buffer `[4B BE len_1][payload_1][4B BE len_2][payload_2]...`.
(def (coalesce-wire-payloads (payloads : :list) (total-bytes : :fixnum := -1))
  => :u8vector
  (let* ((tot (if (fx>= total-bytes 0)
                total-bytes
                (let lp ((ps payloads) (acc 0))
                  (if (null? ps)
                    acc
                    (lp (cdr ps) (fx+ acc 4 (u8vector-length (:- (car ps) :u8vector))))))))
         (buf (make-u8vector tot)))
    (let lp ((ps payloads) (off 0))
      (when (pair? ps)
        (let* ((p (:- (car ps) :u8vector))
               (len (u8vector-length p)))
          (%write-u32-be! buf off len)
          (subu8vector-move! p 0 len buf (fx+ off 4))
          (lp (cdr ps) (fx+ off 4 len)))))
    buf))

(def (%marshal-safe-envelope (h : ensemble-actor-host) (env : Envelope))
  => :u8vector
  (let* ((msg env.message)
         (safe-env (if (%wire-clean-for-encode? msg)
                     (begin
                       (atomic-fxbox-fetch-add! h.wire-fastpath-skips 1 (memory-order relaxed))
                       env)
                     (Envelope source:   env.source
                               dest:     env.dest
                               message:  (%wire-encode-slow msg)
                               protocol: env.protocol
                               continue: env.continue
                               options:  env.options)))
         (payload (marshal-envelope safe-env))
         (len (u8vector-length payload)))
    (when (or (fx<= len 0) (fx> len max-wire-frame-bytes))
      (error "wire envelope length out of bounds" len))
    payload))

;; Read exact `len` bytes from `reader`, returning `#f` on clean EOF at boundary.
(def (read-exact-or-eof (reader : Reader) (buf : :u8vector) (len : :fixnum))
  => :boolean
  (let ((n0 (Reader-read reader buf 0 len 0)))
    (cond
     ((fx= n0 0) #f)
     ((fx= n0 len) #t)
     (else
      (let ((rem (fx- len n0)))
        (Reader-read reader buf n0 len rem)
        #t)))))

(def (decode-u32-be (hdr : :u8vector))
  => :fixnum
  (fxior (fxarithmetic-shift-left (u8vector-ref hdr 0) 24)
         (fxarithmetic-shift-left (u8vector-ref hdr 1) 16)
         (fxarithmetic-shift-left (u8vector-ref hdr 2) 8)
         (u8vector-ref hdr 3)))

(def (%signal-channel-tx! (c : peer-channel))
  => :void
  (mutex-lock! c.tx-mu)
  (condition-variable-broadcast! c.tx-cv)
  (mutex-unlock! c.tx-mu))

(def (%deliver-disconnect-entry! (h : ensemble-actor-host) (rname : :string) (entry : :vector))
  => :void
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

;; Wait-free inbound dispatch (`T_ipc`, `T_sync`: ZERO global `h.mu` lock!).
;; One-shot ephemeral reply waiters synchronize against crash disconnect via
;; atomic `entry[5]` swap (`0 -> 1`).
(def (dispatch-inbound-envelope! (self : ensemble-actor-host) (env : Envelope))
  => :void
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

;; Drain and wake every live reply waiter registered strictly on `ch` (`O(|dead_waiters|)`).
(def (%wake-channel-waiters! (h : ensemble-actor-host) (c : peer-channel))
  => :void
  (let lp ()
    (let-values (((ok? rname) (lf-queue-try-dequeue! c.waiter-q)))
      (when ok?
        (when (string? rname)
          (let ((entry (concurrent-table-ref h.reply-waiters rname #f)))
            (when (vector? entry)
              (%deliver-disconnect-entry! h (:- rname :string) (:- entry :vector)))))
        (lp)))))

;; Amortized O(1) lazy trim of completed waiter names so long-lived peer channels
;; remain O(|live_waiters|) memory with zero global lock and zero missed wakeups.
(def (%maybe-trim-channel-waiters! (h : ensemble-actor-host) (c : peer-channel))
  => :void
  (let ((enq  (atomic-fxbox-ref c.waiter-enq (memory-order relaxed)))
        (live (atomic-fxbox-ref c.waiter-live (memory-order relaxed))))
    (when (and (fx> enq 128) (fx> enq (fx+ (fx* live 2) 64)))
      (when (fx= (atomic-fxbox-swap! c.waiter-trim-b 1 (memory-order acquire-release)) 0)
        (dynamic-wind
          void
          (lambda ()
            (let lp ((k 0) (kept 0))
              (if (fx>= k enq)
                (atomic-fxbox-set! c.waiter-enq kept (memory-order release))
                (let-values (((ok? rname) (lf-queue-try-dequeue! c.waiter-q)))
                  (if (not ok?)
                    (atomic-fxbox-set! c.waiter-enq kept (memory-order release))
                    (let ((entry (and (string? rname)
                                      (concurrent-table-ref h.reply-waiters rname #f))))
                      (if (and (vector? entry)
                               (fx= (atomic-fxbox-ref (vector-ref (:- entry :vector) 5) (memory-order acquire)) 0))
                        (if (fx= (atomic-fxbox-ref c.closed-b (memory-order sequentially-consistent)) 1)
                          (begin
                            (%deliver-disconnect-entry! h (:- rname :string) (:- entry :vector))
                            (lp (fx+ k 1) kept))
                          (begin
                            (lf-queue-enqueue! c.waiter-q rname)
                            ;; Dekker recheck: if channel closed right after re-enqueue, wake immediately.
                            (when (fx= (atomic-fxbox-ref c.closed-b (memory-order sequentially-consistent)) 1)
                              (let ((e2 (concurrent-table-ref h.reply-waiters rname #f)))
                                (when (vector? e2)
                                  (%deliver-disconnect-entry! h (:- rname :string) (:- e2 :vector)))))
                            (lp (fx+ k 1) (fx+ kept 1))))
                        (lp (fx+ k 1) kept))))))))
          (lambda ()
            (atomic-fxbox-set! c.waiter-trim-b 0 (memory-order release))))))))

(def (%remove-eq-ch (target : peer-channel) (xs : :list))
  (let lp ((cur xs) (acc '()))
    (cond
     ((null? cur) (reverse acc))
     ((eq? (car cur) target) (lp (cdr cur) acc))
     (else (lp (cdr cur) (cons (car cur) acc))))))

(def (remove-peer-channel! (self : ensemble-actor-host) (ch : peer-channel) (abort? : :boolean := #t))
  => :void
  (using ((h self :- ensemble-actor-host)
          (c ch :- peer-channel))
    (when abort?
      (atomic-fxbox-set! c.abort-b 1 (memory-order sequentially-consistent)))
    (atomic-fxbox-set! c.closed-b 1 (memory-order sequentially-consistent))
    (%signal-channel-tx! c)
    (let ((hook #f)
          (removed? #f))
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

;; Per-channel lock-free TX coalescing actor (`kont-wire-tx`).
;; Drains bursts of raw payload u8vectors into ONE contiguous TLS `Writer-write`.
(def (%flush-tx-batch! (h : ensemble-actor-host) (c : peer-channel) (rev : :list) (cnt : :fixnum) (tot : :fixnum)) => :void
  (let ((buf (coalesce-wire-payloads (reverse rev) tot)))
    (Writer-write c.writer buf 0 tot)
    (atomic-fxbox-fetch-add! h.tx-batches 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! h.tx-flushed-frames cnt (memory-order relaxed))
    (when (fx> cnt 1)
      (atomic-fxbox-fetch-add! h.tx-coalesced-frames cnt (memory-order relaxed)))))

(def (%spawn-channel-tx-actor! (h : ensemble-actor-host) (c : peer-channel)) => :void
  (spawn/name (list 'kont-wire-tx c.peer-did)
    (lambda ()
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
                      (let* ((u0 (:- p0 :u8vector)) (b0 (fx+ 4 (u8vector-length u0))))
                        (let drain ((acc (list u0)) (cnt 1) (tot b0))
                          (if (or (fx>= cnt +tx-coalesce-max-frames+) (fx>= tot +tx-coalesce-max-bytes+))
                            (%flush-tx-batch! h c acc cnt tot)
                            (let-values (((okn? pn) (lf-queue-try-dequeue! c.tx-q)))
                              (if okn?
                                (let ((un (:- pn :u8vector)))
                                  (drain (cons un acc) (fx+ cnt 1) (fx+ tot 4 (u8vector-length un))))
                                (%flush-tx-batch! h c acc cnt tot)))))
                        (loop))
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
        (lambda () (completion-try-post! c.tx-done #t)))))
  (void))

(def (install-peer-stream! (self : ensemble-actor-host) (peer-did : :string) (stream : Stream))
  => peer-channel
  (using (h self :- ensemble-actor-host)
    (let* ((ch (make-peer-channel peer-did
                                  stream
                                  (Stream-reader stream)
                                  (Stream-writer stream)
                                  (make-lf-queue)
                                  (make-atomic-fxbox 0)
                                  (make-mutex (list 'kont-wire-tx peer-did))
                                  (make-condition-variable (list 'kont-wire-tx-cv peer-did))
                                  (make-completion (list 'kont-wire-tx-done peer-did))
                                  (make-atomic-fxbox 0)
                                  (make-atomic-fxbox 0)
                                  (make-lf-queue)
                                  (make-atomic-fxbox 0)
                                  (make-atomic-fxbox 0)
                                  (make-atomic-fxbox 0))))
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
          (let ((hdr (make-u8vector 4)))
            (with-catch
             (lambda (_e)
               (remove-peer-channel! h ch #t)
               (with-catch void (lambda () (Stream-close stream))))
             (lambda ()
               (let loop ()
                 (when (read-exact-or-eof (peer-channel-reader ch) hdr 4)
                   (let ((len (decode-u32-be hdr)))
                     (when (or (fx<= len 0) (fx> len max-wire-frame-bytes))
                       (error "invalid inbound actor frame length" len))
                     (let ((buf (make-u8vector len)))
                       (when (read-exact-or-eof (peer-channel-reader ch) buf len)
                         (atomic-fxbox-fetch-add! h.frames-recv 1 (memory-order relaxed))
                         (atomic-fxbox-fetch-add! h.bytes-recv (fx+ 4 len) (memory-order relaxed))
                         (let* ((raw-env (unmarshal-envelope buf))
                                (raw-msg (Envelope-message raw-env))
                                (env (if (%wire-clean-for-decode? raw-msg)
                                       (begin
                                         (atomic-fxbox-fetch-add! h.wire-fastpath-skips 1 (memory-order relaxed))
                                         raw-env)
                                       (Envelope source:   (Envelope-source raw-env)
                                                 dest:     (Envelope-dest raw-env)
                                                 message:  (%wire-decode-slow raw-msg)
                                                 protocol: (Envelope-protocol raw-env)
                                                 continue: (Envelope-continue raw-env)
                                                 options:  (Envelope-options raw-env)))))
                           (dispatch-inbound-envelope! h env))
                         (loop))))))
               (remove-peer-channel! h ch #t))))))
      ch)))

;; Non-blocking lock-free enqueue into per-channel TX coalescing queue (`T_ipc`).
(def (write-envelope-to-channel! (self : ensemble-actor-host)
                                 (ch : peer-channel)
                                 (env : Envelope))
  => :void
  (using ((h self :- ensemble-actor-host)
          (c ch :- peer-channel))
    (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1)
      (error "peer channel closed" c.peer-did))
    (let* ((payload (%marshal-safe-envelope h env))
           (fbytes  (fx+ 4 (u8vector-length payload))))
      (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1)
        (error "peer channel closed" c.peer-did))
      (lf-queue-enqueue! c.tx-q payload)
      (atomic-fxbox-fetch-add! h.frames-sent 1 (memory-order sequentially-consistent))
      (atomic-fxbox-fetch-add! h.bytes-sent fbytes (memory-order relaxed))
      (if (fx= (atomic-fxbox-ref c.tx-sleeping (memory-order sequentially-consistent)) 1)
        (begin
          (atomic-fxbox-fetch-add! h.tx-wake-signals 1 (memory-order relaxed))
          (mutex-lock! c.tx-mu)
          (condition-variable-signal! c.tx-cv)
          (mutex-unlock! c.tx-mu))
        (atomic-fxbox-fetch-add! h.tx-wake-skipped 1 (memory-order relaxed))))))

;; Wait-free warm peer-channel lookup; cold connect only on miss/closed.
(def (ensure-peer-channel! (self : ensemble-actor-host) (peer-did : :string))
  => peer-channel
  (using (h self :- ensemble-actor-host)
    (let ((existing (concurrent-table-ref h.peer-channels peer-did #f)))
      (if (and (peer-channel? existing)
               (fx= (atomic-fxbox-ref (peer-channel-closed-b (:- existing peer-channel))
                                      (memory-order acquire))
                    0))
        (:- existing peer-channel)
        (let ((addrs (or (do-with-lock h.mu (hash-get h.peer-addrs peer-did)) '())))
          (let* ((conn (Network-connect! h.network peer-did addrs #f))
                 (stream (Connection-open-stream! conn proto:/kontinuum-actor-wire #f)))
            (install-peer-stream! h peer-did stream)))))))

;; --- `NetworkMonitor` adapter for `:std/ensemble/network` ---
(defstruct ensemble-host-monitor
  ((host-box : :vector)) ;; 1-element box populated immediately after `new-network`
  final: #t)

(implement NetworkMonitor ensemble-host-monitor
  (allow-connection? (lambda (_self _peer _dir) #t))
  (allow-stream?
   (lambda (_self _peer protocol direction)
     (or (fx= direction DIRECTION-OUT)
         (equal? protocol proto:/kontinuum-actor-wire))))
  (on-open-connection (lambda (_self _conn) (void)))
  (on-close-connection
   (lambda (self conn)
     (let ((h (vector-ref (ensemble-host-monitor-host-box self) 0)))
       (when h
         (let* ((eh (:- h ensemble-actor-host))
                (peer-did (Connection-peer conn))
                (ch (concurrent-table-ref (ensemble-actor-host-peer-channels eh) peer-did #f)))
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
(def (ensemble-host-name (self : ensemble-actor-host))
  => :string
  (ensemble-actor-host-did self))

(def (ensemble-host-register! (self : ensemble-actor-host) (aname : :string))
  => Handle
  (using (h self :- ensemble-actor-host)
    (concurrent-table-set! h.local-actors aname (current-thread))
    (Handle h.did aname)))

(def (ensemble-host-lookup (self : ensemble-actor-host) (aname : :string))
  => (Maybe Handle)
  (using (h self :- ensemble-actor-host)
    (if (concurrent-table-ref h.local-actors aname #f)
      (Handle h.did aname)
      #f)))

(def (ensemble-host-send! (self : ensemble-actor-host) (env : Envelope))
  => :void
  (using (h self :- ensemble-actor-host)
    (let ((dest env.dest))
      (unless (Handle? dest)
        (raise-bad-argument ensemble-host-send! "expected Handle destination" dest))
      (using (dh dest :- Handle)
        (if (or (fx= (string-length dh.host) 0) (equal? dh.host h.did))
          ;; Zero-copy, zero-lock local delivery
          (dispatch-inbound-envelope! h env)
          ;; Remote delivery: resolve channel wait-free FIRST, bind ephemeral waiter
          ;; directly onto `ch.waiter-q`, enqueue payload onto `ch.tx-q`.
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
                                                   (memory-order sequentially-consistent))
                                 1)
                        (when (fx= (atomic-fxbox-swap! claimed 1 (memory-order acquire-release)) 0)
                          (concurrent-table-delete! h.reply-waiters rname)
                          (atomic-fxbox-fetch-add! (peer-channel-waiter-live ch) -1 (memory-order relaxed)))
                        (error "peer channel closed" dh.host))
                      (%maybe-trim-channel-waiters! h ch)
                      (Handle h.did rname)))
                   (else (Handle h.did "__anon"))))
                 (wire-env (Envelope source:   wire-source
                                     dest:     dh
                                     message:  env.message
                                     protocol: env.protocol
                                     continue: env.continue
                                     options:  env.options)))
            (with-catch
             (lambda (e)
               (when (and registered-rname registered-entry)
                 (let ((claimed (vector-ref (:- registered-entry :vector) 5)))
                   (when (fx= (atomic-fxbox-swap! claimed 1 (memory-order acquire-release)) 0)
                     (concurrent-table-delete! h.reply-waiters (:- registered-rname :string))
                     (atomic-fxbox-fetch-add! (peer-channel-waiter-live ch) -1 (memory-order relaxed)))))
               (raise e))
             (lambda ()
               (write-envelope-to-channel! h ch wire-env)))))))))

(def (ensemble-host-send-reply! (self : ensemble-actor-host)
                                (msg : :t)
                                (in-reply : Envelope)
                                (continue :? ReplyOption))
  => :void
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
                                               (Options expire: exp continue: continue)
                                               #f))))
          (if (or (fx= (string-length dh.host) 0) (equal? dh.host h.did))
            (dispatch-inbound-envelope! h reply-env)
            (let ((ch (ensure-peer-channel! h dh.host)))
              (write-envelope-to-channel! h ch reply-env))))))))

(def (ensemble-host-broadcast! (self : ensemble-actor-host) (env : Envelope))
  => :void
  (using (h self :- ensemble-actor-host)
    (let ((chs (:- (unbox h.peer-list-box) :list)))
      (for-each
        (lambda (ch)
          (with-catch void (lambda () (write-envelope-to-channel! h (:- ch peer-channel) env))))
        chs))))

(implement ActorHost ensemble-actor-host
  (name ensemble-host-name)
  (register! ensemble-host-register!)
  (lookup ensemble-host-lookup)
  (send! ensemble-host-send!)
  (send-reply! ensemble-host-send-reply!)
  (broadcast! ensemble-host-broadcast!))

(def (open-ensemble-actor-host (did : :string)
                               (cap-ctx : CapabilityContext)
                               config: (cfg :? NetworkConfig := #f))
  => ensemble-actor-host
  (let* ((hbox (vector #f))
         (mon (ensemble-host-monitor hbox))
         (net-cfg (or cfg
                      (NetworkConfig
                        connection-ttl: 600
                        stream-ttl: 600
                        handshake-timeout: 15
                        stream-open-timeout: 15
                        stream-input-timeout: (IOTimeout 120)
                        stream-output-timeout: (IOTimeout 30))))
         (net (new-network did cap-ctx (NetworkMonitor mon) config: net-cfg))
         (h (make-ensemble-actor-host
              did net (make-mutex 'kont-ehost)
              (make-concurrent-table 64 equal? equal?-hash)
              (make-concurrent-table 1024 equal? equal?-hash)
              (make-concurrent-table 64 equal? equal?-hash)
              (box '())
              (make-hash-table)
              (make-atomic-fxbox 1)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0) (make-atomic-fxbox 0)
              (make-atomic-fxbox 0)
              #f (make-atomic-fxbox 0) #f)))
    (using (s h :- ensemble-actor-host)
      (set! s.host-iface (ActorHost h)))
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

(def (ensemble-host-stats (h : ensemble-actor-host))
  => :list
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
      (wire-fastpath-skips . ,(atomic-fxbox-ref s.wire-fastpath-skips (memory-order acquire)))
      (disconnect-wakeups . ,(atomic-fxbox-ref s.disconnect-wakeups (memory-order acquire)))
      (connected-peers . ,(concurrent-table-size s.peer-channels)))))

(def (ensemble-host-close! (h : ensemble-actor-host))
  => :void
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
              ;; Graceful drain: set `closed-b=1` (`abort-b` stays 0), wake `kont-wire-tx`
              ;; so already-enqueued DATA frames flush before FIN (`Writer-close`).
              (atomic-fxbox-set! c.closed-b 1 (memory-order sequentially-consistent))
              (%signal-channel-tx! c)
              (with-catch void (lambda () (completion-wait! c.tx-done)))
              (%wake-channel-waiters! s c)
              (with-catch void (lambda () (Writer-close c.writer)))))
          chs))
      (with-catch void (lambda () (Network-close s.network))))))
