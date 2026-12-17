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

(import "./tree.ss")

(export
  c-type-is-fp16?
  c-type-scalar-bytes
  c-type-gpr-words
  c-tree-validate!
  c-tree-static-sram-bytes
  c-tree-audit-0ulp-report
  c-tree-audit-0ulp-clean?
  c-tree-summary
  c-strip-comments-and-strings
  (struct-out c-tree-resource-report)
  c-tree-has-unsafe-exp-inverse-decay?
  analyze-c-tree-resources
  c-abi-audit-forbidden-fastmath?
  c-abi-audit-barrier-callee?
  c-abi-audit-sealed?)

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
(def +c-mma-load-callee-set+
  (%make-eq-set '(simdgroup_load mma_load_8x8 kont_cuda_wmma_load_8x8 kont_ascend_cube_load_8x8 kont_vk_coopmat_load_8x8)))
(def +c-mma-store-callee-set+
  (%make-eq-set '(simdgroup_store mma_store_8x8 kont_cuda_wmma_store_8x8 kont_ascend_cube_store_8x8 kont_vk_coopmat_store_8x8)))
(def +c-unpack-op-set+ (%make-str-set '("&" "|" "^" "<<" ">>")))
(def +c-unpack-callee-set+
  (%make-eq-set '(__ushort_as_half __halves2half2 unpackHalf2x16 unpackHalf2x16_lo half half2 half4 float4 f32x4_to_f16x4)))
(def +c-temp-vec-callee-set+ (%make-eq-set '(half4 float4 vec4 f16vec4)))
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

(def (%resolve-smem-root sym smem-set alias-tbl)
  (cond
    ((not sym) #f)
    ((memq sym smem-set) sym)
    ((assq sym alias-tbl) => cdr)
    (else #f)))

(def (%expr-any-smem-root x smem-set alias-tbl)
  (if (c-node-of? x 'IdentExpr)
    (%resolve-smem-root (c-field-first-sym (c-find-field (c-node-children x) 'name)) smem-set alias-tbl)
    (%any-in-children x (lambda (ch) (%expr-any-smem-root ch smem-set alias-tbl)))))

(def (%for-static-trip-count st) => :fixnum
  (let* ((cs (c-node-children st))
         (c0 (%first-field-child cs 'cond))
         (s0 (%first-field-child cs 'step))
         (lim (and c0 (c-node-of? c0 'BinaryExpr)
                   (let ((r0 (%first-field-child (c-node-children c0) 'right)))
                     (and r0 (c-node-of? r0 'NumberExpr)
                          (let ((lx (c-field-first-lex (c-find-field (c-node-children r0) 'value))))
                            (and lx (%parse-uint-lex lx)))))))
         (stp (and s0
                   (cond
                     ((or (c-node-of? s0 'UnaryExpr) (c-node-of? s0 'PostfixExpr)) 1)
                     ((c-node-of? s0 'AssignExpr)
                      (let ((r0 (%first-field-child (c-node-children s0) 'right)))
                        (and r0 (c-node-of? r0 'NumberExpr)
                             (let ((lx (c-field-first-lex (c-find-field (c-node-children r0) 'value))))
                               (and lx (fxmax 1 (%parse-uint-lex lx)))))))
                     (else #f)))))
    (if (and lim stp (fx> lim 0) (fx> stp 0))
      (fxquotient (fx+ lim (fx- stp 1)) stp)
      1)))

(def (%expr-has-index-expr? x)
  (or (c-node-of? x 'IndexExpr) (%any-in-children x %expr-has-index-expr?)))

(def (%stmt-contains-for? stmts)
  (let lp ((xs stmts))
    (and (pair? xs)
         (let ((s (car xs)))
           (or (c-node-of? s 'ForStmt)
               (and (c-node-of? s 'Block) (%stmt-contains-for? (c-node-children s)))
               (and (c-node-of? s 'IfStmt)
                    (let ((tf (c-find-field (c-node-children s) 'then-body))
                          (ef (c-find-field (c-node-children s) 'else-body)))
                      (or (and tf (%stmt-contains-for? (c-field-children tf)))
                          (and ef (%stmt-contains-for? (c-field-children ef))))))
               (lp (cdr xs)))))))

(def (analyze-c-tree-resources
       (unit : c-node)
       tg-threads:            (tg-threads 128)
       dram-kloop-bytes:      (dram-kloop-bytes 1152)
       max-sram-bytes:        (max-sram-bytes 32768)
       max-gprs:              (max-gprs #f)
       occupancy-cliff-gprs:  (cliff-gprs 64)
       max-icache-ops:        (max-icache-ops 512)
       require-audit-0ulp?:   (require-0ulp? #t)
       forbid-indirect-core?: (forbid-indirect? #f))
  => c-tree-resource-report
  (unless (and (fixnum? tg-threads) (fx> tg-threads 0)
               (fixnum? dram-kloop-bytes) (fx> dram-kloop-bytes 0)
               (fixnum? max-sram-bytes) (fx>= max-sram-bytes 0)
               (fixnum? cliff-gprs) (fx> cliff-gprs 0)
               (fixnum? max-icache-ops) (fx>= max-icache-ops 0)
               (or (not max-gprs) (and (fixnum? max-gprs) (fx> max-gprs 0))))
    (error "analyze-c-tree-resources: invalid hardware resource budget"
           tg-threads dram-kloop-bytes max-sram-bytes max-gprs cliff-gprs max-icache-ops))
  (let* ((eff-max-gprs (or max-gprs (if (fx>= tg-threads 256) 72 104)))
         (sram-b       (c-tree-static-sram-bytes unit))
         (audit-viols  (if require-0ulp? (c-tree-audit-0ulp-report unit) '()))
         (unsafe-exp?  (c-tree-has-unsafe-exp-inverse-decay? unit))
         (barriers     0)
         (alu-unpack   0)
         (icache-ops   0)
         (unaligned?   #f)
         (indirect?    #f)
         (hazards      '())
         (peak-gprs    4))
    (def (add-hazard! kind sym)
      (let ((h (list kind sym)))
        (unless (member h hazards)
          (set! hazards (cons h hazards)))))
    (def (scan-unpack-expr! x in-loop?)
      (cond
        ((c-node-of? x 'BinaryExpr)
         (let* ((cs (c-node-children x))
                (op (c-field-first-lex (c-find-field cs 'operator)))
                (r0 (%first-field-child cs 'right)))
           (when (and in-loop? op (hash-ref +c-unpack-op-set+ op #f))
             (set! alu-unpack (fx+ alu-unpack 1)))
           (when (and (equal? op "*") r0 (c-node-of? r0 'NumberExpr))
             (let ((nl (c-field-first-lex (c-find-field (c-node-children r0) 'value))))
               (when nl
                 (let ((v (%parse-uint-lex nl)))
                   (when (or (fx= v 18) (fx= v 144) (fx= v 210))
                     (set! unaligned? #t))))))
           (for-each (lambda (ch) (scan-unpack-expr! ch in-loop?)) cs)))
        ((or (c-node-of? x 'CastExpr) (c-node-of? x 'TemplateCallExpr))
         (when in-loop? (set! alu-unpack (fx+ alu-unpack 1)))
         (for-each (lambda (ch) (scan-unpack-expr! ch in-loop?)) (c-node-children x)))
        ((c-node-of? x 'CallExpr)
         (let ((cn (%call-callee-sym x)))
           (when (and in-loop? cn (hash-ref +c-unpack-callee-set+ cn #f))
             (set! alu-unpack (fx+ alu-unpack 1))))
         (for-each (lambda (ch) (scan-unpack-expr! ch in-loop?)) (c-node-children x)))
        ((c-node-of? x 'IndexExpr)
         (let ((ixf (c-find-field (c-node-children x) 'index)))
           (when (and in-loop? ixf (%expr-has-index-expr? ixf))
             (set! indirect? #t)))
         (for-each (lambda (ch) (scan-unpack-expr! ch in-loop?)) (c-node-children x)))
        ((c-node? x)  (for-each (lambda (ch) (scan-unpack-expr! ch in-loop?)) (c-node-children x)))
        ((c-field? x) (for-each (lambda (ch) (scan-unpack-expr! ch in-loop?)) (c-field-children x)))))
    (def (expr-temp-words x) => :fixnum
      (fx+ 0
           (cond
             ((c-node-of? x 'CallExpr)
              (let ((cn (%call-callee-sym x))
                    (as (%call-arg-nodes x)))
                (fx+ (if (and cn (hash-ref +c-temp-vec-callee-set+ cn #f)) 2 0)
                     (foldl (lambda (a acc) (fx+ acc (expr-temp-words a))) 0 as))))
             ((c-node? x)  (foldl (lambda (c acc) (fx+ acc (expr-temp-words c))) 0 (c-node-children x)))
             ((c-field? x) (foldl (lambda (c acc) (fx+ acc (expr-temp-words c))) 0 (c-field-children x)))
             (else 0))))
    (def (walk-kernel kdecl)
      (let ((smem-set   '())
            (alias-tbl  '())
            (written-sb '())
            (read-sb    '()))
        (def (mark-write! s)
          (when (and s (not (memq s written-sb)))
            (set! written-sb (cons s written-sb))))
        (def (mark-read! s)
          (when s
            (when (memq s written-sb)
              (add-hazard! 'smem-raw-missing-barrier s))
            (unless (memq s read-sb)
              (set! read-sb (cons s read-sb)))))
        (def (clear-barrier!)
          (set! barriers (fx+ barriers 1))
          (set! written-sb '())
          (set! read-sb '()))
        (def (walk-stmts stmts live-gprs in-loop? unroll-next?)
          (let ((cur-live live-gprs)
                (phase-temp 0)
                (unroll? unroll-next?))
            (for-each
              (lambda (st)
                (when (c-node? st)
                  (cond
                    ((c-node-of? st 'DirectiveItem)
                     (let ((rl (c-field-first-lex (c-find-field (c-node-children st) 'raw))))
                       (when (and rl (fx>= (string-length rl) 14)
                                  (string=? (substring rl 0 14) "#pragma unroll"))
                         (set! unroll? #t))))
                    ((c-node-of? st 'SharedDecl)
                     (let* ((cs   (c-node-children st))
                            (tail (let lp ((r cs))
                                    (cond ((null? r) #f)
                                          ((or (c-node-of? (car r) 'SharedArrayTail)
                                               (c-node-of? (car r) 'SharedPtrTail)) (car r))
                                          (else (lp (cdr r))))))
                            (nm   (and tail (c-field-first-sym (c-find-field (c-node-children tail) 'name)))))
                       (when (and nm (not (memq nm smem-set)))
                         (set! smem-set (cons nm smem-set)))))
                    ((c-node-of? st 'VarDeclStmt)
                     (set! icache-ops (fx+ icache-ops 1))
                     (let* ((cs (c-node-children st))
                            (tf (c-find-field cs 'type))
                            (ts (and tf (pair? (c-field-children tf)) (car (c-field-children tf)))))
                       (when (c-node-of? ts 'TypeSpec)
                         (let-values (((base ptr?) (%typespec-info ts)))
                           (for-each
                             (lambda (ch)
                               (when (c-node-of? ch 'Declarator)
                                 (let* ((dcs (c-node-children ch))
                                        (nm  (c-field-first-sym (c-find-field dcs 'name)))
                                        (d0l (c-field-first-lex (c-find-field dcs 'dim0)))
                                        (cnt (if d0l (%parse-uint-lex d0l) 1))
                                        (inf (c-find-field dcs 'init)))
                                   (when inf
                                     (scan-unpack-expr! inf in-loop?)
                                     (set! phase-temp (fx+ phase-temp (fxmin 4 (expr-temp-words inf))))
                                     (let ((sr (%expr-any-smem-root inf smem-set alias-tbl)))
                                       (if (and ptr? sr nm)
                                         (set! alias-tbl (cons (cons nm sr) alias-tbl))
                                         (when sr (mark-read! sr)))))
                                   (set! cur-live (fx+ cur-live (c-type-gpr-words (or base 'uint) ptr? cnt))))))
                             cs))))
                     (when (fx> (fx+ cur-live phase-temp) peak-gprs)
                       (set! peak-gprs (fx+ cur-live phase-temp))))
                    ((c-node-of? st 'ExprStmt)
                     (set! icache-ops (fx+ icache-ops 1))
                     (let* ((ef (c-find-field (c-node-children st) 'expr))
                            (e0 (and ef (pair? (c-field-children ef)) (car (c-field-children ef)))))
                       (when e0
                         (scan-unpack-expr! e0 in-loop?)
                         (cond
                           ((c-node-of? e0 'CallExpr)
                            (let ((cn (%call-callee-sym e0))
                                  (as (%call-arg-nodes e0)))
                              (cond
                                ((and cn (hash-ref +c-barrier-callee-set+ cn #f))
                                 (clear-barrier!)
                                 (set! phase-temp 0))
                                ((and cn (hash-ref +c-mma-load-callee-set+ cn #f))
                                 (when (fx>= (length as) 2)
                                   (mark-read! (%expr-any-smem-root (list-ref as 1) smem-set alias-tbl))))
                                ((and cn (hash-ref +c-mma-store-callee-set+ cn #f))
                                 (when (fx>= (length as) 2)
                                   (mark-write! (%expr-any-smem-root (list-ref as 1) smem-set alias-tbl))))
                                (else
                                 (for-each
                                   (lambda (a) (mark-read! (%expr-any-smem-root a smem-set alias-tbl)))
                                   as)))))
                           ((c-node-of? e0 'AssignExpr)
                            (let* ((acs (c-node-children e0))
                                   (lf  (c-find-field acs 'left))
                                   (rf  (c-find-field acs 'right))
                                   (l0  (and lf (pair? (c-field-children lf)) (car (c-field-children lf))))
                                   (r0  (and rf (pair? (c-field-children rf)) (car (c-field-children rf))))
                                   (ls  (and l0 (%expr-any-smem-root l0 smem-set alias-tbl)))
                                   (rs  (and r0 (%expr-any-smem-root r0 smem-set alias-tbl))))
                              (when rs (mark-read! rs))
                              (when r0
                                (set! phase-temp (fx+ phase-temp (fxmin 4 (expr-temp-words r0))))
                                (when (fx> (fx+ cur-live phase-temp) peak-gprs)
                                  (set! peak-gprs (fx+ cur-live phase-temp))))
                              (when ls (mark-write! ls))))))))
                    ((c-node-of? st 'Block)
                     ;; Pipelined sibling scopes before a barrier retain hoistable load/unpack pressure.
                     (let ((sub-end (walk-stmts (c-node-children st) (fx+ cur-live (fxmin 16 phase-temp)) in-loop? #f)))
                       (set! phase-temp (fx+ phase-temp (fxmin 6 (fxmax 0 (fx- sub-end cur-live)))))))
                    ((c-node-of? st 'IfStmt)
                     (set! icache-ops (fx+ icache-ops 1))
                     (let ((cf (c-find-field (c-node-children st) 'cond))
                           (tf (c-find-field (c-node-children st) 'then-body))
                           (ef (c-find-field (c-node-children st) 'else-body))
                           (w-save written-sb)
                           (r-save read-sb))
                       (when cf (scan-unpack-expr! cf in-loop?))
                       (let ((w-then '()) (r-then '()))
                         (when tf
                           (for-each (lambda (b) (when (c-node-of? b 'Block) (walk-stmts (c-node-children b) cur-live in-loop? #f)))
                                     (c-field-children tf))
                           (set! w-then written-sb)
                           (set! r-then read-sb))
                         (when ef
                           (set! written-sb w-save)
                           (set! read-sb r-save)
                           (for-each (lambda (b) (when (c-node-of? b 'Block) (walk-stmts (c-node-children b) cur-live in-loop? #f)))
                                     (c-field-children ef)))
                         (for-each (lambda (s) (unless (memq s written-sb) (set! written-sb (cons s written-sb)))) w-then)
                         (for-each (lambda (s) (unless (memq s read-sb) (set! read-sb (cons s read-sb)))) r-then))))
                    ((or (c-node-of? st 'ForStmt) (c-node-of? st 'WhileStmt))
                     (let* ((is-for? (c-node-of? st 'ForStmt))
                            (trips   (if (and is-for? unroll?) (%for-static-trip-count st) 1))
                            (bf      (c-find-field (c-node-children st) 'body))
                            (bstmts  (if (and bf (pair? (c-field-children bf)) (c-node-of? (car (c-field-children bf)) 'Block))
                                       (c-node-children (car (c-field-children bf)))
                                       '()))
                            (b-before barriers)
                            (ic-before icache-ops))
                       (set! unroll? #f)
                       ;; KDA fixed-shape micro-kernel rule: nested dynamic loop indexing global routing arrays!
                       (when (and (%stmt-contains-for? bstmts)
                                  (let chk ((xs bstmts))
                                    (and (pair? xs)
                                         (or (and (c-node-of? (car xs) 'VarDeclStmt) (%expr-has-index-expr? (car xs)))
                                             (chk (cdr xs))))))
                         (set! indirect? #t))
                       (let* ((body-end (walk-stmts bstmts (fx+ cur-live 1) #t #f))
                              (body-delta (fxmax 0 (fx- body-end (fx+ cur-live 1))))
                              (ic-delta   (fxmax 1 (fx- icache-ops ic-before))))
                         (when (fx> trips 1)
                           (set! icache-ops (fx+ ic-before (fx* trips ic-delta)))
                           (let ((pipelined (fx+ cur-live (fx* (fxmin trips 12) (fx+ body-delta 1)))))
                             (when (fx> pipelined peak-gprs)
                               (set! peak-gprs pipelined))))
                         ;; Loop back-edge WAR hazard check: if the loop contained at least 1 barrier
                         ;; (staging loop) and left an smem array in `read-sb` or `written-sb` at exit!
                         (when (fx> barriers b-before)
                           (for-each (lambda (s) (add-hazard! 'smem-loop-war-missing-barrier s)) read-sb)
                           (for-each (lambda (s) (add-hazard! 'smem-loop-war-missing-barrier s)) written-sb))))))))
              stmts)
            cur-live))
        (let ((bf (c-find-field (c-node-children kdecl) 'body)))
          (when (and bf (pair? (c-field-children bf)) (c-node-of? (car (c-field-children bf)) 'Block))
            (walk-stmts (c-node-children (car (c-field-children bf))) 4 #f #f)))))
    (if (c-node-of? unit 'TranslationUnit)
      (for-each (lambda (it) (when (c-node-of? it 'KernelDecl) (walk-kernel it))) (c-node-children unit))
      (when (c-node-of? unit 'KernelDecl) (walk-kernel unit)))
    (let* ((rho-unpack (fl/ (exact->inexact alu-unpack) (exact->inexact (fxmax 1 dram-kloop-bytes))))
           (cliff?     (fx>= peak-gprs cliff-gprs))
           (blockers   '()))
      (when unsafe-exp?
        (set! blockers (cons 'unsafe-exp-inverse-decay blockers)))
      (when (and forbid-indirect? indirect?)
        (set! blockers (cons 'varlen-routing-mixed-in-microkernel blockers)))
      (when (pair? audit-viols)
        (set! blockers (cons 'audit-0ulp-fastmath-violation blockers)))
      (when (fx> icache-ops max-icache-ops)
        (set! blockers (cons 'icache-unroll-exceeded blockers)))
      (when (fx> peak-gprs eff-max-gprs)
        (set! blockers (cons 'register-spill-exceeded blockers)))
      (when (fx> sram-b max-sram-bytes)
        (set! blockers (cons 'sram-budget-exceeded blockers)))
      (when (pair? hazards)
        (set! blockers (cons 'smem-barrier-hazard blockers)))
      (let ((bneck (cond
                     (cliff? 'register-spill-risk)
                     ((or (and unaligned? (>= rho-unpack 0.015))
                          (>= rho-unpack 0.08))
                      'alu-unpack-bound)
                     ((fx> sram-b (fxquotient max-sram-bytes 3))
                      'sram-occupancy-bound)
                     (else 'memory-fabric-bound))))
        (make-c-tree-resource-report
          (null? blockers)
          (using (bs (reverse blockers) :- :list) bs)
          bneck
          sram-b
          peak-gprs
          cliff?
          barriers
          (using (hs (reverse hazards) :- :list) hs)
          alu-unpack
          icache-ops
          rho-unpack
          unaligned?
          indirect?
          unsafe-exp?)))))
