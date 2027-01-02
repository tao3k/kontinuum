;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Auto-Topology mTLS Handshake Bootstrap & Bucket-0 Epidemic Gossip Cadence Test
;;; (`t/yanxu/Server/staging-federation-gossip-cadence-test.ss`, `48.04`..`48.07`).

(import :std/test
        :std/string/utf8
        :std/time/time
        :std/sync/threads
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        (only-in :clan/poo/object .@ .call)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-transport-string->address)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-ensemble-capability-context-close!
                 host-ensemble-keystore-close!)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-prov-still-loopback+)
        (only-in :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
                 byzantine-mesh-create
                 byzantine-epistemic-mesh-bitset-u32
                 byzantine-mesh-popcount-fast)
        (only-in :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/objects
                 create-bucket-zero-gossip-state
                 bucket-zero-gossip-state-bitset-u32
                 bucket-zero-admit-crdt-frame!
                 bucket-zero-gossip-stats)
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/control-plane-handshake
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/hardware-capability-probe
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-control-actor
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-gossip-cadence)

(export staging-federation-gossip-cadence-test)

(def %gossip-cad-pass (string->utf8 "kontinuum-gossip-cadence-pass"))

(def (alist-val al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (wait-until pred (max-iters : :fixnum := 300))
  (let lp ((i 0))
    (cond
      ((pred) #t)
      ((fx>= i max-iters) #f)
      (else
       (thread-sleep! 0.01)
       (lp (fx+ i 1))))))

(def (make-live-gossip-node root-cap root-did expire hw-input (static-peers '()))
  (let* ((ks   (make-memory-keystore %gossip-cad-pass))
         (did  (Keystore-generate-key! ks))
         (cap  (open-capability-context ":memory:" ks))
         (_r   (CapabilityContext-add-root! cap root-did))
         (_a   (CapabilityContext-add-output-anchor!
                 cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire)))
         (eh   (open-ensemble-actor-host did cap))
         (addr (ensemble-host-listen! eh (host-transport-string->address "inet4:127.0.0.1:0")))
         (tr   (create-staging-ensemble-wire-transport
                 did +interconnect-prov-still-loopback+ #f 10 eh))
         (gs   (create-bucket-zero-gossip-state 64 1))
         (bm   (byzantine-mesh-create did 3 1 2048))
         (co   (create-pd-staging-handoff-coordinator tr gossip-state: gs epistemic-mesh: bm))
         (cp   (create-staging-control-plane-for-transport tr))
         (fs   (create-staging-federation-session did co cp 1))
         (hw   (probe-staging-hardware-from-input hw-input))
         (ca   (spawn-staging-control-actor! eh fs local-hw-cap: hw))
         (cst  (create-staging-federation-cadence-state
                 eh fs local-hw-cap: hw static-peers: static-peers))
         (stg  (make-staging-federation-cadence-stage cst)))
    (vector ks did cap eh addr tr gs bm co cp fs hw ca cst stg)))

(def (close-live-gossip-node! v)
  (stop-staging-control-actor! (vector-ref v 12))
  (ensemble-host-close! (vector-ref v 3))
  (host-ensemble-capability-context-close! (vector-ref v 2))
  (host-ensemble-keystore-close! (vector-ref v 0))
  (close-pd-staging-handoff-coordinator! (vector-ref v 8)))

(def staging-federation-gossip-cadence-test
  (test-suite "Auto-Topology mTLS Handshake & Bucket-0 Epidemic Gossip Cadence"

    (test-case "1. Unit: pack-federation-bucket-zero-gossip-frame fallback & no-gossip fail-closed"
      (let* ((tr1 (create-staging-ensemble-wire-transport
                    "did:key:unit-none" +interconnect-prov-still-loopback+ #f 10 #f))
             (co1 (create-pd-staging-handoff-coordinator tr1))
             (fs1 (create-staging-federation-session "did:key:unit-none" co1 #f 1))
             (tr2 (create-staging-ensemble-wire-transport
                    "did:key:unit-gs" +interconnect-prov-still-loopback+ #f 10 #f))
             (gs2 (create-bucket-zero-gossip-state 64 1))
             (co2 (create-pd-staging-handoff-coordinator tr2 gossip-state: gs2))
             (fs2 (create-staging-federation-session "did:key:unit-gs" co2 #f 3))
             (rx-gs (create-bucket-zero-gossip-state 64 3)))
        ;; No gossip state attached -> `#f`
        (check (pack-federation-bucket-zero-gossip-frame fs1 1) => #f)
        ;; Gossip-state-only fallback packs 4 KiB KWAV frame carrying bitset + cp epoch 3
        (u32vector-set! (bucket-zero-gossip-state-bitset-u32 gs2) 0 #x00001337)
        (let ((frame (pack-federation-bucket-zero-gossip-frame fs2 7 risk-mnats: 12 peer-votes-field: 42)))
          (check (u8vector? frame) => #t)
          (check (u8vector-length frame) => 4096)
          (check (bucket-zero-admit-crdt-frame! rx-gs frame 0) => 'admitted)
          (check (u32vector-ref (bucket-zero-gossip-state-bitset-u32 rx-gs) 0) => #x00001337)
          (check (alist-val (bucket-zero-gossip-stats rx-gs) 'votes-ignored) => 1))
        (close-pd-staging-handoff-coordinator! co1)
        (close-pd-staging-handoff-coordinator! co2)))

    (test-case "2. Live 3-node mTLS CadenceStageProto: auto-bootstrap, Bucket-0 CRDT convergence & adversarial fail-closed"
      (let* ((root-ks  (make-memory-keystore %gossip-cad-pass))
             (root-did (Keystore-generate-key! root-ks))
             (root-cap (open-capability-context ":memory:" root-ks))
             (_root    (CapabilityContext-add-root! root-cap root-did))
             (expire   (+ (inexact->exact (floor (time->seconds (current-time)))) 3600))
             (hw-tb5   (make-staging-hardware-probe-input
                         'macos 'apple-tb5 '("bridge0" "rdma_en0") 0 #f 0 'none #f #f 10))
             (hw-rc2   (make-staging-hardware-probe-input
                         'linux 'linux-rocev2 '("mlx5_0") 0 #f 0 'none #f #f 10))
             (nA (make-live-gossip-node root-cap root-did expire hw-tb5 '("did:key:unreachable-static-peer")))
             (nB (make-live-gossip-node root-cap root-did expire hw-rc2))
             (nC (make-live-gossip-node root-cap root-did expire hw-tb5))
             (didA (vector-ref nA 1)) (ehA (vector-ref nA 3)) (addrA (vector-ref nA 4))
             (bmA  (vector-ref nA 7)) (fsA (vector-ref nA 10)) (caA  (vector-ref nA 12))
             (cstA (vector-ref nA 13)) (stgA (vector-ref nA 14))
             (didB (vector-ref nB 1)) (ehB (vector-ref nB 3)) (addrB (vector-ref nB 4))
             (bmB  (vector-ref nB 7)) (fsB (vector-ref nB 10))
             (stgB (vector-ref nB 14))
             (didC (vector-ref nC 1)) (ehC (vector-ref nC 3)) (addrC (vector-ref nC 4))
             (bmC  (vector-ref nC 7)) (fsC (vector-ref nC 10))
             (stgC (vector-ref nC 14)))
        (unwind-protect
          (begin
            ;; Connect A <-> B and A <-> C over mTLS (NO manual offer bootstrap!)
            (ensemble-host-connect! ehA didB (list addrB))
            (ensemble-host-connect! ehB didA (list addrA))
            (ensemble-host-connect! ehA didC (list addrC))
            (ensemble-host-connect! ehC didA (list addrA))
            (check (wait-until
                     (lambda ()
                       (and (member didB (ensemble-host-connected-peer-dids ehA))
                            (member didC (ensemble-host-connected-peer-dids ehA))
                            (member didA (ensemble-host-connected-peer-dids ehB))
                            (member didA (ensemble-host-connected-peer-dids ehC)))))
                   => #t)
            ;; Distinct CRDT bits on A, B, C
            (u32vector-set! (byzantine-epistemic-mesh-bitset-u32 bmA) 0 #x000000A5) ; 4 bits
            (u32vector-set! (byzantine-epistemic-mesh-bitset-u32 bmB) 1 #x00005A00) ; 4 bits
            (u32vector-set! (byzantine-epistemic-mesh-bitset-u32 bmC) 2 #x00030001) ; 3 bits
            ;; Stage metadata & Tick 1 on Node A: auto-bootstraps B & C + accounts unreachable static peer fault
            (check (.@ stgA name) => 'staging-federation-cadence)
            (.call stgA .on-fire! #f)
            (let ((snap1 (.call stgA .snapshot)))
              (check (alist-val snap1 'ticks) => 1)
              (check (alist-val snap1 'bootstraps-sent) => 2)
              (check (alist-val snap1 'gossip-frames-sent) => 0)
              (check (alist-val snap1 'send-faults) => 1)
              (check (alist-val snap1 'static-peer-count) => 1))
            ;; Wait for automatic bi-directional Offer/OfferAck reciprocation on A, B, C
            (check (wait-until
                     (lambda ()
                       (and (federation-peer-authenticated? fsA didB)
                            (federation-peer-authenticated? fsA didC)
                            (federation-peer-authenticated? fsB didA)
                            (federation-peer-authenticated? fsC didA))))
                   => #t)
            ;; Tick 2 on Node A: ZERO extra bootstraps, ZERO extra unreachable faults,
            ;; broadcasts Bucket-0 4 KiB KWAV gossip to both B and C!
            (.call stgA .on-fire! #f)
            (let ((snap2 (staging-federation-cadence-snapshot cstA)))
              (check (alist-val snap2 'ticks) => 2)
              (check (alist-val snap2 'bootstraps-sent) => 2)
              (check (alist-val snap2 'gossip-rounds) => 1)
              (check (alist-val snap2 'gossip-frames-sent) => 2)
              (check (alist-val snap2 'send-faults) => 1))
            (check (wait-until
                     (lambda ()
                       (and (fx= (u32vector-ref (byzantine-epistemic-mesh-bitset-u32 bmB) 0) #x000000A5)
                            (fx= (u32vector-ref (byzantine-epistemic-mesh-bitset-u32 bmC) 0) #x000000A5))))
                   => #t)
            ;; Tick on B & C -> Node A converges full 3-node CRDT union (4 + 4 + 3 = 11 bits)
            (.call stgB .on-fire! #f)
            (.call stgC .on-fire! #f)
            (check (wait-until
                     (lambda ()
                       (and (fx= (u32vector-ref (byzantine-epistemic-mesh-bitset-u32 bmA) 1) #x00005A00)
                            (fx= (u32vector-ref (byzantine-epistemic-mesh-bitset-u32 bmA) 2) #x00030001))))
                   => #t)
            (check (byzantine-mesh-popcount-fast bmA) => 11)
            (check (alist-val (staging-control-actor-snapshot caA) 'gossip-admitted) => 2)
            ;; Adversarial 1: Law-3 risk > 105 mnats poison frame from authenticated B -> fail-closed!
            (u32vector-set! (byzantine-epistemic-mesh-bitset-u32 bmB) 3 #x00FFFFFF)
            (check (ensemble-publish-staging-gossip!
                     ehB fsB peer-dids: (list didA) epoch-seq: 99 risk-mnats: 106 peer-votes-field: 777)
                   => 1)
            (check (wait-until
                     (lambda () (fx>= (alist-val (staging-control-actor-snapshot caA) 'gossip-rejected) 1)))
                   => #t)
            (check (u32vector-ref (byzantine-epistemic-mesh-bitset-u32 bmA) 3) => 0)
            ;; Adversarial 2: Truncated gossip frame -> malformed-rejected!
            (ensemble-host-send-raw-slab!
              ehB didA +staging-control-actor-default-name+ +staging-gossip-wire-tag+ 0 0
              (make-u8vector 128 0))
            (check (wait-until
                     (lambda () (fx>= (alist-val (staging-control-actor-snapshot caA) 'malformed-rejected) 1)))
                   => #t)
            ;; Adversarial 3: Revoked peer C zombie gossip -> rejected BEFORE touching bitset!
            (federation-failover-and-revoke-cascade! fsA didC 10 '())
            (check (federation-peer-authenticated? fsA didC) => #f)
            ;; With default `require-auth?: #t`, Node A refuses to broadcast to revoked Node C
            (check (ensemble-publish-staging-gossip! ehA fsA peer-dids: (list didC) epoch-seq: 101) => 0)
            ;; Even if C forces a wire frame directly to A (`require-auth?: #f`), A drops it fail-closed!
            (u32vector-set! (byzantine-epistemic-mesh-bitset-u32 bmC) 4 #x0000BEEF)
            (check (ensemble-publish-staging-gossip!
                     ehC fsC peer-dids: (list didA) epoch-seq: 102 risk-mnats: 5 require-auth?: #f)
                   => 1)
            (check (wait-until
                     (lambda () (fx>= (alist-val (staging-control-actor-snapshot caA) 'gossip-rejected) 2)))
                   => #t)
            (check (u32vector-ref (byzantine-epistemic-mesh-bitset-u32 bmA) 4) => 0))
          (begin
            (close-live-gossip-node! nC)
            (close-live-gossip-node! nB)
            (close-live-gossip-node! nA)
            (host-ensemble-capability-context-close! root-cap)
            (host-ensemble-keystore-close! root-ks)))))))
