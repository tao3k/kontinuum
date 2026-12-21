;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Sparse MoE Router, Indirect Group Plan,
;;; 10-Dtype Grouped AMX 8x16 GEMM & Canonical Reduction Kernels
;;; (`kernel/tile-pipeline/features/attention-moe-ast/moe-router-ast.ss`, ADR-0071 Pillar III Domain E):
;;;   Single-source AST replacement for `csrc/backends/metal/shaders_moe_router.h`
;;;   (310L, 4 kernel families / 13 entry points, `omit-std-header? = #t`),
;;;   concatenated after Domain D (`shaders_dequant_traits.gen.h`) and
;;;   `mla-moe-ast.ss` (`shaders_mla_moe.gen.h`):
;;;     1. `kont_msl_moe_router_select_topk_0ulp`
;;;     2. `kont_msl_moe_build_group_plan`
;;;     3. `kont_msl_moe_grouped_amx_8x16_<dt>` (all 10 weight dtypes)
;;;     4. `kont_msl_moe_canonical_reduce_0ulp`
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

(export stage-msl-moe-router-select-topk-0ulp
        stage-msl-moe-build-group-plan
        stage-msl-moe-grouped-amx-8x16
        stage-msl-moe-canonical-reduce-0ulp
        moe-router-bundle-entries
        ;; 5-Backend Portable S-Tile-Lang Prototypes (Metal/CUDA/ROCm/Vulkan/Ascend)
        MoeRouterTopk0UlpTileOp.
        MoeCanonicalReduce0UlpTileOp.
        +moe-router-s-tile-op-catalog+
        emit-moe-router-s-tile-ops-ast)

