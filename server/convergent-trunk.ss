;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared-Context Convergent Tree & Attenuated Delegation Control Plane
;;; (`server/convergent-trunk.ss`): ContextTrunk lifecycle, capability
;;; attenuation, branch step fencing, 4-exit contribution absorption,
;;; cross-plane evolution-epoch & bi-temporal retraction sync, and
;;; Apex convergence receipts.

(import :std/sync/atomic
        (only-in :clan/poo/object .o .ref .slot? object?)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/obligation-graph
                 make-obligation
                 make-hypothesis
                 make-evidence-fact
                 make-obligation-graph
                 obligation-graph-apply-event)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/delegation-fence
                 make-capability-envelope)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-scope
                 agentic-ai-lab-ai-agentic-context-digest)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/convergent-tree
                 make-context-trunk
                 context-trunk?
                 spawn-trunk-branch
                 trunk-branch?
                 branch-attempt-direct-trunk-finalization
                 admit-branch-execution-step
                 make-branch-contribution
                 absorb-branch-contribution
                 trunk-advance-cut-or-revoke
                 converge-trunk-to-apex)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/journal-handoff
                 plan-trunk-journal-handoff
                 project-recovered-trunk-receipt)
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
                   (wire-opt-list-field? %opt-list-field?)))

(export convergent-trunk-res
        convergent-trunk-res?
        convergent-trunk-res-admitted?
        convergent-trunk-res-short-circuit?
        convergent-trunk-res-http-status
        convergent-trunk-res-error-code
        convergent-trunk-res-error-message
        convergent-trunk-res-finish-reason
        convergent-trunk-res-receipt
        validate-convergent-trunk-request
        evaluate-convergent-trunk!
        convergent-trunk-metrics
        reset-convergent-trunk-state!)

(def %ct-trunks-created           (make-atomic-fxbox 0))
(def %ct-branches-spawned         (make-atomic-fxbox 0))
(def %ct-branch-steps-admitted    (make-atomic-fxbox 0))
(def %ct-branch-steps-denied      (make-atomic-fxbox 0))
(def %ct-direct-final-blocked     (make-atomic-fxbox 0))
(def %ct-contributions-absorbed   (make-atomic-fxbox 0))
(def %ct-contributions-rejected   (make-atomic-fxbox 0))
(def %ct-branches-superseded      (make-atomic-fxbox 0))
(def %ct-apex-converged           (make-atomic-fxbox 0))
(def %ct-apex-blocked             (make-atomic-fxbox 0))
(def %ct-handoffs-planned         (make-atomic-fxbox 0))
(def %ct-trunks-recovered         (make-atomic-fxbox 0))

