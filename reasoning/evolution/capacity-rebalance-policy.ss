;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Domain 10 Capacity Rebalance Policy, `json-proto` Contracts & Evolution
;;; Oracle (`reasoning/evolution/capacity-rebalance-policy.ss`).

(declare (block) (standard-bindings) (extended-bindings))

(export CapacityRebalancePolicySpec
        CapacityRebalancePolicy.
        EvolvableCapacityRebalancePolicy.
        capacity-rebalance-sealed?
        capacity-rebalance-policy-safe?
        TenantQuotaContract
        TenantAdmissionDecision
        CapacityRebalanceReport
        RebalanceEvolutionSummary
        %make-tenant-contract
        %make-admission-decision
        %make-rebalance-report
        %assert-sealed-capacity-policy!
        evolution-evolve-capacity-rebalance-policy!)

(import (only-in :clan/poo/object .def .o .@ force-object)
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/lineage/declarative-engine)

;; ============================================================================
;; 1. Domain 10: `EvolvableCapacityRebalancePolicy.` (POO + `json-proto`)
;; ============================================================================

(def CapacityRebalancePolicySpec
  (Record
    policy_name:                  [String]
    ;; Tunable rebalancing & multi-tenant fairness genes
    rebalance_batch_limit:        [Integer]
    tenant_burst_pct:             [Integer]
    cool_watermark_pct:           [Integer]
    hot_watermark_pct:            [Integer]
    rebalance_cooldown_ms:        [Integer]
    ;; Sealed zero-trust, tenant-isolation & sovereignty invariants (frozen)
    require_mtls_rebalance:       [Bool]
    require_slab_digest:          [Bool]
    require_ucan_tenant_quota:    [Bool]
    forbid_quarantined_rebalance: [Bool]
    forbid_defederated_rebalance: [Bool]
    forbid_cross_tenant_leak:     [Bool]
    max_rebalance_loss_slabs:     [Integer]
    require_parity_pct:           [Integer]
    max_drift_ppm:                [Integer]
    max_phys_mb:                  [Integer]))

(.def (CapacityRebalancePolicy. self)
  policy_name:                  "capacity-rebalance-base"
  rebalance_batch_limit:        1
  tenant_burst_pct:             100
  cool_watermark_pct:           30
  hot_watermark_pct:            70
  rebalance_cooldown_ms:        500
  require_mtls_rebalance:       #t
  require_slab_digest:          #t
  require_ucan_tenant_quota:    #t
  forbid_quarantined_rebalance: #t
  forbid_defederated_rebalance: #t
  forbid_cross_tenant_leak:     #t
  max_rebalance_loss_slabs:     0
  require_parity_pct:           100
  max_drift_ppm:                0
  max_phys_mb:                  512)

(def EvolvableCapacityRebalancePolicy.
  (.o (:: @ [CapacityRebalancePolicy. Evolvable.])
      evolvable_domain:    "capacity-rebalance-policy"
      evolvable_contract:  CapacityRebalancePolicySpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:
      (list (evolution-int-gene "rebalance_batch_limit" 1   8    1)
            (evolution-int-gene "tenant_burst_pct"      100 160  10)
            (evolution-int-gene "cool_watermark_pct"    20  60   5)
            (evolution-int-gene "hot_watermark_pct"     65  95   5)
            (evolution-int-gene "rebalance_cooldown_ms" 100 3000 100))
      frozen_slots:
      '("require_mtls_rebalance"
        "require_slab_digest"
        "require_ucan_tenant_quota"
        "forbid_quarantined_rebalance"
        "forbid_defederated_rebalance"
        "forbid_cross_tenant_leak"
        "max_rebalance_loss_slabs"
        "require_parity_pct"
        "max_drift_ppm"
        "max_phys_mb")))

;; Eagerly force Domain 10 prototypes for `p8` multicore safety.
(force-object CapacityRebalancePolicy.)
(force-object EvolvableCapacityRebalancePolicy.)

