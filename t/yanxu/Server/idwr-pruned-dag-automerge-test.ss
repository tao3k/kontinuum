;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 49 Live Apple M2 Pro Chaos + SSE Harness (`REQ-IDWR-46`):
;;;   Streaming SSE N-Way COW Multi-Shot Exploration with `abort-current-continuation`
;;;   Entropy Pruning, Live OS `SIGKILL` Crash Recovery & Epistemic Winner Auto-Merge
;;;   (`POST /v1/sessions/auto-merge` with `"stream": true` via native `:std/encoding/json`):
;;;     1. Creates named session `"tau"` Turn 1 on `Gemma-4-26B` (6 toks).
;;;     2. Injects real OS `kill -9 <worker_pid>` killing the live Worker OS process!
;;;     3. Sends `POST /v1/sessions/auto-merge` (`stream: true`, `probe_tokens: 4`, `max_tokens: 8`):
;;;        - Outer `with-resilient-continuation-supervisor` transparently heals OS `SIGKILL`
;;;          (0 HTTP 500s, distinct fresh Worker PID, `sigkill_recovered == 1`).
;;;        - Middle `with-pruned-epistemic-tree` runs COW multi-shot 3-way exploration under
;;;          `active_big <= 1` (`pm-gemma30l`, `pm-pruned`, `pm-qwen40l`).
;;;        - Inner `idwr-eff-prune-branch!` aborts `pm-pruned` via `abort-current-continuation`
;;;          (`dag.branch_pruned`, saving `8` full-depth Metal 3 AMX tokens!).
;;;        - Surviving branches materialize into `"tau"`, `dag.compare_winner` selects
;;;          `pm-qwen40l` (`lca_turn == 1`), `dag.auto_merge_complete` merges winner into
;;;          `"main"` (`merge_turn == 2`, `8/8` toks + `8x` Cold PLE) + `data: [DONE]`.
;;;     4. Verifies `GET /v1/sessions/tree?session_id=tau` records `merge_parent == "pm-qwen40l"`!

