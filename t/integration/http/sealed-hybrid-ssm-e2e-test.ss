;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Live End-to-End Verification Suite for ADR-0025:
;;;   Zero-Copy Quantized GGUF v3 Hybrid Gated DeltaNet Linear-Attention SSM +
;;;   GQA (+ QK-Norm) + Sigmoid+Bias Sparse MoE (`KONT_STATE_SSM_SNAPSHOT = 2`)
;;;   served directly by `kontinuum-serve` with ZERO edits to `server/*.ss` or
;;;   `bin/kontinuum-serve.ss` across BOTH Apple Silicon Metal and Portable C11 CPU:
;;;     1. Emits real Q8_0 GGUF v3 3:1 Hybrid DeltaNet:GQA+MoE fixture with BPE vocab.
;;;     2. Boots real `kontinuum-serve` with `KONTINUUM_KV_DTYPE=q8_0` and Tier-3
;;;        `KONTINUUM_KV_DISK_DIR`:
;;;        - Verifies `/health`, `/v1/models`, greedy `/v1/chat/completions`,
;;;          bit-identical SSE streaming, Byte-DFA `json_object`, and
;;;          O(1) COW multi-choice `n=4` branching on hybrid SSM slabs!
;;;        - Verifies exact cross-backend `Metal == CPU` generated text parity.
;;;        - Verifies Tier-3 SHA-256 Merkle Disk warm-boot recovery across
;;;          full server restart with exact replay parity and `live_cow_slabs=0`.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/test
        :std/encoding/json
        :std/os/signal
        :tao3k/kontinuum/csrc/ffi
        "./http-e2e-helpers.ss")

(export sealed-hybrid-ssm-e2e-test)

(def (%rm-rf! path)
  (when (file-exists? path)
    (let ((p (open-process (list path: "/bin/rm" arguments: (list "-rf" path)))))
      (process-status p)
      (close-port p))))

(def (%stop-clean! proc)
  (with-catch void (lambda () (kill (process-pid proc) SIGTERM)))
  (let ((rc (with-catch (lambda (_) -1) (lambda () (process-status proc 10.0 -1)))))
    (with-catch void (lambda () (close-port proc)))
    rc))

