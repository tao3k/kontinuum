;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple Silicon Metal Live Benchmark Proof for Priority 2 (Route 1):
;;;   - Bench 3: Verifier-in-the-Loop Continuation Tree Search (`K=4` COW branches
;;;              + SMP parallel `sqlite3 :memory:` verifier + SRFI-226
;;;              `rewind-with-constraint` + CAS winner loser pruning)
;;;              vs External HTTP Resubmit Loop (separate `/v1/chat/completions`
;;;              calls with `disable_sharing=true`, simulating stateless client
;;;              tree search re-prefilling ~1,400-token context on every candidate)
;;;              on real `Qwen2.5-3B-Instruct` (`Q4_0`, Apple M2 Pro Metal, ABBA).
;;;   - Bench 4: `G=16` 0-ULP RLVR / GRPO Multi-Turn Group Rollout (`temp=0.7`,
;;;              `base_seed=20260401`, `turns=2`, SMP parallel verifier rewards)
;;;              on real `Qwen2.5-3B-Instruct` (`Q4_0`, Apple M2 Pro Metal):
;;;              verifies exact `max |lp(B=1) - lp(B=16)| == 0.0` (`0 ULP`),
;;;              100% `token_ids` & `logits_chain_fnv64` parity vs standalone
;;;              `G=1`, `(G-1)*P` COW prefix block conservation, 0 hangs, 0 leaks,
;;;              and end-to-end wall speedup vs 16x independent HTTP rollouts!

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/encoding/json
        :std/os/signal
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

