;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; [LEGACY — SUPERSEDED BY `kernel/tile-lang/objects` + 11-KERNEL PARETO `Q4_0_GPU` (54.02)]
;;; Apple-Silicon-only raw `gpu-dsl` Stage XVIII-1 Roofline shader family.
;;; New kernels MUST be authored via portable `:tao3k/kontinuum/kernel/tile-lang/objects`
;;; and the 4 Canonical Algebraic Skeletons (`TiledMmaSkeleton.`,
;;; `RegisterStreamSkeleton.`, `OnlineAttentionSkeleton.`, `ChunkRecurrentSkeleton.`).
;;;
;;; Compile-Time Hygienic GPU-DSL Stage XVIII-1 (ADR-0069) Roofline Kernel Family
;;; (`kernel/tile-pipeline/features/unary-quant-ast/unary-quant-roofline-ast.ss`):
;;;   Migrates ALL 8 hand-written Apple Silicon Raw PTQ1_0 (1.75 bpw, zero `.q2t`)
;;;   Roofline kernels from `csrc/backends/metal/shaders_ptq1_s18_roofline.h` into
;;;   compile-time hygienic `gpu-dsl-unit` / `gpu-dsl-inline` / `gpu-dsl-stmts` CSTs:
;;;     1. 2x-Occupancy CLUT + Staged-sA AMX GEMM (zero per-TG LUT SRAM/barrier):
;;;        - `ptq1_amx_gemm_8x64_clut`  (18 KiB, B in [5..8])
;;;        - `ptq1_amx_gemm_16x32_clut` (12 KiB, 2x occ, B in [9..16])
;;;        - `ptq1_amx_gemm_32x32_clut` (16 KiB, 2x occ, B >= 17)
;;;     2. 2x-Occupancy Direct-A CLUT AMX Fused SwiGLU (+ optional UpBias):
;;;        - `ptq1_amx_swiglu_16x32_clut` (16 KiB, 2x occ, B in [9..16])
;;;        - `ptq1_amx_swiglu_32x32_clut` (16 KiB, 2x occ, B >= 17)
;;;     3. High-BW B=1 TG-LUT NR=4 half2 Microkernels:
;;;        - `ptq1_b1_gemv_nr4`
;;;        - `ptq1_b1_swiglu_nr4` (optional UpBias)
;;;        - `ptq1_b1_multi_nr4`
;;;
;;; Compiled AOT Actor-Fanout shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/cross-backend-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/unary-quant-amx-ast)

(export +ptq1-clut-helpers-cst+
        emit-ptq1-clut-init-cst
        emit-ptq1-clut-unpack-cst
        stage-msl-ptq1-amx-clut-gemm
        stage-msl-ptq1-amx-clut-swiglu
        stage-msl-ptq1-b1-nr4-gemv
        stage-msl-ptq1-b1-nr4-swiglu
        stage-msl-ptq1-b1-nr4-multi
        stage-msl-ptq1-s18-roofline-suite)

(def (%s18-sym prefix n)
  (string->symbol (string-append prefix (number->string n))))

(def (%s18-ident prefix n)
  (c-ident (%s18-sym prefix n)))

