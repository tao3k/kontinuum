;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 3-Node Isolated Loopback TCP Actor-Fanout Integration Suite for ADR-0150:
;;;   Scheme-First Federated EMMU Merkle Prefix Bloom Inventory Gossip,
;;;   Zero-False-Negative Hot-Prefix Discovery & Bounded Read-Only Replica Prewarm.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
        :tao3k/kontinuum/runtime/residency/topology-governor
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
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
        :tao3k/kontinuum/server/http-plane/emmu-federated-bloom-serving)

(export emmu-federated-bloom-inventory-test)

(def (%make-isolated-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 4))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    8 4 77 "policy-adr0150" "base-model"
                    slack-budget-us: 25000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      77 "policy-adr0150" "base-model" "target-model"
                      cbank coord tbl)))
        env))))

(def (%start-fbi-node node-id dir cluster-id audit-ctrl)
  (let* ((wt (new-async-microkernel-wave-table (%make-isolated-env)))
         (bundle (make-emmu-federated-bloom-node-bundle
                   node-id dir cluster-id: cluster-id audit-ctrl: audit-ctrl))
         (disp (make-emmu-federated-bloom-node-dispatcher bundle))
         (gw (new-unified-serving-gateway wt emmu-dispatcher: disp))
         (lst (start-unified-serving-http-listener! gw port: 0)))
    (values bundle lst (unified-serving-http-listener-port lst))))

