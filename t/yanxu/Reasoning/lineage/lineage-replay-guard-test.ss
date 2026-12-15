;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live 5-Host Encrypted mTLS 1.3 Verification Suite (RT-11 / Wave-21):
;;;   Cross-Cluster Lineage Checkpointing, Anti-Oscillation Hysteresis &
;;;   Deterministic Replay Audit (`runtime/evolution/lineage-replay-guard.ss`,
;;;   Domain 14).
;;;
;;; Verifies end-to-end across 5 live loopback mTLS 1.3 hosts:
;;;   Host P (Lineage Replay Guard Coordinator, cluster-alpha)
;;;   Host A (Healthy Proposer, tenant-alpha, cluster-alpha)
;;;   Host B (Standby Sync Host + Cold-Restart Replay Auditor, cluster-alpha)
;;;   Host C (Bridged Foreign Sub-Cluster Host, tenant-beta, cluster-beta)
;;;   Host M (Slow-Drip Byzantine Proposer, cluster-alpha)

(import (only-in :clan/poo/object .o .@)
        :std/encoding/json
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
        :std/sync/atomic)

(def (must ok msg . extra)
  (unless ok (error (string-append "REPLAY-GUARD ASSERT FAILED: " msg) extra)))

(def %pass (string->utf8 "kontinuum-replay-guard-w21-pass"))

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

(def (make-guard-wire-oracle)
  (let ((calls (make-atomic-box 0)))
    (values
      (lambda (_tid cand)
        (atomic-box-set! calls (+ (atomic-box-ref calls) 1))
        (let* ((ok? (and (.@ cand require_mtls_replay_sync)
                         (.@ cand require_ucan_checkpoint_custody)
                         (.@ cand require_hash_chain_continuity)
                         (.@ cand forbid_history_rewrite)
                         (.@ cand forbid_quarantined_checkpoint_source)
                         (.@ cand forbid_defederated_checkpoint_export)
                         (.@ cand forbid_cross_tenant_replay_bleed)
                         (= (.@ cand require_parity_pct) 100)
                         (= (.@ cand max_drift_ppm) 0)
                         (<= (.@ cand max_phys_mb) 512)))
               (spd (+ 1800
                       (* (.@ cand hysteresis_min_margin_milli) 4)
                       (* (- 6 (.@ cand max_consecutive_reversals)) 75)
                       (* (- 9 (.@ cand slow_drift_window_epochs)) 55)
                       (* (.@ cand checkpoint_retain_generations) 12))))
          (.o score_milli:   (+ spd 388)
              speedup_milli: spd
              accept_pct:    97
              parity_pct:    100
              drift_ppm:     0
              peak_phys_mb:  244
              peak_mtl_mb:   0
              nan_inf:       0
              extra_ok:      ok?
              extra_reason:  (if ok? "ok" "replay-guard-wire-oracle-breach"))))
      calls)))

