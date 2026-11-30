;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit tests for `server/marlin-dispatch.ss`: dispatch envelope projection,
;;; Nono-sandbox admission, Cedar policy handoff, blocker-detour guards,
;;; detached-actor journal isolation, branch join gates, and fencing-epoch
;;; receipt reconciliation.

(import :std/test
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/trust-governance
        :tao3k/kontinuum/server/marlin-dispatch)

(export marlin-dispatch-test)

(def marlin-dispatch-test
  (test-suite "ADR-0014 Stage C: Upstream Graph-Engine Marlin Handoff & Governed Context Bridge"
    (test-case "Happy-path dispatch emits C-ABI 7-vector, capsule 10-vector & reconciled SHA-256 receipt"
      (reset-marlin-actor-registry!)
      (let* ((req (hash ("marlin_dispatch"
                         (hash ("task_id" "task-c-happy")
                               ("operation" "execute-frontier")
                               ("fencing_epoch" 1)
                               ("active_defeaters" '("defeater-1"))
                               ("sandbox" (hash ("has_untrusted_input" #f)
                                                ("has_private_data" #t)
                                                ("egress_enabled" #f)
                                                ("lease_valid" #t)))))))
             (_ (check (validate-canonical-generate-request req) => #f))
             (gov (parse-and-evaluate-trust-governance req "1:0:1:16"))
             (ctx (evaluate-marlin-dispatch! req "req-happy-1" 1 gov)))
        (check (marlin-dispatch-ctx? ctx) => #t)
        (check (marlin-dispatch-ctx-admitted? ctx) => #t)
        (check (length (marlin-dispatch-ctx-c-abi-vector ctx)) => 7)
        (check (length (marlin-dispatch-ctx-capsule-vector ctx)) => 10)
        ;; Active defeater forces L3 full disclosure floor via upstream `make-governed-context-trunk`!
        (check (list-ref (marlin-dispatch-ctx-capsule-vector ctx) 3) => "L3")
        (let ((rcpt (finalize-marlin-dispatch! ctx "verified output" 'stop "1:0:1:16")))
          (check (hash-get rcpt "reconciled") => #t)
          (check (hash-get rcpt "reconciliation_reason") => "marlin-receipt-reconciled")
          (check (hash-get rcpt "next_action") => "ready-for-next-step")
          (check (string-prefix? (hash-get rcpt "chain_head_hash") "sha256:") => #t))))

    (test-case "Slice 52 Lethal-Trifecta fail-closed (explicit & cross-stage B->C composition)"
      (reset-marlin-actor-registry!)
      ;; 1. Explicit Lethal Trifecta -> HTTP 403
      (let* ((req (hash ("marlin_dispatch"
                         (hash ("task_id" "task-c-trifecta-1")
                               ("sandbox" (hash ("has_untrusted_input" #t)
                                                ("has_private_data" #t)
                                                ("egress_enabled" #t)
                                                ("egress_endorsed" #f)
                                                ("lease_valid" #t)))))))
             (gov (parse-and-evaluate-trust-governance req "1:0:1:16"))
             (ctx (evaluate-marlin-dispatch! req "req-tri-1" 1 gov)))
        (check (marlin-dispatch-ctx-admitted? ctx) => #f)
        (check (marlin-dispatch-ctx-http-status ctx) => 403)
        (check (marlin-dispatch-ctx-error-code ctx) => "marlin_nono_sandbox_denied"))
      ;; 2. Cross-Stage B->C composition (Lean Theorem 83):
      ;;    governance.origin_role = "untrusted-data" + restriction_envelope.destinations = ["external"]
      ;;    + sandbox.has_private_data = true -> auto-derived Lethal Trifecta DENIED!
      (let* ((req (hash ("governance"
                         (hash ("domain" "tenant-a")
                               ("principal" "agent-1")
                               ("origin_role" "untrusted-data")
                               ("requested_role" "untrusted-data")
                               ("restriction_envelope" (hash ("destinations" '("external"))))))
                        ("marlin_dispatch"
                         (hash ("task_id" "task-c-trifecta-2")
                               ("sandbox" (hash ("has_private_data" #t)
                                                ("egress_endorsed" #f)))))))
             (gov (parse-and-evaluate-trust-governance req "1:0:1:16"))
             (ctx (evaluate-marlin-dispatch! req "req-tri-2" 1 gov)))
        (check (kv-isolation-context-trust-admitted? gov) => #t)
        (check (marlin-dispatch-ctx-admitted? ctx) => #f)
        (check (marlin-dispatch-ctx-http-status ctx) => 403)
        (check (marlin-dispatch-ctx-error-code ctx) => "marlin_nono_sandbox_denied"))
      ;; 3. Endorsed egress -> admitted
      (let* ((req (hash ("marlin_dispatch"
                         (hash ("task_id" "task-c-trifecta-3")
                               ("sandbox" (hash ("has_untrusted_input" #t)
                                                ("has_private_data" #t)
                                                ("egress_enabled" #t)
                                                ("egress_endorsed" #t)
                                                ("lease_valid" #t)))))))
             (gov (parse-and-evaluate-trust-governance req "1:0:1:16"))
             (ctx (evaluate-marlin-dispatch! req "req-tri-3" 1 gov)))
        (check (marlin-dispatch-ctx-admitted? ctx) => #t))
      ;; 4. Forged sandbox runtime_executed=true -> denied (`sandbox-handoff-must-be-inert`)
      (let* ((req (hash ("marlin_dispatch"
                         (hash ("task_id" "task-c-trifecta-4")
                               ("sandbox" (hash ("runtime_executed" #t)))))))
             (gov (parse-and-evaluate-trust-governance req "1:0:1:16"))
             (ctx (evaluate-marlin-dispatch! req "req-tri-4" 1 gov)))
        (check (marlin-dispatch-ctx-admitted? ctx) => #f)
        (check (marlin-dispatch-ctx-http-status ctx) => 403)))

    (test-case "Cedar policy invalid or forged runtime_executed=true fails closed (HTTP 403)"
      (reset-marlin-actor-registry!)
      (let* ((req1 (hash ("marlin_dispatch"
                          (hash ("task_id" "task-c-cedar-1")
                                ("cedar" (hash ("policy_id" "") ("policy_source" "")))))))
             (gov1 (parse-and-evaluate-trust-governance req1 "1:0:1:16"))
             (ctx1 (evaluate-marlin-dispatch! req1 "req-ced-1" 1 gov1)))
        (check (marlin-dispatch-ctx-admitted? ctx1) => #f)
        (check (marlin-dispatch-ctx-http-status ctx1) => 403)
        (check (marlin-dispatch-ctx-error-code ctx1) => "marlin_cedar_handoff_denied"))
      (let* ((req2 (hash ("marlin_dispatch"
                          (hash ("task_id" "task-c-cedar-2")
                                ("cedar" (hash ("policy_id" "p1")
                                               ("policy_source" "permit(principal, action, resource);")
                                               ("runtime_executed" #t)))))))
             (gov2 (parse-and-evaluate-trust-governance req2 "1:0:1:16"))
             (ctx2 (evaluate-marlin-dispatch! req2 "req-ced-2" 1 gov2)))
        (check (marlin-dispatch-ctx-admitted? ctx2) => #f)
        (check (marlin-dispatch-ctx-http-status ctx2) => 403)
        (check (marlin-dispatch-ctx-error-code ctx2) => "marlin_cedar_handoff_denied")))

    (test-case "Blocker-detour blocks settlement & auto-archive; detached actor blocks project journal"
      (reset-marlin-actor-registry!)
      ;; Blocker-active + commit-settlement -> HTTP 409
      (let* ((req1 (hash ("marlin_dispatch"
                          (hash ("task_id" "task-c-blocker")
                                ("detour" (hash ("action" "enter") ("mode" "blocker-active") ("node_id" "B1")))
                                ("operation" "commit-settlement")))))
             (gov1 (parse-and-evaluate-trust-governance req1 "1:0:1:16"))
             (ctx1 (evaluate-marlin-dispatch! req1 "req-blk-1" 1 gov1)))
        (check (marlin-dispatch-ctx-admitted? ctx1) => #f)
        (check (marlin-dispatch-ctx-http-status ctx1) => 409)
        (check (marlin-dispatch-ctx-error-code ctx1) => "marlin_blocker_detour_blocks_settlement"))
      ;; Blocker-active + auto_archive_enabled = true -> HTTP 409
      (let* ((req2 (hash ("marlin_dispatch"
                          (hash ("task_id" "task-c-blocker")
                                ("operation" "execute-frontier")
                                ("auto_archive_enabled" #t)))))
             (gov2 (parse-and-evaluate-trust-governance req2 "1:0:1:16"))
             (ctx2 (evaluate-marlin-dispatch! req2 "req-blk-2" 1 gov2)))
        (check (marlin-dispatch-ctx-admitted? ctx2) => #f)
        (check (marlin-dispatch-ctx-http-status ctx2) => 409)
        (check (marlin-dispatch-ctx-error-code ctx2) => "marlin_blocker_auto_archive_denied"))
      ;; Detached actor + sqlite-turso -> HTTP 403
      (let* ((req3 (hash ("marlin_dispatch"
                          (hash ("task_id" "task-c-detached")
                                ("scope_mode" "detached")
                                ("substrate_target" "sqlite-turso")))))
             (gov3 (parse-and-evaluate-trust-governance req3 "1:0:1:16"))
             (ctx3 (evaluate-marlin-dispatch! req3 "req-det-1" 1 gov3)))
        (check (marlin-dispatch-ctx-admitted? ctx3) => #f)
        (check (marlin-dispatch-ctx-http-status ctx3) => 403)
        (check (marlin-dispatch-ctx-error-code ctx3) => "marlin_detached_journal_denied")))

    (test-case "Anchored branch join gate & mid-flight trunk-steer anti-split-brain reconciliation"
      (reset-marlin-actor-registry!)
      ;; 1. Spawn subordinate branch D1 anchored at D joining at F -> continue-trunk blocked (HTTP 409)
      (let* ((req1 (hash ("marlin_dispatch"
                          (hash ("task_id" "task-c-join")
                                ("steer" (hash ("target" "branch")
                                               ("message_id" "m-branch-1")
                                               ("anchor_node_id" "D")
                                               ("join_node_id" "F")
                                               ("branch_id" "D1")))
                                ("operation" "continue-trunk")
                                ("join_node_id" "F")))))
             (gov (parse-and-evaluate-trust-governance req1 "1:0:1:16"))
             (ctx1 (evaluate-marlin-dispatch! req1 "req-j-1" 1 gov)))
        (check (marlin-dispatch-ctx-admitted? ctx1) => #f)
        (check (marlin-dispatch-ctx-http-status ctx1) => 409)
        (check (marlin-dispatch-ctx-error-code ctx1) => "marlin_trunk_join_blocked"))
      ;; 2. Complete D1 -> continue-trunk admitted & reconciled!
      (let* ((req2 (hash ("marlin_dispatch"
                          (hash ("task_id" "task-c-join")
                                ("branch_outcomes" (list (hash ("branch_id" "D1") ("outcome" "completed"))))
                                ("operation" "continue-trunk")
                                ("join_node_id" "F")))))
             (gov (parse-and-evaluate-trust-governance req2 "1:0:1:16"))
             (ctx2 (evaluate-marlin-dispatch! req2 "req-j-2" 1 gov)))
        (check (marlin-dispatch-ctx-admitted? ctx2) => #t)
        (let ((rcpt2 (finalize-marlin-dispatch! ctx2 "joined output" 'stop "1:0:1:16")))
          (check (hash-get rcpt2 "reconciled") => #t)
          (check (hash-get rcpt2 "next_action") => "continue-trunk")
          (check (hash-get rcpt2 "join_can_continue") => #t)))
      ;; 3. Concurrent mid-flight split-brain test (Lean Theorem 82):
      ;;    Request A enters at epoch 1; before A finishes, Request B steers trunk (bumps epoch -> 2);
      ;;    Request A then finalizes its epoch-1 receipt -> REJECTED with `stale-fencing-epoch`!
      (let* ((reqA (hash ("marlin_dispatch" (hash ("task_id" "task-c-split") ("fencing_epoch" 1)))))
             (gov (parse-and-evaluate-trust-governance reqA "1:0:1:16"))
             (ctxA (evaluate-marlin-dispatch! reqA "req-split-A" 1 gov))
             (_ (check (marlin-dispatch-ctx-admitted? ctxA) => #t))
             (_ (check (marlin-dispatch-ctx-fencing-epoch ctxA) => 1))
             ;; Mid-flight trunk pivot bumps epoch 1 -> 2
             (reqB (hash ("marlin_dispatch"
                          (hash ("task_id" "task-c-split")
                                ("steer" (hash ("target" "trunk") ("message_id" "steer-pivot")))
                                ("fencing_epoch" 2)))))
             (ctxB (evaluate-marlin-dispatch! reqB "req-split-B" 1 gov))
             (_ (check (marlin-dispatch-ctx-admitted? ctxB) => #t))
             (_ (check (marlin-dispatch-ctx-fencing-epoch ctxB) => 2))
             ;; Stale Request C trying to dispatch at epoch 1 -> blocked pre-dispatch (HTTP 409)
             (reqC (hash ("marlin_dispatch" (hash ("task_id" "task-c-split") ("fencing_epoch" 1)))))
             (ctxC (evaluate-marlin-dispatch! reqC "req-split-C" 1 gov))
             (_ (check (marlin-dispatch-ctx-admitted? ctxC) => #f))
             (_ (check (marlin-dispatch-ctx-http-status ctxC) => 409))
             (_ (check (marlin-dispatch-ctx-error-code ctxC) => "marlin_fencing_epoch_stale"))
             ;; Request A now returns from GPU decode with epoch 1 -> rejected at reconciliation!
             (rcptA (finalize-marlin-dispatch! ctxA "stale flight" 'stop "1:0:1:16"))
             (rcptB (finalize-marlin-dispatch! ctxB "fresh flight" 'stop "1:0:1:16")))
        (check (hash-get rcptA "reconciled") => #f)
        (check (hash-get rcptA "reconciliation_reason") => "stale-fencing-epoch")
        (check (hash-get rcptB "reconciled") => #t)
        (check (hash-get rcptB "reconciliation_reason") => "marlin-receipt-reconciled")))))
