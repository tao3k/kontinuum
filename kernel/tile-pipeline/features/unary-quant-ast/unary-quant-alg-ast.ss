;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Pure Float-Pipe Algebraic-Collapse PTQ1_0
;;; Audit0ULP Kernel Family (`kernel/tile-pipeline/features/unary-quant-ast/unary-quant-alg-ast.ss`,
;;; ADR-0071 Pillar III Wave 4):
;;;   Replaces `csrc/backends/metal/shaders_ptq1_fast.h` (495L) with parametric
;;;   Scheme `gpu-dsl-unit` emitters covering all 9 Audit0ULP kernels (zero C++
;;;   templates, zero LUT, zero TG SRAM, literal `memcmp == 0` across B=1..2048):
;;;     - `kont_msl_gemm_ptq1_0_fast_{b1,b4,b8}`
;;;     - `kont_msl_ext_fused_swiglu_ptq1_0_fast_{b1,b4,b8}`
;;;     - `kont_msl_ext_fused_multi_ptq1_0_fast_{b1,b4,b8}`
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export stage-msl-ptq1-alg-gemm
        stage-msl-ptq1-alg-swiglu
        stage-msl-ptq1-alg-multi)

(def (%palg-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%palg-finalize op fn-name dim helpers params body)
  (%palg-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        ,@helpers
        (kernel ,fn-name ,params ,@body))
      #f)))

(def +ptq1-alg-helpers-cst+
  (list
    (gpu-dsl-inline #f float kont_ptq1_simd_sum_0ulp ((float v))
      (set! v (+ v (call simd_shuffle_xor v 16)))
      (set! v (+ v (call simd_shuffle_xor v 8)))
      (set! v (+ v (call simd_shuffle_xor v 4)))
      (set! v (+ v (call simd_shuffle_xor v 2)))
      (set! v (+ v (call simd_shuffle_xor v 1)))
      (return v))

    (gpu-dsl-inline #f void kont_ptq1_alg_stage_yl
      (((device const float*) yb) (uint it) ((thread float*) yl) ((thread float&) sumy))
      (set! sumy 0.0)
      (unroll-for k 2
        (decl uint m (+ (* 2 it) k))
        (decl float y0 (ref yb (+ m 0)))  (decl float y1 (ref yb (+ m 16)))
        (decl float y2 (ref yb (+ m 32))) (decl float y3 (ref yb (+ m 48)))
        (decl float y4 (ref yb (+ m 64)))
        (+= sumy (+ y0 y1 y2 y3 y4))
        (set! (ref yl (+ (* 5 k) 0)) (fma -3.0 y1 y0))
        (set! (ref yl (+ (* 5 k) 1)) (fma -3.0 y2 y1))
        (set! (ref yl (+ (* 5 k) 2)) (fma -3.0 y3 y2))
        (set! (ref yl (+ (* 5 k) 3)) (fma -3.0 y4 y3))
        (set! (ref yl (+ (* 5 k) 4)) y4))
      (scope
        (decl float y0 (ref yb (+ 80 it)))  (decl float y1 (ref yb (+ 88 it)))
        (decl float y2 (ref yb (+ 96 it)))  (decl float y3 (ref yb (+ 104 it)))
        (decl float y4 (ref yb (+ 112 it)))
        (+= sumy (+ y0 y1 y2 y3 y4))
        (set! (ref yl 10) (fma -3.0 y1 y0))
        (set! (ref yl 11) (fma -3.0 y2 y1))
        (set! (ref yl 12) (fma -3.0 y3 y2))
        (set! (ref yl 13) (fma -3.0 y4 y3))
        (set! (ref yl 14) y4))
      (scope
        (decl float v (ref yb (+ 120 it)))
        (set! (ref yl 15) v)
        (+= sumy v)))

    (gpu-dsl-inline #f float kont_ptq1_alg_dot_block
      (((device const uchar*) bp) ((thread const float*) yl)
       (float sumy) (float p0) (uint it))
      (decl ushort qs01 (deref-cast (device const ushort*) (+ bp (* 2 it))))
      (decl float u0 (* (call float (bit-and (call uint qs01) 255)) (/ 1.0 256.0)))
      (decl float u1 (* (call float (shr (call uint qs01) 8)) (/ 1.0 256.0)))
      (decl float u2 (* (call float (ref bp (+ 16 it))) (/ 1.0 256.0)))
      (decl float u3 (* (call float (ref bp (+ 24 (bit-and it 1)))) (/ 1.0 256.0)))
      (decl float d  (call float (deref-cast (device const half*) (+ bp 26))))
      (decl float acc 0.0)
      (set! acc (fma (call floor (* 3.0 u0))   (ref yl 0) acc))
      (set! acc (fma (call floor (* 9.0 u0))   (ref yl 1) acc))
      (set! acc (fma (call floor (* 27.0 u0))  (ref yl 2) acc))
      (set! acc (fma (call floor (* 81.0 u0))  (ref yl 3) acc))
      (set! acc (fma (call floor (* 243.0 u0)) (ref yl 4) acc))
      (set! acc (fma (call floor (* 3.0 u1))   (ref yl 5) acc))
      (set! acc (fma (call floor (* 9.0 u1))   (ref yl 6) acc))
      (set! acc (fma (call floor (* 27.0 u1))  (ref yl 7) acc))
      (set! acc (fma (call floor (* 81.0 u1))  (ref yl 8) acc))
      (set! acc (fma (call floor (* 243.0 u1)) (ref yl 9) acc))
      (set! acc (fma (call floor (* 3.0 u2))   (ref yl 10) acc))
      (set! acc (fma (call floor (* 9.0 u2))   (ref yl 11) acc))
      (set! acc (fma (call floor (* 27.0 u2))  (ref yl 12) acc))
      (set! acc (fma (call floor (* 81.0 u2))  (ref yl 13) acc))
      (set! acc (fma (call floor (* 243.0 u2)) (ref yl 14) acc))
      (decl float t3 (- (call floor (* (* 3.0 p0) u3)) (* 3.0 (call floor (* p0 u3)))))
      (set! acc (fma t3 (ref yl 15) acc))
      (return (* d (- acc sumy))))

    (gpu-dsl-inline #f void kont_ptq1_alg_dot_block_bm4
      (((device const uchar*) bp) ((thread const float*) yl)
       ((thread const float*) sumy) (float p0) (uint it) ((thread float*) dst))
      (decl ushort qs01 (deref-cast (device const ushort*) (+ bp (* 2 it))))
      (decl float u0 (* (call float (bit-and (call uint qs01) 255)) (/ 1.0 256.0)))
      (decl float u1 (* (call float (shr (call uint qs01) 8)) (/ 1.0 256.0)))
      (decl float u2 (* (call float (ref bp (+ 16 it))) (/ 1.0 256.0)))
      (decl float u3 (* (call float (ref bp (+ 24 (bit-and it 1)))) (/ 1.0 256.0)))
      (decl float d  (call float (deref-cast (device const half*) (+ bp 26))))
      (decl float f0_0 (call floor (* 3.0 u0)))   (decl float f0_1 (call floor (* 9.0 u0)))
      (decl float f0_2 (call floor (* 27.0 u0)))  (decl float f0_3 (call floor (* 81.0 u0)))
      (decl float f0_4 (call floor (* 243.0 u0)))
      (decl float f1_0 (call floor (* 3.0 u1)))   (decl float f1_1 (call floor (* 9.0 u1)))
      (decl float f1_2 (call floor (* 27.0 u1)))  (decl float f1_3 (call floor (* 81.0 u1)))
      (decl float f1_4 (call floor (* 243.0 u1)))
      (decl float f2_0 (call floor (* 3.0 u2)))   (decl float f2_1 (call floor (* 9.0 u2)))
      (decl float f2_2 (call floor (* 27.0 u2)))  (decl float f2_3 (call floor (* 81.0 u2)))
      (decl float f2_4 (call floor (* 243.0 u2)))
      (decl float t3 (- (call floor (* (* 3.0 p0) u3)) (* 3.0 (call floor (* p0 u3)))))
      (unroll-for m 4
        (decl uint yoff (* m 16))
        (decl float acc 0.0)
        (set! acc (fma f0_0 (ref yl (+ yoff 0)) acc))
        (set! acc (fma f0_1 (ref yl (+ yoff 1)) acc))
        (set! acc (fma f0_2 (ref yl (+ yoff 2)) acc))
        (set! acc (fma f0_3 (ref yl (+ yoff 3)) acc))
        (set! acc (fma f0_4 (ref yl (+ yoff 4)) acc))
        (set! acc (fma f1_0 (ref yl (+ yoff 5)) acc))
        (set! acc (fma f1_1 (ref yl (+ yoff 6)) acc))
        (set! acc (fma f1_2 (ref yl (+ yoff 7)) acc))
        (set! acc (fma f1_3 (ref yl (+ yoff 8)) acc))
        (set! acc (fma f1_4 (ref yl (+ yoff 9)) acc))
        (set! acc (fma f2_0 (ref yl (+ yoff 10)) acc))
        (set! acc (fma f2_1 (ref yl (+ yoff 11)) acc))
        (set! acc (fma f2_2 (ref yl (+ yoff 12)) acc))
        (set! acc (fma f2_3 (ref yl (+ yoff 13)) acc))
        (set! acc (fma f2_4 (ref yl (+ yoff 14)) acc))
        (set! acc (fma t3   (ref yl (+ yoff 15)) acc))
        (+= (ref dst m) (* d (- acc (ref sumy m))))))))

(def (%palg-p0-stmts)
  (gpu-dsl-stmts #f
    (decl uint ix (shr lane 3))
    (decl uint it (bit-and lane 7))
    (decl uint tk (shr it 1))
    (decl float p0 (?: (== tk 0) 1.0 (?: (== tk 1) 3.0 (?: (== tk 2) 9.0 27.0))))))

(def (%palg-gemm-core-stmts (nsg : :fixnum) (nr0 : :fixnum) (bm : :fixnum)
                            (w-sym : c-node) (c-sym : c-node) (p-sym : c-node)
                            (tgx-expr : c-node))
  (let ((p0-s (%palg-p0-stmts)))
    (if (fx= bm 1)
      (gpu-dsl-stmts #f
        (decl uint row0 (* (+ (* ,tgx-expr (u ,nsg)) sg) (u ,nr0)))
        (when (or (>= row0 (field ,p-sym N)) (== (field ,p-sym B) 0)) (return))
        (decl uint nr (call min (u ,nr0) (- (field ,p-sym N) row0)))
        (decl uint nb (shr (field ,p-sym K) 7))
        (decl ulong row_bytes (* (call ulong nb) (ul 28)))
        (decl (device const uchar*) W_base (+ ,w-sym (* (call ulong row0) row_bytes)))
        ,@p0-s
        (array-decl float sumf ,nr0)
        (unroll-for r ,nr0 (set! (ref sumf r) 0.0))
        (for (decl uint ib ix) (< ib nb) (+= ib 4)
          (array-decl float yl 16)
          (decl float sumy 0.0)
          (call-stmt kont_ptq1_alg_stage_yl (+ A (* (call ulong ib) (ul 128))) it yl sumy)
          (decl ulong boff (* (call ulong ib) (ul 28)))
          (unroll-for r ,nr0
            (decl uint rr (?: (< r nr) r (- nr 1)))
            (+= (ref sumf r) (call kont_ptq1_alg_dot_block (+ W_base (* (call ulong rr) row_bytes) boff) yl sumy p0 it))))
        (unroll-for r ,nr0
          (when (< r nr)
            (decl float tot (call kont_ptq1_simd_sum_0ulp (ref sumf r)))
            (when (== lane 0) (set! (ref ,c-sym (call ulong (+ row0 r))) tot)))))
      (gpu-dsl-stmts #f
        (decl uint row0 (* (+ (* ,tgx-expr (u ,nsg)) sg) (u ,nr0)))
        (decl uint b0 (* (field tgid y) 4))
        (when (or (>= row0 (field ,p-sym N)) (>= b0 (field ,p-sym B))) (return))
        (decl uint nr   (call min (u ,nr0) (- (field ,p-sym N) row0)))
        (decl uint nb_r (call min (u 4) (- (field ,p-sym B) b0)))
        (decl uint nb   (shr (field ,p-sym K) 7))
        (decl ulong row_bytes (* (call ulong nb) (ul 28)))
        (decl (device const uchar*) W_base (+ ,w-sym (* (call ulong row0) row_bytes)))
        (decl (device const float*) A_base (+ A (* (call ulong b0) (call ulong (field ,p-sym K)))))
        ,@p0-s
        (array-decl float sumf ,(fx* nr0 4))
        (unroll-for idx ,(fx* nr0 4) (set! (ref sumf idx) 0.0))
        (for (decl uint ib ix) (< ib nb) (+= ib 4)
          (array-decl float yl 64)
          (array-decl float sumy 4)
          (unroll-for m 4
            (decl uint mm (?: (< m nb_r) m 0))
            (call-stmt kont_ptq1_alg_stage_yl
                       (+ A_base (* (call ulong mm) (call ulong (field ,p-sym K))) (* (call ulong ib) (ul 128)))
                       it (+ yl (* m 16)) (ref sumy m)))
          (decl ulong boff (* (call ulong ib) (ul 28)))
          (unroll-for r ,nr0
            (decl uint rr (?: (< r nr) r (- nr 1)))
            (call-stmt kont_ptq1_alg_dot_block_bm4
                       (+ W_base (* (call ulong rr) row_bytes) boff)
                       yl sumy p0 it (+ sumf (* r 4)))))
        (unroll-for r ,nr0
          (when (< r nr)
            (unroll-for m 4
              (when (< m nb_r)
                (decl float tot (call kont_ptq1_simd_sum_0ulp (ref sumf (+ (* r 4) m))))
                (when (== lane 0)
                  (set! (ref ,c-sym (+ (* (call ulong (+ b0 m)) (call ulong (field ,p-sym N))) (call ulong (+ row0 r)))) tot))))))))))

(def (stage-msl-ptq1-alg-gemm (bm : :fixnum) (nr0 : :fixnum) (tag : :string) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (let* ((op (string-append "ptq1_alg_gemm_" tag))
         (fn (string-append "kont_ast_" op)))
    (%palg-finalize op fn k-dim +ptq1-alg-helpers-cst+
      '(((device const float*) A (buffer 0))
        ((device const uchar*) W (buffer 1))
        ((device float*) C (buffer 2))
        ((constant Q4GemmParams&) p (buffer 3))
        (uint2 tgid threadgroup_position_in_grid)
        (uint sg simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (%palg-gemm-core-stmts 2 nr0 bm (c-ident 'W) (c-ident 'C) (c-ident 'p) (gpu-dsl-expr #f (field tgid x))))))

(def (stage-msl-ptq1-alg-multi (bm : :fixnum) (nr0 : :fixnum) (tag : :string) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (let* ((op (string-append "ptq1_alg_multi_" tag))
         (fn (string-append "kont_ast_" op))
         (core (%palg-gemm-core-stmts 2 nr0 bm (c-ident 'W_sel) (c-ident 'C_sel) (c-ident 'gp) (gpu-dsl-expr #f lx))))
    (%palg-finalize op fn k-dim +ptq1-alg-helpers-cst+
      '(((device const float*) A (buffer 0))
        ((device const uchar*) W0 (buffer 1)) ((device const uchar*) W1 (buffer 2))
        ((device const uchar*) W2 (buffer 3)) ((device const uchar*) W3 (buffer 4))
        ((device float*) C0 (buffer 5)) ((device float*) C1 (buffer 6))
        ((device float*) C2 (buffer 7)) ((device float*) C3 (buffer 8))
        ((constant ExtFusedMultiProjParams&) p (buffer 9))
        (uint2 tgid threadgroup_position_in_grid)
        (uint sg simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      (gpu-dsl-stmts #f
        (decl (device const uchar*) W_sel)
        (decl (device float*) C_sel)
        (decl Q4GemmParams gp)
        (decl uint lx)
        (call-stmt kont_select_multi_proj W0 W1 W2 W3 C0 C1 C2 C3 p (field tgid x) W_sel C_sel gp lx)
        ,@core))))

(def (stage-msl-ptq1-alg-swiglu (bm : :fixnum) (nr0 : :fixnum) (tag : :string) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (let* ((op (string-append "ptq1_alg_swiglu_" tag))
         (fn (string-append "kont_ast_" op))
         (p0-s (%palg-p0-stmts))
         (body
           (if (fx= bm 1)
             (gpu-dsl-stmts #f
               (decl uint row0 (* (+ (* (field tgid x) 2) sg) (u ,nr0)))
               (when (or (>= row0 (field p F)) (== (field p B) 0)) (return))
               (decl uint nr (call min (u ,nr0) (- (field p F) row0)))
               (decl uint nb (shr (field p H) 7))
               (decl ulong row_bytes (* (call ulong nb) (ul 28)))
               (decl (device const uchar*) WG_base (+ W_gate (* (call ulong row0) row_bytes)))
               (decl (device const uchar*) WU_base (+ W_up   (* (call ulong row0) row_bytes)))
               ,@p0-s
               (array-decl float sumg ,nr0) (array-decl float sumu ,nr0)
               (unroll-for r ,nr0 (set! (ref sumg r) 0.0) (set! (ref sumu r) 0.0))
               (for (decl uint ib ix) (< ib nb) (+= ib 4)
                 (array-decl float yl 16)
                 (decl float sumy 0.0)
                 (call-stmt kont_ptq1_alg_stage_yl (+ A (* (call ulong ib) (ul 128))) it yl sumy)
                 (decl ulong boff (* (call ulong ib) (ul 28)))
                 (unroll-for r ,nr0
                   (decl uint rr (?: (< r nr) r (- nr 1)))
                   (+= (ref sumg r) (call kont_ptq1_alg_dot_block (+ WG_base (* (call ulong rr) row_bytes) boff) yl sumy p0 it)))
                 (unroll-for r ,nr0
                   (decl uint rr (?: (< r nr) r (- nr 1)))
                   (+= (ref sumu r) (call kont_ptq1_alg_dot_block (+ WU_base (* (call ulong rr) row_bytes) boff) yl sumy p0 it))))
               (unroll-for r ,nr0
                 (when (< r nr)
                   (decl float g (call kont_ptq1_simd_sum_0ulp (ref sumg r)))
                   (decl float u (call kont_ptq1_simd_sum_0ulp (ref sumu r)))
                   (when (== lane 0) (set! (ref HB (call ulong (+ row0 r))) (* (/ g (+ 1.0 (expf (neg g)))) u))))))
             (gpu-dsl-stmts #f
               (decl uint row0 (* (+ (* (field tgid x) 2) sg) (u ,nr0)))
               (decl uint b0 (* (field tgid y) 4))
               (when (or (>= row0 (field p F)) (>= b0 (field p B))) (return))
               (decl uint nr   (call min (u ,nr0) (- (field p F) row0)))
               (decl uint nb_r (call min (u 4) (- (field p B) b0)))
               (decl uint nb   (shr (field p H) 7))
               (decl ulong row_bytes (* (call ulong nb) (ul 28)))
               (decl (device const uchar*) WG_base (+ W_gate (* (call ulong row0) row_bytes)))
               (decl (device const uchar*) WU_base (+ W_up   (* (call ulong row0) row_bytes)))
               (decl (device const float*) A_base  (+ A (* (call ulong b0) (call ulong (field p H)))))
               ,@p0-s
               (array-decl float sumg ,(fx* nr0 4)) (array-decl float sumu ,(fx* nr0 4))
               (unroll-for idx ,(fx* nr0 4) (set! (ref sumg idx) 0.0) (set! (ref sumu idx) 0.0))
               (for (decl uint ib ix) (< ib nb) (+= ib 4)
                 (array-decl float yl 64)
                 (array-decl float sumy 4)
                 (unroll-for m 4
                   (decl uint mm (?: (< m nb_r) m 0))
                   (call-stmt kont_ptq1_alg_stage_yl
                              (+ A_base (* (call ulong mm) (call ulong (field p H))) (* (call ulong ib) (ul 128)))
                              it (+ yl (* m 16)) (ref sumy m)))
                 (decl ulong boff (* (call ulong ib) (ul 28)))
                 (unroll-for r ,nr0
                   (decl uint rr (?: (< r nr) r (- nr 1)))
                   (call-stmt kont_ptq1_alg_dot_block_bm4
                              (+ WG_base (* (call ulong rr) row_bytes) boff)
                              yl sumy p0 it (+ sumg (* r 4))))
                 (unroll-for r ,nr0
                   (decl uint rr (?: (< r nr) r (- nr 1)))
                   (call-stmt kont_ptq1_alg_dot_block_bm4
                              (+ WU_base (* (call ulong rr) row_bytes) boff)
                              yl sumy p0 it (+ sumu (* r 4)))))
               (unroll-for r ,nr0
                 (when (< r nr)
                   (unroll-for m 4
                     (when (< m nb_r)
                       (decl float g (call kont_ptq1_simd_sum_0ulp (ref sumg (+ (* r 4) m))))
                       (decl float u (call kont_ptq1_simd_sum_0ulp (ref sumu (+ (* r 4) m))))
                       (when (== lane 0)
                         (set! (ref HB (+ (* (call ulong (+ b0 m)) (call ulong (field p F))) (call ulong (+ row0 r))))
                               (* (/ g (+ 1.0 (expf (neg g)))) u)))))))))))
    (%palg-finalize op fn k-dim +ptq1-alg-helpers-cst+
      '(((device const float*) A (buffer 0))
        ((device const uchar*) W_gate (buffer 1))
        ((device const uchar*) W_up (buffer 2))
        ((device float*) HB (buffer 3))
        ((constant ExtFusedSwigluParams&) p (buffer 4))
        (uint2 tgid threadgroup_position_in_grid)
        (uint sg simdgroup_index_in_threadgroup)
        (uint lane thread_index_in_simdgroup))
      body)))
