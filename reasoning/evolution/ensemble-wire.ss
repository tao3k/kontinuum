;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Runtime.evolution` — Binary Ensemble Actor Wire,
;;; UCAN Capability Leases & Automatic Quarantine Revocation
;;; (`runtime/evolution/ensemble-wire.ss`).
;;;
;;; Architecture:
;;;   Binds `Runtime.evolution`'s Ensemble Overlay (`ensemble-federation.ss`) and
;;;   GossipSub v1.1 Peer Scoring & Lazy Anti-Entropy (`gossip-scoring.ss`)
;;;   directly onto Kontinuum's encrypted mTLS 1.3 + Ed25519 DID binary Actor
;;;   transport (`server/actor-protocol/ensemble-host.ss` over
;;;   `:std/ensemble/network` + `:std/actor/serde`). ZERO HTTP, ZERO C ABI,
;;;   ZERO FFI:
;;;     1. Domain 7 (`EvolvableWireTransportPolicy.`):
;;;          Declares `(:: @ [WireTransportPolicy. Evolvable.])` exposing tunable
;;;          wire transport genes (`rpc_timeout_ms`, `max_delta_batch`,
;;;          `ucan_lease_ttl_s`, `anti_entropy_poll_ms`) while sealing zero-trust
;;;          invariants (`require_mtls_did`, `require_ucan_lease`,
;;;          `revoke_ucan_on_quarantine`, `max_payload_bytes`,
;;;          `require_parity_pct`, `max_drift_ppm`, `max_phys_mb`) via SRFI-226
;;;          `0`-byte rejection.
;;;     2. Sub-Cluster-Scoped UCAN Capability Leases (`UcanGossipLease`):
;;;          Digest-sealed per-DID capability leases bound to the live mTLS
;;;          authenticated `Handle-host` DID (`Envelope-source`).
;;;     3. Six-Stage Zero-Trust Receive Pipeline:
;;;          - Stage -2 (`wire-ucan-gate`, SRFI-226 `0 B` BEFORE JSON/Oracle):
;;;              Enforces payload size bound, UCAN revocation list,
;;;              `lease.subject_did == mTLS-src-did`, lease digest + expiry,
;;;              and cryptographic sender binding (`bundle.source_peer_id ==
;;;              mTLS-src-did`, blocking peer-framing spoofs!).
;;;          - Stage -1 (`peer-quarantined`, SRFI-226 `0 B`) -> Stages 0..3
;;;              delegated to `gossip-receive-scored!`.
;;;          - Automatic Quarantine Revocation: whenever a Byzantine peer enters
;;;              `"quarantined"`, its UCAN lease is immediately revoked and its
;;;              live mTLS link is severed via `ensemble-host-disconnect-peer!`.
;;;     4. Two-Phase Lazy Anti-Entropy RPC (`gossip-ihave` -> `gossip-iwant` ->
;;;          `gossip-push`) over binary `:std/actor/serde` Envelopes.

(export proto:/kontinuum-evolution-gossip
        +evolution-gossip-actor-name+
        +evolution-gossip-capability+
        WireTransportPolicySpec
        WireTransportPolicy.
        EvolvableWireTransportPolicy.
        UcanGossipLease
        WireGossipSyncReport
        WireAntiEntropyResult
        evolution-evolve-wire-policy!
        ucan-issue-gossip-lease
        ucan-gossip-lease->json
        ucan-gossip-lease-from-json
        ucan-lease-digest-valid?
        make-ensemble-wire-node
        ensemble-wire-node?
        ensemble-wire-did
        ensemble-wire-listen-addr
        ensemble-wire-overlay
        ensemble-wire-ledger
        ensemble-wire-policy
        ensemble-wire-set-policy!
        ensemble-wire-start!
        ensemble-wire-stop!
        ensemble-wire-connect-peer!
        ensemble-wire-install-local-lease!
        ensemble-wire-local-lease
        ensemble-wire-revoke-did!
        ensemble-wire-did-revoked?
        ensemble-wire-revoked-dids
        ensemble-wire-ucan-rejects
        ensemble-wire-spoof-rejects
        ensemble-wire-disconnects-triggered
        ensemble-wire-push-bundle!
        ensemble-wire-sync-peer! ensemble-wire-fault-count reset-ensemble-wire-fault-count!)
(def *ensemble-wire-fault-count* (make-atomic-fxbox 0)) (def (ensemble-wire-fault-count) => :fixnum (atomic-fxbox-ref *ensemble-wire-fault-count* (memory-order acquire)))
(def (reset-ensemble-wire-fault-count!) => :void (atomic-fxbox-set! *ensemble-wire-fault-count* 0 (memory-order release)) (void)) (def (%ensemble-wire-record-fault! _e) (atomic-fxbox-fetch-add! *ensemble-wire-fault-count* 1 (memory-order relaxed)) (void)) (def (%ensemble-wire-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *ensemble-wire-fault-count* 1 (memory-order relaxed)) #f)

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@)
        :std/actor
        :tao3k/kontinuum/std/ops/control-ops
        :std/encoding/json
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability host-transport-inet-address host-transport-localhost4)
        :std/sync/completion
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/ops/runtime-paths
        :std/sync/threads
        :std/time/time
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/lineage/federated-lineage
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        (except-in :tao3k/kontinuum/reasoning/evolution/features/event-driven-wire-guard/interface Feature)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port) (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-spawn/name))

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

;; ============================================================================
;; Binary Ensemble Wire Node (`make-ensemble-wire-node`)
;;   Wraps a real `ensemble-actor-host` + `EnsembleOverlay` + `PeerScoreLedger`
;;   + UCAN revocation set + live `:std/actor` binary RPC loop.
;; ============================================================================
(defstruct %wire-node
  (host
   did
   overlay
   ledger
   local-eval-fn
   wire-pol
   scoring-pol
   fed-pol
   manifest-path
   local-lease
   revoked-dids
   trusted-issuers
   listen-addr
   actor-thread
   running?
   mtx
   ucan-rejects
   spoof-rejects
   disconnects-triggered
   wire-guard)
  transparent: #t)

(def (ensemble-wire-node? x) (%wire-node? x))

(def (%assert-sealed-wire-policy! pol)
  (let ((v (validate WireTransportPolicySpec pol)))
    (unless (and (eq? (.@ v require_mtls_did) #t)
                 (eq? (.@ v require_ucan_lease) #t)
                 (eq? (.@ v revoke_ucan_on_quarantine) #t)
                 (> (.@ v max_payload_bytes) 0)
                 (<= (.@ v max_payload_bytes) 262144)
                 (> (.@ v rpc_timeout_ms) 0)
                 (= (.@ v require_parity_pct) 100)
                 (= (.@ v max_drift_ppm) 0)
                 (<= (.@ v max_phys_mb) 512))
      (error "ensemble-wire: sealed wire transport policy invariant violated" (.@ v policy_name)))
    v))

(def (make-ensemble-wire-node
       host overlay ledger local-eval-fn!
       wire-policy: (wpol EvolvableWireTransportPolicy.)
       scoring-policy: (spol EvolvablePeerScoringPolicy.)
       federation-policy: (fpol EvolvableFederationPolicy.)
       trusted-issuers: (issuers '())
       manifest-path: (mpath #f))
  (let ((tx (EnsembleWireTransport host)))
    (make-%wire-node
      tx
      (EnsembleWireTransport-did tx)
      overlay
      ledger
      local-eval-fn!
      (%assert-sealed-wire-policy! wpol)
      (validate PeerScoringPolicySpec spol)
      (validate FederationPolicySpec fpol)
      mpath
      #f
      (make-hash-table)
      issuers
      #f
      #f
      #f
      (make-completion-fifo-gate 'evolution-wire-node)
      0 0 0
      (create-evolution-wire-guard))))

(def (ensemble-wire-did node) (%wire-node-did node))
(def (ensemble-wire-listen-addr node)
  (with-completion-fifo-gate (%wire-node-mtx node) (%wire-node-listen-addr node)))
(def (ensemble-wire-overlay node) (%wire-node-overlay node))
(def (ensemble-wire-ledger node) (%wire-node-ledger node))
(def (ensemble-wire-policy node)
  (with-completion-fifo-gate (%wire-node-mtx node) (%wire-node-wire-pol node)))
(def (ensemble-wire-local-lease node)
  (with-completion-fifo-gate (%wire-node-mtx node) (%wire-node-local-lease node)))
(def (ensemble-wire-ucan-rejects node)
  (with-completion-fifo-gate (%wire-node-mtx node) (%wire-node-ucan-rejects node)))
(def (ensemble-wire-spoof-rejects node)
  (with-completion-fifo-gate (%wire-node-mtx node) (%wire-node-spoof-rejects node)))
(def (ensemble-wire-disconnects-triggered node)
  (with-completion-fifo-gate (%wire-node-mtx node) (%wire-node-disconnects-triggered node)))

(def (ensemble-wire-set-policy! node new-pol)
  (let ((v (%assert-sealed-wire-policy! new-pol)))
    (with-completion-fifo-gate (%wire-node-mtx node)
      (set! (%wire-node-wire-pol node) v)
      v)))

(def (ensemble-wire-install-local-lease! node lease)
  (let ((v (validate UcanGossipLease lease)))
    (with-completion-fifo-gate (%wire-node-mtx node)
      (set! (%wire-node-local-lease node) v)
      v)))

(def (ensemble-wire-revoke-did! node peer-did reason: (reason "quarantined"))
  (with-completion-fifo-gate (%wire-node-mtx node)
    (hash-put! (%wire-node-revoked-dids node) peer-did reason)
    #t))

(def (ensemble-wire-did-revoked? node peer-did)
  (with-completion-fifo-gate (%wire-node-mtx node)
    (if (hash-get (%wire-node-revoked-dids node) peer-did) #t #f)))

(def (ensemble-wire-revoked-dids node)
  (with-completion-fifo-gate (%wire-node-mtx node)
    (hash-keys (%wire-node-revoked-dids node))))

;; ============================================================================
;; Stage -2: Zero-Trust mTLS DID + UCAN Lease + Payload Size Gate (SRFI-226 0 B)
;; ============================================================================
(def (%list-has? xs s)
  (let lp ((cur xs))
    (cond ((null? cur) #f)
          ((string=? (car cur) s) #t)
          (else (lp (cdr cur))))))

(def (%verify-stage-minus-two! node src-did lease-json payload-str)
  (let* ((wpol    (ensemble-wire-policy node))
         (issuers (%wire-node-trusted-issuers node))
         (tag     (make-prompt-token 'wire-ucan-stage-m2)))
    (call-with-control-prompt
      tag
      (lambda ()
        (when (and (.@ wpol require_mtls_did)
                   (or (not (string? src-did)) (= (string-length src-did) 0)))
          (abort-to-control-prompt tag (cons #f "missing-mtls-sender-did")))
        (when (or (not (string? lease-json)) (not (string? payload-str))
                  (> (+ (string-length lease-json) (string-length payload-str))
                     (.@ wpol max_payload_bytes)))
          (abort-to-control-prompt tag (cons #f "payload-exceeds-max-bytes")))
        (when (ensemble-wire-did-revoked? node src-did)
          (abort-to-control-prompt tag (cons #f "ucan-capability-revoked")))
        (if (not (.@ wpol require_ucan_lease))
          (cons #t #f)
          (let ((lease (with-catch %ensemble-wire-record-fault-false!
                         (lambda () (ucan-gossip-lease-from-json lease-json)))))
            (unless lease
              (abort-to-control-prompt tag (cons #f "malformed-ucan-lease")))
            (when (.@ lease revoked)
              (abort-to-control-prompt tag (cons #f "ucan-lease-marked-revoked")))
            (unless (ucan-lease-digest-valid? lease)
              (abort-to-control-prompt tag (cons #f "ucan-lease-digest-invalid")))
            (unless (string=? (.@ lease subject_did) src-did)
              (abort-to-control-prompt tag (cons #f "ucan-subject-did-mismatch")))
            (unless (string=? (.@ lease capability) +evolution-gossip-capability+)
              (abort-to-control-prompt tag (cons #f "ucan-capability-scope-denied")))
            (when (and (pair? issuers)
                       (not (%list-has? issuers (.@ lease issuer_did))))
              (abort-to-control-prompt tag (cons #f "ucan-untrusted-issuer")))
            (let ((now-s (inexact->exact (floor (host-clock-now-s)))))
              (when (<= (.@ lease expires_epoch_s) now-s)
                (abort-to-control-prompt tag (cons #f "ucan-lease-expired"))))
            (cons #t lease))))
      (lambda (fail)
        (with-completion-fifo-gate (%wire-node-mtx node)
          (set! (%wire-node-ucan-rejects node) (+ (%wire-node-ucan-rejects node) 1)))
        fail))))

(def (%make-wire-report
       ok? src-did subc ucan-ok? rev-now? disc-now? stage rsn
       n-recv n-prom n-rej score-after state-after)
  (validate WireGossipSyncReport
            (.o ok:                 ok?
                sender_did:         src-did
                subcluster_id:      subc
                ucan_verified:      ucan-ok?
                ucan_revoked_now:   rev-now?
                disconnected_now:   disc-now?
                stage_rejected:     stage
                reason:             rsn
                envelopes_received: n-recv
                envelopes_promoted: n-prom
                envelopes_rejected: n-rej
                sender_score_after: score-after
                sender_state_after: state-after
                rollback_bytes:     0)))

(def (%peer-score-val ledger peer-id)
  (let ((e (gossip-ledger-peer-entry ledger peer-id)))
    (if e (.@ e score) 0)))

(def (%peer-score-st ledger peer-id)
  (let ((e (gossip-ledger-peer-entry ledger peer-id)))
    (if e (.@ e state) "healthy")))

(def (%handle-inbound-push! node src-did lease-json bundle-json)
  (let* ((gate   (%verify-stage-minus-two! node src-did lease-json bundle-json))
         (ledger (%wire-node-ledger node))
         (ov     (%wire-node-overlay node))
         (wpol   (%wire-node-wire-pol node)))
    (if (not (car gate))
      (%json-encode WireGossipSyncReport
                    (%make-wire-report
                      #f src-did "" #f #f #f "wire-ucan-gate" (cdr gate)
                      0 0 1
                      (%peer-score-val ledger src-did)
                      (%peer-score-st ledger src-did)))
      (let* ((lease  (cdr gate))
             (subc   (if lease (.@ lease subcluster_id) ""))
             (bundle (with-catch %ensemble-wire-record-fault-false!
                       (lambda () (federated-json->bundle bundle-json)))))
        (cond
         ((not bundle)
          (%json-encode WireGossipSyncReport
                        (%make-wire-report
                          #f src-did subc #t #f #f "wire-ucan-gate" "malformed-gossip-bundle"
                          0 0 1
                          (%peer-score-val ledger src-did)
                          (%peer-score-st ledger src-did))))
         ;; Cryptographic sender-DID binding: prevent Peer M from spoofing Alice's
         ;; `source_peer_id` inside a payload to frame Alice's GossipSub score!
         ((not (string=? (.@ bundle source_peer_id) src-did))
          (with-completion-fifo-gate (%wire-node-mtx node)
            (set! (%wire-node-spoof-rejects node) (+ (%wire-node-spoof-rejects node) 1)))
          (let* ((spol  (%wire-node-scoring-pol node))
                 (pen   (.@ spol invalid_digest_penalty))
                 (ent   (gossip-ledger-apply-penalty! ledger src-did subc pen))
                 (qnow? (string=? (.@ ent state) "quarantined"))
                 (rev?  (and qnow? (.@ wpol revoke_ucan_on_quarantine)))
                 (disc? #f))
            (when rev?
              (ensemble-wire-revoke-did! node src-did reason: "sender-did-spoof")
              (set! disc? #t)
              (with-completion-fifo-gate (%wire-node-mtx node)
                (set! (%wire-node-disconnects-triggered node)
                      (+ (%wire-node-disconnects-triggered node) 1))))
            (values
              (%json-encode WireGossipSyncReport
                            (%make-wire-report
                              #f src-did subc #t rev? disc?
                              "wire-ucan-gate" "sender-did-spoof-mismatch"
                              (length (.@ bundle envelopes)) 0 (length (.@ bundle envelopes))
                              (.@ ent score) (.@ ent state)))
              disc?)))
         (else
          (let* ((n-env (length (.@ bundle envelopes)))
                 (rep   (gossip-receive-scored!
                          ov ledger bundle subc (%wire-node-local-eval-fn node)
                          federation-policy: (%wire-node-fed-pol node)
                          manifest-path:     (%wire-node-manifest-path node)
                          require-dominance?: #f))
                 (n-prom (.@ rep promoted_count))
                 (n-rej  (+ (.@ rep digest_rejected_count)
                            (.@ rep frozen_rejected_count)
                            (.@ rep hardware_rejected_count)))
                 (stg    (.@ rep stage_reached))
                 (ok?    (and (.@ rep admitted) (> n-prom 0)))
                 (qnow?  (string=? (.@ rep peer_state_after) "quarantined"))
                 (rev?   (and qnow? (.@ wpol revoke_ucan_on_quarantine)))
                 (disc?  #f))
            (when rev?
              (ensemble-wire-revoke-did! node src-did reason: "peer-quarantined")
              (set! disc? #t)
              (with-completion-fifo-gate (%wire-node-mtx node)
                (set! (%wire-node-disconnects-triggered node)
                      (+ (%wire-node-disconnects-triggered node) 1))))
            (values
              (%json-encode WireGossipSyncReport
                            (%make-wire-report
                              ok? src-did subc #t rev? disc? (if ok? "" stg) (.@ rep reason)
                              n-env n-prom (if ok? n-rej (max n-rej n-env))
                              (.@ rep peer_score_after) (.@ rep peer_state_after)))
              disc?))))))))

(def (%handle-inbound-ihave! node src-did lease-json)
  (let ((gate (%verify-stage-minus-two! node src-did lease-json "")))
    (cond
     ((not (car gate)) (cons 'err (cdr gate)))
     ((not (gossip-peer-admitted? (%wire-node-ledger node) src-did)) (cons 'err "peer-quarantined"))
     ((string=? (.@ (ensemble-overlay-status (%wire-node-overlay node)) lifecycle_state)
                "defederated-sovereign")
      (cons 'err "defederated-sovereign"))
     (else
      (cons 'ok (%json-encode GossipIHaveSummary
                              (gossip-build-ihave-summary (%wire-node-overlay node))))))))

(def (%handle-inbound-iwant! node src-did lease-json iwant-json)
  (let ((gate (%verify-stage-minus-two! node src-did lease-json iwant-json)))
    (cond
     ((not (car gate)) (cons 'err (cdr gate)))
     ((not (gossip-peer-admitted? (%wire-node-ledger node) src-did)) (cons 'err "peer-quarantined"))
     ((string=? (.@ (ensemble-overlay-status (%wire-node-overlay node)) lifecycle_state)
                "defederated-sovereign")
      (cons 'err "defederated-sovereign"))
     (else
      (let ((iw (with-catch %ensemble-wire-record-fault-false!
                  (lambda () (%json-decode GossipIWantRequest iwant-json)))))
        (if (not iw)
          (cons 'err "malformed-iwant-request")
          (cons 'ok (federated-bundle->json
                      (gossip-export-iwant-delta (%wire-node-overlay node) iw)))))))))

;; ============================================================================
;; Live mTLS `:std/actor` Server Loop & Peer Dialing
;; ============================================================================
(def (ensemble-wire-start! node listen-addr: (addr (host-transport-inet-address host-transport-localhost4 0)))
  (let ((existing (with-completion-fifo-gate (%wire-node-mtx node)
                    (if (%wire-node-running? node) (%wire-node-listen-addr node) #f))))
    (if existing
      existing
      (let* ((host  (%wire-node-host node))
             (ahost (EnsembleWireTransport-actor-host host))
             (bound (EnsembleWireTransport-listen! host addr))
             (ready (make-completion 'evo-wire-ready)))
        (with-completion-fifo-gate (%wire-node-mtx node)
          (set! (%wire-node-listen-addr node) bound)
          (set! (%wire-node-running? node) #t))
        (let ((th
               (host-thread-spawn/name (string->symbol (string-append "evo-wire-" (%wire-node-did node)))
                 (lambda ()
                   (parameterize ((current-actor-host ahost))
                     (ActorHost-register! ahost +evolution-gossip-actor-name+)
                     (completion-try-post! ready #t)
                     (let loop ()
                       (<- protocol: proto:/kontinuum-evolution-gossip
                           (['gossip-ihave-req lease-json]
                            (let* ((src     (Envelope-source @envelope))
                                   (src-did (if (Handle? src) (Handle-host src) "")))
                              (--> (%handle-inbound-ihave! node src-did lease-json)))
                            (loop))
                           (['gossip-iwant-req lease-json iwant-json]
                            (let* ((src     (Envelope-source @envelope))
                                   (src-did (if (Handle? src) (Handle-host src) "")))
                              (--> (%handle-inbound-iwant! node src-did lease-json iwant-json)))
                            (loop))
                           (['gossip-push-req lease-json bundle-json]
                            (let* ((src     (Envelope-source @envelope))
                                   (src-did (if (Handle? src) (Handle-host src) "")))
                              (let-values (((rep-json disc?)
                                            (let ((r (%handle-inbound-push! node src-did lease-json bundle-json)))
                                              (if (string? r) (values r #f) r))))
                                (--> rep-json)
                                (when disc?
                                  ;; REQ-DELC-70: Per-DID CAS deduplicated disconnect with EventLatch grace (0 sleep!)
                                  (wire-guard-schedule-disconnect!
                                    (%wire-node-wire-guard node)
                                    src-did
                                    (lambda ()
                                      (EnsembleWireTransport-disconnect-peer! host src-did))))))
                            (loop))
                           ('wire-stop
                            (--> 'stopped)))))))))
          (completion-wait! ready)
          (with-completion-fifo-gate (%wire-node-mtx node)
            (set! (%wire-node-actor-thread node) th))
          bound)))))

(def (ensemble-wire-stop! node)
  (wire-guard-stop! (%wire-node-wire-guard node))
  (let-values (((was-run? th)
                (with-completion-fifo-gate (%wire-node-mtx node)
                  (let ((r (%wire-node-running? node))
                        (t (%wire-node-actor-thread node)))
                    (set! (%wire-node-running? node) #f)
                    (set! (%wire-node-actor-thread node) #f)
                    (values r t)))))
    (when was-run?
      (let ((ahost (EnsembleWireTransport-actor-host (%wire-node-host node))))
        (with-catch
          (lambda (e)
            (display "[ensemble-wire] stop-node actor-call failed: " (host-console-error-port))
            (display-exception e (host-console-error-port)))
          (lambda ()
            (parameterize ((current-actor-host ahost))
              (actor-call (Handle (%wire-node-did node) +evolution-gossip-actor-name+)
                          'wire-stop proto:/kontinuum-evolution-gossip timeout: 2.0))))
        (when th (with-catch %ensemble-wire-record-fault! (lambda () (host-thread-join! th))))))))

(def (ensemble-wire-connect-peer! node remote-did remote-addrs)
  ;; Retry briefly if a recently-severed mTLS connection is still draining out
  ;; of the underlying network connection pool on loopback reconnect.
  ;; REQ-DELC-70: Stop-cancellable bounded exponential EventLatch backoff (ZERO thread-sleep!).
  (let ((guard (%wire-node-wire-guard node)))
    (let loop ((attempts 0))
      (with-catch
        (lambda (e)
          (if (and (< attempts 3)
                   (wire-guard-wait-backoff! guard attempts))
            (loop (+ attempts 1))
            (raise e)))
        (lambda ()
          (EnsembleWireTransport-connect! (%wire-node-host node) remote-did remote-addrs))))))

;; ============================================================================
;; Client-Side Binary mTLS RPCs (`push-bundle!` & 2-Phase Lazy `sync-peer!`)
;; ============================================================================
(def (%wire-rpc-call node remote-did msg)
  (let* ((ahost (EnsembleWireTransport-actor-host (%wire-node-host node)))
         (tmo-s (/ (exact->inexact (.@ (%wire-node-wire-pol node) rpc_timeout_ms)) 1000.0))
         (dest  (Handle remote-did +evolution-gossip-actor-name+)))
    (parameterize ((current-actor-host ahost))
      (let ((res (actor-call dest msg proto:/kontinuum-evolution-gossip timeout: tmo-s)))
        (if (evolution-peer-disconnected-reply? res)
          (error "remote evolution wire peer disconnected" (evolution-peer-disconnected-did res))
          res)))))

(def (ensemble-wire-push-bundle! node remote-did bundle-or-json lease: (lease-arg #f))
  (let* ((lease  (or lease-arg (%wire-node-local-lease node)))
         (ljson  (if (string? lease) lease (ucan-gossip-lease->json lease)))
         (bjson  (if (string? bundle-or-json) bundle-or-json (federated-bundle->json bundle-or-json)))
         (rep-s  (%wire-rpc-call node remote-did ['gossip-push-req ljson bjson])))
    (%json-decode WireGossipSyncReport rep-s)))

(def (%wire-ae-result ok? rdid rsubc miss skip? denv prom rej sc st stage rsn rb)
  (validate WireAntiEntropyResult
            (.o ok: ok? remote_did: rdid remote_subcluster: rsubc
                missing_keys_count: miss delta_rpc_skipped: skip?
                delta_envelopes: denv envelopes_promoted: prom envelopes_rejected: rej
                remote_score_after: sc remote_state_after: st
                stage_rejected: stage reason: rsn rollback_bytes: rb)))

(def (ensemble-wire-sync-peer! node remote-did remote-subcluster lease: (lease-arg #f))
  (let* ((lease  (or lease-arg (ensemble-wire-local-lease node)))
         (ljson  (if (string? lease) lease (ucan-gossip-lease->json lease)))
         (ov     (%wire-node-overlay node))
         (ledger (%wire-node-ledger node))
         (wpol   (ensemble-wire-policy node))
         (ih-res (%wire-rpc-call node remote-did ['gossip-ihave-req ljson])))
    (if (not (and (pair? ih-res) (eq? (car ih-res) 'ok) (string? (cdr ih-res))))
      (%wire-ae-result #f remote-did remote-subcluster 0 #t 0 0 0
                       (%peer-score-val ledger remote-did) (%peer-score-st ledger remote-did)
                       "wire-ucan-gate" (if (pair? ih-res) (cdr ih-res) "ihave-failed") 0)
      (let ((ih-sum (with-catch %ensemble-wire-record-fault-false!
                      (lambda () (%json-decode GossipIHaveSummary (cdr ih-res))))))
        (if (not ih-sum)
          (%wire-ae-result #f remote-did remote-subcluster 0 #t 0 0 1
                           (%peer-score-val ledger remote-did) (%peer-score-st ledger remote-did)
                           "wire-ucan-gate" "malformed-ihave-summary" 0)
          (let* ((iw-req (gossip-compute-iwant ov ih-sum))
                 (miss-n (length (.@ iw-req missing_keys))))
            (if (= miss-n 0)
              (%wire-ae-result #t remote-did remote-subcluster 0 #t 0 0 0
                               (%peer-score-val ledger remote-did) (%peer-score-st ledger remote-did)
                               "" "converged-zero-delta" 0)
              (let* ((iw-json (%json-encode GossipIWantRequest iw-req))
                     (dl-res  (%wire-rpc-call node remote-did ['gossip-iwant-req ljson iw-json])))
                (cond
                 ((not (and (pair? dl-res) (eq? (car dl-res) 'ok) (string? (cdr dl-res))))
                  (%wire-ae-result #f remote-did remote-subcluster miss-n #f 0 0 0
                                   (%peer-score-val ledger remote-did) (%peer-score-st ledger remote-did)
                                   "wire-ucan-gate" (if (pair? dl-res) (cdr dl-res) "iwant-failed") 0))
                 ((> (string-length (cdr dl-res)) (.@ wpol max_payload_bytes))
                  (%wire-ae-result #f remote-did remote-subcluster miss-n #f 0 0 1
                                   (%peer-score-val ledger remote-did) (%peer-score-st ledger remote-did)
                                   "wire-ucan-gate" "payload-exceeds-max-bytes" 0))
                 (else
                  (let ((bndl (with-catch %ensemble-wire-record-fault-false!
                                (lambda () (federated-json->bundle (cdr dl-res))))))
                    (cond
                     ((not bndl)
                      (%wire-ae-result #f remote-did remote-subcluster miss-n #f 0 0 1
                                       (%peer-score-val ledger remote-did) (%peer-score-st ledger remote-did)
                                       "wire-ucan-gate" "malformed-gossip-bundle" 0))
                     ;; Pull-path cryptographic sender-DID binding: block remote-did from framing another peer!
                     ((not (string=? (.@ bndl source_peer_id) remote-did))
                      (with-completion-fifo-gate (%wire-node-mtx node)
                        (set! (%wire-node-spoof-rejects node) (+ (%wire-node-spoof-rejects node) 1)))
                      (let* ((pen (let ((sp (%wire-node-scoring-pol node))) (.@ sp invalid_digest_penalty)))
                             (ent (gossip-ledger-apply-penalty! ledger remote-did remote-subcluster pen)))
                        (when (and (string=? (.@ ent state) "quarantined") (.@ wpol revoke_ucan_on_quarantine))
                          (ensemble-wire-revoke-did! node remote-did reason: "pull-sender-did-spoof"))
                        (%wire-ae-result #f remote-did remote-subcluster miss-n #f
                                         (length (.@ bndl envelopes)) 0 (length (.@ bndl envelopes))
                                         (.@ ent score) (.@ ent state)
                                         "wire-ucan-gate" "sender-did-spoof-mismatch" 0)))
                     (else
                      (let* ((n-env  (length (.@ bndl envelopes)))
                             (rep    (gossip-receive-scored!
                                       ov ledger bndl remote-subcluster (%wire-node-local-eval-fn node)
                                       source-peer-id: remote-did
                                       federation-policy: (%wire-node-fed-pol node)
                                       manifest-path:     (%wire-node-manifest-path node)
                                       require-dominance?: #f))
                             (n-prom (.@ rep promoted_count))
                             (n-rej  (+ (.@ rep digest_rejected_count)
                                        (.@ rep frozen_rejected_count)
                                        (.@ rep hardware_rejected_count)))
                             (ok?    (and (.@ rep admitted) (> n-prom 0))))
                        (%wire-ae-result ok? remote-did remote-subcluster miss-n #f n-env n-prom n-rej
                                         (.@ rep peer_score_after) (.@ rep peer_state_after)
                                         (if ok? "" (.@ rep stage_reached))
                                         (.@ rep reason) (.@ rep srfi_rollback_bytes))))))))))))))))
