;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Cross-Backend Compile-Time GPU DSL Kernel Synthesizer
;;; (`kernel/tile-pipeline/cross-backend-ast.ss`):
;;;   Authors all 7 flagship 27B 0-ULP GPU kernels using the compile-time hygienic
;;;   `gpu-dsl-unit` macro (`compiler/abi/gpu-dsl.ss`), expanding directly into
;;;   closed typed `gpu-unit-form` values (`compiler/abi/gpu-ast.ss`) and emitting
;;;   BOTH Apple Silicon Metal MSL AND NVIDIA CUDA C++ via `compiler/abi/c-ast.ss`:
;;;     1. `rmsnorm_f32`               (256-thread exact 0-ULP binary tree)
;;;     2. `residual_rmsnorm_f32`      (fused X += Add + 0-ULP RMSNorm)
;;;     3. `head_rmsnorm_f32`          (27B QK-Norm d=256/128/64, 0 barriers)
;;;     4. `q2t_gemm_bm_0ulp`          (4SG=128t NR=2 4KiB TG-LUT float4 Q2T BM in {1,4,8})
;;;     5. `q2t_fused_swiglu_bm_0ulp`  (4SG=128t NR=1 4KiB TG-LUT float4 SwiGLU Q2T)
;;;     6. `ptq1_gemm_bm_0ulp`         (4SG=128t NR=2 5KiB TG-LUT raw 1.75bpw PTQ1_0)
;;;     7. `ptq1_fused_swiglu_bm_0ulp` (4SG=128t NR=1 5KiB TG-LUT raw 1.75bpw PTQ1_0 SwiGLU)
;;;
;;;   Strictly zero `:clan/poo/*` or `:gerbil-parser/*` imports (AOT True-SMP).

