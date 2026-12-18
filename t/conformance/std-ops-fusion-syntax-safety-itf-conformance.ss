;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/ops/fusion-syntax.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/iter
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/ops/fusion-syntax)

(include "conformance-funflow-runner.ss")

;; Exercise compile-time hygienic `defrules` unboxed `f32vector` kernels
(define-f32-fold-kernel (%dot-f32 (a a-off) (b b-off) n)
  0.0 (acc va vb) (fl+ acc (fl* va vb)))

(define-f32-map-kernel! (%scale-bias-f32! (x x-off) (out out-off) n (s : :flonum) (b : :flonum))
  (vx) (f64-transform-pipe vx (scale s) (bias b) (relu)))

(.def (StdOpsFusionSyntaxSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-ops-fusion-syntax-safety"
  source-path:          "std/ops/fusion-syntax.ss"
  boundary-probe-id:    "std-ops-fusion-syntax-safety:bounds"
  concurrency-probe-id: "std-ops-fusion-syntax-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed POO facade & exact 8-op closed alphabet
    (cf-assert-true! "sealed"  (fusion-syntax-sealed?))
    (cf-assert-true! "facade"  (object? FusionSyntaxContract.))
    (cf-assert-eq!   "alpha-8" +transform-alphabet-size+ 8)
    (cf-assert-eq!   "poo-a8"  (.@ FusionSyntaxContract. alphabet-size) 8)

    ;; 2. Closed-alphabet admission & fail-closed rejection
    (for-each
      (lambda (ok-op)
        (cf-assert-true! "op-ok" (transform-op-admitted? ok-op)))
      '((relu) (relu2) (silu) (tanh) (scale 2.0) (bias -1.5) (softcap 30.0) (clamp -5.0 5.0)))
    (for-each
      (lambda (bad-op)
        (cf-assert-false! "op-bad" (transform-op-admitted? bad-op)))
      (list '() '(unknown) '(relu 1.0) '(scale) '(scale 1.0 2.0)
            '(softcap 0.0) '(softcap -3.0) '(clamp 5.0 -5.0)
            (list 'scale +nan.0) (list 'bias +inf.0) "not-pair"))
    (cf-assert-true!  "pipe-ok"  (transform-pipe-admitted? '((scale 2.0) (bias 1.0) (relu) (softcap 30.0))))
    (cf-assert-false! "pipe-bad" (transform-pipe-admitted? '((relu) (softcap 0.0))))
    (cf-assert-false! "pipe-nl"  (transform-pipe-admitted? 'not-a-list))

    ;; 3. Slice-bounds fail-closed validation
    (cf-assert-true!  "sb-ok"   (slice-bounds-valid? 16 4 12))
    (cf-assert-true!  "sb-zero" (slice-bounds-valid? 0 0 0))
    (cf-assert-false! "sb-ovf"  (slice-bounds-valid? 16 5 12))
    (cf-assert-false! "sb-neg1" (slice-bounds-valid? -1 0 0))
    (cf-assert-false! "sb-neg2" (slice-bounds-valid? 16 -1 4))
    (cf-assert-false! "sb-neg3" (slice-bounds-valid? 16 0 -1))

    ;; 4. Bit-identical compile-time `f64-transform-pipe` vs runtime `eval-transform-pipe`
    (let* ((x0   1.25)
           (ct1  (f64-transform-pipe x0 (scale 2.0) (bias -0.5) (relu2) (softcap 30.0) (clamp -10.0 10.0)))
           (rt1  (eval-transform-pipe x0 '((scale 2.0) (bias -0.5) (relu2) (softcap 30.0) (clamp -10.0 10.0))))
           (ct2  (f64-transform-pipe -0.75 (silu) (tanh)))
           (rt2  (eval-transform-pipe -0.75 '((silu) (tanh))))
           (ct3  (f64-transform-pipe 5000.0 (softcap 30.0)))
           (rt3  (eval-transform-pipe 5000.0 '((softcap 30.0))))
           (ct0  (f64-transform-pipe 1.0 (softcap 0.0))))
      (cf-assert-true! "par-1"  (fl< (flabs (fl- ct1 rt1)) 1e-12))
      (cf-assert-true! "par-2"  (fl< (flabs (fl- ct2 rt2)) 1e-12))
      (cf-assert-true! "par-3"  (fl< (flabs (fl- ct3 rt3)) 1e-12))
      (cf-assert-true! "cap-0"  (fl= ct0 0.0))
      (cf-assert-true! "nan-err" (cf-rejects-error? (lambda () (eval-transform-pipe +nan.0 '((relu))))))
      (cf-assert-true! "op-err"  (cf-rejects-error? (lambda () (eval-transform-pipe 1.0 '((softcap 0.0)))))))

    ;; 5. Hygienic unboxed `f32vector` kernels, `:std/iter` folds, and SRFI-226 escape
    (let ((a (f32vector 1.0 2.0 -3.0 4.0))
          (b (f32vector 2.0 3.0  4.0 5.0))
          (o (make-f32vector 4 0.0)))
      (cf-assert-true! "dot-ok" (fl< (flabs (fl- (%dot-f32 a 0 b 0 4) 16.0)) 1e-5))
      (%scale-bias-f32! a 0 o 0 4 2.0 1.0)
      (cf-assert-true! "map-0"  (fl< (flabs (fl- (f32vector-ref o 0) 3.0)) 1e-5))
      (cf-assert-true! "map-2"  (fl= (f32vector-ref o 2) 0.0))
      (cf-assert-eq!   "fxsum"  (for/fxsum ((i (in-range 5))) i) 10)
      (cf-assert-eq!   "fxmax"  (for/fxmax 0 ((i (in-range 5))) (fx* i 3)) 12)
      (cf-assert-true! "flsum"  (fl< (flabs (fl- (for/flsum ((i (in-range 4))) (exact->inexact i)) 6.0)) 1e-9))
      (cf-assert-eq!   "esc-ok"
        (with-epistemic-escape (k)
          (k 77)
          999)
        77)))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (fusion-syntax-sealed?))
    (let* ((v (exact->inexact (fx+ 1 (fxmodulo (fx+ wid iter) 8))))
           (r (eval-transform-pipe v '((scale 1.5) (bias 0.25) (softcap 30.0) (clamp 0.0 25.0)))))
      (cf-assert-true! "p8-eval" (and (fl>= r 0.0) (fl<= r 25.0))))
    (cf-assert-true!  "p8-sb-ok" (slice-bounds-valid? 32 8 24))
    (cf-assert-false! "p8-sb-no" (slice-bounds-valid? 32 9 24)))

  check-state!:
  (lambda (st tag)
    (let ((asz   (cf-state-int  st "alphabetSize"))
          (adm   (cf-state-int  st "admittedPipes"))
          (rej   (cf-state-int  st "rejectedSpecs"))
          (bad?  (cf-state-bool st "unverifiedOpOrBoundsBreachObserved"))
          (seal? (cf-state-bool st "fusionSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":a8") asz 8)
      (cf-assert-true!  (string-append tag ":cnts") (and (fx>= adm 0) (fx>= rej 0)))
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (fusion-syntax-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! StdOpsFusionSyntaxSafetySpec. args))
