;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 5-Host mTLS 1.3 + Parallel Bit-31 Data-Lane Dynamic Capacity
;;; Rebalancing & Multi-Tenant UCAN Quota Evolution Suite
;;; (`t/yanxu/Runtime/evolution-capacity-rebalance-test.ss`).
;;;
;;; Verifies Wave-17 / RT-7 end-to-end in 100% Gerbil Scheme over REAL encrypted
;;; loopback `:std/ensemble/network` hosts and parallel Bit-31 data lanes with
;;; ZERO C ABI, ZERO FFI, and ZERO HTTP:
;;;   1. Domain 10 (`EvolvableCapacityRebalancePolicy.`) evolution + SRFI-226
;;;      `0`-byte rejection of tampering across all 10 sealed invariants.
;;;   2. Multi-tenant UCAN quota admission & fair-share isolation:
;;;      noisy-neighbor stream flood hits SRFI-226 `0`-byte backpressure,
;;;      cross-tenant UCAN subject replay & stream hijack reject at `0` bytes,
;;;      tenant UCAN revocation rejects at `0` bytes, while Gold tenant stays
;;;      unaffected with priority burst headroom.
;;;   3. Tidal-load Hot-to-Cool live Bit-31 rebalancing (`Hot A -> Cool B`):
;;;      skips 2 prewarmed prefix slabs (`16384 B` saved), streams 1 missing
;;;      delta slab (`8192 B`) with exact byte parity & `zero_slab_loss = #t`,
;;;      while strictly excluding Quarantined & UCAN-Revoked Byzantine Node M.
;;;   4. Cross-bridge tidal spillover (`-> Bridged Foreign C`) with exact byte
;;;      parity + `defederated-sovereign` `0`-byte containment (`0` leaked).
;;;   5. Closed-loop Domain 10 telemetry evolution + live mTLS `IHAVE -> IWANT -> DELTA`
;;;      promotion of the evolved Domain 10 champion to Standby Host B!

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
        :tao3k/kontinuum/reasoning/evolution/capacity-rebalance
        :std/sync/atomic)

(def (must ok msg . extra)
  (unless ok (error (string-append "CAPACITY-REBALANCE ASSERT FAILED: " msg) extra)))

(def %pass (string->utf8 "kontinuum-capacity-rebalance-w17-pass"))

(def (%mk-hash pairs)
  (let ((h (make-hash-table)))
    (for-each (lambda (p) (hash-put! h (car p) (cdr p))) pairs)
    h))

