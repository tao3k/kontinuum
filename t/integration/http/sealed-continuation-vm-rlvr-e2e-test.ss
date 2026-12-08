;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live HTTP End-to-End Suite for Priority 2 (Route 1):
;;;   1. Live `Qwen2.5-0.5B-Instruct` (Metal/CPU):
;;;      - `/health` advertises `continuation_vm: true`, `rlvr_0ulp_rollout: true`
;;;      - Fail-closed HTTP 400 on forbidden `eval` / out-of-budget `inference_program`
;;;      - `race_verified` (`K=4`) with live `sqlite3 :memory:` AND `python3 -I -S`
;;;        verifiers (`KONTINUUM_ALLOW_EXTERNAL_VERIFIER=1`): single shared-prefix
;;;        prefill (`prompt_prefills == 1`, `reprefilled_prompt_tokens == 0`),
;;;        COW prefix savings, and zero slab leaks (`live_cow_slabs_delta == 0`).
;;;      - `rlvr_rollout` (`G=8`, `temperature=0.7`, `base_seed=20260401`,
;;;        `return_token_ids=true`, `return_logprobs=true`, `verify_0ulp=true`):
;;;        cross-verified against standalone `G=1` calls (`seed = base_seed + i`)
;;;        -> 8/8 bit-identical `token_ids`, exact `max |lp(B=1)-lp(B=8)| == 0.0`
;;;        (`0 ULP`), exact 8/8 `logits_chain_fnv64`, exact COW savings `(G-1)*P`.
;;;      - Multi-turn RLVR (`G=4`, `turns=2`): appends verifier feedback delta
;;;        without re-prefilling prompt tokens, zero hangs, zero leaks.
;;;   2. Live Synthetic Hybrid-SSM GGUF (`KONT_STATE_SSM_SNAPSHOT`):
;;;      - `verify_and_rewind` forces SRFI-226 atomic 6-tuple rollback on
;;;        `ssm-snapshot` (`rewinds_executed >= 2`, `reprefilled_prompt_tokens == 0`,
;;;        `live_cow_slabs_delta == 0`), proving zero SSM corruption across rewinds.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/test
        :std/os/signal
        :tao3k/kontinuum/csrc/ffi
        "./http-e2e-helpers.ss")

(export sealed-continuation-vm-rlvr-e2e-test)

(def (%stop-clean! proc)
  (with-catch void (lambda () (kill (process-pid proc) SIGTERM)))
  (let ((rc (with-catch (lambda (_) -1) (lambda () (process-status proc 10.0 -1)))))
    (with-catch void (lambda () (close-port proc)))
    rc))

