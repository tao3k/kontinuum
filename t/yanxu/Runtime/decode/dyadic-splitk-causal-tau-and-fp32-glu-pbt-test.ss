;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Verification for:
;;;   1. Exact Dyadic Split-K Partition Lattice (`dyadic-splitk-floor`,
;;;      `mimo-flash-select-splits`, `silence-warm-shortlist-prewarm-positions`)
;;;   2. Pre-Execution Causal Certificate Tau Attribution
;;;      (`resolve-tau-observation-cert-rank`)
;;;   3. Zero-Drift FP32 Dual-Weight GLU Tile Dominance
;;;      (`tile-solver-mma-epilogue-factor`, `mg_glu_pk_v8_f32_q4_k`)
;;;
;;; Grounded in:
;;;   - Lean 4: `dev/proofs/lean/ShannonEntropyBpat/DyadicSplitKCausalTauAndFp32GluLaw.lean`
;;;   - Quint:  `dev/proofs/quint/dyadic_splitk_causal_tau_and_fp32_glu_spec.qnt`

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 dyadic-splitk-floor
                 resolve-tau-observation-cert-rank)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-flash-rewriter
                 mimo-flash-select-splits)
        (only-in :tao3k/kontinuum/runtime/residency/features/silence-warm/lifecycle
                 silence-warm-shortlist-prewarm-positions)
        (only-in :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-cost-model
                 tile-solver-mma-epilogue-factor)
        (only-in :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
                 solve-tile-dispatch-plan
                 tile-dispatch-plan-pso-name)
        (only-in :tao3k/kontinuum/profiles/platforms/objects
                 active-machine-profile))

(export dyadic-splitk-causal-tau-and-fp32-glu-pbt-test)

(def (%dyadic-split? p)
  (and (memv p '(1 2 4 8 16)) #t))

(def dyadic-splitk-causal-tau-and-fp32-glu-pbt-test
  (test-suite "Dyadic Split-K Lattice, Pre-Execution Causal Tau, and Zero-Drift FP32 GLU"

    (test-case "Section 1: dyadic-splitk-floor and mimo-flash-select-splits close strictly inside {1,2,4,8,16}"
      ;; Direct floor invariants across 0..64
      (do ((p 0 (fx+ p 1))) ((fx> p 64))
        (let ((d (dyadic-splitk-floor p)))
          (check (%dyadic-split? d) => #t)
          (check (fx>= d 1) => #t)
          (check (fx<= d 16) => #t)
          (when (fx>= p 1)
            (check (fx<= d p) => #t))
          (when (fx> p 0)
            (check (fx<= (dyadic-splitk-floor (fx- p 1)) d) => #t))))
      ;; All 10 formerly leaking non-dyadic integers snap strictly down to {4, 8}
      (check (dyadic-splitk-floor 5)  => 4)
      (check (dyadic-splitk-floor 6)  => 4)
      (check (dyadic-splitk-floor 7)  => 4)
      (check (dyadic-splitk-floor 9)  => 8)
      (check (dyadic-splitk-floor 15) => 8)
      ;; Exhaustive sweep across seqLen 1..4096 (step 13) x B in {1,2,4,8,16} x maxSplits in {4,8,16}
      (for-each
        (lambda (ms)
          (for-each
            (lambda (B)
              (do ((s 1 (fx+ s 13))) ((fx> s 4096))
                (let ((p (mimo-flash-select-splits s 2 8 B 8 ms)))
                  (check (%dyadic-split? p) => #t)
                  (check (fx<= p ms) => #t)
                  (when (fx<= s 512)
                    (check p => 1))
                  (when (fx> p 1)
                    (check (fx<= p (fxquotient s 128)) => #t)))))
            '(1 2 4 8 16)))
        '(4 8 16))
      ;; Prewarm shortlist horizon positions cover all 5 dyadic Split-K regimes {1,2,4,8,16}
      (check (silence-warm-shortlist-prewarm-positions) => '(0 256 520 1088 2048))
      (check (mimo-flash-select-splits 1 2 8 1 8 16)    => 1)
      (check (mimo-flash-select-splits 521 2 8 1 8 16)  => 4)
      (check (mimo-flash-select-splits 1089 2 8 1 8 16) => 8)
      (check (mimo-flash-select-splits 2049 2 8 1 8 16) => 16)
      (check (mimo-flash-select-splits 8 2 8 8 8 16)    => 1)
      (check (mimo-flash-select-splits 528 2 8 8 8 16)  => 2)
      (check (mimo-flash-select-splits 1096 2 8 8 8 16) => 4)
      (check (mimo-flash-select-splits 2056 2 8 8 8 16) => 8))

    (test-case "Section 2: Pre-execution causal certificate attribution is invariant to post-sync morph"
      (for-each
        (lambda (exec-rk)
          (for-each
            (lambda (post-sync-rk)
              (check (resolve-tau-observation-cert-rank exec-rk post-sync-rk) => exec-rk))
            '(0 1 2)))
        '(0 1 2))
      ;; Legacy fallback when exec-rank-opt < 0
      (for-each
        (lambda (live-rk)
          (check (resolve-tau-observation-cert-rank -1 live-rk) => live-rk))
        '(0 1 2)))

    (test-case "Section 3: Zero-drift FP32 dual-weight GLU dominates FP16 on decode B <= 8"
      (check (tile-solver-mma-epilogue-factor 'gated-linear-unit #t 2 #f 1.03) => 0.94)
      (check (tile-solver-mma-epilogue-factor 'gated-linear-unit #t 2 #t 1.03) => 1.05)
      (check (tile-solver-mma-epilogue-factor 'linear            #t 1 #f 1.03) => 1.03)
      (check (tile-solver-mma-epilogue-factor 'linear            #t 1 #t 1.03) => 1.0)
      (check (tile-solver-mma-epilogue-factor 'gated-linear-unit #f 2 #t 1.03) => 1.0)
      (let* ((hw     (.@ (active-machine-profile) hardware))
             (p4-glu (solve-tile-dispatch-plan hw 'gated-linear-unit 'q4_k 4 2112 2816 #t #f))
             (p8-glu (solve-tile-dispatch-plan hw 'gated-linear-unit 'q4_k 8 2048 2560 #t #f))
             (p8-lin (solve-tile-dispatch-plan hw 'linear            'q4_k 8 2560 2560 #t #f)))
        (check (and p4-glu (tile-dispatch-plan-pso-name p4-glu)) => "mg_glu_pk_v8_f32_q4_k")
        (check (and p8-glu (tile-dispatch-plan-pso-name p8-glu)) => "mg_glu_pk_v8_f32_q4_k")
        (check (and p8-lin (tile-dispatch-plan-pso-name p8-lin)) => "mg_qmm_pk_v8_f32_q4_k_bk128_bn32")))))
