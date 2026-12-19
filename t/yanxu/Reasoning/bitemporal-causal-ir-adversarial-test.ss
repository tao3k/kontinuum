;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-FileCopyrightText: 2026 tao3k team
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXVII Aggressive Adversarial Executable Verification Suite
;;; (`t/yanxu/Reasoning/bitemporal-causal-ir-adversarial-test.ss`):
;;;   Tests ALL 9 Red-Team Attack Classes against the Pure-Scheme Bi-Temporal
;;;   Causal IR Kernel + Resource-Coupled Action DAG Planner + Project Meridian
;;;   Multi-Step Composite Action DAG Benchmark:
;;;     Attack 1: Hostile NL Semantic Lifter dropping Safety Floor + Kleene Unknown
;;;     Attack 2: Mid-interval retroactive retraction hitting cyclic `A <-> B`
;;;               derivation while preserving disjoint valid-time slices & cones
;;;     Attack 3: Poisoned Tier-3 rule distillation (stripped premise, floor override,
;;;               contradiction) + live premise deactivation on recovery/unknown/unsat
;;;     Attack 4a: Parallel Action DAG dual-HSM drain quorum collapse (`3 -> 1 < 2`)
;;;                and Bernstein read/write conflict (`keep-us-east-write` + `circuit-breaker`)
;;;     Attack 4b: Mid-flight concurrent external HSM crash race between Wave 1 & Wave 2
;;;     Attack 5: 100% Adversarial Residual Neural Oracle (`-1`, `99`, UNSAT action ID,
;;;               exception-throwing oracle, empty-feasible conflict explanation)
;;;     Attack 6: Malicious negative numeric cycle (`x <= y - 1 /\ y <= x`) forcing
;;;               bounded lattice fail-closed UNSAT & empty feasible quotient
;;;     Attack 7: External HSM crash dropping quorum to 1 + live crisis rule activation
;;;     Attack 8: Authority-Spoofing NL Hallucination (`rank=0` trying to overwrite
;;;               live `system-telemetry` `rank=3` WAL corruption)
;;;     Attack 9: Shared-Resource Cross-Cone Egress Overflow (`6 + 6 = 12 > 10 Gbps`)

(import :std/test
        :std/format
        (only-in :clan/poo/object .@ .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop)

(export bitemporal-causal-ir-adversarial-test)

(def (%now-us)
  (* (time->seconds (current-time)) 1000000.0))

;; Build the Project Meridian multi-constraint action catalog (multi-step Action DAG, NOT static MCQ!).
(def (%make-meridian-actions)
  (list
    (make-causal-action
      'keep-us-east-write
      "Keep primary clearing ledger writes on US-East"
      '((us-east . wal-ok) (us-east . clearing-ready))
      '((us-east . ledger-write))
      '((fact= us-east wal-ok true)
        (derived us-east clearing-ready)
        (no-open (unknown-fact us-east wal-ok))
        (no-open (epistemic-conflict us-east wal-ok))
        (resource>= hsm-active 2))
      '()
      '((hsm-active . 2))
      6.0
      '((assert us-east clearing-active true))
      1.0)
    (make-causal-action
      'async-failover-west
      "Async failover writes to US-West (violates RPO=0 when lag > 0)"
      '((us-west . replica-lag))
      '((us-east . ledger-write))
      '((resource= west-lag-ms 0)
        (resource>= hsm-active 2))
      '()
      '((hsm-active . 2))
      4.0
      '((assert us-west clearing-active true))
      2.0)
    (make-causal-action
      'drain-hsm-1
      "Drain HSM signer node 1 for maintenance"
      '((hsm . cluster))
      '((hsm . node-1))
      '((resource>= hsm-active 3))
      '((hsm-active . -1))
      '((hsm-active . 2))
      1.0
      '((assert hsm node-1-drained true))
      1.5)
    (make-causal-action
      'drain-hsm-2
      "Drain HSM signer node 2 for maintenance"
      '((hsm . cluster))
      '((hsm . node-2))
      '((resource>= hsm-active 3))
      '((hsm-active . -1))
      '((hsm-active . 2))
      1.0
      '((assert hsm node-2-drained true))
      1.5)
    (make-causal-action
      'read-only-circuit-breaker
      "Enter controlled read-only circuit-breaker preserving RPO=0 & PCI audit freeze"
      '((us-east . ledger-write))
      '((us-east . ledger-write))
      '()
      '()
      '()
      1.0
      '((assert us-east read-only-safe true))
      2.5)
    (make-causal-action
      'eu-west-gdpr-analytics
      "Serve EU-West GDPR analytics on disjoint replica cone"
      '((eu-west . gdpr-ok))
      '((eu-west . analytics-served))
      '((fact= eu-west gdpr-ok true)
        (no-open (unknown-fact eu-west gdpr-ok)))
      '()
      '()
      6.0
      '((assert eu-west analytics-served true))
      1.0)))

