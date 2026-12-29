;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Pass Live Apple Silicon M2 Pro Benchmark for ADR-0148:
;;;   Table-Driven Distributed EMMU Control-Plane Route Manifest Convergence,
;;;   Merkle Prefix-Affinity Topology Rebalance & SLA-Prioritized Multi-Tenant
;;;   Evacuation (`Runtime.emmu +manifest-converged-topology`).

(import :tao3k/kontinuum/runtime/residency/topology-governor
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu-kv/durable-streaming-checkpoint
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

(export main)

(def (%now-us)
  (inexact->exact (round (* (time->seconds (current-time)) 1000000.0))))

(def (%make-bench-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 4))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    8 4 77 "policy-adr0148-bench" "base-model"
                    slack-budget-us: 25000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      77 "policy-adr0148-bench" "base-model" "target-model"
                      cbank coord tbl)))
        env))))

(def (%start-node node-id ckpt-dir cluster-id audit-ctrl)
  (let* ((wt (new-async-microkernel-wave-table (%make-bench-env)))
         (bundle (make-emmu-topology-governor-node-bundle
                   node-id ckpt-dir
                   cluster-id: cluster-id
                   audit-ctrl: audit-ctrl))
         (disp (make-emmu-topology-governor-node-dispatcher bundle))
         (gw   (new-unified-serving-gateway wt emmu-dispatcher: disp))
         (lst  (start-unified-serving-http-listener! gw port: 0)))
    (values bundle lst (unified-serving-http-listener-port lst))))

(def (%seed-session! bundle sid td)
  (let* ((rb (EmmuTopologyGovernorNodeBundle-reconciler-bundle bundle))
         (qb (EmmuFederatedReconcilerNodeBundle-quorum-bundle rb))
         (hb (EmmuClusterQuorumNodeBundle-handoff-bundle qb)))
    (distributed-handoff-mesh-register-owned!
      (EmmuDistributedNodeBundle-mesh hb) sid td epoch: 1)))

