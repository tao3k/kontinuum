;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Strict Audit0ULP (`fastMathEnabled = NO`,
;;; IEEE-754 FP32) Raw PTQ1_0 (1.75 bpw, ZERO `.q2t`) Metal Kernel Family
;;; (`kernel/tile-pipeline/features/unary-quant-ast/unary-quant-strict-ast.ss`, ADR-0071 Pillar III Wave 2):
;;;   Replaces ALL 3 C++ `#define` macros + 5 hand-written template cores in
;;;   `csrc/backends/metal/shaders_ptq1_x3_strict.h` (741L) with parametric
;;;   compile-time hygienic `gpu-dsl` AST emitters covering all 10 live strict
;;;   0-ULP kernels (`shadow_handwritten_count == 0`):
;;;     - GEMM/GEMV: `gemv_b1` (BM=1 NR=4), `gemm_bm4` (BM=4 NR=4),
;;;                  `gemm_bm8` (BM=8 NR=2), `gemm_tga_8sg_bm8_nr2` (8SG=256t TG-A)
;;;     - SwiGLU (+ optional UpBias): `swiglu_b1` (BM=1 NR=1),
;;;                  `swiglu_bm4` (BM=4 NR=2), `swiglu_bm8` (BM=8 NR=1)
;;;     - Fused Multi-Proj (2..4 projs): `multi_b1` (BM=1 NR=2),
;;;                  `multi_bm4` (BM=4 NR=4), `multi_bm8` (BM=8 NR=2)
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export stage-msl-ptq1-strict-gemm
        stage-msl-ptq1-strict-swiglu
        stage-msl-ptq1-strict-multi
        stage-msl-ptq1-strict-gemm-tga8)

