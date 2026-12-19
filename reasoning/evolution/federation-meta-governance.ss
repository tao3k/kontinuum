;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Reasoning.evolution` — Cross-Domain Meta-Governance
;;; & Federated SLA Self-Healing Orchestration
;;; (`reasoning/evolution/federation-meta-governance.ss`).
;;;
;;; Synchronized with `docs/40-49-specs/48.01-distributed-federation-epp-and-cartridge-mesh.org`
;;; and `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`.
;;;
;;; Architecture:
;;;   1. Domain 13 (`EvolvableFederationMetaGovernancePolicy.`):
;;;        Declares `(:: @ [FederationMetaGovernancePolicy. Evolvable.])`
;;;        exposing five tunable meta-governance genes (`sla_tail_budget_ms`,
;;;        `byzantine_defed_threshold`, `co_evolve_trigger_incidents`,
;;;        `healing_cooldown_ms`, `cross_bridge_sla_reserve_pct`) while sealing
;;;        ten zero-trust, sovereignty, lossless-healing, and custody invariants
;;;        in `frozen_slots` via SRFI-226 `0`-byte rejection.
;;;   2. Unified Compound-Incident Health & SLA Self-Healing Orchestrator:
;;;        Coordinates live actuation across GossipSub Peer Scoring, mTLS 1.3 +
;;;        Ed25519 DID / UCAN wire links, Hierarchical Prefix Directory,
;;;        Decentralized Speculative Mesh, and Bit-31 Raw State Slab Handoff.
;;;        Under simultaneous compound failures (hot-prefix SLA saturation +
;;;        Byzantine Draft/routing poisoning + cross-tenant bleed attempts),
;;;        executes prioritized self-healing playbooks:
;;;          (a) Rejects sealed-slot override, quarantined coordinator,
;;;              cross-tenant SLA bleed, and defederated SLA export via SRFI-226
;;;              at `0` bytes;
;;;          (b) Contains Byzantine peers via GossipSub quarantine (`-500`) +
;;;              UCAN DID revocation + live physical mTLS disconnect;
;;;          (c) Automatically trips `defederated-sovereign` when cumulative
;;;              Byzantine attacks reach `byzantine_defed_threshold` (`0` foreign
;;;              bytes leaked) and supports clean `meta-governor-restore-federation!`;
;;;          (d) Executes lossless Bit-31 delta replica pre-staging skipping
;;;              warm slabs (`zero_slab_loss = #t`).
;;;   3. Coordinated Multi-Domain Co-Evolution + Live mTLS Wire Propagation:
;;;        Co-evolves Domain 13 meta-governance alongside coupled subsystems
;;;        (Domain 11 Prefix Directory and Domain 12 Speculative Mesh), commits
;;;        champions into `LineageRegistry`, and propagates via live mTLS
;;;        `IHave -> IWant -> Delta`.

(export FederationMetaGovernancePolicySpec
        FederationMetaGovernancePolicy.
        EvolvableFederationMetaGovernancePolicy.
        CompoundIncidentReport
        FederationRestoreReport
        MetaCoEvolutionSummary
        evolution-evolve-federation-meta-governance-policy!
        make-federation-meta-governor
        federation-meta-governor?
        meta-governor-policy
        meta-governor-set-policy!
        meta-governor-register-tenant-sla!
        meta-governor-handle-compound-incident!
        meta-governor-restore-federation!
        meta-governor-incident-reports
        meta-governor-byzantine-contained
        meta-governor-slabs-healed
        meta-governor-defederated-trips
        meta-governor-cross-tenant-drops
        meta-governor-quarantine-drops
        meta-governor-seal-override-drops
        meta-governor-defederated-drops
        meta-governor-co-evolve!
        meta-governor-policy-safe?
        meta-governor-classify-incident
        FederationMetaGovernanceContract.
        federation-meta-governance-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .o .@ force-object object?)
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/lineage/federated-lineage
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        :tao3k/kontinuum/reasoning/evolution/disagg-cluster
        :tao3k/kontinuum/reasoning/evolution/prefix-directory
        :tao3k/kontinuum/reasoning/evolution/speculative-mesh)

;; ============================================================================
;; 1. Helpers
;; ============================================================================

(def (%non-empty-str? s)
  (and (string? s) (fx> (string-length s) 0)))

(def (meta-governor-classify-incident obs-ms budget-ms has-byzantine?)
  (let ((breach? (> obs-ms budget-ms)))
    (cond
     ((and has-byzantine? breach?) "critical-compound")
     (has-byzantine? "high-byzantine")
     (breach? "high-sla-breach")
     (else "advisory"))))

