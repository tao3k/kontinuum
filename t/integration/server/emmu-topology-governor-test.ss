;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 3-Node Isolated Loopback TCP Actor-Fanout Integration Suite for ADR-0148:
;;;   Table-Driven Distributed EMMU Control-Plane Route Manifest Convergence,
;;;   Merkle Prefix-Affinity Topology Rebalance & SLA-Prioritized Multi-Tenant
;;;   Evacuation (`Runtime.emmu +manifest-converged-topology`).

(import :std/test
        :tao3k/kontinuum/runtime/residency/topology-governor
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/registry
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        :tao3k/kontinuum/server/http-plane/emmu-distributed-handoff-serving
        :tao3k/kontinuum/server/http-plane/emmu-cluster-quorum-serving
        :tao3k/kontinuum/server/http-plane/emmu-federated-reconciler-serving
        :tao3k/kontinuum/server/http-plane/emmu-topology-governor-serving)

(export emmu-topology-governor-test)

(def (%make-isolated-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 4))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    8 4 77 "policy-adr0148" "base-model"
                    slack-budget-us: 25000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      77 "policy-adr0148" "base-model" "target-model"
                      cbank coord tbl)))
        env))))

(def (%start-node node-id ckpt-dir cluster-id audit-ctrl)
  (let* ((wt (new-async-microkernel-wave-table (%make-isolated-env)))
         (bundle (make-emmu-topology-governor-node-bundle
                   node-id ckpt-dir
                   cluster-id: cluster-id
                   audit-ctrl: audit-ctrl))
         (disp (make-emmu-topology-governor-node-dispatcher bundle))
         (gw   (new-unified-serving-gateway wt emmu-dispatcher: disp))
         (lst  (start-unified-serving-http-listener! gw port: 0)))
    (values bundle lst (unified-serving-http-listener-port lst))))

