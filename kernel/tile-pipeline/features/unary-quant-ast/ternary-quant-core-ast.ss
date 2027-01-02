;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Split-SoA 2-Bit Ternary (`Q2T`) Core &
;;; Audit0ULP Metal Kernels (`kernel/tile-pipeline/features/unary-quant-ast/ternary-quant-core-ast.ss`, ADR-0071):
;;;   Together with `q2t-core-amx-ast.ss`, replaces `csrc/backends/metal/shaders_q2t.h`
;;;   (756L, 13 kernels) with single-source validated `gpu-dsl-unit` CSTs.
;;;   This module defines all 4 parameter structs, shared inline unpack/dot
;;;   helpers, and all 8 utility + strict Audit0ULP kernels:
;;;     1. `kont_msl_ptq1_to_q2t_repack`
;;;     2. `kont_msl_f32_to_f16_pad`
;;;     3. `kont_msl_q2t_gemv_b1_nr2`
;;;     4. `kont_msl_q2t_gemv_b1_nr4`
;;;     5. `kont_msl_q2t_gemm_0ulp_b4`
;;;     6. `kont_msl_q2t_fused_swiglu_b1`
;;;     7. `kont_msl_q2t_fused_swiglu_0ulp_b4`
;;;     8. `kont_msl_q2t_fused_multi_b1`
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export +q2t-params-cst+
        +q2t-multi-params-cst+
        +q2t-f32-to-f16-pad-params-cst+
        +q2t-repack-params-cst+
        +q2t-u8-to-h4-cst+
        +q2t-core-helpers-cst+
        stage-msl-ptq1-to-q2t-repack
        stage-msl-f32-to-f16-pad
        stage-msl-q2t-gemv-b1
        stage-msl-q2t-gemm-0ulp-b4
        stage-msl-q2t-fused-swiglu-b1
        stage-msl-q2t-fused-swiglu-0ulp-b4
        stage-msl-q2t-fused-multi-b1)