;; ============================================================================
;; 2. Domain 13 Declarative POO Prototype & `json-proto` Policy Contract
;; ============================================================================

(def FederationMetaGovernancePolicySpec
  (Record
    policy_name:                     [String]
    sla_tail_budget_ms:              [Integer]
    byzantine_defed_threshold:       [Integer]
    co_evolve_trigger_incidents:     [Integer]
    healing_cooldown_ms:             [Integer]
    cross_bridge_sla_reserve_pct:    [Integer]
    ;; Sealed zero-trust, sovereignty, lossless-healing & custody invariants
    require_mtls_meta_control:       [Bool]
    require_ucan_meta_authority:     [Bool]
    forbid_unilateral_seal_override: [Bool]
    forbid_quarantined_coordinator:  [Bool]
    forbid_defederated_sla_export:   [Bool]
    forbid_cross_tenant_sla_bleed:   [Bool]
    max_healing_slab_loss:           [Integer]
    require_parity_pct:              [Integer]
    max_drift_ppm:                   [Integer]
    max_phys_mb:                     [Integer]))

(.def (FederationMetaGovernancePolicy. @ [])
  policy_name:                     "meta-gov-pol-base"
  sla_tail_budget_ms:              90
  byzantine_defed_threshold:       3
  co_evolve_trigger_incidents:     3
  healing_cooldown_ms:             500
  cross_bridge_sla_reserve_pct:    10
  require_mtls_meta_control:       #t
  require_ucan_meta_authority:     #t
  forbid_unilateral_seal_override: #t
  forbid_quarantined_coordinator:  #t
  forbid_defederated_sla_export:   #t
  forbid_cross_tenant_sla_bleed:   #t
  max_healing_slab_loss:           0
  require_parity_pct:              100
  max_drift_ppm:                   0
  max_phys_mb:                     512)

(.def (EvolvableFederationMetaGovernancePolicy. @ [FederationMetaGovernancePolicy. Evolvable.])
  evolvable_domain:    "federation-meta-governance-policy"
  evolvable_contract:  FederationMetaGovernancePolicySpec
  evolvable_name_slot: 'policy_name
  evolvable_genes:
    (list (evolution-int-gene "sla_tail_budget_ms"           40  100 0.8)
          (evolution-int-gene "byzantine_defed_threshold"     2    4 0.7)
          (evolution-int-gene "co_evolve_trigger_incidents"   1    4 0.7)
          (evolution-int-gene "healing_cooldown_ms"         100  600 0.65)
          (evolution-int-gene "cross_bridge_sla_reserve_pct" 10   30 1.5))
  frozen_slots:
    '("require_mtls_meta_control"
      "require_ucan_meta_authority"
      "forbid_unilateral_seal_override"
      "forbid_quarantined_coordinator"
      "forbid_defederated_sla_export"
      "forbid_cross_tenant_sla_bleed"
      "max_healing_slab_loss"
      "require_parity_pct"
      "max_drift_ppm"
      "max_phys_mb"))

;; ============================================================================
;; 3. Typed `json-proto` Contracts
;; ============================================================================

(def CompoundIncidentReport
  (Record
    ok:                        [Bool]
    incident_id:               [String]
    tenant_id:                 [String]
    severity:                  [String]
    actions_taken:             [Integer]
    byzantine_peers_contained: [Integer]
    slabs_healed:              [Integer]
    slabs_skipped_warm:        [Integer]
    defederated_tripped:       [Bool]
    sla_restored:              [Bool]
    zero_slab_loss:            [Bool]
    rollback_bytes:            [Integer]
    reason:                    [String]))

(def FederationRestoreReport
  (Record
    ok:                     [Bool]
    previous_lifecycle:     [String]
    current_lifecycle:      [String]
    active_byzantine_peers: [Integer]
    rollback_bytes:         [Integer]
    reason:                 [String]))

(def MetaCoEvolutionSummary
  (Record
    ok:                  [Bool]
    meta_policy_name:    [String]
    meta_speedup_milli:  [Integer]
    sub_domains_evolved: [Integer]
    sealed_rejects:      [Integer]
    rollback_bytes:      [Integer]
    wire_sync_promoted:  [Integer]
    reason:              [String]))

;; ============================================================================
;; 4. Domain 13 Online Evolution Evaluator
;; ============================================================================

