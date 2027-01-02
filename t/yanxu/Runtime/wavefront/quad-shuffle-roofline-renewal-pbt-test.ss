;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Aligned `uint32` Quad-Shuffle `Q4_0` Hot-MoE,
;;; Single-Barrier FP32 Hot-MoE Upgrade, Hyper-Calm Shannon Union/Shortlist,
;;; Scale-Invariant Renewal-Reward Super-Wave, & DeterministicEngineering-Backed
;;; C-ABI Proof Kernel Oracle (`t/yanxu/Runtime/wavefront/quad-shuffle-roofline-renewal-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/quad-shuffle-roofline-renewal-policy
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/register-direct-roofline-shannon-policy
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-batch-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-kmsl-cache
        (only-in :tao3k/kontinuum/compiler/abi/c-ast render-msl-ast))

(export quad-shuffle-roofline-renewal-pbt-test)

(def quad-shuffle-roofline-renewal-pbt-test
  (test-suite "Quad-Shuffle Roofline & Scale-Invariant Renewal Velocity PBT"
    (test-case "POO prototype and 2.67x aligned uint32 load reduction laws"
      (check (.@ QuadShuffleRooflineRenewalPolicy. quad-shuffle-u32-loads-per-row) => 9)
      (check (.@ QuadShuffleRooflineRenewalPolicy. legacy-u16-loads-per-row) => 24)
      (check (q40-quad-shuffle-loads-per-row #t) => 9)
      (check (q40-quad-shuffle-loads-per-row #f) => 24)
      (check (q40-quad-shuffle-admissible? 2 2816 0 #t) => #t)
      (check (q40-quad-shuffle-admissible? 2 704 0 #t) => #t)
      (check (q40-quad-shuffle-admissible? 2 2816 2 #t) => #f)
      (check (q40-quad-shuffle-admissible? 12 2816 0 #t) => #f)
      (check (q40-quad-shuffle-admissible? 2 2816 0 #f) => #f)
      (check (hot-moe-fp32-single-barrier-admissible? 2 8 2816 704) => #t)
      (check (hot-moe-fp32-single-barrier-admissible? 2 16 2816 704) => #t)
      (check (hot-moe-fp32-single-barrier-admissible? 2 4 2816 704) => #f)
      (check (hot-moe-fp32-single-barrier-admissible? 12 8 2816 704) => #f))

    (test-case "Hyper-calm Shannon union cap (125%/150%) and OOV-fail-closed FR-Spec 8192"
      (check (shannon-hyper-calm-union-cap-pct 8 0 #t #t 250 860 100) => 125)
      (check (shannon-hyper-calm-union-cap-pct 16 0 #t #t 250 860 100) => 150)
      (check (shannon-hyper-calm-union-cap-pct 8 2 #t #t 250 860 200) => 0)
      (check (shannon-hyper-calm-union-cap-pct 8 0 #f #t 250 860 100)
             => (shannon-ultra-low-entropy-union-cap-pct 8 0 #f #t 250 860 100))
      (check (shannon-hyper-calm-union-cap-pct 8 1 #t #t 250 860 250)
             => (shannon-ultra-low-entropy-union-cap-pct 8 1 #t #t 250 860 250))
      (check (shannon-hyper-calm-frspec-k 0 250 860 0 65536) => 8192)
      (check (shannon-hyper-calm-frspec-k 0 250 860 1 65536) => 65536)
      (check (shannon-hyper-calm-frspec-k 2 250 860 0 65536) => 65536)
      (check (shannon-hyper-calm-frspec-k 1 250 860 0 65536) => 65536)
      (check (shannon-hyper-calm-frspec-k 0 600 860 0 65536) => 16384))

    (test-case "Exact geometric expectation, scale-invariant renewal gate & 200+ tok/s ladder"
      (check (shannon-geometric-expected-accepted-milli 1 900) => 1000)
      (check (shannon-geometric-expected-accepted-milli 8 800) => 4157)
      (check (shannon-geometric-expected-accepted-milli 8 850) => 4841)
      (check (shannon-geometric-expected-accepted-milli 16 850) => 6140)
      (check (shannon-geometric-expected-accepted-milli 16 900) => 8128)
      ;; Scale invariance across arbitrary latency scale factors (c = 1, 2, 3, 5)
      (for-each
        (lambda (sc)
          (check (shannon-renewal-superwave-block #t 8 16 850 (* sc 1700) (* sc 2040) (* sc 320) (* sc 380)) => 16)
          (check (shannon-renewal-superwave-block #t 16 16 850 (* sc 1700) (* sc 2600) (* sc 320) (* sc 380)) => 8)
          (check (shannon-renewal-superwave-block #f 16 16 900 (* sc 1500) (* sc 1700) (* sc 300) (* sc 350)) => 4))
        '(1 2 3 5))
      ;; 4-Level Roofline -> Shannon 200+ tok/s ladder
      (check (< (shannon-renewal-velocity-toks-x10 1 900 103) 1000) => #t)
      (check (>= (shannon-renewal-velocity-toks-x10 8 800 335) 1200) => #t)
      (check (>= (shannon-renewal-velocity-toks-x10 8 850 300) 1600) => #t)
      (check (>= (shannon-renewal-velocity-toks-x10 16 900 385) 2100) => #t))

    (test-case "MSL batch payload renders aligned uint32 quad-shuffle Hot-MoE cleanly"
      (let* ((msl  (render-msl-ast (cons 'msl-unit (emit-graph-batch-core-ast))))
             (syms '("mg_moe_gu_ind_hot_kmajor_pf_w8_v16_f16_q4_0"
                     "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f16_q4_0"
                     "mg_moe_gu_ind_hot_kmajor_pf_w8_v16_f32_q4_0"
                     "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f32_q4_0"))
             (miss (kmsl-payload-missing-symbols msl syms)))
        (check miss => '())
        (check (and (string-contains msl "simd_shuffle_xor") #t) => #t)
        (check (and (string-contains msl "simd_shuffle_down") #t) => #t)))

    (test-case "In-process DeterministicEngineering-backed Lean Oracle verifies all 8 laws"
      (dock-formal-proof-kernel-capability!)
      (check (formal-proof-kernel-business-quint-non-smt-locked?) => #t)
      (when (lean-oracle-available?)
        (let ((buf (make-oracle-arg-buf 10)))
          (check (eval-lean-oracle-law! buf "kont_eq_qsr_quad_loads_per_row" 1) => 9)
          (check (eval-lean-oracle-law! buf "kont_eq_qsr_quad_admissible" 2 2816 0 1) => 1)
          (check (eval-lean-oracle-law! buf "kont_eq_qsr_quad_admissible" 2 2816 2 1) => 0)
          (check (eval-lean-oracle-law! buf "kont_eq_qsr_hyper_calm_ucap" 8 0 1 1 250 860 100) => 125)
          (check (eval-lean-oracle-law! buf "kont_eq_qsr_hyper_calm_frspec_k" 0 250 860 0 65536) => 8192)
          (check (eval-lean-oracle-law! buf "kont_eq_qsr_hyper_calm_frspec_k" 0 250 860 1 65536) => 65536)
          (check (eval-lean-oracle-law! buf "kont_eq_qsr_renewal_superwave_blk" 1 8 16 850 3400 4080 640 760) => 16)
          (check (eval-lean-oracle-law! buf "kont_eq_qsr_renewal_velocity_toks_x10" 16 900 385) => 2111))))))
