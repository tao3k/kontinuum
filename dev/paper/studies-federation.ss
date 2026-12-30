;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Byzantine Federation and Cross-Silicon Shannon Source-Channel Study Registry
;;; (`dev/paper/studies-federation.ss`, decoupled from `studies.ss`, `< 150 LOC`).

(import "./study-dsl.ss")

(export federation-ideas)

(def federation-ideas
  (list
    (edvm-study
      'edvm-byzantine-federation-and-shannon-channel
      "Open-Extensible Two-Sort Byzantine Federation and Cross-Silicon Shannon Source-Channel Law"
      "https://arxiv.org/abs/2611.12062"
      "dev/paper/edvm-byzantine-federation-and-shannon-channel.org"
      "How can heterogeneous SSM, GQA, and MLA-MoE models across Apple TB5, Linux RoCEv2, and Ascend HIXL collaborate in linear 2M codecs and break below degenerate G_Shannon=1 Roofline energy/cost without O(M^2) KV translation drift, risk laundering, or honest cross-silicon slashing?"
      "See dev/paper/edvm-byzantine-federation-and-shannon-channel.org. Shannon source-channel coding (G_Shannon > 1) strictly breaks below 100%-utilized degenerate Roofline channel cost across Apple UMA/TB5, NVIDIA SM/RoCEv2, and Ascend UB/HIXL while the 64-byte MAC-authenticated Two-Sort wire protocol over the 32 MiB 4-bucket staging ring scales linearly (2M < M(M-1) for M >= 4), mounts Tier-0 ASCENT + LeanPoo-attested E_univ Lemma Cartridges at 0 GPU waves, quarantines honest [-2*eps_hw, 2*eps_hw] cross-silicon ties at 0 false slashes, and couples Router.epistemic-fabric-scheduler TB5 <= 10-QP idempotent overflow deflection with Kernel.bitplane-dma +vocab-centroid-epilogue."
      "Bind Router.epistemic-fabric-scheduler directly onto multi-host Apple TB5 librdma, Linux RoCEv2 libibverbs, and Ascend HIXL NIC queues."
      (list
        (sysml-contract
          "compiler/structural-context/heterogeneous-epistemic-federation-and-cartridge-protocol"
          "requirement <'REQ-RFC-0019-1'> TwoSortEpistemicWireEnvelopeAlgebraReq"
          "requirement <'REQ-RFC-0019-2'> ZeroTrustTwoTierByzantineAdmissionAndTakeoverReq"
          "calc def FederationEnvelopeAdmitted")
        (sysml-contract
          "compiler/structural-context/edvm-vocab-centroid-epilogue-and-tri-fabric-scheduler"
          "requirement <'REQ-EDVM-50'> RouterTriFabricTb5OverflowAndHonestTieQuarantineReq"
          "calc def VocabCentroidEpilogueAndTriFabricAdmitted")
        (sysml-contract
          "compiler/structural-context/edvm-cuda-blind-tape-and-dynamic-shannon-probe"
          "requirement <'REQ-EDVM-59'> CudaZeroGraphBlindDispatchTapeActuatorReq"
          "requirement <'REQ-EDVM-60'> DynamicCudaSiliconRegisterShannonProbeReq"
          "calc def CudaBlindTapeAndDynamicShannonProbeAdmitted")
        (sysml-contract
          "compiler/structural-context/edvm-cuda-hardware-ceiling-and-shannon-breakthrough"
          "requirement <'REQ-EDVM-61'> CudaZeroShackleThinActuatorAndHardwareCeilingReq"
          "requirement <'REQ-EDVM-62'> ShannonHardwareCeilingBreakthroughLawReq")
        (sysml-contract
          "compiler/structural-context/edvm-cuda-tensorcore-oopp-and-whole-model-graph"
          "requirement <'REQ-EDVM-63'> CudaDynamicTensorCoreAndOoppBlockSparseReq"
          "requirement <'REQ-EDVM-64'> CudaWholeModelOneCbCuGraphAndAsyncDoubleBufReq")
        (sysml-contract
          "compiler/structural-context/edvm-cuda-35b-ceiling-and-spec-prefill"
          "requirement <'REQ-EDVM-65'> CudaWholeModelCeilingSaturationReq"
          "requirement <'REQ-EDVM-66'> CudaWholeModelSpecBreakthroughAndTcPrefillReq")
        (sysml-contract
          "compiler/structural-context/edvm-cuda-autonomous-spec-vce-and-prefix-reuse"
          "requirement <'REQ-EDVM-67'> CudaConformalVce2AndAutonomousSpecReq"
          "requirement <'REQ-EDVM-68'> CudaMultiturnPrefixReuseAndAdaptivePrefillReq")
        (sysml-contract
          "compiler/structural-context/edvm-cuda-zero-replay-rollback-and-overvram-shannon"
          "requirement <'REQ-EDVM-69'> CudaZeroReplayMultiSlotGdnAndBatchedVce2Req"
          "requirement <'REQ-EDVM-70'> CudaOverVramAsyncDoubleBufferShannonReq")
        (sysml-contract
          "compiler/structural-context/edvm-cuda-hybrid-spec-tree-and-overvram-m16"
          "requirement <'REQ-EDVM-71'> CudaHybridGdnOoppMultiBranchSpecTreeReq"
          "requirement <'REQ-EDVM-72'> CudaCachedTapeOverVramM16AutonomousVce2Req")
        (sysml-contract
          "compiler/structural-context/edvm-cuda-shannon-feature-lattice-and-compound-serve"
          "requirement <'REQ-EDVM-73'> CudaShannonYuanxuFeaturePrefixInReq"
          "requirement <'REQ-EDVM-74'> CudaCompoundMultiturnPrefixTreeServingReq")
        (sysml-contract
          "compiler/structural-context/edvm-cuda-pcie-pinned-saturation-and-coop-oopp-longctx"
          "requirement <'REQ-EDVM-75'> CudaPciePinnedWallSaturationAndShannonShatterReq"
          "requirement <'REQ-EDVM-76'> CudaCoopFloat4OoppLongCtxAndDirectoryFeatureReq"))
      (list "KontinuumHeterogeneousEpistemicFederationAndCartridgeProtocol"
            "KontinuumEdvmVocabCentroidEpilogueAndTriFabricScheduler"
            "KontinuumEdvmCudaBlindTapeAndDynamicShannonProbe"
            "KontinuumEdvmCudaHardwareCeilingAndShannonBreakthrough"
            "KontinuumEdvmCudaTensorCoreOoppAndWholeModelGraph"
            "KontinuumEdvmCudaWholeModelCeilingAndSpecPrefill"
            "KontinuumEdvmCudaAutonomousSpecVceAndPrefixReuse"
            "KontinuumEdvmCudaZeroReplayRollbackAndOverVramShannon"
            "KontinuumEdvmCudaHybridSpecTreeAndOverVramM16"
            "KontinuumEdvmCudaShannonFeatureLatticeAndCompoundServe"
            "KontinuumEdvmCudaPciePinnedSaturationAndCoopOoppLongCtx")
      (list
        (lean-proof "BeyondTransformerEdvm/CrossSiliconShannonChannelLaw"
          "shannon_source_channel_subsumes_degenerate_roofline"
          "roofline_optimal_dense_engine_energy_per_info_bit_refuted"
          "asymmetric_vector_vs_matrix_phase_transition_optimal"
          "interval_colored_pingpong_superwave_zero_interstage_hbm")
        (lean-proof "BeyondTransformerEdvm/CrossArchFederationAndSelfEvolution"
          "cross_arch_two_tier_router_hidden_dim_invariant_and_vocab_safe"
          "multihop_tropical_risk_monotone_and_non_laundering")
        (lean-proof "BeyondTransformerEdvm/ByzantineEpistemicMechanismDesign"
          "honest_cross_silicon_peer_never_falsely_slashed"
          "staked_epistemic_mechanism_strictly_incentive_compatible")
        (lean-proof "BeyondTransformerEdvm/FrontierLiteratureFalsificationAndSubsumption"
          "two_sort_epistemic_hub_strictly_dominates_pairwise_kv_translation_adapters"
          "pairwise_hybrid_kv_translation_linear_scaling_refuted")
        (lean-proof "BeyondTransformerEdvm/TwoSidedNeuralSpacetimeAndHeterogeneousCartridgeLaw"
          "e_univ_cartridge_cross_arch_admissible_where_e_iso_fails_closed"
          "oestm_dred_premise_retraction_immediately_revokes_graduated_l0_cartridge"
          "spacetime_cartridge_selective_recertification")
        (lean-proof "BeyondTransformerEdvm/VocabCentroidEpilogueAndTriFabricSchedulerLaw"
          "tfs1_tb5_overflow_conservation_2m_scaling_and_honest_tie_zero_false_slashes"
          "tfs_f1_naive_tie_slashing_of_honest_cross_silicon_peer_refuted"
          "vce_tfs4_selective_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/CudaBlindTapeAndDynamicShannonProbeLaw"
          "cbt1_cuda_blind_256b_tape_zero_new_ffi_and_single_stream_cost_dominance"
          "cbt_f1_naive_hardcoded_sm_or_extra_ffi_actuator_refuted"
          "dsp1_zero_hardcoding_64b_register_probe_and_shannon_channel_soundness"
          "dsp_f1_naive_hardcoded_sku_table_or_unvalidated_magic_refuted"
          "cbt_dsp4_selective_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/CudaHardwareCeilingAndShannonBreakthroughLaw"
          "hcs1_zero_shackle_thin_actuator_and_dp4a_hardware_ceiling_dominance"
          "scb1_shannon_vce_spec_tree_shatters_physical_dram_wall"
          "scb_f1_roofline_g1_trapped_at_hardware_wall"
          "hcs_scb4_selective_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/CudaTensorCoreOoppAndWholeModelGraphLaw"
          "tcp1_dynamic_tc_mma_and_oopp_block_sparse_dominates_simt_and_dense_tc"
          "tcp_f1a_dense_flash_attention_cannot_prune_kv_blocks"
          "tcp_f1b_dense_flash_attention_or_fp16_accum_refuted"
          "wmg1_zero_pytorch_in_vram_cugraph_and_async_double_buffer_dominance"
          "wmg_f1_pytorch_vram_tax_oom_refuted"
          "tcp_wmg4_selective_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/CudaWholeModelCeilingAndSpecPrefillLaw"
          "wcs1_zero_seek_fused_whole_model_dominates_baseline"
          "wcs2_and_wcs3_spec_wave_shatters_dram_wall_and_tc_oopp_prefill_dominates"
          "wcs_f1a_single_token_decode_trapped_at_dram_wall"
          "wcs_f1b_naive_single_token_and_corrupt_rollback_refuted"
          "wcs4_selective_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/CudaAutonomousSpecVceAndPrefixReuseLaw"
          "asv_f1a_isotropic_high_dim_cauchy_schwarz_barrier"
          "asv1_conformal_vce2_prunes_and_exact_fails_closed"
          "asv2_and_asv3_autonomous_spec_and_prefix_reuse_shatter_walls"
          "asv_f1b_stale_prefix_and_oracle_peeking_refuted"
          "asv4_selective_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/CudaZeroReplayRollbackAndOverVramShannonLaw"
          "zrr1_zero_replay_gdn_and_batched_vce2_dominance"
          "zrr_f1_legacy_replay_penalty_refuted"
          "ovs1_overvram_async_streaming_fits_and_shatters_pcie_wall"
          "ovs_f1_oom_and_m1_pcie_trap_refuted"
          "zrr_ovs4_selective_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/CudaHybridSpecTreeAndOverVramM16Law"
          "hst1_hybrid_gdn_oopp_spec_tree_dominates_single_chain"
          "hst_f1_single_chain_collapse_and_replay_refuted"
          "ovm1_cached_tape_overvram_m16_shatters_pcie_wall"
          "ovm_f1_uncached_oom_and_pcie_trap_refuted"
          "hst_ovm4_selective_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/CudaShannonFeatureLatticeAndCompoundServingLaw"
          "csf1_l4_cuda_shannon_feature_admitted"
          "csf_f1_flat_reexport_and_c_shackle_refuted"
          "cms1_l4_compound_multiturn_tree_admitted"
          "cms_f1_leaky_dred_and_replay_serving_refuted"
          "csf_cms4_selective_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/CudaPciePinnedSaturationAndCoopOoppLaw"
          "pps1_two_phase_pcie_wall_saturation_and_shannon_shatter"
          "pps_f1_pageable_trap_or_c_shackle_refuted"
          "cop1_coop_float4_oopp_longctx_and_directory_feature_admitted"
          "cop_f1_scalar_oopp_cliff_and_flat_file_pollution_refuted"
          "pps_cop4_selective_recertification_discharges_one_of_five"))
      (list
        (quint-model "beyond_transformer_frontier_falsification_spec"
          "positiveBeyondTransformerFrontierFalsificationLifecycleTest")
        (quint-model "beyond_transformer_vocab_centroid_tri_fabric_spec"
          "positiveBeyondTransformerVocabCentroidTriFabricLifecycleTest")
        (quint-model "beyond_transformer_cuda_blind_tape_spec"
          "positiveBeyondTransformerCudaBlindTapeLifecycleTest")
        (quint-model "beyond_transformer_cuda_ceiling_breakthrough_spec"
          "positiveBeyondTransformerCudaCeilingBreakthroughLifecycleTest")
        (quint-model "beyond_transformer_cuda_tensorcore_oopp_spec"
          "positiveBeyondTransformerCudaTensorCoreOoppLifecycleTest")
        (quint-model "beyond_transformer_cuda_whole_model_spec_spec"
          "positiveBeyondTransformerCudaWholeModelSpecLifecycleTest")
        (quint-model "beyond_transformer_cuda_autonomous_spec_prefix_spec"
          "positiveBeyondTransformerCudaAutonomousSpecPrefixLifecycleTest")
        (quint-model "beyond_transformer_cuda_zero_replay_overvram_spec"
          "positiveBeyondTransformerCudaZeroReplayOverVramLifecycleTest")
        (quint-model "beyond_transformer_cuda_hybrid_tree_overvram_m16_spec"
          "positiveBeyondTransformerCudaHybridTreeOverVramM16LifecycleTest")
        (quint-model "beyond_transformer_cuda_shannon_feature_lattice_spec"
          "positiveCudaShannonFeatureAndCompoundMultiturnTest")
        (quint-model "beyond_transformer_cuda_pcie_pinned_coop_oopp_spec"
          "positiveCudaPciePinnedSaturationAndCoopOoppTest"))
      (list
        (cbmc-harness "epistemic-federation-staging-ring-c11" "int main")
        (cbmc-harness "vocab-centroid-epilogue-tri-fabric-c11" "int main")
        (cbmc-harness "cuda-blind-tape-shannon-probe-c11" "int main")
        (cbmc-harness "cuda-ceiling-shannon-breakthrough-c11" "int main")
        (cbmc-harness "cuda-tensorcore-oopp-whole-model-graph-c11" "int main")
        (cbmc-harness "cuda-whole-model-ceiling-spec-prefill-c11" "int main")
        (cbmc-harness "cuda-autonomous-spec-vce-prefix-c11" "int main")
        (cbmc-harness "cuda-zero-replay-overvram-shannon-c11" "int main")
        (cbmc-harness "cuda-hybrid-gdn-tree-overvram-m16-c11" "int main")
        (cbmc-harness "cuda-shannon-feature-lattice-compound-c11" "int main")
        (cbmc-harness "cuda-pcie-pinned-coop-oopp-c11" "int main"))
      "8" #t
      ["std/contracts/shannon-channel.ss" "runtime/edvm/silicon-channel.ss"
       "runtime/edvm/shannon-channel-ablation.ss" "std/algorithms/epistemic-federation.ss"
       "runtime/edvm/federation.ss" "runtime/edvm/cartridge-graduation.ss"
       "router/epistemic-fabric-scheduler/objects.ss"
       "server/http-plane/weave-epistemic-fabric-epilogue-ingress.ss"
       "runtime/inference-engine/features/cuda/silicon-probe.ss"
       "runtime/inference-engine/features/cuda/interface.ss"]
      ["SHANNON_SUBSUMES_ROOFLINE" "TWO_SORT_2M_SCALING" "TIER0_ZERO_GPU_MOUNT" "TIERC_ZERO_HONEST_SLASH"])))
