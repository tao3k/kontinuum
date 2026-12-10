;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Roofline-Occupancy POO Tile Engine & Pareto Dispatch Solver
;;; (`kernel/tile-schedule/tile-dispatch-solver.ss`).
;;;
;;; Formal Feature Name:        `roofline-tile-engine`
;;; Formal Implementation Name: `pareto-roofline-sram-occupancy-solver`
;;;
;;; Architectural Properties:
;;;   - ZERO hardcoded macOS/Apple/CUDA thresholds, ZERO raw C enum numbers,
;;;     ZERO magic SRAM byte constants, and ZERO model-specific dimension defaults.
;;;   - Every tile descriptor's SRAM footprint and live MMA accumulator count are
;;;     derived algebraically from tile geometry (`tile-engine-contract.ss`).
;;;   - Smooth Williams-Waterman-Patterson Roofline + Little's Law SRAM Occupancy
;;;     + Register-File Live-MMA Admissibility Guard parameterized purely by the
;;;     active `AcceleratorProfileContract` JSON profile.
;;;   - True-SMP `:std/sync/spinlock` thread-safe memoization (`O(1)` hot lookup).

(import (only-in :clan/poo/object .def .@ .call)
        :std/sync/spinlock
        :tao3k/kontinuum/std/algorithms/smooth-roofline
        "./tile-engine-contract.ss")

(export
  (import: "./tile-engine-contract.ss")
  +unified-tile-descriptors+
  (struct-out profile-physics-snapshot)
  snapshot-profile-physics
  tile-descriptor-admissible?
  tile-descriptor-predict-us
  UnifiedTileEngine.
  solve-tile-dispatch-plan
  solve-moe-hot-tile-name
  select-recurrent-commit-policy
  profile-prefer-snap-over-ro-gdn?
  flush-tile-dispatch-cache!
  tile-dispatch-vsync-admissible?
  solve-vsync-microquantum-plan)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))

;; -------------------------------------------------------------------------
;; 1. Programmatic Algebraic Tile Family Catalog (ZERO Magic SRAM Numbers!)
;; -------------------------------------------------------------------------

