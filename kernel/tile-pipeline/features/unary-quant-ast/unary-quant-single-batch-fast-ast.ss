;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Wave B4 FastCommodity B=1 / BM=4 TG-LUT
;;; Q2T + Raw PTQ1_0 Metal Kernel Family (`kernel/tile-pipeline/features/unary-quant-ast/unary-quant-single-batch-fast-ast.ss`,
;;; ADR-0071 Pillar III Wave 4):
;;;   Replaces `csrc/backends/metal/shaders_ptq1_b1_fast.h` (560L) with single-source
;;;   validated `gpu-dsl-unit` CSTs covering all 9 FastCommodity TG-LUT kernels:
;;;     1. `kont_msl_q2t_gemv_b1_tglut_4sg_nr2`
;;;     2. `kont_msl_q2t_gemv_b1_tglut_2sg_nr4`
;;;     3. `kont_msl_q2t_fused_swiglu_b1_tglut_4sg_nr4`
;;;     4. `kont_msl_q2t_fused_multi_b1_tglut_4sg_nr2`
;;;     5. `kont_msl_ptq1_gemv_b1_tglut_4sg_nr2`
;;;     6. `kont_msl_ptq1_fused_swiglu_b1_tglut_4sg_nr2`
;;;     7. `kont_msl_ptq1_fused_multi_b1_tglut_4sg_nr2`
;;;     8. `kont_msl_q2t_gemm_bm4_tglut_4sg_nr2`
;;;     9. `kont_msl_q2t_fused_swiglu_bm4_tglut_4sg_nr1`
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export stage-msl-q2t-b1-gemv
        stage-msl-q2t-b1-swiglu
        stage-msl-q2t-b1-multi
        stage-msl-ptq1-b1-gemv
        stage-msl-ptq1-b1-swiglu
        stage-msl-ptq1-b1-multi
        stage-msl-q2t-bm4-gemm
        stage-msl-q2t-bm4-swiglu)

