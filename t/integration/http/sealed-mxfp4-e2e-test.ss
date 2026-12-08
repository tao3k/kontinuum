;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Pure-Scheme Live End-to-End Verification Suite for ADR-0031:
;;;   Full-Stack 9-Dtype OCP Microscaling MXFP4 (`E2M1` + `UE8M0`, 32 elems / 17 B)
;;;   served directly by `kontinuum-serve` with ZERO edits to `server/*.ss` or
;;;   `bin/kontinuum-serve.ss` across BOTH Apple Silicon Metal AMX and Portable C11 CPU:
;;;     1. Native HuggingFace OCP MXFP4 Safetensors (`*.blocks` + `*.scales` + `quant_method=mxfp4`).
;;;     2. Native GGUF v3 (`GGML_TYPE_MXFP4 = 39`, zero-copy 17-byte `block_mxfp4`).
;;;     3. Verifies `/health`, `/v1/models`, greedy `/v1/chat/completions`, bit-identical
;;;        SSE streaming, Byte-DFA `json_object`, COW `n=4` branching, exact
;;;        `Safetensors == GGUF` and `Metal == CPU` generated text parity, and `live_cow_slabs=0`.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :std/test
        :std/encoding/json
        :std/os/signal
        :tao3k/kontinuum/csrc/ffi
        "./http-e2e-helpers.ss")

(export sealed-mxfp4-e2e-test)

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

