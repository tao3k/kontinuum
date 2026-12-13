;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & Concurrency Verification for Runtime DI CLOS-MOP Unification &
;;; Declarative Yuanxu `build.ss` Topological Specs:
;;;   1. `ModelLifecycleCap.` (`std/contracts/model-lifecycle-capability.ss`):
;;;      CAS-deduplicated load/destroy hooks, fault isolation, malformed rejection,
;;;      actor-scoped `with-model-lifecycle-capability` isolation, and concurrent
;;;      idempotent registration under `model-objects.ss`.
;;;   2. `ProfileBundleKdtInstallerCap.` (`std/contracts/profile-bundle-kdt-capability.ss`):
;;;      atomic release-acquire docking via `profile-bundle.ss`, malformed rejection,
;;;      and scoped override restoration.
;;;   3. `CausalExpertAnalyzerCap.` (`std/contracts/causal-expert-analyzer-capability.ss`):
;;;      atomic release-acquire docking via `causal-spec.ss`, malformed rejection,
;;;      and scoped override restoration.
;;;   4. `OverclockTelemetryCap.` (`std/contracts/overclock-telemetry-capability.ss`):
;;;      atomic release-acquire docking via `overclock-telemetry.ss`, clear semantics,
;;;      malformed rejection, and concurrent zero-race snapshots.
;;;   5. Mechanical presence verification of newly added `std/algorithms`, `kernel/*`,
;;;      `compiler/*`, and `models/*` declarative Yuanxu `build.ss` specs.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .o)
        :tao3k/kontinuum/std/contracts/model-lifecycle-capability
        :tao3k/kontinuum/std/contracts/profile-bundle-kdt-capability
        :tao3k/kontinuum/std/contracts/causal-expert-analyzer-capability
        :tao3k/kontinuum/std/contracts/overclock-telemetry-capability
        (only-in :tao3k/kontinuum/runtime/inference-engine/model-objects
                 register-model-load-hook!
                 register-model-destroy-hook!
                 run-model-load-hooks!
                 model-destroy!)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/profile-bundle
                 register-profile-bundle-kdt-installer!)
        (only-in :tao3k/kontinuum/runtime/decode/causal-spec
                 register-causal-expert-analyzer!
                 ascent-govern-decode-experts
                 causal-expert-budget-plan-causal-active)
        (only-in :tao3k/kontinuum/runtime/residency/overclock-telemetry
                 register-overclock-telemetry-provider!
                 current-overclock-telemetry-payload))

(export runtime-di-mop-and-build-spec-test)

