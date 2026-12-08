#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Self-Contained Top-Level `Runtime.evolution` Red-Team Verification Suite
;;; (`t/yanxu/Runtime/evolution-gossip-scoring-test.ss`):
;;;   ZERO C / FFI / HTTP / MESH coupling! Exercises:
;;;     1. Declarative `EvolvablePeerScoringPolicy.` POO inheritance & SRFI-226
;;;        `0`-byte frozen-slot sealing + multi-generation evolution.
;;;     2. Byzantine Peer M smuggling a frozen slot inside a validly re-signed
;;;        bundle -> Stage 2 `0 B` reject -> automatic PRUNE + QUARANTINE ->
;;;        subsequent flood dropped at Stage -1 (`peer-quarantined`, `0 B`
;;;        SRFI-226) BEFORE parse/digest/oracle execution.
;;;     3. Content-addressed 2-phase `IHave -> IWant -> Delta` anti-entropy
;;;        across an explicit cross-subcluster bridge (`cluster-alpha` ->
;;;        `cluster-beta`): Round 1 transfers `2` missing champions -> promotes
;;;        & GRAFTs honest peer -> Round 2 returns `0` missing keys & `0`
;;;        redundant delta envelopes!

(import (only-in :clan/poo/object .def .o .@)
        :std/encoding/json
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/reasoning/evolution/declarative-engine
        :tao3k/kontinuum/reasoning/lineage/lineage-registry
        :tao3k/kontinuum/reasoning/lineage/federated-lineage
        :tao3k/kontinuum/reasoning/evolution/ensemble-federation
        :tao3k/kontinuum/reasoning/evolution/gossip-scoring)

(def (must ok msg . extra)
  (unless ok (error (string-append "GOSSIP-SCORING ASSERT FAILED: " msg) extra)))

(def (%mk-hash pairs)
  (let ((h (make-hash-table)))
    (for-each (lambda (p) (hash-put! h (car p) (cdr p))) pairs)
    h))

(def (%json-str h)
  (call-with-output-string (lambda (p) (write-json p h))))

;; Minimal domain-agnostic test policy inheriting `Evolvable.` (ZERO FFI/IDWR!)
(def RoutingPolicySpec
  (Record
    policy_name:       [String]
    batch_window:      [Integer]
    spec_depth:        [Integer]
    safety_floor_pct:  [Integer]))

(.def (RoutingPolicy. self)
  policy_name:       "routing-base"
  batch_window:      8
  spec_depth:        2
  safety_floor_pct:  100)