(def +mr-10dt-loaders+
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

(def (%mr-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%mr-finalize op fn-name dim params body)
  (%mr-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        (kernel ,fn-name ,params ,@body))
      #f)))

;;; =========================================================================
;;; 4. Parallel Router Activation & Canonical Tie-Broken Top-K (Arbitrary E)
;;; =========================================================================

(def (%router-act-stmts)
  (gpu-dsl-stmts #f
    (decl uint b tgid)
    (when (>= b (field p B)) (return))
    (decl (device float*) probs (+ probs_buf (* (call ulong b) (call ulong (field p E)))))
    (decl (device float*) sels  (+ sel_buf   (* (call ulong b) (call ulong (field p E)))))
    (decl (device uchar*) used  (+ used_buf  (* (call ulong b) (call ulong (field p E)))))
    (if (== (field p routing_kind) 1)
      ((for (decl uint e lane) (< e (field p E)) (+= e 32)
         (decl float pr (/ 1.0 (+ 1.0 (expf (neg (ref probs e))))))
         (set! (ref probs e) pr)
         (set! (ref sels e) (+ pr (ref W_bias e)))
         (set! (ref used e) 0)))
      ((decl float lmax -3.402823466e+38)
       (for (decl uint e lane) (< e (field p E)) (+= e 32)
         (set! lmax (call fmax lmax (ref probs e)))
         (set! (ref used e) 0))
       (for (decl uint off 16) (> off 0) (set! off (shr off 1))
         (set! lmax (call fmax lmax (call simd_shuffle_down lmax off))))
       (decl float gmax (call simd_broadcast lmax 0))
       (decl float lsum 0.0)
       (for (decl uint e lane) (< e (field p E)) (+= e 32)
         (decl float ex (expf (- (ref probs e) gmax)))
         (set! (ref probs e) ex)
         (+= lsum ex))
       (decl float inv_r (/ 1.0 (call simd_broadcast (call kont_simd_reduce_sum_0ulp lsum) 0)))
       (for (decl uint e lane) (< e (field p E)) (+= e 32)
         (decl float pr (* (ref probs e) inv_r))
         (set! (ref probs e) pr)
         (set! (ref sels e) pr))))
    (call-stmt simdgroup_barrier mem_flags::mem_device)))

(def (%router-topk-stmts)
  (gpu-dsl-stmts #f
    (decl float top_sum 0.0)
    (for (decl uint k 0) (< k (field p K)) (++ k)
      (decl bool l_found false)
      (decl float l_best_s -3.402823466e+38)
      (decl uint l_best_e (u 4294967295))
      (for (decl uint e lane) (< e (field p E)) (+= e 32)
        (when (!= (ref used e) 0) (continue))
        (decl float sc (ref sels e))
        (when (or (== l_found false) (> sc l_best_s) (and (== sc l_best_s) (< e l_best_e)))
          (set! l_best_s sc)
          (set! l_best_e e)
          (set! l_found true)))
      (for (decl uint off 16) (> off 0) (set! off (shr off 1))
        (decl float o_s (call simd_shuffle_down l_best_s off))
        (decl uint o_e (call simd_shuffle_down l_best_e off))
        (decl uint o_f (call simd_shuffle_down (call uint l_found) off))
        (when (and (!= o_f 0)
                   (or (== l_found false) (> o_s l_best_s) (and (== o_s l_best_s) (< o_e l_best_e))))
          (set! l_best_s o_s)
          (set! l_best_e o_e)
          (set! l_found true)))
      (decl uint best_e (call simd_broadcast l_best_e 0))
      (when (== lane 0)
        (set! (ref used best_e) 1)
        (decl float w (ref probs best_e))
        (set! (ref top_idx (+ (* (call ulong b) (call ulong (field p K))) k)) best_e)
        (set! (ref top_w   (+ (* (call ulong b) (call ulong (field p K))) k)) w)
        (+= top_sum w))
      (call-stmt simdgroup_barrier mem_flags::mem_device))
    (when (and (== lane 0) (!= (field p norm_topk) 0) (> top_sum 0.0))
      (decl float inv_t (/ 1.0 top_sum))
      (for (decl uint k 0) (< k (field p K)) (++ k)
        (decl ulong bk (+ (* (call ulong b) (call ulong (field p K))) k))
        (set! (ref top_w bk) (* (ref top_w bk) inv_t))))))

(def (stage-msl-moe-router-select-topk-0ulp (dim : :fixnum := 256)) => staged-msl-kernel
  (%mr-finalize "moe_router_select_topk_0ulp" "kont_msl_moe_router_select_topk_0ulp" dim
    '(((device float*) probs_buf (buffer 0))
      ((device const float*) W_bias (buffer 1))
      ((device uint*) top_idx (buffer 2))
      ((device float*) top_w (buffer 3))
      ((device float*) sel_buf (buffer 4))
      ((device uchar*) used_buf (buffer 5))
      ((constant MoeRouterParams&) p (buffer 6))
      (uint tgid threadgroup_position_in_grid)
      (uint lane thread_index_in_simdgroup))
    (append (%router-act-stmts) (%router-topk-stmts))))

;;; =========================================================================
;;; 5. Zero-Sync GPU Expert Grouping Plan & Native Metal Indirect Dispatch Args
;;; =========================================================================

(def (%group-plan-ind-args-stmts)
  (gpu-dsl-stmts #f
    (set! (field (ref ind_args 0) tg_x) (shr (+ (field p F_exp) 15) 4))
    (set! (field (ref ind_args 0) tg_y) n_tiles)
    (set! (field (ref ind_args 0) tg_z) 1)
    (set! (field (ref ind_args 0) _pad) 0)
    (set! (field (ref ind_args 1) tg_x) (shr (+ (field p H) 15) 4))
    (set! (field (ref ind_args 1) tg_y) n_tiles)
    (set! (field (ref ind_args 1) tg_z) 1)
    (set! (field (ref ind_args 1) _pad) 0)
    (set! (field (ref ind_args 2) tg_x) (shr (+ (field p F_exp) 7) 3))
    (set! (field (ref ind_args 2) tg_y) n_tiles)
    (set! (field (ref ind_args 2) tg_z) 1)
    (set! (field (ref ind_args 2) _pad) 0)
    (set! (field (ref ind_args 3) tg_x) (shr (+ (field p F_exp) 63) 6))
    (set! (field (ref ind_args 3) tg_y) n_tiles)
    (set! (field (ref ind_args 3) tg_z) 1)
    (set! (field (ref ind_args 3) _pad) 0)
    (set! (field (ref ind_args 4) tg_x) (shr (+ (field p H) 63) 6))
    (set! (field (ref ind_args 4) tg_y) n_tiles)
    (set! (field (ref ind_args 4) tg_z) 1)
    (set! (field (ref ind_args 4) _pad) 0)))

(def (stage-msl-moe-build-group-plan (dim : :fixnum := 256)) => staged-msl-kernel
  (let ((ind-stmts (%group-plan-ind-args-stmts)))
    (%mr-finalize "moe_build_group_plan" "kont_msl_moe_build_group_plan" dim
      '(((device const uint*) top_idx (buffer 0))
        ((device uint*) counts (buffer 1))
        ((device uint*) cursors (buffer 2))
        ((device uint*) sorted_b (buffer 3))
        ((device uint*) sorted_k (buffer 4))
        ((device MoETileDesc*) tile_descs (buffer 5))
        ((device MoeIndirectArgs*) ind_args (buffer 6))
        ((constant MoeRouterParams&) p (buffer 7))
        (uint tid thread_index_in_threadgroup))
      (gpu-dsl-stmts #f
        (for (decl uint e tid) (< e (field p E)) (+= e 256)
          (set! (ref counts e) 0))
        (dev-barrier)
        (when (== tid 0)
          (decl uint total_slots (* (field p B) (field p K)))
          (for (decl uint s 0) (< s total_slots) (++ s)
            (++ (ref counts (ref top_idx s))))
          (decl uint offset 0)
          (decl uint n_tiles 0)
          (for (decl uint e 0) (< e (field p E)) (++ e)
            (decl uint c (ref counts e))
            (set! (ref cursors e) offset)
            (when (> c 0)
              (decl uint nt (shr (+ c 7) 3))
              (for (decl uint t 0) (< t nt) (++ t)
                (set! (field (ref tile_descs n_tiles) expert_id) e)
                (set! (field (ref tile_descs n_tiles) slot_start) (+ offset (* t 8)))
                (set! (field (ref tile_descs n_tiles) m_tile) (call min (u 8) (- c (* t 8))))
                (set! (field (ref tile_descs n_tiles) _pad) 0)
                (++ n_tiles)))
            (+= offset c))
          (for (decl uint s 0) (< s total_slots) (++ s)
            (decl uint e (ref top_idx s))
            (decl uint dst (ref cursors e))
            (++ (ref cursors e))
            (set! (ref sorted_b dst) (/ s (field p K)))
            (set! (ref sorted_k dst) (% s (field p K))))
          ,@ind-stmts)))))

