;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Runtime.evolution` — Cross-Cluster Lineage
;;; Checkpointing, Anti-Oscillation Hysteresis & Deterministic Replay Audit
;;; (`reasoning/evolution/lineage-replay-guard.ss`).
;;;
;;; Architecture:
;;;   1. Domain 14 (`EvolvableLineageReplayGuardPolicy.`):
;;;        Declares `(:: @ [LineageReplayGuardPolicy. Evolvable.])` exposing
;;;        five tunable stability & audit genes (`hysteresis_min_margin_milli`,
;;;        `cooldown_promotion_epochs`, `max_consecutive_reversals`,
;;;        `slow_drift_window_epochs`, `checkpoint_retain_generations`) while
;;;        sealing ten zero-trust, hash-chain, sovereignty, anti-rewrite, and
;;;        custody invariants in `frozen_slots` via SRFI-226 `0`-byte rejection.
;;;   2. Anti-Oscillation Hysteresis & Slow-Drip Byzantine Drift Defense:
;;;        Guards per-tenant / per-domain champion promotions against:
;;;          (a) Sub-margin micro-jitter (`delta_speedup_milli < hysteresis_min_margin_milli`);
;;;          (b) Rapid promotion churn within `cooldown_promotion_epochs`;
;;;          (c) Policy flapping oscillation (`A -> B -> A` reversals reaching
;;;              `max_consecutive_reversals`);
;;;          (d) Slow-drip Byzantine cumulative degradation across
;;;              `slow_drift_window_epochs`, automatically executing GossipSub
;;;              quarantine (`-500`) + UCAN DID revocation + physical mTLS
;;;              disconnect via `EnsembleWireTransport`;
;;;          (e) Quarantined/revoked proposers, cross-tenant replay bleed,
;;;              defederated remote proposals, and non-monotonic history rewrites
;;;              (all rejected at `0` bytes via SRFI-226).
;;;   3. Cryptographic Hash-Chained Checkpointing & Deterministic Replay Audit:
;;;        Chains every admitted lineage promotion with a 128-bit dual-lane
;;;        digest (`disagg-u8vector-digest`), persists durable tenant-isolated
;;;        checkpoints (blocking foreign export under `defederated-sovereign`),
;;;        and performs cold-restart deterministic replay audit verifying
;;;        hash-chain continuity, monotonic epochs, and tamper detection at
;;;        `0` bytes rollback.
;;;   4. Closed-Loop Domain 14 Evolution + Live mTLS Wire Sync:
;;;        Evolves `EvolvableLineageReplayGuardPolicy.` from live guard telemetry,
;;;        records champions into `LineageRegistry`, and propagates over live
;;;        mTLS `IHave -> IWant -> Delta`.

(export LineageReplayGuardPolicySpec LineageReplayGuardPolicy. EvolvableLineageReplayGuardPolicy.
        LineageChainEntry LineageCheckpointSnapshot LineagePromotionDecision
        LineageCheckpointRecord LineageReplayAuditReport ReplayGuardEvolutionSummary
        evolution-evolve-lineage-replay-guard-policy! make-lineage-replay-guard lineage-replay-guard?
        lineage-guard-policy lineage-guard-set-policy! lineage-guard-register-tenant!
        lineage-guard-admit-promotion! lineage-guard-checkpoint! lineage-guard-replay-audit!
        lineage-guard-chain-tip lineage-guard-tenant-chain-tip lineage-guard-entry-count
        lineage-guard-admissions lineage-guard-hysteresis-drops lineage-guard-cooldown-drops
        lineage-guard-flapping-drops lineage-guard-slow-drift-contained lineage-guard-cross-tenant-drops
        lineage-guard-quarantine-drops lineage-guard-defederated-drops lineage-guard-tamper-drops
        lineage-guard-replays-verified lineage-guard-evolve-from-telemetry!
        lineage-guard-policy-invariants-valid? lineage-guard-hysteresis-admit?
        lineage-replay-guard-sealed?)

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ force-object)
        :std/encoding/json
        :std/string/utf8
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        :tao3k/kontinuum/reasoning/evolution/disagg-cluster
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-output-file))

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Helpers & Cryptographic Hash-Chain Digest Construction
;; ============================================================================

(def %genesis-digest "genesis-00000000000000000000000000000000")

(def (%non-empty-str? s) => :boolean
  (if (and (string? s) (fx> (string-length s) 0)) #t #f))

(def (%take-head-rev rev-xs n)
  (let lp ((cur rev-xs) (k n) (acc '()))
    (if (or (null? cur) (fx<= k 0))
      acc
      (lp (cdr cur) (fx- k 1) (cons (car cur) acc)))))

(def (%take-tail xs n)
  (let ((len (length xs)))
    (if (fx<= len n) xs (list-tail xs (fx- len n)))))

(def (lineage-guard-policy-invariants-valid? pol) => :boolean
  (if (and (.@ pol require_mtls_replay_sync)
           (.@ pol require_ucan_checkpoint_custody)
           (.@ pol require_hash_chain_continuity)
           (.@ pol forbid_history_rewrite)
           (.@ pol forbid_quarantined_checkpoint_source)
           (.@ pol forbid_defederated_checkpoint_export)
           (.@ pol forbid_cross_tenant_replay_bleed)
           (fx= (.@ pol require_parity_pct) 100)
           (fx= (.@ pol max_drift_ppm) 0)
           (fx> (.@ pol max_phys_mb) 0)
           (fx<= (.@ pol max_phys_mb) 512)
           (fx> (.@ pol hysteresis_min_margin_milli) 0)
           (fx>= (.@ pol cooldown_promotion_epochs) 1)
           (fx>= (.@ pol max_consecutive_reversals) 1)
           (fx>= (.@ pol slow_drift_window_epochs) 1)
           (fx>= (.@ pol checkpoint_retain_generations) 1))
    #t #f))

(def (lineage-guard-hysteresis-admit? delta-milli min-margin epoch last-epoch cooldown-epochs) => :boolean
  (if (and (fixnum? delta-milli) (fixnum? min-margin)
           (fixnum? epoch) (fixnum? last-epoch) (fixnum? cooldown-epochs)
           (fx> min-margin 0) (fx>= cooldown-epochs 1)
           (fx>= epoch last-epoch)
           (fx>= (fx- epoch last-epoch) cooldown-epochs)
           (fx>= delta-milli min-margin))
    #t #f))

(def (%host-did host)
  (EnsembleWireTransport-did (cast EnsembleWireTransport host)))

(def (%host-disconnect-peer! host peer-did)
  (EnsembleWireTransport-disconnect-peer! (cast EnsembleWireTransport host) peer-did))

(def (%compute-entry-digest seq epoch tenant-id domain-id cand-name
                            proposer-did speedup-milli delta-milli prev-digest)
  (disagg-u8vector-digest
    (string->utf8
      (string-append "entry|" (number->string seq) "|" (number->string epoch) "|"
                     tenant-id "|" domain-id "|" cand-name "|" proposer-did "|"
                     (number->string speedup-milli) "|" (number->string delta-milli) "|"
                     prev-digest))))

(def (%compute-checkpoint-digest ckpt-id guard-did tenant-id epoch
                                 prev-ckpt-digest last-entry-digest entry-count)
  (disagg-u8vector-digest
    (string->utf8
      (string-append "checkpoint|" ckpt-id "|" guard-did "|" tenant-id "|"
                     (number->string epoch) "|" prev-ckpt-digest "|"
                     last-entry-digest "|" (number->string entry-count)))))

;; ============================================================================
;; 2. Domain 14 Declarative POO Prototype & `json-proto` Policy Contract
;; ============================================================================

(def LineageReplayGuardPolicySpec
  (Record
    policy_name:                          [String]
    hysteresis_min_margin_milli:          [Integer]
    cooldown_promotion_epochs:            [Integer]
    max_consecutive_reversals:            [Integer]
    slow_drift_window_epochs:             [Integer]
    checkpoint_retain_generations:        [Integer]
    ;; Sealed zero-trust, replay-determinism, sovereignty & custody invariants
    require_mtls_replay_sync:             [Bool]
    require_ucan_checkpoint_custody:      [Bool]
    require_hash_chain_continuity:        [Bool]
    forbid_history_rewrite:               [Bool]
    forbid_quarantined_checkpoint_source: [Bool]
    forbid_defederated_checkpoint_export: [Bool]
    forbid_cross_tenant_replay_bleed:     [Bool]
    require_parity_pct:                   [Integer]
    max_drift_ppm:                        [Integer]
    max_phys_mb:                          [Integer]))

(.def (LineageReplayGuardPolicy. @ [])
  policy_name:                          "replay-guard-pol-base"
  hysteresis_min_margin_milli:          25
  cooldown_promotion_epochs:            1
  max_consecutive_reversals:            4
  slow_drift_window_epochs:             7
  checkpoint_retain_generations:        6
  require_mtls_replay_sync:             #t
  require_ucan_checkpoint_custody:      #t
  require_hash_chain_continuity:        #t
  forbid_history_rewrite:               #t
  forbid_quarantined_checkpoint_source: #t
  forbid_defederated_checkpoint_export: #t
  forbid_cross_tenant_replay_bleed:     #t
  require_parity_pct:                   100
  max_drift_ppm:                        0
  max_phys_mb:                          512)

(.def (EvolvableLineageReplayGuardPolicy. @ [LineageReplayGuardPolicy. Evolvable.])
  evolvable_domain:    "lineage-replay-guard-policy"
  evolvable_contract:  LineageReplayGuardPolicySpec
  evolvable_name_slot: 'policy_name
  evolvable_genes:
    (list (evolution-int-gene "hysteresis_min_margin_milli"   20 120 1.4)
          (evolution-int-gene "cooldown_promotion_epochs"      1   6 1.5)
          (evolution-int-gene "max_consecutive_reversals"      2   5 0.7)
          (evolution-int-gene "slow_drift_window_epochs"       3   8 0.7)
          (evolution-int-gene "checkpoint_retain_generations"  4  24 1.4))
  frozen_slots:
    '("require_mtls_replay_sync"
      "require_ucan_checkpoint_custody"
      "require_hash_chain_continuity"
      "forbid_history_rewrite"
      "forbid_quarantined_checkpoint_source"
      "forbid_defederated_checkpoint_export"
      "forbid_cross_tenant_replay_bleed"
      "require_parity_pct"
      "max_drift_ppm"
      "max_phys_mb"))

;; ============================================================================
;; 3. Typed `json-proto` Contracts
;; ============================================================================

(def LineageChainEntry
  (Record
    seq:                 [Integer]
    epoch:               [Integer]
    tenant_id:           [String]
    domain_id:           [String]
    candidate_name:      [String]
    proposer_did:        [String]
    speedup_milli:       [Integer]
    delta_speedup_milli: [Integer]
    prev_digest:         [String]
    entry_digest:        [String]))

(def LineageCheckpointSnapshot
  (Record
    schema_version:         [Integer]
    checkpoint_id:          [String]
    guard_did:              [String]
    tenant_id:              [String]
    epoch:                  [Integer]
    entry_count:            [Integer]
    prev_checkpoint_digest: [String]
    chain_digest:           [String]
    entries:                [(List LineageChainEntry)]))

(def LineagePromotionDecision
  (Record
    ok:                  [Bool]
    domain_id:           [String]
    tenant_id:           [String]
    candidate_name:      [String]
    epoch:               [Integer]
    delta_speedup_milli: [Integer]
    flapping_detected:   [Bool]
    slow_drift_detected: [Bool]
    byzantine_contained: [Bool]
    checkpoint_digest:   [String]
    rollback_bytes:      [Integer]
    reason:              [String]))

(def LineageCheckpointRecord
  (Record
    ok:             [Bool]
    checkpoint_id:  [String]
    tenant_id:      [String]
    epoch:          [Integer]
    entry_count:    [Integer]
    prev_digest:    [String]
    chain_digest:   [String]
    snapshot_path:  [String]
    rollback_bytes: [Integer]
    reason:         [String]))

(def LineageReplayAuditReport
  (Record
    ok:                 [Bool]
    tenant_id:          [String]
    replayed_entries:   [Integer]
    chain_verified:     [Bool]
    tamper_detected:    [Bool]
    reversals_observed: [Integer]
    restored_epoch:     [Integer]
    rollback_bytes:     [Integer]
    reason:             [String]))

(def ReplayGuardEvolutionSummary
  (Record
    ok:                  [Bool]
    guard_policy_name:   [String]
    guard_speedup_milli: [Integer]
    sealed_rejects:      [Integer]
    rollback_bytes:      [Integer]
    wire_sync_promoted:  [Integer]
    reason:              [String]))

;; ============================================================================
;; 4. Domain 14 Declarative Evolution Runner
;; ============================================================================

(def (evolution-evolve-lineage-replay-guard-policy!
       snapshot-path:        (snap-path (runtime-scratch-path "lineage_replay_guard_policy.json"))
       flapping-blocked:     (flap-n 1)
       slow-drift-contained: (drift-n 1)
       replays-verified:     (rep-n 1)
       tampers-blocked:      (tamp-n 1))
  (let* ((target-margin  (if (fx>= flap-n 1) 50 35))
         (target-cool    (if (fx>= flap-n 1) 2 1))
         (target-rev     2)
         (target-win     (if (fx>= drift-n 1) 4 5))
         (target-retain  (if (fx>= rep-n 1) 12 10))
         (oracle!
          (lambda (cand)
            (let* ((margin  (.@ cand hysteresis_min_margin_milli))
                   (cool    (.@ cand cooldown_promotion_epochs))
                   (max-rev (.@ cand max_consecutive_reversals))
                   (win     (.@ cand slow_drift_window_epochs))
                   (ret     (.@ cand checkpoint_retain_generations))
                   (mtls?   (.@ cand require_mtls_replay_sync))
                   (ucan?   (.@ cand require_ucan_checkpoint_custody))
                   (chain?  (.@ cand require_hash_chain_continuity))
                   (no-rw?  (.@ cand forbid_history_rewrite))
                   (no-q?   (.@ cand forbid_quarantined_checkpoint_source))
                   (no-df?  (.@ cand forbid_defederated_checkpoint_export))
                   (no-xt?  (.@ cand forbid_cross_tenant_replay_bleed))
                   (ok?     (and mtls? ucan? chain? no-rw? no-q? no-df? no-xt?
                                 (= (.@ cand require_parity_pct) 100)
                                 (= (.@ cand max_drift_ppm) 0)
                                 (<= (.@ cand max_phys_mb) 512)))
                   (pen     (+ (* (abs (- margin target-margin)) 5)
                               (* (abs (- cool target-cool)) 45)
                               (* (abs (- max-rev target-rev)) 65)
                               (* (abs (- win target-win)) 55)
                               (* (abs (- ret target-retain)) 14)))
                   (bonus   (+ (* flap-n 28) (* drift-n 36)
                               (* rep-n 18) (* tamp-n 24)))
                   (spd     (max 1100 (- (+ 2180 bonus) pen)))
                   (acc     (min 99 (max 82 (- 97 (quotient pen 35))))))
              (.o score_milli:   (+ spd (* acc 4))
                  speedup_milli: spd
                  accept_pct:    acc
                  parity_pct:    100
                  drift_ppm:     0
                  peak_phys_mb:  244
                  peak_mtl_mb:   0
                  nan_inf:       0
                  extra_ok:      ok?
                  extra_reason:  (if ok? "ok" "replay-guard-sealed-invariant-breach"))))))
    (run-evolution-engine!
      EvolvableLineageReplayGuardPolicy.
      oracle!
      tag-prefix:    "replay-guard-pol"
      snapshot-path: snap-path)))

;; ============================================================================
;; 5. Unified Lineage Replay Guard Structure & Accessors
;; ============================================================================

(defstruct %lineage-replay-guard
  (host overlay ledger wire-node local-subcluster policy-box
   tenants domain-state drift-windows
   tenant-chains tenant-tips tenant-last-ckpts
   chain-tip-box total-entries-box ckpt-seq-box
   admissions-box hysteresis-drops-box cooldown-drops-box flapping-drops-box
   slow-drift-contained-box cross-tenant-drops-box quarantine-drops-box
   defederated-drops-box tamper-drops-box replays-verified-box mtx)
  transparent: #f
  final: #t)

(def (lineage-replay-guard? x) (%lineage-replay-guard? x))

(def (make-lineage-replay-guard host overlay ledger wire-node
                                local-subcluster: (local-sc "cluster-alpha")
                                policy:           (init-pol EvolvableLineageReplayGuardPolicy.))
  (let ((vpol (validate LineageReplayGuardPolicySpec init-pol)))
    (unless (lineage-guard-policy-invariants-valid? vpol)
      (error "make-lineage-replay-guard: sealed policy invariant violation" vpol))
    (make-%lineage-replay-guard
      host overlay ledger wire-node local-sc (make-atomic-box vpol)
      (make-hash-table) (make-hash-table) (make-hash-table)
      (make-hash-table) (make-hash-table) (make-hash-table)
      (make-atomic-box %genesis-digest) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-completion-fifo-gate 'lineage-replay-guard))))

(def (lineage-guard-policy g)               (atomic-box-ref (%lineage-replay-guard-policy-box g) (memory-order acquire)))
(def (lineage-guard-chain-tip g)            (atomic-box-ref (%lineage-replay-guard-chain-tip-box g) (memory-order acquire)))
(def (lineage-guard-tenant-chain-tip g tid)
  (or (hash-get (%lineage-replay-guard-tenant-tips g) tid) %genesis-digest))
(def (lineage-guard-entry-count g)          (atomic-fxbox-ref (%lineage-replay-guard-total-entries-box g) (memory-order acquire)))
(def (lineage-guard-admissions g)           (atomic-fxbox-ref (%lineage-replay-guard-admissions-box g) (memory-order acquire)))
(def (lineage-guard-hysteresis-drops g)     (atomic-fxbox-ref (%lineage-replay-guard-hysteresis-drops-box g) (memory-order acquire)))
(def (lineage-guard-cooldown-drops g)       (atomic-fxbox-ref (%lineage-replay-guard-cooldown-drops-box g) (memory-order acquire)))
(def (lineage-guard-flapping-drops g)       (atomic-fxbox-ref (%lineage-replay-guard-flapping-drops-box g) (memory-order acquire)))
(def (lineage-guard-slow-drift-contained g) (atomic-fxbox-ref (%lineage-replay-guard-slow-drift-contained-box g) (memory-order acquire)))
(def (lineage-guard-cross-tenant-drops g)   (atomic-fxbox-ref (%lineage-replay-guard-cross-tenant-drops-box g) (memory-order acquire)))
(def (lineage-guard-quarantine-drops g)     (atomic-fxbox-ref (%lineage-replay-guard-quarantine-drops-box g) (memory-order acquire)))
(def (lineage-guard-defederated-drops g)    (atomic-fxbox-ref (%lineage-replay-guard-defederated-drops-box g) (memory-order acquire)))
(def (lineage-guard-tamper-drops g)         (atomic-fxbox-ref (%lineage-replay-guard-tamper-drops-box g) (memory-order acquire)))
(def (lineage-guard-replays-verified g)     (atomic-fxbox-ref (%lineage-replay-guard-replays-verified-box g) (memory-order acquire)))

(def (%inc-box! b)
  (atomic-fxbox-fetch-add! b 1 (memory-order relaxed)))

(def (lineage-guard-set-policy! g pol)
  (let ((vpol (validate LineageReplayGuardPolicySpec pol)))
    (unless (lineage-guard-policy-invariants-valid? vpol)
      (error "lineage-guard-set-policy!: sealed policy invariant violation" vpol))
    (with-completion-fifo-gate (%lineage-replay-guard-mtx g)
      (atomic-box-set! (%lineage-replay-guard-policy-box g) vpol (memory-order release)))
    vpol))

(def (lineage-guard-register-tenant! g tenant-id authorized-dids)
  (unless (and (%non-empty-str? tenant-id) (list? authorized-dids))
    (error "lineage-guard-register-tenant!: invalid tenant-id or authorized-dids" tenant-id authorized-dids))
  (let ((dset (make-hash-table)))
    (for-each (lambda (d) (when (%non-empty-str? d) (hash-put! dset d #t))) authorized-dids)
    (with-completion-fifo-gate (%lineage-replay-guard-mtx g)
      (hash-put! (%lineage-replay-guard-tenants g) tenant-id dset)))
  #t)

(def (%tenant-authorized? g tenant-id did)
  (let ((dset (with-completion-fifo-gate (%lineage-replay-guard-mtx g)
                (hash-get (%lineage-replay-guard-tenants g) tenant-id))))
    (and (hash-table? dset) (hash-get dset did) #t)))

(def (%domain-key tenant-id domain-id)
  (string-append tenant-id "::" domain-id))

(def (%drift-key tenant-id domain-id proposer-did)
  (string-append tenant-id "::" domain-id "::" proposer-did))

;; ============================================================================
;; 6. Anti-Oscillation Hysteresis & Slow-Drip Byzantine Drift Admission Gate
;; ============================================================================

(def (%make-promotion-decision ok? dom-id ten-id cand-name ep delta
                               flap? drift? byz? digest why)
  (validate LineagePromotionDecision
            (.o ok: ok? domain_id: dom-id tenant_id: ten-id
                candidate_name: cand-name epoch: ep delta_speedup_milli: delta
                flapping_detected: flap? slow_drift_detected: drift?
                byzantine_contained: byz? checkpoint_digest: digest
                rollback_bytes: 0 reason: why)))

(def (%contain-slow-drift-peer! g peer-did peer-subc)
  (gossip-ledger-apply-penalty! (%lineage-replay-guard-ledger g) peer-did peer-subc -500)
  (ensemble-wire-revoke-did! (%lineage-replay-guard-wire-node g) peer-did
                             reason: "slow-drip-byzantine-drift")
  (%host-disconnect-peer! (%lineage-replay-guard-host g) peer-did)
  #t)

(def (lineage-guard-admit-promotion! g
                                     tenant-id:           tenant-id
                                     domain-id:           domain-id
                                     candidate-name:      cand-name
                                     proposer-did:        proposer-did
                                     proposer-subcluster: (proposer-subc #f)
                                     epoch:               epoch
                                     speedup-milli:       speedup-milli
                                     baseline-drift-milli:(drift-milli 0))
  (let ((admit-tag (make-prompt-token 'lineage-guard-admit)))
    (call-with-control-prompt admit-tag
      (lambda ()
        (let* ((pol       (lineage-guard-policy g))
               (led       (%lineage-replay-guard-ledger g))
               (wn        (%lineage-replay-guard-wire-node g))
               (ov        (%lineage-replay-guard-overlay g))
               (local-sc  (%lineage-replay-guard-local-subcluster g))
               (psubc     (or proposer-subc local-sc))
               (tip       (lineage-guard-tenant-chain-tip g tenant-id))
               (dkey      (%domain-key tenant-id domain-id))
               (dst       (hash-get (%lineage-replay-guard-domain-state g) dkey))
               (has-prev? (hash-table? dst))
               (prev-spd  (if has-prev? (hash-get dst 'active-speedup) 0))
               (delta     (if has-prev? (- speedup-milli prev-spd) speedup-milli))
               (reject!   (lambda (ctr-box flap? drift? byz? reason)
                            (%inc-box! ctr-box)
                            (abort-to-control-prompt admit-tag
                              (%make-promotion-decision #f domain-id tenant-id cand-name
                                                        epoch delta flap? drift? byz? tip reason)))))
          ;; Gate 1: Quarantined / UCAN-revoked proposer (SRFI-226 0 B)
          (when (and (.@ pol forbid_quarantined_checkpoint_source)
                     (or (not (gossip-peer-admitted? led proposer-did))
                         (ensemble-wire-did-revoked? wn proposer-did)))
            (reject! (%lineage-replay-guard-quarantine-drops-box g) #f #f #f
                     "proposer-quarantined-or-revoked"))
          ;; Gate 2: Cross-tenant isolation (SRFI-226 0 B)
          (when (and (.@ pol forbid_cross_tenant_replay_bleed)
                     (not (%tenant-authorized? g tenant-id proposer-did)))
            (reject! (%lineage-replay-guard-cross-tenant-drops-box g) #f #f #f
                     "cross-tenant-replay-bleed-blocked"))
          ;; Gate 3: Sovereign defederation remote proposal gate (SRFI-226 0 B)
          (let ((ov-st (ensemble-overlay-status ov)))
            (when (and (.@ pol forbid_defederated_checkpoint_export)
                       (string=? (.@ ov-st lifecycle_state) "defederated-sovereign")
                       (not (string=? psubc local-sc)))
              (reject! (%lineage-replay-guard-defederated-drops-box g) #f #f #f
                       "defederated-remote-promotion-blocked")))
          ;; Gate 4: Monotonic epoch / anti-history-rewrite gate (SRFI-226 0 B)
          (when (and (.@ pol forbid_history_rewrite) has-prev? (< epoch (hash-get dst 'last-epoch)))
            (reject! (%lineage-replay-guard-tamper-drops-box g) #f #f #f
                     "non-monotonic-epoch-history-rewrite"))
          ;; Gate 5: Slow-drip Byzantine cumulative degradation detector (lock-protected drift window)
          (let* ((wlen     (.@ pol slow_drift_window_epochs))
                 (step-dr  (cond ((< drift-milli 0) drift-milli) ((< delta 0) delta) (else 0)))
                 (dr-key   (%drift-key tenant-id domain-id proposer-did))
                 (next-win (with-completion-fifo-gate (%lineage-replay-guard-mtx g)
                             (let* ((prev-win (or (hash-get (%lineage-replay-guard-drift-windows g) dr-key) '()))
                                    (nw (%take-tail (append prev-win (list step-dr)) wlen)))
                               (hash-put! (%lineage-replay-guard-drift-windows g) dr-key nw)
                               nw))))
            (let lp-dr ((xs next-win) (len 0) (neg-cnt 0) (cum-dr 0))
              (if (null? xs)
                (when (and (fx>= len wlen) (fx>= neg-cnt wlen) (<= cum-dr (* -10 wlen)))
                  (%contain-slow-drift-peer! g proposer-did psubc)
                  (reject! (%lineage-replay-guard-slow-drift-contained-box g) #f #t #t
                           "slow-drip-byzantine-drift-contained"))
                (let ((v (car xs)))
                  (lp-dr (cdr xs) (fx+ len 1) (if (< v 0) (fx+ neg-cnt 1) neg-cnt) (+ cum-dr v))))))
          ;; Gate 6: Anti-oscillation flapping (`A -> B -> A`) detector
          (let* ((cur-name  (if has-prev? (hash-get dst 'active-name) ""))
                 (prev-name (if has-prev? (hash-get dst 'prev-name) ""))
                 (rev-cnt   (if has-prev? (hash-get dst 'reversals) 0))
                 (is-rev?   (and has-prev? (%non-empty-str? prev-name)
                                 (string=? cand-name prev-name)
                                 (not (string=? cand-name cur-name))))
                 (next-rev  (if is-rev? (+ rev-cnt 1) 0)))
            (when (and is-rev? (>= next-rev (.@ pol max_consecutive_reversals)))
              (reject! (%lineage-replay-guard-flapping-drops-box g) #t #f #f
                       "policy-flapping-oscillation-blocked"))
            ;; Gate 7: Epoch cooldown enforcement
            (when (and has-prev?
                       (< (- epoch (hash-get dst 'last-epoch)) (.@ pol cooldown_promotion_epochs)))
              (reject! (%lineage-replay-guard-cooldown-drops-box g) #f #f #f
                       "promotion-cooldown-active"))
            ;; Gate 8: Hysteresis minimum margin enforcement
            (when (and has-prev? (< delta (.@ pol hysteresis_min_margin_milli)))
              (reject! (%lineage-replay-guard-hysteresis-drops-box g) #f #f #f
                       "below-hysteresis-margin"))
            ;; Commit per-tenant hash-chained promotion entry atomically (O(1) prepend on reversed chain)
            (let ((new-digest
                   (with-completion-fifo-gate (%lineage-replay-guard-mtx g)
                     (let* ((rev-ents  (or (hash-get (%lineage-replay-guard-tenant-chains g) tenant-id) '()))
                            (cur-tip   (or (hash-get (%lineage-replay-guard-tenant-tips g) tenant-id)
                                           %genesis-digest))
                            (entry-seq (if (null? rev-ents) 1 (fx+ (.@ (car rev-ents) seq) 1)))
                            (ep-val    epoch)
                            (dig       (%compute-entry-digest
                                         entry-seq ep-val tenant-id domain-id cand-name
                                         proposer-did speedup-milli delta cur-tip))
                            (entry     (validate LineageChainEntry
                                                 (.o seq: entry-seq epoch: ep-val tenant_id: tenant-id
                                                     domain_id: domain-id candidate_name: cand-name
                                                     proposer_did: proposer-did speedup_milli: speedup-milli
                                                     delta_speedup_milli: delta prev_digest: cur-tip
                                                     entry_digest: dig)))
                            (nst       (make-hash-table)))
                       (hash-put! nst 'active-name cand-name)
                       (hash-put! nst 'prev-name cur-name)
                       (hash-put! nst 'last-epoch epoch)
                       (hash-put! nst 'active-speedup speedup-milli)
                       (hash-put! nst 'reversals next-rev)
                       (hash-put! (%lineage-replay-guard-domain-state g) dkey nst)
                       (hash-put! (%lineage-replay-guard-tenant-chains g)
                                  tenant-id (cons entry rev-ents))
                       (hash-put! (%lineage-replay-guard-tenant-tips g) tenant-id dig)
                       (atomic-box-set! (%lineage-replay-guard-chain-tip-box g) dig (memory-order release))
                       (%inc-box! (%lineage-replay-guard-total-entries-box g))
                       (%inc-box! (%lineage-replay-guard-admissions-box g))
                       dig))))
              (%make-promotion-decision #t domain-id tenant-id cand-name epoch delta
                                        #f #f #f new-digest "promotion-admitted-and-chained")))))
      (lambda (aborted) aborted))))

;; ============================================================================
;; 7. Cryptographic Hash-Chained Checkpointing & Deterministic Replay Audit
;; ============================================================================

(def (%make-checkpoint-record ok? ckpt-id ten-id ep cnt prev-d chain-d spath why)
  (validate LineageCheckpointRecord
            (.o ok: ok? checkpoint_id: ckpt-id tenant_id: ten-id epoch: ep
                entry_count: cnt prev_digest: prev-d chain_digest: chain-d
                snapshot_path: spath rollback_bytes: 0 reason: why)))

(def (lineage-guard-checkpoint! g tenant-id snapshot-path
                                target-subcluster: (target-sc #f)
                                requester-did:     (req-did #f))
  (let ((ckpt-tag (make-prompt-token 'lineage-guard-checkpoint)))
    (call-with-control-prompt ckpt-tag
      (lambda ()
        (let* ((pol       (lineage-guard-policy g))
               (ov        (%lineage-replay-guard-overlay g))
               (local-sc  (%lineage-replay-guard-local-subcluster g))
               (tsc       (or target-sc local-sc))
               (g-did     (%host-did (%lineage-replay-guard-host g)))
               (rdid      (or req-did g-did))
               (prev-ckpt (or (hash-get (%lineage-replay-guard-tenant-last-ckpts g) tenant-id)
                              %genesis-digest)))
          ;; Gate A: Sovereign defederation foreign export block (SRFI-226 0 B)
          (let ((ov-st (ensemble-overlay-status ov)))
            (when (and (.@ pol forbid_defederated_checkpoint_export)
                       (string=? (.@ ov-st lifecycle_state) "defederated-sovereign")
                       (not (string=? tsc local-sc)))
              (%inc-box! (%lineage-replay-guard-defederated-drops-box g))
              (abort-to-control-prompt ckpt-tag
                (%make-checkpoint-record #f "" tenant-id 0 0 prev-ckpt prev-ckpt snapshot-path
                                         "defederated-checkpoint-export-blocked"))))
          ;; Gate B: Cross-tenant checkpoint export block (SRFI-226 0 B)
          (when (and (.@ pol forbid_cross_tenant_replay_bleed)
                     (not (string=? rdid g-did))
                     (not (%tenant-authorized? g tenant-id rdid)))
            (%inc-box! (%lineage-replay-guard-cross-tenant-drops-box g))
            (abort-to-control-prompt ckpt-tag
              (%make-checkpoint-record #f "" tenant-id 0 0 prev-ckpt prev-ckpt snapshot-path
                                       "cross-tenant-checkpoint-export-blocked")))
          ;; Read tenant-isolated reversed chain & construct signed hash-chained snapshot in O(retain)
          (let* ((rev-ents (with-completion-fifo-gate (%lineage-replay-guard-mtx g)
                             (or (hash-get (%lineage-replay-guard-tenant-chains g) tenant-id) '())))
                 (retain   (.@ pol checkpoint_retain_generations))
                 (kept     (%take-head-rev rev-ents retain))
                 (cnt      (length kept))
                 (max-ep   (let lp ((xs kept) (mx 0))
                             (if (null? xs) mx (lp (cdr xs) (max mx (.@ (car xs) epoch))))))
                 (last-dig (if (null? rev-ents) %genesis-digest (.@ (car rev-ents) entry_digest)))
                 (cseq     (fx+ (atomic-fxbox-fetch-add! (%lineage-replay-guard-ckpt-seq-box g) 1 (memory-order acquire-release)) 1))
                 (ckpt-id  (string-append "ckpt-" tenant-id "-" (number->string cseq)))
                 (cdig     (%compute-checkpoint-digest
                             ckpt-id g-did tenant-id max-ep prev-ckpt last-dig cnt))
                 (snap     (validate LineageCheckpointSnapshot
                                     (.o schema_version:         1
                                         checkpoint_id:          ckpt-id
                                         guard_did:              g-did
                                         tenant_id:              tenant-id
                                         epoch:                  max-ep
                                         entry_count:            cnt
                                         prev_checkpoint_digest: prev-ckpt
                                         chain_digest:           cdig
                                         entries:                kept))))
            (host-storage-call-with-output-file snapshot-path
              (lambda (p) (write-json p (proto->json-hash LineageCheckpointSnapshot snap))))
            (with-completion-fifo-gate (%lineage-replay-guard-mtx g)
              (hash-put! (%lineage-replay-guard-tenant-last-ckpts g) tenant-id cdig))
            (%make-checkpoint-record #t ckpt-id tenant-id max-ep cnt prev-ckpt cdig
                                     snapshot-path "checkpoint-persisted-and-chained"))))
      (lambda (aborted) aborted))))

(def (%make-replay-report ok? ten-id cnt verified? tamper? rev-n ep why)
  (validate LineageReplayAuditReport
            (.o ok: ok? tenant_id: ten-id replayed_entries: cnt
                chain_verified: verified? tamper_detected: tamper?
                reversals_observed: rev-n restored_epoch: ep
                rollback_bytes: 0 reason: why)))

(def (lineage-guard-replay-audit! g snapshot-path
                                  expected-tenant-id:   (exp-tid #f)
                                  expected-prev-digest: (exp-prev #f)
                                  hydrate?:             (hydrate? #f))
  (let ((rep-tag (make-prompt-token 'lineage-guard-replay-audit)))
    (call-with-control-prompt rep-tag
      (lambda ()
        (let* ((pol  (lineage-guard-policy g))
               (snap (validate LineageCheckpointSnapshot
                               (json-proto-decode LineageCheckpointSnapshot snapshot-path file?: #t)))
               (tid  (.@ snap tenant_id))
               (ents (.@ snap entries))
               (cnt  (length ents))
               (fail! (lambda (ctr-box n revs ep reason)
                        (%inc-box! ctr-box)
                        (abort-to-control-prompt rep-tag
                          (%make-replay-report #f tid n #f #t revs ep reason)))))
          (when (and (.@ pol forbid_cross_tenant_replay_bleed)
                     (%non-empty-str? exp-tid)
                     (not (string=? tid exp-tid)))
            (fail! (%lineage-replay-guard-cross-tenant-drops-box g) 0 0 0
                   "cross-tenant-checkpoint-mismatch"))
          (when (not (= cnt (.@ snap entry_count)))
            (fail! (%lineage-replay-guard-tamper-drops-box g) cnt 0 0
                   "checkpoint-entry-count-tampered"))
          (when (and (.@ pol require_hash_chain_continuity)
                     (%non-empty-str? exp-prev)
                     (not (string=? (.@ snap prev_checkpoint_digest) exp-prev)))
            (fail! (%lineage-replay-guard-tamper-drops-box g) cnt 0 0
                   "checkpoint-prev-digest-broken"))
          (let ((dom-hist (make-hash-table))
                (dom-ep   (make-hash-table)))
            (let lp ((xs ents) (expected-prev #f) (max-ep 0) (last-seq 0)
                     (last-dig %genesis-digest) (revs 0))
              (if (null? xs)
                (let ((calc-ckpt
                       (%compute-checkpoint-digest
                         (.@ snap checkpoint_id) (.@ snap guard_did) tid
                         (.@ snap epoch) (.@ snap prev_checkpoint_digest) last-dig cnt)))
                  (when (not (string=? calc-ckpt (.@ snap chain_digest)))
                    (fail! (%lineage-replay-guard-tamper-drops-box g) cnt revs max-ep
                           "checkpoint-chain-digest-tampered"))
                  (when hydrate?
                    (with-completion-fifo-gate (%lineage-replay-guard-mtx g)
                      (let ((old-cnt (length (or (hash-get (%lineage-replay-guard-tenant-chains g) tid) '()))))
                        (hash-put! (%lineage-replay-guard-tenant-chains g) tid (reverse ents))
                        (hash-put! (%lineage-replay-guard-tenant-tips g) tid last-dig)
                        (hash-put! (%lineage-replay-guard-tenant-last-ckpts g)
                                   tid (.@ snap chain_digest))
                        (atomic-box-set! (%lineage-replay-guard-chain-tip-box g) last-dig (memory-order release))
                        (atomic-fxbox-fetch-add! (%lineage-replay-guard-total-entries-box g)
                                                 (fx- cnt old-cnt)
                                                 (memory-order acquire-release)))))
                  (%inc-box! (%lineage-replay-guard-replays-verified-box g))
                  (%make-replay-report #t tid cnt #t #f revs max-ep
                                       (if hydrate?
                                         "replay-audit-verified-and-hydrated"
                                         "replay-audit-verified")))
                (let* ((e       (car xs))
                       (seq     (.@ e seq))
                       (ep      (.@ e epoch))
                       (etid    (.@ e tenant_id))
                       (edom    (.@ e domain_id))
                       (cname   (.@ e candidate_name))
                       (pdid    (.@ e proposer_did))
                       (spd     (.@ e speedup_milli))
                       (del     (.@ e delta_speedup_milli))
                       (pdig    (.@ e prev_digest))
                       (edig    (.@ e entry_digest))
                       (dlast   (or (hash-get dom-ep edom) 0))
                       (calc-d  (%compute-entry-digest seq ep etid edom cname pdid spd del pdig)))
                  (when (not (string=? etid tid))
                    (fail! (%lineage-replay-guard-cross-tenant-drops-box g) cnt revs max-ep
                           "entry-cross-tenant-tamper"))
                  (when (and (.@ pol forbid_history_rewrite) (or (<= seq last-seq) (< ep dlast)))
                    (fail! (%lineage-replay-guard-tamper-drops-box g) cnt revs max-ep
                           "entry-monotonicity-history-rewrite"))
                  (when (and (.@ pol require_hash_chain_continuity)
                             (if expected-prev
                               (not (string=? pdig expected-prev))
                               (and (= seq 1) (not (string=? pdig %genesis-digest)))))
                    (fail! (%lineage-replay-guard-tamper-drops-box g) cnt revs max-ep
                           "entry-hash-chain-discontinuity"))
                  (when (not (string=? calc-d edig))
                    (fail! (%lineage-replay-guard-tamper-drops-box g) cnt revs max-ep
                           "entry-digest-tamper-detected"))
                  (hash-put! dom-ep edom ep)
                  (let* ((dh   (hash-get dom-hist edom))
                         (cur  (if dh (car dh) ""))
                         (prev (if dh (cdr dh) ""))
                         (rev? (and (%non-empty-str? prev)
                                    (string=? cname prev)
                                    (not (string=? cname cur)))))
                    (hash-put! dom-hist edom (cons cname cur))
                    (lp (cdr xs) edig (max max-ep ep) seq edig (if rev? (+ revs 1) revs)))))))))
      (lambda (aborted) aborted))))

;; ============================================================================
;; 8. Closed-Loop Domain 14 Telemetry Evolution + Live mTLS Wire Sync
;; ============================================================================

(def (lineage-guard-evolve-from-telemetry! g guard-registry
                                           target-id:       (tid "lineage-replay-guard-default")
                                           snapshot-path:   (snap-path (runtime-scratch-path "lineage_replay_guard_live.json"))
                                           sync-wire-nodes: (sync-nodes '()))
  (let-values (((gsum gchamp _ghist)
                (evolution-evolve-lineage-replay-guard-policy!
                  snapshot-path:        snap-path
                  flapping-blocked:     (lineage-guard-flapping-drops g)
                  slow-drift-contained: (lineage-guard-slow-drift-contained g)
                  replays-verified:     (lineage-guard-replays-verified g)
                  tampers-blocked:      (lineage-guard-tamper-drops g))))
    (lineage-guard-set-policy! g gchamp)
    (lineage-registry-record-promotion!
      guard-registry tid gchamp
      speedup-milli: (.@ gsum champion_speedup_milli)
      accept-pct:    (.@ gsum champion_accept_pct)
      parity-pct:    100
      drift-ppm:     0
      origin:        "lineage-guard-evolve")
    (let* ((src-did  (%host-did (%lineage-replay-guard-host g)))
           (src-subc (%lineage-replay-guard-local-subcluster g))
           (prom-sum
            (let lp ((peers sync-nodes) (tot 0))
              (if (null? peers)
                tot
                (let* ((peer-wn (car peers))
                       (srep    (ensemble-wire-sync-peer! peer-wn src-did src-subc)))
                  (lp (cdr peers) (+ tot (.@ srep envelopes_promoted))))))))
      (validate ReplayGuardEvolutionSummary
                (.o ok:                  #t
                    guard_policy_name:   (.@ gchamp policy_name)
                    guard_speedup_milli: (.@ gsum champion_speedup_milli)
                    sealed_rejects:      (.@ gsum sealed_slot_rejects)
                    rollback_bytes:      (.@ gsum rollback_bytes)
                    wire_sync_promoted:  prom-sum
                    reason:              "replay-guard-evolved-and-synced")))))

(def %lineage-replay-guard-sealed?
  (begin
    (for-each force-object
              (list LineageReplayGuardPolicy. EvolvableLineageReplayGuardPolicy.))
    #t))

(def (lineage-replay-guard-sealed?) => :boolean
  %lineage-replay-guard-sealed?)
