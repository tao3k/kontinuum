/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 18 Formal Contract Extension (`csrc/include/kont_idwr_mesh.h`, `< 80L`):
 *   - `REQ-IDWR-15`: True-SMP Actor Mailbox Coalescing & Multi-Tenant Scope Isolation Soundness.
 */
#ifndef KONT_IDWR_MESH_H
#define KONT_IDWR_MESH_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

static inline int32_t kont_idwr_actor_coalesce_admitted(uint32_t batch_m,
                                                        uint32_t same_scope,
                                                        uint32_t same_domain,
                                                        uint32_t max_batch_m,
                                                        uint32_t reply_count) {
    if (max_batch_m == 0u || max_batch_m > 16u) return 0;
    if (batch_m == 0u || batch_m > max_batch_m) return 0;
    if (same_scope != 1u) return 0;
#ifdef MUTANT_IDWR_ACTOR_COALESCE_CROSS_TENANT
    (void)same_domain;
#else
    if (same_domain != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_ACTOR_DROP_COALESCED_REPLY
    (void)reply_count;
#else
    if (reply_count != batch_m) return 0;
#endif
    return 1;
}

static inline int32_t kont_idwr_multi_oracle_consolidate_admitted(uint32_t n_oracles,
                                                                  uint32_t all_passed,
                                                                  uint32_t req_domain,
                                                                  uint32_t target_domain,
                                                                  uint32_t digest_sealed,
                                                                  uint32_t atomic_commit) {
    if (n_oracles == 0u || n_oracles > 16u) return 0;
#ifdef MUTANT_IDWR_CONSOLIDATE_UNVERIFIED_PATCH
    (void)all_passed;
#else
    if (all_passed != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_CONSOLIDATE_CROSS_TENANT_MEM
    (void)req_domain; (void)target_domain;
#else
    if (req_domain == 0u || target_domain == 0u || req_domain != target_domain) return 0;
#endif
    if (digest_sealed != 1u || atomic_commit != 1u) return 0;
    return 1;
}

static inline int32_t kont_idwr_triplane_tx_admitted(uint32_t tx_committed,
                                                     uint32_t all_oracles_passed,
                                                     uint32_t pack_restore_syscalls,
                                                     uint32_t pack_domain_matched,
                                                     uint32_t pack_retracted,
                                                     uint32_t files_mutated,
                                                     uint32_t files_digest_exact,
                                                     uint32_t cdcl_clauses_before,
                                                     uint32_t cdcl_clauses_after) {
    if (files_mutated == 0u || files_mutated > 64u) return 0;
    if (pack_domain_matched != 1u) return 0;
    if (cdcl_clauses_after < cdcl_clauses_before) return 0;
#ifdef MUTANT_IDWR_TX_PACK_RETRACTED_REWIND
    (void)pack_retracted; (void)pack_restore_syscalls;
#else
    if (pack_retracted != 0u) return 0;
    if (tx_committed == 0u && pack_restore_syscalls != 0u) return 0;
#endif
    if (tx_committed != 0u) {
        if (all_oracles_passed != 1u) return 0;
        if (files_digest_exact != files_mutated) return 0;
    } else {
#ifdef MUTANT_IDWR_TX_SPLIT_BRAIN_ROLLBACK
        (void)files_digest_exact;
#else
        if (files_digest_exact != files_mutated) return 0;
#endif
    }
    return 1;
}

static inline int32_t kont_idwr_residency_nested_coevo_admitted(uint32_t metal_working_set_mb,
                                                                uint32_t os_floor_mb,
                                                                uint32_t active_resident_mb,
                                                                uint32_t nested_depth,
                                                                uint32_t savepoint_depth_after_unwind,
                                                                uint32_t cross_layer_files_exact,
                                                                uint32_t cross_layer_files_mutated,
                                                                uint32_t remote_rpc_proc_isolated) {
    if (metal_working_set_mb < 4096u || os_floor_mb < 5120u) return 0;
    if (remote_rpc_proc_isolated > 1u) return 0;
#ifdef MUTANT_IDWR_RESIDENCY_OVERFLOW_WORKING_SET
    (void)active_resident_mb;
#else
    if (active_resident_mb == 0u || active_resident_mb > metal_working_set_mb) return 0;
#endif
    if (nested_depth == 0u || nested_depth > 8u) return 0;
    if (cross_layer_files_mutated == 0u || cross_layer_files_mutated > 64u) return 0;
#ifdef MUTANT_IDWR_NESTED_SAVEPOINT_LEAK
    (void)savepoint_depth_after_unwind;
    (void)cross_layer_files_exact;
#else
    if (savepoint_depth_after_unwind >= nested_depth) return 0;
    if (cross_layer_files_exact != cross_layer_files_mutated) return 0;
#endif
    return 1;
}

static inline int32_t kont_idwr_sparse_pager_budget_admitted(uint32_t active_big_models,
                                                             uint32_t virtual_mmap_mb,
                                                             uint32_t spine_mb,
                                                             uint32_t hot_expert_cap_mb,
                                                             uint32_t ple_cap_mb,
                                                             uint32_t measured_rss_mb,
                                                             uint32_t target_rss_cap_mb,
                                                             uint32_t zero_cache_reclaim_enabled) {
#ifdef MUTANT_IDWR_PAGER_CO_LOAD_TWO_BIG_MOE
    (void)active_big_models;
#else
    if (active_big_models > 1u) return 0;
#endif
    if (virtual_mmap_mb == 0u || virtual_mmap_mb < spine_mb) return 0;
    if (target_rss_cap_mb < 512u || target_rss_cap_mb > 8192u) return 0;
    if (spine_mb > target_rss_cap_mb) return 0;
    if ((uint64_t)spine_mb + (uint64_t)hot_expert_cap_mb + (uint64_t)ple_cap_mb > (uint64_t)target_rss_cap_mb) {
        return 0;
    }
#ifdef MUTANT_IDWR_PAGER_PIN_ALL_EXPERTS
    (void)measured_rss_mb;
#else
    if (measured_rss_mb > target_rss_cap_mb) return 0;
#endif
#ifdef MUTANT_IDWR_PAGER_DISABLE_MADVISE_RECLAIM
    (void)zero_cache_reclaim_enabled;
#else
    if (virtual_mmap_mb > target_rss_cap_mb && zero_cache_reclaim_enabled != 1u) return 0;
#endif
    return 1;
}

static inline int32_t kont_idwr_pingpong_lfu_overlap_admitted(uint32_t active_big_models,
                                                              uint32_t ping_pong_slots,
                                                              uint32_t producer_slot,
                                                              uint32_t consumer_slot,
                                                              uint32_t nocache_bytes_nocopy,
                                                              uint32_t l1_used_mb,
                                                              uint32_t l1_cap_mb) {
    if (active_big_models > 1u) return 0;
    if (ping_pong_slots != 2u) return 0;
    if (producer_slot >= 2u || consumer_slot >= 2u) return 0;
#ifdef MUTANT_IDWR_PINGPONG_SAME_SLOT_RACE
    (void)producer_slot; (void)consumer_slot;
#else
    if (producer_slot == consumer_slot) return 0;
#endif
    if (nocache_bytes_nocopy != 1u) return 0;
    if (l1_cap_mb < 64u || l1_cap_mb > 1024u) return 0;
#ifdef MUTANT_IDWR_LFU_EXCEED_L1_CAP
    (void)l1_used_mb;
#else
    if (l1_used_mb > l1_cap_mb) return 0;
#endif
    return 1;
}

static inline int32_t kont_idwr_metal_moe_markov_admitted(uint32_t active_big_models,
                                                          uint32_t gpu_slot,
                                                          uint32_t io_slot,
                                                          uint32_t vpt_active_bank,
                                                          uint32_t vpt_staging_bank,
                                                          uint32_t slot_used_bytes,
                                                          uint32_t slot_cap_bytes,
                                                          uint32_t markov_hit_pct,
                                                          uint32_t nan_inf_count) {
    if (active_big_models > 1u) return 0;
    if (gpu_slot >= 2u || io_slot >= 2u || gpu_slot == io_slot) return 0;
    if (vpt_active_bank >= 2u || vpt_staging_bank >= 2u) return 0;
#ifdef MUTANT_IDWR_VPT_MUTATE_ACTIVE_BANK
    (void)vpt_active_bank; (void)vpt_staging_bank;
#else
    if (vpt_active_bank == vpt_staging_bank) return 0;
#endif
    if (slot_cap_bytes < (16u * 1024u * 1024u) || slot_used_bytes == 0u) return 0;
#ifdef MUTANT_IDWR_GPU_SLOT_SPAN_OVERFLOW
    (void)slot_used_bytes;
#else
    if (slot_used_bytes > slot_cap_bytes) return 0;
#endif
    if (markov_hit_pct > 100u) return 0;
#ifdef MUTANT_IDWR_GPU_NAN_OUTPUT_UNCHECKED
    (void)nan_inf_count;
#else
    if (nan_inf_count != 0u) return 0;
#endif
    return 1;
}

static inline int32_t kont_idwr_slab_fused_multilayer_admitted(uint32_t active_big_models,
                                                               uint32_t n_strata,
                                                               uint32_t l1_slab_stratum_id,
                                                               uint32_t fused_layers,
                                                               uint32_t cmd_buffers_used,
                                                               uint32_t l1_hit_memcpy_bytes,
                                                               uint32_t slab_used_slots,
                                                               uint32_t slab_cap_slots,
                                                               uint32_t journal_domain_match,
                                                               uint32_t journal_seal_ok) {
    if (active_big_models > 1u) return 0;
    if (n_strata < 3u || l1_slab_stratum_id < 2u || l1_slab_stratum_id >= n_strata) return 0;
    if (fused_layers == 0u || fused_layers > 64u) return 0;
    if (cmd_buffers_used == 0u || cmd_buffers_used > fused_layers) return 0;
#ifdef MUTANT_IDWR_L1_HIT_REQUIRES_MEMCPY
    (void)l1_hit_memcpy_bytes;
#else
    if (l1_hit_memcpy_bytes != 0u) return 0;
#endif
    if (slab_cap_slots < 16u) return 0;
#ifdef MUTANT_IDWR_SLAB_SLOT_OVERFLOW
    (void)slab_used_slots;
#else
    if (slab_used_slots > slab_cap_slots) return 0;
#endif
#ifdef MUTANT_IDWR_MARKOV_JOURNAL_UNSEALED_OR_CROSS_TENANT
    (void)journal_domain_match; (void)journal_seal_ok;
#else
    if (journal_domain_match != 1u || journal_seal_ok != 1u) return 0;
#endif
    return 1;
}

static inline int32_t kont_idwr_full_depth_sliding_window_admitted(uint32_t active_big_models,
                                                                   uint32_t total_layers,
                                                                   uint32_t win_layers,
                                                                   uint32_t gpu_win_bank,
                                                                   uint32_t io_win_bank,
                                                                   uint32_t win_expert_slots,
                                                                   uint32_t half_slab_cap_slots,
                                                                   uint32_t total_cmd_buffers,
                                                                   uint32_t rss_mb,
                                                                   uint32_t budget_mb,
                                                                   uint32_t nan_inf_count) {
    if (active_big_models > 1u) return 0;
    if (total_layers < 8u || total_layers > 64u) return 0;
    if (win_layers == 0u || win_layers > total_layers) return 0;
    if (gpu_win_bank >= 2u || io_win_bank >= 2u) return 0;
#ifdef MUTANT_IDWR_SLIDING_WIN_BANK_RACE
    (void)gpu_win_bank; (void)io_win_bank;
#else
    if (gpu_win_bank == io_win_bank) return 0;
#endif
    if (half_slab_cap_slots == 0u || win_expert_slots == 0u) return 0;
#ifdef MUTANT_IDWR_SLIDING_WIN_SLAB_OVERFLOW
    (void)win_expert_slots;
#else
    if (win_expert_slots > half_slab_cap_slots) return 0;
#endif
    uint32_t max_cbs = (total_layers + win_layers - 1u) / win_layers;
#ifdef MUTANT_IDWR_SLIDING_WIN_CMD_BLOAT
    (void)total_cmd_buffers; (void)max_cbs;
#else
    if (total_cmd_buffers == 0u || total_cmd_buffers > max_cbs) return 0;
#endif
    if (budget_mb < 512u || budget_mb > 6144u || rss_mb > budget_mb) return 0;
    if (nan_inf_count != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_remote_moe_hotswap_admitted(uint32_t coord_gpu_mb,
                                                            uint32_t worker_active_big_models,
                                                            uint32_t prev_unloaded_before_load,
                                                            uint32_t rpc_opcode,
                                                            uint32_t rpc_seq_match,
                                                            uint32_t rpc_status_ok,
                                                            uint32_t worker_rss_after_swap_mb,
                                                            uint32_t budget_mb,
                                                            uint32_t nan_inf_count) {
#ifdef MUTANT_IDWR_COORD_HOLDS_GPU_WEIGHTS
    (void)coord_gpu_mb;
#else
    if (coord_gpu_mb != 0u) return 0;
#endif
    if (worker_active_big_models > 1u) return 0;
#ifdef MUTANT_IDWR_HOTSWAP_OVERLAP_TWO_BIG_MOE
    (void)prev_unloaded_before_load;
#else
    if (prev_unloaded_before_load != 1u) return 0;
#endif
    if (rpc_opcode < 17u || rpc_opcode > 20u) return 0;
#ifdef MUTANT_IDWR_RPC_UNVERIFIED_SEQ_OR_STATUS
    (void)rpc_seq_match; (void)rpc_status_ok;
#else
    if (rpc_seq_match != 1u || rpc_status_ok != 1u) return 0;
#endif
    if (budget_mb < 512u || budget_mb > 6144u || worker_rss_after_swap_mb > budget_mb) return 0;
    if (nan_inf_count != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_vm_reclaim_adaptive_route_admitted(uint32_t mmap_anon_direct,
                                                                   uint32_t rss_before_unload_mb,
                                                                   uint32_t rss_after_unload_mb,
                                                                   uint32_t min_reclaim_mb,
                                                                   uint32_t desktop_pressure_high,
                                                                   uint32_t chosen_mode,
                                                                   uint32_t chosen_slab_mb,
                                                                   uint32_t worker_active_big_models,
                                                                   uint32_t coord_gpu_mb,
                                                                   uint32_t nan_inf_count) {
#ifdef MUTANT_IDWR_VM_MALLOC_MAGAZINE_LEAK
    (void)mmap_anon_direct;
#else
    if (mmap_anon_direct != 1u) return 0;
#endif
    if (rss_after_unload_mb > rss_before_unload_mb) return 0;
#ifdef MUTANT_IDWR_VM_NO_PHYSICAL_RECLAIM
    (void)min_reclaim_mb;
#else
    if ((rss_before_unload_mb - rss_after_unload_mb) < min_reclaim_mb) return 0;
#endif
    if (desktop_pressure_high > 1u || chosen_mode > 1u) return 0;
#ifdef MUTANT_IDWR_IGNORE_DESKTOP_PRESSURE
    (void)desktop_pressure_high; (void)chosen_mode; (void)chosen_slab_mb;
#else
    if (desktop_pressure_high == 1u && (chosen_mode != 0u || chosen_slab_mb > 320u)) return 0;
#endif
    if (chosen_slab_mb < 128u || chosen_slab_mb > 1024u) return 0;
    if (worker_active_big_models > 1u || coord_gpu_mb != 0u || nan_inf_count != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_kernel_pressure_governor_admitted(uint32_t total_ram_mb,
                                                                  uint32_t avail_ram_mb,
                                                                  uint32_t kernel_pressure_level,
                                                                  uint32_t min_desktop_headroom_mb,
                                                                  uint32_t governor_throttle_high,
                                                                  uint32_t chosen_mode,
                                                                  uint32_t chosen_slab_mb,
                                                                  uint32_t active_big_models,
                                                                  uint32_t nan_inf_count) {
    if (total_ram_mb < 8192u || avail_ram_mb > total_ram_mb) return 0;
    if (kernel_pressure_level != 1u && kernel_pressure_level != 2u && kernel_pressure_level != 4u) return 0;
    if (min_desktop_headroom_mb < 4096u || min_desktop_headroom_mb > 16384u) return 0;
    if (governor_throttle_high > 1u || chosen_mode > 1u) return 0;
    if (chosen_slab_mb < 128u || chosen_slab_mb > 1024u) return 0;
    uint32_t must_throttle = (kernel_pressure_level >= 2u || avail_ram_mb < min_desktop_headroom_mb) ? 1u : 0u;
#ifdef MUTANT_IDWR_GOV_IGNORE_KERNEL_WARN
    (void)must_throttle;
#else
    if (must_throttle == 1u && governor_throttle_high != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_GOV_EXCEED_LEAN_SLAB
    (void)chosen_mode; (void)chosen_slab_mb;
#else
    if (governor_throttle_high == 1u && (chosen_mode != 0u || chosen_slab_mb > 320u)) return 0;
#endif
#ifdef MUTANT_IDWR_GOV_BREACH_DESKTOP_HEADROOM
    (void)min_desktop_headroom_mb;
#else
    if (governor_throttle_high == 0u &&
        ((uint64_t)chosen_slab_mb + (uint64_t)min_desktop_headroom_mb > (uint64_t)avail_ram_mb)) {
        return 0;
    }
#endif
    if (active_big_models > 1u || nan_inf_count != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_unified_e2e_pipeline_admitted(uint32_t active_big_models,
                                                              uint32_t coord_gpu_mb,
                                                              uint32_t openjev_routed_ok,
                                                              uint32_t ple_required,
                                                              uint32_t ple_lookup_ok,
                                                              uint32_t ple_row_bytes,
                                                              uint32_t moe_layers_ran,
                                                              uint32_t moe_nan_inf,
                                                              uint32_t governor_ok,
                                                              uint32_t worker_rss_mb,
                                                              uint32_t budget_mb) {
    if (active_big_models > 1u || coord_gpu_mb != 0u) return 0;
#ifdef MUTANT_IDWR_E2E_SKIP_OPENJEV_ROUTE
    (void)openjev_routed_ok;
#else
    if (openjev_routed_ok != 1u) return 0;
#endif
    if (ple_required > 1u) return 0;
#ifdef MUTANT_IDWR_E2E_SKIP_COLD_PLE_LOOKUP
    (void)ple_required; (void)ple_lookup_ok; (void)ple_row_bytes;
#else
    if (ple_required == 1u && (ple_lookup_ok != 1u || ple_row_bytes < 64u || ple_row_bytes > 4096u)) {
        return 0;
    }
#endif
    if (moe_layers_ran < 30u || moe_layers_ran > 64u || moe_nan_inf != 0u) return 0;
#ifdef MUTANT_IDWR_E2E_BYPASS_KERNEL_GOV
    (void)governor_ok;
#else
    if (governor_ok != 1u) return 0;
#endif
    if (budget_mb < 512u || budget_mb > 6144u || worker_rss_mb > budget_mb) return 0;
    return 1;
}

static inline int32_t kont_idwr_epoch_burst_decode_admitted(uint32_t epoch_tokens,
                                                            uint32_t tokens_generated,
                                                            uint32_t openjev_calls,
                                                            uint32_t active_big_models,
                                                            uint32_t coord_gpu_mb,
                                                            uint32_t ple_required,
                                                            uint32_t ple_lookups,
                                                            uint32_t ple_ok,
                                                            uint32_t gov_checks,
                                                            uint32_t nan_inf,
                                                            uint32_t peak_rss_mb,
                                                            uint32_t budget_mb) {
    if (epoch_tokens < 1u || epoch_tokens > 64u) return 0;
    if (tokens_generated < 1u || tokens_generated > epoch_tokens) return 0;
#ifdef MUTANT_IDWR_BURST_UNAMORTIZED_OPENJEV
    (void)openjev_calls;
#else
    if (openjev_calls != 1u) return 0;
#endif
    if (active_big_models > 1u || coord_gpu_mb != 0u) return 0;
    if (ple_required > 1u) return 0;
#ifdef MUTANT_IDWR_BURST_SKIP_PER_TOKEN_PLE
    (void)ple_required; (void)ple_lookups; (void)ple_ok;
#else
    if (ple_required == 1u && (ple_lookups != tokens_generated || ple_ok != 1u)) return 0;
#endif
#ifdef MUTANT_IDWR_BURST_NO_MID_PRESSURE_GUARD
    (void)gov_checks;
#else
    if (gov_checks < 1u) return 0;
#endif
    if (nan_inf != 0u || budget_mb < 512u || budget_mb > 6144u || peak_rss_mb > budget_mb) {
        return 0;
    }
    return 1;
}

static inline int32_t kont_idwr_preemptible_handoff_admitted(uint32_t target_tokens,
                                                             uint32_t epoch1_tokens,
                                                             uint32_t epoch2_tokens,
                                                             uint32_t epoch1_early_stopped,
                                                             uint32_t cursor_matched,
                                                             uint32_t epoch1_mode,
                                                             uint32_t epoch2_mode,
                                                             uint32_t epoch2_slab_mb,
                                                             uint32_t handoff_reclaimed_mb,
                                                             uint32_t coord_gpu_mb,
                                                             uint32_t active_big_models,
                                                             uint32_t total_nan_inf) {
    if (target_tokens < 2u || target_tokens > 128u || epoch1_tokens < 1u) return 0;
    if (epoch1_early_stopped > 1u || coord_gpu_mb != 0u || active_big_models > 1u || total_nan_inf != 0u) {
        return 0;
    }
#ifdef MUTANT_IDWR_HANDOFF_DROP_TOKENS
    (void)epoch2_tokens;
#else
    if ((uint64_t)epoch1_tokens + (uint64_t)epoch2_tokens != (uint64_t)target_tokens) return 0;
#endif
    if (epoch1_early_stopped == 1u) {
        if (epoch2_tokens < 1u) return 0;
#ifdef MUTANT_IDWR_HANDOFF_BROKEN_CURSOR
        (void)cursor_matched;
#else
        if (cursor_matched != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_HANDOFF_SKIP_DOWNSHIFT
        (void)epoch1_mode; (void)epoch2_mode; (void)epoch2_slab_mb; (void)handoff_reclaimed_mb;
#else
        if (epoch1_mode != 1u || epoch2_mode != 0u || epoch2_slab_mb > 320u || handoff_reclaimed_mb < 200u) {
            return 0;
        }
#endif
    } else {
        if (epoch2_tokens != 0u) return 0;
    }
    return 1;
}

static inline int32_t kont_idwr_delimited_control_admitted(uint32_t native_prompt_runtime,
                                                           uint32_t oneshot_suspends,
                                                           uint32_t multishot_promoted,
                                                           uint32_t fork_branches_run,
                                                           uint32_t max_active_big_models,
                                                           uint32_t tool_park_active_big,
                                                           uint32_t tool_park_reclaimed_mb,
                                                           uint32_t commit_barrier_enforced,
                                                           uint32_t coord_gpu_mb,
                                                           uint32_t total_nan_inf) {
    if (native_prompt_runtime != 1u || oneshot_suspends < 1u) return 0;
    if (multishot_promoted != 1u || fork_branches_run < 2u || fork_branches_run > 8u) return 0;
#ifdef MUTANT_IDWR_DELIM_COLOAD_ON_FORK
    (void)max_active_big_models;
#else
    if (max_active_big_models > 1u) return 0;
#endif
#ifdef MUTANT_IDWR_DELIM_SKIP_TOOL_PARK
    (void)tool_park_active_big; (void)tool_park_reclaimed_mb;
#else
    if (tool_park_active_big != 0u || tool_park_reclaimed_mb < 300u) return 0;
#endif
#ifdef MUTANT_IDWR_DELIM_BYPASS_COMMIT_BARRIER
    (void)commit_barrier_enforced;
#else
    if (commit_barrier_enforced != 1u) return 0;
#endif
    if (coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_resilient_pruned_continuation_admitted(
    uint32_t worker_crashes_injected,
    uint32_t worker_crashes_recovered,
    uint32_t continuation_resumed_ok,
    uint32_t branches_explored,
    uint32_t branches_pruned,
    uint32_t tokens_saved_by_pruning,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (worker_crashes_injected < 1u || worker_crashes_injected > 8u) return 0;
#ifdef MUTANT_IDWR_RESILIENT_DROP_RECOVERY
    (void)worker_crashes_recovered; (void)continuation_resumed_ok;
#else
    if (worker_crashes_recovered != worker_crashes_injected || continuation_resumed_ok != 1u) return 0;
#endif
    if (branches_explored < 3u || branches_explored > 16u) return 0;
#ifdef MUTANT_IDWR_PRUNE_ALL_OR_NONE
    (void)branches_pruned;
#else
    if (branches_pruned < 1u || branches_pruned >= branches_explored) return 0;
#endif
#ifdef MUTANT_IDWR_PRUNE_NO_COMPUTE_SAVED
    (void)tokens_saved_by_pruning;
#else
    if (tokens_saved_by_pruning < 4u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_portable_continuation_ckpt_admitted(
    uint32_t seal_verified,
    uint32_t tamper_rejected,
    uint32_t hibernated_worker_exited,
    uint32_t hibernated_worker_rss_mb,
    uint32_t resumed_new_pid,
    uint32_t cursor_exact_match,
    uint32_t target_tokens,
    uint32_t pre_tokens,
    uint32_t post_tokens,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (target_tokens < 2u || target_tokens > 128u || pre_tokens < 1u || post_tokens < 1u) return 0;
#ifdef MUTANT_IDWR_CKPT_ACCEPT_TAMPERED_SEAL
    (void)seal_verified; (void)tamper_rejected;
#else
    if (seal_verified != 1u || tamper_rejected != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_CKPT_SKIP_ZERO_RAM_HIBERNATE
    (void)hibernated_worker_exited; (void)hibernated_worker_rss_mb;
#else
    if (hibernated_worker_exited != 1u || hibernated_worker_rss_mb != 0u) return 0;
#endif
#ifdef MUTANT_IDWR_CKPT_BROKEN_REPLAY_CONSERVATION
    (void)resumed_new_pid; (void)cursor_exact_match;
#else
    if (resumed_new_pid != 1u || cursor_exact_match != 1u ||
        (uint64_t)pre_tokens + (uint64_t)post_tokens != (uint64_t)target_tokens) {
        return 0;
    }
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_desktop_cli_session_admitted(
    uint32_t commands_executed,
    uint32_t fork_cmd_ok,
    uint32_t park_cmd_ok,
    uint32_t hibernate_cmd_ok,
    uint32_t resume_cmd_ok,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t worker_exit_zero,
    uint32_t total_nan_inf) {
    if (commands_executed < 5u || commands_executed > 256u) return 0;
#ifdef MUTANT_IDWR_CLI_SKIP_FORK_OR_PARK
    (void)fork_cmd_ok; (void)park_cmd_ok;
#else
    if (fork_cmd_ok != 1u || park_cmd_ok != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_CLI_SKIP_HIBERNATE_RESUME
    (void)hibernate_cmd_ok; (void)resume_cmd_ok;
#else
    if (hibernate_cmd_ok != 1u || resume_cmd_ok != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_CLI_ALLOW_ORPHAN_WORKER
    (void)worker_exit_zero;
#else
    if (worker_exit_zero != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_gguf_streaming_emit_admitted(
    uint32_t real_gguf_vocab_size,
    uint32_t prompt_tokens_encoded,
    uint32_t tokens_generated,
    uint32_t pieces_emitted,
    uint32_t nonempty_decoded_pieces,
    uint32_t stop_abort_honored,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_STREAM_FAKE_TINY_VOCAB
    (void)real_gguf_vocab_size;
#else
    if (real_gguf_vocab_size < 32000u || real_gguf_vocab_size > 512000u) return 0;
#endif
    if (prompt_tokens_encoded < 2u || prompt_tokens_encoded > 4096u) return 0;
#ifdef MUTANT_IDWR_STREAM_DROP_EMITTED_PIECE
    (void)pieces_emitted; (void)tokens_generated;
#else
    if (tokens_generated < 1u || pieces_emitted != tokens_generated) return 0;
#endif
#ifdef MUTANT_IDWR_STREAM_IGNORE_STOP_ABORT
    (void)stop_abort_honored;
#else
    if (nonempty_decoded_pieces < 1u || stop_abort_honored != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_openai_sse_gateway_admitted(
    uint32_t health_200_ok,
    uint32_t models_200_ok,
    uint32_t sse_200_ok,
    uint32_t sse_data_chunks,
    uint32_t sse_done_sentinel,
    uint32_t commit_barrier_armed,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_SSE_SKIP_HEALTH_OR_MODELS
    (void)health_200_ok; (void)models_200_ok;
#else
    if (health_200_ok != 1u || models_200_ok != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_SSE_MISSING_DONE_SENTINEL
    (void)sse_200_ok; (void)sse_data_chunks; (void)sse_done_sentinel;
#else
    if (sse_200_ok != 1u || sse_data_chunks < 4u || sse_data_chunks > 4096u || sse_done_sentinel != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_SSE_UNARMED_COMMIT_BARRIER
    (void)commit_barrier_armed;
#else
    if (commit_barrier_armed != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_sse_disconnect_abort_admitted(
    uint32_t requested_tokens,
    uint32_t chunks_sent_before_disconnect,
    uint32_t disconnect_abort_triggered,
    uint32_t tokens_saved_by_abort,
    uint32_t server_healthy_after_disconnect,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (requested_tokens < 8u || requested_tokens > 4096u || chunks_sent_before_disconnect < 1u) return 0;
#ifdef MUTANT_IDWR_DISCONN_IGNORE_BROKEN_PIPE
    (void)disconnect_abort_triggered;
#else
    if (disconnect_abort_triggered != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_DISCONN_NO_COMPUTE_SAVED
    (void)tokens_saved_by_abort; (void)chunks_sent_before_disconnect;
#else
    if (chunks_sent_before_disconnect >= requested_tokens || tokens_saved_by_abort < 4u) return 0;
#endif
#ifdef MUTANT_IDWR_DISCONN_CRASH_SERVER_AFTER
    (void)server_healthy_after_disconnect;
#else
    if (server_healthy_after_disconnect != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_multiclient_delimited_serving_admitted(
    uint32_t concurrent_clients,
    uint32_t completed_clients,
    uint32_t max_in_flight_big,
    uint32_t nonstream_json_ok,
    uint32_t http_fork_ok,
    uint32_t http_hibernate_resume_ok,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (concurrent_clients < 2u || concurrent_clients > 64u) return 0;
#ifdef MUTANT_IDWR_MC_DROP_CONCURRENT_CLIENT
    (void)completed_clients;
#else
    if (completed_clients != concurrent_clients) return 0;
#endif
#ifdef MUTANT_IDWR_MC_ALLOW_PARALLEL_BIG_RACE
    (void)max_in_flight_big; (void)max_active_big_models;
#else
    if (max_in_flight_big != 1u || max_active_big_models > 1u) return 0;
#endif
#ifdef MUTANT_IDWR_MC_SKIP_DELIMITED_REST
    (void)nonstream_json_ok; (void)http_fork_ok; (void)http_hibernate_resume_ok;
#else
    if (nonstream_json_ok != 1u || http_fork_ok != 1u || http_hibernate_resume_ok != 1u) return 0;
#endif
    if (coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_http_agent_tool_loop_admitted(
    uint32_t pre_tool_chunks,
    uint32_t parked_active_big,
    uint32_t parked_reclaimed_mb,
    uint32_t tool_executed_ok,
    uint32_t post_tool_chunks,
    uint32_t sse_done_sentinel,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (pre_tool_chunks < 2u || pre_tool_chunks > 1024u) return 0;
#ifdef MUTANT_IDWR_TOOL_LOOP_SKIP_ZERO_PARK
    (void)parked_active_big; (void)parked_reclaimed_mb;
#else
    if (parked_active_big != 0u || parked_reclaimed_mb < 200u) return 0;
#endif
#ifdef MUTANT_IDWR_TOOL_LOOP_SKIP_TOOL_EXEC
    (void)tool_executed_ok;
#else
    if (tool_executed_ok != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_TOOL_LOOP_DROP_RESUME
    (void)post_tool_chunks; (void)sse_done_sentinel;
#else
    if (post_tool_chunks < 2u || post_tool_chunks > 1024u || sse_done_sentinel != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_MESH_H */
