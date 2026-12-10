;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/decision-head-adapter
;;; Feature:   Modular 5-route OpenAI live profile-driven Decision-Head HTTP
;;;            adapter facade re-exporting native `:std/sync/atomic` &
;;;            `:std/sync/mutex-guard` runtime lifecycle (`decision-head-runtime.ss`),
;;;            fail-closed Tier-Zero/Tier-One/Tier-Two & 120Hz VSync chat
;;;            execution (`decision-head-eval.ss`), pre-SSE validated HTTP/SSE
;;;            routing, tracked CLOS-MOP `DecisionHeadAdapterEngine.`,
;;;            `DecisionHeadTelemetryCollector.`, and `DecisionHeadServingPipeline.`.
;;;
;;; Strictly ZERO direct C/FFI imports, ZERO raw `mutex-lock!`, ZERO `:t`/`Any`.

(import :std/net/http/server
        :std/time/timeout
        :std/sync/atomic
        (only-in :clan/poo/object .def .call)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/runtime/config/cli-bridge
        :tao3k/kontinuum/runtime/residency/post-bandwidth-wave-arbiter
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/http-plane/epistemic-wire-codec
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-bridge
        :tao3k/kontinuum/server/http-plane/decision-head-runtime
        :tao3k/kontinuum/server/http-plane/decision-head-eval
        :tao3k/kontinuum/server/kv-tiering-plane/memory-governor
        :tao3k/kontinuum/server/scheduler-plane/residency-wave-guard)

(export
  (import: :tao3k/kontinuum/server/http-plane/decision-head-runtime)
  (import: :tao3k/kontinuum/server/http-plane/decision-head-eval)
  try-serve-decision-head-request!
  make-live-decision-head-http-mux
  start-live-decision-head-http-server!
  DecisionHeadAdapterEngine.
  DecisionHeadTelemetryCollector.
  DecisionHeadValidationStage.
  DecisionHeadEvalStage.
  DecisionHeadServingPipeline.)

