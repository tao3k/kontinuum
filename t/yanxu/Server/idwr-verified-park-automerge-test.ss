;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 51 Live Apple M2 Pro Harness (`REQ-IDWR-48`):
;;;   Zero-RAM-Park Verifier-Guided Multi-Shot DAG Auto-Merge
;;;   (`POST /v1/sessions/verified-merge` via native Gerbil `:std/encoding/json`):
;;;     1. Creates named session `"zeta"` Turn 1 on `Gemma-4-26B` (6 toks).
;;;     2. Fail-Closed All-Fail Guard (`verifier_policy = "strict_fail_all"`):
;;;        - Parks big MoE to `active_big = 0` while external Verifier rejects ALL
;;;          candidates -> aborts all failing branches -> returns `400 Bad Request`
;;;          (`verified_merged: false`) and leaves `"main"` completely untouched (`turns == 1`)!
;;;     3. Verifier-Guided Auto-Merge (`verifier_policy = "require_cold_ple"`):
;;;        - Explores `Gemma-4-26B` 30L & `Qwen4-35B` 40L + Cold PLE via COW multi-shot.
;;;        - Parks big MoE slab to `parked_active_big == 0` (reclaiming `>= 256 MiB`, ~523 MiB!)
;;;          during external verification of each branch!
;;;        - External Verifier rejects `Gemma-4-26B` (`failed_pruned == 1`, pruned via
;;;          `abort-current-continuation`), approves `Qwen4-35B` 40L + Cold PLE, and
;;;          auto-merges ONLY the verified winner `vp-qwen40l` into `"main"` (`merge_turn == 2`,
;;;          `tree` shows `merge_parent == "vp-qwen40l"`, `max_active_big == 1`, `0 MB GPU`)!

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

