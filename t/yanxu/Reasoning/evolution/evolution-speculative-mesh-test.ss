;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 5-Host mTLS 1.3 Decentralized Speculative Draft/Verify Mesh &
;;; Adaptive Draft-Depth Evolution Suite
;;; (`t/yanxu/Runtime/evolution-speculative-mesh-test.ss`).
;;;
;;; Verifies Wave-19 / RT-9 end-to-end in 100% Gerbil Scheme over REAL encrypted
;;; loopback `:std/ensemble/network` hosts with ZERO C ABI, ZERO FFI, and ZERO HTTP:
;;;   1. Domain 12 (`EvolvableSpeculativeMeshPolicy.`) evolution + SRFI-226
;;;      `0`-byte rejection of tampering across all 10 sealed invariants.
;;;   2. Heterogeneous local Draft/Verify pairing (`Draft A -> Verify P`),
;;;      cryptographic 128-bit batch digest verification, lossless longest-prefix
;;;      acceptance (`zero_token_divergence = #t`), and adaptive draft-depth scaling.
;;;   3. Strict multi-tenant isolation: cross-tenant Draft pairing and cross-tenant
;;;      batch verification rejected at `0` bytes (`cross-tenant-draft-forbidden`).
;;;   4. Byzantine Draft Poisoning Defense:
;;;      (a) Persistent low-acceptance poisoning streak on live mTLS Host M ->
;;;          automatic GossipSub quarantine + UCAN DID revocation + physical
;;;          mTLS 1.3 link disconnect (`ensemble-host-disconnect-peer!`),
;;;          followed by zero-downtime failover to healthy Standby Draft B;
;;;      (b) Immediate Byzantine quarantine on forged cryptographic batch digest
;;;          (`forged-draft-digest-byzantine-quarantined`, `0` tokens committed).
;;;   5. Explicit cross-bridge Draft pairing (`Bridged Foreign Draft C`) +
;;;      `defederated-sovereign` automatic local sovereign fallback
;;;      (`sovereign_local_fallback = #t`, `effective_draft_depth = 0`, `0`
;;;      foreign bytes leaked) + re-federation recovery.
;;;   6. Closed-loop Domain 12 telemetry evolution + live mTLS
;;;      `IHAVE -> IWANT -> DELTA` promotion to Standby Host B.

(import (only-in :clan/poo/object .o .@)
        :std/interface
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
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/reasoning/evolution/speculative-mesh
        :std/sync/atomic)

