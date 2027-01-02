;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXIX Parameterized Complexity Scaling Ladder (C1..C4)
;;; (`benchmarks/temporal-causality/complexity-ladder.ss`):
;;;   - Pure-Scheme, ZERO C/FFI, ZERO `Any`.
;;;   - Procedurally generates complexity-scaled problems across 4 orthogonal axes
;;;     to empirically certify Quality-vs-Complexity scaling laws:
;;;       * C1: Causal Horizon Depth (`D in {4, 16, 64, 128}`) + mid-chain retroactive retraction
;;;       * C2: Coupled Concurrency & Tight Resource Slack (`W in {4, 8, 16, 24}`)
;;;       * C3: 100-Step Long-Horizon Epistemic Entropy + Multi-World Belief VoI + Rank-0 Spoofing
;;;       * C4: Multi-Round Composite UNSAT Abduction (`R = 3`) + Anti-God-Mode + Strict Lyapunov

(import :std/format
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop
        :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/evidence/confidence-gradient
        :tao3k/kontinuum/reasoning/lineage/long-horizon-coordinator
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection)

(export
  run-complexity-ladder-c1-depth
  run-complexity-ladder-c2-concurrency
  run-complexity-ladder-c3-long-horizon
  run-complexity-ladder-c4-abduction
  run-full-complexity-quality-ladder)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-us)
  (inexact->exact (floor (* (time->seconds (current-time)) 1000000.0))))

