;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 43: OpenAI-Compatible HTTP/1.1 + SSE & Delimited-Control Gateway
;;; (`server/delimited-control/http-sse.ss`, `+http-sse`, `REQ-IDWR-35..40`).
;;;   Runs in the 0-MB-GPU Coordinator OS process with concurrent TCP accept,
;;;   mutex-serialized single-active-big-MoE admission (`max_in_flight_big == 1`),
;;;   pre-first-byte OS `SIGKILL` transparent self-healing on `/v1/chat/completions`,
;;;   and modular agentic routes (`http-agent-routes.ss`):
;;;     - `GET  /health`, `GET /v1/models`, `GET /v1/telemetry` (lock-free!)
;;;     - `POST /v1/chat/completions` (SSE + commit barrier + disconnect abort + SIGKILL heal + `stream: false` + auto `"tools"`)
;;;     - `POST /v1/park`, `/v1/fork`, `/v1/hibernate`, `/v1/resume`, `/v1/agent/tool-loop`, `/v1/search`

(import (only-in :tao3k/kontinuum/std/ops/clock now-epoch-s)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-http-server-make-static-mux host-http-server-start! host-http-server-stop!
                 host-http-request-method host-http-request-target host-http-request-header
                 host-http-request-read-body-utf8 host-transport-localhost4 host-transport-inet-address)
        (only-in :clan/poo/object .def .o .@)
        :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/server/idwr-mesh/remote-moe-worker-client
                 adaptive-desktop-headroom-mib darwin-vm-pressure-probe)
        (only-in :tao3k/kontinuum/std/algorithms/breaker-birth-and-sse-framing-policy sse-stream-header-action)
        :tao3k/kontinuum/server/delimited-control/features/http-sse/objects
        :tao3k/kontinuum/server/wire/route-contract
        (except-in :tao3k/kontinuum/server/wire/features/route-dispatch/interface Feature)
        :tao3k/kontinuum/server/delimited-control/resilient-search
        :tao3k/kontinuum/server/delimited-control/checkpoint
        :tao3k/kontinuum/server/delimited-control/streaming
        :tao3k/kontinuum/server/delimited-control/session-timeline
        :tao3k/kontinuum/server/delimited-control/proof-ledger
        :tao3k/kontinuum/server/delimited-control/gateway-dynamic-config
        :tao3k/kontinuum/server/delimited-control/chat-session-orchestrator
        :tao3k/kontinuum/server/delimited-control/http-agent-routes
        :tao3k/kontinuum/server/delimited-control/http-session-routes
        :tao3k/kontinuum/server/delimited-control/http-proof-routes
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
  run-atomic:               #f
  barrier-armed-atomic:     #f
  disconnect-aborts-atomic: #f
  tokens-saved-atomic:      #f
  last-disconn-sent-atomic: #f
  last-accel-telem-atomic:  #f)

(def (make-openai-sse-gateway p-http-port p-session p-plane p-tok-gemma p-tok-qwen
                              dynamic-config: (p-dynamic-config #f)
                              admin-token:    (p-admin-token #f))
  ;; Eagerly allocate every synchronization primitive BEFORE building the POO
  ;; instance and materialize all sync slots once before returning `gw` so
  ;; multi-thousand-Actor Actor-Fanout first-touch never races on lazy `clan/poo`
  ;; slot memoization across OS cores.
  (let* ((dc-rt       (make-delimited-gateway-config-runtime p-dynamic-config))
         (dc-snap     (build-delimited-gateway-config-snapshot dc-rt))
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
             run-atomic:               run-a
             barrier-armed-atomic:     bar-a
             disconnect-aborts-atomic: dis-a
             tokens-saved-atomic:      tok-a
             last-disconn-sent-atomic: lds-a
             last-accel-telem-atomic:  acc-a)))
    ;; Force-materialize all hot POO sync slots once before cross-core publication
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
    (.@ gw run-atomic)
    (.@ gw barrier-armed-atomic)
    (.@ gw disconnect-aborts-atomic)
    (.@ gw tokens-saved-atomic)
    (.@ gw last-disconn-sent-atomic)
    (.@ gw last-accel-telem-atomic)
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
             (effort-w (fxmax 0 effort-r))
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
                          gw req plan max-toks temp think? effort-w %http-sse-record-fault!))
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
                          (let-values (((pt ct fr)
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
                                          %http-sse-record-fault!)))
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
                                                           ("total_tokens" (+ pt ct))))))
                                    (http-send-sse-done! conn)))))))))))))))))))))

