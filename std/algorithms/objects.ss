;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core exports aggregator for `Std.Algorithms`.

(import "pareto-overlap-model.ss"
        "csr-graph.ss"
        "spherical-cone-gumbel.ss"
        "sherman-morrison-rls.ss"
        "stratified-quant.ss"
        "interval-pruner.ss"
        "content-packstore.ss"
        "residency-vm.ss"
        "quant-codecs.ss"
        "suffix-automaton.ss"
        "ngram-engram.ss"
        "latent-micro-propagator.ss"
        "entropy-tree-governor.ss"
        "plas-tree-reshaper.ss"
        (only-in "utf-bpe-normalizer.ss" UtfBpeNormalizer.)
        (only-in "lossless-gemv-cegar-planner.ss" LosslessGemvCegarPlanner.)
        (only-in "epistemic-tlb-slab.ss" EpistemicTlbSlab.)
        (only-in "epistemic-governor.ss" EpistemicGovernor.)
        (only-in "epistemic-frontier-kernels.ss" EpistemicFrontierKernels.)
        "lineage-pool.ss"
        (only-in "single-node-lowmem-energy-engine.ss" SingleNodeLowmemEnergyEngine.)
        (only-in "long-horizon-lineage-ascent-evolution.ss" LongHorizonLineageAscentEvolution.)
        (only-in "long-horizon-resumable-branch-governor.ss" LongHorizonResumableBranchGovernor.)
        (only-in "epistemic-slab-packstore.ss" EpistemicSlabPackStore.)
        (only-in "diamond-suffix-salvage.ss" DiamondWaveComposer.)
        (only-in "still-ring-slab.ss" StillByteRingSlab.)
        (only-in "tool-effect-and-causal-handoff.ss" ToolEffectAndHandoffEngine.)
        (only-in "turn-quiescent-config-governor.ss" TurnQuiescentConfigEngine.)
        (only-in "coherent-serving-lease-governor.ss" CoherentServingLeaseEngine.)
        (only-in "decision-head-uma-lease-governor.ss" DecisionHeadUmaLeaseEngine.)
        (only-in "epistemic-decision-collapse.ss" EpistemicDecisionCollapseEngine.)
        (only-in "proof-carrying-skill-cartridge.ss" ProofCarryingSkillCartridgeEngine.)
        (only-in "epistemic-decision-packstore.ss" EpistemicDecisionPackStore.)
        (only-in "reversible-epistemic-continuation.ss" ReversibleContinuationEngine.)
        (only-in "byzantine-epistemic-mesh.ss" ByzantineEpistemicMeshEngine.)
        (only-in "graph-diff-morphism.ss" GraphDiffMorphismEngine.)
        (only-in "counterfactual-causal-refutation.ss" CounterfactualCausalRefutationEngine.)
        (only-in "self-evolving-verifier.ss" SelfEvolvingVerifierEngine.)
        (only-in "semantic-residual-transport.ss" SemanticResidualTransportEngine.)
        (only-in "epistemic-silicon-synthesis.ss" EpistemicSiliconSynthesisEngine.)
        (only-in "margin-certified-depth-exit.ss" MarginCertifiedDepthExitEngine.)
        (only-in "epistemic-state-algebra.ss" EpistemicStateAlgebraEngine.)
        (only-in "epistemic-fabric-governor.ss" EpistemicFabricGovernorEngine.)
        (only-in "epistemic-sync-governor.ss" EpistemicSyncGovernorCoordinator.))

(export
  ParetoOverlapOptimizer.
  CsrGraphAnalyzerBase.
  SphericalConeGumbelPruner.
  ShermanMorrisonRlsProjector.
  StratifiedQuantCodec.
  IntervalBoundPruner.
  ContentAddressedPackStore.
  DemandPagedResidencyGovernor.
  QuantCodecEngine.
  SuffixTreeDrafter.
  OpenAddressedEngramPrior.
  LatentMicroPropagatorBase.
  EntropyTreeGovernor.
  PlasTreeReshaper.
  SingleUserConstantBudgetReshaper.
  CloudConfidenceTruncateReshaper.
  UtfBpeNormalizer.
  LosslessGemvCegarPlanner.
  EpistemicTlbSlab.
  EpistemicGovernor.
  EpistemicFrontierKernels.
  LineagePoolDrafter.
  SingleNodeLowmemEnergyEngine.
  LongHorizonLineageAscentEvolution.
  LongHorizonResumableBranchGovernor.
  EpistemicSlabPackStore.
  DiamondWaveComposer.
  StillByteRingSlab.
  ToolEffectAndHandoffEngine.
  TurnQuiescentConfigEngine.
  CoherentServingLeaseEngine.
  DecisionHeadUmaLeaseEngine.
  EpistemicDecisionCollapseEngine.
  ProofCarryingSkillCartridgeEngine.
  EpistemicDecisionPackStore.
  ReversibleContinuationEngine.
  ByzantineEpistemicMeshEngine.
  GraphDiffMorphismEngine.
  CounterfactualCausalRefutationEngine.
  SelfEvolvingVerifierEngine.
  SemanticResidualTransportEngine.
  EpistemicSiliconSynthesisEngine.
  MarginCertifiedDepthExitEngine.
  EpistemicStateAlgebraEngine.
  EpistemicFabricGovernorEngine.
  EpistemicSyncGovernorCoordinator.)
