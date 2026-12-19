;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Extended Quantized Kernels
;;; (`kernel/tile-pipeline/features/unary-quant-ast/quant-ext-ast.ss`, ADR-0006 / ADR-0021 / ADR-0071):
;;;   Single-source replacement for `csrc/backends/metal/shaders_quant_ext.h`
;;;   eliminating all C++ templates and preprocessor macros via Scheme-level
;;;   parametric `gpu-dsl` AST emitters calling `kont_load16_<dtype>`:
;;;     - Qwen3 per-head QK-RMSNorm (`kont_msl_head_rmsnorm_0ulp`, `HeadRmsParams`)
;;;     - 7 multi-quant embedding gathers (`bf16`, `fp8_e4m3`, `q8_0`, `q4_k`,
;;;       `q6_k`, `mxfp4`, `ptq1_0`)
;;;     - 6 parametric 0-ULP `simdgroup_float8x8` tiled AMX GEMM shapes
;;;       (`1sg_8x16`, `8x32`, `16x64`, `32x64`, `64x64`, `64x64_dirA`) x 7 dtypes
;;;       (42 tiled GEMM kernels; 50 total `kernel void` entry points).
;;;   Also exports `emit-ext-gemm-{8x32,16x64,32x64}-stmts` for verbatim reuse
;;;   by `kernel/tile-pipeline/features/decode-ssm-ast/fused-ext-ast.ss`.
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core)

(export +head-rms-params-cst+
        +ext-quant-dtypes+
        emit-ext-gemm-8x32-stmts
        emit-ext-gemm-16x64-stmts
        emit-ext-gemm-32x64-stmts
        stage-msl-head-rmsnorm-0ulp
        stage-msl-embed-gather-bf16
        stage-msl-embed-gather-fp8-e4m3
        stage-msl-embed-gather-q8-0
        stage-msl-embed-gather-q4-k
        stage-msl-embed-gather-q6-k
        stage-msl-embed-gather-mxfp4
        stage-msl-embed-gather-ptq1-0
        stage-msl-ext-gemm-tiled
        stage-quant-ext-kernel-entries
        emit-quant-ext-msl)

(def +ext-quant-dtypes+
  '((bf16     . kont_load16_bf16)
    (fp8_e4m3 . kont_load16_fp8_e4m3)
    (q8_0     . kont_load16_q8_0)
    (q4_k     . kont_load16_q4_km)
    (q6_k     . kont_load16_q6_k)
    (mxfp4    . kont_load16_mxfp4)
    (ptq1_0   . kont_load16_ptq1)
    (q4_0     . kont_load16_q4_0)))

(def +head-rms-params-cst+
  (car (gpu-dsl-stmts #f
         (struct HeadRmsParams (uint B) (uint n_heads) (uint head_dim) (float eps)))))

