# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Typecheck, adversarial-test, and bounded-verify all Quint formal protocol specs under dev/proofs/quint.
[group('proofs')]
verify-quint:
    quint typecheck dev/proofs/quint/continuation-kv-lifecycle/continuation_kv_lifecycle.qnt
    quint run --invariant=invAll --max-steps=15 --max-samples=500 dev/proofs/quint/continuation-kv-lifecycle/continuation_kv_lifecycle.qnt
    quint typecheck dev/proofs/quint/tile-task-effect-safety/tile_task_effect_safety.qnt
    quint run --invariant=invAll --max-steps=15 --max-samples=500 dev/proofs/quint/tile-task-effect-safety/tile_task_effect_safety.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback_adversarial.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/async_metal_pipeline.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/async_metal_pipeline_adversarial.qnt
    quint test dev/proofs/quint/async-metal-pipeline/async_metal_pipeline.qnt
    quint test dev/proofs/quint/async-metal-pipeline/async_metal_pipeline_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/async-metal-pipeline/async_metal_pipeline.qnt
    quint typecheck dev/proofs/quint/engine-plugin-dispatch/engine_plugin_dispatch.qnt
    quint typecheck dev/proofs/quint/engine-plugin-dispatch/engine_plugin_dispatch_adversarial.qnt
    quint test dev/proofs/quint/engine-plugin-dispatch/engine_plugin_dispatch.qnt
    quint test dev/proofs/quint/engine-plugin-dispatch/engine_plugin_dispatch_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/engine-plugin-dispatch/engine_plugin_dispatch.qnt
    quint typecheck dev/proofs/quint/c4-graph-kv-cache/c4_graph_kv_cache.qnt
    quint typecheck dev/proofs/quint/c4-graph-kv-cache/c4_graph_kv_cache_adversarial.qnt
    quint test dev/proofs/quint/c4-graph-kv-cache/c4_graph_kv_cache.qnt
    quint test dev/proofs/quint/c4-graph-kv-cache/c4_graph_kv_cache_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/c4-graph-kv-cache/c4_graph_kv_cache.qnt
    quint typecheck dev/proofs/quint/smp-speculative-cow-pipeline/smp_speculative_cow_pipeline.qnt
    quint typecheck dev/proofs/quint/smp-speculative-cow-pipeline/smp_speculative_cow_pipeline_adversarial.qnt
    quint test dev/proofs/quint/smp-speculative-cow-pipeline/smp_speculative_cow_pipeline.qnt
    quint test dev/proofs/quint/smp-speculative-cow-pipeline/smp_speculative_cow_pipeline_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/smp-speculative-cow-pipeline/smp_speculative_cow_pipeline.qnt
    quint typecheck dev/proofs/quint/cow-speculative-tree-verifier/cow_speculative_tree_verifier.qnt
    quint typecheck dev/proofs/quint/cow-speculative-tree-verifier/cow_speculative_tree_verifier_adversarial.qnt
    quint test dev/proofs/quint/cow-speculative-tree-verifier/cow_speculative_tree_verifier.qnt
    quint test dev/proofs/quint/cow-speculative-tree-verifier/cow_speculative_tree_verifier_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/cow-speculative-tree-verifier/cow_speculative_tree_verifier.qnt
    quint typecheck dev/proofs/quint/lineage-batched-attention/lineage_batched_attention.qnt
    quint typecheck dev/proofs/quint/lineage-batched-attention/lineage_batched_attention_adversarial.qnt
    quint test dev/proofs/quint/lineage-batched-attention/lineage_batched_attention.qnt
    quint test dev/proofs/quint/lineage-batched-attention/lineage_batched_attention_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/lineage-batched-attention/lineage_batched_attention.qnt
    quint typecheck dev/proofs/quint/concurrent-spec-batch/concurrent_spec_batch.qnt
    quint typecheck dev/proofs/quint/concurrent-spec-batch/concurrent_spec_batch_adversarial.qnt
    quint test dev/proofs/quint/concurrent-spec-batch/concurrent_spec_batch.qnt
    quint test dev/proofs/quint/concurrent-spec-batch/concurrent_spec_batch_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/concurrent-spec-batch/concurrent_spec_batch.qnt
    quint typecheck dev/proofs/quint/execution-mode-selector/execution_mode_selector.qnt
    quint typecheck dev/proofs/quint/execution-mode-selector/execution_mode_selector_adversarial.qnt
    quint test dev/proofs/quint/execution-mode-selector/execution_mode_selector_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/execution-mode-selector/execution_mode_selector.qnt
    quint typecheck dev/proofs/quint/lineage-trajectory-speculator/lineage_trajectory_speculator.qnt
    quint typecheck dev/proofs/quint/lineage-trajectory-speculator/lineage_trajectory_speculator_adversarial.qnt
    quint test dev/proofs/quint/lineage-trajectory-speculator/lineage_trajectory_speculator_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/lineage-trajectory-speculator/lineage_trajectory_speculator.qnt
    quint typecheck dev/proofs/quint/match-guided-spec-scheduler/match_guided_spec_scheduler.qnt
    quint typecheck dev/proofs/quint/match-guided-spec-scheduler/match_guided_spec_scheduler_adversarial.qnt
    quint test dev/proofs/quint/match-guided-spec-scheduler/match_guided_spec_scheduler_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/match-guided-spec-scheduler/match_guided_spec_scheduler.qnt
    quint typecheck dev/proofs/quint/single-flight-coalesced-prefill/single_flight_coalesced_prefill.qnt
    quint typecheck dev/proofs/quint/single-flight-coalesced-prefill/single_flight_coalesced_prefill_adversarial.qnt
    quint test dev/proofs/quint/single-flight-coalesced-prefill/single_flight_coalesced_prefill_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/single-flight-coalesced-prefill/single_flight_coalesced_prefill.qnt
    quint typecheck dev/proofs/quint/streaming-lineage-dual-slot/streaming_lineage_dual_slot.qnt
    quint typecheck dev/proofs/quint/streaming-lineage-dual-slot/streaming_lineage_dual_slot_adversarial.qnt
    quint test dev/proofs/quint/streaming-lineage-dual-slot/streaming_lineage_dual_slot_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/streaming-lineage-dual-slot/streaming_lineage_dual_slot.qnt
    quint typecheck dev/proofs/quint/adaptive-prefill-chunking/adaptive_prefill_chunking.qnt
    quint typecheck dev/proofs/quint/adaptive-prefill-chunking/adaptive_prefill_chunking_adversarial.qnt
    quint test dev/proofs/quint/adaptive-prefill-chunking/adaptive_prefill_chunking_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/adaptive-prefill-chunking/adaptive_prefill_chunking.qnt
    quint typecheck dev/proofs/quint/kv-tiering-closed-loop-itl/kv_tiering_closed_loop_itl.qnt
    quint typecheck dev/proofs/quint/kv-tiering-closed-loop-itl/kv_tiering_closed_loop_itl_adversarial.qnt
    quint test dev/proofs/quint/kv-tiering-closed-loop-itl/kv_tiering_closed_loop_itl_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/kv-tiering-closed-loop-itl/kv_tiering_closed_loop_itl.qnt
    quint typecheck dev/proofs/quint/async-prefetch-envelope-itl/async_prefetch_envelope_itl.qnt
    quint typecheck dev/proofs/quint/async-prefetch-envelope-itl/async_prefetch_envelope_itl_adversarial.qnt
    quint test dev/proofs/quint/async-prefetch-envelope-itl/async_prefetch_envelope_itl_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/async-prefetch-envelope-itl/async_prefetch_envelope_itl.qnt
    quint typecheck dev/proofs/quint/cost-gated-prefetch-longctx/cost_gated_prefetch_longctx.qnt
    quint typecheck dev/proofs/quint/cost-gated-prefetch-longctx/cost_gated_prefetch_longctx_adversarial.qnt
    quint test dev/proofs/quint/cost-gated-prefetch-longctx/cost_gated_prefetch_longctx_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/cost-gated-prefetch-longctx/cost_gated_prefetch_longctx.qnt
    quint typecheck dev/proofs/quint/dram-slab-pool-lifecycle/dram_slab_pool_lifecycle.qnt
    quint typecheck dev/proofs/quint/dram-slab-pool-lifecycle/dram_slab_pool_lifecycle_adversarial.qnt
    quint test dev/proofs/quint/dram-slab-pool-lifecycle/dram_slab_pool_lifecycle_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/dram-slab-pool-lifecycle/dram_slab_pool_lifecycle.qnt
    quint typecheck dev/proofs/quint/cow-dram-dedup-tiering/cow_dram_dedup_tiering.qnt
    quint typecheck dev/proofs/quint/cow-dram-dedup-tiering/cow_dram_dedup_tiering_adversarial.qnt
    quint test dev/proofs/quint/cow-dram-dedup-tiering/cow_dram_dedup_tiering_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/cow-dram-dedup-tiering/cow_dram_dedup_tiering.qnt
    quint typecheck dev/proofs/quint/speculative-coexec-dfa-sampling/speculative_coexec_dfa_sampling.qnt
    quint typecheck dev/proofs/quint/speculative-coexec-dfa-sampling/speculative_coexec_dfa_sampling_adversarial.qnt
    quint test dev/proofs/quint/speculative-coexec-dfa-sampling/speculative_coexec_dfa_sampling_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/speculative-coexec-dfa-sampling/speculative_coexec_dfa_sampling.qnt
    quint typecheck dev/proofs/quint/sliced-pipelined-kv-tiering/sliced_pipelined_kv_tiering.qnt
    quint typecheck dev/proofs/quint/sliced-pipelined-kv-tiering/sliced_pipelined_kv_tiering_adversarial.qnt
    quint test dev/proofs/quint/sliced-pipelined-kv-tiering/sliced_pipelined_kv_tiering_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/sliced-pipelined-kv-tiering/sliced_pipelined_kv_tiering.qnt
    quint typecheck dev/proofs/quint/governed-marlin-dispatch/governed_marlin_dispatch.qnt
    quint typecheck dev/proofs/quint/governed-marlin-dispatch/governed_marlin_dispatch_adversarial.qnt
    quint test dev/proofs/quint/governed-marlin-dispatch/governed_marlin_dispatch_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/governed-marlin-dispatch/governed_marlin_dispatch.qnt
    quint typecheck dev/proofs/quint/closed-loop-self-evolution/closed_loop_self_evolution.qnt
    quint typecheck dev/proofs/quint/closed-loop-self-evolution/closed_loop_self_evolution_adversarial.qnt
    quint test dev/proofs/quint/closed-loop-self-evolution/closed_loop_self_evolution_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/closed-loop-self-evolution/closed_loop_self_evolution.qnt
    quint typecheck dev/proofs/quint/post-react-graph-control-plane/post_react_graph_control_plane.qnt
    quint typecheck dev/proofs/quint/post-react-graph-control-plane/post_react_graph_control_plane_adversarial.qnt
    quint test dev/proofs/quint/post-react-graph-control-plane/post_react_graph_control_plane_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/post-react-graph-control-plane/post_react_graph_control_plane.qnt
    quint typecheck dev/proofs/quint/convergent-context-trunk/convergent_context_trunk.qnt
    quint typecheck dev/proofs/quint/convergent-context-trunk/convergent_context_trunk_adversarial.qnt
    quint test dev/proofs/quint/convergent-context-trunk/convergent_context_trunk_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/convergent-context-trunk/convergent_context_trunk.qnt
    quint typecheck dev/proofs/quint/multi-actor-fleet-orchestrator/multi_actor_fleet_orchestrator.qnt
    quint typecheck dev/proofs/quint/multi-actor-fleet-orchestrator/multi_actor_fleet_orchestrator_adversarial.qnt
    quint test dev/proofs/quint/multi-actor-fleet-orchestrator/multi_actor_fleet_orchestrator_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/multi-actor-fleet-orchestrator/multi_actor_fleet_orchestrator.qnt
    quint typecheck dev/proofs/quint/durable-work-recovery-bridge/durable_work_recovery_bridge.qnt
    quint typecheck dev/proofs/quint/durable-work-recovery-bridge/durable_work_recovery_bridge_adversarial.qnt
    quint test dev/proofs/quint/durable-work-recovery-bridge/durable_work_recovery_bridge_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/durable-work-recovery-bridge/durable_work_recovery_bridge.qnt
    quint typecheck dev/proofs/quint/governed-context-assembly/governed_context_assembly.qnt
    quint typecheck dev/proofs/quint/governed-context-assembly/governed_context_assembly_adversarial.qnt
    quint test dev/proofs/quint/governed-context-assembly/governed_context_assembly_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/governed-context-assembly/governed_context_assembly.qnt
    quint typecheck dev/proofs/quint/security-gates-memory-promotion/security_gates_memory_promotion.qnt
    quint typecheck dev/proofs/quint/security-gates-memory-promotion/security_gates_memory_promotion_adversarial.qnt
    quint test dev/proofs/quint/security-gates-memory-promotion/security_gates_memory_promotion_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/security-gates-memory-promotion/security_gates_memory_promotion.qnt
    quint typecheck dev/proofs/quint/control-pipeline-epistemic-consolidation/control_pipeline_epistemic_consolidation.qnt
    quint typecheck dev/proofs/quint/control-pipeline-epistemic-consolidation/control_pipeline_epistemic_consolidation_adversarial.qnt
    quint test dev/proofs/quint/control-pipeline-epistemic-consolidation/control_pipeline_epistemic_consolidation_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/control-pipeline-epistemic-consolidation/control_pipeline_epistemic_consolidation.qnt
    quint typecheck dev/proofs/quint/synthesis-oracle-trunk-recovery/synthesis_oracle_trunk_recovery.qnt
    quint typecheck dev/proofs/quint/synthesis-oracle-trunk-recovery/synthesis_oracle_trunk_recovery_adversarial.qnt
    quint test dev/proofs/quint/synthesis-oracle-trunk-recovery/synthesis_oracle_trunk_recovery_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/synthesis-oracle-trunk-recovery/synthesis_oracle_trunk_recovery.qnt
    quint typecheck dev/proofs/quint/strict-effect-mediation-exchange-join/strict_effect_mediation_exchange_join.qnt
    quint typecheck dev/proofs/quint/strict-effect-mediation-exchange-join/strict_effect_mediation_exchange_join_adversarial.qnt
    quint test dev/proofs/quint/strict-effect-mediation-exchange-join/strict_effect_mediation_exchange_join_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/strict-effect-mediation-exchange-join/strict_effect_mediation_exchange_join.qnt

