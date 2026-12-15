;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 5-Host Encrypted mTLS 1.3 + Bit-31 Verification Suite (RT-10 / Wave-20):
;;;   Cross-Domain Meta-Governance & Federated SLA Self-Healing Orchestration
;;;   (`runtime/evolution/federation-meta-governance.ss`, Domain 13).
;;;
;;; Verifies end-to-end across 5 live loopback mTLS 1.3 hosts:
;;;   Host P (Meta-Governor Coordinator + Prefill/Verify, cluster-alpha)
;;;   Host A (Hot Decode / Draft Node, cluster-alpha)
;;;   Host B (Cool Prewarmed Standby Decode + Sync Target, cluster-alpha)
;;;   Host C (Bridged Foreign Sub-Cluster Host, cluster-beta)
;;;   Host M (Byzantine Attacker Host, cluster-alpha)
;;;
;;; Scenarios:
;;;   1. Domain 13 (`EvolvableFederationMetaGovernancePolicy.`) online evolution
;;;      + SRFI-226 `0`-byte sealed-slot tamper rejection across all 10 invariants;
;;;   2. Simultaneous Compound Incident #1 (Hot-Prefix SLA Breach + Byzantine
;;;      Host M Poisoning): single orchestrated call quarantines M + revokes UCAN
;;;      + physically disconnects M over live mTLS + pre-stages delta Bit-31 slabs
;;;      (Hot A -> Standby B with warm dedup + exact byte parity + zero slab loss)
;;;      + restores tenant SLA;
;;;   3. Zero-Trust SRFI-226 `0`-byte gates: unilateral seal override attempt,
;;;      quarantined coordinator trigger, and cross-tenant SLA bleed rejection;
;;;   4. Simultaneous Compound Incident #2 (2nd Byzantine surge reaching
;;;      `byzantine_defed_threshold`): automatically trips `defederated-sovereign`,
;;;      proves `0` foreign slabs leaked to Bridged Host C while defederated,
;;;      blocks unsafe restoration if uncontained attacker exists, then executes
;;;      clean `meta-governor-restore-federation!` once threats are contained;
;;;   5. Coordinated Multi-Domain Co-Evolution (Domain 13 + Domain 11 Prefix
;;;      Directory + Domain 12 Speculative Mesh) + live mTLS `IHave -> IWant -> Delta`
;;;      champion promotion onto Standby Host B.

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
        :tao3k/kontinuum/reasoning/evolution/speculative-mesh
        :tao3k/kontinuum/reasoning/evolution/federation-meta-governance
        :std/sync/atomic)

(def (must ok msg . extra)
  (unless ok (error (string-append "META-GOVERNANCE ASSERT FAILED: " msg) extra)))

(def %pass (string->utf8 "kontinuum-meta-governance-w20-pass"))

(def (%mk-hash pairs)
  (let ((h (make-hash-table)))
    (for-each (lambda (p) (hash-put! h (car p) (cdr p))) pairs)
    h))

(def (%make-slab-bytes len seed)
  (let ((v (make-u8vector len 0)))
    (let lp ((i 0))
      (when (< i len)
        (u8vector-set! v i (modulo (+ seed (* i 17)) 251))
        (lp (+ i 1))))
    v))

