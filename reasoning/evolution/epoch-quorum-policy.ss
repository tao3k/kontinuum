;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Domain 15 Epoch Quorum Consensus Policy Prototypes, Typed `json-proto`
;;; Contracts, Canonical Digest Helpers & Declarative Evolution Driver
;;; (`reasoning/evolution/epoch-quorum-policy.ss`).
;;;
;;; Modular companion to `reasoning/evolution/epoch-quorum-consensus.ss`.

(export
  %quorum-genesis-seal
  %non-empty-str?
  %list-has-str?
  %dedup-strings
  %strings->set
  %sort-strings
  %join-strings
  %quorum-epoch-key
  %compute-attestation-digest
  %compute-seal-digest
  EpochQuorumConsensusPolicySpec
  EpochQuorumConsensusPolicy.
  EvolvableEpochQuorumConsensusPolicy.
  QuorumAttestationEntry
  QuorumAttestationDecision
  QuorumEpochSeal
  QuorumSealAuditReport
  QuorumConsensusEvolutionSummary
  evolution-evolve-epoch-quorum-consensus-policy!
  quorum-policy-invariants-valid?
  quorum-threshold-satisfied?
  epoch-quorum-consensus-sealed?)

(import (only-in :clan/poo/object .def .o .@ force-object)
        :std/string/utf8
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/evolution/disagg-cluster)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Helpers & Canonical 128-Bit Quorum Digest Construction
;; ============================================================================

(def %quorum-genesis-seal "quorum-genesis-00000000000000000000000000000000")

(def (%non-empty-str? s) => :boolean
  (and (string? s) (fx> (string-length s) 0)))

