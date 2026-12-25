;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/ensemble-peer-tx/tx
;;; Feature:   ActorTransportStageProtocol
;;;
;;; Per-Peer Native `:std/actor` Lock-Free TX Coalescing Writer Actor
;;; (`runtime/residency/features/ensemble-peer-tx/tx.ss`).
;;;
;;; Eliminates raw blocking locks, condition variables, and boxed `atomic-fxbox`
;;; heap indirections on `peer-channel`:
;;;   - 128-byte cache-line-isolated inline MOP atomic slots (`struct-atomic-*`).
;;;   - Native `actor-thread` (`spawn-actor` + `actor-local-state`) TX coalescing writer
;;;     using Gerbil-Actor's adaptive 96-iteration `ActorState.inbox-seq` spin-before-park
;;;     via `mailbox-take-deadline!` / `mailbox-take-nonblocking!`.
;;;   - Single-winner Dekker `tx-sleeping-slot` (`1 -> 0` SeqCst CAS) wakeup via
;;;     `thread-send-fast!` (zero `tx-mu`, zero `tx-cv`, zero wake storms).
;;;   - Zero-condvar `close-data-channel!` pre-close inflight drain via native
;;;     `:std/sync/completion` (`inflight-done`), preserving exact-once graceful
;;;     flush queue semantics across concurrent double closes.
;;;   - 512 KiB actor-private reusable `tx-scratch` coalescing burst writes and
;;;     pooled TX slab auto-recycling on write completion / abort / EOF drain.
;;; Grounded in `dev/proofs/lean/ActorTransportStageProtocolSafety.lean`
;;; and `dev/proofs/quint/actor_transport_stage_spec.qnt` (`REQ-NATSP-3`, `REQ-NATSP-4`).

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/threads
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 Stream host-ensemble-stream-reader host-ensemble-stream-writer
                 host-ensemble-stream-close! host-ensemble-stream-connection
                 host-ensemble-connection-close!)
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/codec
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-current)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability host-transport-writer-close! host-transport-writer-write))

(export +tx-coalesce-max-frames+
        +tx-coalesce-max-bytes+
        +tx-scratch-cap-bytes+
        peer-channel
        peer-channel?
        make-peer-channel
        peer-channel-peer-did
        peer-channel-stream
        peer-channel-reader
        peer-channel-writer
        peer-channel-tx-q
        peer-channel-tx-done
        peer-channel-inflight-done
        peer-channel-closed?
        peer-channel-aborted?
        peer-channel-mark-closed!
        peer-channel-mark-abort!
        peer-channel-waiter-q
        peer-channel-waiter-live-add!
        peer-channel-waiter-enq-add!
        new-peer-channel
        new-peer-channel-from-io
        signal-channel-tx!
        drain-and-recycle-tx-q!
        spawn-channel-tx-actor!
        enqueue-tx-item!
        enqueue-epistemic-graft-capsule!
        close-data-channel!
        peer-disconnected-reply?
        peer-disconnected-did
        raw-slab-message?
        raw-slab-peer-did
        raw-slab-tag
        raw-slab-stream-id
        raw-slab-block-idx
        raw-slab-bytes
        deliver-disconnect-entry!
        cancel-reply-waiter-entry!
        deliver-fast-rpc-disconnect!
        wake-channel-waiters!
        maybe-trim-channel-waiters!
        ensemble-peer-tx-fault-count
        reset-ensemble-peer-tx-fault-count!)

(def +tx-coalesce-max-frames+ 64)
(def +tx-coalesce-max-bytes+  262144)  ;; 256 KiB coalesced TLS write burst cap
(def +tx-scratch-cap-bytes+   524288)  ;; 512 KiB actor-private reusable TX scratch

(def %ensemble-peer-tx-faults (make-atomic-fxbox 0))

(def (ensemble-peer-tx-fault-count) => :fixnum
  (atomic-fxbox-ref %ensemble-peer-tx-faults (memory-order acquire)))

