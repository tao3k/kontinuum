;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Cross-Backend Typed Structural Kernel AST Synthesizer
;;; (`kernel/tile-pipeline/cross-backend-ast.ss`):
;;;   Synthesizes model-dimension-specialized, 0-ULP batch-invariant GPU kernels
;;;   directly as closed, strongly-typed `gpu-unit-form` syntax values from
;;;   `:tao3k/kontinuum/compiler/abi/gpu-ast` (zero untyped quasiquote lists,
;;;   zero raw syntax strings) and emits BOTH:
;;;     - Apple Silicon Metal MSL (`'apple-metal`, `'apple8-m2pro`, `'apple9-m3m4`)
;;;     - NVIDIA CUDA C++ (`'cuda`, `'cuda-sm89`, `'cuda-sm90`)
;;;   through the sole textual boundary `:tao3k/kontinuum/compiler/abi/c-ast`.
;;;
;;;   Synthesizes 5 flagship 27B kernels from shared typed ASTs:
;;;     1. `rmsnorm_f32`               (256-thread exact 0-ULP binary tree)
;;;     2. `residual_rmsnorm_f32`      (fused X += Add + 0-ULP RMSNorm)
;;;     3. `head_rmsnorm_f32`          (27B QK-Norm d=256/128/64, 0 barriers)
;;;     4. `q2t_gemm_bm_0ulp`          (27B Split-SoA Q2T 0x6400 BM in {1,4,8})
;;;     5. `q2t_fused_swiglu_bm_0ulp`  (27B Fused Gate+Up+SwiGLU Q2T BM in {1,4,8})
;;;
;;;   Strictly zero `:clan/poo/*` imports (AOT True-SMP `kontinuum-serve`).

(import :tao3k/kontinuum/compiler/abi/gpu-ast
        :tao3k/kontinuum/compiler/abi/c-ast
        "./msl-staging.ss")

(export (struct-out staged-gpu-kernel)
        gpu-target-is-cuda?
        gpu-ast-audit-0ulp-clean?
        gpu-ast-audit-0ulp-report
        gpu-ast-static-sram-bytes
        finalize-staged-gpu-kernel
        stage-gpu-rmsnorm-f32
        stage-gpu-residual-rmsnorm-f32
        stage-gpu-head-rmsnorm-f32
        stage-gpu-q2t-gemm-bm-0ulp
        stage-gpu-q2t-fused-swiglu-bm-0ulp
        stage-gpu-negative-mutant-fastmath
        stage-gpu-negative-mutant-fp16-accum
        stage-gpu-27b-suite)

