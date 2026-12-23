;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Production Integration Test Suite:
;;;   1. Live `EnsembleWireTransport` interface implementation over
;;;      `staging-ensemble-wire-transport` (16 peers -> `0..9` fast UC ring,
;;;      `10..15` zero-error IP deflection, raw-slab header framing, `recycle-rx-slab!`,
;;;      disconnect hook, fail-closed rejection).
;;;   2. Live POO C4 `StagingShannonRooflinePolicy.` (`RateDistortionContractMixin.` +
;;;      `RooflineContractMixin.`) across all 4 entropy strata (1x / 5x / 10x / 19x),
;;;      margin-guarded fail-closed snap, Law-3 risk gate, and all 4 hardware backend
;;;      profiles (Local SHM, Apple TB5, Linux RoCEv2, Ascend HIXL) roofline dispatch.
;;;   3. Live 120Hz `vsync-pre-wave-guard` + `staging-vsync-harvest-quantum!` budget
;;;      clamping (safe headroom `>= 5333 us`, tight headroom `< 5333 us` -> `<= 8`,
;;;      closed guard -> `0`).
;;;   4. Live `byzantine-gossip-plane` + `bucket-zero-gossip/plane-bridge` integration:
;;;      live mesh bitset -> Bucket-0 4 KiB `KWAV` frame -> staging TX -> remote plane
;;;      admission -> monotonic CRDT bitwise-OR join + 100% `peer-votes` ignored in
;;;      128B `still`-slab telemetry + Law-3 (`risk=106`) Fail-Closed 0-byte Plane A
;;;      isolation + coupled `revoke-server-byzantine-gossip-epoch!` rejecting stale
;;;      Bucket-0 frames immediately.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
        :tao3k/kontinuum/runtime/substrate-bridge/blind-interconnect-adapter
        :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
        :tao3k/kontinuum/runtime/concurrency/features/oneshot-io-ticket/objects
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/vsync-guard
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/objects
        :tao3k/kontinuum/server/epistemic-plane/features/bucket-zero-gossip/plane-bridge
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-roofline-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter)

(export staging-ensemble-gossip-vsync-test)

(def (alist-ref/0 al k)
  (let ((p (assq k al))) (if p (cdr p) 0)))