(def (%http-req port method path (body ""))
  (let* ((resp (router-backend-http-request
                 `((host . "127.0.0.1") (port . ,port))
                 method path body ""))
         (st (let ((p (assoc 'status resp))) (if p (cdr p) 500)))
         (rb (let ((p (assoc 'body resp))) (if p (cdr p) ""))))
    (values st rb (and (string? rb) (tl-parse-json rb)))))

(def (%seed-source-session! bundle sid td)
  (let* ((rb (EmmuTopologyGovernorNodeBundle-reconciler-bundle bundle))
         (qb (EmmuFederatedReconcilerNodeBundle-quorum-bundle rb))
         (hb (EmmuClusterQuorumNodeBundle-handoff-bundle qb)))
    (distributed-handoff-mesh-register-owned!
      (EmmuDistributedNodeBundle-mesh hb) sid td epoch: 1)))

(def (%flip-hex-char hex)
  (let ((c (string-ref hex 0)))
    (string-append (if (char=? c #\0) "1" "0") (substring hex 1 (string-length hex)))))

(def emmu-topology-governor-test
  (test-suite "ADR-0148 Table-Driven Control-Plane Convergence, Merkle Prefix-Affinity & SLA Evacuation"

    (test-case "1. Plane-1 capabilities, 7-level json-proto profile & 13-route converged manifest"
      (check (topology-governor-caps) => 31)
      (check (emmu-has-topology-governor?) => #t)
      (check (>= (length (emmu-distributed-control-routes-manifest)) 13) => #t)
      (check (emmu-distributed-control-primary-route? "GET" "/v1/protocols/topology/telemetry") => #t)
      (check (emmu-distributed-control-primary-route? "POST" "/v1/protocols/topology/score-affinity") => #t)
      (check (emmu-distributed-control-primary-route? "POST" "/v1/protocols/topology/evacuate-sla") => #t)
      (check (emmu-distributed-control-primary-route? "POST" "/v1/protocols/topology/rebalance") => #t)
      (check (emmu-distributed-control-primary-route? "POST" "/v1/protocols/quorum/lease") => #t)
      (check (emmu-distributed-control-primary-route? "POST" "/v1/protocols/reconcile/split-brain") => #t)
      (check (emmu-distributed-control-primary-route? "POST" "/v1/protocols/topology/evil") => #f)
      (check (emmu-distributed-control-path-group "/v1/protocols/quorum/lease") => 'quorum)
      (check (emmu-distributed-control-path-group "/v1/protocols/reconcile/split-brain") => 'reconcile)
      (check (emmu-distributed-control-path-group "/v1/protocols/topology/rebalance") => 'topology)
      ;; 7-level json-proto inheritance in protocol-registry
      (let* ((reg (make-protocol-registry))
             (ids (protocol-registry-ids reg))
             (item (protocol-registry-item-json reg "kontinuum-emmu-topology-governor-v1")))
        (check (>= (length ids) 10) => #t)
        (check (and (member "kontinuum-emmu-topology-governor-v1" ids) #t) => #t)
        (check (hash-get item "extends") => "kontinuum-emmu-federated-reconciler-v1")))

    (test-case "2. Live 3-node loopback TCP: affinity scoring, SLA live failover, rebalance hysteresis & audit chain"
      (let* ((pid (number->string (##os-getpid)))
             (dir-a (string-append "/tmp/kont-adr0148-node-a-" pid))
             (dir-b (string-append "/tmp/kont-adr0148-node-b-" pid))
             (dir-c (string-append "/tmp/kont-adr0148-node-c-" pid))
             (cluster-id "kont-cluster-adr0148")
             (audit-ctrl (make-audit-chain-policy-controller
                           (string-append "/tmp/kont-adr0148-audit-" pid))))
        (let-values (((b-a l-a p-a) (%start-node "node-a" dir-a cluster-id audit-ctrl))
                     ((b-b l-b p-b) (%start-node "node-b" dir-b cluster-id audit-ctrl))
                     ((b-c l-c p-c) (%start-node "node-c" dir-c cluster-id audit-ctrl)))
          (try
            ;; 2a. Telemetry & route-table convergence + path smuggling 404 + zero-tenant 403
            (let-values (((st _b j) (%http-req p-a "GET" "/v1/protocols/topology/telemetry")))
              (check st => 200)
              (check (hash-get j "capabilities_mask") => 31)
              (check (>= (hash-get j "converged_control_route_count") 13) => #t)
              (check (>= (length (hash-get j "converged_control_routes")) 13) => #t))
            (let-values (((st _b _j) (%http-req p-a "GET" "/v1/protocols/topology/telemetry/smuggle")))
              (check st => 404))
            (let-values (((st _b _j) (%http-req p-a "POST" "/v1/protocols/topology/score-affinity"
                                                (tl-to-json (hash ("tenant_domain" 0) ("peers" '()))))))
              (check st => 403))

            ;; 2b. Merkle prefix-affinity ranking: node-b (9/10 shared) > node-c (2/10 shared); draining peer 503
            (let-values (((st _b j)
                          (%http-req p-a "POST" "/v1/protocols/topology/score-affinity"
                            (tl-to-json
                              (hash
                                ("tenant_domain" 42)
                                ("affinity_weight_bps" 6000)
                                ("headroom_weight_bps" 4000)
                                ("peers"
                                 (list
                                   (hash ("peer_id" "node-c") ("shared_prefix_blocks" 2) ("total_prefix_blocks" 10)
                                         ("free_kv_blocks" 16) ("min_required_kv_blocks" 4)
                                         ("active_sessions" 1) ("max_sessions" 4)
                                         ("healthy" #t) ("draining" #f) ("circuit_open" #f))
                                   (hash ("peer_id" "node-b") ("shared_prefix_blocks" 9) ("total_prefix_blocks" 10)
                                         ("free_kv_blocks" 16) ("min_required_kv_blocks" 4)
                                         ("active_sessions" 1) ("max_sessions" 4)
                                         ("healthy" #t) ("draining" #f) ("circuit_open" #f))
                                   (hash ("peer_id" "node-drain") ("shared_prefix_blocks" 10) ("total_prefix_blocks" 10)
                                         ("free_kv_blocks" 16) ("min_required_kv_blocks" 4)
                                         ("active_sessions" 0) ("max_sessions" 4)
                                         ("healthy" #t) ("draining" #t) ("circuit_open" #f)))))))))
              (check st => 200)
              (check (hash-get j "best_peer_id") => "node-b")
              (check (> (hash-get j "best_score_bps") 8000) => #t)
              (let ((rp (hash-get j "ranked_peers")))
                (check (length rp) => 3)
                (check (hash-get (car rp) "peer_id") => "node-b")
                (check (hash-get (caddr rp) "http_status") => 503)))

            ;; Bad weight sum -> 400
            (let-values (((st _b _j)
                          (%http-req p-a "POST" "/v1/protocols/topology/score-affinity"
                            (tl-to-json
                              (hash
                                ("tenant_domain" 42)
                                ("affinity_weight_bps" 7000)
                                ("headroom_weight_bps" 5000)
                                ("peers"
                                 (list (hash ("peer_id" "node-b") ("shared_prefix_blocks" 5) ("total_prefix_blocks" 10)
                                             ("free_kv_blocks" 8) ("min_required_kv_blocks" 2)
                                             ("active_sessions" 0) ("max_sessions" 4)))))))))
              (check st => 400))

            ;; 2c. Strict 3-tier SLA evacuation with critical reservation shield under batch flood
            (let-values (((st _b j)
                          (%http-req p-a "POST" "/v1/protocols/topology/evacuate-sla"
                            (tl-to-json
                              (hash
                                ("plan_id" "plan-sla-shield")
                                ("tenant_domain" 42)
                                ("capacity_per_peer" 3)
                                ("reserved_critical_slots" 2)
                                ("execute_live" #f)
                                ("peers"
                                 (list
                                   (hash ("peer_id" "node-b") ("shared_prefix_blocks" 9) ("total_prefix_blocks" 10)
                                         ("free_kv_blocks" 16) ("min_required_kv_blocks" 2)
                                         ("active_sessions" 0) ("max_sessions" 4))
                                   (hash ("peer_id" "node-c") ("shared_prefix_blocks" 3) ("total_prefix_blocks" 10)
                                         ("free_kv_blocks" 16) ("min_required_kv_blocks" 2)
                                         ("active_sessions" 0) ("max_sessions" 4))))
                                ("sessions"
                                 (list
                                   (hash ("session_id" "s-batch-1") ("sla_tier" "batch"))
                                   (hash ("session_id" "s-batch-2") ("sla_tier" "batch"))
                                   (hash ("session_id" "s-batch-3") ("sla_tier" "batch"))
                                   (hash ("session_id" "s-batch-4") ("sla_tier" "batch"))
                                   (hash ("session_id" "s-batch-5") ("sla_tier" "batch"))
                                   (hash ("session_id" "s-batch-6") ("sla_tier" "batch"))
                                   (hash ("session_id" "s-inter-1") ("sla_tier" "interactive"))
                                   (hash ("session_id" "s-crit-1")  ("sla_tier" "critical")))))))))
              ;; totalCap = 6, reservedCrit = 2, req = (crit=1, inter=1, batch=6) => total=8
              ;; critFloor = max(1, 2) = 2 => nonCritCap = 4 => crit=1, inter=1, batch=3, deferred=3
              (check st => 200)
              (check (hash-get j "critical_admitted") => 1)
              (check (hash-get j "interactive_admitted") => 1)
              (check (hash-get j "batch_admitted") => 3)
              (check (hash-get j "total_deferred") => 3)
              (check (+ (hash-get j "critical_admitted")
                        (hash-get j "interactive_admitted")
                        (hash-get j "batch_admitted")
                        (hash-get j "total_deferred")) => 8)
              ;; First assignment must be critical session placed on highest-affinity node-b!
              (let ((first-a (car (hash-get j "assignments"))))
                (check (hash-get first-a "session_id") => "s-crit-1")
                (check (hash-get first-a "sla_tier") => "critical")
                (check (hash-get first-a "target_peer_id") => "node-b")))

            ;; 2d. Live 3-node loopback TCP SLA-ordered Merkle-affinity failover (execute_live: #t)
            (%seed-source-session! b-a "live-crit-s1" 42)
            (%seed-source-session! b-a "live-inter-s2" 42)
            (let-values (((dst _db dj)
                          (%http-req p-a "POST" "/v1/emmu/sessions/durable-stream/drain/begin"
                            (tl-to-json (hash ("tenant_domain" 42))))))
              (check dst => 200)
              (let ((ticket-seal (or (hash-get dj "ticket_seal_sha256") "")))
                (check (= (string-length ticket-seal) 64) => #t)
                (let-values (((st _b j)
                              (%http-req p-a "POST" "/v1/protocols/topology/evacuate-sla"
                                (tl-to-json
                                  (hash
                                    ("plan_id" "plan-live-tcp")
                                    ("tenant_domain" 42)
                                    ("capacity_per_peer" 1)
                                    ("reserved_critical_slots" 1)
                                    ("execute_live" #t)
                                    ("peers"
                                     (list
                                       (hash ("peer_id" "node-b") ("host" "127.0.0.1") ("port" p-b)
                                             ("shared_prefix_blocks" 10) ("total_prefix_blocks" 10)
                                             ("free_kv_blocks" 16) ("min_required_kv_blocks" 2)
                                             ("active_sessions" 0) ("max_sessions" 4))
                                       (hash ("peer_id" "node-c") ("host" "127.0.0.1") ("port" p-c)
                                             ("shared_prefix_blocks" 2) ("total_prefix_blocks" 10)
                                             ("free_kv_blocks" 16) ("min_required_kv_blocks" 2)
                                             ("active_sessions" 0) ("max_sessions" 4))))
                                    ("sessions"
                                     (list
                                       (hash ("session_id" "live-inter-s2") ("sla_tier" "interactive")
                                             ("source_host" "127.0.0.1") ("source_port" p-a)
                                             ("source_node_id" "node-a") ("ticket_digest_hex" ticket-seal)
                                             ("fencing_epoch" 2) ("quorum_term" 1))
                                       (hash ("session_id" "live-crit-s1") ("sla_tier" "critical")
                                             ("source_host" "127.0.0.1") ("source_port" p-a)
                                             ("source_node_id" "node-a") ("ticket_digest_hex" ticket-seal)
                                             ("fencing_epoch" 2) ("quorum_term" 1)))))))))
                  (check st => 200)
                  (check (hash-get j "critical_admitted") => 1)
                  (check (hash-get j "interactive_admitted") => 1)
                  (let ((lr (hash-get j "live_results")))
                    (check (length lr) => 2)
                    ;; Critical session migrated first to highest-affinity node-b and committed live!
                    (check (hash-get (car lr) "session_id") => "live-crit-s1")
                    (check (hash-get (car lr) "target_peer_id") => "node-b")
                    (check (hash-get (car lr) "live_executed") => #t)
                    (check (hash-get (car lr) "phase") => "committed")
                    ;; Interactive session migrated second to node-c and committed live!
                    (check (hash-get (cadr lr) "session_id") => "live-inter-s2")
                    (check (hash-get (cadr lr) "target_peer_id") => "node-c")
                    (check (hash-get (cadr lr) "live_executed") => #t)
                    (check (hash-get (cadr lr) "phase") => "committed")))))

            ;; Zero healthy peers -> 503 deferring all
            (let-values (((st _b j)
                          (%http-req p-a "POST" "/v1/protocols/topology/evacuate-sla"
                            (tl-to-json
                              (hash
                                ("plan_id" "plan-zero-healthy")
                                ("tenant_domain" 42)
                                ("capacity_per_peer" 2)
                                ("peers"
                                 (list (hash ("peer_id" "node-b") ("shared_prefix_blocks" 5) ("total_prefix_blocks" 10)
                                             ("free_kv_blocks" 8) ("min_required_kv_blocks" 2)
                                             ("active_sessions" 0) ("max_sessions" 4) ("draining" #t))))
                                ("sessions"
                                 (list (hash ("session_id" "s-1") ("sla_tier" "critical")))))))))
              (check st => 503)
              (check (hash-get j "total_deferred") => 1))

            ;; 2e. Hysteresis rebalance: tampered seal 422, below-skew NOOP, trigger REBALANCE, stale epoch 409, cooldown COOLDOWN
            (let* ((seal1 (topology-governor-compute-seal 42 1 6000 5000 8 cluster-id))
                   (bad-seal (%flip-hex-char seal1)))
              ;; Tampered seal -> 422
              (let-values (((st _b j)
                            (%http-req p-a "POST" "/v1/protocols/topology/rebalance"
                              (tl-to-json
                                (hash ("tenant_domain" 42) ("topology_epoch" 1)
                                      ("max_peer_load_bps" 6000) ("min_peer_load_bps" 5000)
                                      ("skew_threshold_bps" 2000) ("now_ms" 10000) ("cooldown_ms" 5000)
                                      ("max_migrations_per_wave" 4) ("eligible_sessions" 8)
                                      ("topology_seal_hex" bad-seal))))))
                (check st => 422)
                (check (hash-get j "action") => "reject"))
              ;; Valid seal, skew 1000 < 2000 -> 200 NOOP
              (let-values (((st _b j)
                            (%http-req p-a "POST" "/v1/protocols/topology/rebalance"
                              (tl-to-json
                                (hash ("tenant_domain" 42) ("topology_epoch" 1)
                                      ("max_peer_load_bps" 6000) ("min_peer_load_bps" 5000)
                                      ("skew_threshold_bps" 2000) ("now_ms" 10000) ("cooldown_ms" 5000)
                                      ("max_migrations_per_wave" 4) ("eligible_sessions" 8)
                                      ("topology_seal_hex" seal1))))))
                (check st => 200)
                (check (hash-get j "action") => "noop")
                (check (hash-get j "planned_migrations") => 0))
              ;; Replay stale epoch 1 -> 409
              (let-values (((st _b j)
                            (%http-req p-a "POST" "/v1/protocols/topology/rebalance"
                              (tl-to-json
                                (hash ("tenant_domain" 42) ("topology_epoch" 1)
                                      ("max_peer_load_bps" 6000) ("min_peer_load_bps" 5000)
                                      ("skew_threshold_bps" 2000) ("now_ms" 11000) ("cooldown_ms" 5000)
                                      ("max_migrations_per_wave" 4) ("eligible_sessions" 8)
                                      ("topology_seal_hex" seal1))))))
                (check st => 409)
                (check (hash-get j "action") => "reject"))
              ;; Epoch 2, skew 6000 >= 2000, elapsed 10000 >= 5000 -> 200 REBALANCE (bounded to 4 of 10)
              (let ((seal2 (topology-governor-compute-seal 42 2 8500 2500 10 cluster-id)))
                (let-values (((st _b j)
                              (%http-req p-a "POST" "/v1/protocols/topology/rebalance"
                                (tl-to-json
                                  (hash ("tenant_domain" 42) ("topology_epoch" 2)
                                        ("max_peer_load_bps" 8500) ("min_peer_load_bps" 2500)
                                        ("skew_threshold_bps" 2000) ("now_ms" 10000) ("cooldown_ms" 5000)
                                        ("max_migrations_per_wave" 4) ("eligible_sessions" 10)
                                        ("topology_seal_hex" seal2))))))
                  (check st => 200)
                  (check (hash-get j "action") => "rebalance")
                  (check (hash-get j "skew_bps") => 6000)
                  (check (hash-get j "planned_migrations") => 4)))
              ;; Epoch 3, inside cooldown (12000 - 10000 = 2000 < 5000) -> 200 COOLDOWN
              (let ((seal3 (topology-governor-compute-seal 42 3 9000 2000 10 cluster-id)))
                (let-values (((st _b j)
                              (%http-req p-a "POST" "/v1/protocols/topology/rebalance"
                                (tl-to-json
                                  (hash ("tenant_domain" 42) ("topology_epoch" 3)
                                        ("max_peer_load_bps" 9000) ("min_peer_load_bps" 2000)
                                        ("skew_threshold_bps" 2000) ("now_ms" 12000) ("cooldown_ms" 5000)
                                        ("max_migrations_per_wave" 4) ("eligible_sessions" 10)
                                        ("topology_seal_hex" seal3))))))
                  (check st => 200)
                  (check (hash-get j "action") => "cooldown")
                  (check (hash-get j "planned_migrations") => 0))))

            ;; 2f. Audit chain intact
            (let ((ver (verify-emmu-audit-chain audit-ctrl)))
              (check (cdr (assq 'valid? ver)) => #t)
              (check (cdr (assq 'http-status ver)) => 200))

            (finally
              (stop-unified-serving-http-listener! l-a)
              (stop-unified-serving-http-listener! l-b)
              (stop-unified-serving-http-listener! l-c)
              (release-emmu-topology-governor-node-bundle! b-a)
              (release-emmu-topology-governor-node-bundle! b-b)
              (release-emmu-topology-governor-node-bundle! b-c))))))

    (test-case "3. 8-thread Actor-Fanout 200-op concurrency stress on TopologyGovernorCoordinator"
      (let* ((gov (make-topology-governor-coordinator "fanout-stress-cluster"))
             (threads
               (let lp ((i 0) (acc '()))
                 (if (= i 8)
                   (reverse acc)
                   (lp (+ i 1)
                       (cons
                         (spawn
                           (lambda ()
                             (let loop ((k 0))
                               (when (< k 25)
                                 (let ((rec (topology-governor-score-peer!
                                              gov "peer-fanout" (+ i 1) 8 10 16 4 1 4 #t #f #f)))
                                   (unless (and (AffinityScoreRecord-admitted? rec)
                                                (= (AffinityScoreRecord-http-status rec) 200))
                                     (error "fanout-score-failed")))
                                 (loop (+ k 1))))))
                         acc))))))
        (for-each thread-join! threads)
        (let ((tel (topology-governor-telemetry gov)))
          (check (cdr (assoc 'affinity-scores tel)) => 200))))))
