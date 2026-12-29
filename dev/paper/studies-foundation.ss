;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Foundational Beyond-Transformer EDVM Studies (Causal Manifold, EMUU-KV x OOPP
;;; Virtual Memory & Progressive Bitplanes, and Multi-Rate Concept Quotient / Bellman Spacetime)
;;; (`dev/paper/studies-foundation.ss`, `< 400 LOC`).

(import "./study-dsl.ss")

(export
  foundation-ideas
  (import: "./study-dsl.ss"))

(def foundation-ideas
  (list
    (edvm-study
      'edvm-causal-manifold-and-cone-plasticity
      "Quaternary Right-Affine Hybrid Causal Manifold and Continuation-Cone Plasticity"
      "https://arxiv.org/abs/2612.32186 | https://arxiv.org/abs/2612.29462 | https://arxiv.org/abs/2610.05484"
      "dev/paper/edvm-causal-manifold-and-cone-plasticity.org"
      "How can a hybrid Gated-DeltaNet + Short-Conv1D + GQA + Sparse-MoE runtime excise contradicted premises in O(w_conv - 1) and isolate speculative TTT fast weights with zero second-order Hessian rollback taint?"
      "See dev/paper/edvm-causal-manifold-and-cone-plasticity.org. Right-affine Gated-DeltaNet operator composition and cached boundary seam taps achieve 0-ULP Diamond-DAG excision and machine-precision sequential seam surgery without token-zero re-prefill, while SRFI-226 continuation-cone LoRA-WY epilogues keep base weights immutable (hessian_retraction_taint_ulp == 0) under LeanPoo.FFI quiescent SkillCartridge consolidation."
      "Extend hardware persistent megakernel WY seam fusion across multi-socket unified-memory topologies under open Pareto governance."
      (list
        (sysml-contract
          "compiler/structural-context/beyond-transformer-edvm-constitution"
          "requirement <'REQ-EDVM-1'> QuaternarySemigroupAndSiPlasticityReq"
          "requirement <'REQ-EDVM-2'> AcidConformalConsolidationAndRankREpilogueReq"
          "requirement <'REQ-EDVM-22'> SiPlasticityHessianIsolationAndCertifiedDflashReq"
          "calc def EdvmConstitutionAdmitted")
        (sysml-contract
          "compiler/structural-context/edvm-wavefront-lowering-and-fabric-orchestrator"
          "requirement <'REQ-EDVM-51'> KernelUnifiedPersistentWavefrontEpilogueLoweringReq"
          "calc def WavefrontLoweringAndFabricOrchestratorAdmitted"))
      (list "KontinuumBeyondTransformerEdvm"
            "KontinuumEdvmWavefrontLoweringAndFabricOrchestrator")
      (list
        (lean-proof "BeyondTransformerEdvm/QuaternaryStateAndAcidPlasticity"
          "quaternary_semigroup_action_homomorphism" "si_plasticity_orthogonal_excision_zero_taint"
          "acid_ttt_consolidation_firewall_sound" "rank_r_epilogue_strictly_beats_per_branch_dense")
        (lean-proof "BeyondTransformerEdvm/FrontierLiteratureFalsificationAndSubsumption"
          "srfi226_si_plasticity_cone_isolation_eliminates_hessian_cross_target_taint"
          "inplace_uttt_hessian_coupled_update_leaves_retraction_taint_refuted")
        (lean-proof "BeyondTransformerEdvm/WavefrontLoweringAndFabricOrchestratorLaw"
          "wfl1_unified_wavefront_zero_spill_sram_and_byte_dominance"
          "wfl_f1_refute_sram_overflow_or_unfused_spill"))
      (list
        (quint-model "beyond_transformer_edvm_spec" "positiveEdvmFiveDimLifecycleTest")
        (quint-model "beyond_transformer_wavefront_fabric_orchestrator_spec"
                     "positiveBeyondTransformerWavefrontFabricOrchestratorLifecycleTest"))
      (list
        (cbmc-harness "quaternary-state-surgery-c11" "int main")
        (cbmc-harness "wavefront-lowering-fabric-orchestrator-c11" "int main"))
      "8" #t
      ["runtime/edvm/ssm-algebra.ss" "runtime/edvm/ssm-manifold.ss"
       "runtime/edvm/manifold-block-envelope.ss" "runtime/edvm/manifold-state.ss"
       "std/algorithms/si-plasticity-morphism.ss"
       "kernel/bitplane-dma/features/wavefront-epilogue-lowering/wavefront-lowering.ss"]
      ["HYBRID_DAG_0ULP" "SEAM_SURGERY_OK" "CONE_PLASTICITY_0TAINT"])

    (edvm-study
      'edvm-virtual-memory-and-progressive-bitplanes
      "EMUU-KV Zero-Pointer Subsumption, Outward SGPT Virtual Memory, and Progressive Bitplanes"
      "https://arxiv.org/abs/2611.33625 | https://arxiv.org/abs/2611.38968 | https://arxiv.org/abs/2610.11214"
      "dev/paper/edvm-virtual-memory-and-progressive-bitplanes.org"
      "How can episodic attention demote to an O(log N) virtual-memory page fault over zero-pointer EMUU-KV bitplanes with zero delayed-needle drops, zero zombie mounts, and zero narrow-margin quantization flips?"
      "See dev/paper/edvm-virtual-memory-and-progressive-bitplanes.org. Down-dispatched (emmu-kv +dual-view-isolation), (oopp +prefill +block-isolated-attention), and top-level (bitplane-dma +super32-scatter-gather) features couple causal-clause filtered 8B tombstone-elided Split-Merkle delta cuts (0 Turn-2 body re-prefill, 0 dead-clause resurrection) with Zone-0-pinned Super32 outward [K_min, K_max] SGPT x CEGAR MSB -> LSB bitplane prefetch and 256B FNV-60-sealed scatter-gather DMA descriptor rings across Metal/CUDA/Ascend."
      "Extend sealed 256B Super32 bitplane scatter-gather DMA chains across multi-switch optical CXL/UB disaggregated memory pools under open Pareto governance."
      (list
        (sysml-contract
          "compiler/structural-context/beyond-transformer-edvm-constitution"
          "requirement <'REQ-EDVM-7'> SpectralGramianCertificateAndAttentionAsPageFaultReq"
          "requirement <'REQ-EDVM-10'> EpistemicVirtualMemoryAndSgptDredPagingReq"
          "requirement <'REQ-EDVM-14'> ProgressiveBitplanePagingAndCompoundRiskConservationReq"
          "requirement <'REQ-EDVM-17'> EmuuKvZeroPointerColumnarSubsumptionReq"
          "requirement <'REQ-EDVM-18'> EmuuKvNonPrefixCanonicalClauseEquivalenceAndDeltaCutReq"
          "requirement <'REQ-EDVM-21'> Q4HybridSeamAndDelayedSalienceSgptSafetyReq"
          "requirement <'REQ-EDVM-43'> CausalClauseFilteredSplitMerkleAndAdaptiveSuper32PrefetchReq")
        (sysml-contract
          "compiler/structural-context/edvm-kernel-bitplane-dma-and-federated-counter-gossip"
          "requirement <'REQ-EDVM-45'> KernelSealed256bSuper32ScatterGatherBitplaneDmaReq"
          "calc def KernelBitplaneDmaAndFederatedCounterAdmitted")
        (sysml-contract
          "compiler/structural-context/edvm-cxl-ub-chained-dma-and-bucket3-failover"
          "requirement <'REQ-EDVM-47'> KernelOpticalCxlUbChained256bSuper32DmaReq"
          "calc def CxlUbChainedDmaAndBucket3FailoverAdmitted")
        (sysml-contract
          "compiler/structural-context/edvm-spec-tree-wave-and-risk-governor"
          "requirement <'REQ-EDVM-53'> KernelSpecTreeWaveLoweringReq"
          "calc def SpecTreeWaveAndRiskGovernorAdmitted"))
      (list "KontinuumBeyondTransformerEdvm"
            "KontinuumEdvmKernelBitplaneDmaAndFederatedCounterGossip"
            "KontinuumEdvmCxlUbChainedDmaAndBucket3Failover"
            "KontinuumEdvmSpecTreeWaveAndRiskGovernor")
      (list
        (lean-proof "BeyondTransformerEdvm/EpistemicVirtualMemoryAndSpectralGraphPaging"
          "sgpt_ball_pruning_zero_false_negatives"
          "dred_fenced_sgpt_zero_zombie_mounts")
        (lean-proof "BeyondTransformerEdvm/ProgressiveBitplanePagingAndCompoundShannonGain"
          "cegar_msb_bitplane_margin_preserves_exact_winner"
          "grand_compound_edvm_four_axis_strict_dominance"
          "sequential_conformal_risk_ledger_conservation")
        (lean-proof "BeyondTransformerEdvm/EmuuKvSubsumptionAndNonPrefixEquivalence"
          "emuu_kv_zero_pointer_super32_subsumes_and_strictly_dominates_pointer_graph"
          "emuu_kv_position_decoupled_canonical_reuse_exact_and_strictly_dominant"
          "split_merkle_emuu_kv_delta_migration_strictly_dominates_full_ship")
        (lean-proof "BeyondTransformerEdvm/FrontierLiteratureFalsificationAndSubsumption"
          "emuu_zone0_pinned_tier_demotion_preserves_sink_and_recoverable_recall"
          "sgpt_tier_demoted_outward_interval_zero_delayed_query_drops")
        (lean-proof "BeyondTransformerEdvm/KernelBitplaneDmaAndFederatedCounterGossipLaw"
          "kbd1_nine_plane_downward_dispatch_and_sealed_256b_scatter_gather_dominance"
          "kbd_f1_unsealed_or_dred_blind_scatter_gather_admits_zombie_refuted")
        (lean-proof "BeyondTransformerEdvm/CxlUbChainedDmaAndBucket3FailoverLaw"
          "cxl1_optical_chain_integrity_and_byte_energy_dominance"
          "cxl_f1_unchained_or_zone0_remote_optical_dma_refuted")
        (lean-proof "BeyondTransformerEdvm/SpecTreeWaveAndRiskGovernorLaw"
          "stw1_spec_tree_topo_order_pre_emit_prune_and_shared_weight_dominance"
          "stw_f1_naive_unpruned_or_out_of_order_spec_tree_wave_refuted"))
      (list
        (quint-model "beyond_transformer_emuu_subsumption_spec"
          "positiveBeyondTransformerEmuuSubsumptionLifecycleTest")
        (quint-model "beyond_transformer_concurrency_bitplane_spec"
          "positiveBeyondTransformerConcurrencyBitplaneLifecycleTest")
        (quint-model "beyond_transformer_kernel_bitplane_federated_counter_spec"
          "positiveBeyondTransformerKernelBitplaneFederatedCounterLifecycleTest")
        (quint-model "beyond_transformer_cxl_ub_chained_dma_failover_spec"
          "positiveBeyondTransformerCxlUbChainedDmaFailoverLifecycleTest")
        (quint-model "beyond_transformer_spec_tree_risk_governor_spec"
          "positiveBeyondTransformerSpecTreeRiskGovernorLifecycleTest"))
      (cbmc-harness "sgpt-si-plasticity-morphism-c11" "int main")
      "8" #t
      ["kernel/bitplane-dma/objects.ss"
       "kernel/bitplane-dma/interface.ss"
       "kernel/bitplane-dma/features/super32-scatter-gather/scatter-gather-dma.ss"
       "kernel/bitplane-dma/features/cxl-ub-chained-dma/chained-dma.ss"
       "kernel/bitplane-dma/features/spec-tree-wave-lowering/objects.ss"
       "runtime/edvm/forward-manifold.ss"
       "runtime/edvm/canonical-cut-migration.ss"
       "runtime/emmu-kv/features/dual-view-isolation/dual-view-mask.ss"
       "runtime/emmu-kv/features/dual-view-isolation/layout.ss"
       "runtime/oopp/interface.ss"
       "runtime/oopp/features/prefill/prefill.ss"
       "runtime/oopp/features/block-isolated-attention/attention.ss"
       "runtime/epistemic-attention/sgpt-cegar-actuator.ss"
       "std/algorithms/sgpt-page-table.ss"]
      ["GQAMOE_DRED_0ULP" "SGPT_NEEDLE_RECALL_OK" "CEGAR_ESCALATION_0FLIP"])

    (edvm-study
      'edvm-concept-quotient-and-bellman-spacetime
      "Multi-Rate Concept Manifold, Maxwell's Demon Vocabulary Quotient, and Bellman Latent Spacetime"
      "https://arxiv.org/abs/2611.22191"
      "dev/paper/edvm-concept-quotient-and-bellman-spacetime.org"
      "When can decode prune cold LM-Head clusters with strict 0-ULP argmax identity, loop continuously in latent space without desynchronizing GDN/RoPE coordinates, and recover mid-denoising multi-hop drift in block diffusion?"
      "See dev/paper/edvm-concept-quotient-and-bellman-spacetime.org. Outward-rounded IEEE-754 Cauchy-Schwarz cluster bounds prune > 70% cold LM-Head rows with 100% 0-ULP argmax parity including rare cold symbols, now fused inside Kernel.bitplane-dma (+vocab-centroid-epilogue) 256B GF(2) rotl60 sealed tile descriptors with DFA 0-LMHead span coalescing; gdnRoMode=1 pins kvPos == gdnSteps == ropePos up to the division-free Bellman knee; certificate-gated SGPT x DFlash faults delta blocks on mid-step drift; plasticityEpoch-fenced L0 TLB short-circuits verified morphisms at 0 GPU wakes."
      "Lower sealed 256B +vocab-centroid-epilogue descriptors directly into persistent Metal 3, CUDA, and Ascend Cube/Vector LM-Head wavefront shaders."
      (list
        (sysml-contract
          "compiler/structural-context/beyond-transformer-edvm-constitution"
          "requirement <'REQ-EDVM-3'> CoordinatePinnedLatentLoopAndThreeRegimeSpacetimeReq"
          "requirement <'REQ-EDVM-4'> PlasticityFencedL0AndCompoundMemoryLendingReq"
          "requirement <'REQ-EDVM-8'> TypedUnitsTwoSidedSpineDepthAndBellmanDflashReq"
          "requirement <'REQ-EDVM-11'> MultiRateConceptManifoldAndExactVocabQuotientReq"
          "requirement <'REQ-EDVM-24'> ConformalSpacetimeElasticMoeAndHeterogeneousCartridgeReq")
        (sysml-contract
          "compiler/structural-context/edvm-vocab-centroid-epilogue-and-tri-fabric-scheduler"
          "requirement <'REQ-EDVM-49'> KernelOutwardCauchySchwarz256bVocabCentroidEpilogueReq"
          "calc def VocabCentroidEpilogueAndTriFabricAdmitted"))
      (list "KontinuumBeyondTransformerEdvm"
            "KontinuumEdvmVocabCentroidEpilogueAndTriFabricScheduler")
      (list
        (lean-proof "BeyondTransformerEdvm/MultiRateConceptManifoldAndVocabQuotient"
          "certified_zero_entropy_span_coalescing_exact_and_dominant"
          "vocab_quotient_maxwell_demon_exact_argmax"
          "vocab_quotient_multiwave_dram_strictly_dominates_full_lmhead")
        (lean-proof "BeyondTransformerEdvm/TwoSidedDepthAndBellmanLatentControl"
          "two_sided_adaptive_depth_preserves_causal_coordinates"
          "bellman_latent_primed_dflash_expands_horizon_and_throughput")
        (lean-proof "BeyondTransformerEdvm/ThreeDimSpacetimeAndThermodynamicTiers"
          "gdn_ro_mode_preserves_causal_coordinates"
          "plasticity_fenced_l0_never_serves_stale_ttt_epoch")
        (lean-proof "BeyondTransformerEdvm/FrontierLiteratureFalsificationAndSubsumption"
          "certificate_gated_incremental_sgpt_dflash_zero_multihop_unmask_miss")
        (lean-proof "BeyondTransformerEdvm/CompositionalForwardManifoldAndServingLaw"
          "compositional_forward_zero_ulp_exact_winner"
          "oestm_dred_corouting_zero_zombie_composition"
          "compositional_serving_multiplicative_work_and_slo_dominance"
          "compositional_forward_policy_selective_recertification")
        (lean-proof "BeyondTransformerEdvm/TwoSidedNeuralSpacetimeAndHeterogeneousCartridgeLaw"
          "gdn_ro_neural_latent_loop_preserves_causal_coordinates_and_commits_once"
          "unfrozen_latent_loop_corrupts_causal_recurrent_coordinates_refuted"
          "spine_preserving_moe_subdepth_preserves_spine_and_saves_moe_dram"
          "naive_layerskip_desynchronizes_upper_recurrent_spine_refuted")
        (lean-proof "BeyondTransformerEdvm/VocabCentroidEpilogueAndTriFabricSchedulerLaw"
          "vce1_outward_cauchy_schwarz_0ulp_argmax_and_dram_dominance"
          "vce_f1_inward_rounded_centroid_pruning_flips_rare_cold_winner_refuted"
          "vce_tfs4_selective_recertification_discharges_one_of_five"))
      (list
        (quint-model "beyond_transformer_evm_concept_spec"
          "positiveBeyondTransformerEvmConceptLifecycleTest")
        (quint-model "beyond_transformer_deep_dive_spec"
          "positiveBeyondTransformerDeepDiveLifecycleTest")
        (quint-model "beyond_transformer_vocab_centroid_tri_fabric_spec"
          "positiveBeyondTransformerVocabCentroidTriFabricLifecycleTest"))
      (list
        (cbmc-harness "vocab-quotient-maxwell-demon-c11" "int main")
        (cbmc-harness "latent-loop-bellman-dflash-c11" "int main")
        (cbmc-harness "compositional-forward-manifold-c11" "int main")
        (cbmc-harness "spacetime-cartridge-and-actor-mesh-c11" "int main")
        (cbmc-harness "vocab-centroid-epilogue-tri-fabric-c11" "int main"))
      "8" #t
      ["std/algorithms/vocab-quotient-index.ss"
       "kernel/bitplane-dma/features/vocab-centroid-epilogue/centroid-epilogue.ss"
       "server/http-plane/weave-epistemic-fabric-epilogue-ingress.ss"
       "runtime/inference-engine/forward-kernels.ss"
       "runtime/edvm/compositional-serving.ss"
       "runtime/edvm/latent-loop-controller.ss"
       "runtime/edvm/two-sided-spacetime.ss"
       "runtime/edvm/conformal-spacetime-governor.ss"
       "runtime/edvm/physical-elastic-moe-slab.ss"
       "std/algorithms/si-plasticity-morphism.ss"]
      ["VOCAB_QUOTIENT_0ULP" "BELLMAN_DFLASH_ALIGNED" "L0_TLB_FENCED"])))
