;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time Hygienic GPU-DSL Frontier 0-ULP Fused Kernels
;;; (`kernel/tile-pipeline/features/decode-ssm-ast/fused-ext-ast.ss`, ADR-0035 / ADR-0038 / ADR-0071):
;;;   Single-source replacement for `csrc/backends/metal/shaders_fused_ext.h`
;;;   eliminating all C++ templates and preprocessor macros via Scheme-level
;;;   parametric `gpu-dsl` AST emitters:
;;;     - Structs: `ExtFusedSwigluParams`, `ExtFusedMultiProjParams`
;;;     - Shared helper: `kont_select_multi_proj` (exact cross-module signature)
;;;     - Zero-spill fused `Gate + Up + SwiGLU` (`8x32` BK=64 & `16x64` BK=32)
;;;       across all 7 extended dtypes (`bf16`, `fp8_e4m3`, `q8_0`, `q4_k`,
;;;       `q6_k`, `mxfp4`, `ptq1_0`)
;;;     - Fused multi-output projection (`8x32`, `16x64`, `32x64`) x 7 dtypes
;;;       reusing `emit-ext-gemm-{8x32,16x64,32x64}-stmts` verbatim (35 kernels).
;;;
;;; Compiled AOT Actor-Fanout & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
        :tao3k/kontinuum/kernel/tile-pipeline/features/unary-quant-ast/quant-ext-ast)

(export +ext-fused-swiglu-params-cst+
        +ext-fused-multi-proj-params-cst+
        +kont-select-multi-proj-cst+
        stage-msl-ext-fused-swiglu
        stage-msl-ext-fused-multi
        stage-fused-ext-kernel-entries
        emit-fused-ext-msl)

;;; =========================================================================
;;; 1. Parameter Structs & Shared `kont_select_multi_proj` Helper
;;; =========================================================================

(def +ext-fused-swiglu-params-cst+
  (car (gpu-dsl-stmts #f
         (struct ExtFusedSwigluParams
           (ulong scale_off_gate) (ulong scale_off_up)
           (uint B) (uint F) (uint H) (uint _pad)))))