(def (%launch-server serve-bin model-path format-req dtype-req backend port)
  (let ((env-args
          (list (string-append "KONTINUUM_PORT=" (number->string port))
                (string-append "KONTINUUM_MODEL_DIR=" model-path)
                "KONTINUUM_MODEL_NAME=mxfp4-hybrid-ssm-e2e"
                (string-append "KONTINUUM_FORMAT=" format-req)
                (string-append "KONTINUUM_DTYPE=" dtype-req)
                (string-append "KONTINUUM_BACKEND=" backend)
                "KONTINUUM_KV_DTYPE=q8_0"
                "KONTINUUM_ARENA_BLOCKS=128"
                "KONTINUUM_MAX_SEQ_LEN=256"
                serve-bin "-:p4,max-heap=1G")))
    (open-process
      (list path: "/usr/bin/env"
            arguments: env-args
            stdin-redirection: #f
            stdout-redirection: #t
            stderr-redirection: #t))))

(def (%run-live-mxfp4-suite! serve-bin model-path format-req dtype-req backend)
  (let* ((port (%pick-free-port))
         (proc (%launch-server serve-bin model-path format-req dtype-req backend port))
         (prompt "Kontinuum ADR-0031 OCP MXFP4 E2M1 UE8M0 microscaling test: summarize.")
         (greedy-txt "")
         (greedy-hash "")
         (sse-txt ""))
    (try
      (begin
        (%wait-health port proc 45.0)

        ;; 1. /health verifies dtype=mxfp4, arch=hybrid-ssm, Q8_0 KV, and 0-ULP invariance flag
        (let-values (((st h) (%http-json port "GET" "/health")))
          (check st => 200)
          (check (%hget h "status") => "ok")
          (check (%hget h "backend") => backend)
          (check (%hget h "dtype") => "mxfp4")
          (check (%hget h "arch") => "hybrid-ssm")
          (check (%hget h "kv_dtype") => "q8_0")
          (check (%hget h "batch_invariant_0ulp") => #t))

        ;; 2. /v1/models advertises a non-empty model entry
        (let-values (((stm rm) (%http-json port "GET" "/v1/models")))
          (check stm => 200)
          (let ((items (%hget rm "data")))
            (check (pair? items) => #t)
            (let ((mid (%hget (car items) "id")))
              (check (and (string? mid) (> (string-length mid) 0)) => #t))))

        ;; 3. Non-streaming greedy decode (w=0 baseline) with logits chain hash
        (let-values (((st1 r1)
                      (%http-json port "POST" "/v1/chat/completions"
                                  (hash ("model" "mxfp4-hybrid-ssm-e2e")
                                        ("messages" (list (hash ("role" "user") ("content" prompt))))
                                        ("temperature" 0.0)
                                        ("max_completion_tokens" 12)
                                        ("speculative_w" 0)
                                        ("verify_logits_hash" #t)))))
          (check st1 => 200)
          (let* ((c0 (car (%hget r1 "choices")))
                 (km (%hget r1 "kontinuum")))
            (set! greedy-txt (%hget (%hget c0 "message") "content"))
            (set! greedy-hash (or (and (hash-table? km) (%hget km "logits_chain_fnv64")) ""))
            (check (> (string-length greedy-txt) 0) => #t)
            (check (> (string-length greedy-hash) 0) => #t)))

        ;; 4. Speculative Step-Snapshot Ring decode (w=4) == greedy w=0 (text + logits FNV-64)
        (let-values (((st-sp r-sp)
                      (%http-json port "POST" "/v1/chat/completions"
                                  (hash ("model" "mxfp4-hybrid-ssm-e2e")
                                        ("messages" (list (hash ("role" "user") ("content" prompt))))
                                        ("temperature" 0.0)
                                        ("max_completion_tokens" 12)
                                        ("speculative_w" 4)
                                        ("verify_logits_hash" #t)))))
          (check st-sp => 200)
          (let* ((c0 (car (%hget r-sp "choices")))
                 (km (%hget r-sp "kontinuum"))
                 (hsh (or (and (hash-table? km) (%hget km "logits_chain_fnv64")) "")))
            (check (%hget (%hget c0 "message") "content") => greedy-txt)
            (check hsh => greedy-hash)))

        ;; 5. Streaming SSE parity == greedy baseline (with speculative_w=4)
        (let-values (((st2 chunks done?)
                      (%http-sse port "/v1/chat/completions"
                                 (hash ("model" "mxfp4-hybrid-ssm-e2e")
                                       ("messages" (list (hash ("role" "user") ("content" prompt))))
                                       ("temperature" 0.0)
                                       ("max_completion_tokens" 12)
                                       ("speculative_w" 4)
                                       ("stream" #t)))))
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

        ;; 6. Byte-DFA json_object constrained generation
        (let-values (((st3 r3)
                      (%http-json port "POST" "/v1/chat/completions"
                                  (hash ("model" "mxfp4-hybrid-ssm-e2e")
                                        ("messages" (list (hash ("role" "user") ("content" "Return JSON."))))
                                        ("temperature" 0.0)
                                        ("max_completion_tokens" 16)
                                        ("speculative_w" 4)
                                        ("response_format" (hash ("type" "json_object")))))))
          (check st3 => 200)
          (let* ((txt (%hget (%hget (car (%hget r3 "choices")) "message") "content")))
            (check (> (string-length txt) 0) => #t)
            (check (char=? (string-ref txt 0) #\{) => #t)))

        ;; 7. O(1) COW multi-choice n=4 branching on MXFP4 slabs
        (let-values (((st4 r4)
                      (%http-json port "POST" "/v1/chat/completions"
                                  (hash ("model" "mxfp4-hybrid-ssm-e2e")
                                        ("messages" (list (hash ("role" "user") ("content" prompt))))
                                        ("temperature" 0.7)
                                        ("seed" 3030)
                                        ("n" 4)
                                        ("max_completion_tokens" 8)))))
          (check st4 => 200)
          (check (length (%hget r4 "choices")) => 4))

        ;; 8. Zero slab leak check after all requests finish (/metrics)
        (let-values (((st5 m5) (%http-json port "GET" "/metrics")))
          (check st5 => 200)
          (check (%hget m5 "live_cow_slabs") => 0))

        (cons greedy-txt greedy-hash))
      (finally
        (check (%stop-clean! proc) => 0)))))

(def sealed-mxfp4-e2e-test
  (test-suite "ADR-0031/ADR-0033 live zero-edit kontinuum-serve OCP MXFP4 & Mixed-Precision Frontier"
    (test-case "Safetensors (*.blocks+*.scales) and GGUF (39) pass CPU & Metal live HTTP/SSE with exact parity"
      (let* ((root (current-directory))
             (serve-bin (path-expand ".gerbil/bin/kontinuum-serve" root))
             (pid (number->string (##os-getpid)))
             (st-dir (string-append "/tmp/kont-mxfp4-st-e2e-" pid))
             (gguf-path (string-append "/tmp/kont-mxfp4-gguf-e2e-" pid ".gguf")))
        (check (file-exists? serve-bin) => #t)
        (%rm-rf! st-dir)
        (%rm-rf! gguf-path)
        (try
          (begin
            (check (c-kont-emit-mxfp4-e2e-fixture st-dir 0) => 1)
            (check (c-kont-emit-mxfp4-e2e-fixture gguf-path 1) => 1)
            ;; Verify path-rename-invariant metadata model identity directly in C11 substrate
            (let ((m-st (c-kont-model-load st-dir "auto" "mxfp4" 8))
                  (m-gg (c-kont-model-load gguf-path "auto" "auto" 8)))
              (check (c-kont-model-name m-st) => "mxfp4-hybrid-ssm-e2e")
              (check (c-kont-model-name m-gg) => "mxfp4-hybrid-ssm-e2e")
              (check (c-kont-model-arch-name m-st) => "hybrid-ssm")
              (check (c-kont-model-arch-name m-gg) => "hybrid-ssm")
              (c-kont-model-destroy m-st)
              (c-kont-model-destroy m-gg))
            (let* ((cpu-st (%run-live-mxfp4-suite! serve-bin st-dir "auto" "mxfp4" "cpu"))
                   (cpu-gg (%run-live-mxfp4-suite! serve-bin gguf-path "auto" "auto" "cpu")))
              (check (car cpu-st) => (car cpu-gg))
              (check (cdr cpu-st) => (cdr cpu-gg))
              (when (= (c-kont-backend-available "metal") 1)
                (let* ((mtl-st (%run-live-mxfp4-suite! serve-bin st-dir "auto" "mxfp4" "metal"))
                       (mtl-gg (%run-live-mxfp4-suite! serve-bin gguf-path "auto" "auto" "metal")))
                  (check (car mtl-st) => (car mtl-gg))
                  (check (cdr mtl-st) => (cdr mtl-gg))
                  (check (car mtl-st) => (car cpu-st))))))
          (finally
            (%rm-rf! st-dir)
            (%rm-rf! gguf-path)))))
    (test-case "ADR-0033 Zero-Inflation Mixed-Precision Frontier Safetensors (BF16+2D-FP8+MXFP4) passes CPU & Metal live HTTP/SSE"
      (let* ((root (current-directory))
             (serve-bin (path-expand ".gerbil/bin/kontinuum-serve" root))
             (pid (number->string (##os-getpid)))
             (mixed-dir (string-append "/tmp/kont-mixed-frontier-e2e-" pid)))
        (check (file-exists? serve-bin) => #t)
        (%rm-rf! mixed-dir)
        (try
          (begin
            (check (c-kont-emit-mxfp4-e2e-fixture mixed-dir 2) => 1)
            (let ((m-mx (c-kont-model-load mixed-dir "auto" "auto" 8)))
              (check (c-kont-model-name m-mx) => "mxfp4-hybrid-ssm-e2e")
              (check (c-kont-model-arch-name m-mx) => "hybrid-ssm")
              (c-kont-model-destroy m-mx))
            (let ((cpu-mx (%run-live-mxfp4-suite! serve-bin mixed-dir "auto" "auto" "cpu")))
              (when (= (c-kont-backend-available "metal") 1)
                (let ((mtl-mx (%run-live-mxfp4-suite! serve-bin mixed-dir "auto" "auto" "metal")))
                  (check (car mtl-mx) => (car cpu-mx))))))
          (finally
            (%rm-rf! mixed-dir)))))))