(def (dispatch-openai-sse-parsed-request! gw conn rl bd auth-hdr)
  (with-catch
    (lambda (e)
      (unless (http-sse-started? conn)
        (with-catch %http-sse-record-fault!
          (lambda ()
            (http-send-json! conn "500 Internal Server Error"
              (hash ("error" (let ((os (open-output-string))) (display-exception e os) (get-output-string os)))))))))
    (lambda ()
        (cond
         ((rc-http-request-line-match? rl "GET" "/health")
                (let* ((hib?  (not (not (delimited-gateway-flag-ref (.@ gw hibernated-atomic)))))
                       (vm    (darwin-vm-pressure-probe (adaptive-desktop-headroom-mib)))
                       (avail (cdr (assq 'avail-ram-mb vm))))
                  (http-send-json! conn "200 OK"
                    (hash ("status" "ok")
                          ("coord_gpu_mb" 0)
                          ("active_big_max" 1)
                          ("hibernated" hib?)
                          ("max_in_flight_big" (delimited-gateway-counter-ref (.@ gw max-in-flight-atomic)))
                          ("macOS_avail_mb" avail)
                          ("dynamic_config" (delimited-gateway-health-config-summary gw))
                          ("adaptive_actor_pool" (delimited-gateway-adaptive-pool-summary gw))))))
               ((rc-http-request-line-match? rl "GET" "/v1/models")
                (http-send-json! conn "200 OK"
                  (delimited-gateway-models-payload gw)))
               ((rc-http-request-line-match? rl "POST" "/v1/models/warm")
                (let* ((req    (if (fx> (string-length bd) 0) (http-parse-json-strict bd) (hash)))
                       (m-str  (if req (rc-opt-string req "model" "") ""))
                       (async? (if req (rc-opt-bool req "async" #f) #f)))
                  (if (or (not req) (eq? m-str 'invalid) (eq? async? 'invalid))
                    (http-send-json! conn "400 Bad Request" (hash ("error" "invalid-warm-body")))
                    (let-values (((_c slot model-id)
                                  (delimited-gateway-resolve-model-slot gw m-str bd)))
                      ;; Silence preemptible warm: NEVER hold gateway big-admission lock so live
                      ;; `/v1/chat/completions` turns reach the worker immediately and preempt Phase 2!
                      (let* ((res  (chat-session-warm-model! gw slot model-id %http-sse-record-fault! async?: async?))
                             (code (if (and async? (equal? (hash-get res "status") "warming"))
                                     "202 Accepted"
                                     "200 OK")))
                        (http-send-json! conn code res))))))
               ((delimited-gateway-handle-config-route! gw rl bd auth-hdr)
                => (lambda (res)
                     (http-send-json! conn (car res) (cdr res))))
               ((rc-http-request-line-match? rl "GET" "/v1/telemetry")
                (handle-http-telemetry! gw conn))
               ((rc-http-request-line-match? rl "GET" "/v1/sessions/list")
                (handle-http-session-list! gw conn))
               ((rc-http-request-line-match? rl "GET" "/v1/sessions/tree")
                (handle-http-session-tree! gw conn rl bd))
               ((rc-http-request-line-match? rl "GET" "/v1/sessions/audit")
                (handle-http-session-audit! gw conn rl bd))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/rollback-verified")
                (chat-session-revoke-world-epoch!)
                (handle-http-session-rollback-verified! gw conn bd))
               ((rc-http-request-line-match? rl "POST" "/v1/proof-cache/save")
                (handle-http-proof-cache-save! gw conn bd))
               ((rc-http-request-line-match? rl "POST" "/v1/proof-cache/load")
                (handle-http-proof-cache-load! gw conn bd))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/schedule-plan")
                (handle-http-session-schedule-plan! gw conn bd %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/verified-workflow")
                (handle-http-session-verified-workflow! gw conn bd %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/diff-snapshots")
                (handle-http-session-diff-snapshots! gw conn bd))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/reverify-cone")
                (chat-session-revoke-world-epoch!)
                (handle-http-session-reverify-cone! gw conn bd %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/save")
                (handle-http-session-save! gw conn bd))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/load")
                (handle-http-session-load! gw conn bd))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/checkout")
                (handle-http-session-checkout! gw conn bd))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/compare")
                (handle-http-session-compare! gw conn bd))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/merge")
                (handle-http-session-merge! gw conn bd %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/auto-merge")
                (handle-http-session-auto-merge! gw conn bd %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/verified-merge")
                (handle-http-session-verified-merge! gw conn bd %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/branch")
                (handle-http-session-branch! gw conn bd %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/turn")
                (handle-http-session-turn! gw conn bd %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/rewind")
                (handle-http-session-rewind! gw conn bd %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/chat/completions")
                (let ((parsed (if (fx> (string-length bd) +DEFAULT-MAX-HTTP-BODY-BYTES+)
                                #f
                                (http-parse-json-strict bd))))
                  (unified-dispatch-canonical-chat!
                    "POST" "/v1/chat/completions" bd parsed
                    (lambda (valid-obj)
                      (if (hash-key? valid-obj "tools")
                        (handle-http-tool-loop! gw conn bd %with-serialized-big-admission!)
                        (%handle-sse-chat! gw conn bd)))
                    (lambda (verdict)
                      (let ((st-line (case (route-ingress-verdict-http-status verdict)
                                       ((413) "413 Payload Too Large")
                                       ((503) "503 Service Unavailable")
                                       ((404) "404 Not Found")
                                       (else  "400 Bad Request"))))
                        (http-send-json! conn st-line
                          (hash ("error" (route-ingress-verdict-error-code verdict))
                                ("message" (route-ingress-verdict-reason verdict)))))))))
               ((rc-http-request-line-match? rl "POST" "/v1/agent/tool-loop")
                (handle-http-tool-loop! gw conn bd %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/search")
                (handle-http-resilient-search! gw conn bd %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/fork")
                (handle-http-fork! gw conn bd %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/hibernate")
                (handle-http-hibernate! gw conn bd %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/resume")
                (handle-http-resume! gw conn %with-serialized-big-admission!))
               ((rc-http-request-line-match? rl "POST" "/v1/park")
                (%with-serialized-big-admission! gw
                  (lambda ()
                    (http-send-json! conn "200 OK" (chat-session-park! gw)))))
               (else
                (http-send-json! conn "404 Not Found" (hash ("error" "not_found"))))))))

(def (dispatch-openai-sse-http-request! gw req resp)
  (let* ((sink   (open-http-response-sink resp))
         (method (host-http-request-method req))
         (target (host-http-request-target req))
         (rl     (string-append method " " target " HTTP/1.1"))
         (auth   (host-http-request-header req "authorization" ""))
         (body   (host-http-request-read-body-utf8 req +DEFAULT-MAX-HTTP-BODY-BYTES+))
         (done   (make-completion 'kont-http-req-done))
         (res    (delimited-gateway-dispatch-client-actor!
                   gw
                   (lambda ()
                     (try
                       (dispatch-openai-sse-parsed-request! gw sink rl body auth)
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
  (let* ((port  (.@ gw http-port))
         (mux   (host-http-server-make-static-mux
                  (list (cons 'rest (cons "/" (lambda (req resp)
                                                (dispatch-openai-sse-http-request! gw req resp)))))))
         (httpd (host-http-server-start!
                  mux: mux
                  listen: (list (host-transport-inet-address host-transport-localhost4 port))
                  request-timeout-s: 60
                  response-timeout-s: 600)))
    (delimited-gateway-flag-set! (.@ gw srv-atomic) httpd)
    (delimited-gateway-flag-set! (.@ gw run-atomic) #t)
    gw))

;; Strict Drain-Before-Stop shutdown via native `:std/net/http/server`:
;;   1. Flip `run-atomic` -> `#f`;
;;   2. Stop HTTP server (drains listeners & active handlers cleanly);
;;   3. Close & drain adaptive pool (`'closed` fail-closed), then stop config Actor.
(def (stop-openai-sse-gateway! gw)
  (delimited-gateway-flag-set! (.@ gw run-atomic) #f)
  (let ((httpd (atomic-box-take! (.@ gw srv-atomic))))
    (when httpd
      (with-catch %http-sse-record-fault! (lambda () (host-http-server-stop! httpd)))))
  (stop-delimited-gateway-adaptive-pool! gw)
  (stop-delimited-gateway-config-actor! gw))
