;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Cross-Backend GPU DSL Core, RMSNorm & Q2T Kernels
;;; (`kernel/tile-pipeline/features/msl-staging/cross-backend-ast-kernels.ss`, split from `cross-backend-ast.ss`):
;;;   Defines `staged-gpu-kernel`, `finalize-staged-gpu-kernel`, shared schedule
;;;   combinators, and flagship kernels 1–5 (RMSNorm, Residual RMSNorm, Head
;;;   RMSNorm, Q2T GEMM, Q2T Fused SwiGLU).
;;;   Re-exported transparently by `kernel/tile-pipeline/features/msl-staging/cross-backend-ast.ss`.

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging)

(export (struct-out staged-gpu-kernel)
        gpu-target-is-cuda?
        gpu-ast-audit-0ulp-clean?
        gpu-ast-audit-0ulp-report
        gpu-ast-static-sram-bytes
        finalize-staged-gpu-kernel
        %warp-xor-reduce
        %dot16-f4-inline
        stage-gpu-rmsnorm-f32
        stage-gpu-residual-rmsnorm-f32
        stage-gpu-head-rmsnorm-f32
        stage-gpu-q2t-gemm-bm-0ulp
        stage-gpu-q2t-fused-swiglu-bm-0ulp)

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
