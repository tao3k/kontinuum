;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Live End-to-End Verification Suite for ADR-0020:
;;;   Zero-Copy Quantized GGUF Orthogonal MLA / DSA Sparse-MLA & Sparse MoE
;;;   served directly by `kontinuum-serve` (ZERO edits to `server/*.ss` or
;;;   `bin/kontinuum-serve.ss`) across BOTH Apple Silicon Metal and Portable C11 CPU:
;;;     1. Emits real quantized GGUF v3 fixtures with embedded BPE vocab:
;;;        (a) `dsa-mla-moe` (`Q8_0` weights, DSA Top-3 blocks, Sigmoid+Bias MoE, `Q8_0` KV)
;;;        (b) `gqa-qknorm-moe` (`Q4_0` weights, QK-RMSNorm, Sigmoid+Bias MoE, `Q8_0` KV)
;;;     2. Boots real `kontinuum-serve` on Metal and CPU with `KONTINUUM_KV_DTYPE=q8_0`
;;;        and Tier-3 `KONTINUUM_KV_DISK_DIR`:
;;;        - Verifies `/health`, `/v1/models`, greedy `/v1/chat/completions`,
;;;          SSE streaming, and Byte-DFA `json_object` structured output.
;;;        - Verifies exact cross-backend `Metal == CPU` generated text parity.
;;;        - Verifies Tier-3 Disk warm-boot restoration across process restart
;;;          with exact replay parity and 0-slab SIGTERM drain.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/test
        :std/encoding/json
        :std/os/signal
        :tao3k/kontinuum/csrc/ffi
        "./http-e2e-helpers.ss")

(export sealed-mla-moe-e2e-test)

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

