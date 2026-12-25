;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Closed-Alphabet Algebraic Transform Algebra, FP64 Reference
;;; Oracle & Native POO `TransformChainMixin.` (`std/ops/transform-algebra.ss`).
;;;
;;; Architectural Properties:
;;;   - Layer-1 Single Source of Truth shared directly by BOTH:
;;;       1. CPU zero-alloc unboxed FP32/FP64 operators (`std/ops/tensor-ops.ss`)
;;;       2. 5-backend portable GPU Tile Operators (`kernel/tile-pipeline/features/tile-op-lattice/tile-op-mixins.ss`
;;;          & `kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend.ss`)
;;;   - ZERO C/FFI imports, ZERO upward imports, ZERO `Any`, ZERO `eval`.
;;;   - Every GPU epilogue or LLM-synthesized fused operator automatically
;;;     inherits a 0-ULP FP64 CPU reference evaluator via `TransformChainMixin.`.

(import (only-in :clan/poo/object .def .@ .call)
        "fusion-syntax.ss")

(export
  +algebraic-transform-ops+
  algebraic-transform-step?
  algebraic-transform-chain?
  parse-algebraic-transform
  parse-algebraic-transform-chain
  algebraic-transform-step-flops
  algebraic-transform-flops-per-elem
  eval-algebraic-transform-f64
  eval-algebraic-transform-chain-f64
  apply-algebraic-transform-chain-f32!
  TransformChainMixin.)

