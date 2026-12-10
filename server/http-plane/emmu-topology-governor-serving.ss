;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Serving Adapter for ADR-0148:
;;;   Table-Driven Distributed EMMU Control-Plane Route Manifest Convergence,
;;;   Merkle Prefix-Affinity Topology Rebalance & SLA-Prioritized Multi-Tenant
;;;   Evacuation.
;;;
;;; Exposes unified `json-proto` topology governor endpoints on Island-2:
;;;   - `GET  /v1/protocols/topology/telemetry`
;;;   - `POST /v1/protocols/topology/score-affinity`
;;;   - `POST /v1/protocols/topology/evacuate-sla`
;;;   - `POST /v1/protocols/topology/rebalance`

(import (only-in :std/sync/atomic
                 make-atomic-box atomic-box-ref atomic-box-set! memory-order)
        (only-in :std/sync/mutex-guard with-owned-mutex-wait)
        (only-in :tao3k/kontinuum/runtime/residency/serving-manifest-proto
                 proto-protocol-bridge-role-path?)
        :tao3k/kontinuum/runtime/emmu/topology-governor
        :tao3k/kontinuum/runtime/emmu/federated-quorum-reconciler
        :tao3k/kontinuum/runtime/emmu/cluster-quorum-failover
        :tao3k/kontinuum/runtime/emmu/distributed-protocol-bridge
        :tao3k/kontinuum/runtime/emmu/audit-chain-policy-reload
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/server/http-plane/emmu-audit-policy-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-protocol-serving
        :tao3k/kontinuum/server/http-plane/emmu-federated-reconciler-serving
        :tao3k/kontinuum/server/idwr-mesh/cluster-router-policy
        :tao3k/kontinuum/server/delta-strata/dag-sealing)

(export EmmuTopologyGovernorNodeBundle
        EmmuTopologyGovernorNodeBundle?
        EmmuTopologyGovernorNodeBundle-node-id
        EmmuTopologyGovernorNodeBundle-reconciler-bundle
        EmmuTopologyGovernorNodeBundle-governor
        make-emmu-topology-governor-node-bundle
        release-emmu-topology-governor-node-bundle!
        make-emmu-topology-governor-node-dispatcher
        reset-emmu-topology-governor-serving!
        current-emmu-topology-governor
        dispatch-emmu-topology-governor-route)