(def (%launch-serve serve-bin model-path format-req dtype-req backend port max-batch max-seq allow-ext? (disk-dir #f))
  (open-process
    (list path: "/usr/bin/env"
          arguments:
            (append
              (list (string-append "KONTINUUM_PORT=" (number->string port))
                    (string-append "KONTINUUM_MODEL_DIR=" model-path)
                    (string-append "KONTINUUM_FORMAT=" format-req)
                    (string-append "KONTINUUM_DTYPE=" dtype-req)
                    (string-append "KONTINUUM_BACKEND=" backend)
                    "KONTINUUM_LINEAR_MODE=audit"
                    (string-append "KONTINUUM_MAX_BATCH=" (number->string max-batch))
                    "KONTINUUM_ARENA_BLOCKS=1024"
                    (string-append "KONTINUUM_MAX_SEQ_LEN=" (number->string max-seq))
                    (string-append "KONTINUUM_ALLOW_EXTERNAL_VERIFIER=" (if allow-ext? "1" "0")))
              (if disk-dir
                (list (string-append "KONTINUUM_KV_DISK_DIR=" disk-dir)
                      "KONTINUUM_KV_DISK_MAX_MB=256")
                '())
              (list serve-bin "-:p4,max-heap=2G"))
          stdin-redirection: #f
          stdout-redirection: #t
          stderr-redirection: #t)))

(def (%max-abs-lp-diff xs ys)
  (let lp ((a xs) (b ys) (mx 0.0))
    (if (or (null? a) (null? b))
      mx
      (let ((d (abs (- (exact->inexact (car a)) (exact->inexact (car b))))))
        (lp (cdr a) (cdr b) (if (> d mx) d mx))))))

(def sealed-continuation-vm-rlvr-e2e-test
  (test-suite "Live HTTP E2E: Route-1 Continuation VM, Async Verifiers & 0-ULP RLVR/GRPO"

    (test-case "Live Qwen2.5-0.5B: health, fail-closed 400, SQLite/Python race_verified, G=8 0-ULP RLVR & multi-turn"
      (let* ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
             (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-0.5B-Instruct"))
             (backend   (if (= (c-kont-backend-available "metal") 1) "metal" "cpu")))
        (check (file-exists? serve-bin) => #t)
        (check (file-exists? model-dir) => #t)
        (let* ((port (%pick-free-port))
               (proc (%launch-serve serve-bin model-dir "auto" "q4_0" backend port 16 1024 #t)))
          (unwind-protect
            (begin
              (check (%wait-health port proc 60.0) => #t)
              ;; 1. Health advertises Route 1 capabilities
              (let-values (((st h) (%http-json port "GET" "/health" #f)))
                (check st => 200)
                (check (%hget h "continuation_vm") => #t)
                (check (%hget h "rlvr_0ulp_rollout") => #t)
                (check (%hget h "batch_invariant_0ulp") => #t))

              ;; 2. Fail-closed HTTP 400 on forbidden eval injection
              (let-values (((st _j)
                            (%http-json port "POST" "/v1/chat/completions"
                              (hash ("messages" (list (hash ("role" "user") ("content" "hi"))))
                                    ("inference_program"
                                     (hash ("strategy" "race_verified")
                                           ("eval" "(+ 1 2)")
                                           ("budget" (hash ("max_tokens" 32) ("max_branches" 2)
                                                           ("max_rewinds" 0) ("max_wall_ms" 5000)))))))))
                (check st => 400))

              ;; 3. Live `race_verified` with `sqlite3 :memory:` verifier (K=4, single prefill)
              (let-values (((st j)
                            (%http-json port "POST" "/v1/chat/completions"
                              (hash ("messages"
                                     (list (hash ("role" "system")
                                                 ("content" "Output ONLY a single SQLite SELECT query returning 42. No markdown prose."))
                                           (hash ("role" "user")
                                                 ("content" "Write a SQLite query: SELECT 42;"))))
                                    ("temperature" 0.6)
                                    ("inference_program"
                                     (hash ("strategy" "race_verified")
                                           ("branches" 4)
                                           ("max_branch_tokens" 18)
                                           ("base_seed" 777)
                                           ("clause_delimiters" '(";"))
                                           ("budget" (hash ("max_tokens" 128) ("max_branches" 4)
                                                           ("max_rewinds" 2) ("max_wall_ms" 20000)))
                                           ("verifier" (hash ("kind" "sql_readonly")
                                                             ("sql_setup" "CREATE TABLE v(n INT); INSERT INTO v VALUES (42);")
                                                             ("sql_expect_substr" "42")))))))))
                (check st => 200)
                (let ((vm (%hpath j "kontinuum" "continuation_vm")))
                  (check (%hget vm "prompt_prefills") => 1)
                  (check (%hget vm "reprefilled_prompt_tokens") => 0)
                  (check (> (%hget vm "cow_prefix_blocks_saved") 0) => #t)
                  (check (%hget vm "live_cow_slabs_delta") => 0)
                  (check (%hget vm "batch_invariant_0ulp") => #t)))

              ;; 4. Live `race_verified` with `python_unittest` verifier (`python3 -I -S`)
              (let-values (((st j)
                            (%http-json port "POST" "/v1/chat/completions"
                              (hash ("messages"
                                     (list (hash ("role" "system")
                                                 ("content" "Return ONLY Python code defining def sq(x): return x * x"))
                                           (hash ("role" "user")
                                                 ("content" "Write def sq(x): return x * x"))))
                                    ("temperature" 0.4)
                                    ("inference_program"
                                     (hash ("strategy" "race_verified")
                                           ("branches" 4)
                                           ("max_branch_tokens" 24)
                                           ("base_seed" 888)
                                           ("budget" (hash ("max_tokens" 192) ("max_branches" 4)
                                                           ("max_rewinds" 1) ("max_wall_ms" 20000)))
                                           ("verifier" (hash ("kind" "python_unittest")
                                                             ("python_test_harness" "assert sq(6) == 36")))))))))
                (check st => 200)
                (let ((vm (%hpath j "kontinuum" "continuation_vm")))
                  (check (%hget vm "prompt_prefills") => 1)
                  (check (%hget vm "reprefilled_prompt_tokens") => 0)
                  (check (%hget vm "live_cow_slabs_delta") => 0)))

              ;; 5. Live 0-ULP RLVR/GRPO Group Rollout (`G=8`, `temp=0.7`) vs standalone `G=1`!
              (let* ((base-seed 20260401)
                     (msgs (list (hash ("role" "system") ("content" "You are a concise math assistant."))
                                 (hash ("role" "user") ("content" "Compute 17 * 23 and explain briefly."))))
                     (mk-rlvr
                      (lambda (g sd)
                        (hash ("messages" msgs)
                              ("temperature" 0.7)
                              ("rlvr_rollout"
                               (hash ("group_size" g)
                                     ("base_seed" sd)
                                     ("turns" 1)
                                     ("max_tokens" 16)
                                     ("return_token_ids" #t)
                                     ("return_logprobs" #t)
                                     ("verify_0ulp" #t)
                                     ("verifier" (hash ("kind" "contains_all")
                                                       ("contains_all" '("391"))))))))))
                (let-values (((st j) (%http-json port "POST" "/v1/chat/completions" (mk-rlvr 8 base-seed))))
                  (check st => 200)
                  (let* ((choices (%hget j "choices"))
                         (vm (%hpath j "kontinuum" "continuation_vm"))
                         (trajs (%hget vm "trajectories")))
                    (check (length choices) => 8)
                    (check (length trajs) => 8)
                    (check (%hget vm "prompt_prefills") => 1)
                    (check (%hget vm "reprefilled_prompt_tokens") => 0)
                    (check (%hget vm "cow_prefix_blocks_saved")
                           => (* 7 (%hget vm "prefix_blocks")))
                    (check (%hget vm "batch_invariant_0ulp") => #t)
                    (check (%hget vm "max_drift_ulp") => 0)
                    (check (%hget vm "live_cow_slabs_delta") => 0)
                    ;; Cross-verify ALL 8 trajectories against standalone `G=1` (`seed = base_seed + i`)
                    (let lp ((i 0))
                      (when (< i 8)
                        (let-values (((s1 j1) (%http-json port "POST" "/v1/chat/completions" (mk-rlvr 1 (+ base-seed i)))))
                          (check s1 => 200)
                          (let* ((tr1 (car (%hpath j1 "kontinuum" "continuation_vm" "trajectories")))
                                 (trg (list-ref trajs i)))
                            (check (%hget trg "token_ids") => (%hget tr1 "token_ids"))
                            (check (%max-abs-lp-diff (%hget trg "token_logprobs")
                                                     (%hget tr1 "token_logprobs"))
                                   => 0.0)
                            (check (%hget trg "logits_chain_fnv64") => (%hget tr1 "logits_chain_fnv64"))))
                        (lp (+ i 1)))))))

              ;; 6. Live Multi-Turn RLVR (`G=4`, `turns=2`) + `/metrics` verification
              (let-values (((st j)
                            (%http-json port "POST" "/v1/chat/completions"
                              (hash ("messages" (list (hash ("role" "user") ("content" "Say hello in JSON."))))
                                    ("temperature" 0.7)
                                    ("rlvr_rollout"
                                     (hash ("group_size" 4) ("base_seed" 5555)
                                           ("turns" 2) ("max_tokens" 12)
                                           ("verifier" (hash ("kind" "json_schema_keys")
                                                             ("required_keys" '("greeting" "verified_flag"))))))))))
                (check st => 200)
                (let ((vm (%hpath j "kontinuum" "continuation_vm")))
                  (check (%hget vm "prompt_prefills") => 1)
                  (check (%hget vm "reprefilled_prompt_tokens") => 0)
                  (check (%hget vm "live_cow_slabs_delta") => 0)))

              (let-values (((st m) (%http-json port "GET" "/metrics" #f)))
                (check st => 200)
                (let ((cvm (%hget m "continuation_vm")))
                  (check (%hget m "live_cow_slabs") => 0)
                  (check (>= (%hget cvm "programs_run") 12) => #t)
                  (check (>= (%hget cvm "rlvr_groups_run") 10) => #t)
                  (check (> (%hget cvm "cow_prefix_blocks_saved") 0) => #t))))
            (check (%stop-clean! proc) => 0)))))

    (test-case "Live Hybrid-SSM GGUF (`ssm-snapshot`): SRFI-226 verify_and_rewind atomic rollback & 0 leaks"
      (let* ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
             (dir-ssm   "/tmp/kont-p2-hybrid-ssm-e2e-fixture")
             (gguf-path (string-append dir-ssm "/model.gguf"))
             (backend   (if (= (c-kont-backend-available "metal") 1) "metal" "cpu")))
        (when (file-exists? dir-ssm)
          (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" dir-ssm)))))
            (process-status p) (close-port p)))
        (check (c-kont-emit-hybrid-ssm-e2e-fixture dir-ssm 6) => 1)
        (unwind-protect
          (let* ((port (%pick-free-port))
                 (proc (%launch-serve serve-bin gguf-path "auto" "auto" backend port 8 512 #f)))
            (unwind-protect
              (begin
                (check (%wait-health port proc 60.0) => #t)
                (let-values (((st j)
                              (%http-json port "POST" "/v1/completions"
                                (hash ("prompt" "Hybrid SSM atomic rollback test prompt tokens.")
                                      ("temperature" 0.8)
                                      ("inference_program"
                                       (hash ("strategy" "verify_and_rewind")
                                             ("branches" 2)
                                             ("max_branch_tokens" 6)
                                             ("base_seed" 4242)
                                             ("budget" (hash ("max_tokens" 48) ("max_branches" 2)
                                                             ("max_rewinds" 2) ("max_wall_ms" 15000)))
                                             ("verifier" (hash ("kind" "contains_all")
                                                               ("contains_all" '("NEVER_MATCH_ZZZ"))))))))))
                  (check st => 200)
                  (let ((vm (%hpath j "kontinuum" "continuation_vm")))
                    (check (%hget vm "state_kind") => "ssm-snapshot")
                    (check (%hget vm "prompt_prefills") => 1)
                    (check (%hget vm "reprefilled_prompt_tokens") => 0)
                    (check (>= (%hget vm "rewinds_executed") 2) => #t)
                    (check (%hget vm "live_cow_slabs_delta") => 0)))
                (let-values (((st m) (%http-json port "GET" "/metrics" #f)))
                  (check st => 200)
                  (check (%hget m "live_cow_slabs") => 0)))
              (check (%stop-clean! proc) => 0)))
          (when (file-exists? dir-ssm)
            (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" dir-ssm)))))
              (process-status p) (close-port p))))))

    (test-case "Live Ascent Datalog C4 + Continuation VM Global Spine & Cold-Restart Tier-3 Disk Cartridge 0-ULP"
      (let* ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
             (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-0.5B-Instruct"))
             (backend   (if (= (c-kont-backend-available "metal") 1) "metal" "cpu"))
             (disk-dir  "/tmp/kont-vm-spine-cartridge-e2e-disk")
             (rm-disk!  (lambda ()
                          (when (file-exists? disk-dir)
                            (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" disk-dir)))))
                              (process-status p) (close-port p)))))
             (sys-pad   (let lp ((i 0) (acc '()))
                          (if (>= i 16)
                            (apply string-append acc)
                            (lp (+ i 1)
                                (cons "Kontinuum immutable system charter and deterministic 0-ULP RLVR spine policy. " acc)))))
             (rlvr-body
              (lambda (q-suffix)
                (hash ("c4_shield" #t)
                      ("messages"
                       (list (hash ("role" "system") ("content" sys-pad))
                             (hash ("role" "user") ("cache_control" (hash ("type" "ephemeral")))
                                   ("content" "PINNED_PROBLEM_SPEC: Balance starts 140 + 3*75 - 45 = 320."))
                             (hash ("role" "user") ("content" q-suffix))))
                      ("temperature" 0.7)
                      ("rlvr_rollout"
                       (hash ("group_size" 4) ("base_seed" 77701) ("turns" 2) ("max_tokens" 8)
                             ("return_token_ids" #t) ("return_logprobs" #t) ("verify_0ulp" #t)
                             ("verifier" (hash ("kind" "contains_all") ("contains_all" '("NEVER_MATCH_320_XYZ"))))))))))
        (rm-disk!)
        (unwind-protect
          (let ((cold-trajs #f))
            ;; Server Instance #1: Ascent Datalog C4 + Cold VM Spine Pin + Warm HBM Spine Hit
            (let* ((p1 (%pick-free-port))
                   (proc1 (%launch-serve serve-bin model-dir "auto" "q4_0" backend p1 16 1024 #f disk-dir)))
              (unwind-protect
                (begin
                  (check (%wait-health p1 proc1 60.0) => #t)
                  ;; 1. Live Ascent Datalog C4 Graph-KV: PIC admission + cross-session Spine discovery + cyclic 400
                  (let* ((sp-txt "IMMUTABLE_ASCENT_SPINE_PAYLOAD_BLOCK_FOR_LIVE_DATALOG_E2E")
                         (g1 (hash ("context_graph"
                                    (hash ("session_id" "asc-s1") ("root_id" "r1")
                                          ("nodes" (list (hash ("id" "sp") ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("payload" sp-txt))
                                                         (hash ("id" "pic1") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("sp")) ("payload" "indep"))
                                                         (hash ("id" "r1") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("pic1")) ("payload" "q1"))))))
                                   ("max_tokens" 4) ("temperature" 0.0)))
                         (g2 (hash ("context_graph"
                                    (hash ("session_id" "asc-s2") ("root_id" "r2")
                                          ("nodes" (list (hash ("id" "sp") ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("payload" sp-txt))
                                                         (hash ("id" "r2") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("sp")) ("payload" "q2"))))))
                                   ("max_tokens" 4) ("temperature" 0.0)))
                         (g-cyc (hash ("context_graph"
                                       (hash ("session_id" "asc-cyc") ("root_id" "ok")
                                             ("nodes" (list (hash ("id" "ok") ("version" 1) ("stratum" 0) ("suffix" #t) ("parents" '()) ("payload" "ok"))
                                                            (hash ("id" "ca") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("cb")) ("payload" "a"))
                                                            (hash ("id" "cb") ("version" 1) ("stratum" 3) ("suffix" #f) ("parents" '("ca")) ("payload" "b"))))))
                                      ("max_tokens" 4))))
                    (let-values (((s1 j1) (%http-json p1 "POST" "/v1/completions" g1))
                                 ((s2 j2) (%http-json p1 "POST" "/v1/completions" g2))
                                 ((sc _jc) (%http-json p1 "POST" "/v1/completions" g-cyc)))
                      (check s1 => 200)
                      (check s2 => 200)
                      (check sc => 400)
                      (let ((ad1 (%hpath j1 "kontinuum" "c4_graph_kv" "ascent_datalog"))
                            (ad2 (%hpath j2 "kontinuum" "c4_graph_kv" "ascent_datalog")))
                        (check (%hget ad1 "engine") => "gerbil-ascent-semi-naive")
                        (check (%hget ad1 "cycle_free") => #t)
                        (check (>= (%hget ad1 "pic_eligible_count") 1) => #t)
                        (check (%hget ad2 "shared_spine_peers") => '("asc-s1")))))

                  ;; 2. Cold VM RLVR (pins Spine to HBM + Tier-3 Disk Cartridge) + Warm HBM Spine Hit!
                  (let*-values (((s-cold j-cold) (%http-json p1 "POST" "/v1/chat/completions" (rlvr-body "Compute final balance.")))
                                ((s-warm j-warm) (%http-json p1 "POST" "/v1/chat/completions" (rlvr-body "Compute final balance."))))
                    (check s-cold => 200)
                    (check s-warm => 200)
                    (let ((vm-c (%hpath j-cold "kontinuum" "continuation_vm"))
                          (vm-w (%hpath j-warm "kontinuum" "continuation_vm")))
                      (set! cold-trajs (%hget vm-c "trajectories"))
                      (check (%hget vm-c "spine_hit") => #f)
                      (check (> (%hget vm-c "spine_pinned_slabs") 0) => #t)
                      (check (> (%hget vm-c "coalesced_feedback_waves") 0) => #t)
                      (check (%hget vm-c "live_cow_slabs_delta") => 0)
                      (check (%hget vm-w "spine_hit") => #t)
                      (check (> (%hget vm-w "cached_prompt_tokens") 0) => #t)
                      (check (< (%hget vm-w "prefilled_prompt_tokens")
                                (%hget vm-c "prefilled_prompt_tokens")) => #t)
                      (check (%hget vm-w "live_cow_slabs_delta") => 0)
                      ;; 4/4 exact 0-ULP parity between Warm HBM Spine and Cold!
                      (let ((wt (%hget vm-w "trajectories")))
                        (let lp ((i 0))
                          (when (< i 4)
                            (check (%hget (list-ref wt i) "token_ids") => (%hget (list-ref cold-trajs i) "token_ids"))
                            (check (%max-abs-lp-diff (%hget (list-ref wt i) "token_logprobs")
                                                     (%hget (list-ref cold-trajs i) "token_logprobs")) => 0.0)
                            (check (%hget (list-ref wt i) "logits_chain_fnv64") => (%hget (list-ref cold-trajs i) "logits_chain_fnv64"))
                            (lp (+ i 1)))))))

                  ;; 2b. Live HTTP Continuation VM: 0-ULP `speculative_w=4 == w=0` & `fork_on_uncertainty`!
                  (let* ((mk-sp-rlvr (lambda (sw)
                                       (hash ("messages" (list (hash ("role" "user") ("content" "Repeat JSON: {\"ok\":true,\"val\":320,\"tag\":\"exact\"}"))))
                                             ("temperature" 0.0)
                                             ("rlvr_rollout"
                                              (hash ("group_size" 4) ("base_seed" 5151) ("turns" 1) ("max_tokens" 14)
                                                    ("return_token_ids" #t) ("return_logprobs" #t) ("verify_0ulp" #t)
                                                    ("speculative_w" sw) ("use_lineage_pool" #t))))))
                         (fk-body (hash ("messages" (list (hash ("role" "user") ("content" "Answer with one city name:"))))
                                        ("inference_program"
                                         (hash ("strategy" "fork_on_uncertainty") ("branches" 3) ("max_branch_tokens" 6)
                                               ("temperature" 0.0) ("fork_margin_threshold" 50.0)
                                               ("return_token_ids" #t) ("return_logprobs" #t)
                                               ("budget" (hash ("max_tokens" 48) ("max_branches" 3)
                                                               ("max_rewinds" 0) ("max_wall_ms" 15000)))
                                               ("verifier" (hash ("kind" "none"))))))))
                    (let*-values (((s0 j0) (%http-json p1 "POST" "/v1/chat/completions" (mk-sp-rlvr 0)))
                                  ((s4a _j4a) (%http-json p1 "POST" "/v1/chat/completions" (mk-sp-rlvr 4)))
                                  ((s4b j4b) (%http-json p1 "POST" "/v1/chat/completions" (mk-sp-rlvr 4)))
                                  ((sfk jfk) (%http-json p1 "POST" "/v1/chat/completions" fk-body)))
                      (check s0 => 200) (check s4a => 200) (check s4b => 200) (check sfk => 200)
                      (let ((vm0 (%hpath j0 "kontinuum" "continuation_vm"))
                            (vm4 (%hpath j4b "kontinuum" "continuation_vm"))
                            (vmf (%hpath jfk "kontinuum" "continuation_vm")))
                        (check (> (%hget vm4 "spec_waves") 0) => #t)
                        (check (> (%hget vm4 "spec_accepted_tokens") 0) => #t)
                        (check (%hget vm4 "live_cow_slabs_delta") => 0)
                        (let ((t0 (%hget vm0 "trajectories"))
                              (t4 (%hget vm4 "trajectories")))
                          (let lp ((i 0))
                            (when (< i 4)
                              (check (%hget (list-ref t4 i) "token_ids") => (%hget (list-ref t0 i) "token_ids"))
                              (check (%max-abs-lp-diff (%hget (list-ref t4 i) "token_logprobs")
                                                       (%hget (list-ref t0 i) "token_logprobs")) => 0.0)
                              (check (%hget (list-ref t4 i) "logits_chain_fnv64") => (%hget (list-ref t0 i) "logits_chain_fnv64"))
                              (lp (+ i 1)))))
                        (check (%hget vmf "uncertainty_forked") => #t)
                        (check (%hget vmf "branches_spawned") => 3)
                        (check (%hget vmf "losers_pruned") => 2)
                        (check (%hget vmf "live_cow_slabs_delta") => 0))))

                  ;; 3. Metrics expose Ascent Datalog, VM Prefill Spine & Spec/Fork counters
                  (let-values (((sm m) (%http-json p1 "GET" "/metrics" #f)))
                    (check sm => 200)
                    (check (>= (%hpath m "c4_graph_kv" "ascent_datalog_evals") 2) => #t)
                    (check (>= (%hpath m "c4_graph_kv" "ascent_cycles_rejected") 1) => #t)
                    (check (>= (%hpath m "continuation_vm" "prefill" "spine_hits") 1) => #t)
                    (check (>= (%hpath m "continuation_vm" "prefill" "coalesced_feedback_waves") 2) => #t)
                    (check (>= (%hpath m "continuation_vm" "spec_and_fork" "cooperative_quanta") 1) => #t)
                    (check (>= (%hpath m "continuation_vm" "spec_and_fork" "spec_waves") 1) => #t)
                    (check (>= (%hpath m "continuation_vm" "spec_and_fork" "uncertainty_forks") 1) => #t)))
                (check (%stop-clean! proc1) => 0)))

            ;; Server Instance #2 (Cold Restart!): hydrates Tier-3 SHA-256 Disk Cartridge inside VM with 0-ULP!
            (let* ((p2 (%pick-free-port))
                   (proc2 (%launch-serve serve-bin model-dir "auto" "q4_0" backend p2 16 1024 #f disk-dir)))
              (unwind-protect
                (begin
                  (check (%wait-health p2 proc2 60.0) => #t)
                  (let*-values (((s-d j-d) (%http-json p2 "POST" "/v1/chat/completions" (rlvr-body "Compute final balance.")))
                                ((s-f j-f) (%http-json p2 "POST" "/v1/chat/completions" (rlvr-body "Compute final balance."))))
                    (check s-d => 200)
                    (check s-f => 200)
                    (let ((vm-d (%hpath j-d "kontinuum" "continuation_vm"))
                          (vm-f (%hpath j-f "kontinuum" "continuation_vm")))
                      (check (%hget vm-d "disk_restored") => #t)
                      (check (> (%hget vm-d "cached_prompt_tokens") 0) => #t)
                      (check (%hget vm-d "live_cow_slabs_delta") => 0)
                      ;; Follow-up immediately hits re-pinned HBM Global Spine!
                      (check (%hget vm-f "spine_hit") => #t)
                      (check (%hget vm-f "live_cow_slabs_delta") => 0)
                      ;; 4/4 exact 0-ULP parity across cold restart Tier-3 Disk Hydration!
                      (let ((dt (%hget vm-d "trajectories")))
                        (let lp ((i 0))
                          (when (< i 4)
                            (check (%hget (list-ref dt i) "token_ids") => (%hget (list-ref cold-trajs i) "token_ids"))
                            (check (%max-abs-lp-diff (%hget (list-ref dt i) "token_logprobs")
                                                     (%hget (list-ref cold-trajs i) "token_logprobs")) => 0.0)
                            (check (%hget (list-ref dt i) "logits_chain_fnv64") => (%hget (list-ref cold-trajs i) "logits_chain_fnv64"))
                            (lp (+ i 1))))))))
                (check (%stop-clean! proc2) => 0))))
          (rm-disk!))))))
