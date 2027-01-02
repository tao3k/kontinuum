;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 44 Live Apple M2 Pro Harness (`REQ-IDWR-41`):
;;;   Named Multi-Turn Session Timelines & FNV-1a-Sealed Time-Travel Rewind:
;;;     1. Named session `"alpha"` runs Turn 1 on `Gemma-4-26B` (6 toks) -> captures
;;;        `turn1_cursor` & FNV-1a `turn1_seal`, then Turn 2 on `Gemma-4-26B` (6 toks).
;;;     2. Independent named session `"beta"` runs Turn 1 on `Qwen4-35B` 40L + Cold PLE
;;;        (proving multi-session isolation with `session_count == 2`).
;;;     3. `POST /v1/sessions/rewind` rewinds `"alpha"` back to `target_turn = 1`,
;;;        verifies FNV-1a seal fail-closed, restores exact `turn1_cursor`, and
;;;        counterfactually branches forward on `Qwen4-35B` 40L + Cold PLE (8 toks)!
;;;     4. Verifies invalid rewind target (`target_turn = 99`) is rejected fail-closed
;;;        with HTTP 400, `max_active_big == 1`, Coordinator `0 MB GPU`, `REQ-IDWR-41`!

(import :std/sync/atomic (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline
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

(def (run-phase44-session-rewind-test!)
  ;; 0. Formal C11 REQ-IDWR-41 contract assertions
  (unless (idwr-session-rewind-admitted? 2 2 1 1 1 1 1 0 0) (error "req41 valid failed"))
  (when (idwr-session-rewind-admitted? 2 2 1 0 1 1 1 0 0) (error "req41 skip seal should fail"))
  (when (idwr-session-rewind-admitted? 2 2 1 1 0 1 1 0 0) (error "req41 cursor drift should fail"))
  (when (idwr-session-rewind-admitted? 2 2 1 1 1 0 1 0 0) (error "req41 no branch fork should fail"))
  (displayln "P44_CONTRACT_REQ_IDWR_41_OK")

  (let* ((worker-port 19491)
         (http-port   19492)
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess  (make-worker-session-controller worker-port))
         (plane (make-idwr-delimited-control-plane sess))
         (tg    (open-gguf-bpe-tokenizer g4-path))
         (tq    (open-gguf-bpe-tokenizer q4-path))
         (gw    (make-openai-sse-gateway http-port sess plane tg tq)))
    (try
      (displayln "=== Phase 44 REQ-IDWR-41: Named Session Timelines & FNV-1a Time-Travel Rewind ===")
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      ;; 1. Session "alpha" Turn 1 + Turn 2 on Gemma-4-26B, plus isolated session "beta" on Qwen4-35B!
      (let* ((ra1 (%http-call http-port "POST" "/v1/sessions/turn"
                    "{\"session_id\":\"alpha\",\"model\":\"gemma-4-26b-a4b\",\"max_tokens\":6,\"prompt\":\"Design proof architecture\"}"))
             (a1-cur  (%extract-json-int ra1 "cursor_tok"))
             (a1-seal (%extract-json-int ra1 "seal"))
             (ra2 (%http-call http-port "POST" "/v1/sessions/turn"
                    "{\"session_id\":\"alpha\",\"model\":\"gemma-4-26b-a4b\",\"max_tokens\":6,\"prompt\":\"Draft naive branch\"}"))
             (a2-idx  (%extract-json-int ra2 "turn_idx"))
             (rb1 (%http-call http-port "POST" "/v1/sessions/turn"
                    "{\"session_id\":\"beta\",\"model\":\"qwen4-35b-a3b\",\"max_tokens\":6,\"prompt\":\"Independent session beta\"}"))
             (rlst (%http-call http-port "GET" "/v1/sessions/list" #f))
             (scnt (%extract-json-int rlst "session_count")))
        (displayln "[1-multi-session-turns] alpha_t1_cursor=" a1-cur
                   " alpha_t1_seal=" a1-seal
                   " alpha_t2_idx=" a2-idx
                   " beta_200=" (%has? rb1 "200 OK")
                   " session_count=" scnt)
        (unless (and (%has? ra1 "200 OK") (> a1-cur 0) (= a2-idx 2) (%has? rb1 "200 OK") (= scnt 2))
          (error "Phase 44 Step 1 multi-session turns failed" ra1 ra2 rb1 rlst))

        ;; 2. Time-Travel Rewind "alpha" back to Turn 1 & branch counterfactually onto Qwen4-35B 40L + Cold PLE!
        (let* ((rrw (%http-call http-port "POST" "/v1/sessions/rewind"
                      "{\"session_id\":\"alpha\",\"target_turn\":1,\"model\":\"qwen4-35b-a3b\",\"max_tokens\":8,\"prompt\":\"Counterfactual Qwen4 40L branch\"}"))
               (rw-200    (%has? rrw "200 OK"))
               (seal-ok   (%has? rrw "\"seal_verified\":true"))
               (rest-cur  (%extract-json-int rrw "restored_cursor"))
               (cur-match (= rest-cur a1-cur))
               (br-turn   (%extract-json-int rrw "branch_turn"))
               (br-toks   (%extract-json-int rrw "branch_tokens"))
               (br-ple    (%extract-json-int rrw "branch_ple"))
               (br-qwen   (%has? rrw "\"branch_model\":\"qwen4-35b-a3b\""))
               (rbad      (%http-call http-port "POST" "/v1/sessions/rewind"
                            "{\"session_id\":\"alpha\",\"target_turn\":99,\"model\":\"qwen4-35b-a3b\"}"))
               (bad-400   (%has? rbad "400 Bad Request")))
          (displayln "[2-time-travel-rewind] http_200=" rw-200
                     " seal_verified=" seal-ok
                     " restored_cursor=" rest-cur " (exact_match=" cur-match ")"
                     " branch_turn=" br-turn " branch_qwen=" br-qwen
                     " branch_tokens=" br-toks "/8 ple=" br-ple
                     " invalid_turn_400=" bad-400)
          (unless (and rw-200 seal-ok cur-match (= br-turn 2) (= br-toks 8) (>= br-ple 8) br-qwen bad-400)
            (error "Phase 44 Step 2 time-travel rewind failed" rrw rbad))

          ;; 3. Final C11 REQ-IDWR-41 gate + clean shutdown!
          (stop-openai-sse-gateway! gw)
          (let* ((max-ab  (atomic-box-ref (.@ plane max-active-big-box)))
                 (nan     (atomic-box-ref (.@ plane total-nan-box)))
                 (exit-st (session-close! sess))
                 (sum     (session-summary sess))
                 (req41   (idwr-session-rewind-admitted?
                            scnt a2-idx 1
                            (if seal-ok 1 0) (if cur-match 1 0) (if br-qwen 1 0)
                            max-ab 0 nan)))
            (displayln "[3-summary] sessions=" scnt
                       " max_active_big=" max-ab
                       " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB"
                       " (delta=" (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                       " worker_exit=" exit-st
                       " req41=" req41)
            (unless (and req41 (= exit-st 0))
              (error "Phase 44 REQ-IDWR-41 failed" req41 exit-st))
            (displayln "HARNESS-OK"))))
      (finally
        (stop-openai-sse-gateway! gw)
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)
        (session-close! sess)))))

(run-phase44-session-rewind-test!)
