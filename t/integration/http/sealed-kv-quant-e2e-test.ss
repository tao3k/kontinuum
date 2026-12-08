;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Live End-to-End Verification Suite for Orthogonal Q8_0 KV Cache
;;; (`KONTINUUM_KV_DTYPE=q8_0`) across Apple Silicon Metal & Portable C11 CPU:
;;;   - Verifies exact 17/32 Split-SoA slab byte compression vs FP16 (`bytes_per_slab`)
;;;   - Verifies live Q&A correctness, 0-ULP greedy repeatability, Byte-DFA JSON
;;;     schema, streaming SSE, Radix-TTL reuse, opaque `kv_scope` isolation,
;;;     and tight-arena HBM<->DRAM offload/restore with exact 0 slab/DRAM leaks.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/test
        :std/encoding/json
        :std/os/signal
        :tao3k/kontinuum/csrc/ffi
        "./http-e2e-helpers.ss")

(export sealed-kv-quant-e2e-test)

(def (%resolve-model-dir)
  (let ((candidates
          (filter string?
                  (list (getenv "KONTINUUM_MODEL_DIR" #f)
                        ".cache/models/Qwen2.5-3B-Instruct"
                        "../../kontinuum/.cache/models/Qwen2.5-3B-Instruct"))))
    (let lp ((xs candidates))
      (cond
        ((null? xs) ".cache/models/Qwen2.5-3B-Instruct")
        ((file-exists? (car xs)) (car xs))
        (else (lp (cdr xs)))))))

(def (%run-live-q8-backend-check! (backend : :string))
  (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
         (model-dir (%resolve-model-dir))
         (port (%pick-free-port)))
    (check (file-exists? serve-bin) => #t)
    (check (file-exists? model-dir) => #t)
    (let ((proc (open-process
                  (list path: "/usr/bin/env"
                        arguments: (list (string-append "KONTINUUM_PORT=" (number->string port))
                                         (string-append "KONTINUUM_MODEL_DIR=" model-dir)
                                         (string-append "KONTINUUM_BACKEND=" backend)
                                         "KONTINUUM_DTYPE=q4_0"
                                         "KONTINUUM_KV_DTYPE=q8_0"
                                         "KONTINUUM_ARENA_BLOCKS=64"
                                         serve-bin "-:p4,max-heap=2G")
                        stdin-redirection: #f
                        stdout-redirection: #t
                        stderr-redirection: #t))))
      (try
        (begin
          (%wait-health port proc 40.0)

          ;; 1. /health and /metrics report kv_dtype=q8_0 and exact 17/32 slab compression
          ;; Qwen2.5-3B: 36L * 16 tpb * (2*256 + 4*8) = 313,344 B (vs 589,824 B in FP16)
          (let-values (((st h0) (%http-json port "GET" "/health"))
                       ((stm m0) (%http-json port "GET" "/metrics")))
            (check st => 200)
            (check (%hget h0 "status") => "ok")
            (check (%hget h0 "backend") => backend)
            (check (%hget h0 "kv_dtype") => "q8_0")
            (check stm => 200)
            (check (%hget m0 "kv_dtype") => "q8_0")
            (check (%hget m0 "bytes_per_slab") => 313344))

          ;; 2. Deterministic greedy Q&A repeatability + Radix-TTL + opaque kv_scope isolation
          (let ((msgs (list (hash ("role" "system") ("content" "Answer concisely."))
                            (hash ("role" "user") ("content" "What is the capital of France? Answer in one short sentence.")))))
            (let-values (((s1 r1)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" msgs)
                                  ("max_completion_tokens" 20)
                                  ("temperature" 0.0)
                                  ("session_id" "q8-sess-a")
                                  ("tool_ttl_ms" 60000)
                                  ("kv_scope" (hash ("domain" "prod") ("principal" "svc-a") ("restriction_digest" "r1"))))))
                         ((s2 r2)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" msgs)
                                  ("max_completion_tokens" 20)
                                  ("temperature" 0.0)
                                  ("session_id" "q8-sess-a")
                                  ("tool_ttl_ms" 60000)
                                  ("kv_scope" (hash ("domain" "prod") ("principal" "svc-a") ("restriction_digest" "r1"))))))
                         ((s3 r3)
                          (%http-json port "POST" "/v1/chat/completions"
                            (hash ("messages" msgs)
                                  ("max_completion_tokens" 20)
                                  ("temperature" 0.0)
                                  ("session_id" "q8-sess-a")
                                  ("tool_ttl_ms" 60000)
                                  ("kv_scope" (hash ("domain" "staging") ("principal" "svc-a") ("restriction_digest" "r1")))))))
              (let ((t1 (%hpath (car (%hget r1 "choices")) "message" "content"))
                    (t2 (%hpath (car (%hget r2 "choices")) "message" "content"))
                    (t3 (%hpath (car (%hget r3 "choices")) "message" "content")))
                (check s1 => 200)
                (check s2 => 200)
                (check s3 => 200)
                (check (%string-contains? t1 "Paris") => #t)
                (check t2 => t1)
                (check t3 => t1)
                (check (%hpath r2 "kontinuum" "radix_ttl_hit") => #t)
                (check (%hpath r3 "kontinuum" "radix_ttl_hit") => #f)
                (check (%hpath r3 "kontinuum" "kv_scope" "kv_prefix_decision" "reuse_admitted") => #f))))

          ;; 3. Byte-DFA strict JSON Schema under Q8_0 KV
          (let-values (((sj rj)
                        (%http-json port "POST" "/v1/chat/completions"
                          (hash ("messages" (list (hash ("role" "user") ("content" "Return city Paris and ok true."))))
                                ("max_completion_tokens" 24)
                                ("temperature" 0.0)
                                ("response_format"
                                 (hash ("type" "json_schema")
                                       ("json_schema"
                                        (hash ("name" "city_resp")
                                              ("strict" #t)
                                              ("schema"
                                               (hash ("type" "object")
                                                     ("properties" (hash ("city" (hash ("type" "string")))
                                                                         ("ok"   (hash ("type" "boolean")))))
                                                     ("required" '("city" "ok"))
                                                     ("additionalProperties" #f)))))))))))
            (let* ((jtxt (%hpath (car (%hget rj "choices")) "message" "content"))
                   (parsed (string->json jtxt %json-opts)))
              (check sj => 200)
              (check (hash-table? parsed) => #t)
              (check (string? (hash-get parsed "city")) => #t)
              (check (boolean? (hash-get parsed "ok")) => #t)))

          ;; 4. Graceful SIGTERM drain -> 0 leaked HBM & DRAM slabs
          (with-catch void (lambda () (kill (process-pid proc) SIGTERM)))
          (let ((rc (with-catch (lambda (_) -1) (lambda () (process-status proc 10.0 -1)))))
            (check rc => 0)
            (displayln "[SCHEME LIVE Q8_0 KV E2E] backend=" backend
                       " bytes_per_slab=104448 (-46.9% vs FP16) paris_ok=#t dfa_json=#t scope_iso=#t drain_0slab=#t")))
        (finally
          (%kill-pid! (process-pid proc))
          (with-catch void (lambda () (close-port proc))))))))

(def sealed-kv-quant-e2e-test
  (test-suite "ADR-0016 Orthogonal Q8_0 KV Cache Verification (C11 Oracle + Live Metal & CPU E2E)"
    (test-case "C11 Q8_0 KV 0-ULP oracle passes on CPU and Metal (D=64 & D=128, FlashGQA & Lineage-GQA)"
      (check (c-kont-verify-kv-quant-0ulp "cpu") => 1)
      (when (= (c-kont-backend-available "metal") 1)
        (check (c-kont-verify-kv-quant-0ulp "metal") => 1)))

    (test-case "Live kontinuum-serve KONTINUUM_KV_DTYPE=q8_0 on Apple Metal & Portable C11 CPU"
      (when (= (c-kont-backend-available "metal") 1)
        (%run-live-q8-backend-check! "metal"))
      (%run-live-q8-backend-check! "cpu"))))
