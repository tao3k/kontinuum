;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 5-Host Encrypted mTLS 1.3 Verification Suite (RT-12 / Wave-22):
;;;   Multi-Region Byzantine Epoch Quorum & Distributed Seal Consensus for
;;;   Cross-Cluster Lineage Checkpoints (`runtime/evolution/epoch-quorum-consensus.ss`,
;;;   Domain 15).
;;;
;;; Verifies end-to-end across 5 live loopback mTLS 1.3 hosts:
;;;   Host P (Epoch Quorum Coordinator + Lineage Guard, cluster-alpha)
;;;   Host A (Healthy Validator, tenant-alpha & tenant-beta, cluster-alpha)
;;;   Host B (Standby Sync Host + Independent Seal Verifier, cluster-alpha)
;;;   Host C (Bridged Foreign Validator, tenant-beta, cluster-beta)
;;;   Host M (Equivocating Byzantine Validator, cluster-alpha)

(import (only-in :clan/poo/object .o .@)
        :std/net/address
        :std/string/utf8
        :std/time/time
        :std/ensemble/keystore/interface
        :std/ensemble/keystore/memory
        :std/ensemble/ucan/interface
        :std/ensemble/ucan/context
        :std/ensemble/ucan/ext
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring
        :tao3k/kontinuum/reasoning/evolution/ensemble-wire
        :tao3k/kontinuum/reasoning/evolution/lineage-replay-guard
        :tao3k/kontinuum/reasoning/evolution/epoch-quorum-consensus
        :std/sync/atomic)

(def (must ok msg . extra)
  (unless ok (error (string-append "EPOCH-QUORUM ASSERT FAILED: " msg) extra)))

(def %pass (string->utf8 "kontinuum-epoch-quorum-w22-pass"))

(def (%mk-hash pairs)
  (let ((h (make-hash-table)))
    (for-each (lambda (p) (hash-put! h (car p) (cdr p))) pairs)
    h))

(def (make-mtls-host root-cap root-did expire)
  (let* ((ks  (make-memory-keystore %pass))
         (did (Keystore-generate-key! ks))
         (cap (open-capability-context ":memory:" ks)))
    (CapabilityContext-add-root! cap root-did)
    (CapabilityContext-add-output-anchor!
      cap (CapabilityContext-grant! root-cap DELEGATE root-did did "/" expire))
    (values ks cap did (open-ensemble-actor-host did cap))))

(def (make-quorum-wire-oracle)
  (let ((calls (make-atomic-box 0)))
    (values
      (lambda (_tid cand)
        (atomic-box-set! calls (+ (atomic-box-ref calls) 1))
        (let* ((ok? (and (.@ cand require_mtls_quorum_transport)
                         (.@ cand require_ucan_validator_authority)
                         (.@ cand require_distinct_attestors)
                         (.@ cand forbid_equivocating_validator)
                         (.@ cand forbid_sub_quorum_finalization)
                         (.@ cand forbid_quarantined_attestor)
                         (.@ cand forbid_defederated_foreign_attestation)
                         (.@ cand forbid_cross_tenant_seal_bleed)
                         (= (.@ cand require_parity_pct) 100)
                         (<= (.@ cand max_phys_mb) 512)))
               (spd (+ 1850
                       (* (.@ cand quorum_min_attestors) 90)
                       (* (.@ cand quorum_threshold_pct) 3)
                       (* (- 7 (.@ cand max_epoch_skew)) 60)
                       (quotient (.@ cand equivocation_ban_penalty) 4))))
          (.o score_milli:   (+ spd 388)
              speedup_milli: spd
              accept_pct:    97
              parity_pct:    100
              drift_ppm:     0
              peak_phys_mb:  240
              peak_mtl_mb:   0
              nan_inf:       0
              extra_ok:      ok?
              extra_reason:  (if ok? "ok" "epoch-quorum-wire-oracle-breach"))))
      calls)))

