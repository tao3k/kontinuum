;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Contract Tests for Automatic Self-Checked `L0` Symbolic
;;; Motif Distiller & Anti-Zombie `DRed` Epoch Invalidation.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type validate)
        :tao3k/kontinuum/runtime/edvm/interface
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/whitebox-leverage-compiler
        :tao3k/kontinuum/runtime/edvm/l0-motif-distiller)

(export edvm-l0-motif-distiller-pbt-test)

(def edvm-l0-motif-distiller-pbt-test
  (test-suite "Runtime.Edvm Automatic Self-Checked L0 Motif Distiller PBT"
    (test-case "EdvmScopeType validates all automatic L0 motif distiller exports"
      (let ((exports (.@ (.@ Edvm core) exports)))
        (check (not (not (validate EdvmScopeType exports))) => #t)
        (check (procedure? (.@ exports create-edvm-l0-distiller)) => #t)
        (check (procedure? (.@ exports edvm-l0-distiller-resolve-or-distill!)) => #t)
        (check (procedure? (.@ exports edvm-l0-distiller-retract-epoch!)) => #t)))

    (test-case "Automatic self-checked motif extraction solves unseen natural-language & S-expr queries with zero residual"
      (reset-l0-motif-distiller-metrics!)
      (let ((dist (create-edvm-l0-distiller dred-epoch: 1)))
        (for-each
          (lambda (case-rec)
            (let ((prompt (car case-rec))
                  (exp    (cdr case-rec)))
              (let-values (((em hit?) (edvm-l0-distiller-resolve-or-distill! dist prompt)))
                (check hit? => #f)
                (check (whitebox-l0-dfa-emission? em) => #t)
                (check (whitebox-l0-dfa-emission-dfa-bound? em) => #t)
                (check (whitebox-l0-dfa-emission-risk-mnats em) => 0)
                (check (whitebox-l0-dfa-emission-verified-answer em) => exp)
                (check (whitebox-l0-dfa-emission-dfa-forced-text em)
                       => (string-append "FINAL_ANSWER: " exp)))
              ;; Second lookup hits distilled L0 cache immediately!
              (let-values (((em2 hit2?) (edvm-l0-distiller-resolve-or-distill! dist prompt)))
                (check hit2? => #t)
                (check (whitebox-l0-dfa-emission-verified-answer em2) => exp))))
          '(("A train leaves at 60 km/h. 2 hours later a second train leaves at 90 km/h to catch it." . "4")
            ("A cyclist rides at 15 km/h. 2 hours later a car leaves at 45 km/h to overtake it." . "1")
            ("If 3x + 7 = 28 and y = 2x - 5, what is x * y?" . "63")
            ("If 4x + 5 = 29 and y = 3x + 2, what is x + y?" . "26")
            ("How many distinct 2-element subsets can be chosen from a set of 8 elements?" . "28")
            ("How many ways to choose 3 from 10 items?" . "120")
            ("What is the remainder when 2^10 is divided by 7?" . "2")
            ("Compute 3^13 mod 11." . "5")
            ("Evaluate (+ (* 17 19) (modulo 100 7))" . "325")))))

    (test-case "DRed premise retraction epoch bump instantaneously invalidates stale distilled L0 entries"
      (let* ((dist (create-edvm-l0-distiller dred-epoch: 1))
             (q    "If 3x + 7 = 28 and y = 2x - 5, what is x * y?"))
        (let-values (((em1 hit1?) (edvm-l0-distiller-resolve-or-distill! dist q)))
          (check hit1? => #f)
          (check (whitebox-l0-dfa-emission-verified-answer em1) => "63"))
        (check (whitebox-l0-dfa-emission? (edvm-l0-distiller-lookup dist q)) => #t)
        ;; Bump DRed epoch -> stale entry must NOT be returned (zero zombie hits)!
        (check (edvm-l0-distiller-retract-epoch! dist) => 2)
        (check (edvm-l0-distiller-lookup dist q) => #f)
        ;; Re-resolving re-distills under live epoch 2 cleanly
        (let-values (((em2 hit2?) (edvm-l0-distiller-resolve-or-distill! dist q)))
          (check hit2? => #f)
          (check (whitebox-l0-dfa-emission-verified-answer em2) => "63"))))

    (test-case "Fail-closed rejection on unsolvable / non-integer / open-ended natural-language queries"
      (let ((dist (create-edvm-l0-distiller dred-epoch: 1)))
        (let-values (((em1 hit1?) (edvm-l0-distiller-resolve-or-distill! dist "Write a haiku about autumn leaves.")))
          (check em1 => #f) (check hit1? => #f))
        ;; Catch-up where second train is slower (v2 <= v1) must fail closed!
        (let-values (((em2 hit2?) (edvm-l0-distiller-resolve-or-distill! dist "A train at 90 km/h leaves 2 hours later a train at 60 km/h tries to catch it.")))
          (check em2 => #f) (check hit2? => #f))
        ;; Unsafe non-arithmetic S-expr must fail closed!
        (let-values (((em3 hit3?) (edvm-l0-distiller-resolve-or-distill! dist "(system \"rm -rf /\")")))
          (check em3 => #f) (check hit3? => #f))))

    (test-case "Self-checked relational Horn-clause & acyclic transitive order distillation with cycle fail-closed"
      (reset-l0-motif-distiller-metrics!)
      (let ((dist (create-edvm-l0-distiller dred-epoch: 1)))
        (for-each
          (lambda (case-rec)
            (let ((prompt (car case-rec)) (exp (cdr case-rec)))
              (let-values (((em hit?) (edvm-l0-distiller-resolve-or-distill! dist prompt)))
                (check hit? => #f)
                (check (whitebox-l0-dfa-emission? em) => #t)
                (check (whitebox-l0-dfa-emission-dfa-bound? em) => #t)
                (check (whitebox-l0-dfa-emission-risk-mnats em) => 0)
                (check (whitebox-l0-dfa-emission-verified-answer em) => exp))
              (let-values (((em2 hit2?) (edvm-l0-distiller-resolve-or-distill! dist prompt)))
                (check hit2? => #t)
                (check (whitebox-l0-dfa-emission-verified-answer em2) => exp))))
          '(("Given facts: alpha, beta. Rules: alpha -> gamma; gamma and beta -> delta; delta -> omega. Query: omega?" . "true")
            ("Given facts: alpha. Rules: alpha -> gamma; gamma and beta -> delta. Query: delta?" . "false")
            ("If p implies q, q implies r, r implies s, and p is true, does s hold?" . "true")
            ("Alice is taller than Bob, Bob is taller than Carol, Carol is taller than Dave. Is Alice taller than Dave?" . "true")
            ("Alice is taller than Bob, Bob is taller than Carol, Carol is taller than Dave. Is Dave taller than Alice?" . "false")
            ("x > y, y > z, z > w. Is x > w?" . "true")))
        ;; Contradictory cyclic partial order must fail closed and increment residual-rejects!
        (let ((rej0 (cdr (assoc 'residual-rejects (l0-motif-distiller-metrics)))))
          (let-values (((em-cyc hit-cyc?)
                        (edvm-l0-distiller-resolve-or-distill!
                          dist "Alice is taller than Bob, Bob is taller than Carol, Carol is taller than Alice. Is Alice taller than Carol?")))
            (check em-cyc => #f)
            (check hit-cyc? => #f)
            (check (> (cdr (assoc 'residual-rejects (l0-motif-distiller-metrics))) rej0) => #t)))
        ;; DRed premise retraction invalidates relational conclusions immediately (0 zombies)!
        (let ((rq "Given facts: alpha, beta. Rules: alpha -> gamma; gamma and beta -> delta; delta -> omega. Query: omega?"))
          (check (whitebox-l0-dfa-emission? (edvm-l0-distiller-lookup dist rq)) => #t)
          (check (edvm-l0-distiller-retract-epoch! dist) => 2)
          (check (edvm-l0-distiller-lookup dist rq) => #f))))))