(def (%pb1-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%pb1-finalize op fn-name dim helpers params body)
  (%pb1-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        ,@helpers
        (kernel ,fn-name ,params ,@body))
      #f)))

(def +q2t-b1-params-cst+
  (car (gpu-dsl-stmts #f
         (struct Q2tB1Params (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h)))))

(def +q2t-b1-multi-params-cst+
  (car (gpu-dsl-stmts #f
         (struct Q2tB1MultiParams
           (uint B) (uint K) (uint nb) (uint n_outs)
           (uint n0) (uint n1) (uint n2) (uint n3)
           (ulong sc0_h) (ulong sc1_h) (ulong sc2_h) (ulong sc3_h)))))

(def +q2t-b1-helpers-cst+
  (list
    (gpu-dsl-inline #f half4 b4_q2t_u8_to_h4 ((uint b))
      (decl ushort4 u (call ushort4 (bit-and b 3) (bit-and (shr b 2) 3)
                                    (bit-and (shr b 4) 3) (bit-and (shr b 6) 3)))
      (return (- (call-t as_type (half4) (bit-or u (call ushort4 25600))) (call half4 (half 1025.0)))))
    (gpu-dsl-inline #f float b4_tglut_dot16_h
      (((threadgroup const half4*) lut) (uint w)
       (half4 x0) (half4 x1) (half4 x2) (half4 x3))
      (decl uchar4 wb (call-t as_type (uchar4) w))
      (decl half4 d (* (ref lut (field wb x)) x0))
      (set! d (fma (ref lut (field wb y)) x1 d))
      (set! d (fma (ref lut (field wb z)) x2 d))
      (set! d (fma (ref lut (field wb w)) x3 d))
      (decl float4 df (call float4 d))
      (return (+ (+ (field df x) (field df y)) (+ (field df z) (field df w)))))))

(def +ptq1-b1-helpers-cst+
  (list
    (gpu-dsl-inline #f void b4_ptq1_init_lut
      ((uint tid) (uint stride) ((threadgroup half4*) lut4) ((threadgroup half*) lut1))
      (for (decl uint i tid) (< i 256) (+= i stride)
        (decl half t0 (call half (- (call int (shr (* (bit-and (* i 1) 255) 3) 8)) (int 1))))
        (decl half t1 (call half (- (call int (shr (* (bit-and (* i 3) 255) 3) 8)) (int 1))))
        (decl half t2 (call half (- (call int (shr (* (bit-and (* i 9) 255) 3) 8)) (int 1))))
        (decl half t3 (call half (- (call int (shr (* (bit-and (* i 27) 255) 3) 8)) (int 1))))
        (decl half t4 (call half (- (call int (shr (* (bit-and (* i 81) 255) 3) 8)) (int 1))))
        (set! (ref lut4 i) (call half4 t0 t1 t2 t3))
        (set! (ref lut1 i) t4)))
    (gpu-dsl-inline #f float b4_ptq1_dot_blk
      (((device const uchar*) bp) (uint it) (uint trit_k)
       ((threadgroup const half4*) lut4) ((threadgroup const half*) lut1)
       (half4 y0a) (half4 y1a) (half4 y2a) (half4 yrem))
      (decl ushort qs01 (deref-cast (device const ushort*) (+ bp (* 2 it))))
      (decl uint b0 (bit-and (call uint qs01) 255))
      (decl uint b1 (shr (call uint qs01) 8))
      (decl uint b2 (call uint (ref bp (+ 16 it))))
      (decl uint b3 (call uint (ref bp (+ 24 (bit-and it 1)))))
      (decl float d (call float (deref-cast (device const half*) (+ bp 26))))
      (decl half4 acc (* (ref lut4 b0) y0a))
      (set! acc (fma (ref lut4 b1) y1a acc))
      (set! acc (fma (ref lut4 b2) y2a acc))
      (set! acc (fma (call half4 (ref lut1 b0) (ref lut1 b1) (ref lut1 b2) (ref (ref lut4 b3) trit_k)) yrem acc))
      (return (* d (call float (+ (+ (field acc x) (field acc y)) (+ (field acc z) (field acc w)))))))))

;;; 1A/1B. Parametric Q2T B=1 FastCommodity TG-LUT GEMV (`<128,2>` & `<64,4>`)
(def (stage-msl-q2t-b1-gemv (tg-threads : :fixnum) (nr : :fixnum) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (let* ((op (string-append "q2t_b1_gemv_t" (number->string tg-threads) "_nr" (number->string nr)))
         (fn (string-append "kont_ast_" op)))
    (%pb1-finalize op fn k-dim
      (cons +q2t-b1-params-cst+ +q2t-b1-helpers-cst+)
      '(((device const half4*) Ah (buffer 0))
        ((device const uint*) W (buffer 1))
        ((device float*) C (buffer 2))
        ((constant Q2tB1Params&) p (buffer 3))
        (uint3 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint sgid simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (gpu-dsl-stmts #f
        (tg-array half4 lut 256)
        (for (decl uint i tid) (< i 256) (+= i (u ,tg-threads))
          (set! (ref lut i) (call b4_q2t_u8_to_h4 i)))
        (tg-barrier)
        (const-decl uint rb (+ (* (field tgid x) 8) (* sgid (u ,nr))))
        (const-decl uint nb (field p nb))
        (const-decl uint n_w (* nb 8))
        (decl (device const half*) sc (+ (cast (device const half*) W) (field p sc_off_h)))
        (array-decl float acc ,nr)
        (unroll-for r ,nr (set! (ref acc r) 0.0))
        (for (decl uint wi lane) (< wi n_w) (+= wi 32)
          (decl uint blk (shr wi 3))
          (decl half4 x0 (ref Ah (+ (* wi 4) 0)))
          (decl half4 x1 (ref Ah (+ (* wi 4) 1)))
          (decl half4 x2 (ref Ah (+ (* wi 4) 2)))
          (decl half4 x3 (ref Ah (+ (* wi 4) 3)))
          (unroll-for r ,nr
            (decl uint row (+ rb r))
            (when (< row (field p N))
              (decl uint w (ref W (+ (* (call ulong row) (call ulong n_w)) (call ulong wi))))
              (+= (ref acc r) (* (call float (ref sc (+ (* (call ulong row) (call ulong nb)) (call ulong blk))))
                                 (call b4_tglut_dot16_h lut w x0 x1 x2 x3))))))
        (unroll-for r ,nr
          (decl float v (call simd_sum (ref acc r)))
          (when (and (== lane 0) (< (+ rb r) (field p N)))
            (set! (ref C (+ rb r)) v)))))))

;;; 2. Q2T B=1 FastCommodity Fused Gate+Up+SwiGLU (4SG=128t, NR=4)
(def (stage-msl-q2t-b1-swiglu (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (%pb1-finalize "q2t_b1_swiglu_4sg_nr4" "kont_ast_q2t_b1_swiglu_4sg_nr4" k-dim
    (cons +q2t-b1-params-cst+ +q2t-b1-helpers-cst+)
    '(((device const half4*) Ah (buffer 0))
      ((device const uint*) Wg (buffer 1))
      ((device const uint*) Wu (buffer 2))
      ((device float*) C (buffer 3))
      ((constant Q2tB1Params&) p (buffer 4))
      (uint3 tgid threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup)
      (uint sgid simdgroup_index_in_threadgroup)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (tg-array half4 lut 256)
      (for (decl uint i tid) (< i 256) (+= i 128) (set! (ref lut i) (call b4_q2t_u8_to_h4 i)))
      (tg-barrier)
      (const-decl uint rb (+ (* (field tgid x) 16) (* sgid 4)))
      (const-decl uint nb (field p nb))
      (const-decl uint n_w (* nb 8))
      (decl (device const half*) sg (+ (cast (device const half*) Wg) (field p sc_off_h)))
      (decl (device const half*) su (+ (cast (device const half*) Wu) (field p sc_off_h)))
      (array-decl float ag 4)
      (array-decl float au 4)
      (unroll-for r 4 (set! (ref ag r) 0.0) (set! (ref au r) 0.0))
      (for (decl uint wi lane) (< wi n_w) (+= wi 32)
        (decl uint blk (shr wi 3))
        (decl half4 x0 (ref Ah (+ (* wi 4) 0))) (decl half4 x1 (ref Ah (+ (* wi 4) 1)))
        (decl half4 x2 (ref Ah (+ (* wi 4) 2))) (decl half4 x3 (ref Ah (+ (* wi 4) 3)))
        (unroll-for r 4
          (decl uint row (+ rb r))
          (when (< row (field p N))
            (decl ulong wo (+ (* (call ulong row) (call ulong n_w)) (call ulong wi)))
            (decl ulong so (+ (* (call ulong row) (call ulong nb)) (call ulong blk)))
            (+= (ref ag r) (* (call float (ref sg so)) (call b4_tglut_dot16_h lut (ref Wg wo) x0 x1 x2 x3)))
            (+= (ref au r) (* (call float (ref su so)) (call b4_tglut_dot16_h lut (ref Wu wo) x0 x1 x2 x3))))))
      (unroll-for r 4
        (decl float vg (call simd_sum (ref ag r)))
        (decl float vu (call simd_sum (ref au r)))
        (when (and (== lane 0) (< (+ rb r) (field p N)))
          (set! (ref C (+ rb r)) (* (/ vg (+ 1.0 (expf (neg vg)))) vu)))))))

;;; 3. Q2T B=1 FastCommodity Fused Multi-Proj (2..4 outputs, 4SG=128t, NR=2)
(def (stage-msl-q2t-b1-multi (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (%pb1-finalize "q2t_b1_multi_4sg_nr2" "kont_ast_q2t_b1_multi_4sg_nr2" k-dim
    (cons +q2t-b1-multi-params-cst+ +q2t-b1-helpers-cst+)
    '(((device const half4*) Ah (buffer 0))
      ((device const uint*) W0 (buffer 1)) ((device const uint*) W1 (buffer 2))
      ((device const uint*) W2 (buffer 3)) ((device const uint*) W3 (buffer 4))
      ((device float*) C0 (buffer 5)) ((device float*) C1 (buffer 6))
      ((device float*) C2 (buffer 7)) ((device float*) C3 (buffer 8))
      ((constant Q2tB1MultiParams&) p (buffer 9))
      (uint3 tgid threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup)
      (uint sgid simdgroup_index_in_threadgroup)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (tg-array half4 lut 256)
      (for (decl uint i tid) (< i 256) (+= i 128) (set! (ref lut i) (call b4_q2t_u8_to_h4 i)))
      (tg-barrier)
      (decl uint off (+ (* (field tgid x) 8) (* sgid 2)))
      (decl uint out_idx 0) (decl uint out_n (field p n0))
      (decl (device const uint*) W W0) (decl (device float*) C C0) (decl ulong sc_h (field p sc0_h))
      (when (>= off (field p n0))
        (set! off (- off (field p n0))) (set! out_idx 1) (set! out_n (field p n1))
        (set! W W1) (set! C C1) (set! sc_h (field p sc1_h))
        (when (and (>= off (field p n1)) (> (field p n_outs) 2))
          (set! off (- off (field p n1))) (set! out_idx 2) (set! out_n (field p n2))
          (set! W W2) (set! C C2) (set! sc_h (field p sc2_h))
          (when (and (>= off (field p n2)) (> (field p n_outs) 3))
            (set! off (- off (field p n2))) (set! out_idx 3) (set! out_n (field p n3))
            (set! W W3) (set! C C3) (set! sc_h (field p sc3_h)))))
      (when (or (>= out_idx (field p n_outs)) (>= off out_n)) (return))
      (const-decl uint nb (field p nb))
      (const-decl uint n_w (* nb 8))
      (decl (device const uint*) w0 (+ W (* (call ulong off) (call ulong n_w))))
      (decl (device const uint*) w1 (+ w0 (call ulong n_w)))
      (decl (device const half*) s0 (+ (cast (device const half*) W) sc_h (* (call ulong off) (call ulong nb))))
      (decl (device const half*) s1 (+ s0 (call ulong nb)))
      (decl float a0 0.0) (decl float a1 0.0)
      (for (decl uint wi lane) (< wi n_w) (+= wi 32)
        (decl uint blk (shr wi 3))
        (decl half4 x0 (ref Ah (+ (* wi 4) 0))) (decl half4 x1 (ref Ah (+ (* wi 4) 1)))
        (decl half4 x2 (ref Ah (+ (* wi 4) 2))) (decl half4 x3 (ref Ah (+ (* wi 4) 3)))
        (+= a0 (* (call float (ref s0 blk)) (call b4_tglut_dot16_h lut (ref w0 wi) x0 x1 x2 x3)))
        (when (< (+ off 1) out_n)
          (+= a1 (* (call float (ref s1 blk)) (call b4_tglut_dot16_h lut (ref w1 wi) x0 x1 x2 x3)))))
      (set! a0 (call simd_sum a0))
      (set! a1 (call simd_sum a1))
      (when (== lane 0)
        (set! (ref C off) a0)
        (when (< (+ off 1) out_n) (set! (ref C (+ off 1)) a1))))))

;;; Shared helper snippet for Raw PTQ1_0 B=1 half activation load
(def (%ptq1-b1-load-y-stmts)
  (gpu-dsl-stmts #f
    (decl (device const half*) yb (+ Ah (* (call ulong ib) (ul 128))))
    (decl uint m0 (* 2 it))
    (decl uint m1 (+ m0 1))
    (decl half4 y0a  (call half4 (ref yb m0) (ref yb (+ m0 16)) (ref yb (+ m0 32)) (ref yb (+ m0 48))))
    (decl half4 y1a  (call half4 (ref yb m1) (ref yb (+ m1 16)) (ref yb (+ m1 32)) (ref yb (+ m1 48))))
    (decl half4 y2a  (call half4 (ref yb (+ 80 it)) (ref yb (+ 88 it)) (ref yb (+ 96 it)) (ref yb (+ 104 it))))
    (decl half4 yrem (call half4 (ref yb (+ m0 64)) (ref yb (+ m1 64)) (ref yb (+ 112 it)) (ref yb (+ 120 it))))))

;;; 4A. Raw PTQ1_0 B=1 GEMV (4SG=128t, NR=2)
(def (stage-msl-ptq1-b1-gemv (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (let ((load-y (%ptq1-b1-load-y-stmts)))
    (%pb1-finalize "ptq1_b1_gemv_4sg_nr2" "kont_ast_ptq1_b1_gemv_4sg_nr2" k-dim
      (cons +q2t-b1-params-cst+ +ptq1-b1-helpers-cst+)
      '(((device const half*) Ah (buffer 0))
        ((device const uchar*) W (buffer 1))
        ((device float*) C (buffer 2))
        ((constant Q2tB1Params&) p (buffer 3))
        (uint3 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint sgid simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (gpu-dsl-stmts #f
        (tg-array half4 lut4 256)
        (tg-array half  lut1 256)
        (call-stmt b4_ptq1_init_lut tid (u 128) lut4 lut1)
        (tg-barrier)
        (const-decl uint rb (+ (* (field tgid x) 8) (* sgid 2)))
        (const-decl uint nb (field p nb))
        (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
        (const-decl uint ix (shr lane 3))
        (const-decl uint it (bit-and lane 7))
        (const-decl uint trit_k (shr it 1))
        (decl (device const uchar*) W0 (+ W (* (call ulong rb) row_bytes)))
        (decl (device const uchar*) W1 (+ W0 row_bytes))
        (decl float a0 0.0) (decl float a1 0.0)
        (for (decl uint ib ix) (< ib nb) (+= ib 4)
          ,@load-y
          (decl ulong boff (* (call ulong ib) (ul 28)))
          (when (< rb (field p N))      (+= a0 (call b4_ptq1_dot_blk (+ W0 boff) it trit_k lut4 lut1 y0a y1a y2a yrem)))
          (when (< (+ rb 1) (field p N)) (+= a1 (call b4_ptq1_dot_blk (+ W1 boff) it trit_k lut4 lut1 y0a y1a y2a yrem))))
        (set! a0 (call simd_sum a0))
        (set! a1 (call simd_sum a1))
        (when (== lane 0)
          (when (< rb (field p N))       (set! (ref C rb) a0))
          (when (< (+ rb 1) (field p N)) (set! (ref C (+ rb 1)) a1)))))))

;;; 4B. Raw PTQ1_0 B=1 Fused SwiGLU (4SG=128t, NR=2)
(def (stage-msl-ptq1-b1-swiglu (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (let ((load-y (%ptq1-b1-load-y-stmts)))
    (%pb1-finalize "ptq1_b1_swiglu_4sg_nr2" "kont_ast_ptq1_b1_swiglu_4sg_nr2" k-dim
      (cons +q2t-b1-params-cst+ +ptq1-b1-helpers-cst+)
      '(((device const half*) Ah (buffer 0))
        ((device const uchar*) Wg (buffer 1))
        ((device const uchar*) Wu (buffer 2))
        ((device float*) C (buffer 3))
        ((constant Q2tB1Params&) p (buffer 4))
        (uint3 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint sgid simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (gpu-dsl-stmts #f
        (tg-array half4 lut4 256)
        (tg-array half  lut1 256)
        (call-stmt b4_ptq1_init_lut tid (u 128) lut4 lut1)
        (tg-barrier)
        (const-decl uint rb (+ (* (field tgid x) 8) (* sgid 2)))
        (const-decl uint nb (field p nb))
        (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
        (const-decl uint ix (shr lane 3))
        (const-decl uint it (bit-and lane 7))
        (const-decl uint trit_k (shr it 1))
        (decl float ag0 0.0) (decl float ag1 0.0) (decl float au0 0.0) (decl float au1 0.0)
        (for (decl uint ib ix) (< ib nb) (+= ib 4)
          ,@load-y
          (decl ulong boff (* (call ulong ib) (ul 28)))
          (when (< rb (field p N))
            (decl ulong roff (+ (* (call ulong rb) row_bytes) boff))
            (+= ag0 (call b4_ptq1_dot_blk (+ Wg roff) it trit_k lut4 lut1 y0a y1a y2a yrem))
            (+= au0 (call b4_ptq1_dot_blk (+ Wu roff) it trit_k lut4 lut1 y0a y1a y2a yrem)))
          (when (< (+ rb 1) (field p N))
            (decl ulong roff (+ (* (call ulong (+ rb 1)) row_bytes) boff))
            (+= ag1 (call b4_ptq1_dot_blk (+ Wg roff) it trit_k lut4 lut1 y0a y1a y2a yrem))
            (+= au1 (call b4_ptq1_dot_blk (+ Wu roff) it trit_k lut4 lut1 y0a y1a y2a yrem))))
        (set! ag0 (call simd_sum ag0)) (set! au0 (call simd_sum au0))
        (set! ag1 (call simd_sum ag1)) (set! au1 (call simd_sum au1))
        (when (== lane 0)
          (when (< rb (field p N))       (set! (ref C rb)       (* (/ ag0 (+ 1.0 (expf (neg ag0)))) au0)))
          (when (< (+ rb 1) (field p N)) (set! (ref C (+ rb 1)) (* (/ ag1 (+ 1.0 (expf (neg ag1)))) au1))))))))

;;; 4C. Raw PTQ1_0 B=1 Fused Multi-Proj (4SG=128t, NR=2)
(def (stage-msl-ptq1-b1-multi (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (let ((load-y (%ptq1-b1-load-y-stmts)))
    (%pb1-finalize "ptq1_b1_multi_4sg_nr2" "kont_ast_ptq1_b1_multi_4sg_nr2" k-dim
      (cons +q2t-b1-multi-params-cst+ +ptq1-b1-helpers-cst+)
      '(((device const half*) Ah (buffer 0))
        ((device const uchar*) W0 (buffer 1)) ((device const uchar*) W1 (buffer 2))
        ((device const uchar*) W2 (buffer 3)) ((device const uchar*) W3 (buffer 4))
        ((device float*) C0 (buffer 5)) ((device float*) C1 (buffer 6))
        ((device float*) C2 (buffer 7)) ((device float*) C3 (buffer 8))
        ((constant Q2tB1MultiParams&) p (buffer 9))
        (uint3 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint sgid simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (gpu-dsl-stmts #f
        (tg-array half4 lut4 256)
        (tg-array half  lut1 256)
        (call-stmt b4_ptq1_init_lut tid (u 128) lut4 lut1)
        (tg-barrier)
        (decl uint off (+ (* (field tgid x) 8) (* sgid 2)))
        (decl uint out_idx 0) (decl uint out_n (field p n0))
        (decl (device const uchar*) W W0) (decl (device float*) C C0)
        (when (>= off (field p n0))
          (set! off (- off (field p n0))) (set! out_idx 1) (set! out_n (field p n1))
          (set! W W1) (set! C C1)
          (when (and (>= off (field p n1)) (> (field p n_outs) 2))
            (set! off (- off (field p n1))) (set! out_idx 2) (set! out_n (field p n2))
            (set! W W2) (set! C C2)
            (when (and (>= off (field p n2)) (> (field p n_outs) 3))
              (set! off (- off (field p n2))) (set! out_idx 3) (set! out_n (field p n3))
              (set! W W3) (set! C C3))))
        (when (or (>= out_idx (field p n_outs)) (>= off out_n)) (return))
        (const-decl uint nb (field p nb))
        (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
        (const-decl uint ix (shr lane 3))
        (const-decl uint it (bit-and lane 7))
        (const-decl uint trit_k (shr it 1))
        (decl (device const uchar*) wr0 (+ W (* (call ulong off) row_bytes)))
        (decl (device const uchar*) wr1 (+ wr0 row_bytes))
        (decl float a0 0.0) (decl float a1 0.0)
        (for (decl uint ib ix) (< ib nb) (+= ib 4)
          ,@load-y
          (decl ulong boff (* (call ulong ib) (ul 28)))
          (+= a0 (call b4_ptq1_dot_blk (+ wr0 boff) it trit_k lut4 lut1 y0a y1a y2a yrem))
          (when (< (+ off 1) out_n)
            (+= a1 (call b4_ptq1_dot_blk (+ wr1 boff) it trit_k lut4 lut1 y0a y1a y2a yrem))))
        (set! a0 (call simd_sum a0))
        (set! a1 (call simd_sum a1))
        (when (== lane 0)
          (set! (ref C off) a0)
          (when (< (+ off 1) out_n) (set! (ref C (+ off 1)) a1)))))))

;;; 5A. Q2T B=2..8 Coalesced BM=4 TG-LUT GEMM (4SG=128t, NR=2)
(def (stage-msl-q2t-bm4-gemm (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (%pb1-finalize "q2t_bm4_gemm_4sg_nr2" "kont_ast_q2t_bm4_gemm_4sg_nr2" k-dim
    (cons +q2t-b1-params-cst+ +q2t-b1-helpers-cst+)
    '(((device const half4*) Ah (buffer 0))
      ((device const uint*) W (buffer 1))
      ((device float*) C (buffer 2))
      ((constant Q2tB1Params&) p (buffer 3))
      (uint3 tgid threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup)
      (uint sgid simdgroup_index_in_threadgroup)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (tg-array half4 lut 256)
      (for (decl uint i tid) (< i 256) (+= i 128) (set! (ref lut i) (call b4_q2t_u8_to_h4 i)))
      (tg-barrier)
      (const-decl uint b0 (* (field tgid y) 4))
      (const-decl uint r0 (+ (* (field tgid x) 8) (* sgid 2)))
      (when (or (>= b0 (field p B)) (>= r0 (field p N))) (return))
      (const-decl uint nb  (field p nb))
      (const-decl uint n_w (* nb 8))
      (const-decl uint K4  (shr (field p K) 2))
      (const-decl bool has1 (< (+ r0 1) (field p N)))
      (const-decl uint bn  (call min (u 4) (- (field p B) b0)))
      (decl (device const uint*) w0 (+ W (* (call ulong r0) (call ulong n_w))))
      (decl (device const uint*) w1 (?: has1 (+ w0 (call ulong n_w)) w0))
      (decl (device const half*) s0 (+ (cast (device const half*) W) (field p sc_off_h) (* (call ulong r0) (call ulong nb))))
      (decl (device const half*) s1 (?: has1 (+ s0 (call ulong nb)) s0))
      (array-decl float a0 4) (array-decl float a1 4)
      (unroll-for b 4 (set! (ref a0 b) 0.0) (set! (ref a1 b) 0.0))
      (for (decl uint wi lane) (< wi n_w) (+= wi 32)
        (decl uint blk (shr wi 3))
        (decl uchar4 wb0 (call-t as_type (uchar4) (ref w0 wi)))
        (decl uchar4 wb1 (call-t as_type (uchar4) (ref w1 wi)))
        (decl float sc0 (call float (ref s0 blk))) (decl float sc1 (call float (ref s1 blk)))
        (decl half4 p0 (ref lut (field wb0 x))) (decl half4 p1 (ref lut (field wb0 y)))
        (decl half4 p2 (ref lut (field wb0 z))) (decl half4 p3 (ref lut (field wb0 w)))
        (decl half4 q0 (ref lut (field wb1 x))) (decl half4 q1 (ref lut (field wb1 y)))
        (decl half4 q2 (ref lut (field wb1 z))) (decl half4 q3 (ref lut (field wb1 w)))
        (decl ulong koff (* (call ulong wi) (ul 4)))
        (unroll-for b 4
          (when (< b bn)
            (decl (device const half4*) ap (+ Ah (* (call ulong (+ b0 b)) (call ulong K4)) koff))
            (decl half4 x0 (ref ap 0)) (decl half4 x1 (ref ap 1))
            (decl half4 x2 (ref ap 2)) (decl half4 x3 (ref ap 3))
            (decl half4 d0 (* p0 x0))
            (set! d0 (fma p1 x1 d0)) (set! d0 (fma p2 x2 d0)) (set! d0 (fma p3 x3 d0))
            (decl float4 fd0 (call float4 d0))
            (+= (ref a0 b) (* sc0 (+ (+ (field fd0 x) (field fd0 y)) (+ (field fd0 z) (field fd0 w)))))
            (when has1
              (decl half4 d1 (* q0 x0))
              (set! d1 (fma q1 x1 d1)) (set! d1 (fma q2 x2 d1)) (set! d1 (fma q3 x3 d1))
              (decl float4 fd1 (call float4 d1))
              (+= (ref a1 b) (* sc1 (+ (+ (field fd1 x) (field fd1 y)) (+ (field fd1 z) (field fd1 w)))))))))
      (unroll-for b 4
        (decl float t0 (call simd_sum (ref a0 b)))
        (decl float t1 (call simd_sum (ref a1 b)))
        (when (and (== lane 0) (< b bn))
          (set! (ref C (+ (* (call ulong (+ b0 b)) (call ulong (field p N))) (call ulong r0))) t0)
          (when has1
            (set! (ref C (+ (* (call ulong (+ b0 b)) (call ulong (field p N))) (call ulong (+ r0 1)))) t1)))))))

;;; 5B. Q2T B=2..8 Coalesced BM=4 Fused SwiGLU TG-LUT (4SG=128t, NR=1)
(def (stage-msl-q2t-bm4-swiglu (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (%pb1-finalize "q2t_bm4_swiglu_4sg_nr1" "kont_ast_q2t_bm4_swiglu_4sg_nr1" k-dim
    (cons +q2t-b1-params-cst+ +q2t-b1-helpers-cst+)
    '(((device const half4*) Ah (buffer 0))
      ((device const uint*) Wg (buffer 1))
      ((device const uint*) Wu (buffer 2))
      ((device float*) C (buffer 3))
      ((constant Q2tB1Params&) p (buffer 4))
      (uint3 tgid threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup)
      (uint sgid simdgroup_index_in_threadgroup)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (tg-array half4 lut 256)
      (for (decl uint i tid) (< i 256) (+= i 128) (set! (ref lut i) (call b4_q2t_u8_to_h4 i)))
      (tg-barrier)
      (const-decl uint b0 (* (field tgid y) 4))
      (const-decl uint r0 (+ (* (field tgid x) 4) sgid))
      (when (or (>= b0 (field p B)) (>= r0 (field p N))) (return))
      (const-decl uint nb  (field p nb))
      (const-decl uint n_w (* nb 8))
      (const-decl uint K4  (shr (field p K) 2))
      (const-decl uint bn  (call min (u 4) (- (field p B) b0)))
      (decl (device const uint*) wg (+ Wg (* (call ulong r0) (call ulong n_w))))
      (decl (device const uint*) wu (+ Wu (* (call ulong r0) (call ulong n_w))))
      (decl (device const half*) sg (+ (cast (device const half*) Wg) (field p sc_off_h) (* (call ulong r0) (call ulong nb))))
      (decl (device const half*) su (+ (cast (device const half*) Wu) (field p sc_off_h) (* (call ulong r0) (call ulong nb))))
      (array-decl float ag 4) (array-decl float au 4)
      (unroll-for b 4 (set! (ref ag b) 0.0) (set! (ref au b) 0.0))
      (for (decl uint wi lane) (< wi n_w) (+= wi 32)
        (decl uint blk (shr wi 3))
        (decl uchar4 wbg (call-t as_type (uchar4) (ref wg wi)))
        (decl uchar4 wbu (call-t as_type (uchar4) (ref wu wi)))
        (decl float scg (call float (ref sg blk))) (decl float scu (call float (ref su blk)))
        (decl half4 g0 (ref lut (field wbg x))) (decl half4 g1 (ref lut (field wbg y)))
        (decl half4 g2 (ref lut (field wbg z))) (decl half4 g3 (ref lut (field wbg w)))
        (decl half4 u0 (ref lut (field wbu x))) (decl half4 u1 (ref lut (field wbu y)))
        (decl half4 u2 (ref lut (field wbu z))) (decl half4 u3 (ref lut (field wbu w)))
        (decl ulong koff (* (call ulong wi) (ul 4)))
        (unroll-for b 4
          (when (< b bn)
            (decl (device const half4*) ap (+ Ah (* (call ulong (+ b0 b)) (call ulong K4)) koff))
            (decl half4 x0 (ref ap 0)) (decl half4 x1 (ref ap 1))
            (decl half4 x2 (ref ap 2)) (decl half4 x3 (ref ap 3))
            (decl half4 dg (* g0 x0))
            (set! dg (fma g1 x1 dg)) (set! dg (fma g2 x2 dg)) (set! dg (fma g3 x3 dg))
            (decl half4 du (* u0 x0))
            (set! du (fma u1 x1 du)) (set! du (fma u2 x2 du)) (set! du (fma u3 x3 du))
            (decl float4 fdg (call float4 dg)) (decl float4 fdu (call float4 du))
            (+= (ref ag b) (* scg (+ (+ (field fdg x) (field fdg y)) (+ (field fdg z) (field fdg w)))))
            (+= (ref au b) (* scu (+ (+ (field fdu x) (field fdu y)) (+ (field fdu z) (field fdu w))))))))
      (unroll-for b 4
        (decl float tg (call simd_sum (ref ag b)))
        (decl float tu (call simd_sum (ref au b)))
        (when (and (== lane 0) (< b bn))
          (decl float silu (/ tg (+ 1.0 (expf (neg tg)))))
          (set! (ref C (+ (* (call ulong (+ b0 b)) (call ulong (field p N))) (call ulong r0))) (* silu tu)))))))
