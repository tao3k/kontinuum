;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0073 Phase 6 & Phase 8 (Track 2): C4-Tile Single-Source Pure `compiler/abi/c/tree`
;;; CST Apple Silicon Metal Layer-Fusion Kernels for `Qwen/Qwen4-35B-A3B` (`qwen4_moe`):
;;;   Zero hand-written MSL strings — all 8 layer-fusion kernels are authored purely
;;;   via `compiler/abi/gpu-dsl` -> `compiler/abi/c/tree` CST, verified Audit0ULP-clean
;;;   and strictly <= 16 KiB static threadgroup SRAM:
;;;     10. `kont_msl_qwen4_gdn_conv_silu_f32`       (0 B SRAM, 64t GDN depthwise conv1d + SiLU)
;;;     11. `kont_msl_qwen4_gdn_l2norm_f32`          (0 B SRAM, 32t 1SG/hk GDN Q/K L2-norm)
;;;     12. `kont_msl_qwen4_gdn_recurrence_f32`      (16 B SRAM, 128t 1TG/hv GDN state recurrence)
;;;     13. `kont_msl_qwen4_qsa_sparse_attn_f32`     (16 B SRAM, 128t 1TG/h QSA top-M sparse attn)
;;;     14. `kont_msl_qwen4_moe_router_topk_f32`     (0 B SRAM, 32t deterministic softmax + Top-K)
;;;     15. `kont_msl_qwen4_silu_mul_f32`            (0 B SRAM, 128t fused SiLU(gate) * up)
;;;     16. `kont_msl_qwen4_moe_shared_accum_f32`    (16 B SRAM, 128t shared-expert gate + accum)
;;;     17. `kont_msl_qwen4_qsa_head_norm_rope_f32`  (16 B SRAM, 128t 1TG/h QSA RMSNorm + M-RoPE)
;;;
;;; Compiled AOT Actor-Fanout shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export stage-msl-qwen4-gdn-conv-silu
        stage-msl-qwen4-gdn-l2norm
        stage-msl-qwen4-gdn-recurrence
        stage-msl-qwen4-qsa-sparse-attn
        stage-msl-qwen4-moe-router-topk
        stage-msl-qwen4-silu-mul
        stage-msl-qwen4-moe-shared-accum
        stage-msl-qwen4-qsa-head-norm-rope
        stage-msl-qwen4-moe-layer-suite
        qwen4-moe-layer-ast-forms
        qwen4-moe-layer-tile-specs)

(def +qwen4-layer-max-sram-bytes+ 16384) ;; 16 KiB static threadgroup SRAM ceiling

(def (%qwen4-layer-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%qwen4-layer-finalize (op : :string) (fn-name : :string) (dim : :fixnum) (cst : c-node))
  => staged-msl-kernel
  (%qwen4-layer-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name dim cst #t +qwen4-layer-max-sram-bytes+)))

;;; =========================================================================
;;; 1. GDN Depthwise Conv1D State Shift + Dot + SiLU (64 threads, 0 B SRAM)
;;; =========================================================================

(def (stage-msl-qwen4-gdn-conv-silu (dim : :fixnum := 4096)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_gdn_conv_silu_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4GdnConvParams
               (uint qkv_d) (uint ck) (uint _p0) (uint _p1))
             (kernel ,fn-name
               (((device float*)               qkv      (buffer 0))
                ((device float*)               conv_buf (buffer 1))
                ((device const float*)         conv_w   (buffer 2))
                ((constant Qwen4GdnConvParams&) p       (buffer 3))
                (uint3 gid threadgroup_position_in_grid)
                (uint  tid thread_index_in_threadgroup))
               (const-decl uint ch (+ (* (field gid x) 64) tid))
               (when (and (< ch (field p qkv_d)) (> (field p ck) 0))
                 (const-decl uint base (* ch (field p ck)))
                 (for (decl uint j 0) (< (+ j 1) (field p ck)) (++ j)
                   (set! (ref conv_buf (+ base j)) (ref conv_buf (+ base j 1))))
                 (set! (ref conv_buf (- (+ base (field p ck)) 1)) (ref qkv ch))
                 (decl float dot (f 0.0))
                 (for (decl uint j 0) (< j (field p ck)) (++ j)
                   (+= dot (* (ref conv_buf (+ base j)) (ref conv_w (+ base j)))))
                 (set! (ref qkv ch) (/ dot (+ (f 1.0) (expf (neg dot))))))))))
    (%qwen4-layer-finalize "qwen4_gdn_conv_silu_f32" fn-name dim cst)))

