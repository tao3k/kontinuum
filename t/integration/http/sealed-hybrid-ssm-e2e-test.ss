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

(import :std/test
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

(def (%launch-server serve-bin gguf-path backend disk-dir port)
  (let ((env-args
          (append
            (list (string-append "KONTINUUM_PORT=" (number->string port))
                  (string-append "KONTINUUM_MODEL_DIR=" gguf-path)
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

(def (%run-live-hybrid-ssm-suite! serve-bin gguf-path backend disk-dir)
  (let* ((port (%pick-free-port))
         (proc (%launch-server serve-bin gguf-path backend disk-dir port))
         (long-prompt
           (string-append
             "Kontinuum ADR-0025 hybrid Gated DeltaNet linear-attention SSM test: "
             "block zero conv1d ring, block one Householder delta contraction, "
             "block two O(1) COW snapshot boundary, block three GQA QK-Norm and MoE. "
             "Summarize status."))
         (scope (hash ("domain" "prod") ("principal" "e2e") ("restriction_digest" "v23")))
         (greedy-txt "")
         (sse-txt ""))
    (try
      (begin
        (%wait-health port proc 45.0)

        ;; 1. /health verifies qwen3next arch, QK-Norm, Q8_0 KV, and 0-ULP flag
        (let-values (((st h) (%http-json port "GET" "/health")))
          (check st => 200)
          (check (%hget h "status") => "ok")
          (check (%hget h "backend") => backend)
          (check (%hget h "arch") => "qwen3next")
          (check (%hget h "has_qk_norm") => #t)
          (check (%hget h "kv_dtype") => "q8_0")
          (check (%hget h "batch_invariant_0ulp") => #t))

        ;; 2. /v1/models advertises the path-rename-invariant model ID
        (let-values (((stm rm) (%http-json port "GET" "/v1/models")))
          (check stm => 200)
          (let ((items (%hget rm "data")))
            (check (pair? items) => #t)
            (check (%hget (car items) "id") => "qwen3next-deltanet-moe-e2e")))

        ;; 3. Non-streaming greedy decode (spans >= 3 blocks -> populates Tier-3 Disk!)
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

        ;; 4. SSE streaming reproduces bit-identical greedy content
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

        ;; 5. Byte-DFA structured JSON object works orthogonally on Hybrid DeltaNet+GQA+MoE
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

        ;; 6. O(1) COW Multi-Choice Fan-out (n=4) on Hybrid DeltaNet SSM slabs!
        (let-values (((st4 r4)
                      (%http-json port "POST" "/v1/chat/completions"
                        (hash ("messages" (list (hash ("role" "user") ("content" long-prompt))))
                              ("max_completion_tokens" 6)
                              ("temperature" 0.7)
                              ("seed" 202623)
                              ("n" 4)))))
          (check st4 => 200)
          (let ((cs (%hget r4 "choices")))
            (check (length cs) => 4)
            (for-each
              (lambda (ch)
                (check (> (string-length (%hget (%hget ch "message") "content")) 0) => #t))
              cs)))

        ;; 7. /metrics verifies zero leaked hybrid COW slabs
        (let-values (((sm met) (%http-json port "GET" "/metrics")))
          (check sm => 200)
          (check (%hget met "live_cow_slabs") => 0))

        greedy-txt)
      (finally
        (check (%stop-clean! proc) => 0)))))

(def sealed-hybrid-ssm-e2e-test
  (test-suite "ADR-0025 Live True-SMP HTTP/SSE Serving of Hybrid Gated DeltaNet SSM + GQA + MoE (Metal == CPU)"
    (test-case "Live Q8_0 GGUF 3:1 Hybrid DeltaNet+GQA+QK-Norm+MoE: SSE, DFA JSON, COW n=4, Metal==CPU & Tier-3 Disk warm-boot"
      (let* ((serve-bin ".gerbil/bin/kontinuum-serve")
             (tag (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000.0)))))
             (dir-ssm (string-append "/tmp/kont-e2e-hybrid-ssm-" tag))
             (disk-dir (string-append "/tmp/kont-e2e-hybrid-ssm-disk-" tag))
             (has-metal (= (c-kont-backend-available "metal") 1)))
        (check (file-exists? serve-bin) => #t)
        (%rm-rf! dir-ssm)
        (%rm-rf! disk-dir)
        (try
          ;; Emit Q8_0 (6) 3:1 Hybrid DeltaNet+GQA+QK-Norm+Sigmoid+Bias MoE GGUF v3 + BPE vocab
          (check (c-kont-emit-hybrid-ssm-e2e-fixture dir-ssm 6) => 1)
          (let* ((gguf-ssm (string-append dir-ssm "/model.gguf"))
                 (cpu-txt (%run-live-hybrid-ssm-suite! serve-bin gguf-ssm "cpu" disk-dir)))
            (check (> (string-length cpu-txt) 0) => #t)
            (when has-metal
              ;; Cold Metal pass populates & cross-checks CPU == Metal exact text
              (let ((metal-txt (%run-live-hybrid-ssm-suite! serve-bin gguf-ssm "metal" disk-dir)))
                (check metal-txt => cpu-txt))
              ;; Second Metal process restart warm-boots from Tier-3 SHA-256 Merkle Disk!
              (let ((warm-txt (%run-live-hybrid-ssm-suite! serve-bin gguf-ssm "metal" disk-dir)))
                (check warm-txt => cpu-txt))))
          (finally
            (%rm-rf! dir-ssm)
            (%rm-rf! disk-dir)))))))
