;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic Scheme GPU-DSL AST Synthesizer for Resident Metal/CUDA UMA
;;; Dataplane & Super-Block Kernels (`runtime/inference-engine/metal-resident-kernels-ast.ss`).
;;;
;;; Strictly ZERO raw `(string-append ...)` shader strings: lowers declarative
;;; `gpu-dsl-unit` S-expression ASTs directly through Kontinuum's unified
;;; `compiler/abi/c/tree.ss` CST + `c-tree-validate!` + `c-tree-audit-0ulp-report`
;;; (`Audit0ULP` clean) into Metal MSL (`cuda? = #f`) or CUDA (`cuda? = #t`).
;;;
;;; Kernels synthesized:
;;;   1. `kont_res_gemm_f32`: `float4` coalesced fixed-32-lane SIMD-group GEMM/GEMV (`4x` weight reuse)
;;;   2. `kont_res_fused_glu_act_f32`: `float4` fused `Gate + Up + SwiGLU/GeGLU` (`0` intermediate host xfer)
;;;   3. `kont_res_rmsnorm_f32`: `float4` fixed-32-lane `warp-shfl-down` + `warp-bcast` RMSNorm (in-place safe)
;;;   4. `kont_res_resadd_f32`: `0-ULP` elementwise residual accumulation `X += Delta`
;;;   5. `kont_res_softcap_f32`: `0-ULP` elementwise logit softcap `cap * tanh(L / cap)`

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/compiler/abi/c-ast)

(export build-resident-uma-kernels-cst
        render-resident-uma-kernels-source)

(declare (block) (standard-bindings) (extended-bindings))

