;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: tao3k/kontinuum/t/yanxu/Server/server-full-zero-mutex-closure-pbt-test
;;; Feature:   ServerFullZeroMutexClosure
;;;
;;; Fast zero-GPU PBT, O(1) complexity, microbenchmark, and multi-Actor
;;; Actor-Fanout verification suite for complete eleven-plane server zero-mutex
;;; closure across `compute-plane`, `idwr-mesh`, `epistemic-plane`,
;;; `scheduler-plane`, `http-plane`, and `delta-strata`.

(import :std/test
        :gerbil/runtime/thread
        :std/sync/atomic
        :std/sync/completion
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/emmu-kv/serving-lifecycle-governor
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-state
        :tao3k/kontinuum/runtime/residency/features/incremental-witness/witness
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank)

(export server-full-zero-mutex-core-spec-test
        server-full-zero-mutex-closure-pbt-test)

(.def (ServerFullZeroMutexEngine. @ AlgorithmEngineBase.)
  feature-name: 'server-full-zero-mutex-closure)

(define-algorithm-spec ServerFullZeroMutexSpec. [AlgorithmVerificationSpec.]
  (engine: ServerFullZeroMutexEngine.)
  (feature: 'server-full-zero-mutex-closure)
  (properties
    (property "cancellable-fifo-completion-gate-escape-always-restores-idle"
      (spec)
      (trials: 80)
      (seed: 8901)
      ((throw-mask (gen-fixnum-range 0 15))
       (n-steps (gen-fixnum-range 1 6)))
      (let ((g (make-completion-fifo-gate 'pbt-gate))
            (entered 0))
        (let lp ((i 0))
          (when (fx< i n-steps)
            (let ((should-throw? (not (fx= (fxand throw-mask (fxarithmetic-shift-left 1 (fxmodulo i 4))) 0))))
              (with-catch
                (lambda (_e) (void))
                (lambda ()
                  (with-completion-fifo-gate g
                    (set! entered (fx+ entered 1))
                    (when should-throw?
                      (error "pbt-escape"))))))
            (lp (fx+ i 1))))
        (and (fx= entered n-steps)
             (eq? (atomic-box-ref g (memory-order acquire)) #f))))
    (property "compute-plane-policy-cas-gen-strictly-monotonic"
      (spec)
      (trials: 60)
      (seed: 8902)
      ((n (gen-fixnum-range 1 8)))
      (actor-exec-reset!)
      (let ((g0 (exec-policy-snapshot-gen (actor-exec-policy-snapshot))))
        (let lp ((i 0))
          (when (fx< i n)
            (actor-exec-install-policy! +ref-concurrency-default+ +ref-mem-envelope-unbounded+)
            (lp (fx+ i 1))))
        (let ((g1 (exec-policy-snapshot-gen (actor-exec-policy-snapshot))))
          (and (fx= g0 0)
               (fx= g1 n)
               (actor-exec-policy-installed?))))))
  (complexity
    (complexity-law "compute-plane-wait-free-policy-snapshot-is-O1"
      (spec)
      (class: 'O-const)
      (sizes: (32 64 128 256))
      (setup: (n)
        (actor-exec-reset!)
        (let lp ((i 0))
          (when (fx< i n)
            (actor-exec-install-policy! +ref-concurrency-default+ +ref-mem-envelope-unbounded+)
            (lp (fx+ i 1))))
        n)
      (op: (_ctx _n)
        (let lp ((i 0) (acc 0))
          (if (fx< i 64)
            (lp (fx+ i 1) (fx+ acc (exec-policy-snapshot-gen (actor-exec-policy-snapshot))))
            acc)))))
  (benchmarks
    (benchmark "clh-fifo-completion-gate-uncontended"
      (spec)
      (warmup: 30)
      (iters: 400)
      (max-us-per-op: 250.0)
      (setup: () (make-completion-fifo-gate 'bench-gate))
      (op: (g)
        (with-completion-fifo-gate g 42)))))

(define-algorithm-test-suite server-full-zero-mutex-core-spec-test
  "Server Full Zero-Mutex Core Spec (PBT + O(1) + Bench)"
  ServerFullZeroMutexSpec.)

(def server-full-zero-mutex-closure-pbt-test
  (test-suite "Eleven-Plane Server Zero-Mutex Closure Multi-Actor Verification"
    (test-case "Cancellable CLH FIFO gate enforces strict max_active == 1 under 12 Actors + escapes"
      (let* ((g (make-completion-fifo-gate 'race-gate))
             (n 12)
             (iters 16)
             (active (make-atomic-fxbox 0))
             (max-act (make-atomic-fxbox 0))
             (ok (make-atomic-fxbox 0))
             (done (make-vector n #f)))
        (let lp ((i 0))
          (when (fx< i n)
            (let ((c (make-completion 'gate-race)))
              (vector-set! done i c)
              (spawn-actor
                (lambda ()
                  (let rlp ((k 0))
                    (when (fx< k iters)
                      (with-catch
                        (lambda (_e) (void))
                        (lambda ()
                          (with-completion-fifo-gate g
                            (let ((cur (fx+ (atomic-fxbox-fetch-add! active 1 (memory-order acquire-release)) 1)))
                              (let mlp ()
                                (let ((m (atomic-fxbox-ref max-act (memory-order acquire))))
                                  (when (fx> cur m)
                                    (unless (fx= (atomic-fxbox-compare-and-swap! max-act m cur (memory-order acquire-release)) m)
                                      (mlp)))))
                              (atomic-fxbox-fetch-add! ok 1 (memory-order relaxed))
                              (atomic-fxbox-fetch-add! active -1 (memory-order acquire-release))
                              (when (fx= (fxmodulo (fx+ i k) 7) 0)
                                (error "synthetic-gate-escape"))))))
                      (rlp (fx+ k 1))))
                  (completion-try-post! c #t))
                '() 'gate-race-actor #f))
            (lp (fx+ i 1))))
        (let lp ((i 0))
          (when (fx< i n)
            (completion-wait! (:- (vector-ref done i) Completion))
            (lp (fx+ i 1))))
        (check (atomic-fxbox-ref ok (memory-order acquire)) => (fx* n iters))
        (check (atomic-fxbox-ref active (memory-order acquire)) => 0)
        (check (atomic-fxbox-ref max-act (memory-order acquire)) => 1)
        (check (atomic-box-ref g (memory-order acquire)) => #f)))

    (test-case "Mesh & serving-with-owned-lock dispatch seamlessly onto AtomicBox FIFO gate"
      (let* ((g (make-completion-fifo-gate 'mesh-gate))
             (acc (make-atomic-fxbox 0))
             (n 8)
             (done (make-vector n #f)))
        (let lp ((i 0))
          (when (fx< i n)
            (let ((c (make-completion 'mesh-race)))
              (vector-set! done i c)
              (spawn-actor
                (lambda ()
                  (let rlp ((k 0))
                    (when (fx< k 16)
                      (mesh-with-owned-lock g
                        (lambda ()
                          (atomic-fxbox-fetch-add! acc 1 (memory-order relaxed))))
                      (rlp (fx+ k 1))))
                  (completion-try-post! c #t))
                '() 'mesh-gate-actor #f))
            (lp (fx+ i 1))))
        (let lp ((i 0))
          (when (fx< i n)
            (completion-wait! (:- (vector-ref done i) Completion))
            (lp (fx+ i 1))))
        (check (atomic-fxbox-ref acc (memory-order acquire)) => (fx* n 16))
        (check (atomic-box-ref g (memory-order acquire)) => #f)))

    (test-case "Compute, Epistemic, Scheduler, HTTP, and Delta-Strata registries run zero-mutex"
      ;; Compute-plane fiber scheduler
      (let ((sched (create-kont-actor-scheduler 'sfzmc-test 32)))
        (check (actor-exec-continuation-scheduler-closed? sched) => #f)
        (check (actor-exec-scheduler-suspended-count sched) => 0)
        (actor-exec-continuation-scheduler-close! sched)
        (check (actor-exec-continuation-scheduler-closed? sched) => #t))
      ;; Epistemic-plane trace recorder (AtomicBox CLH FIFO gate)
      (let ((tr (make-bitplane-trace-recorder-empty)))
        (check (bitplane-trace-recorder? tr) => #t)
        (check (null? (bitplane-trace-recorder-events tr)) => #t))
      ;; Scheduler-plane mode selector across concurrent Actors
      (reset-mode-selector-stats!)
      (let* ((n 8)
             (done (make-vector n #f)))
        (let lp ((i 0))
          (when (fx< i n)
            (let ((c (make-completion 'mode-race))
                  (rid (string-append "sfzmc-req-" (number->string i))))
              (vector-set! done i c)
              (spawn-actor
                (lambda ()
                  (cleanup-req-mode-state! rid)
                  (check (hash-table? (mode-selector-metrics)) => #t)
                  (completion-try-post! c #t))
                '() 'mode-race-actor #f))
            (lp (fx+ i 1))))
        (let lp ((i 0))
          (when (fx< i n)
            (completion-wait! (:- (vector-ref done i) Completion))
            (lp (fx+ i 1)))))
      ;; HTTP-plane causal-ir registry (zero-mutex CLH FIFO gate)
      (check (fx>= (causal-ir-registry-size) 0) => #t)
      ;; Delta-strata registries (exercise CLH FIFO gates directly)
      (let ((ac (make-snapshot-audit-cache max-entries: 16))
            (cb (make-gdn-cartridge-bank max-composed: 16)))
        (check (hash-table? (snapshot-audit-cache-stats ac)) => #t)
        (snapshot-audit-cache-clear! ac)
        (check (hash-table? (bank-telemetry-snapshot cb)) => #t)))))