(def (reset-ensemble-peer-tx-fault-count!) => :void
  (atomic-fxbox-set! %ensemble-peer-tx-faults 0 (memory-order release))
  (void))

(def (%ensemble-tx-step! (label : :string) thunk) => :void
  (with-catch
    (lambda (e)
      (atomic-fxbox-fetch-add! %ensemble-peer-tx-faults 1 (memory-order acquire-release))
      (display (string-append "[ensemble-peer-tx] " label " fault: ") (host-console-error-port))
      (display-exception e (host-console-error-port))
      (void))
    (lambda () (thunk) (void))))

;; 128-byte cache-line-isolated inline-atomic `peer-channel` (ZERO mutex, ZERO condvar,
;; ZERO heap-allocated `atomic-fxbox` wrappers!).
(defstruct peer-channel
  ((peer-did         : :string)
   (stream           : :t)
   reader
   writer
   (tx-q             : LFQueue)
   (tx-done          : Completion)
   (inflight-done    : Completion)
   (waiter-q         : LFQueue)
   ;; Cache-line isolation padding between cold fields and hot TX atomic slots
   (_p1 : :fixnum) (_p2 : :fixnum) (_p3 : :fixnum) (_p4 : :fixnum)
   (_p5 : :fixnum) (_p6 : :fixnum) (_p7 : :fixnum) (_p8 : :fixnum)
   ;; Hot TX inline MOP atomic slots
   (tx-actor-slot    : :t)       ;; #f or native actor-thread
   (tx-sleeping-slot :- :fixnum) ;; 0=active/claimed, 1=sleeping (Dekker SeqCst)
   (abort-slot       :- :fixnum) ;; 0=graceful drain, 1=abort immediately
   (closed-slot      :- :fixnum) ;; 0=open, 1=closed/draining
   (tx-inflight-slot :- :fixnum) ;; concurrent enqueue-tx-item! count
   ;; Cache-line isolation padding between hot TX group and hot waiter group
   (_q1 : :fixnum) (_q2 : :fixnum) (_q3 : :fixnum) (_q4 : :fixnum)
   (_q5 : :fixnum) (_q6 : :fixnum) (_q7 : :fixnum) (_q8 : :fixnum)
   ;; Hot waiter-tracking inline MOP atomic slots
   (waiter-live-slot :- :fixnum) ;; live unclaimed waiters
   (waiter-enq-slot  :- :fixnum) ;; enqueued waiter keys since trim
   (waiter-trim-slot :- :fixnum)) ;; 0/1 single-thread lazy trim guard
  final: #t)

(def (new-peer-channel-from-io (peer-did : :string) stream reader writer
                               tx-done: (tx-done #f)) => peer-channel
  (make-peer-channel peer-did stream reader writer
                     (make-lf-queue)
                     (or tx-done (make-completion (list 'kont-wire-tx-done peer-did)))
                     (make-completion (list 'kont-wire-tx-inflight-done peer-did))
                     (make-lf-queue)
                     0 0 0 0 0 0 0 0
                     #f 0 0 0 0
                     0 0 0 0 0 0 0 0
                     0 0 0))

(def (new-peer-channel (peer-did : :string) stream) => peer-channel
  (new-peer-channel-from-io peer-did stream
                            (host-ensemble-stream-reader stream)
                            (host-ensemble-stream-writer stream)))

;; Inline atomic helpers for `peer-channel`
(def (peer-channel-closed? (c : peer-channel)) => :boolean
  (not (fx= (:- (struct-atomic-ref peer-channel c closed-slot acquire) :fixnum) 0)))

(def (peer-channel-aborted? (c : peer-channel)) => :boolean
  (not (fx= (:- (struct-atomic-ref peer-channel c abort-slot acquire) :fixnum) 0)))

(def (peer-channel-mark-closed! (c : peer-channel)) => :void
  (struct-atomic-set! peer-channel c closed-slot 1 sequentially-consistent)
  (void))

(def (peer-channel-mark-abort! (c : peer-channel)) => :void
  (struct-atomic-set! peer-channel c abort-slot 1 sequentially-consistent)
  (void))

(def (%peer-channel-inflight-add! (c : peer-channel) (delta : :fixnum)) => :fixnum
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref peer-channel c tx-inflight-slot sequentially-consistent) :fixnum))
           (prev (:- (struct-atomic-cas! peer-channel c tx-inflight-slot cur (fx+ cur delta)
                                         sequentially-consistent) :fixnum)))
      (if (fx= prev cur) cur (lp)))))

(def (peer-channel-waiter-live-add! (c : peer-channel) (delta : :fixnum)) => :fixnum
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref peer-channel c waiter-live-slot relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! peer-channel c waiter-live-slot cur (fx+ cur delta)
                                         relaxed) :fixnum)))
      (if (fx= prev cur) cur (lp)))))

