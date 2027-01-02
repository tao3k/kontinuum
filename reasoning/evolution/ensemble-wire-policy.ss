;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Domain 7 `EvolvableWireTransportPolicy.`, Typed `json-proto` Wire Contracts,
;;; Fault Telemetry, & Sub-Cluster-Scoped UCAN Gossip Lease Issuance/Verification
;;; (`reasoning/evolution/ensemble-wire-policy.ss`).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@)
        :std/encoding/json
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  *ensemble-wire-fault-count*
  ensemble-wire-fault-count
  reset-ensemble-wire-fault-count!
  %ensemble-wire-record-fault!
  %ensemble-wire-record-fault-false!
  proto:/kontinuum-evolution-gossip
  +evolution-gossip-actor-name+
  +evolution-gossip-capability+
  WireTransportPolicySpec
  WireTransportPolicy.
  EvolvableWireTransportPolicy.
  UcanGossipLease
  WireGossipSyncReport
  WireAntiEntropyResult
  evolution-evolve-wire-policy!
  %json-encode
  %json-decode
  %lease-canonical-payload
  %compute-lease-digest
  ucan-issue-gossip-lease
  ucan-gossip-lease->json
  ucan-gossip-lease-from-json
  ucan-lease-digest-valid?)

(def *ensemble-wire-fault-count* (make-atomic-fxbox 0))
(def (ensemble-wire-fault-count) => :fixnum
  (atomic-fxbox-ref *ensemble-wire-fault-count* (memory-order acquire)))
(def (reset-ensemble-wire-fault-count!) => :void
  (atomic-fxbox-set! *ensemble-wire-fault-count* 0 (memory-order release)) (void))
(def (%ensemble-wire-record-fault! _e)
  (atomic-fxbox-fetch-add! *ensemble-wire-fault-count* 1 (memory-order relaxed)) (void))
(def (%ensemble-wire-record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *ensemble-wire-fault-count* 1 (memory-order relaxed)) #f)

(def proto:/kontinuum-evolution-gossip "/tao3k/kontinuum/evolution-gossip/v1")
(def +evolution-gossip-actor-name+     "evolution-gossip")
(def +evolution-gossip-capability+     "/evolution/gossip")

;; ============================================================================
;; Domain 7: `EvolvableWireTransportPolicy.` (`:: @ [WireTransportPolicy. Evolvable.]`)
;; ============================================================================
(def WireTransportPolicySpec
  (Record
    policy_name:              [String]
    rpc_timeout_ms:           [Integer]
    max_delta_batch:          [Integer]
    ucan_lease_ttl_s:         [Integer]
    anti_entropy_poll_ms:     [Integer]
    require_mtls_did:         [Bool]
    require_ucan_lease:       [Bool]
    revoke_ucan_on_quarantine:[Bool]
    max_payload_bytes:        [Integer]
    require_parity_pct:       [Integer]
    max_drift_ppm:            [Integer]
    max_phys_mb:              [Integer]))

(.def (WireTransportPolicy. self)
  policy_name:               "wire-transport-base"
  rpc_timeout_ms:            3000
  max_delta_batch:           4
  ucan_lease_ttl_s:          600
  anti_entropy_poll_ms:      1000
  require_mtls_did:          #t
  require_ucan_lease:        #t
  revoke_ucan_on_quarantine: #t
  max_payload_bytes:         262144
  require_parity_pct:        100
  max_drift_ppm:             0
  max_phys_mb:               512)

(def EvolvableWireTransportPolicy.
  (.o (:: @ [WireTransportPolicy. Evolvable.])
      evolvable_domain:    "ensemble-wire-transport-policy"
      evolvable_contract:  WireTransportPolicySpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:
      (list (evolution-int-gene "rpc_timeout_ms"       500 15000 500)
            (evolution-int-gene "max_delta_batch"      1   16    1)
            (evolution-int-gene "ucan_lease_ttl_s"     60  3600  60)
            (evolution-int-gene "anti_entropy_poll_ms" 250 10000 250))
      frozen_slots:
      '("require_mtls_did"
        "require_ucan_lease"
        "revoke_ucan_on_quarantine"
        "max_payload_bytes"
        "require_parity_pct"
        "max_drift_ppm"
        "max_phys_mb")))

;; ============================================================================
;; Typed `json-proto` Wire Contracts (UCAN Lease + Sync Reports)
;; ============================================================================
(def UcanGossipLease
  (Record
    lease_id:        [String]
    issuer_did:      [String]
    subject_did:     [String]
    subcluster_id:   [String]
    capability:      [String]
    epoch:           [Integer]
    expires_epoch_s: [Integer]
    lease_digest:    [String]
    revoked:         [Bool]))

(def WireGossipSyncReport
  (Record
    ok:                  [Bool]
    sender_did:          [String]
    subcluster_id:       [String]
    ucan_verified:       [Bool]
    ucan_revoked_now:    [Bool]
    disconnected_now:    [Bool]
    stage_rejected:      [String]
    reason:              [String]
    envelopes_received:  [Integer]
    envelopes_promoted:  [Integer]
    envelopes_rejected:  [Integer]
    sender_score_after:  [Integer]
    sender_state_after:  [String]
    rollback_bytes:      [Integer]))

