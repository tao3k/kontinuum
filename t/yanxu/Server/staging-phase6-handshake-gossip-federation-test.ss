;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 6 `librdmacm`-Free Authenticated RDMA/P2P Control-Plane Handshake
;;; & Multi-Peer Bucket-0 Byzantine CRDT Federation Mesh Adversarial Test Suite
;;; (`48.04`, `48.05`, `48.06`, `48.07`).

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
        :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/objects
        :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/plane-bridge
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-roofline-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/tri-backend-controller
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/control-plane-handshake)

(export staging-phase6-handshake-gossip-federation-test)

(def (%alist-ref al k)
  (let ((p (assq k al)))
    (and p (cdr p))))

(def (%make-honest-node (did : :string) (rev-epoch : :fixnum) (seed-word0 : :integer))
  (let* ((tr   (create-staging-ensemble-wire-transport
                 did +interconnect-prov-still-loopback+ #f +interconnect-max-uc-qps+
                 #f StagingLocalShmPolicy.))
         (mesh (byzantine-mesh-create did #b0111 rev-epoch 256))
         (gs   (create-bucket-zero-gossip-state (byzantine-epistemic-mesh-word-count mesh) rev-epoch))
         (bs   (:- (byzantine-epistemic-mesh-bitset-u32 mesh) :u32vector))
         (coord (create-pd-staging-handoff-coordinator tr gossip-state: gs epistemic-mesh: mesh)))
    (u32vector-set! bs 0 seed-word0)
    (values coord mesh gs)))

(def staging-phase6-handshake-gossip-federation-test
  (test-suite "Phase 6: Authenticated RDMA/P2P Handshake & Multi-Peer Byzantine CRDT Federation"
    (dock-blind-interconnect-port-capability!)

    ;; 1. Tri-backend `librdmacm`-free handshake admission & fail-closed pre-RTR guards.
    (test-case "1. tri-backend-handshake-admission-and-pre-rtr-fail-closed-guards"
      (let* ((canon (make-canonical-staging-bucket-offsets))
             (bad0  (vector (+ (vector-ref canon 0) 64) (vector-ref canon 1)
                            (vector-ref canon 2) (vector-ref canon 3)))
             (bad3  (vector (vector-ref canon 0) (vector-ref canon 1)
                            (vector-ref canon 2) (+ (vector-ref canon 3) 512)))
             (short (vector (vector-ref canon 0) (vector-ref canon 1))))
        ;; Canonical 4-bucket geometry & profile mapping checks.
        (check (staging-bucket-offsets-canonical? canon) => #t)
        (check (staging-bucket-offsets-canonical? bad0)  => #f)
        (check (staging-bucket-offsets-canonical? bad3)  => #f)
        (check (staging-bucket-offsets-canonical? short) => #f)
        (check (staging-bucket-offsets-canonical? 'not-a-vec) => #f)
        (check (staging-profile->backend-kind 'apple-tb5-librdma-uc)       => 'apple-tb5)
        (check (staging-profile->backend-kind 'linux-rocev2-libibverbs-uc) => 'linux-rocev2)
        (check (staging-profile->backend-kind 'huawei-ascend-davinci-hixl) => 'ascend-hixl)
        (check (staging-profile->backend-kind 'local-shm-loopback)         => 'local-shm)

        ;; Bootstrap control-plane directly from a live staging wire transport.
        (let* ((tr  (create-staging-ensemble-wire-transport
                      "did:key:tb5-host" +interconnect-prov-still-loopback+ #f 10 #f
                      StagingAppleTb5Policy.))
               (reg (create-staging-control-plane-for-transport tr)))
          (check (staging-control-plane-registry? reg) => #t)
          (check (tri-backend-controller-backend-kind
                   (staging-control-plane-registry-controller reg))
                 => 'apple-tb5)

          ;; Fail-closed rejections: invalid offer, bad UCAN, MR != 1, non-canonical geometry, unknown backend.
          (let-values (((st s) (staging-handshake-admit-offer!
                                 reg (make-staging-handshake-offer "" 'apple-tb5 "rdma_en0" 10 0 canon 1 1 1 'none 0 #f))))
            (check st => 'reject-invalid-offer)
            (check s  => #f))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 reg (make-staging-handshake-offer "did:p:q0" 'apple-tb5 "rdma_en0" 0 0 canon 1 1 1 'none 0 #f))))
            (check st => 'reject-invalid-offer)
            (check s  => #f))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 reg (make-staging-handshake-offer "did:p:gneg" 'apple-tb5 "rdma_en0" 10 -1 canon 1 1 1 'none 0 #f))))
            (check st => 'reject-invalid-offer)
            (check s  => #f))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 reg (make-staging-handshake-offer "did:p:u0" 'apple-tb5 "rdma_en0" 10 0 canon 0 1 1 'none 0 #f))))
            (check st => 'reject-revoked-ucan)
            (check s  => #f))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 reg (make-staging-handshake-offer "did:p:mr2" 'apple-tb5 "rdma_en0" 10 0 canon 1 2 1 'none 0 #f))))
            (check st => 'reject-mr-count-mismatch)
            (check s  => #f))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 reg (make-staging-handshake-offer "did:p:geom" 'apple-tb5 "rdma_en0" 10 0 bad0 1 1 1 'none 0 #f))))
            (check st => 'reject-bucket-geometry-mismatch)
            (check s  => #f))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 reg (make-staging-handshake-offer "did:p:unk" 'alien-nic "eth0" 10 0 canon 1 1 1 'none 0 #f))))
            (check st => 'reject-unknown-backend)
            (check s  => #f))

          ;; Apple TB5 `bridge0` fail-closed downgrade -> IP bypass (`tb5-bridge-zero-bound == 0`).
          (let-values (((st s) (staging-handshake-admit-offer!
                                 reg (make-staging-handshake-offer "did:tb5:bridged" 'apple-tb5 "bridge0" 101 0 canon 2 1 1 'none 0 #f))))
            (check st => 'downgraded-ip)
            (check (staging-peer-session-hardware-route s) => 'downgrade-ip-bypass)
            (check (staging-peer-session-peer-slot s) => 10)
            (check (staging-peer-session-active? s) => #t))

          ;; Pin 10 raw `rdma_en0` peers onto UC slots 0..9; 11th overflows to IP deflection.
          (let lp ((i 0))
            (when (fx< i 10)
              (let ((did (string-append "did:tb5:p" (number->string i))))
                (let-values (((st s) (staging-handshake-admit-offer!
                                       reg (make-staging-handshake-offer
                                             did 'apple-tb5 "rdma_en0" (fx+ 200 i) 0 canon 3 1 1 'none 0 #f))))
                  (check st => 'admitted)
                  (check (staging-peer-session-hardware-route s) => 'uc-direct)
                  (check (staging-peer-session-peer-slot s) => i)))
              (lp (fx+ i 1))))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 reg (make-staging-handshake-offer "did:tb5:p10" 'apple-tb5 "rdma_en0" 210 0 canon 3 1 1 'none 0 #f))))
            (check st => 'downgraded-ip)
            (check (staging-peer-session-hardware-route s) => 'ip-deflect)
            (check (staging-peer-session-peer-slot s) => 10))

          ;; Replay on `did:tb5:p0` at stale epoch 1 fails closed; epoch 2 succeeds.
          (let-values (((st s) (staging-handshake-admit-offer!
                                 reg (make-staging-handshake-offer "did:tb5:p0" 'apple-tb5 "rdma_en0" 200 0 canon 3 1 1 'none 0 #f))))
            (check st => 'reject-stale-epoch)
            (check s  => #f))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 reg (make-staging-handshake-offer "did:tb5:p0" 'apple-tb5 "rdma_en0" 200 0 canon 3 1 2 'none 0 #f))))
            (check st => 'admitted)
            (check (staging-peer-session-session-epoch s) => 2))

          ;; Verify TB5 control-plane snapshot invariants.
          (let* ((snap (staging-control-plane-snapshot reg))
                 (tb   (%alist-ref snap 'tri-backend)))
            (check (%alist-ref snap 'admitted-sessions)   => 11)
            (check (%alist-ref snap 'downgraded-sessions) => 2)
            (check (%alist-ref snap 'rejected-offers)     => 8)
            (check (%alist-ref snap 'active-sessions)     => 12)
            (check (%alist-ref snap 'tracked-peers)       => 12)
            (check (%alist-ref tb 'tb5-mr-count)          => 1)
            (check (%alist-ref tb 'tb5-bridge-zero-bound) => 0))
          (close-staging-ensemble-wire-transport! tr))

        ;; Linux RoCEv2 / InfiniBand (`48.06`): empty iface rejected, IB-IMM vs UC routes admitted.
        (let* ((rc-ctrl (create-tri-backend-controller 'linux-rocev2 10))
               (rc-reg  (create-staging-control-plane-registry rc-ctrl)))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 rc-reg (make-staging-handshake-offer "did:roce:badif" 'linux-rocev2 "" 401 3 canon 4 1 1 'none 0 #t))))
            (check st => 'reject-invalid-interface)
            (check s  => #f))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 rc-reg (make-staging-handshake-offer "did:roce:ib" 'linux-rocev2 "mlx5_0" 407 3 canon 4 1 1 'none 0 #t))))
            (check st => 'admitted)
            (check (staging-peer-session-hardware-route s) => 'rocev2-ib-imm)
            (check (staging-peer-session-peer-slot s) => 7)
            (check (staging-peer-session-ib-imm-capable? s) => #t))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 rc-reg (make-staging-handshake-offer "did:roce:uc" 'linux-rocev2 "mlx5_1" 408 2 canon 4 1 1 'none 0 #f))))
            (check st => 'admitted)
            (check (staging-peer-session-hardware-route s) => 'rocev2-uc)
            (check (staging-peer-session-ib-imm-capable? s) => #f)))

        ;; Huawei Ascend DaVinci (`48.07`): UB MoE contention rejected, Plane-F admitted, quarantined die rejected.
        (let* ((as-ctrl (create-tri-backend-controller 'ascend-hixl 10))
               (as-reg  (create-staging-control-plane-registry as-ctrl)))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 as-reg (make-staging-handshake-offer "did:asc:ub" 'ascend-hixl "hixl0" 501 0 canon 5 1 1 'ub-moe 1 #f))))
            (check st => 'reject-ub-plane-contention)
            (check s  => #f))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 as-reg (make-staging-handshake-offer "did:asc:ok" 'ascend-hixl "hixl0" 502 0 canon 5 1 1 'hixl-plane-f 2 #f))))
            (check st => 'admitted)
            (check (staging-peer-session-hardware-route s) => 'ascend-hixl-plane-f)
            (check (staging-peer-session-peer-slot s) => 2))
          ;; Quarantine die 3 via `ACL 507015` -> handshake on die 3 must fail closed!
          (ascend-report-die-fault! as-ctrl 3 +ascend-acl-die-poison-code+ #f 5)
          (let-values (((st s) (staging-handshake-admit-offer!
                                 as-reg (make-staging-handshake-offer "did:asc:dead" 'ascend-hixl "hixl0" 503 0 canon 5 1 1 'hixl-plane-f 3 #f))))
            (check st => 'reject-quarantined-die)
            (check s  => #f)))

        ;; Local SHM loopback backend admission.
        (let* ((lm-ctrl (create-tri-backend-controller 'local-shm 10))
               (lm-reg  (create-staging-control-plane-registry lm-ctrl)))
          (let-values (((st s) (staging-handshake-admit-offer!
                                 lm-reg (make-staging-handshake-offer "did:local:1" 'local-shm "shm0" 13 0 canon 6 1 1 'none 0 #f))))
            (check st => 'admitted)
            (check (staging-peer-session-hardware-route s) => 'local-shm-loopback)
            (check (staging-peer-session-peer-slot s) => 3)))
        (##gc)))

    ;; 2. Live mid-session UCAN revocation + cross-plane epoch fencing.
    (test-case "2. mid-session-ucan-revocation-and-epoch-fencing"
      (let* ((canon (make-canonical-staging-bucket-offsets))
             (ctrl  (create-tri-backend-controller 'local-shm 10))
             (reg   (create-staging-control-plane-registry ctrl))
             (mesh  (byzantine-mesh-create "did:rev:host" #b0111 2 256))
             (gs    (create-bucket-zero-gossip-state (byzantine-epistemic-mesh-word-count mesh) 2)))
        (staging-handshake-admit-offer!
          reg (make-staging-handshake-offer "did:peer:a" 'local-shm "shm0" 11 0 canon 7 1 2 'none 0 #f))
        (staging-handshake-admit-offer!
          reg (make-staging-handshake-offer "did:peer:b" 'local-shm "shm0" 12 0 canon 7 1 2 'none 0 #f))
        (staging-handshake-admit-offer!
          reg (make-staging-handshake-offer "did:peer:c" 'local-shm "shm0" 13 0 canon 9 1 2 'none 0 #f))

        ;; Revoke UCAN slot 7 at epoch 5 -> invalidates peer-a & peer-b, spares peer-c!
        (check (staging-handshake-revoke-ucan! reg 7 5 gs mesh) => 2)
        (let ((sa (staging-handshake-peer-session reg "did:peer:a"))
              (sb (staging-handshake-peer-session reg "did:peer:b"))
              (sc (staging-handshake-peer-session reg "did:peer:c")))
          (check (staging-peer-session-active? sa) => #f)
          (check (staging-peer-session-hardware-route sa) => 'revoked)
          (check (staging-peer-session-active? sb) => #f)
          (check (staging-peer-session-active? sc) => #t))

        ;; Cross-plane revocation epochs advanced monotonically to >= 5.
        (check (fx>= (atomic-fxbox-ref (bucket-zero-gossip-state-rev-epoch-af gs) (memory-order acquire)) 5) => #t)
        (check (fx>= (byzantine-mesh-revocation-epoch mesh) 3) => #t)

        ;; Revoked UCAN slot 7 rejected even with huge epoch 99.
        (let-values (((st s) (staging-handshake-admit-offer!
                               reg (make-staging-handshake-offer "did:peer:a" 'local-shm "shm0" 11 0 canon 7 1 99 'none 0 #f))))
          (check st => 'reject-revoked-ucan)
          (check s  => #f))

        ;; Fresh UCAN slot 11 at epoch 5 (<= min-rev-epoch 5) rejected; epoch 6 admitted.
        (let-values (((st s) (staging-handshake-admit-offer!
                               reg (make-staging-handshake-offer "did:peer:d" 'local-shm "shm0" 14 0 canon 11 1 5 'none 0 #f))))
          (check st => 'reject-stale-epoch)
          (check s  => #f))
        (let-values (((st s) (staging-handshake-admit-offer!
                               reg (make-staging-handshake-offer "did:peer:d" 'local-shm "shm0" 14 0 canon 11 1 6 'none 0 #f))))
          (check st => 'admitted)
          (check (staging-peer-session-active? s) => #t))

        ;; Monotonicity: attempting to revoke with lower epoch 1 does NOT regress `min-revocation-epoch`.
        (check (staging-handshake-revoke-ucan! reg 99 1 #f #f) => 0)
        (let ((snap (staging-control-plane-snapshot reg)))
          (check (%alist-ref snap 'min-revocation-epoch) => 5)
          (check (%alist-ref snap 'revoked-sessions)     => 2)
          (check (%alist-ref snap 'active-sessions)      => 2))))

    ;; 3. Multi-peer Bucket-0 Byzantine CRDT epidemic convergence under active adversary.
    (test-case "3. multi-peer-bucket0-byzantine-crdt-epidemic-convergence"
      (let-values (((c1 m1 g1) (%make-honest-node "did:fed:n1" 5 #x0000A501))
                   ((c2 m2 g2) (%make-honest-node "did:fed:n2" 5 #x00F00020))
                   ((c3 m3 g3) (%make-honest-node "did:fed:n3" 5 #x5A000400)))
        (let* ((canon   (make-canonical-staging-bucket-offsets))
               (ctrl    (create-tri-backend-controller 'local-shm 10))
               (reg     (create-staging-control-plane-registry ctrl))
               ;; Craft 2 adversarial Byzantine frames: Law-3 risk=106 & stale epoch=1.
               (adv-mesh (byzantine-mesh-create "did:fed:byz" #b0111 1 256))
               (adv-bs   (:- (byzantine-epistemic-mesh-bitset-u32 adv-mesh) :u32vector))
               (f-law3   (make-u8vector 4096 0))
               (f-stale  (make-u8vector 4096 0)))
          (u32vector-set! adv-bs 2 #xDEADBEEF)
          (bucket-zero-pack-mesh-bitset-frame! f-law3 0 adv-mesh 1 1 7001 106 5 999)
          (u32vector-set! adv-bs 2 0)
          (u32vector-set! adv-bs 3 #xBAD0CAFE)
          (bucket-zero-pack-mesh-bitset-frame! f-stale 0 adv-mesh 1 1 7002 10 1 999)

          ;; Admit honest peers + 1 compromised peer that gets immediately revoked.
          (staging-handshake-admit-offer!
            reg (make-staging-handshake-offer "did:fed:n1" 'local-shm "shm0" 21 0 canon 10 1 6 'none 0 #f))
          (staging-handshake-admit-offer!
            reg (make-staging-handshake-offer "did:fed:n2" 'local-shm "shm0" 22 0 canon 10 1 6 'none 0 #f))
          (staging-handshake-admit-offer!
            reg (make-staging-handshake-offer "did:fed:n3" 'local-shm "shm0" 23 0 canon 10 1 6 'none 0 #f))
          (staging-handshake-admit-offer!
            reg (make-staging-handshake-offer "did:fed:byz" 'local-shm "shm0" 24 0 canon 77 1 6 'none 0 #f))
          (check (staging-handshake-revoke-ucan! reg 77 5 #f #f) => 1)

          ;; Revoked peer attempting gossip sync fails closed immediately.
          (let ((rep-bad (staging-federation-gossip-sync-round!
                           reg c1 "did:fed:byz" (list c2 c3) 8000 10 '())))
            (check (staging-gossip-wave-report-rounds-run rep-bad)      => 0)
            (check (staging-gossip-wave-report-frames-rejected rep-bad) => 1)
            (check (staging-gossip-wave-report-converged? rep-bad)      => #f))

          ;; Pre-sync nodes have distinct bitsets.
          (check (staging-meshes-bitset-equal? m1 m2) => #f)
          ;; Different word-count check.
          (let ((m-small (byzantine-mesh-create "did:fed:small" #b0111 5 64)))
            (check (staging-meshes-bitset-equal? m1 m-small) => #f))

          ;; 3-wave full epidemic gossip closure WITH both adversary frames injected every round.
          (let ((r1 (staging-federation-gossip-sync-round!
                      reg c1 "did:fed:n1" (list c2 c3) 8001 20 (list f-law3 f-stale)))
                (r2 (staging-federation-gossip-sync-round!
                      reg c2 "did:fed:n2" (list c1 c3) 8002 20 (list f-law3 f-stale)))
                (r3 (staging-federation-gossip-sync-round!
                      reg c3 "did:fed:n3" (list c1 c2) 8003 20 (list f-law3 f-stale))))
            (check (staging-gossip-wave-report-rounds-run r1)      => 1)
            (check (staging-gossip-wave-report-frames-sent r1)     => 6)
            (check (staging-gossip-wave-report-frames-admitted r1) => 2)
            (check (staging-gossip-wave-report-frames-rejected r1) => 4)
            ;; Wave 3 completes full transitive closure across all 3 honest peers!
            (check (staging-gossip-wave-report-converged? r3)      => #t))

          ;; Verify exact CRDT convergence across all 3 honest meshes & ZERO Byzantine pollution!
          (check (staging-meshes-bitset-equal? m1 m2) => #t)
          (check (staging-meshes-bitset-equal? m2 m3) => #t)
          (check (staging-meshes-bitset-equal? m1 m3) => #t)
          (let ((b1 (:- (byzantine-epistemic-mesh-bitset-u32 m1) :u32vector))
                (b2 (:- (byzantine-epistemic-mesh-bitset-u32 m2) :u32vector))
                (b3 (:- (byzantine-epistemic-mesh-bitset-u32 m3) :u32vector)))
            (check (u32vector-ref b1 0) => #x5AF0A521)
            (check (u32vector-ref b2 0) => #x5AF0A521)
            (check (u32vector-ref b3 0) => #x5AF0A521)
            (check (u32vector-ref b1 2) => 0)
            (check (u32vector-ref b1 3) => 0)
            (check (u32vector-ref b2 2) => 0)
            (check (u32vector-ref b3 3) => 0))

          (let ((snap (staging-control-plane-snapshot reg)))
            (check (%alist-ref snap 'gossip-rounds)          => 3)
            (check (%alist-ref snap 'gossip-frames-admitted) => 6)
            (check (%alist-ref snap 'gossip-frames-rejected) => 13)) ; 1 revoked + 3*4 adversary

          (close-pd-staging-handoff-coordinator! c1)
          (close-pd-staging-handoff-coordinator! c2)
          (close-pd-staging-handoff-coordinator! c3)
          (##gc))))))

(displayln "PHASE6_HANDSHAKE_GOSSIP_FEDERATION_TESTS_DEFINED")
