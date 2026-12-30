;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Single-Grammar C11 / Metal MSL / CUDA Lowering (`compiler/abi/c-ast.ss`):
;;;   Lowers ALL C surfaces in Kontinuum into ONE canonical `compiler/abi/c/` CST:
;;;     1. C11 headers (`c-header->c-tree`, `render-c-ast` — zero raw `display`!)
;;;     2. Compile-time hygienic GPU DSL (`compiler/abi/gpu-dsl.ss`)
;;;     3. Portable & Legacy S-expression GPU IR (`tile-lang`, `msl-staging.ss`, `ssm-ast.ss`)
;;; Compiled AOT Actor-Fanout AST module (composable with POO prototypes & `:gerbil-parser`).

(import "./c/tree.ss")

(export
  c-header->c-tree
  render-c-ast
  c-flatten-stmts
  c-fmt-float
  c-lower-lit
  c-target-type-sym
  c-parse-type-tokens
  c-lower-type-spec
  c-lower-param
  c-lower-cuda-builtins
  c-lower-unary
  c-lower-binary
  c-lower-fma
  c-lower-vec4
  c-lower-cast
  c-lower-call
  c-lower-call-t
  c-lower-decl
  c-lower-array-decl
  c-lower-const-static-array
  c-lower-assign-stmt
  c-lower-inc-stmt
  c-lower-call-stmt
  c-lower-barrier
  c-lower-pragma-unroll
  c-lower-unroll-for
  c-lower-kernel
  c-lower-vendor-kernel
  c-lower-unit
  sexpr->c-tree
  tile-kernel-ast->c-tree
  render-msl-ast
  render-cuda-ast
  render-gpu-ast
  c-gpu-builtin-attr?
  c-binary-op-known?
  c-unit-kind-known?
  c-ast-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

;; Load-time immutable O(1) eq? LUTs for hot-path C/MSL/CUDA lowering.
(def +cuda-type-sym-lut+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (p) (hash-put! ht (car p) (cdr p)))
      '((uchar . uint8_t) (ushort . uint16_t) (uint . uint32_t) (ulong . uint64_t)))
    ht))

(def +c-space-token-lut+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (p) (hash-put! ht (car p) (cdr p)))
      '((device . device) (constant . constant) (threadgroup . threadgroup)
        (thread . thread) (__gm__ . __gm__) (__ubuf__ . __ubuf__)
        (__cbuf__ . __cbuf__) (__ca__ . __ca__) (__cb__ . __cb__) (__cc__ . __cc__)
        (vk-ssbo-ro . vk_ssbo_ro) (vk-ssbo-rw . vk_ssbo_rw)
        (vk-shared-ro . vk_shared_ro) (vk-shared-rw . vk_shared_rw) (vk-push . vk_push)))
    ht))

(def +gpu-builtin-attr-set+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (a) (hash-put! ht a #t))
      '(threadgroup_position_in_grid thread_position_in_grid
        thread_index_in_threadgroup thread_position_in_threadgroup
        simdgroup_index_in_threadgroup thread_index_in_simdgroup
        simdgroups_per_threadgroup threads_per_threadgroup threadgroups_per_grid))
    ht))

(def +c-binary-op-lut+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (p) (hash-put! ht (car p) (cdr p)))
      '((bit-and . "&") (bit-or . "|") (bit-xor . "^") (shl . "<<") (shr . ">>")
        (and . "&&") (or . "||") (+ . "+") (- . "-") (* . "*") (/ . "/") (% . "%")
        (== . "==") (!= . "!=") (> . ">") (>= . ">=") (< . "<") (<= . "<=")))
    ht))

(def +c-unit-kind-lut+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (p) (hash-put! ht (car p) (cdr p)))
      '((gpu-unit . portable) (msl-unit . msl) (cuda-unit . cuda)
        (ascend-unit . ascend) (vulkan-unit . vulkan)))
    ht))

