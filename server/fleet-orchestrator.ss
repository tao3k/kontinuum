;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Session-Free Multi-Actor Fleet Orchestrator & Atomic Effect Driver
;;; (`server/fleet-orchestrator.ss`): concurrent TaskActor fleet stepping,
;;; namespaced atomic effects, shared defeater & Stage A retraction broadcast,
;;; sibling detour spawning, bounded hypothesis branch proposals, archival
;;; peek/reopen with evolution-epoch monotonicity, inert audit capsules, and
;;; lossless wire checkpoints.

(import :std/sync/atomic
        (only-in :clan/poo/object .o .ref .slot? object?)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/obligation-graph
                 make-obligation
                 make-evidence-fact
                 make-deterministic-task-node
                 make-obligation-graph)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/delegation-fence
                 make-capability-envelope)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/convergent-tree
                 make-context-trunk)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/task-actor
                 make-task-actor
                 enter-task-actor-detour)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/durable-event-bridge
                 work-snapshot->obligation-graph
                 durable-journal-event->obligation-event)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/atomic-effect-orchestrator
                 make-cas-hit-receipt
                 make-cas-miss-receipt
                 make-cas-stored-receipt
                 make-llm-completed-receipt
                 make-sandbox-exited-receipt
                 make-effect-error-receipt
                 make-competing-hypothesis
                 make-hypothesis-branch-proposal)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/unified-effect-driver
                 make-unified-driver-state)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/fleet-orchestrator
                 make-graph-fleet-state
                 fleet-spawn-sibling-from-detour
                 fleet-apply-bitemporal-event
                 fleet-propose-hypothesis-branch
                 fleet-propagate-shared-defeater
                 fleet-peek-archived-actor
                 fleet-unpeek-archived-actor
                 fleet-reopen-archived-actor
                 fleet-export-audit-capsule
                 step-graph-fleet
                 fleet->wire-string
                 wire-string->fleet)
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/http-json)

(export fleet-orch-res
        fleet-orch-res?
        fleet-orch-res-admitted?
        fleet-orch-res-short-circuit?
        fleet-orch-res-http-status
        fleet-orch-res-error-code
        fleet-orch-res-error-message
        fleet-orch-res-finish-reason
        fleet-orch-res-receipt
        validate-fleet-orchestrator-request
        evaluate-fleet-orchestrator!
        fleet-orchestrator-metrics
        reset-fleet-orchestrator-state!)

(def %fl-fleets-created     (make-atomic-fxbox 0))
(def %fl-steps-executed     (make-atomic-fxbox 0))
(def %fl-effects-emitted    (make-atomic-fxbox 0))
(def %fl-llm-effects        (make-atomic-fxbox 0))
(def %fl-siblings-spawned   (make-atomic-fxbox 0))
(def %fl-defeaters-spread   (make-atomic-fxbox 0))
(def %fl-actors-archived    (make-atomic-fxbox 0))
(def %fl-actors-reopened    (make-atomic-fxbox 0))
(def %fl-capsules-exported  (make-atomic-fxbox 0))
(def %fl-wire-checkpoints   (make-atomic-fxbox 0))
(def %fl-wire-restores      (make-atomic-fxbox 0))
(def %fl-snapshots-ingested (make-atomic-fxbox 0))
(def %fl-durable-events     (make-atomic-fxbox 0))

