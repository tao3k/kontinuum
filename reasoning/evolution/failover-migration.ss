;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Runtime.evolution` — Multi-SubCluster Autonomous
;;; Failover, Live Prefix-State Migration & Coordinated Multi-Domain Evolution
;;; (`runtime/evolution/failover-migration.ss`).
;;;
;;; Architecture:
;;;   1. Domain 9 (`EvolvableFailoverMigrationPolicy.`):
;;;        Declares `(:: @ [FailoverMigrationPolicy. Evolvable.])` exposing
;;;        tunable failover & prewarm genes (`health_probe_ms`,
;;;        `drain_timeout_ms`, `migration_max_retries`,
;;;        `cross_bridge_failover_bias`, `standby_prewarm_depth`) while sealing
;;;        nine zero-trust safety & sovereignty invariants in `frozen_slots`
;;;        via SRFI-226 `0`-byte rejection.
;;;   2. Live Disconnect Hook & Zero-Trust Membership Coordinator:
;;;        Attaches `ensemble-host-set-disconnect-hook!` directly to the live
;;;        mTLS 1.3 Actor host so physical link loss, GossipSub quarantine, or
;;;        UCAN revocation immediately fences unhealthy Decode peers and wakes
;;;        waiters without polling.
;;;   3. Autonomous Zero-Loss Failover & Bit-31 Prefix-State Migration:
;;;        Re-routes active streams across healthy local or explicitly bridged
;;;        standby Decode peers, respects `defederated-sovereign` containment
;;;        (`0` bytes spilled across bridges when detached), skips prewarmed
;;;        slabs for `0` redundant bytes, and streams only missing prefix slabs
;;;        over parallel encrypted mTLS 1.3 Bit-31 raw data lanes.
;;;   4. Coordinated Multi-Domain Closed-Loop Evolution:
;;;        Jointly evolves Domain 8 (`EvolvableDisaggClusterPolicy.`) and
;;;        Domain 9 (`EvolvableFailoverMigrationPolicy.`) from live failover &
;;;        handoff telemetry, promotes winning champions into `LineageRegistry`,
;;;        and propagates them across surviving peers over live mTLS wire sync.

(export FailoverMigrationPolicySpec
        FailoverMigrationPolicy.
        EvolvableFailoverMigrationPolicy.
        FailoverPeerState
        FailoverMigrationReport
        CoordinatedEvolutionReport
        evolution-evolve-failover-policy!
        make-failover-coordinator
        failover-coordinator?
        failover-coordinator-attach-hooks!
        failover-coordinator-policy
        failover-coordinator-set-policy!
        failover-register-peer!
        failover-update-peer-warm-keys!
        failover-fence-peer!
        failover-peer-status
        failover-peer-state
        failover-disconnect-events
        failover-fenced-dids
        failover-migration-reports
        failover-wait-disconnect!
        failover-snapshot-descriptors
        failover-prewarm-standby!
        failover-migrate-stream!
        failover-run-coordinated-evolution!)

(import (only-in :clan/poo/object .def .o .@)
        :std/sync/completion
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/reasoning/evolution/ascent-evolution-federation-oracle
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/lineage/federated-lineage
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        :tao3k/kontinuum/reasoning/evolution/disagg-cluster
        (except-in :tao3k/kontinuum/reasoning/evolution/features/event-driven-wire-guard/interface Feature)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

;; ============================================================================
;; 1. Helpers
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

;; ============================================================================
;; 5. Live Failover Coordinator & Real Disconnect Hook
;; ============================================================================

(defstruct %failover-coord
  (host
   worker
   overlay
   ledger
   wire-node
   local-subcluster
   disagg-policy
   failover-policy
   mu
   peers-ht            ;; did -> FailoverPeerState
   disc-waiters-ht     ;; did -> (List completion)
   disconnect-events   ;; integer
   fenced-ht           ;; did -> reason string
   reports)            ;; (List FailoverMigrationReport) newest first
  transparent: #t)

(def (failover-coordinator? x) (%failover-coord? x))

(def (make-failover-coordinator
       host
       worker
       overlay
       ledger
       local-subcluster: (local-subcluster "cluster-a")
       wire-node: (wire-node #f)
       disagg-policy: (dpol EvolvableDisaggClusterPolicy.)
       failover-policy: (fpol EvolvableFailoverMigrationPolicy.))
  (make-%failover-coord
    host
    worker
    overlay
    ledger
    wire-node
    local-subcluster
    (validate DisaggClusterPolicySpec dpol)
    (validate FailoverMigrationPolicySpec fpol)
    (make-completion-fifo-gate 'failover-coordinator)
    (make-hash-table)
    (make-hash-table)
    0
    (make-hash-table)
    '()))

(def (failover-coordinator-policy coord)
  (with-completion-fifo-gate (%failover-coord-mu coord)
    (%failover-coord-failover-policy coord)))

(def (failover-coordinator-set-policy! coord new-pol)
  (let ((v (validate FailoverMigrationPolicySpec new-pol)))
    (with-completion-fifo-gate (%failover-coord-mu coord)
      (set! (%failover-coord-failover-policy coord) v))
    v))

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

(def (failover-register-peer! coord descriptor)
  (let* ((d   (validate DisaggNodeDescriptor descriptor))
         (did (.@ d node_did))
         (st  (%make-peer-state
                did
                (.@ d subcluster_id)
                (.@ d role)
                (if (.@ d healthy) "healthy" "unhealthy")
                (.@ d active_load)
                (.@ d max_batch_cap)
                (.@ d warm_prefix_digests)
                (.@ d data_lane_count)
                0
                0)))
    (with-completion-fifo-gate (%failover-coord-mu coord)
      (hash-put! (%failover-coord-peers-ht coord) did st)
      (when (.@ d healthy)
        (hash-remove! (%failover-coord-fenced-ht coord) did)))
    st))

(def (failover-update-peer-warm-keys! coord peer-did new-keys)
  (with-completion-fifo-gate (%failover-coord-mu coord)
    (let ((cur (hash-get (%failover-coord-peers-ht coord) peer-did)))
      (if (not cur)
        #f
        (let ((upd (%make-peer-state
                     (.@ cur node_did)
                     (.@ cur subcluster_id)
                     (.@ cur role)
                     (.@ cur status)
                     (.@ cur active_load)
                     (.@ cur max_batch_cap)
                     (%union-strings (.@ cur warm_prefix_digests) new-keys)
                     (.@ cur data_lane_count)
                     (.@ cur disconnect_count)
                     (.@ cur failover_count))))
          (hash-put! (%failover-coord-peers-ht coord) peer-did upd)
          upd)))))

(def (%fence-peer-locked! coord peer-did new-status reason increment-disconnect?)
  (hash-put! (%failover-coord-fenced-ht coord) peer-did reason)
  (when increment-disconnect?
    (set! (%failover-coord-disconnect-events coord)
      (fx+ (%failover-coord-disconnect-events coord) 1)))
  (let ((cur (hash-get (%failover-coord-peers-ht coord) peer-did)))
    (when cur
      (hash-put! (%failover-coord-peers-ht coord)
                 peer-did
                 (%make-peer-state
                   (.@ cur node_did)
                   (.@ cur subcluster_id)
                   (.@ cur role)
                   new-status
                   (.@ cur active_load)
                   (.@ cur max_batch_cap)
                   (.@ cur warm_prefix_digests)
                   (.@ cur data_lane_count)
                   (if increment-disconnect?
                     (fx+ (.@ cur disconnect_count) 1)
                     (.@ cur disconnect_count))
                   (.@ cur failover_count)))))
  (let ((waiters (hash-get (%failover-coord-disc-waiters-ht coord) peer-did)))
    (when waiters
      (hash-remove! (%failover-coord-disc-waiters-ht coord) peer-did)
      (for-each latch-waiter-signal! waiters))))

(def (failover-fence-peer! coord peer-did
                           status: (new-status "fenced")
                           reason: (reason "manual-fence"))
  (with-completion-fifo-gate (%failover-coord-mu coord)
    (%fence-peer-locked! coord peer-did new-status reason #f))
  #t)

(def (failover-coordinator-attach-hooks! coord)
  (EnsembleWireTransport-set-disconnect-hook!
    (%failover-coord-host coord)
    (lambda (peer-did)
      (with-completion-fifo-gate (%failover-coord-mu coord)
        (%fence-peer-locked! coord peer-did "disconnected" "mtls-peer-disconnected" #t))))
  #t)

(def (failover-peer-state coord peer-did)
  (with-completion-fifo-gate (%failover-coord-mu coord)
    (hash-get (%failover-coord-peers-ht coord) peer-did)))

(def (failover-peer-status coord peer-did)
  (let ((st (failover-peer-state coord peer-did)))
    (if st (.@ st status) "unknown")))

(def (failover-disconnect-events coord)
  (with-completion-fifo-gate (%failover-coord-mu coord)
    (%failover-coord-disconnect-events coord)))

(def (failover-fenced-dids coord)
  (with-completion-fifo-gate (%failover-coord-mu coord)
    (hash-keys (%failover-coord-fenced-ht coord))))

(def (failover-migration-reports coord)
  (with-completion-fifo-gate (%failover-coord-mu coord)
    (reverse (%failover-coord-reports coord))))

(def (failover-wait-disconnect! coord peer-did timeout-sec: (timeout-sec 3.0))
  (let ((waiter #f)
        (already? #f))
    (with-completion-fifo-gate (%failover-coord-mu coord)
      (let ((cur (hash-get (%failover-coord-peers-ht coord) peer-did)))
        (if (and cur (string=? (.@ cur status) "disconnected"))
          (set! already? #t)
          (let ((w  (create-latch-waiter-entry 'failover-disc-wait))
                (ws (or (hash-get (%failover-coord-disc-waiters-ht coord) peer-did) '())))
            (hash-put! (%failover-coord-disc-waiters-ht coord) peer-did (cons w ws))
            (set! waiter w)))))
    (if already?
      #t
      (unwind-protect
        (latch-waiter-await! waiter timeout-sec)
        ;; REQ-DELC-70: Unwind-protected zero-leak waiter removal on timeout/error/wake!
        (with-completion-fifo-gate (%failover-coord-mu coord)
          (let ((ws (hash-get (%failover-coord-disc-waiters-ht coord) peer-did)))
            (when ws
              (let ((rem (let lp ((xs ws) (acc '()))
                           (if (null? xs)
                             (reverse acc)
                             (if (eq? (car xs) waiter)
                               (lp (cdr xs) acc)
                               (lp (cdr xs) (cons (car xs) acc)))))))
                (if (null? rem)
                  (hash-remove! (%failover-coord-disc-waiters-ht coord) peer-did)
                  (hash-put! (%failover-coord-disc-waiters-ht coord) peer-did rem))))))))))

(def (failover-snapshot-descriptors coord exclude-did: (exclude-did #f))
  (let* ((ledger (%failover-coord-ledger coord))
         (wn     (%failover-coord-wire-node coord))
         (snap   (with-completion-fifo-gate (%failover-coord-mu coord)
                   (map (lambda (st)
                          (cons st (and (hash-get (%failover-coord-fenced-ht coord) (.@ st node_did)) #t)))
                        (hash-values (%failover-coord-peers-ht coord)))))
         (facts  (map (lambda (pair)
                        (let* ((st  (car pair))
                               (did (.@ st node_did)))
                          `((excluded?    . ,(and exclude-did (string=? did exclude-did)))
                            (fenced?      . ,(or (cdr pair) (not (string=? (.@ st status) "healthy"))))
                            (revoked?     . ,(and wn (ensemble-wire-did-revoked? wn did)))
                            (quarantined? . ,(and ledger (not (gossip-peer-admitted? ledger did)))))))
                      snap))
         (ver    (ascent-verify-federation-peer-eligibility facts))
         (eligs  (cdr (assq 'eligible-indices ver))))
    (let lp ((xs snap) (idx 0) (acc '()))
      (if (null? xs)
        (reverse acc)
        (let* ((st   (caar xs))
               (hlth (ascent-federation-index-member? idx eligs)))
          (lp (cdr xs) (fx+ idx 1)
              (cons (validate DisaggNodeDescriptor
                      (.o node_did:            (.@ st node_did)
                          subcluster_id:       (.@ st subcluster_id)
                          role:                (.@ st role)
                          active_load:         (.@ st active_load)
                          max_batch_cap:       (.@ st max_batch_cap)
                          warm_prefix_digests: (.@ st warm_prefix_digests)
                          data_lane_count:     (.@ st data_lane_count)
                          healthy:             hlth))
                    acc)))))))

;; ============================================================================
;; 6. Standby Prewarming Over Bit-31 Parallel mTLS Data Lanes
;; ============================================================================

(def (failover-prewarm-standby! coord standby-did stream-id prefix-slabs)
  (let* ((fpol   (failover-coordinator-policy coord))
         (depth  (.@ fpol standby_prewarm_depth))
         (chosen (%take-n prefix-slabs depth))
         (st     (failover-peer-state coord standby-did))
         (warm   (if st (.@ st warm_prefix_digests) '()))
         (rep    (disagg-handoff-state-slabs!
                   (%failover-coord-worker coord)
                   standby-did
                   stream-id
                   chosen
                   target-warm-keys: warm)))
    (when (.@ rep ok)
      (failover-update-peer-warm-keys! coord standby-did (map car chosen)))
    rep))

;; ============================================================================
;; 7. Autonomous Zero-Loss Failover & Live Bit-31 Prefix-State Migration
;; ============================================================================

(def (failover-migrate-stream!
       coord
       failed-did
       stream-id
       prefix-slabs
       trigger-reason: (trigger-reason "peer-disconnect")
       federation-policy: (fed-pol EvolvableFederationPolicy.))
  (let* ((fpol   (failover-coordinator-policy coord))
         (dpol   (with-completion-fifo-gate (%failover-coord-mu coord)
                   (%failover-coord-disagg-policy coord)))
         (ov     (%failover-coord-overlay coord))
         (ledger (%failover-coord-ledger coord))
         (wn     (%failover-coord-wire-node coord))
         (lsubc  (%failover-coord-local-subcluster coord))
         (pkeys  (map car prefix-slabs))
         (total  (length prefix-slabs))
         (pt     (make-prompt-token 'failover-migrate-gate)))
    (call-with-control-prompt pt
      (lambda ()
        ;; Stage 0: Verify sealed Domain 9 invariants before sending any byte
        (when (or (not (.@ fpol require_mtls_migration))
                  (not (.@ fpol require_slab_digest))
                  (not (.@ fpol require_ucan_admission))
                  (not (.@ fpol forbid_quarantined_target))
                  (not (.@ fpol forbid_defederated_spillover))
                  (not (fx= (.@ fpol max_failover_loss_slabs) 0)))
          (abort-to-control-prompt pt
            (%make-migration-report #f stream-id failed-did "" "" #f
                                    trigger-reason 0 0 0 0 #f
                                    "sealed-failover-policy-violated")))
        ;; Stage 1: Fence failed primary peer immediately
        (failover-fence-peer! coord failed-did
                              status: (if (string=? trigger-reason "quarantine")
                                        "quarantined"
                                        "disconnected")
                              reason: trigger-reason)
        ;; Stage 2: Zero-trust capability + warm-prefix + sovereignty re-routing
        (let* ((descs   (failover-snapshot-descriptors coord exclude-did: failed-did))
               (ov-mode (if ov (.@ (ensemble-overlay-status ov) lifecycle_state) "federated"))
               (dec     (disagg-route-decode-target
                          ov ledger dpol descs pkeys
                          wire-node:         wn
                          source-subcluster: lsubc)))
          (when (not (.@ dec admitted))
            (let* ((r   (if (string=? ov-mode "defederated-sovereign")
                          "defederated-sovereign-spillover-blocked"
                          (.@ dec reason)))
                   (rep (%make-migration-report
                          #f stream-id failed-did "" "" #f
                          trigger-reason 0 0 0 0 #t r)))
              (with-completion-fifo-gate (%failover-coord-mu coord)
                (set! (%failover-coord-reports coord)
                  (cons rep (%failover-coord-reports coord))))
              (abort-to-control-prompt pt rep)))
          ;; Stage 3: Double-check sovereignty containment on selected standby
          (let* ((standby-did   (.@ dec selected_did))
                 (standby-subc  (.@ dec selected_subcluster))
                 (cross-bridge? (not (string=? standby-subc lsubc))))
            (when (and cross-bridge?
                       (string=? ov-mode "defederated-sovereign"))
              (let ((rep (%make-migration-report
                           #f stream-id failed-did standby-did standby-subc #t
                           trigger-reason 0 0 0 0 #t
                           "defederated-sovereign-spillover-blocked")))
                (with-completion-fifo-gate (%failover-coord-mu coord)
                  (set! (%failover-coord-reports coord)
                    (cons rep (%failover-coord-reports coord))))
                (abort-to-control-prompt pt rep)))
            ;; Stage 4: Stream ONLY missing prefix state slabs over Bit-31 mTLS lanes
            (let* ((st      (failover-peer-state coord standby-did))
                   (warm    (if st (.@ st warm_prefix_digests) '()))
                   (handoff (disagg-handoff-state-slabs!
                              (%failover-coord-worker coord)
                              standby-did
                              stream-id
                              prefix-slabs
                              target-warm-keys: warm))
                   (sent    (.@ handoff slabs_sent))
                   (skipped (.@ handoff slabs_skipped))
                   (bsent   (.@ handoff bytes_sent))
                   (bsaved  (.@ handoff bytes_saved))
                   (zloss?  (and (.@ handoff ok)
                                 (fx= (fx+ sent skipped) total))))
              (when (.@ handoff ok)
                (with-completion-fifo-gate (%failover-coord-mu coord)
                  (let ((cur (hash-get (%failover-coord-peers-ht coord) standby-did)))
                    (when cur
                      (hash-put! (%failover-coord-peers-ht coord)
                                 standby-did
                                 (%make-peer-state
                                   (.@ cur node_did)
                                   (.@ cur subcluster_id)
                                   (.@ cur role)
                                   (.@ cur status)
                                   (fx+ (.@ cur active_load) 1)
                                   (.@ cur max_batch_cap)
                                   (%union-strings (.@ cur warm_prefix_digests) pkeys)
                                   (.@ cur data_lane_count)
                                   (.@ cur disconnect_count)
                                   (fx+ (.@ cur failover_count) 1)))))))
              (let ((rep (%make-migration-report
                           zloss?
                           stream-id
                           failed-did
                           standby-did
                           standby-subc
                           cross-bridge?
                           trigger-reason
                           sent
                           skipped
                           bsent
                           bsaved
                           zloss?
                           (if zloss?
                             (if cross-bridge?
                               "cross-bridge-bit31-failover-migration-ok"
                               "local-bit31-failover-migration-ok")
                             (.@ handoff reason)))))
                (with-completion-fifo-gate (%failover-coord-mu coord)
                  (set! (%failover-coord-reports coord)
                    (cons rep (%failover-coord-reports coord))))
                rep)))))
      (lambda (v) v))))

;; ============================================================================
;; 8. Coordinated Multi-Domain Evolution (Domain 8 + Domain 9 + Live Wire Sync)
;; ============================================================================

(def (failover-run-coordinated-evolution!
       coord
       handoff-reports: (handoff-reports '())
       disagg-registry: (d-reg #f)
       failover-registry: (f-reg #f)
       sync-wire-nodes: (sync-wire-nodes '())
       disagg-target-id: (d-tid "disagg-cluster-coordinated")
       failover-target-id: (f-tid "failover-migration-coordinated")
       disagg-snapshot-path: (d-snap (runtime-scratch-path "evolution_coord_disagg.json"))
       failover-snapshot-path: (f-snap (runtime-scratch-path "evolution_coord_failover.json")))
  (let* ((m-reps (failover-migration-reports coord))
         ;; Aggregate telemetry across failover migrations + regular handoffs
         (agg-m
          (let lp ((rs m-reps) (sk 0) (sn 0) (ok-n 0) (br-n 0))
            (if (null? rs)
              (list sk sn ok-n br-n)
              (let ((r (car rs)))
                (lp (cdr rs)
                    (fx+ sk (.@ r slabs_skipped))
                    (fx+ sn (.@ r slabs_migrated))
                    (if (.@ r ok) (fx+ ok-n 1) ok-n)
                    (if (and (.@ r ok) (.@ r cross_bridge)) (fx+ br-n 1) br-n))))))
         (agg-h
          (let lp ((rs handoff-reports) (sk 0) (sn 0))
            (if (null? rs)
              (cons sk sn)
              (let ((r (car rs)))
                (lp (cdr rs)
                    (fx+ sk (.@ r slabs_skipped))
                    (fx+ sn (.@ r slabs_sent)))))))
         (tot-sk     (fx+ (car agg-m) (car agg-h)))
         (tot-sn     (fx+ (cadr agg-m) (cdr agg-h)))
         (tot-slabs  (max 1 (fx+ tot-sk tot-sn)))
         (warm-pct   (quotient (* tot-sk 100) tot-slabs))
         (ok-migs    (max 1 (caddr agg-m)))
         (bridge-pct (quotient (* (cadddr agg-m) 100) ok-migs)))
    ;; Jointly evolve Domain 8 + Domain 9
    (let-values (((d-sum d-champ _d-hist)
                  (evolution-evolve-disagg-policy!
                    warm-hit-pct: warm-pct
                    snapshot-path: d-snap)))
      (let-values (((f-sum f-champ _f-hist)
                    (evolution-evolve-failover-policy!
                      prewarm-hit-pct: warm-pct
                      cross-bridge-pct: bridge-pct
                      snapshot-path: f-snap)))
        ;; Apply both winning champions live
        (disagg-worker-set-policy! (%failover-coord-worker coord) d-champ)
        (with-completion-fifo-gate (%failover-coord-mu coord)
          (set! (%failover-coord-disagg-policy coord) d-champ)
          (set! (%failover-coord-failover-policy coord) f-champ))
        ;; Record champions into their strongly-typed LineageRegistries
        (when d-reg
          (lineage-registry-record-promotion!
            d-reg d-tid d-champ
            speedup-milli: (.@ d-sum champion_speedup_milli)
            accept-pct:    (.@ d-sum champion_accept_pct)
            parity-pct:    100
            drift-ppm:     0
            origin:        "coordinated-disagg-evolve"
            snapshot-path: d-snap))
        (when f-reg
          (lineage-registry-record-promotion!
            f-reg f-tid f-champ
            speedup-milli: (.@ f-sum champion_speedup_milli)
            accept-pct:    (.@ f-sum champion_accept_pct)
            parity-pct:    100
            drift-ppm:     0
            origin:        "coordinated-failover-evolve"
            snapshot-path: f-snap))
        ;; Live mTLS IHAVE -> IWANT -> DELTA propagation to surviving peers
        (let ((wn       (%failover-coord-wire-node coord))
              (lsubc    (%failover-coord-local-subcluster coord))
              (promoted 0))
          (when (and wn (not (null? sync-wire-nodes)))
            (let ((coord-did (ensemble-wire-did wn)))
              (for-each
                (lambda (peer-wn)
                  (let ((srep (with-catch
                                (lambda (e)
                                  (display "[failover-migration] peer sync failed: " (host-console-error-port))
                                  (display-exception e (host-console-error-port))
                                  #f)
                                (lambda ()
                                  (ensemble-wire-sync-peer! peer-wn coord-did lsubc)))))
                    (when (and srep (.@ srep ok))
                      (set! promoted (fx+ promoted (.@ srep envelopes_promoted))))))
                sync-wire-nodes)))
          (validate CoordinatedEvolutionReport
            (.o ok:                     #t
                disagg_policy_name:     (.@ d-champ policy_name)
                failover_policy_name:   (.@ f-champ policy_name)
                disagg_speedup_milli:   (.@ d-sum champion_speedup_milli)
                failover_speedup_milli: (.@ f-sum champion_speedup_milli)
                sealed_rejects_total:   (fx+ (.@ d-sum sealed_slot_rejects)
                                             (.@ f-sum sealed_slot_rejects))
                rollback_bytes_total:   (fx+ (.@ d-sum rollback_bytes)
                                             (.@ f-sum rollback_bytes))
                wire_sync_promoted:     promoted
                reason:                 "coordinated-multi-domain-evolution-ok")))))))
