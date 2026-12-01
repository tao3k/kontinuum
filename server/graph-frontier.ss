;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Post-ReAct Graph-Engine Control Plane (`server/graph-frontier.ss`):
;;; Tarjan SCC condensation, ASCENT obligation-fixpoint reconciliation,
;;; FunFlow Bernstein-disjoint frontier planning, relational hole idempotence,
;;; and zero-LLM deterministic-first short-circuiting.

(import :std/sync/atomic
        (only-in :clan/poo/object .o .ref .slot? object?)
        (only-in :clan/poo/type Fun)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/control-plane/task
                 make-pure-task)
        (only-in :tao3k/agentic-ai-lab/modules/funflow/control-plane/flow
                 task-flow)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/obligation-graph
                 make-obligation
                 make-hypothesis
                 make-evidence-fact
                 make-deterministic-task-node
                 make-synthesis-hole
                 make-obligation-graph
                 obligation-graph-premise-digest
                 obligation-graph-hole-attempted?)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/ascent-reconciler
                 ascent-reconcile-frontier)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/dag-frontier-scheduler
                 plan-funflow-c4-frontier)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/cyclic-subgraph
                 make-graph-node-spec
                 make-cycle-termination-contract
                 execute-unified-graph)
        (only-in :tao3k/agentic-ai-lab/modules/graph-engine/synthesis-oracle
                 make-typed-funflow-dag-patch
                 make-bounded-competing-branches
                 make-raw-tool-call-proposal
                 admit-synthesis-proposal
                 evaluate-competing-branches)
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/http-json
        (rename-in :tao3k/kontinuum/server/wire-schema
                   (wire-opt-str %opt-str)
                   (wire-opt-bool %opt-bool)
                   (wire-opt-fx %opt-fx)
                   (wire-str-list-val %str-list-val)
                   (wire-str-list %str-list-of)
                   (wire-opt-str-field? %opt-str-field?)
                   (wire-opt-bool-field? %opt-bool-field?)
                   (wire-opt-fx-field? %opt-fx-field?)
                   (wire-opt-list-field? %opt-list-field?)
                   (wire-opt-hash-field? %opt-hash-field?)
                   (wire-sym->code %code-for-sym)))

(export graph-frontier-res
        graph-frontier-res?
        graph-frontier-res-admitted?
        graph-frontier-res-short-circuit?
        graph-frontier-res-http-status
        graph-frontier-res-error-code
        graph-frontier-res-error-message
        graph-frontier-res-finish-reason
        graph-frontier-res-receipt
        validate-graph-frontier-request
        evaluate-graph-frontier!
        graph-frontier-metrics
        reset-graph-frontier-state!)

(def %gf-reconciliations          (make-atomic-fxbox 0))
(def %gf-zero-llm-short-circuits  (make-atomic-fxbox 0))
(def %gf-synthesis-dispatches     (make-atomic-fxbox 0))
(def %gf-ungoverned-cycles        (make-atomic-fxbox 0))
(def %gf-cycles-halted            (make-atomic-fxbox 0))
(def %gf-funflow-dag-rejected     (make-atomic-fxbox 0))
(def %gf-holes-idempotent-skipped (make-atomic-fxbox 0))
(def %gf-oracle-proposals-admit   (make-atomic-fxbox 0))
(def %gf-oracle-proposals-denied  (make-atomic-fxbox 0))

