;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/s-tile-lang/contract.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/s-tile-lang/contract)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (KernelTileLangContractAlgebraSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-tile-lang-contract-algebra-safety"
  source-path:          "kernel/s-tile-lang/contract.ss"
  boundary-probe-id:    "kernel-tile-lang-contract-algebra-safety:bounds"
  concurrency-probe-id: "kernel-tile-lang-contract-algebra-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Load-time O(1) eq? symbol sets & POO contract types
    (cf-assert-true!  "op-linear"    (tile-operator-symbol? 'linear))
    (cf-assert-true!  "op-moe-down"  (element? TileOperatorSymbol 'moe-down))
    (cf-assert-false! "op-bogus"     (tile-operator-symbol? 'bogus-op))
    (cf-assert-true!  "fam-mma"      (tile-family-symbol? 'compact-sram-mma))
    (cf-assert-true!  "fam-lut"      (element? TileFamilySymbol 'ternary-lut-simd))
    (cf-assert-false! "fam-bogus"    (tile-family-symbol? 'bogus-fam))
    (cf-assert-true!  "cov-ok"       (element? BatchCoverageModeSymbol 'exact-single-pass))
    (cf-assert-false! "cov-bad"      (batch-coverage-mode-symbol? 'bogus-cov))
    (cf-assert-true!  "rec-ok"       (element? RecurrentCommitPolicySymbol 'async-snapshot-zero-replay))
    (cf-assert-false! "rec-bad"      (recurrent-commit-policy-symbol? 'bogus-rec))

    ;; 2. SRAM & MMA algebraic formulas + fail-closed zero-guarding (no negative SRAM, no div-by-zero)
    (cf-assert-eq! "sram-mma"     (compute-tile-sram-bytes 'compact-sram-mma 16 32 32 4 1 2) 3456)
    (cf-assert-eq! "sram-half"    (compute-tile-sram-bytes 'bank-free-half-staging-simd 16 32 32 4 1 2) 1152)
    (cf-assert-eq! "sram-lut"     (compute-tile-sram-bytes 'ternary-lut-simd 16 32 32 0 1 2) 2560)
    (cf-assert-eq! "sram-gemv"    (compute-tile-sram-bytes 'zero-shift-hoisted-gemv 16 32 32 0 1 2) 0)
    (cf-assert-eq! "sram-neg-m"   (compute-tile-sram-bytes 'compact-sram-mma -16 32 32 4 1 2) 0)
    (cf-assert-eq! "sram-neg-pad" (compute-tile-sram-bytes 'compact-sram-mma 16 32 32 -4 1 2) 0)
    (cf-assert-eq! "sram-bad-fam" (compute-tile-sram-bytes 'bogus 16 32 32 4 1 2) 0)

    (cf-assert-eq! "mma-fp32"     (compute-live-mma-accumulators 'compact-sram-mma 32 32 4 1 8 8 'fp32-zero-ulp) 4)
    (cf-assert-eq! "mma-fp16"     (compute-live-mma-accumulators 'coalesced-narrow-mma 32 32 2 2 8 8 'fp16-high-throughput) 8)
    (cf-assert-eq! "mma-nonmma"   (compute-live-mma-accumulators 'zero-shift-hoisted-gemv 32 32 4 1 8 8 'fp32-zero-ulp) 0)
    (cf-assert-eq! "mma-div0-w"   (compute-live-mma-accumulators 'compact-sram-mma 32 32 0 1 8 8 'fp32-zero-ulp) 0)
    (cf-assert-eq! "mma-div0-m"   (compute-live-mma-accumulators 'compact-sram-mma 32 32 4 1 0 8 'fp32-zero-ulp) 0)
    (cf-assert-false! "sram-in-bad"  (tile-sram-inputs-valid? 'compact-sram-mma 0 32 32 0 1 2))
    (cf-assert-false! "mma-in-bad"   (tile-mma-inputs-valid? 'compact-sram-mma 32 32 0 1 8 8 'fp32-zero-ulp))

    ;; 3. Coherent descriptor + fail-closed checked constructor + tampered drift rejection
    (let* ((d-ok (make-checked-algebraic-tile-descriptor
                   'feat 'impl 'compact-sram-mma 'linear 'q4_0 "pso_ok"
                   16 32 32 128 bank-pad: 4 warps-per-tg: 4 uses-matrix-engine?: #t))
           (d-tamper (make-tile-kernel-descriptor
                       'feat 'impl 'compact-sram-mma 'linear 'q4_0 "pso_bad"
                       16 32 32 32 4 1 128 4 99999 2 'fp32-zero-ulp 1 'multi-pass-tiled 1 64 #f #t))
           (p-ok (make-tile-dispatch-plan 'feat 'impl "pso_ok" 32 2 128 12.5 16 3456 2))
           (p-neg (make-tile-dispatch-plan 'feat 'impl "pso_ok" 32 2 128 -1.0 16 3456 2))
           (p-nan (make-tile-dispatch-plan 'feat 'impl "pso_ok" 32 2 128 +nan.0 16 3456 2)))
      (cf-assert-true!  "desc-ok"     (tile-kernel-descriptor-coherent? d-ok))
      (cf-assert-false! "desc-tamper" (tile-kernel-descriptor-coherent? d-tamper))
      (cf-assert-false! "desc-non"    (tile-kernel-descriptor-coherent? 'nope))
      (cf-assert-true!  "plan-ok"     (tile-dispatch-plan-coherent? p-ok))
      (cf-assert-false! "plan-neg"    (tile-dispatch-plan-coherent? p-neg))
      (cf-assert-false! "plan-nan"    (tile-dispatch-plan-coherent? p-nan))
      (cf-assert-rejects! "checked-bad-stripe"
        (lambda () (make-checked-algebraic-tile-descriptor
                     'f 'i 'compact-sram-mma 'linear 'q4_0 "p" 16 32 32 128 stripe-n: 64)))
      (cf-assert-rejects! "checked-inv-batch"
        (lambda () (make-checked-algebraic-tile-descriptor
                     'f 'i 'compact-sram-mma 'linear 'q4_0 "p" 16 32 32 128 min-batch: 64 max-batch: 8)))
      (cf-assert-rejects! "checked-empty-pso"
        (lambda () (make-checked-algebraic-tile-descriptor
                     'f 'i 'compact-sram-mma 'linear 'q4_0 "" 16 32 32 128)))))

  state-check!:
  (lambda (st _idx)
    (let* ((tm   (cf-jint  (cf-jref st "tileM")))
           (tn   (cf-jint  (cf-jref st "tileN")))
           (sn   (cf-jint  (cf-jref st "stripeN")))
           (tk   (cf-jint  (cf-jref st "tileK")))
           (pad  (cf-jint  (cf-jref st "bankPad")))
           (wpt  (cf-jint  (cf-jref st "warpsPerTg")))
           (sram (cf-jint  (cf-jref st "sramBytes")))
           (live (cf-jint  (cf-jref st "liveAcc")))
           (uo   (cf-jbool (cf-jref st "unsafeObserved")))
           (d (make-checked-algebraic-tile-descriptor
                'f 'i 'compact-sram-mma 'linear 'q4_0 "pso_st"
                tm tn tk (fx* wpt 32) stripe-n: sn bank-pad: pad warps-per-tg: wpt)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-desc-coh"  (tile-kernel-descriptor-coherent? d))
      (cf-assert-eq! "st-sram-eq"   (tile-kernel-descriptor-sram-bytes d) sram)
      (cf-assert-eq! "st-live-eq"   (tile-kernel-descriptor-live-mma-accumulators d) live)))

  concurrency-step!:
  (lambda (wid it)
    (let* ((tm (if (fx= (fxmodulo (fx+ wid it) 2) 0) 16 32))
           (d (make-checked-algebraic-tile-descriptor
                'f 'i 'compact-sram-mma 'linear 'q4_0 "pso_w"
                tm 32 32 128 bank-pad: 4 warps-per-tg: 4)))
      (cf-assert-true! "w-op"   (tile-operator-symbol? 'linear))
      (cf-assert-true! "w-fam"  (tile-family-symbol? 'compact-sram-mma))
      (cf-assert-true! "w-desc" (tile-kernel-descriptor-coherent? d))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((tm  (cf-jint (cf-jref final-st "tileM")))
          (tn  (cf-jint (cf-jref final-st "tileN")))
          (sn  (cf-jint (cf-jref final-st "stripeN")))
          (tk  (cf-jint (cf-jref final-st "tileK")))
          (pad (cf-jint (cf-jref final-st "bankPad")))
          (wpt (cf-jint (cf-jref final-st "warpsPerTg"))))
      (cf-assert-false! "attack-sram-in-invalid"
        (tile-sram-inputs-valid? 'compact-sram-mma tm sn tk pad 1 2))
      (cf-assert-false! "attack-mma-in-invalid"
        (tile-mma-inputs-valid? 'compact-sram-mma tm sn wpt 1 8 8 'fp32-zero-ulp))
      (cf-assert-false! "attack-desc-rejected"
        (tile-kernel-descriptor-coherent?
          (make-algebraic-tile-descriptor
            'f 'i 'compact-sram-mma 'linear 'q4_0 "pso_atk"
            tm tn tk 128 stripe-n: sn bank-pad: pad warps-per-tg: wpt))))))

(def (main . args)
  (conformance-funflow-main! KernelTileLangContractAlgebraSafetySpec. args))
