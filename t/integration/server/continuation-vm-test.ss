;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Server Unit Suite: Route-1 Continuation-Native Programmable
;;; Inference-Time Compute VM, Async fan-out Verifiers & 0-ULP RLVR/GRPO Rollouts
;;; (`compiler/program-ir/core.ss`, `server/actor-protocol/features/epistemic-control/program-verifiers.ss`,
;;; `server/scheduler-plane/features/continuation-session/continuation-vm.ss`, `server/wire/route-contract.ss`).

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/test
        :std/os/pid
        :std/sync/atomic
        :tao3k/kontinuum/compiler/program-ir/core
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/program-verifiers
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/continuation-vm)

(export continuation-vm-test)

(def (%write-vm-mini-tok path)
  (call-with-output-file path
    (lambda (op)
      (display
        (string-append
          "{\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],"
          "\"model\":{\"type\":\"BPE\",\"vocab\":{"
          "\"<|im_end|>\":0,\"{\":1,\"}\":2,\"a\":3,\"b\":4,\"c\":5,\"d\":6,\"e\":7,"
          "\"f\":8,\"g\":9,\"h\":10,\"i\":11,\"j\":12,\"k\":13,\"l\":14,\"m\":15,"
          "\"n\":16,\"o\":17,\"p\":18,\"q\":19,\"r\":20,\"s\":21,\"t\":22,\"u\":23,"
          "\"v\":24,\"w\":25,\"x\":26,\"y\":27,\"z\":28,\" \":29,\"\\\":\":30,\"1\":31"
          "},\"merges\":[]}}")
        op))))

