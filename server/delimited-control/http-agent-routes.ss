;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 43-45 Modular Sibling: Delimited-Control Agentic HTTP/REST Routes &
;;; Unified Telemetry (`server/delimited-control/http-agent-routes.ss`).
;;;   Uses native Gerbil `:std/encoding/json` (`string->json`, `json->string`,
;;;   `json->u8vector`) for all RFC-8259 JSON parsing and serialization.
;;;   Owns:
;;;     - Shared JSON/HTTP helpers (`http-str-contains?`, `http-parse-json`,
;;;       `http-json-int`, `http-json-string`, `http-send-json!`, `http-send-sse-json!`)
;;;     - `GET  /v1/telemetry`       -> Lock-free unified delimited-control telemetry
;;;     - `GET  /v1/sessions/list`   -> Named session timeline count
;;;     - `POST /v1/sessions/turn`   -> Multi-session sealed continuation cut step
;;;     - `POST /v1/sessions/rewind` -> Fail-closed FNV-1a time-travel rewind + branch
;;;     - `POST /v1/sessions/save`   -> Atomic FNV-1a-sealed on-disk timeline snapshot
;;;     - `POST /v1/sessions/load`   -> Fail-closed cold-load timeline restore
;;;     - `POST /v1/fork`            -> COW multi-shot counterfactual cross-model fork
;;;     - `POST /v1/hibernate`       -> FNV-1a-sealed continuation cut + 0 MiB Worker exit
;;;     - `POST /v1/resume`          -> Fail-closed FNV-1a verify + cold-boot new Worker PID
;;;     - `POST /v1/agent/tool-loop` -> Zero-RAM-park (`active_big=0`) SSE tool-loop
;;;     - `POST /v1/search`          -> 3-prompt COW pruned search + OS SIGKILL self-heal

(import :std/encoding/json
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/idwr-mesh/remote-moe-worker
        :tao3k/kontinuum/server/idwr-mesh/desktop-session
        :tao3k/kontinuum/server/delimited-control/control-plane
        :tao3k/kontinuum/server/delimited-control/resilient-search
        :tao3k/kontinuum/server/delimited-control/checkpoint
        :tao3k/kontinuum/server/delimited-control/streaming
        :tao3k/kontinuum/server/delimited-control/session-timeline
        :tao3k/kontinuum/server/delimited-control/dag-auto-merge)

(export
  http-str-contains?
  http-parse-json
  http-json-int
  http-json-string
  http-send-json!
  http-send-sse-json!
  handle-http-telemetry!
  handle-http-session-turn!
  handle-http-session-rewind!
  handle-http-session-branch!
  handle-http-session-checkout!
  handle-http-session-compare!
  handle-http-session-merge!
  handle-http-session-auto-merge!
  handle-http-session-tree!
  handle-http-session-list!
  handle-http-session-save!
  handle-http-session-load!
  handle-http-fork!
  handle-http-hibernate!
  handle-http-resume!
  handle-http-tool-loop!
  handle-http-resilient-search!)

