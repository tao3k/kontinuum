;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 5-Host mTLS 1.3 + Parallel Bit-31 Data-Lane Autonomous Failover,
;;; Prefix-State Migration & Coordinated Multi-Domain Evolution Suite
;;; (`t/yanxu/Runtime/evolution-failover-migration-test.ss`).
;;;
;;; Verifies Wave-16 end-to-end in 100% Gerbil Scheme over REAL encrypted loopback
;;; `:std/ensemble/network` hosts and Bit-31 parallel data lanes with ZERO C ABI,
;;; ZERO FFI, and ZERO HTTP:
;;;   1. Domain 9 (`EvolvableFailoverMigrationPolicy.`) evolution + SRFI-226
;;;      `0`-byte rejection of tampering across all 9 sealed invariants.
;;;   2. Real `ensemble-host-set-disconnect-hook!` firing on live physical TCP/mTLS
;;;      disconnect (`ensemble-host-close!` on Primary Decode A).
;;;   3. Autonomous local failover (A -> Prewarmed Standby B): skips 2 prewarmed
;;;      slabs (`16384 B` saved), migrates 1 missing delta slab (`8192 B`) over
;;;      Bit-31 parallel mTLS lanes (`zero_slab_loss = #t`, exact byte parity),
;;;      while strictly excluding Quarantined & UCAN-Revoked Node M.
;;;   4. Cross-subcluster bridge failover (local exhausted -> Bridged Foreign C)
;;;      with `zero_slab_loss = #t` and exact byte parity on Host C.
;;;   5. Sovereign detachment containment (`defederated-sovereign` -> SRFI-226
;;;      `0`-byte abort, `0` additional slabs leaked to Foreign Host C).
;;;   6. Coordinated multi-domain evolution (Domain 8 + Domain 9) + live mTLS
;;;      `IHAVE -> IWANT -> DELTA` promotion of Domain 9 champion to Standby B!

(import (only-in :clan/poo/object .o .@)
        :std/net/address
        :std/string/utf8
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        :tao3k/kontinuum/reasoning/evolution/disagg-cluster
        :tao3k/kontinuum/reasoning/evolution/failover-migration
        :std/sync/atomic)

(def (must ok msg . extra)
  (unless ok (error (string-append "FAILOVER-MIGRATION ASSERT FAILED: " msg) extra)))

(def %pass (string->utf8 "kontinuum-failover-migration-w16-pass"))

(def (%mk-hash pairs)
  (let ((h (make-hash-table)))
    (for-each (lambda (p) (hash-put! h (car p) (cdr p))) pairs)
    h))