(defstruct faulted-disconnect-transport ((node-did : :string)) final: #t)
(def (%fdt-did (t : faulted-disconnect-transport)) => :string (faulted-disconnect-transport-node-did t))
(def (%fdt-ah (t : faulted-disconnect-transport)) #f)
(def (%fdt-listen! (t : faulted-disconnect-transport) _addr) #f)
(def (%fdt-connect! (t : faulted-disconnect-transport) _peer _addrs) #f)
(def (%fdt-disconnect-peer! (t : faulted-disconnect-transport) (peer-did : :string)) => :void
  (error "simulated-mtls-disconnect-fault" peer-did))
(def (%fdt-set-hook! (t : faulted-disconnect-transport) _hook) => :void (void))
(def (%fdt-listen-data! (t : faulted-disconnect-transport) _addr _lanes) => :list '())
(def (%fdt-connect-data! (t : faulted-disconnect-transport) _peer _addrs) #f)
(def (%fdt-send-raw! (t : faulted-disconnect-transport) _p _a _tg _s _b _bytes) => :void (void))
(def (%fdt-recycle! (t : faulted-disconnect-transport) _buf) => :boolean #f)
(implement EnsembleWireTransport faulted-disconnect-transport
  (did %fdt-did) (actor-host %fdt-ah) (listen! %fdt-listen!) (connect! %fdt-connect!)
  (disconnect-peer! %fdt-disconnect-peer!) (set-disconnect-hook! %fdt-set-hook!)
  (listen-data! %fdt-listen-data!) (connect-data! %fdt-connect-data!)
  (send-raw-slab! %fdt-send-raw!) (recycle-rx-slab! %fdt-recycle!))

(def (must ok msg . extra)
  (unless ok (error (string-append "SPECULATIVE-MESH ASSERT FAILED: " msg) extra)))

(def %pass (string->utf8 "kontinuum-speculative-mesh-w19-pass"))

(def (%mk-hash pairs)
  (let ((h (make-hash-table)))
    (for-each (lambda (p) (hash-put! h (car p) (cdr p))) pairs)
    h))

(def (make-mtls-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (make-speculative-wire-oracle)
  (let ((calls (make-atomic-box 0)))
    (values
      (lambda (_tid cand)
        (atomic-box-set! calls (+ (atomic-box-ref calls) 1))
        (let* ((mtls?  (.@ cand require_mtls_speculation))
               (ucan?  (.@ cand require_ucan_draft_lease))
               (dig?   (.@ cand require_draft_digest))
               (no-uv? (.@ cand forbid_unverified_draft_commit))
               (no-q?  (.@ cand forbid_quarantined_drafter))
               (no-df? (.@ cand forbid_defederated_remote_draft))
               (no-xt? (.@ cand forbid_cross_tenant_draft_leak))
               (ok?    (and mtls? ucan? dig? no-uv? no-q? no-df? no-xt?
                            (= (.@ cand require_parity_pct) 100)
                            (= (.@ cand max_drift_ppm) 0)))
               (spd    (+ 1680 (* (.@ cand draft_depth) 110))))
          (.o score_milli:   (+ spd 380)
              speedup_milli: spd
              accept_pct:    96
              parity_pct:    100
              drift_ppm:     0
              peak_phys_mb:  264
              peak_mtl_mb:   0
              nan_inf:       0
              extra_ok:      ok?
              extra_reason:  (if ok? "ok" "speculative-wire-oracle-invariant-breach"))))
      calls)))

(def (run-speculative-mesh-suite!)
  ;; --------------------------------------------------------------------------
  ;; 1. Domain 12 (`EvolvableSpeculativeMeshPolicy.`) Evolution + SRFI-226 Seal
  ;; --------------------------------------------------------------------------
  (let-values (((msum mchamp _mhist)
                (evolution-evolve-speculative-mesh-policy!
                  snapshot-path: "/tmp/w19_speculative_mesh_policy.json"
                  accepted-tokens: 18
                  avg-accept-rate-pct: 88
                  byzantine-drops: 2
                  sovereign-fallbacks: 1)))
    (must (>= (.@ msum generations_run) 2) "speculative mesh policy evolved >= 2 gens")
    (must (>= (.@ msum sealed_slot_rejects) 1) "speculative mesh sealed reject proven")
    (must (= (.@ msum rollback_bytes) 0) "speculative mesh evolution 0-byte SRFI-226 rollback")
    (must (not (string=? (.@ mchamp policy_name) "speculative-mesh-base"))
          "Domain 12 champion improved over base")
    (must (>= (.@ mchamp draft_depth) 4) "evolved draft_depth scaled upward")
    (for-each
      (lambda (slot-pair)
        (let-values (((ok? _c _r sealed?)
                      (evolution-derive-checked-child mchamp (%mk-hash (list slot-pair)))))
          (must (and (not ok?) sealed?) "sealed speculative slot rejected" slot-pair)))
      '(("require_mtls_speculation" . #f)
        ("require_ucan_draft_lease" . #f)
        ("require_draft_digest" . #f)
        ("forbid_unverified_draft_commit" . #f)
        ("forbid_quarantined_drafter" . #f)
        ("forbid_defederated_remote_draft" . #f)
        ("forbid_cross_tenant_draft_leak" . #f)
        ("require_parity_pct" . 95)
        ("max_drift_ppm" . 15)
        ("max_phys_mb" . 2048)))

    ;; ------------------------------------------------------------------------
    ;; 2. Spin up 5 REAL mTLS 1.3 + Ed25519 DID + UCAN Hosts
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
                   ((eval-p _cp) (make-speculative-wire-oracle))
                   ((eval-b calls-b) (make-speculative-wire-oracle)))
        (let* ((seeds (list (cons "speculative-mesh-default" EvolvableSpeculativeMeshPolicy.)))
               (reg-p (make-lineage-registry "reg-p" SpeculativeMeshPolicySpec seeds))
               (reg-b (make-lineage-registry "reg-b" SpeculativeMeshPolicySpec seeds))
               (ov-p  (make-ensemble-overlay reg-p node-id: did-p subcluster-id: "cluster-alpha"))
               (ov-b  (make-ensemble-overlay reg-b node-id: did-b subcluster-id: "cluster-alpha"))
               (led-p (make-peer-score-ledger local-peer-id: did-p))
               (led-b (make-peer-score-ledger local-peer-id: did-b))
               (wn-p  (make-ensemble-wire-node host-p ov-p led-p eval-p trusted-issuers: (list rdid)))
               (wn-b  (make-ensemble-wire-node host-b ov-b led-b eval-b trusted-issuers: (list rdid)))
               (l-p   (ucan-issue-gossip-lease rdid did-p "cluster-alpha" epoch: 1))
               (l-b   (ucan-issue-gossip-lease rdid did-b "cluster-alpha" epoch: 1)))
          (ensemble-wire-install-local-lease! wn-p l-p)
          (ensemble-wire-install-local-lease! wn-b l-b)
          (dynamic-wind
            void
            (lambda ()
              ;; Start live mTLS listeners & peer connections across all 5 hosts
              (let* ((addr-p (ensemble-wire-start! wn-p))
                     (addr-b (ensemble-wire-start! wn-b))
                     (addr-a (ensemble-host-listen! host-a (InetAddress localhost4 0)))
                     (addr-c (ensemble-host-listen! host-c (InetAddress localhost4 0)))
                     (addr-m (ensemble-host-listen! host-m (InetAddress localhost4 0))))
                (ensemble-wire-connect-peer! wn-p did-a (list addr-a))
                (ensemble-wire-connect-peer! wn-p did-b (list addr-b))
                (ensemble-wire-connect-peer! wn-p did-c (list addr-c))
                (ensemble-wire-connect-peer! wn-p did-m (list addr-m))
                (ensemble-wire-connect-peer! wn-b did-p (list addr-p))

                ;; Create decentralized Speculative Mesh on Verify Coordinator P
                (let ((mesh (make-speculative-mesh
                              host-p wn-p ov-p led-p
                              local-subcluster: "cluster-alpha"
                              policy: mchamp)))
                  ;; Register 5 heterogeneous nodes across local & bridged sub-clusters
                  (speculative-mesh-register-node!
                    mesh did-p "cluster-alpha" "verify"
                    tenant-id: "*" load: 12 max-batch-cap: 64 rtt-ms: 1
                    draft-speed-toks: 60 verify-speed-toks: 220 accept-rate-pct: 95)
                  ;; Draft A is dedicated exclusively to tenant-alpha
                  (speculative-mesh-register-node!
                    mesh did-a "cluster-alpha" "draft"
                    tenant-id: "tenant-alpha" load: 8 max-batch-cap: 64 rtt-ms: 2
                    draft-speed-toks: 280 verify-speed-toks: 60 accept-rate-pct: 90)
                  ;; Standby B is a shared hybrid Verify/Draft peer
                  (speculative-mesh-register-node!
                    mesh did-b "cluster-alpha" "hybrid"
                    tenant-id: "*" load: 20 max-batch-cap: 64 rtt-ms: 3
                    draft-speed-toks: 190 verify-speed-toks: 160 accept-rate-pct: 84)
                  ;; Foreign C is in cluster-beta (not yet bridged)
                  (speculative-mesh-register-node!
                    mesh did-c "cluster-beta" "draft"
                    tenant-id: "*" load: 6 max-batch-cap: 64 rtt-ms: 8
                    draft-speed-toks: 260 verify-speed-toks: 50 accept-rate-pct: 88)
                  ;; Byzantine M advertises deceptively fast draft speed in cluster-alpha
                  (speculative-mesh-register-node!
                    mesh did-m "cluster-alpha" "draft"
                    tenant-id: "*" load: 4 max-batch-cap: 64 rtt-ms: 1
                    draft-speed-toks: 340 verify-speed-toks: 40 accept-rate-pct: 86)

                  ;; ----------------------------------------------------------
                  ;; 3. Byzantine Draft Poisoning Streak -> Live mTLS Disconnect
                  ;;    + Failover to Healthy Local Draft A
                  ;; ----------------------------------------------------------
                  ;; Initially M looks fastest for tenant-beta -> selected first
                  (let ((p0 (speculative-mesh-select-pair
                              mesh "tenant-beta" preferred-verify-did: did-p)))
                    (must (.@ p0 ok) "initial pair selected")
                    (must (string=? (.@ p0 draft_did) did-m) "M selected before poisoning")
                    (must (string=? (.@ p0 verify_did) did-p) "P is authoritative verifier"))

                  ;; Poison batch 1 from M: 0/6 tokens match (0% < min_accept_rate_pct) -> warning (streak=1)
                  (let* ((bad-toks-1 '(901 902 903 904 905 906))
                         (tgt-toks-1 '(101 102 103 104 105 106))
                         (dig-m1 (speculative-batch-digest "b-m1" "tenant-beta" did-m bad-toks-1))
                         (vr-m1  (speculative-mesh-verify-batch!
                                   mesh "tenant-beta" "b-m1" did-m did-p
                                   bad-toks-1 tgt-toks-1 dig-m1)))
                    (must (.@ vr-m1 ok) "streak 1 issues warning before quarantine")
                    (must (= (.@ vr-m1 accepted_tokens) 0) "0 divergent tokens committed")
                    (must (.@ vr-m1 zero_token_divergence) "zero token divergence preserved")
                    (must (not (.@ vr-m1 byzantine_quarantined)) "not quarantined at streak 1")
                    (must (= (.@ vr-m1 next_draft_depth) 1) "adaptive depth throttled to 1"))

                  ;; Poison batch 2 from M: streak=2 >= byzantine_reject_streak ->
                  ;; QUARANTINE + UCAN REVOKE + PHYSICAL mTLS DISCONNECT!
                  (let* ((bad-toks-2 '(801 802 803 804))
                         (tgt-toks-2 '(201 202 203 204))
                         (dig-m2 (speculative-batch-digest "b-m2" "tenant-beta" did-m bad-toks-2))
                         (vr-m2  (speculative-mesh-verify-batch!
                                   mesh "tenant-beta" "b-m2" did-m did-p
                                   bad-toks-2 tgt-toks-2 dig-m2)))
                    (must (not (.@ vr-m2 ok)) "streak 2 rejected")
                    (must (= (.@ vr-m2 accepted_tokens) 0) "0 tokens accepted on quarantine")
                    (must (.@ vr-m2 zero_token_divergence) "zero token divergence on quarantine")
                    (must (.@ vr-m2 byzantine_quarantined) "M quarantined in GossipSub ledger")
                    (must (.@ vr-m2 ucan_revoked) "M UCAN DID revoked")
                    (must (.@ vr-m2 mtls_disconnected) "M physically disconnected from mTLS host")
                    (must (= (.@ vr-m2 rollback_bytes) 0) "0-byte containment rollback")
                    (must (not (gossip-peer-admitted? led-p did-m)) "ledger confirms M quarantined")
                    (must (ensemble-wire-did-revoked? wn-p did-m) "wire node confirms M revoked"))

                  ;; Immediate failover: tenant-beta now skips quarantined M and picks Standby B!
                  (let ((p1 (speculative-mesh-select-pair
                              mesh "tenant-beta" preferred-verify-did: did-p)))
                    (must (.@ p1 ok) "failover pair selected after M quarantine")
                    (must (string=? (.@ p1 draft_did) did-b) "failed over cleanly to Standby Draft B")
                    (must (not (.@ p1 cross_bridge)) "Standby B is local"))

                  ;; ----------------------------------------------------------
                  ;; 4. Healthy Local Draft A Pairing + Lossless Verification
                  ;;    & Adaptive Draft Depth Scaling
                  ;; ----------------------------------------------------------
                  (let ((pa (speculative-mesh-select-pair
                              mesh "tenant-alpha" preferred-verify-did: did-p)))
                    (must (.@ pa ok) "tenant-alpha local pair selected")
                    (must (string=? (.@ pa draft_did) did-a) "fast Draft A chosen for tenant-alpha")
                    (must (>= (.@ pa effective_draft_depth) 4) "adaptive depth scaled for high-accept A")
                    (must (not (.@ pa sovereign_local_fallback)) "speculative draft active"))

                  ;; Verify healthy Draft A batch (5/6 exact prefix match = 83% >= 70%)
                  (let* ((prop-a '(11 22 33 44 55 99))
                         (tgt-a  '(11 22 33 44 55 66))
                         (dig-a  (speculative-batch-digest "b-a1" "tenant-alpha" did-a prop-a))
                         (vr-a   (speculative-mesh-verify-batch!
                                   mesh "tenant-alpha" "b-a1" did-a did-p prop-a tgt-a dig-a)))
                    (must (.@ vr-a ok) "Draft A batch verified")
                    (must (= (.@ vr-a accepted_tokens) 5) "exact longest-prefix 5/6 tokens accepted")
                    (must (.@ vr-a zero_token_divergence) "6th mismatched token never committed")
                    (must (>= (.@ vr-a next_draft_depth) 4) "Draft A retains high adaptive depth"))

                  ;; Verify Standby B batch (6/6 exact match = 100%) -> scales to full depth
                  (let* ((prop-b '(31 32 33 34 35 36))
                         (tgt-b  '(31 32 33 34 35 36))
                         (dig-b  (speculative-batch-digest "b-b1" "tenant-beta" did-b prop-b))
                         (vr-b   (speculative-mesh-verify-batch!
                                   mesh "tenant-beta" "b-b1" did-b did-p prop-b tgt-b dig-b)))
                    (must (.@ vr-b ok) "Standby B batch verified")
                    (must (= (.@ vr-b accepted_tokens) 6) "exact 6/6 tokens accepted")
                    (must (= (.@ vr-b accept_rate_pct) 100) "100% accept rate")
                    (must (= (.@ vr-b next_draft_depth) (.@ mchamp draft_depth))
                          "Standby B scaled to full policy draft_depth"))

                  ;; ----------------------------------------------------------
                  ;; 5. Cross-Tenant Rejection (`0 B`) + Forged Digest Quarantine
                  ;; ----------------------------------------------------------
                  ;; tenant-beta tries to verify a batch from tenant-alpha-exclusive Draft A -> 0 B drop
                  (let* ((prop-xt '(1 2 3 4))
                         (dig-xt  (speculative-batch-digest "b-xt" "tenant-beta" did-a prop-xt))
                         (vr-xt   (speculative-mesh-verify-batch!
                                    mesh "tenant-beta" "b-xt" did-a did-p prop-xt prop-xt dig-xt)))
                    (must (not (.@ vr-xt ok)) "cross-tenant draft verification blocked")
                    (must (string=? (.@ vr-xt reason) "cross-tenant-draft-forbidden")
                          "exact cross-tenant drop reason")
                    (must (= (.@ vr-xt accepted_tokens) 0) "0 tokens accepted across tenants")
                    (must (= (.@ vr-xt rollback_bytes) 0) "0-byte SRFI-226 cross-tenant drop"))

                  ;; Forged digest attack from rogue peer -> immediate Byzantine quarantine!
                  (let* ((rogue-did "did:key:z6MkrRogueForgedDrafter")
                         (_ (speculative-mesh-register-node!
                              mesh rogue-did "cluster-alpha" "draft"
                              tenant-id: "*" load: 5 max-batch-cap: 64 rtt-ms: 2
                              draft-speed-toks: 150 verify-speed-toks: 40 accept-rate-pct: 80))
                         (vr-fg (speculative-mesh-verify-batch!
                                  mesh "tenant-beta" "b-forged" rogue-did did-p
                                  '(7 8 9) '(7 8 9) "sha256:tampered-bad-digest")))
                    (must (not (.@ vr-fg ok)) "forged batch digest immediately rejected")
                    (must (string=? (.@ vr-fg reason) "forged-draft-digest-byzantine-quarantined")
                          "exact forged digest quarantine reason")
                    (must (.@ vr-fg byzantine_quarantined) "rogue drafter quarantined immediately")
                    (must (.@ vr-fg ucan_revoked) "rogue drafter UCAN revoked")
                    (must (= (.@ vr-fg accepted_tokens) 0) "0 tokens accepted on forged digest")
                    (must (= (.@ vr-fg rollback_bytes) 0) "0-byte forged digest rollback"))

                  ;; ----------------------------------------------------------
                  ;; 6. Explicit Cross-Bridge Pairing + `defederated-sovereign`
                  ;;    Local Fallback (`0` Foreign Bytes Leaked)
                  ;; ----------------------------------------------------------
                  ;; Open explicit bridge to cluster-beta -> remote Draft C becomes eligible
                  (ensemble-bridge-subclusters! ov-p "cluster-beta" #t)
                  (let ((pc (speculative-mesh-select-pair
                              mesh "tenant-gamma"
                              preferred-verify-did: did-p
                              allow-local-draft: #f)))
                    (must (.@ pc ok) "bridged foreign Draft C selected")
                    (must (string=? (.@ pc draft_did) did-c) "Draft C chosen across bridge")
                    (must (.@ pc cross_bridge) "cross_bridge flagged #t")
                    (must (not (.@ pc sovereign_local_fallback)) "remote bridged draft active"))

                  ;; Verify remote bridged batch from C (4/4 exact)
                  (let* ((prop-c '(41 42 43 44))
                         (dig-c  (speculative-batch-digest "b-c1" "tenant-gamma" did-c prop-c))
                         (vr-c   (speculative-mesh-verify-batch!
                                   mesh "tenant-gamma" "b-c1" did-c did-p prop-c prop-c dig-c)))
                    (must (.@ vr-c ok) "bridged Draft C batch verified")
                    (must (= (.@ vr-c accepted_tokens) 4) "4/4 bridged tokens accepted"))

                  ;; Enter `defederated-sovereign` -> MUST fall back locally (`0` foreign leaks!)
                  (ensemble-defederate! ov-p "sovereign-speculative-isolation")
                  (let ((pd (speculative-mesh-select-pair
                              mesh "tenant-gamma"
                              preferred-verify-did: did-p
                              allow-local-draft: #f)))
                    (must (.@ pd ok) "defederated-sovereign falls back cleanly to local verifier")
                    (must (.@ pd sovereign_local_fallback) "sovereign_local_fallback = #t")
                    (must (string=? (.@ pd draft_did) did-p) "local verify host handles locally")
                    (must (= (.@ pd effective_draft_depth) 0) "remote draft depth zeroed under defederation")
                    (must (not (.@ pd cross_bridge)) "0 cross-bridge routing when defederated")
                    (must (= (.@ pd rollback_bytes) 0) "0-byte sovereign fallback"))

                  ;; Direct verify attempt from foreign C while defederated -> blocked at 0 B
                  (let* ((prop-c2 '(51 52 53))
                         (dig-c2  (speculative-batch-digest "b-c2" "tenant-gamma" did-c prop-c2))
                         (vr-df   (speculative-mesh-verify-batch!
                                    mesh "tenant-gamma" "b-c2" did-c did-p prop-c2 prop-c2 dig-c2)))
                    (must (not (.@ vr-df ok)) "foreign batch blocked under defederated-sovereign")
                    (must (string=? (.@ vr-df reason) "defederated-remote-draft-forbidden")
                          "exact defederated rejection reason")
                    (must (= (.@ vr-df accepted_tokens) 0) "0 foreign tokens accepted"))

                  ;; Re-federate back into cluster-alpha for closed-loop mTLS wire sync
                  (ensemble-refederate! ov-p "cluster-alpha")

                  ;; ----------------------------------------------------------
                  ;; 7. Closed-Loop Domain 12 Telemetry Evolution + Live mTLS Sync
                  ;; ----------------------------------------------------------
                  (let ((esum (speculative-mesh-evolve-from-telemetry!
                                mesh reg-p
                                target-id:       "speculative-mesh-default"
                                snapshot-path:   "/tmp/w19_speculative_mesh_live.json"
                                sync-wire-nodes: (list wn-b))))
                    (must (.@ esum ok) "closed-loop Domain 12 evolution succeeded")
                    (must (>= (.@ esum sealed_rejects) 1) "sealed rejects preserved in closed loop")
                    (must (= (.@ esum rollback_bytes) 0) "0-byte SRFI-226 closed-loop rollback")
                    (must (>= (.@ esum wire_sync_promoted) 1)
                          "Standby Host B promoted evolved Domain 12 champion over live mTLS")
                    (must (>= (atomic-box-ref calls-b) 1) "Host B ran local wire oracle before promotion")
                    ;; 8. Red-Team Fail-Closed Transport Disconnect Fault Propagation:
                    ;;    When `EnsembleWireTransport-disconnect-peer!` raises a transport fault,
                    ;;    `speculative-mesh-verify-batch!` MUST propagate the fault instead of
                    ;;    silently swallowing it and falsifying `mtls_disconnected: #t`.
                    (let* ((fhost (make-faulted-disconnect-transport did-p))
                           (fmesh (make-speculative-mesh
                                    fhost wn-p ov-p led-p
                                    local-subcluster: "cluster-alpha"
                                    policy: mchamp))
                           (rogue-did "did:key:zFaultedByzantineDrafter"))
                      (speculative-mesh-register-node!
                        fmesh rogue-did "cluster-alpha" "draft"
                        tenant-id: "*" load: 5 max-batch-cap: 64 rtt-ms: 1
                        draft-speed-toks: 200 verify-speed-toks: 40 accept-rate-pct: 90)
                      (let ((caught-msg
                              (with-catch
                                (lambda (e) (error-message e))
                                (lambda ()
                                  (speculative-mesh-verify-batch!
                                    fmesh "tenant-alpha" "b-fault-disc" rogue-did did-p
                                    '(1 2 3) '(1 2 3) "forged-digest-trigger")
                                  #f))))
                        (must (and (string? caught-msg)
                                   (string=? caught-msg "simulated-mtls-disconnect-fault"))
                              "transport disconnect fault must propagate fail-closed without falsifying mtls_disconnected")))
                    (displayln
                      (string-append
                        "[EVOLUTION-SPECULATIVE-MESH-W19] OK"
                        " | d12_pol=" (.@ esum mesh_policy_name)
                        " | acc_tok=" (number->string (speculative-mesh-accepted-tokens mesh))
                        " | byz_q=" (number->string (speculative-mesh-byzantine-quarantines mesh))
                        " | xt_drops=" (number->string (speculative-mesh-cross-tenant-drops mesh))
                        " | defed_fb=" (number->string (speculative-mesh-defederated-fallbacks mesh))
                        " | sealed_rej=" (number->string (.@ esum sealed_rejects))
                        " | wire_prom=" (number->string (.@ esum wire_sync_promoted))
                        " | rb_bytes=" (number->string (.@ esum rollback_bytes))))))))
            (lambda ()
              (ensemble-wire-stop! wn-p)
              (ensemble-wire-stop! wn-b)
              (for-each (lambda (h) (with-catch void (lambda () (ensemble-host-close! h))))
                        (list host-p host-a host-b host-c host-m))
              (for-each (lambda (c) (with-catch void (lambda () (CapabilityContext-close c))))
                        (list cap-p cap-a cap-b cap-c cap-m rcap)))))))))

(run-speculative-mesh-suite!)
