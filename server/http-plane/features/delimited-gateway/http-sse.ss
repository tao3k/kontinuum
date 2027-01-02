;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 43: OpenAI-Compatible HTTP/1.1 + SSE & Delimited-Control Gateway
;;; (`server/http-plane/features/delimited-gateway/http-sse.ss`, `+http-sse`, `REQ-IDWR-35..40`).
;;;   Runs in the 0-MB-GPU Coordinator OS process with concurrent TCP accept,
;;;   mutex-serialized single-active-big-MoE admission (`max_in_flight_big == 1`),
;;;   pre-first-byte OS `SIGKILL` transparent self-healing on `/v1/chat/completions`,
;;;   and modular agentic routes (`http-agent-routes.ss`):
;;;     - `GET  /health`, `GET /v1/models`, `GET /v1/telemetry` (lock-free!)
;;;     - `POST /v1/chat/completions` (SSE + commit barrier + disconnect abort + SIGKILL heal + `stream: false` + auto `"tools"`)
;;;     - `POST /v1/park`, `/v1/fork`, `/v1/hibernate`, `/v1/resume`, `/v1/agent/tool-loop`, `/v1/search`

(import (only-in :tao3k/kontinuum/std/ops/clock now-epoch-s)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-http-status-reason
                 host-http-dynamic-mux-set-handler!
                 host-http-request-method host-http-request-target host-http-request-header
                 host-http-request-read-body-utf8)
        (only-in :clan/poo/object .def .o .@)
        :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker-client
                 adaptive-desktop-headroom-mib darwin-vm-pressure-probe)
        (only-in :tao3k/kontinuum/std/algorithms/breaker-birth-and-sse-framing-policy sse-stream-header-action)
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/features/http-sse/objects
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/wire/http-framework
        (except-in :tao3k/kontinuum/server/wire/features/route-dispatch/interface Feature)
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/resilient-search
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/checkpoint
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/streaming
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/proof-ledger
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/chat-session-orchestrator
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-agent-routes
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-session-routes
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-proof-routes
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-try-set-once! atomic-box-take!))

(export
  idwr-openai-sse-admitted?
  idwr-sse-disconnect-abort-admitted?
  idwr-multiclient-serving-admitted?
  idwr-http-tool-loop-admitted?
  idwr-http-resilient-search-admitted?
  idwr-http-chat-resilience-admitted?
  IdwrOpenAiSseGateway.
  make-openai-sse-gateway
  delimited-gateway-with-serialized-admission!
  dispatch-openai-sse-parsed-request!
  dispatch-openai-sse-http-request!
  attach-openai-sse-gateway-actors!
  detach-openai-sse-gateway-actors!
  start-openai-sse-gateway!
  stop-openai-sse-gateway! http-sse-fault-count reset-http-sse-fault-count!)

