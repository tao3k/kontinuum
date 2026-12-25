;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Oracle for `think-deduction.ss`
;;; (Bi-Temporal Incremental Lattice Ascent, Choice Elimination, CALM & Conformal Risk).

(import :std/test
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction)

(export think-deduction-pure-pbt-test)

(def think-deduction-pure-pbt-test
  (test-suite "think-deduction-pure-pbt"

    (test-case "deduce-think-state-implication-calm-audit-and-contradiction"
      (reset-ascent-think-deduction-metrics!)
      ;; 1. Monotone spec (no contradictions): transitive implication solves goal even when frontier open
      (let* ((mono-spec (make-ascent-think-spec
                          '((alice is_a mortal))
                          '((mortal implies_pred finite) (is_a sub_p verified) (mortal ->_1 finite))
                          '()
                          '((alice finite_p yes))))
             (chain-spec (make-ascent-think-spec
                           '((e1 p0 v0))
                           '((p0 p1) (p1 p2))
                           '()
                           '((e1 p2 v0))))
             (v-mono (ascent-deduce-think-state chain-spec '() #f #f #f 0 3)))
        (check (ascent-think-verdict-action v-mono) => 'short-circuit-think)
        (check (ascent-think-verdict-solved-goals v-mono) => '((e1 p2 v0)))
        (check (ascent-think-verdict-conflicts v-mono) => '())
        (check (fx>= (ascent-think-verdict-derived-count v-mono) 3) => #t)
        (check (string? (ascent-think-verdict-conclusion-text v-mono)) => #t)
        (check (fx> (string-length (ascent-think-verdict-conclusion-text v-mono)) 0) => #t)
        ;; Also check continue when goal unsolved
        (let ((v-cont (ascent-deduce-think-state mono-spec '() #f #t #f 0 3)))
          (check (ascent-think-verdict-action v-cont) => 'continue)
          (check (ascent-think-verdict-conclusion-text v-cont) => "")))
      ;; 2. Audit 0-ULP custody strictly blocks Plane B
      (let* ((sp (make-ascent-think-spec '((x p y)) '() '() '((x p y))))
             (va (ascent-deduce-think-state sp '() #t #t #f 0 3)))
        (check (ascent-think-verdict-action va) => 'custody-audit-blocked)
        (check (ascent-think-verdict-derived-count va) => 0)
        (check (fx-counter-ref *at-audit-blocks*) => 1))
      ;; 3. Non-monotone spec (contradictions present): CALM blocks when frontier open OR opaque frame
      (let* ((nm-spec (make-ascent-think-spec
                        '((x p0 ok))
                        '((p0 p1))
                        '((p1 bad_p))
                        '((x p1 ok))))
             (v-open   (ascent-deduce-think-state nm-spec '() #f #f #f 0 3))
             (v-opaque (ascent-deduce-think-state nm-spec '() #f #t #t 0 3))
             (v-closed (ascent-deduce-think-state nm-spec '() #f #t #f 0 3)))
        (check (ascent-think-verdict-action v-open) => 'await-frontier-closed)
        (check (ascent-think-verdict-action v-opaque) => 'await-frontier-closed)
        (check (ascent-think-verdict-action v-closed) => 'short-circuit-think)
        (check (fx-counter-ref *at-frontier-blocks*) => 2)
        ;; Contradiction (both symmetric directions) -> early-rewind vs rewind-budget-exhausted
        (let* ((v-rew (ascent-deduce-think-state nm-spec '((x bad_p boom)) #f #t #f 2 3))
               (v-exh (ascent-deduce-think-state nm-spec '((x bad_p boom)) #f #t #f 3 3))
               (rev-spec (make-ascent-think-spec '((x bad_p a)) '() '((p1 bad_p)) '((x p1 a))))
               (v-sym (ascent-deduce-think-state rev-spec '((x p1 b)) #f #t #f 0 2)))
          (check (ascent-think-verdict-action v-rew) => 'early-rewind-contradiction)
          (check (pair? (ascent-think-verdict-conflicts v-rew)) => #t)
          (check (ascent-think-verdict-action v-exh) => 'rewind-budget-exhausted)
          (check (ascent-think-verdict-action v-sym) => 'early-rewind-contradiction)
          (check (fx-counter-ref *at-early-rewinds*) => 2)
          (check (fx-counter-ref *at-rewind-budget-exhausted*) => 1))))

    (test-case "choice-elimination-receipts-and-dred-crossover"
      (reset-ascent-think-deduction-metrics!)
      ;; Contradictory: positive receipt eliminated by negative receipts
      (check (ascent-decide-from-receipts '(a b c d) '((a b)) '((a) (b)) '(c)) => 'contradictory)
      ;; Forced-no: query disjoint from remaining universe
      (check (ascent-decide-from-receipts '(a b c d) '((b c)) '((a)) '(a e)) => 'forced-no)
      (check (fx-counter-ref *at-receipt-misses*) => 1)
      ;; Forced-yes: surviving positive receipt is subset of query
      (check (ascent-decide-from-receipts '(a b c d) '((a b)) '((a)) '(b c)) => 'forced-yes)
      (check (fx-counter-ref *at-receipt-hits*) => 1)
      ;; Ambiguous: query intersects surviving universe but no positive receipt is contained in query
      (check (ascent-decide-from-receipts '(a b c d) '((b c)) '((a)) '(b d)) => 'ambiguous)
      (check (fx-counter-ref *at-receipt-ambig*) => 1)
      ;; DRed vs batch lfp crossover: 2*affected + c-track < total-edges
      (check (ascent-use-dred-incremental? 2 1 6) => #t)   ;; 5 < 6
      (check (ascent-use-dred-incremental? 2 2 6) => #f)   ;; 6 == 6
      (check (ascent-use-dred-incremental? 3 0 6) => #f)   ;; 6 == 6
      (check (ascent-use-dred-incremental? 0 0 1) => #t)   ;; 0 < 1
      (check (ascent-use-dred-incremental? 0 0 0) => #f)   ;; total-edges <= 0
      (check (ascent-use-dred-incremental? -1 0 10) => #f) ;; affected < 0
      (check (ascent-use-dred-incremental? 1 -1 10) => #f));; c-track < 0

    (test-case "projection-net-gain-formatters-and-echo-hygiene"
      (reset-ascent-think-deduction-metrics!)
      ;; Certified projection modes
      (check (ascent-certified-projection-mode? 'dfa-constrained) => #t)
      (check (ascent-certified-projection-mode? 'decision-head) => #t)
      (check (ascent-certified-projection-mode? 'tool-boundary) => #t)
      (check (ascent-certified-projection-mode? 'free-text) => #f)
      (check (ascent-certified-projection-mode? "dfa-constrained") => #f)
      ;; Net gain strict boundary
      (check (ascent-short-circuit-net-gain? 11 5 5) => #t)
      (check (ascent-short-circuit-net-gain? 10 5 5) => #f)
      (check (ascent-short-circuit-net-gain? 9 5 5) => #f)
      ;; Clean think close and role boundary formatter
      (check (ascent-format-clean-think-close) => "</think>\n\n")
      (check (ascent-format-role-boundary-update 'raw-in-think "u") => #f)
      (let ((s-closed (ascent-format-role-boundary-update 'chatml-role-boundary "fact=1" #f))
            (s-open   (ascent-format-role-boundary-update 'chatml-role-boundary "fact=2" #t)))
        (check (string? s-closed) => #t)
        (check (string? s-open) => #t)
        (check (not (string=? s-closed s-open)) => #t))
      ;; Post-close echo token detection & answer sanitizer
      (check (ascent-think-post-close-echo-token? #f 42 42 "</think>") => #f)
      (check (ascent-think-post-close-echo-token? #t 42 42 "") => #t)
      (check (ascent-think-post-close-echo-token? #t 7 -1 "  \t</think>\n ") => #t)
      (check (ascent-think-post-close-echo-token? #t 7 42 "hello") => #f)
      (check (ascent-think-sanitize-post-close-answer "  </think> final </think> answer \n")
             => "final  answer")
      (check (fx-counter-ref *at-echo-tags-suppressed*) => 4))

    (test-case "certified-conformal-and-effect-dispatch"
      (reset-ascent-think-deduction-metrics!)
      (let ((sp (make-ascent-think-spec '((s p0 v)) '((p0 p1)) '((p1 bad)) '((s p1 v)))))
        ;; Certified wrapper: uncertified blocked, net-negative blocked, clean short-circuit, passthrough
        (check (ascent-think-verdict-action
                 (ascent-deduce-certified-think-state sp '() 'raw-prose 50 5 5))
               => 'uncertified-projection-blocked)
        (check (ascent-think-verdict-action
                 (ascent-deduce-certified-think-state sp '() 'dfa-constrained 10 5 5))
               => 'net-negative-short-circuit-blocked)
        (let ((v-ok (ascent-deduce-certified-think-state sp '() 'decision-head 20 5 5)))
          (check (ascent-think-verdict-action v-ok) => 'short-circuit-think)
          (check (ascent-think-verdict-conclusion-text v-ok) => "</think>\n\n"))
        (check (ascent-think-verdict-action
                 (ascent-deduce-certified-think-state sp '() 'tool-boundary 20 5 5 #f #f #f))
               => 'await-frontier-closed)
        ;; Conformal semiring wrapper: all guard branches
        (let-values (((va _ra) (ascent-deduce-conformal-think-state
                                 sp '() 'decision-head 30 5 5 audit-0ulp?: #t))
                     ((vu _ru) (ascent-deduce-conformal-think-state
                                 sp '() 'raw 30 5 5))
                     ((vf _rf) (ascent-deduce-conformal-think-state
                                 sp '() 'decision-head 30 5 5 frontier-closed?: #f))
                     ((vr _rr) (ascent-deduce-conformal-think-state
                                 sp '() 'decision-head 30 5 5
                                 tau-cert-milli: 50 completeness-witness?: #f omit-risk-milli: 400))
                     ((vn _rn) (ascent-deduce-conformal-think-state
                                 sp '() 'decision-head 10 5 5 tau-cert-milli: 900))
                     ((vs _rs) (ascent-deduce-conformal-think-state
                                 sp '() 'decision-head 30 5 5 tau-cert-milli: 900))
                     ((vc _rc) (ascent-deduce-conformal-think-state
                                 sp '((s bad x)) 'decision-head 30 5 5 rewinds-used: 1 max-rewinds: 2))
                     ((ve _re) (ascent-deduce-conformal-think-state
                                 sp '((s bad x)) 'decision-head 30 5 5 rewinds-used: 2 max-rewinds: 2)))
          (check (ascent-think-verdict-action va) => 'custody-audit-blocked)
          (check (ascent-think-verdict-action vu) => 'uncertified-projection-blocked)
          (check (ascent-think-verdict-action vf) => 'await-frontier-closed)
          (check (ascent-think-verdict-action vr) => 'conformal-risk-exceeded)
          (check (ascent-think-verdict-action vn) => 'net-negative-short-circuit-blocked)
          (check (ascent-think-verdict-action vs) => 'short-circuit-think)
          (check (ascent-think-verdict-action vc) => 'early-rewind-contradiction)
          (check (ascent-think-verdict-action ve) => 'rewind-budget-exhausted))
        ;; Effect dispatcher integration + reset + invalid input guard
        (let ((events '()))
          (set-ascent-think-effect-dispatcher!
            (lambda (tag payload default-thunk)
              (set! events (cons tag events))
              (default-thunk)))
          (ascent-think-step-with-effects! sp '() #f #t #f 0 3)
          (ascent-think-step-with-effects! sp '((s bad x)) #f #t #f 0 3)
          (ascent-think-step-with-effects! sp '() #f #f #f 0 3)
          (set-ascent-think-effect-dispatcher! #f)
          (check (reverse events) => '(ascent-subgoal-solved ascent-contradiction))
          (check (with-catch (lambda (_e) 'err)
                             (lambda () (set-ascent-think-effect-dispatcher! 123) 'ok))
                 => 'err))))))
