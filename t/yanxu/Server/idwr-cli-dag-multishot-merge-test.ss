;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 48 Live Apple M2 Pro Harness (`REQ-IDWR-45`):
;;;   Unified Desktop CLI Cognitive DAG Control Plane & Multi-Shot Delimited
;;;   Continuation Auto-Compare + Winner Merge (`POST /v1/sessions/auto-merge`
;;;   AND `kontinuum` CLI `/auto-merge`):
;;;     Part A (Unified CLI REPL/Script):
;;;       - `/turn gemma ...` -> `/branch alt1 1 qwen ...` -> `/checkout main`
;;;       - `/compare main alt1` -> `/auto-merge 1 ms1 ...` (promotes real
;;;         native `:std/control` one-shot continuation to COW multi-shot via
;;;         `promote-one-shot-continuation!`, explores Gemma-4-26B 30L &
;;;         Qwen4-35B 40L + Cold PLE sequentially under `active_big <= 1`,
;;;         automatically compares & merges winner into `main`!)
;;;       - `/tree` -> `/save <path>` -> `/load <path>` -> `/quit` (`req45=#t`).
;;;     Part B (HTTP REST `POST /v1/sessions/auto-merge` via `:std/encoding/json`):
;;;       - Single HTTP request runs COW multi-shot 2-branch exploration,
;;;         automatic LCA comparison, and winner synthesis merge into `main`!

(import :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/worker-session
        :tao3k/kontinuum/runtime/wavefront/features/gguf-tokenizer/tokenizer
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/control-plane
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/cli
                 idwr-cli-dag-workflow-admitted?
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

(def (run-phase48-cli-dag-multishot-test!)
  ;; 0. Formal C11 REQ-IDWR-45 contract assertions
  (unless (idwr-cli-dag-workflow-admitted? 9 1 1 1 1 1 0 1 0) (error "req45 valid failed"))
  (when (idwr-cli-dag-workflow-admitted? 9 0 0 1 1 1 0 1 0) (error "req45 skip branch/checkout should fail"))
  (when (idwr-cli-dag-workflow-admitted? 9 1 1 0 1 1 0 1 0) (error "req45 skip compare/merge should fail"))
  (when (idwr-cli-dag-workflow-admitted? 9 1 1 1 0 1 0 1 0) (error "req45 skip save/load should fail"))
  (displayln "P48_CONTRACT_REQ_IDWR_45_OK")

  (let ((cli-snap "/tmp/kont_p48_cli_dag.tl"))
    (try
      ;; Part A: Full Unified CLI Cognitive DAG Lifecycle + COW Multi-Shot `/auto-merge`!
      (displayln "=== Phase 48 Part A: Unified CLI Cognitive DAG + Multi-Shot /auto-merge ===")
      (let ((res
              (run-idwr-control-plane-cli! 19531
                (list
                  "/turn gemma Design delimited continuation DAG"
                  "/branch alt1 1 qwen Explore Qwen4 40L specialist branch"
                  "/checkout main"
                  "/compare main alt1"
                  "/auto-merge 1 ms1 Multi-shot compare Gemma vs Qwen and merge winner"
                  "/tree"
                  (string-append "/save " cli-snap)
                  (string-append "/load " cli-snap)
                  "/quit"))))
        (displayln "[Part A CLI summary] dag_cmds=" (cdr (assq 'dag-commands res))
                   " branch=" (cdr (assq 'dag-branch-ok res))
                   " checkout=" (cdr (assq 'dag-checkout-ok res))
                   " auto_merge_multishot=" (cdr (assq 'dag-auto-merge-ok res))
                   " save_load=" (cdr (assq 'dag-save-load-ok res))
                   " max_active_big=" (cdr (assq 'max-active-big res))
                   " worker_exit=" (cdr (assq 'worker-exit res))
                   " req45=" (cdr (assq 'req45-ok res)))
        (unless (and (cdr (assq 'req45-ok res))
                     (cdr (assq 'dag-auto-merge-ok res))
                     (= (cdr (assq 'worker-exit res)) 0))
          (error "Phase 48 Part A CLI DAG workflow failed" res)))

      ;; Part B: Single-Call HTTP `POST /v1/sessions/auto-merge` (COW Multi-Shot Compare + Winner Merge!)
      (displayln "=== Phase 48 Part B: HTTP POST /v1/sessions/auto-merge (Multi-Shot COW) ===")
      (let* ((g4-path (%resolve ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"))
             (q4-path (%resolve ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"))
             (sess  (make-worker-session-controller 19535))
             (plane (make-idwr-delimited-control-plane sess))
             (tg    (open-gguf-bpe-tokenizer g4-path))
             (tq    (open-gguf-bpe-tokenizer q4-path))
             (gw    (make-openai-sse-gateway 19536 sess plane tg tq)))
        (try
          (session-open-worker! sess)
          (start-openai-sse-gateway! gw)
          (thread-sleep! 0.15)
          (let*-values (((st1 _j1) (%http-json-call 19536 "POST" "/v1/sessions/turn"
                                     (hash ("session_id" "sigma") ("model" "gemma-4-26b-a4b")
                                           ("max_tokens" 6) ("prompt" "Base turn for multi-shot auto-merge"))))
                        ((sam jam) (%http-json-call 19536 "POST" "/v1/sessions/auto-merge"
                                     (hash ("session_id" "sigma") ("source_branch" "main")
                                           ("target_turn" 1) ("branch_prefix" "ms")
                                           ("max_tokens" 8)
                                           ("prompt" "Evaluate both Gemma and Qwen via multi-shot and merge winner")))))
            (let ((ok       (and (%has? st1 "200 OK") (%has? sam "200 OK")
                                 (eq? (hash-get jam "auto_merged") #t)
                                 (eq? (hash-get jam "multishot_promoted") #t)))
                  (lca      (or (hash-get jam "lca_turn") 0))
                  (winner   (or (hash-get jam "winner_branch") ""))
                  (mturn    (or (hash-get jam "merge_turn") 0))
                  (mtoks    (or (hash-get jam "merge_tokens") 0))
                  (mple     (or (hash-get jam "merge_ple") 0))
                  (max-ab   (or (hash-get jam "max_active_big") 99)))
              (displayln "[Part B HTTP auto-merge] ok=" ok
                         " multishot_promoted=" (hash-get jam "multishot_promoted")
                         " lca=" lca
                         " score_gemma=" (hash-get jam "score_gemma")
                         " score_qwen=" (hash-get jam "score_qwen")
                         " winner=" winner
                         " merge_turn=" mturn " tokens=" mtoks "/8 ple=" mple
                         " max_active_big=" max-ab)
              (unless (and ok (= lca 1) (equal? winner "ms-qwen40l")
                           (= mturn 2) (= mtoks 8) (>= mple 8) (<= max-ab 1))
                (error "Phase 48 Part B HTTP auto-merge failed" sam jam))))
          (stop-openai-sse-gateway! gw)
          (let ((ex (session-close! sess)))
            (unless (= ex 0) (error "Phase 48 Part B worker exit non-zero" ex)))
          (displayln "HARNESS-OK")
          (finally
            (stop-openai-sse-gateway! gw)
            (gguf-tok-close! tg)
            (gguf-tok-close! tq)
            (session-close! sess))))
      (finally
        (with-catch void (lambda () (when (file-exists? cli-snap) (delete-file cli-snap))))))))

(run-phase48-cli-dag-multishot-test!)
