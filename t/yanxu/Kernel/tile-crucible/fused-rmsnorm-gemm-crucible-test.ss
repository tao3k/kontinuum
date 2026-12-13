;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Test Suite for:
;;;   1. Real Fused RMSNorm+GEMM, Fused RMSNorm+SwiGLU FFN & Fused RoPE+Shortlist
;;;      Multi-Axis Crucible Optimization & Inverse Roofline Calibration
;;;   2. Pareto-Optimal Winner Self-Crystallization (`crystallize-pareto-winner`,
;;;      `crystallize-crucible-pareto-module`, `write-crystallized-pareto-module!`)
;;;      with Exact Round-Trip `dsl/tile-op-spec-v1` `content-key` Bijection
;;;   3. Closed-Loop LLM Operator Search JSON Diagnostic & Mutation Protocol
;;;      (`crucible/llm-feedback`) Driving Automated Bank-Conflict Elimination
;;;      with Zero Formal Re-execution (`l1-std-cache` CAS Skip)

(import :std/test
        (only-in :clan/poo/object .def .o .@ .call .cc .mix)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-crucible/objects)

(export fused-rmsnorm-gemm-crucible-test)

(def (%rm-rf-tmp! (p : :string)) => :void
  (when (file-exists? p)
    (if (eq? (file-type p) 'directory)
      (begin
        (for-each (lambda (e) (%rm-rf-tmp! (string-append p "/" e)))
                  (directory-files p))
        (delete-directory p))
      (delete-file p)))
  (void))

(def (%str-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (fx> nn hn)
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nn) hn) #f)
          ((string=? (substring hay i (fx+ i nn)) needle) #t)
          (else (lp (fx+ i 1))))))))