(def WireAntiEntropyResult
  (Record
    ok:                  [Bool]
    remote_did:          [String]
    remote_subcluster:   [String]
    missing_keys_count:  [Integer]
    delta_rpc_skipped:   [Bool]
    delta_envelopes:     [Integer]
    envelopes_promoted:  [Integer]
    envelopes_rejected:  [Integer]
    remote_score_after:  [Integer]
    remote_state_after:  [String]
    stage_rejected:      [String]
    reason:              [String]
    rollback_bytes:      [Integer]))

;; ============================================================================
;; Domain 7 Evolution Driver (`EvolvableWireTransportPolicy.`)
;; ============================================================================
(def (evolution-evolve-wire-policy!
       snapshot-path: (snap-path (runtime-scratch-path "evolution_wire_transport_policy.json")))
  (let ((oracle!
         (lambda (cand)
           (let* ((tmo  (.@ cand rpc_timeout_ms))
                  (bat  (.@ cand max_delta_batch))
                  (ttl  (.@ cand ucan_lease_ttl_s))
                  (poll (.@ cand anti_entropy_poll_ms))
                  (mtls (.@ cand require_mtls_did))
                  (ucan (.@ cand require_ucan_lease))
                  (revq (.@ cand revoke_ucan_on_quarantine))
                  (mpay (.@ cand max_payload_bytes))
                  (rpar (.@ cand require_parity_pct))
                  (mdr  (.@ cand max_drift_ppm))
                  (mphy (.@ cand max_phys_mb))
                  (ok?  (and (eq? mtls #t)
                             (eq? ucan #t)
                             (eq? revq #t)
                             (> mpay 0)
                             (<= mpay 262144)
                             (= rpar 100)
                             (= mdr 0)
                             (<= mphy 512)))
                  (spd  (if ok?
                          (+ 1700
                             (* bat 45)
                             (quotient (- 16000 tmo) 40)
                             (quotient (- 11000 poll) 40)
                             (quotient ttl 60))
                          900)))
             (.o score_milli: (+ spd 300)
                 speedup_milli: spd
                 accept_pct: (if ok? (min 100 (+ 85 (* bat 2))) 50)
                 parity_pct: rpar
                 drift_ppm: mdr
                 peak_phys_mb: (min mphy 256)
                 peak_mtl_mb: 64
                 nan_inf: 0
                 extra_ok: ok?
                 extra_reason: (if ok? "ok" "wire-transport-invariant-breach"))))))
    (run-evolution-engine!
      EvolvableWireTransportPolicy. oracle!
      tag-prefix: "wire-pol"
      snapshot-path: snap-path)))

;; ============================================================================
;; Sub-Cluster-Scoped UCAN Gossip Lease Issuance & Digest Verification
;; ============================================================================
(def (%json-encode contract obj)
  (call-with-output-string
    (lambda (p) (write-json p (proto->json-hash contract obj)))))

(def (%json-decode contract s)
  (let ((h (call-with-input-string s
             (lambda (p) (read-json p (JSONReadOptions object-as-hash: #t))))))
    (json-proto-decode contract h)))

(def (%lease-canonical-payload lid issuer subj subc cap ep exp)
  (string-append
    "ucan-gossip-v1|" lid "|" issuer "|" subj "|" subc "|" cap "|"
    (number->string ep) "|" (number->string exp)))

(def (%compute-lease-digest lid issuer subj subc cap ep exp)
  (string-append
    "ucan:"
    (gossip-content-key
      "ucan-gossip-lease"
      (%lease-canonical-payload lid issuer subj subc cap ep exp))))

(def (ucan-issue-gossip-lease
       issuer-did subject-did subcluster-id
       capability: (cap +evolution-gossip-capability+)
       epoch: (ep 1)
       ttl-s: (ttl-s 600)
       lease-id: (lid #f))
  (let* ((now-s (inexact->exact (floor (host-clock-now-s))))
         (exp-s (+ now-s ttl-s))
         (id    (or lid (string-append "lease-" subcluster-id "-" (number->string ep))))
         (dig   (%compute-lease-digest id issuer-did subject-did subcluster-id cap ep exp-s)))
    (validate UcanGossipLease
              (.o lease_id:        id
                  issuer_did:      issuer-did
                  subject_did:     subject-did
                  subcluster_id:   subcluster-id
                  capability:      cap
                  epoch:           ep
                  expires_epoch_s: exp-s
                  lease_digest:    dig
                  revoked:         #f))))

(def (ucan-gossip-lease->json lease)
  (%json-encode UcanGossipLease (validate UcanGossipLease lease)))

(def (ucan-gossip-lease-from-json s)
  (%json-decode UcanGossipLease s))

(def (ucan-lease-digest-valid? lease)
  (let* ((l   (validate UcanGossipLease lease))
         (exp (%compute-lease-digest (.@ l lease_id)
                                     (.@ l issuer_did)
                                     (.@ l subject_did)
                                     (.@ l subcluster_id)
                                     (.@ l capability)
                                     (.@ l epoch)
                                     (.@ l expires_epoch_s))))
    (string=? (.@ l lease_digest) exp)))
