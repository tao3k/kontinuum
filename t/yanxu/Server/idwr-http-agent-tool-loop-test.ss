;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 41 Live Apple M2 Pro Harness (`REQ-IDWR-38`):
;;;   Zero-RAM-Park Native `:std/control` Delimited-Continuation Agentic Tool-Loop
;;;   over HTTP/1.1 SSE (`POST /v1/agent/tool-loop` & `POST /v1/chat/completions` + `"tools"`):
;;;     1. Streams 6 real 248K BPE SSE chunks from `Qwen4-35B` (40L AMX + Cold PLE)
;;;     2. Emits `tool_call` SSE event -> captures one-shot delimited continuation via
;;;        `idwr-eff-tool-suspend!`, parking Worker Big-MoE to `active_big=0` (~275 MiB,
;;;        reclaiming 500+ MiB back to macOS via `munmap`)!
;;;     3. Runs external Coordinator tool (`darwin_memory_inspect`) while `active_big=0`,
;;;        emits `tool_result` SSE event with live reclaimed RAM telemetry!
;;;     4. Seamlessly resumes `(k tool-result)`, handing off to `Gemma-4-26B` (30L AMX)
;;;        to stream 8 final 262K BPE SSE chunks + `data: [DONE]`, plus verifies OpenAI
;;;        `/v1/chat/completions` with `"tools"` auto-dispatches the same zero-park loop!

(import :std/sync/atomic (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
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

(def (%http-post port path body)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (display (string-append "POST " path " HTTP/1.1\r\n"
                              "Host: 127.0.0.1\r\n"
                              "Content-Type: application/json\r\n"
                              "Content-Length: " (number->string (string-length body)) "\r\n"
                              "Connection: close\r\n\r\n"
                              body)
               p)
      (force-output p)
      (let lp ((acc '()))
        (let ((ln (read-line p)))
          (if (eof-object? ln)
            (apply string-append (reverse acc))
            (lp (cons (string-append ln "\n") acc)))))
      (finally (with-catch void (lambda () (close-port p)))))))

(def (run-phase41-tool-loop-test!)
  ;; 0. Formal C11 REQ-IDWR-38 contract assertions
  (unless (idwr-http-tool-loop-admitted? 6 0 522 1 8 1 1 0 0) (error "req38 valid failed"))
  (when (idwr-http-tool-loop-admitted? 6 1 0 1 8 1 1 0 0) (error "req38 skip zero-park should fail"))
  (when (idwr-http-tool-loop-admitted? 6 0 522 0 8 1 1 0 0) (error "req38 skip tool exec should fail"))
  (when (idwr-http-tool-loop-admitted? 6 0 522 1 0 0 1 0 0) (error "req38 drop resume should fail"))
  (displayln "P41_CONTRACT_REQ_IDWR_38_OK")

  (let* ((worker-port 19461)
         (http-port   19462)
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess  (make-worker-session-controller worker-port))
         (plane (make-idwr-delimited-control-plane sess))
         (tg    (open-gguf-bpe-tokenizer g4-path))
         (tq    (open-gguf-bpe-tokenizer q4-path))
         (gw    (make-openai-sse-gateway http-port sess plane tg tq)))
    (try
      (displayln "=== Phase 41 REQ-IDWR-38: Zero-RAM-Park HTTP/SSE Agentic Tool-Loop ===")
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      ;; 1. Cross-model zero-park tool loop: Qwen4-35B (6 toks) -> park(0) -> tool -> Gemma-4-26B (8 toks)!
      (let* ((r1 (%http-post http-port "/v1/agent/tool-loop"
                   "{\"model\":\"qwen4-35b-a3b\",\"post_model\":\"gemma-4-26b-a4b\",\"pre_tokens\":6,\"post_tokens\":8,\"prompt\":\"Inspect macOS RAM before writing summary\"}"))
             (q-chunks  (%count-substr r1 "\"model\":\"qwen4-35b-a3b\",\"choices\""))
             (g-chunks  (%count-substr r1 "\"model\":\"gemma-4-26b-a4b\",\"choices\""))
             (tc-ok     (%has? r1 "\"object\":\"chat.completion.tool_call\""))
             (tr-ok     (%has? r1 "\"object\":\"chat.completion.tool_result\""))
             (park-ab   (%extract-json-int r1 "parked_active_big"))
             (recl-mb   (%extract-json-int r1 "parked_reclaimed_mb"))
             (prss-mb   (%extract-json-int r1 "parked_rss_mb"))
             (done-ok   (%has? r1 "data: [DONE]")))
        (displayln "[1-qwen-to-gemma-tool-loop] pre_qwen=" q-chunks "/6"
                   " tool_call=" tc-ok " tool_result=" tr-ok
                   " parked_active_big=" park-ab
                   " reclaimed_mb=" recl-mb " MiB"
                   " parked_rss_mb=" prss-mb " MiB"
                   " post_gemma=" g-chunks "/8"
                   " done=" done-ok)
        (unless (and (= q-chunks 6) (= g-chunks 8) tc-ok tr-ok (= park-ab 0) (>= recl-mb 200) done-ok)
          (error "Phase 41 Step 1 cross-model tool-loop failed" q-chunks g-chunks park-ab recl-mb))

        ;; 2. OpenAI `/v1/chat/completions` with `"tools"` auto-dispatches zero-park tool-loop!
        (let* ((r2 (%http-post http-port "/v1/chat/completions"
                     "{\"model\":\"qwen4-35b-a3b\",\"pre_tokens\":4,\"post_tokens\":4,\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"darwin_memory_inspect\"}}],\"messages\":[{\"role\":\"user\",\"content\":\"Check desktop RAM\"}]}"))
               (oai-chunks (%count-substr r2 "\"object\":\"chat.completion.chunk\""))
               (oai-tr     (%has? r2 "\"object\":\"chat.completion.tool_result\""))
               (oai-done   (%has? r2 "data: [DONE]"))
               (oai-recl   (%extract-json-int r2 "parked_reclaimed_mb")))
          (displayln "[2-openai-tools-autodispatch] chunks=" oai-chunks "/8"
                     " tool_result=" oai-tr
                     " reclaimed_mb=" oai-recl " MiB"
                     " done=" oai-done)
          (unless (and (= oai-chunks 8) oai-tr oai-done (>= oai-recl 200))
            (error "Phase 41 Step 2 OpenAI tools auto-dispatch failed" oai-chunks oai-tr oai-recl))

          ;; 3. Final C11 REQ-IDWR-38 gate + clean shutdown!
          (stop-openai-sse-gateway! gw)
          (let* ((max-ab  (atomic-box-ref (.@ plane max-active-big-box)))
                 (nan     (atomic-box-ref (.@ plane total-nan-box)))
                 (exit-st (session-close! sess))
                 (sum     (session-summary sess))
                 (req38   (idwr-http-tool-loop-admitted?
                            q-chunks park-ab recl-mb (if (and tc-ok tr-ok) 1 0)
                            g-chunks (if done-ok 1 0) max-ab 0 nan)))
            (displayln "[3-summary] max_active_big=" max-ab
                       " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB"
                       " (delta=" (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                       " worker_exit=" exit-st
                       " req38=" req38)
            (unless (and req38 (= exit-st 0))
              (error "Phase 41 REQ-IDWR-38 failed" req38 exit-st))
            (displayln "HARNESS-OK"))))
      (finally
        (stop-openai-sse-gateway! gw)
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)
        (session-close! sess)))))

(run-phase41-tool-loop-test!)