(def (%list-has-str? xs target)
  (let lp ((cur xs))
    (cond
     ((null? cur) #f)
     ((string=? (car cur) target) #t)
     (else (lp (cdr cur))))))

(def (%dedup-strings xs)
  (let ((seen (make-hash-table)))
    (let lp ((cur xs) (acc '()))
      (cond
       ((null? cur) (reverse acc))
       ((or (not (%non-empty-str? (car cur)))
            (hash-get seen (car cur)))
        (lp (cdr cur) acc))
       (else
        (hash-put! seen (car cur) #t)
        (lp (cdr cur) (cons (car cur) acc)))))))

(def (%strings->set xs)
  (let ((ht (make-hash-table)))
    (for-each (lambda (s) (hash-put! ht s #t)) xs)
    ht))

(def (%sort-strings xs)
  (list-sort string<? xs))

(def (%join-strings xs sep)
  (string-join xs sep))

(def (%quorum-epoch-key tid ep)
  (string-append tid "|" (number->string ep)))

(def (%compute-attestation-digest tid ep vdid vsubc ckpt-dig prev-dig)
  (disagg-u8vector-digest
    (string->utf8
      (string-append
        "qatt|" tid "|" (number->string ep) "|" vdid "|" vsubc "|"
        ckpt-dig "|" prev-dig))))

(def (%compute-seal-digest sid tid ep prev-seal ckpt-dig qcnt ecnt sorted-dids)
  (disagg-u8vector-digest
    (string->utf8
      (string-append
        "qseal|" sid "|" tid "|" (number->string ep) "|" prev-seal "|"
        ckpt-dig "|" (number->string qcnt) "|" (number->string ecnt) "|"
        (%join-strings sorted-dids ",")))))

;; ============================================================================
;; 2. Domain 15 Declarative POO Prototype & `json-proto` Policy Contract
;; ============================================================================

(def EpochQuorumConsensusPolicySpec
  (Record
    policy_name:                            [String]
    quorum_min_attestors:                   [Integer]
    quorum_threshold_pct:                   [Integer]
    max_epoch_skew:                         [Integer]
    equivocation_ban_penalty:               [Integer]
    seal_window_epochs:                     [Integer]
    ;; Sealed zero-trust, anti-equivocation, sovereignty & custody invariants
    require_mtls_quorum_transport:          [Bool]
    require_ucan_validator_authority:       [Bool]
    require_distinct_attestors:             [Bool]
    forbid_equivocating_validator:          [Bool]
    forbid_sub_quorum_finalization:         [Bool]
    forbid_quarantined_attestor:            [Bool]
    forbid_defederated_foreign_attestation: [Bool]
    forbid_cross_tenant_seal_bleed:         [Bool]
    require_parity_pct:                     [Integer]
    max_phys_mb:                            [Integer]))

(.def (EpochQuorumConsensusPolicy. @ [])
  policy_name:                            "epoch-quorum-pol-base"
  quorum_min_attestors:                   2
  quorum_threshold_pct:                   60
  max_epoch_skew:                         5
  equivocation_ban_penalty:               450
  seal_window_epochs:                     8
  require_mtls_quorum_transport:          #t
  require_ucan_validator_authority:       #t
  require_distinct_attestors:             #t
  forbid_equivocating_validator:          #t
  forbid_sub_quorum_finalization:         #t
  forbid_quarantined_attestor:            #t
  forbid_defederated_foreign_attestation: #t
  forbid_cross_tenant_seal_bleed:         #t
  require_parity_pct:                     100
  max_phys_mb:                            512)

(.def (EvolvableEpochQuorumConsensusPolicy. @ [EpochQuorumConsensusPolicy. Evolvable.])
  evolvable_domain:    "epoch-quorum-consensus-policy"
  evolvable_contract:  EpochQuorumConsensusPolicySpec
  evolvable_name_slot: 'policy_name
  evolvable_genes:
    (list (evolution-int-gene "quorum_min_attestors"     2   5 1.5)
          (evolution-int-gene "quorum_threshold_pct"    60  85 1.12)
          (evolution-int-gene "max_epoch_skew"           1   6 0.7)
          (evolution-int-gene "equivocation_ban_penalty" 400 900 1.2)
          (evolution-int-gene "seal_window_epochs"       2  10 0.75))
  frozen_slots:
    '("require_mtls_quorum_transport"
      "require_ucan_validator_authority"
      "require_distinct_attestors"
      "forbid_equivocating_validator"
      "forbid_sub_quorum_finalization"
      "forbid_quarantined_attestor"
      "forbid_defederated_foreign_attestation"
      "forbid_cross_tenant_seal_bleed"
      "require_parity_pct"
      "max_phys_mb"))

;; ============================================================================
;; 3. Typed `json-proto` Contracts
;; ============================================================================

(def QuorumAttestationEntry
  (Record tenant_id: [String] epoch: [Integer] validator_did: [String]
          validator_subcluster: [String] checkpoint_digest: [String]
          prev_digest: [String] attestation_digest: [String]))

(def QuorumAttestationDecision
  (Record ok: [Bool] tenant_id: [String] epoch: [Integer] validator_did: [String]
          attestations_collected: [Integer] quorum_reached: [Bool]
          equivocation_detected: [Bool] byzantine_contained: [Bool]
          rollback_bytes: [Integer] reason: [String]))

(def QuorumEpochSeal
  (Record ok: [Bool] seal_id: [String] tenant_id: [String] epoch: [Integer]
          checkpoint_digest: [String] prev_seal_digest: [String] seal_digest: [String]
          quorum_count: [Integer] eligible_count: [Integer] quorum_pct: [Integer]
          attestor_dids: [(List String)] rollback_bytes: [Integer] reason: [String]))

(def QuorumSealAuditReport
  (Record ok: [Bool] seal_id: [String] tenant_id: [String] epoch: [Integer]
          seal_verified: [Bool] tamper_detected: [Bool]
          quorum_count: [Integer] quorum_pct: [Integer]
          rollback_bytes: [Integer] reason: [String]))

(def QuorumConsensusEvolutionSummary
  (Record ok: [Bool] quorum_policy_name: [String] quorum_speedup_milli: [Integer]
          sealed_rejects: [Integer] rollback_bytes: [Integer]
          wire_sync_promoted: [Integer] reason: [String]))

;; ============================================================================
;; 4. Policy Invariants & Domain 15 Declarative Evolution Runner
;; ============================================================================

(def (quorum-policy-invariants-valid? pol) => :boolean
  (and pol
       (fixnum? (.@ pol quorum_min_attestors)) (fx>= (.@ pol quorum_min_attestors) 1)
       (fixnum? (.@ pol quorum_threshold_pct)) (fx>= (.@ pol quorum_threshold_pct) 51) (fx<= (.@ pol quorum_threshold_pct) 100)
       (fixnum? (.@ pol max_epoch_skew)) (fx>= (.@ pol max_epoch_skew) 1)
       (fixnum? (.@ pol equivocation_ban_penalty)) (fx>= (.@ pol equivocation_ban_penalty) 1)
       (fixnum? (.@ pol seal_window_epochs)) (fx>= (.@ pol seal_window_epochs) 1)
       (eq? (.@ pol require_mtls_quorum_transport) #t)
       (eq? (.@ pol require_ucan_validator_authority) #t)
       (eq? (.@ pol require_distinct_attestors) #t)
       (eq? (.@ pol forbid_equivocating_validator) #t)
       (eq? (.@ pol forbid_sub_quorum_finalization) #t)
       (eq? (.@ pol forbid_quarantined_attestor) #t)
       (eq? (.@ pol forbid_defederated_foreign_attestation) #t)
       (eq? (.@ pol forbid_cross_tenant_seal_bleed) #t)
       (fx= (.@ pol require_parity_pct) 100)
       (fx<= (.@ pol max_phys_mb) 512)))

(def (quorum-threshold-satisfied? (qcnt : :fixnum) (ecnt : :fixnum)
                                  (min-att : :fixnum) (thresh-pct : :fixnum)) => :boolean
  (and (fx> ecnt 0) (fx>= qcnt 0) (fx<= qcnt ecnt)
       (fx>= min-att 1) (fx>= thresh-pct 51) (fx<= thresh-pct 100)
       (fx>= qcnt min-att)
       (fx>= (fxquotient (fx* qcnt 100) ecnt) thresh-pct)))

(def (evolution-evolve-epoch-quorum-consensus-policy!
       snapshot-path:         (snap-path (runtime-scratch-path "epoch_quorum_consensus_policy.json"))
       equivocations-blocked: (equiv-n 1)
       sub-quorum-blocked:    (subq-n 1)
       seals-finalized:       (fin-n 2)
       tampers-blocked:       (tamp-n 1))
  (let* ((target-min  3)
         (target-pct  (if (fx>= equiv-n 1) 75 67))
         (target-skew (if (fx>= tamp-n 1) 2 3))
         (target-pen  (if (fx>= equiv-n 1) 540 500))
         (target-win  (if (fx>= fin-n 2) 6 5))
         (oracle!
          (lambda (cand)
            (let* ((min-att (.@ cand quorum_min_attestors))
                   (pct     (.@ cand quorum_threshold_pct))
                   (skew    (.@ cand max_epoch_skew))
                   (pen     (.@ cand equivocation_ban_penalty))
                   (win     (.@ cand seal_window_epochs))
                   (inv-ok? (quorum-policy-invariants-valid? cand))
                   (pen-min  (fx* (fxabs (fx- min-att target-min)) 160))
                   (pen-pct  (fx* (fxabs (fx- pct target-pct)) 30))
                   (pen-skew (fx* (fxabs (fx- skew target-skew)) 95))
                   (pen-ban  (fxquotient (fx* (fxabs (fx- pen target-pen)) 4) 5))
                   (pen-win  (fx* (fxabs (fx- win target-win)) 50))
                   (speedup  (fxmax 1050 (fx- 2680 (fx+ pen-min pen-pct pen-skew pen-ban pen-win))))
                   (accept   (fxmax 90 (fxmin 99 (fx- 99 (fxquotient (fx+ pen-min pen-pct) 260)))))
                   (score    (fx+ speedup (fx* accept 4))))
              (.o score_milli:   score
                  speedup_milli: speedup
                  accept_pct:    accept
                  parity_pct:    100
                  drift_ppm:     0
                  peak_phys_mb:  240
                  peak_mtl_mb:   0
                  nan_inf:       0
                  extra_ok:      inv-ok?
                  extra_reason:  (if inv-ok? "ok" "quorum-consensus-invariant-breach"))))))
    (run-evolution-engine!
      EvolvableEpochQuorumConsensusPolicy.
      oracle!
      tag-prefix:    "epoch-quorum-pol"
      snapshot-path: snap-path)))

(def (epoch-quorum-consensus-sealed?) => :boolean
  (and (quorum-policy-invariants-valid? EpochQuorumConsensusPolicy.)
       (quorum-policy-invariants-valid? EvolvableEpochQuorumConsensusPolicy.)
       (quorum-threshold-satisfied? 3 4 2 60)
       (not (quorum-threshold-satisfied? 1 4 2 60))))

(force-object EpochQuorumConsensusPolicy.)
(force-object EvolvableEpochQuorumConsensusPolicy.)
