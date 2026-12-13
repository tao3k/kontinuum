;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Fused 0-ULP Sparse MoE Kernels
;;; (`kernel/tile-pipeline/features/attention-moe-ast/moe-fused-ast.ss`, ADR-0071 Pillar III Domain E):
;;;   Single-source AST replacement for `csrc/backends/metal/shaders_moe_fused.h`
;;;   (429L, 4 kernel families / 31 entry points, `omit-std-header? = #t`),
;;;   concatenated after Domain D (`shaders_dequant_traits.gen.h`) and
;;;   `mla-moe-ast.ss` (`shaders_mla_moe.gen.h`):
;;;     - Structs: `MoeGroupedFusedSwigluParams`, `MoeReduceRmsParams`
;;;     - 5 kernel families (32 entry points):
;;;         1. `kont_msl_moe_grouped_fused_swiglu_8x8_<dt>` (10 weight dtypes)
;;;         2. `kont_msl_moe_grouped_gate_up_swiglu_amx_8x64_<dt>` (10 weight dtypes)
;;;         3. `kont_msl_moe_grouped_amx_8x64_<dt>` (10 weight dtypes)
;;;         4. `kont_msl_moe_canonical_reduce_rmsnorm_0ulp`
;;;         5. `kont_msl_moe_canonical_reduce_store_0ulp`
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export +moe-grouped-fused-swiglu-params-cst+
        +moe-reduce-rms-params-cst+
        stage-msl-moe-grouped-fused-swiglu-8x8
        stage-msl-moe-grouped-gate-up-swiglu-amx-8x64
        stage-msl-moe-grouped-amx-8x64
        stage-msl-moe-canonical-reduce-rmsnorm-0ulp
        stage-msl-moe-canonical-reduce-store-0ulp
        moe-fused-bundle-entries)

