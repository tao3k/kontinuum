;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite verifying Single-Authority Yuanxu Features:
;;;   1. `(concurrency +actor-worker-pool)` draft staging over the persistent pool
;;;   2. `(concurrency +actor-continuation-lane)` (`ActorContinuationLaneIface`)
;;;   3. `(concurrency +actor-executor)` (`ActorExecutorIface`)
;;;   4. Physical deletion of the three retired `server/compute-plane/` files.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/types
        :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
        :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/objects
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/types
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/objects)

(export runtime-actor-executor-worker-chain-features-pbt-test)

(def runtime-actor-executor-worker-chain-features-pbt-test
  (test-suite "Single-Authority Runtime ActorWorkerPool/ActorContinuationLane/ActorExecutor PBT"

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

    (test-case "2. (concurrency +actor-continuation-lane) scheduler lifecycle is exact-once"
      (let* ((iface (.@ ConcurrencyActorContinuationLaneExports actor-continuation-lane-iface))
             (sched (ActorContinuationLaneIface-create-scheduler iface 'pbt-fiber-lane 16)))
        (check (ActorContinuationLaneIface? iface) => #t)
        (check (ActorContinuationLaneIface-suspended-count iface sched) => 0)
        (let-values (((st v) (ActorContinuationLaneIface-run-actor! iface sched 1 (lambda () 42))))
          (check st => 'done)
          (check v => 42))
        ;; Hot fiber (priority=1) continues under hard pressure, while normal fiber (priority=0) yields
        (let-values (((st-hot v-hot)
                      (ActorContinuationLaneIface-run-actor!
                        iface sched 1
                        (lambda () (actor-exec-maybe-preempt-on-pressure! sched 2 1)))))
          (check st-hot => 'done)
          (check v-hot => 'continued))
        (let-values (((st-y _fb)
                      (ActorContinuationLaneIface-run-actor!
                        iface sched 0
                        (lambda ()
                          (let ((r (actor-exec-maybe-preempt-on-pressure! sched 2 0)))
                            (list 'first-id r))))))
          (check st-y => 'suspended))
        ;; Equal-priority tie-break must preserve FIFO ascending fiber-ID resumption order
        (let-values (((st-y2 _fb2)
                      (ActorContinuationLaneIface-run-actor!
                        iface sched 0
                        (lambda ()
                          (let ((r (actor-exec-maybe-preempt-on-pressure! sched 2 0)))
                            (list 'second-id r))))))
          (check st-y2 => 'suspended)
          (check (ActorContinuationLaneIface-suspended-count iface sched) => 2)
          (let-values (((drained outs) (actor-exec-drain-mem-preempted! sched 0 4)))
            (check drained => 2)
            (check (map (lambda (o) (suspended-actor-id (car o))) outs) => '(1 2)))
          (check (ActorContinuationLaneIface-suspended-count iface sched) => 0))
        ;; Higher-priority suspended fiber MUST drain BEFORE lower-priority fiber when `max-resume = 1`
        (let-values (((st-lo _f-lo)
                      (ActorContinuationLaneIface-run-actor!
                        iface sched 0
                        (lambda () (actor-exec-maybe-preempt-on-pressure! sched 2 0) 'low-prio)))
                     ((st-hi _f-hi)
                      (ActorContinuationLaneIface-run-actor!
                        iface sched 2
                        (lambda () (actor-exec-maybe-preempt-on-pressure! sched 2 0) 'high-prio))))
          (check st-lo => 'suspended)
          (check st-hi => 'suspended)
          (let-values (((dr1 outs1) (actor-exec-drain-mem-preempted! sched 0 1))
                       ((dr2 outs2) (actor-exec-drain-mem-preempted! sched 0 1)))
            (check dr1 => 1)
            (check dr2 => 1)
            (check (suspended-actor-priority (caar outs1)) => 2)
            (check (suspended-actor-priority (caar outs2)) => 0)))
        (let ((m (ActorContinuationLaneIface-metrics iface)))
          (check (list? m) => #t)
          (check (> (cdr (assoc "lane_c_yields" m)) 0) => #t)
          (check (> (cdr (assoc "lane_c_resumes" m)) 0) => #t))
        (check (fixnum? (ActorContinuationLaneIface-close-scheduler! iface sched)) => #t)
        (check (actor-exec-continuation-scheduler-closed? sched) => #t)))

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
        ;; Pressure residency hook throttling `req-w` below requested workers must record throttle telemetry
        ;; AND `actor-exec-submit-overlap!` must honor positive `workers-override`
        (let ((before-thr (actor-exec-pressure-throttles))
              (cb-hits 0)
              (last-req-w -1)
              (ov-w (if (= (actor-exec-pool-workers) 3) 5 3)))
          (unwind-protect
            (begin
              (actor-exec-register-residency-policy!
                (lambda () (values #t #t 1))
                (lambda (req-w _a _m _p)
                  (set! last-req-w req-w)
                  (if (> req-w 1) 1 req-w))
                (lambda (_tag _a _m _p) #t)
                (lambda () (set! cb-hits (+ cb-hits 1))))
              (ActorExecutorIface-parallel-range!
                iface 'pbt-throttle 32 (lambda (_tid _sbuf _lo _hi) (void)))
              (check (> (actor-exec-pressure-throttles) before-thr) => #t)
              (check (> cb-hits 0) => #t)
              (let ((h (actor-exec-submit-overlap! 8 (lambda (_tid _sb _lo _hi) (void)) 0 ov-w)))
                (check (actor-exec-await-overlap! h) => 1)
                (check last-req-w => ov-w))
              ;; Zero effective workers from residency hook MUST still clamp via `(fxmax 1 eff-w)` to >= 1 worker
              (actor-exec-register-residency-policy!
                (lambda () (values #t #t 1))
                (lambda (_req-w _a _m _p) 0)
                (lambda (_tag _a _m _p) #t)
                (lambda () (void)))
              (let* ((ran 0)
                     (h0 (actor-exec-submit-overlap! 4 (lambda (_tid _sb lo hi) (set! ran (+ ran (- hi lo)))) 0 2)))
                (check (actor-exec-await-overlap! h0) => 1)
                (check ran => 4)))
            (actor-exec-register-residency-policy!
              (lambda () (values #t #t 0))
              (lambda (req-w _a _m _p) req-w)
              (lambda (_tag _a _m _p) #t)
              (lambda () (void)))))
        ;; Explicit positive `lanes-override` must override policy default in `actor-exec-start-io-lanes!`
        (unwind-protect
          (begin
            (actor-exec-shutdown-io-lanes!)
            (let* ((m         (ActorExecutorIface-metrics iface))
                   (pol-lanes (or (and (hash-table? m) (hash-get m "io_prefetch_lanes_configured")) 2))
                   (ov-lanes  (if (= pol-lanes 2) 3 2)))
              (check (actor-exec-start-io-lanes! ov-lanes) => ov-lanes)))
          (actor-exec-shutdown-io-lanes!))
        (let ((m (ActorExecutorIface-metrics iface)))
          (check (or (hash-table? m) (pair? m)) => #t)
          (let ((ws-cnt (if (hash-table? m)
                          (or (hash-get m "lane_a_ws_waves") 0)
                          (let ((p (assoc "lane_a_ws_waves" m)))
                            (if p (cdr p) 0)))))
            (check (> ws-cnt 0) => #t)))))

    (test-case "4. Retired compute-plane worker files are physically deleted"
      (for-each
        (lambda (p) (check (file-exists? p) => #f))
        '("server/compute-plane/worker-pool.ss"
          "server/compute-plane/worker-continuation-lane.ss"
          "server/compute-plane/worker-executor.ss")))))
