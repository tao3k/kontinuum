;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Multi-Core SMP Conformance Suite for:
;;;   1. Mid-Flight UCAN Revocation TOCTOU Fencing & Ascend Die Quarantine in Federated Tree-Race
;;;   2. 4D Credit-Conserved Zero-Pinned-Carrier Cluster Staging P/D & Tree-Race Bridge
;;;   3. True Multi-Core Gambit SMP Concurrent Stress with UC-Drop Multi-Hop Escape

(import :std/test
        :std/actor
        :std/sync/atomic
        :std/sync/threads
        (only-in :tao3k/kontinuum/std/ops/control-ops with-cleanup-fast)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-prov-still-loopback+
                 +interconnect-prov-file-shm+
                 +interconnect-status-ok+
                 +interconnect-status-ring-full+
                 +interconnect-status-uc-dropped+
                 interconnect-open-endpoint!
                 interconnect-ep-post-doorbell!
                 interconnect-ep-harvest!
                 interconnect-ep-write-slice!
                 interconnect-ep-read-slice!
                 interconnect-ep-read-doorbell-stats
                 interconnect-ep-close!
                 register-blind-interconnect-port-capability!
                 make-hermetic-blind-interconnect-port-capability
                 with-blind-interconnect-port-capability)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter
                 probe-native-interconnect-caps
                 make-native-blind-interconnect-port-capability
                 dock-blind-interconnect-port-capability!)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-b0-base+
                 +staging-b3-slot0-off+)
        (only-in :tao3k/kontinuum/runtime/concurrency/credit-stock
                 alist->stock-4d
                 stock-4d-zero
                 stock-4d-equal?
                 credit-ledger-node-leased
                 credit-ledger-all-conserved?
                 credit-ledger-stats)
        (only-in :tao3k/kontinuum/server/actor-protocol/cluster-placement
                 make-cluster-state
                 make-cluster-worker
                 cluster-state-register-worker!
                 cluster-worker-inflight-b
                 cluster-worker-served-b)
        (only-in :tao3k/kontinuum/server/actor-protocol/pd-handoff
                 cluster-credit-ledger
                 cluster-set-worker-role!
                 cluster-set-worker-credit!
                 cluster-worker-warm-blocks
                 cluster-register-staging-federation-session!)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/staging-kv-codec
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-roofline-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/nm-async-scheduler
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/batch-stream
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/batch-rx-stream
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-tree-race
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/tri-backend-controller
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/control-plane-handshake
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/cluster-staging-bridge
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/cluster-staging-rx-bridge)

(export staging-cluster-bridge-smp-test)

