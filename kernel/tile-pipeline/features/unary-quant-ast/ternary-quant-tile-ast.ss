;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Split-SoA Q2T BM=8 Fused SwiGLU Kernels
;;; (`kernel/tile-pipeline/features/unary-quant-ast/ternary-quant-tile-ast.ss`, ADR-0071 Pillar III Wave 3):
;;;   Replaces `csrc/backends/metal/shaders_q2t_bm8.h` (219L) with single-source
;;;   validated `gpu-dsl-unit` CSTs for both FastCommodity (`fastMathEnabled=YES`)
;;;   and Strict Audit0ULP (`fastMathEnabled=NO`, separate MTLLibrary):
;;;     1. `kont_msl_q2t_fused_swiglu_bm8_tglut_4sg_nr1`
;;;     2. `kont_msl_q2t_fused_swiglu_0ulp_b8`
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export stage-msl-q2t-swiglu-bm8-fast
        stage-msl-q2t-swiglu-bm8-audit)

(def (%q2t8-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def +q2t-bm8-params-cst+
  (car (gpu-dsl-stmts #f
         (struct Q2tBm8Params (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h)))))

;;; 1. FastCommodity BM=8 NR=1 Q2T Fused Gate+Up+SwiGLU TG-LUT (4SG=128t)
(def (stage-msl-q2t-swiglu-bm8-fast (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (%q2t8-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro "q2t_swiglu_bm8_fast"
      "kont_ast_q2t_swiglu_bm8_fast" k-dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        ,+q2t-bm8-params-cst+
        (inline-fn half4 bm8_q2t_u8_to_h4 ((uint b))
          (decl ushort4 u (call ushort4 (bit-and b 3) (bit-and (shr b 2) 3) (bit-and (shr b 4) 3) (bit-and (shr b 6) 3)))
          (return (- (call-t as_type (half4) (bit-or u (call ushort4 25600))) (call half4 (half 1025.0)))))
        (kernel kont_ast_q2t_swiglu_bm8_fast
          (((device const half4*) Ah (buffer 0))
           ((device const uint*) Wg (buffer 1))
           ((device const uint*) Wu (buffer 2))
           ((device float*) C (buffer 3))
           ((constant Q2tBm8Params&) p (buffer 4))
           (uint3 tgid threadgroup_position_in_grid)
           (uint tid thread_index_in_threadgroup)
           (uint sgid simdgroup_index_in_threadgroup)
           (uint lane thread_index_in_simdgroup))
          (tg-array half4 lut 256)
          (for (decl uint i tid) (< i 256) (+= i 128)
            (set! (ref lut i) (call bm8_q2t_u8_to_h4 i)))
          (tg-barrier)
          (const-decl uint b0 (* (field tgid y) 8))
          (const-decl uint r0 (+ (* (field tgid x) 4) sgid))
          (when (or (>= b0 (field p B)) (>= r0 (field p N))) (return))
          (const-decl uint nb  (field p nb))
          (const-decl uint n_w (* nb 8))
          (const-decl uint K4  (shr (field p K) 2))
          (const-decl uint bn  (call min (u 8) (- (field p B) b0)))
          (decl (device const uint*) wg (+ Wg (* (call ulong r0) (call ulong n_w))))
          (decl (device const uint*) wu (+ Wu (* (call ulong r0) (call ulong n_w))))
          (decl (device const half*) sg (+ (cast (device const half*) Wg) (field p sc_off_h) (* (call ulong r0) (call ulong nb))))
          (decl (device const half*) su (+ (cast (device const half*) Wu) (field p sc_off_h) (* (call ulong r0) (call ulong nb))))
          (array-decl float ag 8)
          (array-decl float au 8)
          (unroll-for b 8 (set! (ref ag b) 0.0) (set! (ref au b) 0.0))
          (for (decl uint wi lane) (< wi n_w) (+= wi 32)
            (decl uint blk (shr wi 3))
            (decl uchar4 wbg (call-t as_type (uchar4) (ref wg wi)))
            (decl uchar4 wbu (call-t as_type (uchar4) (ref wu wi)))
            (decl float scg (call float (ref sg blk)))
            (decl float scu (call float (ref su blk)))
            (decl half4 g0 (ref lut (field wbg x))) (decl half4 g1 (ref lut (field wbg y)))
            (decl half4 g2 (ref lut (field wbg z))) (decl half4 g3 (ref lut (field wbg w)))
            (decl half4 u0 (ref lut (field wbu x))) (decl half4 u1 (ref lut (field wbu y)))
            (decl half4 u2 (ref lut (field wbu z))) (decl half4 u3 (ref lut (field wbu w)))
            (decl ulong koff (* (call ulong wi) (ul 4)))
            (unroll-for b 8
              (when (< b bn)
                (decl (device const half4*) ap (+ Ah (* (call ulong (+ b0 b)) (call ulong K4)) koff))
                (decl half4 x0 (ref ap 0)) (decl half4 x1 (ref ap 1))
                (decl half4 x2 (ref ap 2)) (decl half4 x3 (ref ap 3))
                (decl half4 dg (* g0 x0))
                (set! dg (fma g1 x1 dg)) (set! dg (fma g2 x2 dg)) (set! dg (fma g3 x3 dg))
                (decl half4 du (* u0 x0))
                (set! du (fma u1 x1 du)) (set! du (fma u2 x2 du)) (set! du (fma u3 x3 du))
                (decl float4 fdg (call float4 dg))
                (decl float4 fdu (call float4 du))
                (+= (ref ag b) (* scg (+ (+ (field fdg x) (field fdg y)) (+ (field fdg z) (field fdg w)))))
                (+= (ref au b) (* scu (+ (+ (field fdu x) (field fdu y)) (+ (field fdu z) (field fdu w))))))))
          (unroll-for b 8
            (decl float tg (call simd_sum (ref ag b)))
            (decl float tu (call simd_sum (ref au b)))
            (when (and (== lane 0) (< b bn))
              (decl float silu (/ tg (+ 1.0 (expf (neg tg)))))
              (set! (ref C (+ (* (call ulong (+ b0 b)) (call ulong (field p N))) (call ulong r0))) (* silu tu))))))
      #f)))

;;; 2. Strict Audit0ULP BM=8 NR=1 Q2T Fused Gate+Up+SwiGLU (4SG=128t, fastMathEnabled=NO)
(def (stage-msl-q2t-swiglu-bm8-audit (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (%q2t8-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro "q2t_swiglu_bm8_audit"
      "kont_ast_q2t_swiglu_bm8_audit" k-dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        ,+q2t-bm8-params-cst+
        (inline-fn float4 bm8_q2t_u8_to_f4 ((uint b))
          (decl ushort4 u (call ushort4 (bit-and b 3) (bit-and (shr b 2) 3) (bit-and (shr b 4) 3) (bit-and (shr b 6) 3)))
          (return (call float4 (- (call-t as_type (half4) (bit-or u (call ushort4 25600))) (call half4 (half 1025.0))))))
        (kernel kont_ast_q2t_swiglu_bm8_audit
          (((device const float4*) A (buffer 0))
           ((device const uint*) Wg (buffer 1))
           ((device const uint*) Wu (buffer 2))
           ((device float*) C (buffer 3))
           ((constant Q2tBm8Params&) p (buffer 4))
           (uint3 tgid threadgroup_position_in_grid)
           (uint sgid simdgroup_index_in_threadgroup)
           (uint lane thread_index_in_simdgroup))
          (const-decl uint row    (+ (* (field tgid x) 4) sgid))
          (const-decl uint m_base (* (field tgid y) 8))
          (when (or (>= row (field p N)) (>= m_base (field p B))) (return))
          (const-decl uint nb   (field p nb))
          (const-decl uint n_w  (* nb 8))
          (const-decl uint k_f4 (shr (field p K) 2))
          (const-decl uint bn   (call min (u 8) (- (field p B) m_base)))
          (decl (device const uint*) wg (+ Wg (* (call ulong row) (call ulong n_w))))
          (decl (device const uint*) wu (+ Wu (* (call ulong row) (call ulong n_w))))
          (decl (device const half*) sg (+ (cast (device const half*) Wg) (field p sc_off_h) (* (call ulong row) (call ulong nb))))
          (decl (device const half*) su (+ (cast (device const half*) Wu) (field p sc_off_h) (* (call ulong row) (call ulong nb))))
          (array-decl float ag 8)
          (array-decl float au 8)
          (unroll-for bm 8 (set! (ref ag bm) 0.0) (set! (ref au bm) 0.0))
          (for (decl uint wi lane) (< wi n_w) (+= wi 32)
            (decl uint blk (shr wi 3))
            (decl uint wgv (ref wg wi))
            (decl uint wuv (ref wu wi))
            (decl float dsg (call float (ref sg blk)))
            (decl float dsu (call float (ref su blk)))
            (decl float4 g0 (call bm8_q2t_u8_to_f4 wgv))          (decl float4 g1 (call bm8_q2t_u8_to_f4 (shr wgv 8)))
            (decl float4 g2 (call bm8_q2t_u8_to_f4 (shr wgv 16))) (decl float4 g3 (call bm8_q2t_u8_to_f4 (shr wgv 24)))
            (decl float4 u0 (call bm8_q2t_u8_to_f4 wuv))          (decl float4 u1 (call bm8_q2t_u8_to_f4 (shr wuv 8)))
            (decl float4 u2 (call bm8_q2t_u8_to_f4 (shr wuv 16))) (decl float4 u3 (call bm8_q2t_u8_to_f4 (shr wuv 24)))
            (decl ulong koff (* (call ulong wi) (ul 4)))
            (unroll-for bm 8
              (when (< bm bn)
                (decl (device const float4*) am (+ A (* (call ulong (+ m_base bm)) (call ulong k_f4)) koff))
                (decl float4 x0 (ref am 0)) (decl float4 x1 (ref am 1))
                (decl float4 x2 (ref am 2)) (decl float4 x3 (ref am 3))
                (decl float4 dg (* g0 x0))
                (set! dg (fma g1 x1 dg)) (set! dg (fma g2 x2 dg)) (set! dg (fma g3 x3 dg))
                (decl float4 du (* u0 x0))
                (set! du (fma u1 x1 du)) (set! du (fma u2 x2 du)) (set! du (fma u3 x3 du))
                (+= (ref ag bm) (* dsg (+ (+ (field dg x) (field dg y)) (+ (field dg z) (field dg w)))))
                (+= (ref au bm) (* dsu (+ (+ (field du x) (field du y)) (+ (field du z) (field du w))))))))
          (unroll-for bm 8
            (decl float vg (call simd_sum (ref ag bm)))
            (decl float vu (call simd_sum (ref au bm)))
            (when (and (== lane 0) (< bm bn))
              (set! (ref C (+ (* (call ulong (+ m_base bm)) (call ulong (field p N))) (call ulong row)))
                    (* (/ vg (+ 1.0 (expf (neg vg)))) vu))))))
      #f)))
