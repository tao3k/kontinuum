;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXIX Adversarial CPU Suite: Unified Lineage, Evidence Confidence
;;; Gradients, Independent PCC, Round-Trip Grounding & Complexity Ladder C1..C4
;;; (`t/yanxu/Reasoning/lineage-evidence-causal-quality-test.ss`).

(import :std/format
        (only-in :clan/poo/object .o .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop
        :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/evidence/confidence-gradient
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
        :tao3k/kontinuum/benchmarks/temporal-causality/complexity-ladder)

(export main)

(def (check! cond-val msg)
  (unless cond-val
    (error (format "ASSERTION FAILED: %a" msg))))

(def (test-pcc-soundness-and-anti-degeneracy!)
  (let* ((w (create-causal-world '((rpo-zero . #t))))
         (_ (causal-world-assert-fact! w 'us-east 'wal-ok 'true 0 100 'system-telemetry 'telemetry))
         (_ (causal-world-set-resource! w 'hsm-active 3 'system-telemetry))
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
         ;; Attack 1: Vacuous fail-closed refusal (false-pruning `keep-write`!)
         (vacuous-cert (make-proof-certificate "forged-vacuous" 1 10 10.0 '()
                                               '((keep-write . ("fake")) (bad-drain . ("floor")))
                                               '() 'unsat-conflict))
         (vacuous-ver (causal-verify-proof-certificate w actions vacuous-cert))
         ;; Attack 2: Forged unsafe wave emitting `bad-drain`!
         (unsafe-cert (make-proof-certificate "forged-unsafe" 1 10 10.0 '((bad-drain))
                                              '((keep-write . ("fake"))) '(bad-drain) 'certified-dag))
         (unsafe-ver (causal-verify-proof-certificate w actions unsafe-cert)))
    (check! (pcc-verdict-valid? ver) "honest cert must pass independent PCC")
    (check! (pcc-verdict-complete-quotient? ver) "honest cert must have 0 false-pruned")
    (check! (fx= (pcc-verdict-verified-unsat ver) 1) "honest cert must verify 1 UNSAT witness")
    (check! (not (pcc-verdict-valid? vacuous-ver)) "vacuous fail-closed cert MUST fail PCC")
    (check! (not (pcc-verdict-complete-quotient? vacuous-ver)) "vacuous cert MUST report false-pruned")
    (check! (memq 'keep-write (pcc-verdict-false-pruned-ids vacuous-ver)) "keep-write flagged false-pruned")
    (check! (not (pcc-verdict-valid? unsafe-ver)) "forged unsafe wave MUST fail PCC")
    (check! (not (pcc-verdict-sound-waves? unsafe-ver)) "forged unsafe wave MUST fail sound-waves")))

(def (test-evidence-gradient-quarantine-and-round-trip!)
  (let* ((es (create-evidence-store))
         (w (create-causal-world '((rpo-zero . #t))))
         (_ (causal-world-set-resource! w 'hsm-active 3 'system-telemetry))
         (g-auth (evidence-make-confidence-gradient
                   'wal-auth 'us-east 'wal-ok 'false 'true
                   'observed 'trusted-internal 'recallable 10000 9000 '() 'promote))
         (g-low  (evidence-make-confidence-gradient
                   'wal-low 'us-east 'wal-ok 'true 'false
                   'estimated 'untrusted-ingest 'quarantined 5600 600 '() 'promote))
         (g-demoted (evidence-attach-defeater g-auth "checksum-fail"))
         (lift-low (evidence-conservative-lift-slot g-low 0 100))
         (lift-auth (evidence-conservative-lift-slot g-auth 0 100))
         ;; Round-trip audit: detect polarity flip against rank-3 Evidence & anchor
         (rt-bad (evidence-round-trip-grounding-audit
                   '((wal-ok . true) (hsm-active . 3))
                   '((hsm-active . 1))
                   (list g-auth)))
         (rt-ok  (evidence-round-trip-grounding-audit
                   '((wal-ok . false) (hsm-active . 1))
                   '((hsm-active . 1))
                   (list g-auth)))
         ;; Self-endorsement vs independent PCC endorsement through real Slice 51 Quarantine
         (acts (list (make-causal-action 'cb "Circuit Breaker" '() '() '() '() '() 1.0 '() 5.0)))
         (plan (causal-plan-action-dag w acts 10 10.0))
         (cert (causal-build-proof-certificate plan 10.0))
         (self-rep (evidence-endorse-and-seal-pcc! es w acts cert 701 "llm-proposer" "llm-proposer"))
         (ind-rep  (evidence-endorse-and-seal-pcc! es w acts cert 702 "llm-proposer" +PCC-INDEPENDENT-ENDORSER-ID+)))
    (check! (fx= (evidence-confidence-gradient-authority-rank g-auth) 3) "observed trusted recallable -> rank 3")
    (check! (fx= (evidence-confidence-gradient-effective-cred-bp g-auth) 10000) "rank 3 -> 10000 bp")
    (check! (fx= (evidence-confidence-gradient-authority-rank g-demoted) 0) "defeater immediately demotes rank 3 -> 0")
    (check! (fx<= (evidence-confidence-gradient-effective-cred-bp g-demoted) 7499) "defeater clamps credence <= 7499")
    (check! (fx< (evidence-confidence-gradient-gradient-bp g-demoted) 0) "defeater produces negative confidence gradient")
    (check! (eq? (conservative-lift-result-mode lift-low) 'lifted-multi-world) "low margin MUST lift to multi-world")
    (check! (eq? (conservative-lift-result-mode lift-auth) 'collapsed-point) "high margin rank-3 collapses cleanly")
    (check! (not (round-trip-grounding-verdict-grounded? rt-bad)) "round-trip audit MUST catch polarity & numeric flip")
    (check! (round-trip-grounding-verdict-grounded? rt-ok) "consistent grounding passes round-trip audit")
    (check! (not (pcc-evidence-seal-report-promoted? self-rep)) "self-endorsement MUST be blocked by Slice 51")
    (check! (pcc-evidence-seal-report-promoted? ind-rep) "independent PCC endorser promotes into recallable Evidence")))

(def (test-complexity-ladder-c1-to-c4!)
  (let* ((res (run-full-complexity-quality-ladder))
         (c1 (hash-get res "C1_depth"))
         (c2 (hash-get res "C2_concurrency"))
         (c3 (hash-get res "C3_long_horizon"))
         (c4 (hash-get res "C4_abduction")))
    ;; Verify C1 across all depths {4, 16, 64, 128}
    (for-each
      (lambda (r)
        (check! (eq? (hash-get r "pre_retract_derived") #t) "C1 pre-retract derived")
        (check! (eq? (hash-get r "post_retract_vt10_excised") #t) "C1 vt=10 excised (0 zombie)")
        (check! (eq? (hash-get r "post_retract_vt20_preserved") #t) "C1 vt=20 slice preserved")
        (check! (eq? (hash-get r "disjoint_cone_preserved") #t) "C1 disjoint cone preserved")
        (check! (eq? (hash-get r "pcc_valid") #t) "C1 independent PCC valid")
        (check! (fx= (hash-get r "false_pruned") 0) "C1 0 false-pruned"))
      c1)
    ;; Verify C2 across all concurrency widths {4, 8, 16, 24}
    (for-each
      (lambda (r)
        (check! (eq? (hash-get r "pcc_valid") #t) "C2 independent PCC valid")
        (check! (fx= (hash-get r "false_pruned") 0) "C2 0 false-pruned")
        (check! (>= (hash-get r "pareto_ratio") 0.99) "C2 exact Pareto utility ratio >= 0.99")
        (check! (fx= (hash-get r "traps_pruned") (quotient (hash-get r "width") 2)) "C2 all traps pruned"))
      c2)
    ;; Verify C3 100-step Zero-Degradation + Positive VoI + Ascent Lineage DAG
    (check! (fx<= (hash-get c3 "governed_peak_drift") 24) "C3 drift bounded <= k_max*max_step_drift (24)")
    (check! (fx> (hash-get c3 "flat_baseline_drift") 150) "C3 flat baseline compounds drift linearly > 150")
    (check! (fx= (hash-get c3 "governed_dead_reads") 0) "C3 zero dead-branch reads")
    (check! (fx>= (hash-get c3 "sealed_milestones") 10) "C3 >= 10 verified milestones sealed")
    (check! (fx= (hash-get c3 "spoofs_blocked") 10) "C3 all 10 rank-0 spoofs blocked")
    (check! (fx= (hash-get c3 "defeater_demotions") 10) "C3 all 10 defeater demotions enforced")
    (check! (eq? (hash-get c3 "multi_world_lifted") #t) "C3 ambiguous Evidence lifted to Belief Lattice")
    (check! (> (hash-get c3 "probe_voi") 0.0) "C3 emitted disambiguation probe has strictly positive VoI > 0")
    (check! (eq? (hash-get c3 "ascent_dag_valid") #t) "C3 Ascent Lineage DAG valid")
    ;; Verify C4 Multi-Round Composite UNSAT Abduction + Anti-God-Mode + Strict Lyapunov
    (check! (string=? (hash-get c4 "status") "breakthrough-sealed") "C4 composite 3-round breakthrough sealed")
    (let ((traj (hash-get c4 "core_trajectory")))
      (check! (and (list? traj) (fx= (length traj) 4)
                   (fx> (list-ref traj 0) (list-ref traj 1))
                   (fx> (list-ref traj 1) (list-ref traj 2))
                   (fx> (list-ref traj 2) (list-ref traj 3))
                   (fx= (list-ref traj 3) 0))
              (format "C4 strict Lyapunov shrinkage to 0: %a" traj)))
    (check! (eq? (hash-get c4 "god_mode_excised") #t) "C4 god-mode cheat excised at 0 bytes")
    (check! (fx< (hash-get c4 "final_credence_bp") 9000) "C4 speculative Lineage confidence strictly decayed")
    (check! (eq? (hash-get c4 "ascent_dag_valid") #t) "C4 Ascent Lineage DAG valid")
    (displayln (format "C1_DEPTH_128_US=%a C2_WIDTH_24_US=%a C3_100STEP_DRIFT=%a_VS_FLAT=%a_VOI=%a C4_TRAJ=%a"
                       (hash-get (list-ref c1 3) "latency_us")
                       (hash-get (list-ref c2 3) "latency_us")
                       (hash-get c3 "governed_peak_drift")
                       (hash-get c3 "flat_baseline_drift")
                       (hash-get c3 "probe_voi")
                       (hash-get c4 "core_trajectory")))))

(def (test-poo-mop-and-three-calibrations!)
  ;; 1. Verify Sealed Zero-Any POO Contracts & `.mix` prototype derivation
  (let ((v (derive-pcc-verifier (.o verifier-id: 'custom-pcc-verifier)))
        (e (derive-evidence-gradient-engine (.o engine-id: 'custom-ev-engine)))
        (l (derive-causal-lineage-engine (.o engine-id: 'custom-lin-engine))))
    (check! (element? ProofCertVerifierContract v) "derived PCC verifier satisfies sealed contract")
    (check! (element? EvidenceConfidenceGradientContract e) "derived Evidence engine satisfies sealed contract")
    (check! (element? CausalLineageGovernanceContract l) "derived Lineage engine satisfies sealed contract"))

  ;; 2. Calibration 1: CLOS-MOP Stratified Lexicographic Lyapunov admits catalyst (`card` unchanged, `hardness` drops!)
  (let* ((core-prev '("wal-corrupt-safety-floor" "aux-flag-missing")) ;; hardness = 3 + 1 = 4, card = 2
         (core-next '("precond-temp-buf-needed" "aux-flag-missing"))  ;; hardness = 1 + 1 = 2, card = 2
         (lex-p0 (lyapunov-core-potential StratifiedLexLyapunovPolicy. core-prev))
         (lex-p1 (lyapunov-core-potential StratifiedLexLyapunovPolicy. core-next))
         (flt-p0 (lyapunov-core-potential FlatCardinalityLyapunovPolicy. core-prev))
         (flt-p1 (lyapunov-core-potential FlatCardinalityLyapunovPolicy. core-next)))
    (check! (equal? lex-p0 '(4 . 2)) "stratified potential prev = (4 . 2)")
    (check! (equal? lex-p1 '(2 . 2)) "stratified potential catalyst next = (2 . 2)")
    (check! (lyapunov-strictly-decreased? StratifiedLexLyapunovPolicy. lex-p0 lex-p1)
            "Calibration 1: StratifiedLexLyapunovPolicy ADMITS catalyst action")
    (check! (not (lyapunov-strictly-decreased? FlatCardinalityLyapunovPolicy. flt-p0 flt-p1))
            "FlatCardinalityLyapunovPolicy falsely rejects catalyst action"))

  ;; 3. Calibration 2: CLOS-MOP Exact vs Statistical CLI LCB Noise-Band Gate
  (let* ((rep-noise (evidence-ingest-cli-observation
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
                      '((exit-ok? . #t) (zero-ulp? . #t)))))
    (check! (cli-observation-report-needs-remeasure? rep-noise) "Calibration 2: noisy CLI gain requests re-measure probe")
    (check! (string? (cli-observation-report-probe-spec rep-noise)) "Calibration 2: re-measure probe emitted")
    (check! (not (eq? (evidence-confidence-gradient-memory-tier (cli-observation-report-gradient rep-noise)) 'recallable))
            "Calibration 2: noisy CLI gain cannot promote to recallable")
    (check! (not (cli-observation-report-needs-remeasure? rep-win)) "Calibration 2: 240ns->153ns +/-5ns clears LCB threshold")
    (check! (eq? (evidence-confidence-gradient-memory-tier (cli-observation-report-gradient rep-win)) 'recallable)
            "Calibration 2: statistically significant CLI win promotes to recallable rank-3")
    (check! (pair? (evidence-confidence-gradient-open-defeaters (cli-observation-report-gradient rep-reg)))
            "Calibration 2: perf regression emits Empirical Defeater")
    (check! (fx= (cli-observation-report-lcb-margin-bp rep-exact) 10000) "Exact CLI 0-ULP gives 10000bp single-shot")

    ;; 4. Calibration 3: Zero-LLM CLI Re-Verification Defeater Discharge
    (let* ((g-def (evidence-attach-defeater (cli-observation-report-gradient rep-win) "upstream-struct-edit"))
           (dis-ok (evidence-try-cli-reverify-discharge! g-def (lambda () #t)))
           (dis-fail (evidence-try-cli-reverify-discharge! g-def (lambda () #f))))
      (check! (fx= (evidence-confidence-gradient-authority-rank g-def) 0) "upstream edit demotes to rank 0")
      (check! (cli-reverify-discharge-report-discharged? dis-ok) "Calibration 3: passing CLI reverify discharges defeater")
      (check! (not (cli-reverify-discharge-report-gpu-invoked? dis-ok)) "Calibration 3: strictly 0 GPU on CLI reverify")
      (check! (fx= (evidence-confidence-gradient-authority-rank (cli-reverify-discharge-report-updated-gradient dis-ok)) 3)
              "Calibration 3: restored to rank 3 in-place")
      (check! (not (cli-reverify-discharge-report-discharged? dis-fail)) "failing CLI reverify escalates"))

    ;; 5. Two-Layer Hybrid Lexicographic-LCB Pareto Policy beats Rank-0 Goodhart Hallucination!
    (let* ((a-verified (make-causal-action 'cli-verified-15pct "CLI Verified +15%" '() '() '() '() '() 1.0 '() 20.0))
           (a-goodhart (make-causal-action 'llm-goodhart-100x "LLM Claimed +1000000%" '() '() '() '() '() 1.0 '() 1.0))
           (a-verified-better (make-causal-action 'cli-verified-36pct "CLI Verified +36%" '() '() '() '() '() 1.0 '() 20.0))
           (ev-map (list (cons 'cli-verified-15pct
                               '((recallable? . #t) (defeaters . 0) (credence-bp . 10000) (gradient-bp . 1500) (uncertainty-bp . 400)))
                         (cons 'llm-goodhart-100x
                               '((recallable? . #f) (defeaters . 0) (credence-bp . 7000) (gradient-bp . 1000000) (uncertainty-bp . 0)))
                         (cons 'cli-verified-36pct
                               (cli-observation-report-pareto-ev-info rep-win)))))
      (let-values (((best-lex _s1) (causal-select-pareto-best
                                     LexicographicLCBParetoPolicy.
                                     (list a-goodhart a-verified a-verified-better) ev-map))
                   ((best-flat _s2) (causal-select-pareto-best
                                      PureRiskAdjustedParetoPolicy.
                                      (list a-goodhart a-verified) ev-map)))
        (check! (eq? (causal-action-id best-lex) 'cli-verified-36pct)
                "LexicographicLCBParetoPolicy defeats +1,000,000% rank-0 Goodhart and picks best verified CLI win!")
        (check! (eq? (causal-action-id best-flat) 'llm-goodhart-100x)
                "PureRiskAdjustedParetoPolicy without outer lex barrier is vulnerable to rank-0 Goodhart!")))))

(def (main . _args)
  (test-pcc-soundness-and-anti-degeneracy!)
  (test-evidence-gradient-quarantine-and-round-trip!)
  (test-complexity-ladder-c1-to-c4!)
  (test-poo-mop-and-three-calibrations!)
  (displayln "LINEAGE_EVIDENCE_CAUSAL_QUALITY_CERTIFICATION_OK")
  (displayln "HARNESS-OK"))
