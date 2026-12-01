;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0013 Stage 3B: Canonical Scenario-Driven Pure-Scheme Benchmark Suite.
;;; Single unified zero-Python benchmark entrypoint over Kontinuum's sealed 5-route
;;; OpenAI HTTP/1.1 + SSE API (`benchmarks/lib/eval-http.ss`).
;;;
;;; Usage:
;;;   gxi benchmarks/kontinuum-suite.ss [scenario] [model] [dtype]
;;;   just bench-suite [scenario] [model] [dtype]
;;;
;;; Scenarios:
;;;   tiering-13k  — Stage 3A ABBA Monolithic (SLICE=0) vs Sliced Pipelined (SLICE=192)
;;;                  on 3-Repo x 2-Agent 13.2K Oversubscribed Swarm + Live 32-tok SSE Victim
;;;   spec-coexec  — Stage 2 ABBA (w=0 vs w=4) Unified Speculative Co-Execution
;;;                  (Byte-DFA JSON Schema + Seeded T=0.7 + Calibrated logprobs + stop)
;;;   single-req   — Strict 0-ULP Single-Request (~2048-in -> 24-out) Cold & Warm Radix
;;;   cpu-vs-metal — Portable C11 SMP CPU vs Metal Exact Parity & Throughput
;;;   multi-choice — ADR-0018 ABBA Native Zero-Copy COW Multi-Choice (n=4 & n=8)
;;;                  vs Independent Cold Requests (wall speedup, KV slabs saved, 0-ULP)
;;;   quant-tiled  — ADR-0021 Parametric 0-ULP AMX Multi-Quant Serving Benchmark
;;;                  across standalone q8_0.gguf + HF bf16/fp8_e4m3/q4_k_m/q6_k
;;;                  (cold prefill, ABBA w=0 vs w=4 spec, ABBA COW n=4, metadata ID)
;;;   all          — Execute single-req, spec-coexec, cpu-vs-metal, multi-choice, quant-tiled, and tiering-13k

(import "lib/eval-http.ss")

(def (resolve-model-spec tag dtype-override)
  (cond
   ((string=? tag "3b")
    (values "Qwen2.5-3B-Instruct"
            ".cache/models/Qwen2.5-3B-Instruct"
            (if (and dtype-override (> (string-length dtype-override) 0)) dtype-override "q4_0")))
   (else
    (values "Qwen2.5-0.5B-Instruct"
            ".cache/models/Qwen2.5-0.5B-Instruct"
            (if (and dtype-override (> (string-length dtype-override) 0)) dtype-override "f16")))))

(def (make-repo-spine prefix idx repeat-k)
  (let* ((tag (string-append prefix "_R" (number->string idx)))
         (unit (string-append
                 "[" tag "] rev=" (number->string (+ 700 idx))
                 " protocol=sliced_pipelined_kv_tiering invariant=reconvergent_0ulp_zero_leak "
                 "audit_sig=S3A_" (number->string (* 67 (+ 1 idx)))
                 " accounting=separate_rss_hbm_dram_sliced_offload_and_restore.\n")))
    (string-append "SHARED REPOSITORY CONTEXT FOR " tag ":\n" (str-repeat unit repeat-k))))

