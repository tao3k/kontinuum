;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Batched 10-Dtype AMX MLA Projection Kernels
;;; (`kernel/tile-pipeline/features/attention-moe-ast/mla-amx-ast.ss`, ADR-0071 Pillar III Domain E):
;;;   Single-source AST replacement for `csrc/backends/metal/shaders_mla_amx.h`
;;;   (214L, 2 kernel families / 20 entry points, `omit-std-header? = #t`),
;;;   concatenated after Domain D (`shaders_dequant_traits.gen.h`) and
;;;   `mla-moe-ast.ss` (`shaders_mla_moe.gen.h`):
;;;     1. `kont_msl_mla_batched_wuk_amx_8x32_<dt>` (all 10 weight dtypes, NN)
;;;     2. `kont_msl_mla_batched_wuv_amx_8x16_<dt>` (all 10 weight dtypes, NT)
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export stage-msl-mla-batched-wuk-amx-8x32
        stage-msl-mla-batched-wuv-amx-8x16
        mla-amx-bundle-entries
        ;; 5-Backend Portable S-Tile-Lang Prototypes (Metal/CUDA/ROCm/Vulkan/Ascend)
        MlaAbsorbedScoreTileOp.
        MlaLatentProjectTileOp.
        +mla-amx-s-tile-op-catalog+
        emit-mla-amx-s-tile-ops-ast)

