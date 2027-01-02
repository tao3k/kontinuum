;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL MLA/DSA & Dense AMX Metal Kernels
;;; (`kernel/tile-pipeline/features/attention-moe-ast/mla-moe-ast.ss`, ADR-0071 Pillar III Domain E):
;;;   Single-source AST replacement for `csrc/backends/metal/shaders_mla_moe.h`
;;;   (616L, 7 kernels, `omit-std-header? = #t`), concatenated after Domain D
;;;   (`shaders_dequant_traits.gen.h`, providing `kont_load16_*`,
;;;   `kont_simd_reduce_sum_0ulp`, `kont_read_wt_elem_8dt`):
;;;     - Shared structs: `MlaParams`, `MoeRouterParams`, `MoeGroupedGemmParams`,
;;;       `DenseGemmParams`, `MoETileDesc`, `MoeIndirectArgs`
;;;     - Shared helper: `mla_read_latent_elem`
;;;     - 7 kernels:
;;;         1. `kont_msl_mla_dense_f32_1sg_8x16`
;;;         2. `kont_msl_mla_dense_f32_32x64`
;;;         3. `kont_msl_mla_dense_q4_f32_1sg_8x16`
;;;         4. `kont_msl_mla_dense_q4_f32_32x64`
;;;         5. `kont_msl_mla_q_rope_inplace_0ulp`
;;;         6. `kont_msl_mla_norm_rope_scatter_0ulp`
;;;         7. `kont_msl_mla_absorbed_attn_split8_0ulp`
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export +mla-params-cst+
        +moe-router-params-cst+
        +moe-grouped-gemm-params-cst+
        +dense-gemm-params-cst+
        +moe-tile-desc-cst+
        +moe-indirect-args-cst+
        +mla-read-latent-elem-cst+
        +mla-moe-shared-decls-cst+
        +mla-moe-10dt-loaders+
        stage-msl-mla-dense-f32-1sg-8x16
        stage-msl-mla-dense-f32-32x64
        stage-msl-mla-dense-q4-f32-1sg-8x16
        stage-msl-mla-dense-q4-f32-32x64
        stage-msl-mla-q-rope-inplace-0ulp
        stage-msl-mla-norm-rope-scatter-0ulp
        stage-msl-mla-absorbed-attn-split8-0ulp
        mla-moe-bundle-entries)

(def +mla-moe-10dt-loaders+
  '((f32      . kont_load16_f32)
    (f16      . kont_load16_f16)
    (q4_0     . kont_load16_q4_0)
    (bf16     . kont_load16_bf16)
    (fp8_e4m3 . kont_load16_fp8_e4m3)
    (q8_0     . kont_load16_q8_0)
    (q4_k     . kont_load16_q4_km)
    (q6_k     . kont_load16_q6_k)
    (mxfp4    . kont_load16_mxfp4)
    (ptq1_0   . kont_load16_ptq1)))

