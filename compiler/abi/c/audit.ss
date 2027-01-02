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

(declare (block) (standard-bindings) (extended-bindings))

(import "./tree.ss" "./npu-audit.ss" "./audit-resources.ss")

(export
  (import: "./npu-audit.ss")
  c-type-is-fp16? c-type-scalar-bytes c-type-gpr-words
  c-tree-validate! c-tree-static-sram-bytes
  c-tree-audit-0ulp-report c-tree-audit-0ulp-clean?
  c-tree-summary c-strip-comments-and-strings
  (struct-out c-tree-resource-report)
  c-tree-has-unsafe-exp-inverse-decay? analyze-c-tree-resources
  c-abi-audit-forbidden-fastmath? c-abi-audit-barrier-callee? c-abi-audit-sealed?)

(def (%make-eq-set syms)
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t)) syms)
    ht))

(def (%make-str-set strs)
  (let ((ht (make-hash-table)))
    (for-each (lambda (s) (hash-put! ht s #t)) strs)
    ht))

(def +c-fp16-type-set+
  (%make-eq-set
    '(half __half float16_t half2 half4 half8 f16vec2 f16vec4
      simdgroup_half8x8 kont_cuda_wmma_f16_8x8 kont_ascend_cube_f16_8x8 kont_vk_coopmat_f16_8x8)))

(def +c-scalar-bytes-lut+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s 1)) '(bool char uchar int8_t uint8_t))
    (for-each (lambda (s) (hash-put! ht s 2)) '(short ushort int16_t uint16_t half __half float16_t))
    (for-each (lambda (s) (hash-put! ht s 4)) '(int uint int32_t uint32_t float half2 f16vec2 uchar4 char4))
    (for-each (lambda (s) (hash-put! ht s 8)) '(long ulong int64_t uint64_t double float2 uint2 int2 half4 f16vec4 ushort4 short4))
    (for-each (lambda (s) (hash-put! ht s 16)) '(float4 vec4 uint4 int4 half8 ulong2 long2))
    (for-each (lambda (s) (hash-put! ht s 128)) '(simdgroup_half8x8 kont_cuda_wmma_f16_8x8 kont_ascend_cube_f16_8x8 kont_vk_coopmat_f16_8x8))
    (for-each (lambda (s) (hash-put! ht s 256)) '(simdgroup_float8x8 kont_cuda_wmma_f32_8x8 kont_ascend_cube_f32_8x8 kont_vk_coopmat_f32_8x8))
    ht))

(def +c-gpr-words-lut+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s 2))
              '(ulong long int64_t uint64_t double float2 uint2 int2 half4 f16vec4 ushort4 short4
                simdgroup_float8x8 kont_cuda_wmma_f32_8x8 kont_ascend_cube_f32_8x8 kont_vk_coopmat_f32_8x8))
    (for-each (lambda (s) (hash-put! ht s 4)) '(float4 vec4 uint4 int4 half8 ulong2 long2))
    ht))

(def +c-forbidden-fastmath-set+
  (%make-eq-set '(__expf __fdividef __frsqrt_rn __fsqrt_rn __fadd_rz __fmul_rz __fmaf_rz __logf __sinf __cosf __powf)))
(def +c-accum-var-name-set+ (%make-eq-set '(c0 c1 c2 c3 acc acc0 acc1 acc_g acc_u ss)))
(def +c-barrier-callee-set+
  (%make-eq-set '(threadgroup_barrier simdgroup_barrier __syncthreads __syncwarp
                  __threadfence kont_ascend_pipe_barrier barrier)))
(def +c-exp-callee-set+ (%make-eq-set '(exp expf __expf)))
(def +c-fma-callee-set+ (%make-eq-set '(fma __fmaf_rn)))

(def (c-abi-audit-forbidden-fastmath? sym) => :boolean
  (and (symbol? sym) (hash-ref +c-forbidden-fastmath-set+ sym #f) #t))

(def (c-abi-audit-barrier-callee? sym) => :boolean
  (and (symbol? sym) (hash-ref +c-barrier-callee-set+ sym #f) #t))

(def (c-abi-audit-sealed?) => :boolean
  (and (fx= (hash-length +c-fp16-type-set+) 12)
       (fx= (hash-length +c-forbidden-fastmath-set+) 11)
       (fx= (hash-length +c-barrier-callee-set+) 7)))

(def (c-type-is-fp16? (base : :symbol)) => :boolean
  (and (hash-ref +c-fp16-type-set+ base #f) #t))

(def (c-type-scalar-bytes (base : :symbol)) => :fixnum
  (hash-ref +c-scalar-bytes-lut+ base 4))

(def (%parse-uint-lex (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (let lp ((i 0) (acc 0))
      (if (fx>= i n) acc
          (let ((cp (char->integer (string-ref s i))))
            (if (and (fx>= cp 48) (fx<= cp 57))
              (lp (fx+ i 1) (fx+ (fx* acc 10) (fx- cp 48)))
              acc))))))

(def (%parse-uint-strict (s : :string))
  (let ((n (string-length s)))
    (if (fx= n 0)
      #f
      (let lp ((i 0) (acc 0))
        (if (fx>= i n)
          acc
          (let ((cp (char->integer (string-ref s i))))
            (if (and (fx>= cp 48) (fx<= cp 57))
              (lp (fx+ i 1) (fx+ (fx* acc 10) (fx- cp 48)))
              #f)))))))

(def (%first-field-child cs fname)
  (let ((f (c-find-field cs fname)))
    (and f (pair? (c-field-children f)) (car (c-field-children f)))))

(def (%any-in-children x pred)
  (let ((cs (cond ((c-node? x) (c-node-children x))
                  ((c-field? x) (c-field-children x))
                  (else '()))))
    (let lp ((r cs))
      (and (pair? r) (or (pred (car r)) (lp (cdr r)))))))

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
                          (when (and (memq anm '(buffer binding)) arg)
                            (let ((idx (%parse-uint-strict arg)))
                              (unless idx
                                (error "Invalid GPU kernel buffer/binding slot" fn-nm arg))
                              (when (memv idx seen-bufs)
                                (error "Duplicate GPU kernel buffer/binding slot" fn-nm idx))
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

(def (%expr-root-ident e)
  (cond
    ((c-node-of? e 'IdentExpr)   (c-field-first-sym (c-find-field (c-node-children e) 'name)))
    ((or (c-node-of? e 'IndexExpr) (c-node-of? e 'MemberExpr))
     (let ((o (%first-field-child (c-node-children e) 'object))) (and o (%expr-root-ident o))))
    ((c-node-of? e 'GroupedExpr)
     (let ((x (%first-field-child (c-node-children e) 'expr))) (and x (%expr-root-ident x))))
    (else #f)))

(def (c-tree-audit-0ulp-report (unit : c-node)) => :list
  (let ((violations '()))
    (def (violate! kind detail) (set! violations (cons (list kind detail) violations)))
    (def (audit-expr x fp16)
      (cond
        ((c-node-of? x 'IdentExpr)
         (let ((nm (c-field-first-sym (c-find-field (c-node-children x) 'name)))
               (mb (c-field-first-sym (c-find-field (c-node-children x) 'member))))
           (when (and nm (hash-ref +c-forbidden-fastmath-set+ nm #f))
             (violate! 'forbidden-fastmath-call nm))
           (when (and (eq? nm 'fast) mb)
             (violate! 'forbidden-fastmath-call
                       (string->symbol (string-append "fast::" (symbol->string mb)))))))
        ((c-node-of? x 'CallExpr)
         (let* ((cs    (c-node-children x))
                (cname (%call-callee-sym x))
                (args  (filter (lambda (ch) (c-field-of? ch 'argument)) cs)))
           (when (and cname (hash-ref +c-fma-callee-set+ cname #f) (fx>= (length args) 3))
             (let* ((a2 (c-field-children (list-ref args 2)))
                    (r  (and (pair? a2) (%expr-root-ident (car a2)))))
               (when (and r (memq r fp16))
                 (violate! 'fp16-fma-accumulator r))))
           (for-each (lambda (ch) (audit-expr ch fp16)) cs)))
        ((c-node-of? x 'AssignExpr)
         (let* ((cs (c-node-children x))
                (op (c-field-first-lex (c-find-field cs 'operator)))
                (l0 (%first-field-child cs 'left)))
           (when (and (equal? op "+=") l0)
             (let ((r (%expr-root-ident l0)))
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
                 (when (and ety (c-type-is-fp16? ety) nm (hash-ref +c-accum-var-name-set+ nm #f))
                   (violate! 'fp16-accumulator-array nm))
                 (lp (cdr rem) (if (and ety (c-type-is-fp16? ety) nm) (cons nm fp16) fp16))))
              ((c-node-of? st 'VarDeclStmt)
               (let* ((cs (c-node-children st))
                      (ts (%first-field-child cs 'type))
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
                                 (when (hash-ref +c-accum-var-name-set+ nm #f)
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
              ((or (c-node-of? st 'PtxMmaM16N8K16Stmt) (c-node-of? st 'PtxMmaM16N8K32S8Stmt))
               (let ((ds (c-find-field (c-node-children st) 'dst-regs))
                     (cs (c-find-field (c-node-children st) 'c-regs)))
                 (for-each (lambda (f)
                             (when f
                               (for-each (lambda (e)
                                           (let ((r (%expr-root-ident e)))
                                             (when (and r (memq r fp16))
                                               (violate! 'fp16-tc-mma-accumulator r))))
                                         (c-field-children f))))
                           (list ds cs)))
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
           (let* ((qf    (c-find-field (c-node-children it) 'qualifier))
                  (qlexs (if qf (map c-tok-lexeme (filter c-tok? (c-field-children qf))) '()))
                  (nm    (c-field-first-sym (c-find-field (c-node-children it) 'name))))
             (cond ((member "__aicore__" qlexs)     (set! backend 'ascend))
                   ((member "kont_vk_kernel" qlexs) (set! backend 'vulkan))
                   ((member "kernel" qlexs)         (set! backend 'apple-metal))
                   ((member "__global__" qlexs)     (set! backend 'cuda)))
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

(def (c-strip-comments-and-strings (src : :string)) => :string
  (let* ((n (string-length src))
         (buf (make-string n #\space))
         (w 0))
    (let lp ((i 0) (mode 'code))
      (when (fx< i n)
        (let ((c (string-ref src i))
              (nxt (if (fx< (fx+ i 1) n) (string-ref src (fx+ i 1)) #\nul)))
          (case mode
            ((code)
             (cond
               ((and (char=? c #\/) (char=? nxt #\/)) (string-set! buf w #\space) (set! w (fx+ w 1)) (lp (fx+ i 2) 'line-cmt))
               ((and (char=? c #\/) (char=? nxt #\*)) (string-set! buf w #\space) (set! w (fx+ w 1)) (lp (fx+ i 2) 'block-cmt))
               ((char=? c #\")                        (string-set! buf w #\space) (set! w (fx+ w 1)) (lp (fx+ i 1) 'str))
               (else                                   (string-set! buf w c)       (set! w (fx+ w 1)) (lp (fx+ i 1) 'code))))
            ((line-cmt)
             (if (char=? c #\newline)
               (begin (string-set! buf w #\newline) (set! w (fx+ w 1)) (lp (fx+ i 1) 'code))
               (lp (fx+ i 1) 'line-cmt)))
            ((block-cmt)
             (if (and (char=? c #\*) (char=? nxt #\/))
               (lp (fx+ i 2) 'code)
               (begin (when (char=? c #\newline) (string-set! buf w #\newline) (set! w (fx+ w 1)))
                      (lp (fx+ i 1) 'block-cmt))))
            ((str)
             (cond
               ((char=? c #\\) (lp (fx+ i 2) 'str))
               ((char=? c #\") (lp (fx+ i 1) 'code))
               (else            (lp (fx+ i 1) 'str))))))))
    (if (fx= w n) buf (substring buf 0 w))))

;;; =========================================================================
;;; CAKE-Style < 1 ms Pre-Compile Static Hardware Compliance & Bottleneck Model
;;; =========================================================================

(defstruct c-tree-resource-report
  ((admitted?                 : :boolean)
   (blocker-reasons           : :list)
   (bottleneck-class          : :symbol)
   (sram-bytes                : :fixnum)
   (estimated-gprs            : :fixnum)
   (occupancy-cliff?          : :boolean)
   (barrier-count             : :fixnum)
   (smem-hazards              : :list)
   (kloop-alu-unpack-ops      : :fixnum)
   (unrolled-icache-ops       : :fixnum)
   (alu-ops-per-dram-byte     : :flonum)
   (unaligned-block-stride?   : :boolean)
   (indirect-core-addressing? : :boolean)
   (unsafe-exp-inverse-decay? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#c-tree-resource-report)

(def (c-type-gpr-words (base : :symbol) (ptr? : :boolean) (elem-cnt : :fixnum := 1)) => :fixnum
  (if ptr?
    2
    (fx* (fxmax 1 elem-cnt) (hash-ref +c-gpr-words-lut+ base 1))))

(def (%call-callee-sym node)
  (and (c-node-of? node 'CallExpr)
       (let ((c0 (%first-field-child (c-node-children node) 'callee)))
         (cond ((c-node-of? c0 'IdentExpr) (c-field-first-sym (c-find-field (c-node-children c0) 'name)))
               ((c-tok? c0) (string->symbol (c-tok-lexeme c0)))
               (else #f)))))

(def (%call-arg-nodes node)
  (if (c-node-of? node 'CallExpr)
    (let lp ((cs (c-node-children node)) (acc '()))
      (cond ((null? cs) (reverse acc))
            ((and (c-field-of? (car cs) 'argument) (pair? (c-field-children (car cs))))
             (lp (cdr cs) (cons (car (c-field-children (car cs))) acc)))
            (else (lp (cdr cs) acc))))
    '()))

(def (%expr-mentions-exp? x (require-neg-arg? : :boolean := #f))
  (cond
    ((c-node-of? x 'CallExpr)
     (let ((cn (%call-callee-sym x))
           (as (%call-arg-nodes x)))
       (or (and cn (hash-ref +c-exp-callee-set+ cn #f)
                (or (not require-neg-arg?)
                    (and (pair? as)
                         (c-node-of? (car as) 'UnaryExpr)
                         (equal? (c-field-first-lex (c-find-field (c-node-children (car as)) 'operator)) "-"))))
           (%any-in-children x (lambda (ch) (%expr-mentions-exp? ch require-neg-arg?))))))
    (else (%any-in-children x (lambda (ch) (%expr-mentions-exp? ch require-neg-arg?))))))

;; Detects KDA P99 600-bit underflow NaN anti-patterns: `.../exp(...)` or `exp(g_j) * exp(-g_i)`.
(def (%has-unsafe-exp-inverse-decay? x)
  (cond
    ((c-node-of? x 'BinaryExpr)
     (let* ((cs (c-node-children x))
            (op (c-field-first-lex (c-find-field cs 'operator)))
            (l0 (%first-field-child cs 'left))
            (r0 (%first-field-child cs 'right)))
       (or (and (equal? op "/") r0 (%expr-mentions-exp? r0 #f))
           (and (equal? op "*") l0 r0
                (or (and (%expr-mentions-exp? l0 #f) (%expr-mentions-exp? r0 #t))
                    (and (%expr-mentions-exp? r0 #f) (%expr-mentions-exp? l0 #t))))
           (and l0 (%has-unsafe-exp-inverse-decay? l0))
           (and r0 (%has-unsafe-exp-inverse-decay? r0)))))
    (else (%any-in-children x %has-unsafe-exp-inverse-decay?))))

(def (c-tree-has-unsafe-exp-inverse-decay? x) => :boolean
  (and (%has-unsafe-exp-inverse-decay? x) #t))

(def (analyze-c-tree-resources
       (unit : c-node)
       tg-threads:            (tg-threads 128)
       dram-kloop-bytes:      (dram-kloop-bytes 1152)
       max-sram-bytes:        (max-sram-bytes 32768)
       sram-pools-bytes:      (sram-pools #f)
       double-buffer:         (double-buffer 1)
       max-gprs:              (max-gprs #f)
       occupancy-cliff-gprs:  (cliff-gprs 64)
       max-icache-ops:        (max-icache-ops 512)
       require-audit-0ulp?:   (require-0ulp? #t)
       require-npu-pipe-audit?: (require-npu-pipe? #f)
       forbid-indirect-core?: (forbid-indirect? #f))
  => c-tree-resource-report
  (:- (analyze-c-tree-resources-core
        unit make-c-tree-resource-report
        c-tree-static-sram-bytes c-tree-audit-0ulp-report
        c-tree-has-unsafe-exp-inverse-decay? c-type-gpr-words
        c-abi-audit-barrier-callee?
        %parse-uint-lex %first-field-child %any-in-children
        %typespec-info %call-callee-sym %call-arg-nodes
        tg-threads dram-kloop-bytes max-sram-bytes sram-pools double-buffer
        max-gprs cliff-gprs max-icache-ops require-0ulp? require-npu-pipe? forbid-indirect?)
      c-tree-resource-report))
