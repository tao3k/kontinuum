;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Modular Sibling: Proof-Ledger, SCC Scheduler & Autonomous Verified
;;; Workflow HTTP/SSE Routes (`server/delimited-control/http-proof-routes.ss`,
;;; auto-discovered by `build.ss --server` via Yuanxu `.get`).
;;;   Uses native Gerbil `:std/encoding/json` exclusively and owns:
;;;     - `GET  /v1/sessions/audit`              - `POST /v1/sessions/rollback-verified`
;;;     - `POST /v1/proof-cache/save`            - `POST /v1/proof-cache/load`
;;;     - `POST /v1/sessions/schedule-plan`      - `POST /v1/sessions/verified-workflow`
;;;     - `POST /v1/sessions/diff-snapshots`     - `POST /v1/sessions/reverify-cone`

(import :std/sync/atomic (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/server/delimited-control/session-timeline
        :tao3k/kontinuum/server/delimited-control/proof-ledger
        :tao3k/kontinuum/server/delimited-control/dag-auto-merge
        :tao3k/kontinuum/server/delimited-control/workflow-engine
        :tao3k/kontinuum/server/delimited-control/incremental-reverify
        :tao3k/kontinuum/server/delimited-control/gateway-dynamic-config
        :tao3k/kontinuum/server/delimited-control/http-agent-routes)

(export
  handle-http-session-audit!
  handle-http-session-rollback-verified!
  handle-http-proof-cache-save!
  handle-http-proof-cache-load!
  handle-http-session-schedule-plan!
  handle-http-session-verified-workflow!
  handle-http-session-diff-snapshots!
  handle-http-session-reverify-cone! http-proof-routes-fault-count reset-http-proof-routes-fault-count!)

(def *http-proof-routes-fault-count* (make-atomic-fxbox 0))
(def (http-proof-routes-fault-count) => :fixnum (atomic-fxbox-ref *http-proof-routes-fault-count* (memory-order acquire)))
(def (reset-http-proof-routes-fault-count!) => :void (atomic-fxbox-set! *http-proof-routes-fault-count* 0 (memory-order release)) (void))
(def (%http-proof-routes-record-fault! _e) (atomic-fxbox-fetch-add! *http-proof-routes-fault-count* 1 (memory-order relaxed)) (void))

(def (%extract-session-id-from-req req-line body)
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      'invalid
      (let ((sid-b (rc-opt-string req "session_id" "")))
        (cond
         ((eq? sid-b 'invalid) 'invalid)
         ((> (string-length sid-b) 0) sid-b)
         (else (rc-query-string req-line "session_id" "default")))))))

