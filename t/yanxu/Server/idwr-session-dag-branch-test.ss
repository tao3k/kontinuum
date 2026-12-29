;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 46 Live Apple M2 Pro Harness (`REQ-IDWR-43`):
;;;   Non-Destructive Named DAG Branching, O(1) Checkout, Lock-Free Tree Query &
;;;   Multi-Branch Persistence using native Gerbil `:std/encoding/json`:
;;;     1. Named session `"delta"` runs Turn 1 (`Gemma-4-26B`, captures `t1_cursor`)
;;;        and Turn 2 (`Gemma-4-26B`, captures `main_t2_cursor`) on `"main"`.
;;;     2. `POST /v1/sessions/branch` forks non-destructive named branch `"qwen-40l-alt"`
;;;        from `("main", target_turn=1)` onto `Qwen4-35B` 40L + Cold PLE (8 toks):
;;;        - Verifies FNV-1a seal & exact `restored_cursor == t1_cursor`.
;;;        - Verifies `"main"` keeps ALL 2 turns untouched (`source_turns_preserved == 2`).
;;;        - Verifies duplicate branch name `"qwen-40l-alt"` is rejected fail-closed (`400`).
;;;     3. `GET /v1/sessions/tree?session_id=delta` returns full structured JSON DAG
;;;        (`branch_count == 2`, `active_branch == "qwen-40l-alt"`, `"main"` still has
;;;        `turns == 2` and `latest_cursor == main_t2_cursor`!).
;;;     4. `POST /v1/sessions/checkout` switches back to `"main"` in O(1) (`head_cursor == main_t2_cursor`),
;;;        then `POST /v1/sessions/turn` advances `"main"` to Turn 3 (`branch == "main"`, `turn_idx == 3`)
;;;        without disturbing `"qwen-40l-alt"` (`turns == 2`)!
;;;     5. `POST /v1/sessions/save` persists BOTH branches in v2 DAG format -> fresh
;;;        `SessionTimelineStore.` cold-loads BOTH branches with `seal_verified: true` & `branch_count == 2`!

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