(def (%mm-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%mm-finalize op fn-name dim helpers params body)
  (%mm-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        ,@helpers
        (kernel ,fn-name ,params ,@body))
      #f)))

;;; =========================================================================
;;; Shared Structs & Inline Latent Reader
;;; =========================================================================

(def +mla-params-cst+
  (car (gpu-dsl-stmts #f
         (struct MlaParams
           (ulong q4_off_uk) (ulong q4_off_uv)
           (uint B) (uint H) (uint n_heads) (uint r_kv)
           (uint d_nope) (uint d_rope) (uint d_v) (uint latent_dim)
           (uint n_layers) (uint layer)
           (uint tokens_per_block) (uint max_blocks_per_seq)
           (uint block_bytes) (uint slot_bytes) (uint kv_dtype)
           (uint rope_neox) (uint sparse_topk_blocks)
           (uint dt_uk) (uint dt_uv) (uint amx_proj_flags)
           (float rope_theta) (float rms_eps)))))

(def +moe-router-params-cst+
  (car (gpu-dsl-stmts #f
         (struct MoeRouterParams
           (uint B) (uint H) (uint E) (uint K)
           (uint F_exp) (uint F_sh) (uint norm_topk) (uint routing_kind)))))

(def +moe-grouped-gemm-params-cst+
  (car (gpu-dsl-stmts #f
         (struct MoeGroupedGemmParams
           (ulong q4_qs_off) (uint N_per_exp) (uint K_in)
           (uint N_tot) (uint K_topk) (uint mode) (uint _pad)))))

(def +dense-gemm-params-cst+
  (car (gpu-dsl-stmts #f
         (struct DenseGemmParams
           (ulong q4_qs_off) (uint B) (uint N) (uint K) (uint _pad)))))

(def +moe-tile-desc-cst+
  (car (gpu-dsl-stmts #f
         (struct MoETileDesc
           (uint expert_id) (uint slot_start) (uint m_tile) (uint _pad)))))

(def +moe-indirect-args-cst+
  (car (gpu-dsl-stmts #f
         (struct MoeIndirectArgs
           (uint tg_x) (uint tg_y) (uint tg_z) (uint _pad)))))

(def +mla-read-latent-elem-cst+
  (gpu-dsl-inline #f float mla_read_latent_elem
    (((device const uchar*) sp) (uint L) (uint kv_dtype) (uint idx))
    (if (== kv_dtype 6)
      ((decl (device const char*) qs (cast (device const char*) sp))
       (decl (device const half*) sc (cast (device const half*) (+ sp L)))
       (return (* (call float (ref qs idx)) (call float (ref sc (shr idx 5))))))
      ((when (== kv_dtype 1)
         (return (call float (ref (cast (device const half*) sp) idx))))))
    (return (ref (cast (device const float*) sp) idx))))

(def +mla-moe-shared-decls-cst+
  (list +mla-params-cst+
        +moe-router-params-cst+
        +moe-grouped-gemm-params-cst+
        +dense-gemm-params-cst+
        +moe-tile-desc-cst+
        +moe-indirect-args-cst+
        +mla-read-latent-elem-cst+))

;;; =========================================================================
;;; 1. Parametric Full-FP32 AMX Dense Kernels (1sg_8x16 & 32x64)
;;; =========================================================================

(def (%dense-1sg-8x16-body (loader-sym : :symbol))
  (gpu-dsl-stmts #f
    (tg-array2 float sA 8 36)
    (tg-array2 float sW 16 36)
    (decl uint b0 (* (field tgid y) 8))
    (decl uint n0 (* (field tgid x) 16))
    (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
    (decl uint nr (call min (u 8) (- (field p B) b0)))
    (for (decl uint r nr) (< r 8) (++ r)
      (set! (ref2 sA r lane) 0.0))
    (decl simdgroup_float8x8 c0 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (decl simdgroup_float8x8 c1 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (decl uint rw (shr lane 1))
    (decl uint hw (bit-and lane 1))
    (decl uint ng (+ n0 rw))
    (for (decl uint k_base 0) (< k_base (field p K)) (+= k_base 32)
      (decl bool vk (< (+ k_base lane) (field p K)))
      (for (decl uint r 0) (< r nr) (++ r)
        (set! (ref2 sA r lane)
              (?: vk (ref A (+ (* (call ulong (+ b0 r)) (call ulong (field p K)))
                               (call ulong (+ k_base lane))))
                  0.0)))
      (call-stmt ,loader-sym W (field p q4_qs_off) ng (field p N) k_base (field p K) hw
                 (addr (ref2 sW rw (shl hw 4))))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 32) (+= ks 8)
        (decl simdgroup_float8x8 a_m)
        (decl simdgroup_float8x8 w0)
        (decl simdgroup_float8x8 w1)
        (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) (int 36))
        (call-stmt simdgroup_load w0  (addr (ref2 sW 0 ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load w1  (addr (ref2 sW 8 ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_multiply_accumulate c0 a_m w0 c0)
        (call-stmt simdgroup_multiply_accumulate c1 a_m w1 c1))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup))
    (decl (threadgroup float*) sOut (addr (ref2 sW 0 0)))
    (call-stmt simdgroup_store c0 (+ sOut 0) (int 16))
    (call-stmt simdgroup_store c1 (+ sOut 8) (int 16))
    (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
    (for (decl uint idx lane) (< idx (* nr 16)) (+= idx 32)
      (decl uint r (shr idx 4))
      (decl uint c (bit-and idx 15))
      (when (< (+ n0 c) (field p N))
        (set! (ref C (+ (* (call ulong (+ b0 r)) (call ulong (field p N))) (call ulong (+ n0 c))))
              (ref sOut idx))))))

(def (%dense-32x64-kloop-stmts (loader-sym : :symbol))
  (gpu-dsl-stmts #f
    (for (decl uint k_base 0) (< k_base (field p K)) (+= k_base 32)
      (when va
        (if (and (== (bit-and (field p K) 3) 0) (< (+ k_base ca 7) (field p K)))
          ((set! (deref-cast (threadgroup float4*) (addr (ref2 sA ra (+ ca 0))))
                 (deref-cast (device const float4*) (+ A (* (call ulong bg) (call ulong (field p K))) (call ulong (+ k_base ca 0)))))
           (set! (deref-cast (threadgroup float4*) (addr (ref2 sA ra (+ ca 4))))
                 (deref-cast (device const float4*) (+ A (* (call ulong bg) (call ulong (field p K))) (call ulong (+ k_base ca 4))))))
          ((for (decl uint j 0) (< j 8) (++ j)
             (set! (ref2 sA ra (+ ca j))
                   (?: (< (+ k_base ca j) (field p K))
                       (ref A (+ (* (call ulong bg) (call ulong (field p K))) (call ulong (+ k_base ca j))))
                       0.0))))))
      (call-stmt ,loader-sym W (field p q4_qs_off) ng (field p N) k_base (field p K) hw
                 (addr (ref2 sW rw (shl hw 4))))
      (tg-barrier)
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 32) (+= ks 8)
        (decl simdgroup_float8x8 a0) (decl simdgroup_float8x8 a1)
        (decl simdgroup_float8x8 w0) (decl simdgroup_float8x8 w1)
        (decl simdgroup_float8x8 w2) (decl simdgroup_float8x8 w3)
        (call-stmt simdgroup_load a0 (addr (ref2 sA (+ sg_m 0) ks)) (int 36))
        (call-stmt simdgroup_load a1 (addr (ref2 sA (+ sg_m 8) ks)) (int 36))
        (call-stmt simdgroup_load w0 (addr (ref2 sW (+ sg_n 0) ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load w1 (addr (ref2 sW (+ sg_n 8) ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load w2 (addr (ref2 sW (+ sg_n 16) ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load w3 (addr (ref2 sW (+ sg_n 24) ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_multiply_accumulate c00 a0 w0 c00)
        (call-stmt simdgroup_multiply_accumulate c01 a0 w1 c01)
        (call-stmt simdgroup_multiply_accumulate c02 a0 w2 c02)
        (call-stmt simdgroup_multiply_accumulate c03 a0 w3 c03)
        (call-stmt simdgroup_multiply_accumulate c10 a1 w0 c10)
        (call-stmt simdgroup_multiply_accumulate c11 a1 w1 c11)
        (call-stmt simdgroup_multiply_accumulate c12 a1 w2 c12)
        (call-stmt simdgroup_multiply_accumulate c13 a1 w3 c13))
      (tg-barrier))))

(def (%dense-32x64-epilogue-stmts)
  (gpu-dsl-stmts #f
    (decl (threadgroup float*) sOut (addr (ref2 sW 0 0)))
    (call-stmt simdgroup_store c00 (+ sOut (* (+ sg_m 0) 64) sg_n 0)  (int 64))
    (call-stmt simdgroup_store c01 (+ sOut (* (+ sg_m 0) 64) sg_n 8)  (int 64))
    (call-stmt simdgroup_store c02 (+ sOut (* (+ sg_m 0) 64) sg_n 16) (int 64))
    (call-stmt simdgroup_store c03 (+ sOut (* (+ sg_m 0) 64) sg_n 24) (int 64))
    (call-stmt simdgroup_store c10 (+ sOut (* (+ sg_m 8) 64) sg_n 0)  (int 64))
    (call-stmt simdgroup_store c11 (+ sOut (* (+ sg_m 8) 64) sg_n 8)  (int 64))
    (call-stmt simdgroup_store c12 (+ sOut (* (+ sg_m 8) 64) sg_n 16) (int 64))
    (call-stmt simdgroup_store c13 (+ sOut (* (+ sg_m 8) 64) sg_n 24) (int 64))
    (tg-barrier)
    (when va
      (decl uint co (shl (bit-and tid 3) 4))
      (for (decl uint j 0) (< j 16) (++ j)
        (when (< (+ n0 co j) (field p N))
          (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 co j))))
                (ref sOut (+ (* ra 64) co j))))))))

(def (%dense-32x64-body (loader-sym : :symbol))
  (let ((kloop (%dense-32x64-kloop-stmts loader-sym))
        (epi   (%dense-32x64-epilogue-stmts)))
    (gpu-dsl-stmts #f
      (tg-array2 float sA 32 36)
      (tg-array2 float sW 64 36)
      (decl uint b0 (* (field tgid y) 32))
      (decl uint n0 (* (field tgid x) 64))
      (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
      (decl simdgroup_float8x8 c00 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 c01 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 c02 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 c03 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 c10 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 c11 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 c12 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 c13 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl uint sg_m (* (shr sg 1) 16))
      (decl uint sg_n (* (bit-and sg 1) 32))
      (decl uint ra (shr tid 2))
      (decl uint ca (shl (bit-and tid 3) 3))
      (decl uint bg (+ b0 ra))
      (decl bool va (< bg (field p B)))
      (when (== va false)
        (set! (deref-cast (threadgroup float4*) (addr (ref2 sA ra (+ ca 0)))) (call float4 0.0))
        (set! (deref-cast (threadgroup float4*) (addr (ref2 sA ra (+ ca 4)))) (call float4 0.0)))
      (decl uint rw (shr tid 1))
      (decl uint hw (bit-and tid 1))
      (decl uint ng (+ n0 rw))
      ,@kloop
      ,@epi)))

(def (stage-msl-mla-dense-f32-1sg-8x16 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%mm-finalize "mla_dense_f32_1sg_8x16" "kont_msl_mla_dense_f32_1sg_8x16" dim
    +mla-moe-shared-decls-cst+
    '(((device const float*) A (buffer 0)) ((device const uchar*) W (buffer 1))
      ((device float*) C (buffer 2)) ((constant DenseGemmParams&) p (buffer 3))
      (uint2 tgid threadgroup_position_in_grid) (uint lane thread_index_in_simdgroup))
    (%dense-1sg-8x16-body 'kont_load16_f32)))

(def (stage-msl-mla-dense-f32-32x64 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%mm-finalize "mla_dense_f32_32x64" "kont_msl_mla_dense_f32_32x64" dim
    +mla-moe-shared-decls-cst+
    '(((device const float*) A (buffer 0)) ((device const uchar*) W (buffer 1))
      ((device float*) C (buffer 2)) ((constant DenseGemmParams&) p (buffer 3))
      (uint2 tgid threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup)
      (uint sg simdgroup_index_in_threadgroup))
    (%dense-32x64-body 'kont_load16_f32)))

(def (stage-msl-mla-dense-q4-f32-1sg-8x16 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%mm-finalize "mla_dense_q4_f32_1sg_8x16" "kont_msl_mla_dense_q4_f32_1sg_8x16" dim
    +mla-moe-shared-decls-cst+
    '(((device const float*) A (buffer 0)) ((device const uchar*) W (buffer 1))
      ((device float*) C (buffer 2)) ((constant DenseGemmParams&) p (buffer 3))
      (uint2 tgid threadgroup_position_in_grid) (uint lane thread_index_in_simdgroup))
    (%dense-1sg-8x16-body 'kont_load16_q4_0)))

(def (stage-msl-mla-dense-q4-f32-32x64 (dim : :fixnum := 4096)) => staged-msl-kernel
  (%mm-finalize "mla_dense_q4_f32_32x64" "kont_msl_mla_dense_q4_f32_32x64" dim
    +mla-moe-shared-decls-cst+
    '(((device const float*) A (buffer 0)) ((device const uchar*) W (buffer 1))
      ((device float*) C (buffer 2)) ((constant DenseGemmParams&) p (buffer 3))
      (uint2 tgid threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup)
      (uint sg simdgroup_index_in_threadgroup))
    (%dense-32x64-body 'kont_load16_q4_0)))

;;; =========================================================================
;;; 2. Parallel MLA Decoupled Q-RoPE & Compressed Latent RMSNorm/RoPE/Scatter
;;; =========================================================================

(def (stage-msl-mla-q-rope-inplace-0ulp (dim : :fixnum := 4096)) => staged-msl-kernel
  (%mm-finalize "mla_q_rope_inplace_0ulp" "kont_msl_mla_q_rope_inplace_0ulp" dim
    +mla-moe-shared-decls-cst+
    '(((device float*) Q_buf (buffer 0))
      ((device const uint*) pos_buf (buffer 1))
      ((constant MlaParams&) p (buffer 2))
      (uint2 tgid threadgroup_position_in_grid)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (decl uint h (field tgid x))
      (decl uint b (field tgid y))
      (when (or (>= h (field p n_heads)) (>= b (field p B))) (return))
      (decl uint q_hd (+ (field p d_nope) (field p d_rope)))
      (decl (device float*) qh (+ Q_buf (* (+ (* (call ulong b) (call ulong (field p n_heads))) (call ulong h)) (call ulong q_hd))))
      (decl uint pos (ref pos_buf b))
      (decl uint half_d (shr (field p d_rope) 1))
      (for (decl uint j lane) (< j half_d) (+= j 32)
        (decl float freq (/ 1.0 (call pow (field p rope_theta) (/ (* 2.0 (call float j)) (call float (field p d_rope))))))
        (decl float ang (* (call float pos) freq))
        (decl float cs (call cos ang))
        (decl float sn (call sin ang))
        (decl uint i0 (+ (field p d_nope) (?: (!= (field p rope_neox) 0) j (* 2 j))))
        (decl uint i1 (+ (field p d_nope) (?: (!= (field p rope_neox) 0) (+ j half_d) (+ (* 2 j) 1))))
        (decl float x0 (ref qh i0))
        (decl float x1 (ref qh i1))
        (set! (ref qh i0) (- (* x0 cs) (* x1 sn)))
        (set! (ref qh i1) (+ (* x0 sn) (* x1 cs)))))))

(def (%mla-norm-rope-phase1-stmts)
  (gpu-dsl-stmts #f
    (decl uint b tgid)
    (when (>= b (field p B)) (return))
    (decl (device const float*) ckv (+ ckv_buf (* (call ulong b) (call ulong (field p r_kv)))))
    (decl (device const float*) kpe (+ kpe_buf (* (call ulong b) (call ulong (field p d_rope)))))
    (decl (device float*) lat (+ lat_buf (* (call ulong b) (call ulong (field p latent_dim)))))
    (tg-array float s_ss 8)
    (decl float ssq 0.0)
    (for (decl uint r tid) (< r (field p r_kv)) (+= r 256)
      (decl float v (ref ckv r))
      (+= ssq (* v v)))
    (decl float sg_ss (call kont_simd_reduce_sum_0ulp ssq))
    (when (== lane 0) (set! (ref s_ss sg) sg_ss))
    (tg-barrier)
    (decl float total 0.0)
    (for (decl uint s 0) (< s 8) (++ s) (+= total (ref s_ss s)))
    (decl float inv (/ 1.0 (sqrtf (+ (/ total (call float (field p r_kv))) (field p rms_eps)))))
    (for (decl uint r tid) (< r (field p r_kv)) (+= r 256)
      (set! (ref lat r) (* (* (ref ckv r) inv) (ref kv_norm r))))
    (decl uint pos (ref pos_buf b))
    (decl uint half_d (shr (field p d_rope) 1))
    (for (decl uint j tid) (< j half_d) (+= j 256)
      (decl float freq (/ 1.0 (call pow (field p rope_theta) (/ (* 2.0 (call float j)) (call float (field p d_rope))))))
      (decl float ang (* (call float pos) freq))
      (decl float cs (call cos ang))
      (decl float sn (call sin ang))
      (decl uint k0 (?: (!= (field p rope_neox) 0) j (* 2 j)))
      (decl uint k1 (?: (!= (field p rope_neox) 0) (+ j half_d) (+ (* 2 j) 1)))
      (decl float x0 (ref kpe k0))
      (decl float x1 (ref kpe k1))
      (set! (ref lat (+ (field p r_kv) k0)) (- (* x0 cs) (* x1 sn)))
      (set! (ref lat (+ (field p r_kv) k1)) (+ (* x0 sn) (* x1 cs))))
    (dev-barrier)))

(def (%mla-norm-rope-scatter-stmts)
  (gpu-dsl-stmts #f
    (decl int bid (ref page_table (+ (* (call ulong b) (call ulong (field p max_blocks_per_seq)))
                                     (call ulong (/ pos (field p tokens_per_block))))))
    (decl uint sl (% pos (field p tokens_per_block)))
    (decl ulong layer_stride (* (call ulong (field p tokens_per_block)) (call ulong (field p slot_bytes))))
    (decl (device uchar*) sp (+ slab_bytes
                                (* (call ulong bid) (call ulong (field p block_bytes)))
                                (* (call ulong (field p layer)) layer_stride)
                                (* (call ulong sl) (call ulong (field p slot_bytes)))))
    (if (== (field p kv_dtype) 6)
      ((decl (device char*) qs (cast (device char*) sp))
       (decl (device half*) sc (cast (device half*) (+ sp (field p latent_dim))))
       (decl uint ng (shr (field p latent_dim) 5))
       (for (decl uint g sg) (< g ng) (+= g 8)
         (decl float v (ref lat (+ (* g 32) lane)))
         (decl float amax (call fabs v))
         (set! amax (call fmax amax (call simd_shuffle_down amax 16)))
         (set! amax (call fmax amax (call simd_shuffle_down amax 8)))
         (set! amax (call fmax amax (call simd_shuffle_down amax 4)))
         (set! amax (call fmax amax (call simd_shuffle_down amax 2)))
         (set! amax (call fmax amax (call simd_shuffle_down amax 1)))
         (set! amax (call simd_broadcast amax 0))
         (decl half dh (call half (/ amax 127.0)))
         (when (== lane 0) (set! (ref sc g) dh))
         (decl float df (call float dh))
         (decl float inv_d (?: (> df 0.0) (/ 1.0 df) 0.0))
         (decl int q (call clamp (call int (call rint (* v inv_d))) (int -127) (int 127)))
         (set! (ref qs (+ (* g 32) lane)) (call char q))))
      ((if (== (field p kv_dtype) 1)
         ((decl (device half*) hp (cast (device half*) sp))
          (for (decl uint i tid) (< i (field p latent_dim)) (+= i 256)
            (set! (ref hp i) (call half (ref lat i)))))
         ((decl (device float*) fp (cast (device float*) sp))
          (for (decl uint i tid) (< i (field p latent_dim)) (+= i 256)
            (set! (ref fp i) (ref lat i)))))))))

(def (stage-msl-mla-norm-rope-scatter-0ulp (dim : :fixnum := 4096)) => staged-msl-kernel
  (let ((p1 (%mla-norm-rope-phase1-stmts))
        (p2 (%mla-norm-rope-scatter-stmts)))
    (%mm-finalize "mla_norm_rope_scatter_0ulp" "kont_msl_mla_norm_rope_scatter_0ulp" dim
      +mla-moe-shared-decls-cst+
      '(((device const float*) ckv_buf (buffer 0))
        ((device const float*) kv_norm (buffer 1))
        ((device const float*) kpe_buf (buffer 2))
        ((device const uint*) pos_buf (buffer 3))
        ((device const int*) page_table (buffer 4))
        ((device uchar*) slab_bytes (buffer 5))
        ((device float*) lat_buf (buffer 6))
        ((constant MlaParams&) p (buffer 7))
        (uint tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint sg simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (append p1 p2))))

;;; =========================================================================
;;; 3. 256-Thread Split-8 Simdgroup Flash-MLA (Lean Theorem 107)
;;; =========================================================================

(def (%mla-attn-step-a-stmts)
  (gpu-dsl-stmts #f
    (decl uint h (field tgid x))
    (decl uint b (field tgid y))
    (when (or (>= h (field p n_heads)) (>= b (field p B))) (return))
    (decl uint q_hd (+ (field p d_nope) (field p d_rope)))
    (decl ulong hb_idx (+ (* (call ulong b) (call ulong (field p n_heads))) (call ulong h)))
    (decl (device const float*) q_nope (+ Q_buf (* hb_idx (call ulong q_hd))))
    (decl (device const float*) q_pe (+ q_nope (field p d_nope)))
    (decl (device float*) q_abs (+ qabs_buf (* hb_idx (call ulong (field p r_kv)))))
    (decl (device float*) o_lat (+ olat_buf (* hb_idx (call ulong (field p r_kv)))))
    (when (== (bit-and (field p amx_proj_flags) 1) 0)
      (for (decl uint r tid) (< r (field p r_kv)) (+= r 256)
        (decl float acc 0.0)
        (for (decl uint d 0) (< d (field p d_nope)) (++ d)
          (+= acc (* (call kont_read_wt_elem_8dt W_uk (field p q4_off_uk)
                           (+ (* h (field p d_nope)) d) r (field p r_kv) (field p dt_uk))
                     (ref q_nope d))))
        (set! (ref q_abs r) acc)))
    (decl uint pos (ref pos_buf b))
    (decl uint n_blocks (+ (/ pos (field p tokens_per_block)) 1))
    (decl bool sparse (and (>= (field p sparse_topk_blocks) 2) (> n_blocks (field p sparse_topk_blocks))))
    (decl float inv_sq (/ 1.0 (sqrtf (call float q_hd))))
    (decl ulong layer_stride (* (call ulong (field p tokens_per_block)) (call ulong (field p slot_bytes))))
    (decl (device const int*) pt_row (+ page_table (* (call ulong b) (call ulong (field p max_blocks_per_seq)))))
    (decl (device float*) blk_scores (+ blk_scores_buf (* hb_idx (call ulong (field p max_blocks_per_seq)))))
    (decl (device uchar*) blk_sel (+ blk_sel_buf (* hb_idx (call ulong (field p max_blocks_per_seq)))))
    (when sparse
      (for (decl uint blk tid) (< blk n_blocks) (+= blk 256)
        (set! (ref blk_sel blk) 0)))
    (dev-barrier)))

(def (%mla-attn-step-b-stmts)
  (gpu-dsl-stmts #f
    (when sparse
      (for (decl uint blk (+ 1 sg)) (< (+ blk 1) n_blocks) (+= blk 8)
        (decl int bid (ref pt_row blk))
        (decl (device const uchar*) sp (+ slab_bytes
                                          (* (call ulong bid) (call ulong (field p block_bytes)))
                                          (* (call ulong (field p layer)) layer_stride)))
        (decl float part 0.0)
        (for (decl uint r lane) (< r (field p r_kv)) (+= r 32)
          (+= part (* (ref q_abs r) (call mla_read_latent_elem sp (field p latent_dim) (field p kv_dtype) r))))
        (for (decl uint d lane) (< d (field p d_rope)) (+= d 32)
          (+= part (* (ref q_pe d) (call mla_read_latent_elem sp (field p latent_dim) (field p kv_dtype) (+ (field p r_kv) d)))))
        (decl float sc (call kont_simd_reduce_sum_0ulp part))
        (when (== lane 0) (set! (ref blk_scores blk) (* sc inv_sq))))
      (dev-barrier)
      (when (== tid 0)
        (set! (ref blk_sel 0) 1)
        (set! (ref blk_sel (- n_blocks 1)) 1)
        (for (decl uint pick 0) (< pick (- (field p sparse_topk_blocks) 2)) (++ pick)
          (decl uint best_b 1)
          (decl float best_s -3.402823466e+38)
          (decl bool found false)
          (for (decl uint blk 1) (< (+ blk 1) n_blocks) (++ blk)
            (when (!= (ref blk_sel blk) 0) (continue))
            (decl float sc (ref blk_scores blk))
            (when (or (== found false) (> sc best_s) (and (== sc best_s) (< blk best_b)))
              (set! best_s sc)
              (set! best_b blk)
              (set! found true)))
          (when found (set! (ref blk_sel best_b) 1))))
      (dev-barrier))))

(def (%mla-attn-step-c-stmts)
  (gpu-dsl-stmts #f
    (tg-array float s_olat 4096)
    (tg-array float s_m 8)
    (tg-array float s_l 8)
    (decl bool use_sram (<= (field p r_kv) 512))
    (decl (threadgroup float*) my_sram (addr (ref s_olat (* sg (field p r_kv)))))
    (decl (device float*) my_spill (+ sg_olat_spill (* (+ (* hb_idx (ul 8)) (call ulong sg)) (call ulong (field p r_kv)))))
    (if use_sram
      ((for (decl uint r lane) (< r (field p r_kv)) (+= r 32) (set! (ref my_sram r) 0.0)))
      ((for (decl uint r lane) (< r (field p r_kv)) (+= r 32) (set! (ref my_spill r) 0.0))))
    (decl float my_m -3.402823466e+38)
    (decl float my_l 0.0)
    (decl bool my_first true)
    (decl uint tok_idx 0)
    (for (decl uint blk 0) (< blk n_blocks) (++ blk)
      (when (and sparse (== (ref blk_sel blk) 0)) (continue))
      (decl int bid (ref pt_row blk))
      (decl uint sl_end (?: (== (+ blk 1) n_blocks) (+ (% pos (field p tokens_per_block)) 1) (field p tokens_per_block)))
      (decl ulong blk_base (+ (* (call ulong bid) (call ulong (field p block_bytes)))
                              (* (call ulong (field p layer)) layer_stride)))
      (for (decl uint sl 0) (< sl sl_end) (++ sl)
        (when (== (bit-and tok_idx 7) sg)
          (decl (device const uchar*) sp (+ slab_bytes blk_base (* (call ulong sl) (call ulong (field p slot_bytes)))))
          (decl float part 0.0)
          (for (decl uint r lane) (< r (field p r_kv)) (+= r 32)
            (+= part (* (ref q_abs r) (call mla_read_latent_elem sp (field p latent_dim) (field p kv_dtype) r))))
          (for (decl uint d lane) (< d (field p d_rope)) (+= d 32)
            (+= part (* (ref q_pe d) (call mla_read_latent_elem sp (field p latent_dim) (field p kv_dtype) (+ (field p r_kv) d)))))
          (decl float sc (* (call simd_broadcast (call kont_simd_reduce_sum_0ulp part) 0) inv_sq))
          (decl float new_m (?: my_first sc (call fmax my_m sc)))
          (decl float alpha (?: my_first 0.0 (expf (- my_m new_m))))
          (decl float beta (expf (- sc new_m)))
          (set! my_l (+ (* my_l alpha) beta))
          (if use_sram
            ((for (decl uint r lane) (< r (field p r_kv)) (+= r 32)
               (set! (ref my_sram r)
                     (+ (* (ref my_sram r) alpha)
                        (* beta (call mla_read_latent_elem sp (field p latent_dim) (field p kv_dtype) r))))))
            ((for (decl uint r lane) (< r (field p r_kv)) (+= r 32)
               (set! (ref my_spill r)
                     (+ (* (ref my_spill r) alpha)
                        (* beta (call mla_read_latent_elem sp (field p latent_dim) (field p kv_dtype) r)))))))
          (set! my_m new_m)
          (set! my_first false))
        (++ tok_idx)))
    (when (== lane 0)
      (set! (ref s_m sg) (?: my_first -3.402823466e+38 my_m))
      (set! (ref s_l sg) my_l))
    (call-stmt threadgroup_barrier (bit-or mem_flags::mem_threadgroup mem_flags::mem_device))))

(def (%mla-attn-step-de-stmts)
  (gpu-dsl-stmts #f
    (decl float g_m -3.402823466e+38)
    (decl bool any_m false)
    (for (decl uint s 0) (< s 8) (++ s)
      (when (> (ref s_l s) 0.0)
        (set! g_m (?: any_m (call fmax g_m (ref s_m s)) (ref s_m s)))
        (set! any_m true)))
    (array-decl float w_sg 8)
    (decl float g_l 0.0)
    (for (decl uint s 0) (< s 8) (++ s)
      (if (> (ref s_l s) 0.0)
        ((set! (ref w_sg s) (expf (- (ref s_m s) g_m)))
         (+= g_l (* (ref s_l s) (ref w_sg s))))
        ((set! (ref w_sg s) 0.0))))
    (decl float inv_gl (?: (> g_l 0.0) (/ 1.0 g_l) 0.0))
    (if use_sram
      ((for (decl uint r tid) (< r (field p r_kv)) (+= r 256)
         (decl float acc 0.0)
         (for (decl uint s 0) (< s 8) (++ s)
           (when (> (ref s_l s) 0.0)
             (+= acc (* (ref w_sg s) (ref s_olat (+ (* s (field p r_kv)) r))))))
         (set! (ref o_lat r) (* acc inv_gl))))
      ((decl (device float*) hb_spill (+ sg_olat_spill (* (* hb_idx (ul 8)) (call ulong (field p r_kv)))))
       (for (decl uint r tid) (< r (field p r_kv)) (+= r 256)
         (decl float acc 0.0)
         (for (decl uint s 0) (< s 8) (++ s)
           (when (> (ref s_l s) 0.0)
             (+= acc (* (ref w_sg s) (ref hb_spill (+ (* (call ulong s) (call ulong (field p r_kv))) r))))))
         (set! (ref o_lat r) (* acc inv_gl)))))
    (dev-barrier)
    (when (== (bit-and (field p amx_proj_flags) 2) 0)
      (decl (device float*) oh (+ out_buf (* (call ulong b) (call ulong (field p H))) (* (call ulong h) (call ulong (field p d_v)))))
      (for (decl uint d sg) (< d (field p d_v)) (+= d 8)
        (decl uint row (+ (* h (field p d_v)) d))
        (decl float part 0.0)
        (for (decl uint r lane) (< r (field p r_kv)) (+= r 32)
          (+= part (* (call kont_read_wt_elem_8dt W_uv (field p q4_off_uv) row r (field p r_kv) (field p dt_uv))
                      (ref o_lat r))))
        (decl float val (call kont_simd_reduce_sum_0ulp part))
        (when (== lane 0) (set! (ref oh d) val))))))

(def (stage-msl-mla-absorbed-attn-split8-0ulp (dim : :fixnum := 4096)) => staged-msl-kernel
  (let ((sa (%mla-attn-step-a-stmts))
        (sb (%mla-attn-step-b-stmts))
        (sc (%mla-attn-step-c-stmts))
        (sde (%mla-attn-step-de-stmts)))
    (%mm-finalize "mla_absorbed_attn_split8_0ulp" "kont_msl_mla_absorbed_attn_split8_0ulp" dim
      +mla-moe-shared-decls-cst+
      '(((device const float*) Q_buf (buffer 0))
        ((device const uchar*) W_uk (buffer 1))
        ((device const uchar*) W_uv (buffer 2))
        ((device const uint*) pos_buf (buffer 3))
        ((device const int*) page_table (buffer 4))
        ((device const uchar*) slab_bytes (buffer 5))
        ((device float*) out_buf (buffer 6))
        ((device float*) qabs_buf (buffer 7))
        ((device float*) olat_buf (buffer 8))
        ((device float*) blk_scores_buf (buffer 9))
        ((device uchar*) blk_sel_buf (buffer 10))
        ((device float*) sg_olat_spill (buffer 11))
        ((constant MlaParams&) p (buffer 12))
        (uint2 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint sg simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (append sa sb sc sde))))

(def (mla-moe-bundle-entries)
  (list
    (cons (stage-msl-mla-dense-f32-1sg-8x16)        "kont_msl_mla_dense_f32_1sg_8x16")
    (cons (stage-msl-mla-dense-f32-32x64)           "kont_msl_mla_dense_f32_32x64")
    (cons (stage-msl-mla-dense-q4-f32-1sg-8x16)     "kont_msl_mla_dense_q4_f32_1sg_8x16")
    (cons (stage-msl-mla-dense-q4-f32-32x64)        "kont_msl_mla_dense_q4_f32_32x64")
    (cons (stage-msl-mla-q-rope-inplace-0ulp)       "kont_msl_mla_q_rope_inplace_0ulp")
    (cons (stage-msl-mla-norm-rope-scatter-0ulp)    "kont_msl_mla_norm_rope_scatter_0ulp")
    (cons (stage-msl-mla-absorbed-attn-split8-0ulp) "kont_msl_mla_absorbed_attn_split8_0ulp")))
