;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Algebraic Property-Based Tests for RFC-0004 Axiom III+:
;;; `reasoning/temporal-causality/think-risk-semiring.ss`.

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring)

(export think-risk-semiring-pure-pbt-test)

(def think-risk-semiring-pure-pbt-test
  (test-suite "Axiom III+ Think Risk Conformal Semiring Pure PBT"
    (test-case "Unboxed 60-bit provenance pack/unpack roundtrip and saturation"
      (let ((p (ascent-pack-provenance-60 4095 65535 123456)))
        (check (fixnum? p) => #t)
        (check (< p +ascent-gambit-fixnum-ceiling60+) => #t)
        (check (ascent-provenance-epoch p) => 4095)
        (check (ascent-provenance-cut-pos p) => 65535)
        (check (ascent-provenance-risk-milli p) => 123456))
      ;; Overflow risk saturates to +ascent-risk-top32+, negative epoch/cut clamp to 0
      (let ((p-sat (ascent-pack-provenance-60 -5 -9 (+ +ascent-risk-top32+ 999))))
        (check (ascent-provenance-epoch p-sat) => 0)
        (check (ascent-provenance-cut-pos p-sat) => 0)
        (check (ascent-provenance-risk-milli p-sat) => +ascent-risk-top32+)))

    (test-case "Tropical semiring oplus/otimes laws, commutativity, and top32 saturation"
      (check (ascent-risk-oplus 50 20) => 20)
      (check (ascent-risk-oplus 20 50) => 20)
      (check (ascent-risk-oplus -10 50) => 0)
      (check (ascent-risk-otimes 40 65) => 105)
      (check (ascent-risk-otimes +ascent-risk-top32+ 1) => +ascent-risk-top32+)
      (check (ascent-risk-otimes 1 +ascent-risk-top32+) => +ascent-risk-top32+)
      (check (ascent-risk-otimes (- +ascent-risk-top32+ 5) 10) => +ascent-risk-top32+))

    (test-case "Conformal LCB + Mahalanobis OOD fail-closed risk guards"
      ;; Valid calibrated probability -> positive finite risk
      (let ((r (ascent-conformal-lcb-risk-milli 0.95 0.02 150 300)))
        (check (> r 0) => #t)
        (check (< r 105) => #t))
      ;; p-lcb >= 1.0 -> 0 risk; negative eps clamped to 0.0
      (check (ascent-conformal-lcb-risk-milli 1.0 -0.1 100 300) => 0)
      ;; Non-finite p-hat/eps, negative mahal, OOD mahal > max, p-lcb <= 0 -> top32
      (check (ascent-conformal-lcb-risk-milli +nan.0 0.01 100 300) => +ascent-risk-top32+)
      (check (ascent-conformal-lcb-risk-milli 0.9 +inf.0 100 300) => +ascent-risk-top32+)
      (check (ascent-conformal-lcb-risk-milli 0.9 0.01 -1 300) => +ascent-risk-top32+)
      (check (ascent-conformal-lcb-risk-milli 0.9 0.01 301 300) => +ascent-risk-top32+)
      (check (ascent-conformal-lcb-risk-milli 0.05 0.05 100 300) => +ascent-risk-top32+))

    (test-case "Open-World stratified negation polarity CompletenessWitness gate"
      (check (ascent-open-world-negation-risk-milli #f #f #t #f 280) => 0)
      (check (ascent-open-world-negation-risk-milli #t #f #f #t 280) => +ascent-risk-top32+)
      (check (ascent-open-world-negation-risk-milli #t #t #t #t 280) => +ascent-risk-top32+)
      (check (ascent-open-world-negation-risk-milli #t #t #f #t 280) => 0)
      (check (ascent-open-world-negation-risk-milli #t #t #f #f 280) => 280)
      (check (ascent-open-world-negation-risk-milli #t #t #f #f 0) => 1))

    (test-case "RB-3A / BT-3C: Additive union rejects 20x73 dogmatic chain, fences stale epoch, isolates culprit"
      ;; 1. Admitted low-risk implication closure (p1 -> p2)
      (let* ((p30 (ascent-pack-provenance-60 7 3 30))
             (p80 (ascent-pack-provenance-60 7 4 80))
             (rep (ascent-evaluate-conformal-semiring
                    '()
                    (list (list 'a 'p1 'v p80)
                          (list 'a 'p1 'v p30))
                    '((p1 p2))
                    '()
                    '((a p2 v))
                    lineage-epoch: 7 tau-cert-milli: 105)))
        (check (ascent-conformal-report-admitted? rep) => #t)
        (check (ascent-conformal-report-unsat? rep) => #f)
        (check (ascent-conformal-report-total-risk-milli rep) => 30)
        (check (length (ascent-conformal-report-solved-goals rep)) => 1))
      ;; 2. RB-3A: 20 steps of risk 73 => additive risk 1460 > 105 -> rejected!
      (let* ((p73   (ascent-pack-provenance-60 7 10 73))
             (facts (let lp ((i 0) (acc '()))
                      (if (fx>= i 20) acc
                        (lp (fx+ i 1)
                            (cons (list 's (string->symbol (string-append "g" (number->string i))) 'ok p73)
                                  acc)))))
             (goals (map (lambda (f) (list (car f) (cadr f) (caddr f))) facts))
             (rep   (ascent-evaluate-conformal-semiring
                      '() facts '() '() goals
                      lineage-epoch: 7 tau-cert-milli: 105)))
        (check (ascent-conformal-report-admitted? rep) => #f)
        (check (ascent-conformal-report-total-risk-milli rep) => 1460))
      ;; 3. Defect M6 stale-epoch fence + BT-3C UNSAT culprit cut-pos selection
      (let* ((p-stale (ascent-pack-provenance-60 6 99 5))
             (p-lo    (ascent-pack-provenance-60 7 11 25))
             (p-hi    (ascent-pack-provenance-60 7 42 190))
             (rep     (ascent-evaluate-conformal-semiring
                        '()
                        (list (list 'u 'old 'x p-stale)
                              (list 'u 'p1 'x p-lo)
                              (list 'u 'p2 'x p-hi))
                        '()
                        '((p1 p2))
                        '((u p1 x))
                        lineage-epoch: 7 tau-cert-milli: 105)))
        (check (ascent-conformal-report-admitted? rep) => #f)
        (check (ascent-conformal-report-unsat? rep) => #t)
        (check (ascent-conformal-report-stale-epoch-dropped rep) => 1)
        (check (ascent-conformal-report-culprit-cut-pos rep) => 42)
        (check (ascent-conformal-report-culprit-risk-milli rep) => 190)))))
