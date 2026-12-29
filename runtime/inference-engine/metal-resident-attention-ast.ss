;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic Scheme GPU-DSL AST Synthesizer for Whole-Model `1-CB` GPU-Resident
;;; Attention Kernels (`runtime/inference-engine/metal-resident-attention-ast.ss`).
;;;
;;; Strictly ZERO raw `(string-append ...)` shader strings: lowers declarative
;;; `gpu-dsl-unit` S-expression ASTs through Kontinuum's unified
;;; `compiler/abi/c/tree.ss` CST + `c-tree-validate!` + `c-tree-audit-0ulp-report`
;;; (`Audit0ULP` clean) into Metal MSL (`cuda? = #f`) or CUDA (`cuda? = #t`).
;;;
;;; Kernels synthesized:
;;;   1. `kont_res_qk_norm_rope_kv_append_f32`:
;;;      Fixed-32-lane QK-Norm + V-Norm + NeoX half-split RoPE + direct GPU KV append
;;;      (`k_eq_v` safe, read-only K/V inputs, in-place Q, 0 shared memory).
;;;   2. `kont_res_online_sdpa_f32`:
;;;      Fixed-32-lane register-tiled (`hd <= 512`) `0-ULP` batch-invariant Online-Softmax
;;;      GQA SDPA with causal masking, optional sliding window, and optional logit softcap
;;;      (`0` shared memory, exact `M`-independent floating-point reduction topology).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/compiler/abi/c-ast)

(export build-resident-attention-kernels-cst
        render-resident-attention-kernels-source)

(declare (block) (standard-bindings) (extended-bindings))

