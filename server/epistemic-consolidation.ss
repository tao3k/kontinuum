;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Epistemic Inquiry Projection, ASCENT Security Branch Gating, 3-Way SoD
;;; Temporal Quotient Consolidation, Live Retraction Survival Checks, and
;;; Zero-LLM DeterministicAuditCapsule Cold/Hot Replay (`server/epistemic-consolidation.ss`).

(import :std/sync/atomic
        (only-in :clan/poo/object .o .ref .slot? object?)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-epistemic-consolidation
                 agentic-ai-lab-ai-agentic-context-project-epistemic
                 agentic-ai-lab-ai-agentic-context-admit-security-branch
                 agentic-ai-lab-ai-agentic-context-admit-consolidation
                 agentic-ai-lab-ai-agentic-context-quotient-survives?
                 agentic-ai-lab-ai-agentic-context-join-provider-receipts)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-trust-lattice
                 agentic-ai-lab-ai-agentic-context-replay-audit-capsule)
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/http-json
        (rename-in :tao3k/kontinuum/server/wire-schema
                   (wire-opt-str %opt-str)
                   (wire-opt-bool %opt-bool)
                   (wire-opt-fx %opt-fx)
                   (wire-str-list %str-list-of)
                   (wire-opt-str-field? %opt-str-field?)
                   (wire-opt-bool-field? %opt-bool-field?)
                   (wire-opt-fx-field? %opt-fx-field?)
                   (wire-opt-list-field? %opt-list-field?)
                   (wire-sym->code %code-for-sym)
                   (wire-premise-retracted? %premise-retracted?)))

(export epistemic-consolidation-res
        epistemic-consolidation-res?
        epistemic-consolidation-res-admitted?
        epistemic-consolidation-res-short-circuit?
        epistemic-consolidation-res-http-status
        epistemic-consolidation-res-error-code
        epistemic-consolidation-res-error-message
        epistemic-consolidation-res-finish-reason
        epistemic-consolidation-res-receipt
        validate-epistemic-consolidation-request
        evaluate-epistemic-consolidation!
        epistemic-consolidation-metrics
        reset-epistemic-consolidation-state!)

(def %ec-projections-admitted   (make-atomic-fxbox 0))
(def %ec-projections-refused    (make-atomic-fxbox 0))
(def %ec-branches-admitted      (make-atomic-fxbox 0))
(def %ec-branches-blocked       (make-atomic-fxbox 0))
(def %ec-consolidations-ok      (make-atomic-fxbox 0))
(def %ec-consolidations-denied  (make-atomic-fxbox 0))
(def %ec-quotients-invalidated  (make-atomic-fxbox 0))
(def %ec-capsules-cold-verified (make-atomic-fxbox 0))
(def %ec-capsules-rejected      (make-atomic-fxbox 0))
(def %ec-exchanges-published    (make-atomic-fxbox 0))
(def %ec-exchanges-rejected     (make-atomic-fxbox 0))

