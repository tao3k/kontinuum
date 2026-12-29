;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True Multi-Core N:M SMP Concurrency & Performance Verification Suite
;;; (`t/yanxu/Server/staging-nm-multicore-concurrency-test.ss`):
;;;   1. Lock-free Vyukov MPMC interconnect ring + 16-lane oneshot-io-ticket bank
;;;      under 8-thread concurrent burst (`640` SQEs > 2.5x ring capacity):
;;;      0 lost completions, 0 duplicate completions, ABA stale-epoch rejection,
;;;      and 0 leaked tickets (`inflight == 0`).
;;;   2. Lock-free Bucket-0/1/2 occupancy bitmap leasing & Bucket-3 Ping-Pong
;;;      single-writer CAS guard (enforcing Lean 4 Refutation #2: 0 in-flight DMA
;;;      slot aliasing across Bucket 2's 3 TX slots).
;;;   3. End-to-end 8-thread concurrent `staging-transport-send-capsule!` across
;;;      Buckets 0, 1, 2 + 10-QP IP deflection + 12.5% UC silent-drop escape,
;;;      with live hardware-boundary `fault-hook` verifying `KWAV` magic, FNV-1a-64,
;;;      and per-thread signature bytes DURING in-flight harvest (0 torn frames,
;;;      0 leaked tickets, 0 leaked arena TX slots).
;;;   4. Linearizable lock-free CAS RX deduplication under 8-thread duplicate race:
;;;      strictly 1 admitted + 7 `duplicate-deduped` per frame, exact Plane A bytes.
;;;   5. 8-thread concurrent `EnsembleWireTransport-send-raw-slab!` +
;;;      `pd-staging-dispatch-kv-handoff!` (with Bucket-0 CRDT gossip piggyback),
;;;      cold-path peer-slot uniqueness race (0 wasted QP slots), and 4-thread
;;;      concurrent Bucket-3 `Sigma_c` Ping-Pong publish + `memcmp == 0` recovery.

(import :std/test
        :std/sync/atomic
        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
        :tao3k/kontinuum/runtime/concurrency/features/oneshot-io-ticket/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-channel-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff)

(export staging-nm-multicore-concurrency-test)

(def (alist-ref/0 al k)
  (let ((p (assq k al))) (if p (cdr p) 0)))

(def (make-signed-u8 len sig-byte)
  (let ((v (make-u8vector len sig-byte)))
    (when (fx>= len 4)
      (u8vector-set! v 0 sig-byte)
      (u8vector-set! v (fx- len 1) sig-byte))
    v))

(def (u8-all-eq? v expected-byte)
  (let ((n (u8vector-length v)))
    (let lp ((i 0))
      (cond
        ((fx>= i n) #t)
        ((fx= (u8vector-ref v i) expected-byte) (lp (fx+ i 1)))
        (else #f)))))

(def staging-nm-multicore-concurrency-test
  (test-suite "True Multi-Core N:M SMP Staging Ring Concurrency & Non-Interference"

    (test-case "1. Lock-free Vyukov MPMC ring + 16-lane oneshot ticket bank under 8-thread burst"
      (dock-blind-interconnect-port-capability!)
      (let* ((fep     (interconnect-open-endpoint! +interconnect-prov-still-loopback+ #f 64))
             (bank    (create-oneshot-io-ticket-bank 256))
             (ok-af   (make-atomic-fxbox 0))
             (err-af  (make-atomic-fxbox 0))
             (n-thr   8)
             (per-thr 80))
        ;; Verify live `oneshot-ticket-inflight-count` while armed (> 0) and after release (0).
        (let* ((ta (oneshot-ticket-acquire! bank))
               (tb (oneshot-ticket-acquire! bank)))
          (check (oneshot-ticket-inflight-count bank) => 2)
          (oneshot-ticket-release! bank ta)
          (oneshot-ticket-release! bank tb)
          (check (oneshot-ticket-inflight-count bank) => 0))
        (let ((threads
                (let mk ((tid 0) (acc '()))
                  (if (fx>= tid n-thr)
                    acc
                    (mk (fx+ tid 1)
                        (cons
                          (spawn
                            (lambda ()
                              (let lp ((i 0))
                                (when (fx< i per-thr)
                                  (let ((tkt (let acq ()
                                               (let ((t (oneshot-ticket-acquire! bank)))
                                                 (if (fx>= t 0) t (begin (thread-yield!) (acq)))))))
                                    (let post ()
                                      (let ((rc (interconnect-ep-post-doorbell!
                                                  fep 0 (fxmodulo tid 10)
                                                  (staging-bucket-tx-offset 0 (fxand (fx+ (fx* tid 16) i) 127))
                                                  4096 tkt)))
                                        (unless (fx= rc +interconnect-status-ok+)
                                          (oneshot-ticket-harvest-batch!
                                            bank
                                            (lambda (lim tkts sts) (interconnect-ep-harvest! fep lim tkts sts))
                                            32)
                                          (thread-yield!)
                                          (post))))
                                    (let wait ((s 0))
                                      (let ((c1 (oneshot-ticket-consume-status! bank tkt)))
                                        (cond
                                          ((fx= c1 +interconnect-status-ok+)
                                           ;; Verify ABA rejection on already-consumed ticket!
                                           (when (eq? (oneshot-ticket-complete! bank tkt 0) 'stale-epoch)
                                             (atomic-fxbox-fetch-add! ok-af 1 (memory-order relaxed))))
                                          ((fx>= s 4096)
                                           (oneshot-ticket-release! bank tkt)
                                           (atomic-fxbox-fetch-add! err-af 1 (memory-order relaxed)))
                                          (else
                                           (oneshot-ticket-harvest-batch!
                                             bank
                                             (lambda (lim tkts sts) (interconnect-ep-harvest! fep lim tkts sts))
                                             32)
                                           (thread-yield!)
                                           (wait (fx+ s 1)))))))
                                  (lp (fx+ i 1))))))
                          acc))))))
          (for-each thread-join! threads))
        (check (atomic-fxbox-ref ok-af (memory-order acquire)) => (fx* n-thr per-thr))
        (check (atomic-fxbox-ref err-af (memory-order acquire)) => 0)
        (check (oneshot-ticket-inflight-count bank) => 0)
        ;; Prove zero-GC pre-allocated harvest lanes were actually claimed (> 0 hits)!
        (check (fx> (alist-ref/0 (oneshot-ticket-bank-stats bank) 'harvest-lane-hits) 0) => #t)
        (interconnect-ep-close! fep)
        (##gc)))

    (test-case "2. Lock-free Bucket-0/1/2 bitmap leasing & Bucket-3 single-writer CAS guard"
      (dock-blind-interconnect-port-capability!)
      (let ((g (create-staging-arena-geometry)))
        ;; Verify arena offset bounds (`>= +staging-b0-base+`) and live Bucket-0/1 bitmap leasing.
        (check (staging-offset-valid? 0 +staging-b0-base+) => #t)
        (check (staging-offset-valid? 0 0) => #f)
        (let* ((b0-a (staging-arena-acquire-tx-offset! g 0))
               (b0-b (staging-arena-acquire-tx-offset! g 0))
               (b1-a (staging-arena-acquire-tx-offset! g 1))
               (b1-b (staging-arena-acquire-tx-offset! g 1)))
          (check (and (fx>= b0-a +staging-b0-base+) (fx>= b0-b +staging-b0-base+) (not (fx= b0-a b0-b))) => #t)
          (check (and (fx>= b1-a +staging-b1-base+) (fx>= b1-b +staging-b1-base+) (not (fx= b1-a b1-b))) => #t)
          (check (staging-arena-inflight-count g 0) => 2)
          (check (staging-arena-inflight-count g 1) => 2)
          (check (staging-arena-release-tx-offset! g 0 b0-a) => #t)
          (check (staging-arena-release-tx-offset! g 0 b0-b) => #t)
          (check (staging-arena-release-tx-offset! g 1 b1-a) => #t)
          (check (staging-arena-release-tx-offset! g 1 b1-b) => #t)
          (check (staging-arena-inflight-count g 0) => 0)
          (check (staging-arena-inflight-count g 1) => 0))
        ;; Verify Ascend P2P 512 B hardware frame-size & alignment invariant on blind interconnect adapter.
        (let ((aep (interconnect-open-endpoint! +interconnect-prov-ascend-p2p+ #f 10)))
          (check (interconnect-ep-post-doorbell! aep 0 0 +staging-b0-base+ 4096 1) => +interconnect-status-ok+)
          (check (interconnect-ep-post-doorbell! aep 0 0 +staging-b0-base+ 256 2) => +interconnect-status-integrity+)
          (check (interconnect-ep-post-doorbell! aep 0 0 (fx+ +staging-b0-base+ 64) 4096 3) => +interconnect-status-integrity+)
          (interconnect-ep-close! aep))
        ;; Bucket 2 has strictly 3 TX slots: 4th concurrent acquire MUST fail (-1) instead of aliasing!
        (let* ((o0 (staging-arena-acquire-tx-offset! g 2))
               (o1 (staging-arena-acquire-tx-offset! g 2))
               (o2 (staging-arena-acquire-tx-offset! g 2))
               (o3 (staging-arena-acquire-tx-offset! g 2)))
          (check (and (fx>= o0 0) (fx>= o1 0) (fx>= o2 0)) => #t)
          (check (not (fx= o0 o1)) => #t)
          (check (not (fx= o1 o2)) => #t)
          (check (not (fx= o0 o2)) => #t)
          (check o3 => -1)
          (check (staging-arena-inflight-count g 2) => 3)
          ;; Release middle slot -> immediately reusable without touching live slots o0/o2.
          (check (staging-arena-release-tx-offset! g 2 o1) => #t)
          (check (staging-arena-release-tx-offset! g 2 o1) => #f) ; double-release rejected
          (check (staging-arena-inflight-count g 2) => 2)
          (check (staging-arena-acquire-tx-offset! g 2) => o1)
          (check (staging-arena-release-tx-offset! g 2 o0) => #t)
          (check (staging-arena-release-tx-offset! g 2 o1) => #t)
          (check (staging-arena-release-tx-offset! g 2 o2) => #t)
          (check (staging-arena-inflight-count g 2) => 0))
        ;; Bucket 3 single-writer CAS guard prevents two cores writing the inactive Ping-Pong slot.
        (let ((s1 (staging-arena-bucket3-try-acquire-write! g)))
          (check (or (fx= s1 0) (fx= s1 1)) => #t)
          (check (staging-arena-inflight-count g 3) => 1)
          (check (staging-arena-bucket3-try-acquire-write! g) => -1)
          (staging-arena-bucket3-release-write! g)
          (check (staging-arena-inflight-count g 3) => 0))))

    (test-case "3. 8-thread N:M staging-transport-send-capsule! with live in-flight DMA integrity audit"
      (let* ((corrupt-af  (make-atomic-fxbox 0))
             (audited-af  (make-atomic-fxbox 0))
             (fast-ep-ab  (make-atomic-box #f))
             ;; Hardware-boundary audit hook runs DURING `%harvest!`, BEFORE slot release!
             ;; Reads every live in-flight frame from `fast-ep`'s real C11 32 MiB `mmap` arena
             ;; and verifies intact `KWAV` magic, Law-3, FNV-1a-64, and per-thread signature bytes,
             ;; while also injecting 12.5% deterministic UC silent drops!
             (audit-cap
               (make-native-blind-interconnect-port-capability
                 'nm-live-integrity-audit
                 fault-hook:
                 (lambda (_peer off flen tkt)
                   (let ((fep (atomic-box-ref fast-ep-ab (memory-order acquire))))
                     (when (blind-interconnect-endpoint? fep)
                       (let ((snap (make-u8vector flen 0)))
                         (if (not (fx= (interconnect-ep-read-slice! fep off snap 0 flen) 0))
                           (atomic-fxbox-fetch-add! corrupt-af 1 (memory-order relaxed))
                           (let ((vrc (staging-verify-capsule-frame snap 0 +staging-law3-risk-cap-mnats+)))
                             (if (not (eq? vrc 'ok))
                               (atomic-fxbox-fetch-add! corrupt-af 1 (memory-order relaxed))
                               (let* ((hdr  (staging-unpack-capsule-header snap 0))
                                      (plen (staging-capsule-hdr-payload-bytes hdr))
                                      (p0   +staging-envelope-bytes+)
                                      (sig  (u8vector-ref snap p0)))
                                 (if (and (fx= (u8vector-ref snap (fx+ p0 (fx- plen 1))) sig)
                                          (fx= (u8vector-ref snap (fx+ p0 (fxarithmetic-shift-right plen 1))) sig))
                                   (atomic-fxbox-fetch-add! audited-af 1 (memory-order relaxed))
                                   (atomic-fxbox-fetch-add! corrupt-af 1 (memory-order relaxed))))))))))
                   (if (fx= (fxand tkt 7) 1)
                     +interconnect-status-uc-dropped+
                     +interconnect-status-ok+)))))
        (register-blind-interconnect-port-capability! audit-cap)
        (try
          (let* ((ep      (create-staging-transport-endpoint
                            +interconnect-prov-still-loopback+ #f +interconnect-max-uc-qps+))
                 (fep     (staging-transport-endpoint-fast-ep ep))
                 (ok-af   (make-atomic-fxbox 0))
                 (rej-af  (make-atomic-fxbox 0))
                 (n-thr   8)
                 (per-thr 48)
                 (t0      (time->seconds (current-time))))
            (atomic-box-set! fast-ep-ab fep (memory-order release))
            (let ((threads
                    (let mk ((tid 0) (acc '()))
                      (if (fx>= tid n-thr)
                        acc
                        (mk (fx+ tid 1)
                            (cons
                              (spawn
                                (lambda ()
                                  (let* ((sig (fx+ #x20 tid))
                                         (p0  (make-signed-u8 512 sig))
                                         (p1  (make-signed-u8 8192 sig))
                                         (p2  (make-signed-u8 80000 sig)))
                                    (let lp ((i 0))
                                      (when (fx< i per-thr)
                                        (let* ((sel  (fxmodulo i 3))
                                               (pay  (cond ((fx= sel 0) p0) ((fx= sel 1) p1) (else p2)))
                                               (plen (u8vector-length pay))
                                               (peer (fxmodulo (fx+ tid i) 16))
                                               (eseq (fx+ (fx* (fx+ tid 1) 10000) i))
                                               (rcpt (staging-transport-send-capsule!
                                                       ep +staging-kind-pd-capsule+ peer 1 eseq 25 pay plen 0 0)))
                                          (if (eq? (staging-tx-receipt-route rcpt) 'rejected)
                                            (atomic-fxbox-fetch-add! rej-af 1 (memory-order relaxed))
                                            (atomic-fxbox-fetch-add! ok-af 1 (memory-order relaxed))))
                                        (lp (fx+ i 1)))))))
                              acc))))))
              (for-each thread-join! threads))
            (let* ((dt-s   (max 0.0001 (- (time->seconds (current-time)) t0)))
                   (total  (fx* n-thr per-thr))
                   (st     (staging-transport-stats ep))
                   (fast-n (alist-ref/0 st 'fast-tx))
                   (def-n  (alist-ref/0 st 'ip-deflected-qp))
                   (esc-n  (alist-ref/0 st 'ip-escaped-uc)))
              (check (atomic-fxbox-ref corrupt-af (memory-order acquire)) => 0)
              (check (fx> (atomic-fxbox-ref audited-af (memory-order acquire)) 0) => #t)
              (check (atomic-fxbox-ref rej-af (memory-order acquire)) => 0)
              (check (atomic-fxbox-ref ok-af (memory-order acquire)) => total)
              (check (fx+ fast-n def-n esc-n) => total)
              (check (fx> fast-n 0) => #t)
              (check (fx> def-n 0) => #t)
              (check (fx> esc-n 0) => #t)
              (check (alist-ref/0 st 'inflight-tickets) => 0)
              (check (alist-ref/0 st 'inflight-arena-slots) => 0)
              (displayln "NM_MULTICORE_STAGING_THROUGHPUT ops=" total
                         " fast=" fast-n " deflected=" def-n " uc_escaped=" esc-n
                         " audited_inflight=" (atomic-fxbox-ref audited-af (memory-order acquire))
                         " ops_per_s=" (inexact->exact (floor (/ total dt-s)))))
            (close-staging-transport-endpoint! ep))
          (finally
            (dock-blind-interconnect-port-capability! #t)))
        (##gc)))

    (test-case "4. Linearizable lock-free CAS RX deduplication under 8-thread duplicate race"
      (dock-blind-interconnect-port-capability!)
      (let* ((ep     (create-staging-transport-endpoint +interconnect-prov-still-loopback+ #f 10))
             (n-msg  32)
             (n-thr  8)
             (frames (let mk ((i 0) (acc '()))
                       (if (fx>= i n-msg)
                         (reverse acc)
                         (let* ((pay (make-signed-u8 256 (fx+ #x40 i)))
                                (frm (make-u8vector (fx+ +staging-envelope-bytes+ 256) 0))
                                (fnv (staging-compute-payload-fnv64 pay 0 256)))
                           (subu8vector-move! pay 0 256 frm +staging-envelope-bytes+)
                           (staging-pack-capsule-header!
                             frm 0 0 +staging-kind-pd-capsule+ 0 256 1 (fx+ 9001 i) 20 0 0 fnv 0)
                           (mk (fx+ i 1) (cons frm acc))))))
             (adm-af (make-atomic-fxbox 0))
             (dup-af (make-atomic-fxbox 0))
             (threads
               (let mk ((t 0) (acc '()))
                 (if (fx>= t n-thr)
                   acc
                   (mk (fx+ t 1)
                       (cons
                         (spawn
                           (lambda ()
                             (for-each
                               (lambda (frm)
                                 (let ((rc (staging-transport-admit-rx-frame! ep frm 0)))
                                   (cond
                                     ((eq? rc 'admitted)
                                      (atomic-fxbox-fetch-add! adm-af 1 (memory-order relaxed)))
                                     ((eq? rc 'duplicate-deduped)
                                      (atomic-fxbox-fetch-add! dup-af 1 (memory-order relaxed))))))
                               frames)))
                         acc))))))
        (for-each thread-join! threads)
        (let ((st (staging-transport-stats ep)))
          ;; Strictly 1 winner per frame across all 8 racing threads!
          (check (atomic-fxbox-ref adm-af (memory-order acquire)) => n-msg)
          (check (atomic-fxbox-ref dup-af (memory-order acquire)) => (fx* n-msg (fx- n-thr 1)))
          (check (alist-ref/0 st 'admitted) => n-msg)
          (check (alist-ref/0 st 'deduped) => (fx* n-msg (fx- n-thr 1)))
          (check (alist-ref/0 st 'plane-a-bytes) => (fx* n-msg 256)))
        (close-staging-transport-endpoint! ep)
        (##gc)))

    (test-case "5. 8-thread Wire + P/D Handoff + Gossip Piggyback + Peer-Slot Race + 4-thread Bucket-3 Sigma_c"
      (dock-blind-interconnect-port-capability!)
      (let* ((tr    (create-staging-ensemble-wire-transport
                      "did:key:nm-node-0" +interconnect-prov-still-loopback+ #f 10 #f StagingAppleTb5Policy.))
             (mesh  (byzantine-mesh-create "nm-node-0" #b0111 1 256))
             (gs    (create-bucket-zero-gossip-state (byzantine-epistemic-mesh-word-count mesh) 1))
             (coord (create-pd-staging-handoff-coordinator tr gossip-state: gs epistemic-mesh: mesh))
             (ok-af (make-atomic-fxbox 0))
             ;; 8 threads race on the EXACT same brand-new peer-did -> strictly 1 QP slot allocated!
             (slot-threads
               (let mk ((t 0) (acc '()))
                 (if (fx>= t 8) acc
                   (mk (fx+ t 1)
                       (cons (spawn (lambda () (staging-wire-transport-peer-slot tr "did:key:shared-peer")))
                             acc)))))
             (slots (map thread-join! slot-threads)))
        (for-each (lambda (s) (check s => 0)) slots)
        (check (atomic-fxbox-ref (staging-ensemble-wire-transport-next-slot-af tr) (memory-order acquire)) => 1)
        ;; 8 threads concurrently dispatch P/D KV handoffs + Bucket-0 gossip piggybacks!
        (let ((pd-threads
                (let mk ((tid 0) (acc '()))
                  (if (fx>= tid 8) acc
                    (mk (fx+ tid 1)
                        (cons
                          (spawn
                            (lambda ()
                              (let ((slab (make-signed-u8 8192 (fx+ #x50 tid)))
                                    (pid  (string-append "did:key:nm-peer-" (number->string tid))))
                                (let lp ((i 0))
                                  (when (fx< i 24)
                                    (let ((res (pd-staging-dispatch-kv-handoff!
                                                 coord pid "engine" i slab
                                                 32768 #t 400 500 30 1000000 10.0 4.0 #t)))
                                      (when (and (eq? (pd-staging-handoff-result-status res) 'ok)
                                                 (pd-staging-handoff-result-gossip-piggybacked? res)
                                                 (staging-tx-receipt? (pd-staging-handoff-result-wire-receipt res)))
                                        (atomic-fxbox-fetch-add! ok-af 1 (memory-order relaxed))))
                                    (lp (fx+ i 1)))))))
                          acc))))))
          (for-each thread-join! pd-threads))
        (check (atomic-fxbox-ref ok-af (memory-order acquire)) => 192)
        ;; 4 concurrent threads publish 2 MiB Bucket-3 `Sigma_c` cuts -> zero torn Ping-Pong!
        (let ((sig-threads
                (let mk ((tid 0) (acc '()))
                  (if (fx>= tid 4) acc
                    (mk (fx+ tid 1)
                        (cons
                          (spawn
                            (lambda ()
                              (let ((cut (make-signed-u8 2097152 (fx+ #xA0 tid))))
                                (pd-staging-checkpoint-sigma! coord 0 1 (fx+ 7000 tid) 15 cut))))
                          acc))))))
          (let ((gens (map thread-join! sig-threads)))
            (for-each (lambda (g) (check (fx>= g 1) => #t)) gens)))
        (let* ((rec (staging-transport-recover-sigma-cut
                      (staging-ensemble-wire-transport-staging-ep tr)))
               (pay (staging-sigma-recovery-payload-u8 rec)))
          (check (staging-sigma-recovery-status rec) => 'recovered)
          (check (staging-sigma-recovery-commit-gen rec) => 4)
          (check (u8vector-length pay) => 2097152)
          ;; Entire 2 MiB recovered payload MUST belong cleanly to ONE intact writer (0 mixed bytes!).
          (check (u8-all-eq? pay (u8vector-ref pay 0)) => #t))
        ;; Verify zero leaked tickets, arena slots, TX scratch slabs, or gossip scratch slabs!
        (let* ((cst   (pd-staging-coordinator-stats coord))
               (wst   (alist-ref/0 cst 'wire-transport))
               (txp   (alist-ref/0 wst 'tx-scratch-pool))
               (gsp   (alist-ref/0 cst 'gossip-scratch-pool)))
          (check (alist-ref/0 cst 'handoffs-ok) => 192)
          (check (alist-ref/0 cst 'gossip-piggybacks) => 192)
          (check (alist-ref/0 cst 'sigma-checkpoints) => 4)
          (check (alist-ref/0 wst 'inflight-tickets) => 0)
          (check (alist-ref/0 wst 'inflight-arena-slots) => 0)
          (check (alist-ref/0 txp 'inflight) => 0)
          (check (alist-ref/0 gsp 'inflight) => 0))
        (close-pd-staging-handoff-coordinator! coord)
        (##gc)))))
