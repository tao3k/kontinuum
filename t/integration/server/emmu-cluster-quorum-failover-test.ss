;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Three-Node Loopback TCP Automatic Quorum Failover, Per-Node Circuit
;;; Breaker (CLOSED->OPEN->HALF_OPEN->CLOSED), Idempotent Two-Phase Handoff
;;; (PREPARE->COMMIT + Lost-ACK Replay), 5-Level POO json-proto Inheritance,
;;; Explicit POO Enum Verification & 8-Thread Actor-Fanout Concurrency Suite
;;; for ADR-0143 (`Runtime.emmu +cluster-quorum-failover`).

(import :std/test
        (only-in :clan/poo/object .ref)
        :tao3k/kontinuum/runtime/emmu-kv/cluster-quorum-failover
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu-kv/features/cluster-quorum-failover/types
        :tao3k/kontinuum/runtime/emmu-kv/features/protocol-registry/registry
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/emmu-distributed-handoff-serving
        :tao3k/kontinuum/server/http-plane/emmu-cluster-quorum-serving
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export emmu-cluster-quorum-failover-test)

(def (%mk-quorum-node-listener bundle)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-cqf" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-cqf" "src-model" "dst-model" cbank coord tbl)))
        (let* ((disp (make-emmu-cluster-quorum-node-dispatcher bundle))
               (gw   (new-unified-serving-gateway
                       (new-async-microkernel-wave-table env)
                       emmu-dispatcher: disp)))
          (start-unified-serving-http-listener! gw port: 0))))))

