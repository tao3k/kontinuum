;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Structural Verifier for C11 / Metal MSL / CUDA C++ CSTs
;;; (`compiler/abi/c/audit.ss`):
;;;   Operates identically on BOTH forward-synthesized `c-node` trees AND
;;;   reverse-parsed `gerbil-parser` `c/parser.ss` CSTs:
;;;     - Parameter & Metal `[[buffer(N)]]` slot uniqueness (`c-tree-validate!`)
;;;     - Exact static `threadgroup` / `__shared__` SRAM accounting (`c-tree-static-sram-bytes`)
;;;     - Structured Audit0ULP dataflow analysis (`c-tree-audit-0ulp-report`):
;;;       catches forbidden fast-math intrinsics (`fast::*`, `__expf`, ...) AND
;;;       FP16 accumulators under ANY variable name.
;;;     - Contract projection (`c-tree-summary`).
;;;   Zero `:gerbil-parser` or `:clan/poo` runtime imports (AOT Actor-Fanout safe).

(import "./tree.ss")

(export
  c-type-is-fp16?
  c-type-scalar-bytes
  c-tree-validate!
  c-tree-static-sram-bytes
  c-tree-audit-0ulp-report
  c-tree-audit-0ulp-clean?
  c-tree-summary)

(def (c-type-is-fp16? (base : :symbol)) => :boolean
  (and (memq base '(half __half half2 half4 half8 simdgroup_half8x8)) #t))

(def (c-type-scalar-bytes (base : :symbol)) => :fixnum
  (case base
    ((bool char uchar int8_t uint8_t) 1)
    ((short ushort int16_t uint16_t half __half) 2)
    ((int uint int32_t uint32_t float half2 uchar4 char4) 4)
    ((long ulong int64_t uint64_t double float2 uint2 int2 half4 ushort4 short4) 8)
    ((float4 uint4 int4 half8 ulong2 long2) 16)
    ((simdgroup_half8x8) 128)
    ((simdgroup_float8x8) 256)
    (else 4)))

(def (%parse-uint-lex (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (fx+ 0
         (let lp ((i 0) (acc 0))
           (if (fx>= i n) acc
               (let ((c (string-ref s i)))
                 (if (and (char>=? c #\0) (char<=? c #\9))
                   (lp (fx+ i 1) (fx+ (fx* acc 10) (fx- (char->integer c) (char->integer #\0))))
                   acc)))))))

(def (%typespec-info (ts : c-node))
  (let* ((cs   (c-node-children ts))
         (base (c-field-first-sym (c-find-field cs 'base)))
         (ptr? (let lp ((r cs))
                 (cond ((null? r) #f)
                       ((and (c-tok? (car r)) (string=? (c-tok-lexeme (car r)) "*")) #t)
                       (else (lp (cdr r)))))))
    (values base ptr?)))

(def (c-tree-validate! (unit : c-node)) => :boolean
  (for-each
    (lambda (item)
      (when (or (c-node-of? item 'KernelDecl) (c-node-of? item 'InlineFnDecl))
        (let ((fn-nm (c-field-first-sym (c-find-field (c-node-children item) 'name)))
              (seen-names '()) (seen-bufs '()))
          (for-each
            (lambda (ch)
              (when (c-node-of? ch 'ParamDecl)
                (let* ((pcs (c-node-children ch))
                       (pnm (c-field-first-sym (c-find-field pcs 'name))))
                  (when (and pnm (memq pnm seen-names))
                    (error "Duplicate C/GPU parameter name" fn-nm pnm))
                  (when pnm (set! seen-names (cons pnm seen-names)))
                  (for-each
                    (lambda (pc)
                      (when (c-node-of? pc 'MetalAttr)
                        (let* ((acs (c-node-children pc))
                               (anm (c-field-first-sym (c-find-field acs 'attr-name)))
                               (arg (c-field-first-lex (c-find-field acs 'attr-arg))))
                          (when (and (eq? anm 'buffer) arg)
                            (let ((idx (%parse-uint-lex arg)))
                              (when (memv idx seen-bufs)
                                (error "Duplicate GPU kernel buffer slot" fn-nm idx))
                              (set! seen-bufs (cons idx seen-bufs)))))))
                    pcs))))
            (c-node-children item)))))
    (c-node-children unit))
  #t)

(def (%node-sram-bytes x) => :fixnum
  (fx+ 0
       (cond
         ((c-node-of? x 'SharedDecl)
          (let* ((cs   (c-node-children x))
                 (ety  (c-field-first-sym (c-find-field cs 'elem-type)))
                 (tail (let lp ((r cs))
                         (cond ((null? r) #f)
                               ((c-node-of? (car r) 'SharedArrayTail) (car r))
                               (else (lp (cdr r)))))))
            (if (and ety tail)
              (let* ((tcs (c-node-children tail))
                     (d0l (c-field-first-lex (c-find-field tcs 'dim0)))
                     (d1l (c-field-first-lex (c-find-field tcs 'dim1)))
                     (d0  (if d0l (%parse-uint-lex d0l) 0))
                     (d1  (if d1l (%parse-uint-lex d1l) 1)))
                (fx* (fx* d0 d1) (c-type-scalar-bytes ety)))
              0)))
         ((c-node? x)  (foldl (lambda (ch a) (fx+ a (%node-sram-bytes ch))) 0 (c-node-children x)))
         ((c-field? x) (foldl (lambda (ch a) (fx+ a (%node-sram-bytes ch))) 0 (c-field-children x)))
         (else 0))))

(def (c-tree-static-sram-bytes (unit : c-node)) => :fixnum
  (fx+ 0
       (if (c-node-of? unit 'TranslationUnit)
         (let lp ((xs (c-node-children unit)) (mx 0))
           (if (null? xs) mx
               (let ((it (car xs)))
                 (if (or (c-node-of? it 'KernelDecl) (c-node-of? it 'InlineFnDecl))
                   (let ((b (%node-sram-bytes it))) (lp (cdr xs) (if (fx> b mx) b mx)))
                   (lp (cdr xs) mx)))))
         (%node-sram-bytes unit))))

(def +c-forbidden-fastmath+
  '(__expf __fdividef __frsqrt_rn __fsqrt_rn __fadd_rz __fmul_rz __fmaf_rz __logf __sinf __cosf __powf))
(def +c-accum-var-names+ '(c0 c1 c2 c3 acc acc0 acc1 acc_g acc_u ss))

(def (%expr-root-ident e)
  (cond
    ((c-node-of? e 'IdentExpr)   (c-field-first-sym (c-find-field (c-node-children e) 'name)))
    ((c-node-of? e 'IndexExpr)   (let ((f (c-find-field (c-node-children e) 'object)))
                                   (and f (pair? (c-field-children f)) (%expr-root-ident (car (c-field-children f))))))
    ((c-node-of? e 'MemberExpr)  (let ((f (c-find-field (c-node-children e) 'object)))
                                   (and f (pair? (c-field-children f)) (%expr-root-ident (car (c-field-children f))))))
    ((c-node-of? e 'GroupedExpr) (let ((f (c-find-field (c-node-children e) 'expr)))
                                   (and f (pair? (c-field-children f)) (%expr-root-ident (car (c-field-children f))))))
    (else #f)))

(def (c-tree-audit-0ulp-report (unit : c-node)) => :list
  (let ((violations '()))
    (def (violate! kind detail) (set! violations (cons (list kind detail) violations)))
    (def (audit-expr x fp16)
      (cond
        ((c-node-of? x 'IdentExpr)
         (let ((nm (c-field-first-sym (c-find-field (c-node-children x) 'name)))
               (mb (c-field-first-sym (c-find-field (c-node-children x) 'member))))
           (when (and nm (memq nm +c-forbidden-fastmath+))
             (violate! 'forbidden-fastmath-call nm))
           (when (and (eq? nm 'fast) mb)
             (violate! 'forbidden-fastmath-call
                       (string->symbol (string-append "fast::" (symbol->string mb)))))))
        ((c-node-of? x 'CallExpr)
         (let* ((cs    (c-node-children x))
                (cf    (c-find-field cs 'callee))
                (cname (and cf (pair? (c-field-children cf))
                            (let ((c0 (car (c-field-children cf))))
                              (cond ((c-node-of? c0 'IdentExpr) (c-field-first-sym (c-find-field (c-node-children c0) 'name)))
                                    ((c-tok? c0) (string->symbol (c-tok-lexeme c0)))
                                    (else #f)))))
                (args  (filter (lambda (ch) (c-field-of? ch 'argument)) cs)))
           (when (and (memq cname '(fma __fmaf_rn)) (fx>= (length args) 3))
             (let* ((a2 (c-field-children (list-ref args 2)))
                    (r  (and (pair? a2) (%expr-root-ident (car a2)))))
               (when (and r (memq r fp16))
                 (violate! 'fp16-fma-accumulator r))))
           (for-each (lambda (ch) (audit-expr ch fp16)) cs)))
        ((c-node-of? x 'AssignExpr)
         (let* ((cs (c-node-children x))
                (op (c-field-first-lex (c-find-field cs 'operator)))
                (lf (c-find-field cs 'left)))
           (when (and (equal? op "+=") lf (pair? (c-field-children lf)))
             (let ((r (%expr-root-ident (car (c-field-children lf)))))
               (when (and r (memq r fp16))
                 (violate! 'fp16-add-assign-accumulator r))))
           (for-each (lambda (ch) (audit-expr ch fp16)) cs)))
        ((c-node? x)  (for-each (lambda (ch) (audit-expr ch fp16)) (c-node-children x)))
        ((c-field? x) (for-each (lambda (ch) (audit-expr ch fp16)) (c-field-children x)))))
    (def (audit-stmts stmts fp16-in)
      (let lp ((rem stmts) (fp16 fp16-in))
        (when (pair? rem)
          (let ((st (car rem)))
            (cond
              ((or (c-node-of? st 'KernelDecl) (c-node-of? st 'InlineFnDecl))
               (let ((bf (c-find-field (c-node-children st) 'body)))
                 (when bf (audit-stmts (c-field-children bf) '())))
               (lp (cdr rem) fp16))
              ((c-node-of? st 'Block)
               (audit-stmts (c-node-children st) fp16)
               (lp (cdr rem) fp16))
              ((c-node-of? st 'SharedDecl)
               (let* ((cs (c-node-children st))
                      (ety (c-field-first-sym (c-find-field cs 'elem-type)))
                      (tail (let find ((r cs))
                              (cond ((null? r) #f)
                                    ((c-node-of? (car r) 'SharedArrayTail) (car r))
                                    (else (find (cdr r))))))
                      (nm (and tail (c-field-first-sym (c-find-field (c-node-children tail) 'name)))))
                 (for-each (lambda (ch) (audit-expr ch fp16)) cs)
                 (when (and ety (c-type-is-fp16? ety) nm (memq nm +c-accum-var-names+))
                   (violate! 'fp16-accumulator-array nm))
                 (lp (cdr rem) (if (and ety (c-type-is-fp16? ety) nm) (cons nm fp16) fp16))))
              ((c-node-of? st 'VarDeclStmt)
               (let* ((cs (c-node-children st))
                      (tf (c-find-field cs 'type))
                      (ts (and tf (pair? (c-field-children tf)) (car (c-field-children tf))))
                      (next-fp16 fp16))
                 (when (c-node-of? ts 'TypeSpec)
                   (let-values (((base ptr?) (%typespec-info ts)))
                     (let ((is16? (and base (c-type-is-fp16? base) (not ptr?))))
                       (for-each
                         (lambda (ch)
                           (when (c-node-of? ch 'Declarator)
                             (let ((nm (c-field-first-sym (c-find-field (c-node-children ch) 'name)))
                                   (inf (c-find-field (c-node-children ch) 'init)))
                               (when inf (audit-expr inf next-fp16))
                               (when (and is16? nm)
                                 (when (memq nm +c-accum-var-names+)
                                   (violate! 'fp16-accumulator-decl nm))
                                 (set! next-fp16 (cons nm next-fp16))))))
                         cs))))
                 (lp (cdr rem) next-fp16)))
              ((c-node-of? st 'IfStmt)
               (let ((cf (c-find-field (c-node-children st) 'cond))
                     (tf (c-find-field (c-node-children st) 'then-body))
                     (ef (c-find-field (c-node-children st) 'else-body)))
                 (when cf (audit-expr cf fp16))
                 (when tf (audit-stmts (c-field-children tf) fp16))
                 (when ef (audit-stmts (c-field-children ef) fp16)))
               (lp (cdr rem) fp16))
              ((or (c-node-of? st 'ForStmt) (c-node-of? st 'WhileStmt))
               (for-each (lambda (ch)
                           (if (c-field-of? ch 'body)
                             (audit-stmts (c-field-children ch) fp16)
                             (audit-expr ch fp16)))
                         (c-node-children st))
               (lp (cdr rem) fp16))
              ((or (c-node-of? st 'ExprStmt) (c-node-of? st 'ReturnStmt) (c-node-of? st 'ConstStaticArrayStmt))
               (audit-expr st fp16)
               (lp (cdr rem) fp16))
              (else (lp (cdr rem) fp16)))))))
    (if (c-node-of? unit 'TranslationUnit)
      (audit-stmts (c-node-children unit) '())
      (audit-stmts (list unit) '()))
    (using (vs (reverse violations) :- :list) vs)))

(def (c-tree-audit-0ulp-clean? (unit : c-node)) => :boolean
  (null? (c-tree-audit-0ulp-report unit)))

(def (c-tree-summary (unit : c-node)) => :list
  (let ((backend 'c11) (structs '()) (inlines '()) (kernels '()) (static-asserts 0))
    (for-each
      (lambda (it)
        (cond
          ((or (c-node-of? it 'StructDecl) (c-node-of? it 'TypedefStructDecl))
           (let ((nm (c-field-first-sym (c-find-field (c-node-children it) 'name))))
             (when nm (set! structs (cons nm structs)))))
          ((c-node-of? it 'StaticAssertDecl)
           (set! static-asserts (fx+ static-asserts 1)))
          ((c-node-of? it 'InlineFnDecl)
           (let ((nm (c-field-first-sym (c-find-field (c-node-children it) 'name))))
             (when nm (set! inlines (cons nm inlines)))))
          ((c-node-of? it 'KernelDecl)
           (let ((ql (c-field-first-lex (c-find-field (c-node-children it) 'qualifier)))
                 (nm (c-field-first-sym (c-find-field (c-node-children it) 'name))))
             (cond ((equal? ql "kernel")     (set! backend 'apple-metal))
                   ((equal? ql "__global__") (set! backend 'cuda)))
             (when nm (set! kernels (cons nm kernels)))))))
      (c-node-children unit))
    (let* ((sram  (c-tree-static-sram-bytes unit))
           (viols (c-tree-audit-0ulp-report unit))
           (forb  (map cadr viols)))
      `((backend           . ,backend)
        (struct-names      . ,(reverse structs))
        (static-asserts    . ,static-asserts)
        (inline-fn-names   . ,(reverse inlines))
        (kernel-names      . ,(reverse kernels))
        (shared-sram-bytes . ,sram)
        (forbidden-calls   . ,forb)
        (audit-0ulp-ok?    . ,(null? viols))))))
