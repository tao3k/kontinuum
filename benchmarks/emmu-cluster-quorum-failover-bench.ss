;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Pass Live Apple Silicon M2 Pro Benchmark for ADR-0143:
;;;   EMMU Distributed json-proto Cluster Quorum Lease Arbitration,
;;;   Per-Node Circuit Breaker, Idempotent Two-Phase Handoff & Automatic
;;;   3-Node Loopback TCP Failover Orchestration.

(import :tao3k/kontinuum/csrc/ffi-cluster-quorum-failover
        :tao3k/kontinuum/runtime/emmu/cluster-quorum-failover
        :tao3k/kontinuum/runtime/emmu/distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu/graceful-drain-checkpoint
        :tao3k/kontinuum/server/idwr-mesh/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/emmu-distributed-handoff-serving
        :tao3k/kontinuum/server/http-plane/emmu-cluster-quorum-serving
        :tao3k/kontinuum/server/delta-strata/cartridge-plane
        :tao3k/kontinuum/server/delta-strata/trap-syscall
        :tao3k/kontinuum/server/delta-strata/lookahead-plane
        :tao3k/kontinuum/server/delta-strata/epistemic-microkernel
        :tao3k/kontinuum/server/delta-strata/async-microkernel-wave
        :tao3k/kontinuum/server/delta-strata/microkernel-serving
        :tao3k/kontinuum/server/delta-strata/unified-http-listener
        :tao3k/kontinuum/server/delta-strata/dag-sealing)

(def (%now-us)
  (inexact->exact (floor (* (time->seconds (current-time)) 1000000.0))))

(def (%mk-node bundle)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-cqf-bench" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-cqf-bench" "src-model" "dst-model" cbank coord tbl)))
        (let* ((disp (make-emmu-cluster-quorum-node-dispatcher bundle))
               (gw   (new-unified-serving-gateway
                       (new-async-microkernel-wave-table env)
                       emmu-dispatcher: disp)))
          (start-unified-serving-http-listener! gw port: 0))))))

