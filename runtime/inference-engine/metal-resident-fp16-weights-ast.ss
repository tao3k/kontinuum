;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic Scheme GPU-DSL AST Synthesizer for Vector `FP16` (`half4 -> float4`)
;;; Resident Weight Bandwidth Compression (`VFP-2`) & GPU-Resident Deterministic
;;; Argmax + Top-2 Margin Entropy Epilogue (`GEP-3`)
;;; (`runtime/inference-engine/metal-resident-fp16-weights-ast.ss`).
;;;
;;; Strictly ZERO raw `(string-append ...)` shader strings: lowers declarative
;;; `gpu-dsl-unit` S-expression ASTs through Kontinuum's unified
;;; `compiler/abi/c/tree.ss` CST + `c-tree-validate!` + `c-tree-audit-0ulp-report`
;;; (`Audit0ULP` clean, `0` FP16 accumulators, `0` static SRAM) into Metal MSL
;;; (`cuda? = #f`) or CUDA (`cuda? = #t`).
;;;
;;; Kernels synthesized (`lib_slot = 2`):
;;;   1. `kont_res_cast_f32_to_f16`: Bit-exact IEEE-754 RNE `uint32 -> uint16` GPU weight quantization
;;;   2. `kont_res_gemm_f16w_f32`: Vector `half4 -> float4` coalesced `2x`-bandwidth GEMM/GEMV (FP32 accum)
;;;   3. `kont_res_fused_glu_act_f16w_f32`: Vector `half4 -> float4` fused Gate+Up+SwiGLU/GeGLU (FP32 accum)
;;;   4. `kont_res_argmax_top2_f32`: Fixed-32-lane lower-index-wins Argmax + Top-2 epilogue (`16B/row`)

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/compiler/abi/c-ast)

(export build-resident-fp16-weights-cst
        render-resident-fp16-weights-source)

(declare (block) (standard-bindings) (extended-bindings))