(def (peer-channel-waiter-enq-add! (c : peer-channel) (delta : :fixnum)) => :fixnum
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref peer-channel c waiter-enq-slot relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! peer-channel c waiter-enq-slot cur (fx+ cur delta)
                                         relaxed) :fixnum)))
      (if (fx= prev cur) cur (lp)))))

;; Single-winner Dekker `1 -> 0` SeqCst CAS wakeup into the native TX Actor mailbox.
;; Returns `#t` when this caller won the wakeup CAS and sent `'tx-wake`, `#f` otherwise.
(def (%try-wake-channel-tx! (c : peer-channel)) => :boolean
  (if (fx= (:- (struct-atomic-cas! peer-channel c tx-sleeping-slot 1 0 sequentially-consistent)
               :fixnum)
           1)
    (let ((th (struct-atomic-ref peer-channel c tx-actor-slot acquire)))
      (when th
        (%ensemble-tx-step! "tx-wake-send" (lambda () (thread-send-fast! th 'tx-wake))))
      #t)
    #f))

(def (signal-channel-tx! (c : peer-channel)) => :void
  (%try-wake-channel-tx! c)
  (void))

;; Drains queued TX items atomically and returns count recycled.
(def (drain-and-recycle-tx-q! (c : peer-channel)) => :fixnum
  (let lp ((n 0))
    (let-values (((ok? it) (lf-queue-try-dequeue! c.tx-q)))
      (if ok?
        (begin (recycle-tx-item! it) (lp (fx+ n 1)))
        n))))

(def (%drain-mailbox-wake-tokens!) => :void
  (let lp ()
    (unless (eq? (mailbox-take-nonblocking!) mailbox-empty)
      (lp)))
  (void))

;; `counters` layout: `#(frames-sent bytes-sent tx-batches tx-flushed tx-coalesced
;;                       tx-wake-sig tx-wake-skip tx-scratch-reuses tx-direct-writes)`
(def (%flush-tx-batch! (counters : :vector) (c : peer-channel) (scratch : :u8vector)
                       (rev : :list) (cnt : :fixnum) (tot : :fixnum)) => :void
  (let ((items (reverse rev)))
    (dynamic-wind void
      (lambda ()
        (let-values (((buf n mode) (coalesce-wire-payloads-into! items scratch tot)))
          (host-transport-writer-write c.writer (:- buf :u8vector) 0 (:- n :fixnum))
          (atomic-fxbox-fetch-add! (vector-ref counters 2) 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! (vector-ref counters 3) cnt (memory-order relaxed))
          (cond
           ((eq? mode 'scratch)
            (atomic-fxbox-fetch-add! (vector-ref counters 7) 1 (memory-order relaxed)))
           ((eq? mode 'direct)
            (atomic-fxbox-fetch-add! (vector-ref counters 8) 1 (memory-order relaxed))))
          (when (fx> cnt 1)
            (atomic-fxbox-fetch-add! (vector-ref counters 4) cnt (memory-order relaxed)))))
      (lambda () (recycle-tx-batch-items! items)))))

(def (spawn-channel-tx-actor! (counters : :vector) (c : peer-channel)
                              on-ctrl-error! (data-lane? : :boolean := #f)) => :void
  (let* ((tname (list (if data-lane? 'kont-kv-tx 'kont-wire-tx) c.peer-did))
         (th
          (spawn-actor
            (lambda ()
              ;; Eagerly initialize `ActorState` so `thread-send-fast!` bumps `inbox-seq`
              ;; and `mailbox-take-deadline!` runs Gerbil-Actor's 96-iter adaptive spin!
              (actor-local-state)
              (struct-atomic-set! peer-channel c tx-actor-slot (host-thread-current) release)
              (let ((tx-scratch (make-u8vector +tx-scratch-cap-bytes+)))
                (dynamic-wind void
                  (lambda ()
                    (with-catch
                      (lambda (_e)
                        (if data-lane?
                          (begin
                            (struct-atomic-set! peer-channel c abort-slot 1 sequentially-consistent)
                            (struct-atomic-set! peer-channel c closed-slot 1 sequentially-consistent)
                            (signal-channel-tx! c))
                          (on-ctrl-error! c))
                        (%ensemble-tx-step! "tx-error-stream-close" (lambda () (host-ensemble-stream-close! c.stream))))
                      (lambda ()
                        (let loop ()
                          (when (fx= (:- (struct-atomic-ref peer-channel c abort-slot acquire) :fixnum) 0)
                            (let-values (((ok0? p0) (lf-queue-try-dequeue! c.tx-q)))
                              (if ok0?
                                (let drain ((acc (list p0)) (cnt 1) (tot (tx-item-framed-bytes p0)))
                                  (if (or (fx>= cnt +tx-coalesce-max-frames+)
                                          (fx>= tot +tx-coalesce-max-bytes+))
                                    (begin (%flush-tx-batch! counters c tx-scratch acc cnt tot) (loop))
                                    (let-values (((okn? pn) (lf-queue-try-dequeue! c.tx-q)))
                                      (if okn?
                                        (drain (cons pn acc) (fx+ cnt 1)
                                               (fx+ tot (tx-item-framed-bytes pn)))
                                        (begin (%flush-tx-batch! counters c tx-scratch acc cnt tot) (loop))))))
                                (when (fx= (:- (struct-atomic-ref peer-channel c closed-slot
                                                                  sequentially-consistent) :fixnum) 0)
                                  (%drain-mailbox-wake-tokens!)
                                  (struct-atomic-set! peer-channel c tx-sleeping-slot 1
                                                      sequentially-consistent)
                                  (if (and (lf-queue-empty? c.tx-q)
                                           (fx= (:- (struct-atomic-ref peer-channel c closed-slot
                                                                       sequentially-consistent) :fixnum) 0)
                                           (fx= (:- (struct-atomic-ref peer-channel c abort-slot
                                                                       sequentially-consistent) :fixnum) 0))
                                    (begin
                                      (mailbox-take-deadline! #f)
                                      (%drain-mailbox-wake-tokens!)
                                      (struct-atomic-set! peer-channel c tx-sleeping-slot 0
                                                          sequentially-consistent))
                                    (begin
                                      (struct-atomic-set! peer-channel c tx-sleeping-slot 0
                                                          sequentially-consistent)
                                      (%drain-mailbox-wake-tokens!)))
                                  (loop)))))))))
                  (lambda ()
                    (drain-and-recycle-tx-q! c)
                    (completion-try-post! c.tx-done #t)))))
            '()
            tname
            (make-detached-thread-group tname))))
    (struct-atomic-cas! peer-channel c tx-actor-slot #f th release))
  (void))

;; Inline-atomic inflight reservation + post-enqueue closed recheck eliminates the
;; close-vs-enqueue TX slab orphan race without double-recycling caller slabs.
(def (enqueue-tx-item! (counters : :vector) (c : peer-channel) item (fbytes : :fixnum)) => :void
  (%peer-channel-inflight-add! c 1)
  (unwind-protect
    (begin
      (when (fx= (:- (struct-atomic-ref peer-channel c closed-slot sequentially-consistent) :fixnum) 1)
        (error "peer channel closed" c.peer-did))
      (lf-queue-enqueue! c.tx-q item)
      (if (fx= (:- (struct-atomic-ref peer-channel c closed-slot sequentially-consistent) :fixnum) 1)
        (begin
          (if (fx= (:- (struct-atomic-ref peer-channel c abort-slot sequentially-consistent) :fixnum) 1)
            (drain-and-recycle-tx-q! c)
            (signal-channel-tx! c))
          (void))
        (begin
          (atomic-fxbox-fetch-add! (vector-ref counters 0) 1 (memory-order sequentially-consistent))
          (atomic-fxbox-fetch-add! (vector-ref counters 1) fbytes (memory-order relaxed))
          (if (%try-wake-channel-tx! c)
            (atomic-fxbox-fetch-add! (vector-ref counters 5) 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! (vector-ref counters 6) 1 (memory-order relaxed)))
          (void))))
    (let ((prev (%peer-channel-inflight-add! c -1)))
      (when (and (fx= prev 1)
                 (fx= (:- (struct-atomic-ref peer-channel c closed-slot sequentially-consistent) :fixnum) 1))
        (completion-try-post! c.inflight-done #t)))))

;; Authenticated compact 284-byte graft TX enqueue coupled to optional `efg-store`.
(def (enqueue-epistemic-graft-capsule! (counters : :vector) (c : peer-channel)
                                       (capsule-u8 : :u8vector)
                                       (fabric-opt #f)
                                       (raw-kv-bytes : :fixnum := 65536)) => :boolean
  (cond
    ((not (fx= (u8vector-length capsule-u8) +efg-compact-graft-bytes+)) #f)
    ((peer-channel-closed? c) #f)
    ((and (efg-store? fabric-opt) (efg-closed? fabric-opt)) #f)
    (else
     (with-catch
       (lambda (e) (display-exception e (host-console-error-port)) #f)
       (lambda ()
         (enqueue-tx-item! counters c capsule-u8 (fx+ 4 +efg-compact-graft-bytes+))
         (when (efg-store? fabric-opt)
           (efg-record-channel-tx!
             fabric-opt (fxmax 0 (fx- raw-kv-bytes +efg-compact-graft-bytes+))))
         #t)))))

;; Exact-once inline-atomic channel teardown awaiting pre-close producers on native
;; `:std/sync/completion` (`inflight-done`, zero mutex / zero condvar) and keeping
;; queue drain strictly inside `(when first?)` after graceful `tx-done` completion.
(def (close-data-channel! (c : peer-channel) (abort? : :boolean) (fabric-opt #f)) => :void
  (when abort?
    (struct-atomic-set! peer-channel c abort-slot 1 sequentially-consistent))
  (let ((first?
         (fx= (:- (struct-atomic-cas! peer-channel c closed-slot 0 1 sequentially-consistent)
                  :fixnum)
              0)))
    (signal-channel-tx! c)
    (when first?
      (when (fx> (:- (struct-atomic-ref peer-channel c tx-inflight-slot sequentially-consistent)
                     :fixnum)
                 0)
        (completion-wait! c.inflight-done))
      (unless abort? (%ensemble-tx-step! "close-tx-done-wait" (lambda () (completion-wait! c.tx-done))))
      (%ensemble-tx-step! "close-writer" (lambda () (host-transport-writer-close! c.writer)))
      (when abort? (%ensemble-tx-step! "close-abort-conn" (lambda () (host-ensemble-connection-close! (host-ensemble-stream-connection c.stream)))))
      (let ((recycled (drain-and-recycle-tx-q! c)))
        (when (and (efg-store? fabric-opt) (fx> recycled 0))
          (efg-record-channel-close-drain! fabric-opt recycled)))))
  (void))

;;; Pure message predicates & lock-free per-channel disconnect-waiter reclamation
;;; (split from `ensemble-host.ss` to keep every module cleanly modular and < 800 lines).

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

(def (deliver-disconnect-entry! (reply-waiters : ConcurrentTable)
                                (disconnect-wakeups : :t)
                                (host-did : :string)
                                (rname : :string)
                                (entry : :vector))
  => :void
  (let ((claimed (vector-ref entry 5)))
    (when (fx= (atomic-fxbox-swap! claimed 1 (memory-order acquire-release)) 0)
      (concurrent-table-delete! reply-waiters rname)
      (let ((ch (vector-ref entry 6)))
        (when (peer-channel? ch)
          (peer-channel-waiter-live-add! (:- ch peer-channel) -1)))
      (let ((target-th (vector-ref entry 0))
            (dead-did  (vector-ref entry 1))
            (req-seqno (vector-ref entry 2))
            (proto     (vector-ref entry 3))
            (dest-h    (vector-ref entry 4)))
        (cond
         ((DirectReplyPeer? target-th)
          (using (dp target-th :- DirectReplyPeer)
            (atomic-fxbox-fetch-add! disconnect-wakeups 1 (memory-order relaxed))
            (with-catch
              (lambda (e)
                (display "[ensemble-peer-tx] disconnect callback failed: " (host-console-error-port))
                (display-exception e (host-console-error-port))
                (void))
              (lambda ()
                (dp.callback dp.target dp.seqno (list '__kont_peer_disconnected dead-did))))))
         ((and target-th req-seqno)
          (%ensemble-tx-step! "disconnect-reply-send"
            (lambda ()
              (thread-send-fast! target-th
                (Envelope source:   dest-h
                          dest:     (Handle host-did rname)
                          message:  (list '__kont_peer_disconnected dead-did)
                          protocol: proto
                          continue: req-seqno
                          options:  #f))
              (atomic-fxbox-fetch-add! disconnect-wakeups 1 (memory-order relaxed))))))))))

;; Atomic exact-once reclamation of an unclaimed wire reply waiter (timeout / early-return).
;; Returns `#t` if this call claimed and removed the waiter, `#f` if already claimed.
(def (cancel-reply-waiter-entry! (reply-waiters : ConcurrentTable)
                                 (rname : :string))
  => :boolean
  (let ((e (concurrent-table-ref reply-waiters rname #f)))
    (if (vector? e)
      (let* ((ev      (:- e :vector))
             (claimed (vector-ref ev 5)))
        (if (fx= (atomic-fxbox-swap! claimed 1 (memory-order acquire-release)) 0)
          (begin
            (concurrent-table-delete! reply-waiters rname)
            (let ((ch (vector-ref ev 6)))
              (when (peer-channel? ch)
                (peer-channel-waiter-live-add! (:- ch peer-channel) -1)))
            #t)
          #f))
      #f)))

(def (deliver-fast-rpc-disconnect! (fast-rpc-waiters : ConcurrentTable)
                                   (disconnect-wakeups : :t)
                                   (seq : :fixnum)
                                   (ev : :vector))
  => :void
  (when (fx= (atomic-fxbox-swap! (vector-ref ev 2) 1 (memory-order acquire-release)) 0)
    (concurrent-table-delete! fast-rpc-waiters seq)
    (let ((ch (vector-ref ev 3)))
      (when (peer-channel? ch)
        (peer-channel-waiter-live-add! (:- ch peer-channel) -1)))
    (atomic-fxbox-fetch-add! disconnect-wakeups 1 (memory-order relaxed))
    (completion-try-post! (:- (vector-ref ev 0) Completion)
                          (list '__kont_peer_disconnected (vector-ref ev 1)))))

(def (wake-channel-waiters! (reply-waiters : ConcurrentTable)
                            (fast-rpc-waiters : ConcurrentTable)
                            (disconnect-wakeups : :t)
                            (host-did : :string)
                            (c : peer-channel))
  => :void
  (let lp ()
    (let-values (((ok? key) (lf-queue-try-dequeue! c.waiter-q)))
      (when ok?
        (cond
         ((string? key)
          (let ((e (concurrent-table-ref reply-waiters key #f)))
            (when (vector? e)
              (deliver-disconnect-entry! reply-waiters disconnect-wakeups host-did
                                         (:- key :string) (:- e :vector)))))
         ((fixnum? key)
          (let ((e (concurrent-table-ref fast-rpc-waiters key #f)))
            (when (vector? e)
              (deliver-fast-rpc-disconnect! fast-rpc-waiters disconnect-wakeups
                                            (:- key :fixnum) (:- e :vector))))))
        (lp)))))

(def (%waiter-live-entry-tx (reply-waiters : ConcurrentTable)
                            (fast-rpc-waiters : ConcurrentTable)
                            key)
  (cond
   ((string? key)
    (let ((e (concurrent-table-ref reply-waiters key #f)))
      (and (vector? e) (fx= (atomic-fxbox-ref (vector-ref (:- e :vector) 5) (memory-order acquire)) 0) e)))
   ((fixnum? key)
    (let ((e (concurrent-table-ref fast-rpc-waiters key #f)))
      (and (vector? e) (fx= (atomic-fxbox-ref (vector-ref (:- e :vector) 2) (memory-order acquire)) 0) e)))
   (else #f)))

(def (maybe-trim-channel-waiters! (reply-waiters : ConcurrentTable)
                                  (fast-rpc-waiters : ConcurrentTable)
                                  (disconnect-wakeups : :t)
                                  (host-did : :string)
                                  (c : peer-channel))
  => :void
  (let ((enq  (:- (struct-atomic-ref peer-channel c waiter-enq-slot relaxed) :fixnum))
        (live (:- (struct-atomic-ref peer-channel c waiter-live-slot relaxed) :fixnum)))
    (when (and (fx> enq 128) (fx> enq (fx+ (fx* live 2) 64)))
      (when (fx= (:- (struct-atomic-cas! peer-channel c waiter-trim-slot 0 1 acquire-release)
                     :fixnum)
                 0)
        (dynamic-wind void
          (lambda ()
            (let lp ((k 0) (kept 0))
              (if (fx>= k enq)
                (struct-atomic-set! peer-channel c waiter-enq-slot kept release)
                (let-values (((ok? key) (lf-queue-try-dequeue! c.waiter-q)))
                  (if (not ok?)
                    (struct-atomic-set! peer-channel c waiter-enq-slot kept release)
                    (let ((e (%waiter-live-entry-tx reply-waiters fast-rpc-waiters key)))
                      (if (not e)
                        (lp (fx+ k 1) kept)
                        (if (fx= (:- (struct-atomic-ref peer-channel c closed-slot
                                                        sequentially-consistent) :fixnum)
                                 1)
                          (begin
                            (if (string? key)
                              (deliver-disconnect-entry! reply-waiters disconnect-wakeups host-did
                                                         (:- key :string) (:- e :vector))
                              (deliver-fast-rpc-disconnect! fast-rpc-waiters disconnect-wakeups
                                                            (:- key :fixnum) (:- e :vector)))
                            (lp (fx+ k 1) kept))
                          (begin
                            (lf-queue-enqueue! c.waiter-q key)
                            (when (fx= (:- (struct-atomic-ref peer-channel c closed-slot
                                                              sequentially-consistent) :fixnum)
                                       1)
                              (let ((e2 (%waiter-live-entry-tx reply-waiters fast-rpc-waiters key)))
                                (when e2
                                  (if (string? key)
                                    (deliver-disconnect-entry! reply-waiters disconnect-wakeups host-did
                                                               (:- key :string) (:- e2 :vector))
                                    (deliver-fast-rpc-disconnect! fast-rpc-waiters disconnect-wakeups
                                                                  (:- key :fixnum) (:- e2 :vector))))))
                            (lp (fx+ k 1) (fx+ kept 1)))))))))))
          (lambda ()
            (struct-atomic-set! peer-channel c waiter-trim-slot 0 release)))))))
