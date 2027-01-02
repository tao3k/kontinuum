;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cross-Backend Compile-Time Hygienic GPU-DSL Qwen3.5 / Hybrid-SSM 0-ULP Kernels
;;; (`kernel/tile-pipeline/features/attention-moe-ast/qwen-hybrid-ops-ast.ss`):
;;;   Emits BOTH Apple Silicon Metal MSL AND NVIDIA CUDA C++ from ONE hygienic
;;;   `gpu-dsl-unit portable` source (`compiler/abi/gpu-dsl.ss`), validated via
;;;   `finalize-staged-gpu-kernel`:
;;;     1. `stage-gpu-qwen35-split-qg-0ulp`     (`qwen35_split_qg_0ulp`)
;;;     2. `stage-gpu-qwen35-sigmoid-gate-0ulp` (`qwen35_sigmoid_gate_0ulp`)
;;;     3. `stage-gpu-qwen35-gdn-v-perm-0ulp`   (`qwen35_gdn_v_perm_0ulp`)
;;;
;;; Compiled AOT Actor-Fanout shader CST module (composable with POO prototypes).

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export stage-gpu-qwen35-split-qg-0ulp
        stage-gpu-qwen35-sigmoid-gate-0ulp
        stage-gpu-qwen35-gdn-v-perm-0ulp
        stage-msl-qwen35-split-qg-0ulp
        stage-msl-qwen35-sigmoid-gate-0ulp
        stage-msl-qwen35-gdn-v-perm-0ulp
        ;; 5-Backend Portable S-Tile-Lang Prototypes (Metal/CUDA/ROCm/Vulkan/Ascend)
        Qwen35SplitQgTileOp.
        Qwen35SigmoidGateTileOp.
        Qwen35GdnVPermTileOp.
        +qwen-hybrid-s-tile-op-catalog+
        emit-qwen-hybrid-s-tile-ops-ast)

