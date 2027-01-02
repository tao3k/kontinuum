;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests for Hardware Roofline Saturation, Certificate-Gated
;;; Dual-Rate FP16 AMX, & Shannon Adaptive Shortlist / Union-Cap Breakthrough
;;; (`t/yanxu/Runtime/wavefront/hardware-roofline-shannon-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/hardware-roofline-shannon-policy
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/superwave-roofline-policy
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q4gpu-wks-and-dualrate-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-batch-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-kmsl-cache
        (only-in :tao3k/kontinuum/compiler/abi/c-ast render-msl-ast))

(export hardware-roofline-shannon-pbt-test)

(def hardware-roofline-shannon-pbt-test
  (test-suite "Hardware Roofline & Shannon Breakthrough Policy PBT"
    (test-case "POO prototype and Q4_0_GPU MoE min-batch preserve B=1..2 zshift"
      (check (.@ HardwareRooflineShannonPolicy. q4gpu-moe-min-batch) => 3)
      (check (q4gpu-arena-effective-min-batch #f #t) => 3)
      (check (q4gpu-arena-effective-min-batch #t #t) => 3)
      (check (q4gpu-arena-effective-min-batch #t #f) => 2)
      (check (q4gpu-arena-effective-min-batch #f #f) => 1))

    (test-case "WKS zero-barrier SRAM bounds stay strictly <= 12 KiB"
      (check (wks-multi3-sram-bytes 8) => 5888)
      (check (wks-glu-sram-bytes 8) => 11776)
      (check (wks-kernel-admissible? #f 8 12288) => #t)
      (check (wks-kernel-admissible? #t 8 12288) => #t)
      (check (wks-kernel-admissible? #t 16 12288) => #f)
      (check (wks-kernel-admissible? #t 8 8192) => #f))

    (test-case "FP16-accum AMX strictly fail-closed on ZeroUlpExact, ArgmaxInvariant, B<=4, and LM-Head"
      (for-each
        (lambda (rk)
          (for-each
            (lambda (b)
              (for-each
                (lambda (lm?)
                  (let ((ok? (fp16-amx-speculative-admissible? rk b lm?)))
                    (check ok? => (and (fx= rk 0) (fx>= b 5) (not lm?)))))
                '(#f #t)))
            '(0 1 2 3 4 5 8 9 16 32)))
        '(0 1 2 3)))

    (test-case "Shannon entropy estimator is bounded [0, 4000] and monotone in p1"
      (let ((prev 4001))
        (for-each
          (lambda (p1)
            (let ((h (shannon-entropy-mbits-from-probs p1 0)))
              (check (and (fx>= h 0) (fx<= h 4000)) => #t)
              (check (fx<= h prev) => #t)
              (set! prev h)))
          '(100 450 580 700 800 880 950 1000)))
      ;; Bimodal boost when p1 <= 750 and p2 >= 180
      (check (fx> (shannon-entropy-mbits-from-probs 700 250)
                  (shannon-entropy-mbits-from-probs 700 50)) => #t))

    (test-case "Shannon adaptive FR-Spec fails closed on ZeroUlpExact and OOV"
      (check (shannon-adaptive-frspec-k 0 600 720 0 65536) => 16384)
      (check (shannon-adaptive-frspec-k 0 1800 500 0 65536) => 32768)
      (check (shannon-adaptive-frspec-k 0 2500 720 0 65536) => 65536)
      (check (shannon-adaptive-frspec-k 0 600 720 1 65536) => 65536)
      (check (shannon-adaptive-frspec-k 2 600 950 0 65536) => 65536)
      (check (shannon-adaptive-frspec-k 1 600 950 0 65536) => 65536))

    (test-case "Shannon union-cap tightens low-entropy BoundedKl while preserving ZeroUlpExact=0"
      (check (shannon-roofline-union-cap-pct 8 2 #t 400 325) => 0)
      (check (shannon-roofline-union-cap-pct 16 2 #t 400 400) => 0)
      (check (shannon-roofline-union-cap-pct 1 0 #t 400 325) => 0)
      (let ((u8-lo  (shannon-roofline-union-cap-pct 8 0 #t 600 100))
            (u8-sw  (superwave-saturating-union-cap-pct 8 0 #t 600 100))
            (u16-lo (shannon-roofline-union-cap-pct 16 0 #t 600 100))
            (u16-sw (superwave-saturating-union-cap-pct 16 0 #t 600 100)))
        (check u8-lo => 200)
        (check u16-lo => 275)
        (check (fx<= u8-lo u8-sw) => #t)
        (check (fx<= u16-lo u16-sw) => #t)))

    (test-case "Super-wave blk=8<->16 renewal-reward promotion & self-healing demotion fail closed on Over-RAM"
      (check (shannon-superwave-promote-block-size #f 8 16 900 1200 1600) => 4)
      (check (shannon-superwave-promote-block-size #t 8 16 850 1500 1750) => 16)
      (check (shannon-superwave-promote-block-size #t 8 16 850 1700 2490) => 8)
      (check (shannon-superwave-promote-block-size #t 16 16 850 1700 2490) => 8)
      (check (shannon-superwave-promote-block-size #t 8 16 700 1500 1750) => 8))

    (test-case "All 11 WKS & Dual-Rate FP16 AMX S-Tile-Lang kernels seal into batch MSL"
      (let* ((msl  (render-msl-ast (cons 'msl-unit (emit-graph-batch-core-ast))))
             (syms '("mg_qmm_q4gpu_wks_multi3_m8"
                     "mg_qmm_q4gpu_wks_multi3_m8_f16"
                     "mg_glu_q4gpu_wks_m8"
                     "mg_glu_q4gpu_wks_m8_f16"
                     "mg_qmm_q4gpu_wks_sk_m8_f16"
                     "mg_qmm_q4gpu_multi3_m16_f16"
                     "mg_qmm_q4gpu_m16_f16"
                     "mg_qmm_q4gpu_sk_m16_f16"
                     "mg_glu_q4gpu_m16_f16"
                     "mg_moe_gu_ind_hot_kmajor_pf_w8_v16_f16_q4_0"
                     "mg_moe_down_ind_hot_kmajor_pf_w4_v16_f16_q4_0"))
             (miss (kmsl-payload-missing-symbols msl syms)))
        (check miss => '())
        (check (length +q4gpu-wks-and-dualrate-op-catalog+) => 9)))))