;;; =========================================================================
;;; 6. Parametric Grouped AMX 1sg_8x16 Kernel across ALL 10 Weight Dtypes
;;; =========================================================================

(def (%moe-grouped-8x16-body (loader-sym : :symbol))
  (gpu-dsl-stmts #f
    (tg-array2 float sA 8 36)
    (tg-array2 float sW 16 36)
    (decl MoETileDesc td (ref tile_descs (field tgid y)))
    (decl uint n0 (* (field tgid x) 16))
    (when (or (>= n0 (field p N_per_exp)) (== (field td m_tile) 0)) (return))
    (decl uint nr (field td m_tile))
    (decl uint exp_row0 (* (field td expert_id) (field p N_per_exp)))
    (decl uint exp_row_lim (+ exp_row0 (field p N_per_exp)))
    (for (decl uint r nr) (< r 8) (++ r) (set! (ref2 sA r lane) 0.0))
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
      (for (decl uint r 0) (< r nr) (++ r)
        (set! (ref2 sA r lane)
              (?: vk (ref A (+ (* (call ulong (ref src_rows r)) (call ulong (field p K_in)))
                               (call ulong (+ k_base lane))))
                  0.0)))
      (call-stmt ,loader-sym W (field p q4_qs_off) ng exp_row_lim k_base (field p K_in) hw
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
      (when (< (+ n0 c) (field p N_per_exp))
        (decl uint s (+ (field td slot_start) r))
        (decl ulong dst_row (?: (== (field p mode) 0)
                                (call ulong s)
                                (+ (* (call ulong (ref sorted_b s)) (call ulong (field p K_topk)))
                                   (call ulong (ref sorted_k s)))))
        (set! (ref C (+ (* dst_row (call ulong (field p N_per_exp))) (call ulong (+ n0 c))))
              (ref sOut idx))))))

(def (stage-msl-moe-grouped-amx-8x16 (dt-sym : :symbol) (loader-sym : :symbol)
                                     (dim : :fixnum := 4096))
  => staged-msl-kernel
  (let* ((dt-str (symbol->string dt-sym))
         (op     (string-append "moe_grouped_amx_8x16_" dt-str))
         (fn     (string-append "kont_msl_" op)))
    (%mr-finalize op fn dim
      '(((device const float*) A (buffer 0))
        ((device const uchar*) W (buffer 1))
        ((device float*) C (buffer 2))
        ((device const uint*) sorted_b (buffer 3))
        ((device const uint*) sorted_k (buffer 4))
        ((device const MoETileDesc*) tile_descs (buffer 5))
        ((constant MoeGroupedGemmParams&) p (buffer 6))
        (uint2 tgid threadgroup_position_in_grid)
        (uint lane thread_index_in_simdgroup))
      (%moe-grouped-8x16-body loader-sym))))