;;; =========================================================================
;;; 2. GDN Per-Head Q/K L2 Normalization (32 threads = 1 SG/hk, 0 B SRAM)
;;; =========================================================================

(def (stage-msl-qwen4-gdn-l2norm (dim : :fixnum := 128)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_gdn_l2norm_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4GdnL2Params
               (uint nk) (uint dk) (float eps) (uint _p0))
             (kernel ,fn-name
               (((device float*)             qkv (buffer 0))
                ((constant Qwen4GdnL2Params&) p  (buffer 1))
                (uint3 gid threadgroup_position_in_grid)
                (uint  tid thread_index_in_threadgroup))
               (const-decl uint hk (field gid x))
               (when (>= hk (field p nk)) (return))
               (const-decl uint q_off (* hk (field p dk)))
               (const-decl uint k_off (* (+ (field p nk) hk) (field p dk)))
               (decl float sq (f 0.0))
               (decl float sk (f 0.0))
               (for (decl uint d tid) (< d (field p dk)) (+= d 32)
                 (const-decl float qv (ref qkv (+ q_off d)))
                 (const-decl float kv (ref qkv (+ k_off d)))
                 (+= sq (* qv qv))
                 (+= sk (* kv kv)))
               (set! sq (call simd_sum sq))
               (set! sk (call simd_sum sk))
               (const-decl float iq
                 (/ (/ (f 1.0) (sqrtf (call float (field p dk))))
                    (sqrtf (+ sq (field p eps)))))
               (const-decl float ik (/ (f 1.0) (sqrtf (+ sk (field p eps)))))
               (for (decl uint d tid) (< d (field p dk)) (+= d 32)
                 (set! (ref qkv (+ q_off d)) (* (ref qkv (+ q_off d)) iq))
                 (set! (ref qkv (+ k_off d)) (* (ref qkv (+ k_off d)) ik)))))))
    (%qwen4-layer-finalize "qwen4_gdn_l2norm_f32" fn-name dim cst)))

;;; =========================================================================
;;; 3. GDN Delta-Rule State Recurrence + RMSNorm + SiLU(z) Gate
;;;    (128 threads = 1 TG/hv, 16 B SRAM)
;;; =========================================================================

