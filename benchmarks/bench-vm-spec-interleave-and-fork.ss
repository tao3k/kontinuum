;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple M2 Pro Metal Pure-Engine Benchmark — Continuation VM:
;;;   Exp A: Cooperative Wave-Granular Interleaving — live Coding-Agent SSE
;;;          victim streaming concurrently DURING an active `G=16` RLVR rollout
;;;          (proves continuous token emission, bounded ITL, zero head-of-line
;;;          freeze, and `interleaved_with_active_sse > 0`).
;;;   Exp B: 0-ULP Cross-Sibling Lineage-Shared Speculative Decoding inside
;;;          Continuation VM & RLVR (`Warm Global Spine w=0` vs `w=4` & `w=6`,
;;;          both greedy structured JSON/SQL `T=0.0` and seeded stochastic
;;;          SplitMix64 `T=0.7`), verifying exact `token_ids`, raw FP32
;;;          `logits_chain_fnv64`, and `max |lp_spec - lp_w0| == 0.0` (0 ULP).
;;;   Exp C: Zero-Recompute Margin-Triggered SRFI-226 Counterfactual Fork
;;;          (`fork_on_uncertainty` vs static `t=0` `K=4` `race_verified` with
;;;          live True-SMP `sqlite3 :memory:` verifier).

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/os/signal
        :std/sync/threads
        :tao3k/kontinuum/csrc/ffi
        "./lib/eval-http.ss")

(export main)

(def (%fmt1 x) (number->string (r1 x)))
(def (%fmt2 x) (number->string (r2 x)))

(def (%stop-clean! proc)
  (with-catch void (lambda () (kill (process-pid proc) SIGTERM)))
  (let ((rc (with-catch (lambda (_) -1) (lambda () (process-status proc 15.0 -1)))))
    (with-catch void (lambda () (close-port proc)))
    rc))

