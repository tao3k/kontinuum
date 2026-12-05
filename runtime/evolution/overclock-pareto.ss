;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Slow-Cadence Live Evolution Pareto Overclock Strategy Evaluator
;;; (`runtime/evolution/overclock-pareto.ss`).
;;;
;;; Pure domain module (ZERO `server/`, ZERO HTTP, ZERO C11 dependency):
;;;   - Evaluates native `:clan/poo/object` overclock strategy prototypes along
;;;     the `(throughput, host_safety_margin)` Pareto frontier.
;;;   - Rejects fail-closed any candidate violating `0-ULP` custody, 4-lane sum
;;;     `<= 100%`, or workstation `min-host-reserve-bytes`, rolling back safely
;;;     to the incumbent strategy when no safe candidate dominates.

(import (only-in :clan/poo/object .def .@))

(export (struct-out evolution-pareto-decision)
        OverclockStrategyCandidate.
        evolve-overclock-strategy)

(defstruct evolution-pareto-decision
  ((promoted?       : :boolean)
   (selected-name   : :symbol)
   selected-strategy
   (rejected-unsafe : :fixnum)
   (pareto-count    : :fixnum)
   (reason          : :symbol))
  final: #t
  id: tao3k/kontinuum#evolution-pareto-decision)

(.def (OverclockStrategyCandidate. @ [])
  name: 'baseline
  amx-pretrans-pct: 45
  spec-tree-pct: 20
  cow-prefix-pct: 25
  lookahead-ring-pct: 10
  cooldown-epochs: 2
  host-reserve-bytes: (* 4 1024 1048576)
  predicted-tok-s: 100
  predicted-host-avail-bytes: (* 8 1024 1048576)
  ulp0-clean?: #t)

(def (%candidate-safe? cand (min-host-reserve : :integer)) => :boolean
  (let ((w0 (:- (.@ cand amx-pretrans-pct) :fixnum))
        (w1 (:- (.@ cand spec-tree-pct) :fixnum))
        (w2 (:- (.@ cand cow-prefix-pct) :fixnum))
        (w3 (:- (.@ cand lookahead-ring-pct) :fixnum))
        (ha (:- (.@ cand predicted-host-avail-bytes) :integer))
        (ok (:- (.@ cand ulp0-clean?) :boolean)))
    (and ok
         (>= w0 0) (>= w1 0) (>= w2 0) (>= w3 0)
         (<= (+ w0 w1 w2 w3) 100)
         (>= ha min-host-reserve))))

(def (%pareto-dominates? a b) => :boolean
  (let ((ta (:- (.@ a predicted-tok-s) :integer))
        (tb (:- (.@ b predicted-tok-s) :integer))
        (ha (:- (.@ a predicted-host-avail-bytes) :integer))
        (hb (:- (.@ b predicted-host-avail-bytes) :integer)))
    (and (>= ta tb) (>= ha hb) (or (> ta tb) (> ha hb)))))

(def (evolve-overclock-strategy current-strat
                                (candidates : :list)
                                (min-host-reserve-bytes : :integer))
  => evolution-pareto-decision
  (let* ((safe   '())
         (unsafe 0))
    (for-each
      (lambda (c)
        (if (%candidate-safe? c min-host-reserve-bytes)
          (set! safe (cons c safe))
          (set! unsafe (fx+ unsafe 1))))
      candidates)
    (if (null? safe)
      (make-evolution-pareto-decision
        #f (:- (.@ current-strat name) :symbol) current-strat unsafe 0 'fail-closed-rollback)
      (let* ((front
              (filter
                (lambda (c)
                  (not (ormap (lambda (other) (and (not (eq? other c)) (%pareto-dominates? other c)))
                              safe)))
                safe))
             (best
              (let lp ((xs (cdr front)) (cur (car front)))
                (if (null? xs)
                  cur
                  (let ((nx (car xs)))
                    (if (> (:- (.@ nx predicted-tok-s) :integer)
                           (:- (.@ cur predicted-tok-s) :integer))
                      (lp (cdr xs) nx)
                      (lp (cdr xs) cur))))))
             (cur-tok (:- (.@ current-strat predicted-tok-s) :integer))
             (bst-tok (:- (.@ best predicted-tok-s) :integer))
             (cur-safe? (%candidate-safe? current-strat min-host-reserve-bytes)))
        (if (or (not cur-safe?) (> bst-tok cur-tok))
          (make-evolution-pareto-decision
            #t (:- (.@ best name) :symbol) best unsafe (length front) 'pareto-promoted)
          (make-evolution-pareto-decision
            #f (:- (.@ current-strat name) :symbol) current-strat unsafe (length front) 'keep-incumbent))))))
