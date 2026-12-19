;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-thread concurrency verification for wait-free CAS-COW snapshots,
;;; atomic-swap buffer scope drains, and SpinLock-free core planes:
;;;   1. `std/protocols/types.ss` (`clos-epoch-box-for`, single-identity convergence)
;;;   2. `std/contracts/objects.ss` (`SpinlockMemoizedMixin.` concurrent table + swap clear)
;;;   3. `std/contracts/gpu-tape-capability.ss` (`gpu-cap-buf-scope` once-only atomic drain)
;;;   4. `profiles/platforms/funcs.ss` (`+machine-registry-box+`, `+validated-machine-cache-box+`)
;;;   5. `kernel/tile-schedule/tile-dispatch-solver.ss` (`UnifiedTileEngine.` CAS-COW catalog)
;;;   6. `kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend.ss` (gen-coherent CAS)
;;;   7. `kernel/tile-crucible/hardware-timing.ss` (`+staged-msl-cache+`, mock actuator, atomic stats)
;;;   8. `runtime/residency/features/crucible-cadence/stage.ss` (CAS-once coordinator singleton)

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@ .call .o .mix)
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/gpu-tape-capability
        :tao3k/kontinuum/std/algorithms/pareto-overlap-model
        :tao3k/kontinuum/profiles/platforms/apple-silicon-pro
        :tao3k/kontinuum/profiles/platforms/funcs
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend
        :tao3k/kontinuum/kernel/tile-crucible/hardware-timing
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
        :tao3k/kontinuum/runtime/residency/features/crucible-cadence/stage)

(export wait-free-cas-snapshot-spinlock-free-test)