(def (%emit-simd32-sum (cuda? : :boolean) (acc : :symbol)) => :list
  (let ((v (c-ident acc)))
    (map (lambda (d)
           (gpu-dsl-stmt cuda? (set! ,v (fadd-rn ,v (warp-shfl-down ,v (u ,d))))))
         '(16 8 4 2 1))))

(def (build-resident-attention-kernels-cst (cuda? : :boolean := #f))
  (let ((cst
          (gpu-dsl-unit portable cuda?
            (struct AttnPrepParams
              (uint nh) (uint nkv) (uint hd) (uint qdim) (uint kvdim)
              (uint row_off) (uint m_sub) (uint pos0) (uint kv_layer_off)
              (uint flags) (float eps) (float rope_theta))

            (struct SdpaParams
              (uint nh) (uint nkv) (uint hd) (uint qdim) (uint kvdim)
              (uint row_off) (uint m_sub) (uint pos0) (uint kv_layer_off)
              (uint sw) (float scale) (float acap))

            (kernel kont_res_qk_norm_rope_kv_append_f32
              (((device float*)              Q       (buffer 0))
               ((device const float*)        K       (buffer 1))
               ((device const float*)        V       (buffer 2))
               ((device const float*)        QN      (buffer 3))
               ((device const float*)        KN      (buffer 4))
               ((device const float*)        VN      (buffer 5))
               ((device float*)              K_cache (buffer 6))
               ((device float*)              V_cache (buffer 7))
               ((constant AttnPrepParams&)   p       (buffer 8))
               (uint2 tid thread_position_in_threadgroup)
               (uint2 gid threadgroup_position_in_grid))
              (decl uint h_idx (field gid x))
              (decl uint dp    (field gid y))
              (decl uint lane  (field tid x))
              (decl uint nh    (field p nh))
              (decl uint nkv   (field p nkv))
              (when (or (>= h_idx (+ nh nkv)) (>= dp (field p m_sub))) (return))
              (decl uint hd    (field p hd))
              (decl uint half_hd (shr hd (u 1)))
              (decl uint row   (+ (field p row_off) dp))
              (decl uint pos   (+ (field p pos0) dp))
              (decl uint flags (field p flags))
              (decl float fpos (cast float pos))
              (decl float fhd  (cast float hd))
              (if (< h_idx nh)
                ((decl ulong q_base (+ (* (call ulong row) (call ulong (field p qdim)))
                                       (* (call ulong h_idx) (call ulong hd))))
                 (decl (device float*) qh (+ Q q_base))
                 (when (!= (bit-and flags (u 1)) (u 0))
                   (decl float ss (f 0.0))
                   (for (decl uint k lane) (< k hd) (+= k (u 32))
                     (decl float v (ref qh k))
                     (set! ss (fma v v ss)))
                   ,@(%emit-simd32-sum cuda? 'ss)
                   (decl float inv_q (rsqrt (fadd-rn (/ (warp-bcast ss (u 0)) fhd) (field p eps))))
                   (for (decl uint k lane) (< k hd) (+= k (u 32))
                     (set! (ref qh k) (* (* (ref qh k) inv_q) (ref QN k)))))
                 (for (decl uint i lane) (< i half_hd) (+= i (u 32))
                   (decl float freq (/ (f 1.0) (call pow (field p rope_theta) (/ (cast float (shl i (u 1))) fhd))))
                   (decl float ang  (* fpos freq))
                   (decl float c    (call cos ang))
                   (decl float s    (call sin ang))
                   (decl float x0   (ref qh i))
                   (decl float x1   (ref qh (+ i half_hd)))
                   (set! (ref qh i) (- (* x0 c) (* x1 s)))
                   (set! (ref qh (+ i half_hd)) (+ (* x0 s) (* x1 c)))))
                ((decl uint kh (- h_idx nh))
                 (decl ulong src_off (+ (* (call ulong row) (call ulong (field p kvdim)))
                                        (* (call ulong kh) (call ulong hd))))
                 (decl (device const float*) kh_ptr (+ K src_off))
                 (decl (device const float*) vh_ptr (?: (!= (bit-and flags (u 8)) (u 0)) kh_ptr (+ V src_off)))
                 (decl ulong dst_off (+ (call ulong (field p kv_layer_off))
                                        (+ (* (call ulong pos) (call ulong (field p kvdim)))
                                           (* (call ulong kh) (call ulong hd)))))
                 (decl (device float*) kc (+ K_cache dst_off))
                 (decl (device float*) vc (+ V_cache dst_off))
                 ;; V path first (reads `vh_ptr`, never aliases `kc` or `vc`).
                 (if (!= (bit-and flags (u 4)) (u 0))
                   ((decl float ssv (f 0.0))
                    (for (decl uint k lane) (< k hd) (+= k (u 32))
                      (decl float v (ref vh_ptr k))
                      (set! ssv (fma v v ssv)))
                    ,@(%emit-simd32-sum cuda? 'ssv)
                    (decl float inv_v (rsqrt (fadd-rn (/ (warp-bcast ssv (u 0)) fhd) (field p eps))))
                    (for (decl uint k lane) (< k hd) (+= k (u 32))
                      (set! (ref vc k) (* (* (ref vh_ptr k) inv_v) (ref VN k)))))
                   ((for (decl uint k lane) (< k hd) (+= k (u 32))
                      (set! (ref vc k) (ref vh_ptr k)))))
                 ;; K path: optional K-Norm fused with NeoX RoPE directly into `K_cache`.
                 (decl float inv_k (f 1.0))
                 (when (!= (bit-and flags (u 2)) (u 0))
                   (decl float ssk (f 0.0))
                   (for (decl uint k lane) (< k hd) (+= k (u 32))
                     (decl float v (ref kh_ptr k))
                     (set! ssk (fma v v ssk)))
                   ,@(%emit-simd32-sum cuda? 'ssk)
                   (set! inv_k (rsqrt (fadd-rn (/ (warp-bcast ssk (u 0)) fhd) (field p eps)))))
                 (for (decl uint i lane) (< i half_hd) (+= i (u 32))
                   (decl float x0 (?: (!= (bit-and flags (u 2)) (u 0))
                                      (* (* (ref kh_ptr i) inv_k) (ref KN i))
                                      (ref kh_ptr i)))
                   (decl float x1 (?: (!= (bit-and flags (u 2)) (u 0))
                                      (* (* (ref kh_ptr (+ i half_hd)) inv_k) (ref KN (+ i half_hd)))
                                      (ref kh_ptr (+ i half_hd))))
                   (decl float freq (/ (f 1.0) (call pow (field p rope_theta) (/ (cast float (shl i (u 1))) fhd))))
                   (decl float ang  (* fpos freq))
                   (decl float c    (call cos ang))
                   (decl float s    (call sin ang))
                   (set! (ref kc i) (- (* x0 c) (* x1 s)))
                   (set! (ref kc (+ i half_hd)) (+ (* x0 s) (* x1 c)))))))

            (kernel kont_res_online_sdpa_f32
              (((device const float*)  Q       (buffer 0))
               ((device const float*)  K_cache (buffer 1))
               ((device const float*)  V_cache (buffer 2))
               ((device float*)        AO      (buffer 3))
               ((constant SdpaParams&) p       (buffer 4))
               (uint2 tid thread_position_in_threadgroup)
               (uint2 gid threadgroup_position_in_grid))
              (decl uint h    (field gid x))
              (decl uint dp   (field gid y))
              (decl uint lane (field tid x))
              (when (or (>= h (field p nh)) (>= dp (field p m_sub))) (return))
              (decl uint hd    (field p hd))
              (decl uint row   (+ (field p row_off) dp))
              (decl uint pos   (+ (field p pos0) dp))
              (decl uint grp   (/ (field p nh) (field p nkv)))
              (decl uint kvh   (/ h grp))
              (decl uint sw    (field p sw))
              (decl uint t_lo  (?: (and (> sw (u 0)) (>= pos sw)) (+ (- pos sw) (u 1)) (u 0)))
              (decl uint n_el  (shr (+ hd (u 31)) (u 5)))
              (when (> n_el (u 16)) (set! n_el (u 16)))
              (decl ulong q_base (+ (* (call ulong row) (call ulong (field p qdim)))
                                    (* (call ulong h) (call ulong hd))))
              (array-decl float q_reg 16)
              (array-decl float o_reg 16)
              (for (decl uint j (u 0)) (< j n_el) (+= j (u 1))
                (decl uint k (+ lane (shl j (u 5))))
                (set! (ref q_reg j) (?: (< k hd) (ref Q (+ q_base (call ulong k))) (f 0.0)))
                (set! (ref o_reg j) (f 0.0)))
              (decl float m_max (f -1.0e30))
              (decl float l_sum (f 0.0))
              (decl ulong kvh_off (+ (call ulong (field p kv_layer_off))
                                     (* (call ulong kvh) (call ulong hd))))
              (decl ulong kv_stride (call ulong (field p kvdim)))
              (for (decl uint t t_lo) (<= t pos) (+= t (u 1))
                (decl ulong kv_off (+ kvh_off (* (call ulong t) kv_stride)))
                (decl float dot_p (f 0.0))
                (for (decl uint j (u 0)) (< j n_el) (+= j (u 1))
                  (decl uint k (+ lane (shl j (u 5))))
                  (when (< k hd)
                    (set! dot_p (fma (ref q_reg j) (ref K_cache (+ kv_off (call ulong k))) dot_p))))
                ,@(%emit-simd32-sum cuda? 'dot_p)
                (decl float s (* (warp-bcast dot_p (u 0)) (field p scale)))
                (when (> (field p acap) (f 0.0))
                  (set! s (* (field p acap) (call tanh (/ s (field p acap))))))
                (decl float nm    (?: (> s m_max) s m_max))
                (decl float alpha (?: (== t t_lo) (f 0.0) (expf (- m_max nm))))
                (decl float w     (expf (- s nm)))
                (set! l_sum (fma l_sum alpha w))
                (set! m_max nm)
                (for (decl uint j (u 0)) (< j n_el) (+= j (u 1))
                  (decl uint k (+ lane (shl j (u 5))))
                  (when (< k hd)
                    (set! (ref o_reg j)
                          (fma (ref o_reg j) alpha (* w (ref V_cache (+ kv_off (call ulong k)))))))))
              (decl float inv_l (?: (> l_sum (f 0.0)) (/ (f 1.0) l_sum) (f 0.0)))
              (for (decl uint j (u 0)) (< j n_el) (+= j (u 1))
                (decl uint k (+ lane (shl j (u 5))))
                (when (< k hd)
                  (set! (ref AO (+ q_base (call ulong k))) (* (ref o_reg j) inv_l))))))))
    (c-tree-validate! cst)
    (let ((viols (c-tree-audit-0ulp-report cst)))
      (unless (null? viols)
        (error "Resident Attention GPU-DSL CST failed Audit0ULP structural check" viols)))
    cst))

(def (render-resident-attention-kernels-source (cuda? : :boolean := #f)) => :string
  (c-tree->string (build-resident-attention-kernels-cst cuda?)))