(def (%make-slab-bytes (len : :fixnum) (seed : :fixnum))
  (let ((bv (make-u8vector len)))
    (let lp ((i 0))
      (when (fx< i len)
        (u8vector-set! bv i (fxand (fx+ (fx* i 37) seed) #xff))
        (lp (fx+ i 1))))
    bv))

(def (%u8vector-equal? (a : :u8vector) (b : :u8vector))
  (let ((n (u8vector-length a)))
    (and (fx= n (u8vector-length b))
         (let lp ((i 0))
           (cond
            ((fx>= i n) #t)
            ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
            (else #f))))))

(def (make-mtls-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (make-failover-oracle)
  (let ((calls (make-atomic-box 0)))
    (values
      (lambda (_tid cand)
        (atomic-box-set! calls (+ (atomic-box-ref calls) 1))
        (let* ((mtls?   (.@ cand require_mtls_migration))
               (dig?    (.@ cand require_slab_digest))
               (ucan?   (.@ cand require_ucan_admission))
               (forb-q? (.@ cand forbid_quarantined_target))
               (forb-s? (.@ cand forbid_defederated_spillover))
               (loss    (.@ cand max_failover_loss_slabs))
               (ok?     (and mtls? dig? ucan? forb-q? forb-s? (= loss 0)))
               (spd     (+ 1800 (* (.@ cand standby_prewarm_depth) 60))))
          (.o score_milli: (+ spd 350)
              speedup_milli: spd
              accept_pct: 96
              parity_pct: 100
              drift_ppm: 0
              peak_phys_mb: 256
              peak_mtl_mb: 0
              nan_inf: 0
              extra_ok: ok?
              extra_reason: (if ok? "ok" "failover-oracle-invariant-breach"))))
      calls)))

(def (run-failover-migration-suite!)
  ;; --------------------------------------------------------------------------
  ;; 1. Domain 9 (`EvolvableFailoverMigrationPolicy.`) Evolution + SRFI-226 Seal
  ;; --------------------------------------------------------------------------
  (let-values (((fsum fchamp _fhist)
                (evolution-evolve-failover-policy!
                  prewarm-hit-pct: 66
                  cross-bridge-pct: 33
                  snapshot-path: "/tmp/w16_failover_migration_policy.json")))
    (must (>= (.@ fsum generations_run) 2) "failover policy evolved >= 2 gens")
    (must (>= (.@ fsum sealed_slot_rejects) 1) "failover policy sealed reject proven")
    (must (= (.@ fsum rollback_bytes) 0) "failover policy 0-byte SRFI-226 rollback")
    (must (.@ fchamp require_mtls_migration) "require_mtls_migration sealed #t")
    (must (.@ fchamp require_slab_digest) "require_slab_digest sealed #t")
    (must (.@ fchamp require_ucan_admission) "require_ucan_admission sealed #t")
    (must (.@ fchamp forbid_quarantined_target) "forbid_quarantined_target sealed #t")
    (must (.@ fchamp forbid_defederated_spillover) "forbid_defederated_spillover sealed #t")
    (must (= (.@ fchamp max_failover_loss_slabs) 0) "max_failover_loss_slabs sealed 0")
    (for-each
      (lambda (slot-pair)
        (let-values (((ok? _c _r sealed?)
                      (evolution-derive-checked-child fchamp (%mk-hash (list slot-pair)))))
          (must (and (not ok?) sealed?) "sealed failover slot rejected" slot-pair)))
      '(("require_mtls_migration" . #f)
        ("require_slab_digest" . #f)
        ("require_ucan_admission" . #f)
        ("forbid_quarantined_target" . #f)
        ("forbid_defederated_spillover" . #f)
        ("max_failover_loss_slabs" . 2)
        ("require_parity_pct" . 95)
        ("max_drift_ppm" . 50)
        ("max_phys_mb" . 2048)))

    ;; Derive a 2-prewarm-depth failover policy for deterministic prewarm testing
    (let-values (((ok-f2? fpol-prewarm2 _rf2 _sf2)
                  (evolution-derive-checked-child
                    fchamp (%mk-hash '(("standby_prewarm_depth" . 2))))))
      (must ok-f2? "derive prewarm-depth=2 failover policy")

      ;; ----------------------------------------------------------------------
      ;; 2. Spin up 5 REAL mTLS 1.3 + Parallel Bit-31 Data-Lane Hosts:
      ;;    P (Coordinator), A (Primary), B (Prewarmed Standby),
      ;;    C (Bridged Foreign Standby), M (Quarantined & Revoked Byzantine)
      ;; ----------------------------------------------------------------------
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks    (make-memory-keystore %pass))
             (rdid   (Keystore-generate-key! rks))
             (rcap   (open-capability-context ":memory:" rks)))
        (let-values (((_kp _cp did-p host-p) (make-mtls-host rcap rdid expire))
                     ((_ka _ca did-a host-a) (make-mtls-host rcap rdid expire))
                     ((_kb _cb did-b host-b) (make-mtls-host rcap rdid expire))
                     ((_kc _cc did-c host-c) (make-mtls-host rcap rdid expire))
                     ((_km _cm did-m host-m) (make-mtls-host rcap rdid expire))
                     ((eval-p _cnt-p) (make-failover-oracle))
                     ((eval-b _cnt-b) (make-failover-oracle)))
          (let* ((fseeds (list (cons "failover-migration-coordinated"
                                     EvolvableFailoverMigrationPolicy.)))
                 (dseeds (list (cons "disagg-cluster-coordinated"
                                     EvolvableDisaggClusterPolicy.)))
                 (freg-p (make-lineage-registry "freg-p" FailoverMigrationPolicySpec fseeds))
                 (freg-b (make-lineage-registry "freg-b" FailoverMigrationPolicySpec fseeds))
                 (dreg-p (make-lineage-registry "dreg-p" DisaggClusterPolicySpec dseeds))
                 (ov-p   (make-ensemble-overlay freg-p node-id: did-p subcluster-id: "cluster-alpha"))
                 (ov-b   (make-ensemble-overlay freg-b node-id: did-b subcluster-id: "cluster-alpha"))
                 (led-p  (make-peer-score-ledger local-peer-id: did-p))
                 (led-b  (make-peer-score-ledger local-peer-id: did-b))
                 (wn-p   (make-ensemble-wire-node host-p ov-p led-p eval-p))
                 (wn-b   (make-ensemble-wire-node host-b ov-b led-b eval-b))
                 (dpol-2 (let-values (((ok? ch _r _s)
                                       (evolution-derive-checked-child
                                         EvolvableDisaggClusterPolicy.
                                         (%mk-hash '(("data_lane_stripes" . 2))))))
                           (must ok? "derive 2-stripe disagg policy")
                           ch))
                 (wk-p   (make-disagg-slab-worker host-p wire-node: wn-p ledger: led-p policy: dpol-2))
                 (wk-a   (make-disagg-slab-worker host-a wire-node: #f   ledger: #f    policy: dpol-2))
                 (wk-b   (make-disagg-slab-worker host-b wire-node: wn-b ledger: led-b policy: dpol-2))
                 (wk-c   (make-disagg-slab-worker host-c wire-node: #f   ledger: #f    policy: dpol-2))
                 (coord  (make-failover-coordinator
                           host-p wk-p ov-p led-p
                           local-subcluster: "cluster-alpha"
                           wire-node: wn-p
                           disagg-policy: dpol-2
                           failover-policy: fpol-prewarm2)))
            (with-catch
              (lambda (e)
                (for-each (lambda (fn) (with-catch void fn))
                  (list (lambda () (disagg-worker-stop! wk-p))
                        (lambda () (disagg-worker-stop! wk-a))
                        (lambda () (disagg-worker-stop! wk-b))
                        (lambda () (disagg-worker-stop! wk-c))
                        (lambda () (ensemble-wire-stop! wn-p))
                        (lambda () (ensemble-wire-stop! wn-b))
                        (lambda () (ensemble-host-close! host-p))
                        (lambda () (ensemble-host-close! host-a))
                        (lambda () (ensemble-host-close! host-b))
                        (lambda () (ensemble-host-close! host-c))
                        (lambda () (ensemble-host-close! host-m))))
                (raise e))
              (lambda ()
                ;; Attach real disconnect hook on Coordinator P BEFORE connecting!
                (failover-coordinator-attach-hooks! coord)

                ;; Start live mTLS wire nodes & parallel Bit-31 data-lane workers
                (ensemble-wire-start! wn-p)
                (ensemble-wire-start! wn-b)
                (let ((addr-a (ensemble-host-listen! host-a (InetAddress localhost4 0))))
                  (disagg-worker-start! wk-p)
                  (disagg-worker-start! wk-a)
                  (disagg-worker-start! wk-b)
                  (disagg-worker-start! wk-c)

                  ;; Install UCAN leases on P and B
                  (ensemble-wire-install-local-lease!
                    wn-p (ucan-issue-gossip-lease rdid did-p "cluster-alpha"))
                  (ensemble-wire-install-local-lease!
                    wn-b (ucan-issue-gossip-lease rdid did-b "cluster-alpha"))

                  ;; Connect live mTLS control links & parallel Bit-31 data lanes
                  (ensemble-host-connect! host-p did-a (list addr-a))
                  (ensemble-wire-connect-peer! wn-p did-b (list (ensemble-wire-listen-addr wn-b)))
                  (ensemble-wire-connect-peer! wn-b did-p (list (ensemble-wire-listen-addr wn-p)))
                  (disagg-worker-connect-data! wk-p did-a (disagg-worker-data-addrs wk-a))
                  (disagg-worker-connect-data! wk-p did-b (disagg-worker-data-addrs wk-b))
                  (disagg-worker-connect-data! wk-p did-c (disagg-worker-data-addrs wk-c))

                  ;; Explicitly bridge `cluster-beta` (Host C) & quarantine+revoke M
                  (ensemble-bridge-subclusters! ov-p "cluster-beta" #t)
                  (gossip-ledger-apply-penalty! led-p did-m "cluster-alpha" 120)
                  (ensemble-wire-revoke-did! wn-p did-m)
                  (must (not (gossip-peer-admitted? led-p did-m)) "Node M quarantined")
                  (must (ensemble-wire-did-revoked? wn-p did-m) "Node M UCAN-revoked")

                  ;; Register A, B, C, M in Coordinator P's membership table
                  (failover-register-peer! coord
                    (validate DisaggNodeDescriptor
                      (.o node_did: did-a subcluster_id: "cluster-alpha"
                          role: "decode" active_load: 4 max_batch_cap: 64
                          warm_prefix_digests: '("pfx:sys:0" "pfx:ctx:1" "pfx:ctx:2")
                          data_lane_count: 2 healthy: #t)))
                  (failover-register-peer! coord
                    (validate DisaggNodeDescriptor
                      (.o node_did: did-b subcluster_id: "cluster-alpha"
                          role: "decode" active_load: 2 max_batch_cap: 64
                          warm_prefix_digests: '()
                          data_lane_count: 2 healthy: #t)))
                  (failover-register-peer! coord
                    (validate DisaggNodeDescriptor
                      (.o node_did: did-c subcluster_id: "cluster-beta"
                          role: "decode" active_load: 1 max_batch_cap: 64
                          warm_prefix_digests: '()
                          data_lane_count: 2 healthy: #t)))
                  ;; Byzantine M advertises fake 100% warm prefixes + 0 load -> EXCLUDED!
                  (failover-register-peer! coord
                    (validate DisaggNodeDescriptor
                      (.o node_did: did-m subcluster_id: "cluster-alpha"
                          role: "decode" active_load: 0 max_batch_cap: 64
                          warm_prefix_digests: '("pfx:sys:0" "pfx:ctx:1" "pfx:ctx:2")
                          data_lane_count: 2 healthy: #t)))

                  ;; Prepare 3 deterministic 8192-byte prefix state slabs
                  (let* ((slab0 (%make-slab-bytes 8192 19))
                         (slab1 (%make-slab-bytes 8192 61))
                         (slab2 (%make-slab-bytes 8192 103))
                         (all-slabs (list (cons "pfx:sys:0" slab0)
                                          (cons "pfx:ctx:1" slab1)
                                          (cons "pfx:ctx:2" slab2))))

                    ;; Prewarm Standby B with `standby_prewarm_depth = 2` hot slabs
                    (let ((pw-rep (failover-prewarm-standby! coord did-b 900 all-slabs)))
                      (must (.@ pw-rep ok) "prewarm standby B ok")
                      (must (= (.@ pw-rep slabs_sent) 2) "prewarm sent 2 slabs to B")
                      (must (disagg-worker-wait-prefixes! wk-b '("pfx:sys:0" "pfx:ctx:1"))
                            "Standby B received 2 prewarmed slabs over Bit-31 mTLS lanes"))

                    ;; --------------------------------------------------------
                    ;; 3. LIVE PHYSICAL DISCONNECT FAILOVER: Kill Primary A!
                    ;; --------------------------------------------------------
                    (disagg-worker-stop! wk-a)
                    (ensemble-host-close! host-a)
                    (must (failover-wait-disconnect! coord did-a timeout-sec: 3.0)
                          "real ensemble-host disconnect hook fired for Primary A")
                    (must (string=? (failover-peer-status coord did-a) "disconnected")
                          "Primary A status marked disconnected")
                    (must (>= (failover-disconnect-events coord) 1)
                          "disconnect_events >= 1")

                    ;; Migrate Stream 901 from failed A -> Prewarmed Standby B
                    (let ((m1 (failover-migrate-stream!
                                coord did-a 901 all-slabs
                                trigger-reason: "mtls-peer-disconnected")))
                      (must (.@ m1 ok) "local failover A -> B ok")
                      (must (string=? (.@ m1 standby_did) did-b) "selected prewarmed Standby B (excluded M)")
                      (must (not (.@ m1 cross_bridge)) "local failover stayed inside cluster-alpha")
                      (must (= (.@ m1 slabs_skipped) 2) "skipped 2 prewarmed slabs on B")
                      (must (= (.@ m1 bytes_saved) 16384) "saved 16384 B via standby prewarming")
                      (must (= (.@ m1 slabs_migrated) 1) "migrated only 1 missing delta slab")
                      (must (= (.@ m1 bytes_sent) 8192) "sent only 8192 B over Bit-31 lanes")
                      (must (.@ m1 zero_slab_loss) "local failover zero_slab_loss=#t")
                      (must (= (.@ m1 rollback_bytes) 0) "local failover 0-byte rollback")
                      (must (disagg-worker-wait-prefixes! wk-b '("pfx:sys:0" "pfx:ctx:1" "pfx:ctx:2"))
                            "Standby B holds all 3 prefix slabs after live migration")
                      (must (%u8vector-equal? (disagg-worker-prefix-bytes wk-b "pfx:sys:0") slab0) "B slab0 parity")
                      (must (%u8vector-equal? (disagg-worker-prefix-bytes wk-b "pfx:ctx:1") slab1) "B slab1 parity")
                      (must (%u8vector-equal? (disagg-worker-prefix-bytes wk-b "pfx:ctx:2") slab2) "B slab2 parity")

                      ;; ------------------------------------------------------
                      ;; 4. CROSS-SUBCLUSTER BRIDGE FAILOVER: Fence B -> C!
                      ;; ------------------------------------------------------
                      (let ((m2 (failover-migrate-stream!
                                  coord did-b 902 all-slabs
                                  trigger-reason: "local-capacity-exhausted")))
                        (must (.@ m2 ok) "cross-bridge failover B -> C ok")
                        (must (string=? (.@ m2 standby_did) did-c) "selected Bridged Foreign C (excluded M)")
                        (must (string=? (.@ m2 standby_subcluster) "cluster-beta") "foreign subcluster=cluster-beta")
                        (must (.@ m2 cross_bridge) "cross_bridge=#t")
                        (must (= (.@ m2 slabs_migrated) 3) "migrated all 3 slabs across bridge")
                        (must (.@ m2 zero_slab_loss) "cross-bridge zero_slab_loss=#t")
                        (must (disagg-worker-wait-prefixes! wk-c '("pfx:sys:0" "pfx:ctx:1" "pfx:ctx:2"))
                              "Foreign C received all 3 prefix slabs over Bit-31 mTLS lanes")
                        (must (%u8vector-equal? (disagg-worker-prefix-bytes wk-c "pfx:ctx:2") slab2) "C slab2 parity")

                        ;; ----------------------------------------------------
                        ;; 5. SOVEREIGN DETACHMENT CONTAINMENT (`0` B leaked!)
                        ;; ----------------------------------------------------
                        (let ((c-rx-before (disagg-worker-rx-slabs wk-c)))
                          (ensemble-defederate! ov-p "sovereign-airgap")
                          (let ((m3 (failover-migrate-stream!
                                      coord did-b 903 all-slabs
                                      trigger-reason: "sovereign-containment-check")))
                            (must (not (.@ m3 ok)) "defederated-sovereign blocked foreign spillover")
                            (must (string=? (.@ m3 reason) "defederated-sovereign-spillover-blocked")
                                  "exact sovereign block reason" (.@ m3 reason))
                            (must (= (.@ m3 slabs_migrated) 0) "0 slabs migrated under sovereign airgap")
                            (must (= (.@ m3 bytes_sent) 0) "0 bytes leaked under sovereign airgap")
                            (must (= (.@ m3 rollback_bytes) 0) "0-byte SRFI-226 abort")
                            (thread-sleep! 0.05)
                            (must (= (disagg-worker-rx-slabs wk-c) c-rx-before)
                                  "Foreign Host C received 0 additional slabs"))

                          ;; Re-federate cluster-alpha for coordinated mTLS wire sync
                          (ensemble-refederate! ov-p "cluster-alpha")

                          ;; --------------------------------------------------
                          ;; 6. COORDINATED MULTI-DOMAIN EVOLUTION + WIRE SYNC
                          ;; --------------------------------------------------
                          (let ((crep (failover-run-coordinated-evolution!
                                        coord
                                        disagg-registry: dreg-p
                                        failover-registry: freg-p
                                        sync-wire-nodes: (list wn-b))))
                            (must (.@ crep ok) "coordinated multi-domain evolution ok")
                            (must (>= (.@ crep sealed_rejects_total) 2)
                                  "both Domain 8 & Domain 9 proved sealed rejects")
                            (must (= (.@ crep rollback_bytes_total) 0)
                                  "coordinated evolution 0-byte SRFI-226 rollback")
                            (must (>= (.@ crep wire_sync_promoted) 1)
                                  "Standby B promoted evolved Domain 9 champion over mTLS wire")
                            (let ((b-champ (lineage-registry-active-proto
                                             freg-b "failover-migration-coordinated")))
                              (must (and b-champ
                                         (string=? (.@ b-champ policy_name)
                                                   (.@ crep failover_policy_name)))
                                    "Standby B lineage registry converged to coordinated Domain 9 champion"))

                            (displayln
                              "[EVOLUTION-FAILOVER-MIGRATION-W16] OK"
                              " | d8_pol=" (.@ crep disagg_policy_name)
                              " | d9_pol=" (.@ crep failover_policy_name)
                              " | disc_ev=" (failover-disconnect-events coord)
                              " | m1_skip=" (.@ m1 slabs_skipped)
                              " | m1_mig=" (.@ m1 slabs_migrated)
                              " | m1_saved_b=" (.@ m1 bytes_saved)
                              " | m2_bridge=" (.@ m2 cross_bridge)
                              " | m2_mig=" (.@ m2 slabs_migrated)
                              " | defed_leaked=0"
                              " | sealed_rej=" (.@ crep sealed_rejects_total)
                              " | wire_prom=" (.@ crep wire_sync_promoted)
                              " | rb_bytes=" (.@ crep rollback_bytes_total))))))))

                ;; Graceful cleanup
                (for-each (lambda (fn) (with-catch void fn))
                  (list (lambda () (disagg-worker-stop! wk-p))
                        (lambda () (disagg-worker-stop! wk-b))
                        (lambda () (disagg-worker-stop! wk-c))
                        (lambda () (ensemble-wire-stop! wn-p))
                        (lambda () (ensemble-wire-stop! wn-b))
                        (lambda () (ensemble-host-close! host-p))
                        (lambda () (ensemble-host-close! host-b))
                        (lambda () (ensemble-host-close! host-c))
                        (lambda () (ensemble-host-close! host-m))))))))))))

(run-failover-migration-suite!)
