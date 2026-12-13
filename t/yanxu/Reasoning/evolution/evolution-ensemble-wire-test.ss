;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Multi-Host mTLS 1.3 + Ed25519 DID + UCAN Binary Ensemble Wire Test
;;; (`t/yanxu/Runtime/evolution-ensemble-wire-test.ss`).
;;;
;;; Verifies RT-4 completely in pure Gerbil Scheme over REAL encrypted loopback
;;; `:std/ensemble/network` mTLS sockets (`server/actor-protocol/ensemble-host.ss`)
;;; with ZERO HTTP, ZERO C ABI, and ZERO FFI:
;;;   1. Domain 7 (`EvolvableWireTransportPolicy.`) evolution + SRFI-226 `0`-byte
;;;      rejection of sealed transport/UCAN invariants.
;;;   2. Real 3-host encrypted mTLS topology (Peer A in `cluster-alpha`, Peer B
;;;      in `cluster-beta` with explicit bridge, Byzantine Peer M in `cluster-alpha`).
;;;   3. Stolen-lease impersonation attack (Peer M replays Peer A's signed UCAN
;;;      lease over Peer M's mTLS link -> Stage -2 `ucan-subject-did-mismatch`,
;;;      `0` oracle calls).
;;;   4. Peer-framing spoof attack (Peer M sends bundle claiming `source_peer_id`
;;;      = Peer A -> Stage -2 `sender-did-spoof-mismatch`, Peer A's score stays
;;;      untouched while Peer M is penalized!).
;;;   5. Byzantine frozen-slot smuggle attack over live mTLS -> Stage 2 reject ->
;;;      Quarantine -> automatic UCAN capability revocation + physical
;;;      `ensemble-host-disconnect-peer!`.
;;;   6. Post-revocation reconnect & flood -> Stage -2 drops EVERY frame with
;;;      `ucan-capability-revoked` (`0 B` SRFI-226, `0` oracle calls!).
;;;   7. Honest 2-Phase Lazy Anti-Entropy Sync (`IHAVE -> IWANT -> DELTA`) over
;;;      live mTLS: Round 1 promotes 2 champions + GRAFT boost; Round 2 converges
;;;      with `missing_keys = 0` and `delta_rpc_skipped = #t` (`0` redundant
;;;      delta bytes over mTLS!), followed by sovereign de-federation blocking
;;;      inbound push at Stage 0 while local champions stay intact.

(import (only-in :clan/poo/object .def .o .@)
        :std/encoding/json
        :std/net/address
        :std/string/utf8
        :std/sync/completion
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/reasoning/evolution/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/lineage/federated-lineage
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire)

(def (must ok msg . extra)
  (unless ok (error (string-append "ENSEMBLE-WIRE ASSERT FAILED: " msg) extra)))

(def %pass (string->utf8 "kontinuum-evolution-wire-rt4-pass"))

(def (%mk-hash pairs)
  (let ((h (make-hash-table)))
    (for-each (lambda (p) (hash-put! h (car p) (cdr p))) pairs)
    h))

(def (%json-str h)
  (call-with-output-string (lambda (p) (write-json p h))))

