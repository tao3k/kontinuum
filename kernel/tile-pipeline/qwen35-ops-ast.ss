;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Live-ABI 0-ULP Qwen3.5 / Hybrid-SSM Utility
;;; Metal Kernels (`kernel/tile-pipeline/qwen35-ops-ast.ss`):
;;;   Authored 100% with the compile-time hygienic `gpu-dsl-unit` macro
;;;   (`compiler/abi/gpu-dsl.ss`), validated via `finalize-staged-gpu-kernel`:
;;;     1. `stage-msl-qwen35-split-qg-0ulp`     (`qwen35_split_qg_0ulp`)
;;;     2. `stage-msl-qwen35-sigmoid-gate-0ulp` (`qwen35_sigmoid_gate_0ulp`)
;;;     3. `stage-msl-qwen35-gdn-v-perm-0ulp`   (`qwen35_gdn_v_perm_0ulp`)
;;;
;;; Strictly zero `:clan/poo/*` imports (AOT True-SMP ready).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        "./msl-staging.ss"
        "./cross-backend-ast.ss")

(export stage-msl-qwen35-split-qg-0ulp
        stage-msl-qwen35-sigmoid-gate-0ulp
        stage-msl-qwen35-gdn-v-perm-0ulp)

(def (%q35-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source '(typed-gpu-ast) #t)))

(def (stage-msl-qwen35-split-qg-0ulp (head-dim : :fixnum := 256))
  => staged-msl-kernel
  (unless (fx> head-dim 0)
    (error "stage-msl-qwen35-split-qg-0ulp requires positive head-dim" head-dim))
  (let* ((fn-name (string-append "kont_ast_qwen35_split_qg_d" (number->string head-dim)))
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen35SplitQgParams (uint B) (uint n_heads) (uint hd) (uint _pad))
             (kernel ,fn-name
               (((device const float*) q_full (buffer 0))
                ((device float*) q_out (buffer 1))
                ((device float*) gate_out (buffer 2))
                ((constant Qwen35SplitQgParams&) p (buffer 3))
                (uint2 gid thread_position_in_grid))
               (decl uint bh (field gid y))
               (when (>= bh (* (field p B) (field p n_heads))) (return))
               (when (== (bit-and (field p hd) 3) 0)
                 (decl uint d4 (field gid x))
                 (decl uint hd4 (shr (field p hd) 2))
                 (when (>= d4 hd4) (return))
                 (decl ulong s4 (+ (* (call ulong bh) (call ulong (* 2 hd4))) (call ulong d4)))
                 (decl ulong o4 (+ (* (call ulong bh) (call ulong hd4)) (call ulong d4)))
                 (decl (device const float4*) qf4 (cast (device const float4*) q_full))
                 (set! (ref (cast (device float4*) q_out) o4) (ref qf4 s4))
                 (set! (ref (cast (device float4*) gate_out) o4) (ref qf4 (+ s4 (call ulong hd4))))
                 (return))
               (decl uint d (field gid x))
               (when (>= d (field p hd)) (return))
               (decl ulong s (+ (* (call ulong bh) (call ulong (* 2 (field p hd)))) (call ulong d)))
               (decl ulong o (+ (* (call ulong bh) (call ulong (field p hd))) (call ulong d)))
               (set! (ref q_out o) (ref q_full s))
               (set! (ref gate_out o) (ref q_full (+ s (call ulong (field p hd)))))))))
    (%q35-gpu->msl
      (finalize-staged-gpu-kernel 'apple8-m2pro "qwen35_split_qg_0ulp" fn-name head-dim cst #t))))

(def (stage-msl-qwen35-sigmoid-gate-0ulp (dim : :fixnum := 5120))
  => staged-msl-kernel
  (unless (fx> dim 0)
    (error "stage-msl-qwen35-sigmoid-gate-0ulp requires positive dim" dim))
  (let* ((fn-name (string-append "kont_ast_qwen35_sigmoid_gate_d" (number->string dim)))
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (kernel ,fn-name
               (((device float*) x_inout (buffer 0))
                ((device const float*) gate (buffer 1))
                ((constant uint&) count (buffer 2))
                (uint gid thread_position_in_grid))
               (when (< gid count)
                 (set! (ref x_inout gid)
                       (* (ref x_inout gid) (/ 1.0 (+ 1.0 (call exp (neg (ref gate gid))))))))))))
    (%q35-gpu->msl
      (finalize-staged-gpu-kernel 'apple8-m2pro "qwen35_sigmoid_gate_0ulp" fn-name dim cst #t))))

(def (stage-msl-qwen35-gdn-v-perm-0ulp (dim : :fixnum := 5120))
  => staged-msl-kernel
  (unless (fx> dim 0)
    (error "stage-msl-qwen35-gdn-v-perm-0ulp requires positive dim" dim))
  (let* ((fn-name (string-append "kont_ast_qwen35_gdn_v_perm_d" (number->string dim)))
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Qwen35GdnPermParams (uint B) (uint n_k) (uint n_v) (uint d_v))
             (kernel ,fn-name
               (((device const float*) src_tiled (buffer 0))
                ((device float*) dst_grouped (buffer 1))
                ((constant Qwen35GdnPermParams&) p (buffer 2))
                (uint2 gid thread_position_in_grid))
               (decl uint d (field gid x))
               (decl uint bh (field gid y))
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
    (%q35-gpu->msl
      (finalize-staged-gpu-kernel 'apple8-m2pro "qwen35_gdn_v_perm_0ulp" fn-name dim cst #t))))
