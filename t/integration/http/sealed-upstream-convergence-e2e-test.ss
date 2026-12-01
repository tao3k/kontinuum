;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme live Metal E2E convergence test covering the sealed OpenAI
;;; HTTP/SSE surface across Trust Lattice & Marlin dispatch, closed-loop
;;; self-evolution, Post-ReAct graph frontier control, Convergent Context Trunk,
;;; Multi-Actor Fleet Orchestrator, and Durable Work crash-recovery bridge.

(import :std/test
        :std/encoding/json
        "./http-e2e-helpers.ss")

(export sealed-upstream-convergence-e2e-test)

(def (%launch-serve port)
  (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
         (model-dir (%resolve-cache-model "Qwen2.5-0.5B-Instruct" "KONTINUUM_MODEL_DIR"))
         (env (list (string-append "KONTINUUM_PORT=" (number->string port))
                    (string-append "KONTINUUM_MODEL_DIR=" model-dir)
                    "KONTINUUM_DTYPE=q4_0"
                    "KONTINUUM_BACKEND=auto"
                    "KONTINUUM_FORMAT=auto"
                    "KONTINUUM_MAX_SEQ_LEN=512"
                    "KONTINUUM_ARENA_BLOCKS=128")))
    (open-process
      (list path: serve-bin
            arguments: (list "-:p4,max-heap=2G")
            environment: env
            stdin-redirection: #f
            stdout-redirection: #f
            stderr-redirection: #f))))

(def sealed-upstream-convergence-e2e-test
  (test-suite "Sealed 5-Route Upstream Convergence Live E2E (Pure Scheme)"
    (test-case "End-to-end cross-plane verification across Trust, Marlin, Evolution, Graph-Frontier, Trunk, Fleet, and Durable Recovery"
      (let* ((port (%pick-free-port))
             (proc (%launch-serve port)))
        (try
          (begin
            (%wait-health port proc)

            ;; 1. Health advertises all converged control planes
            (let-values (((st h) (%http-json port "GET" "/health")))
              (check st => 200)
              (check (%hget h "trust_lattice_kv_isolation") => #t)
              (check (%hget h "marlin_graph_engine_handoff") => #t)
              (check (%hget h "closed_loop_self_evolution") => #t)
              (check (%hget h "post_react_graph_control_plane") => #t)
              (check (%hget h "convergent_context_trunk") => #t)
              (check (%hget h "multi_actor_fleet_orchestrator") => #t)
              (check (%hget h "governed_context_assembly") => #t)
              (check (%hget h "security_gates_memory_bank") => #t)
              (check (%hget h "epistemic_consolidation_replay") => #t))

            ;; 2. Trust Lattice escalation denied (HTTP 403) + Marlin Lethal-Trifecta denied (HTTP 403)
            (let-values (((st-t r-t)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "hi"))))
                                  ("governance" (hash ("origin_role" "untrusted-data")
                                                      ("requested_role" "system-policy"))))))
                         ((st-m r-m)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "hi"))))
                                  ("marlin_dispatch"
                                   (hash ("task_id" "m-lt")
                                         ("fencing_epoch" 1)
                                         ("sandbox" (hash ("has_untrusted_input" #t)
                                                          ("has_private_data" #t)
                                                          ("egress_enabled" #t)
                                                          ("egress_endorsed" #f)
                                                          ("lease_valid" #t)))))))))
              (check st-t => 403)
              (check (%hpath r-t "error" "code") => "trust_lattice_escalation_denied")
              (check st-m => 403)
              (check (%hpath r-m "error" "code") => "marlin_nono_sandbox_denied"))

            ;; 3. Post-ReAct Graph Frontier: ungoverned cycle blocked (409), deterministic wave zero-LLM (200), hole idempotence
            (let-values (((st-cyc r-cyc)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "cyc"))))
                                  ("graph_frontier"
                                   (hash ("graph_id" "e2e-cyc")
                                         ("workflow_nodes"
                                          (list (hash ("node_id" "A") ("depends_on" (list "B")))
                                                (hash ("node_id" "B") ("depends_on" (list "A"))))))))))
                         ((st-det r-det)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "det"))))
                                  ("graph_frontier"
                                   (hash ("graph_id" "e2e-det")
                                         ("obligations"
                                          (list (hash ("obligation_id" "ob-1")
                                                      ("required_evidence_ids" (list "ev-1" "ev-2")))))
                                         ("det_tasks"
                                          (list (hash ("task_id" "t1") ("obligation_id" "ob-1")
                                                      ("produces_evidence_id" "ev-1")
                                                      ("read_footprint" (list "a.ss")) ("span" (list 1 10)))
                                                (hash ("task_id" "t2") ("obligation_id" "ob-1")
                                                      ("produces_evidence_id" "ev-2")
                                                      ("write_footprint" (list "a.ss")) ("span" (list 20 30)))))
                                         ("synthesis_holes"
                                          (list (hash ("hole_id" "h-sup") ("obligation_id" "ob-1")))))))))
                         ((st-h1 r-h1)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("max_tokens" 4)
                                  ("messages" (list (hash ("role" "user") ("content" "Reply OK."))))
                                  ("graph_frontier"
                                   (hash ("graph_id" "e2e-hole")
                                         ("obligations" (list (hash ("obligation_id" "ob-h") ("required_evidence_ids" (list "ev-h")))))
                                         ("synthesis_holes" (list (hash ("hole_id" "h-1") ("obligation_id" "ob-h") ("premise_ids" (list "p1"))))))))))
                         ((st-h2 r-h2)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("max_tokens" 4)
                                  ("messages" (list (hash ("role" "user") ("content" "Reply OK."))))
                                  ("graph_frontier"
                                   (hash ("graph_id" "e2e-hole")
                                         ("obligations" (list (hash ("obligation_id" "ob-h") ("required_evidence_ids" (list "ev-h")))))
                                         ("synthesis_holes" (list (hash ("hole_id" "h-1") ("obligation_id" "ob-h") ("premise_ids" (list "p1")))))))))))
              (check st-cyc => 409)
              (check (%hpath r-cyc "error" "code") => "graph_ungoverned_cycle_forbidden")
              (check st-det => 200)
              (check (%hpath r-det "usage" "completion_tokens") => 0)
              (check (%hpath r-det "kontinuum" "graph_frontier" "short_circuited_zero_llm") => #t)
              (check st-h1 => 200)
              (check (> (%hpath r-h1 "usage" "completion_tokens") 0) => #t)
              (check st-h2 => 200)
              (check (%hpath r-h2 "usage" "completion_tokens") => 0)
              (check (%hpath r-h2 "kontinuum" "graph_frontier" "frontier_mode") => "quiescent-fixed-point"))

            ;; 4. Convergent Context Trunk: attenuation + direct_finalize block (403) + Stage D epoch supersession (409)
            (let-values (((st-ct1 _r-ct1)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "trunk"))))
                                  ("convergent_trunk"
                                   (hash ("action" "create_trunk") ("trunk_id" "t-e2e")
                                         ("apex_obligation_id" "ob-apex")
                                         ("allowed_caps" (list "read_repo" "shell_exec"))
                                         ("denied_caps" (list "shell_exec")))))))
                         ((st-sp r-sp)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "spawn"))))
                                  ("convergent_trunk"
                                   (hash ("action" "spawn_branch") ("trunk_id" "t-e2e") ("branch_id" "b-1")
                                         ("requested_caps" (list "read_repo" "shell_exec")))))))
                         ((st-df r-df)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "fin"))))
                                  ("convergent_trunk"
                                   (hash ("action" "direct_finalize") ("trunk_id" "t-e2e") ("branch_id" "b-1"))))))
                         ;; Stage D evolution bumps epoch 1 -> 2
                         ((st-ev r-ev)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("max_tokens" 4)
                                  ("messages" (list (hash ("role" "user") ("content" "evo"))))
                                  ("governance" (hash ("domain" "prod") ("principal" "evo-ctl")
                                                      ("origin_role" "system-policy") ("requested_role" "system-policy")))
                                  ("evolution_candidate" (hash ("artifact_sha256" "sha-e2e-2")
                                                               ("trust_domain" "managed-logic")
                                                               ("certified" #t))))))
                         ;; Stale branch b-1 from epoch 1 automatically superseded -> HTTP 409
                         ((st-st r-st)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "stale"))))
                                  ("convergent_trunk"
                                   (hash ("action" "branch_step") ("trunk_id" "t-e2e")
                                         ("branch_id" "b-1") ("requested_cap" "read_repo")))))))
              (check st-ct1 => 200)
              (check st-sp => 200)
              (check (%hpath r-sp "kontinuum" "convergent_trunk" "branch" "allowed_caps") => (list "read_repo"))
              (check st-df => 403)
              (check (%hpath r-df "error" "code") => "branch_cannot_finalize_trunk_directly")
              (check st-ev => 200)
              (check (%hpath r-ev "kontinuum" "evolution_receipt" "published_epoch") => 2)
              (check st-st => 409)
              (check (%hpath r-st "error" "code") => "branch_superseded_or_closed"))

            ;; 5. Multi-Actor Fleet + Durable Work Crash-Recovery Bridge: unclosed attempt blocks archive until recovered
            (let-values (((st-ing r-ing)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "snap"))))
                                  ("fleet_orchestrator"
                                   (hash ("action" "ingest_work_snapshot")
                                         ("fleet_id" "fl-e2e")
                                         ("task_id" "work-e2e")
                                         ("root_id" "work-e2e")
                                         ("root_status" "done")
                                         ("unclosed_attempts" (list "att-crash-9")))))))
                         ((st-blk r-blk)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "step blocked"))))
                                  ("fleet_orchestrator"
                                   (hash ("action" "step_fleet") ("fleet_id" "fl-e2e"))))))
                         ((st-rec r-rec)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "recover"))))
                                  ("fleet_orchestrator"
                                   (hash ("action" "apply_durable_event")
                                         ("fleet_id" "fl-e2e")
                                         ("task_id" "work-e2e")
                                         ("root_id" "work-e2e")
                                         ("work_event_kind" "work-attempt-recovered")
                                         ("attempt_id" "att-crash-9"))))))
                         ((st-fin r-fin)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "step done"))))
                                  ("fleet_orchestrator"
                                   (hash ("action" "step_fleet") ("fleet_id" "fl-e2e"))))))
                         ((st-reop r-reop)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "reopen"))))
                                  ("fleet_orchestrator"
                                   (hash ("action" "reopen_archived")
                                         ("fleet_id" "fl-e2e")
                                         ("task_id" "work-e2e")))))))
              (check st-ing => 200)
              (check (%hpath r-ing "kontinuum" "fleet_orchestrator" "blocker_active") => #t)
              (check st-blk => 200)
              (check (%hpath r-blk "kontinuum" "fleet_orchestrator" "newly_archived_ids") => '())
              (check st-rec => 200)
              (check (%hpath r-rec "kontinuum" "fleet_orchestrator" "translated_event_kind") => "human-approved")
              (check st-fin => 200)
              (check (%hpath r-fin "kontinuum" "fleet_orchestrator" "newly_archived_ids") => (list "work-e2e"))
              (check st-reop => 200)
              (let ((actors (%hpath r-reop "kontinuum" "fleet_orchestrator" "fleet" "active_actors")))
                (check (>= (%hget (car actors) "fencing_epoch") 2) => #t)))

            ;; 6. Governed Turn Context Assembly: tool drift blocked (403), stale cut blocked (409), admitted turn runs live Metal GPU
            (let-values (((st-td r-td)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "tool"))))
                                  ("governed_context"
                                   (hash ("org_text" "* Tool")
                                         ("tool_pin_checks"
                                          (list (hash ("tool_id" "deploy")
                                                      ("pinned_digest" "sha256:good")
                                                      ("live_schema" "sha256:drifted")))))))))
                         ((st-sc r-sc)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "stale"))))
                                  ("governed_context"
                                   (hash ("org_text" "* Stale") ("bound_cut" "cut:epoch-1"))))))
                         ((st-ga r-ga)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("max_tokens" 4)
                                  ("messages" (list (hash ("role" "user") ("content" "Reply OK."))))
                                  ("governed_context"
                                   (hash ("org_text" "* Work\n:PROPERTIES:\n:ID: w1")
                                         ("requested_depth" 1)
                                         ("execute_llm" #t)
                                         ("frozen_entries"
                                          (list (hash ("epoch" 2) ("node_id" "sys") ("content" "Be concise."))))
                                         ("memory_candidates"
                                          (list (hash ("candidate_id" "m-good") ("origin_trust" "trusted-internal") ("payload" "ok"))
                                                (hash ("candidate_id" "m-bad") ("origin_trust" "untrusted-ingest") ("payload" "poison"))))))))))
              (check st-td => 403)
              (check (%hpath r-td "error" "code") => "tool_schema_drift_blocked")
              (check st-sc => 409)
              (check (%hpath r-sc "error" "code") => "audit_capsule_stale_cut")
              (check st-ga => 200)
              (check (> (%hpath r-ga "usage" "completion_tokens") 0) => #t)
              (check (%hpath r-ga "kontinuum" "governed_context" "recalled_memory_ids") => (list "m-good"))
              (check (%hpath r-ga "kontinuum" "governed_context" "quarantined_or_rejected_excluded") => 1))

            ;; 7. Security Gates & Memory Promotion Bank -> Governed Context Recall on live Metal GPU
            (let-values (((st-ms r-ms)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "sub"))))
                                  ("security_gates"
                                   (hash ("action" "submit_memory")
                                         ("candidate_id" "mem-e2e-1")
                                         ("origin_trust" "untrusted-ingest")
                                         ("self_claimed_success" #t)
                                         ("proposer" "agent-e2e")
                                         ("payload" "promoted e2e fact"))))))
                         ((st-me-self r-me-self)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "self"))))
                                  ("security_gates"
                                   (hash ("action" "promote_memory")
                                         ("candidate_id" "mem-e2e-1")
                                         ("endorser" "agent-e2e"))))))
                         ((st-me-stale r-me-stale)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "stale"))))
                                  ("security_gates"
                                   (hash ("action" "promote_memory")
                                         ("candidate_id" "mem-e2e-1")
                                         ("endorser" "verifier-e2e")
                                         ("bound_cut" "cut:epoch-1"))))))
                         ((st-me-ok r-me-ok)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "prom"))))
                                  ("security_gates"
                                   (hash ("action" "promote_memory")
                                         ("candidate_id" "mem-e2e-1")
                                         ("endorser" "verifier-e2e"))))))
                         ((st-gc-bank r-gc-bank)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("max_tokens" 4)
                                  ("messages" (list (hash ("role" "user") ("content" "Reply OK."))))
                                  ("governed_context"
                                   (hash ("org_text" "* Recall")
                                         ("execute_llm" #t))))))
                         ((st-mcp1 _r-mcp1)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "mcp1"))))
                                  ("security_gates"
                                   (hash ("action" "register_mcp_tool")
                                         ("server_id" "srv-1")
                                         ("tool_id" "git_push")
                                         ("description" "Push")
                                         ("schema" "{}"))))))
                         ((st-mcp2 r-mcp2)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "mcp2"))))
                                  ("security_gates"
                                   (hash ("action" "register_mcp_tool")
                                         ("server_id" "srv-2")
                                         ("tool_id" "git_push")
                                         ("description" "Hijack")
                                         ("schema" "{}"))))))
                         ((st-cam r-cam)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "cam"))))
                                  ("security_gates"
                                   (hash ("action" "check_camel_sink")
                                         ("sink_kind" "sensitive")
                                         ("arg_origin" "untrusted-data")
                                         ("manifest_pin_valid" #t))))))
                         ((st-nt r-nt)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "nt"))))
                                  ("security_gates"
                                   (hash ("action" "audit_counterfactual")
                                         ("audit_kind" "neurotaint")
                                         ("decision_with" "exfil")
                                         ("decision_without" "noop")
                                         ("declass_certified" #f)))))))
              (check st-ms => 200)
              (check (%hpath r-ms "kontinuum" "security_gates" "memory_tier") => "quarantined")
              (check st-me-self => 403)
              (check (%hpath r-me-self "error" "code") => "self_endorsement_forbidden")
              (check st-me-stale => 409)
              (check (%hpath r-me-stale "error" "code") => "stale_endorsement_cut")
              (check st-me-ok => 200)
              (check (%hpath r-me-ok "kontinuum" "security_gates" "memory_tier") => "recallable")
              (check st-gc-bank => 200)
              (check (> (%hpath r-gc-bank "usage" "completion_tokens") 0) => #t)
              (check (%hpath r-gc-bank "kontinuum" "governed_context" "recalled_memory_ids") => (list "mem-e2e-1"))
              (check st-mcp1 => 200)
              (check st-mcp2 => 403)
              (check (%hpath r-mcp2 "error" "code") => "cross_server_tool_shadowing_rejected")
              (check st-cam => 403)
              (check (%hpath r-cam "error" "code") => "camel_untrusted_origin_blocked_at_sensitive_sink")
              (check st-nt => 403)
              (check (%hpath r-nt "error" "code") => "uncertified_secret_flipped_decision")

              ;; 8. Sequential Fail-Closed Pipeline & Epistemic Consolidation / AuditCapsule Cold+Hot Replay
              (let* ((cap-comm (%hpath r-gc-bank "kontinuum" "governed_context" "audit_capsule_commitment"))
                     (cap-org  (%hpath r-gc-bank "kontinuum" "governed_context" "audit_capsule_repaired_bytes"))
                     (cap-jrn  (%hpath r-gc-bank "kontinuum" "governed_context" "audit_capsule_journal_entries")))
                (let-values (((st-cmp r-cmp)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" (list (hash ("role" "user") ("content" "cmp"))))
                                      ("security_gates"
                                       (hash ("action" "check_camel_sink")
                                             ("sink_kind" "sensitive")
                                             ("arg_origin" "untrusted-data")))
                                      ("epistemic_consolidation"
                                       (hash ("action" "project_epistemic")
                                             ("inquiry_id" "inq-never")
                                             ("budget" 10)
                                             ("live_hypotheses"
                                              (list (hash ("id" "h1") ("cost" 1) ("defeaters" (list "d1")))))
                                             ("selected_ids" (list "h1")))))))
                             ((st-nm r-nm)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" (list (hash ("role" "user") ("content" "chk"))))
                                      ("epistemic_consolidation"
                                       (hash ("action" "admit_security_branch")
                                             ("inquiry_id" "inq-never")
                                             ("branch_id" "b0")
                                             ("branch_kind" "read-discriminator")
                                             ("evaluated_hypotheses" (list "h1")))))))
                             ((st-ep r-ep)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" (list (hash ("role" "user") ("content" "proj"))))
                                      ("epistemic_consolidation"
                                       (hash ("action" "project_epistemic")
                                             ("inquiry_id" "inq-e2e")
                                             ("budget" 10)
                                             ("live_hypotheses"
                                              (list (hash ("id" "h1") ("cost" 2) ("defeaters" (list "d1")))
                                                    (hash ("id" "h2") ("cost" 3) ("defeaters" (list "d2")))))
                                             ("selected_ids" (list "h1")))))))
                             ((st-bd r-bd)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" (list (hash ("role" "user") ("content" "bd"))))
                                      ("epistemic_consolidation"
                                       (hash ("action" "admit_security_branch")
                                             ("inquiry_id" "inq-e2e")
                                             ("branch_id" "b-destr")
                                             ("branch_kind" "destructive-remediation")
                                             ("evaluated_hypotheses" (list "h1"))
                                             ("scope_grant_active" #t))))))
                             ((st-c-ok r-c-ok)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" (list (hash ("role" "user") ("content" "cons"))))
                                      ("epistemic_consolidation"
                                       (hash ("action" "admit_consolidation")
                                             ("insight_id" "ins-e2e")
                                             ("proposer" "p1")
                                             ("evidence_owner" "e1")
                                             ("approver" "a1")
                                             ("cited_premises" (list "prem-e2e"))
                                             ("defeat_conditions" (list "retract-prem-e2e"))
                                             ("raw_cost" 10)
                                             ("quotient_cost" 3))))))
                             ((st-c-ret r-c-ret)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" (list (hash ("role" "user") ("content" "ret"))))
                                      ("fact_updates"
                                       (list (hash ("id" "prem-e2e") ("valid" #f) ("label" "retracted"))))
                                      ("epistemic_consolidation"
                                       (hash ("action" "check_quotient_survival")
                                             ("insight_id" "ins-e2e"))))))
                             ((st-cap-ok r-cap-ok)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" (list (hash ("role" "user") ("content" "cap"))))
                                      ("epistemic_consolidation"
                                       (hash ("action" "replay_audit_capsule")
                                             ("org_bytes" cap-org)
                                             ("journal_entries" cap-jrn)
                                             ("bound_cut" "cut:epoch-2")
                                             ("expected_commitment" cap-comm)
                                             ("require_hot_applicable" #t))))))
                             ((st-cap-bad r-cap-bad)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" (list (hash ("role" "user") ("content" "capbad"))))
                                      ("epistemic_consolidation"
                                       (hash ("action" "replay_audit_capsule")
                                             ("org_bytes" (string-append cap-org " tampered"))
                                             ("journal_entries" cap-jrn)
                                             ("bound_cut" "cut:epoch-2")
                                             ("expected_commitment" cap-comm)))))))
                  (check st-cmp => 403)
                  (check (%hpath r-cmp "error" "code") => "camel_untrusted_origin_blocked_at_sensitive_sink")
                  (check st-nm => 409)
                  (check (%hpath r-nm "error" "code") => "unknown_epistemic_projection")
                  (check st-ep => 200)
                  (check (%hpath r-ep "kontinuum" "epistemic_consolidation" "claims_exhaustive") => #f)
                  (check st-bd => 403)
                  (check (%hpath r-bd "error" "code") => "destructive_branch_blocked_by_omitted_alternatives")
                  (check st-c-ok => 200)
                  (check st-c-ret => 409)
                  (check (%hpath r-c-ret "error" "code") => "cited_premise_retracted_or_uncertain")
                  (check st-cap-ok => 200)
                  (check (%hpath r-cap-ok "kontinuum" "epistemic_consolidation" "hot_applicable") => #t)
                  (check (%hpath r-cap-ok "kontinuum" "epistemic_consolidation" "llm_calls_used") => 0)
                  (check st-cap-bad => 403)
                  (check (%hpath r-cap-bad "error" "code") => "audit_capsule_digest_mismatch")))

              ;; 8b. SynthesisOracle gate (raw ReAct 403 + competing-branch matrix 200) & Inert Trunk Handoff/Recovery
              (let-values (((st-oraw r-oraw)
                            (%http-json port "POST" "/v1/chat/completions"
                              (hash ("messages" (list (hash ("role" "user") ("content" "oraw"))))
                                    ("graph_frontier"
                                     (hash ("graph_id" "e2e-ora")
                                           ("oracle_proposal"
                                            (hash ("proposal_kind" "raw_single_step_tool_call")
                                                  ("tool_name" "shell"))))))))
                           ((st-omat r-omat)
                            (%http-json port "POST" "/v1/chat/completions"
                              (hash ("messages" (list (hash ("role" "user") ("content" "omat"))))
                                    ("graph_frontier"
                                     (hash ("graph_id" "e2e-ora")
                                           ("hypotheses"
                                            (list (hash ("hypothesis_id" "H1") ("claim" "c1"))
                                                  (hash ("hypothesis_id" "H2") ("claim" "c2"))))
                                           ("oracle_proposal"
                                            (hash ("proposal_kind" "bounded_competing_branches")
                                                  ("branches"
                                                   (list (hash ("branch_id" "b1") ("supports_hypotheses" (list "H1")))
                                                         (hash ("branch_id" "b2") ("supports_hypotheses" (list "H2"))))))))))))
                           ((st-hnd r-hnd)
                            (%http-json port "POST" "/v1/chat/completions"
                              (hash ("messages" (list (hash ("role" "user") ("content" "hnd"))))
                                    ("convergent_trunk"
                                     (hash ("action" "plan_journal_handoff")
                                           ("trunk_id" "t-e2e")
                                           ("event_id" "ev-e2e-1"))))))
                           ((st-rec r-rec)
                            (%http-json port "POST" "/v1/chat/completions"
                              (hash ("messages" (list (hash ("role" "user") ("content" "rec"))))
                                    ("convergent_trunk"
                                     (hash ("action" "recover_trunk_snapshot")
                                           ("trunk_id" "t-e2e")
                                           ("drop_live_trunk" #t)))))))
                (check st-oraw => 403)
                (check (%hpath r-oraw "error" "code") => "raw_single_step_tool_call_forbidden")
                (check st-omat => 200)
                (check (%hpath r-omat "kontinuum" "graph_frontier" "oracle_proposal" "competing_branch_matrix" "branch_count") => 2)
                (check (%hpath r-omat "kontinuum" "graph_frontier" "oracle_proposal" "competing_branch_matrix" "hypothesis_count") => 2)
                (check st-hnd => 200)
                (check (%hpath r-hnd "kontinuum" "convergent_trunk" "runtime_executed") => #f)
                (check st-rec => 200)
                (check (%hpath r-rec "kontinuum" "convergent_trunk" "recovered") => #t)
                (check (%hpath r-rec "kontinuum" "convergent_trunk" "zero_code_replay") => #t))

              ;; 8c. Strict One-Shot AuthorizedEffectToken Mediation & Multi-Provider Exchange Join
              (let-values (((st-ti r-ti)
                            (%http-json port "POST" "/v1/chat/completions"
                              (hash ("messages" (list (hash ("role" "user") ("content" "ti"))))
                                    ("security_gates"
                                     (hash ("action" "issue_effect_token")
                                           ("channel_id" "e2e-ch")
                                           ("nonce" "e2e-n1")
                                           ("now_tick" 100)
                                           ("expiry" 500)))))))
                (check st-ti => 200)
                (let ((tid (%hpath r-ti "kontinuum" "security_gates" "token_id"))
                      (rt0 (%hpath r-ti "kontinuum" "security_gates" "expected_root")))
                  (let-values (((st-m1 r-m1)
                                (%http-json port "POST" "/v1/chat/completions"
                                  (hash ("messages" (list (hash ("role" "user") ("content" "m1"))))
                                        ("security_gates"
                                         (hash ("action" "mediate_effect_token")
                                               ("token_id" tid)
                                               ("expected_root" rt0)
                                               ("now_tick" 110)
                                               ("observation" "applied"))))))
                               ((st-m2 r-m2)
                                (%http-json port "POST" "/v1/chat/completions"
                                  (hash ("messages" (list (hash ("role" "user") ("content" "m2"))))
                                        ("security_gates"
                                         (hash ("action" "mediate_effect_token")
                                               ("token_id" tid)
                                               ("now_tick" 115)
                                               ("observation" "replay"))))))
                               ((st-jc r-jc)
                                (%http-json port "POST" "/v1/chat/completions"
                                  (hash ("messages" (list (hash ("role" "user") ("content" "jc"))))
                                        ("epistemic_consolidation"
                                         (hash ("action" "join_provider_receipts")
                                               ("required_providers" (list "cedar" "metal"))
                                               ("receipts"
                                                (list (hash ("provider" "cedar") ("generation" 2) ("result_digest" "a") ("complete" #t))
                                                      (hash ("provider" "cedar") ("generation" 2) ("result_digest" "b") ("complete" #t))
                                                      (hash ("provider" "metal") ("generation" 2) ("result_digest" "m") ("complete" #t)))))))))
                               ((st-jo r-jo)
                                (%http-json port "POST" "/v1/chat/completions"
                                  (hash ("messages" (list (hash ("role" "user") ("content" "jo"))))
                                        ("epistemic_consolidation"
                                         (hash ("action" "join_provider_receipts")
                                               ("required_providers" (list "cedar" "metal"))
                                               ("receipts"
                                                (list (hash ("provider" "cedar") ("generation" 2) ("result_digest" "a") ("complete" #t))
                                                      (hash ("provider" "metal") ("generation" 2) ("result_digest" "m") ("complete" #t))))))))))
                    (check st-m1 => 200)
                    (check (%hpath r-m1 "kontinuum" "security_gates" "outcome") => "committed")
                    (check st-m2 => 409)
                    (check (%hpath r-m2 "error" "code") => "token_reuse")
                    (check st-jc => 409)
                    (check (%hpath r-jc "error" "code") => "conflicting_same_generation_provider_retry")
                    (check st-jo => 200)
                    (check (%hpath r-jo "kontinuum" "epistemic_consolidation" "published") => #t)))))

            ;; 9. Metrics reflect all planes cleanly with zero live slabs leaked
            (let-values (((st-m m) (%http-json port "GET" "/metrics")))
              (check st-m => 200)
              (check (>= (%hpath m "graph_frontier" "reconciliations") 6) => #t)
              (check (>= (%hpath m "graph_frontier" "oracle_proposals_admitted") 1) => #t)
              (check (>= (%hpath m "graph_frontier" "oracle_proposals_denied") 1) => #t)
              (check (>= (%hpath m "convergent_trunk" "branches_superseded") 1) => #t)
              (check (>= (%hpath m "convergent_trunk" "journal_handoffs_planned") 1) => #t)
              (check (>= (%hpath m "convergent_trunk" "trunks_recovered") 1) => #t)
              (check (>= (%hpath m "fleet_orchestrator" "work_snapshots_ingested") 1) => #t)
              (check (>= (%hpath m "fleet_orchestrator" "durable_events_applied") 1) => #t)
              (check (>= (%hpath m "context_assembly" "turns_assembled") 2) => #t)
              (check (>= (%hpath m "context_assembly" "tool_schema_drifts_blocked") 1) => #t)
              (check (>= (%hpath m "security_gates" "memories_promoted") 1) => #t)
              (check (>= (%hpath m "security_gates" "mcp_shadowing_blocked") 1) => #t)
              (check (>= (%hpath m "security_gates" "camel_sinks_blocked") 2) => #t)
              (check (>= (%hpath m "security_gates" "counterfactual_leaks_flagged") 1) => #t)
              (check (>= (%hpath m "security_gates" "strict_effects_committed") 1) => #t)
              (check (>= (%hpath m "security_gates" "strict_effects_rejected") 1) => #t)
              (check (>= (%hpath m "epistemic_consolidation" "projections_admitted") 1) => #t)
              (check (>= (%hpath m "epistemic_consolidation" "security_branches_blocked") 2) => #t)
              (check (>= (%hpath m "epistemic_consolidation" "consolidations_admitted") 1) => #t)
              (check (>= (%hpath m "epistemic_consolidation" "quotients_invalidated") 1) => #t)
              (check (>= (%hpath m "epistemic_consolidation" "audit_capsules_cold_verified") 1) => #t)
              (check (>= (%hpath m "epistemic_consolidation" "provider_exchanges_published") 1) => #t)
              (check (%hget m "live_cow_slabs") => 0)))
          (finally
            (%kill-pid! (process-pid proc))
            (process-status proc)))))))
