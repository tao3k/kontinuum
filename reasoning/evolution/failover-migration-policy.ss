;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Domain 9 Policy Contracts, Typed Records & Evolution Oracle for
;;; `reasoning/evolution/failover-migration.ss` (Vyzo 26.02 split).

(export %list-has-string?
        %union-strings
        %take-n
        FailoverMigrationPolicySpec
        FailoverMigrationPolicy.
        EvolvableFailoverMigrationPolicy.
        FailoverPeerState
        FailoverMigrationReport
        CoordinatedEvolutionReport
        %make-peer-state
        %make-migration-report
        evolution-evolve-failover-policy!)

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/lineage/declarative-engine)

;; ============================================================================
;; 1. Pure List Helpers
;; ============================================================================

(def (%list-has-string? xs target)
  (let lp ((cur xs))
    (cond
     ((null? cur) #f)
     ((equal? (car cur) target) #t)
     (else (lp (cdr cur))))))

(def (%union-strings a b)
  (let lp ((xs b) (acc a))
    (if (null? xs)
      acc
      (if (%list-has-string? acc (car xs))
        (lp (cdr xs) acc)
        (lp (cdr xs) (cons (car xs) acc))))))

(def (%take-n xs n)
  (let lp ((cur xs) (k n) (acc '()))
    (if (or (null? cur) (fx<= k 0))
      (reverse acc)
      (lp (cdr cur) (fx- k 1) (cons (car cur) acc)))))

;; ============================================================================
;; 2. Domain 9: `EvolvableFailoverMigrationPolicy.`
;; ============================================================================

(def FailoverMigrationPolicySpec
  (Record
    policy_name:                  [String]
    health_probe_ms:              [Integer]
    drain_timeout_ms:             [Integer]
    migration_max_retries:        [Integer]
    cross_bridge_failover_bias:   [Integer]
    standby_prewarm_depth:        [Integer]
    require_mtls_migration:       [Bool]
    require_slab_digest:          [Bool]
    require_ucan_admission:       [Bool]
    forbid_quarantined_target:    [Bool]
    forbid_defederated_spillover: [Bool]
    max_failover_loss_slabs:      [Integer]
    require_parity_pct:           [Integer]
    max_drift_ppm:                [Integer]
    max_phys_mb:                  [Integer]))

(.def (FailoverMigrationPolicy. self)
  policy_name:                  "failover-migration-base"
  health_probe_ms:              500
  drain_timeout_ms:             1000
  migration_max_retries:        1
  cross_bridge_failover_bias:   10
  standby_prewarm_depth:        1
  require_mtls_migration:       #t
  require_slab_digest:          #t
  require_ucan_admission:       #t
  forbid_quarantined_target:    #t
  forbid_defederated_spillover: #t
  max_failover_loss_slabs:      0
  require_parity_pct:           100
  max_drift_ppm:                0
  max_phys_mb:                  512)

(def EvolvableFailoverMigrationPolicy.
  (.o (:: @ [FailoverMigrationPolicy. Evolvable.])
      evolvable_domain:    "failover-migration-policy"
      evolvable_contract:  FailoverMigrationPolicySpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:
      (list (evolution-int-gene "standby_prewarm_depth"      1   8     1)
            (evolution-int-gene "migration_max_retries"      1   5     1)
            (evolution-int-gene "cross_bridge_failover_bias" 0   40    5)
            (evolution-int-gene "health_probe_ms"            100 5000  100)
            (evolution-int-gene "drain_timeout_ms"           200 10000 200))
      frozen_slots:
      '("require_mtls_migration"
        "require_slab_digest"
        "require_ucan_admission"
        "forbid_quarantined_target"
        "forbid_defederated_spillover"
        "max_failover_loss_slabs"
        "require_parity_pct"
        "max_drift_ppm"
        "max_phys_mb")))

;; ============================================================================
;; 3. Typed `json-proto` Contracts for Failover Membership & Reports
;; ============================================================================

(def FailoverPeerState
  (Record
    node_did:            [String]
    subcluster_id:       [String]
    role:                [String]
    status:              [String]
    active_load:         [Integer]
    max_batch_cap:       [Integer]
    warm_prefix_digests: [(List String)]
    data_lane_count:     [Integer]
    disconnect_count:    [Integer]
    failover_count:      [Integer]))

(def FailoverMigrationReport
  (Record
    ok:                  [Bool]
    stream_id:           [Integer]
    failed_did:          [String]
    standby_did:         [String]
    standby_subcluster:  [String]
    cross_bridge:        [Bool]
    trigger_reason:      [String]
    slabs_migrated:      [Integer]
    slabs_skipped:       [Integer]
    bytes_sent:          [Integer]
    bytes_saved:         [Integer]
    zero_slab_loss:      [Bool]
    rollback_bytes:      [Integer]
    reason:              [String]))

(def CoordinatedEvolutionReport
  (Record
    ok:                    [Bool]
    disagg_policy_name:    [String]
    failover_policy_name:  [String]
    disagg_speedup_milli:  [Integer]
    failover_speedup_milli: [Integer]
    sealed_rejects_total:  [Integer]
    rollback_bytes_total:  [Integer]
    wire_sync_promoted:    [Integer]
    reason:                [String]))

(def (%make-peer-state p-did p-subc p-role p-status p-load p-cap p-warm p-lanes p-dcnt p-fcnt)
  (validate FailoverPeerState
    (.o node_did:            p-did
        subcluster_id:       p-subc
        role:                p-role
        status:              p-status
        active_load:         p-load
        max_batch_cap:       p-cap
        warm_prefix_digests: p-warm
        data_lane_count:     p-lanes
        disconnect_count:    p-dcnt
        failover_count:      p-fcnt)))

(def (%make-migration-report
       p-ok p-stream-id p-failed-did p-standby-did p-standby-subc p-cross-bridge
       p-trigger p-migrated p-skipped p-bsent p-bsaved p-zero-loss p-reason)
  (validate FailoverMigrationReport
    (.o ok:                 p-ok
        stream_id:          p-stream-id
        failed_did:         p-failed-did
        standby_did:        p-standby-did
        standby_subcluster: p-standby-subc
        cross_bridge:       p-cross-bridge
        trigger_reason:     p-trigger
        slabs_migrated:     p-migrated
        slabs_skipped:      p-skipped
        bytes_sent:         p-bsent
        bytes_saved:        p-bsaved
        zero_slab_loss:     p-zero-loss
        rollback_bytes:     0
        reason:             p-reason)))

;; ============================================================================
;; 4. Domain 9 Evolution Driver (`EvolvableFailoverMigrationPolicy.`)
;; ============================================================================

(def (evolution-evolve-failover-policy!
       prewarm-hit-pct: (prewarm-pct 50)
       cross-bridge-pct: (bridge-pct 20)
       snapshot-path: (snap-path (runtime-scratch-path "evolution_failover_migration_policy.json")))
  (let ((oracle!
         (lambda (cand)
           (let* ((probe   (.@ cand health_probe_ms))
                  (drain   (.@ cand drain_timeout_ms))
                  (retries (.@ cand migration_max_retries))
                  (bias    (.@ cand cross_bridge_failover_bias))
                  (depth   (.@ cand standby_prewarm_depth))
                  (mtls?   (.@ cand require_mtls_migration))
                  (dig?    (.@ cand require_slab_digest))
                  (ucan?   (.@ cand require_ucan_admission))
                  (forb-q? (.@ cand forbid_quarantined_target))
                  (forb-s? (.@ cand forbid_defederated_spillover))
                  (loss    (.@ cand max_failover_loss_slabs))
                  (rpar    (.@ cand require_parity_pct))
                  (mdr     (.@ cand max_drift_ppm))
                  (mphy    (.@ cand max_phys_mb))
                  (ok?     (and (eq? mtls? #t)
                                (eq? dig? #t)
                                (eq? ucan? #t)
                                (eq? forb-q? #t)
                                (eq? forb-s? #t)
                                (fx= loss 0)
                                (fx= rpar 100)
                                (fx= mdr 0)
                                (fx<= mphy 512))))
             (if (not ok?)
               (.o score_milli: 0
                   speedup_milli: 0
                   accept_pct: 0
                   parity_pct: 0
                   drift_ppm: 999999
                   peak_phys_mb: 1024
                   peak_mtl_mb: 0
                   nan_inf: 0
                   extra_ok: #f
                   extra_reason: "sealed-failover-invariant-violated")
               (let* ((target-probe (if (>= prewarm-pct 50) 300 400))
                      (probe-bonus  (max 0 (- 300 (quotient (abs (- probe target-probe)) 4))))
                      (drain-bonus  (max 0 (- 240 (quotient (abs (- drain 1200)) 10))))
                      (retry-bonus  (* (min 3 retries) 90))
                      (target-bias  (if (>= bridge-pct 25) 25 15))
                      (bias-bonus   (max 0 (- 260 (* (abs (- bias target-bias)) 8))))
                      (depth-bonus  (* (min 4 depth) 110))
                      (speedup      (+ 1400 probe-bonus drain-bonus retry-bonus
                                       bias-bonus depth-bonus))
                      (accept       (min 100 (+ 84 (* (min 4 depth) 3) (min 4 retries)))))
                 (.o score_milli:  (+ speedup (* accept 4))
                     speedup_milli: speedup
                     accept_pct:    accept
                     parity_pct:    100
                     drift_ppm:     0
                     peak_phys_mb:  (min mphy (+ 128 (* depth 12)))
                     peak_mtl_mb:   0
                     nan_inf:       0
                     extra_ok:      #t
                     extra_reason:  "failover-migration-verified")))))))
    (run-evolution-engine!
      EvolvableFailoverMigrationPolicy. oracle!
      tag-prefix: "failover-pol"
      snapshot-path: snap-path)))
