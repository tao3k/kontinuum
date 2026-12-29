;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 47 Live Apple M2 Pro Harness (`REQ-IDWR-44`):
;;;   Cross-Branch Counterfactual Comparison, Epistemic Winner Selection &
;;;   Dual-Parent DAG Merge (`POST /v1/sessions/compare` & `POST /v1/sessions/merge`):
;;;     1. Session `"omega"` runs Turn 1 & Turn 2 on `"main"` (`Gemma-4-26B`), then
;;;        forks `"qwen-40l-alt"` from Turn 1 onto `Qwen4-35B` 40L + Cold PLE (8 toks).
;;;     2. `POST /v1/sessions/compare` compares `"main"` vs `"qwen-40l-alt"`:
;;;        - Verifies dual FNV-1a head seals (`dual_seals_verified: true`).
;;;        - Computes exact cryptographic LCA (`lca_turn == 1`).
;;;        - Selects `"qwen-40l-alt"` as epistemic winner (`recommended_winner == "qwen-40l-alt"`,
;;;          higher score from 40L + 8x Cold PLE depth).
;;;     3. Fail-closed self-merge guard: `POST /v1/sessions/merge` with `main -> main`
;;;        is rejected with `400 Bad Request` (`self_merge_rejected`).
;;;     4. `POST /v1/sessions/merge` merges `"qwen-40l-alt"` -> `"main"` on `Qwen4-35B`
;;;        40L + Cold PLE (8 toks):
;;;        - Records dual-parent merge lineage (`merge_parent_branch == "qwen-40l-alt"`),
;;;          advances `"main"` to `merge_turn == 3`, preserves `"qwen-40l-alt"`,
;;;          and persists/reloads the merged DAG via v2 disk snapshot with
;;;          `GET /v1/sessions/tree` reporting `merge_parent == "qwen-40l-alt"`!