(def staging-ensemble-gossip-vsync-test
  (test-suite "Live EnsembleWireTransport, Shannon-Roofline, VSync & Bucket-0 Gossip Plane"

    (test-case "1. Live EnsembleWireTransport interface over 32 MiB Staging Ring (10-QP + recycle + hooks)"
      (dock-blind-interconnect-port-capability!)
      (let* ((tr (create-staging-ensemble-wire-transport
                   "did:key:node-alpha"
                   +interconnect-prov-still-loopback+ #f +interconnect-max-uc-qps+ #f
                   StagingAppleTb5Policy.))
             (tx (EnsembleWireTransport tr))
             (disconnected '())
             (slab64 (make-u8vector 65536 #x5A))
             (small-slab (make-u8vector 128 #x3C)))
        (check (EnsembleWireTransport? tx) => #t)
        (check (EnsembleWireTransport-did tx) => "did:key:node-alpha")
        (check (EnsembleWireTransport-actor-host tx) => #f)
        (check (EnsembleWireTransport-listen! tx "inet4:127.0.0.1:9443") => "inet4:127.0.0.1:9443")
        (check (EnsembleWireTransport-listen-data! tx "inet4:127.0.0.1:9444" 4)
               => '("inet4:127.0.0.1:9444"))
        (EnsembleWireTransport-set-disconnect-hook! tx
          (lambda (pid) (set! disconnected (cons pid disconnected))))
        ;; Connect 16 distinct peers: 0..9 ride fast UC ring, 10..15 deflect zero-error to IP escape.
        (let lp ((i 0))
          (when (fx< i 16)
            (let ((pid (string-append "did:key:peer-" (number->string i))))
              (check (EnsembleWireTransport-connect! tx pid (list (string-append "inet4:10.0.0." (number->string (fx+ i 1))))) => i)
              (check (EnsembleWireTransport-connect-data! tx pid '()) => i)
              (check (staging-wire-transport-peer-slot tr pid) => i)
              (EnsembleWireTransport-send-raw-slab! tx pid "kontinuum-engine" "kv-slab" 7 i small-slab)
              (let ((rcpt (staging-wire-transport-last-receipt tr)))
                (check (staging-tx-receipt? rcpt) => #t)
                (if (fx< i 10)
                  (begin
                    (check (staging-tx-receipt-status rcpt) => 'ok-fast)
                    (check (staging-tx-receipt-route rcpt) => 'fast-ring))
                  (begin
                    (check (staging-tx-receipt-status rcpt) => 'ok-ip-deflected)
                    (check (staging-tx-receipt-route rcpt) => 'ip-escape)))))
            (lp (fx+ i 1))))
        ;; Verify exact wire framing landed in the real C11 `mmap` 32 MiB staging arena
        ;; (16B prefix + distinct FNV32 tag hash for equal-length 7B tags + exact payload bytes)
        ;; AND oversize >64 KiB Bucket-2 raw-slab send (`70000 B` -> Bucket 2) + 0 leaked TX slabs.
        (let* ((fep  (staging-transport-endpoint-fast-ep
                       (staging-ensemble-wire-transport-staging-ep tr)))
               (fbuf (make-u8vector 64 0))
               (r1   (staging-wire-transport-send-raw-slab-receipt!
                       tr "did:key:peer-0" "kontinuum-engine" "kv-slab" 7 0 small-slab))
               (p1   (fx+ (staging-tx-receipt-arena-offset r1) +staging-envelope-bytes+))
               (_rd1 (interconnect-ep-read-slice! fep p1 fbuf 0 32))
               (tag-h1 (list (u8vector-ref fbuf 8) (u8vector-ref fbuf 9)
                             (u8vector-ref fbuf 10) (u8vector-ref fbuf 11)))
               (big-slab (make-u8vector 70000 #x4B)))
          (check (u8vector-ref fbuf 0) => 7) ; stream-id = 7 written into arena payload prefix
          (check (u8vector-ref fbuf 16) => (u8vector-ref small-slab 0))
          (check (u8vector-ref fbuf 31) => (u8vector-ref small-slab 15))
          (let* ((r2 (staging-wire-transport-send-raw-slab-receipt!
                       tr "did:key:peer-0" "kontinuum-engine" "kv-alt1" 7 0 small-slab))
                 (p2 (fx+ (staging-tx-receipt-arena-offset r2) +staging-envelope-bytes+))
                 (_rd2 (interconnect-ep-read-slice! fep p2 fbuf 0 32))
                 (tag-h2 (list (u8vector-ref fbuf 8) (u8vector-ref fbuf 9)
                               (u8vector-ref fbuf 10) (u8vector-ref fbuf 11))))
            (check (not (equal? tag-h1 tag-h2)) => #t))
          (EnsembleWireTransport-send-raw-slab! tx "did:key:peer-0" "kontinuum-engine" "kv-b2" 9 3 big-slab)
          (let ((r-b2 (staging-wire-transport-last-receipt tr)))
            (check (staging-tx-receipt-status r-b2) => 'ok-fast)
            (check (staging-tx-receipt-bucket-class r-b2) => 2)))
        ;; Recycle 64 KiB RX slab into zero-GC pool.
        (check (EnsembleWireTransport-recycle-rx-slab! tx slab64) => #t)
        ;; Verify stats & disconnect hook.
        (let ((st (staging-wire-transport-stats tr)))
          (check (alist-ref/0 st 'assigned-peers) => 16)
          (check (alist-ref/0 st 'raw-slabs-sent) => 19)
          (check (alist-ref/0 st 'rx-slabs-recycled) => 1)
          (check (alist-ref/0 st 'fast-tx) => 13)
          (check (alist-ref/0 st 'ip-deflected-qp) => 6)
          (check (alist-ref/0 st 'inflight-tickets) => 0)
          (check (alist-ref/0 st 'inflight-arena-slots) => 0))
        (EnsembleWireTransport-disconnect-peer! tx "did:key:peer-15")
        (check disconnected => '("did:key:peer-15"))
        (check (alist-ref/0 (staging-wire-transport-stats tr) 'assigned-peers) => 15)
        ;; Shannon-guided send: ultra-calm collapses 19x, Law-3 > 105 fails closed.
        (let* ((big (make-u8vector 20000 #x7E))
               (r-ok (staging-wire-transport-send-shannon-capsule!
                       tr "did:key:peer-0" +staging-kind-pd-capsule+ 1
                       32768 #t 400 500 42 big 20000))
               (r-bad (staging-wire-transport-send-shannon-capsule!
                        tr "did:key:peer-0" +staging-kind-pd-capsule+ 1
                        32768 #t 400 500 106 big 20000)))
          (check (staging-tx-receipt-status r-ok) => 'ok-fast)
          (check (staging-tx-receipt-bucket-class r-ok) => 0) ; ceil(20000/19)=1053 B -> Bucket 0 (4 KiB)
          (check (staging-tx-receipt-status r-bad) => 'fail-closed-law3)
          (check (staging-tx-receipt-route r-bad) => 'rejected))
        (close-staging-ensemble-wire-transport! tr)
        (##gc)))

    (test-case "2. POO C4 StagingShannonRooflinePolicy across 4 strata & 4 hardware backends"
      ;; Zero-ULP-exact (65536) -> lossless 1x regardless of low entropy.
      (let ((p-exact (staging-shannon-select-plan StagingAppleTb5Policy. 65536 #t 200 600 100000 10)))
        (check (staging-framing-plan-stratum p-exact) => 'zero-ulp-exact)
        (check (staging-framing-plan-collapse-ratio p-exact) => 1)
        (check (staging-framing-plan-effective-payload-bytes p-exact) => 100000)
        (check (staging-framing-plan-bucket-class p-exact) => 2)
        (check (staging-framing-plan-admitted-by-law3? p-exact) => #t))
      ;; Ultra-calm (h=400, margin=500) -> 19x collapse (100000 -> 5264 B -> Bucket 1 64 KiB!).
      (let ((p-uc (staging-shannon-select-plan StagingAppleTb5Policy. 32768 #t 400 500 100000 10)))
        (check (staging-framing-plan-stratum p-uc) => 'ultra-calm)
        (check (staging-framing-plan-collapse-ratio p-uc) => 19)
        (check (staging-framing-plan-effective-payload-bytes p-uc) => 5264)
        (check (staging-framing-plan-bucket-class p-uc) => 1)
        (check (staging-framing-plan-admitted-by-law3? p-uc) => #t))
      ;; Calm (h=1200, margin=500) -> 10x collapse (100000 -> 10000 B -> Bucket 1).
      (let ((p-calm (staging-shannon-select-plan StagingLinuxRocev2Policy. 32768 #t 1200 500 100000 105)))
        (check (staging-framing-plan-stratum p-calm) => 'calm)
        (check (staging-framing-plan-collapse-ratio p-calm) => 10)
        (check (staging-framing-plan-effective-payload-bytes p-calm) => 10000)
        (check (staging-framing-plan-bucket-class p-calm) => 1)
        (check (staging-framing-plan-admitted-by-law3? p-calm) => #t))
      ;; Margin-guarded fail-closed snap: narrow margin=100 (< 250) snaps to 'active (5x) even if h=200!
      (let ((p-snap (staging-shannon-select-plan StagingAscendHixlPolicy. 32768 #t 200 100 100000 10)))
        (check (staging-framing-plan-stratum p-snap) => 'active)
        (check (staging-framing-plan-collapse-ratio p-snap) => 5)
        (check (staging-framing-plan-effective-payload-bytes p-snap) => 20000)
        (check (staging-framing-plan-admitted-by-law3? p-snap) => #t))
      ;; Law-3 risk=106 -> admitted-by-law3? = #f.
      (let ((p-rej (staging-shannon-select-plan StagingLocalShmPolicy. 32768 #t 400 500 4000 106)))
        (check (staging-framing-plan-admitted-by-law3? p-rej) => #f))
      ;; Hardware roofline evaluation:
      ;; Apple TB5 (10 GB/s peak): at 9.2 GB/s achieved -> dram-memory-bound, headroom 0.08 < 0.20 -> 'coalesce-batch.
      (let ((d-tb5 (staging-roofline-evaluate StagingAppleTb5Policy. 1000 4096 10.0 9.2)))
        (check (staging-roofline-decision-tier d-tb5) => 'dram-memory-bound)
        (check (staging-roofline-decision-dispatch-mode d-tb5) => 'coalesce-batch))
      ;; Ascend HIXL (200 GB/s peak): at 40 GB/s achieved -> dram-memory-bound, headroom 0.80 >= 0.20 -> 'direct-post.
      (let ((d-asc (staging-roofline-evaluate StagingAscendHixlPolicy. 1000 4096 10.0 40.0)))
        (check (staging-roofline-decision-tier d-asc) => 'dram-memory-bound)
        (check (staging-roofline-decision-dispatch-mode d-asc) => 'direct-post))
      ;; Compute-ridge: high AI (> ridge point) -> 'direct-post.
      (let ((d-cmp (staging-roofline-evaluate StagingLocalShmPolicy. 100000000 4096 10.0 5.0)))
        (check (staging-roofline-decision-tier d-cmp) => 'compute-ridge)
        (check (staging-roofline-decision-dispatch-mode d-cmp) => 'direct-post)))

    (test-case "3. 120Hz VSync Guard + Staging Harvest Quantum Budget Clamping"
      (dock-blind-interconnect-port-capability!)
      (let* ((g  (vsync-pre-wave-guard-create))
             (ep (create-staging-transport-endpoint +interconnect-prov-still-loopback+ #f +interconnect-max-uc-qps+)))
        ;; Default fresh guard has ui-headroom >= 5333 us -> allows up to 32.
        (check (fx>= (vsync-pre-wave-ui-headroom-us g) +staging-vsync-safe-headroom-us+) => #t)
        (check (staging-vsync-effective-harvest-budget g 32) => 32)
        (check (staging-vsync-effective-harvest-budget g 64) => 32)
        (check (staging-vsync-effective-harvest-budget #f 20) => 20)
        ;; Simulate tight headroom (< 5333 us) via atomic headroom box -> clamped to <= 8!
        (atomic-fxbox-set! (vsync-pre-wave-guard-ui-headroom-b g) 4200 (memory-order release))
        (check (staging-vsync-effective-harvest-budget g 32) => 8)
        (check (staging-vsync-effective-harvest-budget g 4) => 4)
        ;; Enqueue 12 fast-ring completions and harvest under tight headroom -> drains exactly 8!
        (let ((fep (staging-transport-endpoint-fast-ep ep))
              (tb  (staging-transport-endpoint-ticket-bank ep)))
          (let lp ((i 0))
            (when (fx< i 12)
              (let ((tkt (oneshot-ticket-acquire! tb)))
                (interconnect-ep-post-doorbell! fep 0 0 #x0100000 4096 tkt))
              (lp (fx+ i 1))))
          (check (staging-vsync-harvest-quantum! ep g 32) => 8)
          ;; Restore healthy headroom -> drains remaining 4!
          (atomic-fxbox-set! (vsync-pre-wave-guard-ui-headroom-b g) 6000 (memory-order release))
          (check (staging-vsync-harvest-quantum! ep g 32) => 4))
        ;; Closed VSync guard -> strictly 0 work!
        (check (vsync-pre-wave-close! g) => #t)
        (check (staging-vsync-effective-harvest-budget g 32) => 0)
        (check (staging-vsync-harvest-quantum! ep g 32) => 0)
        (close-staging-transport-endpoint! ep)
        (##gc)))

    (test-case "4. Live Byzantine Epistemic Mesh + Bucket-0 Plane Bridge + Coupled Revocation"
      (let* ((src-mesh (byzantine-mesh-create "node-src-b0" #b0111 3 256))
             (dst-mesh (byzantine-mesh-create "node-dst-b0" #b0111 3 256))
             (st       (create-bucket-zero-gossip-state (byzantine-epistemic-mesh-word-count dst-mesh) 3))
             (sink     (make-still-telemetry-sink
                         8
                         '(admit-ok admit-rejected tier-c-l0 tier-c-tie
                           peer-votes-ignored dos-clamps crdt-sync-joins revocations)))
             (src-bs   (:- (byzantine-epistemic-mesh-bitset-u32 src-mesh) :u32vector))
             (dst-bs   (:- (byzantine-epistemic-mesh-bitset-u32 dst-mesh) :u32vector))
             (frame-ok    (make-u8vector 4096 0))
             (frame-law3  (make-u8vector 4096 0))
             (frame-stale (make-u8vector 4096 0))
             (read-slot (lambda (idx)
                          (let-values (((_c sum _mx _l) (telemetry-sink-read-slot sink idx)))
                            sum))))
        ;; Seed live source mesh CRDT bits in words 0 and 1.
        (u32vector-set! src-bs 0 #xA5A50001)
        (u32vector-set! src-bs 1 #x00FF00F0)
        ;; Pack live source mesh bitset into Bucket-0 4 KiB KWAV frame with Sybil peer-votes=9999!
        (let ((plen (bucket-zero-pack-mesh-bitset-frame!
                      frame-ok 0 src-mesh 2 1 5001 30 3 9999)))
          (check (fx> plen +b0-gossip-hdr-bytes+) => #t))
        ;; Admit into live destination mesh + 128B still-slab telemetry sink!
        (check (bucket-zero-admit-mesh-bitset-frame! st frame-ok 0 dst-mesh sink 3) => 'admitted)
        (check (u32vector-ref (bucket-zero-gossip-state-bitset-u32 st) 0) => #xA5A50001)
        (check (u32vector-ref dst-bs 0) => #xA5A50001)
        (check (u32vector-ref dst-bs 1) => #x00FF00F0)
        (check (read-slot 6) => 1)  ; crdt-sync-joins
        (check (read-slot 4) => 1)  ; peer-votes-ignored
        ;; Law-3 violation (risk=106) -> Fail-Closed, 0 bytes touched in Plane A OR dst-mesh!
        (u32vector-set! src-bs 2 #xDEADBEEF)
        (bucket-zero-pack-mesh-bitset-frame! frame-law3 0 src-mesh 2 1 5002 106 3 0)
        (check (bucket-zero-admit-mesh-bitset-frame! st frame-law3 0 dst-mesh sink 3) => 'law3-risk-exceeded)
        (check (u32vector-ref (bucket-zero-gossip-state-bitset-u32 st) 2) => 0)
        (check (u32vector-ref dst-bs 2) => 0)
        (check (read-slot 1) => 1)  ; admit-rejected
        ;; Coupled epoch revocation: pack a frame at epoch 3, then revoke dst-mesh to epoch 4!
        (bucket-zero-pack-mesh-bitset-frame! frame-stale 0 src-mesh 2 1 5003 15 3 0)
        (let ((new-ep (byzantine-mesh-revoke-epoch! dst-mesh)))
          (check (fx>= new-ep 4) => #t)
          ;; Bucket-0 bridge automatically syncs dst-mesh's new revocation epoch and rejects epoch-3 frame!
          (check (bucket-zero-admit-mesh-bitset-frame! st frame-stale 0 dst-mesh sink 0) => 'revoked-epoch)
          (check (u32vector-ref dst-bs 2) => 0)
          (check (read-slot 1) => 2)
          ;; Regression attempt on epoch advance is strictly ignored (monotonic).
          (check (fx>= (bucket-zero-advance-revocation-epoch! st 1) new-ep) => #t)
          (let ((bsnap (bucket-zero-mesh-bridge-snapshot st dst-mesh)))
            (check (alist-ref/0 bsnap 'mesh-revocation-epoch) => new-ep)
            (check (alist-ref/0 bsnap 'revocation-epoch) => new-ep)
            (check (fx> (alist-ref/0 bsnap 'mesh-bitset-popcount) 0) => #t)
            (check (alist-ref/0 bsnap 'rejected-law3) => 1)
            (check (alist-ref/0 bsnap 'rejected-bad) => 1)))
        ;; Standalone bridge mode (`target-mesh-opt = #f`): explicit `min-epoch = 10` advances
        ;; revocation fence and rejects epoch-3 frames Fail-Closed.
        (let ((st-alone (create-bucket-zero-gossip-state 8 1)))
          (check (bucket-zero-admit-mesh-bitset-frame! st-alone frame-stale 0 #f #f 10) => 'revoked-epoch)
          (check (alist-ref/0 (bucket-zero-gossip-stats st-alone) 'revocation-epoch) => 10))))))

(displayln "STAGING_ENSEMBLE_GOSSIP_VSYNC_TESTS_DEFINED")