# Typecheck all unbounded Lean 4 algebraic & transactional safety theorems.
[group('proofs')]
verify-lean:
    lean dev/proofs/lean/ContinuationKV.lean
    lean dev/proofs/lean/StreamingDualSlot.lean
    lean dev/proofs/lean/AdaptivePrefillChunking.lean
    lean dev/proofs/lean/KvTieringClosedLoopItl.lean
    lean dev/proofs/lean/AsyncPrefetchEnvelopeItl.lean
    lean dev/proofs/lean/CostGatedPrefetchLongCtx.lean
    lean dev/proofs/lean/DramSlabPoolLifecycle.lean
    lean dev/proofs/lean/CowDramDedupTiering.lean
    lean dev/proofs/lean/SpeculativeCoexecDfaSampling.lean
    lean dev/proofs/lean/SlicedPipelinedKvTiering.lean
    lean dev/proofs/lean/ContinuationTreeContract.lean
    lean dev/proofs/lean/TreeCancelRadixRefinement.lean
    lean dev/proofs/lean/MultiLevelTreeRefinement.lean
    lean dev/proofs/lean/CpuSimdQ4Invariance.lean
    lean dev/proofs/lean/HardwareBackendTaxonomy.lean
    lean dev/proofs/lean/GovernedMarlinDispatch.lean
    lean dev/proofs/lean/ClosedLoopSelfEvolution.lean
    lean dev/proofs/lean/PostReactGraphControlPlane.lean
    lean dev/proofs/lean/ConvergentContextTrunk.lean
    lean dev/proofs/lean/MultiActorFleetOrchestrator.lean
    lean dev/proofs/lean/DurableWorkRecoveryBridge.lean
    lean dev/proofs/lean/GovernedContextAssembly.lean
    lean dev/proofs/lean/SecurityGatesAndMemoryPromotion.lean
    lean dev/proofs/lean/ControlPipelineAndEpistemicConsolidation.lean
    lean dev/proofs/lean/SynthesisOracleAndTrunkRecovery.lean
    lean dev/proofs/lean/StrictEffectMediationAndExchangeJoin.lean

# Run the complete formal verification gate (Quint bounded + adversarial mutants + Lean 4).
[group('proofs')]
verify-formal: verify-quint verify-lean