(def (%u8vector-equal? a b)
  (and (u8vector? a) (u8vector? b)
       (= (u8vector-length a) (u8vector-length b))
       (let lp ((i 0))
         (cond
          ((>= i (u8vector-length a)) #t)
          ((= (u8vector-ref a i) (u8vector-ref b i)) (lp (+ i 1)))
          (else #f)))))

(def (make-mtls-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (make-meta-wire-oracle)
  (let ((calls (make-atomic-box 0)))
    (values
      (lambda (_tid cand)
        (atomic-box-set! calls (+ (atomic-box-ref calls) 1))
        (let* ((mtls?   (.@ cand require_mtls_meta_control))
               (ucan?   (.@ cand require_ucan_meta_authority))
               (no-ovr? (.@ cand forbid_unilateral_seal_override))
               (no-q?   (.@ cand forbid_quarantined_coordinator))
               (no-df?  (.@ cand forbid_defederated_sla_export))
               (no-xt?  (.@ cand forbid_cross_tenant_sla_bleed))
               (ok?     (and mtls? ucan? no-ovr? no-q? no-df? no-xt?
                             (= (.@ cand max_healing_slab_loss) 0)
                             (= (.@ cand require_parity_pct) 100)
                             (= (.@ cand max_drift_ppm) 0)))
               (spd     (+ 1750 (* (- 5 (.@ cand byzantine_defed_threshold)) 85)
                           (* (.@ cand cross_bridge_sla_reserve_pct) 6))))
          (.o score_milli:   (+ spd 380)
              speedup_milli: spd
              accept_pct:    97
              parity_pct:    100
              drift_ppm:     0
              peak_phys_mb:  272
              peak_mtl_mb:   0
              nan_inf:       0
              extra_ok:      ok?
              extra_reason:  (if ok? "ok" "meta-wire-oracle-invariant-breach"))))
      calls)))

(def (run-federation-meta-governance-suite!)
  ;; --------------------------------------------------------------------------
  ;; 1. Domain 13 (`EvolvableFederationMetaGovernancePolicy.`) Evolution + Seal
  ;; --------------------------------------------------------------------------
  (let-values (((msum mchamp _mhist)
                (evolution-evolve-federation-meta-governance-policy!
                  snapshot-path:       "/tmp/w20_meta_gov_step1.json"
                  incidents-handled:   2
                  byzantine-contained: 2
                  slabs-healed:        2
                  defederated-trips:   1)))
    (must (>= (.@ msum generations_run) 2) "d13 evolved >= 2 gens")
    (must (>= (.@ msum sealed_slot_rejects) 1) "d13 sealed reject proven")
    (must (= (.@ msum rollback_bytes) 0) "d13 0-byte SRFI-226 rollback")
    (must (not (string=? (.@ mchamp policy_name) "meta-gov-pol-base"))
          "Domain 13 champion improved over base")
    (must (= (.@ mchamp byzantine_defed_threshold) 2) "d13 sweet-spot threshold=2")
    (for-each
      (lambda (slot-pair)
        (let-values (((ok? _c _r sealed?)
                      (evolution-derive-checked-child mchamp (%mk-hash (list slot-pair)))))
          (must (and (not ok?) sealed?) "sealed meta-governance slot rejected" slot-pair)))
      '(("require_mtls_meta_control" . #f)
        ("require_ucan_meta_authority" . #f)
        ("forbid_unilateral_seal_override" . #f)
        ("forbid_quarantined_coordinator" . #f)
        ("forbid_defederated_sla_export" . #f)
        ("forbid_cross_tenant_sla_bleed" . #f)
        ("max_healing_slab_loss" . 1)
        ("require_parity_pct" . 95)
        ("max_drift_ppm" . 15)
        ("max_phys_mb" . 2048)))

    ;; ------------------------------------------------------------------------
    ;; 2. Boot 5 REAL Encrypted mTLS 1.3 + Ed25519 DID + UCAN Hosts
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
                   ((eval-p _cp) (make-meta-wire-oracle))
                   ((eval-b _cb) (make-meta-wire-oracle)))
        ;; Seed BOTH Meta-Governance registries with base prototype so
        ;; Step 6 co-evolution promotes a strictly-better champion over mTLS!
        (let* ((m-seeds (list (cons "federation-meta-governance-default"
                                    EvolvableFederationMetaGovernancePolicy.)))
               (d-seeds (list (cons "prefix-directory-default"
                                    EvolvablePrefixDirectoryPolicy.)))
               (s-seeds (list (cons "speculative-mesh-default"
                                    EvolvableSpeculativeMeshPolicy.)))
               (meta-reg-p (make-lineage-registry "meta-reg-p"
                                                  FederationMetaGovernancePolicySpec m-seeds))
               (meta-reg-b (make-lineage-registry "meta-reg-b"
                                                  FederationMetaGovernancePolicySpec m-seeds))
               (dir-reg-p  (make-lineage-registry "dir-reg-p"
                                                  PrefixDirectoryPolicySpec d-seeds))
               (mesh-reg-p (make-lineage-registry "mesh-reg-p"
                                                  SpeculativeMeshPolicySpec s-seeds))
               (ov-p  (make-ensemble-overlay meta-reg-p
                                             node-id: did-p subcluster-id: "cluster-alpha"))
               (ov-b  (make-ensemble-overlay meta-reg-b
                                             node-id: did-b subcluster-id: "cluster-alpha"))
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
               (dir-p (make-prefix-directory
                        host-p wk-p wn-p ov-p led-p
                        disagg-policy:    dpol-2
                        local-subcluster: "cluster-alpha"))
               (mesh-p (make-speculative-mesh
                         host-p wn-p ov-p led-p
                         local-subcluster: "cluster-alpha"))
               (gov-p  (make-federation-meta-governor
                         host-p wn-p ov-p led-p
                         policy:           mchamp
                         prefix-directory: dir-p
                         speculative-mesh: mesh-p
                         disagg-worker:    wk-p
                         disagg-policy:    dpol-2
                         local-subcluster: "cluster-alpha")))
          (ensemble-wire-install-local-lease! wn-p l-p)
          (ensemble-wire-install-local-lease! wn-b l-b)
          (ensemble-bridge-subclusters! ov-p "cluster-beta" #t)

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

                ;; Register peers in Prefix Directory & Speculative Mesh
                (prefix-directory-register-peer!
                  dir-p did-a "cluster-alpha" role: "decode"
                  load: 92 max-batch-cap: 100 rtt-ms: 4
                  warm-keys: '("meta-slab-0" "meta-slab-1" "meta-slab-2"))
                (prefix-directory-register-peer!
                  dir-p did-b "cluster-alpha" role: "decode"
                  load: 15 max-batch-cap: 100 rtt-ms: 6
                  warm-keys: '("meta-slab-0"))
                (prefix-directory-register-peer!
                  dir-p did-c "cluster-beta" role: "decode"
                  load: 10 max-batch-cap: 100 rtt-ms: 18
                  warm-keys: '())
                (prefix-directory-advertise!
                  dir-p "pfx:tenant-alpha:hot" "sha256:hot-alpha" "tenant-alpha"
                  did-a "cluster-alpha" timestamp-ms: 1000)

                (speculative-mesh-register-node!
                  mesh-p did-p "cluster-alpha" "verify"
                  tenant-id: "*" load: 12 max-batch-cap: 64 rtt-ms: 1
                  draft-speed-toks: 60 verify-speed-toks: 220 accept-rate-pct: 95)
                (speculative-mesh-register-node!
                  mesh-p did-a "cluster-alpha" "draft"
                  tenant-id: "tenant-alpha" load: 8 max-batch-cap: 64 rtt-ms: 2
                  draft-speed-toks: 280 verify-speed-toks: 60 accept-rate-pct: 90)
                (speculative-mesh-register-node!
                  mesh-p did-b "cluster-alpha" "hybrid"
                  tenant-id: "*" load: 18 max-batch-cap: 64 rtt-ms: 3
                  draft-speed-toks: 190 verify-speed-toks: 160 accept-rate-pct: 85)

                ;; Record baseline speculative verification telemetry
                (let* ((toks '(101 202 303 404 505 606))
                       (dig  (speculative-batch-digest "b-base" "tenant-alpha" did-a toks))
                       (vrep (speculative-mesh-verify-batch!
                               mesh-p "tenant-alpha" "b-base" did-a did-p toks toks dig)))
                  (must (.@ vrep ok) "baseline draft verify ok")
                  (must (.@ vrep zero_token_divergence) "baseline zero token divergence"))

                ;; Register tenant SLAs on Meta-Governor
                (meta-governor-register-tenant-sla!
                  gov-p "tenant-alpha" did-a tail-budget-ms: 50)
                (meta-governor-register-tenant-sla!
                  gov-p "tenant-beta" did-b tail-budget-ms: 60)

                ;; ------------------------------------------------------------
                ;; 3. Compound Incident #1 — Simultaneous Hot-Prefix SLA Breach
                ;;    + Byzantine Host M Poisoning
                ;; ------------------------------------------------------------
                (let* ((s0 (%make-slab-bytes 4096 11))
                       (s1 (%make-slab-bytes 4096 22))
                       (s2 (%make-slab-bytes 4096 33))
                       (slabs (list (cons "meta-slab-0" s0)
                                    (cons "meta-slab-1" s1)
                                    (cons "meta-slab-2" s2)))
                       (inc1 (meta-governor-handle-compound-incident!
                               gov-p "inc-compound-1" "tenant-alpha" did-a
                               observed-tail-ms:   145
                               byzantine-peers:    (list (list did-m "cluster-alpha"
                                                               "byzantine-draft-poison-surge"))
                               hotspot-prefix-key: "pfx:tenant-alpha:hot"
                               hotspot-source-did: did-a
                               hotspot-stream-id:  901
                               hotspot-slabs:      slabs
                               now-ms:             1200)))
                  (must (.@ inc1 ok) "inc1 self-healing succeeded" (.@ inc1 reason))
                  (must (string=? (.@ inc1 severity) "critical-compound") "inc1 critical-compound")
                  (must (= (.@ inc1 byzantine_peers_contained) 1) "inc1 contained 1 byzantine peer")
                  (must (= (.@ inc1 slabs_healed) 2) "inc1 staged 2 delta slabs (skipped warm slab-0)")
                  (must (= (.@ inc1 slabs_skipped_warm) 1) "inc1 skipped 1 prewarmed slab")
                  (must (.@ inc1 zero_slab_loss) "inc1 zero slab loss")
                  (must (.@ inc1 sla_restored) "inc1 sla restored")
                  (must (not (.@ inc1 defederated_tripped)) "inc1 below threshold (1 < 2)")
                  (must (= (.@ inc1 rollback_bytes) 0) "inc1 0 rollback bytes")
                  (must (not (gossip-peer-admitted? led-p did-m)) "Host M quarantined in ledger")
                  (must (ensemble-wire-did-revoked? wn-p did-m) "Host M UCAN DID revoked")
                  (must (disagg-worker-wait-prefixes! wk-b '("meta-slab-1" "meta-slab-2"))
                        "Standby B received Bit-31 delta slabs")
                  (must (%u8vector-equal? (disagg-worker-prefix-bytes wk-b "meta-slab-1") s1)
                        "Standby B exact slab-1 byte parity")
                  (must (%u8vector-equal? (disagg-worker-prefix-bytes wk-b "meta-slab-2") s2)
                        "Standby B exact slab-2 byte parity")

                  ;; ----------------------------------------------------------
                  ;; 4. Zero-Trust SRFI-226 `0`-Byte Guards
                  ;; ----------------------------------------------------------
                  (let ((ovr (meta-governor-handle-compound-incident!
                               gov-p "inc-seal-ovr" "tenant-alpha" did-a
                               observed-tail-ms: 160
                               tamper-seal-attempt: #t)))
                    (must (not (.@ ovr ok)) "seal override rejected")
                    (must (string=? (.@ ovr reason) "unilateral-seal-override-forbidden")
                          "seal override exact reason")
                    (must (= (.@ ovr rollback_bytes) 0) "seal override 0-byte rollback"))

                  (let ((qtr (meta-governor-handle-compound-incident!
                               gov-p "inc-quar-trig" "tenant-alpha" did-m
                               observed-tail-ms: 150)))
                    (must (not (.@ qtr ok)) "quarantined coordinator rejected")
                    (must (string=? (.@ qtr reason) "quarantined-coordinator-forbidden")
                          "quarantined coordinator exact reason")
                    (must (= (.@ qtr rollback_bytes) 0) "quarantined coordinator 0-byte rollback"))

                  (let ((xt (meta-governor-handle-compound-incident!
                              gov-p "inc-xtenant" "tenant-alpha" did-b
                              observed-tail-ms: 150)))
                    (must (not (.@ xt ok)) "cross-tenant bleed rejected")
                    (must (string=? (.@ xt reason) "cross-tenant-sla-bleed-forbidden")
                          "cross-tenant exact reason")
                    (must (= (.@ xt rollback_bytes) 0) "cross-tenant 0-byte rollback"))

                  ;; ----------------------------------------------------------
                  ;; 5. Compound Incident #2 — 2nd Byzantine Surge -> Auto
                  ;;    Sovereign Defederation (`0` foreign slabs) + Clean Restore
                  ;; ----------------------------------------------------------
                  (let* ((rogue-did "did:kontinuum:rogue-foreign-2")
                         (c-before  (disagg-worker-rx-slabs wk-c))
                         (inc2 (meta-governor-handle-compound-incident!
                                 gov-p "inc-compound-2" "tenant-alpha" did-a
                                 observed-tail-ms: 120
                                 byzantine-peers:  (list (list rogue-did "cluster-beta"
                                                               "cross-bridge-byzantine-flood"))
                                 now-ms:           1400)))
                    (must (.@ inc2 ok) "inc2 handled cleanly")
                    (must (.@ inc2 defederated_tripped) "inc2 tripped defederated-sovereign")
                    (must (string=? (.@ (ensemble-overlay-status ov-p) lifecycle_state)
                                    "defederated-sovereign")
                          "overlay now defederated-sovereign")
                    (let ((def-exp (meta-governor-handle-compound-incident!
                                     gov-p "inc-defed-exp" "tenant-alpha" did-a
                                     observed-tail-ms: 110
                                     allow-foreign-export: #t)))
                      (must (not (.@ def-exp ok)) "defederated export blocked")
                      (must (string=? (.@ def-exp reason) "defederated-sla-export-forbidden")
                            "defederated export exact reason")
                      (must (= (.@ def-exp rollback_bytes) 0) "defederated export 0-byte rollback")
                      (must (= (- (disagg-worker-rx-slabs wk-c) c-before) 0)
                            "Foreign Host C received 0 leaked slabs"))

                    ;; Unsafe restore refused when an uncontained peer is flagged
                    (let ((bad-rst (meta-governor-restore-federation!
                                     gov-p verify-peer-dids: (list did-a))))
                      (must (not (.@ bad-rst ok)) "unsafe restore blocked")
                      (must (= (.@ bad-rst active_byzantine_peers) 1) "1 uncontained peer reported")
                      (must (= (.@ bad-rst rollback_bytes) 0) "unsafe restore 0-byte rollback"))

                    ;; Clean restoration once all Byzantine attackers are contained
                    (let ((ok-rst (meta-governor-restore-federation!
                                    gov-p
                                    subcluster-id:    "cluster-alpha"
                                    verify-peer-dids: (list did-m rogue-did)
                                    reopen-bridges:   '("cluster-beta"))))
                      (must (.@ ok-rst ok) "clean refederation restored")
                      (must (string=? (.@ ok-rst current_lifecycle) "federated")
                            "overlay restored to federated")
                      (must (= (.@ ok-rst rollback_bytes) 0) "restore 0-byte rollback")))

                  ;; ----------------------------------------------------------
                  ;; 6. Coordinated Multi-Domain Co-Evolution (D13 + D11 + D12)
                  ;;    + Live mTLS `IHave -> IWant -> Delta` Wire Sync to Host B
                  ;; ----------------------------------------------------------
                  (let ((coev (meta-governor-co-evolve!
                                gov-p meta-reg-p
                                snapshot-path:      "/tmp/w20_meta_gov_live.json"
                                dir-registry:       dir-reg-p
                                dir-snapshot-path:  "/tmp/w20_dir_live.json"
                                mesh-registry:      mesh-reg-p
                                mesh-snapshot-path: "/tmp/w20_mesh_live.json"
                                sync-wire-nodes:    (list wn-b))))
                    (must (.@ coev ok) "co-evolution succeeded" (.@ coev reason))
                    (must (= (.@ coev sub_domains_evolved) 2) "coupled D11 + D12 co-evolved")
                    (must (>= (.@ coev sealed_rejects) 3) "all 3 domains verified sealed rejects")
                    (must (= (.@ coev rollback_bytes) 0) "co-evolution 0-byte rollback")
                    (must (>= (.@ coev wire_sync_promoted) 1)
                          "Standby Host B promoted evolved D13 champion over live mTLS")
                    (display
                      (string-append
                        "[EVOLUTION-META-GOVERNANCE-W20] OK"
                        " | d13_pol=" (.@ coev meta_policy_name)
                        " | sub_ev=" (number->string (.@ coev sub_domains_evolved))
                        " | byz_c=" (number->string (meta-governor-byzantine-contained gov-p))
                        " | healed=" (number->string (meta-governor-slabs-healed gov-p))
                        " | def_trips=" (number->string (meta-governor-defederated-trips gov-p))
                        " | xt_d=" (number->string (meta-governor-cross-tenant-drops gov-p))
                        " | q_d=" (number->string (meta-governor-quarantine-drops gov-p))
                        " | ovr_d=" (number->string (meta-governor-seal-override-drops gov-p))
                        " | def_d=" (number->string (meta-governor-defederated-drops gov-p))
                        " | sealed_rej=" (number->string (.@ coev sealed_rejects))
                        " | wire_prom=" (number->string (.@ coev wire_sync_promoted))
                        " | rb_bytes=" (number->string (.@ coev rollback_bytes))
                        "\n"))))))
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

(run-federation-meta-governance-suite!)
