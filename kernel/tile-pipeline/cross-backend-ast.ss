;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Cross-Backend Compile-Time GPU DSL Kernel Synthesizer
;;; (`kernel/tile-pipeline/cross-backend-ast.ss`):
;;;   Authors all 8 flagship 27B 0-ULP GPU kernels using the compile-time hygienic
;;;   `gpu-dsl-unit` macro (`compiler/abi/gpu-dsl.ss`), expanding directly into the
;;;   ONE unified `compiler/abi/c/grammar.ss` CST (`compiler/abi/c/tree.ss`) and emitting
;;;   BOTH Apple Silicon Metal MSL AND NVIDIA CUDA C++ via `c-tree->string`:
;;;     1. `rmsnorm_f32`               (256-thread exact 0-ULP binary tree)
;;;     2. `residual_rmsnorm_f32`      (fused X += Add + 0-ULP RMSNorm)
;;;     3. `head_rmsnorm_f32`          (27B QK-Norm d=256/128/64, 0 barriers)
;;;     4. `q2t_gemm_bm_0ulp`          (4SG=128t NR=2 0B-SRAM 4-wide SIMD Q2T BM in {1,4,8})
;;;     5. `q2t_fused_swiglu_bm_0ulp`  (4SG=128t NR=1 0B-SRAM 4-wide SIMD SwiGLU Q2T)
;;;     6. `ptq1_gemm_bm_0ulp`         (4SG=128t NR=2 2.5KiB half4/short4 TG-LUT raw 1.75bpw PTQ1_0)
;;;     7. `ptq1_fused_swiglu_bm_0ulp` (4SG=128t NR=1 2.5KiB half4/short4 TG-LUT raw 1.75bpw PTQ1_0 SwiGLU)
;;;     8. `ptq1_fused_multi_bm_0ulp`  (4SG=128t NR=2 2.5KiB half4/short4 TG-LUT raw 1.75bpw PTQ1_0 Multi-Proj)
;;;
;;;   Zero bespoke GPU AST structs — every domain idiom (warp/SIMD reductions,
;;;   Q2T 0x6400 unpack, PTQ1_0 half4/short4 TG-LUT) is a pure Scheme combinator
;;;   lowering directly to standard `compiler/abi/c/` CST nodes.
;;; Compiled AOT True-SMP AST module (composable with POO prototypes & `:gerbil-parser`).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/gpu-dsl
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
        stage-gpu-ptq1-gemm-bm-0ulp
        stage-gpu-ptq1-fused-swiglu-bm-0ulp
        stage-gpu-ptq1-fused-multi-bm-0ulp
        stage-gpu-negative-mutant-fastmath
        stage-gpu-negative-mutant-fp16-accum
        stage-gpu-27b-suite)

(def gpu-ast-audit-0ulp-clean? c-tree-audit-0ulp-clean?)
(def gpu-ast-audit-0ulp-report c-tree-audit-0ulp-report)
(def gpu-ast-static-sram-bytes c-tree-static-sram-bytes)

(defstruct staged-gpu-kernel
  ((target      : :symbol)
   (op          : :string)
   (fn-name     : :string)
   (dim         : :fixnum)
   (sram-bytes  : :fixnum)
   (digest-hex  : :string)
   (source      : :string)
   (ast         : c-node)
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
                                 (cst : c-node)
                                 (require-0ulp? : :boolean)
                                 (max-sram-bytes : :fixnum := 32768))
  => staged-gpu-kernel
  (c-tree-validate! cst)
  (let* ((sram-bytes (c-tree-static-sram-bytes cst))
         (violations (c-tree-audit-0ulp-report cst))
         (clean?     (null? violations)))
    (when (fx> sram-bytes max-sram-bytes)
      (error "Unified C/GPU CST exceeded target threadgroup/shared SRAM ceiling"
             target fn-name sram-bytes max-sram-bytes))
    (when (and require-0ulp? (not clean?))
      (error "Unified C/GPU CST failed structural Audit0ULP custody audit"
             target fn-name violations))
    (let* ((src (c-tree->string cst))
           (dig (number->string (msl-string-fnv64 src) 16)))
      (make-staged-gpu-kernel target op fn-name dim sram-bytes dig src cst clean?))))

;;; =========================================================================
;;; Pure Scheme Schedule Combinators (Zero Bespoke AST Nodes!)
;;; =========================================================================

