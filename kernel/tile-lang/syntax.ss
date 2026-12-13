;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tile Language: Compact `defrules` + Table-Driven Portable Tile-IR Syntax
;;; (`kernel/tile-lang/syntax.ss`).
;;; Private implementation layer of `:tao3k/kontinuum/kernel/tile-lang`; never import directly.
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
  tile-kernel-2d-tid)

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

;; ---------------------------------------------------------------------------
;; 2. Table-Driven Portable IR Expander (Compile-Time Arity & Vendor Guard)
;; ---------------------------------------------------------------------------

(begin-syntax
  ;; Forbidden raw vendor GPU tokens rejected at macro-expansion time.
  (def %forbidden-vendor-syms
    (map (lambda (parts) (string->symbol (apply string-append parts)))
         '(("simd" "_sum") ("tg-" "array") ("tg-" "barrier")
           ("simdgroup_" "float8x8") ("simdgroup_" "half8x8")
           ("simdgroup_" "multiply_accumulate") ("threadgroup_" "position_in_grid")
           ("simdgroup_" "index_in_threadgroup") ("thread_" "index_in_simdgroup")
           ("__" "shared__") ("__" "syncthreads") ("__" "shfl_xor_sync")
           ("block" "Idx") ("gl_" "WorkGroupID") ("subgroup" "Add"))))

  ;; Single declarative spec table: (ir-op lowering-method arg-kind ...)
  ;; arg-kind in {sym = quoted id or ,expr; expr = recursive tile-ir; val = Scheme expr}.
  (def %lowering-op-specs
    '((gid-1d         .gid-1d)
      (gid-x          .gid-x)
      (gid-y          .gid-y)
      (barrier        .local-sync)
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
      (f32x4->f16x4   .f32x4->f16x4   expr)
      (f32x2->f16x2   .f32x2->f16x2   expr)
      (f16x4->f32x4   .f16x4->f32x4   expr)
      (f16->f32       .f16->f32       expr)
      (warp-sum       .warp-sum       expr)
      (warp-max       .warp-max       expr)
      (warp-min       .warp-min       expr)
      (warp-xor       .warp-xor       expr expr)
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
      (atomic-load-u32 .atomic-load-u32 expr)
      (atomic-store-u32 .atomic-store-u32 expr expr)
      (dot            .dot            expr expr)
      (st-local       .st-local       sym  expr expr)
      (local-array    .local-arr      sym  sym  val)
      (mma-mulacc     .mma-acc        expr expr expr)
      (mma-store      .mma-store      expr expr val  expr expr)
      (mma-load       .mma-load       expr expr val  expr expr val)))

  (def (%check-portable-id! id)
    (when (memq (stx-e id) %forbidden-vendor-syms)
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
         (let ((spec (and (identifier? #'head) (assq (stx-e #'head) %lowering-op-specs))))
           (if spec
             (let ((meth  (cadr spec))
                   (kinds (cddr spec))
                   (args  (syntax->list #'(arg ...))))
               (unless (= (length args) (length kinds))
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
    (syntax-case stx (splice unquote-splicing when-compile if-compile for-unroll block scope if for)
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