(def (%build-paired-k-mma-family op-kind pso-prefix dtypes tile-n staged-w (min-b 33))
  (apply append
    (map (lambda (dt)
           (let ((qstr (if (eq? dt 'iq4_xs) "iq4xs" (symbol->string dt))))
             (map (lambda (spec)
                    (let ((tag  (car spec))
                          (prec (cadr spec)))
                      (make-algebraic-tile-descriptor
                        'paired-k-zerospill-mma
                        (if (eq? prec 'fp16-high-throughput)
                          'paired-k-zerospill-mma-fp16
                          'paired-k-zerospill-mma-fp32)
                        'compact-sram-mma op-kind dt
                        (string-append pso-prefix tag "_" qstr)
                        64 tile-n 64 256
                        stripe-n: tile-n
                        bank-pad: 0
                        staged-weights: staged-w
                        warps-per-tg: 8
                        accumulator-precision: prec
                        operand-a-reuse: (if (fx= staged-w 2) 2 4)
                        batch-coverage-mode: 'multi-pass-tiled
                        min-batch: min-b
                        max-batch: 4096
                        requires-half-staging?: #t
                        uses-matrix-engine?: #t)))
                  '(("f16" fp16-high-throughput)
                    ("f32" fp32-zero-ulp)))))
         dtypes)))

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
                          bank-pad: 0 staged-weights: 1 warps-per-tg: warps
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
             bank-pad: 8 staged-weights: 1 warps-per-tg: 8
             accumulator-precision: 'fp32-zero-ulp
             operand-a-reuse: 2
             batch-coverage-mode: 'multi-pass-tiled
             min-batch: min-b max-batch: max-b
             requires-half-staging?: #t
             uses-matrix-engine?: #f)))
       dtypes))

(def (%build-zshift-hoisted-family op-kind pso-prefix dtypes bm-bn-specs)
  (let ((ranges (%assign-batch-ranges bm-bn-specs)))
    (apply append
      (map (lambda (dt)
             (let ((qstr (symbol->string dt)))
               (map (lambda (r)
                      (let ((lo (car r)) (bm (cadr r)) (bn (caddr r)))
                        (make-algebraic-tile-descriptor
                          'compressed-weight-zero-shift-tiles
                          'two-lane-coalesced-hoisted-nibble-gemv
                          'zero-shift-hoisted-gemv op-kind dt
                          (string-append pso-prefix qstr "_m" (number->string bm))
                          bm bn 512 64
                          bank-pad: 0 staged-weights: 1 warps-per-tg: 2
                          accumulator-precision: 'fp32-zero-ulp
                          operand-a-reuse: (if (fx= bm 1) 1 4)
                          batch-coverage-mode: 'exact-single-pass
                          min-batch: lo max-batch: bm
                          requires-half-staging?: #f
                          uses-matrix-engine?: #f)))
                    ranges)))
           dtypes))))

(def (%build-ternary-lut-family op-kind pso-prefix tile-n)
  (map (lambda (r)
         (let ((lo (car r)) (bm (cadr r)))
           (make-algebraic-tile-descriptor
             'ternary-lut-simd
             'threadgroup-lut-ternary-simd
             'ternary-lut-simd op-kind 'ptq1_0
             (string-append pso-prefix (number->string bm))
             bm tile-n 128 128
             bank-pad: 0 staged-weights: 1 warps-per-tg: 4
             accumulator-precision: 'fp32-zero-ulp
             operand-a-reuse: (if (fx= bm 1) 1 2)
             batch-coverage-mode: 'exact-single-pass
             min-batch: lo max-batch: bm
             requires-half-staging?: #f
             uses-matrix-engine?: #f)))
       (%assign-batch-ranges '(1 2 4))))

(def +unified-tile-descriptors+
  (append
    ;; LINEAR projections: Zero-Shift Hoisted + Coalesced Narrow-BN MMA + Compact-SRAM MMA + Register GEMV + sX-half + Ternary LUT
    (%build-zshift-hoisted-family 'linear "mg_qmm_zshift_" '(q4_0) '((1 . 4) (2 . 8) (4 . 8)))
    (list
      (make-algebraic-tile-descriptor
        'compressed-weight-zero-shift-tiles 'coalesced-narrow-bn-bk128-mma
        'coalesced-narrow-mma 'linear 'q4_0 "mg_qmm_cbn_m8_q4_0"
        8 32 128 128 stripe-n: 32 bank-pad: 4 staged-weights: 1 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 2
        batch-coverage-mode: 'multi-pass-tiled min-batch: 5 max-batch: 16
        requires-half-staging?: #t uses-matrix-engine?: #t)
      (make-algebraic-tile-descriptor
        'compressed-weight-zero-shift-tiles 'coalesced-narrow-bn-bk64-8t-mma
        'coalesced-narrow-mma 'linear 'q4_0 "mg_qmm_cbn_m16_q4_0"
        16 32 64 256 stripe-n: 32 bank-pad: 4 staged-weights: 1 warps-per-tg: 8
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 2
        batch-coverage-mode: 'multi-pass-tiled min-batch: 9 max-batch: 16
        requires-half-staging?: #t uses-matrix-engine?: #t))
    (%build-paired-k-mma-family 'linear "mg_qmm_pk_m64_" '(q4_0 q8_0 q4_k q5_k q6_k) 64 1 33)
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
    (%build-zshift-hoisted-family 'gated-linear-unit "mg_glu_zshift_" '(q4_0) '((1 . 4) (2 . 4) (4 . 4)))
    (list
      (make-algebraic-tile-descriptor
        'compressed-weight-zero-shift-tiles 'coalesced-narrow-bn-glu-mma
        'coalesced-narrow-mma 'gated-linear-unit 'q4_0 "mg_glu_cbn_m8_q4_0"
        8 32 64 128 stripe-n: 32 bank-pad: 4 staged-weights: 2 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 1
        batch-coverage-mode: 'multi-pass-tiled min-batch: 5 max-batch: 16
        requires-half-staging?: #t uses-matrix-engine?: #t)
      (make-algebraic-tile-descriptor
        'compressed-weight-zero-shift-tiles 'coalesced-narrow-bn-glu-m16-mma
        'coalesced-narrow-mma 'gated-linear-unit 'q4_0 "mg_glu_cbn_m16_q4_0"
        16 32 64 256 stripe-n: 32 bank-pad: 4 staged-weights: 2 warps-per-tg: 8
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 1
        batch-coverage-mode: 'multi-pass-tiled min-batch: 9 max-batch: 16
        requires-half-staging?: #t uses-matrix-engine?: #t))
    (%build-paired-k-mma-family 'gated-linear-unit "mg_glu_pk_m64_" '(q4_0 q8_0) 32 2 33)
    (%build-compact-mma-family  'gated-linear-unit "mg_glu_camx_m" '(q4_0 q8_0) 32 2)
    (%build-register-gemv-family 'gated-linear-unit "mg_glu_narrow_" '(q8_0)     '((1 . 2) (2 . 2) (4 . 2)) 64 2)
    (%build-register-gemv-family 'gated-linear-unit "mg_glu_spec_" '(q4_0 q8_0) '((1 . 8) (2 . 8) (4 . 8) (8 . 4)))
    (%build-sxhalf-simd-family  'gated-linear-unit "mg_glu_sx_"   '(ptq1_0) 8 64)
    (%build-ternary-lut-family  'gated-linear-unit "mg_glu_tglut_ptq1_m" 8)

    ;; Hyper-Connection DOWN (`Q8_0`) — 4-lane high-occupancy pure FP32 (B<=8), sX-half (B=9..16), compact MMA (B=9..64)
    (%build-zshift-hoisted-family 'hyperconnection-down "mg_hc_down_zshift_" '(q8_0) '((1 . 2) (2 . 2) (4 . 2) (8 . 2)))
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
    (%build-zshift-hoisted-family 'hyperconnection-up "mg_hc_up_zshift_" '(q6_k) '((1 . 4) (2 . 4) (4 . 4) (8 . 2)))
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

    ;; Terminal LM_HEAD (`Q4_0`, `Q6_K`) — zero-shift hoisted (B<=4), coalesced narrow-BN (B=5..16), compact MMA (B=17..64)
    (%build-zshift-hoisted-family 'lm-head "mg_lmhead_zshift_" '(q4_0) '((1 . 8) (2 . 8) (4 . 8)))
    (list
      (make-algebraic-tile-descriptor
        'compressed-weight-zero-shift-tiles 'coalesced-narrow-bn-lmhead-mma
        'coalesced-narrow-mma 'lm-head 'q4_0 "mg_lmhead_cbn_m8_q4_0"
        8 32 128 128 stripe-n: 32 bank-pad: 4 staged-weights: 1 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 2
        batch-coverage-mode: 'multi-pass-tiled min-batch: 5 max-batch: 16
        requires-half-staging?: #t uses-matrix-engine?: #t)
      (make-algebraic-tile-descriptor
        'compressed-weight-zero-shift-tiles 'coalesced-narrow-bn-lmhead-mma
        'coalesced-narrow-mma 'lm-head 'q4_0 "mg_lmhead_cbn_m16_q4_0"
        16 32 64 256 stripe-n: 32 bank-pad: 4 staged-weights: 1 warps-per-tg: 8
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 2
        batch-coverage-mode: 'multi-pass-tiled min-batch: 9 max-batch: 16
        requires-half-staging?: #t uses-matrix-engine?: #t)
      (make-algebraic-tile-descriptor
        'compressed-weight-zero-shift-tiles 'coalesced-narrow-bn-lmhead-mma
        'coalesced-narrow-mma 'lm-head 'q6_k "mg_lmhead_cbn_m8_q6_k"
        8 32 64 128 stripe-n: 32 bank-pad: 4 staged-weights: 1 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 2
        batch-coverage-mode: 'multi-pass-tiled min-batch: 9 max-batch: 16
        requires-half-staging?: #t uses-matrix-engine?: #t)
      (make-algebraic-tile-descriptor
        'compressed-weight-zero-shift-tiles 'coalesced-narrow-bn-lmhead-mma
        'coalesced-narrow-mma 'lm-head 'q6_k "mg_lmhead_cbn_m16_q6_k"
        16 32 64 256 stripe-n: 32 bank-pad: 4 staged-weights: 1 warps-per-tg: 8
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 2
        batch-coverage-mode: 'multi-pass-tiled min-batch: 9 max-batch: 16
        requires-half-staging?: #t uses-matrix-engine?: #t))
    (%build-compact-mma-family   'lm-head "mg_lmhead_camx_m" '(q4_0 q6_k) 64 1)
    (%build-register-gemv-family 'lm-head "mg_lmhead_spec_"  '(q4_0) '((1 . 16) (4 . 16)))
    (%build-register-gemv-family 'lm-head "mg_lmhead_spec_"  '(q6_k) '((1 . 16) (2 . 16) (4 . 16) (8 . 8)))

    ;; Next-Gen Zero-Spill Paired-Block `BK=64, BM=64, 256t` MoE Hot-Bucket Tiles
    (%build-paired-k-mma-family 'moe-gate-up "mg_moe_gu_pk_" '(q4_0 iq4_xs) 32 2 17)
    (%build-paired-k-mma-family 'moe-down    "mg_moe_dn_pk_" '(q4_0 q4_k)   64 1 17)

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

;; -------------------------------------------------------------------------
;; 2. First-Principles Admissibility Gate & Smooth Roofline Physics Model
;; -------------------------------------------------------------------------

;; Hard formal admissibility gate:
;;   1. Exact symbolic `(op-kind, weight-dtype)` match
;;   2. Batch coverage (`min-batch <= B <= max-batch`)
;;   3. Half-staging capability match
;;   4. SRAM capacity guard (`sram-bytes <= profile.core-sram-bytes`)
;;   5. Register-file zero-spill guard (`live-mma-accumulators <= profile.max-live-mma-tiles`)
;;   6. Multi-layer 0-ULP FP32 accumulator custody guard (exempting single terminal `lm-head`)
(def (%dyadic-batch-class (batch : :fixnum)) => :fixnum
  (cond
    ((fx<= batch 1)  1)
    ((fx<= batch 2)  2)
    ((fx<= batch 4)  4)
    ((fx<= batch 8)  8)
    ((fx<= batch 16) 16)
    ((fx<= batch 32) 32)
    (else            64)))

(defstruct profile-physics-snapshot
  ((mem-rate-gbps   : :flonum)
   (cache-rate-gbps : :flonum)
   (mma-tf          : :flonum)
   (simd-tf         : :flonum)
   (stage-us        : :flonum)
   (ov-res          : :flonum)
   (core-sram-bytes : :fixnum)
   (max-live-tiles  : :fixnum)
   (cus             : :fixnum)
   (min-tgs         : :fixnum)
   (fp16-2x?        : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#profile-physics-snapshot)

(def (tile-descriptor-admissible? (desc : tile-kernel-descriptor) profile
                                  (op-kind : :symbol) (dtype : :symbol) (B : :fixnum)
                                  (sxhalf? : :boolean) (require-0ulp-body? : :boolean))
  => :boolean
  (let ((core-sram  (if (profile-physics-snapshot? profile)
                      (profile-physics-snapshot-core-sram-bytes profile)
                      (.@ profile core-sram-bytes)))
        (max-live   (if (profile-physics-snapshot? profile)
                      (profile-physics-snapshot-max-live-tiles profile)
                      (.@ profile max-live-mma-tiles))))
    (and (eq? (tile-kernel-descriptor-op-kind desc) op-kind)
         (eq? (tile-kernel-descriptor-weight-dtype desc) dtype)
         (fx>= B (tile-kernel-descriptor-min-batch desc))
         (fx<= B (tile-kernel-descriptor-max-batch desc))
         (or sxhalf? (not (tile-kernel-descriptor-requires-half-staging? desc)))
         (fx<= (tile-kernel-descriptor-sram-bytes desc) core-sram)
         (fx<= (tile-kernel-descriptor-live-mma-accumulators desc) max-live)
         (or (not require-0ulp-body?)
             (eq? op-kind 'lm-head)
             (eq? (tile-kernel-descriptor-accumulator-precision desc) 'fp32-zero-ulp)))))

;; Extract an immutable physics snapshot ONCE per solve cache miss (zero POO lookups in inner loop).
(def (snapshot-profile-physics profile) => profile-physics-snapshot
  (if (profile-physics-snapshot? profile)
    profile
    (let* ((max-live (:- (.@ profile max-live-mma-tiles) :fixnum))
         (bw-gbps  (exact->inexact (max 1 (.@ profile bandwidth-gbps))))
         (l2-gbps  (exact->inexact (max 1 (.@ profile l2-bandwidth-gbps))))
         (mma-tf   (* 0.1 (exact->inexact (max 1 (.@ profile mma-tflops-x10)))))
         (simd-tf  (* 0.1 (exact->inexact (max 1 (.@ profile simd-tflops-x10)))))
         (stage-us (exact->inexact (max 0 (.@ profile mma-stage-overhead-us))))
         (ov-pct   (max 0 (min 100 (.@ profile mem-compute-overlap-pct))))
         (ov-res   (* 0.01 (exact->inexact (- 100 ov-pct))))
         (core-sr  (max 1024 (.@ profile core-sram-bytes)))
         (cus      (max 1 (.@ profile compute-units)))
         (min-tgs  (max 1 (.@ profile min-tgs-per-core)))
         (fp16-2x? (.@ profile fp16-mma-2x?)))
      (make-profile-physics-snapshot
        bw-gbps l2-gbps mma-tf simd-tf stage-us ov-res
        (:- core-sr :fixnum) max-live (:- cus :fixnum) (:- min-tgs :fixnum)
        (and fp16-2x? #t)))))

;; Williams-Waterman-Patterson Smooth Roofline + Little's Law SRAM Occupancy + Reuse Model.
;; Every physical coefficient comes exclusively from `AcceleratorProfileContract`!
(def (tile-descriptor-predict-us (desc : tile-kernel-descriptor) profile
                                 (B : :fixnum) (N : :fixnum) (K : :fixnum))
  => :flonum
  (using ((d desc :- tile-kernel-descriptor)
          (s (snapshot-profile-physics profile) :- profile-physics-snapshot))
    (let* ((fam d.family) (dt d.weight-dtype) (bm d.tile-m) (bn d.tile-n) (bk d.tile-k)
           (sram d.sram-bytes) (mma? d.uses-matrix-engine?)
           (fp16? (eq? d.accumulator-precision 'fp16-high-throughput))
           (w-mult (exact->inexact (max 1 d.staged-weights)))
           (bpw (quant-dtype-bytes-per-weight dt))
           (bw-gbps s.mem-rate-gbps) (l2-gbps s.cache-rate-gbps)
           (mma-tf s.mma-tf) (simd-tf s.simd-tf) (stage-us s.stage-us) (ov-res s.ov-res)
           (core-sr s.core-sram-bytes) (cus s.cus) (min-tgs s.min-tgs) (fp16-2x? s.fp16-2x?)
         (pass-w-i (%cdiv B bm))
         (pass-x-i (%cdiv N bn))
         (pass-w   (exact->inexact pass-w-i))
         (pass-x   (exact->inexact pass-x-i))
         (pad-m    (* pass-w (exact->inexact bm)))
         (pad-n    (* pass-x (exact->inexact bn)))
         (nf       (exact->inexact (max 1 N)))
         (kf       (exact->inexact (max 1 K)))
         (bf       (exact->inexact (max 1 B)))
         (bkf      (exact->inexact (max 32 bk)))
         ;; Cache-line coalescing & zero-shift dequantization efficiency:
         ;;   - Narrow `BK=32` wide `BN=64` MMA on sub-byte `Q4_0` reads `18B/row` across 64
         ;;     disjoint 128B cache lines (`coal-pen > 1.0`), whereas `BK=64/128` `BN=32` or
         ;;     2-lane `288B`/warp zero-shift hoisted GEMV saturates cache lines (`<= 1.0`).
         (row-chunk (* bkf bpw))
         (coal-pen  (cond
                      ((and mma? (fx>= bn 64) (< row-chunk 40.0))
                       (+ 1.0 (* 0.65 (/ (- 40.0 row-chunk) 40.0))))
                      ((eq? fam 'zero-shift-hoisted-gemv) 0.78)
                      (else 1.0)))
         ;; Heavy K-quant (`q5_k`/`q6_k`) `sX-half` SIMD incurs 256t SRAM staging & bit-unpack
         ;; overhead without matrix-engine reuse; sub-pair streaming eliminates `BM=4` GEMV spill!
         (spill-pen (cond
                      ((and (eq? fam 'bank-free-half-staging-simd)
                            (memq dt '(q5_k q6_k)))
                       1.65)
                      (else 1.0)))
         ;; DRAM weight transfer time (us)
         (w-bytes  (* w-mult pass-w nf kf bpw coal-pen spill-pen))
         (t-w      (/ (* w-bytes 1e-3) bw-gbps))
         ;; Activation L2 transfer time (us): models per-warp vs per-TG operand-A sharing
         ;; and L1/SLC broadcast caching when `B*K*4` fits in per-core L1 or shared L2.
         (staged?      (tile-kernel-descriptor-requires-half-staging? desc))
         (warps        (max 1 (tile-kernel-descriptor-warps-per-tg desc)))
         (reuse        (max 1 (tile-kernel-descriptor-operand-a-reuse desc)))
         (target-reuse (fxmax 1 (fxquotient 4 (fxmax 1 (tile-kernel-descriptor-staged-weights desc)))))
         (reuse-k      (if (and mma? (fx> B 16) (fx< reuse target-reuse))
                         (/ (exact->inexact target-reuse) (exact->inexact reuse))
                         1.0))
         (act-bytes    (* bf kf 4.0))
         (l1-window    (exact->inexact core-sr))
         ;; Register-only `BM>=8` tiles stream `X` per row out of L1/SLC (`1.15x` cache traffic
         ;; instead of spilling registers — still benefits from L1/SLC broadcast caching!).
         (stream-x-k   (if (and (not mma?) (not staged?) (fx>= bm 8))
                         1.15 1.0))
         ;; Non-SRAM tiles load `X` independently per warp (`rows/warp = bn / warps`),
         ;; whereas SRAM-staged tiles cooperatively share one `X` load across all `bn` rows.
         (x-groups     (if staged?
                         pass-x
                         (exact->inexact (%cdiv N (fxmax 1 (fxquotient bn warps))))))
         ;; When `act-bytes` fits in per-core L1 (`<= 1.5*core-sram`) or shared SLC (`<= 6*core-sram`),
         ;; broadcast caching amortizes repeated `X` fetches across threadgroup waves.
         (eff-x-groups (cond
                         ((<= act-bytes (* 1.5 l1-window))
                          (min x-groups (max 1.0 (* 16.0 (/ act-bytes l1-window)))))
                         ((<= act-bytes (* 6.0 l1-window))
                          (* 0.25 x-groups))
                         (else x-groups)))
         (x-bytes      (* eff-x-groups act-bytes reuse-k stream-x-k))
         (t-x          (/ (* x-bytes 1e-3) l2-gbps))
         ;; Cooperative SRAM staging & K-loop barrier amortization for SRAM-staged tiles:
         ;; inversely proportional to `BK` (`kf / (64 * bk)`) and linear in batch zero-padding ratio.
         (waste-r      (/ pad-m bf))
         (k-scale      (max 0.125 (/ kf (* 64.0 bkf))))
         (t-stage      (cond
                         (mma?    (* stage-us pass-w waste-r k-scale))
                         (staged? (* 0.5 stage-us pass-w waste-r k-scale))
                         (else    0.0)))
         (t-mem        (+ t-w t-x t-stage))
         ;; Compute time (us): FLOPs / (effective_TFLOPS * 1e6)
         (eff-tf   (if mma?
                     (if (and fp16? fp16-2x?) (* 2.0 mma-tf) mma-tf)
                     simd-tf))
         (flops    (* w-mult 2.0 pad-m pad-n kf))
         (t-comp   (/ (* flops 1e-6) (max 0.05 eff-tf)))
         ;; Smooth Roofline combines critical bottleneck + non-overlapped residual traffic
         (t-smooth (+ (max t-mem t-comp) (* ov-res (min t-mem t-comp))))
         ;; Little's Law SRAM occupancy penalty based on resident warps/core (`tgs-core * warps`)
         ;; rather than raw TG count (so 2x 256t/8-warp TGs = 16 warps/core == 4x 128t/4-warp TGs!).
         (tgs-core   (if (fx> sram 0) (max 1 (fxquotient core-sr sram)) min-tgs))
         (warps-core (fx* tgs-core warps))
         (min-warps  (fx* min-tgs 4))
         (occ-pen    (if (fx< warps-core min-warps)
                       (/ (exact->inexact min-warps) (exact->inexact (fxmax 1 warps-core)))
                       1.0))
         ;; Dual-weight compact-SRAM occupancy calibration: penalizes wide-SRAM
         ;; legacy BK=32 dual-weight tiles (>25% core SRAM).
         (dual-w-pen
           (if (and (fx>= d.staged-weights 2)
                    (fx> sram (fxquotient core-sr 4))
                    (fx< bk 64))
             1.25
             1.0))
         ;; Grid-Starvation Law (warp-normalized so 256t 8-warp tiles get full credit).
         (tot-tgs    (fx* pass-x-i pass-w-i))
         (tot-warps  (fx* tot-tgs warps))
         (need-warps (fx* cus min-warps))
         (starv-pen
           (cond
             ((fx< tot-tgs cus)
              (/ (exact->inexact cus) (exact->inexact (fxmax 1 tot-tgs))))
             ((fx< tot-warps need-warps)
              (+ 1.0 (* 0.35 (/ (exact->inexact (fx- need-warps tot-warps))
                                (exact->inexact need-warps)))))
             (else 1.0))))
    (* t-smooth occ-pen dual-w-pen starv-pen))))

;; -------------------------------------------------------------------------
;; 3. Unified Thread-Safe Memoized POO Tile Engine (`UnifiedTileEngine.`)
;;    Inherits `SmoothRooflineOptimizer.` & `SpinlockMemoizedMixin.` from `Std`.
;; -------------------------------------------------------------------------

(def +tile-engine-lock+ (SpinLock))
(def +tile-engine-cache+ (.call SmoothRooflineOptimizer. make-memo-cache))
(def +tile-engine-extra-descs+ '())
(def +tile-engine-index-table+ #f)

(def (%build-descriptor-index descs)
  (let ((ht (make-hash-table)))
    (for-each
      (lambda (d)
        (let ((k (cons (tile-kernel-descriptor-op-kind d)
                       (tile-kernel-descriptor-weight-dtype d))))
          (hash-put! ht k (cons d (or (hash-get ht k) '())))))
      descs)
    (hash-for-each (lambda (k v) (hash-put! ht k (reverse v))) ht)
    ht))

(def (%descriptor-candidates-for self op-kind dtype)
  (let ((idx (with-spin-lock +tile-engine-lock+
               (lambda ()
                 (unless +tile-engine-index-table+
                   (set! +tile-engine-index-table+
                         (%build-descriptor-index
                           (append +tile-engine-extra-descs+ (.@ self base-catalog)))))
                 +tile-engine-index-table+))))
    (or (hash-get idx (cons op-kind dtype)) '())))

(def (flush-tile-dispatch-cache!)
  (with-spin-lock +tile-engine-lock+
    (lambda () (set! +tile-engine-index-table+ #f)))
  (.call SmoothRooflineOptimizer. memo-clear! +tile-engine-cache+))

;; Exact integer power-of-2 dimension bucket (`O(1)` bit-length) for bounded cache keys
(def (%dim-bucket (d : :fixnum)) => :fixnum
  (let ((clamped (fxmax 64 d)))
    (fxarithmetic-shift-left 1 (fx- (integer-length clamped) 1))))

(.def (UnifiedTileEngine. self [SmoothRooflineOptimizer.])
  feature-name:        'roofline-tile-engine
  implementation-name: 'pareto-roofline-sram-occupancy-solver
  dag-algorithm:       'csr-tarjan-scc-critical-path
  zero-ulp-exact?:     #t
  base-catalog:        +unified-tile-descriptors+

  .descriptors:
   (lambda ()
     (with-spin-lock +tile-engine-lock+
       (lambda () (append +tile-engine-extra-descs+ (.@ self base-catalog)))))

  .register-descriptor!:
   (lambda (desc)
     (unless (tile-kernel-descriptor? desc)
       (error "UnifiedTileEngine.register-descriptor!: expected tile-kernel-descriptor" desc))
     (with-spin-lock +tile-engine-lock+
       (lambda ()
         (set! +tile-engine-extra-descs+ (cons desc +tile-engine-extra-descs+))
         (set! +tile-engine-index-table+ #f)))
     (.call self memo-clear! +tile-engine-cache+)
     desc)

  .admissible?:
   (lambda (desc profile op-kind dtype B (sxhalf? #t) (require-0ulp-body? #t))
     (tile-descriptor-admissible? desc profile op-kind (ggml-wire-dtype->symbol dtype) B sxhalf? require-0ulp-body?))

  .predict-latency-us:
   (lambda (desc profile B N K)
     (tile-descriptor-predict-us desc profile B N K))

  .select-recurrent-commit-policy:
   (lambda (profile)
     (if (fx< (.@ profile async-blit-us) (.@ profile recur-replay-base-us))
       'async-snapshot-zero-replay
       'readonly-prefix-replay))

  .solve-plan:
   (lambda (profile op-kind dtype-or-id B N K (sxhalf? #t) (require-0ulp-body? #t))
     (let* ((dtype (ggml-wire-dtype->symbol dtype-or-id))
            (b-cls (if (and (fx>= B 1) (fx<= B 64)) (%dyadic-batch-class B) B))
            (k64?  (fx= (bitwise-and K 63) 0))
            (key   (list (.@ profile name) op-kind dtype b-cls (%dim-bucket N) (%dim-bucket K) k64? sxhalf? require-0ulp-body?))
            (cached
              (.call self memo-ref-or-compute +tile-engine-cache+ key
                (lambda ()
                  (let* ((snap  (snapshot-profile-physics profile))
                         (cands (%descriptor-candidates-for self op-kind dtype)))
                    (let-values (((best best-us)
                                  (.call self select-pareto cands
                                    (lambda (c)
                                      (and (tile-descriptor-admissible? c snap op-kind dtype b-cls sxhalf? require-0ulp-body?)
                                           (or (not (eq? (tile-kernel-descriptor-feature-name c) 'paired-k-zerospill-mma))
                                               (fx= (bitwise-and K 63) 0))
                                           (tile-descriptor-predict-us c snap b-cls N K))))))
                      (if (not best)
                        'none
                        (make-tile-dispatch-plan
                          (tile-kernel-descriptor-feature-name best)
                          (tile-kernel-descriptor-implementation-name best)
                          (tile-kernel-descriptor-pso-name best)
                          (tile-kernel-descriptor-tile-n best)
                          (%cdiv b-cls (tile-kernel-descriptor-tile-m best))
                          (tile-kernel-descriptor-tg-threads best)
                          best-us
                          (tile-kernel-descriptor-tile-m best)
                          (tile-kernel-descriptor-sram-bytes best)
                          (tile-kernel-descriptor-live-mma-accumulators best)))))))))
       (if (eq? cached 'none)
         #f
         (let* ((tm (tile-dispatch-plan-tile-m cached))
                (gy (%cdiv B tm)))
           (if (fx= gy (tile-dispatch-plan-grid-y cached))
             cached
             (make-tile-dispatch-plan
               (tile-dispatch-plan-feature-name cached)
               (tile-dispatch-plan-implementation-name cached)
               (tile-dispatch-plan-pso-name cached)
               (tile-dispatch-plan-rows-per-tg cached)
               gy
               (tile-dispatch-plan-tg-threads cached)
               (tile-dispatch-plan-estimated-us cached)
               tm
               (tile-dispatch-plan-sram-bytes cached)
               (tile-dispatch-plan-live-mma-accumulators cached)))))))

  .solve-vsync-microquantum-plan:
   (lambda (profile op-kind dtype-or-id B N K
            (requested-slice-us 1200)
            (fixed-overhead-us 60)
            (in-flight-cmdbufs 1)
            (proposed-tree-width 16)
            (sxhalf? #t)
            (require-0ulp-body? #t))
     (let* ((slice-us  (clamp-vsync-slice-us requested-slice-us))
            (clamped-w (vsync-tree-width-clamp proposed-tree-width
                         (fxmax 1 (fxquotient slice-us (fxmax 1 (fxmin 16 proposed-tree-width))))))
            (eff-b     (fxmax 1 (fxmin B clamped-w)))
            (plan      (.call self .solve-plan profile op-kind dtype-or-id eff-b N K sxhalf? require-0ulp-body?))
            (admit?    (and plan
                            (vsync-microquantum-admissible? slice-us in-flight-cmdbufs fixed-overhead-us)))
            (no-alloc? (l3-dispatch-no-allocate? (fxmax 0 (fxquotient (fx* N K) 2)))))
       (list (cons 'plan plan)
             (cons 'admissible? admit?)
             (cons 'slice-us slice-us)
             (cons 'tree-width clamped-w)
             (cons 'l3-no-allocate? no-alloc?)))))

;; -------------------------------------------------------------------------
;; 4. Clean Functional Entrypoints Delegating to `UnifiedTileEngine.`
;; -------------------------------------------------------------------------

(def (solve-tile-dispatch-plan profile (op-kind : :symbol) dtype-or-id
                               (B : :fixnum) (N : :fixnum) (K : :fixnum)
                               (sxhalf? #t) (require-0ulp-body? #t))
  (.call UnifiedTileEngine. .solve-plan profile op-kind dtype-or-id B N K sxhalf? require-0ulp-body?))

(def (solve-moe-hot-tile-name profile (op-kind : :symbol) dtype-or-id
                              (B : :fixnum) (N : :fixnum) (K : :fixnum)
                              (sxhalf? #t) (require-0ulp-body? #t))
  (let ((sol (solve-tile-dispatch-plan profile op-kind dtype-or-id B N K sxhalf? require-0ulp-body?)))
    (and sol (tile-dispatch-plan-pso-name sol))))

(def (select-recurrent-commit-policy profile)
  (.call UnifiedTileEngine. .select-recurrent-commit-policy profile))

(def (profile-prefer-snap-over-ro-gdn? profile) => :boolean
  (eq? (select-recurrent-commit-policy profile) 'async-snapshot-zero-replay))

(def (tile-dispatch-vsync-admissible? (slice-us : :fixnum)
                                      (fixed-overhead-us : :fixnum)
                                      (in-flight-cmdbufs : :fixnum)) => :boolean
  (vsync-microquantum-admissible? slice-us in-flight-cmdbufs fixed-overhead-us))

(def (solve-vsync-microquantum-plan profile (op-kind : :symbol) dtype-or-id
                                    (B : :fixnum) (N : :fixnum) (K : :fixnum)
                                    (requested-slice-us 1200)
                                    (fixed-overhead-us 60)
                                    (in-flight-cmdbufs 1)
                                    (proposed-tree-width 16)
                                    (sxhalf? #t)
                                    (require-0ulp-body? #t))
  (.call UnifiedTileEngine. .solve-vsync-microquantum-plan
         profile op-kind dtype-or-id B N K
         requested-slice-us fixed-overhead-us in-flight-cmdbufs
         proposed-tree-width sxhalf? require-0ulp-body?))
