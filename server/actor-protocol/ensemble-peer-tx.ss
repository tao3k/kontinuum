;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Per-Peer Lock-Free TX Coalescing Writer Actor (`server/actor-protocol/ensemble-peer-tx.ss`).
;;;
;;; Owns `peer-channel` struct, Dekker `seq_cst` sleep/wake synchronization,
;;; 512 KiB actor-private reusable `tx-scratch` coalescing burst writes,
;;; pooled TX slab auto-recycling on write completion / abort / EOF drain,
;;; and graceful/abortive data-lane channel teardown.

(import :std/actor
        :std/io
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/threads
        :std/ensemble/network
        :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
        :tao3k/kontinuum/server/actor-protocol/wire-frame-codec)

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
        peer-channel-tx-sleeping
        peer-channel-tx-mu
        peer-channel-tx-cv
        peer-channel-tx-done
        peer-channel-abort-b
        peer-channel-closed-b
        peer-channel-tx-inflight
        peer-channel-closed?
        peer-channel-waiter-q
        peer-channel-waiter-live
        peer-channel-waiter-enq
        peer-channel-waiter-trim-b
        new-peer-channel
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
        deliver-fast-rpc-disconnect!
        wake-channel-waiters!
        maybe-trim-channel-waiters!)

(def +tx-coalesce-max-frames+ 64)
(def +tx-coalesce-max-bytes+  262144)  ;; 256 KiB coalesced TLS write burst cap
(def +tx-scratch-cap-bytes+   524288)  ;; 512 KiB actor-private reusable TX scratch

(defrules %with-tx-mu ()
  ((_ mu body ...)
   (let ((__mu mu))
     (mutex-lock! __mu)
     (unwind-protect
       (begin body ...)
       (mutex-unlock! __mu)))))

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
   (tx-inflight   : :t)       ;; atomic-fxbox: concurrent enqueue-tx-item! count
   (waiter-q      : LFQueue)  ;; ephemeral reply names (string) & fast-rpc seqnos (fixnum)
   (waiter-live   : :t)       ;; atomic-fxbox: live unclaimed waiters
   (waiter-enq    : :t)       ;; atomic-fxbox: enqueued waiter keys since trim
   (waiter-trim-b : :t))      ;; atomic-fxbox: 0/1 single-thread lazy trim guard
  final: #t)

