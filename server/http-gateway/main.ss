;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Entrypoint for `kontinuum-serve` (`Server.http-gateway`).
;;; Initializes the C11/Metal substrate, continuous-batching scheduler state,
;;; HTTP/SSE router (`http-routes.ss`), and enters `scheduler-loop!`.

(import :std/sync/atomic
        :std/os/pipe
        :std/os/fcntl
        :std/net/http/server
        :std/time/timeout
        :kontinuum-substrate/ffi
        "../../kernel/tile-schedule/online-solver.ss"
        "../actor-protocol/engine-actor.ss"
        "./http-json.ss"
        "./fact-store.ss"
        "./plan-repair.ss"
        "./serve-types.ss"
        "./scheduler-loop.ss"
        "./http-routes.ss")
(export main)

(def (main . _args)
  (let* ((port-num (env-int "KONTINUUM_PORT" 8080))
         (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-0.5B-Instruct"))
         (quant-env (getenv "KONTINUUM_QUANT" "q4"))
         (use-q4? (cond
                    ((or (equal? quant-env "q4") (equal? quant-env "q4_0")) #t)
                    ((or (equal? quant-env "f16") (equal? quant-env "fp16")) #f)
                    (else (error "Unsupported KONTINUUM_QUANT (expected q4, q4_0, f16, or fp16)" quant-env))))
         (max-seq-len (env-int "KONTINUUM_MAX_SEQ_LEN" 4096))
         (max-batch (env-int "KONTINUUM_MAX_BATCH" 16))
         (max-queue (env-int "KONTINUUM_MAX_QUEUE" 256))
         (http-timeout-s (env-int "KONTINUUM_HTTP_TIMEOUT_S" 300))
         (tpb (env-int "KONTINUUM_TOKENS_PER_BLOCK" 16))
         (arena-blocks (env-int "KONTINUUM_ARENA_BLOCKS" 1024))
         (prefill-chunk (env-int "KONTINUUM_PREFILL_CHUNK" 256))
         (prefix-pack? (not (fx= (env-int "KONTINUUM_PREFIX_PACK" 1) 0)))
         (cross-tenant-dedup? (not (fx= (env-int "KONTINUUM_CROSS_TENANT_DEDUP" 1) 0)))
         (result-cache-ttl-ms (env-int "KONTINUUM_RESULT_CACHE_TTL_MS" (if cross-tenant-dedup? 30000 0)))
         (joint-cut-mode (or (getenv "KONTINUUM_JOINT_POLICY" #f) "auto"))
         (admission-policy (or (getenv "KONTINUUM_ADMISSION_POLICY" #f) "plas"))
         (plas-age-ms (fxmax 1 (env-int "KONTINUUM_PLAS_AGE_MS" 20)))
         (short-reserve-slots (fxmax 0 (fxmin (fxmax 0 (fx- max-batch 1))
                                              (env-int "KONTINUUM_SHORT_RESERVE_SLOTS" 0))))
         (short-work-thresh (fxmax 16 (env-int "KONTINUUM_SHORT_WORK_THRESH" 200)))
         (backend-pref (or (getenv "KONTINUUM_BACKEND" #f) "auto"))
         (linear-mode-env (or (getenv "KONTINUUM_LINEAR_MODE" #f) "fast"))
         (gpu-batch (fxmax max-batch prefill-chunk))
         (tok-path (string-append model-dir "/tokenizer.json"))
         (model-name (detect-model-name model-dir)))
    (unless (= (c-kont-exec-backend-available backend-pref) 1)
      (error "Requested hardware backend unavailable" backend-pref))
    (let* ((weight-dtype (if use-q4? 2 1))
           (det-flag (c-kont-linear-resolve-det-flag backend-pref linear-mode-env weight-dtype)))
      (when (fx< det-flag 0)
        (error "Invalid KONTINUUM_LINEAR_MODE or unavailable 0-ULP audit provider (expected fast|commodity|audit|0ulp)"
               linear-mode-env backend-pref))
      (let* ((linear-mode-canon (if (fx= det-flag 1) "audit" "fast"))
             (linear-provider (c-kont-linear-active-provider-name backend-pref linear-mode-canon weight-dtype))
             (linear-0ulp? (fx= (c-kont-linear-active-is-0ulp backend-pref linear-mode-canon weight-dtype) 1)))
    (displayln "=== Kontinuum Continuous-Batching Multi-Backend Inference Server ===")
    (displayln "  Loading " model-name " (" (if use-q4? "Q4_0" "FP16") ") from " model-dir
               " | backend=" backend-pref
               " | linear_mode=" linear-mode-canon " (" linear-provider ")"
               " | max_batch=" max-batch " max_queue=" max-queue " admission=" admission-policy
               " plas_age_ms=" plas-age-ms " fastlane=" short-reserve-slots
               " http_timeout_s=" http-timeout-s
               " prefill_chunk=" prefill-chunk " max_seq=" max-seq-len " arena_blocks=" arena-blocks " tpb=" tpb)
    (let* ((t0 (now-s))
           (tok (c-kont-tok-load tok-path))
           (model (if use-q4?
                    (c-kont-model-load-hf-dir-q4 model-dir tpb)
                    (c-kont-model-load-hf-dir model-dir tpb)))
           (digit-tbl (build-digit-token-table tok (c-kont-model-vocab-size model)))
           (kv-bytes (c-kont-model-kv-block-bytes model))
           (arena (c-kont-arena-create arena-blocks kv-bytes))
           (ectx (c-kont-exec-ctx-create-by-name backend-pref model arena gpu-batch max-seq-len))
           (active-backend (c-kont-exec-backend-name ectx))
           (exec-plan (synthesize-device-exec-plan active-backend arena-blocks max-batch prefill-chunk tpb))
           (eff-prefill-chunk (online-exec-plan-prefill-chunk exec-plan))
           (bctx (c-kont-batch-ctx-create model gpu-batch max-seq-len))
           (bctx-pf (c-kont-batch-ctx-create model gpu-batch max-seq-len))
           (radix (c-kont-radix-create arena 256))
           ;; Native Gambit SMP `##wait-for-io!` hardware-fence wake pipe (zero `thread-sleep!`):
           (wake-pair (let-values (((idev ofd) (pipe 'in)))
                        (fcntl-setfl! ofd O_NONBLOCK)
                        (c-kont-exec-ctx-set-wake-fd ectx ofd)
                        (cons idev ofd)))
           (st (make-server-state
                 model-name model tok digit-tbl arena ectx bctx bctx-pf radix
                 max-batch max-queue max-seq-len arena-blocks tpb eff-prefill-chunk
                 prefix-pack? cross-tenant-dedup? result-cache-ttl-ms joint-cut-mode
                 admission-policy plas-age-ms short-reserve-slots short-work-thresh
                 (make-hash-table)
                 (make-hash-table)
                 (make-live-fact-store)
                 (make-mutex 'kont-tok)
                 (make-mutex 'kont-q) (make-condition-variable 'kont-q) '() '()
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 1)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0)
                 (make-vector 512 0) (make-atomic-fxbox 0) (make-mutex 'kont-qwait)
                 (make-hash-table) (make-mutex 'kont-dfa)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 exec-plan
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 linear-mode-canon linear-provider linear-0ulp? det-flag
                 '() (car wake-pair) (cdr wake-pair) #f
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
           (_actor (start-engine-actor! st))
           (httpd (new-http-server
                    (ServerConfig
                      mux: (make-http-router st)
                      log: (make-quiet-http-log-sink)
                      listen: (list (string-append "inet4:127.0.0.1:" (number->string port-num)))
                      max-connections: 512
                      request-timeout: (IOTimeout (fxmax 5 (fxmin 60 http-timeout-s)))
                      response-timeout: (IOTimeout (fxmax 5 http-timeout-s))))))
      (Server-start! httpd)
      (displayln "  READY on http://127.0.0.1:" port-num
                 " (Gerbil :std/actor + Gambit SMP ##wait-for-io!) | Backend: "
                 (c-kont-exec-backend-name ectx) " (" (c-kont-exec-device-name ectx) ")"
                 " | Linear: " linear-mode-canon "/" linear-provider
                 " | Actor: " proto:/kontinuum-engine
                 " | RSS: " (quotient (c-kont-process-rss-kb) 1024) " MB"
                 " | Loaded in " (inexact->exact (round (* (- (now-s) t0) 1000.0))) " ms")
      (force-output)
      (scheduler-loop! st))))))
