;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/features/model-orchestration/objects
;;; Yuanxu Feature Refinement for `(edvm +model-orchestration)` (`< 200 LOC`).
;;; Composes higher-level EDVM model-orchestration & white-box thinking sessions
;;; strictly ABOVE `inference-engine`, `emmu-kv`, and `wavefront` (`0` core DAG cycles).

(import (only-in :clan/poo/object .o .mix object? force-object)
        :tao3k/kontinuum/compiler/abi/interface-macro
        (prefix-in "../../thinking-session.ss" ths.)
        (prefix-in "../../gguf-real-submodel.ss" grs.)
        (prefix-in "../../open-weight-leverage.ss" owl.)
        (prefix-in "../../hessian-eora-calibration.ss" hec.)
        (prefix-in "../../whitebox-leverage-compiler.ss" wbl.)
        (prefix-in "../../l0-motif-distiller.ss" l0d.)
        (prefix-in "../../two-sided-spacetime.ss" tsp.)
        (prefix-in "../../cartridge-graduation.ss" cgr.)
        (prefix-in "../../conformal-spacetime-governor.ss" csg.)
        (prefix-in "../../actor-epistemic-mesh.ss" aem.)
        (prefix-in "../../duplex-epistemic-director.ss" ded.)
        (prefix-in "../../self-accelerating-session.ss" sas.)
        (prefix-in "../../federated-async-refinement-mesh.ss" frm.)
        (prefix-in "../../jepa-actor-lookahead-mesh.ss" jam.)
        (prefix-in "../../jepa-crystal-federation.ss" jcf.)
        (prefix-in "../../speculative-epistemic-tree.ss" set.)
        (prefix-in "../../jepa-causal-landmark-session.ss" jcl.)
        (prefix-in "../../jepa-closed-loop-speculative-plasticity.ss" clsp.))

(export EdvmModelOrchestrationSlots
        EdvmModelOrchestrationExports
        EnableEdvmModelOrchestration
        EnableFeature)

