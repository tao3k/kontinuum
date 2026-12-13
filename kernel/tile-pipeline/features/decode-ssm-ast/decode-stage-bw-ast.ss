;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Phase F / P3c Decode Bandwidth Metal Kernel
;;; (`kernel/tile-pipeline/features/decode-ssm-ast/decode-stage-bw-ast.ss`, ADR-0071 Pillar III):
;;;   Replaces `csrc/backends/metal/shaders_p3c_decode_bw.h` (121L) with a
;;;   single-source validated `gpu-dsl-unit` CST covering:
;;;     1. `kont_msl_fused_qkv_q4_8x32` (high-occupancy 4-SG 5.7 KB TG SRAM
;;;        single-pass fused QKV for Q4_0, B <= 8, 0-ULP step-8 MMA order)
;;;
;;; Concatenated into `metal_runtime.m` `fullSrc` after `shaders_gemm.h`
;;; (`q4_clamp_h4`, `q4_unpack_h4`) and `shaders_p3b_decode.h`
;;; (`struct FusedQkvParams`), so assembled with `omit-std-header? = #t`.
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export stage-msl-fused-qkv-q4-8x32)

(def (%p3c-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%p3c-qkv-select-stmts)
  (gpu-dsl-stmts #f
    (decl uint b0   (* (field tgid y) 8))
    (decl uint g_n0 (* (field tgid x) 32))
    (decl (device const uchar*) W_sel)
    (decl (device float*) C_sel)
    (decl ulong qs_off)
    (decl uint local_n0)
    (decl uint local_N)
    (if (< g_n0 (field p H))
      ((set! W_sel Wq) (set! C_sel Q) (set! qs_off (field p qs_off_q))
       (set! local_n0 g_n0) (set! local_N (field p H)))
      ((if (< g_n0 (+ (field p H) (field p KV)))
         ((set! W_sel Wk) (set! C_sel K) (set! qs_off (field p qs_off_kv))
          (set! local_n0 (- g_n0 (field p H))) (set! local_N (field p KV)))
         ((set! W_sel Wv) (set! C_sel V) (set! qs_off (field p qs_off_kv))
          (set! local_n0 (- (- g_n0 (field p H)) (field p KV)))
          (set! local_N (field p KV))))))))

(def (%p3c-qkv-kloop-stmts)
  (gpu-dsl-stmts #f
    (for (decl ulong blk0 (ul 0)) (< blk0 nb) (+= blk0 (ul 2))
      (decl ulong k_base (shl blk0 5))
      (if (and valid_a (< (+ k_base (call ulong ca0)) (call ulong (field p H))))
        ((set! (deref-cast (threadgroup half4*) (addr (ref2 sA r_a ca0)))
               (call q4_clamp_h4
                     (deref-cast (device const float4*)
                                 (+ A (* (call ulong bg) (call ulong (field p H))) k_base (call ulong ca0))))))
        ((set! (deref-cast (threadgroup half4*) (addr (ref2 sA r_a ca0)))
               (call half4 (half 0.0)))))
      (decl ulong blk (+ blk0 (call ulong bi)))
      (decl (threadgroup half4*) dst
            (cast (threadgroup half4*) (addr (ref2 sW r_w (+ (shl bi 5) (shl hi 4))))))
      (if (and valid_w (< blk nb))
        ((decl ulong idx (+ (* (call ulong ng) nb) blk))
         (decl uint2 w (ref q2 (+ (* idx (ul 2)) (call ulong hi))))
         (decl half d (ref sc idx))
         (call-stmt q4_unpack_h4 (field w x) d (+ dst (int 0)))
         (call-stmt q4_unpack_h4 (field w y) d (+ dst (int 2))))
        ((set! (ref dst 0) (call half4 (half 0.0)))
         (set! (ref dst 1) (call half4 (half 0.0)))
         (set! (ref dst 2) (call half4 (half 0.0)))
         (set! (ref dst 3) (call half4 (half 0.0)))))
      (tg-barrier)
      (for (decl uint ks 0) (< ks 64) (+= ks 8)
        (decl simdgroup_half8x8 a_m)
        (decl simdgroup_half8x8 w_m)
        (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) (int 72))
        (call-stmt simdgroup_load w_m (addr (ref2 sW sg_n ks)) (int 72) (call ulong2 (int 0) (int 0)) true)
        (call-stmt simdgroup_multiply_accumulate acc a_m w_m acc))
      (tg-barrier))))