(def %json-read-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (http-str-contains? hay needle)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (if (> nn hn)
      #f
      (let lp ((i 0))
        (cond ((> (+ i nn) hn) #f)
              ((string=? (substring hay i (+ i nn)) needle) #t)
              (else (lp (+ i 1))))))))

(def (http-parse-json body)
  (with-catch
    (lambda (_e) (make-hash-table))
    (lambda ()
      (let ((obj (and (string? body)
                      (> (string-length body) 0)
                      (string->json body %json-read-opts))))
        (if (hash-table? obj) obj (make-hash-table))))))

(def (http-json-int obj key default-val)
  (let ((v (and (hash-table? obj) (hash-get obj key))))
    (if (integer? v) v default-val)))

(def (http-json-string obj key default-val)
  (let ((v (and (hash-table? obj) (hash-get obj key))))
    (if (string? v) v default-val)))

(def (http-send-json! conn status-str obj)
  (let* ((body-str (if (string? obj) obj (json->string obj)))
         (body-len (if (string? obj)
                     (string-length obj)
                     (u8vector-length (json->u8vector obj)))))
    (display (string-append "HTTP/1.1 " status-str "\r\n"
                            "Content-Type: application/json\r\n"
                            "Content-Length: " (number->string body-len) "\r\n"
                            "Connection: close\r\n\r\n"
                            body-str)
             conn)
    (force-output conn)))

(def (http-send-sse-json! conn obj)
  (display "data: " conn)
  (display (json->string obj) conn)
  (display "\n\n" conn)
  (force-output conn))

(def (%model-slot-from-req req raw-body (key "model"))
  (let* ((m (http-json-string req key ""))
         (is-gemma? (if (> (string-length m) 0)
                      (http-str-contains? m "gemma")
                      (http-str-contains? raw-body "gemma"))))
    (values is-gemma?
            (if is-gemma? 1 2)
            (if is-gemma? "gemma-4-26b-a4b" "qwen4-35b-a3b"))))

(def (handle-http-telemetry! gw conn)
  ;; Lock-free unified delimited-control telemetry (zero Worker TCP traffic!)
  (let* ((plane (.@ gw plane))
         (eng   (.@ gw search-eng))
         (sess  (.@ gw session))
         (hib?  (not (not (unbox (.@ gw hibernated-box)))))
         (vm    (darwin-vm-pressure-probe 6144))
         (avail (cdr (assq 'avail-ram-mb vm))))
    (http-send-json! conn "200 OK"
      (hash ("status" "ok")
            ("coord_gpu_mb" 0)
            ("macOS_avail_mb" avail)
            ("hibernated" hib?)
            ("worker_pid" (if hib? 0 (session-worker-pid sess)))
            ("max_active_big" (unbox (.@ plane max-active-big-box)))
            ("max_in_flight_big" (unbox (.@ gw max-in-flight-box)))
            ("serialized_ops" (unbox (.@ gw serialized-count-box)))
            ("sigkill_recovered" (unbox (.@ eng crashes-recovered-box)))
            ("disconnect_aborts" (unbox (.@ gw disconnect-aborts-box)))
            ("disconnect_tokens_saved" (unbox (.@ gw tokens-saved-box)))
            ("tool_park_reclaimed_mb" (unbox (.@ plane tool-park-reclaim-box)))
            ("search_branches_pruned" (unbox (.@ eng branches-pruned-box)))
            ("search_tokens_saved" (unbox (.@ eng tokens-saved-box)))
            ("named_sessions" (timeline-session-count (.@ gw timeline-store)))
            ("total_nan_inf" (unbox (.@ plane total-nan-box)))))))

(def (handle-http-session-turn! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((req      (http-parse-json body))
             (store    (.@ gw timeline-store))
             (plane    (.@ gw plane))
             (sid      (http-json-string req "session_id" "default"))
             (max-toks (max 2 (min 32 (http-json-int req "max_tokens" 6)))))
        (let-values (((_is-g slot model-id) (%model-slot-from-req req body)))
          (let ((res (timeline-step! store plane sid slot model-id body max-toks)))
            (http-send-json! conn "200 OK"
              (hash ("session_id" sid)
                    ("branch" (cdr (assq 'branch res)))
                    ("turn_idx" (cdr (assq 'turn-idx res)))
                    ("model" model-id)
                    ("cursor_tok" (cdr (assq 'cursor-tok res)))
                    ("tokens" (cdr (assq 'tokens res)))
                    ("ple_lookups" (cdr (assq 'ple-lookups res)))
                    ("seal" (cdr (assq 'seal res)))
                    ("max_active_big" (cdr (assq 'max-active-big res)))
                    ("coord_gpu_mb" 0)))))))))

(def (handle-http-session-branch! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((req      (http-parse-json body))
             (store    (.@ gw timeline-store))
             (plane    (.@ gw plane))
             (sid      (http-json-string req "session_id" "default"))
             (src-br   (http-json-string req "source_branch" ""))
             (tgt-turn (http-json-int req "target_turn" 1))
             (new-br   (http-json-string req "new_branch" ""))
             (max-toks (max 2 (min 32 (http-json-int req "max_tokens" 8)))))
        (let-values (((_is-g slot model-id) (%model-slot-from-req req body)))
          (let ((res (timeline-branch! store plane sid src-br tgt-turn new-br slot model-id body max-toks)))
            (if (not res)
              (http-send-json! conn "400 Bad Request"
                (hash ("error" "invalid_branch_target_or_duplicate")))
              (http-send-json! conn "200 OK"
                (hash ("session_id" sid)
                      ("source_branch" (cdr (assq 'source-branch res)))
                      ("source_turns_preserved" (cdr (assq 'source-turns-preserved res)))
                      ("new_branch" (cdr (assq 'new-branch res)))
                      ("fork_turn" (cdr (assq 'fork-turn res)))
                      ("restored_cursor" (cdr (assq 'restored-cursor res)))
                      ("seal_verified" #t)
                      ("branch_turn" (cdr (assq 'branch-turn res)))
                      ("branch_model" (cdr (assq 'branch-model res)))
                      ("branch_tokens" (cdr (assq 'branch-tokens res)))
                      ("branch_ple" (cdr (assq 'branch-ple res)))
                      ("branch_cursor" (cdr (assq 'branch-cursor res)))
                      ("branch_seal" (cdr (assq 'branch-seal res)))
                      ("branch_count" (cdr (assq 'branch-count res)))
                      ("max_active_big" (cdr (assq 'max-active-big res)))
                      ("coord_gpu_mb" 0))))))))))

(def (handle-http-session-checkout! gw conn body)
  (let* ((req   (http-parse-json body))
         (store (.@ gw timeline-store))
         (sid   (http-json-string req "session_id" "default"))
         (bname (http-json-string req "branch" ""))
         (res   (and (> (string-length bname) 0)
                     (timeline-checkout! store sid bname))))
    (if (not res)
      (http-send-json! conn "400 Bad Request"
        (hash ("checked_out" #f)
              ("error" "unknown_branch_or_invalid_seal")))
      (http-send-json! conn "200 OK"
        (hash ("checked_out" #t)
              ("seal_verified" #t)
              ("session_id" sid)
              ("active_branch" (cdr (assq 'active-branch res)))
              ("turns" (cdr (assq 'turns res)))
              ("head_cursor" (cdr (assq 'head-cursor res)))
              ("head_model" (cdr (assq 'head-model res)))
              ("head_seal" (cdr (assq 'head-seal res)))
              ("coord_gpu_mb" 0))))))

(def (handle-http-session-compare! gw conn body)
  (let* ((req   (http-parse-json body))
         (store (.@ gw timeline-store))
         (sid   (http-json-string req "session_id" "default"))
         (ba    (http-json-string req "branch_a" "main"))
         (bb    (http-json-string req "branch_b" ""))
         (res   (and (> (string-length bb) 0)
                     (timeline-compare store sid ba bb))))
    (if (not res)
      (http-send-json! conn "400 Bad Request"
        (hash ("compared" #f)
              ("error" "invalid_compare_branches_or_seal")))
      (let ((sa (cdr (assq 'branch-a-stats res)))
            (sb (cdr (assq 'branch-b-stats res))))
        (http-send-json! conn "200 OK"
          (hash ("compared" #t)
                ("session_id" sid)
                ("branch_a" ba)
                ("branch_b" bb)
                ("lca_turn" (cdr (assq 'lca-turn res)))
                ("dual_seals_verified" #t)
                ("recommended_winner" (cdr (assq 'recommended-winner res)))
                ("branch_a_score" (cdr (assq 'score sa)))
                ("branch_b_score" (cdr (assq 'score sb)))
                ("branch_a_tokens" (cdr (assq 'total-tokens sa)))
                ("branch_b_tokens" (cdr (assq 'total-tokens sb)))
                ("branch_a_ple" (cdr (assq 'total-ple sa)))
                ("branch_b_ple" (cdr (assq 'total-ple sb)))
                ("coord_gpu_mb" 0)))))))

(def (handle-http-session-merge! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((req      (http-parse-json body))
             (store    (.@ gw timeline-store))
             (plane    (.@ gw plane))
             (sid      (http-json-string req "session_id" "default"))
             (src-br   (http-json-string req "source_branch" ""))
             (tgt-br   (http-json-string req "target_branch" "main"))
             (max-toks (max 4 (min 32 (http-json-int req "max_tokens" 8)))))
        (let-values (((_is-g slot model-id) (%model-slot-from-req req body)))
          (let ((res (timeline-merge! store plane sid src-br tgt-br slot model-id body max-toks)))
            (if (not res)
              (http-send-json! conn "400 Bad Request"
                (hash ("merged" #f)
                      ("error" "invalid_merge_or_self_merge")))
              (http-send-json! conn "200 OK"
                (hash ("merged" #t)
                      ("session_id" sid)
                      ("source_branch" (cdr (assq 'source-branch res)))
                      ("target_branch" (cdr (assq 'target-branch res)))
                      ("lca_turn" (cdr (assq 'lca-turn res)))
                      ("dual_seals_verified" #t)
                      ("merge_parent_branch" (cdr (assq 'merge-parent-branch res)))
                      ("merge_turn" (cdr (assq 'merge-turn res)))
                      ("merge_model" (cdr (assq 'merge-model res)))
                      ("merge_tokens" (cdr (assq 'merge-tokens res)))
                      ("merge_ple" (cdr (assq 'merge-ple res)))
                      ("merge_cursor" (cdr (assq 'merge-cursor res)))
                      ("merge_seal" (cdr (assq 'merge-seal res)))
                      ("max_active_big" (cdr (assq 'max-active-big res)))
                      ("coord_gpu_mb" 0))))))))))

(def (handle-http-session-auto-merge! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((req      (http-parse-json body))
             (store    (.@ gw timeline-store))
             (plane    (.@ gw plane))
             (eng      (.@ gw search-eng))
             (sess     (.@ gw session))
             (sid      (http-json-string req "session_id" "default"))
             (src-br   (http-json-string req "source_branch" "main"))
             (tgt-turn (http-json-int req "target_turn" 1))
             (prefix   (http-json-string req "branch_prefix" "auto"))
             (stream?  (eq? (hash-get req "stream") #t))
             (probe-n  (max 2 (min 8 (http-json-int req "probe_tokens" 4))))
             (max-toks (max 4 (min 32 (http-json-int req "max_tokens" 8)))))
        (if stream?
          (let ((disconn? (box #f)))
            (def (send-sse! obj)
              (unless (unbox disconn?)
                (with-catch
                  (lambda (_e) (set-box! disconn? #t))
                  (lambda () (http-send-sse-json! conn obj)))))
            (with-catch
              (lambda (_e) (set-box! disconn? #t))
              (lambda ()
                (display (string-append "HTTP/1.1 200 OK\r\n"
                                        "Content-Type: text/event-stream\r\n"
                                        "Cache-Control: no-cache\r\n"
                                        "Connection: close\r\n\r\n")
                         conn)
                (force-output conn)))
            (set-box! (.@ gw barrier-armed-box) 1)
            (unless (unbox disconn?)
              (let ((res (timeline-pruned-multishot-auto-merge!
                           store plane eng sid src-br tgt-turn prefix body probe-n max-toks
                           (lambda (kind ev)
                             (cond
                              ((eq? kind 'branch-pruned)
                               (send-sse!
                                 (hash ("object" "dag.branch_pruned")
                                       ("branch" (cdr (assq 'branch ev)))
                                       ("probe_tokens" (cdr (assq 'probe-tokens ev)))
                                       ("saved_tokens" (cdr (assq 'saved-tokens ev))))))
                              ((eq? kind 'branch-complete)
                               (send-sse!
                                 (hash ("object" "dag.branch_complete")
                                       ("branch" (cdr (assq 'branch ev)))
                                       ("model" (cdr (assq 'model ev)))
                                       ("tokens" (cdr (assq 'tokens ev)))
                                       ("ple_lookups" (cdr (assq 'ple-lookups ev))))))
                              ((eq? kind 'compare-winner)
                               (send-sse!
                                 (hash ("object" "dag.compare_winner")
                                       ("lca_turn" (cdr (assq 'lca-turn ev)))
                                       ("score_gemma" (cdr (assq 'score-gemma ev)))
                                       ("score_qwen" (cdr (assq 'score-qwen ev)))
                                       ("winner_branch" (cdr (assq 'winner ev)))))))))))
                (if (not res)
                  (send-sse! (hash ("object" "dag.auto_merge_error")
                                   ("error" "invalid_pruned_auto_merge")))
                  (send-sse!
                    (hash ("object" "dag.auto_merge_complete")
                          ("auto_merged" #t)
                          ("session_id" sid)
                          ("branches_explored" (cdr (assq 'branches-explored res)))
                          ("branches_pruned" (cdr (assq 'branches-pruned res)))
                          ("tokens_saved" (cdr (assq 'tokens-saved res)))
                          ("sigkill_recovered" (cdr (assq 'sigkill-recovered res)))
                          ("worker_pid" (session-worker-pid sess))
                          ("lca_turn" (cdr (assq 'lca-turn res)))
                          ("score_gemma" (cdr (assq 'score-gemma res)))
                          ("score_qwen" (cdr (assq 'score-qwen res)))
                          ("winner_branch" (cdr (assq 'winner-branch res)))
                          ("merged_into" (cdr (assq 'merged-into res)))
                          ("merge_turn" (cdr (assq 'merge-turn res)))
                          ("merge_tokens" (cdr (assq 'merge-tokens res)))
                          ("merge_ple" (cdr (assq 'merge-ple res)))
                          ("merge_seal" (cdr (assq 'merge-seal res)))
                          ("max_active_big" (cdr (assq 'max-active-big res)))
                          ("coord_gpu_mb" 0))))
                (unless (unbox disconn?)
                  (with-catch void
                    (lambda ()
                      (display "data: [DONE]\n\n" conn)
                      (force-output conn)))))))
          (let ((res (timeline-multishot-compare-merge!
                       store plane sid src-br tgt-turn prefix body max-toks)))
            (if (not res)
              (http-send-json! conn "400 Bad Request"
                (hash ("auto_merged" #f)
                      ("error" "invalid_multishot_auto_merge_target")))
              (http-send-json! conn "200 OK"
                (hash ("auto_merged" #t)
                      ("session_id" sid)
                      ("multishot_promoted" (cdr (assq 'multishot-promoted res)))
                      ("branch_gemma" (cdr (assq 'branch-gemma res)))
                      ("branch_qwen" (cdr (assq 'branch-qwen res)))
                      ("lca_turn" (cdr (assq 'lca-turn res)))
                      ("score_gemma" (cdr (assq 'score-gemma res)))
                      ("score_qwen" (cdr (assq 'score-qwen res)))
                      ("winner_branch" (cdr (assq 'winner-branch res)))
                      ("merged_into" (cdr (assq 'merged-into res)))
                      ("merge_turn" (cdr (assq 'merge-turn res)))
                      ("merge_tokens" (cdr (assq 'merge-tokens res)))
                      ("merge_ple" (cdr (assq 'merge-ple res)))
                      ("merge_seal" (cdr (assq 'merge-seal res)))
                      ("max_active_big" (cdr (assq 'max-active-big res)))
                      ("coord_gpu_mb" 0))))))))))

(def (handle-http-session-tree! gw conn req-line body)
  (let* ((req   (http-parse-json body))
         (sid-b (http-json-string req "session_id" ""))
         (sid   (if (> (string-length sid-b) 0)
                  sid-b
                  (let* ((pat "session_id=")
                         (rl  req-line)
                         (rn  (string-length rl))
                         (pn  (string-length pat)))
                    (let lp ((i 0))
                      (cond
                       ((> (+ i pn) rn) "default")
                       ((string=? (substring rl i (+ i pn)) pat)
                        (let scan ((j (+ i pn)))
                          (if (or (>= j rn)
                                  (char=? (string-ref rl j) #\space)
                                  (char=? (string-ref rl j) #\&))
                            (substring rl (+ i pn) j)
                            (scan (+ j 1)))))
                       (else (lp (+ i 1))))))))
         (tree  (timeline-tree (.@ gw timeline-store) sid)))
    (if (not tree)
      (http-send-json! conn "404 Not Found"
        (hash ("error" "session_not_found")))
      (let ((bs-json
              (map (lambda (b)
                     (hash ("name" (cdr (assq 'name b)))
                           ("parent" (cdr (assq 'parent b)))
                           ("fork_turn" (cdr (assq 'fork-turn b)))
                           ("merge_parent" (cdr (assq 'merge-parent b)))
                           ("active" (cdr (assq 'active b)))
                           ("turns" (cdr (assq 'turns b)))
                           ("latest_model" (cdr (assq 'latest-model b)))
                           ("latest_cursor" (cdr (assq 'latest-cursor b)))
                           ("latest_seal" (cdr (assq 'latest-seal b)))))
                   (cdr (assq 'branches tree)))))
        (http-send-json! conn "200 OK"
          (hash ("session_id" (cdr (assq 'session-id tree)))
                ("active_branch" (cdr (assq 'active-branch tree)))
                ("branch_count" (cdr (assq 'branch-count tree)))
                ("branches" bs-json)
                ("coord_gpu_mb" 0)))))))

(def (handle-http-session-rewind! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((req      (http-parse-json body))
             (store    (.@ gw timeline-store))
             (plane    (.@ gw plane))
             (sid      (http-json-string req "session_id" "default"))
             (tgt-turn (http-json-int req "target_turn" 1))
             (max-toks (max 2 (min 32 (http-json-int req "max_tokens" 8)))))
        (let-values (((_is-g slot model-id) (%model-slot-from-req req body)))
          (let ((res (timeline-rewind! store plane sid tgt-turn slot model-id body max-toks)))
            (if (not res)
              (http-send-json! conn "400 Bad Request"
                (hash ("error" "invalid_rewind_target_or_seal")))
              (http-send-json! conn "200 OK"
                (hash ("session_id" sid)
                      ("rewound_to_turn" (cdr (assq 'rewound-to-turn res)))
                      ("turns_before" (cdr (assq 'turns-before res)))
                      ("restored_cursor" (cdr (assq 'restored-cursor res)))
                      ("seal_verified" #t)
                      ("branch_turn" (cdr (assq 'branch-turn res)))
                      ("branch_model" (cdr (assq 'branch-model res)))
                      ("branch_tokens" (cdr (assq 'branch-tokens res)))
                      ("branch_ple" (cdr (assq 'branch-ple res)))
                      ("branch_cursor" (cdr (assq 'branch-cursor res)))
                      ("branch_seal" (cdr (assq 'branch-seal res)))
                      ("max_active_big" (cdr (assq 'max-active-big res)))
                      ("coord_gpu_mb" 0))))))))))

(def (handle-http-session-list! gw conn)
  (let* ((store (.@ gw timeline-store))
         (rows  (timeline-list-summary store)))
    (http-send-json! conn "200 OK"
      (hash ("session_count" (length rows))
            ("coord_gpu_mb" 0)))))

(def (handle-http-session-save! gw conn body)
  (let* ((req   (http-parse-json body))
         (store (.@ gw timeline-store))
         (sid   (http-json-string req "session_id" "default"))
         (path  (http-json-string req "path" ""))
         (res   (and (> (string-length path) 0)
                     (timeline-save-disk! store sid path))))
    (if (not res)
      (http-send-json! conn "400 Bad Request"
        (hash ("error" "invalid_session_or_path")))
      (http-send-json! conn "200 OK"
        (hash ("saved" #t)
              ("session_id" sid)
              ("path" path)
              ("active_branch" (cdr (assq 'active-branch res)))
              ("branch_count" (cdr (assq 'branch-count res)))
              ("turns_saved" (cdr (assq 'turns-saved res)))
              ("latest_cursor" (cdr (assq 'latest-cursor res)))
              ("envelope_seal" (cdr (assq 'envelope-seal res)))
              ("coord_gpu_mb" 0))))))

(def (handle-http-session-load! gw conn body)
  (let* ((req   (http-parse-json body))
         (store (.@ gw timeline-store))
         (path  (http-json-string req "path" ""))
         (sid   (http-json-string req "session_id" ""))
         (res   (and (> (string-length path) 0)
                     (timeline-load-disk! store path (if (> (string-length sid) 0) sid #f)))))
    (if (not res)
      (http-send-json! conn "400 Bad Request"
        (hash ("loaded" #f)
              ("seal_verified" #f)
              ("error" "corrupted_or_tampered_timeline")))
      (http-send-json! conn "200 OK"
        (hash ("loaded" #t)
              ("seal_verified" #t)
              ("session_id" (cdr (assq 'session-id res)))
              ("active_branch" (cdr (assq 'active-branch res)))
              ("branch_count" (cdr (assq 'branch-count res)))
              ("turns_loaded" (cdr (assq 'turns-loaded res)))
              ("latest_cursor" (cdr (assq 'latest-cursor res)))
              ("envelope_seal" (cdr (assq 'envelope-seal res)))
              ("coord_gpu_mb" 0))))))

(def (handle-http-fork! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((req      (http-parse-json body))
             (plane    (.@ gw plane))
             (max-toks (max 2 (min 32 (http-json-int req "max_tokens" 6))))
             (branches
               (with-idwr-control-plane plane
                 (lambda ()
                   (with-epistemic-fork-scope plane
                     (lambda ()
                       (let ((slot (idwr-eff-fork-epistemic! plane '(1 2))))
                         (idwr-eff-decode! plane body slot max-toks 6144)))))))
             (g-res  (cdr (assq 1 branches)))
             (q-res  (cdr (assq 2 branches)))
             (g-toks (cdr (assq 'total-tokens g-res)))
             (q-toks (cdr (assq 'total-tokens q-res)))
             (max-ab (unbox (.@ plane max-active-big-box))))
        (http-send-json! conn "200 OK"
          (hash ("forked" #t)
                ("multishot_promoted" #t)
                ("branches" 2)
                ("gemma_tokens" g-toks)
                ("qwen_tokens" q-toks)
                ("max_active_big" max-ab)
                ("coord_gpu_mb" 0)))))))

(def (handle-http-hibernate! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((req      (http-parse-json body))
             (sess     (.@ gw session))
             (plane    (.@ gw plane))
             (ckptr    (.@ gw ckptr))
             (pre-toks (max 2 (min 16 (http-json-int req "pre_tokens" 4))))
             (rem-toks (max 2 (min 16 (http-json-int req "remaining_tokens" 4))))
             (path     (string-append "/tmp/kont_http_hib_" (number->string (.@ gw http-port)) ".ckpt")))
        (let-values (((_is-g slot _mid) (%model-slot-from-req req body)))
          (let* ((hib
                   (with-hibernating-continuation ckptr sess
                     (lambda ()
                       (let* ((pre (with-idwr-control-plane plane
                                     (lambda () (idwr-eff-decode! plane body slot pre-toks 6144))))
                              (cur (cdr (assq 'last-token-id pre)))
                              (ple (cdr (assq 'total-ple-lookups pre))))
                         (idwr-eff-hibernate-at-cut!
                           ckptr path slot cur (+ pre-toks rem-toks) pre-toks ple rem-toks 42)))))
                 (old-pid   (cdr (assq 'hibernated-pid hib)))
                 (cand-port (+ (.@ sess tcp-port) 1))
                 (next-port (if (= cand-port (.@ gw http-port)) (+ cand-port 1) cand-port)))
            (set-box! (.@ gw hibernated-box) (list path old-pid next-port))
            (http-send-json! conn "200 OK"
              (hash ("hibernated" #t)
                    ("worker_rss_mb" 0)
                    ("hibernated_pid" old-pid)
                    ("seal" (cdr (assq 'seal hib)))
                    ("cursor_tok" (cdr (assq 'cursor-tok hib)))))))))))

(def (handle-http-resume! gw conn with-admission!)
  (with-admission! gw
    (lambda ()
      (let ((hinfo (unbox (.@ gw hibernated-box))))
        (if (not hinfo)
          (http-send-json! conn "400 Bad Request" (hash ("error" "not_hibernated")))
          (let* ((path     (list-ref hinfo 0))
                 (old-pid  (list-ref hinfo 1))
                 (new-port (list-ref hinfo 2))
                 (cut      (continuation-checkpoint-load path)))
            (if (not cut)
              (http-send-json! conn "400 Bad Request" (hash ("error" "invalid_checkpoint_seal")))
              (let* ((sess     (.@ gw session))
                     (plane    (.@ gw plane))
                     (slot     (cdr (assq 'slot cut)))
                     (cursor   (cdr (assq 'cursor-tok cut)))
                     (rem-toks (cdr (assq 'remaining-toks cut))))
                (session-open-worker! sess (car (command-line)) new-port)
                (let* ((new-pid (session-worker-pid sess))
                       (post    (with-idwr-control-plane plane
                                  (lambda () (idwr-eff-decode! plane "HTTP cold-boot resume" slot rem-toks 6144 0 cursor))))
                       (ptoks   (cdr (assq 'total-tokens post)))
                       (max-ab  (unbox (.@ plane max-active-big-box))))
                  (set-box! (.@ gw hibernated-box) #f)
                  (http-send-json! conn "200 OK"
                    (hash ("resumed" #t)
                          ("seal_verified" #t)
                          ("old_pid" old-pid)
                          ("new_pid" new-pid)
                          ("pid_distinct" (and (> new-pid 0) (not (= new-pid old-pid))))
                          ("post_tokens" ptoks)
                          ("max_active_big" max-ab)
                          ("coord_gpu_mb" 0))))))))))))

(def (handle-http-tool-loop! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((req         (http-parse-json body))
             (pre-m-str   (http-json-string req "model" ""))
             (pre-gemma?  (http-str-contains? pre-m-str "gemma"))
             (pre-slot    (if pre-gemma? 1 2))
             (pre-model   (if pre-gemma? "gemma-4-26b-a4b" "qwen4-35b-a3b"))
             (pre-tok     (if pre-gemma? (.@ gw tok-gemma) (.@ gw tok-qwen)))
             (post-m-str  (http-json-string req "post_model" ""))
             (post-gemma? (http-str-contains? post-m-str "gemma"))
             (post-slot   (if post-gemma? 1 pre-slot))
             (post-model  (if post-gemma? "gemma-4-26b-a4b" pre-model))
             (post-tok    (if post-gemma? (.@ gw tok-gemma) pre-tok))
             (pre-n       (max 2 (min 32 (http-json-int req "pre_tokens" 6))))
             (post-n      (max 2 (min 32 (http-json-int req "post_tokens" 6))))
             (plane       (.@ gw plane))
             (strm        (.@ gw streamer))
             (disconn?    (box #f)))
        (def (send-sse! obj)
          (unless (unbox disconn?)
            (with-catch
              (lambda (_e) (set-box! disconn? #t))
              (lambda () (http-send-sse-json! conn obj)))))
        (def (stream-phase! slot model-id tok prompt-text ntoks)
          (unless (unbox disconn?)
            (with-token-stream-handler
              strm
              (lambda (_step _tid piece)
                (send-sse!
                  (hash ("id" "chatcmpl-kont-agent")
                        ("object" "chat.completion.chunk")
                        ("model" model-id)
                        ("choices" (list (hash ("index" 0)
                                               ("delta" (hash ("content" piece)))
                                               ("finish_reason" #!void)))))))
              (lambda (_step _tid _piece) (unbox disconn?))
              (lambda ()
                (idwr-eff-stream-decode! plane strm tok prompt-text slot ntoks 2 6144)))))
        (with-catch
          (lambda (_e) (set-box! disconn? #t))
          (lambda ()
            (display (string-append "HTTP/1.1 200 OK\r\n"
                                    "Content-Type: text/event-stream\r\n"
                                    "Cache-Control: no-cache\r\n"
                                    "Connection: close\r\n\r\n")
                     conn)
            (force-output conn)))
        (set-box! (.@ gw barrier-armed-box) 1)
        (unless (unbox disconn?)
          (with-idwr-commit-barrier
            (lambda ()
              (with-idwr-control-plane plane
                (lambda ()
                  (stream-phase! pre-slot pre-model pre-tok body pre-n)
                  (unless (unbox disconn?)
                    (let ((tool-obs
                            (idwr-eff-tool-suspend! plane
                              (lambda ()
                                (let* ((vm      (darwin-vm-pressure-probe 6144))
                                       (avail   (cdr (assq 'avail-ram-mb vm)))
                                       (park-ab (unbox (.@ plane tool-park-active-box)))
                                       (recl-mb (unbox (.@ plane tool-park-reclaim-box)))
                                       (prss-mb (unbox (.@ plane tool-park-rss-box))))
                                  (list avail park-ab recl-mb prss-mb))))))
                      (send-sse!
                        (hash ("id" "chatcmpl-kont-agent")
                              ("object" "chat.completion.tool_result")
                              ("tool_name" "darwin_memory_inspect")
                              ("macOS_avail_mb" (list-ref tool-obs 0))
                              ("parked_active_big" (list-ref tool-obs 1))
                              ("parked_reclaimed_mb" (list-ref tool-obs 2))
                              ("parked_rss_mb" (list-ref tool-obs 3))))
                      (stream-phase! post-slot post-model post-tok
                                     (string-append "Tool result avail=" (number->string (list-ref tool-obs 0)))
                                     post-n)))))))
          (unless (unbox disconn?)
            (with-catch void
              (lambda ()
                (display "data: [DONE]\n\n" conn)
                (force-output conn)))))))))

(def (handle-http-resilient-search! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((req      (http-parse-json body))
             (plane    (.@ gw plane))
             (eng      (.@ gw search-eng))
             (sess     (.@ gw session))
             (probe-n  (max 2 (min 8 (http-json-int req "probe_tokens" 4))))
             (full-n   (max 6 (min 24 (http-json-int req "branch_tokens" 12))))
             (prune-sv (max 4 (- (+ full-n probe-n) probe-n)))
             (disconn? (box #f)))
        (def (send-sse! obj)
          (unless (unbox disconn?)
            (with-catch
              (lambda (_e) (set-box! disconn? #t))
              (lambda () (http-send-sse-json! conn obj)))))
        (with-catch
          (lambda (_e) (set-box! disconn? #t))
          (lambda ()
            (display (string-append "HTTP/1.1 200 OK\r\n"
                                    "Content-Type: text/event-stream\r\n"
                                    "Cache-Control: no-cache\r\n"
                                    "Connection: close\r\n\r\n")
                     conn)
            (force-output conn)))
        (set-box! (.@ gw barrier-armed-box) 1)
        (unless (unbox disconn?)
          (let* ((candidates (list (list 'gemma-30l 1 full-n #f)
                                   (list 'low-conf-pruned 1 (+ full-n probe-n) #t)
                                   (list 'qwen-40l 2 full-n #f)))
                 (_results
                   (with-resilient-continuation-supervisor eng
                     (lambda ()
                       (with-pruned-epistemic-tree eng
                         (lambda ()
                           (let* ((cand   (idwr-eff-branch-choice! eng candidates))
                                  (bname  (list-ref cand 0))
                                  (slot   (list-ref cand 1))
                                  (ntoks  (list-ref cand 2))
                                  (prune? (list-ref cand 3)))
                             (if prune?
                               (begin
                                 (idwr-eff-resilient-decode! eng body slot probe-n 6144)
                                 (send-sse!
                                   (hash ("object" "search.branch_pruned")
                                         ("branch" (symbol->string bname))
                                         ("probe_tokens" probe-n)
                                         ("saved_tokens" prune-sv)))
                                 (idwr-eff-prune-branch! eng prune-sv 'low-entropy-confidence))
                               (let ((res (idwr-eff-resilient-decode! eng body slot ntoks 6144)))
                                 (send-sse!
                                   (hash ("object" "search.branch_complete")
                                         ("branch" (symbol->string bname))
                                         ("tokens" (cdr (assq 'total-tokens res)))
                                         ("ple_lookups" (cdr (assq 'total-ple-lookups res)))))
                                 res))))))))
                 (explored (unbox (.@ eng branches-explored-box)))
                 (pruned   (unbox (.@ eng branches-pruned-box)))
                 (saved    (unbox (.@ eng tokens-saved-box)))
                 (healed   (unbox (.@ eng crashes-recovered-box)))
                 (max-ab   (unbox (.@ plane max-active-big-box)))
                 (cur-pid  (session-worker-pid sess)))
            (send-sse!
              (hash ("object" "search.summary")
                    ("branches_explored" explored)
                    ("branches_pruned" pruned)
                    ("tokens_saved" saved)
                    ("sigkill_recovered" healed)
                    ("worker_pid" cur-pid)
                    ("max_active_big" max-ab)
                    ("coord_gpu_mb" 0)))
            (unless (unbox disconn?)
              (with-catch void
                (lambda ()
                  (display "data: [DONE]\n\n" conn)
                  (force-output conn))))))))))
