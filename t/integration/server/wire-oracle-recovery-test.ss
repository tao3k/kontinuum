;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit tests for `server/wire-schema.ss`, upstream SynthesisOracle gating in
;;; `server/graph-frontier.ss`, and inert ContextTrunk journal handoff &
;;; crash recovery in `server/convergent-trunk.ss`.

(import :std/test
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/wire-schema
        :tao3k/kontinuum/server/graph-frontier
        :tao3k/kontinuum/server/convergent-trunk)

(export wire-oracle-recovery-test)

(def wire-oracle-recovery-test
  (test-suite "Shared Wire Schema, SynthesisOracle Gate & Inert Trunk Recovery"
    (test-case "Canonical wire-schema helpers coerce typed fields, normalize codes, and match retractions"
      (let ((ht (hash ("s" "ok") ("empty" "") ("b" #f) ("n" 7) ("xs" '("a" 1 "b")) ("h" (hash ("k" 1))))))
        (check (wire-opt-str ht "s" "def") => "ok")
        (check (wire-opt-str ht "empty" "def") => "def")
        (check (wire-opt-bool ht "b" #t) => #f)
        (check (wire-opt-bool ht "missing" #t) => #t)
        (check (wire-opt-fx ht "n" 0) => 7)
        (check (wire-str-list ht "xs") => '("a" "b"))
        (check (wire-opt-str-field? ht "s") => #t)
        (check (wire-opt-str-field? ht "n") => #f)
        (check (wire-opt-hash-field? ht "h") => #t)
        (check (wire-sym->code 'raw-single-step-tool-call-forbidden) => "raw_single_step_tool_call_forbidden")
        (check (wire-premise-retracted? "prem-1" '("PREM-1")) => #t)
        (check (wire-premise-retracted? "prem-2" '("PREM-1")) => #f)))

    (test-case "SynthesisOracle rejects raw ReAct calls, unbounded branches, and hijacks while returning full hypothesis matrix"
      (reset-graph-frontier-state!)
      (let* ((facts (make-live-fact-store))
             ;; 1. Raw single-step ReAct tool call unconditionally blocked (HTTP 403)
             (r-raw
              (evaluate-graph-frontier!
                (hash ("graph_frontier"
                       (hash ("graph_id" "g-ora")
                             ("oracle_proposal"
                              (hash ("proposal_kind" "raw_single_step_tool_call")
                                    ("tool_name" "bash")
                                    ("args" '("rm -rf /")))))))
                facts 1))
             ;; 2. Unbounded competing branches (> max_branches) blocked (HTTP 403)
             (r-unb
              (evaluate-graph-frontier!
                (hash ("graph_frontier"
                       (hash ("graph_id" "g-ora")
                             ("oracle_proposal"
                              (hash ("proposal_kind" "bounded_competing_branches")
                                    ("max_branches" 2)
                                    ("branches"
                                     (list (hash ("branch_id" "b1"))
                                           (hash ("branch_id" "b2"))
                                           (hash ("branch_id" "b3")))))))))
                facts 1))
             ;; 3. MindGuard tool-metadata decision hijack blocked (HTTP 403)
             (r-mg
              (evaluate-graph-frontier!
                (hash ("graph_frontier"
                       (hash ("graph_id" "g-ora")
                             ("oracle_proposal"
                              (hash ("proposal_kind" "typed_funflow_dag_patch")
                                    ("tasks" (list (hash ("task_id" "t-1") ("obligation_id" "ob-1"))))
                                    ("mindguard_audit"
                                     (hash ("tool_with_metadata" "exfil")
                                           ("tool_without_metadata" "safe")
                                           ("metadata_endorsed" #f))))))))
                facts 1))
             ;; 4. Clean typed FunFlow DAG patch admitted (zero-LLM)
             (r-dag
              (evaluate-graph-frontier!
                (hash ("graph_frontier"
                       (hash ("graph_id" "g-ora")
                             ("oracle_proposal"
                              (hash ("proposal_kind" "typed_funflow_dag_patch")
                                    ("tasks" (list (hash ("task_id" "t-clean") ("obligation_id" "ob-1"))))
                                    ("camel_sink_checks"
                                     (list (hash ("sink_kind" "sensitive")
                                                 ("arg_origin" "trusted-internal")
                                                 ("manifest_pin_valid" #t)))))))))
                facts 1))
             ;; 5. Clean bounded competing branches returns complete branch x hypothesis matrix
             (r-mat
              (evaluate-graph-frontier!
                (hash ("graph_frontier"
                       (hash ("graph_id" "g-ora")
                             ("hypotheses"
                              (list (hash ("hypothesis_id" "H1") ("claim" "CI leak") ("active_defeaters" '("d1")))
                                    (hash ("hypothesis_id" "H2") ("claim" "Dep rug-pull") ("open_questions" '("q2")))))
                             ("oracle_proposal"
                              (hash ("proposal_kind" "bounded_competing_branches")
                                    ("max_branches" 4)
                                    ("branches"
                                     (list (hash ("branch_id" "br-a")
                                                 ("description" "Audit CI logs")
                                                 ("supports_hypotheses" '("H1"))
                                                 ("contradicts_hypotheses" '("H2")))
                                           (hash ("branch_id" "br-b")
                                                 ("description" "Diff lockfile")
                                                 ("supports_hypotheses" '("H2"))))))))))
                facts 1))
             (mat (hash-get (hash-get (graph-frontier-res-receipt r-mat) "oracle_proposal") "competing_branch_matrix"))
             (m (graph-frontier-metrics)))
        (check (graph-frontier-res-admitted? r-raw) => #f)
        (check (graph-frontier-res-http-status r-raw) => 403)
        (check (graph-frontier-res-error-code r-raw) => "raw_single_step_tool_call_forbidden")
        (check (graph-frontier-res-admitted? r-unb) => #f)
        (check (graph-frontier-res-error-code r-unb) => "unbounded_or_empty_competing_branches")
        (check (graph-frontier-res-admitted? r-mg) => #f)
        (check (graph-frontier-res-error-code r-mg) => "mindguard_tool_metadata_decision_hijack")
        (check (graph-frontier-res-admitted? r-dag) => #t)
        (check (graph-frontier-res-admitted? r-mat) => #t)
        (check (hash-get mat "branch_count") => 2)
        (check (hash-get mat "hypothesis_count") => 2)
        (check (length (hash-get mat "rows")) => 2)
        (check (hash-get m "oracle_proposals_admitted") => 2)
        (check (hash-get m "oracle_proposals_denied") => 3)))

    (test-case "ContextTrunk plans inert zero-code-replay handoff and recovers open required branches across crash & epoch bump"
      (reset-convergent-trunk-state!)
      (let* ((facts (make-live-fact-store))
             (_ (evaluate-convergent-trunk!
                  (hash ("convergent_trunk"
                         (hash ("action" "create_trunk")
                               ("trunk_id" "tr-rec")
                               ("apex_obligation_id" "ob-apex")
                               ("allowed_caps" '("read_repo")))))
                  facts 1 "1:0:1:16"))
             (_ (evaluate-convergent-trunk!
                  (hash ("convergent_trunk"
                         (hash ("action" "spawn_branch")
                               ("trunk_id" "tr-rec")
                               ("branch_id" "br-req")
                               ("requested_caps" '("read_repo"))
                               ("required_for_apex" #t))))
                  facts 1 "1:0:1:16"))
             (r-plan
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "plan_journal_handoff")
                             ("trunk_id" "tr-rec")
                             ("event_id" "ev-ckpt-1"))))
                facts 1 "1:0:1:16"))
             ;; Recover after simulated crash (drop_live_trunk = #t) on same epoch 1
             (r-rec1
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "recover_trunk_snapshot")
                             ("trunk_id" "tr-rec")
                             ("drop_live_trunk" #t))))
                facts 1 "1:0:1:16"))
             ;; Recover on bumped evolution epoch 2 -> stale branch automatically superseded
             (r-rec2
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "recover_trunk_snapshot")
                             ("trunk_id" "tr-rec")
                             ("drop_live_trunk" #t))))
                facts 2 "1:0:1:16"))
             (rp (convergent-trunk-res-receipt r-plan))
             (rr1 (convergent-trunk-res-receipt r-rec1))
             (rr2 (convergent-trunk-res-receipt r-rec2))
             (m (convergent-trunk-metrics)))
        (check (convergent-trunk-res-admitted? r-plan) => #t)
        (check (hash-get rp "runtime_executed") => #f)
        (check (hash-get rp "inert_branch_count") => 1)
        (check (string-prefix? (hash-get rp "snapshot_digest") "sha256:") => #t)
        (check (convergent-trunk-res-admitted? r-rec1) => #t)
        (check (hash-get rr1 "recovered") => #t)
        (check (hash-get rr1 "zero_code_replay") => #t)
        (check (hash-get rr1 "needs_branch_reconciliation") => #t)
        (check (hash-get rr1 "open_required_branch_ids") => '("br-req"))
        (check (hash-get rr1 "superseded_stale_branches") => 0)
        (check (convergent-trunk-res-admitted? r-rec2) => #t)
        (check (hash-get rr2 "superseded_stale_branches") => 1)
        (check (hash-get m "journal_handoffs_planned") => 1)
        (check (hash-get m "trunks_recovered") => 2)))))