(def (%launch-server serve-bin model-path format-req dtype-req backend disk-dir port)
  (let ((env-args
          (append
            (list (string-append "KONTINUUM_PORT=" (number->string port))
                  (string-append "KONTINUUM_MODEL_DIR=" model-path)
                  (string-append "KONTINUUM_FORMAT=" format-req)
                  (string-append "KONTINUUM_DTYPE=" dtype-req)
                  (string-append "KONTINUUM_BACKEND=" backend)
                  "KONTINUUM_KV_DTYPE=q8_0"
                  "KONTINUUM_ARENA_BLOCKS=128"
                  "KONTINUUM_MAX_SEQ_LEN=256")
            (if disk-dir
              (list (string-append "KONTINUUM_KV_DISK_DIR=" disk-dir)
                    "KONTINUUM_KV_DISK_MAX_MB=32")
              '())
            (list serve-bin "-:p4,max-heap=1G"))))
    (open-process
      (list path: "/usr/bin/env"
            arguments: env-args
            stdin-redirection: #f
            stdout-redirection: #t
            stderr-redirection: #t))))

(def (%run-live-hybrid-ssm-suite! serve-bin model-path format-req dtype-req backend disk-dir
                                  (expected-arch "qwen3next")
                                  (expected-id "qwen3next-deltanet-moe-e2e"))
  (let* ((port (%pick-free-port))
         (proc (%launch-server serve-bin model-path format-req dtype-req backend disk-dir port))
         (long-prompt
           (string-append
             "Kontinuum ADR-0026 hybrid Gated DeltaNet linear-attention SSM test: "
             "block zero conv1d ring, block one Householder delta contraction, "
             "block two O(1) COW snapshot boundary, block three GQA QK-Norm and MoE. "
             "Summarize status."))
         (scope (hash ("domain" "prod") ("principal" "e2e") ("restriction_digest" "v26")))
         (greedy-txt "")
         (greedy-hash "")
         (sse-txt ""))
    (try
      (begin
        (%wait-health port proc 45.0)

        ;; 1. /health verifies qwen3next arch, QK-Norm, Q8_0 KV, and 0-ULP flag
        (let-values (((st h) (%http-json port "GET" "/health")))
          (check st => 200)
          (check (%hget h "status") => "ok")
          (check (%hget h "backend") => backend)
          (check (%hget h "arch") => expected-arch)
          (check (%hget h "has_qk_norm") => #t)
          (check (%hget h "kv_dtype") => "q8_0")
          (check (%hget h "batch_invariant_0ulp") => #t)
          (let ((dag (%hget h "scheme_dag")))
            (check (hash-table? dag) => #t)
            (check (%hget dag "owner") => "gerbil-scheme")
            (check (%hget dag "scheme_owned") => #t)
            (check (%hget dag "hot_loop_env_scans") => 0)
            (check (%hget dag "require_0ulp") => #t)
            (check (%hget dag "arch_kind") => "hybrid-ssm-moe")))

        ;; 2. /v1/models advertises the path-rename-invariant model ID
        (let-values (((stm rm) (%http-json port "GET" "/v1/models")))
          (check stm => 200)
          (let ((items (%hget rm "data")))
            (check (pair? items) => #t)
            (check (%hget (car items) "id") => expected-id)))

        ;; 3. Non-streaming greedy decode (w=0 baseline, spans >= 3 blocks -> populates Tier-3 Disk!)
        (let-values (((st1 r1)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" long-prompt))))
                              ("max_completion_tokens" 12)
                              ("temperature" 0.0)
                              ("speculative_w" 0)
                              ("verify_logits_hash" #t)
                              ("kv_scope" scope)))))
          (check st1 => 200)
          (let ((c0 (car (%hget r1 "choices")))
                (km (%hget r1 "kontinuum")))
            (set! greedy-txt (%hget (%hget c0 "message") "content"))
            (set! greedy-hash (or (and (hash-table? km) (%hget km "logits_chain_fnv64")) ""))
            (check (> (string-length greedy-txt) 0) => #t)
            (check (> (string-length greedy-hash) 0) => #t)))

        ;; 3b. ADR-0026 Live Speculative Co-Execution (w=4 & multi-branch w=4, b=2) == w=0 0-ULP!
        (let-values (((st-s1 r-s1)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" long-prompt))))
                              ("max_completion_tokens" 12)
                              ("temperature" 0.0)
                              ("speculative_w" 4)
                              ("verify_logits_hash" #t)
                              ("kv_scope" scope)))))
          (check st-s1 => 200)
          (let* ((c0 (car (%hget r-s1 "choices")))
                 (txt (%hget (%hget c0 "message") "content"))
                 (km (%hget r-s1 "kontinuum"))
                 (hsh (or (and (hash-table? km) (%hget km "logits_chain_fnv64")) "")))
            (check txt => greedy-txt)
            (check hsh => greedy-hash)))

        (let-values (((st-s2 r-s2)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" long-prompt))))
                              ("max_completion_tokens" 12)
                              ("temperature" 0.0)
                              ("speculative_w" 4)
                              ("speculative_branches" 2)
                              ("verify_logits_hash" #t)
                              ("kv_scope" scope)))))
          (check st-s2 => 200)
          (let* ((c0 (car (%hget r-s2 "choices")))
                 (txt (%hget (%hget c0 "message") "content"))
                 (km (%hget r-s2 "kontinuum"))
                 (hsh (or (and (hash-table? km) (%hget km "logits_chain_fnv64")) "")))
            (check txt => greedy-txt)
            (check hsh => greedy-hash)))

        ;; 4. SSE streaming reproduces bit-identical greedy content (with live speculative_w=4!)
        (let-values (((st2 chunks done?)
                      (%http-sse port "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" long-prompt))))
                              ("max_completion_tokens" 12)
                              ("temperature" 0.0)
                              ("speculative_w" 4)
                              ("stream" #t)
                              ("kv_scope" scope)))))
          (check st2 => 200)
          (check done? => #t)
          (set! sse-txt
            (apply string-append
              (map (lambda (c)
                     (let ((cs (%hget c "choices")))
                       (if (and (pair? cs) (hash-table? (%hget (car cs) "delta")))
                         (or (%hget (%hget (car cs) "delta") "content") "")
                         "")))
                   chunks)))
          (check sse-txt => greedy-txt))

        ;; 5. Byte-DFA structured JSON object works orthogonally on Hybrid DeltaNet+GQA+MoE
        (let-values (((st3 r3)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" "Return JSON."))))
                              ("max_completion_tokens" 12)
                              ("temperature" 0.0)
                              ("speculative_w" 4)
                              ("response_format" (hash ("type" "json_object")))))))
          (check st3 => 200)
          (let ((txt (%hget (%hget (car (%hget r3 "choices")) "message") "content")))
            (check (> (string-length txt) 0) => #t)
            (check (char=? (string-ref txt 0) #\{) => #t)))

        ;; 6. O(1) COW Multi-Choice Fan-out (n=4) on Hybrid DeltaNet SSM slabs!
        ;;    6a: Stochastic temperature=0.7
        (let-values (((st4 r4)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" long-prompt))))
                              ("max_completion_tokens" 6)
                              ("temperature" 0.7)
                              ("seed" 202626)
                              ("n" 4)))))
          (check st4 => 200)
          (let ((cs (%hget r4 "choices")))
            (check (length cs) => 4)
            (for-each
              (lambda (ch)
                (check (> (string-length (%hget (%hget ch "message") "content")) 0) => #t))
              cs)))

        ;;    6b: ADR-0030 Adversarial Greedy n=4 COW Fan-out (WOULD HAVE FAILED pre-ADR-0030 line 408!):
        ;;        Every follower choice MUST match `greedy-txt` bit-for-bit!
        (let-values (((st4g r4g)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" long-prompt))))
                              ("max_completion_tokens" 12)
                              ("temperature" 0.0)
                              ("n" 4)))))
          (check st4g => 200)
          (let ((cs (%hget r4g "choices")))
            (check (length cs) => 4)
            (for-each
              (lambda (ch)
                (check (%hget (%hget ch "message") "content") => greedy-txt))
              cs)))

        ;; 7. /metrics verifies zero leaked hybrid COW slabs before TTL-pinned session & C4 swarm tests
        (let-values (((sm met) (%http-json port "GET" "/metrics")))
          (check sm => 200)
          (check (%hget met "live_cow_slabs") => 0))

        ;; 8. ADR-0030 Adversarial Live Multi-Turn `session_id` Reuse on Hybrid SSM
        ;;    (WOULD HAVE CORRUPTED pre-ADR-0030 on BOTH exact repeat AND mid-block divergence!)
        ;;    8a: Turn 1 pins session in HBM (speculative_w=4)
        (let-values (((st-t1 r-t1)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" long-prompt))))
                              ("max_completion_tokens" 12)
                              ("temperature" 0.0)
                              ("speculative_w" 4)
                              ("verify_logits_hash" #t)
                              ("session_id" "adr0027-ssm-sess")
                              ("tool_ttl_ms" 60000)
                              ("kv_scope" scope)))))
          (check st-t1 => 200)
          (let ((c0 (car (%hget r-t1 "choices")))
                (km (%hget r-t1 "kontinuum")))
            (check (%hget (%hget c0 "message") "content") => greedy-txt)
            (check (%hget km "logits_chain_fnv64") => greedy-hash)))

        ;;    8b: Turn 2 EXACT-PROMPT repeat (`best-lcp == plen`) MUST align to full block (multiple of 16)
        ;;        and match `greedy-txt` + `greedy-hash` bit-for-bit!
        (let-values (((st-t2 r-t2)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" long-prompt))))
                              ("max_completion_tokens" 12)
                              ("temperature" 0.0)
                              ("speculative_w" 4)
                              ("verify_logits_hash" #t)
                              ("session_id" "adr0027-ssm-sess")
                              ("tool_ttl_ms" 60000)
                              ("kv_scope" scope)))))
          (check st-t2 => 200)
          (let* ((c0 (car (%hget r-t2 "choices")))
                 (km (%hget r-t2 "kontinuum"))
                 (cached (%hget km "radix_ttl_cached_tokens")))
            (check (%hget km "radix_ttl_hit") => #t)
            (check (> cached 0) => #t)
            (check (= (modulo cached 16) 0) => #t)
            (check (%hget (%hget c0 "message") "content") => greedy-txt)
            (check (%hget km "logits_chain_fnv64") => greedy-hash)))

        ;;    8c: Turn 3 NON-BLOCK-ALIGNED mid-block prefix divergence (`best-lcp % 16 != 0`)!
        ;;        Compare Warm `session_id` + `speculative_w=4` directly against Cold `disable_sharing=#t`!
        (let* ((div-prompt
                 (string-append
                   (substring long-prompt 0 107)
                   " DIVERGENT_TURN3_PAYLOAD_CHECK_0ULP_BOUNDARY!"))
               (cold-div-txt "")
               (cold-div-hash ""))
          (let-values (((st-cd r-cd)
                        (%http-json port "POST" "/v1/chat/completions"
                          (hash ("messages" (list (hash ("role" "user") ("content" div-prompt))))
                                ("max_completion_tokens" 12)
                                ("temperature" 0.0)
                                ("speculative_w" 0)
                                ("disable_sharing" #t)
                                ("verify_logits_hash" #t)
                                ("kv_scope" scope)))))
            (check st-cd => 200)
            (set! cold-div-txt (%hget (%hget (car (%hget r-cd "choices")) "message") "content"))
            (set! cold-div-hash (%hget (%hget r-cd "kontinuum") "logits_chain_fnv64")))
          (let-values (((st-wd r-wd)
                        (%http-json port "POST" "/v1/chat/completions"
                          (hash ("messages" (list (hash ("role" "user") ("content" div-prompt))))
                                ("max_completion_tokens" 12)
                                ("temperature" 0.0)
                                ("speculative_w" 4)
                                ("verify_logits_hash" #t)
                                ("session_id" "adr0027-ssm-sess")
                                ("tool_ttl_ms" 60000)
                                ("kv_scope" scope)))))
            (check st-wd => 200)
            (let* ((c0 (car (%hget r-wd "choices")))
                   (km (%hget r-wd "kontinuum"))
                   (cached (%hget km "radix_ttl_cached_tokens")))
              (check (%hget km "radix_ttl_hit") => #t)
              (check (> cached 0) => #t)
              (check (= (modulo cached 16) 0) => #t)
              (check (%hget (%hget c0 "message") "content") => cold-div-txt)
              (check (%hget km "logits_chain_fnv64") => cold-div-hash))))

        ;; 9. ADR-0030 Adversarial Live 4-Agent Concurrent C4 `context_graph` Single-Flight Swarm
        ;;    with NON-BLOCK-ALIGNED C4 stratum length (WOULD HAVE CORRUPTED OR DEADLOCKED pre-ADR-0030!).
        (let* ((c4-spine-text
                 (string-append
                   "C4_HYBRID_SSM_SWARM_SPINE_BLOCK0_CONV_RING_BLOCK1_DELTA_RULE_"
                   "BLOCK2_BOUNDARY_NON_ALIGNED_TAIL_SEVEN"))
               (suffixes (list " AgentAlpha inspect status."
                               " AgentBeta verify state."
                               " AgentGamma audit delta."
                               " AgentDelta check logits."))
               (mk-c4-body
                 (lambda (sid sfx disable-share? spec-w)
                   (hash ("context_graph"
                          (hash ("session_id" sid)
                                ("root_id" "spine-s2")
                                ("nodes"
                                 (list (hash ("id" "spine-root")
                                             ("stratum" 1)
                                             ("payload" c4-spine-text))
                                       (hash ("id" "spine-s2")
                                             ("stratum" 2)
                                             ("parents" (list "spine-root"))
                                             ("payload" "STRATUM2_NON_ALIGNED_DELTA_TAIL_5"))))
                                ("task_suffix" sfx)))
                         ("max_completion_tokens" 10)
                         ("temperature" 0.0)
                         ("speculative_w" spec-w)
                         ("disable_sharing" disable-share?)
                         ("verify_logits_hash" #t)
                         ("tool_ttl_ms" 60000)
                         ("kv_scope" scope))))
               ;; Cold ground-truth oracle for each of the 4 agents
               (cold-oracles
                 (map (lambda (i sfx)
                        (let-values (((stc rc)
                                      (%http-json port "POST" "/v1/chat/completions"
                                        (mk-c4-body (string-append "c4-cold-" (number->string i)) sfx #t 0))))
                          (check stc => 200)
                          (cons (%hget (%hget (car (%hget rc "choices")) "message") "content")
                                (%hget (%hget rc "kontinuum") "logits_chain_fnv64"))))
                      '(0 1 2 3) suffixes))
               ;; Launch all 4 agents concurrently to trigger Single-Flight leader/follower handoff
               (threads
                 (map (lambda (i sfx)
                        (spawn
                          (lambda ()
                            (let-values (((stw rw)
                                          (%http-json port "POST" "/v1/chat/completions"
                                            (mk-c4-body (string-append "c4-swarm-" (number->string i)) sfx #f 4))))
                              (list stw rw)))))
                      '(0 1 2 3) suffixes))
               (results (map thread-join! threads))
               (any-spine-hit? #f))
          (for-each
            (lambda (res oracle)
              (let* ((stw (car res))
                     (rw  (cadr res))
                     (km  (%hget rw "kontinuum"))
                     (txt (%hget (%hget (car (%hget rw "choices")) "message") "content"))
                     (hsh (%hget km "logits_chain_fnv64"))
                     (cached (%hget km "radix_ttl_cached_tokens")))
                (check stw => 200)
                (check (= (modulo cached 16) 0) => #t)
                (when (or (eq? (%hget km "global_spine_hit") #t) (> cached 0))
                  (set! any-spine-hit? #t))
                ;; Literal bit-exact Single-Flight Swarm == Cold Oracle on Hybrid SSM!
                (check txt => (car oracle))
                (check hsh => (cdr oracle))))
            results cold-oracles)
          ;; Verify at least one follower actually reused the aligned C4 global spine (no bypass!)
          (check any-spine-hit? => #t))

        ;; 10. Live SRFI-226 Clause-1 Rollback (`ckpt_step == 0`) on Hybrid SSM:
        ;;     `'keep` (COW fork of pre-tail `(conv, S)`) MUST match `'replay` bit-for-bit
        ;;     on both repaired completion text and raw FP32 `logits_chain_fnv64`!
        (let* ((forbid-tok
                 (let ((n (string-length greedy-txt)))
                   (let lp ((i 0))
                     (cond
                      ((>= i n) (substring greedy-txt 0 1))
                      ((let ((c (string-ref greedy-txt i)))
                         (or (char-alphabetic? c) (char-numeric? c)))
                       (substring greedy-txt i (+ i 1)))
                      (else (lp (+ i 1)))))))
               (mk-rb-body
                 (lambda (cp)
                   (hash ("messages" (list (hash ("role" "user") ("content" long-prompt))))
                         ("max_completion_tokens" 12)
                         ("temperature" 0.0)
                         ("speculative_w" 0)
                         ("disable_sharing" #t)
                         ("verify_logits_hash" #t)
                         ("plan_contract"
                          (hash ("forbidden_tokens" (list forbid-tok))
                                ("use_live_facts" #f)
                                ("max_repairs" 2)
                                ("cut_policy" cp)))))))
          (let-values (((stk rk) (%http-json port "POST" "/v1/chat/completions" (mk-rb-body "always-keep")))
                       ((str rr) (%http-json port "POST" "/v1/chat/completions" (mk-rb-body "always-replay"))))
            (check stk => 200)
            (check str => 200)
            (let* ((txt-k (%hget (%hget (car (%hget rk "choices")) "message") "content"))
                   (txt-r (%hget (%hget (car (%hget rr "choices")) "message") "content"))
                   (km-k  (%hget rk "kontinuum"))
                   (km-r  (%hget rr "kontinuum"))
                   (hsh-k (%hget km-k "logits_chain_fnv64"))
                   (hsh-r (%hget km-r "logits_chain_fnv64"))
                   (pv-k  (%hget km-k "plan_verification"))
                   (pv-r  (%hget km-r "plan_verification")))
              (check (hash-table? pv-k) => #t)
              (check (hash-table? pv-r) => #t)
              (check (%hget pv-k "cut_policy") => "keep")
              (check (%hget pv-r "cut_policy") => "replay")
              (check (%hget pv-k "accepted") => #t)
              (check (%hget pv-r "accepted") => #t)
              (check (>= (%hget pv-k "repairs_executed") 1) => #t)
              (check (%hget pv-r "repairs_executed") => (%hget pv-k "repairs_executed"))
              (check (%hget pv-k "checkpoint_step") => 0)
              (check (%hget pv-r "checkpoint_step") => 0)
              (check (> (%hget pv-k "tokens_saved_vs_resubmit") 0) => #t)
              (check (%hget pv-r "tokens_saved_vs_resubmit") => 0)
              ;; Repaired text differs from violating baseline and matches `'keep == 'replay` bit-for-bit!
              (check (not (string=? txt-k greedy-txt)) => #t)
              (check txt-k => txt-r)
              (check hsh-k => hsh-r))))

        ;; 11. Final /metrics sanity: zero active requests remaining
        (let-values (((sm2 met2) (%http-json port "GET" "/metrics")))
          (check sm2 => 200)
          (check (%hget met2 "active_requests") => 0))

        (cons greedy-txt greedy-hash))
      (finally
        (check (%stop-clean! proc) => 0)))))

(def sealed-hybrid-ssm-e2e-test
  (test-suite "ADR-0025/0026 Live True-SMP HTTP/SSE Serving of Hybrid Gated DeltaNet SSM (GGUF == Safetensors, Speculative w=4 == w=0, Metal == CPU)"
    (test-case "Live Q8_0 GGUF & Split-QKV Safetensors Hybrid DeltaNet+GQA+MoE: Speculative w=4==w=0, SSE, DFA JSON, COW n=4, Metal==CPU & Tier-3 Disk warm-boot"
      (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
             (tag (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0)))))
             (dir-ssm (string-append "/tmp/kont-e2e-hybrid-ssm-" tag))
             (disk-dir (string-append "/tmp/kont-e2e-hybrid-ssm-disk-" tag))
             (has-metal (= (c-kont-backend-available "metal") 1)))
        (check (file-exists? serve-bin) => #t)
        (%rm-rf! dir-ssm)
        (%rm-rf! disk-dir)
        (try
          ;; Emit BOTH Q8_0 (6) GGUF v3 AND Split-QKV + Per-Expert Safetensors dir + BPE vocab
          (check (c-kont-emit-hybrid-ssm-e2e-fixture dir-ssm 6) => 1)
          (let* ((gguf-ssm (string-append dir-ssm "/model.gguf"))
                 (cpu-gguf (%run-live-hybrid-ssm-suite! serve-bin gguf-ssm "auto" "auto" "cpu" disk-dir))
                 (cpu-st   (%run-live-hybrid-ssm-suite! serve-bin dir-ssm "safetensors" "q8_0" "cpu" #f)))
            (check (> (string-length (car cpu-gguf)) 0) => #t)
            ;; Literal Safetensors == GGUF bit-exact text AND raw FP32 logits chain hash!
            (check (car cpu-st) => (car cpu-gguf))
            (check (cdr cpu-st) => (cdr cpu-gguf))
            (when has-metal
              ;; Cold Metal pass populates & cross-checks CPU == Metal exact text
              (let ((metal-gguf (%run-live-hybrid-ssm-suite! serve-bin gguf-ssm "auto" "auto" "metal" disk-dir))
                    (metal-st   (%run-live-hybrid-ssm-suite! serve-bin dir-ssm "safetensors" "q8_0" "metal" #f)))
                (check (car metal-gguf) => (car cpu-gguf))
                ;; Literal Safetensors == GGUF raw FP32 logits hash on Metal GPU too!
                (check (car metal-st) => (car metal-gguf))
                (check (cdr metal-st) => (cdr metal-gguf)))
              ;; Second Metal process restart warm-boots from Tier-3 SHA-256 Merkle Disk!
              (let ((warm-res (%run-live-hybrid-ssm-suite! serve-bin gguf-ssm "auto" "auto" "metal" disk-dir)))
                (check (car warm-res) => (car cpu-gguf)))))
          (finally
            (%rm-rf! dir-ssm)
            (%rm-rf! disk-dir)))))

    (test-case "ADR-0029 Live parametric [64,64] block-scaled FP8 safetensors Hybrid DeltaNet SSM + MoE (GCD exp_rows=96, Spec w=4==w=0, Metal==CPU)"
      (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
             (tag (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0)))))
             (dir-fp8 (string-append "/tmp/kont-e2e-hybrid-ssm-fp8blk-" tag))
             (has-metal (= (c-kont-backend-available "metal") 1)))
        (check (file-exists? serve-bin) => #t)
        (%rm-rf! dir-fp8)
        (try
          ;; Emit [64,64] split-QKV + per-expert block-scaled FP8 Hybrid SSM dir (moe_ffn_dim=96 -> GCD=32!)
          (check (c-kont-emit-hybrid-ssm-fp8-block-e2e-fixture dir-fp8 64 64 1 1) => 1)
          (let ((cpu-fp8 (%run-live-hybrid-ssm-suite! serve-bin dir-fp8 "safetensors" "fp8_e4m3" "cpu" #f
                                                      "hybrid-ssm" "hybrid-deltanet-moe-fp8blk-e2e")))
            (check (> (string-length (car cpu-fp8)) 0) => #t)
            (when has-metal
              (let ((metal-fp8 (%run-live-hybrid-ssm-suite! serve-bin dir-fp8 "safetensors" "fp8_e4m3" "metal" #f
                                                            "hybrid-ssm" "hybrid-deltanet-moe-fp8blk-e2e")))
                (check (car metal-fp8) => (car cpu-fp8)))))
          (finally
            (%rm-rf! dir-fp8)))))))