(def *fl-mu*     (make-mutex 'fleet-orchestrator-registry))
(def *fl-fleets* (make-hash-table))

(def (reset-fleet-orchestrator-state!)
  => :void
  (mutex-lock! *fl-mu*)
  (set! *fl-fleets* (make-hash-table))
  (mutex-unlock! *fl-mu*)
  (atomic-fxbox-set! %fl-fleets-created 0 (memory-order release))
  (atomic-fxbox-set! %fl-steps-executed 0 (memory-order release))
  (atomic-fxbox-set! %fl-effects-emitted 0 (memory-order release))
  (atomic-fxbox-set! %fl-llm-effects 0 (memory-order release))
  (atomic-fxbox-set! %fl-siblings-spawned 0 (memory-order release))
  (atomic-fxbox-set! %fl-defeaters-spread 0 (memory-order release))
  (atomic-fxbox-set! %fl-actors-archived 0 (memory-order release))
  (atomic-fxbox-set! %fl-actors-reopened 0 (memory-order release))
  (atomic-fxbox-set! %fl-capsules-exported 0 (memory-order release))
  (atomic-fxbox-set! %fl-wire-checkpoints 0 (memory-order release))
  (atomic-fxbox-set! %fl-wire-restores 0 (memory-order release))
  (atomic-fxbox-set! %fl-snapshots-ingested 0 (memory-order release))
  (atomic-fxbox-set! %fl-durable-events 0 (memory-order release))
  (void))

(def (fleet-orchestrator-metrics)
  (mutex-lock! *fl-mu*)
  (let ((n-fleets (hash-length *fl-fleets*)))
    (mutex-unlock! *fl-mu*)
    (hash ("tracked_fleets" n-fleets)
          ("fleets_created" (atomic-fxbox-ref %fl-fleets-created (memory-order acquire)))
          ("steps_executed" (atomic-fxbox-ref %fl-steps-executed (memory-order acquire)))
          ("effects_emitted" (atomic-fxbox-ref %fl-effects-emitted (memory-order acquire)))
          ("llm_effects_emitted" (atomic-fxbox-ref %fl-llm-effects (memory-order acquire)))
          ("siblings_spawned" (atomic-fxbox-ref %fl-siblings-spawned (memory-order acquire)))
          ("defeaters_propagated" (atomic-fxbox-ref %fl-defeaters-spread (memory-order acquire)))
          ("actors_archived" (atomic-fxbox-ref %fl-actors-archived (memory-order acquire)))
          ("actors_reopened" (atomic-fxbox-ref %fl-actors-reopened (memory-order acquire)))
          ("audit_capsules_exported" (atomic-fxbox-ref %fl-capsules-exported (memory-order acquire)))
          ("wire_checkpoints" (atomic-fxbox-ref %fl-wire-checkpoints (memory-order acquire)))
          ("wire_restores" (atomic-fxbox-ref %fl-wire-restores (memory-order acquire)))
          ("work_snapshots_ingested" (atomic-fxbox-ref %fl-snapshots-ingested (memory-order acquire)))
          ("durable_events_applied" (atomic-fxbox-ref %fl-durable-events (memory-order acquire))))))

(defstruct fleet-orch-res
  ((admitted?      :- :boolean)
   (short-circuit? :- :boolean)
   (http-status    :- :fixnum)
   (error-code     :- :string)
   (error-message  :- :string)
   (finish-reason  :- :symbol)
   receipt)
  final: #t)

(def (%opt-str (ht :~ hash-table?) (k : :string) (defv : :string))
  => :string
  (let ((v (json-get ht k)))
    (if (and (string? v) (fx> (string-length v) 0)) v defv)))

(def (%opt-bool (ht :~ hash-table?) (k : :string) (defv : :boolean))
  => :boolean
  (if (hash-key? ht k)
    (let ((v (hash-get ht k)))
      (if (boolean? v) v defv))
    defv))

(def (%opt-fx (ht :~ hash-table?) (k : :string) (defv : :fixnum))
  => :fixnum
  (let ((v (json-get ht k)))
    (if (fixnum? v) v defv)))

(def (%str-list-of (ht :~ hash-table?) (k : :string))
  => :list
  (let ((v (json-get ht k)))
    (if (list? v)
      (let lp ((xs v :- :list) (acc '() :- :list))
        => :list
        (if (null? xs)
          (reverse acc)
          (lp (cdr xs) (if (string? (car xs)) (cons (car xs) acc) acc))))
      '())))

(def (%opt-str-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (string? (hash-get ht k)) #t))

(def (%opt-bool-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (boolean? (hash-get ht k)) #t))

(def (%opt-list-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (list? (hash-get ht k)) #t))

(def (%opt-fx-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (fixnum? (hash-get ht k)) #t))

(def %valid-fl-actions
  '("create_fleet" "step_fleet" "spawn_sibling" "propagate_defeater"
    "bitemporal_event" "propose_hypothesis_branch" "peek_archived"
    "unpeek_archived" "reopen_archived" "export_audit_capsule"
    "checkpoint_wire" "restore_wire" "ingest_work_snapshot"
    "apply_durable_event"))

;;; Validates optional `"fleet_orchestrator"` payload on canonical OpenAI routes.
(def (validate-fleet-orchestrator-request obj)
  (if (not (and (hash-table? obj) (hash-key? obj "fleet_orchestrator")))
    #f
    (let ((fl (hash-get obj "fleet_orchestrator")))
      (if (and (hash-table? fl)
               (let ((act (json-get fl "action")))
                 (and (string? act) (if (member act %valid-fl-actions) #t #f)))
               (%opt-str-field? fl "fleet_id")
               (%opt-str-field? fl "task_id")
               (%opt-str-field? fl "parent_task_id")
               (%opt-str-field? fl "sibling_task_id")
               (%opt-str-field? fl "sibling_title")
               (%opt-str-field? fl "sibling_apex_id")
               (%opt-str-field? fl "defeater_id")
               (%opt-str-field? fl "shared_premise_id")
               (%opt-str-field? fl "event_kind")
               (%opt-str-field? fl "work_event_kind")
               (%opt-str-field? fl "root_id")
               (%opt-str-field? fl "root_title")
               (%opt-str-field? fl "root_status")
               (%opt-str-field? fl "attempt_id")
               (%opt-str-field? fl "resolve_defeater_id")
               (%opt-str-field? fl "obligation_id")
               (%opt-str-field? fl "premise_id")
               (%opt-str-field? fl "branch_id")
               (%opt-str-field? fl "question")
               (%opt-str-field? fl "wire_string")
               (%opt-fx-field? fl "max_branches")
               (%opt-bool-field? fl "auto_archive")
               (%opt-bool-field? fl "execute_llm")
               (%opt-bool-field? fl "cedar_grant_live")
               (%opt-bool-field? fl "mcp_manifest_healthy")
               (%opt-list-field? fl "actors")
               (%opt-list-field? fl "receipts")
               (%opt-list-field? fl "obligations")
               (%opt-list-field? fl "evidence")
               (%opt-list-field? fl "det_tasks")
               (%opt-list-field? fl "evidence_refs")
               (%opt-list-field? fl "dag_nodes")
               (%opt-list-field? fl "completed_node_ids")
               (%opt-list-field? fl "unclosed_attempts")
               (%opt-list-field? fl "open_blocker_detours")
               (%opt-list-field? fl "unsatisfied_invariants"))
        #f
        "invalid fleet_orchestrator: expected valid action and typed fleet/actor fields"))))

(def (%parse-ob-graph-for-actor (ht :~ hash-table?) (tid : :string) (cut-val : :fixnum) (retracted-ids : :list))
  (let* ((raw-obs (let ((v (json-get ht "obligations"))) (if (list? v) v '())))
         (obs (let lp ((xs raw-obs :- :list) (acc '() :- :list))
                => :list
                (if (null? xs)
                  (if (pair? acc)
                    (reverse acc)
                    (list (make-obligation (string-append "ob-" tid)
                            title: tid
                            required-evidence-ids: '())))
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
                      (lp (cdr xs) acc))))))
         (raw-evs (let ((v (json-get ht "evidence"))) (if (list? v) v '())))
         (evs (let lp ((xs raw-evs :- :list) (acc '() :- :list))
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
                      (lp (cdr xs) acc))))))
         (raw-tasks (let ((v (json-get ht "det_tasks"))) (if (list? v) v '())))
         (tasks (let lp ((xs raw-tasks :- :list) (acc '() :- :list))
                  => :list
                  (if (null? xs)
                    (reverse acc)
                    (let ((t (car xs)))
                      (if (hash-table? t)
                        (let ((dtid (%opt-str t "task_id" ""))
                              (oid (%opt-str t "obligation_id" (string-append "ob-" tid))))
                          (if (fx> (string-length dtid) 0)
                            (lp (cdr xs)
                                (cons (make-deterministic-task-node
                                        dtid oid
                                        (%opt-str t "produces_evidence_id" (string-append "ev:" dtid))
                                        'funflow-det
                                        (%opt-str t "input" dtid)
                                        required-evidence-ids: (%str-list-of t "required_evidence_ids")
                                        premise-ids: (%str-list-of t "premise_ids")
                                        depends-on-tasks: (%str-list-of t "depends_on_tasks")
                                        read-footprint: (%str-list-of t "read_footprint")
                                        write-footprint: (%str-list-of t "write_footprint")
                                        effect-class: (string->symbol (%opt-str t "effect_class" "pure-cas")))
                                      acc))
                            (lp (cdr xs) acc)))
                        (lp (cdr xs) acc)))))))
    (make-obligation-graph (string-append "g-" tid)
      cut: cut-val
      obligations: obs
      evidence: evs
      det-tasks: tasks)))

(def (%parse-competing-hyps raw-list)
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
                    (cons (make-competing-hypothesis hid
                            (%opt-str h "claim" "")
                            evidence-lineage: (%str-list-of h "evidence_lineage")
                            contradictions: (%str-list-of h "contradictions")
                            open-questions: (%str-list-of h "open_questions"))
                          acc))
                (lp (cdr xs) acc)))
            (lp (cdr xs) acc)))))))

(def (%build-driver-state (a :~ hash-table?) (live-evo-epoch : :fixnum) (live-prod-key : :string) (retracted-ids : :list))
  (let* ((tid (%opt-str a "task_id" "task-1"))
         (title (%opt-str a "title" tid))
         (cut-val (%opt-fx a "cut" 1))
         (apex-id (%opt-str a "apex_obligation_id" (string-append "ob-" tid)))
         (kv-dig (%opt-str a "kv_prefix_digest" (string-append "kv:" live-prod-key ":" tid)))
         (og (%parse-ob-graph-for-actor a tid cut-val retracted-ids))
         (env (make-capability-envelope tid
                allowed-caps: (let ((cs (%str-list-of a "allowed_caps")))
                                (if (pair? cs) cs '("context-read")))
                denied-caps: (%str-list-of a "denied_caps")
                egress-allowed?: #f))
         (trunk (make-context-trunk (string-append "trunk-" tid) apex-id og env
                  shared-context-cut: cut-val
                  kv-prefix-digest: kv-dig
                  live-grant-epoch: live-evo-epoch))
         (scopes (let ((sc (%str-list-of a "scope_ids"))) (if (pair? sc) sc '("scope-main"))))
         (actor (make-task-actor tid trunk scopes
                  title: title
                  worktree: (%opt-str a "worktree" "main")
                  scope-mode: (string->symbol (%opt-str a "scope_mode" "project"))
                  fencing-epoch: (%opt-fx a "fencing_epoch" live-evo-epoch)))
         (ctx (.o (context-cut := cut-val)
                  (kv-prefix-digest := kv-dig)
                  (disclosure-depth := 'L1)
                  (has-active-defeater? := #f)
                  (sandbox-admitted? := #t)
                  (cedar-handoff-valid? := #t)))
         (hyps (%parse-competing-hyps (json-get a "competing_hypotheses"))))
    (make-unified-driver-state actor og ctx competing-hypotheses: hyps)))

(def (%parse-incoming-receipts raw-list)
  => :list
  (if (not (list? raw-list))
    '()
    (let lp ((xs raw-list :- :list) (acc '() :- :list))
      => :list
      (if (null? xs)
        (reverse acc)
        (let ((r (car xs)))
          (if (hash-table? r)
            (let ((k (%opt-str r "kind" ""))
                  (eid (%opt-str r "effect_id" "")))
              (cond
               ((string=? k "cas-hit")
                (lp (cdr xs) (cons (make-cas-hit-receipt eid (%opt-str r "payload" "")) acc)))
               ((string=? k "cas-miss")
                (lp (cdr xs) (cons (make-cas-miss-receipt eid) acc)))
               ((string=? k "cas-stored")
                (lp (cdr xs) (cons (make-cas-stored-receipt eid) acc)))
               ((string=? k "llm-completed")
                (lp (cdr xs) (cons (make-llm-completed-receipt eid (%opt-str r "content" "")) acc)))
               ((string=? k "sandbox-exited")
                (lp (cdr xs) (cons (make-sandbox-exited-receipt eid
                                     (%opt-fx r "exit_code" 0)
                                     (%opt-str r "stdout" "")
                                     stderr: (%opt-str r "stderr" ""))
                                   acc)))
               ((string=? k "effect-error")
                (lp (cdr xs) (cons (make-effect-error-receipt eid (%opt-str r "message" "error")) acc)))
               (else (lp (cdr xs) acc))))
            (lp (cdr xs) acc)))))))

(def (%effect->hash eff)
  (let ((k (.ref eff 'kind))
        (eid (.ref eff 'effect-id)))
    (case k
      ((cas-get) (hash ("kind" "cas-get") ("effect_id" eid) ("key" (.ref eff 'key))))
      ((cas-put) (hash ("kind" "cas-put") ("effect_id" eid) ("key" (.ref eff 'key)) ("payload" (.ref eff 'payload))))
      ((llm-complete) (hash ("kind" "llm-complete") ("effect_id" eid) ("endpoint" (.ref eff 'endpoint))))
      ((sandbox-run) (hash ("kind" "sandbox-run") ("effect_id" eid) ("program" (.ref eff 'program)) ("args" (.ref eff 'args))))
      (else (hash ("kind" (symbol->string k)) ("effect_id" eid))))))

(def (%fleet-summary->hash fleet)
  (let ((drivers (.ref fleet 'active-drivers))
        (archived (.ref fleet 'archived-actors)))
    (hash ("round_count" (.ref fleet 'round-count))
          ("active_task_ids" (map (lambda (st) (.ref (.ref st 'actor) 'task-id)) drivers))
          ("archived_task_ids" (map (lambda (a) (.ref a 'task-id)) archived))
          ("peek_set" (.ref fleet 'peek-set))
          ("active_actors"
           (map (lambda (st)
                  (let ((actor (.ref st 'actor))
                        (g (.ref st 'obligation-graph)))
                    (hash ("task_id" (.ref actor 'task-id))
                          ("fencing_epoch" (if (.slot? actor 'fencing-epoch) (.ref actor 'fencing-epoch) 1))
                          ("detour_mode" (symbol->string (if (.slot? actor 'detour-mode) (.ref actor 'detour-mode) 'mainline)))
                          ("cut" (.ref g 'cut))
                          ("branch_proposals_count" (length (.ref st 'branch-proposals)))
                          ("competing_hypotheses_count" (length (.ref st 'competing-hypotheses))))))
                drivers)))))

(def (%audit-capsule->hash cap)
  (hash ("round_count" (.ref cap 'round-count))
        ("active_actor_count" (.ref cap 'active-actor-count))
        ("archived_actor_count" (.ref cap 'archived-actor-count))
        ("peek_count" (.ref cap 'peek-count))
        ("total_active_defeaters" (.ref cap 'total-active-defeaters))
        ("total_human_inbox_items" (.ref cap 'total-human-inbox-items))
        ("favored_path_collapsed" (if (.ref cap 'favored-path-collapsed?) #t #f))
        ("authorizes_effect" (if (.ref cap 'authorizes-effect?) #t #f))
        ("runtime_executed" (if (.ref cap 'runtime-executed?) #t #f))
        ("actors"
         (map (lambda (a)
                (hash ("task_id" (.ref a 'task-id))
                      ("detour_mode" (symbol->string (.ref a 'detour-mode)))
                      ("fencing_epoch" (.ref a 'fencing-epoch))
                      ("kv_prefix_digest" (.ref a 'kv-prefix-digest))
                      ("active_defeaters_count" (.ref a 'active-defeaters-count))
                      ("human_inbox_count" (.ref a 'human-inbox-count))
                      ("branch_count" (.ref a 'branch-count))
                      ("preserved_hypotheses_count" (length (.ref a 'preserved-hypotheses)))))
              (.ref cap 'actors)))))

;;; Projects live Stage A bi-temporal retractions onto all active Fleet actors
;;; holding matching live evidence via `fleet-apply-bitemporal-event`.
(def (%sync-fleet-retractions fleet (retracted-ids : :list))
  (if (null? retracted-ids)
    fleet
    (let lp-dr ((ds (.ref fleet 'active-drivers) :- :list) (cur fleet))
      (if (null? ds)
        cur
        (let* ((st (car ds))
               (tid (.ref (.ref st 'actor) 'task-id))
               (evs (.ref (.ref st 'obligation-graph) 'evidence))
               (next-fl
                (let lp-ev ((es evs :- :list) (f cur))
                  (if (null? es)
                    f
                    (let* ((e (car es))
                           (eid (.ref e 'evidence-id))
                           (already? (.ref e 'retracted?))
                           (match? (and (not already?)
                                        (or (if (member eid retracted-ids) #t #f)
                                            (if (member (canon-fact-id eid) retracted-ids) #t #f)))))
                      (lp-ev (cdr es)
                             (if match?
                               (fleet-apply-bitemporal-event
                                 f tid (.o (event-kind := 'premise-retracted) (premise-id := eid)))
                               f)))))))
          (lp-dr (cdr ds) next-fl))))))

;;; Ensures a reopened archived actor's fencing epoch dominates `live-evo-epoch`.
(def (%clamp-reopened-epoch fleet (tid : :string) (live-evo-epoch : :fixnum))
  (let ((updated
         (map (lambda (st)
                (let ((actor (.ref st 'actor)))
                  (if (equal? (.ref actor 'task-id) tid)
                    (let ((ep (if (.slot? actor 'fencing-epoch) (.ref actor 'fencing-epoch) 1)))
                      (if (fx< ep live-evo-epoch)
                        (.o (:: @ st) (actor := (.o (:: @ actor) (fencing-epoch := live-evo-epoch))))
                        st))
                    st)))
              (.ref fleet 'active-drivers))))
    (.o (:: @ fleet) (active-drivers := updated))))

;;; Evaluates an optional `"fleet_orchestrator"` payload against the live Fleet
;;; registry, bi-temporal fact store, and self-evolution epoch.
;;; Returns `#f` when `"fleet_orchestrator"` is absent.
(def (evaluate-fleet-orchestrator! (req-obj :~ hash-table?)
                                   (facts : fact-store)
                                   (live-evo-epoch : :fixnum)
                                   (live-prod-key : :string))
  (let ((fl (json-get req-obj "fleet_orchestrator")))
    (if (not (hash-table? fl))
      #f
      (let* ((action (%opt-str fl "action" ""))
             (fleet-id (%opt-str fl "fleet_id" "fleet-default"))
             (retracted-ids (fact-store-retracted-ids facts)))
        (with-catch
          (lambda (e)
            (make-fleet-orch-res
              #f #t 409 "fleet_orchestrator_rejected"
              (call-with-output-string (lambda (p) (display-exception e p)))
              'declined
              (hash ("action" action) ("fleet_id" fleet-id) ("admitted" #f))))
          (lambda ()
            (cond
             ;; 1. Create & register a multi-actor GraphFleetState
             ((string=? action "create_fleet")
              (let* ((raw-actors (let ((v (json-get fl "actors"))) (if (list? v) v '())))
                     (drivers (let lp ((xs raw-actors :- :list) (acc '() :- :list))
                                => :list
                                (if (null? xs)
                                  (if (pair? acc)
                                    (reverse acc)
                                    (list (%build-driver-state (hash ("task_id" "task-1")) live-evo-epoch live-prod-key retracted-ids)))
                                  (if (hash-table? (car xs))
                                    (lp (cdr xs) (cons (%build-driver-state (car xs) live-evo-epoch live-prod-key retracted-ids) acc))
                                    (lp (cdr xs) acc)))))
                     (fleet (make-graph-fleet-state drivers)))
                (mutex-lock! *fl-mu*)
                (hash-put! *fl-fleets* fleet-id fleet)
                (mutex-unlock! *fl-mu*)
                (atomic-fxbox-fetch-add! %fl-fleets-created 1 (memory-order relaxed))
                (make-fleet-orch-res
                  #t #t 200 "" "" 'fleet_created
                  (hash ("action" "create_fleet")
                        ("fleet_id" fleet-id)
                        ("admitted" #t)
                        ("short_circuited_zero_llm" #t)
                        ("fleet" (%fleet-summary->hash fleet))))))

             ;; 2. Restore a Fleet directly from an inert UTF-8 wire checkpoint string
             ((string=? action "restore_wire")
              (let* ((ws (%opt-str fl "wire_string" ""))
                     (restored (wire-string->fleet ws)))
                (mutex-lock! *fl-mu*)
                (hash-put! *fl-fleets* fleet-id restored)
                (mutex-unlock! *fl-mu*)
                (atomic-fxbox-fetch-add! %fl-wire-restores 1 (memory-order relaxed))
                (make-fleet-orch-res
                  #t #t 200 "" "" 'fleet_restored
                  (hash ("action" "restore_wire")
                        ("fleet_id" fleet-id)
                        ("admitted" #t)
                        ("short_circuited_zero_llm" #t)
                        ("fleet" (%fleet-summary->hash restored))))))

             ;; 2b. Ingest a durable work snapshot + journal state via durable-event-bridge
             ((string=? action "ingest_work_snapshot")
              (let* ((tid (%opt-str fl "task_id" "work-1"))
                     (rid (%opt-str fl "root_id" tid))
                     (rtitle (%opt-str fl "root_title" tid))
                     (rstatus (string->symbol (%opt-str fl "root_status" "todo")))
                     (cut-val (%opt-fx fl "cut" live-evo-epoch))
                     (cedar-live? (%opt-bool fl "cedar_grant_live" #t))
                     (mcp-ok? (%opt-bool fl "mcp_manifest_healthy" #t))
                     (unclosed (%str-list-of fl "unclosed_attempts"))
                     (blockers (%str-list-of fl "open_blocker_detours"))
                     (unsat-invs (%str-list-of fl "unsatisfied_invariants"))
                     (done-nodes (%str-list-of fl "completed_node_ids"))
                     (raw-nodes (let ((v (json-get fl "dag_nodes"))) (if (list? v) v '())))
                     (dag-nodes
                      (let lp ((xs raw-nodes :- :list) (acc '() :- :list))
                        => :list
                        (if (null? xs)
                          (reverse acc)
                          (let ((n (car xs)))
                            (cond
                             ((string? n) (lp (cdr xs) (cons n acc)))
                             ((hash-table? n)
                              (lp (cdr xs)
                                  (cons (.o (id := (%opt-str n "id" (%opt-str n "node_id" "node")))
                                            (deps := (%str-list-of n "deps")))
                                        acc)))
                             (else (lp (cdr xs) acc)))))))
                     (snap (.o (task-id := tid)
                               (root-id := rid)
                               (root-title := rtitle)
                               (root-status := rstatus)
                               (dag-nodes := dag-nodes)
                               (open-blocker-detours := blockers)
                               (unsatisfied-invariants := unsat-invs)))
                     (jstate (.o (unclosed-attempts := unclosed)
                                 (completed-node-ids := done-nodes)
                                 (cedar-grant-live? := cedar-live?)
                                 (mcp-manifest-healthy? := mcp-ok?)))
                     (og (work-snapshot->obligation-graph snap jstate cut: cut-val))
                     (def-cnt (let lp ((obs (.ref og 'obligations) :- :list) (n 0 :- :fixnum))
                                => :fixnum
                                (if (null? obs)
                                  n
                                  (lp (cdr obs) (fx+ n (length (.ref (car obs) 'active-defeaters)))))))
                     (blocked? (or (fx> def-cnt 0) (not cedar-live?) (not mcp-ok?)))
                     (kv-dig (string-append "kv:" live-prod-key ":" tid ":cut-" (number->string cut-val)))
                     (env (make-capability-envelope tid allowed-caps: '("context-read") denied-caps: '() egress-allowed?: #f))
                     (trunk (make-context-trunk (string-append "trunk-" tid) rid og env
                              shared-context-cut: cut-val
                              kv-prefix-digest: kv-dig
                              live-grant-epoch: live-evo-epoch
                              trunk-grant-live?: cedar-live?))
                     (base-actor (make-task-actor tid trunk '("scope-main")
                                   title: rtitle
                                   fencing-epoch: live-evo-epoch))
                     (actor (if blocked?
                              (.ref (enter-task-actor-detour base-actor 'blocker-active "durable-snapshot-blocker") 'actor)
                              base-actor))
                     (ctx (.o (context-cut := cut-val)
                              (kv-prefix-digest := kv-dig)
                              (disclosure-depth := (if blocked? 'L3 'L1))
                              (has-active-defeater? := (fx> def-cnt 0))
                              (sandbox-admitted? := #t)
                              (cedar-handoff-valid? := cedar-live?)))
                     (drv (make-unified-driver-state actor og ctx))
                     (next-fl
                      (begin
                        (mutex-lock! *fl-mu*)
                        (let* ((prev (hash-get *fl-fleets* fleet-id))
                               (fl* (if (object? prev)
                                      (let ((kept (let lp ((ds (.ref prev 'active-drivers) :- :list) (acc '() :- :list))
                                                    (if (null? ds)
                                                      (reverse acc)
                                                      (if (equal? (.ref (.ref (car ds) 'actor) 'task-id) tid)
                                                        (lp (cdr ds) acc)
                                                        (lp (cdr ds) (cons (car ds) acc)))))))
                                        (.o (:: @ prev) (active-drivers := (append kept (list drv)))))
                                      (make-graph-fleet-state (list drv)))))
                          (hash-put! *fl-fleets* fleet-id fl*)
                          (mutex-unlock! *fl-mu*)
                          fl*))))
                (atomic-fxbox-fetch-add! %fl-snapshots-ingested 1 (memory-order relaxed))
                (make-fleet-orch-res
                  #t #t 200 "" "" 'fleet_work_snapshot_ingested
                  (hash ("action" "ingest_work_snapshot")
                        ("fleet_id" fleet-id)
                        ("task_id" tid)
                        ("root_id" rid)
                        ("blocker_active" blocked?)
                        ("root_defeaters_count" def-cnt)
                        ("admitted" #t)
                        ("short_circuited_zero_llm" #t)
                        ("fleet" (%fleet-summary->hash next-fl))))))

             ;; All other actions operate on an existing Fleet
             (else
              (mutex-lock! *fl-mu*)
              (let ((cur-fleet (hash-get *fl-fleets* fleet-id)))
                (if (not (object? cur-fleet))
                  (begin
                    (mutex-unlock! *fl-mu*)
                    (make-fleet-orch-res
                      #f #t 409 "unknown_fleet"
                      (string-append "Unknown Fleet: " fleet-id)
                      'declined
                      (hash ("action" action) ("fleet_id" fleet-id) ("admitted" #f))))
                  (begin
                    (mutex-unlock! *fl-mu*)
                    (cond
                     ;; 3. Step all active actors with incoming namespaced effect receipts
                     ((string=? action "step_fleet")
                      (let* ((synced (%sync-fleet-retractions cur-fleet retracted-ids))
                             (rcpts (%parse-incoming-receipts (json-get fl "receipts")))
                             (auto-arch? (%opt-bool fl "auto_archive" #t))
                             (exec-llm? (%opt-bool fl "execute_llm" #f))
                             (sres (step-graph-fleet synced rcpts auto-archive?: auto-arch?))
                             (next-fl (.ref sres 'fleet))
                             (effs (.ref sres 'effects))
                             (n-eff (length effs))
                             (n-llm (.ref sres 'llm-calls-emitted))
                             (newly-arch (.ref sres 'newly-archived-ids))
                             (need-gpu? (and exec-llm? (fx> n-llm 0))))
                        (mutex-lock! *fl-mu*)
                        (hash-put! *fl-fleets* fleet-id next-fl)
                        (mutex-unlock! *fl-mu*)
                        (atomic-fxbox-fetch-add! %fl-steps-executed 1 (memory-order relaxed))
                        (when (fx> n-eff 0)
                          (atomic-fxbox-fetch-add! %fl-effects-emitted n-eff (memory-order relaxed)))
                        (when (fx> n-llm 0)
                          (atomic-fxbox-fetch-add! %fl-llm-effects n-llm (memory-order relaxed)))
                        (when (pair? newly-arch)
                          (atomic-fxbox-fetch-add! %fl-actors-archived (length newly-arch) (memory-order relaxed)))
                        (make-fleet-orch-res
                          #t (not need-gpu?) 200 "" ""
                          (if need-gpu? 'stop 'fleet_step_completed)
                          (hash ("action" "step_fleet")
                                ("fleet_id" fleet-id)
                                ("admitted" #t)
                                ("short_circuited_zero_llm" (not need-gpu?))
                                ("llm_calls_emitted" n-llm)
                                ("cas_hits_observed" (.ref sres 'cas-hits-observed))
                                ("cas_puts_emitted" (.ref sres 'cas-puts-emitted))
                                ("newly_archived_ids" newly-arch)
                                ("effects" (map %effect->hash effs))
                                ("fleet" (%fleet-summary->hash next-fl))))))

                     ;; 4. Spawn sibling TaskActor from an active parent detour
                     ((string=? action "spawn_sibling")
                      (let* ((pid (%opt-str fl "parent_task_id" ""))
                             (sid (%opt-str fl "sibling_task_id" "sibling-1"))
                             (stitle (%opt-str fl "sibling_title" sid))
                             (sapex (%opt-str fl "sibling_apex_id" (string-append "ob-" sid)))
                             (sog (%parse-ob-graph-for-actor fl sid 1 retracted-ids))
                             (next-fl (fleet-spawn-sibling-from-detour cur-fleet pid sid stitle sog
                                        sibling-apex-id: sapex)))
                        (mutex-lock! *fl-mu*)
                        (hash-put! *fl-fleets* fleet-id next-fl)
                        (mutex-unlock! *fl-mu*)
                        (atomic-fxbox-fetch-add! %fl-siblings-spawned 1 (memory-order relaxed))
                        (make-fleet-orch-res
                          #t #t 200 "" "" 'fleet_sibling_spawned
                          (hash ("action" "spawn_sibling")
                                ("fleet_id" fleet-id)
                                ("sibling_task_id" sid)
                                ("admitted" #t)
                                ("short_circuited_zero_llm" #t)
                                ("fleet" (%fleet-summary->hash next-fl))))))

                     ;; 5. Propagate shared defeater across all active actors sharing a premise
                     ((string=? action "propagate_defeater")
                      (let* ((did (%opt-str fl "defeater_id" "def-shared"))
                             (prem (%opt-str fl "shared_premise_id" ""))
                             (src (let ((v (json-get fl "task_id"))) (and (string? v) (fx> (string-length v) 0) v)))
                             (next-fl (fleet-propagate-shared-defeater cur-fleet did prem source-task-id: src)))
                        (mutex-lock! *fl-mu*)
                        (hash-put! *fl-fleets* fleet-id next-fl)
                        (mutex-unlock! *fl-mu*)
                        (atomic-fxbox-fetch-add! %fl-defeaters-spread 1 (memory-order relaxed))
                        (make-fleet-orch-res
                          #t #t 200 "" "" 'fleet_defeater_propagated
                          (hash ("action" "propagate_defeater")
                                ("fleet_id" fleet-id)
                                ("defeater_id" did)
                                ("shared_premise_id" prem)
                                ("admitted" #t)
                                ("short_circuited_zero_llm" #t)
                                ("fleet" (%fleet-summary->hash next-fl))))))

                     ;; 6. Apply targeted bi-temporal / governance event to an actor
                     ((string=? action "bitemporal_event")
                      (let* ((tid (%opt-str fl "task_id" ""))
                             (ek (string->symbol (%opt-str fl "event_kind" "defeater-discovered")))
                             (ev (.o (event-kind := ek)
                                     (obligation-id := (json-get fl "obligation_id"))
                                     (defeater-id := (%opt-str fl "defeater_id" "def-1"))
                                     (premise-id := (%opt-str fl "premise_id" ""))
                                     (resolve-defeater-id := (json-get fl "defeater_id"))))
                             (next-fl (fleet-apply-bitemporal-event cur-fleet tid ev)))
                        (mutex-lock! *fl-mu*)
                        (hash-put! *fl-fleets* fleet-id next-fl)
                        (mutex-unlock! *fl-mu*)
                        (make-fleet-orch-res
                          #t #t 200 "" "" 'fleet_bitemporal_event_applied
                          (hash ("action" "bitemporal_event")
                                ("fleet_id" fleet-id)
                                ("task_id" tid)
                                ("event_kind" (symbol->string ek))
                                ("admitted" #t)
                                ("short_circuited_zero_llm" #t)
                                ("fleet" (%fleet-summary->hash next-fl))))))

                     ;; 7. Propose bounded competing-hypothesis branch (non-authorizing)
                     ((string=? action "propose_hypothesis_branch")
                      (let* ((tid (%opt-str fl "task_id" ""))
                             (bid (%opt-str fl "branch_id" "hb-1"))
                             (q (%opt-str fl "question" ""))
                             (ev-refs (%str-list-of fl "evidence_refs"))
                             (max-b (%opt-fx fl "max_branches" 16))
                             (prop (make-hypothesis-branch-proposal bid q evidence-refs: ev-refs))
                             (next-fl (fleet-propose-hypothesis-branch cur-fleet tid prop max-branches: max-b)))
                        (mutex-lock! *fl-mu*)
                        (hash-put! *fl-fleets* fleet-id next-fl)
                        (mutex-unlock! *fl-mu*)
                        (make-fleet-orch-res
                          #t #t 200 "" "" 'fleet_hypothesis_branch_proposed
                          (hash ("action" "propose_hypothesis_branch")
                                ("fleet_id" fleet-id)
                                ("task_id" tid)
                                ("branch_id" bid)
                                ("admitted" #t)
                                ("short_circuited_zero_llm" #t)
                                ("fleet" (%fleet-summary->hash next-fl))))))

                     ;; 8. Peek / unpeek / reopen archived actors
                     ((string=? action "peek_archived")
                      (let* ((tid (%opt-str fl "task_id" ""))
                             (next-fl (fleet-peek-archived-actor cur-fleet tid)))
                        (mutex-lock! *fl-mu*)
                        (hash-put! *fl-fleets* fleet-id next-fl)
                        (mutex-unlock! *fl-mu*)
                        (make-fleet-orch-res
                          #t #t 200 "" "" 'fleet_archived_peeked
                          (hash ("action" "peek_archived")
                                ("fleet_id" fleet-id)
                                ("task_id" tid)
                                ("admitted" #t)
                                ("short_circuited_zero_llm" #t)
                                ("fleet" (%fleet-summary->hash next-fl))))))

                     ((string=? action "unpeek_archived")
                      (let* ((tid (%opt-str fl "task_id" ""))
                             (next-fl (fleet-unpeek-archived-actor cur-fleet tid)))
                        (mutex-lock! *fl-mu*)
                        (hash-put! *fl-fleets* fleet-id next-fl)
                        (mutex-unlock! *fl-mu*)
                        (make-fleet-orch-res
                          #t #t 200 "" "" 'fleet_archived_unpeeked
                          (hash ("action" "unpeek_archived")
                                ("fleet_id" fleet-id)
                                ("task_id" tid)
                                ("admitted" #t)
                                ("short_circuited_zero_llm" #t)
                                ("fleet" (%fleet-summary->hash next-fl))))))

                     ((string=? action "reopen_archived")
                      (let* ((tid (%opt-str fl "task_id" ""))
                             (reopened0 (fleet-reopen-archived-actor cur-fleet tid))
                             (next-fl (%clamp-reopened-epoch reopened0 tid live-evo-epoch)))
                        (mutex-lock! *fl-mu*)
                        (hash-put! *fl-fleets* fleet-id next-fl)
                        (mutex-unlock! *fl-mu*)
                        (atomic-fxbox-fetch-add! %fl-actors-reopened 1 (memory-order relaxed))
                        (make-fleet-orch-res
                          #t #t 200 "" "" 'fleet_archived_reopened
                          (hash ("action" "reopen_archived")
                                ("fleet_id" fleet-id)
                                ("task_id" tid)
                                ("admitted" #t)
                                ("short_circuited_zero_llm" #t)
                                ("fleet" (%fleet-summary->hash next-fl))))))

                     ;; 9. Export non-authorizing FleetAuditCapsule
                     ((string=? action "export_audit_capsule")
                      (let* ((synced (%sync-fleet-retractions cur-fleet retracted-ids))
                             (cap (fleet-export-audit-capsule synced)))
                        (mutex-lock! *fl-mu*)
                        (hash-put! *fl-fleets* fleet-id synced)
                        (mutex-unlock! *fl-mu*)
                        (atomic-fxbox-fetch-add! %fl-capsules-exported 1 (memory-order relaxed))
                        (make-fleet-orch-res
                          #t #t 200 "" "" 'fleet_audit_capsule_exported
                          (hash ("action" "export_audit_capsule")
                                ("fleet_id" fleet-id)
                                ("admitted" #t)
                                ("short_circuited_zero_llm" #t)
                                ("audit_capsule" (%audit-capsule->hash cap))))))

                     ;; 10. Serialize lossless inert UTF-8 wire checkpoint
                     ((string=? action "checkpoint_wire")
                      (let ((ws (fleet->wire-string cur-fleet)))
                        (atomic-fxbox-fetch-add! %fl-wire-checkpoints 1 (memory-order relaxed))
                        (make-fleet-orch-res
                          #t #t 200 "" "" 'fleet_checkpoint_created
                          (hash ("action" "checkpoint_wire")
                                ("fleet_id" fleet-id)
                                ("admitted" #t)
                                ("short_circuited_zero_llm" #t)
                                ("wire_string" ws)
                                ("wire_bytes" (string-length ws))))))

                     ;; 11. Translate & apply durable work journal event via durable-event-bridge
                     ((string=? action "apply_durable_event")
                      (let* ((tid (%opt-str fl "task_id" ""))
                             (wk (string->symbol (%opt-str fl "work_event_kind" "work-attempt-interrupted")))
                             (rid (%opt-str fl "root_id" tid))
                             (aid (%opt-str fl "attempt_id" "att-1"))
                             (pid (%opt-str fl "premise_id" ""))
                             (res-def (let ((v (json-get fl "resolve_defeater_id")))
                                        (and (string? v) (fx> (string-length v) 0) v)))
                             (ev-fact (make-evidence-fact
                                        (%opt-str fl "obligation_id" (string-append "ev:node:" tid))
                                        (%opt-str fl "question" "verified")
                                        cut: live-evo-epoch))
                             (wev (.o (work-event-kind := wk)
                                      (root-id := rid)
                                      (attempt-id := aid)
                                      (premise-id := pid)
                                      (resolve-defeater-id := res-def)
                                      (evidence := ev-fact)))
                             (ob-ev (durable-journal-event->obligation-event wev))
                             (next-fl (fleet-apply-bitemporal-event cur-fleet tid ob-ev)))
                        (mutex-lock! *fl-mu*)
                        (hash-put! *fl-fleets* fleet-id next-fl)
                        (mutex-unlock! *fl-mu*)
                        (atomic-fxbox-fetch-add! %fl-durable-events 1 (memory-order relaxed))
                        (make-fleet-orch-res
                          #t #t 200 "" "" 'fleet_durable_event_applied
                          (hash ("action" "apply_durable_event")
                                ("fleet_id" fleet-id)
                                ("task_id" tid)
                                ("work_event_kind" (symbol->string wk))
                                ("translated_event_kind" (symbol->string (.ref ob-ev 'event-kind)))
                                ("admitted" #t)
                                ("short_circuited_zero_llm" #t)
                                ("fleet" (%fleet-summary->hash next-fl))))))

                     (else
                      (make-fleet-orch-res
                        #f #t 409 "unsupported_fleet_action"
                        (string-append "Unsupported fleet_orchestrator action: " action)
                        'declined
                        (hash ("action" action) ("fleet_id" fleet-id))))))))))))))))