;; Closed vocabulary of pure algebraic elementwise transforms.
(def +algebraic-transform-ops+
  '(relu relu2 silu tanh scale bias softcap clamp))

(def (%finite-in-range? v (lo : :flonum) (hi : :flonum)) => :boolean
  (and (real? v)
       (let ((f (exact->inexact v)))
         (and (finite? f) (fl>= f lo) (fl<= f hi)))))

(def (%as-sym v)
  (cond
    ((symbol? v) v)
    ((and (string? v) (fx> (string-length v) 0)) (string->symbol v))
    (else #f)))

(def (%kv-get obj (k-str : :string) (k-sym : :symbol) (default #f))
  (cond
    ((hash-table? obj)
     (let ((v1 (hash-ref obj k-str #f)))
       (if (not (eq? v1 #f)) v1 (hash-ref obj k-sym default))))
    ((and (list? obj) (or (null? obj) (pair? (car obj))))
     (let ((p1 (assoc k-str obj)))
       (if p1 (cdr p1) (let ((p2 (assq k-sym obj))) (if p2 (cdr p2) default)))))
    (else default)))

;; Validate a canonical parsed step: `(relu)`, `(scale 0.5)`, `(clamp lo hi)`, ...
(def (algebraic-transform-step? step) => :boolean
  (and (pair? step)
       (symbol? (car step))
       (case (car step)
         ((relu relu2 silu tanh) (null? (cdr step)))
         ((scale bias)
          (and (pair? (cdr step)) (null? (cddr step))
               (%finite-in-range? (cadr step) -10000.0 10000.0)))
         ((softcap)
          (and (pair? (cdr step)) (null? (cddr step))
               (%finite-in-range? (cadr step) 0.001 10000.0)))
         ((clamp)
          (and (pair? (cdr step)) (pair? (cddr step)) (null? (cdddr step))
               (%finite-in-range? (cadr step) -10000.0 10000.0)
               (%finite-in-range? (caddr step) -10000.0 10000.0)
               (fl< (exact->inexact (cadr step)) (exact->inexact (caddr step)))))
         (else #f))))

(def (algebraic-transform-chain? xs) => :boolean
  (and (list? xs)
       (let lp ((cur xs)) => :boolean
         (cond
           ((null? cur) #t)
           ((algebraic-transform-step? (car cur)) (lp (cdr cur)))
           (else #f)))))

;; Parse untrusted symbol, S-expr list, alist, or hash-table transform step into
;; canonical normalized form `(op arg ...)` or `(values #f reason-sym)`.
(def (parse-algebraic-transform item)
  (let* ((sexpr-form? (and (pair? item)
                           (or (symbol? (car item)) (string? (car item)))))
         (op (cond
               ((or (symbol? item) (string? item)) (%as-sym item))
               (sexpr-form? (%as-sym (car item)))
               (else (%as-sym (%kv-get item "op" 'op #f))))))
    (case op
      ((relu relu2 silu tanh)
       (if (and sexpr-form? (not (null? (cdr item))))
         (values #f 'invalid-unary-transform-arity)
         (values #t (list op))))
      ((scale)
       (let ((a (if sexpr-form?
                  (and (pair? (cdr item)) (null? (cddr item)) (cadr item))
                  (%kv-get item "alpha" 'alpha #f))))
         (if (%finite-in-range? a -10000.0 10000.0)
           (values #t (list 'scale (exact->inexact a)))
           (values #f 'invalid-transform-scale-alpha))))
      ((bias)
       (let ((b (if sexpr-form?
                  (and (pair? (cdr item)) (null? (cddr item)) (cadr item))
                  (%kv-get item "value" 'value #f))))
         (if (%finite-in-range? b -10000.0 10000.0)
           (values #t (list 'bias (exact->inexact b)))
           (values #f 'invalid-transform-bias-value))))
      ((softcap)
       (let ((c (if sexpr-form?
                  (and (pair? (cdr item)) (null? (cddr item)) (cadr item))
                  (%kv-get item "cap" 'cap #f))))
         (if (%finite-in-range? c 0.001 10000.0)
           (values #t (list 'softcap (exact->inexact c)))
           (values #f 'invalid-transform-softcap))))
      ((clamp)
       (let ((lo (if sexpr-form?
                   (and (pair? (cdr item)) (pair? (cddr item)) (null? (cdddr item)) (cadr item))
                   (%kv-get item "lo" 'lo #f)))
             (hi (if sexpr-form?
                   (and (pair? (cdr item)) (pair? (cddr item)) (null? (cdddr item)) (caddr item))
                   (%kv-get item "hi" 'hi #f))))
         (if (and (%finite-in-range? lo -10000.0 10000.0)
                  (%finite-in-range? hi -10000.0 10000.0)
                  (fl< (exact->inexact lo) (exact->inexact hi)))
           (values #t (list 'clamp (exact->inexact lo) (exact->inexact hi)))
           (values #f 'invalid-transform-clamp))))
      (else (values #f 'unknown-epilogue-transform)))))

(def (parse-algebraic-transform-chain raw (max-len : :fixnum := 8))
  (cond
    ((or (not raw) (null? raw)) (values #t '()))
    ((not (list? raw)) (values #f 'transforms-must-be-list))
    ((fx> (length raw) max-len) (values #f 'too-many-fused-transforms))
    (else
     (let lp ((xs raw) (acc '()))
       (if (null? xs)
         (values #t (reverse acc))
         (let-values (((ok? step) (parse-algebraic-transform (car xs))))
           (if ok? (lp (cdr xs) (cons step acc)) (values #f step))))))))

;; Exact algebraic FLOP accounting per element (shared by CPU & GPU schedulers).
(def (algebraic-transform-step-flops step) => :fixnum
  (case (if (pair? step) (car step) step)
    ((relu scale bias) 1)
    ((relu2 clamp)     2)
    ((tanh)            3)
    ((silu)            4)
    ((softcap)         6)
    (else              0)))

(def (algebraic-transform-flops-per-elem (transforms : :list)) => :fixnum
  (let lp ((xs transforms) (acc 0))
    (if (null? xs)
      (:- acc :fixnum)
      (lp (cdr xs) (fx+ acc (algebraic-transform-step-flops (car xs)))))))

;; ============================================================================
;; 0-ULP FP64 Reference Oracle (Generated via Hygienic `f64-transform-step`)
;; ============================================================================

(def (eval-algebraic-transform-f64 (v : :flonum) step) => :flonum
  (case (if (pair? step) (car step) step)
    ((relu)    (f64-transform-step v (relu)))
    ((relu2)   (f64-transform-step v (relu2)))
    ((silu)    (f64-transform-step v (silu)))
    ((tanh)    (f64-transform-step v (tanh)))
    ((scale)   (f64-transform-step v (scale (exact->inexact (cadr step)))))
    ((bias)    (f64-transform-step v (bias (exact->inexact (cadr step)))))
    ((softcap) (f64-transform-step v (softcap (exact->inexact (cadr step)))))
    ((clamp)   (f64-transform-step v (clamp (exact->inexact (cadr step))
                                            (exact->inexact (caddr step)))))
    (else v)))

(def (eval-algebraic-transform-chain-f64 (v : :flonum) (transforms : :list)) => :flonum
  (let lp ((xs transforms) (cur v))
    (if (null? xs)
      (:- cur :flonum)
      (lp (cdr xs) (eval-algebraic-transform-f64 cur (car xs))))))

(define-f32-map-kernel!
  (apply-algebraic-transform-chain-f32! (x x-off) (out out-off) n (transforms : :list))
  (vx)
  (eval-algebraic-transform-chain-f64 vx transforms))

;; ============================================================================
;; Native POO `TransformChainMixin.` (Inherited by CPU & 5-Backend GPU Ops)
;; ============================================================================

(.def (TransformChainMixin. self)
  transforms: '()
  transform-flops-per-elem:
    (algebraic-transform-flops-per-elem (.@ self transforms))
  .eval-transform-f64:
    (lambda (v)
      (eval-algebraic-transform-chain-f64 (exact->inexact v) (.@ self transforms)))
  .apply-transforms-f32!:
    (lambda (x x-off out out-off n)
      (apply-algebraic-transform-chain-f32! x x-off out out-off n (.@ self transforms))))