(import :std/sync/atomic :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/resilient-search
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

(def (%find-branch-row branches name)
  (let lp ((xs branches))
    (cond
     ((null? xs) #f)
     ((equal? (hash-get (car xs) "name") name) (car xs))
     (else (lp (cdr xs))))))

(def (run-phase49-pruned-dag-automerge-test!)
  ;; 0. Formal C11 REQ-IDWR-46 contract assertions
  (unless (idwr-pruned-dag-automerge-admitted? 3 1 8 1 1 1 1 0 0) (error "req46 valid failed"))
  (when (idwr-pruned-dag-automerge-admitted? 3 0 0 1 1 1 1 0 0) (error "req46 skip prune should fail"))
  (when (idwr-pruned-dag-automerge-admitted? 3 1 8 0 1 1 1 0 0) (error "req46 drop sigkill should fail"))
  (when (idwr-pruned-dag-automerge-admitted? 3 1 8 1 0 0 1 0 0) (error "req46 skip merge should fail"))
  (displayln "P49_CONTRACT_REQ_IDWR_46_OK")

  (let* ((worker-port 19541)
         (http-port   19542)
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess  (make-worker-session-controller worker-port))
         (plane (make-idwr-delimited-control-plane sess))
         (tg    (open-gguf-bpe-tokenizer g4-path))
         (tq    (open-gguf-bpe-tokenizer q4-path))
         (gw    (make-openai-sse-gateway http-port sess plane tg tq)))
    (try
      (displayln "=== Phase 49 REQ-IDWR-46: Streaming SSE Pruned Multi-Shot DAG Auto-Merge + SIGKILL Heal ===")
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      ;; 1. Base Turn 1 on "tau" (Gemma-4-26B)
      (let-values (((st1 _l1) (%http-raw-call http-port "POST" "/v1/sessions/turn"
                                (hash ("session_id" "tau") ("model" "gemma-4-26b-a4b")
                                      ("max_tokens" 6) ("prompt" "Base turn for pruned SSE auto-merge")))))
        (unless (%has? st1 "200 OK") (error "Phase 49 Turn 1 failed" st1)))

      ;; 2. Real OS Chaos Injection: `kill -9 <worker_pid>` right before streaming auto-merge!
      (let ((old-pid (session-worker-pid sess)))
        (shell-command (string-append "kill -9 " (number->string old-pid)))
        (thread-sleep! 0.25)
        (displayln "[1-sigkill-injected] killed live Worker OS PID=" old-pid " with kill -9!")

        ;; 3. Streaming SSE `POST /v1/sessions/auto-merge` with 3-prompt composition!
        (let-values (((sse-st sse-lines)
                      (%http-raw-call http-port "POST" "/v1/sessions/auto-merge"
                        (hash ("session_id" "tau") ("source_branch" "main")
                              ("target_turn" 1) ("branch_prefix" "pm")
                              ("stream" #t) ("probe_tokens" 4) ("max_tokens" 8)
                              ("prompt" "Resilient 3-way pruned multi-shot DAG auto-merge")))))
          (let-values (((events done?) (%parse-sse-json-events sse-lines)))
            (let* ((ev-pruned (%find-obj events "dag.branch_pruned"))
                   (ev-win    (%find-obj events "dag.compare_winner"))
                   (ev-final  (%find-obj events "dag.auto_merge_complete"))
                   (sse-200   (%has? sse-st "200 OK"))
                   (explored  (if ev-final (or (hash-get ev-final "branches_explored") 0) 0))
                   (pruned    (if ev-final (or (hash-get ev-final "branches_pruned") 0) 0))
                   (saved     (if ev-final (or (hash-get ev-final "tokens_saved") 0) 0))
                   (healed    (if ev-final (or (hash-get ev-final "sigkill_recovered") 0) 0))
                   (new-pid   (if ev-final (or (hash-get ev-final "worker_pid") 0) 0))
                   (winner    (if ev-final (or (hash-get ev-final "winner_branch") "") ""))
                   (mturn     (if ev-final (or (hash-get ev-final "merge_turn") 0) 0))
                   (mtoks     (if ev-final (or (hash-get ev-final "merge_tokens") 0) 0))
                   (mple      (if ev-final (or (hash-get ev-final "merge_ple") 0) 0))
                   (max-ab    (if ev-final (or (hash-get ev-final "max_active_big") 99) 99)))
              ;; 4. Verify DAG tree records `merge_parent == "pm-qwen40l"`
              (let-values (((tr-st tr-lines) (%http-raw-call http-port "GET" "/v1/sessions/tree?session_id=tau" #f)))
                (let* ((tr-obj  (string->json (apply string-append tr-lines) %json-opts))
                       (main-r  (%find-branch-row (or (hash-get tr-obj "branches") '()) "main"))
                       (tree-ok (and (%has? tr-st "200 OK")
                                     main-r
                                     (equal? (hash-get main-r "merge_parent") "pm-qwen40l")
                                     (= (or (hash-get main-r "turns") 0) 2))))
                  (displayln "[2-pruned-sse-automerge] http_200=" sse-200 " done=" done?
                             " old_pid=" old-pid " -> new_pid=" new-pid " (sigkill_recovered=" healed ")"
                             " explored=" explored " pruned=" pruned " saved_toks=" saved
                             " winner=" winner " merge_turn=" mturn " toks=" mtoks "/8 ple=" mple
                             " tree_lineage_ok=" tree-ok)
                  (unless (and sse-200 done? ev-pruned ev-win ev-final
                               (>= explored 3) (= pruned 1) (>= saved 8)
                               (>= healed 1) (> new-pid 0) (not (= new-pid old-pid))
                               (equal? winner "pm-qwen40l") (= mturn 2) (= mtoks 8) (>= mple 8)
                               (<= max-ab 1) tree-ok)
                    (error "Phase 49 pruned SSE auto-merge failed" sse-st events))

                  (stop-openai-sse-gateway! gw)
                  (let* ((nan     (atomic-box-ref (.@ plane total-nan-box)))
                         (exit-st (session-close! sess))
                         (sum     (session-summary sess))
                         (req46   (idwr-pruned-dag-automerge-admitted?
                                    explored pruned saved healed
                                    (if tree-ok 1 0) (if done? 1 0)
                                    max-ab 0 nan)))
                    (displayln "[3-summary] explored=" explored " pruned=" pruned " saved=" saved
                               " healed=" healed " max_active_big=" max-ab
                               " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB"
                               " (delta=" (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                               " worker_exit=" exit-st " req46=" req46)
                    (unless (and req46 (= exit-st 0))
                      (error "Phase 49 REQ-IDWR-46 failed" req46 exit-st))
                    (displayln "HARNESS-OK"))))))))
      (finally
        (stop-openai-sse-gateway! gw)
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)
        (session-close! sess)))))

(run-phase49-pruned-dag-automerge-test!)