(defstruct staged-gpu-kernel
  ((target      : :symbol)
   (op          : :string)
   (fn-name     : :string)
   (dim         : :fixnum)
   (sram-bytes  : :fixnum)
   (digest-hex  : :string)
   (source      : :string)
   (ast         : gpu-unit-form)
   (audit-0ulp? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#staged-gpu-kernel)

(def (gpu-target-is-cuda? (target : :symbol)) => :boolean
  (and (memq target '(cuda cuda-sm89 cuda-sm90)) #t))

(def (finalize-staged-gpu-kernel (target : :symbol)
                                 (op : :string)
                                 (fn-name : :string)
                                 (dim : :fixnum)
                                 (ast : gpu-unit-form)
                                 (require-0ulp? : :boolean)
                                 (max-sram-bytes : :fixnum := 32768))
  => staged-gpu-kernel
  (gpu-ast-validate! ast)
  (let* ((sram-bytes (gpu-ast-static-sram-bytes ast))
         (violations (gpu-ast-audit-0ulp-report ast))
         (clean?     (null? violations)))
    (when (fx> sram-bytes max-sram-bytes)
      (error "Typed GPU AST exceeded target threadgroup/shared SRAM ceiling"
             target fn-name sram-bytes max-sram-bytes))
    (when (and require-0ulp? (not clean?))
      (error "Typed GPU AST failed structural Audit0ULP custody audit"
             target fn-name violations))
    (let* ((src (render-gpu-ast ast target))
           (dig (number->string (msl-string-fnv64 src) 16)))
      (make-staged-gpu-kernel target op fn-name dim sram-bytes dig src ast clean?))))

;;; =========================================================================
;;; Concise Local Typed-AST Builders (Zero Untyped Lists)
;;; =========================================================================

(def +t-f32+      (gpu-type 'float))
(def +t-u32+      (gpu-type 'uint))
(def +t-u64+      (gpu-type 'ulong))
(def +t-u32x2+    (gpu-type 'uint2))
(def +t-dev-f32*+  (gpu-type 'float  space: 'device ptr?: #t))
(def +t-dev-cf32*+ (gpu-type 'float  space: 'device const?: #t ptr?: #t))
(def +t-dev-cu32*+ (gpu-type 'uint   space: 'device const?: #t ptr?: #t))
(def +t-dev-cu16*+ (gpu-type 'ushort space: 'device const?: #t ptr?: #t))
(def +t-thr-cf32*+ (gpu-type 'float  space: 'thread const?: #t ptr?: #t))

(def (%const-ref-type name) (gpu-type name space: 'constant ref?: #t))
(def (%id s)                (gpu-ident s))
(def (%u n)                 (gpu-uint n))
(def (%ul n)                (gpu-ulong n))
(def (%f x)                 (gpu-float x))
(def (%ref a i)             (gpu-index a i))
(def (%fld a f)             (gpu-member a f))
(def (%u64-cast e)          (gpu-call 'ulong (list e)))
(def (%+ . xs)              (apply gpu-binary '+ xs))
(def (%- a b)               (gpu-binary '- a b))
(def (%* . xs)              (apply gpu-binary '* xs))
(def (%/ a b)               (gpu-binary '/ a b))
(def (%< a b)               (gpu-binary '< a b))
(def (%>= a b)              (gpu-binary '>= a b))
(def (%== a b)              (gpu-binary '== a b))
(def (%or a b)              (gpu-binary 'or a b))
(def (%and-bits a b)        (gpu-binary 'bit-and a b))
(def (%or-bits a b)         (gpu-binary 'bit-or a b))
(def (%shr a b)             (gpu-binary 'shr a b))
(def (%fadd a b)            (gpu-binary 'fadd-rn a b))
(def (%fmul a b)            (gpu-binary 'fmul-rn a b))
(def (%min2 a b)            (gpu-binary 'min2 a b))
(def (%shfl-xor a d)        (gpu-binary 'warp-shfl-xor a d))

;;; =========================================================================
;;; 1 & 2. Cross-Backend 0-ULP `rmsnorm_f32` & `residual_rmsnorm_f32`
;;; =========================================================================

(def (%stage-gpu-rms-common (target : :symbol) (dim : :fixnum) (residual? : :boolean))
  => staged-gpu-kernel
  (unless (and (fx> dim 0) (fx= (fxmodulo dim 4) 0))
    (error "Cross-backend RMSNorm requires positive dim multiple of 4" dim))
  (let* ((reg-cache? (and (fx<= dim 2048) (fx= (fxmodulo dim 256) 0)))
         (k-elems    (if reg-cache? (fxquotient dim 256) 0))
         (op-name    (if residual? "residual_rmsnorm_f32" "rmsnorm_f32"))
         (fn-name    (string-append "kont_xast_" op-name "_h" (number->string dim)))
         (X (%id 'X)) (Add (%id 'Add)) (W (%id 'W)) (Y (%id 'Y)) (p (%id 'p))
         (tgid (%id 'tgid)) (tid (%id 'tid)) (b (%id 'b)) (row (%id 'row))
         (sd (%id 'sd)) (ss (%id 'ss)) (rv (%id 'rv)) (k (%id 'k))
         (i (%id 'i)) (v (%id 'v)) (inv (%id 'inv))
         (params
           (if residual?
             (list (gpu-param +t-dev-f32*+  'X   '(buffer 0))
                   (gpu-param +t-dev-cf32*+ 'Add '(buffer 1))
                   (gpu-param +t-dev-cf32*+ 'W   '(buffer 2))
                   (gpu-param +t-dev-f32*+  'Y   '(buffer 3))
                   (gpu-param (%const-ref-type 'RmsParams) 'p '(buffer 4))
                   (gpu-param +t-u32x2+ 'tgid 'threadgroup_position_in_grid)
                   (gpu-param +t-u32+   'tid  'thread_index_in_threadgroup))
             (list (gpu-param +t-dev-cf32*+ 'X '(buffer 0))
                   (gpu-param +t-dev-cf32*+ 'W '(buffer 1))
                   (gpu-param +t-dev-f32*+  'Y '(buffer 2))
                   (gpu-param (%const-ref-type 'RmsParams) 'p '(buffer 3))
                   (gpu-param +t-u32x2+ 'tgid 'threadgroup_position_in_grid)
                   (gpu-param +t-u32+   'tid  'thread_index_in_threadgroup))))
         (load-v (if residual? (%fadd (%ref X (%+ row i)) (%ref Add (%+ row i)))
                               (%ref X (%+ row i))))
         (store-x (if residual? (list (gpu-set! (%ref X (%+ row i)) v)) '()))
         (pass1
           (if reg-cache?
             (list
               (gpu-array-decl +t-f32+ 'rv k-elems)
               (gpu-unroll-for 'k k-elems
                 (append
                   (list (gpu-decl +t-u32+ 'i (%+ tid (%* k (%u 256))))
                         (gpu-decl +t-f32+ 'v load-v))
                   store-x
                   (list (gpu-set! (%ref rv k) v)
                         (gpu-set! ss (gpu-fma v v ss))))))
             (list
               (gpu-pragma-unroll 4)
               (gpu-for (gpu-decl +t-u32+ 'i tid) (%< i (%u dim)) (gpu-add-assign! i (%u 256))
                 (append
                   (list (gpu-decl +t-f32+ 'v load-v))
                   store-x
                   (list (gpu-set! ss (gpu-fma v v ss))))))))
         (pass2
           (if reg-cache?
             (list
               (gpu-unroll-for 'k k-elems
                 (list (gpu-decl +t-u32+ 'i (%+ tid (%* k (%u 256))))
                       (gpu-set! (%ref Y (%+ row i)) (%fmul (%fmul (%ref rv k) inv) (%ref W i))))))
             (list
               (gpu-pragma-unroll 4)
               (gpu-for (gpu-decl +t-u32+ 'i tid) (%< i (%u dim)) (gpu-add-assign! i (%u 256))
                 (list (gpu-set! (%ref Y (%+ row i)) (%fmul (%fmul (%ref X (%+ row i)) inv) (%ref W i))))))))
         (ast
           (gpu-unit 'portable
             (list
               (gpu-struct 'RmsParams
                 (list (gpu-field +t-u32+ 'B) (gpu-field +t-u32+ 'H) (gpu-field +t-f32+ 'eps)))
               (gpu-kernel fn-name params
                 (append
                   (list (gpu-decl +t-u32+ 'b (%fld tgid 'x))
                         (gpu-if (%>= b (%fld p 'B)) (list (gpu-return)))
                         (gpu-decl +t-u64+ 'row (%* (%u64-cast b) (%ul dim)))
                         (gpu-tg-array +t-f32+ 'sd 256)
                         (gpu-decl +t-f32+ 'ss (%f 0.0)))
                   pass1
                   (list (gpu-set! (%ref sd tid) ss)
                         (gpu-simd-tree-reduce-256 sd tid)
                         (gpu-decl +t-f32+ 'inv
                           (gpu-unary 'rsqrt (%fadd (%/ (%ref sd (gpu-int 0)) (%f dim)) (%fld p 'eps)))))
                   pass2))))))
    (finalize-staged-gpu-kernel target op-name fn-name dim ast #t)))

(def (stage-gpu-rmsnorm-f32 (target : :symbol) (dim : :fixnum := 5120))
  => staged-gpu-kernel
  (%stage-gpu-rms-common target dim #f))

(def (stage-gpu-residual-rmsnorm-f32 (target : :symbol) (dim : :fixnum := 5120))
  => staged-gpu-kernel
  (%stage-gpu-rms-common target dim #t))

;;; =========================================================================
;;; 3. Cross-Backend 0-ULP `head_rmsnorm_f32` (27B QK-Norm d=256/128/64, 0 Barriers)
;;; =========================================================================

(def (stage-gpu-head-rmsnorm-f32 (target : :symbol) (head-dim : :fixnum := 256))
  => staged-gpu-kernel
  (unless (and (fx>= head-dim 32) (fx<= head-dim 256) (fx= (fxmodulo head-dim 32) 0))
    (error "Cross-backend head_rmsnorm requires head-dim in {32,64,96,128,160,192,224,256}" head-dim))
  (let* ((k-elems (fxquotient head-dim 32))
         (fn-name (string-append "kont_xast_head_rmsnorm_d" (number->string head-dim)))
         (X (%id 'X)) (W (%id 'W)) (p (%id 'p)) (tgid (%id 'tgid)) (lane (%id 'lane))
         (h (%id 'h)) (b (%id 'b)) (base (%id 'base)) (rv (%id 'rv))
         (ss (%id 'ss)) (k (%id 'k)) (i (%id 'i)) (v (%id 'v)) (tot (%id 'tot)) (inv (%id 'inv))
         (ast
           (gpu-unit 'portable
             (list
               (gpu-struct 'HeadRmsParams
                 (list (gpu-field +t-u32+ 'B) (gpu-field +t-u32+ 'n_heads)
                       (gpu-field +t-u32+ 'head_dim) (gpu-field +t-f32+ 'eps)))
               (gpu-kernel fn-name
                 (list (gpu-param +t-dev-f32*+  'X '(buffer 0))
                       (gpu-param +t-dev-cf32*+ 'W '(buffer 1))
                       (gpu-param (%const-ref-type 'HeadRmsParams) 'p '(buffer 2))
                       (gpu-param +t-u32x2+ 'tgid 'threadgroup_position_in_grid)
                       (gpu-param +t-u32+   'lane 'thread_index_in_simdgroup))
                 (list
                   (gpu-decl +t-u32+ 'h (%fld tgid 'x))
                   (gpu-decl +t-u32+ 'b (%fld tgid 'y))
                   (gpu-if (%or (%>= h (%fld p 'n_heads)) (%>= b (%fld p 'B)))
                     (list (gpu-return)))
                   (gpu-decl +t-u64+ 'base (%* (%u64-cast (%+ (%* b (%fld p 'n_heads)) h)) (%ul head-dim)))
                   (gpu-array-decl +t-f32+ 'rv k-elems)
                   (gpu-decl +t-f32+ 'ss (%f 0.0))
                   (gpu-unroll-for 'k k-elems
                     (list (gpu-decl +t-u32+ 'i (%+ lane (%* k (%u 32))))
                           (gpu-decl +t-f32+ 'v (%ref X (%+ base i)))
                           (gpu-set! (%ref rv k) v)
                           (gpu-set! ss (gpu-fma v v ss))))
                   (gpu-warp-reduce-sum-32 ss)
                   (gpu-decl +t-f32+ 'tot (%shfl-xor ss (%u 0)))
                   (gpu-decl +t-f32+ 'inv
                     (gpu-unary 'rsqrt (%fadd (%/ tot (%f head-dim)) (%fld p 'eps))))
                   (gpu-unroll-for 'k k-elems
                     (list (gpu-decl +t-u32+ 'i (%+ lane (%* k (%u 32))))
                           (gpu-set! (%ref X (%+ base i)) (%fmul (%fmul (%ref rv k) inv) (%ref W i)))))))))))
    (finalize-staged-gpu-kernel target "head_rmsnorm_f32" fn-name head-dim ast #t)))

;;; =========================================================================
;;; 4. Cross-Backend 0-ULP 27B Split-SoA `Q2T` `0x6400` GEMM (`BM in {1, 4, 8}`)
;;; =========================================================================

(def (%q2t-magic-helpers-ast)
  (let ((q (%id 'q)) (x16 (%id 'x16)) (wv (%id 'wv))
        (s0 (%id 's0)) (s1 (%id 's1)) (s2 (%id 's2)) (s3 (%id 's3))
        (g (%id 'g)) (base (%id 'base)))
    (list
      (gpu-inline-fn +t-f32+ 'kont_xast_q2t_trit_f32
        (list (gpu-param +t-u32+ 'q))
        (list (gpu-return
                (%fadd (gpu-unary 'f16-bits-to-f32 (%or-bits (%u 25600) (%and-bits q (%u 3))))
                       (%f -1025.0)))))
      (gpu-inline-fn +t-f32+ 'kont_xast_q2t_dot16_hoisted
        (list (gpu-param +t-dev-cf32*+ 'x16)
              (gpu-param +t-thr-cf32*+ 'wv))
        (list
          (gpu-decl +t-f32+ 's0 (%f 0.0))
          (gpu-decl +t-f32+ 's1 (%f 0.0))
          (gpu-decl +t-f32+ 's2 (%f 0.0))
          (gpu-decl +t-f32+ 's3 (%f 0.0))
          (gpu-unroll-for 'g 4
            (list (gpu-decl +t-u32+ 'base (%* g (%u 4)))
                  (gpu-set! s0 (gpu-fma (%ref wv (%+ base (%u 0))) (%ref x16 (%+ base (%u 0))) s0))
                  (gpu-set! s1 (gpu-fma (%ref wv (%+ base (%u 1))) (%ref x16 (%+ base (%u 1))) s1))
                  (gpu-set! s2 (gpu-fma (%ref wv (%+ base (%u 2))) (%ref x16 (%+ base (%u 2))) s2))
                  (gpu-set! s3 (gpu-fma (%ref wv (%+ base (%u 3))) (%ref x16 (%+ base (%u 3))) s3))))
          (gpu-return (%fadd (%fadd s0 s1) (%fadd s2 s3))))))))

(def (%q2t-hoist-unpack-stmts word-expr arr-sym)
  (let ((arr (%id arr-sym)) (g (%id 'g)) (bq (%id 'bq)))
    (list
      (gpu-array-decl +t-f32+ arr-sym 16)
      (gpu-unroll-for 'g 4
        (list
          (gpu-decl +t-u32+ 'bq (%and-bits (%shr word-expr (%* g (%u 8))) (%u 255)))
          (gpu-set! (%ref arr (%+ (%* g (%u 4)) (%u 0)))
                    (gpu-call 'kont_xast_q2t_trit_f32 (list (%and-bits bq (%u 3)))))
          (gpu-set! (%ref arr (%+ (%* g (%u 4)) (%u 1)))
                    (gpu-call 'kont_xast_q2t_trit_f32 (list (%and-bits (%shr bq (%u 2)) (%u 3)))))
          (gpu-set! (%ref arr (%+ (%* g (%u 4)) (%u 2)))
                    (gpu-call 'kont_xast_q2t_trit_f32 (list (%and-bits (%shr bq (%u 4)) (%u 3)))))
          (gpu-set! (%ref arr (%+ (%* g (%u 4)) (%u 3)))
                    (gpu-call 'kont_xast_q2t_trit_f32 (list (%and-bits (%shr bq (%u 6)) (%u 3))))))))))

(def (stage-gpu-q2t-gemm-bm-0ulp (target : :symbol)
                                 (bm : :fixnum := 8)
                                 (k-dim : :fixnum := 5120))
  => staged-gpu-kernel
  (unless (memv bm '(1 4 8))
    (error "stage-gpu-q2t-gemm-bm-0ulp requires bm in {1, 4, 8}" bm))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-gpu-q2t-gemm-bm-0ulp requires K multiple of 128" k-dim))
  (let* ((fn-name (string-append "kont_xast_q2t_gemm_bm" (number->string bm)
                                 "_k" (number->string k-dim) "_0ulp"))
         (A (%id 'A)) (W_q2t (%id 'W_q2t)) (C (%id 'C)) (p (%id 'p))
         (tgid (%id 'tgid)) (lane (%id 'lane)) (n (%id 'n)) (b0 (%id 'b0))
         (rows (%id 'rows)) (nb (%id 'nb)) (n_words (%id 'n_words))
         (w_row (%id 'w_row)) (sc_row (%id 'sc_row)) (acc (%id 'acc))
         (m (%id 'm)) (wi (%id 'wi)) (blk (%id 'blk)) (w (%id 'w))
         (d (%id 'd)) (x16 (%id 'x16)) (wv (%id 'wv)) (dot16 (%id 'dot16)) (v (%id 'v))
         (ast
           (gpu-unit 'portable
             (append
               (list
                 (gpu-struct 'Q2tGemmParams
                   (list (gpu-field +t-u32+ 'B) (gpu-field +t-u32+ 'N) (gpu-field +t-u32+ 'K)
                         (gpu-field +t-u32+ 'nb) (gpu-field +t-u64+ 'sc_offset_u16))))
               (%q2t-magic-helpers-ast)
               (list
                 (gpu-kernel fn-name
                   (list (gpu-param +t-dev-cf32*+ 'A     '(buffer 0))
                         (gpu-param +t-dev-cu32*+ 'W_q2t '(buffer 1))
                         (gpu-param +t-dev-f32*+  'C     '(buffer 2))
                         (gpu-param (%const-ref-type 'Q2tGemmParams) 'p '(buffer 3))
                         (gpu-param +t-u32x2+ 'tgid 'threadgroup_position_in_grid)
                         (gpu-param +t-u32+   'lane 'thread_index_in_simdgroup))
                   (list
                     (gpu-decl +t-u32+ 'n (%fld tgid 'x))
                     (gpu-decl +t-u32+ 'b0 (%* (%fld tgid 'y) (%u bm)))
                     (gpu-if (%or (%>= n (%fld p 'N)) (%>= b0 (%fld p 'B)))
                       (list (gpu-return)))
                     (gpu-decl +t-u32+ 'rows (%min2 (%u bm) (%- (%fld p 'B) b0)))
                     (gpu-decl +t-u32+ 'nb (%fld p 'nb))
                     (gpu-decl +t-u32+ 'n_words (%* nb (%u 8)))
                     (gpu-decl +t-dev-cu32*+ 'w_row (%+ W_q2t (%* (%u64-cast n) (%u64-cast n_words))))
                     (gpu-decl +t-dev-cu16*+ 'sc_row
                       (%+ (gpu-cast +t-dev-cu16*+ W_q2t) (%fld p 'sc_offset_u16)
                           (%* (%u64-cast n) (%u64-cast nb))))
                     (gpu-array-decl +t-f32+ 'acc bm)
                     (gpu-unroll-for 'm bm
                       (list (gpu-set! (%ref acc m) (%f 0.0))))
                     (gpu-for (gpu-decl +t-u32+ 'wi lane) (%< wi n_words) (gpu-add-assign! wi (%u 32))
                       (append
                         (list (gpu-decl +t-u32+ 'blk (%shr wi (%u 3)))
                               (gpu-decl +t-u32+ 'w (%ref w_row wi))
                               (gpu-decl +t-f32+ 'd (gpu-unary 'f16-bits-to-f32 (%ref sc_row blk))))
                         (%q2t-hoist-unpack-stmts w 'wv)
                         (list
                           (gpu-for (gpu-decl +t-u32+ 'm (%u 0)) (%< m rows) (gpu-inc! m)
                             (list
                               (gpu-decl +t-dev-cf32*+ 'x16
                                 (%+ A (%* (%u64-cast (%+ b0 m)) (%u64-cast (%fld p 'K)))
                                     (%* (%u64-cast wi) (%ul 16))))
                               (gpu-decl +t-f32+ 'dot16 (gpu-call 'kont_xast_q2t_dot16_hoisted (list x16 wv)))
                               (gpu-set! (%ref acc m) (gpu-fma d dot16 (%ref acc m))))))))
                     (gpu-for (gpu-decl +t-u32+ 'm (%u 0)) (%< m rows) (gpu-inc! m)
                       (list
                         (gpu-decl +t-f32+ 'v (%ref acc m))
                         (gpu-warp-reduce-sum-32 v)
                         (gpu-if (%== lane (%u 0))
                           (list (gpu-set! (%ref C (%+ (%* (%u64-cast (%+ b0 m)) (%u64-cast (%fld p 'N)))
                                                       (%u64-cast n))) v))))))))))))
    (finalize-staged-gpu-kernel target "q2t_gemm_bm_0ulp" fn-name k-dim ast #t)))

;;; =========================================================================
;;; 5. Cross-Backend 0-ULP 27B Fused Gate+Up+SwiGLU `Q2T` (`BM in {1, 4, 8}`)
;;; =========================================================================

(def (stage-gpu-q2t-fused-swiglu-bm-0ulp (target : :symbol)
                                         (bm : :fixnum := 8)
                                         (k-dim : :fixnum := 5120))
  => staged-gpu-kernel
  (unless (memv bm '(1 4 8))
    (error "stage-gpu-q2t-fused-swiglu-bm-0ulp requires bm in {1, 4, 8}" bm))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-gpu-q2t-fused-swiglu-bm-0ulp requires K multiple of 128" k-dim))
  (let* ((fn-name (string-append "kont_xast_q2t_swiglu_bm" (number->string bm)
                                 "_k" (number->string k-dim) "_0ulp"))
         (A (%id 'A)) (Wg (%id 'Wg_q2t)) (Wu (%id 'Wu_q2t)) (C (%id 'C)) (p (%id 'p))
         (tgid (%id 'tgid)) (lane (%id 'lane)) (f (%id 'f)) (b0 (%id 'b0))
         (rows (%id 'rows)) (nb (%id 'nb)) (n_words (%id 'n_words))
         (wg_row (%id 'wg_row)) (wu_row (%id 'wu_row))
         (scg_row (%id 'scg_row)) (scu_row (%id 'scu_row))
         (acc_g (%id 'acc_g)) (acc_u (%id 'acc_u)) (m (%id 'm)) (wi (%id 'wi))
         (blk (%id 'blk)) (wg (%id 'wg)) (wu (%id 'wu)) (dg (%id 'dg)) (du (%id 'du))
         (x16 (%id 'x16)) (wvg (%id 'wvg)) (wvu (%id 'wvu))
         (g (%id 'g)) (u (%id 'u)) (sig (%id 'sig))
         (ast
           (gpu-unit 'portable
             (append
               (list
                 (gpu-struct 'Q2tSwigluParams
                   (list (gpu-field +t-u32+ 'B) (gpu-field +t-u32+ 'F) (gpu-field +t-u32+ 'K)
                         (gpu-field +t-u32+ 'nb) (gpu-field +t-u64+ 'sc_offset_u16))))
               (%q2t-magic-helpers-ast)
               (list
                 (gpu-kernel fn-name
                   (list (gpu-param +t-dev-cf32*+ 'A      '(buffer 0))
                         (gpu-param +t-dev-cu32*+ 'Wg_q2t '(buffer 1))
                         (gpu-param +t-dev-cu32*+ 'Wu_q2t '(buffer 2))
                         (gpu-param +t-dev-f32*+  'C      '(buffer 3))
                         (gpu-param (%const-ref-type 'Q2tSwigluParams) 'p '(buffer 4))
                         (gpu-param +t-u32x2+ 'tgid 'threadgroup_position_in_grid)
                         (gpu-param +t-u32+   'lane 'thread_index_in_simdgroup))
                   (list
                     (gpu-decl +t-u32+ 'f (%fld tgid 'x))
                     (gpu-decl +t-u32+ 'b0 (%* (%fld tgid 'y) (%u bm)))
                     (gpu-if (%or (%>= f (%fld p 'F)) (%>= b0 (%fld p 'B)))
                       (list (gpu-return)))
                     (gpu-decl +t-u32+ 'rows (%min2 (%u bm) (%- (%fld p 'B) b0)))
                     (gpu-decl +t-u32+ 'nb (%fld p 'nb))
                     (gpu-decl +t-u32+ 'n_words (%* nb (%u 8)))
                     (gpu-decl +t-dev-cu32*+ 'wg_row (%+ Wg (%* (%u64-cast f) (%u64-cast n_words))))
                     (gpu-decl +t-dev-cu32*+ 'wu_row (%+ Wu (%* (%u64-cast f) (%u64-cast n_words))))
                     (gpu-decl +t-dev-cu16*+ 'scg_row
                       (%+ (gpu-cast +t-dev-cu16*+ Wg) (%fld p 'sc_offset_u16)
                           (%* (%u64-cast f) (%u64-cast nb))))
                     (gpu-decl +t-dev-cu16*+ 'scu_row
                       (%+ (gpu-cast +t-dev-cu16*+ Wu) (%fld p 'sc_offset_u16)
                           (%* (%u64-cast f) (%u64-cast nb))))
                     (gpu-array-decl +t-f32+ 'acc_g bm)
                     (gpu-array-decl +t-f32+ 'acc_u bm)
                     (gpu-unroll-for 'm bm
                       (list (gpu-set! (%ref acc_g m) (%f 0.0))
                             (gpu-set! (%ref acc_u m) (%f 0.0))))
                     (gpu-for (gpu-decl +t-u32+ 'wi lane) (%< wi n_words) (gpu-add-assign! wi (%u 32))
                       (append
                         (list (gpu-decl +t-u32+ 'blk (%shr wi (%u 3)))
                               (gpu-decl +t-u32+ 'wg (%ref wg_row wi))
                               (gpu-decl +t-u32+ 'wu (%ref wu_row wi))
                               (gpu-decl +t-f32+ 'dg (gpu-unary 'f16-bits-to-f32 (%ref scg_row blk)))
                               (gpu-decl +t-f32+ 'du (gpu-unary 'f16-bits-to-f32 (%ref scu_row blk))))
                         (%q2t-hoist-unpack-stmts wg 'wvg)
                         (%q2t-hoist-unpack-stmts wu 'wvu)
                         (list
                           (gpu-for (gpu-decl +t-u32+ 'm (%u 0)) (%< m rows) (gpu-inc! m)
                             (list
                               (gpu-decl +t-dev-cf32*+ 'x16
                                 (%+ A (%* (%u64-cast (%+ b0 m)) (%u64-cast (%fld p 'K)))
                                     (%* (%u64-cast wi) (%ul 16))))
                               (gpu-set! (%ref acc_g m)
                                         (gpu-fma dg (gpu-call 'kont_xast_q2t_dot16_hoisted (list x16 wvg))
                                                  (%ref acc_g m)))
                               (gpu-set! (%ref acc_u m)
                                         (gpu-fma du (gpu-call 'kont_xast_q2t_dot16_hoisted (list x16 wvu))
                                                  (%ref acc_u m))))))))
                     (gpu-for (gpu-decl +t-u32+ 'm (%u 0)) (%< m rows) (gpu-inc! m)
                       (list
                         (gpu-decl +t-f32+ 'g (%ref acc_g m))
                         (gpu-decl +t-f32+ 'u (%ref acc_u m))
                         (gpu-warp-reduce-sum-32 g)
                         (gpu-warp-reduce-sum-32 u)
                         (gpu-if (%== lane (%u 0))
                           (list
                             (gpu-decl +t-f32+ 'sig (%/ g (%fadd (%f 1.0) (gpu-unary 'expf (gpu-unary 'neg g)))))
                             (gpu-set! (%ref C (%+ (%* (%u64-cast (%+ b0 m)) (%u64-cast (%fld p 'F)))
                                                   (%u64-cast f)))
                                       (%fmul sig u)))))))))))))
    (finalize-staged-gpu-kernel target "q2t_fused_swiglu_bm_0ulp" fn-name k-dim ast #t)))

;;; Negative control 1: forbidden fast-math intrinsic (`__expf`) in typed AST.
(def (stage-gpu-negative-mutant-fastmath (target : :symbol)) => gpu-unit-form
  (let ((X (%id 'X)) (tid (%id 'tid)))
    (gpu-unit 'portable
      (list
        (gpu-kernel 'kont_bad_fastmath
          (list (gpu-param +t-dev-f32*+ 'X '(buffer 0))
                (gpu-param +t-u32+ 'tid 'thread_index_in_threadgroup))
          (list (gpu-set! (%ref X tid) (gpu-call '__expf (list (%ref X tid))))))))))

;;; Negative control 2: FP16 accumulator under an arbitrary variable name (`my_sum`),
;;; caught structurally by `gpu-ast-audit-0ulp-report` dataflow analysis (impossible via string grep!).
(def (stage-gpu-negative-mutant-fp16-accum (target : :symbol)) => gpu-unit-form
  (let ((X (%id 'X)) (tid (%id 'tid)) (my_sum (%id 'my_sum)))
    (gpu-unit 'portable
      (list
        (gpu-kernel 'kont_bad_fp16_accum
          (list (gpu-param +t-dev-f32*+ 'X '(buffer 0))
                (gpu-param +t-u32+ 'tid 'thread_index_in_threadgroup))
          (list (gpu-decl (gpu-type 'half) 'my_sum (gpu-half 0.0))
                (gpu-set! my_sum (gpu-fma (%ref X tid) (%ref X tid) my_sum))))))))

;;; Full 5-kernel 27B cross-backend suite emitted for ANY target (`'apple-metal`, `'cuda-sm89`, `'cuda-sm90`).
(def (stage-gpu-27b-suite (target : :symbol)
                          (hidden-dim : :fixnum := 5120)
                          (head-dim : :fixnum := 256)
                          (bm : :fixnum := 8))
  => :list
  (list
    (stage-gpu-rmsnorm-f32 target hidden-dim)
    (stage-gpu-residual-rmsnorm-f32 target hidden-dim)
    (stage-gpu-head-rmsnorm-f32 target head-dim)
    (stage-gpu-q2t-gemm-bm-0ulp target bm hidden-dim)
    (stage-gpu-q2t-fused-swiglu-bm-0ulp target bm hidden-dim)))
