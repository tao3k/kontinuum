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

(import "./c/tree.ss"
        "./c-ast-core.ss")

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
