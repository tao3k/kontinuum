import QuintProjection.RegistryBase
import QuintProjection.LockfreeArenaAndTierPoolSpec
import QuintProjection.CartridgeRevocationCoherencySpec
import QuintProjection.EmmuFederatedFabricSpec
import QuintProjection.EmmuSlabArenaCowSsmSpec
import QuintProjection.ActorOffheapLanePipelineSpec
import QuintProjection.ActorTransportWireDirectReplySpec
import QuintProjection.UniversalStagingRingFabricSpec
import QuintProjection.FabricBackendsAndOneshotSpec
import QuintProjection.BeyondTransformerEdvmSpec
import QuintProjection.BeyondTransformerDeepDiveSpec
import QuintProjection.BeyondTransformerEvmConceptSpec
import QuintProjection.BeyondTransformerConcurrencyBitplaneSpec
import QuintProjection.BeyondTransformerQuantumEvolutionSpec
import QuintProjection.BeyondTransformerEmuuSubsumptionSpec
import QuintProjection.BeyondTransformerHolographicAdmissionSpec
import QuintProjection.BeyondTransformerFrontierFalsificationSpec
import QuintProjection.BeyondTransformerJepaDuplexSpec
import QuintProjection.BeyondTransformerSpacetimeMeshSpec
import QuintProjection.BeyondTransformerDuplexDirectorSlabSpec
import QuintProjection.BeyondTransformerSelfAcceleratingFederationSpec
import QuintProjection.BeyondTransformerWeaveRouterSpeculativePlasticitySpec
import QuintProjection.BeyondTransformerRouterKernelWeaveServerSpec
import QuintProjection.BeyondTransformerHoistedSpecTreeServingSpec
import QuintProjection.BeyondTransformerUnifiedSpecTreeCascadeSpec
import QuintProjection.BeyondTransformerWeaveMigrationParetoForestSpec
import QuintProjection.BeyondTransformerPersistentArenaClusterSpec
import QuintProjection.BeyondTransformerMlaTombstoneClusterSpec
import QuintProjection.BeyondTransformerQuiescentSuperwaveHttpForestSpec
import QuintProjection.BeyondTransformerThinkingConvergenceSpec
import QuintProjection.BeyondTransformerCotPathologySpec
import QuintProjection.BeyondTransformerProgressiveCutFailoverSpec
import QuintProjection.BeyondTransformerSpacetimeCartridgeGovernorSpec
import QuintProjection.BeyondTransformerVirtualPrefixCotSpec
import QuintProjection.BeyondTransformerSsmCotAndDiskSpanSpec
import QuintProjection.BeyondTransformerCausalPrefillAndThinkThroughputSpec
import QuintProjection.BeyondTransformerCausalBitplaneCounterParetoSpec
import QuintProjection.BeyondTransformerKernelBitplaneFederatedCounterSpec
import QuintProjection.BeyondTransformerTiledAttentionAndSmpDecodeSpec
import QuintProjection.BeyondTransformerCxlUbChainedDmaFailoverSpec
import QuintProjection.BeyondTransformerResidentMetalUmaDataplaneSpec
import QuintProjection.BeyondTransformerSuperblockCommandCoalescingSpec
import QuintProjection.BeyondTransformerVocabCentroidTriFabricSpec
import QuintProjection.BeyondTransformerWavefrontFabricOrchestratorSpec
import QuintProjection.BeyondTransformerSpecTreeRiskGovernorSpec
import QuintProjection.BeyondTransformerSuperblockCompoundAutotunerSpec
import QuintProjection.BeyondTransformerWholeModelOneCbAttentionSpec
import QuintProjection.BeyondTransformerDeferredKvAndFp16WeightSpec
import QuintProjection.BeyondTransformerPrebakedTapeAndGpuArgmaxSpec
import QuintProjection.BeyondTransformerWholeModelMoeAndTiledPrefillSpec
import QuintProjection.DelimitedSingleDataplaneConvergenceSpec
import QuintProjection.DelimitedThinkToGrammarHandoffSpec
import QuintProjection.ElasticSparseMoeAdmissionSpec
import QuintProjection.PhysicalRooflineAndInRamCleanMmapSpec
import QuintProjection.BeyondTransformerMultiLayerPolicyPipelineSpec
import QuintProjection.BeyondTransformerCudaBlindTapeSpec
import QuintProjection.BeyondTransformerCudaCeilingBreakthroughSpec
import QuintProjection.BeyondTransformerCudaTensorCoreOoppSpec
import QuintProjection.BeyondTransformerCudaWholeModelSpecSpec
import QuintProjection.BeyondTransformerCudaAutonomousSpecPrefixSpec
import QuintProjection.BeyondTransformerCudaZeroReplayOverVramSpec
import QuintProjection.BeyondTransformerCudaHybridTreeOverVramM16Spec
import QuintProjection.BeyondTransformerCudaShannonFeatureLatticeSpec
import QuintProjection.BeyondTransformerCudaPciePinnedCoopOoppSpec
import QuintProjection.BeyondTransformerCudaPagedEmmuMultisessSpec
import QuintProjection.BeyondTransformerCudaSTileM16HttpSpec
import QuintProjection.BeyondTransformerCudaSTileNoCEscapeTcOoppSpec
import QuintProjection.BeyondTransformerCudaSTileTcMoeQ6kSpec
import QuintProjection.BeyondTransformerCudaSTileShackleExcision
import QuintProjection.BeyondTransformerCudaSTileMpe32OoppGateway

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` sibling family registry for EMMU storage/memory, security
coherency, and transport/off-heap Actor pipeline dual-projection specifications:
- `LockfreeArenaAndTierPoolSpec` (multi-module `companionModules` overlay)
- `CartridgeRevocationCoherencySpec`
- `EmmuFederatedFabricSpec`
- `EmmuSlabArenaCowSsmSpec`
- `ActorOffheapLanePipelineSpec`
- `ActorTransportWireDirectReplySpec`
-/

namespace Kontinuum.QuintProjection.EmmuAndSecurityRegistry

open LeanPoo.Quint

def targets : List LazyVerifyTarget :=
  [ mkTarget
      "dev/proofs/quint/lockfree_arena_and_tier_pool_adversarial.qnt"
      "lockfree_arena_adversarial"
      (fun _ => LockfreeArenaAndTierPool.artifact),
    mkTarget
      "dev/proofs/quint/cartridge_revocation_coherency_adversarial.qnt"
      "cartridge_revocation_coherency_adversarial"
      (fun _ => CartridgeRevocationCoherency.artifact),
    mkTarget
      "dev/proofs/quint/emmu_federated_fabric_adversarial.qnt"
      "emmu_federated_fabric_adversarial"
      (fun _ => EmmuFederatedFabric.artifact),
    mkTarget
      "dev/proofs/quint/emmu_slab_arena_cow_ssm_adversarial.qnt"
      "emmu_slab_arena_cow_ssm_adversarial"
      (fun _ => EmmuSlabArenaCowSsm.artifact),
    mkTarget
      "dev/proofs/quint/actor_offheap_lane_pipeline_adversarial.qnt"
      "actor_offheap_lane_pipeline_adversarial"
      (fun _ => ActorOffheapLanePipeline.artifact),
    mkTarget
      "dev/proofs/quint/actor_transport_wire_direct_reply_adversarial.qnt"
      "actor_transport_wire_direct_reply_adversarial"
      (fun _ => ActorTransportWireDirectReply.artifact),
    mkTarget
      "dev/proofs/quint/universal_staging_ring_fabric_spec.qnt"
      "universal_staging_ring_fabric_positive"
      (fun _ => UniversalStagingRingFabric.artifact),
    mkTarget
      "dev/proofs/quint/fabric_backends_and_oneshot_spec.qnt"
      "fabric_backends_and_oneshot_positive"
      (fun _ => FabricBackendsAndOneshot.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_edvm_spec.qnt"
      "beyond_transformer_edvm_positive"
      (fun _ => BeyondTransformerEdvm.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_deep_dive_spec.qnt"
      "beyond_transformer_deep_dive_positive"
      (fun _ => BeyondTransformerDeepDive.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_evm_concept_spec.qnt"
      "beyond_transformer_evm_concept_positive"
      (fun _ => BeyondTransformerEvmConcept.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_concurrency_bitplane_spec.qnt"
      "beyond_transformer_concurrency_bitplane_positive"
      (fun _ => BeyondTransformerConcurrencyBitplane.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_quantum_evolution_spec.qnt"
      "beyond_transformer_quantum_evolution_positive"
      (fun _ => BeyondTransformerQuantumEvolution.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_emuu_subsumption_spec.qnt"
      "beyond_transformer_emuu_subsumption_positive"
      (fun _ => BeyondTransformerEmuuSubsumption.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_holographic_admission_spec.qnt"
      "beyond_transformer_holographic_admission_positive"
      (fun _ => BeyondTransformerHolographicAdmission.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_frontier_falsification_spec.qnt"
      "beyond_transformer_frontier_falsification_positive"
      (fun _ => BeyondTransformerFrontierFalsification.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_jepa_duplex_spec.qnt"
      "beyond_transformer_jepa_duplex_positive"
      (fun _ => BeyondTransformerJepaDuplex.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_spacetime_mesh_spec.qnt"
      "beyond_transformer_spacetime_mesh_positive"
      (fun _ => BeyondTransformerSpacetimeMesh.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_duplex_director_slab_spec.qnt"
      "beyond_transformer_duplex_director_slab_positive"
      (fun _ => BeyondTransformerDuplexDirectorSlab.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_self_accelerating_federation_spec.qnt"
      "beyond_transformer_self_accelerating_federation_positive"
      (fun _ => BeyondTransformerSelfAcceleratingFederation.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_weave_router_speculative_plasticity_spec.qnt"
      "beyond_transformer_weave_router_speculative_plasticity_positive"
      (fun _ => BeyondTransformerWeaveRouterSpeculativePlasticity.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_router_kernel_weave_server_spec.qnt"
      "beyond_transformer_router_kernel_weave_server_positive"
      (fun _ => BeyondTransformerRouterKernelWeaveServer.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_hoisted_spec_tree_serving_spec.qnt"
      "beyond_transformer_hoisted_spec_tree_serving_positive"
      (fun _ => BeyondTransformerHoistedSpecTreeServing.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_unified_spec_tree_cascade_spec.qnt"
      "beyond_transformer_unified_spec_tree_cascade_positive"
      (fun _ => BeyondTransformerUnifiedSpecTreeCascade.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_weave_migration_pareto_forest_spec.qnt"
      "beyond_transformer_weave_migration_pareto_forest_positive"
      (fun _ => BeyondTransformerWeaveMigrationParetoForest.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_persistent_arena_cluster_spec.qnt"
      "beyond_transformer_persistent_arena_cluster_positive"
      (fun _ => BeyondTransformerPersistentArenaCluster.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_mla_tombstone_cluster_spec.qnt"
      "beyond_transformer_mla_tombstone_cluster_positive"
      (fun _ => BeyondTransformerMlaTombstoneCluster.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_quiescent_superwave_http_forest_spec.qnt"
      "beyond_transformer_quiescent_superwave_http_forest_positive"
      (fun _ => BeyondTransformerQuiescentSuperwaveHttpForest.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_thinking_convergence_spec.qnt"
      "beyond_transformer_thinking_convergence_positive"
      (fun _ => BeyondTransformerThinkingConvergence.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cot_pathology_spec.qnt"
      "beyond_transformer_cot_pathology_positive"
      (fun _ => BeyondTransformerCotPathology.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_progressive_cut_failover_spec.qnt"
      "beyond_transformer_progressive_cut_failover_positive"
      (fun _ => BeyondTransformerProgressiveCutFailover.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_spacetime_cartridge_governor_spec.qnt"
      "beyond_transformer_spacetime_cartridge_governor_positive"
      (fun _ => BeyondTransformerSpacetimeCartridgeGovernor.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_virtual_prefix_cot_spec.qnt"
      "beyond_transformer_virtual_prefix_cot_positive"
      (fun _ => BeyondTransformerVirtualPrefixCot.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_ssm_cot_and_disk_span_spec.qnt"
      "beyond_transformer_ssm_cot_and_disk_span_positive"
      (fun _ => BeyondTransformerSsmCotAndDiskSpan.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_causal_prefill_and_think_throughput_spec.qnt"
      "beyond_transformer_causal_prefill_and_think_throughput_positive"
      (fun _ => BeyondTransformerCausalPrefillAndThinkThroughput.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_causal_bitplane_counter_pareto_spec.qnt"
      "beyond_transformer_causal_bitplane_counter_pareto_positive"
      (fun _ => BeyondTransformerCausalBitplaneCounterPareto.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_kernel_bitplane_federated_counter_spec.qnt"
      "beyond_transformer_kernel_bitplane_federated_counter_positive"
      (fun _ => BeyondTransformerKernelBitplaneFederatedCounter.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_tiled_attention_and_smp_decode_spec.qnt"
      "beyond_transformer_tiled_attention_and_smp_decode_positive"
      (fun _ => BeyondTransformerTiledAttentionAndSmpDecode.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cxl_ub_chained_dma_failover_spec.qnt"
      "beyond_transformer_cxl_ub_chained_dma_failover_positive"
      (fun _ => BeyondTransformerCxlUbChainedDmaFailover.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_resident_metal_uma_dataplane_spec.qnt"
      "beyond_transformer_resident_metal_uma_dataplane_positive"
      (fun _ => BeyondTransformerResidentMetalUmaDataplane.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_superblock_command_coalescing_spec.qnt"
      "beyond_transformer_superblock_command_coalescing_positive"
      (fun _ => BeyondTransformerSuperblockCommandCoalescing.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_vocab_centroid_tri_fabric_spec.qnt"
      "beyond_transformer_vocab_centroid_tri_fabric_positive"
      (fun _ => BeyondTransformerVocabCentroidTriFabric.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_wavefront_fabric_orchestrator_spec.qnt"
      "beyond_transformer_wavefront_fabric_orchestrator_positive"
      (fun _ => BeyondTransformerWavefrontFabricOrchestrator.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_spec_tree_risk_governor_spec.qnt"
      "beyond_transformer_spec_tree_risk_governor_positive"
      (fun _ => BeyondTransformerSpecTreeRiskGovernor.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_superblock_compound_autotuner_spec.qnt"
      "beyond_transformer_superblock_compound_autotuner_positive"
      (fun _ => BeyondTransformerSuperblockCompoundAutotuner.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_whole_model_one_cb_attention_spec.qnt"
      "beyond_transformer_whole_model_one_cb_attention_positive"
      (fun _ => BeyondTransformerWholeModelOneCbAttention.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_deferred_kv_and_fp16_weight_spec.qnt"
      "beyond_transformer_deferred_kv_and_fp16_weight_positive"
      (fun _ => BeyondTransformerDeferredKvAndFp16Weight.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_prebaked_tape_and_gpu_argmax_spec.qnt"
      "beyond_transformer_prebaked_tape_and_gpu_argmax_positive"
      (fun _ => BeyondTransformerPrebakedTapeAndGpuArgmax.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_whole_model_moe_and_tiled_prefill_spec.qnt"
      "beyond_transformer_whole_model_moe_and_tiled_prefill_positive"
      (fun _ => BeyondTransformerWholeModelMoeAndTiledPrefill.artifact),
    mkTarget
      "dev/proofs/quint/delimited_single_dataplane_convergence_spec.qnt"
      "delimited_single_dataplane_convergence_positive"
      (fun _ => DelimitedSingleDataplaneConvergence.artifact),
    mkTarget
      "dev/proofs/quint/delimited_think_to_grammar_handoff_spec.qnt"
      "delimited_think_to_grammar_handoff_positive"
      (fun _ => DelimitedThinkToGrammarHandoff.artifact),
    mkTarget
      "dev/proofs/quint/elastic_sparse_moe_admission_spec.qnt"
      "elastic_sparse_moe_admission_positive"
      (fun _ => ElasticSparseMoeAdmission.artifact),
    mkTarget
      "dev/proofs/quint/physical_roofline_and_inram_clean_mmap_spec.qnt"
      "physical_roofline_and_inram_clean_mmap_positive"
      (fun _ => PhysicalRooflineAndInRamCleanMmap.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_multilayer_policy_pipeline_spec.qnt"
      "beyond_transformer_multilayer_policy_pipeline_positive"
      (fun _ => BeyondTransformerMultiLayerPolicyPipeline.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_blind_tape_spec.qnt"
      "beyond_transformer_cuda_blind_tape_positive"
      (fun _ => BeyondTransformerCudaBlindTape.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_ceiling_breakthrough_spec.qnt"
      "beyond_transformer_cuda_ceiling_breakthrough_positive"
      (fun _ => BeyondTransformerCudaCeilingBreakthrough.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_tensorcore_oopp_spec.qnt"
      "beyond_transformer_cuda_tensorcore_oopp_positive"
      (fun _ => BeyondTransformerCudaTensorCoreOopp.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_whole_model_spec_spec.qnt"
      "beyond_transformer_cuda_whole_model_spec_positive"
      (fun _ => BeyondTransformerCudaWholeModelSpec.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_autonomous_spec_prefix_spec.qnt"
      "beyond_transformer_cuda_autonomous_spec_prefix_positive"
      (fun _ => BeyondTransformerCudaAutonomousSpecPrefix.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_zero_replay_overvram_spec.qnt"
      "beyond_transformer_cuda_zero_replay_overvram_positive"
      (fun _ => BeyondTransformerCudaZeroReplayOverVram.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_hybrid_tree_overvram_m16_spec.qnt"
      "beyond_transformer_cuda_hybrid_tree_overvram_m16_positive"
      (fun _ => BeyondTransformerCudaHybridTreeOverVramM16.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_shannon_feature_lattice_spec.qnt"
      "beyond_transformer_cuda_shannon_feature_lattice_positive"
      (fun _ => BeyondTransformerCudaShannonFeatureLattice.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_pcie_pinned_coop_oopp_spec.qnt"
      "beyond_transformer_cuda_pcie_pinned_coop_oopp_positive"
      (fun _ => BeyondTransformerCudaPciePinnedCoopOopp.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_paged_emmu_multisess_spec.qnt"
      "beyond_transformer_cuda_paged_emmu_multisess_positive"
      (fun _ => BeyondTransformerCudaPagedEmmuMultisess.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_stile_m16_http_spec.qnt"
      "beyond_transformer_cuda_stile_m16_http_positive"
      (fun _ => BeyondTransformerCudaSTileM16Http.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_stile_no_cescape_tc_oopp_spec.qnt"
      "beyond_transformer_cuda_stile_no_cescape_tc_oopp_positive"
      (fun _ => BeyondTransformerCudaSTileNoCEscapeTcOopp.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_stile_tc_moe_q6k_spec.qnt"
      "beyond_transformer_cuda_stile_tc_moe_q6k_spec_positive"
      (fun _ => BeyondTransformerCudaSTileTcMoeQ6kSpec.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_stile_shackle_excision.qnt"
      "beyond_transformer_cuda_stile_shackle_excision_positive"
      (fun _ => BeyondTransformerCudaSTileShackleExcision.artifact),
    mkTarget
      "dev/proofs/quint/beyond_transformer_cuda_stile_mpe32_oopp_gateway.qnt"
      "beyond_transformer_cuda_stile_mpe32_oopp_gateway_positive"
      (fun _ => BeyondTransformerCudaSTileMpe32OoppGateway.artifact) ]

end Kontinuum.QuintProjection.EmmuAndSecurityRegistry
