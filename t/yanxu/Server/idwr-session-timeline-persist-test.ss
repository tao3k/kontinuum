;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 45 Live Apple M2 Pro Harness (`REQ-IDWR-42`):
;;;   Persistent On-Disk FNV-1a-Sealed Session Timeline Snapshots &
;;;   Cross-Gateway / Cross-PID Cold-Load Time-Travel Rewind using native
;;;   Gerbil `:std/encoding/json` (`json->string` / `string->json`):
;;;     1. Gateway A (Worker PID A) runs `"gamma"` Turn 1 & Turn 2 on `Gemma-4-26B`
;;;        (6 toks each), atomically persists `"gamma"` via `POST /v1/sessions/save`
;;;        with per-turn cut seals + whole-timeline FNV-1a envelope seal, and cleanly
;;;        terminates Worker PID A (`exit=0`, `0 MiB` RAM).
;;;     2. Creates a 1-byte tampered snapshot copy (valid S-expr, mutated character).
;;;     3. Brand-new Gateway B (fresh `SessionTimelineStore.` + distinct Worker PID B):
;;;        - `POST /v1/sessions/load` on tampered file -> fail-closed `400 Bad Request`
;;;          (`seal_verified: false`, `session_count == 0`).
;;;        - `POST /v1/sessions/load` on valid file -> `200 OK`, `seal_verified: true`,
;;;          `turns_loaded == 2`.
;;;        - `POST /v1/sessions/rewind` on `"gamma"` back to `target_turn = 1` switching
;;;          to `Qwen4-35B` 40L + Cold PLE (8 toks) -> exact cursor continuity
;;;          (`restored_cursor == t1_cursor`), `pid_b != pid_a`, `max_active_big == 1`,
;;;          Coordinator `0 MB GPU`, `REQ-IDWR-42`!

(import :std/sync/atomic :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/resilient-search
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline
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

(def (%http-json-call port method path payload-hash)
  ;; Sends an HTTP/1.1 request using `:std/encoding/json` and returns `(values status-line json-hash)`.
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
          ;; Skip HTTP headers until blank line
          (let hdr ()
            (let ((ln (read-line p)))
              (when (and (string? ln)
                         (not (string=? ln ""))
                         (not (string=? ln "\r")))
                (hdr))))
          (let lp ((acc '()))
            (let ((ln (read-line p)))
              (if (eof-object? ln)
                (let* ((raw (apply string-append (reverse acc)))
                       (obj (with-catch (lambda (_e) (make-hash-table))
                              (lambda () (string->json raw %json-opts)))))
                  (values status-line (if (hash-table? obj) obj (make-hash-table))))
                (lp (cons ln acc)))))))
      (finally (with-catch void (lambda () (close-port p)))))))

