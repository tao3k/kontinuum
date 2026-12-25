;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Reasoning.evolution` — Cross-SubCluster Dynamic
;;; Capacity Rebalancing & Multi-Tenant UCAN Quota Evolution
;;; (`reasoning/evolution/capacity-rebalance.ss`).
;;; Synchronized with:
;;;   - `docs/40-49-specs/48.01-distributed-federation-epp-and-cartridge-mesh.org`
;;;   - `docs/50-59-decisions/58.01-distributed-federation-and-formal-verification-decisions.org`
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

(import (only-in :clan/poo/object .def .o .@ force-object)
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
        :tao3k/kontinuum/reasoning/evolution/disagg-cluster)

;; ============================================================================
;; 1. Helpers
;; ============================================================================

(def (%list-has-str? xs target) => :boolean
  (let lp ((cur xs)) => :boolean
    (cond
     ((null? cur) #f)
     ((equal? (car cur) target) #t)
     (else (lp (cdr cur))))))

;; O(N+M) hash-set string union with zero-alloc 0/1-element fast path.
(def (%union-strs a b)
  (cond
   ((null? b) a)
   ((null? a) b)
   ((null? (cdr b))
    (let ((x (car b))) (if (%list-has-str? a x) a (cons x a))))
   (else
    (let ((seen (make-hash-table)))
      (for-each (lambda (s) (hash-put! seen s #t)) a)
      (let lp ((xs b) (acc a))
        (if (null? xs)
          acc
          (let ((x (car xs)))
            (if (hash-key? seen x)
              (lp (cdr xs) acc)
              (begin
                (hash-put! seen x #t)
                (lp (cdr xs) (cons x acc)))))))))))

;; O(N+M) hash-set prefix overlap count with zero-alloc fast path.
(def (%count-overlap req warm) => :fixnum
  (cond
   ((or (null? req) (null? warm)) 0)
   ((null? (cdr warm))
    (let ((w (car warm)))
      (let lp ((xs req) (n 0)) => :fixnum
        (if (null? xs) (fx+ n 0) (lp (cdr xs) (if (equal? (car xs) w) (fx+ n 1) n))))))
   (else
    (let ((wset (make-hash-table)))
      (for-each (lambda (s) (hash-put! wset s #t)) warm)
      (let lp ((xs req) (n 0)) => :fixnum
        (if (null? xs) (fx+ n 0) (lp (cdr xs) (if (hash-key? wset (car xs)) (fx+ n 1) n))))))))

(def (%util-pct (load : :fixnum) (cap : :fixnum)) => :fixnum
  (let ((c (fxmax 1 cap)))
    (fxmin 100 (fxquotient (fx* (fxmax 0 load) 100) c))))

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
       snapshot-path:    (snap-path (runtime-scratch-path "capacity_rebalance_policy.json"))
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

(def (%assert-sealed-capacity-policy! pol)
  (let ((vpol (validate CapacityRebalancePolicySpec pol)))
    (unless (capacity-rebalance-policy-safe? vpol)
      (error "capacity-rebalance: sealed policy invariant violated" (.@ vpol policy_name)))
    vpol))

(def (make-capacity-coordinator host worker wire-node overlay ledger
                                rebalance-policy: (rpol EvolvableCapacityRebalancePolicy.)
                                disagg-policy:    (dpol EvolvableDisaggClusterPolicy.)
                                local-subcluster: (lsubc #f))
  (let ((subc (or lsubc (.@ (ensemble-overlay-status overlay) subcluster_id)))
        (vrpol (%assert-sealed-capacity-policy! rpol)))
    (make-%capacity-coordinator
      (make-completion-fifo-gate 'capacity-rebalance-coord)
      host worker wire-node overlay ledger vrpol dpol subc
      (make-hash-table)
      (make-hash-table)
      (make-hash-table)
      '()
      0 0 0 0)))

(def (capacity-coordinator-policy coord)
  (with-completion-fifo-gate (%capacity-coordinator-mtx coord) (%capacity-coordinator-rebalance-pol coord)))
(def (capacity-coordinator-set-policy! coord pol)
  (let ((vpol (%assert-sealed-capacity-policy! pol)))
    (with-completion-fifo-gate (%capacity-coordinator-mtx coord)
      (set! (%capacity-coordinator-rebalance-pol coord) vpol) vpol)))
(def (capacity-rebalance-reports coord)
  (with-completion-fifo-gate (%capacity-coordinator-mtx coord) (reverse (%capacity-coordinator-reports coord))))
(def (capacity-backpressure-drops coord)
  (with-completion-fifo-gate (%capacity-coordinator-mtx coord) (%capacity-coordinator-backpressure-drops coord)))
(def (capacity-revoked-drops coord)
  (with-completion-fifo-gate (%capacity-coordinator-mtx coord) (%capacity-coordinator-revoked-drops coord)))
(def (capacity-cross-tenant-drops coord)
  (with-completion-fifo-gate (%capacity-coordinator-mtx coord) (%capacity-coordinator-cross-tenant-drops coord)))
(def (capacity-defederated-drops coord)
  (with-completion-fifo-gate (%capacity-coordinator-mtx coord) (%capacity-coordinator-defederated-drops coord)))

;; ============================================================================
;; 6. Multi-Tenant UCAN Quota Ledger & Fail-Closed SRFI-226 Admission Gate
;; ============================================================================

(def (capacity-register-tenant! coord tenant-id issuer-did subject-did subcluster-id
                                max-active-streams max-slab-bytes
                                priority-weight: (prio 100))
  (when (or (not (string? tenant-id)) (fx= (string-length tenant-id) 0)
            (not (string? issuer-did)) (fx= (string-length issuer-did) 0)
            (not (string? subject-did)) (fx= (string-length subject-did) 0)
            (not (string? subcluster-id)) (fx= (string-length subcluster-id) 0)
            (< max-active-streams 0) (< max-slab-bytes 0)
            (<= prio 0))
    (error "capacity-rebalance: invalid tenant quota contract" tenant-id))
  (let ((tc (%make-tenant-contract tenant-id issuer-did subject-did subcluster-id
                                   max-active-streams max-slab-bytes prio 0 0 #f)))
    (with-completion-fifo-gate (%capacity-coordinator-mtx coord)
      (hash-put! (%capacity-coordinator-tenants coord) tenant-id tc)
      tc)))

(def (capacity-tenant-contract coord tenant-id)
  (with-completion-fifo-gate (%capacity-coordinator-mtx coord)
    (hash-get (%capacity-coordinator-tenants coord) tenant-id)))

(def (capacity-revoke-tenant! coord tenant-id)
  (with-completion-fifo-gate (%capacity-coordinator-mtx coord)
    (let ((cur (hash-get (%capacity-coordinator-tenants coord) tenant-id)))
      (if (not cur)
        #f
        (let ((upd (%make-tenant-contract
                     (.@ cur tenant_id) (.@ cur issuer_did) (.@ cur subject_did)
                     (.@ cur subcluster_id) (.@ cur max_active_streams)
                     (.@ cur max_slab_bytes) (.@ cur priority_weight)
                     (.@ cur active_streams) (.@ cur active_slab_bytes) #t)))
          (hash-put! (%capacity-coordinator-tenants coord) tenant-id upd)
          upd)))))

(def (capacity-admit-tenant-stream! coord tenant-id stream-id req-slab-bytes
                                    lease-subject-did: (lsubj #f)
                                    lease-subcluster:  (lsubc #f))
  (let ((gate-tag (make-prompt-token 'capacity-tenant-admission))
        (mu       (%capacity-coordinator-mtx coord)))
    (call-with-control-prompt gate-tag
      (lambda ()
        (let ((dec
               (with-completion-fifo-gate mu
                 (let* ((tc   (hash-get (%capacity-coordinator-tenants coord) tenant-id))
                        (ex   (hash-get (%capacity-coordinator-active-streams coord) stream-id))
                        (pol  (%capacity-coordinator-rebalance-pol coord))
                        (ov   (%capacity-coordinator-overlay coord))
                        (base-lim (if tc (.@ tc max_active_streams) 0))
                        (eff-lim  (if (and tc (>= (.@ tc priority_weight) 100))
                                    (max base-lim (quotient (* base-lim (.@ pol tenant_burst_pct)) 100))
                                    base-lim))
                        (used-s   (if tc (.@ tc active_streams) 0))
                        (used-b   (if tc (.@ tc active_slab_bytes) 0))
                        (max-b    (if tc (.@ tc max_slab_bytes) 0)))
                   (cond
                    ((or (not (integer? req-slab-bytes)) (< req-slab-bytes 0))
                     (%make-admission-decision #f tenant-id used-s eff-lim used-b max-b #f 0
                                               "invalid-negative-slab-bytes"))
                    ((pair? ex)
                     (unless (string=? (car ex) tenant-id)
                       (set! (%capacity-coordinator-cross-tenant-drops coord)
                             (+ (%capacity-coordinator-cross-tenant-drops coord) 1)))
                     (%make-admission-decision #f tenant-id used-s eff-lim used-b max-b #f 0
                                               "stream-id-already-active"))
                    (else
                     (let* ((reg?  (and tc #t))
                            (rev?  (and tc (.@ tc revoked)))
                            (smis? (and tc lsubj (not (string=? lsubj (.@ tc subject_did)))))
                            (sblk? (and tc lsubc (not (string=? lsubc (.@ tc subcluster_id)))
                                        (let ((st (ensemble-overlay-status ov)))
                                          (or (string=? (.@ st lifecycle_state) "defederated-sovereign")
                                              (not (%list-has-str? (.@ st bridged_clusters) lsubc))))))
                            (next-s (+ used-s 1))
                            (next-b (+ used-b req-slab-bytes))
                            (qexc?  (and tc (or (> next-s eff-lim) (> next-b max-b)))))
                       (let-values (((adm? reason bp?)
                                     (ascent-verify-tenant-quota-admission reg? rev? smis? sblk? qexc?)))
                         (cond
                          (adm?
                           (let ((upd (%make-tenant-contract
                                        (.@ tc tenant_id) (.@ tc issuer_did) (.@ tc subject_did)
                                        (.@ tc subcluster_id) base-lim max-b
                                        (.@ tc priority_weight) next-s next-b #f)))
                             (hash-put! (%capacity-coordinator-tenants coord) tenant-id upd)
                             (hash-put! (%capacity-coordinator-active-streams coord)
                                        stream-id (cons tenant-id req-slab-bytes))
                             (%make-admission-decision #t tenant-id next-s eff-lim next-b max-b #f 0 reason)))
                          ((string=? reason "tenant-ucan-revoked")
                           (set! (%capacity-coordinator-revoked-drops coord)
                                 (+ (%capacity-coordinator-revoked-drops coord) 1))
                           (%make-admission-decision #f tenant-id used-s base-lim used-b max-b #f 0 reason))
                          ((string=? reason "tenant-ucan-subject-mismatch")
                           (set! (%capacity-coordinator-cross-tenant-drops coord)
                                 (+ (%capacity-coordinator-cross-tenant-drops coord) 1))
                           (%make-admission-decision #f tenant-id used-s base-lim used-b max-b #f 0 reason))
                          ((string=? reason "tenant-subcluster-scope-blocked")
                           (set! (%capacity-coordinator-defederated-drops coord)
                                 (+ (%capacity-coordinator-defederated-drops coord) 1))
                           (%make-admission-decision #f tenant-id used-s base-lim used-b max-b #f 0 reason))
                          ((string=? reason "tenant-quota-backpressure")
                           (set! (%capacity-coordinator-backpressure-drops coord)
                                 (+ (%capacity-coordinator-backpressure-drops coord) 1))
                           (%make-admission-decision #f tenant-id used-s eff-lim used-b max-b bp? 0 reason))
                          (else
                           (%make-admission-decision #f tenant-id 0 0 0 0 #f 0 reason)))))))))))
          (if (.@ dec admitted) dec (abort-to-control-prompt gate-tag dec))))
      (lambda (aborted-decision) aborted-decision))))

(def (capacity-release-tenant-stream! coord tenant-id stream-id _slab-bytes)
  (with-completion-fifo-gate (%capacity-coordinator-mtx coord)
    (let* ((ast (capacity-active-streams-tbl coord))
           (rec (hash-get ast stream-id))
           (cur (hash-get (%capacity-coordinator-tenants coord) tenant-id)))
      (if (not (and (pair? rec) (string=? (car rec) tenant-id) cur))
        #f
        (let* ((alloc-b (max 0 (cdr rec)))
               (upd (%make-tenant-contract
                      (.@ cur tenant_id) (.@ cur issuer_did) (.@ cur subject_did)
                      (.@ cur subcluster_id) (.@ cur max_active_streams)
                      (.@ cur max_slab_bytes) (.@ cur priority_weight)
                      (max 0 (- (.@ cur active_streams) 1))
                      (max 0 (- (.@ cur active_slab_bytes) alloc-b))
                      (.@ cur revoked))))
          (hash-put! (%capacity-coordinator-tenants coord) tenant-id upd)
          (hash-remove! ast stream-id)
          #t)))))

(def (capacity-active-streams-tbl coord)
  (%capacity-coordinator-active-streams coord))

;; ============================================================================
;; 7. Peer Load Registry & Hot-to-Cool Candidate Selection
;; ============================================================================

(def (capacity-register-peer! coord peer-did subcluster-id
                              role:          (p-role "decode")
                              load:          (p-load 0)
                              max-batch-cap: (p-cap 100)
                              warm-keys:     (p-warm '())
                              rtt-ms:        (p-rtt 1))
  (let ((pl (make-%peer-load peer-did subcluster-id p-role (max 0 p-load) (max 1 p-cap) p-warm (max 0 p-rtt))))
    (with-completion-fifo-gate (%capacity-coordinator-mtx coord)
      (hash-put! (%capacity-coordinator-peers coord) peer-did pl)
      pl)))

(def (capacity-update-peer-load! coord peer-did new-load warm-keys: (new-warm #f))
  (with-completion-fifo-gate (%capacity-coordinator-mtx coord)
    (let ((pl (hash-get (%capacity-coordinator-peers coord) peer-did)))
      (when pl
        (set! (%peer-load-load pl) (max 0 new-load))
        (when new-warm
          (set! (%peer-load-warm-keys pl) new-warm)))
      pl)))

(def (capacity-peer-utilization-pct coord peer-did)
  (let ((pl (with-completion-fifo-gate (%capacity-coordinator-mtx coord)
              (hash-get (%capacity-coordinator-peers coord) peer-did))))
    (if pl (%util-pct (%peer-load-load pl) (%peer-load-max-batch-cap pl)) 0)))

(def (capacity-select-rebalance-target coord source-did required-prefix-keys)
  (let-values (((pol ov ledger wn lsubc ov-st brs defed? cool-w peers)
                (with-completion-fifo-gate (%capacity-coordinator-mtx coord)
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
                    (values pol ov ledger wn lsubc ov-st brs defed? cool-w peers)))))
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

(def (%rebalance-reject reb-tag tid sid src-did src-util reason)
  (abort-to-control-prompt reb-tag
    (%make-rebalance-report #f tid sid src-did "" "" #f src-util 0 0 0 0 0 #t 0 reason)))

(def (capacity-rebalance-stream! coord tenant-id stream-id source-did prefix-slabs
                                 delta-load: (dload 15))
  (let ((reb-tag   (make-prompt-token 'capacity-live-rebalance))
        (eff-dload (if (integer? dload) (max 0 dload) 0))
        (mu        (%capacity-coordinator-mtx coord)))
    (call-with-control-prompt reb-tag
      (lambda ()
        (let-values (((tc owner src-pl hot-w)
                      (with-completion-fifo-gate mu
                        (let* ((tc     (hash-get (%capacity-coordinator-tenants coord) tenant-id))
                               (rec    (hash-get (%capacity-coordinator-active-streams coord) stream-id))
                               (owner  (and (pair? rec) (car rec)))
                               (src-pl (hash-get (%capacity-coordinator-peers coord) source-did))
                               (pol    (%capacity-coordinator-rebalance-pol coord)))
                          (values tc owner src-pl (.@ pol hot_watermark_pct))))))
          (cond
           ((or (not tc) (.@ tc revoked))
            (when (and tc (.@ tc revoked))
              (with-completion-fifo-gate mu
                (set! (%capacity-coordinator-revoked-drops coord)
                      (fx+ (%capacity-coordinator-revoked-drops coord) 1))))
            (%rebalance-reject reb-tag tenant-id stream-id source-did 0 "tenant-revoked-or-unknown"))
           ((and owner (not (string=? owner tenant-id)))
            (with-completion-fifo-gate mu
              (set! (%capacity-coordinator-cross-tenant-drops coord)
                    (fx+ (%capacity-coordinator-cross-tenant-drops coord) 1)))
            (%rebalance-reject reb-tag tenant-id stream-id source-did 0 "cross-tenant-rebalance-forbidden"))
           ((not src-pl)
            (%rebalance-reject reb-tag tenant-id stream-id source-did 0 "source-peer-unknown"))
           (else
            (let ((src-util (%util-pct (%peer-load-load src-pl)
                                       (%peer-load-max-batch-cap src-pl))))
              (when (< src-util hot-w)
                (%rebalance-reject reb-tag tenant-id stream-id source-did src-util "source-below-hot-watermark"))
              (let ((req-keys (map car prefix-slabs)))
                (let-values (((dst-pl cross-br? sel-reason)
                              (capacity-select-rebalance-target coord source-did req-keys)))
                  (when (not dst-pl)
                    (when (string=? sel-reason "defederated-sovereign-rebalance-blocked")
                      (with-completion-fifo-gate mu
                        (set! (%capacity-coordinator-defederated-drops coord)
                              (fx+ (%capacity-coordinator-defederated-drops coord) 1))))
                    (%rebalance-reject reb-tag tenant-id stream-id source-did src-util sel-reason))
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
                    (with-completion-fifo-gate mu
                      (let ((tc2 (hash-get (%capacity-coordinator-tenants coord) tenant-id)))
                        (when (and ok? tc2 (not (.@ tc2 revoked)))
                          (set! (%peer-load-load src-pl)
                                (max 0 (- (%peer-load-load src-pl) eff-dload)))
                          (set! (%peer-load-load dst-pl)
                                (min (%peer-load-max-batch-cap dst-pl)
                                     (+ (%peer-load-load dst-pl) eff-dload)))
                          (set! (%peer-load-warm-keys dst-pl)
                                (%union-strs (%peer-load-warm-keys dst-pl) req-keys)))))
                    (let ((rep (%make-rebalance-report
                                 ok? tenant-id stream-id source-did dst-did dst-subc cross-br?
                                 src-util dst-util mig-n skip-n sent-b saved-b
                                 zloss? 0 (if ok? "rebalanced" (.@ handoff reason)))))
                      (with-completion-fifo-gate mu
                        (set! (%capacity-coordinator-reports coord)
                              (cons rep (%capacity-coordinator-reports coord))))
                      rep)))))))))
      (lambda (aborted-rep) aborted-rep))))

;; ============================================================================
;; 9. Closed-Loop Domain 10 Evolution + Live mTLS Wire Propagation
;; ============================================================================

(def (capacity-evolve-from-telemetry! coord rebalance-registry
                                      target-id:       (tid "capacity-rebalance-default")
                                      snapshot-path:   (snap-path (runtime-scratch-path "capacity_rebalance_live.json"))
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
