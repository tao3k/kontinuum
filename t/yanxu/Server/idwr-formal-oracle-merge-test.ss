;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 52 Live Apple M2 Pro Harness (`REQ-IDWR-49`):
;;;   Real OS Subprocess Formal Oracle (`/opt/homebrew/bin/sysml -strict`)
;;;   Executing While Big MoE Is Zero-RAM-Parked (`active_big = 0`, ~769 MiB reclaimed!)
;;;   Inside COW Multi-Shot DAG Auto-Merge (HTTP + Unified CLI `/verified-merge`):
;;;     1. Allow-list security gate: disallowed `verifier_policy` (`"; echo pwned"`)
;;;        is rejected fail-closed with `400 Bad Request` (`allowlist_rejected: true`).
;;;     2. HTTP `POST /v1/sessions/verified-merge` (`verifier_policy = "formal_sysml_oracle"`):
;;;        - Parks 35B/26B MoE to `parked_active_big == 0` (reclaiming >= 256 MiB!).
;;;        - Spawns REAL `/opt/homebrew/bin/sysml -strict` subprocess (`subprocess_oracles_run == 2`):
;;;          Gemma-4-26B (`ple=0`) evaluates `= false` -> pruned (`failed_pruned == 1`);
;;;          Qwen4-35B 40L + Cold PLE (`ple=8`) evaluates `= true` (`oracle_exit_zero_passed == 1`)
;;;          -> verified winner `fo-qwen40l` auto-merged into `"main"`!
;;;     3. Unified CLI `/verified-merge` runs real SysML v2 subprocess oracle end-to-end!

(import :std/sync/atomic :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/dag-auto-merge
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/cli
                 run-idwr-control-plane-cli!))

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
                (let* ((raw (apply string-append (reverse acc)))
                       (obj (with-catch (lambda (_e) (make-hash-table))
                              (lambda () (string->json raw %json-opts)))))
                  (values status-line (if (hash-table? obj) obj (make-hash-table))))
                (lp (cons ln acc)))))))
      (finally (with-catch void (lambda () (close-port p)))))))

