;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Pass Live Apple Silicon M2 Pro Benchmark for ADR-0150:
;;;   Scheme-First AOT-Compiled 256-bit Merkle Prefix Bloom Filter (8 x u32 fixnum),
;;;   Gossip Anti-Entropy, Bounded Replica Prewarm & Live 3-Node Loopback TCP.

(import :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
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

(def (%now-us)
  (inexact->exact (round (* (time->seconds (current-time)) 1000000.0))))

(def (%make-isolated-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 4))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    8 4 77 "policy-adr0150-bench" "base-model"
                    slack-budget-us: 25000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      77 "policy-adr0150-bench" "base-model" "target-model"
                      cbank coord tbl)))
        env))))

(def (%start-node nid dir cid ac)
  (let* ((wt (new-async-microkernel-wave-table (%make-isolated-env)))
         (b (make-emmu-federated-bloom-node-bundle nid dir cluster-id: cid audit-ctrl: ac))
         (d (make-emmu-federated-bloom-node-dispatcher b))
         (gw (new-unified-serving-gateway wt emmu-dispatcher: d))
         (lst (start-unified-serving-http-listener! gw port: 0)))
    (values b lst (unified-serving-http-listener-port lst))))

(def (run-bench)
  (displayln "=== ADR-0150 Apple Silicon M2 Pro Scheme-First Federated Bloom Benchmark ===")
  (displayln "  engine=aot-gerbil-scheme-fixnum-u32v new_c_files=0 new_ffi_files=0 caps="
             (substrate-federated-bloom-capabilities))

  ;; [0] Pure AOT-Compiled Scheme 256-bit Bloom Insert + Contains + Merge + Overlap (10000x)
  (let* ((ba (emmu-bloom-make-empty))
         (bb (emmu-bloom-make-empty))
         (bm (emmu-bloom-make-empty))
         (t0 (%now-us))
         (hits 0))
    (let lp ((i 0))
      (when (< i 10000)
        (emmu-bloom-insert-u32v! ba (+ 1000 i) (+ 5000 i))
        (when (emmu-bloom-contains-u32v? ba (+ 1000 i) (+ 5000 i))
          (set! hits (+ hits 1)))
        (emmu-bloom-merge-or-u32v! bm ba bb)
        (emmu-bloom-overlap-u32v bm ba)
        (lp (+ i 1))))
    (let* ((dt (- (%now-us) t0))
           (per (/ (* 1.0 dt) 10000.0)))
      (displayln "[0] Pure Scheme u32v Bloom Insert+Contains+Merge+Overlap (10000x): "
                 dt " us total, " per " us/cycle (hits=" hits ")")))

  ;; [1] Pure AOT-Compiled Scheme Prewarm Admission (10000x)
  (let* ((t0 (%now-us))
         (tot-blks 0))
    (let lp ((i 0))
      (when (< i 10000)
        (let ((r (emmu-plan-replica-prewarm 77 12 4 24 16 128 96 #f #f #f)))
          (set! tot-blks (+ tot-blks (cdr (assq 'planned-blocks r)))))
        (lp (+ i 1))))
    (let* ((dt (- (%now-us) t0))
           (per (/ (* 1.0 dt) 10000.0)))
      (displayln "[1] Pure Scheme Prewarm Admission (10000x): "
                 dt " us total, " per " us/call (planned_total=" tot-blks ")")))

  ;; [2] Existing Raw-Byte FIPS 180-4 SHA-256 Gossip Seal + Constant-Time Verify (2000x)
  (let* ((bhex (emmu-bloom-insert-prefix (emmu-bloom-empty-hex) 9001 4242))
         (t0 (%now-us))
         (verified 0))
    (let lp ((i 0))
      (when (< i 2000)
        (let ((s (compute-emmu-gossip-seal "bench-cls" "node-a" 77 (+ i 1) 4 30000 10000 bhex)))
          (when (verify-emmu-gossip-seal? "bench-cls" "node-a" 77 (+ i 1) 4 30000 10000 bhex s)
            (set! verified (+ verified 1))))
        (lp (+ i 1))))
    (let* ((dt (- (%now-us) t0))
           (per (/ (* 1.0 dt) 2000.0)))
      (displayln "[2] FIPS 180-4 SHA-256 Gossip Seal+Verify (2000x, zero new C): "
                 dt " us total, " per " us/pair (verified=" verified ")")))

  ;; [3] Live 3-Node Loopback TCP Broadcast Gossip + Discover + Live Prewarm (3 rounds)
  (let* ((pid (number->string (##os-getpid)))
         (cid "bench-cluster-adr0150")
         (ac (make-audit-chain-policy-controller (string-append "/tmp/kont-adr0150-bench-audit-" pid))))
    (let-values (((ba sa pa) (%start-node "node-a" (string-append "/tmp/kont-adr0150-ba-" pid) cid ac))
                 ((bb sb pb) (%start-node "node-b" (string-append "/tmp/kont-adr0150-bb-" pid) cid ac))
                 ((bc sc pc) (%start-node "node-c" (string-append "/tmp/kont-adr0150-bc-" pid) cid ac)))
      (unwind-protect
        (let lp ((r 1))
          (when (<= r 3)
            (let* ((hi (+ 8000 r))
                   (lo (+ 9000 r))
                   (t0 (%now-us)))
              (federated-bloom-mesh-register-local-prefix!
                (EmmuFederatedBloomNodeBundle-mesh ba) 77 hi lo hit-delta: 6)
              (let* ((r1 (router-backend-http-request
                           `((host . "127.0.0.1") (port . ,pa))
                           "POST" "/v1/protocols/inventory/gossip"
                           (tl-to-json
                             (hash ("tenant_domain" 77)
                                   ("source_host" "127.0.0.1") ("source_port" pa)
                                   ("ttl_ms" 30000) ("sent_ms" (+ 10000 (* r 100))) ("now_ms" (+ 10010 (* r 100)))
                                   ("broadcast_peers"
                                    (list (hash ("node_id" "node-b") ("host" "127.0.0.1") ("port" pb))
                                          (hash ("node_id" "node-c") ("host" "127.0.0.1") ("port" pc))))))
                           ""))
                     (r2 (router-backend-http-request
                           `((host . "127.0.0.1") (port . ,pc))
                           "POST" "/v1/protocols/inventory/discover-peers"
                           (tl-to-json (hash ("tenant_domain" 77) ("hash_hi" hi) ("hash_lo" lo)))
                           ""))
                     (r3 (router-backend-http-request
                           `((host . "127.0.0.1") (port . ,pa))
                           "POST" "/v1/protocols/inventory/prewarm"
                           (tl-to-json
                             (hash ("tenant_domain" 77)
                                   ("target_node_id" "node-c") ("target_host" "127.0.0.1") ("target_port" pc)
                                   ("hash_hi" hi) ("hash_lo" lo)
                                   ("hit_count" 8) ("hot_hit_threshold" 4)
                                   ("requested_blocks" 16) ("max_prewarm_blocks" 16)
                                   ("target_free_kv_blocks" 120) ("min_reserve_kv_blocks" 80)
                                   ("bloom_already_resident" #f)
                                   ("execute_live" #t)))
                           ""))
                     (ms (/ (- (%now-us) t0) 1000.0)))
                (displayln "[3] Live 3-Node TCP Round " r ": " ms " ms"
                           " (gossip=" (cdr (assoc 'status r1))
                           " discover=" (cdr (assoc 'status r2))
                           " prewarm=" (cdr (assoc 'status r3)) ")")))
            (lp (+ r 1))))
        (begin
          (stop-unified-serving-http-listener! sa)
          (stop-unified-serving-http-listener! sb)
          (stop-unified-serving-http-listener! sc)
          (release-emmu-federated-bloom-node-bundle! ba)
          (release-emmu-federated-bloom-node-bundle! bb)
          (release-emmu-federated-bloom-node-bundle! bc)))))

  (displayln "BENCH_ADR0150_FEDERATED_BLOOM_OK"))

(run-bench)
