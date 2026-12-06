;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 50 Modular Sibling: Session DAG HTTP/REST & Streaming SSE Routes
;;; (`server/delimited-control/http-session-routes.ss`, auto-discovered by
;;; `dev/build-kontinuum.ss` via `server/delimited-control/build.ss` Yuanxu `.get`).
;;;   Split cleanly from `http-agent-routes.ss` (`766L -> ~390L`) using native
;;;   Gerbil `:std/encoding/json`. Owns all `/v1/sessions/*` endpoints:
;;;     - `GET  /v1/sessions/list`       - `GET  /v1/sessions/tree`
;;;     - `POST /v1/sessions/turn`       - `POST /v1/sessions/rewind`
;;;     - `POST /v1/sessions/branch`     - `POST /v1/sessions/checkout`
;;;     - `POST /v1/sessions/compare`    - `POST /v1/sessions/merge`
;;;     - `POST /v1/sessions/auto-merge` (sync JSON + streaming SSE with live `EpistemicBranchJudge.`)
;;;     - `POST /v1/sessions/save`       - `POST /v1/sessions/load`

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/delimited-control/resilient-search
        :tao3k/kontinuum/server/delimited-control/session-timeline
        :tao3k/kontinuum/server/delimited-control/dag-auto-merge
        :tao3k/kontinuum/server/delimited-control/http-agent-routes)

(export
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
  handle-http-session-load!)

(def (handle-http-session-turn! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((req      (http-parse-json body))
             (store    (.@ gw timeline-store))
             (plane    (.@ gw plane))
             (sid      (http-json-string req "session_id" "default"))
             (max-toks (max 2 (min 32 (http-json-int req "max_tokens" 6)))))
        (let-values (((_is-g slot model-id) (http-model-slot-from-req req body)))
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
        (let-values (((_is-g slot model-id) (http-model-slot-from-req req body)))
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
        (let-values (((_is-g slot model-id) (http-model-slot-from-req req body)))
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
             (max-toks (max 4 (min 32 (http-json-int req "max_tokens" 8))))
             (thresh   (max 100 (min 950 (http-json-int req "prune_threshold_milli" 650))))
             (judge    (make-epistemic-branch-judge thresh)))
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
                                       ("saved_tokens" (cdr (assq 'saved-tokens ev)))
                                       ("conf_milli" (cdr (assq 'conf-milli ev)))
                                       ("prune_threshold_milli" (cdr (assq 'threshold-milli ev))))))
                              ((eq? kind 'branch-complete)
                               (send-sse!
                                 (hash ("object" "dag.branch_complete")
                                       ("branch" (cdr (assq 'branch ev)))
                                       ("model" (cdr (assq 'model ev)))
                                       ("tokens" (cdr (assq 'tokens ev)))
                                       ("ple_lookups" (cdr (assq 'ple-lookups ev)))
                                       ("conf_milli" (cdr (assq 'conf-milli ev))))))
                              ((eq? kind 'compare-winner)
                               (send-sse!
                                 (hash ("object" "dag.compare_winner")
                                       ("lca_turn" (cdr (assq 'lca-turn ev)))
                                       ("score_gemma" (cdr (assq 'score-gemma ev)))
                                       ("score_qwen" (cdr (assq 'score-qwen ev)))
                                       ("conf_gemma_milli" (cdr (assq 'conf-gemma-milli ev)))
                                       ("conf_qwen_milli" (cdr (assq 'conf-qwen-milli ev)))
                                       ("winner_conf_milli" (cdr (assq 'winner-conf ev)))
                                       ("prune_threshold_milli" (cdr (assq 'threshold-milli ev)))
                                       ("winner_branch" (cdr (assq 'winner ev))))))))
                           judge)))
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
                          ("prune_threshold_milli" (cdr (assq 'prune-threshold-milli res)))
                          ("pruned_conf_milli" (cdr (assq 'pruned-conf-milli res)))
                          ("winner_conf_milli" (cdr (assq 'winner-conf-milli res)))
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
                       store plane sid src-br tgt-turn prefix body max-toks judge)))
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
                      ("conf_gemma_milli" (cdr (assq 'conf-gemma-milli res)))
                      ("conf_qwen_milli" (cdr (assq 'conf-qwen-milli res)))
                      ("winner_conf_milli" (cdr (assq 'winner-conf-milli res)))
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
        (let-values (((_is-g slot model-id) (http-model-slot-from-req req body)))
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