(def (%q2tc-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%q2tc-finalize op fn-name dim helpers params body)
  (%q2tc-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        ,@helpers
        (kernel ,fn-name ,params ,@body))
      #f)))

(def +q2t-params-cst+
  (car (gpu-dsl-stmts #f
         (struct Q2tParams (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h)))))

(def +q2t-multi-params-cst+
  (car (gpu-dsl-stmts #f
         (struct Q2tMultiParams
           (uint B) (uint K) (uint nb) (uint n_outs)
           (uint n0) (uint n1) (uint n2) (uint n3)
           (ulong sc0_h) (ulong sc1_h) (ulong sc2_h) (ulong sc3_h)))))

(def +q2t-f32-to-f16-pad-params-cst+
  (car (gpu-dsl-stmts #f
         (struct F32ToF16PadParams (uint B) (uint B_pad) (uint K)))))

(def +q2t-repack-params-cst+
  (car (gpu-dsl-stmts #f
         (struct Q2tRepackParams (uint n_blks_total) (uint blk_offset) (uint chunk_blks)))))

(def +q2t-u8-to-h4-cst+
  (gpu-dsl-inline #f half4 q2t_u8_to_h4 ((uint b))
    (decl ushort4 u (call ushort4 (bit-and b 3) (bit-and (shr b 2) 3)
                          (bit-and (shr b 4) 3) (bit-and (shr b 6) 3)))
    (return (- (call-t as_type (half4) (bit-or u (call ushort4 25600))) (call half4 (half 1025.0))))))

(def +q2t-u8-to-f4-cst+
  (gpu-dsl-inline #f float4 q2t_u8_to_f4 ((uint b))
    (return (call float4 (call q2t_u8_to_h4 b)))))

(def +q2t-ptq1-trit-q-at-cst+
  (gpu-dsl-inline #f uint q2t_ptq1_trit_q_at (((device const uchar*) bp) (uint idx))
    (decl uint b) (decl uint n)
    (if (< idx 80)
      ((set! n (shr idx 4))
       (set! b (call uint (ref bp (bit-and idx 15)))))
      ((if (< idx 120)
         ((decl uint r (- idx 80))
          (set! n (shr r 3))
          (set! b (call uint (ref bp (+ 16 (bit-and r 7))))))
         ((decl uint r (- idx 120))
          (set! n (shr r 1))
          (set! b (call uint (ref bp (+ 24 (bit-and r 1)))))))))
    (decl uint pw (?: (== n 0) 1 (?: (== n 1) 3 (?: (== n 2) 9 (?: (== n 3) 27 81)))))
    (return (shr (* (bit-and (* b pw) 255) 3) 8))))

(def +q2t-dot16-f32-cst+
  (gpu-dsl-inline #f float q2t_dot16_f32 ((uint w) (float4 x0) (float4 x1) (float4 x2) (float4 x3))
    (decl float4 d (* (call q2t_u8_to_f4 w) x0))
    (set! d (fma (call q2t_u8_to_f4 (shr w 8))  x1 d))
    (set! d (fma (call q2t_u8_to_f4 (shr w 16)) x2 d))
    (set! d (fma (call q2t_u8_to_f4 (shr w 24)) x3 d))
    (return (+ (+ (field d x) (field d y)) (+ (field d z) (field d w))))))

(def +q2t-core-helpers-cst+
  (list +q2t-u8-to-h4-cst+
        +q2t-u8-to-f4-cst+
        +q2t-dot16-f32-cst+))

;;; 1. Zero-spill register-only GPU PTQ1_0 (28 B/blk) -> Split-SoA Q2T (34 B/blk) repack
(def (stage-msl-ptq1-to-q2t-repack (dim : :fixnum := 5120)) => staged-msl-kernel
  (%q2tc-finalize "ptq1_to_q2t_repack" "kont_ast_ptq1_to_q2t_repack" dim
    (list +q2t-repack-params-cst+ +q2t-ptq1-trit-q-at-cst+)
    '(((device const uchar*) ptq_in (buffer 0))
      ((device uint*) q2t_out (buffer 1))
      ((constant Q2tRepackParams&) p (buffer 2))
      (uint gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (decl uint local_blk (shr gid 3))
      (decl uint w_in_blk  (bit-and gid 7))
      (when (>= local_blk (field p chunk_blks)) (return))
      (decl uint global_blk (+ (field p blk_offset) local_blk))
      (decl (device const uchar*) bp (+ ptq_in (* (call ulong local_blk) (ul 28))))
      (when (== w_in_blk 0)
        (decl (device half*) scales (cast (device half*) (+ q2t_out (* (call ulong (field p n_blks_total)) (ul 8)))))
        (set! (ref scales global_blk) (deref-cast (device const half*) (+ bp 26))))
      (decl uint base (* w_in_blk 16))
      (decl uint acc 0)
      (unroll-for j 16
        (set! acc (bit-or acc (shl (call q2t_ptq1_trit_q_at bp (+ base j)) (* j 2)))))
      (set! (ref q2t_out (+ (* (call ulong global_blk) (ul 8)) (call ulong w_in_blk))) acc))))

;;; 2. Padded F32 -> F16 activation converter
(def (stage-msl-f32-to-f16-pad (dim : :fixnum := 5120)) => staged-msl-kernel
  (%q2tc-finalize "f32_to_f16_pad" "kont_ast_f32_to_f16_pad" dim
    (list +q2t-f32-to-f16-pad-params-cst+)
    '(((device const float*) src (buffer 0))
      ((device half*) dst (buffer 1))
      ((constant F32ToF16PadParams&) p (buffer 2))
      (uint gid thread_position_in_grid))
    (gpu-dsl-stmts #f
      (decl uint total (* (field p B_pad) (field p K)))
      (when (>= gid total) (return))
      (decl uint valid (* (field p B) (field p K)))
      (set! (ref dst gid) (?: (< gid valid) (call half (ref src gid)) (call half (half 0.0)))))))

