;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: t/yanxu/Server
;;; Feature:   NativeActorTransportStageProtocol
;;;
;;; Fast zero-GPU `Std.Testing` Property-Based Testing, O-const Complexity,
;;; Microbenchmark & Adversarial Multi-Actor Concurrency Suite verifying
;;; `NativeActorTransportStageProtocol` (`REQ-NATSP-1..6`):
;;;   - Zero-condvar inline-atomic Treiber KV-slab staging, Dekker `Completion`
;;;     wakeup, non-negative live accounting & zero-leak late-arrival release
;;;     (`server/actor-protocol/pd-slab-stage.ss`).
;;;   - Native `actor-thread` per-peer TX coalescing writer Actor, 128B-isolated
;;;     inline MOP atomic `peer-channel`, single-winner Dekker `1 -> 0` CAS
;;;     mailbox wakeup, and zero-condvar `inflight-done` completion teardown
;;;     (`server/actor-protocol/ensemble-peer-tx.ss`).

(export NativeActorTransportStageSpec.
        native-actor-transport-stage-protocol-pbt-test
        native-actor-transport-stage-protocol-unit-test)

(import :std/test
        :std/io
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/threads
        :std/ensemble/network
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/server/actor-protocol/slab-buffer-pool
        :tao3k/kontinuum/server/actor-protocol/pd-slab-stage
        :tao3k/kontinuum/server/actor-protocol/ensemble-peer-tx)

