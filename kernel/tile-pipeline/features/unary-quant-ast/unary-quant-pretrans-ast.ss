;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Stage XX (ADR-0071) K64-Split Pre-Transposed
;;; TG-LUT + Fused F32->F16 Raw PTQ1_0 (1.75 bpw, ZERO `.q2t` sidecar)
;;; High-Occupancy Apple Silicon AMX Kernel Family
;;; (`kernel/tile-pipeline/features/unary-quant-ast/unary-quant-pretrans-ast.ss`):
;;;
;;;   Single-source pure `compiler/abi/c/tree` CST definitions for ALL 6 kernels
;;;   (all <= 14.5 KiB threadgroup SRAM = 2x occupancy on 32 KiB M2 Pro cores):
;;;     1. `kont_msl_ptq1_amx_8x64_k64_f32`         (11.5 KiB = 11776 B, B in [5..8])
;;;     2. `kont_msl_ptq1_amx_8x64_k64_multi3_f32`  (11.5 KiB = 11776 B, Fused Multi3)
;;;     3. `kont_msl_ptq1_amx_16x64_k64_f32`        (12.5 KiB = 12800 B, B in [9..16])
;;;     4. `kont_msl_ptq1_amx_32x64_k64_f32`        (14.5 KiB = 14848 B, B >= 17)
;;;     5. `kont_msl_ptq1_amx_swiglu_16x64_k64_f32` (12.5 KiB = 12800 B, B in [9..16])
;;;     6. `kont_msl_ptq1_amx_swiglu_32x64_k64_f32` (14.5 KiB = 14848 B, B >= 17)
;;;
;;;   Formally verified in:
;;;     - `dev/proofs/lean/Ptq1K64PreTransAndCoalescedSpecSafety.lean` (8/8 theorems, 0 sorry)
;;;     - `dev/proofs/quint/ptq1-k64-pretrans-coalesced-spec/` (6/6 mutants + Apalache NoError)
;;;
;;;   Strictly FastCommodity-only (`fastMathEnabled = YES`), fail-closed forbidden
;;;   under `Audit0ULP` by `kont_dag_metal_ptq1_amx_allowed`.
;;;
;;; Compiled AOT Actor-Fanout shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast)

(export +ptq1-s20-tglut-helpers-cst+
        +ptq1-s20-gemm-8x64-core-cst+
        stage-msl-ptq1-s20-amx-8x64
        stage-msl-ptq1-s20-amx-8x64-multi3
        stage-msl-ptq1-s20-amx-16x64
        stage-msl-ptq1-s20-amx-32x64
        stage-msl-ptq1-s20-swiglu-16x64
        stage-msl-ptq1-s20-swiglu-32x64
        stage-msl-ptq1-s20-pretrans-suite)

(def +s20-max-sram-bytes+ 14848) ;; 14.5 KiB = 2x occupancy ceiling on 32 KiB Apple8 cores

(def (%s20-sym prefix i j)
  (string->symbol (string-append prefix (number->string i) (number->string j))))

(def (%s20-id prefix i j)
  (c-ident (%s20-sym prefix i j)))

