;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit tests for `server/convergent-trunk.ss`: ContextTrunk creation,
;;; algebraic capability attenuation & denylist dominance, no branch
;;; trunk-finality, cross-plane evolution-epoch supersession, 4-exit
;;; contribution absorption with monotonic counterexample preservation,
;;; and bi-temporal retraction gating of Apex convergence.

(import :std/test
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/convergent-trunk)

(export convergent-trunk-test)

(def convergent-trunk-test
  (test-suite "Shared-Context Convergent Tree & Attenuated Delegation Control Plane"
    (test-case "Validates schema, enforces capability attenuation, denylist dominance, and shared KV prefix"
      (reset-convergent-trunk-state!)
      (let* ((facts (make-live-fact-store))
             (bad (hash ("convergent_trunk" (hash ("action" "invalid_op")))))
             (create-req
              (hash ("convergent_trunk"
                     (hash ("action" "create_trunk")
                           ("trunk_id" "trunk-1")
                           ("apex_obligation_id" "ob-apex")
                           ("allowed_caps" '("read_repo" "run_test" "shell_exec"))
                           ("denied_caps" '("shell_exec"))
                           ("obligations"
                            (list (hash ("obligation_id" "ob-apex")
                                        ("required_evidence_ids" '("ev-apex")))))))))
             (_ (check (string? (validate-convergent-trunk-request bad)) => #t))
             (_ (check (validate-convergent-trunk-request create-req) => #f))
             (r-create (evaluate-convergent-trunk! create-req facts 1 "1:0:1:16"))
             (kv-dig (hash-get (hash-get (convergent-trunk-res-receipt r-create) "trunk") "kv_prefix_digest"))
             ;; Isolated spawn with mismatched KV prefix fails closed (HTTP 409)
             (r-bad-kv
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "spawn_branch")
                             ("trunk_id" "trunk-1")
                             ("branch_id" "b-isolated")
                             ("branch_kind" "divergent-exploration")
                             ("requested_caps" '("read_repo"))
                             ("requested_kv_prefix" "kv:forged"))))
                facts 1 "1:0:1:16"))
             ;; Shared-context spawn contracts requested_caps against parent allow/deny
             (r-spawn
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "spawn_branch")
                             ("trunk_id" "trunk-1")
                             ("branch_id" "b-1")
                             ("branch_kind" "subordinate-task")
                             ("requested_caps" '("read_repo" "shell_exec" "admin_write"))
                             ("requested_kv_prefix" kv-dig))))
                facts 1 "1:0:1:16"))
             (br (hash-get (convergent-trunk-res-receipt r-spawn) "branch"))
             ;; Permitted capability admits LLM step; denied & escalated capabilities fail closed (HTTP 403)
             (r-ok
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "branch_step")
                             ("trunk_id" "trunk-1")
                             ("branch_id" "b-1")
                             ("requested_cap" "read_repo")
                             ("execute_llm" #t))))
                facts 1 "1:0:1:16"))
             (r-deny
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "branch_step")
                             ("trunk_id" "trunk-1")
                             ("branch_id" "b-1")
                             ("requested_cap" "shell_exec"))))
                facts 1 "1:0:1:16"))
             (r-esc
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "branch_step")
                             ("trunk_id" "trunk-1")
                             ("branch_id" "b-1")
                             ("requested_cap" "admin_write"))))
                facts 1 "1:0:1:16")))
        (check (convergent-trunk-res-admitted? r-create) => #t)
        (check (convergent-trunk-res-short-circuit? r-create) => #t)
        (check (convergent-trunk-res-admitted? r-bad-kv) => #f)
        (check (convergent-trunk-res-http-status r-bad-kv) => 409)
        (check (convergent-trunk-res-error-code r-bad-kv) => "unshared_kv_prefix_forbidden")
        (check (convergent-trunk-res-admitted? r-spawn) => #t)
        (check (hash-get br "allowed_caps") => '("read_repo"))
        (check (hash-get br "denied_caps") => '("shell_exec"))
        (check (hash-get br "can_finalize_trunk") => #f)
        (check (convergent-trunk-res-admitted? r-ok) => #t)
        (check (convergent-trunk-res-short-circuit? r-ok) => #f)
        (check (convergent-trunk-res-admitted? r-deny) => #f)
        (check (convergent-trunk-res-http-status r-deny) => 403)
        (check (convergent-trunk-res-error-code r-deny) => "parent_denylist_or_attenuation_denied")
        (check (convergent-trunk-res-admitted? r-esc) => #f)
        (check (convergent-trunk-res-http-status r-esc) => 403)))

    (test-case "Blocks direct branch trunk-finalization and supersedes branches on evolution epoch advance"
      (reset-convergent-trunk-state!)
      (let* ((facts (make-live-fact-store))
             (_ (evaluate-convergent-trunk!
                  (hash ("convergent_trunk"
                         (hash ("action" "create_trunk")
                               ("trunk_id" "trunk-evo")
                               ("apex_obligation_id" "ob-apex")
                               ("allowed_caps" '("read_repo")))))
                  facts 1 "1:0:1:16"))
             (_ (evaluate-convergent-trunk!
                  (hash ("convergent_trunk"
                         (hash ("action" "spawn_branch")
                               ("trunk_id" "trunk-evo")
                               ("branch_id" "b-evo")
                               ("requested_caps" '("read_repo")))))
                  facts 1 "1:0:1:16"))
             ;; Direct finalization attempt -> HTTP 403
             (r-fin
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "direct_finalize")
                             ("trunk_id" "trunk-evo")
                             ("branch_id" "b-evo"))))
                facts 1 "1:0:1:16"))
             ;; Live evolution epoch advances to 2 -> b-evo automatically superseded -> HTTP 409
             (r-stale
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "branch_step")
                             ("trunk_id" "trunk-evo")
                             ("branch_id" "b-evo")
                             ("requested_cap" "read_repo"))))
                facts 2 "2:0:1:16"))
             ;; Stale contribution rejected (HTTP 409) yet counterexample_core preserved monotonically
             (r-stale-abs
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "absorb_contribution")
                             ("trunk_id" "trunk-evo")
                             ("branch_id" "b-evo")
                             ("exit_kind" "completed")
                             ("counterexample_core" '("ce-stale-1")))))
                facts 2 "2:0:1:16"))
             (t-after (hash-get (convergent-trunk-res-receipt r-stale-abs) "trunk")))
        (check (convergent-trunk-res-admitted? r-fin) => #f)
        (check (convergent-trunk-res-http-status r-fin) => 403)
        (check (convergent-trunk-res-error-code r-fin) => "branch_cannot_finalize_trunk_directly")
        (check (convergent-trunk-res-admitted? r-stale) => #f)
        (check (convergent-trunk-res-http-status r-stale) => 409)
        (check (convergent-trunk-res-error-code r-stale) => "branch_superseded_or_closed")
        (check (convergent-trunk-res-admitted? r-stale-abs) => #f)
        (check (convergent-trunk-res-http-status r-stale-abs) => 409)
        (check (hash-get t-after "counterexample_core") => '("ce-stale-1"))))

    (test-case "Enforces 4-exit absorption, Apex unclosed-branch gate, optional cancellation, and bi-temporal retraction"
      (reset-convergent-trunk-state!)
      (let* ((facts (make-live-fact-store))
             (_ (evaluate-convergent-trunk!
                  (hash ("convergent_trunk"
                         (hash ("action" "create_trunk")
                               ("trunk_id" "trunk-apex")
                               ("apex_obligation_id" "ob-apex")
                               ("allowed_caps" '("read_repo"))
                               ("obligations"
                                (list (hash ("obligation_id" "ob-apex")
                                            ("required_evidence_ids" '("ev-apex"))))))))
                  facts 1 "1:0:1:16"))
             (_ (evaluate-convergent-trunk!
                  (hash ("convergent_trunk"
                         (hash ("action" "spawn_branch")
                               ("trunk_id" "trunk-apex")
                               ("branch_id" "b-req")
                               ("required_for_apex" #t)
                               ("requested_caps" '("read_repo")))))
                  facts 1 "1:0:1:16"))
             (_ (evaluate-convergent-trunk!
                  (hash ("convergent_trunk"
                         (hash ("action" "spawn_branch")
                               ("trunk_id" "trunk-apex")
                               ("branch_id" "b-opt")
                               ("branch_kind" "divergent-exploration")
                               ("required_for_apex" #f)
                               ("requested_caps" '("read_repo")))))
                  facts 1 "1:0:1:16"))
             ;; Premature converge blocked by unclosed required branch
             (r-prem
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "converge_apex") ("trunk_id" "trunk-apex"))))
                facts 1 "1:0:1:16"))
             ;; Missing declassification cert fails closed (HTTP 403)
             (r-nodec
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "absorb_contribution")
                             ("trunk_id" "trunk-apex")
                             ("branch_id" "b-req")
                             ("exit_kind" "completed")
                             ("declass_cert" #f))))
                facts 1 "1:0:1:16"))
             ;; Valid absorption provides ev-apex and counterexample
             (r-abs
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "absorb_contribution")
                             ("trunk_id" "trunk-apex")
                             ("branch_id" "b-req")
                             ("exit_kind" "completed")
                             ("declass_cert" #t)
                             ("evidence" (list (hash ("evidence_id" "ev-apex") ("payload" "verified"))))
                             ("counterexample_core" '("ce-1")))))
                facts 1 "1:0:1:16"))
             ;; Converge Apex succeeds and supersedes optional branch b-opt
             (r-conv
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "converge_apex") ("trunk_id" "trunk-apex"))))
                facts 1 "1:0:1:16"))
             (ar (hash-get (convergent-trunk-res-receipt r-conv) "apex_receipt"))
             ;; Second trunk: live bi-temporal retraction of absorbed evidence blocks Apex convergence
             (_ (evaluate-convergent-trunk!
                  (hash ("convergent_trunk"
                         (hash ("action" "create_trunk")
                               ("trunk_id" "trunk-retract")
                               ("apex_obligation_id" "ob-ret")
                               ("allowed_caps" '("read_repo"))
                               ("obligations"
                                (list (hash ("obligation_id" "ob-ret")
                                            ("required_evidence_ids" '("ev-ret"))))))))
                  facts 1 "1:0:1:16"))
             (_ (evaluate-convergent-trunk!
                  (hash ("convergent_trunk"
                         (hash ("action" "spawn_branch")
                               ("trunk_id" "trunk-retract")
                               ("branch_id" "b-r1")
                               ("requested_caps" '("read_repo")))))
                  facts 1 "1:0:1:16"))
             (_ (evaluate-convergent-trunk!
                  (hash ("convergent_trunk"
                         (hash ("action" "absorb_contribution")
                               ("trunk_id" "trunk-retract")
                               ("branch_id" "b-r1")
                               ("exit_kind" "completed")
                               ("evidence" (list (hash ("evidence_id" "ev-ret") ("payload" "ok")))))))
                  facts 1 "1:0:1:16"))
             (_ (fact-store-upsert! facts "ev-ret" #f #f "retracted" 10 10))
             (r-ret-conv
              (evaluate-convergent-trunk!
                (hash ("convergent_trunk"
                       (hash ("action" "converge_apex") ("trunk_id" "trunk-retract"))))
                facts 1 "1:0:1:16")))
        (check (convergent-trunk-res-admitted? r-prem) => #f)
        (check (convergent-trunk-res-http-status r-prem) => 409)
        (check (convergent-trunk-res-error-code r-prem) => "unclosed_serving_branches_remaining")
        (check (convergent-trunk-res-admitted? r-nodec) => #f)
        (check (convergent-trunk-res-http-status r-nodec) => 403)
        (check (convergent-trunk-res-error-code r-nodec) => "missing_declassification_certificate")
        (check (convergent-trunk-res-admitted? r-abs) => #t)
        (check (convergent-trunk-res-admitted? r-conv) => #t)
        (check (hash-get (convergent-trunk-res-receipt r-conv) "superseded_optional_branches") => 1)
        (check (hash-get ar "absorbed_branch_ids_c4_order") => '("b-req"))
        (check (hash-get ar "counterexample_core") => '("ce-1"))
        (check (string-prefix? (hash-get ar "receipt_digest") "sha256:") => #t)
        (check (convergent-trunk-res-admitted? r-ret-conv) => #f)
        (check (convergent-trunk-res-http-status r-ret-conv) => 409)
        (check (convergent-trunk-res-error-code r-ret-conv) => "apex_obligation_not_yet_discharged")))))
