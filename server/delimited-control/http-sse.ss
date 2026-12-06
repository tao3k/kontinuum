;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 38: OpenAI-Compatible HTTP/1.1 + SSE Delimited Streaming Gateway
;;; (`server/delimited-control/http-sse.ss`, `+http-sse`, `REQ-IDWR-35`).
;;;   Runs in the 0-MB-GPU Coordinator OS process and exposes:
;;;     - `GET  /health`              -> 200 OK JSON (live Darwin avail + coord_gpu_mb=0)
;;;     - `GET  /v1/models`           -> 200 OK OpenAI model catalog
;;;     - `POST /v1/chat/completions` -> 200 OK `text/event-stream` armed with
;;;       `with-idwr-commit-barrier`, streaming real GGUF BPE UTF-8 pieces via
;;;       `with-token-stream-handler` + `idwr-eff-stream-decode!` + `data: [DONE]`
;;;     - `POST /v1/park`             -> One-shot zero-slab tool-park (`active_big=0`)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh
        :tao3k/kontinuum/server/idwr-mesh/remote-moe-worker
        :tao3k/kontinuum/server/idwr-mesh/desktop-session
        :tao3k/kontinuum/server/idwr-mesh/gguf-tokenizer
        :tao3k/kontinuum/server/delimited-control/control-plane
        :tao3k/kontinuum/server/delimited-control/streaming)

(export
  idwr-openai-sse-admitted?
  idwr-sse-disconnect-abort-admitted?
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
  engine-id:          'idwr-openai-sse-gateway
  role:               'openai-sse-http-gateway
  http-port:          19440
  session:            #f
  plane:              #f
  streamer:           #f
  tok-gemma:          #f
  tok-qwen:           #f
  srv-box:            #f
  run-box:            #f
  thread-box:           #f
  barrier-armed-box:    #f
  disconnect-aborts-box: #f
  tokens-saved-box:     #f
  last-disconn-sent-box: #f)

(def (make-openai-sse-gateway p-http-port p-session p-plane p-tok-gemma p-tok-qwen)
  (.o (:: @ IdwrOpenAiSseGateway.)
    http-port:             p-http-port
    session:               p-session
    plane:                 p-plane
    streamer:              (make-delimited-token-streamer)
    tok-gemma:             p-tok-gemma
    tok-qwen:              p-tok-qwen
    srv-box:               (box #f)
    run-box:               (box #f)
    thread-box:            (box #f)
    barrier-armed-box:     (box 0)
    disconnect-aborts-box: (box 0)
    tokens-saved-box:      (box 0)
    last-disconn-sent-box: (box 0)))

(def (%handle-sse-chat! gw conn body)
  (let* ((is-gemma? (%str-contains? body "gemma"))
         (slot      (if is-gemma? 1 2))
         (model-id  (if is-gemma? "gemma-4-26b-a4b" "qwen4-35b-a3b"))
         (tok       (if is-gemma? (.@ gw tok-gemma) (.@ gw tok-qwen)))
         (max-toks  (max 1 (min 64 (%extract-json-int body "max_tokens" 12))))
         (plane     (.@ gw plane))
         (strm      (.@ gw streamer))
         (disconn?  (box #f)))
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
            (force-output conn)))))))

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
                          (try
                            (let ((req (%read-http-request conn)))
                              (when req
                                (let ((rl (car req))
                                      (bd (cadr req)))
                                  (cond
                                   ((%str-contains? rl "GET /health")
                                    (let* ((cl (unbox (.@ (.@ gw session) client-box)))
                                           (vm (remote-moe-vm-telemetry cl 6144)))
                                      (%send-json conn "200 OK"
                                        (string-append
                                          "{\"status\":\"ok\",\"coord_gpu_mb\":0,\"active_big_max\":1,"
                                          "\"macOS_avail_mb\":" (number->string (cdr (assq 'avail-ram-mb vm))) "}"))))
                                   ((%str-contains? rl "GET /v1/models")
                                    (%send-json conn "200 OK"
                                      "{\"object\":\"list\",\"data\":[{\"id\":\"gemma-4-26b-a4b\",\"object\":\"model\"},{\"id\":\"qwen4-35b-a3b\",\"object\":\"model\"}]}"))
                                   ((%str-contains? rl "POST /v1/chat/completions")
                                    (%handle-sse-chat! gw conn bd))
                                   ((%str-contains? rl "POST /v1/park")
                                    (let ((pl (.@ gw plane)))
                                      (with-idwr-control-plane pl
                                        (lambda () (idwr-eff-tool-suspend! pl (lambda () 'parked))))
                                      (%send-json conn "200 OK"
                                        (string-append "{\"parked\":true,\"active_big\":0,\"worker_rss_mb\":"
                                                       (number->string (unbox (.@ pl tool-park-rss-box))) "}"))))
                                   (else
                                    (%send-json conn "404 Not Found" "{\"error\":\"not_found\"}"))))))
                            (finally (with-catch void (lambda () (close-port conn))))))
                        (when (unbox run-b) (lp))))))
                (list 'kont-openai-sse-gw port))))
      (set-box! (.@ gw thread-box) th)
      (thread-start! th)
      gw)))

(def (stop-openai-sse-gateway! gw)
  (set-box! (.@ gw run-box) #f)
  (let ((srv (unbox (.@ gw srv-box))))
    (when srv (with-catch void (lambda () (close-port srv))))))
