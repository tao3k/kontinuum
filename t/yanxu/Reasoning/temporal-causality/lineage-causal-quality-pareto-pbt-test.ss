;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure `Reasoning` Property-Based Test Suite for Independent PCC Verification,
;;; Evidence Confidence Gradients, CLOS-MOP Stratified Lexicographic Lyapunov,
;;; CLI LCB Noise-Band Gate & Anti-Goodhart Lexicographic-LCB Pareto Selection.

(import :std/test
        (only-in :clan/poo/object .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop
        :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier
        :tao3k/kontinuum/reasoning/evidence/confidence-gradient
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
        :tao3k/kontinuum/reasoning/lineage/long-horizon-coordinator
        :tao3k/kontinuum/reasoning/lineage/long-horizon-resumable-coordinator
        :tao3k/kontinuum/std/algorithms/long-horizon-lineage-ascent-evolution)

(export lineage-causal-quality-pareto-pbt-test)

(def lineage-causal-quality-pareto-pbt-test
  (test-suite "Lineage Evidence Causal Quality: Independent PCC, Confidence Gradients & Anti-Goodhart Pareto"

    (test-case "Independent PCC soundness, anti-vacuity false-prune rejection & forged unsafe wave rejection"
      (let* ((w (create-causal-world '((rpo-zero . #t))))
             (_1 (causal-world-assert-fact! w 'us-east 'wal-ok 'true 0 100 'system-telemetry 'telemetry))
             (_2 (causal-world-set-resource! w 'hsm-active 3 'system-telemetry))
             (a-good (make-causal-action 'keep-write "Safe Write" '() '()
                                         '((fact= us-east wal-ok true) (resource>= hsm-active 2))
                                         '() '((hsm-active . 2)) 2.0 '() 5.0))
             (a-bad  (make-causal-action 'bad-drain "Unsafe Drain" '() '()
                                         '((resource>= hsm-active 2))
                                         '((hsm-active . -2)) '((hsm-active . 2)) 2.0 '() 1.0))
             (actions (list a-good a-bad))
             (plan (causal-plan-action-dag w actions 10 10.0))
             (cert (causal-build-proof-certificate plan 10.0))
             (ver  (causal-verify-proof-certificate w actions cert))
             (vacuous-cert (make-proof-certificate "forged-vacuous" 1 10 10.0 '()
                                                   '((keep-write . ("fake")) (bad-drain . ("floor")))
                                                   '() 'unsat-conflict))
             (vacuous-ver (causal-verify-proof-certificate w actions vacuous-cert))
             (unsafe-cert (make-proof-certificate "forged-unsafe" 1 10 10.0 '((bad-drain))
                                                  '((keep-write . ("fake"))) '(bad-drain) 'certified-dag))
             (unsafe-ver (causal-verify-proof-certificate w actions unsafe-cert)))
        (check (pcc-verdict-valid? ver) => #t)
        (check (pcc-verdict-complete-quotient? ver) => #t)
        (check (pcc-verdict-verified-unsat ver) => 1)
        (check (pcc-verdict-valid? vacuous-ver) => #f)
        (check (pcc-verdict-complete-quotient? vacuous-ver) => #f)
        (check (and (memq 'keep-write (pcc-verdict-false-pruned-ids vacuous-ver)) #t) => #t)
        (check (pcc-verdict-valid? unsafe-ver) => #f)
        (check (pcc-verdict-sound-waves? unsafe-ver) => #f))
      ;; PCC `resource=` precondition & `assert` effect replay across a 2-wave certified DAG
      (let* ((w2 (create-causal-world '((rpo-zero . #t))))
             (_r (causal-world-set-resource! w2 'hsm-active 3 'system-telemetry))
             (a-w1 (make-causal-action 'assert-gate "Assert Gate" '() '()
                                       '((resource= hsm-active 3))
                                       '() '((hsm-active . 2)) 1.0
                                       '((assert us-east pcc-flag ok)) 1.0))
             (a-w2 (make-causal-action 'use-gate "Use Gate" '(assert-gate) '()
                                       '((fact= us-east pcc-flag ok))
                                       '() '((hsm-active . 2)) 1.0 '() 1.0))
             (a-eq-bad (make-causal-action 'bad-eq "Bad Eq" '() '()
                                           '((resource= hsm-active 99))
                                           '() '() 1.0 '() 1.0))
             (acts2 (list a-w1 a-w2 a-eq-bad))
             (cert2 (make-proof-certificate "eq-assert-cert" 1 10 10.0
                                            '((assert-gate) (use-gate))
                                            '((bad-eq . ("resource=-unsat")))
                                            '(assert-gate use-gate) 'certified-dag))
             (ver2 (causal-verify-proof-certificate w2 acts2 cert2)))
        (check (pcc-verdict-valid? ver2) => #t)
        (check (pcc-verdict-sound-waves? ver2) => #t)
        (check (pcc-verdict-complete-quotient? ver2) => #t)))

    (test-case "Confidence gradient rank-3/defeater demotion, conservative lift, round-trip & CLI LCB gates"
      (let* ((g-auth (evidence-make-confidence-gradient
                       'wal-auth 'us-east 'wal-ok 'false 'true
                       'observed 'trusted-internal 'recallable 10000 9000 '() 'promote))
             (g-low  (evidence-make-confidence-gradient
                       'wal-low 'us-east 'wal-ok 'true 'false
                       'estimated 'untrusted-ingest 'quarantined 5600 600 '() 'promote))
             (g-demoted (evidence-attach-defeater g-auth "checksum-fail"))
             (lift-low (evidence-conservative-lift-slot g-low 0 100))
             (lift-auth (evidence-conservative-lift-slot g-auth 0 100))
             (rt-bad (evidence-round-trip-grounding-audit
                       '((wal-ok . true) (hsm-active . 3)) '((hsm-active . 1)) (list g-auth)))
             (rt-ok  (evidence-round-trip-grounding-audit
                       '((wal-ok . false) (hsm-active . 1)) '((hsm-active . 1)) (list g-auth)))
             (rep-noise (evidence-ingest-cli-observation
                          StatisticalPerfEvidence. 'tile-opt-noisy 'kernel 'speedup
                          '((exit-ok? . #t) (zero-ulp? . #t) (baseline-ns . 240.0) (cand-ns . 220.0) (half-ci-ns . 20.0))))
             (rep-win   (evidence-ingest-cli-observation
                          StatisticalPerfEvidence. 'tile-opt-win 'kernel 'speedup
                          '((exit-ok? . #t) (zero-ulp? . #t) (baseline-ns . 240.0) (cand-ns . 153.0) (half-ci-ns . 5.0))))
             (rep-reg   (evidence-ingest-cli-observation
                          StatisticalPerfEvidence. 'tile-opt-reg 'kernel 'speedup
                          '((exit-ok? . #t) (zero-ulp? . #t) (baseline-ns . 240.0) (cand-ns . 276.0) (half-ci-ns . 4.0))))
             (rep-exact (evidence-ingest-cli-observation
                          ExactEmpiricalEvidence. 'cbmc-proof 'kernel 'ulp-exact
                          '((exit-ok? . #t) (zero-ulp? . #t))))
             (g-def (evidence-attach-defeater (cli-observation-report-gradient rep-win) "upstream-struct-edit"))
             (dis-ok (evidence-try-cli-reverify-discharge! g-def (lambda () #t)))
             (dis-fail (evidence-try-cli-reverify-discharge! g-def (lambda () #f))))
        (check (evidence-confidence-gradient-authority-rank g-auth) => 3)
        (check (evidence-confidence-gradient-effective-cred-bp g-auth) => 10000)
        (check (evidence-confidence-gradient-authority-rank g-demoted) => 0)
        (check (<= (evidence-confidence-gradient-effective-cred-bp g-demoted) 7499) => #t)
        (check (< (evidence-confidence-gradient-gradient-bp g-demoted) 0) => #t)
        (check (conservative-lift-result-mode lift-low) => 'lifted-multi-world)
        (check (conservative-lift-result-mode lift-auth) => 'collapsed-point)
        (check (round-trip-grounding-verdict-grounded? rt-bad) => #f)
        (check (round-trip-grounding-verdict-grounded? rt-ok) => #t)
        (check (cli-observation-report-needs-remeasure? rep-noise) => #t)
        (check (cli-observation-report-needs-remeasure? rep-win) => #f)
        (check (evidence-confidence-gradient-memory-tier (cli-observation-report-gradient rep-win)) => 'recallable)
        (check (pair? (evidence-confidence-gradient-open-defeaters (cli-observation-report-gradient rep-reg))) => #t)
        (check (cli-observation-report-lcb-margin-bp rep-exact) => 10000)
        (check (cli-reverify-discharge-report-discharged? dis-ok) => #t)
        (check (cli-reverify-discharge-report-gpu-invoked? dis-ok) => #f)
        (check (evidence-confidence-gradient-authority-rank (cli-reverify-discharge-report-updated-gradient dis-ok)) => 3)
        (check (cli-reverify-discharge-report-discharged? dis-fail) => #f)
        ;; Rank < 3 promote cap (`fxmin clamped 9500`) & NeuralHypothesis uncertainty (`fxmax 0 (10000 - margin)`)
        (check (evidence-gradient-effective-credence-bp 2 8000 '() 'promote) => 8000)
        (check (evidence-gradient-effective-credence-bp 2 9900 '() 'promote) => 9500)
        (check (evidence-modality-uncertainty-bp NeuralHypothesisEvidence. '((margin-bp . 3000))) => 7000)
        (check (evidence-modality-uncertainty-bp NeuralHypothesisEvidence. '((margin-bp . 12000))) => 0)))

    (test-case "Sealed POO contracts, Stratified Lex Lyapunov & Anti-Goodhart Lexicographic-LCB Pareto"
      (let* ((v (derive-pcc-verifier (.o verifier-id: 'custom-pcc-verifier)))
             (e (derive-evidence-gradient-engine (.o engine-id: 'custom-ev-engine)))
             (l (derive-causal-lineage-engine (.o engine-id: 'custom-lin-engine)))
             (core-prev '("wal-corrupt-safety-floor" "aux-flag-missing"))
             (core-next '("precond-temp-buf-needed" "aux-flag-missing"))
             (lex-p0 (lyapunov-core-potential StratifiedLexLyapunovPolicy. core-prev))
             (lex-p1 (lyapunov-core-potential StratifiedLexLyapunovPolicy. core-next))
             (flt-p0 (lyapunov-core-potential FlatCardinalityLyapunovPolicy. core-prev))
             (flt-p1 (lyapunov-core-potential FlatCardinalityLyapunovPolicy. core-next))
             (a-verified (make-causal-action 'cli-verified-15pct "CLI Verified +15%" '() '() '() '() '() 1.0 '() 20.0))
             (a-goodhart (make-causal-action 'llm-goodhart-100x "LLM Claimed +1000000%" '() '() '() '() '() 1.0 '() 1.0))
             (a-verified-better (make-causal-action 'cli-verified-36pct "CLI Verified +36%" '() '() '() '() '() 1.0 '() 20.0))
             (ev-map (list (cons 'cli-verified-15pct
                                 '((recallable? . #t) (defeaters . 0) (credence-bp . 10000) (gradient-bp . 1500) (uncertainty-bp . 400)))
                           (cons 'llm-goodhart-100x
                                 '((recallable? . #f) (defeaters . 0) (credence-bp . 7000) (gradient-bp . 1000000) (uncertainty-bp . 0)))
                           (cons 'cli-verified-36pct
                                 '((recallable? . #t) (defeaters . 0) (credence-bp . 10000) (gradient-bp . 3600) (uncertainty-bp . 200))))))
        (check (element? ProofCertVerifierContract v) => #t)
        (check (element? EvidenceConfidenceGradientContract e) => #t)
        (check (element? CausalLineageGovernanceContract l) => #t)
        (check lex-p0 => '(4 . 2))
        (check lex-p1 => '(2 . 2))
        (check (lyapunov-strictly-decreased? StratifiedLexLyapunovPolicy. lex-p0 lex-p1) => #t)
        (check (lyapunov-strictly-decreased? FlatCardinalityLyapunovPolicy. flt-p0 flt-p1) => #f)
        (let-values (((best-lex _s1) (causal-select-pareto-best
                                       LexicographicLCBParetoPolicy.
                                       (list a-goodhart a-verified a-verified-better) ev-map))
                     ((best-flat _s2) (causal-select-pareto-best
                                        PureRiskAdjustedParetoPolicy.
                                        (list a-goodhart a-verified) ev-map)))
          (check (causal-action-id best-lex) => 'cli-verified-36pct)
          (check (causal-action-id best-flat) => 'llm-goodhart-100x))
        ;; LCB scalar strictly honors credence-bp <= 10000 (not saturated to 10000 by fxmin->fxmax)
        (let* ((a-c50 (make-causal-action 'cand-cred-50 "Cred 50" '() '() '() '() '() 1.0 '() 10.0))
               (a-c90 (make-causal-action 'cand-cred-90 "Cred 90" '() '() '() '() '() 1.0 '() 10.0))
               (c-ev  (list (cons 'cand-cred-50
                                  '((recallable? . #t) (defeaters . 0) (credence-bp . 5000) (gradient-bp . 0) (uncertainty-bp . 0)))
                            (cons 'cand-cred-90
                                  '((recallable? . #t) (defeaters . 0) (credence-bp . 9000) (gradient-bp . 0) (uncertainty-bp . 0))))))
          (let-values (((best-c s-best) (causal-select-pareto-best
                                          LexicographicLCBParetoPolicy. (list a-c50 a-c90) c-ev)))
            (check (causal-action-id best-c) => 'cand-cred-90)
            (check (< (cdr s-best) 85.0) => #t)))
        ;; Orthogonal VoI Sandbox Probe breaks safe-mediocrity lock-in via positive uncertainty-bp bonus
        (let* ((a-novel (make-causal-action 'novel-uncertain "Novel Uncertain" '() '() '() '() '() 1.0 '() 20.0))
               (voi-ev (list (cons 'cli-verified-15pct
                                   '((recallable? . #t) (defeaters . 0) (credence-bp . 10000) (gradient-bp . 1500) (uncertainty-bp . 400)))
                             (cons 'novel-uncertain
                                   '((recallable? . #f) (defeaters . 0) (credence-bp . 6000) (gradient-bp . 1000) (uncertainty-bp . 6000) (probe-cost . 1.0))))))
          (let-values (((probe-pick best-voi _ucb)
                        (causal-select-voi-sandbox-probe
                          LexicographicLCBParetoPolicy. (list a-verified a-novel) voi-ev 1.0)))
            (check (and (causal-action? probe-pick) (eq? (causal-action-id probe-pick) 'novel-uncertain)) => #t)
            (check (> best-voi 0.0) => #t)))))

    (test-case "Lineage 60-bit proposal fingerprint & governed multi-round Lyapunov abduction"
      (let* ((p1 (make-abduced-proposal 'promote-witness-hsm "Promote HSM" #t #t '() '((hsm-active . 1)) '((hsm-active . 2)) 2.0 #f))
             (p2 (make-abduced-proposal 'other-alt-proposal "Alt" #t #t '() '((hsm-active . 1)) '((hsm-active . 2)) 2.0 #f))
             (fp1 (causal-lineage-proposal-fingerprint p1 '("resource-floor:hsm-active")))
             (fp2 (causal-lineage-proposal-fingerprint p2 '("resource-floor:hsm-active")))
             (sess (create-causal-lineage-session 8 3))
             (w (create-causal-world '((rpo-zero . #t))))
             (_1 (causal-world-set-resource! w 'hsm-active 1 'system-telemetry))
             (acts (list (make-causal-action 'safe-write "Safe Write" '() '()
                                             '((resource>= hsm-active 2)) '() '((hsm-active . 2)) 2.0 '() 5.0)))
             (rep (causal-lineage-governed-abduction!
                    sess w acts 10
                    (lambda (_r _cw _core) p1)
                    (make-default-physical-abduction-budget)
                    2 10.0 StratifiedLexLyapunovPolicy.)))
        (check (not (fx= fp1 fp2)) => #t)
        (check (lineage-governed-abduction-report-status rep) => 'breakthrough-sealed)
        (check (lineage-governed-abduction-report-rounds-used rep) => 1)
        ;; Lineage DAG root parent (`par < 0 -> "root"`) & positive fact-bit bitmask (`fxmax 0 fact-bit`)
        (let ((sess2 (create-causal-lineage-session 8 3)))
          (causal-lineage-step-and-seal! sess2 1 3 #f)
          (let* ((dag-v (causal-lineage-verify-dag sess2 0))
                 (mask  (ascent-fixpoint-known-mask
                          (lh-coord-ascent (lh-rt-base (causal-lineage-session-runtime sess2))))))
            (check (cdr (assq 'valid? dag-v)) => #t)
            (check (fxand mask 8) => 8)
            (check (fxand mask 1) => 0)))))))
