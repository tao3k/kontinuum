;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical OpenAI HTTP/1.1 + SSE Gateway Entrypoint for `Server.delimited-control`
;;; (`server/http-plane/features/delimited-gateway/serve.ss`).
;;;   - Single unified `serve` lifecycle for both AOT (`kontinuum gateway`) and dev (`gxi`):
;;;     1. Spawns the `0-MB-GPU`-isolated Worker (`moe-worker-main`) in parallel,
;;;        binds HTTP port `hport`, awaits `MOE_WORKER_READY`, and arms the
;;;        zero-polling parent-pipe EOF watchdog (`'A'`).
;;;     2. Emits `KONTINUUM_OPENAI_SSE_READY` and serves `GET /health` immediately
;;;        while single-flight preloading the full route plane (`cli` + `http-sse`)
;;;        on a background thread (`atomic-box-get-or-init!`). In AOT binaries
;;;        (`kontinuum.ss`), the module provider registry hits lock-free in O(1).
;;;     3. Dispatches all routes through `http-sse`'s canonical handlers (zero
;;;        port re-bind, zero dropped connections, zero GPU imports in Coordinator).

(import :std/sync/atomic
        :std/sync/completion
        :std/encoding/json
        :std/cli/getopt
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-get-or-init! atomic-box-take!)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/profiles/inference/objects
                 resolve-model-profile model-profile-checkpoint-relpath)
        (only-in :tao3k/kontinuum/server/wire/http-framework
                 http-framework-pull-transport-config)
        (only-in :tao3k/kontinuum/profiles/config/objects
                 http-server-config-desc-max-connections
                 http-server-config-desc-request-timeout-s
                 http-server-config-desc-response-timeout-s)
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/features/http-sse/objects
                 +delimited-serve-worker-pipe-arm-byte+
                 delimited-serve-bootstrap-dynamic-config!
                 delimited-serve-active-model-profile-ids
                 delimited-serve-make-lazy-gguf-tokenizer)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker-client
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config
                 delimited-gateway-resolve-model-slot)
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/chat-session-orchestrator
                 chat-session-warm-model!)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-processor-count host-process-command-line host-process-spawn host-env-get host-env-set!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-file-info-type host-storage-directory-files host-storage-file-exists?
                 host-storage-file-info host-storage-path-expand)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 OK Internal-Server-Error
                 host-http-server-make-static-mux host-http-server-start! host-http-server-stop!
                 host-http-response-write! host-transport-localhost4 host-transport-inet-address)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-displayln host-console-flush-stdout!)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-default-loopback-address host-models-root host-config-dir host-port-close!
                 host-port-write-subu8vector!))

(export
  parse-delimited-serve-args
  make-bound-openai-sse-gateway!
  run-delimited-serve!
  main
  serve-fault-count
  reset-serve-fault-count!)

(def *serve-faults* (make-atomic-fxbox 0))
(def (serve-fault-count) => :fixnum
  (atomic-fxbox-ref *serve-faults* (memory-order acquire)))
(def (reset-serve-fault-count!) => :void
  (atomic-fxbox-set! *serve-faults* 0 (memory-order release))
  (void))
(def (%record-serve-fault! _e)
  (atomic-fxbox-fetch-add! *serve-faults* 1 (memory-order relaxed))
  (void))