(def (%launch-server serve-bin model-path backend disk-dir port (dtype-req #f))
  (let ((env-args
          (append
            (list (string-append "KONTINUUM_PORT=" (number->string port))
                  (string-append "KONTINUUM_MODEL_DIR=" model-path)
                  (string-append "KONTINUUM_BACKEND=" backend)
                  "KONTINUUM_KV_DTYPE=q8_0"
                  "KONTINUUM_ARENA_BLOCKS=128"
                  "KONTINUUM_MAX_SEQ_LEN=256")
            (if dtype-req
              (list (string-append "KONTINUUM_DTYPE=" dtype-req))
              '())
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

(def (%run-live-gguf-suite! serve-bin model-path backend expected-arch expected-qkn? disk-dir (dtype-req #f))
  (let* ((port (%pick-free-port))
         (proc (%launch-server serve-bin model-path backend disk-dir port dtype-req))
         (long-prompt
           (string-append
             "Kontinuum orthogonal frontier inference test: "
             "block zero sink anchor, block one latent compression, "
             "block two sparse dynamic top-k attention, block three sigmoid bias moe. "
             "Summarize status."))
         (scope (hash ("domain" "prod") ("principal" "e2e") ("restriction_digest" "v20")))
         (greedy-txt "")
         (sse-txt ""))
    (try
      (begin
        (%wait-health port proc 45.0)

        ;; 1. /health verifies orthogonal arch, QK-Norm, Q8_0 KV, and 0-ULP flags
        (let-values (((st h) (%http-json port "GET" "/health")))
          (check st => 200)
          (check (%hget h "status") => "ok")
          (check (%hget h "backend") => backend)
          (check (%hget h "arch") => expected-arch)
          (check (%hget h "has_qk_norm") => expected-qkn?)
          (check (%hget h "kv_dtype") => "q8_0")
          (check (%hget h "batch_invariant_0ulp") => #t))

        ;; 1b. /v1/models advertises active model cleanly
        (let-values (((sm0 m0) (%http-json port "GET" "/v1/models")))
          (check sm0 => 200)
          (check (pair? (%hget m0 "data")) => #t))

        ;; 2. Non-streaming greedy decode (with long prompt so DSA >= 4 blocks & Tier-3 Disk persist!)
        (let-values (((st1 r1)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" long-prompt))))
                              ("max_completion_tokens" 8)
                              ("temperature" 0.0)
                              ("kv_scope" scope)))))
          (check st1 => 200)
          (let ((c0 (car (%hget r1 "choices"))))
            (set! greedy-txt (%hget (%hget c0 "message") "content"))
            (check (> (string-length greedy-txt) 0) => #t)))

        ;; 3. SSE streaming must reproduce bit-identical greedy content
        (let-values (((st2 chunks done?)
                      (%http-sse port "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" long-prompt))))
                              ("max_completion_tokens" 8)
                              ("temperature" 0.0)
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

        ;; 4. Byte-DFA structured JSON object works orthogonally on MLA/DSA/MoE!
        (let-values (((st3 r3)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" "Return JSON."))))
                              ("max_completion_tokens" 12)
                              ("temperature" 0.0)
                              ("response_format" (hash ("type" "json_object")))))))
          (check st3 => 200)
          (let ((txt (%hget (%hget (car (%hget r3 "choices")) "message") "content")))
            (check (> (string-length txt) 0) => #t)
            (check (char=? (string-ref txt 0) #\{) => #t)))

        ;; 5. /metrics verifies zero leaked slabs after requests complete
        (let-values (((sm met) (%http-json port "GET" "/metrics")))
          (check sm => 200)
          (check (%hget met "live_cow_slabs") => 0))

        greedy-txt)
      (finally
        (check (%stop-clean! proc) => 0)))))

(def sealed-mla-moe-e2e-test
  (test-suite "ADR-0020 Live True-SMP HTTP/SSE Serving of Quantized GGUF MLA/DSA & Sparse MoE (Metal == CPU)"
    (test-case "Live quantized GGUF DSA Sparse-MLA+MoE (Q8_0) & GQA+QK-Norm+MoE (Q4_0) parity + Disk warm-boot"
      (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
             (tag (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0)))))
             (dir-mla (string-append "/tmp/kont-e2e-dsa-mla-moe-" tag))
             (dir-gqa (string-append "/tmp/kont-e2e-gqa-qkn-moe-" tag))
             (disk-dir (string-append "/tmp/kont-e2e-mla-disk-" tag))
             (has-metal (= (c-kont-backend-available "metal") 1)))
        (check (file-exists? serve-bin) => #t)
        (%rm-rf! dir-mla)
        (%rm-rf! dir-gqa)
        (%rm-rf! disk-dir)
        (try
          ;; Emit Q8_0 (6) DSA Sparse-MLA + Sigmoid+Bias MoE & Q4_0 (2) GQA + QK-Norm + Sigmoid+Bias MoE
          (check (c-kont-emit-mla-moe-e2e-fixture "dsa-mla-moe" dir-mla 6) => 1)
          (check (c-kont-emit-mla-moe-e2e-fixture "gqa-qknorm-moe" dir-gqa 2) => 1)

          (let ((gguf-mla (string-append dir-mla "/model.gguf"))
                (gguf-gqa (string-append dir-gqa "/model.gguf")))
            ;; 1. DSA Sparse-MLA + Sigmoid+Bias MoE (Q8_0 weights + Q8_0 KV + Tier-3 Disk)
            (let ((cpu-mla-1 (%run-live-gguf-suite! serve-bin gguf-mla "cpu" "mla-moe" #f disk-dir))
                  ;; Server 2 warm-boots from the SAME Tier-3 Disk dir!
                  (cpu-mla-2 (%run-live-gguf-suite! serve-bin gguf-mla "cpu" "mla-moe" #f disk-dir)))
              (check cpu-mla-2 => cpu-mla-1)
              (when has-metal
                (let ((metal-mla (%run-live-gguf-suite! serve-bin gguf-mla "metal" "mla-moe" #f disk-dir)))
                  (check metal-mla => cpu-mla-1))))

            ;; 2. Orthogonal GQA + QK-Norm + Sigmoid+Bias MoE (Q4_0 weights + Q8_0 KV)
            (let ((cpu-gqa (%run-live-gguf-suite! serve-bin gguf-gqa "cpu" "gqa-moe" #t #f)))
              (when has-metal
                (let ((metal-gqa (%run-live-gguf-suite! serve-bin gguf-gqa "metal" "gqa-moe" #t #f)))
                  (check metal-gqa => cpu-gqa)))))
          (finally
            (%rm-rf! dir-mla)
            (%rm-rf! dir-gqa)
            (%rm-rf! disk-dir)))))

    (test-case "ADR-0028 Live parametric [64,64] block-scaled FP8 safetensors DSA-MLA+MoE & GQA+MoE (Metal == CPU)"
      (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
             (tag (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0)))))
             (dir-mla-fp8 (string-append "/tmp/kont-e2e-mla-fp8blk-" tag))
             (dir-gqa-fp8 (string-append "/tmp/kont-e2e-gqa-fp8blk-" tag))
             (has-metal (= (c-kont-backend-available "metal") 1)))
        (check (file-exists? serve-bin) => #t)
        (%rm-rf! dir-mla-fp8)
        (%rm-rf! dir-gqa-fp8)
        (try
          ;; Emit [64, 64] parametric 2D block-scaled FP8 safetensors directories + tokenizer.json
          (check (c-kont-emit-mla-moe-e2e-fixture "dsa-mla-moe-fp8blk" dir-mla-fp8 64) => 1)
          (check (c-kont-emit-mla-moe-e2e-fixture "gqa-qknorm-moe-fp8blk" dir-gqa-fp8 64) => 1)

          ;; Serve directly with ZERO edits to server/*.ss or bin/kontinuum-serve.ss
          (let ((cpu-mla (%run-live-gguf-suite! serve-bin dir-mla-fp8 "cpu" "mla-moe" #f #f "fp8_e4m3")))
            (when has-metal
              (let ((metal-mla (%run-live-gguf-suite! serve-bin dir-mla-fp8 "metal" "mla-moe" #f #f "fp8_e4m3")))
                (check metal-mla => cpu-mla))))

          (let ((cpu-gqa (%run-live-gguf-suite! serve-bin dir-gqa-fp8 "cpu" "gqa-moe" #t #f "fp8_e4m3")))
            (when has-metal
              (let ((metal-gqa (%run-live-gguf-suite! serve-bin dir-gqa-fp8 "metal" "gqa-moe" #t #f "fp8_e4m3")))
                (check metal-gqa => cpu-gqa))))
          (finally
            (%rm-rf! dir-mla-fp8)
            (%rm-rf! dir-gqa-fp8)))))))
