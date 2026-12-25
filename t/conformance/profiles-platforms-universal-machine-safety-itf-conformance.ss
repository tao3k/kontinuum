;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `profiles/platforms/universal.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .mix object?)
        (only-in :tao3k/kontinuum/std/contracts/protocols
                 engine-contract-admissible?
                 engine-capabilities
                 engine-diagnostics)
        :tao3k/kontinuum/profiles/platforms/universal
        :tao3k/kontinuum/std/testing/conformance-funflow)

(include "conformance-funflow-runner.ss")

(.def (ProfilesPlatformsUniversalMachineSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "profiles-platforms-universal-machine-safety"
  source-path:          "profiles/platforms/universal.ss"
  boundary-probe-id:    "profiles-platforms-universal-machine-safety:bounds"
  concurrency-probe-id: "profiles-platforms-universal-machine-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Base prototypes coherence & CLOS-MOP admissibility
    (cf-assert-true!  "models-coherent"  (universal-models-coherent? UniversalModels.))
    (cf-assert-true!  "ops-coherent"     (universal-ops-coherent? UniversalOps.))
    (cf-assert-true!  "machine-coherent" (universal-machine-coherent? UniversalMachine.))
    (cf-assert-true!  "models-admissible" (engine-contract-admissible? UniversalModels. #f))
    (cf-assert-true!  "ops-admissible"    (engine-contract-admissible? UniversalOps. #f))
    (cf-assert-true!  "mach-admissible"   (engine-contract-admissible? UniversalMachine. #f))
    (cf-assert-true!  "caps-nonempty"     (pair? (engine-capabilities UniversalMachine.)))
    (cf-assert-true!  "diags-nonempty"    (pair? (engine-diagnostics UniversalMachine. #f)))
    (cf-assert-true!  "sram-pos"          (fx> (.@ (.@ UniversalMachine. hardware) core-sram-bytes) 0))

    ;; 2. Load-time O(1) eq? static model index covers all 5 canonical families
    (for-each
      (lambda (arch)
        (cf-assert-true! (string-append "static-hit-" (symbol->string arch))
          (object? (universal-models-static-lookup arch))))
      '(qwen2 qwen3 qwen35 qwen4 gemma4))
    (cf-assert-false! "static-miss-sym"    (universal-models-static-lookup 'nonexistent-arch))
    (cf-assert-false! "static-miss-nonstr" (universal-models-static-lookup "qwen35"))

    ;; 3. Negative coherence probes (missing arch, empty ops, bad factor, zero SRAM)
    (let* ((bad-models (.mix (.o catalog: '((qwen2 . bad))) UniversalModels.))
           (bad-ops-empty (.mix (.o ops: '()) UniversalOps.))
           (bad-ops-fac (.mix (.o coalesced-narrow-factor: 0.0) UniversalOps.))
           (bad-hw (.mix (.o core-sram-bytes: 0) (.@ UniversalMachine. hardware)))
           (bad-mach (.mix (.o hardware: bad-hw) UniversalMachine.)))
      (cf-assert-false! "reject-bad-models"    (universal-models-coherent? bad-models))
      (cf-assert-false! "reject-nonobj-models" (universal-models-coherent? 'nope))
      (cf-assert-false! "reject-empty-ops"     (universal-ops-coherent? bad-ops-empty))
      (cf-assert-false! "reject-zero-factor"   (universal-ops-coherent? bad-ops-fac))
      (cf-assert-false! "reject-nonobj-ops"    (universal-ops-coherent? 'nope))
      (cf-assert-false! "reject-zero-sram"     (universal-machine-coherent? bad-mach))
      (cf-assert-false! "reject-nonobj-mach"   (universal-machine-coherent? 'nope))))

  state-check!:
  (lambda (st _idx)
    (let ((ac   (cf-jint  (cf-jref st "archCount")))
          (oc   (cf-jint  (cf-jref st "opCount")))
          (sram (cf-jint  (cf-jref st "coreSramBytes")))
          (fr   (cf-jbool (cf-jref st "forcedReady")))
          (uo   (cf-jbool (cf-jref st "unsafeObserved"))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-forced"    fr)
      (cf-assert-true!  "st-ac-ge5"    (fx>= ac 5))
      (cf-assert-true!  "st-oc-pos"    (fx>= oc 1))
      (cf-assert-true!  "st-sram-pos"  (fx> sram 0))
      (cf-assert-true!  "st-live-coh"  (universal-machine-coherent? UniversalMachine.))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((arches '#(qwen2 qwen3 qwen35 qwen4 gemma4))
           (arch (vector-ref arches (fxmodulo (fx+ wid it) 5))))
      (cf-assert-true! "w-lookup" (object? (universal-models-static-lookup arch)))
      (cf-assert-true! "w-coh"    (universal-machine-coherent? UniversalMachine.))
      (cf-assert-true! "w-ops"    (pair? (.@ (.@ UniversalMachine. ops) ops)))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((sram (cf-jint (cf-jref final-st "coreSramBytes")))
           (bad-hw (.mix (.o core-sram-bytes: sram) (.@ UniversalMachine. hardware)))
           (bad-mach (.mix (.o hardware: bad-hw) UniversalMachine.))
           (bad-models (.mix (.o catalog: '()) UniversalModels.)))
      (cf-assert-false! "attack-bad-models-rejected" (universal-models-coherent? bad-models))
      (cf-assert-false! "attack-zero-sram-rejected"  (universal-machine-coherent? bad-mach)))))

(def (main . args)
  (conformance-funflow-main! ProfilesPlatformsUniversalMachineSafetySpec. args))