(def (%http-json port method path payload-hash)
  (let* ((body (if payload-hash (tl-to-json payload-hash) ""))
         (resp (router-backend-http-request
                 `((host . "127.0.0.1") (port . ,port))
                 method path body ""))
         (st (if (pair? resp) (let ((p (assoc 'status resp))) (if p (cdr p) 500)) 500))
         (rb (if (pair? resp) (let ((p (assoc 'body resp))) (if p (cdr p) "")) ""))
         (j (and (string? rb) (tl-parse-json rb))))
    (values st j)))

(def emmu-federated-bloom-inventory-test
  (test-suite "ADR-0150 Scheme-First Federated Bloom Inventory Gossip & Replica Prewarm"

    (test-case "1. Scheme-first caps, 8-level json-proto, 17-route convergence & zero-FN Bloom"
      (check (substrate-federated-bloom-capabilities) => 31)
      (check (substrate-has-federated-bloom-inventory?) => #t)
      (check (length (emmu-distributed-control-routes-manifest)) => 17)
      (check (emmu-distributed-control-primary-route? "GET" "/v1/protocols/inventory/telemetry") => #t)
      (check (emmu-distributed-control-primary-route? "POST" "/v1/protocols/inventory/gossip") => #t)
      (check (emmu-distributed-control-primary-route? "POST" "/v1/protocols/inventory/discover-peers") => #t)
      (check (emmu-distributed-control-primary-route? "POST" "/v1/protocols/inventory/prewarm") => #t)
      (check (emmu-distributed-control-path-group "/v1/protocols/inventory/prewarm") => 'inventory)
      (let* ((reg (make-protocol-registry))
             (ids (protocol-registry-ids reg))
             (prof (protocol-registry-get reg "kontinuum-emmu-federated-bloom-v1")))
        (check (>= (length ids) 11) => #t)
        (check (object? prof) => #t)
        (check (.ref prof 'protocol-id) => "kontinuum-emmu-federated-bloom-v1")
        (check (.ref prof 'extends) => "kontinuum-emmu-topology-governor-v1")
        (check (.ref prof 'sse-streaming) => #t))
      ;; Zero false negatives over 100 deterministic prefix hashes + monotone OR-merge
      (let ((ba (emmu-bloom-make-empty))
            (bb (emmu-bloom-make-empty))
            (bm (emmu-bloom-make-empty)))
        (let lp ((i 0))
          (when (< i 50)
            (emmu-bloom-insert-u32v! ba (+ 1000 (* i 97)) (+ 2000 (* i 131)))
            (emmu-bloom-insert-u32v! bb (+ 5000 (* i 73)) (+ 9000 (* i 193)))
            (lp (+ i 1))))
        (emmu-bloom-merge-or-u32v! bm ba bb)
        (let ((pop-a (emmu-bloom-popcount-u32v ba))
              (pop-b (emmu-bloom-popcount-u32v bb))
              (pop-m (emmu-bloom-popcount-u32v bm))
              (ov    (emmu-bloom-overlap-u32v ba bb)))
          (check (> pop-a 0) => #t)
          (check (<= ov (min pop-a pop-b)) => #t)
          (check (<= pop-m 256) => #t)
          (check (>= pop-m pop-a) => #t)
          (check (>= pop-m pop-b) => #t))
        (let lp ((i 0))
          (when (< i 50)
            (check (emmu-bloom-contains-u32v? ba (+ 1000 (* i 97)) (+ 2000 (* i 131))) => #t)
            (check (emmu-bloom-contains-u32v? bm (+ 1000 (* i 97)) (+ 2000 (* i 131))) => #t)
            (check (emmu-bloom-contains-u32v? bm (+ 5000 (* i 73)) (+ 9000 (* i 193))) => #t)
            (lp (+ i 1))))))

    (test-case "2. 18 adversarial red-team admission & seal integrity guards"
      (let* ((empty (emmu-bloom-empty-hex))
             (b1 (emmu-bloom-insert-prefix empty 111 222))
             (seal (compute-emmu-gossip-seal "cls" "node-a" 77 1 1 30000 1000 b1))
             (bad-seal (string-append "f" (substring seal 1 64))))
        (check (verify-emmu-gossip-seal? "cls" "node-a" 77 1 1 30000 1000 b1 seal) => #t)
        (check (verify-emmu-gossip-seal? "cls" "node-a" 77 1 1 30000 1000 b1 bad-seal) => #f)
        (check (verify-emmu-gossip-seal? "cls" "node-b" 77 1 1 30000 1000 b1 seal) => #f)
        ;; Gossip rejections
        (check (cdr (assq 'http-status (emmu-admit-gossip-digest 0 1 0 1 30000 1000 1050 #t empty b1))) => 403)
        (check (cdr (assq 'http-status (emmu-admit-gossip-digest 77 0 0 1 30000 1000 1050 #t empty b1))) => 400)
        (check (cdr (assq 'http-status (emmu-admit-gossip-digest 77 1 0 70000 30000 1000 1050 #t empty b1))) => 400)
        (check (cdr (assq 'http-status (emmu-admit-gossip-digest 77 1 0 1 0 1000 1050 #t empty b1))) => 400)
        (check (cdr (assq 'http-status (emmu-admit-gossip-digest 77 1 0 1 4000000 1000 1050 #t empty b1))) => 400)
        (check (cdr (assq 'http-status (emmu-admit-gossip-digest 77 1 0 1 30000 1000 1050 #t "badhex" b1))) => 400)
        (check (cdr (assq 'http-status (emmu-admit-gossip-digest 77 1 0 1 30000 1000 1050 #f empty b1))) => 422)
        (check (cdr (assq 'http-status (emmu-admit-gossip-digest 77 3 3 1 30000 1000 1050 #t empty b1))) => 409)
        (check (cdr (assq 'http-status (emmu-admit-gossip-digest 77 2 3 1 30000 1000 1050 #t empty b1))) => 409)
        (check (cdr (assq 'http-status (emmu-admit-gossip-digest 77 4 3 1 500 1000 2000 #t empty b1))) => 410)
        ;; Prewarm rejections, skips, and reserve headroom clamping
        (check (cdr (assq 'http-status (emmu-plan-replica-prewarm 0 10 5 8 16 128 32 #f #f #f))) => 403)
        (check (cdr (assq 'http-status (emmu-plan-replica-prewarm 77 10 5 0 16 128 32 #f #f #f))) => 400)
        (check (cdr (assq 'http-status (emmu-plan-replica-prewarm 77 10 5 65 16 128 32 #f #f #f))) => 400)
        (check (cdr (assq 'http-status (emmu-plan-replica-prewarm 77 10 5 8 16 128 32 #f #t #f))) => 503)
        (check (cdr (assq 'http-status (emmu-plan-replica-prewarm 77 10 5 8 16 128 32 #f #f #t))) => 503)
        (check (cdr (assq 'http-status (emmu-plan-replica-prewarm 77 10 5 8 16 32 32 #f #f #f))) => 503)
        (let ((cold (emmu-plan-replica-prewarm 77 2 5 8 16 128 32 #f #f #f))
              (warm (emmu-plan-replica-prewarm 77 10 5 8 16 128 32 #t #f #f))
              (clamped (emmu-plan-replica-prewarm 77 10 5 32 24 90 80 #f #f #f)))
          (check (cdr (assq 'action cold)) => 'skip-cold)
          (check (cdr (assq 'planned-blocks cold)) => 0)
          (check (cdr (assq 'action warm)) => 'skip-already-warm)
          (check (cdr (assq 'planned-blocks warm)) => 0)
          (check (cdr (assq 'action clamped)) => 'prewarm)
          (check (cdr (assq 'planned-blocks clamped)) => 10)
          (check (cdr (assq 'remaining-free-blocks clamped)) => 80)
          (check (cdr (assq 'policy-bits clamped)) => 0))))

    (test-case "3. Live 3-Node Loopback TCP Gossip Broadcast, Zero-FN Peer Discovery & Live Prewarm"
      (let* ((pid (number->string (##os-getpid)))
             (dir-a (string-append "/tmp/kont-adr0150-node-a-" pid))
             (dir-b (string-append "/tmp/kont-adr0150-node-b-" pid))
             (dir-c (string-append "/tmp/kont-adr0150-node-c-" pid))
             (cluster-id "kont-cluster-adr0150")
             (audit-dir (string-append "/tmp/kont-adr0150-audit-" pid))
             (audit-ctrl (make-audit-chain-policy-controller audit-dir)))
        (let-values (((ba srva porta) (%start-fbi-node "node-a" dir-a cluster-id audit-ctrl))
                     ((bb srvb portb) (%start-fbi-node "node-b" dir-b cluster-id audit-ctrl))
                     ((bc srvc portc) (%start-fbi-node "node-c" dir-c cluster-id audit-ctrl)))
          (unwind-protect
            (begin
              ;; Verify telemetry reports Scheme-first engine + 0 new C files + 17 converged routes
              (let-values (((st j) (%http-json portc "GET" "/v1/protocols/inventory/telemetry" #f)))
                (check st => 200)
                (check (hash-get j "execution_engine") => "aot-gerbil-scheme-fixnum-u32v")
                (check (hash-get j "new_c_files") => 0)
                (check (hash-get j "converged_control_route_count") => 17))
              ;; Register hot prefix (9001, 4242) on node-a and another prefix (7777, 8888) on node-b
              (federated-bloom-mesh-register-local-prefix!
                (EmmuFederatedBloomNodeBundle-mesh ba) 77 9001 4242 hit-delta: 8)
              (federated-bloom-mesh-register-local-prefix!
                (EmmuFederatedBloomNodeBundle-mesh ba) 77 9002 4243 hit-delta: 3)
              (federated-bloom-mesh-register-local-prefix!
                (EmmuFederatedBloomNodeBundle-mesh bb) 77 7777 8888 hit-delta: 5)
              ;; Live TCP gossip broadcast from node-a -> node-b & node-c
              (let-values (((st j) (%http-json porta "POST" "/v1/protocols/inventory/gossip"
                                     (hash ("tenant_domain" 77)
                                           ("source_host" "127.0.0.1")
                                           ("source_port" porta)
                                           ("ttl_ms" 30000)
                                           ("sent_ms" 10000)
                                           ("now_ms" 10100)
                                           ("free_kv_blocks" 192)
                                           ("broadcast_peers"
                                            (list (hash ("node_id" "node-b") ("host" "127.0.0.1") ("port" portb))
                                                  (hash ("node_id" "node-c") ("host" "127.0.0.1") ("port" portc))))))))
                (check st => 200)
                (check (hash-get j "delivered_count") => 2))
              ;; Live TCP gossip broadcast from node-b -> node-c
              (let-values (((st j) (%http-json portb "POST" "/v1/protocols/inventory/gossip"
                                     (hash ("tenant_domain" 77)
                                           ("source_host" "127.0.0.1")
                                           ("source_port" portb)
                                           ("ttl_ms" 30000)
                                           ("sent_ms" 10050)
                                           ("now_ms" 10120)
                                           ("free_kv_blocks" 160)
                                           ("broadcast_peers"
                                            (list (hash ("node_id" "node-c") ("host" "127.0.0.1") ("port" portc))))))))
                (check st => 200)
                (check (hash-get j "delivered_count") => 1))
              ;; Replay same epoch from node-a -> node-c rejected with 409 stale-epoch
              (let* ((dig-a (federated-bloom-mesh-local-digest
                              (EmmuFederatedBloomNodeBundle-mesh ba) 77 ttl-ms: 30000 sent-ms: 10000)))
                (let-values (((st j) (%http-json portc "POST" "/v1/protocols/inventory/gossip"
                                       (hash ("tenant_domain" 77)
                                             ("source_node_id" "node-a")
                                             ("inventory_epoch" (cdr (assq 'inventory-epoch dig-a)))
                                             ("prefix_count" (cdr (assq 'prefix-count dig-a)))
                                             ("ttl_ms" 30000)
                                             ("sent_ms" 10000)
                                             ("now_ms" 10200)
                                             ("bloom_hex" (cdr (assq 'bloom-hex dig-a)))
                                             ("seal_hex" (cdr (assq 'seal-hex dig-a)))))))
                  (check st => 409)
                  (check (hash-get j "status") => "stale-epoch"))
                ;; Tampered seal rejected with 422
                (let-values (((st j) (%http-json portc "POST" "/v1/protocols/inventory/gossip"
                                       (hash ("tenant_domain" 77)
                                             ("source_node_id" "node-a")
                                             ("inventory_epoch" (+ (cdr (assq 'inventory-epoch dig-a)) 1))
                                             ("prefix_count" (cdr (assq 'prefix-count dig-a)))
                                             ("ttl_ms" 30000)
                                             ("sent_ms" 10000)
                                             ("now_ms" 10200)
                                             ("bloom_hex" (cdr (assq 'bloom-hex dig-a)))
                                             ("seal_hex" "0000000000000000000000000000000000000000000000000000000000000000")))))
                  (check st => 422)
                  (check (hash-get j "status") => "tampered-seal")))
              ;; Zero-FN peer discovery on node-c for hot prefix (9001, 4242) ranks node-a #1!
              (let-values (((st j) (%http-json portc "POST" "/v1/protocols/inventory/discover-peers"
                                     (hash ("tenant_domain" 77)
                                           ("hash_hi" 9001)
                                           ("hash_lo" 4242)))))
                (check st => 200)
                (check (>= (hash-get j "matched_peer_count") 1) => #t)
                (check (hash-get (car (hash-get j "peers")) "node_id") => "node-a")
                (check (hash-get (car (hash-get j "peers")) "bloom_hit") => #t))
              ;; Live remote TCP bounded replica prewarm: node-a prewarms hot prefix onto node-c
              (let-values (((st j) (%http-json porta "POST" "/v1/protocols/inventory/prewarm"
                                     (hash ("tenant_domain" 77)
                                           ("target_node_id" "node-c")
                                           ("target_host" "127.0.0.1")
                                           ("target_port" portc)
                                           ("hash_hi" 9001)
                                           ("hash_lo" 4242)
                                           ("hit_count" 8)
                                           ("hot_hit_threshold" 4)
                                           ("requested_blocks" 24)
                                           ("max_prewarm_blocks" 16)
                                           ("target_free_kv_blocks" 100)
                                           ("min_reserve_kv_blocks" 88)
                                           ("execute_live" #t)))))
                (check st => 200)
                (check (hash-get j "action") => "prewarm")
                ;; Clamped by reserve headroom: min(24, 16, 100-88=12) = 12, remaining = 88!
                (check (hash-get j "planned_blocks") => 12)
                (check (hash-get j "remaining_free_blocks") => 88)
                (let ((lp (hash-get j "live_prewarm")))
                  (check (hash-get lp "live_executed") => #t)
                  (check (hash-get lp "http_status") => 200)
                  (check (emmu-bloom-contains-prefix? (hash-get lp "target_bloom_hex") 9001 4242) => #t)))
              ;; Verify audit chain integrity
              (let ((vr (verify-emmu-audit-chain audit-ctrl)))
                (check (cdr (assq 'valid? vr)) => #t)
                (check (>= (cdr (assq 'entries-verified vr)) 4) => #t)))
            (begin
              (stop-unified-serving-http-listener! srva)
              (stop-unified-serving-http-listener! srvb)
              (stop-unified-serving-http-listener! srvc)
              (release-emmu-federated-bloom-node-bundle! ba)
              (release-emmu-federated-bloom-node-bundle! bb)
              (release-emmu-federated-bloom-node-bundle! bc))))))

    (test-case "4. 8-Thread Actor-Fanout 200-Op Concurrent Bloom & Prewarm Stress"
      (let* ((mesh (make-federated-bloom-inventory-mesh "fanout-node" cluster-id: "fanout-cluster"))
             (threads
               (let lp ((tid 0) (acc '()))
                 (if (= tid 8)
                   acc
                   (lp (+ tid 1)
                       (cons
                         (spawn
                           (lambda ()
                             (let loop ((i 0))
                               (when (< i 25)
                                 (let ((hi (+ 10000 (* tid 100) i))
                                       (lo (+ 20000 (* tid 100) i)))
                                   (federated-bloom-mesh-register-local-prefix! mesh 77 hi lo)
                                   (federated-bloom-mesh-discover-peers mesh 77 hi lo)
                                   (federated-bloom-mesh-plan-prewarm!
                                     mesh 77 "peer-z" hi lo 6 3 8 16 128 32))
                                 (loop (+ i 1))))))
                         acc))))))
        (for-each thread-join! threads)
        (let ((t (federated-bloom-mesh-telemetry mesh)))
          (check (cdr (assq 'local-prefix-count t)) => 200)
          (check (cdr (assq 'discover-count t)) => 200)
          (check (cdr (assq 'prewarm-admitted-count t)) => 200)
          (check (cdr (assq 'prewarm-blocks-total t)) => 1600))))))
