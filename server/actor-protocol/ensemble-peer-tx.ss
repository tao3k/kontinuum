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

(import :std/io
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/threads
        :std/ensemble/network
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
        peer-channel-waiter-q
        peer-channel-waiter-live
        peer-channel-waiter-enq
        peer-channel-waiter-trim-b
        new-peer-channel
        signal-channel-tx!
        drain-and-recycle-tx-q!
        spawn-channel-tx-actor!
        enqueue-tx-item!
        close-data-channel!)

(def +tx-coalesce-max-frames+ 64)
(def +tx-coalesce-max-bytes+  262144)  ;; 256 KiB coalesced TLS write burst cap
(def +tx-scratch-cap-bytes+   524288)  ;; 512 KiB actor-private reusable TX scratch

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
                     (make-lf-queue) (make-atomic-fxbox 0)
                     (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (signal-channel-tx! (c : peer-channel)) => :void
  (mutex-lock! c.tx-mu)
  (condition-variable-broadcast! c.tx-cv)
  (mutex-unlock! c.tx-mu))

(def (drain-and-recycle-tx-q! (c : peer-channel)) => :void
  (let lp ()
    (let-values (((ok? it) (lf-queue-try-dequeue! c.tx-q)))
      (when ok? (recycle-tx-item! it) (lp))))
  (void))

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
                          (atomic-fxbox-set! c.tx-sleeping 1 (memory-order sequentially-consistent))
                          (if (and (lf-queue-empty? c.tx-q)
                                   (fx= (atomic-fxbox-ref c.closed-b (memory-order sequentially-consistent)) 0)
                                   (fx= (atomic-fxbox-ref c.abort-b (memory-order sequentially-consistent)) 0))
                            (mutex-unlock! c.tx-mu c.tx-cv)
                            (mutex-unlock! c.tx-mu))
                          (atomic-fxbox-set! c.tx-sleeping 0 (memory-order sequentially-consistent))
                          (loop)))))))))
          (lambda ()
            (drain-and-recycle-tx-q! c)
            (completion-try-post! c.tx-done #t))))))
  (void))

(def (enqueue-tx-item! (counters : :vector) (c : peer-channel) item (fbytes : :fixnum)) => :void
  (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1)
    (error "peer channel closed" c.peer-did))
  (lf-queue-enqueue! c.tx-q item)
  (atomic-fxbox-fetch-add! (vector-ref counters 0) 1 (memory-order sequentially-consistent))
  (atomic-fxbox-fetch-add! (vector-ref counters 1) fbytes (memory-order relaxed))
  (if (fx= (atomic-fxbox-ref c.tx-sleeping (memory-order sequentially-consistent)) 1)
    (begin
      (atomic-fxbox-fetch-add! (vector-ref counters 5) 1 (memory-order relaxed))
      (mutex-lock! c.tx-mu)
      (condition-variable-signal! c.tx-cv)
      (mutex-unlock! c.tx-mu))
    (atomic-fxbox-fetch-add! (vector-ref counters 6) 1 (memory-order relaxed))))

(def (close-data-channel! (c : peer-channel) (abort? : :boolean)) => :void
  (when abort? (atomic-fxbox-set! c.abort-b 1 (memory-order sequentially-consistent)))
  (atomic-fxbox-set! c.closed-b 1 (memory-order sequentially-consistent))
  (signal-channel-tx! c)
  (unless abort? (with-catch void (lambda () (completion-wait! c.tx-done))))
  (with-catch void (lambda () (Writer-close c.writer)))
  (when abort? (with-catch void (lambda () (Connection-close (Stream-connection c.stream)))))
  (void))