(def (capacity-rebalance-policy-safe? pol) => :boolean
  (and (eq? (.@ pol require_mtls_rebalance) #t)
       (eq? (.@ pol require_slab_digest) #t)
       (eq? (.@ pol require_ucan_tenant_quota) #t)
       (eq? (.@ pol forbid_quarantined_rebalance) #t)
       (eq? (.@ pol forbid_defederated_rebalance) #t)
       (eq? (.@ pol forbid_cross_tenant_leak) #t)
       (= (.@ pol max_rebalance_loss_slabs) 0)
       (= (.@ pol require_parity_pct) 100)
       (= (.@ pol max_drift_ppm) 0)
       (<= (.@ pol max_phys_mb) 512)
       (> (.@ pol rebalance_batch_limit) 0)
       (>= (.@ pol tenant_burst_pct) 100)
       (< (.@ pol cool_watermark_pct) (.@ pol hot_watermark_pct))))

(def (capacity-rebalance-sealed?) => :boolean
  (and (equal? (.@ EvolvableCapacityRebalancePolicy. evolvable_domain) "capacity-rebalance-policy")
       (capacity-rebalance-policy-safe? CapacityRebalancePolicy.)
       (capacity-rebalance-policy-safe? EvolvableCapacityRebalancePolicy.)
       (fx= (length (.@ EvolvableCapacityRebalancePolicy. frozen_slots)) 10)))

(def (%assert-sealed-capacity-policy! pol)
  (let ((vpol (validate CapacityRebalancePolicySpec pol)))
    (unless (capacity-rebalance-policy-safe? vpol)
      (error "capacity-rebalance: sealed policy invariant violated" (.@ vpol policy_name)))
    vpol))

;; ============================================================================
;; 2. Typed `json-proto` Contracts
;; ============================================================================

(def TenantQuotaContract
  (Record
    tenant_id:          [String]
    issuer_did:         [String]
    subject_did:        [String]
    subcluster_id:      [String]
    max_active_streams: [Integer]
    max_slab_bytes:     [Integer]
    priority_weight:    [Integer]
    active_streams:     [Integer]
    active_slab_bytes:  [Integer]
    revoked:            [Bool]))

(def TenantAdmissionDecision
  (Record
    admitted:               [Bool]
    tenant_id:              [String]
    used_streams:           [Integer]
    effective_stream_limit: [Integer]
    used_bytes:             [Integer]
    max_bytes:              [Integer]
    backpressure_applied:   [Bool]
    rollback_bytes:         [Integer]
    reason:                 [String]))

(def CapacityRebalanceReport
  (Record
    ok:                     [Bool]
    tenant_id:              [String]
    stream_id:              [Integer]
    source_did:             [String]
    target_did:             [String]
    target_subcluster:      [String]
    cross_bridge:           [Bool]
    source_util_before_pct: [Integer]
    target_util_before_pct: [Integer]
    slabs_migrated:         [Integer]
    slabs_skipped:          [Integer]
    bytes_sent:             [Integer]
    bytes_saved:            [Integer]
    zero_slab_loss:         [Bool]
    rollback_bytes:         [Integer]
    reason:                 [String]))

(def RebalanceEvolutionSummary
  (Record
    ok:                      [Bool]
    rebalance_policy_name:   [String]
    rebalance_speedup_milli: [Integer]
    sealed_rejects:          [Integer]
    rollback_bytes:          [Integer]
    wire_sync_promoted:      [Integer]
    reason:                  [String]))

(def (%make-tenant-contract p-tid p-issuer p-subj p-subc p-max-s p-max-b
                            p-prio p-act-s p-act-b p-rev)
  (validate TenantQuotaContract
            (.o tenant_id:          p-tid
                issuer_did:         p-issuer
                subject_did:        p-subj
                subcluster_id:      p-subc
                max_active_streams: p-max-s
                max_slab_bytes:     p-max-b
                priority_weight:    p-prio
                active_streams:     p-act-s
                active_slab_bytes:  p-act-b
                revoked:            p-rev)))

(def (%make-admission-decision p-adm p-tid p-used-s p-eff-lim p-used-b
                               p-max-b p-bp p-rb p-reason)
  (validate TenantAdmissionDecision
            (.o admitted:               p-adm
                tenant_id:              p-tid
                used_streams:           p-used-s
                effective_stream_limit: p-eff-lim
                used_bytes:             p-used-b
                max_bytes:              p-max-b
                backpressure_applied:   p-bp
                rollback_bytes:         p-rb
                reason:                 p-reason)))

(def (%make-rebalance-report p-ok p-tid p-sid p-src p-dst p-subc p-br
                             p-src-u p-dst-u p-mig p-skip p-sent p-saved
                             p-zloss p-rb p-reason)
  (validate CapacityRebalanceReport
            (.o ok:                     p-ok
                tenant_id:              p-tid
                stream_id:              p-sid
                source_did:             p-src
                target_did:             p-dst
                target_subcluster:      p-subc
                cross_bridge:           p-br
                source_util_before_pct: p-src-u
                target_util_before_pct: p-dst-u
                slabs_migrated:         p-mig
                slabs_skipped:          p-skip
                bytes_sent:             p-sent
                bytes_saved:            p-saved
                zero_slab_loss:         p-zloss
                rollback_bytes:         p-rb
                reason:                 p-reason)))

;; ============================================================================
;; 3. Domain 10 Evolution Oracle (`evolution-evolve-capacity-rebalance-policy!`)
;; ============================================================================

(def (%make-rebalance-oracle telemetry-bp-drops telemetry-slabs-mig telemetry-bytes-saved)
  (lambda (cand)
    (let* ((batch-lim (.@ cand rebalance_batch_limit))
           (burst-pct (.@ cand tenant_burst_pct))
           (cool-wm   (.@ cand cool_watermark_pct))
           (hot-wm    (.@ cand hot_watermark_pct))
           (cool-ms   (.@ cand rebalance_cooldown_ms))
           (mtls?     (.@ cand require_mtls_rebalance))
           (dig?      (.@ cand require_slab_digest))
           (ucan?     (.@ cand require_ucan_tenant_quota))
           (no-q?     (.@ cand forbid_quarantined_rebalance))
           (no-df?    (.@ cand forbid_defederated_rebalance))
           (no-xt?    (.@ cand forbid_cross_tenant_leak))
           (max-loss  (.@ cand max_rebalance_loss_slabs))
           (par-pct   (.@ cand require_parity_pct))
           (drift     (.@ cand max_drift_ppm))
           (phys-mb   (.@ cand max_phys_mb))
           (safe?     (and mtls? dig? ucan? no-q? no-df? no-xt?
                           (= max-loss 0)
                           (= par-pct 100)
                           (= drift 0)
                           (<= phys-mb 512)
                           (< cool-wm hot-wm)))
           (batch-gain  (* (- (min 6 batch-lim) 1) 110))
           (burst-gain  (* (quotient (- (min 140 burst-pct) 100) 10) 75))
           (cool-gain   (* (quotient (- (min 45 cool-wm) 30) 5) 45))
           (hot-gain    (* (quotient (- (min 85 hot-wm) 70) 5) 40))
           (cd-pen      (if (< cool-ms 200) 60 0))
           (tele-bonus  (+ (* (min 5 telemetry-bp-drops) 18)
                           (* (min 8 telemetry-slabs-mig) 14)
                           (if (> telemetry-bytes-saved 0) 25 0)))
           (speedup     (if safe?
                          (max 1100 (+ 1650 batch-gain burst-gain cool-gain hot-gain tele-bonus (- cd-pen)))
                          0))
           (accept-pct  (if safe?
                          (min 99 (+ 88 (min 6 (- batch-lim 1))
                                     (quotient (- (min 140 burst-pct) 100) 20)))
                          0)))
      (.o score_milli:   (if safe? (+ speedup (* accept-pct 4)) 0)
          speedup_milli: speedup
          accept_pct:    accept-pct
          parity_pct:    (if safe? 100 0)
          drift_ppm:     (if safe? 0 999999)
          peak_phys_mb:  (if safe? (min phys-mb 320) 1024)
          peak_mtl_mb:   0
          nan_inf:       0
          extra_ok:      safe?
          extra_reason:  (if safe? "ok" "sealed-rebalance-invariant-violated")))))

(def (evolution-evolve-capacity-rebalance-policy!
       snapshot-path:    (snap-path (runtime-scratch-path "capacity_rebalance_policy.json"))
       bp-drops:         (bp-drops 0)
       slabs-migrated:   (slabs-mig 0)
       bytes-saved:      (bytes-saved 0))
  (run-evolution-engine!
    EvolvableCapacityRebalancePolicy.
    (%make-rebalance-oracle bp-drops slabs-mig bytes-saved)
    tag-prefix:    "rebalance-pol"
    snapshot-path: snap-path))
