;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Runtime.evolution` — Cross-SubCluster Dynamic
;;; Capacity Rebalancing & Multi-Tenant UCAN Quota Evolution
;;; (`runtime/evolution/capacity-rebalance.ss`).
;;;
;;; Architecture:
;;;   1. Domain 10 (`EvolvableCapacityRebalancePolicy.`):
;;;        Declares `(:: @ [CapacityRebalancePolicy. Evolvable.])` exposing
;;;        tunable rebalancing & fairness genes (`rebalance_batch_limit`,
;;;        `tenant_burst_pct`, `cool_watermark_pct`, `hot_watermark_pct`,
;;;        `rebalance_cooldown_ms`) while sealing ten zero-trust sovereignty,
;;;        multi-tenant isolation & integrity invariants in `frozen_slots` via
;;;        SRFI-226 `0`-byte rejection.
;;;   2. Multi-Tenant UCAN Quota & Fair-Share Admission Gate:
;;;        Enforces per-tenant UCAN-scoped concurrency and state-slab byte
;;;        quotas with priority-aware burst headroom, rejecting noisy-neighbor
;;;        floods, revoked tenant leases, and cross-tenant identity replays at
;;;        `0` bytes (`rollback_bytes = 0`) without starving co-resident peers.
;;;   3. Tidal-Load Hot-to-Cool Live Bit-31 Rebalancing Engine:
;;;        Detects overloaded Decode peers (`util >= hot_watermark_pct`), picks
;;;        the coolest admissible healthy Decode peer (`util <= cool_watermark_pct`)
;;;        across local or explicitly bridged sub-clusters while excluding
;;;        quarantined/UCAN-revoked peers and blocking spillover under
;;;        `defederated-sovereign` (`0` bytes leaked), and streams only missing
;;;        delta prefix slabs over parallel mTLS 1.3 Bit-31 raw data lanes.
;;;   4. Closed-Loop Domain 10 Evolution + Live mTLS Wire Sync:
;;;        Evolves `EvolvableCapacityRebalancePolicy.` from live admission and
;;;        rebalancing telemetry, commits the champion into `LineageRegistry`,
;;;        and propagates it over live mTLS `IHave -> IWant -> Delta`.

(export CapacityRebalancePolicySpec
        CapacityRebalancePolicy.
        EvolvableCapacityRebalancePolicy.
        TenantQuotaContract
        TenantAdmissionDecision
        CapacityRebalanceReport
        RebalanceEvolutionSummary
        evolution-evolve-capacity-rebalance-policy!
        make-capacity-coordinator
        capacity-coordinator?
        capacity-coordinator-policy
        capacity-coordinator-set-policy!
        capacity-register-tenant!
        capacity-tenant-contract
        capacity-revoke-tenant!
        capacity-admit-tenant-stream!
        capacity-release-tenant-stream!
        capacity-register-peer!
        capacity-update-peer-load!
        capacity-peer-utilization-pct
        capacity-select-rebalance-target
        capacity-rebalance-stream!
        capacity-rebalance-reports
        capacity-backpressure-drops
        capacity-revoked-drops
        capacity-cross-tenant-drops
        capacity-defederated-drops
        capacity-evolve-from-telemetry!)

(import (only-in :clan/poo/object .def .o .@)
        :std/sync/threads
        :tao3k/kontinuum/runtime/concurrency/control
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/reasoning/evolution/ascent-evolution-federation-oracle
        :tao3k/kontinuum/reasoning/evolution/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/lineage/federated-lineage
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        :tao3k/kontinuum/reasoning/evolution/disagg-cluster)

;; ============================================================================
;; 1. Helpers
;; ============================================================================

(def (%list-has-str? xs target)
  (let lp ((cur xs))
    (cond
     ((null? cur) #f)
     ((equal? (car cur) target) #t)
     (else (lp (cdr cur))))))

(def (%union-strs a b)
  (let lp ((xs b) (acc a))
    (if (null? xs)
      acc
      (if (%list-has-str? acc (car xs))
        (lp (cdr xs) acc)
        (lp (cdr xs) (cons (car xs) acc))))))

(def (%count-overlap req warm)
  (let lp ((xs req) (n 0))
    (if (null? xs)
      n
      (lp (cdr xs) (if (%list-has-str? warm (car xs)) (+ n 1) n)))))

(def (%util-pct load cap)
  (let ((c (max 1 cap)))
    (min 100 (quotient (* (max 0 load) 100) c))))

;; ============================================================================
;; 2. Domain 10: `EvolvableCapacityRebalancePolicy.` (POO + `json-proto`)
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

;; ============================================================================
;; 3. Typed `json-proto` Contracts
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
;; 4. Domain 10 Evolution Oracle (`evolution-evolve-capacity-rebalance-policy!`)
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
           ;; Monotonic reward gradient from conservative base defaults
           ;; (batch=1, burst=100, cool=30, hot=70, cooldown=500):
           ;; +step moves toward balanced tidal throughput & fair burst headroom.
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
       snapshot-path:    (snap-path "/tmp/rt7_capacity_rebalance_policy.json")
       bp-drops:         (bp-drops 0)
       slabs-migrated:   (slabs-mig 0)
       bytes-saved:      (bytes-saved 0))
  (run-evolution-engine!
    EvolvableCapacityRebalancePolicy.
    (%make-rebalance-oracle bp-drops slabs-mig bytes-saved)
    tag-prefix:    "rebalance-pol"
    snapshot-path: snap-path))

;; ============================================================================
;; 5. Capacity Rebalance Coordinator & Peer Load State
;; ============================================================================

(defstruct %peer-load
  (did subcluster role load max-batch-cap warm-keys rtt-ms)
  transparent: #t)

(defstruct %capacity-coordinator
  (mtx host worker wire-node overlay ledger rebalance-pol disagg-pol local-subcluster
   tenants peers active-streams reports
   backpressure-drops revoked-drops cross-tenant-drops defederated-drops)
  transparent: #t)

(def (capacity-coordinator? x)
  (%capacity-coordinator? x))

(def (make-capacity-coordinator host worker wire-node overlay ledger
                                rebalance-policy: (rpol EvolvableCapacityRebalancePolicy.)
                                disagg-policy:    (dpol EvolvableDisaggClusterPolicy.)
                                local-subcluster: (lsubc #f))
  (let ((subc (or lsubc (.@ (ensemble-overlay-status overlay) subcluster_id))))
    (make-%capacity-coordinator
      (make-mutex 'capacity-rebalance-coord)
      host worker wire-node overlay ledger rpol dpol subc
      (make-hash-table)
      (make-hash-table)
      (make-hash-table)
      '()
      0 0 0 0)))

(def (capacity-coordinator-policy coord)
  (mutex-lock! (%capacity-coordinator-mtx coord))
  (let ((p (%capacity-coordinator-rebalance-pol coord)))
    (mutex-unlock! (%capacity-coordinator-mtx coord))
    p))

(def (capacity-coordinator-set-policy! coord pol)
  (mutex-lock! (%capacity-coordinator-mtx coord))
  (set! (%capacity-coordinator-rebalance-pol coord) pol)
  (mutex-unlock! (%capacity-coordinator-mtx coord))
  pol)

(def (capacity-rebalance-reports coord)
  (mutex-lock! (%capacity-coordinator-mtx coord))
  (let ((r (reverse (%capacity-coordinator-reports coord))))
    (mutex-unlock! (%capacity-coordinator-mtx coord))
    r))

(def (capacity-backpressure-drops coord)
  (%capacity-coordinator-backpressure-drops coord))

(def (capacity-revoked-drops coord)
  (%capacity-coordinator-revoked-drops coord))

(def (capacity-cross-tenant-drops coord)
  (%capacity-coordinator-cross-tenant-drops coord))

(def (capacity-defederated-drops coord)
  (%capacity-coordinator-defederated-drops coord))

;; ============================================================================
;; 6. Multi-Tenant UCAN Quota Ledger & Fail-Closed SRFI-226 Admission Gate
;; ============================================================================

(def (capacity-register-tenant! coord tenant-id issuer-did subject-did subcluster-id
                                max-active-streams max-slab-bytes
                                priority-weight: (prio 100))
  (let ((tc (%make-tenant-contract tenant-id issuer-did subject-did subcluster-id
                                   max-active-streams max-slab-bytes prio 0 0 #f)))
    (mutex-lock! (%capacity-coordinator-mtx coord))
    (hash-put! (%capacity-coordinator-tenants coord) tenant-id tc)
    (mutex-unlock! (%capacity-coordinator-mtx coord))
    tc))

(def (capacity-tenant-contract coord tenant-id)
  (mutex-lock! (%capacity-coordinator-mtx coord))
  (let ((tc (hash-get (%capacity-coordinator-tenants coord) tenant-id)))
    (mutex-unlock! (%capacity-coordinator-mtx coord))
    tc))

(def (capacity-revoke-tenant! coord tenant-id)
  (mutex-lock! (%capacity-coordinator-mtx coord))
  (let ((cur (hash-get (%capacity-coordinator-tenants coord) tenant-id)))
    (if (not cur)
      (begin
        (mutex-unlock! (%capacity-coordinator-mtx coord))
        #f)
      (let ((upd (%make-tenant-contract
                   (.@ cur tenant_id) (.@ cur issuer_did) (.@ cur subject_did)
                   (.@ cur subcluster_id) (.@ cur max_active_streams)
                   (.@ cur max_slab_bytes) (.@ cur priority_weight)
                   (.@ cur active_streams) (.@ cur active_slab_bytes) #t)))
        (hash-put! (%capacity-coordinator-tenants coord) tenant-id upd)
        (mutex-unlock! (%capacity-coordinator-mtx coord))
        upd))))

(def (capacity-admit-tenant-stream! coord tenant-id stream-id req-slab-bytes
                                    lease-subject-did: (lsubj #f)
                                    lease-subcluster:  (lsubc #f))
  (let ((gate-tag (make-prompt-token 'capacity-tenant-admission))
        (mu       (%capacity-coordinator-mtx coord)))
    (call-with-control-prompt gate-tag
      (lambda ()
        (mutex-lock! mu)
        (let ((dec
               (try
                 (let* ((tc   (hash-get (%capacity-coordinator-tenants coord) tenant-id))
                        (pol  (%capacity-coordinator-rebalance-pol coord))
                        (ov   (%capacity-coordinator-overlay coord))
                        (reg? (and tc #t))
                        (rev? (and tc (.@ tc revoked)))
                        (smis? (and tc lsubj (not (string=? lsubj (.@ tc subject_did)))))
                        (sblk? (and tc lsubc (not (string=? lsubc (.@ tc subcluster_id)))
                                    (let ((st (ensemble-overlay-status ov)))
                                      (or (string=? (.@ st lifecycle_state) "defederated-sovereign")
                                          (not (%list-has-str? (.@ st bridged_clusters) lsubc))))))
                        (base-lim (if tc (.@ tc max_active_streams) 0))
                        (eff-lim  (if (and tc (>= (.@ tc priority_weight) 100))
                                    (max base-lim (quotient (* base-lim (.@ pol tenant_burst_pct)) 100))
                                    base-lim))
                        (used-s   (if tc (.@ tc active_streams) 0))
                        (used-b   (if tc (.@ tc active_slab_bytes) 0))
                        (max-b    (if tc (.@ tc max_slab_bytes) 0))
                        (next-s   (+ used-s 1))
                        (next-b   (+ used-b (max 0 req-slab-bytes)))
                        (qexc?    (and tc (or (> next-s eff-lim) (> next-b max-b)))))
                   (let-values (((adm? reason bp?)
                                 (ascent-verify-tenant-quota-admission reg? rev? smis? sblk? qexc?)))
                     (cond
                      (adm?
                       (let ((upd (%make-tenant-contract
                                    (.@ tc tenant_id) (.@ tc issuer_did) (.@ tc subject_did)
                                    (.@ tc subcluster_id) base-lim max-b
                                    (.@ tc priority_weight) next-s next-b #f)))
                         (hash-put! (%capacity-coordinator-tenants coord) tenant-id upd)
                         (hash-put! (%capacity-coordinator-active-streams coord) stream-id tenant-id)
                         (%make-admission-decision #t tenant-id next-s eff-lim next-b max-b #f 0 reason)))
                      ((string=? reason "tenant-ucan-revoked")
                       (set! (%capacity-coordinator-revoked-drops coord) (+ (%capacity-coordinator-revoked-drops coord) 1))
                       (%make-admission-decision #f tenant-id used-s base-lim used-b max-b #f 0 reason))
                      ((string=? reason "tenant-ucan-subject-mismatch")
                       (set! (%capacity-coordinator-cross-tenant-drops coord) (+ (%capacity-coordinator-cross-tenant-drops coord) 1))
                       (%make-admission-decision #f tenant-id used-s base-lim used-b max-b #f 0 reason))
                      ((string=? reason "tenant-subcluster-scope-blocked")
                       (set! (%capacity-coordinator-defederated-drops coord) (+ (%capacity-coordinator-defederated-drops coord) 1))
                       (%make-admission-decision #f tenant-id used-s base-lim used-b max-b #f 0 reason))
                      ((string=? reason "tenant-quota-backpressure")
                       (set! (%capacity-coordinator-backpressure-drops coord) (+ (%capacity-coordinator-backpressure-drops coord) 1))
                       (%make-admission-decision #f tenant-id used-s eff-lim used-b max-b bp? 0 reason))
                      (else
                       (%make-admission-decision #f tenant-id 0 0 0 0 #f 0 reason)))))
                 (finally (mutex-unlock! mu)))))
          (if (.@ dec admitted) dec (abort-to-control-prompt gate-tag dec))))
      (lambda (aborted-decision) aborted-decision))))

(def (capacity-release-tenant-stream! coord tenant-id stream-id slab-bytes)
  (mutex-lock! (%capacity-coordinator-mtx coord))
  (let ((cur (hash-get (%capacity-coordinator-tenants coord) tenant-id)))
    (when cur
      (let ((upd (%make-tenant-contract
                   (.@ cur tenant_id) (.@ cur issuer_did) (.@ cur subject_did)
                   (.@ cur subcluster_id) (.@ cur max_active_streams)
                   (.@ cur max_slab_bytes) (.@ cur priority_weight)
                   (max 0 (- (.@ cur active_streams) 1))
                   (max 0 (- (.@ cur active_slab_bytes) (max 0 slab-bytes)))
                   (.@ cur revoked))))
        (hash-put! (%capacity-coordinator-tenants coord) tenant-id upd)))
    (hash-remove! (%capacity-coordinator-active-streams coord) stream-id)
    (mutex-unlock! (%capacity-coordinator-mtx coord))
    #t))

;; ============================================================================
;; 7. Peer Load Registry & Hot-to-Cool Candidate Selection
;; ============================================================================

(def (capacity-register-peer! coord peer-did subcluster-id
                              role:          (p-role "decode")
                              load:          (p-load 0)
                              max-batch-cap: (p-cap 100)
                              warm-keys:     (p-warm '())
                              rtt-ms:        (p-rtt 1))
  (let ((pl (make-%peer-load peer-did subcluster-id p-role p-load (max 1 p-cap) p-warm p-rtt)))
    (mutex-lock! (%capacity-coordinator-mtx coord))
    (hash-put! (%capacity-coordinator-peers coord) peer-did pl)
    (mutex-unlock! (%capacity-coordinator-mtx coord))
    pl))

(def (capacity-update-peer-load! coord peer-did new-load warm-keys: (new-warm #f))
  (mutex-lock! (%capacity-coordinator-mtx coord))
  (let ((pl (hash-get (%capacity-coordinator-peers coord) peer-did)))
    (when pl
      (set! (%peer-load-load pl) (max 0 new-load))
      (when new-warm
        (set! (%peer-load-warm-keys pl) new-warm)))
    (mutex-unlock! (%capacity-coordinator-mtx coord))
    pl))

(def (capacity-peer-utilization-pct coord peer-did)
  (mutex-lock! (%capacity-coordinator-mtx coord))
  (let ((pl (hash-get (%capacity-coordinator-peers coord) peer-did)))
    (mutex-unlock! (%capacity-coordinator-mtx coord))
    (if pl (%util-pct (%peer-load-load pl) (%peer-load-max-batch-cap pl)) 0)))

(def (capacity-select-rebalance-target coord source-did required-prefix-keys)
  (mutex-lock! (%capacity-coordinator-mtx coord))
  (let* ((pol    (%capacity-coordinator-rebalance-pol coord))
         (ov     (%capacity-coordinator-overlay coord))
         (ledger (%capacity-coordinator-ledger coord))
         (wn     (%capacity-coordinator-wire-node coord))
         (lsubc  (%capacity-coordinator-local-subcluster coord))
         (ov-st  (ensemble-overlay-status ov))
         (brs    (.@ ov-st bridged_clusters))
         (defed? (string=? (.@ ov-st lifecycle_state) "defederated-sovereign"))
         (cool-w (.@ pol cool_watermark_pct))
         (peers  (hash-values (%capacity-coordinator-peers coord))))
    (mutex-unlock! (%capacity-coordinator-mtx coord))
    (let* ((facts (map (lambda (p)
                         (let* ((pdid  (%peer-load-did p))
                                (psubc (%peer-load-subcluster p))
                                (util  (%util-pct (%peer-load-load p) (%peer-load-max-batch-cap p))))
                           `((excluded?        . ,(string=? pdid source-did))
                             (role-ok?         . ,(string=? (%peer-load-role p) "decode"))
                             (quarantined?     . ,(and ledger (not (gossip-peer-admitted? ledger pdid))))
                             (revoked?         . ,(and wn (ensemble-wire-did-revoked? wn pdid)))
                             (over-limit?      . ,(> util cool-w))
                             (same-subcluster? . ,(string=? psubc lsubc))
                             (bridged?         . ,(%list-has-str? brs psubc)))))
                       peers))
           (ver   (ascent-verify-federation-peer-eligibility facts defederated-sovereign?: defed?))
           (eligs (cdr (assq 'eligible-indices ver)))
           (bdef? (cdr (assq 'defederated-blocked? ver))))
      (let lp ((xs peers) (idx 0) (best #f) (best-score -1000000) (best-br? #f))
        (if (null? xs)
          (cond
           (best  (values best best-br? "selected"))
           (bdef? (values #f #f "defederated-sovereign-rebalance-blocked"))
           (else  (values #f #f "no-cool-healthy-target")))
          (if (not (ascent-federation-index-member? idx eligs))
            (lp (cdr xs) (fx+ idx 1) best best-score best-br?)
            (let* ((p     (car xs))
                   (same? (string=? (%peer-load-subcluster p) lsubc))
                   (util  (%util-pct (%peer-load-load p) (%peer-load-max-batch-cap p)))
                   (ovlp  (%count-overlap required-prefix-keys (%peer-load-warm-keys p)))
                   (score (+ (if same? 40 0) (* ovlp 20) (- 100 util) (- (%peer-load-rtt-ms p)))))
              (if (> score best-score)
                (lp (cdr xs) (fx+ idx 1) p score (not same?))
                (lp (cdr xs) (fx+ idx 1) best best-score best-br?)))))))))

;; ============================================================================
;; 8. Live Hot-to-Cool Bit-31 Prefix-State Rebalancing (`capacity-rebalance-stream!`)
;; ============================================================================

(def (capacity-rebalance-stream! coord tenant-id stream-id source-did prefix-slabs
                                 delta-load: (dload 15))
  (let ((reb-tag (make-prompt-token 'capacity-live-rebalance)))
    (call-with-control-prompt reb-tag
      (lambda ()
        (mutex-lock! (%capacity-coordinator-mtx coord))
        (let* ((tc      (hash-get (%capacity-coordinator-tenants coord) tenant-id))
               (owner   (hash-get (%capacity-coordinator-active-streams coord) stream-id))
               (src-pl  (hash-get (%capacity-coordinator-peers coord) source-did))
               (pol     (%capacity-coordinator-rebalance-pol coord))
               (hot-w   (.@ pol hot_watermark_pct)))
          (mutex-unlock! (%capacity-coordinator-mtx coord))
          (cond
           ((or (not tc) (.@ tc revoked))
            (when (and tc (.@ tc revoked))
              (mutex-lock! (%capacity-coordinator-mtx coord))
              (set! (%capacity-coordinator-revoked-drops coord)
                    (+ (%capacity-coordinator-revoked-drops coord) 1))
              (mutex-unlock! (%capacity-coordinator-mtx coord)))
            (abort-to-control-prompt reb-tag
              (%make-rebalance-report #f tenant-id stream-id source-did "" "" #f
                                      0 0 0 0 0 0 #t 0 "tenant-revoked-or-unknown")))
           ((and owner (not (string=? owner tenant-id)))
            (mutex-lock! (%capacity-coordinator-mtx coord))
            (set! (%capacity-coordinator-cross-tenant-drops coord)
                  (+ (%capacity-coordinator-cross-tenant-drops coord) 1))
            (mutex-unlock! (%capacity-coordinator-mtx coord))
            (abort-to-control-prompt reb-tag
              (%make-rebalance-report #f tenant-id stream-id source-did "" "" #f
                                      0 0 0 0 0 0 #t 0 "cross-tenant-rebalance-forbidden")))
           ((not src-pl)
            (abort-to-control-prompt reb-tag
              (%make-rebalance-report #f tenant-id stream-id source-did "" "" #f
                                      0 0 0 0 0 0 #t 0 "source-peer-unknown")))
           (else
            (let ((src-util (%util-pct (%peer-load-load src-pl)
                                       (%peer-load-max-batch-cap src-pl))))
              (when (< src-util hot-w)
                (abort-to-control-prompt reb-tag
                  (%make-rebalance-report #f tenant-id stream-id source-did "" "" #f
                                          src-util 0 0 0 0 0 #t 0 "source-below-hot-watermark")))
              (let ((req-keys (map car prefix-slabs)))
                (let-values (((dst-pl cross-br? sel-reason)
                              (capacity-select-rebalance-target coord source-did req-keys)))
                  (when (not dst-pl)
                    (when (string=? sel-reason "defederated-sovereign-rebalance-blocked")
                      (mutex-lock! (%capacity-coordinator-mtx coord))
                      (set! (%capacity-coordinator-defederated-drops coord)
                            (+ (%capacity-coordinator-defederated-drops coord) 1))
                      (mutex-unlock! (%capacity-coordinator-mtx coord)))
                    (abort-to-control-prompt reb-tag
                      (%make-rebalance-report #f tenant-id stream-id source-did "" "" #f
                                              src-util 0 0 0 0 0 #t 0 sel-reason)))
                  (let* ((dst-did   (%peer-load-did dst-pl))
                         (dst-subc  (%peer-load-subcluster dst-pl))
                         (dst-util  (%util-pct (%peer-load-load dst-pl)
                                               (%peer-load-max-batch-cap dst-pl)))
                         (dst-warm  (%peer-load-warm-keys dst-pl))
                         (handoff   (disagg-handoff-state-slabs!
                                      (%capacity-coordinator-worker coord)
                                      dst-did
                                      stream-id
                                      prefix-slabs
                                      target-warm-keys: dst-warm
                                      policy:           (%capacity-coordinator-disagg-pol coord)))
                         (ok?       (.@ handoff ok))
                         (mig-n     (.@ handoff slabs_sent))
                         (skip-n    (.@ handoff slabs_skipped))
                         (sent-b    (.@ handoff bytes_sent))
                         (saved-b   (.@ handoff bytes_saved))
                         (zloss?    (and ok? (= (+ mig-n skip-n) (length prefix-slabs)))))
                    (when ok?
                      (mutex-lock! (%capacity-coordinator-mtx coord))
                      (set! (%peer-load-load src-pl)
                            (max 0 (- (%peer-load-load src-pl) dload)))
                      (set! (%peer-load-load dst-pl)
                            (min (%peer-load-max-batch-cap dst-pl)
                                 (+ (%peer-load-load dst-pl) dload)))
                      (set! (%peer-load-warm-keys dst-pl)
                            (%union-strs (%peer-load-warm-keys dst-pl) req-keys))
                      (mutex-unlock! (%capacity-coordinator-mtx coord)))
                    (let ((rep (%make-rebalance-report
                                 ok? tenant-id stream-id source-did dst-did dst-subc cross-br?
                                 src-util dst-util mig-n skip-n sent-b saved-b
                                 zloss? 0 (if ok? "rebalanced" (.@ handoff reason)))))
                      (mutex-lock! (%capacity-coordinator-mtx coord))
                      (set! (%capacity-coordinator-reports coord)
                            (cons rep (%capacity-coordinator-reports coord)))
                      (mutex-unlock! (%capacity-coordinator-mtx coord))
                      rep)))))))))
      (lambda (aborted-rep) aborted-rep))))

;; ============================================================================
;; 9. Closed-Loop Domain 10 Evolution + Live mTLS Wire Propagation
;; ============================================================================

(def (capacity-evolve-from-telemetry! coord rebalance-registry
                                      target-id:       (tid "capacity-rebalance-default")
                                      snapshot-path:   (snap-path "/tmp/rt7_capacity_rebalance_live.json")
                                      sync-wire-nodes: (sync-nodes '()))
  (let* ((reps       (capacity-rebalance-reports coord))
         (bp-drops   (capacity-backpressure-drops coord))
         (slabs-mig  (let lp ((xs reps) (n 0))
                       (if (null? xs) n (lp (cdr xs) (+ n (.@ (car xs) slabs_migrated))))))
         (bytes-sav  (let lp ((xs reps) (n 0))
                       (if (null? xs) n (lp (cdr xs) (+ n (.@ (car xs) bytes_saved)))))))
    (let-values (((rsum rchamp _rhist)
                  (evolution-evolve-capacity-rebalance-policy!
                    snapshot-path:  snap-path
                    bp-drops:       bp-drops
                    slabs-migrated: slabs-mig
                    bytes-saved:    bytes-sav)))
      (capacity-coordinator-set-policy! coord rchamp)
      (lineage-registry-record-promotion!
        rebalance-registry tid rchamp
        speedup-milli: (.@ rsum champion_speedup_milli)
        accept-pct:    (.@ rsum champion_accept_pct)
        parity-pct:    100
        drift-ppm:     0
        origin:        "capacity-rebalance-telemetry-evolve")
      ;; Propagate newly evolved Domain 10 champion over live mTLS wire sync
      (let* ((src-did  (EnsembleWireTransport-did (%capacity-coordinator-host coord)))
             (src-subc (%capacity-coordinator-local-subcluster coord))
             (prom-sum
               (let lp ((peers sync-nodes) (tot 0))
                 (if (null? peers)
                   tot
                   (let* ((peer-wn (car peers))
                          (srep    (ensemble-wire-sync-peer! peer-wn src-did src-subc)))
                     (lp (cdr peers) (+ tot (.@ srep envelopes_promoted))))))))
        (validate RebalanceEvolutionSummary
                  (.o ok:                      #t
                      rebalance_policy_name:   (.@ rchamp policy_name)
                      rebalance_speedup_milli: (.@ rsum champion_speedup_milli)
                      sealed_rejects:          (.@ rsum sealed_slot_rejects)
                      rollback_bytes:          (.@ rsum rollback_bytes)
                      wire_sync_promoted:      prom-sum
                      reason:                  "capacity-rebalance-evolved-and-synced"))))))