(def +ma-10dt-loaders+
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

(def (%ma-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%ma-finalize op fn-name dim params body)
  (%ma-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        (kernel ,fn-name ,params ,@body))
      #f)))

;;; =========================================================================
;;; 1. Batched NN-Layout AMX W_uk Projection (8x32, 10 Weight Dtypes)
;;; =========================================================================

(def (%mla-wuk-8x32-body (loader-sym : :symbol))
  (gpu-dsl-stmts #f
    (tg-array2 float sQ 8 20)
    (tg-array2 float sW 16 36)
    (decl uint r0 (* (field tgid x) 32))
    (decl uint b0 (* (field tgid y) 8))
    (decl uint h  (field tgid z))
    (when (or (>= r0 (field p r_kv)) (>= b0 (field p B)) (>= h (field p n_heads))) (return))
    (decl uint nr (call min (u 8) (- (field p B) b0)))
    (decl uint q_hd (+ (field p d_nope) (field p d_rope)))
    (decl uint row_h0 (* h (field p d_nope)))
    (decl uint row_lim (+ row_h0 (field p d_nope)))
    (decl simdgroup_float8x8 c0 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (decl simdgroup_float8x8 c1 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (decl simdgroup_float8x8 c2 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (decl simdgroup_float8x8 c3 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (decl uint rw (shr lane 1))
    (decl uint hw (bit-and lane 1))
    (for (decl uint d_base 0) (< d_base (field p d_nope)) (+= d_base 16)
      (for (decl uint idx lane) (< idx 128) (+= idx 32)
        (decl uint r (shr idx 4))
        (decl uint c (bit-and idx 15))
        (decl float v 0.0)
        (when (and (< r nr) (< (+ d_base c) (field p d_nope)))
          (decl ulong hb (+ (* (call ulong (+ b0 r)) (call ulong (field p n_heads))) (call ulong h)))
          (set! v (ref Q_buf (+ (* hb (call ulong q_hd)) (call ulong (+ d_base c))))))
        (set! (ref2 sQ r c) v))
      (decl uint row_g (+ row_h0 d_base rw))
      (call-stmt ,loader-sym W_uk (field p q4_off_uk) row_g row_lim r0 (field p r_kv) hw
                 (addr (ref2 sW rw (shl hw 4))))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
      (pragma-unroll)
      (for (decl uint ds 0) (< ds 16) (+= ds 8)
        (decl simdgroup_float8x8 q_m)
        (decl simdgroup_float8x8 w0) (decl simdgroup_float8x8 w1)
        (decl simdgroup_float8x8 w2) (decl simdgroup_float8x8 w3)
        (call-stmt simdgroup_load q_m (addr (ref2 sQ 0 ds)) (int 20))
        (call-stmt simdgroup_load w0  (addr (ref2 sW ds 0))  (int 36) (call ulong2 (int 0) (int 0)) false)
        (call-stmt simdgroup_load w1  (addr (ref2 sW ds 8))  (int 36) (call ulong2 (int 0) (int 0)) false)
        (call-stmt simdgroup_load w2  (addr (ref2 sW ds 16)) (int 36) (call ulong2 (int 0) (int 0)) false)
        (call-stmt simdgroup_load w3  (addr (ref2 sW ds 24)) (int 36) (call ulong2 (int 0) (int 0)) false)
        (call-stmt simdgroup_multiply_accumulate c0 q_m w0 c0)
        (call-stmt simdgroup_multiply_accumulate c1 q_m w1 c1)
        (call-stmt simdgroup_multiply_accumulate c2 q_m w2 c2)
        (call-stmt simdgroup_multiply_accumulate c3 q_m w3 c3))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup))
    (decl (threadgroup float*) sOut (addr (ref2 sW 0 0)))
    (call-stmt simdgroup_store c0 (+ sOut 0)  (int 32))
    (call-stmt simdgroup_store c1 (+ sOut 8)  (int 32))
    (call-stmt simdgroup_store c2 (+ sOut 16) (int 32))
    (call-stmt simdgroup_store c3 (+ sOut 24) (int 32))
    (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
    (for (decl uint idx lane) (< idx (* nr 32)) (+= idx 32)
      (decl uint r (shr idx 5))
      (decl uint c (bit-and idx 31))
      (when (< (+ r0 c) (field p r_kv))
        (decl ulong hb (+ (* (call ulong (+ b0 r)) (call ulong (field p n_heads))) (call ulong h)))
        (set! (ref qabs_buf (+ (* hb (call ulong (field p r_kv))) (call ulong (+ r0 c))))
              (ref sOut idx))))))

(def (stage-msl-mla-batched-wuk-amx-8x32 (dt-sym : :symbol) (loader-sym : :symbol)
                                         (dim : :fixnum := 512))
  => staged-msl-kernel
  (let* ((dt-str (symbol->string dt-sym))
         (op     (string-append "mla_batched_wuk_amx_8x32_" dt-str))
         (fn     (string-append "kont_msl_" op)))
    (%ma-finalize op fn dim
      '(((device const float*) Q_buf (buffer 0))
        ((device const uchar*) W_uk (buffer 1))
        ((device float*) qabs_buf (buffer 2))
        ((constant MlaParams&) p (buffer 3))
        (uint3 tgid threadgroup_position_in_grid)
        (uint lane thread_index_in_simdgroup))
      (%mla-wuk-8x32-body loader-sym))))

;;; =========================================================================
;;; 2. Batched NT-Layout AMX W_uv Projection (8x16, 10 Weight Dtypes)
;;; =========================================================================

(def (%mla-wuv-8x16-body (loader-sym : :symbol))
  (gpu-dsl-stmts #f
    (tg-array2 float sA 8 36)
    (tg-array2 float sW 16 36)
    (decl uint d0 (* (field tgid x) 16))
    (decl uint b0 (* (field tgid y) 8))
    (decl uint h  (field tgid z))
    (when (or (>= d0 (field p d_v)) (>= b0 (field p B)) (>= h (field p n_heads))) (return))
    (decl uint nr (call min (u 8) (- (field p B) b0)))
    (decl uint row_h0 (* h (field p d_v)))
    (decl uint row_lim (+ row_h0 (field p d_v)))
    (for (decl uint r nr) (< r 8) (++ r) (set! (ref2 sA r lane) 0.0))
    (decl simdgroup_float8x8 c0 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (decl simdgroup_float8x8 c1 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (decl uint rw (shr lane 1))
    (decl uint hw (bit-and lane 1))
    (decl uint row_g (+ row_h0 d0 rw))
    (for (decl uint r_base 0) (< r_base (field p r_kv)) (+= r_base 32)
      (decl bool vr (< (+ r_base lane) (field p r_kv)))
      (for (decl uint r 0) (< r nr) (++ r)
        (decl ulong hb (+ (* (call ulong (+ b0 r)) (call ulong (field p n_heads))) (call ulong h)))
        (set! (ref2 sA r lane)
              (?: vr (ref olat_buf (+ (* hb (call ulong (field p r_kv))) (call ulong (+ r_base lane)))) 0.0)))
      (call-stmt ,loader-sym W_uv (field p q4_off_uv) row_g row_lim r_base (field p r_kv) hw
                 (addr (ref2 sW rw (shl hw 4))))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
      (pragma-unroll)
      (for (decl uint rs 0) (< rs 32) (+= rs 8)
        (decl simdgroup_float8x8 a_m)
        (decl simdgroup_float8x8 w0) (decl simdgroup_float8x8 w1)
        (call-stmt simdgroup_load a_m (addr (ref2 sA 0 rs)) (int 36))
        (call-stmt simdgroup_load w0  (addr (ref2 sW 0 rs)) (int 36) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_load w1  (addr (ref2 sW 8 rs)) (int 36) (call ulong2 (int 0) (int 0)) true)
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
      (when (< (+ d0 c) (field p d_v))
        (set! (ref out_buf (+ (* (call ulong (+ b0 r)) (call ulong (field p H)))
                              (* (call ulong h) (call ulong (field p d_v)))
                              (call ulong (+ d0 c))))
              (ref sOut idx))))))

(def (stage-msl-mla-batched-wuv-amx-8x16 (dt-sym : :symbol) (loader-sym : :symbol)
                                         (dim : :fixnum := 512))
  => staged-msl-kernel
  (let* ((dt-str (symbol->string dt-sym))
         (op     (string-append "mla_batched_wuv_amx_8x16_" dt-str))
         (fn     (string-append "kont_msl_" op)))
    (%ma-finalize op fn dim
      '(((device const float*) olat_buf (buffer 0))
        ((device const uchar*) W_uv (buffer 1))
        ((device float*) out_buf (buffer 2))
        ((constant MlaParams&) p (buffer 3))
        (uint3 tgid threadgroup_position_in_grid)
        (uint lane thread_index_in_simdgroup))
      (%mla-wuv-8x16-body loader-sym))))

(def (mla-amx-bundle-entries)
  (append
    (map (lambda (entry)
           (let ((k (stage-msl-mla-batched-wuk-amx-8x32 (car entry) (cdr entry))))
             (cons k (staged-msl-kernel-fn-name k))))
         +ma-10dt-loaders+)
    (map (lambda (entry)
           (let ((k (stage-msl-mla-batched-wuv-amx-8x16 (car entry) (cdr entry))))
             (cons k (staged-msl-kernel-fn-name k))))
         +ma-10dt-loaders+)))

;; ===========================================================================
;; 5-Backend Portable S-Tile-Lang IR Prototypes (Metal/CUDA/ROCm/Vulkan/Ascend)
;; ===========================================================================

(.def (MlaAbsorbedScoreTileOp. self [TileOpBase.])
  op-family: 'mla-latent-attention
  feature-name: 'attention-moe-ast
  impl-name: 'mla-absorbed-score-s-tile
  op-kind: 'mla-absorbed-score dtype-sym: 'f32 qname: "f32" pso-prefix: "kont_stile_mla"
  bm: 32 bn: 64 bk: 64 bank-pad: 0 warps: 1 min-batch: 1 max-batch: 4096
  sram-bytes: 256 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "kont_stile_mla_absorbed_score"
  .emit-ast: (.@ STileLang. .emit-mla-absorbed-score))

(.def (MlaLatentProjectTileOp. self [TileOpBase.])
  op-family: 'mla-latent-attention
  feature-name: 'attention-moe-ast
  impl-name: 'mla-latent-project-s-tile
  op-kind: 'mla-latent-project dtype-sym: 'f32 qname: "f32" pso-prefix: "kont_stile_mla"
  bm: 8 bn: 32 bk: 64 bank-pad: 0 warps: 1 min-batch: 1 max-batch: 4096
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "kont_stile_mla_latent_project"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'kont_stile_mla_latent_project
        ((ro float x_in 0) (ro float w_proj 1) (rw float y_out 2)
         (const uint B 3) (const uint n_heads 4) (const uint d_in 5) (const uint d_out 6))
        (decl uint od (gid-x))
        (decl uint bh (gid-y))
        (if (or (>= od d_out) (>= bh (* B n_heads))) ((return)))
        (decl uint h (% bh n_heads))
        (decl ulong x_base (* (call ulong bh) (call ulong d_in)))
        (decl ulong w_base (* (+ (* (call ulong h) (call ulong d_out)) (call ulong od))
                              (call ulong d_in)))
        (decl float acc (f 0.0))
        (for (decl uint k tid) (< k d_in) (+= k (u 32))
          (+= acc (* (ref x_in (+ x_base (call ulong k)))
                     (ref w_proj (+ w_base (call ulong k))))))
        (decl float tot (warp-sum acc))
        (if (== lane (u 0))
          ((set! (ref y_out (+ (* (call ulong bh) (call ulong d_out)) (call ulong od))) tot))))))

(def +mla-amx-s-tile-op-catalog+
  (list MlaAbsorbedScoreTileOp. MlaLatentProjectTileOp.))

(def (emit-mla-amx-s-tile-ops-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +mla-amx-s-tile-op-catalog+))
