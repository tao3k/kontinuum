;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Integration & Architectural Boundary Verification Suite for ADR-0153:
;;;   Pure Gerbil-Scheme vs Minimal-C Boundary & Full Distributed EMMU De-C Cutover
;;;   (`Runtime.emmu +scheme-pure-boundary`).

(import :std/test
        (only-in :std/crypto/digest sha256)
        (only-in :std/encoding/hex hex-encode)
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-bridge
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh
        :tao3k/kontinuum/runtime/emmu-kv/cluster-quorum-failover
        :tao3k/kontinuum/runtime/emmu-kv/federated-quorum-reconciler
        :tao3k/kontinuum/runtime/residency/topology-governor
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
        :tao3k/kontinuum/runtime/residency/features/scheme-pure-boundary/objects)

(export emmu-pure-scheme-boundary-test)

(def emmu-pure-scheme-boundary-test
  (test-suite "ADR-0153 Pure Gerbil-Scheme Boundary & Distributed EMMU De-C Cutover"

    (test-case "Yuanxu DI Runtime.residency +scheme-pure-boundary contract & telemetry"
      (let* ((res (.get Runtime residency))
             (sb (.ref res 'scheme-pure-boundary))
             (tel ((.get sb scheme-pure-boundary-telemetry))))
        (check (object? sb) => #t)
        (check ((.get sb scheme-pure-boundary-caps)) => 31)
        (check ((.get sb scheme-pure-boundary-available?)) => #t)
        (check (cdr (assq 'policy-bits tel)) => 0)
        (check (cdr (assq 'crypto-provider tel)) => 'std-crypto-digest)
        (check (cdr (assq 'pure-scheme-domain-count tel)) => 7)
        (check (cdr (assq 'pure-scheme-ffi-imports tel)) => 0)
        (check (cdr (assq 'pure-scheme-c-files tel)) => 0)
        (check (cdr (assq 'continuation-frame-opaque? tel)) => #f)
        (for-each
          (lambda (dom)
            (check ((.get sb scheme-pure-domain-transparent?) dom) => #t))
          '(distributed-protocol-bridge
            distributed-handoff-mesh
            cluster-quorum-failover
            federated-quorum-reconciler
            topology-governor
            federated-bloom-inventory
            durable-streaming-checkpoint))
        (check ((.get sb scheme-pure-domain-transparent?) 'uma-headroom-probe) => #f)
        (check ((.get sb scheme-pure-domain-transparent?) 'metal-uma-command-encoder) => #f)))

    (test-case "Gerbil stdlib :std/crypto/digest NIST FIPS 180-4 SHA-256 vectors"
      (check (hex-encode (sha256 (u8vector)))
             => "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
      (check (hex-encode (sha256 (string->utf8 "abc")))
             => "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
      (check (hex-encode (sha256 (string->utf8 "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")))
             => "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"))

    (test-case "All 15 obsolete distributed EMMU C/FFI files physically deleted"
      (for-each
        (lambda (p)
          (check (file-exists? p) => #f))
        '("csrc/include/kont_emmu_distributed_protocol_bridge.h"
          "csrc/core/substrate_distributed_protocol_bridge.c"
          "csrc/ffi-distributed-protocol-bridge.ss"
          "csrc/include/kont_emmu_distributed_handoff_mesh.h"
          "csrc/core/substrate_distributed_handoff_mesh.c"
          "csrc/ffi-distributed-handoff-mesh.ss"
          "csrc/include/kont_emmu_cluster_quorum_failover.h"
          "csrc/core/substrate_cluster_quorum_failover.c"
          "csrc/ffi-cluster-quorum-failover.ss"
          "csrc/include/kont_emmu_federated_quorum_reconciler.h"
          "csrc/core/substrate_federated_quorum_reconciler.c"
          "csrc/ffi-federated-quorum-reconciler.ss"
          "csrc/include/kont_emmu_topology_governor.h"
          "csrc/core/substrate_topology_governor.c"
          "csrc/ffi-topology-governor.ss"
          "csrc/include/kont_emmu_durable_streaming_checkpoint.h"
          "csrc/core/substrate_durable_streaming_checkpoint.c"
          "csrc/ffi-durable-streaming-checkpoint.ss")))

    (test-case "End-to-end pure-Scheme parity across all 6 distributed EMMU domains"
      ;; 1. Protocol Bridge fingerprint & affinity
      (let* ((br (make-distributed-protocol-bridge "pure-node-a"))
             (fp (distributed-protocol-bridge-compute-fingerprint 42 7 3 "sess-pure")))
        (check (distributed-protocol-bridge-caps) => 31)
        (check (string-length fp) => 16)
        (distributed-protocol-bridge-register-session! br "sess-pure" 42 "family-a-model")
        (let ((hit (distributed-protocol-bridge-probe-affinity! br 42 "family-a-other" session-id: "sess-pure"))
              (xtn (distributed-protocol-bridge-probe-affinity! br 99 "family-a-other" session-id: "sess-pure")))
          (check (cdr (assq 'resident? hit)) => #t)
          (check (cdr (assq 'resident? xtn)) => #f)))

      ;; 2. Handoff Mesh export + constant-time SHA-256 accept + replay fence
      (let ((ma (make-distributed-handoff-mesh "pure-node-a"))
            (mb (make-distributed-handoff-mesh "pure-node-b")))
        (distributed-handoff-mesh-register-owned! ma "s-pure" 42 epoch: 1)
        (let-values (((ok1 st1 _r1 env)
                      (distributed-handoff-mesh-export! ma "s-pure" 42 "pure-node-b")))
          (check ok1 => #t)
          (check st1 => 200)
          (let-values (((ok2 st2 _r2 ep2)
                        (distributed-handoff-mesh-accept!
                          mb "s-pure" 42 "pure-node-a"
                          (DistributedHandoffEnvelope-source-epoch env)
                          (DistributedHandoffEnvelope-target-epoch env)
                          (DistributedHandoffEnvelope-hop-count env)
                          (DistributedHandoffEnvelope-checkpoint-count env)
                          (DistributedHandoffEnvelope-ticket-digest-hex env)
                          (DistributedHandoffEnvelope-envelope-seal-hex env))))
            (check ok2 => #t)
            (check st2 => 200)
            (check ep2 => 2))
          ;; Replay at same epoch -> 409 stale-epoch
          (let-values (((ok3 st3 r3 _ep3)
                        (distributed-handoff-mesh-accept!
                          mb "s-pure" 42 "pure-node-a"
                          (DistributedHandoffEnvelope-source-epoch env)
                          (DistributedHandoffEnvelope-target-epoch env)
                          (DistributedHandoffEnvelope-hop-count env)
                          (DistributedHandoffEnvelope-checkpoint-count env)
                          (DistributedHandoffEnvelope-ticket-digest-hex env)
                          (DistributedHandoffEnvelope-envelope-seal-hex env))))
            (check ok3 => #f)
            (check st3 => 409)
            (check r3 => 'stale-epoch))))

      ;; 3. Cluster Quorum Failover lease + 2PC + seal verify
      (let* ((cq (make-cluster-quorum-failover-coordinator "pure-node-b" cluster-size: 3))
             (seal (cluster-quorum-compute-tx-seal 42 "s-pure" "pure-node-a" "pure-node-b" 1 11 22 'prepare)))
        (check (cluster-quorum-verify-tx-seal 42 "s-pure" "pure-node-a" "pure-node-b" 1 11 22 'prepare seal) => #t)
        (let-values (((ok st _ls _rs _rec qn)
                      (cluster-quorum-acquire-lease! cq "s-pure" 42 "pure-node-b" 2 1)))
          (check ok => #t)
          (check st => 200)
          (check qn => 2)))

      ;; 4. Federated Reconciler batch evac + split-brain + stream reattach
      (let-values (((ok1 st1 es1 a1 d1 _c1) (federated-reconciler-plan-batch-evac-pure 42 10 4 2 1 1 4))
                   ((ok2 st2 out2 q2 wt2 _we2) (federated-reconciler-reconcile-split-brain-pure 42 5 2 2 5 2 2 #f))
                   ((ok3 st3 rs3 ns3 rc3) (federated-reconciler-validate-stream-reattach-pure 42 42 #t #f 5 5 2 2 3 0 8)))
        (check (and ok1 (= st1 200) (eq? es1 'partial) (= a1 8) (= d1 2)) => #t)
        (check (and (not ok2) (= st2 409) (eq? out2 'quarantine) q2 (= wt2 5)) => #t)
        (check (and ok3 (= st3 200) (eq? rs3 'granted) (= ns3 4) (= rc3 5)) => #t))

      ;; 5. Topology Governor affinity + SLA evac + case-insensitive seal
      (let* ((seal (topology-governor-compute-seal 42 1 8500 2500 6 "pure-cluster"))
             (upper (string-upcase seal)))
        (check (topology-governor-verify-seal 42 1 8500 2500 6 "pure-cluster" seal) => #t)
        (check (topology-governor-verify-seal 42 1 8500 2500 6 "pure-cluster" upper) => #t))

      ;; 6. Federated Bloom Inventory pure Scheme + :std/crypto/digest seal
      (let* ((b1 (emmu-bloom-insert-prefix +fbi-empty-bloom-hex+ #x12345678 #x9abcdef0))
             (gs (compute-emmu-gossip-seal "pure-cluster" "pure-node-a" 42 1 1 60000 1000 b1)))
        (check (emmu-bloom-contains-prefix? b1 #x12345678 #x9abcdef0) => #t)
        (check (verify-emmu-gossip-seal? "pure-cluster" "pure-node-a" 42 1 1 60000 1000 b1 gs) => #t)))

    (test-case "8-thread Actor-Fanout stress across pure-Scheme distributed EMMU plane"
      (let* ((threads
              (let lp ((i 0) (acc '()))
                (if (= i 8)
                  acc
                  (lp (+ i 1)
                      (cons
                        (spawn
                          (lambda ()
                            (let inner ((k 0) (ok 0))
                              (if (= k 200)
                                ok
                                (let* ((s (topology-governor-compute-seal 42 (+ (* i 1000) k 1) 8000 2000 4 "fanout-cluster"))
                                       (v (topology-governor-verify-seal 42 (+ (* i 1000) k 1) 8000 2000 4 "fanout-cluster" s)))
                                  (inner (+ k 1) (if v (+ ok 1) ok)))))))
                        acc)))))
             (totals (map thread-join! threads)))
        (check (apply + totals) => 1600)))))