(def *ct-mu*        (make-mutex 'convergent-trunk-registry))
(def *ct-trunks*    (make-hash-table))
(def *ct-snapshots* (make-hash-table))

(def (reset-convergent-trunk-state!)
  => :void
  (mutex-lock! *ct-mu*)
  (set! *ct-trunks* (make-hash-table))
  (set! *ct-snapshots* (make-hash-table))
  (mutex-unlock! *ct-mu*)
  (atomic-fxbox-set! %ct-trunks-created 0 (memory-order release))
  (atomic-fxbox-set! %ct-branches-spawned 0 (memory-order release))
  (atomic-fxbox-set! %ct-branch-steps-admitted 0 (memory-order release))
  (atomic-fxbox-set! %ct-branch-steps-denied 0 (memory-order release))
  (atomic-fxbox-set! %ct-direct-final-blocked 0 (memory-order release))
  (atomic-fxbox-set! %ct-contributions-absorbed 0 (memory-order release))
  (atomic-fxbox-set! %ct-contributions-rejected 0 (memory-order release))
  (atomic-fxbox-set! %ct-branches-superseded 0 (memory-order release))
  (atomic-fxbox-set! %ct-apex-converged 0 (memory-order release))
  (atomic-fxbox-set! %ct-apex-blocked 0 (memory-order release))
  (atomic-fxbox-set! %ct-handoffs-planned 0 (memory-order release))
  (atomic-fxbox-set! %ct-trunks-recovered 0 (memory-order release))
  (void))

(def (convergent-trunk-metrics)
  (mutex-lock! *ct-mu*)
  (let ((n-trunks (hash-length *ct-trunks*))
        (n-snaps (hash-length *ct-snapshots*)))
    (mutex-unlock! *ct-mu*)
    (hash ("tracked_trunks" n-trunks)
          ("inert_snapshots" n-snaps)
          ("trunks_created" (atomic-fxbox-ref %ct-trunks-created (memory-order acquire)))
          ("branches_spawned" (atomic-fxbox-ref %ct-branches-spawned (memory-order acquire)))
          ("branch_steps_admitted" (atomic-fxbox-ref %ct-branch-steps-admitted (memory-order acquire)))
          ("branch_steps_denied" (atomic-fxbox-ref %ct-branch-steps-denied (memory-order acquire)))
          ("direct_finalizations_blocked" (atomic-fxbox-ref %ct-direct-final-blocked (memory-order acquire)))
          ("contributions_absorbed" (atomic-fxbox-ref %ct-contributions-absorbed (memory-order acquire)))
          ("contributions_rejected" (atomic-fxbox-ref %ct-contributions-rejected (memory-order acquire)))
          ("branches_superseded" (atomic-fxbox-ref %ct-branches-superseded (memory-order acquire)))
          ("apex_converged" (atomic-fxbox-ref %ct-apex-converged (memory-order acquire)))
          ("apex_blocked" (atomic-fxbox-ref %ct-apex-blocked (memory-order acquire)))
          ("journal_handoffs_planned" (atomic-fxbox-ref %ct-handoffs-planned (memory-order acquire)))
          ("trunks_recovered" (atomic-fxbox-ref %ct-trunks-recovered (memory-order acquire))))))

(defstruct convergent-trunk-res
  ((admitted?      :- :boolean)
   (short-circuit? :- :boolean)
   (http-status    :- :fixnum)
   (error-code     :- :string)
   (error-message  :- :string)
   (finish-reason  :- :symbol)
   receipt)
  final: #t)

(def %valid-ct-actions
  '("create_trunk" "spawn_branch" "branch_step" "direct_finalize"
    "absorb_contribution" "advance_cut" "revoke_trunk" "converge_apex"
    "plan_journal_handoff" "recover_trunk_snapshot"))

;;; Validates optional `"convergent_trunk"` payload on canonical OpenAI routes.
;;; Returns `#f` when absent or valid, or an error detail string on violation.
(def (validate-convergent-trunk-request obj)
  (if (not (and (hash-table? obj) (hash-key? obj "convergent_trunk")))
    #f
    (let ((ct (hash-get obj "convergent_trunk")))
      (if (and (hash-table? ct)
               (let ((act (json-get ct "action")))
                 (and (string? act) (if (member act %valid-ct-actions) #t #f)))
               (%opt-str-field? ct "trunk_id")
               (%opt-str-field? ct "apex_obligation_id")
               (%opt-str-field? ct "branch_id")
               (%opt-str-field? ct "branch_kind")
               (%opt-str-field? ct "target_obligation_id")
               (%opt-str-field? ct "requested_cap")
               (%opt-str-field? ct "exit_kind")
               (%opt-str-field? ct "kv_prefix_digest")
               (%opt-str-field? ct "requested_kv_prefix")
               (%opt-str-field? ct "requested_apex_id")
               (%opt-str-field? ct "summary")
               (%opt-str-field? ct "event_id")
               (%opt-bool-field? ct "drop_live_trunk")
               (%opt-fx-field? ct "shared_context_cut")
               (%opt-fx-field? ct "requested_shared_cut")
               (%opt-fx-field? ct "new_cut")
               (%opt-fx-field? ct "new_grant_epoch")
               (%opt-fx-field? ct "c4_priority")
               (%opt-bool-field? ct "egress_allowed")
               (%opt-bool-field? ct "required_for_apex")
               (%opt-bool-field? ct "execute_llm")
               (%opt-bool-field? ct "declass_cert")
               (%opt-bool-field? ct "trunk_grant_live")
               (%opt-list-field? ct "allowed_caps")
               (%opt-list-field? ct "denied_caps")
               (%opt-list-field? ct "requested_caps")
               (%opt-list-field? ct "obligations")
               (%opt-list-field? ct "evidence")
               (%opt-list-field? ct "hypotheses")
               (%opt-list-field? ct "counterexample_core"))
        #f
        "invalid convergent_trunk: expected valid action and typed trunk/branch fields"))))

(def (%parse-evidence-list raw-list (cut-val : :fixnum) (retracted-ids : :list))
  => :list
  (if (not (list? raw-list))
    '()
    (let lp ((xs raw-list :- :list) (acc '() :- :list))
      => :list
      (if (null? xs)
        (reverse acc)
        (let ((e (car xs)))
          (if (hash-table? e)
            (let ((eid (%opt-str e "evidence_id" "")))
              (if (fx> (string-length eid) 0)
                (let ((ret? (or (%opt-bool e "retracted" #f)
                                (if (member eid retracted-ids) #t #f)
                                (if (member (canon-fact-id eid) retracted-ids) #t #f))))
                  (lp (cdr xs)
                      (cons (make-evidence-fact eid
                              (%opt-str e "payload" eid)
                              cut: (%opt-fx e "cut" cut-val)
                              premise-ids: (%str-list-of e "premise_ids")
                              endorsed?: (%opt-bool e "endorsed" #t)
                              retracted?: ret?)
                            acc)))
                (lp (cdr xs) acc)))
            (lp (cdr xs) acc)))))))

(def (%parse-obligations-list raw-list)
  => :list
  (if (not (list? raw-list))
    '()
    (let lp ((xs raw-list :- :list) (acc '() :- :list))
      => :list
      (if (null? xs)
        (reverse acc)
        (let ((o (car xs)))
          (if (hash-table? o)
            (let ((oid (%opt-str o "obligation_id" "")))
              (if (fx> (string-length oid) 0)
                (lp (cdr xs)
                    (cons (make-obligation oid
                            title: (%opt-str o "title" oid)
                            required-evidence-ids: (%str-list-of o "required_evidence_ids")
                            depends-on: (%str-list-of o "depends_on")
                            active-defeaters: (%str-list-of o "active_defeaters")
                            premise-ids: (%str-list-of o "premise_ids"))
                          acc))
                (lp (cdr xs) acc)))
            (lp (cdr xs) acc)))))))

(def (%parse-hypotheses-list raw-list)
  => :list
  (if (not (list? raw-list))
    '()
    (let lp ((xs raw-list :- :list) (acc '() :- :list))
      => :list
      (if (null? xs)
        (reverse acc)
        (let ((h (car xs)))
          (if (hash-table? h)
            (let ((hid (%opt-str h "hypothesis_id" "")))
              (if (fx> (string-length hid) 0)
                (lp (cdr xs)
                    (cons (make-hypothesis hid
                            (%opt-str h "claim" "")
                            supporting-evidence-ids: (%str-list-of h "supporting_evidence_ids")
                            contradicting-evidence-ids: (%str-list-of h "contradicting_evidence_ids")
                            active-defeaters: (%str-list-of h "active_defeaters"))
                          acc))
                (lp (cdr xs) acc)))
            (lp (cdr xs) acc)))))))

(def (%count-active-branches trunk)
  => :fixnum
  (let lp ((bs (.ref trunk 'branches) :- :list) (n 0 :- :fixnum))
    => :fixnum
    (if (null? bs)
      n
      (lp (cdr bs) (if (eq? (.ref (car bs) 'status) 'active) (fx+ n 1) n)))))

(def (%find-branch trunk (bid : :string))
  (let lp ((bs (.ref trunk 'branches) :- :list))
    (cond
     ((null? bs) #f)
     ((equal? (.ref (car bs) 'branch-id) bid) (car bs))
     (else (lp (cdr bs))))))

(def (%branch->hash b)
  (let ((env (.ref b 'capability-envelope)))
    (hash ("branch_id" (.ref b 'branch-id))
          ("branch_kind" (symbol->string (.ref b 'branch-kind)))
          ("trunk_id" (.ref b 'trunk-id))
          ("serving_apex_id" (.ref b 'serving-apex-id))
          ("target_obligation_id" (.ref b 'target-obligation-id))
          ("shared_context_cut" (.ref b 'shared-context-cut))
          ("kv_prefix_digest" (.ref b 'kv-prefix-digest))
          ("bound_grant_epoch" (.ref b 'bound-grant-epoch))
          ("c4_priority" (.ref b 'c4-priority))
          ("required_for_apex" (if (.ref b 'required-for-apex?) #t #f))
          ("can_finalize_trunk" (if (.ref b 'can-finalize-trunk?) #t #f))
          ("status" (symbol->string (.ref b 'status)))
          ("allowed_caps" (.ref env 'allowed-caps))
          ("denied_caps" (.ref env 'denied-caps))
          ("egress_allowed" (if (.ref env 'egress-allowed?) #t #f)))))

(def (%trunk->hash trunk)
  (let ((env (.ref trunk 'capability-envelope)))
    (hash ("trunk_id" (.ref trunk 'trunk-id))
          ("apex_obligation_id" (.ref trunk 'apex-obligation-id))
          ("shared_context_cut" (.ref trunk 'shared-context-cut))
          ("kv_prefix_digest" (.ref trunk 'kv-prefix-digest))
          ("live_grant_epoch" (.ref trunk 'live-grant-epoch))
          ("trunk_grant_live" (if (.ref trunk 'trunk-grant-live?) #t #f))
          ("apex_status" (symbol->string (.ref trunk 'apex-status)))
          ("allowed_caps" (.ref env 'allowed-caps))
          ("denied_caps" (.ref env 'denied-caps))
          ("active_branches" (%count-active-branches trunk))
          ("total_branches" (length (.ref trunk 'branches)))
          ("absorbed_contributions" (length (.ref trunk 'absorbed-contributions)))
          ("counterexample_core" (.ref trunk 'counterexample-core))
          ("branches" (map %branch->hash (.ref trunk 'branches))))))

;;; Synchronizes live self-evolution epoch into a ContextTrunk so any epoch
;;; advancement supersedes active branches bound to older epochs.
(def (%sync-trunk-evo-epoch trunk (live-evo-epoch : :fixnum))
  (let ((t-ep (.ref trunk 'live-grant-epoch)))
    (if (and (fixnum? t-ep) (fx< t-ep live-evo-epoch))
      (let* ((before (%count-active-branches trunk))
             (t* (trunk-advance-cut-or-revoke trunk new-grant-epoch: live-evo-epoch))
             (sup (fxmax 0 (fx- before (%count-active-branches t*)))))
        (when (fx> sup 0)
          (atomic-fxbox-fetch-add! %ct-branches-superseded sup (memory-order relaxed)))
        t*)
      trunk)))

;;; Projects live bi-temporal fact retractions from `fact-store` onto the
;;; Trunk's ObligationGraph via `obligation-graph-apply-event`.
(def (%sync-trunk-retractions trunk (retracted-ids : :list))
  (if (null? retracted-ids)
    trunk
    (let* ((g0 (.ref trunk 'obligation-graph))
           (g* (let lp ((evs (.ref g0 'evidence) :- :list) (g g0))
                 (if (null? evs)
                   g
                   (let* ((ev (car evs))
                          (eid (.ref ev 'evidence-id))
                          (already? (.ref ev 'retracted?))
                          (match? (and (not already?)
                                       (or (if (member eid retracted-ids) #t #f)
                                           (if (member (canon-fact-id eid) retracted-ids) #t #f)))))
                     (lp (cdr evs)
                         (if match?
                           (obligation-graph-apply-event
                             g (.o (event-kind := 'premise-retracted) (premise-id := eid)))
                           g)))))))
      (.o (:: @ trunk) (obligation-graph := g*)))))

(def (%status-for-reason (rsn : :symbol))
  => :fixnum
  (if (memq rsn '(trunk-cedar-grant-revoked
                  cedar-parent-grant-revoked
                  cedar-child-grant-revoked
                  parent-denylist-or-attenuation-denied
                  branch-cannot-finalize-trunk-directly
                  missing-declassification-certificate))
    403
    409))

(def (%code-for-reason (rsn : :symbol))
  => :string
  (let* ((s (symbol->string rsn))
         (n (string-length s))
         (out (make-string n)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (let ((c (string-ref s i)))
          (string-set! out i (if (char=? c #\-) #\_ c)))
        (lp (fx+ i 1))))
    out))

(def (%derive-kv-prefix (ct :~ hash-table?) (live-prod-key : :string) (trunk-id : :string) (cut-val : :fixnum))
  (let ((explicit (json-get ct "kv_prefix_digest")))
    (if (and (string? explicit) (fx> (string-length explicit) 0))
      explicit
      (string-append "kv:" live-prod-key ":" trunk-id ":cut-" (number->string cut-val)))))

;;; Evaluates an optional `"convergent_trunk"` payload against the live
;;; ContextTrunk registry, self-evolution epoch, and bi-temporal fact store.
;;; Returns `#f` when `"convergent_trunk"` is absent.
(def (evaluate-convergent-trunk! (req-obj :~ hash-table?)
                                 (facts : fact-store)
                                 (live-evo-epoch : :fixnum)
                                 (live-prod-key : :string))
  (let ((ct (json-get req-obj "convergent_trunk")))
    (if (not (hash-table? ct))
      #f
      (let* ((action (%opt-str ct "action" ""))
             (trunk-id (%opt-str ct "trunk_id" "trunk-default"))
             (retracted-ids (fact-store-retracted-ids facts)))
        (cond
         ;; 1. Create & anchor a shared ContextTrunk
         ((string=? action "create_trunk")
          (let* ((apex-id (%opt-str ct "apex_obligation_id" "ob-apex"))
                 (cut-val (%opt-fx ct "shared_context_cut" live-evo-epoch))
                 (kv-dig (%derive-kv-prefix ct live-prod-key trunk-id cut-val))
                 (obs (let ((parsed (%parse-obligations-list (json-get ct "obligations"))))
                        (if (pair? parsed)
                          parsed
                          (list (make-obligation apex-id
                                  title: apex-id
                                  required-evidence-ids: (list (string-append "ev:" apex-id)))))))
                 (evs (%parse-evidence-list (json-get ct "evidence") cut-val retracted-ids))
                 (hyps (%parse-hypotheses-list (json-get ct "hypotheses")))
                 (og (make-obligation-graph trunk-id
                       cut: cut-val
                       obligations: obs
                       evidence: evs
                       hypotheses: hyps
                       cedar-grant-live?: (%opt-bool ct "trunk_grant_live" #t)))
                 (env (make-capability-envelope trunk-id
                        allowed-caps: (%str-list-of ct "allowed_caps")
                        denied-caps: (%str-list-of ct "denied_caps")
                        egress-allowed?: (%opt-bool ct "egress_allowed" #f)))
                 (trunk (make-context-trunk trunk-id apex-id og env
                          shared-context-cut: cut-val
                          kv-prefix-digest: kv-dig
                          live-grant-epoch: live-evo-epoch
                          trunk-grant-live?: (%opt-bool ct "trunk_grant_live" #t))))
            (mutex-lock! *ct-mu*)
            (hash-put! *ct-trunks* trunk-id trunk)
            (mutex-unlock! *ct-mu*)
            (atomic-fxbox-fetch-add! %ct-trunks-created 1 (memory-order relaxed))
            (make-convergent-trunk-res
              #t #t 200 "" "" 'convergent_trunk_created
              (hash ("action" "create_trunk")
                    ("admitted" #t)
                    ("short_circuited_zero_llm" #t)
                    ("trunk" (%trunk->hash trunk))))))

         ;; 1b. Recover a ContextTrunk from an inert POO snapshot (zero code replay)
         ((string=? action "recover_trunk_snapshot")
          (let ((drop? (%opt-bool ct "drop_live_trunk" #f)))
            (mutex-lock! *ct-mu*)
            (when drop?
              (hash-remove! *ct-trunks* trunk-id))
            (let ((snap (hash-get *ct-snapshots* trunk-id)))
              (mutex-unlock! *ct-mu*)
              (let* ((head-dig (agentic-ai-lab-ai-agentic-context-digest
                                 (list 'trunk-recovery-head.v1 trunk-id live-evo-epoch)))
                     (rec (project-recovered-trunk-receipt
                            snap
                            journal-epoch: live-evo-epoch
                            chain-head-hash: head-dig))
                     (ok? (if (.ref rec 'recovered?) #t #f))
                     (rsn (.ref rec 'reason)))
                (if (not ok?)
                  (make-convergent-trunk-res
                    #f #t 409 "no_committed_trunk_snapshot"
                    (string-append "No committed inert snapshot for trunk: " trunk-id)
                    'declined
                    (hash ("action" "recover_trunk_snapshot")
                          ("recovered" #f)
                          ("trunk_id" trunk-id)
                          ("reason" (symbol->string rsn))))
                  (let* ((t0 (.ref rec 'trunk))
                         (before (%count-active-branches t0))
                         (t-synced (%sync-trunk-evo-epoch t0 live-evo-epoch))
                         (sup (fxmax 0 (fx- before (%count-active-branches t-synced)))))
                    (mutex-lock! *ct-mu*)
                    (hash-put! *ct-trunks* trunk-id t-synced)
                    (mutex-unlock! *ct-mu*)
                    (atomic-fxbox-fetch-add! %ct-trunks-recovered 1 (memory-order relaxed))
                    (when (fx> sup 0)
                      (atomic-fxbox-fetch-add! %ct-branches-superseded sup (memory-order relaxed)))
                    (make-convergent-trunk-res
                      #t #t 200 "" "" 'convergent_trunk_recovered
                      (hash ("action" "recover_trunk_snapshot")
                            ("recovered" #t)
                            ("zero_code_replay" #t)
                            ("reason" (symbol->string rsn))
                            ("journal_epoch" (.ref rec 'journal-epoch))
                            ("chain_head_hash" (.ref rec 'chain-head-hash))
                            ("open_required_branch_ids" (.ref rec 'open-required-branch-ids))
                            ("needs_branch_reconciliation" (if (.ref rec 'needs-branch-reconciliation?) #t #f))
                            ("superseded_stale_branches" sup)
                            ("short_circuited_zero_llm" #t)
                            ("trunk" (%trunk->hash t-synced))))))))))

         ;; All other actions require an existing ContextTrunk
         (else
          (mutex-lock! *ct-mu*)
          (let ((raw-trunk (hash-get *ct-trunks* trunk-id)))
            (if (not (context-trunk? raw-trunk))
              (begin
                (mutex-unlock! *ct-mu*)
                (make-convergent-trunk-res
                  #f #t 409 "unknown_context_trunk"
                  (string-append "Unknown ContextTrunk: " trunk-id)
                  'declined
                  (hash ("action" action) ("trunk_id" trunk-id) ("admitted" #f))))
              (let ((trunk (%sync-trunk-evo-epoch raw-trunk live-evo-epoch)))
                (hash-put! *ct-trunks* trunk-id trunk)
                (cond
                 ;; 2. Spawn an attenuated subordinate branch anchored to the Trunk
                 ((string=? action "spawn_branch")
                  (let* ((bid (%opt-str ct "branch_id" "branch-1"))
                         (bkind (string->symbol (%opt-str ct "branch_kind" "subordinate-task")))
                         (req-caps (%str-list-of ct "requested_caps"))
                         (target-ob (%opt-str ct "target_obligation_id" (.ref trunk 'apex-obligation-id)))
                         (c4-prio (%opt-fx ct "c4_priority" 10))
                         (req-apex? (%opt-bool ct "required_for_apex" #t))
                         (req-cut (let ((v (json-get ct "requested_shared_cut"))) (and (fixnum? v) v)))
                         (req-kv (let ((v (json-get ct "requested_kv_prefix")))
                                   (and (string? v) (fx> (string-length v) 0) v)))
                         (req-apex (let ((v (json-get ct "requested_apex_id")))
                                     (and (string? v) (fx> (string-length v) 0) v)))
                         (sres (spawn-trunk-branch trunk bid bkind req-caps target-ob
                                 c4-priority: c4-prio
                                 required-for-apex?: req-apex?
                                 requested-shared-cut: req-cut
                                 requested-kv-prefix: req-kv
                                 requested-apex-id: req-apex))
                         (ok? (if (.ref sres 'admitted?) #t #f))
                         (rsn (.ref sres 'reason))
                         (t-next (.ref sres 'trunk))
                         (br (.ref sres 'branch)))
                    (when ok?
                      (hash-put! *ct-trunks* trunk-id t-next)
                      (atomic-fxbox-fetch-add! %ct-branches-spawned 1 (memory-order relaxed)))
                    (mutex-unlock! *ct-mu*)
                    (if ok?
                      (make-convergent-trunk-res
                        #t #t 200 "" "" 'convergent_branch_spawned
                        (hash ("action" "spawn_branch")
                              ("admitted" #t)
                              ("reason" (symbol->string rsn))
                              ("short_circuited_zero_llm" #t)
                              ("branch" (%branch->hash br))
                              ("trunk" (%trunk->hash t-next))))
                      (make-convergent-trunk-res
                        #f #t (%status-for-reason rsn) (%code-for-reason rsn)
                        (string-append "Subordinate branch spawn denied: " (symbol->string rsn))
                        'declined
                        (hash ("action" "spawn_branch")
                              ("admitted" #f)
                              ("reason" (symbol->string rsn))
                              ("trunk" (%trunk->hash trunk)))))))

                 ;; 3. Gate a subordinate branch execution step (and optionally run GPU inference)
                 ((string=? action "branch_step")
                  (let* ((bid (%opt-str ct "branch_id" ""))
                         (req-cap (%opt-str ct "requested_cap" ""))
                         (exec-llm? (%opt-bool ct "execute_llm" #t))
                         (br (%find-branch trunk bid))
                         (fres (if (trunk-branch? br)
                                 (admit-branch-execution-step trunk br req-cap)
                                 (.o (admitted? := #f) (reason := 'unregistered-or-detached-branch))))
                         (ok? (if (.ref fres 'admitted?) #t #f))
                         (rsn (.ref fres 'reason)))
                    (mutex-unlock! *ct-mu*)
                    (if ok?
                      (begin
                        (atomic-fxbox-fetch-add! %ct-branch-steps-admitted 1 (memory-order relaxed))
                        (make-convergent-trunk-res
                          #t (not exec-llm?) 200 "" ""
                          (if exec-llm? 'stop 'convergent_branch_step_admitted)
                          (hash ("action" "branch_step")
                                ("admitted" #t)
                                ("reason" (symbol->string rsn))
                                ("requested_cap" req-cap)
                                ("short_circuited_zero_llm" (not exec-llm?))
                                ("branch" (%branch->hash br))
                                ("trunk_kv_prefix_digest" (.ref trunk 'kv-prefix-digest))
                                ("trunk_live_grant_epoch" (.ref trunk 'live-grant-epoch)))))
                      (begin
                        (atomic-fxbox-fetch-add! %ct-branch-steps-denied 1 (memory-order relaxed))
                        (make-convergent-trunk-res
                          #f #t (%status-for-reason rsn) (%code-for-reason rsn)
                          (string-append "Branch execution step denied: " (symbol->string rsn))
                          'declined
                          (hash ("action" "branch_step")
                                ("admitted" #f)
                                ("branch_id" bid)
                                ("requested_cap" req-cap)
                                ("reason" (symbol->string rsn))
                                ("trunk" (%trunk->hash trunk))))))))

                 ;; 4. Direct branch finalization attempt (structurally forbidden -> HTTP 403)
                 ((string=? action "direct_finalize")
                  (let* ((bid (%opt-str ct "branch_id" "unknown"))
                         (br (%find-branch trunk bid))
                         (fres (branch-attempt-direct-trunk-finalization br))
                         (rsn (.ref fres 'reason)))
                    (mutex-unlock! *ct-mu*)
                    (atomic-fxbox-fetch-add! %ct-direct-final-blocked 1 (memory-order relaxed))
                    (make-convergent-trunk-res
                      #f #t 403 (%code-for-reason rsn)
                      "Subordinate branch cannot finalize ContextTrunk directly"
                      'declined
                      (hash ("action" "direct_finalize")
                            ("admitted" #f)
                            ("branch_id" (.ref fres 'branch-id))
                            ("can_finalize_trunk" #f)
                            ("reason" (symbol->string rsn))))))

                 ;; 5. Absorb a subordinate branch contribution via the 4-exit protocol
                 ((string=? action "absorb_contribution")
                  (let* ((bid (%opt-str ct "branch_id" ""))
                         (br (%find-branch trunk bid)))
                    (if (not (trunk-branch? br))
                      (begin
                        (mutex-unlock! *ct-mu*)
                        (atomic-fxbox-fetch-add! %ct-contributions-rejected 1 (memory-order relaxed))
                        (make-convergent-trunk-res
                          #f #t 409 "unknown_branch_contribution"
                          (string-append "Unknown branch for contribution absorption: " bid)
                          'declined
                          (hash ("action" "absorb_contribution") ("admitted" #f) ("branch_id" bid))))
                      (let* ((ekind (string->symbol (%opt-str ct "exit_kind" "completed")))
                             (cut-val (.ref br 'shared-context-cut))
                             (evs (%parse-evidence-list (json-get ct "evidence") cut-val retracted-ids))
                             (hyps (%parse-hypotheses-list (json-get ct "hypotheses")))
                             (ce (%str-list-of ct "counterexample_core"))
                             (declass? (%opt-bool ct "declass_cert" #t))
                             (summary (%opt-str ct "summary" ""))
                             (contrib (make-branch-contribution br
                                        exit-kind: ekind
                                        evidence-facts: evs
                                        hypotheses: hyps
                                        counterexample-core: ce
                                        declass-cert: declass?
                                        summary: summary))
                             (ares (absorb-branch-contribution trunk contrib))
                             (ok? (if (.ref ares 'admitted?) #t #f))
                             (rsn (.ref ares 'reason))
                             (t-next (.ref ares 'trunk)))
                        ;; Persist trunk update even on stale rejection so counterexample_core is preserved
                        (hash-put! *ct-trunks* trunk-id t-next)
                        (mutex-unlock! *ct-mu*)
                        (if ok?
                          (begin
                            (atomic-fxbox-fetch-add! %ct-contributions-absorbed 1 (memory-order relaxed))
                            (make-convergent-trunk-res
                              #t #t 200 "" "" 'convergent_contribution_absorbed
                              (hash ("action" "absorb_contribution")
                                    ("admitted" #t)
                                    ("branch_id" bid)
                                    ("exit_kind" (symbol->string ekind))
                                    ("reason" (symbol->string rsn))
                                    ("short_circuited_zero_llm" #t)
                                    ("trunk" (%trunk->hash t-next)))))
                          (begin
                            (atomic-fxbox-fetch-add! %ct-contributions-rejected 1 (memory-order relaxed))
                            (make-convergent-trunk-res
                              #f #t (%status-for-reason rsn) (%code-for-reason rsn)
                              (string-append "Branch contribution rejected: " (symbol->string rsn))
                              'declined
                              (hash ("action" "absorb_contribution")
                                    ("admitted" #f)
                                    ("branch_id" bid)
                                    ("reason" (symbol->string rsn))
                                    ("trunk" (%trunk->hash t-next))))))))))

                 ;; 6. Advance shared context cut / epoch or revoke Trunk Cedar grant
                 ((or (string=? action "advance_cut") (string=? action "revoke_trunk"))
                  (let* ((before (%count-active-branches trunk))
                         (new-cut (let ((v (json-get ct "new_cut"))) (and (fixnum? v) v)))
                         (new-ep (let ((v (json-get ct "new_grant_epoch"))) (and (fixnum? v) v)))
                         (grant-live (cond
                                      ((string=? action "revoke_trunk") #f)
                                      ((hash-key? ct "trunk_grant_live") (%opt-bool ct "trunk_grant_live" #t))
                                      (else 'unchanged)))
                         (t-next (trunk-advance-cut-or-revoke trunk
                                   new-cut: new-cut
                                   new-grant-epoch: new-ep
                                   trunk-grant-live?: grant-live))
                         (sup (fxmax 0 (fx- before (%count-active-branches t-next)))))
                    (hash-put! *ct-trunks* trunk-id t-next)
                    (mutex-unlock! *ct-mu*)
                    (when (fx> sup 0)
                      (atomic-fxbox-fetch-add! %ct-branches-superseded sup (memory-order relaxed)))
                    (make-convergent-trunk-res
                      #t #t 200 "" "" 'convergent_trunk_updated
                      (hash ("action" action)
                            ("admitted" #t)
                            ("superseded_branches" sup)
                            ("short_circuited_zero_llm" #t)
                            ("trunk" (%trunk->hash t-next))))))

                 ;; 7. Converge Trunk to Apex (re-syncs live bi-temporal retractions first)
                 ((string=? action "converge_apex")
                  (let* ((before (%count-active-branches trunk))
                         (t-synced (%sync-trunk-retractions trunk retracted-ids))
                         (cres (converge-trunk-to-apex t-synced))
                         (ok? (if (.ref cres 'converged?) #t #f))
                         (rsn (.ref cres 'reason))
                         (t-next (.ref cres 'trunk))
                         (ar (.ref cres 'apex-receipt))
                         (sup (fxmax 0 (fx- before (%count-active-branches t-next)))))
                    (hash-put! *ct-trunks* trunk-id t-next)
                    (mutex-unlock! *ct-mu*)
                    (when (fx> sup 0)
                      (atomic-fxbox-fetch-add! %ct-branches-superseded sup (memory-order relaxed)))
                    (if ok?
                      (begin
                        (atomic-fxbox-fetch-add! %ct-apex-converged 1 (memory-order relaxed))
                        (make-convergent-trunk-res
                          #t #t 200 "" "" 'convergent_apex_reached
                          (hash ("action" "converge_apex")
                                ("converged" #t)
                                ("reason" (symbol->string rsn))
                                ("superseded_optional_branches" sup)
                                ("short_circuited_zero_llm" #t)
                                ("apex_receipt"
                                 (hash ("trunk_id" (.ref ar 'trunk-id))
                                       ("apex_obligation_id" (.ref ar 'apex-obligation-id))
                                       ("shared_context_cut" (.ref ar 'shared-context-cut))
                                       ("kv_prefix_digest" (.ref ar 'kv-prefix-digest))
                                       ("absorbed_branch_ids_c4_order" (.ref ar 'absorbed-branch-ids-c4-order))
                                       ("counterexample_core" (.ref ar 'counterexample-core))
                                       ("hypothesis_verdict" (symbol->string (.ref ar 'hypothesis-verdict)))
                                       ("receipt_digest" (.ref ar 'receipt-digest))))
                                ("trunk" (%trunk->hash t-next)))))
                      (begin
                        (atomic-fxbox-fetch-add! %ct-apex-blocked 1 (memory-order relaxed))
                        (let ((open-ids (if (.slot? cres 'open-branch-ids) (.ref cres 'open-branch-ids) '())))
                          (make-convergent-trunk-res
                            #f #t (%status-for-reason rsn) (%code-for-reason rsn)
                            (string-append "Apex convergence blocked: " (symbol->string rsn))
                            'declined
                            (hash ("action" "converge_apex")
                                  ("converged" #f)
                                  ("reason" (symbol->string rsn))
                                  ("open_branch_ids" open-ids)
                                  ("trunk" (%trunk->hash t-next)))))))))

                 ;; 8. Plan an inert zero-code-replay JournalHandoffIntent snapshot
                 ((string=? action "plan_journal_handoff")
                  (let* ((ev-id (%opt-str ct "event_id" (string-append "handoff-" trunk-id)))
                         (intent (plan-trunk-journal-handoff ev-id "checkpoint" trunk))
                         (snap (.ref intent 'inert-snapshot))
                         (sdig (agentic-ai-lab-ai-agentic-context-digest
                                 (list 'inert-trunk-snapshot.v1
                                       trunk-id
                                       (.ref snap 'shared-context-cut)
                                       (length (.ref snap 'branches))))))
                    (hash-put! *ct-snapshots* trunk-id snap)
                    (mutex-unlock! *ct-mu*)
                    (atomic-fxbox-fetch-add! %ct-handoffs-planned 1 (memory-order relaxed))
                    (make-convergent-trunk-res
                      #t #t 200 "" "" 'convergent_trunk_handoff_planned
                      (hash ("action" "plan_journal_handoff")
                            ("admitted" #t)
                            ("trunk_id" trunk-id)
                            ("state_key" (.ref intent 'state-key))
                            ("event_id" ev-id)
                            ("runtime_executed" (if (.ref intent 'runtime-executed?) #t #f))
                            ("inert_branch_count" (length (.ref snap 'branches)))
                            ("immutable_evidence_count" (length (.ref intent 'immutable-evidence-records)))
                            ("snapshot_digest" sdig)
                            ("short_circuited_zero_llm" #t)
                            ("trunk" (%trunk->hash trunk))))))

                 (else
                  (mutex-unlock! *ct-mu*)
                  (make-convergent-trunk-res
                    #f #t 409 "unsupported_convergent_trunk_action"
                    (string-append "Unsupported convergent_trunk action: " action)
                    'declined
                    (hash ("action" action))))))))))))))
