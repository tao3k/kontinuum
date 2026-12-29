;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tri-Backend Hardware-Physics & Cluster P/D Adversarial Test Suite
;;; (`48.05` Apple TB5 `librdma`, `48.06` Linux RoCEv2/IB `libibverbs`,
;;;  `48.07` Huawei Ascend DaVinci `UnifiedBus/HIXL/UDMA`, `REQ-USRF-7..9`).

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-channel-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/tri-backend-controller)

(export staging-tri-backend-cluster-pd-test)

(def (%alist-ref al key)
  (let ((p (assq key al)))
    (and p (cdr p))))

(def (%make-pattern-u8 (n : :fixnum) (seed : :fixnum))
  (let ((u (make-u8vector n 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (u8vector-set! u i (fxand (fx+ (fx* i 13) seed) #xFF))
        (lp (fx+ i 1))))
    u))

(def staging-tri-backend-cluster-pd-test
  (test-suite "Tri-Backend Hardware-Physics Adaptive Staging & Failover"
    (dock-blind-interconnect-port-capability!)

    ;; 1. 48.05 Apple TB5 (`REQ-USRF-7`): single MR, bridge0 guard, Hot-10 UC QP promotion/eviction.
    (test-case "apple-tb5-single-mr-bridge-guard-and-hot10-qp-promotion"
      (let* ((clamped-hi (create-tri-backend-controller 'apple-tb5 25))
             (clamped-lo (create-tri-backend-controller 'apple-tb5 0))
             (ctrl       (create-tri-backend-controller 'apple-tb5 10)))
        (check (tri-backend-controller-qp-limit clamped-hi) => 10)
        (check (tri-backend-controller-qp-limit clamped-lo) => 1)

        ;; Raw `rdma_enX` admitted; `bridge0` / short / non-RDMA fail-closed -> IP bypass.
        (check (tb5-admit-interface! ctrl "rdma_en0")  => 'admit-raw-rdma)
        (check (tb5-admit-interface! ctrl "rdma_en12") => 'admit-raw-rdma)
        (check (tb5-admit-interface! ctrl "bridge0")   => 'downgrade-ip-bypass)
        (check (tb5-admit-interface! ctrl "bridge1")   => 'downgrade-ip-bypass)
        (check (tb5-admit-interface! ctrl "en0")       => 'downgrade-ip-bypass)
        (check (tb5-admit-interface! ctrl "rdma_en")   => 'downgrade-ip-bypass)

        ;; 120 session reloads exceed Apple's ~100 MR kernel cliff yet strictly reuse 1 static MR.
        (let lp ((i 0))
          (when (fx< i 120)
            (check (tb5-session-reload! ctrl) => 1)
            (lp (fx+ i 1))))

        ;; Pin 10 peers into UC QP slots 0..9.
        (let lp ((i 0))
          (when (fx< i 10)
            (let-values (((rt sl) (tb5-resolve-peer-qp! ctrl (string-append "did:tb5:p" (number->string i)))))
              (check rt => 'uc-direct)
              (check sl => i))
            (lp (fx+ i 1))))

        ;; Warm peers 1..9 so peer 0 stays coldest (heat = 1, others = 6).
        (let lp ((i 1))
          (when (fx< i 10)
            (let ((did (string-append "did:tb5:p" (number->string i))))
              (let w ((k 0))
                (when (fx< k 5)
                  (let-values (((rt sl) (tb5-resolve-peer-qp! ctrl did)))
                    (check rt => 'uc-direct)
                    (check sl => i))
                  (w (fx+ k 1)))))
            (lp (fx+ i 1))))

        ;; Cold peer 10 deflects twice, then promotes on 3rd hit (3 >= 1 + 2), evicting coldest slot 0.
        (let-values (((r1 s1) (tb5-resolve-peer-qp! ctrl "did:tb5:p10")))
          (check r1 => 'ip-deflect)
          (check s1 => 10))
        (let-values (((r2 s2) (tb5-resolve-peer-qp! ctrl "did:tb5:p10")))
          (check r2 => 'ip-deflect)
          (check s2 => 10))
        (let-values (((r3 s3) (tb5-resolve-peer-qp! ctrl "did:tb5:p10")))
          (check r3 => 'uc-promoted)
          (check s3 => 0))
        ;; Peer 10 is now pinned directly at slot 0; evicted peer 0 deflects to IP.
        (let-values (((r4 s4) (tb5-resolve-peer-qp! ctrl "did:tb5:p10")))
          (check r4 => 'uc-direct)
          (check s4 => 0))
        (let-values (((r5 s5) (tb5-resolve-peer-qp! ctrl "did:tb5:p0")))
          (check r5 => 'ip-deflect)
          (check s5 => 10))

        ;; Live end-to-end dispatch through `pd-staging-handoff-coordinator`.
        (let* ((tr    (open-staging-transport-from-env "did:tb5:prefill" profile-override: 'apple-tb5))
               (coord (create-pd-staging-handoff-coordinator tr))
               (slab  (%make-pattern-u8 19000 7)))
          (let ((d-uc (tri-backend-dispatch-pd-kv!
                        ctrl coord "did:tb5:p10" "decode/kv" 0 slab 32768 #t 400 500 10
                        iface-name: "rdma_en0")))
            (check (tri-backend-dispatch-result-status d-uc) => 'ok)
            (check (tri-backend-dispatch-result-hardware-route d-uc) => 'uc-direct)
            (check (tri-backend-dispatch-result-peer-slot d-uc) => 0)
            (check (pd-staging-handoff-result-shannon-bytes-saved
                     (tri-backend-dispatch-result-handoff-result d-uc)) => 17892))
          (let ((d-br (tri-backend-dispatch-pd-kv!
                        ctrl coord "did:tb5:p10" "decode/kv" 1 slab 32768 #t 400 500 10
                        iface-name: "bridge0")))
            (check (tri-backend-dispatch-result-status d-br) => 'ok-ip-escape)
            (check (tri-backend-dispatch-result-hardware-route d-br) => 'downgrade-ip-bypass)
            (check (tri-backend-dispatch-result-peer-slot d-br) => 10))
          (let ((d-cold (tri-backend-dispatch-pd-kv!
                          ctrl coord "did:tb5:cold-11" "decode/kv" 2 slab 32768 #t 400 500 10
                          iface-name: "rdma_en0")))
            (check (tri-backend-dispatch-result-status d-cold) => 'ok-ip-escape)
            (check (tri-backend-dispatch-result-hardware-route d-cold) => 'ip-deflect)
            (check (tri-backend-dispatch-result-peer-slot d-cold) => 10))
          (let ((snap (tri-backend-controller-snapshot ctrl)))
            (check (%alist-ref snap 'tb5-mr-count) => 1)
            (check (%alist-ref snap 'tb5-bridge-zero-bound) => 0)
            (check (%alist-ref snap 'tb5-bridge-rejects) => 5)
            (check (%alist-ref snap 'tb5-reload-count) => 120)
            (check (%alist-ref snap 'tb5-active-uc-qps) => 10)
            (check (%alist-ref snap 'tb5-qp-promotions) => 1)
            (check (%alist-ref snap 'tb5-qp-deflections) => 4))
          (close-pd-staging-handoff-coordinator! coord)
          (##gc))))

    ;; 2. 48.06 Linux RoCEv2 / InfiniBand (`REQ-USRF-8`): congestion pricer, doorbell batching, IB imm codec.
    (test-case "linux-rocev2-congestion-pricer-doorbell-batching-and-ib-imm-codec"
      (let ((ctrl (create-tri-backend-controller 'linux-rocev2 10)))
        ;; Lossless IB `RDMA_WRITE_WITH_IMM` 32-bit immediate round-trip across buckets 0..3.
        (for-each
          (lambda (pair)
            (let* ((cls (car pair))
                   (sl  (cdr pair))
                   (imm (ib-encode-write-imm cls sl)))
              (let-values (((dcls dsl) (ib-decode-write-imm imm)))
                (check dcls => cls)
                (check dsl  => sl))))
          '((0 . 0) (1 . 42) (2 . 127) (3 . #x12345)))

        ;; Chained WR doorbell batching guard: reject 0 and 33, accept 1/16/32.
        (check (roce-post-doorbell-batch! ctrl 0)  => 'reject-invalid-batch)
        (check (roce-post-doorbell-batch! ctrl 33) => 'reject-invalid-batch)
        (check (roce-post-doorbell-batch! ctrl 1)  => 'posted)
        (check (roce-post-doorbell-batch! ctrl 16) => 'posted)
        (check (roce-post-doorbell-batch! ctrl 32) => 'posted)
        (let ((snap0 (tri-backend-controller-snapshot ctrl)))
          (check (%alist-ref snap0 'roce-doorbells) => 3)
          (check (%alist-ref snap0 'roce-wrs-posted) => 49)
          (check (<= (%alist-ref snap0 'roce-doorbells) (%alist-ref snap0 'roce-wrs-posted)) => #t)
          (check (%alist-ref snap0 'roce-qp-mutexes) => 0))

        ;; Congestion pricing state machine with ECN, high RTT, PFC pause, and 2-step hysteresis recovery.
        (check (roce-effective-batch-cap ctrl) => 32)
        (check (roce-record-telemetry! ctrl 12.0 #f 0) => 'normal)
        (check (roce-record-telemetry! ctrl 25.0 #t 0) => 'tighten-shannon)
        (check (roce-effective-batch-cap ctrl) => 8)
        (check (roce-record-telemetry! ctrl 30.0 #f 0) => 'tighten-shannon)
        (check (roce-record-telemetry! ctrl 45.0 #f 0) => 'ip-escape-deflect)
        (check (roce-effective-batch-cap ctrl) => 1)
        ;; 2 clean samples required per step down: 2 -> 1 -> 0.
        (check (roce-record-telemetry! ctrl 15.0 #f 0) => 'ip-escape-deflect)
        (check (roce-record-telemetry! ctrl 15.0 #f 0) => 'tighten-shannon)
        (check (roce-effective-batch-cap ctrl) => 8)
        (check (roce-record-telemetry! ctrl 14.0 #f 0) => 'tighten-shannon)
        (check (roce-record-telemetry! ctrl 14.0 #f 0) => 'normal)
        (check (roce-effective-batch-cap ctrl) => 32)

        ;; Live end-to-end RoCEv2 dispatch: batched under normal, IP escape under PFC surge.
        (let* ((tr    (open-staging-transport-from-env "did:roce:prefill" profile-override: 'linux-rocev2))
               (coord (create-pd-staging-handoff-coordinator tr))
               (slab  (%make-pattern-u8 8192 19)))
          (let ((d-ok (tri-backend-dispatch-pd-kv!
                        ctrl coord "did:roce:d0" "decode/kv" 0 slab 65536 #t 800 500 10
                        batch-wrs: 16)))
            (check (tri-backend-dispatch-result-status d-ok) => 'ok)
            (check (tri-backend-dispatch-result-hardware-route d-ok) => 'roce-batched)
            (check (tri-backend-dispatch-result-batch-cap d-ok) => 32))
          ;; Inject PFC pause storm -> immediate zero-deadlock IP escape deflection.
          (check (roce-record-telemetry! ctrl 18.0 #f 75) => 'ip-escape-deflect)
          (let ((d-pfc (tri-backend-dispatch-pd-kv!
                         ctrl coord "did:roce:d0" "decode/kv" 1 slab 65536 #t 800 500 10
                         batch-wrs: 16)))
            (check (tri-backend-dispatch-result-status d-pfc) => 'ok-ip-escape)
            (check (tri-backend-dispatch-result-hardware-route d-pfc) => 'ip-escape-deflect)
            (check (tri-backend-dispatch-result-batch-cap d-pfc) => 1))
          (let ((snap (tri-backend-controller-snapshot ctrl)))
            (check (%alist-ref snap 'roce-pfc-deadlocks) => 0)
            (check (%alist-ref snap 'roce-qp-mutexes) => 0)
            (check (%alist-ref snap 'roce-doorbells) => 4)
            (check (%alist-ref snap 'roce-wrs-posted) => 65)
            (check (%alist-ref snap 'roce-congestion-level) => 2)
            (check (>= (%alist-ref snap 'roce-ip-escapes) 2) => #t))
          ;; Direct coalesced WR return status & multi-WR force-flush override under `'coalesce-batch`.
          (let* ((ctrl-c (create-tri-backend-controller 'linux-rocev2 10))
                 (big    (%make-pattern-u8 4500000 31)))
            (check (roce-enqueue-wr-coalesced! ctrl-c 1 force-flush?: #f) => 'coalesced)
            (check (roce-enqueue-wr-coalesced! ctrl-c 1 force-flush?: #t) => 'flushed)
            (let ((d-c (tri-backend-dispatch-pd-kv!
                         ctrl-c coord "did:roce:d0" "decode/kv" 2 big 0 #f 0 0 10
                         batch-wrs: 4 flops: 1000 achieved-gb-s: 45.0))
                  (sc  (tri-backend-controller-snapshot ctrl-c)))
              (check (tri-backend-dispatch-result-status d-c) => 'ok)
              (check (%alist-ref sc 'roce-pending-wrs) => 0)
              (check (%alist-ref sc 'roce-doorbells) => 2)
              (check (%alist-ref sc 'roce-wrs-posted) => 6)))
          (close-pd-staging-handoff-coordinator! coord)
          (##gc))))

    ;; 3. 48.07 Huawei Ascend DaVinci (`REQ-USRF-9`): Plane-F isolation, 512B 1D DMA, ACL 507015 quarantine + Sigma_c takeover.
    (test-case "huawei-ascend-512b-plane-isolation-and-acl507015-die-quarantine-takeover"
      (let* ((ctrl  (create-tri-backend-controller 'ascend-hixl 10))
             (tr    (open-staging-transport-from-env "did:ascend:npu0" profile-override: 'ascend-hixl))
             (gs    (create-bucket-zero-gossip-state 1))
             (mesh  (byzantine-mesh-create "did:ascend:npu0" #xF 3 64))
             (coord (create-pd-staging-handoff-coordinator tr gossip-state: gs epistemic-mesh: mesh))
             (slab  (%make-pattern-u8 4096 29)))
        ;; Direct hardware descriptor guard checks.
        (check (ascend-admit-dma-descriptor! ctrl 0 'ub-moe       0    65536 #f) => 'reject-ub-plane-contention)
        (check (ascend-admit-dma-descriptor! ctrl 0 'hixl-plane-f 0    65536 #t) => 'reject-2d-strided-mte2)
        (check (ascend-admit-dma-descriptor! ctrl 0 'hixl-plane-f 256  65536 #f) => 'reject-sub512-fixpipe)
        (check (ascend-admit-dma-descriptor! ctrl 0 'hixl-plane-f 0    768   #f) => 'reject-sub512-fixpipe)
        (check (ascend-admit-dma-descriptor! ctrl 0 'hixl-plane-f -512 65536 #f) => 'reject-sub512-fixpipe)
        (check (ascend-admit-dma-descriptor! ctrl 0 'hixl-plane-f 0    0     #f) => 'reject-sub512-fixpipe)
        (check (ascend-admit-dma-descriptor! ctrl 0 'hixl-plane-f 4096 65536 #f) => 'admitted)

        ;; Live dispatch: Plane-F 512B succeeds; UB plane fails closed; Law-3 > 105 fails closed.
        (let ((d-ok (tri-backend-dispatch-pd-kv!
                      ctrl coord "did:ascend:npu1" "decode/kv" 0 slab 65536 #t 800 500 10
                      die-id: 0 plane-sym: 'hixl-plane-f aligned-offset: 512 strided-2d?: #f)))
          (check (tri-backend-dispatch-result-status d-ok) => 'ok)
          (check (tri-backend-dispatch-result-hardware-route d-ok) => 'hixl-plane-f))
        (let ((d-ub (tri-backend-dispatch-pd-kv!
                      ctrl coord "did:ascend:npu1" "decode/kv" 1 slab 65536 #t 800 500 10
                      die-id: 0 plane-sym: 'ub-moe aligned-offset: 0 strided-2d?: #f)))
          (check (tri-backend-dispatch-result-status d-ub) => 'fail-closed-hardware)
          (check (tri-backend-dispatch-result-hardware-route d-ub) => 'reject-ub-plane-contention)
          (check (tri-backend-dispatch-result-handoff-result d-ub) => #f))
        (let ((d-l3 (tri-backend-dispatch-pd-kv!
                      ctrl coord "did:ascend:npu1" "decode/kv" 2 slab 65536 #t 800 500 106
                      die-id: 0 plane-sym: 'hixl-plane-f aligned-offset: 0 strided-2d?: #f)))
          (check (tri-backend-dispatch-result-status d-l3) => 'fail-closed-law3))

        ;; Publish Bucket-3 (> 1 MiB) Sigma_c cut, then trigger ACL 507015 die fault on Die 0.
        (let* ((sigma-bytes (%make-pattern-u8 1052672 53))
               (cgen (pd-staging-checkpoint-sigma! coord 0 1 77 12 sigma-bytes)))
          (check (>= cgen 1) => #t)
          (check (ascend-die-quarantined? ctrl 0) => #f)
          (let ((fault-rep (ascend-report-die-fault! ctrl 0 +ascend-acl-die-poison-code+ coord 5)))
            (check (%alist-ref fault-rep 'die-id) => 0)
            (check (%alist-ref fault-rep 'acl-code) => 507015)
            (check (%alist-ref fault-rep 'quarantined) => #t)
            (check (%alist-ref fault-rep 'sigma-status) => 'recovered))
          ;; Duplicate fault on already-quarantined Die 0 must not double-count quarantined dies.
          (ascend-report-die-fault! ctrl 0 +ascend-acl-die-poison-code+ #f 5)
          (check (ascend-die-quarantined? ctrl 0) => #t)
          (check (>= (atomic-fxbox-ref (bucket-zero-gossip-state-rev-epoch-af gs) (memory-order acquire)) 5) => #t)
          (check (>= (byzantine-mesh-revocation-epoch mesh) 4) => #t)

          ;; Poisoned Die 0 is rejected fail-closed; healthy Die 1 continues cleanly.
          (let ((d-dead (tri-backend-dispatch-pd-kv!
                          ctrl coord "did:ascend:npu1" "decode/kv" 3 slab 65536 #t 800 500 10
                          die-id: 0 plane-sym: 'hixl-plane-f aligned-offset: 0 strided-2d?: #f))
                (d-live (tri-backend-dispatch-pd-kv!
                          ctrl coord "did:ascend:npu1" "decode/kv" 4 slab 65536 #t 800 500 10
                          die-id: 1 plane-sym: 'hixl-plane-f aligned-offset: 1024 strided-2d?: #f)))
            (check (tri-backend-dispatch-result-status d-dead) => 'fail-closed-hardware)
            (check (tri-backend-dispatch-result-hardware-route d-dead) => 'reject-quarantined-die)
            (check (tri-backend-dispatch-result-handoff-result d-dead) => #f)
            (check (tri-backend-dispatch-result-status d-live) => 'ok)
            (check (tri-backend-dispatch-result-hardware-route d-live) => 'hixl-plane-f))

          (let ((snap (tri-backend-controller-snapshot ctrl)))
            (check (%alist-ref snap 'ascend-ub-plane-contention) => 0)
            (check (%alist-ref snap 'ascend-sub512-fixpipe) => 0)
            (check (%alist-ref snap 'ascend-strided2d-mte2) => 0)
            (check (%alist-ref snap 'ascend-hixl-dynamic-rereg) => 0)
            (check (%alist-ref snap 'ascend-unquarantined-die-faults) => 0)
            (check (%alist-ref snap 'ascend-quarantined-dies) => 1)
            (check (%alist-ref snap 'ascend-hardware-rejects) => 8))
          (close-pd-staging-handoff-coordinator! coord)
          (##gc))))))
