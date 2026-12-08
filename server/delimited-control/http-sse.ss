;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 38-43: OpenAI-Compatible HTTP/1.1 + SSE & Delimited-Control Gateway
;;; (`server/delimited-control/http-sse.ss`, `+http-sse`, `REQ-IDWR-35..40`).
;;;   Runs in the 0-MB-GPU Coordinator OS process with concurrent TCP accept,
;;;   mutex-serialized single-active-big-MoE admission (`max_in_flight_big == 1`),
;;;   pre-first-byte OS `SIGKILL` transparent self-healing on `/v1/chat/completions`,
;;;   and modular agentic routes (`http-agent-routes.ss`):
;;;     - `GET  /health`, `GET /v1/models`, `GET /v1/telemetry` (lock-free!)
;;;     - `POST /v1/chat/completions` (SSE + commit barrier + disconnect abort + SIGKILL heal + `stream: false` + auto `"tools"`)
;;;     - `POST /v1/park`, `/v1/fork`, `/v1/hibernate`, `/v1/resume`, `/v1/agent/tool-loop`, `/v1/search`

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh
        :tao3k/kontinuum/server/idwr-mesh/remote-moe-worker
        :tao3k/kontinuum/server/idwr-mesh/desktop-session
        :tao3k/kontinuum/server/idwr-mesh/gguf-tokenizer
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/server/delimited-control/control-plane
        :tao3k/kontinuum/server/delimited-control/resilient-search
        :tao3k/kontinuum/server/delimited-control/checkpoint
        :tao3k/kontinuum/server/delimited-control/streaming
        :tao3k/kontinuum/server/delimited-control/session-timeline
        :tao3k/kontinuum/server/delimited-control/proof-ledger
        :tao3k/kontinuum/server/delimited-control/http-agent-routes
        :tao3k/kontinuum/server/delimited-control/http-session-routes
        :tao3k/kontinuum/server/delimited-control/http-proof-routes)

(export
  idwr-openai-sse-admitted?
  idwr-sse-disconnect-abort-admitted?
  idwr-multiclient-serving-admitted?
  idwr-http-tool-loop-admitted?
  idwr-http-resilient-search-admitted?
  idwr-http-chat-resilience-admitted?
  IdwrOpenAiSseGateway.
  make-openai-sse-gateway
  start-openai-sse-gateway!
  stop-openai-sse-gateway!)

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