(def EdvmModelOrchestrationSlots
  (force-object
    (.mix
      (export-impl-slots ths.
        create-edvm-thinking-policy create-edvm-thinking-session
        edvm-thinking-enter-think! edvm-thinking-open-clause!
        edvm-thinking-switch-clause! edvm-thinking-observe-step!
        edvm-thinking-observe-logits! edvm-thinking-prewarm-clause-priors!
        create-precision-tier-policy create-precision-tier-state
        edvm-logits-entropy-and-margin/cell! edvm-precision-gate-step!
        edvm-thinking-refute-clause! edvm-thinking-close-and-fold!
        edvm-thinking-set-audit-view! edvm-thinking-session-stats
        edvm-thinking-session-metrics reset-edvm-thinking-session-metrics!)
      (export-impl-slots grs.
        gguf-tensor-slice-admissible? gguf-read-real-matrix-slice
        gguf-read-real-expert-triad gguf-measure-real-expert-elastic-fidelity
        gguf-hydrate-real-gqa-moe-submodel gguf-load-real-routing-sediment)
      (export-impl-slots owl.
        OpenWeightLeverageProto. edvm-measure-matrix-q2-residual-sq
        edvm-waterfill-eora-ranks edvm-calibrate-open-weight-sgpt-cutoff
        edvm-profile-open-weight-model edvm-synthesize-open-weight-dynamic-config
        edvm-apply-open-weight-dynamic-config! edvm-recertify-open-weight-dynamic-config!)
      (export-impl-slots hec.
        HessianEoraCalibrationProto. edvm-hessian-eora-output-error-sq
        fit-eora-hessian-residual! edvm-collect-open-weight-layer-activations
        edvm-calibrate-store-hessian-eora!)
      (export-impl-slots tsp.
        EdvmTwoSidedSpacetimeProto. edvm-estimate-logits-shannon-stats
        edvm-spine-preserving-subdepth-admissible? edvm-run-neural-latent-loop!
        edvm-step-spine-preserving-subdepth! edvm-compare-subdepth-vs-naive-layerskip!
        two-sided-spacetime-metrics reset-two-sided-spacetime-metrics!)
      (export-impl-slots cgr.
        EdvmHeterogeneousCartridgeProto. edvm-emit-neural-lemma-cartridge!
        edvm-attempt-cross-arch-isomorphic-cut! edvm-graduate-cartridge-to-peer!
        edvm-revoke-graduated-clause-dred! edvm-recertify-spacetime-cartridge-policy!
        cartridge-graduation-metrics reset-cartridge-graduation-metrics!)
      (export-impl-slots csg.
        EdvmConformalSpacetimeGovernorProto. conformal-spacetime-metrics
        reset-conformal-spacetime-metrics! create-conformal-spacetime-governor
        conformal-spacetime-reset-ledger! conformal-spacetime-ledger-conserved?
        conformal-spacetime-audit-base-core-invariance conformal-spacetime-admit-lossy-stage!
        conformal-spacetime-step-wave! conformal-spacetime-recertify-policy!)
      (export-impl-slots aem.
        EdvmActorEpistemicMeshProto. actor-epistemic-mesh-metrics
        reset-actor-epistemic-mesh-metrics! make-actor-epistemic-task-spec
        edvm-run-actor-epistemic-mesh! edvm-verify-actor-mesh-vs-serial-0ulp!)
      (export-impl-slots ded.
        EdvmDuplexEpistemicDirectorProto. duplex-epistemic-director-metrics
        reset-duplex-epistemic-director-metrics! create-duplex-epistemic-director
        duplex-director-register-peer-revocation-hook! duplex-director-step-turn!
        duplex-director-preempt-barge-in! duplex-director-graduate-untainted-cartridge!
        duplex-director-recertify-policy!)
      (export-impl-slots sas.
        EdvmSelfAcceleratingSessionProto. self-accelerating-session-metrics
        reset-self-accelerating-session-metrics! create-self-accelerating-session
        self-accelerating-session-lookup-crystal self-accelerating-session-step!
        self-accelerating-session-retract-premise! self-accelerating-session-monotonic-staircase?
        self-accelerating-session-recertify-policy!)
      (export-impl-slots frm.
        EdvmFederatedAsyncRefinementMeshProto. federated-refinement-mesh-metrics
        reset-federated-refinement-mesh-metrics! edvm-matrix-frobenius-sq-err
        edvm-run-concurrent-async-eora-refinement! edvm-run-federated-split-merkle-and-byzantine-handoff!
        edvm-recertify-federated-refinement-policy!)
      (export-impl-slots jam.
        EdvmJepaActorLookaheadMeshProto. jepa-actor-mesh-metrics reset-jepa-actor-mesh-metrics!
        make-jepa-actor-epistemic-task-spec edvm-run-jepa-actor-quotient-mesh!
        edvm-verify-jepa-actor-mesh-vs-serial-0ulp! edvm-stage-hjepa-moe-lookahead-and-step!)
      (export-impl-slots jcf.
        EdvmJepaCrystalFederationProto. jepa-crystal-federation-metrics
        reset-jepa-crystal-federation-metrics! edvm-step-hjepa-self-accelerating-session!
        edvm-federate-jepa-subgoal-crystal-to-peer! edvm-recertify-jepa-crystal-federation-policy!)
      (export-impl-slots set.
        EdvmSpeculativeEpistemicTreeProto. speculative-epistemic-tree-metrics
        reset-speculative-epistemic-tree-metrics! make-speculative-tree-node
        edvm-prune-speculative-tree-jepa edvm-verify-speculative-epistemic-tree!
        edvm-recertify-speculative-tree-policy!)
      (export-impl-slots jcl.
        EdvmJepaCausalLandmarkProto. jepa-causal-landmark-metrics reset-jepa-causal-landmark-metrics!
        edvm-build-causal-plan-from-transitions edvm-step-causal-premise-hjepa-session!
        edvm-recall-pyramidal-landmark-and-hydrate-kv!
        edvm-retract-agm-dred-across-landmarks-and-crystals!
        edvm-recertify-jepa-causal-landmark-policy!)
      (export-impl-slots clsp.
        EdvmClosedLoopSpeculativePlasticityProto. closed-loop-speculative-plasticity-metrics
        reset-closed-loop-speculative-plasticity-metrics!
        edvm-step-closed-loop-speculative-tree!
        edvm-retract-atomic-causal-epoch!
        edvm-recertify-closed-loop-speculative-policy!)
      (export-impl-slots wbl.
        WhiteBoxLeverageCompilerProto. whitebox-leverage-metrics reset-whitebox-leverage-metrics!
        edvm-extract-dead-basin-direction! edvm-apply-orthogonal-repulsion!
        edvm-measure-router-subspace-collinearity edvm-compile-intent-task-circuit
        edvm-evaluate-compound-thinking-gate edvm-plan-single-wave-batch-leverage
        edvm-try-l0-dfa-shortcircuit edvm-compose-orthogonal-micro-adapters!
        edvm-synthesize-whitebox-dynamic-config edvm-recertify-whitebox-dynamic-config!)
      (export-impl-slots l0d.
        L0MotifDistillerProto. l0-motif-distiller-metrics reset-l0-motif-distiller-metrics!
        create-edvm-l0-distiller edvm-l0-distiller-retract-epoch!
        edvm-l0-distiller-lookup edvm-l0-distiller-resolve-or-distill!))))

(def EdvmModelOrchestrationExports
  (force-object
    (.mix (.o feature:        'edvm-model-orchestration
              implementation: 'edvm-beyond-transformer-model-orchestration)
          EdvmModelOrchestrationSlots)))

(def (EnableEdvmModelOrchestration (inherited :~ object?))
  (.mix (.o model-orchestration: EdvmModelOrchestrationExports)
        EdvmModelOrchestrationSlots
        inherited))

(def EnableFeature EnableEdvmModelOrchestration)
