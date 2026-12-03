;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative `defrules`-Driven Textual Boundary: Typed GPU/C AST -> C11 / MSL / CUDA
;;; (`compiler/abi/c-ast.ss`).
;;;
;;;   Uses compile-time hygienic `defrules` emitter templates (`emit!`, `emit-sep!`,
;;;   `emit-block!`, `define-target-unary-emitter`, `define-target-binary-emitter`,
;;;   `define-cuda-builtin-emitter`) so every target-syntax rule is declared once
;;;   and expanded at compile time into zero-allocation port writes.
;;;
;;;   Strictly zero `:clan/poo/*` or `:gerbil-parser/*` imports (AOT True-SMP).

(import "./gpu-ast.ss")

(export render-c-ast
        render-msl-ast
        render-cuda-ast
        render-gpu-ast)

;;; =========================================================================
;;; 1. Hygienic `defrules` Declarative Emitter Macros (Compile-Time Expanded)
;;; =========================================================================

(defrules emit! (expr c-expr ty ty-noref stmt stmts sep when unless if)
  ((_ out cuda?) (void))
  ((_ out cuda? (expr e) rest ...)
   (begin (%emit-gpu-expr e out cuda?) (emit! out cuda? rest ...)))
  ((_ out cuda? (c-expr e) rest ...)
   (begin (%emit-c-expr e out) (emit! out cuda? rest ...)))
  ((_ out cuda? (ty t) rest ...)
   (begin (%emit-gpu-type t out cuda? #f) (emit! out cuda? rest ...)))
  ((_ out cuda? (ty-noref t) rest ...)
   (begin (%emit-gpu-type t out cuda? #t) (emit! out cuda? rest ...)))
  ((_ out cuda? (stmt s d) rest ...)
   (begin (%emit-gpu-stmt s d out cuda?) (emit! out cuda? rest ...)))
  ((_ out cuda? (stmts xs d) rest ...)
   (begin (for-each (lambda (s) (%emit-gpu-stmt s d out cuda?)) xs)
          (emit! out cuda? rest ...)))
  ((_ out cuda? (sep delim fn xs) rest ...)
   (begin (let lp ((rem xs) (first? #t))
            (when (pair? rem)
              (unless first? (display delim out))
              (fn (car rem))
              (lp (cdr rem) #f)))
          (emit! out cuda? rest ...)))
  ((_ out cuda? (when cond-e body ...) rest ...)
   (begin (when cond-e (emit! out cuda? body ...)) (emit! out cuda? rest ...)))
  ((_ out cuda? (unless cond-e body ...) rest ...)
   (begin (unless cond-e (emit! out cuda? body ...)) (emit! out cuda? rest ...)))
  ((_ out cuda? (if cond-e (t ...) (f ...)) rest ...)
   (begin (if cond-e (emit! out cuda? t ...) (emit! out cuda? f ...))
          (emit! out cuda? rest ...)))
  ((_ out cuda? lit rest ...)
   (begin (display lit out) (emit! out cuda? rest ...))))

(defrules define-target-unary-emitter ()
  ((_ fn-name ((op-key msl-pre msl-post cuda-pre cuda-post) ...))
   (def (fn-name op-val a out (cuda? : :boolean))
     (case op-val
       ((op-key)
        (if cuda?
          (emit! out cuda? cuda-pre (expr a) cuda-post)
          (emit! out cuda? msl-pre  (expr a) msl-post)))
       ...
       (else (error "Unsupported GPU unary operator" op-val))))))

(defrules define-target-binary-call-emitter ()
  ((_ fn-name ((op-key msl-pre cuda-pre) ...))
   (def (fn-name op-val a b out (cuda? : :boolean))
     (case op-val
       ((op-key)
        (emit! out cuda? (if cuda? (cuda-pre) (msl-pre)) (expr a) ", " (expr b) ")"))
       ...
       (else #f)))))

(defrules define-cuda-builtin-emitter ()
  ((_ fn-name ((attr decl-ty rhs) ...))
   (def (fn-name (p : gpu-param-form) pad out)
     (let ((name (gpu-param-form-name p)))
       (case (gpu-param-form-attr p)
         ((attr) (emit! out #t pad decl-ty " " name " = " rhs ";\n"))
         ...)))))

;;; =========================================================================
;;; 2. Declarative Target Tables (Single Source of Truth for Metal vs CUDA)
;;; =========================================================================

(def (%cuda-scalar-type-sym (sym : :symbol)) => :symbol
  (case sym
    ((uchar)  'uint8_t)
    ((ushort) 'uint16_t)
    ((uint)   'uint32_t)
    ((ulong)  'uint64_t)
    (else sym)))

(define-target-unary-emitter %emit-gpu-unary-op
  ((neg             "(-"                           ")"    "(-"                                  ")")
   (addr            "(&"                           ")"    "(&"                                  ")")
   (sqrtf           "sqrt("                        ")"    "sqrtf("                              ")")
   (rsqrt           "rsqrt("                       ")"    "rsqrtf("                             ")")
   (expf            "exp("                         ")"    "expf("                               ")")
   (f16-bits-to-f32 "float(as_type<half>((ushort)(" ")))" "__half2float(__ushort_as_half((uint16_t)(" ")))")))

(def (%emit-q2t-u8-to-f4 a out (cuda? : :boolean))
  (if cuda?
    (emit! out #t
           "make_float4(__fadd_rn(__half2float(__ushort_as_half((uint16_t)(0x6400u | ((" (expr a) ") & 3u)))), -1025.0f), "
           "__fadd_rn(__half2float(__ushort_as_half((uint16_t)(0x6400u | (((" (expr a) ") >> 2u) & 3u)))), -1025.0f), "
           "__fadd_rn(__half2float(__ushort_as_half((uint16_t)(0x6400u | (((" (expr a) ") >> 4u) & 3u)))), -1025.0f), "
           "__fadd_rn(__half2float(__ushort_as_half((uint16_t)(0x6400u | (((" (expr a) ") >> 6u) & 3u)))), -1025.0f))")
    (emit! out #f
           "float4(as_type<half4>(ushort4((" (expr a) ") & 3u, ((" (expr a) ") >> 2u) & 3u, ((" (expr a) ") >> 4u) & 3u, ((" (expr a) ") >> 6u) & 3u) | ushort4(0x6400u)) - half4(1025.0h))")))

(define-target-binary-call-emitter %emit-gpu-binary-fn
  ((warp-shfl-down "simd_shuffle_down(" "__shfl_down_sync(0xFFFFFFFFu, ")
   (warp-shfl-xor  "simd_shuffle_xor("  "__shfl_xor_sync(0xFFFFFFFFu, ")
   (warp-bcast     "simd_broadcast("    "__shfl_sync(0xFFFFFFFFu, ")))

(define-cuda-builtin-emitter %emit-cuda-builtin-binding
  ((threadgroup_position_in_grid   "const dim3"     "blockIdx")
   (thread_position_in_grid        "const uint32_t" "blockIdx.x * blockDim.x + threadIdx.x")
   (thread_index_in_threadgroup    "const uint32_t" "threadIdx.x")
   (thread_position_in_threadgroup "const uint32_t" "threadIdx.x")
   (simdgroup_index_in_threadgroup "const uint32_t" "threadIdx.x >> 5u")
   (thread_index_in_simdgroup      "const uint32_t" "threadIdx.x & 31u")
   (threads_per_threadgroup        "const dim3"     "blockDim")
   (threadgroups_per_grid          "const dim3"     "gridDim")))

(def (%emit-float-lit x suffix out)
  (let* ((s (number->string x))
         (n (string-length s)))
    (emit! out #f s (when (and (fx> n 0) (char=? (string-ref s (fx- n 1)) #\.)) "0") suffix)))

(def (%emit-gpu-type (ty : gpu-type-form) out (cuda? : :boolean) (strip-ref? : :boolean := #f))
  (let ((first? #t))
    (def (tok! x)
      (emit! out cuda? (unless first? " ") x)
      (set! first? #f))
    (when (and (not cuda?) (gpu-type-form-space ty)) (tok! (gpu-type-form-space ty)))
    (when (gpu-type-form-volatile? ty) (tok! 'volatile))
    (when (gpu-type-form-const? ty)    (tok! 'const))
    (tok! (if cuda? (%cuda-scalar-type-sym (gpu-type-form-base ty)) (gpu-type-form-base ty)))
    (cond
      ((gpu-type-form-ptr? ty) (display "*" out))
      ((and (gpu-type-form-ref? ty) (not strip-ref?)) (display "&" out)))))

;;; =========================================================================
;;; 3. C11 Header AST Renderer (`render-c-ast`)
;;; =========================================================================

(def (%emit-c-expr node out)
  (cond
    ((symbol? node) (display node out))
    ((and (integer? node) (exact? node))
     (if (< node 0) (emit! out #f "(" node ")") (emit! out #f node "u")))
    ((flonum? node) (%emit-float-lit node "f" out))
    ((pair? node)
     (case (car node)
       ((sizeof) (emit! out #f "sizeof(" (c-expr (cadr node)) ")"))
       ((+ - * / % == != > >= < <=)
        (let ((op-sep (string-append " " (symbol->string (car node)) " ")))
          (emit! out #f "(" (sep op-sep (lambda (a) (%emit-c-expr a out)) (cdr node)) ")")))
       (else (error "Unsupported C11 header expression" node))))
    (else (error "Unsupported C11 header expression node" node))))

(def (%emit-c-stmt node out)
  (unless (pair? node) (error "Expected C-AST statement pair" node))
  (case (car node)
    ((c-blank) (newline out))
    ((c-comment) (emit! out #f "/* " (cadr node) " */\n"))
    ((c-include) (emit! out #f "#include " (cadr node) "\n"))
    ((c-define-u32)
     (let ((name (list-ref node 1)) (val (list-ref node 2)) (cmt (list-ref node 3)))
       (emit! out #f "#define " name " " val "u"
              (when (and (string? cmt) (> (string-length cmt) 0)) " /* " cmt " */") "\n")))
    ((c-define-bit)
     (let ((name (list-ref node 1)) (bit (list-ref node 2)) (cmt (list-ref node 3)))
       (emit! out #f "#define " name " (1u << " bit ")"
              (when (and (string? cmt) (> (string-length cmt) 0)) " /* " cmt " */") "\n")))
    ((c-define-mask)
     (emit! out #f "#define " (cadr node) " \\\n    ("
            (sep " | \\\n     " (lambda (t) (display t out)) (cddr node)) ")\n"))
    ((c-struct)
     (emit! out #f "typedef struct {\n")
     (for-each (lambda (f) (emit! out #f "    " (car f) " " (cadr f) ";\n")) (cddr node))
     (emit! out #f "} " (cadr node) ";\n"))
    ((c-static-assert-block)
     (emit! out #f "#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L\n")
     (for-each (lambda (a) (emit! out #f "_Static_assert(" (c-expr (car a)) ", \"" (cadr a) "\");\n"))
               (cdr node))
     (emit! out #f "#endif\n"))
    ((c-header)
     (let ((guard (cadr node)) (docs (caddr node)) (body (cdddr node)))
       (emit! out #f
              "/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n"
              " * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n"
              " *\n")
       (for-each (lambda (line) (emit! out #f " * " line "\n")) docs)
       (emit! out #f " */\n\n#ifndef " guard "\n#define " guard "\n\n")
       (for-each (lambda (s) (%emit-c-stmt s out)) body)
       (emit! out #f "\n#endif /* " guard " */\n")))
    (else (error "Unsupported C-AST statement" (car node)))))

(def (render-c-ast ast)
  (let ((out (open-output-string)))
    (%emit-c-stmt ast out)
    (get-output-string out)))

;;; =========================================================================
;;; 4. Typed Structural GPU AST Renderer (`gpu-unit-form` -> MSL / CUDA C++)
;;; =========================================================================

(def (%gpu-pad (depth : :fixnum)) => :string
  (make-string (fx* depth 4) #\space))

(def (%emit-binary-chain op-str args out (cuda? : :boolean))
  (let ((delim (string-append " " op-str " ")))
    (emit! out cuda? "(" (sep delim (lambda (a) (%emit-gpu-expr a out cuda?)) args) ")")))

(def (%emit-gpu-expr node out (cuda? : :boolean))
  (cond
    ((gpu-ident-form? node) (display (gpu-ident-form-name node) out))
    ((gpu-uint-form? node)  (emit! out cuda? (gpu-uint-form-value node) "u"))
    ((gpu-int-form? node)
     (let ((v (gpu-int-form-value node)))
       (if (< v 0) (emit! out cuda? "(" v ")") (display v out))))
    ((gpu-ulong-form? node)
     (emit! out cuda? (gpu-ulong-form-value node) (if cuda? ("ULL") ("ul"))))
    ((gpu-float-form? node) (%emit-float-lit (gpu-float-form-value node) "f" out))
    ((gpu-half-form? node)
     (if cuda?
       (begin (display "__float2half(" out)
              (%emit-float-lit (gpu-half-form-value node) "f" out)
              (display ")" out))
       (%emit-float-lit (gpu-half-form-value node) "h" out)))
    ((gpu-unary-form? node)
     (let ((op (gpu-unary-form-op node)) (a (gpu-unary-form-arg node)))
       (cond
         ((eq? op 'sizeof)
          (emit! out cuda? "sizeof(" (if (gpu-type-form? a) ((ty a)) ((expr a))) ")"))
         ((eq? op 'q2t-u8-to-f4)
          (%emit-q2t-u8-to-f4 a out cuda?))
         (else (%emit-gpu-unary-op op a out cuda?)))))
    ((gpu-binary-form? node)
     (let ((op (gpu-binary-form-op node)) (args (gpu-binary-form-args node)))
       (case op
         ((warp-shfl-down warp-shfl-xor warp-bcast)
          (%emit-gpu-binary-fn op (car args) (cadr args) out cuda?))
         ((fadd-rn)
          (if cuda?
            (emit! out cuda? "__fadd_rn(" (expr (car args)) ", " (expr (cadr args)) ")")
            (%emit-binary-chain "+" args out cuda?)))
         ((fmul-rn)
          (if cuda?
            (emit! out cuda? "__fmul_rn(" (expr (car args)) ", " (expr (cadr args)) ")")
            (%emit-binary-chain "*" args out cuda?)))
         ((min2)
          (let ((a (car args)) (b (cadr args)))
            (if cuda?
              (emit! out cuda? "((" (expr a) ") < (" (expr b) ") ? (" (expr a) ") : (" (expr b) "))")
              (emit! out cuda? "min(" (expr a) ", " (expr b) ")"))))
         ((bit-and) (%emit-binary-chain "&"  args out cuda?))
         ((bit-or)  (%emit-binary-chain "|"  args out cuda?))
         ((shl)     (%emit-binary-chain "<<" args out cuda?))
         ((shr)     (%emit-binary-chain ">>" args out cuda?))
         ((and)     (%emit-binary-chain "&&" args out cuda?))
         ((or)      (%emit-binary-chain "||" args out cuda?))
         (else      (%emit-binary-chain (symbol->string op) args out cuda?)))))
    ((gpu-ternary-form? node)
     (emit! out cuda? "(" (expr (gpu-ternary-form-cond-expr node)) " ? "
            (expr (gpu-ternary-form-then-expr node)) " : "
            (expr (gpu-ternary-form-else-expr node)) ")"))
    ((gpu-fma-form? node)
     (emit! out cuda? (if cuda? ("__fmaf_rn(") ("fma("))
            (expr (gpu-fma-form-a node)) ", " (expr (gpu-fma-form-b node)) ", "
            (expr (gpu-fma-form-c node)) ")"))
    ((gpu-vec4-form? node)
     (emit! out cuda? (if cuda? ("make_float4(") ("float4("))
            (expr (gpu-vec4-form-x node)) ", " (expr (gpu-vec4-form-y node)) ", "
            (expr (gpu-vec4-form-z node)) ", " (expr (gpu-vec4-form-w node)) ")"))
    ((gpu-index-form? node)
     (emit! out cuda? (expr (gpu-index-form-base node)) "[" (expr (gpu-index-form-idx node)) "]"))
    ((gpu-index2-form? node)
     (emit! out cuda? (expr (gpu-index2-form-base node))
            "[" (expr (gpu-index2-form-idx0 node)) "][" (expr (gpu-index2-form-idx1 node)) "]"))
    ((gpu-member-form? node)
     (emit! out cuda? (expr (gpu-member-form-base node)) "." (gpu-member-form-field node)))
    ((gpu-cast-form? node)
     (let ((d? (gpu-cast-form-deref? node)))
       (emit! out cuda? (if d? ("(*(") ("(")) (ty (gpu-cast-form-type node)) ")("
              (expr (gpu-cast-form-expr node)) (if d? ("))") (")")))))
    ((gpu-call-form? node)
     (let ((fn (gpu-call-form-callee node)) (targs (gpu-call-form-targs node)) (args (gpu-call-form-args node)))
       (if (and cuda? (null? targs) (memq fn '(uchar ushort uint ulong)) (= (length args) 1))
         (emit! out cuda? "(" (%cuda-scalar-type-sym fn) ")(" (expr (car args)) ")")
         (emit! out cuda? fn
                (when (pair? targs)
                  "<" (sep ", " (lambda (t)
                                  (if (gpu-type-form? t) (%emit-gpu-type t out cuda?) (display t out)))
                           targs) ">")
                "(" (sep ", " (lambda (a) (%emit-gpu-expr a out cuda?)) args) ")"))))
    (else (error "Expected typed GPU AST expression node" node))))

(def (%param-is-builtin? (p : gpu-param-form)) => :boolean
  (symbol? (gpu-param-form-attr p)))

(def (%emit-gpu-param (p : gpu-param-form) out (cuda? : :boolean))
  (let ((t (gpu-param-form-type p)) (name (gpu-param-form-name p)) (attr (gpu-param-form-attr p)))
    (if cuda?
      (emit! out #t (ty-noref t) (when (gpu-type-form-ptr? t) " __restrict__") " " name)
      (emit! out #f (ty t) " " name
             (when attr
               " [[" (if (pair? attr) ((car attr) "(" (cadr attr) ")") (attr)) "]]")))))

(def (%emit-for-clause clause out (cuda? : :boolean))
  (cond
    ((gpu-decl-form? clause)
     (emit! out cuda? (ty (gpu-decl-form-type clause)) " "
            (gpu-decl-form-name clause) " = " (expr (gpu-decl-form-init clause))))
    ((gpu-assign-form? clause)
     (emit! out cuda? (expr (gpu-assign-form-lhs clause)) " "
            (gpu-assign-form-op clause) " " (expr (gpu-assign-form-rhs clause))))
    ((gpu-inc-form? clause) (emit! out cuda? "++" (expr (gpu-inc-form-target clause))))
    (else (%emit-gpu-expr clause out cuda?))))

(def (%emit-gpu-stmt st (depth : :fixnum) out (cuda? : :boolean))
  (let ((pad (%gpu-pad depth)))
    (cond
      ((gpu-unit-form? st)
       (when (eq? (gpu-unit-form-kind st) 'portable)
         (if cuda?
           (emit! out #t "#include <cuda_runtime.h>\n#include <cuda_fp16.h>\n#include <stdint.h>\n#include <math.h>\n")
           (emit! out #f "#include <metal_stdlib>\nusing namespace metal;\n")))
       (emit! out cuda? (stmts (gpu-unit-form-items st) depth)))
      ((gpu-include-form? st) (emit! out cuda? "#include " (gpu-include-form-header st) "\n"))
      ((gpu-using-form? st)   (emit! out cuda? "using namespace " (gpu-using-form-ns st) ";\n"))
      ((gpu-pragma-unroll-form? st)
       (let ((f (gpu-pragma-unroll-form-factor st)))
         (emit! out cuda? pad
                (if f
                  ((if cuda? ("#pragma unroll " f) ("#pragma unroll(" f ")")))
                  ("#pragma unroll")) "\n")))
      ((gpu-struct-form? st)
       (let ((fpad (%gpu-pad (fx+ depth 1))))
         (emit! out cuda? pad "struct " (gpu-struct-form-name st) " {\n")
         (for-each (lambda (fld)
                     (emit! out cuda? fpad (ty (gpu-field-form-type fld)) " " (gpu-field-form-name fld) ";\n"))
                   (gpu-struct-form-fields st))
         (emit! out cuda? pad "};\n")))
      ((gpu-fn-form? st)
       (if (gpu-fn-form-inline? st)
         (emit! out cuda? (if cuda? ("__device__ __forceinline__ ") ("static inline "))
                (ty (gpu-fn-form-ret-type st)) " " (gpu-fn-form-name st) "("
                (sep ", " (lambda (p) (%emit-gpu-param p out cuda?)) (gpu-fn-form-params st))
                ") {\n" (stmts (gpu-fn-form-body st) (fx+ depth 1)) "}\n")
         (let* ((params   (gpu-fn-form-params st))
                (kparams  (if cuda? (filter (lambda (p) (not (%param-is-builtin? p))) params) params))
                (builtins (if cuda? (filter %param-is-builtin? params) '()))
                (bpad     (%gpu-pad (fx+ depth 1))))
           (emit! out cuda? (if cuda? ("__global__ void ") ("kernel void "))
                  (gpu-fn-form-name st) "(\n")
           (let lp ((ps kparams))
             (unless (null? ps)
               (display "    " out) (%emit-gpu-param (car ps) out cuda?)
               (emit! out cuda? (when (pair? (cdr ps)) ",") "\n")
               (lp (cdr ps))))
           (emit! out cuda? ") {\n")
           (for-each (lambda (bp) (%emit-cuda-builtin-binding bp bpad out)) builtins)
           (emit! out cuda? (stmts (gpu-fn-form-body st) (fx+ depth 1)) "}\n"))))
      ((gpu-decl-form? st)
       (emit! out cuda? pad (when (gpu-decl-form-const? st) "const ")
              (ty (gpu-decl-form-type st)) " " (gpu-decl-form-name st)
              (when (gpu-decl-form-init st) " = " (expr (gpu-decl-form-init st))) ";\n"))
      ((gpu-array-decl-form? st)
       (let ((k (gpu-array-decl-form-kind st)))
         (emit! out cuda? pad
                (when (eq? k 'threadgroup) (if cuda? ("__shared__ ") ("threadgroup ")))
                (when (eq? k 'constexpr)   (if cuda? ("static constexpr ") ("constexpr ")))
                (ty (gpu-array-decl-form-type st)) " " (gpu-array-decl-form-name st)
                "[" (gpu-array-decl-form-dim0 st) "]"
                (when (gpu-array-decl-form-dim1 st) "[" (gpu-array-decl-form-dim1 st) "]")
                (when (gpu-array-decl-form-init-vals st)
                  " = {" (sep ", " (lambda (v) (%emit-gpu-expr v out cuda?))
                              (gpu-array-decl-form-init-vals st)) "}")
                ";\n")))
      ((gpu-assign-form? st)
       (emit! out cuda? pad (expr (gpu-assign-form-lhs st)) " "
              (gpu-assign-form-op st) " " (expr (gpu-assign-form-rhs st)) ";\n"))
      ((gpu-inc-form? st)       (emit! out cuda? pad "++" (expr (gpu-inc-form-target st)) ";\n"))
      ((gpu-call-stmt-form? st) (emit! out cuda? pad (expr (gpu-call-stmt-form-call st)) ";\n"))
      ((gpu-return-form? st)
       (emit! out cuda? pad "return"
              (when (gpu-return-form-value st) " " (expr (gpu-return-form-value st))) ";\n"))
      ((gpu-continue-form? st)  (emit! out cuda? pad "continue;\n"))
      ((gpu-barrier-form? st)
       (let ((dev? (eq? (gpu-barrier-form-scope st) 'device)))
         (emit! out cuda? pad
                (if dev?
                  ((if cuda? ("__threadfence();\n") ("threadgroup_barrier(mem_flags::mem_device);\n")))
                  ((if cuda? ("__syncthreads();\n") ("threadgroup_barrier(mem_flags::mem_threadgroup);\n")))))))
      ((gpu-block-form? st)
       (if (gpu-block-form-scoped? st)
         (emit! out cuda? pad "{\n" (stmts (gpu-block-form-stmts st) (fx+ depth 1)) pad "}\n")
         (emit! out cuda? (stmts (gpu-block-form-stmts st) depth))))
      ((gpu-if-form? st)
       (emit! out cuda? pad "if (" (expr (gpu-if-form-cond-expr st)) ") {\n"
              (stmts (gpu-if-form-then-stmts st) (fx+ depth 1))
              (if (pair? (gpu-if-form-else-stmts st))
                (pad "} else {\n" (stmts (gpu-if-form-else-stmts st) (fx+ depth 1)) pad "}\n")
                (pad "}\n"))))
      ((gpu-unroll-for-form? st)
       (let ((var (gpu-unroll-for-form-var st)) (cnt (gpu-unroll-for-form-count st)))
         (emit! out cuda? pad "#pragma unroll\n" pad
                (if cuda? ("for (uint32_t ") ("for (uint "))
                var " = 0u; " var " < " cnt "u; ++" var ") {\n"
                (stmts (gpu-unroll-for-form-body st) (fx+ depth 1)) pad "}\n")))
      ((gpu-for-form? st)
       (emit! out cuda? pad "for (")
       (%emit-for-clause (gpu-for-form-init st) out cuda?)
       (emit! out cuda? "; " (expr (gpu-for-form-cond-expr st)) "; ")
       (%emit-for-clause (gpu-for-form-step st) out cuda?)
       (emit! out cuda? ") {\n" (stmts (gpu-for-form-body st) (fx+ depth 1)) pad "}\n"))
      ((gpu-warp-reduce-form? st)
       (let ((v (gpu-warp-reduce-form-var st)))
         (for-each
           (lambda (d)
             (%emit-gpu-stmt
               (gpu-set! v (gpu-binary 'fadd-rn v (gpu-binary 'warp-shfl-down v (gpu-uint d))))
               depth out cuda?))
           '(16 8 4 2 1))))
      ((gpu-simd-sum-form? st)
       (let ((v (gpu-simd-sum-form-var st)))
         (if cuda?
           (for-each
             (lambda (d)
               (%emit-gpu-stmt
                 (gpu-set! v (gpu-binary 'fadd-rn v (gpu-binary 'warp-shfl-down v (gpu-uint d))))
                 depth out cuda?))
             '(16 8 4 2 1))
           (emit! out #f pad (expr v) " = simd_sum(" (expr v) ");\n"))))
      ((gpu-simd-tree-reduce-form? st)
       (let ((sd (gpu-simd-tree-reduce-form-arr st)) (tid (gpu-simd-tree-reduce-form-tid st)) (acc (gpu-ident 'acc)))
         (for-each
           (lambda (s) (%emit-gpu-stmt s depth out cuda?))
           (list
             (gpu-tg-barrier)
             (gpu-if (gpu-binary '< tid (gpu-uint 128))
               (list (gpu-set! (gpu-index sd tid)
                               (gpu-binary 'fadd-rn (gpu-index sd tid) (gpu-index sd (gpu-binary '+ tid (gpu-uint 128)))))))
             (gpu-tg-barrier)
             (gpu-if (gpu-binary '< tid (gpu-uint 64))
               (list (gpu-set! (gpu-index sd tid)
                               (gpu-binary 'fadd-rn (gpu-index sd tid) (gpu-index sd (gpu-binary '+ tid (gpu-uint 64)))))))
             (gpu-tg-barrier)
             (gpu-if (gpu-binary '< tid (gpu-uint 32))
               (list (gpu-decl (gpu-type 'float) 'acc
                               (gpu-binary 'fadd-rn (gpu-index sd tid) (gpu-index sd (gpu-binary '+ tid (gpu-uint 32)))))
                     (gpu-warp-reduce-sum-32 acc)
                     (gpu-if (gpu-binary '== tid (gpu-uint 0)) (list (gpu-set! (gpu-index sd (gpu-uint 0)) acc)))))
             (gpu-tg-barrier)))))
      (else (error "Expected typed GPU AST statement node" st)))))

(def (%render-gpu-unit ast (cuda? : :boolean)) => :string
  (let ((unit (if (gpu-unit-form? ast) ast (sexpr->gpu-ast ast)))
        (out  (open-output-string)))
    (%emit-gpu-stmt unit 0 out cuda?)
    (get-output-string out)))

(def (render-msl-ast ir) => :string (%render-gpu-unit ir #f))
(def (render-cuda-ast ir) => :string (%render-gpu-unit ir #t))

(def (render-gpu-ast ir (target : :symbol)) => :string
  (case target
    ((cuda cuda-sm89 cuda-sm90) (render-cuda-ast ir))
    (else                       (render-msl-ast ir))))