;;; 3A/3B. Parametric 0-ULP B=1 Q2T GEMV (2SG = 64t, NR in {2, 4})
(def (stage-msl-q2t-gemv-b1 (nr : :fixnum) (dim : :fixnum := 5120)) => staged-msl-kernel
  (let* ((op (string-append "q2t_gemv_b1_nr" (number->string nr)))
         (fn (string-append "kont_ast_" op))
         (tg-rows (fx* 2 nr)))
    (%q2tc-finalize op fn dim
      (cons +q2t-params-cst+ +q2t-core-helpers-cst+)
      '(((device const float4*) A (buffer 0))
        ((device const uint*) W (buffer 1))
        ((device float*) C (buffer 2))
        ((constant Q2tParams&) p (buffer 3))
        (uint3 tgid threadgroup_position_in_grid)
        (uint sgid simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (gpu-dsl-stmts #f
        (const-decl uint row_base (+ (* (field tgid x) (u ,tg-rows)) (* sgid (u ,nr))))
        (const-decl uint nb (field p nb))
        (const-decl uint n_w (* nb 8))
        (decl (device const half*) scales (+ (cast (device const half*) W) (field p sc_off_h)))
        (array-decl float acc ,nr)
        (unroll-for r ,nr (set! (ref acc r) 0.0))
        (for (decl uint wi lane) (< wi n_w) (+= wi 32)
          (decl uint blk (shr wi 3))
          (decl float4 x0 (ref A (+ (* wi 4) 0))) (decl float4 x1 (ref A (+ (* wi 4) 1)))
          (decl float4 x2 (ref A (+ (* wi 4) 2))) (decl float4 x3 (ref A (+ (* wi 4) 3)))
          (unroll-for r ,nr
            (decl uint row (+ row_base r))
            (when (< row (field p N))
              (decl uint w (ref W (+ (* (call ulong row) (call ulong n_w)) (call ulong wi))))
              (+= (ref acc r) (* (call float (ref scales (+ (* (call ulong row) (call ulong nb)) (call ulong blk))))
                                 (call q2t_dot16_f32 w x0 x1 x2 x3))))))
        (unroll-for r ,nr
          (decl float v (call simd_sum (ref acc r)))
          (when (and (== lane 0) (< (+ row_base r) (field p N)))
            (set! (ref C (+ row_base r)) v)))))))

;;; 3C. Audit0ULP Batch Q2T GEMM (BM=4, 2SG = 64t, NR=2 -> 4 rows x 4 cols/TG)
(def (%q2tc-gemm-0ulp-b4-loop-stmts)
  (gpu-dsl-stmts #f
    (for (decl uint wi lane) (< wi n_w) (+= wi 32)
      (decl uint blk (shr wi 3))
      (decl uint w0 (ref w0p wi))
      (decl uint w1 (?: has1 (ref w1p wi) #x55555555))
      (decl float s0 (call float (ref s0p blk)))
      (decl float s1 (?: has1 (call float (ref s1p blk)) 0.0))
      (decl float4 v00 (call q2t_u8_to_f4 w0))          (decl float4 v01 (call q2t_u8_to_f4 (shr w0 8)))
      (decl float4 v02 (call q2t_u8_to_f4 (shr w0 16))) (decl float4 v03 (call q2t_u8_to_f4 (shr w0 24)))
      (decl float4 v10 (call q2t_u8_to_f4 w1))          (decl float4 v11 (call q2t_u8_to_f4 (shr w1 8)))
      (decl float4 v12 (call q2t_u8_to_f4 (shr w1 16))) (decl float4 v13 (call q2t_u8_to_f4 (shr w1 24)))
      (decl ulong koff (* (call ulong wi) (ul 4)))
      (unroll-for bm 4
        (when (< bm bn)
          (decl (device const float4*) am (+ A (* (call ulong (+ mb bm)) (call ulong k_f4)) koff))
          (decl float4 x0 (ref am 0)) (decl float4 x1 (ref am 1))
          (decl float4 x2 (ref am 2)) (decl float4 x3 (ref am 3))
          (decl float4 d0 (* v00 x0))
          (set! d0 (fma v01 x1 d0)) (set! d0 (fma v02 x2 d0)) (set! d0 (fma v03 x3 d0))
          (+= (ref acc0 bm) (* s0 (+ (+ (field d0 x) (field d0 y)) (+ (field d0 z) (field d0 w)))))
          (when has1
            (decl float4 d1 (* v10 x0))
            (set! d1 (fma v11 x1 d1)) (set! d1 (fma v12 x2 d1)) (set! d1 (fma v13 x3 d1))
            (+= (ref acc1 bm) (* s1 (+ (+ (field d1 x) (field d1 y)) (+ (field d1 z) (field d1 w)))))))))))

(def (stage-msl-q2t-gemm-0ulp-b4 (dim : :fixnum := 5120)) => staged-msl-kernel
  (let ((loop-stmts (%q2tc-gemm-0ulp-b4-loop-stmts)))
    (%q2tc-finalize "q2t_gemm_0ulp_b4" "kont_ast_q2t_gemm_0ulp_b4" dim
      (list +q2t-params-cst+ +q2t-u8-to-h4-cst+ +q2t-u8-to-f4-cst+)
      '(((device const float4*) A (buffer 0))
        ((device const uint*) W (buffer 1))
        ((device float*) C (buffer 2))
        ((constant Q2tParams&) p (buffer 3))
        (uint3 tgid threadgroup_position_in_grid)
        (uint sgid simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (gpu-dsl-stmts #f
        (const-decl uint rb (+ (* (field tgid x) 4) (* sgid 2)))
        (const-decl uint mb (* (field tgid y) 4))
        (when (or (>= rb (field p N)) (>= mb (field p B))) (return))
        (const-decl uint nb (field p nb))
        (const-decl uint n_w (* nb 8))
        (const-decl uint k_f4 (shr (field p K) 2))
        (const-decl bool has1 (< (+ rb 1) (field p N)))
        (const-decl uint bn (call min (u 4) (- (field p B) mb)))
        (decl (device const uint*) w0p (+ W (* (call ulong rb) (call ulong n_w))))
        (decl (device const uint*) w1p (?: has1 (+ w0p (call ulong n_w)) w0p))
        (decl (device const half*) s0p (+ (cast (device const half*) W) (field p sc_off_h) (* (call ulong rb) (call ulong nb))))
        (decl (device const half*) s1p (?: has1 (+ s0p (call ulong nb)) s0p))
        (array-decl float acc0 4) (array-decl float acc1 4)
        (unroll-for bm 4 (set! (ref acc0 bm) 0.0) (set! (ref acc1 bm) 0.0))
        ,@loop-stmts
        (unroll-for bm 4
          (decl float v0 (call simd_sum (ref acc0 bm)))
          (decl float v1 (call simd_sum (ref acc1 bm)))
          (when (and (== lane 0) (< bm bn))
            (set! (ref C (+ (* (call ulong (+ mb bm)) (call ulong (field p N))) (call ulong rb))) v0)
            (when has1
              (set! (ref C (+ (* (call ulong (+ mb bm)) (call ulong (field p N))) (call ulong (+ rb 1)))) v1))))))))

;;; 4A. B=1 Q2T Fused Gate+Up+SwiGLU (2SG = 64t, NR=4 -> 8 rows/TG, FP32-exact 0-ULP)
(def (stage-msl-q2t-fused-swiglu-b1 (dim : :fixnum := 5120)) => staged-msl-kernel
  (%q2tc-finalize "q2t_fused_swiglu_b1" "kont_ast_q2t_fused_swiglu_b1" dim
    (cons +q2t-params-cst+ +q2t-core-helpers-cst+)
    '(((device const float4*) A (buffer 0))
      ((device const uint*) Wg (buffer 1))
      ((device const uint*) Wu (buffer 2))
      ((device float*) C (buffer 3))
      ((constant Q2tParams&) p (buffer 4))
      (uint3 tgid threadgroup_position_in_grid)
      (uint sgid simdgroup_index_in_threadgroup)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (const-decl uint row_base (+ (* (field tgid x) 8) (* sgid 4)))
      (const-decl uint nb (field p nb))
      (const-decl uint n_w (* nb 8))
      (decl (device const half*) sg (+ (cast (device const half*) Wg) (field p sc_off_h)))
      (decl (device const half*) su (+ (cast (device const half*) Wu) (field p sc_off_h)))
      (array-decl float ag 4) (array-decl float au 4)
      (unroll-for r 4 (set! (ref ag r) 0.0) (set! (ref au r) 0.0))
      (for (decl uint wi lane) (< wi n_w) (+= wi 32)
        (decl uint blk (shr wi 3))
        (decl float4 x0 (ref A (+ (* wi 4) 0))) (decl float4 x1 (ref A (+ (* wi 4) 1)))
        (decl float4 x2 (ref A (+ (* wi 4) 2))) (decl float4 x3 (ref A (+ (* wi 4) 3)))
        (unroll-for r 4
          (decl uint row (+ row_base r))
          (when (< row (field p N))
            (decl ulong wo (+ (* (call ulong row) (call ulong n_w)) (call ulong wi)))
            (decl ulong so (+ (* (call ulong row) (call ulong nb))  (call ulong blk)))
            (+= (ref ag r) (* (call float (ref sg so)) (call q2t_dot16_f32 (ref Wg wo) x0 x1 x2 x3)))
            (+= (ref au r) (* (call float (ref su so)) (call q2t_dot16_f32 (ref Wu wo) x0 x1 x2 x3))))))
      (unroll-for r 4
        (decl float vg (call simd_sum (ref ag r)))
        (decl float vu (call simd_sum (ref au r)))
        (decl uint row (+ row_base r))
        (when (and (== lane 0) (< row (field p N)))
          (set! (ref C row) (* (/ vg (+ 1.0 (expf (neg vg)))) vu)))))))

;;; 4B. Audit0ULP Batch Q2T Fused Gate+Up+SwiGLU (BM=4, 2SG = 64t, NR=1 -> 2 cols/TG)
(def (%q2tc-swiglu-0ulp-b4-loop-stmts)
  (gpu-dsl-stmts #f
    (for (decl uint wi lane) (< wi n_w) (+= wi 32)
      (decl uint blk (shr wi 3))
      (decl ulong wo (+ (* (call ulong row) (call ulong n_w)) (call ulong wi)))
      (decl ulong so (+ (* (call ulong row) (call ulong nb))  (call ulong blk)))
      (decl uint wg (ref Wg wo)) (decl uint wu (ref Wu wo))
      (decl float dsg (call float (ref sg so))) (decl float dsu (call float (ref su so)))
      (decl float4 g0 (call q2t_u8_to_f4 wg))          (decl float4 g1 (call q2t_u8_to_f4 (shr wg 8)))
      (decl float4 g2 (call q2t_u8_to_f4 (shr wg 16))) (decl float4 g3 (call q2t_u8_to_f4 (shr wg 24)))
      (decl float4 u0 (call q2t_u8_to_f4 wu))          (decl float4 u1 (call q2t_u8_to_f4 (shr wu 8)))
      (decl float4 u2 (call q2t_u8_to_f4 (shr wu 16))) (decl float4 u3 (call q2t_u8_to_f4 (shr wu 24)))
      (unroll-for bm 4
        (decl uint gm (+ m_base bm))
        (when (< gm (field p B))
          (decl (device const float4*) am (+ A (* (call ulong gm) (call ulong k_f4)) (call ulong (* wi 4))))
          (decl float4 x0 (ref am 0)) (decl float4 x1 (ref am 1))
          (decl float4 x2 (ref am 2)) (decl float4 x3 (ref am 3))
          (decl float4 dg (* g0 x0))
          (set! dg (fma g1 x1 dg)) (set! dg (fma g2 x2 dg)) (set! dg (fma g3 x3 dg))
          (decl float4 du (* u0 x0))
          (set! du (fma u1 x1 du)) (set! du (fma u2 x2 du)) (set! du (fma u3 x3 du))
          (+= (ref ag bm) (* dsg (+ (+ (field dg x) (field dg y)) (+ (field dg z) (field dg w)))))
          (+= (ref au bm) (* dsu (+ (+ (field du x) (field du y)) (+ (field du z) (field du w))))))))))

(def (stage-msl-q2t-fused-swiglu-0ulp-b4 (dim : :fixnum := 5120)) => staged-msl-kernel
  (let ((loop-stmts (%q2tc-swiglu-0ulp-b4-loop-stmts)))
    (%q2tc-finalize "q2t_fused_swiglu_0ulp_b4" "kont_ast_q2t_fused_swiglu_0ulp_b4" dim
      (list +q2t-params-cst+ +q2t-u8-to-h4-cst+ +q2t-u8-to-f4-cst+)
      '(((device const float4*) A (buffer 0))
        ((device const uint*) Wg (buffer 1))
        ((device const uint*) Wu (buffer 2))
        ((device float*) C (buffer 3))
        ((constant Q2tParams&) p (buffer 4))
        (uint3 tgid threadgroup_position_in_grid)
        (uint sgid simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (gpu-dsl-stmts #f
        (const-decl uint row (+ (* (field tgid x) 2) sgid))
        (const-decl uint m_base (* (field tgid y) 4))
        (when (>= row (field p N)) (return))
        (const-decl uint nb (field p nb))
        (const-decl uint n_w (* nb 8))
        (const-decl uint k_f4 (shr (field p K) 2))
        (decl (device const half*) sg (+ (cast (device const half*) Wg) (field p sc_off_h)))
        (decl (device const half*) su (+ (cast (device const half*) Wu) (field p sc_off_h)))
        (array-decl float ag 4) (array-decl float au 4)
        (unroll-for bm 4 (set! (ref ag bm) 0.0) (set! (ref au bm) 0.0))
        ,@loop-stmts
        (unroll-for bm 4
          (decl uint gm (+ m_base bm))
          (decl float vg (call simd_sum (ref ag bm)))
          (decl float vu (call simd_sum (ref au bm)))
          (when (and (== lane 0) (< gm (field p B)))
            (set! (ref C (+ (* (call ulong gm) (call ulong (field p N))) (call ulong row)))
                  (* (/ vg (+ 1.0 (expf (neg vg)))) vu))))))))

;;; 5A. B=1 Q2T Fused Multi-Proj (2..4 outputs in one dispatch, 2SG = 64t, NR=4 -> 8 rows/TG)
(def (%q2tc-multi-b1-select-stmts)
  (gpu-dsl-stmts #f
    (decl uint g_base (+ (* (field tgid x) 8) (* sgid 4)))
    (decl uint off g_base)
    (decl uint out_idx 0)
    (decl uint out_n (field p n0))
    (decl (device const uint*) W W0)
    (decl (device float*) C C0)
    (decl ulong sc_h (field p sc0_h))
    (when (>= off (field p n0))
      (set! off (- off (field p n0)))
      (set! out_idx 1) (set! out_n (field p n1))
      (set! W W1) (set! C C1) (set! sc_h (field p sc1_h))
      (when (and (>= off (field p n1)) (> (field p n_outs) 2))
        (set! off (- off (field p n1)))
        (set! out_idx 2) (set! out_n (field p n2))
        (set! W W2) (set! C C2) (set! sc_h (field p sc2_h))
        (when (and (>= off (field p n2)) (> (field p n_outs) 3))
          (set! off (- off (field p n2)))
          (set! out_idx 3) (set! out_n (field p n3))
          (set! W W3) (set! C C3) (set! sc_h (field p sc3_h)))))
    (when (or (>= out_idx (field p n_outs)) (>= off out_n)) (return))))

(def (stage-msl-q2t-fused-multi-b1 (dim : :fixnum := 5120)) => staged-msl-kernel
  (let ((sel-stmts (%q2tc-multi-b1-select-stmts)))
    (%q2tc-finalize "q2t_fused_multi_b1" "kont_ast_q2t_fused_multi_b1" dim
      (cons +q2t-multi-params-cst+ +q2t-core-helpers-cst+)
      '(((device const float4*) A (buffer 0))
        ((device const uint*) W0 (buffer 1))
        ((device const uint*) W1 (buffer 2))
        ((device const uint*) W2 (buffer 3))
        ((device const uint*) W3 (buffer 4))
        ((device float*) C0 (buffer 5))
        ((device float*) C1 (buffer 6))
        ((device float*) C2 (buffer 7))
        ((device float*) C3 (buffer 8))
        ((constant Q2tMultiParams&) p (buffer 9))
        (uint3 tgid threadgroup_position_in_grid)
        (uint sgid simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (gpu-dsl-stmts #f
        ,@sel-stmts
        (const-decl uint nb (field p nb))
        (const-decl uint n_w (* nb 8))
        (decl (device const half*) scales (+ (cast (device const half*) W) sc_h))
        (array-decl float acc 4)
        (unroll-for r 4 (set! (ref acc r) 0.0))
        (for (decl uint wi lane) (< wi n_w) (+= wi 32)
          (decl uint blk (shr wi 3))
          (decl float4 x0 (ref A (+ (* wi 4) 0))) (decl float4 x1 (ref A (+ (* wi 4) 1)))
          (decl float4 x2 (ref A (+ (* wi 4) 2))) (decl float4 x3 (ref A (+ (* wi 4) 3)))
          (unroll-for r 4
            (decl uint row (+ off r))
            (when (< row out_n)
              (decl uint w (ref W (+ (* (call ulong row) (call ulong n_w)) (call ulong wi))))
              (+= (ref acc r) (* (call float (ref scales (+ (* (call ulong row) (call ulong nb)) (call ulong blk))))
                                 (call q2t_dot16_f32 w x0 x1 x2 x3))))))
        (unroll-for r 4
          (decl float v (call simd_sum (ref acc r)))
          (when (and (== lane 0) (< (+ off r) out_n))
            (set! (ref C (+ off r)) v)))))))
