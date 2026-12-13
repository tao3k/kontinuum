;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Byte-Owning BK=128 FastCommodity AMX Prefill
;;; PTQ1_0 Metal Kernel Family (`kernel/tile-pipeline/features/unary-quant-ast/unary-quant-amx-wide-k-ast.ss`,
;;; ADR-0071 Pillar III Wave 4):
;;;   Replaces `csrc/backends/metal/shaders_ptq1_amx.h` (393L) with single-source
;;;   validated `gpu-dsl-unit` CSTs covering all 4 BK=128 AMX prefill kernels
;;;   (exact aliased TG SRAM budgets: 6 KB / 20 KB / 32 KB / 16 KB Direct-A_f16):
;;;     1. `kont_msl_ptq1_amx_half_8x16`
;;;     2. `kont_msl_ptq1_amx_half_16x64`
;;;     3. `kont_msl_ptq1_amx_half_64x64`
;;;     4. `kont_msl_ptq1_amx_half_64x64_dirA`
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export stage-msl-ptq1-amx-half-8x16
        stage-msl-ptq1-amx-half-16x64
        stage-msl-ptq1-amx-half-64x64
        stage-msl-ptq1-amx-half-64x64-dirA)

(def (%pamx-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%pamx-finalize op fn-name dim helpers params body)
  (%pamx-gpu->msl
    (finalize-staged-gpu-kernel 'apple8-m2pro op fn-name dim
      (gpu-dsl-unit msl #f
        (include <metal_stdlib>)
        (using metal)
        ,@helpers
        (kernel ,fn-name ,params ,@body))
      #f)))

(def +ptq1-amx-bk128-helpers-cst+
  (list
    (gpu-dsl-inline #f void kont_ptq1_unpack_5trits_u16
      ((uchar byte) (half d) ((threadgroup half*) dst) (uint base) (uint stride))
      (decl ushort v (call ushort byte))
      (decl ushort q1 (shr (* v 3) 8))
      (set! (ref dst (+ base (* 0 stride))) (* (call half (- (call short q1) (int 1))) d))
      (decl ushort q2 (shr (* v 9) 8))
      (set! (ref dst (+ base (* 1 stride))) (* (call half (- (call short (- q2 (* 3 q1))) (int 1))) d))
      (decl ushort q3 (shr (* v 27) 8))
      (set! (ref dst (+ base (* 2 stride))) (* (call half (- (call short (- q3 (* 3 q2))) (int 1))) d))
      (decl ushort q4 (shr (* v 81) 8))
      (set! (ref dst (+ base (* 3 stride))) (* (call half (- (call short (- q4 (* 3 q3))) (int 1))) d))
      (decl ushort q5 (shr (* v 243) 8))
      (set! (ref dst (+ base (* 4 stride))) (* (call half (- (call short (- q5 (* 3 q4))) (int 1))) d)))

    (gpu-dsl-inline #f void kont_ptq1_unpack_5trits_f32
      ((uchar byte) (half d) ((threadgroup half*) dst) (uint base) (uint stride))
      (decl float u (* (call float byte) (/ 1.0 256.0)))
      (decl float g1 (call floor (* 3.0 u)))
      (set! (ref dst (+ base (* 0 stride))) (* (call half (- g1 1.0)) d))
      (decl float g2 (call floor (* 9.0 u)))
      (set! (ref dst (+ base (* 1 stride))) (* (call half (- (- g2 (* 3.0 g1)) 1.0)) d))
      (decl float g3 (call floor (* 27.0 u)))
      (set! (ref dst (+ base (* 2 stride))) (* (call half (- (- g3 (* 3.0 g2)) 1.0)) d))
      (decl float g4 (call floor (* 81.0 u)))
      (set! (ref dst (+ base (* 3 stride))) (* (call half (- (- g4 (* 3.0 g3)) 1.0)) d))
      (decl float g5 (call floor (* 243.0 u)))
      (set! (ref dst (+ base (* 4 stride))) (* (call half (- (- g5 (* 3.0 g4)) 1.0)) d)))

    (gpu-dsl-inline #f void kont_ptq1_unpack_row_f32_4w
      (((device const uchar*) bp) ((threadgroup half*) row_w) (uint wt))
      (decl half d (deref-cast (device const half*) (+ bp 26)))
      (unroll-for j 4
        (call-stmt kont_ptq1_unpack_5trits_f32 (ref bp (+ (* wt 4) j)) d row_w (+ (* wt 4) j) (u 16)))
      (unroll-for j 2
        (call-stmt kont_ptq1_unpack_5trits_f32 (ref bp (+ 16 (* wt 2) j)) d row_w (+ 80 (* wt 2) j) (u 8)))
      (decl float p0 (?: (== wt 0) 1.0 (?: (== wt 1) 3.0 (?: (== wt 2) 9.0 27.0))))
      (decl float u0 (* (call float (ref bp 24)) (/ 1.0 256.0)))
      (decl float u1 (* (call float (ref bp 25)) (/ 1.0 256.0)))
      (set! (ref row_w (+ 120 (* wt 2) 0))
            (* (call half (- (- (call floor (* (* 3.0 p0) u0)) (* 3.0 (call floor (* p0 u0)))) 1.0)) d))
      (set! (ref row_w (+ 120 (* wt 2) 1))
            (* (call half (- (- (call floor (* (* 3.0 p0) u1)) (* 3.0 (call floor (* p0 u1)))) 1.0)) d)))))

;;; Shared 64x64 zero-OOB epilogue (aliases `sOut` directly over dead `sW` -> 0 extra TG SRAM!)
(def (%pamx-store-64x64-stmts (check-b? : :boolean))
  (let ((fast-cond (if check-b?
                     (gpu-dsl-expr #f (and (<= (+ b0 64) (field p B)) (<= (+ n0 64) (field p N))))
                     (gpu-dsl-expr #f (<= (+ n0 64) (field p N)))))
        (elem-cond (if check-b?
                     (gpu-dsl-expr #f (and (< (+ b0 r) (field p B)) (< (+ n0 c) (field p N))))
                     (gpu-dsl-expr #f (< (+ n0 c) (field p N))))))
    (gpu-dsl-stmts #f
      (if ,fast-cond
        ((unroll-for ni 4
           (call-stmt simdgroup_store (ref acc0 ni)
                      (+ C (* (call ulong (+ b0 (* sg_m 16) 0)) (call ulong (field p N)))
                         (call ulong (+ n0 (* sg_n 32) (* ni 8))))
                      (call ulong (field p N)))
           (call-stmt simdgroup_store (ref acc1 ni)
                      (+ C (* (call ulong (+ b0 (* sg_m 16) 8)) (call ulong (field p N)))
                         (call ulong (+ n0 (* sg_n 32) (* ni 8))))
                      (call ulong (field p N)))))
        ((decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sW 0 0))))
         (unroll-for ni 4
           (call-stmt simdgroup_store (ref acc0 ni)
                      (+ sOut (* (+ (* sg_m 16) 0) 64) (+ (* sg_n 32) (* ni 8))) (ul 64))
           (call-stmt simdgroup_store (ref acc1 ni)
                      (+ sOut (* (+ (* sg_m 16) 8) 64) (+ (* sg_n 32) (* ni 8))) (ul 64)))
         (tg-barrier)
         (for (decl uint idx tid) (< idx 4096) (+= idx 256)
           (decl uint r (shr idx 6))
           (decl uint c (bit-and idx 63))
           (when ,elem-cond
             (set! (ref C (+ (* (call ulong (+ b0 r)) (call ulong (field p N))) (call ulong (+ n0 c))))
                   (ref sOut idx)))))))))

;;; 1. 6 KB TG SRAM, 1-SG (32t) BK=128 AMX 8x16
(def (stage-msl-ptq1-amx-half-8x16 (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (%pamx-finalize "ptq1_amx_half_8x16" "kont_ast_ptq1_amx_half_8x16" k-dim
    +ptq1-amx-bk128-helpers-cst+
    '(((device const float*) A (buffer 0))
      ((device const uchar*) W (buffer 1))
      ((device float*) C (buffer 2))
      ((constant Q4GemmParams&) p (buffer 3))
      (uint2 tgid threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup))
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 8))
      (decl uint n0 (* (field tgid x) 16))
      (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
      (tg-array2 half sW 16 128)
      (tg-array2 half sA 8 128)
      (decl simdgroup_float8x8 acc0 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl simdgroup_float8x8 acc1 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
      (decl uint nb (shr (field p K) 7))
      (decl ulong row_bytes (* (call ulong nb) (ul 28)))
      (decl uint wn (shr tid 1))
      (decl uint wt (bit-and tid 1))
      (decl uint gn (call min (+ n0 wn) (- (field p N) 1)))
      (decl (device const uchar*) wrow (+ W (* (call ulong gn) row_bytes)))
      (decl uint ar (shr tid 2))
      (decl uint ac (* (bit-and tid 3) 32))
      (decl uint gb (call min (+ b0 ar) (- (field p B) 1)))
      (decl bool a_valid (< (+ b0 ar) (field p B)))
      (for (decl uint ib 0) (< ib nb) (++ ib)
        (decl uint k0 (shl ib 7))
        (scope
          (decl (device const float4*) ap (cast (device const float4*) (+ A (* (call ulong gb) (call ulong (field p K))) (call ulong (+ k0 ac)))))
          (unroll-for q 8
            (decl float4 v (?: a_valid (call clamp (ref ap q) (call float4 -65504.0) (call float4 65504.0)) (call float4 0.0)))
            (set! (ref2 sA ar (+ ac (* q 4) 0)) (call half (field v x)))
            (set! (ref2 sA ar (+ ac (* q 4) 1)) (call half (field v y)))
            (set! (ref2 sA ar (+ ac (* q 4) 2)) (call half (field v z)))
            (set! (ref2 sA ar (+ ac (* q 4) 3)) (call half (field v w)))))
        (decl (device const uchar*) bp (+ wrow (* (call ulong ib) (ul 28))))
        (decl half d (deref-cast (device const half*) (+ bp 26)))
        (unroll-for j 8 (call-stmt kont_ptq1_unpack_5trits_u16 (ref bp (+ (* wt 8) j)) d (addr (ref2 sW wn 0)) (+ (* wt 8) j) (u 16)))
        (unroll-for j 4 (call-stmt kont_ptq1_unpack_5trits_u16 (ref bp (+ 16 (* wt 4) j)) d (addr (ref2 sW wn 0)) (+ 80 (* wt 4) j) (u 8)))
        (scope
          (decl ushort v  (call ushort (ref bp (+ 24 wt))))
          (decl ushort q1 (shr (* v 3) 8))  (set! (ref2 sW wn (+ 120 wt)) (* (call half (- (call short q1) (int 1))) d))
          (decl ushort q2 (shr (* v 9) 8))  (set! (ref2 sW wn (+ 122 wt)) (* (call half (- (call short (- q2 (* 3 q1))) (int 1))) d))
          (decl ushort q3 (shr (* v 27) 8)) (set! (ref2 sW wn (+ 124 wt)) (* (call half (- (call short (- q3 (* 3 q2))) (int 1))) d))
          (decl ushort q4 (shr (* v 81) 8)) (set! (ref2 sW wn (+ 126 wt)) (* (call half (- (call short (- q4 (* 3 q3))) (int 1))) d)))
        (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
        (for (decl uint kk 0) (< kk 128) (+= kk 8)
          (decl simdgroup_half8x8 amat) (decl simdgroup_half8x8 w0) (decl simdgroup_half8x8 w1)
          (call-stmt simdgroup_load amat (addr (ref2 sA 0 kk)) (ul 128))
          (call-stmt simdgroup_load w0   (addr (ref2 sW 0 kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
          (call-stmt simdgroup_load w1   (addr (ref2 sW 8 kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
          (call-stmt simdgroup_multiply_accumulate acc0 amat w0 acc0)
          (call-stmt simdgroup_multiply_accumulate acc1 amat w1 acc1))
        (call-stmt simdgroup_barrier mem_flags::mem_threadgroup))
      (if (and (<= (+ b0 8) (field p B)) (<= (+ n0 16) (field p N)))
        ((call-stmt simdgroup_store acc0 (+ C (* (call ulong b0) (call ulong (field p N))) (call ulong n0)) (call ulong (field p N)))
         (call-stmt simdgroup_store acc1 (+ C (* (call ulong b0) (call ulong (field p N))) (call ulong (+ n0 8))) (call ulong (field p N))))
        ((decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sW 0 0))))
         (call-stmt simdgroup_store acc0 sOut (ul 16))
         (call-stmt simdgroup_store acc1 (+ sOut 8) (ul 16))
         (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
         (for (decl uint idx tid) (< idx 128) (+= idx 32)
           (decl uint r (shr idx 4))
           (decl uint c (bit-and idx 15))
           (when (and (< (+ b0 r) (field p B)) (< (+ n0 c) (field p N)))
             (set! (ref C (+ (* (call ulong (+ b0 r)) (call ulong (field p N))) (call ulong (+ n0 c)))) (ref sOut idx)))))))))

;;; 2. 20 KB TG SRAM, 4-SG (128t) BK=128 AMX 16x64
(def (stage-msl-ptq1-amx-half-16x64 (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (%pamx-finalize "ptq1_amx_half_16x64" "kont_ast_ptq1_amx_half_16x64" k-dim
    +ptq1-amx-bk128-helpers-cst+
    '(((device const float*) A (buffer 0))
      ((device const uchar*) W (buffer 1))
      ((device float*) C (buffer 2))
      ((constant Q4GemmParams&) p (buffer 3))
      (uint2 tgid threadgroup_position_in_grid)
      (uint tid thread_index_in_threadgroup)
      (uint sg simdgroup_index_in_threadgroup))
    (gpu-dsl-stmts #f
      (decl uint b0 (* (field tgid y) 16))
      (decl uint n0 (* (field tgid x) 64))
      (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
      (tg-array2 half sW 64 128)
      (tg-array2 half sA 16 128)
      (decl uint sg_m (shr sg 1))
      (decl uint sg_n (bit-and sg 1))
      (array-decl simdgroup_float8x8 acc 4)
      (unroll-for ni 4 (set! (ref acc ni) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
      (decl uint nb (shr (field p K) 7))
      (decl ulong row_bytes (* (call ulong nb) (ul 28)))
      (decl uint wn (shr tid 1))
      (decl uint wt (bit-and tid 1))
      (decl uint gn (call min (+ n0 wn) (- (field p N) 1)))
      (decl (device const uchar*) wrow (+ W (* (call ulong gn) row_bytes)))
      (for (decl uint ib 0) (< ib nb) (++ ib)
        (decl uint k0 (shl ib 7))
        (scope
          (decl uint ar (shr tid 3))
          (decl uint ac (* (bit-and tid 7) 16))
          (decl uint gb (call min (+ b0 ar) (- (field p B) 1)))
          (decl (device const float4*) ap (cast (device const float4*) (+ A (* (call ulong gb) (call ulong (field p K))) (call ulong (+ k0 ac)))))
          (unroll-for q 4
            (decl float4 v (?: (< (+ b0 ar) (field p B)) (call clamp (ref ap q) (call float4 -65504.0) (call float4 65504.0)) (call float4 0.0)))
            (set! (ref2 sA ar (+ ac (* q 4) 0)) (call half (field v x)))
            (set! (ref2 sA ar (+ ac (* q 4) 1)) (call half (field v y)))
            (set! (ref2 sA ar (+ ac (* q 4) 2)) (call half (field v z)))
            (set! (ref2 sA ar (+ ac (* q 4) 3)) (call half (field v w)))))
        (decl (device const uchar*) bp (+ wrow (* (call ulong ib) (ul 28))))
        (decl half d (deref-cast (device const half*) (+ bp 26)))
        (unroll-for j 8 (call-stmt kont_ptq1_unpack_5trits_f32 (ref bp (+ (* wt 8) j)) d (addr (ref2 sW wn 0)) (+ (* wt 8) j) (u 16)))
        (unroll-for j 4 (call-stmt kont_ptq1_unpack_5trits_f32 (ref bp (+ 16 (* wt 4) j)) d (addr (ref2 sW wn 0)) (+ 80 (* wt 4) j) (u 8)))
        (scope
          (decl float u  (* (call float (ref bp (+ 24 wt))) (/ 1.0 256.0)))
          (decl float g1 (call floor (* 3.0 u)))  (set! (ref2 sW wn (+ 120 wt)) (* (call half (- g1 1.0)) d))
          (decl float g2 (call floor (* 9.0 u)))  (set! (ref2 sW wn (+ 122 wt)) (* (call half (- (- g2 (* 3.0 g1)) 1.0)) d))
          (decl float g3 (call floor (* 27.0 u))) (set! (ref2 sW wn (+ 124 wt)) (* (call half (- (- g3 (* 3.0 g2)) 1.0)) d))
          (decl float g4 (call floor (* 81.0 u))) (set! (ref2 sW wn (+ 126 wt)) (* (call half (- (- g4 (* 3.0 g3)) 1.0)) d)))
        (tg-barrier)
        (for (decl uint kk 0) (< kk 128) (+= kk 8)
          (decl simdgroup_half8x8 amat)
          (call-stmt simdgroup_load amat (addr (ref2 sA (* sg_m 8) kk)) (ul 128))
          (unroll-for ni 4
            (decl simdgroup_half8x8 wmat)
            (call-stmt simdgroup_load wmat (addr (ref2 sW (+ (* sg_n 32) (* ni 8)) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
            (call-stmt simdgroup_multiply_accumulate (ref acc ni) amat wmat (ref acc ni))))
        (tg-barrier))
      (if (and (<= (+ b0 16) (field p B)) (<= (+ n0 64) (field p N)))
        ((unroll-for ni 4
           (call-stmt simdgroup_store (ref acc ni)
                      (+ C (* (call ulong (+ b0 (* sg_m 8))) (call ulong (field p N)))
                         (call ulong (+ n0 (* sg_n 32) (* ni 8))))
                      (call ulong (field p N)))))
        ((decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sW 0 0))))
         (unroll-for ni 4
           (call-stmt simdgroup_store (ref acc ni)
                      (+ sOut (* (* sg_m 8) 64) (+ (* sg_n 32) (* ni 8))) (ul 64)))
         (tg-barrier)
         (for (decl uint idx tid) (< idx 1024) (+= idx 128)
           (decl uint r (shr idx 6))
           (decl uint c (bit-and idx 63))
           (when (and (< (+ b0 r) (field p B)) (< (+ n0 c) (field p N)))
             (set! (ref C (+ (* (call ulong (+ b0 r)) (call ulong (field p N))) (call ulong (+ n0 c)))) (ref sOut idx)))))))))

;;; 3. 32 KB TG SRAM, 8-SG (256t) BK=128 AMX 64x64
(def (stage-msl-ptq1-amx-half-64x64 (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (let ((store-s (%pamx-store-64x64-stmts #t)))
    (%pamx-finalize "ptq1_amx_half_64x64" "kont_ast_ptq1_amx_half_64x64" k-dim
      +ptq1-amx-bk128-helpers-cst+
      '(((device const float*) A (buffer 0))
        ((device const uchar*) W (buffer 1))
        ((device float*) C (buffer 2))
        ((constant Q4GemmParams&) p (buffer 3))
        (uint2 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint sg simdgroup_index_in_threadgroup))
      (gpu-dsl-stmts #f
        (decl uint b0 (* (field tgid y) 64))
        (decl uint n0 (* (field tgid x) 64))
        (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
        (tg-array2 half sW 64 128)
        (tg-array2 half sA 64 128)
        (decl uint sg_m (shr sg 1))
        (decl uint sg_n (bit-and sg 1))
        (array-decl simdgroup_float8x8 acc0 4)
        (array-decl simdgroup_float8x8 acc1 4)
        (unroll-for ni 4
          (set! (ref acc0 ni) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
          (set! (ref acc1 ni) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
        (decl uint nb (shr (field p K) 7))
        (decl ulong row_bytes (* (call ulong nb) (ul 28)))
        (decl uint wn (shr tid 2))
        (decl uint wt (bit-and tid 3))
        (decl (device const uchar*) wrow (+ W (* (call ulong (call min (+ n0 wn) (- (field p N) 1))) row_bytes)))
        (decl (device const float*) arow (+ A (* (call ulong (call min (+ b0 wn) (- (field p B) 1))) (call ulong (field p K)))))
        (for (decl uint ib 0) (< ib nb) (++ ib)
          (decl uint k0 (shl ib 7))
          (scope
            (decl uint ac (* wt 32))
            (decl (device const float4*) ap (cast (device const float4*) (+ arow (call ulong (+ k0 ac)))))
            (unroll-for q 8
              (decl float4 v (?: (< (+ b0 wn) (field p B)) (call clamp (ref ap q) (call float4 -65504.0) (call float4 65504.0)) (call float4 0.0)))
              (set! (ref2 sA wn (+ ac (* q 4) 0)) (call half (field v x)))
              (set! (ref2 sA wn (+ ac (* q 4) 1)) (call half (field v y)))
              (set! (ref2 sA wn (+ ac (* q 4) 2)) (call half (field v z)))
              (set! (ref2 sA wn (+ ac (* q 4) 3)) (call half (field v w)))))
          (call-stmt kont_ptq1_unpack_row_f32_4w (+ wrow (* (call ulong ib) (ul 28))) (addr (ref2 sW wn 0)) wt)
          (tg-barrier)
          (for (decl uint kk 0) (< kk 128) (+= kk 8)
            (decl simdgroup_half8x8 a0h) (decl simdgroup_half8x8 a1h)
            (call-stmt simdgroup_load a0h (addr (ref2 sA (+ (* sg_m 16) 0) kk)) (ul 128))
            (call-stmt simdgroup_load a1h (addr (ref2 sA (+ (* sg_m 16) 8) kk)) (ul 128))
            (unroll-for ni 4
              (decl simdgroup_half8x8 wmat)
              (call-stmt simdgroup_load wmat (addr (ref2 sW (+ (* sg_n 32) (* ni 8)) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
              (call-stmt simdgroup_multiply_accumulate (ref acc0 ni) a0h wmat (ref acc0 ni))
              (call-stmt simdgroup_multiply_accumulate (ref acc1 ni) a1h wmat (ref acc1 ni))))
          (tg-barrier))
        ,@store-s))))

;;; 4. 16 KB EXACT TG SRAM Direct-A_f16 64x64 (2 TGs/core)
(def (stage-msl-ptq1-amx-half-64x64-dirA (k-dim : :fixnum := 5120)) => staged-msl-kernel
  (let ((store-s (%pamx-store-64x64-stmts #f)))
    (%pamx-finalize "ptq1_amx_half_64x64_dirA" "kont_ast_ptq1_amx_half_64x64_dirA" k-dim
      +ptq1-amx-bk128-helpers-cst+
      '(((device const half*) A_f16 (buffer 0))
        ((device const uchar*) W (buffer 1))
        ((device float*) C (buffer 2))
        ((constant Q4GemmParams&) p (buffer 3))
        (uint2 tgid threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup)
        (uint sg simdgroup_index_in_threadgroup))
      (gpu-dsl-stmts #f
        (decl uint b0 (* (field tgid y) 64))
        (decl uint n0 (* (field tgid x) 64))
        (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
        (tg-array2 half sW 64 128)
        (decl uint sg_m (shr sg 1))
        (decl uint sg_n (bit-and sg 1))
        (array-decl simdgroup_float8x8 acc0 4)
        (array-decl simdgroup_float8x8 acc1 4)
        (unroll-for ni 4
          (set! (ref acc0 ni) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
          (set! (ref acc1 ni) (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
        (decl uint nb (shr (field p K) 7))
        (decl ulong row_bytes (* (call ulong nb) (ul 28)))
        (decl uint wn (shr tid 2))
        (decl uint wt (bit-and tid 3))
        (decl (device const uchar*) wrow (+ W (* (call ulong (call min (+ n0 wn) (- (field p N) 1))) row_bytes)))
        (decl (device const half*) A0 (+ A_f16 (* (call ulong (+ b0 (* sg_m 16) 0)) (call ulong (field p K)))))
        (decl (device const half*) A1 (+ A_f16 (* (call ulong (+ b0 (* sg_m 16) 8)) (call ulong (field p K)))))
        (for (decl uint ib 0) (< ib nb) (++ ib)
          (decl uint k0 (shl ib 7))
          (call-stmt kont_ptq1_unpack_row_f32_4w (+ wrow (* (call ulong ib) (ul 28))) (addr (ref2 sW wn 0)) wt)
          (tg-barrier)
          (for (decl uint kk 0) (< kk 128) (+= kk 8)
            (decl simdgroup_half8x8 a0h) (decl simdgroup_half8x8 a1h)
            (call-stmt simdgroup_load a0h (+ A0 (call ulong (+ k0 kk))) (call ulong (field p K)))
            (call-stmt simdgroup_load a1h (+ A1 (call ulong (+ k0 kk))) (call ulong (field p K)))
            (unroll-for ni 4
              (decl simdgroup_half8x8 wmat)
              (call-stmt simdgroup_load wmat (addr (ref2 sW (+ (* sg_n 32) (* ni 8)) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
              (call-stmt simdgroup_multiply_accumulate (ref acc0 ni) a0h wmat (ref acc0 ni))
              (call-stmt simdgroup_multiply_accumulate (ref acc1 ni) a1h wmat (ref acc1 ni))))
          (tg-barrier))
        ,@store-s))))
