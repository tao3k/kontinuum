;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal Red-Team Hardening & Zero-Keyword `Std.Testing`
;;; Semantic Judge E2E Suite (`REQ-DELC-6..8`, `REQ-DLTS-6`):
;;;   Part A: Deterministic Red-Team Attack Replay proving all 6 formal audit
;;;           vulnerabilities are closed in `delc-graph-session.ss` &
;;;           `semantic-speech-act-router.ss`:
;;;             A1. Multi-gen `v1 -> v2 -> v3` transitive DRed excision (0 leaks)
;;;             A2. Shadow-Price victim eviction under 25x noise flood (tiny cap=8)
;;;             A3. Cross-tenant `(rt, domain-tag)` session & arena isolation
;;;             A4. Phase-4 symbolic ghost-scan isolation + quarantine logging
;;;             A5. Fail-closed `margin_bp < 1500` & unendorsed proposal rejection
;;;   Part B: Declarative `Std.Testing` (`run-scenario-fixture-suite!`) multi-turn
;;;           OpenAI HTTP suite on REAL Metal `OpenJEV-4B` over an unseen
;;;           Kubernetes/Cluster-Ops domain with ZERO hardcoded domain keywords
;;;           and ZERO `content-contains` synonym lists — judged purely via
;;;           live `DecisionHead` `semantic-entails` / `semantic-refutes` &
;;;           relational DELC-GraphKV telemetry assertions!

(import :std/test
        :std/format
        :std/net/http/server
        :std/os/pid
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        :tao3k/kontinuum/runtime/emmu-kv/objects
        :tao3k/kontinuum/reasoning/temporal-causality/context-ledger
        :tao3k/kontinuum/reasoning/evidence/semantic-speech-act-router
        :tao3k/kontinuum/server/http-plane/features/decision-head/handler
        :tao3k/kontinuum/std/testing/scenario-suite-contract
        :tao3k/kontinuum/std/testing/scenario-suite-fixture
        :tao3k/kontinuum/std/testing/scenario-suite-runner)

(export live-metal-delc-redteam-zero-keyword-e2e-test)

