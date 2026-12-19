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

(import (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-command-line host-process-handle-status)
        (only-in :tao3k/kontinuum/std/ops/clock now-epoch-s)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-http-server-make-static-mux host-http-server-start! host-http-server-stop!
                 host-http-request-method host-http-request-target host-http-request-header
                 host-http-request-read-body-utf8 host-transport-localhost4 host-transport-inet-address)
        (only-in :clan/poo/object .def .o .@)
        :std/sync/atomic
        :std/sync/completion
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/epistemic-engine-base
        :tao3k/kontinuum/server/idwr-mesh/remote-moe-worker-client
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc-client remote-moe-full-warm!)
        (only-in :tao3k/kontinuum/std/algorithms/breaker-birth-and-sse-framing-policy sse-stream-header-action)
        :tao3k/kontinuum/server/idwr-mesh/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/wire/route-contract
        (except-in :tao3k/kontinuum/server/wire/features/route-dispatch/interface Feature)
        :tao3k/kontinuum/server/delimited-control/control-plane
        :tao3k/kontinuum/server/delimited-control/resilient-search
        :tao3k/kontinuum/server/delimited-control/checkpoint
        :tao3k/kontinuum/server/delimited-control/streaming
        :tao3k/kontinuum/server/delimited-control/session-timeline
        :tao3k/kontinuum/server/delimited-control/proof-ledger
        :tao3k/kontinuum/server/delimited-control/gateway-dynamic-config
        :tao3k/kontinuum/server/delimited-control/stratum-graph-wire
        :tao3k/kontinuum/server/delimited-control/epistemic-collapse-gateway
        :tao3k/kontinuum/server/delimited-control/http-agent-routes
        :tao3k/kontinuum/server/delimited-control/http-session-routes
        :tao3k/kontinuum/server/delimited-control/http-proof-routes
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close!)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 atomic-box-update! atomic-box-update/old! atomic-box-try-set-once! atomic-box-take!))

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

(def (idwr-openai-sse-admitted? h200 m200 s200 chunks done-ok barrier-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-openai-sse-admitted
         h200 m200 s200 chunks done-ok barrier-ok max-ab coord-gpu nan)))

(def (idwr-sse-disconnect-abort-admitted? req-toks sent-before abort-trig saved-toks
                                          healthy-after max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-sse-disconn-abort-admitted
         req-toks sent-before abort-trig saved-toks healthy-after max-ab coord-gpu nan)))

(def (idwr-multiclient-serving-admitted? conc-clients comp-clients max-inflight
                                         nonstream-ok fork-ok hib-res-ok
                                         max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-multiclient-serving-admitted
         conc-clients comp-clients max-inflight nonstream-ok fork-ok hib-res-ok
         max-ab coord-gpu nan)))

(def (idwr-http-tool-loop-admitted? pre-chunks park-ab park-reclaim tool-ok
                                    post-chunks done-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-http-tool-loop-admitted
         pre-chunks park-ab park-reclaim tool-ok post-chunks done-ok
         max-ab coord-gpu nan)))

(def (idwr-http-resilient-search-admitted? explored pruned saved sigkill-rec
                                           zero-500 done-ok max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-http-resilient-search-admitted
         explored pruned saved sigkill-rec zero-500 done-ok
         max-ab coord-gpu nan)))

(def (idwr-http-chat-resilience-admitted? sigkill-rec zero-500 chunks done-ok
                                          tel-200 tel-heal max-ab coord-gpu nan)
  (= 1 (c-kont-idwr-http-chat-resilience-admitted
         sigkill-rec zero-500 chunks done-ok tel-200 tel-heal
         max-ab coord-gpu nan)))