(defstruct natsp-sink-stream
  ((writes-box : :t)
   (bytes-box  : :t))
  final: #t)

(defmethod {close natsp-sink-stream} (lambda (_s) (void)))
(defmethod {address natsp-sink-stream} (lambda (_s) #f))
(defmethod {network natsp-sink-stream} (lambda (_s) #f))
(defmethod {open-stream! natsp-sink-stream} (lambda (s _p) (cast Stream s)))
(defmethod {peer natsp-sink-stream} (lambda (_s) "did:natsp:peer"))
(defmethod {peer-address natsp-sink-stream} (lambda (_s) #f))
(defmethod {connection natsp-sink-stream} (lambda (s) (cast Connection s)))
(defmethod {direction natsp-sink-stream} (lambda (_s) 'outbound))
(defmethod {expire natsp-sink-stream} (lambda (_s) #f))
(defmethod {id natsp-sink-stream} (lambda (_s) 1))
(defmethod {protocol natsp-sink-stream} (lambda (_s) "natsp-test"))
(defmethod {reader natsp-sink-stream} (lambda (s) s))
(defmethod {writer natsp-sink-stream} (lambda (s) s))
(defmethod {set-input-timeout! natsp-sink-stream} (lambda (_s _t) (void)))
(defmethod {set-output-timeout! natsp-sink-stream} (lambda (_s _t) (void)))
(defmethod {read natsp-sink-stream} (lambda (_s _out _st _en _min) 0))
(defmethod {write natsp-sink-stream}
  (lambda (s _in st en)
    (let ((n (fx- en st)))
      (atomic-fxbox-fetch-add! (natsp-sink-stream-writes-box s) 1 (memory-order relaxed))
      (atomic-fxbox-fetch-add! (natsp-sink-stream-bytes-box s) n (memory-order relaxed))
      n)))

(def (%make-natsp-sink-channel (peer-did : :string := "did:natsp:peer"))
  (let* ((ds (make-natsp-sink-stream (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
         (ch (new-peer-channel-from-io peer-did ds ds ds)))
    (values ds ch)))

(def (%make-natsp-counters)
  (vector (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
          (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
          (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (%stat-ref (alist : :list) (k : :symbol)) => :fixnum
  (let ((p (assq k alist)))
    (if p (:- (cdr p) :fixnum) 0)))

(def %bench-peer-ch
  (let-values (((_ds ch) (%make-natsp-sink-channel "did:natsp:bench")))
    ch))

(def %bench-tx-counters (%make-natsp-counters))
(def %bench-frame-u8 (make-u8vector 64 7))
(def %bench-slab-u8 (make-u8vector 32 9))

(.def (NativeActorTransportStageEngine. @ [AlgorithmEngineBase.])
  feature-name: 'native-actor-transport-stage-protocol
  execute: (lambda (_input)
             (not (peer-channel-closed? %bench-peer-ch))))

(define-algorithm-spec NativeActorTransportStageSpec. [AlgorithmVerificationSpec.]
  (engine: NativeActorTransportStageEngine.)
  (feature: 'native-actor-transport-stage-protocol)

  (properties
    (property "treiber-slab-stage-exact-conservation-and-nonneg-live"
      (spec)
      (trials: 32)
      (seed: 851)
      ((n (gen-fixnum-range 1 8)))
      (let* ((stage-id  (string-append "natsp-pbt-stage-" (number->string n)))
             (stream-id (fx+ 40000 n))
             (peer-did  "did:natsp:pbt")
             (base-live (%stat-ref (pd-slab-stage-stats) 'live-slabs)))
        (let lp ((i 0))
          (when (fx< i n)
            (pd-slab-stage-put! stage-id peer-did stream-id i (make-u8vector 32 i))
            (lp (fx+ i 1))))
        (let ((mid-live (%stat-ref (pd-slab-stage-stats) 'live-slabs)))
          (let-values (((sl cnt bts) (pd-slab-stage-take! stage-id stream-id n
                                                          timeout-s: 0.2 peer-did: peer-did)))
            (let-values (((ok2? _sl2 cnt2 _bts2)
                          (pd-slab-stage-try-take-ready! stage-id stream-id 1)))
              (let ((end-live (%stat-ref (pd-slab-stage-stats) 'live-slabs)))
                (and (fx>= mid-live base-live)
                     (fx= cnt n)
                     (fx= (length sl) n)
                     (fx= bts (fx* n 32))
                     (not ok2?)
                     (fx= cnt2 0)
                     (fx= end-live base-live))))))))

    (property "slab-stage-pool-recycling-on-disconnect-purge-zero-leak"
      (spec)
      (trials: 24)
      (seed: 852)
      ((n (gen-fixnum-range 1 6)))
      (let* ((stage-id  (string-append "natsp-pbt-pool-" (number->string n)))
             (stream-id (fx+ 50000 n))
             (peer-did  "did:natsp:purge")
             (pool      (make-slab-pool 64 16))
             (rec0      (%stat-ref (pd-slab-stage-stats) 'recycled-total)))
        (pd-slab-stage-bind-pool! stage-id pool)
        (let lp ((i 0))
          (when (fx< i n)
            (let-values (((buf _from-pool?) (slab-pool-acquire! pool 64)))
              (pd-slab-stage-put! stage-id peer-did stream-id i buf))
            (lp (fx+ i 1))))
        (let* ((purged (pd-slab-stage-purge-peer! peer-did stage-id: stage-id))
               (rec1   (%stat-ref (pd-slab-stage-stats) 'recycled-total)))
          (pd-slab-stage-bind-pool! stage-id #f)
          (and (fx= purged n)
               (fx= (fx- rec1 rec0) n)))))

    (property "inline-atomic-peer-channel-close-idempotence-and-waiter-balance"
      (spec)
      (trials: 24)
      (seed: 853)
      ((k (gen-fixnum-range 1 12)))
      (let-values (((_ds ch) (%make-natsp-sink-channel "did:natsp:pbt-ch")))
        (let lp ((i 0))
          (when (fx< i k)
            (peer-channel-waiter-live-add! ch 1)
            (peer-channel-waiter-enq-add! ch 1)
            (lp (fx+ i 1))))
        (let lp2 ((i 0))
          (when (fx< i k)
            (peer-channel-waiter-live-add! ch -1)
            (lp2 (fx+ i 1))))
        (let ((open0? (not (peer-channel-closed? ch))))
          (close-data-channel! ch #t)
          (close-data-channel! ch #t)
          (and open0?
               (peer-channel-closed? ch)
               (peer-channel-aborted? ch)
               (lf-queue-empty? (peer-channel-tx-q ch)))))))

  (complexity
    (law "inline-atomic-peer-channel-closed-read-O-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let-values (((_ds ch) (%make-natsp-sink-channel "did:natsp:cx")))
          (do ((i 0 (fx+ i 1))) ((fx= i (fxmin n 64)))
            (peer-channel-waiter-live-add! ch 1))
          ch))
      (op: (ch _sz)
        (peer-channel-closed? ch))))

  (benchmarks
    (benchmark "zero-condvar-treiber-slab-put-and-take"
      (spec)
      (iters: 3000)
      (warmup: 300)
      (samples: 3)
      (setup: () (make-atomic-fxbox 1000))
      (op: (seq-b)
        (let ((sid (atomic-fxbox-fetch-add! seq-b 1 (memory-order relaxed))))
          (pd-slab-stage-put! "natsp-bench-stage" "did:natsp:b" sid 0 %bench-slab-u8)
          (pd-slab-stage-try-take-ready! "natsp-bench-stage" sid 1))))

    (benchmark "inline-atomic-peer-channel-enqueue-and-dequeue"
      (spec)
      (iters: 10000)
      (warmup: 1000)
      (samples: 3)
      (setup: ()
        (let-values (((_ds ch) (%make-natsp-sink-channel "did:natsp:tx-bench")))
          ch))
      (op: (ch)
        (enqueue-tx-item! %bench-tx-counters ch %bench-frame-u8 68)
        (lf-queue-try-dequeue! (peer-channel-tx-q ch))))))

(define-algorithm-test-suite native-actor-transport-stage-protocol-pbt-test
  "Native Actor Transport & Staging Zero-Condvar PBT, O-const Complexity & Microbench"
  NativeActorTransportStageSpec.)

(def native-actor-transport-stage-protocol-unit-test
  (test-suite "Native Actor Transport & Staging Adversarial Multi-Actor Interleaving Suite"
    (test-case "treiber-slab-stage-concurrent-producers-wake-completion-immediately"
      (let* ((stage-id  "natsp-unit-wake")
             (stream-id 77001)
             (peer-did  "did:natsp:wake")
             (base-live (%stat-ref (pd-slab-stage-stats) 'live-slabs))
             (t0        (exact->inexact (time->seconds (current-time)))))
        (let ((prods
               (let lp ((i 0) (acc '()))
                 (if (fx>= i 4) acc
                   (lp (fx+ i 1)
                       (cons (spawn
                               (lambda ()
                                 (thread-yield!)
                                 (pd-slab-stage-put! stage-id peer-did stream-id i
                                                     (make-u8vector 64 (fx+ i 1)))))
                             acc))))))
          (let-values (((sl cnt bts)
                        (pd-slab-stage-take! stage-id stream-id 4
                                             timeout-s: 3.0 peer-did: peer-did)))
            (for-each thread-join! prods)
            (let ((elapsed (- (exact->inexact (time->seconds (current-time))) t0)))
              (check cnt => 4)
              (check (length sl) => 4)
              (check bts => 256)
              ;; Must wake via Completion far faster than the 3.0s deadline
              (check (< elapsed 1.0) => #t)
              (check (%stat-ref (pd-slab-stage-stats) 'live-slabs) => base-live))))))

    (test-case "native-tx-actor-dekker-wake-coalescing-and-double-graceful-close"
      (let-values (((ds ch) (%make-natsp-sink-channel "did:natsp:tx-graceful")))
        (let ((ctrs (%make-natsp-counters)))
          (spawn-channel-tx-actor! ctrs ch (lambda (_c) (void)) #t)
          ;; Allow TX Actor to enter sleeping state once before burst
          (thread-yield!)
          (let ((prods
                 (let lp ((i 0) (acc '()))
                   (if (fx>= i 4) acc
                     (lp (fx+ i 1)
                         (cons (spawn
                                 (lambda ()
                                   (let lp2 ((k 0))
                                     (when (fx< k 64)
                                       (enqueue-tx-item! ctrs ch (make-u8vector 32 k) 36)
                                       (lp2 (fx+ k 1))))))
                               acc))))))
            (for-each thread-join! prods))
          ;; Concurrent double graceful close: all 256 frames MUST flush before exit!
          (let ((c1 (spawn (lambda () (close-data-channel! ch #f))))
                (c2 (spawn (lambda () (close-data-channel! ch #f)))))
            (thread-join! c1)
            (thread-join! c2))
          (check (peer-channel-closed? ch) => #t)
          (check (lf-queue-empty? (peer-channel-tx-q ch)) => #t)
          (check (atomic-fxbox-ref (vector-ref ctrs 3) (memory-order acquire)) => 256)
          (check (fx> (atomic-fxbox-ref (natsp-sink-stream-writes-box ds) (memory-order acquire)) 0) => #t)
          ;; Coalesced batches should be <= total flushed frames
          (check (fx<= (atomic-fxbox-ref (vector-ref ctrs 2) (memory-order acquire)) 256) => #t))))

    (test-case "native-tx-actor-abortive-close-vs-producer-storm-zero-orphan"
      (let-values (((_ds ch) (%make-natsp-sink-channel "did:natsp:tx-abort")))
        (let ((ctrs (%make-natsp-counters)))
          (spawn-channel-tx-actor! ctrs ch (lambda (_c) (void)) #t)
          (let ((t-close (spawn (lambda ()
                                  (thread-yield!)
                                  (close-data-channel! ch #t))))
                (t-prods (let lp ((i 0) (acc '()))
                           (if (fx>= i 4) acc
                             (lp (fx+ i 1)
                                 (cons (spawn
                                         (lambda ()
                                           (let lp2 ((k 0))
                                             (when (fx< k 150)
                                               (with-catch void
                                                 (lambda ()
                                                   (enqueue-tx-item! ctrs ch (make-u8vector 24 k) 28)))
                                               (lp2 (fx+ k 1))))))
                                       acc))))))
            (thread-join! t-close)
            (for-each thread-join! t-prods)
            (check (peer-channel-closed? ch) => #t)
            (check (peer-channel-aborted? ch) => #t)
            (check (lf-queue-empty? (peer-channel-tx-q ch)) => #t)))))))