(def (%q35-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (stage-gpu-qwen35-split-qg-0ulp (target : :symbol) (head-dim : :fixnum := 256))
  => staged-gpu-kernel
  (unless (fx> head-dim 0)
    (error "stage-gpu-qwen35-split-qg-0ulp requires positive head-dim" head-dim))
  (let* ((cuda?   (gpu-target-is-cuda? target))
         (fn-name (string-append "kont_ast_qwen35_split_qg_d" (number->string head-dim)))
         (params
           (if cuda?
             '(((device const float*) q_full (buffer 0))
               ((device float*) q_out (buffer 1))
               ((device float*) gate_out (buffer 2))
               ((constant Qwen35SplitQgParams&) p (buffer 3))
               (uint3 tgid threadgroup_position_in_grid)
               (uint3 tdim threads_per_threadgroup)
               (uint tid thread_index_in_threadgroup))
             '(((device const float*) q_full (buffer 0))
               ((device float*) q_out (buffer 1))
               ((device float*) gate_out (buffer 2))
               ((constant Qwen35SplitQgParams&) p (buffer 3))
               (uint2 gid thread_position_in_grid))))
         (coord-decls
           (if cuda?
             (gpu-dsl-stmts #t
               (decl uint gx (+ (* (field tgid x) (field tdim x)) tid))
               (decl uint bh (field tgid y)))
             (gpu-dsl-stmts #f
               (decl uint gx (field gid x))
               (decl uint bh (field gid y)))))
         (cst
           (gpu-dsl-unit portable cuda?
             (struct Qwen35SplitQgParams (uint B) (uint n_heads) (uint hd) (uint _pad))
             (kernel ,fn-name ,params
               ,@coord-decls
               (when (>= bh (* (field p B) (field p n_heads))) (return))
               (when (== (bit-and (field p hd) 3) 0)
                 (decl uint d4 gx)
                 (decl uint hd4 (shr (field p hd) 2))
                 (when (>= d4 hd4) (return))
                 (decl ulong s4 (+ (* (call ulong bh) (call ulong (* 2 hd4))) (call ulong d4)))
                 (decl ulong o4 (+ (* (call ulong bh) (call ulong hd4)) (call ulong d4)))
                 (decl (device const float4*) qf4 (cast (device const float4*) q_full))
                 (set! (ref (cast (device float4*) q_out) o4) (ref qf4 s4))
                 (set! (ref (cast (device float4*) gate_out) o4) (ref qf4 (+ s4 (call ulong hd4))))
                 (return))
               (decl uint d gx)
               (when (>= d (field p hd)) (return))
               (decl ulong s (+ (* (call ulong bh) (call ulong (* 2 (field p hd)))) (call ulong d)))
               (decl ulong o (+ (* (call ulong bh) (call ulong (field p hd))) (call ulong d)))
               (set! (ref q_out o) (ref q_full s))
               (set! (ref gate_out o) (ref q_full (+ s (call ulong (field p hd)))))))))
    (finalize-staged-gpu-kernel target "qwen35_split_qg_0ulp" fn-name head-dim cst #t)))

(def (stage-gpu-qwen35-sigmoid-gate-0ulp (target : :symbol) (dim : :fixnum := 5120))
  => staged-gpu-kernel
  (unless (fx> dim 0)
    (error "stage-gpu-qwen35-sigmoid-gate-0ulp requires positive dim" dim))
  (let* ((cuda?   (gpu-target-is-cuda? target))
         (fn-name (string-append "kont_ast_qwen35_sigmoid_gate_d" (number->string dim)))
         (cst
           (gpu-dsl-unit portable cuda?
             (kernel ,fn-name
               (((device float*) x_inout (buffer 0))
                ((device const float*) gate (buffer 1))
                ((constant uint&) count (buffer 2))
                (uint gid thread_position_in_grid))
               (when (< gid count)
                 (set! (ref x_inout gid)
                       (* (ref x_inout gid) (/ 1.0 (+ 1.0 (expf (neg (ref gate gid))))))))))))
    (finalize-staged-gpu-kernel target "qwen35_sigmoid_gate_0ulp" fn-name dim cst #t)))

(def (stage-gpu-qwen35-gdn-v-perm-0ulp (target : :symbol) (dim : :fixnum := 5120))
  => staged-gpu-kernel
  (unless (fx> dim 0)
    (error "stage-gpu-qwen35-gdn-v-perm-0ulp requires positive dim" dim))
  (let* ((cuda?   (gpu-target-is-cuda? target))
         (fn-name (string-append "kont_ast_qwen35_gdn_v_perm_d" (number->string dim)))
         (params
           (if cuda?
             '(((device const float*) src_tiled (buffer 0))
               ((device float*) dst_grouped (buffer 1))
               ((constant Qwen35GdnPermParams&) p (buffer 2))
               (uint3 tgid threadgroup_position_in_grid)
               (uint3 tdim threads_per_threadgroup)
               (uint tid thread_index_in_threadgroup))
             '(((device const float*) src_tiled (buffer 0))
               ((device float*) dst_grouped (buffer 1))
               ((constant Qwen35GdnPermParams&) p (buffer 2))
               (uint2 gid thread_position_in_grid))))
         (coord-decls
           (if cuda?
             (gpu-dsl-stmts #t
               (decl uint d (+ (* (field tgid x) (field tdim x)) tid))
               (decl uint bh (field tgid y)))
             (gpu-dsl-stmts #f
               (decl uint d (field gid x))
               (decl uint bh (field gid y)))))
         (cst
           (gpu-dsl-unit portable cuda?
             (struct Qwen35GdnPermParams (uint B) (uint n_k) (uint n_v) (uint d_v))
             (kernel ,fn-name ,params
               ,@coord-decls
               (when (or (>= d (field p d_v)) (>= bh (* (field p B) (field p n_v)))) (return))
               (decl uint b (/ bh (field p n_v)))
               (decl uint dst_h (% bh (field p n_v)))
               (decl uint src_h dst_h)
               (when (and (> (field p n_k) 0) (< (field p n_k) (field p n_v))
                          (== (% (field p n_v) (field p n_k)) 0))
                 (decl uint rep (/ (field p n_v) (field p n_k)))
                 (decl uint k (/ dst_h rep))
                 (decl uint r (% dst_h rep))
                 (set! src_h (+ (* r (field p n_k)) k)))
               (decl ulong dv_tot (* (call ulong (field p n_v)) (call ulong (field p d_v))))
               (set! (ref dst_grouped (+ (* (call ulong b) dv_tot)
                                         (* (call ulong dst_h) (call ulong (field p d_v)))
                                         (call ulong d)))
                     (ref src_tiled (+ (* (call ulong b) dv_tot)
                                       (* (call ulong src_h) (call ulong (field p d_v)))
                                       (call ulong d))))))))
    (finalize-staged-gpu-kernel target "qwen35_gdn_v_perm_0ulp" fn-name dim cst #t)))

(def (stage-msl-qwen35-split-qg-0ulp (head-dim : :fixnum := 256)) => staged-msl-kernel
  (%q35-gpu->msl (stage-gpu-qwen35-split-qg-0ulp 'apple8-m2pro head-dim)))

(def (stage-msl-qwen35-sigmoid-gate-0ulp (dim : :fixnum := 5120)) => staged-msl-kernel
  (%q35-gpu->msl (stage-gpu-qwen35-sigmoid-gate-0ulp 'apple8-m2pro dim)))

(def (stage-msl-qwen35-gdn-v-perm-0ulp (dim : :fixnum := 5120)) => staged-msl-kernel
  (%q35-gpu->msl (stage-gpu-qwen35-gdn-v-perm-0ulp 'apple8-m2pro dim)))

;; ===========================================================================
;; 5-Backend Portable S-Tile-Lang IR Prototypes (Metal/CUDA/ROCm/Vulkan/Ascend)
;; ===========================================================================

(.def (Qwen35SplitQgTileOp. self [TileOpBase.])
  op-family: 'qwen-hybrid-ssm
  feature-name: 'attention-moe-ast
  impl-name: 'qwen35-split-qg-s-tile
  op-kind: 'qwen35-split-qg dtype-sym: 'f32 qname: "f32" pso-prefix: "kont_stile_qwen35"
  bm: 1 bn: 256 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 4096
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "kont_stile_qwen35_split_qg"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'kont_stile_qwen35_split_qg
        ((ro float q_full 0) (rw float q_out 1) (rw float gate_out 2)
         (const uint B 3) (const uint n_heads 4) (const uint hd 5))
        (decl uint gx (+ (* (gid-x) (u 256)) tid))
        (decl uint bh (gid-y))
        (if (or (>= bh (* B n_heads)) (>= gx hd)) ((return)))
        (decl ulong s (+ (* (call ulong bh) (call ulong (* (u 2) hd))) (call ulong gx)))
        (decl ulong o (+ (* (call ulong bh) (call ulong hd)) (call ulong gx)))
        (set! (ref q_out o) (ref q_full s))
        (set! (ref gate_out o) (ref q_full (+ s (call ulong hd)))))))

(.def (Qwen35SigmoidGateTileOp. self [TileOpBase.])
  op-family: 'qwen-hybrid-ssm
  feature-name: 'attention-moe-ast
  impl-name: 'qwen35-sigmoid-gate-s-tile
  op-kind: 'qwen35-sigmoid-gate dtype-sym: 'f32 qname: "f32" pso-prefix: "kont_stile_qwen35"
  bm: 1 bn: 256 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 4096
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "kont_stile_qwen35_sigmoid_gate"
  .emit-ast:
    (lambda (L)
      (tile-kernel-1d-tid L 'kont_stile_qwen35_sigmoid_gate
        ((rw float x_inout 0) (ro float gate 1) (const uint count 2))
        (decl uint idx (+ (* (gid-1d) (u 256)) tid))
        (if (< idx count)
          ((decl float g (ref gate idx))
           (set! (ref x_inout idx)
                 (* (ref x_inout idx) (/ (f 1.0) (+ (f 1.0) (call exp (neg g)))))))))))

(.def (Qwen35GdnVPermTileOp. self [TileOpBase.])
  op-family: 'qwen-hybrid-ssm
  feature-name: 'attention-moe-ast
  impl-name: 'qwen35-gdn-v-perm-s-tile
  op-kind: 'qwen35-gdn-v-perm dtype-sym: 'f32 qname: "f32" pso-prefix: "kont_stile_qwen35"
  bm: 1 bn: 256 bk: 256 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 4096
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "kont_stile_qwen35_gdn_v_perm"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'kont_stile_qwen35_gdn_v_perm
        ((ro float src_tiled 0) (rw float dst_grouped 1)
         (const uint B 2) (const uint n_k 3) (const uint n_v 4) (const uint d_v 5))
        (decl uint d (+ (* (gid-x) (u 256)) tid))
        (decl uint bh (gid-y))
        (if (or (>= d d_v) (>= bh (* B n_v)) (== n_v (u 0))) ((return)))
        (decl uint b (/ bh n_v))
        (decl uint dst_h (% bh n_v))
        (decl uint src_h dst_h)
        (if (and (> n_k (u 0)) (< n_k n_v) (== (% n_v n_k) (u 0)))
          ((decl uint rep (/ n_v n_k))
           (decl uint k (/ dst_h rep))
           (decl uint r (% dst_h rep))
           (set! src_h (+ (* r n_k) k))))
        (decl ulong dv_tot (* (call ulong n_v) (call ulong d_v)))
        (set! (ref dst_grouped (+ (* (call ulong b) dv_tot)
                                  (* (call ulong dst_h) (call ulong d_v))
                                  (call ulong d)))
              (ref src_tiled (+ (* (call ulong b) dv_tot)
                                (* (call ulong src_h) (call ulong d_v))
                                (call ulong d)))))))

(def +qwen-hybrid-s-tile-op-catalog+
  (list Qwen35SplitQgTileOp. Qwen35SigmoidGateTileOp. Qwen35GdnVPermTileOp.))

(def (emit-qwen-hybrid-s-tile-ops-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +qwen-hybrid-s-tile-op-catalog+))