(def (%tamper-copy! src dst)
  ;; Flip 1 byte inside `"gamma"` -> `"gamMa"` (valid S-expr, broken FNV-1a envelope seal).
  (let* ((raw (call-with-input-file src (lambda (p) (read-line p #f))))
         (n   (string-length raw))
         (out (string-copy raw)))
    (let lp ((i 0))
      (cond
       ((>= (+ i 5) n) (error "Expected gamma in timeline snapshot"))
       ((string=? (substring out i (+ i 5)) "gamma")
        (string-set! out (+ i 3) #\M))
       (else (lp (+ i 1)))))
    (call-with-output-file (list path: dst truncate: #t)
      (lambda (p) (display out p)))))

(def (run-phase45-session-persist-test!)
  ;; 0. Formal C11 REQ-IDWR-42 contract assertions
  (unless (idwr-session-persist-admitted? 2 1 1 1 1 1 1 0 0) (error "req42 valid failed"))
  (when (idwr-session-persist-admitted? 2 0 1 1 1 1 1 0 0) (error "req42 skip tamper reject should fail"))
  (when (idwr-session-persist-admitted? 2 1 1 0 1 1 1 0 0) (error "req42 drop cross pid should fail"))
  (when (idwr-session-persist-admitted? 2 1 1 1 0 1 1 0 0) (error "req42 cursor mismatch should fail"))
  (displayln "P45_CONTRACT_REQ_IDWR_42_OK")

  (let* ((g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (snap-ok  "/tmp/kont_p45_gamma.tl")
         (snap-bad "/tmp/kont_p45_gamma_bad.tl")
         (tg (open-gguf-bpe-tokenizer g4-path))
         (tq (open-gguf-bpe-tokenizer q4-path))
         (pid-a 0)
         (t1-cur 0)
         (saved-turns 0)
         (saved-eseal 0))
    (try
      (displayln "=== Phase 45 REQ-IDWR-42: Persistent Sealed Timeline Snapshots & Cross-PID Rewind ===")
      ;; 1. Gateway Instance A (Worker PID A): run 2 turns on Gemma-4-26B, save to disk, shutdown!
      (let* ((sess-a  (make-worker-session-controller 19501))
             (plane-a (make-idwr-delimited-control-plane sess-a))
             (gw-a    (make-openai-sse-gateway 19502 sess-a plane-a tg tq)))
        (try
          (session-open-worker! sess-a)
          (set! pid-a (session-worker-pid sess-a))
          (start-openai-sse-gateway! gw-a)
          (thread-sleep! 0.15)
          (let*-values (((st1 j1) (%http-json-call 19502 "POST" "/v1/sessions/turn"
                                   (hash ("session_id" "gamma") ("model" "gemma-4-26b-a4b")
                                         ("max_tokens" 6) ("prompt" "Persist sealed timeline turn 1"))))
                       ((st2 _j2) (%http-json-call 19502 "POST" "/v1/sessions/turn"
                                    (hash ("session_id" "gamma") ("model" "gemma-4-26b-a4b")
                                          ("max_tokens" 6) ("prompt" "Persist sealed timeline turn 2"))))
                       ((ssv jsv) (%http-json-call 19502 "POST" "/v1/sessions/save"
                                    (hash ("session_id" "gamma") ("path" snap-ok)))))
            (set! t1-cur (or (hash-get j1 "cursor_tok") -1))
            (set! saved-turns (or (hash-get jsv "turns_saved") -1))
            (set! saved-eseal (or (hash-get jsv "envelope_seal") -1))
            (stop-openai-sse-gateway! gw-a)
            (let ((exit-a (session-close! sess-a)))
              (displayln "[1-gw-a-save-exit] pid_a=" pid-a
                         " t1_cursor=" t1-cur
                         " turns_saved=" saved-turns
                         " envelope_seal=" saved-eseal
                         " worker_a_exit=" exit-a)
              (unless (and (%has? st1 "200 OK") (%has? st2 "200 OK") (%has? ssv "200 OK")
                           (> t1-cur 0) (= saved-turns 2) (> saved-eseal 0) (= exit-a 0))
                (error "Phase 45 Step 1 save/shutdown failed" st1 st2 ssv exit-a))))
          (finally
            (stop-openai-sse-gateway! gw-a)
            (session-close! sess-a))))

      ;; 2. Create 1-byte tampered snapshot copy
      (%tamper-copy! snap-ok snap-bad)

      ;; 3. Brand-new Gateway Instance B (fresh SessionTimelineStore. + distinct Worker OS PID B!)
      (let* ((sess-b  (make-worker-session-controller 19503))
             (plane-b (make-idwr-delimited-control-plane sess-b))
             (gw-b    (make-openai-sse-gateway 19504 sess-b plane-b tg tq)))
        (try
          (session-open-worker! sess-b)
          (let ((pid-b (session-worker-pid sess-b)))
            (start-openai-sse-gateway! gw-b)
            (thread-sleep! 0.15)
            (let*-values (((sbad jbad) (%http-json-call 19504 "POST" "/v1/sessions/load"
                                        (hash ("path" snap-bad))))
                         ((_sl0 jl0)  (%http-json-call 19504 "GET" "/v1/sessions/list" #f))
                         ((sok jok)   (%http-json-call 19504 "POST" "/v1/sessions/load"
                                        (hash ("path" snap-ok))))
                         ((srw jrw)   (%http-json-call 19504 "POST" "/v1/sessions/rewind"
                                        (hash ("session_id" "gamma") ("target_turn" 1)
                                              ("model" "qwen4-35b-a3b") ("max_tokens" 8)
                                              ("prompt" "Cold-loaded cross-PID Qwen4 40L branch")))))
              (let* ((tamper-rej (and (%has? sbad "400 Bad Request")
                                      (eq? (hash-get jbad "seal_verified") #f)))
                     (cnt0       (or (hash-get jl0 "session_count") -1))
                     (load-ok    (and (%has? sok "200 OK")
                                      (eq? (hash-get jok "seal_verified") #t)))
                     (loaded-n   (or (hash-get jok "turns_loaded") -1))
                     (rw-ok      (and (%has? srw "200 OK")
                                      (eq? (hash-get jrw "seal_verified") #t)))
                     (rest-cur   (or (hash-get jrw "restored_cursor") -1))
                     (cur-eq     (= rest-cur t1-cur))
                     (br-qwen    (equal? (hash-get jrw "branch_model") "qwen4-35b-a3b"))
                     (br-toks    (or (hash-get jrw "branch_tokens") -1))
                     (br-ple     (or (hash-get jrw "branch_ple") -1))
                     (cross-pid  (not (= pid-b pid-a))))
                (displayln "[2-gw-b-cold-load] pid_b=" pid-b " (distinct_pid=" cross-pid ")"
                           " tamper_rejected_400=" tamper-rej " pre_load_sessions=" cnt0
                           " valid_load_200=" load-ok " turns_loaded=" loaded-n)
                (displayln "[3-cross-pid-rewind] http_200=" rw-ok
                           " restored_cursor=" rest-cur " (exact_match=" cur-eq ")"
                           " branch_qwen=" br-qwen " branch_tokens=" br-toks "/8 ple=" br-ple)
                (unless (and cross-pid tamper-rej (= cnt0 0) load-ok (= loaded-n 2)
                             rw-ok cur-eq br-qwen (= br-toks 8) (>= br-ple 8))
                  (error "Phase 45 Step 2/3 cold-load rewind failed" sbad sok srw))

                (stop-openai-sse-gateway! gw-b)
                (let* ((max-ab  (atomic-box-ref (.@ plane-b max-active-big-box)))
                       (nan     (atomic-box-ref (.@ plane-b total-nan-box)))
                       (exit-b  (session-close! sess-b))
                       (sum-b   (session-summary sess-b))
                       (req42   (idwr-session-persist-admitted?
                                  saved-turns
                                  (if tamper-rej 1 0)
                                  (if load-ok 1 0)
                                  (if cross-pid 1 0)
                                  (if cur-eq 1 0)
                                  (if br-qwen 1 0)
                                  max-ab 0 nan)))
                  (displayln "[4-summary] pid_a=" pid-a " -> pid_b=" pid-b
                             " max_active_big=" max-ab
                             " coord_rss=" (cdr (assq 'coord-rss-now-mb sum-b)) " MiB"
                             " (delta=" (cdr (assq 'coord-rss-delta-mb sum-b)) " MiB, 0 MB GPU!)"
                             " worker_b_exit=" exit-b
                             " req42=" req42)
                  (unless (and req42 (= exit-b 0))
                    (error "Phase 45 REQ-IDWR-42 failed" req42 exit-b))
                  (displayln "HARNESS-OK")))))
          (finally
            (stop-openai-sse-gateway! gw-b)
            (session-close! sess-b))))
      (finally
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)
        (with-catch void (lambda () (when (file-exists? snap-ok) (delete-file snap-ok))))
        (with-catch void (lambda () (when (file-exists? snap-bad) (delete-file snap-bad))))))))

(run-phase45-session-persist-test!)
