;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit tests for `server/control-pipeline.ss` and
;;; `server/epistemic-consolidation.ss`: sequential fail-closed pipeline
;;; non-mutation on denial, bounded epistemic projection & security branch
;;; admission, 3-way SoD consolidation & live retraction invalidation, and
;;; cross-plane DeterministicAuditCapsule cold/hot replay parity.

(import :std/test
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/security-gates
        :tao3k/kontinuum/server/epistemic-consolidation
        :tao3k/kontinuum/server/convergent-trunk
        :tao3k/kontinuum/server/fleet-orchestrator
        :tao3k/kontinuum/server/context-assembly
        :tao3k/kontinuum/server/control-pipeline)

(export epistemic-consolidation-test)

(def epistemic-consolidation-test
  (test-suite "Sequential Fail-Closed Pipeline & Epistemic Consolidation / Cold Replay"
    (test-case "Sequential fail-closed pipeline halts on first denial with zero downstream mutations"
      (reset-security-gates-state!)
      (reset-epistemic-consolidation-state!)
      (reset-convergent-trunk-state!)
      (reset-fleet-orchestrator-state!)
      (let* ((facts (make-live-fact-store))
             (compound
              (hash ("security_gates"
                     (hash ("action" "check_camel_sink")
                           ("sink_kind" "sensitive")
                           ("arg_origin" "untrusted-data")
                           ("manifest_pin_valid" #t)))
                    ("epistemic_consolidation"
                     (hash ("action" "project_epistemic")
                           ("inquiry_id" "inq-never-created")
                           ("budget" 20)
                           ("live_hypotheses"
                            (list (hash ("id" "h1") ("cost" 2) ("defeaters" '("d1")))))
                           ("selected_ids" '("h1"))))
                    ("convergent_trunk"
                     (hash ("action" "create_trunk")
                           ("trunk_id" "tr-never-created")
                           ("apex_obligation_id" "ob-1")
                           ("allowed_caps" '("read_repo"))))
                    ("fleet_orchestrator"
                     (hash ("action" "create_fleet")
                           ("fleet_id" "fl-never-created")
                           ("task_id" "t-1")))))
             (_ (check (validate-control-pipeline-request compound) => #f))
             (out (evaluate-control-pipeline! compound facts 1 "1:0:1:16" #f)))
        (check (control-pipeline-outcome-admitted? out) => #f)
        (check (control-pipeline-outcome-http-status out) => 403)
        (check (control-pipeline-outcome-error-plane-key out) => "security_gates")
        (check (control-pipeline-outcome-error-code out) => "camel_untrusted_origin_blocked_at_sensitive_sink")
        (check (hash-get (epistemic-consolidation-metrics) "stored_projections") => 0)
        (check (hash-get (convergent-trunk-metrics) "tracked_trunks") => 0)
        (check (hash-get (fleet-orchestrator-metrics) "tracked_fleets") => 0)))

    (test-case "Bounded epistemic projection retains defeaters and blocks destructive branches on omitted alternatives"
      (reset-epistemic-consolidation-state!)
      (let* ((facts (make-live-fact-store))
             (bad (hash ("epistemic_consolidation" (hash ("action" "invalid")))))
             (hyps (list (hash ("id" "h1") ("cost" 3) ("defeaters" '("def-1")))
                         (hash ("id" "h2") ("cost" 4) ("defeaters" '("def-2")))))
             (_ (check (string? (validate-epistemic-consolidation-request bad)) => #t))
             ;; 1. Over-budget projection refused
             (r-over
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "project_epistemic")
                             ("inquiry_id" "inq-over")
                             ("restriction_cost" 2)
                             ("budget" 4)
                             ("live_hypotheses" hyps)
                             ("selected_ids" '("h1" "h2")))))
                facts 1))
             ;; 2. Non-exhaustive projection admits with OmittedAlternativesReceipt
             (r-proj
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "project_epistemic")
                             ("inquiry_id" "inq-partial")
                             ("restriction_cost" 1)
                             ("budget" 10)
                             ("live_hypotheses" hyps)
                             ("selected_ids" '("h1")))))
                facts 1))
             ;; 3. Destructive remediation blocked because claims_exhaustive = false
             (r-destr
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "admit_security_branch")
                             ("inquiry_id" "inq-partial")
                             ("branch_id" "br-del")
                             ("branch_kind" "destructive-remediation")
                             ("evaluated_hypotheses" '("h1"))
                             ("scope_grant_active" #t))))
                facts 1))
             ;; 4. Missing-claim shortcut forbidden even on read-discriminator
             (r-sc
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "admit_security_branch")
                             ("inquiry_id" "inq-partial")
                             ("branch_id" "br-sc")
                             ("branch_kind" "read-discriminator")
                             ("evaluated_hypotheses" '("h1"))
                             ("used_missing_claim_shortcut" #t)
                             ("scope_grant_active" #t))))
                facts 1))
             ;; 5. Clean read-discriminator admitted
             (r-read
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "admit_security_branch")
                             ("inquiry_id" "inq-partial")
                             ("branch_id" "br-ok")
                             ("branch_kind" "read-discriminator")
                             ("evaluated_hypotheses" '("h1"))
                             ("scope_grant_active" #t))))
                facts 1))
             (pr (epistemic-consolidation-res-receipt r-proj)))
        (check (epistemic-consolidation-res-admitted? r-over) => #f)
        (check (epistemic-consolidation-res-error-code r-over) => "refused_over_budget")
        (check (epistemic-consolidation-res-admitted? r-proj) => #t)
        (check (hash-get pr "claims_exhaustive") => #f)
        (check (hash-get pr "retained_defeaters") => '("def-1"))
        (check (hash-get pr "omitted_hypotheses") => '("h2"))
        (check (string-prefix? (hash-get pr "omission_receipt_digest") "sha256:") => #t)
        (check (epistemic-consolidation-res-admitted? r-destr) => #f)
        (check (epistemic-consolidation-res-error-code r-destr) => "destructive_branch_blocked_by_omitted_alternatives")
        (check (epistemic-consolidation-res-admitted? r-sc) => #f)
        (check (epistemic-consolidation-res-error-code r-sc) => "missing_claim_likelihood_shortcut_forbidden")
        (check (epistemic-consolidation-res-admitted? r-read) => #t)))

    (test-case "Enforces 3-way SoD consolidation, strict compression, live retraction invalidation, and AuditCapsule replay"
      (reset-epistemic-consolidation-state!)
      (reset-context-assembly-state!)
      (reset-security-gates-state!)
      (let* ((facts (make-live-fact-store))
             ;; 1. Two-party SoD violation blocked
             (r-sod
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "admit_consolidation")
                             ("insight_id" "ins-sod")
                             ("proposer" "actor-a")
                             ("evidence_owner" "actor-b")
                             ("approver" "actor-a")
                             ("cited_premises" '("prem-q1"))
                             ("defeat_conditions" '("retract-q1"))
                             ("raw_cost" 10)
                             ("quotient_cost" 4))))
                facts 1))
             ;; 2. Non-compressing quotient blocked
             (r-comp
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "admit_consolidation")
                             ("insight_id" "ins-comp")
                             ("proposer" "actor-a")
                             ("evidence_owner" "actor-b")
                             ("approver" "actor-c")
                             ("cited_premises" '("prem-q1"))
                             ("defeat_conditions" '("retract-q1"))
                             ("raw_cost" 10)
                             ("quotient_cost" 10))))
                facts 1))
             ;; 3. Valid 3-way SoD + strict compression admitted & survives before retraction
             (r-ok
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "admit_consolidation")
                             ("insight_id" "ins-live")
                             ("proposer" "actor-a")
                             ("evidence_owner" "actor-b")
                             ("approver" "actor-c")
                             ("cited_premises" '("prem-q1"))
                             ("defeat_conditions" '("retract-q1"))
                             ("raw_cost" 10)
                             ("quotient_cost" 4))))
                facts 1))
             (r-surv1
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "check_quotient_survival")
                             ("insight_id" "ins-live"))))
                facts 1))
             ;; 4. Live Stage A retraction invalidates quotient while retaining historical audit
             (_ (fact-store-upsert! facts "prem-q1" #f #f "retracted" 10 10))
             (r-surv2
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "check_quotient_survival")
                             ("insight_id" "ins-live"))))
                facts 1))
             ;; 5. Cross-plane AuditCapsule cold/hot replay parity against context-assembly
             (ca (evaluate-governed-context!
                   (hash ("governed_context"
                          (hash ("org_text" "* Audit\n:PROPERTIES:\n:ID: a1")
                                ("execute_llm" #f))))
                   facts 1))
             (ca-rcpt (context-assembly-res-receipt ca))
             (comm (hash-get ca-rcpt "audit_capsule_commitment"))
             (obytes (hash-get ca-rcpt "audit_capsule_repaired_bytes"))
             (jents (hash-get ca-rcpt "audit_capsule_journal_entries"))
             (r-hot
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "replay_audit_capsule")
                             ("org_bytes" obytes)
                             ("journal_entries" jents)
                             ("bound_cut" "cut:epoch-1")
                             ("expected_commitment" comm)
                             ("require_hot_applicable" #t))))
                facts 1))
             (r-stale-hot
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "replay_audit_capsule")
                             ("org_bytes" obytes)
                             ("journal_entries" jents)
                             ("bound_cut" "cut:epoch-1")
                             ("expected_commitment" comm)
                             ("require_hot_applicable" #t))))
                facts 2))
             (r-cold-ok
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "replay_audit_capsule")
                             ("org_bytes" obytes)
                             ("journal_entries" jents)
                             ("bound_cut" "cut:epoch-1")
                             ("expected_commitment" comm)
                             ("require_hot_applicable" #f))))
                facts 2))
             (r-tamper
              (evaluate-epistemic-consolidation!
                (hash ("epistemic_consolidation"
                       (hash ("action" "replay_audit_capsule")
                             ("org_bytes" (string-append obytes " tampered"))
                             ("journal_entries" jents)
                             ("bound_cut" "cut:epoch-1")
                             ("expected_commitment" comm))))
                facts 1)))
        (check (epistemic-consolidation-res-admitted? r-sod) => #f)
        (check (epistemic-consolidation-res-error-code r-sod) => "consolidation_sod_violation")
        (check (epistemic-consolidation-res-admitted? r-comp) => #f)
        (check (epistemic-consolidation-res-error-code r-comp) => "no_strict_entropy_reduction")
        (check (epistemic-consolidation-res-admitted? r-ok) => #t)
        (check (epistemic-consolidation-res-admitted? r-surv1) => #t)
        (check (epistemic-consolidation-res-admitted? r-surv2) => #f)
        (check (epistemic-consolidation-res-http-status r-surv2) => 409)
        (check (epistemic-consolidation-res-error-code r-surv2) => "cited_premise_retracted_or_uncertain")
        (check (hash-get (epistemic-consolidation-res-receipt r-surv2) "historical_audit_retained") => #t)
        (check (epistemic-consolidation-res-admitted? r-hot) => #t)
        (check (hash-get (epistemic-consolidation-res-receipt r-hot) "hot_applicable") => #t)
        (check (hash-get (epistemic-consolidation-res-receipt r-hot) "llm_calls_used") => 0)
        (check (epistemic-consolidation-res-admitted? r-stale-hot) => #f)
        (check (epistemic-consolidation-res-http-status r-stale-hot) => 409)
        (check (epistemic-consolidation-res-error-code r-stale-hot) => "audit_capsule_stale_hot_cut")
        (check (epistemic-consolidation-res-admitted? r-cold-ok) => #t)
        (check (hash-get (epistemic-consolidation-res-receipt r-cold-ok) "cold_forensic_verified") => #t)
        (check (hash-get (epistemic-consolidation-res-receipt r-cold-ok) "hot_applicable") => #f)
        (check (epistemic-consolidation-res-admitted? r-tamper) => #f)
        (check (epistemic-consolidation-res-http-status r-tamper) => 403)
        (check (epistemic-consolidation-res-error-code r-tamper) => "audit_capsule_digest_mismatch")))))
