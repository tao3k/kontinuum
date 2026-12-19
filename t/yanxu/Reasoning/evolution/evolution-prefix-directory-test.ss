;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 5-Host mTLS 1.3 + Parallel Bit-31 Data-Lane Hierarchical Prefix
;;; Directory Index & Global Speculative Routing Evolution Suite
;;; (`t/yanxu/Runtime/evolution-prefix-directory-test.ss`).
;;;
;;; Verifies Wave-18 / RT-8 end-to-end in 100% Gerbil Scheme over REAL encrypted
;;; loopback `:std/ensemble/network` hosts and parallel Bit-31 data lanes with
;;; ZERO C ABI, ZERO FFI, and ZERO HTTP:
;;;   1. Domain 11 (`EvolvablePrefixDirectoryPolicy.`) evolution + SRFI-226
;;;      `0`-byte rejection of tampering across all 10 sealed invariants.
;;;   2. Two-tier hierarchical prefix directory (`Local` + `Cross-Bridge`):
;;;      quarantined/UCAN-revoked Byzantine advertisement drop (`0 B`),
;;;      unbridged foreign advertisement rejection, cross-tenant lookup &
;;;      staging rejection (`0 B`), and bounded TTL stale eviction.
;;;   3. O(1) bounded-fanout speculative lookup + hotspot detection
;;;      (`hit_count >= hotspot_replica_threshold`) triggering live Bit-31 mTLS
;;;      replica pre-staging (`Hot A -> Cool Standby B`) with warm deduplication
;;;      (`1` skipped, `2` staged, `8192 B` saved, exact byte parity,
;;;      `zero_slab_loss = #t`) + automatic offload routing to Standby B.
;;;   4. Cross-bridge hotspot pre-staging (`-> Bridged Foreign C`, `3` slabs,
;;;      exact byte parity) + `defederated-sovereign` `0`-byte containment
;;;      (`0` foreign lookups, `0` foreign slabs leaked).
;;;   5. Closed-loop Domain 11 telemetry evolution + live mTLS
;;;      `IHAVE -> IWANT -> DELTA` promotion to Standby Host B.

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
        :tao3k/kontinuum/reasoning/evolution/prefix-directory
        :std/sync/atomic)

(def (must ok msg . extra)
  (unless ok (error (string-append "PREFIX-DIRECTORY ASSERT FAILED: " msg) extra)))

(def %pass (string->utf8 "kontinuum-prefix-directory-w18-pass"))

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

(def (make-directory-wire-oracle)
  (let ((calls (make-atomic-box 0)))
    (values
      (lambda (_tid cand)
        (atomic-box-set! calls (+ (atomic-box-ref calls) 1))
        (let* ((mtls?   (.@ cand require_mtls_directory))
               (ucan?   (.@ cand require_ucan_directory_write))
               (dig?    (.@ cand require_prefix_digest))
               (no-q?   (.@ cand forbid_quarantined_advertisement))
               (no-df?  (.@ cand forbid_defederated_export))
               (no-xt?  (.@ cand forbid_cross_tenant_index_leak))
               (loss    (.@ cand max_staging_loss_slabs))
               (ok?     (and mtls? ucan? dig? no-q? no-df? no-xt? (= loss 0)))
               (spd     (+ 1750 (* (.@ cand directory_fanout_limit) 90))))
          (.o score_milli: (+ spd 360)
              speedup_milli: spd
              accept_pct: 97
              parity_pct: 100
              drift_ppm: 0
              peak_phys_mb: 256
              peak_mtl_mb: 0
              nan_inf: 0
              extra_ok: ok?
              extra_reason: (if ok? "ok" "directory-wire-oracle-invariant-breach"))))
      calls)))