(def *etg-serving-mu* (make-mutex 'etg-serving-state))
(def *etg-serving-gov-box* (make-atomic-box #f))

(defstruct EmmuTopologyGovernorNodeBundle
  (node-id
   reconciler-bundle
   governor)
  transparent: #t)

(def (%etg-json (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (%etg-ensure-global-gov!)
  (let ((cur (atomic-box-ref *etg-serving-gov-box* (memory-order acquire))))
    (if (TopologyGovernorCoordinator? cur)
      cur
      ;; Resolve upstream bridge & audit controller strictly outside `*etg-serving-mu*`.
      (let* ((br         (current-emmu-distributed-protocol-bridge))
             (audit-ctrl (current-emmu-audit-policy-controller))
             (cluster-id (if (DistributedProtocolBridge? br)
                           (DistributedProtocolBridge-node-id br)
                           "kontinuum-emmu-cluster")))
        (with-owned-mutex-wait *etg-serving-mu*
          (let ((cur2 (atomic-box-ref *etg-serving-gov-box* (memory-order acquire))))
            (if (TopologyGovernorCoordinator? cur2)
              cur2
              (let ((g (make-topology-governor-coordinator
                         cluster-id
                         audit-ctrl: audit-ctrl)))
                (atomic-box-set! *etg-serving-gov-box* g (memory-order release))
                g))))))))

(def (current-emmu-topology-governor)
  (%etg-ensure-global-gov!))

(def (reset-emmu-topology-governor-serving!
       cluster-id: (cluster-id "kontinuum-emmu-cluster"))
  ;; Resolve upstream audit controller strictly outside `*etg-serving-mu*`.
  (let* ((audit-ctrl (current-emmu-audit-policy-controller))
         (g          (make-topology-governor-coordinator
                       cluster-id
                       audit-ctrl: audit-ctrl)))
    (with-owned-mutex-wait *etg-serving-mu*
      (atomic-box-set! *etg-serving-gov-box* g (memory-order release))
      g)))

(def (make-emmu-topology-governor-node-bundle
       node-id
       checkpoint-dir
       cluster-id: (cluster-id "kontinuum-emmu-cluster")
       audit-ctrl: (audit-ctrl #f))
  (let* ((rec-bundle (make-emmu-federated-reconciler-node-bundle
                       node-id checkpoint-dir))
         (gov (make-topology-governor-coordinator
                cluster-id
                audit-ctrl: audit-ctrl)))
    (make-EmmuTopologyGovernorNodeBundle node-id rec-bundle gov)))

(def (release-emmu-topology-governor-node-bundle! bundle)
  (when (EmmuTopologyGovernorNodeBundle? bundle)
    (release-emmu-federated-reconciler-node-bundle!
      (EmmuTopologyGovernorNodeBundle-reconciler-bundle bundle))))

(def (%etg-telemetry->hash gov)
  (let* ((tel (topology-governor-telemetry gov))
         (ref (lambda (k) (let ((p (assoc k tel))) (if p (cdr p) 0))))
         (routes (map (lambda (r)
                        (hash
                          ("method" (car r))
                          ("path" (cadr r))
                          ("tenant_seal" (symbol->string (caddr r)))
                          ("group" (symbol->string (cadddr r)))
                          ("adr" (car (cddddr r)))))
                      (emmu-distributed-control-routes-manifest))))
    (hash
      ("cluster_id" (ref 'cluster-id))
      ("capabilities_mask" (ref 'capabilities-mask))
      ("converged_control_route_count" (ref 'converged-control-route-count))
      ("converged_control_routes" routes)
      ("last_applied_epoch" (ref 'last-applied-epoch))
      ("last_rebalance_ms" (ref 'last-rebalance-ms))
      ("affinity_scores" (ref 'affinity-scores))
      ("sla_plans" (ref 'sla-plans))
      ("sla_admitted_total" (ref 'sla-admitted-total))
      ("sla_deferred_total" (ref 'sla-deferred-total))
      ("rebalance_evals" (ref 'rebalance-evals))
      ("rebalance_triggers" (ref 'rebalance-triggers))
      ("rebalance_rejects" (ref 'rebalance-rejects)))))

(def (%etg-parse-peer-alists raw-peers)
  (if (not (list? raw-peers))
    '()
    (let lp ((xs raw-peers) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let ((h (car xs)))
          (if (not (hash-table? h))
            (lp (cdr xs) acc)
            (let ((spb (rc-opt-exact-int h "shared_prefix_blocks" 0 0 +rc-max-u32+))
                  (tpb (rc-opt-exact-int h "total_prefix_blocks" 1 0 +rc-max-u32+))
                  (fkb (rc-opt-exact-int h "free_kv_blocks" 0 0 +rc-max-u32+))
                  (mkb (rc-opt-exact-int h "min_required_kv_blocks" 1 0 +rc-max-u32+))
                  (act (rc-opt-exact-int h "active_sessions" 0 0 +rc-max-u32+))
                  (mxs (rc-opt-exact-int h "max_sessions" 1 0 +rc-max-u32+))
                  (prt (rc-opt-exact-int h "port" 0 0 +rc-max-port+)))
              (if (rc-any-invalid? (list spb tpb fkb mkb act mxs prt))
                'invalid
                (lp (cdr xs)
                    (cons
                      `((peer-id . ,(or (hash-get h "peer_id") "unknown"))
                        (shared-prefix-blocks . ,spb)
                        (total-prefix-blocks . ,tpb)
                        (free-kv-blocks . ,fkb)
                        (min-required-kv-blocks . ,mkb)
                        (active-sessions . ,act)
                        (max-sessions . ,mxs)
                        (healthy . ,(if (hash-key? h "healthy") (and (hash-get h "healthy") #t) #t))
                        (draining . ,(and (hash-get h "draining") #t))
                        (circuit-open . ,(and (hash-get h "circuit_open") #t))
                        (host . ,(or (hash-get h "host") "127.0.0.1"))
                        (port . ,prt))
                      acc))))))))))

(def (%etg-affinity-record->hash rec)
  (hash
    ("peer_id" (AffinityScoreRecord-peer-id rec))
    ("admitted" (AffinityScoreRecord-admitted? rec))
    ("http_status" (AffinityScoreRecord-http-status rec))
    ("decision" (symbol->string (AffinityScoreRecord-decision rec)))
    ("score_bps" (AffinityScoreRecord-score-bps rec))
    ("prefix_bps" (AffinityScoreRecord-prefix-bps rec))
    ("reason_code" (AffinityScoreRecord-reason-code rec))))

(def (%etg-handle-score-affinity gov body fw-fn)
  (let ((j (tl-parse-json body)))
    (if (not (hash-table? j))
      (%etg-json #f 400 (hash ("error" "invalid-json-body")))
      (let* ((td (hash-get j "tenant_domain"))
             (peers-raw (hash-get j "peers"))
             (aw (rc-opt-exact-int j "affinity_weight_bps" 6000 0 +rc-max-u32+))
             (hw (rc-opt-exact-int j "headroom_weight_bps" 4000 0 +rc-max-u32+)))
        (cond
         ((or (not (exact-integer? td)) (<= td 0))
          (%etg-json #f 403 (hash ("error" "forbidden-zero-tenant"))))
         ((and (procedure? fw-fn) (fw-fn td))
          (%etg-json #f 403 (hash ("error" "tenant-firewall-quarantined"))))
         ((or (not (list? peers-raw)) (null? peers-raw)
              (rc-any-invalid? (list aw hw)))
          (%etg-json #f 400 (hash ("error" "missing-or-invalid-peers"))))
         (else
          (let ((alists (%etg-parse-peer-alists peers-raw)))
            (if (eq? alists 'invalid)
              (%etg-json #f 400 (hash ("error" "invalid-peer-parameter")))
              (let* ((ranked (topology-governor-rank-peers!
                               gov td alists
                               affinity-weight-bps: aw
                               headroom-weight-bps: hw))
                     (best (and (pair? ranked)
                                (AffinityScoreRecord-admitted? (car ranked))
                                (car ranked)))
                     (top-code (if best
                                 200
                                 (if (pair? ranked)
                                   (AffinityScoreRecord-http-status (car ranked))
                                   503))))
                (%etg-json (and best #t) top-code
                           (hash
                             ("tenant_domain" td)
                             ("best_peer_id" (if best (AffinityScoreRecord-peer-id best) ""))
                             ("best_score_bps" (if best (AffinityScoreRecord-score-bps best) 0))
                             ("ranked_peers" (map %etg-affinity-record->hash ranked)))))))))))))

(def (%etg-parse-session-alists raw-sessions)
  (if (not (list? raw-sessions))
    '()
    (let lp ((xs raw-sessions) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let ((h (car xs)))
          (if (not (hash-table? h))
            (lp (cdr xs) acc)
            (let ((sprt (rc-opt-exact-int h "source_port" 0 0 +rc-max-port+))
                  (fep  (rc-opt-exact-int h "fencing_epoch" 1 0 +rc-max-u32+))
                  (qtm  (rc-opt-exact-int h "quorum_term" 1 0 +rc-max-u32+)))
              (if (rc-any-invalid? (list sprt fep qtm))
                'invalid
                (lp (cdr xs)
                    (cons
                      `((session-id . ,(or (hash-get h "session_id") ""))
                        (sla-tier . ,(or (hash-get h "sla_tier") "batch"))
                        (source-host . ,(or (hash-get h "source_host") "127.0.0.1"))
                        (source-port . ,sprt)
                        (ticket-digest-hex . ,(or (hash-get h "ticket_digest_hex") ""))
                        (fencing-epoch . ,fep)
                        (quorum-term . ,qtm)
                        (source-node-id . ,(or (hash-get h "source_node_id") "node-a")))
                      acc))))))))))

(def (%etg-find-alist key val xs)
  (let lp ((rs xs))
    (cond
     ((null? rs) #f)
     ((equal? (let ((p (assoc key (car rs)))) (and p (cdr p))) val) (car rs))
     (else (lp (cdr rs))))))

(def (%etg-execute-live-assignment td plan-id assign sess-alists peer-alists)
  (let* ((sid (cdr (assoc 'session-id assign)))
         (dst-id (cdr (assoc 'target-peer-id assign)))
         (tier (symbol->string (cdr (assoc 'sla-tier assign))))
         (score (cdr (assoc 'affinity-score-bps assign)))
         (sess (%etg-find-alist 'session-id sid sess-alists))
         (peer (%etg-find-alist 'peer-id dst-id peer-alists))
         (src-host (if sess (cdr (assoc 'source-host sess)) "127.0.0.1"))
         (src-port (if sess (cdr (assoc 'source-port sess)) 0))
         (dst-host (if peer (cdr (assoc 'host peer)) "127.0.0.1"))
         (dst-port (if peer (cdr (assoc 'port peer)) 0))
         (ticket-hex (if sess (cdr (assoc 'ticket-digest-hex sess)) ""))
         (term (if sess (cdr (assoc 'quorum-term sess)) 1))
         (src-node (if sess (cdr (assoc 'source-node-id sess)) "node-a")))
    (if (or (<= src-port 0) (<= dst-port 0))
      (hash
        ("session_id" sid)
        ("sla_tier" tier)
        ("target_peer_id" dst-id)
        ("affinity_score_bps" score)
        ("live_executed" #f)
        ("error" "missing-live-endpoints"))
      (let* ((tx-id (string-append plan-id ":" sid))
             (payload (tl-to-json
                        (hash
                          ("tx_id" tx-id)
                          ("session_id" sid)
                          ("tenant_domain" td)
                          ("proposed_term" term)
                          ("cluster_size" 3)
                          ("votes_granted" 2)
                          ("simulate_lost_ack" #t)
                          ("source_node_id" src-node)
                          ("source_host" src-host)
                          ("source_port" src-port)
                          ("ticket_digest_hex" ticket-hex)
                          ("peers"
                           (list (hash ("node_id" dst-id)
                                       ("host" dst-host)
                                       ("port" dst-port)
                                       ("draining" #f)
                                       ("ready" #t)))))))
             (resp (router-backend-http-request
                     `((host . ,src-host) (port . ,src-port))
                     "POST"
                     "/v1/protocols/quorum/failover-orchestrate"
                     payload
                     ""))
             (ok? (and (pair? resp) (let ((p (assoc 'ok resp))) (and p (cdr p)))))
             (st  (if (pair? resp) (let ((p (assoc 'status resp))) (if p (cdr p) 500)) 500))
             (rb  (if (pair? resp) (let ((p (assoc 'body resp))) (if p (cdr p) "")) ""))
             (rj  (and (string? rb) (tl-parse-json rb)))
             (phase (if (hash-table? rj) (or (hash-get rj "phase") "") "")))
        (hash
          ("session_id" sid)
          ("sla_tier" tier)
          ("target_peer_id" dst-id)
          ("affinity_score_bps" score)
          ("live_executed" (and ok? (= st 200)))
          ("http_status" st)
          ("phase" phase))))))

(def (%etg-handle-evacuate-sla gov body fw-fn)
  (let ((j (tl-parse-json body)))
    (if (not (hash-table? j))
      (%etg-json #f 400 (hash ("error" "invalid-json-body")))
      (let* ((td (hash-get j "tenant_domain"))
             (plan-id (or (hash-get j "plan_id") "sla-plan"))
             (sessions-raw (hash-get j "sessions"))
             (peers-raw (hash-get j "peers"))
             (cap-per-peer (rc-opt-exact-int j "capacity_per_peer" 4 1 +rc-max-u32+))
             (reserved-crit (rc-opt-exact-int j "reserved_critical_slots" 0 0 +rc-max-u32+))
             (aw (rc-opt-exact-int j "affinity_weight_bps" 6000 0 +rc-max-u32+))
             (hw (rc-opt-exact-int j "headroom_weight_bps" 4000 0 +rc-max-u32+))
             (exec-live? (and (hash-get j "execute_live") #t)))
        (cond
         ((or (not (exact-integer? td)) (<= td 0))
          (%etg-json #f 403 (hash ("error" "forbidden-zero-tenant"))))
         ((and (procedure? fw-fn) (fw-fn td))
          (%etg-json #f 403 (hash ("error" "tenant-firewall-quarantined"))))
         ((or (not (list? sessions-raw)) (not (list? peers-raw)))
          (%etg-json #f 400 (hash ("error" "missing-sessions-or-peers"))))
         ((rc-any-invalid? (list cap-per-peer reserved-crit aw hw))
          (%etg-json #f 400 (hash ("error" "invalid-topology-parameter"))))
         (else
          (let* ((sess-alists (%etg-parse-session-alists sessions-raw))
                 (peer-alists (%etg-parse-peer-alists peers-raw)))
            (if (or (eq? sess-alists 'invalid) (eq? peer-alists 'invalid))
              (%etg-json #f 400 (hash ("error" "invalid-topology-parameter")))
              (let-values (((admitted? code rec reason-code)
                            (topology-governor-plan-sla-evacuation!
                              gov plan-id td sess-alists peer-alists
                              capacity-per-peer: cap-per-peer
                              reserved-critical-slots: reserved-crit
                              affinity-weight-bps: aw
                              headroom-weight-bps: hw)))
                (let* ((assigns (SlaEvacuationPlanRecord-assignments rec))
                       (assign-hashes
                         (map (lambda (a)
                                (hash
                                  ("session_id" (cdr (assoc 'session-id a)))
                                  ("sla_tier" (symbol->string (cdr (assoc 'sla-tier a))))
                                  ("target_peer_id" (cdr (assoc 'target-peer-id a)))
                                  ("affinity_score_bps" (cdr (assoc 'affinity-score-bps a)))
                                  ("prefix_bps" (cdr (assoc 'prefix-bps a)))))
                              assigns))
                       (live-results
                         (if (and admitted? exec-live?)
                           (map (lambda (a)
                                  (%etg-execute-live-assignment
                                    td plan-id a sess-alists peer-alists))
                                assigns)
                           '())))
                  (%etg-json admitted? code
                             (hash
                               ("plan_id" plan-id)
                               ("tenant_domain" td)
                               ("critical_admitted" (SlaEvacuationPlanRecord-critical-admitted rec))
                               ("interactive_admitted" (SlaEvacuationPlanRecord-interactive-admitted rec))
                               ("batch_admitted" (SlaEvacuationPlanRecord-batch-admitted rec))
                               ("total_deferred" (SlaEvacuationPlanRecord-total-deferred rec))
                               ("reason_code" reason-code)
                               ("assignments" assign-hashes)
                               ("deferred_sessions" (SlaEvacuationPlanRecord-deferred-sessions rec))
                               ("live_results" live-results)))))))))))))

(def (%etg-handle-rebalance gov body fw-fn)
  (let ((j (tl-parse-json body)))
    (if (not (hash-table? j))
      (%etg-json #f 400 (hash ("error" "invalid-json-body")))
      (let* ((td (hash-get j "tenant_domain"))
             (epoch (hash-get j "topology_epoch"))
             (max-l (hash-get j "max_peer_load_bps"))
             (min-l (hash-get j "min_peer_load_bps"))
             (skew-th (rc-opt-exact-int j "skew_threshold_bps" 2000 0 +rc-max-u32+))
             (now-ms (hash-get j "now_ms"))
             (cd-ms (rc-opt-exact-int j "cooldown_ms" 5000 0 +rc-max-ts-ms+))
             (max-mig (rc-opt-exact-int j "max_migrations_per_wave" 4 0 +rc-max-u32+))
             (elig (rc-opt-exact-int j "eligible_sessions" 0 0 +rc-max-u32+))
             (seal (hash-get j "topology_seal_hex")))
        (cond
         ((or (not (exact-integer? td)) (<= td 0))
          (%etg-json #f 403 (hash ("error" "forbidden-zero-tenant"))))
         ((and (procedure? fw-fn) (fw-fn td))
          (%etg-json #f 403 (hash ("error" "tenant-firewall-quarantined"))))
         ((or (not (exact-integer? epoch))
              (not (exact-integer? max-l))
              (not (exact-integer? min-l))
              (not (exact-integer? now-ms))
              (not (string? seal)))
          (%etg-json #f 400 (hash ("error" "missing-rebalance-fields"))))
         ((rc-any-invalid? (list skew-th cd-ms max-mig elig))
          (%etg-json #f 400 (hash ("error" "invalid-rebalance-parameter"))))
         (else
          (let-values (((admitted? code rec)
                        (topology-governor-evaluate-rebalance!
                          gov td epoch max-l min-l skew-th now-ms cd-ms max-mig elig seal)))
            (%etg-json admitted? code
                       (hash
                         ("tenant_domain" td)
                         ("topology_epoch" (TopologyRebalanceRecord-topology-epoch rec))
                         ("action" (symbol->string (TopologyRebalanceRecord-action rec)))
                         ("skew_bps" (TopologyRebalanceRecord-skew-bps rec))
                         ("planned_migrations" (TopologyRebalanceRecord-planned-migrations rec))
                         ("reason_code" (TopologyRebalanceRecord-reason-code rec))
                         ("last_applied_epoch" (topology-governor-last-epoch gov)))))))))))

(def (dispatch-emmu-topology-governor-route
       method path body
       governor: (gov-opt #f)
       firewall-quarantined?-fn: (fw-fn #f))
  (let ((gov (or gov-opt (%etg-ensure-global-gov!))))
    (cond
     ((and (string=? method "GET")
           (string=? path "/v1/protocols/topology/telemetry"))
      (%etg-json #t 200 (%etg-telemetry->hash gov)))
     ((and (string=? method "POST")
           (string=? path "/v1/protocols/topology/score-affinity"))
      (%etg-handle-score-affinity gov body fw-fn))
     ((and (string=? method "POST")
           (string=? path "/v1/protocols/topology/evacuate-sla"))
      (%etg-handle-evacuate-sla gov body fw-fn))
     ((and (string=? method "POST")
           (string=? path "/v1/protocols/topology/rebalance"))
      (%etg-handle-rebalance gov body fw-fn))
     (else #f))))

(def (make-emmu-topology-governor-node-dispatcher
       bundle
       firewall-quarantined?-fn: (fw-fn #f))
  (let ((gov (EmmuTopologyGovernorNodeBundle-governor bundle))
        (rec-disp (make-emmu-federated-reconciler-node-dispatcher
                    (EmmuTopologyGovernorNodeBundle-reconciler-bundle bundle)
                    firewall-quarantined?-fn: fw-fn)))
    (lambda (method path body)
      (if (proto-protocol-bridge-role-path? 'topology path)
        (dispatch-emmu-topology-governor-route
          method path body
          governor: gov
          firewall-quarantined?-fn: fw-fn)
        (rec-disp method path body)))))
