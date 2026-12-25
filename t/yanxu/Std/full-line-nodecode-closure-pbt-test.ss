;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Refutation Tests (`ND-1a..1e` & `RED-NEG-ND-1..8`):
;;;   Full-Line No-Decode Closure (Cold-Start Grounded Linear/Tree `Cold-FPV`,
;;;   Zero-Value-Leakage Online Relational Quotient Style Lifting, Scale-Free
;;;   `KONTGAR1` x Quotient-DFA Closed-Set `K = 0` Collapse, 96.875% Verify-Row
;;;   Fidelity Floor & Maxwell's Demon Anti-Tax ROI Gate).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/lease/full-line-nodecode-closure
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-nodecode-template-lifter)

(export full-line-nodecode-closure-pbt-test)

(def full-line-nodecode-closure-pbt-test
  (test-suite "Engineering Rules ND-1a..1e: Full-Line No-Decode Closure & RED-NEG-ND-1..8"
    (test-case "ND-1a: Cold-FPV linear & pure-Attn tree admission + RED-NEG-ND-1..3 & 8"
      ;; Positive: linear GDN (`B <= 64`) and branching tree pure-Attn (`B <= 64`)
      (check (nd-cold-fpv-admissible? 96 24 24 4096 #f #t #f) => #t)
      (check (nd-cold-fpv-admissible? 96 24 34 4096 #t #f #f) => #t)
      (check (nd-draft-node-parent-valid? 24 24 23) => #t)
      (check (nd-draft-node-parent-valid? 24 35 23) => #t)
      (check (nd-lmhead-tail-slice-valid? 24 20 23 21) => #t)
      ;; RED-NEG-ND-1: Tree Cold-FPV on recurrent GDN -> REJECTED
      (check (nd-cold-fpv-admissible? 96 24 24 4096 #t #t #f) => #f)
      ;; RED-NEG-ND-2: Oversize batch (`65 > 64`) -> REJECTED
      (check (nd-cold-fpv-admissible? 96 25 40 4096 #f #f #f) => #f)
      ;; RED-NEG-ND-3: Draft node attached before spine (`parent < fpl`) -> REJECTED
      (check (nd-draft-node-parent-valid? 24 24 10) => #f)
      ;; RED-NEG-ND-8: LM-head tail slice skipping spine (`lm_off = 24 > fpl = 23`) -> REJECTED
      (check (nd-lmhead-tail-slice-valid? 24 20 24 20) => #f))

    (test-case "ND-1b: ORG :PROPERTIES: + body extraction, query-order ranking, anti-unification & RED-NEG-ND-4..5"
      ;; RED-NEG-ND-4: Raw-value carrier or foreign tenant template -> REJECTED
      (check (nd-style-template-reusable? 100 100 7 7 2 2 #f #f #t) => #f)
      (check (nd-style-template-reusable? 100 100 7 8 2 2 #f #f #f) => #f)
      (check (nd-style-template-reusable? 100 100 7 7 2 2 #f #f #f) => #t)
      ;; RED-NEG-ND-5: Defeated or shadowed focal fact -> REJECTED
      (check (nd-fact-clause-admissible? 7 7 #t #t #f) => #f)
      (check (nd-fact-clause-admissible? 7 7 #t #f #t) => #f)
      ;; Extract BOTH body clauses AND ORG `:PROPERTIES:` while dropping defeated/foreign nodes
      (let* ((sec-txt (string-append
                        "* Reactor Spec\n"
                        ":PROPERTIES:\n:ID: sec-1\n:C4_RANK: 10\n:TX_TIME: 100\n:END:\n"
                        "Reactor baseline bus voltage is 340 Volts, coolant flow rate is 14.5 mg/s.\n"))
             (bad-txt "Bus voltage is 999 Volts.\n")
             (specs   (list (vector 7 #t #f #f sec-txt)
                            (vector 7 #t #t #f bad-txt)
                            (vector 9 #t #f #f bad-txt)))
             (clauses (nd-extract-grounded-clauses 7 specs))
             (q-body  (nd-rank-clauses-for-query clauses "Report exact bus voltage and coolant flow rate concisely." 3))
             (q-props (nd-rank-clauses-for-query clauses "State only C4_RANK and TX_TIME values." 3)))
        (check (length q-body) => 2)
        (check (nd-grounded-clause-val-phrase (car q-body)) => "340 Volts")
        (check (nd-grounded-clause-val-phrase (cadr q-body)) => "14.5 mg/s")
        (check (length q-props) => 2)
        (check (nd-grounded-clause-key-phrase (car q-props)) => "C4_RANK")
        (check (nd-grounded-clause-val-phrase (car q-props)) => "10")
        (check (nd-grounded-clause-key-phrase (cadr q-props)) => "TX_TIME")
        (check (nd-grounded-clause-val-phrase (cadr q-props)) => "100")
        ;; Online anti-unification (`ND-1b` + `ND-9e`): 1st non-default observation holds prior;
        ;; 2nd confirmation lifts title-case + comma-space + no-period with ZERO corpus values!
        (let ((lf (create-nd-style-lifter 42 7 1)))
          (check (nd-style-lifter-observe-turn!
                   lf #f q-body "Bus Voltage: 340 Volts, Coolant Flow Rate: 14.5 mg/s") => #t)
          (let* ((new-sec (list (vector 7 #t #f #f "Plasma injector bus voltage is 515 Volts, xenon flow rate is 31.2 mg/s.\n")))
                 (new-cl  (nd-rank-clauses-for-query
                            (nd-extract-grounded-clauses 7 new-sec)
                            "Report plasma injector bus voltage and xenon flow rate." 3))
                 (cands1  (nd-style-lifter-synthesize-candidates lf #f new-cl 1)))
            (check (length cands1) => 1)
            (check (car cands1) => "Plasma injector bus voltage: 515 Volts; Xenon flow rate: 31.2 mg/s.")
            (check (nd-style-lifter-observe-turn!
                     lf #f q-body "Bus Voltage: 340 Volts, Coolant Flow Rate: 14.5 mg/s") => #t)
            (let ((cands2 (nd-style-lifter-synthesize-candidates lf #f new-cl 1)))
              (check (length cands2) => 1)
              (check (car cands2) => "Plasma Injector Bus Voltage: 515 Volts, Xenon Flow Rate: 31.2 mg/s"))))))

    (test-case "ND-1a/1b: Prefix-shared topological tree Cold-FPV DAG integrity"
      (let* ((q-toks '(10 11 12 13))
             (cands  '((100 101 102 200 201) (100 101 102 300 301)))
             (vt     (make-s32vector 64 0))
             (vp     (make-s32vector 64 -1)))
        (let-values (((nb dn tr?) (nd-build-cold-fpv-plan! q-toks cands vt vp 64 #t)))
          ;; Prefix `(100 101 102)` is shared -> 4 query + 3 shared + 2 + 2 = 11 nodes (NOT 14)!
          (check nb => 11)
          (check dn => 7)
          (check tr? => #t)
          (do ((i 4 (fx+ i 1))) ((fx>= i nb))
            (check (nd-draft-node-parent-valid? 4 i (s32vector-ref vp i)) => #t)))))

    (test-case "ND-1c/1d/1e: Closed-set collapse, 96.875% verify floor, anti-tax ROI & RED-NEG-ND-6..7"
      ;; Positive & RED-NEG-ND-6
      (check (nd-closed-set-action 1 1 0 105 0 #t #f #t) => +nd-action-zero-gpu-ff+)
      (check (nd-closed-set-action 4 1 35 105 0 #t #f #t) => +nd-action-shortlist-collapse+)
      (check (nd-closed-set-action 4 1 20 105 1 #t #f #t) => +nd-action-fano-escape+)
      (check (nd-closed-set-action 4 2 110 105 0 #t #f #t) => +nd-action-fano-escape+)
      (check (nd-closed-set-action 4 1 20 105 0 #t #t #f) => +nd-action-fano-escape+)
      ;; ND-1d: Spine unconditionally 100%, verify rows >= 96.875%
      (check (nd-fused-row-floor-q16 13107 48 23 23 36 36) => +nd-q16-one+)
      (check (nd-fused-row-floor-q16 13107 48 30 23 36 36) => +nd-verify-fidelity-floor-q16+)
      ;; ND-1e & RED-NEG-ND-7: Ungrounded prose & tripped circuit breaker -> 0 draft tax
      (check (nd-cold-draft-budget 0 0 32 #f) => 0)
      (check (nd-cold-draft-budget 4 2 32 #f) => 0)
      (check (nd-cold-draft-budget 2 0 32 #f) => 32)
      ;; POO object identity
      (check (.@ FullLineNoDecodePolicy. verify-fidelity-q16) => +nd-verify-fidelity-floor-q16+))))
