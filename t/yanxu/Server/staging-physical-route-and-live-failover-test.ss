;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Physical-Physics Hardware Route Enforcement, Audit0ULP-Preserving RoCEv2
;;; Congestion Tightening, & Live 3-Node Encrypted mTLS Cluster Failover Bridge
;;; (`t/yanxu/Server/staging-physical-route-and-live-failover-test.ss`).
;;;
;;; Adversarial & live end-to-end oracle verifying:
;;;   1. Apple TB5 physical ring enforcement: `bridge0` downgrade physically routes
;;;      to `'ip-escape` on the 32 MiB ring (`0` fast-UC frames), cold peer #11 rides
;;;      `'ip-escape`, and Hot-10 promoted peer physically switches to `'fast-uc`
;;;      on both sync & SRFI-226 async paths.
;;;   2. Linux RoCEv2 ECN/PFC closed-loop physics:
;;;        - Level 0: `'active` (5x) rides `'fast-uc`.
;;;        - Level 1 (`'tighten-shannon`): `'active` -> `'calm` (10x, wire bytes halved)
;;;          and `'calm` -> `'ultra-calm` (19x), while `'zero-ulp-exact` (`Audit0ULP`)
;;;          and `'argmax-invariant` stay strictly `1x` (zero silent precision loss!).
;;;        - Level 2 (PFC storm): physically deflects to `'ip-escape` on the ring
;;;          (`staging-tx-receipt-route == 'ip-escape`, `0` UC frames pushed into PFC).
;;;   3. Live 3-Node Ed25519/UCAN mTLS `attach-cluster-staging-failover-bridge!`:
;;;        - Live `"staging-offer-v1"` / `"staging-offer-ack-v1"` mutual auth.
;;;        - Credit-conserved `cluster-dispatch-staging-tree-race!` across live peers.
;;;        - Bucket-3 `Sigma_c` checkpoint + real `ensemble-host-close!` kill of Worker-A:
;;;          atomically marks Worker-A unhealthy, releases 4D credits, revokes Worker-A
;;;          UCAN slot, recovers intact Bucket-3 `Sigma_c` (`memcmp == 0`), broadcasts
;;;          `"staging-revoke-v1"` over live mTLS to surviving Worker-B, and continues
;;;          credit-conserved Tree-Race on Worker-B (`0` leaked credits/slots/slabs).

(import :std/test
        :std/actor
        :std/string/utf8
        :std/time/time
        :std/sync/atomic
        :std/sync/threads
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-ensemble-capability-context-close!
                 host-ensemble-keystore-close!)
        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter
        :tao3k/kontinuum/runtime/concurrency/credit-stock
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/objects
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        :tao3k/kontinuum/server/actor-protocol/pd-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-roofline-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/nm-async-scheduler
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-tree-race
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/tri-backend-controller
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/control-plane-handshake
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/hardware-capability-probe
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-control-actor
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/cluster-staging-bridge)

(export staging-physical-route-and-live-failover-test)

(def %failover-test-pass (string->utf8 "kontinuum-live-failover-bridge-pass"))