(def +mf-10dt-loaders+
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

(def (%mf-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%mf-finalize op fn-name dim helpers params body)
  (%mf-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        ,@helpers
        (kernel ,fn-name ,params ,@body))
      #f)))

(def +moe-grouped-fused-swiglu-params-cst+
  (car (gpu-dsl-stmts #f
         (struct MoeGroupedFusedSwigluParams
           (ulong q4_qs_off_gate) (ulong q4_qs_off_up)
           (uint N_per_exp) (uint K_in) (uint N_tot) (uint K_topk)
           (uint _pad0) (uint _pad1)))))

(def +moe-reduce-rms-params-cst+
  (car (gpu-dsl-stmts #f
         (struct MoeReduceRmsParams
           (uint B) (uint H) (uint K) (uint F_sh) (float rms_eps)))))

;;; =========================================================================
;;; 1. Lockstep Parallel-Load 1sg_8x8 Fused Gate+Up+SwiGLU (10 Weight Dtypes)
;;; =========================================================================

(def (%moe-fused-swiglu-8x8-body (loader-sym : :symbol))
  (gpu-dsl-stmts #f
    (tg-array2 float sA 8 36)
    (tg-array2 float sWg 8 36)
    (tg-array2 float sWu 8 36)
    (decl MoETileDesc td (ref tile_descs (field tgid y)))
    (decl uint n0 (* (field tgid x) 8))
    (when (or (>= n0 (field p N_per_exp)) (== (field td m_tile) 0)) (return))
    (decl uint nr (field td m_tile))
    (decl uint exp_row0 (* (field td expert_id) (field p N_per_exp)))
    (decl uint exp_row_lim (+ exp_row0 (field p N_per_exp)))
    (for (decl uint r nr) (< r 8) (++ r) (set! (ref2 sA r lane) 0.0))
    (array-decl uint src_rows 8)
    (for (decl uint r 0) (< r nr) (++ r)
      (set! (ref src_rows r) (ref sorted_b (+ (field td slot_start) r))))
    (decl simdgroup_float8x8 acc_g (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (decl simdgroup_float8x8 acc_u (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (decl bool is_up (>= lane 16))
    (decl uint t16 (bit-and lane 15))
    (decl uint rw (shr t16 1))
    (decl uint hw (bit-and t16 1))
    (decl uint ng (+ exp_row0 n0 rw))
    (decl (device const uchar*) W_sel (?: is_up W_up W_gate))
    (decl ulong off_sel (?: is_up (field p q4_qs_off_up) (field p q4_qs_off_gate)))
    (decl (threadgroup float*) dst_sel
          (?: is_up (addr (ref2 sWu rw (shl hw 4))) (addr (ref2 sWg rw (shl hw 4)))))
    (for (decl uint k_base 0) (< k_base (field p K_in)) (+= k_base 32)
      (decl bool vk (< (+ k_base lane) (field p K_in)))
      (for (decl uint r 0) (< r nr) (++ r)
        (set! (ref2 sA r lane)
              (?: vk (ref A (+ (* (call ulong (ref src_rows r)) (call ulong (field p K_in)))
                               (call ulong (+ k_base lane))))
                  0.0)))
      (call-stmt ,loader-sym W_sel off_sel ng exp_row_lim k_base (field p K_in) hw dst_sel)
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 32) (+= ks 8)
        (decl simdgroup_float8x8 a_m)
        (decl simdgroup_float8x8 wg_m)
        (decl simdgroup_float8x8 wu_m)
        (call-stmt simdgroup_load a_m  (addr (ref2 sA  0 ks)) (int 36))
        (call-stmt simdgroup_load wg_m (addr (ref2 sWg 0 ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load wu_m (addr (ref2 sWu 0 ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_multiply_accumulate acc_g a_m wg_m acc_g)
        (call-stmt simdgroup_multiply_accumulate acc_u a_m wu_m acc_u))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup))
    (decl (threadgroup float*) sGate (addr (ref2 sWg 0 0)))
    (decl (threadgroup float*) sUp   (addr (ref2 sWu 0 0)))
    (call-stmt simdgroup_store acc_g sGate (int 8))
    (call-stmt simdgroup_store acc_u sUp   (int 8))
    (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
    (for (decl uint idx lane) (< idx (* nr 8)) (+= idx 32)
      (decl uint r (shr idx 3))
      (decl uint c (bit-and idx 7))
      (when (< (+ n0 c) (field p N_per_exp))
        (decl uint s (+ (field td slot_start) r))
        (decl float g (ref sGate idx))
        (decl float u (ref sUp idx))
        (set! (ref C_hb (+ (* (call ulong s) (call ulong (field p N_per_exp))) (call ulong (+ n0 c))))
              (* (/ g (+ 1.0 (expf (neg g)))) u))))))

(def (stage-msl-moe-grouped-fused-swiglu-8x8 (dt-sym : :symbol) (loader-sym : :symbol)
                                             (dim : :fixnum := 4096))
  => staged-msl-kernel
  (let* ((dt-str (symbol->string dt-sym))
         (op     (string-append "moe_grouped_fused_swiglu_8x8_" dt-str))
         (fn     (string-append "kont_msl_" op)))
    (%mf-finalize op fn dim
      (list +moe-grouped-fused-swiglu-params-cst+)
      '(((device const float*) A (buffer 0))
        ((device const uchar*) W_gate (buffer 1))
        ((device const uchar*) W_up (buffer 2))
        ((device float*) C_hb (buffer 3))
        ((device const uint*) sorted_b (buffer 4))
        ((device const MoETileDesc*) tile_descs (buffer 5))
        ((constant MoeGroupedFusedSwigluParams&) p (buffer 6))
        (uint2 tgid threadgroup_position_in_grid)
        (uint lane thread_index_in_simdgroup))
      (%moe-fused-swiglu-8x8-body loader-sym))))

;;; =========================================================================
;;; 2. 4-Simdgroup (128t, 8x64) Fused Gate+Up+SwiGLU AMX (10 Weight Dtypes)
;;;    Flattens `sW[4][16][36]` -> `sW[64][36]` with `sg_w0 = sg * 16u`
;;;    (identical 9,216 B TG SRAM layout and byte addresses).
;;; =========================================================================

(def (%moe-fused-gu-8x64-kloop-stmts (loader-sym : :symbol))
  (gpu-dsl-stmts #f
    (for (decl uint k_base 0) (< k_base (field p K_in)) (+= k_base 32)
      (decl bool vk (< (+ k_base lane) (field p K_in)))
      (for (decl uint r sg) (< r nr) (+= r 4)
        (set! (ref2 sA r lane)
              (?: vk (ref A (+ (* (call ulong (ref src_rows r)) (call ulong (field p K_in)))
                               (call ulong (+ k_base lane))))
                  0.0)))
      (call-stmt ,loader-sym W_gate (field p q4_qs_off_gate) ng exp_row_lim k_base (field p K_in) hw
                 (addr (ref2 sW (+ sg_w0 rw) (shl hw 4))))
      (tg-barrier)
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 32) (+= ks 8)
        (decl simdgroup_float8x8 a_m)
        (decl simdgroup_float8x8 w0) (decl simdgroup_float8x8 w1)
        (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) (int 36))
        (call-stmt simdgroup_load w0  (addr (ref2 sW (+ sg_w0 0) ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load w1  (addr (ref2 sW (+ sg_w0 8) ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_multiply_accumulate g0 a_m w0 g0)
        (call-stmt simdgroup_multiply_accumulate g1 a_m w1 g1))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
      (call-stmt ,loader-sym W_up (field p q4_qs_off_up) ng exp_row_lim k_base (field p K_in) hw
                 (addr (ref2 sW (+ sg_w0 rw) (shl hw 4))))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 32) (+= ks 8)
        (decl simdgroup_float8x8 a_m)
        (decl simdgroup_float8x8 w0) (decl simdgroup_float8x8 w1)
        (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) (int 36))
        (call-stmt simdgroup_load w0  (addr (ref2 sW (+ sg_w0 0) ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load w1  (addr (ref2 sW (+ sg_w0 8) ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_multiply_accumulate u0 a_m w0 u0)
        (call-stmt simdgroup_multiply_accumulate u1 a_m w1 u1))
      (tg-barrier))))

(def (%moe-fused-gu-8x64-body (loader-sym : :symbol))
  (let ((kloop (%moe-fused-gu-8x64-kloop-stmts loader-sym)))
    (gpu-dsl-stmts #f
      (tg-array2 float sA 8 36)
      (tg-array2 float sW 64 36)
      (decl MoETileDesc td (ref tile_descs (field tgid y)))
      (decl uint n_tg0 (* (field tgid x) 64))
      (when (or (>= n_tg0 (field p N_per_exp)) (== (field td m_tile) 0)) (return))
      (decl uint nr (field td m_tile))
      (decl uint n0 (+ n_tg0 (* sg 16)))
      (decl uint sg_w0 (* sg 16))
      (decl uint exp_row0 (* (field td expert_id) (field p N_per_exp)))
      (decl uint exp_row_lim (+ exp_row0 (field p N_per_exp)))
      (for (decl uint r (+ nr sg)) (< r 8) (+= r 4) (set! (ref2 sA r lane) 0.0))
      (array-decl uint src_rows 8)
      (for (decl uint r 0) (< r nr) (++ r)
        (set! (ref src_rows r) (ref sorted_b (+ (field td slot_start) r))))
      (decl simdgroup_float8x8 g0 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 g1 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 u0 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 u1 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl uint rw (shr lane 1))
      (decl uint hw (bit-and lane 1))
      (decl uint ng (+ exp_row0 n0 rw))
      ,@kloop
      (decl (threadgroup float*) sOutG (addr (ref2 sW (+ sg_w0 0) 0)))
      (decl (threadgroup float*) sOutU (addr (ref2 sW (+ sg_w0 4) 0)))
      (call-stmt simdgroup_store g0 (+ sOutG 0) (int 16))
      (call-stmt simdgroup_store g1 (+ sOutG 8) (int 16))
      (call-stmt simdgroup_store u0 (+ sOutU 0) (int 16))
      (call-stmt simdgroup_store u1 (+ sOutU 8) (int 16))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
      (when (< n0 (field p N_per_exp))
        (for (decl uint idx lane) (< idx (* nr 16)) (+= idx 32)
          (decl uint r (shr idx 4))
          (decl uint c (bit-and idx 15))
          (when (< (+ n0 c) (field p N_per_exp))
            (decl float gv (ref sOutG idx))
            (decl float uv (ref sOutU idx))
            (decl ulong dst_row (call ulong (+ (field td slot_start) r)))
            (set! (ref C_hb (+ (* dst_row (call ulong (field p N_per_exp))) (call ulong (+ n0 c))))
                  (* (/ gv (+ 1.0 (expf (neg gv)))) uv))))))))

(def (stage-msl-moe-grouped-gate-up-swiglu-amx-8x64 (dt-sym : :symbol) (loader-sym : :symbol)
                                                    (dim : :fixnum := 4096))
  => staged-msl-kernel
  (let* ((dt-str (symbol->string dt-sym))
         (op     (string-append "moe_grouped_gate_up_swiglu_amx_8x64_" dt-str))
         (fn     (string-append "kont_msl_" op)))
    (%mf-finalize op fn dim
      (list +moe-grouped-fused-swiglu-params-cst+)
      '(((device const float*) A (buffer 0))
        ((device const uchar*) W_gate (buffer 1))
        ((device const uchar*) W_up (buffer 2))
        ((device float*) C_hb (buffer 3))
        ((device const uint*) sorted_b (buffer 4))
        ((device const MoETileDesc*) tile_descs (buffer 5))
        ((constant MoeGroupedFusedSwigluParams&) p (buffer 6))
        (uint2 tgid threadgroup_position_in_grid)
        (uint sg simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (%moe-fused-gu-8x64-body loader-sym))))

;;; =========================================================================
;;; 3. 4-Simdgroup (128t, 8x64) Grouped AMX GEMM (10 Weight Dtypes)
;;; =========================================================================

(def (%moe-grouped-8x64-body (loader-sym : :symbol))
  (gpu-dsl-stmts #f
    (tg-array2 float sA 8 36)
    (tg-array2 float sW 64 36)
    (decl MoETileDesc td (ref tile_descs (field tgid y)))
    (decl uint n_tg0 (* (field tgid x) 64))
    (when (or (>= n_tg0 (field p N_per_exp)) (== (field td m_tile) 0)) (return))
    (decl uint nr (field td m_tile))
    (decl uint n0 (+ n_tg0 (* sg 16)))
    (decl uint sg_w0 (* sg 16))
    (decl uint exp_row0 (* (field td expert_id) (field p N_per_exp)))
    (decl uint exp_row_lim (+ exp_row0 (field p N_per_exp)))
    (for (decl uint r (+ nr sg)) (< r 8) (+= r 4) (set! (ref2 sA r lane) 0.0))
    (array-decl uint src_rows 8)
    (for (decl uint r 0) (< r nr) (++ r)
      (decl uint s (+ (field td slot_start) r))
      (set! (ref src_rows r) (?: (== (field p mode) 0) (ref sorted_b s) s)))
    (decl simdgroup_float8x8 c0 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (decl simdgroup_float8x8 c1 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (decl uint rw (shr lane 1))
    (decl uint hw (bit-and lane 1))
    (decl uint ng (+ exp_row0 n0 rw))
    (for (decl uint k_base 0) (< k_base (field p K_in)) (+= k_base 32)
      (decl bool vk (< (+ k_base lane) (field p K_in)))
      (for (decl uint r sg) (< r nr) (+= r 4)
        (set! (ref2 sA r lane)
              (?: vk (ref A (+ (* (call ulong (ref src_rows r)) (call ulong (field p K_in)))
                               (call ulong (+ k_base lane))))
                  0.0)))
      (call-stmt ,loader-sym W (field p q4_qs_off) ng exp_row_lim k_base (field p K_in) hw
                 (addr (ref2 sW (+ sg_w0 rw) (shl hw 4))))
      (tg-barrier)
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 32) (+= ks 8)
        (decl simdgroup_float8x8 a_m)
        (decl simdgroup_float8x8 w0) (decl simdgroup_float8x8 w1)
        (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) (int 36))
        (call-stmt simdgroup_load w0  (addr (ref2 sW (+ sg_w0 0) ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load w1  (addr (ref2 sW (+ sg_w0 8) ks)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_multiply_accumulate c0 a_m w0 c0)
        (call-stmt simdgroup_multiply_accumulate c1 a_m w1 c1))
      (tg-barrier))
    (decl (threadgroup float*) sOut (addr (ref2 sW (+ sg_w0 0) 0)))
    (call-stmt simdgroup_store c0 (+ sOut 0) (int 16))
    (call-stmt simdgroup_store c1 (+ sOut 8) (int 16))
    (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
    (when (< n0 (field p N_per_exp))
      (for (decl uint idx lane) (< idx (* nr 16)) (+= idx 32)
        (decl uint r (shr idx 4))
        (decl uint c (bit-and idx 15))
        (when (< (+ n0 c) (field p N_per_exp))
          (decl uint s (+ (field td slot_start) r))
          (decl ulong dst_row (?: (== (field p mode) 0)
                                  (call ulong s)
                                  (+ (* (call ulong (ref sorted_b s)) (call ulong (field p K_topk)))
                                     (call ulong (ref sorted_k s)))))
          (set! (ref C (+ (* dst_row (call ulong (field p N_per_exp))) (call ulong (+ n0 c))))
                (ref sOut idx)))))))

(def (stage-msl-moe-grouped-amx-8x64 (dt-sym : :symbol) (loader-sym : :symbol)
                                     (dim : :fixnum := 4096))
  => staged-msl-kernel
  (let* ((dt-str (symbol->string dt-sym))
         (op     (string-append "moe_grouped_amx_8x64_" dt-str))
         (fn     (string-append "kont_msl_" op)))
    (%mf-finalize op fn dim
      '()
      '(((device const float*) A (buffer 0))
        ((device const uchar*) W (buffer 1))
        ((device float*) C (buffer 2))
        ((device const uint*) sorted_b (buffer 3))
        ((device const uint*) sorted_k (buffer 4))
        ((device const MoETileDesc*) tile_descs (buffer 5))
        ((constant MoeGroupedGemmParams&) p (buffer 6))
        (uint2 tgid threadgroup_position_in_grid)
        (uint sg simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (%moe-grouped-8x64-body loader-sym))))

;;; =========================================================================
;;; 4. Cross-Layer Fused Canonical MoE Residual Reduction + RMSNorm (0-ULP)
;;; =========================================================================

(def (stage-msl-moe-canonical-reduce-rmsnorm-0ulp (dim : :fixnum := 4096)) => staged-msl-kernel
  (%mf-finalize "moe_canonical_reduce_rmsnorm_0ulp" "kont_msl_moe_canonical_reduce_rmsnorm_0ulp" dim
    (list +moe-reduce-rms-params-cst+)
    '(((device const float*) moe_out_bk (buffer 0))
      ((device const float*) top_w (buffer 1))
      ((device const float*) sh_out (buffer 2))
      ((device float*) X_inout (buffer 3))
      ((device const float*) rms_w (buffer 4))
      ((device float*) XB_out (buffer 5))
      ((constant MoeReduceRmsParams&) p (buffer 6))
      (uint b threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup))
    (gpu-dsl-stmts #f
      (when (>= b (field p B)) (return))
      (tg-array float sdata 256)
      (const-decl ulong base (* (call ulong b) (call ulong (field p H))))
      (const-decl bool cache_regs (<= (field p H) 4096))
      (array-decl float v_reg 16)
      (decl float partial 0.0)
      (decl uint reg_i 0)
      (for (decl uint h tid) (< h (field p H)) (+= h 256)
        (decl float y 0.0)
        (for (decl uint k 0) (< k (field p K)) (++ k)
          (decl ulong bk (+ (* (call ulong b) (call ulong (field p K))) (call ulong k)))
          (+= y (* (ref top_w bk) (ref moe_out_bk (+ (* bk (call ulong (field p H))) (call ulong h))))))
        (when (> (field p F_sh) 0)
          (+= y (ref sh_out (+ base (call ulong h)))))
        (decl float v (+ (ref X_inout (+ base (call ulong h))) y))
        (set! (ref X_inout (+ base (call ulong h))) v)
        (when cache_regs
          (set! (ref v_reg reg_i) v)
          (++ reg_i))
        (set! partial (+ partial (* v v))))
      (set! (ref sdata tid) partial)
      (tg-barrier)
      (for (decl uint stride 128) (> stride 0) (set! stride (shr stride 1))
        (when (< tid stride)
          (set! (ref sdata tid) (+ (ref sdata tid) (ref sdata (+ tid stride)))))
        (tg-barrier))
      (decl float inv_rms (/ 1.0 (sqrtf (+ (/ (ref sdata 0) (call float (field p H))) (field p rms_eps)))))
      (set! reg_i 0)
      (for (decl uint h tid) (< h (field p H)) (+= h 256)
        (decl float v 0.0)
        (if cache_regs
          ((set! v (ref v_reg reg_i))
           (++ reg_i))
          ((set! v (ref X_inout (+ base (call ulong h))))))
        (set! (ref XB_out (+ base (call ulong h))) (* (* v inv_rms) (ref rms_w h)))))))

;;; =========================================================================
;;; 5. Canonical Ascending Rank-Order MoE Reduction Store (0-ULP, Overwrite)
;;; =========================================================================

(def (stage-msl-moe-canonical-reduce-store-0ulp (dim : :fixnum := 4096)) => staged-msl-kernel
  (%mf-finalize "moe_canonical_reduce_store_0ulp" "kont_msl_moe_canonical_reduce_store_0ulp" dim
    '()
    '(((device const float*) moe_out_bk (buffer 0))
      ((device const float*) top_w (buffer 1))
      ((device const float*) sh_out (buffer 2))
      ((device float*) Y_out (buffer 3))
      ((constant MoeRouterParams&) p (buffer 4))
      (uint2 gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (decl uint h (field gid x))
      (decl uint b (field gid y))
      (when (or (>= h (field p H)) (>= b (field p B))) (return))
      (decl float y 0.0)
      (for (decl uint k 0) (< k (field p K)) (++ k)
        (decl ulong bk (+ (* (call ulong b) (call ulong (field p K))) (call ulong k)))
        (+= y (* (ref top_w bk) (ref moe_out_bk (+ (* bk (call ulong (field p H))) (call ulong h))))))
      (when (> (field p F_sh) 0)
        (+= y (ref sh_out (+ (* (call ulong b) (call ulong (field p H))) (call ulong h)))))
      (set! (ref Y_out (+ (* (call ulong b) (call ulong (field p H))) (call ulong h))) y))))

(def (moe-fused-bundle-entries)
  (append
    (map (lambda (entry)
           (let ((k (stage-msl-moe-grouped-fused-swiglu-8x8 (car entry) (cdr entry))))
             (cons k (staged-msl-kernel-fn-name k))))
         +mf-10dt-loaders+)
    (map (lambda (entry)
           (let ((k (stage-msl-moe-grouped-gate-up-swiglu-amx-8x64 (car entry) (cdr entry))))
             (cons k (staged-msl-kernel-fn-name k))))
         +mf-10dt-loaders+)
    (map (lambda (entry)
           (let ((k (stage-msl-moe-grouped-amx-8x64 (car entry) (cdr entry))))
             (cons k (staged-msl-kernel-fn-name k))))
         +mf-10dt-loaders+)
    (list
      (cons (stage-msl-moe-canonical-reduce-rmsnorm-0ulp) "kont_msl_moe_canonical_reduce_rmsnorm_0ulp")
      (cons (stage-msl-moe-canonical-reduce-store-0ulp)   "kont_msl_moe_canonical_reduce_store_0ulp"))))
