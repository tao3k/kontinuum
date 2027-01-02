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
        (only-in :clan/poo/object .o force-object)
        :tao3k/kontinuum/compiler/abi/gvm-c-inline)

(export define-c-ffi
        define-gvm-c-ast-primitives
        +ffi-hardware-only-cap+
        ffi-header-safe?
        ffi-header->include-line
        ffi-fn-spec-valid?
        ffi-inline-spec-valid?
        ffi-binding-table-admitted?
        FfiSyntaxContract.
        ffi-syntax-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def +ffi-hardware-only-cap+ 37)

(def (ffi-header-safe? h) => :boolean
  (and (string? h)
       (let ((n (string-length h)))
         (and (fx> n 0)
              (fx<= n 256)
              (let ((c0 (string-ref h 0))
                    (cl (string-ref h (fx- n 1))))
                (and (if (char=? c0 #\<)
                       (and (fx>= n 3) (char=? cl #\>))
                       (not (char=? cl #\>)))
                     (let lp ((i 0 :- :fixnum)) => :boolean
                       (if (fx>= i n)
                         #t
                         (let ((ch (string-ref h i)))
                           (if (or (char=? ch #\newline)
                                   (char=? ch #\return)
                                   (char=? ch #\nul)
                                   (char=? ch #\")
                                   (char=? ch #\;))
                             #f
                             (lp (fx+ i 1))))))))))))

(def (ffi-header->include-line h) => :string
  (unless (ffi-header-safe? h)
    (error "ffi-header->include-line: unsafe or malformed C header path" h))
  (if (char=? (string-ref h 0) #\<)
    (string-append "#include " h)
    (string-append "#include \"" h "\"")))

(def (ffi-fn-spec-valid? sp) => :boolean
  (and (list? sp)
       (fx= (length sp) 4)
       (symbol? (car sp))
       (list? (cadr sp))
       (let ((cname (list-ref sp 3)))
         (and (string? cname) (fx> (string-length cname) 0)))))

(def (ffi-inline-spec-valid? pr) => :boolean
  (and (list? pr)
       (fx= (length pr) 5)
       (symbol? (car pr))
       (list? (cadr pr))
       (eq? (caddr pr) '->)
       (let ((callee (list-ref pr 4)))
         (and (string? callee) (fx> (string-length callee) 0)))))

(def (ffi-binding-table-admitted? headers fns inline-fns) => :boolean
  (and (list? headers)
       (list? fns)
       (list? inline-fns)
       (let ((total (fx+ (length fns) (length inline-fns))))
         (and (fx<= total +ffi-hardware-only-cap+)
              (let hlp ((hs headers)) => :boolean
                (or (null? hs) (and (ffi-header-safe? (car hs)) (hlp (cdr hs)))))
              (let ((seen (make-hash-table-eq size: (fxmax 8 total))))
                (and (let flp ((fs fns)) => :boolean
                       (if (null? fs)
                         #t
                         (let ((sp (car fs)))
                           (and (ffi-fn-spec-valid? sp)
                                (not (hash-key? seen (car sp)))
                                (begin (hash-put! seen (car sp) #t) (flp (cdr fs)))))))
                     (let ilp ((is inline-fns)) => :boolean
                       (if (null? is)
                         #t
                         (let ((pr (car is)))
                           (and (ffi-inline-spec-valid? pr)
                                (not (hash-key? seen (car pr)))
                                (begin (hash-put! seen (car pr) #t) (ilp (cdr is)))))))))))))

(def FfiSyntaxContract.
  (force-object
    (.o feature-name:     'csrc-ffi-syntax-wall
        hardware-ffi-cap: +ffi-hardware-only-cap+
        header-safe?:     ffi-header-safe?
        include-line:     ffi-header->include-line
        fn-spec-valid?:   ffi-fn-spec-valid?
        inline-valid?:    ffi-inline-spec-valid?
        table-admitted?:  ffi-binding-table-admitted?)))

(def (ffi-syntax-sealed?) => :boolean
  (and (fx= +ffi-hardware-only-cap+ 37)
       (and FfiSyntaxContract. #t)))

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
              (_check-dups
                (let ((seen (make-hash-table-eq)))
                  (for-each
                    (lambda (sym)
                      (when (hash-key? seen sym)
                        (raise-syntax-error 'define-c-ffi "duplicate FFI binding symbol" stx sym))
                      (hash-put! seen sym #t))
                    all-syms)))
              (_check-cap
                (when (> (length pub-syms) 37)
                  (raise-syntax-error 'define-c-ffi "FFI public binding count exceeds hardware-only wall (37)" stx (length pub-syms))))
              (c-decl-sym (string->symbol "c-declare"))
              (c-type-sym (string->symbol "c-define-type"))
              (c-lam-sym  (string->symbol "c-lambda"))
              (c-code-sym (string->symbol "##c-code"))
              (hdr-forms
                (map (lambda (h)
                       (unless (and (string? h) (> (string-length h) 0)
                                    (let lp ((i 0) (n (string-length h)))
                                      (if (>= i n) #t
                                        (let ((ch (string-ref h i)))
                                          (if (or (char=? ch #\newline) (char=? ch #\return) (char=? ch #\nul))
                                            #f
                                            (lp (+ i 1) n))))))
                         (raise-syntax-error 'define-c-ffi "invalid FFI header path" stx h))
                       `(,c-decl-sym
                          ,(if (char=? (string-ref h 0) #\<)
                             (string-append "#include " h)
                             (string-append "#include \"" h "\""))))
                     headers))
              (ptr-forms
                (apply append
                  (map (lambda (t)
                         (let* ((ts   (symbol->string t))
                                (tptr (string->symbol (string-append ts "*"))))
                           `((,c-type-sym ,t ,ts)
                             (,c-type-sym ,tptr (pointer ,t)))))
                       ptrs)))
              (type-forms (map (lambda (t) `(,c-type-sym ,(car t) ,(cadr t))) types))
              (decl-forms (map (lambda (d) `(,c-decl-sym ,d)) decls))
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
                    (list `(,c-decl-sym ,(c-tree->string unit))))))
              (def-forms
                (map (lambda (sp)
                       `(define ,(list-ref sp 0)
                          (,c-lam-sym ,(list-ref sp 1) ,(list-ref sp 2) ,(list-ref sp 3))))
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
                                    (,c-code-sym ,c-stmt ,@anames))))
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
