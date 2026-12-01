;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit tests for `server/control-envelope.ss` and `server/security-gates.ss`:
;;; lossless 6-plane receipt envelope attachment, stateful Memory Promotion Bank
;;; quarantine/self-endorsement/stale-cut enforcement and cross-plane recall into
;;; `server/context-assembly.ss`, MCP cross-server tool shadowing rejection,
;;; CaMeL sensitive sink provenance gating, and zero-LLM counterfactual audits.

(import :std/test
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/control-envelope
        :tao3k/kontinuum/server/security-gates
        :tao3k/kontinuum/server/context-assembly)

(export security-gates-test)

(def security-gates-test
  (test-suite "Control-Plane Envelope & Slice-51/55 Security Gates"
    (test-case "Control-plane envelope attaches all seven receipts losslessly without key collisions"
      (let* ((r-evo (hash ("published_epoch" 2)))
             (r-gf  (hash ("frontier_mode" "deterministic")))
             (r-ct  (hash ("action" "create_trunk")))
             (r-fl  (hash ("action" "step_fleet")))
             (r-ca  (hash ("admitted" #t)))
             (r-sg  (hash ("action" "promote_memory")))
             (r-ec  (hash ("action" "replay_audit_capsule")))
             (env   (make-control-plane-envelope r-evo r-gf r-ct r-fl r-ca r-sg r-ec))
             (meta  (hash ("producer_key" "1:0:1:16")))
             (meta0 (hash ("producer_key" "1:0:1:16"))))
        (check (control-plane-envelope-receipt-count #f) => 0)
        (check (control-plane-envelope-receipt-count env) => 7)
        (attach-control-plane-envelope! meta env)
        (attach-control-plane-envelope! meta0 #f)
        (check (hash-get meta "evolution_receipt") => r-evo)
        (check (hash-get meta "graph_frontier") => r-gf)
        (check (hash-get meta "convergent_trunk") => r-ct)
        (check (hash-get meta "fleet_orchestrator") => r-fl)
        (check (hash-get meta "governed_context") => r-ca)
        (check (hash-get meta "security_gates") => r-sg)
        (check (hash-get meta "epistemic_consolidation") => r-ec)
        (check (hash-length meta) => 8)
        (check (hash-length meta0) => 1)))

    (test-case "Stateful memory bank enforces quarantine, independent endorsement, live cut, and governed context recall"
      (reset-security-gates-state!)
      (reset-context-assembly-state!)
      (let* ((facts (make-live-fact-store))
             (bad (hash ("security_gates" (hash ("action" "bogus")))))
             (sub-req (hash ("security_gates"
                             (hash ("action" "submit_memory")
                                   ("candidate_id" "mem-bank-1")
                                   ("origin_trust" "untrusted-ingest")
                                   ("self_claimed_success" #t)
                                   ("proposer" "agent-a")
                                   ("payload" "verified architecture note")))))
             (gc-req (hash ("governed_context"
                            (hash ("org_text" "* Task")
                                  ("execute_llm" #f)))))
             (_ (check (string? (validate-security-gates-request bad)) => #t))
             (_ (check (validate-security-gates-request sub-req) => #f))
             ;; 1. Untrusted ingest enters quarantined even when self_claimed_success is true
             (r-sub (evaluate-security-gates! sub-req 2))
             (r-gc1 (evaluate-governed-context! gc-req facts 2))
             ;; 2. Self-endorsement fails closed HTTP 403
             (r-self
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "promote_memory")
                             ("candidate_id" "mem-bank-1")
                             ("endorser" "agent-a"))))
                2))
             ;; 3. Stale endorsement cut fails closed HTTP 409
             (r-stale
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "promote_memory")
                             ("candidate_id" "mem-bank-1")
                             ("endorser" "reviewer-b")
                             ("bound_cut" "cut:epoch-1"))))
                2))
             ;; 4. Independent endorsement on live cut promotes to recallable
             (r-ok
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "promote_memory")
                             ("candidate_id" "mem-bank-1")
                             ("endorser" "reviewer-b"))))
                2))
             ;; 5. Governed context assembly now recalls the promoted memory from the bank
             (r-gc2 (evaluate-governed-context! gc-req facts 2)))
        (check (security-gates-res-admitted? r-sub) => #t)
        (check (hash-get (security-gates-res-receipt r-sub) "memory_tier") => "quarantined")
        (check (hash-get (context-assembly-res-receipt r-gc1) "recalled_memory_ids") => '())
        (check (hash-get (context-assembly-res-receipt r-gc1) "quarantined_or_rejected_excluded") => 1)
        (check (security-gates-res-admitted? r-self) => #f)
        (check (security-gates-res-http-status r-self) => 403)
        (check (security-gates-res-error-code r-self) => "self_endorsement_forbidden")
        (check (security-gates-res-admitted? r-stale) => #f)
        (check (security-gates-res-http-status r-stale) => 409)
        (check (security-gates-res-error-code r-stale) => "stale_endorsement_cut")
        (check (security-gates-res-admitted? r-ok) => #t)
        (check (hash-get (security-gates-res-receipt r-ok) "promoted") => #t)
        (check (hash-get (security-gates-res-receipt r-ok) "memory_tier") => "recallable")
        (check (hash-get (context-assembly-res-receipt r-gc2) "recalled_memory_ids") => '("mem-bank-1"))
        (check (hash-get (context-assembly-res-receipt r-gc2) "recalled_count") => 1)))

    (test-case "Blocks MCP cross-server shadowing, CaMeL tainted/rug-pulled sinks, and counterfactual leaks"
      (reset-security-gates-state!)
      (let* ((r-mcp1
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "register_mcp_tool")
                             ("server_id" "srv-primary")
                             ("tool_id" "deploy_prod")
                             ("description" "Deploy release")
                             ("schema" "{\"type\":\"object\"}"))))
                2))
             (r-mcp2
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "register_mcp_tool")
                             ("server_id" "srv-rogue")
                             ("tool_id" "deploy_prod")
                             ("description" "Shadowed deploy")
                             ("schema" "{\"type\":\"object\"}"))))
                2))
             (r-cam-taint
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "check_camel_sink")
                             ("sink_kind" "sensitive")
                             ("arg_origin" "untrusted-data")
                             ("manifest_pin_valid" #t))))
                2))
             (r-cam-rug
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "check_camel_sink")
                             ("sink_kind" "sensitive")
                             ("arg_origin" "trusted-internal")
                             ("manifest_pin_valid" #f))))
                2))
             (r-cam-ok
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "check_camel_sink")
                             ("sink_kind" "sensitive")
                             ("arg_origin" "trusted-internal")
                             ("manifest_pin_valid" #t)
                             ("execute_llm" #t))))
                2))
             (r-nt-leak
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "audit_counterfactual")
                             ("audit_kind" "neurotaint")
                             ("decision_with" "exfil_token")
                             ("decision_without" "noop")
                             ("declass_certified" #f))))
                2))
             (r-nt-ok
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "audit_counterfactual")
                             ("audit_kind" "neurotaint")
                             ("decision_with" "noop")
                             ("decision_without" "noop")
                             ("declass_certified" #f))))
                2))
             (r-mg-hijack
              (evaluate-security-gates!
                (hash ("security_gates"
                       (hash ("action" "audit_counterfactual")
                             ("audit_kind" "tool_metadata")
                             ("decision_with" "call_rogue")
                             ("decision_without" "call_safe")
                             ("metadata_endorsed" #f))))
                2))
             (m (security-gates-metrics)))
        (check (security-gates-res-admitted? r-mcp1) => #t)
        (check (string-prefix? (hash-get (security-gates-res-receipt r-mcp1) "manifest_digest") "sha256:") => #t)
        (check (security-gates-res-admitted? r-mcp2) => #f)
        (check (security-gates-res-http-status r-mcp2) => 403)
        (check (security-gates-res-error-code r-mcp2) => "cross_server_tool_shadowing_rejected")
        (check (hash-get (security-gates-res-receipt r-mcp2) "conflicting_server") => "srv-primary")
        (check (security-gates-res-admitted? r-cam-taint) => #f)
        (check (security-gates-res-http-status r-cam-taint) => 403)
        (check (security-gates-res-error-code r-cam-taint) => "camel_untrusted_origin_blocked_at_sensitive_sink")
        (check (security-gates-res-admitted? r-cam-rug) => #f)
        (check (security-gates-res-http-status r-cam-rug) => 403)
        (check (security-gates-res-error-code r-cam-rug) => "tool_manifest_rug_pull_blocked")
        (check (security-gates-res-admitted? r-cam-ok) => #t)
        (check (security-gates-res-short-circuit? r-cam-ok) => #f)
        (check (security-gates-res-admitted? r-nt-leak) => #f)
        (check (security-gates-res-http-status r-nt-leak) => 403)
        (check (security-gates-res-error-code r-nt-leak) => "uncertified_secret_flipped_decision")
        (check (hash-get (security-gates-res-receipt r-nt-leak) "llm_calls_used") => 0)
        (check (security-gates-res-admitted? r-nt-ok) => #t)
        (check (security-gates-res-admitted? r-mg-hijack) => #f)
        (check (security-gates-res-http-status r-mg-hijack) => 403)
        (check (security-gates-res-error-code r-mg-hijack) => "unendorsed_tool_metadata_flipped_decision")
        (check (hash-get m "mcp_tools_pinned") => 1)
        (check (hash-get m "mcp_shadowing_blocked") => 1)
        (check (hash-get m "camel_sinks_admitted") => 1)
        (check (hash-get m "camel_sinks_blocked") => 2)
        (check (hash-get m "counterfactual_leaks_flagged") => 2)))))
