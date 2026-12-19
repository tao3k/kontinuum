;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/t/yanxu/Server/compute-plane-executor-lifecycle-pbt-test
;;; Feature:   Declarative Std.Testing PBT, O(1) Complexity & Benchmark Suite for
;;;            Modular Three-Lane Compute-Plane Executor & Delimited-Continuation
;;;            Actor Lifecycle Closure.

(import :std/test
        :std/sync/atomic
        :std/sync/completion
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/runtime/concurrency/continuation-core
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/runtime/concurrency/features/worker-io-lane/lane
        :tao3k/kontinuum/runtime/concurrency/features/fiber-continuation-lane/lane
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor)

(export compute-plane-executor-lifecycle-spec-test
        compute-plane-executor-lifecycle-pbt-test)

(def (park-mem-preempted-with-resource! sched prio acq-b drp-b tag)
  (actor-exec-run-fiber!
    sched prio
    (lambda ()
      (atomic-fxbox-fetch-add! acq-b 1 (memory-order acquire-release))
      (with-continuation-resource
        'tracked-affine-slab
        (cons acq-b drp-b)
        (lambda (p)
          (atomic-fxbox-fetch-add! (car p) 1 (memory-order acquire-release))
          (void))
        (lambda (p)
          (atomic-fxbox-fetch-add! (cdr p) 1 (memory-order acquire-release))
          (void))
        (lambda ()
          (let ((ev (actor-exec-fiber-yield! sched 'mem-pressure tag)))
            (cons tag ev)))))))

(define-algorithm-spec ComputePlaneExecutorLifecycleSpec. [AlgorithmVerificationSpec.]
  (engine: ComputePlaneExecutorEngine.)
  (feature: 'compute-plane-three-lane-executor)

  (properties
    (property "lane-b-submit-shutdown-restart-conserves-completions" (spec)
      (trials: 12)
      (seed: 101)
      ((n-jobs  (gen-fixnum-range 1 8))
       (n-lanes (gen-fixnum-range 1 4)))
      (actor-exec-reset!)
      (let* ((pol (make-concurrency-profile-desc 'pbt-io 2 64 4 4 4 64 2 2 192 n-lanes 1))
             (_   (actor-exec-install-policy! pol +ref-mem-envelope-unbounded+))
             (started (actor-exec-start-io-lanes!))
             (comps
               (let lp ((i 0) (acc '()))
                 (if (fx>= i n-jobs)
                   (reverse acc)
                   (let ((idx i))
                     (lp (fx+ i 1)
                         (cons (actor-exec-io-submit! 'pbt-work (lambda () (fx* idx 3))) acc)))))))
        (let ((all-ok?
                (let chk ((i 0) (xs comps))
                  (if (null? xs)
                    #t
                    (let ((v (completion-wait! (car xs))))
                      (and (pair? v) (eq? (car v) 'ok) (fx= (cdr v) (fx* i 3))
                           (chk (fx+ i 1) (cdr xs))))))))
          (actor-exec-shutdown-io-lanes!)
          (actor-exec-shutdown-io-lanes!)
          (let ((m (actor-exec-metrics)))
            (and all-ok?
                 (fx= started n-lanes)
                 (not (actor-exec-io-channel))
                 (not (actor-exec-io-closing?))
                 (fx= (hash-get m "io_prefetch_lanes_active") 0)
                 (fx= (hash-get m "lane_b_submitted") n-jobs)
                 (fx= (hash-get m "lane_b_completed") n-jobs)
                 (fx= (hash-get m "lane_b_rejected") 0))))))

    (property "lane-c-drain-dirty-actors-aborts-and-conserves-affine-resources" (spec)
      (trials: 24)
      (seed: 202)
      ((n-clean (gen-fixnum-range 1 5))
       (n-dirty (gen-fixnum-range 1 5)))
      (let* ((sched (create-kont-fiber-scheduler 'pbt-drain-sched 64))
             (acq-b (make-atomic-fxbox 0))
             (drp-b (make-atomic-fxbox 0))
             (clean-fbs
               (let lp ((i 0) (acc '()))
                 (if (fx>= i n-clean)
                   (reverse acc)
                   (let-values (((st fb) (park-mem-preempted-with-resource! sched 2 acq-b drp-b i)))
                     (lp (fx+ i 1) (if (eq? st 'suspended) (cons fb acc) acc))))))
             (dirty-fbs
               (let lp ((i 0) (acc '()))
                 (if (fx>= i n-dirty)
                   (reverse acc)
                   (let-values (((st fb) (park-mem-preempted-with-resource! sched 5 acq-b drp-b (fx+ 100 i))))
                     (when (eq? st 'suspended)
                       (actor-exec-invalidate-fiber! fb))
                     (lp (fx+ i 1) (if (eq? st 'suspended) (cons fb acc) acc)))))))
        (let ((ep-before (actor-exec-fiber-min-parked-epoch sched))
              (cnt-before (actor-exec-fiber-scheduler-suspended-count sched)))
          (let-values (((resumed-cnt outs)
                        (actor-exec-drain-mem-preempted! sched 1 (fx+ n-clean n-dirty))))
            (let ((total-acquired (atomic-fxbox-ref acq-b (memory-order acquire)))
                  (total-dropped (atomic-fxbox-ref drp-b (memory-order acquire)))
                  (cnt-after (actor-exec-fiber-scheduler-suspended-count sched))
                  (ep-after (actor-exec-fiber-min-parked-epoch sched))
                  (all-dirty-aborted?
                    (let chk ((xs dirty-fbs))
                      (or (null? xs)
                          (and (fx= (suspended-fiber-state (car xs)) +FIBER-ABORTED+)
                               (not (suspended-fiber-live-cont (car xs)))
                               (chk (cdr xs)))))))
              (and (fixnum? ep-before)
                   (fx= cnt-before (fx+ n-clean n-dirty))
                   (fx= resumed-cnt n-clean)
                   (fx= (length outs) (fx+ n-clean n-dirty))
                   (fx= total-acquired (fx+ n-clean n-dirty))
                   (fx= total-dropped (fx+ n-clean n-dirty))
                   (fx= cnt-after 0)
                   (not ep-after)
                   all-dirty-aborted?
                   (fx= (length clean-fbs) n-clean)))))))

    (property "lane-c-scheduler-close-drains-all-and-rejects-post-close-park-and-clone" (spec)
      (trials: 20)
      (seed: 303)
      ((n-parked (gen-fixnum-range 1 6))
       (n-clones (gen-fixnum-range 0 3)))
      (let* ((sched (create-kont-fiber-scheduler 'pbt-close-sched 64))
             (acq-b (make-atomic-fxbox 0))
             (drp-b (make-atomic-fxbox 0))
             (parked
               (let lp ((i 0) (acc '()))
                 (if (fx>= i n-parked)
                   (reverse acc)
                   (let-values (((st fb) (park-mem-preempted-with-resource! sched 0 acq-b drp-b i)))
                     (lp (fx+ i 1) (if (eq? st 'suspended) (cons fb acc) acc)))))))
        (let clp ((k 0))
          (when (and (fx< k n-clones) (pair? parked))
            (actor-exec-clone-fiber! sched (car parked))
            (clp (fx+ k 1))))
        (let* ((expected-live (fx+ n-parked n-clones))
               (cnt-pre  (actor-exec-fiber-scheduler-suspended-count sched))
               (aborted1 (actor-exec-continuation-scheduler-close! sched))
               (aborted2 (actor-exec-continuation-scheduler-close! sched))
               (clone-post (actor-exec-clone-fiber! sched (car parked))))
          (let-values (((post-st post-val)
                        (park-mem-preempted-with-resource! sched 0 acq-b drp-b 999)))
            (and (fx= cnt-pre expected-live)
                 (actor-exec-continuation-scheduler-closed? sched)
                 (fx= aborted1 expected-live)
                 (fx= aborted2 0)
                 (fx= (actor-exec-fiber-scheduler-suspended-count sched) 0)
                 (not (actor-exec-fiber-min-parked-epoch sched))
                 (eq? clone-post 'scheduler-closed)
                 (eq? post-st 'scheduler-closed)
                 (not post-val)
                 (fx= (atomic-fxbox-ref acq-b (memory-order acquire)) expected-live)
                 (fx= (atomic-fxbox-ref drp-b (memory-order acquire)) expected-live))))))

    (property "lane-c-capacity-cap-rejects-excess-and-drops-resources" (spec)
      (trials: 16)
      (seed: 404)
      ((cap (gen-fixnum-range 1 5)))
      (let* ((sched (create-kont-fiber-scheduler 'pbt-cap-sched cap))
             (acq-b (make-atomic-fxbox 0))
             (drp-b (make-atomic-fxbox 0)))
        (let lp ((i 0))
          (when (fx< i cap)
            (park-mem-preempted-with-resource! sched 0 acq-b drp-b i)
            (lp (fx+ i 1))))
        (let-values (((ov-st ov-val) (park-mem-preempted-with-resource! sched 0 acq-b drp-b 777)))
          (let ((dropped-on-overflow (atomic-fxbox-ref drp-b (memory-order acquire)))
                (aborted (actor-exec-continuation-scheduler-close! sched)))
            (and (eq? ov-st 'capacity-exceeded)
                 (not ov-val)
                 (fx= dropped-on-overflow 1)
                 (fx= aborted cap)
                 (fx= (atomic-fxbox-ref acq-b (memory-order acquire)) (fx+ cap 1))
                 (fx= (atomic-fxbox-ref drp-b (memory-order acquire)) (fx+ cap 1)))))))

    (property "atomic-policy-snapshot-and-clos-mop-pipeline-coherency" (spec)
      (trials: 16)
      (seed: 505)
      ((w    (gen-fixnum-range 1 8))
       (cold (gen-fixnum-range 0 8)))
      (let* ((pol (make-concurrency-profile-desc 'pbt-atomic w 64 4 4 4 64 2 2 192 2 1))
             (env (make-memory-envelope-desc 'pbt-env 4096 80 92 96 50 #t cold))
             (_   (actor-exec-install-policy! pol env))
             (snap (actor-exec-policy-snapshot))
             (sched (create-kont-fiber-scheduler 'pbt-stage 8))
             (r-open (.call ComputePlaneAdmissionPipeline. run
                       (list (cons 'scheduler sched) (cons 'require-io-open? #t))))
             (_      (actor-exec-continuation-scheduler-close! sched))
             (r-closed (.call ComputePlaneAdmissionPipeline. run
                         (list (cons 'scheduler sched) (cons 'require-io-open? #t))))
             (spec-pb (engine-specialize ComputePlaneExecutorEngine. EpistemicServingRegime.))
             (spec-cn (engine-specialize ComputePlaneExecutorEngine. ColdNoveltyServingRegime.))
             (caps    (engine-capabilities ComputePlaneExecutorEngine.))
             (tel     ((.@ ComputePlaneExecutorTelemetryCollector. collect))))
        (and (eq? (exec-policy-snapshot-conc snap) pol)
             (eq? (exec-policy-snapshot-mem snap) env)
             (exec-policy-snapshot-installed? snap)
             (fx> (exec-policy-snapshot-gen snap) 0)
             (eq? (pipeline-outcome-status r-open) 'completed)
             (eq? (pipeline-outcome-status r-closed) 'rejected)
             (not (engine-contract-admissible? ComputePlaneExecutorEngine. (list (cons 'scheduler sched))))
             (pair? (memq 'drain-safe-async-io-lane caps))
             (pair? (memq 'qsbr-preserving-mem-pressure-drain caps))
             (eq? (cdr (assq 'mode spec-pb)) 'three-lane-epistemic-actor-executor)
             (eq? (cdr (assq 'mode spec-cn)) 'three-lane-cold-novelty-bounded-actor-executor)
             (hash-table? tel)
             (fx= (hash-get tel "pool_workers") w)))))

  (complexity
    (law "wait-free-policy-snapshot-and-suspended-count-is-O1" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((sched (create-kont-fiber-scheduler 'o1-sched (fx+ n 16))))
          (let lp ((i 0))
            (when (fx< i n)
              (actor-exec-run-fiber!
                sched 0
                (lambda () (actor-exec-fiber-yield! sched 'mem-pressure i)))
              (lp (fx+ i 1))))
          sched))
      (op: (sched _n)
        (let lp ((i 0) (acc 0))
          (if (fx>= i 128)
            acc
            (let* ((snap (actor-exec-policy-snapshot))
                   (c    (actor-exec-fiber-scheduler-suspended-count sched))
                   (cl?  (actor-exec-continuation-scheduler-closed? sched)))
              (lp (fx+ i 1)
                  (fx+ acc (exec-policy-snapshot-gen snap) c (if cl? 1 0)))))))))

  (benchmarks
    (benchmark "compute-plane-wait-free-snapshot-and-suspended-count-hot" (spec)
      (iters: 5000)
      (warmup: 200)
      (samples: 3)
      (setup: ()
        (let ((sched (create-kont-fiber-scheduler 'bench-sched 32)))
          (actor-exec-run-fiber!
            sched 0
            (lambda () (actor-exec-fiber-yield! sched 'mem-pressure 1)))
          sched))
      (op: (sched)
        (let* ((snap (actor-exec-policy-snapshot))
               (c    (actor-exec-fiber-scheduler-suspended-count sched)))
          (fx+ (exec-policy-snapshot-gen snap) c))))))

(define-algorithm-test-suite compute-plane-executor-lifecycle-spec-test
  "Server.compute-plane Three-Lane Executor & Continuation Lifecycle Spec"
  ComputePlaneExecutorLifecycleSpec.)

(def compute-plane-executor-lifecycle-pbt-test
  (test-suite "Server.compute-plane Three-Lane Executor & Continuation Lifecycle Closure"
    (test-case "Tracked CLOS-MOP capabilities, telemetry & scheduler shutdown audit"
      (let* ((sched (create-kont-fiber-scheduler 'audit-sched 8))
             (m     ((.@ ComputePlaneExecutorTelemetryCollector. collect))))
        (check (hash-table? m) => #t)
        (check (engine-contract-admissible? ComputePlaneExecutorEngine.
                 (list (cons 'scheduler sched))) => #t)
        (check (actor-exec-continuation-scheduler-close! sched) => 0)
        (check (actor-exec-continuation-scheduler-closed? sched) => #t)
        (check (engine-contract-admissible? ComputePlaneExecutorEngine.
                 (list (cons 'scheduler sched))) => #f)))))
