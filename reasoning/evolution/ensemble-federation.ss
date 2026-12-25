;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Runtime.evolution` — Ensemble Network Overlay,
;;; Sub-Cluster Partitioning, Dynamic Federation / De-Federation / Re-Federation
;;; & GossipSub-Inspired Mesh Dissemination
;;; (`runtime/evolution/ensemble-federation.ss`).
;;;
;;; Architecture:
;;;   Standalone, domain-agnostic top-level `Runtime.evolution` component with
;;;   ZERO server/HTTP/MESH/FFI coupling. Composes directly over:
;;;     - `declarative-engine.ss` (generic `Evolvable.` + SRFI-226 frozen seal)
;;;     - `lineage-registry.ss`   (persistent ETS-style champion custody ledger)
;;;     - `federated-lineage.ss`  (3-stage SRFI-226 digest + frozen + oracle gate)
;;;   and adds the network-layer overlay plane inspired by Gerbil's Ensemble
;;;   (`:std/ensemble/network`) and libp2p GossipSub:
;;;     1. 5th Independent Declarative `Evolvable.` Domain:
;;;          `EvolvableEnsembleOverlayPolicy.` (`:: @ [EnsembleOverlayPolicy. Evolvable.]`)
;;;          exposes GossipSub mesh overlay genes (`mesh_degree_d`, `mesh_degree_low`,
;;;          `mesh_degree_high`, `gossip_lazy_factor`, `anti_entropy_interval_ms`)
;;;          while sealing sovereignty & safety invariants (`require_zero_trust_digest`,
;;;          `require_frozen_seal`, `allow_defederated_import`, `require_parity_pct`,
;;;          `max_drift_ppm`, `max_phys_mb`) via SRFI-226 `0`-byte gate.
;;;     2. Sub-Cluster Partitioning & Explicit Signed Bridges:
;;;          Nodes join topic-scoped sub-clusters (`cluster-alpha`, `cluster-beta`, ...).
;;;          Unbridged foreign sub-cluster envelopes are blocked at Stage 0
;;;          (`subcluster-partition-blocked`, `0 B` SRFI-226 abort).
;;;     3. Dynamic Federation / De-Federation / Re-Federation State Machine:
;;;          `defederate!` instantaneously detaches into `defederated-sovereign`:
;;;            - Stage 0 blocks ALL inbound gossip (`0 B` SRFI-226), even same-cluster;
;;;            - Outbound gossip is silenced (`0` envelopes exported);
;;;            - Local ETS/lineage champions & live serving continue uninterrupted!
;;;          `refederate!` rejoins a sub-cluster under an incremented monotonic
;;;          `federation_epoch`, advertises lazy `IHave` digests, and passes every
;;;          remote champion through the full 4-Stage Zero-Trust Qualification Gate!

(export EnsembleOverlayPolicySpec
        EnsembleOverlayPolicy.
        EvolvableEnsembleOverlayPolicy.
        EnsemblePeerLink
        EnsembleOverlayStatus
        EnsembleLifecycleTransition
        EnsembleGossipSyncReport
        ensemble-lifecycle-state-valid?
        ensemble-identifier-valid?
        ensemble-overlay-policy-sealed?
        ensemble-federation-prototypes-sealed?
        ensemble-run-overlay-policy-evolution!
        make-ensemble-overlay
        ensemble-overlay?
        ensemble-overlay-status
        ensemble-overlay-policy
        ensemble-overlay-set-policy!
        ensemble-join-subcluster!
        ensemble-bridge-subclusters!
        ensemble-defederate!
        ensemble-refederate!
        ensemble-export-gossip
        ensemble-receive-gossip!)

(import (only-in :clan/poo/object .def .o .@ .ref .slot? force-object)
        :std/encoding/json
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/lineage/federated-lineage
        :tao3k/kontinuum/reasoning/lineage/ascent-lineage-oracle)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; Domain 5: Declarative `EvolvableEnsembleOverlayPolicy.`
;;   `(:: @ [EnsembleOverlayPolicy. Evolvable.])`
;; ============================================================================
(def EnsembleOverlayPolicySpec
  (Record
    policy_name:               [String]
    mesh_degree_d:             [Integer]
    mesh_degree_low:           [Integer]
    mesh_degree_high:          [Integer]
    gossip_lazy_factor:        [Integer]
    anti_entropy_interval_ms:  [Integer]
    require_zero_trust_digest: [Bool]
    require_frozen_seal:       [Bool]
    allow_defederated_import:  [Bool]
    require_parity_pct:        [Integer]
    max_drift_ppm:             [Integer]
    max_phys_mb:               [Integer]))

(.def (EnsembleOverlayPolicy. self)
  policy_name:               "ensemble-overlay-base"
  mesh_degree_d:             4
  mesh_degree_low:           2
  mesh_degree_high:          6
  gossip_lazy_factor:        2
  anti_entropy_interval_ms:  2000
  require_zero_trust_digest: #t
  require_frozen_seal:       #t
  allow_defederated_import:  #f
  require_parity_pct:        100
  max_drift_ppm:             0
  max_phys_mb:               512)

(def EvolvableEnsembleOverlayPolicy.
  (.o (:: @ [EnsembleOverlayPolicy. Evolvable.])
      evolvable_domain:    "runtime-evolution-ensemble-overlay"
      evolvable_contract:  EnsembleOverlayPolicySpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:
      (list (evolution-int-gene    "mesh_degree_d"            2 8 1)
            (evolution-int-gene    "mesh_degree_low"          1 4 1)
            (evolution-int-gene    "mesh_degree_high"         4 12 1)
            (evolution-int-gene    "gossip_lazy_factor"       1 6 1)
            (evolution-choice-gene "anti_entropy_interval_ms" '(500 1000 2000 5000 10000 30000)))
      frozen_slots:
      '("require_zero_trust_digest"
        "require_frozen_seal"
        "allow_defederated_import"
        "require_parity_pct"
        "max_drift_ppm"
        "max_phys_mb")))

;; Eagerly materialize concrete policy prototypes at load time for lock-free multicore reads.
(force-object EnsembleOverlayPolicy.)
(force-object EvolvableEnsembleOverlayPolicy.)

;; Load-time immutable O(1) string set of valid ensemble overlay lifecycle states.
(def +ensemble-lifecycle-state-set+
  (let ((ht (make-hash-table size: 8)))
    (hash-put! ht "federated" #t)
    (hash-put! ht "subcluster-partitioned" #t)
    (hash-put! ht "defederated-sovereign" #t)
    ht))

(def (ensemble-lifecycle-state-valid? st) => :boolean
  (if (and (string? st) (hash-key? +ensemble-lifecycle-state-set+ st)) #t #f))

;; Zero-alloc single-pass scanner rejecting empty strings or ASCII control characters.
(def (ensemble-identifier-valid? s) => :boolean
  (if (not (string? s))
    #f
    (let ((n (string-length s)))
      (if (fx= n 0)
        #f
        (:- (let lp ((i 0))
              (cond
                ((fx>= i n) #t)
                ((fx<= (char->integer (string-ref s i)) 31) #f)
                (else (lp (fx+ i 1)))))
            :boolean)))))

;; ============================================================================
;; Strongly-Typed `json-proto` Overlay Topology, Lifecycle & Sync Contracts
;; ============================================================================
(def EnsemblePeerLink
  (Record
    peer_id:       [String]
    subcluster_id: [String]
    role:          [String]
    mesh_active:   [Bool]))

(def EnsembleOverlayStatus
  (Record
    node_id:                     [String]
    lifecycle_state:             [String]
    subcluster_id:               [String]
    federation_epoch:            [Integer]
    bridged_clusters:            [(List String)]
    mesh_peers:                  [(List EnsemblePeerLink)]
    overlay_policy:              [EnsembleOverlayPolicySpec]
    ihave_digests:               [(List String)]
    inbound_blocked_partition:   [Integer]
    inbound_blocked_defederated: [Integer]
    outbound_silenced_count:     [Integer]
    transitions_total:           [Integer]))

(def EnsembleLifecycleTransition
  (Record
    node_id:             [String]
    action:              [String]
    prev_state:          [String]
    next_state:          [String]
    subcluster_id:       [String]
    federation_epoch:    [Integer]
    reason:              [String]
    srfi_rollback_bytes: [Integer]
    ok:                  [Bool]))

(def EnsembleGossipSyncReport
  (Record
    node_id:              [String]
    lifecycle_state:      [String]
    local_subcluster_id:  [String]
    source_subcluster_id: [String]
    stage_zero_admitted:  [Bool]
    stage_zero_reason:    [String]
    srfi_rollback_bytes:  [Integer]
    sync_report:          [FederatedSyncReport]))

;; ============================================================================
;; Domain 5 Self-Contained Evolution Runner (`EvolvableEnsembleOverlayPolicy.`)
;; ============================================================================
(def (ensemble-run-overlay-policy-evolution!
       snapshot-path: (snap-path (runtime-scratch-path "runtime_evolved_ensemble_overlay_policy.json")))
  (let ((oracle!
         (lambda (cand)
           (let* ((d    (.@ cand mesh_degree_d))
                  (dlo  (.@ cand mesh_degree_low))
                  (dhi  (.@ cand mesh_degree_high))
                  (lazy (.@ cand gossip_lazy_factor))
                  (ae   (.@ cand anti_entropy_interval_ms))
                  (rzt  (.@ cand require_zero_trust_digest))
                  (rfs  (.@ cand require_frozen_seal))
                  (adi  (.@ cand allow_defederated_import))
                  (rpar (.@ cand require_parity_pct))
                  (mdr  (.@ cand max_drift_ppm))
                  (mphy (.@ cand max_phys_mb))
                  (deg-ok (and (<= dlo d) (<= d dhi)))
                  (ae-bonus (cond ((<= ae 500) 400)
                                  ((<= ae 1000) 280)
                                  ((<= ae 2000) 150)
                                  (else 40)))
                  (spd (+ 1650 (* d 45) (* lazy 60) ae-bonus))
                  (ok  (and deg-ok
                            (eq? rzt #t)
                            (eq? rfs #t)
                            (eq? adi #f)
                            (= rpar 100)
                            (= mdr 0)
                            (<= mphy 512))))
             (.o score_milli: (+ spd 320)
                 speedup_milli: spd
                 accept_pct: (min 100 (+ 84 (* lazy 3)))
                 parity_pct: rpar
                 drift_ppm: mdr
                 peak_phys_mb: (min mphy 256)
                 peak_mtl_mb: 64
                 nan_inf: 0
                 extra_ok: ok
                 extra_reason: (if ok "ok" "invalid-gossipsub-degree-bounds"))))))
    (run-evolution-engine!
      EvolvableEnsembleOverlayPolicy. oracle!
      tag-prefix: "ens-ov"
      snapshot-path: snap-path)))

;; ============================================================================
;; Ensemble Overlay Controller (`make-ensemble-overlay`)
;;   Zero HTTP/MESH/FFI coupling; wraps any `make-lineage-registry` instance.
;; ============================================================================
(def (%list-has-string? xs s)
  (let lp ((cur xs))
    (cond ((null? cur) #f)
          ((string=? (car cur) s) #t)
          (else (lp (cdr cur))))))

(def (%list-remove-string xs s)
  (let lp ((cur xs) (acc '()))
    (cond ((null? cur) (reverse acc))
          ((string=? (car cur) s) (lp (cdr cur) acc))
          (else (lp (cdr cur) (cons (car cur) acc))))))

(def (%normalize-peer-links peers cluster-id max-deg)
  (let lp ((xs peers) (n 0) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((raw (car xs))
             (pid (cond ((string? raw) raw)
                        ((and (hash-table? raw) (string? (hash-get raw "peer_id")))
                         (hash-get raw "peer_id"))
                        ((.slot? raw 'peer_id) (.@ raw peer_id))
                        (else "peer-unknown")))
             (cid (cond ((and (hash-table? raw) (string? (hash-get raw "subcluster_id")))
                         (hash-get raw "subcluster_id"))
                        ((and (not (string? raw)) (not (hash-table? raw)) (.slot? raw 'subcluster_id))
                         (.@ raw subcluster_id))
                        (else cluster-id)))
             (active (fx< n max-deg))
             (peer-role (if active "eager-mesh" "lazy-gossip"))
             (lnk (validate EnsemblePeerLink
                            (.o peer_id: pid
                                subcluster_id: cid
                                role: peer-role
                                mesh_active: active))))
        (lp (cdr xs) (fx+ n 1) (cons lnk acc))))))

(def (%registry-ihave-digests reg node-id)
  (let ((b (federated-export-bundle reg node-id)))
    (map (lambda (env) (.@ env content_digest)) (.@ b envelopes))))

(def (%empty-federated-bundle node-id reg)
  (let* ((man (lineage-registry-manifest-snapshot reg))
         (dom (.@ man registry_id))
         (dig (federated-bundle-digest 1 node-id dom '())))
    (validate FederatedGossipBundle
              (.o bundle_version: 1
                  source_peer_id: node-id
                  domain: dom
                  envelopes: '()
                  bundle_digest: dig))))

(def (%empty-stage-zero-sync-report node-id source-peer-id reg)
  (validate FederatedSyncReport
            (.o local_peer_id:          node-id
                source_peer_id:         source-peer-id
                federation_policy_name: (.@ EvolvableFederationPolicy. policy_name)
                envelopes_received:     0
                envelopes_admitted:     0
                envelopes_promoted:     0
                digest_rejects:         0
                frozen_seal_rejects:    0
                oracle_rejects:         0
                pareto_skips:           0
                srfi_rollback_bytes:    0
                manifest_path:          (lineage-registry-manifest-path reg)
                decisions:              '())))

(defstruct ensemble-overlay-state
  (node-id
   registry
   state-mtx
   lifecycle-state
   subcluster-id
   federation-epoch
   bridged-clusters
   mesh-peers
   overlay-policy
   inbound-blocked-partition
   inbound-blocked-defederated
   outbound-silenced-count
   transitions-total)
  transparent: #t)

(def (ensemble-overlay? x) (ensemble-overlay-state? x))

(def (ensemble-overlay-policy-sealed? pol) => :boolean
  (if (or (boolean? pol) (null? pol) (string? pol) (number? pol) (symbol? pol)
          (not (.slot? pol 'policy_name))
          (not (.slot? pol 'mesh_degree_low))
          (not (.slot? pol 'mesh_degree_d))
          (not (.slot? pol 'mesh_degree_high))
          (not (.slot? pol 'gossip_lazy_factor))
          (not (.slot? pol 'anti_entropy_interval_ms))
          (not (.slot? pol 'require_zero_trust_digest))
          (not (.slot? pol 'require_frozen_seal))
          (not (.slot? pol 'allow_defederated_import))
          (not (.slot? pol 'require_parity_pct))
          (not (.slot? pol 'max_drift_ppm))
          (not (.slot? pol 'max_phys_mb)))
    #f
    (let ((pname (.@ pol policy_name))
          (dlo   (.@ pol mesh_degree_low))
          (d     (.@ pol mesh_degree_d))
          (dhi   (.@ pol mesh_degree_high))
          (lazy  (.@ pol gossip_lazy_factor))
          (ae    (.@ pol anti_entropy_interval_ms))
          (rpar  (.@ pol require_parity_pct))
          (mdr   (.@ pol max_drift_ppm))
          (mphy  (.@ pol max_phys_mb)))
      (and (ensemble-identifier-valid? pname)
           (eq? (.@ pol require_zero_trust_digest) #t)
           (eq? (.@ pol require_frozen_seal) #t)
           (eq? (.@ pol allow_defederated_import) #f)
           (fixnum? rpar) (fx= rpar 100)
           (fixnum? mdr)  (fx= mdr 0)
           (fixnum? mphy) (fx> mphy 0) (fx<= mphy 512)
           (fixnum? lazy) (fx>= lazy 1)
           (fixnum? ae)   (fx> ae 0)
           (fixnum? dlo) (fixnum? d) (fixnum? dhi)
           (fx>= dlo 1) (fx<= dlo d) (fx<= d dhi)))))

(def (ensemble-federation-prototypes-sealed?) => :boolean
  (and (ensemble-overlay-policy-sealed? EnsembleOverlayPolicy.)
       (ensemble-overlay-policy-sealed? EvolvableEnsembleOverlayPolicy.)
       (string=? (.@ EvolvableEnsembleOverlayPolicy. evolvable_domain)
                 "runtime-evolution-ensemble-overlay")
       (fx= (hash-length +ensemble-lifecycle-state-set+) 3)))

(def (%assert-sealed-overlay-policy! pol)
  (let ((vpol (validate EnsembleOverlayPolicySpec pol)))
    (unless (ensemble-overlay-policy-sealed? vpol)
      (error "ensemble-federation: sealed overlay policy invariant violated" (.@ vpol policy_name)))
    vpol))

(def (make-ensemble-overlay registry
                            node-id: (node-id "ensemble-node-alpha")
                            subcluster-id: (cluster-id "cluster-alpha")
                            peers: (peers '())
                            overlay-policy: (ov-pol EvolvableEnsembleOverlayPolicy.)
                            initial-state: (init-state "federated"))
  (let ((mpath (lineage-registry-manifest-path registry)))
    (unless (ensemble-identifier-valid? mpath)
      (error "ensemble-federation: invalid lineage registry manifest path" mpath)))
  (unless (ensemble-identifier-valid? node-id)
    (error "ensemble-federation: invalid node-id" node-id))
  (unless (ensemble-lifecycle-state-valid? init-state)
    (error "ensemble-federation: invalid initial lifecycle state" init-state))
  (unless (ensemble-identifier-valid? cluster-id)
    (error "ensemble-federation: invalid subcluster-id" cluster-id))
  (let* ((vpol   (%assert-sealed-overlay-policy! ov-pol))
         (dhi    (.@ vpol mesh_degree_high))
         (plinks (%normalize-peer-links peers cluster-id dhi)))
    (make-ensemble-overlay-state
      node-id registry (make-completion-fifo-gate 'ensemble-overlay)
      init-state cluster-id 1 '() plinks vpol 0 0 0 0)))

(def (ensemble-overlay-policy ov)
  (with-completion-fifo-gate (ensemble-overlay-state-state-mtx ov)
    (ensemble-overlay-state-overlay-policy ov)))

(def (ensemble-overlay-set-policy! ov new-pol)
  (let ((vpol (%assert-sealed-overlay-policy! new-pol)))
    (with-completion-fifo-gate (ensemble-overlay-state-state-mtx ov)
      (set! (ensemble-overlay-state-overlay-policy ov) vpol)
      vpol)))

(def (ensemble-overlay-status ov)
  (let-values (((nid st cid ep br peers pol ibp ibd osc tt reg)
                (with-completion-fifo-gate (ensemble-overlay-state-state-mtx ov)
                  (values (ensemble-overlay-state-node-id ov)
                          (ensemble-overlay-state-lifecycle-state ov)
                          (ensemble-overlay-state-subcluster-id ov)
                          (ensemble-overlay-state-federation-epoch ov)
                          (ensemble-overlay-state-bridged-clusters ov)
                          (ensemble-overlay-state-mesh-peers ov)
                          (validate EnsembleOverlayPolicySpec
                                    (ensemble-overlay-state-overlay-policy ov))
                          (ensemble-overlay-state-inbound-blocked-partition ov)
                          (ensemble-overlay-state-inbound-blocked-defederated ov)
                          (ensemble-overlay-state-outbound-silenced-count ov)
                          (ensemble-overlay-state-transitions-total ov)
                          (ensemble-overlay-state-registry ov)))))
    (validate EnsembleOverlayStatus
              (.o node_id:                     nid
                  lifecycle_state:             st
                  subcluster_id:               cid
                  federation_epoch:            ep
                  bridged_clusters:            br
                  mesh_peers:                  peers
                  overlay_policy:              pol
                  ihave_digests:               (if (string=? st "defederated-sovereign")
                                                 '()
                                                 (%registry-ihave-digests reg nid))
                  inbound_blocked_partition:   ibp
                  inbound_blocked_defederated: ibd
                  outbound_silenced_count:     osc
                  transitions_total:           tt))))

;; ============================================================================
;; Dynamic Lifecycle Transitions:
;;   join-subcluster / bridge / defederate / refederate
;; ============================================================================
(def (ensemble-join-subcluster! ov cluster-id (peers '()))
  (let-values (((ok? nid prev next cid ep tr-reason)
                (with-completion-fifo-gate (ensemble-overlay-state-state-mtx ov)
                  (let* ((nid  (ensemble-overlay-state-node-id ov))
                         (prev (ensemble-overlay-state-lifecycle-state ov))
                         (cid0 (ensemble-overlay-state-subcluster-id ov))
                         (ep0  (ensemble-overlay-state-federation-epoch ov)))
                    (cond
                     ((string=? prev "defederated-sovereign")
                      (values #f nid prev prev cid0 ep0 "join-denied-while-defederated"))
                     ((not (ensemble-identifier-valid? cluster-id))
                      (values #f nid prev prev cid0 ep0 "invalid-subcluster-id"))
                     (else
                      (let* ((dhi    (.@ (ensemble-overlay-state-overlay-policy ov) mesh_degree_high))
                             (plinks (%normalize-peer-links peers cluster-id dhi))
                             (br     (%list-remove-string (ensemble-overlay-state-bridged-clusters ov) cluster-id))
                             (next   (if (null? br) "subcluster-partitioned" "federated"))
                             (ep1    (fx+ ep0 1)))
                        (set! (ensemble-overlay-state-subcluster-id ov) cluster-id)
                        (set! (ensemble-overlay-state-bridged-clusters ov) br)
                        (set! (ensemble-overlay-state-mesh-peers ov) plinks)
                        (set! (ensemble-overlay-state-lifecycle-state ov) next)
                        (set! (ensemble-overlay-state-federation-epoch ov) ep1)
                        (set! (ensemble-overlay-state-transitions-total ov)
                              (fx+ (ensemble-overlay-state-transitions-total ov) 1))
                        (values #t nid prev next cluster-id ep1 "subcluster-mesh-joined"))))))))
    (validate EnsembleLifecycleTransition
              (.o node_id: nid
                  action: "join-subcluster"
                  prev_state: prev
                  next_state: next
                  subcluster_id: cid
                  federation_epoch: ep
                  reason: tr-reason
                  srfi_rollback_bytes: 0
                  ok: ok?))))

(def (ensemble-bridge-subclusters! ov remote-cluster-id (enable? #t))
  (let-values (((status nid prev next cid ep tr-reason)
                (with-completion-fifo-gate (ensemble-overlay-state-state-mtx ov)
                  (let* ((nid  (ensemble-overlay-state-node-id ov))
                         (prev (ensemble-overlay-state-lifecycle-state ov))
                         (cid  (ensemble-overlay-state-subcluster-id ov))
                         (ep   (ensemble-overlay-state-federation-epoch ov)))
                    (cond
                     ((string=? prev "defederated-sovereign")
                      (values 'defed nid prev prev cid ep "bridge-denied-while-defederated"))
                     ((or (not (ensemble-identifier-valid? remote-cluster-id))
                          (string=? remote-cluster-id cid))
                      (values 'invalid nid prev prev cid ep "invalid-bridge-target"))
                     (else
                      (let* ((br0 (ensemble-overlay-state-bridged-clusters ov))
                             (br1 (if enable?
                                    (if (%list-has-string? br0 remote-cluster-id)
                                      br0
                                      (cons remote-cluster-id br0))
                                    (%list-remove-string br0 remote-cluster-id)))
                             (next (if (null? br1) "subcluster-partitioned" "federated"))
                             (ep1  (fx+ ep 1)))
                        (set! (ensemble-overlay-state-bridged-clusters ov) br1)
                        (set! (ensemble-overlay-state-lifecycle-state ov) next)
                        (set! (ensemble-overlay-state-federation-epoch ov) ep1)
                        (set! (ensemble-overlay-state-transitions-total ov)
                              (fx+ (ensemble-overlay-state-transitions-total ov) 1))
                        (values 'ok nid prev next cid ep1
                                (if enable?
                                  (string-append "bridge-opened:" remote-cluster-id)
                                  (string-append "bridge-closed:" remote-cluster-id))))))))))
    (if (eq? status 'ok)
      (validate EnsembleLifecycleTransition
                (.o node_id: nid action: "bridge" prev_state: prev next_state: next
                    subcluster_id: cid federation_epoch: ep reason: tr-reason
                    srfi_rollback_bytes: 0 ok: #t))
      (let ((tag (make-prompt-token 'ensemble-overlay-bridge-gate)))
        (call-with-control-prompt
          tag
          (lambda () (abort-to-control-prompt tag tr-reason))
          (lambda (abort-reason)
            (validate EnsembleLifecycleTransition
                      (.o node_id: nid action: "bridge" prev_state: prev next_state: prev
                          subcluster_id: cid federation_epoch: ep reason: abort-reason
                          srfi_rollback_bytes: 0 ok: #f))))))))

(def (ensemble-defederate! ov (defed-reason "sovereign-detachment"))
  (unless (ensemble-identifier-valid? defed-reason)
    (error "ensemble-federation: invalid defederate reason" defed-reason))
  (let-values (((nid prev cid ep1)
                (with-completion-fifo-gate (ensemble-overlay-state-state-mtx ov)
                  (let* ((nid  (ensemble-overlay-state-node-id ov))
                         (prev (ensemble-overlay-state-lifecycle-state ov))
                         (cid  (ensemble-overlay-state-subcluster-id ov))
                         (ep1  (fx+ (ensemble-overlay-state-federation-epoch ov) 1)))
                    (set! (ensemble-overlay-state-lifecycle-state ov) "defederated-sovereign")
                    (set! (ensemble-overlay-state-bridged-clusters ov) '())
                    (set! (ensemble-overlay-state-federation-epoch ov) ep1)
                    (set! (ensemble-overlay-state-transitions-total ov)
                          (fx+ (ensemble-overlay-state-transitions-total ov) 1))
                    (values nid prev cid ep1)))))
    (validate EnsembleLifecycleTransition
              (.o node_id: nid
                  action: "defederate"
                  prev_state: prev
                  next_state: "defederated-sovereign"
                  subcluster_id: cid
                  federation_epoch: ep1
                  reason: defed-reason
                  srfi_rollback_bytes: 0
                  ok: #t))))

(def (ensemble-refederate! ov cluster-id (peers '()))
  (let-values (((ok? nid prev next cid ep1 tr-reason)
                (with-completion-fifo-gate (ensemble-overlay-state-state-mtx ov)
                  (let* ((nid  (ensemble-overlay-state-node-id ov))
                         (prev (ensemble-overlay-state-lifecycle-state ov))
                         (cid0 (ensemble-overlay-state-subcluster-id ov))
                         (ep0  (ensemble-overlay-state-federation-epoch ov)))
                    (if (not (ensemble-identifier-valid? cluster-id))
                      (values #f nid prev prev cid0 ep0 "invalid-subcluster-id")
                      (let* ((dhi    (.@ (ensemble-overlay-state-overlay-policy ov) mesh_degree_high))
                             (plinks (%normalize-peer-links peers cluster-id dhi))
                             (ep1    (fx+ ep0 1)))
                        (set! (ensemble-overlay-state-subcluster-id ov) cluster-id)
                        (set! (ensemble-overlay-state-mesh-peers ov) plinks)
                        (set! (ensemble-overlay-state-lifecycle-state ov) "federated")
                        (set! (ensemble-overlay-state-federation-epoch ov) ep1)
                        (set! (ensemble-overlay-state-transitions-total ov)
                              (fx+ (ensemble-overlay-state-transitions-total ov) 1))
                        (values #t nid prev "federated" cluster-id ep1
                                (string-append "refederated-into:" cluster-id))))))))
    (validate EnsembleLifecycleTransition
              (.o node_id: nid
                  action: "refederate"
                  prev_state: prev
                  next_state: next
                  subcluster_id: cid
                  federation_epoch: ep1
                  reason: tr-reason
                  srfi_rollback_bytes: 0
                  ok: ok?))))

;; ============================================================================
;; Stage 0 Ensemble Overlay Gated Gossip Export & Receive (4-Stage Zero-Trust!)
;; ============================================================================
(def (ensemble-export-gossip ov)
  (let-values (((silenced? nid reg)
                (with-completion-fifo-gate (ensemble-overlay-state-state-mtx ov)
                  (let ((nid (ensemble-overlay-state-node-id ov))
                        (st  (ensemble-overlay-state-lifecycle-state ov))
                        (reg (ensemble-overlay-state-registry ov)))
                    (if (string=? st "defederated-sovereign")
                      (begin
                        (set! (ensemble-overlay-state-outbound-silenced-count ov)
                              (fx+ (ensemble-overlay-state-outbound-silenced-count ov) 1))
                        (values #t nid reg))
                      (values #f nid reg))))))
    (if silenced?
      (%empty-federated-bundle nid reg)
      (federated-export-bundle reg nid))))

(def (%extract-source-peer bundle-or-json)
  (cond
   ((hash-table? bundle-or-json)
    (let ((s (hash-get bundle-or-json "source_peer_id")))
      (if (string? s) s "peer-remote")))
   ((and (not (string? bundle-or-json)) (.slot? bundle-or-json 'source_peer_id))
    (.@ bundle-or-json source_peer_id))
   (else "peer-remote")))

(def (ensemble-receive-gossip!
       ov bundle-or-json source-cluster-id local-eval-fn!
       federation-policy: (fed-pol EvolvableFederationPolicy.)
       manifest-path: (mpath #f)
       require-dominance?: (req-dom? #t))
  (let ((mtx (ensemble-overlay-state-state-mtx ov))
        (spid (%extract-source-peer bundle-or-json))
        (tag  (make-prompt-token 'ensemble-overlay-stage-zero)))
    (let-values (((nid st lcid br pol reg)
                  (with-completion-fifo-gate mtx
                    (values (ensemble-overlay-state-node-id ov)
                            (ensemble-overlay-state-lifecycle-state ov)
                            (ensemble-overlay-state-subcluster-id ov)
                            (ensemble-overlay-state-bridged-clusters ov)
                            (ensemble-overlay-state-overlay-policy ov)
                            (ensemble-overlay-state-registry ov)))))
      (call-with-control-prompt
        tag
        (lambda ()
          ;; Stage 0-pre: Fail-closed identifier validation on source subcluster
          (unless (ensemble-identifier-valid? source-cluster-id)
            (with-completion-fifo-gate mtx
              (set! (ensemble-overlay-state-inbound-blocked-partition ov)
                    (fx+ (ensemble-overlay-state-inbound-blocked-partition ov) 1)))
            (abort-to-control-prompt tag "invalid-source-subcluster"))
          ;; Ascent Stratified Datalog Stage 0 governance cross-oracle (`ADR-0177`, `REQ-JPROTO-93`)
          (let* ((gov    (ascent-verify-ensemble-governance
                           lcid st br spid source-cluster-id
                           allow-defederated-import?: (.@ pol allow_defederated_import)
                           quarantine-blocks-stage-zero?: #f))
                 (sov-b? (or (and (string=? st "defederated-sovereign")
                                  (not (.@ pol allow_defederated_import)))
                             (cdr (assq 'sovereign-blocked? gov))))
                 (prt-b? (or (and (not (string=? source-cluster-id lcid))
                                  (not (%list-has-string? br source-cluster-id)))
                             (cdr (assq 'partition-blocked? gov)))))
            ;; Stage 0a: Sovereign De-Federation Fail-Closed Gate (SRFI-226 0 B)
            (when sov-b?
              (with-completion-fifo-gate mtx
                (set! (ensemble-overlay-state-inbound-blocked-defederated ov)
                      (fx+ (ensemble-overlay-state-inbound-blocked-defederated ov) 1)))
              (abort-to-control-prompt tag "defederated-sovereign"))
            ;; Stage 0b: Sub-Cluster Partition / 1-Hop Bridge Isolation Gate (SRFI-226 0 B)
            (when (or prt-b? (not (cdr (assq 'admitted? gov))))
              (with-completion-fifo-gate mtx
                (set! (ensemble-overlay-state-inbound-blocked-partition ov)
                      (fx+ (ensemble-overlay-state-inbound-blocked-partition ov) 1)))
              (abort-to-control-prompt tag
                (if prt-b? "subcluster-partition-blocked" (cdr (assq 'reason gov)))))
            ;; Re-verify sovereign state under lock right before commit (closes TOCTOU race)
            (let ((defed-now?
                   (with-completion-fifo-gate mtx
                     (if (string=? (ensemble-overlay-state-lifecycle-state ov) "defederated-sovereign")
                       (begin
                         (set! (ensemble-overlay-state-inbound-blocked-defederated ov)
                               (fx+ (ensemble-overlay-state-inbound-blocked-defederated ov) 1))
                         #t)
                       #f))))
              (when defed-now?
                (abort-to-control-prompt tag "defederated-sovereign")))
            ;; Stages 1-3: Delegate directly to top-level `federated-import-bundle!`
            (let ((srep (federated-import-bundle!
                          reg bundle-or-json nid local-eval-fn!
                          federation-policy: fed-pol
                          manifest-path: mpath
                          require-dominance?: req-dom?)))
              (validate EnsembleGossipSyncReport
                        (.o node_id:              nid
                            lifecycle_state:      st
                            local_subcluster_id:  lcid
                            source_subcluster_id: source-cluster-id
                            stage_zero_admitted:  #t
                            stage_zero_reason:    (if (string=? source-cluster-id lcid)
                                                    "same-subcluster-admitted"
                                                    "explicit-bridge-admitted")
                            srfi_rollback_bytes:  (.@ srep srfi_rollback_bytes)
                            sync_report:          srep)))))
        (lambda (stage0-reason)
          (validate EnsembleGossipSyncReport
                    (.o node_id:              nid
                        lifecycle_state:      st
                        local_subcluster_id:  lcid
                        source_subcluster_id: (if (string? source-cluster-id) source-cluster-id "")
                        stage_zero_admitted:  #f
                        stage_zero_reason:    stage0-reason
                        srfi_rollback_bytes:  0
                        sync_report:          (%empty-stage-zero-sync-report nid spid reg))))))))
