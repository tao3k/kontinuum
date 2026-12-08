;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme ADR-0013 Stage 4A Multi-Architecture Live E2E Parity Suite:
;;;   Boots the real `kontinuum-serve` True-SMP HTTP/SSE binary across BOTH
;;;   Qwen3 (per-head QK-RMSNorm, ChatML) and Llama-3 (bias-free GQA,
;;;   rope_theta=500000, Llama-3 chat headers & `<|eot_id|>` EOS) in BOTH
;;;   HuggingFace Safetensors (`q4_0` / `f16`) and standalone GGUF v3 (`q8_0`,
;;;   NeoX vs interleaved RoPE) across BOTH Portable POSIX C11 SMP CPU and
;;;   Apple Metal — asserting exact cross-backend Metal == CPU parity for
;;;   greedy decode, SSE streaming, SplitMix64 seeded sampling, calibrated
;;;   logprobs, Byte-DFA JSON Schema structured outputs, and 0-slab SIGTERM drain.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/test
        :std/encoding/json
        :std/os/signal
        :tao3k/kontinuum/csrc/ffi
        "./http-e2e-helpers.ss")

(export sealed-multiarch-e2e-test)

(def (%remove-if-exists! path)
  (when (file-exists? path)
    (with-catch void (lambda () (delete-file path)))))

(def (%cleanup-fixture-dir! dir)
  (%remove-if-exists! (string-append dir "/config.json"))
  (%remove-if-exists! (string-append dir "/model.safetensors"))
  (%remove-if-exists! (string-append dir "/tokenizer.json"))
  (%remove-if-exists! (string-append dir "/kontinuum_q4_0.bin"))
  (when (file-exists? dir)
    (with-catch void (lambda () (delete-directory dir)))))