(import :std/sync/atomic :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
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

(def (run-phase47-dag-merge-test!)
  ;; 0. Formal C11 REQ-IDWR-44 contract assertions
  (unless (idwr-session-dag-merge-admitted? 1 1 1 1 1 8 1 0 0) (error "req44 valid failed"))
  (when (idwr-session-dag-merge-admitted? 1 1 0 1 1 8 1 0 0) (error "req44 skip dual seal should fail"))
  (when (idwr-session-dag-merge-admitted? 1 1 1 0 1 8 1 0 0) (error "req44 allow self merge should fail"))
  (when (idwr-session-dag-merge-admitted? 1 1 1 1 0 0 1 0 0) (error "req44 drop lineage should fail"))
  (displayln "P47_CONTRACT_REQ_IDWR_44_OK")

  (let* ((worker-port 19521)
         (http-port   19522)
         (snap-merge  "/tmp/kont_p47_omega_merged.tl")
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess  (make-worker-session-controller worker-port))
         (plane (make-idwr-delimited-control-plane sess))
         (tg    (open-gguf-bpe-tokenizer g4-path))
         (tq    (open-gguf-bpe-tokenizer q4-path))
         (gw    (make-openai-sse-gateway http-port sess plane tg tq)))
    (try
      (displayln "=== Phase 47 REQ-IDWR-44: Cross-Branch Comparison, Winner Selection & Epistemic DAG Merge ===")
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      (let*-values (((st1 _j1) (%http-json-call http-port "POST" "/v1/sessions/turn"
                                 (hash ("session_id" "omega") ("model" "gemma-4-26b-a4b")
                                       ("max_tokens" 6) ("prompt" "Omega base turn 1"))))
                    ((st2 _j2) (%http-json-call http-port "POST" "/v1/sessions/turn"
                                 (hash ("session_id" "omega") ("model" "gemma-4-26b-a4b")
                                       ("max_tokens" 6) ("prompt" "Omega main branch turn 2"))))
                    ((sbr _jbr) (%http-json-call http-port "POST" "/v1/sessions/branch"
                                  (hash ("session_id" "omega") ("source_branch" "main")
                                        ("target_turn" 1) ("new_branch" "qwen-40l-alt")
                                        ("model" "qwen4-35b-a3b") ("max_tokens" 8)
                                        ("prompt" "Omega Qwen4 40L counterfactual branch"))))
                    ;; 1. Compare "main" vs "qwen-40l-alt"
                    ((scmp jcmp) (%http-json-call http-port "POST" "/v1/sessions/compare"
                                   (hash ("session_id" "omega")
                                         ("branch_a" "main")
                                         ("branch_b" "qwen-40l-alt"))))
                    ;; 2. Reject self-merge ("main" -> "main") fail-closed with 400
                    ((sself _jself) (%http-json-call http-port "POST" "/v1/sessions/merge"
                                      (hash ("session_id" "omega")
                                            ("source_branch" "main")
                                            ("target_branch" "main")
                                            ("model" "qwen4-35b-a3b"))))
                    ;; 3. Merge winner "qwen-40l-alt" into "main" with specialist synthesis!
                    ((smrg jmrg) (%http-json-call http-port "POST" "/v1/sessions/merge"
                                   (hash ("session_id" "omega")
                                         ("source_branch" "qwen-40l-alt")
                                         ("target_branch" "main")
                                         ("model" "qwen4-35b-a3b")
                                         ("max_tokens" 8)
                                         ("prompt" "Synthesize winning Qwen4 branch into main"))))
                    ;; 4. Inspect DAG tree & persist v2 merged snapshot
                    ((str jtr) (%http-json-call http-port "GET" "/v1/sessions/tree?session_id=omega" #f))
                    ((ssv jsv) (%http-json-call http-port "POST" "/v1/sessions/save"
                                 (hash ("session_id" "omega") ("path" snap-merge)))))
        (let* ((cmp-ok      (and (%has? scmp "200 OK")
                                 (eq? (hash-get jcmp "compared") #t)
                                 (eq? (hash-get jcmp "dual_seals_verified") #t)))
               (lca-turn    (or (hash-get jcmp "lca_turn") 0))
               (winner      (or (hash-get jcmp "recommended_winner") ""))
               (win-alt?    (equal? winner "qwen-40l-alt"))
               (self-400    (%has? sself "400 Bad Request"))
               (mrg-ok      (and (%has? smrg "200 OK")
                                 (eq? (hash-get jmrg "merged") #t)
                                 (eq? (hash-get jmrg "dual_seals_verified") #t)))
               (mrg-parent  (or (hash-get jmrg "merge_parent_branch") ""))
               (mrg-turn    (or (hash-get jmrg "merge_turn") 0))
               (mrg-toks    (or (hash-get jmrg "merge_tokens") 0))
               (mrg-ple     (or (hash-get jmrg "merge_ple") 0))
               (bs-list     (or (hash-get jtr "branches") '()))
               (main-row    (%find-branch-row bs-list "main"))
               (tree-mp-ok  (and (%has? str "200 OK")
                                 main-row
                                 (equal? (hash-get main-row "merge_parent") "qwen-40l-alt")
                                 (= (or (hash-get main-row "turns") 0) 3)))
               (fresh-store (make-session-timeline-store))
               (reloaded    (and (%has? ssv "200 OK")
                                 (timeline-load-disk! fresh-store snap-merge)))
               (reload-ok   (and reloaded
                                 (eq? (cdr (assq 'seal-verified reloaded)) #t)
                                 (= (cdr (assq 'branch-count reloaded)) 2))))
          (displayln "[1-compare] ok=" cmp-ok " lca_turn=" lca-turn
                     " score_main=" (hash-get jcmp "branch_a_score")
                     " score_alt=" (hash-get jcmp "branch_b_score")
                     " winner=" winner)
          (displayln "[2-merge] self_merge_400=" self-400 " merge_200=" mrg-ok
                     " merge_parent=" mrg-parent " merge_turn=" mrg-turn
                     " synth_tokens=" mrg-toks "/8 ple=" mrg-ple
                     " tree_lineage_ok=" tree-mp-ok " v2_reload_ok=" reload-ok)
          (unless (and (%has? st1 "200 OK") (%has? st2 "200 OK") (%has? sbr "200 OK")
                       cmp-ok (= lca-turn 1) win-alt? self-400 mrg-ok
                       (equal? mrg-parent "qwen-40l-alt") (= mrg-turn 3)
                       (= mrg-toks 8) (>= mrg-ple 8) tree-mp-ok reload-ok)
            (error "Phase 47 DAG compare/merge test failed"))

          (stop-openai-sse-gateway! gw)
          (let* ((max-ab  (atomic-box-ref (.@ plane max-active-big-box)))
                 (nan     (atomic-box-ref (.@ plane total-nan-box)))
                 (exit-st (session-close! sess))
                 (sum     (session-summary sess))
                 (req44   (idwr-session-dag-merge-admitted?
                            (if cmp-ok 1 0)
                            lca-turn
                            (if (and cmp-ok mrg-ok) 1 0)
                            (if self-400 1 0)
                            (if tree-mp-ok 1 0)
                            mrg-toks
                            max-ab 0 nan)))
            (displayln "[3-summary] winner=" winner " merged_into=main"
                       " max_active_big=" max-ab
                       " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB"
                       " (delta=" (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                       " worker_exit=" exit-st
                       " req44=" req44)
            (unless (and req44 (= exit-st 0))
              (error "Phase 47 REQ-IDWR-44 failed" req44 exit-st))
            (displayln "HARNESS-OK"))))
      (finally
        (stop-openai-sse-gateway! gw)
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)
        (session-close! sess)
        (with-catch void (lambda () (when (file-exists? snap-merge) (delete-file snap-merge))))))))

(run-phase47-dag-merge-test!)
