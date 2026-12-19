;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Std.Testing PBT, O(1) Complexity, Benchmark, Feature Contract,
;;; Tracked CLOS-MOP, and Concurrent Actor Stress Suite for Single-Authority
;;; ThreadScheduler Persistent Actor Worker Pool & Compute-Plane Convergence.

(import :std/test
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .o .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/types
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/objects
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/interface
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/concurrency/features/worker-io-lane/lane
        :tao3k/kontinuum/runtime/concurrency/features/fiber-continuation-lane/lane
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor)

(export thread-scheduler-actor-pool-spec-test
        thread-scheduler-actor-pool-convergence-test)

(define-algorithm-spec ThreadSchedulerActorPoolSpec. [AlgorithmVerificationSpec.]
  (engine: ActorWorkerPoolCoordinator.)
  (feature: 'thread-scheduler-single-authority-actor-worker-pool)

  (properties
    (property "actor-pool-parallel-map-parity-and-monotonic-epoch" (spec)
      (trials: 24)
      (seed: 701)
      ((w (gen-fixnum-range 1 4))
       (n (gen-fixnum-range 1 32)))
      (let* ((pool (create-actor-worker-pool w 16))
             (items (make-vector n 0))
             (out (make-vector n 0)))
        (let init-lp ((i 0))
          (when (fx< i n)
            (vector-set! items i (fx+ (fx* i 7) 3))
            (init-lp (fx+ i 1))))
        (unwind-protect
          (begin
            (actor-pool-map-vector! pool (lambda (i x) (fx+ (fx* x 5) i)) items out)
            (let* ((ep1 (actor-worker-pool-epoch pool))
                   (parity?
                    (let chk ((i 0))
                      (if (fx>= i n)
                        #t
                        (and (fx= (vector-ref out i)
                                  (fx+ (fx* (fx+ (fx* i 7) 3) 5) i))
                             (chk (fx+ i 1)))))))
              (actor-worker-pool-close! pool)
              (actor-worker-pool-close! pool)
              (let ((post-closed-rejected?
                     (with-catch
                       (lambda (_e) #t)
                       (lambda ()
                         (actor-pool-for-each-range! pool 4 (lambda (_t _s _lo _hi) (void)))
                         #f))))
                (and parity?
                     (fx= ep1 1)
                     (actor-worker-pool-closed? pool)
                     post-closed-rejected?))))
          (actor-worker-pool-close! pool))))

    (property "lease-slot-resize-and-shutdown-conserve-borrows-and-closes" (spec)
      (trials: 16)
      (seed: 702)
      ((w1 (gen-fixnum-range 1 3))
       (w2 (gen-fixnum-range 2 4)))
      (let ((slot (create-actor-pool-lease-slot))
            (hi-w (fxmax (fx+ w1 1) w2)))
        (unwind-protect
          (let* ((r1 (actor-pool-lease-ensure-borrow!
                       slot w1
                       (lambda (p) (actor-worker-pool-workers p)))))
            (if (not (fx= (actor-pool-lease-slot-inflight slot) 0))
              #f
              (let* ((r2 (actor-pool-lease-ensure-borrow!
                           slot hi-w
                           (lambda (p) (actor-worker-pool-workers p)))))
                (if (not (fx= (actor-pool-lease-slot-inflight slot) 0))
                  #f
                  (let* ((_ (actor-pool-lease-shutdown! slot))
                         (m (actor-pool-lease-slot-metrics slot)))
                    (and (fx>= r1 w1)
                         (fx>= r2 hi-w)
                         (fx= (hash-get m "borrows") 2)
                         (fx= (hash-get m "resizes") 1)
                         (fx= (hash-get m "closes") 2)
                         (fx= (hash-get m "active_workers") 0)
                         (fx= (hash-get m "inflight") 0)))))))
          (when (fx= (actor-pool-lease-slot-inflight slot) 0)
            (actor-pool-lease-close! slot)))))

    (property "lane-registry-monotonic-prefix-preserving-growth" (spec)
      (trials: 64)
      (seed: 703)
      ((a (gen-fixnum-range 1 8))
       (b (gen-fixnum-range 1 12))
       (c (gen-fixnum-range 1 6)))
      (let* ((created (make-atomic-fxbox 0))
             (reg (create-lane-scratch-registry
                    (lambda ()
                      (let ((id (atomic-fxbox-fetch-add! created 1 (memory-order acquire-release))))
                        (vector id (make-s32vector 8 0))))))
             (v1 (lane-scratch-registry-ensure! reg a))
             (s0 (vector-ref v1 0))
             (v2 (lane-scratch-registry-ensure! reg b))
             (v3 (lane-scratch-registry-ensure! reg c))
             (peak (fxmax a (fxmax b c))))
        (and (fx= (vector-length v1) a)
             (fx= (vector-length v2) (fxmax a b))
             (fx= (vector-length v3) peak)
             (fx= (lane-scratch-registry-capacity reg) peak)
             (eq? (vector-ref v2 0) s0)
             (eq? (vector-ref v3 0) s0)
             (fx= (atomic-fxbox-ref created (memory-order acquire)) peak)))))

  (complexity
    (law "wait-free-lane-registry-and-lease-status-is-O-const" (spec)
      (class: 'O-const)
      (sizes: (32 64 128 256))
      (setup: (n)
        (let* ((reg (create-lane-scratch-registry (lambda () (make-s32vector 4 0))))
               (_ (lane-scratch-registry-ensure! reg n))
               (slot (create-actor-pool-lease-slot)))
          (cons reg slot)))
      (op: (st n)
        (let ((reg (car st))
              (slot (cdr st)))
          (let lp ((i 0) (acc 0))
            (if (fx>= i 128)
              acc
              (let ((v (lane-scratch-registry-ensure! reg n))
                    (cl? (actor-pool-lease-slot-closed? slot)))
                (lp (fx+ i 1)
                    (fx+ acc (vector-length v) (if cl? 1 0))))))))))

  (benchmarks
    (benchmark "lane-registry-wait-free-ensure-hot-path" (spec)
      (iters: 5000)
      (warmup: 200)
      (samples: 3)
      (max-us-per-op: 25.0)
      (setup: ()
        (let ((reg (create-lane-scratch-registry (lambda () (make-s32vector 4 0)))))
          (lane-scratch-registry-ensure! reg 8)
          reg))
      (op: (reg)
        (vector-length (lane-scratch-registry-ensure! reg 4))))))

(define-algorithm-test-suite thread-scheduler-actor-pool-spec-test
  "Runtime.thread-scheduler Single-Authority Actor Worker Pool Spec"
  ThreadSchedulerActorPoolSpec.)

(def thread-scheduler-actor-pool-convergence-test
  (test-suite "Runtime.thread-scheduler Single-Authority Actor Worker Pool & Compute-Plane Convergence"
    (test-case "Yuanxu Feature (thread-scheduler +actor-worker-pool) contract and tracked CLOS-MOP regimes"
      (let* ((refined (EnableThreadSchedulerActorPool (.o)))
             (feat-exports (.@ refined actor-worker-pool))
             (cold-spec (engine-specialize ActorWorkerPoolCoordinator. ColdNoveltyServingRegime.))
             (rec-spec (engine-specialize ActorWorkerPoolCoordinator. RecurrentBarrierServingRegime.))
             (exec-rec-spec (engine-specialize ComputePlaneExecutorEngine. RecurrentBarrierServingRegime.))
             (caps (engine-capabilities ActorWorkerPoolCoordinator.))
             (slot (create-actor-pool-lease-slot)))
        (check (element? ThreadSchedulerActorPoolFeatureContract refined) => #t)
        (check (eq? (.@ Feature contract) ThreadSchedulerActorPoolFeatureContract) => #t)
        (check (eq? (.@ feat-exports worker-pool-coordinator) ActorWorkerPoolCoordinator.) => #t)
        (check (pair? (memq 'borrow-fenced-default-pool-lease caps)) => #t)
        (check (pair? (memq 'unwind-safe-epoch-barrier caps)) => #t)
        (check (pair? (memq 'monotonic-atomic-lane-registry caps)) => #t)
        (check (eq? (cdr (assq 'mode cold-spec)) 'bounded-cold-novelty-actor-worker-pool) => #t)
        (check (eq? (cdr (assq 'mode rec-spec)) 'low-latency-recurrent-barrier-actor-worker-pool) => #t)
        (check (eq? (cdr (assq 'mode exec-rec-spec)) 'three-lane-recurrent-barrier-actor-executor) => #t)
        (check (engine-contract-admissible? ActorWorkerPoolCoordinator.
                 (list (cons 'lease-slot slot) (cons 'workers 4))) => #t)
        (actor-pool-lease-close! slot)
        (check (engine-contract-admissible? ActorWorkerPoolCoordinator.
                 (list (cons 'lease-slot slot) (cons 'workers 4))) => #f)))

    (test-case "Deterministic borrow-drain-before-close blocks resize close until active wave exits"
      ;; 1. Synchronous borrow must release `inflight` cleanly back to 0 (checked outside
      ;;    `actor-pool-lease-close!` unwind so a leaked-inflight fault fails immediately instead of deadlocking)
      (let ((sync-slot (create-actor-pool-lease-slot)))
        (actor-pool-lease-ensure-borrow!
          sync-slot 2
          (lambda (_pool) (check (actor-pool-lease-slot-inflight sync-slot) => 1)))
        (let ((rem (actor-pool-lease-slot-inflight sync-slot)))
          (when (fx= rem 0)
            (actor-pool-lease-close! sync-slot))
          (check rem => 0)
          (when (fx= rem 0)
      (let* ((slot (create-actor-pool-lease-slot))
             (borrowed-gate (make-completion 'borrowed-gate))
             (release-gate (make-completion 'release-gate))
             (resize-done (make-completion 'resize-done))
             (old-pool-box (make-atomic-box #f))
             (uaf-observed (make-atomic-fxbox 0)))
        (unwind-protect
          (let ((borrower
                 (spawn/name 'test-pool-borrower
                   (lambda ()
                     (actor-pool-lease-ensure-borrow!
                       slot 2
                       (lambda (pool)
                         (atomic-box-set! old-pool-box pool (memory-order release))
                         (completion-post! borrowed-gate #t)
                         (completion-wait! release-gate)
                         (when (actor-worker-pool-closed? pool)
                           (atomic-fxbox-fetch-add! uaf-observed 1 (memory-order release)))
                         (actor-pool-for-each-range! pool 4 (lambda (_t _s _lo _hi) (void)))))))))
            (completion-wait! borrowed-gate)
            (let ((resizer
                   (spawn/name 'test-pool-resizer
                     (lambda ()
                       (actor-pool-lease-ensure-handle! slot 4)
                       (completion-post! resize-done #t)))))
              (let ylp ((i 0))
                (when (and (fx< i 4096)
                           (fx= (hash-get (actor-pool-lease-slot-metrics slot) "drains") 0))
                  (thread-yield!)
                  (ylp (fx+ i 1))))
              (let ((old-p (atomic-box-ref old-pool-box (memory-order acquire))))
                (check (actor-worker-pool-closed? old-p) => #f)
                (check (completion-ready? resize-done) => #f)
                (completion-post! release-gate #t)
                (thread-join! borrower 2.0 'borrower-timeout)
                (check (thread-join! resizer 2.0 'resizer-deadlock) => (void))
                (check (completion-ready? resize-done) => #t)
                (check (actor-worker-pool-closed? old-p) => #t)
                (check (atomic-fxbox-ref uaf-observed (memory-order acquire)) => 0)
                (check (actor-pool-lease-slot-active-workers slot) => 4)
                (check (hash-get (actor-pool-lease-slot-metrics slot) "drains") => 1))))
          (when (fx= (actor-pool-lease-slot-inflight slot) 0)
            (actor-pool-lease-close! slot))))))))

    (test-case "Partial-spawn rollback and unwind-safe worker exception barrier drain preserve epoch parity"
      (let* ((spawn-count (make-atomic-fxbox 0))
             (fault-caught?
              (with-catch
                (lambda (_e) #t)
                (lambda ()
                  (create-actor-worker-pool
                    4 16
                    before-worker-start:
                    (lambda (k)
                      (atomic-fxbox-fetch-add! spawn-count 1 (memory-order release))
                      (when (fx= k 2)
                        (error "injected-partial-spawn-fault"))))
                  #f))))
        (check fault-caught? => #t)
        (check (atomic-fxbox-ref spawn-count (memory-order acquire)) => 3))
      (let ((pool (create-actor-worker-pool 4 16)))
        (unwind-protect
          (let* ((err-caught?
                  (with-catch
                    (lambda (_e) #t)
                    (lambda ()
                      (actor-pool-for-each-range!
                        pool 16
                        (lambda (tid _sbuf _lo _hi)
                          (when (fx= tid 2)
                            (error "injected-worker-wave-fault"))))
                      #f)))
                 (out (make-vector 16 0)))
            (check err-caught? => #t)
            (check (actor-worker-pool-epoch pool) => 1)
            (actor-pool-map-vector! pool (lambda (i x) (fx+ x i)) (make-vector 16 10) out)
            (check (actor-worker-pool-epoch pool) => 2)
            (check (vector-ref out 15) => 25))
          (actor-worker-pool-close! pool))))

    (test-case "Concurrent Lane-B IO shutdown blocks all callers until in-flight worker actors join"
      (io-lane-reset!)
      (io-lane-start! 2)
      (let* ((started-gate (make-completion 'io-started))
             (finish-gate (make-completion 'io-finish))
             (worker-done (make-atomic-fxbox 0))
             (premature (make-atomic-fxbox 0))
             (job-comp
              (io-lane-submit!
                'barrier-test
                (lambda ()
                  (completion-post! started-gate #t)
                  (completion-wait! finish-gate)
                  (atomic-fxbox-set! worker-done 1 (memory-order release))
                  'ok))))
        (completion-wait! started-gate)
        (let ((s1 (spawn/name 'test-io-shutdown-a
                    (lambda ()
                      (io-lane-shutdown!)
                      (when (fx= (atomic-fxbox-ref worker-done (memory-order acquire)) 0)
                        (atomic-fxbox-fetch-add! premature 1 (memory-order release))))))
              (s2 (spawn/name 'test-io-shutdown-b
                    (lambda ()
                      (io-lane-shutdown!)
                      (when (fx= (atomic-fxbox-ref worker-done (memory-order acquire)) 0)
                        (atomic-fxbox-fetch-add! premature 1 (memory-order release)))))))
          (let ylp ((i 0))
            (when (fx< i 32) (thread-yield!) (ylp (fx+ i 1))))
          (let ((rej-comp (io-lane-submit! 'during-close (lambda () 'nope))))
            (check (car (completion-wait! rej-comp)) => 'err))
          (completion-post! finish-gate #t)
          (thread-join! s1)
          (thread-join! s2)
          (check (completion-wait! job-comp) => '(ok . ok))
          (check (atomic-fxbox-ref worker-done (memory-order acquire)) => 1)
          (check (atomic-fxbox-ref premature (memory-order acquire)) => 0)
          (check (io-lane-active-count) => 0))))

    (test-case "Lane-C continuation scheduler rejects post-close fiber resume fail-closed"
      (let ((sched (create-kont-fiber-scheduler 'post-close-resume-test 16))
            (ran-after-close (make-atomic-fxbox 0)))
        (let-values (((st fb)
                      (actor-exec-run-fiber!
                        sched 1
                        (lambda ()
                          (let ((v (actor-exec-fiber-yield! sched 'mem-pressure 'tag)))
                            (atomic-fxbox-fetch-add! ran-after-close 1 (memory-order release))
                            v)))))
          (check st => 'suspended)
          (check (actor-exec-continuation-scheduler-close! sched) => 1)
          (let-values (((rst rval) (actor-exec-resume-fiber! sched fb 'late-val)))
            (check rst => 'scheduler-closed)
            (check rval => #f)
            (check (atomic-fxbox-ref ran-after-close (memory-order acquire)) => 0)))))

    (test-case "Concurrent 6-actor borrow vs resize/shutdown stress has zero UAF and exact conservation"
      (let ((preflight (create-actor-pool-lease-slot)))
        (actor-pool-lease-ensure-borrow! preflight 1 (lambda (_p) (void)))
        (let ((pre-rem (actor-pool-lease-slot-inflight preflight)))
          (when (fx= pre-rem 0)
            (actor-pool-lease-close! preflight))
          (check pre-rem => 0)
          (when (fx= pre-rem 0)
      (let ((slot (create-actor-pool-lease-slot))
            (stop-b (make-atomic-fxbox 0))
            (errs (make-atomic-fxbox 0))
            (waves (make-atomic-fxbox 0)))
        (unwind-protect
          (let* ((borrowers
                  (let lp ((k 0) (acc '()))
                    (if (fx>= k 4)
                      acc
                      (let ((tid-idx k))
                        (lp (fx+ k 1)
                            (cons
                              (spawn/name (list 'test-borrow-actor tid-idx)
                                (lambda ()
                                  (let wlp ((iter 0))
                                    (when (and (fx< iter 20)
                                               (fx= (atomic-fxbox-ref stop-b (memory-order acquire)) 0))
                                      (with-catch
                                        (lambda (_e)
                                          (atomic-fxbox-fetch-add! errs 1 (memory-order release)))
                                        (lambda ()
                                          (let ((out (make-vector 16 0)))
                                            (actor-pool-lease-ensure-borrow!
                                              slot (fx+ 1 (fxmodulo (fx+ tid-idx iter) 4))
                                              (lambda (pool)
                                                (actor-pool-map-vector!
                                                  pool (lambda (i x) (fx+ x i))
                                                  (make-vector 16 2) out)))
                                            (if (fx= (vector-ref out 15) 17)
                                              (atomic-fxbox-fetch-add! waves 1 (memory-order release))
                                              (atomic-fxbox-fetch-add! errs 1 (memory-order release))))))
                                      (wlp (fx+ iter 1))))))
                              acc))))))
                 (lifecyclers
                  (list
                    (spawn/name 'test-resize-actor
                      (lambda ()
                        (let rlp ((iter 0))
                          (when (fx< iter 8)
                            (with-catch
                              (lambda (_e) (atomic-fxbox-fetch-add! errs 1 (memory-order release)))
                              (lambda ()
                                (actor-pool-lease-ensure-handle! slot (fx+ 2 (fxmodulo iter 3)))
                                (thread-yield!)))
                            (rlp (fx+ iter 1))))))
                    (spawn/name 'test-shutdown-actor
                      (lambda ()
                        (let slp ((iter 0))
                          (when (fx< iter 4)
                            (with-catch
                              (lambda (_e) (atomic-fxbox-fetch-add! errs 1 (memory-order release)))
                              (lambda ()
                                (thread-yield!)
                                (actor-pool-lease-shutdown! slot)))
                            (slp (fx+ iter 1)))))))))
            (for-each (lambda (th) (check (thread-join! th 2.0 'lifecycle-deadlock) => (void))) lifecyclers)
            (atomic-fxbox-set! stop-b 1 (memory-order release))
            (for-each (lambda (th) (check (thread-join! th 2.0 'borrower-deadlock) => (void))) borrowers)
            (let ((rem (actor-pool-lease-slot-inflight slot)))
              (check rem => 0)
              (when (fx= rem 0)
                (actor-pool-lease-shutdown! slot)))
            (check (atomic-fxbox-ref errs (memory-order acquire)) => 0)
            (check (fx> (atomic-fxbox-ref waves (memory-order acquire)) 0) => #t))
          (when (fx= (actor-pool-lease-slot-inflight slot) 0)
            (actor-pool-lease-close! slot))))))))

    (test-case "Speculative draft staging enforces positive stride and copies clamped ngram drafts"
      (let* ((pool (create-actor-worker-pool 2))
             (hist (s32vector 10 20 30 40 10 20))
             (jobs (vector #f (vector hist 6 3 0 #f)))
             (out-drafts (make-s32vector 8 0))
             (out-lens (make-s32vector 2 -1)))
        (unwind-protect
          (begin
            (actor-pool-stage-spec-drafts! pool jobs out-drafts out-lens 2)
            (check (s32vector-ref out-lens 0) => 0)
            (check (s32vector-ref out-lens 1) => 2)
            (check (s32vector-ref out-drafts 2) => 30)
            (check (s32vector-ref out-drafts 3) => 40)
            (let ((fallback-drafts (make-s32vector 32 0))
                  (fallback-lens (make-s32vector 2 -1)))
              (actor-pool-stage-spec-drafts! pool jobs fallback-drafts fallback-lens 0)
              (check (s32vector-ref fallback-lens 1) => 3)
              (check (s32vector-ref fallback-drafts 16) => 30))
            ;; Stride larger than min worker scratch (`16`) MUST allocate fresh cap buffer instead of overflowing `sbuf`
            (let* ((tiny-pool (create-actor-worker-pool 2 16))
                   (wide-hist (s32vector 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 1 2))
                   (wide-jobs (vector (vector wide-hist 24 20 0 #f)))
                   (wide-out  (make-s32vector 24 0))
                   (wide-lens (make-s32vector 1 -1)))
              (unwind-protect
                (begin
                  (actor-pool-stage-spec-drafts! tiny-pool wide-jobs wide-out wide-lens 20)
                  (check (s32vector-ref wide-lens 0) => 16)
                  (check (s32vector-ref wide-out 15) => 18))
                (actor-worker-pool-close! tiny-pool))))
          (actor-worker-pool-close! pool))))))