(def fused-rmsnorm-gemm-crucible-test
  (test-suite "Fused RMSNorm+GEMM Crucible, Pareto Crystallizer & LLM JSON Loop"

    (test-case "1. Real FusedRmsNormGemm, FusedRmsNormSwiGluFfn & FusedRopeShortlist multi-axis sweeps"
      (let ((r-gemm   (check-tile-crucible! FusedRmsNormGemmCrucible.))
            (r-swiglu (check-tile-crucible! FusedRmsNormSwiGluFfnCrucible.))
            (r-rope   (check-tile-crucible! FusedRopeShortlistDecodeCrucible.)))
        (check (.@ r-gemm candidate-count) => 96)
        (check (length (.@ r-gemm pareto-winners)) => 8)
        (check (let lp ((xs (.@ r-gemm trial-receipts)))
                 (and (pair? xs)
                      (or (eq? (.@ (car xs) dominant-bottleneck) 'bank-conflict-layout)
                          (lp (cdr xs)))))
               => #t)
        (check (.@ r-swiglu candidate-count) => 8)
        (check (length (.@ r-swiglu pareto-winners)) => 3)
        (for-each
          (lambda (tr)
            (check (.@ tr prologue-id) => 'rmsnorm-q8)
            (check (.@ tr epilogue-id) => 'swiglu)
            (check (.@ tr invariants-ok?) => #t))
          (.@ r-swiglu trial-receipts))
        (check (.@ r-rope candidate-count) => 8)
        (check (length (.@ r-rope pareto-winners)) => 3)
        (for-each
          (lambda (tr)
            (check (.@ tr prologue-id) => 'rope-rotate)
            (check (.@ tr invariants-ok?) => #t))
          (.@ r-rope trial-receipts))))

    (test-case "2. Inverse Roofline calibration convergence on real Fused RMSNorm+GEMM workload"
      (let* ((hw-timer
               (lambda (_op desc hw B N K _rot)
                 (* 1.18 (tile-descriptor-predict-us desc hw B N K +default-tile-solver-calibration+))))
             (uncal-crucible (.cc FusedRmsNormSwiGluFfnCrucible.
                               precisions:    (list Fp32ZeroUlp.)
                               measure-us-fn: hw-timer))
             (rep-uncal      (.call uncal-crucible .run!))
             (fb-uncal       (build-crucible-llm-feedback rep-uncal))
             (fitted-cal     (calibrate-solver-from-crucible-report
                               rep-uncal +default-tile-solver-calibration+))
             (cal-crucible   (.cc uncal-crucible calibration: fitted-cal))
             (rep-cal        (.call cal-crucible .run!))
             (fb-cal         (build-crucible-llm-feedback rep-cal)))
        (check (.@ rep-uncal admitted?) => #t)
        (check (> (abs (- (.@ fb-uncal mean-residual-ratio) 1.0)) 0.15) => #t)
        (check (.@ rep-cal admitted?) => #t)
        (check (< (abs (- (.@ fb-cal mean-residual-ratio) 1.0)) 0.01) => #t)))

    (test-case "3. Pareto Winner Self-Crystallization & 100% Exact `content-key` JSON Round-Trip"
      (tile-op-cas-clear!)
      (let* ((tdir   (string-append "/tmp/kont-tile-crystallize-"
                                    (number->string (inexact->exact (round (* (##current-time-point) 1000.0))))))
             (out-ss (string-append tdir "/crystallized-rmsnorm-gemm.ss"))
             (rep    (.call FusedRmsNormGemmCrucible. .run!))
             (art    (crystallize-crucible-pareto-module
                       FusedRmsNormGemmCrucible. rep
                       module-id: 'rmsnorm-gemm-pareto)))
        (dynamic-wind
          (lambda ()
            (%rm-rf-tmp! tdir)
            (create-directory* tdir))
          (lambda ()
            (check (element? CrystallizedModuleArtifactContract art) => #t)
            (check (.@ art winner-count) => 8)
            (check (>= (.@ art unique-op-count) 1) => #t)
            (check (%str-contains? (.@ art module-source) "SPDX-License-Identifier:") => #t)
            (check (%str-contains? (.@ art module-source) "+rmsnorm-gemm-pareto-pareto-catalog+") => #t)
            (check (%str-contains? (.@ art module-source) "+rmsnorm-gemm-pareto-solver-calibration+") => #t)
            (write-crystallized-pareto-module! art out-ss)
            (check (file-exists? out-ss) => #t)
            (check (> (file-size out-ss) 256) => #t)
            (for-each
              (lambda (ent)
                (check (element? CrystallizedWinnerEntryContract ent) => #t)
                (let ((synth (synthesize-tile-op-from-json
                               (.@ ent dsl-spec-json)
                               DefaultCrucibleHardwareProfile.)))
                  (check (.@ synth admitted?) => #t)
                  (check (string=? (.@ synth content-key) (.@ ent content-key)) => #t)
                  (check (string=? (.@ synth pso-name) (.@ ent pso-name)) => #t)))
              (.@ art entries))
            (let* ((custom-op (.cc (.mix Fp32ZeroUlp. RmsNormQ8Prologue. QuantQ4_K.
                                         NarrowVerify16Pad8Schedule. LinearStoreEpilogue.
                                         PairedKVerifyMatrixOp.)
                                transforms: '((scale 0.5) (bias 0.125))
                                custom-tag: "llm_cand_opt"))
                   (fake-win  (.o batch-m: 16 dim-n: 4096 dim-k: 4096
                                  winner-pso: (.@ custom-op pso-name)
                                  winner-content-key: (.@ custom-op content-key)
                                  measured-us: 42.5 dram-roof-pct: 84.2
                                  dominant-bottleneck: 'memory-transfer-bound))
                   (c-ent     (crystallize-pareto-winner fake-win custom-op))
                   (c-synth   (synthesize-tile-op-from-json
                                (.@ c-ent dsl-spec-json)
                                DefaultCrucibleHardwareProfile.)))
              (check (.@ c-synth admitted?) => #t)
              (check (string=? (.@ c-synth content-key) (.@ custom-op content-key)) => #t)
              (check (string=? (.@ c-synth pso-name) (.@ custom-op pso-name)) => #t)
              (check (%str-contains? (.@ c-ent sexpr-source) "transforms:") => #t)
              (check (%str-contains? (.@ c-ent sexpr-source) "custom-tag:") => #t)))
          (lambda ()
            (%rm-rf-tmp! tdir)))))

    (test-case "4. Closed-Loop LLM JSON Feedback (`crucible/llm-feedback`) -> Mutation -> L1 CAS Skip & Crystallization"
      (let* ((tdir   (string-append "/tmp/kont-tile-llm-loop-"
                                    (number->string (inexact->exact (round (* (##current-time-point) 1000.0))))))
             (cas-d  (string-append tdir "/formal-cas"))
             (lean-f (string-append tdir "/FusedRmsNormSafety.lean"))
             (l1-st  ((.@ TileFormalL1CacheDomain. make-store) 32 name: 'llm-loop-formal-l1))
             (inv-st ((.@ TileInvariantL1CacheDomain. make-store) 64 name: 'llm-loop-inv-l1))
             (prover-runs 0)
             (bank-aware-timer
               (lambda (op desc hw B N K _rot)
                 (let* ((base (tile-descriptor-predict-us desc hw B N K +default-tile-solver-calibration+))
                        (lay  (.@ op sA-layout))
                        (ok?  (or (not (tile-layout? lay)) (tile-layout-bank-conflict-free? lay))))
                   (if ok? base (* 1.45 base))))))
        (dynamic-wind
          (lambda ()
            (%rm-rf-tmp! tdir)
            (create-directory* tdir)
            (call-with-output-file lean-f
              (lambda (p) (display "theorem fused_rmsnorm_safe : True := trivial\n" p))))
          (lambda ()
            (.def (LoopFormalUnit. self [FormalProofUnitBase.])
              unit-id:      'fused-rmsnorm-safety
              node-id:      'lean/FusedRmsNormSafety
              proof-files:  (list lean-f)
              tool-ver-ovr: "Lean-4.36.0-mock"
              runner-fn:    (lambda (_u) (set! prover-runs (fx+ prover-runs 1)) #t))

            (def-tile-crucible SuboptimalPad0Crucible.
              formal-funflow:
                (units  [LoopFormalUnit.])
                (policy 'cas-skip-unchanged)
                (cas-l1 l1-st)
                (cas-l2 cas-d)
              axes:
                (precision [Fp16HighThroughput.])
                (prologue  [RmsNormQ8Prologue.])
                (quant     [QuantQ4_0.])
                (schedule  [NarrowVerify16Pad0Schedule.])
                (epilogue  [LinearStoreEpilogue.])
                (skeleton  [TiledMmaSkeleton.])
              workload:
                (shapes        '((4096 . 4096)))
                (batches       '(16))
                (measure-us-fn bank-aware-timer)
              invariants:
                (cas-l1 inv-st))

            (let* ((rep1   (.call SuboptimalPad0Crucible. .run!))
                   (fb1    (build-crucible-llm-feedback rep1))
                   (j1     (crucible-llm-feedback->json fb1))
                   (parsed (parse-crucible-llm-feedback-json j1))
                   (hints1 (.@ fb1 mutation-hints)))
              (check (element? CrucibleLlmFeedbackContract fb1) => #t)
              (check prover-runs => 1)
              (check (.@ fb1 formal-cas-tier) => 'cold-executed)
              (check (.@ fb1 next-action) => 'mutate-schedule-axes)
              (check (pair? hints1) => #t)
              (check (.@ (car hints1) bottleneck) => 'bank-conflict-layout)
              (check (.@ (car hints1) recommended-axis) => 'profile)
              (check (pair? parsed) => #t)
              (check (equal? (cdr (assoc "schema" parsed)) "crucible/llm-feedback") => #t)
              (check (pair? (assoc "boundary_ledger" parsed)) => #t)
              (check (pair? (assoc "epistemic_ledger" parsed)) => #t)
              (check (equal? (cdr (assoc "next_action" parsed)) "mutate-schedule-axes") => #t)

              (let* ((suggested-prof (cadr (.@ (car hints1) suggested-values)))
                     (llm-json-cand
                       (string-append
                         "{\"schema\":\"dsl/tile-op-spec-v1\","
                         "\"base_op\":\"paired-k-verify\","
                         "\"prologue\":\"rmsnorm-q8\","
                         "\"quant\":\"q4_0\","
                         "\"epilogue\":\"linear-store\","
                         "\"profile\":\"" suggested-prof "\"}"))
                     (iter2-crucible
                       (.cc SuboptimalPad0Crucible.
                         json-specs: (list llm-json-cand)))
                     (rep2 (.call iter2-crucible .run!))
                     (fb2  (build-crucible-llm-feedback rep2))
                     (win1 (car (.@ rep1 pareto-winners)))
                     (win2 (car (.@ rep2 pareto-winners))))
                (check prover-runs => 1)
                (check (.@ fb2 formal-cas-tier) => 'l1-std-cache)
                (check (.@ rep2 invariant-l1-hits) => 1)
                (check (< (.@ win2 measured-us) (* 0.80 (.@ win1 measured-us))) => #t)
                (check (not (eq? (.@ win2 dominant-bottleneck) 'bank-conflict-layout)) => #t)
                (let ((art2 (crystallize-crucible-pareto-module iter2-crucible rep2)))
                  (check (element? CrystallizedModuleArtifactContract art2) => #t)
                  (check (%str-contains? (.@ art2 module-source) "NarrowVerify16Pad4Schedule.") => #t)))))
          (lambda ()
            (%rm-rf-tmp! tdir)))))))
