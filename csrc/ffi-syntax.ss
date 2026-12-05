;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared Compile-Time Gambit FFI Macro (`csrc/ffi-syntax.ss`, Stage V):
;;;   Single-source-of-truth `define-c-ffi` macro expanding declarative S-expr
;;;   binding tables into `(export ...)`, `(extern ...)`, `(begin-foreign ...)`
;;;   headers, pointer types, C vector shims, Gambit `(namespace ...)`, and
;;;   native `(define <sym> (c-lambda <args> <ret> <c-expr>))` — eliminating
;;;   4x duplicated symbol lists and manual `const char *` C shim wrappers
;;;   across all `csrc/ffi-*.ss` modules with zero runtime overhead.

(export define-c-ffi)

(defsyntax (define-c-ffi stx)
  (syntax-case stx ()
    ((ctx ns-prefix clause ...)
     (let* ((ns      (syntax->datum #'ns-prefix))
            (clauses (syntax->datum #'(clause ...)))
            (headers '())
            (decls   '())
            (ptrs    '())
            (types   '())
            (fns     '())
            (int-fns '()))
       (for-each
         (lambda (cl)
           (case (car cl)
             ((headers)   (set! headers (append headers (cdr cl))))
             ((decls)     (set! decls   (append decls   (cdr cl))))
             ((ptr-types) (set! ptrs    (append ptrs    (cdr cl))))
             ((types)     (set! types   (append types   (cdr cl))))
             ((fns)       (set! fns     (append fns     (cdr cl))))
             ((internal)  (set! int-fns (append int-fns (cdr cl))))
             (else (error "define-c-ffi: unknown clause" (car cl)))))
         clauses)
       (let* ((pub-syms (map car fns))
              (all-fns  (append fns int-fns))
              (all-syms (map car all-fns))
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
              (def-forms
                (map (lambda (sp)
                       `(define ,(list-ref sp 0)
                          (c-lambda ,(list-ref sp 1) ,(list-ref sp 2) ,(list-ref sp 3))))
                     all-fns)))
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
                (namespace (,ns ,@all-syms))
                ,@def-forms))))))))
