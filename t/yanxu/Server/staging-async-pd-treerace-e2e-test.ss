;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Zero-Pinned-Carrier Async P/D Handoff, Federated Tree-Race Quorum,
;;; Exact-Once Slab Recycling, and Live `serve-ensemble` 120Hz VSync Cadence Pump Test
;;; (`t/yanxu/Server/staging-async-pd-treerace-e2e-test.ss`).

(import :std/test
        :std/os/pid
        :std/string/utf8
        :std/time/time
        :std/sync/atomic
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/keystore/persistent
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
                 host-ensemble-open-persistent-keystore
                 host-ensemble-open-capability-context
                 host-ensemble-capability-context-close!
                 host-ensemble-keystore-close!)
        :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
        :tao3k/kontinuum/std/algorithms/byzantine-epistemic-mesh
        :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
        :tao3k/kontinuum/runtime/substrate-actuators/blind-interconnect-adapter
        (only-in :tao3k/kontinuum/runtime/concurrency/features/oneshot-io-ticket/objects
                 oneshot-ticket-acquire! oneshot-ticket-release!)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/records
        :tao3k/kontinuum/server/wire/metrics-hooks
        :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/objects
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/serve-ensemble
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/objects
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/shannon-channel-policy
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/nm-async-scheduler
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/ensemble-wire-adapter
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-staging-handoff
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/pd-tree-race
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-session
        :tao3k/kontinuum/server/actor-protocol/features/staging-transport/federation-gossip-cadence)

(export staging-async-pd-treerace-e2e-test)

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