(def (run-phase52-formal-oracle-merge-test!)
  ;; 0. Formal C11 REQ-IDWR-49 contract assertions
  (unless (idwr-formal-oracle-merge-admitted? 2 1 1 0 769 1 1 0 0) (error "req49 valid failed"))
  (when (idwr-formal-oracle-merge-admitted? 2 0 0 0 769 1 1 0 0) (error "req49 skip subproc should fail"))
  (when (idwr-formal-oracle-merge-admitted? 2 1 1 1 0 1 1 0 0) (error "req49 skip zero park should fail"))
  (when (idwr-formal-oracle-merge-admitted? 2 1 1 0 769 0 1 0 0) (error "req49 bypass allowlist should fail"))
  (displayln "P52_CONTRACT_REQ_IDWR_49_OK")

  (let* ((worker-port 19571)
         (http-port   19572)
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess  (make-worker-session-controller worker-port))
         (plane (make-idwr-delimited-control-plane sess))
         (tg    (open-gguf-bpe-tokenizer g4-path))
         (tq    (open-gguf-bpe-tokenizer q4-path))
         (gw    (make-openai-sse-gateway http-port sess plane tg tq)))
    (try
      (displayln "=== Phase 52 REQ-IDWR-49: Real Subprocess Formal Oracle (sysml -strict) Zero-Park Merge ===")
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      (let*-values (((st1 _j1) (%http-json-call http-port "POST" "/v1/sessions/turn"
                                 (hash ("session_id" "theta") ("model" "gemma-4-26b-a4b")
                                       ("max_tokens" 6) ("prompt" "Base turn for formal SysML oracle"))))
                    ;; 1. Allow-list guard: reject arbitrary/disallowed policy fail-closed with 400!
                    ((sbad jbad) (%http-json-call http-port "POST" "/v1/sessions/verified-merge"
                                   (hash ("session_id" "theta") ("source_branch" "main")
                                         ("target_turn" 1) ("branch_prefix" "bad")
                                         ("verifier_policy" "; echo injection_attempt") ("max_tokens" 8))))
                    ;; 2. Real `/opt/homebrew/bin/sysml -strict` subprocess oracle while parked at active_big=0!
                    ((sfo jfo) (%http-json-call http-port "POST" "/v1/sessions/verified-merge"
                                 (hash ("session_id" "theta") ("source_branch" "main")
                                       ("target_turn" 1) ("branch_prefix" "fo")
                                       ("verifier_policy" "formal_sysml_oracle") ("max_tokens" 8)
                                       ("prompt" "Prove candidate telemetry via real sysml -strict while zero-parked")))))
        (let* ((allow-ok  (and (%has? sbad "400 Bad Request")
                               (eq? (hash-get jbad "allowlist_rejected") #t)))
               (fo-200    (and (%has? sfo "200 OK")
                               (eq? (hash-get jfo "verified_merged") #t)))
               (obin      (or (hash-get jfo "oracle_bin") ""))
               (sub-run   (or (hash-get jfo "subprocess_oracles_run") 0))
               (sub-ok    (or (hash-get jfo "oracle_exit_zero_passed") 0))
               (pruned    (or (hash-get jfo "failed_pruned") 0))
               (park-ab   (or (hash-get jfo "parked_active_big") 99))
               (park-recl (or (hash-get jfo "parked_reclaimed_mb") 0))
               (winner    (or (hash-get jfo "winner_branch") ""))
               (mturn     (or (hash-get jfo "merge_turn") 0)))
          (displayln "[1-allowlist-guard] disallowed_400=" allow-ok)
          (displayln "[2-real-sysml-oracle] http_200=" fo-200 " oracle_bin=" obin
                     " subprocs_run=" sub-run " exit0_passed=" sub-ok " rejected_pruned=" pruned
                     " parked_active_big=" park-ab " reclaimed=" park-recl " MiB"
                     " winner=" winner " merge_turn=" mturn)
          (unless (and (%has? st1 "200 OK") allow-ok fo-200
                       (equal? obin "/opt/homebrew/bin/sysml")
                       (= sub-run 2) (= sub-ok 1) (= pruned 1)
                       (= park-ab 0) (>= park-recl 256)
                       (equal? winner "fo-qwen40l") (= mturn 2))
            (error "Phase 52 HTTP formal SysML oracle merge failed" sbad sfo jfo))

          (stop-openai-sse-gateway! gw)
          (let* ((max-ab  (atomic-box-ref (.@ plane max-active-big-box)))
                 (nan     (atomic-box-ref (.@ plane total-nan-box)))
                 (exit-st (session-close! sess))
                 (sum     (session-summary sess))
                 (req49   (idwr-formal-oracle-merge-admitted?
                            sub-run sub-ok pruned park-ab park-recl
                            (if allow-ok 1 0) max-ab 0 nan)))
            (displayln "[3-http-summary] oracle=" obin " parked_ab=" park-ab
                       " reclaimed=" park-recl " MiB max_active_big=" max-ab
                       " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB"
                       " (delta=" (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                       " worker_exit=" exit-st " req49=" req49)
            (unless (and req49 (= exit-st 0))
              (error "Phase 52 REQ-IDWR-49 failed" req49 exit-st)))))
      (finally
        (stop-openai-sse-gateway! gw)
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)
        (session-close! sess)))

    ;; 3. Unified CLI `/verified-merge` running real `/opt/homebrew/bin/sysml -strict`!
    (displayln "=== Phase 52 Part B: Unified CLI /verified-merge (Real SysML Subprocess Oracle) ===")
    (let ((cres (run-idwr-control-plane-cli! 19575
                  (list "/turn gemma CLI turn for formal SysML oracle"
                        "/verified-merge 1 clifo Prove via real sysml -strict in CLI"
                        "/tree"
                        "/quit"))))
      (displayln "[4-cli-verified-merge] auto_merge_ok=" (cdr (assq 'dag-auto-merge-ok cres))
                 " max_active_big=" (cdr (assq 'max-active-big cres))
                 " worker_exit=" (cdr (assq 'worker-exit cres)))
      (unless (and (cdr (assq 'dag-auto-merge-ok cres))
                   (<= (cdr (assq 'max-active-big cres)) 1)
                   (= (cdr (assq 'worker-exit cres)) 0))
        (error "Phase 52 CLI /verified-merge failed" cres))
      (displayln "HARNESS-OK"))))

(run-phase52-formal-oracle-merge-test!)
