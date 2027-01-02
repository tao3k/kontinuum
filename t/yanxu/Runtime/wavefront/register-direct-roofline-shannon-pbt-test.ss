;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Zero-`sB` Register-Direct Roofline Saturation,
;;; Zero-SRAM `Q4_0` Hot-MoE Hoisting, Shannon Ultra-Low-Entropy Velocity
;;; Multiplication, & In-Process `LeanPoo` Quint/Business/Oracle FFI Laws
;;; (`t/yanxu/Runtime/wavefront/register-direct-roofline-shannon-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/register-direct-roofline-shannon-policy
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/hardware-roofline-shannon-policy
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q4gpu-register-direct-roofline-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-batch-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-kmsl-cache
        (only-in :tao3k/kontinuum/compiler/abi/c-ast render-msl-ast))

(export register-direct-roofline-shannon-pbt-test)

(def register-direct-roofline-shannon-pbt-test
  (test-suite "Register-Direct Roofline & Shannon Ultra-Low-Entropy Velocity PBT"
    (test-case "POO prototype and zero-sB SRAM/GPR bounds match 19-core M2 Pro envelope"
      (check (.@ RegisterDirectRooflineShannonPolicy. reg-direct-linear-sram-bytes) => 4096)
      (check (.@ RegisterDirectRooflineShannonPolicy. reg-direct-glu-sram-bytes) => 8192)
      (check (.@ RegisterDirectRooflineShannonPolicy. hot-moe-reg-q40-sram-bytes) => 0)
      (check (reg-direct-dense-sram-bytes #f 8) => 4096)
      (check (reg-direct-dense-sram-bytes #t 8) => 8192)
      (check (reg-direct-dense-sram-bytes #f 0) => 0)
      ;; B=8 FP32 = 54 <= 64, B=8 FP16 = 38 <= 64, B=16 FP16 = 54 <= 64, B=16 FP32 = 86 > 64 (spill!)
      (check (reg-direct-dense-live-gpr-words #f 8) => 54)
      (check (reg-direct-dense-live-gpr-words #t 8) => 38)
      (check (reg-direct-dense-live-gpr-words #t 16) => 54)
      (check (reg-direct-dense-live-gpr-words #f 16) => 86))

    (test-case "Register-direct dense admission enforces certificate, GPR spill cliff, and LM-Head fail-closed"
      ;; B=8 FP32 ZeroUlpExact admitted; B=8 FP16 ZeroUlpExact REFUSED; B=16 FP32 REFUSED (86 > 64);
      ;; B=16 FP16 BoundedKl admitted; LM-Head ALWAYS REFUSED; B <= 2 ALWAYS REFUSED.
      (check (reg-direct-dense-admissible? 2 8 #f #f #f 12288 64) => #t)
      (check (reg-direct-dense-admissible? 2 8 #t #f #f 12288 64) => #f)
      (check (reg-direct-dense-admissible? 1 8 #t #f #f 12288 64) => #f)
      (check (reg-direct-dense-admissible? 0 8 #t #t #f 12288 64) => #t)
      (check (reg-direct-dense-admissible? 0 16 #f #f #f 12288 64) => #f)
      (check (reg-direct-dense-admissible? 0 16 #t #t #f 12288 64) => #t)
      (check (reg-direct-dense-admissible? 0 8 #f #f #t 12288 64) => #f)
      (check (reg-direct-dense-admissible? 0 2 #f #f #f 12288 64) => #f)
      (check (reg-direct-dense-admissible? 0 17 #t #f #f 12288 64) => #f)
      (check (dflash-reg-direct-admissible? #t 8 2816 #t 0) => #t)
      (check (dflash-reg-direct-admissible? #t 8 2816 #t 2) => #f)
      (check (dflash-reg-direct-admissible? #f 8 2816 #f 2) => #f))

    (test-case "Zero-SRAM Q4_0 Hot-MoE admission enforces dtype=2, B in [2..16], and 32-element alignment"
      (check (hot-moe-reg-q40-admissible? 2 2 2816 704) => #t)
      (check (hot-moe-reg-q40-admissible? 2 8 2816 704) => #t)
      (check (hot-moe-reg-q40-admissible? 2 16 2816 704) => #t)
      (check (hot-moe-reg-q40-admissible? 12 8 2816 704) => #f)
      (check (hot-moe-reg-q40-admissible? 2 1 2816 704) => #f)
      (check (hot-moe-reg-q40-admissible? 2 17 2816 704) => #f)
      (check (hot-moe-reg-q40-admissible? 2 8 2815 704) => #f))

    (test-case "Shannon ultra-low-entropy union cap tightens 200->150 (B=8) & 275->200 (B=16) and fails closed"
      ;; Fail-closed on ZeroUlpExact, B=1, Over-RAM, high entropy, low empP
      (check (shannon-ultra-low-entropy-union-cap-pct 8 2 #t #t 250 850 325) => 0)
      (check (shannon-ultra-low-entropy-union-cap-pct 16 2 #t #t 250 850 400) => 0)
      (check (shannon-ultra-low-entropy-union-cap-pct 1 0 #t #t 250 850 325) => 0)
      ;; Over-RAM (`res-zm? = #f`) stays at baseline `shannon-roofline-union-cap-pct`
      (check (shannon-ultra-low-entropy-union-cap-pct 8 0 #f #t 250 850 100)
             => (shannon-roofline-union-cap-pct 8 0 #t 250 100))
      ;; Resident zero-miss ultra-low-entropy (`H <= 600` & `empP >= 700`) unlocks 150% (B=8) / 200% (B=16)
      (check (shannon-ultra-low-entropy-union-cap-pct 8 0 #t #t 250 830 100) => 150)
      (check (shannon-ultra-low-entropy-union-cap-pct 16 0 #t #t 250 830 100) => 200)
      ;; Low acceptance (`empP = 650 < 700`) falls back to baseline 200% / 275%
      (check (shannon-ultra-low-entropy-union-cap-pct 8 0 #t #t 250 650 100) => 200)
      (check (shannon-ultra-low-entropy-union-cap-pct 16 0 #t #t 250 650 100) => 275))

    (test-case "Calibrated super-wave promotion promotes blk=16 iff res-zm && ep>=780 && tau16<=1.25*tau8"
      (check (shannon-calibrated-superwave-block #f 8 16 900 1600 1850) => 4)
      (check (shannon-calibrated-superwave-block #t 8 16 830 1600 1900) => 16)
      (check (shannon-calibrated-superwave-block #t 16 16 830 1600 2200) => 8)
      (check (shannon-calibrated-superwave-block #t 8 16 700 1600 1850) => 8)
      (check (roofline-to-shannon-effective-toks-x10 3800 370) => 1027)
      (check (roofline-to-shannon-effective-toks-x10 5600 275) => 2036))

    (test-case "All 11 Register-Direct & Zero-SRAM Hot-MoE kernels seal cleanly into batch MSL"
      (let* ((msl  (render-msl-ast (cons 'msl-unit (emit-graph-batch-core-ast))))
             (syms '("mg_qmm_q4reg_multi3_m8"
                     "mg_qmm_q4reg_multi3_m8_f16"
                     "mg_qmm_q4reg_multi3_m16_f16"
                     "mg_qmm_q4reg_lin_m8"
                     "mg_qmm_q4reg_lin_m8_f16"
                     "mg_qmm_q4reg_lin_m16_f16"
                     "mg_glu_q4reg_m8"
                     "mg_glu_q4reg_m8_f16"
                     "mg_glu_q4reg_m16_f16"
                     "mg_moe_gu_ind_hot_reg_q4_0"
                     "mg_moe_down_ind_hot_reg_q4_0"))
             (miss (kmsl-payload-missing-symbols msl syms)))
        (check miss => '())
        (check (length +q4gpu-register-direct-roofline-op-catalog+) => 9)))

    (test-case "In-process LeanPoo Oracle & Business/Quint FFI corroborate 200+ tok/s breakthrough laws"
      (dock-formal-proof-kernel-capability!)
      (check (formal-proof-kernel-business-quint-non-smt-locked?) => #t)
      (when (lean-oracle-available?)
        (let ((buf (make-oracle-arg-buf 8)))
          (check (eval-lean-oracle-law! buf "kont_eq_rdr_dense_admissible" 0 16 1 1 0 12288 64) => 1)
          (check (eval-lean-oracle-law! buf "kont_eq_rdr_dense_admissible" 0 16 0 0 0 12288 64) => 0)
          (check (eval-lean-oracle-law! buf "kont_eq_rdr_ultra_low_entropy_ucap" 8 0 1 1 250 830 100) => 150)
          (check (eval-lean-oracle-law! buf "kont_eq_rdr_ultra_low_entropy_ucap" 16 0 1 1 250 830 100) => 200)
          (check (eval-lean-oracle-law! buf "kont_eq_rdr_ultra_low_entropy_ucap" 8 2 1 1 250 830 100) => 0)
          (check (eval-lean-oracle-law! buf "kont_eq_rdr_calibrated_superwave_blk" 1 8 16 830 1600 1900) => 16)
          (check (eval-lean-oracle-law! buf "kont_eq_rdr_effective_toks_x10" 5600 275) => 2036))))))
