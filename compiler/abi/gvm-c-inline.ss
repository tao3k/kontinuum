;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compile-Time `c-ast` / `c-abi` -> `c-declare` + `##c-code` Bare-Metal GVM
;;; Host Basic-Block Inliner (`compiler/abi/gvm-c-inline.ss`).
;;;
;;; Eliminates standard `c-lambda` `___CFUN_...` C wrapper frames and `call`/`ret`
;;; transitions by flattening validated `compiler/abi/c/` CSTs (`static inline`
;;; C11 micro-primitives + static `c-abi` byte offsets & `_Static_assert`s)
;;; at macro-expansion time directly into:
;;;   1. `(begin-foreign (c-declare <validated-c11-cst>) ...)` in the same `.c` unit
;;;   2. `(##c-code <cst-rendered-stmt> arg ...)` reading `___ARG1..N` and
;;;      writing `___RESULT` directly inside the GVM host function (`___H_...`).

(import (for-syntax "./c/tree.ss"
                    "./c/audit.ss"
                    "./c-ast.ss")
        "./c/tree.ss"
        "./c/audit.ss"
        "./c-ast.ss")

(export
  c-abi-power-of-two?
  c-abi-scalar-size-align
  c-abi-layout-valid?
  gvm-abi-arg-tag-valid?
  gvm-abi-ret-tag-valid?
  compute-c-abi-struct-layout
  c-abi-layout->c-nodes
  build-gvm-c-code-stmt
  define-gvm-c-ast-primitives)

(defrules %def-both-phases ()
  ((_ form ...)
   (begin
     (begin-syntax form ...)
     form ...)))