(def (%make-slab-bytes (len : :fixnum) (seed : :fixnum))
  (let ((bv (make-u8vector len)))
    (let lp ((i 0))
      (when (fx< i len)
        (u8vector-set! bv i (fxand (fx+ (fx* i 41) seed) #xff))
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

(def (make-rebalance-wire-oracle)
  (let ((calls (make-atomic-box 0)))
    (values
      (lambda (_tid cand)
        (atomic-box-set! calls (+ (atomic-box-ref calls) 1))
        (let* ((mtls?   (.@ cand require_mtls_rebalance))
               (dig?    (.@ cand require_slab_digest))
               (ucan?   (.@ cand require_ucan_tenant_quota))
               (no-q?   (.@ cand forbid_quarantined_rebalance))
               (no-df?  (.@ cand forbid_defederated_rebalance))
               (no-xt?  (.@ cand forbid_cross_tenant_leak))
               (loss    (.@ cand max_rebalance_loss_slabs))
               (ok?     (and mtls? dig? ucan? no-q? no-df? no-xt? (= loss 0)))
               (spd     (+ 1800 (* (.@ cand rebalance_batch_limit) 80))))
          (.o score_milli: (+ spd 360)
              speedup_milli: spd
              accept_pct: 97
              parity_pct: 100
              drift_ppm: 0
              peak_phys_mb: 256
              peak_mtl_mb: 0
              nan_inf: 0
              extra_ok: ok?
              extra_reason: (if ok? "ok" "rebalance-wire-oracle-invariant-breach"))))
      calls)))

(def (run-capacity-rebalance-suite!)
  ;; --------------------------------------------------------------------------
  ;; 1. Domain 10 (`EvolvableCapacityRebalancePolicy.`) Evolution + SRFI-226 Seal
  ;; --------------------------------------------------------------------------
  (let-values (((rsum rchamp _rhist)
                (evolution-evolve-capacity-rebalance-policy!
                  snapshot-path: "/tmp/w17_capacity_rebalance_policy.json"
                  bp-drops: 2
                  slabs-migrated: 4
                  bytes-saved: 16384)))
    (must (>= (.@ rsum generations_run) 2) "rebalance policy evolved >= 2 gens")
    (must (>= (.@ rsum sealed_slot_rejects) 1) "rebalance policy sealed reject proven")
    (must (= (.@ rsum rollback_bytes) 0) "rebalance policy 0-byte SRFI-226 rollback")
    (must (not (string=? (.@ rchamp policy_name) "capacity-rebalance-base"))
          "Domain 10 champion improved over base")
    (must (.@ rchamp require_mtls_rebalance) "require_mtls_rebalance sealed #t")
    (must (.@ rchamp require_slab_digest) "require_slab_digest sealed #t")
    (must (.@ rchamp require_ucan_tenant_quota) "require_ucan_tenant_quota sealed #t")
    (must (.@ rchamp forbid_quarantined_rebalance) "forbid_quarantined_rebalance sealed #t")
    (must (.@ rchamp forbid_defederated_rebalance) "forbid_defederated_rebalance sealed #t")
    (must (.@ rchamp forbid_cross_tenant_leak) "forbid_cross_tenant_leak sealed #t")
    (must (= (.@ rchamp max_rebalance_loss_slabs) 0) "max_rebalance_loss_slabs sealed 0")
    (for-each
      (lambda (slot-pair)
        (let-values (((ok? _c _r sealed?)
                      (evolution-derive-checked-child rchamp (%mk-hash (list slot-pair)))))
          (must (and (not ok?) sealed?) "sealed rebalance slot rejected" slot-pair)))
      '(("require_mtls_rebalance" . #f)
        ("require_slab_digest" . #f)
        ("require_ucan_tenant_quota" . #f)
        ("forbid_quarantined_rebalance" . #f)
        ("forbid_defederated_rebalance" . #f)
        ("forbid_cross_tenant_leak" . #f)
        ("max_rebalance_loss_slabs" . 3)
        ("require_parity_pct" . 92)
        ("max_drift_ppm" . 25)
        ("max_phys_mb" . 2048)))

    ;; ------------------------------------------------------------------------
    ;; 2. Spin up 5 REAL mTLS 1.3 + Ed25519 DID + UCAN Hosts & Bit-31 Lanes
    ;; ------------------------------------------------------------------------
    (let* ((expire (+ (current-time-seconds) 3600))
           (rks    (make-memory-keystore %pass))
           (rdid   (Keystore-generate-key! rks))
           (rcap   (open-capability-context ":memory:" rks)))
      (let-values (((_kp cap-p did-p host-p) (make-mtls-host rcap rdid expire))
                   ((_ka cap-a did-a host-a) (make-mtls-host rcap rdid expire))
                   ((_kb cap-b did-b host-b) (make-mtls-host rcap rdid expire))
                   ((_kc cap-c did-c host-c) (make-mtls-host rcap rdid expire))
                   ((_km cap-m did-m host-m) (make-mtls-host rcap rdid expire))
                   ((eval-p _cp) (make-rebalance-wire-oracle))
                   ((eval-b _cb) (make-rebalance-wire-oracle)))
        (let* ((seeds (list (cons "capacity-rebalance-default" EvolvableCapacityRebalancePolicy.)))
               (reg-p (make-lineage-registry "reg-p" CapacityRebalancePolicySpec seeds))
               (reg-b (make-lineage-registry "reg-b" CapacityRebalancePolicySpec seeds))
               (ov-p  (make-ensemble-overlay reg-p node-id: did-p subcluster-id: "cluster-alpha"))
               (ov-b  (make-ensemble-overlay reg-b node-id: did-b subcluster-id: "cluster-alpha"))
               (_     (ensemble-bridge-subclusters! ov-p "cluster-beta" #t))
               (led-p (make-peer-score-ledger local-peer-id: did-p))
               (led-b (make-peer-score-ledger local-peer-id: did-b))
               (wn-p  (make-ensemble-wire-node host-p ov-p led-p eval-p
                        trusted-issuers: (list rdid)))
               (wn-b  (make-ensemble-wire-node host-b ov-b led-b eval-b
                        trusted-issuers: (list rdid)))
               (l-p   (ucan-issue-gossip-lease rdid did-p "cluster-alpha" epoch: 1))
               (l-b   (ucan-issue-gossip-lease rdid did-b "cluster-alpha" epoch: 1))
               (dpol-2 (let-values (((ok? ch _r _s)
                                     (evolution-derive-checked-child
                                       EvolvableDisaggClusterPolicy.
                                       (%mk-hash '(("data_lane_stripes" . 2))))))
                         (must ok? "derive 2-stripe disagg policy")
                         ch))
               (wk-p  (make-disagg-slab-worker host-p wire-node: wn-p ledger: led-p policy: dpol-2))
               (wk-a  (make-disagg-slab-worker host-a wire-node: #f   ledger: #f    policy: dpol-2))
               (wk-b  (make-disagg-slab-worker host-b wire-node: wn-b ledger: led-b policy: dpol-2))
               (wk-c  (make-disagg-slab-worker host-c wire-node: #f   ledger: #f    policy: dpol-2))
               (wk-m  (make-disagg-slab-worker host-m wire-node: #f   ledger: #f    policy: dpol-2))
               ;; Use evolved Domain 10 policy with 150% burst headroom on Gold tenant
               (active-rpol
                 (let-values (((ok? ch _r _s)
                               (evolution-derive-checked-child
                                 rchamp
                                 (%mk-hash '(("policy_name" . "rebalance-live-seed")
                                             ("tenant_burst_pct" . 150)
                                             ("cool_watermark_pct" . 35)
                                             ("hot_watermark_pct" . 75))))))
                   (must ok? "derive active-rpol") ch))
               (coord (make-capacity-coordinator
                        host-p wk-p wn-p ov-p led-p
                        rebalance-policy: active-rpol
                        disagg-policy:    dpol-2
                        local-subcluster: "cluster-alpha")))
          (ensemble-wire-install-local-lease! wn-p l-p)
          (ensemble-wire-install-local-lease! wn-b l-b)

          (dynamic-wind
            void
            (lambda ()
              (let ((addr-p (ensemble-wire-start! wn-p))
                    (addr-a (ensemble-host-listen! host-a (InetAddress localhost4 0)))
                    (addr-b (ensemble-wire-start! wn-b))
                    (addr-c (ensemble-host-listen! host-c (InetAddress localhost4 0)))
                    (addr-m (ensemble-host-listen! host-m (InetAddress localhost4 0))))
                (disagg-worker-start! wk-p)
                (disagg-worker-start! wk-a)
                (disagg-worker-start! wk-b)
                (disagg-worker-start! wk-c)
                (disagg-worker-start! wk-m)

                ;; Establish real mTLS 1.3 links + parallel Bit-31 data lanes
                (ensemble-wire-connect-peer! wn-p did-a (list addr-a))
                (ensemble-wire-connect-peer! wn-p did-b (list addr-b))
                (ensemble-wire-connect-peer! wn-b did-p (list addr-p))
                (ensemble-wire-connect-peer! wn-p did-c (list addr-c))
                (ensemble-wire-connect-peer! wn-p did-m (list addr-m))
                (disagg-worker-connect-data! wk-p did-a (disagg-worker-data-addrs wk-a))
                (disagg-worker-connect-data! wk-p did-b (disagg-worker-data-addrs wk-b))
                (disagg-worker-connect-data! wk-p did-c (disagg-worker-data-addrs wk-c))

                ;; Quarantine & UCAN-revoke Byzantine Host M even though its load is tiny (5%)
                (gossip-ledger-apply-penalty! led-p did-m "cluster-alpha" -500)
                (ensemble-wire-revoke-did! wn-p did-m reason: "byzantine-rebalance-target")

                ;; Register Decode peers in capacity coordinator
                (capacity-register-peer! coord did-a "cluster-alpha"
                  role: "decode" load: 85 max-batch-cap: 100 warm-keys: '("s0" "s1" "s2") rtt-ms: 1)
                (capacity-register-peer! coord did-b "cluster-alpha"
                  role: "decode" load: 15 max-batch-cap: 100 warm-keys: '("s0" "s1") rtt-ms: 2)
                (capacity-register-peer! coord did-c "cluster-beta"
                  role: "decode" load: 10 max-batch-cap: 100 warm-keys: '() rtt-ms: 6)
                (capacity-register-peer! coord did-m "cluster-alpha"
                  role: "decode" load: 5  max-batch-cap: 100 warm-keys: '("s0" "s1" "s2") rtt-ms: 1)

                ;; ------------------------------------------------------------
                ;; 3. Multi-Tenant UCAN Quota & Fair-Share Admission Gate
                ;; ------------------------------------------------------------
                (capacity-register-tenant! coord "tenant-gold"  rdid did-p "cluster-alpha"
                  2 98304 priority-weight: 120)
                (capacity-register-tenant! coord "tenant-noisy" rdid did-a "cluster-alpha"
                  1 32768 priority-weight: 50)

                ;; Noisy neighbor consumes its 1 stream, then floods -> SRFI-226 0 B backpressure
                (let* ((n1 (capacity-admit-tenant-stream! coord "tenant-noisy" 201 24576
                             lease-subject-did: did-a lease-subcluster: "cluster-alpha"))
                       (n2 (capacity-admit-tenant-stream! coord "tenant-noisy" 202 8192
                             lease-subject-did: did-a lease-subcluster: "cluster-alpha"))
                       (n3 (capacity-admit-tenant-stream! coord "tenant-noisy" 203 8192
                             lease-subject-did: did-a lease-subcluster: "cluster-alpha")))
                  (must (.@ n1 admitted) "noisy stream 1 admitted within quota")
                  (must (not (.@ n2 admitted)) "noisy flood 1 blocked by backpressure")
                  (must (.@ n2 backpressure_applied) "backpressure flag set")
                  (must (string=? (.@ n2 reason) "tenant-quota-backpressure") "bp reason matches")
                  (must (= (.@ n2 rollback_bytes) 0) "0 B rollback on backpressure")
                  (must (not (.@ n3 admitted)) "noisy flood 2 blocked by backpressure"))

                ;; Cross-tenant UCAN subject replay rejected at 0 bytes
                (let ((xrep (capacity-admit-tenant-stream! coord "tenant-gold" 199 8192
                              lease-subject-did: did-a lease-subcluster: "cluster-alpha")))
                  (must (not (.@ xrep admitted)) "cross-tenant UCAN replay blocked")
                  (must (string=? (.@ xrep reason) "tenant-ucan-subject-mismatch")
                        "cross-tenant reason matches")
                  (must (= (.@ xrep rollback_bytes) 0) "0 B rollback on cross-tenant replay"))

                ;; Gold tenant remains completely unaffected & enjoys 150% burst (2 -> 3 streams)
                (let* ((g1 (capacity-admit-tenant-stream! coord "tenant-gold" 101 24576
                             lease-subject-did: did-p lease-subcluster: "cluster-alpha"))
                       (g2 (capacity-admit-tenant-stream! coord "tenant-gold" 102 12288
                             lease-subject-did: did-p lease-subcluster: "cluster-alpha"))
                       (g3 (capacity-admit-tenant-stream! coord "tenant-gold" 103 12288
                             lease-subject-did: did-p lease-subcluster: "cluster-alpha")))
                  (must (.@ g1 admitted) "gold stream 101 admitted")
                  (must (.@ g2 admitted) "gold stream 102 admitted")
                  (must (.@ g3 admitted) "gold burst stream 103 admitted (eff_limit=3)")
                  (must (= (.@ g3 effective_stream_limit) 3) "gold burst limit = 3"))

                ;; Cross-tenant rebalance hijack attempt (`tenant-gold` touching stream 201) -> 0 B reject
                (let ((xhijack (capacity-rebalance-stream! coord "tenant-gold" 201 did-a '())))
                  (must (not (.@ xhijack ok)) "cross-tenant rebalance hijack rejected")
                  (must (string=? (.@ xhijack reason) "cross-tenant-rebalance-forbidden")
                        "cross-tenant rebalance reason matches")
                  (must (= (.@ xhijack rollback_bytes) 0) "0 B rollback on cross-tenant rebalance"))

                ;; Revoke noisy tenant UCAN -> immediate 0 B rejection
                (capacity-revoke-tenant! coord "tenant-noisy")
                (let ((rdrop (capacity-admit-tenant-stream! coord "tenant-noisy" 204 4096
                               lease-subject-did: did-a lease-subcluster: "cluster-alpha")))
                  (must (not (.@ rdrop admitted)) "revoked tenant rejected")
                  (must (string=? (.@ rdrop reason) "tenant-ucan-revoked") "revoked reason matches")
                  (must (= (.@ rdrop rollback_bytes) 0) "0 B rollback on revoked tenant"))

                ;; ------------------------------------------------------------
                ;; 4. Tidal Hot-to-Cool Local Bit-31 Rebalance (Hot A -> Cool B)
                ;;    Skips 2 warm slabs (16384 B saved), excludes Byzantine M!
                ;; ------------------------------------------------------------
                (let* ((b-s0 (%make-slab-bytes 8192 11))
                       (b-s1 (%make-slab-bytes 8192 22))
                       (b-s2 (%make-slab-bytes 8192 33))
                       (slabs-101 (list (cons "s0" b-s0) (cons "s1" b-s1) (cons "s2" b-s2)))
                       (rep1 (capacity-rebalance-stream! coord "tenant-gold" 101 did-a slabs-101
                               delta-load: 15)))
                  (must (.@ rep1 ok) "local hot-to-cool rebalance ok" (.@ rep1 reason))
                  (must (string=? (.@ rep1 target_did) did-b)
                        "selected Cool Standby B (excluded Byzantine M at 5% load!)")
                  (must (not (.@ rep1 cross_bridge)) "local rebalance did not cross bridge")
                  (must (= (.@ rep1 slabs_skipped) 2) "skipped 2 warm prefix slabs on B")
                  (must (= (.@ rep1 slabs_migrated) 1) "migrated 1 missing delta slab s2")
                  (must (= (.@ rep1 bytes_saved) 16384) "saved 16384 bytes via warm dedup")
                  (must (= (.@ rep1 bytes_sent) 8192) "sent 8192 delta bytes over Bit-31")
                  (must (.@ rep1 zero_slab_loss) "zero slab loss verified")
                  (must (= (capacity-peer-utilization-pct coord did-a) 70) "Host A cooled 85 -> 70")
                  (must (= (capacity-peer-utilization-pct coord did-b) 30) "Host B warmed 15 -> 30")
                  ;; Verify real Bit-31 mTLS byte parity on Host B!
                  (must (disagg-worker-wait-prefixes! wk-b '("s2"))
                        "Host B received delta slab s2 over live Bit-31 mTLS lanes")
                  (let ((rx-s2 (disagg-worker-prefix-bytes wk-b "s2")))
                    (must (and rx-s2 (%u8vector-equal? rx-s2 b-s2))
                          "exact 8192-byte parity on Host B for s2"))

                  ;; ----------------------------------------------------------
                  ;; 5. Cross-Bridge Tidal Spillover (A -> Bridged Foreign C)
                  ;;    + `defederated-sovereign` 0-Byte Containment
                  ;; ----------------------------------------------------------
                  (capacity-update-peer-load! coord did-a 85)
                  (capacity-update-peer-load! coord did-b 80) ;; local pool now hot!
                  (let* ((c-b0 (%make-slab-bytes 4096 44))
                         (c-b1 (%make-slab-bytes 4096 55))
                         (c-b2 (%make-slab-bytes 4096 66))
                         (slabs-102 (list (cons "b0" c-b0) (cons "b1" c-b1) (cons "b2" c-b2)))
                         (rep2 (capacity-rebalance-stream! coord "tenant-gold" 102 did-a slabs-102
                                 delta-load: 10)))
                    (must (.@ rep2 ok) "cross-bridge tidal rebalance ok" (.@ rep2 reason))
                    (must (string=? (.@ rep2 target_did) did-c) "selected Bridged Foreign Host C")
                    (must (.@ rep2 cross_bridge) "marked cross_bridge = #t")
                    (must (= (.@ rep2 slabs_migrated) 3) "migrated all 3 slabs across bridge")
                    (must (.@ rep2 zero_slab_loss) "bridge rebalance zero slab loss")
                    (must (disagg-worker-wait-prefixes! wk-c '("b0" "b1" "b2"))
                          "Foreign Host C received all 3 slabs over Bit-31 mTLS lanes")
                    (must (%u8vector-equal? (disagg-worker-prefix-bytes wk-c "b2") c-b2)
                          "exact byte parity on Foreign Host C for b2")

                    ;; Detach into `defederated-sovereign` -> 0-byte foreign containment!
                    (capacity-update-peer-load! coord did-a 85)
                    (ensemble-defederate! ov-p "sovereign-rebalance-isolation")
                    (let* ((c-before (disagg-worker-rx-slabs wk-c))
                           (slabs-103 (list (cons "d0" (%make-slab-bytes 4096 77))))
                           (rep-defed (capacity-rebalance-stream! coord "tenant-gold" 103 did-a slabs-103))
                           (c-after  (disagg-worker-rx-slabs wk-c)))
                      (must (not (.@ rep-defed ok)) "defederated foreign rebalance blocked")
                      (must (string=? (.@ rep-defed reason) "defederated-sovereign-rebalance-blocked")
                            "defederated reason matches")
                      (must (= (.@ rep-defed bytes_sent) 0) "0 bytes sent under defederated-sovereign")
                      (must (= (.@ rep-defed rollback_bytes) 0) "0 B SRFI-226 rollback")
                      (must (= (- c-after c-before) 0) "0 slabs leaked to Foreign Host C")

                      ;; Re-federate and run Closed-Loop Domain 10 Evolution + Live mTLS Wire Sync!
                      (ensemble-refederate! ov-p "cluster-alpha")
                      (let ((esum (capacity-evolve-from-telemetry!
                                    coord reg-p
                                    target-id: "capacity-rebalance-default"
                                    snapshot-path: "/tmp/w17_capacity_rebalance_live.json"
                                    sync-wire-nodes: (list wn-b))))
                        (must (.@ esum ok) "closed-loop Domain 10 evolution ok")
                        (must (>= (.@ esum sealed_rejects) 1) "sealed rejects >= 1")
                        (must (= (.@ esum rollback_bytes) 0) "evolution rollback_bytes = 0")
                        (must (= (.@ esum wire_sync_promoted) 1)
                              "Standby B promoted evolved Domain 10 champion over live mTLS wire")
                        (let ((b-champ (lineage-registry-active-proto reg-b "capacity-rebalance-default")))
                          (must (string=? (.@ b-champ policy_name) (.@ esum rebalance_policy_name))
                                "Standby B registry matches Coordinator P evolved Domain 10 champion"))

                        ;; Release tenant streams cleanly
                        (capacity-release-tenant-stream! coord "tenant-gold" 101 24576)
                        (capacity-release-tenant-stream! coord "tenant-gold" 102 12288)
                        (capacity-release-tenant-stream! coord "tenant-gold" 103 12288)
                        (must (= (.@ (capacity-tenant-contract coord "tenant-gold") active_streams) 0)
                              "gold tenant quota cleanly released to 0")

                        (display
                          (string-append
                            "[EVOLUTION-CAPACITY-REBALANCE-W17] OK"
                            " | d10_pol=" (.@ esum rebalance_policy_name)
                            " | bp_drops=" (number->string (capacity-backpressure-drops coord))
                            " | rev_drops=" (number->string (capacity-revoked-drops coord))
                            " | xt_drops=" (number->string (capacity-cross-tenant-drops coord))
                            " | r1_skip=" (number->string (.@ rep1 slabs_skipped))
                            " | r1_mig=" (number->string (.@ rep1 slabs_migrated))
                            " | r1_saved_b=" (number->string (.@ rep1 bytes_saved))
                            " | r2_bridge=" (if (.@ rep2 cross_bridge) "#t" "#f")
                            " | r2_mig=" (number->string (.@ rep2 slabs_migrated))
                            " | defed_leaked=" (number->string (- c-after c-before))
                            " | sealed_rej=" (number->string (.@ esum sealed_rejects))
                            " | wire_prom=" (number->string (.@ esum wire_sync_promoted))
                            " | rb_bytes=0\n"))))))))
            (lambda ()
              (disagg-worker-stop! wk-p)
              (disagg-worker-stop! wk-a)
              (disagg-worker-stop! wk-b)
              (disagg-worker-stop! wk-c)
              (disagg-worker-stop! wk-m)
              (ensemble-wire-stop! wn-p)
              (ensemble-wire-stop! wn-b)
              (with-catch void (lambda () (ensemble-host-close! host-p)))
              (with-catch void (lambda () (ensemble-host-close! host-a)))
              (with-catch void (lambda () (ensemble-host-close! host-b)))
              (with-catch void (lambda () (ensemble-host-close! host-c)))
              (with-catch void (lambda () (ensemble-host-close! host-m)))
              (with-catch void (lambda () (CapabilityContext-close cap-p)))
              (with-catch void (lambda () (CapabilityContext-close cap-a)))
              (with-catch void (lambda () (CapabilityContext-close cap-b)))
              (with-catch void (lambda () (CapabilityContext-close cap-c)))
              (with-catch void (lambda () (CapabilityContext-close cap-m)))
              (with-catch void (lambda () (CapabilityContext-close rcap))))))))))

(run-capacity-rebalance-suite!)
