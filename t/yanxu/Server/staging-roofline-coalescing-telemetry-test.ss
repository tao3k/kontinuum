;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Closed-Loop Tests for Roofline-Driven RoCEv2 Doorbell Coalescing,
;;; Post-Law-3 Zero-Phantom MMIO, 128B Still-Telemetry-Sink Observability, and
;;; Cadence Tick Pending-WR Flushing (`48.02`, `48.06`).

(import :std/test
        :std/sync/atomic
        :std/string/utf8
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-ensemble-capability-context-close!
                 host-ensemble-keystore-close!)
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        (only-in :tao3k/kontinuum/std/telemetry/objects
                 still-telemetry-sink?
                 telemetry-sink-slot-index
                 telemetry-sink-read-slot
                 telemetry-sink-snapshot->alist)
        (only-in :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
                 byzantine-mesh-create)
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter
                 dock-blind-interconnect-port-capability!)
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        (only-in :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/objects
                 create-bucket-zero-gossip-state
                 bucket-zero-pack-crdt-frame!)
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-roofline-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/nm-async-scheduler
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/tri-backend-controller
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/control-plane-handshake
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-gossip-cadence)

(export staging-roofline-coalescing-telemetry-test)

(def (%alist-ref al k (d #f))
  (let ((p (assq k al))) (if p (cdr p) d)))

(def (%make-pattern-u8 (n : :fixnum) (seed : :fixnum)) => :u8vector
  (let ((v (make-u8vector n 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (u8vector-set! v i (fxand (fx+ seed (fx* i 31)) #xFF))
        (lp (fx+ i 1))))
    v))

(def (%sink-sum sink tag)
  (let ((idx (telemetry-sink-slot-index sink tag)))
    (if (fx< idx 0)
      -1
      (let-values (((_c sum _mx _l) (telemetry-sink-read-slot sink idx)))
        sum))))

(def (%run-async-sync coord thunk)
  (let ((sched (pd-staging-handoff-scheduler coord))
        (res   (make-atomic-box #f)))
    (staging-nm-scheduler-run-actor! sched
      (lambda () (atomic-box-set! res (thunk) (memory-order release))))
    (staging-nm-scheduler-drain-until-idle! sched #f 64)
    (atomic-box-ref res (memory-order acquire))))

(def (%open-test-ehost)
  (let* ((pass  (string->utf8 "roofline-coalesce-test-pass"))
         (ks    (make-memory-keystore pass))
         (did   (Keystore-generate-key! ks))
         (cap   (open-capability-context ":memory:" ks))
         (ehost (open-ensemble-actor-host did cap)))
    (ensemble-host-listen! ehost (host-transport-string->address "inet4:127.0.0.1:0"))
    (values did ks cap ehost)))

(def staging-roofline-coalescing-telemetry-test
  (test-suite "staging-roofline-coalescing-telemetry"

    ;; 1. Roofline `'coalesce-batch` drives lock-free RoCEv2 chained-WR coalescing,
    ;;    strictly conserves WRs across auto-flush / direct-post flush / PFC congestion escalation.
    (test-case "roce-roofline-coalescing-conservation-and-pfc-zero-stranding"
      (dock-blind-interconnect-port-capability!)
      (let* ((ctrl  (create-tri-backend-controller 'linux-rocev2 10))
             (tr    (open-staging-transport-from-env "did:roce:coal" profile-override: 'linux-rocev2))
             (sink  (make-staging-transport-telemetry-sink))
             (coord (create-pd-staging-handoff-coordinator tr telemetry-sink: sink))
             ;; 4.5 MiB > 4 MiB cache capacity -> `'dram-memory-bound` on `StagingLinuxRocev2Policy.`
             (big-slab   (%make-pattern-u8 4500000 17))
             (small-slab (%make-pattern-u8 4096 23)))
        ;; Default unmeasured RTT falls back to 10.0 us; measured RTT updates lock-free atomic tenths.
        (check (roce-last-rtt-us ctrl) => 10.0)
        (check (roce-enqueue-wr-coalesced! ctrl 0)  => 'reject-invalid-batch)
        (check (roce-enqueue-wr-coalesced! ctrl -3) => 'reject-invalid-batch)
        (check (roce-record-telemetry! ctrl 16.4 #f 0) => 'normal)
        (check (roce-last-rtt-us ctrl) => 16.4)

        ;; 5 consecutive `'coalesce-batch` transfers (3 sync + 2 SRFI-226 async, batch-wrs=1,
        ;; achieved-gb-s=45.0 on 50 GB/s RoCEv2 -> headroom=0.10 < 0.20): buffered with 0 MMIO doorbells!
        (let lp ((i 0))
          (when (fx< i 5)
            (let* ((res (if (fx< i 3)
                          (tri-backend-dispatch-pd-kv!
                            ctrl coord "did:roce:peer0" "decode/kv" i big-slab
                            0 #f 0 0 10 batch-wrs: 1 flops: 1000 achieved-gb-s: 45.0)
                          (%run-async-sync coord
                            (lambda ()
                              (tri-backend-dispatch-pd-kv-async!
                                ctrl coord "did:roce:peer0" "decode/kv" i big-slab
                                0 #f 0 0 10 batch-wrs: 1 flops: 1000 achieved-gb-s: 45.0)))))
                   (hres (tri-backend-dispatch-result-handoff-result res))
                   (roof (pd-staging-handoff-result-roofline-decision hres)))
              (check (tri-backend-dispatch-result-status res) => 'ok)
              (check (staging-roofline-decision-tier roof) => 'dram-memory-bound)
              (check (staging-roofline-decision-dispatch-mode roof) => 'coalesce-batch))
            (lp (fx+ i 1))))
        (let ((s1 (tri-backend-controller-snapshot ctrl)))
          (check (%alist-ref s1 'roce-pending-wrs) => 5)
          (check (%alist-ref s1 'roce-doorbells) => 0)
          (check (%alist-ref s1 'roce-wrs-posted) => 0)
          (check (%alist-ref s1 'roce-coalesced-flushes) => 0)
          (check (%alist-ref s1 'roce-last-rtt-us) => 16.4))
        (check (%sink-sum sink 'staging-roofline-coalesce) => 5)
        (check (%sink-sum sink 'staging-roofline-direct) => 0)

        ;; 1 `'direct-post` transfer (small L2-cache-resident frame) flushes all 5 buffered + 1 = 6 WRs
        ;; in ONE single coalesced MMIO doorbell (`roce-doorbells == 1 < roce-wrs-posted == 6`).
        (let* ((res-d (tri-backend-dispatch-pd-kv!
                        ctrl coord "did:roce:peer0" "decode/kv" 10 small-slab
                        65536 #t 800 500 10 batch-wrs: 1))
               (roof-d (pd-staging-handoff-result-roofline-decision
                         (tri-backend-dispatch-result-handoff-result res-d)))
               (s2 (tri-backend-controller-snapshot ctrl)))
          (check (tri-backend-dispatch-result-status res-d) => 'ok)
          (check (staging-roofline-decision-dispatch-mode roof-d) => 'direct-post)
          (check (%alist-ref s2 'roce-pending-wrs) => 0)
          (check (%alist-ref s2 'roce-doorbells) => 1)
          (check (%alist-ref s2 'roce-wrs-posted) => 6)
          (check (%alist-ref s2 'roce-coalesced-flushes) => 1))
        (check (%sink-sum sink 'staging-roofline-direct) => 1)

        ;; ECN congestion tightens batch cap to 8 -> 7 WRs buffer, 8th triggers auto-flush!
        (check (roce-record-telemetry! ctrl 25.0 #t 0) => 'tighten-shannon)
        (check (roce-effective-batch-cap ctrl) => 8)
        (check (roce-enqueue-wr-coalesced! ctrl 7 force-flush?: #f) => 'coalesced)
        (check (%alist-ref (tri-backend-controller-snapshot ctrl) 'roce-pending-wrs) => 7)
        (check (roce-enqueue-wr-coalesced! ctrl 1 force-flush?: #f) => 'flushed)
        (let ((s3 (tri-backend-controller-snapshot ctrl)))
          (check (%alist-ref s3 'roce-pending-wrs) => 0)
          (check (%alist-ref s3 'roce-doorbells) => 2)
          (check (%alist-ref s3 'roce-wrs-posted) => 14)
          (check (%alist-ref s3 'roce-coalesced-flushes) => 2))

        ;; Zero-stranding on PFC escalation: 3 buffered WRs flush cleanly BEFORE IP escape!
        (check (roce-enqueue-wr-coalesced! ctrl 3 force-flush?: #f) => 'coalesced)
        (check (%alist-ref (tri-backend-controller-snapshot ctrl) 'roce-pending-wrs) => 3)
        (check (roce-record-telemetry! ctrl 18.0 #f 60) => 'ip-escape-deflect)
        (let ((s4 (tri-backend-controller-snapshot ctrl)))
          (check (%alist-ref s4 'roce-congestion-level) => 2)
          (check (%alist-ref s4 'roce-pending-wrs) => 0)
          (check (%alist-ref s4 'roce-doorbells) => 3)
          (check (%alist-ref s4 'roce-wrs-posted) => 17)
          (check (%alist-ref s4 'roce-coalesced-flushes) => 3))
        (close-pd-staging-handoff-coordinator! coord)
        (##gc)))

    ;; 2. Post-Law-3 zero-phantom MMIO doorbell gate + full 16-slot `still-telemetry-sink` parity.
    (test-case "post-law3-zero-phantom-roce-doorbell-and-full-still-telemetry-sink"
      (dock-blind-interconnect-port-capability!)
      (let* ((ctrl  (create-tri-backend-controller 'linux-rocev2 10))
             (tr    (open-staging-transport-from-env "did:roce:law3" profile-override: 'linux-rocev2))
             (gs    (create-bucket-zero-gossip-state 16 1))
             (mesh  (byzantine-mesh-create "did:roce:law3" #xF 3 64))
             (sink  (make-staging-transport-telemetry-sink))
             (coord (create-pd-staging-handoff-coordinator
                      tr gossip-state: gs epistemic-mesh: mesh telemetry-sink: sink))
             (slab  (%make-pattern-u8 20000 41))
             (sigma (%make-pattern-u8 1200000 53)))
        (check (still-telemetry-sink? sink) => #t)
        ;; Invalid batch-wrs=0 fails closed before touching ring or doorbells.
        (let ((r-bad (tri-backend-dispatch-pd-kv!
                       ctrl coord "did:roce:p" "decode/kv" 0 slab 65536 #t 800 500 10 batch-wrs: 0)))
          (check (tri-backend-dispatch-result-status r-bad) => 'fail-closed-hardware)
          (check (tri-backend-dispatch-result-hardware-route r-bad) => 'reject-invalid-batch))

        ;; Law-3 rejected capsules (sync + async) MUST emit ZERO phantom RoCEv2 MMIO doorbells!
        (let ((r-l3a (tri-backend-dispatch-pd-kv!
                       ctrl coord "did:roce:p" "decode/kv" 1 slab 65536 #t 800 500 106 batch-wrs: 16))
              (r-l3b (%run-async-sync coord
                       (lambda ()
                         (tri-backend-dispatch-pd-kv-async!
                           ctrl coord "did:roce:p" "decode/kv" 2 slab 65536 #t 800 500 200 batch-wrs: 8)))))
          (check (tri-backend-dispatch-result-status r-l3a) => 'fail-closed-law3)
          (check (tri-backend-dispatch-result-status r-l3b) => 'fail-closed-law3)
          (let ((snap (tri-backend-controller-snapshot ctrl)))
            (check (%alist-ref snap 'roce-doorbells) => 0)
            (check (%alist-ref snap 'roce-wrs-posted) => 0)
            (check (%alist-ref snap 'roce-pending-wrs) => 0)))
        (check (%sink-sum sink 'staging-law3-rejects) => 2)
        (check (%sink-sum sink 'staging-handoffs-ok) => 0)

        ;; Valid Shannon-5x dispatch + Bucket-3 Sigma_c checkpoint + takeover + Bucket-0 gossip admission.
        (let ((r-ok (tri-backend-dispatch-pd-kv!
                      ctrl coord "did:roce:p" "decode/kv" 3 slab 39322 #t 2200 500 10 batch-wrs: 4)))
          (check (tri-backend-dispatch-result-status r-ok) => 'ok))
        (check (> (pd-staging-checkpoint-sigma! coord 0 1 1 10 sigma) 0) => #t)
        (check (staging-sigma-recovery-status (pd-staging-takeover-peer-sigma! coord 2)) => 'recovered)
        ;; Also verify Bucket-0 gossip admission on the exact same 16-slot sink (slots 0..7 intact!).
        (let ((gframe (make-u8vector 4096 0))
              (bits   (make-u32vector 16 0)))
          (u32vector-set! bits 0 #x0F)
          (bucket-zero-pack-crdt-frame! gframe 0 bits 16 10 0 1 1 10 0 0 0)
          (check (pd-staging-admit-gossip-frame! coord gframe 0 1) => 'admitted))
        (check (%sink-sum sink 'staging-handoffs-ok) => 1)
        (check (%sink-sum sink 'staging-shannon-bytes-saved) => 16000)
        (check (%sink-sum sink 'staging-wire-bytes-sent) => 4000)
        (check (%sink-sum sink 'staging-sigma-checkpoints) => 1)
        (check (%sink-sum sink 'staging-sigma-takeovers) => 1)
        (check (%sink-sum sink 'crdt-sync-joins) => 1)
        (check (pair? (telemetry-sink-snapshot->alist sink)) => #t)
        (close-pd-staging-handoff-coordinator! coord)
        (##gc)))

    ;; 3. Federation pass-through + Cadence tick automatic coalesced RoCEv2 doorbell drain.
    (test-case "federation-roofline-passthrough-and-cadence-tick-coalesce-flush"
      (dock-blind-interconnect-port-capability!)
      (let-values (((did-a ks-a cap-a ehost-a) (%open-test-ehost)))
        (let* ((tr    (open-staging-transport-from-env did-a profile-override: 'linux-rocev2))
               (sink  (make-staging-transport-telemetry-sink))
               (coord (create-pd-staging-handoff-coordinator
                        tr
                        gossip-state: (create-bucket-zero-gossip-state 16 1)
                        epistemic-mesh: (byzantine-mesh-create did-a #xF 3 64)
                        telemetry-sink: sink))
               (cp    (create-staging-control-plane-for-transport tr))
               (ctrl  (staging-control-plane-registry-controller cp))
               (fsess (create-staging-federation-session did-a coord cp 1))
               (cad   (create-staging-federation-cadence-state ehost-a fsess))
               (offer (make-staging-handshake-offer
                        "did:peer:roce-w" 'linux-rocev2 "mlx5_0" 2048 3
                        (make-canonical-staging-bucket-offsets) 1 1 2 'none 0 #f))
               (big   (%make-pattern-u8 4500000 71)))
          (let-values (((adm-st _s) (federation-admit-peer-offer! fsess offer)))
            (check adm-st => 'admitted))
          ;; Dispatch 1 sync + 1 async `'coalesce-batch` transfer via federation session.
          (let ((f1 (federation-authenticated-pd-dispatch!
                      fsess "did:peer:roce-w" "decode/kv" 0 big 0 #f 0 0 10
                      batch-wrs: 1 flops: 1000 latency-us: 15.0 achieved-gb-s: 46.0))
                (f2 (%run-async-sync coord
                      (lambda ()
                        (federation-authenticated-pd-dispatch-async!
                          fsess "did:peer:roce-w" "decode/kv" 1 big 0 #f 0 0 10
                          batch-wrs: 1 flops: 1000 latency-us: 15.0 achieved-gb-s: 46.0)))))
            (check (staging-federation-dispatch-result-status f1) => 'ok)
            (check (staging-federation-dispatch-result-status f2) => 'ok)
            (check (%alist-ref (tri-backend-controller-snapshot ctrl) 'roce-pending-wrs) => 2)
            (check (%alist-ref (tri-backend-controller-snapshot ctrl) 'roce-doorbells) => 0))
          ;; Cadence tick flushes the 2 coalesced WRs in 1 MMIO doorbell!
          (staging-federation-cadence-tick! cad)
          (let ((snap (tri-backend-controller-snapshot ctrl)))
            (check (%alist-ref snap 'roce-pending-wrs) => 0)
            (check (%alist-ref snap 'roce-wrs-posted) => 2)
            (check (%alist-ref snap 'roce-doorbells) => 1)
            (check (%alist-ref snap 'roce-coalesced-flushes) => 1))
          (check (%sink-sum sink 'staging-roofline-coalesce) => 2)
          (close-pd-staging-handoff-coordinator! coord)
          (ensemble-host-close! ehost-a)
          (host-ensemble-capability-context-close! cap-a)
          (host-ensemble-keystore-close! ks-a)
          (##gc))))))