(%def-both-phases
  (def (c-abi-power-of-two? n) => :boolean
    (if (and (fixnum? n) (fx> n 0) (fx= (fxand n (fx- n 1)) 0)) #t #f))

  (def (gvm-abi-arg-tag-valid? tag) => :boolean
    (if (memq tag '(fixnum i32 int32 u32 uint32 i64 int64 u64 uint64
                    bool f64 u8vector u8vector-ro u16vector u32vector
                    s32vector u64vector f32vector f32vector-ro f64vector scmobj))
      #t
      #f))

  (def (gvm-abi-ret-tag-valid? tag) => :boolean
    (if (memq tag '(fixnum i32 int32 u32 uint32 bool void scmobj)) #t #f))

  (def (c-abi-scalar-size-align ty)
    (case ty
      ((uint8_t int8_t uchar char bool)     (cons 1 1))
      ((uint16_t int16_t ushort short)      (cons 2 2))
      ((uint32_t int32_t uint int float)    (cons 4 4))
      ((uint64_t int64_t ulong long double) (cons 8 8))
      (else (error "c-abi-scalar-size-align: unsupported C11 ABI scalar type" ty))))

  (def (%align-up off al)
    (let ((rem (fxmodulo off al)))
      (if (fx= rem 0) off (fx+ off (fx- al rem)))))

  (def (c-abi-layout-valid? layout) => :boolean
    (if (and (list? layout)
             (let ((sn (assq 'struct-name layout))
                   (sz (assq 'sizeof layout))
                   (al (assq 'align layout))
                   (tp (assq 'tail-pad layout))
                   (fs (assq 'fields layout)))
               (and (pair? sn) (symbol? (cdr sn))
                    (pair? sz) (fixnum? (cdr sz)) (fx> (cdr sz) 0)
                    (pair? al) (c-abi-power-of-two? (cdr al))
                    (fx= (fxmodulo (cdr sz) (cdr al)) 0)
                    (pair? tp) (fixnum? (cdr tp)) (fx>= (cdr tp) 0) (fx< (cdr tp) (cdr al))
                    (pair? fs) (list? (cdr fs)) (pair? (cdr fs)))))
      #t
      #f))

  (def (compute-c-abi-struct-layout struct-name field-specs (min-align 1))
    (unless (symbol? struct-name)
      (error "compute-c-abi-struct-layout: struct-name must be a symbol" struct-name))
    (unless (c-abi-power-of-two? min-align)
      (error "compute-c-abi-struct-layout: min-align must be a positive power of two" min-align))
    (unless (and (list? field-specs) (pair? field-specs))
      (error "compute-c-abi-struct-layout: field-specs must be a non-empty list" field-specs))
    (let lp ((fs field-specs) (off 0) (max-al (fxmax 1 min-align)) (acc '()) (pad-idx 0) (seen '()))
      (if (null? fs)
        (let* ((tot  (%align-up off max-al))
               (tpad (fx- tot off)))
          `((struct-name . ,struct-name)
            (sizeof      . ,tot)
            (align       . ,max-al)
            (tail-pad    . ,tpad)
            (fields      . ,(reverse acc))))
        (let ((sp (car fs)))
          (unless (and (list? sp) (fx>= (length sp) 2) (fx<= (length sp) 3))
            (error "compute-c-abi-struct-layout: malformed field spec" sp))
          (let* ((fty   (car sp))
                 (fname (cadr sp))
                 (cnt   (if (pair? (cddr sp)) (caddr sp) #f)))
            (unless (symbol? fname)
              (error "compute-c-abi-struct-layout: field name must be a symbol" sp))
            (when (or (eq? fname '_pad_tail) (memq fname seen))
              (error "compute-c-abi-struct-layout: duplicate or reserved field name" fname))
            (let* ((sa    (c-abi-scalar-size-align fty))
                   (esz   (car sa))
                   (eal   (cdr sa))
                   (ecnt  (if cnt
                            (begin
                              (unless (and (fixnum? cnt) (fx> cnt 0))
                                (error "Invalid c-abi array count" sp))
                              cnt)
                            1))
                   (aoff  (%align-up off eal))
                   (ipad  (fx- aoff off))
                   (fsz   (fx* esz ecnt))
                   (acc1  (if (fx> ipad 0)
                            (cons (list (string->symbol (string-append "_pad_" (number->string pad-idx)))
                                        'uint8_t ipad off ipad #t)
                                  acc)
                            acc))
                   (acc2  (cons (list fname fty cnt aoff fsz #f) acc1)))
              (lp (cdr fs)
                  (fx+ aoff fsz)
                  (fxmax max-al eal)
                  acc2
                  (if (fx> ipad 0) (fx+ pad-idx 1) pad-idx)
                  (cons fname seen))))))))

  (def (c-abi-layout->c-nodes layout)
    (unless (c-abi-layout-valid? layout)
      (error "c-abi-layout->c-nodes: invalid C11 ABI struct layout" layout))
    (let* ((sname (cdr (assq 'struct-name layout)))
           (tot   (cdr (assq 'sizeof layout)))
           (tpad  (cdr (assq 'tail-pad layout)))
           (flds  (cdr (assq 'fields layout)))
           (cflds (append
                    (map (lambda (f)
                           (c-struct-field (c-type-spec '() (list-ref f 1))
                                           (list-ref f 0)
                                           (list-ref f 2)))
                         flds)
                    (if (fx> tpad 0)
                      (list (c-struct-field (c-type-spec '() 'uint8_t) '_pad_tail tpad))
                      '()))))
      (list (c-typedef-struct sname cflds)
            (c-static-assert
              (c-binary "==" (c-sizeof (c-ident sname))
                        (c-number (string-append (number->string tot) "u")))
              (string-append (symbol->string sname) " c-abi static sizeof mismatch")))))

  (def (build-gvm-c-code-stmt c-callee arg-tags ret-tag)
    (unless (and (symbol? c-callee) (fx> (string-length (symbol->string c-callee)) 0))
      (error "build-gvm-c-code-stmt: c-callee must be a non-empty symbol" c-callee))
    (unless (and (list? arg-tags) (fx<= (length arg-tags) 64))
      (error "build-gvm-c-code-stmt: arg-tags must be a list of at most 64 tags" arg-tags))
    (unless (gvm-abi-ret-tag-valid? ret-tag)
      (error "build-gvm-c-code-stmt: unsupported GVM ABI return tag" ret-tag))
    (let* ((arg-nodes
             (let lp ((ts arg-tags) (idx 1) (acc '()))
               (if (null? ts)
                 (reverse acc)
                 (let* ((garg (c-ident (string->symbol (string-append "___ARG" (number->string idx)))))
                        (expr (case (car ts)
                                ((fixnum)      (c-call '___INT (list garg)))
                                ((i32 int32)   (c-cast (c-type-spec '() 'int32_t) (c-call '___INT (list garg))))
                                ((u32 uint32)  (c-cast (c-type-spec '() 'uint32_t) (c-call '___INT (list garg))))
                                ((i64 int64)   (c-cast (c-type-spec '() 'int64_t) (c-call '___INT (list garg))))
                                ((u64 uint64)  (c-cast (c-type-spec '() 'uint64_t) (c-call '___INT (list garg))))
                                ((bool)        (c-cond (c-call '___FALSEP (list garg)) (c-number "0") (c-number "1")))
                                ((f64)         (c-call '___F64UNBOX (list garg)))
                                ((u8vector)    (c-call '___CAST (list (c-type-spec '() 'uint8_t '*)
                                                                      (c-call '___BODY_AS (list garg (c-ident '___tU8VECTOR))))))
                                ((u8vector-ro) (c-call '___CAST (list (c-type-spec '(const) 'uint8_t '*)
                                                                      (c-call '___BODY_AS (list garg (c-ident '___tU8VECTOR))))))
                                ((u16vector)   (c-call '___CAST (list (c-type-spec '() 'uint16_t '*)
                                                                      (c-call '___BODY_AS (list garg (c-ident '___tU16VECTOR))))))
                                ((u32vector)   (c-call '___CAST (list (c-type-spec '() 'uint32_t '*)
                                                                      (c-call '___BODY_AS (list garg (c-ident '___tU32VECTOR))))))
                                ((s32vector)   (c-call '___CAST (list (c-type-spec '() 'int32_t '*)
                                                                      (c-call '___BODY_AS (list garg (c-ident '___tS32VECTOR))))))
                                ((u64vector)   (c-call '___CAST (list (c-type-spec '() 'uint64_t '*)
                                                                      (c-call '___BODY_AS (list garg (c-ident '___tU64VECTOR))))))
                                ((f32vector)   (c-call '___CAST (list (c-type-spec '() 'float '*)
                                                                      (c-call '___BODY_AS (list garg (c-ident '___tF32VECTOR))))))
                                ((f32vector-ro)(c-call '___CAST (list (c-type-spec '(const) 'float '*)
                                                                      (c-call '___BODY_AS (list garg (c-ident '___tF32VECTOR))))))
                                ((f64vector)   (c-call '___CAST (list (c-type-spec '() 'double '*)
                                                                      (c-call '___BODY_AS (list garg (c-ident '___tF64VECTOR))))))
                                ((scmobj)      garg)
                                (else (error "build-gvm-c-code-stmt: unsupported GVM ABI argument tag" (car ts))))))
                   (lp (cdr ts) (fx+ idx 1) (cons expr acc))))))
           (call-n (c-call c-callee arg-nodes))
           (stmts  (case ret-tag
                     ((fixnum i32 int32 u32 uint32)
                      (list (c-expr-stmt (c-assign "=" (c-ident '___RESULT) (c-call '___FIX (list call-n))))))
                     ((bool)
                      (list (c-expr-stmt (c-assign "=" (c-ident '___RESULT) (c-call '___BOOLEAN (list call-n))))))
                     ((void)
                      (list (c-expr-stmt call-n)
                            (c-expr-stmt (c-assign "=" (c-ident '___RESULT) (c-ident '___VOID)))))
                     ((scmobj)
                      (list (c-expr-stmt (c-assign "=" (c-ident '___RESULT) call-n))))
                     (else (error "build-gvm-c-code-stmt: unsupported GVM ABI return tag" ret-tag)))))
      (c-tree->string (c-translation-unit stmts)))))

(begin-syntax
  (def (%compile-gvm-c-ast-bundle ctx-id full-stx clauses)
    (let ((includes    '("<stdint.h>" "<stddef.h>"))
          (audit-0ulp? #t)
          (abi-structs '())
          (ast-items   '())
          (prims       '()))
      (for-each
        (lambda (cl)
          (case (car cl)
            ((includes)     (set! includes (cdr cl)))
            ((audit-0ulp?)  (set! audit-0ulp? (and (cadr cl) #t)))
            ((c-abi-struct) (set! abi-structs (cons (cdr cl) abi-structs)))
            ((c-ast)        (set! ast-items (append ast-items (cdr cl))))
            ((primitives)   (set! prims (append prims (cdr cl))))
            (else (raise-syntax-error 'define-gvm-c-ast-primitives
                                      "unknown GVM C-AST clause" full-stx cl))))
        clauses)
      (let* ((rev-structs (reverse abi-structs))
             (layouts
               (map (lambda (sp)
                      (compute-c-abi-struct-layout
                        (list-ref sp 0) (cdddr sp) (list-ref sp 2)))
                    rev-structs))
             (pfx-list       (map (lambda (sp) (list-ref sp 1)) rev-structs))
             (struct-c-nodes (apply append (map c-abi-layout->c-nodes layouts)))
             (raw-fn-nodes
               (filter (lambda (n)
                         (not (or (c-node-of? n 'CommentItem)
                                  (c-node-of? n 'BlankLine)
                                  (c-node-of? n 'DirectiveItem))))
                       (c-node-children
                         (c-header->c-tree `(c-header KONT_TMP_H () ,@ast-items)))))
             (clean-unit
               (c-translation-unit
                 (append
                   (map (lambda (h) (c-directive (string-append "#include " h))) includes)
                   struct-c-nodes
                   raw-fn-nodes))))
        (c-tree-validate! clean-unit)
        (when (and audit-0ulp? (not (c-tree-audit-0ulp-clean? clean-unit)))
          (raise-syntax-error 'define-gvm-c-ast-primitives
            "C-AST static Audit0ULP gate rejected fast-math or FP16 accumulator"
            full-stx (c-tree-audit-0ulp-report clean-unit)))
        (let* ((c-decl-str (c-tree->string clean-unit))
               (offset-defs
                 (apply append
                   (map (lambda (lay pfx)
                          (let* ((ps  (symbol->string pfx))
                                 (szs (string->symbol (string-append "+" ps "-sizeof+")))
                                 (als (string->symbol (string-append "+" ps "-alignof+")))
                                 (fds (filter (lambda (f) (not (list-ref f 5)))
                                              (cdr (assq 'fields lay)))))
                            (append
                              `((def ,szs ,(cdr (assq 'sizeof lay)))
                                (def ,als ,(cdr (assq 'align lay))))
                              (map (lambda (f)
                                     (let ((osym (string->symbol
                                                   (string-append "+" ps "-"
                                                                  (symbol->string (list-ref f 0))
                                                                  "-offset+"))))
                                       `(def ,osym ,(list-ref f 3))))
                                   fds))))
                        layouts pfx-list)))
               (offset-exports (map cadr offset-defs))
               (extern-specs
                 (map (lambda (pr)
                        (let* ((sfn    (list-ref pr 0))
                               (callee (list-ref pr 4))
                               (gvm-id (string->symbol
                                         (string-append "__kont_gvm_inline_"
                                                        (symbol->string callee)))))
                          (list sfn gvm-id)))
                      prims))
               (c-code-sym (string->symbol "##c-code"))
               (c-decl-sym (string->symbol "c-declare"))
               (foreign-defs
                 (map (lambda (pr)
                        (let* ((aspecs (list-ref pr 1))
                               (rtag   (list-ref pr 3))
                               (callee (list-ref pr 4))
                               (anames (map car aspecs))
                               (atags  (map cadr aspecs))
                               (c-stmt (build-gvm-c-code-stmt callee atags rtag))
                               (gvm-id (string->symbol
                                         (string-append "__kont_gvm_inline_"
                                                        (symbol->string callee)))))
                          `(define (,gvm-id ,@anames)
                             (,c-code-sym ,c-stmt ,@anames))))
                      prims))
               (prim-exports (map car prims)))
          (datum->syntax
            ctx-id
            `(begin
               (export ,@offset-exports ,@prim-exports)
               (extern ,@extern-specs)
               (begin-foreign
                 (,c-decl-sym ,c-decl-str)
                 (declare (not safe) (block) (inlining-limit 1000))
                 ,@foreign-defs)
               ,@offset-defs)))))))

(defsyntax (define-gvm-c-ast-primitives stx)
  (syntax-case stx ()
    ((ctx clause ...)
     (%compile-gvm-c-ast-bundle #'ctx stx (syntax->datum #'(clause ...))))))
