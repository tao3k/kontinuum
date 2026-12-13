;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source-of-Truth Algebraic Tile Descriptor Catalog
;;; (`kernel/tile-schedule/tile-descriptor-catalog.ss`).
;;;
;;; Declaratively constructs the baseline fallback tile descriptors, unified
;;; POO operator prototype descriptor catalog, and pre-swizzled `Q4_0_GPU`
;;; native descriptor catalog consumed by `tile-dispatch-solver.ss`.

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
                 +cbn-verify-op-catalog+)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-native-quant-tiles
                 +q4-gpu-native-op-catalog+)
        :tao3k/kontinuum/kernel/tile-lang/objects)

(export
  +baseline-fallback-tile-descriptors+
  +unified-tile-descriptors+
  +q4-gpu-native-compute-ops+
  +q4-gpu-native-tile-descriptors+)

(def (%build-compact-mma-family op-kind pso-prefix dtypes tile-n staged-w)
  (apply append
    (map (lambda (dt)
           (let ((qstr (symbol->string dt)))
             (map (lambda (spec)
                    (let ((bm    (car spec))
                          (prec  (cadr spec))
                          (reuse (caddr spec)))
                      (make-algebraic-tile-descriptor
                        'compact-sram-mma-tiles
                        (if (eq? prec 'fp32-zero-ulp)
                          'zero-branch-compact-sram-mma-fp32
                          'zero-branch-compact-sram-mma-fp16)
                        'compact-sram-mma op-kind dt
                        (string-append pso-prefix (number->string bm) "_" qstr)
                        bm tile-n 32 128
                        stripe-n: tile-n
                        bank-pad: 4
                        staged-weights: staged-w
                        warps-per-tg: 4
                        accumulator-precision: prec
                        operand-a-reuse: reuse
                        batch-coverage-mode: 'multi-pass-tiled
                        min-batch: (cond
                                     ((fx= bm 64) 33)
                                     ((fx= bm 32) 17)
                                     ((fx= bm 16) 9)
                                     ((and (eq? op-kind 'lm-head) (eq? dt 'q6_k) (fx<= bm 8)) 9)
                                     ((fx= bm 8) 5)
                                     (else 1))
                        max-batch: 4096
                        requires-half-staging?: #t
                        uses-matrix-engine?: #t)))
                  `((8  fp32-zero-ulp        ,(if (fx= staged-w 2) 1 2))
                    (16 fp32-zero-ulp        ,(if (fx= staged-w 2) 1 2))
                    (32 fp32-zero-ulp        ,(if (fx= staged-w 2) 2 4))
                    (64 fp16-high-throughput ,(if (fx= staged-w 2) 2 4))))))
         dtypes)))

(def (%assign-batch-ranges specs)
  (let lp ((xs specs) (prev 0) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((it (car xs))
             (bm (if (pair? it) (car it) it))
             (bn (if (pair? it) (cdr it) #f))
             (lo (fx+ prev 1)))
        (lp (cdr xs) bm (cons (list lo bm bn) acc))))))

(def (%build-register-gemv-family op-kind pso-prefix dtypes bm-bn-specs (tg-threads 128) (warps 4))
  (let ((ranges (%assign-batch-ranges bm-bn-specs)))
    (apply append
      (map (lambda (dt)
             (let ((qstr (symbol->string dt)))
               (map (lambda (r)
                      (let ((lo (car r)) (bm (cadr r)) (bn (caddr r)))
                        (make-algebraic-tile-descriptor
                          'register-specialized-gemv
                          'zero-spill-register-specialized-gemv
                          'register-specialized-gemv op-kind dt
                          (string-append pso-prefix qstr "_m" (number->string bm))
                          bm bn 32 tg-threads
                          bank-pad: 0 staged-weights: (if (eq? op-kind 'gated-linear-unit) 2 1) warps-per-tg: warps
                          accumulator-precision: 'fp32-zero-ulp
                          operand-a-reuse: (if (fx= bm 1) 1 2)
                          batch-coverage-mode: 'exact-single-pass
                          min-batch: lo max-batch: bm
                          requires-half-staging?: #f
                          uses-matrix-engine?: #f)))
                    ranges)))
           dtypes))))

(def (%build-sxhalf-simd-family op-kind pso-prefix dtypes tile-n max-b (min-b 5))
  (map (lambda (dt)
         (let ((qstr (if (eq? dt 'ptq1_0) "ptq1" (symbol->string dt))))
           (make-algebraic-tile-descriptor
             'bank-free-half-staging-simd
             'bank-free-sxhalf-256t-simd
             'bank-free-half-staging-simd op-kind dt
             (string-append pso-prefix qstr "_m8")
             8 tile-n 256 256
             bank-pad: 8 staged-weights: (if (eq? op-kind 'gated-linear-unit) 2 1) warps-per-tg: 8
             accumulator-precision: 'fp32-zero-ulp
             operand-a-reuse: 2
             batch-coverage-mode: 'multi-pass-tiled
             min-batch: min-b max-batch: max-b
             requires-half-staging?: #t
             uses-matrix-engine?: #f)))
       dtypes))

(def (%build-ternary-lut-family op-kind pso-prefix tile-n)
  (map (lambda (r)
         (let ((lo (car r)) (bm (cadr r)))
           (make-algebraic-tile-descriptor
             'ternary-lut-simd
             'threadgroup-lut-ternary-simd
             'ternary-lut-simd op-kind 'ptq1_0
             (string-append pso-prefix (number->string bm))
             bm tile-n 128 128
             bank-pad: 0 staged-weights: (if (eq? op-kind 'gated-linear-unit) 2 1) warps-per-tg: 4
             accumulator-precision: 'fp32-zero-ulp
             operand-a-reuse: (if (fx= bm 1) 1 2)
             batch-coverage-mode: 'exact-single-pass
             min-batch: lo max-batch: bm
             requires-half-staging?: #f
             uses-matrix-engine?: #f)))
       (%assign-batch-ranges '(1 2 4))))

(def +baseline-fallback-tile-descriptors+
  (append
    ;; LINEAR projections: Compact-SRAM + Register GEMV + sX-half + Ternary LUT
    (%build-compact-mma-family  'linear "mg_qmm_camx_m" '(q4_0 q8_0 q5_k) 64 1)
    (%build-register-gemv-family 'linear "mg_qmm_narrow_" '(q8_0)          '((1 . 2) (2 . 2) (4 . 2)) 64 2)
    (%build-register-gemv-family 'linear "mg_qmm_spec_" '(q4_0 q8_0 q5_k) '((1 . 16) (2 . 16) (4 . 16) (8 . 8)))
    (%build-register-gemv-family 'linear "mg_qmm_spec_" '(q4_k)           '((2 . 16) (4 . 16) (8 . 8)))
    (%build-register-gemv-family 'linear "mg_qmm_spec_" '(bf16)           '((1 . 8)  (2 . 8)  (4 . 8)  (8 . 4)))
    ;; Pure FP32 zshift/spec covers `B=1..4` and hardware coalesced AMX covers `B=5..16` for `q4_0`!
    (%build-sxhalf-simd-family  'linear "mg_qmm_sx_"   '(q8_0)           16 16 9)
    (%build-sxhalf-simd-family  'linear "mg_qmm_sx_"   '(q6_k)           16 8  5)
    (%build-sxhalf-simd-family  'linear "mg_qmm_sx_"   '(q5_k q4_k bf16) 16 8  9)
    (%build-sxhalf-simd-family  'linear "mg_qmm_sx_"   '(ptq1_0)         16 64 5)
    (%build-ternary-lut-family  'linear "mg_qmm_tglut_ptq1_m" 16)

    ;; Fused GATED_LINEAR_UNIT (SwiGLU / GeGLU)
    (%build-compact-mma-family  'gated-linear-unit "mg_glu_camx_m" '(q4_0 q8_0) 32 2)
    (%build-register-gemv-family 'gated-linear-unit "mg_glu_narrow_" '(q8_0)     '((1 . 2) (2 . 2) (4 . 2)) 64 2)
    (%build-register-gemv-family 'gated-linear-unit "mg_glu_spec_" '(q4_0 q8_0) '((1 . 8) (2 . 8) (4 . 8) (8 . 4)))
    (%build-sxhalf-simd-family  'gated-linear-unit "mg_glu_sx_"   '(ptq1_0) 8 64)
    (%build-ternary-lut-family  'gated-linear-unit "mg_glu_tglut_ptq1_m" 8)

    ;; Hyper-Connection DOWN (`Q8_0`) — 4-lane high-occupancy pure FP32 (B<=8), sX-half (B=9..16), compact MMA (B=9..64)
    (%build-register-gemv-family 'hyperconnection-down "mg_hc_down_spec_" '(q8_0) '((1 . 4) (4 . 4) (8 . 4)))
    (%build-sxhalf-simd-family   'hyperconnection-down "mg_hc_dn_sx_"     '(q8_0) 8 16 9)
    (list
      (make-algebraic-tile-descriptor
        'compact-hyperconnection-mma 'zero-stot-compact-hc-down-mma
        'compact-sram-mma 'hyperconnection-down 'q8_0 "mg_hc_dn_camx_m32_q8_0"
        32 64 32 128 stripe-n: 64 bank-pad: 4 staged-weights: 1 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 4
        batch-coverage-mode: 'multi-pass-tiled min-batch: 9 max-batch: 4096
        requires-half-staging?: #t uses-matrix-engine?: #t))

    ;; Hyper-Connection UP_MIX (`Q6_K`, register-resident `act` B<=2, zero-spill B<=8 pure FP32, compact MMA B>=9!)
    (%build-register-gemv-family 'hyperconnection-up "mg_hc_up_spec_" '(q6_k) '((1 . 8) (4 . 8) (8 . 4)))
    (%build-sxhalf-simd-family   'hyperconnection-up "mg_hc_up_sx_"   '(q6_k) 8 8 9)
    (list
      (make-algebraic-tile-descriptor
        'compact-hyperconnection-mma 'zero-stot-compact-hc-up-mma
        'compact-sram-mma 'hyperconnection-up 'q6_k "mg_hc_up_camx_m32_q6_k"
        32 64 32 128 stripe-n: 64 bank-pad: 4 staged-weights: 1 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 4
        batch-coverage-mode: 'multi-pass-tiled min-batch: 9 max-batch: 4096
        requires-half-staging?: #t uses-matrix-engine?: #t))

    ;; Shared-Expert DOWN_ADD (`Q8_0`)
    (%build-register-gemv-family 'shared-expert-down "mg_shexp_down_spec_" '(q8_0) '((1 . 16) (4 . 16) (8 . 8)))
    (%build-sxhalf-simd-family   'shared-expert-down "mg_shexp_dn_sx_"     '(q8_0) 16 8)
    (list
      (make-algebraic-tile-descriptor
        'compact-hyperconnection-mma 'fused-shexp-down-compact-mma
        'compact-sram-mma 'shared-expert-down 'q8_0 "mg_shexp_dn_camx_m32_q8_0"
        32 64 32 128 stripe-n: 64 bank-pad: 4 staged-weights: 1 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 4
        batch-coverage-mode: 'multi-pass-tiled min-batch: 9 max-batch: 4096
        requires-half-staging?: #t uses-matrix-engine?: #t))

    ;; Terminal LM_HEAD (`Q4_0`, `Q6_K`) — Paired-K Verify POO Prototypes (`B>=2`) + Zero-Shift/Spec (`B=1`)
    (%build-compact-mma-family   'lm-head "mg_lmhead_camx_m" '(q4_0 q6_k) 64 1)
    (%build-register-gemv-family 'lm-head "mg_lmhead_spec_"  '(q4_0) '((1 . 16) (4 . 16)))
    (%build-register-gemv-family 'lm-head "mg_lmhead_spec_"  '(q6_k) '((1 . 16) (2 . 16) (4 . 16) (8 . 8)))

    ;; Adaptive Compact-SRAM MoE Hot-Bucket Tiles (sequential zero-spill `stripe-n=32`, `<= 8` live MMA tiles!)
    (list
      (make-algebraic-tile-descriptor
        'adaptive-compact-moe-mma 'three-tier-adaptive-moe-gu-mma
        'compact-sram-mma 'moe-gate-up 'q4_0 "mg_moe_gu_camx_q4_0"
        32 64 32 128 stripe-n: 32 bank-pad: 4 staged-weights: 2 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 2
        batch-coverage-mode: 'multi-pass-tiled min-batch: 5 max-batch: 4096
        requires-half-staging?: #t uses-matrix-engine?: #t)
      (make-algebraic-tile-descriptor
        'adaptive-compact-moe-mma 'three-tier-adaptive-moe-gu-mma
        'compact-sram-mma 'moe-gate-up 'iq4_xs "mg_moe_gu_camx_iq4xs"
        32 64 32 128 stripe-n: 32 bank-pad: 4 staged-weights: 2 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 2
        batch-coverage-mode: 'multi-pass-tiled min-batch: 5 max-batch: 4096
        requires-half-staging?: #t uses-matrix-engine?: #t)
      (make-algebraic-tile-descriptor
        'adaptive-compact-moe-mma 'three-tier-adaptive-moe-down-mma
        'compact-sram-mma 'moe-down 'q4_0 "mg_moe_dn_camx_q4_0"
        32 64 32 128 stripe-n: 64 bank-pad: 4 staged-weights: 1 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 4
        batch-coverage-mode: 'multi-pass-tiled min-batch: 5 max-batch: 4096
        requires-half-staging?: #t uses-matrix-engine?: #t)
      (make-algebraic-tile-descriptor
        'adaptive-compact-moe-mma 'three-tier-adaptive-moe-down-mma
        'compact-sram-mma 'moe-down 'q4_k "mg_moe_dn_camx_q4_k"
        32 64 32 128 stripe-n: 64 bank-pad: 4 staged-weights: 1 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 4
        batch-coverage-mode: 'multi-pass-tiled min-batch: 5 max-batch: 4096
        requires-half-staging?: #t uses-matrix-engine?: #t))))

(def +unified-tile-descriptors+
  (append
    ;; Single-Source-of-Truth POO Operator Prototype Catalogs (Paired-K Verify, Coalesced-Narrow, Mega-Wave, Zero-Shift)
    (tile-op-catalog-descriptors +paired-k-verify-op-catalog+)
    (tile-op-catalog-descriptors +cbn-verify-op-catalog+)
    (tile-op-catalog-descriptors +paired-k-mega-op-catalog+)
    (tile-op-catalog-descriptors +zshift-hoisted-op-catalog+)
    +baseline-fallback-tile-descriptors+))

(def +q4-gpu-native-compute-ops+
  (filter (lambda (op) (not (eq? (.@ op op-kind) 'pack)))
          +q4-gpu-native-op-catalog+))

(def +q4-gpu-native-tile-descriptors+
  (tile-op-catalog-descriptors +q4-gpu-native-compute-ops+))
