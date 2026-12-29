;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 43 Live Apple M2 Pro Harness (`REQ-IDWR-40`):
;;;   Primary OpenAI `POST /v1/chat/completions` Pre-First-Byte OS `SIGKILL`
;;;   Self-Healing + Lock-Free Unified `GET /v1/telemetry` & Modular
;;;   `http-agent-routes.ss` Verification.

(import :std/sync/atomic (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/resilient-search
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse)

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

(def (%extract-json-int hay key)
  (let* ((pat (string-append "\"" key "\":"))
         (hn (string-length hay))
         (pn (string-length pat)))
    (let lp ((i 0))
      (if (> (+ i pn) hn) -1
        (if (string=? (substring hay i (+ i pn)) pat)
          (let num ((j (+ i pn)) (v 0))
            (if (and (< j hn) (char-numeric? (string-ref hay j)))
              (num (+ j 1) (+ (* v 10) (- (char->integer (string-ref hay j)) 48)))
              v))
          (lp (+ i 1)))))))

(def (%http-call port method path body)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (let ((req (if body
                   (string-append method " " path " HTTP/1.1\r\n"
                                  "Host: 127.0.0.1\r\n"
                                  "Content-Type: application/json\r\n"
                                  "Content-Length: " (number->string (string-length body)) "\r\n"
                                  "Connection: close\r\n\r\n"
                                  body)
                   (string-append method " " path " HTTP/1.1\r\n"
                                  "Host: 127.0.0.1\r\n"
                                  "Connection: close\r\n\r\n"))))
        (display req p)
        (force-output p)
        (let lp ((acc '()))
          (let ((ln (read-line p)))
            (if (eof-object? ln)
              (apply string-append (reverse acc))
              (lp (cons (string-append ln "\n") acc))))))
      (finally (with-catch void (lambda () (close-port p)))))))

(def (run-phase43-chat-sigkill-telemetry-test!)
  ;; 0. Formal C11 REQ-IDWR-40 contract assertions
  (unless (idwr-http-chat-resilience-admitted? 1 1 10 1 1 1 1 0 0) (error "req40 valid failed"))
  (when (idwr-http-chat-resilience-admitted? 0 0 10 0 1 1 1 0 0) (error "req40 drop sigkill should fail"))
  (when (idwr-http-chat-resilience-admitted? 1 1 10 1 0 0 1 0 0) (error "req40 skip telemetry should fail"))
  (when (idwr-http-chat-resilience-admitted? 1 1 10 1 1 1 1 256 0) (error "req40 leak gpu should fail"))
  (displayln "P43_CONTRACT_REQ_IDWR_40_OK")

  (let* ((worker-port 19481)
         (http-port   19482)
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess  (make-worker-session-controller worker-port))
         (plane (make-idwr-delimited-control-plane sess))
         (tg    (open-gguf-bpe-tokenizer g4-path))
         (tq    (open-gguf-bpe-tokenizer q4-path))
         (gw    (make-openai-sse-gateway http-port sess plane tg tq)))
    (try
      (displayln "=== Phase 43 REQ-IDWR-40: Primary /v1/chat/completions SIGKILL Self-Heal + /v1/telemetry ===")
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      ;; 1. Chaos Injection: send REAL OS `kill -9` killing Worker right before OpenAI chat!
      (let* ((old-pid (session-worker-pid sess))
             (kp (open-process (list path: "/bin/kill"
                                     arguments: (list "-9" (number->string old-pid))))))
        (process-status kp)
        (close-port kp)
        (thread-sleep! 0.25)
        (displayln "[1-sigkill-before-chat] killed live Worker OS PID=" old-pid " with kill -9!")

        ;; 2. Client hits primary OpenAI POST /v1/chat/completions expecting 200 OK + 10/10 chunks!
        (let* ((rc (%http-call http-port "POST" "/v1/chat/completions"
                     "{\"model\":\"qwen4-35b-a3b\",\"max_tokens\":10,\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"Recover from SIGKILL cleanly\"}]}"))
               (chat-200  (%has? rc "200 OK"))
               (zero-500  (not (%has? rc "500 Internal Server Error")))
               (nchunks   (%count-substr rc "\"object\":\"chat.completion.chunk\""))
               (done-ok   (%has? rc "data: [DONE]"))
               (new-pid   (session-worker-pid sess))
               (pid-diff  (and (> new-pid 0) (not (= new-pid old-pid)))))
          (displayln "[2-chat-healed] http_200=" chat-200 " zero_500=" zero-500
                     " old_pid=" old-pid " -> new_pid=" new-pid " (distinct=" pid-diff ")"
                     " chunks=" nchunks "/10 done=" done-ok)
          (unless (and chat-200 zero-500 pid-diff (= nchunks 10) done-ok)
            (error "Phase 43 Step 2 primary chat SIGKILL heal failed" rc))

          ;; 3. Lock-free GET /v1/telemetry reports full unified delimited-control metrics!
          (let* ((rt (%http-call http-port "GET" "/v1/telemetry" #f))
                 (tel-200   (%has? rt "200 OK"))
                 (tel-heal  (%extract-json-int rt "sigkill_recovered"))
                 (tel-ser   (%extract-json-int rt "serialized_ops"))
                 (tel-gpu   (%extract-json-int rt "coord_gpu_mb"))
                 (tel-ab    (%extract-json-int rt "max_active_big"))
                 (tel-avail (%extract-json-int rt "macOS_avail_mb")))
            (displayln "[3-telemetry] http_200=" tel-200
                       " sigkill_recovered=" tel-heal
                       " serialized_ops=" tel-ser
                       " max_active_big=" tel-ab
                       " coord_gpu_mb=" tel-gpu
                       " macOS_avail_mb=" tel-avail)
            (unless (and tel-200 (>= tel-heal 1) (>= tel-ser 1) (= tel-gpu 0) (<= tel-ab 1) (> tel-avail 0))
              (error "Phase 43 Step 3 /v1/telemetry failed" rt))

            ;; 4. Final C11 REQ-IDWR-40 gate + clean shutdown!
            (stop-openai-sse-gateway! gw)
            (let* ((max-ab  (atomic-box-ref (.@ plane max-active-big-box)))
                   (nan     (atomic-box-ref (.@ plane total-nan-box)))
                   (exit-st (session-close! sess))
                   (sum     (session-summary sess))
                   (req40   (idwr-http-chat-resilience-admitted?
                              tel-heal (if (and chat-200 zero-500) 1 0)
                              nchunks (if done-ok 1 0)
                              (if tel-200 1 0) (if (>= tel-heal 1) 1 0)
                              max-ab 0 nan)))
              (displayln "[4-summary] max_active_big=" max-ab
                         " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB"
                         " (delta=" (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                         " worker_exit=" exit-st
                         " req40=" req40)
              (unless (and req40 (= exit-st 0))
                (error "Phase 43 REQ-IDWR-40 failed" req40 exit-st))
              (displayln "HARNESS-OK")))))
      (finally
        (stop-openai-sse-gateway! gw)
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)
        (session-close! sess)))))

(run-phase43-chat-sigkill-telemetry-test!)