(def (%emit-simd32-reduce (cuda? : :boolean) (acc-specs : :list)) => :list
  (apply append
    (map (lambda (d)
           (map (lambda (sp)
                  (let ((v (c-ident (car sp))) (min-rows (cdr sp)))
                    (if (fx<= min-rows 1)
                      (gpu-dsl-stmt cuda? (set! ,v (fadd-rn ,v (warp-shfl-down ,v (u ,d)))))
                      (gpu-dsl-stmt cuda?
                        (when (> rows (u ,(fx- min-rows 1)))
                          (set! ,v (fadd-rn ,v (warp-shfl-down ,v (u ,d)))))))))
                acc-specs))
         '(16 8 4 2 1))))

(def (%emit-float4-fma (cuda? : :boolean) (acc : :symbol) (w-sym : :symbol) (v-sym : :symbol))
  (let ((a (c-ident acc)) (w (c-ident w-sym)) (v (c-ident v-sym)))
    (gpu-dsl-stmt cuda?
      (set! ,a (fma (field ,w w) (field ,v w)
                 (fma (field ,w z) (field ,v z)
                   (fma (field ,w y) (field ,v y)
                     (fma (field ,w x) (field ,v x) ,a))))))))

(def (%emit-top2-simd32-reduce (cuda? : :boolean)) => :list
  (map (lambda (d)
         (gpu-dsl-stmt cuda?
           (scope
             (decl float ob1   (warp-shfl-down b1   (u ,d)))
             (decl float ob2   (warp-shfl-down b2   (u ,d)))
             (decl uint  oi1   (warp-shfl-down i1   (u ,d)))
             (decl uint  ohas1 (warp-shfl-down has1 (u ,d)))
             (decl uint  ohas2 (warp-shfl-down has2 (u ,d)))
             (when (and (< (+ lane (u ,d)) (u 32)) (!= ohas1 (u 0)))
               (if (or (== has1 (u 0)) (> ob1 b1) (and (== ob1 b1) (< oi1 i1)))
                 ((decl float nb2 b1)
                  (decl uint  nh2 has1)
                  (when (and (!= ohas2 (u 0)) (or (== nh2 (u 0)) (> ob2 nb2)))
                    (set! nb2 ob2)
                    (set! nh2 (u 1)))
                  (set! b1 ob1)
                  (set! i1 oi1)
                  (set! has1 (u 1))
                  (set! b2 nb2)
                  (set! has2 nh2))
                 ((when (or (== has2 (u 0)) (> ob1 b2))
                    (set! b2 ob1)
                    (set! has2 (u 1)))))))))
       '(16 8 4 2 1)))

(def (%emit-u16x4-unpack-body (cuda? : :boolean)) => :list
  (if cuda?
    (gpu-dsl-stmts cuda?
      (decl float2 lo (call __half22float2
                        (call __halves2half2
                          (call __ushort_as_half (field wh x))
                          (call __ushort_as_half (field wh y)))))
      (decl float2 hi (call __half22float2
                        (call __halves2half2
                          (call __ushort_as_half (field wh z))
                          (call __ushort_as_half (field wh w)))))
      (return (vec4 (field lo x) (field lo y) (field hi x) (field hi y))))
    (gpu-dsl-stmts cuda?
      (return (call float4 (call-t as_type (half4) wh))))))

(def (build-resident-fp16-weights-cst (cuda? : :boolean := #f))
  (let ((cst
          (gpu-dsl-unit portable cuda?
            (struct CastF16Params (uint N) (uint pad))
            (struct GemmF16Params (uint N) (uint K) (uint M) (uint w_off))
            (struct GluF16Params  (uint N) (uint K) (uint M) (uint act_kind) (uint wg_off) (uint wu_off))
            (struct ArgmaxParams  (uint M) (uint V))
            (struct ArgmaxOut     (uint best_idx) (float best1) (float best2) (uint has2))

            (inline-fn float kont_glu_act_f16 ((float g) (float u) (uint ak))
              (when (== ak (u 1))
                (decl float g3 (* (* g g) g))
                (decl float t (call tanh (* (f 0.7978845608) (+ g (* (f 0.044715) g3)))))
                (return (* (* (* (f 0.5) g) (+ (f 1.0) t)) u)))
              (return (* (/ g (+ (f 1.0) (expf (neg g)))) u)))

            (inline-fn float4 kont_u16x4_to_f32x4 ((ushort4 wh))
              ,@(%emit-u16x4-unpack-body cuda?))

            (inline-fn ushort kont_u32_f32_to_f16_rne ((uint bits))
              (decl uint sign (bit-and (shr bits (u 16)) (u 32768)))
              (decl uint exp  (bit-and (shr bits (u 23)) (u 255)))
              (decl uint mant (bit-and bits (u 8388607)))
              (when (== exp (u 255))
                (when (!= mant (u 0)) (return (cast ushort (bit-or sign (u 32256)))))
                (return (cast ushort (bit-or sign (u 31744)))))
              (when (<= exp (u 112))
                (when (< exp (u 102)) (return (cast ushort sign)))
                (decl uint m_sub (bit-or mant (u 8388608)))
                (decl uint sh (- (u 126) exp))
                (decl uint half_bit (shl (u 1) (- sh (u 1))))
                (decl uint mask (- (shl (u 1) sh) (u 1)))
                (decl uint rem (bit-and m_sub mask))
                (decl uint q (shr m_sub sh))
                (when (or (> rem half_bit) (and (== rem half_bit) (!= (bit-and q (u 1)) (u 0))))
                  (set! q (+ q (u 1))))
                (return (cast ushort (bit-or sign q))))
              (decl uint hexp (- exp (u 112)))
              (decl uint r_mant (+ mant (+ (u 4095) (bit-and (shr mant (u 13)) (u 1)))))
              (when (!= (bit-and r_mant (u 8388608)) (u 0))
                (set! r_mant (u 0))
                (set! hexp (+ hexp (u 1))))
              (when (>= hexp (u 31))
                (return (cast ushort (bit-or sign (u 31744)))))
              (return (cast ushort (bit-or sign (bit-or (shl hexp (u 10)) (shr r_mant (u 13)))))))

            (kernel kont_res_cast_f32_to_f16
              (((device const uint*)     Src (buffer 0))
               ((device ushort*)         Dst (buffer 1))
               ((constant CastF16Params&) p  (buffer 2))
               (uint2 tid thread_position_in_threadgroup)
               (uint2 gid threadgroup_position_in_grid))
              (decl uint i (+ (* (field gid x) (u 128)) (field tid x)))
              (when (>= i (field p N)) (return))
              (set! (ref Dst i) (call kont_u32_f32_to_f16_rne (ref Src i))))

            (kernel kont_res_gemm_f16w_f32
              (((device const ushort*)    W (buffer 0))
               ((device const float*)     X (buffer 1))
               ((device float*)           Y (buffer 2))
               ((constant GemmF16Params&) p (buffer 3))
               (uint2 tid thread_position_in_threadgroup)
               (uint2 gid threadgroup_position_in_grid))
              (decl uint r  (+ (* (field gid x) (u 4)) (field tid y)))
              (decl uint p0 (* (field gid y) (u 4)))
              (when (or (>= r (field p N)) (>= p0 (field p M))) (return))
              (decl uint lane (field tid x))
              (decl uint rows (min2 (u 4) (- (field p M) p0)))
              (decl uint K    (field p K))
              (decl ulong wbase (+ (call ulong (field p w_off)) (* (call ulong r) (call ulong K))))
              (decl (device const ushort*) wr (+ W wbase))
              (decl float a0 (f 0.0)) (decl float a1 (f 0.0))
              (decl float a2 (f 0.0)) (decl float a3 (f 0.0))
              (if (and (== (bit-and K (u 3)) (u 0))
                       (== (bit-and (field p w_off) (u 3)) (u 0)))
                ((decl uint K4 (shr K (u 2)))
                 (decl (device const ushort4*) wr4 (cast (device const ushort4*) wr))
                 (decl (device const float4*)  x0  (cast (device const float4*) (+ X (* (call ulong p0) (call ulong K)))))
                 (decl (device const float4*)  x1  (?: (> rows (u 1)) (cast (device const float4*) (+ X (* (call ulong (+ p0 (u 1))) (call ulong K)))) x0))
                 (decl (device const float4*)  x2  (?: (> rows (u 2)) (cast (device const float4*) (+ X (* (call ulong (+ p0 (u 2))) (call ulong K)))) x0))
                 (decl (device const float4*)  x3  (?: (> rows (u 3)) (cast (device const float4*) (+ X (* (call ulong (+ p0 (u 3))) (call ulong K)))) x0))
                 (for (decl uint k4 lane) (< k4 K4) (+= k4 (u 32))
                   (decl float4 w  (call kont_u16x4_to_f32x4 (ref wr4 k4)))
                   (decl float4 v0 (ref x0 k4))
                   ,(%emit-float4-fma cuda? 'a0 'w 'v0)
                   (when (> rows (u 1)) (decl float4 v1 (ref x1 k4)) ,(%emit-float4-fma cuda? 'a1 'w 'v1))
                   (when (> rows (u 2)) (decl float4 v2 (ref x2 k4)) ,(%emit-float4-fma cuda? 'a2 'w 'v2))
                   (when (> rows (u 3)) (decl float4 v3 (ref x3 k4)) ,(%emit-float4-fma cuda? 'a3 'w 'v3))))
                ((for (decl uint k lane) (< k K) (+= k (u 32))
                   (decl float w (f16-bits-to-f32 (ref wr k)))
                   (set! a0 (fma w (ref X (+ (* (call ulong p0) (call ulong K)) (call ulong k))) a0))
                   (when (> rows (u 1)) (set! a1 (fma w (ref X (+ (* (call ulong (+ p0 (u 1))) (call ulong K)) (call ulong k))) a1)))
                   (when (> rows (u 2)) (set! a2 (fma w (ref X (+ (* (call ulong (+ p0 (u 2))) (call ulong K)) (call ulong k))) a2)))
                   (when (> rows (u 3)) (set! a3 (fma w (ref X (+ (* (call ulong (+ p0 (u 3))) (call ulong K)) (call ulong k))) a3))))))
              ,@(%emit-simd32-reduce cuda? '((a0 . 1) (a1 . 2) (a2 . 3) (a3 . 4)))
              (when (== lane (u 0))
                (set! (ref Y (+ (* (call ulong p0) (call ulong (field p N))) (call ulong r))) a0)
                (when (> rows (u 1)) (set! (ref Y (+ (* (call ulong (+ p0 (u 1))) (call ulong (field p N))) (call ulong r))) a1))
                (when (> rows (u 2)) (set! (ref Y (+ (* (call ulong (+ p0 (u 2))) (call ulong (field p N))) (call ulong r))) a2))
                (when (> rows (u 3)) (set! (ref Y (+ (* (call ulong (+ p0 (u 3))) (call ulong (field p N))) (call ulong r))) a3))))

            (kernel kont_res_fused_glu_act_f16w_f32
              (((device const ushort*)   Wg  (buffer 0))
               ((device const ushort*)   Wu  (buffer 1))
               ((device const float*)    X   (buffer 2))
               ((device float*)          Act (buffer 3))
               ((constant GluF16Params&) p   (buffer 4))
               (uint2 tid thread_position_in_threadgroup)
               (uint2 gid threadgroup_position_in_grid))
              (decl uint r  (+ (* (field gid x) (u 4)) (field tid y)))
              (decl uint p0 (* (field gid y) (u 4)))
              (when (or (>= r (field p N)) (>= p0 (field p M))) (return))
              (decl uint lane (field tid x))
              (decl uint rows (min2 (u 4) (- (field p M) p0)))
              (decl uint K    (field p K))
              (decl (device const ushort*) wgr (+ Wg (+ (call ulong (field p wg_off)) (* (call ulong r) (call ulong K)))))
              (decl (device const ushort*) wur (+ Wu (+ (call ulong (field p wu_off)) (* (call ulong r) (call ulong K)))))
              (decl float g0 (f 0.0)) (decl float g1 (f 0.0)) (decl float g2 (f 0.0)) (decl float g3 (f 0.0))
              (decl float u0 (f 0.0)) (decl float u1 (f 0.0)) (decl float u2 (f 0.0)) (decl float u3 (f 0.0))
              (if (and (== (bit-and K (u 3)) (u 0))
                       (== (bit-and (field p wg_off) (u 3)) (u 0))
                       (== (bit-and (field p wu_off) (u 3)) (u 0)))
                ((decl uint K4 (shr K (u 2)))
                 (decl (device const ushort4*) wg4 (cast (device const ushort4*) wgr))
                 (decl (device const ushort4*) wu4 (cast (device const ushort4*) wur))
                 (decl (device const float4*)  x0  (cast (device const float4*) (+ X (* (call ulong p0) (call ulong K)))))
                 (decl (device const float4*)  x1  (?: (> rows (u 1)) (cast (device const float4*) (+ X (* (call ulong (+ p0 (u 1))) (call ulong K)))) x0))
                 (decl (device const float4*)  x2  (?: (> rows (u 2)) (cast (device const float4*) (+ X (* (call ulong (+ p0 (u 2))) (call ulong K)))) x0))
                 (decl (device const float4*)  x3  (?: (> rows (u 3)) (cast (device const float4*) (+ X (* (call ulong (+ p0 (u 3))) (call ulong K)))) x0))
                 (for (decl uint k4 lane) (< k4 K4) (+= k4 (u 32))
                   (decl float4 wg (call kont_u16x4_to_f32x4 (ref wg4 k4)))
                   (decl float4 wu (call kont_u16x4_to_f32x4 (ref wu4 k4)))
                   (decl float4 v0 (ref x0 k4))
                   ,(%emit-float4-fma cuda? 'g0 'wg 'v0) ,(%emit-float4-fma cuda? 'u0 'wu 'v0)
                   (when (> rows (u 1)) (decl float4 v1 (ref x1 k4)) ,(%emit-float4-fma cuda? 'g1 'wg 'v1) ,(%emit-float4-fma cuda? 'u1 'wu 'v1))
                   (when (> rows (u 2)) (decl float4 v2 (ref x2 k4)) ,(%emit-float4-fma cuda? 'g2 'wg 'v2) ,(%emit-float4-fma cuda? 'u2 'wu 'v2))
                   (when (> rows (u 3)) (decl float4 v3 (ref x3 k4)) ,(%emit-float4-fma cuda? 'g3 'wg 'v3) ,(%emit-float4-fma cuda? 'u3 'wu 'v3))))
                ((for (decl uint k lane) (< k K) (+= k (u 32))
                   (decl float wg (f16-bits-to-f32 (ref wgr k)))
                   (decl float wu (f16-bits-to-f32 (ref wur k)))
                   (decl float v0 (ref X (+ (* (call ulong p0) (call ulong K)) (call ulong k))))
                   (set! g0 (fma wg v0 g0)) (set! u0 (fma wu v0 u0))
                   (when (> rows (u 1)) (decl float v1 (ref X (+ (* (call ulong (+ p0 (u 1))) (call ulong K)) (call ulong k)))) (set! g1 (fma wg v1 g1)) (set! u1 (fma wu v1 u1)))
                   (when (> rows (u 2)) (decl float v2 (ref X (+ (* (call ulong (+ p0 (u 2))) (call ulong K)) (call ulong k)))) (set! g2 (fma wg v2 g2)) (set! u2 (fma wu v2 u2)))
                   (when (> rows (u 3)) (decl float v3 (ref X (+ (* (call ulong (+ p0 (u 3))) (call ulong K)) (call ulong k)))) (set! g3 (fma wg v3 g3)) (set! u3 (fma wu v3 u3))))))
              ,@(%emit-simd32-reduce cuda?
                  '((g0 . 1) (u0 . 1) (g1 . 2) (u1 . 2) (g2 . 3) (u2 . 3) (g3 . 4) (u3 . 4)))
              (when (== lane (u 0))
                (set! (ref Act (+ (* (call ulong p0) (call ulong (field p N))) (call ulong r))) (call kont_glu_act_f16 g0 u0 (field p act_kind)))
                (when (> rows (u 1)) (set! (ref Act (+ (* (call ulong (+ p0 (u 1))) (call ulong (field p N))) (call ulong r))) (call kont_glu_act_f16 g1 u1 (field p act_kind))))
                (when (> rows (u 2)) (set! (ref Act (+ (* (call ulong (+ p0 (u 2))) (call ulong (field p N))) (call ulong r))) (call kont_glu_act_f16 g2 u2 (field p act_kind))))
                (when (> rows (u 3)) (set! (ref Act (+ (* (call ulong (+ p0 (u 3))) (call ulong (field p N))) (call ulong r))) (call kont_glu_act_f16 g3 u3 (field p act_kind))))))

            (kernel kont_res_argmax_top2_f32
              (((device const float*)    L   (buffer 0))
               ((device ArgmaxOut*)      Out (buffer 1))
               ((constant ArgmaxParams&) p   (buffer 2))
               (uint2 tid thread_position_in_threadgroup)
               (uint2 gid threadgroup_position_in_grid))
              (decl uint row  (field gid x))
              (decl uint lane (field tid x))
              (when (>= row (field p M)) (return))
              (decl uint V (field p V))
              (decl (device const float*) lr (+ L (* (call ulong row) (call ulong V))))
              (decl float b1 (f 0.0))
              (decl float b2 (f 0.0))
              (decl uint  i1 (u 0))
              (decl uint  has1 (u 0))
              (decl uint  has2 (u 0))
              (decl uint V4 (shr V (u 2)))
              (decl (device const float4*) lr4 (cast (device const float4*) lr))
              (for (decl uint k4 lane) (< k4 V4) (+= k4 (u 32))
                (decl float4 vv (ref lr4 k4))
                (decl uint base (shl k4 (u 2)))
                ,@(map (lambda (slot off)
                         (gpu-dsl-stmt cuda?
                           (scope
                             (decl float v (field vv ,slot))
                             (decl uint  j (+ base (u ,off)))
                             (when (== (- v v) (f 0.0))
                               (if (or (== has1 (u 0)) (> v b1) (and (== v b1) (< j i1)))
                                 ((when (!= has1 (u 0)) (set! b2 b1) (set! has2 (u 1)))
                                  (set! b1 v) (set! i1 j) (set! has1 (u 1)))
                                 ((when (or (== has2 (u 0)) (> v b2))
                                    (set! b2 v) (set! has2 (u 1)))))))))
                       '(x y z w) '(0 1 2 3)))
              (for (decl uint j (+ (shl V4 (u 2)) lane)) (< j V) (+= j (u 32))
                (decl float v (ref lr j))
                (when (== (- v v) (f 0.0))
                  (if (or (== has1 (u 0)) (> v b1) (and (== v b1) (< j i1)))
                    ((when (!= has1 (u 0)) (set! b2 b1) (set! has2 (u 1)))
                     (set! b1 v) (set! i1 j) (set! has1 (u 1)))
                    ((when (or (== has2 (u 0)) (> v b2))
                       (set! b2 v) (set! has2 (u 1)))))))
              ,@(%emit-top2-simd32-reduce cuda?)
              (when (== lane (u 0))
                (set! (field (ref Out row) best_idx) (?: (!= has1 (u 0)) i1 (u 0)))
                (set! (field (ref Out row) best1)    b1)
                (set! (field (ref Out row) best2)    b2)
                (set! (field (ref Out row) has2)     has2))))))
    (c-tree-validate! cst)
    (let ((viols (c-tree-audit-0ulp-report cst)))
      (unless (null? viols)
        (error "Resident FP16-Weight/Argmax GPU-DSL CST failed Audit0ULP structural check" viols)))
    cst))

(def (render-resident-fp16-weights-source (cuda? : :boolean := #f)) => :string
  (c-tree->string (build-resident-fp16-weights-cst cuda?)))