(def (stage-msl-qwen4-gdn-recurrence (dim : :fixnum := 128)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_gdn_recurrence_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4GdnRecParams
               (uint nk) (uint nv) (uint dk) (float eps))
             (kernel ,fn-name
               (((device const float*)        qkv     (buffer 0))
                ((device const float*)        z       (buffer 1))
                ((device const float*)        a_in    (buffer 2))
                ((device const float*)        b_in    (buffer 3))
                ((device const float*)        A_log   (buffer 4))
                ((device const float*)        dt_bias (buffer 5))
                ((device const float*)        norm_w  (buffer 6))
                ((device float*)              S_all   (buffer 7))
                ((device float*)              y_out   (buffer 8))
                ((constant Qwen4GdnRecParams&) p      (buffer 9))
                (uint3 gid threadgroup_position_in_grid)
                (uint  tid thread_index_in_threadgroup))
               (const-decl uint hv (field gid x))
               (when (>= hv (field p nv)) (return))
               (const-decl uint rep (/ (field p nv) (field p nk)))
               (const-decl uint hk (/ hv rep))
               (const-decl uint q_off (* hk (field p dk)))
               (const-decl uint k_off (* (+ (field p nk) hk) (field p dk)))
               (const-decl uint v_off (* (+ (* 2 (field p nk)) hv) (field p dk)))
               (const-decl uint s_off (* (* hv (field p dk)) (field p dk)))
               (const-decl uint y_off (* hv (field p dk)))
               (const-decl float av (+ (ref a_in hv) (ref dt_bias hv)))
               (const-decl float sp (?: (> av (f 20.0)) av (call log (+ (f 1.0) (expf av)))))
               (const-decl float g (expf (* (neg (expf (ref A_log hv))) sp)))
               (const-decl float beta (/ (f 1.0) (+ (f 1.0) (expf (neg (ref b_in hv))))))
               (decl float local_ss (f 0.0))
               (for (decl uint j tid) (< j (field p dk)) (+= j 128)
                 (decl float pred (f 0.0))
                 (for (decl uint i 0) (< i (field p dk)) (++ i)
                   (const-decl uint idx (+ s_off (* i (field p dk)) j))
                   (const-decl float sv (* (ref S_all idx) g))
                   (set! (ref S_all idx) sv)
                   (+= pred (* sv (ref qkv (+ k_off i)))))
                 (const-decl float delta (* beta (- (ref qkv (+ v_off j)) pred)))
                 (decl float yv (f 0.0))
                 (for (decl uint i 0) (< i (field p dk)) (++ i)
                   (const-decl uint idx (+ s_off (* i (field p dk)) j))
                   (const-decl float sv (+ (ref S_all idx) (* (ref qkv (+ k_off i)) delta)))
                   (set! (ref S_all idx) sv)
                   (+= yv (* sv (ref qkv (+ q_off i)))))
                 (set! (ref y_out (+ y_off j)) yv)
                 (+= local_ss (* yv yv)))
               (tg-array float sm 4)
               (const-decl uint sg (shr tid 5))
               (const-decl uint lane (bit-and tid 31))
               (const-decl float sg_ss (call simd_sum local_ss))
               (when (== lane 0)
                 (set! (ref sm sg) sg_ss))
               (tg-barrier)
               (const-decl float tot_ss (+ (ref sm 0) (ref sm 1) (ref sm 2) (ref sm 3)))
               (const-decl float ir
                 (/ (f 1.0) (sqrtf (+ (/ tot_ss (call float (field p dk))) (field p eps)))))
               (for (decl uint j tid) (< j (field p dk)) (+= j 128)
                 (const-decl float zv (ref z (+ y_off j)))
                 (const-decl float sz (/ zv (+ (f 1.0) (expf (neg zv)))))
                 (set! (ref y_out (+ y_off j))
                       (* (* (* (ref y_out (+ y_off j)) ir) (ref norm_w j)) sz)))))))
    (%qwen4-layer-finalize "qwen4_gdn_recurrence_f32" fn-name dim cst)))

;;; =========================================================================
;;; 4. QSA Top-M Sparse Attention + Sigmoid Output Gate
;;;    (128 threads = 1 TG/h, 16 B SRAM)
;;; =========================================================================