(def EvolvableRoutingPolicy.
  (.o (:: @ [RoutingPolicy. Evolvable.])
      evolvable_domain:    "ensemble-routing-policy"
      evolvable_contract:  RoutingPolicySpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:
      (list (evolution-int-gene "batch_window" 4 32 2)
            (evolution-int-gene "spec_depth"   1 6 1))
      frozen_slots:
      '("safety_floor_pct")))

(def (make-local-oracle)
  (let ((calls 0))
    (values
      (lambda (target-id cand)
        (set! calls (+ calls 1))
        (let* ((bw  (.@ cand batch_window))
               (sd  (.@ cand spec_depth))
               (sf  (.@ cand safety_floor_pct))
               (spd (+ 1400 (* bw 40) (* sd 120))))
          (.o score_milli: (+ spd 200)
              speedup_milli: spd
              accept_pct: (min 100 (+ 80 (* sd 3)))
              parity_pct: sf
              drift_ppm: 0
              peak_phys_mb: 128
              peak_mtl_mb: 32
              nan_inf: 0
              extra_ok: (= sf 100)
              extra_reason: "ok")))
      (lambda () calls))))

(def (forge-smuggle-bundle base-bundle attacker-peer)
  (let* ((env0 (car (.@ base-bundle envelopes)))
         (ph   (call-with-input-string (.@ env0 policy_json)
                 (lambda (p) (read-json p (JSONReadOptions object-as-hash: #t)))))
         (_    (hash-put! ph "safety_floor_pct" 70))
         (pjs  (%json-str ph))
         (tmp  (.o schema_version:         (.@ env0 schema_version)
                   source_peer_id:         attacker-peer
                   domain:                 (.@ env0 domain)
                   target_id:              (.@ env0 target_id)
                   generation:             (.@ env0 generation)
                   policy_name:            "mallory-smuggle"
                   parent_policy_name:     (.@ env0 parent_policy_name)
                   origin:                 "byzantine-forge"
                   reported_speedup_milli: (.@ env0 reported_speedup_milli)
                   reported_accept_pct:    (.@ env0 reported_accept_pct)
                   reported_parity_pct:    (.@ env0 reported_parity_pct)
                   reported_drift_ppm:     (.@ env0 reported_drift_ppm)
                   policy_json:            pjs
                   content_digest:         ""))
         (senv (validate FederatedChampionEnvelope
                         (.o schema_version:         (.@ tmp schema_version)
                             source_peer_id:         attacker-peer
                             domain:                 (.@ tmp domain)
                             target_id:              (.@ tmp target_id)
                             generation:             (.@ tmp generation)
                             policy_name:            (.@ tmp policy_name)
                             parent_policy_name:     (.@ tmp parent_policy_name)
                             origin:                 (.@ tmp origin)
                             reported_speedup_milli: (.@ tmp reported_speedup_milli)
                             reported_accept_pct:    (.@ tmp reported_accept_pct)
                             reported_parity_pct:    (.@ tmp reported_parity_pct)
                             reported_drift_ppm:     (.@ tmp reported_drift_ppm)
                             policy_json:            pjs
                             content_digest:         (federated-envelope-digest tmp))))
         (bdig (federated-bundle-digest (.@ base-bundle bundle_version)
                                        attacker-peer
                                        (.@ base-bundle domain)
                                        (list senv))))
    (validate FederatedGossipBundle
              (.o bundle_version: (.@ base-bundle bundle_version)
                  source_peer_id: attacker-peer
                  domain:         (.@ base-bundle domain)
                  envelopes:      (list senv)
                  bundle_digest:  bdig))))

(def (run-suite!)
  ;; 1. Verify `EvolvablePeerScoringPolicy.` SRFI-226 frozen-slot sealing + evolution
  (let-values (((ok-qb _1 r1 s1)
                (evolution-derive-checked-child
                  EvolvablePeerScoringPolicy. (%mk-hash '(("quarantine_blocks_stage_zero" . #f)))))
               ((ok-ms _2 r2 s2)
                (evolution-derive-checked-child
                  EvolvablePeerScoringPolicy. (%mk-hash '(("min_smuggle_penalty" . 1)))))
               ((ok-un _3 r3 s3)
                (evolution-derive-checked-child
                  EvolvablePeerScoringPolicy. (%mk-hash '(("rogue_override" . 1))))))
    (must (and (not ok-qb) s1) "Must seal quarantine_blocks_stage_zero" r1)
    (must (and (not ok-ms) s2) "Must seal min_smuggle_penalty" r2)
    (must (and (not ok-un) s3) "Must reject undeclared slot" r3))

  (let-values (((ssum schamp _shist)
                (gossip-run-scoring-policy-evolution!
                  snapshot-path: "/tmp/runtime_gossip_scoring_champ.json")))
    (must (>= (.@ ssum sealed_slot_rejects) 1) "Scoring policy sealed rejects >= 1")
    (must (= (.@ ssum rollback_bytes) 0) "Scoring policy rollback_bytes == 0")

    ;; 2. Create Peer A ("cluster-alpha") & Peer B ("cluster-beta") registries + overlays
    (let* ((targets (list (cons "ring-fast" EvolvableRoutingPolicy.)
                          (cons "ring-safe" EvolvableRoutingPolicy.)))
           (reg-a   (make-lineage-registry "ensemble-routing" RoutingPolicySpec targets
                      manifest-path: "/tmp/gossip_scoring_peer_a.json"))
           (reg-b   (make-lineage-registry "ensemble-routing" RoutingPolicySpec targets
                      manifest-path: "/tmp/gossip_scoring_peer_b.json"))
           (ov-a    (make-ensemble-overlay reg-a
                      node-id: "peer-alpha"
                      subcluster-id: "cluster-alpha"))
           (ov-b    (make-ensemble-overlay reg-b
                      node-id: "peer-beta"
                      subcluster-id: "cluster-beta"))
           (ledger  (make-peer-score-ledger local-peer-id: "peer-beta"
                                            scoring-policy: schamp)))
      ;; Promote two stronger champions on Peer A
      (let-values (((ok-a1 c-a1 _r1 _s1)
                    (evolution-derive-checked-child
                      EvolvableRoutingPolicy.
                      (%mk-hash '(("policy_name" . "alpha-fast-g1")
                                  ("batch_window" . 24)
                                  ("spec_depth" . 4)))))
                   ((ok-a2 c-a2 _r2 _s2)
                    (evolution-derive-checked-child
                      EvolvableRoutingPolicy.
                      (%mk-hash '(("policy_name" . "alpha-safe-g1")
                                  ("batch_window" . 16)
                                  ("spec_depth" . 3))))))
        (must (and ok-a1 ok-a2) "Peer A valid children derived")
        (lineage-registry-record-promotion! reg-a "ring-fast" c-a1
          origin: "local-evolve"
          speedup-milli: 2840 accept-pct: 92 parity-pct: 100 drift-ppm: 0)
        (lineage-registry-record-promotion! reg-a "ring-safe" c-a2
          origin: "local-evolve"
          speedup-milli: 2400 accept-pct: 89 parity-pct: 100 drift-ppm: 0)

        (let* ((ihave-a  (gossip-build-ihave-summary ov-a))
               (bundle-a (ensemble-export-gossip ov-a))
               (smug-b   (forge-smuggle-bundle bundle-a "byzantine-mallory")))
          (must (= (.@ ihave-a key_count) 2) "Peer A advertises 2 content keys")

          (let-values (((oracle-b get-calls) (make-local-oracle)))
            ;; 3. Red-Team Byzantine attack from Mallory -> Stage 2 reject -> QUARANTINE
            (let ((r-atk (gossip-receive-scored!
                           ov-b ledger smug-b "cluster-beta" oracle-b
                           source-peer-id: "byzantine-mallory")))
              (must (string=? (.@ r-atk stage_reached) "stage-two-frozen-seal") "Smuggle caught at Stage 2")
              (must (string=? (.@ r-atk peer_state_after) "quarantined") "Mallory quarantined immediately")
              (must (string=? (.@ r-atk mesh_action) "prune") "Mallory triggers PRUNE")
              (must (= (.@ r-atk srfi_rollback_bytes) 0) "Zero rollback bytes"))

            ;; 4. Flood from quarantined Mallory -> Stage -1 `0 B` drop BEFORE oracle!
            (let ((calls-before (get-calls)))
              (for-each
                (lambda (_w)
                  (let ((rf (gossip-receive-scored!
                              ov-b ledger smug-b "cluster-beta" oracle-b
                              source-peer-id: "byzantine-mallory")))
                    (must (string=? (.@ rf stage_reached) "stage-minus-one-quarantine") "Dropped at Stage -1")
                    (must (.@ rf quarantined_drop) "quarantined_drop == #t")
                    (must (string=? (.@ rf mesh_action) "quarantine-drop") "mesh_action == quarantine-drop")
                    (must (= (.@ rf srfi_rollback_bytes) 0) "Stage -1 0 B rollback")))
                '(1 2))
              (must (= (get-calls) calls-before) "Stage -1 MUST spend 0 oracle calls on flood!"))

            ;; 5. Lazy `IHave -> IWant -> Delta` across explicit cross-subcluster bridge
            (let* ((iw1     (gossip-compute-iwant ov-b ihave-a))
                   (delta1  (gossip-export-iwant-delta ov-a iw1)))
              (must (= (.@ iw1 missing_count) 2) "Round 1 IWant finds 2 missing keys")
              (must (= (length (.@ delta1 envelopes)) 2) "Round 1 delta has 2 envelopes")

              ;; Unbridged foreign cluster MUST still block at Stage 0
              (let ((r-blk (gossip-receive-scored!
                             ov-b ledger delta1 "cluster-alpha" oracle-b
                             source-peer-id: "peer-alpha")))
                (must (string=? (.@ r-blk stage_reached) "stage-zero-overlay") "Unbridged blocked at Stage 0")
                (must (= (.@ r-blk promoted_count) 0) "Unbridged promotes 0"))

              ;; Open explicit bridge "cluster-beta" <- "cluster-alpha"
              (let ((tr (ensemble-bridge-subclusters! ov-b "cluster-alpha" #t)))
                (must (.@ tr ok) "Explicit bridge opened"))

              ;; Deliver delta across explicit bridge -> Stage 3 promote + GRAFT!
              (let ((r-ok (gossip-receive-scored!
                            ov-b ledger delta1 "cluster-alpha" oracle-b
                            source-peer-id: "peer-alpha"
                            require-dominance?: #f)))
                (must (string=? (.@ r-ok stage_reached) "stage-three-promoted") "Bridged delta promoted")
                (must (= (.@ r-ok promoted_count) 2) "Both champions promoted")
                (must (string=? (.@ r-ok mesh_action) "graft") "Honest peer GRAFTed")
                (must (> (.@ r-ok peer_score_after) 0) "Honest peer score > 0"))

              ;; Round 2 `IHave -> IWant`: 0 missing keys, 0 redundant envelopes!
              (let* ((iw2    (gossip-compute-iwant ov-b ihave-a))
                     (delta2 (gossip-export-iwant-delta ov-a iw2))
                     (snap   (gossip-ledger-snapshot ledger)))
                (must (= (.@ iw2 missing_count) 0) "Round 2 missing_count == 0")
                (must (= (.@ iw2 already_synced_count) 2) "Round 2 already_synced_count == 2")
                (must (= (length (.@ delta2 envelopes)) 0) "Round 2 redundant envelopes == 0")
                (must (= (.@ snap quarantined_peers) 1) "1 quarantined peer")
                (must (= (.@ snap stage_minus_one_drops_total) 2) "2 Stage -1 flood drops")
                (must (= (.@ snap graft_actions_total) 1) "1 GRAFT action")
                (must (= (.@ snap prune_actions_total) 1) "1 PRUNE action")
                (displayln "[EVOLUTION-GOSSIP-SCORING] OK"
                           " | scoring_pol=" (.@ schamp policy_name)
                           " | sealed_rej=" (.@ ssum sealed_slot_rejects)
                           " | quarantined=" (.@ snap quarantined_peers)
                           " | stage_m1_drops=" (.@ snap stage_minus_one_drops_total)
                           " | iwant_r1=" (.@ iw1 missing_count)
                           " | iwant_r2=" (.@ iw2 missing_count)
                           " | delta_r2_envs=" (length (.@ delta2 envelopes))
                           " | graft=" (.@ snap graft_actions_total)
                           " | prune=" (.@ snap prune_actions_total)
                           " | rb_bytes=0")))))))))

(run-suite!)
