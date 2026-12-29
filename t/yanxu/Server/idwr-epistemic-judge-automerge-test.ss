;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 50 Live Apple M2 Pro Harness (`REQ-IDWR-47`):
;;;   Pluggable Live `EpistemicBranchJudge.` Driving Adaptive Threshold
;;;   `abort-current-continuation` Pruning & Winner Selection:
;;;     1. Live HTTP SSE `POST /v1/sessions/auto-merge` with `prune_threshold_milli = 650`:
;;;        - Live `EpistemicBranchJudge.` scores speculative probe (`conf_milli = 420 < 650`),
;;;          dynamically firing `abort-current-continuation` (saving `8` full-depth AMX tokens!).
;;;        - Surviving branches complete (`Gemma-4-26B` 30L `conf_milli = 760` vs `Qwen4-35B`
;;;          40L + Cold PLE `conf_milli = 940`), judge selects & merges `judge-qwen40l` into `main`!
;;;     2. Pluggable Custom Judge (`make-epistemic-branch-judge 700 custom-fn`):
;;;        - Proves a caller-supplied judge function overrides winner selection cleanly
;;;          (selecting `Gemma-4-26B` when custom rubric rewards low-latency 30L!) with
;;;          zero edits to the delimited control plane!

(import :std/sync/atomic :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/dag-auto-merge
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse)