(def (%find-branch-row branches name)
  (let lp ((xs branches))
    (cond
     ((null? xs) #f)
     ((equal? (hash-get (car xs) "name") name) (car xs))
     (else (lp (cdr xs))))))

(def (run-phase51-verified-park-merge-test!)
  ;; 0. Formal C11 REQ-IDWR-48 contract assertions
  (unless (idwr-verified-park-merge-admitted? 2 1 0 523 1 1 1 0 0) (error "req48 valid failed"))
  (when (idwr-verified-park-merge-admitted? 2 1 1 0 1 1 1 0 0) (error "req48 skip zero park should fail"))
  (when (idwr-verified-park-merge-admitted? 2 0 0 523 1 0 1 0 0) (error "req48 keep failed should fail"))
  (when (idwr-verified-park-merge-admitted? 2 1 0 523 0 1 1 0 0) (error "req48 merge unverified should fail"))
  (displayln "P51_CONTRACT_REQ_IDWR_48_OK")

  (let* ((worker-port 19561)
         (http-port   19562)
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess  (make-worker-session-controller worker-port))
         (plane (make-idwr-delimited-control-plane sess))
         (tg    (open-gguf-bpe-tokenizer g4-path))
         (tq    (open-gguf-bpe-tokenizer q4-path))
         (gw    (make-openai-sse-gateway http-port sess plane tg tq)))
    (try
      (displayln "=== Phase 51 REQ-IDWR-48: Zero-RAM-Park Verifier-Guided Multi-Shot DAG Auto-Merge ===")
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      (let*-values (((st1 _j1) (%http-json-call http-port "POST" "/v1/sessions/turn"
                                 (hash ("session_id" "zeta") ("model" "gemma-4-26b-a4b")
                                       ("max_tokens" 6) ("prompt" "Base turn for zero-park verified merge"))))
                    ;; 1. Fail-closed all-fail test: strict_fail_all must return 400 & leave main at turn 1!
                    ((sfa jfa) (%http-json-call http-port "POST" "/v1/sessions/verified-merge"
                                 (hash ("session_id" "zeta") ("source_branch" "main")
                                       ("target_turn" 1) ("branch_prefix" "failall")
                                       ("verifier_policy" "strict_fail_all") ("max_tokens" 6)
                                       ("prompt" "All candidates fail external verifier"))))
                    ((str0 jtr0) (%http-json-call http-port "GET" "/v1/sessions/tree?session_id=zeta" #f))
                    ;; 2. Real zero-RAM-park verifier-guided auto-merge (`require_cold_ple`)!
                    ((svm jvm) (%http-json-call http-port "POST" "/v1/sessions/verified-merge"
                                 (hash ("session_id" "zeta") ("source_branch" "main")
                                       ("target_turn" 1) ("branch_prefix" "vp")
                                       ("verifier_policy" "require_cold_ple") ("max_tokens" 8)
                                       ("prompt" "Zero-park verify Gemma vs Qwen and merge verified winner"))))
                    ((str1 jtr1) (%http-json-call http-port "GET" "/v1/sessions/tree?session_id=zeta" #f)))
        (let* ((main0       (%find-branch-row (or (hash-get jtr0 "branches") '()) "main"))
               (all-fail-ok (and (%has? sfa "400 Bad Request")
                                 (eq? (hash-get jfa "verified_merged") #f)
                                 (%has? str0 "200 OK")
                                 main0 (= (or (hash-get main0 "turns") 0) 1)))
               (vm-200      (and (%has? svm "200 OK")
                                 (eq? (hash-get jvm "verified_merged") #t)
                                 (eq? (hash-get jvm "winner_verified") #t)))
               (cands-ver   (or (hash-get jvm "candidates_verified") 0))
               (fail-pr     (or (hash-get jvm "failed_pruned") 0))
               (park-ab     (or (hash-get jvm "parked_active_big") 99))
               (park-recl   (or (hash-get jvm "parked_reclaimed_mb") 0))
               (winner      (or (hash-get jvm "winner_branch") ""))
               (mturn       (or (hash-get jvm "merge_turn") 0))
               (mtoks       (or (hash-get jvm "merge_tokens") 0))
               (mple        (or (hash-get jvm "merge_ple") 0))
               (main1       (%find-branch-row (or (hash-get jtr1 "branches") '()) "main"))
               (tree-ok     (and (%has? str1 "200 OK")
                                 main1
                                 (equal? (hash-get main1 "merge_parent") "vp-qwen40l")
                                 (= (or (hash-get main1 "turns") 0) 2))))
          (displayln "[1-all-fail-guard] http_400=" (%has? sfa "400 Bad Request")
                     " main_untouched=" all-fail-ok)
          (displayln "[2-zero-park-verified-merge] http_200=" vm-200
                     " cands_verified=" cands-ver " failed_pruned=" fail-pr
                     " parked_active_big=" park-ab " parked_reclaimed_mb=" park-recl
                     " winner=" winner " merge_turn=" mturn " toks=" mtoks "/8 ple=" mple
                     " tree_lineage_ok=" tree-ok)
          (unless (and (%has? st1 "200 OK") all-fail-ok vm-200
                       (= cands-ver 2) (= fail-pr 1) (= park-ab 0) (>= park-recl 256)
                       (equal? winner "vp-qwen40l") (= mturn 2) (= mtoks 8) (>= mple 8) tree-ok)
            (error "Phase 51 zero-park verified merge failed" sfa svm jvm))

          (stop-openai-sse-gateway! gw)
          (let* ((max-ab  (atomic-box-ref (.@ plane max-active-big-box)))
                 (nan     (atomic-box-ref (.@ plane total-nan-box)))
                 (exit-st (session-close! sess))
                 (sum     (session-summary sess))
                 (req48   (idwr-verified-park-merge-admitted?
                            cands-ver fail-pr park-ab park-recl
                            (if tree-ok 1 0) (if all-fail-ok 1 0)
                            max-ab 0 nan)))
            (displayln "[3-summary] parked_active_big=" park-ab " reclaimed=" park-recl " MiB"
                       " max_active_big=" max-ab
                       " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB"
                       " (delta=" (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                       " worker_exit=" exit-st " req48=" req48)
            (unless (and req48 (= exit-st 0))
              (error "Phase 51 REQ-IDWR-48 failed" req48 exit-st))
            (displayln "HARNESS-OK"))))
      (finally
        (stop-openai-sse-gateway! gw)
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)
        (session-close! sess)))))

(run-phase51-verified-park-merge-test!)