(def (new-peer-channel (peer-did : :string) (stream : Stream)) => peer-channel
  (make-peer-channel peer-did stream
                     (Stream-reader stream) (Stream-writer stream)
                     (make-lf-queue) (make-atomic-fxbox 0)
                     (make-mutex (list 'kont-wire-tx peer-did))
                     (make-condition-variable (list 'kont-wire-tx-cv peer-did))
                     (make-completion (list 'kont-wire-tx-done peer-did))
                     (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                     (make-atomic-fxbox 0)
                     (make-lf-queue) (make-atomic-fxbox 0)
                     (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (peer-channel-closed? (c : peer-channel)) => :boolean
  (not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0)))

(def (signal-channel-tx! (c : peer-channel)) => :void
  (%with-tx-mu c.tx-mu
    (condition-variable-broadcast! c.tx-cv))
  (void))

;; Drains queued TX items atomically and returns count recycled.
(def (drain-and-recycle-tx-q! (c : peer-channel)) => :fixnum
  (let lp ((n 0))
    (let-values (((ok? it) (lf-queue-try-dequeue! c.tx-q)))
      (if ok?
        (begin (recycle-tx-item! it) (lp (fx+ n 1)))
        n))))

;; `counters` layout: `#(frames-sent bytes-sent tx-batches tx-flushed tx-coalesced
;;                       tx-wake-sig tx-wake-skip tx-scratch-reuses tx-direct-writes)`
(def (%flush-tx-batch! (counters : :vector) (c : peer-channel) (scratch : :u8vector)
                       (rev : :list) (cnt : :fixnum) (tot : :fixnum)) => :void
  (let ((items (reverse rev)))
    (dynamic-wind void
      (lambda ()
        (let-values (((buf n mode) (coalesce-wire-payloads-into! items scratch tot)))
          (Writer-write c.writer (:- buf :u8vector) 0 (:- n :fixnum))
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
  (spawn/name (list (if data-lane? 'kont-kv-tx 'kont-wire-tx) c.peer-did)
    (lambda ()
      (let ((tx-scratch (make-u8vector +tx-scratch-cap-bytes+)))
        (dynamic-wind void
          (lambda ()
            (with-catch
              (lambda (_e)
                (if data-lane?
                  (begin
                    (atomic-fxbox-set! c.abort-b 1 (memory-order sequentially-consistent))
                    (atomic-fxbox-set! c.closed-b 1 (memory-order sequentially-consistent))
                    (signal-channel-tx! c))
                  (on-ctrl-error! c))
                (with-catch void (lambda () (Stream-close c.stream))))
              (lambda ()
                (let loop ()
                  (when (fx= (atomic-fxbox-ref c.abort-b (memory-order acquire)) 0)
                    (let-values (((ok0? p0) (lf-queue-try-dequeue! c.tx-q)))
                      (if ok0?
                        (let drain ((acc (list p0)) (cnt 1) (tot (tx-item-framed-bytes p0)))
                          (if (or (fx>= cnt +tx-coalesce-max-frames+) (fx>= tot +tx-coalesce-max-bytes+))
                            (begin (%flush-tx-batch! counters c tx-scratch acc cnt tot) (loop))
                            (let-values (((okn? pn) (lf-queue-try-dequeue! c.tx-q)))
                              (if okn?
                                (drain (cons pn acc) (fx+ cnt 1) (fx+ tot (tx-item-framed-bytes pn)))
                                (begin (%flush-tx-batch! counters c tx-scratch acc cnt tot) (loop))))))
                        (when (fx= (atomic-fxbox-ref c.closed-b (memory-order sequentially-consistent)) 0)
                          (mutex-lock! c.tx-mu)
                          (let ((unlocked? #f))
                            (unwind-protect
                              (begin
                                (atomic-fxbox-set! c.tx-sleeping 1 (memory-order sequentially-consistent))
                                (if (and (lf-queue-empty? c.tx-q)
                                         (fx= (atomic-fxbox-ref c.closed-b (memory-order sequentially-consistent)) 0)
                                         (fx= (atomic-fxbox-ref c.abort-b (memory-order sequentially-consistent)) 0))
                                  (begin (set! unlocked? #t) (mutex-unlock! c.tx-mu c.tx-cv))
                                  (begin (set! unlocked? #t) (mutex-unlock! c.tx-mu))))
                              (unless unlocked? (mutex-unlock! c.tx-mu))))
                          (atomic-fxbox-set! c.tx-sleeping 0 (memory-order sequentially-consistent))
                          (loop)))))))))
          (lambda ()
            (drain-and-recycle-tx-q! c)
            (completion-try-post! c.tx-done #t))))))
  (void))

;; Atomic inflight reservation + post-enqueue closed recheck eliminates the
;; close-vs-enqueue TX slab orphan race without double-recycling caller slabs.
(def (enqueue-tx-item! (counters : :vector) (c : peer-channel) item (fbytes : :fixnum)) => :void
  (atomic-fxbox-fetch-add! c.tx-inflight 1 (memory-order acquire-release))
  (unwind-protect
    (begin
      (when (fx= (atomic-fxbox-ref c.closed-b (memory-order sequentially-consistent)) 1)
        (error "peer channel closed" c.peer-did))
      (lf-queue-enqueue! c.tx-q item)
      (if (fx= (atomic-fxbox-ref c.closed-b (memory-order sequentially-consistent)) 1)
        (begin
          (drain-and-recycle-tx-q! c)
          (void))
        (begin
          (atomic-fxbox-fetch-add! (vector-ref counters 0) 1 (memory-order sequentially-consistent))
          (atomic-fxbox-fetch-add! (vector-ref counters 1) fbytes (memory-order relaxed))
          (if (fx= (atomic-fxbox-ref c.tx-sleeping (memory-order sequentially-consistent)) 1)
            (begin
              (atomic-fxbox-fetch-add! (vector-ref counters 5) 1 (memory-order relaxed))
              (%with-tx-mu c.tx-mu
                (condition-variable-signal! c.tx-cv)))
            (atomic-fxbox-fetch-add! (vector-ref counters 6) 1 (memory-order relaxed)))
          (void))))
    (let ((prev (atomic-fxbox-fetch-add! c.tx-inflight -1 (memory-order acquire-release))))
      (when (and (fx= prev 1)
                 (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1))
        (%with-tx-mu c.tx-mu
          (condition-variable-broadcast! c.tx-cv))))))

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
       (lambda (_e) #f)
       (lambda ()
         (enqueue-tx-item! counters c capsule-u8 (fx+ 4 +efg-compact-graft-bytes+))
         (when (efg-store? fabric-opt)
           (efg-record-channel-tx!
             fabric-opt (fxmax 0 (fx- raw-kv-bytes +efg-compact-graft-bytes+))))
         #t)))))

;; RT-26: Exact-once atomic channel teardown waiting on condvar until `tx-inflight == 0`
;; (eliminating 256-yield timeout) and keeping queue drain strictly inside `(when first?)`
;; after graceful `tx-done` completion (eliminating double-close flush theft!).
(def (close-data-channel! (c : peer-channel) (abort? : :boolean) (fabric-opt #f)) => :void
  (when abort? (atomic-fxbox-set! c.abort-b 1 (memory-order sequentially-consistent)))
  (let ((first? (fx= (atomic-fxbox-swap! c.closed-b 1 (memory-order sequentially-consistent)) 0)))
    (signal-channel-tx! c)
    (when first?
      (mutex-lock! c.tx-mu)
      (let ((unlocked? #f))
        (unwind-protect
          (let wait-inflight ()
            (if (fx> (atomic-fxbox-ref c.tx-inflight (memory-order acquire)) 0)
              (begin
                (set! unlocked? #t)
                (mutex-unlock! c.tx-mu c.tx-cv)
                (mutex-lock! c.tx-mu)
                (set! unlocked? #f)
                (wait-inflight))
              (begin (set! unlocked? #t) (mutex-unlock! c.tx-mu))))
          (unless unlocked? (mutex-unlock! c.tx-mu))))
      (unless abort? (with-catch void (lambda () (completion-wait! c.tx-done))))
      (with-catch void (lambda () (Writer-close c.writer)))
      (when abort? (with-catch void (lambda () (Connection-close (Stream-connection c.stream)))))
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
          (atomic-fxbox-fetch-add! (peer-channel-waiter-live (:- ch peer-channel)) -1 (memory-order relaxed))))
      (let ((target-th (vector-ref entry 0))
            (dead-did  (vector-ref entry 1))
            (req-seqno (vector-ref entry 2))
            (proto     (vector-ref entry 3))
            (dest-h    (vector-ref entry 4)))
        (when (and target-th req-seqno)
          (atomic-fxbox-fetch-add! disconnect-wakeups 1 (memory-order relaxed))
          (with-catch void
            (lambda ()
              (thread-send-fast! target-th
                (Envelope source:   dest-h
                          dest:     (Handle host-did rname)
                          message:  (list '__kont_peer_disconnected dead-did)
                          protocol: proto
                          continue: req-seqno
                          options:  #f)))))))))

(def (deliver-fast-rpc-disconnect! (fast-rpc-waiters : ConcurrentTable)
                                   (disconnect-wakeups : :t)
                                   (seq : :fixnum)
                                   (ev : :vector))
  => :void
  (when (fx= (atomic-fxbox-swap! (vector-ref ev 2) 1 (memory-order acquire-release)) 0)
    (concurrent-table-delete! fast-rpc-waiters seq)
    (let ((ch (vector-ref ev 3)))
      (when (peer-channel? ch)
        (atomic-fxbox-fetch-add! (peer-channel-waiter-live (:- ch peer-channel)) -1 (memory-order relaxed))))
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
  (let ((enq  (atomic-fxbox-ref c.waiter-enq (memory-order relaxed)))
        (live (atomic-fxbox-ref c.waiter-live (memory-order relaxed))))
    (when (and (fx> enq 128) (fx> enq (fx+ (fx* live 2) 64)))
      (when (fx= (atomic-fxbox-swap! c.waiter-trim-b 1 (memory-order acquire-release)) 0)
        (dynamic-wind void
          (lambda ()
            (let lp ((k 0) (kept 0))
              (if (fx>= k enq)
                (atomic-fxbox-set! c.waiter-enq kept (memory-order release))
                (let-values (((ok? key) (lf-queue-try-dequeue! c.waiter-q)))
                  (if (not ok?)
                    (atomic-fxbox-set! c.waiter-enq kept (memory-order release))
                    (let ((e (%waiter-live-entry-tx reply-waiters fast-rpc-waiters key)))
                      (if (not e)
                        (lp (fx+ k 1) kept)
                        (if (fx= (atomic-fxbox-ref c.closed-b (memory-order sequentially-consistent)) 1)
                          (begin
                            (if (string? key)
                              (deliver-disconnect-entry! reply-waiters disconnect-wakeups host-did
                                                         (:- key :string) (:- e :vector))
                              (deliver-fast-rpc-disconnect! fast-rpc-waiters disconnect-wakeups
                                                            (:- key :fixnum) (:- e :vector)))
                            (lp (fx+ k 1) kept))
                          (begin
                            (lf-queue-enqueue! c.waiter-q key)
                            (when (fx= (atomic-fxbox-ref c.closed-b (memory-order sequentially-consistent)) 1)
                              (let ((e2 (%waiter-live-entry-tx reply-waiters fast-rpc-waiters key)))
                                (when e2
                                  (if (string? key)
                                    (deliver-disconnect-entry! reply-waiters disconnect-wakeups host-did
                                                               (:- key :string) (:- e2 :vector))
                                    (deliver-fast-rpc-disconnect! fast-rpc-waiters disconnect-wakeups
                                                                  (:- key :fixnum) (:- e2 :vector))))))
                            (lp (fx+ k 1) (fx+ kept 1)))))))))))
          (lambda () (atomic-fxbox-set! c.waiter-trim-b 0 (memory-order release))))))))