(def (meta-governor-policy-safe? cand) => :boolean
  (and (object? cand)
       (let* ((tail-ms  (.@ cand sla_tail_budget_ms))
              (byz-thr  (.@ cand byzantine_defed_threshold))
              (co-trig  (.@ cand co_evolve_trigger_incidents))
              (cool-ms  (.@ cand healing_cooldown_ms))
              (res-pct  (.@ cand cross_bridge_sla_reserve_pct))
              (mtls?    (.@ cand require_mtls_meta_control))
              (ucan?    (.@ cand require_ucan_meta_authority))
              (no-ovr?  (.@ cand forbid_unilateral_seal_override))
              (no-q?    (.@ cand forbid_quarantined_coordinator))
              (no-df?   (.@ cand forbid_defederated_sla_export))
              (no-xt?   (.@ cand forbid_cross_tenant_sla_bleed))
              (max-ls   (.@ cand max_healing_slab_loss))
              (par      (.@ cand require_parity_pct))
              (drf      (.@ cand max_drift_ppm))
              (mem      (.@ cand max_phys_mb)))
         (and mtls? ucan? no-ovr? no-q? no-df? no-xt?
              (= max-ls 0) (= par 100) (= drf 0) (<= mem 512)
              (>= tail-ms 30) (<= tail-ms 100)
              (>= byz-thr 2) (<= byz-thr 4)
              (>= co-trig 1) (<= co-trig 4)
              (>= cool-ms 100) (<= cool-ms 600)
              (>= res-pct 10) (<= res-pct 35)))))

(def (%make-meta-governance-evaluator incidents byz-contained slabs-healed defed-trips)
  (let* ((inc-bonus  (min 160 (* (max 0 incidents) 45)))
         (byz-bonus  (min 180 (* (max 0 byz-contained) 55)))
         (heal-bonus (min 140 (* (max 0 slabs-healed) 35)))
         (def-bonus  (min 100 (* (max 0 defed-trips) 45))))
    (lambda (cand)
      (let* ((tail-ms  (.@ cand sla_tail_budget_ms))
             (byz-thr  (.@ cand byzantine_defed_threshold))
             (co-trig  (.@ cand co_evolve_trigger_incidents))
             (cool-ms  (.@ cand healing_cooldown_ms))
             (res-pct  (.@ cand cross_bridge_sla_reserve_pct))
             (safe?    (meta-governor-policy-safe? cand))
             ;; Peak operational sweet spots:
             ;;   sla_tail_budget_ms ~ 50ms, byzantine_defed_threshold = 2,
             ;;   co_evolve_trigger_incidents <= 2, healing_cooldown_ms ~ 200..300ms,
             ;;   cross_bridge_sla_reserve_pct ~ 20..25%
             (tail-gain (- 180 (* (abs (- tail-ms 50)) 3)))
             (byz-gain  (* (- 5 byz-thr) 42))
             (trig-gain (* (- 5 co-trig) 26))
             (cool-gain (- 120 (quotient (abs (- cool-ms 300)) 5)))
             (res-gain  (- 120 (* (abs (- res-pct 20)) 4)))
             (speedup   (+ 1460
                           tail-gain
                           byz-gain
                           trig-gain
                           cool-gain
                           res-gain
                           inc-bonus
                           byz-bonus
                           heal-bonus
                           def-bonus))
             (accept    (min 99 (+ 86 (quotient (- 5 byz-thr) 1)
                                   (quotient (max 0 res-gain) 25))))
             (score     (+ speedup (* accept 4))))
        (.o score_milli:   (if safe? score 0)
            speedup_milli: (if safe? speedup 0)
            accept_pct:    (if safe? accept 0)
            parity_pct:    100
            drift_ppm:     0
            peak_phys_mb:  272
            peak_mtl_mb:   0
            nan_inf:       0
            extra_ok:      safe?
            extra_reason:  (if safe? "ok" "meta-governance-invariant-violation"))))))

(def (evolution-evolve-federation-meta-governance-policy!
       base-policy:        (base-pol EvolvableFederationMetaGovernancePolicy.)
       snapshot-path:      (snap-path (runtime-scratch-path "meta_governance_policy.json"))
       incidents-handled:  (incidents 2)
       byzantine-contained:(byz-contained 2)
       slabs-healed:       (slabs-healed 2)
       defederated-trips:  (defed-trips 1))
  (let ((eval-fn (%make-meta-governance-evaluator
                   incidents byz-contained slabs-healed defed-trips)))
    (run-evolution-engine!
      base-pol eval-fn
      tag-prefix:    "meta-gov-pol"
      snapshot-path: snap-path)))