(def (%mk-test-server-state tok model arena eng bctx bctx-pf radix max-batch max-seq tpb)
  (let ((bpb (c-kont-model-kv-block-bytes model)))
    (make-server-state
      "synth-vm-model" model tok (make-vector 10 -1) arena eng bctx bctx-pf radix
      max-batch max-seq 256 bpb tpb 32
      (make-hash-table) (make-hash-table)
      (create-fact-store) (create-graph-kv-store) #f
      (make-completion-fifo-gate 'kont-vm-q) #f '()
      (make-atomic-fxbox 0) (make-atomic-fxbox 1)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      "audit" "native_0ulp" #t 1
      '() '() (make-atomic-fxbox 0)
      #f -1 #f
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def continuation-vm-test
  (test-suite "Route-1 Continuation-Native Programmable Inference VM & 0-ULP RLVR"

    (test-case "fail-closed route-contract validation rejects eval, bad budgets & conflicting fields"
      (let ((good-prog
             (hash ("messages" (list (hash ("role" "user") ("content" "solve"))))
                   ("inference_program"
                    (hash ("strategy" "race_verified")
                          ("branches" 4)
                          ("max_branch_tokens" 16)
                          ("budget" (hash ("max_tokens" 128) ("max_branches" 4)
                                          ("max_rewinds" 2) ("max_wall_ms" 5000)))
                          ("verifier" (hash ("kind" "json_schema_keys")
                                            ("required_keys" '("ans"))))))))
            (good-rlvr
             (hash ("messages" (list (hash ("role" "user") ("content" "rollout"))))
                   ("rlvr_rollout"
                    (hash ("group_size" 8) ("base_seed" 42) ("turns" 2)
                          ("max_tokens" 32) ("return_token_ids" #t) ("return_logprobs" #t)))))
            (bad-eval
             (hash ("inference_program"
                    (hash ("strategy" "race_verified")
                          ("eval" "(system \"rm -rf /\")")
                          ("budget" (hash ("max_tokens" 64) ("max_branches" 2)
                                          ("max_rewinds" 0) ("max_wall_ms" 1000)))))))
            (bad-shell
             (hash ("inference_program"
                    (hash ("strategy" "race_verified")
                          ("budget" (hash ("max_tokens" 64) ("max_branches" 2)
                                          ("max_rewinds" 0) ("max_wall_ms" 1000)))
                          ("verifier" (hash ("kind" "none") ("shell_cmd" "id")))))))
            (bad-budget
             (hash ("inference_program"
                    (hash ("strategy" "race_verified")
                          ("budget" (hash ("max_tokens" 999999) ("max_branches" 2)
                                          ("max_rewinds" 0) ("max_wall_ms" 1000)))))))
            (bad-conflict
             (hash ("inference_program"
                    (hash ("strategy" "race_verified")
                          ("budget" (hash ("max_tokens" 64) ("max_branches" 2)
                                          ("max_rewinds" 0) ("max_wall_ms" 1000)))))
                   ("rlvr_rollout" (hash ("group_size" 4)))))
            (bad-stream
             (hash ("stream" #t)
                   ("rlvr_rollout" (hash ("group_size" 4))))))
        (check (validate-canonical-generate-request good-prog) => #f)
        (check (validate-canonical-generate-request good-rlvr) => #f)
        (check (string? (validate-canonical-generate-request bad-eval)) => #t)
        (check (string? (validate-canonical-generate-request bad-shell)) => #t)
        (check (string? (validate-canonical-generate-request bad-budget)) => #t)
        (check (string? (validate-canonical-generate-request bad-conflict)) => #t)
        (check (string? (validate-canonical-generate-request bad-stream)) => #t)))

    (test-case "fan-out parallel verifiers: built-in JSON/keys, Byte-DFA regex, fail-closed & opt-in SQLite + Python"
      (reset-program-verifier-metrics!)
      ;; 1. Built-in JSON schema keys across 4 candidates in parallel
      (let* ((vs (parse-verifier-spec (hash ("kind" "json_schema_keys")
                                            ("required_keys" '("sql" "ok"))
                                            ("forbid_substrings" '("DROP")))))
             (cands (vector "{\"sql\":\"SELECT 1\",\"ok\":true}"
                            "{\"sql\":\"DROP TABLE x\",\"ok\":true}"
                            "not json at all"
                            "{\"sql\":\"SELECT 2\",\"ok\":false}"))
             (res (fanout-verify-candidates-parallel! vs cands 4)))
        (check (vector-ref (vector-ref res 0) 0) => #t)
        (check (vector-ref (vector-ref res 1) 0) => #f)
        (check (vector-ref (vector-ref res 1) 3) => "DROP")
        (check (vector-ref (vector-ref res 2) 0) => #f)
        (check (vector-ref (vector-ref res 3) 0) => #t)
        (check (>= (hash-ref (program-verifier-metrics) "parallel_verify_waves") 1) => #t))
      ;; 2. Byte-DFA regex verifier
      (let* ((rv (parse-verifier-spec (hash ("kind" "regex_match")
                                            ("regex_pattern" "\\{\"ans\":[0-9]+\\}"))))
             (r-ok (verify-single-candidate rv "{\"ans\":42}"))
             (r-no (verify-single-candidate rv "{\"ans\":\"bad\"}")))
        (check (vector-ref r-ok 0) => #t)
        (check (vector-ref r-no 0) => #f))
      ;; 3. External SQLite & Python verifiers fail-closed when env unset, succeed when opted-in
      (let ((prev-env (getenv "KONTINUUM_ALLOW_EXTERNAL_VERIFIER" #f)))
        (unwind-protect
          (begin
            (setenv "KONTINUUM_ALLOW_EXTERNAL_VERIFIER" "0")
            (let* ((sv (parse-verifier-spec
                         (hash ("kind" "sql_readonly")
                               ("sql_setup" "CREATE TABLE t(x INT); INSERT INTO t VALUES (10),(20);")
                               ("sql_expect_substr" "30"))))
                   (r-dis (verify-single-candidate sv "SELECT SUM(x) FROM t;")))
              (check (vector-ref r-dis 0) => #f)
              (check (vector-ref r-dis 2) => "external_verifier_disabled"))
            (setenv "KONTINUUM_ALLOW_EXTERNAL_VERIFIER" "1")
            (let* ((sv (parse-verifier-spec
                         (hash ("kind" "sql_readonly")
                               ("sql_setup" "CREATE TABLE t(x INT); INSERT INTO t VALUES (10),(20);")
                               ("sql_expect_substr" "30"))))
                   (cands (vector "```sql\nSELECT 999;\n```"
                                  "```sql\nSELECT SUM(x) FROM t;\n```"
                                  "INVALID SQL SYNTAX"
                                  "SELECT AVG(x) FROM t;"))
                   (res (fanout-verify-candidates-parallel! sv cands 4)))
              (check (vector-ref (vector-ref res 0) 0) => #f)
              (check (vector-ref (vector-ref res 1) 0) => #t)
              (check (vector-ref (vector-ref res 2) 0) => #f)
              (check (vector-ref (vector-ref res 3) 0) => #f))
            (let* ((pv (parse-verifier-spec
                         (hash ("kind" "python_unittest")
                               ("python_test_harness" "assert add(2, 3) == 5"))))
                   (p-ok (verify-single-candidate pv "```python\ndef add(a, b):\n    return a + b\n```"))
                   (p-no (verify-single-candidate pv "```python\ndef add(a, b):\n    return a - b\n```")))
              (check (vector-ref p-ok 0) => #t)
              (check (vector-ref p-no 0) => #f)))
          (if prev-env
            (setenv "KONTINUUM_ALLOW_EXTERNAL_VERIFIER" prev-env)
            (setenv "KONTINUUM_ALLOW_EXTERNAL_VERIFIER" "0")))))

    (test-case "Continuation VM executes all 6 primitives on live Hybrid-SSM model with 0-ULP RLVR parity and 0 leaks"
      (reset-continuation-vm-metrics!)
      (let* ((tok-path (string-append "/tmp/kont-vm-unit-tok-" (number->string (getpid)) ".json"))
             (_ (%write-vm-mini-tok tok-path))
             (tok (c-kont-tok-load tok-path))
             (V (c-kont-tok-vocab-size tok))
             (tpb 8)
             (m (c-kont-model-create-hybrid-ssm 4 32 4 2 1 4 8 8 4 "SSSA" 0 0 0 64 V tpb 7771))
             (bpb (c-kont-model-kv-block-bytes m))
             (a (emmu-arena-create 256 bpb))
             (eng (c-kont-engine-create "cpu" m a 32 64))
             (bctx (c-kont-batch-ctx-create m 32 64))
             (bctx-pf (c-kont-batch-ctx-create m 32 64))
             (radix (radix-create a 32))
             (st (%mk-test-server-state tok m a eng bctx bctx-pf radix 16 64 tpb))
             (sc (default-kv-scope "1:0:1:16"))
             (prompt "abcd efgh ijkl mnop qrst"))
        (when (file-exists? tok-path) (delete-file tok-path))
        (unwind-protect
          (begin
            ;; (A) Primitive 6 one-shot linear-effect guard directly verified
            (let ((dummy-br (make-vm-branch 0 1 #f #f #f #f 'active 'stop 4 1 -1 0 0 -1 '() '() "" 0
                                            0 1 0 0 0 (make-atomic-fxbox 0) #f 0.0 "" #f 0.0 0
                                            (vector '#s32() 0 0) 0 1 0 #f))
                  (calls 0))
              (check (vm-with-linear-effect! dummy-br (lambda () (set! calls (fx+ calls 1)))) => #t)
              (check (vm-with-linear-effect! dummy-br (lambda () (set! calls (fx+ calls 1)))) => #f)
              (check calls => 1)
              (check (vm-branch-ext-effect-count dummy-br) => 1)
              (check (vm-branch-committed-out-pos dummy-br) => 4)
              (check (vm-branch-tool-commit-floor dummy-br) => 4)
              (check (vm-branch-unified-barrier-floor dummy-br) => 4))

            ;; (B) `verify_and_rewind` on Hybrid-SSM (`ssm-snapshot`): forces SRFI-226 rollback
            ;; with counterfactual first-token ban and zero prompt re-prefill!
            (let* ((rw-spec (parse-inference-program-spec
                              (hash ("strategy" "verify_and_rewind")
                                    ("branches" 2)
                                    ("max_branch_tokens" 6)
                                    ("base_seed" 101)
                                    ("temperature" 0.8)
                                    ("margin_threshold" 50.0) ;; triggers dynamic depth telemetry
                                    ("loop_target_passes" 2)
                                    ("budget" (hash ("max_tokens" 64) ("max_branches" 2)
                                                    ("max_rewinds" 2) ("max_wall_ms" 10000)))
                                    ("verifier" (hash ("kind" "contains_all")
                                                      ("contains_all" '("IMPOSSIBLE_TOKEN_XYZ")))))))
                   (rw-res (execute-continuation-program! st "vm-rw-1" prompt rw-spec "1:0:1:16" sc #f #t)))
              (check (hash-ref rw-res "state_kind") => "ssm-snapshot")
              (check (hash-ref rw-res "prompt_prefills") => 1)
              (check (hash-ref rw-res "reprefilled_prompt_tokens") => 0)
              (check (>= (hash-ref rw-res "rewinds_executed") 2) => #t)
              (check (> (hash-ref rw-res "cow_prefix_blocks_saved") 0) => #t)
              (check (> (hash-ref rw-res "loop_escalations") 0) => #t)
              (check (hash-ref rw-res "live_cow_slabs_delta") => 0)
              (check (emmu-arena-live-blocks a) => 0))

            ;; (C) `race_verified` (`K=4`): unique CAS winner commits 1 linear effect & prunes 3 losers!
            (let* ((rc-spec (parse-inference-program-spec
                              (hash ("strategy" "race_verified")
                                    ("branches" 4)
                                    ("max_branch_tokens" 5)
                                    ("base_seed" 202)
                                    ("temperature" 0.7)
                                    ("budget" (hash ("max_tokens" 64) ("max_branches" 4)
                                                    ("max_rewinds" 1) ("max_wall_ms" 10000)))
                                    ("verifier" (hash ("kind" "none"))))))
                   (rc-res (execute-continuation-program! st "vm-race-1" prompt rc-spec "1:0:1:16" sc #f #t)))
              (check (hash-ref rc-res "verified") => #t)
              (check (>= (hash-ref rc-res "winner_index") 0) => #t)
              (check (hash-ref rc-res "linear_effects_committed") => 1)
              (check (hash-ref rc-res "losers_pruned") => 3)
              (check (hash-ref rc-res "prompt_prefills") => 1)
              (check (hash-ref rc-res "reprefilled_prompt_tokens") => 0)
              (check (hash-ref rc-res "live_cow_slabs_delta") => 0)
              (check (emmu-arena-live-blocks a) => 0))

            ;; (D) 0-ULP RLVR/GRPO Group Rollout (`G=8`, `temp=0.7`) bit-exact vs standalone `G=1`!
            (let* ((base-seed 20260401)
                   (rl-spec (parse-rlvr-rollout->program-spec
                              (hash ("group_size" 8) ("base_seed" base-seed)
                                    ("turns" 1) ("max_tokens" 8)
                                    ("temperature" 0.7) ("return_token_ids" #t)
                                    ("return_logprobs" #t) ("verify_0ulp" #t)
                                    ("verifier" (hash ("kind" "forbid_substrings")
                                                      ("forbid_substrings" '("zzzz")))))))
                   (grp-res (execute-continuation-program! st "vm-rlvr-g8" prompt rl-spec "1:0:1:16" sc #f #t))
                   (trajs (hash-ref grp-res "trajectories")))
              (check (length trajs) => 8)
              (check (hash-ref grp-res "prompt_prefills") => 1)
              (check (hash-ref grp-res "reprefilled_prompt_tokens") => 0)
              (check (hash-ref grp-res "cow_prefix_blocks_saved")
                     => (program-cow-prefix-blocks-saved 8 (hash-ref grp-res "prefix_blocks")))
              (check (hash-ref grp-res "batch_invariant_0ulp") => #t)
              (check (hash-ref grp-res "max_drift_ulp") => 0)
              (check (hash-ref grp-res "live_cow_slabs_delta") => 0)
              ;; Cross-verify trajectories 0, 3, 7 against standalone `G=1` calls (`seed = base_seed + idx`)
              (for-each
                (lambda (idx)
                  (let* ((tr (list-ref trajs idx))
                         (s1-spec (parse-rlvr-rollout->program-spec
                                    (hash ("group_size" 1) ("base_seed" (+ base-seed idx))
                                          ("turns" 1) ("max_tokens" 8)
                                          ("temperature" 0.7) ("return_token_ids" #t)
                                          ("return_logprobs" #t) ("verify_0ulp" #t))))
                         (s1-res (execute-continuation-program! st "vm-rlvr-g1" prompt s1-spec "1:0:1:16" sc #f #t))
                         (tr1 (car (hash-ref s1-res "trajectories"))))
                    (check (hash-ref tr "token_ids") => (hash-ref tr1 "token_ids"))
                    (check (hash-ref tr "token_logprobs") => (hash-ref tr1 "token_logprobs"))
                    (check (hash-ref tr "logits_chain_fnv64") => (hash-ref tr1 "logits_chain_fnv64"))))
                '(0 3 7)))

            ;; (E) Multi-turn RLVR (`G=4`, `turns=2`): coalesced multi-sequence feedback delta!
            (let* ((mt-spec (parse-rlvr-rollout->program-spec
                              (hash ("group_size" 4) ("base_seed" 9001)
                                    ("turns" 2) ("max_tokens" 5)
                                    ("temperature" 0.7)
                                    ("verifier" (hash ("kind" "contains_all")
                                                      ("contains_all" '("NEVER_PRESENT_XYZ")))))))
                   (mt-res (execute-continuation-program! st "vm-rlvr-mt" prompt mt-spec "1:0:1:16" sc #f #t))
                   (trajs (hash-ref mt-res "trajectories")))
              (check (length trajs) => 4)
              (check (hash-ref mt-res "prompt_prefills") => 1)
              (check (hash-ref mt-res "reprefilled_prompt_tokens") => 0)
              (check (> (hash-ref mt-res "coalesced_feedback_waves") 0) => #t)
              (check (hash-ref (car trajs) "turns_done") => 2)
              (check (hash-ref mt-res "live_cow_slabs_delta") => 0)
              (check (emmu-arena-live-blocks a) => 0))

            ;; (F) Global Spine O(1) COW Reuse inside Continuation VM (`warm_spine == cold` 0-ULP!)
            (let* ((c4-rcpt (hash ("spine_hash" 987654321)
                                  ("spine_char_len" 18)))
                   (sp-spec (parse-rlvr-rollout->program-spec
                              (hash ("group_size" 4) ("base_seed" 31337)
                                    ("turns" 1) ("max_tokens" 6)
                                    ("temperature" 0.7) ("return_token_ids" #t)
                                    ("return_logprobs" #t) ("verify_0ulp" #t))))
                   (cold-res (execute-continuation-program! st "vm-sp-cold" prompt sp-spec "1:0:1:16" sc #f #t c4-rcpt))
                   (warm-res (execute-continuation-program! st "vm-sp-warm" prompt sp-spec "1:0:1:16" sc #f #t c4-rcpt)))
              (check (hash-ref cold-res "spine_hit") => #f)
              (check (> (hash-ref cold-res "spine_pinned_slabs") 0) => #t)
              (check (hash-ref cold-res "live_cow_slabs_delta") => 0)
              (check (hash-ref warm-res "spine_hit") => #t)
              (check (> (hash-ref warm-res "cached_prompt_tokens") 0) => #t)
              (check (< (hash-ref warm-res "prefilled_prompt_tokens")
                        (hash-ref cold-res "prefilled_prompt_tokens")) => #t)
              (check (hash-ref warm-res "spine_pinned_slabs") => 0)
              (check (hash-ref warm-res "live_cow_slabs_delta") => 0)
              ;; Exact 0-ULP parity between Cold and Global-Spine Warm across all 4 trajectories!
              (let ((ct (hash-ref cold-res "trajectories"))
                    (wt (hash-ref warm-res "trajectories")))
                (let lp ((i 0))
                  (when (< i 4)
                    (check (hash-ref (list-ref wt i) "token_ids")
                           => (hash-ref (list-ref ct i) "token_ids"))
                    (check (hash-ref (list-ref wt i) "token_logprobs")
                           => (hash-ref (list-ref ct i) "token_logprobs"))
                    (check (hash-ref (list-ref wt i) "logits_chain_fnv64")
                           => (hash-ref (list-ref ct i) "logits_chain_fnv64"))
                    (lp (+ i 1)))))
              ;; Sweep global spines cleanly -> exact 0 live slabs!
              (sweep-global-spines! st (+ (now-ms) 9999999) #t)
              (check (emmu-arena-live-blocks a) => 0)))
          (begin
            (radix-destroy! radix)
            (c-kont-batch-ctx-destroy bctx-pf)
            (c-kont-batch-ctx-destroy bctx)
            (c-kont-engine-destroy eng)
            (emmu-arena-destroy! a)
            (c-kont-model-destroy m)
            (c-kont-tok-destroy tok)))))))
