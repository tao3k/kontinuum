;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Core Attention, RoPE/KV-Scatter, Elementwise
;;; & Vocab Argmax Metal Kernels (`kernel/tile-pipeline/features/attention-moe-ast/attn-core-ast.ss`):
;;;   Replaces `csrc/backends/metal/shaders_attn.h` (575L) with single-source
;;;   validated `gpu-dsl-unit` CSTs covering all 14 kernels (including all
;;;   parametric dense/F16/Q8_0 specializations) and shared structs
;;;   (`RopeScatterParams`, `ArgmaxParams`, `GatherRowsParams`, `ScaleParams`,
;;;   `SoftcapParams`):
;;;     1-2. `kont_msl_rope_kv_scatter{,_f16}`
;;;       3. `kont_msl_rope_kv_scatter_q8_0`
;;;     4-6. `kont_msl_paged_cow_gqa{,_f16,_q8_0}`
;;;       7. `kont_msl_residual_add`
;;;       8. `kont_msl_swiglu`
;;;       9. `kont_msl_residual_add_rmsnorm_0ulp`
;;;      10. `kont_msl_bitset_argmax`
;;;      11. `kont_msl_gather_rows_f32`
;;;      12. `kont_msl_geglu`
;;;      13. `kont_msl_scale_inplace_f32`
;;;      14. `kont_msl_softcap_inplace_f32`
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core)

(export +rope-scatter-params-cst+
        +argmax-params-cst+
        +gather-rows-params-cst+
        +scale-params-cst+
        +softcap-params-cst+
        +q8-quant-lane-cst+
        +softcap-helper-cst+
        stage-msl-rope-kv-scatter
        stage-msl-rope-kv-scatter-q8-0
        stage-msl-paged-cow-gqa
        stage-msl-residual-add
        stage-msl-swiglu
        stage-msl-residual-add-rmsnorm-0ulp
        stage-msl-bitset-argmax
        stage-msl-gather-rows-f32
        stage-msl-geglu
        stage-msl-scale-inplace-f32
        stage-msl-softcap-inplace-f32)

