;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Branch-Complete Pure PBT Suite for `std/ops/transform-algebra.ss`.

(import :std/test
        (only-in :clan/poo/object .cc .@ .call)
        :tao3k/kontinuum/std/ops/transform-algebra)

(export transform-algebra-pure-pbt-test)

(def (%approx= a b (tol 1e-5))
  (<= (abs (- a b)) tol))

(def transform-algebra-pure-pbt-test
  (test-suite "transform-algebra-pure-pbt-test"
    (test-case "algebraic-transform-step? and chain? enforce closed alphabet and exact bounds"
      (check (length +algebraic-transform-ops+) => 8)
      (for-each (lambda (s) (check (algebraic-transform-step? s) => #t))
                '((relu) (relu2) (silu) (tanh)
                  (scale -10000.0) (scale 10000.0) (bias 0.0)
                  (softcap 0.001) (softcap 10000.0)
                  (clamp -10000.0 10000.0) (clamp -1.5 2.5)))
      (for-each (lambda (s) (check (algebraic-transform-step? s) => #f))
                (list 'relu '() '(relu 1) '(scale) '(scale 1 2)
                      '(scale 10000.5) '(scale -10000.5) '(scale +nan.0) '(scale +inf.0) '(scale "x")
                      '(bias 20000.0) '(softcap 0.0) '(softcap 0.0005) '(softcap 10001.0)
                      '(clamp 1.0) '(clamp 1.0 2.0 3.0) '(clamp 2.0 2.0) '(clamp 3.0 1.0)
                      '(clamp -20000.0 1.0) '(clamp 0.0 20000.0) '(unknown)))
      (check (algebraic-transform-chain? '()) => #t)
      (check (algebraic-transform-chain? '((relu) (scale 2.0) (clamp -1.0 1.0))) => #t)
      (check (algebraic-transform-chain? '((relu) (clamp 2.0 1.0))) => #f)
      (check (algebraic-transform-chain? 'not-a-list) => #f))

    (test-case "parse-algebraic-transform normalizes symbols, strings, S-exprs, alists, and hashes"
      ;; Symbols, strings, and empty string rejection
      (let-values (((ok1 s1) (parse-algebraic-transform 'relu))
                   ((ok2 s2) (parse-algebraic-transform "silu"))
                   ((ok3 s3) (parse-algebraic-transform ""))
                   ((ok4 s4) (parse-algebraic-transform '(tanh 1)))
                   ((ok5 s5) (parse-algebraic-transform '("scale" 2)))
                   ((ok6 s6) (parse-algebraic-transform '(scale 1 2)))
                   ((ok7 s7) (parse-algebraic-transform (hash ("op" "bias") ("value" -3))))
                   ((ok8 s8) (parse-algebraic-transform '((op . softcap) (cap . 5))))
                   ((ok9 s9) (parse-algebraic-transform (hash (op 'clamp) (lo -2) (hi 4))))
                   ((oka sa) (parse-algebraic-transform '((op . clamp) (lo . 4) (hi . 2))))
                   ((okb sb) (parse-algebraic-transform '(bias 99999)))
                   ((okc sc) (parse-algebraic-transform '(softcap 0)))
                   ((okd sd) (parse-algebraic-transform 42)))
        (check ok1 => #t) (check s1 => '(relu))
        (check ok2 => #t) (check s2 => '(silu))
        (check ok3 => #f) (check s3 => 'unknown-epilogue-transform)
        (check ok4 => #f) (check s4 => 'invalid-unary-transform-arity)
        (check ok5 => #t) (check s5 => '(scale 2.0))
        (check ok6 => #f) (check s6 => 'invalid-transform-scale-alpha)
        (check ok7 => #t) (check s7 => '(bias -3.0))
        (check ok8 => #t) (check s8 => '(softcap 5.0))
        (check ok9 => #t) (check s9 => '(clamp -2.0 4.0))
        (check oka => #f) (check sa => 'invalid-transform-clamp)
        (check okb => #f) (check sb => 'invalid-transform-bias-value)
        (check okc => #f) (check sc => 'invalid-transform-softcap)
        (check okd => #f) (check sd => 'unknown-epilogue-transform)))

    (test-case "parse-algebraic-transform-chain enforces max-len and list discipline"
      (let-values (((ok0 c0) (parse-algebraic-transform-chain #f))
                   ((ok1 c1) (parse-algebraic-transform-chain '()))
                   ((ok2 c2) (parse-algebraic-transform-chain 'bad))
                   ((ok3 c3) (parse-algebraic-transform-chain '(relu (scale 2) (bias 1)) 3))
                   ((ok4 c4) (parse-algebraic-transform-chain '(relu (scale 2) (bias 1)) 2))
                   ((ok5 c5) (parse-algebraic-transform-chain '(relu (clamp 5 1)))))
        (check ok0 => #t) (check c0 => '())
        (check ok1 => #t) (check c1 => '())
        (check ok2 => #f) (check c2 => 'transforms-must-be-list)
        (check ok3 => #t) (check c3 => '((relu) (scale 2.0) (bias 1.0)))
        (check ok4 => #f) (check c4 => 'too-many-fused-transforms)
        (check ok5 => #f) (check c5 => 'invalid-transform-clamp)))

    (test-case "FLOP accounting, FP64 oracle, F32 kernel, and TransformChainMixin match exactly"
      (check (algebraic-transform-step-flops '(relu)) => 1)
      (check (algebraic-transform-step-flops 'scale) => 1)
      (check (algebraic-transform-step-flops '(bias 1.0)) => 1)
      (check (algebraic-transform-step-flops '(relu2)) => 2)
      (check (algebraic-transform-step-flops '(clamp -1.0 1.0)) => 2)
      (check (algebraic-transform-step-flops '(tanh)) => 3)
      (check (algebraic-transform-step-flops '(silu)) => 4)
      (check (algebraic-transform-step-flops '(softcap 10.0)) => 6)
      (check (algebraic-transform-step-flops '(other)) => 0)
      (check (algebraic-transform-flops-per-elem '((relu) (relu2) (tanh) (silu) (softcap 5.0) (clamp -1.0 1.0))) => 18)

      ;; Evaluate every single transform step and non-commutative scale/bias ordering
      (check (%approx= (eval-algebraic-transform-f64 -3.0 '(relu)) 0.0) => #t)
      (check (%approx= (eval-algebraic-transform-f64 3.0 '(relu)) 3.0) => #t)
      (check (%approx= (eval-algebraic-transform-f64 -2.0 '(relu2)) 0.0) => #t)
      (check (%approx= (eval-algebraic-transform-f64 3.0 '(relu2)) 9.0) => #t)
      (check (%approx= (eval-algebraic-transform-f64 0.0 '(silu)) 0.0) => #t)
      (check (> (eval-algebraic-transform-f64 2.0 '(silu)) 1.7) => #t)
      (check (%approx= (eval-algebraic-transform-f64 0.0 '(tanh)) 0.0) => #t)
      (check (%approx= (eval-algebraic-transform-f64 2.5 '(scale 4.0)) 10.0) => #t)
      (check (%approx= (eval-algebraic-transform-f64 2.5 '(bias -1.5)) 1.0) => #t)
      (check (< (abs (eval-algebraic-transform-f64 100.0 '(softcap 5.0))) 5.0001) => #t)
      (check (%approx= (eval-algebraic-transform-f64 -10.0 '(clamp -2.0 3.0)) -2.0) => #t)
      (check (%approx= (eval-algebraic-transform-f64 10.0 '(clamp -2.0 3.0)) 3.0) => #t)
      (check (%approx= (eval-algebraic-transform-f64 4.25 '(unknown-op)) 4.25) => #t)

      ;; Non-commutativity witness: (scale 2) |> (bias 5) at 1.0 == 7.0 != (bias 5) |> (scale 2) == 12.0
      (check (%approx= (eval-algebraic-transform-chain-f64 1.0 '((scale 2.0) (bias 5.0))) 7.0) => #t)
      (check (%approx= (eval-algebraic-transform-chain-f64 1.0 '((bias 5.0) (scale 2.0))) 12.0) => #t)

      ;; F32 kernel + POO TransformChainMixin. with non-zero offsets
      (let* ((chain '((scale 2.0) (bias 5.0) (clamp 0.0 10.0)))
             (op    (.cc TransformChainMixin. transforms: chain))
             (x     (f32vector 99.0 -10.0 1.0 4.0))
             (out   (f32vector 77.0 0.0 0.0 0.0)))
        (check (.@ op transform-flops-per-elem) => 4)
        (check (%approx= (.call op .eval-transform-f64 1) 7.0) => #t)
        (.call op .apply-transforms-f32! x 1 out 1 3)
        (check (%approx= (f32vector-ref out 0) 77.0) => #t)
        (check (%approx= (f32vector-ref out 1) 0.0) => #t)
        (check (%approx= (f32vector-ref out 2) 7.0) => #t)
        (check (%approx= (f32vector-ref out 3) 10.0) => #t)))))