(import :tao3k/kontinuum/compiler/abi/gpu-ast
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
         (params
           (if residual?
             (list (gpu-param (gpu-dsl-type (device float*))         'X   '(buffer 0))
                   (gpu-param (gpu-dsl-type (device const float*))   'Add '(buffer 1))
                   (gpu-param (gpu-dsl-type (device const float*))   'W   '(buffer 2))
                   (gpu-param (gpu-dsl-type (device float*))         'Y   '(buffer 3))
                   (gpu-param (gpu-dsl-type (constant RmsParams&))   'p   '(buffer 4))
                   (gpu-param (gpu-dsl-type uint2) 'tgid 'threadgroup_position_in_grid)
                   (gpu-param (gpu-dsl-type uint)  'tid  'thread_index_in_threadgroup))
             (list (gpu-param (gpu-dsl-type (device const float*))   'X   '(buffer 0))
                   (gpu-param (gpu-dsl-type (device const float*))   'W   '(buffer 1))
                   (gpu-param (gpu-dsl-type (device float*))         'Y   '(buffer 2))
                   (gpu-param (gpu-dsl-type (constant RmsParams&))   'p   '(buffer 3))
                   (gpu-param (gpu-dsl-type uint2) 'tgid 'threadgroup_position_in_grid)
                   (gpu-param (gpu-dsl-type uint)  'tid  'thread_index_in_threadgroup))))
         (load-v  (if residual?
                    (gpu-dsl-expr (fadd-rn (ref X (+ row i)) (ref Add (+ row i))))
                    (gpu-dsl-expr (ref X (+ row i)))))
         (store-x (if residual? (gpu-dsl-stmts (set! (ref X (+ row i)) v)) '()))
         (pass1
           (if reg-cache?
             (gpu-dsl-stmts
               (array-decl float rv ,k-elems)
               (unroll-for k ,k-elems
                 (decl uint i (+ tid (* k 256)))
                 (decl float v ,load-v)
                 ,@store-x
                 (set! (ref rv k) v)
                 (set! ss (fadd-rn ss (fmul-rn v v)))))
             (gpu-dsl-stmts
               (pragma-unroll 4)
               (for (decl uint i tid) (< i (u ,dim)) (+= i 256)
                 (decl float v ,load-v)
                 ,@store-x
                 (set! ss (fadd-rn ss (fmul-rn v v)))))))
         (pass2
           (if reg-cache?
             (gpu-dsl-stmts
               (unroll-for k ,k-elems
                 (decl uint i (+ tid (* k 256)))
                 (set! (ref Y (+ row i)) (fmul-rn (fmul-rn (ref rv k) inv) (ref W i)))))
             (gpu-dsl-stmts
               (pragma-unroll 4)
               (for (decl uint i tid) (< i (u ,dim)) (+= i 256)
                 (set! (ref Y (+ row i)) (fmul-rn (fmul-rn (ref X (+ row i)) inv) (ref W i)))))))
         (ast
           (gpu-dsl-unit portable
             (struct RmsParams (uint B) (uint H) (float eps))
             (kernel ,fn-name ,params
               (decl uint b (field tgid x))
               (when (>= b (field p B)) (return))
               (decl ulong row (* (call ulong b) (ul ,dim)))
               (tg-array float sd 256)
               (decl float ss 0.0)
               ,@pass1
               (set! (ref sd tid) ss)
               (simd-tree-reduce-256 sd tid)
               (decl float inv (/ 1.0 (sqrtf (fadd-rn (/ (ref sd (int 0)) (f ,dim)) (field p eps)))))
               ,@pass2))))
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
    (error "Cross-backend head_rmsnorm requires head-dim in {32..256} multiple of 32" head-dim))
  (let* ((k-elems (fxquotient head-dim 32))
         (fn-name (string-append "kont_xast_head_rmsnorm_d" (number->string head-dim)))
         (ast
           (gpu-dsl-unit portable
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
               (warp-reduce-sum-32 ss)
               (decl float tot (warp-bcast ss 0))
               (decl float inv (/ 1.0 (sqrtf (fadd-rn (/ tot (f ,head-dim)) (field p eps)))))
               (unroll-for k ,k-elems
                 (decl uint i (+ lane (* k 32)))
                 (set! (ref X (+ base i)) (fmul-rn (fmul-rn (ref rv k) inv) (ref W i))))))))
    (finalize-staged-gpu-kernel target "head_rmsnorm_f32" fn-name head-dim ast #t)))

;;; =========================================================================
;;; Shared Vectorized FP32 Dot-16 & Cooperative TG-LUT Combinators
;;; =========================================================================

(def (%dot16-f4-inline)
  (gpu-dsl-inline float kont_xast_dot16_f4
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

(def (%q2t-u8-to-f4-inline)
  (gpu-dsl-inline float4 kont_xast_q2t_u8_to_f4 ((uint b))
    (return (q2t-u8-to-f4 b))))

(def (%q2t-simd-unpack word-id v0 v1 v2 v3)
  (gpu-dsl-stmts
    (decl float4 ,v0 (call kont_xast_q2t_u8_to_f4 ,word-id))
    (decl float4 ,v1 (call kont_xast_q2t_u8_to_f4 (shr ,word-id 8)))
    (decl float4 ,v2 (call kont_xast_q2t_u8_to_f4 (shr ,word-id 16)))
    (decl float4 ,v3 (call kont_xast_q2t_u8_to_f4 (shr ,word-id 24)))))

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
  (let* ((fn-name (string-append "kont_xast_q2t_gemm_bm" (number->string bm)
                                 "_k" (number->string k-dim) "_0ulp"))
         (ast
           (gpu-dsl-unit portable
             (struct Q2tGemmParams (uint B) (uint N) (uint K) (uint nb) (ulong sc_offset_u16))
             ,(%q2t-u8-to-f4-inline)
             ,(%dot16-f4-inline)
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
                 ,@(%q2t-simd-unpack (gpu-ident 'w0) 'v00 'v01 'v02 'v03)
                 ,@(%q2t-simd-unpack (gpu-ident 'w1) 'v10 'v11 'v12 'v13)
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
                   (simd-sum-32 r0)
                   (simd-sum-32 r1)
                   (when (== lane 0)
                     (set! (ref C (+ (* (call ulong (+ b0 m)) (call ulong (field p N))) (call ulong rb))) r0)
                     (when has1
                       (set! (ref C (+ (* (call ulong (+ b0 m)) (call ulong (field p N))) (call ulong (+ rb 1)))) r1)))))))))
    (finalize-staged-gpu-kernel target "q2t_gemm_bm_0ulp" fn-name k-dim ast #t)))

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
  (let* ((fn-name (string-append "kont_xast_q2t_swiglu_bm" (number->string bm)
                                 "_k" (number->string k-dim) "_0ulp"))
         (ast
           (gpu-dsl-unit portable
             (struct Q2tSwigluParams (uint B) (uint F) (uint K) (uint nb) (ulong sc_offset_u16))
             ,(%q2t-u8-to-f4-inline)
             ,(%dot16-f4-inline)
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
                 ,@(%q2t-simd-unpack (gpu-ident 'wg) 'g0 'g1 'g2 'g3)
                 ,@(%q2t-simd-unpack (gpu-ident 'wu) 'u0 'u1 'u2 'u3)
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
                   (simd-sum-32 g)
                   (simd-sum-32 u)
                   (when (== lane 0)
                     (decl float sig (/ g (fadd-rn 1.0 (expf (neg g)))))
                     (set! (ref C (+ (* (call ulong (+ b0 m)) (call ulong (field p F))) (call ulong f)))
                       (fmul-rn sig u)))))))))
    (finalize-staged-gpu-kernel target "q2t_fused_swiglu_bm_0ulp" fn-name k-dim ast #t)))

;;; =========================================================================
;;; 6 & 7. Cross-Backend 0-ULP 27B Raw 1.75bpw `PTQ1_0` 5KiB TG-LUT Kernels
;;; =========================================================================

(def (%ptq1-trit-inline)
  (gpu-dsl-inline float kont_xast_ptq1_trit_f32 ((uint b) (uint pw))
    (return (fadd-rn (call float (shr (* (bit-and (* b pw) 255) 3) 8)) -1.0))))

(def (%ptq1-init-lut-stmts)
  (gpu-dsl-stmts
    (tg-array float4 lut4 256)
    (tg-array float  lut1 256)
    (for (decl uint li tid) (< li 256) (+= li 128)
      (set! (ref lut4 li)
        (vec4 (call kont_xast_ptq1_trit_f32 li 1)
              (call kont_xast_ptq1_trit_f32 li 3)
              (call kont_xast_ptq1_trit_f32 li 9)
              (call kont_xast_ptq1_trit_f32 li 27)))
      (set! (ref lut1 li) (call kont_xast_ptq1_trit_f32 li 81)))
    (tg-barrier)))

(def (%ptq1-decode-blk-stmts bp-expr pfx)
  (let* ((mk  (lambda (s) (string->symbol (string-append pfx s))))
         (bp  (mk "bp")) (b0 (mk "b0")) (b1 (mk "b1")) (b2 (mk "b2")) (b3 (mk "b3"))
         (d   (mk "d"))  (p0 (mk "p0")) (p1 (mk "p1")) (p2 (mk "p2"))
         (l3  (mk "l3")) (t3 (mk "t3")) (p3 (mk "p3"))
         (ibp (gpu-ident bp)) (ib0 (gpu-ident b0)) (ib1 (gpu-ident b1))
         (ib2 (gpu-ident b2)) (ib3 (gpu-ident b3)) (il3 (gpu-ident l3)) (it3 (gpu-ident t3)))
    (gpu-dsl-stmts
      (decl (device const uchar*) ,bp ,bp-expr)
      (decl uint ,b0 (call uint (ref ,ibp it2)))
      (decl uint ,b1 (call uint (ref ,ibp (+ it2 1))))
      (decl uint ,b2 (call uint (ref ,ibp (+ 16 it))))
      (decl uint ,b3 (call uint (ref ,ibp (+ 24 (bit-and it 1)))))
      (decl float ,d (f16-bits-to-f32 (bit-or (call uint (ref ,ibp 26)) (shl (call uint (ref ,ibp 27)) 8))))
      (decl float4 ,p0 (ref lut4 ,ib0))
      (decl float4 ,p1 (ref lut4 ,ib1))
      (decl float4 ,p2 (ref lut4 ,ib2))
      (decl float4 ,l3 (ref lut4 ,ib3))
      (decl float  ,t3 (?: (== trit_k 0) (field ,il3 x)
                         (?: (== trit_k 1) (field ,il3 y)
                           (?: (== trit_k 2) (field ,il3 z) (field ,il3 w)))))
      (decl float4 ,p3 (vec4 (ref lut1 ,ib0) (ref lut1 ,ib1) (ref lut1 ,ib2) ,it3)))))

(def (%ptq1-load-y-stmts)
  (gpu-dsl-stmts
    (decl (device const float*) yb (+ A (* (call ulong (+ b0 m)) (call ulong (field p K))) aoff))
    (decl float4 y0a  (vec4 (ref yb it2)       (ref yb (+ 16 it2)) (ref yb (+ 32 it2)) (ref yb (+ 48 it2))))
    (decl float4 y1a  (vec4 (ref yb (+ it2 1)) (ref yb (+ 17 it2)) (ref yb (+ 33 it2)) (ref yb (+ 49 it2))))
    (decl float4 y2a  (vec4 (ref yb (+ 80 it)) (ref yb (+ 88 it))  (ref yb (+ 96 it))  (ref yb (+ 104 it))))
    (decl float4 yrem (vec4 (ref yb (+ 64 it2)) (ref yb (+ 65 it2)) (ref yb (+ 112 it)) (ref yb (+ 120 it))))))

(def (stage-gpu-ptq1-gemm-bm-0ulp (target : :symbol)
                                  (bm : :fixnum := 8)
                                  (k-dim : :fixnum := 5120))
  => staged-gpu-kernel
  (unless (memv bm '(1 4 8))
    (error "stage-gpu-ptq1-gemm-bm-0ulp requires bm in {1, 4, 8}" bm))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-gpu-ptq1-gemm-bm-0ulp requires K multiple of 128" k-dim))
  (let* ((fn-name (string-append "kont_xast_ptq1_gemm_bm" (number->string bm)
                                 "_k" (number->string k-dim) "_0ulp"))
         (ast
           (gpu-dsl-unit portable
             (struct Ptq1GemmParams (uint B) (uint N) (uint K) (uint nb))
             ,(%ptq1-trit-inline)
             ,(%dot16-f4-inline)
             (kernel ,fn-name
               (((device const float*)    A (buffer 0))
                ((device const uchar*)    W (buffer 1))
                ((device float*)          C (buffer 2))
                ((constant Ptq1GemmParams&) p (buffer 3))
                (uint2 tgid threadgroup_position_in_grid)
                (uint  tid  thread_index_in_threadgroup)
                (uint  sgid simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               ,@(%ptq1-init-lut-stmts)
               (decl uint rb (+ (* (field tgid x) 8) (* sgid 2)))
               (decl uint b0 (* (field tgid y) (u ,bm)))
               (when (or (>= rb (field p N)) (>= b0 (field p B))) (return))
               (const-decl bool has1 (< (+ rb 1) (field p N)))
               (decl uint rows (min2 (u ,bm) (- (field p B) b0)))
               (decl uint nb (field p nb))
               (decl ulong row_bytes (* (call ulong nb) (ul 28)))
               (decl uint ix (shr lane 3))
               (decl uint it (bit-and lane 7))
               (decl uint it2 (shl it 1))
               (decl uint trit_k (shr it 1))
               (decl (device const uchar*) w0_row (+ W (* (call ulong rb) row_bytes)))
               (decl (device const uchar*) w1_row (?: has1 (+ w0_row row_bytes) w0_row))
               (array-decl float acc0 ,bm)
               (array-decl float acc1 ,bm)
               (unroll-for m ,bm (set! (ref acc0 m) 0.0) (set! (ref acc1 m) 0.0))
               (for (decl uint ib ix) (< ib nb) (+= ib 4)
                 (decl ulong boff (* (call ulong ib) (ul 28)))
                 (decl ulong aoff (* (call ulong ib) (ul 128)))
                 ,@(%ptq1-decode-blk-stmts (gpu-dsl-expr (+ w0_row boff)) "a_")
                 ,@(%ptq1-decode-blk-stmts (gpu-dsl-expr (+ w1_row boff)) "b_")
                 (unroll-for m ,bm
                   (when (< m rows)
                     ,@(%ptq1-load-y-stmts)
                     (set! (ref acc0 m)
                       (fadd-rn (ref acc0 m) (fmul-rn a_d (call kont_xast_dot16_f4 a_p0 a_p1 a_p2 a_p3 y0a y1a y2a yrem))))
                     (when has1
                       (set! (ref acc1 m)
                         (fadd-rn (ref acc1 m) (fmul-rn b_d (call kont_xast_dot16_f4 b_p0 b_p1 b_p2 b_p3 y0a y1a y2a yrem))))))))
               (unroll-for m ,bm
                 (decl float r0 (ref acc0 m))
                 (decl float r1 (ref acc1 m))
                 (warp-reduce-sum-32 r0)
                 (warp-reduce-sum-32 r1)
                 (when (and (== lane 0) (< m rows))
                   (set! (ref C (+ (* (call ulong (+ b0 m)) (call ulong (field p N))) (call ulong rb))) r0)
                   (when has1
                     (set! (ref C (+ (* (call ulong (+ b0 m)) (call ulong (field p N))) (call ulong (+ rb 1)))) r1))))))))
    (finalize-staged-gpu-kernel target "ptq1_gemm_bm_0ulp" fn-name k-dim ast #t)))

(def (stage-gpu-ptq1-fused-swiglu-bm-0ulp (target : :symbol)
                                          (bm : :fixnum := 8)
                                          (k-dim : :fixnum := 5120))
  => staged-gpu-kernel
  (unless (memv bm '(1 4 8))
    (error "stage-gpu-ptq1-fused-swiglu-bm-0ulp requires bm in {1, 4, 8}" bm))
  (unless (and (fx> k-dim 0) (fx= (fxmodulo k-dim 128) 0))
    (error "stage-gpu-ptq1-fused-swiglu-bm-0ulp requires K multiple of 128" k-dim))
  (let* ((fn-name (string-append "kont_xast_ptq1_swiglu_bm" (number->string bm)
                                 "_k" (number->string k-dim) "_0ulp"))
         (ast
           (gpu-dsl-unit portable
             (struct Ptq1SwigluParams (uint B) (uint F) (uint K) (uint nb))
             ,(%ptq1-trit-inline)
             ,(%dot16-f4-inline)
             (kernel ,fn-name
               (((device const float*)      A  (buffer 0))
                ((device const uchar*)      Wg (buffer 1))
                ((device const uchar*)      Wu (buffer 2))
                ((device float*)            C  (buffer 3))
                ((constant Ptq1SwigluParams&) p (buffer 4))
                (uint2 tgid threadgroup_position_in_grid)
                (uint  tid  thread_index_in_threadgroup)
                (uint  sgid simdgroup_index_in_threadgroup)
                (uint  lane thread_index_in_simdgroup))
               ,@(%ptq1-init-lut-stmts)
               (decl uint f (+ (* (field tgid x) 4) sgid))
               (decl uint b0 (* (field tgid y) (u ,bm)))
               (when (or (>= f (field p F)) (>= b0 (field p B))) (return))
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
                 ,@(%ptq1-decode-blk-stmts (gpu-dsl-expr (+ wg_row boff)) "g_")
                 ,@(%ptq1-decode-blk-stmts (gpu-dsl-expr (+ wu_row boff)) "u_")
                 (unroll-for m ,bm
                   (when (< m rows)
                     ,@(%ptq1-load-y-stmts)
                     (set! (ref acc_g m)
                       (fadd-rn (ref acc_g m) (fmul-rn g_d (call kont_xast_dot16_f4 g_p0 g_p1 g_p2 g_p3 y0a y1a y2a yrem))))
                     (set! (ref acc_u m)
                       (fadd-rn (ref acc_u m) (fmul-rn u_d (call kont_xast_dot16_f4 u_p0 u_p1 u_p2 u_p3 y0a y1a y2a yrem)))))))
               (unroll-for m ,bm
                 (decl float g (ref acc_g m))
                 (decl float u (ref acc_u m))
                 (warp-reduce-sum-32 g)
                 (warp-reduce-sum-32 u)
                 (when (and (== lane 0) (< m rows))
                   (decl float sig (/ g (fadd-rn 1.0 (expf (neg g)))))
                   (set! (ref C (+ (* (call ulong (+ b0 m)) (call ulong (field p F))) (call ulong f)))
                     (fmul-rn sig u))))))))
    (finalize-staged-gpu-kernel target "ptq1_fused_swiglu_bm_0ulp" fn-name k-dim ast #t)))

;;; Negative control 1: forbidden fast-math intrinsic (`__expf`) in typed AST.
(def (stage-gpu-negative-mutant-fastmath (target : :symbol)) => gpu-unit-form
  (gpu-dsl-unit portable
    (kernel kont_bad_fastmath
      (((device float*) X (buffer 0))
       (uint tid thread_index_in_threadgroup))
      (set! (ref X tid) (call __expf (ref X tid))))))

;;; Negative control 2: FP16 accumulator under an arbitrary variable name (`my_sum`),
;;; caught structurally by `gpu-ast-audit-0ulp-report` dataflow analysis.
(def (stage-gpu-negative-mutant-fp16-accum (target : :symbol)) => gpu-unit-form
  (gpu-dsl-unit portable
    (kernel kont_bad_fp16_accum
      (((device float*) X (buffer 0))
       (uint tid thread_index_in_threadgroup))
      (decl half my_sum (half 0.0))
      (set! my_sum (fma (ref X tid) (ref X tid) my_sum)))))

;;; Full 7-kernel 27B cross-backend suite emitted for ANY target (`'apple-metal`, `'cuda-sm89`, `'cuda-sm90`).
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
    (stage-gpu-ptq1-fused-swiglu-bm-0ulp target bm hidden-dim)))