(def (%ps-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%ps-finalize op fn-name k-dim helpers params body)
  (%ps-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name k-dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        ,@helpers
        (kernel ,fn-name ,params ,@body))
      #f)))

(def +ptq1-strict-params-cst+
  (car (gpu-dsl-stmts #f
         (struct Ptq1StrictParams (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h)))))

(def +ptq1-strict-multi-params-cst+
  (c-struct 'Ptq1StrictMultiParams
    (list (c-struct-field (c-type-spec '() 'uint) 'B)
          (c-struct-field (c-type-spec '() 'uint) 'K)
          (c-struct-field (c-type-spec '() 'uint) 'nb)
          (c-struct-field (c-type-spec '() 'uint) 'n_projs)
          (c-struct-field (c-type-spec '() 'uint) 'N 4)
          (c-struct-field (c-type-spec '() 'uint) 'tile_end 4))))

(def +ptq1-strict-helpers-cst+
  (list
    (gpu-dsl-inline #f void x3_strict_init_lut
      ((uint tid) (uint stride) ((threadgroup half4*) lut4) ((threadgroup half*) lut1))
      (for (decl uint i tid) (< i 256) (+= i stride)
        (decl half t0 (call half (- (call int (shr (* (bit-and (* i 1) 255) 3) 8)) (int 1))))
        (decl half t1 (call half (- (call int (shr (* (bit-and (* i 3) 255) 3) 8)) (int 1))))
        (decl half t2 (call half (- (call int (shr (* (bit-and (* i 9) 255) 3) 8)) (int 1))))
        (decl half t3 (call half (- (call int (shr (* (bit-and (* i 27) 255) 3) 8)) (int 1))))
        (decl half t4 (call half (- (call int (shr (* (bit-and (* i 81) 255) 3) 8)) (int 1))))
        (set! (ref lut4 i) (call half4 t0 t1 t2 t3))
        (set! (ref lut1 i) t4)))
    (gpu-dsl-inline #f float x3_strict_simd_sum_0ulp ((float v))
      (set! v (+ v (call simd_shuffle_xor v 16)))
      (set! v (+ v (call simd_shuffle_xor v 8)))
      (set! v (+ v (call simd_shuffle_xor v 4)))
      (set! v (+ v (call simd_shuffle_xor v 2)))
      (set! v (+ v (call simd_shuffle_xor v 1)))
      (return v))
    (gpu-dsl-inline #f void x3_strict_load_yb
      (((device const float*) yb) (uint it)
       ((thread float4&) y0a) ((thread float4&) y1a)
       ((thread float4&) y2a) ((thread float4&) yrem))
      (decl (device const float2*) yb2 (cast (device const float2*) yb))
      (decl float2 v0 (ref yb2 it))
      (decl float2 v1 (ref yb2 (+ it 8)))
      (decl float2 v2 (ref yb2 (+ it 16)))
      (decl float2 v3 (ref yb2 (+ it 24)))
      (decl float2 v4 (ref yb2 (+ it 32)))
      (set! y0a  (call float4 (field v0 x) (field v1 x) (field v2 x) (field v3 x)))
      (set! y1a  (call float4 (field v0 y) (field v1 y) (field v2 y) (field v3 y)))
      (set! y2a  (call float4 (ref yb (+ 80 it)) (ref yb (+ 88 it)) (ref yb (+ 96 it)) (ref yb (+ 104 it))))
      (set! yrem (call float4 (field v4 x) (field v4 y) (ref yb (+ 112 it)) (ref yb (+ 120 it)))))
    (gpu-dsl-inline #f void x3_strict_decode_blk
      (((device const uchar*) bp) (uint it) (uint trit_k)
       ((threadgroup const half4*) lut4) ((threadgroup const half*) lut1)
       ((thread half4&) p0) ((thread half4&) p1)
       ((thread half4&) p2) ((thread half4&) p3) ((thread float&) d))
      (decl ushort q0 (deref-cast (device const ushort*) (+ bp (* 2 it))))
      (decl uint b0 (bit-and (call uint q0) 255))
      (decl uint b1 (shr (call uint q0) 8))
      (decl uint b2 (call uint (ref bp (+ 16 it))))
      (decl uint b3 (call uint (ref bp (+ 24 (bit-and it 1)))))
      (set! d  (call float (deref-cast (device const half*) (+ bp 26))))
      (set! p0 (ref lut4 b0))
      (set! p1 (ref lut4 b1))
      (set! p2 (ref lut4 b2))
      (set! p3 (call half4 (ref lut1 b0) (ref lut1 b1) (ref lut1 b2) (ref (ref lut4 b3) trit_k))))
    (gpu-dsl-inline #f float x3_strict_dot16
      ((half4 p0) (half4 p1) (half4 p2) (half4 p3) (float d)
       (float4 y0a) (float4 y1a) (float4 y2a) (float4 yrem))
      (decl float4 w0 (call float4 p0))
      (decl float4 w1 (call float4 p1))
      (decl float4 w2 (call float4 p2))
      (decl float4 w3 (call float4 p3))
      (decl float s0 (* (field w0 x) (field y0a x)))
      (decl float s1 (* (field w0 y) (field y0a y)))
      (decl float s2 (* (field w0 z) (field y0a z)))
      (decl float s3 (* (field w0 w) (field y0a w)))
      (set! s0 (fma (field w1 x) (field y1a x) s0))
      (set! s1 (fma (field w1 y) (field y1a y) s1))
      (set! s2 (fma (field w1 z) (field y1a z) s2))
      (set! s3 (fma (field w1 w) (field y1a w) s3))
      (set! s0 (fma (field w2 x) (field y2a x) s0))
      (set! s1 (fma (field w2 y) (field y2a y) s1))
      (set! s2 (fma (field w2 z) (field y2a z) s2))
      (set! s3 (fma (field w2 w) (field y2a w) s3))
      (set! s0 (fma (field w3 x) (field yrem x) s0))
      (set! s1 (fma (field w3 y) (field yrem y) s1))
      (set! s2 (fma (field w3 z) (field yrem z) s2))
      (set! s3 (fma (field w3 w) (field yrem w) s3))
      (return (* d (+ (+ s0 s1) (+ s2 s3)))))))

;;; Parametric Strict 0-ULP GEMM / Multi-Proj body (`bm=1/4/8`, `nr=2/4`, `multi?=#f/#t`)
(def (%emit-strict-gemm-body (bm : :fixnum) (nr : :fixnum) (multi? : :boolean))
  (let* ((rn (fx* 4 nr))
         (sel-stmts
           (if multi?
             (gpu-dsl-stmts #f
               (decl uint pi 0)
               (decl uint t0 0)
               (if (< (field tgid x) (ref (field p tile_end) 0))
                 ((set! pi 0) (set! t0 0))
                 ((if (< (field tgid x) (ref (field p tile_end) 1))
                    ((set! pi 1) (set! t0 (ref (field p tile_end) 0)))
                    ((if (< (field tgid x) (ref (field p tile_end) 2))
                       ((set! pi 2) (set! t0 (ref (field p tile_end) 1)))
                       ((set! pi 3) (set! t0 (ref (field p tile_end) 2))))))))
               (when (>= pi (field p n_projs)) (return))
               (decl (device const uchar*) W
                     (?: (== pi 0) W0 (?: (== pi 1) W1 (?: (== pi 2) W2 W3))))
               (decl (device float*) C
                     (?: (== pi 0) C0 (?: (== pi 1) C1 (?: (== pi 2) C2 C3))))
               (const-decl uint Ndim (ref (field p N) pi))
               (const-decl uint r0 (+ (* (- (field tgid x) t0) (u ,rn)) (* sgid (u ,nr)))))
             (gpu-dsl-stmts #f
               (const-decl uint Ndim (field p N))
               (const-decl uint r0 (+ (* (field tgid x) (u ,rn)) (* sgid (u ,nr))))))))
    (gpu-dsl-stmts #f
      (tg-array half4 lut4 256)
      (tg-array half  lut1 256)
      (call-stmt x3_strict_init_lut tid (u 128) lut4 lut1)
      (tg-barrier)
      ,@sel-stmts
      (const-decl uint b0 (* (field tgid y) (u ,bm)))
      (when (or (>= b0 (field p B)) (>= r0 Ndim)) (return))
      (const-decl uint nb (field p nb))
      (const-decl uint bn (call min (u ,bm) (- (field p B) b0)))
      (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
      (const-decl uint ix (shr lane 3))
      (const-decl uint it (bit-and lane 7))
      (const-decl uint trit_k (shr it 1))
      (array-decl float acc ,(fx* nr bm))
      (unroll-for r ,nr (unroll-for b ,bm (set! (ref acc (+ (* r (u ,bm)) b)) 0.0)))
      (for (decl uint ib ix) (< ib nb) (+= ib 4)
        (decl ulong boff (* (call ulong ib) (ul 28)))
        (decl ulong aoff (* (call ulong ib) (ul 128)))
        (array-decl half4 pw0 ,nr) (array-decl half4 pw1 ,nr)
        (array-decl half4 pw2 ,nr) (array-decl half4 pw3 ,nr)
        (array-decl float dw ,nr)
        (unroll-for r ,nr
          (decl uint rr (call min (+ r0 r) (- Ndim 1)))
          (call-stmt x3_strict_decode_blk
                     (+ W (* (call ulong rr) row_bytes) boff) it trit_k lut4 lut1
                     (ref pw0 r) (ref pw1 r) (ref pw2 r) (ref pw3 r) (ref dw r)))
        (unroll-for b ,bm
          (when (< b bn)
            (decl float4 y0a) (decl float4 y1a) (decl float4 y2a) (decl float4 yrem)
            (call-stmt x3_strict_load_yb
                       (+ A (* (call ulong (+ b0 b)) (call ulong (field p K))) aoff)
                       it y0a y1a y2a yrem)
            (unroll-for r ,nr
              (when (< (+ r0 r) Ndim)
                (set! (ref acc (+ (* r (u ,bm)) b))
                      (+ (ref acc (+ (* r (u ,bm)) b))
                         (call x3_strict_dot16
                               (ref pw0 r) (ref pw1 r) (ref pw2 r) (ref pw3 r) (ref dw r)
                               y0a y1a y2a yrem))))))))
      (unroll-for b ,bm
        (unroll-for r ,nr
          (decl float tot (call x3_strict_simd_sum_0ulp (ref acc (+ (* r (u ,bm)) b))))
          (when (and (== lane 0) (< b bn) (< (+ r0 r) Ndim))
            (set! (ref C (+ (* (call ulong (+ b0 b)) (call ulong Ndim)) (call ulong (+ r0 r)))) tot)))))))

(def (stage-msl-ptq1-strict-gemm (bm : :fixnum) (nr : :fixnum) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (let* ((op (string-append "ptq1_strict_gemm_bm" (number->string bm) "_nr" (number->string nr)))
         (fn (string-append "kont_ast_" op)))
    (%ps-finalize op fn k-dim
      (cons +ptq1-strict-params-cst+ +ptq1-strict-helpers-cst+)
      '(((device const float*) A (buffer 0)) ((device const uchar*) W (buffer 1))
        ((device float*) C (buffer 2)) ((constant Ptq1StrictParams&) p (buffer 3))
        (uint3 tgid threadgroup_position_in_grid) (uint tid thread_index_in_threadgroup)
        (uint sgid simdgroup_index_in_threadgroup) (uint lane thread_index_in_simdgroup))
      (%emit-strict-gemm-body bm nr #f))))

(def (stage-msl-ptq1-strict-multi (bm : :fixnum) (nr : :fixnum) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (let* ((op (string-append "ptq1_strict_multi_bm" (number->string bm) "_nr" (number->string nr)))
         (fn (string-append "kont_ast_" op)))
    (%ps-finalize op fn k-dim
      (cons +ptq1-strict-multi-params-cst+ +ptq1-strict-helpers-cst+)
      '(((device const float*) A (buffer 0))
        ((device const uchar*) W0 (buffer 1)) ((device const uchar*) W1 (buffer 2))
        ((device const uchar*) W2 (buffer 3)) ((device const uchar*) W3 (buffer 4))
        ((device float*) C0 (buffer 5)) ((device float*) C1 (buffer 6))
        ((device float*) C2 (buffer 7)) ((device float*) C3 (buffer 8))
        ((constant Ptq1StrictMultiParams&) p (buffer 9))
        (uint3 tgid threadgroup_position_in_grid) (uint tid thread_index_in_threadgroup)
        (uint sgid simdgroup_index_in_threadgroup) (uint lane thread_index_in_simdgroup))
      (%emit-strict-gemm-body bm nr #t))))

;;; Parametric Strict 0-ULP Fused Gate+Up+SwiGLU (+ optional UpBias) (`bm=1/4/8`, `nr=1/2`)
(def (stage-msl-ptq1-strict-swiglu (bm : :fixnum) (nr : :fixnum) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (let* ((op (string-append "ptq1_strict_swiglu_bm" (number->string bm) "_nr" (number->string nr)))
         (fn (string-append "kont_ast_" op))
         (rn (fx* 4 nr)))
    (%ps-finalize op fn k-dim
      (cons +ptq1-strict-params-cst+ +ptq1-strict-helpers-cst+)
      '(((device const float*) A (buffer 0))
        ((device const uchar*) Wg (buffer 1)) ((device const uchar*) Wu (buffer 2))
        ((device float*) C (buffer 3)) ((constant Ptq1StrictParams&) p (buffer 4))
        ((device const float*) UpBias (buffer 5))
        (uint3 tgid threadgroup_position_in_grid) (uint tid thread_index_in_threadgroup)
        (uint sgid simdgroup_index_in_threadgroup) (uint lane thread_index_in_simdgroup))
      (gpu-dsl-stmts #f
        (tg-array half4 lut4 256)
        (tg-array half  lut1 256)
        (call-stmt x3_strict_init_lut tid (u 128) lut4 lut1)
        (tg-barrier)
        (const-decl uint b0 (* (field tgid y) (u ,bm)))
        (const-decl uint r0 (+ (* (field tgid x) (u ,rn)) (* sgid (u ,nr))))
        (when (or (>= b0 (field p B)) (>= r0 (field p N))) (return))
        (const-decl uint nb (field p nb))
        (const-decl uint bn (call min (u ,bm) (- (field p B) b0)))
        (const-decl bool has_ub (!= (field p sc_off_h) (ul 0)))
        (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
        (const-decl uint ix (shr lane 3))
        (const-decl uint it (bit-and lane 7))
        (const-decl uint trit_k (shr it 1))
        (array-decl float ag ,(fx* nr bm))
        (array-decl float au ,(fx* nr bm))
        (unroll-for r ,nr
          (unroll-for b ,bm
            (set! (ref ag (+ (* r (u ,bm)) b)) 0.0)
            (set! (ref au (+ (* r (u ,bm)) b)) 0.0)))
        (for (decl uint ib ix) (< ib nb) (+= ib 4)
          (decl ulong boff (* (call ulong ib) (ul 28)))
          (decl ulong aoff (* (call ulong ib) (ul 128)))
          (array-decl half4 g0 ,nr) (array-decl half4 g1 ,nr) (array-decl half4 g2 ,nr) (array-decl half4 g3 ,nr) (array-decl float dg ,nr)
          (array-decl half4 u0 ,nr) (array-decl half4 u1 ,nr) (array-decl half4 u2 ,nr) (array-decl half4 u3 ,nr) (array-decl float du ,nr)
          (unroll-for r ,nr
            (decl uint rr (call min (+ r0 r) (- (field p N) 1)))
            (call-stmt x3_strict_decode_blk (+ Wg (* (call ulong rr) row_bytes) boff) it trit_k lut4 lut1
                       (ref g0 r) (ref g1 r) (ref g2 r) (ref g3 r) (ref dg r))
            (call-stmt x3_strict_decode_blk (+ Wu (* (call ulong rr) row_bytes) boff) it trit_k lut4 lut1
                       (ref u0 r) (ref u1 r) (ref u2 r) (ref u3 r) (ref du r)))
          (unroll-for b ,bm
            (when (< b bn)
              (decl float4 y0a) (decl float4 y1a) (decl float4 y2a) (decl float4 yrem)
              (call-stmt x3_strict_load_yb (+ A (* (call ulong (+ b0 b)) (call ulong (field p K))) aoff)
                         it y0a y1a y2a yrem)
              (unroll-for r ,nr
                (when (< (+ r0 r) (field p N))
                  (set! (ref ag (+ (* r (u ,bm)) b))
                        (+ (ref ag (+ (* r (u ,bm)) b))
                           (call x3_strict_dot16 (ref g0 r) (ref g1 r) (ref g2 r) (ref g3 r) (ref dg r) y0a y1a y2a yrem)))
                  (set! (ref au (+ (* r (u ,bm)) b))
                        (+ (ref au (+ (* r (u ,bm)) b))
                           (call x3_strict_dot16 (ref u0 r) (ref u1 r) (ref u2 r) (ref u3 r) (ref du r) y0a y1a y2a yrem))))))))
        (unroll-for b ,bm
          (unroll-for r ,nr
            (decl float tg (call x3_strict_simd_sum_0ulp (ref ag (+ (* r (u ,bm)) b))))
            (decl float tu (call x3_strict_simd_sum_0ulp (ref au (+ (* r (u ,bm)) b))))
            (when (and (== lane 0) (< b bn) (< (+ r0 r) (field p N)))
              (decl ulong co (+ (* (call ulong (+ b0 b)) (call ulong (field p N))) (call ulong (+ r0 r))))
              (when has_ub (set! tu (+ tu (ref UpBias co))))
              (set! (ref C co) (* (/ tg (+ 1.0 (expf (neg tg)))) tu)))))))))

;;; Stage XVII-2: Zero-Spill 8SG=256t Cooperative TG-A BM=8 NR=2 Strict 0-ULP GEMM
(def (stage-msl-ptq1-strict-gemm-tga8 (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (%ps-finalize "ptq1_strict_gemm_tga_8sg_bm8_nr2" "kont_ast_ptq1_strict_gemm_tga_8sg_bm8_nr2" k-dim
    (cons +ptq1-strict-params-cst+ +ptq1-strict-helpers-cst+)
    '(((device const float*) A (buffer 0)) ((device const uchar*) W (buffer 1))
      ((device float*) C (buffer 2)) ((constant Ptq1StrictParams&) p (buffer 3))
      (uint3 tgid threadgroup_position_in_grid) (uint tid thread_index_in_threadgroup)
      (uint sgid simdgroup_index_in_threadgroup) (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (tg-array half4 lut4 256)
      (tg-array half  lut1 256)
      (tg-array float4 Atg 1024)
      (call-stmt x3_strict_init_lut tid (u 256) lut4 lut1)
      (tg-barrier)
      (const-decl uint b0 (* (field tgid y) 8))
      (const-decl uint r0 (+ (* (field tgid x) 16) (* sgid 2)))
      (const-decl uint bn (?: (< b0 (field p B)) (call min (u 8) (- (field p B) b0)) 0))
      (const-decl bool active (and (< b0 (field p B)) (< r0 (field p N))))
      (const-decl bool has1 (< (+ r0 1) (field p N)))
      (const-decl ulong rb (* (call ulong (field p nb)) (ul 28)))
      (const-decl uint ix (shr lane 3))
      (const-decl uint it (bit-and lane 7))
      (const-decl uint tk (shr it 1))
      (array-decl float a0 8)
      (array-decl float a1 8)
      (unroll-for b 8 (set! (ref a0 b) 0.0) (set! (ref a1 b) 0.0))
      (for (decl uint ib_base 0) (< ib_base (field p nb)) (+= ib_base 4)
        (decl uint ib (+ ib_base ix))
        (when (and (< ib (field p nb)) (< sgid bn))
          (decl float4 y0) (decl float4 y1) (decl float4 y2) (decl float4 y3)
          (call-stmt x3_strict_load_yb
                     (+ A (* (call ulong (+ b0 sgid)) (call ulong (field p K))) (* (call ulong ib) (ul 128)))
                     it y0 y1 y2 y3)
          (decl uint tb (+ (* (+ (* ix 8) sgid) 32) it))
          (set! (ref Atg tb) y0)
          (set! (ref Atg (+ tb 8)) y1)
          (set! (ref Atg (+ tb 16)) y2)
          (set! (ref Atg (+ tb 24)) y3))
        (tg-barrier)
        (when (and active (< ib (field p nb)))
          (decl ulong bo (* (call ulong ib) (ul 28)))
          (decl half4 p0) (decl half4 p1) (decl half4 p2) (decl half4 p3)
          (decl half4 q0) (decl half4 q1) (decl half4 q2) (decl half4 q3)
          (decl float d0) (decl float d1)
          (call-stmt x3_strict_decode_blk (+ W (* (call ulong r0) rb) bo) it tk lut4 lut1 p0 p1 p2 p3 d0)
          (call-stmt x3_strict_decode_blk (+ W (* (call ulong (?: has1 (+ r0 1) r0)) rb) bo) it tk lut4 lut1 q0 q1 q2 q3 d1)
          (unroll-for b 8
            (when (< b bn)
              (decl uint tb (+ (* (+ (* ix 8) b) 32) it))
              (decl float4 y0 (ref Atg tb))
              (decl float4 y1 (ref Atg (+ tb 8)))
              (decl float4 y2 (ref Atg (+ tb 16)))
              (decl float4 y3 (ref Atg (+ tb 24)))
              (set! (ref a0 b) (+ (ref a0 b) (call x3_strict_dot16 p0 p1 p2 p3 d0 y0 y1 y2 y3)))
              (when has1 (set! (ref a1 b) (+ (ref a1 b) (call x3_strict_dot16 q0 q1 q2 q3 d1 y0 y1 y2 y3)))))))
        (tg-barrier))
      (when (== active false) (return))
      (unroll-for b 8
        (decl float t0 (call x3_strict_simd_sum_0ulp (ref a0 b)))
        (decl float t1 (call x3_strict_simd_sum_0ulp (ref a1 b)))
        (when (and (== lane 0) (< b bn))
          (decl ulong co (+ (* (call ulong (+ b0 b)) (call ulong (field p N))) (call ulong r0)))
          (set! (ref C co) t0)
          (when has1 (set! (ref C (+ co (ul 1))) t1)))))))
