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
      "See dev/paper/edvm-virtual-memory-and-progressive-bitplanes.org. Down-dispatched (emmu-kv +dual-view-isolation) and (oopp +prefill +block-isolated-attention) features couple causal-clause filtered 8B tombstone-elided Split-Merkle delta cuts (0 Turn-2 body re-prefill, 0 dead-clause resurrection) with Zone-0-pinned Super32 outward [K_min, K_max] SGPT x CEGAR MSB -> LSB bitplane prefetch (100% delayed-needle recall, < 50% wide-margin physical KV bytes, 0 narrow-margin argmax flips)."
      "Extend causal-clause filtered Super32 bitplane DMA scatter-gather rings across multi-switch optical CXL/UB memory pools under open Pareto governance."
      (sysml-contract
        "compiler/structural-context/beyond-transformer-edvm-constitution"
        "requirement <'REQ-EDVM-7'> SpectralGramianCertificateAndAttentionAsPageFaultReq"
        "requirement <'REQ-EDVM-10'> EpistemicVirtualMemoryAndSgptDredPagingReq"
        "requirement <'REQ-EDVM-14'> ProgressiveBitplanePagingAndCompoundRiskConservationReq"
        "requirement <'REQ-EDVM-17'> EmuuKvZeroPointerColumnarSubsumptionReq"
        "requirement <'REQ-EDVM-18'> EmuuKvNonPrefixCanonicalClauseEquivalenceAndDeltaCutReq"
        "requirement <'REQ-EDVM-21'> Q4HybridSeamAndDelayedSalienceSgptSafetyReq"
        "requirement <'REQ-EDVM-43'> CausalClauseFilteredSplitMerkleAndAdaptiveSuper32PrefetchReq")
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
      ["VOCAB_QUOTIENT_0ULP" "BELLMAN_DFLASH_ALIGNED" "L0_TLB_FENCED"])))