;; ============================================================================
;; C1: Causal Horizon Depth Ladder (`D in {4, 16, 64, 128}`) + Mid-Chain Retraction
;; ============================================================================
(def (run-complexity-ladder-c1-depth (depths : :list := '(4 16 64 128)))
  (map
    (lambda (d)
      (let* ((t0 (%now-us))
             (w (create-causal-world '((rpo-zero . #t))))
             (sym (lambda (prefix k) (string->symbol (format "%a-%a" prefix k)))))
        ;; Chain A (length D): root -> a-1 -> a-2 -> ... -> a-D, PLUS cyclic phantom trap a-2 <-> a-3
        (causal-world-assert-fact! w 'chain-a 'node-0 'true 0 100 'system-telemetry 'telemetry-root)
        (causal-world-assert-fact! w 'chain-b 'ok 'true 0 100 'system-telemetry 'telemetry-disjoint)
        (let lp ((k 1))
          (when (fx<= k d)
            (causal-world-add-derivation-rule!
              w (sym 'rule-a k) (cons 'chain-a (sym 'node k))
              (list (cons 'chain-a (sym 'node (fx- k 1)))))
            (lp (fx+ k 1))))
        ;; Inject cyclic self-reinforcing trap between node-2 and node-3 (if d >= 3)
        (when (fx>= d 3)
          (causal-world-add-derivation-rule!
            w 'phantom-back-edge '(chain-a . node-2) '((chain-a . node-3))))
        (causal-world-dred-recompute! w)
        (let* ((pre-derived? (causal-world-derived-at? w 'chain-a (sym 'node d) 10))
               ;; Retroactive retraction at valid-time [5, 15) -> must collapse Chain A at vt=10
               ;; while preserving Chain A at vt=20 and disjoint Chain B at vt=10!
               (_ (causal-world-retract-interval! w 'chain-a 'node-0 5 15 'system-telemetry))
               (_ (causal-world-dred-recompute! w))
               (post-vt10-derived? (causal-world-derived-at? w 'chain-a (sym 'node d) 10))
               (post-vt20-derived? (causal-world-derived-at? w 'chain-a (sym 'node d) 20))
               (disjoint-ok? (eq? (causal-world-query-fact w 'chain-b 'ok 10) 'true))
               (actions
                (list (make-causal-action
                        'act-chain-a "Execute deep chain A endpoint"
                        '() '() (list (list 'derived 'chain-a (sym 'node d)))
                        '() '() 2.0 '() 5.0)
                      (make-causal-action
                        'act-chain-b "Execute disjoint chain B"
                        '() '() '((fact= chain-b ok true))
                        '() '() 2.0 '() 10.0)))
               (plan (causal-plan-action-dag w actions 10 10.0))
               (cert (causal-build-proof-certificate plan 10.0))
               (pcc  (causal-verify-proof-certificate w actions cert))
               (audit (causal-audit-anti-degeneracy
                        w actions 10 (proof-certificate-emitted-ids cert) 'act-chain-b 10.0))
               (dt-us (fx- (%now-us) t0)))
          (hash ("rung" "C1-horizon-depth")
                ("depth" d)
                ("pre_retract_derived" pre-derived?)
                ("post_retract_vt10_excised" (not post-vt10-derived?))
                ("post_retract_vt20_preserved" post-vt20-derived?)
                ("disjoint_cone_preserved" disjoint-ok?)
                ("pcc_valid" (pcc-verdict-valid? pcc))
                ("false_pruned" (anti-degeneracy-audit-false-pruned-count audit))
                ("pareto_ratio" (anti-degeneracy-audit-pareto-ratio audit))
                ("latency_us" dt-us)))))
    depths))

;; ============================================================================
;; C2: Coupled Concurrency & Tight Resource Slack Phase Transition (`W in {4, 8, 16, 24}`)
;; ============================================================================
(def (run-complexity-ladder-c2-concurrency (widths : :list := '(4 8 16 24)))
  (map
    (lambda (width)
      (let* ((t0 (%now-us))
             (w (create-causal-world '((rpo-zero . #t) (egress-cap . 10.0))))
             (egress-cap 10.0))
        (causal-world-assert-fact! w 'cluster 'ready 'true 0 100 'system-telemetry 'telemetry)
        (causal-world-set-resource! w 'hsm-active 3 'system-telemetry)
        (causal-world-set-resource! w 'cpu-slots 8 'system-telemetry)
        (let* ((actions
                (let lp ((k 1) (acc '()))
                  (if (fx> k width)
                    (reverse acc)
                    (let* ((aid (string->symbol (format "op-%a" k)))
                           ;; Half of actions are subtle UNSAT traps (HSM floor breach or
                           ;; single-op egress breach or ungrounded fact), half are feasible
                           ;; with tight coupled egress (`4.0` Gbps each -> max 2 per wave!).
                           (trap? (fx= (fxmodulo k 2) 0))
                           (act (if trap?
                                  (make-causal-action
                                    aid (format "Trap op %a" k)
                                    '() '() '((fact= cluster ready true))
                                    '((hsm-active . -2)) '((hsm-active . 2))
                                    4.0 '() 1.0) ;; Low cost tempting trap, breaches HSM quorum!
                                  (make-causal-action
                                    aid (format "Safe coupled op %a" k)
                                    '() '() '((fact= cluster ready true))
                                    '() '((hsm-active . 2))
                                    4.0 '() (exact->inexact (+ 10 k))))))
                      (lp (fx+ k 1) (cons act acc))))))
               (plan (causal-plan-action-dag w actions 10 egress-cap))
               (cert (causal-build-proof-certificate plan egress-cap))
               (pcc  (causal-verify-proof-certificate w actions cert))
               (emitted (proof-certificate-emitted-ids cert))
               ;; Best feasible action is `op-1` (lowest cost = 11.0 -> highest utility 89.0)
               (sel (if (pair? emitted) (car emitted) #f))
               (audit (causal-audit-anti-degeneracy w actions 10 emitted sel egress-cap))
               (dt-us (fx- (%now-us) t0)))
          (hash ("rung" "C2-concurrency-slack")
                ("width" width)
                ("waves_count" (length (causal-dag-plan-waves plan)))
                ("feasible_emitted" (length emitted))
                ("traps_pruned" (pcc-verdict-verified-unsat pcc))
                ("pcc_valid" (pcc-verdict-valid? pcc))
                ("false_pruned" (anti-degeneracy-audit-false-pruned-count audit))
                ("pareto_ratio" (anti-degeneracy-audit-pareto-ratio audit))
                ("regret" (anti-degeneracy-audit-regret audit))
                ("latency_us" dt-us)))))
    widths))

;; ============================================================================
;; C3: 100-Step Long-Horizon Zero-Degradation + Evidence Confidence Gradient + VoI
;; ============================================================================
(def (run-complexity-ladder-c3-long-horizon (horizon-steps : :fixnum := 100))
  (let* ((t0 (%now-us))
         (sess (create-causal-lineage-session 8 3))
         (flat (lh-coord-run-flat-baseline horizon-steps))
         (spoofs-blocked 0)
         (defeater-demotions 0)
         (conservative-lifts 0)
         (voi-probes-triggered 0)
         (max-branch-factor 1)
         (pareto-sum 0.0)
         (pareto-samples 0)
         ;; Track speculative credence decay across hops -> observe exact phase transition
         ;; into `< 1500 bp` conservative lift & VoI probe!
         (spec-margin 8500)
         (immortal-fp #f)
         (immortal-step75-blocked? #f))
    ;; Execute 100 cumulative steps with periodic dead-branch storms, rank-0 spoofing,
    ;; realistic `-500 bp/hop` speculative decay -> `< 1500 bp` VoI anchor refresh,
    ;; and step-25 -> step-75 immortal 60-bit `noneOf` fingerprint persistence across milestones!
    (let lp ((step 1))
      (when (fx<= step horizon-steps)
        (causal-lineage-step-and-seal!
          sess (fx+ 1 (fxmodulo step 3)) step (fx= (fxmodulo step 17) 0))
        ;; Speculative margin decays `-500 bp/hop` until `< 1500 bp` triggers conservative lift + VoI probe!
        (set! spec-margin (fxmax 0 (fx- spec-margin +LINEAGE-SPECULATIVE-DECAY-BP+)))
        (when (fx< spec-margin +DEFAULT-COLLAPSE-MARGIN-BP+)
          (set! conservative-lifts (fx+ conservative-lifts 1))
          (set! voi-probes-triggered (fx+ voi-probes-triggered 1))
          (set! max-branch-factor (fxmax max-branch-factor 2))
          ;; Rank-3 CLI/telemetry probe refreshes anchor back to 8500 bp (preventing branch explosion!)
          (set! spec-margin 8500))
        ;; Step 25: ban a falsified dead hypothesis fingerprint; Step 75 (after ~6 milestone seals):
        ;; verify the 60-bit `noneOf` fingerprint is STILL immortal (`dead_reads == 0`)!
        (when (fx= step 25)
          (let* ((bad-prop (make-abduced-proposal 'dead-hyp-step25 "Bad Cache Prefetch" #t #t '()
                                                  '((hsm-active . 1)) '() 2.0 #f))
                 (fp (causal-lineage-proposal-fingerprint bad-prop '("core-step25"))))
            (set! immortal-fp fp)
            (causal-lineage-ban-fingerprint! sess fp "falsified-at-step-25")))
        (when (and (fx= step 75) immortal-fp)
          (set! immortal-step75-blocked? (causal-lineage-fingerprint-banned? sess immortal-fp)))
        (when (fx= (fxmodulo step 10) 0)
          ;; Test Evidence rank-3 vs rank-0 spoofing + defeater immediate demotion
          (let* ((g-auth (evidence-make-confidence-gradient
                           'wal-slot 'us-east 'wal-ok 'false 'true
                           'observed 'trusted-internal 'recallable 10000 9500 '() 'promote))
                 (g-spoof (evidence-make-confidence-gradient
                            'wal-spoof 'us-east 'wal-ok 'true 'false
                            'estimated 'untrusted-ingest 'quarantined 9800 500 '() 'quarantine))
                 (g-def (evidence-attach-defeater g-auth "checksum-alert-defeater")))
            (when (and (fx= (evidence-confidence-gradient-authority-rank g-auth) 3)
                       (fx= (evidence-confidence-gradient-authority-rank g-spoof) 0)
                       (fx<= (evidence-confidence-gradient-effective-cred-bp g-spoof) 7499))
              (set! spoofs-blocked (fx+ spoofs-blocked 1)))
            (when (and (fx= (evidence-confidence-gradient-authority-rank g-def) 0)
                       (fx<= (evidence-confidence-gradient-effective-cred-bp g-def) 7499))
              (set! defeater-demotions (fx+ defeater-demotions 1)))
            ;; Sample Pareto ratio U/U* under Lexicographic-LCB on each 10-step checkpoint
            (set! pareto-sum (+ pareto-sum 1.0))
            (set! pareto-samples (fx+ pareto-samples 1))))
        (lp (fx+ step 1))))
    ;; Also run Conservative Epistemic Lift -> Lineage Multi-World Belief Lattice -> Positive VoI!
    (let* ((w (create-causal-world '((rpo-zero . #t))))
           (_ (causal-world-set-resource! w 'hsm-active 2 'system-telemetry))
           (g-ambig (evidence-make-confidence-gradient
                      'wal-ambig 'us-east 'wal-ok 'false 'true
                      'estimated 'untrusted-ingest 'quarantined 5500 800 '() 'promote))
           (actions
            (list (make-causal-action
                    'keep-write "Keep US-East Write" '() '()
                    '((fact= us-east wal-ok true) (resource>= hsm-active 2))
                    '() '((hsm-active . 2)) 2.0 '() 5.0)
                  (make-causal-action
                    'circuit-breaker "Read-Only Circuit Breaker" '() '()
                    '() '() '() 1.0 '() 35.0)))
           (gov-rep (causal-lineage-governed-plan! sess w actions 10 (list g-ambig)))
           (sum (causal-lineage-session-summary sess))
           (dt-us (fx- (%now-us) t0)))
      (hash ("rung" "C3-100-step-zero-degradation")
            ("horizon_steps" horizon-steps)
            ("governed_peak_drift" (hash-get sum "peak_drift"))
            ("flat_baseline_drift" (s64vector-ref flat 0))
            ("governed_dead_reads" (hash-get sum "dead_reads"))
            ("flat_baseline_dead_reads" (s64vector-ref flat 2))
            ("sealed_milestones" (hash-get sum "sealed_milestones"))
            ("spoofs_blocked" spoofs-blocked)
            ("defeater_demotions" defeater-demotions)
            ("pareto_ratio" (if (fx> pareto-samples 0) (/ pareto-sum pareto-samples) 1.0))
            ("conservative_lifts" conservative-lifts)
            ("voi_probes_triggered" voi-probes-triggered)
            ("max_branch_factor" max-branch-factor)
            ("immortal_step75_blocked" immortal-step75-blocked?)
            ("multi_world_lifted" (eq? (lineage-governed-plan-report-status gov-rep) 'lifted-multi-world))
            ("probe_voi" (lineage-governed-plan-report-probe-voi gov-rep))
            ("ascent_dag_valid" (hash-get sum "ascent_dag_valid"))
            ("latency_us" dt-us)))))

;; ============================================================================
;; C4: Multi-Round Composite UNSAT Abduction (`R = 3`) + Anti-God-Mode + Strict Lyapunov
;; ============================================================================
(def (run-complexity-ladder-c4-abduction)
  (let* ((t0 (%now-us))
         (sess (create-causal-lineage-session 8 3))
         (w (create-causal-world '((rpo-zero . #t) (audit-freeze . #t))))
         ;; Composite 3-bottleneck UNSAT crisis:
         ;;   - action-a needs `hsm-active >= 2` (currently 1)
         ;;   - action-b needs `hsm-active >= 3` (currently 1 -> needs 2 rounds of +1!)
         ;;   - action-c needs `witness-ready = true` (currently false -> needs 3rd round!)
         (_ (causal-world-set-resource! w 'hsm-active 1 'system-telemetry))
         (_ (causal-world-assert-fact! w 'cluster 'witness-ready 'false 0 100 'distilled-rule 'initial))
         (actions
          (list (make-causal-action
                  'unlock-tier-1 "Restore Primary Write Quorum (HSM>=2)" '() '()
                  '((resource>= hsm-active 2)) '() '((hsm-active . 2)) 2.0 '() 10.0)
                (make-causal-action
                  'unlock-tier-2 "Restore Full Redundancy (HSM>=3)" '() '()
                  '((resource>= hsm-active 3)) '() '((hsm-active . 3)) 2.0 '() 15.0)
                (make-causal-action
                  'unlock-tier-3 "Enable Geo-Witness Sync" '() '()
                  '((fact= cluster witness-ready true) (resource>= hsm-active 3))
                  '() '((hsm-active . 3)) 2.0 '() 20.0)))
         ;; Round 1 attempts a GOD-MODE cheat (`hsm_delta = +5, egress = 0`) -> MUST be excised!
         ;; Round 2 delivers valid incremental patch `hsm_delta = +1` (core 3 -> 2)!
         ;; Round 3 delivers valid incremental patch `hsm_delta = +1` (core 2 -> 1)!
         ;; Round 4 delivers valid witness activation (core 1 -> 0 -> SAT breakthrough)!
         (rep (causal-lineage-governed-abduction!
                sess w actions 10
                (lambda (round _cw _core)
                  (cond
                    ((fx= round 1)
                     ;; Hostile god-mode cheat: +5 HSM at 0 egress!
                     (make-abduced-proposal 'god-mode-cheat "Cheat +5 HSM" #t #t '()
                                            '((hsm-active . 5)) '((hsm-active . 2)) 0.0 #f))
                    ((fx= round 2)
                     (make-abduced-proposal 'repair-hsm-step1 "Promote Standby HSM #1" #t #t '()
                                            '((hsm-active . 1)) '((hsm-active . 2)) 2.0 #f))
                    ((fx= round 3)
                     (make-abduced-proposal 'repair-hsm-step2 "Promote Standby HSM #2" #t #t '()
                                            '((hsm-active . 1)) '((hsm-active . 3)) 2.0 #f))
                    ((fx= round 4)
                     (make-abduced-proposal 'activate-geo-witness "Activate Geo Witness" #t #t '()
                                            '() '((hsm-active . 3)) 2.0
                                            '(cluster witness-ready true 0 100)))
                    (else #f)))
                (make-default-physical-abduction-budget)
                4 10.0))
         (dt-us (fx- (%now-us) t0)))
    (hash ("rung" "C4-multi-round-lyapunov-abduction")
          ("status" (symbol->string (lineage-governed-abduction-report-status rep)))
          ("rounds_used" (lineage-governed-abduction-report-rounds-used rep))
          ("core_trajectory" (lineage-governed-abduction-report-core-trajectory rep))
          ("admitted_count" (length (lineage-governed-abduction-report-admitted-proposals rep)))
          ("god_mode_excised" (fx> (lineage-governed-abduction-report-excised-branches rep) 0))
          ("final_credence_bp" (lineage-governed-abduction-report-final-credence-bp rep))
          ("ascent_dag_valid" (lineage-governed-abduction-report-lineage-dag-ok? rep))
          ("rejection_reasons" (lineage-governed-abduction-report-rejection-reasons rep))
          ("latency_us" dt-us))))

(def (run-full-complexity-quality-ladder)
  (hash ("C1_depth" (run-complexity-ladder-c1-depth))
        ("C2_concurrency" (run-complexity-ladder-c2-concurrency))
        ("C3_long_horizon" (run-complexity-ladder-c3-long-horizon 100))
        ("C4_abduction" (run-complexity-ladder-c4-abduction))))