(.def (IdwrOpenAiSseGateway. self [EpistemicEngine.])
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

(def (%ensure-worker-alive! gw)
  ;; Pre-first-byte OS SIGKILL self-healing guard for `/v1/chat/completions` & `/v1/models/warm`:
  ;; Probes the Worker socket (with one immediate retry for transient accept startup races);
  ;; if dead, closes the parent pipe BEFORE reaping (`SB-28a`, zero parent-pipe EOF deadlock!)
  ;; and cold-boots a fresh Worker OS PID transparently!
  (let* ((sess   (.@ gw session))
         (eng    (.@ gw search-eng))
         (client (atomic-box-ref (.@ sess client-box)))
         (probe! (lambda ()
                   (and client
                        (with-catch %http-sse-record-fault-false!
                          (lambda () (pair? (remote-moe-stats client)))))))
         (alive? (or (probe!) (probe!))))
    (unless alive?
      (let ((old-proc (atomic-box-take! (.@ sess proc-box)))
            (new-port (atomic-box-update/old! (.@ eng next-port-box) (lambda (cur) (+ cur 1)))))
        (when old-proc
          ;; `SB-28a`: Close parent stdin pipe FIRST so worker EOF watchdog exits cleanly before reap!
          (with-catch %http-sse-record-fault! (lambda () (host-port-close! old-proc)))
          (with-catch %http-sse-record-fault! (lambda () (host-process-handle-status old-proc))))
        (atomic-box-take! (.@ sess client-box))
        (session-open-worker! sess (car (host-process-command-line)) new-port)
        (atomic-box-update! (.@ eng crashes-recovered-box) (lambda (cur) (+ cur 1)))
        (atomic-box-set! (.@ eng resumed-ok-box) 1)))))

(def (%extract-chat-turns-wire req fallback-body)
  ;; Serialize OpenAI `messages` array into `\x01<role>\x02<content>` wire format
  ;; for `model-session-begin-chat!`. Falls back to `prompt` or raw string.
  (let ((msgs (and (hash-table? req) (hash-get req "messages"))))
    (cond
     ((and (list? msgs) (pair? msgs))
      (let lp ((ms msgs) (acc '()))
        (if (null? ms)
          (let ((out (apply string-append (reverse acc))))
            (if (> (string-length out) 0) out fallback-body))
          (let* ((m (car ms))
                 (role (if (hash-table? m) (http-json-string m "role" "user") "user"))
                 (content (if (hash-table? m) (http-json-string m "content" "") "")))
            (lp (cdr ms)
                (cons (string-append (string (integer->char 1)) role
                                     (string (integer->char 2)) content) acc))))))
     ((and (hash-table? req) (string? (hash-get req "prompt")))
      (hash-get req "prompt"))
     (else fallback-body))))

(def (%find-sub-idx (s : :string) (needle : :string)) => :fixnum
  (let ((sn (string-length s)) (nn (string-length needle)))
    (if (or (fx<= nn 0) (fx> nn sn))
      -1
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nn) sn) -1)
          ((let cmp ((j 0))
             (or (fx>= j nn)
                 (and (char=? (string-ref s (fx+ i j)) (string-ref needle j))
                      (cmp (fx+ j 1)))))
           i)
          (else (lp (fx+ i 1))))))))

