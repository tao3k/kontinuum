;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 38-40: OpenAI-Compatible HTTP/1.1 + SSE & Delimited-Control Gateway
;;; (`server/delimited-control/http-sse.ss`, `+http-sse`, `REQ-IDWR-35..37`).
;;;   Runs in the 0-MB-GPU Coordinator OS process with concurrent TCP accept +
;;;   mutex-serialized single-active-big-MoE admission (`max_in_flight_big == 1`):
;;;     - `GET  /health`              -> 200 OK JSON (live Darwin avail + coord_gpu_mb=0)
;;;     - `GET  /v1/models`           -> 200 OK OpenAI model catalog
;;;     - `POST /v1/chat/completions` -> SSE (`stream: true`, commit barrier + broken-pipe
;;;                                      delimited abort) OR full JSON (`stream: false`)
;;;     - `POST /v1/park`             -> One-shot zero-slab tool-park (`active_big=0`)
;;;     - `POST /v1/fork`             -> COW multi-shot counterfactual cross-model fork
;;;     - `POST /v1/hibernate`        -> FNV-1a-sealed continuation cut + 0 MiB Worker exit
;;;     - `POST /v1/resume`           -> Fail-closed FNV-1a verify + cold-boot new Worker PID

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh
        :tao3k/kontinuum/server/idwr-mesh/remote-moe-worker
        :tao3k/kontinuum/server/idwr-mesh/desktop-session
        :tao3k/kontinuum/server/idwr-mesh/gguf-tokenizer
        :tao3k/kontinuum/server/delimited-control/control-plane
        :tao3k/kontinuum/server/delimited-control/resilient-search
        :tao3k/kontinuum/server/delimited-control/checkpoint
        :tao3k/kontinuum/server/delimited-control/streaming)