(def (%ac-finalize (op : :string) (fn-name : :string) (dim : :fixnum) helpers params body)
  => staged-msl-kernel
  (let ((cst (gpu-dsl-unit msl #f
               (include <metal_stdlib>)
               (using metal)
               ,@helpers
               (kernel ,fn-name ,params ,@body))))
    (c-tree-validate! cst)
    (let* ((sram (c-tree-static-sram-bytes cst))
           (src  (c-tree->string cst))
           (dig  (number->string (msl-string-fnv64 src) 16)))
      (when (fx> sram 32768)
        (error "MSL kernel exceeds 32 KiB static threadgroup SRAM" fn-name sram))
      (make-staged-msl-kernel
        op fn-name dim sram dig
        (string-append fn-name "-" dig)
        src (list 'c-unit cst) #t))))

(def +rope-scatter-params-cst+
  (car (gpu-dsl-stmts #f
         (struct RopeScatterParams
           (uint B) (uint H) (uint KV)
           (uint n_heads) (uint n_kv_heads) (uint head_dim)
           (uint layer) (uint tokens_per_block)
           (uint block_stride_elems) (uint max_blocks_per_seq)
           (uint has_bias) (uint rope_neox)
           (float rope_theta) (uint rope_dim)
           (uint swa_window) (uint k_eq_v)
           (float attn_softcap) (uint _pad_sc)))))

(def +argmax-params-cst+
  (car (gpu-dsl-stmts #f
         (struct ArgmaxParams (uint B) (uint V) (uint n_words)))))

(def +gather-rows-params-cst+
  (car (gpu-dsl-stmts #f
         (struct GatherRowsParams (uint K) (uint H)))))

(def +scale-params-cst+
  (car (gpu-dsl-stmts #f
         (struct ScaleParams (uint len) (float scale)))))

(def +softcap-params-cst+
  (car (gpu-dsl-stmts #f
         (struct SoftcapParams (uint len) (float cap)))))

(def +q8-quant-lane-cst+
  (gpu-dsl-inline #f char kont_q8_quant_lane ((float val) ((thread half&) sc_out))
    (decl float amax (call fabs val))
    (set! amax (call max amax (call simd_shuffle_xor amax 16)))
    (set! amax (call max amax (call simd_shuffle_xor amax 8)))
    (set! amax (call max amax (call simd_shuffle_xor amax 4)))
    (set! amax (call max amax (call simd_shuffle_xor amax 2)))
    (set! amax (call max amax (call simd_shuffle_xor amax 1)))
    (decl half sc (call half (call clamp (?: (> amax 0.0) (/ amax 127.0) 0.0) 0.0 65504.0)))
    (set! sc_out sc)
    (decl float d (call float sc))
    (decl float inv_d (?: (> d 0.0) (/ 1.0 d) 0.0))
    (return (call char (call clamp (call rint (* val inv_d)) -127.0 127.0)))))

(def +softcap-helper-cst+
  (gpu-dsl-inline #f float kont_softcap_f32 ((float x) (float cap))
    (decl float z (/ x cap))
    (decl float th)
    (if (>= z 0.0)
      ((decl float e (expf (* -2.0 z)))
       (set! th (/ (- 1.0 e) (+ 1.0 e))))
      ((decl float e (expf (* 2.0 z)))
       (set! th (/ (- e 1.0) (+ e 1.0)))))
    (return (* cap th))))

;;; 1 & 2. Dense RoPE + KV-Scatter (`is-f16? = #f` F32 / `#t` F16)
(def (%rope-scatter-q-stmts)
  (gpu-dsl-stmts #f
    (decl uint q_total_pairs (* (field p n_heads) half_hd))
    (when (< pair_idx q_total_pairs)
      (decl uint h (/ pair_idx half_hd))
      (decl uint i (% pair_idx half_hd))
      (decl uint qbase (+ (* b (field p H)) (* h (field p head_dim))))
      (decl uint qbi (* h (field p head_dim)))
      (if (< i half_rd)
        ((decl uint d0 (?: (!= (field p rope_neox) 0) i (shl i 1)))
         (decl uint d1 (?: (!= (field p rope_neox) 0) (+ i half_rd) (+ d0 1)))
         (decl float freq (/ 1.0 (call pow (field p rope_theta) (/ (call float (shl i 1)) (call float rdim)))))
         (decl float angle (* (call float pos) freq))
         (decl float c (call cos angle))
         (decl float s (call sin angle))
         (decl float v0 (+ (ref Q (+ qbase d0)) (?: (!= (field p has_bias) 0) (ref bq (+ qbi d0)) 0.0)))
         (decl float v1 (+ (ref Q (+ qbase d1)) (?: (!= (field p has_bias) 0) (ref bq (+ qbi d1)) 0.0)))
         (set! (ref Q (+ qbase d0)) (- (* v0 c) (* v1 s)))
         (set! (ref Q (+ qbase d1)) (+ (* v0 s) (* v1 c))))
        ((when (!= (field p has_bias) 0)
           (decl uint d0 (+ rdim (shl (- i half_rd) 1)))
           (+= (ref Q (+ qbase d0)) (ref bq (+ qbi d0)))
           (+= (ref Q (+ qbase d0 1)) (ref bq (+ qbi d0 1)))))))))

(def (%rope-scatter-kv-stmts (is-f16? : :boolean))
  (let ((store-stmts
          (if is-f16?
            (gpu-dsl-stmts #f
              (set! (ref slab_mem (+ k_dst (call ulong d0))) (call half (call clamp rk0 -65504.0 65504.0)))
              (set! (ref slab_mem (+ k_dst (call ulong d1))) (call half (call clamp rk1 -65504.0 65504.0)))
              (set! (ref slab_mem (+ v_dst (call ulong d0))) (call half (call clamp vv0 -65504.0 65504.0)))
              (set! (ref slab_mem (+ v_dst (call ulong d1))) (call half (call clamp vv1 -65504.0 65504.0))))
            (gpu-dsl-stmts #f
              (set! (ref slab_mem (+ k_dst (call ulong d0))) (call float rk0))
              (set! (ref slab_mem (+ k_dst (call ulong d1))) (call float rk1))
              (set! (ref slab_mem (+ v_dst (call ulong d0))) (call float vv0))
              (set! (ref slab_mem (+ v_dst (call ulong d1))) (call float vv1))))))
    (gpu-dsl-stmts #f
      (decl uint kv_total_pairs (* (field p n_kv_heads) half_hd))
      (when (< pair_idx kv_total_pairs)
        (decl uint kvh (/ pair_idx half_hd))
        (decl uint i (% pair_idx half_hd))
        (decl uint kbase (+ (* b (field p KV)) (* kvh (field p head_dim))))
        (decl uint kbi (* kvh (field p head_dim)))
        (decl uint d0)
        (decl uint d1)
        (decl float rk0)
        (decl float rk1)
        (if (< i half_rd)
          ((set! d0 (?: (!= (field p rope_neox) 0) i (shl i 1)))
           (set! d1 (?: (!= (field p rope_neox) 0) (+ i half_rd) (+ d0 1)))
           (decl float freq (/ 1.0 (call pow (field p rope_theta) (/ (call float (shl i 1)) (call float rdim)))))
           (decl float angle (* (call float pos) freq))
           (decl float c (call cos angle))
           (decl float s (call sin angle))
           (decl float k0 (+ (ref K (+ kbase d0)) (?: (!= (field p has_bias) 0) (ref bk (+ kbi d0)) 0.0)))
           (decl float k1 (+ (ref K (+ kbase d1)) (?: (!= (field p has_bias) 0) (ref bk (+ kbi d1)) 0.0)))
           (set! rk0 (- (* k0 c) (* k1 s)))
           (set! rk1 (+ (* k0 s) (* k1 c))))
          ((set! d0 (+ rdim (shl (- i half_rd) 1)))
           (set! d1 (+ d0 1))
           (set! rk0 (+ (ref K (+ kbase d0)) (?: (!= (field p has_bias) 0) (ref bk (+ kbi d0)) 0.0)))
           (set! rk1 (+ (ref K (+ kbase d1)) (?: (!= (field p has_bias) 0) (ref bk (+ kbi d1)) 0.0)))))
        (set! (ref K (+ kbase d0)) rk0)
        (set! (ref K (+ kbase d1)) rk1)
        (decl uint blk_idx (/ pos (field p tokens_per_block)))
        (decl uint blk_slot (% pos (field p tokens_per_block)))
        (decl int bid (ref page_table (+ (* b (field p max_blocks_per_seq)) blk_idx)))
        (decl ulong per_layer (* (* (call ulong (field p tokens_per_block)) (ul 2)) (call ulong (field p KV))))
        (decl ulong per_slot (* (ul 2) (call ulong (field p KV))))
        (decl ulong base (+ (* (call ulong bid) (call ulong (field p block_stride_elems)))
                            (* (call ulong (field p layer)) per_layer)
                            (* (call ulong blk_slot) per_slot)))
        (decl ulong k_dst (+ base (* (call ulong kvh) (call ulong (field p head_dim)))))
        (decl ulong v_dst (+ base (call ulong (field p KV)) (* (call ulong kvh) (call ulong (field p head_dim)))))
        (decl float vv0 (+ (ref V (+ kbase d0)) (?: (!= (field p has_bias) 0) (ref bv (+ kbi d0)) 0.0)))
        (decl float vv1 (+ (ref V (+ kbase d1)) (?: (!= (field p has_bias) 0) (ref bv (+ kbi d1)) 0.0)))
        ,@store-stmts))))

(def (stage-msl-rope-kv-scatter (is-f16? : :boolean) (dim : :fixnum := 128)) => staged-msl-kernel
  (let* ((op (if is-f16? "rope_kv_scatter_f16" "rope_kv_scatter"))
         (fn (string-append "kont_msl_" op))
         (slab-ty (if is-f16? '(device half*) '(device float*))))
    (%ac-finalize op fn dim (list +rope-scatter-params-cst+)
      `(((device float*) Q (buffer 0))
        ((device float*) K (buffer 1))
        ((device const float*) V (buffer 2))
        (,slab-ty slab_mem (buffer 3))
        ((device const int*) page_table (buffer 4))
        ((device const uint*) positions (buffer 5))
        ((constant RopeScatterParams&) p (buffer 6))
        ((device const float*) bq (buffer 7))
        ((device const float*) bk (buffer 8))
        ((device const float*) bv (buffer 9))
        (uint2 gid thread_position_in_grid))
      (gpu-dsl-stmts #f
        (decl uint pair_idx (field gid x))
        (decl uint b (field gid y))
        (when (>= b (field p B)) (return))
        (decl uint pos (ref positions b))
        (decl uint half_hd (shr (field p head_dim) 1))
        (decl uint rdim (?: (and (> (field p rope_dim) 0) (< (field p rope_dim) (field p head_dim)))
                            (field p rope_dim) (field p head_dim)))
        (decl uint half_rd (shr rdim 1))
        ,@(%rope-scatter-q-stmts)
        ,@(%rope-scatter-kv-stmts is-f16?)))))

;;; 3. Split-SoA Q8_0 RoPE + KV-Scatter
(def (%rope-q8-q-stmts)
  (gpu-dsl-stmts #f
    (decl uint qbase (+ (* b (field p H)) (* h (field p head_dim))))
    (decl uint qbi (* h (field p head_dim)))
    (for (decl uint i lane) (< i half_hd) (+= i 32)
      (if (< i half_rd)
        ((decl uint d0 (?: (!= (field p rope_neox) 0) i (shl i 1)))
         (decl uint d1 (?: (!= (field p rope_neox) 0) (+ i half_rd) (+ d0 1)))
         (decl float freq (/ 1.0 (call pow (field p rope_theta) (/ (call float (shl i 1)) (call float rdim)))))
         (decl float angle (* (call float pos) freq))
         (decl float c (call cos angle))
         (decl float s (call sin angle))
         (decl float v0 (+ (ref Q (+ qbase d0)) (?: (!= (field p has_bias) 0) (ref bq (+ qbi d0)) 0.0)))
         (decl float v1 (+ (ref Q (+ qbase d1)) (?: (!= (field p has_bias) 0) (ref bq (+ qbi d1)) 0.0)))
         (set! (ref Q (+ qbase d0)) (- (* v0 c) (* v1 s)))
         (set! (ref Q (+ qbase d1)) (+ (* v0 s) (* v1 c))))
        ((when (!= (field p has_bias) 0)
           (decl uint d0 (+ rdim (shl (- i half_rd) 1)))
           (+= (ref Q (+ qbase d0)) (ref bq (+ qbi d0)))
           (+= (ref Q (+ qbase d0 1)) (ref bq (+ qbi d0 1)))))))))

(def (%rope-q8-kv-stmts)
  (gpu-dsl-stmts #f
    (when (>= h (field p n_kv_heads)) (return))
    (decl uint kvh h)
    (decl uint kbase (+ (* b (field p KV)) (* kvh (field p head_dim))))
    (decl uint kbi (* kvh (field p head_dim)))
    (decl uint blk_idx (/ pos (field p tokens_per_block)))
    (decl uint blk_slot (% pos (field p tokens_per_block)))
    (decl int bid (ref page_table (+ (* b (field p max_blocks_per_seq)) blk_idx)))
    (decl uint kv_groups (shr (field p KV) 5))
    (decl ulong slot_bytes (call ulong (+ (* 2 (field p KV)) (* 4 kv_groups))))
    (decl ulong per_layer (* (call ulong (field p tokens_per_block)) slot_bytes))
    (decl ulong slot_off (+ (* (call ulong bid) (call ulong (field p block_stride_elems)))
                            (* (call ulong (field p layer)) per_layer)
                            (* (call ulong blk_slot) slot_bytes)))
    (decl uint hd_groups (shr (field p head_dim) 5))
    (decl uint head_g0 (shr (* kvh (field p head_dim)) 5))
    (for (decl uint g 0) (< g hd_groups) (++ g)
      (decl uint d (+ (shl g 5) lane))
      (decl float rk)
      (if (< d rdim)
        ((decl uint i_pair)
         (decl uint d0)
         (decl uint d1)
         (decl bool is_hi)
         (if (!= (field p rope_neox) 0)
           ((set! is_hi (>= d half_rd))
            (set! i_pair (?: is_hi (- d half_rd) d))
            (set! d0 i_pair)
            (set! d1 (+ i_pair half_rd)))
           ((set! is_hi (!= (bit-and d 1) 0))
            (set! i_pair (shr d 1))
            (set! d0 (shl i_pair 1))
            (set! d1 (+ d0 1))))
         (decl float freq (/ 1.0 (call pow (field p rope_theta) (/ (call float (shl i_pair 1)) (call float rdim)))))
         (decl float angle (* (call float pos) freq))
         (decl float c (call cos angle))
         (decl float s (call sin angle))
         (decl float k0 (+ (ref K (+ kbase d0)) (?: (!= (field p has_bias) 0) (ref bk (+ kbi d0)) 0.0)))
         (decl float k1 (+ (ref K (+ kbase d1)) (?: (!= (field p has_bias) 0) (ref bk (+ kbi d1)) 0.0)))
         (set! rk (?: is_hi (+ (* k0 s) (* k1 c)) (- (* k0 c) (* k1 s)))))
        ((set! rk (+ (ref K (+ kbase d)) (?: (!= (field p has_bias) 0) (ref bk (+ kbi d)) 0.0)))))
      (decl float vv (+ (ref V (+ kbase d)) (?: (!= (field p has_bias) 0) (ref bv (+ kbi d)) 0.0)))
      (decl half sc_kh)
      (decl half sc_vh)
      (decl char kq (call kont_q8_quant_lane rk sc_kh))
      (decl char vq (call kont_q8_quant_lane vv sc_vh))
      (decl ulong elem_off (call ulong (+ (* kvh (field p head_dim)) d)))
      (set! (ref (cast (device char*) (+ slab_bytes slot_off)) elem_off) kq)
      (set! (ref (cast (device char*) (+ slab_bytes slot_off (call ulong (field p KV)))) elem_off) vq)
      (when (== lane 0)
        (decl uint g_idx (+ head_g0 g))
        (set! (deref-cast (device half*) (+ slab_bytes slot_off (call ulong (* 2 (field p KV))) (* (call ulong g_idx) (ul 2)))) sc_kh)
        (set! (deref-cast (device half*) (+ slab_bytes slot_off (call ulong (* 2 (field p KV))) (* (call ulong (+ kv_groups g_idx)) (ul 2)))) sc_vh)))))

(def (stage-msl-rope-kv-scatter-q8-0 (dim : :fixnum := 128)) => staged-msl-kernel
  (%ac-finalize "rope_kv_scatter_q8_0" "kont_msl_rope_kv_scatter_q8_0" dim
    (list +rope-scatter-params-cst+ +q8-quant-lane-cst+)
    '(((device float*) Q (buffer 0))
      ((device const float*) K (buffer 1))
      ((device const float*) V (buffer 2))
      ((device uchar*) slab_bytes (buffer 3))
      ((device const int*) page_table (buffer 4))
      ((device const uint*) positions (buffer 5))
      ((constant RopeScatterParams&) p (buffer 6))
      ((device const float*) bq (buffer 7))
      ((device const float*) bk (buffer 8))
      ((device const float*) bv (buffer 9))
      (uint2 tgid threadgroup_position_in_grid)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (decl uint h (field tgid x))
      (decl uint b (field tgid y))
      (when (or (>= b (field p B)) (>= h (field p n_heads))) (return))
      (decl uint pos (ref positions b))
      (decl uint half_hd (shr (field p head_dim) 1))
      (decl uint rdim (?: (and (> (field p rope_dim) 0) (< (field p rope_dim) (field p head_dim)))
                          (field p rope_dim) (field p head_dim)))
      (decl uint half_rd (shr rdim 1))
      ,@(%rope-q8-q-stmts)
      ,@(%rope-q8-kv-stmts))))

;;; 4, 5 & 6. Parametric Paged COW GQA (`kv-mode`: 0=F32, 1=F16, 2=Q8_0)
(def (%paged-gqa-load-k (kv-mode : :fixnum) dst-sym d-sym elem-sym gidx-sym)
  (let ((dst (c-ident dst-sym)) (ds (c-ident d-sym))
        (el (c-ident elem-sym)) (gi (c-ident gidx-sym)))
    (case kv-mode
      ((0) (gpu-dsl-stmts #f (set! ,dst (deref-cast (device const float4*) (+ slab_mem k_off (call ulong ,ds))))))
      ((1) (gpu-dsl-stmts #f (set! ,dst (call float4 (deref-cast (device const half4*) (+ slab_mem k_off (call ulong ,ds)))))))
      (else
       (gpu-dsl-stmts #f
         (decl float sk (call float (deref-cast (device const half*)
                                      (+ (cast (device const uchar*) slab_mem) slot_off (call ulong (* 2 (field p KV))) (* (call ulong ,gi) (ul 2))))))
         (set! ,dst (* (call float4 (deref-cast (device const char4*)
                                      (+ (cast (device const uchar*) slab_mem) slot_off (call ulong ,el))))
                       sk)))))))

(def (%paged-gqa-load-v (kv-mode : :fixnum) dst-sym d-sym elem-sym gidx-sym)
  (let ((dst (c-ident dst-sym)) (ds (c-ident d-sym))
        (el (c-ident elem-sym)) (gi (c-ident gidx-sym)))
    (case kv-mode
      ((0) (gpu-dsl-stmts #f (decl float4 ,dst-sym (deref-cast (device const float4*) (+ slab_mem v_off (call ulong ,ds))))))
      ((1) (gpu-dsl-stmts #f (decl float4 ,dst-sym (call float4 (deref-cast (device const half4*) (+ slab_mem v_off (call ulong ,ds)))))))
      (else
       (gpu-dsl-stmts #f
         (decl float sv (call float (deref-cast (device const half*)
                                      (+ (cast (device const uchar*) slab_mem) slot_off (call ulong (* 2 (field p KV))) (* (call ulong (+ kv_groups ,gi)) (ul 2))))))
         (decl float4 ,dst-sym (* (call float4 (deref-cast (device const char4*)
                                                 (+ (cast (device const uchar*) slab_mem) slot_off (call ulong (field p KV)) (call ulong ,el))))
                                  sv)))))))

(def (%paged-gqa-loop-stmts (kv-mode : :fixnum))
  (let ((lk0 (%paged-gqa-load-k kv-mode 'kv0 'd0 'elem0 'g_idx0))
        (lk1 (%paged-gqa-load-k kv-mode 'kv1 'd1 'elem1 'g_idx1))
        (lk2 (%paged-gqa-load-k kv-mode 'kv2 'd2 'elem2 'g_idx2))
        (lk3 (%paged-gqa-load-k kv-mode 'kv3 'd3 'elem3 'g_idx3))
        (lv0 (%paged-gqa-load-v kv-mode 'vv0 'd0 'elem0 'g_idx0))
        (lv1 (%paged-gqa-load-v kv-mode 'vv1 'd1 'elem1 'g_idx1))
        (lv2 (%paged-gqa-load-v kv-mode 'vv2 'd2 'elem2 'g_idx2))
        (lv3 (%paged-gqa-load-v kv-mode 'vv3 'd3 'elem3 'g_idx3)))
    (gpu-dsl-stmts #f
      (decl uint t_start (?: (and (> (field p swa_window) 0) (>= pos (field p swa_window)))
                             (- (+ pos 1) (field p swa_window))
                             0))
      (for (decl uint t (+ t_start sg)) (<= t pos) (+= t 8)
        (decl uint blk_idx (/ t (field p tokens_per_block)))
        (decl uint blk_slot (% t (field p tokens_per_block)))
        (decl int bid (ref page_table (+ (* b (field p max_blocks_per_seq)) blk_idx)))
        (decl ulong slot_off (+ (* (call ulong bid) (call ulong (field p block_stride_elems)))
                                (* (call ulong (field p layer)) per_layer)
                                (* (call ulong blk_slot) per_slot)))
        (decl ulong k_off (+ slot_off (* (call ulong kvh) (call ulong (field p head_dim)))))
        (decl ulong v_off (+ slot_off (call ulong (field p KV)) (* (call ulong kvh) (call ulong (field p head_dim)))))
        (decl float4 kv0 (call float4 0.0))
        (when active_d0 ,@lk0)
        (decl float4 pr0 (* qv0 kv0))
        (decl float dot (+ (+ (field pr0 x) (field pr0 y)) (+ (field pr0 z) (field pr0 w))))
        (when active_d1
          (decl float4 kv1)
          ,@lk1
          (decl float4 pr1 (* qv1 kv1))
          (set! dot (+ dot (+ (+ (field pr1 x) (field pr1 y)) (+ (field pr1 z) (field pr1 w))))))
        (when active_d2
          (decl float4 kv2)
          ,@lk2
          (decl float4 pr2 (* qv2 kv2))
          (set! dot (+ dot (+ (+ (field pr2 x) (field pr2 y)) (+ (field pr2 z) (field pr2 w))))))
        (when active_d3
          (decl float4 kv3)
          ,@lk3
          (decl float4 pr3 (* qv3 kv3))
          (set! dot (+ dot (+ (+ (field pr3 x) (field pr3 y)) (+ (field pr3 z) (field pr3 w))))))
        (set! dot (+ dot (call simd_shuffle_down dot (int 16))))
        (set! dot (+ dot (call simd_shuffle_down dot (int 8))))
        (set! dot (+ dot (call simd_shuffle_down dot (int 4))))
        (set! dot (+ dot (call simd_shuffle_down dot (int 2))))
        (set! dot (+ dot (call simd_shuffle_down dot (int 1))))
        (set! dot (call simd_broadcast dot (int 0)))
        (decl float score (* dot inv_sqrt_hd))
        (when (> (field p attn_softcap) 0.0)
          (set! score (call kont_softcap_f32 score (field p attn_softcap))))
        (decl float new_max (?: (> score rmax) score rmax))
        (decl float scale_old (?: (== rsum 0.0) 0.0 (expf (- rmax new_max))))
        (decl float weight_t (expf (- score new_max)))
        (set! rsum (+ (* rsum scale_old) weight_t))
        (set! rmax new_max)
        (when active_d0
          ,@lv0
          (set! out_v0 (+ (* out_v0 scale_old) (* weight_t vv0))))
        (when active_d1
          ,@lv1
          (set! out_v1 (+ (* out_v1 scale_old) (* weight_t vv1))))
        (when active_d2
          ,@lv2
          (set! out_v2 (+ (* out_v2 scale_old) (* weight_t vv2))))
        (when active_d3
          ,@lv3
          (set! out_v3 (+ (* out_v3 scale_old) (* weight_t vv3))))))))

(def (%paged-gqa-reduce-stmts)
  (gpu-dsl-stmts #f
    (when (== lane 0)
      (set! (ref tg_max sg) rmax)
      (set! (ref tg_sum sg) rsum))
    (set! (ref2 tg_out0 sg lane) out_v0)
    (when active_d1 (set! (ref2 tg_out1 sg lane) out_v1))
    (when active_d2 (set! (ref2 tg_out2 sg lane) out_v2))
    (when active_d3 (set! (ref2 tg_out3 sg lane) out_v3))
    (tg-barrier)
    (when (and (== sg 0) active_d0)
      (decl float g_max (neg FLT_MAX))
      (for (decl uint s 0) (< s 8) (++ s)
        (when (and (> (ref tg_sum s) 0.0) (> (ref tg_max s) g_max))
          (set! g_max (ref tg_max s))))
      (decl float g_sum 0.0)
      (decl float4 g_out0 (call float4 0.0))
      (decl float4 g_out1 (call float4 0.0))
      (decl float4 g_out2 (call float4 0.0))
      (decl float4 g_out3 (call float4 0.0))
      (for (decl uint s 0) (< s 8) (++ s)
        (when (> (ref tg_sum s) 0.0)
          (decl float sc (expf (- (ref tg_max s) g_max)))
          (set! g_sum (+ g_sum (* (ref tg_sum s) sc)))
          (set! g_out0 (+ g_out0 (* (ref2 tg_out0 s lane) sc)))
          (when active_d1 (set! g_out1 (+ g_out1 (* (ref2 tg_out1 s lane) sc))))
          (when active_d2 (set! g_out2 (+ g_out2 (* (ref2 tg_out2 s lane) sc))))
          (when active_d3 (set! g_out3 (+ g_out3 (* (ref2 tg_out3 s lane) sc))))))
      (set! (deref-cast (device float4*) (+ OUT (* b (field p H)) (* h (field p head_dim)) d0)) (/ g_out0 g_sum))
      (when active_d1
        (set! (deref-cast (device float4*) (+ OUT (* b (field p H)) (* h (field p head_dim)) d1)) (/ g_out1 g_sum)))
      (when active_d2
        (set! (deref-cast (device float4*) (+ OUT (* b (field p H)) (* h (field p head_dim)) d2)) (/ g_out2 g_sum)))
      (when active_d3
        (set! (deref-cast (device float4*) (+ OUT (* b (field p H)) (* h (field p head_dim)) d3)) (/ g_out3 g_sum))))))

(def (stage-msl-paged-cow-gqa (kv-mode : :fixnum) (dim : :fixnum := 128)) => staged-msl-kernel
  (let* ((op (case kv-mode ((0) "paged_cow_gqa") ((1) "paged_cow_gqa_f16") (else "paged_cow_gqa_q8_0")))
         (fn (string-append "kont_msl_" op))
         (slab-ty (case kv-mode ((0) '(device const float*)) ((1) '(device const half*)) (else '(device const uchar*))))
         (per-slot-stmt
           (if (fx= kv-mode 2)
             (gpu-dsl-stmts #f (decl ulong per_slot (call ulong (+ (* 2 (field p KV)) (* 4 kv_groups)))))
             (gpu-dsl-stmts #f (decl ulong per_slot (* (ul 2) (call ulong (field p KV))))))))
    (%ac-finalize op fn dim (list +rope-scatter-params-cst+ +softcap-helper-cst+)
      `(((device const float*) Q (buffer 0))
        (,slab-ty slab_mem (buffer 1))
        ((device const int*) page_table (buffer 2))
        ((device const uint*) positions (buffer 3))
        ((device float*) OUT (buffer 4))
        ((constant RopeScatterParams&) p (buffer 5))
        (uint2 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup))
      (gpu-dsl-stmts #f
        (tg-array float tg_max 8)
        (tg-array float tg_sum 8)
        (tg-array2 float4 tg_out0 8 32)
        (tg-array2 float4 tg_out1 8 32)
        (tg-array2 float4 tg_out2 8 32)
        (tg-array2 float4 tg_out3 8 32)
        (decl uint h (field tgid x))
        (decl uint b (field tgid y))
        (when (or (>= b (field p B)) (>= h (field p n_heads))) (return))
        (decl uint pos (ref positions b))
        (decl uint kv_mul (/ (field p n_heads) (field p n_kv_heads)))
        (decl uint kvh (/ h kv_mul))
        (decl float inv_sqrt_hd (/ 1.0 (sqrtf (call float (field p head_dim)))))
        (decl uint kv_groups (shr (field p KV) 5))
        ,@per-slot-stmt
        (decl ulong per_layer (* (call ulong (field p tokens_per_block)) per_slot))
        (decl uint q_base (+ (* b (field p H)) (* h (field p head_dim))))
        (decl uint sg (shr tid 5))
        (decl uint lane (bit-and tid 31))
        (decl uint d0 (shl lane 2))
        (decl uint d1 (+ 128 d0))
        (decl uint d2 (+ 256 d0))
        (decl uint d3 (+ 384 d0))
        (decl bool active_d0 (< d0 (field p head_dim)))
        (decl bool active_d1 (< d1 (field p head_dim)))
        (decl bool active_d2 (< d2 (field p head_dim)))
        (decl bool active_d3 (< d3 (field p head_dim)))
        (decl uint elem0 (+ (* kvh (field p head_dim)) d0))
        (decl uint g_idx0 (shr elem0 5))
        (decl uint elem1 (+ (* kvh (field p head_dim)) d1))
        (decl uint g_idx1 (shr elem1 5))
        (decl uint elem2 (+ (* kvh (field p head_dim)) d2))
        (decl uint g_idx2 (shr elem2 5))
        (decl uint elem3 (+ (* kvh (field p head_dim)) d3))
        (decl uint g_idx3 (shr elem3 5))
        (decl float4 qv0 (?: active_d0 (deref-cast (device const float4*) (+ Q q_base d0)) (call float4 0.0)))
        (decl float4 qv1 (?: active_d1 (deref-cast (device const float4*) (+ Q q_base d1)) (call float4 0.0)))
        (decl float4 qv2 (?: active_d2 (deref-cast (device const float4*) (+ Q q_base d2)) (call float4 0.0)))
        (decl float4 qv3 (?: active_d3 (deref-cast (device const float4*) (+ Q q_base d3)) (call float4 0.0)))
        (decl float4 out_v0 (call float4 0.0))
        (decl float4 out_v1 (call float4 0.0))
        (decl float4 out_v2 (call float4 0.0))
        (decl float4 out_v3 (call float4 0.0))
        (decl float rmax (neg FLT_MAX))
        (decl float rsum 0.0)
        ,@(%paged-gqa-loop-stmts kv-mode)
        ,@(%paged-gqa-reduce-stmts)))))

;;; 7. Residual Add
(def (stage-msl-residual-add (dim : :fixnum := 5120)) => staged-msl-kernel
  (%ac-finalize "residual_add" "kont_msl_residual_add" dim '()
    '(((device float*) X (buffer 0))
      ((device const float*) DX (buffer 1))
      ((constant uint&) len (buffer 2))
      (uint gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (when (< gid len)
        (set! (ref X gid) (+ (ref X gid) (ref DX gid)))))))

;;; 8. SwiGLU
(def (stage-msl-swiglu (dim : :fixnum := 5120)) => staged-msl-kernel
  (%ac-finalize "swiglu" "kont_msl_swiglu" dim '()
    '(((device float*) HB (buffer 0))
      ((device const float*) HB2 (buffer 1))
      ((constant uint&) len (buffer 2))
      (uint gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (when (< gid len)
        (decl float g (ref HB gid))
        (set! (ref HB gid) (* (/ g (+ 1.0 (expf (neg g)))) (ref HB2 gid)))))))

;;; 9. Fused ResidualAdd + 0-ULP RMSNorm (uses `RmsParams` from base part)
(def (stage-msl-residual-add-rmsnorm-0ulp (dim : :fixnum := 5120)) => staged-msl-kernel
  (%ac-finalize "residual_add_rmsnorm_0ulp" "kont_msl_residual_add_rmsnorm_0ulp" dim '()
    '(((device float*) X (buffer 0))
      ((device const float*) Add (buffer 1))
      ((device const float*) weight (buffer 2))
      ((device float*) Y (buffer 3))
      ((constant RmsParams&) p (buffer 4))
      (uint b threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup))
    (gpu-dsl-stmts #f
      (when (>= b (field p B)) (return))
      (tg-array float sdata 256)
      (decl ulong base (* (call ulong b) (call ulong (field p H))))
      (decl float partial 0.0)
      (for (decl uint i tid) (< i (field p H)) (+= i 256)
        (decl float v (+ (ref X (+ base i)) (ref Add (+ base i))))
        (set! (ref X (+ base i)) v)
        (set! partial (+ partial (* v v))))
      (set! (ref sdata tid) partial)
      (tg-barrier)
      (for (decl uint stride 128) (> stride 0) (set! stride (shr stride 1))
        (when (< tid stride)
          (set! (ref sdata tid) (+ (ref sdata tid) (ref sdata (+ tid stride)))))
        (tg-barrier))
      (decl float inv_rms (/ 1.0 (sqrtf (+ (/ (ref sdata 0) (call float (field p H))) (field p eps)))))
      (for (decl uint i tid) (< i (field p H)) (+= i 256)
        (set! (ref Y (+ base i)) (* (* (ref X (+ base i)) inv_rms) (ref weight i)))))))

;;; 10. 152k Vocab Bitset Argmax
(def (stage-msl-bitset-argmax (dim : :fixnum := 152064)) => staged-msl-kernel
  (let ((i32-max (c-number "0x7fffffff")))
    (%ac-finalize "bitset_argmax" "kont_msl_bitset_argmax" dim (list +argmax-params-cst+)
      '(((device const float*) logits (buffer 0))
        ((device const uint64_t*) mask_words (buffer 1))
        ((device const uint*) has_mask (buffer 2))
        ((device int*) out_tokens (buffer 3))
        ((constant ArgmaxParams&) p (buffer 4))
        (uint b threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup))
      (gpu-dsl-stmts #f
        (when (>= b (field p B)) (return))
        (tg-array float s_val 256)
        (tg-array int s_idx 256)
        (decl (device const float*) row (+ logits (* b (field p V))))
        (decl uint masked (ref has_mask b))
        (decl (device const uint64_t*) mw (+ mask_words (* b (field p n_words))))
        (decl float best_v (neg FLT_MAX))
        (decl int best_i (int 0))
        (decl bool found false)
        (for (decl uint v tid) (< v (field p V)) (+= v 256)
          (decl bool allowed true)
          (when (!= masked 0)
            (decl uint64_t w (ref mw (shr v 6)))
            (set! allowed (!= (bit-and (shr w (bit-and v 63)) (ul 1)) (ul 0))))
          (when allowed
            (decl float val (ref row v))
            (when (or (== found false) (> val best_v) (and (== val best_v) (< (call int v) best_i)))
              (set! best_v val)
              (set! best_i (call int v))
              (set! found true))))
        (set! (ref s_val tid) (?: found best_v (neg FLT_MAX)))
        (set! (ref s_idx tid) (?: found best_i ,i32-max))
        (tg-barrier)
        (for (decl uint stride 128) (> stride 0) (set! stride (shr stride 1))
          (when (< tid stride)
            (decl float v0 (ref s_val tid))
            (decl int i0 (ref s_idx tid))
            (decl float v1 (ref s_val (+ tid stride)))
            (decl int i1 (ref s_idx (+ tid stride)))
            (decl bool pick1 false)
            (if (and (== i0 ,i32-max) (!= i1 ,i32-max))
              ((set! pick1 true))
              ((when (!= i1 ,i32-max)
                 (when (or (> v1 v0) (and (== v1 v0) (< i1 i0)))
                   (set! pick1 true)))))
            (when pick1
              (set! (ref s_val tid) v1)
              (set! (ref s_idx tid) i1)))
          (tg-barrier))
        (when (== tid 0)
          (set! (ref out_tokens b) (?: (== (ref s_idx 0) ,i32-max) (int 0) (ref s_idx 0))))))))

;;; 11. Selective Final-Token Logits Gather
(def (stage-msl-gather-rows-f32 (dim : :fixnum := 5120)) => staged-msl-kernel
  (%ac-finalize "gather_rows_f32" "kont_msl_gather_rows_f32" dim (list +gather-rows-params-cst+)
    '(((device const float*) src (buffer 0))
      ((device float*) dst (buffer 1))
      ((device const uint*) src_idx (buffer 2))
      ((constant GatherRowsParams&) p (buffer 3))
      (uint2 gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (decl uint h (field gid x))
      (decl uint k (field gid y))
      (when (or (>= k (field p K)) (>= h (field p H))) (return))
      (decl uint s (ref src_idx k))
      (set! (ref dst (+ (* k (field p H)) h)) (ref src (+ (* s (field p H)) h))))))

;;; 12. 0-ULP GeGLU-tanh (overflow-free exp-based tanh matching C11 at 0-ULP)
(def (stage-msl-geglu (dim : :fixnum := 5120)) => staged-msl-kernel
  (%ac-finalize "geglu" "kont_msl_geglu" dim '()
    '(((device float*) HB (buffer 0))
      ((device const float*) HB2 (buffer 1))
      ((constant uint&) len (buffer 2))
      (uint gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (when (< gid len)
        (decl float g (ref HB gid))
        (decl float z (* 0.7978845608028654 (+ g (* 0.044715 g g g))))
        (decl float th)
        (if (>= z 0.0)
          ((decl float e (expf (* -2.0 z)))
           (set! th (/ (- 1.0 e) (+ 1.0 e))))
          ((decl float e (expf (* 2.0 z)))
           (set! th (/ (- e 1.0) (+ e 1.0)))))
        (set! (ref HB gid) (* (* 0.5 g (+ 1.0 th)) (ref HB2 gid)))))))

;;; 13. In-place F32 Vector Scale
(def (stage-msl-scale-inplace-f32 (dim : :fixnum := 5120)) => staged-msl-kernel
  (%ac-finalize "scale_inplace_f32" "kont_msl_scale_inplace_f32" dim
    (list +scale-params-cst+)
    '(((device float*) X (buffer 0))
      ((constant ScaleParams&) p (buffer 1))
      (uint gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (when (< gid (field p len))
        (set! (ref X gid) (* (ref X gid) (field p scale)))))))

;;; 14. In-place F32 Logit Softcap (overflow-free exp-based tanh matching C11)
(def (stage-msl-softcap-inplace-f32 (dim : :fixnum := 5120)) => staged-msl-kernel
  (%ac-finalize "softcap_inplace_f32" "kont_msl_softcap_inplace_f32" dim
    (list +softcap-params-cst+ +softcap-helper-cst+)
    '(((device float*) X (buffer 0))
      ((constant SoftcapParams&) p (buffer 1))
      (uint gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (when (< gid (field p len))
        (set! (ref X gid) (call kont_softcap_f32 (ref X gid) (field p cap)))))))
