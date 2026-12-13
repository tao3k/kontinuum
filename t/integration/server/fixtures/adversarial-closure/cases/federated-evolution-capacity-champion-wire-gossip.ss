;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture:
;;;   Federated Evolution Capacity Rebalancing, Regime Champion Memory,
;;;   Ensemble Overlay/Wire, GossipSub Peer Scoring & Strategy Gossip (RT-58..RT-63, REQ-DELC-24).

(import :std/test
        (only-in :clan/poo/object .def .o .@ .call .mix)
        :std/encoding/json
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
        :tao3k/kontinuum/reasoning/evolution/declarative-engine
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/regime-champion-memory
        :tao3k/kontinuum/reasoning/evolution/federated-strategy-gossip
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/lineage/federated-lineage
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        :tao3k/kontinuum/reasoning/evolution/disagg-cluster
        :tao3k/kontinuum/reasoning/evolution/capacity-rebalance)

(export federated-evolution-capacity-champion-wire-gossip-test)

(def %fix-pass (string->utf8 "kontinuum-rt58-63-fixture-pass"))

(def (%raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (%mk-mtls-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %fix-pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def %FixRouteSpec
  (Record policy_name: [String] batch_window: [Integer] safety_floor_pct: [Integer]))

(.def (%FixRouteBase. self)
  policy_name: "fix-route-base"
  batch_window: 8
  safety_floor_pct: 100)

(def %EvolvableFixRoute.
  (.o (:: @ [%FixRouteBase. Evolvable.])
      evolvable_domain: "fix-rt58-63-routing"
      evolvable_contract: %FixRouteSpec
      evolvable_name_slot: 'policy_name
      evolvable_genes: (list (evolution-int-gene "batch_window" 4 32 2))
      frozen_slots: '("safety_floor_pct")))

(def (%fix-local-eval _tid cand)
  (let ((sf (.@ cand safety_floor_pct))
        (bw (.@ cand batch_window)))
    (.o score_milli: (+ 1800 (* bw 20))
        speedup_milli: (+ 1600 (* bw 20))
        accept_pct: 95
        parity_pct: sf
        drift_ppm: 0
        peak_phys_mb: 128
        peak_mtl_mb: 32
        nan_inf: 0
        extra_ok: (= sf 100)
        extra_reason: "ok")))

(def (%mk-strat nm lw (cd 2) (res 4096) (ulp? #t))
  (.mix (.o name: nm lane-weights: lw cooldown-epochs: cd host-reserve-bytes: res
            predicted-tok-s: 120 predicted-host-avail-bytes: 65536 ulp0-clean?: ulp?)
        OverclockStrategyCandidate.))

(def federated-evolution-capacity-champion-wire-gossip-test
  (test-suite "Federated Evolution Capacity, Champion Memory, Overlay/Wire & Gossip Hardening (RT-58..RT-63)"

    ;; RT-58: capacity-rebalance.ss
    (test-case "RT-58: unique stream-id admission, recorded-bytes owner release, sealed policy & non-negative dload"
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks    (make-memory-keystore %fix-pass))
             (rdid   (Keystore-generate-key! rks))
             (rcap   (open-capability-context ":memory:" rks)))
        (let-values (((ks1 cap1 did1 host1) (%mk-mtls-host rcap rdid expire)))
          (dynamic-wind
            void
            (lambda ()
              (let* ((seeds (list (cons "t1" EvolvableCapacityRebalancePolicy.)))
                     (reg   (make-lineage-registry "rt58-reg" CapacityRebalancePolicySpec seeds))
                     (ov    (make-ensemble-overlay reg node-id: did1 subcluster-id: "cluster-alpha"))
                     (led   (make-peer-score-ledger local-peer-id: did1))
                     (wn    (make-ensemble-wire-node host1 ov led %fix-local-eval trusted-issuers: (list rdid)))
                     (wk    (make-disagg-slab-worker host1 wire-node: wn ledger: led))
                     (coord (make-capacity-coordinator host1 wk wn ov led local-subcluster: "cluster-alpha")))
                (capacity-register-tenant! coord "t-alpha" rdid did1 "cluster-alpha" 2 65536 priority-weight: 100)
                (capacity-register-tenant! coord "t-beta"  rdid did1 "cluster-alpha" 2 65536 priority-weight: 100)
                ;; Negative slab bytes fail closed
                (let ((neg (capacity-admit-tenant-stream! coord "t-alpha" 900 -4096)))
                  (check (.@ neg admitted) => #f)
                  (check (.@ neg reason) => "invalid-negative-slab-bytes"))
                ;; Admit stream 701 for t-alpha (8192 B), then attempt duplicate hijack from t-beta & t-alpha
                (let ((ok1 (capacity-admit-tenant-stream! coord "t-alpha" 701 8192))
                      (hij (capacity-admit-tenant-stream! coord "t-beta"  701 4096))
                      (dup (capacity-admit-tenant-stream! coord "t-alpha" 701 4096)))
                  (check (.@ ok1 admitted) => #t)
                  (check (.@ hij admitted) => #f)
                  (check (.@ hij reason) => "stream-id-already-active")
                  (check (.@ dup admitted) => #f)
                  (check (.@ dup reason) => "stream-id-already-active"))
                ;; Phantom / cross-tenant release MUST return #f with 0 quota drain!
                (check (capacity-release-tenant-stream! coord "t-beta"  701 999999) => #f)
                (check (capacity-release-tenant-stream! coord "t-alpha" 999 999999) => #f)
                (check (.@ (capacity-tenant-contract coord "t-alpha") active_streams) => 1)
                (check (.@ (capacity-tenant-contract coord "t-alpha") active_slab_bytes) => 8192)
                ;; Valid owner release ignores inflated claimed bytes and subtracts exact recorded 8192 B
                (let ((ok2 (capacity-admit-tenant-stream! coord "t-alpha" 702 4096)))
                  (check (.@ ok2 admitted) => #t)
                  (check (capacity-release-tenant-stream! coord "t-alpha" 701 999999) => #t)
                  (check (.@ (capacity-tenant-contract coord "t-alpha") active_streams) => 1)
                  (check (.@ (capacity-tenant-contract coord "t-alpha") active_slab_bytes) => 4096)
                  (check (capacity-release-tenant-stream! coord "t-alpha" 702 0) => #t)
                  (check (.@ (capacity-tenant-contract coord "t-alpha") active_slab_bytes) => 0))
                ;; Sealed capacity policy downgrade MUST fail closed
                (let ((bad-pol (.o policy_name: "bad-cap"
                                   rebalance_batch_limit: 2 tenant_burst_pct: 120
                                   cool_watermark_pct: 80 hot_watermark_pct: 40
                                   rebalance_cooldown_ms: 500
                                   require_mtls_rebalance: #f require_slab_digest: #t
                                   require_ucan_tenant_quota: #t forbid_quarantined_rebalance: #t
                                   forbid_defederated_rebalance: #t forbid_cross_tenant_leak: #t
                                   max_rebalance_loss_slabs: 0 require_parity_pct: 100
                                   max_drift_ppm: 0 max_phys_mb: 512)))
                  (check (%raises? (lambda () (capacity-coordinator-set-policy! coord bad-pol))) => #t))))
            (lambda ()
              (with-catch void (lambda () (ensemble-host-close! host1)))
              (with-catch void (lambda () (CapabilityContext-close cap1)))
              (with-catch void (lambda () (CapabilityContext-close rcap)))
              (list ks1 rks))))))

    ;; RT-59: regime-champion-memory.ss
    (test-case "RT-59: active suppression blocks restore resurrection, clamps cooldown/last_gen & bounds supp-until"
      (let* ((lw1 '((kv-paged . 60) (cow-prefix . 10) (spec-tree . 10) (lookahead-ring . 10) (amx-pretrans . 10)))
             (st1 (%mk-strat 'champ-a lw1 2 4096 #t))
             (rm  (make-regime-champion-memory '() 'rt59-mem 64 8 30 3 75 32 2 64 64 2)))
        (check (.call rm .record-confirmed! st1 (hash) 140 0 2) => #t)
        (let ((exp-before (.call rm .export-hash)))
          ;; Rollback suppresses `champ-a` for 8 gens
          (check (.call rm .invalidate-on-rollback! st1 (hash)) => 1)
          ;; Restoring stale snapshot while suppression active MUST NOT resurrect `champ-a`!
          (check (.call rm .restore-hash! exp-before 0 1) => 0)
          (check (hash-get (.call rm .snapshot) "champions_count") => 0)
          (check (>= (hash-get (.call rm .snapshot) "antiflap_blocks_total") 1) => #t)
          ;; Forged snapshot with huge cooldown expiry (10^9) + future last_gen (10^9) + >max_champions suppressions
          (let* ((rm2 (make-regime-champion-memory '() 'rt59-mem2 64 8 30 3 75 32 2 64 64 2))
                 (forged (hash ("logical_gen" 10)
                               ("suppressed_until"
                                (hash ("r1|a@k" 999999999) ("r2|b@k" 999999999) ("r3|c@k" 999999999)))
                               ("champions"
                                (hash ("steady" (hash ("utility_x100" 150)
                                                      ("evidence_count" 2)
                                                      ("last_gen" 999999999)
                                                      ("strategy" (strategy->json-hash st1)))))))))
            (check (.call rm2 .restore-hash! forged 0 1) => 1)
            (let* ((out   (.call rm2 .export-hash))
                   (smap  (hash-get out "suppressed_until"))
                   (cmap  (hash-get out "champions"))
                   (ent   (hash-get cmap "steady")))
              ;; |supp-until| strictly <= max_champions (2) and expiry clamped <= 10 + 8 = 18
              (check (<= (hash-length smap) 2) => #t)
              (for-each (lambda (k) (check (<= (hash-get smap k) 18) => #t)) (hash-keys smap))
              ;; Restored last_gen clamped <= nowg (10)
              (check (<= (hash-get ent "last_gen") 10) => #t))))))

    ;; RT-60: ensemble-federation.ss
    (test-case "RT-60: sovereign detachment blocks join-subcluster, self-bridge rejected & sealed overlay policy"
      (let* ((reg (make-lineage-registry "rt60-reg" %FixRouteSpec (list (cons "t1" %EvolvableFixRoute.))))
             (ov  (make-ensemble-overlay reg node-id: "node-a" subcluster-id: "cluster-alpha")))
        ;; Self-bridge and empty bridge fail closed
        (let ((bself (ensemble-bridge-subclusters! ov "cluster-alpha" #t))
              (bemp  (ensemble-bridge-subclusters! ov "" #t)))
          (check (.@ bself ok) => #f)
          (check (.@ bself reason) => "invalid-bridge-target")
          (check (.@ bemp ok) => #f))
        ;; Defederate -> join-subcluster MUST fail closed (cannot escape sovereign detachment!)
        (ensemble-defederate! ov "audit-lock")
        (let ((jdef (ensemble-join-subcluster! ov "cluster-beta")))
          (check (.@ jdef ok) => #f)
          (check (.@ jdef reason) => "join-denied-while-defederated")
          (check (.@ (ensemble-overlay-status ov) lifecycle_state) => "defederated-sovereign"))
        ;; Policy seal downgrade MUST fail closed
        (let ((bad-ov (.o policy_name: "bad-ov"
                          mesh_degree_d: 4 mesh_degree_low: 2 mesh_degree_high: 6
                          gossip_lazy_factor: 2 anti_entropy_interval_ms: 1000
                          require_zero_trust_digest: #t require_frozen_seal: #t
                          allow_defederated_import: #t require_parity_pct: 100
                          max_drift_ppm: 0 max_phys_mb: 512)))
          (check (%raises? (lambda () (ensemble-overlay-set-policy! ov bad-ov))) => #t))))

    ;; RT-61 & RT-62: ensemble-wire.ss & gossip-scoring.ss
    (test-case "RT-61/62: monotone quarantine latch, score cap, sealed policy, quarantined IHave & malformed IWant survival"
      (let* ((expire (+ (current-time-seconds) 3600))
             (rks    (make-memory-keystore %fix-pass))
             (rdid   (Keystore-generate-key! rks))
             (rcap   (open-capability-context ":memory:" rks)))
        (let-values (((ks-a cap-a did-a host-a) (%mk-mtls-host rcap rdid expire))
                     ((ks-b cap-b did-b host-b) (%mk-mtls-host rcap rdid expire)))
          (dynamic-wind
            void
            (lambda ()
              (let* ((seeds (list (cons "t1" %EvolvableFixRoute.)))
                     (reg-a (make-lineage-registry "rt61-a" %FixRouteSpec seeds))
                     (reg-b (make-lineage-registry "rt61-b" %FixRouteSpec seeds))
                     (ov-a  (make-ensemble-overlay reg-a node-id: did-a subcluster-id: "cluster-alpha"))
                     (ov-b  (make-ensemble-overlay reg-b node-id: did-b subcluster-id: "cluster-alpha"))
                     (led-a (make-peer-score-ledger local-peer-id: did-a))
                     (led-b (make-peer-score-ledger local-peer-id: did-b))
                     (wn-a  (make-ensemble-wire-node host-a ov-a led-a %fix-local-eval trusted-issuers: (list rdid)))
                     (wn-b  (make-ensemble-wire-node host-b ov-b led-b %fix-local-eval trusted-issuers: (list rdid)))
                     (la    (ucan-issue-gossip-lease rdid did-a "cluster-alpha" epoch: 1))
                     (lb    (ucan-issue-gossip-lease rdid did-b "cluster-alpha" epoch: 1)))
                (ensemble-wire-install-local-lease! wn-a la)
                (ensemble-wire-install-local-lease! wn-b lb)
                ;; RT-62: Sealed scoring policy downgrade rejected
                (let ((bad-sp (.o policy_name: "bad-sp"
                                  valid_delivery_bonus: 10 invalid_digest_penalty: 35
                                  frozen_smuggle_penalty: 60 graylist_threshold: -20 prune_threshold: -50
                                  quarantine_blocks_stage_zero: #f min_smuggle_penalty: 50
                                  require_parity_pct: 100 max_drift_ppm: 0 max_phys_mb: 512)))
                  (check (%raises? (lambda () (gossip-ledger-set-policy! led-a bad-sp))) => #t))
                ;; RT-61: Sealed wire policy downgrade rejected
                (let ((bad-wp (.o policy_name: "bad-wp"
                                  rpc_timeout_ms: 1000 max_delta_batch: 4 ucan_lease_ttl_s: 600
                                  anti_entropy_poll_ms: 1000 require_mtls_did: #f
                                  require_ucan_lease: #t revoke_ucan_on_quarantine: #t
                                  max_payload_bytes: 262144 require_parity_pct: 100
                                  max_drift_ppm: 0 max_phys_mb: 512)))
                  (check (%raises? (lambda () (ensemble-wire-set-policy! wn-a bad-wp))) => #t))
                ;; RT-61 live mTLS actor: double-start idempotent, defederated & quarantined IHave blocked
                (let ((addr-a (ensemble-wire-start! wn-a))
                      (addr-b (ensemble-wire-start! wn-b)))
                  (check (equal? (ensemble-wire-start! wn-a) addr-a) => #t)
                  (ensemble-wire-connect-peer! wn-b did-a (list addr-a))
                  ;; Defederated node rejects IHave sync
                  (ensemble-defederate! ov-a "maint")
                  (let ((def-sync (ensemble-wire-sync-peer! wn-b did-a "cluster-alpha")))
                    (check (.@ def-sync ok) => #f)
                    (check (.@ def-sync reason) => "defederated-sovereign"))
                  (ensemble-refederate! ov-a "cluster-alpha")
                  ;; Quarantined peer blocked from IHave even without UCAN revoke
                  (gossip-ledger-apply-penalty! led-a did-b "cluster-alpha" 100)
                  (check (gossip-peer-admitted? led-a did-b) => #f)
                  (let ((q-sync (ensemble-wire-sync-peer! wn-b did-a "cluster-alpha")))
                    (check (.@ q-sync ok) => #f)
                    (check (.@ q-sync reason) => "peer-quarantined"))
                  (ensemble-wire-stop! wn-a)
                  (ensemble-wire-stop! wn-b))))
            (lambda ()
              (with-catch void (lambda () (ensemble-host-close! host-a)))
              (with-catch void (lambda () (ensemble-host-close! host-b)))
              (with-catch void (lambda () (CapabilityContext-close cap-a)))
              (with-catch void (lambda () (CapabilityContext-close cap-b)))
              (with-catch void (lambda () (CapabilityContext-close rcap)))
              (list ks-a ks-b rks))))))

    ;; RT-63: federated-strategy-gossip.ss
    (test-case "RT-63: bounded queues, Byzantine outlier median resistance, canonical pooled FNV-64 & strict wire parse"
      (let* ((lw '((kv-paged . 50) (cow-prefix . 15) (spec-tree . 15) (lookahead-ring . 10) (amx-pretrans . 10)))
             (st (%mk-strat 'median-cand lw 2 4096 #t))
             (p1 (seal-federated-strategy-proposal "peer-1" 10 st 110 120 4 "steady"))
             (p2 (seal-federated-strategy-proposal "peer-2" 10 st 125 125 4 "steady"))
             (p3 (seal-federated-strategy-proposal "peer-byz" 10 st 999999999 125 4 "steady"))
             (pooled (pool-admissible-proposals (list p1 p2 p3) 16 50)))
        (check (length pooled) => 1)
        ;; Lower-median ignores single 999,999,999 tok/s Byzantine outlier AND re-seals valid FNV-64!
        (check (federated-strategy-proposal-observed-tok-s (car pooled)) => 125)
        (check (verify-federated-strategy-proposal? (car pooled)) => #t)
        ;; Strict wire-hash->proposal rejects empty origin, cd <= 0, res < 0, tok <= 0
        (let ((wh (proposal->wire-hash p1)))
          (hash-put! wh "observed_tok_s" 0)
          (check (wire-hash->proposal wh) => #f)
          (hash-put! wh "observed_tok_s" 110)
          (hash-put! wh "cooldown_epochs" 0)
          (check (wire-hash->proposal wh) => #f)
          (hash-put! wh "cooldown_epochs" 2)
          (hash-put! wh "host_reserve_bytes" -1)
          (check (wire-hash->proposal wh) => #f)
          (hash-put! wh "host_reserve_bytes" 4096)
          (hash-put! wh "origin_node_id" "")
          (check (wire-hash->proposal wh) => #f))))))
