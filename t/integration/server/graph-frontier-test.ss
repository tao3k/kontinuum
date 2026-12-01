;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit tests for `server/graph-frontier.ss`: deterministic-first zero-LLM
;;; precedence, FunFlow Bernstein disjoint-footprint & span wave admission,
;;; Tarjan SCC condensation with bounded cycle contracts, relational
;;; `(hole_id, premise_digest)` idempotence, and bi-temporal retraction
;;; propagation into ASCENT obligation reconciliation.

(import :std/test
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/graph-frontier)

(export graph-frontier-test)

(def graph-frontier-test
  (test-suite "Post-ReAct Graph-Engine Control Plane (Tarjan SCC + ASCENT + FunFlow)"
    (test-case "Validates request schema and enforces deterministic-first zero-LLM precedence"
      (reset-graph-frontier-state!)
      (let* ((facts (make-live-fact-store))
             (bad1 (hash ("graph_frontier" "not-an-object")))
             (bad2 (hash ("graph_frontier" (hash ("obligations" 42)))))
             (req (hash ("graph_frontier"
                         (hash ("graph_id" "g-det-first")
                               ("obligations"
                                (list (hash ("obligation_id" "ob-1")
                                            ("required_evidence_ids" '("ev-1")))))
                               ("det_tasks"
                                (list (hash ("task_id" "t-det-1")
                                            ("obligation_id" "ob-1")
                                            ("produces_evidence_id" "ev-1")
                                            ("read_footprint" '("src/a.ss")))))
                               ("synthesis_holes"
                                (list (hash ("hole_id" "h-synth-1")
                                            ("obligation_id" "ob-1")
                                            ("description" "Synthesize patch"))))))))
             (_ (check (string? (validate-graph-frontier-request bad1)) => #t))
             (_ (check (string? (validate-graph-frontier-request bad2)) => #t))
             (_ (check (validate-graph-frontier-request req) => #f))
             (res (evaluate-graph-frontier! req facts 1))
             (rcpt (graph-frontier-res-receipt res))
             (asc (hash-get rcpt "ascent_frontier"))
             (ff (hash-get rcpt "funflow_plan")))
        (check (graph-frontier-res? res) => #t)
        (check (graph-frontier-res-admitted? res) => #t)
        (check (graph-frontier-res-short-circuit? res) => #t)
        (check (graph-frontier-res-finish-reason res) => 'graph_frontier_deterministic)
        (check (hash-get rcpt "frontier_mode") => "dispatch-deterministic-funflow")
        (check (hash-get rcpt "short_circuited_zero_llm") => #t)
        (check (hash-get asc "ready_deterministic_tasks") => '("t-det-1"))
        (check (hash-get asc "ready_synthesis_holes") => '())
        (check (hash-get ff "parallel_batch") => '("t-det-1"))
        (check (hash-get ff "llm_calls_used") => 0)
        (check (hash-get ff "subagents_spawned") => 0)))

    (test-case "Plans FunFlow Bernstein disjoint-footprint & span parallel waves"
      (reset-graph-frontier-state!)
      (let* ((facts (make-live-fact-store))
             (req (hash ("graph_frontier"
                         (hash ("graph_id" "g-bernstein")
                               ("obligations"
                                (list (hash ("obligation_id" "ob-wave")
                                            ("required_evidence_ids" '("ev-1" "ev-2" "ev-3" "ev-4")))))
                               ("det_tasks"
                                (list (hash ("task_id" "t-read-1")
                                            ("obligation_id" "ob-wave")
                                            ("produces_evidence_id" "ev-1")
                                            ("read_footprint" '("a.ss"))
                                            ("span" '(1 10)))
                                      (hash ("task_id" "t-read-2")
                                            ("obligation_id" "ob-wave")
                                            ("produces_evidence_id" "ev-2")
                                            ("read_footprint" '("a.ss" "b.ss"))
                                            ("span" '(10 20)))
                                      (hash ("task_id" "t-write-conflict")
                                            ("obligation_id" "ob-wave")
                                            ("produces_evidence_id" "ev-3")
                                            ("write_footprint" '("a.ss"))
                                            ("span" '(30 40)))
                                      (hash ("task_id" "t-span-overlap")
                                            ("obligation_id" "ob-wave")
                                            ("produces_evidence_id" "ev-4")
                                            ("write_footprint" '("c.ss"))
                                            ("span" '(5 15)))))))))
             (res (evaluate-graph-frontier! req facts 2))
             (ff (hash-get (graph-frontier-res-receipt res) "funflow_plan"))
             (pbatch (hash-get ff "parallel_batch"))
             (deferred (hash-get ff "deferred_tasks")))
        (check (graph-frontier-res-admitted? res) => #t)
        (check (graph-frontier-res-short-circuit? res) => #t)
        (check (if (member "t-read-1" pbatch) #t #f) => #t)
        (check (if (member "t-read-2" pbatch) #t #f) => #t)
        (check (if (member "t-write-conflict" deferred) #t #f) => #t)
        (check (if (member "t-span-overlap" deferred) #t #f) => #t)
        (check (string-prefix? (hash-get ff "dag_digest") "sha256:") => #t)))

    (test-case "Enforces Tarjan SCC condensation and bounded cycle termination contracts"
      (reset-graph-frontier-state!)
      (let* ((facts (make-live-fact-store))
             (cyclic-nodes (list (hash ("node_id" "A") ("depends_on" '("B")))
                                 (hash ("node_id" "B") ("depends_on" '("A")))))
             ;; 1. Ungoverned cycle -> fail-closed HTTP 409
             (req-ungov (hash ("graph_frontier"
                               (hash ("graph_id" "g-scc-ungov")
                                     ("workflow_nodes" cyclic-nodes)))))
             (r-ungov (evaluate-graph-frontier! req-ungov facts 1))
             ;; 2. Governed cycle with converging contract -> admitted
             (req-conv (hash ("graph_frontier"
                              (hash ("graph_id" "g-scc-conv")
                                    ("workflow_nodes" cyclic-nodes)
                                    ("cycle_contracts"
                                     (list (hash ("scc_member_ids" '("A" "B"))
                                                 ("max_iterations" 4)
                                                 ("target_iterations" 2)
                                                 ("oscillate" #f))))))))
             (r-conv (evaluate-graph-frontier! req-conv facts 1))
             (scc-conv (hash-get (graph-frontier-res-receipt r-conv) "scc_condensation"))
             ;; 3. Governed cycle with oscillating contract -> fail-closed HTTP 409
             (req-osc (hash ("graph_frontier"
                             (hash ("graph_id" "g-scc-osc")
                                   ("workflow_nodes" cyclic-nodes)
                                   ("cycle_contracts"
                                    (list (hash ("scc_member_ids" '("A" "B"))
                                                ("max_iterations" 3)
                                                ("target_iterations" 1)
                                                ("oscillate" #t))))))))
             (r-osc (evaluate-graph-frontier! req-osc facts 1))
             ;; 4. Revoked Cedar grant on cyclic workflow -> fail-closed HTTP 403
             (req-cedar (hash ("graph_frontier"
                               (hash ("graph_id" "g-scc-cedar")
                                     ("cedar_grant_live" #f)
                                     ("workflow_nodes" cyclic-nodes)
                                     ("cycle_contracts"
                                      (list (hash ("scc_member_ids" '("A" "B"))
                                                  ("max_iterations" 4)
                                                  ("target_iterations" 1))))))))
             (r-cedar (evaluate-graph-frontier! req-cedar facts 1)))
        (check (graph-frontier-res-admitted? r-ungov) => #f)
        (check (graph-frontier-res-http-status r-ungov) => 409)
        (check (graph-frontier-res-error-code r-ungov) => "graph_ungoverned_cycle_forbidden")
        (check (graph-frontier-res-admitted? r-conv) => #t)
        (check (hash-get scc-conv "has_cycles") => #t)
        (check (length (hash-get scc-conv "cyclic_sccs_converged")) => 1)
        (check (graph-frontier-res-admitted? r-osc) => #f)
        (check (graph-frontier-res-http-status r-osc) => 409)
        (check (graph-frontier-res-error-code r-osc) => "graph_cycle_halted")
        (check (graph-frontier-res-admitted? r-cedar) => #f)
        (check (graph-frontier-res-http-status r-cedar) => 403)
        (check (graph-frontier-res-error-code r-cedar) => "graph_cedar_grant_revoked")))

    (test-case "Enforces relational (hole_id, premise_digest) idempotence across requests"
      (reset-graph-frontier-state!)
      (let* ((facts (make-live-fact-store))
             (mk-req (lambda (evs)
                       (hash ("graph_frontier"
                              (hash ("graph_id" "g-hole-idem")
                                    ("obligations"
                                     (list (hash ("obligation_id" "ob-syn")
                                                 ("required_evidence_ids" '("ev-target")))))
                                    ("evidence" evs)
                                    ("synthesis_holes"
                                     (list (hash ("hole_id" "h-1")
                                                 ("obligation_id" "ob-syn")
                                                 ("premise_ids" '("ev-seed"))
                                                 ("description" "Generate candidate")))))))))
             ;; 1st call: hole unattempted -> invokes LLM synthesis
             (r1 (evaluate-graph-frontier! (mk-req '()) facts 1))
             (rc1 (graph-frontier-res-receipt r1))
             ;; 2nd call: identical premises -> skipped by idempotence -> zero-LLM quiescent
             (r2 (evaluate-graph-frontier! (mk-req '()) facts 1))
             (rc2 (graph-frontier-res-receipt r2))
             ;; 3rd call: new premise evidence changes premise_digest -> re-enables synthesis
             (r3 (evaluate-graph-frontier!
                   (mk-req (list (hash ("evidence_id" "ev-seed")
                                       ("payload" "new-observation-v2"))))
                   facts 2))
             (rc3 (graph-frontier-res-receipt r3))
             (m (graph-frontier-metrics)))
        (check (graph-frontier-res-short-circuit? r1) => #f)
        (check (hash-get rc1 "frontier_mode") => "invoke-typed-synthesis-oracle")
        (check (hash-get (hash-get rc1 "ascent_frontier") "ready_synthesis_holes") => '("h-1"))
        (check (hash-get (hash-get rc1 "funflow_plan") "llm_calls_used") => 1)
        (check (graph-frontier-res-short-circuit? r2) => #t)
        (check (hash-get rc2 "frontier_mode") => "quiescent-fixed-point")
        (check (hash-get (hash-get rc2 "ascent_frontier") "ready_synthesis_holes") => '())
        (check (hash-get (hash-get rc2 "funflow_plan") "llm_calls_used") => 0)
        (check (graph-frontier-res-short-circuit? r3) => #f)
        (check (hash-get rc3 "frontier_mode") => "invoke-typed-synthesis-oracle")
        (check (hash-get m "holes_idempotent_skipped") => 1)
        (check (hash-get m "synthesis_hole_dispatches") => 2)))

    (test-case "Propagates live bi-temporal fact retractions and preserves competing hypotheses"
      (reset-graph-frontier-state!)
      (let* ((facts (make-live-fact-store))
             (mk-req (lambda (extra-ev)
                       (hash ("graph_frontier"
                              (hash ("graph_id" "g-bitemp-retract")
                                    ("obligations"
                                     (list (hash ("obligation_id" "ob-child")
                                                 ("required_evidence_ids" '("ev-core")))
                                           (hash ("obligation_id" "ob-parent")
                                                 ("depends_on" '("ob-child")))))
                                    ("evidence"
                                     (cons (hash ("evidence_id" "ev-core") ("payload" "ok"))
                                           extra-ev))
                                    ("hypotheses"
                                     (list (hash ("hypothesis_id" "hyp-a")
                                                 ("claim" "Root cause A"))
                                           (hash ("hypothesis_id" "hyp-b")
                                                 ("claim" "Root cause B")
                                                 ("contradicting_evidence_ids" '("ev-contra-b"))))))))))
             ;; Before retraction: both obligations discharged; both hypotheses unrefuted (open-competition)
             (r1 (evaluate-graph-frontier! (mk-req '()) facts 1))
             (a1 (hash-get (graph-frontier-res-receipt r1) "ascent_frontier"))
             ;; Retract ev-core in live bi-temporal fact-store & add counter-evidence for hyp-b
             (_ (fact-store-upsert! facts "ev-core" #f #f "retracted" 10 10))
             (r2 (evaluate-graph-frontier!
                   (mk-req (list (hash ("evidence_id" "ev-contra-b") ("payload" "refutes-b"))))
                   facts 2))
             (a2 (hash-get (graph-frontier-res-receipt r2) "ascent_frontier")))
        (check (hash-get a1 "unsatisfied_obligations") => '())
        (check (if (member "ob-parent" (hash-get a1 "discharged_obligations")) #t #f) => #t)
        (check (hash-get a1 "epistemic_competition_status") => "open-competition")
        (check (hash-get a1 "refuted_hypotheses") => '())
        (check (if (member "ob-child" (hash-get a2 "unsatisfied_obligations")) #t #f) => #t)
        (check (if (member "ob-parent" (hash-get a2 "unsatisfied_obligations")) #t #f) => #t)
        (check (hash-get a2 "discharged_obligations") => '())
        (check (hash-get a2 "refuted_hypotheses") => '("hyp-b"))
        (check (hash-get a2 "unrefuted_hypotheses") => '("hyp-a"))))))