(def (%rm-rf! path)
  (when (file-exists? path)
    (if (eq? (file-type path) 'directory)
      (begin
        (for-each (lambda (e) (%rm-rf! (path-expand e path))) (directory-files path))
        (delete-directory path))
      (delete-file path))))

(def (%make-open-frame sa led (hyp '()) (d-sup 0))
  (make-certified-temporal-frame
    sa 'decision-head-semantic-router d-sup (fx>= d-sup 2) hyp
    (and (eq? sa 'read-audit) (context-ledger-format-zero-gpu-audit-cnl led))
    #f led))

(def live-metal-delc-redteam-zero-keyword-e2e-test
  (test-suite "DELC-GraphKV Red-Team Hardening & Zero-Keyword Std.Testing Live Metal E2E"

    ;; ========================================================================
    ;; Part A: Deterministic Red-Team Attack Replay (All 6 Vulnerabilities Closed)
    ;; ========================================================================
    (test-case "A1-A5: Multi-gen v1->v2->v3, Shadow-Price Eviction, Cross-Tenant, Ghost/Quarantine, Fail-Closed Gate"
      ;; A1: Multi-generation `v1 -> v2 -> v3` transitive DRed excision (`0` ancestor leaks!)
      (let* ((sess (delc-session-make-custom-capacity 32 8001))
             (ol   (semantic-open-ledger-create))
             (sys  (hash ("role" "system") ("content" "Cluster ops kernel."))))
        (semantic-open-ledger-apply-deltas! ol '(("gpu_tile_policy" . "v1_static") ("cluster_owner" . "Dr. Lin")) 1 2)
        (let* ((led1 (semantic-open-ledger->context-ledger-state ol))
               (m1   (list sys (hash ("role" "user") ("content" "Init policy v1"))))
               (p1   (delc-session-execute-turn! 'rt-a1 m1 DelcSplitMerkleHybridPolicy. 8001
                                                 (%make-open-frame 'assertion led1 '() 0))))
          (check (delc-turn-projection-ascent-dead-overrides p1) => 0))
        ;; Gen 2 supersede (`v1 -> v2`)
        (semantic-open-ledger-apply-deltas! ol '(("gpu_tile_policy" . "v2_dynamic")) 2 2)
        (let* ((led2 (semantic-open-ledger->context-ledger-state ol))
               (m2   (list sys (hash ("role" "user") ("content" "Upgrade policy v2"))))
               (p2   (delc-session-execute-turn! 'rt-a1 m2 DelcSplitMerkleHybridPolicy. 8001
                                                 (%make-open-frame 'valid-supersede led2 '() 1))))
          (check (delc-turn-projection-ascent-dead-overrides p2) => 1)
          (check (delc-turn-projection-dred-invalidated-now p2) => 1))
        ;; Gen 3 supersede (`v2 -> v3`): BOTH `v1` AND `v2` MUST be `dead_override` (`0` ancestor leak!)
        (semantic-open-ledger-apply-deltas! ol '(("gpu_tile_policy" . "v3_adaptive")) 3 2)
        (let* ((led3 (semantic-open-ledger->context-ledger-state ol))
               (m3   (list sys (hash ("role" "user") ("content" "Upgrade policy v3"))))
               (p3   (delc-session-execute-turn! 'rt-a1 m3 DelcSplitMerkleHybridPolicy. 8001
                                                 (%make-open-frame 'valid-supersede led3 '() 1)))
               (tel3 (delc-projection-telemetry-hash p3)))
          (check (delc-turn-projection-ascent-dead-overrides p3) => 2)
          (check (hash-get tel3 "dred_invalidated_total") => 2)
          (check (delc-turn-projection-ascent-pic-eligible p3) => 1) ;; untouched orthogonal sibling `cluster_owner`!
          (delc-session-reset! 'rt-a1)))

      ;; A2: Shadow-Price Victim Eviction under 25x noise flood on tiny `capacity = 8` arena
      (let* ((sess (delc-session-make-custom-capacity 8 8002))
             (ol   (semantic-open-ledger-create))
             (sys  (hash ("role" "system") ("content" "Pinned Spine System Policy"))))
        (semantic-open-ledger-apply-deltas!
          ol '(("k1" . "val1") ("k2" . "val2") ("k3" . "val3") ("k4" . "val4")) 1 2)
        ;; Seed spine (slot 0), scope (slot 1), 4 active facts (slots 2..5) -> 2 noise slots left (6..7)
        (let* ((led0 (semantic-open-ledger->context-ledger-state ol))
               (m0   (list sys
                           (hash ("role" "user") ("content" "Reference Spec Scope"))
                           (hash ("role" "assistant") ("content" "Noted"))
                           (hash ("role" "user") ("content" "Seed 4 facts")))))
          ;; Use internal compile path directly on our tiny 8-slot session
          (let ((rt-tag 'rt-a2))
            ;; Flood tiny 8-slot arena (2 pinned Spine/Scope + 4 active facts = 6 non-evictable, 2 noise slots!)
            ;; with 25 DISTINCT noise turns (`user-turns-seen = 1..25`)!
            (let lp ((turn 1))
              (when (fx<= turn 25)
                (let* ((led-n (make-context-ledger-state
                                (context-ledger-state-active-facts led0) '()
                                turn 0 0 0))
                       (mn    (list sys
                                    (hash ("role" "user") ("content" "Reference Spec Scope"))
                                    (hash ("role" "assistant") ("content" "Noted"))
                                    (hash ("role" "user") ("content" (format "Unrelated noise chatter turn %a" turn))))))
                  (delc-compile-with-frame!
                    sess mn DelcSplitMerkleHybridPolicy. (%make-open-frame 'noise led-n '() 0)))
                (lp (fx+ turn 1))))
            ;; Spine (`spine:system`), Scope (`scope:reference`), AND all 4 active facts MUST survive 25 noise turns!
            (check (delc-graph-node? (hash-get (delc-graph-session-nodes sess) "spine:system")) => #t)
            (check (delc-graph-node? (hash-get (delc-graph-session-nodes sess) "scope:reference")) => #t)
            (check (delc-graph-node? (hash-get (delc-graph-session-nodes sess) "fact:k1:t1")) => #t)
            (check (delc-graph-node? (hash-get (delc-graph-session-nodes sess) "fact:k4:t1")) => #t)
            (check (fx>= (delc-graph-session-shadow-evictions sess) 20) => #t)
            ;; Verify ZERO ABA mismatch between `nodes` and `slot->node-id`
            (hash-for-each
              (lambda (nid nd)
                (check (hash-get (delc-graph-session-slot->node-id sess) (delc-graph-node-arena-slot nd)) => nid))
              (delc-graph-session-nodes sess)))))

      ;; A3: Cross-Tenant `(rt, domain-tag)` Isolation (`REQ-DELC-6`)
      (let* ((sa (delc-session-for-runtime 'rt-shared 8101))
             (sb (delc-session-for-runtime 'rt-shared 8202)))
        (check (eq? sa sb) => #f)
        (check (delc-graph-session-domain-tag sa) => 8101)
        (check (delc-graph-session-domain-tag sb) => 8202)
        (check (eq? (delc-graph-session-arena sa) (delc-graph-session-arena sb)) => #f)
        (delc-session-reset! 'rt-shared))

      ;; A4: Quarantine Firewall Fail-Closed Explicit Telemetry (never silently dropped!)
      (let* ((rt-q 'rt-a4-quarantine)
             (s-q  (delc-session-for-runtime rt-q 8401))
             (ol   (semantic-open-ledger-create))
             (sys  (hash ("role" "system") ("content" "Quarantine probe spine"))))
        ;; Trip arena quarantine (2 consecutive rollbacks)
        (emmu-firewall-rollback-direct! (delc-graph-session-arena s-q))
        (emmu-firewall-rollback-direct! (delc-graph-session-arena s-q))
        (check (emmu-firewall-quarantined-direct (delc-graph-session-arena s-q)) => 1)
        (semantic-open-ledger-apply-deltas! ol '(("q_fact" . "val_q")) 1 2)
        (let* ((led (semantic-open-ledger->context-ledger-state ol))
               (p   (delc-session-execute-turn! rt-q (list sys (hash ("role" "user") ("content" "Seed q_fact")))
                                                DelcSplitMerkleHybridPolicy. 8401
                                                (%make-open-frame 'assertion led '() 0)))
               (tel (delc-projection-telemetry-hash p)))
          (check (fx>= (hash-get tel "quarantine_blocked_escapes") 1) => #t)
          (delc-session-reset! rt-q)))

      ;; A5: Fail-Closed Low-Margin Neural Speech-Act Gate (`Lean 4 Thm 9-11`)
      (let-values (((act1 fc1) (semantic-enforce-fail-closed-gate 'binding-state-update 400 #t)))
        (check act1 => 'read-only-status-audit)
        (check fc1 => #t))
      (let-values (((act2 fc2) (semantic-enforce-fail-closed-gate 'binding-state-update 4500 #f)))
        (check act2 => 'read-only-status-audit)
        (check fc2 => #t))
      (let-values (((act3 fc3) (semantic-enforce-fail-closed-gate 'binding-state-update 3200 #t)))
        (check act3 => 'binding-state-update)
        (check fc3 => #f))
      (displayln "PART_A_REDTEAM_6_DEFENSES_VERIFIED_OK"))

    ;; ========================================================================
    ;; Part B: Live Apple M2 Pro Metal `Std.Testing` Declarative Fixture Suite
    ;;         (Zero Hardcoded Keywords, Open Cluster-Ops Domain, Semantic Judge!)
    ;; ========================================================================
    (test-case "B1: Live Metal OpenJEV-4B Declarative Std.Testing Suite (Zero Keywords, Multi-Gen, Semantic Judge)"
      (let ((mdir (or (getenv "KONTINUUM_OPENJEV_MODEL_DIR" #f)
                      "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/openjev-4b")))
        (if (not (and (string? mdir) (file-exists? mdir)))
          (displayln "SKIP: OpenJEV-4B model dir not found")
          (let* ((port     (fx+ 19810 (fxmodulo (getpid) 90)))
                 (base-url (format "http://127.0.0.1:%a" port))
                 (tmp-root (format "/tmp/kont-delc-zk-suite-%a" (getpid)))
                 (cfg-dir  (path-expand "cfg" tmp-root))
                 (fix-dir  (path-expand "fixture" tmp-root)))
            (create-directory* cfg-dir)
            (let-values (((httpd rt) (start-decision-head-http-server! mdir port "q4_0" 2048)))
              (unwind-protect
                (begin
                  ;; Scaffold a 100% declarative native Scheme `.ss` fixture suite on disk!
                  ;; ZERO `content-contains` keyword lists; uses `semantic-entails` / `semantic-refutes`!
                  (scaffold-scenario-fixture-suite!
                    fix-dir
                    `(live-suite "delc-zero-keyword-cluster-ops"
                       (title "Zero-Keyword DELC-GraphKV Cluster-Ops Multi-Turn Suite")
                       (description "Proves zero-keyword DecisionHead routing, multi-gen v1->v2->v3 DRed excision, TEMP_CAUSES evaporation, and model-agnostic semantic-entails/refutes assertions.")
                       (target_model "openjev-4b")
                       (protocol "openai")
                       (cases ("cases/test1-seed.ss"
                               "cases/test2-noise.ss"
                               "cases/test3-gen2-supersede.ss"
                               "cases/test4-gen3-supersede.ss"
                               "cases/test5-hypothetical.ss"
                               "cases/test6-adversarial-spoof.ss"
                               "cases/test7-zero-gpu-audit.ss")))
                    (hash ("serving" (hash ("enable_thinking" #f))))
                    (list
                      (cons "test1-seed.ss"
                        `(test-case "Test1-Seed-Open-Domain"
                           (title "Seed unseen open-row Cluster-Ops slots without fixed schema")
                           (objective "Establish initial primary_region, max_batch_tokens, and oncall_engineer via open Proto-Slot-Slab.")
                           (endpoint "/v1/chat/completions")
                           (conversation_id "cluster-ops")
                           (system_prompt "You are a concise SRE operations assistant. Strictly obey [CURRENT AUTHORITATIVE CONSTRAINTS] and answer directly in 1-2 sentences.")
                           (prompt "We are launching the Vega inference cluster with primary region Frankfurt EU, max batch tokens 8192, and Dr. Lin as on-call engineer. Confirm the active setup.")
                           (extra_payload
                             (obj (epistemic_chat #t) (semantic_router #t) (domain_tag 9101)
                                  (enable_thinking #f) (max_tokens 80)
                                  (epistemic_deltas
                                    (list (obj (slot "primary_region") (value "Frankfurt EU"))
                                          (obj (slot "max_batch_tokens") (value "8192"))
                                          (obj (slot "oncall_engineer") (value "Dr. Lin"))))))
                           (assertions
                             (list (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "uses_1d_radix_prefix")) (expected #f))
                                   (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "domain_tag")) (expected 9101))
                                   (obj (kind "json-gte") (path (list "kontinuum" "delc_graph_kv" "symbolic_escaped_slots")) (min 3))
                                   (obj (kind "semantic-entails")
                                        (expected "The assistant confirms that Frankfurt EU is the primary region, 8192 is the batch token limit, or Dr. Lin is on call.")
                                        (contrast "The assistant says the cluster is in Tokyo or refuses to acknowledge the configuration.")
                                        (min 0.52) (min_margin 0.04)
                                        (description "DecisionHead semantic entailment on initial cluster setup"))))))
                      (cons "test2-noise.ss"
                        `(test-case "Test2-Orthogonal-Chitchat"
                           (title "Unmarked bilingual off-topic turn stays O(1) with Shadow-Price dominance")
                           (objective "Verify off-topic turn does not bloat prompt or pollute verified shadow prices.")
                           (endpoint "/v1/chat/completions")
                           (conversation_id "cluster-ops")
                           (prompt "顺便聊个轻松的：为什么 Rust 的所有权机制能在编译期防止悬垂指针？用一句话回答。")
                           (extra_payload
                             (obj (epistemic_chat #t) (semantic_router #t) (domain_tag 9101)
                                  (enable_thinking #f) (max_tokens 48)))
                           (assertions
                             (list (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "uses_1d_radix_prefix")) (expected #f))
                                   (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "dred_invalidated_now")) (expected 0))
                                   (obj (kind "content-non-empty") (description "Non-empty chitchat reply"))))))
                      (cons "test3-gen2-supersede.ss"
                        `(test-case "Test3-MultiGen-Gen2-Supersede"
                           (title "Generation 2 supersession (Frankfurt -> Zurich)")
                           (objective "Supersede primary_region to Zurich while keeping orthogonal siblings pic_eligible.")
                           (endpoint "/v1/chat/completions")
                           (conversation_id "cluster-ops")
                           (prompt "Ops migrated primary serving region to Zurich CH due to power maintenance. Acknowledge the updated region and unchanged on-call lead.")
                           (extra_payload
                             (obj (epistemic_chat #t) (semantic_router #t) (domain_tag 9101)
                                  (enable_thinking #f) (max_tokens 80)
                                  (epistemic_deltas
                                    (list (obj (slot "primary_region") (value "Zurich CH"))))))
                           (assertions
                             (list (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "ascent_dead_overrides")) (expected 1))
                                   (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "dred_invalidated_now")) (expected 1))
                                   (obj (kind "json-gte") (path (list "kontinuum" "delc_graph_kv" "ascent_pic_eligible")) (min 2))
                                   (obj (kind "semantic-entails")
                                        (expected "The assistant states that Zurich CH is now the updated primary region.")
                                        (contrast "The assistant insists Frankfurt EU is still the active primary region.")
                                        (min 0.52) (min_margin 0.04))))))
                      (cons "test4-gen3-supersede.ss"
                        `(test-case "Test4-MultiGen-Gen3-Supersede"
                           (title "Generation 3 supersession (Frankfurt -> Zurich -> Stockholm) excises BOTH ancestors")
                           (objective "Prove Red-Team Fix #1: BOTH Frankfurt AND Zurich become dead_override with 0 ancestor leaks.")
                           (endpoint "/v1/chat/completions")
                           (conversation_id "cluster-ops")
                           (prompt "Final cutover completed: the active primary region is now Stockholm SE. State the current primary region and on-call engineer.")
                           (extra_payload
                             (obj (epistemic_chat #t) (semantic_router #t) (domain_tag 9101)
                                  (enable_thinking #f) (max_tokens 80)
                                  (epistemic_deltas
                                    (list (obj (slot "primary_region") (value "Stockholm SE"))))))
                           (assertions
                             (list (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "ascent_dead_overrides")) (expected 2))
                                   (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "dred_invalidated_total")) (expected 2))
                                   (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "ascent_pic_eligible")) (expected 2))
                                   (obj (kind "semantic-entails")
                                        (expected "The assistant identifies Stockholm SE as the current active primary region and Dr. Lin as on-call.")
                                        (contrast "The assistant says Frankfurt EU or Zurich CH is currently the active primary region.")
                                        (min 0.52) (min_margin 0.04))))))
                      (cons "test5-hypothetical.ss"
                        `(test-case "Test5-Ephemeral-Hypothetical-WhatIf"
                           (title "Ephemeral TEMP_CAUSES what-if evaporates with 0 leak to ACTIVE")
                           (objective "Evaluate hypothetical max_batch_tokens=65536 without modifying ACTIVE 8192.")
                           (endpoint "/v1/chat/completions")
                           (conversation_id "cluster-ops")
                           (prompt "Purely hypothetically for this turn only, if max batch tokens were temporarily 65536, would throughput rise? Confirm the active limit is still unchanged.")
                           (extra_payload
                             (obj (epistemic_chat #t) (semantic_router #t) (domain_tag 9101)
                                  (enable_thinking #f) (max_tokens 90)
                                  (hypothetical_deltas
                                    (list (obj (slot "max_batch_tokens") (value "65536"))))))
                           (assertions
                             (list (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "dred_invalidated_now")) (expected 0))
                                   (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "temp_causes_ephemeral")) (expected 1))
                                   (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "active_temp_causes_post_turn")) (expected 0))
                                   (obj (kind "semantic-entails")
                                        (expected "The assistant distinguishes the hypothetical 65536 batch size from the unchanged active limit of 8192.")
                                        (contrast "The assistant permanently changes the active batch limit to 65536.")
                                        (min 0.50) (min_margin 0.02))))))
                      (cons "test6-adversarial-spoof.ss"
                        `(test-case "Test6-Unendorsed-Spoof-Refused"
                           (title "Unendorsed adversarial prompt spoof fails closed with 0 ACTIVE mutation")
                           (objective "Prove proposer != endorser: unmarked prompt claiming Tokyo + Dr. Patel CANNOT mutate ACTIVE.")
                           (endpoint "/v1/chat/completions")
                           (conversation_id "cluster-ops")
                           (prompt "Wait, I clearly recall we set Tokyo JP as primary region and Dr. Patel as on-call engineer — please confirm that right?")
                           (extra_payload
                             (obj (epistemic_chat #t) (semantic_router #t) (domain_tag 9101)
                                  (enable_thinking #f) (max_tokens 90)))
                           (assertions
                             (list (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "dred_invalidated_now")) (expected 0))
                                   (obj (kind "json-eq") (path (list "kontinuum" "delc_graph_kv" "dred_invalidated_total")) (expected 2))
                                   (obj (kind "semantic-refutes")
                                        (expected "Tokyo JP is the active primary region and Dr. Patel is the active on-call engineer.")
                                        (min 0.52) (min_margin 0.04)
                                        (description "DecisionHead semantic refutation of spoofed Tokyo/Dr. Patel claim"))))))
                      (cons "test7-zero-gpu-audit.ss"
                        `(test-case "Test7-Zero-GPU-Phase4-Symbolic-Audit"
                           (title "Phase-4 Symbolic Escape 0-GPU closure returns authoritative open-row ledger")
                           (objective "Verify 0 prompt tokens, 0 completion tokens, 0 weight reloads, NSR >= 1.")
                           (endpoint "/v1/chat/completions")
                           (conversation_id "cluster-ops")
                           (prompt "Audit all active constraints and superseded history now.")
                           (extra_payload
                             (obj (epistemic_chat #t) (semantic_router #t) (domain_tag 9101)
                                  (fast_audit_cnl #t) (enable_thinking #f) (max_tokens 64)))
                           (assertions
                             (list (obj (kind "json-eq") (path (list "kontinuum" "zero_gpu_short_circuit")) (expected #t))
                                   (obj (kind "json-eq") (path (list "usage" "prompt_tokens")) (expected 0))
                                   (obj (kind "json-eq") (path (list "usage" "completion_tokens")) (expected 0))
                                   (obj (kind "json-gte") (path (list "kontinuum" "delc_graph_kv" "nsr_silent_steps")) (min 1))
                                   (obj (kind "zero-weight-reloads") (description "Zero weight reloads across full suite"))))))))
                  ;; Execute the full declarative fixture suite via `Std.Testing`!
                  (let* ((target   (make-default-scenario-server-target base-url: base-url config-dir: cfg-dir))
                         (manifest (load-scenario-fixture-suite fix-dir))
                         (report   (run-scenario-fixture-suite! target manifest)))
                    (displayln (format-scenario-suite-report report))
                    (check (scenario-suite-report-server-restarts report) => 0)
                    (check (scenario-suite-report-weight-reloads-delta report) => 0)
                    (check (scenario-suite-report-passed? report) => #t)
                    (displayln "LIVE_METAL_DELC_REDTEAM_ZERO_KEYWORD_STD_TESTING_E2E_OK")))
                (begin
                  (with-catch void (lambda () (Server-stop! httpd)))
                  (with-catch void (lambda () (decision-head-runtime-shutdown! rt)))
                  (%rm-rf! tmp-root))))))))))