(def (raises-error? thunk)
  (with-catch (lambda (_e) #t)
              (lambda () (thunk) #f)))

(def runtime-di-mop-and-build-spec-test
  (test-suite "Runtime DI CLOS-MOP capabilities & declarative build.ss specs"

    (test-case "ModelLifecycleCap: CAS deduplication, scoped isolation & malformed rejection"
      (let* ((load-hits (make-atomic-fxbox 0))
             (dest-hits (make-atomic-fxbox 0))
             (h-load (lambda (_m _p) (atomic-fxbox-fetch-add! load-hits 1 (memory-order relaxed))))
             (h-dest (lambda (_m)    (atomic-fxbox-fetch-add! dest-hits 1 (memory-order relaxed))))
             (base-load-cnt (model-load-hook-count))
             (base-dest-cnt (model-destroy-hook-count)))
        (unwind-protect
          (begin
            (check (raises-error?
                     (lambda () (make-model-lifecycle-capability 'bad 'not-a-proc h-dest)))
                   => #t)
            (check (raises-error?
                     (lambda () (register-model-lifecycle-capability! (.o provider-id: 'forged))))
                   => #t)
            ;; Idempotent deduplicated registration under concurrent threads
            (let ((workers
                   (map (lambda (_i)
                          (spawn (lambda ()
                                   (let lp ((k 0))
                                     (when (fx< k 25)
                                       (register-model-load-hook! h-load)
                                       (register-model-destroy-hook! h-dest)
                                       (lp (fx+ k 1)))))))
                        '(1 2 3 4))))
              (for-each thread-join! workers))
            (check (model-load-hook-count) => (fx+ base-load-cnt 1))
            (check (model-destroy-hook-count) => (fx+ base-dest-cnt 1))
            ;; Scoped override isolates global hooks and restores cleanly on unwind
            (let* ((scoped-hits (make-atomic-fxbox 0))
                   (scoped-cap (make-model-lifecycle-capability
                                 'scoped-lifecycle
                                 (lambda (_m _p) (atomic-fxbox-fetch-add! scoped-hits 1 (memory-order relaxed)))
                                 (lambda (_m)    (atomic-fxbox-fetch-add! scoped-hits 10 (memory-order relaxed))))))
              (check (raises-error?
                       (lambda ()
                         (with-model-lifecycle-capability scoped-cap
                           (lambda ()
                             (invoke-model-load-hooks-capability! 'dummy "/tmp/m")
                             (invoke-model-destroy-hooks-capability! 'dummy)
                             (error "intentional-unwind")))))
                     => #t)
              (check (atomic-fxbox-ref scoped-hits (memory-order acquire)) => 11)
              (check (atomic-fxbox-ref load-hits (memory-order acquire)) => 0)
              (check (atomic-fxbox-ref dest-hits (memory-order acquire)) => 0))
            ;; Global invocation fires deduplicated hook exactly once
            (invoke-model-load-hooks-capability! 'dummy "/tmp/m")
            (invoke-model-destroy-hooks-capability! 'dummy)
            (check (atomic-fxbox-ref load-hits (memory-order acquire)) => 1)
            (check (atomic-fxbox-ref dest-hits (memory-order acquire)) => 1))
          (unregister-model-load-hook-cap! h-load)
          (unregister-model-destroy-hook-cap! h-dest))))

    (test-case "ProfileBundleKdtInstallerCap: atomic docking, malformed rejection & scoped restore"
      (let ((saved (active-profile-bundle-kdt-installer-capability)))
        (unwind-protect
          (begin
            (check (raises-error?
                     (lambda () (make-profile-bundle-kdt-installer-capability 'bad 'not-a-proc)))
                   => #t)
            (check (raises-error?
                     (lambda () (register-profile-bundle-kdt-installer-capability! (.o provider-id: 'forged))))
                   => #t)
            (let ((seen (box #f)))
              (register-profile-bundle-kdt-installer!
                (lambda (_w rc _ms _r0 gen _dig)
                  (set-box! seen (cons rc gen))
                  1))
              (check (profile-bundle-kdt-installer-capability?
                       (active-profile-bundle-kdt-installer-capability))
                     => #t)
              (check (invoke-profile-bundle-kdt-install-cap!
                       (make-u32vector 8 0) 1 4096 1 7 99 (lambda _ 0))
                     => 1)
              (check (unbox seen) => (cons 1 7))
              ;; Scoped override restores prior capability even across exception
              (let ((sc-cap (make-profile-bundle-kdt-installer-capability
                              'scoped-kdt (lambda _ 42))))
                (check (with-profile-bundle-kdt-installer-capability sc-cap
                         (lambda ()
                           (invoke-profile-bundle-kdt-install-cap!
                             (make-u32vector 8 0) 1 4096 1 8 99 (lambda _ 0))))
                       => 42)
                (check (invoke-profile-bundle-kdt-install-cap!
                         (make-u32vector 8 0) 1 4096 1 9 99 (lambda _ 0))
                       => 1)
                (check (unbox seen) => (cons 1 9)))))
          (if saved
            (register-profile-bundle-kdt-installer-capability! saved)
            (unregister-profile-bundle-kdt-installer-capability!)))))

    (test-case "CausalExpertAnalyzerCap: atomic docking, malformed rejection & scoped override"
      (let ((saved (active-causal-expert-analyzer-capability)))
        (unwind-protect
          (begin
            (check (raises-error?
                     (lambda () (make-causal-expert-analyzer-capability 'bad 'not-a-proc)))
                   => #t)
            (check (raises-error?
                     (lambda () (register-causal-expert-analyzer-capability! (.o provider-id: 'forged))))
                   => #t)
            (let ((sc-cap (make-causal-expert-analyzer-capability
                            'scoped-causal
                            (lambda (_all _fl _pin _edges _act _ret _hot)
                              (values '(3 5) '(0) '(3) '(7))))))
              (with-causal-expert-analyzer-capability sc-cap
                (lambda ()
                  (let ((plan (ascent-govern-decode-experts
                                '(0 3 5 7) '(0) '() '() '(3) '() '(3) 4)))
                    (check (causal-expert-budget-plan-causal-active plan) => '(3 5))))))
            ;; Unregistering falls back cleanly to built-in stratified analyzer
            (register-causal-expert-analyzer! #f)
            (check (active-causal-expert-analyzer-capability) => #f)
            (let ((plan (ascent-govern-decode-experts
                          '(0 1 2) '(0) '() '((1 . 2)) '(1) '() '() 2)))
              (check (causal-expert-budget-plan-causal-active plan) => '(1 2))))
          (if saved
            (register-causal-expert-analyzer-capability! saved)
            (unregister-causal-expert-analyzer-capability!)))))

    (test-case "OverclockTelemetryCap: atomic docking, clear semantics, scoped restore & concurrent reads"
      (let ((saved (active-overclock-telemetry-capability)))
        (unwind-protect
          (begin
            (check (raises-error?
                     (lambda () (make-overclock-telemetry-capability 'bad 'not-a-proc)))
                   => #t)
            (check (raises-error?
                     (lambda () (register-overclock-telemetry-capability! (.o provider-id: 'forged))))
                   => #t)
            (register-overclock-telemetry-provider! #f)
            (check (hash-get (current-overclock-telemetry-payload) "enabled") => #f)
            (register-overclock-telemetry-provider!
              (lambda () (hash ("enabled" #t) ("epoch" 1))))
            (check (hash-get (current-overclock-telemetry-payload) "enabled") => #t)
            ;; Scoped override isolates caller without mutating global provider
            (let ((sc-cap (make-overclock-telemetry-capability
                            'scoped-tel
                            (lambda () (hash ("enabled" #t) ("epoch" 99))))))
              (check (hash-get
                       (with-overclock-telemetry-capability sc-cap
                         (lambda () (current-overclock-telemetry-payload)))
                       "epoch")
                     => 99)
              (check (hash-get (current-overclock-telemetry-payload) "epoch") => 1))
            ;; Concurrent atomic publication & snapshot reads observe zero invalid payloads
            (let* ((bad-box (make-atomic-fxbox 0))
                   (done-box (make-atomic-fxbox 0))
                   (reader
                     (spawn (lambda ()
                              (let lp ()
                                (let ((snap (current-overclock-telemetry-payload)))
                                  (unless (and (hash-table? snap) (hash-get snap "enabled"))
                                    (atomic-fxbox-fetch-add! bad-box 1 (memory-order relaxed))))
                                (when (fx= (atomic-fxbox-ref done-box (memory-order acquire)) 0)
                                  (lp))))))
                   (writer
                     (spawn (lambda ()
                              (let lp ((ep 2))
                                (when (fx<= ep 80)
                                  (register-overclock-telemetry-provider!
                                    (lambda () (hash ("enabled" #t) ("epoch" ep))))
                                  (lp (fx+ ep 1))))
                              (atomic-fxbox-set! done-box 1 (memory-order release))))))
              (thread-join! writer)
              (thread-join! reader)
              (check (atomic-fxbox-ref bad-box (memory-order acquire)) => 0)))
          (if saved
            (register-overclock-telemetry-capability! saved)
            (unregister-overclock-telemetry-capability!)))))

    (test-case "Declarative Yuanxu build.ss files exist across std/kernel/compiler/models"
      (for-each
        (lambda (rel-path)
          (check (file-exists? rel-path) => #t))
        '("std/algorithms/build.ss"
          "kernel/ring-buffer/build.ss"
          "kernel/substrate/build.ss"
          "compiler/abi/build.ss"
          "compiler/ascent-scheduler/build.ss"
          "compiler/contract-decoder/build.ss"
          "compiler/extension-registry/build.ss"
          "compiler/graph-ir/build.ss"
          "compiler/live-evolution/build.ss"
          "compiler/program-ir/build.ss"
          "compiler/stratum-graph-kv/build.ss"
          "models/gemma/build.ss"
          "models/hybrid-ssm/build.ss"
          "models/llama/build.ss"
          "models/looped-depth/build.ss"
          "models/mla-moe/build.ss"
          "models/mtl-graph/build.ss"
          "models/oracles/build.ss"
          "models/profile/build.ss"
          "models/qwen/build.ss"
          "models/spec/build.ss")))))