(def (%warp-down-reduce (cuda? : :boolean) (var : :symbol)) => :list
  (let ((v (c-ident var)))
    (map (lambda (d)
           (gpu-dsl-stmt cuda? (set! ,v (fadd-rn ,v (warp-shfl-down ,v (u ,d))))))
         '(16 8 4 2 1))))

(def (%warp-xor-reduce (cuda? : :boolean) (var : :symbol)) => :list
  (let ((v (c-ident var)))
    (map (lambda (d)
           (gpu-dsl-stmt cuda? (set! ,v (fadd-rn ,v (warp-shfl-xor ,v (u ,d))))))
         '(16 8 4 2 1))))

(def (%simd-sum (cuda? : :boolean) (var : :symbol)) => :list
  (if cuda?
    (%warp-down-reduce #t var)
    (let ((v (c-ident var)))
      (list (gpu-dsl-stmt #f (set! ,v (call simd_sum ,v)))))))

(def (%simd-tree-reduce-256 (cuda? : :boolean) (arr : :symbol) (tid : :symbol)) => :list
  (let ((sd (c-ident arr))
        (t  (c-ident tid)))
    (gpu-dsl-stmts cuda?
      (tg-barrier)
      (when (< ,t 128)
        (set! (ref ,sd ,t) (fadd-rn (ref ,sd ,t) (ref ,sd (+ ,t 128)))))
      (tg-barrier)
      (when (< ,t 64)
        (set! (ref ,sd ,t) (fadd-rn (ref ,sd ,t) (ref ,sd (+ ,t 64)))))
      (tg-barrier)
      (when (< ,t 32)
        (decl float acc (fadd-rn (ref ,sd ,t) (ref ,sd (+ ,t 32))))
        ,@(%warp-down-reduce cuda? 'acc)
        (when (== ,t 0) (set! (ref ,sd 0) acc)))
      (tg-barrier))))

;;; =========================================================================
;;; 1 & 2. Cross-Backend 0-ULP `rmsnorm_f32` & `residual_rmsnorm_f32`
;;; =========================================================================

(def (%stage-gpu-rms-common (target : :symbol) (dim : :fixnum) (residual? : :boolean))
  => staged-gpu-kernel
  (unless (and (fx> dim 0) (fx= (fxmodulo dim 4) 0))
    (error "Cross-backend RMSNorm requires positive dim multiple of 4" dim))
  (let* ((cuda?      (gpu-target-is-cuda? target))
         (reg-cache? (and (fx<= dim 2048) (fx= (fxmodulo dim 256) 0)))
         (k-elems    (if reg-cache? (fxquotient dim 256) 0))
         (op-name    (if residual? "residual_rmsnorm_f32" "rmsnorm_f32"))
         (fn-name    (string-append "kont_xast_" op-name "_h" (number->string dim)))
         (params
           (if residual?
             '(((device float*)        X   (buffer 0))
               ((device const float*)  Add (buffer 1))
               ((device const float*)  W   (buffer 2))
               ((device float*)        Y   (buffer 3))
               ((constant RmsParams&)  p   (buffer 4))
               (uint2 tgid threadgroup_position_in_grid)
               (uint  tid  thread_index_in_threadgroup))
             '(((device const float*)  X   (buffer 0))
               ((device const float*)  W   (buffer 1))
               ((device float*)        Y   (buffer 2))
               ((constant RmsParams&)  p   (buffer 3))
               (uint2 tgid threadgroup_position_in_grid)
               (uint  tid  thread_index_in_threadgroup))))
         (load-v  (if residual?
                    (gpu-dsl-expr cuda? (fadd-rn (ref X (+ row i)) (ref Add (+ row i))))
                    (gpu-dsl-expr cuda? (ref X (+ row i)))))
         (store-x (if residual? (gpu-dsl-stmts cuda? (set! (ref X (+ row i)) v)) '()))
         (pass1
           (if reg-cache?
             (gpu-dsl-stmts cuda?
               (array-decl float rv ,k-elems)
               (unroll-for k ,k-elems
                 (decl uint i (+ tid (* k 256)))
                 (decl float v ,load-v)
                 ,@store-x
                 (set! (ref rv k) v)
                 (set! ss (fadd-rn ss (fmul-rn v v)))))
             (gpu-dsl-stmts cuda?
               (pragma-unroll 4)
               (for (decl uint i tid) (< i (u ,dim)) (+= i 256)
                 (decl float v ,load-v)
                 ,@store-x
                 (set! ss (fadd-rn ss (fmul-rn v v)))))))
         (pass2
           (if reg-cache?
             (gpu-dsl-stmts cuda?
               (unroll-for k ,k-elems
                 (decl uint i (+ tid (* k 256)))
                 (set! (ref Y (+ row i)) (fmul-rn (fmul-rn (ref rv k) inv) (ref W i)))))
             (gpu-dsl-stmts cuda?
               (pragma-unroll 4)
               (for (decl uint i tid) (< i (u ,dim)) (+= i 256)
                 (set! (ref Y (+ row i)) (fmul-rn (fmul-rn (ref X (+ row i)) inv) (ref W i)))))))
         (cst
           (gpu-dsl-unit portable cuda?
             (struct RmsParams (uint B) (uint H) (float eps))
             (kernel ,fn-name ,params
               (decl uint b (field tgid x))
               (when (>= b (field p B)) (return))
               (decl ulong row (* (call ulong b) (ul ,dim)))
               (tg-array float sd 256)
               (decl float ss 0.0)
               ,@pass1
               (set! (ref sd tid) ss)
               ,@(%simd-tree-reduce-256 cuda? 'sd 'tid)
               (decl float inv (/ 1.0 (sqrtf (fadd-rn (/ (ref sd (int 0)) (f ,dim)) (field p eps)))))
               ,@pass2))))
    (finalize-staged-gpu-kernel target op-name fn-name dim cst #t)))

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
    (error "Cross-backend head_rmsnorm requires head-dim in {32..256} multiple of 32" head-dim))
  (let* ((cuda?   (gpu-target-is-cuda? target))
         (k-elems (fxquotient head-dim 32))
         (fn-name (string-append "kont_xast_head_rmsnorm_d" (number->string head-dim)))
         (cst
           (gpu-dsl-unit portable cuda?
             (struct HeadRmsParams (uint B) (uint n_heads) (uint head_dim) (float eps))
             (kernel ,fn-name
               (((device float*)              X (buffer 0))
                ((device const float*)        W (buffer 1))
                ((constant HeadRmsParams&)    p (buffer 2))
                (uint2 tgid threadgroup_position_in_grid)
                (uint  lane thread_index_in_simdgroup))
               (decl uint h (field tgid x))
               (decl uint b (field tgid y))
               (when (or (>= h (field p n_heads)) (>= b (field p B))) (return))
               (decl ulong base (* (call ulong (+ (* b (field p n_heads)) h)) (ul ,head-dim)))
               (array-decl float rv ,k-elems)
               (decl float ss 0.0)
               (unroll-for k ,k-elems
                 (decl uint i (+ lane (* k 32)))
                 (decl float v (ref X (+ base i)))
                 (set! (ref rv k) v)
                 (set! ss (fadd-rn ss (fmul-rn v v))))
               ,@(%warp-down-reduce cuda? 'ss)
               (decl float tot (warp-bcast ss 0))
               (decl float inv (/ 1.0 (sqrtf (fadd-rn (/ tot (f ,head-dim)) (field p eps)))))
               (unroll-for k ,k-elems
                 (decl uint i (+ lane (* k 32)))
                 (set! (ref X (+ base i)) (fmul-rn (fmul-rn (ref rv k) inv) (ref W i))))))))
    (finalize-staged-gpu-kernel target "head_rmsnorm_f32" fn-name head-dim cst #t)))

;;; =========================================================================
;;; Shared Vectorized FP32 Dot-16 & Q2T Unpack Combinators
;;; =========================================================================

(def (%dot16-f4-inline (cuda? : :boolean))
  (gpu-dsl-inline cuda? float kont_xast_dot16_f4
    ((float4 w0) (float4 w1) (float4 w2) (float4 w3)
     (float4 x0) (float4 x1) (float4 x2) (float4 x3))
    (decl float s0 (fmul-rn (field w0 x) (field x0 x)))
    (decl float s1 (fmul-rn (field w0 y) (field x0 y)))
    (decl float s2 (fmul-rn (field w0 z) (field x0 z)))
    (decl float s3 (fmul-rn (field w0 w) (field x0 w)))
    (set! s0 (fma (field w1 x) (field x1 x) s0))
    (set! s1 (fma (field w1 y) (field x1 y) s1))
    (set! s2 (fma (field w1 z) (field x1 z) s2))
    (set! s3 (fma (field w1 w) (field x1 w) s3))
    (set! s0 (fma (field w2 x) (field x2 x) s0))
    (set! s1 (fma (field w2 y) (field x2 y) s1))
    (set! s2 (fma (field w2 z) (field x2 z) s2))
    (set! s3 (fma (field w2 w) (field x2 w) s3))
    (set! s0 (fma (field w3 x) (field x3 x) s0))
    (set! s1 (fma (field w3 y) (field x3 y) s1))
    (set! s2 (fma (field w3 z) (field x3 z) s2))
    (set! s3 (fma (field w3 w) (field x3 w) s3))
    (return (fadd-rn (fadd-rn s0 s1) (fadd-rn s2 s3)))))

(def (%q2t-u8-to-f4-inline (cuda? : :boolean))
  (if cuda?
    (gpu-dsl-inline #t float4 kont_xast_q2t_u8_to_f4 ((uint b))
      (return (vec4
                (fadd-rn (f16-bits-to-f32 (bit-or 25600 (bit-and b 3))) -1025.0)
                (fadd-rn (f16-bits-to-f32 (bit-or 25600 (bit-and (shr b 2) 3))) -1025.0)
                (fadd-rn (f16-bits-to-f32 (bit-or 25600 (bit-and (shr b 4) 3))) -1025.0)
                (fadd-rn (f16-bits-to-f32 (bit-or 25600 (bit-and (shr b 6) 3))) -1025.0))))
    (gpu-dsl-inline #f float4 kont_xast_q2t_u8_to_f4 ((uint b))
      (return (call float4
                (- (call-t as_type (half4)
                     (bit-or (call ushort4 (bit-and b 3) (bit-and (shr b 2) 3)
                                           (bit-and (shr b 4) 3) (bit-and (shr b 6) 3))
                             (call ushort4 25600)))
                   (call half4 (half 1025.0))))))))

(def (%q2t-simd-unpack (cuda? : :boolean) (word-sym : :symbol) v0 v1 v2 v3)
  (let ((w (c-ident word-sym)))
    (gpu-dsl-stmts cuda?
      (decl float4 ,v0 (call kont_xast_q2t_u8_to_f4 ,w))
      (decl float4 ,v1 (call kont_xast_q2t_u8_to_f4 (shr ,w 8)))
      (decl float4 ,v2 (call kont_xast_q2t_u8_to_f4 (shr ,w 16)))
      (decl float4 ,v3 (call kont_xast_q2t_u8_to_f4 (shr ,w 24))))))

;;; =========================================================================
;;; 4. Cross-Backend 0-ULP 27B 4SG=128t NR=2 0B-SRAM 4-Wide SIMD `Q2T` GEMM
;;; =========================================================================

(def (stage-gpu-q2t-gemm-bm-0ulp (target : :symbol)
                                 (bm : :fixnum := 8)
                                 (k-dim : :fixnum := 5120))
  => staged-gpu-kernel
  (unless (memv bm '(1 4 8))
    (error "stage-gpu-q2t-gemm-bm-0ulp requires bm in {1, 4, 8}" bm))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-gpu-q2t-gemm-bm-0ulp requires K multiple of 128" k-dim))
  (let* ((cuda?   (gpu-target-is-cuda? target))
         (fn-name (string-append "kont_xast_q2t_gemm_bm" (number->string bm)
                                 "_k" (number->string k-dim) "_0ulp"))
         (cst
           (gpu-dsl-unit portable cuda?
             (struct Q2tGemmParams (uint B) (uint N) (uint K) (uint nb) (ulong sc_offset_u16))
             ,(%q2t-u8-to-f4-inline cuda?)
             ,(%dot16-f4-inline cuda?)
             (kernel ,fn-name
               (((device const float4*)   A     (buffer 0))
                ((device const uint*)     W_q2t (buffer 1))
                ((device float*)          C     (buffer 2))
                ((constant Q2tGemmParams&) p    (buffer 3))
                (uint2 tgid threadgroup_position_in_grid)
                (uint  sgid simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               (decl uint rb (+ (* (field tgid x) 8) (* sgid 2)))
               (decl uint b0 (* (field tgid y) (u ,bm)))
               (when (or (>= rb (field p N)) (>= b0 (field p B))) (return))
               (const-decl bool has1 (< (+ rb 1) (field p N)))
               (decl uint rows (min2 (u ,bm) (- (field p B) b0)))
               (decl uint nb (field p nb))
               (decl uint n_words (* nb 8))
               (decl uint k_f4 (shr (field p K) 2))
               (decl (device const uint*) w0_row (+ W_q2t (* (call ulong rb) (call ulong n_words))))
               (decl (device const uint*) w1_row (?: has1 (+ w0_row (call ulong n_words)) w0_row))
               (decl (device const ushort*) sc0_row
                 (+ (cast (device const ushort*) W_q2t) (field p sc_offset_u16)
                    (* (call ulong rb) (call ulong nb))))
               (decl (device const ushort*) sc1_row (?: has1 (+ sc0_row (call ulong nb)) sc0_row))
               (array-decl float acc0 ,bm)
               (array-decl float acc1 ,bm)
               (unroll-for m ,bm (set! (ref acc0 m) 0.0) (set! (ref acc1 m) 0.0))
               (for (decl uint wi lane) (< wi n_words) (+= wi 32)
                 (decl uint blk (shr wi 3))
                 (decl uint w0 (ref w0_row wi))
                 (decl uint w1 (ref w1_row wi))
                 (decl float d0 (f16-bits-to-f32 (ref sc0_row blk)))
                 (decl float d1 (?: has1 (f16-bits-to-f32 (ref sc1_row blk)) 0.0))
                 ,@(%q2t-simd-unpack cuda? 'w0 'v00 'v01 'v02 'v03)
                 ,@(%q2t-simd-unpack cuda? 'w1 'v10 'v11 'v12 'v13)
                 (decl ulong koff (* (call ulong wi) (ul 4)))
                 (unroll-for m ,bm
                   (when (< m rows)
                     (decl (device const float4*) am
                       (+ A (* (call ulong (+ b0 m)) (call ulong k_f4)) koff))
                     (decl float4 x0 (ref am 0))
                     (decl float4 x1 (ref am 1))
                     (decl float4 x2 (ref am 2))
                     (decl float4 x3 (ref am 3))
                     (set! (ref acc0 m)
                       (fadd-rn (ref acc0 m) (fmul-rn d0 (call kont_xast_dot16_f4 v00 v01 v02 v03 x0 x1 x2 x3))))
                     (set! (ref acc1 m)
                       (fadd-rn (ref acc1 m) (fmul-rn d1 (call kont_xast_dot16_f4 v10 v11 v12 v13 x0 x1 x2 x3)))))))
               (unroll-for m ,bm
                 (when (< m rows)
                   (decl float r0 (ref acc0 m))
                   (decl float r1 (ref acc1 m))
                   ,@(%simd-sum cuda? 'r0)
                   ,@(%simd-sum cuda? 'r1)
                   (when (== lane 0)
                     (set! (ref C (+ (* (call ulong (+ b0 m)) (call ulong (field p N))) (call ulong rb))) r0)
                     (when has1
                       (set! (ref C (+ (* (call ulong (+ b0 m)) (call ulong (field p N))) (call ulong (+ rb 1)))) r1)))))))))
    (finalize-staged-gpu-kernel target "q2t_gemm_bm_0ulp" fn-name k-dim cst #t)))

;;; =========================================================================
;;; 5. Cross-Backend 0-ULP 27B 4SG=128t NR=1 0B-SRAM 4-Wide SIMD SwiGLU `Q2T`
;;; =========================================================================

(def (stage-gpu-q2t-fused-swiglu-bm-0ulp (target : :symbol)
                                         (bm : :fixnum := 8)
                                         (k-dim : :fixnum := 5120))
  => staged-gpu-kernel
  (unless (memv bm '(1 4 8))
    (error "stage-gpu-q2t-fused-swiglu-bm-0ulp requires bm in {1, 4, 8}" bm))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-gpu-q2t-fused-swiglu-bm-0ulp requires K multiple of 128" k-dim))
  (let* ((cuda?   (gpu-target-is-cuda? target))
         (fn-name (string-append "kont_xast_q2t_swiglu_bm" (number->string bm)
                                 "_k" (number->string k-dim) "_0ulp"))
         (cst
           (gpu-dsl-unit portable cuda?
             (struct Q2tSwigluParams (uint B) (uint F) (uint K) (uint nb) (ulong sc_offset_u16))
             ,(%q2t-u8-to-f4-inline cuda?)
             ,(%dot16-f4-inline cuda?)
             (kernel ,fn-name
               (((device const float4*)     A      (buffer 0))
                ((device const uint*)       Wg_q2t (buffer 1))
                ((device const uint*)       Wu_q2t (buffer 2))
                ((device float*)            C      (buffer 3))
                ((constant Q2tSwigluParams&) p     (buffer 4))
                (uint2 tgid threadgroup_position_in_grid)
                (uint  sgid simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               (decl uint f (+ (* (field tgid x) 4) sgid))
               (decl uint b0 (* (field tgid y) (u ,bm)))
               (when (or (>= f (field p F)) (>= b0 (field p B))) (return))
               (decl uint rows (min2 (u ,bm) (- (field p B) b0)))
               (decl uint nb (field p nb))
               (decl uint n_words (* nb 8))
               (decl uint k_f4 (shr (field p K) 2))
               (decl (device const uint*) wg_row (+ Wg_q2t (* (call ulong f) (call ulong n_words))))
               (decl (device const uint*) wu_row (+ Wu_q2t (* (call ulong f) (call ulong n_words))))
               (decl (device const ushort*) scg_row
                 (+ (cast (device const ushort*) Wg_q2t) (field p sc_offset_u16)
                    (* (call ulong f) (call ulong nb))))
               (decl (device const ushort*) scu_row
                 (+ (cast (device const ushort*) Wu_q2t) (field p sc_offset_u16)
                    (* (call ulong f) (call ulong nb))))
               (array-decl float acc_g ,bm)
               (array-decl float acc_u ,bm)
               (unroll-for m ,bm (set! (ref acc_g m) 0.0) (set! (ref acc_u m) 0.0))
               (for (decl uint wi lane) (< wi n_words) (+= wi 32)
                 (decl uint blk (shr wi 3))
                 (decl uint wg (ref wg_row wi))
                 (decl uint wu (ref wu_row wi))
                 (decl float dg (f16-bits-to-f32 (ref scg_row blk)))
                 (decl float du (f16-bits-to-f32 (ref scu_row blk)))
                 ,@(%q2t-simd-unpack cuda? 'wg 'g0 'g1 'g2 'g3)
                 ,@(%q2t-simd-unpack cuda? 'wu 'u0 'u1 'u2 'u3)
                 (decl ulong koff (* (call ulong wi) (ul 4)))
                 (unroll-for m ,bm
                   (when (< m rows)
                     (decl (device const float4*) am
                       (+ A (* (call ulong (+ b0 m)) (call ulong k_f4)) koff))
                     (decl float4 x0 (ref am 0))
                     (decl float4 x1 (ref am 1))
                     (decl float4 x2 (ref am 2))
                     (decl float4 x3 (ref am 3))
                     (set! (ref acc_g m)
                       (fadd-rn (ref acc_g m) (fmul-rn dg (call kont_xast_dot16_f4 g0 g1 g2 g3 x0 x1 x2 x3))))
                     (set! (ref acc_u m)
                       (fadd-rn (ref acc_u m) (fmul-rn du (call kont_xast_dot16_f4 u0 u1 u2 u3 x0 x1 x2 x3)))))))
               (unroll-for m ,bm
                 (when (< m rows)
                   (decl float g (ref acc_g m))
                   (decl float u (ref acc_u m))
                   ,@(%simd-sum cuda? 'g)
                   ,@(%simd-sum cuda? 'u)
                   (when (== lane 0)
                     (decl float sig (/ g (fadd-rn 1.0 (expf (neg g)))))
                     (set! (ref C (+ (* (call ulong (+ b0 m)) (call ulong (field p F))) (call ulong f)))
                       (fmul-rn sig u)))))))))
    (finalize-staged-gpu-kernel target "q2t_fused_swiglu_bm_0ulp" fn-name k-dim cst #t)))

;;; =========================================================================
;;; 6, 7 & 8. Cross-Backend 0-ULP 27B Raw 1.75bpw `PTQ1_0` 2.5 KiB TG-LUT Kernels
;;; =========================================================================

(def (%ptq1-trit-inline (cuda? : :boolean))
  (let ((t1 (if cuda? 'short 'half)))
    (gpu-dsl-inline cuda? ,t1 kont_xast_ptq1_trit ((uint b) (uint pw))
      (return (cast ,t1 (- (cast int (shr (* (bit-and (* b pw) 255) 3) 8)) (int 1)))))))

(def (%dot16-trit-inline (cuda? : :boolean))
  (if cuda?
    (gpu-dsl-inline #t float kont_xast_dot16_trit
      ((short4 p0) (short4 p1) (short4 p2) (short4 p3) (float d)
       (float4 x0) (float4 x1) (float4 x2) (float4 x3))
      (return (fmul-rn d
                (call kont_xast_dot16_f4
                      (vec4 (cast float (field p0 x)) (cast float (field p0 y))
                            (cast float (field p0 z)) (cast float (field p0 w)))
                      (vec4 (cast float (field p1 x)) (cast float (field p1 y))
                            (cast float (field p1 z)) (cast float (field p1 w)))
                      (vec4 (cast float (field p2 x)) (cast float (field p2 y))
                            (cast float (field p2 z)) (cast float (field p2 w)))
                      (vec4 (cast float (field p3 x)) (cast float (field p3 y))
                            (cast float (field p3 z)) (cast float (field p3 w)))
                      x0 x1 x2 x3))))
    (gpu-dsl-inline #f float kont_xast_dot16_trit
      ((half4 p0) (half4 p1) (half4 p2) (half4 p3) (float d)
       (float4 x0) (float4 x1) (float4 x2) (float4 x3))
      (return (fmul-rn d
                (call kont_xast_dot16_f4
                      (call float4 p0) (call float4 p1) (call float4 p2) (call float4 p3)
                      x0 x1 x2 x3))))))

(def (%ptq1-init-lut-stmts (cuda? : :boolean))
  (let ((t4  (if cuda? 'short4 'half4))
        (t1  (if cuda? 'short  'half))
        (mk4 (if cuda? 'make_short4 'half4)))
    (gpu-dsl-stmts cuda?
      (tg-array ,t4 lut4 256)
      (tg-array ,t1 lut1 256)
      (for (decl uint li tid) (< li 256) (+= li 128)
        (set! (ref lut4 li)
          (call ,mk4 (call kont_xast_ptq1_trit li 1)
                     (call kont_xast_ptq1_trit li 3)
                     (call kont_xast_ptq1_trit li 9)
                     (call kont_xast_ptq1_trit li 27)))
        (set! (ref lut1 li) (call kont_xast_ptq1_trit li 81)))
      (tg-barrier))))

(def (%ptq1-decode-blk-stmts (cuda? : :boolean) bp-expr pfx)
  (let* ((t4  (if cuda? 'short4 'half4))
         (t1  (if cuda? 'short  'half))
         (mk4 (if cuda? 'make_short4 'half4))
         (mk  (lambda (s) (string->symbol (string-append pfx s))))
         (bp  (mk "bp")) (q0 (mk "q0")) (b0 (mk "b0")) (b1 (mk "b1")) (b2 (mk "b2")) (b3 (mk "b3"))
         (d   (mk "d"))  (p0 (mk "p0")) (p1 (mk "p1")) (p2 (mk "p2"))
         (l3  (mk "l3")) (t3 (mk "t3")) (p3 (mk "p3"))
         (ibp (c-ident bp)) (iq0 (c-ident q0))
         (ib0 (c-ident b0)) (ib1 (c-ident b1))
         (ib2 (c-ident b2)) (ib3 (c-ident b3))
         (il3 (c-ident l3)) (it3 (c-ident t3)))
    (gpu-dsl-stmts cuda?
      (decl (device const uchar*) ,bp ,bp-expr)
      (decl uint ,q0 (call uint (deref-cast (device const ushort*) (+ ,ibp it2))))
      (decl uint ,b0 (bit-and ,iq0 255))
      (decl uint ,b1 (shr ,iq0 8))
      (decl uint ,b2 (call uint (ref ,ibp (+ 16 it))))
      (decl uint ,b3 (call uint (ref ,ibp (+ 24 (bit-and it 1)))))
      (decl float ,d (f16-bits-to-f32 (call uint (deref-cast (device const ushort*) (+ ,ibp 26)))))
      (decl ,t4 ,p0 (ref lut4 ,ib0))
      (decl ,t4 ,p1 (ref lut4 ,ib1))
      (decl ,t4 ,p2 (ref lut4 ,ib2))
      (decl ,t4 ,l3 (ref lut4 ,ib3))
      (decl ,t1 ,t3 (?: (== trit_k 0) (field ,il3 x)
                      (?: (== trit_k 1) (field ,il3 y)
                        (?: (== trit_k 2) (field ,il3 z) (field ,il3 w)))))
      (decl ,t4 ,p3 (call ,mk4 (ref lut1 ,ib0) (ref lut1 ,ib1) (ref lut1 ,ib2) ,it3)))))

(def (%ptq1-load-y-stmts (cuda? : :boolean))
  (gpu-dsl-stmts cuda?
    (decl (device const float*) yb (+ A (* (call ulong (+ b0 m)) (call ulong (field p K))) aoff))
    (decl (device const float2*) yb2 (cast (device const float2*) yb))
    (decl float2 v0 (ref yb2 it))
    (decl float2 v1 (ref yb2 (+ it 8)))
    (decl float2 v2 (ref yb2 (+ it 16)))
    (decl float2 v3 (ref yb2 (+ it 24)))
    (decl float2 v4 (ref yb2 (+ it 32)))
    (decl float4 y0a  (vec4 (field v0 x) (field v1 x) (field v2 x) (field v3 x)))
    (decl float4 y1a  (vec4 (field v0 y) (field v1 y) (field v2 y) (field v3 y)))
    (decl float4 y2a  (vec4 (ref yb (+ 80 it)) (ref yb (+ 88 it)) (ref yb (+ 96 it)) (ref yb (+ 104 it))))
    (decl float4 yrem (vec4 (field v4 x) (field v4 y) (ref yb (+ 112 it)) (ref yb (+ 120 it))))))

;;; Shared 0-ULP PTQ1_0 GEMM/Multi body combinator:
;;;   - `bm = 4` -> `NR = 4` (16 rows/TG, 4 rows/SG, halves A L1/L2 cache traffic -> 1.28x-1.51x faster!)
;;;   - `bm in {1, 8}` -> `NR = 2` (8 rows/TG, 2 rows/SG)
;;;   Scale `d` is multiplied inside `kont_xast_dot16_trit` so `-ffp-contract=on` cannot diverge
;;;   from `x3_strict_gemv_b1_core` on non-power-of-2 FP16 scales (literal `memcmp == 0`!).
(def (%ptq1-gemm-core-stmts (cuda? : :boolean) (bm : :fixnum)
                            gx-expr n-expr w-expr c-expr)
  (let ((nr4? (fx= bm 4)))
    (if nr4?
      (gpu-dsl-stmts cuda?
        (decl uint rb (+ (* ,gx-expr 16) (* sgid 4)))
        (decl uint b0 (* (field tgid y) (u ,bm)))
        (when (or (>= rb ,n-expr) (>= b0 (field p B))) (return))
        (const-decl bool has1 (< (+ rb 1) ,n-expr))
        (const-decl bool has2 (< (+ rb 2) ,n-expr))
        (const-decl bool has3 (< (+ rb 3) ,n-expr))
        (decl uint rows (min2 (u ,bm) (- (field p B) b0)))
        (decl uint nb (field p nb))
        (decl ulong row_bytes (* (call ulong nb) (ul 28)))
        (decl uint ix (shr lane 3))
        (decl uint it (bit-and lane 7))
        (decl uint it2 (shl it 1))
        (decl uint trit_k (shr it 1))
        (decl (device const uchar*) w0_row (+ ,w-expr (* (call ulong rb) row_bytes)))
        (decl (device const uchar*) w1_row (?: has1 (+ w0_row row_bytes) w0_row))
        (decl (device const uchar*) w2_row (?: has2 (+ w1_row row_bytes) w0_row))
        (decl (device const uchar*) w3_row (?: has3 (+ w2_row row_bytes) w0_row))
        (array-decl float acc0 ,bm)
        (array-decl float acc1 ,bm)
        (array-decl float acc2 ,bm)
        (array-decl float acc3 ,bm)
        (unroll-for m ,bm
          (set! (ref acc0 m) 0.0) (set! (ref acc1 m) 0.0)
          (set! (ref acc2 m) 0.0) (set! (ref acc3 m) 0.0))
        (for (decl uint ib ix) (< ib nb) (+= ib 4)
          (decl ulong boff (* (call ulong ib) (ul 28)))
          (decl ulong aoff (* (call ulong ib) (ul 128)))
          ,@(%ptq1-decode-blk-stmts cuda? (gpu-dsl-expr cuda? (+ w0_row boff)) "a_")
          ,@(%ptq1-decode-blk-stmts cuda? (gpu-dsl-expr cuda? (+ w1_row boff)) "b_")
          ,@(%ptq1-decode-blk-stmts cuda? (gpu-dsl-expr cuda? (+ w2_row boff)) "c_")
          ,@(%ptq1-decode-blk-stmts cuda? (gpu-dsl-expr cuda? (+ w3_row boff)) "d_")
          (unroll-for m ,bm
            (when (< m rows)
              ,@(%ptq1-load-y-stmts cuda?)
              (set! (ref acc0 m) (fadd-rn (ref acc0 m) (call kont_xast_dot16_trit a_p0 a_p1 a_p2 a_p3 a_d y0a y1a y2a yrem)))
              (when has1 (set! (ref acc1 m) (fadd-rn (ref acc1 m) (call kont_xast_dot16_trit b_p0 b_p1 b_p2 b_p3 b_d y0a y1a y2a yrem))))
              (when has2 (set! (ref acc2 m) (fadd-rn (ref acc2 m) (call kont_xast_dot16_trit c_p0 c_p1 c_p2 c_p3 c_d y0a y1a y2a yrem))))
              (when has3 (set! (ref acc3 m) (fadd-rn (ref acc3 m) (call kont_xast_dot16_trit d_p0 d_p1 d_p2 d_p3 d_d y0a y1a y2a yrem)))))))
        (unroll-for m ,bm
          (decl float r0 (ref acc0 m)) (decl float r1 (ref acc1 m))
          (decl float r2 (ref acc2 m)) (decl float r3 (ref acc3 m))
          ,@(%warp-xor-reduce cuda? 'r0)
          ,@(%warp-xor-reduce cuda? 'r1)
          ,@(%warp-xor-reduce cuda? 'r2)
          ,@(%warp-xor-reduce cuda? 'r3)
          (when (and (== lane 0) (< m rows))
            (decl ulong co (+ (* (call ulong (+ b0 m)) (call ulong ,n-expr)) (call ulong rb)))
            (set! (ref ,c-expr co) r0)
            (when has1 (set! (ref ,c-expr (+ co (ul 1))) r1))
            (when has2 (set! (ref ,c-expr (+ co (ul 2))) r2))
            (when has3 (set! (ref ,c-expr (+ co (ul 3))) r3)))))
      (gpu-dsl-stmts cuda?
        (decl uint rb (+ (* ,gx-expr 8) (* sgid 2)))
        (decl uint b0 (* (field tgid y) (u ,bm)))
        (when (or (>= rb ,n-expr) (>= b0 (field p B))) (return))
        (const-decl bool has1 (< (+ rb 1) ,n-expr))
        (decl uint rows (min2 (u ,bm) (- (field p B) b0)))
        (decl uint nb (field p nb))
        (decl ulong row_bytes (* (call ulong nb) (ul 28)))
        (decl uint ix (shr lane 3))
        (decl uint it (bit-and lane 7))
        (decl uint it2 (shl it 1))
        (decl uint trit_k (shr it 1))
        (decl (device const uchar*) w0_row (+ ,w-expr (* (call ulong rb) row_bytes)))
        (decl (device const uchar*) w1_row (?: has1 (+ w0_row row_bytes) w0_row))
        (array-decl float acc0 ,bm)
        (array-decl float acc1 ,bm)
        (unroll-for m ,bm (set! (ref acc0 m) 0.0) (set! (ref acc1 m) 0.0))
        (for (decl uint ib ix) (< ib nb) (+= ib 4)
          (decl ulong boff (* (call ulong ib) (ul 28)))
          (decl ulong aoff (* (call ulong ib) (ul 128)))
          ,@(%ptq1-decode-blk-stmts cuda? (gpu-dsl-expr cuda? (+ w0_row boff)) "a_")
          ,@(%ptq1-decode-blk-stmts cuda? (gpu-dsl-expr cuda? (+ w1_row boff)) "b_")
          (unroll-for m ,bm
            (when (< m rows)
              ,@(%ptq1-load-y-stmts cuda?)
              (set! (ref acc0 m) (fadd-rn (ref acc0 m) (call kont_xast_dot16_trit a_p0 a_p1 a_p2 a_p3 a_d y0a y1a y2a yrem)))
              (when has1 (set! (ref acc1 m) (fadd-rn (ref acc1 m) (call kont_xast_dot16_trit b_p0 b_p1 b_p2 b_p3 b_d y0a y1a y2a yrem)))))))
        (unroll-for m ,bm
          (decl float r0 (ref acc0 m)) (decl float r1 (ref acc1 m))
          ,@(%warp-xor-reduce cuda? 'r0)
          ,@(%warp-xor-reduce cuda? 'r1)
          (when (and (== lane 0) (< m rows))
            (decl ulong co (+ (* (call ulong (+ b0 m)) (call ulong ,n-expr)) (call ulong rb)))
            (set! (ref ,c-expr co) r0)
            (when has1 (set! (ref ,c-expr (+ co (ul 1))) r1))))))))

(def (stage-gpu-ptq1-gemm-bm-0ulp (target : :symbol)
                                  (bm : :fixnum := 4)
                                  (k-dim : :fixnum := 5120))
  => staged-gpu-kernel
  (unless (memv bm '(1 4 8))
    (error "stage-gpu-ptq1-gemm-bm-0ulp requires bm in {1, 4, 8}" bm))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-gpu-ptq1-gemm-bm-0ulp requires K multiple of 128" k-dim))
  (let* ((cuda?   (gpu-target-is-cuda? target))
         (fn-name (string-append "kont_xast_ptq1_gemm_bm" (number->string bm)
                                 "_k" (number->string k-dim) "_0ulp"))
         (cst
           (gpu-dsl-unit portable cuda?
             (struct Ptq1StrictParams (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h))
             ,(%ptq1-trit-inline cuda?)
             ,(%dot16-f4-inline cuda?)
             ,(%dot16-trit-inline cuda?)
             (kernel ,fn-name
               (((device const float*)        A (buffer 0))
                ((device const uchar*)        W (buffer 1))
                ((device float*)              C (buffer 2))
                ((constant Ptq1StrictParams&) p (buffer 3))
                (uint2 tgid threadgroup_position_in_grid)
                (uint  tid  thread_index_in_threadgroup)
                (uint  sgid simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               ,@(%ptq1-init-lut-stmts cuda?)
               ,@(%ptq1-gemm-core-stmts cuda? bm
                   (gpu-dsl-expr cuda? (field tgid x))
                   (gpu-dsl-expr cuda? (field p N))
                   (c-ident 'W) (c-ident 'C))))))
    (finalize-staged-gpu-kernel target "ptq1_gemm_bm_0ulp" fn-name k-dim cst #t)))

(def (stage-gpu-ptq1-fused-swiglu-bm-0ulp (target : :symbol)
                                          (bm : :fixnum := 4)
                                          (k-dim : :fixnum := 5120))
  => staged-gpu-kernel
  (unless (memv bm '(1 4 8))
    (error "stage-gpu-ptq1-fused-swiglu-bm-0ulp requires bm in {1, 4, 8}" bm))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-gpu-ptq1-fused-swiglu-bm-0ulp requires K multiple of 128" k-dim))
  (let* ((cuda?   (gpu-target-is-cuda? target))
         (nr2?    (fx= bm 4))
         (fn-name (string-append "kont_xast_ptq1_swiglu_bm" (number->string bm)
                                 "_k" (number->string k-dim) "_0ulp"))
         (body
           (if nr2?
             (gpu-dsl-stmts cuda?
               (decl uint f (+ (* (field tgid x) 8) (* sgid 2)))
               (decl uint b0 (* (field tgid y) (u ,bm)))
               (when (or (>= f (field p N)) (>= b0 (field p B))) (return))
               (const-decl bool has1 (< (+ f 1) (field p N)))
               (const-decl bool has_ub (!= (field p sc_off_h) (ul 0)))
               (decl uint rows (min2 (u ,bm) (- (field p B) b0)))
               (decl uint nb (field p nb))
               (decl ulong row_bytes (* (call ulong nb) (ul 28)))
               (decl uint ix (shr lane 3))
               (decl uint it (bit-and lane 7))
               (decl uint it2 (shl it 1))
               (decl uint trit_k (shr it 1))
               (decl (device const uchar*) wg0 (+ Wg (* (call ulong f) row_bytes)))
               (decl (device const uchar*) wu0 (+ Wu (* (call ulong f) row_bytes)))
               (decl (device const uchar*) wg1 (?: has1 (+ wg0 row_bytes) wg0))
               (decl (device const uchar*) wu1 (?: has1 (+ wu0 row_bytes) wu0))
               (array-decl float ag0 ,bm) (array-decl float au0 ,bm)
               (array-decl float ag1 ,bm) (array-decl float au1 ,bm)
               (unroll-for m ,bm
                 (set! (ref ag0 m) 0.0) (set! (ref au0 m) 0.0)
                 (set! (ref ag1 m) 0.0) (set! (ref au1 m) 0.0))
               (for (decl uint ib ix) (< ib nb) (+= ib 4)
                 (decl ulong boff (* (call ulong ib) (ul 28)))
                 (decl ulong aoff (* (call ulong ib) (ul 128)))
                 ,@(%ptq1-decode-blk-stmts cuda? (gpu-dsl-expr cuda? (+ wg0 boff)) "g0_")
                 ,@(%ptq1-decode-blk-stmts cuda? (gpu-dsl-expr cuda? (+ wu0 boff)) "u0_")
                 ,@(%ptq1-decode-blk-stmts cuda? (gpu-dsl-expr cuda? (+ wg1 boff)) "g1_")
                 ,@(%ptq1-decode-blk-stmts cuda? (gpu-dsl-expr cuda? (+ wu1 boff)) "u1_")
                 (unroll-for m ,bm
                   (when (< m rows)
                     ,@(%ptq1-load-y-stmts cuda?)
                     (set! (ref ag0 m) (fadd-rn (ref ag0 m) (call kont_xast_dot16_trit g0_p0 g0_p1 g0_p2 g0_p3 g0_d y0a y1a y2a yrem)))
                     (set! (ref au0 m) (fadd-rn (ref au0 m) (call kont_xast_dot16_trit u0_p0 u0_p1 u0_p2 u0_p3 u0_d y0a y1a y2a yrem)))
                     (when has1
                       (set! (ref ag1 m) (fadd-rn (ref ag1 m) (call kont_xast_dot16_trit g1_p0 g1_p1 g1_p2 g1_p3 g1_d y0a y1a y2a yrem)))
                       (set! (ref au1 m) (fadd-rn (ref au1 m) (call kont_xast_dot16_trit u1_p0 u1_p1 u1_p2 u1_p3 u1_d y0a y1a y2a yrem)))))))
               (unroll-for m ,bm
                 (decl float g0 (ref ag0 m)) (decl float u0 (ref au0 m))
                 (decl float g1 (ref ag1 m)) (decl float u1 (ref au1 m))
                 ,@(%warp-xor-reduce cuda? 'g0) ,@(%warp-xor-reduce cuda? 'u0)
                 ,@(%warp-xor-reduce cuda? 'g1) ,@(%warp-xor-reduce cuda? 'u1)
                 (when (and (== lane 0) (< m rows))
                   (decl ulong co (+ (* (call ulong (+ b0 m)) (call ulong (field p N))) (call ulong f)))
                   (when has_ub (set! u0 (fadd-rn u0 (ref UpBias co))))
                   (set! (ref C co) (fmul-rn (/ g0 (fadd-rn 1.0 (expf (neg g0)))) u0))
                   (when has1
                     (when has_ub (set! u1 (fadd-rn u1 (ref UpBias (+ co (ul 1))))))
                     (set! (ref C (+ co (ul 1))) (fmul-rn (/ g1 (fadd-rn 1.0 (expf (neg g1)))) u1))))))
             (gpu-dsl-stmts cuda?
               (decl uint f (+ (* (field tgid x) 4) sgid))
               (decl uint b0 (* (field tgid y) (u ,bm)))
               (when (or (>= f (field p N)) (>= b0 (field p B))) (return))
               (const-decl bool has_ub (!= (field p sc_off_h) (ul 0)))
               (decl uint rows (min2 (u ,bm) (- (field p B) b0)))
               (decl uint nb (field p nb))
               (decl ulong row_bytes (* (call ulong nb) (ul 28)))
               (decl uint ix (shr lane 3))
               (decl uint it (bit-and lane 7))
               (decl uint it2 (shl it 1))
               (decl uint trit_k (shr it 1))
               (decl (device const uchar*) wg_row (+ Wg (* (call ulong f) row_bytes)))
               (decl (device const uchar*) wu_row (+ Wu (* (call ulong f) row_bytes)))
               (array-decl float acc_g ,bm)
               (array-decl float acc_u ,bm)
               (unroll-for m ,bm (set! (ref acc_g m) 0.0) (set! (ref acc_u m) 0.0))
               (for (decl uint ib ix) (< ib nb) (+= ib 4)
                 (decl ulong boff (* (call ulong ib) (ul 28)))
                 (decl ulong aoff (* (call ulong ib) (ul 128)))
                 ,@(%ptq1-decode-blk-stmts cuda? (gpu-dsl-expr cuda? (+ wg_row boff)) "g_")
                 ,@(%ptq1-decode-blk-stmts cuda? (gpu-dsl-expr cuda? (+ wu_row boff)) "u_")
                 (unroll-for m ,bm
                   (when (< m rows)
                     ,@(%ptq1-load-y-stmts cuda?)
                     (set! (ref acc_g m) (fadd-rn (ref acc_g m) (call kont_xast_dot16_trit g_p0 g_p1 g_p2 g_p3 g_d y0a y1a y2a yrem)))
                     (set! (ref acc_u m) (fadd-rn (ref acc_u m) (call kont_xast_dot16_trit u_p0 u_p1 u_p2 u_p3 u_d y0a y1a y2a yrem))))))
               (unroll-for m ,bm
                 (decl float g (ref acc_g m))
                 (decl float u (ref acc_u m))
                 ,@(%warp-xor-reduce cuda? 'g)
                 ,@(%warp-xor-reduce cuda? 'u)
                 (when (and (== lane 0) (< m rows))
                   (decl ulong co (+ (* (call ulong (+ b0 m)) (call ulong (field p N))) (call ulong f)))
                   (when has_ub (set! u (fadd-rn u (ref UpBias co))))
                   (decl float sig (/ g (fadd-rn 1.0 (expf (neg g)))))
                   (set! (ref C co) (fmul-rn sig u)))))))
         (cst
           (gpu-dsl-unit portable cuda?
             (struct Ptq1StrictParams (uint B) (uint N) (uint K) (uint nb) (ulong sc_off_h))
             ,(%ptq1-trit-inline cuda?)
             ,(%dot16-f4-inline cuda?)
             ,(%dot16-trit-inline cuda?)
             (kernel ,fn-name
               (((device const float*)        A      (buffer 0))
                ((device const uchar*)        Wg     (buffer 1))
                ((device const uchar*)        Wu     (buffer 2))
                ((device float*)              C      (buffer 3))
                ((constant Ptq1StrictParams&) p      (buffer 4))
                ((device const float*)        UpBias (buffer 5))
                (uint2 tgid threadgroup_position_in_grid)
                (uint  tid  thread_index_in_threadgroup)
                (uint  sgid simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               ,@(%ptq1-init-lut-stmts cuda?)
               ,@body))))
    (finalize-staged-gpu-kernel target "ptq1_fused_swiglu_bm_0ulp" fn-name k-dim cst #t)))

(def (stage-gpu-ptq1-fused-multi-bm-0ulp (target : :symbol)
                                         (bm : :fixnum := 4)
                                         (k-dim : :fixnum := 5120))
  => staged-gpu-kernel
  (unless (memv bm '(1 4 8))
    (error "stage-gpu-ptq1-fused-multi-bm-0ulp requires bm in {1, 4, 8}" bm))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-gpu-ptq1-fused-multi-bm-0ulp requires K multiple of 128" k-dim))
  (let* ((cuda?   (gpu-target-is-cuda? target))
         (fn-name (string-append "kont_xast_ptq1_multi_bm" (number->string bm)
                                 "_k" (number->string k-dim) "_0ulp"))
         (cst
           (gpu-dsl-unit portable cuda?
             (struct Ptq1StrictMultiParams
               (uint B) (uint K) (uint nb) (uint n_projs)
               (uint N0) (uint N1) (uint N2) (uint N3)
               (uint te0) (uint te1) (uint te2) (uint te3))
             ,(%ptq1-trit-inline cuda?)
             ,(%dot16-f4-inline cuda?)
             ,(%dot16-trit-inline cuda?)
             (kernel ,fn-name
               (((device const float*)             A  (buffer 0))
                ((device const uchar*)             W0 (buffer 1))
                ((device const uchar*)             W1 (buffer 2))
                ((device const uchar*)             W2 (buffer 3))
                ((device const uchar*)             W3 (buffer 4))
                ((device float*)                   C0 (buffer 5))
                ((device float*)                   C1 (buffer 6))
                ((device float*)                   C2 (buffer 7))
                ((device float*)                   C3 (buffer 8))
                ((constant Ptq1StrictMultiParams&) p  (buffer 9))
                (uint2 tgid threadgroup_position_in_grid)
                (uint  tid  thread_index_in_threadgroup)
                (uint  sgid simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               ,@(%ptq1-init-lut-stmts cuda?)
               (decl uint gx (field tgid x))
               (decl uint pi 0)
               (decl uint t0 0)
               (decl uint np 0)
               (if (< gx (field p te0))
                 ((set! pi 0) (set! t0 0) (set! np (field p N0)))
                 ((if (< gx (field p te1))
                    ((set! pi 1) (set! t0 (field p te0)) (set! np (field p N1)))
                    ((if (< gx (field p te2))
                       ((set! pi 2) (set! t0 (field p te1)) (set! np (field p N2)))
                       ((set! pi 3) (set! t0 (field p te2)) (set! np (field p N3))))))))
               (when (>= pi (field p n_projs)) (return))
               (decl (device const uchar*) W (?: (== pi 0) W0 (?: (== pi 1) W1 (?: (== pi 2) W2 W3))))
               (decl (device float*)       C (?: (== pi 0) C0 (?: (== pi 1) C1 (?: (== pi 2) C2 C3))))
               ,@(%ptq1-gemm-core-stmts cuda? bm
                   (gpu-dsl-expr cuda? (- gx t0))
                   (c-ident 'np) (c-ident 'W) (c-ident 'C))))))
    (finalize-staged-gpu-kernel target "ptq1_fused_multi_bm_0ulp" fn-name k-dim cst #t)))

;;; Negative control 1: forbidden fast-math intrinsic (`__expf`) in unified CST.
(def (stage-gpu-negative-mutant-fastmath (target : :symbol)) => c-node
  (let ((cuda? (gpu-target-is-cuda? target)))
    (gpu-dsl-unit portable cuda?
      (kernel kont_bad_fastmath
        (((device float*) X (buffer 0))
         (uint tid thread_index_in_threadgroup))
        (set! (ref X tid) (call __expf (ref X tid)))))))

;;; Negative control 2: FP16 accumulator under an arbitrary variable name (`my_sum`),
;;; caught structurally by `c-cst-audit-0ulp-report` dataflow analysis on the unified CST.
(def (stage-gpu-negative-mutant-fp16-accum (target : :symbol)) => c-node
  (let ((cuda? (gpu-target-is-cuda? target)))
    (gpu-dsl-unit portable cuda?
      (kernel kont_bad_fp16_accum
        (((device float*) X (buffer 0))
         (uint tid thread_index_in_threadgroup))
        (decl half my_sum (half 0.0))
        (set! my_sum (fma (ref X tid) (ref X tid) my_sum))))))

;;; Full 8-kernel 27B cross-backend suite emitted for ANY target (`'apple-metal`, `'cuda-sm89`, `'cuda-sm90`).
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
    (stage-gpu-q2t-fused-swiglu-bm-0ulp target bm hidden-dim)
    (stage-gpu-ptq1-gemm-bm-0ulp target bm hidden-dim)
    (stage-gpu-ptq1-fused-swiglu-bm-0ulp target bm hidden-dim)
    (stage-gpu-ptq1-fused-multi-bm-0ulp target bm hidden-dim)))
