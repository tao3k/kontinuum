;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared Compile-Time Gambit FFI & Bare-Metal GVM C-AST Inliner Macro
;;; (`csrc/ffi-syntax.ss`):
;;;   Single-source-of-truth `define-c-ffi` macro expanding declarative S-expr
;;;   binding tables and CST-validated `(c-ast ...)` micro-shims into
;;;   `(export ...)`, `(extern ...)`, `(begin-foreign ...)` headers, pointer
;;;   types, validated `c-declare` C11 CST units, `(gvm-inline-fns ...)`
;;;   zero-`___CFUN_` `##c-code` basic-block primitives, and `(c-lambda ...)`
;;;   device lifecycle bindings.

(import (for-syntax :tao3k/kontinuum/compiler/abi/c/tree
                    :tao3k/kontinuum/compiler/abi/c/audit
                    :tao3k/kontinuum/compiler/abi/c-ast
                    :tao3k/kontinuum/compiler/abi/gvm-c-inline)
        :tao3k/kontinuum/compiler/abi/gvm-c-inline)

(export define-c-ffi
        define-gvm-c-ast-primitives)

(defsyntax (define-c-ffi stx)
  (syntax-case stx ()
    ((ctx ns-prefix clause ...)
     (let* ((ns         (syntax->datum #'ns-prefix))
            (clauses    (syntax->datum #'(clause ...)))
            (headers    '())
            (decls      '())
            (ast-items  '())
            (ptrs       '())
            (types      '())
            (fns        '())
            (inline-fns '())
            (int-fns    '()))
       (for-each
         (lambda (cl)
           (case (car cl)
             ((headers)        (set! headers    (append headers    (cdr cl))))
             ((decls)          (set! decls      (append decls      (cdr cl))))
             ((c-ast)          (set! ast-items  (append ast-items  (cdr cl))))
             ((ptr-types)      (set! ptrs       (append ptrs       (cdr cl))))
             ((types)          (set! types      (append types      (cdr cl))))
             ((fns)            (set! fns        (append fns        (cdr cl))))
             ((gvm-inline-fns) (set! inline-fns (append inline-fns (cdr cl))))
             ((internal)       (set! int-fns    (append int-fns    (cdr cl))))
             (else (raise-syntax-error 'define-c-ffi "unknown FFI clause" stx cl))))
         clauses)
       (let* ((pub-syms (append (map car fns) (map car inline-fns)))
              (all-fns  (append fns int-fns))
              (all-syms (append (map car all-fns) (map car inline-fns)))
              (hdr-forms
                (map (lambda (h)
                       `(c-declare
                          ,(if (and (> (string-length h) 0) (char=? (string-ref h 0) #\<))
                             (string-append "#include " h)
                             (string-append "#include \"" h "\""))))
                     headers))
              (ptr-forms
                (apply append
                  (map (lambda (t)
                         (let* ((ts   (symbol->string t))
                                (tptr (string->symbol (string-append ts "*"))))
                           `((c-define-type ,t ,ts)
                             (c-define-type ,tptr (pointer ,t)))))
                       ptrs)))
              (type-forms (map (lambda (t) `(c-define-type ,(car t) ,(cadr t))) types))
              (decl-forms (map (lambda (d) `(c-declare ,d)) decls))
              (ast-forms
                (if (null? ast-items)
                  '()
                  (let* ((raw-nodes
                           (filter (lambda (n)
                                     (not (or (c-node-of? n 'CommentItem)
                                              (c-node-of? n 'BlankLine)
                                              (c-node-of? n 'DirectiveItem))))
                                   (c-node-children
                                     (c-header->c-tree `(c-header KONT_FFI_TMP_H () ,@ast-items)))))
                         (unit (c-translation-unit raw-nodes)))
                    (c-tree-validate! unit)
                    (unless (c-tree-audit-0ulp-clean? unit)
                      (raise-syntax-error 'define-c-ffi
                        "FFI C-AST shim violated static Audit0ULP gate"
                        stx (c-tree-audit-0ulp-report unit)))
                    (list `(c-declare ,(c-tree->string unit))))))
              (def-forms
                (map (lambda (sp)
                       `(define ,(list-ref sp 0)
                          (c-lambda ,(list-ref sp 1) ,(list-ref sp 2) ,(list-ref sp 3))))
                     all-fns))
              (inline-forms
                (if (null? inline-fns)
                  '()
                  (cons '(declare (not safe) (block) (inlining-limit 1000))
                        (map (lambda (pr)
                               (let* ((sfn    (list-ref pr 0))
                                      (aspecs (list-ref pr 1))
                                      (rtag   (list-ref pr 3))
                                      (callee (list-ref pr 4))
                                      (anames (map car aspecs))
                                      (atags  (map cadr aspecs))
                                      (c-stmt (build-gvm-c-code-stmt callee atags rtag)))
                                 `(define (,sfn ,@anames)
                                    (##c-code ,c-stmt ,@anames))))
                             inline-fns)))))
         (datum->syntax
           #'ctx
           `(begin
              ,@(if (pair? pub-syms) `((export ,@pub-syms)) '())
              (extern ,@all-syms)
              (begin-foreign
                ,@hdr-forms
                ,@ptr-forms
                ,@type-forms
                ,@decl-forms
                ,@ast-forms
                (namespace (,ns ,@all-syms))
                ,@def-forms
                ,@inline-forms))))))))