(def (%s18-gpu->msl (gk : staged-gpu-kernel)) => staged-msl-kernel
  (using (g gk :- staged-gpu-kernel)
    (make-staged-msl-kernel
      g.op g.fn-name g.dim g.sram-bytes
      g.digest-hex
      (string-append g.fn-name "-" g.digest-hex)
      g.source (list 'c-unit g.ast) #t)))

;;; =========================================================================
;;; 1. Shared Constant-Memory LUT Unpack & B=1 Half2 Dot Helpers (gpu-dsl CST)
;;; =========================================================================

(def +ptq1-clut-helpers-cst+
  (list
    (gpu-dsl-inline #f void s18_unpack_4w_clut
      (((device const uchar*) bp) ((threadgroup half*) dst) (uint wt)
       ((constant half4*) lut4) ((constant half*) lut1))
      (decl half d (deref-cast (device const half*) (+ bp 26)))
      (decl uint q (deref-cast (device const uint*) (+ bp (* wt 4))))
      (decl uint b0 (bit-and q 255))
      (decl uint b1 (bit-and (shr q 8) 255))
      (decl uint b2 (bit-and (shr q 16) 255))
      (decl uint b3 (shr q 24))
      (decl half4 t0 (* (ref lut4 b0) d))
      (decl half4 t1 (* (ref lut4 b1) d))
      (decl half4 t2 (* (ref lut4 b2) d))
      (decl half4 t3 (* (ref lut4 b3) d))
      (set! (ref (cast (threadgroup half4*) (+ dst  0)) wt) (call half4 (field t0 x) (field t1 x) (field t2 x) (field t3 x)))
      (set! (ref (cast (threadgroup half4*) (+ dst 16)) wt) (call half4 (field t0 y) (field t1 y) (field t2 y) (field t3 y)))
      (set! (ref (cast (threadgroup half4*) (+ dst 32)) wt) (call half4 (field t0 z) (field t1 z) (field t2 z) (field t3 z)))
      (set! (ref (cast (threadgroup half4*) (+ dst 48)) wt) (call half4 (field t0 w) (field t1 w) (field t2 w) (field t3 w)))
      (set! (ref (cast (threadgroup half4*) (+ dst 64)) wt) (* (call half4 (ref lut1 b0) (ref lut1 b1) (ref lut1 b2) (ref lut1 b3)) d))
      (decl ushort q2 (deref-cast (device const ushort*) (+ bp 16 (* wt 2))))
      (decl uint c0 (bit-and (call uint q2) 255))
      (decl uint c1 (shr (call uint q2) 8))
      (decl half4 u0 (* (ref lut4 c0) d))
      (decl half4 u1 (* (ref lut4 c1) d))
      (set! (ref (cast (threadgroup half2*) (+ dst  80)) wt) (call half2 (field u0 x) (field u1 x)))
      (set! (ref (cast (threadgroup half2*) (+ dst  88)) wt) (call half2 (field u0 y) (field u1 y)))
      (set! (ref (cast (threadgroup half2*) (+ dst  96)) wt) (call half2 (field u0 z) (field u1 z)))
      (set! (ref (cast (threadgroup half2*) (+ dst 104)) wt) (call half2 (field u0 w) (field u1 w)))
      (set! (ref (cast (threadgroup half2*) (+ dst 112)) wt) (* (call half2 (ref lut1 c0) (ref lut1 c1)) d))
      (when (< wt 2)
        (decl uint b (call uint (ref bp (+ 24 wt))))
        (decl half4 t (* (ref lut4 b) d))
        (set! (ref dst (+ 120 wt)) (field t x))
        (set! (ref dst (+ 122 wt)) (field t y))
        (set! (ref dst (+ 124 wt)) (field t z))
        (set! (ref dst (+ 126 wt)) (field t w))))))

(def (emit-ptq1-clut-init-cst) => :list '())

(def (emit-ptq1-clut-unpack-cst (wrow-sym : :symbol) (dst-sym : :symbol)) => :list
  (let ((wr (c-ident wrow-sym))
        (ds (c-ident dst-sym)))
    (gpu-dsl-stmts #f
      (call-stmt s18_unpack_4w_clut
                 (+ ,wr (* (call ulong ib) (ul 28)))
                 (addr (ref2 ,ds lr 0)) wt lut4 lut1))))

(def +ptq1-b1-nr4-helpers-cst+
  (append
    (list (car +ptq1-tglut-helpers-cst+))
    (list
      (gpu-dsl-inline #f void s18_load_yb_h2
        (((device const half*) yb) (uint it)
         ((thread half4&) y0a) ((thread half4&) y1a)
         ((thread half4&) y2a) ((thread half4&) yrem))
        (decl (device const half2*) yb2 (cast (device const half2*) yb))
        (decl half2 v0 (ref yb2 it))
        (decl half2 v1 (ref yb2 (+ it 8)))
        (decl half2 v2 (ref yb2 (+ it 16)))
        (decl half2 v3 (ref yb2 (+ it 24)))
        (decl half2 v4 (ref yb2 (+ it 32)))
        (set! y0a  (call half4 (field v0 x) (field v1 x) (field v2 x) (field v3 x)))
        (set! y1a  (call half4 (field v0 y) (field v1 y) (field v2 y) (field v3 y)))
        (set! y2a  (call half4 (ref yb (+ 80 it)) (ref yb (+ 88 it)) (ref yb (+ 96 it)) (ref yb (+ 104 it))))
        (set! yrem (call half4 (field v4 x) (field v4 y) (ref yb (+ 112 it)) (ref yb (+ 120 it)))))
      (gpu-dsl-inline #f float s18_b1_dot_blk
        (((device const uchar*) bp) (uint it) (uint trit_k)
         ((threadgroup const half4*) lut4) ((threadgroup const half*) lut1)
         (half4 y0a) (half4 y1a) (half4 y2a) (half4 yrem))
        (decl ushort q (deref-cast (device const ushort*) (+ bp (* 2 it))))
        (decl uint b0 (bit-and (call uint q) 255))
        (decl uint b1 (shr (call uint q) 8))
        (decl uint b2 (call uint (ref bp (+ 16 it))))
        (decl uint b3 (call uint (ref bp (+ 24 (bit-and it 1)))))
        (decl float d (call float (deref-cast (device const half*) (+ bp 26))))
        (decl half4 a (* (ref lut4 b0) y0a))
        (set! a (fma (ref lut4 b1) y1a a))
        (set! a (fma (ref lut4 b2) y2a a))
        (set! a (fma (call half4 (ref lut1 b0) (ref lut1 b1) (ref lut1 b2) (ref (ref lut4 b3) trit_k)) yrem a))
        (return (* d (call float (+ (+ (field a x) (field a y)) (+ (field a z) (field a w)))))))
      (gpu-dsl-inline #f float s18_b1_dot_sw
        (((threadgroup const uint*) sw) (uint rbase) (uint it) (uint trit_k)
         ((threadgroup const half4*) lut4) ((threadgroup const half*) lut1)
         (half4 y0a) (half4 y1a) (half4 y2a) (half4 yrem))
        (decl uint w01 (ref sw (+ rbase (shr it 1))))
        (decl uint q (?: (!= (bit-and it 1) 0) (shr w01 16) (bit-and w01 65535)))
        (decl uint w2 (ref sw (+ rbase 4 (shr it 2))))
        (decl uint b2 (bit-and (shr w2 (* (bit-and it 3) 8)) 255))
        (decl uint w3 (ref sw (+ rbase 6)))
        (decl uint b3 (?: (!= (bit-and it 1) 0) (bit-and (shr w3 8) 255) (bit-and w3 255)))
        (decl float d (call float (call-t as_type (half) (call ushort (shr w3 16)))))
        (decl uint b0 (bit-and q 255))
        (decl uint b1 (shr q 8))
        (decl half4 a (* (ref lut4 b0) y0a))
        (set! a (fma (ref lut4 b1) y1a a))
        (set! a (fma (ref lut4 b2) y2a a))
        (set! a (fma (call half4 (ref lut1 b0) (ref lut1 b1) (ref lut1 b2) (ref (ref lut4 b3) trit_k)) yrem a))
        (return (* d (call float (+ (+ (field a x) (field a y)) (+ (field a z) (field a w))))))))))

;;; =========================================================================
;;; 2. Parametric 2x-Occupancy CLUT + Staged-sA AMX GEMM (`8x64`, `16x32`, `32x32`)
;;; =========================================================================

(def (stage-msl-ptq1-amx-clut-gemm (tm : :fixnum) (tn : :fixnum) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (unless (or (and (fx= tm 8) (fx= tn 64))
              (and (fx= tm 16) (fx= tn 32))
              (and (fx= tm 32) (fx= tn 32)))
    (error "stage-msl-ptq1-amx-clut-gemm requires (tm,tn) in {(8,64),(16,32),(32,32)}" tm tn))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-msl-ptq1-amx-clut-gemm requires K multiple of 128" k-dim))
  (let* ((is-8x64?  (and (fx= tm 8) (fx= tn 64)))
         (is-32x32? (and (fx= tm 32) (fx= tn 32)))
         (ar-shift  (cond (is-8x64? 4) (is-32x32? 2) (else 3)))
         (ac-mask   (cond (is-8x64? 15) (is-32x32? 3) (else 7)))
         (ac-stride (cond (is-8x64? 8) (is-32x32? 32) (else 16)))
         (h4-cnt    (fxquotient ac-stride 4))
         (tn-shift  (if (fx= tn 64) 6 5))
         (tn-mask   (fx- tn 1))
         (op-str    (string-append "ptq1_amx_gemm_" (number->string tm) "x" (number->string tn) "_clut"))
         (fn-name   (string-append "kont_ast_ptq1_amx_" (number->string tm) "x" (number->string tn)
                                   "_clut_s128_k" (number->string k-dim)))
         (w-decls
           (if is-8x64?
             (gpu-dsl-stmts #f
               (const-decl bool valid_w0 (< (+ n0 wn) (field p N)))
               (const-decl bool valid_w1 (< (+ n0 wn 32) (field p N)))
               (decl (device const uchar*) wr0 (+ W (* (call ulong (call min (+ n0 wn) (- (field p N) 1))) row_bytes)))
               (decl (device const uchar*) wr1 (+ W (* (call ulong (call min (+ n0 wn 32) (- (field p N) 1))) row_bytes))))
             (gpu-dsl-stmts #f
               (const-decl bool valid_w0 (< (+ n0 wn) (field p N)))
               (decl (device const uchar*) wr0 (+ W (* (call ulong (call min (+ n0 wn) (- (field p N) 1))) row_bytes))))))
         (acc-decls
           (if is-32x32?
             (gpu-dsl-stmts #f
               (decl simdgroup_float8x8 acc00 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 acc01 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 acc10 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 acc11 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
             (gpu-dsl-stmts #f
               (decl simdgroup_float8x8 acc00 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 acc01 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))))
         (load-a-stmts
           (gpu-dsl-stmts #f
             (decl (device const half4*) ap (cast (device const half4*) (+ arow k0 ac)))
             (decl (threadgroup half4*) dp (cast (threadgroup half4*) (addr (ref2 sA ar ac))))
             (if valid_a
               ((unroll-for q ,h4-cnt (set! (ref dp q) (ref ap q))))
               ((unroll-for q ,h4-cnt (set! (ref dp q) (call half4 (half 0.0))))))))
         (unpack-w-stmts
           (if is-8x64?
             (gpu-dsl-stmts #f
               (if valid_w0
                 ((call-stmt s18_unpack_4w_clut (+ wr0 (* (call ulong ib) (ul 28))) (addr (ref2 sW wn 0)) wt lut4 lut1))
                 ((for (decl uint c (* wt 32)) (< c (* (+ wt 1) 32)) (++ c) (set! (ref2 sW wn c) (half 0.0)))))
               (if valid_w1
                 ((call-stmt s18_unpack_4w_clut (+ wr1 (* (call ulong ib) (ul 28))) (addr (ref2 sW (+ wn 32) 0)) wt lut4 lut1))
                 ((for (decl uint c (* wt 32)) (< c (* (+ wt 1) 32)) (++ c) (set! (ref2 sW (+ wn 32) c) (half 0.0))))))
             (gpu-dsl-stmts #f
               (if valid_w0
                 ((call-stmt s18_unpack_4w_clut (+ wr0 (* (call ulong ib) (ul 28))) (addr (ref2 sW wn 0)) wt lut4 lut1))
                 ((for (decl uint c (* wt 32)) (< c (* (+ wt 1) 32)) (++ c) (set! (ref2 sW wn c) (half 0.0))))))))
         (mma-body
           (cond
             (is-8x64?
              (gpu-dsl-stmts #f
                (decl simdgroup_half8x8 ma0)
                (decl simdgroup_half8x8 mb0)
                (decl simdgroup_half8x8 mb1)
                (call-stmt simdgroup_load ma0 (addr (ref2 sA 0 kk)) (ul 128))
                (call-stmt simdgroup_load mb0 (addr (ref2 sW (+ (* sg 16) 0) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
                (call-stmt simdgroup_load mb1 (addr (ref2 sW (+ (* sg 16) 8) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
                (call-stmt simdgroup_multiply_accumulate acc00 ma0 mb0 acc00)
                (call-stmt simdgroup_multiply_accumulate acc01 ma0 mb1 acc01)))
             (is-32x32?
              (gpu-dsl-stmts #f
                (decl simdgroup_half8x8 ma0)
                (decl simdgroup_half8x8 ma1)
                (decl simdgroup_half8x8 mb0)
                (decl simdgroup_half8x8 mb1)
                (call-stmt simdgroup_load ma0 (addr (ref2 sA (+ (* sg_m 16) 0) kk)) (ul 128))
                (call-stmt simdgroup_load ma1 (addr (ref2 sA (+ (* sg_m 16) 8) kk)) (ul 128))
                (call-stmt simdgroup_load mb0 (addr (ref2 sW (+ (* sg_n 16) 0) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
                (call-stmt simdgroup_load mb1 (addr (ref2 sW (+ (* sg_n 16) 8) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
                (call-stmt simdgroup_multiply_accumulate acc00 ma0 mb0 acc00)
                (call-stmt simdgroup_multiply_accumulate acc01 ma0 mb1 acc01)
                (call-stmt simdgroup_multiply_accumulate acc10 ma1 mb0 acc10)
                (call-stmt simdgroup_multiply_accumulate acc11 ma1 mb1 acc11)))
             (else
              (gpu-dsl-stmts #f
                (decl simdgroup_half8x8 ma0)
                (decl simdgroup_half8x8 mb0)
                (decl simdgroup_half8x8 mb1)
                (call-stmt simdgroup_load ma0 (addr (ref2 sA (* sg_m 8) kk)) (ul 128))
                (call-stmt simdgroup_load mb0 (addr (ref2 sW (+ (* sg_n 16) 0) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
                (call-stmt simdgroup_load mb1 (addr (ref2 sW (+ (* sg_n 16) 8) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
                (call-stmt simdgroup_multiply_accumulate acc00 ma0 mb0 acc00)
                (call-stmt simdgroup_multiply_accumulate acc01 ma0 mb1 acc01)))))
         (fast-stores
           (cond
             (is-8x64?
              (gpu-dsl-stmts #f
                (call-stmt simdgroup_store acc00 (+ C (* (call ulong b0) (call ulong (field p N))) (call ulong (+ n0 (* sg 16) 0))) (call ulong (field p N)))
                (call-stmt simdgroup_store acc01 (+ C (* (call ulong b0) (call ulong (field p N))) (call ulong (+ n0 (* sg 16) 8))) (call ulong (field p N)))))
             (is-32x32?
              (gpu-dsl-stmts #f
                (call-stmt simdgroup_store acc00 (+ C (* (call ulong (+ b0 (* sg_m 16) 0)) (call ulong (field p N))) (call ulong (+ n0 (* sg_n 16) 0))) (call ulong (field p N)))
                (call-stmt simdgroup_store acc01 (+ C (* (call ulong (+ b0 (* sg_m 16) 0)) (call ulong (field p N))) (call ulong (+ n0 (* sg_n 16) 8))) (call ulong (field p N)))
                (call-stmt simdgroup_store acc10 (+ C (* (call ulong (+ b0 (* sg_m 16) 8)) (call ulong (field p N))) (call ulong (+ n0 (* sg_n 16) 0))) (call ulong (field p N)))
                (call-stmt simdgroup_store acc11 (+ C (* (call ulong (+ b0 (* sg_m 16) 8)) (call ulong (field p N))) (call ulong (+ n0 (* sg_n 16) 8))) (call ulong (field p N)))))
             (else
              (gpu-dsl-stmts #f
                (call-stmt simdgroup_store acc00 (+ C (* (call ulong (+ b0 (* sg_m 8))) (call ulong (field p N))) (call ulong (+ n0 (* sg_n 16) 0))) (call ulong (field p N)))
                (call-stmt simdgroup_store acc01 (+ C (* (call ulong (+ b0 (* sg_m 8))) (call ulong (field p N))) (call ulong (+ n0 (* sg_n 16) 8))) (call ulong (field p N)))))))
         (tail-stores
           (cond
             (is-8x64?
              (gpu-dsl-stmts #f
                (call-stmt simdgroup_store acc00 (+ sOut (* sg 16) 0) (ul 64))
                (call-stmt simdgroup_store acc01 (+ sOut (* sg 16) 8) (ul 64))))
             (is-32x32?
              (gpu-dsl-stmts #f
                (call-stmt simdgroup_store acc00 (+ sOut (* (+ (* sg_m 16) 0) 32) (+ (* sg_n 16) 0)) (ul 32))
                (call-stmt simdgroup_store acc01 (+ sOut (* (+ (* sg_m 16) 0) 32) (+ (* sg_n 16) 8)) (ul 32))
                (call-stmt simdgroup_store acc10 (+ sOut (* (+ (* sg_m 16) 8) 32) (+ (* sg_n 16) 0)) (ul 32))
                (call-stmt simdgroup_store acc11 (+ sOut (* (+ (* sg_m 16) 8) 32) (+ (* sg_n 16) 8)) (ul 32))))
             (else
              (gpu-dsl-stmts #f
                (call-stmt simdgroup_store acc00 (+ sOut (* (* sg_m 8) 32) (+ (* sg_n 16) 0)) (ul 32))
                (call-stmt simdgroup_store acc01 (+ sOut (* (* sg_m 8) 32) (+ (* sg_n 16) 8)) (ul 32))))))
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (include <metal_simdgroup_matrix>)
             (using metal)
             (struct Ptq1S18Params (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h))
             ,@+ptq1-clut-helpers-cst+
             (kernel ,fn-name
               (((device const half*) Ah (buffer 0))
                ((device const uchar*) W (buffer 1))
                ((device float*) C (buffer 2))
                ((constant Ptq1S18Params&) p (buffer 3))
                ((constant half4*) lut4 (buffer 4))
                ((constant half*) lut1 (buffer 5))
                (uint3 tgid threadgroup_position_in_grid)
                (uint tid thread_index_in_threadgroup)
                (uint sg simdgroup_index_in_threadgroup))
               (const-decl uint b0 (* (field tgid y) (u ,tm)))
               (const-decl uint n0 (* (field tgid x) (u ,tn)))
               (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
               (tg-array2 half sA ,tm 128)
               (tg-array2 half sW ,tn 128)
               (const-decl uint nb (field p nb))
               (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
               (const-decl uint sg_m (shr sg 1))
               (const-decl uint sg_n (bit-and sg 1))
               (const-decl uint wn (shr tid 2))
               (const-decl uint wt (bit-and tid 3))
               (const-decl uint ar (shr tid (u ,ar-shift)))
               (const-decl uint ac (* (bit-and tid (u ,ac-mask)) (u ,ac-stride)))
               (const-decl bool valid_a (< (+ b0 ar) (field p B)))
               ,@w-decls
               (decl (device const half*) arow (+ Ah (* (call ulong (call min (+ b0 ar) (- (field p B) 1))) (call ulong (field p K)))))
               ,@acc-decls
               (for (decl uint ib 0) (< ib nb) (++ ib)
                 (const-decl uint k0 (shl ib 7))
                 ,@load-a-stmts
                 ,@unpack-w-stmts
                 (tg-barrier)
                 (pragma-unroll)
                 (for (decl uint kk 0) (< kk 128) (+= kk 8)
                   ,@mma-body)
                 (tg-barrier))
               (if (and (<= (+ b0 (u ,tm)) (field p B)) (<= (+ n0 (u ,tn)) (field p N)))
                 (,@fast-stores)
                 ((decl (threadgroup float*) sOut (cast (threadgroup float*) (addr (ref2 sW 0 0))))
                  ,@tail-stores
                  (tg-barrier)
                  (for (decl uint idx tid) (< idx (u ,(fx* tm tn))) (+= idx 128)
                    (decl uint r (shr idx (u ,tn-shift)))
                    (decl uint c (bit-and idx (u ,tn-mask)))
                    (when (and (< (+ b0 r) (field p B)) (< (+ n0 c) (field p N)))
                      (set! (ref C (+ (* (call ulong (+ b0 r)) (call ulong (field p N))) (call ulong (+ n0 c))))
                            (ref sOut idx))))))))))
    (%s18-gpu->msl (finalize-staged-gpu-kernel 'apple8-m2pro op-str fn-name k-dim cst #t))))

;;; =========================================================================
;;; 3. Parametric 2x-Occupancy 16 KiB Direct-A CLUT AMX SwiGLU (`16x32`, `32x32`)
;;; =========================================================================

(def (stage-msl-ptq1-amx-clut-swiglu (tm : :fixnum) (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (unless (memv tm '(16 32))
    (error "stage-msl-ptq1-amx-clut-swiglu requires tm in {16, 32}" tm))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-msl-ptq1-amx-clut-swiglu requires K multiple of 128" k-dim))
  (let* ((is-32?  (fx= tm 32))
         (half-m  (fxquotient tm 2))
         (op-str  (string-append "ptq1_amx_swiglu_" (number->string tm) "x32_clut"))
         (fn-name (string-append "kont_ast_ptq1_amx_swiglu_" (number->string tm) "x32_clut_s128_k" (number->string k-dim)))
         (acc-decls
           (if is-32?
             (gpu-dsl-stmts #f
               (decl simdgroup_float8x8 ag00 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 ag01 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 ag10 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 ag11 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 au00 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 au01 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 au10 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 au11 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))
             (gpu-dsl-stmts #f
               (decl simdgroup_float8x8 ag00 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 ag01 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 au00 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))
               (decl simdgroup_float8x8 au01 (call-t make_filled_simdgroup_matrix (float 8 8) 0.0)))))
         (mma-body
           (if is-32?
             (gpu-dsl-stmts #f
               (decl simdgroup_half8x8 ma0)
               (decl simdgroup_half8x8 ma1)
               (decl simdgroup_half8x8 mbg0)
               (decl simdgroup_half8x8 mbg1)
               (decl simdgroup_half8x8 mbu0)
               (decl simdgroup_half8x8 mbu1)
               (call-stmt simdgroup_load ma0 (+ Ah (* (call ulong (+ b0 sg_m 0)) (call ulong (field p K))) (call ulong (+ k0 kk))) (call ulong (field p K)))
               (call-stmt simdgroup_load ma1 (+ Ah (* (call ulong (+ b0 sg_m 8)) (call ulong (field p K))) (call ulong (+ k0 kk))) (call ulong (field p K)))
               (call-stmt simdgroup_load mbg0 (addr (ref2 sBg (+ sg_n 0) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
               (call-stmt simdgroup_load mbg1 (addr (ref2 sBg (+ sg_n 8) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
               (call-stmt simdgroup_load mbu0 (addr (ref2 sBu (+ sg_n 0) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
               (call-stmt simdgroup_load mbu1 (addr (ref2 sBu (+ sg_n 8) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
               (call-stmt simdgroup_multiply_accumulate ag00 ma0 mbg0 ag00)
               (call-stmt simdgroup_multiply_accumulate ag01 ma0 mbg1 ag01)
               (call-stmt simdgroup_multiply_accumulate au00 ma0 mbu0 au00)
               (call-stmt simdgroup_multiply_accumulate au01 ma0 mbu1 au01)
               (call-stmt simdgroup_multiply_accumulate ag10 ma1 mbg0 ag10)
               (call-stmt simdgroup_multiply_accumulate ag11 ma1 mbg1 ag11)
               (call-stmt simdgroup_multiply_accumulate au10 ma1 mbu0 au10)
               (call-stmt simdgroup_multiply_accumulate au11 ma1 mbu1 au11))
             (gpu-dsl-stmts #f
               (decl simdgroup_half8x8 ma0)
               (decl simdgroup_half8x8 mbg0)
               (decl simdgroup_half8x8 mbg1)
               (decl simdgroup_half8x8 mbu0)
               (decl simdgroup_half8x8 mbu1)
               (call-stmt simdgroup_load ma0 (+ Ah (* (call ulong (+ b0 sg_m)) (call ulong (field p K))) (call ulong (+ k0 kk))) (call ulong (field p K)))
               (call-stmt simdgroup_load mbg0 (addr (ref2 sBg (+ sg_n 0) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
               (call-stmt simdgroup_load mbg1 (addr (ref2 sBg (+ sg_n 8) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
               (call-stmt simdgroup_load mbu0 (addr (ref2 sBu (+ sg_n 0) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
               (call-stmt simdgroup_load mbu1 (addr (ref2 sBu (+ sg_n 8) kk)) (ul 128) (call ulong2 (int 0) (int 0)) true)
               (call-stmt simdgroup_multiply_accumulate ag00 ma0 mbg0 ag00)
               (call-stmt simdgroup_multiply_accumulate ag01 ma0 mbg1 ag01)
               (call-stmt simdgroup_multiply_accumulate au00 ma0 mbu0 au00)
               (call-stmt simdgroup_multiply_accumulate au01 ma0 mbu1 au01))))
         (out-stores
           (if is-32?
             (gpu-dsl-stmts #f
               (call-stmt simdgroup_store ag00 (+ outG (* (+ sg_m 0) 32) (+ sg_n 0)) (ul 32))
               (call-stmt simdgroup_store ag01 (+ outG (* (+ sg_m 0) 32) (+ sg_n 8)) (ul 32))
               (call-stmt simdgroup_store au00 (+ outU (* (+ sg_m 0) 32) (+ sg_n 0)) (ul 32))
               (call-stmt simdgroup_store au01 (+ outU (* (+ sg_m 0) 32) (+ sg_n 8)) (ul 32))
               (call-stmt simdgroup_store ag10 (+ outG (* (+ sg_m 8) 32) (+ sg_n 0)) (ul 32))
               (call-stmt simdgroup_store ag11 (+ outG (* (+ sg_m 8) 32) (+ sg_n 8)) (ul 32))
               (call-stmt simdgroup_store au10 (+ outU (* (+ sg_m 8) 32) (+ sg_n 0)) (ul 32))
               (call-stmt simdgroup_store au11 (+ outU (* (+ sg_m 8) 32) (+ sg_n 8)) (ul 32)))
             (gpu-dsl-stmts #f
               (call-stmt simdgroup_store ag00 (+ outG (* sg_m 32) (+ sg_n 0)) (ul 32))
               (call-stmt simdgroup_store ag01 (+ outG (* sg_m 32) (+ sg_n 8)) (ul 32))
               (call-stmt simdgroup_store au00 (+ outU (* sg_m 32) (+ sg_n 0)) (ul 32))
               (call-stmt simdgroup_store au01 (+ outU (* sg_m 32) (+ sg_n 8)) (ul 32)))))
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (include <metal_simdgroup_matrix>)
             (using metal)
             (struct Ptq1S18Params (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h))
             ,@+ptq1-clut-helpers-cst+
             (kernel ,fn-name
               (((device const half*) Ah (buffer 0))
                ((device const uchar*) Wg (buffer 1))
                ((device const uchar*) Wu (buffer 2))
                ((device float*) C (buffer 3))
                ((constant Ptq1S18Params&) p (buffer 4))
                ((device const float*) UpBias (buffer 5))
                ((constant half4*) lut4 (buffer 6))
                ((constant half*) lut1 (buffer 7))
                (uint3 tgid threadgroup_position_in_grid)
                (uint tid thread_index_in_threadgroup)
                (uint sgid simdgroup_index_in_threadgroup))
               (const-decl uint b0 (* (field tgid y) (u ,tm)))
               (const-decl uint n0 (* (field tgid x) 32))
               (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
               (tg-array2 half sBg 32 128)
               (tg-array2 half sBu 32 128)
               (const-decl uint nb (field p nb))
               (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
               (const-decl uint lr (shr tid 2))
               (const-decl uint wt (bit-and tid 3))
               (const-decl uint gr (+ n0 lr))
               (const-decl bool valid_r (< gr (field p N)))
               (decl (device const uchar*) wgr (+ Wg (* (call ulong (call min gr (- (field p N) 1))) row_bytes)))
               (decl (device const uchar*) wur (+ Wu (* (call ulong (call min gr (- (field p N) 1))) row_bytes)))
               (const-decl uint sg_m (* (shr sgid 1) (u ,half-m)))
               (const-decl uint sg_n (* (bit-and sgid 1) 16))
               ,@acc-decls
               (for (decl uint ib 0) (< ib nb) (++ ib)
                 (if valid_r
                   ((call-stmt s18_unpack_4w_clut (+ wgr (* (call ulong ib) (ul 28))) (addr (ref2 sBg lr 0)) wt lut4 lut1)
                    (call-stmt s18_unpack_4w_clut (+ wur (* (call ulong ib) (ul 28))) (addr (ref2 sBu lr 0)) wt lut4 lut1))
                   ((for (decl uint c (* wt 32)) (< c (* (+ wt 1) 32)) (++ c)
                      (set! (ref2 sBg lr c) (half 0.0))
                      (set! (ref2 sBu lr c) (half 0.0)))))
                 (tg-barrier)
                 (const-decl uint k0 (shl ib 7))
                 (pragma-unroll)
                 (for (decl uint kk 0) (< kk 128) (+= kk 8)
                   ,@mma-body)
                 (tg-barrier))
               (decl (threadgroup float*) outG (cast (threadgroup float*) (addr (ref2 sBg 0 0))))
               (decl (threadgroup float*) outU (cast (threadgroup float*) (addr (ref2 sBu 0 0))))
               ,@out-stores
               (tg-barrier)
               (const-decl bool has_ub (!= (field p sc_off_h) (ul 0)))
               (for (decl uint idx tid) (< idx (u ,(fx* tm 32))) (+= idx 128)
                 (decl uint r (shr idx 5))
                 (decl uint c (bit-and idx 31))
                 (when (and (< (+ b0 r) (field p B)) (< (+ n0 c) (field p N)))
                   (decl ulong co (+ (* (call ulong (+ b0 r)) (call ulong (field p N))) (call ulong (+ n0 c))))
                   (decl float gv (ref outG idx))
                   (decl float uv (ref outU idx))
                   (when has_ub (set! uv (+ uv (ref UpBias co))))
                   (set! (ref C co) (* (/ gv (+ 1.0 (call exp (neg gv)))) uv))))))))
    (%s18-gpu->msl (finalize-staged-gpu-kernel 'apple8-m2pro op-str fn-name k-dim cst #t))))

;;; =========================================================================
;;; 4. High-BW B=1 TG-LUT NR=4 Half2 Microkernels (GEMV / SwiGLU+UpBias / Multi)
;;; =========================================================================

(def (%ptq1-b1-nr4-wide-loop-stmts row-sym lim-expr)
  (gpu-dsl-stmts #f
    (if (and (== (bit-and nb 3) 0) (== (bit-and (cast ulong W) (ul 15)) (ul 0)))
      ((decl (device const uint4*) W4 (cast (device const uint4*) W))
       (decl (threadgroup uint4*) sw4 (addr (ref2 sW_vec sgid 0)))
       (decl (threadgroup uint*) sw (cast (threadgroup uint*) sw4))
       (const-decl ulong row_u4 (* (call ulong (shr nb 2)) (ul 7)))
       (const-decl uint lr (/ lane 7))
       (const-decl uint lc (- lane (* lr 7)))
       (const-decl uint base_w (* ix 7))
       (for (decl uint ib0 0) (< ib0 nb) (+= ib0 4)
         (when (and (< lane 28) (< (+ ,row-sym lr) ,lim-expr))
           (set! (ref sw4 lane) (ref W4 (+ (* (call ulong (+ ,row-sym lr)) row_u4) (* (call ulong (shr ib0 2)) (ul 7)) lc))))
         (decl half4 y0a) (decl half4 y1a) (decl half4 y2a) (decl half4 yrem)
         (call-stmt s18_load_yb_h2 (+ Ah (* (call ulong (+ ib0 ix)) (ul 128))) it y0a y1a y2a yrem)
         (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
         (unroll-for r 4
           (when (< (+ ,row-sym r) ,lim-expr)
             (+= (ref acc r) (call s18_b1_dot_sw sw (+ (* r 28) base_w) it trit_k lut4 lut1 y0a y1a y2a yrem))))
         (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)))
      ((for (decl uint ib ix) (< ib nb) (+= ib 4)
         (decl half4 y0a) (decl half4 y1a) (decl half4 y2a) (decl half4 yrem)
         (call-stmt s18_load_yb_h2 (+ Ah (* (call ulong ib) (ul 128))) it y0a y1a y2a yrem)
         (decl ulong boff (* (call ulong ib) (ul 28)))
         (unroll-for r 4
           (when (< (+ ,row-sym r) ,lim-expr)
             (+= (ref acc r) (call s18_b1_dot_blk (+ W (* (call ulong (+ ,row-sym r)) row_bytes) boff)
                                   it trit_k lut4 lut1 y0a y1a y2a yrem)))))))))

(def (stage-msl-ptq1-b1-nr4-gemv (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-msl-ptq1-b1-nr4-gemv requires K multiple of 128" k-dim))
  (let* ((fn-name (string-append "kont_ast_ptq1_gemv_b1_tglut_4sg_nr4_k" (number->string k-dim)))
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Ptq1S18Params (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h))
             ,@+ptq1-b1-nr4-helpers-cst+
             (kernel ,fn-name
               (((device const half*) Ah (buffer 0))
                ((device const uchar*) W (buffer 1))
                ((device float*) C (buffer 2))
                ((constant Ptq1S18Params&) p (buffer 3))
                (uint3 tgid threadgroup_position_in_grid)
                (uint tid thread_index_in_threadgroup)
                (uint sgid simdgroup_index_in_threadgroup)
                (uint lane thread_index_in_simdgroup))
               (tg-array half4 lut4 256)
               (tg-array half lut1 256)
               (tg-array2 uint4 sW_vec 4 28)
               (call-stmt x3_ptq1_init_lut tid 128 lut4 lut1)
               (tg-barrier)
               (const-decl uint rb (+ (* (field tgid x) 16) (* sgid 4)))
               (const-decl uint nb (field p nb))
               (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
               (const-decl uint ix (shr lane 3))
               (const-decl uint it (bit-and lane 7))
               (const-decl uint trit_k (shr it 1))
               (array-decl float acc 4)
               (unroll-for r 4 (set! (ref acc r) 0.0))
               ,@(%ptq1-b1-nr4-wide-loop-stmts (gpu-dsl-expr #f rb) (gpu-dsl-expr #f (field p N)))
               (unroll-for r 4
                 (decl float t (call simd_sum (ref acc r)))
                 (when (and (== lane 0) (< (+ rb r) (field p N)))
                   (set! (ref C (+ rb r)) t)))))))
    (%s18-gpu->msl (finalize-staged-gpu-kernel 'apple8-m2pro "ptq1_b1_gemv_nr4" fn-name k-dim cst #f))))

(def (stage-msl-ptq1-b1-nr4-swiglu (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-msl-ptq1-b1-nr4-swiglu requires K multiple of 128" k-dim))
  (let* ((fn-name (string-append "kont_ast_ptq1_fused_swiglu_b1_tglut_4sg_nr4_k" (number->string k-dim)))
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Ptq1S18Params (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h))
             ,@+ptq1-b1-nr4-helpers-cst+
             (kernel ,fn-name
               (((device const half*) Ah (buffer 0))
                ((device const uchar*) Wg (buffer 1))
                ((device const uchar*) Wu (buffer 2))
                ((device float*) C (buffer 3))
                ((constant Ptq1S18Params&) p (buffer 4))
                ((device const float*) UpBias (buffer 5))
                (uint3 tgid threadgroup_position_in_grid)
                (uint tid thread_index_in_threadgroup)
                (uint sgid simdgroup_index_in_threadgroup)
                (uint lane thread_index_in_simdgroup))
               (tg-array half4 lut4 256)
               (tg-array half lut1 256)
               (tg-array2 uint4 sW_vec 4 28)
               (call-stmt x3_ptq1_init_lut tid 128 lut4 lut1)
               (tg-barrier)
               (const-decl uint rb (+ (* (field tgid x) 16) (* sgid 4)))
               (const-decl uint nb (field p nb))
               (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
               (const-decl uint ix (shr lane 3))
               (const-decl uint it (bit-and lane 7))
               (const-decl uint trit_k (shr it 1))
               (array-decl float ag 4)
               (array-decl float au 4)
               (unroll-for r 4 (set! (ref ag r) 0.0) (set! (ref au r) 0.0))
               (if (and (== (bit-and nb 3) 0)
                        (== (bit-and (cast ulong Wg) (ul 15)) (ul 0))
                        (== (bit-and (cast ulong Wu) (ul 15)) (ul 0)))
                 ((decl (device const uint4*) Wg4 (cast (device const uint4*) Wg))
                  (decl (device const uint4*) Wu4 (cast (device const uint4*) Wu))
                  (decl (threadgroup uint4*) sw4 (addr (ref2 sW_vec sgid 0)))
                  (decl (threadgroup uint*) sw (cast (threadgroup uint*) sw4))
                  (const-decl ulong row_u4 (* (call ulong (shr nb 2)) (ul 7)))
                  (const-decl uint lr (/ lane 7))
                  (const-decl uint lc (- lane (* lr 7)))
                  (const-decl uint base_w (* ix 7))
                  (const-decl bool ld_ok (and (< lane 28) (< (+ rb lr) (field p N))))
                  (for (decl uint ib0 0) (< ib0 nb) (+= ib0 4)
                    (decl ulong idx (+ (* (call ulong (+ rb lr)) row_u4) (* (call ulong (shr ib0 2)) (ul 7)) lc))
                    (decl uint4 pg (?: ld_ok (ref Wg4 idx) (call uint4 (u 0))))
                    (decl uint4 pu (?: ld_ok (ref Wu4 idx) (call uint4 (u 0))))
                    (when ld_ok (set! (ref sw4 lane) pg))
                    (decl half4 y0a) (decl half4 y1a) (decl half4 y2a) (decl half4 yrem)
                    (call-stmt s18_load_yb_h2 (+ Ah (* (call ulong (+ ib0 ix)) (ul 128))) it y0a y1a y2a yrem)
                    (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
                    (unroll-for r 4
                      (when (< (+ rb r) (field p N))
                        (+= (ref ag r) (call s18_b1_dot_sw sw (+ (* r 28) base_w) it trit_k lut4 lut1 y0a y1a y2a yrem))))
                    (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
                    (when ld_ok (set! (ref sw4 lane) pu))
                    (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
                    (unroll-for r 4
                      (when (< (+ rb r) (field p N))
                        (+= (ref au r) (call s18_b1_dot_sw sw (+ (* r 28) base_w) it trit_k lut4 lut1 y0a y1a y2a yrem))))
                    (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)))
                 ((for (decl uint ib ix) (< ib nb) (+= ib 4)
                    (decl half4 y0a) (decl half4 y1a) (decl half4 y2a) (decl half4 yrem)
                    (call-stmt s18_load_yb_h2 (+ Ah (* (call ulong ib) (ul 128))) it y0a y1a y2a yrem)
                    (decl ulong boff (* (call ulong ib) (ul 28)))
                    (unroll-for r 4
                      (when (< (+ rb r) (field p N))
                        (decl ulong roff (+ (* (call ulong (+ rb r)) row_bytes) boff))
                        (+= (ref ag r) (call s18_b1_dot_blk (+ Wg roff) it trit_k lut4 lut1 y0a y1a y2a yrem))
                        (+= (ref au r) (call s18_b1_dot_blk (+ Wu roff) it trit_k lut4 lut1 y0a y1a y2a yrem)))))))
               (const-decl bool has_ub (!= (field p sc_off_h) (ul 0)))
               (unroll-for r 4
                 (decl float tg (call simd_sum (ref ag r)))
                 (decl float tu (call simd_sum (ref au r)))
                 (when (and (== lane 0) (< (+ rb r) (field p N)))
                   (when has_ub (set! tu (+ tu (ref UpBias (+ rb r)))))
                   (set! (ref C (+ rb r)) (* (/ tg (+ 1.0 (call exp (neg tg)))) tu))))))))
    (%s18-gpu->msl (finalize-staged-gpu-kernel 'apple8-m2pro "ptq1_b1_swiglu_nr4" fn-name k-dim cst #f))))

(def (stage-msl-ptq1-b1-nr4-multi (k-dim : :fixnum := 5120))
  => staged-msl-kernel
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-msl-ptq1-b1-nr4-multi requires K multiple of 128" k-dim))
  (let* ((fn-name (string-append "kont_ast_ptq1_fused_multi_b1_tglut_4sg_nr4_k" (number->string k-dim)))
         (cst
           (gpu-dsl-unit msl #f
             (include <metal_stdlib>)
             (using metal)
             (struct Ptq1S18MultiParams
               (uint B) (uint K) (uint nb) (uint n_outs)
               (uint n0) (uint n1) (uint n2) (uint n3)
               (ulong sc0_h) (ulong sc1_h) (ulong sc2_h) (ulong sc3_h))
             ,@+ptq1-b1-nr4-helpers-cst+
             (kernel ,fn-name
               (((device const half*) Ah (buffer 0))
                ((device const uchar*) W0 (buffer 1))
                ((device const uchar*) W1 (buffer 2))
                ((device const uchar*) W2 (buffer 3))
                ((device const uchar*) W3 (buffer 4))
                ((device float*) C0 (buffer 5))
                ((device float*) C1 (buffer 6))
                ((device float*) C2 (buffer 7))
                ((device float*) C3 (buffer 8))
                ((constant Ptq1S18MultiParams&) p (buffer 9))
                (uint3 tgid threadgroup_position_in_grid)
                (uint tid thread_index_in_threadgroup)
                (uint sgid simdgroup_index_in_threadgroup)
                (uint lane thread_index_in_simdgroup))
               (tg-array half4 lut4 256)
               (tg-array half lut1 256)
               (tg-array2 uint4 sW_vec 4 28)
               (call-stmt x3_ptq1_init_lut tid 128 lut4 lut1)
               (tg-barrier)
               (decl uint off (+ (* (field tgid x) 16) (* sgid 4)))
               (decl uint out_idx 0)
               (decl uint out_n (field p n0))
               (decl (device const uchar*) W W0)
               (decl (device float*) C C0)
               (when (>= off (field p n0))
                 (set! off (- off (field p n0)))
                 (set! out_idx 1) (set! out_n (field p n1)) (set! W W1) (set! C C1)
                 (when (and (>= off (field p n1)) (> (field p n_outs) 2))
                   (set! off (- off (field p n1)))
                   (set! out_idx 2) (set! out_n (field p n2)) (set! W W2) (set! C C2)
                   (when (and (>= off (field p n2)) (> (field p n_outs) 3))
                     (set! off (- off (field p n2)))
                     (set! out_idx 3) (set! out_n (field p n3)) (set! W W3) (set! C C3))))
               (when (or (>= out_idx (field p n_outs)) (>= off out_n)) (return))
               (const-decl uint nb (field p nb))
               (const-decl ulong row_bytes (* (call ulong nb) (ul 28)))
               (const-decl uint ix (shr lane 3))
               (const-decl uint it (bit-and lane 7))
               (const-decl uint trit_k (shr it 1))
               (array-decl float acc 4)
               (unroll-for r 4 (set! (ref acc r) 0.0))
               ,@(%ptq1-b1-nr4-wide-loop-stmts (gpu-dsl-expr #f off) (gpu-dsl-expr #f out_n))
               (unroll-for r 4
                 (decl float t (call simd_sum (ref acc r)))
                 (when (and (== lane 0) (< (+ off r) out_n))
                   (set! (ref C (+ off r)) t)))))))
    (%s18-gpu->msl (finalize-staged-gpu-kernel 'apple8-m2pro "ptq1_b1_multi_nr4" fn-name k-dim cst #f))))

(def (stage-msl-ptq1-s18-roofline-suite (k-dim : :fixnum := 5120)) => :list
  (list
    (stage-msl-ptq1-amx-clut-gemm   8  64 k-dim)
    (stage-msl-ptq1-amx-clut-gemm   16 32 k-dim)
    (stage-msl-ptq1-amx-clut-gemm   32 32 k-dim)
    (stage-msl-ptq1-amx-clut-swiglu 16    k-dim)
    (stage-msl-ptq1-amx-clut-swiglu 32    k-dim)
    (stage-msl-ptq1-b1-nr4-gemv           k-dim)
    (stage-msl-ptq1-b1-nr4-swiglu         k-dim)
    (stage-msl-ptq1-b1-nr4-multi          k-dim)))
