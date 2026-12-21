;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Closed-Loop Optimizer (`Reasoning.evolution +optimizer`) + `Std.Testing`
;;; Operator Non-Regression & Factor-Attribution + Live S-Tile-Lang Metal/Ascend
;;; Silicon Verification Suite (`optimizer-and-s-tile-lang-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/std/testing/syntax
        :tao3k/kontinuum/reasoning/evolution/features/optimizer/objects
        :tao3k/kontinuum/kernel/tile-crucible/s-tile-lang-operator-specs)

(export optimizer-and-s-tile-lang-pbt-test)

;; Pure synthetic operator spec for deterministic red/blue PBT (zero hardware noise)
(define-operator-spec SyntheticRooflineSpec. [OperatorVerificationSpec.]
  backend: 'synthetic-sim
  max-abs-err-budget: 1.0e-4
  min-non-regression-ratio: 0.97
  min-improvement-ratio: 1.03
  peak-bandwidth-gb-s: 150.0
  baseline-config: '((fusion . off) (exp-fast . #f) (vec . 1))
  factor-axes:
    (list
      (make-operator-factor-axis 'fusion '(off on) 'off 'fusion "Fuse producer/consumer")
      (make-operator-factor-axis 'exp-fast '(#f #t) #f 'transcendental "Fast exp2 SFU path")
      (make-operator-factor-axis 'vec '(1 4) 1 'vectorization "Vector width (4 causes register cliff)"))
  .evaluate-candidate:
    (lambda (cfg)
      (let* ((f  (operator-config-ref cfg 'fusion 'off))
             (ef (operator-config-ref cfg 'exp-fast #f))
             (vw (operator-config-ref cfg 'vec 1))
             (lat (fl* (if (eq? f 'on) 400.0 600.0)
                       (fl* (if ef 0.72 1.0)
                            (if (fx= vw 4) 1.35 1.0))))
             (bytes (if (eq? f 'on) 50000000 67000000))
             (gbs   (fl/ (exact->inexact bytes) (fl* lat 1000.0))))
        (make-operator-eval-report
          'synthetic-roofline 'synthetic-sim cfg
          compile-ok?: #t audit-ok?: #t parity-ok?: #t
          max-abs-err: 1.0e-6 nan-inf-count: 0
          latency-us: lat achieved-gb-s: gbs memory-bytes: bytes
          launch-count: (if (eq? f 'on) 1 2)
          sfu-op-count: (if ef 0 1)
          reg-reread-count: (if (eq? f 'on) 0 2)))))

(def optimizer-and-s-tile-lang-pbt-test
  (test-suite "Reasoning +optimizer, Std.Testing Operator Attribution & Live S-Tile-Lang Silicon"

    (test-case "1. Sealed Contracts, Syntax Forms & Fail-Closed Config/JSON Validation"
      (check (operator-bench-sealed?) => #t)
      (check (optimizer-sealed?) => #t)
      (check (s-tile-lang-operator-specs-sealed?) => #t)
      (let ((axes (.@ SyntheticRooflineSpec. factor-axes)))
        (check (operator-config-valid? axes '((fusion . on))) => #t)
        (check (operator-config-valid? axes '((bogus-axis . on))) => #f)
        (check (operator-config-valid? axes '((vec . 8))) => #f)
        ;; Valid JSON wrapped inside reasoning <thought> tags + string coercion
        (let ((p1 (parse-llm-opt-proposal
                    axes
                    "<thought>We are launch-bound; fuse first.</thought>\n{\"factor_overrides\": {\"fusion\": \"on\", \"vec\": \"1\"}, \"hypothesis\": \"eliminate intermediate HBM write\"}")))
          (check (opt-proposal-valid-proposal? p1) => #t)
          (check (operator-config-ref (opt-proposal-factor-overrides p1) 'fusion) => 'on)
          (check (operator-config-ref (opt-proposal-factor-overrides p1) 'vec) => 1))
        ;; Hallucinated axis or out-of-domain value rejected fail-closed
        (let ((p2 (parse-llm-opt-proposal axes "{\"factor_overrides\": {\"nonexistent\": 4}}"))
              (p3 (parse-llm-opt-proposal axes "{\"factor_overrides\": {\"vec\": 16}}"))
              (p4 (parse-llm-opt-proposal axes "no json here at all")))
          (check (opt-proposal-valid-proposal? p2) => #f)
          (check (opt-proposal-valid-proposal? p3) => #f)
          (check (opt-proposal-valid-proposal? p4) => #f))
        ;; Factor-derived Byte-DFA JSON Schema generation
        (let ((js (build-optimizer-json-schema axes)))
          (check (hash-get js "type") => "json_schema")
          (check (hash-table? (hash-get js "json_schema")) => #t)))
      ;; Standalone `Std.Testing` operator syntax assertion
      (check-operator-candidate SyntheticRooflineSpec. '((fusion . on) (exp-fast . #t))))

    (test-case "2. Monotone Non-Regression, Ceteris-Paribus Taboo & Human/Heuristic Proposers"
      ;; Human user tries a regressing move (`vec=4`), then winning moves (`fusion=on`, `exp-fast=#t`)
      (let* ((sess  (create-opt-session SyntheticRooflineSpec.))
             (human (make-kernel-human-optimizer
                      scripted-overrides: '(((vec . 4))
                                            ((fusion . on))
                                            ((exp-fast . #t)))))
             (hist  (opt-run-loop! sess human 4))
             (sum   (opt-session-summary sess)))
        (check (length hist) => 3)
        ;; Step 1 (`vec=4`) regressed by 1.35x -> rejected & conditioned-tabooed under OPT:INCUMBENT:0;
        ;; subsequent promotions retract stale OPT:INCUMBENT:0 taboos via Kleene LFP DReD while
        ;; keeping the exact failing config immortally banned!
        (check (opt-step-record-promoted? (list-ref hist 0)) => #f)
        (check (opt-step-record-tabooed-pairs (list-ref hist 0)) => '((vec . 4)))
        (check (pair? (member "vec=4" (causal-opt-retracted-taboos sess))) => #t)
        (check (causal-opt-config-tried? sess (opt-step-record-config-alist (list-ref hist 0))) => #t)
        ;; Steps 2 & 3 strictly promoted monotonically!
        (check (opt-step-record-promoted? (list-ref hist 1)) => #t)
        (check (opt-step-record-promoted? (list-ref hist 2)) => #t)
        (check (cdr (assq 'fast-fifty? sum)) => #t)
        (check (> (cdr (assq 'speedup sum)) 2.0) => #t))
      ;; General POO `FactorGuidedOptimizer.` & child `KernelFactorGuidedOptimizer.`
      (let* ((sess2 (create-opt-session SyntheticRooflineSpec.))
             (_h    (opt-run-loop! sess2 KernelFactorGuidedOptimizer. 6))
             (sum2  (opt-session-summary sess2)))
        (check (cdr (assq 'champion-config sum2)) => '((fusion . on) (exp-fast . #t) (vec . 1)))
        (check (opt-session-taboo? sess2 'vec 4) => #t)
        (check (> (cdr (assq 'speedup sum2)) 2.0) => #t)))

    (test-case "3. Ascend 910B Bare-CCE CST Closed-Loop Optimization (Zero Regression)"
      (let* ((sess (create-opt-session STileRmsNormSwiGluAscendSpec.))
             (_h   (opt-run-loop! sess KernelFactorGuidedOptimizer. 6))
             (sum  (opt-session-summary sess)))
        (displayln "[OPT-ASCEND-910B] " (format-opt-session-report sess))
        (check (cdr (assq 'fast-fifty? sum)) => #t)
        (check (> (cdr (assq 'speedup sum)) 2.5) => #t)
        (check (cdr (assq 'champion-config sum))
               => '((fusion-mode . fused) (trans-mode . exp2-poly) (double-buffer . 2)))))

    (test-case "4. Live Apple Silicon Metal 3 Closed-Loop Optimization (Softmax & RMSNorm+SwiGLU)"
      ;; 4a. Online Softmax (2048x512)
      (let* ((sess-sm (create-opt-session STileSoftmaxMetalSpec.))
             (_h      (opt-run-loop! sess-sm KernelFactorGuidedOptimizer. 5))
             (sum-sm  (opt-session-summary sess-sm)))
        (displayln "[OPT-METAL-SOFTMAX] " (format-opt-session-report sess-sm))
        (check (cdr (assq 'fast-twenty? sum-sm)) => #t)
        (check (> (cdr (assq 'speedup sum-sm)) 1.35) => #t))
      ;; 4b. RMSNorm + SwiGLU (2048x2048)
      (let* ((sess-rs (create-opt-session STileRmsNormSwiGluMetalSpec.))
             (_h      (opt-run-loop! sess-rs KernelFactorGuidedOptimizer. 6))
             (sum-rs  (opt-session-summary sess-rs)))
        (displayln "[OPT-METAL-RMSSWIGLU] " (format-opt-session-report sess-rs))
        (check (cdr (assq 'fast-twenty? sum-rs)) => #t)
        (check (> (cdr (assq 'speedup sum-rs)) 1.25) => #t)))))
