;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite verifying Single-Authority Yuanxu Features:
;;;   1. `(concurrency +actor-worker-pool)` draft staging over the persistent pool
;;;   2. `(concurrency +fiber-continuation-lane)` (`FiberContinuationLaneIface`)
;;;   3. `(concurrency +actor-executor)` (`ActorExecutorIface`)
;;;   4. Physical deletion of the three retired `server/compute-plane/` files.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/concurrency/features/fiber-continuation-lane/types
        :tao3k/kontinuum/runtime/concurrency/features/fiber-continuation-lane/lane
        :tao3k/kontinuum/runtime/concurrency/features/fiber-continuation-lane/objects
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/types
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/objects)

(export runtime-actor-executor-worker-chain-features-pbt-test)

(def runtime-actor-executor-worker-chain-features-pbt-test
  (test-suite "Single-Authority Runtime ActorWorkerPool/FiberContinuationLane/ActorExecutor PBT"

    (test-case "1. (concurrency +actor-worker-pool) draft staging clamps every job into its stride"
      (let* ((pool (create-actor-worker-pool 2))
             (stride 8)
             (n 24)
             (jobs (make-vector n #f))
             (out-drafts (make-s32vector (* n stride) 0))
             (out-lens (make-s32vector n -1)))
        (let lp ((i 0))
          (when (< i n)
            (when (odd? i)
              (let ((hist (make-s32vector 16 0)))
                (let fill ((k 0))
                  (when (< k 16)
                    (s32vector-set! hist k (modulo (+ k i) 5))
                    (fill (+ k 1))))
                (vector-set! jobs i (vector hist 16 (modulo i 12) 0 #f))))
            (lp (+ i 1))))
        (actor-pool-stage-spec-drafts! pool jobs out-drafts out-lens stride)
        (let lp ((i 0))
          (when (< i n)
            (let ((len (s32vector-ref out-lens i)))
              (check (and (>= len 0) (<= len stride)) => #t)
              (when (even? i) (check len => 0)))
            (lp (+ i 1))))
        (actor-worker-pool-close! pool)
        (check (actor-worker-pool-closed? pool) => #t)
        (check (boolean? (actor-pool-pin-performance-lane!)) => #t)))

    (test-case "2. (concurrency +fiber-continuation-lane) scheduler lifecycle is exact-once"
      (let* ((iface (.@ ConcurrencyFiberContinuationLaneExports fiber-continuation-lane-iface))
             (sched (FiberContinuationLaneIface-create-scheduler iface 'pbt-fiber-lane 16)))
        (check (FiberContinuationLaneIface? iface) => #t)
        (check (FiberContinuationLaneIface-suspended-count iface sched) => 0)
        (let-values (((st v) (FiberContinuationLaneIface-run-fiber! iface sched 1 (lambda () 42))))
          (check st => 'done)
          (check v => 42))
        (check (fixnum? (FiberContinuationLaneIface-close-scheduler! iface sched)) => #t)
        (check (actor-exec-continuation-scheduler-closed? sched) => #t)
        (check (list? (FiberContinuationLaneIface-metrics iface)) => #t)))

    (test-case "3. (concurrency +actor-executor) parallel range covers every index exactly once"
      (let ((iface (.@ ConcurrencyActorExecutorExports actor-executor-iface)))
        (check (ActorExecutorIface? iface) => #t)
        (let* ((n 257)
               (hits (make-vector n 0)))
          (ActorExecutorIface-parallel-range!
            iface 'pbt n
            (lambda (_tid _sbuf lo hi)
              (let lp ((i lo))
                (when (< i hi)
                  (vector-set! hits i (+ 1 (vector-ref hits i)))
                  (lp (+ i 1))))))
          (let lp ((i 0))
            (when (< i n)
              (check (vector-ref hits i) => 1)
              (lp (+ i 1)))))
        (let ((m (ActorExecutorIface-metrics iface)))
          (check (or (hash-table? m) (pair? m)) => #t))))

    (test-case "4. Retired compute-plane worker files are physically deleted"
      (for-each
        (lambda (p) (check (file-exists? p) => #f))
        '("server/compute-plane/worker-pool.ss"
          "server/compute-plane/worker-continuation-lane.ss"
          "server/compute-plane/worker-executor.ss")))))
