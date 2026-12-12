;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Live End-to-End Verification Suite for Kontinuum's Portable
;;; POSIX C11 fan-out CPU Backend (`KONTINUUM_BACKEND=cpu`) over the Sealed 5-Route
;;; OpenAI HTTP/SSE Surface (ZERO Metal / ZERO CUDA / ZERO Python).

(import :std/test
        :std/encoding/json
        "./http-e2e-helpers.ss")

(export sealed-cpu-openai-e2e-test)

(def (%resolve-cpu-model-dir)
  (let ((candidates
          (filter string?
                  (list (getenv "KONTINUUM_CPU_MODEL_DIR" #f)
                        (getenv "KONTINUUM_MODEL_DIR" #f)
                        ".cache/models/Qwen2.5-3B-Instruct"
                        "../../kontinuum/.cache/models/Qwen2.5-3B-Instruct"))))
    (let lp ((xs candidates))
      (cond
        ((null? xs) ".cache/models/Qwen2.5-3B-Instruct")
        ((file-exists? (car xs)) (car xs))
        (else (lp (cdr xs)))))))

(def sealed-cpu-openai-e2e-test
  (test-suite "Sealed 5-Route OpenAI Live E2E on Portable POSIX C11 fan-out CPU (Pure Scheme)"
    (test-case "Live KONTINUUM_BACKEND=cpu Qwen2.5-3B Q4_0 HTTP/SSE, Sampler, Byte-DFA & Tool Calls"
      (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
             (model-dir (%resolve-cpu-model-dir))
             (port (%pick-free-port)))
        (check (file-exists? serve-bin) => #t)
        (check (file-exists? model-dir) => #t)
        (let ((proc (open-process
                      (list path: "/usr/bin/env"
                            arguments: (list (string-append "KONTINUUM_PORT=" (number->string port))
                                             (string-append "KONTINUUM_MODEL_DIR=" model-dir)
                                             "KONTINUUM_BACKEND=cpu"
                                             "KONTINUUM_DTYPE=q4_0"
                                             serve-bin "-:p4,max-heap=2G")
                            stdin-redirection: #f
                            stdout-redirection: #t
                            stderr-redirection: #t))))
          (try
            (begin
              (%wait-health port proc 40.0)

              ;; 1. GET /health confirms portable C11 fan-out CPU backend & ISA reporting
              (let-values (((st h0) (%http-json port "GET" "/health")))
                (check st => 200)
                (check (%hget h0 "status") => "ok")
                (check (%hget h0 "backend") => "cpu")
                (check (%string-contains? (or (%hget h0 "device") "") "Portable C11 fan-out CPU (") => #t)
                (check (%hget h0 "dtype") => "q4_0")
                (check (%hget h0 "structured_outputs_dfa") => #t)
                (check (%hget h0 "openai_tool_calling_dfa") => #t)
                (check (%hget h0 "streaming_tool_calls_sse") => #t)
                (displayln "[CPU E2E /health] backend=" (%hget h0 "backend")
                           " device=" (%hget h0 "device") " model=" (%hget h0 "model")))

              ;; 2. GET /v1/models & Sealed 5-route 404 check
              (let-values (((stm bm) (%http-json port "GET" "/v1/models")))
                (check stm => 200)
                (check (and (list? (%hget bm "data")) (>= (length (%hget bm "data")) 1)) => #t))
              (let-values (((st404 _b404) (%http-json port "POST" "/v1/plan/generate" (hash ("probe" #t)))))
                (check st404 => 404))

              ;; 3. Non-streaming greedy /v1/chat/completions + calibrated logprobs + top_logprobs
              (let* ((chat-msgs (list (hash ("role" "system") ("content" "Answer concisely."))
                                      (hash ("role" "user") ("content" "Name the capital of Japan in one short sentence."))))
                     (t0 (time->seconds (current-time))))
                (let-values (((st1 r1)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" chat-msgs)
                                      ("max_completion_tokens" 20)
                                      ("temperature" 0.0)
                                      ("logprobs" #t)
                                      ("top_logprobs" 3)))))
                  (let* ((dt-ms (* 1000.0 (- (time->seconds (current-time)) t0)))
                         (ch0 (car (%hget r1 "choices")))
                         (txt1 (%hpath ch0 "message" "content"))
                         (lp-list (%hpath ch0 "logprobs" "content"))
                         (ctoks (%hpath r1 "usage" "completion_tokens")))
                    (check st1 => 200)
                    (check (and (string? txt1) (> (string-length txt1) 0)) => #t)
                    (check (> (%hpath r1 "usage" "prompt_tokens") 0) => #t)
                    (check (> ctoks 0) => #t)
                    (check (and (list? lp-list) (= (length lp-list) ctoks)) => #t)
                    (for-each
                      (lambda (e)
                        (let ((lp (%hget e "logprob"))
                              (tops (%hget e "top_logprobs")))
                          (check (and (number? lp) (<= lp 0.0)) => #t)
                          (check (and (list? tops) (>= (length tops) 1) (<= (length tops) 3)) => #t)
                          (for-each
                            (lambda (te)
                              (check (and (number? (%hget te "logprob"))
                                          (<= (%hget te "logprob") 0.0))
                                     => #t))
                            tops)))
                      lp-list)
                    (displayln "[CPU E2E GREEDY+LOGPROBS] tokens=" ctoks " wall_ms=" dt-ms " text=" txt1)

                    ;; 4. Streaming SSE + stream_options.include_usage exact parity with non-stream
                    (let-values (((st-s frames saw-done?)
                                  (%http-sse port "/v1/chat/completions"
                                    (hash ("messages" chat-msgs)
                                          ("max_completion_tokens" 20)
                                          ("temperature" 0.0)
                                          ("stream" #t)
                                          ("stream_options" (hash ("include_usage" #t)))))))
                      (check st-s => 200)
                      (check saw-done? => #t)
                      (check (>= (length frames) 2) => #t)
                      (let ((stream-txt "") (usage-frame #f))
                        (for-each
                          (lambda (fr)
                            (let ((chs (%hget fr "choices"))
                                  (us (%hget fr "usage")))
                              (when (and (list? chs) (pair? chs))
                                (let ((dc (%hpath (car chs) "delta" "content")))
                                  (when (string? dc)
                                    (set! stream-txt (string-append stream-txt dc)))))
                              (when (hash-table? us)
                                (set! usage-frame us))))
                          frames)
                        (check stream-txt => txt1)
                        (check (hash-table? usage-frame) => #t)
                        (check (%hget usage-frame "completion_tokens") => ctoks)
                        (displayln "[CPU E2E SSE+INCLUDE_USAGE] frames=" (length frames)
                                   " exact_parity=True completion_tokens=" ctoks))))))

              ;; 5. Deterministic stochastic sampler (temperature + top_p + top_k + seed)
              (let ((stoch-req
                      (hash ("messages" (list (hash ("role" "user") ("content" "List three colors."))))
                            ("max_tokens" 16)
                            ("temperature" 0.8)
                            ("top_p" 0.9)
                            ("top_k" 8)
                            ("seed" 424242))))
                (let-values (((sta ra) (%http-json port "POST" "/v1/chat/completions" stoch-req))
                             ((stb rb) (%http-json port "POST" "/v1/chat/completions" stoch-req)))
                  (let ((ta (%hpath (car (%hget ra "choices")) "message" "content"))
                        (tb (%hpath (car (%hget rb "choices")) "message" "content")))
                    (check sta => 200)
                    (check stb => 200)
                    (check (and (string? ta) (> (string-length ta) 0)) => #t)
                    (check ta => tb)
                    (displayln "[CPU E2E SEEDED SAMPLER] seed=424242 exact_replay=True text=" ta))))

              ;; 6. Stop sequence enforcement
              (let-values (((st-stop r-stop)
                            (%http-json port "POST" "/v1/chat/completions"
                              (hash ("messages" (list (hash ("role" "user") ("content" "Count 1, 2, 3, 4, 5."))))
                                    ("max_tokens" 24)
                                    ("temperature" 0.0)
                                    ("stop" (list "4"))))))
                (let ((txt (%hpath (car (%hget r-stop "choices")) "message" "content")))
                  (check st-stop => 200)
                  (check (string? txt) => #t)
                  (check (%string-contains? txt "4") => #f)))

              ;; 7. Byte-DFA JSON Schema structured output on CPU
              (let-values (((st-js r-js)
                            (%http-json port "POST" "/v1/chat/completions"
                              (hash ("messages" (list (hash ("role" "user")
                                                            ("content" "Return JSON with city Tokyo and ok true."))))
                                    ("max_tokens" 48)
                                    ("response_format"
                                     (hash ("type" "json_schema")
                                           ("json_schema"
                                            (hash ("name" "cpu_city_ok")
                                                  ("schema"
                                                   (hash ("type" "object")
                                                         ("properties"
                                                          (hash ("city" (hash ("type" "string")))
                                                                ("ok" (hash ("type" "boolean")))))
                                                         ("required" (list "city" "ok"))))))))))))
                (let* ((txt (%hpath (car (%hget r-js "choices")) "message" "content"))
                       (parsed (string->json txt %json-opts))
                       (so (%hpath r-js "kontinuum" "structured_output")))
                  (check st-js => 200)
                  (check (string? (%hget parsed "city")) => #t)
                  (check (boolean? (%hget parsed "ok")) => #t)
                  (check (%hget so "dfa_accepted") => #t)
                  (displayln "[CPU E2E BYTE-DFA JSON_SCHEMA] dfa_states=" (%hget so "dfa_states")
                             " output=" txt)))

              ;; 8. Forced tool_choice + Streaming SSE delta.tool_calls zero-leak exact parity on CPU
              (let ((tools
                      (list (hash ("type" "function")
                                  ("function"
                                   (hash ("name" "get_weather")
                                         ("description" "Get current weather for a city.")
                                         ("parameters"
                                          (hash ("type" "object")
                                                ("properties"
                                                 (hash ("city" (hash ("type" "string")))
                                                       ("unit" (hash ("type" "string")
                                                                     ("enum" (list "celsius" "fahrenheit"))))))
                                                ("required" (list "city" "unit"))))))))))
                (let-values (((st-f r-f)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" (list (hash ("role" "user")
                                                              ("content" "What is the weather in Tokyo in celsius?"))))
                                      ("max_tokens" 64)
                                      ("tools" tools)
                                      ("tool_choice" (hash ("type" "function")
                                                           ("function" (hash ("name" "get_weather")))))))))
                  (let* ((ch0 (car (%hget r-f "choices")))
                         (tc0 (car (%hpath ch0 "message" "tool_calls")))
                         (fn-name (%hpath tc0 "function" "name"))
                         (fn-args (%hpath tc0 "function" "arguments"))
                         (parsed-args (string->json fn-args %json-opts)))
                    (check st-f => 200)
                    (check (%hget ch0 "finish_reason") => "tool_calls")
                    (check fn-name => "get_weather")
                    (check (string? (%hget parsed-args "city")) => #t)
                    (check (and (member (%hget parsed-args "unit") '("celsius" "fahrenheit")) #t) => #t)
                    (let-values (((st-sse frames saw-done?)
                                  (%http-sse port "/v1/chat/completions"
                                    (hash ("messages" (list (hash ("role" "user")
                                                                  ("content" "What is the weather in Tokyo in celsius?"))))
                                          ("max_tokens" 64)
                                          ("stream" #t)
                                          ("tools" tools)
                                          ("tool_choice" (hash ("type" "function")
                                                               ("function" (hash ("name" "get_weather")))))))))
                      (check st-sse => 200)
                      (check saw-done? => #t)
                      (let ((s-name #f) (s-args "") (arg-chunks 0) (fin #f))
                        (for-each
                          (lambda (fr)
                            (let* ((c (car (%hget fr "choices")))
                                   (d (%hget c "delta"))
                                   (tcs (%hget d "tool_calls")))
                              (check (string? (%hget d "content")) => #f)
                              (when (list? tcs)
                                (for-each
                                  (lambda (td)
                                    (let ((nm (%hpath td "function" "name"))
                                          (ag (%hpath td "function" "arguments")))
                                      (when (and (string? nm) (> (string-length nm) 0))
                                        (set! s-name nm))
                                      (when (and (string? ag) (> (string-length ag) 0))
                                        (set! s-args (string-append s-args ag))
                                        (set! arg-chunks (+ arg-chunks 1)))))
                                  tcs))
                              (when (string? (%hget c "finish_reason"))
                                (set! fin (%hget c "finish_reason")))))
                          frames)
                        (check fin => "tool_calls")
                        (check (>= arg-chunks 2) => #t)
                        (check s-name => fn-name)
                        (check s-args => fn-args)
                        (displayln "[CPU E2E SSE DELTA.TOOL_CALLS] frames=" (length frames)
                                   " arg_chunks=" arg-chunks " exact_parity=True zero_leak=True"))))))

              ;; 9. ADR-0013 Stage 2 Unified Speculative Co-Execution Parity (`speculative_w=4 == speculative_w=0`)
              ;; 9a. Stage 2A: Speculative + OpenAI `stop` sequence exact parity & zero leak
              (let* ((stop-msgs (list (hash ("role" "user") ("content" "Count 1, 2, 3, 4, 5.")))))
                (let-values (((s0 r0)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" stop-msgs) ("max_tokens" 24) ("temperature" 0.0)
                                      ("stop" (list "4")) ("speculative_w" 0))))
                             ((s4 r4)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" stop-msgs) ("max_tokens" 24) ("temperature" 0.0)
                                      ("stop" (list "4")) ("speculative_w" 4)))))
                  (let ((t0 (%hpath (car (%hget r0 "choices")) "message" "content"))
                        (t4 (%hpath (car (%hget r4 "choices")) "message" "content")))
                    (check s0 => 200)
                    (check s4 => 200)
                    (check t4 => t0)
                    (check (%string-contains? t4 "4") => #f)
                    (check (> (%hpath r4 "kontinuum" "speculative" "verify_passes") 0) => #t)
                    (displayln "[CPU E2E STAGE-2A SPEC+STOP] exact_parity=True verify_passes="
                               (%hpath r4 "kontinuum" "speculative" "verify_passes") " text=" t4))))

              ;; 9b. Stage 2B: Speculative + Byte-DFA JSON Schema exact parity
              (let ((dfa-rf
                      (hash ("type" "json_schema")
                            ("json_schema"
                             (hash ("name" "cpu_stage2_dfa")
                                   ("schema"
                                    (hash ("type" "object")
                                          ("properties"
                                           (hash ("city" (hash ("type" "string")))
                                                 ("ok" (hash ("type" "boolean")))))
                                          ("required" (list "city" "ok"))))))))
                    (dfa-msgs (list (hash ("role" "user")
                                          ("content" "Return JSON with city Tokyo and ok true.")))))
                (let-values (((s0 r0)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" dfa-msgs) ("max_tokens" 48)
                                      ("response_format" dfa-rf) ("speculative_w" 0))))
                             ((s4 r4)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" dfa-msgs) ("max_tokens" 48)
                                      ("response_format" dfa-rf) ("speculative_w" 4)))))
                  (let ((t0 (%hpath (car (%hget r0 "choices")) "message" "content"))
                        (t4 (%hpath (car (%hget r4 "choices")) "message" "content")))
                    (check s0 => 200)
                    (check s4 => 200)
                    (check t4 => t0)
                    (check (%hpath r4 "kontinuum" "structured_output" "dfa_accepted") => #t)
                    (check (> (%hpath r4 "kontinuum" "speculative" "verify_passes") 0) => #t)
                    (displayln "[CPU E2E STAGE-2B SPEC+DFA] exact_parity=True verify_passes="
                               (%hpath r4 "kontinuum" "speculative" "verify_passes")))))

              ;; 9c. Stage 2C: Speculative + Seeded Stochastic + Repetition Penalty + Calibrated Logprobs exact parity
              (let ((s2c-msgs (list (hash ("role" "user") ("content" "List three colors.")))))
                (let-values (((s0 r0)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" s2c-msgs) ("max_tokens" 16)
                                      ("temperature" 0.8) ("top_p" 0.9) ("top_k" 8)
                                      ("repetition_penalty" 1.15) ("seed" 424242)
                                      ("logprobs" #t) ("top_logprobs" 3) ("speculative_w" 0))))
                             ((s4 r4)
                              (%http-json port "POST" "/v1/chat/completions"
                                (hash ("messages" s2c-msgs) ("max_tokens" 16)
                                      ("temperature" 0.8) ("top_p" 0.9) ("top_k" 8)
                                      ("repetition_penalty" 1.15) ("seed" 424242)
                                      ("logprobs" #t) ("top_logprobs" 3) ("speculative_w" 4)))))
                  (let* ((c0 (car (%hget r0 "choices")))
                         (c4 (car (%hget r4 "choices")))
                         (t0 (%hpath c0 "message" "content"))
                         (t4 (%hpath c4 "message" "content"))
                         (lp0 (%hpath c0 "logprobs" "content"))
                         (lp4 (%hpath c4 "logprobs" "content")))
                    (check s0 => 200)
                    (check s4 => 200)
                    (check t4 => t0)
                    (check (length lp4) => (length lp0))
                    (for-each
                      (lambda (e0 e4)
                        (check (%hget e4 "token") => (%hget e0 "token"))
                        (check (< (abs (- (%hget e4 "logprob") (%hget e0 "logprob"))) 1e-12) => #t))
                      lp0 lp4)
                    (check (> (%hpath r4 "kontinuum" "speculative" "verify_passes") 0) => #t)
                    (displayln "[CPU E2E STAGE-2C SPEC+STOCH+LOGPROBS] exact_parity=True tokens="
                               (length lp4) " verify_passes=" (%hpath r4 "kontinuum" "speculative" "verify_passes")))))

              ;; 10. GET /metrics confirms Phase P/Q DRAM slab pool & COW dedup enabled on CPU backend
              (let-values (((stm mm) (%http-json port "GET" "/metrics")))
                (check stm => 200)
                (check (> (%hget mm "arena_blocks_capacity") 0) => #t)
                (check (%hpath mm "kv_tiering" "dram_pool_enabled") => #t)
                (check (%hpath mm "kv_tiering" "dram_cow_dedup_enabled") => #t)))
            (finally
              (%kill-pid! (process-pid proc))
              (with-catch void (lambda () (close-port proc))))))))))
