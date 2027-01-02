;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 38 Live Apple M2 Pro OpenAI-Compatible HTTP/1.1 + SSE Gateway Test
;;; (`server/http-plane/features/delimited-gateway/http-sse.ss`, `+http-sse`, `REQ-IDWR-35`, `gxi -:p4`):
;;;   Sends real TCP HTTP/1.1 requests to `127.0.0.1:19440` backed by our 0-MB-GPU
;;;   Coordinator + single-active-big-MoE Worker (port 19441) + real 248K/262K GGUF BPE:
;;;     1. `GET  /health` -> 200 OK JSON (`"coord_gpu_mb":0`)
;;;     2. `GET  /v1/models` -> 200 OK OpenAI list (`gemma-4-26b-a4b`, `qwen4-35b-a3b`)
;;;     3. `POST /v1/chat/completions` (`qwen4-35b-a3b`, `max_tokens=12`) -> 12 SSE chunks + `[DONE]`
;;;     4. `POST /v1/chat/completions` (`gemma-4-26b-a4b`, `max_tokens=8`) -> live hot-swap, 8 SSE chunks + `[DONE]`
;;;     5. `POST /v1/park` -> 0 big MoEs (`~275 MiB` RSS), clean shutdown (`worker_exit=0`).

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

(def (run-phase38-tests!)
  ;; 1. Negative REQ-IDWR-35 formal contract gates
  (must (idwr-openai-sse-admitted? 1 1 1 12 1 1 1 0 0) "req35 valid qwen sse")
  (must (not (idwr-openai-sse-admitted? 0 1 1 12 1 1 1 0 0)) "req35 reject skip health")
  (must (not (idwr-openai-sse-admitted? 1 1 1 12 0 1 1 0 0)) "req35 reject missing DONE")
  (must (not (idwr-openai-sse-admitted? 1 1 1 12 1 0 1 0 0)) "req35 reject unarmed barrier")
  (displayln "P38_CONTRACT_REQ_IDWR_35_OK")

  (let* ((http-port 19440)
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (tok-g4  (open-gguf-bpe-tokenizer g4-path))
         (tok-q4  (open-gguf-bpe-tokenizer q4-path))
         (sess    (make-worker-session-controller 19441))
         (plane   (make-idwr-delimited-control-plane sess))
         (gw      (make-openai-sse-gateway http-port sess plane tok-g4 tok-q4)))
    (try
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.05)

      (let* ((r-health (%http-req http-port "GET" "/health"))
             (r-models (%http-req http-port "GET" "/v1/models"))
             (r-qwen   (%http-req http-port "POST" "/v1/chat/completions"
                         "{\"model\":\"qwen4-35b-a3b\",\"max_tokens\":12,\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"Explain delimited continuations\"}]}"))
             (r-gemma  (%http-req http-port "POST" "/v1/chat/completions"
                         "{\"model\":\"gemma-4-26b-a4b\",\"max_tokens\":8,\"stream\":true,\"messages\":[{\"role\":\"user\",\"content\":\"Verify sparse MoE hot swap\"}]}"))
             (r-park   (%http-req http-port "POST" "/v1/park" "{}"))
             (h200?    (and (%has? r-health "200 OK") (%has? r-health "\"coord_gpu_mb\":0")))
             (m200?    (and (%has? r-models "200 OK") (%has? r-models "qwen4-35b-a3b") (%has? r-models "gemma-4-26b-a4b")))
             (q-chunks (%count-substr r-qwen "\"chat.completion.chunk\""))
             (g-chunks (%count-substr r-gemma "\"chat.completion.chunk\""))
             (q-done?  (%has? r-qwen "data: [DONE]"))
             (g-done?  (%has? r-gemma "data: [DONE]"))
             (sse200?  (and (%has? r-qwen "text/event-stream") (%has? r-gemma "text/event-stream")))
             (park-ok? (and (%has? r-park "200 OK") (%has? r-park "\"active_big\":0")))
             (bar-arm  (delimited-gateway-counter-ref (.@ gw barrier-armed-atomic)))
             (max-ab   (atomic-box-ref (.@ plane max-active-big-box)))
             (nan-tot  (atomic-box-ref (.@ plane total-nan-box)))
             (_        (stop-openai-sse-gateway! gw))
             (st       (session-close! sess))
             (sum      (session-summary sess))
             (req35    (idwr-openai-sse-admitted?
                         (if h200? 1 0) (if m200? 1 0) (if sse200? 1 0)
                         q-chunks (if (and q-done? g-done?) 1 0) bar-arm max-ab 0 nan-tot)))
        (displayln "  [1-GET /health]            ok=" h200?)
        (displayln "  [2-GET /v1/models]         ok=" m200?)
        (displayln "  [3-POST /v1/chat qwen40L]  chunks=" q-chunks "/12 done=" q-done?)
        (displayln "  [4-POST /v1/chat gemma30L] chunks=" g-chunks "/8 done=" g-done? " (hot-swapped, active_big<=1!)")
        (displayln "  [5-POST /v1/park+summary]  park_ok=" park-ok?
                   " commit_barrier=" bar-arm
                   " max_active_big=" max-ab
                   " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB (delta="
                   (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                   " worker_exit=" st " req35=" req35)
        (must (and h200? m200? sse200? (= q-chunks 12) (= g-chunks 8)
                   q-done? g-done? park-ok? (= bar-arm 1)
                   (= max-ab 1) (= nan-tot 0) (= st 0)
                   (<= (cdr (assq 'coord-rss-delta-mb sum)) 32)
                   req35) "OpenAI SSE gateway test failed"))
      (finally
        (stop-openai-sse-gateway! gw)
        (session-close! sess)
        (gguf-tok-close! tok-g4)
        (gguf-tok-close! tok-q4))))
  (displayln "\nHARNESS-OK"))

(run-phase38-tests!)