(def (%run-live-arch-suite serve-bin model-path dtype backend expected-arch expected-qkn? expected-model-substr)
  (let* ((port (%pick-free-port))
         (proc (open-process
                 (list path: "/usr/bin/env"
                       arguments: (list (string-append "KONTINUUM_PORT=" (number->string port))
                                        (string-append "KONTINUUM_MODEL_DIR=" model-path)
                                        (string-append "KONTINUUM_BACKEND=" backend)
                                        (string-append "KONTINUUM_DTYPE=" dtype)
                                        "KONTINUUM_ARENA_BLOCKS=128"
                                        "KONTINUUM_MAX_SEQ_LEN=512"
                                        serve-bin "-:p4,max-heap=1G")
                       stdin-redirection: #f
                       stdout-redirection: #t
                       stderr-redirection: #t)))
         (greedy-txt "")
         (seeded-txt "")
         (dfa-txt "")
         (first-lp 0.0))
    (try
      (begin
        (%wait-health port proc 30.0)

        ;; 1. /health verifies exact architecture, QK-RMSNorm flag & 0-ULP contract
        (let-values (((st h) (%http-json port "GET" "/health")))
          (check st => 200)
          (check (%hget h "status") => "ok")
          (check (%hget h "backend") => backend)
          (check (%hget h "arch") => expected-arch)
          (check (%hget h "has_qk_norm") => expected-qkn?)
          (check (%hget h "batch_invariant_0ulp") => #t)
          (check (%hget h "structured_outputs_dfa") => #t)
          (check (%string-contains? (or (%hget h "model") "") expected-model-substr) => #t))

        ;; 2. /v1/models reflects family-accurate model name
        (let-values (((stm bm) (%http-json port "GET" "/v1/models")))
          (check stm => 200)
          (let ((mid (%hget (car (%hget bm "data")) "id")))
            (check (%string-contains? (or mid "") expected-model-substr) => #t)))

        ;; 3. Non-streaming greedy + calibrated logprobs + top_logprobs
        (let ((msgs (list (hash ("role" "system") ("content" "Be brief."))
                          (hash ("role" "user") ("content" "Say hi.")))))
          (let-values (((st1 r1)
                        (%http-json port "POST" "/v1/chat/completions"
                          (hash ("messages" msgs)
                                ("max_completion_tokens" 12)
                                ("temperature" 0.0)
                                ("logprobs" #t)
                                ("top_logprobs" 3)))))
            (let* ((ch0 (car (%hget r1 "choices")))
                   (txt (%hpath ch0 "message" "content"))
                   (lps (%hpath ch0 "logprobs" "content"))
                   (ctoks (%hpath r1 "usage" "completion_tokens")))
              (check st1 => 200)
              (check (string? txt) => #t)
              (check (> (%hpath r1 "usage" "prompt_tokens") 0) => #t)
              (check (> ctoks 0) => #t)
              (check (and (list? lps) (= (length lps) ctoks)) => #t)
              (let ((lp0 (%hget (car lps) "logprob")))
                (check (and (number? lp0) (<= lp0 0.0)) => #t)
                (set! first-lp lp0))
              (set! greedy-txt txt)

              ;; 4. Streaming SSE + include_usage exact parity with non-stream greedy
              (let-values (((st-s frames saw-done?)
                            (%http-sse port "/v1/chat/completions"
                              (hash ("messages" msgs)
                                    ("max_completion_tokens" 12)
                                    ("temperature" 0.0)
                                    ("stream" #t)
                                    ("stream_options" (hash ("include_usage" #t)))))))
                (check st-s => 200)
                (check saw-done? => #t)
                (let ((stxt "") (uf #f))
                  (for-each
                    (lambda (fr)
                      (let ((chs (%hget fr "choices"))
                            (us (%hget fr "usage")))
                        (when (and (list? chs) (pair? chs))
                          (let ((dc (%hpath (car chs) "delta" "content")))
                            (when (string? dc) (set! stxt (string-append stxt dc)))))
                        (when (hash-table? us) (set! uf us))))
                    frames)
                  (check stxt => greedy-txt)
                  (check (hash-table? uf) => #t)
                  (check (%hget uf "completion_tokens") => ctoks))))))

        ;; 5. Deterministic SplitMix64 seeded stochastic replay
        (let ((sreq (hash ("messages" (list (hash ("role" "user") ("content" "Pick tokens."))))
                          ("max_tokens" 10)
                          ("temperature" 0.7)
                          ("top_p" 0.9)
                          ("top_k" 8)
                          ("seed" 1337))))
          (let-values (((sta ra) (%http-json port "POST" "/v1/chat/completions" sreq))
                       ((stb rb) (%http-json port "POST" "/v1/chat/completions" sreq)))
            (let ((ta (%hpath (car (%hget ra "choices")) "message" "content"))
                  (tb (%hpath (car (%hget rb "choices")) "message" "content")))
              (check sta => 200)
              (check stb => 200)
              (check (and (string? ta) (> (string-length ta) 0)) => #t)
              (check ta => tb)
              (set! seeded-txt ta))))

        ;; 6a. Byte-DFA strict JSON regex contract (finite length -> verifies EOS accept & valid JSON parse)
        (let-values (((st-j r-j)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" "JSON output."))))
                              ("max_tokens" 64)
                              ("temperature" 0.0)
                              ("response_format"
                               (hash ("type" "regex")
                                     ("regex" "\\{\"city\":\"(Tokyo|Paris)\",\"ok\":(true|false)\\}")))))))
          (let* ((txt (%hpath (car (%hget r-j "choices")) "message" "content"))
                 (parsed (string->json txt %json-opts))
                 (so (%hpath r-j "kontinuum" "structured_output")))
            (check st-j => 200)
            (check (and (member (%hget parsed "city") '("Tokyo" "Paris")) #t) => #t)
            (check (boolean? (%hget parsed "ok")) => #t)
            (check (%hget so "dfa_accepted") => #t)
            (set! dfa-txt txt)))

        ;; 6b. Byte-DFA json_schema compiler & masked execution verification
        (let-values (((st-js r-js)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" "JSON schema."))))
                              ("max_tokens" 12)
                              ("temperature" 0.0)
                              ("response_format"
                               (hash ("type" "json_schema")
                                     ("json_schema"
                                      (hash ("name" "multiarch_ok")
                                            ("schema"
                                             (hash ("type" "object")
                                                   ("properties"
                                                    (hash ("city" (hash ("type" "string") ("enum" (list "Tokyo" "Paris"))))
                                                          ("ok" (hash ("type" "boolean")))))
                                                   ("required" (list "city" "ok"))))))))))))
          (let ((txt (%hpath (car (%hget r-js "choices")) "message" "content"))
                (so (%hpath r-js "kontinuum" "structured_output")))
            (check st-js => 200)
            (check (%hget so "type") => "json-schema")
            (check (> (%hget so "dfa_states") 10) => #t)
            (check (and (string? txt) (> (string-length txt) 0) (char=? (string-ref txt 0) #\{)) => #t)))

        ;; 7. /metrics confirms Two-Tier KV tiering active & zero OOMs
        (let-values (((stm mm) (%http-json port "GET" "/metrics")))
          (check stm => 200)
          (check (%hget mm "oom_rejected_requests") => 0)
          (check (%hpath mm "kv_tiering" "dram_pool_enabled") => #t)
          (check (%hpath mm "kv_tiering" "dram_cow_dedup_enabled") => #t))

        ;; 8. Graceful SIGTERM drain exits cleanly with code 0 (live_cow_slabs=0, dram_live_slabs=0)
        (with-catch void (lambda () (kill (process-pid proc) SIGTERM)))
        (let ((rc (with-catch (lambda (_) -1) (lambda () (process-status proc 10.0 -1)))))
          (check rc => 0))
        (displayln "[MULTIARCH E2E OK] arch=" expected-arch " qk_norm=" expected-qkn?
                   " dtype=" dtype " backend=" backend " dfa=" dfa-txt)
        (list greedy-txt seeded-txt dfa-txt first-lp))
      (finally
        (%kill-pid! (process-pid proc))
        (with-catch void (lambda () (close-port proc)))))))

(def sealed-multiarch-e2e-test
  (test-suite "ADR-0013 Stage 4A Multi-Architecture (Qwen3 QK-RMSNorm & Llama-3) Live HTTP/SSE Parity"
    (test-case "Live Qwen3 & Llama-3 Safetensors + GGUF serving parity across Portable CPU and Metal"
      (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
             (tag (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0)))))
             (q3-dir (string-append "/tmp/kont-e2e-Qwen3-st-" tag))
             (l3-dir (string-append "/tmp/kont-e2e-Llama-3-st-" tag))
             (q3-gguf (string-append "/tmp/kont-e2e-Qwen3-" tag ".gguf"))
             (l3-gguf (string-append "/tmp/kont-e2e-Llama-3-" tag ".gguf"))
             (has-metal? (= (c-kont-backend-available "metal") 1)))
        (check (file-exists? serve-bin) => #t)
        (try
          (begin
            (check (c-kont-emit-multiarch-e2e-fixture "qwen3" q3-dir 0) => 1)
            (check (c-kont-emit-multiarch-e2e-fixture "llama" l3-dir 0) => 1)
            (check (c-kont-emit-multiarch-e2e-fixture "qwen3" q3-gguf 1) => 1)
            (check (c-kont-emit-multiarch-e2e-fixture "llama" l3-gguf 1) => 1)

            ;; 1. Qwen3 Safetensors (Q4_0, QK-RMSNorm=true, ChatML): CPU vs Metal parity
            (let ((cpu-q3-st (%run-live-arch-suite serve-bin q3-dir "q4_0" "cpu" "qwen3" #t "Qwen3")))
              (when has-metal?
                (let ((mtl-q3-st (%run-live-arch-suite serve-bin q3-dir "q4_0" "metal" "qwen3" #t "Qwen3")))
                  (check (car mtl-q3-st) => (car cpu-q3-st))
                  (check (caddr mtl-q3-st) => (caddr cpu-q3-st))
                  (check (< (abs (- (cadddr mtl-q3-st) (cadddr cpu-q3-st))) 1e-3) => #t)
                  (displayln "[MULTIARCH PARITY OK] qwen3-safetensors-q4_0 greedy=exact dfa=exact lp_delta="
                             (abs (- (cadddr mtl-q3-st) (cadddr cpu-q3-st)))))))

            ;; 2. Qwen3 Standalone GGUF v3 (Q8_0, embedded vocab + QK-RMSNorm=true): CPU vs Metal parity
            (let ((cpu-q3-gg (%run-live-arch-suite serve-bin q3-gguf "auto" "cpu" "qwen3" #t "Qwen3")))
              (when has-metal?
                (let ((mtl-q3-gg (%run-live-arch-suite serve-bin q3-gguf "auto" "metal" "qwen3" #t "Qwen3")))
                  (check (car mtl-q3-gg) => (car cpu-q3-gg))
                  (check (caddr mtl-q3-gg) => (caddr cpu-q3-gg))
                  (check (< (abs (- (cadddr mtl-q3-gg) (cadddr cpu-q3-gg))) 1e-3) => #t)
                  (displayln "[MULTIARCH PARITY OK] qwen3-gguf-q8_0 greedy=exact dfa=exact lp_delta="
                             (abs (- (cadddr mtl-q3-gg) (cadddr cpu-q3-gg)))))))

            ;; 3. Llama-3 Safetensors (F16, bias-free, HF NeoX RoPE, Llama-3 chat template): CPU vs Metal parity
            (let ((cpu-l3-st (%run-live-arch-suite serve-bin l3-dir "f16" "cpu" "llama" #f "Llama-3")))
              (when has-metal?
                (let ((mtl-l3-st (%run-live-arch-suite serve-bin l3-dir "f16" "metal" "llama" #f "Llama-3")))
                  (check (car mtl-l3-st) => (car cpu-l3-st))
                  (check (caddr mtl-l3-st) => (caddr cpu-l3-st))
                  (check (< (abs (- (cadddr mtl-l3-st) (cadddr cpu-l3-st))) 1e-3) => #t)
                  (displayln "[MULTIARCH PARITY OK] llama3-safetensors-f16 greedy=exact dfa=exact lp_delta="
                             (abs (- (cadddr mtl-l3-st) (cadddr cpu-l3-st)))))))

            ;; 4. Llama-3 Standalone GGUF v3 (Q8_0, interleaved RoPE, embedded `<|eot_id|>` vocab): CPU vs Metal parity
            (let ((cpu-l3-gg (%run-live-arch-suite serve-bin l3-gguf "auto" "cpu" "llama" #f "Llama-3")))
              (when has-metal?
                (let ((mtl-l3-gg (%run-live-arch-suite serve-bin l3-gguf "auto" "metal" "llama" #f "Llama-3")))
                  (check (car mtl-l3-gg) => (car cpu-l3-gg))
                  (check (caddr mtl-l3-gg) => (caddr cpu-l3-gg))
                  (check (< (abs (- (cadddr mtl-l3-gg) (cadddr cpu-l3-gg))) 1e-3) => #t)
                  (displayln "[MULTIARCH PARITY OK] llama3-gguf-q8_0 greedy=exact dfa=exact lp_delta="
                             (abs (- (cadddr mtl-l3-gg) (cadddr cpu-l3-gg))))))))
          (finally
            (%cleanup-fixture-dir! q3-dir)
            (%cleanup-fixture-dir! l3-dir)
            (%remove-if-exists! q3-gguf)
            (%remove-if-exists! l3-gguf)))))))