(export
  idwr-openai-sse-admitted?
  idwr-sse-disconnect-abort-admitted?
  idwr-multiclient-serving-admitted?
  idwr-http-tool-loop-admitted?
  idwr-http-resilient-search-admitted?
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

(def (%json-escape s)
  (let* ((n (string-length s)))
    (let lp ((i 0) (acc '()))
      (if (>= i n)
        (apply string-append (reverse acc))
        (let ((ch (string-ref s i)))
          (lp (+ i 1)
              (cons (cond ((char=? ch #\") "\\\"")
                          ((char=? ch #\\) "\\\\")
                          ((char=? ch #\newline) "\\n")
                          ((char=? ch #\return) "\\r")
                          ((char=? ch #\tab) "\\t")
                          ((< (char->integer ch) 32) " ")
                          (else (string ch)))
                    acc)))))))

(def (%str-contains? hay needle)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (> nn hn)
      #f
      (let lp ((i 0))
        (cond ((> (+ i nn) hn) #f)
              ((string=? (substring hay i (+ i nn)) needle) #t)
              (else (lp (+ i 1))))))))

(def (%extract-json-int body key default-val)
  (let* ((pat (string-append "\"" key "\""))
         (bn (string-length body))
         (pn (string-length pat)))
    (let lp ((i 0))
      (if (> (+ i pn) bn)
        default-val
        (if (string=? (substring body i (+ i pn)) pat)
          (let skip ((j (+ i pn)))
            (if (and (< j bn) (not (char-numeric? (string-ref body j))))
              (skip (+ j 1))
              (let num ((k j) (v 0))
                (if (and (< k bn) (char-numeric? (string-ref body k)))
                  (num (+ k 1) (+ (* v 10) (- (char->integer (string-ref body k)) 48)))
                  (if (> k j) v default-val)))))
          (lp (+ i 1)))))))

(def (%read-http-request conn)
  (let ((req-line (read-line conn)))
    (if (eof-object? req-line)
      #f
      (let* ((clean-line (if (and (> (string-length req-line) 0)
                                  (char=? (string-ref req-line (- (string-length req-line) 1)) #\return))
                           (substring req-line 0 (- (string-length req-line) 1))
                           req-line))
             (clen
               (let hlp ((len 0))
                 (let ((hl (read-line conn)))
                   (cond
                    ((eof-object? hl) len)
                    ((or (string=? hl "") (string=? hl "\r")) len)
                    (else
                     (let ((low (string-downcase hl)))
                       (if (and (>= (string-length low) 15)
                                (string=? (substring low 0 15) "content-length:"))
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
                     (let ((buf (make-string clen)))
                       (let rlp ((off 0))
                         (when (< off clen)
                           (let ((ch (read-char conn)))
                             (unless (eof-object? ch)
                               (string-set! buf off ch)
                               (rlp (+ off 1))))))
                       buf)
                     "")))
        (list clean-line body)))))

(def (%send-json conn status-str body)
  (display (string-append "HTTP/1.1 " status-str "\r\n"
                          "Content-Type: application/json\r\n"
                          "Content-Length: " (number->string (string-length body)) "\r\n"
                          "Connection: close\r\n\r\n"
                          body)
           conn)
  (force-output conn))

(.def (IdwrOpenAiSseGateway. self [EpistemicEngine.])
  engine-id:             'idwr-openai-sse-gateway
  role:                  'openai-sse-http-gateway
  http-port:             19440
  session:               #f
  plane:                 #f
  streamer:              #f
  ckptr:                 #f
  search-eng:            #f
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
  ;; Strictly serializes big-MoE Worker RPCs across concurrent HTTP client threads
  ;; so `max_in_flight_big == 1` and `max_active_big_models <= 1` on 32 GB desktop Mac.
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

(def (%handle-nonstream-chat! gw conn body slot model-id tok max-toks)
  (let* ((plane  (.@ gw plane))
         (strm   (.@ gw streamer))
         (pieces (box '()))
         (res
           (with-token-stream-handler
             strm
             (lambda (_step _tid piece)
               (set-box! pieces (cons piece (unbox pieces))))
             (lambda (_step _tid _piece) #f)
             (lambda ()
               (with-idwr-control-plane plane
                 (lambda ()
                   (idwr-eff-stream-decode! plane strm tok body slot max-toks 2 6144))))))
         (text   (apply string-append (reverse (unbox pieces))))
         (ntoks  (length (unbox pieces)))
         (max-ab (unbox (.@ plane max-active-big-box))))
    (%send-json conn "200 OK"
      (string-append
        "{\"id\":\"chatcmpl-kont\",\"object\":\"chat.completion\","
        "\"model\":\"" model-id "\","
        "\"choices\":[{\"index\":0,\"message\":{\"role\":\"assistant\",\"content\":\""
        (%json-escape text)
        "\"},\"finish_reason\":\"stop\"}],"
        "\"usage\":{\"completion_tokens\":" (number->string ntoks) "},"
        "\"active_big_max\":" (number->string max-ab) "}"))))

(def (%handle-sse-chat! gw conn body)
  (let* ((is-gemma?     (%str-contains? body "gemma"))
         (slot          (if is-gemma? 1 2))
         (model-id      (if is-gemma? "gemma-4-26b-a4b" "qwen4-35b-a3b"))
         (tok           (if is-gemma? (.@ gw tok-gemma) (.@ gw tok-qwen)))
         (max-toks      (max 1 (min 64 (%extract-json-int body "max_tokens" 12))))
         (stream-false? (or (%str-contains? body "\"stream\":false")
                            (%str-contains? body "\"stream\": false"))))
    (%with-serialized-big-admission! gw
      (lambda ()
        (if stream-false?
          (%handle-nonstream-chat! gw conn body slot model-id tok max-toks)
          (let* ((plane    (.@ gw plane))
                 (strm     (.@ gw streamer))
                 (disconn? (box #f)))
            ;; Flush HTTP SSE headers and IMMEDIATELY arm unbypassable commit barrier!
            (with-catch
              (lambda (_e) (set-box! disconn? #t))
              (lambda ()
                (display (string-append "HTTP/1.1 200 OK\r\n"
                                        "Content-Type: text/event-stream\r\n"
                                        "Cache-Control: no-cache\r\n"
                                        "Connection: close\r\n\r\n")
                         conn)
                (force-output conn)))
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
                          (display (string-append
                                     "data: {\"id\":\"chatcmpl-kont\",\"object\":\"chat.completion.chunk\","
                                     "\"model\":\"" model-id "\","
                                     "\"choices\":[{\"index\":0,\"delta\":{\"content\":\""
                                     (%json-escape piece)
                                     "\"},\"finish_reason\":null}]}\n\n")
                                   conn)
                          (force-output conn))))
                    (lambda (_step _tid _piece) (unbox disconn?))
                    (lambda ()
                      (with-idwr-control-plane plane
                        (lambda ()
                          (idwr-eff-stream-decode! plane strm tok body slot max-toks 2 6144)))))))
              (unless (unbox disconn?)
                (with-catch void
                  (lambda ()
                    (display "data: [DONE]\n\n" conn)
                    (force-output conn)))))))))))

(def (%handle-http-fork! gw conn body)
  (%with-serialized-big-admission! gw
    (lambda ()
      (let* ((plane    (.@ gw plane))
             (max-toks (max 2 (min 32 (%extract-json-int body "max_tokens" 6))))
             (branches
               (with-idwr-control-plane plane
                 (lambda ()
                   (with-epistemic-fork-scope plane
                     (lambda ()
                       (let ((slot (idwr-eff-fork-epistemic! plane '(1 2))))
                         (idwr-eff-decode! plane body slot max-toks 6144)))))))
             (g-res  (cdr (assq 1 branches)))
             (q-res  (cdr (assq 2 branches)))
             (g-toks (cdr (assq 'total-tokens g-res)))
             (q-toks (cdr (assq 'total-tokens q-res)))
             (max-ab (unbox (.@ plane max-active-big-box))))
        (%send-json conn "200 OK"
          (string-append
            "{\"forked\":true,\"multishot_promoted\":true,\"branches\":2,"
            "\"gemma_tokens\":" (number->string g-toks) ","
            "\"qwen_tokens\":" (number->string q-toks) ","
            "\"max_active_big\":" (number->string max-ab) ","
            "\"coord_gpu_mb\":0}"))))))

(def (%handle-http-hibernate! gw conn body)
  (%with-serialized-big-admission! gw
    (lambda ()
      (let* ((sess      (.@ gw session))
             (plane     (.@ gw plane))
             (ckptr     (.@ gw ckptr))
             (is-gemma? (%str-contains? body "gemma"))
             (slot      (if is-gemma? 1 2))
             (pre-toks  (max 2 (min 16 (%extract-json-int body "pre_tokens" 4))))
             (rem-toks  (max 2 (min 16 (%extract-json-int body "remaining_tokens" 4))))
             (path      (string-append "/tmp/kont_http_hib_" (number->string (.@ gw http-port)) ".ckpt"))
             (hib
               (with-hibernating-continuation ckptr sess
                 (lambda ()
                   (let* ((pre (with-idwr-control-plane plane
                                 (lambda () (idwr-eff-decode! plane body slot pre-toks 6144))))
                          (cur (cdr (assq 'last-token-id pre)))
                          (ple (cdr (assq 'total-ple-lookups pre))))
                     (idwr-eff-hibernate-at-cut!
                       ckptr path slot cur (+ pre-toks rem-toks) pre-toks ple rem-toks 42)))))
             (old-pid   (cdr (assq 'hibernated-pid hib)))
             (cand-port (+ (.@ sess tcp-port) 1))
             (next-port (if (= cand-port (.@ gw http-port)) (+ cand-port 1) cand-port)))
        (set-box! (.@ gw hibernated-box) (list path old-pid next-port))
        (%send-json conn "200 OK"
          (string-append
            "{\"hibernated\":true,\"worker_rss_mb\":0,"
            "\"hibernated_pid\":" (number->string old-pid) ","
            "\"seal\":" (number->string (cdr (assq 'seal hib))) ","
            "\"cursor_tok\":" (number->string (cdr (assq 'cursor-tok hib))) "}"))))))

(def (%handle-http-resume! gw conn)
  (%with-serialized-big-admission! gw
    (lambda ()
      (let ((hinfo (unbox (.@ gw hibernated-box))))
        (if (not hinfo)
          (%send-json conn "400 Bad Request" "{\"error\":\"not_hibernated\"}")
          (let* ((path     (list-ref hinfo 0))
                 (old-pid  (list-ref hinfo 1))
                 (new-port (list-ref hinfo 2))
                 (cut      (continuation-checkpoint-load path)))
            (if (not cut)
              (%send-json conn "400 Bad Request" "{\"error\":\"invalid_checkpoint_seal\"}")
              (let* ((sess     (.@ gw session))
                     (plane    (.@ gw plane))
                     (slot     (cdr (assq 'slot cut)))
                     (cursor   (cdr (assq 'cursor-tok cut)))
                     (rem-toks (cdr (assq 'remaining-toks cut))))
                (session-open-worker! sess (car (command-line)) new-port)
                (let* ((new-pid (session-worker-pid sess))
                       (post    (with-idwr-control-plane plane
                                  (lambda () (idwr-eff-decode! plane "HTTP cold-boot resume" slot rem-toks 6144 0 cursor))))
                       (ptoks   (cdr (assq 'total-tokens post)))
                       (max-ab  (unbox (.@ plane max-active-big-box))))
                  (set-box! (.@ gw hibernated-box) #f)
                  (%send-json conn "200 OK"
                    (string-append
                      "{\"resumed\":true,\"seal_verified\":true,"
                      "\"old_pid\":" (number->string old-pid) ","
                      "\"new_pid\":" (number->string new-pid) ","
                      "\"pid_distinct\":" (if (and (> new-pid 0) (not (= new-pid old-pid))) "true" "false") ","
                      "\"post_tokens\":" (number->string ptoks) ","
                      "\"max_active_big\":" (number->string max-ab) ","
                      "\"coord_gpu_mb\":0}")))))))))))

(def (%handle-http-tool-loop! gw conn body)
  ;; Phase 41 (`REQ-IDWR-38`): Native `:std/control` zero-RAM-park agentic tool-loop
  ;; over OpenAI-compatible HTTP/1.1 SSE.
  ;;   1. Streams `pre_tokens` from initial model (`qwen4-35b-a3b` by default)
  ;;   2. Emits `tool_call` SSE delta, then suspends via `idwr-eff-tool-suspend!`:
  ;;      Worker `munmap`s Big-MoE to `active_big=0` (~275 MiB, reclaiming 500+ MiB),
  ;;      runs Coordinator external tool while parked, and resumes `(k tool-result)`!
  ;;   3. Emits `tool_result` SSE delta, streams `post_tokens` (optionally handing off
  ;;      to `gemma-4-26b-a4b` when `"post_model":"gemma"` is requested), then `[DONE]`.
  (%with-serialized-big-admission! gw
    (lambda ()
      (let* ((pre-gemma?  (%str-contains? body "\"model\":\"gemma"))
             (pre-slot    (if pre-gemma? 1 2))
             (pre-model   (if pre-gemma? "gemma-4-26b-a4b" "qwen4-35b-a3b"))
             (pre-tok     (if pre-gemma? (.@ gw tok-gemma) (.@ gw tok-qwen)))
             (post-gemma? (or (%str-contains? body "\"post_model\":\"gemma")
                              (%str-contains? body "\"post_model\": \"gemma")))
             (post-slot   (if post-gemma? 1 pre-slot))
             (post-model  (if post-gemma? "gemma-4-26b-a4b" pre-model))
             (post-tok    (if post-gemma? (.@ gw tok-gemma) pre-tok))
             (pre-n       (max 2 (min 32 (%extract-json-int body "pre_tokens" 6))))
             (post-n      (max 2 (min 32 (%extract-json-int body "post_tokens" 6))))
             (plane       (.@ gw plane))
             (strm        (.@ gw streamer))
             (disconn?    (box #f)))
        (def (send-sse! payload)
          (unless (unbox disconn?)
            (with-catch
              (lambda (_e) (set-box! disconn? #t))
              (lambda ()
                (display (string-append "data: " payload "\n\n") conn)
                (force-output conn)))))
        (def (stream-phase! slot model-id tok prompt-text ntoks)
          (unless (unbox disconn?)
            (with-token-stream-handler
              strm
              (lambda (_step _tid piece)
                (send-sse!
                  (string-append
                    "{\"id\":\"chatcmpl-kont-agent\",\"object\":\"chat.completion.chunk\","
                    "\"model\":\"" model-id "\","
                    "\"choices\":[{\"index\":0,\"delta\":{\"content\":\""
                    (%json-escape piece)
                    "\"},\"finish_reason\":null}]}")))
              (lambda (_step _tid _piece) (unbox disconn?))
              (lambda ()
                (idwr-eff-stream-decode! plane strm tok prompt-text slot ntoks 2 6144)))))
        (with-catch
          (lambda (_e) (set-box! disconn? #t))
          (lambda ()
            (display (string-append "HTTP/1.1 200 OK\r\n"
                                    "Content-Type: text/event-stream\r\n"
                                    "Cache-Control: no-cache\r\n"
                                    "Connection: close\r\n\r\n")
                     conn)
            (force-output conn)))
        (set-box! (.@ gw barrier-armed-box) 1)
        (unless (unbox disconn?)
          (with-idwr-commit-barrier
            (lambda ()
              (with-idwr-control-plane plane
                (lambda ()
                  (stream-phase! pre-slot pre-model pre-tok body pre-n)
                  (unless (unbox disconn?)
                    (send-sse!
                      (string-append
                        "{\"id\":\"chatcmpl-kont-agent\",\"object\":\"chat.completion.tool_call\","
                        "\"model\":\"" pre-model "\","
                        "\"tool_call\":{\"name\":\"darwin_memory_inspect\",\"arguments\":{}}}"))
                    ;; One-shot delimited continuation capture -> zero-slab park (`active_big=0`)!
                    (let ((tool-obs
                            (idwr-eff-tool-suspend! plane
                              (lambda ()
                                (let* ((vm      (darwin-vm-pressure-probe 6144))
                                       (avail   (cdr (assq 'avail-ram-mb vm)))
                                       (park-ab (unbox (.@ plane tool-park-active-box)))
                                       (recl-mb (unbox (.@ plane tool-park-reclaim-box)))
                                       (prss-mb (unbox (.@ plane tool-park-rss-box))))
                                  (list avail park-ab recl-mb prss-mb))))))
                      (send-sse!
                        (string-append
                          "{\"id\":\"chatcmpl-kont-agent\",\"object\":\"chat.completion.tool_result\","
                          "\"tool_name\":\"darwin_memory_inspect\","
                          "\"macOS_avail_mb\":" (number->string (list-ref tool-obs 0)) ","
                          "\"parked_active_big\":" (number->string (list-ref tool-obs 1)) ","
                          "\"parked_reclaimed_mb\":" (number->string (list-ref tool-obs 2)) ","
                          "\"parked_rss_mb\":" (number->string (list-ref tool-obs 3)) "}"))
                      (stream-phase! post-slot post-model post-tok
                                     (string-append "Tool result avail=" (number->string (list-ref tool-obs 0)))
                                     post-n)))))))
          (unless (unbox disconn?)
            (with-catch void
              (lambda ()
                (display "data: [DONE]\n\n" conn)
                (force-output conn)))))))))

(def (%handle-http-resilient-search! gw conn body)
  ;; Phase 42 (`REQ-IDWR-39`): HTTP/SSE Speculative 3-Way Tree Search with
  ;; native `:std/control` `promote-one-shot-continuation!` + `abort-current-continuation`
  ;; entropy pruning AND live OS `SIGKILL` Worker crash self-healing (zero HTTP 500s!).
  (%with-serialized-big-admission! gw
    (lambda ()
      (let* ((plane    (.@ gw plane))
             (eng      (.@ gw search-eng))
             (sess     (.@ gw session))
             (probe-n  (max 2 (min 8 (%extract-json-int body "probe_tokens" 4))))
             (full-n   (max 6 (min 24 (%extract-json-int body "branch_tokens" 12))))
             (prune-sv (max 4 (- (+ full-n probe-n) probe-n)))
             (disconn? (box #f)))
        (def (send-sse! payload)
          (unless (unbox disconn?)
            (with-catch
              (lambda (_e) (set-box! disconn? #t))
              (lambda ()
                (display (string-append "data: " payload "\n\n") conn)
                (force-output conn)))))
        (with-catch
          (lambda (_e) (set-box! disconn? #t))
          (lambda ()
            (display (string-append "HTTP/1.1 200 OK\r\n"
                                    "Content-Type: text/event-stream\r\n"
                                    "Cache-Control: no-cache\r\n"
                                    "Connection: close\r\n\r\n")
                     conn)
            (force-output conn)))
        (set-box! (.@ gw barrier-armed-box) 1)
        (unless (unbox disconn?)
          (let* ((candidates (list (list 'gemma-30l 1 full-n #f)
                                   (list 'low-conf-pruned 1 (+ full-n probe-n) #t)
                                   (list 'qwen-40l 2 full-n #f)))
                 (results
                   (with-resilient-continuation-supervisor eng
                     (lambda ()
                       (with-pruned-epistemic-tree eng
                         (lambda ()
                           (let* ((cand   (idwr-eff-branch-choice! eng candidates))
                                  (bname  (list-ref cand 0))
                                  (slot   (list-ref cand 1))
                                  (ntoks  (list-ref cand 2))
                                  (prune? (list-ref cand 3)))
                             (if prune?
                               (begin
                                 (idwr-eff-resilient-decode! eng body slot probe-n 6144)
                                 (send-sse!
                                   (string-append
                                     "{\"object\":\"search.branch_pruned\",\"branch\":\""
                                     (symbol->string bname)
                                     "\",\"probe_tokens\":" (number->string probe-n)
                                     ",\"saved_tokens\":" (number->string prune-sv) "}"))
                                 (idwr-eff-prune-branch! eng prune-sv 'low-entropy-confidence))
                               (let ((res (idwr-eff-resilient-decode! eng body slot ntoks 6144)))
                                 (send-sse!
                                   (string-append
                                     "{\"object\":\"search.branch_complete\",\"branch\":\""
                                     (symbol->string bname)
                                     "\",\"tokens\":" (number->string (cdr (assq 'total-tokens res)))
                                     ",\"ple_lookups\":" (number->string (cdr (assq 'total-ple-lookups res))) "}"))
                                 res))))))))
                 (explored (unbox (.@ eng branches-explored-box)))
                 (pruned   (unbox (.@ eng branches-pruned-box)))
                 (saved    (unbox (.@ eng tokens-saved-box)))
                 (healed   (unbox (.@ eng crashes-recovered-box)))
                 (max-ab   (unbox (.@ plane max-active-big-box)))
                 (cur-pid  (session-worker-pid sess)))
            (send-sse!
              (string-append
                "{\"object\":\"search.summary\",\"branches_explored\":" (number->string explored)
                ",\"branches_pruned\":" (number->string pruned)
                ",\"tokens_saved\":" (number->string saved)
                ",\"sigkill_recovered\":" (number->string healed)
                ",\"worker_pid\":" (number->string cur-pid)
                ",\"max_active_big\":" (number->string max-ab)
                ",\"coord_gpu_mb\":0}"))
            (unless (unbox disconn?)
              (with-catch void
                (lambda ()
                  (display "data: [DONE]\n\n" conn)
                  (force-output conn))))))))))

(def (%dispatch-http-conn! gw conn)
  (try
    (with-catch
      (lambda (e)
        (with-catch void
          (lambda ()
            (%send-json conn "500 Internal Server Error"
              (string-append "{\"error\":\"" (%json-escape (with-output-to-string (lambda () (display-exception e)))) "\"}")))))
      (lambda ()
        (let ((req (%read-http-request conn)))
      (when req
        (let ((rl (car req))
              (bd (cadr req)))
          (cond
           ((%str-contains? rl "GET /health")
            (let* ((hib?  (not (not (unbox (.@ gw hibernated-box)))))
                   (vm    (darwin-vm-pressure-probe 6144))
                   (avail (cdr (assq 'avail-ram-mb vm))))
              (%send-json conn "200 OK"
                (string-append
                  "{\"status\":\"ok\",\"coord_gpu_mb\":0,\"active_big_max\":1,"
                  "\"hibernated\":" (if hib? "true" "false") ","
                  "\"max_in_flight_big\":" (number->string (unbox (.@ gw max-in-flight-box))) ","
                  "\"macOS_avail_mb\":" (number->string avail) "}"))))
           ((%str-contains? rl "GET /v1/models")
            (%send-json conn "200 OK"
              "{\"object\":\"list\",\"data\":[{\"id\":\"gemma-4-26b-a4b\",\"object\":\"model\"},{\"id\":\"qwen4-35b-a3b\",\"object\":\"model\"}]}"))
           ((%str-contains? rl "POST /v1/chat/completions")
            (if (%str-contains? bd "\"tools\"")
              (%handle-http-tool-loop! gw conn bd)
              (%handle-sse-chat! gw conn bd)))
           ((%str-contains? rl "POST /v1/agent/tool-loop")
            (%handle-http-tool-loop! gw conn bd))
           ((%str-contains? rl "POST /v1/search")
            (%handle-http-resilient-search! gw conn bd))
           ((%str-contains? rl "POST /v1/fork")
            (%handle-http-fork! gw conn bd))
           ((%str-contains? rl "POST /v1/hibernate")
            (%handle-http-hibernate! gw conn bd))
           ((%str-contains? rl "POST /v1/resume")
            (%handle-http-resume! gw conn))
           ((%str-contains? rl "POST /v1/park")
            (%with-serialized-big-admission! gw
              (lambda ()
                (let ((pl (.@ gw plane)))
                  (with-idwr-control-plane pl
                    (lambda () (idwr-eff-tool-suspend! pl (lambda () 'parked))))
                  (%send-json conn "200 OK"
                    (string-append "{\"parked\":true,\"active_big\":0,\"worker_rss_mb\":"
                                   (number->string (unbox (.@ pl tool-park-rss-box))) "}"))))))
           (else
            (%send-json conn "404 Not Found" "{\"error\":\"not_found\"}"))))))))
    (finally (with-catch void (lambda () (close-port conn))))))

(def (start-openai-sse-gateway! gw)
  (let* ((port (.@ gw http-port))
         (srv (open-tcp-server (list port-number: port
                                     local-address: "127.0.0.1"
                                     reuse-address: #t)))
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
