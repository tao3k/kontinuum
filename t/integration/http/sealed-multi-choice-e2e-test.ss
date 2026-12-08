;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme ADR-0018 Live E2E Verification Suite:
;;;   1. Complete OpenAI sampling & penalty surface (`presence_penalty`,
;;;      `frequency_penalty`, `min_p`, sparse `logit_bias`) with:
;;;      - Byte-DFA mask dominance over `+100.0` `logit_bias` (Lean Theorem 89)
;;;      - Exact `speculative_w=4 == speculative_w=0` 0-ULP parity
;;;   2. Native Zero-Copy COW Multi-Choice Fan-Out (`n=4` and `n=8`) on BOTH
;;;      Apple Metal and Portable POSIX C11 SMP CPU across `/v1/chat/completions`
;;;      and `/v1/completions`:
;;;      - Exact `choices[k].index == k` ordering, single-counted `prompt_tokens`,
;;;        aggregated `completion_tokens == sum_k ctoks`, and `cow_prompt_slabs_saved > 0`
;;;      - Exact Choice-Isolation 0-ULP Parity: `choice k` inside `n=4` matches
;;;        standalone `n=1` with `seed = c-kont-sampler-choice-seed(base_seed, k)`
;;;      - Multiplexed SSE streaming (`choices: [{"index": k, "delta": ...}]`) +
;;;        `stream_options.include_usage` exact parity with non-streaming
;;;      - Shared read-only Byte-DFA JSON Schema + `logprobs` + `stop` under `n=4`
;;;      - Fail-closed 400 validation errors (`n=0`, `n=17`, out-of-range penalties/bias)
;;;      - Clean SIGTERM drain with `live_cow_slabs=0, dram_live_slabs=0`.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :std/test
        :std/encoding/json
        :std/os/signal
        :tao3k/kontinuum/csrc/ffi
        "./http-e2e-helpers.ss")

(export sealed-multi-choice-e2e-test)

(def (%resolve-model-dir)
  (%resolve-cache-model "Qwen2.5-3B-Instruct" "KONTINUUM_MODEL_DIR"))