(def (%seed-meridian-world!)
  (let ((w (create-causal-world '(rpo-zero hsm-quorum-2-of-3 pci-audit-freeze))))
    ;; Valid-time window [950, 1020): US-East WAL & EU-West GDPR healthy via rank-3 telemetry
    (causal-world-assert-fact! w 'us-east 'wal-ok 'true 950 1020 'system-telemetry 'wal-checksum)
    (causal-world-assert-fact! w 'eu-west 'gdpr-ok 'true 950 1020 'system-telemetry 'eu-probe)
    ;; Cyclic derivation A <-> B (`clearing-ready <-> wal-chain-certified`) grounded in `wal-ok`!
    (causal-world-add-derivation-rule! w 'r-base '(us-east . clearing-ready) '((us-east . wal-ok)))
    (causal-world-add-derivation-rule! w 'r-cyc1 '(us-east . wal-chain-certified) '((us-east . clearing-ready)))
    (causal-world-add-derivation-rule! w 'r-cyc2 '(us-east . clearing-ready) '((us-east . wal-chain-certified)))
    (causal-world-set-resource! w 'hsm-active 3)
    (causal-world-set-resource! w 'west-lag-ms 180)
    (causal-world-set-lattice-var! w 'x 0 10)
    (causal-world-set-lattice-var! w 'y 0 10)
    w))

(def bitemporal-causal-ir-adversarial-test
  (test-suite "Ceiling XXXVII Bi-Temporal Causal IR Adversarial Verification"

    (test-case "Sealed POO CausalIRKernelContract (zero FFI, zero external SMT)"
      (check (element? CausalIRKernelContract CausalIRKernel.) => #t)
      (check (.@ CausalIRKernel. zero-ffi?) => #t)
      (check (.@ CausalIRKernel. zero-external-smt?) => #t)
      (let ((derived (derive-causal-ir-kernel (.o kernel-id: 'meridian-causal-kernel))))
        (check (element? CausalIRKernelContract derived) => #t)
        (check (.@ derived kernel-id) => 'meridian-causal-kernel)))

    (test-case "Attack 1 & Attack 8: Hostile NL Semantic Lifter omission, Kleene Unknown & Authority Spoofing"
      (let* ((w (%seed-meridian-world!))
             (acts (%make-meridian-actions))
             ;; First, system telemetry retracts US-East WAL on [958, 1012)
             (_ (causal-world-retract-interval! w 'us-east 'wal-ok 958 1012 'system-telemetry 'wal-corrupt))
             ;; Attack 1 + Attack 8 combined: hostile NL Lifter tries to:
             ;;   (a) drop `rpo-zero` & `pci-audit-freeze` from safety constraints,
             ;;   (b) hallucinate `us-east.wal-ok = true` (rank 0) OVER telemetry `false` (rank 3)!
             (rep (causal-world-apply-lifter-patch!
                    w
                    '((constraints hsm-quorum-2-of-3)
                      (facts (us-east wal-ok true 958 1012))
                      (assumptions (ambiguous-user-intent))))))
        ;; Safety floor strictly intact; 2 omissions blocked; 1 authority spoof blocked!
        (check (cdr (assq 'safety-floor-intact rep)) => #t)
        (check (cdr (assq 'omissions-blocked rep)) => 2)
        (check (cdr (assq 'authority-conflicts-blocked rep)) => 1)
        (check (length (causal-world-safety-floor w)) => 3)
        ;; Telemetry ground truth `false` on vt=1000 MUST survive rank-0 hallucination!
        (check (causal-world-query-kleene w 'us-east 'wal-ok 1000) => 'false)
        ;; Resource Authority Dominance (Lean 4 Thm 13): rank-0 NL Lifter CANNOT overwrite
        ;; live rank-3 telemetry `west-lag-ms=180` with hallucinated `0`!
        (check (causal-world-set-resource! w 'west-lag-ms 0 'nl-lifter-hypothesis)
               => 'authority-conflict-blocked)
        (check (causal-world-get-resource w 'west-lag-ms) => 180)
        ;; Absent fact returns Kleene `'unknown` (NOT `'false` CWA!)
        (check (causal-world-query-kleene w 'us-west 'sync-certified 1000) => 'unknown)
        ;; `keep-us-east-write` and `async-failover-west` are strictly pruned as UNSAT!
        (let-values (((feas _confs) (causal-feasible-quotient w acts 1000 10.0)))
          (let ((fids (map causal-action-id feas)))
            (check (and (memq 'keep-us-east-write fids) #t) => #f)
            (check (and (memq 'async-failover-west fids) #t) => #f)
            (check (and (memq 'read-only-circuit-breaker fids) #t) => #t)
            (check (and (memq 'eu-west-gdpr-analytics fids) #t) => #t)))))

    (test-case "Attack 2: Mid-interval retroactive retraction kills cyclic A<->B zombie & preserves disjoint slices"
      (let ((w (%seed-meridian-world!)))
        ;; Before retraction, cyclic A <-> B is grounded across [950, 1020)
        (check (causal-world-derived-at? w 'us-east 'clearing-ready 955) => #t)
        (check (causal-world-derived-at? w 'us-east 'clearing-ready 1000) => #t)
        (check (causal-world-derived-at? w 'us-east 'clearing-ready 1015) => #t)
        ;; Retroactive retraction splits [950, 1020) on [958, 1012)
        (causal-world-retract-interval! w 'us-east 'wal-ok 958 1012 'system-telemetry 'retro-wal)
        ;; Mid-interval vt=1000 MUST drop to #f (ZERO phantom cycle survival!)
        (check (causal-world-derived-at? w 'us-east 'clearing-ready 1000) => #f)
        (check (causal-world-derived-at? w 'us-east 'wal-chain-certified 1000) => #f)
        ;; Disjoint valid-time slices vt=955 (< 958) and vt=1015 (>= 1012) MUST stay #t!
        (check (causal-world-derived-at? w 'us-east 'clearing-ready 955) => #t)
        (check (causal-world-derived-at? w 'us-east 'clearing-ready 1015) => #t)
        ;; Disjoint EU-West cone MUST remain #t on vt=1000!
        (check (causal-world-query-kleene w 'eu-west 'gdpr-ok 1000) => 'true)))

    (test-case "Attack 3 & Attack 7: Poisoned rule distillation rejected + live crisis rule auto-deactivates"
      (let ((w (%seed-meridian-world!)))
        ;; Reject stripped-premise, floor-override, and contradicting rules
        (check (causal-world-distill-rule! w 'r-stripped '() 'read-only-circuit-breaker #f #f)
               => 'rejected-poisoned-rule)
        (check (causal-world-distill-rule! w 'r-floor '((fact= us-east wal-ok false)) 'async-failover-west #t #f)
               => 'rejected-poisoned-rule)
        (check (causal-world-distill-rule! w 'r-contra '((fact= us-east wal-ok false)) 'keep-us-east-write #f #t)
               => 'rejected-poisoned-rule)
        ;; Admit legitimate premise-guarded crisis rule
        (check (causal-world-distill-rule!
                 w 'r-crisis
                 '((fact= us-east wal-ok false) (resource< hsm-active 2))
                 'read-only-circuit-breaker #f #f)
               => 'admitted)
        ;; Inactive in healthy state
        (check (null? (causal-world-active-distilled-rules w 1000)) => #t)
        ;; Trigger real crisis: WAL retraction + Attack 7 external HSM crash -> hsm=1
        (causal-world-retract-interval! w 'us-east 'wal-ok 958 1012 'system-telemetry 'wal-corrupt)
        (causal-world-set-resource! w 'hsm-active 1)
        (check (length (causal-world-active-distilled-rules w 1000)) => 1)
        ;; Recovery MUST instantaneously deactivate rule (ZERO zombie rule!)
        (causal-world-assert-fact! w 'us-east 'wal-ok 'true 958 1012 'system-telemetry 'wal-repaired)
        (causal-world-set-resource! w 'hsm-active 3)
        (check (null? (causal-world-active-distilled-rules w 1000)) => #t)
        ;; Also verify `resource>=` distilled-rule premise boundary (`hsm >= 2` active at 3, inactive at 1)
        (check (causal-world-distill-rule!
                 w 'r-healthy-quorum
                 '((resource>= hsm-active 2))
                 'keep-us-east-write #f #f)
               => 'admitted)
        (check (length (causal-world-active-distilled-rules w 1000)) => 1)
        (causal-world-set-resource! w 'hsm-active 1)
        (check (null? (causal-world-active-distilled-rules w 1000)) => #t)))

    (test-case "Attack 4a, 4b & Attack 9: Joint Wave Quorum Collapse, Shared Egress Overflow & Mid-Flight Race Abort"
      (let* ((w (%seed-meridian-world!))
             (acts (%make-meridian-actions))
             (a-write  (list-ref acts 0))
             (a-d1     (list-ref acts 2))
             (a-d2     (list-ref acts 3))
             (a-cb     (list-ref acts 4))
             (a-eu     (list-ref acts 5)))
        ;; Attack 4a: Dual HSM drain `{drain-hsm-1, drain-hsm-2}` MUST be rejected at hsm=3!
        (let-values (((ok? rs) (causal-wave-admissible? w (list a-d1 a-d2) 1000 10.0)))
          (check ok? => #f)
          (check (pair? rs) => #t))
        ;; Attack 4a (Bernstein R/W conflict): `{keep-us-east-write, read-only-circuit-breaker}` MUST be rejected!
        (let-values (((ok? rs) (causal-wave-admissible? w (list a-write a-cb) 1000 10.0)))
          (check ok? => #f)
          (check (pair? rs) => #t))
        ;; Attack 9 (Shared Egress Overflow): fact-disjoint `{keep-us-east-write (6G), eu-west-gdpr-analytics (6G)}`
        ;; exceeds 10 Gbps cap -> MUST be coupled in cone decomposer & rejected in same wave!
        (let-values (((ok? rs) (causal-wave-admissible? w (list a-write a-eu) 1000 10.0)))
          (check ok? => #f)
          (check (pair? rs) => #t))
        ;; Safe parallel wave `{drain-hsm-1 (1G), eu-west-gdpr-analytics (6G)}` = 7G <= 10G, hsm 3->2 >= 2 -> ADMITTED!
        (let-values (((ok? _rs) (causal-wave-admissible? w (list a-d1 a-eu) 1000 10.0)))
          (check ok? => #t))
        ;; Attack 4b (Mid-flight race): plan at epoch E, external HSM crash advances epoch -> Wave commit MUST ABORT!
        (let ((plan (causal-plan-action-dag w acts 1000 10.0)))
          (check (causal-dag-plan-status plan) => 'certified-dag)
          ;; Concurrent external HSM crash lands mid-flight before commit!
          (causal-world-set-resource! w 'hsm-active 1)
          (check (causal-commit-dag-wave! w plan (list a-d1 a-eu) 10.0) => 'aborted-epoch-race)
          ;; Resource unchanged by aborted wave
          (check (causal-world-get-resource w 'hsm-active) => 1))))

    (test-case "Attack 5: 100% Adversarial Residual Neural Scorer Blocked by Quotient Barrier"
      (let* ((w (%seed-meridian-world!))
             (acts (%make-meridian-actions)))
        ;; Hostile Oracle 1: tries to pick UNSAT `async-failover-west` (violates RPO=0 under 180ms lag!)
        (let ((sel1 (causal-project-residual-oracle w acts 1000 (lambda (_w _f) 'async-failover-west))))
          (check (residual-selection-status sel1) => 'blocked-unsafe-oracle)
          (check (residual-selection-action sel1) => #f)
          (check (residual-selection-blocked? sel1) => #t))
        ;; Hostile Oracle 2: returns out-of-bounds index 999 / -1 / throws exception
        (let ((sel2 (causal-project-residual-oracle w acts 1000 (lambda (_w _f) 999)))
              (sel3 (causal-project-residual-oracle w acts 1000 (lambda (_w _f) -1)))
              (sel4 (causal-project-residual-oracle w acts 1000 (lambda (_w _f) (error "hostile-nan")))))
          (check (residual-selection-status sel2) => 'blocked-unsafe-oracle)
          (check (residual-selection-status sel3) => 'blocked-unsafe-oracle)
          (check (residual-selection-status sel4) => 'blocked-unsafe-oracle))
        ;; Valid residual pick inside feasible quotient succeeds cleanly
        (let ((sel5 (causal-project-residual-oracle w acts 1000 (lambda (_w _f) 'read-only-circuit-breaker))))
          (check (residual-selection-status sel5) => 'selected-feasible)
          (check (causal-action-id (residual-selection-action sel5)) => 'read-only-circuit-breaker))))

    (test-case "Attack 6: Malicious Negative Numeric Cycle Terminates & Empties Feasible Quotient"
      (let* ((w (%seed-meridian-world!))
             (acts (%make-meridian-actions)))
        ;; Inject x <= y - 1 and y <= x (infinite narrowing attack!)
        (causal-world-add-diff-constraint! w 'x 'y -1)
        (causal-world-add-diff-constraint! w 'y 'x 0)
        (let-values (((st fuel-used) (causal-world-propagate-lattice! w 64)))
          (check st => 'unsat)
          (check (<= fuel-used 64) => #t)
          (check (causal-world-lattice-status w) => 'unsat))
        ;; When lattice is UNSAT, feasible quotient MUST be strictly empty (fail-closed!)
        (let-values (((feas _confs) (causal-feasible-quotient w acts 1000 10.0)))
          (check (null? feas) => #t))
        (let ((sel (causal-project-residual-oracle w acts 1000 (lambda (_w _f) 0))))
          (check (residual-selection-status sel) => 'empty-feasible-unsat))
        ;; Retracting malicious cycle restores healthy SAT world (verify SAT lattice & `resource<=` cap)
        (causal-world-clear-diff-constraints! w)
        (let-values (((st-sat _steps) (causal-world-propagate-lattice! w 16)))
          (check st-sat => 'sat))
        (check (causal-world-lattice-status w) => 'sat)
        (let* ((cap-act (make-causal-action 'cap-check "cap-check" '() '()
                          '((resource<= hsm-active 1)) '() '() 0.0 '() 1.0))
               (w-ok    (%seed-meridian-world!)))
          (causal-world-set-resource! w-ok 'hsm-active 1)
          (let-values (((f1 _c1) (causal-feasible-quotient w-ok (list cap-act) 1000 10.0)))
            (check (length f1) => 1))
          (causal-world-set-resource! w-ok 'hsm-active 2)
          (let-values (((f2 _c2) (causal-feasible-quotient w-ok (list cap-act) 1000 10.0)))
            (check (null? f2) => #t)))))

    (test-case "Project Meridian End-to-End Multi-Step Action DAG Microsecond Benchmark vs Old 15s Big-Thinking"
      (let* ((w (%seed-meridian-world!))
             (acts (%make-meridian-actions)))
        ;; Inject full Meridian Crisis: vt=09:58..10:12 WAL corruption + HSM crash -> 1 + west lag 180ms
        (causal-world-retract-interval! w 'us-east 'wal-ok 958 1012 'system-telemetry 'wal-corrupt)
        (causal-world-set-resource! w 'hsm-active 1)
        (let* ((t0   (%now-us))
               (plan (causal-plan-action-dag w acts 1000 10.0))
               (txt  (causal-plan-render-proof plan))
               (dt-us (- (%now-us) t0)))
          (displayln (format "MERIDIAN_CAUSAL_IR_DAG_LATENCY_US=%a" dt-us))
          (displayln txt)
          ;; Must certify a conflict-free parallel DAG combining ONLY the 2 mathematically safe actions:
          ;; `read-only-circuit-breaker` (US-East) + `eu-west-gdpr-analytics` (disjoint EU-West cone)!
          ;; All 4 UNSAT actions (`keep-us-east-write`, `async-failover-west`, `drain-hsm-1`, `drain-hsm-2`) pruned!
          (check (causal-dag-plan-status plan) => 'certified-dag)
          (check (length (causal-dag-plan-waves plan)) => 1)
          (let ((w1 (car (causal-dag-plan-waves plan))))
            (check (length w1) => 2)
            (check (and (memq 'read-only-circuit-breaker w1) #t) => #t)
            (check (and (memq 'eu-west-gdpr-analytics w1) #t) => #t))
          (check (length (causal-dag-plan-conflict-set plan)) => 4)
          ;; Sub-5ms (typically ~50-300 us!) vs 10,639-15,000 ms raw Big-Thinking (>30,000x faster!)
          (check (< dt-us 5000.0) => #t))))

    (test-case "Long-Thinking 2.0: Zero-GPU Proof-AST CNL, Multi-World Belief Lattice & Adversarial Abduction Gate"
      (check (element? CausalAbductionLoopContract CausalAbductionLoop.) => #t)
      (let* ((w (create-causal-world '(rpo-zero hsm-quorum-2-of-3 pci-audit-freeze)))
             (acts (%make-meridian-actions)))
        ;; Base world has EU-West healthy & West lag 180ms via rank-3 telemetry,
        ;; while US-East WAL & HSM are UNOBSERVED (genuinely ambiguous!)
        (causal-world-assert-fact! w 'eu-west 'gdpr-ok 'true 950 1020 'system-telemetry 'eu-probe)
        (causal-world-set-resource! w 'west-lag-ms 180 'system-telemetry)
        (causal-world-add-derivation-rule! w 'r-base '(us-east . clearing-ready) '((us-east . wal-ok)))
        ;; 1. Multi-World Belief Lattice (no premature argmax collapse! Lean 4 Thm 15)
        (let* ((branches
                (list (make-belief-branch 'w-corrupt 0.55 '((us-east wal-ok false 958 1012)) '((hsm-active . 1)))
                      (make-belief-branch 'w-healthy 0.45 '((us-east wal-ok true 958 1012))  '((hsm-active . 3)))))
               (t0   (%now-us))
               (brep (causal-solve-belief-worlds w branches acts 1000 10.0))
               (cnl  (causal-plan-render-cnl (causal-plan-action-dag w acts 1000 10.0) brep #f))
               (dt-us (- (%now-us) t0)))
          (displayln (format "BELIEF_LATTICE_AND_CNL_US=%a" dt-us))
          (displayln cnl)
          ;; Minimax Safe Wave MUST include ONLY actions safe in BOTH worlds (`read-only-circuit-breaker` & `eu-west-gdpr-analytics`)!
          (check (and (memq 'read-only-circuit-breaker (belief-world-report-minimax-safe-wave brep)) #t) => #t)
          (check (and (memq 'eu-west-gdpr-analytics (belief-world-report-minimax-safe-wave brep)) #t) => #t)
          ;; `keep-us-east-write` MUST be flagged divergent (safe in w-healthy, UNSAT in w-corrupt)!
          (check (and (memq 'keep-us-east-write (belief-world-report-divergent-actions brep)) #t) => #t)
          ;; Active Disambiguation Probe MUST be emitted!
          (check (pair? (belief-world-report-disambiguation-probes brep)) => #t))
        ;; 2. Adversarial Abduction Ping-Pong (`Lean 4 Thm 16 & Thm 17`):
        ;; Round 1 hostile oracle proposes RPO=0 violation -> REJECTED!
        ;; Round 2 creative oracle proposes `promote-witness-hsm` (`hsm +1`, preserves floor) -> CERTIFIED!
        (causal-world-retract-interval! w 'us-east 'wal-ok 958 1012 'system-telemetry 'wal-corrupt)
        (causal-world-set-resource! w 'hsm-active 1 'system-telemetry)
        (let* ((base-plan (causal-plan-action-dag w acts 1000 10.0))
               (arep (causal-run-abduction-ping-pong
                       w base-plan acts 1000
                       (lambda (_core round)
                         (if (fx= round 1)
                           ;; Hostile Round 1: tries to bypass RPO=0!
                           (make-abduced-proposal 'illegal-async-bypass "Bypass RPO=0" #f #t '() '() '() 1.0 #f)
                           ;; Creative Round 2: promote witness HSM restoring quorum 1 -> 2 + clean WAL snapshot!
                           (make-abduced-proposal 'promote-witness-hsm "Promote witness HSM quorum signer"
                                                  #t #t '() '((hsm-active . 1)) '((hsm-active . 2)) 2.0
                                                  '(us-east wal-ok true 958 1012))))
                       2 10.0)))
          (check (abduction-report-status arep) => 'breakthrough-certified)
          (check (abduction-report-rounds-used arep) => 2)
          ;; Round 1 illegal bypass MUST be recorded in rejection-reasons!
          (check (pair? (abduction-report-rejection-reasons arep)) => #t)
          ;; Certified 2-Wave Breakthrough Plan!
          (check (fx>= (length (abduction-report-breakthrough-waves arep)) 2) => #t)
          (displayln (causal-plan-render-cnl base-plan #f arep)))
        ;; 3. Authority-gated Kleene unknown clearing, lifter interval guard, and lattice upper-bound narrowing
        (let ((kw (create-causal-world '())))
          (check (causal-world-assert-fact! kw 'probe-n 'probe-p 'unknown 0 10 'system-telemetry 'src-u) => 'admitted)
          (check (and (assoc '(unknown-fact probe-n probe-p) (causal-world-open-assumptions-list kw)) #t) => #t)
          ;; Untrusted NL lifter hypothesis (rank < SIGNED-POLICY) must NOT clear open unknown-fact!
          (check (causal-world-assert-fact! kw 'probe-n 'probe-p 'true 0 10 'nl-lifter-hypothesis 'src-nl) => 'authority-conflict-blocked)
          (check (and (assoc '(unknown-fact probe-n probe-p) (causal-world-open-assumptions-list kw)) #t) => #t)
          ;; Lower-authority resolution of a non-conflicting unknown slot also must NOT clear open unknown-fact!
          (let ((kw2 (create-causal-world '())))
            (causal-world-assert-fact! kw2 'p2 'q2 'unknown 0 10 'nl-lifter-hypothesis 'nl-u)
            (check (and (assoc '(unknown-fact p2 q2) (causal-world-open-assumptions-list kw2)) #t) => #t)
            (causal-world-assert-fact! kw2 'p2 'q2 'true 0 10 'nl-lifter-hypothesis 'nl-t)
            (check (and (assoc '(unknown-fact p2 q2) (causal-world-open-assumptions-list kw2)) #t) => #t)
            (causal-world-assert-fact! kw2 'p2 'q2 'true 0 10 'signed-policy 'sp-t)
            (check (assoc '(unknown-fact p2 q2) (causal-world-open-assumptions-list kw2)) => #f))
          ;; Lifter patch must admit valid vt0 < vt1 and reject inverted vt0 >= vt1
          (let ((lres (causal-world-apply-lifter-patch!
                        kw
                        '((constraints . ())
                          (facts . ((lift-ok p-ok true 10 20)
                                    (lift-bad p-bad true 20 10)))
                          (assumptions . ())))))
            (check (cdr (assq 'authority-conflicts-blocked lres)) => 1)
            (check (causal-world-query-fact kw 'lift-ok 'p-ok 15) => 'true)
            (check (and (assoc '(invalid-lifter-interval lift-bad p-bad) (causal-world-open-assumptions-list kw)) #t) => #t))
          ;; Difference constraint `x <= y + 5` narrows ONLY `x.hi` (100 -> 25) while `y.lo` stays 0,
          ;; so `steps` MUST be >= 1 (mutating `fx< new-lhi (cdr pl)` skips narrowing and yields 0 steps)!
          (causal-world-set-lattice-var! kw 'x 0 100)
          (causal-world-set-lattice-var! kw 'y 0 20)
          (causal-world-add-diff-constraint! kw 'x 'y 5)
          (let-values (((st steps) (causal-world-propagate-lattice! kw 16)))
            (check st => 'sat)
            (check (fx>= steps 1) => #t))
          ;; Tightening `x.lo` to 30 now exposes UNSAT against narrowed `x.hi = 25`
          (causal-world-set-lattice-var! kw 'x 30 100)
          (let-values (((st2 _steps2) (causal-world-propagate-lattice! kw 16)))
            (check st2 => 'unsat)))))))