(def (stage-msl-qwen4-qsa-sparse-attn (dim : :fixnum := 128)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_qsa_sparse_attn_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4QsaAttnParams
               (uint nq) (uint nkv) (uint hd) (uint n_sel)
               (float scale) (uint _p0) (uint _p1) (uint _p2))
             (kernel ,fn-name
               (((device const float*)         qg      (buffer 0))
                ((device const float*)         kc      (buffer 1))
                ((device const float*)         vc      (buffer 2))
                ((device const uint*)          sel     (buffer 3))
                ((device float*)               acc_out (buffer 4))
                ((constant Qwen4QsaAttnParams&) p      (buffer 5))
                (uint3 gid threadgroup_position_in_grid)
                (uint  tid thread_index_in_threadgroup))
               (const-decl uint h (field gid x))
               (when (>= h (field p nq)) (return))
               (const-decl uint grp (/ (field p nq) (field p nkv)))
               (const-decl uint kh (/ h grp))
               (const-decl uint kvd (* (field p nkv) (field p hd)))
               (const-decl uint q_off (* (* 2 h) (field p hd)))
               (const-decl uint g_off (+ q_off (field p hd)))
               (const-decl uint a_off (* h (field p hd)))
               (tg-array float sm 4)
               (const-decl uint sg (shr tid 5))
               (const-decl uint lane (bit-and tid 31))
               ;; Pass 1: Max score across selected KV positions
               (decl float mx (neg (f 3.402823466e+38)))
               (for (decl uint m 0) (< m (field p n_sel)) (++ m)
                 (const-decl uint k_off (+ (* (ref sel m) kvd) (* kh (field p hd))))
                 (decl float dp (f 0.0))
                 (for (decl uint d tid) (< d (field p hd)) (+= d 128)
                   (+= dp (* (ref qg (+ q_off d)) (ref kc (+ k_off d)))))
                 (const-decl float sd (call simd_sum dp))
                 (when (== lane 0)
                   (set! (ref sm sg) sd))
                 (tg-barrier)
                 (const-decl float sc (* (+ (ref sm 0) (ref sm 1) (ref sm 2) (ref sm 3)) (field p scale)))
                 (when (> sc mx)
                   (set! mx sc))
                 (tg-barrier))
               ;; Pass 2: Softmax weights and weighted V accumulation
               (for (decl uint d tid) (< d (field p hd)) (+= d 128)
                 (set! (ref acc_out (+ a_off d)) (f 0.0)))
               (decl float sum_e (f 0.0))
               (for (decl uint m 0) (< m (field p n_sel)) (++ m)
                 (const-decl uint kv_off (+ (* (ref sel m) kvd) (* kh (field p hd))))
                 (decl float dp (f 0.0))
                 (for (decl uint d tid) (< d (field p hd)) (+= d 128)
                   (+= dp (* (ref qg (+ q_off d)) (ref kc (+ kv_off d)))))
                 (const-decl float sd (call simd_sum dp))
                 (when (== lane 0)
                   (set! (ref sm sg) sd))
                 (tg-barrier)
                 (const-decl float sc (* (+ (ref sm 0) (ref sm 1) (ref sm 2) (ref sm 3)) (field p scale)))
                 (const-decl float ev (expf (- sc mx)))
                 (+= sum_e ev)
                 (for (decl uint d tid) (< d (field p hd)) (+= d 128)
                   (+= (ref acc_out (+ a_off d)) (* ev (ref vc (+ kv_off d)))))
                 (tg-barrier))
               ;; Finalize: Normalize and apply sigmoid output gate
               (const-decl float inv (?: (> sum_e (f 0.0)) (/ (f 1.0) sum_e) (f 0.0)))
               (for (decl uint d tid) (< d (field p hd)) (+= d 128)
                 (const-decl float gv (/ (f 1.0) (+ (f 1.0) (expf (neg (ref qg (+ g_off d)))))))
                 (set! (ref acc_out (+ a_off d)) (* (* (ref acc_out (+ a_off d)) inv) gv)))))))
    (%qwen4-layer-finalize "qwen4_qsa_sparse_attn_f32" fn-name dim cst)))

;;; =========================================================================
;;; 5. MoE Router Exact Softmax + Deterministic Top-K (32t = 1 TG, 0 B SRAM)
;;; =========================================================================

