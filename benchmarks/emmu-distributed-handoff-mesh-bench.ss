;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Pass Live Apple Silicon M2 Pro Benchmark for ADR-0141:
;;;   EMMU Distributed json-proto Multi-Node Handoff Mesh, Anti-Split-Brain
;;;   Epoch Fencing & Live Dual-Node TCP Failover Closure.

(import :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-codec
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/emmu-distributed-handoff-serving
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(def (%now-us)
  (inexact->exact (floor (* (real-time) 1000000.0))))

(def (%mk-node-listener bundle)
  (let* ((cbank (make-gdn-cartridge-bank max-composed: 8))
         (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "pol-dhm" "src-model" slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "pol-dhm" "src-model" "dst-model" cbank coord tbl)))
        (let* ((disp (make-emmu-distributed-node-dispatcher bundle))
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

(def (main . _args)
  (displayln "=== ADR-0141 Apple Silicon M2 Pro Distributed Handoff Mesh Benchmark ===")
  (let* ((caps   (distributed-handoff-mesh-caps))
         (mesh-a (make-distributed-handoff-mesh "emmu-node-alpha"))
         (mesh-b (make-distributed-handoff-mesh "emmu-node-beta"))
         (tkt    "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
         (n-c11  2000))

    ;; [0] Pure Gerbil-Scheme `:std/crypto/digest` SHA-256 Envelope Export+Accept Cycle
    (let* ((t0 (real-time))
           (verified 0))
      (let lp ((i 0))
        (when (< i n-c11)
          (let ((sid (string-append "bench-sess-" (number->string i))))
            (distributed-handoff-mesh-register-owned! mesh-a sid 1001 epoch: 1)
            (let-values (((ok1 _s1 _r1 env)
                          (distributed-handoff-mesh-export! mesh-a sid 1001 "emmu-node-beta"
                                                            ticket-digest-hex: tkt)))
              (when ok1
                (let-values (((ok2 _s2 _r2 _ep)
                              (distributed-handoff-mesh-accept!
                                mesh-b sid 1001 "emmu-node-alpha"
                                (DistributedHandoffEnvelope-source-epoch env)
                                (DistributedHandoffEnvelope-target-epoch env)
                                (DistributedHandoffEnvelope-hop-count env)
                                (DistributedHandoffEnvelope-checkpoint-count env)
                                (DistributedHandoffEnvelope-ticket-digest-hex env)
                                (DistributedHandoffEnvelope-envelope-seal-hex env))))
                  (when ok2 (set! verified (+ verified 1)))))))
          (lp (+ i 1))))
      (let ((us-per (/ (* (- (real-time) t0) 1000000.0) n-c11)))
        (displayln "[0] Pure Scheme Export+SHA256+Accept Roundtrip (" n-c11 "x): "
                   us-per " us/pair (verified=" verified ", caps=" caps ")")))

    ;; [1] Pure Scheme Peer Scoring (2000x)
    (let* ((t0 (real-time))
           (ok-cnt 0))
      (let lp ((i 0))
        (when (< i n-c11)
          (when (> (distributed-handoff-mesh-peer-score-milli 900 200) 0)
            (set! ok-cnt (+ ok-cnt 1)))
          (lp (+ i 1))))
      (let ((us-per (/ (* (- (real-time) t0) 1000000.0) n-c11)))
        (displayln "[1] Pure Scheme Peer Score Milli (" n-c11 "x): "
                   us-per " us/call (admitted=" ok-cnt ")")))

    ;; [2] Deterministic 4-Peer Failover Selection
    (let* ((mesh  (make-distributed-handoff-mesh "emmu-node-alpha"))
           (peers (list (hash ("node_id" "emmu-node-alpha") ("ready" #t) ("draining" #t) ("quota_ok" #t) ("headroom_milli" 950) ("load_milli" 100))
                        (hash ("node_id" "emmu-node-beta")  ("ready" #t) ("draining" #f) ("quota_ok" #t) ("headroom_milli" 900) ("load_milli" 200))
                        (hash ("node_id" "emmu-node-gamma") ("ready" #t) ("draining" #f) ("quota_ok" #t) ("headroom_milli" 700) ("load_milli" 400))
                        (hash ("node_id" "emmu-node-delta") ("ready" #t) ("draining" #f) ("quota_ok" #f) ("headroom_milli" 990) ("load_milli" 50))))
           (t0    (real-time))
           (sel-n 0))
      (let lp ((i 0))
        (when (< i n-c11)
          (let-values (((ok? _st _rs _best _el)
                        (distributed-handoff-mesh-select-peer! mesh 1001 "emmu-node-alpha" peers)))
            (when ok? (set! sel-n (+ sel-n 1))))
          (lp (+ i 1))))
      (let ((us-per (/ (* (- (real-time) t0) 1000000.0) n-c11)))
        (displayln "[2] Deterministic 4-Peer Failover Selection (" n-c11 "x): "
                   us-per " us/select (selected=" sel-n ")")))

    ;; [3] Live Dual-Node Loopback TCP Failover Flow (drain -> select-peer -> export -> accept -> affinity)
    (let* ((pid   (number->string (##os-getpid)))
           (dir-a (string-append "/tmp/kont-adr0141-bench-a-" pid))
           (dir-b (string-append "/tmp/kont-adr0141-bench-b-" pid))
           (bnd-a (make-emmu-distributed-handoff-node-bundle "emmu-node-alpha" dir-a))
           (bnd-b (make-emmu-distributed-handoff-node-bundle "emmu-node-beta"  dir-b))
           (lst-a #f)
           (lst-b #f))
      (unwind-protect
        (begin
          (set! lst-a (%mk-node-listener bnd-a))
          (set! lst-b (%mk-node-listener bnd-b))
          (let ((pa  (unified-serving-http-listener-port lst-a))
                (pb  (unified-serving-http-listener-port lst-b))
                (sid "bench-dual-tcp-sess")
                (td  1001))
            (distributed-handoff-mesh-register-owned! (EmmuDistributedNodeBundle-mesh bnd-a) sid td epoch: 1)
            (distributed-protocol-bridge-register-session! (EmmuDistributedNodeBundle-bridge bnd-a) sid td "emmu-runtime-model" checkpoint-epoch: 1)
            (let ((t0 (real-time)))
              (let-values (((s1 b1) (%tcp-req pa "POST" "/v1/emmu/sessions/durable-stream/drain/begin"
                                      (tl-to-json (hash ("tenant_domain" td))))))
                (let ((tkt-seal (hash-get (tl-parse-json b1) "ticket_seal_sha256")))
                  (let-values (((s2 b2) (%tcp-req pa "POST" "/v1/protocols/handoff/export"
                                          (tl-to-json (hash ("tenant_domain" td)
                                                            ("session_id" sid)
                                                            ("target_node_id" "emmu-node-beta")
                                                            ("ticket_digest_hex" tkt-seal))))))
                    (let ((env (hash-get (tl-parse-json b2) "envelope")))
                      (let-values (((s3 _b3) (%tcp-req pb "POST" "/v1/protocols/handoff/accept"
                                               (tl-to-json (hash ("tenant_domain" td) ("envelope" env)))))
                                   ((s4 b4)  (%tcp-req pb "POST" "/v1/routing/cache-affinity"
                                               (tl-to-json (hash ("tenant_domain" td) ("session_id" sid))))))
                        (let ((ms (* (- (real-time) t0) 1000.0))
                              (jb (tl-parse-json b4)))
                          (displayln "[3] Live Dual-Node TCP Failover (drain+export+accept+affinity): "
                                     ms " ms (http=" s1 "/" s2 "/" s3 "/" s4
                                     ", node_b_locality=" (hash-get jb "locality")
                                     ", score_milli=" (hash-get jb "score_milli") ")"))))))))))
        (begin
          (when lst-a (stop-unified-serving-http-listener! lst-a))
          (when lst-b (stop-unified-serving-http-listener! lst-b))
          (release-emmu-distributed-handoff-node-bundle! bnd-a)
          (release-emmu-distributed-handoff-node-bundle! bnd-b))))
    (displayln "BENCH_ADR0141_DISTRIBUTED_HANDOFF_MESH_OK")))
