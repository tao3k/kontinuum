;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/interface
;;; Module:    Runtime.Jepa (Independent Joint-Embedding World & Duplex Framework)
;;;
;;; First-Class Yuanxu Runtime Framework Module (`(jepa)` in `init.ss`):
;;;   - `quotient-manifold`: Dual-mode latent projection (`Ordered-Spine + SI-Plasticity`
;;;     default + pluggable `TrainedJepaCartridgeProto.`), energy metric, 5-lane `FWHT`
;;;     sketch, and `SRFI-226` Single-Flight continuation quotient coalescer (`O(K) -> O(U)`).
;;;   - `selective-discharge`: Causal demand elimination (`0` GPU wakes), fail-closed
;;;     neuro-symbolic discontinuity gate (`0-ULP`), `L0` Morphism graduation, `< 20 ns`
;;;     `LeanPoo.FFI` 4D Strict Pareto evolution, and open `JepaGrammarSynthesizerPort.`.
;;;   - `duplex-provenance`: Zero-GC immortal `still-byte-ring` differential `FWHT`
;;;     ingress, live `:gerbil-ascent` multi-hop transitive `DRed` provenance firewall,
;;;     `< 8 ms` `SRFI-226` micro-quantum preemption, and declarative POO typed actions.
;;;
;;; Strictly ZERO sibling `runtime/*` imports, ZERO `server/` imports, ZERO C/FFI.

(import (only-in :clan/poo/object .def .o .mix)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "world-contracts.ss" wc.)
        (prefix-in "speculative-causal-contracts.ss" scc.)
        (prefix-in "quotient-manifold.ss" qm.)
        (prefix-in "selective-discharge.ss" sd.)
        (prefix-in "duplex-provenance.ss" dp.)
        (prefix-in "action-rollout-planner.ss" arp.)
        (prefix-in "duplex-session.ss" ds.)
        (prefix-in "hierarchical-plastic-world.ss" hpw.)
        (prefix-in "speculative-draft-quotient.ss" sdq.)
        (prefix-in "causal-premise-rollout.ss" cpr.)
        (prefix-in "pyramidal-landmark-tree.ss" plt.)
        (prefix-in "closed-loop-epoch-contracts.ss" clec.))

(export Jepa)

(.def Jepa
  identity: 'jepa
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.jepa
          kontinuum.cap.jepa-continuation-quotient-world
          kontinuum.cap.jepa-selective-epistemic-discharge
          kontinuum.cap.jepa-duplex-provenance-firewall
          kontinuum.cap.jepa-multi-horizon-action-planner
          kontinuum.cap.jepa-hierarchical-plastic-world
          kontinuum.cap.jepa-speculative-draft-quotient
          kontinuum.cap.jepa-causal-pyramidal-world-memory
          kontinuum.assurance.conformal-risk-semiring)
  core:
  (.o admissions: (.o)
      scope-contract: JepaScopeType
      exports:
      (.mix
        (export-impl-slots wc.
          TrainedJepaCartridgeProto.
          JointEmbeddingWorldContractMixin.)
        (export-impl-slots scc.
          JepaSpeculativeCascadeContractMixin.
          JepaCausalPyramidalMemoryContractMixin.)
        (export-impl-slots qm.
          JepaWorldFrameworkProto.
          JepaTelemetryCollector.
          jepa-framework-metrics
          reset-jepa-framework-metrics!
          create-jepa-world-runtime
          jepa-world-attach-cartridge!
          jepa-world-attach-dred-hook!
          jepa-world-project-latent
          jepa-world-energy-distance-milli
          jepa-world-compute-fwht-lanes
          jepa-world-compute-universal-fwht-lanes
          jepa-world-coalesce-continuations!
          jepa-world-coalesce-staged-continuations!)
        (export-impl-slots sd.
          JepaGrammarSynthesizerPort.
          jepa-pareto-vector-admissible?
          jepa-pareto-strictly-better?
          jepa-world-step-or-eliminate!
          create-jepa-turn-graduator
          jepa-execute-graduating-turn!
          jepa-world-evaluate-pareto-ladder)
        (export-impl-slots dp.
          ClickDesktopTargetAction.
          TypeStructuredTextAction.
          EditWorkspaceAstAction.
          ExecutePrivilegedSystemAction.
          create-jepa-ascent-provenance-engine
          jepa-ascent-record-fact!
          jepa-ascent-record-derivation!
          jepa-ascent-bind-clause-fact!
          jepa-ascent-endorse-clause!
          jepa-ascent-retract-fact!
          jepa-ascent-clause-unendorsed-tainted?
          jepa-ascent-clause-dred-retracted?
          jepa-duplex-ingest-differential-frame!
          jepa-duplex-ingest-ring-frame!
          jepa-duplex-preempt-and-rollback!
          jepa-duplex-dispatch-action!
          jepa-duplex-resume-approved-action!
          jepa-duplex-reject-suspended-action!)
        (export-impl-slots arp.
          jepa-world-predict-next-latent
          jepa-plan-multi-horizon-actions!)
        (export-impl-slots ds.
          create-jepa-duplex-session
          create-jepa-duplex-session-registry
          reset-jepa-duplex-session-registry!
          resolve-jepa-duplex-session!
          jepa-session-park-or-dispatch-action!
          jepa-session-resume-approval!
          jepa-session-reject-approval!
          jepa-session-has-pending-approval?
          jepa-session-stationary-frame?
          jepa-session-l0-morphism-warm?)
        (export-impl-slots hpw.
          jepa-adapt-world-predictor-cone!
          jepa-consolidate-world-predictor-cone!
          jepa-plan-hierarchical-actions!
          jepa-export-universal-subgoal-capsule
          jepa-import-universal-subgoal-capsule!
          jepa-lookup-universal-subgoal-capsule)
        (export-impl-slots sdq.
          JepaSpeculativeCascadeProto.
          JepaSpeculativeTelemetryCollector.
          jepa-speculative-metrics
          reset-jepa-speculative-metrics!
          jepa-score-speculative-draft-trajectory
          jepa-coalesce-speculative-draft-branches!)
        (export-impl-slots cpr.
          JepaCausalPyramidalMemoryProto.
          jepa-causal-pyramidal-metrics
          reset-jepa-causal-pyramidal-metrics!
          jepa-plan-causal-premise-gated-actions!
          jepa-adapt-contrastive-causal-cone!)
        (export-impl-slots plt.
          jepa-world-compute-fwht-box-coords
          jepa-make-subgoal-landmark
          jepa-landmark-pyramid-build
          jepa-landmark-pyramid-append
          jepa-landmark-pyramid-tombstone
          jepa-landmark-pyramid-route)
        (export-impl-slots clec.
          JepaClosedLoopEpochContractMixin.
          JepaClosedLoopEpochProto.
          jepa-closed-loop-epoch-contract-valid?
          jepa-closed-loop-epoch-metrics
          reset-jepa-closed-loop-epoch-metrics!
          create-jepa-causal-epoch-fence
          jepa-epoch-fence-clause-retracted?
          jepa-epoch-fence-advance-retraction!
          jepa-epoch-fence-worker-fresh?
          jepa-score-worker-pyramidal-landmark-affinity
          jepa-recertify-closed-loop-epoch-policy!)))
  features: (.o))