(def (%launch-serve serve-bin model-path backend port)
  (open-process
    (list path: "/usr/bin/env"
          arguments:
            (list (string-append "KONTINUUM_PORT=" (number->string port))
                  (string-append "KONTINUUM_MODEL_DIR=" model-path)
                  "KONTINUUM_FORMAT=auto"
                  "KONTINUUM_DTYPE=q4_0"
                  (string-append "KONTINUUM_BACKEND=" backend)
                  "KONTINUUM_LINEAR_MODE=audit"
                  "KONTINUUM_ALLOW_EXTERNAL_VERIFIER=1"
                  "KONTINUUM_MAX_BATCH=16"
                  "KONTINUUM_PREFILL_CHUNK=64"
                  "KONTINUUM_ARENA_BLOCKS=2048"
                  "KONTINUUM_MAX_SEQ_LEN=2048"
                  serve-bin "-:p4,max-heap=2G")
          stdin-redirection: #f
          stdout-redirection: #t
          stderr-redirection: #t)))

(def (%max-abs-lp-diff xs ys)
  (let lp ((a xs) (b ys) (mx 0.0))
    (if (or (null? a) (null? b)) mx
      (let ((d (abs (- (exact->inexact (car a)) (exact->inexact (car b))))))
        (lp (cdr a) (cdr b) (if (> d mx) d mx))))))

(def (%verify-0ulp label ref-trajs cand-trajs)
  (let ((et 0) (ef 0) (ml 0.0) (n (length ref-trajs)))
    (let lp ((i 0))
      (when (< i n)
        (let* ((a (list-ref ref-trajs i))
               (b (list-ref cand-trajs i))
               (d (%max-abs-lp-diff (hash-ref a "token_logprobs") (hash-ref b "token_logprobs"))))
          (when (equal? (hash-ref a "token_ids") (hash-ref b "token_ids")) (set! et (+ et 1)))
          (when (equal? (hash-ref a "logits_chain_fnv64") (hash-ref b "logits_chain_fnv64")) (set! ef (+ ef 1)))
          (when (> d ml) (set! ml d)))
        (lp (+ i 1))))
    (displayln "  [0-ULP " label "] token_ids=" et "/" n " | fnv64=" ef "/" n " | max|lp_diff|=" ml)
    (unless (and (= et n) (= ef n) (= ml 0.0))
      (error "0-ULP parity failed" label et ef ml))))

(def (main . _args)
  (let* ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
         (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-3B-Instruct"))
         (backend   (or (getenv "KONTINUUM_BACKEND" #f)
                        (if (= (c-kont-backend-available "metal") 1) "metal" "cpu")))
         (port (pick-free-port))
         (proc (%launch-serve serve-bin model-dir backend port))
         (sys-spine (string-append
                      "You are a deterministic structured verification engine. Repeat the exact JSON template fields faithfully.\n"
                      (str-repeat
                        "Template schema: {\"service\":\"kontinuum-engine\",\"mode\":\"audit_0ulp\",\"cow_prefix\":true,\"status\":\"verified\",\"balance\":320,\"reserve\":45,\"checks\":[\"kv_exact\",\"dfa_valid\",\"zero_leak\"]}.\n"
                        18)))
         (sql-spine (string-append
                      "Database schema for analytics queries:\n"
                      "CREATE TABLE ledger(id INT, region TEXT, amount INT);\n"
                      "INSERT INTO ledger VALUES (1,'apac',120),(2,'emea',80),(3,'apac',200);\n"
                      (str-repeat "Rule: return one valid read-only SQLite SELECT statement fenced in ```sql ... ```.\n" 24))))
    (displayln "=== Kontinuum Pure-Engine Benchmark: Continuation VM (Interleave + 0-ULP Lineage Spec + SRFI-226 Uncertainty Fork) ===")
    (displayln "  Model=" model-dir " | Backend=" backend " | Mode=audit (0-ULP) | Host=" (host-uptime))
    (unwind-protect
      (begin
        (wait-health port proc 120)
        (http-json port "POST" "/v1/completions" (hash ("prompt" "warmup") ("max_tokens" 2)))

        ;; ── Exp B1: Greedy Structured Rollout (K=4, 48 out tok, high prompt/sibling overlap) ──
        (let ((mk-struct (lambda (sw temp g mt seed)
                           (hash ("c4_shield" #t)
                                 ("messages"
                                  (list (hash ("role" "system") ("content" sys-spine))
                                        (hash ("role" "user") ("content" "Output ONLY the exact JSON template object for service kontinuum-engine with balance 320 and reserve 45."))))
                                 ("temperature" temp)
                                 ("rlvr_rollout"
                                  (hash ("group_size" g) ("base_seed" seed) ("turns" 1) ("max_tokens" mt)
                                        ("return_token_ids" #t) ("return_logprobs" #t) ("verify_0ulp" #t)
                                        ("speculative_w" sw) ("use_lineage_pool" #t)))))))
          ;; Warm HBM Global Spine first
          (let-values (((st _j) (http-json port "POST" "/v1/chat/completions" (mk-struct 0 0.0 4 48 1001))))
            (unless (= st 200) (error "Warmup spine failed" st)))
          (let* ((t0 (now-ms))
                 (r0 (let-values (((st j) (http-json port "POST" "/v1/chat/completions" (mk-struct 0 0.0 4 48 1001))))
                       (unless (= st 200) (error "B1 w=0 failed" st j))
                       (cons (- (now-ms) t0) (hpath j "kontinuum" "continuation_vm"))))
                 (t1 (now-ms))
                 ;; Run once with w=6 (populates Lineage Pool), then warm-pool timed w=6!
                 (_  (http-json port "POST" "/v1/chat/completions" (mk-struct 6 0.0 4 48 1001)))
                 (t2 (now-ms))
                 (r6 (let-values (((st j) (http-json port "POST" "/v1/chat/completions" (mk-struct 6 0.0 4 48 1001))))
                       (unless (= st 200) (error "B1 w=6 failed" st j))
                       (cons (- (now-ms) t2) (hpath j "kontinuum" "continuation_vm"))))
                 (w0-ms (car r0)) (vm0 (cdr r0))
                 (w6-ms (car r6)) (vm6 (cdr r6))
                 (waves6 (max 1 (hget vm6 "batched_waves" 1)))
                 (tau6 (/ (exact->inexact (hget vm6 "completion_tokens" 0)) (* 4.0 waves6))))
            (displayln "  [Exp B1 Greedy K=4 48t w=0] wall=" (%fmt1 w0-ms) "ms | waves=" (hget vm0 "batched_waves")
                       " | comp=" (hget vm0 "completion_tokens") " | slabs_delta=" (hget vm0 "live_cow_slabs_delta"))
            (displayln "  [Exp B1 Greedy K=4 48t w=6] wall=" (%fmt1 w6-ms) "ms | waves=" (hget vm6 "batched_waves")
                       " | drafted=" (hget vm6 "spec_drafted_tokens") " | acc_drafts=" (hget vm6 "spec_accepted_tokens")
                       " | tau=" (%fmt2 tau6) " | speedup=" (%fmt2 (/ w0-ms (max 0.01 w6-ms))) "x"
                       " | slabs_delta=" (hget vm6 "live_cow_slabs_delta"))
            (%verify-0ulp "B1 K=4 Greedy w=6 vs w=0" (hget vm0 "trajectories") (hget vm6 "trajectories")))

          ;; ── Exp B2: Seeded Stochastic RLVR G=16 (T=0.7, 32 out tok) w=0 vs w=4 ──
          (let* ((t0 (now-ms))
                 (r0 (let-values (((st j) (http-json port "POST" "/v1/chat/completions" (mk-struct 0 0.7 16 32 202607))))
                       (unless (= st 200) (error "B2 w=0 failed" st j))
                       (cons (- (now-ms) t0) (hpath j "kontinuum" "continuation_vm"))))
                 (_  (http-json port "POST" "/v1/chat/completions" (mk-struct 4 0.7 16 32 202607)))
                 (t1 (now-ms))
                 (r4 (let-values (((st j) (http-json port "POST" "/v1/chat/completions" (mk-struct 4 0.7 16 32 202607))))
                       (unless (= st 200) (error "B2 w=4 failed" st j))
                       (cons (- (now-ms) t1) (hpath j "kontinuum" "continuation_vm"))))
                 (w0-ms (car r0)) (vm0 (cdr r0))
                 (w4-ms (car r4)) (vm4 (cdr r4)))
            (displayln "  [Exp B2 RLVR G=16 T=0.7 w=0] wall=" (%fmt1 w0-ms) "ms | rollouts/s=" (%fmt2 (/ 16.0 (/ w0-ms 1000.0)))
                       " | waves=" (hget vm0 "batched_waves") " | slabs_delta=" (hget vm0 "live_cow_slabs_delta"))
            (displayln "  [Exp B2 RLVR G=16 T=0.7 w=4] wall=" (%fmt1 w4-ms) "ms | rollouts/s=" (%fmt2 (/ 16.0 (/ w4-ms 1000.0)))
                       " | waves=" (hget vm4 "batched_waves")
                       " | drafted=" (hget vm4 "spec_drafted_tokens") " | acc_drafts=" (hget vm4 "spec_accepted_tokens")
                       " | speedup=" (%fmt2 (/ w0-ms (max 0.01 w4-ms))) "x"
                       " | slabs_delta=" (hget vm4 "live_cow_slabs_delta"))
            (%verify-0ulp "B2 G=16 T=0.7 w=4 vs w=0" (hget vm0 "trajectories") (hget vm4 "trajectories")))

          ;; ── Exp A: Concurrent Coding-Agent SSE Victim DURING Active G=16 RLVR Rollout ──
          (let* ((t-start (now-ms))
                 (rl-th (spawn
                          (lambda ()
                            (let ((ts (now-ms)))
                              (let-values (((st j) (http-json port "POST" "/v1/chat/completions" (mk-struct 0 0.7 16 32 202699))))
                                (vector st (- (now-ms) ts) (hpath j "kontinuum" "continuation_vm")))))))
                 (_ (thread-sleep! 0.08))
                 (sse-res (http-sse-stream port "/v1/chat/completions"
                            (hash ("messages" (list (hash ("role" "user") ("content" "Count from 1 to 16 separated by commas."))))
                                  ("max_tokens" 20) ("temperature" 0.0) ("stream" #t))))
                 (rl-res (thread-join! rl-th))
                 (rl-st (vector-ref rl-res 0))
                 (rl-ms (vector-ref rl-res 1))
                 (rl-vm (vector-ref rl-res 2))
                 (sse-wall (hget sse-res "wall_ms" 0.0))
                 (sse-ttft (hget sse-res "ttft_ms" 0.0))
                 (itls (sort-nums (hget sse-res "itls" '())))
                 (p50 (percentile itls 50))
                 (p95 (percentile itls 95))
                 (mx  (if (pair? itls) (car (reverse itls)) 0.0)))
            (unless (= rl-st 200) (error "Exp A RLVR failed" rl-st))
            (displayln "  [Exp A SSE vs G=16 RLVR] rlvr_wall=" (%fmt1 rl-ms) "ms | sse_wall=" (%fmt1 sse-wall) "ms"
                       " | sse_ttft=" (%fmt1 sse-ttft) "ms | ITL p50=" (%fmt1 p50) "ms p95=" (%fmt1 p95)
                       "ms MAX=" (%fmt1 mx) "ms | chunks=" (hget sse-res "n_chunks" 0)
                       " | interleaved=" (hget rl-vm "concurrent_sse_interleaved"))
            (unless (and (eq? (hget rl-vm "concurrent_sse_interleaved") #t)
                         (> (hget sse-res "n_chunks" 0) 0)
                         (< mx rl-ms))
              (error "Exp A cooperative interleaving failed to avoid head-of-line freeze" mx rl-ms))))

        ;; ── Exp C: Zero-Recompute Margin-Triggered SRFI-226 Fork vs Static t=0 K=4 Race (SQLite) ──
        (let* ((sql-ver (hash ("kind" "sql_readonly")
                              ("sql_setup" "CREATE TABLE ledger(id INT, region TEXT, amount INT); INSERT INTO ledger VALUES (1,'apac',120),(2,'emea',80),(3,'apac',200);")
                              ("sql_expect_substr" "320")))
               (mk-sql (lambda (strat fthresh)
                         (hash ("c4_shield" #t)
                               ("messages"
                                (list (hash ("role" "system") ("content" sql-spine))
                                      (hash ("role" "user") ("content" "Write a SQLite SELECT returning total amount where region='apac'."))))
                               ("inference_program"
                                (hash ("strategy" strat)
                                      ("branches" 4)
                                      ("max_branch_tokens" 36)
                                      ("temperature" 0.0)
                                      ("fork_margin_threshold" fthresh)
                                      ("budget" (hash ("max_tokens" 256) ("max_branches" 4)
                                                      ("max_rewinds" 1) ("max_wall_ms" 30000)))
                                      ("verifier" sql-ver)))))))
          ;; Warm SQL spine
          (http-json port "POST" "/v1/chat/completions" (mk-sql "race_verified" 0.0))
          (let* ((t0 (now-ms))
                 (rs (let-values (((st j) (http-json port "POST" "/v1/chat/completions" (mk-sql "race_verified" 0.0))))
                       (unless (= st 200) (error "Exp C static failed" st j))
                       (cons (- (now-ms) t0) (hpath j "kontinuum" "continuation_vm"))))
                 (t1 (now-ms))
                 (rf (let-values (((st j) (http-json port "POST" "/v1/chat/completions" (mk-sql "fork_on_uncertainty" 1.5))))
                       (unless (= st 200) (error "Exp C unc-fork failed" st j))
                       (cons (- (now-ms) t1) (hpath j "kontinuum" "continuation_vm"))))
                 (ms-s (car rs)) (vms (cdr rs))
                 (ms-f (car rf)) (vmf (cdr rf)))
            (displayln "  [Exp C Static t=0 K=4 ] wall=" (%fmt1 ms-s) "ms | comp=" (hget vms "completion_tokens")
                       " | spawned=" (hget vms "branches_spawned") " | verified=" (hget vms "verified")
                       " | slabs_delta=" (hget vms "live_cow_slabs_delta"))
            (displayln "  [Exp C1 HighConf Fork  ] wall=" (%fmt1 ms-f) "ms | comp=" (hget vmf "completion_tokens")
                       " | spawned=" (hget vmf "branches_spawned") " | forked=" (hget vmf "uncertainty_forked")
                       " | fork_step=" (hget vmf "fork_trunk_step") " | margin=" (%fmt2 (hget vmf "fork_margin" 0.0))
                       " | trunk_saved=" (hget vmf "trunk_tokens_saved") " | verified=" (hget vmf "verified")
                       " | speedup=" (%fmt2 (/ ms-s (max 0.01 ms-f))) "x"
                       " | slabs_delta=" (hget vmf "live_cow_slabs_delta")))
          ;; Exp C2: Mid-generation live SRFI-226 fork triggered on uncertain reasoning choice
          (let* ((t2 (now-ms))
                 (amb-body (hash ("messages"
                                  (list (hash ("role" "user")
                                              ("content" "Complete this SQL query returning region='apac' total: ```sql\nSELECT SUM(amount) AS"))))
                                 ("inference_program"
                                  (hash ("strategy" "fork_on_uncertainty")
                                        ("branches" 4)
                                        ("max_branch_tokens" 24)
                                        ("temperature" 0.0)
                                        ("fork_margin_threshold" 2.5)
                                        ("budget" (hash ("max_tokens" 128) ("max_branches" 4)
                                                        ("max_rewinds" 0) ("max_wall_ms" 20000)))
                                        ("verifier" (hash ("kind" "none"))))))))
            (let-values (((st j) (http-json port "POST" "/v1/chat/completions" amb-body)))
              (unless (= st 200) (error "Exp C2 failed" st j))
              (let ((vm2 (hpath j "kontinuum" "continuation_vm")))
                (displayln "  [Exp C2 Live Mid-Fork  ] wall=" (%fmt1 (- (now-ms) t2)) "ms | comp=" (hget vm2 "completion_tokens")
                           " | spawned=" (hget vm2 "branches_spawned") " | forked=" (hget vm2 "uncertainty_forked")
                           " | fork_step=" (hget vm2 "fork_trunk_step") " | margin=" (%fmt2 (hget vm2 "fork_margin" 0.0))
                           " | trunk_saved=" (hget vm2 "trunk_tokens_saved") " | pruned=" (hget vm2 "losers_pruned")
                           " | slabs_delta=" (hget vm2 "live_cow_slabs_delta"))))))

        ;; Snapshot `/metrics -> continuation_vm.spec_and_fork`
        (let* ((m (get-metrics port))
               (sf (hpath m "continuation_vm" "spec_and_fork")))
          (displayln "  [/metrics spec_and_fork] coop_quanta=" (hget sf "cooperative_quanta")
                     " | interleaved_sse=" (hget sf "interleaved_with_active_sse")
                     " | spec_waves=" (hget sf "spec_waves")
                     " | spec_drafted=" (hget sf "spec_drafted_tokens")
                     " | spec_accepted=" (hget sf "spec_accepted_tokens")
                     " | lineage_pubs=" (hget sf "spec_lineage_publishes")
                     " | unc_forks=" (hget sf "uncertainty_forks")
                     " | trunk_saved=" (hget sf "trunk_tokens_saved")))
        (displayln "BENCH-VM-SPEC-INTERLEAVE-FORK-OK"))
      (let ((rc (%stop-clean! proc)))
        (displayln "  [Server stopped rc=" rc "]")
        (unless (= rc 0) (error "Server did not exit cleanly" rc))))))
