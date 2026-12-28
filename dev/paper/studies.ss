;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Beyond-Transformer EDVM Paper Monograph and Four-Plane Study Registry
;;; (`dev/paper/studies.ss`: SysML v2 <-> Lean 4 <-> Quint <-> CBMC <-> Live Crucible).

(import "./study-dsl.ss")

(export
  ideas
  (import: "./study-dsl.ss"))

(def ideas
  (list
    (edvm-study
      'edvm-causal-manifold-and-cone-plasticity
      "Quaternary Right-Affine Hybrid Causal Manifold and Continuation-Cone Plasticity"
      "https://arxiv.org/abs/2612.32186 | https://arxiv.org/abs/2612.29462 | https://arxiv.org/abs/2610.05484"
      "dev/paper/edvm-causal-manifold-and-cone-plasticity.org"
      "How can a hybrid Gated-DeltaNet + Short-Conv1D + GQA + Sparse-MoE runtime excise contradicted premises in O(w_conv - 1) and isolate speculative TTT fast weights with zero second-order Hessian rollback taint?"
      "See dev/paper/edvm-causal-manifold-and-cone-plasticity.org. Right-affine Gated-DeltaNet operator composition and cached boundary seam taps achieve 0-ULP Diamond-DAG excision and machine-precision sequential seam surgery without token-zero re-prefill, while SRFI-226 continuation-cone LoRA-WY epilogues keep base weights immutable (hessian_retraction_taint_ulp == 0) under LeanPoo.FFI quiescent SkillCartridge consolidation."
      "Extend hardware persistent megakernel WY seam fusion across multi-socket unified-memory topologies under open Pareto governance."
      (sysml-contract
        "compiler/structural-context/beyond-transformer-edvm-constitution"
        "requirement <'REQ-EDVM-1'> QuaternarySemigroupAndSiPlasticityReq"
        "requirement <'REQ-EDVM-2'> AcidConformalConsolidationAndRankREpilogueReq"
        "requirement <'REQ-EDVM-22'> SiPlasticityHessianIsolationAndCertifiedDflashReq"
        "calc def EdvmConstitutionAdmitted")
      "KontinuumBeyondTransformerEdvm"
      (list
        (lean-proof "BeyondTransformerEdvm/QuaternaryStateAndAcidPlasticity"
          "quaternary_semigroup_action_homomorphism" "si_plasticity_orthogonal_excision_zero_taint"
          "acid_ttt_consolidation_firewall_sound" "rank_r_epilogue_strictly_beats_per_branch_dense")
        (lean-proof "BeyondTransformerEdvm/FrontierLiteratureFalsificationAndSubsumption"
          "srfi226_si_plasticity_cone_isolation_eliminates_hessian_cross_target_taint"
          "inplace_uttt_hessian_coupled_update_leaves_retraction_taint_refuted"))
      (quint-model "beyond_transformer_edvm_spec" "positiveEdvmFiveDimLifecycleTest")
      (cbmc-harness "quaternary-state-surgery-c11" "int main")
      "8" #t
      ["runtime/edvm/ssm-algebra.ss" "runtime/edvm/ssm-manifold.ss"
       "runtime/edvm/manifold-block-envelope.ss" "runtime/edvm/manifold-state.ss"
       "std/algorithms/si-plasticity-morphism.ss"]
      ["HYBRID_DAG_0ULP" "SEAM_SURGERY_OK" "CONE_PLASTICITY_0TAINT"])

    (edvm-study
      'edvm-virtual-memory-and-progressive-bitplanes
      "EMUU-KV Zero-Pointer Subsumption, Outward SGPT Virtual Memory, and Progressive Bitplanes"
      "https://arxiv.org/abs/2611.33625 | https://arxiv.org/abs/2611.38968 | https://arxiv.org/abs/2610.11214"
      "dev/paper/edvm-virtual-memory-and-progressive-bitplanes.org"
      "How can episodic attention demote to an O(log N) virtual-memory page fault over zero-pointer EMUU-KV bitplanes with zero delayed-needle drops, zero zombie mounts, and zero narrow-margin quantization flips?"
      "See dev/paper/edvm-virtual-memory-and-progressive-bitplanes.org. Zone-0-pinned Super32 outward [K_min, K_max] intervals fault back delayed-salience clauses at 100% recall while reading < 50% physical KV bytes; canonical pre-RoPE DRed intersection achieves 0-ULP non-prefix clause excision; CEGAR MSB -> LSB dominance escalation eliminates static 4-bit argmax flips."
      "Couple adaptive Super32 bitplane prefetch directly to multi-host RDMA/TB5 Split-Merkle delta cut migration."
      (sysml-contract
        "compiler/structural-context/beyond-transformer-edvm-constitution"
        "requirement <'REQ-EDVM-7'> SpectralGramianCertificateAndAttentionAsPageFaultReq"
        "requirement <'REQ-EDVM-10'> EpistemicVirtualMemoryAndSgptDredPagingReq"
        "requirement <'REQ-EDVM-14'> ProgressiveBitplanePagingAndCompoundRiskConservationReq"
        "requirement <'REQ-EDVM-17'> EmuuKvZeroPointerColumnarSubsumptionReq"
        "requirement <'REQ-EDVM-18'> EmuuKvNonPrefixCanonicalClauseEquivalenceAndDeltaCutReq"
        "requirement <'REQ-EDVM-21'> Q4HybridSeamAndDelayedSalienceSgptSafetyReq")
      "KontinuumBeyondTransformerEdvm"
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
          "sgpt_tier_demoted_outward_interval_zero_delayed_query_drops"))
      (list
        (quint-model "beyond_transformer_emuu_subsumption_spec"
          "positiveBeyondTransformerEmuuSubsumptionLifecycleTest")
        (quint-model "beyond_transformer_concurrency_bitplane_spec"
          "positiveBeyondTransformerConcurrencyBitplaneLifecycleTest"))
      (cbmc-harness "sgpt-si-plasticity-morphism-c11" "int main")
      "8" #t
      ["runtime/edvm/forward-manifold.ss"
       "runtime/edvm/canonical-cut-migration.ss"
       "runtime/epistemic-attention/sgpt-cegar-actuator.ss"
       "std/algorithms/sgpt-page-table.ss"]
      ["GQAMOE_DRED_0ULP" "SGPT_NEEDLE_RECALL_OK" "CEGAR_ESCALATION_0FLIP"])

    (edvm-study
      'edvm-concept-quotient-and-bellman-spacetime
      "Multi-Rate Concept Manifold, Maxwell's Demon Vocabulary Quotient, and Bellman Latent Spacetime"
      "https://arxiv.org/abs/2611.22191"
      "dev/paper/edvm-concept-quotient-and-bellman-spacetime.org"
      "When can decode prune cold LM-Head clusters with strict 0-ULP argmax identity, loop continuously in latent space without desynchronizing GDN/RoPE coordinates, and recover mid-denoising multi-hop drift in block diffusion?"
      "See dev/paper/edvm-concept-quotient-and-bellman-spacetime.org. Outward-rounded IEEE-754 Cauchy-Schwarz cluster bounds prune > 70% cold LM-Head rows with 100% 0-ULP argmax parity including rare cold symbols; gdnRoMode=1 pins kvPos == gdnSteps == ropePos up to the division-free Bellman knee; certificate-gated SGPT x DFlash faults delta blocks on mid-step drift; plasticityEpoch-fenced L0 TLB short-circuits verified morphisms at 0 GPU wakes."
      "Synthesize hardware-fused centroid-bound registers inside persistent LM-Head tile pipelines across quantized safetensors and GGUF strata."
      (sysml-contract
        "compiler/structural-context/beyond-transformer-edvm-constitution"
        "requirement <'REQ-EDVM-3'> CoordinatePinnedLatentLoopAndThreeRegimeSpacetimeReq"
        "requirement <'REQ-EDVM-4'> PlasticityFencedL0AndCompoundMemoryLendingReq"
        "requirement <'REQ-EDVM-8'> TypedUnitsTwoSidedSpineDepthAndBellmanDflashReq"
        "requirement <'REQ-EDVM-11'> MultiRateConceptManifoldAndExactVocabQuotientReq"
        "requirement <'REQ-EDVM-24'> ConformalSpacetimeElasticMoeAndHeterogeneousCartridgeReq")
      "KontinuumBeyondTransformerEdvm"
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
          "naive_layerskip_desynchronizes_upper_recurrent_spine_refuted"))
      (list
        (quint-model "beyond_transformer_evm_concept_spec"
          "positiveBeyondTransformerEvmConceptLifecycleTest")
        (quint-model "beyond_transformer_deep_dive_spec"
          "positiveBeyondTransformerDeepDiveLifecycleTest"))
      (list
        (cbmc-harness "vocab-quotient-maxwell-demon-c11" "int main")
        (cbmc-harness "latent-loop-bellman-dflash-c11" "int main")
        (cbmc-harness "compositional-forward-manifold-c11" "int main")
        (cbmc-harness "spacetime-cartridge-and-actor-mesh-c11" "int main"))
      "8" #t
      ["std/algorithms/vocab-quotient-index.ss"
       "runtime/inference-engine/forward-kernels.ss"
       "runtime/edvm/compositional-serving.ss"
       "runtime/edvm/latent-loop-controller.ss"
       "runtime/edvm/two-sided-spacetime.ss"
       "runtime/edvm/conformal-spacetime-governor.ss"
       "runtime/edvm/physical-elastic-moe-slab.ss"
       "std/algorithms/si-plasticity-morphism.ss"]
      ["VOCAB_QUOTIENT_0ULP" "BELLMAN_DFLASH_ALIGNED" "L0_TLB_FENCED"])

    (edvm-study
      'edvm-micro-quantum-and-holographic-evolution
      "Preemptive SRFI-226 Micro-Quanta, Holographic MoE Co-Routing, and Proof-Carrying Pareto Evolution"
      "https://srfi.schemers.org/srfi-226/ | https://srfi.schemers.org/srfi-230/"
      "dev/paper/edvm-micro-quantum-and-holographic-evolution.org"
      "How can multi-millisecond hydrations and online kernel evolution avoid Head-of-Line decode stalls, divorced MoE cold-cache stalls, IPC proof serialization tax, and static architectural lock-in?"
      "See dev/paper/edvm-micro-quantum-and-holographic-evolution.org. Delimited Zero-GC SRFI-226 one-shot micro-quanta cap interactive decode wait with 0 copied tensor bytes; Plane-0 holographic expert lookahead overlaps cold-expert DMA without Base-Core eviction or zombie staging; open 4D Pareto POO/C3 evolution verifies C3 precedence and O(|Delta deps|) closePending obligations in-process via sub-20ns LeanPoo.FFI."
      "Couple hardware performance-counter feedback loops into quiescent 4D Pareto S-Tile-Lang Super-Wave promotion."
      (sysml-contract
        "compiler/structural-context/beyond-transformer-edvm-constitution"
        "requirement <'REQ-EDVM-12'> SixLayerPooRankedContractAndFailClosedEnvelopeReq"
        "requirement <'REQ-EDVM-13'> SpeculativeEpistemicConcurrencyAndSingleFlightReq"
        "requirement <'REQ-EDVM-15'> PreemptiveSrfi226MicroQuantumAndZeroCopyHolReq"
        "requirement <'REQ-EDVM-16'> OpenEndedParetoEvolutionAndNoTerminalCeilingReq"
        "requirement <'REQ-EDVM-19'> HolographicContextMoeLookaheadCoRoutingReq"
        "requirement <'REQ-EDVM-20'> ZeroSerializationProofCarryingQuiescentAdmissionReq"
        "requirement <'REQ-EDVM-25'> TwoPhaseLockFreeActorNmEpistemicWaveMeshReq"
        "requirement <'REQ-EDVM-26'> FullDuplexEpistemicDirectorAndMultiHopAscentFirewallReq"
        "requirement <'REQ-EDVM-27'> VectorizedQuadLutElasticSlabAndGenerationGuardedRefinementReq"
        "requirement <'REQ-EDVM-28'> SelfAcceleratingMultiTurnEpistemicSessionReq"
        "requirement <'REQ-EDVM-29'> ConcurrentAbaFencedEoRARefinementAndDualTrackFederationReq"
        "requirement <'REQ-EDVM-33'> RouterKernelStileSuperwaveAndSubturnWeaveHandoffReq"
        "requirement <'REQ-EDVM-34'> WeaveServerZeroTrustSelfSharpeningGatewayReq"
        "requirement <'REQ-EDVM-35'> RouterWeaveZeroCopySplitMerkleSubturnStateMigrationReq"
        "requirement <'REQ-EDVM-36'> WeaveMultiAgentQuotientForestAndQuiescentParetoSelfTuningReq"
        "requirement <'REQ-EDVM-37'> RouterKernelQuiescentChampionAndVsyncPersistentSuperwaveReq"
        "requirement <'REQ-EDVM-38'> HttpWeaveSubturnMigrationAndFivePlaneFencedParetoForestReq"
        "requirement <'REQ-EDVM-39'> ProgressiveCegarSplitMerkleAndFusedVocabQuotientSuperwaveReq"
        "requirement <'REQ-EDVM-40'> WeaveBucket3PingPongSigkillFailoverAndTombstoneMonotonicityReq"
        "requirement <'REQ-EDVM-41'> SpacetimeBellmanThinkingAndEphemeralCotKvGovernorReq"
        "requirement <'REQ-EDVM-42'> WeaveBucket1ZeroWaveCartridgeAndTombstoneDecrystallizationReq")
      "KontinuumBeyondTransformerEdvm"
      (list
        (lean-proof "BeyondTransformerEdvm/PreemptiveMicroQuantumAndOpenEvolution"
          "srfi226_zero_copy_micro_quantum_hol_bound" "open_ended_strictly_better_pareto_extensibility"
          "micro_quantum_envelope_patch_selective_recertification")
        (lean-proof "BeyondTransformerEdvm/HolographicCoRoutingAndProofCarryingAdmission"
          "holographic_corouting_overlap_strictly_dominates_divorced_reactive_moe"
          "dred_fenced_base_core_protected_corouting_zero_hot_eviction_and_zombie_staging"
          "turn_quiescent_shadow_firewall_swap_zero_midwave_tearing_and_toctou")
        (lean-proof "BeyondTransformerEdvm/SpeculativeEpistemicConcurrencyAndCausalStm"
          "orthogonal_epistemic_stm_commutes_and_preserves_reads" "epoch_fenced_single_flight_promise_sound_and_dominant")
        (lean-proof "BeyondTransformerEdvm/ConformalSpacetimeAndActorMeshClosureLaw"
          "runRiskSchedule_conserved" "fail_closed_lossy_with_zero_budget_lossless_gain"
          "two_phase_parallel_commutes_and_blocks_stale_l0" "nonprefix_actor_mesh_canonical_dedup_strict" "conformal_mesh_selective_recertification")
        (lean-proof "BeyondTransformerEdvm/ElasticSlabVectorKernelAndAsyncRefinementSoundness"
          "quad_lut_dot_exact_eq_scalar" "factored_block_scale_exact_eq_distributed")
        (lean-proof "BeyondTransformerEdvm/FullDuplexEpistemicDirectorClosureLaw"
          "fded1_compound_duplex_shannon_dominance" "fded_f1_laundered_four_hop_injection_refutes_single_hop"
          "fded2_any_tainted_ancestor_blocks_ungranted_privileged_and_graduation"
          "fded3_barge_in_preserves_base_core_and_clears_unpinned_dead_clause" "fded4_selective_director_policy_recertification")
        (lean-proof "BeyondTransformerEdvm/SelfAcceleratingSessionAndFederatedRefinementLaw"
          "sas1_multi_turn_monotonic_self_acceleration" "sas_f1_shared_anchor_causes_cross_subgoal_false_drift"
          "frm_f1a_shannon_q4_dimension_crossover" "frm1_midflight_tier_transition_blocks_aba_stale_overwrite"
          "frm2_honest_peer_never_slashed_and_byzantine_never_mounted" "sas_frm3_selective_policy_recertification")
        (lean-proof "BeyondTransformerEdvm/HierarchicalPlasticJepaAndMeshLaw"
          "hjepa_two_timescale_rollout_dominates_flat_and_reanchors_drift"
          "cone_isolated_world_plasticity_contracts_error_with_zero_sibling_taint"
          "jepa_actor_mesh_and_moe_lookahead_dominate_manual_digest_and_reactive_paging")
        (lean-proof "BeyondTransformerEdvm/JepaSpeculativeCascadeAndCrystalFederationLaw"
          "jepa_speculative_cascade_dominates_blind_token_tree_and_preserves_0ulp"
          "hjepa_capsule_seeds_heterogeneous_peer_zero_wave_crystal_with_byzantine_and_taint_immunity"
          "jepa_speculative_and_crystal_federation_selective_recertification")
        (lean-proof "BeyondTransformerEdvm/ZeroStallPrepackAndSmpBatchedMoeSoundness" "prepack_budget_positive_iff_nominal")
        (lean-proof "BeyondTransformerEdvm/EndogenousWeaveRouterLaw"
          "ewr1_endogenous_substrate_eliminates_external_classifier_waves"
          "ewr2a_weave_joint_shannon_strictly_dominates_vllm_1d_prefix"
          "ewr2b_weave_zero_cross_tenant_and_cross_arch_iso_leak" "ewr4_selective_weave_router_policy_recertification")
        (lean-proof "BeyondTransformerEdvm/SpeculativeTreeAndOnlinePlasticityLaw"
          "set1b_matched_two_level_tree_yields_three_exact_0ulp_tokens" "ojp1a_frobenius_ball_clamp_never_exceeds_lipschitz_cap"
          "ojp1d_non_lifo_dred_excision_exact_orthogonal_parity" "set_ojp3_selective_spec_plasticity_policy_recertification")
        (lean-proof "BeyondTransformerEdvm/JepaCausalMonoidAndPyramidalLandmarkLaw"
          "jepa_causal_monoid_rollout_eliminates_refuted_counterfactuals_and_forbids_spurious_unknown"
          "pyramidal_fwht_bounding_box_monoid_zero_false_negatives_and_paraphrase_recall"
          "agm_dred_tombstone_closure_zero_zombie_landmarks_and_crystals" "jepa_causal_pyramidal_selective_recertification")
        (lean-proof "BeyondTransformerEdvm/ClosedLoopJepaSpecTreeAndWeaveEpochLaw"
          "clj1_premise_gated_calibrated_spec_tree_strictly_dominates_open_loop"
          "clj2_weave_jepa_landmark_affinity_strictly_dominates_block_blind_and_vllm"
          "clj3_atomic_multi_store_dred_epoch_revocation_zero_zombies" "clj4_closed_loop_selective_recertification_one_of_five")
        (lean-proof "BeyondTransformerEdvm/RouterKernelSuperwaveAndWeaveServerLaw"
          "rks1b_pingpong_superwave_eliminates_interstage_hbm_spill"
          "rks2_subturn_weave_handoff_dominance_and_tenant_isolation"
          "wgs1_byzantine_quarantine_and_tenant_firewall_zero_leak"
          "wgs2a_self_sharpening_calibrated_jepa_prunes_strictly_more_ood_distractors"
          "wgs3_selective_router_kernel_weave_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/HoistedBatchSpecTreeAndLiveJepaServingLaw"
          "hbs1_hoisted_batch_spec_tree_strict_dram_dominance_and_0ulp_parity"
          "hbs2_single_superwave_hoisted_tree_dominates_serial_cascade_and_unhoisted"
          "hbs3_live_http_spec_serving_epoch_fenced_and_atomic_dred_rollback"
          "hbs4_hoisted_serving_selective_recertification_one_of_five")
        (lean-proof "BeyondTransformerEdvm/UnifiedBatchedSpecTreeAndOpenCascadeLaw"
          "unified_hoisted_strictly_dominates_ffn_only"
          "persistent_smp_pool_strictly_fewer_spawns"
          "open_cascade_admits_appended_safe_regime"
          "open_cascade_regime_extension_recertifies_one_of_five")
        (lean-proof "BeyondTransformerEdvm/WeaveSubturnMigrationAndParetoForestLaw"
          "wsm1a_subturn_split_merkle_wire_strictly_dominates_monolithic_ship"
          "wsm1b_srfi226_zero_copy_micro_quantum_hol_strictly_dominates_monolithic_and_copy"
          "wsm2_cross_arch_blocks_e_iso_and_mounts_e_univ_zero_wave"
          "wpf1a_multi_agent_single_flight_forest_strictly_dominates_uncoalesced_herd"
          "wpf3_selective_weave_migration_pareto_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/PersistentSpecTreeArenaAndStatefulClusterLaw"
          "persistent_arena_strictly_fewer_spawns"
          "persistent_arena_strictly_fewer_scratch_allocs"
          "stateful_retract_advances_epoch_strictly"
          "arena_capacity_tuning_recertifies_one_of_five")
        (lean-proof "BeyondTransformerEdvm/MlaFlatKvSpecTreeAndTombstoneEvictionLaw"
          "hoisted_mla_dram_strictly_less_than_serial"
          "flat_kv_hoisted_allocs_strictly_less"
          "tombstone_rejects_stale_worker_after_eviction_reopen"
          "evict_one_session_zero_zombie_conservation"
          "mft_max_sessions_tuning_recertifies_one_of_five")
        (lean-proof "BeyondTransformerEdvm/QuiescentSuperwaveEvolutionAndHttpWeaveForestLaw"
          "qse1a_vsync_persistent_superwave_strictly_dominates_unfused_and_zero_cache_pollution"
          "qse1b_quiescent_staging_zero_midturn_tear_drain_coherence_and_quarantine_block"
          "hwf1_http_weave_zero_cross_arch_iso_and_cross_tenant_forest_leaks"
          "hwf2_atomic_five_plane_dred_retraction_eliminates_all_zombies_and_bumps_superwave_cache"
          "qse_hwf3_selective_quiescent_superwave_http_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/ThinkingConvergenceAndEphemeralCotKvLaw"
          "exact_lossless_firewall_never_forces_close"
          "early_convergence_strictly_dominates_unbounded_cot"
          "retracted_think_span_zero_active_bleed"
          "retracted_think_span_audit_view_exact_recall"
          "tcc_spin_threshold_tuning_recertifies_one_of_five")
        (lean-proof "BeyondTransformerEdvm/CotPathologyTurnBoundaryAndDeadBranchLaw"
          "turn_boundary_retract_resolves_prefix_vs_strip_dilemma"
          "cp_f1a_naive_strip_refuted_by_body_reprefill"
          "cp_f1b_naive_keep_refuted_by_turn2_bleed"
          "dead_branch_tombstone_zeroes_anchoring_for_future_queries"
          "stagnation_breaks_paraphrased_overthinking_zero_extra_waves"
          "cp_stagnation_tuning_recertifies_one_of_five")
        (lean-proof "BeyondTransformerEdvm/ProgressiveCegarCutAndPingPongFailoverLaw"
          "pcf1_cegar_progressive_split_merkle_strict_wire_dominance_and_zero_winner_flip"
          "pcf2_fused_vocab_quotient_dfa_epilogue_exact_winner_and_dram_dominance"
          "pcf3_pingpong_bucket3_atomic_generation_zero_torn_cut_and_bounded_tail_takeover"
          "wpf_failover1_tombstone_fenced_sigkill_takeover_zero_reprefill_and_zero_zombie_resurrection"
          "pcf_wpf3_selective_progressive_failover_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/SpacetimeThinkingAndCartridgeSelfAccelLaw"
          "stc1_exact_lossless_firewall_and_gdn_ro_early_spacetime_dominance"
          "stc2_ephemeral_cot_kv_zero_bleed_audit_recall_and_spine_subdepth_dominance"
          "stc3_multiturn_bucket1_e_univ_monotonic_staircase_and_taint_e_iso_firewall"
          "stc4_dred_and_tombstone_monotonic_join_instant_l0_decrystallization"
          "stc5_selective_spacetime_cartridge_recertification_discharges_one_of_five")
        (lean-proof "BeyondTransformerEdvm/VirtualPrefixCotAlignmentAndMultiTurnLaw"
          "vpa1_virtual_span_skip_achieves_zero_body_reprefill_and_rope_monotonicity"
          "vpa_f1_refutes_linear_prefix_under_client_strip"
          "vpa2_archived_think_persists_across_subsequent_turns"
          "vpa2_all_prior_archived_spans_preserved_inductively"
          "vpa_f2_refutes_single_slot_think_overwrite"
          "vpa3_logprob_entropy_bounded_zero_wave_and_lossless_safe"
          "vpa4_entropy_tuning_recertifies_one_of_five")
        (lean-proof "BeyondTransformerEdvm/SsmCotCleanCheckpointAndDiskSpanLaw"
          "ssm_cot_1_clean_checkpoint_compaction_zero_taint_and_zero_turn2_reprefill"
          "ssm_cot_f1_kv_mask_only_refuted_on_hybrid_ssm" "vpa_bpe_1_delimiter_absorbed_resync_preserves_rope_and_zero_ghosts"
          "vpa_bpe_f1_naive_unmasked_skip_refuted" "disk_span_1_verified_sidecar_prevents_zombie_resurrection"
          "disk_span_f1_no_sidecar_zombie_resurrection_refuted" "ssm_cot_and_disk_span_selective_recertification")
        (lean-proof "BeyondTransformerEdvm/CausalChunkedPrefillAndZeroWaveEntropyLaw"
          "ccp1_causal_chunked_exact_and_weight_shared" "ccp_f1_refutes_unordered_future_leak"
          "slm1_selective_final_chunk_saves_nonfinal" "slm_f1_refutes_unconditional_lmhead"
          "zwe1_safe_thinking_invariants" "zwe_f1_refutes_legacy_thinking_bugs"
          "ccp_zwe_selective_recertification"))
      (list
        (quint-model "beyond_transformer_quantum_evolution_spec" "positiveBeyondTransformerQuantumEvolutionLifecycleTest") (quint-model "beyond_transformer_holographic_admission_spec" "positiveBeyondTransformerHolographicAdmissionLifecycleTest")
        (quint-model "beyond_transformer_spacetime_mesh_spec" "positiveBeyondTransformerSpacetimeMeshLifecycleTest") (quint-model "beyond_transformer_duplex_director_slab_spec" "positiveBeyondTransformerDuplexDirectorSlabLifecycleTest")
        (quint-model "beyond_transformer_self_accelerating_federation_spec" "positiveBeyondTransformerSelfAcceleratingFederationLifecycleTest") (quint-model "beyond_transformer_jepa_duplex_spec" "positiveBeyondTransformerJepaDuplexLifecycleTest")
        (quint-model "beyond_transformer_weave_router_speculative_plasticity_spec" "positiveBeyondTransformerWeaveRouterSpeculativePlasticityLifecycleTest") (quint-model "beyond_transformer_router_kernel_weave_server_spec" "positiveBeyondTransformerRouterKernelWeaveServerLifecycleTest")
        (quint-model "beyond_transformer_hoisted_spec_tree_serving_spec" "positiveBeyondTransformerHoistedSpecTreeServingLifecycleTest") (quint-model "beyond_transformer_unified_spec_tree_cascade_spec" "positiveUnifiedBatchedSpecTreeAndOpenCascadeTest")
        (quint-model "beyond_transformer_weave_migration_pareto_forest_spec" "positiveBeyondTransformerWeaveMigrationParetoForestLifecycleTest") (quint-model "beyond_transformer_persistent_arena_cluster_spec" "positivePersistentArenaAndStatefulClusterTest")
        (quint-model "beyond_transformer_mla_tombstone_cluster_spec" "positiveMlaFlatKvAndTombstoneEvictionTest") (quint-model "beyond_transformer_quiescent_superwave_http_forest_spec" "positiveBeyondTransformerQuiescentSuperwaveHttpForestLifecycleTest")
        (quint-model "beyond_transformer_thinking_convergence_spec" "positiveThinkingConvergenceAndEphemeralCotKvTest") (quint-model "beyond_transformer_cot_pathology_spec" "runCotPathologyFullLifecycle")
        (quint-model "beyond_transformer_progressive_cut_failover_spec" "positiveBeyondTransformerProgressiveCutFailoverLifecycleTest") (quint-model "beyond_transformer_spacetime_cartridge_governor_spec" "positiveBeyondTransformerSpacetimeCartridgeGovernorLifecycleTest")
        (quint-model "beyond_transformer_virtual_prefix_cot_spec" "runClientStrippedThreeTurnVirtualPrefixAndAudit") (quint-model "beyond_transformer_ssm_cot_and_disk_span_spec" "runSsmCleanCheckpointBpeResyncAndDiskSidecar") (quint-model "beyond_transformer_causal_prefill_and_think_throughput_spec" "runCausalPrefillAndThinkThroughputLifecycle"))
      (list
        (cbmc-harness "silicon-concurrency-and-cascade-c11" "int main") (cbmc-harness "physical-elastic-moe-slab-c11" "int main")
        (cbmc-harness "elastic-slab-vector-kernel-c11" "int main") (cbmc-harness "duplex-epistemic-director-and-jepa-c11" "int main")
        (cbmc-harness "self-accelerating-session-and-federated-refinement-c11" "int main") (cbmc-harness "weave-router-speculative-plasticity-c11" "int main")
        (cbmc-harness "router-kernel-superwave-weave-server-c11" "int main") (cbmc-harness "weave-subturn-migration-pareto-forest-c11" "int main")
        (cbmc-harness "quiescent-superwave-http-weave-forest-c11" "int main") (cbmc-harness "progressive-cegar-cut-pingpong-failover-c11" "int main")
        (cbmc-harness "spacetime-thinking-cartridge-governor-c11" "int main"))
      "65" #f
      ["runtime/edvm/micro-quantum-pareto-governor.ss" "runtime/edvm/oestm-single-flight.ss" "runtime/edvm/holographic-evolution.ss"
       "runtime/edvm/actor-epistemic-mesh.ss" "runtime/edvm/duplex-epistemic-director.ss" "runtime/edvm/self-accelerating-session.ss"
       "runtime/edvm/federated-async-refinement-mesh.ss" "runtime/edvm/jepa-actor-lookahead-mesh.ss" "runtime/edvm/jepa-crystal-federation.ss"
       "runtime/edvm/jepa-causal-landmark-session.ss" "runtime/edvm/jepa-closed-loop-speculative-plasticity.ss"
       "runtime/jepa/world-contracts.ss" "runtime/jepa/speculative-causal-contracts.ss" "runtime/jepa/closed-loop-epoch-contracts.ss"
       "runtime/jepa/hierarchical-plastic-world.ss" "runtime/jepa/speculative-draft-quotient.ss" "runtime/jepa/causal-premise-rollout.ss"
       "runtime/jepa/pyramidal-landmark-tree.ss" "runtime/inference-context/features/org-gql-context/jepa-pyramidal-dred-memory.ss"
       "server/speculative-plane/jepa-speculative-cascade.ss" "server/speculative-plane/closed-loop-jepa-tree-serving.ss"
       "server/http-plane/jepa-cluster-session-eviction.ss" "server/http-plane/jepa-cluster-session-registry.ss"
       "server/http-plane/jepa-cluster-ingress.ss" "server/http-plane/weave-subturn-pareto-forest-ingress.ss"
       "server/http-plane/weave-progressive-failover-ingress.ss" "server/http-plane/weave-spacetime-cartridge-ingress.ss"
       "server/http-plane/epistemic-cascade-telemetry.ss"
       "server/http-plane/epistemic-cascade-turns.ss" "server/http-plane/epistemic-cascade-router.ss"
       "runtime/edvm/speculative-tree-batched-ops.ss" "runtime/edvm/speculative-tree-mla-ops.ss" "runtime/edvm/speculative-tree-session-arena.ss" "runtime/edvm/speculative-epistemic-tree.ss" "runtime/edvm/online-jepa-epistemic-plasticity.ss"
       "router/weave-fabric/objects.ss" "router/weave-fabric/jepa-epistemic-affinity.ss" "router/kernel-superwave/objects.ss"
       "router/weave-handoff/objects.ss" "router/quiescent-superwave/objects.ss"
       "router/progressive-cut-failover/cegar-bitplane-codec.ss" "router/progressive-cut-failover/objects.ss"
       "router/spacetime-cartridge-governor/spacetime-think-ops.ss" "router/spacetime-cartridge-governor/objects.ss"
       "server/idwr-mesh/weave-epistemic-gateway.ss" "server/idwr-mesh/weave-pareto-forest-governor.ss"
       "reasoning/temporal-causality/think-convergence-governor.ss" "reasoning/temporal-causality/think-stagnation-and-branch-governor.ss"
       "runtime/inference-engine/block-isolated-kv-attention.ss" "runtime/inference-engine/virtual-prefix-cot-align.ss" "runtime/inference-engine/ssm-cot-clean-checkpoint.ss" "runtime/inference-engine/batch-causal-prefill.ss" "runtime/inference-engine/batch-causal-ssm.ss"
       "runtime/residency/features/kv-disk-store/cot-span-sidecar.ss" "server/epistemic-plane/think-convergence-plane.ss" "server/epistemic-plane/cot-virtual-prefix-plane.ss"
       "runtime/substrate-bridge/blind-proof-kernel-adapter.ss"]
      ["MICRO_QUANTUM_0COPY" "OESTM_SINGLE_FLIGHT" "HOLO_OVERLAP_DOMINANT" "LEANPOO_C3_SELECTIVE_RECERT"])

    (edvm-study
      'edvm-byzantine-federation-and-shannon-channel
      "Open-Extensible Two-Sort Byzantine Federation and Cross-Silicon Shannon Source-Channel Law"
      "https://arxiv.org/abs/2611.12062"
      "dev/paper/edvm-byzantine-federation-and-shannon-channel.org"
      "How can heterogeneous SSM, GQA, and MLA-MoE models across Apple TB5, Linux RoCEv2, and Ascend HIXL collaborate in linear 2M codecs and break below degenerate G_Shannon=1 Roofline energy/cost without O(M^2) KV translation drift, risk laundering, or honest cross-silicon slashing?"
      "See dev/paper/edvm-byzantine-federation-and-shannon-channel.org. Shannon source-channel coding (G_Shannon > 1) strictly breaks below 100%-utilized degenerate Roofline channel cost across Apple UMA/TB5, NVIDIA SM/RoCEv2, and Ascend UB/HIXL while the 64-byte MAC-authenticated Two-Sort wire protocol over the 32 MiB 4-bucket staging ring scales linearly (2M < M(M-1) for M >= 4), mounts Tier-0 ASCENT + LeanPoo-attested E_univ Lemma Cartridges at 0 GPU waves, quarantines honest [-2*eps_hw, 2*eps_hw] cross-silicon ties at 0 false slashes, and deflects TB5 >10-QP UC overflow idempotently."
      "Benchmark multi-host TB5 librdma and RoCEv2 libibverbs hardware transport latency over Bucket-1 Lemma Cartridges and Bucket-3 Ping-Pong cut failover."
      (sysml-contract
        "compiler/structural-context/heterogeneous-epistemic-federation-and-cartridge-protocol"
        "requirement <'REQ-RFC-0019-1'> TwoSortEpistemicWireEnvelopeAlgebraReq"
        "requirement <'REQ-RFC-0019-2'> ZeroTrustTwoTierByzantineAdmissionAndTakeoverReq"
        "calc def FederationEnvelopeAdmitted")
      "KontinuumHeterogeneousEpistemicFederationAndCartridgeProtocol"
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
          "spacetime_cartridge_selective_recertification"))
      (quint-model "beyond_transformer_frontier_falsification_spec"
        "positiveBeyondTransformerFrontierFalsificationLifecycleTest")
      (cbmc-harness "epistemic-federation-staging-ring-c11" "int main")
      "8" #t
      ["std/contracts/shannon-channel.ss" "runtime/edvm/silicon-channel.ss"
       "runtime/edvm/shannon-channel-ablation.ss" "std/algorithms/epistemic-federation.ss"
       "runtime/edvm/federation.ss" "runtime/edvm/cartridge-graduation.ss"]
      ["SHANNON_SUBSUMES_ROOFLINE" "TWO_SORT_2M_SCALING" "TIER0_ZERO_GPU_MOUNT" "TIERC_ZERO_HONEST_SLASH"])))
