;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Ops` Compile-Time Unboxed Tensor Kernel Fusion Macros,
;;; `:std/iter` Numeric Fold Operators & SRFI-226 Delimited Escape Combinators
;;; (`std/ops/fusion-syntax.ss`).
;;;
;;; Formal Feature Name:        'zero-alloc-tensor-fusion-and-control-ops
;;; Formal Implementation Name: 'hygienic-unboxed-f32-loop-fusion-iter-folds-and-srfi226-escape
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO upward imports.
;;;   - Compile-time `defsyntax`/`syntax-case` macros eliminate higher-order
;;;     closure allocation and intermediate vector copies by expanding directly
;;;     into unboxed `##f32vector-ref`/`##f32vector-set!`/`##fl+`/`##fl*` loops.
;;;   - Zero-capture SRFI-226 delimited prompt escape (`with-epistemic-escape`)
;;;     and capability-passing tail effects (`with-control-capability`).

(import :std/iter
        :std/control)

(export
  ;; Hygienic unboxed `:std/iter` numeric fold operators
  for/fxsum
  for/flsum
  for/fxmax

  ;; Hygienic compile-time unboxed `f32vector` kernel fusion macros
  define-f32-fold-kernel
  define-f32-map-kernel!
  define-f32-zip-map-kernel!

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
;; 2. Compile-Time Unboxed `f32vector` Kernel Fusion Macros
;; ============================================================================

;; 2-slice FP64-accumulated reduction over `a[a-off ..)` and `b[b-off ..)`.
(defsyntax (define-f32-fold-kernel stx)
  (syntax-case stx ()
    ((_ (fn-name (a a-off) (b b-off) n extra ...) init-expr (acc va vb) step-expr)
     (and (identifier? #'fn-name)
          (identifier? #'a) (identifier? #'a-off)
          (identifier? #'b) (identifier? #'b-off)
          (identifier? #'n)
          (identifier? #'acc) (identifier? #'va) (identifier? #'vb))
     #'(def (fn-name (a : :f32vector) (a-off : :fixnum)
                     (b : :f32vector) (b-off : :fixnum)
                     (n : :fixnum) extra ...) => :flonum
         (let lp ((i 0) (acc init-expr))
           (if (##fx>= i n)
             acc
             (let ((va (##f32vector-ref a (##fx+ a-off i)))
                   (vb (##f32vector-ref b (##fx+ b-off i))))
               (lp (##fx+ i 1) step-expr))))))))

;; 1-slice in-place/out-of-place map over `x[x-off ..)` -> `out[out-off ..)`.
(defsyntax (define-f32-map-kernel! stx)
  (syntax-case stx ()
    ((_ (fn-name (x x-off) (out out-off) n extra ...) (vx) expr)
     (and (identifier? #'fn-name)
          (identifier? #'x) (identifier? #'x-off)
          (identifier? #'out) (identifier? #'out-off)
          (identifier? #'n) (identifier? #'vx))
     #'(def (fn-name (x : :f32vector) (x-off : :fixnum)
                     (out : :f32vector) (out-off : :fixnum)
                     (n : :fixnum) extra ...) => :void
         (let lp ((i 0))
           (when (##fx< i n)
             (let ((vx (##f32vector-ref x (##fx+ x-off i))))
               (##f32vector-set! out (##fx+ out-off i) expr))
             (lp (##fx+ i 1))))
         (void)))))

;; 2-slice fused map over `a[a-off ..)` & `b[b-off ..)` -> `out[out-off ..)`.
(defsyntax (define-f32-zip-map-kernel! stx)
  (syntax-case stx ()
    ((_ (fn-name (a a-off) (b b-off) (out out-off) n extra ...) (va vb) expr)
     (and (identifier? #'fn-name)
          (identifier? #'a) (identifier? #'a-off)
          (identifier? #'b) (identifier? #'b-off)
          (identifier? #'out) (identifier? #'out-off)
          (identifier? #'n) (identifier? #'va) (identifier? #'vb))
     #'(def (fn-name (a : :f32vector) (a-off : :fixnum)
                     (b : :f32vector) (b-off : :fixnum)
                     (out : :f32vector) (out-off : :fixnum)
                     (n : :fixnum) extra ...) => :void
         (let lp ((i 0))
           (when (##fx< i n)
             (let ((va (##f32vector-ref a (##fx+ a-off i)))
                   (vb (##f32vector-ref b (##fx+ b-off i))))
               (##f32vector-set! out (##fx+ out-off i) expr))
             (lp (##fx+ i 1))))
         (void)))))

;; ============================================================================
;; 3. SRFI-226 Zero-Capture Delimited Escape & Capability-Passing Tail Effects
;; ============================================================================

(defsyntax (with-epistemic-escape stx)
  (syntax-case stx ()
    ((_ (escape-id) body ...)
     (identifier? #'escape-id)
     #'(let ((%tag (make-continuation-prompt-tag 'epistemic-escape)))
         (call-with-continuation-prompt
           (lambda ()
             (let ((escape-id (lambda (val)
                                (abort-current-continuation %tag (lambda () val)))))
               body ...))
           %tag
           (lambda (th) (th)))))))

(defsyntax (with-control-capability stx)
  (syntax-case stx ()
    ((_ (cap-id handler-expr) body ...)
     (identifier? #'cap-id)
     #'(call-with-tail-capability
         handler-expr
         (lambda (cap-id) body ...)))))

(defrules emit-control-capability ()
  ((_ cap arg ...)
   (perform-cap cap arg ...)))
