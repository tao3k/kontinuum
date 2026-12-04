;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Depth-Parallel Zero-Clone Speculative Tree
;;; Metal Kernels (`kernel/tile-pipeline/spec-tree-ast.ss`, ADR-0070 / ADR-0071):
;;;   Replaces `csrc/backends/metal/shaders_spec_tree.h` (442L) with single-source
;;;   validated `gpu-dsl-unit` CSTs covering all 4 speculative tree kernels:
;;;     1. `kont_msl_ssm_conv1d_tree_depth_0ulp`
;;;     2. `kont_msl_ssm_deltanet_tree_depth_0ulp`
;;;     3. `kont_msl_gqa_rope_tree_kv_0ulp`
;;;     4. `kont_msl_gqa_tree_attend_0ulp`
;;;
;;; Concatenated in `metal_hybrid_ssm_lifecycle.m` AFTER
;;; `kKontinuumMslHybridSsmPart` & `kKontinuumMslHybridSsm27bPart`, so assembled
;;; with `omit-std-header? = #t` and references `SsmLayerParams`, `ssm_silu`,
;;; `ssm_sigmoid`, `ssm_softplus`, `ssm_resolve_src_bid`, and
;;; `ssm_d128_load_state` already defined in `hybrid-ssm-ast.ss`.
;;;
;;; Strictly zero `:clan/poo/*` imports (AOT True-SMP & standalone `gxi` ready).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        "./msl-staging-core.ss"
        "./cross-backend-ast.ss")

(export +spec-tree-depth-params-cst+
        +spec-tree-gqa-params-cst+
        +spec-tree-kv-helpers-cst+
        stage-msl-ssm-conv1d-tree-depth-0ulp
        stage-msl-ssm-deltanet-tree-depth-0ulp
        stage-msl-gqa-rope-tree-kv-0ulp
        stage-msl-gqa-tree-attend-0ulp)