(def (%read-ascii-line conn)
  (let lp ((acc '()))
    (let ((b (read-u8 conn)))
      (cond
       ((eof-object? b)
        (if (null? acc) #!eof (utf8->string (list->u8vector (reverse acc)))))
       ((= b 10)
        (let ((bytes (if (and (pair? acc) (= (car acc) 13)) (cdr acc) acc)))
          (utf8->string (list->u8vector (reverse bytes)))))
       (else (lp (cons b acc)))))))

(def (%read-exact-u8 conn n)
  (let ((buf (make-u8vector n 0)))
    (let lp ((off 0))
      (if (>= off n)
        buf
        (let ((k (read-subu8vector buf off n conn)))
          (if (or (not (number? k)) (<= k 0))
            (subu8vector buf 0 off)
            (lp (+ off k))))))))

(def (%read-http-request conn)
  (let ((req-line (%read-ascii-line conn)))
    (if (eof-object? req-line)
      #f
      (let* ((clen
               (let hlp ((len 0))
                 (let ((hl (%read-ascii-line conn)))
                   (cond
                    ((eof-object? hl) len)
                    ((string=? hl "") len)
                    (else
                     (let ((low (string-downcase hl)))
                       (if (string-prefix? "content-length:" low)
                         (let* ((rest (substring low 15 (string-length low)))
                                (v (let d ((i 0) (acc 0))
                                     (if (>= i (string-length rest))
                                       acc
                                       (let ((c (string-ref rest i)))
                                         (if (char-numeric? c)
                                           (d (+ i 1) (+ (* acc 10) (- (char->integer c) 48)))
                                           (d (+ i 1) acc)))))))
                           (hlp v))
                         (hlp len))))))))
             (body (if (> clen 0)
                     (utf8->string (%read-exact-u8 conn clen))
                     "")))
        (list req-line body)))))

(.def (IdwrOpenAiSseGateway. self [EpistemicEngine.])
  engine-id:             'idwr-openai-sse-gateway
  role:                  'openai-sse-http-gateway
  http-port:             19440
  session:               #f
  plane:                 #f
  streamer:              #f
  ckptr:                 #f
  search-eng:            #f
  timeline-store:        #f
  proof-cache:           #f
  tok-gemma:             #f
  tok-qwen:              #f
  admission-mtx:         #f
  in-flight-box:         #f
  max-in-flight-box:     #f
  serialized-count-box:  #f
  hibernated-box:        #f
  srv-box:               #f
  run-box:               #f
  thread-box:            #f
  barrier-armed-box:     #f
  disconnect-aborts-box: #f
  tokens-saved-box:      #f
  last-disconn-sent-box: #f)

(def (make-openai-sse-gateway p-http-port p-session p-plane p-tok-gemma p-tok-qwen)
  (.o (:: @ IdwrOpenAiSseGateway.)
    http-port:             p-http-port
    session:               p-session
    plane:                 p-plane
    streamer:              (make-delimited-token-streamer)
    ckptr:                 (make-portable-continuation-checkpointer)
    search-eng:            (make-resilient-search-engine p-plane (+ p-http-port 10))
    timeline-store:        (make-session-timeline-store)
    proof-cache:           (make-proof-oracle-cache)
    tok-gemma:             p-tok-gemma
    tok-qwen:              p-tok-qwen
    admission-mtx:         (make-mutex 'kont-big-moe-admission)
    in-flight-box:         (box 0)
    max-in-flight-box:     (box 0)
    serialized-count-box:  (box 0)
    hibernated-box:        (box #f)
    srv-box:               (box #f)
    run-box:               (box #f)
    thread-box:            (box #f)
    barrier-armed-box:     (box 0)
    disconnect-aborts-box: (box 0)
    tokens-saved-box:      (box 0)
    last-disconn-sent-box: (box 0)))

(def (%with-serialized-big-admission! gw thunk)
  (let ((mtx (.@ gw admission-mtx)))
    (mutex-lock! mtx)
    (try
      (let ((cur (+ (unbox (.@ gw in-flight-box)) 1)))
        (set-box! (.@ gw in-flight-box) cur)
        (when (> cur (unbox (.@ gw max-in-flight-box)))
          (set-box! (.@ gw max-in-flight-box) cur))
        (set-box! (.@ gw serialized-count-box) (+ (unbox (.@ gw serialized-count-box)) 1))
        (thunk))
      (finally
        (set-box! (.@ gw in-flight-box) (max 0 (- (unbox (.@ gw in-flight-box)) 1)))
        (mutex-unlock! mtx)))))

(def (%ensure-worker-alive! gw)
  ;; Pre-first-byte OS SIGKILL self-healing guard for `/v1/chat/completions`:
  ;; Probes the Worker socket before flushing SSE headers; if the Worker died
  ;; from `kill -9`, reaps it and cold-boots a fresh Worker OS PID transparently!
  (let* ((sess   (.@ gw session))
         (eng    (.@ gw search-eng))
         (client (unbox (.@ sess client-box)))
         (alive? (and client
                      (with-catch (lambda (_e) #f)
                        (lambda () (pair? (remote-moe-stats client)))))))
    (unless alive?
      (let ((old-proc (unbox (.@ sess proc-box)))
            (new-port (unbox (.@ eng next-port-box))))
        (set-box! (.@ eng next-port-box) (+ new-port 1))
        (when old-proc
          (with-catch void (lambda () (process-status old-proc)))
          (with-catch void (lambda () (close-port old-proc))))
        (set-box! (.@ sess proc-box) #f)
        (set-box! (.@ sess client-box) #f)
        (session-open-worker! sess (car (command-line)) new-port)
        (set-box! (.@ eng crashes-recovered-box)
                  (+ (unbox (.@ eng crashes-recovered-box)) 1))
        (set-box! (.@ eng resumed-ok-box) 1)))))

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

(def (%handle-nonstream-chat! gw conn turns-wire slot model-id max-toks temp strategy)
  (let* ((plane  (.@ gw plane))
         (strm   (.@ gw streamer))
         (pieces (box '()))
         (_res
           (with-token-stream-handler
             strm
             (lambda (_step _tid piece)
               (set-box! pieces (cons piece (unbox pieces))))
             (lambda (_step _tid _piece) #f)
             (lambda ()
               (idwr-eff-full-chat-stream! plane strm slot turns-wire max-toks temp 42 strategy))))
         (text   (apply string-append (reverse (unbox pieces))))
         (ntoks  (length (unbox pieces)))
         (val    (let ((p (assq 'value _res))) (and p (cdr p))))
         (gv     (lambda (k d) (let ((p (and (list? val) (assq k val)))) (if p (cdr p) d))))
         (max-ab (unbox (.@ plane max-active-big-box))))
    (http-send-json! conn "200 OK"
      (hash ("id" "chatcmpl-kont")
            ("object" "chat.completion")
            ("model" model-id)
            ("choices" (list (hash ("index" 0)
                                   ("message" (hash ("role" "assistant")
                                                    ("content" text)))
                                   ("finish_reason" "stop"))))
            ("usage" (hash ("completion_tokens" ntoks)))
            ("decode_telemetry"
             (hash ("strategy" strategy)
                   ("waves" (gv 'waves 0))
                   ("draft_proposed" (gv 'draft-proposed 0))
                   ("draft_accepted" (gv 'draft-accepted 0))
                   ("avg_tau" (gv 'avg-tau 0.0))
                   ("worker_decode_ms" (gv 'elapsed-ms 0))
                   ("worker_rss_mb" (gv 'end-rss-mb 0))))
            ("active_big_max" max-ab)))))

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
             (raw-max  (rc-opt-exact-int req "max_tokens" 256 1 +rc-max-u32+))
             (temp     (rc-opt-finite-float req "temperature" 0.0 0.0 2.0))
             (strategy (rc-opt-string req "decode_strategy" "tree-spec"))
             (stream?  (rc-opt-bool req "stream" #t))
             (prompt-v (rc-opt-string req "prompt" "")))
        (cond
         ((eq? temp 'invalid)
          (http-send-json! conn "400 Bad Request"
            (hash ("error" "invalid-temperature")
                  ("detail" "temperature must be a finite real in [0.0, 2.0]"))))
         ((or (rc-any-invalid? (list m-str raw-max strategy stream? prompt-v))
              (not (%valid-chat-messages? req)))
          (http-send-json! conn "400 Bad Request"
            (hash ("error" "invalid-chat-parameter"))))
         (else
          (let* ((is-gemma?     (if (> (string-length m-str) 0)
                                  (http-str-contains? m-str "gemma")
                                  (http-str-contains? body "gemma")))
                 (slot          (if is-gemma? 1 2))
                 (model-id      (if is-gemma? "gemma-4-26b-a4b" "qwen4-35b-a3b"))
                 (max-toks      (max 1 (min 1024 raw-max)))
                 (turns-wire    (%extract-chat-turns-wire req body))
                 (stream-false? (not stream?)))
            (%with-serialized-big-admission! gw
            (lambda ()
              (%ensure-worker-alive! gw)
              (if stream-false?
                (%handle-nonstream-chat! gw conn turns-wire slot model-id max-toks temp strategy)
                (let* ((plane    (.@ gw plane))
                       (strm     (.@ gw streamer))
                       (disconn? (box #f)))
                  (with-catch
                    (lambda (_e) (set-box! disconn? #t))
                    (lambda ()
                      (let ((hdr (string->utf8
                                   (string-append "HTTP/1.1 200 OK\r\n"
                                                  "Content-Type: text/event-stream; charset=utf-8\r\n"
                                                  "Cache-Control: no-cache\r\n"
                                                  "Connection: close\r\n\r\n"))))
                        (write-subu8vector hdr 0 (u8vector-length hdr) conn)
                        (force-output conn))))
                  (set-box! (.@ gw barrier-armed-box) 1)
                  (unless (unbox disconn?)
                    (with-idwr-commit-barrier
                      (lambda ()
                  (with-token-stream-handler
                    strm
                    (lambda (step _tid piece)
                      (with-catch
                        (lambda (_e)
                          (set-box! disconn? #t)
                          (set-box! (.@ gw disconnect-aborts-box)
                                    (+ (unbox (.@ gw disconnect-aborts-box)) 1))
                          (set-box! (.@ gw last-disconn-sent-box) (max 1 step))
                          (set-box! (.@ gw tokens-saved-box)
                                    (+ (unbox (.@ gw tokens-saved-box))
                                       (max 0 (- max-toks (+ step 1))))))
                        (lambda ()
                          (http-send-sse-json! conn
                            (hash ("id" "chatcmpl-kont")
                                  ("object" "chat.completion.chunk")
                                  ("model" model-id)
                                  ("choices" (list (hash ("index" 0)
                                                         ("delta" (hash ("content" piece)))
                                                         ("finish_reason" #!void)))))))))
                    (lambda (_step _tid _piece) (unbox disconn?))
                    (lambda ()
                      (idwr-eff-full-chat-stream! plane strm slot turns-wire max-toks temp 42 strategy)))))
                (unless (unbox disconn?)
                  (with-catch void
                    (lambda ()
                      (let ((done (string->utf8 "data: [DONE]\n\n")))
                        (write-subu8vector done 0 (u8vector-length done) conn)
                        (force-output conn)))))))))))))))))

(def (%dispatch-http-conn! gw conn)
  (try
    (with-catch
      (lambda (e)
        (with-catch void
          (lambda ()
            (http-send-json! conn "500 Internal Server Error"
              (hash ("error" (with-output-to-string (lambda () (display-exception e)))))))))
      (lambda ()
        (let ((req (%read-http-request conn)))
          (when req
            (let ((rl (car req))
                  (bd (cadr req)))
              (cond
               ((rc-http-request-line-match? rl "GET" "/health")
                (let* ((hib?  (not (not (unbox (.@ gw hibernated-box)))))
                       (vm    (darwin-vm-pressure-probe 6144))
                       (avail (cdr (assq 'avail-ram-mb vm))))
                  (http-send-json! conn "200 OK"
                    (hash ("status" "ok")
                          ("coord_gpu_mb" 0)
                          ("active_big_max" 1)
                          ("hibernated" hib?)
                          ("max_in_flight_big" (unbox (.@ gw max-in-flight-box)))
                          ("macOS_avail_mb" avail)))))
               ((rc-http-request-line-match? rl "GET" "/v1/models")
                (http-send-json! conn "200 OK"
                  (hash ("object" "list")
                        ("data" (list (hash ("id" "gemma-4-26b-a4b") ("object" "model"))
                                      (hash ("id" "qwen4-35b-a3b") ("object" "model")))))))
               ((rc-http-request-line-match? rl "GET" "/v1/telemetry")
                (handle-http-telemetry! gw conn))
               ((rc-http-request-line-match? rl "GET" "/v1/sessions/list")
                (handle-http-session-list! gw conn))
               ((rc-http-request-line-match? rl "GET" "/v1/sessions/tree")
                (handle-http-session-tree! gw conn rl bd))
               ((rc-http-request-line-match? rl "GET" "/v1/sessions/audit")
                (handle-http-session-audit! gw conn rl bd))
               ((rc-http-request-line-match? rl "POST" "/v1/sessions/rollback-verified")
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
                (let ((parsed (http-parse-json-strict bd)))
                  (cond
                   ((not parsed)
                    (http-send-json! conn "400 Bad Request" (hash ("error" "invalid-json-body"))))
                   ((hash-key? parsed "tools")
                    (if (list? (hash-get parsed "tools"))
                      (handle-http-tool-loop! gw conn bd %with-serialized-big-admission!)
                      (http-send-json! conn "400 Bad Request" (hash ("error" "invalid-tools")))))
                   (else
                    (%handle-sse-chat! gw conn bd)))))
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
                              ("worker_rss_mb" (unbox (.@ pl tool-park-rss-box)))))))))
               (else
                (http-send-json! conn "404 Not Found" (hash ("error" "not_found"))))))))))
    (finally (with-catch void (lambda () (close-port conn))))))

(def (start-openai-sse-gateway! gw)
  (let* ((port (.@ gw http-port))
         (srv (open-tcp-server (list port-number: port
                                     local-address: "127.0.0.1"
                                     reuse-address: #t
                                     coalesce: #f)))
         (run-b (.@ gw run-box)))
    (set-box! (.@ gw srv-box) srv)
    (set-box! run-b #t)
    (let ((th (make-thread
                (lambda ()
                  (let lp ()
                    (when (unbox run-b)
                      (let ((conn (with-catch (lambda (_) #f) (lambda () (read srv)))))
                        (when (and conn (port? conn))
                          (thread-start!
                            (make-thread
                              (lambda () (%dispatch-http-conn! gw conn))
                              'kont-http-client-worker)))
                        (when (unbox run-b) (lp))))))
                (list 'kont-openai-sse-gw port))))
      (set-box! (.@ gw thread-box) th)
      (thread-start! th)
      gw)))

(def (stop-openai-sse-gateway! gw)
  (set-box! (.@ gw run-box) #f)
  (let ((srv (unbox (.@ gw srv-box))))
    (when srv (with-catch void (lambda () (close-port srv))))))
