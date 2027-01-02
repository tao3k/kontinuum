;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Atomic Lean-Scheme C-ABI Equivalence PBT & Coupled End-to-End Plane Suite:
;;; Unified Dual-Timescale Loop-Graph EDVM & Epistemic Evolution (12 laws: 172..183).
;;; (`t/yanxu/Runtime/lean-equivalence/unified-loop-graph-epistemic-evolution-oracle-test.ss`)

(declare (block) (standard-bindings) (extended-bindings))

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        :tao3k/kontinuum/reasoning/temporal-causality/unified-loop-graph-governor
        :tao3k/kontinuum/runtime/edvm/unified-latent-loop-laws
        :tao3k/kontinuum/runtime/inference-context/features/reasoning-causality/dual-sedimentation-and-lease-protocol
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/unified-dual-timescale-plane
        (only-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/objects
                 EpistemicControlExports))

(export unified-loop-graph-epistemic-evolution-oracle-test
        step-unified-loop-graph-oracle!)

(def (step-unified-loop-graph-oracle! rng chk!)
  ;; Law 172: `kont_eq_ulge_latent_loop_verdict`
  (let ((rk   (oracle-pick! rng '#(0 1 2 3)))
        (ta?  (oracle-bool! rng))
        (env? (oracle-bool! rng))
        (si   (oracle-next! rng 8))
        (mx   (oracle-pick! rng '#(1 2 4 6 8)))
        (lh   (oracle-pick! rng '#(0 500 850 900 901 1400 2200)))
        (cf   (oracle-pick! rng '#(0 600 900 1200)))
        (cyc? (oracle-bool! rng))
        (sc   (oracle-pick! rng '#(0 10 18 40 120)))
        (tc   (oracle-pick! rng '#(0 50 120 300)))
        (ca   (oracle-next! rng 10))
        (mg   (oracle-next! rng 6))
        (bw   (oracle-pick! rng '#(0 4 8 16))))
    (chk! "kont_eq_ulge_latent_loop_verdict"
          (latent-loop-verdict->code
            (decide-latent-loop-verdict rk ta? env? si mx lh cf cyc? sc tc ca mg bw))
          rk ta? env? si mx lh cf cyc? sc tc ca mg bw))

  ;; Law 173: `kont_eq_ulge_bellman_continue`
  (let ((sc (oracle-pick! rng '#(0 1 18 45 120 500)))
        (tc (oracle-pick! rng '#(0 10 120 250 1000)))
        (ca (oracle-next! rng 12))
        (mg (oracle-next! rng 8))
        (bw (oracle-pick! rng '#(0 4 8 12 16))))
    (chk! "kont_eq_ulge_bellman_continue"
          (bellman-continue-predicate? sc tc ca mg bw)
          sc tc ca mg bw))

  ;; Law 174: `kont_eq_ulge_spine_subdepth_moe_layers`
  (let ((rk   (oracle-pick! rng '#(0 1 2 3)))
        (tl   (oracle-pick! rng '#(4 16 30 48)))
        (el   (oracle-pick! rng '#(0 1 8 18 30 48)))
        (lh   (oracle-pick! rng '#(0 400 750 751 1200)))
        (mc   (oracle-pick! rng '#(500 750 900)))
        (mg   (oracle-pick! rng '#(0 800 1200 1500 2400)))
        (mmg  (oracle-pick! rng '#(800 1200 1600))))
    (chk! "kont_eq_ulge_spine_subdepth_moe_layers"
          (spine-preserving-moe-layers rk tl el lh mc mg mmg)
          rk tl el lh mc mg mmg))

  ;; Law 175: `kont_eq_ulge_unified_epistemic_halt`
  (let ((gh?  (oracle-bool! rng))
        (adm? (oracle-bool! rng))
        (gd?  (oracle-bool! rng))
        (scc? (oracle-bool! rng))
        (tc?  (oracle-bool! rng))
        (cyc? (oracle-bool! rng))
        (cl?  (oracle-bool! rng))
        (inf? (oracle-bool! rng))
        (pl?  (oracle-bool! rng))
        (hb?  (oracle-bool! rng))
        (rd   (oracle-next! rng 4))
        (dc   (oracle-next! rng 5))
        (mdc  (oracle-pick! rng '#(0 1 2 3 4)))
        (voi? (oracle-bool! rng))
        (rsh  (oracle-next! rng 4))
        (es   (oracle-next! rng 8))
        (efc  (oracle-pick! rng '#(0 2 4 6 8))))
    (chk! "kont_eq_ulge_unified_epistemic_halt"
          (unified-halt-action->code
            (decide-unified-epistemic-halt
              (make-unified-halt-inputs
                gh? adm? gd? scc? tc? cyc? cl? inf? pl? hb?
                rd dc mdc voi? rsh es efc)))
          gh? adm? gd? scc? tc? cyc? cl? inf? pl? hb?
          rd dc mdc voi? rsh es efc))

  ;; Law 176: `kont_eq_ulge_evolution_voi_continue`
  (let ((vg (oracle-pick! rng '#(0 50 150 400 1200 5000)))
        (bc (oracle-pick! rng '#(0 20 100 300)))
        (pu (oracle-pick! rng '#(0 1 5 20)))
        (du (oracle-pick! rng '#(0 1 10 50)))
        (pt (oracle-pick! rng '#(0 10 100 500)))
        (ct (oracle-pick! rng '#(0 10 100 600)))
        (gt (oracle-pick! rng '#(0 4 20 100))))
    (chk! "kont_eq_ulge_evolution_voi_continue"
          (evolution-voi-continue? vg bc pu du pt ct gt)
          vg bc pu du pt ct gt))

  ;; Law 177: `kont_eq_ulge_depth_hysteresis_regime`
  (let ((h (oracle-pick! rng '#(0 300 600 675 676 900 1349 1350 1800)))
        (f (oracle-pick! rng '#(0 400 800 900 1200))))
    (chk! "kont_eq_ulge_depth_hysteresis_regime"
          (depth-hysteresis-regime h f)
          h f))

  ;; Law 178: `kont_eq_ulge_context_evidence_admitted`
  (let ((mbp  (oracle-pick! rng '#(0 1000 1499 1500 2200)))
        (mmbp (oracle-pick! rng '#(0 1200 1500 2000)))
        (pid  (oracle-next! rng 4))
        (eid  (oracle-next! rng 4))
        (defs (oracle-next! rng 3))
        (ti?  (oracle-bool! rng))
        (ie?  (oracle-bool! rng)))
    (chk! "kont_eq_ulge_context_evidence_admitted"
          (context-evidence-admitted? mbp mmbp pid eid defs ti? ie?)
          mbp mmbp pid eid defs ti? ie?))

  ;; Law 179: `kont_eq_ulge_l0_crystal_hit_admissible`
  (let ((cr? (oracle-bool! rng))
        (ta? (oracle-bool! rng))
        (cde (oracle-next! rng 4))
        (lde (oracle-next! rng 4))
        (cpe (oracle-next! rng 4))
        (lpe (oracle-next! rng 4))
        (rk  (oracle-next! rng 4)))
    (chk! "kont_eq_ulge_l0_crystal_hit_admissible"
          (l0-crystal-hit-admissible? cr? ta? cde lde cpe lpe rk)
          cr? ta? cde lde cpe lpe rk))

  ;; Law 180: `kont_eq_ulge_dual_sediment_auth`
  (let ((ph  (oracle-next! rng 4))
        (he  (oracle-next! rng 6))
        (de  (oracle-next! rng 4))
        (sde (oracle-next! rng 4))
        (rk  (oracle-next! rng 4))
        (ta? (oracle-bool! rng))
        (st? (oracle-bool! rng))
        (lo? (oracle-bool! rng))
        (lc? (oracle-bool! rng))
        (ev  (oracle-next! rng 6)))
    (def state (make-dual-sediment-state
                 (saga-phase-code->symbol ph) he de sde rk ta? st? lo? lc?))
    (chk! "kont_eq_ulge_dual_sediment_auth"
          (dual-sediment-auth? state (dual-sediment-event-code->symbol ev))
          ph he de sde rk ta? st? lo? lc? ev))

  ;; Law 181: `kont_eq_ulge_bitemporal_lease_auth`
  (let ((lt  (oracle-next! rng 12))
        (at  (oracle-next! rng 12))
        (de  (oracle-next! rng 4))
        (pg? (oracle-bool! rng))
        (sb  (oracle-next! rng 4))
        (evc (oracle-next! rng 3))
        (a0  (oracle-next! rng 16))
        (a1  (oracle-next! rng 8)))
    (def state (make-bitemporal-lease-state lt at de pg? sb))
    (def ev (match evc
              (0 ['advance-clocks a0 a1])
              (1 ['execute-sub-branch a0 a1])
              (else 'revoke-parent-and-bump-dred)))
    (chk! "kont_eq_ulge_bitemporal_lease_auth"
          (bitemporal-lease-auth? state ev)
          lt at de pg? sb evc a0 a1))

  ;; Law 182: `kont_eq_ulge_conformal_risk_admit`
  (let ((tc (oracle-pick! rng '#(0 50 105 200)))
        (ar (oracle-pick! rng '#(0 40 65 105 150)))
        (sc (oracle-next! rng 5))
        (sr (oracle-pick! rng '#(0 15 40 55 120))))
    (chk! "kont_eq_ulge_conformal_risk_admit"
          (conformal-risk-ledger-admit? (make-conformal-risk-ledger tc ar sc) sr)
          tc ar sc sr))

  ;; Law 183: `kont_eq_ulge_verifier_quorum_admitted`
  (let ((mask (oracle-next! rng 64)))
    (chk! "kont_eq_ulge_verifier_quorum_admitted"
          (verifier-principal-mask-admitted? mask)
          mask)))

(register-lean-equivalence-suite!
  'unified-loop-graph-epistemic-evolution 12 step-unified-loop-graph-oracle!)

(def unified-loop-graph-epistemic-evolution-oracle-test
  (test-suite "Lean-Scheme C-ABI Oracle & End-to-End Plane: Unified Loop-Graph EDVM"
    (test-case "12 laws x 10,000 samples match Lean 4 DomainEquivalenceOracle (0 drift)"
      (dock-formal-proof-kernel-capability!)
      (when (or (lean-oracle-available? "kont_eq_ulge_latent_loop_verdict")
                (getenv "KONTINUUM_REQUIRE_LEAN_ORACLE" #f))
        (check-lean-equivalence-suite!
          'unified-loop-graph-epistemic-evolution 12 step-unified-loop-graph-oracle! 10000)))

    (test-case "Coupled Macro x Micro plane enforces coordinate lock, split-stage risk, PivotSaga, lease & AR01/AR05 quorum"
      (reset-unified-dual-timescale-metrics!)
      ;; Server CLOS-MOP wiring check: `EpistemicControlExports` exposes `UnifiedDualTimescalePlane.`
      (check (eq? (.@ EpistemicControlExports dual-timescale-plane)
                  UnifiedDualTimescalePlane.)
             => #t)

      (def st0 (create-dual-timescale-plane-state
                 tau-cert: 105 max-det-consec: 2 cert-rank: 0 dred-epoch: 0 plast-epoch: 0))
      (check (dual-timescale-plane-invariant-ok? st0) => #t)

      ;; 1. Macro synthesis hole + Bellman continuation -> coordinate-frozen micro step (`0` drift)
      (def synth-in (make-unified-halt-inputs
                      #t #t #f #f #t #f #f #f #f #f 0 0 2 #f 1 0 4))
      (def r1 (dual-timescale-plane-step!
                st0 synth-in
                stage-risk: 65 live-h-mbits: 1400 calm-floor-mbits: 900
                step-cost: 18 total-cost: 120 cur-acc: 2 marg-gain: 2 blk-width: 8))
      (using (r1 :- dual-timescale-step-receipt)
        (check r1.macro-action => 'dispatch-synthesis-hole)
        (check r1.micro-verdict => 'continue-latent)
        (check r1.hysteresis-regime => +depth-hysteresis-escalate+)
        (check r1.risk-admitted? => #t)
        (using (s1 r1.next-state :- dual-timescale-plane-state)
          (check (latent-coords-locked? s1.coords) => #t)
          (check (latent-coord-state-kv-pos s1.coords) => 0)

          ;; 2. Split-stage conformal risk bypass (`65 + 55 = 120 > 105`) blocked fail-closed!
          (using (r-split (dual-timescale-plane-step! s1 synth-in stage-risk: 55)
                          :- dual-timescale-step-receipt)
            (check r-split.risk-admitted? => #f)
            (check r-split.macro-action => 'halt-conformal-risk-cap)
            (check r-split.neural-waves-used => 0))

          ;; 3. Legitimate second stage (`65 + 40 = 105 <= 105`) with limit-cycle -> ContextTrunk lease
          (using (r2 (dual-timescale-plane-step!
                       s1 synth-in
                       stage-risk: 40 live-h-mbits: 1500 calm-floor-mbits: 900
                       cycle-detected?: #t trunk-lease-expiry: 10)
                     :- dual-timescale-step-receipt)
            (check r2.micro-verdict => 'bifurcate-context-trunk)
            (check r2.trunk-fork-granted? => #t)
            (using (s2 r2.next-state :- dual-timescale-plane-state)
              (check (bitemporal-lease-state-active-sub-branches s2.trunk-lease) => 1)
              (check (dual-timescale-plane-invariant-ok? s2) => #t)

              ;; 4. Three-phase atomic `PivotSaga` dual sedimentation (`OrgIndex` + `L0` crystal)
              (let-values (((ok-sed st-sed) (dual-timescale-plane-sediment-crystal! s2)))
                (check ok-sed => #t)
                (using (st-sed :- dual-timescale-plane-state)
                  (check st-sed.crystallized-l0? => #t)
                  (check (dual-timescale-plane-invariant-ok? st-sed) => #t)

                  ;; Half-sedimentation attempt (`seal` directly from `compensable`) suppressed fail-closed!
                  (let-values (((bad-ok? _st) (dual-sediment-monitor-step
                                                (dual-sediment-init 0 0) 'seal-neural-l0-crystal)))
                    (check bad-ok? => #f))

                  ;; 5. DReD reopen: bumps epoch, revokes parent lease (0 zombies!), decrystallizes L0,
                  ;;    resets epoch-steps, preserves orthogonal memory while excising culprits.
                  (def st-with-mem
                    (make-dual-timescale-plane-state
                      st-sed.coords st-sed.det-sched st-sed.risk-ledger st-sed.sediment-saga
                      st-sed.trunk-lease (make-dual-memory-partition 7 3 12 5)
                      st-sed.dred-epoch st-sed.plasticity-epoch
                      st-sed.crystal-dred-epoch st-sed.crystal-plast-epoch
                      st-sed.epoch-steps st-sed.cert-rank st-sed.tainted? st-sed.crystallized-l0?
                      st-sed.promoted-count))
                  (using (st-reopen (dual-timescale-plane-dred-reopen! st-with-mem)
                                    :- dual-timescale-plane-state)
                    (check st-reopen.dred-epoch => 1)
                    (check st-reopen.crystallized-l0? => #f)
                    (check st-reopen.epoch-steps => 0)
                    (check (bitemporal-lease-state-parent-grant-active? st-reopen.trunk-lease) => #f)
                    (check (bitemporal-lease-state-active-sub-branches st-reopen.trunk-lease) => 0)
                    (check (dual-memory-partition-orth-lemmas st-reopen.memory-partition) => 7)
                    (check (dual-memory-partition-culprit-lemmas st-reopen.memory-partition) => 0)
                    (check (dual-memory-partition-orth-kv-slabs st-reopen.memory-partition) => 12)
                    (check (dual-memory-partition-culprit-kv-slabs st-reopen.memory-partition) => 0)
                    (check (dual-timescale-plane-invariant-ok? st-reopen) => #t)

                    ;; 6. AR01/AR05 Deterministic-Verifier Weighted Quorum
                    (let-values (((ai-ok? _) (dual-timescale-plane-graduate!
                                               st-reopen '(ai-proposer llm-judge lean-poo-kernel)))
                                 ((q-ok? st-grad) (dual-timescale-plane-graduate!
                                                    st-reopen '(lean-poo-kernel quint-bmc-model-checker))))
                      (check ai-ok? => #f)
                      (check q-ok? => #t)
                      (check (dual-timescale-plane-state-promoted-count st-grad) => 1))))))))))))