(def (%aget al k)
  (let ((p (assq k al))) (if p (cdr p) #f)))

(def (%admit-peer! fsess peer-did backend iface qpn ucan-slot epoch
                   (plane 'none) (die-id 0))
  (let-values (((st _s)
                (federation-admit-peer-offer!
                  fsess
                  (make-staging-handshake-offer
                    peer-did backend iface qpn 0
                    (make-canonical-staging-bucket-offsets)
                    ucan-slot 1 epoch plane die-id #t))))
    st))

(def (%make-test-cluster-state)
  (make-cluster-state
    #f #f #f #f '()
    (make-atomic-fxbox 1)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (%register-test-worker! cs nid did role linear-0ulp? cap-alist)
  (let ((w (make-cluster-worker
             nid did (Handle did nid) (if linear-0ulp? "audit" "fast") linear-0ulp?
             (make-atomic-fxbox 1)
             (make-atomic-fxbox 1)
             (make-atomic-fxbox 0)
             (make-atomic-fxbox 0)
             (make-atomic-fxbox 0)
             (make-atomic-fxbox 0))))
    (cluster-state-register-worker! cs w)
    (cluster-set-worker-role! cs nid role)
    (cluster-set-worker-credit! cs nid cap-alist)
    w))

(def staging-cluster-bridge-smp-test
  (test-suite "Layer-4 Cluster Staging Bridge, Mid-Flight Revocation & Multi-Core SMP Stress"

    (test-case "0. Fast blind C11 interconnect adapter boundary, MAP_SHARED & probe oracle"
      (dock-blind-interconnect-port-capability! #t)
      ;; Native zero-fork getifaddrs probe must parse non-empty interface tokens.
      (let* ((caps (probe-native-interconnect-caps))
             (ifs  (and (list? caps) (cdr (assq 'ifaces caps)))))
        (check (and (list? ifs) (fx> (length ifs) 0)) => #t))
      ;; Cross-handle MAP_SHARED non-empty path must share live zero-syscall memory.
      (let* ((sp  (string-append "/tmp/kont-smp-shm-oracle-" (number->string (##os-getpid)) ".arena"))
             (ea  (interconnect-open-endpoint! +interconnect-prov-file-shm+ sp 10))
             (eb  (interconnect-open-endpoint! +interconnect-prov-file-shm+ sp 10))
             (w8  (make-u8vector 64 #x7E))
             (r8  (make-u8vector 64 0)))
        (check (interconnect-ep-write-slice! ea +staging-b3-slot0-off+ w8 0 64) => 0)
        (check (interconnect-ep-read-slice!  eb +staging-b3-slot0-off+ r8 0 64) => 0)
        (check (u8vector-ref r8 0)  => #x7E)
        (check (u8vector-ref r8 63) => #x7E)
        (interconnect-ep-close! eb)
        (interconnect-ep-close! ea)
        (when (file-exists? sp) (delete-file sp)))
      ;; Fault-hook harvest must clamp strictly to `min(len(tickets), len(statuses))`.
      (let ((fcap (make-native-blind-interconnect-port-capability
                    'fault-bounds-oracle
                    fault-hook: (lambda (_p _o _l _t) +interconnect-status-ok+))))
        (register-blind-interconnect-port-capability! fcap)
        (with-cleanup-fast
          (dock-blind-interconnect-port-capability! #t)
          (let ((ep   (interconnect-open-endpoint! +interconnect-prov-still-loopback+ #f 10))
                (tkts (make-u32vector 4 0))
                (sts  (make-u32vector 2 0)))
            (interconnect-ep-post-doorbell! ep 0 0 +staging-b0-base+ 4096 1)
            (interconnect-ep-post-doorbell! ep 0 0 +staging-b0-base+ 4096 2)
            (interconnect-ep-post-doorbell! ep 0 0 +staging-b0-base+ 4096 3)
            (check (interconnect-ep-harvest! ep 4 tkts sts) => 2)
            (check (interconnect-ep-harvest! ep 4 tkts sts) => 1)
            ;; Verify fault-hook Vyukov ring-full backpressure on 257th unharvested SQE.
            (let fill ((i 0))
              (when (fx< i 256)
                (interconnect-ep-post-doorbell! ep 0 0 +staging-b0-base+ 4096 (fx+ i 10))
                (fill (fx+ i 1))))
            (check (interconnect-ep-post-doorbell! ep 0 0 +staging-b0-base+ 4096 999)
                   => +interconnect-status-ring-full+)
            (interconnect-ep-close! ep)))))

    (test-case "1. Mid-flight UCAN revocation TOCTOU fence & Ascend ACL 507015 quarantine inside Tree-Race"
      (dock-blind-interconnect-port-capability! #t)
      ;; (a) Mid-flight revocation of branch 0 while parked -> branch 0 fenced, branch 1 wins!
      (let* ((tr    (create-staging-ensemble-wire-transport
                      "did:kont:toctou-leader" +interconnect-prov-still-loopback+ #f 10 #f StagingLocalShmPolicy.))
             (coord (create-pd-staging-handoff-coordinator tr))
             (fsess (create-staging-federation-session "did:kont:toctou-leader" coord #f 1))
             (cp    (staging-federation-session-control-plane fsess))
             (slab  (make-u8vector 4096 #x3D))
             (revoked-once (make-atomic-fxbox 0)))
        (with-cleanup-fast
          (close-pd-staging-handoff-coordinator! coord)
          (%admit-peer! fsess "did:kont:tr-p0" 'local-shm "shm0" 6000 100 2)
          (%admit-peer! fsess "did:kont:tr-p1" 'local-shm "shm0" 6001 101 2)
          (%admit-peer! fsess "did:kont:tr-p2" 'local-shm "shm0" 6002 102 2)
          (let ((res (federation-authenticated-tree-race!
                       fsess '("did:kont:tr-p0" "did:kont:tr-p1" "did:kont:tr-p2")
                       "decode" 0 slab 32768 #t 400 500 20 64
                       on-branch-armed:
                       (lambda (idx _pdid _tkt)
                         (when (and (fx= idx 0)
                                    (fx= (atomic-fxbox-compare-and-swap!
                                           revoked-once 0 1 (memory-order acquire-release)) 0))
                           (staging-handshake-revoke-ucan! cp 100 3 #f #f))))))
            (check (pd-tree-race-result-status res) => 'ok)
            (check (not (equal? (pd-tree-race-result-winner-peer-did res) "did:kont:tr-p0")) => #t)
            (check (pd-tree-race-result-winner-peer-did res) => "did:kont:tr-p1")
            (check (pd-tree-race-result-launched-branches res) => 3)
            (check (pd-staging-handoff-result? (pd-tree-race-result-handoff-result res)) => #t)
            (check (>= (%aget (federation-session-snapshot fsess) 'auth-dispatch-reject-revoked) 1) => #t)
            (let ((wstats (staging-wire-transport-stats tr)))
              (check (%aget (%aget wstats 'tx-scratch-pool) 'inflight) => 0)
              (check (%aget wstats 'inflight-arena-slots) => 0)))
          ;; (b) All remaining peers revoked mid-flight -> fail-closed-revoked-midflight, 0 leaks.
          (let ((rev-all (make-atomic-fxbox 0)))
            (let ((res2 (federation-authenticated-tree-race!
                          fsess '("did:kont:tr-p1" "did:kont:tr-p2")
                          "decode" 1 slab 32768 #t 400 500 20 64
                          on-branch-armed:
                          (lambda (idx _pdid _tkt)
                            (when (and (fx= idx 1)
                                       (fx= (atomic-fxbox-compare-and-swap!
                                              rev-all 0 1 (memory-order acquire-release)) 0))
                              (staging-handshake-revoke-ucan! cp 101 4 #f #f)
                              (staging-handshake-revoke-ucan! cp 102 4 #f #f))))))
              (check (pd-tree-race-result-status res2) => 'fail-closed-revoked-midflight)
              (check (pd-tree-race-result-winner-peer-did res2) => #f)
              (let ((wstats (staging-wire-transport-stats tr)))
                (check (%aget (%aget wstats 'tx-scratch-pool) 'inflight) => 0)
                (check (%aget wstats 'inflight-arena-slots) => 0))))))

      ;; (c) Ascend ACL 507015 quarantined die fails closed inside Tree-Race while healthy die wins!
      (let* ((tr    (create-staging-ensemble-wire-transport
                      "did:kont:asc-leader" +interconnect-prov-still-loopback+ #f 10 #f StagingAscendHixlPolicy.))
             (coord (create-pd-staging-handoff-coordinator tr))
             (ctrl  (create-tri-backend-controller 'ascend-hixl 10))
             (cp    (create-staging-control-plane-registry ctrl))
             (fsess (create-staging-federation-session "did:kont:asc-leader" coord cp 1))
             (slab  (make-u8vector 4096 #x4E)))
        (with-cleanup-fast
          (close-pd-staging-handoff-coordinator! coord)
          (%admit-peer! fsess "did:kont:asc-d0" 'ascend-hixl "hixl0" 7000 110 2 'hixl-plane-f 0)
          (%admit-peer! fsess "did:kont:asc-d1" 'ascend-hixl "hixl1" 7001 111 2 'hixl-plane-f 1)
          (ascend-report-die-fault! ctrl 0 +ascend-acl-die-poison-code+ #f 3)
          (let ((ares (federation-authenticated-tree-race!
                        fsess '("did:kont:asc-d0" "did:kont:asc-d1")
                        "decode" 0 slab 32768 #t 400 500 20 64 aligned-offset: 512)))
            (check (pd-tree-race-result-status ares) => 'ok)
            (check (pd-tree-race-result-winner-peer-did ares) => "did:kont:asc-d1")
            (check (>= (%aget (federation-session-snapshot fsess) 'auth-dispatch-reject-hw) 1) => #t)
            (let ((wstats (staging-wire-transport-stats tr)))
              (check (%aget (%aget wstats 'tx-scratch-pool) 'inflight) => 0)
              (check (%aget wstats 'inflight-arena-slots) => 0))))))

    (test-case "2. Credit-conserved Cluster Staging Async P/D & Tree-Race Bridge"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((cs    (%make-test-cluster-state))
             (ledger (cluster-credit-ledger cs))
             (tr    (create-staging-ensemble-wire-transport
                      "did:kont:cluster-coord" +interconnect-prov-still-loopback+ #f 10 #f StagingLocalShmPolicy.))
             (coord (create-pd-staging-handoff-coordinator tr))
             (fsess (create-staging-federation-session "did:kont:cluster-coord" coord #f 1))
             (cp    (staging-federation-session-control-plane fsess))
             (slab  (make-u8vector 4096 #x61))
             (need  '((host-mb . 64) (device-mb . 128) (batch-slots . 1) (kv-pages . 8)))
             (cap   '((host-mb . 512) (device-mb . 1024) (batch-slots . 8) (kv-pages . 64)))
             (tiny  '((host-mb . 8) (device-mb . 8) (batch-slots . 0) (kv-pages . 0))))
        (with-cleanup-fast
          (close-pd-staging-handoff-coordinator! coord)
          ;; Fail-closed when no federation session attached.
          (let ((nf (cluster-dispatch-staging-pd-async!
                      cs "req-nofed" need 0 slab 32768 #t 400 500 20)))
            (check (cluster-staging-pd-result-status nf) => 'fail-closed-no-federation)
            (check (cluster-staging-pd-result-all-conserved? nf) => #t))
          (let ((nf-tr (cluster-dispatch-staging-tree-race!
                         cs "req-nofed-tr" need 0 slab 32768 #t 400 500 20)))
            (check (cluster-staging-treerace-result-status nf-tr) => 'fail-closed-no-federation))

          (cluster-register-staging-federation-session! cs fsess)
          (let ((w-unauth  (%register-test-worker! cs "n-unauth"  "did:kont:c-unauth"  'decode  #t cap))
                (w-revoked (%register-test-worker! cs "n-revoked" "did:kont:c-revoked" 'decode  #t cap))
                (w-lowcred (%register-test-worker! cs "n-lowcred" "did:kont:c-lowcred" 'decode  #t tiny))
                (w-prefill (%register-test-worker! cs "n-prefill" "did:kont:c-prefill" 'prefill #t cap))
                (w-fast    (%register-test-worker! cs "n-fast"    "did:kont:c-fast"    'decode  #f cap))
                (w-dec0    (%register-test-worker! cs "n-dec0"    "did:kont:c-dec0"    'decode  #t cap))
                (w-dec1    (%register-test-worker! cs "n-dec1"    "did:kont:c-dec1"    'hybrid  #t cap)))
            (%admit-peer! fsess "did:kont:c-revoked" 'local-shm "shm0" 8000 120 2)
            (%admit-peer! fsess "did:kont:c-lowcred" 'local-shm "shm0" 8001 121 2)
            (%admit-peer! fsess "did:kont:c-prefill" 'local-shm "shm0" 8002 122 2)
            (%admit-peer! fsess "did:kont:c-fast"    'local-shm "shm0" 8003 123 2)
            (staging-handshake-revoke-ucan! cp 120 3 #f #f)

            ;; (a) Unauth / revoked / low-credit fail-closed with 0 credit churn on unauth/revoked.
            (let ((r-unauth (cluster-dispatch-staging-pd-async!
                              cs "req-u" need 0 slab 32768 #t 400 500 20 target-node-id: "n-unauth")))
              (check (cluster-staging-pd-result-status r-unauth) => 'fail-closed-unauthenticated)
              (check (cluster-staging-pd-result-credit-acquired? r-unauth) => #f))
            (let ((r-rev (cluster-dispatch-staging-pd-async!
                           cs "req-r" need 0 slab 32768 #t 400 500 20 target-node-id: "n-revoked")))
              (check (cluster-staging-pd-result-status r-rev) => 'fail-closed-unauthenticated)
              (check (cluster-staging-pd-result-credit-acquired? r-rev) => #f))
            (check (%aget (credit-ledger-stats ledger) 'total-acquires) => 0)
            (check (%aget (staging-wire-transport-stats tr) 'fast-tx) => 0)

            ;; Low-credit worker fails closed cleanly with credit conservation.
            (let ((r-low (cluster-dispatch-staging-pd-async!
                           cs "req-low" need 0 slab 32768 #t 400 500 20
                           target-node-id: "n-lowcred" require-0ulp?: #t)))
              (check (cluster-staging-pd-result-status r-low) => 'fail-closed-credit-unavailable)
              (check (cluster-staging-pd-result-all-conserved? r-low) => #t))

            ;; Now admit 0-ULP decode workers n-dec0 and n-dec1 at epoch 4 (> revoked epoch 3).
            (%admit-peer! fsess "did:kont:c-dec0" 'local-shm "shm0" 8004 124 4)
            (%admit-peer! fsess "did:kont:c-dec1" 'local-shm "shm0" 8005 125 4)

            ;; (b) Single-worker async staging P/D dispatch on n-dec0 with 4D credit conservation.
            (let ((r-ok (cluster-dispatch-staging-pd-async!
                          cs "req-pd1" need 0 slab 32768 #t 400 500 20
                          target-node-id: "n-dec0"
                          prompt-hashes: '("h-a" "h-b")
                          require-0ulp?: #t)))
              (check (cluster-staging-pd-result-status r-ok) => 'ok)
              (check (cluster-staging-pd-result-node-id r-ok) => "n-dec0")
              (check (cluster-staging-pd-result-credit-acquired? r-ok) => #t)
              (check (cluster-staging-pd-result-credit-released? r-ok) => #t)
              (check (cluster-staging-pd-result-all-conserved? r-ok) => #t)
              (check (atomic-fxbox-ref (cluster-worker-served-b w-dec0) (memory-order acquire)) => 1)
              (check (atomic-fxbox-ref (cluster-worker-inflight-b w-dec0) (memory-order acquire)) => 0)
              (check (cluster-worker-warm-blocks cs "n-dec0") => '("h-a" "h-b"))
              (check (stock-4d-equal? (credit-ledger-node-leased ledger "n-dec0") stock-4d-zero) => #t))

            ;; (c) Credit-conserved Federated Tree-Race with mid-flight revocation of n-dec0!
            (let* ((rev-armed (make-atomic-fxbox 0))
                   (tr-ok (cluster-dispatch-staging-tree-race!
                            cs "req-tr1" need 1 slab 32768 #t 400 500 20
                            max-branches: 4
                            prompt-hashes: '("h-race-1")
                            require-0ulp?: #t
                            on-branch-armed:
                            (lambda (_idx pdid _tkt)
                              (when (and (equal? pdid "did:kont:c-dec0")
                                         (fx= (atomic-fxbox-compare-and-swap!
                                                rev-armed 0 1 (memory-order acquire-release)) 0))
                                (staging-handshake-revoke-ucan! cp 124 5 #f #f))))))
              (check (cluster-staging-treerace-result-status tr-ok) => 'ok)
              (check (cluster-staging-treerace-result-winner-node-id tr-ok) => "n-dec1")
              (check (cluster-staging-treerace-result-winner-peer-did tr-ok) => "did:kont:c-dec1")
              (check (cluster-staging-treerace-result-rejected-unauth-n tr-ok) => 2)
              (check (cluster-staging-treerace-result-skipped-credit-n tr-ok) => 1)
              (check (cluster-staging-treerace-result-credit-acquired-n tr-ok) => 2)
              (check (cluster-staging-treerace-result-credit-released-n tr-ok) => 2)
              (check (cluster-staging-treerace-result-all-conserved? tr-ok) => #t)
              ;; Winner n-dec1 got served=1 & warm hash; mid-flight revoked n-dec0 stayed at served=1!
              (check (atomic-fxbox-ref (cluster-worker-served-b w-dec1) (memory-order acquire)) => 1)
              (check (atomic-fxbox-ref (cluster-worker-served-b w-dec0) (memory-order acquire)) => 1)
              (check (cluster-worker-warm-blocks cs "n-dec1") => '("h-race-1"))
              ;; Zero leaked inflight counters, 0 leased credits, 0 arena slots, 0 scratch slabs!
              (for-each
                (lambda (w)
                  (check (atomic-fxbox-ref (cluster-worker-inflight-b w) (memory-order acquire)) => 0))
                (list w-unauth w-revoked w-lowcred w-prefill w-fast w-dec0 w-dec1))
              (check (stock-4d-equal? (credit-ledger-node-leased ledger "n-dec0") stock-4d-zero) => #t)
              (check (stock-4d-equal? (credit-ledger-node-leased ledger "n-dec1") stock-4d-zero) => #t)
              (let ((wstats (staging-wire-transport-stats tr))
                    (bstats (cluster-staging-bridge-stats cs)))
                (check (%aget bstats 'federation-attached) => #t)
                (check (%aget bstats 'all-credits-conserved) => #t)
                (check (%aget (%aget wstats 'tx-scratch-pool) 'inflight) => 0)
                (check (%aget wstats 'inflight-arena-slots) => 0)))))))

    (test-case "3. True Multi-Core Gambit SMP Concurrent Stress with 12.5% UC-Drop Escape"
      ;; Install 12.5% deterministic UC-drop fault hook on fast-ring to exercise concurrent multi-hop escape!
      (register-blind-interconnect-port-capability!
        (make-native-blind-interconnect-port-capability
          'smp-stress-uc-drop-interconnect
          fault-hook: (lambda (_peer _off _len ticket)
                        (if (fx= (fxand ticket 7) 1)
                          +interconnect-status-uc-dropped+
                          +interconnect-status-ok+))))
      (with-cleanup-fast
        (dock-blind-interconnect-port-capability! #t)
        (let* ((cs    (%make-test-cluster-state))
               (ledger (cluster-credit-ledger cs))
               (tr    (create-staging-ensemble-wire-transport
                        "did:kont:smp-coord" +interconnect-prov-still-loopback+ #f 10 #f StagingLocalShmPolicy.))
               (coord (create-pd-staging-handoff-coordinator tr))
               (fsess (create-staging-federation-session "did:kont:smp-coord" coord #f 1))
               (cp    (staging-federation-session-control-plane fsess))
               (sched (pd-staging-handoff-scheduler coord))
               (slab  (make-u8vector 2048 #x2B))
               (need  '((host-mb . 16) (device-mb . 32) (batch-slots . 1) (kv-pages . 2)))
               (cap   '((host-mb . 1024) (device-mb . 2048) (batch-slots . 64) (kv-pages . 512)))
               (ok-af   (make-atomic-fxbox 0))
               (err-af  (make-atomic-fxbox 0))
               (done-af (make-atomic-fxbox 0)))
          (with-cleanup-fast
            (close-pd-staging-handoff-coordinator! coord)
            (cluster-register-staging-federation-session! cs fsess)
            (let ((ws
                    (list
                      (%register-test-worker! cs "smp-w0" "did:kont:smp-w0" 'decode #t cap)
                      (%register-test-worker! cs "smp-w1" "did:kont:smp-w1" 'decode #t cap)
                      (%register-test-worker! cs "smp-w2" "did:kont:smp-w2" 'decode #t cap)
                      (%register-test-worker! cs "smp-w3" "did:kont:smp-w3" 'decode #t cap))))
              (%admit-peer! fsess "did:kont:smp-w0" 'local-shm "shm0" 9000 130 2)
              (%admit-peer! fsess "did:kont:smp-w1" 'local-shm "shm0" 9001 131 2)
              (%admit-peer! fsess "did:kont:smp-w2" 'local-shm "shm0" 9002 132 2)
              (%admit-peer! fsess "did:kont:smp-w3" 'local-shm "shm0" 9003 133 2)

              ;; Spawn 4 concurrent producer threads + 1 concurrent harvester + 1 concurrent mid-run revoker!
              (let* ((producers
                       (let lp ((tid 0) (acc '()))
                         (if (fx>= tid 4)
                           acc
                           (let ((my-id tid))
                             (lp (fx+ tid 1)
                                 (cons
                                   (spawn
                                     (lambda ()
                                       (with-catch
                                         (lambda (_e)
                                           (atomic-fxbox-fetch-add! err-af 1 (memory-order acquire-release)))
                                         (lambda ()
                                           (let iter ((k 0))
                                             (when (fx< k 12)
                                               (let ((rid (string-append "smp-" (number->string my-id) "-" (number->string k))))
                                                 (if (fx= (fxand k 1) 0)
                                                   (let ((r (cluster-dispatch-staging-tree-race!
                                                              cs rid need k slab 32768 #t 400 500 20
                                                              max-branches: 3 require-0ulp?: #t)))
                                                     (when (eq? (cluster-staging-treerace-result-status r) 'ok)
                                                       (atomic-fxbox-fetch-add! ok-af 1 (memory-order acquire-release))))
                                                   (let ((r (cluster-dispatch-staging-pd-async!
                                                              cs rid need k slab 32768 #t 400 500 20
                                                              require-0ulp?: #t)))
                                                     (when (or (eq? (cluster-staging-pd-result-status r) 'ok)
                                                               (eq? (cluster-staging-pd-result-status r) 'ok-ip-escape))
                                                       (atomic-fxbox-fetch-add! ok-af 1 (memory-order acquire-release))))))
                                               (iter (fx+ k 1))))))))
                                   acc))))))
                     (harvester
                       (spawn
                         (lambda ()
                           (let lp ((rounds 0))
                             (when (and (fx= (atomic-fxbox-ref done-af (memory-order acquire)) 0)
                                        (fx< rounds 200))
                               (staging-nm-scheduler-harvest-quantum! sched #f 16)
                               (thread-yield!)
                               (lp (fx+ rounds 1)))))))
                     (revoker
                       (spawn
                         (lambda ()
                           ;; Yield briefly so producers are mid-flight, then revoke smp-w0!
                           (let lp ((y 0))
                             (when (fx< y 16)
                               (thread-yield!)
                               (lp (fx+ y 1))))
                           (staging-handshake-revoke-ucan! cp 130 5 #f #f)
                           (cluster-staging-bridge-stats cs)))))
                (for-each thread-join! producers)
                (atomic-fxbox-set! done-af 1 (memory-order release))
                (thread-join! harvester)
                (thread-join! revoker)
                (staging-nm-scheduler-drain-until-idle! sched #f 128)
                (check (atomic-fxbox-ref err-af (memory-order acquire)) => 0)
                (check (>= (atomic-fxbox-ref ok-af (memory-order acquire)) 24) => #t)
                (check (credit-ledger-all-conserved? ledger) => #t)
                (for-each
                  (lambda (w)
                    (check (atomic-fxbox-ref (cluster-worker-inflight-b w) (memory-order acquire)) => 0))
                  ws)
                (for-each
                  (lambda (nid)
                    (check (stock-4d-equal? (credit-ledger-node-leased ledger nid) stock-4d-zero) => #t))
                  '("smp-w0" "smp-w1" "smp-w2" "smp-w3"))
                (let* ((wstats (staging-wire-transport-stats tr))
                       (nm     (%aget wstats 'nm-async-scheduler))
                       (pool   (%aget wstats 'tx-scratch-pool)))
                  (check (%aget nm 'pinned-carriers) => 0)
                  (check (%aget nm 'inflight-tickets) => 0)
                  (check (%aget nm 'inflight-arena-slots) => 0)
                  (check (%aget pool 'inflight) => 0))))))))

    (test-case "4. Cluster Credit-Conserved 32:1 Multi-Block EMUU-KV Batch Handoff & Pre-Credit Gates"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((cs     (%make-test-cluster-state))
             (ledger (cluster-credit-ledger cs))
             (tr     (create-staging-ensemble-wire-transport
                       "did:kont:batch-coord" +interconnect-prov-still-loopback+ #f 10 #f StagingLocalShmPolicy.))
             (coord  (create-pd-staging-handoff-coordinator tr))
             (fsess  (create-staging-federation-session "did:kont:batch-coord" coord #f 1))
             (need   '((host-mb . 64) (device-mb . 128) (batch-slots . 1) (kv-pages . 16)))
             (cap    '((host-mb . 512) (device-mb . 1024) (batch-slots . 8) (kv-pages . 64)))
             ;; Live Prefill & Decode EMUU-KV arenas exporting/rehydrating 16 x 4 KiB blocks.
             (arena-p (emmu-arena-create 16 4096))
             (arena-d (emmu-arena-create 16 4096))
             (slabs16 (make-vector 16 #f)))
        (with-cleanup-fast
          (close-pd-staging-handoff-coordinator! coord)
          (let mk ((i 0))
            (when (fx< i 16)
              (let ((bid (emmu-slab-alloc! arena-p))
                    (src (make-u8vector 4096 (fxand (fx+ #x20 i) #xFF)))
                    (exp (make-u8vector 4096 0)))
                (check (fx>= bid 0) => #t)
                (check (emmu-slab-write-bytes! arena-p bid src 0 4096) => 0)
                (check (emmu-slab-read-bytes! arena-p bid exp 0 4096) => 0)
                (vector-set! slabs16 i exp))
              (mk (fx+ i 1))))
          ;; Fail-closed without federation session (0 credit churn).
          (let ((r0 (cluster-dispatch-staging-pd-batch!
                      cs "req-b0" need 0 slabs16 32768 #t 400 500 10)))
            (check (cluster-staging-pd-batch-result-status r0) => 'fail-closed-no-federation)
            (check (cluster-staging-pd-batch-result-doorbells-rung r0) => 0))
          (cluster-register-staging-federation-session! cs fsess)
          (let ((w-unauth (%register-test-worker! cs "b-unauth" "did:kont:b-unauth" 'decode #t cap))
                (w-dec    (%register-test-worker! cs "b-dec"    "did:kont:b-dec"    'decode #t cap)))
            (%admit-peer! fsess "did:kont:b-dec" 'local-shm "shm0" 9001 140 2)
            ;; (a) Pre-credit Auth & Law-3 gates reject BEFORE acquiring credit or ringing doorbells.
            (let ((ru (cluster-dispatch-staging-pd-batch!
                        cs "req-bu" need 0 slabs16 32768 #t 400 500 10 target-node-id: "b-unauth"))
                  (rl (cluster-dispatch-staging-pd-batch!
                        cs "req-bl" need 0 slabs16 32768 #t 400 500 106 target-node-id: "b-dec")))
              (check (cluster-staging-pd-batch-result-status ru) => 'fail-closed-unauthenticated)
              (check (cluster-staging-pd-batch-result-credit-acquired? ru) => #f)
              (check (cluster-staging-pd-batch-result-doorbells-rung ru) => 0)
              (check (cluster-staging-pd-batch-result-status rl) => 'fail-closed-law3)
              (check (cluster-staging-pd-batch-result-credit-acquired? rl) => #f)
              (check (cluster-staging-pd-batch-result-doorbells-rung rl) => 0)
              (check (%aget (credit-ledger-stats ledger) 'total-acquires) => 0))
            ;; (b) Authenticated 16-block EMUU-KV batch fires strictly 1 PCIe doorbell (`16:1`),
            ;; conserves 4D credit exact-once, and updates worker telemetry.
            (let ((rok (cluster-dispatch-staging-pd-batch!
                         cs "req-bok" need 0 slabs16 32768 #t 400 500 10
                         target-node-id: "b-dec"
                         prompt-hashes: '("bh-0" "bh-1")
                         require-0ulp?: #t)))
              (check (cluster-staging-pd-batch-result-status rok) => 'ok-chained-fast)
              (check (cluster-staging-pd-batch-result-doorbells-rung rok) => 1)
              (check (cluster-staging-pd-batch-result-wrs-posted rok) => 16)
              (check (> (cluster-staging-pd-batch-result-shannon-bytes-saved rok) 0) => #t)
              (check (cluster-staging-pd-batch-result-credit-acquired? rok) => #t)
              (check (cluster-staging-pd-batch-result-credit-released? rok) => #t)
              (check (cluster-staging-pd-batch-result-all-conserved? rok) => #t)
              (check (atomic-fxbox-ref (cluster-worker-served-b w-dec) (memory-order acquire)) => 1)
              (check (atomic-fxbox-ref (cluster-worker-inflight-b w-dec) (memory-order acquire)) => 0)
              (check (cluster-worker-warm-blocks cs "b-dec") => '("bh-0" "bh-1"))
              (check (stock-4d-equal? (credit-ledger-node-leased ledger "b-dec") stock-4d-zero) => #t)
              ;; (c) Decode-side EMUU arena rehydration of all 16 received blocks (`0` loss on Audit0ULP).
              (let ((rehyd (make-u8vector 4096 0)))
                (let rlp ((i 0))
                  (when (fx< i 16)
                    (let ((dbid (emmu-slab-alloc! arena-d))
                          (src  (vector-ref slabs16 i)))
                      (check (emmu-slab-write-bytes! arena-d dbid src 0 4096) => 0)
                      (check (emmu-slab-read-bytes! arena-d dbid rehyd 0 4096) => 0)
                      (check (u8vector-ref rehyd 0) => (fxand (fx+ #x20 i) #xFF))
                      (check (u8vector-ref rehyd 4095) => (fxand (fx+ #x20 i) #xFF)))
                    (rlp (fx+ i 1))))))))))

    (test-case "5. Federation Authenticated 32:1 Batch Dispatch & Hardware/Revocation Pre-Gates"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((tr-l    (create-staging-ensemble-wire-transport
                        "did:kont:fedb-local" +interconnect-prov-still-loopback+ #f 10 #f StagingLocalShmPolicy.))
             (coord-l (create-pd-staging-handoff-coordinator tr-l))
             (fsess-l (create-staging-federation-session "did:kont:fedb-local" coord-l #f 1))
             (cp-l    (staging-federation-session-control-plane fsess-l))
             (slabs16 (make-vector 16 (make-u8vector 4096 #x3F))))
        (with-cleanup-fast
          (close-pd-staging-handoff-coordinator! coord-l)
          (%admit-peer! fsess-l "did:kont:fb-ok"  'local-shm "shm0" 9100 150 2)
          (%admit-peer! fsess-l "did:kont:fb-rev" 'local-shm "shm0" 9101 151 2)
          (staging-handshake-revoke-ucan! cp-l 151 3 #f #f)
          ;; Unauthenticated & revoked peers rejected BEFORE ringing any doorbell.
          (let ((ru (federation-authenticated-pd-batch-dispatch!
                      fsess-l "did:kont:fb-unknown" "dec/kv" 0 slabs16 32768 #t 400 500 10))
                (rr (federation-authenticated-pd-batch-dispatch!
                      fsess-l "did:kont:fb-rev" "dec/kv" 0 slabs16 32768 #t 400 500 10))
                (rl (federation-authenticated-pd-batch-dispatch!
                      fsess-l "did:kont:fb-ok" "dec/kv" 0 slabs16 32768 #t 400 500 106)))
            (check (staging-federation-dispatch-result-status ru) => 'fail-closed-unauthenticated-peer)
            (check (staging-federation-dispatch-result-status rr) => 'fail-closed-revoked-peer)
            (check (staging-federation-dispatch-result-status rl) => 'fail-closed-law3)
            (check (%aget (staging-wire-transport-stats tr-l) 'fast-tx) => 0))
          ;; Admitted peer fires 16:1 single doorbell with zero-receipt-alloc summary receipt.
          (let* ((rok (federation-authenticated-pd-batch-dispatch!
                        fsess-l "did:kont:fb-ok" "dec/kv" 0 slabs16 32768 #t 400 500 10))
                 (br  (staging-federation-dispatch-result-backend-result rok)))
            (check (staging-federation-dispatch-result-status rok) => 'ok)
            (check (staging-batch-tx-receipt? br) => #t)
            (check (staging-batch-tx-receipt-doorbells-rung br) => 1)
            (check (staging-batch-tx-receipt-wrs-posted br) => 16)
            (check (vector-length (staging-batch-tx-receipt-receipts br)) => 0)
            (check (> (staging-batch-tx-receipt-shannon-bytes-saved br) 0) => #t))
          ;; Explicit `max-batch-wrs: 8` on 16 blocks MUST split into 2 doorbells (`8 + 8`).
          (let* ((rok8 (federation-authenticated-pd-batch-dispatch!
                         fsess-l "did:kont:fb-ok" "dec/kv" 16 slabs16 32768 #t 400 500 10 max-batch-wrs: 8))
                 (br8  (staging-federation-dispatch-result-backend-result rok8)))
            (check (staging-federation-dispatch-result-status rok8) => 'ok)
            (check (staging-batch-tx-receipt-doorbells-rung br8) => 2)
            (check (staging-batch-tx-receipt-wrs-posted br8) => 16))))
      ;; Ascend `ACL 507015` quarantined die pre-gate rejects multi-block batch with 0 doorbells!
      (let* ((tr-a    (create-staging-ensemble-wire-transport
                        "did:kont:fedb-asc" +interconnect-prov-still-loopback+ #f 10 #f StagingAscendHixlPolicy.))
             (coord-a (create-pd-staging-handoff-coordinator tr-a))
             (ctrl-a  (create-tri-backend-controller 'ascend-hixl))
             (cp-a    (create-staging-control-plane-registry ctrl-a))
             (fsess-a (create-staging-federation-session "did:kont:fedb-asc" coord-a cp-a 1))
             (slabs8  (make-vector 8 (make-u8vector 4096 #x3F))))
        (with-cleanup-fast
          (close-pd-staging-handoff-coordinator! coord-a)
          (%admit-peer! fsess-a "did:kont:asc-bad"  'ascend-hixl "hixl0" 9200 160 2 'hixl-plane-f 3)
          (%admit-peer! fsess-a "did:kont:asc-good" 'ascend-hixl "hixl0" 9201 161 2 'hixl-plane-f 1)
          (ascend-report-die-fault! ctrl-a 3 +ascend-acl-die-poison-code+ #f 4)
          (let ((rq (federation-authenticated-pd-batch-dispatch!
                      fsess-a "did:kont:asc-bad" "dec/kv" 0 slabs8 32768 #t 400 500 10))
                (rg (federation-authenticated-pd-batch-dispatch!
                      fsess-a "did:kont:asc-good" "dec/kv" 0 slabs8 32768 #t 400 500 10 achieved-gb-s: 185.0)))
            (check (staging-federation-dispatch-result-status rq) => 'fail-closed-hardware)
            (check (staging-federation-dispatch-result-hardware-route rq) => 'reject-quarantined-die)
            (check (staging-federation-dispatch-result-status rg) => 'ok)
            (check (staging-batch-tx-receipt-doorbells-rung
                     (staging-federation-dispatch-result-backend-result rg)) => 1)
            (check (staging-batch-tx-receipt-wrs-posted
                     (staging-federation-dispatch-result-backend-result rg)) => 8)))))

    (test-case "6. Cluster 4D Credit-Conserved Symmetric RX Rehydration & Zero-Copy emmu-seq Assembly + Rollback"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((cs     (%make-test-cluster-state))
             (ledger (cluster-credit-ledger cs))
             (tr     (create-staging-ensemble-wire-transport
                       "did:kont:rx-cluster-coord" +interconnect-prov-still-loopback+ #f 10 #f StagingLocalShmPolicy.))
             (coord  (create-pd-staging-handoff-coordinator tr))
             (fsess  (create-staging-federation-session "did:kont:rx-cluster-coord" coord #f 1))
             (cp     (staging-federation-session-control-plane fsess))
             (need   '((host-mb . 64) (device-mb . 128) (batch-slots . 1) (kv-pages . 16)))
             (cap    '((host-mb . 512) (device-mb . 1024) (batch-slots . 8) (kv-pages . 64)))
             (tiny   '((host-mb . 4) (device-mb . 4) (batch-slots . 0) (kv-pages . 0)))
             (arena  (emmu-arena-create 32 4096))
             (slabs16 (let ((v (make-vector 16 #f)))
                        (let lp ((i 0))
                          (when (fx< i 16)
                            (vector-set! v i (make-u8vector 4096 (fxand (fx+ #x40 i) #xFF)))
                            (lp (fx+ i 1))))
                        v)))
        (with-cleanup-fast
          (begin (emmu-arena-destroy! arena)
                 (close-pd-staging-handoff-coordinator! coord))
          ;; Populate 16 zero-ulp-exact frames in the staging ring and capture arena offsets & frame lengths.
          (let* ((tx    (staging-wire-transport-send-encoded-kv-batch!
                          tr "did:kont:rx-dec" "decode/kv" "kv" 77 0 'zero-ulp-exact slabs16 15 #f 16 #t))
                 (rcpts (staging-batch-tx-receipt-receipts tx))
                 (offs  (make-s32vector 16 0))
                 (flens (make-s32vector 16 0)))
            (let lp ((i 0))
              (when (fx< i 16)
                (let ((r (vector-ref rcpts i)))
                  (s32vector-set! offs i (staging-tx-receipt-arena-offset r))
                  (s32vector-set! flens i (staging-tx-receipt-frame-bytes r)))
                (lp (fx+ i 1))))
            ;; (a) Pre-credit gates: no federation, Law-3 cap > 105, unauth worker, low credit -> 0 Plane-A touch.
            (let ((r-nofed (cluster-rehydrate-staging-pd-batch!
                             cs "rx-nofed" need arena offs flens count: 16 assemble-seq?: #t)))
              (check (cluster-staging-pd-rx-result-status r-nofed) => 'fail-closed-no-federation)
              (check (cluster-staging-pd-rx-result-credit-acquired? r-nofed) => #f)
              (check (emmu-arena-live-blocks arena) => 0))
            (cluster-register-staging-federation-session! cs fsess)
            (let ((w-unauth (%register-test-worker! cs "rx-unauth" "did:kont:rx-unauth" 'decode #t cap))
                  (w-low    (%register-test-worker! cs "rx-low"    "did:kont:rx-low"    'decode #t tiny))
                  (w-dec    (%register-test-worker! cs "rx-dec"    "did:kont:rx-dec"    'decode #t cap)))
              (%admit-peer! fsess "did:kont:rx-low" 'local-shm "shm0" 9300 170 2)
              (%admit-peer! fsess "did:kont:rx-dec" 'local-shm "shm0" 9301 171 2)
              (let ((r-law3 (cluster-rehydrate-staging-pd-batch!
                              cs "rx-law3" need arena offs flens target-node-id: "rx-dec"
                              count: 16 risk-cap-mnats: 106 assemble-seq?: #t))
                    (r-unauth (cluster-rehydrate-staging-pd-batch!
                                cs "rx-u" need arena offs flens target-node-id: "rx-unauth"
                                count: 16 assemble-seq?: #t)))
                (check (cluster-staging-pd-rx-result-status r-law3) => 'fail-closed-law3)
                (check (cluster-staging-pd-rx-result-credit-acquired? r-law3) => #f)
                (check (cluster-staging-pd-rx-result-status r-unauth) => 'fail-closed-unauthenticated)
                (check (cluster-staging-pd-rx-result-credit-acquired? r-unauth) => #f)
                (check (%aget (credit-ledger-stats ledger) 'total-acquires) => 0)
                (check (emmu-arena-live-blocks arena) => 0))
              (let ((r-low (cluster-rehydrate-staging-pd-batch!
                             cs "rx-low" need arena offs flens target-node-id: "rx-low"
                             count: 16 assemble-seq?: #t)))
                (check (cluster-staging-pd-rx-result-status r-low) => 'fail-closed-credit-unavailable)
                (check (cluster-staging-pd-rx-result-all-conserved? r-low) => #t)
                (check (emmu-arena-live-blocks arena) => 0))

              ;; (b) Authenticated 16-block rehydration + zero-copy `emmu-seq` assembly + idempotent dedup!
              (let* ((r-ok (cluster-rehydrate-staging-pd-batch!
                             cs "rx-ok" need arena offs flens target-node-id: "rx-dec"
                             count: 16 dedup?: #t assemble-seq?: #t
                             prompt-hashes: '("rxh-0" "rxh-1") require-0ulp?: #t))
                     (seq  (cluster-staging-pd-rx-result-assembled-seq r-ok))
                     (chk  (make-u8vector 4096 0)))
                (check (cluster-staging-pd-rx-result-status r-ok) => 'ok-rehydrated)
                (check (cluster-staging-pd-rx-result-blocks-admitted r-ok) => 16)
                (check (cluster-staging-pd-rx-result-credit-acquired? r-ok) => #t)
                (check (cluster-staging-pd-rx-result-credit-released? r-ok) => #t)
                (check (cluster-staging-pd-rx-result-all-conserved? r-ok) => #t)
                (check (emmu-seq? seq) => #t)
                (check (emmu-seq-block-count seq) => 16)
                (check (emmu-arena-live-blocks arena) => 16)
                (check (atomic-fxbox-ref (cluster-worker-served-b w-dec) (memory-order acquire)) => 1)
                (check (atomic-fxbox-ref (cluster-worker-inflight-b w-dec) (memory-order acquire)) => 0)
                (check (cluster-worker-warm-blocks cs "rx-dec") => '("rxh-0" "rxh-1"))
                (let vlp ((i 0))
                  (when (fx< i 16)
                    (let ((bid (emmu-seq-block-at seq i)))
                      (check (fx>= bid 0) => #t)
                      (check (emmu-slab-read-bytes! arena bid chk 0 4096) => 0)
                      (check (u8vector-ref chk 0) => (fxand (fx+ #x40 i) #xFF))
                      (check (u8vector-ref chk 4095) => (fxand (fx+ #x40 i) #xFF)))
                    (vlp (fx+ i 1))))
                ;; Second pass with `dedup?: #t` deduplicates all 16 frames cleanly (`0` new slabs).
                (let ((r-dup (cluster-rehydrate-staging-pd-batch!
                               cs "rx-dup" need arena offs flens target-node-id: "rx-dec"
                               count: 16 dedup?: #t assemble-seq?: #t)))
                  (check (cluster-staging-pd-rx-result-status r-dup) => 'ok-deduped)
                  (check (cluster-staging-pd-rx-result-blocks-deduped r-dup) => 16)
                  (check (cluster-staging-pd-rx-result-assembled-seq r-dup) => #f)
                  (check (cluster-staging-pd-rx-result-all-conserved? r-dup) => #t)
                  (check (emmu-arena-live-blocks arena) => 16))
                (emmu-seq-release-all! seq)
                (check (emmu-arena-live-blocks arena) => 0))

              ;; (c) Zero-copy `emmu-seq` assembly failure (`max-seq-blocks < admitted`) rolls back ALL 16 slabs & credit!
              (let ((r-badseq (cluster-rehydrate-staging-pd-batch!
                                cs "rx-badseq" need arena offs flens target-node-id: "rx-dec"
                                count: 16 dedup?: #f assemble-seq?: #t max-seq-blocks: 4)))
                (check (cluster-staging-pd-rx-result-status r-badseq) => 'fail-closed-seq-assembly)
                (check (cluster-staging-pd-rx-result-assembled-seq r-badseq) => #f)
                (check (cluster-staging-pd-rx-result-credit-acquired? r-badseq) => #t)
                (check (cluster-staging-pd-rx-result-credit-released? r-badseq) => #t)
                (check (cluster-staging-pd-rx-result-all-conserved? r-badseq) => #t)
                (check (emmu-arena-live-blocks arena) => 0)
                (check (atomic-fxbox-ref (cluster-worker-inflight-b w-dec) (memory-order acquire)) => 0))

              ;; (d) Post-assembly mid-flight UCAN revocation destroys `emmu-seq`, frees ALL 16 slabs & conserves credit!
              (let ((r-rev (cluster-rehydrate-staging-pd-batch!
                             cs "rx-rev-mid" need arena offs flens target-node-id: "rx-dec"
                             count: 16 dedup?: #f assemble-seq?: #t
                             on-after-assemble:
                             (lambda (seq)
                               (check (emmu-seq-block-count seq) => 16)
                               (staging-handshake-revoke-ucan! cp 171 5 #f #f)))))
                (check (cluster-staging-pd-rx-result-status r-rev) => 'fail-closed-revoked-midflight)
                (check (cluster-staging-pd-rx-result-assembled-seq r-rev) => #f)
                (check (cluster-staging-pd-rx-result-credit-acquired? r-rev) => #t)
                (check (cluster-staging-pd-rx-result-credit-released? r-rev) => #t)
                (check (cluster-staging-pd-rx-result-all-conserved? r-rev) => #t)
                (check (emmu-arena-live-blocks arena) => 0)
                (check (atomic-fxbox-ref (cluster-worker-inflight-b w-dec) (memory-order acquire)) => 0)
                (check (stock-4d-equal? (credit-ledger-node-leased ledger "rx-dec") stock-4d-zero) => #t))

              ;; Post-revocation retry rejected BEFORE credit acquisition (`0` credit churn).
              (let* ((acq-before (%aget (credit-ledger-stats ledger) 'total-acquires))
                     (r-post (cluster-rehydrate-staging-pd-batch!
                               cs "rx-post-rev" need arena offs flens target-node-id: "rx-dec"
                               count: 16 dedup?: #f assemble-seq?: #t)))
                (check (cluster-staging-pd-rx-result-status r-post) => 'fail-closed-unauthenticated)
                (check (cluster-staging-pd-rx-result-credit-acquired? r-post) => #f)
                (check (%aget (credit-ledger-stats ledger) 'total-acquires) => acq-before)
                (check (emmu-arena-live-blocks arena) => 0)))))))

    (test-case "7. End-to-End Credit-Conserved Arena-to-Arena Prefill emmu-seq -> Staging Ring -> Decode emmu-seq Relay"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((cs      (%make-test-cluster-state))
             (ledger  (cluster-credit-ledger cs))
             (tr      (create-staging-ensemble-wire-transport
                        "did:kont:relay-coord" +interconnect-prov-still-loopback+ #f 10 #f StagingLocalShmPolicy.))
             (coord   (create-pd-staging-handoff-coordinator tr))
             (fsess   (create-staging-federation-session "did:kont:relay-coord" coord #f 1))
             (cp      (staging-federation-session-control-plane fsess))
             (need    '((host-mb . 64) (device-mb . 128) (batch-slots . 1) (kv-pages . 16)))
             (cap     '((host-mb . 512) (device-mb . 1024) (batch-slots . 8) (kv-pages . 64)))
             (arena-p (emmu-arena-create 32 4096))
             (arena-d (emmu-arena-create 32 4096))
             (arena-m (emmu-arena-create 8 2048)))
        (with-cleanup-fast
          (begin (emmu-arena-destroy! arena-p)
                 (emmu-arena-destroy! arena-d)
                 (emmu-arena-destroy! arena-m)
                 (close-pd-staging-handoff-coordinator! coord))
          ;; Populate 12-block Prefill root `emmu-seq`, O(1) COW `emmu-seq-fork`, and append 4 private tail blocks
          ;; -> 16-block hybrid COW+private Prefill `emmu-seq`!
          (let* ((srcs12 (make-vector 12 #f))
                 (lens12 (make-s32vector 12 4096))
                 (bids12 (make-s32vector 12 -1)))
            (let mk ((i 0))
              (when (fx< i 12)
                (vector-set! srcs12 i (make-u8vector 4096 (fxand (fx+ #x60 i) #xFF)))
                (mk (fx+ i 1))))
            (check (emmu-slab-alloc-and-write-batch! arena-p srcs12 lens12 12 bids12 0) => 0)
            (let* ((p-root (emmu-seq-assemble-from-blocks arena-p 24 bids12 12))
                   (p-seq  (emmu-seq-fork p-root)))
              (let ap ((k 0))
                (when (fx< k 4)
                  (let ((tb (emmu-seq-append-new-block! p-seq)))
                    (check (emmu-slab-write-bytes! arena-p tb (make-u8vector 4096 (fxand (fx+ #x6C k) #xFF)) 0 4096) => 0))
                  (ap (fx+ k 1))))
              (check (emmu-seq-block-count p-seq) => 16)
              ;; (a) Pre-credit gates: no federation, Law-3 > 105, block-size mismatch, unauthenticated worker.
              (let ((r0 (cluster-relay-staging-pd-seq!
                          cs "rel-nofed" need p-seq arena-d 0 32768 #t 400 500 10)))
                (check (cluster-staging-pd-relay-result-status r0) => 'fail-closed-no-federation)
                (check (emmu-arena-live-blocks arena-d) => 0))
              (cluster-register-staging-federation-session! cs fsess)
              (let ((w-unauth (%register-test-worker! cs "rel-unauth" "did:kont:rel-unauth" 'decode #t cap))
                    (w-dec    (%register-test-worker! cs "rel-dec"    "did:kont:rel-dec"    'decode #t cap)))
                (%admit-peer! fsess "did:kont:rel-dec" 'local-shm "shm0" 9401 181 2)
                (let ((r-law3 (cluster-relay-staging-pd-seq!
                                cs "rel-law3" need p-seq arena-d 0 32768 #t 400 500 106 target-node-id: "rel-dec"))
                      (r-mis  (cluster-relay-staging-pd-seq!
                                cs "rel-mis" need p-seq arena-m 0 32768 #t 400 500 10 target-node-id: "rel-dec"))
                      (r-u    (cluster-relay-staging-pd-seq!
                                cs "rel-u" need p-seq arena-d 0 32768 #t 400 500 10 target-node-id: "rel-unauth")))
                  (check (cluster-staging-pd-relay-result-status r-law3) => 'fail-closed-law3)
                  (check (cluster-staging-pd-relay-result-status r-mis) => 'fail-closed-block-size-mismatch)
                  (check (cluster-staging-pd-relay-result-status r-u) => 'fail-closed-unauthenticated)
                  (check (%aget (credit-ledger-stats ledger) 'total-acquires) => 0)
                  (check (emmu-arena-live-blocks arena-d) => 0))

                ;; (b1) Full end-to-end 16-block Arena-to-Arena `zero-ulp-exact` (`raw-floor-q16 = 65536`) relay:
                ;;      16:1 single doorbell, SINGLE end-to-end 4D credit lease (delta acquires == 1, 0 TOCTOU),
                ;;      bit-for-bit exact across COW prefix + private tail, O(1) COW fork!
                (let* ((acq-before (%aget (credit-ledger-stats ledger) 'total-acquires))
                       (r-ok (cluster-relay-staging-pd-seq!
                               cs "rel-ok-exact" need p-seq arena-d 0 65536 #f 400 500 10
                               target-node-id: "rel-dec"
                               max-seq-blocks: 24
                               prompt-hashes: '("relh-0" "relh-1")
                               require-0ulp?: #t))
                       (acq-after (%aget (credit-ledger-stats ledger) 'total-acquires))
                       (dseq (cluster-staging-pd-relay-result-decode-seq r-ok)))
                  (check (cluster-staging-pd-relay-result-status r-ok) => 'ok-relayed)
                  (check (fx- acq-after acq-before) => 1)
                  (check (cluster-staging-pd-relay-result-blocks-relayed r-ok) => 16)
                  (check (cluster-staging-pd-relay-result-doorbells-rung r-ok) => 1)
                  ;; Credit-exhausted pre-TX gate: 0 doorbells, 0 orphaned ring frames, 0 Decode arena touch!
                  (let* ((need-huge '((host-mb . 99999) (device-mb . 99999) (batch-slots . 1) (kv-pages . 16)))
                         (r-nocred  (cluster-relay-staging-pd-seq!
                                      cs "rel-nocred" need-huge p-seq arena-d 64 65536 #f 400 500 10
                                      target-node-id: "rel-dec" require-0ulp?: #t)))
                    (check (cluster-staging-pd-relay-result-status r-nocred) => 'fail-closed-credit-unavailable)
                    (check (cluster-staging-pd-relay-result-doorbells-rung r-nocred) => 0)
                    (check (cluster-staging-pd-relay-result-tx-result r-nocred) => #f)
                    (check (cluster-staging-pd-relay-result-all-conserved? r-nocred) => #t))
                  ;; Zero-alloc direct `out-offs`/`out-flens` fast-ring meta writeback allocates 0 receipt structs!
                  (check (vector-length
                           (staging-batch-tx-receipt-receipts
                             (cluster-staging-pd-batch-result-batch-receipt
                               (cluster-staging-pd-relay-result-tx-result r-ok)))) => 0)
                  (check (cluster-staging-pd-relay-result-all-conserved? r-ok) => #t)
                  (check (emmu-seq? dseq) => #t)
                  (check (emmu-seq-block-count dseq) => 16)
                  (check (emmu-arena-live-blocks arena-d) => 16)
                  (check (cluster-worker-warm-blocks cs "rel-dec") => '("relh-0" "relh-1"))
                  ;; Fork the Decode `emmu-seq` at O(1) COW (`0` new slabs!) & batch-verify all 16 blocks!
                  (let* ((d-fork (emmu-seq-fork dseq))
                         (vdsts  (make-vector 16 #f))
                         (vlens  (make-s32vector 16 4096)))
                    (check (emmu-seq? d-fork) => #t)
                    (check (emmu-arena-live-blocks arena-d) => 16)
                    (let ilp ((i 0))
                      (when (fx< i 16)
                        (vector-set! vdsts i (make-u8vector 4096 0))
                        (ilp (fx+ i 1))))
                    (check (emmu-seq-read-blocks-batch! d-fork 0 16 vdsts vlens) => 16)
                    (let vlp ((i 0))
                      (when (fx< i 16)
                        (let ((b (vector-ref vdsts i)) (tag (fxand (fx+ #x60 i) #xFF)))
                          (check (u8vector-ref b 0) => tag)
                          (check (u8vector-ref b 4095) => tag))
                        (vlp (fx+ i 1))))
                    (emmu-seq-release-all! d-fork))
                  (emmu-seq-release-all! dseq)
                  (check (emmu-arena-live-blocks arena-d) => 0))

                ;; (b2) Shannon-compressed `calm` (`fresh? = #t`) 16-block Arena-to-Arena relay (>50 KB saved!).
                (let* ((r-sh (cluster-relay-staging-pd-seq!
                               cs "rel-ok-calm" need p-seq arena-d 16 32768 #t 400 500 10
                               target-node-id: "rel-dec"
                               dedup?: #f
                               require-0ulp?: #t))
                       (dseq2 (cluster-staging-pd-relay-result-decode-seq r-sh)))
                  (check (cluster-staging-pd-relay-result-status r-sh) => 'ok-relayed)
                  (check (cluster-staging-pd-relay-result-blocks-relayed r-sh) => 16)
                  (check (cluster-staging-pd-relay-result-doorbells-rung r-sh) => 1)
                  (check (> (cluster-staging-pd-relay-result-shannon-bytes-saved r-sh) 50000) => #t)
                  (check (cluster-staging-pd-relay-result-all-conserved? r-sh) => #t)
                  (check (emmu-seq? dseq2) => #t)
                  (check (emmu-seq-block-count dseq2) => 16)
                  (emmu-seq-release-all! dseq2)
                  (check (emmu-arena-live-blocks arena-d) => 0))

                ;; (c) Mid-flight UCAN revocation during Decode assembly rolls back ALL 16 slabs & credits!
                (let ((r-rev (cluster-relay-staging-pd-seq!
                               cs "rel-rev" need p-seq arena-d 32 32768 #f 400 500 10
                               target-node-id: "rel-dec" dedup?: #f
                               on-after-assemble:
                               (lambda (_seq) (staging-handshake-revoke-ucan! cp 181 6 #f #f)))))
                  (check (cluster-staging-pd-relay-result-status r-rev) => 'fail-closed-revoked-midflight)
                  (check (cluster-staging-pd-relay-result-decode-seq r-rev) => #f)
                  (check (cluster-staging-pd-relay-result-all-conserved? r-rev) => #t)
                  (check (emmu-arena-live-blocks arena-d) => 0)
                  (check (atomic-fxbox-ref (cluster-worker-inflight-b w-dec) (memory-order acquire)) => 0)
                  (check (stock-4d-equal? (credit-ledger-node-leased ledger "rel-dec") stock-4d-zero) => #t))

                ;; (d) Zero-copy direct-into-arena borrow-fill + fail-closed atomic rollback + O(1) LIFO free-stack reuse.
                (check (emmu-arena-direct-fill-capable? arena-d) => #t)
                (let ((rb-bids (make-s32vector 4 -1)))
                  (check (emmu-slab-alloc-and-fill-batch!
                           arena-d 4 rb-bids 0
                           (lambda (_backing _boff _bpb _bids _off _cnt _zbuf) -1)) => -1)
                  (check (emmu-arena-live-blocks arena-d) => 0)
                  (check (s32vector-ref rb-bids 0) => -1)
                  (check (emmu-slab-alloc-and-fill-batch!
                           arena-d 4 rb-bids 0
                           (lambda (backing boff bpb bids bo cnt _zbuf)
                             (let lp ((i 0))
                               (when (fx< i cnt)
                                 (u8vector-set! backing (fx+ boff (fx* (s32vector-ref bids (fx+ bo i)) bpb)) (fx+ #xA0 i))
                                 (lp (fx+ i 1))))
                             0)) => 0)
                  (check (emmu-arena-live-blocks arena-d) => 4)
                  (let ((chk-u8 (make-u8vector 4096 0)))
                    (check (emmu-slab-read-bytes! arena-d (s32vector-ref rb-bids 2) chk-u8 0 4096) => 0)
                    (check (u8vector-ref chk-u8 0) => #xA2))
                  (check (emmu-slab-release-batch! arena-d rb-bids 4 0) => 4)
                  (check (emmu-arena-live-blocks arena-d) => 0))

                ;; (e) Zero-copy Prefill borrow-encode TX Seqlock fence (0 phantom doorbells on concurrent
                ;;     mutation) + 8-thread topology-sharded slab pool & 3-state `released-b` concurrency.
                (check (emmu-arena-direct-read-capable? arena-p) => #t)
                (let ((pbids (make-s32vector 4 -1))
                      (seen-first 0)
                      (verify-ok-before #f)
                      (verify-ok-after  #t))
                  (check (emmu-seq-borrow-read-blocks!
                           p-seq 0 4 pbids
                           (lambda (backing boff bpb bvec cnt verify-fn)
                             (set! seen-first (u8vector-ref backing (fx+ boff (fx* (s32vector-ref bvec 0) bpb))))
                             (set! verify-ok-before (verify-fn))
                             ;; Simulate concurrent Prefill slab write -> Seqlock verify-fn MUST flip `#f`!
                             (emmu-slab-write-bytes! arena-p (s32vector-ref bvec 0) (make-u8vector 4096 #x60) 0 4096)
                             (set! verify-ok-after (verify-fn))
                             cnt)) => 4)
                  (check seen-first => #x60)
                  (check verify-ok-before => #t)
                  (check verify-ok-after => #f))
                ;; Pre-post Seqlock fence in `batch-direct-tx.ss`: abort with 0 doorbells & 0 leaked TX slots!
                (let* ((sep (staging-ensemble-wire-transport-staging-ep tr))
                       (fep (staging-transport-endpoint-fast-ep sep))
                       (sl4 (vector (make-u8vector 4096 #x11) (make-u8vector 4096 #x22))))
                  (let-values (((db0 wr0 _cf0) (interconnect-ep-read-doorbell-stats fep)))
                    (let ((br-retry (staging-wire-transport-send-encoded-kv-batch!
                                      tr "did:kont:rel-dec" "rel-dec/kv" "seqlock-fence" 1 0 'zero-ulp-exact sl4
                                      0 #f 8 #f #f #f 2 #f -1 (lambda () #f))))
                      (let-values (((db1 wr1 _cf1) (interconnect-ep-read-doorbell-stats fep)))
                        (check (staging-batch-tx-receipt-status br-retry) => 'fail-closed-seqlock-retry)
                        (check db1 => db0)
                        (check wr1 => wr0)
                        (let ((st (staging-transport-stats sep)))
                          (check (cdr (assq 'inflight-tickets st)) => 0)
                          (check (cdr (assq 'inflight-arena-slots st)) => 0))))))
                ;; (f) Single-pass direct-into-ring TX (`0` `tx-scratch-pool` acquires on `sbuf`-backed ring!) +
                ;;     10-QP overflow direct IP-escape (`0` fast doorbells, `0` leaked TX slots/tickets).
                (with-blind-interconnect-port-capability
                  (make-hermetic-blind-interconnect-port-capability)
                  (lambda ()
                    (let* ((tr-sb  (create-staging-ensemble-wire-transport "did:kont:direct-sbuf"))
                           (sep-sb (staging-ensemble-wire-transport-staging-ep tr-sb))
                           (txp0   (cdr (assq 'tx-scratch-pool (staging-wire-transport-stats tr-sb))))
                           (h0     (+ (cdr (assq 'hits txp0)) (cdr (assq 'misses txp0))))
                           (sl8    (make-vector 8 (make-u8vector 2048 #x33)))
                           (br-f   (staging-wire-transport-send-encoded-kv-batch!
                                     tr-sb "did:kont:rel-dec" "rel-dec" "direct-sbuf" 2 0 'calm sl8 0 0 8 #f))
                           (br-q   (staging-wire-transport-send-encoded-kv-batch!
                                     tr-sb "did:kont:rel-dec" "rel-dec" "direct-qp12" 3 0 'calm sl8 0 12 8 #f))
                           (br-sl  (staging-wire-transport-send-encoded-kv-batch!
                                     tr-sb "did:kont:rel-dec" "rel-dec" "direct-seqlock" 4 0 'zero-ulp-exact sl8
                                     0 0 8 #f #f #f 8 #f -1 (lambda () #f)))
                           (txp1   (cdr (assq 'tx-scratch-pool (staging-wire-transport-stats tr-sb))))
                           (h1     (+ (cdr (assq 'hits txp1)) (cdr (assq 'misses txp1))))
                           (st     (staging-transport-stats sep-sb)))
                      (check (staging-batch-tx-receipt-status br-f) => 'ok-chained-fast)
                      (check (staging-batch-tx-receipt-fast-blocks br-f) => 8)
                      (check (staging-batch-tx-receipt-status br-q) => 'ok-ip-escape)
                      (check (staging-batch-tx-receipt-ip-escaped-blocks br-q) => 8)
                      (check (staging-batch-tx-receipt-doorbells-rung br-q) => 0)
                      (check (staging-batch-tx-receipt-status br-sl) => 'fail-closed-seqlock-retry)
                      (check (staging-batch-tx-receipt-doorbells-rung br-sl) => 0)
                      (check (- h1 h0) => 0)
                      (check (cdr (assq 'inflight-tickets st)) => 0)
                      (check (cdr (assq 'inflight-arena-slots st)) => 0)
                      (close-staging-ensemble-wire-transport! tr-sb))))
                ;; (g) Single-workbook fused C11 `mmap` TX: strictly 1 workbook acquire (NOT 2!),
                ;;     `0` Bucket-0 tx-scratch-pool churn (served from workbook `b0-bufs`),
                ;;     10-QP overflow direct IP escape (`0` doorbells), and `0` leaked slots/tickets.
                (let* ((sep   (staging-ensemble-wire-transport-staging-ep tr))
                       (wb0   (staging-batch-workbook-pool-stats))
                       (w0    (+ (cdr (assq 'hits wb0)) (cdr (assq 'misses wb0))))
                       (txp0  (cdr (assq 'tx-scratch-pool (staging-wire-transport-stats tr))))
                       (th0   (+ (cdr (assq 'hits txp0)) (cdr (assq 'misses txp0))))
                       (sl8   (make-vector 8 (make-u8vector 2048 #x44)))
                       (br-m  (staging-wire-transport-send-encoded-kv-batch!
                                tr "did:kont:rel-dec" "rel-dec" "fused-mmap-fast" 5 0 'zero-ulp-exact sl8 0 0 8 #f))
                       (wb1   (staging-batch-workbook-pool-stats))
                       (w1    (+ (cdr (assq 'hits wb1)) (cdr (assq 'misses wb1))))
                       (txp1  (cdr (assq 'tx-scratch-pool (staging-wire-transport-stats tr))))
                       (th1   (+ (cdr (assq 'hits txp1)) (cdr (assq 'misses txp1))))
                       (br-mq (staging-wire-transport-send-encoded-kv-batch!
                                tr "did:kont:rel-dec" "rel-dec" "fused-mmap-qp11" 6 0 'calm sl8 0 11 8 #f))
                       (st    (staging-transport-stats sep)))
                  (check (staging-batch-tx-receipt-status br-m) => 'ok-chained-fast)
                  (check (staging-batch-tx-receipt-fast-blocks br-m) => 8)
                  (check (staging-batch-tx-receipt-doorbells-rung br-m) => 1)
                  (check (- w1 w0) => 1)
                  (check (- th1 th0) => 0)
                  (check (staging-batch-tx-receipt-status br-mq) => 'ok-ip-escape)
                  (check (staging-batch-tx-receipt-ip-escaped-blocks br-mq) => 8)
                  (check (staging-batch-tx-receipt-doorbells-rung br-mq) => 0)
                  (check (cdr (assq 'inflight-tickets st)) => 0)
                  (check (cdr (assq 'inflight-arena-slots st)) => 0))
                ;; (h) 12-thread concurrent same-ring `cluster-relay-staging-pd-seq!` with STRICT `dedup?: #t`
                ;;     (`12 x 16 = 192 > 128` Bucket-0 TX slots): chunked lease-held loopback RX eliminates
                ;;     all cross-thread TX-slot reuse aliasing (`0` spurious `'ok-deduped`, `0` deadlocks, `0` leaks).
                (let* ((sep      (staging-ensemble-wire-transport-staging-ep tr))
                       (cap12    '((host-mb . 4096) (device-mb . 8192) (batch-slots . 32) (kv-pages . 4096)))
                       (_w12     (%register-test-worker! cs "rel-dec-12t" "did:kont:rel-dec-12t" 'decode #t cap12))
                       (_adm12   (%admit-peer! fsess "did:kont:rel-dec-12t" 'local-shm "shm0" 9302 140 7))
                       (arena-p2 (emmu-arena-create 32 2048))
                       (arena-d2 (emmu-arena-create 256 2048))
                       (ok-af    (make-atomic-fxbox 0))
                       (bad-af   (make-atomic-fxbox 0)))
                  (with-cleanup-fast
                    (begin (emmu-arena-destroy! arena-p2) (emmu-arena-destroy! arena-d2))
                    (let* ((srcs16 (make-vector 16 #f))
                           (lens16 (make-s32vector 16 2048))
                           (bids16 (make-s32vector 16 -1)))
                      (let mk16 ((i 0))
                        (when (fx< i 16)
                          (vector-set! srcs16 i (make-u8vector 2048 (fxand (fx+ #x31 i) #xFF)))
                          (mk16 (fx+ i 1))))
                      (check (emmu-slab-alloc-and-write-batch! arena-p2 srcs16 lens16 16 bids16 0) => 0)
                      (let ((pseq16 (emmu-seq-assemble-from-blocks arena-p2 16 bids16 16)))
                        (with-cleanup-fast (emmu-seq-release-all! pseq16)
                          (let ((thrs
                                  (let mk ((tid 0) (acc '()))
                                    (if (fx>= tid 12) acc
                                      (mk (fx+ tid 1)
                                          (cons (thread-start!
                                                  (make-thread
                                                    (lambda ()
                                                      (let lp ((k 0))
                                                        (when (fx< k 6)
                                                          (let ((r (cluster-relay-staging-pd-seq!
                                                                     cs (string-append "rel12-" (number->string tid) "-" (number->string k))
                                                                     need pseq16 arena-d2 0 131072 #t 4000 0 10
                                                                     target-node-id: "rel-dec-12t"
                                                                     dedup?: #t require-0ulp?: #t)))
                                                            (if (and (eq? (cluster-staging-pd-relay-result-status r) 'ok-relayed)
                                                                     (fx= (cluster-staging-pd-relay-result-blocks-relayed r) 16))
                                                              (begin
                                                                (atomic-fxbox-fetch-add! ok-af 1 (memory-order relaxed))
                                                                (emmu-seq-release-all! (cluster-staging-pd-relay-result-decode-seq r)))
                                                              (begin
                                                                (atomic-fxbox-fetch-add! bad-af 1 (memory-order relaxed))
                                                                (when (emmu-seq? (cluster-staging-pd-relay-result-decode-seq r))
                                                                  (emmu-seq-release-all! (cluster-staging-pd-relay-result-decode-seq r))))))
                                                          (lp (fx+ k 1)))))))
                                                acc))))))
                            (for-each thread-join! thrs))
                          (check (atomic-fxbox-ref ok-af (memory-order acquire)) => 72)
                          (check (atomic-fxbox-ref bad-af (memory-order acquire)) => 0)
                          (check (emmu-arena-live-blocks arena-d2) => 0)
                          (check (credit-ledger-all-conserved? ledger) => #t)
                          (let ((st (staging-transport-stats sep)))
                            (check (cdr (assq 'inflight-tickets st)) => 0)
                            (check (cdr (assq 'inflight-arena-slots st)) => 0))
                          ;; (i) Zero-GC `collect-rx-meta?: #f` pooled RX under 12-core SMP + chunk-scoped partial-fail rollback!
                          (let ((ok-zgc (make-atomic-fxbox 0))
                                (bad-zgc (make-atomic-fxbox 0)))
                            (let ((thrs2
                                    (let mk2 ((tid 0) (acc '()))
                                      (if (fx>= tid 12) acc
                                        (mk2 (fx+ tid 1)
                                             (cons (thread-start!
                                                     (make-thread
                                                       (lambda ()
                                                         (let lp ((k 0))
                                                           (when (fx< k 6)
                                                             (let* ((r (cluster-relay-staging-pd-seq!
                                                                         cs (string-append "zgc12-" (number->string tid) "-" (number->string k))
                                                                         need pseq16 arena-d2 0 131072 #t 4000 0 10
                                                                         target-node-id: "rel-dec-12t"
                                                                         dedup?: #t require-0ulp?: #t
                                                                         collect-rx-meta?: #f))
                                                                    (rxr (cluster-staging-pd-relay-result-rx-result r))
                                                                    (rx0 (and (cluster-staging-pd-rx-result? rxr)
                                                                              (cluster-staging-pd-rx-result-rx-receipt rxr)))
                                                                    (sealed? (and (staging-batch-rx-receipt? rx0)
                                                                                  (fx= (s32vector-length (staging-batch-rx-receipt-slab-ids rx0)) 0)))
                                                                    (dseq (cluster-staging-pd-relay-result-decode-seq r)))
                                                               (if (and (eq? (cluster-staging-pd-relay-result-status r) 'ok-relayed)
                                                                        (fx= (cluster-staging-pd-relay-result-blocks-relayed r) 16)
                                                                        sealed? (emmu-seq? dseq) (fx= (emmu-seq-block-count dseq) 16))
                                                                 (let ((chk-buf (make-u8vector 2048 0)))
                                                                   (emmu-slab-read-bytes! arena-d2 (emmu-seq-block-at dseq 15) chk-buf 0 2048)
                                                                   (if (fx= (u8vector-ref chk-buf 0) (fxand (fx+ #x31 15) #xFF))
                                                                     (atomic-fxbox-fetch-add! ok-zgc 1 (memory-order relaxed))
                                                                     (atomic-fxbox-fetch-add! bad-zgc 1 (memory-order relaxed)))
                                                                   (emmu-seq-release-all! dseq))
                                                                 (begin
                                                                   (atomic-fxbox-fetch-add! bad-zgc 1 (memory-order relaxed))
                                                                   (when (emmu-seq? dseq) (emmu-seq-release-all! dseq)))))
                                                             (lp (fx+ k 1)))))))
                                                   acc))))))
                              (for-each thread-join! thrs2))
                            (check (atomic-fxbox-ref ok-zgc (memory-order acquire)) => 72)
                            (check (atomic-fxbox-ref bad-zgc (memory-order acquire)) => 0)
                            (check (emmu-arena-live-blocks arena-d2) => 0)
                            (check (credit-ledger-all-conserved? ledger) => #t))
                          ;; Multi-chunk partial failure (`max-batch-wrs: 8`, Decode arena cap `12 < 16` blocks)
                          ;; using direct pre-constructed `stock-4d` (0 alist->stock-4d alloc!):
                          ;; chunk 0 commits 8 slabs, chunk 1 fails `fail-closed-arena-full` -> chunk-scoped + outer rollback = 0 leaks, 0 double-release!
                          (let ((tiny-d (emmu-arena-create 12 2048))
                                (need-s4d (alist->stock-4d need)))
                            (with-cleanup-fast (emmu-arena-destroy! tiny-d)
                              (let ((rf (cluster-relay-staging-pd-seq!
                                          cs "rel-chunk-rollback-fail" need-s4d pseq16 tiny-d 0 131072 #t 4000 0 10
                                          target-node-id: "rel-dec-12t"
                                          dedup?: #t require-0ulp?: #t max-batch-wrs: 8 collect-rx-meta?: #f)))
                                (check (cluster-staging-pd-relay-result-status rf) => 'fail-closed-arena-full)
                                (check (cluster-staging-pd-relay-result-decode-seq rf) => #f)
                                (check (emmu-arena-live-blocks tiny-d) => 0)
                                (check (credit-ledger-all-conserved? ledger) => #t)
                                (let ((st (staging-transport-stats sep)))
                                  (check (cdr (assq 'inflight-tickets st)) => 0)
                                  (check (cdr (assq 'inflight-arena-slots st)) => 0))))
                            ;; Direct `stock-4d` success check (`0` alist conversion, exact 4D credit conservation).
                            (let ((rok (cluster-relay-staging-pd-seq!
                                         cs "rel-direct-s4d-ok" need-s4d pseq16 arena-d2 0 131072 #t 4000 0 10
                                         target-node-id: "rel-dec-12t"
                                         dedup?: #t require-0ulp?: #t collect-rx-meta?: #f)))
                              (check (cluster-staging-pd-relay-result-status rok) => 'ok-relayed)
                              (check (cluster-staging-pd-relay-result-all-conserved? rok) => #t)
                              (let ((ds (cluster-staging-pd-relay-result-decode-seq rok)))
                                (check (emmu-seq? ds) => #t)
                                (emmu-seq-release-all! ds))
                              (check (emmu-arena-live-blocks arena-d2) => 0))))))))
                ;; 8-thread topology-sharded slab pool + 3-state `released-b` (`0->1` fast vs `0->2->1` fork) stress!
                (let ((sh-arena (emmu-arena-create 256 256)))
                  (with-cleanup-fast
                    (emmu-arena-destroy! sh-arena)
                    (let ((thrs
                            (let mk ((tid 0) (acc '()))
                              (if (fx>= tid 8) acc
                                (mk (fx+ tid 1)
                                    (cons (thread-start!
                                            (make-thread
                                              (lambda ()
                                                (let ((bids (make-s32vector 4 -1)))
                                                  (let lp ((k 0))
                                                    (when (fx< k 50)
                                                      (when (fx= (emmu-slab-alloc-and-fill-batch!
                                                                   sh-arena 4 bids 0
                                                                   (lambda (b bo bpb bv off cnt _z)
                                                                     (let f ((i 0))
                                                                       (when (fx< i cnt)
                                                                         (u8vector-set! b (fx+ bo (fx* (s32vector-ref bv (fx+ off i)) bpb)) (fxand (fx+ tid k i) #xFF))
                                                                         (f (fx+ i 1))))
                                                                     0)) 0)
                                                        (let ((seq (emmu-seq-assemble-from-blocks sh-arena 4 bids 4)))
                                                          (when (emmu-seq? seq)
                                                            (when (fx= (fxand k 3) 0)
                                                              (let ((fk (emmu-seq-fork seq)))
                                                                (when (emmu-seq? fk) (emmu-seq-release-all! fk))))
                                                            (emmu-seq-release-all! seq))))
                                                      (lp (fx+ k 1))))))))
                                          acc))))))
                      (for-each thread-join! thrs))
                    (check (emmu-arena-live-blocks sh-arena) => 0)
                    (check (fx> (emmu-arena-peak-live-blocks sh-arena) 0) => #t)))

                (emmu-seq-release-all! p-seq)
                (emmu-seq-release-all! p-root)
                (check (emmu-arena-live-blocks arena-p) => 0)))))))))