(def (%alist-ref al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def (%make-pattern-u8 (n : :fixnum) (seed : :fixnum))
  (let ((u (make-u8vector n 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (u8vector-set! u i (fxand (fx+ seed (fx* i 17)) 255))
        (lp (fx+ i 1))))
    u))

(def (%make-mtls-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %failover-test-pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (%wait-until pred (max-iters : :fixnum := 250))
  (let lp ((i 0))
    (cond
      ((pred) #t)
      ((fx>= i max-iters) #f)
      (else
       (thread-sleep! 0.01)
       (lp (fx+ i 1))))))

(def (%make-test-cluster-state)
  (make-cluster-state
    #f #f #f #f '()
    (make-atomic-fxbox 1)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (%register-cluster-worker! cs nid did role cap-4d (zero-ulp? #t))
  (let ((w (make-cluster-worker
             nid did (Handle did nid)
             (if zero-ulp? "strict-0ulp" "fast-commodity")
             zero-ulp?
             (make-atomic-fxbox 1)
             (make-atomic-fxbox 1)
             (make-atomic-fxbox 0)
             (make-atomic-fxbox 0)
             (make-atomic-fxbox 0)
             (make-atomic-fxbox 0))))
    (cluster-state-workers-set! cs (append (cluster-state-workers-atomic cs) (list w)))
    (cluster-set-worker-role! cs nid role)
    (cluster-set-worker-credit! cs nid (alist->stock-4d cap-4d))
    w))

(def (%run-async-dispatch sched thunk)
  (let ((out-ab (make-atomic-box #f)))
    (staging-nm-scheduler-run-actor!
      sched (lambda () (atomic-box-set! out-ab (thunk) (memory-order release))))
    (staging-nm-scheduler-drain-until-idle! sched #f 64)
    (atomic-box-ref out-ab (memory-order acquire))))

(def staging-physical-route-and-live-failover-test
  (test-suite "Physical Hardware Route Enforcement & Live mTLS Cluster Failover Bridge"

    (test-case "1. Apple TB5 physical ring enforcement: bridge0 downgrade & Hot-10 UC promotion"
      (let* ((tr    (create-staging-ensemble-wire-transport
                      "did:tb5:coord" +interconnect-prov-still-loopback+ #f 10 #f StagingAppleTb5Policy.))
             (coord (create-pd-staging-handoff-coordinator tr))
             (sched (pd-staging-handoff-scheduler coord))
             (ctrl  (create-tri-backend-controller 'apple-tb5 10))
             (slab  (%make-pattern-u8 8192 11)))
        (try
          ;; (a) `bridge0` downgrade MUST physically ride `'ip-escape` on the 32 MiB ring (0 fast-UC frames).
          (let* ((res-b0 (tri-backend-dispatch-pd-kv!
                           ctrl coord "did:peer:b0" "kv" 0 slab
                           39322 #t 2200 500 20 iface-name: "bridge0"))
                 (hres   (tri-backend-dispatch-result-handoff-result res-b0))
                 (rcpt   (pd-staging-handoff-result-wire-receipt hres)))
            (check (tri-backend-dispatch-result-status res-b0) => 'ok-ip-escape)
            (check (tri-backend-dispatch-result-hardware-route res-b0) => 'downgrade-ip-bypass)
            (check (staging-tx-receipt-route rcpt) => 'ip-escape)
            (check (%alist-ref (staging-wire-transport-stats tr) 'ip-deflected-qp 0) => 1)
            (check (%alist-ref (staging-wire-transport-stats tr) 'fast-tx 0) => 0))

          ;; (b) Fill all 10 Hot UC QP slots (`p0..p9`) via sync dispatch -> all ride `'fast-ring`.
          (let lp ((i 0))
            (when (fx< i 10)
              (let* ((pdid (string-append "did:peer:hot-" (number->string i)))
                     (r    (tri-backend-dispatch-pd-kv!
                             ctrl coord pdid "kv" i slab 39322 #t 2200 500 20 iface-name: "rdma_en0"))
                     (rcpt (pd-staging-handoff-result-wire-receipt
                             (tri-backend-dispatch-result-handoff-result r))))
                (check (tri-backend-dispatch-result-hardware-route r) => 'uc-direct)
                (check (staging-tx-receipt-route rcpt) => 'fast-ring))
              (lp (fx+ i 1))))

          ;; (c) 11th peer (`cold-10`) first rides `'ip-escape` physically on the ring (below promotion hysteresis),
          ;; then on its 3rd hit (heat=3 >= min-h(1) + hysteresis(2)) promotes to UC slot 0 and PHYSICALLY
          ;; switches to `'fast-ring` on the SRFI-226 async path!
          (let* ((r1 (tri-backend-dispatch-pd-kv!
                       ctrl coord "did:peer:cold-10" "kv" 10 slab 39322 #t 2200 500 20 iface-name: "rdma_en0"))
                 (r2 (tri-backend-dispatch-pd-kv!
                       ctrl coord "did:peer:cold-10" "kv" 11 slab 39322 #t 2200 500 20 iface-name: "rdma_en0"))
                 (r3 (%run-async-dispatch sched
                       (lambda ()
                         (tri-backend-dispatch-pd-kv-async!
                           ctrl coord "did:peer:cold-10" "kv" 12 slab
                           39322 #t 2200 500 20 iface-name: "rdma_en0")))))
            (check (tri-backend-dispatch-result-hardware-route r1) => 'ip-deflect)
            (check (staging-tx-receipt-route
                     (pd-staging-handoff-result-wire-receipt (tri-backend-dispatch-result-handoff-result r1)))
                   => 'ip-escape)
            (check (tri-backend-dispatch-result-hardware-route r2) => 'ip-deflect)
            (check (staging-tx-receipt-route
                     (pd-staging-handoff-result-wire-receipt (tri-backend-dispatch-result-handoff-result r2)))
                   => 'ip-escape)
            (check (tri-backend-dispatch-result-hardware-route r3) => 'uc-promoted)
            (check (tri-backend-dispatch-result-status r3) => 'ok)
            (check (staging-tx-receipt-route
                     (pd-staging-handoff-result-wire-receipt (tri-backend-dispatch-result-handoff-result r3)))
                   => 'fast-ring))

          ;; Zero leaked scheduler/pool resources.
          (let ((sstats (staging-nm-scheduler-stats sched))
                (tstats (staging-wire-transport-stats tr)))
            (check (%alist-ref sstats 'pinned-carriers -1) => 0)
            (check (%alist-ref sstats 'inflight-tickets -1) => 0)
            (check (%alist-ref tstats 'inflight-arena-slots -1) => 0)
            (check (%alist-ref (%alist-ref tstats 'tx-scratch-pool '()) 'inflight -1) => 0))
          (finally
            (close-pd-staging-handoff-coordinator! coord)))))

    (test-case "2. Linux RoCEv2 ECN/PFC Shannon congestion tightening (Audit0ULP inviolable) & physical IP escape"
      (let* ((tr    (create-staging-ensemble-wire-transport
                      "did:roce:coord" +interconnect-prov-still-loopback+ #f 10 #f StagingLinuxRocev2Policy.))
             (coord (create-pd-staging-handoff-coordinator tr))
             (sched (pd-staging-handoff-scheduler coord))
             (ctrl  (create-tri-backend-controller 'linux-rocev2 10))
             (slab  (%make-pattern-u8 20000 33)))
        (try
          ;; Direct stratum helper checks (Audit0ULP & argmax-invariant inviolable at any congestion level).
          (check (staging-shannon-tighten-stratum 'zero-ulp-exact 0) => 'zero-ulp-exact)
          (check (staging-shannon-tighten-stratum 'zero-ulp-exact 2) => 'zero-ulp-exact)
          (check (staging-shannon-tighten-stratum 'argmax-invariant 2) => 'argmax-invariant)
          (check (staging-shannon-tighten-stratum 'active 0) => 'active)
          (check (staging-shannon-tighten-stratum 'active 1) => 'calm)
          (check (staging-shannon-tighten-stratum 'calm 1) => 'ultra-calm)
          (check (staging-shannon-tighten-stratum 'ultra-calm 1) => 'ultra-calm)

          ;; Level 0 (normal): active (5x -> 4000B), fast-uc.
          (let* ((r0   (tri-backend-dispatch-pd-kv!
                         ctrl coord "did:roce:p0" "kv" 0 slab 39322 #t 2200 500 20))
                 (hr0  (tri-backend-dispatch-result-handoff-result r0))
                 (pl0  (pd-staging-handoff-result-framing-plan hr0))
                 (rc0  (pd-staging-handoff-result-wire-receipt hr0)))
            (check (staging-framing-plan-stratum pl0) => 'active)
            (check (staging-framing-plan-collapse-ratio pl0) => 5)
            (check (staging-framing-plan-effective-payload-bytes pl0) => 4000)
            (check (staging-tx-receipt-route rc0) => 'fast-ring))

          ;; Level 1 (ECN marked -> 'tighten-shannon):
          ;;   - lossy `'active` tightens to `'calm` (10x -> 2000B, strictly halved!) on async path.
          ;;   - lossy `'calm` tightens to `'ultra-calm` (19x -> 1053B).
          ;;   - `'zero-ulp-exact` (`Audit0ULP`, raw-floor=65536) stays strictly `1x` (20000B)!
          (check (roce-record-telemetry! ctrl 45.0 #t 0) => 'tighten-shannon)
          (let* ((r1a (%run-async-dispatch sched
                        (lambda ()
                          (tri-backend-dispatch-pd-kv-async!
                            ctrl coord "did:roce:p0" "kv" 1 slab 39322 #t 2200 500 20))))
                 (pl1a (pd-staging-handoff-result-framing-plan (tri-backend-dispatch-result-handoff-result r1a)))
                 (r1c  (tri-backend-dispatch-pd-kv!
                         ctrl coord "did:roce:p0" "kv" 2 slab 39322 #t 1200 500 20))
                 (pl1c (pd-staging-handoff-result-framing-plan (tri-backend-dispatch-result-handoff-result r1c)))
                 (r1u  (tri-backend-dispatch-pd-kv!
                         ctrl coord "did:roce:p0" "kv" 3 slab 65536 #t 400 500 20))
                 (pl1u (pd-staging-handoff-result-framing-plan (tri-backend-dispatch-result-handoff-result r1u))))
            (check (staging-framing-plan-stratum pl1a) => 'calm)
            (check (staging-framing-plan-collapse-ratio pl1a) => 10)
            (check (staging-framing-plan-effective-payload-bytes pl1a) => 2000)
            (check (staging-framing-plan-stratum pl1c) => 'ultra-calm)
            (check (staging-framing-plan-collapse-ratio pl1c) => 19)
            (check (fx< (staging-framing-plan-effective-payload-bytes pl1c) 2000) => #t)
            ;; Audit0ULP inviolability under ECN congestion!
            (check (staging-framing-plan-stratum pl1u) => 'zero-ulp-exact)
            (check (staging-framing-plan-collapse-ratio pl1u) => 1)
            (check (staging-framing-plan-effective-payload-bytes pl1u) => 20000))

          ;; Level 2 (PFC pause storm -> 'ip-escape-deflect):
          ;; Underlying staging ring MUST physically execute `'ip-escape` (`0` new fast-ring sends).
          (let ((fast-before (%alist-ref (staging-wire-transport-stats tr) 'fast-tx 0))
                (esc-before  (%alist-ref (staging-wire-transport-stats tr) 'ip-deflected-qp 0)))
            (check (roce-record-telemetry! ctrl 120.0 #t 500) => 'ip-escape-deflect)
            (let* ((r2 (%run-async-dispatch sched
                         (lambda ()
                           (tri-backend-dispatch-pd-kv-async!
                             ctrl coord "did:roce:p0" "kv" 4 slab 39322 #t 2200 500 20))))
                   (hr2 (tri-backend-dispatch-result-handoff-result r2))
                   (rc2 (pd-staging-handoff-result-wire-receipt hr2)))
              (check (tri-backend-dispatch-result-status r2) => 'ok-ip-escape)
              (check (tri-backend-dispatch-result-hardware-route r2) => 'ip-escape-deflect)
              (check (staging-tx-receipt-route rc2) => 'ip-escape)
              (check (%alist-ref (staging-wire-transport-stats tr) 'fast-tx 0) => fast-before)
              (check (%alist-ref (staging-wire-transport-stats tr) 'ip-deflected-qp 0) => (fx+ esc-before 1))))
          (finally
            (close-pd-staging-handoff-coordinator! coord)))))

    (test-case "3. Live 3-node encrypted mTLS cluster-staging failover bridge (disconnect -> revoke + Sigma_c + credit release)"
      (let* ((root-ks  (make-memory-keystore %failover-test-pass))
             (root-did (Keystore-generate-key! root-ks))
             (root-cap (open-capability-context ":memory:" root-ks))
             (expire   (fx+ (inexact->exact (floor (time->seconds (current-time)))) 3600)))
        (CapabilityContext-add-root! root-cap root-did)
        (let-values (((ks-c cap-c did-c eh-c) (%make-mtls-host root-cap root-did expire))
                     ((ks-a cap-a did-a eh-a) (%make-mtls-host root-cap root-did expire))
                     ((ks-b cap-b did-b eh-b) (%make-mtls-host root-cap root-did expire)))
          (let* ((tr-c   (create-staging-ensemble-wire-transport
                           did-c +interconnect-prov-still-loopback+ #f 10 eh-c StagingLocalShmPolicy.))
                 (tr-b   (create-staging-ensemble-wire-transport
                           did-b +interconnect-prov-still-loopback+ #f 10 eh-b StagingLocalShmPolicy.))
                 (crd-c  (create-pd-staging-handoff-coordinator
                           tr-c gossip-state: (create-bucket-zero-gossip-state 64 1)
                           epistemic-mesh: (byzantine-mesh-create did-c 3 1 2048)))
                 (crd-b  (create-pd-staging-handoff-coordinator
                           tr-b gossip-state: (create-bucket-zero-gossip-state 64 1)
                           epistemic-mesh: (byzantine-mesh-create did-b 3 1 2048)))
                 (cp-c   (create-staging-control-plane-for-transport tr-c))
                 (cp-b   (create-staging-control-plane-for-transport tr-b))
                 (fs-c   (create-staging-federation-session did-c crd-c cp-c))
                 (fs-b   (create-staging-federation-session did-b crd-b cp-b))
                 (hw-c   (probe-staging-hardware-from-input
                           (make-staging-hardware-probe-input 'linux 'local-shm '() 0 #f 0 'none #f #f 10)))
                 (hw-a   (probe-staging-hardware-from-input
                           (make-staging-hardware-probe-input 'linux 'local-shm '() 0 #f 0 'none #f #f 10)))
                 (hw-b   (probe-staging-hardware-from-input
                           (make-staging-hardware-probe-input 'linux 'local-shm '() 0 #f 0 'none #f #f 10)))
                 (cs     (%make-test-cluster-state))
                 (st-fo-af   (make-atomic-fxbox 0))
                 (cl-tk-af   (make-atomic-fxbox 0))
                 (ca-c   #f)
                 (ca-b   #f)
                 (a-closed? #f)
                 (sigma  (%make-pattern-u8 1200000 91))
                 (slab   (%make-pattern-u8 4096 55))
                 (need   '((host-mb . 4) (device-mb . 8) (batch-slots . 1) (kv-pages . 2)))
                 (cap4d  '((host-mb . 64) (device-mb . 128) (batch-slots . 4) (kv-pages . 16))))
            (try
              (let* ((addr-c (ensemble-host-listen! eh-c (host-transport-string->address "inet4:127.0.0.1:0")))
                     (addr-a (ensemble-host-listen! eh-a (host-transport-string->address "inet4:127.0.0.1:0")))
                     (addr-b (ensemble-host-listen! eh-b (host-transport-string->address "inet4:127.0.0.1:0"))))
                (set! ca-c (spawn-staging-control-actor! eh-c fs-c local-hw-cap: hw-c local-ucan-slot: 1))
                (set! ca-b (spawn-staging-control-actor! eh-b fs-b local-hw-cap: hw-b local-ucan-slot: 2))

                ;; Attach unified cluster + staging disconnect failover bridge on Coordinator.
                (attach-cluster-staging-failover-bridge!
                  cs eh-c ca-c
                  broadcast-revokes?: #t
                  on-staging-failover!: (lambda (_pd _rep)
                                          (atomic-fxbox-fetch-add! st-fo-af 1 (memory-order acquire-release)))
                  on-cluster-takeover!: (lambda (_nid _tk)
                                          (atomic-fxbox-fetch-add! cl-tk-af 1 (memory-order acquire-release))))

                ;; Register Worker-A and Worker-B in `cluster-state`.
                (let ((wa (%register-cluster-worker! cs "worker-a" did-a 'decode cap4d #t))
                      (wb (%register-cluster-worker! cs "worker-b" did-b 'decode cap4d #t)))
                  ;; Connect Coordinator <-> Worker-A and Coordinator <-> Worker-B over live mTLS TCP.
                  (ensemble-host-connect! eh-c did-a (list addr-a))
                  (ensemble-host-connect! eh-c did-b (list addr-b))
                  (ensemble-host-connect! eh-a did-c (list addr-c))
                  (ensemble-host-connect! eh-b did-c (list addr-c))

                  ;; Worker-A & Worker-B publish live mTLS staging offers to Coordinator; Worker-B also admits Worker-A.
                  (ensemble-bootstrap-staging-peer! eh-a (list did-c) did-a hw-a ucan-cap-slot: 7 session-epoch: 2)
                  (ensemble-bootstrap-staging-peer! eh-b (list did-c) did-b hw-b ucan-cap-slot: 8 session-epoch: 2)
                  (federation-admit-peer-offer!
                    fs-b (synthesize-local-staging-offer did-a hw-a ucan-cap-slot: 7 session-epoch: 2))
                  (check (%wait-until
                           (lambda ()
                             (and (federation-peer-authenticated? fs-c did-a)
                                  (federation-peer-authenticated? fs-c did-b)
                                  (federation-peer-authenticated? fs-b did-c))))
                         => #t)

                  ;; Pre-failover credit-conserved Tree-Race succeeds across live authenticated peers.
                  (let ((tr1 (cluster-dispatch-staging-tree-race!
                               cs "req-live-pre" need 0 slab 39322 #t 2200 500 20 max-branches: 2)))
                    (check (cluster-staging-treerace-result-status tr1) => 'ok)
                    (check (cluster-staging-treerace-result-all-conserved? tr1) => #t))

                  ;; Checkpoint intact Bucket-3 `Sigma_c` cut from Worker-A before Worker-A dies.
                  (check (> (federation-checkpoint-peer-sigma! fs-c did-a 777 15 sigma) 0) => #t)

                  ;; Kill Worker-A's live mTLS host -> triggers unified disconnect failover cascade!
                  (set! a-closed? #t)
                  (ensemble-host-close! eh-a)

                  (check (%wait-until
                           (lambda ()
                             (and (fx>= (atomic-fxbox-ref st-fo-af (memory-order acquire)) 1)
                                  (fx>= (atomic-fxbox-ref cl-tk-af (memory-order acquire)) 1)
                                  (not (worker-healthy? wa))
                                  (not (federation-peer-authenticated? fs-c did-a))
                                  (not (federation-peer-authenticated? fs-b did-a)))))
                         => #t)

                  ;; Verify Bucket-3 `Sigma_c` takeover + cluster-wide mTLS `"staging-revoke-v1"` broadcast!
                  (let ((ca-c-snap (staging-control-actor-snapshot ca-c))
                        (ca-b-snap (staging-control-actor-snapshot ca-b))
                        (rec       (staging-transport-recover-sigma-cut
                                     (staging-ensemble-wire-transport-staging-ep tr-c))))
                    (check (%alist-ref ca-c-snap 'disconnect-failovers 0) => 1)
                    (check (fx>= (%alist-ref ca-c-snap 'revokes-broadcast 0) 1) => #t)
                    (check (fx>= (%alist-ref ca-b-snap 'revokes-applied 0) 1) => #t)
                    (check (staging-sigma-recovery-status rec) => 'recovered)
                    (check (equal? (staging-sigma-recovery-payload-u8 rec) sigma) => #t))

                  ;; Post-failover Tree-Race routes cleanly to surviving Worker-B with 100% credit conservation.
                  (let ((tr2 (cluster-dispatch-staging-tree-race!
                               cs "req-live-post" need 1 slab 39322 #t 2200 500 20 max-branches: 2)))
                    (check (cluster-staging-treerace-result-status tr2) => 'ok)
                    (check (cluster-staging-treerace-result-winner-node-id tr2) => "worker-b")
                    (check (cluster-staging-treerace-result-winner-peer-did tr2) => did-b)
                    (check (cluster-staging-treerace-result-credit-acquired-n tr2) => 1)
                    (check (cluster-staging-treerace-result-credit-released-n tr2) => 1)
                    (check (cluster-staging-treerace-result-all-conserved? tr2) => #t)
                    (check (worker-healthy? wb) => #t))))
              (finally
                (when ca-c (stop-staging-control-actor! ca-c))
                (when ca-b (stop-staging-control-actor! ca-b))
                (ensemble-host-close! eh-c)
                (unless a-closed? (ensemble-host-close! eh-a))
                (ensemble-host-close! eh-b)
                (close-pd-staging-handoff-coordinator! crd-c)
                (close-pd-staging-handoff-coordinator! crd-b)
                (host-ensemble-capability-context-close! cap-c)
                (host-ensemble-capability-context-close! cap-a)
                (host-ensemble-capability-context-close! cap-b)
                (host-ensemble-keystore-close! ks-c)
                (host-ensemble-keystore-close! ks-a)
                (host-ensemble-keystore-close! ks-b)
                (host-ensemble-capability-context-close! root-cap)
                (host-ensemble-keystore-close! root-ks)))))))))
