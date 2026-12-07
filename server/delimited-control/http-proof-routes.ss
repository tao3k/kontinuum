;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 57 Modular Sibling: Proof-Ledger, SCC Scheduler & Autonomous Verified
;;; Workflow HTTP/SSE Routes (`server/delimited-control/http-proof-routes.ss`,
;;; auto-discovered by `build.ss --server` via Yuanxu `.get`).
;;;   Uses native Gerbil `:std/encoding/json` exclusively and owns:
;;;     - `GET  /v1/sessions/audit`              - `POST /v1/sessions/rollback-verified`
;;;     - `POST /v1/proof-cache/save`            - `POST /v1/proof-cache/load`
;;;     - `POST /v1/sessions/schedule-plan`      - `POST /v1/sessions/verified-workflow`
;;;     - `POST /v1/sessions/diff-snapshots`     - `POST /v1/sessions/reverify-cone`

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/server/delimited-control/session-timeline
        :tao3k/kontinuum/server/delimited-control/proof-ledger
        :tao3k/kontinuum/server/delimited-control/dag-auto-merge
        :tao3k/kontinuum/server/delimited-control/workflow-engine
        :tao3k/kontinuum/server/delimited-control/incremental-reverify
        :tao3k/kontinuum/server/delimited-control/http-agent-routes)

(export
  handle-http-session-audit!
  handle-http-session-rollback-verified!
  handle-http-proof-cache-save!
  handle-http-proof-cache-load!
  handle-http-session-schedule-plan!
  handle-http-session-verified-workflow!
  handle-http-session-diff-snapshots!
  handle-http-session-reverify-cone!)

