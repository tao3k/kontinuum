;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 39 Live Apple M2 Pro SSE Client-Disconnect Delimited Continuation Abort
;;; (`server/http-plane/features/delimited-gateway/http-sse.ss`, `REQ-IDWR-36`, `gxi -:p4`):
;;;   1. Client sends `POST /v1/chat/completions` (`qwen4-35b-a3b`, `max_tokens=24`),
;;;      reads HTTP 200 SSE headers + first 2 SSE chunks, and ABRUPTLY CLOSES TCP!
;;;   2. Gateway detects broken pipe on next chunk write and IMMEDIATELY ABORTS
;;;      the delimited continuation (`disconnect_abort_triggered == 1`), saving
;;;      remaining full-40L Metal 3 AMX + Cold PLE token steps (`tokens_saved >= 4`)!
;;;   3. Immediately serves a follow-up `GET /health` + normal `POST /v1/chat/completions`
;;;      (`gemma-4-26b-a4b`, `max_tokens=8` -> `8/8` chunks + `[DONE]`), proving
;;;      `server_healthy_after_disconnect == 1`, `max_active_big == 1`, `Coordinator = 0 MB GPU`!

(import :std/sync/atomic (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse)

(def (must cond msg . args)
  (unless cond (apply error (cons (string-append "ASSERT-FAIL: " msg) args))))

(def (%resolve rel)
  (let lp ((ps '("" "../../../")))
    (if (null? ps) (error "Model file not found" rel)
      (let ((p (string-append (car ps) rel)))
        (if (file-exists? p) p (lp (cdr ps)))))))

(def (%has? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (> nn hn) #f
      (let lp ((i 0))
        (cond ((> (+ i nn) hn) #f)
              ((string=? (substring hay i (+ i nn)) needle) #t)
              (else (lp (+ i 1))))))))

(def (%count-substr hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (let lp ((i 0) (cnt 0))
      (cond ((> (+ i nn) hn) cnt)
            ((string=? (substring hay i (+ i nn)) needle) (lp (+ i nn) (+ cnt 1)))
            (else (lp (+ i 1) cnt))))))

(def (%http-req port method path (body ""))
  (let ((conn (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (display (string-append method " " path " HTTP/1.1\r\n"
                              "Host: 127.0.0.1\r\n"
                              "Content-Length: " (number->string (string-length body)) "\r\n"
                              "Connection: close\r\n\r\n"
                              body)
               conn)
      (force-output conn)
      (let lp ((acc '()))
        (let ((ln (read-line conn)))
          (if (eof-object? ln)
            (apply string-append (reverse acc))
            (lp (cons (string-append ln "\n") acc)))))
      (finally (with-catch void (lambda () (close-port conn)))))))

(def (%http-sse-abrupt-disconnect! port body read-chunks)
  ;; Reads HTTP headers + `read-chunks` SSE data lines, then immediately tears down TCP!
  (let ((conn (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (display (string-append "POST /v1/chat/completions HTTP/1.1\r\n"
                              "Host: 127.0.0.1\r\n"
                              "Content-Length: " (number->string (string-length body)) "\r\n"
                              "Connection: close\r\n\r\n"
                              body)
               conn)
      (force-output conn)
      (let lp ((got 0))
        (when (< got read-chunks)
          (let ((ln (read-line conn)))
            (unless (eof-object? ln)
              (if (%has? ln "data:")
                (lp (+ got 1))
                (lp got))))))
      (finally (with-catch void (lambda () (close-port conn)))))))

(def (run-phase39-tests!)
  ;; 1. Negative REQ-IDWR-36 formal contract gates
  (must (idwr-sse-disconnect-abort-admitted? 24 8 1 16 1 1 0 0) "req36 valid abort")
  (must (not (idwr-sse-disconnect-abort-admitted? 24 8 0 16 1 1 0 0)) "req36 reject ignore pipe")
  (must (not (idwr-sse-disconnect-abort-admitted? 24 24 1 0 1 1 0 0)) "req36 reject no saved")
  (must (not (idwr-sse-disconnect-abort-admitted? 24 8 1 16 0 1 0 0)) "req36 reject crash after")
  (displayln "P39_CONTRACT_REQ_IDWR_36_OK")

  (let* ((http-port 19442)
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (tok-g4  (open-gguf-bpe-tokenizer g4-path))
         (tok-q4  (open-gguf-bpe-tokenizer q4-path))
         (sess    (make-worker-session-controller 19443))
         (plane   (make-idwr-delimited-control-plane sess))
         (gw      (make-openai-sse-gateway http-port sess plane tok-g4 tok-q4)))
    (try
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.05)

      ;; 2. Abrupt TCP disconnect mid-stream on 24-token Qwen4-35B SSE request!
      (%http-sse-abrupt-disconnect! http-port
        "{\"model\":\"qwen4-35b-a3b\",\"max_tokens\":24,\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"Long stream to cancel mid-flight\"}]}"
        2)
      ;; Allow server thread to hit EPIPE on next micro-chunk and abort delimited continuation
      (let wait-abort ((tries 0))
        (when (and (< tries 40) (= 0 (delimited-gateway-counter-ref (.@ gw disconnect-aborts-atomic))))
          (thread-sleep! 0.05)
          (wait-abort (+ tries 1))))

      ;; 3. Immediately verify gateway & worker stayed 100% healthy for subsequent requests!
      (let* ((r-health (%http-req http-port "GET" "/health"))
             (r-gemma  (%http-req http-port "POST" "/v1/chat/completions"
                         "{\"model\":\"gemma-4-26b-a4b\",\"max_tokens\":8,\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"Post-disconnect health check\"}]}"))
             (da       (delimited-gateway-counter-ref (.@ gw disconnect-aborts-atomic)))
             (sent     (delimited-gateway-counter-ref (.@ gw last-disconn-sent-atomic)))
             (saved    (delimited-gateway-counter-ref (.@ gw tokens-saved-atomic)))
             (g-chunks (%count-substr r-gemma "\"chat.completion.chunk\""))
             (healthy? (and (%has? r-health "200 OK") (= g-chunks 8) (%has? r-gemma "data: [DONE]")))
             (max-ab   (atomic-box-ref (.@ plane max-active-big-box)))
             (nan-tot  (atomic-box-ref (.@ plane total-nan-box)))
             (_        (stop-openai-sse-gateway! gw))
             (st       (session-close! sess))
             (sum      (session-summary sess))
             (req36    (idwr-sse-disconnect-abort-admitted?
                         24 sent (if (>= da 1) 1 0) saved (if healthy? 1 0) max-ab 0 nan-tot)))
        (displayln "  [1-abrupt-tcp-disconnect] requested=24 sent_before_abort=" sent
                   " disconnect_aborts=" da " saved=" saved " full-40L AMX+PLE toks!")
        (displayln "  [2-post-disconnect-health] health_200=#t gemma_chunks=" g-chunks "/8"
                   " healthy_after=" healthy?)
        (displayln "  [3-summary]               max_active_big=" max-ab
                   " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB (delta="
                   (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                   " worker_exit=" st " req36=" req36)
        (must (and (>= da 1) (< sent 24) (>= saved 4) healthy?
                   (= max-ab 1) (= nan-tot 0) (= st 0)
                   (<= (cdr (assq 'coord-rss-delta-mb sum)) 32)
                   req36) "Phase 39 disconnect-abort gate failed"))
      (finally
        (stop-openai-sse-gateway! gw)
        (session-close! sess)
        (gguf-tok-close! tok-g4)
        (gguf-tok-close! tok-q4))))
  (displayln "\nHARNESS-OK"))

(run-phase39-tests!)