(def (main . _args)
  (displayln "=== ADR-0148 Apple Silicon M2 Pro Topology Governor Benchmark ===")
  ;; [0] Plane-1 C11 FIPS 180-4 SHA-256 Topology Seal + Verify (2000x)
  (let* ((iters 2000)
         (t0 (%now-us))
         (verified
           (let lp ((i 0) (ok 0))
             (if (= i iters)
               ok
               (let* ((seal (topology-governor-compute-seal 42 (+ i 1) 8500 2500 8 "bench-cluster"))
                      (v?   (topology-governor-verify-seal 42 (+ i 1) 8500 2500 8 "bench-cluster" seal)))
                 (lp (+ i 1) (if v? (+ ok 1) ok))))))
         (dt-us (- (%now-us) t0))
         (us-per (/ (* 1.0 dt-us) iters)))
    (displayln "[0] Plane-1 C11 FIPS 180-4 SHA-256 Topology Seal+Verify (" iters "x): "
               us-per " us/pair (verified=" verified ", caps=" (topology-governor-caps) ")"))

  ;; [1] Pure Scheme AffinityScore + SlaEvac + Rebalance (2000x)
  (let* ((iters 2000)
         (t0 (%now-us))
         (admitted
           (let lp ((i 0) (ok 0))
             (if (= i iters)
               ok
               (let-values (((p1 _s1 _d1 _sc1 _pb1 _r1) (topology-governor-score-affinity-pure 42 9 10 16 4 1 4 #t #f #f 6000 4000))
                            ((p2 _s2 _c2 _i2 _b2 _df2 _r2) (topology-governor-admit-sla-evac-pure 42 2 2 4 2 2 4 2))
                            ((p3 _s3 _a3 _sk3 _pm3 _r3) (topology-governor-eval-rebalance-pure 42 (+ i 2) (+ i 1) 8500 2500 2000 20000 10000 5000 4 10 #t)))
                 (lp (+ i 1) (if (and p1 p2 p3) (+ ok 1) ok))))))
         (dt-us (- (%now-us) t0))
         (us-per (/ (* 1.0 dt-us) iters)))
    (displayln "[1] Pure Scheme Affinity+SlaEvac+Rebalance (" iters "x): "
               us-per " us/cycle (admitted=" admitted ")"))

  ;; [2] Live 3-Node Loopback TCP Affinity Rank + SLA Live Failover + Rebalance
  (let* ((pid (number->string (##os-getpid)))
         (dir-a (string-append "/tmp/kont-adr0148-bench-a-" pid))
         (dir-b (string-append "/tmp/kont-adr0148-bench-b-" pid))
         (dir-c (string-append "/tmp/kont-adr0148-bench-c-" pid))
         (cluster-id "bench-cluster-adr0148")
         (audit-ctrl (make-audit-chain-policy-controller
                       (string-append "/tmp/kont-adr0148-bench-audit-" pid))))
    (let-values (((b-a l-a p-a) (%start-node "node-a" dir-a cluster-id audit-ctrl))
                 ((b-b l-b p-b) (%start-node "node-b" dir-b cluster-id audit-ctrl))
                 ((b-c l-c p-c) (%start-node "node-c" dir-c cluster-id audit-ctrl)))
      (try
        (let* ((dresp (router-backend-http-request
                        `((host . "127.0.0.1") (port . ,p-a))
                        "POST" "/v1/emmu/sessions/durable-stream/drain/begin"
                        (tl-to-json (hash ("tenant_domain" 42))) ""))
               (dj (tl-parse-json (cdr (assoc 'body dresp))))
               (ticket-seal (or (hash-get dj "ticket_seal_sha256") "")))
          (let lp ((r 1))
            (when (<= r 3)
              (let* ((s1 (string-append "bench-crit-" (number->string r)))
                     (s2 (string-append "bench-inter-" (number->string r)))
                     (_  (%seed-session! b-a s1 42))
                     (_  (%seed-session! b-a s2 42))
                     (t0 (%now-us))
                     (resp-aff
                       (router-backend-http-request
                         `((host . "127.0.0.1") (port . ,p-a))
                         "POST" "/v1/protocols/topology/score-affinity"
                         (tl-to-json
                           (hash ("tenant_domain" 42)
                                 ("peers"
                                  (list
                                    (hash ("peer_id" "node-b") ("shared_prefix_blocks" 9) ("total_prefix_blocks" 10)
                                          ("free_kv_blocks" 16) ("min_required_kv_blocks" 2)
                                          ("active_sessions" 0) ("max_sessions" 4))
                                    (hash ("peer_id" "node-c") ("shared_prefix_blocks" 2) ("total_prefix_blocks" 10)
                                          ("free_kv_blocks" 16) ("min_required_kv_blocks" 2)
                                          ("active_sessions" 0) ("max_sessions" 4))))))
                         ""))
                     (resp-evac
                       (router-backend-http-request
                         `((host . "127.0.0.1") (port . ,p-a))
                         "POST" "/v1/protocols/topology/evacuate-sla"
                         (tl-to-json
                           (hash ("plan_id" (string-append "bench-plan-" (number->string r)))
                                 ("tenant_domain" 42)
                                 ("capacity_per_peer" 1)
                                 ("reserved_critical_slots" 1)
                                 ("execute_live" #t)
                                 ("peers"
                                  (list
                                    (hash ("peer_id" "node-b") ("host" "127.0.0.1") ("port" p-b)
                                          ("shared_prefix_blocks" 9) ("total_prefix_blocks" 10)
                                          ("free_kv_blocks" 16) ("min_required_kv_blocks" 2)
                                          ("active_sessions" 0) ("max_sessions" 4))
                                    (hash ("peer_id" "node-c") ("host" "127.0.0.1") ("port" p-c)
                                          ("shared_prefix_blocks" 2) ("total_prefix_blocks" 10)
                                          ("free_kv_blocks" 16) ("min_required_kv_blocks" 2)
                                          ("active_sessions" 0) ("max_sessions" 4))))
                                 ("sessions"
                                  (list
                                    (hash ("session_id" s1) ("sla_tier" "critical")
                                          ("source_host" "127.0.0.1") ("source_port" p-a)
                                          ("source_node_id" "node-a") ("ticket_digest_hex" ticket-seal)
                                          ("fencing_epoch" (+ r 1)) ("quorum_term" r))
                                    (hash ("session_id" s2) ("sla_tier" "interactive")
                                          ("source_host" "127.0.0.1") ("source_port" p-a)
                                          ("source_node_id" "node-a") ("ticket_digest_hex" ticket-seal)
                                          ("fencing_epoch" (+ r 1)) ("quorum_term" r))))))
                         ""))
                     (seal (topology-governor-compute-seal 42 r 8500 2500 8 cluster-id))
                     (resp-reb
                       (router-backend-http-request
                         `((host . "127.0.0.1") (port . ,p-a))
                         "POST" "/v1/protocols/topology/rebalance"
                         (tl-to-json
                           (hash ("tenant_domain" 42) ("topology_epoch" r)
                                 ("max_peer_load_bps" 8500) ("min_peer_load_bps" 2500)
                                 ("skew_threshold_bps" 2000) ("now_ms" (* r 10000)) ("cooldown_ms" 5000)
                                 ("max_migrations_per_wave" 4) ("eligible_sessions" 8)
                                 ("topology_seal_hex" seal)))
                         ""))
                     (dt-ms (/ (* 1.0 (- (%now-us) t0)) 1000.0)))
                (displayln "[2] Live 3-Node TCP Round " r ": " dt-ms " ms ("
                           "aff=" (cdr (assoc 'status resp-aff))
                           " evac=" (cdr (assoc 'status resp-evac))
                           " reb=" (cdr (assoc 'status resp-reb)) ")"))
              (lp (+ r 1)))))
        (finally
          (stop-unified-serving-http-listener! l-a)
          (stop-unified-serving-http-listener! l-b)
          (stop-unified-serving-http-listener! l-c)
          (release-emmu-topology-governor-node-bundle! b-a)
          (release-emmu-topology-governor-node-bundle! b-b)
          (release-emmu-topology-governor-node-bundle! b-c)))))
  (displayln "BENCH_ADR0148_TOPOLOGY_GOVERNOR_OK"))
