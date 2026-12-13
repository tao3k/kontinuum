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

(import :std/iter
        :std/control)

(export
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

;; 2-slice FP64-accumulated reduction over `a[a-off ..)` and `b[b-off ..)`.
(defrules define-f32-fold-kernel ()
  ((_ (fn-name (a a-off) (b b-off) n extra ...) init-expr (acc va vb) step-expr)
   (def (fn-name (a : :f32vector) (a-off : :fixnum)
                 (b : :f32vector) (b-off : :fixnum)
                 (n : :fixnum) extra ...) => :flonum
     (let lp ((i 0) (acc init-expr))
       (if (##fx>= i n)
         acc
         (let ((va (##f32vector-ref a (##fx+ a-off i)))
               (vb (##f32vector-ref b (##fx+ b-off i))))
           (lp (##fx+ i 1) step-expr)))))))

;; 1-slice FP64-accumulated reduction over `x[x-off ..)`.
(defrules define-f32-unary-fold-kernel ()
  ((_ (fn-name (x x-off) n extra ...) init-expr (acc vx) step-expr)
   (def (fn-name (x : :f32vector) (x-off : :fixnum) (n : :fixnum) extra ...) => :flonum
     (let lp ((i 0) (acc init-expr))
       (if (##fx>= i n)
         acc
         (let ((vx (##f32vector-ref x (##fx+ x-off i))))
           (lp (##fx+ i 1) step-expr)))))))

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
     (let lp ((i 0))
       (when (##fx< i n)
         (let ((vx (##f32vector-ref x (##fx+ x-off i))))
           (##f32vector-set! out (##fx+ out-off i) expr))
         (lp (##fx+ i 1))))
     (void))))

;; 1-slice fused map+reduce over `x[x-off ..)` -> `out[out-off ..)` + FP64 fold.
(defrules define-f32-map-fold-kernel! ()
  ((_ (fn-name (x x-off) (out out-off) n extra ...) init-expr (acc vx mv) val-expr acc-expr)
   (def (fn-name (x : :f32vector) (x-off : :fixnum)
                 (out : :f32vector) (out-off : :fixnum)
                 (n : :fixnum) extra ...) => :flonum
     (let lp ((i 0) (acc init-expr))
       (if (##fx>= i n)
         acc
         (let* ((vx (##f32vector-ref x (##fx+ x-off i)))
                (mv val-expr))
           (##f32vector-set! out (##fx+ out-off i) mv)
           (lp (##fx+ i 1) acc-expr)))))))

;; 2-slice fused map over `a[a-off ..)` & `b[b-off ..)` -> `out[out-off ..)`.
(defrules define-f32-zip-map-kernel! ()
  ((_ (fn-name (a a-off) (b b-off) (out out-off) n extra ...) (va vb) expr)
   (def (fn-name (a : :f32vector) (a-off : :fixnum)
                 (b : :f32vector) (b-off : :fixnum)
                 (out : :f32vector) (out-off : :fixnum)
                 (n : :fixnum) extra ...) => :void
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
   (let ((%x v)) (fl/ %x (fl+ 1.0 (flexp (fl- 0.0 %x))))))
  ((_ v (tanh))
   (fltanh v))
  ((_ v (scale a))
   (##fl* v a))
  ((_ v (bias b))
   (##fl+ v b))
  ((_ v (softcap c))
   (let* ((%cap c)
          (%s   (fl/ v %cap))
          (%cl  (if (##fl< %s -20.0) -20.0 (if (##fl> %s 20.0) 20.0 %s))))
     (##fl* %cap (fltanh %cl))))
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