(def *http-sse-fault-count* (make-atomic-fxbox 0))
(def (http-sse-fault-count) => :fixnum (atomic-fxbox-ref *http-sse-fault-count* (memory-order acquire)))
(def (reset-http-sse-fault-count!) => :void (atomic-fxbox-set! *http-sse-fault-count* 0 (memory-order release)) (void))
(def (%http-sse-record-fault! _e) (atomic-fxbox-fetch-add! *http-sse-fault-count* 1 (memory-order relaxed)) (void))
(def (%http-sse-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *http-sse-fault-count* 1 (memory-order relaxed)) #f)

(.def (IdwrOpenAiSseGateway. self [IdwrOpenAiSseGatewayBase.])
  engine-id:                'idwr-openai-sse-gateway
  role:                     'openai-sse-http-gateway
  http-port:                19440
  session:                  #f
  plane:                    #f
  streamer:                 #f
  ckptr:                    #f
  search-eng:               #f
  timeline-store:           #f
  proof-cache:              #f
  slot-tokenizers:          #f
  tok-gemma:                #f
  tok-qwen:                 #f
  dynamic-config:           #f
  config-snap-atomic:       #f
  config-actor-atomic:      #f
  adaptive-pool-atomic:     #f
  admin-token:              #f
  admission-mtx:            #f
  thread-box:               #f
  in-flight-atomic:         #f
  max-in-flight-atomic:     #f
  serialized-count-atomic:  #f
  hibernated-atomic:        #f
  srv-atomic:               #f
  framework-server:         #f
  run-atomic:               #f
  barrier-armed-atomic:     #f
  disconnect-aborts-atomic: #f
  tokens-saved-atomic:      #f
  last-disconn-sent-atomic: #f
  last-accel-telem-atomic:  #f)

(def (make-openai-sse-gateway p-http-port p-session p-plane p-tok-gemma p-tok-qwen
                              dynamic-config:  (p-dynamic-config #f)
                              admin-token:     (p-admin-token #f)
                              slot-tokenizers: (p-slot-tokenizers #f))
  ;; Eagerly allocate every synchronization primitive BEFORE building the POO
  ;; instance and materialize all sync slots once before returning `gw` so
  ;; multi-thousand-Actor Actor-Fanout first-touch never races on lazy `clan/poo`
  ;; slot memoization across OS cores.
  (let* ((dc-rt       (make-delimited-gateway-config-runtime p-dynamic-config))
         (dc-snap     (build-delimited-gateway-config-snapshot dc-rt))
         (tok-reg     (let ((ht (make-hash-table)))
                        (when p-tok-gemma (hash-put! ht 1 p-tok-gemma))
                        (when p-tok-qwen  (hash-put! ht 2 p-tok-qwen))
                        (cond
                         ((hash-table? p-slot-tokenizers)
                          (hash-for-each (lambda (k v) (hash-put! ht k v)) p-slot-tokenizers))
                         ((list? p-slot-tokenizers)
                          (for-each (lambda (p)
                                      (when (pair? p) (hash-put! ht (car p) (cdr p))))
                                    p-slot-tokenizers)))
                        ht))
         (snap-ab     (make-atomic-box dc-snap))
         (actor-ab    (make-atomic-box #f))
         (apool-ab    (make-atomic-box #f))
         (admit-tail  (make-atomic-box #f))
         (thr-b       (make-atomic-box #f))
         (in-fl-a     (make-atomic-fxbox 0))
         (max-if-a    (make-atomic-fxbox 0))
         (ser-a       (make-atomic-fxbox 0))
         (hib-a       (make-atomic-box #f))
         (srv-a       (make-atomic-box #f))
         (run-a       (make-atomic-box #f))
         (bar-a       (make-atomic-fxbox 0))
         (dis-a       (make-atomic-fxbox 0))
         (tok-a       (make-atomic-fxbox 0))
         (lds-a       (make-atomic-fxbox 0))
         (acc-a       (make-atomic-box #f))
         (fw          (make-http-framework-server
                        dynamic-config: dc-rt
                        admin-token: p-admin-token
                        listen-port: p-http-port))
         (gw
           (.o (:: @ IdwrOpenAiSseGateway.)
             http-port:                p-http-port
             session:                  p-session
             plane:                    p-plane
             streamer:                 (make-delimited-token-streamer)
             ckptr:                    (make-portable-continuation-checkpointer)
             search-eng:               (make-resilient-search-engine p-plane (+ p-http-port 10))
             timeline-store:           (make-session-timeline-store)
             proof-cache:              (make-proof-oracle-cache)
             slot-tokenizers:          tok-reg
             tok-gemma:                p-tok-gemma
             tok-qwen:                 p-tok-qwen
             dynamic-config:           dc-rt
             config-snap-atomic:       snap-ab
             config-actor-atomic:      actor-ab
             adaptive-pool-atomic:     apool-ab
             admin-token:              p-admin-token
             admission-mtx:            admit-tail
             thread-box:               thr-b
             in-flight-atomic:         in-fl-a
             max-in-flight-atomic:     max-if-a
             serialized-count-atomic:  ser-a
             hibernated-atomic:        hib-a
             srv-atomic:               srv-a
             framework-server:         fw
             run-atomic:               run-a
             barrier-armed-atomic:     bar-a
             disconnect-aborts-atomic: dis-a
             tokens-saved-atomic:      tok-a
             last-disconn-sent-atomic: lds-a
             last-accel-telem-atomic:  acc-a)))
    ;; Force-materialize all hot POO sync slots once before cross-core publication
    (.@ gw slot-tokenizers)
    (.@ gw dynamic-config)
    (.@ gw config-snap-atomic)
    (.@ gw config-actor-atomic)
    (.@ gw adaptive-pool-atomic)
    (.@ gw admin-token)
    (.@ gw admission-mtx)
    (.@ gw thread-box)
    (.@ gw in-flight-atomic)
    (.@ gw max-in-flight-atomic)
    (.@ gw serialized-count-atomic)
    (.@ gw hibernated-atomic)
    (.@ gw srv-atomic)
    (.@ gw framework-server)
    (.@ gw run-atomic)
    (.@ gw barrier-armed-atomic)
    (.@ gw disconnect-aborts-atomic)
    (.@ gw tokens-saved-atomic)
    (.@ gw last-disconn-sent-atomic)
    (.@ gw last-accel-telem-atomic)
    (%mount-delimited-gateway-features! gw fw)
    gw))

;; Lock-free CLH FIFO Completion gate (`max_in_flight == 1`, zero mutexes,
;; zero spin, zero background thread leaks, escape-safe via `dynamic-wind`).
(def (delimited-gateway-with-serialized-admission! gw thunk)
  (let* ((tail-box (.@ gw admission-mtx))
         (my-done  (make-completion 'kont-big-moe-admit-handoff))
         (prev     (atomic-box-swap! tail-box my-done (memory-order acquire-release))))
    (when (Completion? prev)
      (completion-wait! (:- prev Completion)))
    (let ((entered? #f)
          (released? #f))
      (dynamic-wind
        (lambda ()
          (unless entered?
            (set! entered? #t)
            (let ((cur (delimited-gateway-counter-add! (.@ gw in-flight-atomic) 1)))
              (delimited-gateway-record-max-in-flight! (.@ gw max-in-flight-atomic) cur)
              (delimited-gateway-counter-add! (.@ gw serialized-count-atomic) 1))))
        thunk
        (lambda ()
          (when entered?
            (set! entered? #f)
            (let ((prev-c (atomic-fxbox-fetch-sub! (.@ gw in-flight-atomic) 1 (memory-order acquire-release))))
              (when (fx< prev-c 1)
                (delimited-gateway-counter-set! (.@ gw in-flight-atomic) 0))))
          (unless released?
            (set! released? #t)
            (let ((was (atomic-box-compare-and-swap! tail-box my-done #f (memory-order acquire-release))))
              (unless (eq? was my-done)
                (completion-try-post! my-done #t)))))))))

(def (%with-serialized-big-admission! gw thunk)
  (delimited-gateway-with-serialized-admission! gw thunk))

;; Pure HTTP/1.1 + OpenAI SSE transport handler:
;; Validates OpenAI wire fields and delegates ALL session/ECC/worker execution to
;; `chat-session-orchestrator.ss`, emitting strictly standard OpenAI JSON / SSE frames.
(def (%handle-sse-chat! gw conn body)
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      (http-send-json! conn "400 Bad Request"
        (hash ("error" "invalid-json-body")))
      (let* ((def-comp (delimited-gateway-default-completion-tokens gw))
             (max-comp (delimited-gateway-max-completion-tokens gw))
             (m-str    (rc-opt-string req "model" ""))
             (raw-max  (if (and (hash-table? req) (hash-key? req "max_completion_tokens"))
                         (rc-opt-exact-int req "max_completion_tokens" def-comp 1 +rc-max-u32+)
                         (rc-opt-exact-int req "max_tokens" def-comp 1 +rc-max-u32+)))
             (temp     (rc-opt-finite-float req "temperature" 0.0 0.0 2.0))
             (strategy (rc-opt-string req "decode_strategy" "tree-spec"))
             (stream?  (rc-opt-bool req "stream" #t))
             (ctk      (and (hash-table? req) (hash-get req "chat_template_kwargs")))
             (effort-r (chat-session-parse-reasoning-effort req ctk))
             (effort-w (chat-session-resolve-effort-wire req ctk effort-r))
             (exact-l? (chat-session-resolve-exact-lossless? req ctk))
             (think?   (chat-session-resolve-thinking-flag gw req ctk effort-r))
             (prompt-v (rc-opt-string req "prompt" "")))
        (cond
         ((eq? temp 'invalid)
          (http-send-json! conn "400 Bad Request"
            (hash ("error" "invalid-temperature")
                  ("detail" "temperature must be a finite real in [0.0, 2.0]"))))
         ((or (rc-any-invalid? (list m-str raw-max strategy stream? think? prompt-v))
              (not (chat-session-valid-messages? req)))
          (http-send-json! conn "400 Bad Request"
            (hash ("error" "invalid-chat-parameter"))))
         (else
          (let-values (((ok? err-code err-detail plan)
                        (chat-session-prepare-chat-request! gw req body m-str strategy temp)))
            (cond
             ((not ok?)
              (http-send-json! conn "400 Bad Request"
                (hash ("error" err-code) ("detail" err-detail))))
             ((chat-session-waterfill-request? req)
              (chat-session-handle-waterfill!
                gw conn req plan %with-serialized-big-admission! http-send-json! %http-sse-record-fault!))
             ((chat-session-try-l0-short-circuit!
                conn req plan temp think? stream?
                http-send-json! http-send-sse-json! http-send-sse-done! http-send-sse-delta!)
              (void))
             (else
              (let ((max-toks (max 1 (min max-comp raw-max)))
                    (model-id (chat-session-plan-model-id plan)))
                (%with-serialized-big-admission! gw
                  (lambda ()
                    (if (not stream?)
                      (http-send-json! conn "200 OK"
                        (chat-session-execute-nonstream!
                          gw req plan max-toks temp think? effort-w %http-sse-record-fault!
                          exact-lossless?: exact-l?))
                      (let* ((disconn?      (make-atomic-box #f))
                             (headers-sent? (make-atomic-box #f))
                             (send-headers!
                               (lambda ()
                                 (when (and (not (atomic-box-ref disconn?))
                                            (atomic-box-try-set-once! headers-sent? #t))
                                   (with-catch
                                     (lambda (e) (%http-sse-record-fault! e) (atomic-box-try-set-once! disconn? #t))
                                     (lambda () (http-begin-sse! conn))))))
                             (emit-chunk!
                               (lambda (send-fn piece)
                                 (when (eq? (sse-stream-header-action (atomic-box-ref headers-sent?) 'token) 'send-200-and-chunk)
                                   (send-headers!))
                                 (if (atomic-box-ref disconn?)
                                   #f
                                   (with-catch
                                     (lambda (_e) (atomic-box-try-set-once! disconn? #t) #f)
                                     (lambda () (send-fn conn "chatcmpl-kont" piece model-id) #t))))))
                        (unless (eq? (sse-stream-header-action (atomic-box-ref headers-sent?) 'pre-open) 'defer-headers)
                          (send-headers!))
                        (unless (atomic-box-ref disconn?)
                          (let-values (((pt ct fr cached-pt)
                                        (chat-session-execute-stream!
                                          gw req plan max-toks temp think? effort-w
                                          (lambda (piece) (emit-chunk! http-send-sse-reasoning-delta! piece))
                                          (lambda (piece) (emit-chunk! http-send-sse-delta! piece))
                                          (lambda () (atomic-box-ref disconn?))
                                          (lambda (e)
                                            (if (eq? (sse-stream-header-action (atomic-box-ref headers-sent?) 'error) 'send-http-500-json)
                                              (raise e)
                                              (begin
                                                (%http-sse-record-fault! e)
                                                (unless (atomic-box-ref disconn?)
                                                  (with-catch %http-sse-record-fault!
                                                    (lambda ()
                                                      (let ((emsg (let ((os (open-output-string))) (display-exception e os) (get-output-string os))))
                                                        (http-send-sse-json! conn
                                                          (hash ("error" (hash ("message" emsg) ("type" "server_error"))))))
                                                      (http-send-sse-done! conn))))
                                                (atomic-box-try-set-once! disconn? #t))))
                                          %http-sse-record-fault!
                                          exact-lossless?: exact-l?)))
                            (unless (atomic-box-ref disconn?)
                              (when (eq? (sse-stream-header-action (atomic-box-ref headers-sent?) 'done) 'send-200-empty-done)
                                (send-headers!))
                              (unless (atomic-box-ref disconn?)
                                (with-catch %http-sse-record-fault!
                                  (lambda ()
                                    (http-send-sse-json! conn
                                      (hash ("id" "chatcmpl-kont")
                                            ("object" "chat.completion.chunk")
                                            ("created" (now-epoch-s))
                                            ("model" model-id)
                                            ("choices" (list (hash ("index" 0)
                                                                   ("delta" (hash))
                                                                   ("finish_reason" fr))))
                                            ("usage" (hash ("prompt_tokens" pt)
                                                           ("completion_tokens" ct)
                                                           ("total_tokens" (+ pt ct))
                                                           ("prompt_tokens_details"
                                                            (hash ("cached_tokens" (fxmin pt (fxmax 0 cached-pt)))))))))
                                    (http-send-sse-done! conn)))))))))))))))))))))

;; Declarative POO Feature Module Mounts onto `HttpFrameworkServer.`:
;; Each module pulls its own config from `DynamicConfiguration` via its Feature
;; and mounts declarative routes + LIFO `on-release` hooks into Gerbil's native
;; `ServerMux` — zero hardcoded `cond` routing ladder in the HTTP server core.
(def (%ctx->legacy-rl (ctx : http-ctx)) => :string
  (string-append (http-ctx-method ctx) " " (http-ctx-target ctx) " HTTP/1.1"))

(def (%ctx->conn (ctx : http-ctx))
  (let ((r (http-ctx-resp ctx)))
    (if (http-response-sink? r) r (open-http-response-sink r))))

(def (%mount-delimited-gateway-features! gw fw)
  ;; 1. Core health & models catalog (Dynamic Config `models` + `http-server`)
  (http-framework-mount! fw
    (make-http-feature-mount 'core-health-models
      config-domain: '(models http-server)
      pull-config: (lambda (_dc) (delimited-gateway-config-snapshot-ref gw))
      on-config-reload: (lambda (_old _new) (delimited-gateway-sync-config-snapshot! gw))
      build-routes:
        (lambda (_cfg)
          (list
            (make-http-route "GET" "/health"
              (lambda (ctx)
                (let* ((hib?  (not (not (delimited-gateway-flag-ref (.@ gw hibernated-atomic)))))
                       (vm    (darwin-vm-pressure-probe (adaptive-desktop-headroom-mib)))
                       (avail (cdr (assq 'avail-ram-mb vm))))
                  (http-ctx-send-json! ctx 200
                    (hash ("status" "ok")
                          ("coord_gpu_mb" 0)
                          ("active_big_max" 1)
                          ("hibernated" hib?)
                          ("max_in_flight_big" (delimited-gateway-counter-ref (.@ gw max-in-flight-atomic)))
                          ("macOS_avail_mb" avail)
                          ("dynamic_config" (delimited-gateway-health-config-summary gw))
                          ("adaptive_actor_pool" (delimited-gateway-adaptive-pool-summary gw))
                          ("l0_morphism_gateway" (l0gw.l0-morphism-gateway-metrics-hash))
                          ("http_framework" (http-framework-telemetry fw)))))))
            (make-http-route "GET" "/v1/models"
              (lambda (ctx)
                (http-ctx-send-json! ctx 200 (delimited-gateway-models-payload gw))))
            (make-http-route "POST" "/v1/models/warm"
              (lambda (ctx)
                (let* ((bd     (http-ctx-body-utf8 ctx))
                       (req    (if (fx> (string-length bd) 0) (http-parse-json-strict bd) (hash)))
                       (m-str  (if req (rc-opt-string req "model" "") ""))
                       (async? (if req (rc-opt-bool req "async" #f) #f)))
                  (if (or (not req) (eq? m-str 'invalid) (eq? async? 'invalid))
                    (http-ctx-send-json! ctx 400 (hash ("error" "invalid-warm-body")))
                    (let-values (((_c slot model-id)
                                  (delimited-gateway-resolve-model-slot gw m-str bd)))
                      (let* ((res  (chat-session-warm-model! gw slot model-id %http-sse-record-fault! async?: async?))
                             (code (if (and async? (equal? (hash-get res "status") "warming")) 202 200)))
                        (http-ctx-send-json! ctx code res)))))))))))
  ;; 2. Dynamic Config, Policy Envelope & Runtime Module Graph Admin routes
  (let ((admin-handler
          (lambda (ctx)
            (let ((res (delimited-gateway-handle-config-route!
                         gw (%ctx->legacy-rl ctx) (http-ctx-body-utf8 ctx) (http-ctx-auth-header ctx))))
              (if res
                (http-ctx-send-json! ctx (car res) (cdr res))
                (http-ctx-send-json! ctx 404 (hash ("error" "not_found"))))))))
    (http-framework-mount! fw
      (make-http-feature-mount 'dynamic-config-admin
        config-domain: 'serving
        on-release: (lambda (_cfg) (stop-delimited-gateway-config-actor! gw))
        build-routes:
          (lambda (_cfg)
            (list
              (make-http-route "*" "/v1/admin/config" admin-handler match-kind: 'prefix)
              (make-http-route "*" "/v1/admin/policy-envelope/" admin-handler match-kind: 'prefix)
              (make-http-route "*" "/v1/idwr/module-graph" admin-handler match-kind: 'prefix))))))
  ;; 3. Lock-free telemetry mount
  (http-framework-mount! fw
    (make-http-feature-mount 'telemetry
      build-routes:
        (lambda (_cfg)
          (list
            (make-http-route "GET" "/v1/telemetry"
              (lambda (ctx) (handle-http-telemetry! gw (%ctx->conn ctx))))))))
  ;; 4. Proof Oracle Cache routes
  (http-framework-mount! fw
    (make-http-feature-mount 'proof-oracle
      build-routes:
        (lambda (_cfg)
          (list
            (make-http-route "POST" "/v1/proof-cache/save"
              (lambda (ctx) (handle-http-proof-cache-save! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx))))
            (make-http-route "POST" "/v1/proof-cache/load"
              (lambda (ctx) (handle-http-proof-cache-load! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx))))))))
  ;; 5. Session Timeline DAG routes
  (http-framework-mount! fw
    (make-http-feature-mount 'session-dag
      build-routes:
        (lambda (_cfg)
          (list
            (make-http-route "GET"  "/v1/sessions/list"
              (lambda (ctx) (handle-http-session-list! gw (%ctx->conn ctx))))
            (make-http-route "GET"  "/v1/sessions/tree"
              (lambda (ctx) (handle-http-session-tree! gw (%ctx->conn ctx) (%ctx->legacy-rl ctx) (http-ctx-body-utf8 ctx))))
            (make-http-route "GET"  "/v1/sessions/audit"
              (lambda (ctx) (handle-http-session-audit! gw (%ctx->conn ctx) (%ctx->legacy-rl ctx) (http-ctx-body-utf8 ctx))))
            (make-http-route "POST" "/v1/sessions/rollback-verified"
              (lambda (ctx)
                (chat-session-revoke-world-epoch!)
                (handle-http-session-rollback-verified! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx))))
            (make-http-route "POST" "/v1/sessions/schedule-plan"
              (lambda (ctx) (handle-http-session-schedule-plan! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx) %with-serialized-big-admission!)))
            (make-http-route "POST" "/v1/sessions/verified-workflow"
              (lambda (ctx) (handle-http-session-verified-workflow! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx) %with-serialized-big-admission!)))
            (make-http-route "POST" "/v1/sessions/diff-snapshots"
              (lambda (ctx) (handle-http-session-diff-snapshots! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx))))
            (make-http-route "POST" "/v1/sessions/reverify-cone"
              (lambda (ctx)
                (chat-session-revoke-world-epoch!)
                (handle-http-session-reverify-cone! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx) %with-serialized-big-admission!)))
            (make-http-route "POST" "/v1/sessions/save"
              (lambda (ctx) (handle-http-session-save! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx))))
            (make-http-route "POST" "/v1/sessions/load"
              (lambda (ctx) (handle-http-session-load! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx))))
            (make-http-route "POST" "/v1/sessions/checkout"
              (lambda (ctx) (handle-http-session-checkout! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx))))
            (make-http-route "POST" "/v1/sessions/compare"
              (lambda (ctx) (handle-http-session-compare! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx))))
            (make-http-route "POST" "/v1/sessions/merge"
              (lambda (ctx) (handle-http-session-merge! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx) %with-serialized-big-admission!)))
            (make-http-route "POST" "/v1/sessions/auto-merge"
              (lambda (ctx) (handle-http-session-auto-merge! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx) %with-serialized-big-admission!)))
            (make-http-route "POST" "/v1/sessions/verified-merge"
              (lambda (ctx) (handle-http-session-verified-merge! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx) %with-serialized-big-admission!)))
            (make-http-route "POST" "/v1/sessions/branch"
              (lambda (ctx) (handle-http-session-branch! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx) %with-serialized-big-admission!)))
            (make-http-route "POST" "/v1/sessions/turn"
              (lambda (ctx) (handle-http-session-turn! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx) %with-serialized-big-admission!)))
            (make-http-route "POST" "/v1/sessions/rewind"
              (lambda (ctx) (handle-http-session-rewind! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx) %with-serialized-big-admission!)))))))
  ;; 6. Canonical OpenAI Chat Completions & SSE streaming mount
  (http-framework-mount! fw
    (make-http-feature-mount 'openai-chat-completions
      config-domain: 'serving
      build-routes:
        (lambda (_cfg)
          (list
            (make-http-route "POST" "/v1/chat/completions"
              (lambda (ctx)
                (let* ((conn   (%ctx->conn ctx))
                       (bd     (http-ctx-body-utf8 ctx))
                       (parsed (if (fx> (string-length bd) +DEFAULT-MAX-HTTP-BODY-BYTES+)
                                 #f
                                 (http-parse-json-strict bd))))
                  (unified-dispatch-canonical-chat!
                    "POST" "/v1/chat/completions" bd parsed
                    (lambda (valid-obj)
                      (if (hash-key? valid-obj "tools")
                        (handle-http-tool-loop! gw conn bd %with-serialized-big-admission!)
                        (%handle-sse-chat! gw conn bd)))
                    (lambda (verdict)
                      (let ((code (route-ingress-verdict-http-status verdict)))
                        (http-ctx-send-json! ctx code
                          (hash ("error" (route-ingress-verdict-error-code verdict))
                                ("message" (route-ingress-verdict-reason verdict)))))))))
              max-body-bytes: +DEFAULT-MAX-HTTP-BODY-BYTES+)))))
  ;; 7. Agentic delimited-control routes + adaptive pool LIFO release hook
  (http-framework-mount! fw
    (make-http-feature-mount 'agent-control
      on-release: (lambda (_cfg) (stop-delimited-gateway-adaptive-pool! gw))
      build-routes:
        (lambda (_cfg)
          (list
            (make-http-route "POST" "/v1/agent/tool-loop"
              (lambda (ctx) (handle-http-tool-loop! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx) %with-serialized-big-admission!)))
            (make-http-route "POST" "/v1/search"
              (lambda (ctx) (handle-http-resilient-search! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx) %with-serialized-big-admission!)))
            (make-http-route "POST" "/v1/fork"
              (lambda (ctx) (handle-http-fork! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx) %with-serialized-big-admission!)))
            (make-http-route "POST" "/v1/hibernate"
              (lambda (ctx) (handle-http-hibernate! gw (%ctx->conn ctx) (http-ctx-body-utf8 ctx) %with-serialized-big-admission!)))
            (make-http-route "POST" "/v1/resume"
              (lambda (ctx) (handle-http-resume! gw (%ctx->conn ctx) %with-serialized-big-admission!)))
            (make-http-route "POST" "/v1/park"
              (lambda (ctx)
                (%with-serialized-big-admission! gw
                  (lambda () (http-ctx-send-json! ctx 200 (chat-session-park! gw)))))))))))

(def (%parse-rl-method-target rl)
  (let* ((n   (if (string? rl) (string-length rl) 0))
         (sp1 (let lp ((i 0))
                (cond ((fx>= i n) #f)
                      ((char=? (string-ref rl i) #\space) i)
                      (else (lp (fx+ i 1)))))))
    (if (not sp1)
      (values "" "")
      (let* ((m   (substring rl 0 sp1))
             (s2  (fx+ sp1 1))
             (sp2 (let lp ((i s2))
                    (cond ((fx>= i n) n)
                          ((char=? (string-ref rl i) #\space) i)
                          (else (lp (fx+ i 1)))))))
        (values m (substring rl s2 sp2))))))

(def (dispatch-openai-sse-parsed-request! gw conn rl bd auth-hdr)
  (let-values (((method target) (%parse-rl-method-target rl)))
    (http-framework-dispatch-raw!
      (.@ gw framework-server)
      method target bd (if (string? auth-hdr) auth-hdr "") conn
      ext-send!: (lambda (st obj) (http-send-json! conn st obj))
      enforce-running?: #f)))

(def (dispatch-openai-sse-http-request! gw req resp)
  (let* ((sink   (open-http-response-sink resp))
         (method (host-http-request-method req))
         (target (host-http-request-target req))
         (auth   (host-http-request-header req "authorization" ""))
         (body   (host-http-request-read-body-utf8 req +DEFAULT-MAX-HTTP-BODY-BYTES+))
         (done   (make-completion 'kont-http-req-done))
         (res    (delimited-gateway-dispatch-client-actor!
                   gw
                   (lambda ()
                     (try
                       (http-framework-dispatch-raw!
                         (.@ gw framework-server)
                         method target body auth sink
                         ext-send!: (lambda (st obj) (http-send-json! sink st obj))
                         enforce-running?: #f)
                       (finally (completion-try-post! done #t)))))))
    (if (eq? res #t)
      (completion-wait! done)
      (with-catch %http-sse-record-fault!
        (lambda ()
          (http-send-json! sink "503 Service Unavailable"
            (hash ("error" "adaptive_actor_pool_backpressure"))))))))

(def (attach-openai-sse-gateway-actors! gw) (start-delimited-gateway-config-actor! gw) (start-delimited-gateway-adaptive-pool! gw) gw)
(def (detach-openai-sse-gateway-actors! gw) (stop-delimited-gateway-adaptive-pool! gw) (stop-delimited-gateway-config-actor! gw))

(def (start-openai-sse-gateway! gw)
  (start-delimited-gateway-config-actor! gw)
  (start-delimited-gateway-adaptive-pool! gw)
  (let* ((fw   (.@ gw framework-server))
         (dmux (.@ fw dynamic-mux)))
    ;; Route live Gerbil `:std/net/http/server` connections through the gateway's
    ;; adaptive actor pool -> compiled framework `ServerMux`.
    (host-http-dynamic-mux-set-handler!
      dmux
      (lambda (req resp) (dispatch-openai-sse-http-request! gw req resp)))
    (http-framework-start! fw listen-port: (.@ gw http-port))
    (delimited-gateway-flag-set! (.@ gw srv-atomic) (atomic-box-ref (.@ fw httpd-box) (memory-order acquire)))
    (delimited-gateway-flag-set! (.@ gw run-atomic) #t)
    gw))

;; Strict Drain-Before-Stop LIFO shutdown via `HttpFrameworkServer.`:
;;   1. Flip `run-atomic` -> `#f`;
;;   2. Stop framework (`phase -> 'stopped`, drain Gerbil `:std/net/http/server`,
;;      then invoke all mounted module `on-release` hooks in LIFO order:
;;      `agent-control` stops adaptive pool -> `dynamic-config-admin` stops config actor).
(def (stop-openai-sse-gateway! gw)
  (delimited-gateway-flag-set! (.@ gw run-atomic) #f)
  (atomic-box-take! (.@ gw srv-atomic))
  (http-framework-stop! (.@ gw framework-server))
  ;; Defensive idempotent cleanup if gateway actors were attached without framework start
  (stop-delimited-gateway-adaptive-pool! gw)
  (stop-delimited-gateway-config-actor! gw))