(def (%run-bench!)
  (displayln "=== ADR-0143 Apple Silicon M2 Pro Cluster Quorum Failover Benchmark ===")

  ;; [0] Plane-1 C11 FIPS 180-4 SHA-256 TX Seal + Constant-Time Verify (2000x)
  (let* ((iters 2000)
         (t0 (%now-us))
         (verified
          (let lp ((i 0) (v 0))
            (if (= i iters)
              v
              (let* ((s (cluster-quorum-compute-tx-seal
                          42 "bench-sess" "node-a" "node-b" (+ i 1) 12345 67890 'commit))
                     (ok? (cluster-quorum-verify-tx-seal
                            42 "bench-sess" "node-a" "node-b" (+ i 1) 12345 67890 'commit s)))
                (lp (+ i 1) (if ok? (+ v 1) v))))))
         (dt-us (max 1 (- (%now-us) t0))))
    (displayln "[0] Plane-1 C11 FIPS 180-4 SHA-256 TX Seal+Verify (" iters "x): "
               (/ (round (* 100.0 (/ dt-us iters))) 100.0)
               " us/pair (verified=" verified ", caps=" (cluster-quorum-failover-caps) ")"))

  ;; [1] Plane-1 C11 Quorum Lease + Circuit Breaker + 2PC Packed FSM (2000x)
  (let* ((iters 2000)
         (t0 (%now-us))
         (admitted
          (let lp ((i 0) (ok 0))
            (if (= i iters)
              ok
              (let* ((q (c-kont-cqf-quorum-lease-packed 42 3 2 0 0 i (+ i 1) 999 1000 15000))
                     (c (c-kont-cqf-circuit-breaker-packed 0 0 2 0 5000 1000 0 0))
                     (p (c-kont-cqf-tx-phase-packed 42 0 1 1 1 11 22 11 22 1 1))
                     (m (c-kont-cqf-tx-phase-packed 42 1 2 1 1 11 22 11 22 1 1))
                     (r (c-kont-cqf-tx-phase-packed 42 2 2 1 1 11 22 11 22 1 1)))
                (lp (+ i 1)
                    (if (and (= (bitwise-and q 1) 1)
                             (= (bitwise-and c 1) 1)
                             (= (bitwise-and p 1) 1)
                             (= (bitwise-and m 1) 1)
                             (= (bitwise-and r 1) 1))
                      (+ ok 1)
                      ok))))))
         (dt-us (max 1 (- (%now-us) t0))))
    (displayln "[1] Plane-1 C11 Quorum+Circuit+2PC+Replay Packed (" iters "x): "
               (/ (round (* 100.0 (/ dt-us iters))) 100.0)
               " us/cycle (admitted=" admitted ")"))

  ;; [2] Live 3-Node Isolated Loopback TCP Automatic Quorum Failover + Lost-ACK Replay
  (let* ((pid   (number->string (##os-getpid)))
         (dir-a (string-append "/tmp/kont-adr0143-bench-a-" pid))
         (dir-b (string-append "/tmp/kont-adr0143-bench-b-" pid))
         (dir-c (string-append "/tmp/kont-adr0143-bench-c-" pid))
         (bnd-a (make-emmu-cluster-quorum-node-bundle "bench-node-a" dir-a))
         (bnd-b (make-emmu-cluster-quorum-node-bundle "bench-node-b" dir-b))
         (bnd-c (make-emmu-cluster-quorum-node-bundle "bench-node-c" dir-c))
         (lst-a #f)
         (lst-b #f)
         (lst-c #f))
    (unwind-protect
      (begin
        (set! lst-a (%mk-node bnd-a))
        (set! lst-b (%mk-node bnd-b))
        (set! lst-c (%mk-node bnd-c))
        (let* ((pa (unified-serving-http-listener-port lst-a))
               (pb (unified-serving-http-listener-port lst-b))
               (pc (unified-serving-http-listener-port lst-c))
               (hba (EmmuClusterQuorumNodeBundle-handoff-bundle bnd-a)))
          (distributed-handoff-mesh-register-owned!
            (EmmuDistributedNodeBundle-mesh hba) "bench-q-sess" 42 epoch: 1)
          (let* ((dresp (router-backend-http-request
                          `((host . "127.0.0.1") (port . ,pa))
                          "POST" "/v1/emmu/sessions/durable-stream/drain/begin"
                          (tl-to-json (hash ("tenant_domain" 42))) ""))
                 (dj (tl-parse-json (cdr (assq 'body dresp))))
                 (ticket-hex (or (hash-get dj "ticket_seal_sha256") "")))
            (cluster-quorum-step-circuit! (EmmuClusterQuorumNodeBundle-quorum-coord bnd-a) "bench-node-c" 'failure)
            (cluster-quorum-step-circuit! (EmmuClusterQuorumNodeBundle-quorum-coord bnd-a) "bench-node-c" 'failure)
            (let* ((t0 (%now-us))
                   (resp (router-backend-http-request
                           `((host . "127.0.0.1") (port . ,pa))
                           "POST" "/v1/protocols/quorum/failover-orchestrate"
                           (tl-to-json
                             (hash ("tenant_domain" 42)
                                   ("session_id" "bench-q-sess")
                                   ("tx_id" "bench-q-tx")
                                   ("source_node_id" "bench-node-a")
                                   ("source_host" "127.0.0.1")
                                   ("source_port" pa)
                                   ("ticket_digest_hex" ticket-hex)
                                   ("proposed_term" 1)
                                   ("cluster_size" 3)
                                   ("votes_granted" 2)
                                   ("simulate_lost_ack" #t)
                                   ("peers"
                                    (list
                                      (hash ("node_id" "bench-node-a") ("host" "127.0.0.1") ("port" pa) ("draining" #t) ("ready" #t))
                                      (hash ("node_id" "bench-node-c") ("host" "127.0.0.1") ("port" pc) ("draining" #f) ("ready" #t))
                                      (hash ("node_id" "bench-node-b") ("host" "127.0.0.1") ("port" pb) ("draining" #f) ("ready" #t))))))
                           ""))
                   (dt-ms (/ (round (* 100.0 (/ (max 1 (- (%now-us) t0)) 1000.0))) 100.0))
                   (st (cdr (assq 'status resp)))
                   (rj (tl-parse-json (cdr (assq 'body resp)))))
              (displayln "[2] Live 3-Node Loopback TCP Automatic Quorum Failover + Lost-ACK Replay: "
                         dt-ms " ms (http=" st
                         ", winner=" (hash-get rj "target_node_id")
                         ", phase=" (hash-get rj "phase")
                         ", replay=" (hash-get rj "lost_ack_replay_verified") ")")))))
      (begin
        (when lst-a (stop-unified-serving-http-listener! lst-a))
        (when lst-b (stop-unified-serving-http-listener! lst-b))
        (when lst-c (stop-unified-serving-http-listener! lst-c))
        (release-emmu-cluster-quorum-node-bundle! bnd-a)
        (release-emmu-cluster-quorum-node-bundle! bnd-b)
        (release-emmu-cluster-quorum-node-bundle! bnd-c))))
  (displayln "BENCH_ADR0143_CLUSTER_QUORUM_FAILOVER_OK"))

(%run-bench!)
