;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Std.Algorithms`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export Algorithms
        (import: "types.ss")
        (import: "objects.ss"))

(.def Algorithms
  identity: 'algorithms
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.cap.pareto-overlap-model
          kontinuum.cap.csr-graph
          kontinuum.cap.spherical-cone-gumbel
          kontinuum.cap.sherman-morrison-rls
          kontinuum.cap.stratified-quant
          kontinuum.cap.interval-pruner
          kontinuum.cap.content-packstore
          kontinuum.cap.residency-vm
          kontinuum.cap.quant-codecs
          kontinuum.cap.suffix-automaton
          kontinuum.cap.ngram-engram
          kontinuum.cap.latent-micro-propagator
          kontinuum.cap.entropy-tree-governor
          kontinuum.cap.plas-tree-reshaper
          kontinuum.cap.utf-bpe-normalizer
          kontinuum.cap.lossless-gemv-cegar-planner
          kontinuum.cap.epistemic-tlb-slab
          kontinuum.cap.epistemic-governor
          kontinuum.cap.epistemic-frontier-kernels
          kontinuum.cap.lineage-pool
          kontinuum.cap.single-node-lowmem-energy-engine
          kontinuum.cap.long-horizon-lineage-ascent-evolution
          kontinuum.cap.long-horizon-resumable-branch-governor
          kontinuum.cap.epistemic-slab-packstore
          kontinuum.cap.diamond-suffix-salvage
          kontinuum.cap.still-ring-slab
          kontinuum.cap.tool-effect-and-causal-handoff
          kontinuum.cap.turn-quiescent-config-governor
          kontinuum.cap.coherent-serving-lease-governor
          kontinuum.cap.decision-head-uma-lease-governor
          kontinuum.cap.epistemic-decision-collapse
          kontinuum.cap.proof-carrying-skill-cartridge
          kontinuum.cap.epistemic-decision-packstore
          kontinuum.cap.reversible-epistemic-continuation
          kontinuum.cap.byzantine-epistemic-mesh
          kontinuum.cap.graph-diff-morphism
          kontinuum.cap.epistemic-sync-governor)
  core:
  (.o admissions: (.o)
      scope-contract: StdAlgorithmsScopeType
      exports:
      (.o prototypes: (.o pareto-overlap-model: impl.ParetoOverlapOptimizer.
                          csr-graph: impl.CsrGraphAnalyzerBase.
                          spherical-cone-gumbel: impl.SphericalConeGumbelPruner.
                          sherman-morrison-rls: impl.ShermanMorrisonRlsProjector.
                          stratified-quant: impl.StratifiedQuantCodec.
                          interval-pruner: impl.IntervalBoundPruner.
                          content-packstore: impl.ContentAddressedPackStore.
                          residency-vm: impl.DemandPagedResidencyGovernor.
                          quant-codecs: impl.QuantCodecEngine.
                          suffix-automaton: impl.SuffixTreeDrafter.
                          ngram-engram: impl.OpenAddressedEngramPrior.
                          latent-micro-propagator: impl.LatentMicroPropagatorBase.
                          entropy-tree-governor: impl.EntropyTreeGovernor.
                          plas-tree-reshaper: impl.PlasTreeReshaper.
                          utf-bpe-normalizer: impl.UtfBpeNormalizer.
                          lossless-gemv-cegar-planner: impl.LosslessGemvCegarPlanner.
                          epistemic-tlb-slab: impl.EpistemicTlbSlab.
                          epistemic-governor: impl.EpistemicGovernor.
                          epistemic-frontier-kernels: impl.EpistemicFrontierKernels.
                          lineage-pool: impl.LineagePoolDrafter.
                          single-node-lowmem-energy-engine: impl.SingleNodeLowmemEnergyEngine.
                          long-horizon-lineage-ascent-evolution: impl.LongHorizonLineageAscentEvolution.
                          long-horizon-resumable-branch-governor: impl.LongHorizonResumableBranchGovernor.
                          epistemic-slab-packstore: impl.EpistemicSlabPackStore.
                          diamond-suffix-salvage: impl.DiamondWaveComposer.
                          still-ring-slab: impl.StillByteRingSlab.
                          tool-effect-and-causal-handoff: impl.ToolEffectAndHandoffEngine.
                          turn-quiescent-config-governor: impl.TurnQuiescentConfigEngine.
                          coherent-serving-lease-governor: impl.CoherentServingLeaseEngine.
                          decision-head-uma-lease-governor: impl.DecisionHeadUmaLeaseEngine.
                          epistemic-decision-collapse: impl.EpistemicDecisionCollapseEngine.
                          proof-carrying-skill-cartridge: impl.ProofCarryingSkillCartridgeEngine.
                          epistemic-decision-packstore: impl.EpistemicDecisionPackStore.
                          reversible-epistemic-continuation: impl.ReversibleContinuationEngine.
                          byzantine-epistemic-mesh: impl.ByzantineEpistemicMeshEngine.
                          graph-diff-morphism: impl.GraphDiffMorphismEngine.
                          counterfactual-causal-refutation: impl.CounterfactualCausalRefutationEngine.
                          self-evolving-verifier: impl.SelfEvolvingVerifierEngine.
                          semantic-residual-transport: impl.SemanticResidualTransportEngine.
                          epistemic-silicon-synthesis: impl.EpistemicSiliconSynthesisEngine.
                          margin-certified-depth-exit: impl.MarginCertifiedDepthExitEngine.
                          epistemic-state-algebra: impl.EpistemicStateAlgebraEngine.
                          epistemic-fabric-governor: impl.EpistemicFabricGovernorEngine.
                          epistemic-sync-governor: impl.EpistemicSyncGovernorCoordinator.)))
  features: '(pareto-overlap-model
              csr-graph
              spherical-cone-gumbel
              sherman-morrison-rls
              stratified-quant
              interval-pruner
              content-packstore
              residency-vm
              quant-codecs
              suffix-automaton
              ngram-engram
              latent-micro-propagator
              entropy-tree-governor
              plas-tree-reshaper
              utf-bpe-normalizer
              lossless-gemv-cegar-planner
              epistemic-tlb-slab
              epistemic-governor
              epistemic-frontier-kernels
              lineage-pool
              single-node-lowmem-energy-engine
              long-horizon-lineage-ascent-evolution
              long-horizon-resumable-branch-governor
              epistemic-slab-packstore
              diamond-suffix-salvage
              still-ring-slab
              tool-effect-and-causal-handoff
              turn-quiescent-config-governor
              coherent-serving-lease-governor
              decision-head-uma-lease-governor
              epistemic-decision-collapse
              proof-carrying-skill-cartridge
              epistemic-decision-packstore
              reversible-epistemic-continuation
              byzantine-epistemic-mesh
              graph-diff-morphism
              counterfactual-causal-refutation
              self-evolving-verifier
              semantic-residual-transport
              epistemic-silicon-synthesis
              margin-certified-depth-exit
              epistemic-state-algebra
              epistemic-fabric-governor
              epistemic-sync-governor))
