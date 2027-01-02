import QuintProjection.RegistryBase
import QuintProjection.ZeroWindLeaseHttpTiersSpec
import QuintProjection.AspMarlinTurnOverlaySpec
import QuintProjection.CstR0GrammarCatalogSpec
import QuintProjection.PrunerCegarMoeLookaheadSpec
import QuintProjection.BankedGdnPoolSafeQuotientSpec
import QuintProjection.DflashBlockDiffusionTreeSpec
import QuintProjection.EntropyGateLazyTapeSpec
import QuintProjection.LiveForkReuseQuotientTraceSpec
import QuintProjection.MimoBankedGdnQueueSpec
import QuintProjection.Q4GpuMmaSplitKDualProjSpec
import QuintProjection.SchemaMconeMoeCausalSpec
import QuintProjection.StreamingConeTraceCascadeSpec
import QuintProjection.BitemporalCausalIrSpec
import QuintProjection.ThoughtGraphAstBase
import QuintProjection.ThoughtGraphAstAdversarialSpec
import QuintProjection.Srfi226OneshotRedTeamSpec
import QuintProjection.EngineHotswapCasTicketSpec
import QuintProjection.ByzantineEpistemicMeshSpec
import QuintProjection.EmmuSeqlockHydrateSpec
import QuintProjection.TurnQuiescentConfigShadowSpec
import QuintProjection.LockfreeEngineTopicDirectorySpec
import QuintProjection.ActorServingSupervisorSpec
import QuintProjection.ActorZeroMutexClosureSpec
import QuintProjection.ActorLockfreeCoordinationSpec
import QuintProjection.ActorDataPlaneLifecycleSpec
import QuintProjection.DelimitedControlDynamicConfigSpec
import QuintProjection.EmmuZeroCopyPersistenceRecoverySpec
import QuintProjection.ActorDirectForwardDispatchSpec
import QuintProjection.ActorFullServerConvergenceSpec
import QuintProjection.STileLangNpuPipeSpec
import QuintProjection.UnifiedLoopGraphEpistemicEvolutionSpec

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` family registry for completed core architecture directories:
- `zero-wind-lease-http-tiers/` (1/1)
- `post-bandwidth-prose-moe/` (3/3)
- `shannon-entropy-bpat/` (8/8)
- `bitemporal-causal-ir/` (3/3)
- `thought-graph-ast-ascent-cegar/` (3/3)
- `transactional-plan-rollback/` (`QntSpec.inheritFromFile` zero-rewrite POO red-team extension)
- Top-level core protocols (`EngineHotswapCasTicketSpec`, `ByzantineEpistemicMeshSpec`,
  `EmmuSeqlockHydrateSpec`, `TurnQuiescentConfigShadowSpec`,
  `LockfreeEngineTopicDirectorySpec`, `ActorServingSupervisorSpec`,
  `ActorZeroMutexClosureSpec`, `ActorLockfreeCoordinationSpec`,
  `ActorDataPlaneLifecycleSpec`, `DelimitedControlDynamicConfigSpec`,
  `EmmuZeroCopyPersistenceRecoverySpec`, `ActorDirectForwardDispatchSpec`,
  `ActorFullServerConvergenceSpec`) -/

namespace Kontinuum.QuintProjection.CoreFamiliesRegistry

open LeanPoo.Quint

def targets : List LazyVerifyTarget :=
  [ mkTarget
      "dev/proofs/quint/zero-wind-lease-http-tiers/zero_wind_lease_http_tiers.qnt"
      "zero_wind_lease_http_tiers"
      (fun _ => ZeroWindLeaseHttpTiers.artifact),
    mkTarget
      "dev/proofs/quint/s_tile_lang_npu_bulk_pipe_safety_spec.qnt"
      "s_tile_lang_npu_bulk_pipe_safety_spec"
      (fun _ => STileLangNpuPipe.artifact),
    mkTarget
      "dev/proofs/quint/beyond-transformer-edvm/unified_loop_graph_epistemic_evolution.qnt"
      "unified_loop_graph_epistemic_evolution_positive"
      (fun _ => UnifiedLoopGraphEpistemicEvolution.artifact),
    mkTarget
      "dev/proofs/quint/post-bandwidth-prose-moe/asp_marlin_turn_overlay_spec.qnt"
      "asp_marlin_turn_overlay_spec"
      (fun _ => AspMarlinTurnOverlay.artifact),
    mkTarget
      "dev/proofs/quint/post-bandwidth-prose-moe/cst_r0_and_grammar_catalog_spec.qnt"
      "cst_r0_and_grammar_catalog_spec"
      (fun _ => CstR0GrammarCatalog.artifact),
    mkTarget
      "dev/proofs/quint/post-bandwidth-prose-moe/pruner_cegar_moe_lookahead_spec.qnt"
      "pruner_cegar_moe_lookahead_spec"
      (fun _ => PrunerCegarMoeLookahead.artifact),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/banked_gdn_pool_and_safe_quotient_spec.qnt"
      "banked_gdn_pool_and_safe_quotient_spec"
      (fun _ => BankedGdnPoolSafeQuotient.artifact),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/dflash_block_diffusion_and_tree_spec.qnt"
      "dflash_block_diffusion_and_tree_spec"
      (fun _ => DflashBlockDiffusionTree.artifact),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/entropy_gate_and_lazy_tape_spec.qnt"
      "entropy_gate_and_lazy_tape_spec"
      (fun _ => EntropyGateLazyTape.artifact),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/live_fork_reuse_and_quotient_trace_spec.qnt"
      "live_fork_reuse_and_quotient_trace_spec"
      (fun _ => LiveForkReuseQuotientTrace.artifact),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/mimo_banked_gdn_and_queue_spec.qnt"
      "mimo_banked_gdn_and_queue_spec"
      (fun _ => MimoBankedGdnQueue.artifact),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/q4gpu_mma_splitk_and_dual_proj_spec.qnt"
      "q4gpu_mma_splitk_and_dual_proj_spec"
      (fun _ => Q4GpuMmaSplitKDualProj.artifact),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/schema_mcone_and_moe_causal_spec.qnt"
      "schema_mcone_and_moe_causal_spec"
      (fun _ => SchemaMconeMoeCausal.artifact),
    mkTarget
      "dev/proofs/quint/shannon-entropy-bpat/streaming_cone_and_trace_cascade_spec.qnt"
      "streaming_cone_and_trace_cascade_spec"
      (fun _ => StreamingConeTraceCascade.artifact),
    mkTarget
      "dev/proofs/quint/bitemporal-causal-ir/bitemporal_causal_ir_algebra.qnt"
      "bitemporal_causal_ir_algebra"
      (fun _ => BitemporalCausalIr.algebraArtifact),
    mkTarget
      "dev/proofs/quint/bitemporal-causal-ir/bitemporal_causal_ir_spec.qnt"
      "bitemporal_causal_ir_spec"
      (fun _ => BitemporalCausalIr.specArtifact),
    mkTarget
      "dev/proofs/quint/bitemporal-causal-ir/bitemporal_causal_ir_tests.qnt"
      "bitemporal_causal_ir_tests"
      (fun _ => BitemporalCausalIr.testsArtifact),
    mkTarget
      "dev/proofs/quint/thought-graph-ast-ascent-cegar/thought_graph_ast_constants.qnt"
      "thought_graph_ast_constants"
      (fun _ => ThoughtGraphAst.constantsArtifact),
    mkTarget
      "dev/proofs/quint/thought-graph-ast-ascent-cegar/thought_graph_ast_ascent_cegar.qnt"
      "thought_graph_ast_ascent_cegar"
      (fun _ => ThoughtGraphAst.mainArtifact),
    mkTarget
      "dev/proofs/quint/thought-graph-ast-ascent-cegar/thought_graph_ast_ascent_cegar_adversarial.qnt"
      "thought_graph_ast_ascent_cegar_adversarial"
      (fun _ => ThoughtGraphAstAdversarial.artifact),
    mkTarget
      "dev/proofs/quint/transactional-plan-rollback/srfi226_lockfree_oneshot_fanout_adversarial.qnt"
      "srfi226_lockfree_oneshot_fanout_adversarial"
      (fun _ => Srfi226OneshotRedTeam.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/refcount_safe_engine_hotswap_cas_ticket_adversarial.qnt"
      "refcount_safe_engine_hotswap_cas_ticket_adversarial"
      (fun _ => EngineHotswapCasTicket.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/byzantine_proof_carrying_epistemic_mesh_adversarial.qnt"
      "byzantine_proof_carrying_epistemic_mesh_adversarial"
      (fun _ => ByzantineEpistemicMesh.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/emmu_seqlock_directory_atomic_hydrate_adversarial.qnt"
      "emmu_seqlock_directory_atomic_hydrate_adversarial"
      (fun _ => EmmuSeqlockHydrate.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/turn_quiescent_config_shadow_evolution_adversarial.qnt"
      "turn_quiescent_config_shadow_evolution_adversarial"
      (fun _ => TurnQuiescentConfigShadow.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/lockfree_engine_index_and_topic_directory_adversarial.qnt"
      "lockfree_engine_index_and_topic_directory_adversarial"
      (fun _ => LockfreeEngineTopicDirectory.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/actor_serving_supervisor_adversarial.qnt"
      "actor_serving_supervisor_adversarial"
      (fun _ => ActorServingSupervisor.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/actor_protocol_zero_mutex_closure_adversarial.qnt"
      "actor_protocol_zero_mutex_closure_adversarial"
      (fun _ => ActorZeroMutexClosure.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/actor_lockfree_coordination_adversarial.qnt"
      "actor_lockfree_coordination_adversarial"
      (fun _ => ActorLockfreeCoordination.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/actor_data_plane_lifecycle_adversarial.qnt"
      "actor_data_plane_lifecycle_adversarial"
      (fun _ => ActorDataPlaneLifecycle.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/delimited_control_dynamic_config_adversarial.qnt"
      "delimited_control_dynamic_config_adversarial"
      (fun _ => DelimitedControlDynamicConfig.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/emmu_zero_copy_persistence_recovery_adversarial.qnt"
      "emmu_zero_copy_persistence_recovery_adversarial"
      (fun _ => EmmuZeroCopyPersistenceRecovery.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/actor_direct_forward_dispatch_adversarial.qnt"
      "actor_direct_forward_dispatch_adversarial"
      (fun _ => ActorDirectForwardDispatch.adversarialArtifact),
    mkTarget
      "dev/proofs/quint/actor_full_server_convergence_adversarial.qnt"
      "actor_full_server_convergence_adversarial"
      (fun _ => ActorFullServerConvergence.adversarialArtifact) ]

end Kontinuum.QuintProjection.CoreFamiliesRegistry