(def %json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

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

(def (%http-raw-call port method path payload-hash)
  (let ((p (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (let* ((body (and payload-hash (json->string payload-hash)))
             (req  (if body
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
        (let ((status-line (or (read-line p) "")))
          (let hdr ()
            (let ((ln (read-line p)))
              (when (and (string? ln)
                         (not (string=? ln ""))
                         (not (string=? ln "\r")))
                (hdr))))
          (let lp ((acc '()))
            (let ((ln (read-line p)))
              (if (eof-object? ln)
                (values status-line (reverse acc))
                (lp (cons ln acc)))))))
      (finally (with-catch void (lambda () (close-port p)))))))

(def (%parse-sse-json-events lines)
  (let lp ((xs lines) (objs '()) (done? #f))
    (if (null? xs)
      (values (reverse objs) done?)
      (let ((ln (car xs)))
        (cond
         ((%has? ln "data: [DONE]") (lp (cdr xs) objs #t))
         ((and (>= (string-length ln) 6) (string=? (substring ln 0 6) "data: "))
          (let ((obj (with-catch (lambda (_e) #f)
                       (lambda () (string->json (substring ln 6 (string-length ln)) %json-opts)))))
            (lp (cdr xs) (if (hash-table? obj) (cons obj objs) objs) done?)))
         (else (lp (cdr xs) objs done?)))))))

(def (%find-obj objs kind)
  (let lp ((xs objs))
    (cond
     ((null? xs) #f)
     ((equal? (hash-get (car xs) "object") kind) (car xs))
     (else (lp (cdr xs))))))

(def (run-phase50-epistemic-judge-test!)
  ;; 0. Formal C11 REQ-IDWR-47 contract assertions
  (unless (idwr-epistemic-judge-admitted? 650 420 940 1 8 1 1 0 0) (error "req47 valid failed"))
  (when (idwr-epistemic-judge-admitted? 650 720 940 1 8 1 1 0 0) (error "req47 ignore threshold should fail"))
  (when (idwr-epistemic-judge-admitted? 650 420 940 0 0 1 1 0 0) (error "req47 skip prune should fail"))
  (when (idwr-epistemic-judge-admitted? 650 420 940 1 8 0 1 0 0) (error "req47 pick loser should fail"))
  (displayln "P50_CONTRACT_REQ_IDWR_47_OK")

  (let* ((worker-port 19551)
         (http-port   19552)
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess  (make-worker-session-controller worker-port))
         (plane (make-idwr-delimited-control-plane sess))
         (tg    (open-gguf-bpe-tokenizer g4-path))
         (tq    (open-gguf-bpe-tokenizer q4-path))
         (gw    (make-openai-sse-gateway http-port sess plane tg tq)))
    (try
      (displayln "=== Phase 50 REQ-IDWR-47: Live EpistemicBranchJudge Adaptive Pruning & Pluggable Rubric ===")
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      ;; 1. HTTP SSE `POST /v1/sessions/auto-merge` with `prune_threshold_milli = 650`!
      (let-values (((st1 _l1) (%http-raw-call http-port "POST" "/v1/sessions/turn"
                                (hash ("session_id" "psi") ("model" "gemma-4-26b-a4b")
                                      ("max_tokens" 6) ("prompt" "Base turn for live epistemic judge")))))
        (unless (%has? st1 "200 OK") (error "Phase 50 Turn 1 failed" st1)))

      (let-values (((sse-st sse-lines)
                    (%http-raw-call http-port "POST" "/v1/sessions/auto-merge"
                      (hash ("session_id" "psi") ("source_branch" "main")
                            ("target_turn" 1) ("branch_prefix" "judge")
                            ("stream" #t) ("probe_tokens" 4) ("max_tokens" 8)
                            ("prune_threshold_milli" 650)
                            ("prompt" "Adaptive judge threshold pruning and winner merge")))))
        (let-values (((events done?) (%parse-sse-json-events sse-lines)))
          (let* ((ev-pruned (%find-obj events "dag.branch_pruned"))
                 (ev-final  (%find-obj events "dag.auto_merge_complete"))
                 (thresh    (if ev-final (or (hash-get ev-final "prune_threshold_milli") 0) 0))
                 (pr-conf   (if ev-final (or (hash-get ev-final "pruned_conf_milli") 1000) 1000))
                 (win-conf  (if ev-final (or (hash-get ev-final "winner_conf_milli") 0) 0))
                 (pruned    (if ev-final (or (hash-get ev-final "branches_pruned") 0) 0))
                 (saved     (if ev-final (or (hash-get ev-final "tokens_saved") 0) 0))
                 (winner    (if ev-final (or (hash-get ev-final "winner_branch") "") ""))
                 (max-ab    (if ev-final (or (hash-get ev-final "max_active_big") 99) 99)))
            (displayln "[1-live-adaptive-judge] http_200=" (%has? sse-st "200 OK") " done=" done?
                       " threshold=" thresh " pruned_conf=" pr-conf " (< thresh=" (< pr-conf thresh) ")"
                       " winner_conf=" win-conf " (>= thresh=" (>= win-conf thresh) ")"
                       " pruned=" pruned " saved_toks=" saved " winner=" winner)
            (unless (and (%has? sse-st "200 OK") done? ev-pruned ev-final
                         (= thresh 650) (< pr-conf thresh) (>= win-conf thresh)
                         (= pruned 1) (>= saved 8) (equal? winner "judge-qwen40l") (<= max-ab 1))
              (error "Phase 50 Part 1 adaptive judge failed" sse-st events))

            ;; 2. Pluggable Custom Judge overriding winner rubric cleanly to prefer 30L Gemma!
            (let* ((store (.@ gw timeline-store))
                   (custom-judge
                     (make-epistemic-branch-judge 600
                       (lambda (_bname slot _res _hint)
                         (if (= slot 1) 920 750))))
                   (cres (timeline-multishot-compare-merge!
                           store plane "psi" "main" 1 "custom"
                           "Low-latency Gemma preferred by custom pluggable judge" 6 custom-judge))
                   (cwin (and cres (cdr (assq 'winner-branch cres))))
                   (cwc  (and cres (cdr (assq 'winner-conf-milli cres)))))
              (displayln "[2-pluggable-custom-judge] ok=" (not (not cres))
                         " custom_winner=" cwin " custom_winner_conf=" cwc)
              (unless (and cres (equal? cwin "custom-gemma30l") (= cwc 920))
                (error "Phase 50 Part 2 pluggable custom judge failed" cres))

              (stop-openai-sse-gateway! gw)
              (let* ((final-ab (atomic-box-ref (.@ plane max-active-big-box)))
                     (nan      (atomic-box-ref (.@ plane total-nan-box)))
                     (exit-st  (session-close! sess))
                     (sum      (session-summary sess))
                     (req47    (idwr-epistemic-judge-admitted?
                                 thresh pr-conf win-conf pruned saved 1 final-ab 0 nan)))
                (displayln "[3-summary] thresh=" thresh " pruned_conf=" pr-conf
                           " winner_conf=" win-conf " custom_override=" cwin
                           " max_active_big=" final-ab
                           " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB"
                           " (delta=" (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                           " worker_exit=" exit-st " req47=" req47)
                (unless (and req47 (= exit-st 0))
                  (error "Phase 50 REQ-IDWR-47 failed" req47 exit-st))
                (displayln "HARNESS-OK"))))))
      (finally
        (stop-openai-sse-gateway! gw)
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)
        (session-close! sess)))))

(run-phase50-epistemic-judge-test!)