(def (%st-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%st-finalize op fn-name dim helpers params body)
  (%st-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        ,@helpers
        (kernel ,fn-name ,params ,@body))
      #f)))

(def +spec-tree-depth-params-cst+
  (c-struct 'SpecTreeDepthParams
    (list (c-struct-field (c-type-spec '() 'uint) 'n_depth_nodes)
          (c-struct-field (c-type-spec '() 'uint) 'base_pos)
          (c-struct-field (c-type-spec '() 'uint) 'depth_nodes 64)
          (c-struct-field (c-type-spec '() 'int)  'parents 64))))

(def +spec-tree-gqa-params-cst+
  (c-struct 'SpecTreeGqaParams
    (list (c-struct-field (c-type-spec '() 'uint)  'B)
          (c-struct-field (c-type-spec '() 'uint)  'q_dim)
          (c-struct-field (c-type-spec '() 'uint)  'KV)
          (c-struct-field (c-type-spec '() 'uint)  'n_heads)
          (c-struct-field (c-type-spec '() 'uint)  'n_kv_heads)
          (c-struct-field (c-type-spec '() 'uint)  'head_dim)
          (c-struct-field (c-type-spec '() 'uint)  'tokens_per_block)
          (c-struct-field (c-type-spec '() 'uint)  'kv_stride_bytes)
          (c-struct-field (c-type-spec '() 'uint)  'slot_bytes)
          (c-struct-field (c-type-spec '() 'uint)  'max_blocks_per_seq)
          (c-struct-field (c-type-spec '() 'uint)  'has_bias)
          (c-struct-field (c-type-spec '() 'uint)  'rope_neox)
          (c-struct-field (c-type-spec '() 'float) 'rope_theta)
          (c-struct-field (c-type-spec '() 'uint)  'rope_dim)
          (c-struct-field (c-type-spec '() 'uint)  'kv_dtype)
          (c-struct-field (c-type-spec '() 'uint)  'base_pos)
          (c-struct-field (c-type-spec '() 'ulong) 'ancestor_mask 64))))

(def +spec-tree-kv-helpers-cst+
  (list
    (gpu-dsl-inline #f float msl_tree_kv_dot
      (((device const uchar*) sp) ((device const float*) qh)
       (uint kvh) (uint hd) (uint KV) (uint kv_dt))
      (decl float acc 0.0)
      (if (== kv_dt 4)
        ((decl (device const char*) k_qs (+ (cast (device const char*) sp) (* (call ulong kvh) (call ulong hd))))
         (decl (device const half*) k_sc (+ (cast (device const half*) (+ sp (* (ul 2) (call ulong KV))))
                                            (call ulong (* kvh (shr hd 5)))))
         (for (decl uint g 0) (< g (shr hd 5)) (++ g)
           (decl float sc (call float (ref k_sc g)))
           (for (decl uint i 0) (< i 32) (++ i)
             (set! acc (fma (ref qh (+ (* g 32) i)) (* (call float (ref k_qs (+ (* g 32) i))) sc) acc)))))
        ((if (== kv_dt 1)
           ((decl (device const half*) kh (+ (cast (device const half*) sp) (* (call ulong kvh) (call ulong hd))))
            (for (decl uint i 0) (< i hd) (++ i)
              (set! acc (fma (ref qh i) (call float (ref kh i)) acc))))
           ((decl (device const float*) kh (+ (cast (device const float*) sp) (* (call ulong kvh) (call ulong hd))))
            (for (decl uint i 0) (< i hd) (++ i)
              (set! acc (fma (ref qh i) (ref kh i) acc)))))))
      (return acc))

    (gpu-dsl-inline #f float msl_tree_kv_v_elem
      (((device const uchar*) sp) (uint kvh) (uint d) (uint hd) (uint KV) (uint kv_dt))
      (if (== kv_dt 4)
        ((decl uint ng (shr KV 5))
         (decl (device const char*) v_qs (+ (cast (device const char*) (+ sp (call ulong KV))) (* (call ulong kvh) (call ulong hd))))
         (decl (device const half*) v_sc (+ (cast (device const half*) (+ sp (* (ul 2) (call ulong KV)) (* (ul 2) (call ulong ng))))
                                            (call ulong (* kvh (shr hd 5)))))
         (return (* (call float (ref v_qs d)) (call float (ref v_sc (shr d 5))))))
        ((when (== kv_dt 1)
           (decl (device const half*) vh (+ (cast (device const half*) sp) (call ulong KV) (* (call ulong kvh) (call ulong hd))))
           (return (call float (ref vh d))))))
      (decl (device const float*) vh (+ (cast (device const float*) sp) (call ulong KV) (* (call ulong kvh) (call ulong hd))))
      (return (ref vh d)))))

;;; 1. Depth-Parallel Zero-Clone Conv1D + SiLU
(def (stage-msl-ssm-conv1d-tree-depth-0ulp (dim : :fixnum := 10240)) => staged-msl-kernel
  (%st-finalize "ssm_conv1d_tree_depth_0ulp" "kont_ast_ssm_conv1d_tree_depth_0ulp" dim
    (list +spec-tree-depth-params-cst+)
    '(((device const float*) qkv_in (buffer 0))
      ((device const float*) conv_w (buffer 1))
      ((device float*) qkv_act (buffer 2))
      ((device const float*) slab_layer_f32 (buffer 3))
      ((device const int*) page_table (buffer 4))
      ((device float*) spec_ring (buffer 5))
      ((device const int*) ssm_slots (buffer 6))
      ((constant SsmLayerParams&) p (buffer 7))
      ((constant SpecTreeDepthParams&) tp (buffer 8))
      (uint2 tgid threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup))
    (gpu-dsl-stmts #f
      (decl uint c  (+ (* (field tgid x) 64) tid))
      (decl uint ni (field tgid y))
      (when (or (>= c (field p D_qkv)) (>= ni (field tp n_depth_nodes))) (return))
      (decl uint b   (ref (field tp depth_nodes) ni))
      (decl int  par (ref (field tp parents) b))
      (decl uint hist_taps (?: (> (field p d_conv) 1) (- (field p d_conv) 1) 0))
      (array-decl float ring 7)
      (when (> hist_taps 0)
        (if (< par (int 0))
          ((if (== (field tp base_pos) 0)
             ((for (decl uint t 0) (< t hist_taps) (++ t) (set! (ref ring t) 0.0)))
             ((decl int src_bid (call ssm_resolve_src_bid page_table ssm_slots b (field tp base_pos) p))
              (decl (device const float*) src
                    (+ slab_layer_f32 (* (call ulong src_bid) (call ulong (field p block_stride_f32)))
                       (* (call ulong c) (call ulong hist_taps))))
              (for (decl uint t 0) (< t hist_taps) (++ t) (set! (ref ring t) (ref src t))))))
          ((decl (device const float*) src
                 (+ spec_ring (* (call ulong par) (call ulong (field p ring_row_stride_f32)))
                    (* (call ulong c) (call ulong hist_taps))))
           (for (decl uint t 0) (< t hist_taps) (++ t) (set! (ref ring t) (ref src t))))))
      (decl float x_cur (ref qkv_in (+ (* (call ulong b) (call ulong (field p D_qkv))) (call ulong c))))
      (decl ulong w_base (* (call ulong c) (call ulong (field p d_conv))))
      (decl float acc 0.0)
      (for (decl uint t 0) (< t hist_taps) (++ t)
        (set! acc (fma (ref ring t) (ref conv_w (+ w_base (call ulong t))) acc)))
      (set! acc (fma x_cur (ref conv_w (+ w_base (call ulong hist_taps))) acc))
      (for (decl uint t 0) (< (+ t 1) hist_taps) (++ t)
        (set! (ref ring t) (ref ring (+ t 1))))
      (when (> hist_taps 0) (set! (ref ring (- hist_taps 1)) x_cur))
      (set! (ref qkv_act (+ (* (call ulong b) (call ulong (field p D_qkv))) (call ulong c)))
            (call ssm_silu acc))
      (when (> hist_taps 0)
        (decl (device float*) rdst
              (+ spec_ring (* (call ulong b) (call ulong (field p ring_row_stride_f32)))
                 (* (call ulong c) (call ulong hist_taps))))
        (for (decl uint t 0) (< t hist_taps) (++ t) (set! (ref rdst t) (ref ring t)))))))

;;; Phase helpers for 2. Depth-Parallel Zero-Clone Gated DeltaNet + Gated RMSNorm
(def (%st-deltanet-qk-norm-stmts)
  (gpu-dsl-stmts #f
    (decl float lq 0.0) (decl float lk 0.0)
    (for (decl uint i tid) (< i d_k) (+= i tg_size)
      (decl float qv (ref q_src i)) (decl float kv (ref k_src i))
      (+= lq (* qv qv)) (+= lk (* kv kv)))
    (set! lq (call simd_sum lq)) (set! lk (call simd_sum lk))
    (when (== simd_lane 0) (set! (ref s_red_q simd_id) lq) (set! (ref s_red_k simd_id) lk))
    (tg-barrier)
    (when (== tid 0)
      (decl uint n_sg (shr tg_size 5))
      (decl float q_ss 0.0) (decl float k_ss 0.0)
      (for (decl uint s 0) (< s n_sg) (++ s)
        (+= q_ss (ref s_red_q s)) (+= k_ss (ref s_red_k s)))
      (decl float q_sc (?: (!= (field p q_scale_inv_sqrt) 0) (/ 1.0 (sqrtf (call float d_k))) 1.0))
      (decl float a_in (+ (ref a_all (+ (* (call ulong b) (call ulong (field p n_heads))) (call ulong h)))
                          (ref a_bias h)))
      (set! (ref s_scalars 0) (/ q_sc (sqrtf (+ q_ss (field p rms_eps)))))
      (set! (ref s_scalars 1) (/ 1.0 (sqrtf (+ k_ss (field p rms_eps)))))
      (set! (ref s_scalars 2) (?: (!= (field p has_a_scale) 0)
                                  (expf (* (ref a_scale h) (call ssm_softplus a_in)))
                                  (call ssm_sigmoid a_in)))
      (set! (ref s_scalars 3) (call ssm_sigmoid (ref b_all (+ (* (call ulong b) (call ulong (field p n_heads))) (call ulong h))))))
    (tg-barrier)
    (decl float inv_q (ref s_scalars 0)) (decl float inv_k (ref s_scalars 1))
    (decl float alpha (ref s_scalars 2)) (decl float beta  (ref s_scalars 3))
    (for (decl uint i tid) (< i d_k) (+= i tg_size)
      (set! (ref s_q i) (* (ref q_src i) inv_q))
      (set! (ref s_k i) (* (ref k_src i) inv_k)))
    (tg-barrier)))

(def (%st-deltanet-state-stmts)
  (gpu-dsl-stmts #f
    (decl (device float*) rdst_h (+ spec_ring (* (call ulong b) (call ulong (field p ring_row_stride_f32))) head_s_off))
    (decl (device const float*) src_h nullptr)
    (decl (device const uchar*) src_d128_reg nullptr)
    (if (and (< par (int 0)) (> (field tp base_pos) 0))
      ((decl int src_bid (call ssm_resolve_src_bid page_table ssm_slots b (field tp base_pos) p))
       (if (and (== d_k 128) (== d_v 128) (!= (field p state_mode) 0))
         ((set! src_d128_reg (cast (device const uchar*)
                                   (+ slab_layer_f32 (* (call ulong src_bid) (call ulong (field p block_stride_f32)))
                                      (call ulong (field p conv_elems))))))
         ((set! src_h (+ slab_layer_f32 (* (call ulong src_bid) (call ulong (field p block_stride_f32))) head_s_off)))))
      ((when (>= par (int 0))
         (set! src_h (+ spec_ring (* (call ulong par) (call ulong (field p ring_row_stride_f32))) head_s_off)))))
    (for (decl uint j tid) (< j d_v) (+= j tg_size)
      (array-decl float col_s 128)
      (if (!= src_d128_reg nullptr)
        ((call-stmt ssm_d128_load_state src_d128_reg h (field p n_heads) 0 j (field p state_mode) (addr (ref col_s 0)))
         (call-stmt ssm_d128_load_state src_d128_reg h (field p n_heads) 1 j (field p state_mode) (addr (ref col_s 64))))
        ((if (!= src_h nullptr)
           ((for (decl uint i 0) (< i d_k) (++ i)
              (set! (ref col_s i) (ref src_h (+ (* (call ulong i) (call ulong d_v)) (call ulong j))))))
           ((for (decl uint i 0) (< i d_k) (++ i) (set! (ref col_s i) 0.0))))))
      (decl float pred 0.0)
      (for (decl uint i 0) (< i d_k) (++ i)
        (decl float sd (* alpha (ref col_s i)))
        (set! (ref col_s i) sd)
        (set! pred (fma sd (ref s_k i) pred)))
      (decl float delta (* beta (- (ref v_src j) pred)))
      (decl float ro 0.0)
      (for (decl uint i 0) (< i d_k) (++ i)
        (decl float sn (fma (ref s_k i) delta (ref col_s i)))
        (set! (ref rdst_h (+ (* (call ulong i) (call ulong d_v)) (call ulong j))) sn)
        (set! ro (fma sn (ref s_q i) ro)))
      (set! (ref s_ro j) ro))
    (tg-barrier)))

(def (%st-deltanet-norm-out-stmts)
  (gpu-dsl-stmts #f
    (decl float lo 0.0)
    (for (decl uint j tid) (< j d_v) (+= j tg_size)
      (decl float rv (ref s_ro j))
      (+= lo (* rv rv)))
    (set! lo (call simd_sum lo))
    (when (== simd_lane 0) (set! (ref s_red_q simd_id) lo))
    (tg-barrier)
    (when (== tid 0)
      (decl uint n_sg (shr tg_size 5))
      (decl float o_ss 0.0)
      (for (decl uint s 0) (< s n_sg) (++ s) (+= o_ss (ref s_red_q s)))
      (set! (ref s_scalars 0) (/ 1.0 (sqrtf (+ (/ o_ss (call float d_v)) (field p rms_eps))))))
    (tg-barrier)
    (decl float inv_rms (ref s_scalars 0))
    (decl (device const float*) zh (+ z_all (* (call ulong b) (call ulong (field p D_v))) (* (call ulong h) (call ulong d_v))))
    (decl (device float*)       oh (+ o_all (* (call ulong b) (call ulong (field p D_v))) (* (call ulong h) (call ulong d_v))))
    (for (decl uint j tid) (< j d_v) (+= j tg_size)
      (set! (ref oh j) (* (* (* (ref s_ro j) inv_rms) (ref norm_w j)) (call ssm_silu (ref zh j)))))))

;;; 2. Depth-Parallel Zero-Clone Column-Parallel Gated DeltaNet + Gated RMSNorm
(def (stage-msl-ssm-deltanet-tree-depth-0ulp (dim : :fixnum := 5120)) => staged-msl-kernel
  (let ((qk-stmts  (%st-deltanet-qk-norm-stmts))
        (st-stmts  (%st-deltanet-state-stmts))
        (out-stmts (%st-deltanet-norm-out-stmts)))
    (%st-finalize "ssm_deltanet_tree_depth_0ulp" "kont_ast_ssm_deltanet_tree_depth_0ulp" dim
      (list +spec-tree-depth-params-cst+)
      '(((device const float*) qkv_act (buffer 0))
        ((device const float*) z_all (buffer 1))
        ((device const float*) a_all (buffer 2))
        ((device const float*) b_all (buffer 3))
        ((device const float*) a_bias (buffer 4))
        ((device const float*) norm_w (buffer 5))
        ((device float*) o_all (buffer 6))
        ((device const float*) slab_layer_f32 (buffer 7))
        ((device const int*) page_table (buffer 8))
        ((device float*) spec_ring (buffer 9))
        ((device const float*) a_scale (buffer 10))
        ((device const int*) ssm_slots (buffer 11))
        ((constant SsmLayerParams&) p (buffer 12))
        ((constant SpecTreeDepthParams&) tp (buffer 13))
        (uint2 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint2 tg_dim threads_per_threadgroup)
        (uint simd_lane thread_index_in_simdgroup)
        (uint simd_id simdgroup_index_in_threadgroup))
      (gpu-dsl-stmts #f
        (decl uint h  (field tgid x))
        (decl uint ni (field tgid y))
        (when (or (>= h (field p n_heads)) (>= ni (field tp n_depth_nodes))) (return))
        (const-decl uint tg_size (field tg_dim x))
        (const-decl uint b   (ref (field tp depth_nodes) ni))
        (const-decl int  par (ref (field tp parents) b))
        (const-decl uint d_k (field p d_k))
        (const-decl uint d_v (field p d_v))
        (tg-array float s_q 128)
        (tg-array float s_k 128)
        (tg-array float s_ro 256)
        (tg-array float s_red_q 8)
        (tg-array float s_red_k 8)
        (tg-array float s_scalars 4)
        (const-decl ulong head_s_off (+ (call ulong (field p conv_elems))
                                        (* (* (call ulong h) (call ulong d_k)) (call ulong d_v))))
        (decl uint k_h (?: (> (field p n_k_heads) 0) (% h (field p n_k_heads)) h))
        (decl (device const float*) q_src (+ qkv_act (* (call ulong b) (call ulong (field p D_qkv))) (* (call ulong k_h) (call ulong d_k))))
        (decl (device const float*) k_src (+ qkv_act (* (call ulong b) (call ulong (field p D_qkv))) (call ulong (field p D_k)) (* (call ulong k_h) (call ulong d_k))))
        (decl (device const float*) v_src (+ qkv_act (* (call ulong b) (call ulong (field p D_qkv))) (call ulong (* 2 (field p D_k))) (* (call ulong h) (call ulong d_v))))
        ,@qk-stmts
        ,@st-stmts
        ,@out-stmts))))

;;; Phase helpers for 3. Tree-Mode Bias + Partial RoPE + Wire-Exact KV Slot Encode
(def (%st-rope-loop-stmts vec-sym bias-sym n-heads-expr stride-expr)
  (gpu-dsl-stmts #f
    (for (decl uint pair_idx tid) (< pair_idx (* ,n-heads-expr half_hd)) (+= pair_idx (field tg_dim x))
      (decl uint h (/ pair_idx half_hd))
      (decl uint i (% pair_idx half_hd))
      (decl uint vbase (+ (* b ,stride-expr) (* h (field p head_dim))))
      (decl uint vbi   (* h (field p head_dim)))
      (if (< i half_rd)
        ((decl uint d0 (?: (!= (field p rope_neox) 0) i (shl i 1)))
         (decl uint d1 (?: (!= (field p rope_neox) 0) (+ i half_rd) (+ d0 1)))
         (decl float angle (/ (call float pos) (call pow (field p rope_theta) (/ (call float (shl i 1)) (call float rdim)))))
         (decl float c (call cos angle))
         (decl float s (call sin angle))
         (decl float v0 (+ (ref ,vec-sym (+ vbase d0)) (?: (!= (field p has_bias) 0) (ref ,bias-sym (+ vbi d0)) 0.0)))
         (decl float v1 (+ (ref ,vec-sym (+ vbase d1)) (?: (!= (field p has_bias) 0) (ref ,bias-sym (+ vbi d1)) 0.0)))
         (set! (ref ,vec-sym (+ vbase d0)) (- (* v0 c) (* v1 s)))
         (set! (ref ,vec-sym (+ vbase d1)) (+ (* v0 s) (* v1 c))))
        ((when (!= (field p has_bias) 0)
           (decl uint d0 (+ rdim (shl (- i half_rd) 1)))
           (+= (ref ,vec-sym (+ vbase d0))       (ref ,bias-sym (+ vbi d0)))
           (+= (ref ,vec-sym (+ (+ vbase d0) 1)) (ref ,bias-sym (+ (+ vbi d0) 1)))))))))

(def (%st-kv-encode-stmts)
  (gpu-dsl-stmts #f
    (decl (device uchar*) sp (+ tree_kv_buf (* (call ulong b) (call ulong (field p slot_bytes)))))
    (decl (device const float*) kb (+ K (* (call ulong b) (call ulong (field p KV)))))
    (decl (device const float*) vb (+ V (* (call ulong b) (call ulong (field p KV)))))
    (if (== (field p kv_dtype) 4)
      ((decl uint ng (shr (field p KV) 5))
       (decl (device char*) k_qs (cast (device char*) sp))
       (decl (device char*) v_qs (cast (device char*) (+ sp (call ulong (field p KV)))))
       (decl (device half*) k_sc (cast (device half*) (+ sp (* (ul 2) (call ulong (field p KV))))))
       (decl (device half*) v_sc (cast (device half*) (+ sp (* (ul 2) (call ulong (field p KV))) (* (ul 2) (call ulong ng)))))
       (for (decl uint g tid) (< g ng) (+= g (field tg_dim x))
         (decl float amk 0.0) (decl float amv 0.0)
         (for (decl uint i 0) (< i 32) (++ i)
           (set! amk (call fmax amk (call fabs (ref kb (+ (* g 32) i)))))
           (set! amv (call fmax amv (call fabs (ref vb (+ (* g 32) i))))))
         (decl half hk (call half (/ amk 127.0)))
         (decl half hv (call half (/ amv 127.0)))
         (set! (ref k_sc g) hk) (set! (ref v_sc g) hv)
         (decl float ik (?: (> (call float hk) 0.0) (/ 1.0 (call float hk)) 0.0))
         (decl float iv (?: (> (call float hv) 0.0) (/ 1.0 (call float hv)) 0.0))
         (for (decl uint i 0) (< i 32) (++ i)
           (set! (ref k_qs (+ (* g 32) i)) (call char (call int (call clamp (call rint (* (ref kb (+ (* g 32) i)) ik)) -127.0 127.0))))
           (set! (ref v_qs (+ (* g 32) i)) (call char (call int (call clamp (call rint (* (ref vb (+ (* g 32) i)) iv)) -127.0 127.0)))))))
      ((if (== (field p kv_dtype) 1)
         ((decl (device half*) kd (cast (device half*) sp))
          (decl (device half*) vd (+ kd (field p KV)))
          (for (decl uint i tid) (< i (field p KV)) (+= i (field tg_dim x))
            (set! (ref kd i) (call half (ref kb i)))
            (set! (ref vd i) (call half (ref vb i)))))
         ((decl (device float*) kd (cast (device float*) sp))
          (decl (device float*) vd (+ kd (field p KV)))
          (for (decl uint i tid) (< i (field p KV)) (+= i (field tg_dim x))
            (set! (ref kd i) (ref kb i))
            (set! (ref vd i) (ref vb i)))))))))

;;; 3. Tree-Mode Bias + Partial RoPE + Wire-Exact KV Slot Encode into `tree_kv_buf`
(def (stage-msl-gqa-rope-tree-kv-0ulp (dim : :fixnum := 4096)) => staged-msl-kernel
  (let ((q-rope (%st-rope-loop-stmts (c-ident 'Q) (c-ident 'bq)
                                     (gpu-dsl-expr #f (field p n_heads))
                                     (gpu-dsl-expr #f (field p q_dim))))
        (k-rope (%st-rope-loop-stmts (c-ident 'K) (c-ident 'bk)
                                     (gpu-dsl-expr #f (field p n_kv_heads))
                                     (gpu-dsl-expr #f (field p KV))))
        (kv-enc (%st-kv-encode-stmts)))
    (%st-finalize "gqa_rope_tree_kv_0ulp" "kont_ast_gqa_rope_tree_kv_0ulp" dim
      (list +spec-tree-gqa-params-cst+)
      '(((device float*) Q (buffer 0))
        ((device float*) K (buffer 1))
        ((device float*) V (buffer 2))
        ((device uchar*) tree_kv_buf (buffer 3))
        ((device const uint*) positions (buffer 4))
        ((device const float*) bq (buffer 5))
        ((device const float*) bk (buffer 6))
        ((device const float*) bv (buffer 7))
        ((constant SpecTreeGqaParams&) p (buffer 8))
        (uint2 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint2 tg_dim threads_per_threadgroup))
      (gpu-dsl-stmts #f
        (decl uint b (field tgid x))
        (when (>= b (field p B)) (return))
        (decl uint pos (ref positions b))
        (decl uint half_hd (shr (field p head_dim) 1))
        (decl uint rdim (?: (and (> (field p rope_dim) 0) (< (field p rope_dim) (field p head_dim)))
                            (field p rope_dim) (field p head_dim)))
        (decl uint half_rd (shr rdim 1))
        ,@q-rope
        ,@k-rope
        (when (!= (field p has_bias) 0)
          (for (decl uint i tid) (< i (field p KV)) (+= i (field tg_dim x))
            (+= (ref V (+ (* b (field p KV)) i)) (ref bv i))))
        (dev-barrier)
        ,@kv-enc))))

;;; Phase helpers for 4. Ancestor-Masked GQA Tree Attention
(def (%st-attend-pass1-stmts)
  (gpu-dsl-stmts #f
    (decl float max_s (neg FLT_MAX))
    (for (decl uint t 0) (< t (field p base_pos)) (++ t)
      (decl int bid (ref page_table (+ (* b (field p max_blocks_per_seq)) (/ t (field p tokens_per_block)))))
      (decl (device const uchar*) sp (+ kv_slab (* (call ulong bid) (call ulong (field p kv_stride_bytes)))
                                        (* (call ulong (% t (field p tokens_per_block))) (call ulong (field p slot_bytes)))))
      (set! max_s (call fmax max_s (* (call msl_tree_kv_dot sp qh kvh hd (field p KV) (field p kv_dtype)) inv_sq))))
    (for (decl uint j 0) (<= j b) (++ j)
      (when (== (bit-and (shr amask j) (ul 1)) (ul 0)) (continue))
      (decl (device const uchar*) sp (+ tree_kv_buf (* (call ulong j) (call ulong (field p slot_bytes)))))
      (set! max_s (call fmax max_s (* (call msl_tree_kv_dot sp qh kvh hd (field p KV) (field p kv_dtype)) inv_sq))))))

(def (%st-attend-pass2-stmts)
  (gpu-dsl-stmts #f
    (decl float sum_e 0.0)
    (for (decl uint t 0) (< t (field p base_pos)) (++ t)
      (decl int bid (ref page_table (+ (* b (field p max_blocks_per_seq)) (/ t (field p tokens_per_block)))))
      (decl (device const uchar*) sp (+ kv_slab (* (call ulong bid) (call ulong (field p kv_stride_bytes)))
                                        (* (call ulong (% t (field p tokens_per_block))) (call ulong (field p slot_bytes)))))
      (+= sum_e (expf (- (* (call msl_tree_kv_dot sp qh kvh hd (field p KV) (field p kv_dtype)) inv_sq) max_s))))
    (for (decl uint j 0) (<= j b) (++ j)
      (when (== (bit-and (shr amask j) (ul 1)) (ul 0)) (continue))
      (decl (device const uchar*) sp (+ tree_kv_buf (* (call ulong j) (call ulong (field p slot_bytes)))))
      (+= sum_e (expf (- (* (call msl_tree_kv_dot sp qh kvh hd (field p KV) (field p kv_dtype)) inv_sq) max_s))))
    (decl float inv_sum (/ 1.0 sum_e))))

(def (%st-attend-pass3-stmts)
  (gpu-dsl-stmts #f
    (for (decl uint d tid) (< d hd) (+= d (field tg_dim x))
      (decl float acc 0.0)
      (for (decl uint t 0) (< t (field p base_pos)) (++ t)
        (decl int bid (ref page_table (+ (* b (field p max_blocks_per_seq)) (/ t (field p tokens_per_block)))))
        (decl (device const uchar*) sp (+ kv_slab (* (call ulong bid) (call ulong (field p kv_stride_bytes)))
                                          (* (call ulong (% t (field p tokens_per_block))) (call ulong (field p slot_bytes)))))
        (decl float w (* (expf (- (* (call msl_tree_kv_dot sp qh kvh hd (field p KV) (field p kv_dtype)) inv_sq) max_s)) inv_sum))
        (set! acc (fma w (call msl_tree_kv_v_elem sp kvh d hd (field p KV) (field p kv_dtype)) acc)))
      (for (decl uint j 0) (<= j b) (++ j)
        (when (== (bit-and (shr amask j) (ul 1)) (ul 0)) (continue))
        (decl (device const uchar*) sp (+ tree_kv_buf (* (call ulong j) (call ulong (field p slot_bytes)))))
        (decl float w (* (expf (- (* (call msl_tree_kv_dot sp qh kvh hd (field p KV) (field p kv_dtype)) inv_sq) max_s)) inv_sum))
        (set! acc (fma w (call msl_tree_kv_v_elem sp kvh d hd (field p KV) (field p kv_dtype)) acc)))
      (set! (ref oh d) acc))))

;;; 4. Ancestor-Masked GQA Tree Attention (Read-Only Prefix KV + Causal Tree Ancestors)
(def (stage-msl-gqa-tree-attend-0ulp (dim : :fixnum := 4096)) => staged-msl-kernel
  (let ((p1 (%st-attend-pass1-stmts))
        (p2 (%st-attend-pass2-stmts))
        (p3 (%st-attend-pass3-stmts)))
    (%st-finalize "gqa_tree_attend_0ulp" "kont_ast_gqa_tree_attend_0ulp" dim
      (cons +spec-tree-gqa-params-cst+ +spec-tree-kv-helpers-cst+)
      '(((device const float*) Q (buffer 0))
        ((device const uchar*) kv_slab (buffer 1))
        ((device const uchar*) tree_kv_buf (buffer 2))
        ((device const int*) page_table (buffer 3))
        ((device float*) O (buffer 4))
        ((constant SpecTreeGqaParams&) p (buffer 5))
        (uint2 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint2 tg_dim threads_per_threadgroup))
      (gpu-dsl-stmts #f
        (decl uint h (field tgid x))
        (decl uint b (field tgid y))
        (when (or (>= h (field p n_heads)) (>= b (field p B))) (return))
        (const-decl uint hd  (field p head_dim))
        (const-decl uint kvh (/ h (/ (field p n_heads) (field p n_kv_heads))))
        (const-decl float inv_sq (/ 1.0 (sqrtf (call float hd))))
        (decl (device const float*) qh (+ Q (* (call ulong b) (call ulong (field p q_dim))) (* (call ulong h) (call ulong hd))))
        (decl (device float*)       oh (+ O (* (call ulong b) (call ulong (field p q_dim))) (* (call ulong h) (call ulong hd))))
        (const-decl ulong amask (ref (field p ancestor_mask) b))
        ,@p1
        ,@p2
        ,@p3))))
