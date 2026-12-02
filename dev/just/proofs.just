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
    quint typecheck dev/proofs/quint/kv-quant-tiering/kv_quant_tiering.qnt
    quint typecheck dev/proofs/quint/kv-quant-tiering/kv_quant_tiering_adversarial.qnt
    quint test dev/proofs/quint/kv-quant-tiering/kv_quant_tiering_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/kv-quant-tiering/kv_quant_tiering.qnt
    quint typecheck dev/proofs/quint/tier3-disk-kv-store/tier3_disk_kv_store.qnt
    quint typecheck dev/proofs/quint/tier3-disk-kv-store/tier3_disk_kv_store_adversarial.qnt
    quint test dev/proofs/quint/tier3-disk-kv-store/tier3_disk_kv_store_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/tier3-disk-kv-store/tier3_disk_kv_store.qnt
    quint typecheck dev/proofs/quint/multi-choice-cow-fanout/multi_choice_cow_fanout.qnt
    quint typecheck dev/proofs/quint/multi-choice-cow-fanout/multi_choice_cow_fanout_adversarial.qnt
    quint test dev/proofs/quint/multi-choice-cow-fanout/multi_choice_cow_fanout_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/multi-choice-cow-fanout/multi_choice_cow_fanout.qnt
    quint typecheck dev/proofs/quint/mla-latent-sparse-moe/mla_latent_sparse_moe.qnt
    quint typecheck dev/proofs/quint/mla-latent-sparse-moe/mla_latent_sparse_moe_adversarial.qnt
    quint test dev/proofs/quint/mla-latent-sparse-moe/mla_latent_sparse_moe_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/mla-latent-sparse-moe/mla_latent_sparse_moe.qnt
    quint typecheck dev/proofs/quint/quantized-mla-moe-dsa/quantized_mla_moe_dsa.qnt
    quint typecheck dev/proofs/quint/quantized-mla-moe-dsa/quantized_mla_moe_dsa_adversarial.qnt
    quint test dev/proofs/quint/quantized-mla-moe-dsa/quantized_mla_moe_dsa_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/quantized-mla-moe-dsa/quantized_mla_moe_dsa.qnt
    quint typecheck dev/proofs/quint/parametric-quant-tile-dispatch/parametric_quant_tile_dispatch.qnt
    quint typecheck dev/proofs/quint/parametric-quant-tile-dispatch/parametric_quant_tile_dispatch_adversarial.qnt
    quint test dev/proofs/quint/parametric-quant-tile-dispatch/parametric_quant_tile_dispatch_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/parametric-quant-tile-dispatch/parametric_quant_tile_dispatch.qnt
    quint typecheck dev/proofs/quint/grouped-amx-mla-moe/grouped_amx_mla_moe.qnt
    quint typecheck dev/proofs/quint/grouped-amx-mla-moe/grouped_amx_mla_moe_adversarial.qnt
    quint test dev/proofs/quint/grouped-amx-mla-moe/grouped_amx_mla_moe_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/grouped-amx-mla-moe/grouped_amx_mla_moe.qnt
    quint typecheck dev/proofs/quint/frontier-gguf-cuda-mla-moe/frontier_gguf_cuda_mla_moe.qnt
    quint typecheck dev/proofs/quint/frontier-gguf-cuda-mla-moe/frontier_gguf_cuda_mla_moe_adversarial.qnt
    quint test dev/proofs/quint/frontier-gguf-cuda-mla-moe/frontier_gguf_cuda_mla_moe_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/frontier-gguf-cuda-mla-moe/frontier_gguf_cuda_mla_moe.qnt
    quint typecheck dev/proofs/quint/safetensors-mla-cuda-exec/safetensors_mla_cuda_exec.qnt
    quint typecheck dev/proofs/quint/safetensors-mla-cuda-exec/safetensors_mla_cuda_exec_adversarial.qnt
    quint test dev/proofs/quint/safetensors-mla-cuda-exec/safetensors_mla_cuda_exec_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/safetensors-mla-cuda-exec/safetensors_mla_cuda_exec.qnt
    quint typecheck dev/proofs/quint/hybrid-ssm-cow-checkpoint/hybrid_ssm_cow_checkpoint.qnt
    quint typecheck dev/proofs/quint/hybrid-ssm-cow-checkpoint/hybrid_ssm_cow_checkpoint_adversarial.qnt
    quint test dev/proofs/quint/hybrid-ssm-cow-checkpoint/hybrid_ssm_cow_checkpoint_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/hybrid-ssm-cow-checkpoint/hybrid_ssm_cow_checkpoint.qnt
    quint typecheck dev/proofs/quint/speculative-hybrid-ssm-ring/speculative_hybrid_ssm_ring.qnt
    quint typecheck dev/proofs/quint/speculative-hybrid-ssm-ring/speculative_hybrid_ssm_ring_adversarial.qnt
    quint test dev/proofs/quint/speculative-hybrid-ssm-ring/speculative_hybrid_ssm_ring_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/speculative-hybrid-ssm-ring/speculative_hybrid_ssm_ring.qnt
    quint typecheck dev/proofs/quint/fp8-blockscale-cuda-async-moe/fp8_blockscale_cuda_async_moe.qnt
    quint typecheck dev/proofs/quint/fp8-blockscale-cuda-async-moe/fp8_blockscale_cuda_async_moe_adversarial.qnt
    quint test dev/proofs/quint/fp8-blockscale-cuda-async-moe/fp8_blockscale_cuda_async_moe_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/fp8-blockscale-cuda-async-moe/fp8_blockscale_cuda_async_moe.qnt
    quint typecheck dev/proofs/quint/cuda-tiled-wakefd-fp8-e2e/cuda_tiled_wakefd_fp8_e2e.qnt
    quint typecheck dev/proofs/quint/cuda-tiled-wakefd-fp8-e2e/cuda_tiled_wakefd_fp8_e2e_adversarial.qnt
    quint test dev/proofs/quint/cuda-tiled-wakefd-fp8-e2e/cuda_tiled_wakefd_fp8_e2e_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/cuda-tiled-wakefd-fp8-e2e/cuda_tiled_wakefd_fp8_e2e.qnt
    quint typecheck dev/proofs/quint/hybrid-ssm-fp8-cuda-timeline/hybrid_ssm_fp8_cuda_timeline.qnt
    quint typecheck dev/proofs/quint/hybrid-ssm-fp8-cuda-timeline/hybrid_ssm_fp8_cuda_timeline_adversarial.qnt
    quint test dev/proofs/quint/hybrid-ssm-fp8-cuda-timeline/hybrid_ssm_fp8_cuda_timeline_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/hybrid-ssm-fp8-cuda-timeline/hybrid_ssm_fp8_cuda_timeline.qnt
    quint typecheck dev/proofs/quint/state-aware-prefix-boundary/state_aware_prefix_boundary.qnt
    quint typecheck dev/proofs/quint/state-aware-prefix-boundary/state_aware_prefix_boundary_adversarial.qnt
    quint test dev/proofs/quint/state-aware-prefix-boundary/state_aware_prefix_boundary_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/state-aware-prefix-boundary/state_aware_prefix_boundary.qnt
    quint typecheck dev/proofs/quint/ocp-mxfp4-microscaling/ocp_mxfp4_microscaling.qnt
    quint typecheck dev/proofs/quint/ocp-mxfp4-microscaling/ocp_mxfp4_microscaling_adversarial.qnt
    quint test dev/proofs/quint/ocp-mxfp4-microscaling/ocp_mxfp4_microscaling_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/ocp-mxfp4-microscaling/ocp_mxfp4_microscaling.qnt
    quint typecheck dev/proofs/quint/cuda-bounded-smem-flash-attn/cuda_bounded_smem_flash_attn.qnt
    quint typecheck dev/proofs/quint/cuda-bounded-smem-flash-attn/cuda_bounded_smem_flash_attn_adversarial.qnt
    quint test dev/proofs/quint/cuda-bounded-smem-flash-attn/cuda_bounded_smem_flash_attn_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/cuda-bounded-smem-flash-attn/cuda_bounded_smem_flash_attn.qnt
    quint typecheck dev/proofs/quint/hybrid-ssm-simd-lineage-rollback/hybrid_ssm_simd_lineage_rollback.qnt
    quint typecheck dev/proofs/quint/hybrid-ssm-simd-lineage-rollback/hybrid_ssm_simd_lineage_rollback_adversarial.qnt
    quint test dev/proofs/quint/hybrid-ssm-simd-lineage-rollback/hybrid_ssm_simd_lineage_rollback_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/hybrid-ssm-simd-lineage-rollback/hybrid_ssm_simd_lineage_rollback.qnt
    quint typecheck dev/proofs/quint/mixed-precision-frontier-safetensors/mixed_precision_frontier_safetensors.qnt
    quint typecheck dev/proofs/quint/mixed-precision-frontier-safetensors/mixed_precision_frontier_safetensors_adversarial.qnt
    quint test dev/proofs/quint/mixed-precision-frontier-safetensors/mixed_precision_frontier_safetensors_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/mixed-precision-frontier-safetensors/mixed_precision_frontier_safetensors.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/zombie_kv_hbm_reclaim.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/zombie_kv_hbm_reclaim.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/linear_backend_mode_custody.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/linear_backend_mode_custody.qnt
    quint run --invariant=allSafetyInvariants --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/linear_backend_mode_custody.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/actor_smp_event_wakeup.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/actor_smp_event_wakeup.qnt
    quint run --invariant=noDeadlockOrRaceInv --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/actor_smp_event_wakeup.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/distributed_actor_cluster.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/distributed_actor_cluster.qnt
    quint run --invariant=clusterSafetyInv --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/distributed_actor_cluster.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/model_spec_and_provider.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/model_spec_and_provider.qnt
    quint run --invariant=modelSpecSafetyInv --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/model_spec_and_provider.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/srfi226_bytedfa_cow_repair.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/srfi226_bytedfa_cow_repair.qnt
    quint run --invariant=repairSafetyInv --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/srfi226_bytedfa_cow_repair.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/batched_tree_srfi226_repair.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/batched_tree_srfi226_repair.qnt
    quint run --invariant=treeRepairSafetyInv --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/batched_tree_srfi226_repair.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/distributed_tree_race_cancel.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/distributed_tree_race_cancel.qnt
    quint run --invariant=distributedRaceSafetyInv --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/distributed_tree_race_cancel.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/crash_resilient_distributed_race.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/crash_resilient_distributed_race.qnt
    quint run --invariant=crashResilientSafetyInv --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/crash_resilient_distributed_race.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/production_serve_ensemble_dual_plane.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/production_serve_ensemble_dual_plane.qnt
    quint run --invariant=dualPlaneSafetyInv --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/production_serve_ensemble_dual_plane.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/unified_checkpoint_protocol.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/unified_checkpoint_protocol.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/unified_checkpoint_protocol.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/state_placement_routing.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/state_placement_routing.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/state_placement_routing.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/persistent_prefix_segment_cow.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/persistent_prefix_segment_cow.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/persistent_prefix_segment_cow.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/lost_kv_crash_failover.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/lost_kv_crash_failover.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/lost_kv_crash_failover.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/tier3_disk_custody_failover.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/tier3_disk_custody_failover.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/tier3_disk_custody_failover.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/coordinator_epoch_ledger_ha.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/coordinator_epoch_ledger_ha.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/coordinator_epoch_ledger_ha.qnt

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
    lean dev/proofs/lean/MultiChoiceCowFanout.lean
    lean dev/proofs/lean/ContinuationTreeContract.lean
    lean dev/proofs/lean/TreeCancelRadixRefinement.lean
    lean dev/proofs/lean/MultiLevelTreeRefinement.lean
    lean dev/proofs/lean/CpuSimdQ4Invariance.lean
    lean dev/proofs/lean/HardwareBackendTaxonomy.lean
    lean dev/proofs/lean/KvQuantCompression.lean
    lean dev/proofs/lean/Tier3DiskKvPersistence.lean
    lean dev/proofs/lean/MlaLatentSparseMoe.lean
    lean dev/proofs/lean/QuantizedMlaMoeDsa.lean
    lean dev/proofs/lean/ParametricQuantTileInvariance.lean
    lean dev/proofs/lean/GroupedAmxMlaMoeInvariance.lean
    lean -DwarningAsError=true dev/proofs/lean/FrontierGgufAndCudaMlaMoe.lean
    lean -DwarningAsError=true dev/proofs/lean/SafetensorsMlaMoeAndCudaExec.lean
    lean -DwarningAsError=true dev/proofs/lean/HybridSsmCowCheckpoint.lean
    lean -DwarningAsError=true dev/proofs/lean/SpeculativeHybridSsmConvergence.lean
    lean -DwarningAsError=true dev/proofs/lean/BlockScaledFp8AndCudaAsyncGroupedMoe.lean
    lean -DwarningAsError=true dev/proofs/lean/CudaTiledGemmAndWakeFdFp8E2e.lean
    lean -DwarningAsError=true dev/proofs/lean/HybridSsmFp8AndCudaTimelineUnion.lean
    lean -DwarningAsError=true dev/proofs/lean/StateAwarePrefixBoundary.lean
    lean -DwarningAsError=true dev/proofs/lean/OcpMxfp4Microscaling.lean
    lean -DwarningAsError=true dev/proofs/lean/CudaBoundedSmemFlashAttn.lean
    lean -DwarningAsError=true dev/proofs/lean/HybridSsmSimdLineageAndSrfi226.lean
    lean -DwarningAsError=true dev/proofs/lean/MixedPrecisionFrontierSafetensors.lean
    lean -DwarningAsError=true dev/proofs/lean/MetalSeqFmaAndFence.lean
    lean -DwarningAsError=true dev/proofs/lean/GraphKvLeveragePhaseDiagram.lean
    lean -DwarningAsError=true dev/proofs/lean/LeverageGatedSubstrate.lean
    lean -DwarningAsError=true dev/proofs/lean/ActorSmpZeroSleepWakeup.lean
    lean -DwarningAsError=true dev/proofs/lean/DistributedActorCluster.lean
    lean -DwarningAsError=true dev/proofs/lean/ModelSpecDecoupling.lean
    lean -DwarningAsError=true dev/proofs/lean/Srfi226ByteDfaCowRepair.lean
    lean -DwarningAsError=true dev/proofs/lean/BatchedTreeSrfi226Repair.lean
    lean -DwarningAsError=true dev/proofs/lean/DistributedTreeRaceCancel.lean
    lean -DwarningAsError=true dev/proofs/lean/CrashResilientDistributedRace.lean
    lean -DwarningAsError=true dev/proofs/lean/ProductionServeEnsembleDualPlane.lean
    lean -DwarningAsError=true dev/proofs/lean/UnifiedCheckpointProtocol.lean
    lean -DwarningAsError=true dev/proofs/lean/StatePlacementRouting.lean
    lean -DwarningAsError=true dev/proofs/lean/PersistentPrefixSegmentCow.lean
    lean -DwarningAsError=true dev/proofs/lean/LostKvCrashFailover.lean
    lean -DwarningAsError=true dev/proofs/lean/Tier3DiskCustodyFailover.lean
    lean -DwarningAsError=true dev/proofs/lean/CoordinatorEpochLedgerHA.lean

# Run the complete formal verification gate (Quint bounded + adversarial mutants + Lean 4).
[group('proofs')]
verify-formal: verify-quint verify-lean
