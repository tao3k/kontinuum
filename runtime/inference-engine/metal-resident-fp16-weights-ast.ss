;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic Scheme GPU-DSL AST Synthesizer for `FP16` (`ushort4 -> float4`)
;;; Resident Weight Bandwidth Compression (`runtime/inference-engine/metal-resident-fp16-weights-ast.ss`,
;;; `DKF-3`).
;;;
;;; Strictly ZERO raw `(string-append ...)` shader strings: lowers declarative
;;; `gpu-dsl-unit` S-expression ASTs through Kontinuum's unified
;;; `compiler/abi/c/tree.ss` CST + `c-tree-validate!` + `c-tree-audit-0ulp-report`
;;; (`Audit0ULP` clean, `0` FP16 accumulators, `0` static SRAM) into Metal MSL
;;; (`cuda? = #f`) or CUDA (`cuda? = #t`).
;;;
;;; Kernels synthesized (`lib_slot = 2`):
;;;   1. `kont_res_cast_f32_to_f16`: Bit-exact IEEE-754 RNE `uint32 -> uint16` GPU weight quantization
;;;   2. `kont_res_gemm_f16w_f32`: `ushort4` coalesced `2x`-bandwidth GEMM/GEMV with FP32 accumulators
;;;   3. `kont_res_fused_glu_act_f16w_f32`: `ushort4` coalesced fused Gate+Up+SwiGLU/GeGLU (FP32 accum)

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

(def (%emit-w4-fma (cuda? : :boolean) (acc : :symbol) (wx : :symbol) (wy : :symbol)
                   (wz : :symbol) (ww : :symbol) (v-sym : :symbol))
  (let ((a (c-ident acc)) (x (c-ident wx)) (y (c-ident wy))
        (z (c-ident wz)) (w (c-ident ww)) (v (c-ident v-sym)))
    (gpu-dsl-stmt cuda?
      (set! ,a (fma ,w (field ,v w)
                 (fma ,z (field ,v z)
                   (fma ,y (field ,v y)
                     (fma ,x (field ,v x) ,a))))))))

(def (build-resident-fp16-weights-cst (cuda? : :boolean := #f))
  (let ((cst
          (gpu-dsl-unit portable cuda?
            (struct CastF16Params (uint N) (uint pad))
            (struct GemmF16Params (uint N) (uint K) (uint M) (uint w_off))
            (struct GluF16Params  (uint N) (uint K) (uint M) (uint act_kind) (uint wg_off) (uint wu_off))

            (inline-fn float kont_glu_act_f16 ((float g) (float u) (uint ak))
              (when (== ak (u 1))
                (decl float g3 (* (* g g) g))
                (decl float t (call tanh (* (f 0.7978845608) (+ g (* (f 0.044715) g3)))))
                (return (* (* (* (f 0.5) g) (+ (f 1.0) t)) u)))
              (return (* (/ g (+ (f 1.0) (expf (neg g)))) u)))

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
                   (decl ushort4 wh (ref wr4 k4))
                   (decl float wx (f16-bits-to-f32 (field wh x)))
                   (decl float wy (f16-bits-to-f32 (field wh y)))
                   (decl float wz (f16-bits-to-f32 (field wh z)))
                   (decl float ww (f16-bits-to-f32 (field wh w)))
                   (decl float4 v0 (ref x0 k4))
                   ,(%emit-w4-fma cuda? 'a0 'wx 'wy 'wz 'ww 'v0)
                   (when (> rows (u 1)) (decl float4 v1 (ref x1 k4)) ,(%emit-w4-fma cuda? 'a1 'wx 'wy 'wz 'ww 'v1))
                   (when (> rows (u 2)) (decl float4 v2 (ref x2 k4)) ,(%emit-w4-fma cuda? 'a2 'wx 'wy 'wz 'ww 'v2))
                   (when (> rows (u 3)) (decl float4 v3 (ref x3 k4)) ,(%emit-w4-fma cuda? 'a3 'wx 'wy 'wz 'ww 'v3))))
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
                   (decl ushort4 wgh (ref wg4 k4)) (decl ushort4 wuh (ref wu4 k4))
                   (decl float gx (f16-bits-to-f32 (field wgh x))) (decl float gy (f16-bits-to-f32 (field wgh y)))
                   (decl float gz (f16-bits-to-f32 (field wgh z))) (decl float gw (f16-bits-to-f32 (field wgh w)))
                   (decl float ux (f16-bits-to-f32 (field wuh x))) (decl float uy (f16-bits-to-f32 (field wuh y)))
                   (decl float uz (f16-bits-to-f32 (field wuh z))) (decl float uw (f16-bits-to-f32 (field wuh w)))
                   (decl float4 v0 (ref x0 k4))
                   ,(%emit-w4-fma cuda? 'g0 'gx 'gy 'gz 'gw 'v0) ,(%emit-w4-fma cuda? 'u0 'ux 'uy 'uz 'uw 'v0)
                   (when (> rows (u 1)) (decl float4 v1 (ref x1 k4)) ,(%emit-w4-fma cuda? 'g1 'gx 'gy 'gz 'gw 'v1) ,(%emit-w4-fma cuda? 'u1 'ux 'uy 'uz 'uw 'v1))
                   (when (> rows (u 2)) (decl float4 v2 (ref x2 k4)) ,(%emit-w4-fma cuda? 'g2 'gx 'gy 'gz 'gw 'v2) ,(%emit-w4-fma cuda? 'u2 'ux 'uy 'uz 'uw 'v2))
                   (when (> rows (u 3)) (decl float4 v3 (ref x3 k4)) ,(%emit-w4-fma cuda? 'g3 'gx 'gy 'gz 'gw 'v3) ,(%emit-w4-fma cuda? 'u3 'ux 'uy 'uz 'uw 'v3))))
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
                (when (> rows (u 3)) (set! (ref Act (+ (* (call ulong (+ p0 (u 3))) (call ulong (field p N))) (call ulong r))) (call kont_glu_act_f16 g3 u3 (field p act_kind)))))))))
    (c-tree-validate! cst)
    (let ((viols (c-tree-audit-0ulp-report cst)))
      (unless (null? viols)
        (error "Resident FP16-Weight GPU-DSL CST failed Audit0ULP structural check" viols)))
    cst))

(def (render-resident-fp16-weights-source (cuda? : :boolean := #f)) => :string
  (c-tree->string (build-resident-fp16-weights-cst cuda?)))