(def (run-prefix-directory-suite!)
  ;; --------------------------------------------------------------------------
  ;; 1. Domain 11 (`EvolvablePrefixDirectoryPolicy.`) Evolution + SRFI-226 Seal
  ;; --------------------------------------------------------------------------
  (let-values (((dsum dchamp _dhist)
                (evolution-evolve-prefix-directory-policy!
                  snapshot-path: "/tmp/w18_prefix_directory_policy.json"
                  lookup-hits: 6
                  stale-evicts: 2
                  slabs-staged: 4
                  bytes-saved: 8192)))
    (must (>= (.@ dsum generations_run) 2) "directory policy evolved >= 2 gens")
    (must (>= (.@ dsum sealed_slot_rejects) 1) "directory policy sealed reject proven")
    (must (= (.@ dsum rollback_bytes) 0) "directory evolution 0-byte SRFI-226 rollback")
    (must (not (string=? (.@ dchamp policy_name) "prefix-directory-base"))
          "Domain 11 champion improved over base")
    (must (.@ dchamp require_mtls_directory) "require_mtls_directory sealed #t")
    (must (.@ dchamp require_ucan_directory_write) "require_ucan_directory_write sealed #t")
    (must (.@ dchamp require_prefix_digest) "require_prefix_digest sealed #t")
    (must (.@ dchamp forbid_quarantined_advertisement) "forbid_quarantined_advertisement sealed #t")
    (must (.@ dchamp forbid_defederated_export) "forbid_defederated_export sealed #t")
    (must (.@ dchamp forbid_cross_tenant_index_leak) "forbid_cross_tenant_index_leak sealed #t")
    (must (= (.@ dchamp max_staging_loss_slabs) 0) "max_staging_loss_slabs sealed 0")
    (for-each
      (lambda (slot-pair)
        (let-values (((ok? _c _r sealed?)
                      (evolution-derive-checked-child dchamp (%mk-hash (list slot-pair)))))
          (must (and (not ok?) sealed?) "sealed directory slot rejected" slot-pair)))
      '(("require_mtls_directory" . #f)
        ("require_ucan_directory_write" . #f)
        ("require_prefix_digest" . #f)
        ("forbid_quarantined_advertisement" . #f)
        ("forbid_defederated_export" . #f)
        ("forbid_cross_tenant_index_leak" . #f)
        ("max_staging_loss_slabs" . 2)
        ("require_parity_pct" . 90)
        ("max_drift_ppm" . 20)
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
                   ((eval-p _cp) (make-directory-wire-oracle))
                   ((eval-b _cb) (make-directory-wire-oracle)))
        (let* ((seeds (list (cons "prefix-directory-default" EvolvablePrefixDirectoryPolicy.)))
               (reg-p (make-lineage-registry "reg-p" PrefixDirectoryPolicySpec seeds))
               (reg-b (make-lineage-registry "reg-b" PrefixDirectoryPolicySpec seeds))
               (ov-p  (make-ensemble-overlay reg-p node-id: did-p subcluster-id: "cluster-alpha"))
               (ov-b  (make-ensemble-overlay reg-b node-id: did-b subcluster-id: "cluster-alpha"))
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
               (dir   (make-prefix-directory
                        host-p wk-p wn-p ov-p led-p
                        directory-policy: dchamp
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

                ;; Quarantine & UCAN-revoke Byzantine Host M (bait: lowest load 5%)
                (gossip-ledger-apply-penalty! led-p did-m "cluster-alpha" -500)
                (ensemble-wire-revoke-did! wn-p did-m reason: "byzantine-prefix-advertiser")
                (must (not (gossip-peer-admitted? led-p did-m)) "M must be quarantined")

                ;; Register Decode peers in prefix directory
                (prefix-directory-register-peer! dir did-a "cluster-alpha"
                  role: "decode" load: 80 max-batch-cap: 100
                  warm-keys: '("pfx-sys-hot:s0" "pfx-sys-hot:s1" "pfx-sys-hot:s2") rtt-ms: 4)
                (prefix-directory-register-peer! dir did-b "cluster-alpha"
                  role: "decode" load: 15 max-batch-cap: 100
                  warm-keys: '("pfx-sys-hot:s0") rtt-ms: 5)
                (prefix-directory-register-peer! dir did-c "cluster-beta"
                  role: "decode" load: 10 max-batch-cap: 100 warm-keys: '() rtt-ms: 12)
                (prefix-directory-register-peer! dir did-m "cluster-alpha"
                  role: "decode" load: 5  max-batch-cap: 100 warm-keys: '() rtt-ms: 1)

                ;; ------------------------------------------------------------
                ;; 3. Zero-Trust Advertisement, Bridge Gate & Tenant Isolation
                ;; ------------------------------------------------------------
                (let-values (((ok-m rsn-m)
                              (prefix-directory-advertise!
                                dir "pfx-sys-hot" "sha256:fake" "tenant-alpha"
                                did-m "cluster-alpha" timestamp-ms: 1000)))
                  (must (not ok-m) "quarantined M advertise rejected")
                  (must (string=? rsn-m "advertiser-quarantined-or-revoked")
                        "quarantined advertise reason"))

                (let-values (((ok-a1 rsn-a1)
                              (prefix-directory-advertise!
                                dir "pfx-sys-hot" "sha256:sys-hot-v1" "tenant-alpha"
                                did-a "cluster-alpha" timestamp-ms: 1000))
                             ((ok-a2 _rsn-a2)
                              (prefix-directory-advertise!
                                dir "pfx-ephemeral" "sha256:eph-v1" "tenant-alpha"
                                did-a "cluster-alpha" timestamp-ms: 1000)))
                  (must (and ok-a1 ok-a2) "local A advertisements succeed")
                  (must (string=? rsn-a1 "advertised-local") "local tier tag"))

                ;; Unbridged foreign advertisement from C rejected
                (let-values (((ok-c0 rsn-c0)
                              (prefix-directory-advertise!
                                dir "pfx-foreign-shared" "sha256:for-v1" "tenant-alpha"
                                did-c "cluster-beta" timestamp-ms: 1000)))
                  (must (not ok-c0) "unbridged foreign advertise rejected")
                  (must (string=? rsn-c0 "unbridged-subcluster-advertisement")
                        "unbridged reason"))

                ;; Open explicit bridge -> C advertisement admitted into bridge tier
                (ensemble-bridge-subclusters! ov-p "cluster-beta" #t)
                (let-values (((ok-c1 rsn-c1)
                              (prefix-directory-advertise!
                                dir "pfx-foreign-shared" "sha256:for-v1" "tenant-alpha"
                                did-c "cluster-beta" timestamp-ms: 1000)))
                  (must ok-c1 "bridged foreign advertise succeeds")
                  (must (string=? rsn-c1 "advertised-bridge") "bridge tier tag"))

                ;; Cross-tenant lookup blocked at 0 B
                (let ((xt-lkp (prefix-directory-lookup!
                                dir "pfx-sys-hot" "tenant-beta" now-ms: 1050)))
                  (must (not (.@ xt-lkp found)) "cross-tenant lookup rejected")
                  (must (= (.@ xt-lkp rollback_bytes) 0) "cross-tenant lookup 0 B")
                  (must (string=? (.@ xt-lkp reason) "cross-tenant-prefix-forbidden")
                        "cross-tenant lookup reason"))

                ;; ------------------------------------------------------------
                ;; 4. Bounded TTL Stale Eviction + O(1) Hotspot Detection
                ;; ------------------------------------------------------------
                (let* ((ttl       (.@ (prefix-directory-policy dir) prefix_ttl_ms))
                       (t-refresh (+ 1000 ttl))
                       (t-evict   (+ 1000 ttl 100)))
                  ;; Refresh active prefixes; leave `pfx-ephemeral` stale at ts=1000
                  (prefix-directory-advertise!
                    dir "pfx-sys-hot" "sha256:sys-hot-v1" "tenant-alpha"
                    did-a "cluster-alpha" timestamp-ms: t-refresh)
                  (prefix-directory-advertise!
                    dir "pfx-foreign-shared" "sha256:for-v1" "tenant-alpha"
                    did-c "cluster-beta" timestamp-ms: t-refresh)
                  (let ((ev-n (prefix-directory-evict-stale! dir t-evict)))
                    (must (= ev-n 1) "exactly 1 stale prefix evicted" ev-n)
                    (must (null? (prefix-directory-entries dir "pfx-ephemeral" now-ms: t-evict))
                          "stale pfx-ephemeral removed from index"))

                  (let* ((pol    (prefix-directory-policy dir))
                         (hot-th (.@ pol hotspot_replica_threshold))
                         (fanlim (.@ pol directory_fanout_limit))
                         (last-r
                           (let lp ((i 1) (res #f))
                             (if (> i hot-th)
                               res
                               (let ((r (prefix-directory-lookup!
                                          dir "pfx-sys-hot" "tenant-alpha" now-ms: t-evict)))
                                 (must (.@ r found) "lookup hit on pfx-sys-hot")
                                 (must (string=? (.@ r target_did) did-a) "routed to A before staging")
                                 (must (<= (.@ r fanout_probed) fanlim) "bounded fanout respected")
                                 (lp (+ i 1) r))))))
                    (must (.@ last-r hotspot_detected) "hotspot detected at threshold")
                    (must (string=? (.@ last-r reason) "prefix-hit-hotspot") "hotspot reason"))

                  ;; ----------------------------------------------------------
                  ;; 5. Live Bit-31 Hotspot Replica Pre-Staging (A -> Cool B)
                  ;; ----------------------------------------------------------
                  (let* ((s0 (%make-slab-bytes 8192 11))
                         (s1 (%make-slab-bytes 8192 22))
                         (s2 (%make-slab-bytes 8192 33))
                         (slabs (list (cons "pfx-sys-hot:s0" s0)
                                      (cons "pfx-sys-hot:s1" s1)
                                      (cons "pfx-sys-hot:s2" s2))))
                    ;; Cross-tenant hotspot staging rejected at 0 B
                    (let ((xt-stg (prefix-directory-stage-hotspot!
                                    dir "pfx-sys-hot" "tenant-beta" 8000 did-a slabs
                                    now-ms: t-evict)))
                      (must (not (.@ xt-stg ok)) "cross-tenant staging rejected")
                      (must (= (.@ xt-stg rollback_bytes) 0) "cross-tenant stage 0 B")
                      (must (string=? (.@ xt-stg reason) "cross-tenant-hotspot-stage-forbidden")
                            "cross-tenant stage reason"))

                    ;; Real Bit-31 staging: A -> Cool Standby B (skips s0, streams s1+s2)
                    (let ((st1 (prefix-directory-stage-hotspot!
                                 dir "pfx-sys-hot" "tenant-alpha" 8001 did-a slabs
                                 content-digest: "sha256:sys-hot-v1"
                                 now-ms: t-evict)))
                      (must (.@ st1 ok) "local hotspot stage ok" (.@ st1 reason))
                      (must (string=? (.@ st1 replica_did) did-b)
                            "cool standby B chosen over quarantined M" (.@ st1 replica_did))
                      (must (not (.@ st1 cross_bridge)) "local subcluster stage")
                      (must (= (.@ st1 slabs_skipped) 1) "1 warm slab skipped on B")
                      (must (= (.@ st1 slabs_staged) 2) "2 delta slabs staged to B")
                      (must (= (.@ st1 bytes_saved) 8192) "8192 B saved by warm dedup")
                      (must (= (.@ st1 bytes_sent) 16384) "16384 B streamed over Bit-31")
                      (must (.@ st1 zero_slab_loss) "zero_slab_loss = #t on B")
                      (must (disagg-worker-wait-prefixes! wk-b '("pfx-sys-hot:s1" "pfx-sys-hot:s2"))
                            "B received Bit-31 slabs")
                      (must (%u8vector-equal? (disagg-worker-prefix-bytes wk-b "pfx-sys-hot:s1") s1)
                            "B slab s1 exact byte parity")
                      (must (%u8vector-equal? (disagg-worker-prefix-bytes wk-b "pfx-sys-hot:s2") s2)
                            "B slab s2 exact byte parity")

                      ;; Next lookup automatically offloads from hot A (80%) to cool B (15%)!
                      (let ((off-r (prefix-directory-lookup!
                                     dir "pfx-sys-hot" "tenant-alpha" now-ms: t-evict)))
                        (must (.@ off-r found) "post-stage lookup hit")
                        (must (string=? (.@ off-r target_did) did-b)
                              "hotspot offload routes to cool standby B" (.@ off-r target_did)))

                      ;; ------------------------------------------------------
                      ;; 6. Cross-Bridge Staging (-> C) + Defederated 0 B Seal
                      ;; ------------------------------------------------------
                      (let ((st2 (prefix-directory-stage-hotspot!
                                   dir "pfx-sys-hot" "tenant-alpha" 8002 did-a slabs
                                   content-digest: "sha256:sys-hot-v1"
                                   now-ms: t-evict)))
                        (must (.@ st2 ok) "cross-bridge hotspot stage ok" (.@ st2 reason))
                        (must (string=? (.@ st2 replica_did) did-c) "bridged foreign C selected")
                        (must (.@ st2 cross_bridge) "cross_bridge = #t")
                        (must (= (.@ st2 slabs_staged) 3) "all 3 slabs staged to cold C")
                        (must (.@ st2 zero_slab_loss) "zero_slab_loss = #t on C")
                        (must (disagg-worker-wait-prefixes!
                                wk-c '("pfx-sys-hot:s0" "pfx-sys-hot:s1" "pfx-sys-hot:s2"))
                              "C received all 3 Bit-31 slabs")
                        (must (%u8vector-equal? (disagg-worker-prefix-bytes wk-c "pfx-sys-hot:s0") s0)
                              "C slab s0 exact parity")

                        ;; Enter `defederated-sovereign`: 0 foreign lookups & 0 slabs leaked!
                        (let ((c-before (disagg-worker-rx-slabs wk-c)))
                          (ensemble-defederate! ov-p "sovereign-directory-isolation")
                          (let ((df-lkp (prefix-directory-lookup!
                                          dir "pfx-foreign-shared" "tenant-alpha" now-ms: t-evict)))
                            (must (not (.@ df-lkp found)) "defederated foreign lookup blocked")
                            (must (= (.@ df-lkp rollback_bytes) 0) "defederated lookup 0 B")
                            (must (string=? (.@ df-lkp reason) "defederated-sovereign-lookup-blocked")
                                  "defederated lookup reason"))

                          (prefix-directory-advertise!
                            dir "pfx-sovereign" "sha256:sov-v1" "tenant-alpha"
                            did-a "cluster-alpha" timestamp-ms: t-evict)
                          (prefix-directory-advertise!
                            dir "pfx-sovereign" "sha256:sov-v1" "tenant-alpha"
                            did-b "cluster-alpha" timestamp-ms: t-evict)
                          (let* ((df-stg (prefix-directory-stage-hotspot!
                                           dir "pfx-sovereign" "tenant-alpha" 8003 did-a slabs
                                           now-ms: t-evict))
                                 (c-after (disagg-worker-rx-slabs wk-c)))
                            (must (not (.@ df-stg ok)) "defederated foreign stage blocked")
                            (must (= (.@ df-stg bytes_sent) 0) "defederated stage 0 B sent")
                            (must (= (.@ df-stg rollback_bytes) 0) "defederated stage 0 B rollback")
                            (must (string=? (.@ df-stg reason) "defederated-sovereign-stage-blocked")
                                  "defederated stage reason")
                            (must (= (- c-after c-before) 0) "0 foreign slabs leaked to C")

                            ;; Re-federate & run Closed-Loop Domain 11 Evolution + Live mTLS Sync!
                            (ensemble-refederate! ov-p "cluster-alpha")
                            (let ((ev (prefix-directory-evolve-from-telemetry!
                                        dir reg-p
                                        target-id: "prefix-directory-default"
                                        snapshot-path: "/tmp/w18_dir_live_evolve.json"
                                        sync-wire-nodes: (list wn-b))))
                              (must (.@ ev ok) "closed-loop Domain 11 evolution ok")
                              (must (>= (.@ ev sealed_rejects) 1) "sealed rejects >= 1")
                              (must (= (.@ ev rollback_bytes) 0) "evolution rollback_bytes = 0")
                              (must (= (.@ ev wire_sync_promoted) 1)
                                    "Standby B promoted evolved Domain 11 champion over live mTLS wire")
                              (let ((b-active (lineage-registry-active-proto
                                                reg-b "prefix-directory-default")))
                                (must (string=? (.@ b-active policy_name)
                                                (.@ ev directory_policy_name))
                                      "Standby B registry matches Coordinator P Domain 11 champion"))

                              (display
                                (string-append
                                  "[EVOLUTION-PREFIX-DIRECTORY-W18] OK"
                                  " | d11_pol=" (.@ ev directory_policy_name)
                                  " | quar_drops=" (number->string (prefix-directory-quarantine-drops dir))
                                  " | xt_drops=" (number->string (prefix-directory-cross-tenant-drops dir))
                                  " | stale_ev=" (number->string (prefix-directory-stale-evictions dir))
                                  " | st1_skip=" (number->string (.@ st1 slabs_skipped))
                                  " | st1_stg=" (number->string (.@ st1 slabs_staged))
                                  " | st1_saved_b=" (number->string (.@ st1 bytes_saved))
                                  " | st2_bridge=" (if (.@ st2 cross_bridge) "#t" "#f")
                                  " | st2_stg=" (number->string (.@ st2 slabs_staged))
                                  " | defed_leaked=" (number->string (- c-after c-before))
                                  " | sealed_rej=" (number->string (.@ ev sealed_rejects))
                                  " | wire_prom=" (number->string (.@ ev wire_sync_promoted))
                                  " | rb_bytes=" (number->string (.@ ev rollback_bytes))
                                  "\n")))))))))))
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

(run-prefix-directory-suite!)