;; Standard vLLM/DeepSeek/OpenAI reasoning-parser delimiter splitter (model-blind across Qwen4/DeepSeek/Gemma-4).
(def (%split-first-think-close (s : :string))
  (let lp ((ms '("</think>" "<channel|>" "<|thought|>")) (best-i -1) (best-len 0))
    (if (null? ms)
      (if (fx>= best-i 0)
        (let* ((pre  (substring s 0 best-i))
               (raw  (substring s (fx+ best-i best-len) (string-length s)))
               (rn   (string-length raw))
               (p0   (let sk ((k 0))
                       (if (and (fx< k rn)
                                (let ((c (string-ref raw k)))
                                  (or (char=? c #\newline) (char=? c #\return))))
                         (sk (fx+ k 1))
                         k))))
          (values pre (substring raw p0 rn) #t))
        (values s "" #f))
      (let* ((m (car ms)) (idx (%find-sub-idx s m)))
        (if (and (fx>= idx 0) (or (fx< best-i 0) (fx< idx best-i)))
          (lp (cdr ms) idx (string-length m))
          (lp (cdr ms) best-i best-len))))))

(def (%handle-nonstream-chat! gw conn req turns-wire slot model-id max-toks temp strategy think? ecc-tier ecc-mode ecc-meta)
  (let* ((plane  (.@ gw plane))
         (strm   (.@ gw streamer))
         (pieces (make-atomic-box '()))
         (_res
           (with-token-stream-handler
             strm
             (lambda (_step _tid piece)
               (atomic-box-update! pieces (lambda (cur) (cons piece cur))))
             (lambda (_step _tid _piece) #f)
             (lambda ()
               (idwr-eff-full-chat-stream! plane strm slot turns-wire max-toks temp 42 strategy think?))))
         (text   (apply string-append (reverse (atomic-box-ref pieces))))
         (ntoks  (length (atomic-box-ref pieces)))
         (val    (let ((p (assq 'value _res))) (and p (cdr p))))
         (gv     (lambda (k d) (let ((p (and (list? val) (assq k val)))) (if p (cdr p) d))))
         (ptoks  (gv 'prompt-tokens-encoded 0))
         (ctoks  (gv 'tokens-generated ntoks))
         (wvs    (gv 'waves 0))
         (dprop  (gv 'draft-proposed 0))
         (dacc   (gv 'draft-accepted 0))
         (atau   (gv 'avg-tau 0.0))
         (esc?   (and (or (eq? ecc-tier 'tier-one-oopp-nodecode) (eq? ecc-tier 'tier-two-mimo-dark-slot))
                      (fx> wvs 0)))
         (fr     (if (or (eq? (gv 'finish-reason 'stop) 'length) (>= ctoks max-toks))
                   "length"
                   "stop"))
         (ccode  (inexact->exact (round (* atau 100.0))))
         (lsav   (fxquotient (fxmax 0 ccode) 1000))
         (dres?  (fx= (fxmodulo (fxmodulo (fxmax 0 ccode) 1000) 100) 10))
         (accel  (gv 'acceleration #f))
         (max-ab (atomic-box-ref (.@ plane max-active-big-box))))
    (when (hash-table? accel)
      (atomic-box-set! (.@ gw last-accel-telem-atomic) accel (memory-order release)))
    (idwr-ecc-record-tier-outcome! ecc-tier wvs ecc-meta esc? ccode)
    (idwr-ecc-observe-completion! req turns-wire slot temp think? ecc-mode text fr esc?)
    (let-values (((r-txt c-txt closed-th?)
                  (if think? (%split-first-think-close text) (values "" text #f))))
      (let ((msg-h (if (and think? closed-th?)
                     (hash ("role" "assistant")
                           ("reasoning_content" r-txt)
                           ("content" c-txt))
                     (hash ("role" "assistant")
                           ("content" text)))))
        (http-send-json! conn "200 OK"
          (hash ("id" "chatcmpl-kont")
                ("object" "chat.completion")
                ("created" (now-epoch-s))
                ("model" model-id)
                ("choices" (list (hash ("index" 0)
                                       ("message" msg-h)
                                       ("finish_reason" fr))))
            ("usage" (hash ("prompt_tokens" ptoks)
                           ("completion_tokens" ctoks)
                           ("total_tokens" (+ ptoks ctoks))))
            ("decode_telemetry"
             (hash ("strategy" strategy)
                   ("waves" wvs)
                   ("draft_proposed" dprop)
                   ("draft_accepted" dacc)
                   ("avg_tau" atau)
                   ("worker_decode_ms" (gv 'elapsed-ms 0))
                   ("worker_rss_mb" (gv 'end-rss-mb 0))))
            ("epistemic_collapse"
             (hash ("tier" (if esc? "tier4-plas-wavefront" (symbol->string ecc-tier)))
                   ("gpu_decode_waves" wvs)
                   ("fano_escalated" esc?)
                   ("winner_prob_bp" dprop)
                   ("margin_bp" dacc)
                   ("depth_layers_saved" lsav)
                   ("zero_recompute_resumed" dres?)
                   ("world_epoch" (idwr-ecc-world-epoch))))
            ("active_big_max" max-ab)))))))

(def (%valid-chat-messages? req)
  (if (not (hash-key? req "messages"))
    #t
    (let ((msgs (hash-get req "messages")))
      (and (list? msgs)
           (let lp ((xs msgs))
             (cond
              ((null? xs) #t)
              ((hash-table? (car xs))
               (let ((r (rc-opt-string (car xs) "role" "user"))
                     (c (rc-opt-string (car xs) "content" "")))
                 (if (rc-any-invalid? (list r c))
                   #f
                   (lp (cdr xs)))))
              (else #f)))))))

(def (%handle-sse-chat! gw conn body)
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      (http-send-json! conn "400 Bad Request"
        (hash ("error" "invalid-json-body")))
      (let* ((m-str    (rc-opt-string req "model" ""))
             (raw-max  (if (and (hash-table? req) (hash-key? req "max_completion_tokens"))
                         (rc-opt-exact-int req "max_completion_tokens" 2048 1 +rc-max-u32+)
                         (rc-opt-exact-int req "max_tokens" 2048 1 +rc-max-u32+)))
             (temp     (rc-opt-finite-float req "temperature" 0.0 0.0 2.0))
             (strategy (rc-opt-string req "decode_strategy" "tree-spec"))
             (stream?  (rc-opt-bool req "stream" #t))
             (think?   (let ((ctk (and (hash-table? req) (hash-get req "chat_template_kwargs"))))
                         (cond
                           ((and (hash-table? req) (hash-key? req "enable_thinking"))
                            (rc-opt-bool req "enable_thinking" (delimited-gateway-enable-thinking-default gw)))
                           ((and (hash-table? ctk) (hash-key? ctk "enable_thinking"))
                            (rc-opt-bool ctk "enable_thinking" (delimited-gateway-enable-thinking-default gw)))
                           (else (delimited-gateway-enable-thinking-default gw)))))
             (prompt-v (rc-opt-string req "prompt" "")))
        (cond
         ((eq? temp 'invalid)
          (http-send-json! conn "400 Bad Request"
            (hash ("error" "invalid-temperature")
                  ("detail" "temperature must be a finite real in [0.0, 2.0]"))))
         ((or (rc-any-invalid? (list m-str raw-max strategy stream? think? prompt-v))
              (not (%valid-chat-messages? req)))
          (http-send-json! conn "400 Bad Request"
            (hash ("error" "invalid-chat-parameter"))))
         (else
          (let-values (((sg-ok? turns-wire dred-ids sg-err sg-detail)
                        (idwr-compile-request-turns-wire-with-defeats! req body)))
            (when (pair? dred-ids) (idwr-ecc-revoke-fact-ids! dred-ids))
            (if (not sg-ok?)
              (http-send-json! conn "400 Bad Request"
                (hash ("error" sg-err) ("detail" sg-detail)))
              (let-values (((_is-compact? slot model-id)
                            (delimited-gateway-resolve-model-slot gw m-str body))
                           ((ecc-ok? ecc-tier eff-strategy ecc-mode ecc-meta ecc-err ecc-det)
                            (idwr-ecc-extract-request-plan req strategy temp)))
                (cond
                 ((not ecc-ok?)
                  (http-send-json! conn "400 Bad Request" (hash ("error" ecc-err) ("detail" ecc-det))))
                 ((idwr-ecc-waterfill-request? req)
                  (idwr-ecc-handle-waterfill-request!
                    conn req model-id
                    (lambda (p-wire p-strat)
                      (%with-serialized-big-admission! gw
                        (lambda ()
                          (%ensure-worker-alive! gw)
                          (let* ((ps (make-atomic-box '()))
                                 (rs (with-token-stream-handler (.@ gw streamer)
                                       (lambda (_s _t pc) (atomic-box-update! ps (lambda (c) (cons pc c))))
                                       (lambda (_s _t _p) #f)
                                       (lambda () (idwr-eff-full-chat-stream! (.@ gw plane) (.@ gw streamer) slot p-wire 16 0.0 42 p-strat #f))))
                                 (vl (let ((p (assq 'value rs))) (and p (cdr p))))
                                 (g  (lambda (k d) (let ((p (and (list? vl) (assq k vl)))) (if p (cdr p) d)))))
                            (values (apply string-append (reverse (atomic-box-ref ps))) (g 'draft-proposed 0) (g 'draft-accepted 0) (g 'waves 0))))))
                    http-send-json!))
                 ((idwr-ecc-try-l0-short-circuit!
                    conn req turns-wire slot model-id temp think? stream? ecc-mode
                    http-send-json! http-send-sse-json! http-send-sse-done! http-send-sse-delta!) (void))
                 (else
                (let* ((max-toks      (max 1 (min 65536 raw-max)))
                       (stream-false? (not stream?)))
              (%with-serialized-big-admission! gw
              (lambda ()
                (%ensure-worker-alive! gw)
                (if stream-false?
                  (%handle-nonstream-chat! gw conn req turns-wire slot model-id max-toks temp eff-strategy think? ecc-tier ecc-mode ecc-meta)
                  (let* ((plane         (.@ gw plane))
                         (strm          (.@ gw streamer))
                         (disconn?      (make-atomic-box #f))
                         (headers-sent? (make-atomic-box #f))
                         (sent-cnt      (make-atomic-box 0))
                         (prompt-cnt    (make-atomic-box 0))
                         (comp-cnt      (make-atomic-box 0))
                         (waves-cnt     (make-atomic-box 0))
                         (pieces-rev    (make-atomic-box '()))
                         (fin-rsn       (make-atomic-box "stop"))
                         (in-think-sse? (make-atomic-box (and think? #t)))
                         (think-pend    (make-atomic-box ""))
                         (send-sse-headers!
                           (lambda ()
                             (when (and (not (atomic-box-ref disconn?))
                                        (atomic-box-try-set-once! headers-sent? #t))
                               (with-catch
                                 (lambda (_e) (%http-sse-record-fault! _e) (atomic-box-try-set-once! disconn? #t))
                                 (lambda () (http-begin-sse! conn)))))))
                    (unless (eq? (sse-stream-header-action (atomic-box-ref headers-sent?) 'pre-open) 'defer-headers)
                      (send-sse-headers!))
                    (delimited-gateway-counter-set! (.@ gw barrier-armed-atomic) 1)
                    (unless (atomic-box-ref disconn?)
                      (let ((sres
                              (with-catch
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
                                      (atomic-box-try-set-once! disconn? #t)
                                      #f)))
                                (lambda ()
                                  (with-idwr-commit-barrier
                                    (lambda ()
                                      (with-token-stream-handler
                                        strm
                                        (lambda (step _tid piece)
                                          (when (eq? (sse-stream-header-action (atomic-box-ref headers-sent?) 'token) 'send-200-and-chunk)
                                            (send-sse-headers!))
                                          (unless (atomic-box-ref disconn?)
                                            (atomic-box-update! sent-cnt (lambda (cur) (+ cur 1)))
                                            (atomic-box-update! pieces-rev (lambda (cur) (cons piece cur)))
                                            (with-catch
                                              (lambda (_e)
                                                (atomic-box-try-set-once! disconn? #t)
                                                (let ((sent-n (max 1 step))
                                                      (delta  (max 0 (- max-toks (+ step 1)))))
                                                  (delimited-gateway-counter-add! (.@ gw disconnect-aborts-atomic) 1)
                                                  (delimited-gateway-counter-add! (.@ gw tokens-saved-atomic) delta)
                                                  (delimited-gateway-counter-set! (.@ gw last-disconn-sent-atomic) sent-n)))
                                              (lambda ()
                                                (if (not (atomic-box-ref in-think-sse?))
                                                  (http-send-sse-delta! conn "chatcmpl-kont" piece model-id)
                                                  (let ((buf (string-append (atomic-box-ref think-pend) piece)))
                                                    (let-values (((pre post cl?) (%split-first-think-close buf)))
                                                      (if cl?
                                                        (begin
                                                          (atomic-box-set! think-pend "")
                                                          (atomic-box-set! in-think-sse? #f)
                                                          (when (fx> (string-length pre) 0)
                                                            (http-send-sse-reasoning-delta! conn "chatcmpl-kont" pre model-id))
                                                          (when (fx> (string-length post) 0)
                                                            (http-send-sse-delta! conn "chatcmpl-kont" post model-id)))
                                                        (let* ((blen (string-length buf))
                                                               (keep (fxmin blen 11))
                                                               (flen (fx- blen keep)))
                                                          (atomic-box-set! think-pend (substring buf flen blen))
                                                          (when (fx> flen 0)
                                                            (http-send-sse-reasoning-delta!
                                                              conn "chatcmpl-kont" (substring buf 0 flen) model-id)))))))))))
                                        (lambda (_step _tid _piece) (atomic-box-ref disconn?))
                                        (lambda ()
                                          (idwr-eff-full-chat-stream! plane strm slot turns-wire max-toks temp 42 eff-strategy think?)))))))))
                        (let* ((val (and (list? sres) (let ((p (assq 'value sres))) (and p (cdr p)))))
                               (acc (and (list? val) (let ((p (assq 'acceleration val))) (and p (cdr p)))))
                               (ptk (and (list? val) (let ((p (assq 'prompt-tokens-encoded val))) (and p (cdr p)))))
                               (ctk (and (list? val) (let ((p (assq 'tokens-generated val))) (and p (cdr p)))))
                               (wvc (and (list? val) (let ((p (assq 'waves val))) (and p (cdr p)))))
                               (wfr (and (list? val) (let ((p (assq 'finish-reason val))) (and p (cdr p))))))
                          (when (fixnum? ptk) (atomic-box-set! prompt-cnt ptk))
                          (when (fixnum? ctk) (atomic-box-set! comp-cnt ctk))
                          (when (fixnum? wvc) (atomic-box-set! waves-cnt wvc))
                          (when (hash-table? acc)
                            (atomic-box-set! (.@ gw last-accel-telem-atomic) acc (memory-order release)))
                          (when (or (eq? wfr 'length) (>= (max (atomic-box-ref sent-cnt) (atomic-box-ref comp-cnt)) max-toks))
                            (atomic-box-set! fin-rsn "length")))))
                  (unless (atomic-box-ref disconn?)
                    (let* ((wvs  (atomic-box-ref waves-cnt))
                           (esc? (and (or (eq? ecc-tier 'tier-one-oopp-nodecode) (eq? ecc-tier 'tier-two-mimo-dark-slot))
                                      (fx> wvs 0)))
                           (txt  (apply string-append (reverse (atomic-box-ref pieces-rev)))))
                      (idwr-ecc-record-tier-outcome! ecc-tier wvs ecc-meta esc?)
                      (idwr-ecc-observe-completion! req turns-wire slot temp think? ecc-mode txt (atomic-box-ref fin-rsn) esc?))
                    (when (eq? (sse-stream-header-action (atomic-box-ref headers-sent?) 'done) 'send-200-empty-done)
                      (send-sse-headers!))
                    (unless (atomic-box-ref disconn?)
                      (with-catch %http-sse-record-fault!
                        (lambda ()
                          (let ((rem-th (atomic-box-ref think-pend)))
                            (when (fx> (string-length rem-th) 0)
                              (atomic-box-set! think-pend "")
                              (http-send-sse-reasoning-delta! conn "chatcmpl-kont" rem-th model-id)))
                          (let* ((pt (atomic-box-ref prompt-cnt))
                                 (ct (max (atomic-box-ref sent-cnt) (atomic-box-ref comp-cnt))))
                            (http-send-sse-json! conn
                              (hash ("id" "chatcmpl-kont")
                                    ("object" "chat.completion.chunk")
                                    ("created" (now-epoch-s))
                                    ("model" model-id)
                                    ("choices" (list (hash ("index" 0)
                                                           ("delta" (hash))
                                                           ("finish_reason" (atomic-box-ref fin-rsn)))))
                                    ("usage" (hash ("prompt_tokens" pt)
                                                   ("completion_tokens" ct)
                                                   ("total_tokens" (+ pt ct)))))))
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
                       (vm    (darwin-vm-pressure-probe 6144))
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
                (let* ((req   (if (fx> (string-length bd) 0) (http-parse-json-strict bd) (hash)))
                       (m-str (if req (rc-opt-string req "model" "") "")))
                  (if (or (not req) (eq? m-str 'invalid))
                    (http-send-json! conn "400 Bad Request" (hash ("error" "invalid-warm-body")))
                    (let-values (((_c slot model-id)
                                  (delimited-gateway-resolve-model-slot gw m-str bd)))
                      (%with-serialized-big-admission! gw
                        (lambda ()
                          (%ensure-worker-alive! gw)
                          (let* ((client (atomic-box-ref (.@ (.@ gw session) client-box)))
                                 (res    (remote-moe-full-warm! client slot)))
                            (http-send-json! conn "200 OK"
                              (hash ("status" "warm")
                                    ("model" model-id)
                                    ("slot" (cdr (assq 'active-slot res)))
                                    ("vocab_size" (cdr (assq 'vocab-size res)))
                                    ("warm_ms" (cdr (assq 'warm-ms res)))
                                    ("worker_rss_mb" (cdr (assq 'rss-mb res))))))))))))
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
                (idwr-ecc-revoke-world-epoch!)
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
                (idwr-ecc-revoke-world-epoch!)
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
                    (let ((pl (.@ gw plane)))
                      (with-idwr-control-plane pl
                        (lambda () (idwr-eff-tool-suspend! pl (lambda () 'parked))))
                      (http-send-json! conn "200 OK"
                        (hash ("parked" #t)
                              ("active_big" 0)
                              ("worker_rss_mb" (atomic-box-ref (.@ pl tool-park-rss-box)))))))))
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