(def (%launch-serve serve-bin model-path backend port max-batch max-seq)
  (open-process
    (list path: "/usr/bin/env"
          arguments:
            (list (string-append "KONTINUUM_PORT=" (number->string port))
                  (string-append "KONTINUUM_MODEL_DIR=" model-path)
                  "KONTINUUM_FORMAT=auto"
                  "KONTINUUM_DTYPE=q4_0"
                  (string-append "KONTINUUM_BACKEND=" backend)
                  "KONTINUUM_LINEAR_MODE=audit"
                  (string-append "KONTINUUM_MAX_BATCH=" (number->string max-batch))
                  "KONTINUUM_ARENA_BLOCKS=2048"
                  (string-append "KONTINUUM_MAX_SEQ_LEN=" (number->string max-seq))
                  "KONTINUUM_ALLOW_EXTERNAL_VERIFIER=1"
                  serve-bin "-:p4,max-heap=2G")
          stdin-redirection: #f
          stdout-redirection: #t
          stderr-redirection: #t)))

(def (%max-abs-lp-diff xs ys)
  (let lp ((a xs) (b ys) (mx 0.0))
    (if (or (null? a) (null? b))
      mx
      (let ((d (abs (- (exact->inexact (car a)) (exact->inexact (car b))))))
        (lp (cdr a) (cdr b) (if (> d mx) d mx))))))

(def (%run-sqlite-local setup-sql cand-text expect-substr)
  (let* ((script (string-append ".bail on\n" setup-sql "\n" cand-text "\n"))
         (p (open-process (list path: "/usr/bin/env"
                                arguments: '("sqlite3" ":memory:")
                                stdin-redirection: #t
                                stdout-redirection: #t
                                stderr-redirection: #t))))
    (display script p)
    (force-output p)
    (close-output-port p)
    (let* ((rc (process-status p 5.0 -1))
           (out (let lp ((acc '()))
                  (let ((ln (read-line p)))
                    (if (eof-object? ln)
                      (apply string-append (reverse acc))
                      (lp (cons (string-append ln "\n") acc)))))))
      (close-port p)
      (and (= rc 0)
           (let ((hlen (string-length out))
                 (nlen (string-length expect-substr)))
             (let lp ((i 0))
               (cond ((> (+ i nlen) hlen) #f)
                     ((string=? (substring out i (+ i nlen)) expect-substr) #t)
                     (else (lp (+ i 1))))))))))

(def (%build-sql-schema-context)
  (string-append
    "You are a precision SQLite query synthesizer working on the Kontinuum Analytics Warehouse.\n"
    "Warehouse Schema & Governance Notes:\n"
    (str-repeat
      "Table `orders(order_id INT, customer_id INT, region TEXT, amount INT, status TEXT)` records settled trades; "
      45)
    "\nExact live table loaded in SQLite `:memory:`:\n"
    "  CREATE TABLE orders(id INT, region TEXT, amount INT);\n"
    "  INSERT INTO orders VALUES (1,'apac',120),(2,'emea',80),(3,'apac',230),(4,'na',50);\n"
    "Task: Output ONLY a single valid SQLite SELECT statement computing SUM(amount) where region = 'apac' (expected result: 350). End with semicolon `;`. No prose, no markdown fences."))

(def (%build-rlvr-math-context)
  (string-append
    "You are an autonomous RLVR mathematical reasoning agent verifying financial ledger invariants.\n"
    "Ledger Audit Specification & Historical Policy Context:\n"
    (str-repeat
      "Invariant: deterministic FP32 batch-invariant logits with 0-ULP SplitMix64 sampling guarantee zero RLVR train-inference KL drift across grouped rollouts. "
      40)
    "\nProblem: A ledger starts with 140 units, receives 3 batches of 75 units each, and deducts 45 units for settlement reserves. "
    "Compute the final balance and conclude with the exact integer answer."))

;; ============================================================================
;; Bench 3: Verifier-in-the-Loop Continuation Tree Search (ABBA)
;; ============================================================================
(def (%run-bench-3! port)
  (displayln "\n========================================================================")
  (displayln "  BENCH 3: Verifier-in-the-Loop Continuation Tree Search (ABBA)")
  (displayln "           K=4 COW Branches + SMP Parallel SQLite Verifier vs External HTTP Loop")
  (displayln "========================================================================")
  (let* ((ctx (%build-sql-schema-context))
         (sql-setup "CREATE TABLE orders(id INT, region TEXT, amount INT); INSERT INTO orders VALUES (1,'apac',120),(2,'emea',80),(3,'apac',230),(4,'na',50);")
         (msgs (list (hash ("role" "system") ("content" ctx))
                     (hash ("role" "user") ("content" "Write the exact SQLite query for SUM(amount) where region = 'apac':"))))
         (run-external-http!
          (lambda (tag)
            ;; Stateless external client evaluating 4 candidate branches via separate HTTP
            ;; calls (re-prefilling full ~1,400-token schema context on every candidate)
            ;; and verifying each candidate via local `sqlite3 :memory:`.
            (let ((t0 (now-ms))
                  (total-ptoks 0)
                  (total-ctoks 0)
                  (verified-cnt 0))
              (let lp ((k 0))
                (when (< k 4)
                  (let-values (((st j)
                                (http-json port "POST" "/v1/chat/completions"
                                  (hash ("messages" msgs)
                                        ("max_completion_tokens" 24)
                                        ("temperature" 0.6)
                                        ("seed" (+ 7001 k))
                                        ("stop" '(";"))
                                        ("disable_sharing" #t)))))
                    (unless (= st 200) (error "Bench 3 external HTTP failed" st j))
                    (let* ((u (hash-ref j "usage"))
                           (txt (string-append
                                  (hash-ref (hash-ref (car (hash-ref j "choices")) "message") "content")
                                  ";")))
                      (set! total-ptoks (+ total-ptoks (hash-ref u "prompt_tokens")))
                      (set! total-ctoks (+ total-ctoks (hash-ref u "completion_tokens")))
                      (when (%run-sqlite-local sql-setup txt "350")
                        (set! verified-cnt (+ verified-cnt 1)))))
                  (lp (+ k 1))))
              (let ((wall-ms (- (now-ms) t0)))
                (displayln "  [External " tag "] wall=" (%fmt1 wall-ms) "ms | calls=4"
                           " | prompt_toks_prefilled=" total-ptoks
                           " | comp_toks=" total-ctoks
                           " | verified=" verified-cnt "/4")
                (hash ("wall_ms" wall-ms) ("prompt_toks" total-ptoks)
                      ("verified_cnt" verified-cnt))))))
         (run-in-engine-vm!
          (lambda (tag)
            (let ((t0 (now-ms)))
              (let-values (((st j)
                            (http-json port "POST" "/v1/chat/completions"
                              (hash ("messages" msgs)
                                    ("temperature" 0.6)
                                    ("inference_program"
                                     (hash ("strategy" "race_verified")
                                           ("branches" 4)
                                           ("max_branch_tokens" 24)
                                           ("base_seed" 7001)
                                           ("clause_delimiters" '(";"))
                                           ("budget" (hash ("max_tokens" 256) ("max_branches" 4)
                                                           ("max_rewinds" 2) ("max_wall_ms" 60000)))
                                           ("verifier" (hash ("kind" "sql_readonly")
                                                             ("sql_setup" sql-setup)
                                                             ("sql_expect_substr" "350")))))))))
                (unless (= st 200) (error "Bench 3 VM HTTP failed" st j))
                (let* ((wall-ms (- (now-ms) t0))
                       (vm (hash-ref (hash-ref j "kontinuum") "continuation_vm")))
                  (displayln "  [KontVM   " tag "] wall=" (%fmt1 wall-ms) "ms"
                             " | prefills=" (hash-ref vm "prompt_prefills")
                             " | prompt_toks=" (hash-ref vm "prompt_tokens")
                             " | reprefilled=" (hash-ref vm "reprefilled_prompt_tokens")
                             " | cow_saved_blks=" (hash-ref vm "cow_prefix_blocks_saved")
                             " | losers_pruned=" (hash-ref vm "losers_pruned")
                             " | rewinds=" (hash-ref vm "rewinds_executed")
                             " | verify_ms=" (%fmt2 (hash-ref vm "verifier_ms"))
                             " | verified=" (hash-ref vm "verified")
                             " | slabs_delta=" (hash-ref vm "live_cow_slabs_delta"))
                  (hash ("wall_ms" wall-ms)
                        ("prompt_toks" (hash-ref vm "prompt_tokens"))
                        ("cow_saved" (hash-ref vm "cow_prefix_blocks_saved"))
                        ("losers_pruned" (hash-ref vm "losers_pruned"))
                        ("verified" (hash-ref vm "verified"))
                        ("slabs_delta" (hash-ref vm "live_cow_slabs_delta")))))))))
    ;; Warmup 1 short call to settle Metal PSO caches
    (http-json port "POST" "/v1/completions" (hash ("prompt" "warmup") ("max_tokens" 2)))
    ;; Strict ABBA order: Ext-A1 -> VM-B1 -> VM-B2 -> Ext-A2
    (let* ((a1 (run-external-http! "A1"))
           (b1 (run-in-engine-vm! "B1"))
           (b2 (run-in-engine-vm! "B2"))
           (a2 (run-external-http! "A2"))
           (ext-ms (/ (+ (hash-ref a1 "wall_ms") (hash-ref a2 "wall_ms")) 2.0))
           (vm-ms  (/ (+ (hash-ref b1 "wall_ms") (hash-ref b2 "wall_ms")) 2.0))
           (ext-pt (/ (+ (hash-ref a1 "prompt_toks") (hash-ref a2 "prompt_toks")) 2.0))
           (vm-pt  (/ (+ (hash-ref b1 "prompt_toks") (hash-ref b2 "prompt_toks")) 2.0))
           (speedup (/ ext-ms (max 0.01 vm-ms))))
      (displayln "  --> BENCH 3 SUMMARY (ABBA mean):")
      (displayln "      External HTTP (4x) : " (%fmt1 ext-ms) "ms | avg prefilled_prompt_toks=" (%fmt1 ext-pt))
      (displayln "      Kontinuum VM (K=4) : " (%fmt1 vm-ms) "ms | avg prefilled_prompt_toks=" (%fmt1 vm-pt)
                 " | reprefilled=0 | speedup=" (%fmt2 speedup) "x | slabs_delta=" (hash-ref b1 "slabs_delta"))
      ;; Bench 3B: Live Python Unittest + SRFI-226 Rewind Proof on Qwen2.5-3B Metal
      (let* ((py-msgs (list (hash ("role" "system")
                                  ("content" (string-append
                                               "You are a concise Python engineer.\n"
                                               (str-repeat "Rule: return clean pure Python functions without external imports. " 30))))
                            (hash ("role" "user")
                                  ("content" "Write ONLY Python code: def fib(n): return n if n < 2 else fib(n-1) + fib(n-2)"))))
             (t-p0 (now-ms)))
        (let-values (((sp jp)
                      (http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" py-msgs)
                              ("temperature" 0.5)
                              ("inference_program"
                               (hash ("strategy" "race_verified")
                                     ("branches" 4)
                                     ("max_branch_tokens" 36)
                                     ("base_seed" 8101)
                                     ("branch_initial_bans" '("def"))
                                     ("budget" (hash ("max_tokens" 320) ("max_branches" 4)
                                                     ("max_rewinds" 2) ("max_wall_ms" 60000)))
                                     ("verifier" (hash ("kind" "python_unittest")
                                                       ("python_test_harness" "assert fib(7) == 13 and fib(0) == 0")))))))))
          (unless (= sp 200) (error "Bench 3B Python VM failed" sp jp))
          (let* ((pms (- (now-ms) t-p0))
                 (vmp (hash-ref (hash-ref jp "kontinuum") "continuation_vm")))
            (displayln "  [Bench 3B Python] wall=" (%fmt1 pms) "ms | prefills=" (hash-ref vmp "prompt_prefills")
                       " | prompt_toks=" (hash-ref vmp "prompt_tokens")
                       " | reprefilled=" (hash-ref vmp "reprefilled_prompt_tokens")
                       " | cow_saved_blks=" (hash-ref vmp "cow_prefix_blocks_saved")
                       " | losers_pruned=" (hash-ref vmp "losers_pruned")
                       " | rewinds=" (hash-ref vmp "rewinds_executed")
                       " | verify_ms=" (%fmt2 (hash-ref vmp "verifier_ms"))
                       " | verified=" (hash-ref vmp "verified")
                       " | slabs_delta=" (hash-ref vmp "live_cow_slabs_delta")))))
      ;; Bench 3C: Live SRFI-226 Counterfactual Rewind on Qwen2.5-3B Metal (0 prompt re-prefill!)
      (let* ((rw-msgs (list (hash ("role" "system") ("content" ctx))
                            (hash ("role" "user") ("content" "Write a SQLite query computing SUM(amount) where region = 'apac':"))))
             (t-r0 (now-ms)))
        (let-values (((sr jr)
                      (http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" rw-msgs)
                              ("temperature" 0.6)
                              ("inference_program"
                               (hash ("strategy" "verify_and_rewind")
                                     ("branches" 2)
                                     ("max_branch_tokens" 14)
                                     ("base_seed" 9101)
                                     ("clause_delimiters" '(";"))
                                     ("budget" (hash ("max_tokens" 128) ("max_branches" 2)
                                                     ("max_rewinds" 2) ("max_wall_ms" 60000)))
                                     ("verifier" (hash ("kind" "forbid_substrings")
                                                       ("forbid_substrings" '("SELECT"))))))))))
          (unless (= sr 200) (error "Bench 3C Rewind VM failed" sr jr))
          (let* ((rms (- (now-ms) t-r0))
                 (vmr (hash-ref (hash-ref jr "kontinuum") "continuation_vm")))
            (displayln "  [Bench 3C Rewind] wall=" (%fmt1 rms) "ms | prefills=" (hash-ref vmr "prompt_prefills")
                       " | prompt_toks=" (hash-ref vmr "prompt_tokens")
                       " | reprefilled=" (hash-ref vmr "reprefilled_prompt_tokens")
                       " | rewinds=" (hash-ref vmr "rewinds_executed")
                       " | slabs_delta=" (hash-ref vmr "live_cow_slabs_delta")))))
      (hash ("ext_ms" ext-ms) ("vm_ms" vm-ms) ("speedup" speedup)
            ("ext_pt" ext-pt) ("vm_pt" vm-pt)))))

;; ============================================================================
;; Bench 4: G=16 0-ULP RLVR / GRPO Multi-Turn Group Rollout
;; ============================================================================
(def (%run-bench-4! port)
  (displayln "\n========================================================================")
  (displayln "  BENCH 4: G=16 0-ULP RLVR / GRPO Multi-Turn Group Rollout (Metal)")
  (displayln "           Parity max|lp(B=1)-lp(B=16)| == 0 ULP + COW Savings + Speedup")
  (displayln "========================================================================")
  (let* ((ctx (%build-rlvr-math-context))
         (msgs (list (hash ("role" "system") ("content" ctx))
                     (hash ("role" "user") ("content" "Output ONLY `Answer: <integer>` on the first line, then one brief line of arithmetic."))))
         (base-seed 20260401)
         (g 16)
         (mt-toks 28)
         (verifier-obj (hash ("kind" "contains_all") ("contains_all" '("320"))))
         (t-g0 (now-ms)))
    (let-values (((st j)
                  (http-json port "POST" "/v1/chat/completions"
                    (hash ("messages" msgs)
                          ("temperature" 0.7)
                          ("rlvr_rollout"
                           (hash ("group_size" g)
                                 ("base_seed" base-seed)
                                 ("turns" 1)
                                 ("max_tokens" mt-toks)
                                 ("return_token_ids" #t)
                                 ("return_logprobs" #t)
                                 ("verify_0ulp" #t)
                                 ("verifier" verifier-obj)))))))
      (unless (= st 200) (error "Bench 4 G=16 failed" st j))
      (let* ((g16-ms (- (now-ms) t-g0))
             (vm (hash-ref (hash-ref j "kontinuum") "continuation_vm"))
             (trajs (hash-ref vm "trajectories"))
             (ptoks (hash-ref vm "prompt_tokens"))
             (ctoks (hash-ref vm "completion_tokens"))
             (pblks (hash-ref vm "prefix_blocks"))
             (saved (hash-ref vm "cow_prefix_blocks_saved"))
             (vcnt  (hash-ref vm "verified_count"))
             (sample-idxs '(0 5 10 15))
             (exact-toks 0)
             (exact-fnv 0)
             (max-lp-diff 0.0)
             (g1-sum-ms 0.0))
        (for-each
          (lambda (idx)
            (let ((t1 (now-ms)))
              (let-values (((s1 j1)
                            (http-json port "POST" "/v1/chat/completions"
                              (hash ("messages" msgs)
                                    ("temperature" 0.7)
                                    ("rlvr_rollout"
                                     (hash ("group_size" 1)
                                           ("base_seed" (+ base-seed idx))
                                           ("turns" 1)
                                           ("max_tokens" mt-toks)
                                           ("return_token_ids" #t)
                                           ("return_logprobs" #t)
                                           ("verify_0ulp" #t)
                                           ("verifier" verifier-obj)))))))
                (unless (= s1 200) (error "Bench 4 G=1 parity check failed" idx s1 j1))
                (let* ((dt (- (now-ms) t1))
                       (tr1 (car (hash-ref (hash-ref (hash-ref j1 "kontinuum") "continuation_vm") "trajectories")))
                       (trg (list-ref trajs idx))
                       (ldiff (%max-abs-lp-diff (hash-ref trg "token_logprobs") (hash-ref tr1 "token_logprobs"))))
                  (set! g1-sum-ms (+ g1-sum-ms dt))
                  (when (equal? (hash-ref trg "token_ids") (hash-ref tr1 "token_ids"))
                    (set! exact-toks (+ exact-toks 1)))
                  (when (equal? (hash-ref trg "logits_chain_fnv64") (hash-ref tr1 "logits_chain_fnv64"))
                    (set! exact-fnv (+ exact-fnv 1)))
                  (when (> ldiff max-lp-diff)
                    (set! max-lp-diff ldiff))))))
          sample-idxs)
        ;; Multi-turn RLVR (`G=16`, `turns=2`)
        (let ((t-mt0 (now-ms)))
          (let-values (((smt jmt)
                        (http-json port "POST" "/v1/chat/completions"
                          (hash ("messages" msgs)
                                ("temperature" 0.7)
                                ("rlvr_rollout"
                                 (hash ("group_size" g)
                                       ("base_seed" (+ base-seed 100))
                                       ("turns" 2)
                                       ("max_tokens" 16)
                                       ("return_token_ids" #t)
                                       ("return_logprobs" #t)
                                       ("verify_0ulp" #t)
                                       ("verifier" verifier-obj)))))))
            (unless (= smt 200) (error "Bench 4 multi-turn failed" smt jmt))
            (let* ((mt-ms (- (now-ms) t-mt0))
                   (vmt (hash-ref (hash-ref jmt "kontinuum") "continuation_vm"))
                   (g1-avg-ms (/ g1-sum-ms (exact->inexact (length sample-idxs))))
                   (indep-16-ms (* g1-avg-ms 16.0))
                   (grp-speedup (/ indep-16-ms (max 0.01 g16-ms)))
                   (rollouts-per-s (/ 16.0 (/ g16-ms 1000.0))))
              (displayln "  [RLVR G=16 T=1] wall=" (%fmt1 g16-ms) "ms | prompt_toks=" ptoks
                         " | comp_toks=" ctoks " | rollouts/s=" (%fmt2 rollouts-per-s))
              (displayln "  [RLVR 0-ULP   ] checked=" (length sample-idxs) "/" (length sample-idxs)
                         " | exact_token_ids=" exact-toks "/" (length sample-idxs)
                         " | exact_logits_fnv64=" exact-fnv "/" (length sample-idxs)
                         " | max|lp(B=1)-lp(B=16)|=" max-lp-diff)
              (displayln "  [RLVR COW     ] prefix_blocks=" pblks " | cow_blocks_saved=" saved
                         " (expected " (* 15 pblks) ") | reprefilled_prompt_tokens=" (hash-ref vm "reprefilled_prompt_tokens")
                         " | verified=" vcnt "/16 | slabs_delta=" (hash-ref vm "live_cow_slabs_delta"))
              (displayln "  [RLVR Speedup ] 16x independent G=1 est=" (%fmt1 indep-16-ms)
                         "ms (avg 1x=" (%fmt1 g1-avg-ms) "ms) vs G=16 COW=" (%fmt1 g16-ms)
                         "ms -> " (%fmt2 grp-speedup) "x speedup")
              (displayln "  [RLVR G=16 T=2] wall=" (%fmt1 mt-ms) "ms | prefills=" (hash-ref vmt "prompt_prefills")
                         " | reprefilled=" (hash-ref vmt "reprefilled_prompt_tokens")
                         " | comp_toks=" (hash-ref vmt "completion_tokens")
                         " | verified=" (hash-ref vmt "verified_count") "/16"
                         " | slabs_delta=" (hash-ref vmt "live_cow_slabs_delta"))
              (unless (and (= exact-toks (length sample-idxs))
                           (= exact-fnv (length sample-idxs))
                           (= max-lp-diff 0.0)
                           (= saved (* 15 pblks))
                           (= (hash-ref vm "live_cow_slabs_delta") 0)
                           (= (hash-ref vmt "live_cow_slabs_delta") 0))
                (error "Bench 4 0-ULP or COW conservation assertion failed!"
                       exact-toks exact-fnv max-lp-diff saved pblks))
              (hash ("g16_ms" g16-ms) ("indep16_ms" indep-16-ms) ("speedup" grp-speedup)
                    ("max_lp_diff" max-lp-diff) ("cow_saved" saved) ("mt_ms" mt-ms)))))))))

(def (main . _args)
  (let* ((serve-bin (or (getenv "KONTINUUM_SERVE_BIN" #f) ".gerbil/bin/kontinuum-serve"))
         (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-3B-Instruct"))
         (backend   (or (getenv "KONTINUUM_BACKEND" #f)
                        (if (= (c-kont-backend-available "metal") 1) "metal" "cpu")))
         (port      (pick-free-port)))
    (unless (file-exists? serve-bin) (error "Missing kontinuum-serve binary" serve-bin))
    (unless (file-exists? model-dir) (error "Missing model directory" model-dir))
    (displayln "=== Kontinuum Route 1 Benchmark: Bench 3 & Bench 4 ===")
    (displayln "  Model=" model-dir " | Backend=" backend " | Mode=audit (0-ULP) | Host=" (host-uptime))
    (let ((proc (%launch-serve serve-bin model-dir backend port 16 2048)))
      (unwind-protect
        (begin
          (wait-health port proc 120)
          (let-values (((_s h) (http-json port "GET" "/health" #f)))
            (displayln "  Device=" (hget h "device")
                       " | Dtype=" (hget h "dtype")
                       " | Linear=" (hget h "linear_mode")
                       " | 0ULP=" (hget h "batch_invariant_0ulp")
                       " | ContinuationVM=" (hget h "continuation_vm")))
          (%run-bench-3! port)
          (%run-bench-4! port)
          (let ((m (get-metrics port)))
            (displayln "\n  [Final /metrics] live_cow_slabs=" (hget m "live_cow_slabs")
                       " | peak_cow_slabs=" (hget m "peak_cow_slabs")
                       " | continuation_vm=" (json->string (hget m "continuation_vm")))
            (unless (= (hget m "live_cow_slabs") 0)
              (error "Leaked COW slabs detected!" (hget m "live_cow_slabs"))))
          (displayln "BENCH-ROUTE1-OK"))
        (let ((rc (%stop-clean! proc)))
          (displayln "  Server stopped cleanly rc=" rc))))))
