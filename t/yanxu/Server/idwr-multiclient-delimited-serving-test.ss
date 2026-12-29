;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 40 Live Apple M2 Pro Harness (`REQ-IDWR-37`):
;;;   Multi-Client Concurrent HTTP/SSE Serialized Single-Active-Big-MoE Admission
;;;   + OpenAI `stream: false` JSON + Native `:std/control` Delimited REST Surface
;;;   (`/v1/fork`, `/v1/hibernate`, `/v1/resume`) in the 0-MB-GPU Coordinator.

(import :std/sync/atomic (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse)

(def (%str-contains? hay needle)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (> nn hn)
      #f
      (let lp ((i 0))
        (cond ((> (+ i nn) hn) #f)
              ((string=? (substring hay i (+ i nn)) needle) #t)
              (else (lp (+ i 1))))))))

(def (%count-substr hay needle)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (let lp ((i 0) (cnt 0))
      (cond ((> (+ i nn) hn) cnt)
            ((string=? (substring hay i (+ i nn)) needle) (lp (+ i nn) (+ cnt 1)))
            (else (lp (+ i 1) cnt))))))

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

(def (%resolve rel)
  (let lp ((ps '("" "../../../")))
    (if (null? ps) (error "Model file not found" rel)
      (let ((p (string-append (car ps) rel)))
        (if (file-exists? p) p (lp (cdr ps)))))))

(def (run-phase40-multiclient-serving-test!)
  ;; 0. Formal C11 REQ-IDWR-37 contract assertions
  (unless (idwr-multiclient-serving-admitted? 3 3 1 1 1 1 1 0 0) (error "req37 valid failed"))
  (when (idwr-multiclient-serving-admitted? 3 2 1 1 1 1 1 0 0) (error "req37 drop client should fail"))
  (when (idwr-multiclient-serving-admitted? 3 3 2 1 1 1 2 0 0) (error "req37 parallel race should fail"))
  (when (idwr-multiclient-serving-admitted? 3 3 1 1 0 1 1 0 0) (error "req37 skip fork should fail"))
  (displayln "P40_CONTRACT_REQ_IDWR_37_OK")

  (let* ((worker-port 19451)
         (http-port   19452)
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess  (make-worker-session-controller worker-port))
         (plane (make-idwr-delimited-control-plane sess))
         (tg    (open-gguf-bpe-tokenizer g4-path))
         (tq    (open-gguf-bpe-tokenizer q4-path))
         (gw    (make-openai-sse-gateway http-port sess plane tg tq)))
    (try
      (displayln "=== Phase 40 REQ-IDWR-37: Multi-Client Serialized Admission + Delimited HTTP/REST ===")
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      ;; 1. Launch 3 REAL CONCURRENT HTTP clients hitting Qwen4 SSE, Gemma4 SSE,
      ;;    and Qwen4 `stream: false` JSON simultaneously + lock-free GET /health!
      (let* ((t1 (thread-start!
                   (make-thread
                     (lambda ()
                       (%http-call http-port "POST" "/v1/chat/completions"
                         "{\"model\":\"qwen4-35b-a3b\",\"max_tokens\":8,\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"Write verified C11\"}]}")))))
             (t2 (thread-start!
                   (make-thread
                     (lambda ()
                       (%http-call http-port "POST" "/v1/chat/completions"
                         "{\"model\":\"gemma-4-26b-a4b\",\"max_tokens\":8,\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"Explain delimited continuations\"}]}")))))
             (t3 (thread-start!
                   (make-thread
                     (lambda ()
                       (%http-call http-port "POST" "/v1/chat/completions"
                         "{\"model\":\"qwen4-35b-a3b\",\"max_tokens\":6,\"stream\":false,\"messages\":[{\"role\":\"user\",\"content\":\"Summarize single-active MoE\"}]}")))))
             (_  (thread-sleep! 0.05))
             (rh (%http-call http-port "GET" "/health" #f))
             (r1 (thread-join! t1))
             (r2 (thread-join! t2))
             (r3 (thread-join! t3))
             (c1-ok (and (%str-contains? r1 "200 OK")
                         (= (%count-substr r1 "\"object\":\"chat.completion.chunk\"") 8)
                         (%str-contains? r1 "data: [DONE]")))
             (c2-ok (and (%str-contains? r2 "200 OK")
                         (= (%count-substr r2 "\"object\":\"chat.completion.chunk\"") 8)
                         (%str-contains? r2 "data: [DONE]")))
             (c3-ok (and (%str-contains? r3 "200 OK")
                         (%str-contains? r3 "\"object\":\"chat.completion\"")
                         (%str-contains? r3 "\"completion_tokens\":6")))
             (h-ok  (and (%str-contains? rh "200 OK") (%str-contains? rh "\"coord_gpu_mb\":0")))
             (comp-n (+ (if c1-ok 1 0) (if c2-ok 1 0) (if c3-ok 1 0)))
             (max-if (delimited-gateway-counter-ref (.@ gw max-in-flight-atomic))))
        (displayln "[1-concurrent-3clients] c1_qwen_sse=" c1-ok
                   " c2_gemma_sse=" c2-ok
                   " c3_nonstream_json=" c3-ok
                   " lockfree_health=" h-ok
                   " max_in_flight_big=" max-if
                   " serialized_ops=" (delimited-gateway-counter-ref (.@ gw serialized-count-atomic)))
        (unless (and (= comp-n 3) h-ok (= max-if 1))
          (error "Phase 40 Step 1 concurrent admission failed" comp-n h-ok max-if))

        ;; 2. HTTP POST /v1/fork -> native :std/control COW multi-shot cross-model counterfactual fork!
        (let* ((rf (%http-call http-port "POST" "/v1/fork"
                     "{\"max_tokens\":6,\"prompt\":\"Compare Gemma and Qwen\"}"))
               (fork-ok (and (%str-contains? rf "200 OK")
                             (%str-contains? rf "\"forked\":true")
                             (%str-contains? rf "\"multishot_promoted\":true")
                             (%str-contains? rf "\"branches\":2")
                             (%str-contains? rf "\"gemma_tokens\":6")
                             (%str-contains? rf "\"qwen_tokens\":6")
                             (%str-contains? rf "\"max_active_big\":1"))))
          (displayln "[2-http-cow-fork] fork_ok=" fork-ok " resp_ok=" (%str-contains? rf "\"forked\":true"))
          (unless fork-ok (error "Phase 40 Step 2 HTTP /v1/fork failed" rf))

          ;; 3. HTTP POST /v1/hibernate (0 MiB Worker exit) -> GET /health -> POST /v1/resume (new PID!)
          (let* ((rhib (%http-call http-port "POST" "/v1/hibernate"
                         "{\"model\":\"qwen4-35b-a3b\",\"pre_tokens\":4,\"remaining_tokens\":4}"))
                 (hib-ok (and (%str-contains? rhib "200 OK")
                              (%str-contains? rhib "\"hibernated\":true")
                              (%str-contains? rhib "\"worker_rss_mb\":0")))
                 (rh2    (%http-call http-port "GET" "/health" #f))
                 (h2-ok  (and (%str-contains? rh2 "200 OK") (%str-contains? rh2 "\"hibernated\":true")))
                 (rres   (%http-call http-port "POST" "/v1/resume" "{}"))
                 (res-ok (and (%str-contains? rres "200 OK")
                              (%str-contains? rres "\"resumed\":true")
                              (%str-contains? rres "\"seal_verified\":true")
                              (%str-contains? rres "\"pid_distinct\":true")
                              (%str-contains? rres "\"post_tokens\":4")
                              (%str-contains? rres "\"max_active_big\":1")))
                 (hib-res-ok (and hib-ok h2-ok res-ok)))
            (displayln "[3-http-hibernate-resume] hib_0mb=" hib-ok
                       " health_while_hib=" h2-ok
                       " cold_boot_resume_new_pid=" res-ok)
            (unless hib-res-ok (error "Phase 40 Step 3 HTTP hibernate/resume failed" rhib rh2 rres))

            ;; 4. Final C11 REQ-IDWR-37 gate + clean shutdown!
            (stop-openai-sse-gateway! gw)
            (let* ((max-ab (atomic-box-ref (.@ plane max-active-big-box)))
                   (nan    (atomic-box-ref (.@ plane total-nan-box)))
                   (exit-st (session-close! sess))
                   (sum    (session-summary sess))
                   (req37  (idwr-multiclient-serving-admitted?
                             3 comp-n max-if
                             (if c3-ok 1 0) (if fork-ok 1 0) (if hib-res-ok 1 0)
                             max-ab 0 nan)))
              (displayln "[4-summary] max_in_flight=" max-if
                         " max_active_big=" max-ab
                         " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB"
                         " (delta=" (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                         " worker_exit=" exit-st
                         " req37=" req37)
              (unless (and req37 (= exit-st 0))
                (error "Phase 40 REQ-IDWR-37 failed" req37 exit-st))
              (displayln "HARNESS-OK")))))
      (finally
        (stop-openai-sse-gateway! gw)
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)
        (session-close! sess)))))

(run-phase40-multiclient-serving-test!)