(def (c-gpu-builtin-attr? sym) => :boolean
  (and (symbol? sym) (hash-ref +gpu-builtin-attr-set+ sym #f) #t))

(def (c-binary-op-known? op) => :boolean
  (and (symbol? op)
       (or (hash-ref +c-binary-op-lut+ op #f)
           (memq op '(warp-shfl-down warp-shfl-xor warp-bcast fadd-rn fmul-rn min2)))
       #t))

(def (c-unit-kind-known? sym) => :boolean
  (and (symbol? sym) (hash-ref +c-unit-kind-lut+ sym #f) #t))

(def (c-ast-sealed?) => :boolean
  (and (fx= (hash-length +cuda-type-sym-lut+) 4)
       (fx= (hash-length +c-space-token-lut+) 15)
       (fx= (hash-length +gpu-builtin-attr-set+) 9)
       (fx= (hash-length +c-binary-op-lut+) 18)
       (fx= (hash-length +c-unit-kind-lut+) 5)))

;;; =========================================================================
;;; 1. Shared Literal, Type & Target-Lowering Combinators -> `c/tree.ss` CST
;;; =========================================================================

(def (c-fmt-float (x : :real) (suffix : :string)) => :string
  (unless (finite? x) (error "c-fmt-float: non-finite float literal" x))
  ;; Gambit formats 0.5 as ".5" and 1.0 as "1."; normalize to canonical C11 "0.5f" / "1.0f".
  (let* ((raw (number->string (exact->inexact x)))
         (n   (string-length raw))
         (s0  (cond
                ((and (fx> n 0) (char=? (string-ref raw 0) #\.))
                 (string-append "0" raw))
                ((and (fx> n 1) (char=? (string-ref raw 0) #\-) (char=? (string-ref raw 1) #\.))
                 (string-append "-0" (substring raw 1 n)))
                (else raw)))
         (m   (string-length s0)))
    (string-append s0 (if (and (fx> m 0) (char=? (string-ref s0 (fx- m 1)) #\.)) "0" "") suffix)))

(def (c-lower-lit (kind : :symbol) val (cuda? : :boolean := #f)) => c-node
  (using (r (case kind
              ((u)
               (unless (and (integer? val) (exact? val) (>= val 0))
                 (error "c-lower-lit: unsigned literal requires non-negative exact integer" val))
               (c-number (string-append (number->string val) "u")))
              ((ul)
               (unless (and (integer? val) (exact? val) (>= val 0))
                 (error "c-lower-lit: unsigned long literal requires non-negative exact integer" val))
               (c-number (string-append (number->string val) (if cuda? "ULL" "ul"))))
              ((int)
               (unless (and (integer? val) (exact? val))
                 (error "c-lower-lit: int literal requires exact integer" val))
               (if (< val 0)
                 (c-unary "-" (c-number (number->string (- val))))
                 (c-number (number->string val))))
              ((f)    (c-number (c-fmt-float val "f")))
              ((half) (if cuda?
                        (c-call '__float2half (list (c-number (c-fmt-float val "f"))))
                        (c-number (c-fmt-float val "h"))))
              (else   (error "Unsupported C literal kind" kind val))) :- c-node)
    r))

(def (%flatten-stmts-into xs acc)
  (let lp ((rem xs) (a acc))
    (cond
      ((null? rem) a)
      ((c-node? (car rem)) (lp (cdr rem) (cons (car rem) a)))
      ((list? (car rem))   (lp (cdr rem) (%flatten-stmts-into (car rem) a)))
      (else (error "Expected c-node or list of c-nodes" (car rem))))))

(def (c-flatten-stmts (xs : :list)) => :list
  (reverse (%flatten-stmts-into xs '())))

(def (c-target-type-sym (sym : :symbol) (cuda? : :boolean)) => :symbol
  (if cuda? (hash-ref +cuda-type-sym-lut+ sym sym) sym))

(def (%strip-ptr-suffix (sym : :symbol))
  (let* ((s (symbol->string sym)) (n (string-length s)))
    (cond
      ((and (fx> n 1) (char=? (string-ref s (fx- n 1)) #\*))
       (values (string->symbol (substring s 0 (fx- n 1))) '*))
      ((and (fx> n 1) (char=? (string-ref s (fx- n 1)) #\&))
       (values (string->symbol (substring s 0 (fx- n 1))) '&))
      (else (values sym #f)))))

(def (%normalize-space-token tok)
  (and (symbol? tok) (hash-ref +c-space-token-lut+ tok #f)))

(def (c-parse-type-tokens ty)
  (let lp ((xs (if (pair? ty) ty (list ty)))
           (space #f) (const? #f) (vol? #f) (base #f) (pr #f))
    (if (null? xs)
      (begin (unless base (error "C/GPU type missing base identifier" ty))
             (values space const? vol? base pr))
      (let* ((tok (car xs))
             (sp  (%normalize-space-token tok)))
        (cond
          (sp                  (lp (cdr xs) sp const? vol? base pr))
          ((eq? tok 'const)    (lp (cdr xs) space #t vol? base pr))
          ((eq? tok 'volatile) (lp (cdr xs) space const? #t base pr))
          ((eq? tok '*)        (lp (cdr xs) space const? vol? base '*))
          ((eq? tok '&)        (lp (cdr xs) space const? vol? base '&))
          ((symbol? tok)
           (let-values (((cb suf) (%strip-ptr-suffix tok)))
             (lp (cdr xs) space const? vol? cb (or pr suf))))
          (else (error "Unsupported C/GPU type token" tok ty)))))))

(def (c-lower-type-spec ty (cuda? : :boolean) (strip-ref? : :boolean := #f) (restrict-ptr? : :boolean := #f))
  => c-node
  (let-values (((space const? vol? base pr) (c-parse-type-tokens ty)))
    (let* ((quals  (append (if (and (not cuda?) space) (list space) '())
                           (if vol?   '(volatile) '())
                           (if const? '(const)    '())))
           (tbase  (c-target-type-sym base cuda?))
           (eff-pr (if (and strip-ref? (eq? pr '&)) #f pr)))
      (c-type-spec quals tbase eff-pr (and cuda? restrict-ptr? (eq? eff-pr '*))))))

(def (c-lower-param ty name attr (cuda? : :boolean) (is-kernel? : :boolean := #f)) => c-node
  (let ((tspec (c-lower-type-spec ty cuda? cuda? (and cuda? is-kernel?))))
    (using (r (cond
                (cuda? (c-param tspec name #f))
                ((not attr) (c-param tspec name #f))
                ((c-gpu-builtin-attr? attr)
                 (c-param tspec name (c-metal-attr attr #f)))
                ((and (pair? attr) (memq (car attr) '(buffer binding offset))
                      (pair? (cdr attr)) (null? (cddr attr))
                      (integer? (cadr attr)) (>= (cadr attr) 0))
                 (c-param tspec name (c-metal-attr (car attr) (cadr attr))))
                (else (error "Invalid GPU parameter attribute" name attr))) :- c-node)
      r)))

(def (c-lower-cuda-builtins (builtin-specs : :list)) => :list
  (map (lambda (sp)
         (let* ((ty   (car sp))
                (nm   (cadr sp))
                (at   (caddr sp))
                (vec? (and (memq ty '(uint2 uint3 ushort2 ushort3 int2 int3)) #t)))
           (case at
             ((threadgroup_position_in_grid)
              (if vec?
                (c-var-decl (c-type-spec '(const) 'dim3) (list (c-declarator nm #f (c-ident 'blockIdx))))
                (c-var-decl (c-type-spec '(const) 'uint32_t)
                            (list (c-declarator nm #f (c-member (c-ident 'blockIdx) 'x))))))
             ((thread_position_in_grid)
              (if vec?
                (c-var-decl (c-type-spec '(const) 'uint3)
                  (list (c-declarator nm #f
                          (c-call 'make_uint3
                            (list (c-binary "+" (c-binary "*" (c-member (c-ident 'blockIdx) 'x) (c-member (c-ident 'blockDim) 'x)) (c-member (c-ident 'threadIdx) 'x))
                                  (c-binary "+" (c-binary "*" (c-member (c-ident 'blockIdx) 'y) (c-member (c-ident 'blockDim) 'y)) (c-member (c-ident 'threadIdx) 'y))
                                  (c-binary "+" (c-binary "*" (c-member (c-ident 'blockIdx) 'z) (c-member (c-ident 'blockDim) 'z)) (c-member (c-ident 'threadIdx) 'z)))))))
                (c-var-decl (c-type-spec '(const) 'uint32_t)
                            (list (c-declarator nm #f
                                    (c-binary "+"
                                      (c-binary "*" (c-member (c-ident 'blockIdx) 'x) (c-member (c-ident 'blockDim) 'x))
                                      (c-member (c-ident 'threadIdx) 'x)))))))
             ((thread_index_in_threadgroup thread_position_in_threadgroup)
              (if vec?
                (c-var-decl (c-type-spec '(const) 'dim3) (list (c-declarator nm #f (c-ident 'threadIdx))))
                (c-var-decl (c-type-spec '(const) 'uint32_t)
                            (list (c-declarator nm #f (c-member (c-ident 'threadIdx) 'x))))))
             ((simdgroup_index_in_threadgroup)
              (c-var-decl (c-type-spec '(const) 'uint32_t)
                          (list (c-declarator nm #f (c-binary ">>" (c-member (c-ident 'threadIdx) 'x) (c-number "5u"))))))
             ((thread_index_in_simdgroup)
              (c-var-decl (c-type-spec '(const) 'uint32_t)
                          (list (c-declarator nm #f (c-binary "&" (c-member (c-ident 'threadIdx) 'x) (c-number "31u"))))))
             ((threads_per_threadgroup)
              (c-var-decl (c-type-spec '(const) 'dim3) (list (c-declarator nm #f (c-ident 'blockDim)))))
             ((threadgroups_per_grid)
              (c-var-decl (c-type-spec '(const) 'dim3) (list (c-declarator nm #f (c-ident 'gridDim)))))
             (else (error "Unsupported CUDA builtin attribute" nm at)))))
       builtin-specs))

(def (c-lower-call callee (args : :list) (cuda? : :boolean)) => c-node
  (cond
    ((and cuda? (eq? callee 'half) (pair? args) (null? (cdr args)))
     (c-call '__float2half args))
    ((and cuda? (eq? callee 'float4) (fx= (length args) 4))
     (c-call 'make_float4 args))
    ((and cuda? (eq? callee 'float4) (pair? args) (null? (cdr args)))
     (c-call 'kont_cuda_f4 args))
    ((and cuda? (symbol? callee) (hash-ref +cuda-type-sym-lut+ callee #f) (pair? args) (null? (cdr args)))
     (c-cast (c-lower-type-spec callee #t) (car args)))
    (else (c-call callee args))))

(def (c-lower-call-t callee (targs : :list) (args : :list) (cuda? : :boolean)) => c-node
  (let ((ts (map (lambda (t)
                   (if (and (integer? t) (exact? t))
                     t
                     (c-target-type-sym (if (pair? t) (car t) t) cuda?)))
                 targs)))
    (cond
      ((and cuda? (eq? callee 'as_type) (pair? ts) (null? (cdr ts)) (pair? args) (null? (cdr args)))
       (case (car ts)
         ((uint32_t uint) (c-call '__float_as_uint args))
         ((float)         (c-call '__uint_as_float args))
         (else            (c-template-call callee ts args))))
      (else (c-template-call callee ts args)))))

(def (c-lower-cast ty (e : c-node) (deref? : :boolean) (cuda? : :boolean)) => c-node
  (let ((ce (c-cast (c-lower-type-spec ty cuda?) e)))
    (if deref? (c-unary "*" ce) ce)))

(def (c-lower-unary (op : :symbol) (arg : c-node) (cuda? : :boolean)) => c-node
  (using (r (case op
              ((neg)    (c-unary "-" arg))
              ((not)    (c-unary "!" arg))
              ((bit-not)(c-unary "~" arg))
              ((deref)  (c-unary "*" arg))
              ((addr)   (c-unary "&" arg))
              ((pre++)  (c-unary "++" arg))
              ((pre--)  (c-unary "--" arg))
              ((post++) (c-postfix "++" arg))
              ((post--) (c-postfix "--" arg))
              ((sizeof) (c-sizeof arg))
              ((sqrtf)  (c-call (if cuda? 'sqrtf 'sqrt) (list arg)))
              ((rsqrt)  (c-call (if cuda? 'rsqrtf 'rsqrt) (list arg)))
              ((expf)   (c-call (if cuda? 'expf 'exp) (list arg)))
              ((f16-bits-to-f32)
               (if cuda?
                 (c-call '__half2float (list (c-call '__ushort_as_half (list (c-cast (c-type-spec '() 'uint16_t) arg)))))
                 (c-call 'float (list (c-template-call 'as_type '(half) (list (c-cast (c-type-spec '() 'ushort) arg)))))))
              (else (error "Unsupported C/GPU unary operator" op))) :- c-node)
    r))

(def (c-lower-binary (op : :symbol) (args : :list) (cuda? : :boolean)) => c-node
  (unless (pair? args) (error "c-lower-binary: empty operand list" op))
  (using (r (case op
              ((warp-shfl-down)
               (if cuda? (c-call '__shfl_down_sync (cons (c-number "0xFFFFFFFFu") args))
                         (c-call 'simd_shuffle_down args)))
              ((warp-shfl-xor)
               (if cuda? (c-call '__shfl_xor_sync (cons (c-number "0xFFFFFFFFu") args))
                         (c-call 'simd_shuffle_xor args)))
              ((warp-bcast)
               (if cuda? (c-call '__shfl_sync (cons (c-number "0xFFFFFFFFu") args))
                         (c-call 'simd_broadcast args)))
              ((fadd-rn)
               (if cuda?
                 (foldl (lambda (r l) (c-call '__fadd_rn (list l r))) (car args) (cdr args))
                 (foldl (lambda (r l) (c-binary "+" l r)) (car args) (cdr args))))
              ((fmul-rn)
               (if cuda?
                 (foldl (lambda (r l) (c-call '__fmul_rn (list l r))) (car args) (cdr args))
                 (foldl (lambda (r l) (c-binary "*" l r)) (car args) (cdr args))))
              ((min2)
               (unless (and (pair? (cdr args)) (null? (cddr args)))
                 (error "c-lower-binary: min2 requires 2 operands" args))
               (let ((a (car args)) (b (cadr args)))
                 (if cuda? (c-cond (c-binary "<" a b) a b) (c-call 'min args))))
              (else
               (let ((op-str (hash-ref +c-binary-op-lut+ op #f)))
                 (unless op-str (error "Unsupported C/GPU binary operator" op))
                 (foldl (lambda (r l) (c-binary op-str l r)) (car args) (cdr args))))) :- c-node)
    r))

(def (c-lower-fma (a : c-node) (b : c-node) (c : c-node) (cuda? : :boolean)) => c-node
  (c-call (if cuda? '__fmaf_rn 'fma) (list a b c)))

(def (c-lower-vec4 (x : c-node) (y : c-node) (z : c-node) (w : c-node) (cuda? : :boolean)) => c-node
  (c-call (if cuda? 'make_float4 'float4) (list x y z w)))

(def (c-lower-decl (const? : :boolean) ty name init (cuda? : :boolean)) => c-node
  (let-values (((space c? v? base pr) (c-parse-type-tokens ty)))
    (if (and (not cuda?) (eq? space 'threadgroup) (eq? pr '*) (not const?) (not c?))
      (c-shared-ptr #f base name init)
      (let* ((quals (append (if (and (not cuda?) space) (list space) '())
                            (if v? '(volatile) '())
                            (if (or const? c?) '(const) '())))
             (ts    (c-type-spec quals (c-target-type-sym base cuda?) pr)))
        (c-var-decl ts (list (c-declarator name #f init)))))))

(def (c-lower-array-decl ty name (dim0 : :fixnum) (cuda? : :boolean)) => c-node
  (unless (fx> dim0 0) (error "c-lower-array-decl: dimension must be positive" name dim0))
  (c-var-decl (c-lower-type-spec ty cuda?) (list (c-declarator name dim0 #f))))

(def (c-lower-const-static-array ty name (dim0 : :fixnum) (elems : :list) (cuda? : :boolean) (top-level? : :boolean := #f)) => c-node
  (unless (fx> dim0 0) (error "c-lower-const-static-array: dimension must be positive" name dim0))
  (c-const-static-array cuda? (c-lower-type-spec ty cuda?) name dim0 elems top-level?))

(def (c-lower-assign-stmt (op-str : :string) (lhs : c-node) (rhs : c-node)) => c-node
  (c-expr-stmt (c-assign op-str lhs rhs)))

(def (c-lower-inc-stmt (target : c-node)) => c-node
  (c-expr-stmt (c-unary "++" target)))

(def (c-lower-call-stmt callee (args : :list) (cuda? : :boolean)) => c-node
  (c-expr-stmt (c-lower-call callee args cuda?)))

(def (c-lower-barrier (scope : :symbol) (cuda? : :boolean)) => c-node
  (cond
    ((eq? scope 'device)
     (c-expr-stmt (if cuda? (c-call '__threadfence '())
                            (c-call 'threadgroup_barrier (list (c-ident 'mem_flags::mem_device))))))
    ((eq? scope 'simdgroup)
     (c-expr-stmt (if cuda? (c-call '__syncwarp '())
                            (c-call 'simdgroup_barrier (list (c-ident 'mem_flags::mem_threadgroup))))))
    ((eq? scope 'threadgroup)
     (c-expr-stmt (if cuda? (c-call '__syncthreads '())
                            (c-call 'threadgroup_barrier (list (c-ident 'mem_flags::mem_threadgroup))))))
    (else (error "Unsupported barrier scope" scope))))

(def (c-lower-pragma-unroll factor (cuda? : :boolean)) => c-node
  (when factor
    (unless (and (integer? factor) (exact? factor) (> factor 0))
      (error "c-lower-pragma-unroll: factor must be positive exact integer or #f" factor)))
  (c-directive
    (if factor
      (if cuda? (string-append "#pragma unroll " (number->string factor))
                (string-append "#pragma unroll(" (number->string factor) ")"))
      "#pragma unroll")))

(def (c-lower-unroll-for var (cnt : :fixnum) (body-stmts : :list) (cuda? : :boolean)) => :list
  (unless (fx> cnt 0) (error "unroll-for requires positive count" var cnt))
  (let ((uty (if cuda? 'uint32_t 'uint)))
    (list (c-directive "#pragma unroll")
          (c-for (c-var-decl-init (c-type-spec '() uty) var (c-number "0u"))
                 (c-binary "<" (c-ident var) (c-number (string-append (number->string cnt) "u")))
                 (c-unary "++" (c-ident var))
                 (c-flatten-stmts body-stmts)))))

(def (c-lower-kernel name (param-specs : :list) (body-stmts : :list) (cuda? : :boolean)) => c-node
  (let* ((builtin? (lambda (sp) (and (pair? (cddr sp)) (symbol? (caddr sp)))))
         (kparams  (if cuda? (filter (lambda (sp) (not (builtin? sp))) param-specs) param-specs))
         (builtins (if cuda? (filter builtin? param-specs) '()))
         (cparams  (map (lambda (sp)
                          (c-lower-param (car sp) (cadr sp) (if (pair? (cddr sp)) (caddr sp) #f) cuda? #t))
                        kparams))
         (bstmts   (append (c-lower-cuda-builtins builtins) (c-flatten-stmts body-stmts))))
    (c-kernel cuda? name cparams bstmts)))

(def (c-lower-unit (kind : :symbol) (items : :list) (cuda? : :boolean)) => c-node
  (let ((hdr (if (eq? kind 'portable)
               (if cuda?
                 (list (c-directive "#include <cuda_runtime.h>")
                       (c-directive "#include <cuda_fp16.h>")
                       (c-directive "#include <stdint.h>")
                       (c-directive "#include <math.h>"))
                 (list (c-directive "#include <metal_stdlib>")
                       (c-using 'metal)))
               '())))
    (c-translation-unit (append hdr (c-flatten-stmts items)))))

;;; =========================================================================
;;; 2. Unified S-Expression C11 / MSL / CUDA Lowerer -> `c/tree.ss` CST
;;; =========================================================================

(def (%sexpr->expr expr (cuda? : :boolean)) => c-node
  (using (r (cond
              ((c-node? expr) expr)
              ((eq? expr 'true)  (c-bool #t))
              ((eq? expr 'false) (c-bool #f))
              ((symbol? expr)    (c-ident expr))
              ((and (integer? expr) (exact? expr))
               (if (< expr 0) (c-lower-lit 'int expr cuda?) (c-lower-lit 'u expr cuda?)))
              ((flonum? expr) (c-lower-lit 'f expr cuda?))
              ((pair? expr)
               (let ((op (car expr)))
                 (case op
                   ((u ul int f half) (c-lower-lit op (cadr expr) cuda?))
                   ((sizeof)
                    (let ((a (cadr expr)))
                      (c-sizeof (if (pair? a) (c-lower-type-spec a cuda?) (%sexpr->expr a cuda?)))))
                   ((neg not bit-not deref addr pre++ pre-- post++ post-- sqrtf rsqrt expf f16-bits-to-f32)
                    (c-lower-unary op (%sexpr->expr (cadr expr) cuda?) cuda?))
                   ((init-list)
                    (c-init-list (map (lambda (a) (%sexpr->expr a cuda?)) (cdr expr))))
                   ((fma)
                    (c-lower-fma (%sexpr->expr (cadr expr) cuda?)
                                 (%sexpr->expr (caddr expr) cuda?)
                                 (%sexpr->expr (cadddr expr) cuda?) cuda?))
                   ((vec4)
                    (c-lower-vec4 (%sexpr->expr (list-ref expr 1) cuda?)
                                  (%sexpr->expr (list-ref expr 2) cuda?)
                                  (%sexpr->expr (list-ref expr 3) cuda?)
                                  (%sexpr->expr (list-ref expr 4) cuda?) cuda?))
                   ((+ - * / % == != > >= < <= bit-and bit-or bit-xor shl shr and or
                     fadd-rn fmul-rn min2 warp-shfl-down warp-shfl-xor warp-bcast)
                    (c-lower-binary op (map (lambda (a) (%sexpr->expr a cuda?)) (cdr expr)) cuda?))
                   ((?:)
                    (c-cond (%sexpr->expr (cadr expr) cuda?)
                            (%sexpr->expr (caddr expr) cuda?)
                            (%sexpr->expr (cadddr expr) cuda?)))
                   ((ref)  (c-index (%sexpr->expr (cadr expr) cuda?) (%sexpr->expr (caddr expr) cuda?)))
                   ((ref2) (c-index (c-index (%sexpr->expr (cadr expr) cuda?) (%sexpr->expr (caddr expr) cuda?))
                                    (%sexpr->expr (cadddr expr) cuda?)))
                   ((field)      (c-member (%sexpr->expr (cadr expr) cuda?) (caddr expr)))
                   ((ptr-field)  (c-member (%sexpr->expr (cadr expr) cuda?) (caddr expr) #t))
                   ((assign)     (c-assign (cadr expr) (%sexpr->expr (caddr expr) cuda?) (%sexpr->expr (cadddr expr) cuda?)))
                   ((cast)       (c-lower-cast (cadr expr) (%sexpr->expr (caddr expr) cuda?) #f cuda?))
                   ((deref-cast) (c-lower-cast (cadr expr) (%sexpr->expr (caddr expr) cuda?) #t cuda?))
                   ((call)       (c-lower-call (cadr expr) (map (lambda (a) (%sexpr->expr a cuda?)) (cddr expr)) cuda?))
                   ((call-t)     (c-lower-call-t (cadr expr) (caddr expr)
                                                 (map (lambda (a) (%sexpr->expr a cuda?)) (cdddr expr)) cuda?))
                   (else
                    (cond
                      ((eq? op '?)
                       (c-cond (%sexpr->expr (cadr expr) cuda?)
                               (%sexpr->expr (caddr expr) cuda?)
                               (%sexpr->expr (cadddr expr) cuda?)))
                      ((eq? op 'idx)
                       (c-index (%sexpr->expr (cadr expr) cuda?) (%sexpr->expr (caddr expr) cuda?)))
                      (else (error "Unsupported C/GPU expression operator" op expr)))))))
              ((string? expr) (c-string (string-append "\"" expr "\"")))
              (else (error "Unsupported C/GPU expression" expr))) :- c-node)
    r))

(def (%sexpr->for-clause clause (cuda? : :boolean)) => c-node
  (if (pair? clause)
    (case (car clause)
      ((decl) (c-var-decl-init (c-lower-type-spec (cadr clause) cuda?) (caddr clause)
                               (%sexpr->expr (cadddr clause) cuda?)))
      ((set!) (c-assign "="   (%sexpr->expr (cadr clause) cuda?) (%sexpr->expr (caddr clause) cuda?)))
      ((+=)   (c-assign "+="  (%sexpr->expr (cadr clause) cuda?) (%sexpr->expr (caddr clause) cuda?)))
      ((-=)   (c-assign "-="  (%sexpr->expr (cadr clause) cuda?) (%sexpr->expr (caddr clause) cuda?)))
      ((*=)   (c-assign "*="  (%sexpr->expr (cadr clause) cuda?) (%sexpr->expr (caddr clause) cuda?)))
      ((<<=)  (c-assign "<<=" (%sexpr->expr (cadr clause) cuda?) (%sexpr->expr (caddr clause) cuda?)))
      ((>>=)  (c-assign ">>=" (%sexpr->expr (cadr clause) cuda?) (%sexpr->expr (caddr clause) cuda?)))
      ((++)   (c-unary "++" (%sexpr->expr (cadr clause) cuda?)))
      ((--)   (c-unary "--" (%sexpr->expr (cadr clause) cuda?)))
      (else   (%sexpr->expr clause cuda?)))
    (%sexpr->expr clause cuda?)))

(def (%sexpr->warp-reduce var (cuda? : :boolean)) => :list
  (let ((v (c-ident var)))
    (map (lambda (d)
           (c-lower-assign-stmt "=" v
             (c-lower-binary 'fadd-rn
               (list v (c-lower-binary 'warp-shfl-down (list v (c-lower-lit 'u d cuda?)) cuda?))
               cuda?)))
         '(16 8 4 2 1))))

(def (%sexpr->tree-reduce-256 arr tid (cuda? : :boolean)) => :list
  (let ((sd (c-ident arr)) (t (c-ident tid)) (acc (c-ident 'acc)))
    (list
      (c-lower-barrier 'threadgroup cuda?)
      (c-if (c-binary "<" t (c-number "128u"))
            (list (c-lower-assign-stmt "=" (c-index sd t)
                    (c-lower-binary 'fadd-rn (list (c-index sd t) (c-index sd (c-binary "+" t (c-number "128u")))) cuda?))))
      (c-lower-barrier 'threadgroup cuda?)
      (c-if (c-binary "<" t (c-number "64u"))
            (list (c-lower-assign-stmt "=" (c-index sd t)
                    (c-lower-binary 'fadd-rn (list (c-index sd t) (c-index sd (c-binary "+" t (c-number "64u")))) cuda?))))
      (c-lower-barrier 'threadgroup cuda?)
      (c-if (c-binary "<" t (c-number "32u"))
            (append
              (list (c-lower-decl #f 'float 'acc
                      (c-lower-binary 'fadd-rn (list (c-index sd t) (c-index sd (c-binary "+" t (c-number "32u")))) cuda?)
                      cuda?))
              (%sexpr->warp-reduce 'acc cuda?)
              (list (c-if (c-binary "==" t (c-number "0u"))
                          (list (c-lower-assign-stmt "=" (c-index sd (c-number "0u")) acc))))))
      (c-lower-barrier 'threadgroup cuda?))))

(def (%join-macro-lines (items : :list) (prefix : :string) (sep : :string)) => :string
  (if (null? items)
    ""
    (let ((out (open-output-string)))
      (display prefix out)
      (display (car items) out)
      (let lp ((rem (cdr items)))
        (unless (null? rem)
          (display sep out)
          (display (car rem) out)
          (lp (cdr rem))))
      (get-output-string out))))

(def (%c-hdr-items node) => :list
  (unless (pair? node) (error "Expected C header S-expr pair" node))
  (using (r (case (car node)
              ((c-blank)   (list (c-blank)))
              ((c-comment) (list (c-comment (string-append "/* " (cadr node) " */"))))
              ((c-include) (list (c-directive (string-append "#include " (cadr node)))))
              ((c-define-u32)
               (let ((name (list-ref node 1)) (val (list-ref node 2)) (cmt (list-ref node 3)))
                 (list (c-directive
                         (string-append "#define " (if (symbol? name) (symbol->string name) name)
                                        " " (number->string val) "u"
                                        (if (and (string? cmt) (fx> (string-length cmt) 0))
                                          (string-append " /* " cmt " */") ""))))))
              ((c-define-bit)
               (let ((name (list-ref node 1)) (bit (list-ref node 2)) (cmt (list-ref node 3)))
                 (list (c-directive
                         (string-append "#define " (if (symbol? name) (symbol->string name) name)
                                        " (1u << " (number->string bit) ")"
                                        (if (and (string? cmt) (fx> (string-length cmt) 0))
                                          (string-append " /* " cmt " */") ""))))))
              ((c-define-mask)
               (let* ((name (cadr node))
                      (syms (map (lambda (s) (if (symbol? s) (symbol->string s) s)) (cddr node)))
                      (body (%join-macro-lines syms "" " | \\\n     ")))
                 (list (c-directive
                         (string-append "#define " (if (symbol? name) (symbol->string name) name)
                                        " \\\n    (" body ")")))))
              ((c-define-xmacro)
               (let* ((name  (list-ref node 1))
                      (param (list-ref node 2))
                      (rows  (cdddr node))
                      (rendered-rows
                       (map (lambda (row-args)
                              (c-tree->string
                                (c-call param (map (lambda (a) (%sexpr->expr a #f)) row-args))))
                            rows))
                      (body (%join-macro-lines rendered-rows "    " " \\\n    ")))
                 (list (c-directive
                         (string-append "#define "
                                        (if (symbol? name) (symbol->string name) name)
                                        "(" (if (symbol? param) (symbol->string param) param) ") \\\n"
                                        body)))))
              ((c-define-msl-insts)
               (let* ((name   (list-ref node 1))
                      (macro  (list-ref node 2))
                      (rows   (cdddr node))
                      (rendered-lines
                       (map (lambda (row-args)
                              (c-tree->string
                                (c-string
                                  (string-append
                                    "\""
                                    (c-tree->string
                                      (c-call macro (map (lambda (a) (%sexpr->expr a #f)) row-args)))
                                    "\\n\""))))
                            rows))
                      (body (%join-macro-lines rendered-lines "    " " \\\n    ")))
                 (list (c-directive
                         (string-append "#define "
                                        (if (symbol? name) (symbol->string name) name)
                                        " \\\n" body)))))
              ((c-inline-fn)
               (list (c-inline-fn #f
                       (c-lower-type-spec (cadr node) #f)
                       (caddr node)
                       (map (lambda (p) (c-lower-param (car p) (cadr p) #f #f #f)) (cadddr node))
                       (c-flatten-stmts (map (lambda (s) (%sexpr->stmts s #f)) (cddddr node))))))
              ((c-struct)
               (list (c-typedef-struct (cadr node)
                       (map (lambda (f) (c-struct-field (c-lower-type-spec (car f) #f) (cadr f)))
                            (cddr node)))))
              ((c-static-assert-block)
               (append (list (c-directive "#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L"))
                       (map (lambda (a)
                              (c-static-assert (c-group (%sexpr->expr (car a) #f)) (cadr a)))
                            (cdr node))
                       (list (c-directive "#endif"))))
              ((c-header)
               (let* ((guard (let ((g (cadr node))) (if (symbol? g) (symbol->string g) g)))
                      (docs  (caddr node))
                      (body  (cdddr node))
                      (spdx  (let ((out (open-output-string)))
                               (display "/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n *\n" out)
                               (for-each (lambda (ln) (display " * " out) (display ln out) (newline out)) docs)
                               (display " */" out)
                               (get-output-string out))))
                 (append (list (c-comment spdx)
                               (c-blank)
                               (c-directive (string-append "#ifndef " guard))
                               (c-directive (string-append "#define " guard))
                               (c-blank))
                         (c-flatten-stmts (map %c-hdr-items body))
                         (list (c-blank)
                               (c-directive (string-append "#endif /* " guard " */"))))))
              (else (error "Unsupported C11 header form" (car node)))) :- :list)
    r))

(def (c-header->c-tree ast) => c-node
  (using (r (if (c-node-of? ast 'TranslationUnit)
              ast
              (c-translation-unit (%c-hdr-items ast))) :- c-node)
    r))

(def (render-c-ast ast) => :string
  (c-tree->string (c-header->c-tree ast)))

(def (%sexpr->stmts form (cuda? : :boolean) (top-level? : :boolean := #f)) => :list
  (using (r (cond
              ((c-node? form) (list form))
              ((pair? form)
               (case (car form)
                 ((include) (list (c-directive (string-append "#include " (let ((h (cadr form))) (if (symbol? h) (symbol->string h) h))))))
                 ((using)   (list (c-using (cadr form))))
                 ((pragma-unroll) (list (c-lower-pragma-unroll (if (pair? (cdr form)) (cadr form) #f) cuda?)))
                 ((struct)
                  (list (c-struct (cadr form)
                                  (map (lambda (f)
                                         (c-struct-field (c-lower-type-spec (car f) cuda?)
                                                         (cadr f)
                                                         (if (pair? (cddr f)) (caddr f) #f)))
                                       (cddr form)))))
                 ((fn-const)
                  (list (c-var-decl (c-lower-type-spec (cadr form) cuda?)
                                    (list (c-declarator (caddr form) #f #f
                                            (c-metal-attr 'function_constant (cadddr form)))))))
                 ((inline-fn)
                  (list (c-inline-fn cuda? (c-lower-type-spec (cadr form) cuda?) (caddr form)
                                     (map (lambda (p) (c-lower-param (car p) (cadr p) (if (pair? (cddr p)) (caddr p) #f) cuda? #f)) (cadddr form))
                                     (c-flatten-stmts (map (lambda (s) (%sexpr->stmts s cuda?)) (cddddr form))))))
                 ((kernel)
                  (list (c-lower-kernel (cadr form) (caddr form)
                                        (map (lambda (s) (%sexpr->stmts s cuda?)) (cdddr form)) cuda?)))
                 ((decl)
                  (list (c-lower-decl #f (cadr form) (caddr form)
                                      (if (pair? (cdddr form)) (%sexpr->expr (cadddr form) cuda?) #f) cuda?)))
                 ((const-decl)
                  (list (c-lower-decl #t (cadr form) (caddr form) (%sexpr->expr (cadddr form) cuda?) cuda?)))
                 ((const-static-array)
                  (list (c-lower-const-static-array (list-ref form 1) (list-ref form 2) (list-ref form 3)
                          (map (lambda (v) (%sexpr->expr v cuda?)) (list-ref form 4)) cuda? top-level?)))
                 ((array-decl)
                  (let ((init (if (pair? (cddddr form)) (%sexpr->expr (list-ref form 4) cuda?) #f)))
                    (list (c-var-decl (c-lower-type-spec (cadr form) cuda?)
                                      (list (c-declarator (caddr form) (cadddr form) init))))))
                 ((array-decl2)
                  (list (c-var-decl (c-lower-type-spec (list-ref form 1) cuda?)
                                    (list (c-declarator (list-ref form 2) (list-ref form 3) #f #f (list-ref form 4))))))
                 ((tg-array)   (list (c-shared-array cuda? (c-target-type-sym (cadr form) cuda?) (caddr form) (cadddr form) #f)))
                 ((tg-array2)  (list (c-shared-array cuda? (c-target-type-sym (list-ref form 1) cuda?)
                                                     (list-ref form 2) (list-ref form 3) (list-ref form 4))))
                 ((set!) (list (c-lower-assign-stmt "="   (%sexpr->expr (cadr form) cuda?) (%sexpr->expr (caddr form) cuda?))))
                 ((+=)   (list (c-lower-assign-stmt "+="  (%sexpr->expr (cadr form) cuda?) (%sexpr->expr (caddr form) cuda?))))
                 ((-=)   (list (c-lower-assign-stmt "-="  (%sexpr->expr (cadr form) cuda?) (%sexpr->expr (caddr form) cuda?))))
                 ((*=)   (list (c-lower-assign-stmt "*="  (%sexpr->expr (cadr form) cuda?) (%sexpr->expr (caddr form) cuda?))))
                 ((/=)   (list (c-lower-assign-stmt "/="  (%sexpr->expr (cadr form) cuda?) (%sexpr->expr (caddr form) cuda?))))
                 ((&=)      (list (c-lower-assign-stmt "&="  (%sexpr->expr (cadr form) cuda?) (%sexpr->expr (caddr form) cuda?))))
                 ((bit-or=) (list (c-lower-assign-stmt "|="  (%sexpr->expr (cadr form) cuda?) (%sexpr->expr (caddr form) cuda?))))
                 ((<<=)  (list (c-lower-assign-stmt "<<=" (%sexpr->expr (cadr form) cuda?) (%sexpr->expr (caddr form) cuda?))))
                 ((>>=)  (list (c-lower-assign-stmt ">>=" (%sexpr->expr (cadr form) cuda?) (%sexpr->expr (caddr form) cuda?))))
                 ((++)   (list (c-lower-inc-stmt (%sexpr->expr (cadr form) cuda?))))
                 ((--)   (list (c-expr-stmt (c-unary "--" (%sexpr->expr (cadr form) cuda?)))))
                 ((expr-stmt) (list (c-expr-stmt (%sexpr->expr (cadr form) cuda?))))
                 ((call-stmt) (list (c-lower-call-stmt (cadr form) (map (lambda (a) (%sexpr->expr a cuda?)) (cddr form)) cuda?)))
                 ((return)    (list (c-return (if (pair? (cdr form)) (%sexpr->expr (cadr form) cuda?) #f))))
                 ((continue)  (list (c-continue)))
                 ((break)     (list (c-break)))
                 ((tg-barrier)  (list (c-lower-barrier 'threadgroup cuda?)))
                 ((sg-barrier)  (list (c-lower-barrier 'simdgroup cuda?)))
                 ((dev-barrier) (list (c-lower-barrier 'device cuda?)))
                 ((while)
                  (list (c-while (%sexpr->expr (cadr form) cuda?)
                                 (c-flatten-stmts (map (lambda (s) (%sexpr->stmts s cuda?)) (cddr form))))))
                 ((block) (c-flatten-stmts (map (lambda (s) (%sexpr->stmts s cuda? top-level?)) (cdr form))))
                 ((scope) (list (c-block (c-flatten-stmts (map (lambda (s) (%sexpr->stmts s cuda?)) (cdr form))))))
                 ((if)    (list (c-if (%sexpr->expr (cadr form) cuda?)
                                      (c-flatten-stmts (map (lambda (s) (%sexpr->stmts s cuda?)) (caddr form)))
                                      (if (pair? (cdddr form))
                                        (c-flatten-stmts (map (lambda (s) (%sexpr->stmts s cuda?)) (cadddr form)))
                                        '()))))
                 ((when)  (list (c-if (%sexpr->expr (cadr form) cuda?)
                                      (c-flatten-stmts (map (lambda (s) (%sexpr->stmts s cuda?)) (cddr form)))
                                      '())))
                 ((tc-mma-m16n8k32-s8)
                  (list (apply c-ptx-mma-m16n8k32-s8
                               (map (lambda (a) (%sexpr->expr a cuda?)) (cdr form)))))
                 ((unroll-for)
                  (c-lower-unroll-for (cadr form) (caddr form)
                                      (map (lambda (s) (%sexpr->stmts s cuda?)) (cdddr form)) cuda?))
                 ((for)
                  (list (c-for (%sexpr->for-clause (cadr form) cuda?)
                               (%sexpr->expr (caddr form) cuda?)
                               (%sexpr->for-clause (cadddr form) cuda?)
                               (c-flatten-stmts (map (lambda (s) (%sexpr->stmts s cuda?)) (cddddr form))))))
                 ((warp-reduce-sum-32)   (%sexpr->warp-reduce (cadr form) cuda?))
                 ((simd-tree-reduce-256) (%sexpr->tree-reduce-256 (cadr form) (caddr form) cuda?))
                 (else
                  (cond
                    ((eq? (car form) 'cuda-global-kernel)
                     (list (c-lower-kernel (cadr form) (caddr form)
                                           (map (lambda (s) (%sexpr->stmts s #t)) (cdddr form)) #t)))
                    ((eq? (car form) 'cuda-shared-array)
                     (list (c-shared-array #t (c-target-type-sym (cadr form) #t) (caddr form) (cadddr form) #f)))
                    ((eq? (car form) 'ascend-aicore-kernel)
                     (list (c-lower-vendor-kernel '(__global__ __aicore__) (cadr form) (caddr form)
                                                  (map (lambda (s) (%sexpr->stmts s #f)) (cdddr form)) #f)))
                    ((eq? (car form) 'ascend-ub-array)
                     (list (c-shared-array-space '__ubuf__ (cadr form) (caddr form) (cadddr form) #f)))
                    ((eq? (car form) 'ascend-mem-array)
                     (let ((sp (cadr form)))
                       (unless (memq sp '(__ubuf__ __cbuf__ __ca__ __cb__ __cc__))
                         (error "ascend-mem-array requires valid NPU on-chip space" sp))
                       (list (c-shared-array-space sp (caddr form) (cadddr form) (car (cddddr form)) #f))))
                    ((eq? (car form) 'vk-compute-kernel)
                     (list (c-lower-vendor-kernel '(kont_vk_kernel) (cadr form) (caddr form)
                                                  (map (lambda (s) (%sexpr->stmts s #f)) (cdddr form)) #f)))
                    ((eq? (car form) 'vk-shared-array)
                     (list (c-shared-array-space 'shared (cadr form) (caddr form) (cadddr form) #f)))
                    (else (error "Unknown C/GPU statement form" form))))))
              (else (error "Expected c-node or structural S-expr" form))) :- :list)
    r))

(def (c-lower-vendor-kernel (quals : :list) name (param-specs : :list) (body-stmts : :list) (cuda-types? : :boolean)) => c-node
  (let ((cparams (map (lambda (sp)
                        (c-lower-param (car sp) (cadr sp) (if (pair? (cddr sp)) (caddr sp) #f) cuda-types? #f))
                      param-specs)))
    (c-kernel-qual quals name cparams (c-flatten-stmts body-stmts))))

(def (sexpr->c-tree form (cuda? : :boolean := #f)) => c-node
  (using (r (cond
              ((c-node-of? form 'TranslationUnit) form)
              ((and (pair? form) (symbol? (car form)) (hash-ref +c-unit-kind-lut+ (car form) #f))
               => (lambda (kind)
                    (c-lower-unit kind (map (lambda (s) (%sexpr->stmts s cuda? #t)) (cdr form)) cuda?)))
              (else (error "Top-level C/GPU IR must be a c-node TranslationUnit or unit S-expr" form))) :- c-node)
    r))

(def (tile-kernel-ast->c-tree (backend-id : :string) kernel-ast) => c-node
  (cond
    ((or (string=? backend-id "cuda") (string=? backend-id "rocm"))
     (sexpr->c-tree (list 'cuda-unit kernel-ast) #t))
    ((string=? backend-id "ascend")
     (sexpr->c-tree (list 'ascend-unit kernel-ast) #f))
    ((string=? backend-id "vulkan")
     (sexpr->c-tree (list 'vulkan-unit kernel-ast) #f))
    (else
     (sexpr->c-tree (list 'msl-unit kernel-ast) #f))))

(def (render-msl-ast ir) => :string
  (c-tree->string (if (c-node? ir) ir (sexpr->c-tree ir #f))))

(def (render-cuda-ast ir) => :string
  (c-tree->string (if (c-node? ir) ir (sexpr->c-tree ir #t))))

(def (render-gpu-ast ir (target : :symbol)) => :string
  (case target
    ((cuda cuda-sm89 cuda-sm90 rocm) (render-cuda-ast ir))
    (else                            (render-msl-ast ir))))