;;; =========================================================================
;;; 7. Canonical Ascending Rank-Order Reduction + Shared Expert Residual (0-ULP)
;;; =========================================================================

(def (stage-msl-moe-canonical-reduce-0ulp (dim : :fixnum := 4096)) => staged-msl-kernel
  (%mr-finalize "moe_canonical_reduce_0ulp" "kont_msl_moe_canonical_reduce_0ulp" dim
    '(((device const float*) moe_out_bk (buffer 0))
      ((device const float*) top_w (buffer 1))
      ((device const float*) sh_out (buffer 2))
      ((device float*) X_inout (buffer 3))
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
      (+= (ref X_inout (+ (* (call ulong b) (call ulong (field p H))) (call ulong h))) y))))

(def (moe-router-bundle-entries)
  (append
    (list
      (cons (stage-msl-moe-router-select-topk-0ulp) "kont_msl_moe_router_select_topk_0ulp")
      (cons (stage-msl-moe-build-group-plan)        "kont_msl_moe_build_group_plan"))
    (map (lambda (entry)
           (let ((k (stage-msl-moe-grouped-amx-8x16 (car entry) (cdr entry))))
             (cons k (staged-msl-kernel-fn-name k))))
         +mr-10dt-loaders+)
    (list
      (cons (stage-msl-moe-canonical-reduce-0ulp)   "kont_msl_moe_canonical_reduce_0ulp"))))

;; ===========================================================================
;; 5-Backend Portable S-Tile-Lang IR Prototypes (Metal/CUDA/ROCm/Vulkan/Ascend)
;; ===========================================================================

(.def (MoeRouterTopk0UlpTileOp. self [TileOpBase.])
  op-family: 'sparse-moe-routing
  feature-name: 'attention-moe-ast
  impl-name: 'moe-router-topk-0ulp-s-tile
  op-kind: 'moe-router-topk-0ulp dtype-sym: 'f32 qname: "f32" pso-prefix: "kont_stile_moe"
  bm: 1 bn: 64 bk: 64 bank-pad: 0 warps: 1 min-batch: 1 max-batch: 4096
  sram-bytes: 512 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "kont_stile_moe_router_topk_0ulp"
  .emit-ast: (.@ STileLang. .emit-moe-router-topk))

(.def (MoeCanonicalReduce0UlpTileOp. self [TileOpBase.])
  op-family: 'sparse-moe-routing
  feature-name: 'attention-moe-ast
  impl-name: 'moe-canonical-reduce-0ulp-s-tile
  op-kind: 'moe-canonical-reduce-0ulp dtype-sym: 'f32 qname: "f32" pso-prefix: "kont_stile_moe"
  bm: 1 bn: 256 bk: 8 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 4096
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "kont_stile_moe_canonical_reduce_0ulp"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'kont_stile_moe_canonical_reduce_0ulp
        ((ro float moe_out_bk 0) (ro float top_w 1) (ro float sh_out 2) (rw float x_inout 3)
         (const uint B 4) (const uint H 5) (const uint K 6) (const uint has_shared 7))
        (decl uint h (+ (* (gid-x) (u 256)) tid))
        (decl uint b (gid-y))
        (if (or (>= h H) (>= b B)) ((return)))
        (decl float acc (f 0.0))
        (for (decl uint k (u 0)) (< k K) (++ k)
          (decl ulong bk (+ (* (call ulong b) (call ulong K)) (call ulong k)))
          (+= acc (* (ref top_w bk)
                     (ref moe_out_bk (+ (* bk (call ulong H)) (call ulong h))))))
        (decl ulong bh (+ (* (call ulong b) (call ulong H)) (call ulong h)))
        (if (> has_shared (u 0))
          ((+= acc (ref sh_out bh))))
        (+= (ref x_inout bh) acc))))

(def +moe-router-s-tile-op-catalog+
  (list MoeRouterTopk0UlpTileOp. MoeCanonicalReduce0UlpTileOp.))

(def (emit-moe-router-s-tile-ops-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +moe-router-s-tile-op-catalog+))