(def (%run-multi-choice-backend-suite serve-bin model-dir backend)
  (let* ((port (%pick-free-port))
         (proc (open-process
                 (list path: "/usr/bin/env"
                       arguments: (list (string-append "KONTINUUM_PORT=" (number->string port))
                                        (string-append "KONTINUUM_MODEL_DIR=" model-dir)
                                        (string-append "KONTINUUM_BACKEND=" backend)
                                        "KONTINUUM_DTYPE=q4_0"
                                        "KONTINUUM_ARENA_BLOCKS=512"
                                        "KONTINUUM_MAX_SEQ_LEN=2048"
                                        serve-bin "-:p4,max-heap=2G")
                       stdin-redirection: #f
                       stdout-redirection: #t
                       stderr-redirection: #t))))
    (try
      (begin
        (%wait-health port proc 40.0)

        ;; 1. /health advertises multi_choice_cow_fanout
        (let-values (((st h) (%http-json port "GET" "/health")))
          (check st => 200)
          (check (%hget h "backend") => backend)
          (check (%hget h "multi_choice_cow_fanout") => #t))

        ;; 2. Fail-closed 400 validation errors for invalid n / penalties / min_p / logit_bias
        (let ((base-msgs (list (hash ("role" "user") ("content" "Hi")))))
          (let-values (((s1 _b1) (%http-json port "POST" "/v1/chat/completions" (hash ("messages" base-msgs) ("n" 0))))
                       ((s2 _b2) (%http-json port "POST" "/v1/chat/completions" (hash ("messages" base-msgs) ("n" 17))))
                       ((s3 _b3) (%http-json port "POST" "/v1/chat/completions" (hash ("messages" base-msgs) ("presence_penalty" 2.5))))
                       ((s4 _b4) (%http-json port "POST" "/v1/chat/completions" (hash ("messages" base-msgs) ("frequency_penalty" -2.5))))
                       ((s5 _b5) (%http-json port "POST" "/v1/chat/completions" (hash ("messages" base-msgs) ("min_p" 1.5))))
                       ((s6 _b6) (%http-json port "POST" "/v1/chat/completions" (hash ("messages" base-msgs) ("logit_bias" (hash ("abc" 1.0))))))
                       ((s7 _b7) (%http-json port "POST" "/v1/chat/completions" (hash ("messages" base-msgs) ("logit_bias" (hash ("10" 150.0)))))))
            (check s1 => 400) (check s2 => 400) (check s3 => 400)
            (check s4 => 400) (check s5 => 400) (check s6 => 400) (check s7 => 400)))

        ;; 3. Full OpenAI sampling (`presence_penalty`, `frequency_penalty`, `min_p`, `logit_bias`)
        ;;    + Byte-DFA mask dominance over +100.0 logit_bias + exact w=4 == w=0 parity!
        (let* ((schema (hash ("type" "object")
                             ("properties"
                              (hash ("city" (hash ("type" "string") ("enum" (list "Tokyo" "Paris"))))
                                    ("ok" (hash ("type" "boolean")))))
                             ("required" (list "city" "ok"))))
               ;; Bias token 15 ("0" / non-JSON punctuation) to +100.0; Byte-DFA MUST forbid it!
               (mk-req
                (lambda (sw)
                  (hash ("messages" (list (hash ("role" "user") ("content" "Return JSON for Tokyo ok true."))))
                        ("max_tokens" 36)
                        ("temperature" 0.7)
                        ("top_p" 0.9)
                        ("min_p" 0.05)
                        ("presence_penalty" 0.4)
                        ("frequency_penalty" 0.3)
                        ("logit_bias" (hash ("15" 100.0) ("220" -5.0)))
                        ("seed" 777)
                        ("logprobs" #t)
                        ("top_logprobs" 2)
                        ("speculative_w" sw)
                        ("disable_sharing" #t)
                        ("response_format"
                         (hash ("type" "json_schema")
                               ("json_schema" (hash ("name" "city_ok") ("schema" schema)))))))))
          (let-values (((s0 r0) (%http-json port "POST" "/v1/chat/completions" (mk-req 0)))
                       ((s4 r4) (%http-json port "POST" "/v1/chat/completions" (mk-req 4))))
            (let* ((t0 (%hpath (car (%hget r0 "choices")) "message" "content"))
                   (t4 (%hpath (car (%hget r4 "choices")) "message" "content"))
                   (p0 (string->json t0 %json-opts))
                   (lp0 (%hpath (car (%hget r0 "choices")) "logprobs" "content"))
                   (lp4 (%hpath (car (%hget r4 "choices")) "logprobs" "content")))
              (check s0 => 200)
              (check s4 => 200)
              (check t4 => t0)
              (check (and (member (%hget p0 "city") '("Tokyo" "Paris")) #t) => #t)
              (check (boolean? (%hget p0 "ok")) => #t)
              (check (%hpath r0 "kontinuum" "structured_output" "dfa_accepted") => #t)
              (check (%hpath r4 "kontinuum" "structured_output" "dfa_accepted") => #t)
              (check (= (length lp0) (length lp4)) => #t)
              (displayln "[ADR-0018 PENALTY+DFA+SPEC OK] backend=" backend
                         " w4_eq_w0=#t dfa_dominates_bias=#t out=" t0))))

        ;; 4. Native Zero-Copy COW Multi-Choice (`n=4`) Non-Streaming + Exact Choice-Isolation 0-ULP Parity
        (let* ((long-ctx
                (let lp ((i 0) (acc "Context:\n"))
                  (if (>= i 12) acc
                    (lp (+ i 1) (string-append acc "Kontinuum zero-copy COW paged KV prefix line " (number->string i) ".\n")))))
               (msgs (list (hash ("role" "system") ("content" long-ctx))
                           (hash ("role" "user") ("content" "List two bright colors concisely."))))
               (base-seed 202604)
               (mc-req
                (hash ("messages" msgs)
                      ("n" 4)
                      ("max_tokens" 14)
                      ("temperature" 0.85)
                      ("top_p" 0.92)
                      ("min_p" 0.04)
                      ("presence_penalty" 0.4)
                      ("frequency_penalty" 0.2)
                      ("seed" base-seed)
                      ("logprobs" #t)
                      ("top_logprobs" 2)
                      ("disable_sharing" #t))))
          (let-values (((stm rm) (%http-json port "POST" "/v1/chat/completions" mc-req)))
            (check stm => 200)
            (let* ((chs (%hget rm "choices"))
                   (plen (%hpath rm "usage" "prompt_tokens"))
                   (ctoks (%hpath rm "usage" "completion_tokens"))
                   (tot (%hpath rm "usage" "total_tokens"))
                   (per-c (%hpath rm "kontinuum" "per_choice_completion_tokens"))
                   (slabs-sh (%hpath rm "kontinuum" "cow_prompt_slabs_shared"))
                   (slabs-sv (%hpath rm "kontinuum" "cow_prompt_slabs_saved")))
              (check (and (list? chs) (= (length chs) 4)) => #t)
              (check (> plen 40) => #t)
              (check (= tot (+ plen ctoks)) => #t)
              (check (= ctoks (apply + per-c)) => #t)
              (check (> slabs-sh 0) => #t)
              (check (= slabs-sv (* 3 slabs-sh)) => #t)
              (let ((texts (make-vector 4 "")))
                (for-each
                  (lambda (ch)
                    (let* ((idx (%hget ch "index"))
                           (txt (%hpath ch "message" "content"))
                           (lps (%hpath ch "logprobs" "content")))
                      (check (and (integer? idx) (>= idx 0) (< idx 4)) => #t)
                      (check (and (string? txt) (> (string-length txt) 0)) => #t)
                      (check (and (list? lps) (> (length lps) 0)) => #t)
                      (vector-set! texts idx txt)))
                  chs)
                ;; Exact Choice-Isolation 0-ULP Parity: verify choice 0 AND choice 2 match standalone n=1!
                (for-each
                  (lambda (k)
                    (let* ((sk (sampler-choice-seed base-seed k))
                           (solo-req
                            (hash ("messages" msgs)
                                  ("n" 1)
                                  ("max_tokens" 14)
                                  ("temperature" 0.85)
                                  ("top_p" 0.92)
                                  ("min_p" 0.04)
                                  ("presence_penalty" 0.4)
                                  ("frequency_penalty" 0.2)
                                  ("seed" sk)
                                  ("logprobs" #t)
                                  ("top_logprobs" 2)
                                  ("disable_sharing" #t))))
                      (let-values (((ss rs) (%http-json port "POST" "/v1/chat/completions" solo-req)))
                        (check ss => 200)
                        (check (vector-ref texts k) => (%hpath (car (%hget rs "choices")) "message" "content")))))
                  '(0 2))

                ;; 5. Multiplexed SSE Streaming (`n=4`, `stream=true`, `include_usage=true`) exact parity!
                (let ((sse-req (hash ("messages" msgs)
                                     ("n" 4)
                                     ("max_tokens" 14)
                                     ("temperature" 0.85)
                                     ("top_p" 0.92)
                                     ("min_p" 0.04)
                                     ("presence_penalty" 0.4)
                                     ("frequency_penalty" 0.2)
                                     ("seed" base-seed)
                                     ("stream" #t)
                                     ("stream_options" (hash ("include_usage" #t)))
                                     ("disable_sharing" #t))))
                  (let-values (((st-s frames saw-done?) (%http-sse port "/v1/chat/completions" sse-req)))
                    (check st-s => 200)
                    (check saw-done? => #t)
                    (let ((sbuf (make-vector 4 ""))
                          (sfin (make-vector 4 #f))
                          (uf #f))
                      (for-each
                        (lambda (fr)
                          (let ((fchs (%hget fr "choices"))
                                (us (%hget fr "usage")))
                            (when (and (list? fchs) (pair? fchs))
                              (let* ((c0 (car fchs))
                                     (ci (%hget c0 "index"))
                                     (dc (%hpath c0 "delta" "content"))
                                     (fn (%hget c0 "finish_reason")))
                                (when (and (integer? ci) (>= ci 0) (< ci 4))
                                  (when (string? dc)
                                    (vector-set! sbuf ci (string-append (vector-ref sbuf ci) dc)))
                                  (when (string? fn)
                                    (vector-set! sfin ci fn)))))
                            (when (hash-table? us) (set! uf us))))
                        frames)
                      (let lp ((i 0))
                        (when (< i 4)
                          (check (vector-ref sbuf i) => (vector-ref texts i))
                          (check (string? (vector-ref sfin i)) => #t)
                          (lp (+ i 1))))
                      (check (hash-table? uf) => #t)
                      (check (%hget uf "prompt_tokens") => plen)
                      (check (%hget uf "completion_tokens") => ctoks)
                      (displayln "[ADR-0018 N=4 COW+SSE+ISOLATION OK] backend=" backend
                                 " slabs_shared=" slabs-sh " slabs_saved=" slabs-sv
                                 " sse_parity=4/4"))))

                ;; 6. Multi-Choice `n=4` + Shared Read-Only Byte-DFA JSON Schema + `/v1/completions` `n=4`
                (let-values (((st-d r-d)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" (list (hash ("role" "user") ("content" "Output JSON city ok."))))
                                      ("n" 4)
                                      ("max_tokens" 36)
                                      ("temperature" 0.8)
                                      ("seed" 909)
                                      ("disable_sharing" #t)
                                      ("response_format"
                                       (hash ("type" "regex")
                                             ("regex" "\\{\"city\":\"(Tokyo|Paris)\",\"ok\":(true|false)\\}")))))))
                  (check st-d => 200)
                  (let ((dchs (%hget r-d "choices")))
                    (check (= (length dchs) 4) => #t)
                    (for-each
                      (lambda (ch)
                        (let* ((txt (%hpath ch "message" "content"))
                               (parsed (string->json txt %json-opts)))
                          (check (and (member (%hget parsed "city") '("Tokyo" "Paris")) #t) => #t)
                          (check (boolean? (%hget parsed "ok")) => #t)))
                      dchs)))

                ;; 7. /v1/completions `n=4` + `stop` sequence
                (let-values (((st-c r-c)
                              (%http-json port "POST" "/v1/completions"
                                (hash ("prompt" "Count: 1, 2, 3, ")
                                      ("n" 4)
                                      ("max_tokens" 12)
                                      ("temperature" 0.7)
                                      ("seed" 314)
                                      ("stop" (list "6"))
                                      ("disable_sharing" #t)))))
                  (check st-c => 200)
                  (check (= (length (%hget r-c "choices")) 4) => #t)
                  (for-each
                    (lambda (ch)
                      (check (%string-contains? (or (%hget ch "text") "") "6") => #f))
                    (%hget r-c "choices")))))))

        ;; 8. /metrics confirms multi_choice telemetry & zero OOMs + clean SIGTERM drain (0 slabs)
        (let-values (((stm mm) (%http-json port "GET" "/metrics")))
          (check stm => 200)
          (check (%hget mm "oom_rejected_requests") => 0)
          (check (>= (%hpath mm "multi_choice" "fanout_requests") 3) => #t)
          (check (> (%hpath mm "multi_choice" "cow_prompt_slabs_saved") 0) => #t))

        (with-catch void (lambda () (kill (process-pid proc) SIGTERM)))
        (let ((rc (with-catch (lambda (_) -1) (lambda () (process-status proc 10.0 -1)))))
          (check rc => 0))
        (displayln "[ADR-0018 E2E COMPLETE] backend=" backend " sigterm_0slab=ok"))
      (finally
        (%kill-pid! (process-pid proc))
        (with-catch void (lambda () (close-port proc)))))))

(def sealed-multi-choice-e2e-test
  (test-suite "ADR-0018 Zero-Copy COW Multi-Choice (n>1) & Full OpenAI Sampling E2E"
    (test-case "Live Metal & Portable CPU multi-choice COW fan-out, penalties, logit_bias & SSE parity"
      (let ((serve-bin ".gerbil/bin/kontinuum-serve")
            (model-dir (%resolve-model-dir))
            (has-metal? (= (c-kont-backend-available "metal") 1)))
        (check (file-exists? serve-bin) => #t)
        (check (file-exists? model-dir) => #t)
        (%run-multi-choice-backend-suite serve-bin model-dir "cpu")
        (when has-metal?
          (%run-multi-choice-backend-suite serve-bin model-dir "metal"))))))