(def (stage-msl-qwen4-moe-router-topk (dim : :fixnum := 256)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_moe_router_topk_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4MoeRouterParams
               (uint E) (uint K) (uint _p0) (uint _p1))
             (kernel ,fn-name
               (((device float*)               pr      (buffer 0))
                ((device uint*)                top_ids (buffer 1))
                ((device float*)               top_w   (buffer 2))
                ((constant Qwen4MoeRouterParams&) p    (buffer 3))
                (uint tid thread_index_in_threadgroup))
               (when (or (!= tid 0) (== (field p E) 0) (== (field p K) 0))
                 (return))
               (decl float mx (ref pr 0))
               (for (decl uint e 1) (< e (field p E)) (++ e)
                 (when (> (ref pr e) mx)
                   (set! mx (ref pr e))))
               (decl float ps (f 0.0))
               (for (decl uint e 0) (< e (field p E)) (++ e)
                 (const-decl float v (expf (- (ref pr e) mx)))
                 (set! (ref pr e) v)
                 (+= ps v))
               (for (decl uint e 0) (< e (field p E)) (++ e)
                 (set! (ref pr e) (/ (ref pr e) ps)))
               (decl float ks (f 0.0))
               (for (decl uint k 0) (< k (field p K)) (++ k)
                 (decl uint best_e 0)
                 (decl float best_v (f -1.0))
                 (for (decl uint e 0) (< e (field p E)) (++ e)
                   (decl bool seen false)
                   (for (decl uint pk 0) (< pk k) (++ pk)
                     (when (== (ref top_ids pk) e)
                       (set! seen true)))
                   (when (and (== seen false) (> (ref pr e) best_v))
                     (set! best_v (ref pr e))
                     (set! best_e e)))
                 (set! (ref top_ids k) best_e)
                 (+= ks best_v))
               (for (decl uint k 0) (< k (field p K)) (++ k)
                 (set! (ref top_w k)
                       (?: (> ks (f 0.0))
                           (/ (ref pr (ref top_ids k)) ks)
                           (/ (f 1.0) (call float (field p K))))))))))
    (%qwen4-layer-finalize "qwen4_moe_router_topk_f32" fn-name dim cst)))

;;; =========================================================================
;;; 6. Elementwise Fused SiLU(gate) * up (128 threads, 0 B SRAM)
;;; =========================================================================

(def (stage-msl-qwen4-silu-mul (dim : :fixnum := 512)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_silu_mul_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4SiluMulParams
               (uint N) (uint _p0) (uint _p1) (uint _p2))
             (kernel ,fn-name
               (((device float*)             gate (buffer 0))
                ((device const float*)       up   (buffer 1))
                ((constant Qwen4SiluMulParams&) p (buffer 2))
                (uint3 gid threadgroup_position_in_grid)
                (uint  tid thread_index_in_threadgroup))
               (const-decl uint i (+ (* (field gid x) 128) tid))
               (when (< i (field p N))
                 (const-decl float g (ref gate i))
                 (set! (ref gate i) (* (/ g (+ (f 1.0) (expf (neg g)))) (ref up i))))))))
    (%qwen4-layer-finalize "qwen4_silu_mul_f32" fn-name dim cst)))

;;; =========================================================================
;;; 7. MoE Shared-Expert Sigmoid Gate Dot + Output Accum (128t, 16 B SRAM)
;;; =========================================================================

(def (stage-msl-qwen4-moe-shared-accum (dim : :fixnum := 2048)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_moe_shared_accum_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4MoeSharedAccumParams
               (uint H) (uint _p0) (uint _p1) (uint _p2))
             (kernel ,fn-name
               (((device const float*)              sh_gate_scalar (buffer 0))
                ((device const float*)              x_H            (buffer 1))
                ((device const float*)              ey_H           (buffer 2))
                ((device float*)                    out_H          (buffer 3))
                ((constant Qwen4MoeSharedAccumParams&) p           (buffer 4))
                (uint tid thread_index_in_threadgroup))
               (decl float dp (f 0.0))
               (for (decl uint i tid) (< i (field p H)) (+= i 128)
                 (+= dp (* (ref sh_gate_scalar i) (ref x_H i))))
               (tg-array float sm 4)
               (const-decl uint sg (shr tid 5))
               (const-decl uint lane (bit-and tid 31))
               (const-decl float sd (call simd_sum dp))
               (when (== lane 0)
                 (set! (ref sm sg) sd))
               (tg-barrier)
               (const-decl float shg
                 (/ (f 1.0) (+ (f 1.0) (expf (neg (+ (ref sm 0) (ref sm 1) (ref sm 2) (ref sm 3)))))))
               (for (decl uint i tid) (< i (field p H)) (+= i 128)
                 (+= (ref out_H i) (* shg (ref ey_H i))))))))
    (%qwen4-layer-finalize "qwen4_moe_shared_accum_f32" fn-name dim cst)))

;;; =========================================================================
;;; 8. QSA Head Zero-Centered RMSNorm + Half-Split M-RoPE
;;;    (128 threads = 1 TG/head, 16 B SRAM)
;;; =========================================================================

