;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Pass Live Apple Silicon M2 Pro Benchmark for ADR-0143:
;;;   EMMU Distributed json-proto Cluster Quorum Lease Arbitration,
;;;   Per-Node Circuit Breaker, Idempotent Two-Phase Handoff & Automatic
;;;   3-Node Loopback TCP Failover Orchestration.

(import :tao3k/kontinuum/runtime/emmu-kv/cluster-quorum-failover
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu-kv/graceful-drain-checkpoint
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

  ;; [1] Pure Scheme Quorum Lease + Circuit Breaker + 2PC FSM (2000x)
  (let* ((iters 2000)
         (t0 (%now-us))
         (admitted
          (let lp ((i 0) (ok 0))
            (if (= i iters)
              ok
              (let-values (((q _qs _ql _qr _qn) (cluster-quorum-evaluate-lease-pure 42 3 2 0 #f i (+ i 1) 999 15000))
                           ((c _cs _cn _cr _cf _cp) (cluster-quorum-step-circuit-pure 'closed 0 2 0 5000 1000 #f 'success))
                           ((p _ps _pn _pi _pr) (cluster-quorum-step-tx-phase-pure 42 'idle 'prepare #t #t 11 22 11 22 1 1))
                           ((m _ms _mn _mi _mr) (cluster-quorum-step-tx-phase-pure 42 'prepared 'commit #t #t 11 22 11 22 1 1))
                           ((r _rs _rn _ri _rr) (cluster-quorum-step-tx-phase-pure 42 'committed 'commit #t #t 11 22 11 22 1 1)))
                (lp (+ i 1) (if (and q c p m r) (+ ok 1) ok))))))
         (dt-us (max 1 (- (%now-us) t0))))
    (displayln "[1] Pure Scheme Quorum+Circuit+2PC+Replay (" iters "x): "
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