;; Scheme combinator: emit deterministic 5-step butterfly `warp-shfl-down`
;; reduction across `'(16 8 4 2 1)` for a list of accumulator identifiers.
(def (%emit-fixed-simd32-reduce (cuda? : :boolean) (acc-specs : :list)) => :list
  (apply append
    (map (lambda (d)
           (map (lambda (sp)
                  (let ((v (c-ident (car sp)))
                        (min-rows (cdr sp)))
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

(def (build-resident-uma-kernels-cst (cuda? : :boolean := #f))
  (let ((cst
          (gpu-dsl-unit portable cuda?
            (struct GemmParams (uint N) (uint K) (uint M) (uint w_off))
            (struct GluParams  (uint N) (uint K) (uint M) (uint act_kind) (uint wg_off) (uint wu_off))
            (struct RmsParams  (uint M) (uint D) (float eps))
            (struct VecParams  (uint N) (float scalar))

            (inline-fn float kont_glu_act ((float g) (float u) (uint ak))
              (when (== ak (u 1))
                (decl float g3 (* (* g g) g))
                (decl float t (call tanh (* (f 0.7978845608) (+ g (* (f 0.044715) g3)))))
                (return (* (* (* (f 0.5) g) (+ (f 1.0) t)) u)))
              (return (* (/ g (+ (f 1.0) (expf (neg g)))) u)))

            (kernel kont_res_gemm_f32
              (((device const float*)  W (buffer 0))
               ((device const float*)  X (buffer 1))
               ((device float*)        Y (buffer 2))
               ((constant GemmParams&) p (buffer 3))
               (uint2 tid thread_position_in_threadgroup)
               (uint2 gid threadgroup_position_in_grid))
              (decl uint r  (+ (* (field gid x) (u 4)) (field tid y)))
              (decl uint p0 (* (field gid y) (u 4)))
              (when (or (>= r (field p N)) (>= p0 (field p M))) (return))
              (decl uint lane (field tid x))
              (decl uint rows (min2 (u 4) (- (field p M) p0)))
              (decl uint K    (field p K))
              (decl ulong wbase (+ (call ulong (field p w_off)) (* (call ulong r) (call ulong K))))
              (decl (device const float*) wr (+ W wbase))
              (decl float a0 (f 0.0)) (decl float a1 (f 0.0))
              (decl float a2 (f 0.0)) (decl float a3 (f 0.0))
              (if (and (== (bit-and K (u 3)) (u 0))
                       (== (bit-and (field p w_off) (u 3)) (u 0)))
                ((decl uint K4 (shr K (u 2)))
                 (decl (device const float4*) wr4 (cast (device const float4*) wr))
                 (decl (device const float4*) x0  (cast (device const float4*) (+ X (* (call ulong p0) (call ulong K)))))
                 (decl (device const float4*) x1  (?: (> rows (u 1)) (cast (device const float4*) (+ X (* (call ulong (+ p0 (u 1))) (call ulong K)))) x0))
                 (decl (device const float4*) x2  (?: (> rows (u 2)) (cast (device const float4*) (+ X (* (call ulong (+ p0 (u 2))) (call ulong K)))) x0))
                 (decl (device const float4*) x3  (?: (> rows (u 3)) (cast (device const float4*) (+ X (* (call ulong (+ p0 (u 3))) (call ulong K)))) x0))
                 (for (decl uint k4 lane) (< k4 K4) (+= k4 (u 32))
                   (decl float4 w  (ref wr4 k4))
                   (decl float4 v0 (ref x0 k4))
                   ,(%emit-float4-fma cuda? 'a0 'w 'v0)
                   (when (> rows (u 1)) (decl float4 v1 (ref x1 k4)) ,(%emit-float4-fma cuda? 'a1 'w 'v1))
                   (when (> rows (u 2)) (decl float4 v2 (ref x2 k4)) ,(%emit-float4-fma cuda? 'a2 'w 'v2))
                   (when (> rows (u 3)) (decl float4 v3 (ref x3 k4)) ,(%emit-float4-fma cuda? 'a3 'w 'v3))))
                ((for (decl uint k lane) (< k K) (+= k (u 32))
                   (decl float w (ref wr k))
                   (set! a0 (fma w (ref X (+ (* (call ulong p0) (call ulong K)) (call ulong k))) a0))
                   (when (> rows (u 1)) (set! a1 (fma w (ref X (+ (* (call ulong (+ p0 (u 1))) (call ulong K)) (call ulong k))) a1)))
                   (when (> rows (u 2)) (set! a2 (fma w (ref X (+ (* (call ulong (+ p0 (u 2))) (call ulong K)) (call ulong k))) a2)))
                   (when (> rows (u 3)) (set! a3 (fma w (ref X (+ (* (call ulong (+ p0 (u 3))) (call ulong K)) (call ulong k))) a3))))))
              ,@(%emit-fixed-simd32-reduce cuda? '((a0 . 1) (a1 . 2) (a2 . 3) (a3 . 4)))
              (when (== lane (u 0))
                (set! (ref Y (+ (* (call ulong p0) (call ulong (field p N))) (call ulong r))) a0)
                (when (> rows (u 1)) (set! (ref Y (+ (* (call ulong (+ p0 (u 1))) (call ulong (field p N))) (call ulong r))) a1))
                (when (> rows (u 2)) (set! (ref Y (+ (* (call ulong (+ p0 (u 2))) (call ulong (field p N))) (call ulong r))) a2))
                (when (> rows (u 3)) (set! (ref Y (+ (* (call ulong (+ p0 (u 3))) (call ulong (field p N))) (call ulong r))) a3))))

            (kernel kont_res_fused_glu_act_f32
              (((device const float*)  Wg  (buffer 0))
               ((device const float*)  Wu  (buffer 1))
               ((device const float*)  X   (buffer 2))
               ((device float*)        Act (buffer 3))
               ((constant GluParams&)  p   (buffer 4))
               (uint2 tid thread_position_in_threadgroup)
               (uint2 gid threadgroup_position_in_grid))
              (decl uint r  (+ (* (field gid x) (u 4)) (field tid y)))
              (decl uint p0 (* (field gid y) (u 4)))
              (when (or (>= r (field p N)) (>= p0 (field p M))) (return))
              (decl uint lane (field tid x))
              (decl uint rows (min2 (u 4) (- (field p M) p0)))
              (decl uint K    (field p K))
              (decl (device const float*) wgr (+ Wg (+ (call ulong (field p wg_off)) (* (call ulong r) (call ulong K)))))
              (decl (device const float*) wur (+ Wu (+ (call ulong (field p wu_off)) (* (call ulong r) (call ulong K)))))
              (decl float g0 (f 0.0)) (decl float g1 (f 0.0)) (decl float g2 (f 0.0)) (decl float g3 (f 0.0))
              (decl float u0 (f 0.0)) (decl float u1 (f 0.0)) (decl float u2 (f 0.0)) (decl float u3 (f 0.0))
              (if (and (== (bit-and K (u 3)) (u 0))
                       (== (bit-and (field p wg_off) (u 3)) (u 0))
                       (== (bit-and (field p wu_off) (u 3)) (u 0)))
                ((decl uint K4 (shr K (u 2)))
                 (decl (device const float4*) wg4 (cast (device const float4*) wgr))
                 (decl (device const float4*) wu4 (cast (device const float4*) wur))
                 (decl (device const float4*) x0  (cast (device const float4*) (+ X (* (call ulong p0) (call ulong K)))))
                 (decl (device const float4*) x1  (?: (> rows (u 1)) (cast (device const float4*) (+ X (* (call ulong (+ p0 (u 1))) (call ulong K)))) x0))
                 (decl (device const float4*) x2  (?: (> rows (u 2)) (cast (device const float4*) (+ X (* (call ulong (+ p0 (u 2))) (call ulong K)))) x0))
                 (decl (device const float4*) x3  (?: (> rows (u 3)) (cast (device const float4*) (+ X (* (call ulong (+ p0 (u 3))) (call ulong K)))) x0))
                 (for (decl uint k4 lane) (< k4 K4) (+= k4 (u 32))
                   (decl float4 wg (ref wg4 k4)) (decl float4 wu (ref wu4 k4))
                   (decl float4 v0 (ref x0 k4))
                   ,(%emit-float4-fma cuda? 'g0 'wg 'v0) ,(%emit-float4-fma cuda? 'u0 'wu 'v0)
                   (when (> rows (u 1)) (decl float4 v1 (ref x1 k4)) ,(%emit-float4-fma cuda? 'g1 'wg 'v1) ,(%emit-float4-fma cuda? 'u1 'wu 'v1))
                   (when (> rows (u 2)) (decl float4 v2 (ref x2 k4)) ,(%emit-float4-fma cuda? 'g2 'wg 'v2) ,(%emit-float4-fma cuda? 'u2 'wu 'v2))
                   (when (> rows (u 3)) (decl float4 v3 (ref x3 k4)) ,(%emit-float4-fma cuda? 'g3 'wg 'v3) ,(%emit-float4-fma cuda? 'u3 'wu 'v3))))
                ((for (decl uint k lane) (< k K) (+= k (u 32))
                   (decl float wg (ref wgr k)) (decl float wu (ref wur k))
                   (decl float v0 (ref X (+ (* (call ulong p0) (call ulong K)) (call ulong k))))
                   (set! g0 (fma wg v0 g0)) (set! u0 (fma wu v0 u0))
                   (when (> rows (u 1)) (decl float v1 (ref X (+ (* (call ulong (+ p0 (u 1))) (call ulong K)) (call ulong k)))) (set! g1 (fma wg v1 g1)) (set! u1 (fma wu v1 u1)))
                   (when (> rows (u 2)) (decl float v2 (ref X (+ (* (call ulong (+ p0 (u 2))) (call ulong K)) (call ulong k)))) (set! g2 (fma wg v2 g2)) (set! u2 (fma wu v2 u2)))
                   (when (> rows (u 3)) (decl float v3 (ref X (+ (* (call ulong (+ p0 (u 3))) (call ulong K)) (call ulong k)))) (set! g3 (fma wg v3 g3)) (set! u3 (fma wu v3 u3))))))
              ,@(%emit-fixed-simd32-reduce cuda?
                  '((g0 . 1) (u0 . 1) (g1 . 2) (u1 . 2) (g2 . 3) (u2 . 3) (g3 . 4) (u3 . 4)))
              (when (== lane (u 0))
                (set! (ref Act (+ (* (call ulong p0) (call ulong (field p N))) (call ulong r))) (call kont_glu_act g0 u0 (field p act_kind)))
                (when (> rows (u 1)) (set! (ref Act (+ (* (call ulong (+ p0 (u 1))) (call ulong (field p N))) (call ulong r))) (call kont_glu_act g1 u1 (field p act_kind))))
                (when (> rows (u 2)) (set! (ref Act (+ (* (call ulong (+ p0 (u 2))) (call ulong (field p N))) (call ulong r))) (call kont_glu_act g2 u2 (field p act_kind))))
                (when (> rows (u 3)) (set! (ref Act (+ (* (call ulong (+ p0 (u 3))) (call ulong (field p N))) (call ulong r))) (call kont_glu_act g3 u3 (field p act_kind))))))

            (kernel kont_res_rmsnorm_f32
              (((device const float*) X (buffer 0))
               ((device const float*) W (buffer 1))
               ((device float*)       Y (buffer 2))
               ((constant RmsParams&) p (buffer 3))
               (uint2 tid thread_position_in_threadgroup)
               (uint2 gid threadgroup_position_in_grid))
              (decl uint row  (field gid x))
              (decl uint lane (field tid x))
              (when (>= row (field p M)) (return))
              (decl uint D (field p D))
              (decl ulong base (* (call ulong row) (call ulong D)))
              (decl (device const float*) xr (+ X base))
              (decl (device float*) yr (+ Y base))
              (decl float ss (f 0.0))
              (if (== (bit-and D (u 3)) (u 0))
                ((decl uint D4 (shr D (u 2)))
                 (decl (device const float4*) x4 (cast (device const float4*) xr))
                 (for (decl uint k4 lane) (< k4 D4) (+= k4 (u 32))
                   (decl float4 v (ref x4 k4))
                   ,(%emit-float4-fma cuda? 'ss 'v 'v)))
                ((for (decl uint k lane) (< k D) (+= k (u 32))
                   (decl float v (ref xr k))
                   (set! ss (fma v v ss)))))
              ,@(%emit-fixed-simd32-reduce cuda? '((ss . 1)))
              (decl float total_ss (warp-bcast ss (u 0)))
              (decl float inv (rsqrt (fadd-rn (/ total_ss (cast float D)) (field p eps))))
              (if (== (bit-and D (u 3)) (u 0))
                ((decl uint D4 (shr D (u 2)))
                 (decl (device const float4*) x4 (cast (device const float4*) xr))
                 (decl (device const float4*) w4 (cast (device const float4*) W))
                 (decl (device float4*)       y4 (cast (device float4*) yr))
                 (for (decl uint k4 lane) (< k4 D4) (+= k4 (u 32))
                   (decl float4 v (ref x4 k4))
                   (decl float4 w (ref w4 k4))
                   (set! (ref y4 k4)
                     (vec4 (* (* (field v x) inv) (field w x))
                           (* (* (field v y) inv) (field w y))
                           (* (* (field v z) inv) (field w z))
                           (* (* (field v w) inv) (field w w))))))
                ((for (decl uint k lane) (< k D) (+= k (u 32))
                   (set! (ref yr k) (* (* (ref xr k) inv) (ref W k)))))))

            (kernel kont_res_resadd_f32
              (((device float*)       X (buffer 0))
               ((device const float*) D (buffer 1))
               ((constant VecParams&) p (buffer 2))
               (uint2 tid thread_position_in_threadgroup)
               (uint2 gid threadgroup_position_in_grid))
              (decl uint i (+ (* (field gid x) (u 128)) (field tid x)))
              (when (>= i (field p N)) (return))
              (set! (ref X i) (fadd-rn (ref X i) (ref D i))))

            (kernel kont_res_softcap_f32
              (((device float*)       L (buffer 0))
               ((constant VecParams&) p (buffer 1))
               (uint2 tid thread_position_in_threadgroup)
               (uint2 gid threadgroup_position_in_grid))
              (decl uint i (+ (* (field gid x) (u 128)) (field tid x)))
              (when (>= i (field p N)) (return))
              (decl float cap (field p scalar))
              (set! (ref L i) (* cap (call tanh (/ (ref L i) cap))))))))
    (c-tree-validate! cst)
    (let ((viols (c-tree-audit-0ulp-report cst)))
      (unless (null? viols)
        (error "Resident UMA GPU-DSL CST failed Audit0ULP structural check" viols)))
    cst))

(def (render-resident-uma-kernels-source (cuda? : :boolean := #f)) => :string
  (c-tree->string (build-resident-uma-kernels-cst cuda?)))