;; Live HTTP/SSE entrypoint invoked inside `kontinuum-serve.ss` `handle-generate`.
;; Validates `decision_request` BEFORE opening SSE headers so malformed payloads
;; return clean HTTP 400 JSON without ever touching `rt.mu`.
(def (%emit-decision-head-payload! (resp : ResponseHandler)
                                   (is-chat? : :boolean)
                                   (stream? : :boolean)
                                   (req-id : :string)
                                   (model-name : :string)
                                   payload
                                   (writer-opt #f)) => :void
  (let ((writer (or writer-opt (and stream? (begin-sse-stream! resp)))))
    (if writer
      (let* ((kont      (json-get payload "kontinuum"))
             (dh-m      (and (hash-table? kont) (json-get kont "decision_head")))
             (streamed? (and (hash-table? dh-m) (eq? (json-get dh-m "l2_streamed") #t)))
             (usage     (json-get payload "usage")))
        (unless streamed?
          (let* ((choices (json-get payload "choices"))
                 (c0      (and (pair? choices) (car choices)))
                 (text    (if is-chat?
                            (or (and (hash-table? c0)
                                     (hash-table? (json-get c0 "message"))
                                     (json-get (json-get c0 "message") "content"))
                                "")
                            (or (and (hash-table? c0) (json-get c0 "text")) ""))))
            (write-sse-chunk! writer req-id text model-name 0 is-chat?)))
        (write-sse-meta-chunk! writer req-id 'stop kont model-name usage 0 is-chat?)
        (write-sse-done! writer))
      (write-json-response! resp OK payload)))
  (void))

(def (%dh-gpu-admissible-now? (rt : live-decision-head-runtime)) => :boolean
  (let* ((rwg-bud (residency-wave-guard-snapshot-budget))
         (rwg-ok? (residency-wave-budget-admit-gpu-wave? rwg-bud))
         (mg-ok?  (memory-governor-admit-allowed?)))
    (and (not (live-decision-head-runtime-hibernated? rt))
         (and (live-decision-head-runtime-sess rt) #t)
         (post-bandwidth-arbiter-gpu-admissible? mg-ok? rwg-ok? (not rwg-ok?)))))

;; Live HTTP/SSE entrypoint invoked inside `kontinuum-serve.ss` `handle-generate`.
;; RT-142: Validates `decision_request`, tries 0-GPU Tier-0 collapse first, and
;; checks GPU/breaker/hibernation admission BEFORE committing HTTP 200 SSE headers.
(def (try-serve-decision-head-request! (resp : ResponseHandler)
                                       (is-chat? : :boolean)
                                       (stream? : :boolean)
                                       (req-id : :string)
                                       (model-name : :string)
                                       obj
                                       (req-session-id #f)
                                       (rt-opt #f)
                                       (zero-gpu-only? : :boolean := #f)) => :boolean
  (let ((dreq (and (hash-table? obj) (json-get obj "decision_request"))))
    (if (not (hash-table? dreq))
      #f
      (let ((rt (if (live-decision-head-runtime? rt-opt)
                  rt-opt
                  (default-live-decision-head-runtime))))
        (if (or (not (live-decision-head-runtime? rt))
                (live-decision-head-runtime-closed? rt))
          (if zero-gpu-only?
            #f
            (begin
              (write-openai-error! resp Bad-Request
                "No DecisionHead is mounted for the active model profile"
                "invalid_request_error"
                "decision_head_not_mounted")
              #t))
          (let ((verr (decision-head-validate-request dreq)))
            (if verr
              (if zero-gpu-only?
                #f
                (begin
                  (decision-head-runtime-record-rejection! rt)
                  (write-openai-error! resp Bad-Request
                    verr
                    "invalid_request_error"
                    "invalid_decision_request")
                  #t))
              (let ((l0-payload (try-evaluate-live-decision-head-zero-gpu!
                                  rt req-id model-name is-chat? dreq req-session-id)))
                (cond
                  (l0-payload
                   (when zero-gpu-only?
                     (residency-wave-guard-record-zero-gpu-save!)
                     (.call (default-post-bandwidth-wave-arbiter) record-zero-gpu-rescue!))
                   (%emit-decision-head-payload! resp is-chat? stream? req-id model-name l0-payload #f)
                   #t)
                  (zero-gpu-only?
                   #f)
                  ((not (%dh-gpu-admissible-now? rt))
                   (decision-head-runtime-record-rejection! rt)
                   (.call (default-post-bandwidth-wave-arbiter) record-sse-precheck-deny!)
                   (write-openai-error! resp Service-Unavailable
                     "DecisionHead GPU evaluation denied by ResidencyWaveGuard/CircuitBreaker before SSE commit"
                     "server_error"
                     "memory_budget_exceeded")
                   #t)
                  (else
                   (let* ((writer  (and stream? (begin-sse-stream! resp)))
                          (payload (evaluate-live-decision-head-request!
                                     rt req-id model-name is-chat? dreq req-session-id writer)))
                     (%emit-decision-head-payload! resp is-chat? stream? req-id model-name payload writer)
                     #t)))))))))))

;; Sealed 5-Route OpenAI Live HTTP Server Mux over `live-decision-head-runtime`.
;; HTTP 400 validation failures increment `rejected-count` atomically without
;; acquiring `rt.mu` so invalid requests never stall behind GPU execution.
(def (make-live-decision-head-http-mux (rt : live-decision-head-runtime)) => ServerMux
  (let ((seq (make-atomic-fxbox 0))
        (mname (live-decision-head-runtime-model-name rt)))
    (def (handle-health (_req : Request) (resp : ResponseHandler))
      (poll-serve-dynamic-config-throttled!)
      (write-json-response! resp OK
        (hash ("status" "ok")
              ("model" mname)
              ("admitted_routes" 5)
              ("decision_head" (live-decision-head-runtime-telemetry rt)))))
    (def (handle-models (_req : Request) (resp : ResponseHandler))
      (ResponseHandler-write! resp OK '(("Content-Type" . "application/json"))
                              (encode-openai-model-list-json-u8 mname (now-epoch-s) "kontinuum")))
    (def (handle-metrics (_req : Request) (resp : ResponseHandler))
      (poll-serve-dynamic-config-throttled!)
      (write-json-response! resp OK
        (hash ("model" mname)
              ("decision_head" (live-decision-head-runtime-telemetry rt)))))
    (def (handle-gen (is-chat? : :boolean))
      (lambda ((req : Request) (resp : ResponseHandler))
        (poll-serve-dynamic-config-throttled!)
        (if (live-decision-head-runtime-closed? rt)
          (write-openai-error! resp Service-Unavailable
            "DecisionHead runtime is shut down"
            "server_error"
            "server_shutting_down")
          (let* ((obj (read-request-json req))
                 (err (validate-canonical-generate-request obj)))
            (if err
              (begin
                (decision-head-runtime-record-rejection! rt)
                (write-openai-error! resp Bad-Request err "invalid_request_error" "canonical_entrypoint_contract_violation"))
              (let* ((n       (atomic-fxbox-fetch-add! seq 1 (memory-order relaxed)))
                     (req-id  (string-append "kont-dh-" (number->string n)))
                     (stream? (eq? (json-get obj "stream") #t))
                     (sid     (json-get obj "session_id")))
                (unless (or (try-serve-causal-ir-request!
                              resp is-chat? stream? req-id mname obj rt
                              live-decision-head-runtime-head
                              live-decision-head-runtime-sess
                              live-decision-head-runtime-mu)
                            (try-serve-decision-head-request! resp is-chat? stream? req-id mname obj sid rt))
                  (if (not (%dh-gpu-admissible-now? rt))
                    (begin
                      (decision-head-runtime-record-rejection! rt)
                      (.call (default-post-bandwidth-wave-arbiter) record-fail-closed-503!)
                      (write-openai-error! resp Service-Unavailable
                        "GPU chat fallback denied by ResidencyWaveGuard/CircuitBreaker"
                        "server_error"
                        "memory_budget_exceeded"))
                    (decision-head-generate-chat! rt req-id mname is-chat? stream? resp obj)))))))))
    (new-static-mux
      path: (assert-admitted-server-route! "/health") (new-closure-handler handle-health)
      path: (assert-admitted-server-route! "/v1/models") (new-closure-handler handle-models)
      path: (assert-admitted-server-route! "/metrics") (new-closure-handler handle-metrics)
      path: (assert-admitted-server-route! "/v1/chat/completions") (new-closure-handler (handle-gen #t))
      path: (assert-admitted-server-route! "/v1/completions") (new-closure-handler (handle-gen #f)))))

;; Start a live `:std/net/http/server` bound to `127.0.0.1:<port>` on the sealed 5 routes.
(def (start-live-decision-head-http-server! (model-dir : :string)
                                            (port-num : :fixnum)
                                            (dtype-req : :string := "q4_0")
                                            (max-seq : :fixnum := 4096))
  (let ((rt (open-live-decision-head-runtime model-dir #f dtype-req max-seq)))
    (unless (live-decision-head-runtime? rt)
      (error "start-live-decision-head-http-server!: failed to mount DecisionHead runtime" model-dir))
    (set-default-live-decision-head-runtime! rt)
    (let ((httpd (new-http-server
                   (ServerConfig
                     mux: (make-live-decision-head-http-mux rt)
                     log: (make-quiet-http-log-sink)
                     listen: (list (string-append "inet4:127.0.0.1:" (number->string port-num)))
                     max-connections: 128
                     request-timeout: (IOTimeout 30)
                     response-timeout: (IOTimeout 120)))))
      (Server-start! httpd)
      (values httpd rt))))

;; ============================================================================
;; POO / Tracked CLOS-MOP & `Std.Pipelines` Surface
;; ============================================================================

(.def (DecisionHeadAdapterEngine. self [AlgorithmEngineBase.])
  feature-name:           'decision-head-adapter-sync-lifecycle
  implementation-name:    'modular-native-atomic-and-mutex-guard-decision-head-adapter
  zero-ulp-exact?:        #t
  validate-request:       decision-head-validate-request
  score-bounds-valid?:    decision-head-score-bounds-valid?
  clamp-chat-slice-us:    decision-head-clamp-vsync-chat-slice-us
  encode-policy-state:    decision-head-runtime-policy-state-encode
  telemetry:              (lambda () (live-decision-head-runtime-telemetry (default-live-decision-head-runtime))))

(defmethod/tracked (engine-contract-admissible? (eng (prototype DecisionHeadAdapterEngine.)) ctx)
  (qualifier contract-and)
  (let* ((d-pair   (and (list? ctx) (assq 'decision-request ctx)))
         (s-pair   (and (list? ctx) (assq 'score-bounds ctx)))
         (sl-pair  (and (list? ctx) (assq 'raw-slice-us ctx)))
         (raw-us   (if (and sl-pair (fixnum? (cdr sl-pair))) (cdr sl-pair) 1000))
         (clamped  (decision-head-clamp-vsync-chat-slice-us raw-us)))
    (and (fx>= clamped 800)
         (fx<= clamped 1500)
         (or (not d-pair)
             (not (decision-head-validate-request (cdr d-pair))))
         (or (not s-pair)
             (let ((sb (cdr s-pair)))
               (and (list? sb)
                    (fx= (length sb) 3)
                    (apply decision-head-score-bounds-valid? sb)))))))

(defmethod/tracked (engine-capabilities (eng (prototype DecisionHeadAdapterEngine.)))
  (qualifier policy-append)
  '(native-atomic-lockfree-counters
    lockfree-http-rejection-accounting
    exact-once-cas-policy-epoch-sync
    native-mutex-guard-runtime-lifecycle
    fault-isolated-exact-once-shutdown
    closed-guarded-chat-packstore-and-fences
    fail-closed-request-and-bounds-firewall
    vsync-paced-interruptible-chat-decode))

(defmethod/tracked (engine-specialize (eng (prototype DecisionHeadAdapterEngine.))
                                      (regime (prototype PostBandwidthServingRegime.)))
  (list (cons 'mode 'lockfree-tier-zero-and-vsync-paced-decision-head)
        (cons 'vsync-min-slice-us 800)
        (cons 'vsync-max-slice-us 1500)
        (cons 'native-sync-convergence? #t)))

(defmethod/tracked (engine-specialize (eng (prototype DecisionHeadAdapterEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'cold-novelty-bounded-vsync-decision-head)
        (cons 'vsync-min-slice-us 800)
        (cons 'vsync-max-slice-us 1500)
        (cons 'native-sync-convergence? #t)))

(.def (DecisionHeadTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name:        'decision-head-adapter-telemetry
  implementation-name: 'atomic-decision-head-adapter-telemetry-collector
  collect:             (lambda () (live-decision-head-runtime-telemetry (default-live-decision-head-runtime))))

(define-pipeline-stage DecisionHeadValidationStage. (GuardStageMixin.)
  (feature: 'decision-head-validation-stage)
  (implementation: 'guard-stage-fail-closed-request-and-bounds-firewall)
  (stage-name: 'decision-head-request-validation)
  (guard: (ctx)
    (let ((d-pair (and (list? ctx) (assq 'decision-request ctx)))
          (s-pair (and (list? ctx) (assq 'score-bounds ctx))))
      (and (or (not d-pair) (not (decision-head-validate-request (cdr d-pair))))
           (or (not s-pair)
               (let ((sb (cdr s-pair)))
                 (and (list? sb) (fx= (length sb) 3)
                      (apply decision-head-score-bounds-valid? sb)))))))
  (step: (ctx _escape!)
    (cons (cons 'request-validated #t)
          (if (list? ctx) ctx '()))))

(define-pipeline-stage DecisionHeadEvalStage. (GuardStageMixin.)
  (feature: 'decision-head-vsync-pacing-stage)
  (implementation: 'guard-stage-vsync-chat-slice-clamp)
  (stage-name: 'decision-head-vsync-pacing)
  (guard: (ctx)
    (let* ((sl-pair (and (list? ctx) (assq 'raw-slice-us ctx)))
           (raw-us  (if (and sl-pair (fixnum? (cdr sl-pair))) (cdr sl-pair) 1000)))
      (fixnum? raw-us)))
  (step: (ctx _escape!)
    (let* ((sl-pair (and (list? ctx) (assq 'raw-slice-us ctx)))
           (raw-us  (if (and sl-pair (fixnum? (cdr sl-pair))) (cdr sl-pair) 1000))
           (clamped (decision-head-clamp-vsync-chat-slice-us raw-us)))
      (cons (cons 'vsync-chat-slice-us clamped)
            (if (list? ctx) ctx '())))))

(define-composed-pipeline DecisionHeadServingPipeline.
  (feature: 'decision-head-composed-serving-pipeline)
  (implementation: 'validation-and-vsync-guarded-decision-head-pipeline)
  (stages: DecisionHeadValidationStage. DecisionHeadEvalStage.))
