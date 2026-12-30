;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tile Language: Compact `defrules` + Table-Driven Portable Tile-IR Syntax
;;; (`kernel/s-tile-lang/syntax.ss`).
;;; Private implementation layer of `:tao3k/kontinuum/kernel/s-tile-lang`; never import directly.
;;;
;;; Design (strictly obeys `docs/architecture/poo-mop-coding-style.org` Rule 1):
;;;   - Domain prototypes use native `:clan/poo/object` `(.def ...)`, `(.mix ...)`,
;;;     and `(.cc ...)` directly — ZERO redundant prototype wrapper macros!
;;;   - Kernel surface forms (`tile-kernel`, `tile-kernel-{1d,2d}{,-tid}`) are
;;;     pure declarative `defrules` — ZERO CLOS-MOP, ZERO runtime overhead.
;;;   - ONE data-driven table (`%lowering-op-specs`) drives compile-time
;;;     expansion & arity checking for all 35 `TileLoweringBase.` ops, with
;;;     static macro-expansion-time rejection of raw vendor GPU syntax tokens.
;;;   - Strictly ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .call)
        "./lowering.ss")

(export
  tile-args
  tile-ir
  tile-ir-stmts
  tile-kernel
  tile-kernel-1d
  tile-kernel-1d-tid
  tile-kernel-2d
  tile-kernel-2d-tid
  tile-kernel-npu-bulk
  tile-lang-forbidden-vendor-sym?
  tile-lang-op-known?
  tile-lang-op-arity
  tile-lang-op-lowering-method
  tile-lang-arg-kind-valid?
  tile-lang-expr-portable?
  tile-lang-syntax-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

;; ---------------------------------------------------------------------------
;; 1. Pure `defrules` Kernel Surface Syntax (Zero MOP, Zero Boilerplate)
;; ---------------------------------------------------------------------------

(defrules tile-kernel ()
  ((_ kind L name (arg ...) stmt ...)
   (let ((__L L))
     (.call __L kind name (tile-args __L (arg ...)) (tile-ir-stmts __L stmt ...)))))

(defrules tile-kernel-1d ()     ((_ L name args stmt ...) (tile-kernel .kernel-1d     L name args stmt ...)))
(defrules tile-kernel-1d-tid () ((_ L name args stmt ...) (tile-kernel .kernel-1d-tid L name args stmt ...)))
(defrules tile-kernel-2d ()     ((_ L name args stmt ...) (tile-kernel .kernel-2d     L name args stmt ...)))
(defrules tile-kernel-2d-tid () ((_ L name args stmt ...) (tile-kernel .kernel-2d-tid L name args stmt ...)))
(defrules tile-kernel-npu-bulk () ((_ L name args stmt ...) (tile-kernel .kernel-npu-bulk L name args stmt ...)))

;; ---------------------------------------------------------------------------
;; 2. Table-Driven Portable IR Expander (Compile-Time Arity & Vendor Guard)
;; ---------------------------------------------------------------------------

(begin-syntax
  ;; Forbidden raw vendor GPU tokens rejected at macro-expansion time.
  (def %forbidden-vendor-syms
    (map (lambda (parts) (string->symbol (apply string-append parts)))
         '(("simd" "_sum") ("simd" "_max") ("simd" "_min")
           ("tg-" "array") ("tg-" "barrier") ("sg-" "barrier")
           ("simdgroup_" "float8x8") ("simdgroup_" "half8x8")
           ("simdgroup_" "multiply_accumulate") ("threadgroup_" "position_in_grid")
           ("simdgroup_" "index_in_threadgroup") ("thread_" "index_in_simdgroup")
           ("__" "shared__") ("__" "syncthreads") ("__" "syncwarp")
           ("__" "shfl_xor_sync") ("__" "shfl_down_sync") ("__" "shfl_sync")
           ("__" "ldg") ("__" "dp4a") ("__" "half_as_ushort") ("__" "float2half_rn")
           ("__" "int_as_float") ("__" "float_as_int")
           ("tc-mma-" "m16n8k16") ("tc-mma-" "m16n8k32-s8")
           ("cuda-" "global-kernel") ("cuda-" "shared-array")
           ("block" "Idx") ("thread" "Idx") ("gl_" "WorkGroupID") ("subgroup" "Add")
           ("Set" "Flag") ("Wait" "Flag") ("Data" "CopyPad") ("M" "mad")
           ("pipe_" "barrier") ("CrossCore" "SetFlag") ("CrossCore" "WaitFlag")
           ("__" "cbuf__") ("__" "ca__") ("__" "cb__") ("__" "cc__") ("__" "ubuf__"))))

  (def %forbidden-vendor-sym-set
    (let ((ht (make-hash-table-eq size: 32)))
      (for-each (lambda (s) (hash-put! ht s #t)) %forbidden-vendor-syms)
      ht))

  ;; Single declarative spec table: (ir-op lowering-method arg-kind ...)
  ;; arg-kind in {sym = quoted id or ,expr; expr = recursive tile-ir; val = Scheme expr}.
  (def %lowering-op-specs
    '((gid-1d         .gid-1d)
      (gid-x          .gid-x)
      (gid-y          .gid-y)
      (tid-x          .tid-x)
      (tid-y          .tid-y)
      (barrier        .local-sync)
      (warp-barrier   .warp-sync)
      (device-fence   .device-fence)
      (atomic-u32-ptr .atomic-u32-ptr)
      (gptr-ro        .gptr-ro        sym)
      (gptr-rw        .gptr-rw        sym)
      (gptr-coherent-rw .gptr-coherent-rw sym)
      (lptr-ro        .lptr-ro        sym)
      (lptr-rw        .lptr-rw        sym)
      (priv-ptr       .priv-ptr       sym)
      (mma-acc        .mma-acc-decl   sym)
      (mma-acc-h      .mma-acc-h-decl sym)
      (mma-frag       .mma-frag-decl  sym)
      (ld-f16         .ld-f16         expr)
      (ld-f16-raw     .ld-f16-raw     expr)
      (ldg            .ldg            expr)
      (ldg-u4         .ldg-u4         expr)
      (s8-dp4a        .s8-dp4a        expr expr expr)
      (f32->f16-bits  .f32->f16-bits  expr)
      (f16-bits->f32  .f16-bits->f32  expr)
      (int-bits->f32  .int-bits->f32  expr)
      (f32->int-bits  .f32->int-bits  expr)
      (fadd-rn-op     .fadd-rn-op     expr expr)
      (f32x4->f16x4   .f32x4->f16x4   expr)
      (f32x2->f16x2   .f32x2->f16x2   expr)
      (f16x4->f32x4   .f16x4->f32x4   expr)
      (f16->f32       .f16->f32       expr)
      (warp-sum       .warp-sum       expr)
      (warp-max       .warp-max       expr)
      (warp-min       .warp-min       expr)
      (warp-xor       .warp-xor       expr expr)
      (warp-down      .warp-down      expr expr)
      (warp-bcast-op  .warp-bcast-op  expr expr)
      (u16-as-f16     .u16-as-f16     expr)
      (u16-as-f16r    .u16-as-f16r    expr)
      (u32-as-f16x2   .u32-as-f16x2   expr)
      (f16-lit        .f16-lit        val)
      (ld-ro          .ld-ro          sym  expr)
      (ld-local       .ld-local       sym  expr)
      (lcast          .lcast          sym  expr)
      (cast-ro        .cast-ro        sym  expr)
      (atomic-add-u32 .atomic-add-u32 expr expr)
      (atomic-max-u32 .atomic-max-u32 expr expr)
      (atomic-or-u32  .atomic-or-u32  expr expr)
      (atomic-load-u32 .atomic-load-u32 expr)
      (atomic-store-u32 .atomic-store-u32 expr expr)
      (dot            .dot            expr expr)
      (st-local       .st-local       sym  expr expr)
      (local-array    .local-arr      sym  sym  val)
      (mma-mulacc     .mma-acc        expr expr expr)
      (mma-mul        .mma-mul        expr expr expr)
      (mma-store      .mma-store      expr expr val  expr expr)
      (mma-load       .mma-load       expr expr val  expr expr val)
      (mma-s8-m16n8k32 .mma-s8-m16n8k32
                       expr expr expr expr expr expr expr expr expr expr expr expr expr expr)
      ;; Bulk-Tile + Directed Pipe-Channel portable ops
      (tile-alloc     .tile-alloc     sym  sym  sym  val)
      (tile-dma-copy  .tile-dma-copy  val  val  expr expr val)
      (tile-mma       .tile-mma       val  val  val  val  val  val  val)
      (tile-vec-map   .tile-vec-map   sym  val  val  val)
      (tile-vec-reduce .tile-vec-reduce sym val val  val)
      (pipe-acquire   .pipe-acquire   sym  sym)
      (pipe-release   .pipe-release   sym  sym)
      (pipe-flag-set  .pipe-flag-set  sym  sym  val)
      (pipe-flag-wait .pipe-flag-wait sym  sym  val)
      (cube-mmad-16x16 .cube-mmad-16x16 expr expr expr val val val val)
      (cross-core-flag-set  .cross-core-flag-set  val val)
      (cross-core-flag-wait .cross-core-flag-wait val val)))

  ;; O(1) compile-time op lookup table: op-sym -> #(method kinds expected-arity).
  (def %lowering-op-spec-lut
    (let ((ht (make-hash-table-eq size: 128)))
      (for-each
        (lambda (sp)
          (let ((kinds (cddr sp)))
            (hash-put! ht (car sp) (vector (cadr sp) kinds (length kinds)))))
        %lowering-op-specs)
      ht))

  (def (%check-portable-id! id)
    (when (hash-key? %forbidden-vendor-sym-set (stx-e id))
      (raise-syntax-error 'tile-ir
        "Raw vendor GPU token forbidden inside portable tile-ir DSL" id)))

  (def (%expand-sym stx)
    (syntax-case stx (emit unquote)
      ((emit e) #'e)
      ((unquote e) #'e)
      (id (identifier? #'id) (begin (%check-portable-id! #'id) #'(quote id)))
      (_ (raise-syntax-error 'tile-ir "Expected identifier or ,expr" stx))))

  (def (%expand-by-kind L kind stx)
    (case kind
      ((sym)  (%expand-sym stx))
      ((expr) (%expand-tile-expr L stx))
      ((val)  stx)
      (else   (raise-syntax-error 'tile-ir "Unknown op spec kind" stx))))

  (def (%expand-tile-expr L stx)
    (with-syntax ((LL L))
      (syntax-case stx (emit unquote mma-acc-typed)
        ((emit e) #'e)
        ((unquote e) #'e)
        ((mma-acc-typed f16?-expr name)
         (with-syntax ((n (%expand-sym #'name)))
           #'(if f16?-expr (.call LL .mma-acc-h-decl n) (.call LL .mma-acc-decl n))))
        ((head arg ...)
         (let ((entry (and (identifier? #'head) (hash-get %lowering-op-spec-lut (stx-e #'head)))))
           (if entry
             (let ((meth  (vector-ref entry 0))
                   (kinds (vector-ref entry 1))
                   (arity (vector-ref entry 2))
                   (args  (syntax->list #'(arg ...))))
               (unless (fx= (length args) arity)
                 (raise-syntax-error 'tile-ir "Arity mismatch in portable tile-ir op" stx))
               (with-syntax ((m (datum->syntax #'head meth))
                             ((eargs ...) (map (lambda (k a) (%expand-by-kind L k a)) kinds args)))
                 #'(.call LL m eargs ...)))
             (with-syntax (((elems ...) (map (lambda (x) (%expand-tile-expr L x))
                                             (syntax->list #'(head arg ...)))))
               #'(list elems ...)))))
        (id (identifier? #'id) (begin (%check-portable-id! #'id) #'(quote id)))
        (lit #'(quote lit)))))

  (def (%expand-tile-stmt L stx)
    (syntax-case stx (splice unquote-splicing when-compile if-compile for-unroll block scope when if for)
      ((splice expr)           #'expr)
      ((unquote-splicing expr) #'expr)
      ((when-compile test stmt ...)
       (with-syntax ((b (%expand-tile-stmts L (syntax->list #'(stmt ...)))))
         #'(if test b '())))
      ((if-compile test (t ...) (e ...))
       (with-syntax ((tb (%expand-tile-stmts L (syntax->list #'(t ...))))
                     (eb (%expand-tile-stmts L (syntax->list #'(e ...)))))
         #'(if test tb eb)))
      ((for-unroll (var xs) stmt ...)
       (with-syntax ((b (%expand-tile-stmts L (syntax->list #'(stmt ...)))))
         #'(apply append (map (lambda (var) b) xs))))
      ((block stmt ...) (%expand-tile-stmts L (syntax->list #'(stmt ...))))
      ((scope stmt ...)
       (with-syntax ((bs (%expand-tile-stmts L (syntax->list #'(stmt ...)))))
         #'(list (cons 'scope bs))))
      ((when cond body ...)
       (with-syntax ((c (%expand-tile-expr L #'cond))
                     (bs (%expand-tile-stmts L (syntax->list #'(body ...)))))
         #'(list (list 'if c bs))))
      ((if cond (t ...))
       (with-syntax ((c (%expand-tile-expr L #'cond))
                     (tb (%expand-tile-stmts L (syntax->list #'(t ...)))))
         #'(list (list 'if c tb))))
      ((if cond (t ...) (e ...))
       (with-syntax ((c (%expand-tile-expr L #'cond))
                     (tb (%expand-tile-stmts L (syntax->list #'(t ...))))
                     (eb (%expand-tile-stmts L (syntax->list #'(e ...)))))
         #'(list (list 'if c tb eb))))
      ((for init cond step body ...)
       (with-syntax ((i (%expand-tile-expr L #'init))
                     (c (%expand-tile-expr L #'cond))
                     (s (%expand-tile-expr L #'step))
                     (bs (%expand-tile-stmts L (syntax->list #'(body ...)))))
         #'(list (cons 'for (cons i (cons c (cons s bs)))))))
      (other (with-syntax ((e (%expand-tile-expr L #'other))) #'(list e)))))

  (def (%expand-tile-stmts L stxs)
    (if (null? stxs)
      #'(quote ())
      (let ((ps (map (lambda (s) (%expand-tile-stmt L s)) stxs)))
        (if (null? (cdr ps)) (car ps) (with-syntax (((p ...) ps)) #'(append p ...))))))

  (def (%expand-tile-arg L stx)
    (with-syntax ((LL L))
      (syntax-case stx (ro rw atomic-u32 const splice-args)
        ((ro ty name slot)
         (with-syntax ((t (%expand-sym #'ty)) (n (%expand-sym #'name)))
           #'(list (.call LL .buf-arg (.call LL .gptr-ro t) n slot))))
        ((rw ty name slot)
         (with-syntax ((t (%expand-sym #'ty)) (n (%expand-sym #'name)))
           #'(list (.call LL .buf-arg (.call LL .gptr-rw t) n slot))))
        ((atomic-u32 name slot)
         (with-syntax ((n (%expand-sym #'name)))
           #'(list (.call LL .buf-arg (.call LL .atomic-u32-ptr) n slot))))
        ((const ty name slot)
         (with-syntax ((t (%expand-sym #'ty)) (n (%expand-sym #'name)))
           #'(list (.call LL .const-arg t n slot))))
        ((splice-args expr) #'expr)
        (_ (raise-syntax-error 'tile-args "Expected (ro|rw|const ty name slot), (atomic-u32 name slot), or (splice-args expr)" stx))))))

(defsyntax (tile-args stx)
  (syntax-case stx ()
    ((_ L (arg ...))
     (let ((ps (map (lambda (a) (%expand-tile-arg #'__L a)) (syntax->list #'(arg ...)))))
       (with-syntax ((body (cond ((null? ps) #'(quote ()))
                                 ((null? (cdr ps)) (car ps))
                                 (else (with-syntax (((p ...) ps)) #'(append p ...))))))
         #'(let ((__L L)) body))))))

(defsyntax (tile-ir stx)
  (syntax-case stx ()
    ((_ L expr)
     (with-syntax ((body (%expand-tile-expr #'__L #'expr)))
       #'(let ((__L L)) body)))))

(defsyntax (tile-ir-stmts stx)
  (syntax-case stx ()
    ((_ L stmt ...)
     (with-syntax ((body (%expand-tile-stmts #'__L (syntax->list #'(stmt ...)))))
       #'(let ((__L L)) body)))))

;; ---------------------------------------------------------------------------
;; 3. Runtime O(1) Portable IR Contract Introspection (Single-Source Expanded)
;; ---------------------------------------------------------------------------

(defsyntax (%define-tile-lang-runtime-tables stx)
  (syntax-case stx ()
    ((ctx)
     (let ((op-entries
            (map (lambda (sp)
                   (list (car sp) (cadr sp) (length (cddr sp))))
                 %lowering-op-specs)))
       (datum->syntax
        #'ctx
        `(begin
           (def +tile-lang-forbidden-vendor-count+ ,(length %forbidden-vendor-syms))
           (def +tile-lang-op-count+ ,(length %lowering-op-specs))
           (def +tile-lang-forbidden-vendor-set+
             (let ((ht (make-hash-table-eq size: 32)))
               (for-each (lambda (s) (hash-put! ht s #t)) ',%forbidden-vendor-syms)
               ht))
           (def +tile-lang-op-spec-lut+
             (let ((ht (make-hash-table-eq size: 128)))
               (for-each (lambda (e) (hash-put! ht (car e) (vector (cadr e) (caddr e))))
                         ',op-entries)
               ht))
           (def +tile-lang-arg-kind-set+
             (let ((ht (make-hash-table-eq size: 16)))
               (for-each (lambda (k) (hash-put! ht k #t))
                         '(ro rw atomic-u32 const splice-args))
               ht))))))))

(%define-tile-lang-runtime-tables)

(def (tile-lang-forbidden-vendor-sym? sym) => :boolean
  (and (symbol? sym) (hash-key? +tile-lang-forbidden-vendor-set+ sym)))

(def (tile-lang-op-known? op) => :boolean
  (and (symbol? op) (hash-key? +tile-lang-op-spec-lut+ op)))

(def (tile-lang-op-arity op)
  (let ((e (and (symbol? op) (hash-get +tile-lang-op-spec-lut+ op))))
    (and e (vector-ref e 1))))

(def (tile-lang-op-lowering-method op)
  (let ((e (and (symbol? op) (hash-get +tile-lang-op-spec-lut+ op))))
    (and e (vector-ref e 0))))

(def (tile-lang-arg-kind-valid? kind) => :boolean
  (and (symbol? kind) (hash-key? +tile-lang-arg-kind-set+ kind)))

(def (%tile-lang-list-portable? xs) => :boolean
  (if (let lp ((cur xs))
        (cond
         ((null? cur) #t)
         ((pair? cur) (and (tile-lang-expr-portable? (car cur)) (lp (cdr cur))))
         (else #f)))
    #t #f))

(def (tile-lang-expr-portable? expr) => :boolean
  (cond
   ((symbol? expr) (not (hash-key? +tile-lang-forbidden-vendor-set+ expr)))
   ((pair? expr)
    (let ((head (car expr))
          (args (cdr expr)))
      (and (not (and (symbol? head) (hash-key? +tile-lang-forbidden-vendor-set+ head)))
           (let ((spec (and (symbol? head) (hash-get +tile-lang-op-spec-lut+ head))))
             (if spec
               (and (list? args)
                    (fx= (length args) (vector-ref spec 1))
                    (%tile-lang-list-portable? args))
               (and (tile-lang-expr-portable? head)
                    (%tile-lang-list-portable? args)))))))
   ((or (number? expr) (boolean? expr) (string? expr) (null? expr)) #t)
   (else #f)))

(def (tile-lang-syntax-sealed?) => :boolean
  (and (fx= (hash-length +tile-lang-forbidden-vendor-set+) +tile-lang-forbidden-vendor-count+)
       (fx= (hash-length +tile-lang-op-spec-lut+) +tile-lang-op-count+)
       (fx= (hash-length +tile-lang-arg-kind-set+) 5)))