(def +ext-fused-multi-proj-params-cst+
  (c-struct 'ExtFusedMultiProjParams
    (list (c-struct-field (c-type-spec '() 'ulong) 'scale_off 4)
          (c-struct-field (c-type-spec '() 'uint)  'N 4)
          (c-struct-field (c-type-spec '() 'uint)  'tile_end 4)
          (c-struct-field (c-type-spec '() 'uint)  'B)
          (c-struct-field (c-type-spec '() 'uint)  'K)
          (c-struct-field (c-type-spec '() 'uint)  'n_projs)
          (c-struct-field (c-type-spec '() 'uint)  '_pad))))

;; Construct MSL `thread device [const] T*&` pointer-reference parameter types.
(def (%thread-dev-ptr-ref-type (const? : :boolean) (base : :symbol)) => c-node
  (make-c-node 'TypeSpec
    (append (list (c-tok-ident 'thread) (c-tok-ident 'device))
            (if const? (list (c-tok-ident 'const)) '())
            (list (make-c-field 'base (list (c-tok-ident base)))
                  (c-tok-punct "*")
                  (c-tok-punct "&")))))

(def +kont-select-multi-proj-cst+
  (c-inline-fn #f
    (c-lower-type-spec 'void #f)
    'kont_select_multi_proj
    (list (c-lower-param '(device const uchar*) 'W0 #f #f #f)
          (c-lower-param '(device const uchar*) 'W1 #f #f #f)
          (c-lower-param '(device const uchar*) 'W2 #f #f #f)
          (c-lower-param '(device const uchar*) 'W3 #f #f #f)
          (c-lower-param '(device float*) 'C0 #f #f #f)
          (c-lower-param '(device float*) 'C1 #f #f #f)
          (c-lower-param '(device float*) 'C2 #f #f #f)
          (c-lower-param '(device float*) 'C3 #f #f #f)
          (c-lower-param '(constant ExtFusedMultiProjParams&) 'p #f #f #f)
          (c-lower-param 'uint 'tgid_x #f #f #f)
          (c-param (%thread-dev-ptr-ref-type #t 'uchar) 'W_sel #f)
          (c-param (%thread-dev-ptr-ref-type #f 'float) 'C_sel #f)
          (c-lower-param '(thread Q4GemmParams&) 'gp #f #f #f)
          (c-lower-param '(thread uint&) 'local_tgid_x #f #f #f))
    (gpu-dsl-stmts #f
      (decl uint pi 0)
      (decl uint t0 0)
      (if (< tgid_x (ref (field p tile_end) 0))
        ((set! pi 0) (set! t0 0))
        ((if (< tgid_x (ref (field p tile_end) 1))
           ((set! pi 1) (set! t0 (ref (field p tile_end) 0)))
           ((if (< tgid_x (ref (field p tile_end) 2))
              ((set! pi 2) (set! t0 (ref (field p tile_end) 1)))
              ((set! pi 3) (set! t0 (ref (field p tile_end) 2))))))))
      (set! W_sel (?: (== pi 0) W0 (?: (== pi 1) W1 (?: (== pi 2) W2 W3))))
      (set! C_sel (?: (== pi 0) C0 (?: (== pi 1) C1 (?: (== pi 2) C2 C3))))
      (set! (field gp qs_offset_bytes) (ref (field p scale_off) pi))
      (set! (field gp B) (field p B))
      (set! (field gp N) (ref (field p N) pi))
      (set! (field gp K) (field p K))
      (set! (field gp _pad) 0)
      (set! local_tgid_x (- tgid_x t0)))))

(def (%fe-finalize (op : :string) (fn-name : :string) (dim : :fixnum)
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
        (error "fused-ext-ast exceeded 32KB TG SRAM ceiling" fn-name sram))
      (unless (null? viols)
        (error "fused-ext-ast failed Audit0ULP check" fn-name viols))
      (let* ((src (c-tree->string cst))
             (dig (number->string (msl-string-fnv64 src) 16)))
        (make-staged-msl-kernel op fn-name dim sram dig
                                (string-append fn-name "-" dig)
                                src (list 'c-unit cst) #t)))))

;;; =========================================================================
;;; 2. Zero-Spill BK=64 / BK=32 Fused `Gate + Up + SwiGLU` Bodies
;;; =========================================================================

(def (%init-acc-stmts (names : :list))
  (map (lambda (nm)
         (gpu-dsl-stmt #f
           (decl simdgroup_float8x8 ,nm (call-t make_filled_simdgroup_matrix (float 8 8) 0.0))))
       names))

(def (%swiglu-8x32-epilogue-stmts)
  (gpu-dsl-stmts #f
    (decl (threadgroup float*) sGate (addr (ref2 sW 0 0)))
    (decl (threadgroup float*) sUp (+ sGate 256))
    (call-stmt simdgroup_store acc_g (+ sGate sg_n) 32)
    (call-stmt simdgroup_store acc_u (+ sUp sg_n) 32)
    (tg-barrier)
    (when va
      (decl uint co (shl (bit-and tid 15) 1))
      (when (< (+ n0 co) (field p F))
        (decl float g (ref sGate (+ (* r_a 32) co)))
        (decl float u (ref sUp (+ (* r_a 32) co)))
        (set! (ref HB (+ (* (call ulong bg) (call ulong (field p F))) (call ulong (+ n0 co))))
              (* (/ g (+ 1.0 (expf (neg g)))) u)))
      (when (< (+ n0 co 1) (field p F))
        (decl float g (ref sGate (+ (* r_a 32) co 1)))
        (decl float u (ref sUp (+ (* r_a 32) co 1)))
        (set! (ref HB (+ (* (call ulong bg) (call ulong (field p F))) (call ulong (+ n0 co 1))))
              (* (/ g (+ 1.0 (expf (neg g)))) u))))))

(def (%emit-ext-fused-swiglu-8x32-stmts (loader-sym : :symbol))
  (gpu-dsl-stmts #f
    (tg-array2 float sA 8 68)
    (tg-array2 float sW 32 68)
    (decl uint b0 (* (field tgid y) 8))
    (decl uint n0 (* (field tgid x) 32))
    (when (or (>= b0 (field p B)) (>= n0 (field p F))) (return))
    ,@(%init-acc-stmts '(acc_g acc_u))
    (decl uint sg_n (* sg 8))
    (decl uint r_a (shr tid 4))
    (decl uint ca0 (shl (bit-and tid 15) 2))
    (decl uint bg (+ b0 r_a))
    (decl bool va (< bg (field p B)))
    (when (== va false)
      (set! (deref-cast (threadgroup float4*) (addr (ref2 sA r_a ca0))) (call float4 0.0)))
    (decl uint r_w (shr tid 2))
    (decl uint bi (bit-and (shr tid 1) 1))
    (decl uint hw (bit-and tid 1))
    (decl uint ng (+ n0 r_w))
    (for (decl uint k_base 0) (< k_base (field p H)) (+= k_base 64)
      (when va
        (if (and (== (bit-and (field p H) 3) 0) (< (+ k_base ca0 3) (field p H)))
          ((set! (deref-cast (threadgroup float4*) (addr (ref2 sA r_a ca0)))
                 (deref-cast (device const float4*) (+ A (* (call ulong bg) (call ulong (field p H))) (call ulong (+ k_base ca0))))))
          ((for (decl uint j 0) (< j 4) (++ j)
             (set! (ref2 sA r_a (+ ca0 j))
                   (?: (< (+ k_base ca0 j) (field p H))
                       (ref A (+ (* (call ulong bg) (call ulong (field p H))) (call ulong (+ k_base ca0 j))))
                       0.0))))))
      (decl uint kb32 (+ k_base (shl bi 5)))
      (decl uint sw_c (+ (shl bi 5) (shl hw 4)))
      (call-stmt ,loader-sym W_gate (field p scale_off_gate) ng (field p F) kb32 (field p H) hw (addr (ref2 sW r_w sw_c)))
      (tg-barrier)
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 64) (+= ks 8)
        (decl simdgroup_float8x8 a_m) (decl simdgroup_float8x8 w_m)
        (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) 68)
        (call-stmt simdgroup_load w_m (addr (ref2 sW sg_n ks)) 68 (call ulong2 0 0) true)
        (call-stmt simdgroup_multiply_accumulate acc_g a_m w_m acc_g))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
      (call-stmt ,loader-sym W_up (field p scale_off_up) ng (field p F) kb32 (field p H) hw (addr (ref2 sW r_w sw_c)))
      (call-stmt simdgroup_barrier mem_flags::mem_threadgroup)
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 64) (+= ks 8)
        (decl simdgroup_float8x8 a_m) (decl simdgroup_float8x8 w_m)
        (call-stmt simdgroup_load a_m (addr (ref2 sA 0 ks)) 68)
        (call-stmt simdgroup_load w_m (addr (ref2 sW sg_n ks)) 68 (call ulong2 0 0) true)
        (call-stmt simdgroup_multiply_accumulate acc_u a_m w_m acc_u))
      (tg-barrier))
    ,@(%swiglu-8x32-epilogue-stmts)))

(def (%swiglu-16x64-mma-pass (a00 : :symbol) (a01 : :symbol) (a10 : :symbol) (a11 : :symbol))
  (let ((c00 (c-ident a00)) (c01 (c-ident a01)) (c10 (c-ident a10)) (c11 (c-ident a11)))
    (gpu-dsl-stmts #f
      (pragma-unroll)
      (for (decl uint ks 0) (< ks 32) (+= ks 8)
        (decl simdgroup_float8x8 a0) (decl simdgroup_float8x8 a1)
        (decl simdgroup_float8x8 w0) (decl simdgroup_float8x8 w1)
        (call-stmt simdgroup_load a0 (addr (ref2 sA 0 ks)) 36)
        (call-stmt simdgroup_load a1 (addr (ref2 sA 8 ks)) 36)
        (call-stmt simdgroup_load w0 (addr (ref2 sW (+ sg_n 0) ks)) 36 (call ulong2 0 0) true)
        (call-stmt simdgroup_load w1 (addr (ref2 sW (+ sg_n 8) ks)) 36 (call ulong2 0 0) true)
        (call-stmt simdgroup_multiply_accumulate ,c00 a0 w0 ,c00)
        (call-stmt simdgroup_multiply_accumulate ,c01 a0 w1 ,c01)
        (call-stmt simdgroup_multiply_accumulate ,c10 a1 w0 ,c10)
        (call-stmt simdgroup_multiply_accumulate ,c11 a1 w1 ,c11)))))

(def (%swiglu-16x64-epilogue-stmts)
  (gpu-dsl-stmts #f
    (decl (threadgroup float*) sGate (addr (ref2 sW 0 0)))
    (decl (threadgroup float*) sUp (+ sGate 1024))
    (call-stmt simdgroup_store g00 (+ sGate (* 0 64) sg_n 0) 64)
    (call-stmt simdgroup_store g01 (+ sGate (* 0 64) sg_n 8) 64)
    (call-stmt simdgroup_store g10 (+ sGate (* 8 64) sg_n 0) 64)
    (call-stmt simdgroup_store g11 (+ sGate (* 8 64) sg_n 8) 64)
    (call-stmt simdgroup_store u00 (+ sUp (* 0 64) sg_n 0) 64)
    (call-stmt simdgroup_store u01 (+ sUp (* 0 64) sg_n 8) 64)
    (call-stmt simdgroup_store u10 (+ sUp (* 8 64) sg_n 0) 64)
    (call-stmt simdgroup_store u11 (+ sUp (* 8 64) sg_n 8) 64)
    (tg-barrier)
    (when va
      (decl uint co (shl (bit-and tid 7) 3))
      (for (decl uint j 0) (< j 8) (++ j)
        (decl uint c (+ co j))
        (when (< (+ n0 c) (field p F))
          (decl float g (ref sGate (+ (* ra 64) c)))
          (decl float u (ref sUp (+ (* ra 64) c)))
          (set! (ref HB (+ (* (call ulong bg) (call ulong (field p F))) (call ulong (+ n0 c))))
                (* (/ g (+ 1.0 (expf (neg g)))) u)))))))

(def (%emit-ext-fused-swiglu-16x64-stmts (loader-sym : :symbol))
  (gpu-dsl-stmts #f
    (tg-array2 float sA 16 36)
    (tg-array2 float sW 64 36)
    (decl uint b0 (* (field tgid y) 16))
    (decl uint n0 (* (field tgid x) 64))
    (when (or (>= b0 (field p B)) (>= n0 (field p F))) (return))
    ,@(%init-acc-stmts '(g00 g01 g10 g11 u00 u01 u10 u11))
    (decl uint sg_n (* sg 16))
    (decl uint ra (shr tid 3))
    (decl uint ca (shl (bit-and tid 7) 2))
    (decl uint bg (+ b0 ra))
    (decl bool va (< bg (field p B)))
    (when (== va false)
      (set! (deref-cast (threadgroup float4*) (addr (ref2 sA ra ca))) (call float4 0.0)))
    (decl uint rw (shr tid 1))
    (decl uint hw (bit-and tid 1))
    (decl uint ng (+ n0 rw))
    (for (decl uint k_base 0) (< k_base (field p H)) (+= k_base 32)
      (when va
        (if (and (== (bit-and (field p H) 3) 0) (< (+ k_base ca 3) (field p H)))
          ((set! (deref-cast (threadgroup float4*) (addr (ref2 sA ra ca)))
                 (deref-cast (device const float4*) (+ A (* (call ulong bg) (call ulong (field p H))) (call ulong (+ k_base ca))))))
          ((for (decl uint j 0) (< j 4) (++ j)
             (set! (ref2 sA ra (+ ca j))
                   (?: (< (+ k_base ca j) (field p H))
                       (ref A (+ (* (call ulong bg) (call ulong (field p H))) (call ulong (+ k_base ca j))))
                       0.0))))))
      (call-stmt ,loader-sym W_gate (field p scale_off_gate) ng (field p F) k_base (field p H) hw (addr (ref2 sW rw (shl hw 4))))
      (tg-barrier)
      ,@(%swiglu-16x64-mma-pass 'g00 'g01 'g10 'g11)
      (tg-barrier)
      (call-stmt ,loader-sym W_up (field p scale_off_up) ng (field p F) k_base (field p H) hw (addr (ref2 sW rw (shl hw 4))))
      (tg-barrier)
      ,@(%swiglu-16x64-mma-pass 'u00 'u01 'u10 'u11)
      (tg-barrier))
    ,@(%swiglu-16x64-epilogue-stmts)))

;;; =========================================================================
;;; 3. Kernel Stagers & Module-Level Bundle Emitter
;;; =========================================================================

(def +fused-swiglu-params+
  '(((device const float*) A (buffer 0))
    ((device const uchar*) W_gate (buffer 1))
    ((device const uchar*) W_up (buffer 2))
    ((device float*) HB (buffer 3))
    ((constant ExtFusedSwigluParams&) p (buffer 4))
    (uint2 tgid threadgroup_position_in_grid)
    (uint tid thread_index_in_threadgroup)
    (uint sg simdgroup_index_in_threadgroup)))

(def +fused-multi-params+
  '(((device const float*) A (buffer 0))
    ((device const uchar*) W0 (buffer 1))
    ((device const uchar*) W1 (buffer 2))
    ((device const uchar*) W2 (buffer 3))
    ((device const uchar*) W3 (buffer 4))
    ((device float*) C0 (buffer 5))
    ((device float*) C1 (buffer 6))
    ((device float*) C2 (buffer 7))
    ((device float*) C3 (buffer 8))
    ((constant ExtFusedMultiProjParams&) p (buffer 9))
    (uint2 tgid threadgroup_position_in_grid)
    (uint tid thread_index_in_threadgroup)
    (uint sg simdgroup_index_in_threadgroup)))

(def (stage-msl-ext-fused-swiglu (dtype : :symbol) (shape : :symbol)) => staged-msl-kernel
  (let* ((pair (assq dtype +ext-quant-dtypes+))
         (loader-sym (if pair (cdr pair) (error "Unknown ext fused swiglu dtype" dtype)))
         (fn-name (string-append "kont_msl_ext_fused_swiglu_" (symbol->string dtype) "_" (symbol->string shape)))
         (body (case shape
                 ((8x32)  (%emit-ext-fused-swiglu-8x32-stmts loader-sym))
                 ((16x64) (%emit-ext-fused-swiglu-16x64-stmts loader-sym))
                 (else (error "Unknown ext fused swiglu shape" shape)))))
    (%fe-finalize fn-name fn-name 4096 (list +ext-fused-swiglu-params-cst+) +fused-swiglu-params+ body)))

(def (stage-msl-ext-fused-multi (dtype : :symbol) (shape : :symbol)) => staged-msl-kernel
  (let* ((pair (assq dtype +ext-quant-dtypes+))
         (loader-sym (if pair (cdr pair) (error "Unknown ext fused multi dtype" dtype)))
         (fn-name (string-append "kont_msl_ext_fused_multi_" (symbol->string dtype) "_" (symbol->string shape)))
         (tgy (gpu-dsl-expr #f (field tgid y)))
         (gemm-stmts (case shape
                       ((8x32)  (emit-ext-gemm-8x32-stmts loader-sym (c-ident 'W_sel) (c-ident 'C_sel) (c-ident 'gp) (c-ident 'lx) tgy))
                       ((16x64) (emit-ext-gemm-16x64-stmts loader-sym (c-ident 'W_sel) (c-ident 'C_sel) (c-ident 'gp) (c-ident 'lx) tgy))
                       ((32x64) (emit-ext-gemm-32x64-stmts loader-sym (c-ident 'W_sel) (c-ident 'C_sel) (c-ident 'gp) (c-ident 'lx) tgy))
                       (else (error "Unknown ext fused multi shape" shape)))))
    (%fe-finalize fn-name fn-name 4096
      (list +ext-fused-multi-proj-params-cst+ +kont-select-multi-proj-cst+)
      +fused-multi-params+
      (gpu-dsl-stmts #f
        (decl (device const uchar*) W_sel)
        (decl (device float*) C_sel)
        (decl Q4GemmParams gp)
        (decl uint lx)
        (call-stmt kont_select_multi_proj W0 W1 W2 W3 C0 C1 C2 C3 p (field tgid x) W_sel C_sel gp lx)
        ,@gemm-stmts))))

(def (stage-fused-ext-kernel-entries) => :list
  (let ((all (apply append
               (map (lambda (dt-pair)
                      (let ((dt (car dt-pair)))
                        (list (stage-msl-ext-fused-swiglu dt '8x32)
                              (stage-msl-ext-fused-swiglu dt '16x64)
                              (stage-msl-ext-fused-multi  dt '8x32)
                              (stage-msl-ext-fused-multi  dt '16x64)
                              (stage-msl-ext-fused-multi  dt '32x64))))
                    +ext-quant-dtypes+))))
    (map (lambda (k) (cons k (staged-msl-kernel-fn-name k))) all)))

(def (emit-fused-ext-msl) => :string
  (c-tree->string
    (c-translation-unit
      (append (list +ext-fused-swiglu-params-cst+
                    +ext-fused-multi-proj-params-cst+
                    +kont-select-multi-proj-cst+)
              (apply append
                (map (lambda (entry)
                       (filter (lambda (n) (c-node-of? n 'KernelDecl))
                               (c-node-children (staged-msl-kernel->c-unit (car entry)))))
                     (stage-fused-ext-kernel-entries)))))))