(def (%qe-finalize (op : :string) (fn-name : :string) (dim : :fixnum)
                   (helpers : :list) (params : :list) (body : :list))
  => staged-msl-kernel
  (let ((cst (gpu-dsl-unit msl #f
               (include <metal_stdlib>)
               (using metal)
               ,@helpers
               (kernel ,fn-name ,params ,@body))))
    (c-tree-validate! cst)
    (let ((sram (c-tree-static-sram-bytes cst))
          (viols (c-tree-audit-0ulp-report cst)))
      (when (fx> sram 32768)
        (error "quant-ext-ast exceeded 32KB TG SRAM ceiling" fn-name sram))
      (unless (null? viols)
        (error "quant-ext-ast failed Audit0ULP check" fn-name viols))
      (let* ((src (c-tree->string cst))
             (dig (number->string (msl-string-fnv64 src) 16)))
        (make-staged-msl-kernel op fn-name dim sram dig
                                (string-append fn-name "-" dig)
                                src (list 'c-unit cst) #t)))))

;;; =========================================================================
;;; 1. Qwen3 Per-Head Q/K RMSNorm & 7 Multi-Quant Embedding Gathers
;;; =========================================================================

(def (stage-msl-head-rmsnorm-0ulp) => staged-msl-kernel
  (%qe-finalize "head_rmsnorm_0ulp" "kont_msl_head_rmsnorm_0ulp" 128
    (list +head-rms-params-cst+)
    '(((device float*) X (buffer 0))
      ((device const float*) weight (buffer 1))
      ((constant HeadRmsParams&) p (buffer 2))
      (uint2 tgid threadgroup_position_in_grid)
      (uint lane thread_index_in_simdgroup))
    (gpu-dsl-stmts #f
      (decl uint h (field tgid x))
      (decl uint b (field tgid y))
      (when (or (>= b (field p B)) (>= h (field p n_heads))) (return))
      (decl uint base (* (+ (* b (field p n_heads)) h) (field p head_dim)))
      (decl float ssq 0.0)
      (for (decl uint d lane) (< d (field p head_dim)) (+= d 32)
        (decl float v (ref X (+ base d)))
        (set! ssq (+ ssq (* v v))))
      (decl float total (call simd_broadcast (call kont_simd_reduce_sum_0ulp ssq) 0))
      (decl float inv_rms (/ 1.0 (sqrtf (+ (/ total (call float (field p head_dim))) (field p eps)))))
      (for (decl uint d lane) (< d (field p head_dim)) (+= d 32)
        (set! (ref X (+ base d)) (* (* (ref X (+ base d)) inv_rms) (ref weight d)))))))

(def (%embed-params (tok-ty : :list) (p-ty : :list))
  (list (list tok-ty 'tok_embed '(buffer 0))
        '((device const int*) in_tokens (buffer 1))
        '((device float*) X (buffer 2))
        (list p-ty 'p '(buffer 3))
        '(uint2 gid thread_position_in_grid)))

(def (stage-msl-embed-gather-bf16) => staged-msl-kernel
  (%qe-finalize "embed_gather_bf16" "kont_msl_embed_gather_bf16" 4096 '()
    (%embed-params '(device const ushort*) '(constant EmbedParams&))
    (gpu-dsl-stmts #f
      (decl uint h (field gid x))
      (decl uint b (field gid y))
      (when (or (>= b (field p B)) (>= h (field p H))) (return))
      (decl uint tid (call uint (ref in_tokens b)))
      (set! (ref X (+ (* (call ulong b) (field p H)) h))
            (call kont_bf16_bits_to_f32 (ref tok_embed (+ (* (call ulong tid) (field p H)) h)))))))

(def (stage-msl-embed-gather-fp8-e4m3) => staged-msl-kernel
  (%qe-finalize "embed_gather_fp8_e4m3" "kont_msl_embed_gather_fp8_e4m3" 4096 '()
    (%embed-params '(device const uchar*) '(constant Q4EmbedParams&))
    (gpu-dsl-stmts #f
      (decl uint h (field gid x))
      (decl uint b (field gid y))
      (when (or (>= b (field p B)) (>= h (field p H))) (return))
      (decl uint tid (call uint (ref in_tokens b)))
      (set! (ref X (+ (* (call ulong b) (field p H)) h))
            (* (call kont_fp8_e4m3_unpack (ref tok_embed (+ (* (call ulong tid) (field p H)) h)))
               (call kont_fp8_block_scale tok_embed (field p qs_offset_bytes) tid h))))))

(def (stage-msl-embed-gather-q8-0) => staged-msl-kernel
  (%qe-finalize "embed_gather_q8_0" "kont_msl_embed_gather_q8_0" 4096 '()
    (%embed-params '(device const uchar*) '(constant EmbedParams&))
    (gpu-dsl-stmts #f
      (decl uint h (field gid x))
      (decl uint b (field gid y))
      (when (or (>= b (field p B)) (>= h (field p H))) (return))
      (decl ulong tid (call ulong (call uint (ref in_tokens b))))
      (decl ulong nb (call ulong (shr (field p H) 5)))
      (decl ulong blk (call ulong (shr h 5)))
      (decl uint inb (bit-and h 31))
      (decl (device const uchar*) bp (+ tok_embed (* (+ (* tid nb) blk) (ul 34))))
      (decl float d (call kont_f16_le_to_f32 (ref bp 0) (ref bp 1)))
      (decl int q (call int (call char (ref bp (+ 2 inb)))))
      (set! (ref X (+ (* (call ulong b) (field p H)) h)) (* (call float q) d)))))

(def (stage-msl-embed-gather-q4-k) => staged-msl-kernel
  (%qe-finalize "embed_gather_q4_k" "kont_msl_embed_gather_q4_k" 4096 '()
    (%embed-params '(device const uchar*) '(constant EmbedParams&))
    (gpu-dsl-stmts #f
      (decl uint h (field gid x))
      (decl uint b (field gid y))
      (when (or (>= b (field p B)) (>= h (field p H))) (return))
      (decl ulong tid (call ulong (call uint (ref in_tokens b))))
      (decl ulong nb (call ulong (shr (field p H) 8)))
      (decl ulong blk (call ulong (shr h 8)))
      (decl uint inb (bit-and h 255))
      (decl (device const uchar*) bp (+ tok_embed (* (+ (* tid nb) blk) (ul 144))))
      (decl float d (call kont_f16_le_to_f32 (ref bp 0) (ref bp 1)))
      (decl float dmin (call kont_f16_le_to_f32 (ref bp 2) (ref bp 3)))
      (decl (device const uchar*) sb (+ bp 4))
      (decl (device const uchar*) qs (+ bp 16))
      (decl uint j (shr inb 5))
      (decl uint sc)
      (decl uint mn)
      (if (< j 4)
        ((set! sc (call uint (bit-and (ref sb j) 63)))
         (set! mn (call uint (bit-and (ref sb (+ j 4)) 63))))
        ((set! sc (bit-or (call uint (bit-and (ref sb (+ j 4)) 15))
                          (shl (call uint (shr (ref sb (- j 4)) 6)) 4)))
         (set! mn (bit-or (call uint (shr (ref sb (+ j 4)) 4))
                          (shl (call uint (shr (ref sb j) 6)) 4)))))
      (decl uint g (shr inb 6))
      (decl uint l (bit-and inb 31))
      (decl uchar qb (ref qs (+ (* g 32) l)))
      (decl uint qv (?: (== (bit-and inb 32) 0) (call uint (bit-and qb 15)) (call uint (shr qb 4))))
      (set! (ref X (+ (* (call ulong b) (field p H)) h))
            (- (* (* d (call float sc)) (call float qv)) (* dmin (call float mn)))))))

(def (stage-msl-embed-gather-q6-k) => staged-msl-kernel
  (%qe-finalize "embed_gather_q6_k" "kont_msl_embed_gather_q6_k" 4096 '()
    (%embed-params '(device const uchar*) '(constant EmbedParams&))
    (gpu-dsl-stmts #f
      (decl uint h (field gid x))
      (decl uint b (field gid y))
      (when (or (>= b (field p B)) (>= h (field p H))) (return))
      (decl ulong tid (call ulong (call uint (ref in_tokens b))))
      (decl ulong nb (call ulong (shr (field p H) 8)))
      (decl ulong blk (call ulong (shr h 8)))
      (decl uint inb (bit-and h 255))
      (decl (device const uchar*) bp (+ tok_embed (* (+ (* tid nb) blk) (ul 210))))
      (decl uint half_i (shr inb 7))
      (decl uint rem (bit-and inb 127))
      (decl uint quad (shr rem 5))
      (decl uint l (bit-and rem 31))
      (decl uint is (shr l 4))
      (decl (device const uchar*) ql (+ bp (* half_i 64)))
      (decl (device const uchar*) qh (+ bp 128 (* half_i 32)))
      (decl (device const char*) sc (+ (cast (device const char*) (+ bp 192)) (* half_i 8)))
      (decl float d (call kont_f16_le_to_f32 (ref bp 208) (ref bp 209)))
      (decl uint ql_v
            (?: (== quad 0) (call uint (bit-and (ref ql l) 15))
                (?: (== quad 1) (call uint (bit-and (ref ql (+ l 32)) 15))
                    (?: (== quad 2) (call uint (shr (ref ql l) 4))
                        (call uint (shr (ref ql (+ l 32)) 4))))))
      (decl uint qh_v (bit-and (shr (call uint (ref qh l)) (* quad 2)) 3))
      (decl int q (- (call int (bit-or ql_v (shl qh_v 4))) (int 32)))
      (set! (ref X (+ (* (call ulong b) (field p H)) h))
            (* (* d (call float (ref sc (+ is (* quad 2))))) (call float q))))))

(def (stage-msl-embed-gather-mxfp4) => staged-msl-kernel
  (%qe-finalize "embed_gather_mxfp4" "kont_msl_embed_gather_mxfp4" 4096 '()
    (%embed-params '(device const uchar*) '(constant EmbedParams&))
    (gpu-dsl-stmts #f
      (decl uint h (field gid x))
      (decl uint b (field gid y))
      (when (or (>= b (field p B)) (>= h (field p H))) (return))
      (decl ulong tid (call ulong (call uint (ref in_tokens b))))
      (decl ulong nb (call ulong (shr (field p H) 5)))
      (decl ulong blk (call ulong (shr h 5)))
      (decl uint inb (bit-and h 31))
      (decl (device const uchar*) bp (+ tok_embed (* (+ (* tid nb) blk) (ul 17))))
      (decl uchar qb (ref bp (+ 1 (bit-and inb 15))))
      (decl uint nib (?: (< inb 16) (call uint (bit-and qb 15)) (call uint (shr qb 4))))
      (set! (ref X (+ (* (call ulong b) (field p H)) h))
            (* (call kont_mxfp4_e2m1_to_f32 nib) (call kont_e8m0_to_f32 (ref bp 0)))))))

(def (stage-msl-embed-gather-ptq1-0) => staged-msl-kernel
  (%qe-finalize "embed_gather_ptq1_0" "kont_msl_embed_gather_ptq1_0" 4096 '()
    (%embed-params '(device const uchar*) '(constant EmbedParams&))
    (gpu-dsl-stmts #f
      (decl uint h (field gid x))
      (decl uint b (field gid y))
      (when (or (>= b (field p B)) (>= h (field p H))) (return))
      (decl ulong tid (call ulong (call uint (ref in_tokens b))))
      (decl ulong nb (call ulong (shr (field p H) 7)))
      (decl ulong blk (call ulong (shr h 7)))
      (decl uint inb (bit-and h 127))
      (decl (device const uchar*) bp (+ tok_embed (* (+ (* tid nb) blk) (ul 28))))
      (set! (ref X (+ (* (call ulong b) (field p H)) h))
            (call kont_ptq1_read_in_block bp inb (call kont_f16_le_to_f32 (ref bp 26) (ref bp 27)))))))

;;; =========================================================================
;;; 2. Shared 8x8 MMA Micro-Combinators & Parametric Tiled GEMM Bodies
;;; =========================================================================

(def (%init-acc-stmts (names : :list))
  (map (lambda (nm)
         (gpu-dsl-stmt #f
           (decl simdgroup_float8x8 ,nm (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))))
       names))

(def (%mac-2x4-stmts)
  (gpu-dsl-stmts #f
    (call-stmt simdgroup_multiply_accumulate c00 a0 w0 c00)
    (call-stmt simdgroup_multiply_accumulate c01 a0 w1 c01)
    (call-stmt simdgroup_multiply_accumulate c02 a0 w2 c02)
    (call-stmt simdgroup_multiply_accumulate c03 a0 w3 c03)
    (call-stmt simdgroup_multiply_accumulate c10 a1 w0 c10)
    (call-stmt simdgroup_multiply_accumulate c11 a1 w1 c11)
    (call-stmt simdgroup_multiply_accumulate c12 a1 w2 c12)
    (call-stmt simdgroup_multiply_accumulate c13 a1 w3 c13)))

(def (%load-w4-stmts (stride : :fixnum))
  (gpu-dsl-stmts #f
    (call-stmt simdgroup_load w0 (addr (ref2 sW (+ sg_n 0) ks)) (u ,stride) (call ulong2 0 0) true)
    (call-stmt simdgroup_load w1 (addr (ref2 sW (+ sg_n 8) ks)) (u ,stride) (call ulong2 0 0) true)
    (call-stmt simdgroup_load w2 (addr (ref2 sW (+ sg_n 16) ks)) (u ,stride) (call ulong2 0 0) true)
    (call-stmt simdgroup_load w3 (addr (ref2 sW (+ sg_n 24) ks)) (u ,stride) (call ulong2 0 0) true)))

(def (%store-2x4-tg-stmts dst-expr (row-stride : :fixnum) (add-sg-n? : :boolean))
  (let ((col (lambda (off)
               (if add-sg-n?
                 (gpu-dsl-expr #f (+ sg_n (u ,off)))
                 (gpu-dsl-expr #f (u ,off))))))
    (gpu-dsl-stmts #f
      (call-stmt simdgroup_store c00 (+ ,dst-expr (* (+ sg_m 0) (u ,row-stride)) ,(col 0)) (u ,row-stride))
      (call-stmt simdgroup_store c01 (+ ,dst-expr (* (+ sg_m 0) (u ,row-stride)) ,(col 8)) (u ,row-stride))
      (call-stmt simdgroup_store c02 (+ ,dst-expr (* (+ sg_m 0) (u ,row-stride)) ,(col 16)) (u ,row-stride))
      (call-stmt simdgroup_store c03 (+ ,dst-expr (* (+ sg_m 0) (u ,row-stride)) ,(col 24)) (u ,row-stride))
      (call-stmt simdgroup_store c10 (+ ,dst-expr (* (+ sg_m 8) (u ,row-stride)) ,(col 0)) (u ,row-stride))
      (call-stmt simdgroup_store c11 (+ ,dst-expr (* (+ sg_m 8) (u ,row-stride)) ,(col 8)) (u ,row-stride))
      (call-stmt simdgroup_store c12 (+ ,dst-expr (* (+ sg_m 8) (u ,row-stride)) ,(col 16)) (u ,row-stride))
      (call-stmt simdgroup_store c13 (+ ,dst-expr (* (+ sg_m 8) (u ,row-stride)) ,(col 24)) (u ,row-stride)))))

(def (%store-2x4-global-stmts)
  (gpu-dsl-stmts #f
    (call-stmt simdgroup_store c00 (+ C (* (call ulong (+ b0 sg_m 0)) (call ulong (field p N))) (call ulong (+ n0 sg_n 0))) (call ulong (field p N)))
    (call-stmt simdgroup_store c01 (+ C (* (call ulong (+ b0 sg_m 0)) (call ulong (field p N))) (call ulong (+ n0 sg_n 8))) (call ulong (field p N)))
    (call-stmt simdgroup_store c02 (+ C (* (call ulong (+ b0 sg_m 0)) (call ulong (field p N))) (call ulong (+ n0 sg_n 16))) (call ulong (field p N)))
    (call-stmt simdgroup_store c03 (+ C (* (call ulong (+ b0 sg_m 0)) (call ulong (field p N))) (call ulong (+ n0 sg_n 24))) (call ulong (field p N)))
    (call-stmt simdgroup_store c10 (+ C (* (call ulong (+ b0 sg_m 8)) (call ulong (field p N))) (call ulong (+ n0 sg_n 0))) (call ulong (field p N)))
    (call-stmt simdgroup_store c11 (+ C (* (call ulong (+ b0 sg_m 8)) (call ulong (field p N))) (call ulong (+ n0 sg_n 8))) (call ulong (field p N)))
    (call-stmt simdgroup_store c12 (+ C (* (call ulong (+ b0 sg_m 8)) (call ulong (field p N))) (call ulong (+ n0 sg_n 16))) (call ulong (field p N)))
    (call-stmt simdgroup_store c13 (+ C (* (call ulong (+ b0 sg_m 8)) (call ulong (field p N))) (call ulong (+ n0 sg_n 24))) (call ulong (field p N)))))

(def (%emit-ext-gemm-1sg-8x16-stmts (loader-sym : :symbol))
  (gpu-dsl-stmts #f
    (tg-array2 float sA 8 36)
    (tg-array2 float sW 16 36)
    (decl uint b0 (* (field tgid y) 8))
    (decl uint n0 (* (field tgid x) 16))
    (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
    (decl uint nr (call min (u 8) (- (field p B) b0)))
    (for (decl uint r nr) (< r 8) (++ r)
      (set! (ref2 sA r lane) 0.0))
    ,@(%init-acc-stmts '(c0 c1))
    (decl uint rw (shr lane 1))
    (decl uint hw (bit-and lane 1))
    (decl uint ng (+ n0 rw))
    (for (decl uint k_base 0) (< k_base (field p K)) (+= k_base 32)
      (decl bool valid_k (< (+ k_base lane) (field p K)))
      (for (decl uint r 0) (< r nr) (++ r)
        (set! (ref2 sA r lane)
              (?: valid_k (ref A (+ (* (call ulong (+ b0 r)) (call ulong (field p K))) (call ulong (+ k_base lane)))) 0.0)))
      (call-stmt ,loader-sym W (field p qs_offset_bytes) ng (field p N) k_base (field p K) hw (addr (ref2 sW rw (shl hw 4))))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 32) (+= ks 8)
        (decl simdgroup_float8x8 a_m)
        (decl simdgroup_float8x8 w0)
        (decl simdgroup_float8x8 w1)
        (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) 36)
        (call-stmt simdgroup_load w0 (addr (ref2 sW 0 ks)) 36 (call ulong2 0 0) true)
        (call-stmt simdgroup_load w1 (addr (ref2 sW 8 ks)) 36 (call ulong2 0 0) true)
        (call-stmt simdgroup_multiply_accumulate c0 a_m w0 c0)
        (call-stmt simdgroup_multiply_accumulate c1 a_m w1 c1))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup))
    (decl (threadgroup float*) sOut (addr (ref2 sW 0 0)))
    (call-stmt simdgroup_store c0 (+ sOut 0) 16)
    (call-stmt simdgroup_store c1 (+ sOut 8) 16)
    (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
    (for (decl uint idx lane) (< idx (* nr 16)) (+= idx 32)
      (decl uint r (shr idx 4))
      (decl uint c (bit-and idx 15))
      (when (< (+ n0 c) (field p N))
        (set! (ref C (+ (* (call ulong (+ b0 r)) (call ulong (field p N))) (call ulong (+ n0 c)))) (ref sOut idx))))))

(def (emit-ext-gemm-8x32-stmts (loader-sym : :symbol)
                               (w-expr : c-node) (c-expr : c-node) (p-expr : c-node)
                               (tgx-expr : c-node) (tgy-expr : c-node))
  (gpu-dsl-stmts #f
    (tg-array2 float sA 8 68)
    (tg-array2 float sW 32 68)
    (decl uint b0 (* ,tgy-expr 8))
    (decl uint n0 (* ,tgx-expr 32))
    (when (or (>= b0 (field ,p-expr B)) (>= n0 (field ,p-expr N))) (return))
    ,@(%init-acc-stmts '(acc))
    (decl uint sg_n (* sg 8))
    (decl uint r_a (shr tid 4))
    (decl uint ca0 (shl (bit-and tid 15) 2))
    (decl uint bg (+ b0 r_a))
    (decl bool va (< bg (field ,p-expr B)))
    (when (== va false)
      (set! (deref-cast (threadgroup float4*) (addr (ref2 sA r_a ca0))) (call float4 0.0)))
    (decl uint r_w (shr tid 2))
    (decl uint bi (bit-and (shr tid 1) 1))
    (decl uint hw (bit-and tid 1))
    (decl uint ng (+ n0 r_w))
    (for (decl uint k_base 0) (< k_base (field ,p-expr K)) (+= k_base 64)
      (when va
        (if (and (== (bit-and (field ,p-expr K) 3) 0) (< (+ k_base ca0 3) (field ,p-expr K)))
          ((set! (deref-cast (threadgroup float4*) (addr (ref2 sA r_a ca0)))
                 (deref-cast (device const float4*) (+ A (* (call ulong bg) (call ulong (field ,p-expr K))) (call ulong (+ k_base ca0))))))
          ((for (decl uint j 0) (< j 4) (++ j)
             (set! (ref2 sA r_a (+ ca0 j))
                   (?: (< (+ k_base ca0 j) (field ,p-expr K))
                       (ref A (+ (* (call ulong bg) (call ulong (field ,p-expr K))) (call ulong (+ k_base ca0 j))))
                       0.0))))))
      (decl uint kb32 (+ k_base (shl bi 5)))
      (call-stmt ,loader-sym ,w-expr (field ,p-expr qs_offset_bytes) ng (field ,p-expr N) kb32 (field ,p-expr K) hw
                 (addr (ref2 sW r_w (+ (shl bi 5) (shl hw 4)))))
      (tg-barrier)
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 64) (+= ks 8)
        (decl simdgroup_float8x8 a_m)
        (decl simdgroup_float8x8 w_m)
        (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) 68)
        (call-stmt simdgroup_load w_m (addr (ref2 sW sg_n ks)) 68 (call ulong2 0 0) true)
        (call-stmt simdgroup_multiply_accumulate acc a_m w_m acc))
      (tg-barrier))
    (decl (threadgroup float*) sOut (addr (ref2 sW 0 0)))
    (call-stmt simdgroup_store acc (+ sOut sg_n) 32)
    (tg-barrier)
    (when va
      (decl uint co (shl (bit-and tid 15) 1))
      (if (and (== (bit-and (field ,p-expr N) 1) 0) (< (+ n0 co 1) (field ,p-expr N)))
        ((set! (deref-cast (device float2*) (+ ,c-expr (* (call ulong bg) (call ulong (field ,p-expr N))) (call ulong (+ n0 co))))
               (deref-cast (threadgroup float2*) (addr (ref sOut (+ (* r_a 32) co))))))
        ((when (< (+ n0 co) (field ,p-expr N))
           (set! (ref ,c-expr (+ (* (call ulong bg) (call ulong (field ,p-expr N))) (call ulong (+ n0 co))))
                 (ref sOut (+ (* r_a 32) co))))
         (when (< (+ n0 co 1) (field ,p-expr N))
           (set! (ref ,c-expr (+ (* (call ulong bg) (call ulong (field ,p-expr N))) (call ulong (+ n0 co 1))))
                 (ref sOut (+ (* r_a 32) co 1)))))))))

(def (emit-ext-gemm-16x64-stmts (loader-sym : :symbol)
                                (w-expr : c-node) (c-expr : c-node) (p-expr : c-node)
                                (tgx-expr : c-node) (tgy-expr : c-node))
  (gpu-dsl-stmts #f
    (tg-array2 float sA 16 36)
    (tg-array2 float sW 64 36)
    (decl uint b0 (* ,tgy-expr 16))
    (decl uint n0 (* ,tgx-expr 64))
    (when (or (>= b0 (field ,p-expr B)) (>= n0 (field ,p-expr N))) (return))
    ,@(%init-acc-stmts '(c00 c01 c10 c11))
    (decl uint sg_n (* sg 16))
    (decl uint ra (shr tid 3))
    (decl uint ca (shl (bit-and tid 7) 2))
    (decl uint bg (+ b0 ra))
    (decl bool va (< bg (field ,p-expr B)))
    (when (== va false)
      (set! (deref-cast (threadgroup float4*) (addr (ref2 sA ra ca))) (call float4 0.0)))
    (decl uint rw (shr tid 1))
    (decl uint hw (bit-and tid 1))
    (decl uint ng (+ n0 rw))
    (for (decl uint k_base 0) (< k_base (field ,p-expr K)) (+= k_base 32)
      (when va
        (if (and (== (bit-and (field ,p-expr K) 3) 0) (< (+ k_base ca 3) (field ,p-expr K)))
          ((set! (deref-cast (threadgroup float4*) (addr (ref2 sA ra ca)))
                 (deref-cast (device const float4*) (+ A (* (call ulong bg) (call ulong (field ,p-expr K))) (call ulong (+ k_base ca))))))
          ((for (decl uint j 0) (< j 4) (++ j)
             (set! (ref2 sA ra (+ ca j))
                   (?: (< (+ k_base ca j) (field ,p-expr K))
                       (ref A (+ (* (call ulong bg) (call ulong (field ,p-expr K))) (call ulong (+ k_base ca j))))
                       0.0))))))
      (call-stmt ,loader-sym ,w-expr (field ,p-expr qs_offset_bytes) ng (field ,p-expr N) k_base (field ,p-expr K) hw
                 (addr (ref2 sW rw (shl hw 4))))
      (tg-barrier)
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 32) (+= ks 8)
        (decl simdgroup_float8x8 a0) (decl simdgroup_float8x8 a1)
        (decl simdgroup_float8x8 w0) (decl simdgroup_float8x8 w1)
        (call-stmt simdgroup_load a0 (addr (ref2 sA 0 ks)) 36)
        (call-stmt simdgroup_load a1 (addr (ref2 sA 8 ks)) 36)
        (call-stmt simdgroup_load w0 (addr (ref2 sW (+ sg_n 0) ks)) 36 (call ulong2 0 0) true)
        (call-stmt simdgroup_load w1 (addr (ref2 sW (+ sg_n 8) ks)) 36 (call ulong2 0 0) true)
        (call-stmt simdgroup_multiply_accumulate c00 a0 w0 c00)
        (call-stmt simdgroup_multiply_accumulate c01 a0 w1 c01)
        (call-stmt simdgroup_multiply_accumulate c10 a1 w0 c10)
        (call-stmt simdgroup_multiply_accumulate c11 a1 w1 c11))
      (tg-barrier))
    (decl (threadgroup float*) sOut (addr (ref2 sW 0 0)))
    (call-stmt simdgroup_store c00 (+ sOut (* 0 64) sg_n 0) 64)
    (call-stmt simdgroup_store c01 (+ sOut (* 0 64) sg_n 8) 64)
    (call-stmt simdgroup_store c10 (+ sOut (* 8 64) sg_n 0) 64)
    (call-stmt simdgroup_store c11 (+ sOut (* 8 64) sg_n 8) 64)
    (tg-barrier)
    (when va
      (decl uint co (shl (bit-and tid 7) 3))
      (if (and (== (bit-and (field ,p-expr N) 3) 0) (< (+ n0 co 7) (field ,p-expr N)))
        ((set! (deref-cast (device float4*) (+ ,c-expr (* (call ulong bg) (call ulong (field ,p-expr N))) (call ulong (+ n0 co 0))))
               (deref-cast (threadgroup float4*) (+ sOut (* ra 64) co 0)))
         (set! (deref-cast (device float4*) (+ ,c-expr (* (call ulong bg) (call ulong (field ,p-expr N))) (call ulong (+ n0 co 4))))
               (deref-cast (threadgroup float4*) (+ sOut (* ra 64) co 4))))
        ((for (decl uint j 0) (< j 8) (++ j)
           (when (< (+ n0 co j) (field ,p-expr N))
             (set! (ref ,c-expr (+ (* (call ulong bg) (call ulong (field ,p-expr N))) (call ulong (+ n0 co j))))
                   (ref sOut (+ (* ra 64) co j))))))))))

(def (emit-ext-gemm-32x64-stmts (loader-sym : :symbol)
                                (w-expr : c-node) (c-expr : c-node) (p-expr : c-node)
                                (tgx-expr : c-node) (tgy-expr : c-node))
  (gpu-dsl-stmts #f
    (tg-array2 float sA 32 36)
    (tg-array2 float sW 64 36)
    (decl uint b0 (* ,tgy-expr 32))
    (decl uint n0 (* ,tgx-expr 64))
    (when (or (>= b0 (field ,p-expr B)) (>= n0 (field ,p-expr N))) (return))
    ,@(%init-acc-stmts '(c00 c01 c02 c03 c10 c11 c12 c13))
    (decl uint sg_m (* (shr sg 1) 16))
    (decl uint sg_n (* (bit-and sg 1) 32))
    (decl uint ra (shr tid 2))
    (decl uint ca (shl (bit-and tid 3) 3))
    (decl uint bg (+ b0 ra))
    (decl bool va (< bg (field ,p-expr B)))
    (when (== va false)
      (set! (deref-cast (threadgroup float4*) (addr (ref2 sA ra (+ ca 0)))) (call float4 0.0))
      (set! (deref-cast (threadgroup float4*) (addr (ref2 sA ra (+ ca 4)))) (call float4 0.0)))
    (decl uint rw (shr tid 1))
    (decl uint hw (bit-and tid 1))
    (decl uint ng (+ n0 rw))
    (for (decl uint k_base 0) (< k_base (field ,p-expr K)) (+= k_base 32)
      (when va
        (if (and (== (bit-and (field ,p-expr K) 3) 0) (< (+ k_base ca 7) (field ,p-expr K)))
          ((set! (deref-cast (threadgroup float4*) (addr (ref2 sA ra (+ ca 0))))
                 (deref-cast (device const float4*) (+ A (* (call ulong bg) (call ulong (field ,p-expr K))) (call ulong (+ k_base ca 0)))))
           (set! (deref-cast (threadgroup float4*) (addr (ref2 sA ra (+ ca 4))))
                 (deref-cast (device const float4*) (+ A (* (call ulong bg) (call ulong (field ,p-expr K))) (call ulong (+ k_base ca 4))))))
          ((for (decl uint j 0) (< j 8) (++ j)
             (set! (ref2 sA ra (+ ca j))
                   (?: (< (+ k_base ca j) (field ,p-expr K))
                       (ref A (+ (* (call ulong bg) (call ulong (field ,p-expr K))) (call ulong (+ k_base ca j))))
                       0.0))))))
      (call-stmt ,loader-sym ,w-expr (field ,p-expr qs_offset_bytes) ng (field ,p-expr N) k_base (field ,p-expr K) hw
                 (addr (ref2 sW rw (shl hw 4))))
      (tg-barrier)
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 32) (+= ks 8)
        (decl simdgroup_float8x8 a0) (decl simdgroup_float8x8 a1)
        (decl simdgroup_float8x8 w0) (decl simdgroup_float8x8 w1)
        (decl simdgroup_float8x8 w2) (decl simdgroup_float8x8 w3)
        (call-stmt simdgroup_load a0 (addr (ref2 sA (+ sg_m 0) ks)) 36)
        (call-stmt simdgroup_load a1 (addr (ref2 sA (+ sg_m 8) ks)) 36)
        ,@(%load-w4-stmts 36)
        ,@(%mac-2x4-stmts))
      (tg-barrier))
    (decl (threadgroup float*) sOut (addr (ref2 sW 0 0)))
    ,@(%store-2x4-tg-stmts (c-ident 'sOut) 64 #t)
    (tg-barrier)
    (when va
      (decl uint co (shl (bit-and tid 3) 4))
      (if (and (== (bit-and (field ,p-expr N) 3) 0) (< (+ n0 co 15) (field ,p-expr N)))
        ((pragma-unroll)
         (for (decl uint j 0) (< j 16) (+= j 4)
           (set! (deref-cast (device float4*) (+ ,c-expr (* (call ulong bg) (call ulong (field ,p-expr N))) (call ulong (+ n0 co j))))
                 (deref-cast (threadgroup float4*) (+ sOut (* ra 64) co j)))))
        ((for (decl uint j 0) (< j 16) (++ j)
           (when (< (+ n0 co j) (field ,p-expr N))
             (set! (ref ,c-expr (+ (* (call ulong bg) (call ulong (field ,p-expr N))) (call ulong (+ n0 co j))))
                   (ref sOut (+ (* ra 64) co j))))))))))

(def (%emit-ext-gemm-64x64-stmts (loader-sym : :symbol))
  (gpu-dsl-stmts #f
    (tg-array2 float sA 64 36)
    (tg-array2 float sW 64 36)
    (decl uint b0 (* (field tgid y) 64))
    (decl uint n0 (* (field tgid x) 64))
    (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
    ,@(%init-acc-stmts '(c00 c01 c02 c03 c10 c11 c12 c13))
    (decl uint sg_m (* (shr sg 1) 16))
    (decl uint sg_n (* (bit-and sg 1) 32))
    (decl bool sg_a0 (< (+ b0 sg_m) (field p B)))
    (decl bool sg_a1 (< (+ b0 sg_m 8) (field p B)))
    (decl uint t2 (bit-and tid 127))
    (decl uint r_half (shr t2 1))
    (decl uint h_half (bit-and t2 1))
    (decl uint ca0 (shl h_half 4))
    (decl uint bg_a (+ b0 r_half))
    (decl bool va (< bg_a (field p B)))
    (when (and (>= tid 128) (== va false))
      (pragma-unroll)
      (for (decl uint j 0) (< j 16) (+= j 4)
        (set! (deref-cast (threadgroup float4*) (addr (ref2 sA r_half (+ ca0 j)))) (call float4 0.0))))
    (for (decl uint k_base 0) (< k_base (field p K)) (+= k_base 32)
      (if (< tid 128)
        ((call-stmt ,loader-sym W (field p qs_offset_bytes) (+ n0 r_half) (field p N) k_base (field p K) h_half
                    (addr (ref2 sW r_half ca0))))
        ((when va
           (if (and (== (bit-and (field p K) 3) 0) (< (+ k_base ca0 15) (field p K)))
             ((decl (device const float*) ap (+ A (* (call ulong bg_a) (call ulong (field p K))) (call ulong (+ k_base ca0))))
              (pragma-unroll)
              (for (decl uint j 0) (< j 16) (+= j 4)
                (set! (deref-cast (threadgroup float4*) (addr (ref2 sA r_half (+ ca0 j))))
                      (deref-cast (device const float4*) (+ ap j)))))
             ((for (decl uint j 0) (< j 16) (++ j)
                (set! (ref2 sA r_half (+ ca0 j))
                      (?: (< (+ k_base ca0 j) (field p K))
                          (ref A (+ (* (call ulong bg_a) (call ulong (field p K))) (call ulong (+ k_base ca0 j))))
                          0.0))))))))
      (tg-barrier)
      (if sg_a1
        ((pragma-unroll)
         (for (decl uint ks 0) (< ks 32) (+= ks 8)
           (decl simdgroup_float8x8 a0) (decl simdgroup_float8x8 a1)
           (decl simdgroup_float8x8 w0) (decl simdgroup_float8x8 w1)
           (decl simdgroup_float8x8 w2) (decl simdgroup_float8x8 w3)
           (call-stmt simdgroup_load a0 (addr (ref2 sA (+ sg_m 0) ks)) 36)
           (call-stmt simdgroup_load a1 (addr (ref2 sA (+ sg_m 8) ks)) 36)
           ,@(%load-w4-stmts 36)
           ,@(%mac-2x4-stmts)))
        ((when sg_a0
           (pragma-unroll)
           (for (decl uint ks 0) (< ks 32) (+= ks 8)
             (decl simdgroup_float8x8 a0)
             (decl simdgroup_float8x8 w0) (decl simdgroup_float8x8 w1)
             (decl simdgroup_float8x8 w2) (decl simdgroup_float8x8 w3)
             (call-stmt simdgroup_load a0 (addr (ref2 sA (+ sg_m 0) ks)) 36)
             ,@(%load-w4-stmts 36)
             (call-stmt simdgroup_multiply_accumulate c00 a0 w0 c00)
             (call-stmt simdgroup_multiply_accumulate c01 a0 w1 c01)
             (call-stmt simdgroup_multiply_accumulate c02 a0 w2 c02)
             (call-stmt simdgroup_multiply_accumulate c03 a0 w3 c03)))))
      (tg-barrier))
    (when (and (<= (+ b0 64) (field p B)) (<= (+ n0 64) (field p N)))
      ,@(%store-2x4-global-stmts)
      (return))
    (decl (threadgroup float*) outL (addr (ref2 sA 0 0)))
    (decl (threadgroup float*) outR (addr (ref2 sW 0 0)))
    (decl (threadgroup float*) dst (?: (== sg_n 0) outL outR))
    (when sg_a0
      (call-stmt simdgroup_store c00 (+ dst (* (+ sg_m 0) 32) 0) 32)
      (call-stmt simdgroup_store c01 (+ dst (* (+ sg_m 0) 32) 8) 32)
      (call-stmt simdgroup_store c02 (+ dst (* (+ sg_m 0) 32) 16) 32)
      (call-stmt simdgroup_store c03 (+ dst (* (+ sg_m 0) 32) 24) 32))
    (when sg_a1
      (call-stmt simdgroup_store c10 (+ dst (* (+ sg_m 8) 32) 0) 32)
      (call-stmt simdgroup_store c11 (+ dst (* (+ sg_m 8) 32) 8) 32)
      (call-stmt simdgroup_store c12 (+ dst (* (+ sg_m 8) 32) 16) 32)
      (call-stmt simdgroup_store c13 (+ dst (* (+ sg_m 8) 32) 24) 32))
    (tg-barrier)
    (decl uint ro (shr tid 2))
    (decl uint co (shl (bit-and tid 3) 3))
    (decl uint bg (+ b0 ro))
    (when (< bg (field p B))
      (for (decl uint j 0) (< j 8) (++ j)
        (when (< (+ n0 co j) (field p N))
          (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 co j))))
                (ref outL (+ (* ro 32) co j))))
        (when (< (+ n0 32 co j) (field p N))
          (set! (ref C (+ (* (call ulong bg) (call ulong (field p N))) (call ulong (+ n0 32 co j))))
                (ref outR (+ (* ro 32) co j))))))))

(def (%emit-ext-gemm-64x64-dirA-stmts (loader-sym : :symbol))
  (gpu-dsl-stmts #f
    (tg-array2 float sW 64 64)
    (decl uint b0 (* (field tgid y) 64))
    (decl uint n0 (* (field tgid x) 64))
    (when (or (>= b0 (field p B)) (>= n0 (field p N))) (return))
    ,@(%init-acc-stmts '(c00 c01 c02 c03 c10 c11 c12 c13))
    (decl uint sg_m (* (shr sg 1) 16))
    (decl uint sg_n (* (bit-and sg 1) 32))
    (decl uint r_w (shr tid 2))
    (decl uint bi (bit-and (shr tid 1) 1))
    (decl uint hw (bit-and tid 1))
    (for (decl uint k_base 0) (< k_base (field p K)) (+= k_base 64)
      (call-stmt ,loader-sym W (field p qs_offset_bytes) (+ n0 r_w) (field p N)
                 (+ k_base (shl bi 5)) (field p K) hw (addr (ref2 sW r_w (+ (shl bi 5) (shl hw 4)))))
      (tg-barrier)
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 64) (+= ks 8)
        (decl simdgroup_float8x8 a0) (decl simdgroup_float8x8 a1)
        (decl simdgroup_float8x8 w0) (decl simdgroup_float8x8 w1)
        (decl simdgroup_float8x8 w2) (decl simdgroup_float8x8 w3)
        (call-stmt simdgroup_load a0 (+ A (* (call ulong (+ b0 sg_m 0)) (call ulong (field p K))) (call ulong (+ k_base ks))) (call ulong (field p K)))
        (call-stmt simdgroup_load a1 (+ A (* (call ulong (+ b0 sg_m 8)) (call ulong (field p K))) (call ulong (+ k_base ks))) (call ulong (field p K)))
        ,@(%load-w4-stmts 64)
        ,@(%mac-2x4-stmts))
      (tg-barrier))
    ,@(%store-2x4-global-stmts)))

;;; =========================================================================
;;; 3. Kernel Stagers & Module-Level Bundle Emitter
;;; =========================================================================

(def +gemm-1sg-params+
  '(((device const float*) A (buffer 0))
    ((device const uchar*) W (buffer 1))
    ((device float*) C (buffer 2))
    ((constant Q4GemmParams&) p (buffer 3))
    (uint2 tgid threadgroup_position_in_grid)
    (uint lane thread_index_in_simdgroup)))

(def +gemm-multi-sg-params+
  '(((device const float*) A (buffer 0))
    ((device const uchar*) W (buffer 1))
    ((device float*) C (buffer 2))
    ((constant Q4GemmParams&) p (buffer 3))
    (uint2 tgid threadgroup_position_in_grid)
    (uint tid thread_index_in_threadgroup)
    (uint sg simdgroup_index_in_threadgroup)))

(def (stage-msl-ext-gemm-tiled (dtype : :symbol) (shape : :symbol)) => staged-msl-kernel
  (let* ((pair (assq dtype +ext-quant-dtypes+))
         (loader-sym (if pair (cdr pair) (error "Unknown ext quant dtype" dtype)))
         (fn-name (string-append "kont_msl_gemm_" (symbol->string dtype) "_tiled_" (symbol->string shape)))
         (tgx (gpu-dsl-expr #f (field tgid x)))
         (tgy (gpu-dsl-expr #f (field tgid y)))
         (params (if (eq? shape '1sg_8x16) +gemm-1sg-params+ +gemm-multi-sg-params+))
         (body (case shape
                 ((1sg_8x16)    (%emit-ext-gemm-1sg-8x16-stmts loader-sym))
                 ((8x32)        (emit-ext-gemm-8x32-stmts loader-sym (c-ident 'W) (c-ident 'C) (c-ident 'p) tgx tgy))
                 ((16x64)       (emit-ext-gemm-16x64-stmts loader-sym (c-ident 'W) (c-ident 'C) (c-ident 'p) tgx tgy))
                 ((32x64)       (emit-ext-gemm-32x64-stmts loader-sym (c-ident 'W) (c-ident 'C) (c-ident 'p) tgx tgy))
                 ((64x64)       (%emit-ext-gemm-64x64-stmts loader-sym))
                 ((64x64_dirA)  (%emit-ext-gemm-64x64-dirA-stmts loader-sym))
                 (else (error "Unknown ext GEMM tile shape" shape)))))
    (%qe-finalize fn-name fn-name 4096 '() params body)))

(def (stage-quant-ext-kernel-entries) => :list
  (let* ((base (list (stage-msl-head-rmsnorm-0ulp)
                     (stage-msl-embed-gather-bf16)
                     (stage-msl-embed-gather-fp8-e4m3)
                     (stage-msl-embed-gather-q8-0)
                     (stage-msl-embed-gather-q4-k)
                     (stage-msl-embed-gather-q6-k)
                     (stage-msl-embed-gather-mxfp4)
                     (stage-msl-embed-gather-ptq1-0)))
         (shapes '(1sg_8x16 8x32 16x64 32x64 64x64 64x64_dirA))
         (tiled (apply append
                  (map (lambda (dt-pair)
                         (map (lambda (sh) (stage-msl-ext-gemm-tiled (car dt-pair) sh)) shapes))
                       +ext-quant-dtypes+))))
    (map (lambda (k) (cons k (staged-msl-kernel-fn-name k)))
         (append base tiled))))

(def (emit-quant-ext-msl) => :string
  (c-tree->string
    (c-translation-unit
      (cons +head-rms-params-cst+
            (apply append
              (map (lambda (entry)
                     (filter (lambda (n) (c-node-of? n 'KernelDecl))
                             (c-node-children (staged-msl-kernel->c-unit (car entry)))))
                   (stage-quant-ext-kernel-entries)))))))