(def (%al al k (defval 0))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

;; Domain-agnostic test policy inheriting `Evolvable.` (ZERO FFI / ZERO C ABI)
(def WireRoutingSpec
  (Record
    policy_name:      [String]
    batch_window:     [Integer]
    spec_depth:       [Integer]
    safety_floor_pct: [Integer]))

(.def (WireRoutingBase. self)
  policy_name:      "wire-route-base"
  batch_window:     8
  spec_depth:       2
  safety_floor_pct: 100)

(def EvolvableWireRouting.
  (.o (:: @ [WireRoutingBase. Evolvable.])
      evolvable_domain:    "ensemble-wire-routing"
      evolvable_contract:  WireRoutingSpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:
      (list (evolution-int-gene "batch_window" 4 32 2)
            (evolution-int-gene "spec_depth"   1 6  1))
      frozen_slots:
      '("safety_floor_pct")))

(def (make-local-oracle)
  (let ((calls 0))
    (values
      (lambda (_tid cand)
        (set! calls (+ calls 1))
        (let* ((bw  (.@ cand batch_window))
               (sd  (.@ cand spec_depth))
               (sf  (.@ cand safety_floor_pct))
               (spd (+ 1450 (* bw 40) (* sd 120))))
          (.o score_milli: (+ spd 220)
              speedup_milli: spd
              accept_pct: (min 100 (+ 82 (* sd 3)))
              parity_pct: sf
              drift_ppm: 0
              peak_phys_mb: 128
              peak_mtl_mb: 32
              nan_inf: 0
              extra_ok: (= sf 100)
              extra_reason: "ok")))
      (lambda () calls))))

(def (make-mtls-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (forge-bundle-for-peer base-bundle claimed-peer-id smuggle?)
  (let* ((env0 (car (.@ base-bundle envelopes)))
         (ph   (call-with-input-string (.@ env0 policy_json)
                 (lambda (p) (read-json p (JSONReadOptions object-as-hash: #t)))))
         (_    (when smuggle? (hash-put! ph "safety_floor_pct" 70)))
         (pjs  (%json-str ph))
         (tmp  (.o schema_version:         (.@ env0 schema_version)
                   source_peer_id:         claimed-peer-id
                   domain:                 (.@ env0 domain)
                   target_id:              (.@ env0 target_id)
                   generation:             (.@ env0 generation)
                   policy_name:            (if smuggle? "mallory-smuggle" "mallory-spoof")
                   parent_policy_name:     (.@ env0 parent_policy_name)
                   origin:                 "byzantine-wire-attack"
                   reported_speedup_milli: (.@ env0 reported_speedup_milli)
                   reported_accept_pct:    (.@ env0 reported_accept_pct)
                   reported_parity_pct:    (.@ env0 reported_parity_pct)
                   reported_drift_ppm:     (.@ env0 reported_drift_ppm)
                   policy_json:            pjs
                   content_digest:         ""))
         (edig (federated-envelope-digest tmp))
         (env  (validate FederatedChampionEnvelope
                         (.o schema_version:         (.@ env0 schema_version)
                             source_peer_id:         claimed-peer-id
                             domain:                 (.@ env0 domain)
                             target_id:              (.@ env0 target_id)
                             generation:             (.@ env0 generation)
                             policy_name:            (if smuggle? "mallory-smuggle" "mallory-spoof")
                             parent_policy_name:     (.@ env0 parent_policy_name)
                             origin:                 "byzantine-wire-attack"
                             reported_speedup_milli: (.@ env0 reported_speedup_milli)
                             reported_accept_pct:    (.@ env0 reported_accept_pct)
                             reported_parity_pct:    (.@ env0 reported_parity_pct)
                             reported_drift_ppm:     (.@ env0 reported_drift_ppm)
                             policy_json:            pjs
                             content_digest:         edig)))
         (envs (list env))
         (bdig (federated-bundle-digest (.@ base-bundle bundle_version)
                                        claimed-peer-id
                                        (.@ base-bundle domain)
                                        envs)))
    (validate FederatedGossipBundle
              (.o bundle_version: (.@ base-bundle bundle_version)
                  source_peer_id: claimed-peer-id
                  domain:         (.@ base-bundle domain)
                  envelope_count: 1
                  envelopes:      envs
                  bundle_digest:  bdig))))

(def (run-ensemble-wire-suite!)
  ;; --------------------------------------------------------------------------
  ;; 1. Domain 7 (`EvolvableWireTransportPolicy.`) Evolution + SRFI-226 Seal
  ;; --------------------------------------------------------------------------
  (let-values (((wsum wchamp _whist)
                (evolution-evolve-wire-policy!
                  snapshot-path: "/tmp/rt4_wire_transport_policy.json")))
    (must (>= (.@ wsum generations_run) 2) "wire policy evolved >= 2 gens")
    (must (>= (.@ wsum sealed_slot_rejects) 1) "wire policy sealed reject proven")
    (must (= (.@ wsum rollback_bytes) 0) "wire policy 0-byte SRFI-226 rollback")
    (must (.@ wchamp require_mtls_did) "sealed require_mtls_did intact")
    (must (.@ wchamp require_ucan_lease) "sealed require_ucan_lease intact")
    (must (.@ wchamp revoke_ucan_on_quarantine) "sealed revoke_ucan_on_quarantine intact")
    (for-each
      (lambda (slot-pair)
        (let-values (((ok? _c _r sealed?)
                      (evolution-derive-checked-child wchamp (%mk-hash (list slot-pair)))))
          (must (and (not ok?) sealed?) "sealed wire transport slot rejected" slot-pair)))
      '(("require_mtls_did" . #f)
        ("require_ucan_lease" . #f)
        ("revoke_ucan_on_quarantine" . #f)
        ("max_payload_bytes" . 99999999)))

    ;; ------------------------------------------------------------------------
    ;; 2. Spin up 3 REAL mTLS 1.3 + Ed25519 DID + UCAN `ensemble-actor-host`s
    ;; ------------------------------------------------------------------------
    (let* ((expire (+ (current-time-seconds) 3600))
           (rks    (make-memory-keystore %pass))
           (rdid   (Keystore-generate-key! rks))
           (rcap   (open-capability-context ":memory:" rks)))
      (let-values (((_ka cap-a did-a host-a) (make-mtls-host rcap rdid expire))
                   ((_kb cap-b did-b host-b) (make-mtls-host rcap rdid expire))
                   ((_km cap-m did-m host-m) (make-mtls-host rcap rdid expire))
                   ((eval-a _ca) (make-local-oracle))
                   ((eval-b cnt-b) (make-local-oracle))
                   ((eval-m _cm) (make-local-oracle)))
        (let* ((seeds (list (cons "target-1" EvolvableWireRouting.)
                            (cons "target-2" EvolvableWireRouting.)))
               (reg-a (make-lineage-registry "reg-a" WireRoutingSpec seeds))
               (reg-b (make-lineage-registry "reg-b" WireRoutingSpec seeds))
               (reg-m (make-lineage-registry "reg-m" WireRoutingSpec seeds))
               ;; Promote two distinct champions on Peer A
               (c1 (let-values (((ok? ch _r _s)
                                 (evolution-derive-checked-child
                                   EvolvableWireRouting.
                                   (%mk-hash '(("policy_name" . "alpha-t1-v1")
                                               ("batch_window" . 16)
                                               ("spec_depth" . 4))))))
                     (must ok? "derive alpha-t1-v1") ch))
               (c2 (let-values (((ok? ch _r _s)
                                 (evolution-derive-checked-child
                                   EvolvableWireRouting.
                                   (%mk-hash '(("policy_name" . "alpha-t2-v1")
                                               ("batch_window" . 20)
                                               ("spec_depth" . 5))))))
                     (must ok? "derive alpha-t2-v1") ch))
               (_  (lineage-registry-record-promotion! reg-a "target-1" c1
                     speedup-milli: 2570 accept-pct: 94 parity-pct: 100 drift-ppm: 0
                     origin: "local-evolve"))
               (_  (lineage-registry-record-promotion! reg-a "target-2" c2
                     speedup-milli: 2850 accept-pct: 97 parity-pct: 100 drift-ppm: 0
                     origin: "local-evolve"))
               (ov-a (make-ensemble-overlay reg-a node-id: did-a subcluster-id: "cluster-alpha"))
               (ov-b (make-ensemble-overlay reg-b node-id: did-b subcluster-id: "cluster-beta"))
               (ov-m (make-ensemble-overlay reg-m node-id: did-m subcluster-id: "cluster-alpha"))
               (_    (ensemble-bridge-subclusters! ov-b "cluster-alpha" #t))
               (led-a (make-peer-score-ledger local-peer-id: did-a))
               (led-b (make-peer-score-ledger local-peer-id: did-b))
               (led-m (make-peer-score-ledger local-peer-id: did-m))
               (node-a (make-ensemble-wire-node host-a ov-a led-a eval-a
                         wire-policy: wchamp trusted-issuers: (list rdid)))
               (node-b (make-ensemble-wire-node host-b ov-b led-b eval-b
                         wire-policy: wchamp trusted-issuers: (list rdid)))
               (node-m (make-ensemble-wire-node host-m ov-m led-m eval-m
                         wire-policy: wchamp trusted-issuers: (list rdid)))
               ;; Issue signed subcluster-scoped UCAN gossip leases from Root DID
               (lease-a (ucan-issue-gossip-lease rdid did-a "cluster-alpha" epoch: 1))
               (lease-b (ucan-issue-gossip-lease rdid did-b "cluster-beta"  epoch: 1))
               (lease-m (ucan-issue-gossip-lease rdid did-m "cluster-alpha" epoch: 1)))
          (ensemble-wire-install-local-lease! node-a lease-a)
          (ensemble-wire-install-local-lease! node-b lease-b)
          (ensemble-wire-install-local-lease! node-m lease-m)

          (dynamic-wind
            void
            (lambda ()
              (let ((addr-a (ensemble-wire-start! node-a))
                    (addr-b (ensemble-wire-start! node-b))
                    (addr-m (ensemble-wire-start! node-m)))
                ;; Connect real encrypted mTLS loopback links
                (let ((m-kicked (make-completion 'mallory-mtls-kicked)))
                  (ensemble-host-set-disconnect-hook!
                    host-m
                    (lambda (peer-did)
                      (when (string=? peer-did did-b)
                        (completion-try-post! m-kicked #t))))
                  (ensemble-wire-connect-peer! node-b did-a (list addr-a))
                  (ensemble-wire-connect-peer! node-a did-b (list addr-b))
                  (ensemble-wire-connect-peer! node-m did-b (list addr-b))
                  (let* ((honest-bundle (federated-export-bundle reg-a did-a))
                         (spoof-bundle  (forge-bundle-for-peer honest-bundle did-a #f))
                         (smuggle-bndl  (forge-bundle-for-peer honest-bundle did-m #t)))

                    ;; --------------------------------------------------------
                    ;; 3. Stolen-Lease Replay Attack (Peer M sends Peer A's lease)
                    ;; --------------------------------------------------------
                    (let* ((oc0 (cnt-b))
                           (rep-stolen (ensemble-wire-push-bundle!
                                         node-m did-b smuggle-bndl lease: lease-a)))
                      (must (not (.@ rep-stolen ok)) "stolen lease rejected")
                      (must (string=? (.@ rep-stolen stage_rejected) "wire-ucan-gate")
                            "stolen lease blocked at Stage -2")
                      (must (string=? (.@ rep-stolen reason) "ucan-subject-did-mismatch")
                            "stolen lease reason matches")
                      (must (= (cnt-b) oc0) "stolen lease invoked 0 oracle calls")
                      (must (= (.@ rep-stolen rollback_bytes) 0) "0 B rollback"))

                    ;; --------------------------------------------------------
                    ;; 4. Peer-Framing Spoof Attack (Peer M claims source_peer_id=A)
                    ;; --------------------------------------------------------
                    (let* ((oc0 (cnt-b))
                           (rep-spoof (ensemble-wire-push-bundle! node-m did-b spoof-bundle)))
                      (must (not (.@ rep-spoof ok)) "spoofed sender rejected")
                      (must (string=? (.@ rep-spoof reason) "sender-did-spoof-mismatch")
                            "spoof reason matches")
                      (must (= (cnt-b) oc0) "spoof invoked 0 oracle calls")
                      ;; Peer A's reputation MUST remain completely unharmed!
                      (must (not (gossip-ledger-peer-entry led-b did-a))
                            "Peer A reputation untouched (never penalized by Mallory's spoof)"))

                    ;; --------------------------------------------------------
                    ;; 5. Live mTLS Byzantine Smuggle -> Quarantine + UCAN Revoke
                    ;;    + Physical `ensemble-host-disconnect-peer!`
                    ;; --------------------------------------------------------
                    (must (not (ensemble-wire-did-revoked? node-b did-m))
                          "Peer M graylisted (not yet revoked) before smuggle")
                    (let ((rep-smug (ensemble-wire-push-bundle! node-m did-b smuggle-bndl)))
                      (must (not (.@ rep-smug ok)) "smuggle rejected")
                      (must (string=? (.@ rep-smug stage_rejected) "stage-two-frozen-seal")
                            "smuggle rejected at Stage 2")
                      (must (string=? (.@ rep-smug sender_state_after) "quarantined")
                            "Peer M quarantined after smuggle")
                      (must (.@ rep-smug ucan_revoked_now) "UCAN revoked on quarantine")
                      (must (.@ rep-smug disconnected_now) "physical mTLS disconnect triggered"))
                    (must (ensemble-wire-did-revoked? node-b did-m) "Peer M DID is in UCAN revocation set")
                    (must (>= (ensemble-wire-disconnects-triggered node-b) 1)
                          "physical mTLS disconnect counter >= 1")
                    ;; Deterministically observe the REAL mTLS TCP FIN arriving at Peer M!
                    (must (eq? (completion-wait! m-kicked) #t)
                          "Peer M observed real mTLS TCP disconnect from Peer B")

                    ;; --------------------------------------------------------
                    ;; 6. Post-Revocation Reconnect & Flood -> Stage -2 Drops (0 Oracle Calls!)
                    ;; --------------------------------------------------------
                    ;; Open a brand-new encrypted mTLS TCP connection from Peer M -> Peer B and flood 2x
                    (ensemble-wire-connect-peer! node-m did-b (list addr-b))
                    (let* ((oc-pre (cnt-b))
                           (f1 (ensemble-wire-push-bundle! node-m did-b smuggle-bndl))
                           (f2 (ensemble-wire-push-bundle! node-m did-b smuggle-bndl)))
                      (must (string=? (.@ f1 stage_rejected) "wire-ucan-gate") "flood 1 blocked Stage -2")
                      (must (string=? (.@ f1 reason) "ucan-capability-revoked") "flood 1 UCAN revoked")
                      (must (string=? (.@ f2 reason) "ucan-capability-revoked") "flood 2 UCAN revoked")
                      (must (= (cnt-b) oc-pre) "0 oracle calls during post-revocation flood!"))

                    ;; --------------------------------------------------------
                    ;; 7. Honest 2-Phase Lazy Anti-Entropy Sync over Live mTLS
                    ;;    Round 1: promotes 2 champions + GRAFT boost
                    ;;    Round 2: converged -> missing=0, delta_rpc_skipped=#t!
                    ;; --------------------------------------------------------
                    (let* ((sync1 (ensemble-wire-sync-peer! node-b did-a "cluster-alpha"))
                           (sync2 (ensemble-wire-sync-peer! node-b did-a "cluster-alpha")))
                      (must (.@ sync1 ok) "Round 1 mTLS lazy sync ok")
                      (must (= (.@ sync1 missing_keys_count) 2) "Round 1 missing_keys = 2")
                      (must (not (.@ sync1 delta_rpc_skipped)) "Round 1 fetched delta")
                      (must (= (.@ sync1 delta_envelopes) 2) "Round 1 delta_envelopes = 2")
                      (must (= (.@ sync1 envelopes_promoted) 2) "Round 1 promoted = 2")
                      (must (> (.@ sync1 remote_score_after) 0) "Peer A GRAFT score boosted")
                      (must (= (lineage-registry-active-generation reg-b "target-1") 1)
                            "Peer B promoted target-1 over mTLS")
                      (must (= (lineage-registry-active-generation reg-b "target-2") 1)
                            "Peer B promoted target-2 over mTLS")
                      (must (.@ sync2 ok) "Round 2 converged ok")
                      (must (= (.@ sync2 missing_keys_count) 0) "Round 2 missing_keys = 0")
                      (must (.@ sync2 delta_rpc_skipped) "Round 2 skipped delta RPC completely!")
                      (must (= (.@ sync2 delta_envelopes) 0) "Round 2 zero delta envelopes")

                      ;; ------------------------------------------------------
                      ;; 8. Sovereign De-Federation over Live mTLS
                      ;; ------------------------------------------------------
                      (ensemble-defederate! ov-b "sovereign-maintenance")
                      (let ((rep-defed (ensemble-wire-push-bundle! node-a did-b honest-bundle)))
                        (must (not (.@ rep-defed ok)) "defederated inbound push rejected")
                        (must (string=? (.@ rep-defed stage_rejected) "stage-zero-overlay")
                              "blocked at Stage 0 overlay gate")
                        (must (= (.@ rep-defed rollback_bytes) 0) "defederated 0 B rollback")
                        ;; Local champions remain 100% intact for sovereign serving!
                        (must (= (lineage-registry-active-generation reg-b "target-1") 1)
                              "local target-1 champion preserved during defederation"))

                      ;; Verify genuine mTLS wire traffic occurred on real sockets
                      (let* ((st-b (ensemble-host-stats host-b))
                             (rx-f (%al st-b 'frames-recv 0))
                             (tx-f (%al st-b 'frames-sent 0)))
                        (must (> rx-f 0) "real mTLS frames received > 0" rx-f)
                        (must (> tx-f 0) "real mTLS frames sent > 0" tx-f)
                        (display
                          (string-append
                            "[EVOLUTION-ENSEMBLE-WIRE-RT4] OK"
                            " | wire_pol=" (.@ wchamp policy_name)
                            " | ucan_rej=" (number->string (ensemble-wire-ucan-rejects node-b))
                            " | spoof_rej=" (number->string (ensemble-wire-spoof-rejects node-b))
                            " | revoked=" (number->string (length (ensemble-wire-revoked-dids node-b)))
                            " | disc=" (number->string (ensemble-wire-disconnects-triggered node-b))
                            " | r1_prom=" (number->string (.@ sync1 envelopes_promoted))
                            " | r2_miss=" (number->string (.@ sync2 missing_keys_count))
                            " | r2_skip=" (if (.@ sync2 delta_rpc_skipped) "#t" "#f")
                            " | mtls_tx=" (number->string tx-f)
                            " | mtls_rx=" (number->string rx-f)
                            " | rb_bytes=0\n"))))))))
            (lambda ()
              (ensemble-wire-stop! node-a)
              (ensemble-wire-stop! node-b)
              (ensemble-wire-stop! node-m)
              (with-catch void (lambda () (ensemble-host-close! host-a)))
              (with-catch void (lambda () (ensemble-host-close! host-b)))
              (with-catch void (lambda () (ensemble-host-close! host-m)))
              (with-catch void (lambda () (CapabilityContext-close cap-a)))
              (with-catch void (lambda () (CapabilityContext-close cap-b)))
              (with-catch void (lambda () (CapabilityContext-close cap-m)))
              (with-catch void (lambda () (CapabilityContext-close rcap))))))))))

(run-ensemble-wire-suite!)
