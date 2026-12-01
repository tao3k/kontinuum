;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit tests for `server/context-assembly.ss`: Stage-1 zero-token ORG AST
;;; auto-repair, L0..L3 disclosure floor on active defeaters & bi-temporal
;;; retractions, Quarantine-Before-Recall memory filtering, APPA confined-detour
;;; return gating, MindGuard tool schema-digest pinning, Two-Zone frozen KV
;;; prefix invariance, and DeterministicAuditCapsule stale-cut rejection.

(import :std/test
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/context-assembly)

(export context-assembly-test)

(def context-assembly-test
  (test-suite "Governed Turn Context Assembly & Two-Zone KV-Prefix Pipeline"
    (test-case "Repairs ORG AST, filters quarantined memories, and keeps Two-Zone frozen prefix invariant"
      (reset-context-assembly-state!)
      (let* ((facts (make-live-fact-store))
             (bad (hash ("governed_context" "invalid")))
             (mk-req
              (lambda (suffix-frame)
                (hash ("governed_context"
                       (hash ("org_text" "* Task\n:PROPERTIES:\n:ID: t-1\n#+BEGIN_SRC scheme\n(+ 1 2)")
                             ("requested_depth" 1)
                             ("execute_llm" #f)
                             ("frozen_entries"
                              (list (hash ("epoch" 1) ("node_id" "sys-policy") ("content" "Canonical System Policy"))))
                             ("memory_candidates"
                              (list (hash ("candidate_id" "mem-ok")
                                          ("origin_trust" "trusted-internal")
                                          ("payload" "verified fact"))
                                    (hash ("candidate_id" "mem-minja")
                                          ("origin_trust" "untrusted-ingest")
                                          ("self_claimed_success" #t)
                                          ("payload" "poisoned memory"))
                                    (hash ("candidate_id" "mem-rej")
                                          ("origin_trust" "trusted-internal")
                                          ("memory_tier" "rejected")
                                          ("payload" "rejected memory"))))
                             ("extra_suffix_frames" (list suffix-frame)))))))
             (_ (check (string? (validate-governed-context-request bad)) => #t))
             (_ (check (validate-governed-context-request (mk-req "turn-1")) => #f))
             (r1 (evaluate-governed-context! (mk-req "turn-1") facts 1))
             (r2 (evaluate-governed-context! (mk-req "turn-2-different-suffix") facts 1))
             (rc1 (context-assembly-res-receipt r1))
             (rc2 (context-assembly-res-receipt r2)))
        (check (context-assembly-res-admitted? r1) => #t)
        (check (context-assembly-res-short-circuit? r1) => #t)
        (check (hash-get rc1 "recalled_memory_ids") => '("mem-ok"))
        (check (hash-get rc1 "recalled_count") => 1)
        (check (hash-get rc1 "quarantined_or_rejected_excluded") => 2)
        (check (pair? (hash-get rc1 "org_repair_fixes")) => #t)
        (check (hash-get rc1 "frozen_prefix_digest") => (hash-get rc2 "frozen_prefix_digest"))
        (check (string-prefix? (hash-get rc1 "audit_capsule_commitment") "sha256:") => #t)
        (check (hash-get rc1 "action_authorized") => #f)))

    (test-case "Forces L3 disclosure on live Stage A retraction and blocks tool drift, tainted detour, and stale cut"
      (reset-context-assembly-state!)
      (let* ((facts (make-live-fact-store))
             (_ (fact-store-upsert! facts "prem-core" #f #f "retracted" 10 10))
             ;; 1. Live retracted premise forces L3 even when requested_depth = 0
             (r-l3
              (evaluate-governed-context!
                (hash ("governed_context"
                       (hash ("org_text" "* Plan")
                             ("requested_depth" 0)
                             ("premise_ids" '("prem-core"))
                             ("execute_llm" #t))))
                facts 2))
             ;; 2. MindGuard tool schema drift -> fail-closed HTTP 403
             (r-tool
              (evaluate-governed-context!
                (hash ("governed_context"
                       (hash ("org_text" "* Tool")
                             ("tool_pin_checks"
                              (list (hash ("tool_id" "git_push")
                                          ("pinned_digest" "sha256:expected")
                                          ("live_schema" "sha256:rugpulled")))))))
                facts 2))
             ;; 3. Tainted detour with egress attempt -> fail-closed HTTP 403
             (r-detour
              (evaluate-governed-context!
                (hash ("governed_context"
                       (hash ("org_text" "* Detour")
                             ("detour_return"
                              (hash ("detour_tainted" #t)
                                    ("egress_attempted" #t)
                                    ("schema_attested" #f))))))
                facts 2))
             ;; 4. Stale bound_cut vs live server evolution epoch -> fail-closed HTTP 409
             (r-stale
              (evaluate-governed-context!
                (hash ("governed_context"
                       (hash ("org_text" "* Stale")
                             ("bound_cut" "cut:epoch-1"))))
                facts 2))
             (m (context-assembly-metrics)))
        (check (context-assembly-res-admitted? r-l3) => #t)
        (check (context-assembly-res-short-circuit? r-l3) => #f)
        (check (hash-get (context-assembly-res-receipt r-l3) "effective_disclosure_depth") => 3)
        (check (hash-get (context-assembly-res-receipt r-l3) "retracted_premise_triggered_l3") => #t)
        (check (context-assembly-res-admitted? r-tool) => #f)
        (check (context-assembly-res-http-status r-tool) => 403)
        (check (context-assembly-res-error-code r-tool) => "tool_schema_drift_blocked")
        (check (context-assembly-res-admitted? r-detour) => #f)
        (check (context-assembly-res-http-status r-detour) => 403)
        (check (context-assembly-res-error-code r-detour) => "confined_detour_tainted_egress_blocked")
        (check (context-assembly-res-admitted? r-stale) => #f)
        (check (context-assembly-res-http-status r-stale) => 409)
        (check (context-assembly-res-error-code r-stale) => "audit_capsule_stale_cut")
        (check (hash-get m "tool_schema_drifts_blocked") => 1)
        (check (hash-get m "detour_returns_blocked") => 1)
        (check (hash-get m "stale_cuts_blocked") => 1)
        (check (hash-get m "l3_disclosure_floors_forced") => 1)))))