(def (%s20-iota n)
  (let lp ((i (fx- n 1)) (acc '()))
    (if (fx< i 0) acc (lp (fx- i 1) (cons i acc)))))

(def (%s20-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

(def (%s20-check-k! (who : :string) (k-dim : :fixnum))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error (string-append who " requires K multiple of 128") k-dim)))

;;; =========================================================================
;;; 1. Shared TG-LUT Initializer & K64-Split Pre-Transposed Unpack Helpers
;;; =========================================================================

(def +ptq1-s20-tglut-helpers-cst+
  (list
    ;; Exact PTQ1_0 5-trit/byte LUT initializer in on-core SRAM (2.5 KiB, matches host LUT bit-for-bit).
    (gpu-dsl-inline #f void s20_init_tglut
      ((uint tid) ((threadgroup half4*) lut4) ((threadgroup half*) lut1))
      (for (decl uint i tid) (< i 256) (+= i 128)
        (decl half t0 (call half (- (call int (shr (* (bit-and (* i 1)  255) 3) 8)) (int 1))))
        (decl half t1 (call half (- (call int (shr (* (bit-and (* i 3)  255) 3) 8)) (int 1))))
        (decl half t2 (call half (- (call int (shr (* (bit-and (* i 9)  255) 3) 8)) (int 1))))
        (decl half t3 (call half (- (call int (shr (* (bit-and (* i 27) 255) 3) 8)) (int 1))))
        (decl half t4 (call half (- (call int (shr (* (bit-and (* i 81) 255) 3) 8)) (int 1))))
        (set! (ref lut4 i) (call half4 t0 t1 t2 t3))
        (set! (ref lut1 i) t4))
      (tg-barrier))

    ;; Unpack Half 0 (k=0..63) of row `wn` into pre-transposed sW[64][64] (2 threads/row).
    (gpu-dsl-inline #f void s20_unpack_k64_half0
      (((device const uchar*) bp) (half d) ((threadgroup half*) sW)
       (uint wn) (uint wt) ((threadgroup const half4*) lut4) ((thread uint2&) saved_q))
      (decl uint2 q (deref-cast (device const uint2*) (+ bp (* wt 8))))
      (set! saved_q q)
      (decl uint w0 (field q x))
      (decl uint w1 (field q y))
      (decl uint base (* wt 8))
      (unroll-for j 4
        (decl half4 t (* (ref lut4 (bit-and (shr w0 (* j 8)) 255)) d))
        (set! (ref sW (+ (* (+  0 base j) 64) wn)) (field t x))
        (set! (ref sW (+ (* (+ 16 base j) 64) wn)) (field t y))
        (set! (ref sW (+ (* (+ 32 base j) 64) wn)) (field t z))
        (set! (ref sW (+ (* (+ 48 base j) 64) wn)) (field t w)))
      (unroll-for j 4
        (decl half4 t (* (ref lut4 (bit-and (shr w1 (* j 8)) 255)) d))
        (set! (ref sW (+ (* (+  4 base j) 64) wn)) (field t x))
        (set! (ref sW (+ (* (+ 20 base j) 64) wn)) (field t y))
        (set! (ref sW (+ (* (+ 36 base j) 64) wn)) (field t z))
        (set! (ref sW (+ (* (+ 52 base j) 64) wn)) (field t w))))

    ;; Unpack Half 1 (k=64..127 -> local 0..63) reusing `saved_q` from registers (zero re-read of bytes 0..15).
    (gpu-dsl-inline #f void s20_unpack_k64_half1
      (((device const uchar*) bp) (half d) ((threadgroup half*) sW)
       (uint wn) (uint wt) ((threadgroup const half4*) lut4) ((threadgroup const half*) lut1) (uint2 saved_q))
      (decl uint w0 (field saved_q x))
      (decl uint w1 (field saved_q y))
      (decl uint base (* wt 8))
      (unroll-for j 4
        (set! (ref sW (+ (* (+ 0 base j) 64) wn)) (* (ref lut1 (bit-and (shr w0 (* j 8)) 255)) d)))
      (unroll-for j 4
        (set! (ref sW (+ (* (+ 4 base j) 64) wn)) (* (ref lut1 (bit-and (shr w1 (* j 8)) 255)) d)))
      (decl uint q2 (deref-cast (device const uint*) (+ bp 16 (* wt 4))))
      (decl uint b2 (* wt 4))
      (unroll-for j 4
        (decl uint by (bit-and (shr q2 (* j 8)) 255))
        (decl half4 t (* (ref lut4 by) d))
        (set! (ref sW (+ (* (+ 16 b2 j) 64) wn)) (field t x))
        (set! (ref sW (+ (* (+ 24 b2 j) 64) wn)) (field t y))
        (set! (ref sW (+ (* (+ 32 b2 j) 64) wn)) (field t z))
        (set! (ref sW (+ (* (+ 40 b2 j) 64) wn)) (field t w))
        (set! (ref sW (+ (* (+ 48 b2 j) 64) wn)) (* (ref lut1 by) d)))
      (decl half4 t3 (* (ref lut4 (ref bp (+ 24 wt))) d))
      (set! (ref sW (+ (* (+ 56 wt) 64) wn)) (field t3 x))
      (set! (ref sW (+ (* (+ 58 wt) 64) wn)) (field t3 y))
      (set! (ref sW (+ (* (+ 60 wt) 64) wn)) (field t3 z))
      (set! (ref sW (+ (* (+ 62 wt) 64) wn)) (field t3 w)))))

;;; =========================================================================
;;; 2. Shared 8x64 K64-Split TG-LUT AMX Core (Single GEMM & Fused Multi3)
;;; =========================================================================

(def (%s20-8x64-mma-loop-stmts) => :list
  (gpu-dsl-stmts #f
    (pragma-unroll)
    (for (decl uint kk 0) (< kk 64) (+= kk 8)
      (decl simdgroup_half8x8 ma)
      (decl simdgroup_half8x8 mb0)
      (decl simdgroup_half8x8 mb1)
      (call-stmt simdgroup_load ma  (+ sA kk) (ul 64))
      (call-stmt simdgroup_load mb0 (+ sW (* kk 64) (* sg 16) 0) (ul 64))
      (call-stmt simdgroup_load mb1 (+ sW (* kk 64) (* sg 16) 8) (ul 64))
      (call-stmt simdgroup_multiply_accumulate acc0 ma mb0 acc0)
      (call-stmt simdgroup_multiply_accumulate acc1 ma mb1 acc1))))

(def +ptq1-s20-gemm-8x64-core-cst+
  (gpu-dsl-inline #f void s20_gemm_8x64_core
    (((device const float*) Af) ((device const uchar*) W) ((device float*) C)
     (uint B) (uint N) (uint K) (uint nb) (uint b0) (uint n0)
     (uint tid) (uint sg)
     ((threadgroup half4*) lut4) ((threadgroup half*) lut1)
     ((threadgroup half*) sA) ((threadgroup half*) sW))
    (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
    (const-decl uint wn (shr tid 1))
    (const-decl uint wt (bit-and tid 1))
    (const-decl uint ar (shr tid 4))
    (const-decl uint ac (* (bit-and tid 15) 4))
    (const-decl bool valid_a (< (+ b0 ar) B))
    (const-decl bool valid_w (< (+ n0 wn) N))
    (decl (device const uchar*) wr (+ W (* (call ulong (call min (+ n0 wn) (- N 1))) row_bytes)))
    (decl (device const float*) arow (+ Af (* (call ulong (call min (+ b0 ar) (- B 1))) (call ulong K))))
    (decl simdgroup_float8x8 acc0 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (decl simdgroup_float8x8 acc1 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
    (for (decl uint ib 0) (< ib nb) (++ ib)
      (const-decl uint k0 (shl ib 7))
      (decl (device const uchar*) bp (+ wr (* (call ulong ib) (ul 28))))
      (decl half d (?: valid_w (deref-cast (device const half*) (+ bp 26)) (half 0.0)))
      (decl uint2 saved_q (call uint2 0))

      ;; Half 0 (k = 0..63)
      (set! (deref-cast (threadgroup half4*) (addr (ref sA (+ (* ar 64) ac))))
            (?: valid_a
                (call half4 (deref-cast (device const float4*) (+ arow k0 ac)))
                (call half4 (half 0.0))))
      (if valid_w
        ((call-stmt s20_unpack_k64_half0 bp d sW wn wt lut4 saved_q))
        ((for (decl uint k (* wt 32)) (< k (* (+ wt 1) 32)) (++ k)
           (set! (ref sW (+ (* k 64) wn)) (half 0.0)))))
      (tg-barrier)
      ,@(%s20-8x64-mma-loop-stmts)
      (tg-barrier)

      ;; Half 1 (k = 64..127 -> local 0..63, reuses `saved_q` in registers)
      (set! (deref-cast (threadgroup half4*) (addr (ref sA (+ (* ar 64) ac))))
            (?: valid_a
                (call half4 (deref-cast (device const float4*) (+ arow k0 64 ac)))
                (call half4 (half 0.0))))
      (if valid_w
        ((call-stmt s20_unpack_k64_half1 bp d sW wn wt lut4 lut1 saved_q))
        ((for (decl uint k (* wt 32)) (< k (* (+ wt 1) 32)) (++ k)
           (set! (ref sW (+ (* k 64) wn)) (half 0.0)))))
      (tg-barrier)
      ,@(%s20-8x64-mma-loop-stmts)
      (tg-barrier))

    (if (and (<= (+ b0 8) B) (<= (+ n0 64) N))
      ((call-stmt simdgroup_store acc0 (+ C (* (call ulong b0) (call ulong N)) (call ulong (+ n0 (* sg 16) 0))) (call ulong N))
       (call-stmt simdgroup_store acc1 (+ C (* (call ulong b0) (call ulong N)) (call ulong (+ n0 (* sg 16) 8))) (call ulong N)))
      ((decl (threadgroup float*) sOut (cast (threadgroup float*) sW))
       (call-stmt simdgroup_store acc0 (+ sOut (* sg 16) 0) (ul 64))
       (call-stmt simdgroup_store acc1 (+ sOut (* sg 16) 8) (ul 64))
       (tg-barrier)
       (for (decl uint idx tid) (< idx (* 8 64)) (+= idx 128)
         (decl uint r (shr idx 6))
         (decl uint c (bit-and idx 63))
         (when (and (< (+ b0 r) B) (< (+ n0 c) N))
           (set! (ref C (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                 (ref sOut idx))))))))

;;; =========================================================================
;;; 3. Kernels 1 & 2: 8x64 Single GEMM & Fused Multi3 (11.5 KiB = 2x occ)
;;; =========================================================================

(def (stage-msl-ptq1-s20-amx-8x64 (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (%s20-check-k! "stage-msl-ptq1-s20-amx-8x64" k-dim)
  (let* ((fn-name "kont_msl_ptq1_amx_8x64_k64_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (include <metal_simdgroup_matrix>)
             (using metal)
             (struct Ptq1S20Params (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h))
             ,@+ptq1-s20-tglut-helpers-cst+
             ,+ptq1-s20-gemm-8x64-core-cst+
             (kernel ,fn-name
               (((device const float*)     Af (buffer 0))
                ((device const uchar*)     W  (buffer 1))
                ((device float*)           C  (buffer 2))
                ((constant Ptq1S20Params&) p  (buffer 3))
                (uint3 tgid threadgroup_position_in_grid)
                (uint  tid  thread_index_in_threadgroup)
                (uint  sg   simdgroup_index_in_threadgroup))
               (const-decl uint b0 (* (field tgid y) 8))
               (const-decl uint n0 (* (field tgid x) 64))
               (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
               (tg-array half4 lut4 256)
               (tg-array half  lut1 256)
               (call-stmt s20_init_tglut tid lut4 lut1)
               (tg-array2 half sA 8 64)
               (tg-array2 half sW 64 64)
               (call-stmt s20_gemm_8x64_core
                 Af W C (field p B) (field p N) (field p K) (field p nb)
                 b0 n0 tid sg lut4 lut1 (addr (ref2 sA 0 0)) (addr (ref2 sW 0 0)))))))
    (%s20-gpu->msl
      (finalize-staged-gpu-kernel 'apple8-m2pro "ptq1_s20_amx_8x64" fn-name k-dim cst #t +s20-max-sram-bytes+))))

(def (stage-msl-ptq1-s20-amx-8x64-multi3 (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (%s20-check-k! "stage-msl-ptq1-s20-amx-8x64-multi3" k-dim)
  (let* ((fn-name "kont_msl_ptq1_amx_8x64_k64_multi3_f32")
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (include <metal_simdgroup_matrix>)
             (using metal)
             (struct Ptq1S20Multi3Params
               (uint B) (uint K) (uint nb)
               (uint N0) (uint N1) (uint N2)
               (uint n_outs) (uint _pad))
             ,@+ptq1-s20-tglut-helpers-cst+
             ,+ptq1-s20-gemm-8x64-core-cst+
             (kernel ,fn-name
               (((device const float*)           Af (buffer 0))
                ((device const uchar*)           W0 (buffer 1))
                ((device const uchar*)           W1 (buffer 2))
                ((device const uchar*)           W2 (buffer 3))
                ((device float*)                 C0 (buffer 4))
                ((device float*)                 C1 (buffer 5))
                ((device float*)                 C2 (buffer 6))
                ((constant Ptq1S20Multi3Params&) p  (buffer 7))
                (uint3 tgid threadgroup_position_in_grid)
                (uint  tid  thread_index_in_threadgroup)
                (uint  sg   simdgroup_index_in_threadgroup))
               (const-decl uint b0 (* (field tgid y) 8))
               (when (>= b0 (field p B)) (return))
               (const-decl uint tg0 (shr (+ (field p N0) 63) 6))
               (const-decl uint tg1 (shr (+ (field p N1) 63) 6))
               (decl uint n0 0)
               (decl uint N (field p N0))
               (decl (device const uchar*) W W0)
               (decl (device float*) C C0)
               (if (< (field tgid x) tg0)
                 ((set! n0 (* (field tgid x) 64)))
                 ((if (< (field tgid x) (+ tg0 tg1))
                    ((set! n0 (* (- (field tgid x) tg0) 64))
                     (set! N (field p N1))
                     (set! W W1)
                     (set! C C1))
                    ((if (>= (field p n_outs) 3)
                       ((set! n0 (* (- (- (field tgid x) tg0) tg1) 64))
                        (set! N (field p N2))
                        (set! W W2)
                        (set! C C2))
                       ((return)))))))
               (when (>= n0 N) (return))
               (tg-array half4 lut4 256)
               (tg-array half  lut1 256)
               (call-stmt s20_init_tglut tid lut4 lut1)
               (tg-array2 half sA 8 64)
               (tg-array2 half sW 64 64)
               (call-stmt s20_gemm_8x64_core
                 Af W C (field p B) N (field p K) (field p nb)
                 b0 n0 tid sg lut4 lut1 (addr (ref2 sA 0 0)) (addr (ref2 sW 0 0)))))))
    (%s20-gpu->msl
      (finalize-staged-gpu-kernel 'apple8-m2pro "ptq1_s20_amx_8x64_multi3" fn-name k-dim cst #t +s20-max-sram-bytes+))))

;;; =========================================================================
;;; 4. Shared Combinators for Parametric 16x64 / 32x64 GEMM & SwiGLU Kernels
;;; =========================================================================

(def (%s20-acc-decls (pfx : :string) (m-tiles : :fixnum)) => :list
  (c-flatten-stmts
    (map (lambda (i)
           (map (lambda (j)
                  (let ((nm (%s20-sym pfx i j)))
                    (gpu-dsl-stmt #f
                      (decl simdgroup_float8x8 ,nm
                            (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))))
                '(0 1 2 3)))
         (%s20-iota m-tiles))))

(def (%s20-stage-a-half-stmts (ap-sym : :symbol) (k-off : :fixnum) (h4-cnt : :fixnum) (decl-dp? : :boolean)) => :list
  (let* ((ap-id (c-ident ap-sym))
        (src-expr (if (fx= k-off 0)
                    (gpu-dsl-expr #f (+ arow k0 ac))
                    (gpu-dsl-expr #f (+ arow k0 (u ,k-off) ac))))
        (dp-decl (if decl-dp?
                   (gpu-dsl-stmts #f (decl (threadgroup half4*) dp (cast (threadgroup half4*) (addr (ref2 sA ar ac)))))
                   '()))
        (valid-sets (map (lambda (q)
                           (gpu-dsl-stmt #f (set! (ref dp (u ,q)) (call half4 (ref ,ap-id (u ,q))))))
                         (%s20-iota h4-cnt)))
        (zero-sets  (map (lambda (q)
                           (gpu-dsl-stmt #f (set! (ref dp (u ,q)) (call half4 (half 0.0)))))
                         (%s20-iota h4-cnt))))
    (gpu-dsl-stmts #f
      (decl (device const float4*) ,ap-sym (cast (device const float4*) ,src-expr))
      ,@dp-decl
      (if valid_a
        (,@valid-sets)
        (,@zero-sets)))))

(def (%s20-unpack-w-stmts (half1? : :boolean) (bp-sym : :symbol) (d-sym : :symbol) (q-sym : :symbol)) => :list
  (let ((bp-id (c-ident bp-sym))
        (d-id  (c-ident d-sym))
        (q-id  (c-ident q-sym)))
    (if half1?
      (gpu-dsl-stmts #f
        (if valid_w
          ((call-stmt s20_unpack_k64_half1 ,bp-id ,d-id (addr (ref2 sW 0 0)) wn wt lut4 lut1 ,q-id))
          ((for (decl uint k (* wt 32)) (< k (* (+ wt 1) 32)) (++ k)
             (set! (ref2 sW k wn) (half 0.0))))))
      (gpu-dsl-stmts #f
        (if valid_w
          ((call-stmt s20_unpack_k64_half0 ,bp-id ,d-id (addr (ref2 sW 0 0)) wn wt lut4 ,q-id))
          ((for (decl uint k (* wt 32)) (< k (* (+ wt 1) 32)) (++ k)
             (set! (ref2 sW k wn) (half 0.0)))))))))

(def (%s20-mma-loop-stmts (acc-pfx : :string) (m-tiles : :fixnum) (sm-sym : :symbol) (sn-sym : :symbol)) => :list
  (let* ((sm-id (c-ident sm-sym))
         (sn-id (c-ident sn-sym))
         (ma-decls (map (lambda (i)
                          (let ((ma-nm (%s20-sym "ma" i 0)))
                            (gpu-dsl-stmt #f (decl simdgroup_half8x8 ,ma-nm))))
                        (%s20-iota m-tiles)))
         (ma-loads (map (lambda (i)
                          (let ((ma-id (%s20-id "ma" i 0))
                                (row-e (if (fx= i 0)
                                         (if (fx= m-tiles 1) sm-id (gpu-dsl-expr #f (+ ,sm-id 0)))
                                         (gpu-dsl-expr #f (+ ,sm-id (u ,(fx* i 8)))))))
                            (gpu-dsl-stmt #f (call-stmt simdgroup_load ,ma-id (addr (ref2 sA ,row-e kk)) (ul 64)))))
                        (%s20-iota m-tiles)))
         (mma-ops  (c-flatten-stmts
                     (map (lambda (i)
                            (let ((ma-id (%s20-id "ma" i 0)))
                              (map (lambda (j)
                                     (let ((acc-id (%s20-id acc-pfx i j))
                                           (mb-id  (%s20-id "mb" 0 j)))
                                       (gpu-dsl-stmt #f
                                         (call-stmt simdgroup_multiply_accumulate ,acc-id ,ma-id ,mb-id ,acc-id))))
                                   '(0 1 2 3))))
                          (%s20-iota m-tiles)))))
    (gpu-dsl-stmts #f
      (pragma-unroll)
      (for (decl uint kk 0) (< kk 64) (+= kk 8)
        ,@ma-decls
        (decl simdgroup_half8x8 mb00)
        (decl simdgroup_half8x8 mb01)
        (decl simdgroup_half8x8 mb02)
        (decl simdgroup_half8x8 mb03)
        ,@ma-loads
        (call-stmt simdgroup_load mb00 (addr (ref2 sW kk (+ ,sn-id  0))) (ul 64))
        (call-stmt simdgroup_load mb01 (addr (ref2 sW kk (+ ,sn-id  8))) (ul 64))
        (call-stmt simdgroup_load mb02 (addr (ref2 sW kk (+ ,sn-id 16))) (ul 64))
        (call-stmt simdgroup_load mb03 (addr (ref2 sW kk (+ ,sn-id 24))) (ul 64))
        ,@mma-ops))))

;;; =========================================================================
;;; 5. Kernels 3 & 4: Parametric 16x64 & 32x64 K64-Split TG-LUT AMX GEMM
;;; =========================================================================

(def (%stage-msl-ptq1-s20-amx-gemm (bm : :fixnum) (k-dim : :fixnum)) => staged-msl-kernel
  (unless (memv bm '(16 32))
    (error "%stage-msl-ptq1-s20-amx-gemm requires bm in {16, 32}" bm))
  (let* ((is-32?    (fx= bm 32))
         (m-tiles   (if is-32? 2 1))
         (ar-shift  (if is-32? 2 3))
         (ac-mask   (if is-32? 3 7))
         (ac-stride (if is-32? 16 8))
         (h4-cnt    (fxquotient ac-stride 4))
         (sm-stride (if is-32? 16 8))
         (op-str    (if is-32? "ptq1_s20_amx_32x64" "ptq1_s20_amx_16x64"))
         (fn-name   (if is-32? "kont_msl_ptq1_amx_32x64_k64_f32" "kont_msl_ptq1_amx_16x64_k64_f32"))
         (fast-stores
           (c-flatten-stmts
             (map (lambda (i)
                    (map (lambda (j)
                           (let ((acc-id (%s20-id "acc" i j))
                                 (row-e  (if (and (not is-32?) (fx= i 0))
                                           (gpu-dsl-expr #f (+ b0 sm))
                                           (gpu-dsl-expr #f (+ b0 sm (u ,(fx* i 8)))))))
                             (gpu-dsl-stmt #f
                               (call-stmt simdgroup_store ,acc-id
                                 (+ C (* (call ulong ,row-e) (call ulong (field p N)))
                                      (call ulong (+ n0 sn (u ,(fx* j 8)))))
                                 (call ulong (field p N))))))
                         '(0 1 2 3)))
                  (%s20-iota m-tiles))))
         (tail-stores
           (c-flatten-stmts
             (map (lambda (i)
                    (map (lambda (j)
                           (let ((acc-id (%s20-id "acc" i j))
                                 (row-e  (if (and (not is-32?) (fx= i 0))
                                           (gpu-dsl-expr #f sm)
                                           (gpu-dsl-expr #f (+ sm (u ,(fx* i 8)))))))
                             (gpu-dsl-stmt #f
                               (call-stmt simdgroup_store ,acc-id
                                 (+ sOut (* ,row-e 64) (+ sn (u ,(fx* j 8))))
                                 (ul 64)))))
                         '(0 1 2 3)))
                  (%s20-iota m-tiles))))
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (include <metal_simdgroup_matrix>)
             (using metal)
             (struct Ptq1S20Params (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h))
             ,@+ptq1-s20-tglut-helpers-cst+
             (kernel ,fn-name
               (((device const float*)     Af (buffer 0))
                ((device const uchar*)     W  (buffer 1))
                ((device float*)           C  (buffer 2))
                ((constant Ptq1S20Params&) p  (buffer 3))
                (uint3 tgid threadgroup_position_in_grid)
                (uint  tid  thread_index_in_threadgroup)
                (uint  sg   simdgroup_index_in_threadgroup))
               (const-decl uint b0 (* (field tgid y) (u ,bm)))
               (const-decl uint n0 (* (field tgid x) 64))
               (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
               (tg-array half4 lut4 256)
               (tg-array half  lut1 256)
               (call-stmt s20_init_tglut tid lut4 lut1)
               (tg-array2 half sA ,bm 64)
               (tg-array2 half sW 64 64)
               (const-decl uint nb (field p nb))
               (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
               (const-decl uint wn (shr tid 1))
               (const-decl uint wt (bit-and tid 1))
               (const-decl uint ar (shr tid (u ,ar-shift)))
               (const-decl uint ac (* (bit-and tid (u ,ac-mask)) (u ,ac-stride)))
               (const-decl bool valid_a (< (+ b0 ar) (field p B)))
               (const-decl bool valid_w (< (+ n0 wn) (field p N)))
               (decl (device const uchar*) wr (+ W (* (call ulong (call min (+ n0 wn) (- (field p N) 1))) row_bytes)))
               (decl (device const float*) arow (+ Af (* (call ulong (call min (+ b0 ar) (- (field p B) 1))) (call ulong (field p K)))))
               (const-decl uint sm (* (shr sg 1) (u ,sm-stride)))
               (const-decl uint sn (* (bit-and sg 1) 32))
               ,@(%s20-acc-decls "acc" m-tiles)
               (for (decl uint ib 0) (< ib nb) (++ ib)
                 (const-decl uint k0 (shl ib 7))
                 (decl (device const uchar*) bp (+ wr (* (call ulong ib) (ul 28))))
                 (decl half d (?: valid_w (deref-cast (device const half*) (+ bp 26)) (half 0.0)))
                 (decl uint2 saved_q (call uint2 0))

                 ,@(%s20-stage-a-half-stmts 'ap0 0 h4-cnt #t)
                 ,@(%s20-unpack-w-stmts #f 'bp 'd 'saved_q)
                 (tg-barrier)
                 ,@(%s20-mma-loop-stmts "acc" m-tiles 'sm 'sn)
                 (tg-barrier)

                 ,@(%s20-stage-a-half-stmts 'ap1 64 h4-cnt #f)
                 ,@(%s20-unpack-w-stmts #t 'bp 'd 'saved_q)
                 (tg-barrier)
                 ,@(%s20-mma-loop-stmts "acc" m-tiles 'sm 'sn)
                 (tg-barrier))

               (if (and (<= (+ b0 (u ,bm)) (field p B)) (<= (+ n0 64) (field p N)))
                 (,@fast-stores)
                 ((decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sW 0 0))))
                  ,@tail-stores
                  (tg-barrier)
                  (for (decl uint idx tid) (< idx (u ,(fx* bm 64))) (+= idx 128)
                    (decl uint r (shr idx 6))
                    (decl uint c (bit-and idx 63))
                    (when (and (< (+ b0 r) (field p B)) (< (+ n0 c) (field p N)))
                      (set! (ref C (+ (* (call ulong (+ b0 r)) (call ulong (field p N))) (call ulong (+ n0 c))))
                            (ref sOut idx))))))))))
    (%s20-gpu->msl
      (finalize-staged-gpu-kernel 'apple8-m2pro op-str fn-name k-dim cst #t +s20-max-sram-bytes+))))

(def (stage-msl-ptq1-s20-amx-16x64 (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (%s20-check-k! "stage-msl-ptq1-s20-amx-16x64" k-dim)
  (%stage-msl-ptq1-s20-amx-gemm 16 k-dim))

(def (stage-msl-ptq1-s20-amx-32x64 (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (%s20-check-k! "stage-msl-ptq1-s20-amx-32x64" k-dim)
  (%stage-msl-ptq1-s20-amx-gemm 32 k-dim))

;;; =========================================================================
;;; 6. Kernels 5 & 6: Parametric 16x64 & 32x64 Shared-sW Fused SwiGLU (+UpBias)
;;; =========================================================================

(def (%stage-msl-ptq1-s20-swiglu (bm : :fixnum) (k-dim : :fixnum)) => staged-msl-kernel
  (unless (memv bm '(16 32))
    (error "%stage-msl-ptq1-s20-swiglu requires bm in {16, 32}" bm))
  (let* ((is-32?    (fx= bm 32))
         (m-tiles   (if is-32? 2 1))
         (ar-shift  (if is-32? 2 3))
         (ac-mask   (if is-32? 3 7))
         (ac-stride (if is-32? 16 8))
         (h4-cnt    (fxquotient ac-stride 4))
         (sm-stride (if is-32? 16 8))
         (op-str    (if is-32? "ptq1_s20_swiglu_32x64" "ptq1_s20_swiglu_16x64"))
         (fn-name   (if is-32? "kont_msl_ptq1_amx_swiglu_32x64_k64_f32" "kont_msl_ptq1_amx_swiglu_16x64_k64_f32"))
         (epilogue-stmts
           (if is-32?
             (let ((half-stores
                     (c-flatten-stmts
                       (map (lambda (i)
                              (map (lambda (j)
                                     (let ((ag-id (%s20-id "ag" i j))
                                           (au-id (%s20-id "au" i j)))
                                       (gpu-dsl-stmts #f
                                         (call-stmt simdgroup_store ,ag-id (+ outG (u ,(fx* i 8 64)) (+ sm_n (u ,(fx* j 8)))) (ul 64))
                                         (call-stmt simdgroup_store ,au-id (+ outU (u ,(fx* i 8 64)) (+ sm_n (u ,(fx* j 8)))) (ul 64)))))
                                   '(0 1 2 3)))
                            '(0 1)))))
               (gpu-dsl-stmts #f
                 (const-decl bool has_ub (!= (field p sc_off_h) (ul 0)))
                 (decl (threadgroup float*) outG (cast (threadgroup float*) (addr (ref2 sW 0 0))))
                 (decl (threadgroup float*) outU (+ outG 1024))
                 (for (decl uint half_m 0) (< half_m 2) (++ half_m)
                   (when (== (shr sg 1) half_m)
                     ,@half-stores)
                   (tg-barrier)
                   (for (decl uint idx tid) (< idx 1024) (+= idx 128)
                     (decl uint r (+ (* half_m 16) (shr idx 6)))
                     (decl uint c (bit-and idx 63))
                     (when (and (< (+ b0 r) (field p B)) (< (+ n0 c) (field p N)))
                       (decl ulong co (+ (* (call ulong (+ b0 r)) (call ulong (field p N))) (call ulong (+ n0 c))))
                       (decl float gv (ref outG idx))
                       (decl float uv (ref outU idx))
                       (when has_ub (+= uv (ref UpBias co)))
                       (set! (ref C co) (* (/ gv (+ 1.0 (call exp (neg gv)))) uv))))
                   (tg-barrier))))
             (let ((out-stores
                     (c-flatten-stmts
                       (map (lambda (j)
                              (let ((ag-id (%s20-id "ag" 0 j))
                                    (au-id (%s20-id "au" 0 j)))
                                (gpu-dsl-stmts #f
                                  (call-stmt simdgroup_store ,ag-id (+ outG (* sm_m 64) sm_n (u ,(fx* j 8))) (ul 64))
                                  (call-stmt simdgroup_store ,au-id (+ outU (* sm_m 64) sm_n (u ,(fx* j 8))) (ul 64)))))
                            '(0 1 2 3)))))
               (gpu-dsl-stmts #f
                 (const-decl bool has_ub (!= (field p sc_off_h) (ul 0)))
                 (decl (threadgroup float*) outG (cast (threadgroup float*) (addr (ref2 sW 0 0))))
                 (decl (threadgroup float*) outU (+ outG 1024))
                 ,@out-stores
                 (tg-barrier)
                 (for (decl uint idx tid) (< idx 1024) (+= idx 128)
                   (decl uint r (shr idx 6))
                   (decl uint c (bit-and idx 63))
                   (when (and (< (+ b0 r) (field p B)) (< (+ n0 c) (field p N)))
                     (decl ulong co (+ (* (call ulong (+ b0 r)) (call ulong (field p N))) (call ulong (+ n0 c))))
                     (decl float gv (ref outG idx))
                     (decl float uv (ref outU idx))
                     (when has_ub (+= uv (ref UpBias co)))
                     (set! (ref C co) (* (/ gv (+ 1.0 (call exp (neg gv)))) uv))))))))
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (include <metal_simdgroup_matrix>)
             (using metal)
             (struct Ptq1S20Params (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h))
             ,@+ptq1-s20-tglut-helpers-cst+
             (kernel ,fn-name
               (((device const float*)     Af     (buffer 0))
                ((device const uchar*)     Wg     (buffer 1))
                ((device const uchar*)     Wu     (buffer 2))
                ((device float*)           C      (buffer 3))
                ((constant Ptq1S20Params&) p      (buffer 4))
                ((device const float*)     UpBias (buffer 5))
                (uint3 tgid threadgroup_position_in_grid)
                (uint  tid  thread_index_in_threadgroup)
                (uint  sg   simdgroup_index_in_threadgroup))
               (const-decl uint b0 (* (field tgid y) (u ,bm)))
               (const-decl uint n0 (* (field tgid x) 64))
               (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
               (tg-array half4 lut4 256)
               (tg-array half  lut1 256)
               (call-stmt s20_init_tglut tid lut4 lut1)
               (tg-array2 half sA ,bm 64)
               ;; 8 KiB shared SRAM reused after K-loop as `float outG[1024]` + `float outU[1024]` (exact 8192 B alias).
               (tg-array2 half sW 64 64)
               (const-decl uint nb (field p nb))
               (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
               (const-decl uint wn (shr tid 1))
               (const-decl uint wt (bit-and tid 1))
               (const-decl uint ar (shr tid (u ,ar-shift)))
               (const-decl uint ac (* (bit-and tid (u ,ac-mask)) (u ,ac-stride)))
               (const-decl bool valid_a (< (+ b0 ar) (field p B)))
               (const-decl bool valid_w (< (+ n0 wn) (field p N)))
               (decl (device const uchar*) wgr (+ Wg (* (call ulong (call min (+ n0 wn) (- (field p N) 1))) row_bytes)))
               (decl (device const uchar*) wur (+ Wu (* (call ulong (call min (+ n0 wn) (- (field p N) 1))) row_bytes)))
               (decl (device const float*) arow (+ Af (* (call ulong (call min (+ b0 ar) (- (field p B) 1))) (call ulong (field p K)))))
               (const-decl uint sm_m (* (shr sg 1) (u ,sm-stride)))
               (const-decl uint sm_n (* (bit-and sg 1) 32))
               ,@(%s20-acc-decls "ag" m-tiles)
               ,@(%s20-acc-decls "au" m-tiles)
               (for (decl uint ib 0) (< ib nb) (++ ib)
                 (const-decl uint k0 (shl ib 7))
                 (decl (device const uchar*) bpg (+ wgr (* (call ulong ib) (ul 28))))
                 (decl (device const uchar*) bpu (+ wur (* (call ulong ib) (ul 28))))
                 (decl half dg (?: valid_w (deref-cast (device const half*) (+ bpg 26)) (half 0.0)))
                 (decl half du (?: valid_w (deref-cast (device const half*) (+ bpu 26)) (half 0.0)))
                 (decl uint2 qg (call uint2 0))
                 (decl uint2 qu (call uint2 0))

                 ;; Half 0: stage A once, compute Gate then Up sharing `sW`
                 ,@(%s20-stage-a-half-stmts 'ap0 0 h4-cnt #t)
                 ,@(%s20-unpack-w-stmts #f 'bpg 'dg 'qg)
                 (tg-barrier)
                 ,@(%s20-mma-loop-stmts "ag" m-tiles 'sm_m 'sm_n)
                 (tg-barrier)
                 ,@(%s20-unpack-w-stmts #f 'bpu 'du 'qu)
                 (tg-barrier)
                 ,@(%s20-mma-loop-stmts "au" m-tiles 'sm_m 'sm_n)
                 (tg-barrier)

                 ;; Half 1: stage A once, compute Gate then Up reusing `qg`/`qu`
                 ,@(%s20-stage-a-half-stmts 'ap1 64 h4-cnt #f)
                 ,@(%s20-unpack-w-stmts #t 'bpg 'dg 'qg)
                 (tg-barrier)
                 ,@(%s20-mma-loop-stmts "ag" m-tiles 'sm_m 'sm_n)
                 (tg-barrier)
                 ,@(%s20-unpack-w-stmts #t 'bpu 'du 'qu)
                 (tg-barrier)
                 ,@(%s20-mma-loop-stmts "au" m-tiles 'sm_m 'sm_n)
                 (tg-barrier))
               ,@epilogue-stmts))))
    (%s20-gpu->msl
      (finalize-staged-gpu-kernel 'apple8-m2pro op-str fn-name k-dim cst #t +s20-max-sram-bytes+))))

(def (stage-msl-ptq1-s20-swiglu-16x64 (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (%s20-check-k! "stage-msl-ptq1-s20-swiglu-16x64" k-dim)
  (%stage-msl-ptq1-s20-swiglu 16 k-dim))

(def (stage-msl-ptq1-s20-swiglu-32x64 (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (%s20-check-k! "stage-msl-ptq1-s20-swiglu-32x64" k-dim)
  (%stage-msl-ptq1-s20-swiglu 32 k-dim))

(def (stage-msl-ptq1-s20-pretrans-suite (k-dim : :fixnum := 5120)) => :list
  (list
    (stage-msl-ptq1-s20-amx-8x64        k-dim)
    (stage-msl-ptq1-s20-amx-8x64-multi3 k-dim)
    (stage-msl-ptq1-s20-amx-16x64       k-dim)
    (stage-msl-ptq1-s20-amx-32x64       k-dim)
    (stage-msl-ptq1-s20-swiglu-16x64    k-dim)
    (stage-msl-ptq1-s20-swiglu-32x64    k-dim)))