(def *ec-mu*          (make-mutex 'epistemic-consolidation-registry))
(def *ec-projections* (make-hash-table))
(def *ec-quotients*   (make-hash-table))

(def (reset-epistemic-consolidation-state!)
  => :void
  (mutex-lock! *ec-mu*)
  (set! *ec-projections* (make-hash-table))
  (set! *ec-quotients* (make-hash-table))
  (mutex-unlock! *ec-mu*)
  (atomic-fxbox-set! %ec-projections-admitted 0 (memory-order release))
  (atomic-fxbox-set! %ec-projections-refused 0 (memory-order release))
  (atomic-fxbox-set! %ec-branches-admitted 0 (memory-order release))
  (atomic-fxbox-set! %ec-branches-blocked 0 (memory-order release))
  (atomic-fxbox-set! %ec-consolidations-ok 0 (memory-order release))
  (atomic-fxbox-set! %ec-consolidations-denied 0 (memory-order release))
  (atomic-fxbox-set! %ec-quotients-invalidated 0 (memory-order release))
  (atomic-fxbox-set! %ec-capsules-cold-verified 0 (memory-order release))
  (atomic-fxbox-set! %ec-capsules-rejected 0 (memory-order release))
  (atomic-fxbox-set! %ec-exchanges-published 0 (memory-order release))
  (atomic-fxbox-set! %ec-exchanges-rejected 0 (memory-order release))
  (void))

(def (epistemic-consolidation-metrics)
  (mutex-lock! *ec-mu*)
  (let ((n-proj (hash-length *ec-projections*))
        (n-quot (hash-length *ec-quotients*)))
    (mutex-unlock! *ec-mu*)
    (hash ("stored_projections" n-proj)
          ("stored_quotients" n-quot)
          ("projections_admitted" (atomic-fxbox-ref %ec-projections-admitted (memory-order acquire)))
          ("projections_refused" (atomic-fxbox-ref %ec-projections-refused (memory-order acquire)))
          ("security_branches_admitted" (atomic-fxbox-ref %ec-branches-admitted (memory-order acquire)))
          ("security_branches_blocked" (atomic-fxbox-ref %ec-branches-blocked (memory-order acquire)))
          ("consolidations_admitted" (atomic-fxbox-ref %ec-consolidations-ok (memory-order acquire)))
          ("consolidations_denied" (atomic-fxbox-ref %ec-consolidations-denied (memory-order acquire)))
          ("quotients_invalidated" (atomic-fxbox-ref %ec-quotients-invalidated (memory-order acquire)))
          ("audit_capsules_cold_verified" (atomic-fxbox-ref %ec-capsules-cold-verified (memory-order acquire)))
          ("audit_capsules_rejected" (atomic-fxbox-ref %ec-capsules-rejected (memory-order acquire)))
          ("provider_exchanges_published" (atomic-fxbox-ref %ec-exchanges-published (memory-order acquire)))
          ("provider_exchanges_rejected" (atomic-fxbox-ref %ec-exchanges-rejected (memory-order acquire))))))

(defstruct epistemic-consolidation-res
  ((admitted?      :- :boolean)
   (short-circuit? :- :boolean)
   (http-status    :- :fixnum)
   (error-code     :- :string)
   (error-message  :- :string)
   (finish-reason  :- :symbol)
   receipt)
  final: #t)

(def %valid-ec-actions
  '("project_epistemic" "admit_security_branch" "admit_consolidation"
    "check_quotient_survival" "replay_audit_capsule" "join_provider_receipts"))

;;; Validates optional `"epistemic_consolidation"` payload on canonical OpenAI routes.
(def (validate-epistemic-consolidation-request obj)
  (if (not (and (hash-table? obj) (hash-key? obj "epistemic_consolidation")))
    #f
    (let ((ec (hash-get obj "epistemic_consolidation")))
      (if (and (hash-table? ec)
               (let ((act (json-get ec "action")))
                 (and (string? act) (if (member act %valid-ec-actions) #t #f)))
               (%opt-str-field? ec "inquiry_id")
               (%opt-str-field? ec "restriction_digest")
               (%opt-fx-field? ec "restriction_cost")
               (%opt-fx-field? ec "budget")
               (%opt-list-field? ec "live_hypotheses")
               (%opt-list-field? ec "selected_ids")
               (%opt-str-field? ec "branch_id")
               (%opt-str-field? ec "branch_kind")
               (%opt-list-field? ec "evaluated_hypotheses")
               (%opt-bool-field? ec "used_missing_claim_shortcut")
               (%opt-bool-field? ec "used_hypothetical_fit_shortcut")
               (%opt-bool-field? ec "scope_grant_active")
               (%opt-str-field? ec "insight_id")
               (%opt-str-field? ec "proposer")
               (%opt-str-field? ec "evidence_owner")
               (%opt-str-field? ec "approver")
               (%opt-str-field? ec "outcome_receipt_digest")
               (%opt-bool-field? ec "outcome_supported")
               (%opt-list-field? ec "cited_premises")
               (%opt-list-field? ec "defeat_conditions")
               (%opt-fx-field? ec "raw_cost")
               (%opt-fx-field? ec "quotient_cost")
               (%opt-str-field? ec "audit_hook_id")
               (%opt-bool-field? ec "uses_why_not")
               (%opt-bool-field? ec "watermark_covered")
               (%opt-bool-field? ec "promote_to_org")
               (%opt-bool-field? ec "org_write_grant")
               (%opt-bool-field? ec "consumer_read_grant")
               (%opt-bool-field? ec "outcome_still_live")
               (%opt-list-field? ec "current_citations")
               (%opt-str-field? ec "org_bytes")
               (%opt-list-field? ec "journal_entries")
               (%opt-str-field? ec "bound_cut")
               (%opt-str-field? ec "live_cut")
               (%opt-str-field? ec "expected_commitment")
               (%opt-bool-field? ec "require_hot_applicable")
               (%opt-fx-field? ec "active_generation")
               (%opt-list-field? ec "required_providers")
               (%opt-list-field? ec "receipts")
               (%opt-bool-field? ec "execute_llm"))
        #f
        "invalid epistemic_consolidation: expected valid action and typed epistemic/consolidation/replay fields"))))

(def (%parse-hypotheses raw-list)
  => :list
  (if (not (list? raw-list))
    '()
    (let lp ((xs raw-list :- :list) (acc '() :- :list))
      => :list
      (if (null? xs)
        (reverse acc)
        (let ((h (car xs)))
          (if (hash-table? h)
            (let ((hid (%opt-str h "id" "")))
              (if (fx> (string-length hid) 0)
                (lp (cdr xs)
                    (cons (.o (id := hid)
                              (cost := (fxmax 0 (%opt-fx h "cost" 1)))
                              (defeaters := (%str-list-of h "defeaters")))
                          acc))
                (lp (cdr xs) acc)))
            (lp (cdr xs) acc)))))))

(def (%parse-journal-entries raw-list)
  => :list
  (if (not (list? raw-list))
    '()
    (let lp ((xs raw-list :- :list) (acc '() :- :list))
      => :list
      (if (null? xs)
        (reverse acc)
        (let ((e (car xs)))
          (lp (cdr xs)
              (cond
               ((and (pair? e) (string? (car e)) (pair? (cdr e)) (null? (cddr e)))
                (cons (list (string->symbol (car e)) (cadr e)) acc))
               ((and (pair? e) (symbol? (car e)) (pair? (cdr e)) (null? (cddr e)))
                (cons e acc))
               ((string? e)
                (cons e acc))
               (else acc))))))))

;;; Evaluates an optional `"epistemic_consolidation"` payload against the
;;; upstream epistemic projection, security branch, 3-way SoD consolidation,
;;; live retraction survival, and AuditCapsule cold/hot replay contracts.
(def (evaluate-epistemic-consolidation! (req-obj :~ hash-table?)
                                        (facts : fact-store)
                                        (live-evo-epoch : :fixnum))
  (let ((ec (json-get req-obj "epistemic_consolidation")))
    (if (not (hash-table? ec))
      #f
      (let* ((action (%opt-str ec "action" ""))
             (default-cut (string-append "cut:epoch-" (number->string live-evo-epoch)))
             (live-cut (%opt-str ec "live_cut" default-cut)))
        (cond
         ;; 1. Bounded Epistemic Projection with mandatory defeater retention & OmittedAlternativesReceipt
         ((string=? action "project_epistemic")
          (let* ((iid (%opt-str ec "inquiry_id" "inq-1"))
                 (rdig (%opt-str ec "restriction_digest" "sha256:restriction"))
                 (rcost (fxmax 0 (%opt-fx ec "restriction_cost" 1)))
                 (budget (fxmax 0 (%opt-fx ec "budget" 10)))
                 (hyps (%parse-hypotheses (json-get ec "live_hypotheses")))
                 (sel (%str-list-of ec "selected_ids"))
                 (exec-llm? (%opt-bool ec "execute_llm" #f)))
            (if (null? hyps)
              (begin
                (atomic-fxbox-fetch-add! %ec-projections-refused 1 (memory-order relaxed))
                (make-epistemic-consolidation-res
                  #f #t 403 "empty_live_hypotheses"
                  "Epistemic projection requires at least one live hypothesis"
                  'declined
                  (hash ("action" "project_epistemic") ("admitted" #f) ("inquiry_id" iid))))
              (let* ((proj (agentic-ai-lab-ai-agentic-context-project-epistemic
                             iid rdig rcost hyps sel budget))
                     (ok? (if (.ref proj 'admitted?) #t #f))
                     (st-sym (.ref proj 'status))
                     (exh? (if (.ref proj 'claims-exhaustive?) #t #f))
                     (om (.ref proj 'omission-receipt))
                     (om-hyps (if (object? om) (.ref om 'omitted-hypotheses) '()))
                     (om-dig (if (object? om) (.ref om 'semantic-digest) "")))
                (mutex-lock! *ec-mu*)
                (hash-put! *ec-projections* iid proj)
                (mutex-unlock! *ec-mu*)
                (if ok?
                  (begin
                    (atomic-fxbox-fetch-add! %ec-projections-admitted 1 (memory-order relaxed))
                    (make-epistemic-consolidation-res
                      #t (not exec-llm?) 200 "" ""
                      (if exec-llm? 'stop 'epistemic_projection_admitted)
                      (hash ("action" "project_epistemic")
                            ("admitted" #t)
                            ("inquiry_id" iid)
                            ("status" (symbol->string st-sym))
                            ("budget" (.ref proj 'budget))
                            ("total_cost" (.ref proj 'total-cost))
                            ("selected_hypotheses" (.ref proj 'selected-hypotheses))
                            ("retained_defeaters" (.ref proj 'retained-defeaters))
                            ("claims_exhaustive" exh?)
                            ("omitted_hypotheses" om-hyps)
                            ("omission_receipt_digest" om-dig)
                            ("short_circuited_zero_llm" (not exec-llm?)))))
                  (begin
                    (atomic-fxbox-fetch-add! %ec-projections-refused 1 (memory-order relaxed))
                    (make-epistemic-consolidation-res
                      #f #t 403 (%code-for-sym st-sym)
                      (string-append "Epistemic projection refused: " (symbol->string st-sym))
                      'declined
                      (hash ("action" "project_epistemic")
                            ("admitted" #f)
                            ("inquiry_id" iid)
                            ("status" (symbol->string st-sym))
                            ("budget" (.ref proj 'budget))
                            ("total_cost" (.ref proj 'total-cost))))))))))

         ;; 2. ASCENT Security Branch Gate (destructive remediation requires exhaustive projection)
         ((string=? action "admit_security_branch")
          (let ((iid (%opt-str ec "inquiry_id" "")))
            (mutex-lock! *ec-mu*)
            (let ((proj (hash-get *ec-projections* iid)))
              (mutex-unlock! *ec-mu*)
              (if (not (object? proj))
                (begin
                  (atomic-fxbox-fetch-add! %ec-branches-blocked 1 (memory-order relaxed))
                  (make-epistemic-consolidation-res
                    #f #t 409 "unknown_epistemic_projection"
                    (string-append "Unknown epistemic projection: " iid)
                    'declined
                    (hash ("action" "admit_security_branch") ("admitted" #f) ("inquiry_id" iid))))
                (let* ((bid (%opt-str ec "branch_id" "br-1"))
                       (bk-s (%opt-str ec "branch_kind" "read-discriminator"))
                       (bk (string->symbol bk-s))
                       (eval-hyps (%str-list-of ec "evaluated_hypotheses"))
                       (miss-sc? (%opt-bool ec "used_missing_claim_shortcut" #f))
                       (hyp-sc? (%opt-bool ec "used_hypothetical_fit_shortcut" #f))
                       (grant? (%opt-bool ec "scope_grant_active" #t))
                       (exec-llm? (%opt-bool ec "execute_llm" #f))
                       (branch (.o (id := bid)
                                   (branch-kind := bk)
                                   (evaluated-hypotheses := eval-hyps)
                                   (used-missing-claim-shortcut? := miss-sc?)
                                   (used-hypothetical-fit-shortcut? := hyp-sc?)
                                   (scope-grant-active? := grant?)))
                       (dec (agentic-ai-lab-ai-agentic-context-admit-security-branch proj branch))
                       (ok? (if (.ref dec 'admitted?) #t #f))
                       (rsn (.ref dec 'reason))
                       (exh? (if (.ref dec 'claims-exhaustive?) #t #f)))
                  (if ok?
                    (begin
                      (atomic-fxbox-fetch-add! %ec-branches-admitted 1 (memory-order relaxed))
                      (make-epistemic-consolidation-res
                        #t (not exec-llm?) 200 "" ""
                        (if exec-llm? 'stop 'epistemic_security_branch_admitted)
                        (hash ("action" "admit_security_branch")
                              ("admitted" #t)
                              ("inquiry_id" iid)
                              ("branch_id" bid)
                              ("branch_kind" bk-s)
                              ("claims_exhaustive" exh?)
                              ("reason" (symbol->string rsn))
                              ("action_authorized" #f)
                              ("short_circuited_zero_llm" (not exec-llm?)))))
                    (begin
                      (atomic-fxbox-fetch-add! %ec-branches-blocked 1 (memory-order relaxed))
                      (make-epistemic-consolidation-res
                        #f #t 403 (%code-for-sym rsn)
                        (string-append "Security branch denied: " (symbol->string rsn))
                        'declined
                        (hash ("action" "admit_security_branch")
                              ("admitted" #f)
                              ("inquiry_id" iid)
                              ("branch_id" bid)
                              ("branch_kind" bk-s)
                              ("claims_exhaustive" exh?)
                              ("reason" (symbol->string rsn)))))))))))

         ;; 3. 3-Way Separation-of-Duties Temporal Quotient Consolidation
         ((string=? action "admit_consolidation")
          (let* ((ins-id (%opt-str ec "insight_id" "ins-1"))
                 (req (.o (insight-id := ins-id)
                          (proposer := (%opt-str ec "proposer" "agent-p"))
                          (evidence-owner := (%opt-str ec "evidence_owner" "agent-e"))
                          (approver := (%opt-str ec "approver" "agent-a"))
                          (outcome-receipt-digest := (%opt-str ec "outcome_receipt_digest" "sha256:outcome"))
                          (outcome-supported? := (%opt-bool ec "outcome_supported" #t))
                          (cited-premises := (%str-list-of ec "cited_premises"))
                          (defeat-conditions := (%str-list-of ec "defeat_conditions"))
                          (raw-cost := (%opt-fx ec "raw_cost" 10))
                          (quotient-cost := (%opt-fx ec "quotient_cost" 4))
                          (audit-hook-id := (%opt-str ec "audit_hook_id" "hook-revdep-1"))
                          (uses-why-not? := (%opt-bool ec "uses_why_not" #f))
                          (watermark-covered? := (%opt-bool ec "watermark_covered" #t))
                          (promote-to-org? := (%opt-bool ec "promote_to_org" #f))
                          (org-write-grant? := (%opt-bool ec "org_write_grant" #f))))
                 (rcpt (agentic-ai-lab-ai-agentic-context-admit-consolidation req))
                 (ok? (if (.ref rcpt 'admitted?) #t #f))
                 (rsn (.ref rcpt 'reason))
                 (sdig (or (.ref rcpt 'semantic-digest) "")))
            (mutex-lock! *ec-mu*)
            (hash-put! *ec-quotients* ins-id rcpt)
            (mutex-unlock! *ec-mu*)
            (if ok?
              (begin
                (atomic-fxbox-fetch-add! %ec-consolidations-ok 1 (memory-order relaxed))
                (make-epistemic-consolidation-res
                  #t #t 200 "" "" 'epistemic_consolidation_admitted
                  (hash ("action" "admit_consolidation")
                        ("admitted" #t)
                        ("insight_id" ins-id)
                        ("reason" (symbol->string rsn))
                        ("semantic_digest" sdig)
                        ("cited_premises" (.ref rcpt 'cited-premises))
                        ("org_promoted" (if (.ref rcpt 'org-promoted?) #t #f))
                        ("short_circuited_zero_llm" #t))))
              (begin
                (atomic-fxbox-fetch-add! %ec-consolidations-denied 1 (memory-order relaxed))
                (make-epistemic-consolidation-res
                  #f #t 403 (%code-for-sym rsn)
                  (string-append "Consolidation denied: " (symbol->string rsn))
                  'declined
                  (hash ("action" "admit_consolidation")
                        ("admitted" #f)
                        ("insight_id" ins-id)
                        ("reason" (symbol->string rsn))))))))

         ;; 4. Live Bi-Temporal Quotient Survival Check (bound to live Stage A fact-store)
         ((string=? action "check_quotient_survival")
          (let ((ins-id (%opt-str ec "insight_id" "")))
            (mutex-lock! *ec-mu*)
            (let ((rcpt (hash-get *ec-quotients* ins-id)))
              (mutex-unlock! *ec-mu*)
              (if (not (object? rcpt))
                (begin
                  (atomic-fxbox-fetch-add! %ec-quotients-invalidated 1 (memory-order relaxed))
                  (make-epistemic-consolidation-res
                    #f #t 409 "unknown_consolidation_quotient"
                    (string-append "Unknown consolidation quotient: " ins-id)
                    'declined
                    (hash ("action" "check_quotient_survival") ("survives" #f) ("insight_id" ins-id))))
                (let* ((grant? (%opt-bool ec "consumer_read_grant" #t))
                       (live-out? (%opt-bool ec "outcome_still_live" #t))
                       (cited (.ref rcpt 'cited-premises))
                       (cur-cites (if (hash-key? ec "current_citations")
                                    (%str-list-of ec "current_citations")
                                    cited))
                       (retracted-ids (fact-store-retracted-ids facts))
                       (active-prems
                        (let lp ((xs cited :- :list) (acc '() :- :list))
                          => :list
                          (if (null? xs)
                            (reverse acc)
                            (lp (cdr xs)
                                (if (%premise-retracted? (car xs) retracted-ids)
                                  acc
                                  (cons (car xs) acc))))))
                       (surv (agentic-ai-lab-ai-agentic-context-quotient-survives?
                               rcpt grant? live-out? active-prems cur-cites))
                       (ok? (if (.ref surv 'survives?) #t #f))
                       (rsn (.ref surv 'reason))
                       (ret-audit? (if (.ref surv 'historical-audit-retained?) #t #f)))
                  (if ok?
                    (make-epistemic-consolidation-res
                      #t #t 200 "" "" 'epistemic_quotient_survives
                      (hash ("action" "check_quotient_survival")
                            ("survives" #t)
                            ("insight_id" ins-id)
                            ("reason" (symbol->string rsn))
                            ("active_premises" active-prems)
                            ("historical_audit_retained" ret-audit?)
                            ("short_circuited_zero_llm" #t)))
                    (let ((st (if (memq rsn '(cited-premise-retracted-or-uncertain bound-outcome-retracted))
                                409
                                403)))
                      (atomic-fxbox-fetch-add! %ec-quotients-invalidated 1 (memory-order relaxed))
                      (make-epistemic-consolidation-res
                        #f #t st (%code-for-sym rsn)
                        (string-append "Consolidation quotient invalidated: " (symbol->string rsn))
                        'declined
                        (hash ("action" "check_quotient_survival")
                              ("survives" #f)
                              ("insight_id" ins-id)
                              ("reason" (symbol->string rsn))
                              ("active_premises" active-prems)
                              ("historical_audit_retained" ret-audit?))))))))))

         ;; 5. Zero-LLM DeterministicAuditCapsule Cold/Hot Replay Verifier
         ((string=? action "replay_audit_capsule")
          (let* ((org-bytes (if (string? (json-get ec "org_bytes")) (json-get ec "org_bytes") ""))
                 (j-entries (%parse-journal-entries (json-get ec "journal_entries")))
                 (bound-cut (%opt-str ec "bound_cut" live-cut))
                 (exp-comm (%opt-str ec "expected_commitment" "sha256:missing"))
                 (req-hot? (%opt-bool ec "require_hot_applicable" #f))
                 (rep (agentic-ai-lab-ai-agentic-context-replay-audit-capsule
                        org-bytes j-entries bound-cut live-cut exp-comm))
                 (cold-ok? (if (.ref rep 'cold-forensic-verified?) #t #f))
                 (hot-ok? (if (.ref rep 'hot-applicable?) #t #f))
                 (recomp (.ref rep 'recomputed-commitment)))
            (cond
             ((not cold-ok?)
              (atomic-fxbox-fetch-add! %ec-capsules-rejected 1 (memory-order relaxed))
              (make-epistemic-consolidation-res
                #f #t 403 "audit_capsule_digest_mismatch"
                "AuditCapsule cold replay failed: commitment digest mismatch"
                'declined
                (hash ("action" "replay_audit_capsule")
                      ("cold_forensic_verified" #f)
                      ("hot_applicable" #f)
                      ("bound_cut" bound-cut)
                      ("live_cut" live-cut)
                      ("recomputed_commitment" recomp)
                      ("llm_calls_used" 0))))
             ((and req-hot? (not hot-ok?))
              (atomic-fxbox-fetch-add! %ec-capsules-cold-verified 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! %ec-capsules-rejected 1 (memory-order relaxed))
              (make-epistemic-consolidation-res
                #f #t 409 "audit_capsule_stale_hot_cut"
                "AuditCapsule cold replay verified, but bound cut is stale for hot reuse"
                'declined
                (hash ("action" "replay_audit_capsule")
                      ("cold_forensic_verified" #t)
                      ("hot_applicable" #f)
                      ("bound_cut" bound-cut)
                      ("live_cut" live-cut)
                      ("recomputed_commitment" recomp)
                      ("llm_calls_used" 0))))
             (else
              (atomic-fxbox-fetch-add! %ec-capsules-cold-verified 1 (memory-order relaxed))
              (make-epistemic-consolidation-res
                #t #t 200 "" "" 'epistemic_audit_capsule_verified
                (hash ("action" "replay_audit_capsule")
                      ("cold_forensic_verified" #t)
                      ("hot_applicable" hot-ok?)
                      ("bound_cut" bound-cut)
                      ("live_cut" live-cut)
                      ("recomputed_commitment" recomp)
                      ("llm_calls_used" 0)
                      ("short_circuited_zero_llm" #t)))))))

         ;; 6. Multi-Provider Same-Generation Exchange Join & Conflicting Retry Detector
         ((string=? action "join_provider_receipts")
          (let* ((act-gen (fxmax 1 (%opt-fx ec "active_generation" live-evo-epoch)))
                 (req-provs (map string->symbol (%str-list-of ec "required_providers")))
                 (raw-rcpts (json-get ec "receipts"))
                 (rcpt-objs
                  (if (list? raw-rcpts)
                    (let lp ((xs raw-rcpts :- :list) (acc '() :- :list))
                      => :list
                      (if (null? xs)
                        (reverse acc)
                        (let ((r (car xs)))
                          (lp (cdr xs)
                              (if (hash-table? r)
                                (let ((p (%opt-str r "provider" "")))
                                  (if (fx> (string-length p) 0)
                                    (cons (.o (provider := (string->symbol p))
                                              (generation := (fxmax 1 (%opt-fx r "generation" act-gen)))
                                              (result-digest := (%opt-str r "result_digest" ""))
                                              (complete? := (%opt-bool r "complete" #f)))
                                          acc)
                                    acc))
                                acc)))))
                    '())))
            (if (null? req-provs)
              (begin
                (atomic-fxbox-fetch-add! %ec-exchanges-rejected 1 (memory-order relaxed))
                (make-epistemic-consolidation-res
                  #f #t 403 "empty_required_providers"
                  "Provider exchange join requires at least one required provider"
                  'declined
                  (hash ("action" "join_provider_receipts") ("published" #f))))
              (let* ((j (agentic-ai-lab-ai-agentic-context-join-provider-receipts
                          act-gen req-provs rcpt-objs))
                     (pub? (if (.ref j 'published?) #t #f))
                     (rsn (.ref j 'reason))
                     (hist (.ref j 'retained-history-count)))
                (if pub?
                  (begin
                    (atomic-fxbox-fetch-add! %ec-exchanges-published 1 (memory-order relaxed))
                    (make-epistemic-consolidation-res
                      #t #t 200 "" "" 'epistemic_exchange_published
                      (hash ("action" "join_provider_receipts")
                            ("published" #t)
                            ("reason" (symbol->string rsn))
                            ("active_generation" act-gen)
                            ("retained_history_count" hist)
                            ("action_authorized" #f)
                            ("short_circuited_zero_llm" #t))))
                  (begin
                    (atomic-fxbox-fetch-add! %ec-exchanges-rejected 1 (memory-order relaxed))
                    (make-epistemic-consolidation-res
                      #f #t 409 (%code-for-sym rsn)
                      (string-append "Provider exchange join rejected: " (symbol->string rsn))
                      'declined
                      (hash ("action" "join_provider_receipts")
                            ("published" #f)
                            ("reason" (symbol->string rsn))
                            ("active_generation" act-gen)
                            ("retained_history_count" hist)))))))))

         (else
          (make-epistemic-consolidation-res
            #f #t 409 "unsupported_epistemic_consolidation_action"
            (string-append "Unsupported epistemic_consolidation action: " action)
            'declined
            (hash ("action" action)))))))))