(def (%record-serve-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *serve-faults* 1 (memory-order relaxed))
  #f)

(def (%send-fast-models! resp)
  (let* ((ids (delimited-serve-active-model-profile-ids))
         (items (map (lambda (pid)
                       (hash ("id" (symbol->string pid))
                             ("object" "model")
                             ("owned_by" "kontinuum")
                             ("profile_id" (symbol->string pid))))
                     ids)))
    (host-http-response-write!
      resp OK
      '(("Content-Type" . "application/json; charset=utf-8"))
      (json->u8vector (hash ("object" "list") ("data" items))))))

(def (%send-fast-health! resp)
  (host-http-response-write!
    resp OK
    '(("Content-Type" . "application/json; charset=utf-8"))
    (json->u8vector
      (hash ("status" "ok")
            ("coord_gpu_mb" 0)
            ("active_big_max" 1)
            ("hibernated" #f)))))

(def (%resolve-worker-bin raw)
  (if (and (string? raw) (string-suffix? "gxtest" raw))
    (host-storage-path-expand "gxi" (path-directory raw))
    raw))

(def (%gxi-bin? bin)
  (and (string? bin)
       (let ((bn (path-strip-directory bin)))
         (or (string=? bn "gxi")
             (string=? bn "gxtest")
             (string-prefix? "gxi-" bn)))))

(def (%spawn-worker-proc! (wport : :fixnum))
  (let* ((bin    (%resolve-worker-bin (car (host-process-command-line))))
         (p-opt  (string-append "-:p" (number->string (fxmax 1 (host-os-port-processor-count)))))
         (argv   (if (%gxi-bin? bin)
                   (list p-opt "-e"
                         (string-append
                           "(begin "
                           "(load-module \"tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-process\") "
                           "((eval (quote tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-process#main)) \""
                           (number->string wport) "\"))"))
                   (list p-opt "worker" (number->string wport)))))
    (host-process-spawn bin argv stdin?: #t stdout?: #t stderr?: #f)))

(def (%await-worker-ready-and-arm! proc)
  (let wait-ready ()
    (let ((line (read-line proc)))
      (when (eof-object? line)
        (error "delimited-serve: worker exited before MOE_WORKER_READY"))
      (unless (string-prefix? "MOE_WORKER_READY" line)
        (wait-ready))))
  (with-catch %record-serve-fault!
    (lambda ()
      (let ((arm (make-u8vector 1 +delimited-serve-worker-pipe-arm-byte+)))
        (host-port-write-subu8vector! arm 0 1 proc)
        (force-output proc)))))

(def (%gguf-file? name)
  (let ((n (string-length name)))
    (and (fx> n 5)
         (string=? (substring name (fx- n 5) n) ".gguf"))))

(def (%discover-first-gguf-in-dir dir)
  (and (string? dir)
       (host-storage-file-exists? dir)
       (eq? (host-file-info-type (host-storage-file-info dir)) 'directory)
       ;; Deterministic lexicographic min selects shard `00001-of-NNNNN.gguf`
       ;; (which owns `tokenizer.ggml.tokens`) regardless of filesystem `readdir` order.
       (let lp ((entries (host-storage-directory-files dir)) (best #f))
         (cond
          ((null? entries) (and best (host-storage-path-expand best dir)))
          ((%gguf-file? (car entries))
           (let ((name (car entries)))
             (lp (cdr entries) (if (or (not best) (string<? name best)) name best))))
          (else (lp (cdr entries) best))))))

(def (%discover-gguf-under-root root-dir match-substr)
  (and (string? root-dir)
       (host-storage-file-exists? root-dir)
       (eq? (host-file-info-type (host-storage-file-info root-dir)) 'directory)
       (let lp ((entries (host-storage-directory-files root-dir)))
         (if (null? entries)
           #f
           (let* ((name (car entries))
                  (sub  (host-storage-path-expand name root-dir))
                  (hit  (and (or (not match-substr)
                                 (str-find-sub (string-downcase name) match-substr))
                             (%discover-first-gguf-in-dir sub))))
             (or hit (lp (cdr entries))))))))

(def (%resolve-active-profile-gguf-under-root model-root family-prefix)
  (and (string? model-root)
       (let lp ((xs (delimited-serve-active-model-profile-ids)))
         (if (null? xs)
           #f
           (let* ((raw (car xs))
                  (pid (cond ((symbol? raw) raw)
                             ((string? raw) (string->symbol raw))
                             (else #f)))
                  (ps  (and pid (string-downcase (symbol->string pid)))))
             (if (and ps (string-prefix? family-prefix ps))
               (let* ((prof (resolve-model-profile pid))
                      (rel  (and prof (model-profile-checkpoint-relpath prof)))
                      (cand (and rel (host-storage-path-expand rel model-root))))
                 (if (and cand (host-storage-file-exists? cand))
                   cand
                   (lp (cdr xs))))
               (lp (cdr xs))))))))

(def (make-bound-openai-sse-gateway! hport wport worker-proc model-root)
  (let* ((g-path (or (%resolve-active-profile-gguf-under-root model-root "gemma")
                     (%discover-gguf-under-root model-root "gemma")))
         (q-path (or (%resolve-active-profile-gguf-under-root model-root "qwen")
                     (%discover-gguf-under-root model-root "qwen"))))
    (let-values (((tok-g close-tok-g!) (delimited-serve-make-lazy-gguf-tokenizer g-path))
                 ((tok-q close-tok-q!) (delimited-serve-make-lazy-gguf-tokenizer q-path)))
      (let* ((sess  (make-worker-session-controller wport))
             (_     (begin
                      (atomic-box-set! (.@ sess proc-box) worker-proc)
                      (atomic-box-set! (.@ sess client-box) (make-remote-moe-worker-client wport (host-default-loopback-address)))
                      (atomic-box-set! (.@ sess closed-box) #f)))
             (plane (make-idwr-delimited-control-plane sess))
             (gw    (attach-openai-sse-gateway-actors!
                      (make-openai-sse-gateway hport sess plane tok-g tok-q)))
             (_t1   (l0gw.delimited-gateway-bind-worker-tier1-verifier! gw sess))
             (close! (lambda ()
                       (detach-openai-sse-gateway-actors! gw)
                       (session-close! sess)
                       (close-tok-g!)
                       (close-tok-q!))))
        (values gw sess close!)))))

(def (%load-gateway! hport wport worker-proc model-root)
  (let-values (((gw sess close!) (make-bound-openai-sse-gateway! hport wport worker-proc model-root)))
    (vector gw dispatch-openai-sse-http-request! close! sess)))

(def %serve-cli
  (getopt
    (option 'config-dir "--config-dir" default: #f)
    (option 'model-root "--model-root" default: #f)
    (rest-arguments 'rest)))

(def (parse-delimited-serve-args rest)
  (let* ((lead-port (and (pair? rest) (string->number (car rest))))
         (cli-args  (if (fixnum? lead-port) (cdr rest) rest))
         (opt       (getopt-parse %serve-cli cli-args))
         (pos       (or (hash-get opt 'rest) '()))
         (hport     (if (fixnum? lead-port)
                      lead-port
                      (let lp ((xs pos))
                        (cond
                          ((null? xs) 19440)
                          ((string->number (car xs)) => values)
                          (else (lp (cdr xs)))))))
         (cdir      (or (hash-get opt 'config-dir) (host-config-dir)))
         (mroot     (or (hash-get opt 'model-root) (host-models-root))))
    (values hport cdir mroot)))

(def (run-delimited-serve! (hport : :fixnum) (config-dir : :string) (model-root : :string))
  (host-env-set! "KONTINUUM_CONFIG_DIR" config-dir)
  ;; `SB-28a`: Always export `KONTINUUM_MODELS_ROOT` before spawning the worker
  ;; so `--model-root` CLI invocations never leave the worker registry empty.
  (when (and (string? model-root) (fx> (string-length model-root) 0))
    (host-env-set! "KONTINUUM_MODELS_ROOT" model-root))
  (delimited-serve-bootstrap-dynamic-config! config-dir)
  ;; Enforce `BFL-4` fail-closed live federation preflight & attach optional `MAP_SHARED` peer.
  (l0gw.boot-and-attach-live-federation-peer!)
  (let* ((wport       (fx+ hport 1))
         (worker-proc (%spawn-worker-proc! wport))
         (worker-rdy  (make-completion 'delimited-serve-worker-ready))
         (gw-box      (make-atomic-box #f))
         (gw-gate     (make-completion-fifo-gate 'delimited-serve-gw-load))
         (done-cmp    (make-completion 'delimited-serve-shutdown))
         (ensure-gw!
           (lambda ()
             (or (atomic-box-ref gw-box (memory-order acquire))
                 (with-completion-fifo-gate gw-gate
                   (or (atomic-box-ref gw-box (memory-order acquire))
                       (begin
                         (completion-wait! worker-rdy)
                         (let ((loaded (%load-gateway! hport wport worker-proc model-root)))
                           (atomic-box-set! gw-box loaded (memory-order release))
                           loaded)))))))
         (handle-health!
           (lambda (req resp)
             (let ((full (atomic-box-ref gw-box (memory-order acquire))))
               (if full
                 ((vector-ref full 1) (vector-ref full 0) req resp)
                 (%send-fast-health! resp)))))
         (handle-models!
           (lambda (req resp)
             (let ((full (atomic-box-ref gw-box (memory-order acquire))))
               (if full
                 ((vector-ref full 1) (vector-ref full 0) req resp)
                 (%send-fast-models! resp)))))
         (handle-gateway!
           (lambda (req resp)
             (with-catch
               (lambda (e)
                 (%record-serve-fault! e)
                 (let ((os (open-output-string)))
                   (display-exception e os)
                   (with-catch %record-serve-fault!
                     (lambda ()
                       (host-http-response-write!
                         resp Internal-Server-Error
                         '(("Content-Type" . "application/json; charset=utf-8"))
                         (json->u8vector (hash ("error" (get-output-string os)))))))))
               (lambda ()
                 (let ((full (ensure-gw!)))
                   ((vector-ref full 1) (vector-ref full 0) req resp))))))
         (http-cfg    (let-values (((desc _gen _rt) (http-framework-pull-transport-config))) desc))
         (mux         (host-http-server-make-static-mux
                        (list (cons "/health" handle-health!)
                              (cons "/v1/models" handle-models!)
                              (cons 'rest (cons "/" handle-gateway!)))))
         (httpd       (host-http-server-start!
                        mux: mux
                        listen: (list (host-transport-inet-address host-transport-localhost4 hport))
                        max-connections: (http-server-config-desc-max-connections http-cfg)
                        request-timeout-s: (http-server-config-desc-request-timeout-s http-cfg)
                        response-timeout-s: (http-server-config-desc-response-timeout-s http-cfg))))
    (try
      (host-thread-spawn/name 'delimited-serve-worker-arm
        (lambda ()
          (with-catch
            (lambda (e)
              (%record-serve-fault! e)
              (completion-try-post! worker-rdy #f))
            (lambda ()
              (%await-worker-ready-and-arm! worker-proc)
              (completion-try-post! worker-rdy #t)))))
      (host-console-displayln "KONTINUUM_OPENAI_SSE_READY http://" (host-default-loopback-address) ":" hport " (0 MB GPU Coordinator)")
      (host-console-flush-stdout!)
      (host-thread-spawn/name 'coordinator-gateway-preload
        (lambda ()
          (with-catch %record-serve-fault!
            (lambda ()
              (let ((full (ensure-gw!))
                    (aw-off (host-env-get "KONTINUUM_DISABLE_AUTO_WARM" ""))
                    (aw-mod (host-env-get "KONTINUUM_AUTO_WARM_MODEL" "")))
                (when (and full
                           (not (equal? aw-off "1"))
                           (string? aw-mod)
                           (fx> (string-length aw-mod) 0))
                  (let ((gw (vector-ref full 0)))
                    (let-values (((_c slot mid) (delimited-gateway-resolve-model-slot gw aw-mod "")))
                      (chat-session-warm-model! gw slot mid %record-serve-fault! async?: #t)))))))))
      (completion-wait! done-cmp)
      (finally
        (with-catch %record-serve-fault! (lambda () (l0gw.detach-and-close-live-federation-peer!)))
        (with-catch %record-serve-fault! (lambda () (host-http-server-stop! httpd)))
        (let ((full (atomic-box-ref gw-box (memory-order acquire))))
          (if full
            (with-catch %record-serve-fault! (lambda () ((vector-ref full 2))))
            (with-catch %record-serve-fault! (lambda () (host-port-close! worker-proc)))))))))

(def (main . args)
  (let ((rest (if (and (pair? args) (string=? (car args) "serve")) (cdr args) args)))
    (let-values (((hport config-dir model-root) (parse-delimited-serve-args rest)))
      (run-delimited-serve! hport config-dir model-root))))