(def (make-13k-3repo-groups)
  (map (lambda (r)
         (let* ((sp-id (string-append "s3a-sp-r" (number->string r)))
                (spine (make-repo-spine "S3A13K" r 212)))
           (list (hash ("id" (string-append "r" (number->string r) "-a1"))
                       ("sid" (string-append "s3a-r" (number->string r) "-a1"))
                       ("sp_id" sp-id) ("spine" spine)
                       ("role" "Agent 1 (Verifier): verify 13K sliced KV tiering invariants.\n"))
                 (hash ("id" (string-append "r" (number->string r) "-a2"))
                       ("sid" (string-append "s3a-r" (number->string r) "-a2"))
                       ("sp_id" sp-id) ("spine" spine)
                       ("role" "Agent 2 (Auditor): audit 13K victim-bounded ITL and 0-ULP parity.\n")))))
       '(1 2 3)))

(def (build-c4-payload ag turn-prompt max-toks ttl-ms)
  (hash ("prompt" turn-prompt)
        ("max_tokens" max-toks)
        ("execution_mode" "auto")
        ("verify_logits_hash" #t)
        ("session_id" (hget ag "sid"))
        ("tool_ttl_ms" ttl-ms)
        ("context_graph"
         (hash ("session_id" (hget ag "sid"))
               ("root_id" (string-append "node-" (hget ag "id")))
               ("nodes"
                (list (hash ("id" (hget ag "sp_id")) ("version" 1) ("stratum" 0)
                            ("suffix" #t) ("parents" '()) ("deps" '())
                            ("payload" (hget ag "spine")))
                      (hash ("id" (string-append "node-" (hget ag "id"))) ("version" 1) ("stratum" 1)
                            ("suffix" #f) ("parents" (list (hget ag "sp_id"))) ("deps" '())
                            ("payload" (hget ag "role")))))))))

;; ============================================================================
;; Scenario 1: ADR-0013 Stage 3A — ABBA 13.2K Multi-Repo Sliced vs Monolithic
;; ============================================================================
(def (run-tiering-13k-arm serve-bin model-dir dtype slot-tag slice-slabs ref-t1 ref-t2 ref-sse)
  (let* ((port (pick-free-port))
         (extra (list "KONTINUUM_PREFILL_CHUNK_MODE=adaptive"
                      "KONTINUUM_PREFILL_CLOSED_LOOP=1"
                      "KONTINUUM_ITL_SELF_HEAL=1"
                      "KONTINUUM_KV_OFFLOAD=1"
                      "KONTINUUM_KV_DRAM_POOL=1"
                      "KONTINUUM_KV_DRAM_COW_DEDUP=1"
                      "KONTINUUM_KV_ASYNC_PREFETCH=1"
                      "KONTINUUM_KV_PREFETCH_GATE=cost"
                      (string-append "KONTINUUM_KV_SLICE_SLABS=" (number->string slice-slabs))))
         (proc (launch-serve-env serve-bin port model-dir dtype 1600 16384 extra 180))
         (pid (process-pid proc)))
    (try
      (let* ((groups (make-13k-3repo-groups))
             (t1-0 (now-ms))
             (t1-res
              (apply append
                (map (lambda (grp)
                       (run-parallel
                         (map (lambda (ag)
                                (lambda ()
                                  (let-values (((st b)
                                                (http-json port "POST" "/v1/completions"
                                                  (build-c4-payload ag "\nTurn 1: Emit concise 13K repo receipt.\n" 8 600000))))
                                    (unless (= st 200) (error "tiering-13k T1 failed" slot-tag (hget ag "id") st b))
                                    (hash ("text" (or (hget (car (hget b "choices")) "text") ""))
                                          ("logits" (or (hpath b "kontinuum" "logits_chain_fnv64") ""))
                                          ("ptoks" (or (hpath b "usage" "prompt_tokens") 0))))))
                              grp)))
                     groups)))
             (t1-ms (- (now-ms) t1-0))
             (m0 (get-metrics port))
             (kt0 (hget m0 "kv_tiering"))
             (t2-0 (now-ms))
             (pair
              (run-parallel
                (list
                  (lambda ()
                    (http-sse-stream port "/v1/completions"
                      (hash ("prompt" "Explain sliced pipelined DRAM-to-HBM KV restore and victim ITL protection in 2 sentences.")
                            ("max_tokens" 32) ("stream" #t)
                            ("disable_sharing" #t) ("verify_logits_hash" #t))))
                  (lambda ()
                    (thread-sleep! 0.05)
                    (apply append
                      (map (lambda (grp)
                             (run-parallel
                               (map (lambda (ag)
                                      (lambda ()
                                        (let-values (((st b)
                                                      (http-json port "POST" "/v1/completions"
                                                        (build-c4-payload ag "\nTurn 1: Emit concise 13K repo receipt.\nTurn 2: Confirm final 13K status.\n" 8 1200))))
                                          (unless (= st 200) (error "tiering-13k T2 failed" slot-tag (hget ag "id") st b))
                                          (hash ("text" (or (hget (car (hget b "choices")) "text") ""))
                                                ("logits" (or (hpath b "kontinuum" "logits_chain_fnv64") ""))))))
                                    grp)))
                           groups))))))
             (sse (car pair))
             (t2-res (cadr pair))
             (t2-ms (- (now-ms) t2-0))
             (sitls (sort-nums (hget sse "itls")))
             (v-p50 (percentile sitls 50))
             (v-p90 (percentile sitls 90))
             (v-p95 (percentile sitls 95))
             (v-max (percentile sitls 100))
             (m1 (get-metrics port))
             (_ (thread-sleep! 1.4))
             (_ping (http-json port "POST" "/v1/completions"
                      (hash ("prompt" "Drain check.") ("max_tokens" 1) ("disable_sharing" #t))))
             (m-end (get-metrics port))
             (kt1 (hget m1 "kv_tiering"))
             (kt-end (hget m-end "kv_tiering"))
             (off-dt (- (or (hget kt1 "offload_ms_total") 0.0) (or (hget kt0 "offload_ms_total") 0.0)))
             (rst-dt (- (or (hget kt1 "restore_ms_total") 0.0) (or (hget kt0 "restore_ms_total") 0.0)))
             (bg-dt (- (or (hget kt1 "async_prefetch_bg_copy_ms_total") 0.0)
                       (or (hget kt0 "async_prefetch_bg_copy_ms_total") 0.0)))
             (sl-off (- (or (hget kt1 "sliced_offload_slices") 0) (or (hget kt0 "sliced_offload_slices") 0)))
             (sl-rst (- (or (hget kt1 "sliced_restore_slices") 0) (or (hget kt0 "sliced_restore_slices") 0)))
             (ooms (or (hget m1 "oom_rejected_requests") 0))
             (hbm-end (or (hget m-end "live_cow_slabs") -1))
             (dram-end (or (hget kt-end "dram_live_slabs") -1))
             (trim-end (or (hget kt-end "dram_pool_alloc_slabs") -1))
             (cnt-eq (lambda (a b)
                       (if (not b) (length a)
                         (let lp ((xs a) (ys b) (n 0))
                           (if (null? xs) n
                             (lp (cdr xs) (cdr ys)
                                 (if (and (equal? (hget (car xs) "text") (hget (car ys) "text"))
                                          (equal? (hget (car xs) "logits") (hget (car ys) "logits")))
                                   (+ n 1) n)))))))
             (t1-ok (cnt-eq t1-res ref-t1))
             (t2-ok (cnt-eq t2-res ref-t2))
             (sse-ok (if (or (not ref-sse)
                             (and (equal? (hget sse "text") (hget ref-sse "text"))
                                  (equal? (hget sse "logits") (hget ref-sse "logits"))))
                       1 0)))
        (displayln "  [tiering-13k " slot-tag "] (~" (hget (car t1-res) "ptoks") "t): T1=" (r1 t1-ms)
                   "ms T2=" (r1 t2-ms) "ms | SSE ITL p50=" (r1 v-p50) " p90=" (r1 v-p90)
                   " p95=" (r1 v-p95) " MAX=" (r1 v-max) "ms"
                   " | T2 off=" (r1 off-dt) " rst=" (r1 rst-dt) " bg=" (r1 bg-dt) "ms"
                   " | slices(off/rst)=" sl-off "/" sl-rst
                   " | 0-ULP T1=" t1-ok "/6 T2=" t2-ok "/6 SSE=" sse-ok "/1"
                   " | ooms=" ooms " Drain HBM=" hbm-end " DRAM=" dram-end " trim=" trim-end)
        (force-output)
        (hash ("t1_ms" t1-ms) ("t2_ms" t2-ms) ("v_p50" v-p50) ("v_p90" v-p90) ("v_p95" v-p95) ("v_max" v-max)
              ("off_dt" off-dt) ("rst_dt" rst-dt) ("bg_dt" bg-dt)
              ("t1_res" t1-res) ("t2_res" t2-res) ("sse_res" sse)
              ("t1_ok" t1-ok) ("t2_ok" t2-ok) ("sse_ok" sse-ok)
              ("ooms" ooms) ("hbm_end" hbm-end) ("dram_end" dram-end) ("trim_end" trim-end)))
      (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc)))))

(def (run-scenario-tiering-13k serve-bin model-tag dtype-override)
  (let-values (((name model-dir dtype) (resolve-model-spec model-tag dtype-override)))
    (displayln "\n=== Scenario: tiering-13k (ABBA Monolithic vs Sliced Pipelined) | " name " (" dtype ") | " (host-uptime) " ===")
    (force-output)
    (let* ((m0 (run-tiering-13k-arm serve-bin model-dir dtype "M0-Mono(S=0)"   0   #f #f #f))
           (s1 (run-tiering-13k-arm serve-bin model-dir dtype "S1-Slice(192)" 192 (hget m0 "t1_res") (hget m0 "t2_res") (hget m0 "sse_res")))
           (s2 (run-tiering-13k-arm serve-bin model-dir dtype "S2-Slice(192)" 192 (hget m0 "t1_res") (hget m0 "t2_res") (hget m0 "sse_res")))
           (m3 (run-tiering-13k-arm serve-bin model-dir dtype "M3-Mono(S=0)"   0   (hget m0 "t1_res") (hget m0 "t2_res") (hget m0 "sse_res")))
           (avg (lambda (a b k) (* 0.5 (+ (hget a k) (hget b k)))))
           (m-p95 (avg m0 m3 "v_p95")) (s-p95 (avg s1 s2 "v_p95"))
           (m-max (avg m0 m3 "v_max")) (s-max (avg s1 s2 "v_max"))
           (m-p50 (avg m0 m3 "v_p50")) (s-p50 (avg s1 s2 "v_p50"))
           (m-t2  (avg m0 m3 "t2_ms")) (s-t2  (avg s1 s2 "t2_ms"))
           (m-off (avg m0 m3 "off_dt")) (s-off (avg s1 s2 "off_dt")))
      (displayln "  => [ABBA SUMMARY " name "] SSE ITL p50=" (r1 m-p50) "->" (r1 s-p50) "ms"
                 " | p95=" (r1 m-p95) "->" (r1 s-p95) "ms (" (r2 (/ m-p95 (max 0.1 s-p95))) "x)"
                 " | MAX=" (r1 m-max) "->" (r1 s-max) "ms (" (r2 (/ m-max (max 0.1 s-max))) "x)"
                 " | T2_off_stall=" (r1 m-off) "->" (r1 s-off) "ms"
                 " | T2_wall=" (r1 m-t2) "->" (r1 s-t2) "ms")
      (force-output))))

;; ============================================================================
;; Scenario 2: ADR-0013 Stage 2 — ABBA Unified Speculative Co-Execution
;; ============================================================================
(def (run-scenario-spec-coexec serve-bin model-tag dtype-override)
  (let-values (((name model-dir dtype) (resolve-model-spec model-tag (if (and dtype-override (> (string-length dtype-override) 0)) dtype-override "q4_0"))))
    (displayln "\n=== Scenario: spec-coexec (ABBA w=0 vs w=4 Byte-DFA + Seeded Sampling + Logprobs) | " name " (" dtype ") ===")
    (let* ((port (pick-free-port))
           (proc (launch-serve-env serve-bin port model-dir dtype 1024 4096 '() 180))
           (pid (process-pid proc)))
      (try
        (let* ((schema (hash ("type" "object")
                             ("properties"
                              (hash ("status" (hash ("type" "string")))
                                    ("service" (hash ("type" "string")))
                                    ("region" (hash ("type" "string")))
                                    ("code" (hash ("type" "integer")))
                                    ("ok" (hash ("type" "boolean")))))
                             ("required" '("status" "service" "region" "code" "ok"))))
               (prompt "Mirror this exact JSON object verbatim: {\"status\":\"healthy\",\"service\":\"kontinuum-core\",\"region\":\"us-west-2\",\"code\":200,\"ok\":true}")
               (run-mode
                (lambda (label temp lp?)
                  (let* ((call-w
                          (lambda (sw)
                            (let ((t0 (now-ms)))
                              (let-values (((st b)
                                            (http-json port "POST" "/v1/chat/completions"
                                              (hash ("messages" (list (hash ("role" "user") ("content" prompt))))
                                                    ("max_tokens" 64) ("temperature" temp) ("top_p" 0.9) ("seed" 42)
                                                    ("logprobs" lp?) ("top_logprobs" (if lp? 3 0))
                                                    ("speculative_w" sw) ("verify_logits_hash" #t) ("disable_sharing" #t)
                                                    ("response_format" (hash ("type" "json_schema")
                                                                             ("json_schema" (hash ("name" "s2") ("schema" schema)))))))))
                                (unless (= st 200) (error "spec-coexec failed" label sw st b))
                                (hash ("ms" (- (now-ms) t0))
                                      ("txt" (hpath (car (hget b "choices")) "message" "content"))
                                      ("lg" (hpath b "kontinuum" "logits_chain_fnv64"))
                                      ("acc" (or (hpath b "kontinuum" "speculative" "accepted_tokens") 0))
                                      ("passes" (or (hpath b "kontinuum" "speculative" "verify_passes") 0))
                                      ("toks" (or (hpath b "usage" "completion_tokens") 0)))))))
                         (_warm (call-w 0))
                         (a0 (call-w 0)) (b1 (call-w 4)) (b2 (call-w 4)) (a3 (call-w 0))
                         (m0 (* 0.5 (+ (hget a0 "ms") (hget a3 "ms"))))
                         (m4 (* 0.5 (+ (hget b1 "ms") (hget b2 "ms"))))
                         (exact? (and (equal? (hget a0 "txt") (hget b1 "txt"))
                                      (equal? (hget a0 "lg")  (hget b1 "lg"))
                                      (equal? (hget a0 "txt") (hget b2 "txt")))))
                    (displayln "  [spec-coexec " label "] w0=" (r1 m0) "ms -> w4=" (r1 m4) "ms ("
                               (r2 (/ m0 (max 0.1 m4))) "x) | toks=" (hget b1 "toks")
                               " passes=" (hget b1 "passes") " accepted=" (hget b1 "acc")
                               " | 0-ULP=" exact?)
                    (force-output)))))
          (run-mode "Greedy-DFA" 0.0 #f)
          (run-mode "Seeded(T=0.7)+LP+DFA" 0.7 #t))
        (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc))))))

;; ============================================================================
;; Scenario 3: Strict 0-ULP Single-Request (~2048-in -> 24-out) Cold & Warm
;; ============================================================================
(def (run-scenario-single-req serve-bin model-tag dtype-override)
  (let-values (((name model-dir dtype) (resolve-model-spec model-tag dtype-override)))
    (displayln "\n=== Scenario: single-req (Strict 0-ULP ~2048-in -> 24-out) | " name " (" dtype ") ===")
    (let* ((port (pick-free-port))
           (proc (launch-serve-env serve-bin port model-dir dtype 1024 4096 '() 180))
           (pid (process-pid proc)))
      (try
        (let* ((unit "Kontinuum deterministic 0-ULP paged COW KV inference verification context line.\n")
               (prompt (string-append (str-repeat unit 142) "\nSummarize the verification context in one concise sentence:\n"))
               (run-one
                (lambda (disable-share? sid)
                  (let ((t0 (now-ms)))
                    (let-values (((st b)
                                  (http-json port "POST" "/v1/completions"
                                    (hash ("prompt" prompt) ("max_tokens" 24)
                                          ("session_id" sid) ("tool_ttl_ms" 60000)
                                          ("disable_sharing" disable-share?) ("verify_logits_hash" #t)))))
                      (unless (= st 200) (error "single-req failed" st b))
                      (hash ("ms" (- (now-ms) t0))
                            ("ptoks" (hpath b "usage" "prompt_tokens"))
                            ("ctoks" (hpath b "usage" "completion_tokens"))
                            ("cached" (or (hpath b "kontinuum" "radix_ttl_cached_tokens") 0))
                            ("lg" (hpath b "kontinuum" "logits_chain_fnv64")))))))
               (_warm (run-one #t "sr-w"))
               (c1 (run-one #t "sr-c1"))
               (c2 (run-one #t "sr-c2"))
               (c3 (run-one #t "sr-c3"))
               (med (list-ref (sort-nums (list (hget c1 "ms") (hget c2 "ms") (hget c3 "ms"))) 1))
               (p0 (run-one #f "sr-pin"))
               (hit (run-one #f "sr-pin")))
          (displayln "  [single-req " name "] prompt_toks=" (hget c1 "ptoks") " out_toks=" (hget c1 "ctoks")
                     " | cold_median=" (r1 med) "ms | warm_radix=" (r1 (hget hit "ms"))
                     "ms (cached=" (hget hit "cached") ", " (r2 (/ med (max 0.1 (hget hit "ms")))) "x)"
                     " | 0-ULP=" (and (equal? (hget c1 "lg") (hget c2 "lg"))
                                      (equal? (hget c1 "lg") (hget hit "lg"))))
          (force-output))
        (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc))))))

;; ============================================================================
;; Scenario 4: Live Portable C11 SMP CPU vs Metal Parity & Throughput
;; ============================================================================
(def (run-scenario-cpu-vs-metal serve-bin)
  (displayln "\n=== Scenario: cpu-vs-metal (Portable POSIX C11 SMP CPU vs Metal Parity) ===")
  (let* ((model-dir ".cache/models/Qwen2.5-0.5B-Instruct")
         (run-be
          (lambda (be)
            (let* ((port (pick-free-port))
                   (proc (launch-serve-backend serve-bin port model-dir "q4_0" be 512 2048 '() 180))
                   (pid (process-pid proc)))
              (try
                (let ((t0 (now-ms)))
                  (let-values (((st b)
                                (http-json port "POST" "/v1/chat/completions"
                                  (hash ("messages" (list (hash ("role" "user") ("content" "Name the capital of Japan in one word."))))
                                        ("max_tokens" 12) ("temperature" 0.0) ("disable_sharing" #t)))))
                    (unless (= st 200) (error "cpu-vs-metal failed" be st b))
                    (let* ((dt (- (now-ms) t0))
                           (txt (hpath (car (hget b "choices")) "message" "content"))
                           (ct (or (hpath b "usage" "completion_tokens") 1)))
                      (hash ("ms" dt) ("txt" txt) ("tok_s" (/ (* 1000.0 ct) (max 0.1 dt)))))))
                (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc))))))
         (cpu (run-be "cpu"))
         (mtl (run-be "metal")))
    (displayln "  [cpu-vs-metal 0.5B-Q4] CPU=" (r1 (hget cpu "ms")) "ms (" (r1 (hget cpu "tok_s"))
               " tok/s) vs Metal=" (r1 (hget mtl "ms")) "ms (" (r1 (hget mtl "tok_s"))
               " tok/s) | exact_text_parity=" (equal? (hget cpu "txt") (hget mtl "txt"))
               " | reply=" (hget cpu "txt"))
    (force-output)))

;; ============================================================================
;; Scenario 5: ADR-0018 ABBA Native COW Multi-Choice (n=4 & n=8) vs Independent
;; ============================================================================
(def (run-scenario-multi-choice serve-bin model-tag dtype-override)
  (let-values (((name model-dir dtype) (resolve-model-spec model-tag dtype-override)))
    (displayln "\n=== Scenario: multi-choice (ADR-0018 ABBA Native COW n=4 & n=8) | " name " (" dtype ") ===")
    (let* ((port (pick-free-port))
           (proc (launch-serve-env serve-bin port model-dir dtype 2048 4096 '() 180))
           (pid (process-pid proc)))
      (try
        (let* ((unit "Kontinuum zero-copy COW multi-choice paged KV prefix sharing and lineage-batched FlashGQA context.\n")
               (prompt (string-append (str-repeat unit 68) "\nPropose one concise architectural improvement:\n"))
               (base-seed 4242)
               (run-cow
                (lambda (n-val)
                  (let* ((m0 (get-metrics port))
                         (lg0 (or (hget m0 "lineage_kv_bytes_saved") 0))
                         (t0 (now-ms)))
                    (let-values (((st b)
                                  (http-json port "POST" "/v1/completions"
                                    (hash ("prompt" prompt) ("n" n-val) ("max_tokens" 24)
                                          ("temperature" 0.8) ("top_p" 0.9) ("min_p" 0.05)
                                          ("presence_penalty" 0.3) ("frequency_penalty" 0.2)
                                          ("seed" base-seed) ("disable_sharing" #t)))))
                      (unless (= st 200) (error "multi-choice COW failed" n-val st b))
                      (let* ((dt (- (now-ms) t0))
                             (m1 (get-metrics port))
                             (lg1 (or (hget m1 "lineage_kv_bytes_saved") 0)))
                        (hash ("ms" dt)
                              ("ptoks" (hpath b "usage" "prompt_tokens"))
                              ("ctoks" (hpath b "usage" "completion_tokens"))
                              ("slabs_sh" (or (hpath b "kontinuum" "cow_prompt_slabs_shared") 0))
                              ("slabs_sv" (or (hpath b "kontinuum" "cow_prompt_slabs_saved") 0))
                              ("lg_mb" (/ (exact->inexact (- lg1 lg0)) 1048576.0))
                              ("choices" (hget b "choices"))))))))
               (run-indep
                (lambda (n-val)
                  (let ((t0 (now-ms)))
                    (let ((res
                           (run-parallel
                             (let lp ((k 0) (acc '()))
                               (if (>= k n-val) (reverse acc)
                                 (lp (+ k 1)
                                     (cons
                                       (lambda ()
                                         (let-values (((st b)
                                                       (http-json port "POST" "/v1/completions"
                                                         (hash ("prompt" prompt) ("n" 1) ("max_tokens" 24)
                                                               ("temperature" 0.8) ("top_p" 0.9) ("min_p" 0.05)
                                                               ("presence_penalty" 0.3) ("frequency_penalty" 0.2)
                                                               ("seed" (+ base-seed (* k 97))) ("disable_sharing" #t)))))
                                           (unless (= st 200) (error "multi-choice indep failed" k st b))
                                           (or (hpath b "usage" "completion_tokens") 0)))
                                       acc)))))))
                      (hash ("ms" (- (now-ms) t0))
                            ("ctoks" (apply + res)))))))
               ;; Warmup once so Metal PSOs are warm
               (_w (run-cow 2)))
          (for-each
            (lambda (nv)
              ;; ABBA order: Indep -> COW -> COW -> Indep
              (let* ((a0 (run-indep nv))
                     (b1 (run-cow nv))
                     (b2 (run-cow nv))
                     (a3 (run-indep nv))
                     (ind-ms (* 0.5 (+ (hget a0 "ms") (hget a3 "ms"))))
                     (cow-ms (* 0.5 (+ (hget b1 "ms") (hget b2 "ms"))))
                     (m-end (get-metrics port))
                     (exact?
                      (equal? (map (lambda (c) (hget c "text")) (hget b1 "choices"))
                              (map (lambda (c) (hget c "text")) (hget b2 "choices")))))
                (displayln "  [multi-choice " name " n=" nv " plen=" (hget b1 "ptoks") "] "
                           "Indep=" (r1 ind-ms) "ms -> COW=" (r1 cow-ms) "ms ("
                           (r2 (/ ind-ms (max 0.1 cow-ms))) "x) | slabs_saved=" (hget b1 "slabs_sv")
                           " (sh=" (hget b1 "slabs_sh") ") | lineage_kv_saved=" (r2 (hget b1 "lg_mb")) "MB"
                           " | replay_0ulp=" exact? " | live_slabs=" (hget m-end "live_cow_slabs"))
                (force-output)))
            '(4 8)))
        (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc))))))

;; ============================================================================
;; Scenario 6: ADR-0021 Parametric 0-ULP Multi-Quant AMX Serving Benchmark
;; ============================================================================
(def (run-quant-tiled-arm serve-bin label model-path dtype (extra-env '()))
  (let* ((port (pick-free-port))
         (proc (launch-serve-env serve-bin port model-path dtype 1024 4096 extra-env 240))
         (pid (process-pid proc)))
    (try
      (let* ((_h (let-values (((sth bh) (http-json port "GET" "/health")))
                   (unless (= sth 200) (error "quant-tiled /health failed" label sth bh))
                   bh))
             (model-id (or (hget _h "model") ""))
             (unit "Kontinuum ADR-0021 parametric 0-ULP AMX multi-quant tiled compute verification context.\n")
             (pf-prompt (string-append (str-repeat unit 68) "\nSummarize the verification invariant in one concise sentence:\n"))
             (spec-prompt "Mirror this exact JSON object verbatim: {\"status\":\"healthy\",\"service\":\"kontinuum-core\",\"region\":\"us-west-2\",\"code\":200,\"ok\":true}")
             (call-pf
              (lambda ()
                (let ((t0 (now-ms)))
                  (let-values (((st b)
                                (http-json port "POST" "/v1/completions"
                                  (hash ("prompt" pf-prompt) ("max_tokens" 24)
                                        ("temperature" 0.0) ("disable_sharing" #t)
                                        ("verify_logits_hash" #t)))))
                    (unless (= st 200) (error "quant-tiled prefill failed" label st b))
                    (hash ("ms" (- (now-ms) t0))
                          ("ptoks" (hpath b "usage" "prompt_tokens"))
                          ("ctoks" (hpath b "usage" "completion_tokens"))
                          ("lg" (hpath b "kontinuum" "logits_chain_fnv64")))))))
             (call-spec
              (lambda (sw)
                (let ((t0 (now-ms)))
                  (let-values (((st b)
                                (http-json port "POST" "/v1/chat/completions"
                                  (hash ("messages" (list (hash ("role" "user") ("content" spec-prompt))))
                                        ("max_tokens" 48) ("temperature" 0.0)
                                        ("speculative_w" sw) ("verify_logits_hash" #t)
                                        ("disable_sharing" #t)))))
                    (unless (= st 200) (error "quant-tiled spec failed" label sw st b))
                    (hash ("ms" (- (now-ms) t0))
                          ("txt" (hpath (car (hget b "choices")) "message" "content"))
                          ("lg" (hpath b "kontinuum" "logits_chain_fnv64"))
                          ("acc" (or (hpath b "kontinuum" "speculative" "accepted_tokens") 0))
                          ("passes" (or (hpath b "kontinuum" "speculative" "verify_passes") 0)))))))
             (call-cow4
              (lambda ()
                (let ((t0 (now-ms)))
                  (let-values (((st b)
                                (http-json port "POST" "/v1/completions"
                                  (hash ("prompt" pf-prompt) ("n" 4) ("max_tokens" 24)
                                        ("temperature" 0.8) ("top_p" 0.9) ("min_p" 0.05)
                                        ("presence_penalty" 0.3) ("seed" 4242)
                                        ("disable_sharing" #t)))))
                    (unless (= st 200) (error "quant-tiled cow4 failed" label st b))
                    (hash ("ms" (- (now-ms) t0))
                          ("slabs_sv" (or (hpath b "kontinuum" "cow_prompt_slabs_saved") 0))
                          ("texts" (map (lambda (c) (hget c "text")) (hget b "choices"))))))))
             (call-indep4
              (lambda ()
                (let ((t0 (now-ms)))
                  (run-parallel
                    (map (lambda (k)
                           (lambda ()
                             (let-values (((st b)
                                           (http-json port "POST" "/v1/completions"
                                             (hash ("prompt" pf-prompt) ("n" 1) ("max_tokens" 24)
                                                   ("temperature" 0.8) ("top_p" 0.9) ("min_p" 0.05)
                                                   ("presence_penalty" 0.3) ("seed" (+ 4242 (* k 97)))
                                                   ("disable_sharing" #t)))))
                               (unless (= st 200) (error "quant-tiled indep4 failed" label k st b))
                               st)))
                         '(0 1 2 3)))
                  (- (now-ms) t0))))
             (_warm (call-pf))
             (pf1 (call-pf)) (pf2 (call-pf))
             (pf-ms (* 0.5 (+ (hget pf1 "ms") (hget pf2 "ms"))))
             (pf-0ulp? (equal? (hget pf1 "lg") (hget pf2 "lg")))
             ;; ABBA spec w=0 vs w=4
             (s0a (call-spec 0)) (s4a (call-spec 4)) (s4b (call-spec 4)) (s0b (call-spec 0))
             (w0-ms (* 0.5 (+ (hget s0a "ms") (hget s0b "ms"))))
             (w4-ms (* 0.5 (+ (hget s4a "ms") (hget s4b "ms"))))
             (spec-0ulp? (and (equal? (hget s0a "txt") (hget s4a "txt"))
                              (equal? (hget s0a "lg")  (hget s4a "lg"))
                              (equal? (hget s4a "txt") (hget s4b "txt"))))
             ;; ABBA COW n=4 vs 4x independent
             (i0 (call-indep4)) (c1 (call-cow4)) (c2 (call-cow4)) (i3 (call-indep4))
             (ind-ms (* 0.5 (+ i0 i3)))
             (cow-ms (* 0.5 (+ (hget c1 "ms") (hget c2 "ms"))))
             (cow-0ulp? (equal? (hget c1 "texts") (hget c2 "texts")))
             (m-end (get-metrics port))
             (live-end (or (hget m-end "live_cow_slabs") -1)))
        (displayln "  [quant-tiled " label "] model_id=" model-id
                   " | pf(~" (hget pf1 "ptoks") "t->24t)=" (r1 pf-ms) "ms (0ulp=" pf-0ulp? ")"
                   " | spec(w0->w4)=" (r1 w0-ms) "->" (r1 w4-ms) "ms (" (r2 (/ w0-ms (max 0.1 w4-ms))) "x, acc="
                   (hget s4a "acc") "/" (hget s4a "passes") "p, 0ulp=" spec-0ulp? ")"
                   " | cow_n4=" (r1 ind-ms) "->" (r1 cow-ms) "ms (" (r2 (/ ind-ms (max 0.1 cow-ms))) "x, sv="
                   (hget c1 "slabs_sv") ", 0ulp=" cow-0ulp? ")"
                   " | live_slabs=" live-end)
        (force-output))
      (finally (kill-pid! pid) (with-catch void (lambda () (process-status proc))) (close-port proc)))))

(def (run-scenario-quant-tiled serve-bin)
  (displayln "\n=== Scenario: quant-tiled (ADR-0021 Parametric 0-ULP AMX Multi-Quant ABBA) | " (host-uptime) " ===")
  (force-output)
  (when (file-exists? ".cache/models/qwen25-0.5b-q8_0.gguf")
    (run-quant-tiled-arm serve-bin "0.5B-q8_0.gguf(mmap)" ".cache/models/qwen25-0.5b-q8_0.gguf" "auto"
                         (list "KONTINUUM_TOKENIZER_PATH=.cache/models/Qwen2.5-0.5B-Instruct/tokenizer.json")))
  (for-each
    (lambda (dt)
      (run-quant-tiled-arm serve-bin (string-append "0.5B-" dt) ".cache/models/Qwen2.5-0.5B-Instruct" dt))
    '("bf16" "fp8_e4m3" "q4_k_m" "q6_k")))

(def (main . args)
  (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
         (scenario (if (pair? args) (car args) "all"))
         (model-tag (if (and (pair? args) (pair? (cdr args))) (cadr args) "0.5b"))
         (dtype-ov (if (and (pair? args) (pair? (cdr args)) (pair? (cddr args))) (caddr args) "")))
    (unless (file-exists? serve-bin)
      (error "Missing .gerbil/bin/kontinuum-serve — run `just build-serve` first"))
    (cond
     ((string=? scenario "tiering-13k")
      (if (string=? model-tag "both")
        (begin (run-scenario-tiering-13k serve-bin "0.5b" "f16")
               (run-scenario-tiering-13k serve-bin "3b" "q4_0"))
        (run-scenario-tiering-13k serve-bin model-tag dtype-ov)))
     ((string=? scenario "spec-coexec")
      (if (string=? model-tag "both")
        (begin (run-scenario-spec-coexec serve-bin "0.5b" "q4_0")
               (run-scenario-spec-coexec serve-bin "3b" "q4_0"))
        (run-scenario-spec-coexec serve-bin model-tag dtype-ov)))
     ((string=? scenario "multi-choice")
      (if (string=? model-tag "both")
        (begin (run-scenario-multi-choice serve-bin "0.5b" "q4_0")
               (run-scenario-multi-choice serve-bin "3b" "q4_0"))
        (run-scenario-multi-choice serve-bin model-tag dtype-ov)))
     ((string=? scenario "quant-tiled")
      (run-scenario-quant-tiled serve-bin))
     ((string=? scenario "single-req")
      (run-scenario-single-req serve-bin model-tag dtype-ov))
     ((string=? scenario "cpu-vs-metal")
      (run-scenario-cpu-vs-metal serve-bin))
     ((string=? scenario "all")
      (run-scenario-single-req serve-bin model-tag dtype-ov)
      (run-scenario-spec-coexec serve-bin model-tag "q4_0")
      (run-scenario-cpu-vs-metal serve-bin)
      (run-scenario-multi-choice serve-bin model-tag "q4_0")
      (run-scenario-quant-tiled serve-bin)
      (run-scenario-tiering-13k serve-bin model-tag dtype-ov))
     (else
      (error "Unknown scenario (expected: tiering-13k | spec-coexec | multi-choice | quant-tiled | single-req | cpu-vs-metal | all)" scenario)))))