(def (%slab-pooled stats-al)
  (%alist-ref stats-al 'pooled 0))

(def (%slab-inflight stats-al)
  (%alist-ref stats-al 'inflight -1))

(def staging-async-pd-treerace-e2e-test
  (test-suite "End-to-End Zero-Pinned-Carrier Async P/D, Tree-Race Quorum & Live VSync Cadence Pump"

    (test-case "1. Async wire raw-slab & Shannon capsule TX conserve tx-scratch-pool with 0 pinned carriers"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((tr    (create-staging-ensemble-wire-transport "did:key:async-wire-local"))
             (sched (staging-ensemble-wire-transport-nm-scheduler tr))
             (payload (%make-pattern-u8 2048 11))
             (pre-avail (%slab-pooled (slab-pool-stats (staging-ensemble-wire-transport-tx-scratch-pool tr))))
             (done-af (make-atomic-fxbox 0))
             (ip-deflect-af (make-atomic-fxbox 0)))
        ;; Pre-populate 12 peers so peers 10..11 hit Apple TB5 10-QP deflection asynchronously.
        (let lp ((i 0))
          (when (fx< i 12)
            (staging-wire-transport-peer-slot tr (string-append "did:key:peer-" (number->string i)))
            (lp (fx+ i 1))))
        ;; Park 12 concurrent raw-slab fibers + 4 Shannon-capsule fibers on 1 carrier (0 pinned).
        (let ((first-rcpt-ab (make-atomic-box #f)))
          (let lp ((i 0))
            (when (fx< i 12)
              (let ((pdid (string-append "did:key:peer-" (number->string i))))
                (staging-nm-scheduler-run-actor!
                  sched
                  (lambda ()
                    (let ((rcpt (staging-wire-transport-send-raw-slab-async!
                                  tr pdid "decode-actor" "pd-delta-kv" (fx+ i 1) i payload)))
                      (when (fx= i 0)
                        (atomic-box-set! first-rcpt-ab rcpt (memory-order release)))
                      (when (eq? (staging-tx-receipt-route rcpt) 'ip-escape)
                        (atomic-fxbox-fetch-add! ip-deflect-af 1 (memory-order relaxed)))
                      (atomic-fxbox-fetch-add! done-af 1 (memory-order release))))))
              (lp (fx+ i 1))))
          (let lp ((j 0))
            (when (fx< j 4)
              (staging-nm-scheduler-run-actor!
                sched
                (lambda ()
                  (let ((rcpt (staging-wire-transport-send-shannon-capsule-async!
                                tr "did:key:peer-0" +staging-kind-pd-capsule+ 1
                                32768 #t 400 500 30 payload 2048)))
                    (check (eq? (staging-tx-receipt-status rcpt) 'ok-fast) => #t)
                    (atomic-fxbox-fetch-add! done-af 1 (memory-order release)))))
              (lp (fx+ j 1))))
          ;; Verify Law-3 and oversize fail-closed rejection on async Shannon path.
          (let ((rej-l3 (staging-wire-transport-send-shannon-capsule-async!
                          tr "did:key:peer-0" +staging-kind-pd-capsule+ 1
                          65536 #f 500 200 106 payload 2048))
                (rej-ov (staging-wire-transport-send-shannon-capsule-async!
                          tr "did:key:peer-0" +staging-kind-pd-capsule+ 1
                          65536 #f 500 200 10 payload 9000000)))
            (check (staging-tx-receipt-status rej-l3) => 'fail-closed-law3)
            (check (staging-tx-receipt-status rej-ov) => 'fail-closed-oversize))
          ;; While parked: 0 pinned carriers and > 0 parked fibers!
          (let* ((st-mid (staging-wire-transport-stats tr))
                 (nm-mid (%alist-ref st-mid 'nm-async-scheduler)))
            (check (fx> (%alist-ref nm-mid 'parked-fibers) 0) => #t)
            (check (%alist-ref nm-mid 'pinned-carriers) => 0))
          (staging-nm-scheduler-drain-until-idle! sched #f 64)
          (check (atomic-fxbox-ref done-af (memory-order acquire)) => 16)
          (check (atomic-fxbox-ref ip-deflect-af (memory-order acquire)) => 2)
          ;; Read back the actual arena frame written by async raw-slab TX and verify payload bytes
          ;; were copied intact after the 64B KWAV header + 16B raw-slab prefix (kills zero-copy skip!).
          (let* ((r0   (atomic-box-ref first-rcpt-ab (memory-order acquire)))
                 (fep  (staging-transport-endpoint-fast-ep (staging-ensemble-wire-transport-staging-ep tr)))
                 (off0 (staging-tx-receipt-arena-offset r0))
                 (read-buf (make-u8vector (fx+ +staging-envelope-bytes+ +staging-raw-slab-prefix-bytes+ 2048) 0))
                 (base (fx+ +staging-envelope-bytes+ +staging-raw-slab-prefix-bytes+)))
            (check (interconnect-ep-read-slice! fep off0 read-buf 0 (u8vector-length read-buf)) => +interconnect-status-ok+)
            (check (u8vector-ref read-buf base) => (u8vector-ref payload 0))
            (check (u8vector-ref read-buf (fx+ base 100)) => (u8vector-ref payload 100))
            (check (u8vector-ref read-buf (fx+ base 2047)) => (u8vector-ref payload 2047))))
        (let* ((st-end    (staging-wire-transport-stats tr))
               (nm-end    (%alist-ref st-end 'nm-async-scheduler))
               (tx-st     (%alist-ref st-end 'tx-scratch-pool)))
          (check (%alist-ref st-end 'raw-slabs-sent) => 12)
          (check (%alist-ref nm-end 'parked-fibers) => 0)
          (check (%alist-ref nm-end 'pinned-carriers) => 0)
          (check (fx>= (%alist-ref nm-end 'carrier-procs) 1) => #t)
          (check (%alist-ref nm-end 'inflight-arena-slots) => 0)
          (check (%alist-ref nm-end 'inflight-tickets) => 0)
          (check (%slab-inflight tx-st) => 0)
          (check (fx>= (%slab-pooled tx-st) pre-avail) => #t))
        (close-staging-ensemble-wire-transport! tr)))

    (test-case "2. Async P/D KV handoff with Shannon collapse, async gossip piggyback & fail-closed guards"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((tr    (create-staging-ensemble-wire-transport "did:key:pd-async-local"))
             (gs    (create-bucket-zero-gossip-state 64 3))
             (mesh  (byzantine-mesh-create "did:key:pd-async-local" 3 1 2048))
             (coord (create-pd-staging-handoff-coordinator
                      tr gossip-state: gs epistemic-mesh: mesh))
             (sched (pd-staging-handoff-scheduler coord))
             (slab  (%make-pattern-u8 8192 29))
             (tx-pre (%slab-pooled (slab-pool-stats (staging-ensemble-wire-transport-tx-scratch-pool tr))))
             (gs-pre (%slab-pooled (slab-pool-stats (pd-staging-handoff-coordinator-gossip-scratch-pool coord))))
             (results-ab (make-atomic-box '())))
        ;; Fail-closed Law-3 and oversize guards run inline before touching rings.
        (let ((r-l3 (pd-staging-dispatch-kv-handoff-async!
                      coord "did:key:dec-0" "decode" 0 slab 65536 #f 500 200 106))
              (r-ov (pd-staging-dispatch-kv-handoff-async!
                      coord "did:key:dec-0" "decode" 0 (%make-pattern-u8 16 1)
                      65536 #f 500 200 10)))
          (check (pd-staging-handoff-result-status r-l3) => 'fail-closed-law3)
          (check (pd-staging-handoff-result-status r-ov) => 'ok))
        ;; Launch 6 concurrent async P/D handoffs with Shannon 10x collapse + async Bucket-0 gossip.
        (let lp ((i 0))
          (when (fx< i 6)
            (staging-nm-scheduler-run-actor!
              sched
              (lambda ()
                (let ((res (pd-staging-dispatch-kv-handoff-async!
                             coord (string-append "did:key:dec-" (number->string i))
                             "decode" i slab 32768 #t 400 500 30
                             1000000 10.0 4.0 #t)))
                  (let spin ()
                    (let ((cur (atomic-box-ref results-ab (memory-order acquire))))
                      (unless (eq? (atomic-box-compare-and-swap!
                                     results-ab cur (cons res cur) (memory-order acquire-release)) cur)
                        (spin)))))))
            (lp (fx+ i 1))))
        (staging-nm-scheduler-drain-until-idle! sched #f 64)
        (let ((rs (atomic-box-ref results-ab (memory-order acquire))))
          (check (length rs) => 6)
          (for-each
            (lambda (r)
              (let ((rcpt (pd-staging-handoff-result-wire-receipt r)))
                (check (pd-staging-handoff-result-status r) => 'ok)
                (check (pd-staging-handoff-result-gossip-piggybacked? r) => #t)
                (check (fx> (pd-staging-handoff-result-shannon-bytes-saved r) 0) => #t)
                ;; 8192B raw slab collapsed 19x -> ~432B MUST ride Bucket 0 (4 KiB), NOT Bucket 1 (64 KiB)!
                (check (staging-tx-receipt-bucket-class rcpt) => 0)
                (check (staging-tx-receipt-frame-bytes rcpt) => 4096)))
            rs))
        (let* ((cst   (pd-staging-coordinator-stats coord))
               (wst   (%alist-ref cst 'wire-transport))
               (nmst  (%alist-ref wst 'nm-async-scheduler))
               (tx-st (%alist-ref wst 'tx-scratch-pool))
               (gs-st (%alist-ref cst 'gossip-scratch-pool)))
          (check (%alist-ref cst 'handoffs-ok) => 7)
          (check (%alist-ref cst 'handoffs-law3-reject) => 1)
          (check (%alist-ref cst 'gossip-piggybacks) => 6)
          (check (fx> (%alist-ref cst 'shannon-bytes-saved) 0) => #t)
          (check (%alist-ref nmst 'parked-fibers) => 0)
          (check (%alist-ref nmst 'pinned-carriers) => 0)
          (check (%alist-ref nmst 'inflight-arena-slots) => 0)
          (check (%slab-inflight tx-st) => 0)
          (check (%slab-inflight gs-st) => 0)
          (check (fx>= (%slab-pooled tx-st) tx-pre) => #t)
          (check (fx>= (%slab-pooled gs-st) gs-pre) => #t))
        (close-pd-staging-handoff-coordinator! coord)))

    (test-case "3. Federated Tree-Race 4-way speculative quorum x 12 rounds: 0 leaked slabs, 0 leaked slots, UC-drop hop-2 safe"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((tr    (create-staging-ensemble-wire-transport "did:key:treerace-local"))
             (coord (create-pd-staging-handoff-coordinator tr))
             (slab  (%make-pattern-u8 4096 73))
             (peers '("did:key:cand-0" "did:key:cand-1" "did:key:cand-2" "did:key:cand-3"))
             (tx-pool (staging-ensemble-wire-transport-tx-scratch-pool tr))
             (pre-avail (%slab-pooled (slab-pool-stats tx-pool))))
        ;; Empty candidate list fails closed immediately.
        (let ((empty-r (pd-staging-dispatch-tree-race!
                         coord '() "decode" 0 slab 32768 #t 400 500 30)))
          (check (pd-tree-race-result-status empty-r) => 'fail-closed-empty)
          (check (pd-tree-race-result-launched-branches empty-r) => 0))
        ;; Stale/invalid cancel returns #f without incrementing treerace-cancels.
        (check (pd-staging-cancel-handoff-ticket! coord -1) => #f)
        ;; Run 12 rounds of 4-way speculative Tree-Race (48 launches, 36 atomic cancellations > 32 pool cap!).
        (let lp ((round 0))
          (when (fx< round 12)
            (let ((rr (pd-staging-dispatch-tree-race!
                        coord peers "decode" round slab 32768 #t 400 500 30)))
              (check (pd-tree-race-result-status rr) => 'ok)
              (check (pd-tree-race-result-launched-branches rr) => 4)
              (check (pd-tree-race-result-cancelled-losers rr) => 3)
              (check (fx>= (pd-tree-race-result-winner-index rr) 0) => #t)
              (check (fx< (pd-tree-race-result-winner-index rr) 4) => #t)
              (check (pair? (member (pd-tree-race-result-winner-peer-did rr) peers)) => #t)
              (check (pd-staging-handoff-result? (pd-tree-race-result-handoff-result rr)) => #t)
              (check (fx>= (pd-tree-race-result-quanta-pumped rr) 1) => #t))
            (lp (fx+ round 1))))
        (let* ((cst   (pd-staging-coordinator-stats coord))
               (wst   (%alist-ref cst 'wire-transport))
               (nmst  (%alist-ref wst 'nm-async-scheduler))
               (tx-st (%alist-ref wst 'tx-scratch-pool)))
          (check (%alist-ref cst 'treerace-wins) => 12)
          (check (%alist-ref cst 'treerace-cancels) => 36)
          (check (%alist-ref nmst 'parked-fibers) => 0)
          (check (%alist-ref nmst 'pinned-carriers) => 0)
          (check (%alist-ref nmst 'inflight-arena-slots) => 0)
          (check (%alist-ref nmst 'inflight-tickets) => 0)
          ;; Strictly 0 leaked slabs across 36 atomic cancellations (> 32-slab pool capacity)!
          (check (%slab-inflight tx-st) => 0)
          (check (fx>= (%slab-pooled tx-st) pre-avail) => #t))
        (close-pd-staging-handoff-coordinator! coord))
      ;; Inject 50% UC silent drop fault and run 4 more 4-way Tree-Races proving hop-2 IP-escape
      ;; on-cancel & on-ticket-armed keep 0 leaked arena slots & 0 leaked tx-scratch-pool slabs!
      (let ((uc-drop-cap
              (make-native-blind-interconnect-port-capability
                'treerace-uc-drop
                fault-hook:
                (lambda (_peer _off _flen tkt)
                  (if (fx= (fxand tkt 1) 1)
                    +interconnect-status-uc-dropped+
                    +interconnect-status-ok+)))))
        (register-blind-interconnect-port-capability! uc-drop-cap)
        (try
          (let* ((tr2    (create-staging-ensemble-wire-transport "did:key:treerace-ucdrop"))
                 (coord2 (create-pd-staging-handoff-coordinator tr2))
                 (slab2  (%make-pattern-u8 4096 91))
                 (peers2 '("did:key:u-0" "did:key:u-1" "did:key:u-2" "did:key:u-3"))
                 (pre2   (%slab-pooled (slab-pool-stats (staging-ensemble-wire-transport-tx-scratch-pool tr2)))))
            (let lp ((round 0))
              (when (fx< round 4)
                (let ((rr (pd-staging-dispatch-tree-race!
                            coord2 peers2 "decode" (fx+ 100 round) slab2 32768 #t 400 500 30)))
                  (check (pd-tree-race-result-status rr) => 'ok)
                  (check (pd-tree-race-result-launched-branches rr) => 4)
                  (check (fx>= (pd-tree-race-result-cancelled-losers rr) 1) => #t))
                (lp (fx+ round 1))))
            (let* ((cst2   (pd-staging-coordinator-stats coord2))
                   (wst2   (%alist-ref cst2 'wire-transport))
                   (nmst2  (%alist-ref wst2 'nm-async-scheduler))
                   (tx-st2 (%alist-ref wst2 'tx-scratch-pool)))
              (check (%alist-ref cst2 'treerace-wins) => 4)
              (check (%alist-ref nmst2 'parked-fibers) => 0)
              (check (%alist-ref nmst2 'pinned-carriers) => 0)
              (check (%alist-ref nmst2 'inflight-arena-slots) => 0)
              (check (%alist-ref nmst2 'inflight-tickets) => 0)
              (check (%slab-inflight tx-st2) => 0)
              (check (fx>= (%slab-pooled tx-st2) pre2) => #t))
            ;; Direct Bucket-2 (3-slot 1 MiB) exhaustion + Bucket-3 Ping-Pong monotonic sync-recovered oracle.
            (let* ((geom (create-staging-arena-geometry))
                   (o0   (staging-arena-acquire-tx-offset! geom 2))
                   (o1   (staging-arena-acquire-tx-offset! geom 2))
                   (o2   (staging-arena-acquire-tx-offset! geom 2))
                   (o3   (staging-arena-acquire-tx-offset! geom 2)))
              (check (and (fx>= o0 +staging-b2-base+) (fx>= o1 +staging-b2-base+) (fx>= o2 +staging-b2-base+)) => #t)
              (check o3 => -1)
              (check (staging-arena-release-tx-offset! geom 2 o0) => #t)
              (check (staging-arena-release-tx-offset! geom 2 o1) => #t)
              (check (staging-arena-release-tx-offset! geom 2 o2) => #t)
              (check (staging-arena-inflight-count geom 2) => 0)
              (check (staging-arena-bucket3-sync-recovered! geom 1 5) => 5)
              (check (staging-arena-bucket3-next-write-slot geom) => 0)
              (check (staging-arena-bucket3-sync-recovered! geom 1 2) => 5))
            ;; Direct VSync harvest quantum oracle (`eff > 0` drains pending CQE; mutated `fx> eff 0` returns 0).
            (let* ((ep2  (staging-ensemble-wire-transport-staging-ep tr2))
                   (tb2  (staging-transport-endpoint-ticket-bank ep2))
                   (fep2 (staging-transport-endpoint-fast-ep ep2))
                   (tkt2 (oneshot-ticket-acquire! tb2)))
              (check (fx>= tkt2 0) => #t)
              (check (interconnect-ep-post-doorbell! fep2 0 0 +staging-b0-base+ 4096 tkt2) => +interconnect-status-ok+)
              (check (staging-vsync-harvest-quantum! ep2 #f) => 1)
              (oneshot-ticket-release! tb2 tkt2))
            (close-pd-staging-handoff-coordinator! coord2))
          (finally
            (dock-blind-interconnect-port-capability! #t)))))

    (test-case "4. Live serve-ensemble cadence tick pumps parked SRFI-226 fibers & exposes nm-async-scheduler health"
      (dock-blind-interconnect-port-capability! #t)
      (let* ((tmp-dir (string-append "/tmp/kontinuum-async-e2e-"
                                     (number->string (getpid)) "-"
                                     (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000))))))
             (ks-dir  (string-append tmp-dir "/ks"))
             (ucan-db (string-append tmp-dir "/ucan.db"))
             (pass-str "kontinuum-async-e2e-pass")
             (pass-u8  (string->utf8 pass-str))
             (arena    (emmu-arena-create 4 64))
             (radix    (radix-create arena 16))
             (st       (make-server-state
                         "staging-async-e2e-model" #f #f '#() arena #f #f #f radix
                         4 64 4 64 16 64
                         (make-hash-table) (make-hash-table)
                         (create-fact-store) (create-graph-kv-store) #f
                         (make-completion-fifo-gate 'staging-async-e2e-q) #f '()
                         (make-atomic-fxbox 0) (make-atomic-fxbox 1)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         "audit" "metal-native" #t 1
                         '() '() (make-atomic-fxbox 0) #f -1 #f
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                         (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
             (root-ks  (make-memory-keystore pass-u8))
             (root-did (Keystore-generate-key! root-ks))
             (root-cap (open-capability-context ":memory:" root-ks))
             (expire   (+ (inexact->exact (floor (time->seconds (current-time)))) 3600)))
        (CapabilityContext-add-root! root-cap root-did)
        (when (file-exists? tmp-dir)
          (delete-file-or-directory tmp-dir #t))
        (create-directory (list path: tmp-dir permissions: #o700))
        (let* ((ks-init  (create-persistent-keystore ks-dir pass-u8))
               (srv-did  (Keystore-generate-key! ks-init))
               (cap-init (host-ensemble-open-capability-context ucan-db ks-init)))
          (CapabilityContext-add-root! cap-init root-did)
          (CapabilityContext-add-output-anchor!
            cap-init (CapabilityContext-grant! root-cap DELEGATE root-did srv-did "/" expire))
          (host-ensemble-capability-context-close! cap-init)
          (host-ensemble-keystore-close! ks-init))
        (let ((hdl #f)
              (env-cap (make-hermetic-host-env-capability
                         'serve-ens-async-env
                         `(("KONTINUUM_ENSEMBLE_LISTEN"       . "127.0.0.1:0")
                           ("KONTINUUM_ENSEMBLE_KEYSTORE_DIR" . ,ks-dir)
                           ("KONTINUUM_ENSEMBLE_UCAN_DB"      . ,ucan-db)
                           ("KONTINUUM_ENSEMBLE_PASSPHRASE"   . ,pass-str)
                           ("KONTINUUM_STAGING_PROFILE"       . "auto")
                           ("KONTINUUM_STAGING_IFACES"        . "bridge0, rdma_en0")
                           ("KONTINUUM_STAGING_GID_INDEX"     . "1"))))
              (os-cap  (make-hermetic-host-os-telemetry-capability
                         'serve-ens-async-macos os-kind: 'macos)))
          (unwind-protect
            (begin
              (reset-serve-ensemble-teardown-fault-count!)
              (with-host-os-telemetry-capability os-cap
                (lambda ()
                  (with-host-env-capability env-cap
                    (lambda ()
                      (set! hdl (start-serve-ensemble-listener! st))))))
              (check (serve-ensemble-handle? hdl) => #t)
              (let* ((sched (serve-ensemble-handle-staging-nm-scheduler hdl))
                     (fs    (serve-ensemble-handle-staging-federation-session hdl))
                     (cad   (serve-ensemble-handle-staging-federation-cadence hdl))
                     (coord (staging-federation-session-coordinator fs))
                     (slab  (%make-pattern-u8 1024 41))
                     (done-af (make-atomic-fxbox 0)))
                (check (staging-nm-async-scheduler? sched) => #t)
                (check (eq? sched (pd-staging-handoff-scheduler coord)) => #t)
                ;; Park 6 async P/D handoff fibers on live serve-ensemble scheduler (0 pinned carriers).
                (let lp ((i 0))
                  (when (fx< i 6)
                    (staging-nm-scheduler-run-actor!
                      sched
                      (lambda ()
                        (let ((res (pd-staging-dispatch-kv-handoff-async!
                                     coord (string-append "did:key:live-p-" (number->string i))
                                     "decode" i slab 32768 #t 400 500 30)))
                          (check (pd-staging-handoff-result-status res) => 'ok)
                          (atomic-fxbox-fetch-add! done-af 1 (memory-order release)))))
                    (lp (fx+ i 1))))
                ;; Confirm live `/health` telemetry sees 6 parked fibers & 0 pinned carriers BEFORE cadence tick.
                (let* ((h1   (current-ensemble-health-payload))
                       (st1  (hash-get h1 "staging_transport"))
                       (nm1  (%alist-ref st1 'nm-async-scheduler)))
                  (check (%alist-ref nm1 'parked-fibers) => 6)
                  (check (%alist-ref nm1 'pinned-carriers) => 0))
                ;; Fire single federation cadence tick -> pumps all 6 parked fibers within <= 32 VSync quantum!
                (staging-federation-cadence-tick! cad)
                (check (atomic-fxbox-ref done-af (memory-order acquire)) => 6)
              (let ((h2   (current-ensemble-health-payload)))
                (let* ((st2  (hash-get h2 "staging_transport"))
                       (nm2  (%alist-ref st2 'nm-async-scheduler))
                       (cd2  (%alist-ref st2 'federation-cadence))
                       (tm2  (%alist-ref st2 'telemetry)))
                  (check (%alist-ref nm2 'parked-fibers) => 0)
                  (check (%alist-ref nm2 'pinned-carriers) => 0)
                  (check (%alist-ref nm2 'inflight-arena-slots) => 0)
                  (check (%alist-ref cd2 'async-harvested) => 6)
                  (check (pair? tm2) => #t)))
              ;; Direct `serve-ensemble` address scheme & federated peer env parsing oracles.
              (check (and (parse-ensemble-listen-addr "inet4:127.0.0.1:0") #t) => #t)
              (check (and (parse-ensemble-listen-addr "inet6:::1:0") #t) => #t)
              (check (and (parse-ensemble-listen-addr "unix:/tmp/kont-addr-test.sock") #t) => #t)
              (check (parse-ensemble-federated-peers-env "did:a, did:b, did:a, ") => '("did:a" "did:b"))
              (check (parse-ensemble-federated-peers-env "") => '())
              ;; Clean reverse-DAG teardown with 0 faults.
                (stop-serve-ensemble-listener! hdl)
                (check (serve-ensemble-teardown-fault-count) => 0)
                (set! hdl #f)))
            (begin
              (when (serve-ensemble-handle? hdl)
                (with-catch void (lambda () (stop-serve-ensemble-listener! hdl))))
              (host-ensemble-capability-context-close! root-cap)
              (host-ensemble-keystore-close! root-ks)
              (radix-destroy! radix)
              (emmu-arena-destroy! arena)
              (with-catch void (lambda () (delete-file-or-directory tmp-dir #t)))
              (##gc))))))))