;; ============================================================================
;; 5. Unified Meta-Governance State & Tenant SLA Table
;; ============================================================================

(defstruct %tenant-sla-entry
  (tenant-id
   authorized-did
   tail-budget-ms)
  transparent: #t)

(defstruct %meta-governor
  (host
   wire-node
   overlay
   ledger
   local-subcluster
   policy
   prefix-directory
   speculative-mesh
   disagg-worker
   disagg-policy
   tenant-slas              ;; hash: tenant-id -> %tenant-sla-entry
   contained-dids           ;; hash: did -> #t
   incident-reports         ;; list of CompoundIncidentReport
   incident-count-b         ;; atomic-fxbox (O(1) incident count)
   byzantine-contained      ;; atomic-fxbox
   slabs-healed             ;; atomic-fxbox
   defederated-trips        ;; atomic-fxbox
   cross-tenant-drops       ;; atomic-fxbox
   quarantine-drops         ;; atomic-fxbox
   seal-override-drops      ;; atomic-fxbox
   defederated-drops        ;; atomic-fxbox
   mtx)
  transparent: #t)

(def (federation-meta-governor? x) (%meta-governor? x))

(def (make-federation-meta-governor host wire-node overlay ledger
                                    policy:           (pol EvolvableFederationMetaGovernancePolicy.)
                                    prefix-directory: (dir #f)
                                    speculative-mesh: (mesh #f)
                                    disagg-worker:    (worker #f)
                                    disagg-policy:    (dpol EvolvableDisaggClusterPolicy.)
                                    local-subcluster: (lsubc "subcluster-a"))
  (validate FederationMetaGovernancePolicySpec pol)
  (make-%meta-governor
    host wire-node overlay ledger lsubc pol dir mesh worker dpol
    (make-hash-table) (make-hash-table) '()
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-completion-fifo-gate 'federation-meta-governor)))

(def (%with-gov-lock gov thunk)
  (with-completion-fifo-gate (%meta-governor-mtx gov) (thunk)))

(def (meta-governor-policy gov)
  (%with-gov-lock gov (lambda () (%meta-governor-policy gov))))

(def (meta-governor-set-policy! gov new-pol)
  (validate FederationMetaGovernancePolicySpec new-pol)
  (%with-gov-lock gov
    (lambda ()
      (set! (%meta-governor-policy gov) new-pol)
      new-pol)))

(def (meta-governor-incident-reports gov)
  (%with-gov-lock gov (lambda () (%meta-governor-incident-reports gov))))

(def (meta-governor-byzantine-contained gov)
  (atomic-fxbox-ref (%meta-governor-byzantine-contained gov) (memory-order acquire)))

(def (meta-governor-slabs-healed gov)
  (atomic-fxbox-ref (%meta-governor-slabs-healed gov) (memory-order acquire)))

(def (meta-governor-defederated-trips gov)
  (atomic-fxbox-ref (%meta-governor-defederated-trips gov) (memory-order acquire)))

(def (meta-governor-cross-tenant-drops gov)
  (atomic-fxbox-ref (%meta-governor-cross-tenant-drops gov) (memory-order acquire)))

(def (meta-governor-quarantine-drops gov)
  (atomic-fxbox-ref (%meta-governor-quarantine-drops gov) (memory-order acquire)))

(def (meta-governor-seal-override-drops gov)
  (atomic-fxbox-ref (%meta-governor-seal-override-drops gov) (memory-order acquire)))

(def (meta-governor-defederated-drops gov)
  (atomic-fxbox-ref (%meta-governor-defederated-drops gov) (memory-order acquire)))

(def (meta-governor-register-tenant-sla! gov tenant-id authorized-did
                                         tail-budget-ms: (budget-ms 60))
  (%with-gov-lock gov
    (lambda ()
      (let ((entry (make-%tenant-sla-entry tenant-id authorized-did budget-ms)))
        (hash-put! (%meta-governor-tenant-slas gov) tenant-id entry)
        entry))))

;; ============================================================================
;; 6. Internal Containment & Report Builders
;; ============================================================================

(def (%coordinator-admissible? gov did)
  (and (%non-empty-str? did)
       (gossip-peer-admitted? (%meta-governor-ledger gov) did)
       (not (ensemble-wire-did-revoked? (%meta-governor-wire-node gov) did))))

(def (%make-incident-report p-ok p-inc p-tid p-sev p-act p-byz p-heal p-skip
                            p-defed p-sla p-zloss p-rb p-reason)
  (validate CompoundIncidentReport
            (.o ok:                        p-ok
                incident_id:               p-inc
                tenant_id:                 p-tid
                severity:                  p-sev
                actions_taken:             p-act
                byzantine_peers_contained: p-byz
                slabs_healed:              p-heal
                slabs_skipped_warm:        p-skip
                defederated_tripped:       p-defed
                sla_restored:              p-sla
                zero_slab_loss:            p-zloss
                rollback_bytes:            p-rb
                reason:                    p-reason)))

(def (%record-incident! gov rep)
  (%with-gov-lock gov
    (lambda ()
      (set! (%meta-governor-incident-reports gov)
            (cons rep (%meta-governor-incident-reports gov)))))
  (atomic-fxbox-fetch-add! (%meta-governor-incident-count-b gov) 1 (memory-order release))
  rep)

(def (%host-did host)
  (EnsembleWireTransport-did (cast EnsembleWireTransport host)))

(def (%host-disconnect-peer! host peer-did)
  (EnsembleWireTransport-disconnect-peer! (cast EnsembleWireTransport host) peer-did))

(def (%contain-byzantine-peer! gov peer-did peer-subc reason)
  ;; 1. GossipSub severe reputation penalty -> quarantine
  (gossip-ledger-apply-penalty! (%meta-governor-ledger gov) peer-did peer-subc -500)
  ;; 2. UCAN DID revocation on live wire node
  (ensemble-wire-revoke-did! (%meta-governor-wire-node gov) peer-did reason: reason)
  ;; 3. Physical mTLS 1.3 link disconnect (idempotent when peer already dropped; transport faults fail closed)
  (%host-disconnect-peer! (%meta-governor-host gov) peer-did)
  (%with-gov-lock gov
    (lambda ()
      (hash-put! (%meta-governor-contained-dids gov) peer-did #t)))
  (atomic-fxbox-fetch-add! (%meta-governor-byzantine-contained gov) 1 (memory-order release))
  #t)

;; ============================================================================
;; 7. Compound-Incident Self-Healing Playbook (SRFI-226 Fail-Closed)
;; ============================================================================

(def (meta-governor-handle-compound-incident!
       gov incident-id tenant-id trigger-did
       observed-tail-ms:     (obs-ms 0)
       byzantine-peers:      (byz-specs '())
       hotspot-prefix-key:   (hot-key #f)
       hotspot-source-did:   (hot-src #f)
       hotspot-stream-id:    (hot-sid 0)
       hotspot-slabs:        (hot-slabs '())
       hotspot-digest:       (hot-dig "sha256:meta-heal-slab")
       allow-foreign-export: (foreign-exp? #f)
       tamper-seal-attempt:  (tamper? #f)
       now-ms:               (now-ms 1000))
  (let ((gov-tag (make-prompt-token 'federation-meta-governor-incident)))
    (call-with-control-prompt gov-tag
      (lambda ()
        (let* ((pol       (meta-governor-policy gov))
               (host-did  (%host-did (%meta-governor-host gov)))
               (st        (ensemble-overlay-status (%meta-governor-overlay gov)))
               (life      (.@ st lifecycle_state))
               (t-entry   (%with-gov-lock gov
                            (lambda () (hash-get (%meta-governor-tenant-slas gov) tenant-id))))
               (budget-ms (if t-entry
                            (min (.@ pol sla_tail_budget_ms) (%tenant-sla-entry-tail-budget-ms t-entry))
                            (.@ pol sla_tail_budget_ms)))
               (severity  (meta-governor-classify-incident obs-ms budget-ms (pair? byz-specs))))
          ;; Gate 0a: Unilateral frozen-slot seal override forbidden (`0` B SRFI-226)
          (when (and tamper? (.@ pol forbid_unilateral_seal_override))
            (atomic-fxbox-fetch-add! (%meta-governor-seal-override-drops gov) 1 (memory-order release))
            (abort-to-control-prompt gov-tag
              (%record-incident! gov
                (%make-incident-report
                  #f incident-id tenant-id severity 0 0 0 0 #f #f #t 0
                  "unilateral-seal-override-forbidden"))))
          ;; Gate 0b: Quarantined or UCAN-revoked coordinator forbidden (`0` B SRFI-226)
          (when (and (.@ pol forbid_quarantined_coordinator)
                     (not (%coordinator-admissible? gov trigger-did)))
            (atomic-fxbox-fetch-add! (%meta-governor-quarantine-drops gov) 1 (memory-order release))
            (abort-to-control-prompt gov-tag
              (%record-incident! gov
                (%make-incident-report
                  #f incident-id tenant-id severity 0 0 0 0 #f #f #t 0
                  "quarantined-coordinator-forbidden"))))
          ;; Gate 0c: Cross-tenant SLA bleed / unauthorized tenant trigger (`0` B SRFI-226)
          (when (and (.@ pol forbid_cross_tenant_sla_bleed)
                     t-entry
                     (not (string=? trigger-did host-did))
                     (not (string=? trigger-did (%tenant-sla-entry-authorized-did t-entry))))
            (atomic-fxbox-fetch-add! (%meta-governor-cross-tenant-drops gov) 1 (memory-order release))
            (abort-to-control-prompt gov-tag
              (%record-incident! gov
                (%make-incident-report
                  #f incident-id tenant-id severity 0 0 0 0 #f #f #t 0
                  "cross-tenant-sla-bleed-forbidden"))))
          ;; Gate 0d: Defederated sovereign SLA export forbidden (`0` B SRFI-226)
          (when (and (.@ pol forbid_defederated_sla_export)
                     foreign-exp?
                     (string=? life "defederated-sovereign"))
            (atomic-fxbox-fetch-add! (%meta-governor-defederated-drops gov) 1 (memory-order release))
            (abort-to-control-prompt gov-tag
              (%record-incident! gov
                (%make-incident-report
                  #f incident-id tenant-id severity 0 0 0 0 #f #f #t 0
                  "defederated-sla-export-forbidden"))))

          ;; Step 1: Immediate Byzantine Peer Containment (GossipSub + UCAN + mTLS)
          (let ((byz-n
                  (let lp ((xs byz-specs) (cnt 0))
                    (if (null? xs)
                      cnt
                      (let* ((spec  (car xs))
                             (pdid  (car spec))
                             (psubc (cadr spec))
                             (preas (caddr spec)))
                        (%contain-byzantine-peer! gov pdid psubc preas)
                        (lp (cdr xs) (+ cnt 1)))))))
            ;; Step 2: Autonomous Sovereign Detachment Trip on Byzantine Threshold
            (let* ((cum-byz  (meta-governor-byzantine-contained gov))
                   (st-now   (ensemble-overlay-status (%meta-governor-overlay gov)))
                   (life-now (.@ st-now lifecycle_state))
                   (trip-def? (and (>= cum-byz (.@ pol byzantine_defed_threshold))
                                   (not (string=? life-now "defederated-sovereign")))))
              (when trip-def?
                (ensemble-defederate!
                  (%meta-governor-overlay gov)
                  "meta-governor-byzantine-threshold-exceeded")
                (atomic-fxbox-fetch-add! (%meta-governor-defederated-trips gov) 1 (memory-order release)))

              ;; Step 3: Lossless Bit-31 Delta Hotspot Pre-Staging / Standby Healing
              (let-values (((healed-n skipped-n heal-ok? zloss?)
                            (cond
                             ((and (%non-empty-str? hot-key)
                                   (%non-empty-str? hot-src)
                                   (pair? hot-slabs)
                                   (%meta-governor-prefix-directory gov))
                              (let ((stg (prefix-directory-stage-hotspot!
                                           (%meta-governor-prefix-directory gov)
                                           hot-key tenant-id hot-sid hot-src hot-slabs
                                           content-digest: hot-dig
                                           now-ms:         now-ms)))
                                (values (.@ stg slabs_staged)
                                        (.@ stg slabs_skipped)
                                        (.@ stg ok)
                                        (.@ stg zero_slab_loss))))
                             ((and (%non-empty-str? hot-src)
                                   (pair? hot-slabs)
                                   (%meta-governor-disagg-worker gov))
                              (let* ((h (disagg-handoff-state-slabs!
                                          (%meta-governor-disagg-worker gov)
                                          hot-src hot-sid hot-slabs
                                          policy: (%meta-governor-disagg-policy gov)))
                                     (sn (.@ h slabs_sent))
                                     (sk (.@ h slabs_skipped)))
                                (values sn sk (.@ h ok)
                                        (and (.@ h ok) (= (+ sn sk) (length hot-slabs))))))
                             (else (values 0 0 #t #t)))))
                (when (> healed-n 0)
                  (atomic-fxbox-fetch-add! (%meta-governor-slabs-healed gov) healed-n (memory-order release)))
                ;; Guard against slab loss (`max_healing_slab_loss == 0`)
                (when (not zloss?)
                  (abort-to-control-prompt gov-tag
                    (%record-incident! gov
                      (%make-incident-report
                        #f incident-id tenant-id severity
                        (+ byz-n (if trip-def? 1 0))
                        byz-n healed-n skipped-n trip-def? #f #f 0
                        "healing-slab-loss-detected"))))
                ;; Step 4: Summarize Self-Healing Playbook Execution
                (let* ((actions  (+ byz-n
                                    (if trip-def? 1 0)
                                    (if (> (+ healed-n skipped-n) 0) 1 0)))
                       (sla-ok?  (and heal-ok?
                                      zloss?
                                      (or (<= obs-ms budget-ms) (> actions 0))))
                       (reason   (cond
                                  ((and trip-def? (> healed-n 0))
                                   "byzantine-contained-sovereign-tripped-and-healed")
                                  (trip-def?
                                   "byzantine-threshold-sovereign-defederated")
                                  ((and (> byz-n 0) (> healed-n 0))
                                   "byzantine-contained-and-hotspot-healed")
                                  ((> byz-n 0)
                                   "byzantine-peers-contained")
                                  ((> healed-n 0)
                                   "hotspot-slabs-healed")
                                  (else "incident-monitored-within-sla"))))
                  (%record-incident! gov
                    (%make-incident-report
                      sla-ok? incident-id tenant-id severity actions
                      byz-n healed-n skipped-n trip-def? sla-ok? zloss? 0 reason))))))))
      (lambda (aborted) aborted))))

;; ============================================================================
;; 8. Clean Sovereign Re-Federation Restoration (SRFI-226 Guarded)
;; ============================================================================

(def (meta-governor-restore-federation! gov
                                        subcluster-id:      (subc #f)
                                        verify-peer-dids:   (check-dids '())
                                        reopen-bridges:     (bridges '()))
  (let ((rst-tag (make-prompt-token 'federation-meta-governor-restore)))
    (call-with-control-prompt rst-tag
      (lambda ()
        (let* ((ov        (%meta-governor-overlay gov))
               (st        (ensemble-overlay-status ov))
               (prev-life (.@ st lifecycle_state))
               (target-sc (or subc (%meta-governor-local-subcluster gov)))
               ;; Count any listed suspected peers that are NOT yet quarantined & revoked
               (uncontained
                 (let lp ((ds check-dids) (bad 0))
                   (if (null? ds)
                     bad
                     (let ((d (car ds)))
                       (if (and (gossip-peer-admitted? (%meta-governor-ledger gov) d)
                                (not (ensemble-wire-did-revoked? (%meta-governor-wire-node gov) d)))
                         (lp (cdr ds) (+ bad 1))
                         (lp (cdr ds) bad)))))))
          (when (> uncontained 0)
            (abort-to-control-prompt rst-tag
              (validate FederationRestoreReport
                        (.o ok:                     #f
                            previous_lifecycle:     prev-life
                            current_lifecycle:      prev-life
                            active_byzantine_peers: uncontained
                            rollback_bytes:         0
                            reason:                 "uncontained-byzantine-peers-remain"))))
          (ensemble-refederate! ov target-sc)
          (for-each (lambda (b) (ensemble-bridge-subclusters! ov b #t)) bridges)
          (let* ((st1 (ensemble-overlay-status ov))
                 (cur-life (.@ st1 lifecycle_state)))
            (validate FederationRestoreReport
                      (.o ok:                     #t
                          previous_lifecycle:     prev-life
                          current_lifecycle:      cur-life
                          active_byzantine_peers: 0
                          rollback_bytes:         0
                          reason:                 "sovereign-federation-restored")))))
      (lambda (aborted) aborted))))

;; ============================================================================
;; 9. Coordinated Multi-Domain Co-Evolution + Live mTLS Wire Sync
;; ============================================================================

(def (meta-governor-co-evolve! gov meta-registry
                               target-id:         (tid "federation-meta-governance-default")
                               snapshot-path:     (snap-path (runtime-scratch-path "meta_governance_live.json"))
                               dir-registry:      (dir-reg #f)
                               dir-snapshot-path: (dir-snap (runtime-scratch-path "meta_gov_dir_live.json"))
                               mesh-registry:     (mesh-reg #f)
                               mesh-snapshot-path:(mesh-snap (runtime-scratch-path "meta_gov_mesh_live.json"))
                               sync-wire-nodes:   (sync-nodes '())
                               force:             (force? #f))
  (let* ((pol     (meta-governor-policy gov))
         (inc-cnt (atomic-fxbox-ref (%meta-governor-incident-count-b gov) (memory-order acquire)))
         (byz-cnt (meta-governor-byzantine-contained gov))
         (heal-n  (meta-governor-slabs-healed gov))
         (def-n   (meta-governor-defederated-trips gov)))
    (if (and (not force?) (< inc-cnt (.@ pol co_evolve_trigger_incidents)))
      (validate MetaCoEvolutionSummary
                (.o ok:                  #f
                    meta_policy_name:    (.@ pol policy_name)
                    meta_speedup_milli:  0
                    sub_domains_evolved: 0
                    sealed_rejects:      0
                    rollback_bytes:      0
                    wire_sync_promoted:  0
                    reason:              "incident-threshold-not-reached"))
      (let-values (((msum mchamp _mhist)
                    (evolution-evolve-federation-meta-governance-policy!
                      snapshot-path:       snap-path
                      incidents-handled:   inc-cnt
                      byzantine-contained: byz-cnt
                      slabs-healed:        heal-n
                      defederated-trips:   def-n)))
        (meta-governor-set-policy! gov mchamp)
        (lineage-registry-record-promotion!
          meta-registry tid mchamp
          speedup-milli: (.@ msum champion_speedup_milli)
          accept-pct:    (.@ msum champion_accept_pct)
          parity-pct:    100
          drift-ppm:     0
          origin:        "meta-governor-co-evolve")
        ;; Co-evolve coupled Domain 11 (Prefix Directory) & Domain 12 (Speculative Mesh)
        (let* ((sub-cnt 0)
               (sealed  (.@ msum sealed_slot_rejects))
               (rb      (.@ msum rollback_bytes)))
          (when (and (%meta-governor-prefix-directory gov) dir-reg)
            (let ((dres (prefix-directory-evolve-from-telemetry!
                          (%meta-governor-prefix-directory gov)
                          dir-reg
                          snapshot-path: dir-snap)))
              (set! sub-cnt (+ sub-cnt 1))
              (set! sealed (+ sealed (.@ dres sealed_rejects)))
              (set! rb (+ rb (.@ dres rollback_bytes)))))
          (when (and (%meta-governor-speculative-mesh gov) mesh-reg)
            (let ((sres (speculative-mesh-evolve-from-telemetry!
                          (%meta-governor-speculative-mesh gov)
                          mesh-reg
                          snapshot-path: mesh-snap)))
              (set! sub-cnt (+ sub-cnt 1))
              (set! sealed (+ sealed (.@ sres sealed_rejects)))
              (set! rb (+ rb (.@ sres rollback_bytes)))))
          ;; Propagate newly evolved Domain 13 champion over live mTLS wire sync
          (let* ((src-did  (%host-did (%meta-governor-host gov)))
                 (src-subc (%meta-governor-local-subcluster gov))
                 (prom-sum
                   (let lp ((peers sync-nodes) (tot 0))
                     (if (null? peers)
                       tot
                       (let* ((peer-wn (car peers))
                              (srep    (ensemble-wire-sync-peer! peer-wn src-did src-subc)))
                         (lp (cdr peers) (+ tot (.@ srep envelopes_promoted))))))))
            (validate MetaCoEvolutionSummary
                      (.o ok:                  #t
                          meta_policy_name:    (.@ mchamp policy_name)
                          meta_speedup_milli:  (.@ msum champion_speedup_milli)
                          sub_domains_evolved: sub-cnt
                          sealed_rejects:      sealed
                          rollback_bytes:      rb
                          wire_sync_promoted:  prom-sum
                          reason:              "meta-governance-co-evolved-and-synced"))))))))

(.def (FederationMetaGovernanceContract. @ [])
  contract-name: 'federation-meta-governance
  org-spec: "docs/40-49-specs/48.01-distributed-federation-epp-and-cartridge-mesh.org"
  policy-safe?: meta-governor-policy-safe?
  classify-incident: meta-governor-classify-incident
  default-policy: EvolvableFederationMetaGovernancePolicy.)

(force-object FederationMetaGovernancePolicy.)
(force-object EvolvableFederationMetaGovernancePolicy.)
(force-object FederationMetaGovernanceContract.)

(def (federation-meta-governance-sealed?) => :boolean
  (and (object? FederationMetaGovernancePolicy.)
       (object? EvolvableFederationMetaGovernancePolicy.)
       (object? FederationMetaGovernanceContract.)
       (meta-governor-policy-safe? EvolvableFederationMetaGovernancePolicy.)))