(def (run-phase46-dag-branch-test!)
  ;; 0. Formal C11 REQ-IDWR-43 contract assertions
  (unless (idwr-session-dag-branch-admitted? 2 1 1 1 1 1 1 0 0) (error "req43 valid failed"))
  (when (idwr-session-dag-branch-admitted? 2 0 1 1 1 1 1 0 0) (error "req43 truncate source should fail"))
  (when (idwr-session-dag-branch-admitted? 2 1 0 1 1 1 1 0 0) (error "req43 skip seal should fail"))
  (when (idwr-session-dag-branch-admitted? 2 1 1 1 0 0 1 0 0) (error "req43 drop checkout/tree should fail"))
  (displayln "P46_CONTRACT_REQ_IDWR_43_OK")

  (let* ((worker-port 19511)
         (http-port   19512)
         (snap-dag    "/tmp/kont_p46_delta_dag.tl")
         (g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
         (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
         (sess  (make-worker-session-controller worker-port))
         (plane (make-idwr-delimited-control-plane sess))
         (tg    (open-gguf-bpe-tokenizer g4-path))
         (tq    (open-gguf-bpe-tokenizer q4-path))
         (gw    (make-openai-sse-gateway http-port sess plane tg tq)))
    (try
      (displayln "=== Phase 46 REQ-IDWR-43: Non-Destructive Named DAG Branching & O(1) Checkout ===")
      (session-open-worker! sess)
      (start-openai-sse-gateway! gw)
      (thread-sleep! 0.15)

      ;; 1. Main branch: Turn 1 & Turn 2 on Gemma-4-26B
      (let*-values (((st1 j1) (%http-json-call http-port "POST" "/v1/sessions/turn"
                                (hash ("session_id" "delta") ("model" "gemma-4-26b-a4b")
                                      ("max_tokens" 6) ("prompt" "DAG main turn 1"))))
                    ((st2 j2) (%http-json-call http-port "POST" "/v1/sessions/turn"
                                (hash ("session_id" "delta") ("model" "gemma-4-26b-a4b")
                                      ("max_tokens" 6) ("prompt" "DAG main turn 2"))))
                    ;; 2. Non-destructive fork from ("main", turn 1) -> "qwen-40l-alt" on Qwen4-35B 40L + Cold PLE!
                    ((sbr jbr) (%http-json-call http-port "POST" "/v1/sessions/branch"
                                 (hash ("session_id" "delta") ("source_branch" "main")
                                       ("target_turn" 1) ("new_branch" "qwen-40l-alt")
                                       ("model" "qwen4-35b-a3b") ("max_tokens" 8)
                                       ("prompt" "Non-destructive Qwen4 40L counterfactual branch"))))
                    ;; Duplicate branch name must fail closed with 400
                    ((sdup _jdup) (%http-json-call http-port "POST" "/v1/sessions/branch"
                                    (hash ("session_id" "delta") ("source_branch" "main")
                                          ("target_turn" 1) ("new_branch" "qwen-40l-alt")
                                          ("model" "qwen4-35b-a3b"))))
                    ;; 3. Lock-free GET /v1/sessions/tree?session_id=delta
                    ((str jtr) (%http-json-call http-port "GET" "/v1/sessions/tree?session_id=delta" #f))
                    ;; 4. O(1) checkout back to "main" & advance Turn 3 on "main"!
                    ((sco jco) (%http-json-call http-port "POST" "/v1/sessions/checkout"
                                 (hash ("session_id" "delta") ("branch" "main"))))
                    ((st3 j3)  (%http-json-call http-port "POST" "/v1/sessions/turn"
                                 (hash ("session_id" "delta") ("model" "gemma-4-26b-a4b")
                                       ("max_tokens" 6) ("prompt" "Continue main turn 3 after checkout"))))
                    ;; 5. Save full v2 multi-branch DAG to disk!
                    ((ssv jsv) (%http-json-call http-port "POST" "/v1/sessions/save"
                                 (hash ("session_id" "delta") ("path" snap-dag)))))
        (let* ((t1-cur      (or (hash-get j1 "cursor_tok") -1))
               (main-t2-cur (or (hash-get j2 "cursor_tok") -1))
               (br-200      (%has? sbr "200 OK"))
               (fork-seal   (eq? (hash-get jbr "seal_verified") #t))
               (rest-cur    (or (hash-get jbr "restored_cursor") -1))
               (cur-match   (= rest-cur t1-cur))
               (src-pres-n  (or (hash-get jbr "source_turns_preserved") -1))
               (br-cnt      (or (hash-get jbr "branch_count") -1))
               (br-toks     (or (hash-get jbr "branch_tokens") -1))
               (br-ple      (or (hash-get jbr "branch_ple") -1))
               (dup-400     (%has? sdup "400 Bad Request"))
               (tree-200    (%has? str "200 OK"))
               (bs-list     (or (hash-get jtr "branches") '()))
               (main-row    (%find-branch-row bs-list "main"))
               (alt-row     (%find-branch-row bs-list "qwen-40l-alt"))
               (src-intact  (and main-row
                                 (= (or (hash-get main-row "turns") 0) 2)
                                 (= (or (hash-get main-row "latest_cursor") -1) main-t2-cur)))
               (alt-valid   (and alt-row
                                 (equal? (hash-get alt-row "parent") "main")
                                 (= (or (hash-get alt-row "fork_turn") 0) 1)
                                 (eq? (hash-get alt-row "active") #t)))
               (co-ok       (and (%has? sco "200 OK")
                                 (eq? (hash-get jco "checked_out") #t)
                                 (equal? (hash-get jco "active_branch") "main")
                                 (= (or (hash-get jco "head_cursor") -1) main-t2-cur)))
               (t3-ok       (and (%has? st3 "200 OK")
                                 (equal? (hash-get j3 "branch") "main")
                                 (= (or (hash-get j3 "turn_idx") 0) 3)))
               (save-dag-ok (and (%has? ssv "200 OK")
                                 (= (or (hash-get jsv "branch_count") 0) 2)))
               ;; Verify fresh store cold-loads BOTH branches from v2 DAG snapshot!
               (fresh-store (make-session-timeline-store))
               (loaded      (timeline-load-disk! fresh-store snap-dag))
               (reload-dag-ok (and loaded
                                   (eq? (cdr (assq 'seal-verified loaded)) #t)
                                   (= (cdr (assq 'branch-count loaded)) 2))))
          (displayln "[1-dag-branch] main_t1=" t1-cur " main_t2=" main-t2-cur
                     " fork_200=" br-200 " seal=" fork-seal
                     " restored=" rest-cur " (match=" cur-match ")"
                     " src_preserved=" src-pres-n " qwen_toks=" br-toks "/8 ple=" br-ple
                     " dup_rejected_400=" dup-400)
          (displayln "[2-tree-checkout-dag] tree_200=" tree-200
                     " branches=" br-cnt " main_intact=" src-intact " alt_valid=" alt-valid
                     " checkout_main_ok=" co-ok " main_t3_ok=" t3-ok
                     " v2_dag_save_reload_2br=" (and save-dag-ok reload-dag-ok))
          (unless (and (%has? st1 "200 OK") (%has? st2 "200 OK")
                       br-200 fork-seal cur-match (= src-pres-n 2) (= br-cnt 2)
                       (= br-toks 8) (>= br-ple 8) dup-400
                       tree-200 src-intact alt-valid co-ok t3-ok
                       save-dag-ok reload-dag-ok)
            (error "Phase 46 DAG branching test failed"))

          (stop-openai-sse-gateway! gw)
          (let* ((max-ab  (atomic-box-ref (.@ plane max-active-big-box)))
                 (nan     (atomic-box-ref (.@ plane total-nan-box)))
                 (exit-st (session-close! sess))
                 (sum     (session-summary sess))
                 (req43   (idwr-session-dag-branch-admitted?
                            br-cnt
                            (if src-intact 1 0)
                            (if fork-seal 1 0)
                            (if cur-match 1 0)
                            (if (and co-ok t3-ok) 1 0)
                            (if (and tree-200 alt-valid) 1 0)
                            max-ab 0 nan)))
            (displayln "[3-summary] branches=" br-cnt
                       " max_active_big=" max-ab
                       " coord_rss=" (cdr (assq 'coord-rss-now-mb sum)) " MiB"
                       " (delta=" (cdr (assq 'coord-rss-delta-mb sum)) " MiB, 0 MB GPU!)"
                       " worker_exit=" exit-st
                       " req43=" req43)
            (unless (and req43 (= exit-st 0))
              (error "Phase 46 REQ-IDWR-43 failed" req43 exit-st))
            (displayln "HARNESS-OK"))))
      (finally
        (stop-openai-sse-gateway! gw)
        (gguf-tok-close! tg)
        (gguf-tok-close! tq)
        (session-close! sess)
        (with-catch void (lambda () (when (file-exists? snap-dag) (delete-file snap-dag))))))))

(run-phase46-dag-branch-test!)