;; Per-graph attempted `(hole-id . premise-digest)` table for relational idempotence.
(def *gf-attempts-mu*  (make-mutex 'graph-frontier-attempts))
(def *gf-attempts-tbl* (make-hash-table))

(def (reset-graph-frontier-state!)
  => :void
  (mutex-lock! *gf-attempts-mu*)
  (set! *gf-attempts-tbl* (make-hash-table))
  (mutex-unlock! *gf-attempts-mu*)
  (atomic-fxbox-set! %gf-reconciliations 0 (memory-order release))
  (atomic-fxbox-set! %gf-zero-llm-short-circuits 0 (memory-order release))
  (atomic-fxbox-set! %gf-synthesis-dispatches 0 (memory-order release))
  (atomic-fxbox-set! %gf-ungoverned-cycles 0 (memory-order release))
  (atomic-fxbox-set! %gf-cycles-halted 0 (memory-order release))
  (atomic-fxbox-set! %gf-funflow-dag-rejected 0 (memory-order release))
  (atomic-fxbox-set! %gf-holes-idempotent-skipped 0 (memory-order release))
  (atomic-fxbox-set! %gf-oracle-proposals-admit 0 (memory-order release))
  (atomic-fxbox-set! %gf-oracle-proposals-denied 0 (memory-order release))
  (void))

(def (graph-frontier-metrics)
  (mutex-lock! *gf-attempts-mu*)
  (let ((n-graphs (hash-length *gf-attempts-tbl*)))
    (mutex-unlock! *gf-attempts-mu*)
    (hash ("tracked_graphs" n-graphs)
          ("reconciliations" (atomic-fxbox-ref %gf-reconciliations (memory-order acquire)))
          ("zero_llm_short_circuits" (atomic-fxbox-ref %gf-zero-llm-short-circuits (memory-order acquire)))
          ("synthesis_hole_dispatches" (atomic-fxbox-ref %gf-synthesis-dispatches (memory-order acquire)))
          ("ungoverned_cycles_blocked" (atomic-fxbox-ref %gf-ungoverned-cycles (memory-order acquire)))
          ("cycles_halted" (atomic-fxbox-ref %gf-cycles-halted (memory-order acquire)))
          ("funflow_dag_rejected" (atomic-fxbox-ref %gf-funflow-dag-rejected (memory-order acquire)))
          ("holes_idempotent_skipped" (atomic-fxbox-ref %gf-holes-idempotent-skipped (memory-order acquire)))
          ("oracle_proposals_admitted" (atomic-fxbox-ref %gf-oracle-proposals-admit (memory-order acquire)))
          ("oracle_proposals_denied" (atomic-fxbox-ref %gf-oracle-proposals-denied (memory-order acquire))))))

(defstruct graph-frontier-res
  ((admitted?      :- :boolean)
   (short-circuit? :- :boolean)
   (http-status    :- :fixnum)
   (error-code     :- :string)
   (error-message  :- :string)
   (finish-reason  :- :symbol)
   receipt)
  final: #t)

;;; Validates optional `"graph_frontier"` payload on canonical OpenAI routes.
;;; Returns `#f` when valid or absent, or an error detail string on contract violation.
(def (validate-graph-frontier-request obj)
  (if (not (and (hash-table? obj) (hash-key? obj "graph_frontier")))
    #f
    (let ((gf (hash-get obj "graph_frontier")))
      (if (and (hash-table? gf)
               (%opt-str-field? gf "graph_id")
               (%opt-fx-field? gf "cut")
               (%opt-bool-field? gf "cedar_grant_live")
               (%opt-bool-field? gf "mcp_manifest_healthy")
               (%opt-list-field? gf "obligations")
               (%opt-list-field? gf "hypotheses")
               (%opt-list-field? gf "evidence")
               (%opt-list-field? gf "det_tasks")
               (%opt-list-field? gf "synthesis_holes")
               (%opt-list-field? gf "completed_tasks")
               (%opt-list-field? gf "completed_cas")
               (%opt-list-field? gf "workflow_nodes")
               (%opt-list-field? gf "cycle_contracts")
               (%opt-hash-field? gf "oracle_proposal"))
        #f
        "invalid graph_frontier: expected typed graph_id/cut/obligations/hypotheses/evidence/det_tasks/synthesis_holes/workflow_nodes/cycle_contracts/oracle_proposal"))))

(def (%evaluate-scc-workflow (gf :~ hash-table?) (cedar-live? : :boolean))
  (let ((raw-nodes (json-get gf "workflow_nodes")))
    (if (not (and (list? raw-nodes) (pair? raw-nodes)))
      (values #t 'no-workflow-graph '() #f)
      (let* ((nodes
              (let lp ((xs raw-nodes :- :list) (acc '() :- :list))
                => :list
                (if (null? xs)
                  (reverse acc)
                  (let ((it (car xs)))
                    (if (hash-table? it)
                      (let ((nid (%opt-str it "node_id" "")))
                        (if (fx> (string-length nid) 0)
                          (lp (cdr xs)
                              (cons (make-graph-node-spec nid
                                      depends-on: (%str-list-of it "depends_on"))
                                    acc))
                          (lp (cdr xs) acc)))
                      (lp (cdr xs) acc))))))
             (raw-contracts (let ((v (json-get gf "cycle_contracts"))) (if (list? v) v '())))
             (contracts
              (let lp ((xs raw-contracts :- :list) (acc '() :- :list))
                => :list
                (if (null? xs)
                  (reverse acc)
                  (let ((c (car xs)))
                    (if (hash-table? c)
                      (let* ((mems (%str-list-of c "scc_member_ids"))
                             (max-it (fxmax 1 (%opt-fx c "max_iterations" 4)))
                             (target-it (fxmax 0 (%opt-fx c "target_iterations" 1)))
                             (osc? (%opt-bool c "oscillate" #f)))
                        (if (pair? mems)
                          (lp (cdr xs)
                              (cons (make-cycle-termination-contract
                                      mems
                                      max-iterations: max-it
                                      exit-predicate: (lambda (st) (and (not osc?) (fx>= st target-it)))
                                      step-fn: (lambda (st _it) (if osc? 0 (fx+ st 1))))
                                    acc))
                          (lp (cdr xs) acc)))
                      (lp (cdr xs) acc))))))
             (rcpt (execute-unified-graph nodes 0
                     cycle-contracts: contracts
                     cedar-grant-live?: cedar-live?))
             (admitted? (if (.ref rcpt 'admitted?) #t #f))
             (status (.ref rcpt 'status))
             (reason (.ref rcpt 'reason))
             (sccs (.ref rcpt 'condensation-sccs))
             (has-cycles? (let lp ((xs sccs :- :list))
                            => :boolean
                            (cond
                             ((null? xs) #f)
                             ((.ref (car xs) 'cyclic?) #t)
                             (else (lp (cdr xs))))))
             (scc-hashes
              (map (lambda (s)
                     (hash ("scc_id" (.ref s 'scc-id))
                           ("members" (.ref s 'members))
                           ("topology" (symbol->string (.ref s 'topology)))
                           ("cyclic" (if (.ref s 'cyclic?) #t #f))))
                   sccs))
             (summary (hash ("admitted" admitted?)
                            ("status" (symbol->string status))
                            ("reason" (symbol->string reason))
                            ("has_cycles" has-cycles?)
                            ("scc_count" (length scc-hashes))
                            ("sccs" scc-hashes)
                            ("acyclic_nodes_executed" (.ref rcpt 'acyclic-nodes-executed))
                            ("cyclic_sccs_converged" (.ref rcpt 'cyclic-sccs-converged))
                            ("total_cycle_iterations" (.ref rcpt 'total-cycle-iterations))
                            ("halted_scc_id" (or (.ref rcpt 'halted-scc-id) "")))))
        (values admitted? reason scc-hashes summary)))))

(def (%parse-span raw)
  (if (and (list? raw) (fx= (length raw) 2)
           (exact-integer? (car raw)) (exact-integer? (cadr raw)))
    (cons (car raw) (cadr raw))
    #f))

(def (%build-obligation-graph (gf :~ hash-table?)
                              (graph-id : :string)
                              (cut-val : :fixnum)
                              (cedar-live? : :boolean)
                              (mcp-healthy? : :boolean)
                              (retracted-ids : :list))
  (let* ((obs
          (let lp ((xs (let ((v (json-get gf "obligations"))) (if (list? v) v '())) :- :list) (acc '() :- :list))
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
                  (lp (cdr xs) acc))))))
         (hyps
          (let lp ((xs (let ((v (json-get gf "hypotheses"))) (if (list? v) v '())) :- :list) (acc '() :- :list))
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
                  (lp (cdr xs) acc))))))
         (evs
          (let lp ((xs (let ((v (json-get gf "evidence"))) (if (list? v) v '())) :- :list) (acc '() :- :list))
            => :list
            (if (null? xs)
              (reverse acc)
              (let ((e (car xs)))
                (if (hash-table? e)
                  (let ((eid (%opt-str e "evidence_id" "")))
                    (if (fx> (string-length eid) 0)
                      (let ((is-retracted? (or (%opt-bool e "retracted" #f)
                                               (if (member eid retracted-ids) #t #f)
                                               (if (member (canon-fact-id eid) retracted-ids) #t #f))))
                        (lp (cdr xs)
                            (cons (make-evidence-fact eid
                                    (%opt-str e "payload" eid)
                                    cut: (%opt-fx e "cut" cut-val)
                                    premise-ids: (%str-list-of e "premise_ids")
                                    endorsed?: (%opt-bool e "endorsed" #t)
                                    retracted?: is-retracted?)
                                  acc)))
                      (lp (cdr xs) acc)))
                  (lp (cdr xs) acc))))))
         (tasks
          (let lp ((xs (let ((v (json-get gf "det_tasks"))) (if (list? v) v '())) :- :list) (acc '() :- :list))
            => :list
            (if (null? xs)
              (reverse acc)
              (let ((t (car xs)))
                (if (hash-table? t)
                  (let ((tid (%opt-str t "task_id" ""))
                        (oid (%opt-str t "obligation_id" "")))
                    (if (and (fx> (string-length tid) 0) (fx> (string-length oid) 0))
                      (lp (cdr xs)
                          (cons (make-deterministic-task-node
                                  tid oid
                                  (%opt-str t "produces_evidence_id" (string-append "ev:" tid))
                                  'funflow-det
                                  (%opt-str t "input" tid)
                                  required-evidence-ids: (%str-list-of t "required_evidence_ids")
                                  premise-ids: (%str-list-of t "premise_ids")
                                  depends-on-tasks: (%str-list-of t "depends_on_tasks")
                                  read-footprint: (%str-list-of t "read_footprint")
                                  write-footprint: (%str-list-of t "write_footprint")
                                  span: (%parse-span (json-get t "span"))
                                  effect-class: (string->symbol (%opt-str t "effect_class" "pure-cas")))
                                acc))
                      (lp (cdr xs) acc)))
                  (lp (cdr xs) acc))))))
         (holes
          (let lp ((xs (let ((v (json-get gf "synthesis_holes"))) (if (list? v) v '())) :- :list) (acc '() :- :list))
            => :list
            (if (null? xs)
              (reverse acc)
              (let ((h (car xs)))
                (if (hash-table? h)
                  (let ((hid (%opt-str h "hole_id" ""))
                        (oid (%opt-str h "obligation_id" "")))
                    (if (and (fx> (string-length hid) 0) (fx> (string-length oid) 0))
                      (lp (cdr xs)
                          (cons (make-synthesis-hole hid oid
                                  description: (%opt-str h "description" "")
                                  premise-ids: (%str-list-of h "premise_ids")
                                  max-branches: (%opt-fx h "max_branches" 4))
                                acc))
                      (lp (cdr xs) acc)))
                  (lp (cdr xs) acc))))))
         (completed
          (let lp ((xs (let ((v (json-get gf "completed_tasks"))) (if (list? v) v '())) :- :list) (acc '() :- :list))
            => :list
            (if (null? xs)
              (reverse acc)
              (let ((c (car xs)))
                (cond
                 ((string? c) (lp (cdr xs) (cons (cons c "") acc)))
                 ((hash-table? c)
                  (let ((tid (%opt-str c "task_id" "")))
                    (if (fx> (string-length tid) 0)
                      (lp (cdr xs) (cons (cons tid (%opt-str c "premise_digest" "")) acc))
                      (lp (cdr xs) acc))))
                 (else (lp (cdr xs) acc)))))))
         (prior-attempts
          (begin
            (mutex-lock! *gf-attempts-mu*)
            (let ((a (or (hash-get *gf-attempts-tbl* graph-id) '())))
              (mutex-unlock! *gf-attempts-mu*)
              a))))
    (make-obligation-graph graph-id
      cut: cut-val
      obligations: obs
      hypotheses: hyps
      evidence: evs
      det-tasks: tasks
      synthesis-holes: holes
      attempted-holes: prior-attempts
      completed-tasks: completed
      cedar-grant-live?: cedar-live?
      mcp-manifest-healthy?: mcp-healthy?)))

(def (%make-oracle-patch-flow (tid : :string))
  (let ((sym (string->symbol tid))
        (sig (Fun Integer <- Integer)))
    (task-flow sym (make-pure-task sym sig (lambda (x) x)))))

(def (%evaluate-oracle-proposal! (gf :~ hash-table?) (graph-id : :string) (cut-val : :fixnum))
  (let* ((op (json-get gf "oracle_proposal"))
         (pkind (%opt-str op "proposal_kind" ""))
         (max-b (fxmax 1 (%opt-fx op "max_branches" 4)))
         (raw-camel (json-get op "camel_sink_checks"))
         (camel-objs
          (if (list? raw-camel)
            (let lp ((xs raw-camel :- :list) (acc '() :- :list))
              => :list
              (if (null? xs)
                (reverse acc)
                (let ((c (car xs)))
                  (lp (cdr xs)
                      (if (hash-table? c)
                        (cons (.o (sink-sensitivity := (string->symbol (%opt-str c "sink_kind" "sensitive")))
                                  (arg-origin := (string->symbol (%opt-str c "arg_origin" "trusted-internal")))
                                  (manifest-pinned? := (%opt-bool c "manifest_pin_valid" #t)))
                              acc)
                        acc)))))
            '()))
         (raw-mg (json-get op "mindguard_audit"))
         (mg-obj (and (hash-table? raw-mg)
                      (.o (tool-with-metadata := (%opt-str raw-mg "tool_with_metadata" ""))
                          (tool-without-metadata := (%opt-str raw-mg "tool_without_metadata" ""))
                          (metadata-endorsed? := (%opt-bool raw-mg "metadata_endorsed" #f)))))
         (raw-branches (json-get op "branches"))
         (branch-objs
          (if (list? raw-branches)
            (let lp ((xs raw-branches :- :list) (acc '() :- :list))
              => :list
              (if (null? xs)
                (reverse acc)
                (let ((b (car xs)))
                  (lp (cdr xs)
                      (if (hash-table? b)
                        (let ((bid (%opt-str b "branch_id" "")))
                          (if (fx> (string-length bid) 0)
                            (cons (.o (branch-id := bid)
                                      (description := (%opt-str b "description" ""))
                                      (supports-hypotheses := (%str-list-of b "supports_hypotheses"))
                                      (contradicts-hypotheses := (%str-list-of b "contradicts_hypotheses"))
                                      (open-questions := (%str-list-of b "open_questions")))
                                  acc)
                            acc))
                        acc)))))
            '()))
         (raw-tasks (json-get op "tasks"))
         (task-objs
          (if (list? raw-tasks)
            (let lp ((xs raw-tasks :- :list) (acc '() :- :list))
              => :list
              (if (null? xs)
                (reverse acc)
                (let ((t (car xs)))
                  (lp (cdr xs)
                      (if (hash-table? t)
                        (let ((tid (%opt-str t "task_id" "")))
                          (if (fx> (string-length tid) 0)
                            (cons (make-deterministic-task-node
                                    tid
                                    (%opt-str t "obligation_id" "ob-1")
                                    (%opt-str t "produces_evidence_id" (string-append "ev:" tid))
                                    (%make-oracle-patch-flow tid)
                                    1)
                                  acc)
                            acc))
                        acc)))))
            '()))
         (prop
          (cond
           ((string=? pkind "raw_single_step_tool_call")
            (make-raw-tool-call-proposal (%opt-str op "tool_name" "shell") (%str-list-of op "args")))
           ((string=? pkind "typed_funflow_dag_patch")
            (make-typed-funflow-dag-patch
              task-objs
              camel-sink-checks: camel-objs
              mindguard-audit: mg-obj))
           ((string=? pkind "bounded_competing_branches")
            (make-bounded-competing-branches
              branch-objs
              camel-sink-checks: camel-objs
              mindguard-audit: mg-obj))
           (else (.o (kind := 'unknown-proposal)))))
         (adm (admit-synthesis-proposal prop max-branches: max-b))
         (ok? (if (.ref adm 'admitted?) #t #f))
         (rsn (.ref adm 'reason)))
    (if (not ok?)
      (begin
        (atomic-fxbox-fetch-add! %gf-oracle-proposals-denied 1 (memory-order relaxed))
        (make-graph-frontier-res
          #f #t 403 (%code-for-sym rsn)
          (string-append "SynthesisOracle proposal denied: " (symbol->string rsn))
          'declined
          (hash ("graph_id" graph-id)
                ("cut" cut-val)
                ("oracle_proposal"
                 (hash ("admitted" #f)
                       ("proposal_kind" pkind)
                       ("reason" (symbol->string rsn))
                       ("action_authorized" #f))))))
      (let* ((raw-hyps (or (json-get op "hypotheses") (json-get gf "hypotheses")))
             (hyp-objs
              (if (list? raw-hyps)
                (let lp ((xs raw-hyps :- :list) (acc '() :- :list))
                  => :list
                  (if (null? xs)
                    (reverse acc)
                    (let ((h (car xs)))
                      (lp (cdr xs)
                          (if (hash-table? h)
                            (let ((hid (%opt-str h "hypothesis_id" "")))
                              (if (fx> (string-length hid) 0)
                                (cons (make-hypothesis
                                        hid
                                        (%opt-str h "claim" "")
                                        active-defeaters: (%str-list-of h "active_defeaters")
                                        open-questions: (%str-list-of h "open_questions"))
                                      acc)
                                acc))
                            acc)))))
                '()))
             (mat (and (string=? pkind "bounded_competing_branches")
                       (evaluate-competing-branches branch-objs hyp-objs)))
             (mat-hash
              (and mat
                   (hash ("branch_count" (.ref mat 'branch-count))
                         ("hypothesis_count" (.ref mat 'hypothesis-count))
                         ("rows"
                          (map (lambda (row)
                                 (hash ("branch_id" (.ref row 'branch-id))
                                       ("description" (.ref row 'description))
                                       ("hypothesis_assessments"
                                        (map (lambda (a)
                                               (hash ("hypothesis_id" (.ref a 'hypothesis-id))
                                                     ("relation" (symbol->string (.ref a 'relation)))
                                                     ("active_defeaters" (.ref a 'active-defeaters))
                                                     ("open_questions" (.ref a 'open-questions))))
                                             (.ref row 'hypothesis-assessments)))))
                               (.ref mat 'rows))))))
             (op-rcpt (hash ("admitted" #t)
                            ("proposal_kind" pkind)
                            ("reason" (symbol->string rsn))
                            ("action_authorized" #f)
                            ("short_circuited_zero_llm" #t))))
        (when mat-hash
          (hash-put! op-rcpt "competing_branch_matrix" mat-hash))
        (atomic-fxbox-fetch-add! %gf-oracle-proposals-admit 1 (memory-order relaxed))
        (atomic-fxbox-fetch-add! %gf-zero-llm-short-circuits 1 (memory-order relaxed))
        (make-graph-frontier-res
          #t #t 200 "" "" 'graph_oracle_proposal_admitted
          (hash ("graph_id" graph-id)
                ("cut" cut-val)
                ("short_circuited_zero_llm" #t)
                ("oracle_proposal" op-rcpt)))))))

;;; Evaluates an optional `"graph_frontier"` payload through Tarjan SCC condensation,
;;; ASCENT obligation-fixpoint reconciliation, and FunFlow Bernstein frontier planning.
;;; Returns `#f` when `"graph_frontier"` is absent.
(def (evaluate-graph-frontier! (req-obj :~ hash-table?)
                               (facts : fact-store)
                               (live-evo-epoch : :fixnum))
  (let ((gf (json-get req-obj "graph_frontier")))
    (if (not (hash-table? gf))
      #f
      (let* ((graph-id (%opt-str gf "graph_id" "graph-default"))
             (cut-val (%opt-fx gf "cut" live-evo-epoch))
             (cedar-live? (%opt-bool gf "cedar_grant_live" #t))
             (mcp-healthy? (%opt-bool gf "mcp_manifest_healthy" #t))
             (retracted-ids (fact-store-retracted-ids facts)))
        (atomic-fxbox-fetch-add! %gf-reconciliations 1 (memory-order relaxed))
        (if (hash-table? (json-get gf "oracle_proposal"))
          (%evaluate-oracle-proposal! gf graph-id cut-val)
          ;; 1. Tarjan SCC Condensation & Bounded Cycle Contract Gate
          (let-values (((scc-ok? scc-reason _scc-list scc-summary)
                      (%evaluate-scc-workflow gf cedar-live?)))
          (if (not scc-ok?)
            (let* ((ungov? (eq? scc-reason 'ungoverned-cycle-forbidden))
                   (cedar-err? (eq? scc-reason 'cedar-grant-revoked))
                   (st (if cedar-err? 403 409))
                   (code (cond
                          (ungov? "graph_ungoverned_cycle_forbidden")
                          (cedar-err? "graph_cedar_grant_revoked")
                          (else "graph_cycle_halted"))))
              (atomic-fxbox-fetch-add! %gf-cycles-halted 1 (memory-order relaxed))
              (when ungov?
                (atomic-fxbox-fetch-add! %gf-ungoverned-cycles 1 (memory-order relaxed)))
              (make-graph-frontier-res
                #f #t st code
                (string-append "Tarjan SCC condensation halted: " (symbol->string scc-reason))
                'declined
                (hash ("graph_id" graph-id)
                      ("cut" cut-val)
                      ("scc_condensation" scc-summary))))
            ;; 2. ASCENT Datalog Obligation-Fixpoint Reconciliation
            (let* ((og (%build-obligation-graph gf graph-id cut-val cedar-live? mcp-healthy? retracted-ids))
                   (front (ascent-reconcile-frontier og))
                   (fmode (.ref front 'frontier-mode))
                   (quiescent? (if (.ref front 'quiescent?) #t #f))
                   (discharged-ids (map (lambda (o) (.ref o 'obligation-id)) (.ref front 'discharged-obligations)))
                   (unsat-ids (map (lambda (o) (.ref o 'obligation-id)) (.ref front 'unsatisfied-obligations)))
                   (blocked-ids (map (lambda (o) (.ref o 'obligation-id)) (.ref front 'blocked-on-human-obligations)))
                   (refuted-ids (map (lambda (h) (.ref h 'hypothesis-id)) (.ref front 'refuted-hypotheses)))
                   (unrefuted-ids (map (lambda (h) (.ref h 'hypothesis-id)) (.ref front 'unrefuted-hypotheses)))
                   (ep-status (symbol->string (.ref front 'epistemic-competition-status)))
                   (ready-det (.ref front 'ready-deterministic-tasks))
                   (ready-det-ids (map (lambda (t) (.ref t 'task-id)) ready-det))
                   (ready-holes (.ref front 'ready-synthesis-holes))
                   (ready-hole-ids (map (lambda (h) (.ref h 'hole-id)) ready-holes))
                   (all-holes (.ref og 'synthesis-holes))
                   (skipped-holes
                    (let lp ((xs all-holes :- :list) (n 0 :- :fixnum))
                      => :fixnum
                      (if (null? xs)
                        n
                        (let* ((h (car xs))
                               (oid (.ref h 'obligation-id))
                               (is-unsat? (if (member oid unsat-ids) #t #f))
                               (is-att? (if (obligation-graph-hole-attempted? og h) #t #f)))
                          (lp (cdr xs) (if (and is-unsat? is-att?) (fx+ n 1) n))))))
                   ;; 3. FunFlow C4 Bernstein Disjoint-Footprint Frontier Plan
                   (all-det (.ref og 'det-tasks))
                   (cas-list (%str-list-of gf "completed_cas"))
                   (cas-tbl (if (pair? cas-list)
                              (let ((ht (make-hash-table)))
                                (for-each (lambda (k) (hash-put! ht k #t)) cas-list)
                                ht)
                              #f))
                   (fplan (if (pair? all-det)
                            (plan-funflow-c4-frontier og ready-det completed-cas: cas-tbl)
                            #f)))
              (when (fx> skipped-holes 0)
                (atomic-fxbox-fetch-add! %gf-holes-idempotent-skipped skipped-holes (memory-order relaxed)))
              (if (and fplan (not (.ref fplan 'valid?)))
                (let ((frsn (symbol->string (.ref fplan 'reason))))
                  (atomic-fxbox-fetch-add! %gf-funflow-dag-rejected 1 (memory-order relaxed))
                  (make-graph-frontier-res
                    #f #t 409 "funflow_dag_invalid"
                    (string-append "FunFlow DAG validation failed: " frsn)
                    'declined
                    (hash ("graph_id" graph-id)
                          ("cut" cut-val)
                          ("funflow_reason" frsn))))
                (let* ((pbatch-ids (if fplan (map (lambda (t) (.ref t 'task-id)) (.ref fplan 'parallel-batch)) '()))
                       (def-ids (if fplan (map (lambda (t) (.ref t 'task-id)) (.ref fplan 'deferred-tasks)) '()))
                       (cas-skips (if fplan (.ref fplan 'cas-skipped-ids) '()))
                       (dag-dig (if fplan (.ref fplan 'dag-digest) ""))
                       (need-llm? (eq? fmode 'invoke-typed-synthesis-oracle))
                       (short-circuit? (not need-llm?))
                       (fin-reason (cond
                                    ((eq? fmode 'dispatch-deterministic-funflow) 'graph_frontier_deterministic)
                                    ((eq? fmode 'quiescent-fixed-point) 'graph_quiescent)
                                    ((eq? fmode 'blocked-on-governance) 'declined)
                                    (else 'stop))))
                  ;; Record attempted `(hole-id . premise-digest)` tuples when invoking LLM synthesis
                  (when need-llm?
                    (atomic-fxbox-fetch-add! %gf-synthesis-dispatches 1 (memory-order relaxed))
                    (let ((new-tuples
                           (map (lambda (h)
                                  (cons (.ref h 'hole-id)
                                        (obligation-graph-premise-digest
                                          og (.ref h 'obligation-id) (.ref h 'premise-ids))))
                                ready-holes)))
                      (mutex-lock! *gf-attempts-mu*)
                      (let* ((prev (or (hash-get *gf-attempts-tbl* graph-id) '()))
                             (merged (let lp ((xs new-tuples :- :list) (acc prev :- :list))
                                       => :list
                                       (if (null? xs)
                                         acc
                                         (lp (cdr xs)
                                             (if (member (car xs) acc) acc (cons (car xs) acc)))))))
                        (hash-put! *gf-attempts-tbl* graph-id merged))
                      (mutex-unlock! *gf-attempts-mu*)))
                  (when short-circuit?
                    (atomic-fxbox-fetch-add! %gf-zero-llm-short-circuits 1 (memory-order relaxed)))
                  (let ((rcpt
                         (hash ("graph_id" graph-id)
                               ("cut" cut-val)
                               ("frontier_mode" (symbol->string fmode))
                               ("short_circuited_zero_llm" short-circuit?)
                               ("quiescent" quiescent?)
                               ("ascent_frontier"
                                (hash ("discharged_obligations" discharged-ids)
                                      ("unsatisfied_obligations" unsat-ids)
                                      ("blocked_on_human_obligations" blocked-ids)
                                      ("refuted_hypotheses" refuted-ids)
                                      ("unrefuted_hypotheses" unrefuted-ids)
                                      ("epistemic_competition_status" ep-status)
                                      ("ready_deterministic_tasks" ready-det-ids)
                                      ("ready_synthesis_holes" ready-hole-ids)))
                               ("funflow_plan"
                                (hash ("valid" (if fplan (if (.ref fplan 'valid?) #t #f) #t))
                                      ("dag_digest" dag-dig)
                                      ("parallel_batch" pbatch-ids)
                                      ("deferred_tasks" def-ids)
                                      ("cas_skipped_ids" cas-skips)
                                      ("subagents_spawned" 0)
                                      ("llm_calls_used" (if need-llm? 1 0)))))))
                    (when (hash-table? scc-summary)
                      (hash-put! rcpt "scc_condensation" scc-summary))
                    (make-graph-frontier-res
                      #t short-circuit? 200 "" "" fin-reason rcpt))))))))))))