(def (%parse-task-specs raw-ts default-model)
  (if (or (not (list? raw-ts))
          (not (string? default-model))
          (fx<= (string-length default-model) 0))
    'invalid
    (let ((eff-default default-model))
      (let lp ((xs raw-ts) (acc '()))
        (cond
         ((null? xs) (reverse acc))
         ((not (hash-table? (car xs))) 'invalid)
         (else
          (let* ((t   (car xs))
                 (id  (rc-opt-string t "id" "t"))
                 (mid (rc-opt-string t "model" eff-default))
               (w   (rc-opt-exact-int t "weight" 6 1 +rc-max-u32+))
               (pr  (if (hash-key? t "prompt")
                      (rc-opt-string t "prompt" "")
                      id))
               (vm? (rc-opt-bool t "verified_merge" #f))
               (ds  (if (hash-key? t "deps")
                      (let ((raw-d (hash-get t "deps")))
                        (if (and (list? raw-d)
                                 (let chk ((ys raw-d))
                                   (or (null? ys) (and (string? (car ys)) (chk (cdr ys))))))
                          raw-d
                          'invalid))
                      '())))
          (if (rc-any-invalid? (list id mid w pr vm? ds))
            'invalid
            (lp (cdr xs)
                (cons `((id             . ,id)
                        (model          . ,mid)
                        (weight         . ,w)
                        (prompt         . ,pr)
                        (deps           . ,ds)
                        (verified-merge . ,vm?))
                      acc))))))))))

(def (handle-http-session-audit! gw conn req-line body)
  (let ((sid (%extract-session-id-from-req req-line body)))
    (if (eq? sid 'invalid)
      (http-send-json! conn "400 Bad Request" (hash ("error" "invalid-audit-request")))
      (let* ((aud   (timeline-merkle-audit (.@ gw timeline-store) sid))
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
                    ("coord_gpu_mb" 0)))))))))

(def (handle-http-session-rollback-verified! gw conn body)
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      (http-send-json! conn "400 Bad Request" (hash ("rolled_back" #f) ("error" "invalid-json-body")))
      (let ((sid (rc-opt-string req "session_id" "default")))
        (if (eq? sid 'invalid)
          (http-send-json! conn "400 Bad Request" (hash ("rolled_back" #f) ("error" "invalid-session-id")))
          (let ((res (timeline-rollback-to-verified! (.@ gw timeline-store) sid)))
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
                      ("coord_gpu_mb" 0))))))))))

(def (handle-http-proof-cache-save! gw conn body)
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      (http-send-json! conn "400 Bad Request" (hash ("saved" #f) ("error" "invalid-json-body")))
      (let ((path (rc-opt-string req "path" "")))
        (if (eq? path 'invalid)
          (http-send-json! conn "400 Bad Request" (hash ("saved" #f) ("error" "invalid-path")))
          (let ((res (and (> (string-length path) 0)
                          (proof-cache-save-disk! (.@ gw proof-cache) path))))
            (if (not res)
              (http-send-json! conn "400 Bad Request"
                (hash ("saved" #f) ("error" "empty_proof_cache_or_invalid_path")))
              (http-send-json! conn "200 OK"
                (hash ("saved" #t)
                      ("path" (cdr (assq 'path res)))
                      ("entries_saved" (cdr (assq 'entries-saved res)))
                      ("envelope_seal" (cdr (assq 'envelope-seal res)))
                      ("coord_gpu_mb" 0))))))))))

(def (handle-http-proof-cache-load! gw conn body)
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      (http-send-json! conn "400 Bad Request"
        (hash ("loaded" #f) ("seal_verified" #f) ("error" "invalid-json-body")))
      (let ((path (rc-opt-string req "path" "")))
        (if (eq? path 'invalid)
          (http-send-json! conn "400 Bad Request"
            (hash ("loaded" #f) ("seal_verified" #f) ("error" "invalid-path")))
          (let ((res (and (> (string-length path) 0)
                          (proof-cache-load-disk! (.@ gw proof-cache) path))))
            (if (not res)
              (http-send-json! conn "400 Bad Request"
                (hash ("loaded" #f) ("seal_verified" #f) ("error" "corrupted_or_tampered_proof_ledger")))
              (http-send-json! conn "200 OK"
                (hash ("loaded" #t)
                      ("seal_verified" #t)
                      ("entries_loaded" (cdr (assq 'entries-loaded res)))
                      ("envelope_seal" (cdr (assq 'envelope-seal res)))
                      ("coord_gpu_mb" 0))))))))))

(def (handle-http-session-schedule-plan! gw conn body with-admission!)
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      (http-send-json! conn "400 Bad Request" (hash ("scheduled" #f) ("error" "invalid-json-body")))
      (let* ((sid     (rc-opt-string req "session_id" "sched"))
             (exec?   (rc-opt-bool req "execute" #f))
             (raw-max (rc-opt-exact-int req "max_tokens" 6 1 +rc-max-u32+))
             (specs   (%parse-task-specs (hash-get req "tasks")
                                         (delimited-gateway-default-model-id gw))))
        (if (rc-any-invalid? (list sid exec? raw-max specs))
          (http-send-json! conn "400 Bad Request"
            (hash ("scheduled" #f) ("error" "invalid-schedule-plan-parameter")))
          (let* ((max-toks (max 4 (min 16 raw-max)))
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
                        ("max_active_big" (atomic-box-ref (.@ (.@ gw plane) max-active-big-box)))
                        ("coord_gpu_mb" 0)))))))))))

(def (handle-http-session-verified-workflow! gw conn body with-admission!)
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      (http-send-json! conn "400 Bad Request" (hash ("workflow_ok" #f) ("error" "invalid-json-body")))
      (let* ((sid     (rc-opt-string req "session_id" "wf"))
             (raw-max (rc-opt-exact-int req "max_tokens" 8 1 +rc-max-u32+))
             (req-vt? (rc-opt-bool req "require_verified_tail" #t))
             (stream? (rc-opt-bool req "stream" #f))
             (inj-sk  (rc-opt-exact-int req "inject_sigkill_step" 0 0 +rc-max-u32+))
             (specs   (%parse-task-specs (hash-get req "tasks")
                                         (delimited-gateway-default-model-id gw))))
        (cond
         ((rc-any-invalid? (list sid raw-max req-vt? stream? inj-sk specs))
          (http-send-json! conn "400 Bad Request"
            (hash ("workflow_ok" #f) ("error" "invalid-workflow-parameter"))))
         ((null? specs)
          (http-send-json! conn "400 Bad Request"
            (hash ("workflow_ok" #f) ("error" "empty_workflow_tasks"))))
         (else
          (with-admission! gw
            (lambda ()
              (let* ((max-toks (max 4 (min 16 raw-max)))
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
                (if stream?
                  (let ((disconn? (make-atomic-box #f)))
                    (def (send-sse! obj)
                      (unless (atomic-box-ref disconn?)
                        (with-catch
                          (lambda (_e) (%http-proof-routes-record-fault! _e) (atomic-box-try-set-once! disconn? #t))
                          (lambda () (http-send-sse-json! conn obj)))))
                    (with-catch
                      (lambda (_e) (%http-proof-routes-record-fault! _e) (atomic-box-set! disconn? #t))
                      (lambda ()
                        (display (string-append "HTTP/1.1 200 OK\r\n"
                                                "Content-Type: text/event-stream\r\n"
                                                "Cache-Control: no-cache\r\n"
                                                "Connection: close\r\n\r\n")
                                 conn)
                        (force-output conn)))
                    (unless (atomic-box-ref disconn?)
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
                        (unless (atomic-box-ref disconn?)
                          (with-catch %http-proof-routes-record-fault!
                            (lambda ()
                              (display "data: [DONE]\n\n" conn)
                              (force-output conn)))))))
                  (let ((res (execute-verified-epistemic-workflow!
                               store plane eng pcache sid specs max-toks req-vt? #f inj-sk)))
                    (if (not res)
                      (http-send-json! conn "400 Bad Request"
                        (hash ("workflow_ok" #f) ("error" "workflow_execution_failed")))
                      (http-send-json! conn "200 OK" (wf->json-hash res))))))))))))))

(def (handle-http-session-diff-snapshots! gw conn body)
  ;; (`REQ-IDWR-55`): Fail-closed cross-PID `WitnessTree` Merkle diff
  ;; over two FNV-1a-sealed on-disk snapshots (or live `session:<id>`).
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      (http-send-json! conn "400 Bad Request" (hash ("diff_ok" #f) ("error" "invalid-json-body")))
      (let* ((path-a (rc-opt-string req "path_a" ""))
             (path-b (rc-opt-string req "path_b" "")))
        (if (rc-any-invalid? (list path-a path-b))
          (http-send-json! conn "400 Bad Request"
            (hash ("diff_ok" #f) ("error" "invalid-diff-snapshots-parameter")))
          (let ((res (timeline-diff-snapshots (.@ gw timeline-store) path-a path-b)))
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
                      ("latest_proof_cert_b" (cdr (assq 'latest-proof-cert-b res))))))))))))

(def (handle-http-session-reverify-cone! gw conn body with-admission!)
  ;; (`REQ-IDWR-56`): Incremental Dirty-Cone Selective Re-Verification +
  ;; O(k log N) WitnessTree surgical leaf patching (sync JSON or streaming SSE).
  (let ((req (http-parse-json-strict body)))
    (if (not req)
      (http-send-json! conn "400 Bad Request" (hash ("reverify_ok" #f) ("error" "invalid-json-body")))
      (let* ((sid     (rc-opt-string req "session_id" "default"))
             (prompt  (rc-opt-string req "prompt" "Incremental dirty-cone re-verification"))
             (raw-max (rc-opt-exact-int req "max_tokens" 8 1 +rc-max-u32+))
             (exec?   (rc-opt-bool req "execute" #t))
             (stream? (rc-opt-bool req "stream" #f))
             (raw-s   (hash-get req "seed_keys"))
             (seeds   (cond
                       ((and (list? raw-s)
                             (pair? raw-s)
                             (let chk ((xs raw-s))
                               (or (null? xs)
                                   (and (string? (car xs)) (fx> (string-length (car xs)) 0)
                                        (chk (cdr xs))))))
                        raw-s)
                       ((and (string? raw-s) (fx> (string-length raw-s) 0))
                        (list raw-s))
                       (else 'invalid))))
        (if (rc-any-invalid? (list sid prompt raw-max exec? stream? seeds))
          (http-send-json! conn "400 Bad Request"
            (hash ("reverify_ok" #f) ("error" "empty_or_invalid_seed_keys")))
          (with-admission! gw
            (lambda ()
              (let* ((max-toks (max 4 (min 16 raw-max)))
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
                (if stream?
                  (let ((disconn? (make-atomic-box #f)))
                    (def (send-sse! obj)
                      (unless (atomic-box-ref disconn?)
                        (with-catch
                          (lambda (_e) (%http-proof-routes-record-fault! _e) (atomic-box-try-set-once! disconn? #t))
                          (lambda () (http-send-sse-json! conn obj)))))
                    (with-catch
                      (lambda (_e) (%http-proof-routes-record-fault! _e) (atomic-box-set! disconn? #t))
                      (lambda ()
                        (display (string-append "HTTP/1.1 200 OK\r\n"
                                                "Content-Type: text/event-stream\r\n"
                                                "Cache-Control: no-cache\r\n"
                                                "Connection: close\r\n\r\n")
                                 conn)
                        (force-output conn)))
                    (unless (atomic-box-ref disconn?)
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
                        (unless (atomic-box-ref disconn?)
                          (with-catch %http-proof-routes-record-fault!
                            (lambda ()
                              (display "data: [DONE]\n\n" conn)
                              (force-output conn)))))))
                  (let ((res (timeline-reverify-dirty-cone!
                               store plane eng pcache sid seeds prompt max-toks exec?)))
                    (if (not res)
                      (http-send-json! conn "400 Bad Request"
                        (hash ("reverify_ok" #f) ("error" "dirty_cone_reverify_failed")))
                      (http-send-json! conn "200 OK" (irev->json-hash res)))))))))))))
