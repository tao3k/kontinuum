;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & Concurrency Verification Suite for Final 3 Runtime/Residency
;;; Tier-1 POO CLOS-MOP Capability Slices & 100% Repo-Wide `build.ss` Coverage:
;;;   1. `LazyWaveHookCap.` (`std/contracts/lazy-wave-hook-capability.ss`)
;;;      + `runtime/inference-engine/execution-engine.ss` (`register-lazy-wave-hook!`)
;;;   2. `SparseExpertControllerCap.` (`std/contracts/sparse-expert-controller-capability.ss`)
;;;      + `runtime/inference-engine/execution-engine.ss` (`register-sparse-expert-controller!`,
;;;        `engine-sparse-expert-controller`)
;;;   3. `LiveWaveObserverCap.` (`std/contracts/live-wave-observer-capability.ss`)
;;;      + `runtime/residency/features/pareto-kdt-governor/governor.ss`
;;;        (`register-live-wave-observer!`, `live-pareto-kdt-observe-wave!`)
;;;   4. 100% repo-wide declarative Yuanxu `build.ss` coverage across all 14 `runtime/*` packages.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .o)
        (only-in :tao3k/kontinuum/std/contracts/protocols engine-capabilities)
        :tao3k/kontinuum/std/contracts/lazy-wave-hook-capability
        :tao3k/kontinuum/std/contracts/sparse-expert-controller-capability
        :tao3k/kontinuum/std/contracts/live-wave-observer-capability
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine
                 register-lazy-wave-hook!
                 register-sparse-expert-controller!
                 engine-sparse-expert-controller)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/sparse-expert-residency
                 create-sparse-expert-controller
                 sparse-expert-controller?)
        (only-in :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
                 register-live-wave-observer!
                 live-pareto-kdt-observe-wave!))

(export runtime-completion-mop-and-full-build-spec-test)