(def (%tcp-req port method path (body ""))
  (let* ((resp (router-backend-http-request
                 `((host . "127.0.0.1") (port . ,port))
                 method path body ""))
         (ok?  (and (pair? resp) (cdr (assq 'ok resp))))
         (st   (if (pair? resp) (cdr (assq 'status resp)) 0))
         (bdy  (if (pair? resp) (cdr (assq 'body resp)) "")))
    (if ok? (values st bdy) (values 0 ""))))

(def (%flip-first-hex-char s)
  (let ((c (string-ref s 0)))
    (string-append (if (char=? c #\0) "1" "0")
                   (substring s 1 (string-length s)))))

(def emmu-cluster-quorum-failover-test
  (test-suite "ADR-0143 EMMU Cluster Quorum Failover, Circuit Breaker & 2PC 3-Node Live TCP"

    (test-case "5-level POO inheritance in KontinuumQuorumFailoverProfile, Plane-1 C11 caps & explicit POO enums"
      (check (cluster-quorum-failover-caps) => 31)
      (check (emmu-has-cluster-quorum-failover?) => #t)
      (check (.ref KontinuumQuorumFailoverProfile. 'protocol-id) => "kontinuum-emmu-quorum-failover-v1")
      (check (.ref KontinuumQuorumFailoverProfile. 'extends) => "kontinuum-emmu-handoff-mesh-v1")
      (check (.ref KontinuumQuorumFailoverProfile. 'sse-streaming) => #t)
      (check (.ref KontinuumQuorumFailoverProfile. 'stateful-continuation) => #t)
      (check (.ref KontinuumQuorumFailoverProfile. 'cross-model-spectral-bridge) => #t)
      (check (.ref KontinuumQuorumFailoverProfile. 'cache-affinity-routing) => #t)
      (check (.ref KontinuumQuorumFailoverProfile. 'backpressure-status) => 503)
      (let ((reg (make-protocol-registry)))
        (check (>= (length (protocol-registry-ids reg)) 8) => #t)
        (check (not (not (protocol-registry-get reg "kontinuum-emmu-quorum-failover-v1"))) => #t))
      ;; Verify explicit POO enum types (positive & negative, zero Any)
      (check ((.ref QuorumLeaseStatusType '.element?) 'granted) => #t)
      (check ((.ref QuorumLeaseStatusType '.element?) 'no-quorum) => #t)
      (check ((.ref QuorumLeaseStatusType '.element?) 'bogus-status) => #f)
      (check ((.ref CircuitBreakerStateType '.element?) 'half-open) => #t)
      (check ((.ref CircuitBreakerStateType '.element?) 'bogus-state) => #f)
      (check ((.ref HandoffTxPhaseType '.element?) 'committed) => #t)
      (check ((.ref HandoffTxPhaseType '.element?) 'bogus-phase) => #f))

    (test-case "Live Three-Node Loopback TCP Automatic Failover: Node-A draining + Node-C circuit-OPEN -> 2/3 quorum lease + 2PC + lost-ACK replay on Node-B"
      (let* ((pid   (number->string (##os-getpid)))
             (dir-a (string-append "/tmp/kont-adr0143-node-a-" pid))
             (dir-b (string-append "/tmp/kont-adr0143-node-b-" pid))
             (dir-c (string-append "/tmp/kont-adr0143-node-c-" pid))
             (bnd-a (make-emmu-cluster-quorum-node-bundle "emmu-node-alpha" dir-a cluster-size: 3 failure-threshold: 2 cooldown-ms: 5000))
             (bnd-b (make-emmu-cluster-quorum-node-bundle "emmu-node-beta"  dir-b cluster-size: 3 failure-threshold: 2 cooldown-ms: 5000))
             (bnd-c (make-emmu-cluster-quorum-node-bundle "emmu-node-gamma" dir-c cluster-size: 3 failure-threshold: 2 cooldown-ms: 5000))
             (lst-a #f)
             (lst-b #f)
             (lst-c #f))
        (unwind-protect
          (begin
            (set! lst-a (%mk-quorum-node-listener bnd-a))
            (set! lst-b (%mk-quorum-node-listener bnd-b))
            (set! lst-c (%mk-quorum-node-listener bnd-c))
            (let* ((port-a (unified-serving-http-listener-port lst-a))
                   (port-b (unified-serving-http-listener-port lst-b))
                   (port-c (unified-serving-http-listener-port lst-c))
                   (hb-a   (EmmuClusterQuorumNodeBundle-handoff-bundle bnd-a))
                   (hb-b   (EmmuClusterQuorumNodeBundle-handoff-bundle bnd-b))
                   (sid    "sess-quorum-three-node")
                   (txid   "tx-quorum-three-node")
                   (td     2048)
                   (t0-ms  (cluster-quorum-now-ms)))
              (check (and (> port-a 0) (> port-b 0) (> port-c 0)
                          (not (= port-a port-b)) (not (= port-b port-c))) => #t)

              ;; 1. Register owned session on Node-A (epoch=1) and trigger live HTTP graceful drain on Node-A
              (distributed-handoff-mesh-register-owned!
                (EmmuDistributedNodeBundle-mesh hb-a) sid td epoch: 1)
              (let ((ticket-seal ""))
                (let-values (((dst dbody)
                              (%tcp-req port-a "POST" "/v1/emmu/sessions/durable-stream/drain/begin"
                                (tl-to-json (hash ("tenant_domain" td))))))
                  (check dst => 200)
                  (let ((dj (tl-parse-json dbody)))
                    (set! ticket-seal (or (hash-get dj "ticket_seal_sha256") ""))
                    (check (= (string-length ticket-seal) 64) => #t)))

                ;; 2. Trip Node-C's circuit breaker to OPEN on orchestrator (Node-A) via 2 failures
                (let-values (((st1 b1)
                              (%tcp-req port-a "POST" "/v1/protocols/quorum/circuit/step"
                                (tl-to-json (hash ("tenant_domain" td) ("peer_id" "emmu-node-gamma")
                                                  ("event" "failure") ("now_ms" t0-ms)))))
                             ((st2 b2)
                              (%tcp-req port-a "POST" "/v1/protocols/quorum/circuit/step"
                                (tl-to-json (hash ("tenant_domain" td) ("peer_id" "emmu-node-gamma")
                                                  ("event" "failure") ("now_ms" (+ t0-ms 10)))))))
                  (check st1 => 200)
                  (check (hash-get (tl-parse-json b1) "circuit_state") => "closed")
                  (check st2 => 503)
                  (check (hash-get (tl-parse-json b2) "circuit_state") => "open"))

                ;; 3. Live automatic orchestration: bypasses draining Node-A & circuit-OPEN Node-C,
                ;;    elects Node-B with 2/3 majority quorum, executes export -> 2PC prepare ->
                ;;    handoff accept -> 2PC commit -> simulated lost-ACK idempotent COMMIT replay!
                (let-values (((ost obody)
                              (%tcp-req port-a "POST" "/v1/protocols/quorum/failover-orchestrate"
                                (tl-to-json
                                  (hash ("tenant_domain" td)
                                        ("session_id" sid)
                                        ("tx_id" txid)
                                        ("source_node_id" "emmu-node-alpha")
                                        ("source_host" "127.0.0.1")
                                        ("source_port" port-a)
                                        ("ticket_digest_hex" ticket-seal)
                                        ("proposed_term" 1)
                                        ("cluster_size" 3)
                                        ("votes_granted" 2)
                                        ("simulate_lost_ack" #t)
                                        ("peers"
                                         (list
                                           (hash ("node_id" "emmu-node-alpha") ("host" "127.0.0.1")
                                                 ("port" port-a) ("draining" #t) ("ready" #t))
                                           (hash ("node_id" "emmu-node-gamma") ("host" "127.0.0.1")
                                                 ("port" port-c) ("draining" #f) ("ready" #t))
                                           (hash ("node_id" "emmu-node-beta") ("host" "127.0.0.1")
                                                 ("port" port-b) ("draining" #f) ("ready" #t)))))))))
                  (check ost => 200)
                  (let ((oj (tl-parse-json obody)))
                    (check (hash-get oj "ok") => #t)
                    (check (hash-get oj "target_node_id") => "emmu-node-beta")
                    (check (hash-get oj "phase") => "committed")
                    (check (hash-get oj "quorum_needed") => 2)
                    (check (hash-get oj "target_epoch") => 2)
                    (check (hash-get oj "lost_ack_replay_verified") => #t)
                    (check (hash-get oj "quorum_caps") => 31))))

              ;; 4. Red-Team Adversarial HTTP Checks on Node-B over Live TCP
              ;; 4a. Minority partition quorum loss (1/3 votes) -> 503
              (let-values (((st _b)
                            (%tcp-req port-b "POST" "/v1/protocols/quorum/lease"
                              (tl-to-json (hash ("tenant_domain" td) ("session_id" sid)
                                                ("candidate_node_id" "emmu-node-gamma")
                                                ("votes_granted" 1) ("proposed_term" 2)
                                                ("cluster_size" 3))))))
                (check st => 503))

              ;; 4b. Stale/equal term (term=1 <= current 1) -> 409
              (let-values (((st _b)
                            (%tcp-req port-b "POST" "/v1/protocols/quorum/lease"
                              (tl-to-json (hash ("tenant_domain" td) ("session_id" sid)
                                                ("candidate_node_id" "emmu-node-beta")
                                                ("votes_granted" 2) ("proposed_term" 1)
                                                ("cluster_size" 3))))))
                (check st => 409))

              ;; 4c. Higher-term split-brain conflict -> 409
              (let-values (((st _b)
                            (%tcp-req port-b "POST" "/v1/protocols/quorum/lease"
                              (tl-to-json (hash ("tenant_domain" td) ("session_id" sid)
                                                ("candidate_node_id" "emmu-node-beta")
                                                ("votes_granted" 2) ("proposed_term" 3)
                                                ("conflicting_higher_term" #t)
                                                ("cluster_size" 3))))))
                (check st => 409))

              ;; 4d. Zero tenant -> 403 (caught at F12 / Plane-1 boundary)
              (let-values (((st _b)
                            (%tcp-req port-b "POST" "/v1/protocols/quorum/lease"
                              (tl-to-json (hash ("tenant_domain" 0) ("session_id" sid)
                                                ("candidate_node_id" "emmu-node-beta")
                                                ("votes_granted" 2) ("proposed_term" 2)
                                                ("cluster_size" 3))))))
                (check (or (= st 400) (= st 403)) => #t))

              ;; 4e. 1-bit tampered TX SHA-256 seal -> 422
              (let* ((dhi (cluster-quorum-hash-id (string-append sid ":emmu-node-alpha:emmu-node-beta")))
                     (dlo (cluster-quorum-hash-id (string-append txid ":1")))
                     (good-seal (cluster-quorum-compute-tx-seal
                                  td sid "emmu-node-alpha" "emmu-node-beta" 1 dhi dlo 'commit))
                     (bad-seal (%flip-first-hex-char good-seal)))
                (let-values (((st _b)
                              (%tcp-req port-b "POST" "/v1/protocols/quorum/tx/step"
                                (tl-to-json (hash ("tenant_domain" td) ("tx_id" txid)
                                                  ("session_id" sid) ("source_node_id" "emmu-node-alpha")
                                                  ("target_node_id" "emmu-node-beta") ("action" "commit")
                                                  ("quorum_term" 1) ("digest_hi" dhi) ("digest_lo" dlo)
                                                  ("seal_hex" bad-seal))))))
                  (check st => 422))

                ;; 4f. Conflicting digest on committed TX -> 409
                (let* ((bad-dhi (+ dhi 7))
                       (conf-seal (cluster-quorum-compute-tx-seal
                                    td sid "emmu-node-alpha" "emmu-node-beta" 1 bad-dhi dlo 'commit)))
                  (let-values (((st _b)
                                (%tcp-req port-b "POST" "/v1/protocols/quorum/tx/step"
                                  (tl-to-json (hash ("tenant_domain" td) ("tx_id" txid)
                                                    ("session_id" sid) ("source_node_id" "emmu-node-alpha")
                                                    ("target_node_id" "emmu-node-beta") ("action" "commit")
                                                    ("quorum_term" 1) ("digest_hi" bad-dhi) ("digest_lo" dlo)
                                                    ("seal_hex" conf-seal))))))
                    (check st => 409)))

                ;; 4g. ABORT after COMMITTED -> 409
                (let ((ab-seal (cluster-quorum-compute-tx-seal
                                 td sid "emmu-node-alpha" "emmu-node-beta" 1 dhi dlo 'abort)))
                  (let-values (((st _b)
                                (%tcp-req port-b "POST" "/v1/protocols/quorum/tx/step"
                                  (tl-to-json (hash ("tenant_domain" td) ("tx_id" txid)
                                                    ("session_id" sid) ("source_node_id" "emmu-node-alpha")
                                                    ("target_node_id" "emmu-node-beta") ("action" "abort")
                                                    ("quorum_term" 1) ("digest_hi" dhi) ("digest_lo" dlo)
                                                    ("seal_hex" ab-seal))))))
                    (check st => 409)))

                ;; 4h. Direct COMMIT from IDLE (skipping PREPARE) -> 409
                (let* ((fresh-tx "tx-direct-commit-illegal")
                       (dc-seal (cluster-quorum-compute-tx-seal
                                  td sid "emmu-node-alpha" "emmu-node-beta" 1 dhi dlo 'commit)))
                  (let-values (((st _b)
                                (%tcp-req port-b "POST" "/v1/protocols/quorum/tx/step"
                                  (tl-to-json (hash ("tenant_domain" td) ("tx_id" fresh-tx)
                                                    ("session_id" sid) ("source_node_id" "emmu-node-alpha")
                                                    ("target_node_id" "emmu-node-beta") ("action" "commit")
                                                    ("quorum_term" 1) ("digest_hi" dhi) ("digest_lo" dlo)
                                                    ("seal_hex" dc-seal))))))
                    (check st => 409))))

              ;; 5. Circuit breaker cooldown expiry -> HALF_OPEN single-probe gate -> CLOSED recovery
              (let-values (((st-early _be)
                            (%tcp-req port-a "POST" "/v1/protocols/quorum/circuit/step"
                              (tl-to-json (hash ("tenant_domain" td) ("peer_id" "emmu-node-gamma")
                                                ("event" "probe-tick") ("now_ms" (+ t0-ms 4999))))))
                           ((st-ho bho)
                            (%tcp-req port-a "POST" "/v1/protocols/quorum/circuit/step"
                              (tl-to-json (hash ("tenant_domain" td) ("peer_id" "emmu-node-gamma")
                                                ("event" "probe-tick") ("now_ms" (+ t0-ms 5020))))))
                           ((st-busy _bb)
                            (%tcp-req port-a "POST" "/v1/protocols/quorum/circuit/step"
                              (tl-to-json (hash ("tenant_domain" td) ("peer_id" "emmu-node-gamma")
                                                ("event" "probe-tick") ("now_ms" (+ t0-ms 5021))))))
                           ((st-rec brec)
                            (%tcp-req port-a "POST" "/v1/protocols/quorum/circuit/step"
                              (tl-to-json (hash ("tenant_domain" td) ("peer_id" "emmu-node-gamma")
                                                ("event" "success") ("now_ms" (+ t0-ms 5030)))))))
                (check st-early => 503)
                (check st-ho => 200)
                (check (hash-get (tl-parse-json bho) "circuit_state") => "half-open")
                (check st-busy => 503)
                (check st-rec => 200)
                (check (hash-get (tl-parse-json brec) "circuit_state") => "closed"))

              ;; 6. Telemetry + FIPS 180-4 SHA-256 Audit Chain Integrity on Node-B
              (let-values (((tst tbody) (%tcp-req port-b "GET" "/v1/protocols/quorum/telemetry")))
                (check tst => 200)
                (let ((tj (tl-parse-json tbody)))
                  (check (hash-get tj "tx_commits") => 1)
                  (check (hash-get tj "tx_idempotent_replays") => 1)))
              (let ((ver (verify-emmu-audit-chain (EmmuDistributedNodeBundle-audit-ctrl hb-b))))
                (check (cdr (assq 'valid? ver)) => #t)
                (check (cdr (assq 'http-status ver)) => 200))))
          (begin
            (when lst-a (stop-unified-serving-http-listener! lst-a))
            (when lst-b (stop-unified-serving-http-listener! lst-b))
            (when lst-c (stop-unified-serving-http-listener! lst-c))
            (release-emmu-cluster-quorum-node-bundle! bnd-a)
            (release-emmu-cluster-quorum-node-bundle! bnd-b)
            (release-emmu-cluster-quorum-node-bundle! bnd-c)))))

    (test-case "8-Thread Actor-Fanout Concurrent Quorum Lease, Circuit Breaker & 2PC Stress"
      (let* ((coord (make-cluster-quorum-failover-coordinator "fanout-node-root" cluster-size: 5))
             (run-worker
              (lambda (tid)
                (let inner ((i 0) (ok-cnt 0))
                  (if (= i 25)
                    ok-cnt
                    (let* ((sid (string-append "fanout-s-" (number->string tid) "-" (number->string i)))
                           (txid (string-append "fanout-tx-" (number->string tid) "-" (number->string i)))
                           (td (+ 100 tid))
                           (dhi (+ 1000 (* tid 100) i))
                           (dlo (+ 5000 i)))
                      (let-values (((lok? _lc _ls _lr _rec _qn)
                                    (cluster-quorum-acquire-lease!
                                      coord sid td "fanout-target" 3 1 cluster-size: 5 now-ms: 1000)))
                        (let* ((ps (cluster-quorum-compute-tx-seal
                                     td sid "fanout-node-root" "fanout-target" 1 dhi dlo 'prepare))
                               (cs (cluster-quorum-compute-tx-seal
                                     td sid "fanout-node-root" "fanout-target" 1 dhi dlo 'commit)))
                          (let-values (((pok? _pc _pp _pi _pr _prec)
                                        (cluster-quorum-step-tx!
                                          coord txid sid td "fanout-node-root" "fanout-target"
                                          'prepare 1 dhi dlo ps now-ms: 1001))
                                       ((cok? _cc _cp _ci _cr _crec)
                                        (cluster-quorum-step-tx!
                                          coord txid sid td "fanout-node-root" "fanout-target"
                                          'commit 1 dhi dlo cs now-ms: 1002)))
                            (inner (+ i 1) (if (and lok? pok? cok?) (+ ok-cnt 1) ok-cnt))))))))))
             (threads (map (lambda (tid) (spawn (lambda () (run-worker tid))))
                           '(0 1 2 3 4 5 6 7)))
             (total (apply + (map thread-join! threads))))
        (check total => 200)
        (let ((tel (cluster-quorum-telemetry coord)))
          (check (cdr (assq 'leases-granted tel)) => 200)
          (check (cdr (assq 'tx-commits tel)) => 200))))))
