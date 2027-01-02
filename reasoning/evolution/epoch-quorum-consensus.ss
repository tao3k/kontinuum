;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Runtime.evolution` — Multi-Region Byzantine Epoch
;;; Quorum & Distributed Seal Consensus for Cross-Cluster Lineage Checkpoints
;;; (`reasoning/evolution/epoch-quorum-consensus.ss`).
;;;
;;; Formally verified in
;;; `dev/proofs/lean/BeyondTransformerEdvm/EpochQuorumMonotonicitySessionCacheAndTieringDispatchLaw.lean`:
;;;   - Monotonic historical seal verification: auditing a historical epoch
;;;     (`ep <= last-ep`) with explicit `expected-prev-seal` is strictly
;;;     read-only on `(tenant-last-epoch, tenant-last-seal)`.
;;;   - Parent-chain quorum coherence: validators signing conflicting
;;;     `prev_digest` values never merge into one quorum cohort.
;;;   - Bounded pending attestation maps: finalized epoch entries are pruned
;;;     upon seal finalization, and `max_epoch_skew` is enforced on finalization.
;;;   - Policy prototypes, `json-proto` contracts, digest helpers, and Domain 15
;;;     evolution live in `reasoning/evolution/epoch-quorum-policy.ss` (re-exported
;;;     verbatim; `%epoch-quorum-coordinator` struct remains strictly in-place).

(export (import: "./epoch-quorum-policy.ss")
        make-epoch-quorum-coordinator
        epoch-quorum-coordinator?
        quorum-coordinator-policy
        quorum-coordinator-set-policy!
        quorum-register-tenant-validators!
        quorum-submit-attestation!
        quorum-finalize-epoch-seal!
        quorum-verify-epoch-seal!
        quorum-tenant-last-seal-digest
        quorum-tenant-last-epoch
        quorum-attestations-accepted
        quorum-seals-finalized
        quorum-seals-verified
        quorum-equivocations-contained
        quorum-sub-quorum-drops
        quorum-skew-drops
        quorum-duplicate-drops
        quorum-quarantine-drops
        quorum-cross-tenant-drops
        quorum-defederated-drops
        quorum-tamper-drops
        quorum-consensus-evolve-from-telemetry!)

(import :std/sync/atomic
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/evolution/transport-interface
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        "./epoch-quorum-policy.ss")

(declare (block) (standard-bindings) (extended-bindings))

(def (%host-did host)
  (EnsembleWireTransport-did (cast EnsembleWireTransport host)))

(def (%host-disconnect-peer! host peer-did)
  (EnsembleWireTransport-disconnect-peer! (cast EnsembleWireTransport host) peer-did))

;; ============================================================================
;; 1. Unified Multi-Region Byzantine Epoch Quorum Coordinator
;; ============================================================================

(defstruct %epoch-quorum-coordinator
  (mu host overlay ledger wire-node local-subcluster policy-box
   tenant-validators tenant-validator-sets tenant-last-epoch tenant-last-seal
   pending-attestations finalized-seals equivocators
   attestations-acc-box seals-finalized-box seals-verified-box
   equivocations-box sub-quorum-drops-box skew-drops-box
   duplicate-drops-box quarantine-drops-box cross-tenant-drops-box
   defederated-drops-box tamper-drops-box)
  transparent: #t
  final: #t)

(def (epoch-quorum-coordinator? x) (%epoch-quorum-coordinator? x))

(def (make-epoch-quorum-coordinator host overlay ledger wire-node
                                    local-subcluster: (subc "cluster-alpha")
                                    policy: (pol EvolvableEpochQuorumConsensusPolicy.))
  (unless (quorum-policy-invariants-valid? pol)
    (error "make-epoch-quorum-coordinator: invalid quorum policy invariants"))
  (make-%epoch-quorum-coordinator
    (make-completion-fifo-gate 'epoch-quorum-coordinator) host overlay ledger wire-node subc (make-atomic-box pol)
    (make-hash-table) (make-hash-table) (make-hash-table) (make-hash-table)
    (make-hash-table) (make-hash-table) (make-hash-table)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def (quorum-coordinator-policy c)
  (atomic-box-ref (%epoch-quorum-coordinator-policy-box c) (memory-order acquire)))

(def (quorum-coordinator-set-policy! c pol)
  (unless (quorum-policy-invariants-valid? pol)
    (error "quorum-coordinator-set-policy!: policy violates sealed quorum invariants"))
  (with-completion-fifo-gate (%epoch-quorum-coordinator-mu c)
    (atomic-box-set! (%epoch-quorum-coordinator-policy-box c) pol (memory-order release))))

(def (quorum-attestations-accepted c)  (atomic-fxbox-ref (%epoch-quorum-coordinator-attestations-acc-box c) (memory-order acquire)))
(def (quorum-seals-finalized c)        (atomic-fxbox-ref (%epoch-quorum-coordinator-seals-finalized-box c) (memory-order acquire)))
(def (quorum-seals-verified c)         (atomic-fxbox-ref (%epoch-quorum-coordinator-seals-verified-box c) (memory-order acquire)))
(def (quorum-equivocations-contained c)(atomic-fxbox-ref (%epoch-quorum-coordinator-equivocations-box c) (memory-order acquire)))
(def (quorum-sub-quorum-drops c)       (atomic-fxbox-ref (%epoch-quorum-coordinator-sub-quorum-drops-box c) (memory-order acquire)))
(def (quorum-skew-drops c)             (atomic-fxbox-ref (%epoch-quorum-coordinator-skew-drops-box c) (memory-order acquire)))
(def (quorum-duplicate-drops c)        (atomic-fxbox-ref (%epoch-quorum-coordinator-duplicate-drops-box c) (memory-order acquire)))
(def (quorum-quarantine-drops c)       (atomic-fxbox-ref (%epoch-quorum-coordinator-quarantine-drops-box c) (memory-order acquire)))
(def (quorum-cross-tenant-drops c)     (atomic-fxbox-ref (%epoch-quorum-coordinator-cross-tenant-drops-box c) (memory-order acquire)))
(def (quorum-defederated-drops c)      (atomic-fxbox-ref (%epoch-quorum-coordinator-defederated-drops-box c) (memory-order acquire)))
(def (quorum-tamper-drops c)           (atomic-fxbox-ref (%epoch-quorum-coordinator-tamper-drops-box c) (memory-order acquire)))

(def (quorum-tenant-last-seal-digest c tid)
  (with-completion-fifo-gate (%epoch-quorum-coordinator-mu c)
    (or (hash-get (%epoch-quorum-coordinator-tenant-last-seal c) tid)
        %quorum-genesis-seal)))

(def (quorum-tenant-last-epoch c tid)
  (with-completion-fifo-gate (%epoch-quorum-coordinator-mu c)
    (or (hash-get (%epoch-quorum-coordinator-tenant-last-epoch c) tid) 0)))

(def (quorum-register-tenant-validators! c tid validator-dids)
  (if (not (%non-empty-str? tid))
    0
    (let* ((clean (%dedup-strings validator-dids))
           (vset  (%strings->set clean)))
      (with-completion-fifo-gate (%epoch-quorum-coordinator-mu c)
        (hash-put! (%epoch-quorum-coordinator-tenant-validators c) tid clean)
        (hash-put! (%epoch-quorum-coordinator-tenant-validator-sets c) tid vset)
        (unless (hash-get (%epoch-quorum-coordinator-tenant-last-epoch c) tid)
          (hash-put! (%epoch-quorum-coordinator-tenant-last-epoch c) tid 0))
        (unless (hash-get (%epoch-quorum-coordinator-tenant-last-seal c) tid)
          (hash-put! (%epoch-quorum-coordinator-tenant-last-seal c) tid %quorum-genesis-seal))
        (length clean)))))

(def (%inc-box! b) (atomic-fxbox-fetch-add! b 1 (memory-order relaxed)))

(def (%validator-compromised? c vdid)
  (let ((ledger (%epoch-quorum-coordinator-ledger c))
        (wn     (%epoch-quorum-coordinator-wire-node c)))
    (or (and (hash-get (%epoch-quorum-coordinator-equivocators c) vdid) #t)
        (and ledger (not (gossip-peer-admitted? ledger vdid)))
        (and wn (ensemble-wire-did-revoked? wn vdid)))))

(def (%contain-equivocating-validator! c vdid vsubc pol)
  (let ((ledger (%epoch-quorum-coordinator-ledger c))
        (wn     (%epoch-quorum-coordinator-wire-node c))
        (host   (%epoch-quorum-coordinator-host c))
        (pen    (max 500 (.@ pol equivocation_ban_penalty))))
    (hash-put! (%epoch-quorum-coordinator-equivocators c) vdid #t)
    (when ledger
      (gossip-ledger-apply-penalty! ledger vdid vsubc (- pen)))
    (when wn
      (ensemble-wire-revoke-did! wn vdid reason: "byzantine-epoch-equivocation"))
    (when (and host (not (string=? vdid (%host-did host))))
      (%host-disconnect-peer! host vdid))
    #t))

;; Count distinct authorized, non-compromised validators agreeing on BOTH
;; `checkpoint_digest = ckpt-dig` AND `prev_digest = expected-prev` (never
;; merging conflicting parent-chain histories into one quorum).
(def (%count-valid-matching-attestors c entries ckpt-dig auth-set expected-prev)
  (let ((seen-tbl (make-hash-table)))
    (let lp ((xs entries) (seen '()))
      (if (null? xs)
        seen
        (let* ((e    (car xs))
               (vdid (.@ e validator_did)))
          (if (and (string=? (.@ e checkpoint_digest) ckpt-dig)
                   (string=? (.@ e prev_digest) expected-prev)
                   (hash-get auth-set vdid)
                   (not (%validator-compromised? c vdid))
                   (not (hash-get seen-tbl vdid)))
            (begin
              (hash-put! seen-tbl vdid #t)
              (lp (cdr xs) (cons vdid seen)))
            (lp (cdr xs) seen)))))))

;; Select the largest uniform-`prev_digest` validator cohort among pending
;; entries matching `ckpt-dig` (deterministic tie-break by lexicographic
;; `prev_digest`), ensuring two conflicting parent chains never sum together.
(def (%best-uniform-parent-attestors c entries ckpt-dig auth-set)
  (let ((parent-cohorts (make-hash-table)))
    (for-each
      (lambda (e)
        (when (string=? (.@ e checkpoint_digest) ckpt-dig)
          (let ((pdig (.@ e prev_digest)))
            (unless (hash-get parent-cohorts pdig)
              (hash-put! parent-cohorts pdig
                (%count-valid-matching-attestors c entries ckpt-dig auth-set pdig))))))
      entries)
    (let ((best-dids '()) (best-len 0) (best-prev #f))
      (hash-for-each
        (lambda (pdig dids)
          (let ((len (length dids)))
            (when (or (fx> len best-len)
                      (and (fx= len best-len) (fx> len 0)
                           (or (not best-prev) (string<? pdig best-prev))))
              (set! best-len len)
              (set! best-dids dids)
              (set! best-prev pdig))))
        parent-cohorts)
      best-dids)))

(def (%purge-validator-entries entries vdid)
  (let lp ((xs entries) (acc '()))
    (cond
     ((null? xs) (reverse acc))
     ((string=? (.@ (car xs) validator_did) vdid) (lp (cdr xs) acc))
     (else (lp (cdr xs) (cons (car xs) acc))))))

;; ============================================================================
;; 2. Byzantine Epoch Attestation Gate & Equivocation Containment
;; ============================================================================

(def (quorum-submit-attestation! c tid ep vdid vsubc ckpt-dig prev-dig)
  (with-completion-fifo-gate (%epoch-quorum-coordinator-mu c)
    (let ((tag (make-prompt-token 'quorum-attestation)))
        (call-with-control-prompt tag
          (lambda ()
            (let ((reject!
                   (lambda (ctr-box cnt equiv? byz? why)
                     (when ctr-box (%inc-box! ctr-box))
                     (abort-to-control-prompt tag
                       (validate QuorumAttestationDecision
                                 (.o ok:                     #f
                                     tenant_id:              (if (string? tid) tid "")
                                     epoch:                  (if (integer? ep) ep 0)
                                     validator_did:          (if (string? vdid) vdid "")
                                     attestations_collected: cnt
                                     quorum_reached:         #f
                                     equivocation_detected:  equiv?
                                     byzantine_contained:    byz?
                                     rollback_bytes:         0
                                     reason:                 why))))))
              (let* ((pol   (atomic-box-ref (%epoch-quorum-coordinator-policy-box c) (memory-order acquire)))
                     (ov    (%epoch-quorum-coordinator-overlay c))
                     (lsubc (%epoch-quorum-coordinator-local-subcluster c)))
                ;; Gate 1: Input validity
                (unless (and (%non-empty-str? tid)
                             (%non-empty-str? vdid)
                             (%non-empty-str? vsubc)
                             (%non-empty-str? ckpt-dig)
                             (%non-empty-str? prev-dig)
                             (integer? ep) (>= ep 1))
                  (reject! #f 0 #f #f "invalid-attestation-arguments"))

                ;; Gate 2: Quarantined / Revoked / Previously Equivocating Validator
                (when (and (or (.@ pol forbid_quarantined_attestor)
                               (.@ pol require_ucan_validator_authority))
                           (%validator-compromised? c vdid))
                  (reject! (%epoch-quorum-coordinator-quarantine-drops-box c)
                           0 #f #f "validator-quarantined-or-revoked"))

                ;; Gate 3: Cross-Tenant Validator Authority Check (O(1) hash lookup)
                (let ((authorized (hash-get (%epoch-quorum-coordinator-tenant-validators c) tid))
                      (auth-set   (hash-get (%epoch-quorum-coordinator-tenant-validator-sets c) tid)))
                  (when (and (.@ pol forbid_cross_tenant_seal_bleed)
                             (or (not auth-set)
                                 (not (hash-get auth-set vdid))))
                    (reject! (%epoch-quorum-coordinator-cross-tenant-drops-box c)
                             0 #f #f "cross-tenant-unauthorized-validator"))

                  ;; Gate 4: Sovereignty & Explicit Bridge Check for Foreign Validators
                  (when (and (.@ pol forbid_defederated_foreign_attestation)
                             (not (string=? vsubc lsubc))
                             ov)
                    (let ((ov-st (ensemble-overlay-status ov)))
                      (when (string=? (.@ ov-st lifecycle_state) "defederated-sovereign")
                        (reject! (%epoch-quorum-coordinator-defederated-drops-box c)
                                 0 #f #f "defederated-sovereign-foreign-attestation"))
                      (when (not (%list-has-str? (.@ ov-st bridged_clusters) vsubc))
                        (reject! (%epoch-quorum-coordinator-defederated-drops-box c)
                                 0 #f #f "unbridged-foreign-subcluster-attestation"))))

                  ;; Gate 5: Epoch Skew & Monotonic Finalization Window
                  (let ((last-ep (or (hash-get (%epoch-quorum-coordinator-tenant-last-epoch c) tid) 0)))
                    (when (and (> last-ep 0) (<= ep last-ep))
                      (reject! (%epoch-quorum-coordinator-skew-drops-box c)
                               0 #f #f "stale-already-finalized-epoch"))
                    (when (> (- ep last-ep) (.@ pol max_epoch_skew))
                      (reject! (%epoch-quorum-coordinator-skew-drops-box c)
                               0 #f #f "epoch-skew-exceeds-policy")))

                  ;; Gate 6: Duplicate Vote vs. Byzantine Equivocation (`double-vote`)
                  (let* ((ekey    (%quorum-epoch-key tid ep))
                         (cur-lst (or (hash-get (%epoch-quorum-coordinator-pending-attestations c) ekey) '()))
                         (prior   (let lp ((xs cur-lst))
                                    (cond
                                     ((null? xs) #f)
                                     ((string=? (.@ (car xs) validator_did) vdid) (car xs))
                                     (else (lp (cdr xs)))))))
                    (when prior
                      (if (and (string=? (.@ prior checkpoint_digest) ckpt-dig)
                               (string=? (.@ prior prev_digest) prev-dig))
                        (let ((cnt (length (%count-valid-matching-attestors c cur-lst ckpt-dig auth-set prev-dig))))
                          (reject! (%epoch-quorum-coordinator-duplicate-drops-box c)
                                   cnt #f #f "duplicate-attestation-ignored"))
                        (begin
                          ;; Conflicting digest for same (tenant, epoch) -> Byzantine equivocation!
                          (let ((purged (%purge-validator-entries cur-lst vdid)))
                            (hash-put! (%epoch-quorum-coordinator-pending-attestations c) ekey purged))
                          (%contain-equivocating-validator! c vdid vsubc pol)
                          (reject! (%epoch-quorum-coordinator-equivocations-box c)
                                   0 #t #t "byzantine-equivocation-contained"))))

                    ;; Admit cryptographically bound attestation entry (O(1) prepend)
                    (let* ((adig  (%compute-attestation-digest tid ep vdid vsubc ckpt-dig prev-dig))
                           (entry (validate QuorumAttestationEntry
                                            (.o tenant_id:            tid
                                                epoch:                ep
                                                validator_did:        vdid
                                                validator_subcluster: vsubc
                                                checkpoint_digest:    ckpt-dig
                                                prev_digest:          prev-dig
                                                attestation_digest:   adig)))
                           (next-lst (cons entry cur-lst))
                           (valid    (%count-valid-matching-attestors c next-lst ckpt-dig auth-set prev-dig))
                           (cnt      (length valid))
                           (elig     (fxmax 1 (length authorized)))
                           (q-ok?    (quorum-threshold-satisfied?
                                       cnt elig
                                       (.@ pol quorum_min_attestors)
                                       (.@ pol quorum_threshold_pct))))
                      (hash-put! (%epoch-quorum-coordinator-pending-attestations c) ekey next-lst)
                      (%inc-box! (%epoch-quorum-coordinator-attestations-acc-box c))
                      (validate QuorumAttestationDecision
                                (.o ok:                     #t
                                    tenant_id:              tid
                                    epoch:                  ep
                                    validator_did:          vdid
                                    attestations_collected: cnt
                                    quorum_reached:         q-ok?
                                    equivocation_detected:  #f
                                    byzantine_contained:    #f
                                    rollback_bytes:         0
                                    reason:                 (if q-ok?
                                                              "attestation-admitted-quorum-ready"
                                                              "attestation-admitted-awaiting-quorum")))))))))
          (lambda (aborted) aborted)))))

;; ============================================================================
;; 3. Quorum Epoch Seal Finalization & Independent Cold/Standby Verification
;; ============================================================================

(def (quorum-finalize-epoch-seal! c tid ep ckpt-dig
                                  seal-id: (sid #f))
  (with-completion-fifo-gate (%epoch-quorum-coordinator-mu c)
    (let ((tag (make-prompt-token 'quorum-finalize)))
        (call-with-control-prompt tag
          (lambda ()
            (let ((fail!
                   (lambda (ctr-box qcnt ecnt qpct why)
                     (when ctr-box (%inc-box! ctr-box))
                     (abort-to-control-prompt tag
                       (validate QuorumEpochSeal
                                 (.o ok:                #f
                                     seal_id:           (or sid "")
                                     tenant_id:         (if (string? tid) tid "")
                                     epoch:             (if (integer? ep) ep 0)
                                     checkpoint_digest: (if (string? ckpt-dig) ckpt-dig "")
                                     prev_seal_digest:  ""
                                     seal_digest:       ""
                                     quorum_count:      qcnt
                                     eligible_count:    ecnt
                                     quorum_pct:        qpct
                                     attestor_dids:     '()
                                     rollback_bytes:    0
                                     reason:            why))))))
              (let* ((pol        (atomic-box-ref (%epoch-quorum-coordinator-policy-box c) (memory-order acquire)))
                     (authorized (hash-get (%epoch-quorum-coordinator-tenant-validators c) tid))
                     (auth-set   (hash-get (%epoch-quorum-coordinator-tenant-validator-sets c) tid)))
                (unless (and (%non-empty-str? tid) (%non-empty-str? ckpt-dig)
                             (integer? ep) (>= ep 1) authorized auth-set (> (length authorized) 0))
                  (fail! (%epoch-quorum-coordinator-cross-tenant-drops-box c)
                         0 0 0 "unregistered-tenant-or-invalid-seal-request"))
                (let* ((last-ep (or (hash-get (%epoch-quorum-coordinator-tenant-last-epoch c) tid) 0))
                       (ecnt    (length authorized)))
                  (when (and (> last-ep 0) (<= ep last-ep))
                    (fail! (%epoch-quorum-coordinator-skew-drops-box c)
                           0 ecnt 0 "epoch-already-finalized"))
                  (when (> (- ep last-ep) (.@ pol max_epoch_skew))
                    (fail! (%epoch-quorum-coordinator-skew-drops-box c)
                           0 ecnt 0 "epoch-skew-exceeds-policy"))
                  (let* ((ekey   (%quorum-epoch-key tid ep))
                         (cur    (or (hash-get (%epoch-quorum-coordinator-pending-attestations c) ekey) '()))
                         (valid  (%sort-strings (%best-uniform-parent-attestors c cur ckpt-dig auth-set)))
                         (qcnt   (length valid))
                         (qpct   (fxquotient (fx* qcnt 100) ecnt)))
                    (when (and (.@ pol forbid_sub_quorum_finalization)
                               (not (quorum-threshold-satisfied?
                                      qcnt ecnt
                                      (.@ pol quorum_min_attestors)
                                      (.@ pol quorum_threshold_pct))))
                      (fail! (%epoch-quorum-coordinator-sub-quorum-drops-box c)
                             qcnt ecnt qpct "sub-quorum-threshold-not-met"))
                    (let* ((prev-s  (or (hash-get (%epoch-quorum-coordinator-tenant-last-seal c) tid)
                                        %quorum-genesis-seal))
                           (use-id  (or sid (string-append "qseal-" tid "-e" (number->string ep))))
                           (sdig    (%compute-seal-digest use-id tid ep prev-s ckpt-dig qcnt ecnt valid))
                           (seal    (validate QuorumEpochSeal
                                              (.o ok:                #t
                                                  seal_id:           use-id
                                                  tenant_id:         tid
                                                  epoch:             ep
                                                  checkpoint_digest: ckpt-dig
                                                  prev_seal_digest:  prev-s
                                                  seal_digest:       sdig
                                                  quorum_count:      qcnt
                                                  eligible_count:    ecnt
                                                  quorum_pct:        qpct
                                                  attestor_dids:     valid
                                                  rollback_bytes:    0
                                                  reason:            "quorum-epoch-seal-finalized"))))
                      (hash-put! (%epoch-quorum-coordinator-tenant-last-epoch c) tid ep)
                      (hash-put! (%epoch-quorum-coordinator-tenant-last-seal c) tid sdig)
                      (hash-put! (%epoch-quorum-coordinator-finalized-seals c) ekey seal)
                      (hash-remove! (%epoch-quorum-coordinator-pending-attestations c) ekey)
                      (%inc-box! (%epoch-quorum-coordinator-seals-finalized-box c))
                      seal))))))
          (lambda (aborted) aborted)))))

(def (quorum-verify-epoch-seal! c seal expected-tid
                                expected-prev-seal: (exp-prev #f))
  (with-completion-fifo-gate (%epoch-quorum-coordinator-mu c)
    (let ((tag (make-prompt-token 'quorum-verify)))
        (call-with-control-prompt tag
          (lambda ()
            (let* ((sid  (if seal (.@ seal seal_id) ""))
                   (stid (if seal (.@ seal tenant_id) ""))
                   (ep   (if seal (.@ seal epoch) 0))
                   (fail!
                    (lambda (ctr-box tamp? qcnt qpct why)
                      (when ctr-box (%inc-box! ctr-box))
                      (abort-to-control-prompt tag
                        (validate QuorumSealAuditReport
                                  (.o ok:              #f
                                      seal_id:         sid
                                      tenant_id:       expected-tid
                                      epoch:           ep
                                      seal_verified:   #f
                                      tamper_detected: tamp?
                                      quorum_count:    qcnt
                                      quorum_pct:      qpct
                                      rollback_bytes:  0
                                      reason:          why))))))
              (let* ((pol        (atomic-box-ref (%epoch-quorum-coordinator-policy-box c) (memory-order acquire)))
                     (authorized (hash-get (%epoch-quorum-coordinator-tenant-validators c) expected-tid))
                     (auth-set   (hash-get (%epoch-quorum-coordinator-tenant-validator-sets c) expected-tid)))
                (unless (and seal (.@ seal ok) (integer? ep) (>= ep 1))
                  (fail! (%epoch-quorum-coordinator-tamper-drops-box c) #t 0 0 "invalid-unfinalized-seal"))
                (when (and (.@ pol forbid_cross_tenant_seal_bleed)
                           (not (string=? stid expected-tid)))
                  (fail! (%epoch-quorum-coordinator-cross-tenant-drops-box c) #f 0 0 "seal-cross-tenant-mismatch"))
                (unless (and authorized auth-set (> (length authorized) 0))
                  (fail! (%epoch-quorum-coordinator-cross-tenant-drops-box c) #f 0 0 "unregistered-verifier-tenant"))
                (let* ((last-ep    (or (hash-get (%epoch-quorum-coordinator-tenant-last-epoch c) expected-tid) 0))
                       (local-prev (or exp-prev
                                       (hash-get (%epoch-quorum-coordinator-tenant-last-seal c) expected-tid)
                                       %quorum-genesis-seal))
                       (sprev      (.@ seal prev_seal_digest))
                       (dids       (.@ seal attestor_dids))
                       (deduped    (%dedup-strings dids))
                       (sorted     (%sort-strings deduped))
                       (ecnt       (length authorized)))
                  (when (and (not exp-prev) (> last-ep 0) (<= ep last-ep))
                    (fail! (%epoch-quorum-coordinator-skew-drops-box c) #t 0 0 "stale-seal-epoch-replay"))
                  (when (not (string=? sprev local-prev))
                    (fail! (%epoch-quorum-coordinator-tamper-drops-box c) #t 0 0 "seal-prev-digest-chain-mismatch"))
                  (when (and (.@ pol require_distinct_attestors)
                             (not (= (length dids) (length deduped))))
                    (fail! (%epoch-quorum-coordinator-tamper-drops-box c) #t (length deduped) 0 "duplicate-attestor-in-seal"))
                  (for-each
                    (lambda (vdid)
                      (when (not (hash-get auth-set vdid))
                        (fail! (%epoch-quorum-coordinator-cross-tenant-drops-box c)
                               #t 0 0 "unauthorized-attestor-in-seal"))
                      (when (and (.@ pol forbid_quarantined_attestor)
                                 (%validator-compromised? c vdid))
                        (fail! (%epoch-quorum-coordinator-quarantine-drops-box c)
                               #t 0 0 "compromised-attestor-in-seal")))
                    sorted)
                  (let* ((qcnt   (length sorted))
                         (qpct   (fxquotient (fx* qcnt 100) ecnt))
                         (calc-d (%compute-seal-digest
                                   sid stid ep sprev (.@ seal checkpoint_digest) qcnt ecnt sorted)))
                    (when (or (not (quorum-threshold-satisfied?
                                     qcnt ecnt
                                     (.@ pol quorum_min_attestors)
                                     (.@ pol quorum_threshold_pct)))
                              (not (= qcnt (.@ seal quorum_count)))
                              (not (= ecnt (.@ seal eligible_count)))
                              (not (= qpct (.@ seal quorum_pct))))
                      (fail! (%epoch-quorum-coordinator-tamper-drops-box c)
                             #t qcnt qpct "seal-quorum-count-or-threshold-tamper"))
                    (when (not (string=? calc-d (.@ seal seal_digest)))
                      (fail! (%epoch-quorum-coordinator-tamper-drops-box c)
                             #t qcnt qpct "seal-digest-tamper-detected"))
                    ;; Monotonic finality preservation: historical audits (`ep <= last-ep`)
                    ;; verify read-only and NEVER regress `(tenant-last-epoch, tenant-last-seal)`.
                    (when (> ep last-ep)
                      (hash-put! (%epoch-quorum-coordinator-tenant-last-epoch c) expected-tid ep)
                      (hash-put! (%epoch-quorum-coordinator-tenant-last-seal c) expected-tid calc-d))
                    (hash-put! (%epoch-quorum-coordinator-finalized-seals c)
                               (%quorum-epoch-key expected-tid ep) seal)
                    (%inc-box! (%epoch-quorum-coordinator-seals-verified-box c))
                    (validate QuorumSealAuditReport
                              (.o ok:              #t
                                  seal_id:         sid
                                  tenant_id:       expected-tid
                                  epoch:           ep
                                  seal_verified:   #t
                                  tamper_detected: #f
                                  quorum_count:    qcnt
                                  quorum_pct:      qpct
                                  rollback_bytes:  0
                                  reason:          "quorum-epoch-seal-verified")))))))
          (lambda (aborted) aborted)))))

;; ============================================================================
;; 4. Closed-Loop Domain 15 Telemetry Evolution + Live mTLS Wire Sync
;; ============================================================================

(def (quorum-consensus-evolve-from-telemetry! c quorum-registry
                                              target-id:       (tid "epoch-quorum-consensus-default")
                                              snapshot-path:   (snap-path (runtime-scratch-path "epoch_quorum_consensus_live.json"))
                                              sync-wire-nodes: (sync-nodes '()))
  (let-values (((qsum qchamp _qhist)
                (evolution-evolve-epoch-quorum-consensus-policy!
                  snapshot-path:         snap-path
                  equivocations-blocked: (quorum-equivocations-contained c)
                  sub-quorum-blocked:    (quorum-sub-quorum-drops c)
                  seals-finalized:       (quorum-seals-finalized c)
                  tampers-blocked:       (quorum-tamper-drops c))))
    (quorum-coordinator-set-policy! c qchamp)
    (lineage-registry-record-promotion!
      quorum-registry tid qchamp
      speedup-milli: (.@ qsum champion_speedup_milli)
      accept-pct:    (.@ qsum champion_accept_pct)
      parity-pct:    100
      drift-ppm:     0
      origin:        "epoch-quorum-evolve")
    (let* ((src-did  (%host-did (%epoch-quorum-coordinator-host c)))
           (src-subc (%epoch-quorum-coordinator-local-subcluster c))
           (prom-sum
            (let lp ((peers sync-nodes) (tot 0))
              (if (null? peers)
                tot
                (let* ((peer-wn (car peers))
                       (srep    (ensemble-wire-sync-peer! peer-wn src-did src-subc)))
                  (lp (cdr peers) (+ tot (.@ srep envelopes_promoted))))))))
      (validate QuorumConsensusEvolutionSummary
                (.o ok:                   #t
                    quorum_policy_name:   (.@ qchamp policy_name)
                    quorum_speedup_milli: (.@ qsum champion_speedup_milli)
                    sealed_rejects:       (.@ qsum sealed_slot_rejects)
                    rollback_bytes:       (.@ qsum rollback_bytes)
                    wire_sync_promoted:   prom-sum
                    reason:               "quorum-consensus-evolved-and-synced")))))