(def (stage-msl-qwen4-qsa-head-norm-rope (dim : :fixnum := 256)) => staged-msl-kernel
  (let* ((fn-name "kont_msl_qwen4_qsa_head_norm_rope_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen4QsaHeadNormRopeParams
               (uint n_heads) (uint head_dim) (uint head_stride) (uint rotary_dim)
               (uint pos) (float rope_theta) (float eps) (uint _p0))
             (kernel ,fn-name
               (((device float*)                        x (buffer 0))
                ((device const float*)                  w (buffer 1))
                ((constant Qwen4QsaHeadNormRopeParams&) p (buffer 2))
                (uint3 gid threadgroup_position_in_grid)
                (uint  tid thread_index_in_threadgroup))
               (const-decl uint h (field gid x))
               (when (or (>= h (field p n_heads)) (== (field p head_dim) 0)) (return))
               (const-decl uint base (* h (field p head_stride)))
               (decl float local_ss (f 0.0))
               (for (decl uint d tid) (< d (field p head_dim)) (+= d 128)
                 (const-decl float v (ref x (+ base d)))
                 (+= local_ss (* v v)))
               (tg-array float sm 4)
               (const-decl uint sg (shr tid 5))
               (const-decl uint lane (bit-and tid 31))
               (const-decl float sg_ss (call simd_sum local_ss))
               (when (== lane 0)
                 (set! (ref sm sg) sg_ss))
               (tg-barrier)
               (const-decl float tot_ss (+ (ref sm 0) (ref sm 1) (ref sm 2) (ref sm 3)))
               (const-decl float ir
                 (/ (f 1.0) (sqrtf (+ (/ tot_ss (call float (field p head_dim))) (field p eps)))))
               (for (decl uint d tid) (< d (field p head_dim)) (+= d 128)
                 (set! (ref x (+ base d))
                       (* (* (ref x (+ base d)) ir) (+ (f 1.0) (ref w d)))))
               (dev-barrier)
               (const-decl uint rdim
                 (?: (< (field p rotary_dim) (field p head_dim))
                     (field p rotary_dim)
                     (field p head_dim)))
               (const-decl uint half_r (shr rdim 1))
               (when (and (> half_r 0) (> (field p rope_theta) (f 0.0)))
                 (const-decl float log_theta (call log (field p rope_theta)))
                 (for (decl uint i tid) (< i half_r) (+= i 128)
                   (const-decl float ang
                     (* (call float (field p pos))
                        (expf (* (neg log_theta) (/ (* (f 2.0) (call float i)) (call float rdim))))))
                   (const-decl float cv (call cos ang))
                   (const-decl float sv (call sin ang))
                   (const-decl float x0 (ref x (+ base i)))
                   (const-decl float x1 (ref x (+ base i half_r)))
                   (set! (ref x (+ base i)) (- (* x0 cv) (* x1 sv)))
                   (set! (ref x (+ base i half_r)) (+ (* x0 sv) (* x1 cv)))))))))
    (%qwen4-layer-finalize "qwen4_qsa_head_norm_rope_f32" fn-name dim cst)))

;;; =========================================================================
;;; Layer-Fusion Suite Exports (`c4-tile-certify-kernel-suite!` ready)
;;; =========================================================================

(def (stage-msl-qwen4-moe-layer-suite) => :list
  (list
    (stage-msl-qwen4-gdn-conv-silu)
    (stage-msl-qwen4-gdn-l2norm)
    (stage-msl-qwen4-gdn-recurrence)
    (stage-msl-qwen4-qsa-sparse-attn)
    (stage-msl-qwen4-moe-router-topk)
    (stage-msl-qwen4-silu-mul)
    (stage-msl-qwen4-moe-shared-accum)
    (stage-msl-qwen4-qsa-head-norm-rope)))

(def (qwen4-moe-layer-tile-specs) => :list
  (stage-msl-qwen4-moe-layer-suite))

(def (qwen4-moe-layer-ast-forms) => :list
  (map staged-msl-kernel->c-unit (stage-msl-qwen4-moe-layer-suite)))