(def (%raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def runtime-completion-mop-and-full-build-spec-test
  (test-suite "Runtime Completion POO CLOS-MOP DI & Full Repo build.ss Coverage"

    (test-case "LazyWaveHookCap. CLOS-MOP contract, fail-closed rejection, and unwind-protect isolation"
      (let* ((prev (active-lazy-wave-hook-capability))
             (hits (make-atomic-fxbox 0))
             (scoped-hits (make-atomic-fxbox 0)))
        (unwind-protect
          (begin
            (check (%raises? (lambda () (make-lazy-wave-hook-capability 'bad "not-a-proc"))) => #t)
            (check (%raises? (lambda () (register-lazy-wave-hook! 42))) => #t)
            (let ((cap (make-lazy-wave-hook-capability
                         'test-lazy-hook
                         (lambda (_m _b)
                           (atomic-fxbox-fetch-add! hits 1 (memory-order relaxed))))))
              (check (lazy-wave-hook-capability? cap) => #t)
              (check (pair? (memq 'clos-mop-lazy-wave-hook (engine-capabilities cap))) => #t)
              (register-lazy-wave-hook!
                (lambda (_m _b) (atomic-fxbox-fetch-add! hits 1 (memory-order relaxed))))
              (check (lazy-wave-hook-capability? (active-lazy-wave-hook-capability)) => #t)
              (invoke-lazy-wave-hook-cap! 'model-a "metal")
              (check (atomic-fxbox-ref hits (memory-order acquire)) => 1)
              ;; Scoped override unwinds cleanly on exception without clobbering global slice
              (let ((sc (make-lazy-wave-hook-capability
                          'scoped-lazy-hook
                          (lambda (_m _b)
                            (atomic-fxbox-fetch-add! scoped-hits 1 (memory-order relaxed))))))
                (check (%raises?
                         (lambda ()
                           (with-lazy-wave-hook-capability
                             sc
                             (lambda ()
                               (invoke-lazy-wave-hook-cap! 'model-b "metal")
                               (error "SIMULATED_LAZY_OVERRIDE_FAULT")))))
                       => #t)
                (check (atomic-fxbox-ref scoped-hits (memory-order acquire)) => 1)
                ;; After unwind, global slice handles dispatch again
                (invoke-lazy-wave-hook-cap! 'model-c "metal")
                (check (atomic-fxbox-ref hits (memory-order acquire)) => 2))
              ;; Explicit #f unregistration
              (register-lazy-wave-hook! #f)
              (check (active-lazy-wave-hook-capability) => #f)))
          (if prev
            (register-lazy-wave-hook-capability! prev)
            (unregister-lazy-wave-hook-capability!)))))

    (test-case "SparseExpertControllerCap. algebraic handle contract, struct & POO acceptance, and #f unregister"
      (let ((prev (active-sparse-expert-controller-capability)))
        (unwind-protect
          (begin
            ;; Malformed scalar handles rejected fail-closed by SparseExpertControllerContract
            (check (%raises? (lambda () (make-sparse-expert-controller-capability 'bad 123))) => #t)
            (check (%raises? (lambda () (make-sparse-expert-controller-capability 'bad "str"))) => #t)
            (check (%raises? (lambda () (register-sparse-expert-controller! 999))) => #t)
            ;; Real defstruct handle passes StructRecordType
            (let* ((ctrl (create-sparse-expert-controller 4096))
                   (cap  (make-sparse-expert-controller-capability 'real-ctrl ctrl)))
              (check (sparse-expert-controller? ctrl) => #t)
              (check (sparse-expert-controller-capability? cap) => #t)
              (check (pair? (memq 'clos-mop-sparse-expert-controller (engine-capabilities cap))) => #t)
              (register-sparse-expert-controller! ctrl)
              (check (eq? (engine-sparse-expert-controller) ctrl) => #t)
              ;; POO Object handle also passes (Or StructRecordType Object) inside scoped override
              (let* ((poo-ctrl (.o kind: 'mock-poo-sparse-controller))
                     (poo-cap  (make-sparse-expert-controller-capability 'poo-ctrl poo-ctrl)))
                (with-sparse-expert-controller-capability
                  poo-cap
                  (lambda ()
                    (check (eq? (engine-sparse-expert-controller) poo-ctrl) => #t)))
                ;; Restored to global struct controller after scoped block
                (check (eq? (engine-sparse-expert-controller) ctrl) => #t))
              ;; Explicit #f unregister clears active controller
              (register-sparse-expert-controller! #f)
              (check (engine-sparse-expert-controller) => #f)
              (check (active-sparse-expert-controller-capability) => #f)))
          (if prev
            (register-sparse-expert-controller-capability! prev)
            (unregister-sparse-expert-controller-capability!)))))

    (test-case "LiveWaveObserverCap. domain guard (batch > 0, wave_us >= 0), fail-closed & concurrent dispatch"
      (let* ((prev (active-live-wave-observer-capability))
             (obs-count (make-atomic-fxbox 0))
             (obs-batch-sum (make-atomic-fxbox 0)))
        (unwind-protect
          (begin
            (check (%raises? (lambda () (make-live-wave-observer-capability 'bad 'not-a-proc))) => #t)
            (check (%raises? (lambda () (register-live-wave-observer! "bad-obs"))) => #t)
            (let ((cap (make-live-wave-observer-capability
                         'test-live-obs
                         (lambda (b w)
                           (atomic-fxbox-fetch-add! obs-count 1 (memory-order relaxed))
                           (atomic-fxbox-fetch-add! obs-batch-sum (fx+ b w) (memory-order relaxed))))))
              (check (live-wave-observer-capability? cap) => #t)
              (check (pair? (memq 'clos-mop-live-wave-observer (engine-capabilities cap))) => #t)
              (register-live-wave-observer!
                (lambda (b w)
                  (atomic-fxbox-fetch-add! obs-count 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! obs-batch-sum (fx+ b w) (memory-order relaxed))))
              ;; Domain guard: non-positive batch or negative wave_us MUST NOT invoke observer
              (live-pareto-kdt-observe-wave! 0 10)
              (live-pareto-kdt-observe-wave! -2 10)
              (live-pareto-kdt-observe-wave! 4 -1)
              (check (atomic-fxbox-ref obs-count (memory-order acquire)) => 0)
              ;; Concurrent valid observations from 4 threads
              (let ((ths
                     (map (lambda (_i)
                            (spawn
                              (lambda ()
                                (let lp ((k 0))
                                  (when (fx< k 16)
                                    (live-pareto-kdt-observe-wave! 2 3)
                                    (lp (fx+ k 1)))))))
                          '(0 1 2 3))))
                (for-each thread-join! ths))
              (check (atomic-fxbox-ref obs-count (memory-order acquire)) => 64)
              (check (atomic-fxbox-ref obs-batch-sum (memory-order acquire)) => 320)
              ;; Explicit #f unregistration
              (register-live-wave-observer! #f)
              (check (active-live-wave-observer-capability) => #f)))
          (if prev
            (register-live-wave-observer-capability! prev)
            (unregister-live-wave-observer-capability!)))))

    (test-case "All 14 runtime/* packages own declarative Yuanxu build.ss specs"
      (let ((pkgs '("batch-coalescer" "concurrency" "config" "continuation"
                    "decode" "emmu-kv" "epistemic-attention" "evolution"
                    "inference-engine" "oopp-prefill" "recurrent-state"
                    "residency" "substrate-bridge" "wave-compiler")))
        (for-each
          (lambda (p)
            (check (file-exists? (string-append "runtime/" p "/build.ss")) => #t))
          pkgs)))))