(def (%extract-session-id-from-req req-line body)
  (let* ((req   (http-parse-json body))
         (sid-b (http-json-string req "session_id" "")))
    (if (> (string-length sid-b) 0)
      sid-b
      (let* ((pat "session_id=")
             (rn  (string-length req-line))
             (pn  (string-length pat)))
        (let lp ((i 0))
          (cond
           ((> (+ i pn) rn) "default")
           ((let cmp ((k 0)) (or (fx>= k pn) (and (char=? (string-ref req-line (fx+ i k)) (string-ref pat k)) (cmp (fx+ k 1)))))
            (let scan ((j (+ i pn)))
              (if (or (>= j rn)
                      (char=? (string-ref req-line j) #\space)
                      (char=? (string-ref req-line j) #\&))
                (substring req-line (+ i pn) j)
                (scan (+ j 1)))))
           (else (lp (+ i 1)))))))))

(def (%parse-task-specs raw-ts)
  (if (list? raw-ts)
    (map (lambda (t)
           (let* ((id  (http-json-string t "id" "t"))
                  (mid (http-json-string t "model" "gemma-4-26b-a4b"))
                  (w   (http-json-int t "weight" 6))
                  (pr  (http-json-string t "prompt" id))
                  (ds  (hash-get t "deps"))
                  (vm? (eq? (hash-get t "verified_merge") #t)))
             `((id             . ,id)
               (model          . ,mid)
               (weight         . ,w)
               (prompt         . ,pr)
               (deps           . ,(if (list? ds) ds '()))
               (verified-merge . ,vm?))))
         raw-ts)
    '()))

(def (handle-http-session-audit! gw conn req-line body)
  (let* ((sid   (%extract-session-id-from-req req-line body))
         (aud   (timeline-merkle-audit (.@ gw timeline-store) sid))
         (cstat (proof-cache-stats (.@ gw proof-cache))))
    (if (not aud)
      (http-send-json! conn "404 Not Found"
        (hash ("error" "session_not_found")))
      (let ((ledger-json
              (map (lambda (row)
                     (hash ("turn_idx" (cdr (assq 'turn-idx row)))
                           ("model_id" (cdr (assq 'model-id row)))
                           ("seal" (cdr (assq 'seal row)))
                           ("proof_cert" (cdr (assq 'proof-cert row)))
                           ("merkle_digest" (cdr (assq 'merkle-digest row)))
                           ("verified" (cdr (assq 'verified row)))))
                   (cdr (assq 'turn-ledger aud)))))
        (http-send-json! conn "200 OK"
          (hash ("session_id" (cdr (assq 'session-id aud)))
                ("active_branch" (cdr (assq 'active-branch aud)))
                ("branch_count" (cdr (assq 'branch-count aud)))
                ("node_count" (cdr (assq 'node-count aud)))
                ("edge_count" (cdr (assq 'edge-count aud)))
                ("scc_count" (cdr (assq 'scc-count aud)))
                ("scc_acyclic" (cdr (assq 'scc-acyclic aud)))
                ("acyclic_fast" (cdr (assq 'acyclic-fast aud)))
                ("all_seals_valid" (cdr (assq 'all-seals-valid aud)))
                ("chain_valid" (cdr (assq 'chain-valid aud)))
                ("dag_merkle_root" (cdr (assq 'dag-merkle-root aud)))
                ("active_head_merkle" (cdr (assq 'active-head-merkle aud)))
                ("active_turns" (cdr (assq 'active-turns aud)))
                ("verified_cuts" (cdr (assq 'verified-cuts aud)))
                ("latest_verified_turn" (cdr (assq 'latest-verified-turn aud)))
                ("latest_proof_cert" (cdr (assq 'latest-proof-cert aud)))
                ("proof_cache_hits" (cdr (assq 'hits cstat)))
                ("proof_cache_misses" (cdr (assq 'misses cstat)))
                ("proof_cache_entries" (cdr (assq 'entries cstat)))
                ("turn_ledger" ledger-json)
                ("coord_gpu_mb" 0)))))))

(def (handle-http-session-rollback-verified! gw conn body)
  (let* ((req (http-parse-json body))
         (sid (http-json-string req "session_id" "default"))
         (res (timeline-rollback-to-verified! (.@ gw timeline-store) sid)))
    (if (not res)
      (http-send-json! conn "400 Bad Request"
        (hash ("rolled_back" #f)
              ("error" "no_verified_cut_or_nothing_to_rollback")))
      (http-send-json! conn "200 OK"
        (hash ("rolled_back" #t)
              ("session_id" (cdr (assq 'session-id res)))
              ("active_branch" (cdr (assq 'active-branch res)))
              ("restored_turn" (cdr (assq 'restored-turn res)))
              ("restored_cursor" (cdr (assq 'restored-cursor res)))
              ("restored_proof_cert" (cdr (assq 'restored-proof-cert res)))
              ("dropped_turns" (cdr (assq 'dropped-turns res)))
              ("dirty_cone_nodes" (cdr (assq 'dirty-cone-nodes res)))
              ("dirty_cone_dropped" (cdr (assq 'dirty-cone-dropped res)))
              ("scc_acyclic" (cdr (assq 'scc-acyclic res)))
              ("chain_valid" (cdr (assq 'chain-valid res)))
              ("dag_merkle_root" (cdr (assq 'dag-merkle-root res)))
              ("active_turns" (cdr (assq 'active-turns res)))
              ("verified_cuts" (cdr (assq 'verified-cuts res)))
              ("coord_gpu_mb" 0))))))

(def (handle-http-proof-cache-save! gw conn body)
  (let* ((req  (http-parse-json body))
         (path (http-json-string req "path" ""))
         (res  (and (> (string-length path) 0)
                    (proof-cache-save-disk! (.@ gw proof-cache) path))))
    (if (not res)
      (http-send-json! conn "400 Bad Request"
        (hash ("saved" #f) ("error" "empty_proof_cache_or_invalid_path")))
      (http-send-json! conn "200 OK"
        (hash ("saved" #t)
              ("path" (cdr (assq 'path res)))
              ("entries_saved" (cdr (assq 'entries-saved res)))
              ("envelope_seal" (cdr (assq 'envelope-seal res)))
              ("coord_gpu_mb" 0))))))

(def (handle-http-proof-cache-load! gw conn body)
  (let* ((req  (http-parse-json body))
         (path (http-json-string req "path" ""))
         (res  (and (> (string-length path) 0)
                    (proof-cache-load-disk! (.@ gw proof-cache) path))))
    (if (not res)
      (http-send-json! conn "400 Bad Request"
        (hash ("loaded" #f) ("seal_verified" #f) ("error" "corrupted_or_tampered_proof_ledger")))
      (http-send-json! conn "200 OK"
        (hash ("loaded" #t)
              ("seal_verified" #t)
              ("entries_loaded" (cdr (assq 'entries-loaded res)))
              ("envelope_seal" (cdr (assq 'envelope-seal res)))
              ("coord_gpu_mb" 0))))))

(def (handle-http-session-schedule-plan! gw conn body with-admission!)
  (let* ((req      (http-parse-json body))
         (sid      (http-json-string req "session_id" "sched"))
         (exec?    (eq? (hash-get req "execute") #t))
         (max-toks (max 4 (min 16 (http-json-int req "max_tokens" 6))))
         (specs    (%parse-task-specs (hash-get req "tasks")))
         (plan     (and (pair? specs) (schedule-epistemic-subgraph specs))))
    (if (not plan)
      (http-send-json! conn "400 Bad Request"
        (hash ("scheduled" #f) ("error" "invalid_task_graph")))
      (let* ((order    (cdr (assq 'execution-order plan)))
             (exec-log (if (not exec?)
                         '()
                         (with-admission! gw
                           (lambda ()
                             (let ((store (.@ gw timeline-store))
                                   (plane (.@ gw plane)))
                               (map (lambda (t)
                                      (let* ((mid  (cdr (assq 'model t)))
                                             (slot (if (http-str-contains? (string-downcase mid) "qwen") 2 1))
                                             (pr   (cdr (assq 'prompt t)))
                                             (r    (timeline-step! store plane sid slot mid pr max-toks)))
                                        (hash ("id" (cdr (assq 'id t)))
                                              ("model" mid)
                                              ("cp_weight" (cdr (assq 'cp-weight t)))
                                              ("turn_idx" (cdr (assq 'turn-idx r)))
                                              ("tokens" (cdr (assq 'tokens r)))
                                              ("seal" (cdr (assq 'seal r))))))
                                    order))))))
             (broken-json (map (lambda (e) (hash ("from" (car e)) ("to" (cdr e))))
                               (cdr (assq 'broken-cycle-edges plan))))
             (order-json  (map (lambda (t)
                                 (hash ("id" (cdr (assq 'id t)))
                                       ("model" (cdr (assq 'model t)))
                                       ("weight" (cdr (assq 'weight t)))
                                       ("cp_weight" (cdr (assq 'cp-weight t)))))
                               order)))
        (http-send-json! conn "200 OK"
          (hash ("scheduled" #t)
                ("session_id" sid)
                ("was_cyclic" (cdr (assq 'was-cyclic plan)))
                ("post_break_acyclic" (cdr (assq 'post-break-acyclic plan)))
                ("scc_count_before" (cdr (assq 'scc-count-before plan)))
                ("scc_count_after" (cdr (assq 'scc-count-after plan)))
                ("broken_cycle_count" (cdr (assq 'broken-cycle-count plan)))
                ("broken_cycle_edges" broken-json)
                ("model_switches" (cdr (assq 'model-switches plan)))
                ("execution_order" order-json)
                ("executed_tasks" (length exec-log))
                ("execution_results" exec-log)
                ("max_active_big" (unbox (.@ (.@ gw plane) max-active-big-box)))
                ("coord_gpu_mb" 0)))))))

(def (handle-http-session-verified-workflow! gw conn body with-admission!)
  (with-admission! gw
    (lambda ()
      (let* ((req      (http-parse-json body))
             (sid      (http-json-string req "session_id" "wf"))
             (max-toks (max 4 (min 16 (http-json-int req "max_tokens" 8))))
             (req-vt?  (not (eq? (hash-get req "require_verified_tail") #f)))
             (stream?  (eq? (hash-get req "stream") #t))
             (inj-sk   (max 0 (http-json-int req "inject_sigkill_step" 0)))
             (specs    (%parse-task-specs (hash-get req "tasks")))
             (store    (.@ gw timeline-store))
             (plane    (.@ gw plane))
             (eng      (.@ gw search-eng))
             (pcache   (.@ gw proof-cache)))
        (def (wf->json-hash res)
          (hash ("workflow_ok" #t)
                ("session_id" (cdr (assq 'session-id res)))
                ("was_cyclic" (cdr (assq 'was-cyclic res)))
                ("post_break_acyclic" (cdr (assq 'post-break-acyclic res)))
                ("broken_cycle_count" (cdr (assq 'broken-cycle-count res)))
                ("model_switches" (cdr (assq 'model-switches res)))
                ("tasks_executed" (cdr (assq 'tasks-executed res)))
                ("verified_steps" (cdr (assq 'verified-steps res)))
                ("sysml_subprocs_run" (cdr (assq 'sysml-subprocs-run res)))
                ("cbmc_subprocs_run" (cdr (assq 'cbmc-subprocs-run res)))
                ("proof_cache_hits" (cdr (assq 'proof-cache-hits res)))
                ("parked_reclaimed_mb" (cdr (assq 'parked-reclaimed-mb res)))
                ("sigkill_recovered" (cdr (assq 'sigkill-recovered res)))
                ("worker_pid_before" (cdr (assq 'worker-pid-before res)))
                ("worker_pid_after" (cdr (assq 'worker-pid-after res)))
                ("auto_rollback" (cdr (assq 'auto-rollback res)))
                ("dirty_cone_healed" (cdr (assq 'dirty-cone-healed res)))
                ("final_active_turns" (cdr (assq 'final-active-turns res)))
                ("final_verified_cuts" (cdr (assq 'final-verified-cuts res)))
                ("final_proof_cert" (cdr (assq 'final-proof-cert res)))
                ("final_scc_acyclic" (cdr (assq 'final-scc-acyclic res)))
                ("final_chain_valid" (cdr (assq 'final-chain-valid res)))
                ("final_merkle_root" (cdr (assq 'final-merkle-root res)))
                ("max_active_big" (cdr (assq 'max-active-big res)))
                ("coord_gpu_mb" 0)))
        (if (null? specs)
          (http-send-json! conn "400 Bad Request"
            (hash ("workflow_ok" #f) ("error" "empty_workflow_tasks")))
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
              (unless (unbox disconn?)
                (let ((res (execute-verified-epistemic-workflow!
                             store plane eng pcache sid specs max-toks req-vt?
                             (lambda (kind ev)
                               (cond
                                ((eq? kind 'plan-ready)
                                 (send-sse!
                                   (hash ("object" "workflow.plan_ready")
                                         ("was_cyclic" (cdr (assq 'was-cyclic ev)))
                                         ("broken_cycle_count" (cdr (assq 'broken-cycle-count ev)))
                                         ("post_break_acyclic" (cdr (assq 'post-break-acyclic ev)))
                                         ("task_count" (cdr (assq 'task-count ev))))))
                                ((eq? kind 'task-complete)
                                 (send-sse!
                                   (hash ("object" "workflow.task_complete")
                                         ("id" (cdr (assq 'id ev)))
                                         ("model" (cdr (assq 'model ev)))
                                         ("turn_idx" (cdr (assq 'turn-idx ev))))))
                                ((eq? kind 'task-verified)
                                 (send-sse!
                                   (hash ("object" "workflow.task_verified")
                                         ("id" (cdr (assq 'id ev)))
                                         ("model" (cdr (assq 'model ev)))
                                         ("turn_idx" (cdr (assq 'turn-idx ev)))
                                         ("proof_cert" (cdr (assq 'proof-cert ev)))
                                         ("cache_hits" (cdr (assq 'cache-hits ev)))
                                         ("reclaimed_mb" (cdr (assq 'reclaimed-mb ev))))))
                                ((eq? kind 'worker-recovered)
                                 (send-sse!
                                   (hash ("object" "workflow.worker_recovered")
                                         ("step_id" (cdr (assq 'step-id ev)))
                                         ("old_pid" (cdr (assq 'old-pid ev)))
                                         ("new_pid" (cdr (assq 'new-pid ev)))
                                         ("sigkill_recovered" (cdr (assq 'sigkill-recovered ev))))))
                                ((eq? kind 'auto-rollback)
                                 (send-sse!
                                   (hash ("object" "workflow.auto_rollback")
                                         ("restored_turn" (cdr (assq 'restored-turn ev)))
                                         ("dirty_cone_dropped" (cdr (assq 'dirty-cone-dropped ev)))
                                         ("restored_proof_cert" (cdr (assq 'restored-proof-cert ev)))
                                         ("dag_merkle_root" (cdr (assq 'dag-merkle-root ev))))))))
                             inj-sk)))
                  (if (not res)
                    (send-sse! (hash ("object" "workflow.failed") ("workflow_ok" #f)))
                    (let ((h (wf->json-hash res)))
                      (hash-put! h "object" "workflow.complete")
                      (send-sse! h)))
                  (unless (unbox disconn?)
                    (with-catch void
                      (lambda ()
                        (display "data: [DONE]\n\n" conn)
                        (force-output conn)))))))
            (let ((res (execute-verified-epistemic-workflow!
                         store plane eng pcache sid specs max-toks req-vt? #f inj-sk)))
              (if (not res)
                (http-send-json! conn "400 Bad Request"
                  (hash ("workflow_ok" #f) ("error" "workflow_execution_failed")))
                (http-send-json! conn "200 OK" (wf->json-hash res))))))))))

(def (handle-http-session-diff-snapshots! gw conn body)
  ;; Phase 58 (`REQ-IDWR-55`): Fail-closed cross-PID `WitnessTree` Merkle diff
  ;; over two FNV-1a-sealed on-disk snapshots (or live `session:<id>`).
  (let* ((req    (http-parse-json body))
         (path-a (http-json-string req "path_a" ""))
         (path-b (http-json-string req "path_b" ""))
         (res    (timeline-diff-snapshots (.@ gw timeline-store) path-a path-b)))
    (if (not res)
      (http-send-json! conn "400 Bad Request"
        (hash ("diff_ok" #f) ("error" "snapshot_diff_or_seal_failed")))
      (http-send-json! conn "200 OK"
        (hash ("diff_ok" #t)
              ("source_a" (cdr (assq 'source-a res)))
              ("source_b" (cdr (assq 'source-b res)))
              ("both_seals_valid" (cdr (assq 'both-seals-valid res)))
              ("both_acyclic" (cdr (assq 'both-acyclic res)))
              ("node_count_a" (cdr (assq 'node-count-a res)))
              ("node_count_b" (cdr (assq 'node-count-b res)))
              ("dag_merkle_root_a" (cdr (assq 'dag-merkle-root-a res)))
              ("dag_merkle_root_b" (cdr (assq 'dag-merkle-root-b res)))
              ("identical" (cdr (assq 'identical res)))
              ("witness_tree_diff_used" (cdr (assq 'witness-tree-diff-used res)))
              ("witness_diff_ordinals" (cdr (assq 'witness-diff-ordinals res)))
              ("witness_diff_keys" (cdr (assq 'witness-diff-keys res)))
              ("added_nodes" (cdr (assq 'added-nodes res)))
              ("removed_nodes" (cdr (assq 'removed-nodes res)))
              ("changed_nodes" (cdr (assq 'changed-nodes res)))
              ("changed_proof_certs" (cdr (assq 'changed-proof-certs res)))
              ("total_diff_count" (cdr (assq 'total-diff-count res)))
              ("verified_cuts_a" (cdr (assq 'verified-cuts-a res)))
              ("verified_cuts_b" (cdr (assq 'verified-cuts-b res)))
              ("latest_proof_cert_a" (cdr (assq 'latest-proof-cert-a res)))
              ("latest_proof_cert_b" (cdr (assq 'latest-proof-cert-b res))))))))

(def (handle-http-session-reverify-cone! gw conn body with-admission!)
  ;; Phase 59 (`REQ-IDWR-56`): Incremental Dirty-Cone Selective Re-Verification +
  ;; O(k log N) WitnessTree surgical leaf patching (sync JSON or streaming SSE).
  (with-admission! gw
    (lambda ()
      (let* ((req      (http-parse-json body))
             (sid      (http-json-string req "session_id" "default"))
             (prompt   (http-json-string req "prompt" "Incremental dirty-cone re-verification"))
             (max-toks (max 4 (min 16 (http-json-int req "max_tokens" 8))))
             (exec?    (not (eq? (hash-get req "execute") #f)))
             (stream?  (eq? (hash-get req "stream") #t))
             (raw-s    (hash-get req "seed_keys"))
             (seeds    (cond
                        ((list? raw-s) (filter string? raw-s))
                        ((string? raw-s) (list raw-s))
                        (else '())))
             (store    (.@ gw timeline-store))
             (plane    (.@ gw plane))
             (eng      (.@ gw search-eng))
             (pcache   (.@ gw proof-cache)))
        (def (irev->json-hash res)
          (hash ("reverify_ok" #t)
                ("session_id" (cdr (assq 'session-id res)))
                ("executed" (cdr (assq 'executed res)))
                ("seed_keys" (cdr (assq 'seed-keys res)))
                ("dirty_cone_keys" (cdr (assq 'dirty-cone-keys res)))
                ("dirty_cone_ordinals" (cdr (assq 'dirty-cone-ordinals res)))
                ("dirty_cone_count" (cdr (assq 'dirty-cone-count res)))
                ("clean_preserved_keys" (cdr (assq 'clean-preserved-keys res)))
                ("clean_preserved_count" (cdr (assq 'clean-preserved-count res)))
                ("reverified_steps" (cdr (assq 'reverified-steps res)))
                ("sysml_subprocs_run" (cdr (assq 'sysml-subprocs-run res)))
                ("cbmc_subprocs_run" (cdr (assq 'cbmc-subprocs-run res)))
                ("proof_cache_hits" (cdr (assq 'proof-cache-hits res)))
                ("parked_reclaimed_mb" (cdr (assq 'parked-reclaimed-mb res)))
                ("pre_merkle_root" (cdr (assq 'pre-merkle-root res)))
                ("patched_merkle_root" (cdr (assq 'patched-merkle-root res)))
                ("post_merkle_root" (cdr (assq 'post-merkle-root res)))
                ("witness_diff_ordinals" (cdr (assq 'witness-diff-ordinals res)))
                ("witness_patch_exact" (cdr (assq 'witness-patch-exact res)))
                ("final_proof_cert" (cdr (assq 'final-proof-cert res)))
                ("final_chain_valid" (cdr (assq 'final-chain-valid res)))
                ("final_scc_acyclic" (cdr (assq 'final-scc-acyclic res)))
                ("max_active_big" (cdr (assq 'max-active-big res)))
                ("coord_gpu_mb" 0)))
        (if (null? seeds)
          (http-send-json! conn "400 Bad Request"
            (hash ("reverify_ok" #f) ("error" "empty_or_invalid_seed_keys")))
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
              (unless (unbox disconn?)
                (let ((res (timeline-reverify-dirty-cone!
                             store plane eng pcache sid seeds prompt max-toks exec?
                             (lambda (kind ev)
                               (cond
                                ((eq? kind 'cone-computed)
                                 (send-sse!
                                   (hash ("object" "reverify.cone_computed")
                                         ("dirty_cone_count" (cdr (assq 'dirty-cone-count ev)))
                                         ("clean_preserved_count" (cdr (assq 'clean-preserved-count ev)))
                                         ("dirty_cone_keys" (cdr (assq 'dirty-cone-keys ev)))
                                         ("pre_merkle_root" (cdr (assq 'pre-merkle-root ev))))))
                                ((eq? kind 'step-reverified)
                                 (send-sse!
                                   (hash ("object" "reverify.step_reverified")
                                         ("node_key" (cdr (assq 'node-key ev)))
                                         ("turn_idx" (cdr (assq 'turn-idx ev)))
                                         ("winner_model" (cdr (assq 'winner-model ev)))
                                         ("proof_cert" (cdr (assq 'proof-cert ev)))
                                         ("cache_hits" (cdr (assq 'cache-hits ev)))
                                         ("reclaimed_mb" (cdr (assq 'reclaimed-mb ev)))))))))))
                  (if (not res)
                    (send-sse! (hash ("object" "reverify.failed") ("reverify_ok" #f)))
                    (let ((h (irev->json-hash res)))
                      (hash-put! h "object" "reverify.complete")
                      (send-sse! h)))
                  (unless (unbox disconn?)
                    (with-catch void
                      (lambda ()
                        (display "data: [DONE]\n\n" conn)
                        (force-output conn)))))))
            (let ((res (timeline-reverify-dirty-cone!
                         store plane eng pcache sid seeds prompt max-toks exec?)))
              (if (not res)
                (http-send-json! conn "400 Bad Request"
                  (hash ("reverify_ok" #f) ("error" "dirty_cone_reverify_failed")))
                (http-send-json! conn "200 OK" (irev->json-hash res))))))))))