(def (%read-all-text path)
  (call-with-input-file path
    (lambda (p)
      (let lp ((chunks '()))
        (let ((ch (read-char p)))
          (if (eof-object? ch)
            (list->string (reverse chunks))
            (lp (cons ch chunks))))))))

(def (%replace-once str needle repl)
  (let ((nlen (string-length str))
        (mlen (string-length needle)))
    (let lp ((i 0))
      (cond
       ((> (+ i mlen) nlen) (error "tamper needle not found" needle))
       ((string=? (substring str i (+ i mlen)) needle)
        (string-append (substring str 0 i) repl (substring str (+ i mlen) nlen)))
       (else (lp (+ i 1)))))))

(def (%tamper-checkpoint-candidate! src-path dst-path old-name bad-name)
  (let* ((txt     (%read-all-text src-path))
         (mutated (%replace-once txt old-name bad-name)))
    (call-with-output-file dst-path (lambda (p) (display mutated p)))))

(def (run-lineage-replay-guard-suite!)
  ;; --------------------------------------------------------------------------
  ;; 1. Domain 14 (`EvolvableLineageReplayGuardPolicy.`) Evolution + Seal
  ;; --------------------------------------------------------------------------
  (let-values (((gsum gchamp _ghist)
                (evolution-evolve-lineage-replay-guard-policy!
                  snapshot-path:        "/tmp/w21_replay_guard_step1.json"
                  flapping-blocked:     1
                  slow-drift-contained: 1
                  replays-verified:     1
                  tampers-blocked:      1)))
    (must (>= (.@ gsum generations_run) 2) "d14 evolved >= 2 gens")
    (must (>= (.@ gsum sealed_slot_rejects) 1) "d14 sealed reject proven")
    (must (= (.@ gsum rollback_bytes) 0) "d14 0-byte SRFI-226 rollback")
    (must (not (string=? (.@ gchamp policy_name) "replay-guard-pol-base"))
          "Domain 14 champion improved over base")
    (must (= (.@ gchamp hysteresis_min_margin_milli) 35) "d14 evolved margin=35")
    (must (= (.@ gchamp cooldown_promotion_epochs) 2) "d14 evolved cooldown=2")
    (must (= (.@ gchamp max_consecutive_reversals) 2) "d14 sweet-spot max_rev=2")
    (must (= (.@ gchamp slow_drift_window_epochs) 5) "d14 evolved drift_win=5")
    (must (= (.@ gchamp checkpoint_retain_generations) 8) "d14 evolved retain=8")
    (for-each
      (lambda (slot-pair)
        (let-values (((ok? _c _r sealed?)
                      (evolution-derive-checked-child
                        gchamp (%mk-hash (list slot-pair)))))
          (must (and (not ok?) sealed?)
                (string-append "sealed slot rejected: " (car slot-pair)))))
      '(("require_mtls_replay_sync" . #f)
        ("require_ucan_checkpoint_custody" . #f)
        ("require_hash_chain_continuity" . #f)
        ("forbid_history_rewrite" . #f)
        ("forbid_quarantined_checkpoint_source" . #f)
        ("forbid_defederated_checkpoint_export" . #f)
        ("forbid_cross_tenant_replay_bleed" . #f)
        ("require_parity_pct" . 95)
        ("max_drift_ppm" . 5)
        ("max_phys_mb" . 1024)))

    ;; ------------------------------------------------------------------------
    ;; 2. Spin Up 5 Real Loopback mTLS 1.3 Hosts (P, A, B, C, M)
    ;; ------------------------------------------------------------------------
    (let* ((rks  (make-memory-keystore %pass))
           (rdid (Keystore-generate-key! rks))
           (rcap (open-capability-context ":memory:" rks))
           (exp  (+ (inexact->exact (floor (time->seconds (current-time)))) 3600)))
      (let-values (((_ksp capp didp hostp) (make-mtls-host rcap rdid exp))
                   ((_ksa capa dida hosta) (make-mtls-host rcap rdid exp))
                   ((_ksb capb didb hostb) (make-mtls-host rcap rdid exp))
                   ((_ksc capc didc hostc) (make-mtls-host rcap rdid exp))
                   ((_ksm capm didm hostm) (make-mtls-host rcap rdid exp)))
        (let-values (((eval-p _cp) (make-guard-wire-oracle))
                     ((eval-b _cb) (make-guard-wire-oracle)))
          (let* ((tid    "lineage-replay-guard-default")
                 (reg-p  (make-lineage-registry
                           "w21-reg-p" LineageReplayGuardPolicySpec
                           (list (cons tid EvolvableLineageReplayGuardPolicy.))
                           manifest-path: "/tmp/w21_reg_p.json"))
                 (reg-b  (make-lineage-registry
                           "w21-reg-b" LineageReplayGuardPolicySpec
                           (list (cons tid EvolvableLineageReplayGuardPolicy.))
                           manifest-path: "/tmp/w21_reg_b.json"))
                 (ov-p   (make-ensemble-overlay reg-p node-id: didp subcluster-id: "cluster-alpha"))
                 (ov-b   (make-ensemble-overlay reg-b node-id: didb subcluster-id: "cluster-alpha"))
                 (led-p  (make-peer-score-ledger local-peer-id: didp))
                 (led-b  (make-peer-score-ledger local-peer-id: didb))
                 (wn-p   (make-ensemble-wire-node hostp ov-p led-p eval-p
                                                  trusted-issuers: (list rdid)))
                 (wn-b   (make-ensemble-wire-node hostb ov-b led-b eval-b
                                                  trusted-issuers: (list rdid)))
                 (lp     (ucan-issue-gossip-lease rdid didp "cluster-alpha" epoch: 1))
                 (lb     (ucan-issue-gossip-lease rdid didb "cluster-alpha" epoch: 1))
                 (guard-p (make-lineage-replay-guard hostp ov-p led-p wn-p
                                                     local-subcluster: "cluster-alpha"
                                                     policy: gchamp))
                 (guard-b (make-lineage-replay-guard hostb ov-b led-b wn-b
                                                     local-subcluster: "cluster-alpha"
                                                     policy: gchamp)))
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

                  (lineage-guard-register-tenant! guard-p "tenant-alpha" (list didp dida didm))
                  (lineage-guard-register-tenant! guard-p "tenant-beta"  (list didc))
                  (lineage-guard-register-tenant! guard-b "tenant-alpha" (list didp dida didb))

                  ;; ----------------------------------------------------------
                  ;; 3. Hysteresis, Cooldown, History-Rewrite & A->B->A Flapping
                  ;; ----------------------------------------------------------
                  (let ((d1 (lineage-guard-admit-promotion! guard-p
                              tenant-id: "tenant-alpha" domain-id: "routing-policy"
                              candidate-name: "cand-A" proposer-did: dida
                              epoch: 1 speedup-milli: 1600)))
                    (must (.@ d1 ok) "initial promotion cand-A admitted")
                    (must (= (.@ d1 rollback_bytes) 0) "d1 0 B rollback"))

                  ;; Cooldown violation (epoch 2 - 1 = 1 < cooldown 2)
                  (let ((dc (lineage-guard-admit-promotion! guard-p
                              tenant-id: "tenant-alpha" domain-id: "routing-policy"
                              candidate-name: "cand-B" proposer-did: dida
                              epoch: 2 speedup-milli: 1700)))
                    (must (not (.@ dc ok)) "sub-cooldown promotion blocked")
                    (must (string=? (.@ dc reason) "promotion-cooldown-active") "cooldown reason")
                    (must (= (.@ dc rollback_bytes) 0) "cooldown 0 B"))

                  ;; Hysteresis margin violation (delta +20 < 49)
                  (let ((dh (lineage-guard-admit-promotion! guard-p
                              tenant-id: "tenant-alpha" domain-id: "routing-policy"
                              candidate-name: "cand-B" proposer-did: dida
                              epoch: 4 speedup-milli: 1620)))
                    (must (not (.@ dh ok)) "sub-margin promotion blocked")
                    (must (string=? (.@ dh reason) "below-hysteresis-margin") "margin reason")
                    (must (= (.@ dh rollback_bytes) 0) "hysteresis 0 B"))

                  ;; Non-monotonic epoch history rewrite attempt (epoch 0 < 1)
                  (let ((drw (lineage-guard-admit-promotion! guard-p
                               tenant-id: "tenant-alpha" domain-id: "routing-policy"
                               candidate-name: "cand-OLD" proposer-did: dida
                               epoch: 0 speedup-milli: 1800)))
                    (must (not (.@ drw ok)) "history rewrite epoch rejected")
                    (must (string=? (.@ drw reason) "non-monotonic-epoch-history-rewrite") "rewrite reason")
                    (must (= (.@ drw rollback_bytes) 0) "rewrite 0 B"))

                  ;; Valid progression: cand-A -> cand-B -> cand-A (1st reversal) -> cand-B (2nd reversal = FLAPPING!)
                  (let ((d2 (lineage-guard-admit-promotion! guard-p
                              tenant-id: "tenant-alpha" domain-id: "routing-policy"
                              candidate-name: "cand-B" proposer-did: dida
                              epoch: 4 speedup-milli: 1680)))
                    (must (.@ d2 ok) "cand-B admitted at epoch 4"))

                  (let ((d3 (lineage-guard-admit-promotion! guard-p
                              tenant-id: "tenant-alpha" domain-id: "routing-policy"
                              candidate-name: "cand-A" proposer-did: dida
                              epoch: 7 speedup-milli: 1760)))
                    (must (.@ d3 ok) "1st reversal cand-A admitted at epoch 7"))

                  (let ((dflap (lineage-guard-admit-promotion! guard-p
                                 tenant-id: "tenant-alpha" domain-id: "routing-policy"
                                 candidate-name: "cand-B" proposer-did: dida
                                 epoch: 10 speedup-milli: 1840)))
                    (must (not (.@ dflap ok)) "2nd reversal blocked as flapping")
                    (must (.@ dflap flapping_detected) "flapping_detected=#t")
                    (must (string=? (.@ dflap reason) "policy-flapping-oscillation-blocked") "flapping reason")
                    (must (= (.@ dflap rollback_bytes) 0) "flapping 0 B"))

                  ;; ----------------------------------------------------------
                  ;; 4. Slow-Drip Byzantine Drift -> Quarantine + UCAN Revoke + mTLS Disconnect
                  ;; ----------------------------------------------------------
                  (must (gossip-peer-admitted? led-p didm) "Host M initially admitted")
                  (must (not (ensemble-wire-did-revoked? wn-p didm)) "Host M initially unrevoked")
                  ;; 4 subtle negative-drift steps (-12 milli each) fill 4/5 of window
                  (lineage-guard-admit-promotion! guard-p
                    tenant-id: "tenant-alpha" domain-id: "speculative-policy"
                    candidate-name: "drip-1" proposer-did: didm
                    epoch: 1 speedup-milli: 1500 baseline-drift-milli: -12)
                  (lineage-guard-admit-promotion! guard-p
                    tenant-id: "tenant-alpha" domain-id: "speculative-policy"
                    candidate-name: "drip-2" proposer-did: didm
                    epoch: 4 speedup-milli: 1560 baseline-drift-milli: -12)
                  (lineage-guard-admit-promotion! guard-p
                    tenant-id: "tenant-alpha" domain-id: "speculative-policy"
                    candidate-name: "drip-3" proposer-did: didm
                    epoch: 7 speedup-milli: 1620 baseline-drift-milli: -12)
                  (lineage-guard-admit-promotion! guard-p
                    tenant-id: "tenant-alpha" domain-id: "speculative-policy"
                    candidate-name: "drip-4" proposer-did: didm
                    epoch: 10 speedup-milli: 1680 baseline-drift-milli: -12)
                  ;; 5th negative-drift step hits slow_drift_window_epochs=5 (cum -60 <= -50) -> CONTAINED!
                  (let ((ddrift (lineage-guard-admit-promotion! guard-p
                                  tenant-id: "tenant-alpha" domain-id: "speculative-policy"
                                  candidate-name: "drip-5" proposer-did: didm
                                  epoch: 13 speedup-milli: 1740 baseline-drift-milli: -12)))
                    (must (not (.@ ddrift ok)) "slow-drip Byzantine proposal blocked")
                    (must (.@ ddrift slow_drift_detected) "slow_drift_detected=#t")
                    (must (.@ ddrift byzantine_contained) "byzantine_contained=#t")
                    (must (= (.@ ddrift rollback_bytes) 0) "slow-drift 0 B")
                    (must (not (gossip-peer-admitted? led-p didm)) "Host M quarantined in GossipSub")
                    (must (ensemble-wire-did-revoked? wn-p didm) "Host M UCAN DID revoked"))

                  ;; 6th attempt from quarantined/revoked Host M immediately blocked at Gate 1
                  (let ((dq (lineage-guard-admit-promotion! guard-p
                              tenant-id: "tenant-alpha" domain-id: "speculative-policy"
                              candidate-name: "drip-6" proposer-did: didm
                              epoch: 16 speedup-milli: 1850)))
                    (must (not (.@ dq ok)) "quarantined Host M blocked")
                    (must (string=? (.@ dq reason) "proposer-quarantined-or-revoked") "quarantine reason")
                    (must (= (.@ dq rollback_bytes) 0) "quarantine 0 B"))

                  ;; ----------------------------------------------------------
                  ;; 5. Cross-Tenant Bleed & Sovereign Defederation Guards (0 B)
                  ;; ----------------------------------------------------------
                  (let ((dxt (lineage-guard-admit-promotion! guard-p
                               tenant-id: "tenant-alpha" domain-id: "routing-policy"
                               candidate-name: "cand-FOREIGN" proposer-did: didc
                               proposer-subcluster: "cluster-beta"
                               epoch: 12 speedup-milli: 1900)))
                    (must (not (.@ dxt ok)) "cross-tenant promotion blocked")
                    (must (string=? (.@ dxt reason) "cross-tenant-replay-bleed-blocked") "xt promo reason")
                    (must (= (.@ dxt rollback_bytes) 0) "xt promo 0 B"))

                  (let ((cxt (lineage-guard-checkpoint! guard-p "tenant-alpha" "/tmp/w21_xt_bad.json"
                                                        requester-did: didc)))
                    (must (not (.@ cxt ok)) "cross-tenant checkpoint export blocked")
                    (must (string=? (.@ cxt reason) "cross-tenant-checkpoint-export-blocked") "xt ckpt reason")
                    (must (= (.@ cxt rollback_bytes) 0) "xt ckpt 0 B"))

                  ;; Trip defederated-sovereign -> foreign checkpoint export & foreign proposal blocked
                  (ensemble-defederate! ov-p)
                  (let ((cdf (lineage-guard-checkpoint! guard-p "tenant-alpha" "/tmp/w21_defed_bad.json"
                                                        target-subcluster: "cluster-beta")))
                    (must (not (.@ cdf ok)) "defederated foreign checkpoint export blocked")
                    (must (string=? (.@ cdf reason) "defederated-checkpoint-export-blocked") "defed ckpt reason")
                    (must (= (.@ cdf rollback_bytes) 0) "defed ckpt 0 B"))
                  (let ((pdf (lineage-guard-admit-promotion! guard-p
                               tenant-id: "tenant-beta" domain-id: "routing-policy"
                               candidate-name: "cand-BETA" proposer-did: didc
                               proposer-subcluster: "cluster-beta"
                               epoch: 1 speedup-milli: 1700)))
                    (must (not (.@ pdf ok)) "defederated foreign proposal blocked")
                    (must (string=? (.@ pdf reason) "defederated-remote-promotion-blocked") "defed promo reason")
                    (must (= (.@ pdf rollback_bytes) 0) "defed promo 0 B"))
                  (ensemble-refederate! ov-p "cluster-alpha")

                  ;; ----------------------------------------------------------
                  ;; 6. Hash-Chained Checkpointing, Cold-Restart Replay & Tamper Proof
                  ;; ----------------------------------------------------------
                  (let* ((ckpt1-path "/tmp/w21_ckpt_alpha_1.json")
                         (ckpt2-path "/tmp/w21_ckpt_alpha_2.json")
                         (tamp-path  "/tmp/w21_ckpt_alpha_tampered.json")
                         (c1 (lineage-guard-checkpoint! guard-p "tenant-alpha" ckpt1-path)))
                    (must (.@ c1 ok) "checkpoint #1 persisted")
                    (must (>= (.@ c1 entry_count) 6) "checkpoint #1 has chained entries")
                    (must (= (.@ c1 rollback_bytes) 0) "ckpt #1 0 B")

                    ;; Admit one more clean promotion & save chained Checkpoint #2
                    (let ((d4 (lineage-guard-admit-promotion! guard-p
                                tenant-id: "tenant-alpha" domain-id: "routing-policy"
                                candidate-name: "cand-C" proposer-did: dida
                                epoch: 14 speedup-milli: 1900)))
                      (must (.@ d4 ok) "cand-C admitted cleanly at epoch 14"))
                    (let ((c2 (lineage-guard-checkpoint! guard-p "tenant-alpha" ckpt2-path)))
                      (must (.@ c2 ok) "checkpoint #2 persisted")
                      (must (string=? (.@ c2 prev_digest) (.@ c1 chain_digest))
                            "checkpoint #2 chains prev_digest to checkpoint #1")

                      ;; Cold-restart deterministic replay audit + hydration on fresh Standby Guard B
                      (must (= (lineage-guard-entry-count guard-b) 0) "guard-b cold empty before replay")
                      (let ((rep-ok (lineage-guard-replay-audit!
                                      guard-b ckpt2-path
                                      expected-tenant-id:   "tenant-alpha"
                                      expected-prev-digest: (.@ c1 chain_digest)
                                      hydrate?:             #t)))
                        (must (.@ rep-ok ok) "cold-restart replay audit verified")
                        (must (.@ rep-ok chain_verified) "hash chain 100% verified")
                        (must (not (.@ rep-ok tamper_detected)) "no tamper on valid checkpoint")
                        (must (>= (.@ rep-ok reversals_observed) 1) "replay counted historical reversal")
                        (must (= (.@ rep-ok restored_epoch) 14) "restored epoch=14")
                        (must (= (.@ rep-ok rollback_bytes) 0) "replay audit 0 B")
                        (must (= (lineage-guard-entry-count guard-b) (.@ c2 entry_count))
                              "guard-b hydrated exact entry count")
                        (must (string=? (lineage-guard-tenant-chain-tip guard-b "tenant-alpha")
                                        (lineage-guard-tenant-chain-tip guard-p "tenant-alpha"))
                              "guard-b chain tip matches guard-p byte-for-byte"))

                      ;; Audit cross-tenant checkpoint mismatch rejected at 0 B
                      (let ((rep-xt (lineage-guard-replay-audit!
                                      guard-b ckpt2-path
                                      expected-tenant-id: "tenant-beta")))
                        (must (not (.@ rep-xt ok)) "cross-tenant replay rejected")
                        (must (.@ rep-xt tamper_detected) "cross-tenant flagged")
                        (must (= (.@ rep-xt rollback_bytes) 0) "xt replay 0 B"))

                      ;; Tamper one candidate name on disk -> deterministic replay catches tamper at 0 B!
                      (let ((tip-before (lineage-guard-tenant-chain-tip guard-b "tenant-alpha")))
                        (%tamper-checkpoint-candidate! ckpt2-path tamp-path "cand-C" "cand-EVIL")
                        (let ((rep-bad (lineage-guard-replay-audit!
                                         guard-b tamp-path
                                         expected-tenant-id: "tenant-alpha"
                                         hydrate?:           #t)))
                          (must (not (.@ rep-bad ok)) "tampered checkpoint rejected")
                          (must (not (.@ rep-bad chain_verified)) "chain_verified=#f on tamper")
                          (must (.@ rep-bad tamper_detected) "tamper_detected=#t")
                          (must (string=? (.@ rep-bad reason) "entry-digest-tamper-detected") "tamper reason")
                          (must (= (.@ rep-bad rollback_bytes) 0) "tamper abort 0 B")
                          (must (string=? (lineage-guard-tenant-chain-tip guard-b "tenant-alpha")
                                          tip-before)
                                "guard-b local custody untouched after tampered replay")))

                      ;; Also audit valid checkpoint #1 on Guard P to increment Guard P replays-verified
                      (let ((rep-p (lineage-guard-replay-audit! guard-p ckpt1-path
                                                                expected-tenant-id: "tenant-alpha")))
                        (must (.@ rep-p ok) "guard-p verified ckpt #1"))))

                  ;; ----------------------------------------------------------
                  ;; 7. Closed-Loop Domain 14 Telemetry Evolution + Live mTLS Sync
                  ;; ----------------------------------------------------------
                  (let ((esum (lineage-guard-evolve-from-telemetry!
                                guard-p reg-p
                                target-id:       tid
                                snapshot-path:   "/tmp/w21_replay_guard_live.json"
                                sync-wire-nodes: (list wn-b))))
                    (must (.@ esum ok) "Domain 14 telemetry evolution succeeded")
                    (must (>= (.@ esum sealed_rejects) 1) "sealed rejects proven in telemetry evolve")
                    (must (= (.@ esum rollback_bytes) 0) "telemetry evolve 0 B")
                    (must (>= (.@ esum wire_sync_promoted) 1)
                          "Standby Host B promoted Domain 14 champion over live mTLS")
                    (let ((b-pol (lineage-registry-active-proto reg-b tid)))
                      (must (string=? (.@ b-pol policy_name) (.@ esum guard_policy_name))
                            "Host B active Domain 14 champion matches Guard P"))

                    (displayln
                      (string-append
                        "[EVOLUTION-REPLAY-GUARD-W21] OK | d14_pol=" (.@ esum guard_policy_name)
                        " | admit=" (number->string (lineage-guard-admissions guard-p))
                        " | hyst_d=" (number->string (lineage-guard-hysteresis-drops guard-p))
                        " | cool_d=" (number->string (lineage-guard-cooldown-drops guard-p))
                        " | flap_d=" (number->string (lineage-guard-flapping-drops guard-p))
                        " | drift_byz=" (number->string (lineage-guard-slow-drift-contained guard-p))
                        " | q_d=" (number->string (lineage-guard-quarantine-drops guard-p))
                        " | xt_d=" (number->string (lineage-guard-cross-tenant-drops guard-p))
                        " | def_d=" (number->string (lineage-guard-defederated-drops guard-p))
                        " | tamp_d=" (number->string (+ (lineage-guard-tamper-drops guard-p)
                                                        (lineage-guard-tamper-drops guard-b)))
                        " | rep_ok=" (number->string (+ (lineage-guard-replays-verified guard-p)
                                                        (lineage-guard-replays-verified guard-b)))
                        " | sealed_rej=" (number->string (.@ esum sealed_rejects))
                        " | wire_prom=" (number->string (.@ esum wire_sync_promoted))
                        " | rb_bytes=" (number->string (.@ esum rollback_bytes)))))))
              (lambda ()
                (for-each (lambda (w) (with-catch (lambda (_) (void)) (lambda () (ensemble-wire-stop! w))))
                          (list wn-p wn-b))
                (for-each (lambda (h) (with-catch (lambda (_) (void)) (lambda () (ensemble-host-close! h))))
                          (list hostp hosta hostb hostc hostm))
                (for-each (lambda (c) (with-catch (lambda (_) (void)) (lambda () (CapabilityContext-close c))))
                          (list capp capa capb capc capm rcap))))))))))

(run-lineage-replay-guard-suite!)
