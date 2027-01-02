;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Ops` Hygienic `defrules` Unboxed Tensor Kernel Fusion
;;; Combinators, Algebraic Transform Pipe, `:std/iter` Numeric Fold Operators &
;;; SRFI-226 Delimited Escape Combinators (`std/ops/fusion-syntax.ss`).
;;;
;;; Formal Feature Name:        'zero-alloc-tensor-fusion-and-control-ops
;;; Formal Implementation Name: 'hygienic-defrules-unboxed-f32-fusion-and-srfi226-escape
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO upward imports.
;;;   - 100% pure hygienic `defrules` combinators (ZERO CLOS-MOP, ZERO wrapper
;;;     macros for POO prototypes): expand directly into unboxed
;;;     `##f32vector-ref`/`##f32vector-set!`/`##fl+`/`##fl*` loops with zero
;;;     closure allocation and zero intermediate buffers.
;;;   - Shared closed-alphabet FP64 algebraic transform combinator
;;;     (`f64-transform-step` / `f64-transform-pipe`) bit-aligned with the
;;;     5-backend portable GPU epilogue chain in `kernel/tile-pipeline/`.
;;;   - Zero-capture SRFI-226 delimited prompt escape (`with-epistemic-escape`)
;;;     and capability-passing tail effects (`with-control-capability`).
;;;   Synchronized with `docs/20-29-contributing/22.01-poo-composite-operators-and-strata.org`
;;;   and `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/iter
        :std/control
        (only-in :clan/poo/object .o force-object))

(export
  ;; Sealed POO contract & closed-alphabet runtime validators (zero ASCII digits)
  FusionSyntaxContract.
  fusion-syntax-sealed?
  +transform-alphabet-size+
  transform-op-admitted?
  transform-pipe-admitted?
  slice-bounds-valid?
  eval-transform-pipe

  ;; Hygienic unboxed `:std/iter` numeric fold operators
  for/fxsum
  for/flsum
  for/fxmax

  ;; Hygienic `defrules` compile-time unboxed `f32vector` kernel fusion combinators
  define-f32-fold-kernel
  define-f32-unary-fold-kernel
  define-f32-indexed-fold-kernel
  define-f32-map-kernel!
  define-f32-map-fold-kernel!
  define-f32-zip-map-kernel!
  define-f32-pair-kernel!
  define-f32-row-batch-kernel!

  ;; Hygienic `defrules` compile-time FP64 algebraic transform pipe
  f64-transform-step
  f64-transform-pipe

  ;; SRFI-226 zero-capture delimited escape & capability-passing tail effects
  with-epistemic-escape
  with-control-capability
  emit-control-capability)

;; ============================================================================
;; 1. Hygienic Unboxed `:std/iter` Numeric Fold Operators
;; ============================================================================

(defrules for/fxsum ()
  ((_ (bind ...) body ...)
   (for/fold (acc 0) (bind ...)
     (##fx+ acc (let () body ...)))))

(defrules for/flsum ()
  ((_ (bind ...) body ...)
   (for/fold (acc 0.0) (bind ...)
     (##fl+ acc (let () body ...)))))

(defrules for/fxmax ()
  ((_ init (bind ...) body ...)
   (for/fold (best init) (bind ...)
     (let ((v (let () body ...)))
       (if (##fx> v best) v best)))))

;; ============================================================================
;; 2. Hygienic `defrules` Unboxed `f32vector` Kernel Fusion Combinators
;; ============================================================================

;; 2-slice FP64-accumulated reduction over `a[a-off ..)` and `b[b-off ..)`
;; using a thread-local 1-slot `f64vector` cell to eliminate Gambit loop-edge flonum boxing.
(defrules define-f32-fold-kernel ()
  ((_ (fn-name (a a-off) (b b-off) n extra ...) init-expr (acc va vb) step-expr)
   (def (fn-name (a : :f32vector) (a-off : :fixnum)
                 (b : :f32vector) (b-off : :fixnum)
                 (n : :fixnum) extra ...) => :flonum
     (declare (not safe))
     (let ((%cell (make-f64vector 1 init-expr)))
       (let lp ((i 0))
         (if (##fx>= i n)
           (##f64vector-ref %cell 0)
           (let ((acc (##f64vector-ref %cell 0))
                 (va  (##f32vector-ref a (##fx+ a-off i)))
                 (vb  (##f32vector-ref b (##fx+ b-off i))))
             (##f64vector-set! %cell 0 step-expr)
             (lp (##fx+ i 1)))))))))

;; 1-slice FP64-accumulated reduction over `x[x-off ..)` via unboxed 1-slot cell.
(defrules define-f32-unary-fold-kernel ()
  ((_ (fn-name (x x-off) n extra ...) init-expr (acc vx) step-expr)
   (def (fn-name (x : :f32vector) (x-off : :fixnum) (n : :fixnum) extra ...) => :flonum
     (declare (not safe))
     (let ((%cell (make-f64vector 1 init-expr)))
       (let lp ((i 0))
         (if (##fx>= i n)
           (##f64vector-ref %cell 0)
           (let ((acc (##f64vector-ref %cell 0))
                 (vx  (##f32vector-ref x (##fx+ x-off i))))
             (##f64vector-set! %cell 0 step-expr)
             (lp (##fx+ i 1)))))))))

;; 1-slice multi-accumulator indexed reduction with zero-alloc tail `next` macro.
(defrules define-f32-indexed-fold-kernel (=>)
  ((_ (fn-name (x x-off) n extra ...) => ret-type
      ((s0 init0) ...) (i vx next) step-body result-expr)
   (def (fn-name (x : :f32vector) (x-off : :fixnum) (n : :fixnum) extra ...) => ret-type
     (let lp ((i 0) (s0 init0) ...)
       (if (##fx>= i n)
         result-expr
         (let ((vx (##f32vector-ref x (##fx+ x-off i))))
           (defrules next ()
             ((_ nv (... ...)) (lp (##fx+ i 1) nv (... ...))))
           step-body))))))

;; 1-slice in-place/out-of-place map over `x[x-off ..)` -> `out[out-off ..)`.
(defrules define-f32-map-kernel! ()
  ((_ (fn-name (x x-off) (out out-off) n extra ...) (vx) expr)
   (def (fn-name (x : :f32vector) (x-off : :fixnum)
                 (out : :f32vector) (out-off : :fixnum)
                 (n : :fixnum) extra ...) => :void
     (declare (not safe))
     (let lp ((i 0))
       (when (##fx< i n)
         (let ((vx (##f32vector-ref x (##fx+ x-off i))))
           (##f32vector-set! out (##fx+ out-off i) expr))
         (lp (##fx+ i 1))))
     (void))))

;; 1-slice fused map+reduce over `x[x-off ..)` -> `out[out-off ..)` + FP64 fold via unboxed cell.
(defrules define-f32-map-fold-kernel! ()
  ((_ (fn-name (x x-off) (out out-off) n extra ...) init-expr (acc vx mv) val-expr acc-expr)
   (def (fn-name (x : :f32vector) (x-off : :fixnum)
                 (out : :f32vector) (out-off : :fixnum)
                 (n : :fixnum) extra ...) => :flonum
     (declare (not safe))
     (let ((%cell (make-f64vector 1 init-expr)))
       (let lp ((i 0))
         (if (##fx>= i n)
           (##f64vector-ref %cell 0)
           (let* ((acc (##f64vector-ref %cell 0))
                  (vx  (##f32vector-ref x (##fx+ x-off i)))
                  (mv  val-expr))
             (##f32vector-set! out (##fx+ out-off i) mv)
             (##f64vector-set! %cell 0 acc-expr)
             (lp (##fx+ i 1)))))))))

;; 2-slice fused map over `a[a-off ..)` & `b[b-off ..)` -> `out[out-off ..)`.
(defrules define-f32-zip-map-kernel! ()
  ((_ (fn-name (a a-off) (b b-off) (out out-off) n extra ...) (va vb) expr)
   (def (fn-name (a : :f32vector) (a-off : :fixnum)
                 (b : :f32vector) (b-off : :fixnum)
                 (out : :f32vector) (out-off : :fixnum)
                 (n : :fixnum) extra ...) => :void
     (declare (not safe))
     (let lp ((i 0))
       (when (##fx< i n)
         (let ((va (##f32vector-ref a (##fx+ a-off i)))
               (vb (##f32vector-ref b (##fx+ b-off i))))
           (##f32vector-set! out (##fx+ out-off i) expr))
         (lp (##fx+ i 1))))
     (void))))

;; Half-split paired index kernel over `0 .. (dim >> 1)` (`i` and `i + half`).
(defrules define-f32-pair-kernel! ()
  ((_ (fn-name (x x-off) (out out-off) dim extra ...)
      ((pvar pexpr) ...) (half i x0 x1 store!) body ...)
   (def (fn-name (x : :f32vector) (x-off : :fixnum)
                 (out : :f32vector) (out-off : :fixnum)
                 (dim : :fixnum) extra ...) => :void
     (let ((half (fxarithmetic-shift dim -1))
           (pvar pexpr) ...)
       (let lp ((i 0))
         (when (##fx< i half)
           (let ((x0 (##f32vector-ref x (##fx+ x-off i)))
                 (x1 (##f32vector-ref x (##fx+ x-off (##fx+ i half)))))
             (defrules store! ()
               ((_ v0 v1)
                (begin
                  (##f32vector-set! out (##fx+ out-off i) v0)
                  (##f32vector-set! out (##fx+ out-off (##fx+ i half)) v1))))
             body ...)
           (lp (##fx+ i 1)))))
     (void))))

;; Row-range batch combinator over `r in [lo .. hi)`.
(defrules define-f32-row-batch-kernel! ()
  ((_ (fn-name args ...) (r lo hi) body ...)
   (def (fn-name args ...) => :void
     (let rlp ((r lo))
       (when (##fx< r hi)
         body ...
         (rlp (##fx+ r 1))))
     (void))))

;; ============================================================================
;; 3. Hygienic `defrules` Compile-Time FP64 Algebraic Transform Pipe
;; ============================================================================

;; Closed-alphabet pure algebraic scalar transform steps bit-aligned with
;; `kernel/tile-pipeline/features/tile-op-lattice/tile-op-mixins.ss` 5-backend GPU epilogue lowering.
(defrules f64-transform-step (relu relu2 silu tanh scale bias softcap clamp)
  ((_ v (relu))
   (let ((%x v)) (if (##fl> %x 0.0) %x 0.0)))
  ((_ v (relu2))
   (let* ((%x v) (%r (if (##fl> %x 0.0) %x 0.0))) (##fl* %r %r)))
  ((_ v (silu))
   (let ((%x v)) (##fl/ %x (##fl+ 1.0 (##flexp (##fl- 0.0 %x))))))
  ((_ v (tanh))
   (##fltanh v))
  ((_ v (scale a))
   (##fl* v a))
  ((_ v (bias b))
   (##fl+ v b))
  ((_ v (softcap c))
   (let ((%cap c))
     (if (##fl<= %cap 0.0)
       0.0
       (let* ((%s  (##fl/ v %cap))
              (%cl (if (##fl< %s -20.0) -20.0 (if (##fl> %s 20.0) 20.0 %s))))
         (##fl* %cap (##fltanh %cl))))))
  ((_ v (clamp lo hi))
   (let ((%x v)) (if (##fl< %x lo) lo (if (##fl> %x hi) hi %x)))))

(defrules f64-transform-pipe ()
  ((_ v) v)
  ((_ v step rest ...)
   (f64-transform-pipe (f64-transform-step v step) rest ...)))

;; ============================================================================
;; 4. SRFI-226 Zero-Capture Delimited Escape & Capability-Passing Tail Effects
;; ============================================================================

(defrules with-epistemic-escape ()
  ((_ (escape-id) body ...)
   (let ((%tag (make-continuation-prompt-tag 'epistemic-escape)))
     (call-with-continuation-prompt
       (lambda ()
         (let ((escape-id (lambda (val)
                            (abort-current-continuation %tag (lambda () val)))))
           body ...))
       %tag
       (lambda (th) (th))))))

(defrules with-control-capability ()
  ((_ (cap-id handler-expr) body ...)
   (call-with-tail-capability
     handler-expr
     (lambda (cap-id) body ...))))

(defrules emit-control-capability ()
  ((_ cap arg ...)
   (perform-cap cap arg ...)))

;; ============================================================================
;; 5. Closed-Alphabet Runtime Contract Validators & Sealed POO Facade
;; ============================================================================

(def +transform-alphabet-size+ 8)

(def %transform-alphabet-lut
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (kv) (hash-put! ht (car kv) (cdr kv)))
              '((relu    . 0)
                (relu2   . 0)
                (silu    . 0)
                (tanh    . 0)
                (scale   . 1)
                (bias    . 1)
                (softcap . 1)
                (clamp   . 2)))
    ht))

(def (%finite-real? x) => :boolean
  (and (real? x)
       (let ((fx (exact->inexact x)))
         (and (not (flnan? fx)) (not (flinfinite? fx))))))

(def (transform-op-admitted? spec) => :boolean
  (if (and (pair? spec) (symbol? (car spec)))
    (let ((arity (hash-get %transform-alphabet-lut (car spec))))
      (if (and arity (fx= (length (cdr spec)) (:- arity :fixnum)))
        (let ((op (car spec)) (args (cdr spec)))
          (cond
            ((eq? op 'softcap)
             (and (%finite-real? (car args))
                  (fl> (exact->inexact (car args)) 0.0)))
            ((eq? op 'clamp)
             (and (%finite-real? (car args))
                  (%finite-real? (cadr args))
                  (fl<= (exact->inexact (car args))
                        (exact->inexact (cadr args)))))
            ((fx= (:- arity :fixnum) 1)
             (%finite-real? (car args)))
            (else #t)))
        #f))
    #f))

(def (transform-pipe-admitted? ops) => :boolean
  (if (list? ops)
    (let lp ((xs ops)) => :boolean
      (cond
        ((null? xs) #t)
        ((transform-op-admitted? (car xs)) (lp (cdr xs)))
        (else #f)))
    #f))

(def (slice-bounds-valid? (vec-len : :fixnum) (off : :fixnum) (n : :fixnum)) => :boolean
  (and (fx>= vec-len 0)
       (fx>= off 0)
       (fx>= n 0)
       (fx<= (fx+ off n) vec-len)))

;; Bit-identical runtime evaluator over the closed 8-op FP64 transform alphabet.
(def (eval-transform-pipe (v : :flonum) (ops : :list)) => :flonum
  (unless (and (not (flnan? v)) (not (flinfinite? v)))
    (error "eval-transform-pipe: non-finite input" v))
  (unless (transform-pipe-admitted? ops)
    (error "eval-transform-pipe: unadmitted transform op in pipe" ops))
  (let lp ((cur v) (xs ops))
    (if (null? xs)
      cur
      (let* ((spec (car xs)) (op (car spec)) (args (cdr spec))
             (nxt  (case op
                     ((relu)    (if (fl> cur 0.0) cur 0.0))
                     ((relu2)   (let ((r (if (fl> cur 0.0) cur 0.0))) (fl* r r)))
                     ((silu)    (fl/ cur (fl+ 1.0 (flexp (fl- 0.0 cur)))))
                     ((tanh)    (fltanh cur))
                     ((scale)   (fl* cur (exact->inexact (car args))))
                     ((bias)    (fl+ cur (exact->inexact (car args))))
                     ((softcap) (let* ((cap (exact->inexact (car args)))
                                       (s   (fl/ cur cap))
                                       (cl  (if (fl< s -20.0) -20.0 (if (fl> s 20.0) 20.0 s))))
                                  (fl* cap (fltanh cl))))
                     ((clamp)   (let ((lo (exact->inexact (car args)))
                                      (hi (exact->inexact (cadr args))))
                                  (if (fl< cur lo) lo (if (fl> cur hi) hi cur))))
                     (else      (error "eval-transform-pipe: unknown op" op)))))
        (lp nxt (cdr xs))))))

;; Eagerly sealed POO facade for multicore `p8` zero-race fusion contract queries.
(def FusionSyntaxContract.
  (force-object
    (.o alphabet-size:  +transform-alphabet-size+
        op-admitted?:   transform-op-admitted?
        pipe-admitted?: transform-pipe-admitted?
        slice-valid?:   slice-bounds-valid?
        eval-pipe:      eval-transform-pipe)))

(def (fusion-syntax-sealed?) => :boolean
  (and (fx= (hash-length %transform-alphabet-lut) +transform-alphabet-size+)
       (and FusionSyntaxContract. #t)))