(def (%p3c-qkv-epilogue-stmts)
  (gpu-dsl-stmts #f
    (decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sW 0 0))))
    (call-stmt simdgroup_store acc (+ sOut sg_n) (int 32))
    (tg-barrier)
    (decl uint ro (shr tid 4))
    (decl uint co (shl (bit-and tid 15) 1))
    (when (< (+ b0 ro) (field p B))
      (when (< (+ local_n0 co) local_N)
        (set! (ref C_sel (+ (* (call ulong (+ b0 ro)) (call ulong local_N)) (call ulong (+ local_n0 co))))
              (ref sOut (+ (* ro 32) co))))
      (when (< (+ (+ local_n0 co) 1) local_N)
        (set! (ref C_sel (+ (* (call ulong (+ b0 ro)) (call ulong local_N)) (call ulong (+ (+ local_n0 co) 1))))
              (ref sOut (+ (+ (* ro 32) co) 1)))))))

;;; 1. High-Occupancy 4-Simdgroup Fused QKV for Q4_0 (`8x32`, B <= 8)
(def (stage-msl-fused-qkv-q4-8x32 (dim : :fixnum := 4096)) => staged-msl-kernel
  (let ((sel-stmts  (%p3c-qkv-select-stmts))
        (loop-stmts (%p3c-qkv-kloop-stmts))
        (epi-stmts  (%p3c-qkv-epilogue-stmts)))
    (%p3c-gpu->msl
      (finalize-staged-gpu-kernel 'apple8-m2pro "fused_qkv_q4_8x32"
        "kont_ast_fused_qkv_q4_8x32" dim
        (gpu-dsl-unit msl #f
          (include <metal_stdlib>)
          (using metal)
          (kernel kont_ast_fused_qkv_q4_8x32
            (((device const float*) A (buffer 0))
             ((device const uchar*) Wq (buffer 1))
             ((device const uchar*) Wk (buffer 2))
             ((device const uchar*) Wv (buffer 3))
             ((device float*) Q (buffer 4))
             ((device float*) K (buffer 5))
             ((device float*) V (buffer 6))
             ((constant FusedQkvParams&) p (buffer 7))
             (uint2 tgid threadgroup_position_in_grid)
             (uint tid thread_index_in_threadgroup)
             (uint sg simdgroup_index_in_threadgroup))
            ,@sel-stmts
            (tg-array2 half sA 8 72)
            (tg-array2 half sW 32 72)
            (decl simdgroup_float8x8 acc (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
            (decl uint sg_n (* sg 8))
            (decl ulong nb (call ulong (shr (field p H) 5)))
            (decl (device const uint2*) q2 (cast (device const uint2*) W_sel))
            (decl (device const half*)  sc (cast (device const half*) (+ W_sel qs_off)))
            (decl uint r_a (shr tid 4))
            (decl uint ca0 (shl (bit-and tid 15) 2))
            (decl uint bg  (+ b0 r_a))
            (decl bool valid_a (< bg (field p B)))
            (decl uint r_w (shr tid 2))
            (decl uint bi  (bit-and (shr tid 1) 1))
            (decl uint hi  (bit-and tid 1))
            (decl uint ng  (+ local_n0 r_w))
            (decl bool valid_w (< ng local_N))
            ,@loop-stmts
            ,@epi-stmts))
        #f))))
