;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic Pure-Scheme GPU-DSL AST Synthesizer for Multi-Session x Speculative
;;; Decoding Fusion (`B` concurrent independent sessions x `K` sequential draft
;;; steps = `M = B * K` tokens in ONE weight-shared `1-CB` / `CUgraph` superwave)
;;; (`runtime/inference-engine/features/cuda/ast/multisess-spec-ops.ss`).
;;;
;;; Zero-Copy O(1) Slot-Swap GDN Rollback & K-Fold Register-Resident State Reuse:
;;;   - `GdnSlots[b * K + k]` holds the output slot for session `b` after draft
;;;     step `k = 0..K-1`, where `GdnSlots[b * K + (K - 1)]` ALSO holds session
;;;     `b`'s initial live state!
;;;   - State `(s0..s3)` and conv history `(x0,x1,x2)` are read ONCE from DRAM
;;;     into registers (`K`x lower GDN DRAM read traffic!), updated across all
;;;     `k = 0..K-1` in exact sequential `M=1` `fma`/`fadd-rn` order (`100%`
;;;     literal `0-ULP`!), and snapshotted to `GdnSlots[b * K + k]`.
;;;   - Partial acceptance `1 <= n_acc < K` rolls back in `0.000 ms` with ZERO
;;;     GPU `BLIT_COPY`s and ZERO replays by simply permuting the slot index!

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/compiler/abi/c-ast)

(export build-cuda-multisess-spec-ops-cst
        render-cuda-multisess-spec-ops-source)

(declare (block) (standard-bindings) (extended-bindings))