(def (run-epoch-quorum-consensus-suite!)
  ;; --------------------------------------------------------------------------
  ;; 1. Domain 15 (`EvolvableEpochQuorumConsensusPolicy.`) Evolution + Seal
  ;; --------------------------------------------------------------------------
  (let-values (((qsum qchamp _qhist)
                (evolution-evolve-epoch-quorum-consensus-policy!
                  snapshot-path:         "/tmp/w22_epoch_quorum_step1.json"
                  equivocations-blocked: 1
                  sub-quorum-blocked:    1
                  seals-finalized:       2
                  tampers-blocked:       1)))
    (must (>= (.@ qsum generations_run) 2) "d15 evolved >= 2 gens")
    (must (>= (.@ qsum sealed_slot_rejects) 1) "d15 sealed reject proven")
    (must (= (.@ qsum rollback_bytes) 0) "d15 0-byte SRFI-226 rollback")
    (must (not (string=? (.@ qchamp policy_name) "epoch-quorum-pol-base"))
          "Domain 15 champion improved over base")
    (must (= (.@ qchamp quorum_min_attestors) 3) "d15 evolved min_att=3")
    (must (and (>= (.@ qchamp quorum_threshold_pct) 67)
               (<= (.@ qchamp quorum_threshold_pct) 75))
          "d15 evolved threshold in [67,75]")
    (must (and (>= (.@ qchamp max_epoch_skew) 1)
               (<= (.@ qchamp max_epoch_skew) 4))
          "d15 evolved max_skew in [1,4]")
    (must (>= (.@ qchamp equivocation_ban_penalty) 500)
          "d15 evolved ban penalty >= 500")
    (for-each
      (lambda (slot-pair)
        (let-values (((ok? _c _r sealed?)
                      (evolution-derive-checked-child
                        qchamp (%mk-hash (list slot-pair)))))
          (must (and (not ok?) sealed?)
                (string-append "sealed slot rejected: " (car slot-pair)))))
      '(("require_mtls_quorum_transport" . #f)
        ("require_ucan_validator_authority" . #f)
        ("require_distinct_attestors" . #f)
        ("forbid_equivocating_validator" . #f)
        ("forbid_sub_quorum_finalization" . #f)
        ("forbid_quarantined_attestor" . #f)
        ("forbid_defederated_foreign_attestation" . #f)
        ("forbid_cross_tenant_seal_bleed" . #f)
        ("require_parity_pct" . 95)
        ("max_phys_mb" . 1024)))

    ;; ------------------------------------------------------------------------
    ;; 2. Spin Up 5 Real Loopback mTLS 1.3 Hosts (P, A, B, C, M)
    ;; ------------------------------------------------------------------------
    (let* ((rks  (make-memory-keystore %pass))
           (rdid (Keystore-generate-key! rks))
           (rcap (open-capability-context ":memory:" rks))
           (exp  (+ (inexact->exact (floor (time->seconds (current-time)))) 3600)))
      (let-values (((_ksp _cp didp hostp) (make-mtls-host rcap rdid exp))
                   ((_ksa _ca dida hosta) (make-mtls-host rcap rdid exp))
                   ((_ksb _cb didb hostb) (make-mtls-host rcap rdid exp))
                   ((_ksc _cc didc hostc) (make-mtls-host rcap rdid exp))
                   ((_ksm _cm didm hostm) (make-mtls-host rcap rdid exp)))
        (let-values (((eval-p _cp2) (make-quorum-wire-oracle))
                     ((eval-b _cb2) (make-quorum-wire-oracle)))
          (let* ((tid     "epoch-quorum-consensus-default")
                 (reg-p   (make-lineage-registry
                            "w22-reg-p" EpochQuorumConsensusPolicySpec
                            (list (cons tid EvolvableEpochQuorumConsensusPolicy.))
                            manifest-path: "/tmp/w22_reg_p.json"))
                 (reg-b   (make-lineage-registry
                            "w22-reg-b" EpochQuorumConsensusPolicySpec
                            (list (cons tid EvolvableEpochQuorumConsensusPolicy.))
                            manifest-path: "/tmp/w22_reg_b.json"))
                 (ov-p    (make-ensemble-overlay reg-p node-id: didp subcluster-id: "cluster-alpha"))
                 (ov-b    (make-ensemble-overlay reg-b node-id: didb subcluster-id: "cluster-alpha"))
                 (led-p   (make-peer-score-ledger local-peer-id: didp))
                 (led-b   (make-peer-score-ledger local-peer-id: didb))
                 (wn-p    (make-ensemble-wire-node hostp ov-p led-p eval-p
                                                   trusted-issuers: (list rdid)))
                 (wn-b    (make-ensemble-wire-node hostb ov-b led-b eval-b
                                                   trusted-issuers: (list rdid)))
                 (lp      (ucan-issue-gossip-lease rdid didp "cluster-alpha" epoch: 1))
                 (lb      (ucan-issue-gossip-lease rdid didb "cluster-alpha" epoch: 1))
                 (guard-p (make-lineage-replay-guard hostp ov-p led-p wn-p
                                                     local-subcluster: "cluster-alpha"))
                 (coord-p (make-epoch-quorum-coordinator hostp ov-p led-p wn-p
                                                         local-subcluster: "cluster-alpha"
                                                         policy: qchamp))
                 (coord-b (make-epoch-quorum-coordinator hostb ov-b led-b wn-b
                                                         local-subcluster: "cluster-alpha"
                                                         policy: qchamp)))
            (dynamic-wind
              (lambda () (void))
              (lambda ()
                (ensemble-wire-install-local-lease! wn-p lp)
                (ensemble-wire-install-local-lease! wn-b lb)
                (ensemble-bridge-subclusters! ov-p "cluster-beta" #t)
                (let* ((ap (ensemble-wire-start! wn-p))
                       (aa (ensemble-host-listen! hosta (InetAddress localhost4 0)))
                       (ab (ensemble-wire-start! wn-b))
                       (ac (ensemble-host-listen! hostc (InetAddress localhost4 0)))
                       (am (ensemble-host-listen! hostm (InetAddress localhost4 0))))
                  (ensemble-wire-connect-peer! wn-p dida (list aa))
                  (ensemble-wire-connect-peer! wn-p didb (list ab))
                  (ensemble-wire-connect-peer! wn-p didc (list ac))
                  (ensemble-wire-connect-peer! wn-p didm (list am))
                  (ensemble-wire-connect-peer! wn-b didp (list ap))
                  (must (member didm (ensemble-host-connected-peer-dids hostp))
                        "Byzantine Host M initially connected over live mTLS")

                  ;; Register tenant validator sets on Coordinator P & Verifier B
                  (lineage-guard-register-tenant! guard-p "tenant-alpha" (list didp dida))
                  (lineage-guard-register-tenant! guard-p "tenant-beta" (list didp didc))
                  (quorum-register-tenant-validators!
                    coord-p "tenant-alpha" (list didp dida didb didm))
                  (quorum-register-tenant-validators!
                    coord-b "tenant-alpha" (list didp dida didb didm))
                  (quorum-register-tenant-validators!
                    coord-p "tenant-beta" (list didp dida didb didc))
                  (quorum-register-tenant-validators!
                    coord-b "tenant-beta" (list didp dida didb didc))

                  ;; ----------------------------------------------------------
                  ;; 3. Wave-21 Lineage Checkpoint -> Skew, Sub-Quorum & Dup Gates
                  ;; ----------------------------------------------------------
                  (let* ((adm1  (lineage-guard-admit-promotion!
                                  guard-p
                                  tenant-id:           "tenant-alpha"
                                  domain-id:           "domain-routing"
                                  candidate-name:      "route-v1"
                                  proposer-did:        dida
                                  proposer-subcluster: "cluster-alpha"
                                  epoch:               1
                                  speedup-milli:       1900))
                         (ckpt1 (lineage-guard-checkpoint!
                                  guard-p "tenant-alpha" "/tmp/w22_ckpt_alpha_e1.json"
                                  requester-did: dida)))
                    (must (.@ adm1 ok) "Wave-21 promotion 1 admitted")
                    (must (.@ ckpt1 ok) "Wave-21 checkpoint 1 persisted")
                    (let ((dig1  (.@ ckpt1 chain_digest))
                          (pdig1 (.@ ckpt1 prev_digest)))
                      ;; Excessive epoch skew blocked at 0 B
                      (let ((d-skew (quorum-submit-attestation!
                                      coord-p "tenant-alpha" 10 didp "cluster-alpha" dig1 pdig1)))
                        (must (and (not (.@ d-skew ok))
                                   (= (.@ d-skew rollback_bytes) 0)
                                   (string=? (.@ d-skew reason) "epoch-skew-exceeds-policy"))
                              "excessive epoch skew blocked at 0 B"))

                      ;; P + A attest (2/4 = 50% < quorum)
                      (let ((dp1 (quorum-submit-attestation!
                                   coord-p "tenant-alpha" 1 didp "cluster-alpha" dig1 pdig1))
                            (da1 (quorum-submit-attestation!
                                   coord-p "tenant-alpha" 1 dida "cluster-alpha" dig1 pdig1)))
                        (must (and (.@ dp1 ok) (not (.@ dp1 quorum_reached))) "P admitted 1/4")
                        (must (and (.@ da1 ok) (= (.@ da1 attestations_collected) 2)
                                   (not (.@ da1 quorum_reached)))
                              "A admitted 2/4 awaiting quorum"))

                      ;; Duplicate identical attestation from A rejected cleanly (0 B)
                      (let ((d-dup (quorum-submit-attestation!
                                     coord-p "tenant-alpha" 1 dida "cluster-alpha" dig1 pdig1)))
                        (must (and (not (.@ d-dup ok))
                                   (not (.@ d-dup equivocation_detected))
                                   (= (.@ d-dup rollback_bytes) 0)
                                   (string=? (.@ d-dup reason) "duplicate-attestation-ignored"))
                              "duplicate vote rejected at 0 B"))

                      ;; Sub-quorum finalization blocked at 0 B
                      (let ((s-sub (quorum-finalize-epoch-seal!
                                     coord-p "tenant-alpha" 1 dig1)))
                        (must (and (not (.@ s-sub ok))
                                   (= (.@ s-sub rollback_bytes) 0)
                                   (string=? (.@ s-sub reason) "sub-quorum-threshold-not-met"))
                              "sub-quorum finalization blocked at 0 B"))

                      ;; ------------------------------------------------------
                      ;; 4. Byzantine Equivocation (`double-vote`) + Live mTLS Disconnect
                      ;; ------------------------------------------------------
                      (let ((dm1 (quorum-submit-attestation!
                                   coord-p "tenant-alpha" 1 didm "cluster-alpha" dig1 pdig1)))
                        (must (.@ dm1 ok) "M first vote accepted before equivocation"))
                      ;; Now Host M signs a conflicting digest for same (tenant-alpha, epoch 1)!
                      (let ((dm-eq (quorum-submit-attestation!
                                     coord-p "tenant-alpha" 1 didm "cluster-alpha"
                                     "forged-split-brain-digest-deadbeef" pdig1)))
                        (must (and (not (.@ dm-eq ok))
                                   (.@ dm-eq equivocation_detected)
                                   (.@ dm-eq byzantine_contained)
                                   (= (.@ dm-eq rollback_bytes) 0)
                                   (string=? (.@ dm-eq reason) "byzantine-equivocation-contained"))
                              "Byzantine equivocation detected & contained at 0 B")
                        (must (not (gossip-peer-admitted? led-p didm))
                              "Equivocator M quarantined in GossipSub")
                        (must (ensemble-wire-did-revoked? wn-p didm)
                              "Equivocator M UCAN DID revoked")
                        (must (not (member didm (ensemble-host-connected-peer-dids hostp)))
                              "Equivocator M physically disconnected over live mTLS"))

                      ;; M's prior vote was purged -> finalizing now still fails sub-quorum!
                      (let ((s-sub2 (quorum-finalize-epoch-seal!
                                      coord-p "tenant-alpha" 1 dig1)))
                        (must (and (not (.@ s-sub2 ok))
                                   (= (.@ s-sub2 rollback_bytes) 0)
                                   (string=? (.@ s-sub2 reason) "sub-quorum-threshold-not-met"))
                              "equivocator vote purged -> still sub-quorum"))

                      ;; Subsequent vote from quarantined/revoked M rejected at 0 B
                      (let ((dm-q (quorum-submit-attestation!
                                    coord-p "tenant-alpha" 1 didm "cluster-alpha" dig1 pdig1)))
                        (must (and (not (.@ dm-q ok))
                                   (= (.@ dm-q rollback_bytes) 0)
                                   (string=? (.@ dm-q reason) "validator-quarantined-or-revoked"))
                              "quarantined/revoked M rejected at 0 B"))

                      ;; ------------------------------------------------------
                      ;; 5. Cross-Tenant Bleed & `defederated-sovereign` Guards
                      ;; ------------------------------------------------------
                      (let ((d-xt (quorum-submit-attestation!
                                    coord-p "tenant-alpha" 1 didc "cluster-beta" dig1 pdig1)))
                        (must (and (not (.@ d-xt ok))
                                   (= (.@ d-xt rollback_bytes) 0)
                                   (string=? (.@ d-xt reason) "cross-tenant-unauthorized-validator"))
                              "cross-tenant bleed blocked at 0 B"))

                      (ensemble-defederate! ov-p "wave22-sovereign-test")
                      (let ((d-def (quorum-submit-attestation!
                                     coord-p "tenant-beta" 1 didc "cluster-beta" dig1 pdig1)))
                        (must (and (not (.@ d-def ok))
                                   (= (.@ d-def rollback_bytes) 0)
                                   (string=? (.@ d-def reason) "defederated-sovereign-foreign-attestation"))
                              "defederated-sovereign foreign attestation blocked at 0 B"))
                      (ensemble-refederate! ov-p "cluster-alpha")
                      (ensemble-bridge-subclusters! ov-p "cluster-beta" #t)

                      ;; ------------------------------------------------------
                      ;; 6. Healthy 3-of-4 Chained Seals (#1, #2) + Cross-Region Bridge Seal
                      ;;    + Independent Standby Host B Verification & Tamper Audit
                      ;; ------------------------------------------------------
                      (let ((db1 (quorum-submit-attestation!
                                   coord-p "tenant-alpha" 1 didb "cluster-alpha" dig1 pdig1)))
                        (must (and (.@ db1 ok) (= (.@ db1 attestations_collected) 3)
                                   (.@ db1 quorum_reached))
                              "B completes 3/4 quorum for epoch 1"))

                      (let ((seal1 (quorum-finalize-epoch-seal!
                                     coord-p "tenant-alpha" 1 dig1)))
                        (must (and (.@ seal1 ok)
                                   (= (.@ seal1 quorum_count) 3)
                                   (= (.@ seal1 eligible_count) 4)
                                   (= (.@ seal1 quorum_pct) 75)
                                   (= (.@ seal1 rollback_bytes) 0))
                              "seal 1 finalized at 75% (3/4)")

                        ;; Cross-tenant verification rejected on Standby Host B (0 B)
                        (let ((v-xt (quorum-verify-epoch-seal! coord-b seal1 "tenant-beta")))
                          (must (and (not (.@ v-xt ok))
                                     (= (.@ v-xt rollback_bytes) 0)
                                     (string=? (.@ v-xt reason) "seal-cross-tenant-mismatch"))
                                "cross-tenant seal verification rejected on Host B"))

                        ;; Healthy verification on Standby Host B
                        (let ((v1 (quorum-verify-epoch-seal! coord-b seal1 "tenant-alpha")))
                          (must (and (.@ v1 ok) (.@ v1 seal_verified)
                                     (not (.@ v1 tamper_detected))
                                     (= (.@ v1 quorum_count) 3)
                                     (= (.@ v1 rollback_bytes) 0))
                                "Host B independently verified seal 1"))

                        ;; Forged/tampered seal caught at 0 B on Host B without corrupting tip
                        (let* ((bad-seal
                                (validate QuorumEpochSeal
                                          (.o ok:                #t
                                              seal_id:           (.@ seal1 seal_id)
                                              tenant_id:         "tenant-alpha"
                                              epoch:             2
                                              checkpoint_digest: "tampered-ckpt-digest-0000"
                                              prev_seal_digest:  (.@ seal1 seal_digest)
                                              seal_digest:       (.@ seal1 seal_digest)
                                              quorum_count:      3
                                              eligible_count:    4
                                              quorum_pct:        75
                                              attestor_dids:     (.@ seal1 attestor_dids)
                                              rollback_bytes:    0
                                              reason:            "forged")))
                               (v-bad (quorum-verify-epoch-seal! coord-b bad-seal "tenant-alpha")))
                          (must (and (not (.@ v-bad ok))
                                     (.@ v-bad tamper_detected)
                                     (= (.@ v-bad rollback_bytes) 0)
                                     (string=? (.@ v-bad reason) "seal-digest-tamper-detected"))
                                "tampered seal caught at 0 B on Host B")
                          (must (string=? (quorum-tenant-last-seal-digest coord-b "tenant-alpha")
                                          (.@ seal1 seal_digest))
                                "Host B seal tip untouched after tamper rejection"))

                        ;; Epoch 2 chained checkpoint & chained quorum seal
                        (let* ((adm2  (lineage-guard-admit-promotion!
                                        guard-p
                                        tenant-id:           "tenant-alpha"
                                        domain-id:           "domain-routing"
                                        candidate-name:      "route-v2"
                                        proposer-did:        dida
                                        proposer-subcluster: "cluster-alpha"
                                        epoch:               3
                                        speedup-milli:       2020))
                               (ckpt2 (lineage-guard-checkpoint!
                                        guard-p "tenant-alpha" "/tmp/w22_ckpt_alpha_e2.json"
                                        requester-did: dida)))
                          (must (and (.@ adm2 ok) (.@ ckpt2 ok)) "Wave-21 checkpoint 2 persisted")
                          (let ((dig2  (.@ ckpt2 chain_digest))
                                (pdig2 (.@ ckpt2 prev_digest)))
                            (quorum-submit-attestation! coord-p "tenant-alpha" 2 didp "cluster-alpha" dig2 pdig2)
                            (quorum-submit-attestation! coord-p "tenant-alpha" 2 dida "cluster-alpha" dig2 pdig2)
                            (quorum-submit-attestation! coord-p "tenant-alpha" 2 didb "cluster-alpha" dig2 pdig2)
                            (let* ((seal2 (quorum-finalize-epoch-seal! coord-p "tenant-alpha" 2 dig2))
                                   (v2    (quorum-verify-epoch-seal! coord-b seal2 "tenant-alpha")))
                              (must (and (.@ seal2 ok)
                                         (string=? (.@ seal2 prev_seal_digest) (.@ seal1 seal_digest))
                                         (.@ v2 ok) (.@ v2 seal_verified)
                                         (= (.@ v2 rollback_bytes) 0))
                                    "chained seal 2 finalized & verified on Host B"))))

                        ;; Multi-region bridged quorum for tenant-beta (P + A + Foreign C)
                        (let* ((admb  (lineage-guard-admit-promotion!
                                        guard-p
                                        tenant-id:           "tenant-beta"
                                        domain-id:           "domain-prefix"
                                        candidate-name:      "pref-v1"
                                        proposer-did:        didc
                                        proposer-subcluster: "cluster-beta"
                                        epoch:               1
                                        speedup-milli:       1950))
                               (ckptb (lineage-guard-checkpoint!
                                        guard-p "tenant-beta" "/tmp/w22_ckpt_beta_e1.json"
                                        requester-did: didc)))
                          (must (and (.@ admb ok) (.@ ckptb ok)) "tenant-beta checkpoint persisted")
                          (let ((digb  (.@ ckptb chain_digest))
                                (pdigb (.@ ckptb prev_digest)))
                            (quorum-submit-attestation! coord-p "tenant-beta" 1 didp "cluster-alpha" digb pdigb)
                            (quorum-submit-attestation! coord-p "tenant-beta" 1 dida "cluster-alpha" digb pdigb)
                            (quorum-submit-attestation! coord-p "tenant-beta" 1 didc "cluster-beta"  digb pdigb)
                            (let* ((sealb (quorum-finalize-epoch-seal! coord-p "tenant-beta" 1 digb))
                                   (vb    (quorum-verify-epoch-seal! coord-b sealb "tenant-beta")))
                              (must (and (.@ sealb ok) (= (.@ sealb quorum_count) 3)
                                         (.@ vb ok) (.@ vb seal_verified)
                                         (= (.@ vb rollback_bytes) 0))
                                    "cross-region bridged seal finalized & verified on Host B")))))))

                  ;; ----------------------------------------------------------
                  ;; 7. Closed-Loop Domain 15 Evolution + Live mTLS Wire Sync
                  ;; ----------------------------------------------------------
                  (let ((esum (quorum-consensus-evolve-from-telemetry!
                                coord-p reg-p
                                target-id:       tid
                                snapshot-path:   "/tmp/w22_epoch_quorum_live.json"
                                sync-wire-nodes: (list wn-b))))
                    (must (.@ esum ok) "Domain 15 telemetry evolution ok")
                    (must (>= (.@ esum sealed_rejects) 1) "Domain 15 sealed reject >= 1")
                    (must (>= (.@ esum wire_sync_promoted) 1)
                          "Standby Host B promoted Domain 15 via live mTLS wire")
                    (must (= (.@ esum rollback_bytes) 0) "0 B SRFI-226 rollback")
                    (let ((b-champ (lineage-registry-active-proto reg-b tid)))
                      (must (string=? (.@ b-champ policy_name) (.@ esum quorum_policy_name))
                            "Host B converged to evolved Domain 15 champion"))

                    (displayln
                      (string-append
                        "[EVOLUTION-EPOCH-QUORUM-W22] OK | d15_pol=" (.@ esum quorum_policy_name)
                        " | att_acc=" (number->string (quorum-attestations-accepted coord-p))
                        " | equiv_byz=" (number->string (quorum-equivocations-contained coord-p))
                        " | subq_d=" (number->string (quorum-sub-quorum-drops coord-p))
                        " | skew_d=" (number->string (quorum-skew-drops coord-p))
                        " | dup_d=" (number->string (quorum-duplicate-drops coord-p))
                        " | q_d=" (number->string (quorum-quarantine-drops coord-p))
                        " | xt_d=" (number->string (quorum-cross-tenant-drops coord-p))
                        " | def_d=" (number->string (quorum-defederated-drops coord-p))
                        " | seals_fin=" (number->string (quorum-seals-finalized coord-p))
                        " | seals_ver=" (number->string (quorum-seals-verified coord-b))
                        " | tamp_d=" (number->string (quorum-tamper-drops coord-b))
                        " | sealed_rej=" (number->string (.@ esum sealed_rejects))
                        " | wire_prom=" (number->string (.@ esum wire_sync_promoted))
                        " | rb_bytes=" (number->string (.@ esum rollback_bytes)))))))
              (lambda ()
                (for-each (lambda (w) (with-catch (lambda (_) (void)) (lambda () (ensemble-wire-stop! w))))
                          (list wn-p wn-b))
                (for-each (lambda (h) (with-catch (lambda (_) (void)) (lambda () (ensemble-host-close! h))))
                          (list hosta hostc hostm))))))))))

(run-epoch-quorum-consensus-suite!)
