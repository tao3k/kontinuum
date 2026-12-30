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
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-quant-tiles
                 +q4-gpu-op-catalog+)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q4k-tiles
                 +kmajor-prefetch-q4k-op-catalog+)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q6k-linear-tiles
                 +kmajor-prefetch-q6k-dense-op-catalog+)
        :tao3k/kontinuum/kernel/s-tile-lang/interface)

(export
  +baseline-fallback-tile-descriptors+
  +unified-tile-descriptors+
  +q4-gpu-compute-ops+
  +q4-gpu-tile-descriptors+
  assign-batch-ranges/strict
  tile-descriptor-geometry-valid?
  tile-descriptor-catalog-valid?
  tile-catalog-has-no-inverted-ranges?
  tile-catalog-q4-gpu-excludes-pack?
  tile-catalog-find-by-pso
  tile-catalog-lookup-op-dtype)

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

(def (assign-batch-ranges/strict specs)
  (unless (and (pair? specs) (list? specs))
    (error "tile-descriptor-catalog: batch specs must be a non-empty list" specs))
  (let lp ((xs specs) (prev 0) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((it (car xs))
             (bm (if (pair? it) (car it) it))
             (bn (if (pair? it) (cdr it) #f))
             (lo (fx+ prev 1)))
        (unless (and (fixnum? bm) (fx> bm prev))
          (error "tile-descriptor-catalog: batch sizes must be strictly increasing positive fixnums"
                 bm prev))
        (when (and bn (not (and (fixnum? bn) (fx> bn 0))))
          (error "tile-descriptor-catalog: tile-n must be a positive fixnum" bn))
        (lp (cdr xs) bm (cons (list lo bm bn) acc))))))

(def (%assign-batch-ranges specs)
  (assign-batch-ranges/strict specs))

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
  (unless (and (symbol? op-kind) (string? pso-prefix) (fx> (string-length pso-prefix) 0)
               (fixnum? tile-n) (fx> tile-n 0)
               (fixnum? min-b) (fx>= min-b 1)
               (fixnum? max-b))
    (error "tile-descriptor-catalog: invalid sxhalf-simd family spec"
           op-kind pso-prefix tile-n max-b min-b))
  ;; Elide disabled empty batch windows (`min-b > max-b`) instead of emitting
  ;; unreachable inverted-range descriptors into the live solver catalog.
  (if (fx> min-b max-b)
    '()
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
         dtypes)))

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
    (%build-register-gemv-family 'linear "mg_qmm_spec_" '(q4_0 q8_0 q5_k) '((1 . 16) (2 . 16) (4 . 16) (8 . 8)))
    (%build-register-gemv-family 'linear "mg_qmm_narrow_" '(q8_0 bf16)    '((1 . 2) (2 . 2) (4 . 2)) 64 2)
    (%build-register-gemv-family 'linear "mg_qmm_spec_" '(q4_k)           '((2 . 16) (4 . 16) (8 . 8)))
    (%build-register-gemv-family 'linear "mg_qmm_spec_" '(bf16)           '((1 . 8)  (2 . 8)  (4 . 8)  (8 . 4)))
    ;; Pure FP32 zshift/spec covers `B=1..4` and hardware coalesced AMX covers `B=5..16` for `q4_0`!
    (%build-sxhalf-simd-family  'linear "mg_qmm_sx_"   '(q8_0)           16 16 9)
    (%build-sxhalf-simd-family  'linear "mg_qmm_sx_"   '(q6_k)           16 8  5)
    (%build-sxhalf-simd-family  'linear "mg_qmm_sx_"   '(q5_k q4_k q5_0 bf16) 16 8  9)
    (%build-sxhalf-simd-family  'linear "mg_qmm_sx_"   '(ptq1_0)         16 64 5)
    (%build-ternary-lut-family  'linear "mg_qmm_tglut_ptq1_m" 16)

    ;; Fused GATED_LINEAR_UNIT (SwiGLU / GeGLU)
    (%build-compact-mma-family  'gated-linear-unit "mg_glu_camx_m" '(q4_0 q8_0) 32 2)
    (%build-register-gemv-family 'gated-linear-unit "mg_glu_narrow_" '(q8_0)     '((1 . 2) (2 . 2) (4 . 2)) 64 2)
    (%build-register-gemv-family 'gated-linear-unit "mg_glu_spec_" '(q4_0 q8_0) '((1 . 8) (2 . 8) (4 . 8) (8 . 4)))
    (%build-sxhalf-simd-family  'gated-linear-unit "mg_glu_sx_"   '(ptq1_0) 8 64)
    (%build-ternary-lut-family  'gated-linear-unit "mg_glu_tglut_ptq1_m" 8)

    ;; Hyper-Connection DOWN (`Q8_0`, vectorized 4-wide `BF16`) — high-occupancy pure FP32 (B<=8)
    (%build-register-gemv-family 'hyperconnection-down "mg_hc_down_spec_" '(q8_0) '((1 . 4) (4 . 4) (8 . 4)))
    (%build-register-gemv-family 'hyperconnection-down "mg_hc_down_v4_"   '(bf16) '((1 . 2) (2 . 2) (4 . 2) (8 . 2)) 64 2)
    (%build-sxhalf-simd-family   'hyperconnection-down "mg_hc_dn_sx_"     '(q8_0) 8 16 9)
    (list
      (make-algebraic-tile-descriptor
        'compact-hyperconnection-mma 'zero-stot-compact-hc-down-mma
        'compact-sram-mma 'hyperconnection-down 'q8_0 "mg_hc_dn_camx_m32_q8_0"
        32 64 32 128 stripe-n: 64 bank-pad: 4 staged-weights: 1 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 4
        batch-coverage-mode: 'multi-pass-tiled min-batch: 9 max-batch: 4096
        requires-half-staging?: #t uses-matrix-engine?: #t))

    ;; Hyper-Connection UP_MIX (`Q6_K`, vectorized 4-wide `BF16` with register-resident `act` B<=2)
    (%build-register-gemv-family 'hyperconnection-up "mg_hc_up_spec_" '(q6_k) '((1 . 8) (4 . 8) (8 . 4)))
    (%build-register-gemv-family 'hyperconnection-up "mg_hc_up_v4_"   '(bf16) '((1 . 4) (2 . 4) (4 . 4) (8 . 2)) 64 2)
    (%build-sxhalf-simd-family   'hyperconnection-up "mg_hc_up_sx_"   '(q6_k) 8 8 9)
    (list
      (make-algebraic-tile-descriptor
        'compact-hyperconnection-mma 'zero-stot-compact-hc-up-mma
        'compact-sram-mma 'hyperconnection-up 'q6_k "mg_hc_up_camx_m32_q6_k"
        32 64 32 128 stripe-n: 64 bank-pad: 4 staged-weights: 1 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 4
        batch-coverage-mode: 'multi-pass-tiled min-batch: 9 max-batch: 4096
        requires-half-staging?: #t uses-matrix-engine?: #t)
      (make-algebraic-tile-descriptor
        'compact-hyperconnection-mma 'zero-stot-compact-hc-up-mma-q8
        'compact-sram-mma 'hyperconnection-up 'q8_0 "mg_hc_up_camx_m32_q8_0"
        32 64 32 128 stripe-n: 64 bank-pad: 4 staged-weights: 1 warps-per-tg: 4
        accumulator-precision: 'fp32-zero-ulp operand-a-reuse: 4
        batch-coverage-mode: 'multi-pass-tiled min-batch: 9 max-batch: 4096
        requires-half-staging?: #t uses-matrix-engine?: #t))

    ;; Shared-Expert DOWN_ADD (`Q8_0`, `Q5_0`)
    (%build-register-gemv-family 'shared-expert-down "mg_shexp_down_spec_" '(q8_0) '((1 . 16) (4 . 16) (8 . 8)))
    (%build-sxhalf-simd-family   'shared-expert-down "mg_shexp_dn_sx_"     '(q8_0 q5_0) 16 8)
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
    (tile-op-catalog-descriptors +kmajor-prefetch-q4k-op-catalog+)
    (tile-op-catalog-descriptors +kmajor-prefetch-q6k-dense-op-catalog+)
    (tile-op-catalog-descriptors +paired-k-verify-op-catalog+)
    (tile-op-catalog-descriptors +cbn-verify-op-catalog+)
    (tile-op-catalog-descriptors +paired-k-mega-op-catalog+)
    (tile-op-catalog-descriptors +zshift-hoisted-op-catalog+)
    +baseline-fallback-tile-descriptors+))

(def +q4-gpu-compute-ops+
  (filter (lambda (op) (not (eq? (.@ op op-kind) 'pack)))
          +q4-gpu-op-catalog+))

(def +q4-gpu-tile-descriptors+
  (tile-op-catalog-descriptors +q4-gpu-compute-ops+))

(def (tile-descriptor-geometry-valid? desc) => :boolean
  (if (tile-kernel-descriptor? desc)
    (let ((pso   (tile-kernel-descriptor-pso-name desc))
          (tm    (tile-kernel-descriptor-tile-m desc))
          (tn    (tile-kernel-descriptor-tile-n desc))
          (sn    (tile-kernel-descriptor-stripe-n desc))
          (tk    (tile-kernel-descriptor-tile-k desc))
          (tg    (tile-kernel-descriptor-tg-threads desc))
          (warps (tile-kernel-descriptor-warps-per-tg desc))
          (sw    (tile-kernel-descriptor-staged-weights desc))
          (sram  (tile-kernel-descriptor-sram-bytes desc))
          (acc   (tile-kernel-descriptor-live-mma-accumulators desc))
          (lo    (tile-kernel-descriptor-min-batch desc))
          (hi    (tile-kernel-descriptor-max-batch desc)))
      (if (and (string? pso) (fx> (string-length pso) 0)
               (fixnum? tm) (fx> tm 0)
               (fixnum? tn) (fx> tn 0)
               (fixnum? sn) (fx> sn 0) (fx<= sn tn)
               (fixnum? tk) (fx> tk 0)
               (fixnum? tg) (fx> tg 0)
               (fixnum? warps) (fx> warps 0)
               (fixnum? sw) (fx>= sw 1)
               (fixnum? sram) (fx>= sram 0)
               (fixnum? acc) (fx>= acc 0)
               (fixnum? lo) (fx>= lo 1)
               (fixnum? hi) (fx>= hi lo))
        #t
        #f))
    #f))

(def (tile-catalog-has-no-inverted-ranges? descs) => :boolean
  (if (and (pair? descs) (list? descs)
           (let lp ((xs descs))
             (cond
               ((null? xs) #t)
               ((and (tile-kernel-descriptor? (car xs))
                     (fx>= (tile-kernel-descriptor-min-batch (car xs)) 1)
                     (fx<= (tile-kernel-descriptor-min-batch (car xs))
                           (tile-kernel-descriptor-max-batch (car xs))))
                (lp (cdr xs)))
               (else #f))))
    #t
    #f))

(def (tile-descriptor-catalog-valid? descs) => :boolean
  (if (and (pair? descs) (list? descs)
           (let lp ((xs descs))
             (cond
               ((null? xs) #t)
               ((tile-descriptor-geometry-valid? (car xs)) (lp (cdr xs)))
               (else #f))))
    #t
    #f))

(def (tile-catalog-q4-gpu-excludes-pack? ops) => :boolean
  (if (and (pair? ops) (list? ops)
           (let lp ((xs ops))
             (cond
               ((null? xs) #t)
               ((not (eq? (.@ (car xs) op-kind) 'pack)) (lp (cdr xs)))
               (else #f))))
    #t
    #f))

(def +unified-pso-index+
  (let ((ht (make-hash-table)))
    (for-each
      (lambda (d)
        (when (tile-kernel-descriptor? d)
          (let ((pso (tile-kernel-descriptor-pso-name d)))
            (unless (hash-key? ht pso)
              (hash-put! ht pso d)))))
      +unified-tile-descriptors+)
    ht))

(def +unified-op-dtype-index+
  (let ((ht (make-hash-table-eq)))
    (for-each
      (lambda (d)
        (when (tile-kernel-descriptor? d)
          (let* ((op  (tile-kernel-descriptor-op-kind d))
                 (dt  (tile-kernel-descriptor-weight-dtype d))
                 (sub (or (hash-get ht op)
                          (let ((m (make-hash-table-eq)))
                            (hash-put! ht op m)
                            m))))
            (hash-put! sub dt (cons d (or (hash-get sub dt) '()))))))
      (reverse +unified-tile-descriptors+))
    ht))

(def (tile-catalog-lookup-op-dtype op-kind weight-dtype)
  (unless (and (symbol? op-kind) (symbol? weight-dtype))
    (error "tile-catalog-lookup-op-dtype: expected op-kind and weight-dtype symbols"
           op-kind weight-dtype))
  (let ((sub (hash-get +unified-op-dtype-index+ op-kind)))
    (if sub
      (or (hash-get sub weight-dtype) '())
      '())))

(def (tile-catalog-find-by-pso pso-name (descs +unified-tile-descriptors+))
  (unless (and (string? pso-name) (fx> (string-length pso-name) 0))
    (error "tile-catalog-find-by-pso: expected non-empty PSO string" pso-name))
  (if (eq? descs +unified-tile-descriptors+)
    (hash-get +unified-pso-index+ pso-name)
    (let lp ((xs descs))
      (cond
        ((null? xs) #f)
        ((and (tile-kernel-descriptor? (car xs))
              (string=? (tile-kernel-descriptor-pso-name (car xs)) pso-name))
         (car xs))
        (else (lp (cdr xs)))))))

(unless (and (tile-descriptor-catalog-valid? +baseline-fallback-tile-descriptors+)
             (tile-descriptor-catalog-valid? +unified-tile-descriptors+)
             (tile-descriptor-catalog-valid? +q4-gpu-tile-descriptors+)
             (tile-catalog-q4-gpu-excludes-pack? +q4-gpu-compute-ops+))
  (error "kernel/tile-schedule/tile-descriptor-catalog: catalog invariant violation"))