(def (%wsum sym) => :list
  (let ((v (c-ident sym)))
    (map (lambda (d) (gpu-dsl-stmt #t (set! ,v (fadd-rn ,v (warp-shfl-down ,v (u ,d))))))
         '(16 8 4 2 1))))

(def (build-cuda-multisess-spec-ops-cst)
  (let ((cst
          (gpu-dsl-unit portable #t
            (struct MsSpecConvP (uint ch) (uint B) (uint K) (uint _p0))
            (struct MsSpecGdnP  (uint nk) (uint nv) (uint dk) (uint dv) (uint B) (uint K) (float eps) (uint _p0))

            ;; 1. Multi-Session x K-Step Speculative GDN Conv1d + SiLU (`grid=(ceil(ch/256), B)`, `block=(256, 1)`)
            (kernel kont_cuda_gdn_conv1d_silu_multisess_spec_f32
              (((device float*)       Qkv      (buffer 0)) ((device float*)       ConvPool (buffer 1))
               ((device const float*) ConvW    (buffer 2)) ((device const uint*)  GdnSlots (buffer 3))
               ((constant MsSpecConvP&) p      (buffer 4))
               (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
              (decl uint c (+ (* (field gid x) (u 256)) (field tid x)))
              (decl uint b (field gid y))
              (decl uint ch (field p ch)) (decl uint K (field p K))
              (when (or (>= c ch) (>= b (field p B))) (return))
              (decl uint init_sl (ref GdnSlots (+ (* b K) (- K (u 1)))))
              (decl ulong c0 (* (* (call ulong init_sl) (call ulong (u 3))) (call ulong ch)))
              (decl float x0 (ref ConvPool (+ c0 (call ulong c))))
              (decl float x1 (ref ConvPool (+ c0 (call ulong (+ ch c)))))
              (decl float x2 (ref ConvPool (+ c0 (call ulong (+ (* (u 2) ch) c)))))
              (decl ulong woff (* (call ulong c) (call ulong (u 4))))
              (decl float w0 (ref ConvW woff))
              (decl float w1 (ref ConvW (+ woff (u 1))))
              (decl float w2 (ref ConvW (+ woff (u 2))))
              (decl float w3 (ref ConvW (+ woff (u 3))))
              (for (decl uint k (u 0)) (< k K) (+= k (u 1))
                (decl uint m (+ (* b K) k))
                (decl ulong qidx (+ (* (call ulong m) (call ulong ch)) (call ulong c)))
                (decl float x3 (ref Qkv qidx))
                (decl float y (fma x3 w3 (fma x2 w2 (fma x1 w1 (* x0 w0)))))
                (set! x0 x1) (set! x1 x2) (set! x2 x3)
                (decl uint dst_sl (ref GdnSlots m))
                (decl ulong cdst (* (* (call ulong dst_sl) (call ulong (u 3))) (call ulong ch)))
                (set! (ref ConvPool (+ cdst (call ulong c))) x0)
                (set! (ref ConvPool (+ cdst (call ulong (+ ch c)))) x1)
                (set! (ref ConvPool (+ cdst (call ulong (+ (* (u 2) ch) c)))) x2)
                (set! (ref Qkv qidx) (/ y (fadd-rn (f 1.0) (expf (neg y)))))))

            ;; 2. Multi-Session x K-Step Register-Resident GDN State Recurrence (`grid=(B * nv, ceil(dv/4))`, `block=(32, 4)`)
            (kernel kont_cuda_gdn_state_multisess_spec_f32
              (((device const float*) Qkv       (buffer 0)) ((device const float*) AlphaIn  (buffer 1))
               ((device const float*) BetaIn    (buffer 2)) ((device const float*) SsmA     (buffer 3))
               ((device const float*) DtBias    (buffer 4)) ((device float*)       StatePool (buffer 5))
               ((device const uint*)  GdnSlots  (buffer 6)) ((device float*)       Yraw     (buffer 7))
               ((constant MsSpecGdnP&) p        (buffer 8))
               (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
              (tg-array float qsh 128) (tg-array float ksh 128)
              (decl uint nv (field p nv)) (decl uint gx (field gid x))
              (decl uint b (/ gx nv)) (decl uint hv (% gx nv))
              (when (>= b (field p B)) (return))
              (decl uint lane (field tid x)) (decl uint wy (field tid y))
              (decl uint nk (field p nk)) (decl uint dk (field p dk)) (decl uint dv (field p dv))
              (decl uint K (field p K)) (decl uint hk (% hv nk))
              (decl uint conv_ch (+ (* (* (u 2) nk) dk) (* nv dv)))
              (decl uint vc (+ (* (field gid y) (u 4)) wy))
              (decl uint init_sl (ref GdnSlots (+ (* b K) (- K (u 1)))))
              (decl ulong st_stride (* (* (call ulong nv) (call ulong dv)) (call ulong dk)))
              (decl ulong hv_off (+ (* (* (call ulong hv) (call ulong dv)) (call ulong dk))
                                    (* (call ulong vc) (call ulong dk))))
              (decl float s0 (f 0.0)) (decl float s1 (f 0.0))
              (decl float s2 (f 0.0)) (decl float s3 (f 0.0))
              (when (< vc dv)
                (decl ulong st0 (+ (* (call ulong init_sl) st_stride) hv_off))
                (when (< lane dk) (set! s0 (ref StatePool (+ st0 (call ulong lane)))))
                (when (< (+ lane (u 32)) dk) (set! s1 (ref StatePool (+ st0 (call ulong (+ lane (u 32)))))))
                (when (< (+ lane (u 64)) dk) (set! s2 (ref StatePool (+ st0 (call ulong (+ lane (u 64)))))))
                (when (< (+ lane (u 96)) dk) (set! s3 (ref StatePool (+ st0 (call ulong (+ lane (u 96))))))))
              (decl float ssm_a_hv (ref SsmA hv))
              (decl float dt_b_hv  (ref DtBias hv))
              (for (decl uint k (u 0)) (< k K) (+= k (u 1))
                (decl uint m (+ (* b K) k))
                (decl ulong qkv_b (* (call ulong m) (call ulong conv_ch)))
                (decl ulong q_base (+ qkv_b (* (call ulong hk) (call ulong dk))))
                (decl ulong k_base (+ q_base (* (call ulong nk) (call ulong dk))))
                (when (== wy (u 0))
                  (decl float qss (f 0.0)) (decl float kss (f 0.0))
                  (for (decl uint i lane) (< i dk) (+= i (u 32))
                    (decl float qv (ref Qkv (+ q_base (call ulong i))))
                    (decl float kv (ref Qkv (+ k_base (call ulong i))))
                    (set! qss (fma qv qv qss)) (set! kss (fma kv kv kss)))
                  ,@(%wsum 'qss) ,@(%wsum 'kss)
                  (decl float inv_q (* (rsqrt (fadd-rn (warp-bcast qss (u 0)) (field p eps))) (rsqrt (cast float dk))))
                  (decl float inv_k (rsqrt (fadd-rn (warp-bcast kss (u 0)) (field p eps))))
                  (for (decl uint i lane) (< i dk) (+= i (u 32))
                    (set! (ref qsh i) (* (ref Qkv (+ q_base (call ulong i))) inv_q))
                    (set! (ref ksh i) (* (ref Qkv (+ k_base (call ulong i))) inv_k))))
                (tg-barrier)
                (when (< vc dv)
                  (decl ulong v_idx (+ qkv_b (+ (* (* (call ulong (u 2)) (call ulong nk)) (call ulong dk))
                                                (+ (* (call ulong hv) (call ulong dv)) (call ulong vc)))))
                  (decl ulong ab_idx (+ (* (call ulong m) (call ulong nv)) (call ulong hv)))
                  (decl float ab (fadd-rn (ref AlphaIn ab_idx) dt_b_hv))
                  (decl float sp (?: (> ab (f 20.0)) ab (call log1pf (expf ab))))
                  (decl float decay (expf (* ssm_a_hv sp)))
                  (decl float beta (/ (f 1.0) (fadd-rn (f 1.0) (expf (neg (ref BetaIn ab_idx))))))
                  (decl float v_val (ref Qkv v_idx))
                  (set! s0 (* decay s0)) (set! s1 (* decay s1))
                  (set! s2 (* decay s2)) (set! s3 (* decay s3))
                  (decl float kh0 (?: (< lane dk) (ref ksh lane) (f 0.0)))
                  (decl float kh1 (?: (< (+ lane (u 32)) dk) (ref ksh (+ lane (u 32))) (f 0.0)))
                  (decl float kh2 (?: (< (+ lane (u 64)) dk) (ref ksh (+ lane (u 64))) (f 0.0)))
                  (decl float kh3 (?: (< (+ lane (u 96)) dk) (ref ksh (+ lane (u 96))) (f 0.0)))
                  (decl float pred (fma s3 kh3 (fma s2 kh2 (fma s1 kh1 (* s0 kh0)))))
                  ,@(%wsum 'pred)
                  (decl float delta (* beta (- v_val (warp-bcast pred (u 0)))))
                  (set! s0 (fma delta kh0 s0)) (set! s1 (fma delta kh1 s1))
                  (set! s2 (fma delta kh2 s2)) (set! s3 (fma delta kh3 s3))
                  (decl uint dst_sl (ref GdnSlots m))
                  (decl ulong st_dst (+ (* (call ulong dst_sl) st_stride) hv_off))
                  (when (< lane dk) (set! (ref StatePool (+ st_dst (call ulong lane))) s0))
                  (when (< (+ lane (u 32)) dk) (set! (ref StatePool (+ st_dst (call ulong (+ lane (u 32))))) s1))
                  (when (< (+ lane (u 64)) dk) (set! (ref StatePool (+ st_dst (call ulong (+ lane (u 64))))) s2))
                  (when (< (+ lane (u 96)) dk) (set! (ref StatePool (+ st_dst (call ulong (+ lane (u 96))))) s3))
                  (decl float qh0 (?: (< lane dk) (ref qsh lane) (f 0.0)))
                  (decl float qh1 (?: (< (+ lane (u 32)) dk) (ref qsh (+ lane (u 32))) (f 0.0)))
                  (decl float qh2 (?: (< (+ lane (u 64)) dk) (ref qsh (+ lane (u 64))) (f 0.0)))
                  (decl float qh3 (?: (< (+ lane (u 96)) dk) (ref qsh (+ lane (u 96))) (f 0.0)))
                  (decl float y_acc (fma s3 qh3 (fma s2 qh2 (fma s1 qh1 (* s0 qh0)))))
                  ,@(%wsum 'y_acc)
                  (when (== lane (u 0))
                    (set! (ref Yraw (+ (* (* (call ulong m) (call ulong nv)) (call ulong dv))
                                       (+ (* (call ulong hv) (call ulong dv)) (call ulong vc))))
                          y_acc)))
                (tg-barrier))))))
      (c-tree-validate! cst)
      (let ((viols (c-tree-audit-0ulp-report cst)))
        (unless (null? viols)
          (error "CUDA Multi-Session Speculative GPU-DSL CST failed Audit0ULP check" viols)))
      cst))

(def (render-cuda-multisess-spec-ops-source) => :string
  (c-tree->string (build-cuda-multisess-spec-ops-cst)))