(def (run-n-threads n fn)
  (let ((ts (let lp ((i 0) (acc '()))
              (if (fx>= i n)
                (reverse acc)
                (lp (fx+ i 1)
                    (cons (spawn (lambda () (fn i))) acc))))))
    (map thread-join! ts)))

(def wait-free-cas-snapshot-spinlock-free-test
  (test-suite "Wait-Free CAS-COW Snapshots & SpinLock-Free Core Planes"

    (test-case "std/protocols/types: 8-thread cold clos-epoch-box-for converges on single box identity"
      (let* ((sym (string->symbol (string-append "wf-clos-epoch-race-" (number->string (random-integer 1000000)))))
             (boxes (run-n-threads 8
                      (lambda (_tid)
                        (let ((bx (clos-epoch-box-for sym)))
                          (let lp ((k 0))
                            (when (fx< k 10)
                              (clos-bump-epoch! sym)
                              (lp (fx+ k 1))))
                          bx))))
             (first-box (car boxes)))
        (check (andmap (lambda (b) (eq? b first-box)) boxes) => #t)
        (check (clos-current-epoch sym) => 81)))

    (test-case "std/contracts/objects: SpinlockMemoizedMixin concurrent lookup + atomic swap clear"
      (let ((cache (.call ParetoOverlapOptimizer. make-memo-cache)))
        (let ((results
                (run-n-threads 8
                  (lambda (tid)
                    (let lp ((i 0) (ok? #t))
                      (if (fx>= i 40)
                        ok?
                        (let* ((k (fxmodulo (fx+ tid i) 16))
                               (v (.call ParetoOverlapOptimizer. memo-ref-or-compute
                                         cache k (lambda () (fx+ (fx* k 7) 3)))))
                          (when (and (fx= tid 0) (fx= (fxmodulo i 13) 0))
                            (.call ParetoOverlapOptimizer. memo-clear! cache))
                          (lp (fx+ i 1) (and ok? (fx= v (fx+ (fx* k 7) 3)))))))))))
          (check (andmap identity results) => #t))))

    (test-case "std/contracts/gpu-tape-capability: concurrent track! + racing free-all! frees every ID exactly once"
      (let* ((freed-counts (make-vector 64 0))
             (freed-boxes  (let ((v (make-vector 64)))
                             (let lp ((i 0))
                               (when (fx< i 64)
                                 (vector-set! v i (make-atomic-fxbox 0))
                                 (lp (fx+ i 1))))
                             v))
             (mock-cap (make-gpu-crucible-capability
                         'mock-wf-scope-cap
                         (lambda () 1)
                         (lambda (_src _fn) 1)
                         (lambda (_nb) 1)
                         (lambda (bid)
                           (when (and (fx>= bid 0) (fx< bid 64))
                             (atomic-fxbox-fetch-add! (vector-ref freed-boxes bid) 1 (memory-order acquire-release)))
                           0)
                         (lambda (_bid _off _u8 _len _w) 1)
                         (lambda (_ops _n _it) 1000)))
             (scope (make-gpu-cap-buf-scope (make-atomic-box '()))))
        (with-gpu-crucible-capability mock-cap
          (lambda ()
            ;; 8 threads concurrently track disjoint IDs 0..63
            (run-n-threads 8
              (lambda (tid)
                (let lp ((j 0))
                  (when (fx< j 8)
                    (gpu-cap-scope-track! scope (fx+ (fx* tid 8) j))
                    (lp (fx+ j 1))))))
            (check (gpu-cap-scope-live-count scope) => 64)
            ;; 4 threads race on gpu-cap-scope-free-all! simultaneously
            (let* ((freed-per-thread (run-n-threads 4 (lambda (_tid) (gpu-cap-scope-free-all! scope))))
                   (total-freed (apply + freed-per-thread)))
              (check total-freed => 64)
              (check (gpu-cap-scope-live-count scope) => 0)
              (let lp ((i 0))
                (when (fx< i 64)
                  (vector-set! freed-counts i
                               (atomic-fxbox-ref (vector-ref freed-boxes i) (memory-order acquire)))
                  (lp (fx+ i 1))))
              (check (let lp ((i 0) (all-one? #t))
                       (if (fx>= i 64)
                         all-one?
                         (lp (fx+ i 1) (and all-one? (fx= (vector-ref freed-counts i) 1)))))
                     => #t))))))

    (test-case "profiles/platforms/funcs: 8-thread wait-free machine profile validation & registry"
      (let* ((base AppleSiliconProMachine.)
             (_ (register-machine-profile! base))
             (results
               (run-n-threads 8
                 (lambda (tid)
                   (let* ((custom-id (string->symbol (string-append "wf-test-mach-" (number->string tid))))
                          (m (.mix (.o platform-id: custom-id) base)))
                     (register-machine-profile! m)
                     (validate-machine-profile! m)
                     (and (eq? (resolve-machine-profile custom-id) m)
                          (memq custom-id (registered-machine-profiles))
                          #t))))))
        (check (andmap identity results) => #t)))

    (test-case "kernel/tile-schedule/tile-dispatch-solver: 8-thread wait-free solve + flush"
      (let* ((hw (.@ AppleSiliconProMachine. hardware))
             (results
               (run-n-threads 8
                 (lambda (tid)
                   (let lp ((i 0) (ok? #t))
                     (if (fx>= i 16)
                       ok?
                       (begin
                         (when (and (fx= tid 0) (fx= (fxmodulo i 7) 0))
                           (flush-tile-dispatch-cache!))
                         (let ((plan (solve-tile-dispatch-plan hw 'linear 'q4_0 4 4096 4096)))
                           (lp (fx+ i 1) (and ok? (not (not plan))))))))))))
        (check (andmap identity results) => #t)))

    (test-case "kernel/tile-pipeline/tile-op-spec-frontend: 8-thread wait-free CAS stats/lookup/clear"
      (tile-op-cas-clear!)
      (let ((results
              (run-n-threads 8
                (lambda (tid)
                  (let lp ((i 0) (ok? #t))
                    (if (fx>= i 20)
                      ok?
                      (begin
                        (when (and (fx= tid 0) (fx= (fxmodulo i 9) 0))
                          (tile-op-cas-clear!))
                        (let ((st (tile-op-cas-stats))
                              (_lk (tile-op-cas-lookup "nonexistent-key")))
                          (lp (fx+ i 1) (and ok? (list? st) (pair? (assq 'entries st))))))))))))
        (check (andmap identity results) => #t)))

    (test-case "kernel/tile-crucible/hardware-timing: 8-thread MSL staging & mock actuator atomic stats"
      (let* ((op (car +paired-k-verify-op-catalog+))
             (ref-msl (stage-tile-op-metal-msl op))
             (msls (run-n-threads 8 (lambda (_tid) (stage-tile-op-metal-msl op))))
             (act (make-deterministic-mock-tape-actuator))
             (hw (.@ AppleSiliconProMachine. hardware))
             (desc (.call op .to-descriptor)))
        (check (string? ref-msl) => #t)
        (check (andmap (lambda (s) (string=? s ref-msl)) msls) => #t)
        (let-values (((measure-fn stats-fn)
                      (make-metal-crucible-measure-fn actuator: act warmup-iters: 0 timed-iters: 1)))
          (let ((us-list (run-n-threads 8
                           (lambda (_tid)
                             (measure-fn op desc hw 4 256 256 1)))))
            (check (andmap (lambda (u) (and (real? u) (> u 0.0))) us-list) => #t)
            (let ((st (stats-fn)))
              (check (fx>= (.@ st hardware-dispatches) 8) => #t))))))

    (test-case "runtime/residency/crucible-cadence/stage: 8-thread CAS-once coordinator + explicit install"
      (let* ((installed (install-server-quiescent-crucible-coordinator!
                          initial-machine: AppleSiliconProMachine.
                          publish-process-wide?: #f))
             (observed (run-n-threads 8
                         (lambda (_tid)
                           (current-server-quiescent-crucible-coordinator)))))
        (check (quiescent-catalog-coordinator? installed) => #t)
        (check (andmap (lambda (c) (eq? c installed)) observed) => #t)))))
