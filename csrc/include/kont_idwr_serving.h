/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Sibling C11 Formal Contract Header for Phase 42+ Delimited Serving Plane (`REQ-IDWR-39+`).
 * Split cleanly from `kont_idwr_mesh.h` (`768L`) so every formal header stays `< 800L`.
 */

#ifndef KONT_IDWR_SERVING_H
#define KONT_IDWR_SERVING_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

static inline int32_t kont_idwr_http_resilient_search_admitted(
    uint32_t branches_explored,
    uint32_t branches_pruned,
    uint32_t tokens_saved_by_prune,
    uint32_t sigkill_recovered,
    uint32_t http_zero_500_ok,
    uint32_t sse_done_sentinel,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (branches_explored < 3u || branches_explored > 64u) return 0;
#ifdef MUTANT_IDWR_HSRCH_SKIP_PRUNE
    (void)branches_pruned; (void)tokens_saved_by_prune;
#else
    if (branches_pruned < 1u || branches_pruned >= branches_explored || tokens_saved_by_prune < 4u) return 0;
#endif
#ifdef MUTANT_IDWR_HSRCH_DROP_CRASH_HEAL
    (void)sigkill_recovered; (void)http_zero_500_ok; (void)sse_done_sentinel;
#else
    if (sigkill_recovered < 1u || http_zero_500_ok != 1u || sse_done_sentinel != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_HSRCH_EXCEED_ACTIVE_BIG
    (void)max_active_big_models;
#else
    if (max_active_big_models > 1u) return 0;
#endif
    if (coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_http_chat_resilience_telemetry_admitted(
    uint32_t sigkill_recovered,
    uint32_t chat_http_200_zero_500,
    uint32_t chat_chunks_completed,
    uint32_t chat_done_sentinel,
    uint32_t telemetry_http_200,
    uint32_t telemetry_reports_heal,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (chat_chunks_completed < 4u || chat_chunks_completed > 4096u) return 0;
#ifdef MUTANT_IDWR_CHAT_HEAL_DROP_SIGKILL
    (void)sigkill_recovered; (void)chat_http_200_zero_500; (void)chat_done_sentinel;
#else
    if (sigkill_recovered < 1u || chat_http_200_zero_500 != 1u || chat_done_sentinel != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_CHAT_HEAL_SKIP_TELEMETRY
    (void)telemetry_http_200; (void)telemetry_reports_heal;
#else
    if (telemetry_http_200 != 1u || telemetry_reports_heal != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_CHAT_HEAL_LEAK_GPU
    (void)coord_gpu_mb; (void)max_active_big_models;
#else
    if (max_active_big_models > 1u || coord_gpu_mb != 0u) return 0;
#endif
    if (total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_session_timeline_rewind_admitted(
    uint32_t sessions_tracked,
    uint32_t turns_before_rewind,
    uint32_t rewind_target_turn,
    uint32_t seal_verified,
    uint32_t cursor_exact_match,
    uint32_t cross_model_branch_ok,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (sessions_tracked < 2u || sessions_tracked > 256u) return 0;
    if (turns_before_rewind < 2u || rewind_target_turn < 1u || rewind_target_turn >= turns_before_rewind) return 0;
#ifdef MUTANT_IDWR_REWIND_SKIP_SEAL
    (void)seal_verified;
#else
    if (seal_verified != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_REWIND_CURSOR_DRIFT
    (void)cursor_exact_match;
#else
    if (cursor_exact_match != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_REWIND_NO_BRANCH_FORK
    (void)cross_model_branch_ok;
#else
    if (cross_model_branch_ok != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_session_timeline_persist_admitted(
    uint32_t turns_persisted,
    uint32_t tamper_rejected,
    uint32_t reload_seal_verified,
    uint32_t cross_pid_resumed,
    uint32_t rewind_cursor_match,
    uint32_t cross_model_branch_ok,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (turns_persisted < 2u || turns_persisted > 4096u) return 0;
#ifdef MUTANT_IDWR_PERSIST_SKIP_TAMPER_REJECT
    (void)tamper_rejected; (void)reload_seal_verified;
#else
    if (tamper_rejected != 1u || reload_seal_verified != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_PERSIST_DROP_CROSS_PID
    (void)cross_pid_resumed;
#else
    if (cross_pid_resumed != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_PERSIST_CURSOR_MISMATCH
    (void)rewind_cursor_match; (void)cross_model_branch_ok;
#else
    if (rewind_cursor_match != 1u || cross_model_branch_ok != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_session_dag_branch_admitted(
    uint32_t branch_count,
    uint32_t source_turns_preserved,
    uint32_t fork_seal_verified,
    uint32_t fork_cursor_match,
    uint32_t checkout_switch_ok,
    uint32_t tree_query_ok,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (branch_count < 2u || branch_count > 64u) return 0;
#ifdef MUTANT_IDWR_DAG_TRUNCATE_SOURCE
    (void)source_turns_preserved;
#else
    if (source_turns_preserved != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_DAG_SKIP_FORK_SEAL
    (void)fork_seal_verified; (void)fork_cursor_match;
#else
    if (fork_seal_verified != 1u || fork_cursor_match != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_DAG_DROP_CHECKOUT_TREE
    (void)checkout_switch_ok; (void)tree_query_ok;
#else
    if (checkout_switch_ok != 1u || tree_query_ok != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_session_dag_merge_admitted(
    uint32_t compare_ok,
    uint32_t lca_turn,
    uint32_t dual_seals_verified,
    uint32_t self_merge_rejected,
    uint32_t merge_parent_recorded,
    uint32_t merge_synthesis_tokens,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (lca_turn < 1u || lca_turn > 4096u) return 0;
#ifdef MUTANT_IDWR_MERGE_SKIP_DUAL_SEAL
    (void)dual_seals_verified; (void)compare_ok;
#else
    if (compare_ok != 1u || dual_seals_verified != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_MERGE_ALLOW_SELF_MERGE
    (void)self_merge_rejected;
#else
    if (self_merge_rejected != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_MERGE_DROP_LINEAGE
    (void)merge_parent_recorded; (void)merge_synthesis_tokens;
#else
    if (merge_parent_recorded != 1u || merge_synthesis_tokens < 4u || merge_synthesis_tokens > 4096u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_cli_dag_workflow_admitted(
    uint32_t dag_cmds_executed,
    uint32_t branch_ok,
    uint32_t checkout_ok,
    uint32_t compare_merge_ok,
    uint32_t save_load_ok,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t worker_exit_zero,
    uint32_t total_nan_inf) {
    if (dag_cmds_executed < 6u || dag_cmds_executed > 4096u) return 0;
#ifdef MUTANT_IDWR_CLIDAG_SKIP_BRANCH_CHECKOUT
    (void)branch_ok; (void)checkout_ok;
#else
    if (branch_ok != 1u || checkout_ok != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_CLIDAG_SKIP_COMPARE_MERGE
    (void)compare_merge_ok;
#else
    if (compare_merge_ok != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_CLIDAG_SKIP_SAVE_LOAD
    (void)save_load_ok; (void)worker_exit_zero;
#else
    if (save_load_ok != 1u || worker_exit_zero != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_pruned_dag_automerge_admitted(
    uint32_t branches_explored,
    uint32_t branches_pruned,
    uint32_t tokens_saved_by_prune,
    uint32_t sigkill_recovered,
    uint32_t winner_merged_ok,
    uint32_t sse_done_sentinel,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (branches_explored < 3u || branches_explored > 64u) return 0;
#ifdef MUTANT_IDWR_PDAG_SKIP_PRUNE
    (void)branches_pruned; (void)tokens_saved_by_prune;
#else
    if (branches_pruned < 1u || branches_pruned >= branches_explored || tokens_saved_by_prune < 4u) return 0;
#endif
#ifdef MUTANT_IDWR_PDAG_DROP_SIGKILL_HEAL
    (void)sigkill_recovered;
#else
    if (sigkill_recovered < 1u) return 0;
#endif
#ifdef MUTANT_IDWR_PDAG_SKIP_WINNER_MERGE
    (void)winner_merged_ok; (void)sse_done_sentinel;
#else
    if (winner_merged_ok != 1u || sse_done_sentinel != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_epistemic_judge_automerge_admitted(
    uint32_t prune_threshold_milli,
    uint32_t pruned_branch_conf_milli,
    uint32_t winner_branch_conf_milli,
    uint32_t adaptive_pruned_count,
    uint32_t tokens_saved_by_judge,
    uint32_t winner_merged_ok,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (prune_threshold_milli < 100u || prune_threshold_milli > 950u) return 0;
#ifdef MUTANT_IDWR_JUDGE_IGNORE_THRESHOLD
    (void)pruned_branch_conf_milli; (void)winner_branch_conf_milli;
#else
    if (pruned_branch_conf_milli >= prune_threshold_milli ||
        winner_branch_conf_milli < prune_threshold_milli ||
        winner_branch_conf_milli <= pruned_branch_conf_milli ||
        winner_branch_conf_milli > 1000u) return 0;
#endif
#ifdef MUTANT_IDWR_JUDGE_SKIP_ADAPTIVE_PRUNE
    (void)adaptive_pruned_count; (void)tokens_saved_by_judge;
#else
    if (adaptive_pruned_count < 1u || tokens_saved_by_judge < 4u) return 0;
#endif
#ifdef MUTANT_IDWR_JUDGE_PICK_LOSER
    (void)winner_merged_ok;
#else
    if (winner_merged_ok != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_verified_park_automerge_admitted(
    uint32_t candidates_verified,
    uint32_t failed_pruned_count,
    uint32_t parked_active_big,
    uint32_t parked_reclaimed_mb,
    uint32_t winner_verified_merged,
    uint32_t all_fail_rejected_ok,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (candidates_verified < 2u || candidates_verified > 64u) return 0;
#ifdef MUTANT_IDWR_VPARK_SKIP_ZERO_PARK
    (void)parked_active_big; (void)parked_reclaimed_mb;
#else
    if (parked_active_big != 0u || parked_reclaimed_mb < 256u) return 0;
#endif
#ifdef MUTANT_IDWR_VPARK_KEEP_FAILED_BRANCH
    (void)failed_pruned_count; (void)all_fail_rejected_ok;
#else
    if (failed_pruned_count < 1u || failed_pruned_count >= candidates_verified ||
        all_fail_rejected_ok != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_VPARK_MERGE_UNVERIFIED
    (void)winner_verified_merged;
#else
    if (winner_verified_merged != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_formal_oracle_verified_merge_admitted(
    uint32_t subprocess_oracles_run,
    uint32_t oracle_exit_zero_passed,
    uint32_t oracle_rejected_pruned,
    uint32_t parked_active_big,
    uint32_t parked_reclaimed_mb,
    uint32_t allowlist_enforced,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (subprocess_oracles_run < 2u || subprocess_oracles_run > 64u) return 0;
#ifdef MUTANT_IDWR_ORACLE_SKIP_SUBPROC
    (void)oracle_exit_zero_passed; (void)oracle_rejected_pruned;
#else
    if (oracle_exit_zero_passed < 1u || oracle_rejected_pruned < 1u ||
        (oracle_exit_zero_passed + oracle_rejected_pruned) > subprocess_oracles_run) return 0;
#endif
#ifdef MUTANT_IDWR_ORACLE_SKIP_ZERO_PARK
    (void)parked_active_big; (void)parked_reclaimed_mb;
#else
    if (parked_active_big != 0u || parked_reclaimed_mb < 256u) return 0;
#endif
#ifdef MUTANT_IDWR_ORACLE_BYPASS_ALLOWLIST
    (void)allowlist_enforced;
#else
    if (allowlist_enforced != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_dual_formal_oracle_merge_admitted(
    uint32_t sysml_subprocs_run,
    uint32_t cbmc_subprocs_run,
    uint32_t dual_passed_count,
    uint32_t failed_pruned_count,
    uint32_t parked_active_big,
    uint32_t parked_reclaimed_mb,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
    if (dual_passed_count < 1u || dual_passed_count > 64u ||
        failed_pruned_count < 1u || failed_pruned_count > 64u) return 0;
#ifdef MUTANT_IDWR_DUAL_ORACLE_SKIP_SYSML
    (void)sysml_subprocs_run;
#else
    if (sysml_subprocs_run < 2u || sysml_subprocs_run > 64u ||
        (dual_passed_count + failed_pruned_count) > sysml_subprocs_run) return 0;
#endif
#ifdef MUTANT_IDWR_DUAL_ORACLE_SKIP_CBMC
    (void)cbmc_subprocs_run;
#else
    if (cbmc_subprocs_run < 2u || cbmc_subprocs_run > 64u ||
        (dual_passed_count + failed_pruned_count) > cbmc_subprocs_run) return 0;
#endif
#ifdef MUTANT_IDWR_DUAL_ORACLE_SKIP_ZERO_PARK
    (void)parked_active_big; (void)parked_reclaimed_mb;
#else
    if (parked_active_big != 0u || parked_reclaimed_mb < 256u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_proof_carrying_dag_cut_admitted(
    uint32_t dual_proof_sealed,
    uint32_t sse_events_emitted,
    uint32_t sse_done_ok,
    uint32_t disk_reload_cert_verified,
    uint32_t cert_tamper_rejected,
    uint32_t parked_active_big,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_PCC_SKIP_CERT_SEAL
    (void)dual_proof_sealed; (void)disk_reload_cert_verified;
#else
    if (dual_proof_sealed != 1u || disk_reload_cert_verified != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_PCC_SKIP_TAMPER_REJECT
    (void)cert_tamper_rejected;
#else
    if (cert_tamper_rejected != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_PCC_SKIP_SSE_STREAM
    (void)sse_events_emitted; (void)sse_done_ok;
#else
    if (sse_events_emitted < 3u || sse_events_emitted > 256u || sse_done_ok != 1u) return 0;
#endif
    if (parked_active_big != 0u || max_active_big_models > 1u ||
        coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_proof_merkle_dag_rollback_admitted(
    uint32_t scc_acyclic,
    uint32_t merkle_audit_valid,
    uint32_t verified_cuts_in_chain,
    uint32_t proof_cache_hits,
    uint32_t dirty_cone_dropped,
    uint32_t rollback_cert_preserved,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_PMERKLE_SKIP_SCC_MERKLE
    (void)scc_acyclic; (void)merkle_audit_valid;
#else
    if (scc_acyclic != 1u || merkle_audit_valid != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_PMERKLE_SKIP_CACHE_HIT
    (void)verified_cuts_in_chain; (void)proof_cache_hits;
#else
    if (verified_cuts_in_chain < 2u || verified_cuts_in_chain > 256u ||
        proof_cache_hits < 1u || proof_cache_hits > 256u) return 0;
#endif
#ifdef MUTANT_IDWR_PMERKLE_SKIP_DIRTY_ROLLBACK
    (void)dirty_cone_dropped; (void)rollback_cert_preserved;
#else
    if (dirty_cone_dropped < 1u || dirty_cone_dropped > 256u ||
        rollback_cert_preserved != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_persistent_proof_scc_sched_admitted(
    uint32_t cache_cross_pid_reloaded,
    uint32_t cache_tamper_rejected,
    uint32_t cross_pid_cache_hits,
    uint32_t cycle_detected_and_broken,
    uint32_t post_break_acyclic,
    uint32_t critical_path_tasks_exec,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_PSCHED_SKIP_CACHE_RELOAD
    (void)cache_cross_pid_reloaded; (void)cross_pid_cache_hits;
#else
    if (cache_cross_pid_reloaded != 1u ||
        cross_pid_cache_hits < 1u || cross_pid_cache_hits > 256u) return 0;
#endif
#ifdef MUTANT_IDWR_PSCHED_SKIP_TAMPER_REJECT
    (void)cache_tamper_rejected;
#else
    if (cache_tamper_rejected != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_PSCHED_SKIP_CYCLE_BREAK
    (void)cycle_detected_and_broken; (void)post_break_acyclic; (void)critical_path_tasks_exec;
#else
    if (cycle_detected_and_broken < 1u || cycle_detected_and_broken > 256u ||
        post_break_acyclic != 1u ||
        critical_path_tasks_exec < 2u || critical_path_tasks_exec > 256u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_verified_workflow_autoheal_admitted(
    uint32_t cycle_broken_acyclic,
    uint32_t verified_steps_sealed,
    uint32_t auto_rollback_triggered,
    uint32_t dirty_cone_healed,
    uint32_t final_merkle_cert_ok,
    uint32_t sse_frames_and_done,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_VWF_SKIP_CYCLE_BREAK
    (void)cycle_broken_acyclic;
#else
    if (cycle_broken_acyclic != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_VWF_SKIP_AUTO_ROLLBACK
    (void)verified_steps_sealed; (void)auto_rollback_triggered; (void)dirty_cone_healed;
#else
    if (verified_steps_sealed < 1u || verified_steps_sealed > 64u ||
        auto_rollback_triggered != 1u ||
        dirty_cone_healed < 1u || dirty_cone_healed > 64u) return 0;
#endif
#ifdef MUTANT_IDWR_VWF_SKIP_FINAL_CERT_SSE
    (void)final_merkle_cert_ok; (void)sse_frames_and_done;
#else
    if (final_merkle_cert_ok != 1u || sse_frames_and_done != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_resilient_workflow_witness_diff_admitted(
    uint32_t sigkill_recovered,
    uint32_t workflow_autohealed_ok,
    uint32_t witness_diff_identical_ok,
    uint32_t witness_diff_diverged_count,
    uint32_t tampered_snapshot_rejected,
    uint32_t zero_http_500,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_RWF_SKIP_SIGKILL_HEAL
    (void)sigkill_recovered; (void)workflow_autohealed_ok; (void)zero_http_500;
#else
    if (sigkill_recovered < 1u || sigkill_recovered > 32u ||
        workflow_autohealed_ok != 1u || zero_http_500 != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_RWF_SKIP_WITNESS_DIFF
    (void)witness_diff_identical_ok; (void)witness_diff_diverged_count;
#else
    if (witness_diff_identical_ok != 1u ||
        witness_diff_diverged_count < 1u || witness_diff_diverged_count > 256u) return 0;
#endif
#ifdef MUTANT_IDWR_RWF_SKIP_TAMPER_REJECT
    (void)tampered_snapshot_rejected;
#else
    if (tampered_snapshot_rejected != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_incremental_dirty_cone_reverify_admitted(
    uint32_t dirty_cone_nodes,
    uint32_t clean_nodes_preserved,
    uint32_t witness_patch_exact,
    uint32_t reverified_cert_ok,
    uint32_t invalid_seed_rejected,
    uint32_t sse_frames_and_done,
    uint32_t max_active_big_models,
    uint32_t coord_gpu_mb,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_IREV_SKIP_DIRTY_CONE
    (void)dirty_cone_nodes; (void)invalid_seed_rejected;
#else
    if (dirty_cone_nodes < 1u || dirty_cone_nodes > 256u ||
        invalid_seed_rejected != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_IREV_SKIP_WITNESS_PATCH
    (void)witness_patch_exact; (void)reverified_cert_ok;
#else
    if (witness_patch_exact != 1u || reverified_cert_ok != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_IREV_SKIP_CLEAN_PRESERVE
    (void)clean_nodes_preserved; (void)sse_frames_and_done;
#else
    if (clean_nodes_preserved < 1u || clean_nodes_preserved > 256u ||
        sse_frames_and_done != 1u) return 0;
#endif
    if (max_active_big_models > 1u || coord_gpu_mb != 0u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_zerocopy_file_moe_admitted(
    uint32_t anon_slab_bytes,
    uint32_t cpu_copy_bytes,
    uint32_t micro_peak_phys_mb,
    uint32_t micro_peak_mtl_mb,
    uint32_t full_file_1cb_ok,
    uint32_t parity_rel_ppm,
    uint32_t layers_executed,
    uint32_t max_active_big_models,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_ZCF_SKIP_ZERO_COPY
    (void)anon_slab_bytes; (void)cpu_copy_bytes;
#else
    if (anon_slab_bytes != 0u || cpu_copy_bytes != 0u) return 0;
#endif
#ifdef MUTANT_IDWR_ZCF_SKIP_MICRO_RAM_CAP
    (void)micro_peak_phys_mb; (void)micro_peak_mtl_mb;
#else
    if (micro_peak_phys_mb == 0u || micro_peak_phys_mb > 384u ||
        micro_peak_mtl_mb == 0u || micro_peak_mtl_mb > 96u) return 0;
#endif
#ifdef MUTANT_IDWR_ZCF_SKIP_PARITY_AND_1CB
    (void)full_file_1cb_ok; (void)parity_rel_ppm; (void)layers_executed;
#else
    if (full_file_1cb_ok != 1u || parity_rel_ppm > 100u ||
        layers_executed < 30u || layers_executed > 64u) return 0;
#endif
    if (max_active_big_models > 1u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_zerocopy_async_ring_admitted(
    uint32_t anon_slab_bytes,
    uint32_t cpu_copy_bytes,
    uint32_t async_peak_mtl_mb,
    uint32_t async_faster_than_sync,
    uint32_t adaptive_downshift_ok,
    uint32_t parity_rel_ppm,
    uint32_t layers_executed,
    uint32_t max_active_big_models,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_ZCA_SKIP_ZERO_COPY
    (void)anon_slab_bytes; (void)cpu_copy_bytes;
#else
    if (anon_slab_bytes != 0u || cpu_copy_bytes != 0u) return 0;
#endif
#ifdef MUTANT_IDWR_ZCA_SKIP_ASYNC_OVERLAP
    (void)async_peak_mtl_mb; (void)async_faster_than_sync;
#else
    if (async_peak_mtl_mb == 0u || async_peak_mtl_mb > 96u ||
        async_faster_than_sync != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_ZCA_SKIP_ADAPTIVE_PARITY
    (void)adaptive_downshift_ok; (void)parity_rel_ppm; (void)layers_executed;
#else
    if (adaptive_downshift_ok != 1u || parity_rel_ppm > 100u ||
        layers_executed < 30u || layers_executed > 64u) return 0;
#endif
    if (max_active_big_models > 1u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_elastic_wavefront_moe_admitted(
    uint32_t anon_slab_bytes,
    uint32_t cpu_copy_bytes,
    uint32_t peak_mtl_mb,
    uint32_t load_amortization_x,
    uint32_t pruned_slots,
    uint32_t cos_sim_milli,
    uint32_t layers_executed,
    uint32_t max_active_big_models,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_EWAV_SKIP_ZERO_COPY
    (void)anon_slab_bytes; (void)cpu_copy_bytes;
#else
    if (anon_slab_bytes != 0u || cpu_copy_bytes != 0u) return 0;
#endif
#ifdef MUTANT_IDWR_EWAV_SKIP_ELASTIC_UNION
    (void)load_amortization_x; (void)pruned_slots;
#else
    if (load_amortization_x < 16u || load_amortization_x > 1024u ||
        pruned_slots == 0u) return 0;
#endif
#ifdef MUTANT_IDWR_EWAV_SKIP_RAM_FIDELITY
    (void)peak_mtl_mb; (void)cos_sim_milli; (void)layers_executed;
#else
    if (peak_mtl_mb == 0u || peak_mtl_mb > 64u ||
        cos_sim_milli < 900u || cos_sim_milli > 1000u ||
        layers_executed < 30u || layers_executed > 64u) return 0;
#endif
    if (max_active_big_models > 1u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_spine_lda_wavefront_admitted(
    uint32_t anon_slab_bytes,
    uint32_t cpu_copy_bytes,
    uint32_t peak_mtl_mb,
    uint32_t lda_l2_drift_milli,
    uint32_t cos_sim_milli,
    uint32_t spine_hit_pct,
    uint32_t scatter_survived_ok,
    uint32_t layers_executed,
    uint32_t max_active_big_models,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_SLDA_SKIP_ZERO_COPY
    (void)anon_slab_bytes; (void)cpu_copy_bytes;
#else
    if (anon_slab_bytes != 0u || cpu_copy_bytes != 0u) return 0;
#endif
#ifdef MUTANT_IDWR_SLDA_SKIP_L2_LDA_FIDELITY
    (void)lda_l2_drift_milli; (void)cos_sim_milli;
#else
    if (lda_l2_drift_milli > 35u || cos_sim_milli < 950u || cos_sim_milli > 1000u) return 0;
#endif
#ifdef MUTANT_IDWR_SLDA_SKIP_SPINE_SCATTER_CAP
    (void)peak_mtl_mb; (void)spine_hit_pct; (void)scatter_survived_ok; (void)layers_executed;
#else
    if (peak_mtl_mb == 0u || peak_mtl_mb > 320u ||
        spine_hit_pct < 50u || spine_hit_pct > 100u ||
        scatter_survived_ok != 1u ||
        layers_executed < 30u || layers_executed > 64u) return 0;
#endif
    if (max_active_big_models > 1u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_ascent_spine_migration_admitted(
    uint32_t anon_slab_bytes,
    uint32_t cpu_copy_bytes,
    uint32_t peak_mtl_mb,
    uint32_t lean_thm16_disjoint_ok,
    uint32_t hysteresis_skips,
    uint32_t migrations_applied,
    uint32_t post_mig_spine_hit_pct,
    uint32_t post_mig_superblock_cbs,
    uint32_t max_active_big_models,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_ASPM_SKIP_ZERO_COPY
    (void)anon_slab_bytes; (void)cpu_copy_bytes;
#else
    if (anon_slab_bytes != 0u || cpu_copy_bytes != 0u) return 0;
#endif
#ifdef MUTANT_IDWR_ASPM_SKIP_ASCENT_HYSTERESIS
    (void)lean_thm16_disjoint_ok; (void)hysteresis_skips; (void)migrations_applied;
#else
    if (lean_thm16_disjoint_ok != 1u || hysteresis_skips == 0u || migrations_applied == 0u) return 0;
#endif
#ifdef MUTANT_IDWR_ASPM_SKIP_POST_HOTRELOAD_PEAK
    (void)peak_mtl_mb; (void)post_mig_spine_hit_pct; (void)post_mig_superblock_cbs;
#else
    if (peak_mtl_mb == 0u || peak_mtl_mb > 320u ||
        post_mig_spine_hit_pct < 90u || post_mig_spine_hit_pct > 100u ||
        post_mig_superblock_cbs == 0u) return 0;
#endif
    if (max_active_big_models > 1u || total_nan_inf != 0u) return 0;
    return 1;
}

static inline int32_t kont_idwr_depth_width_wavefront_admitted(
    uint32_t anon_slab_bytes,
    uint32_t cpu_copy_bytes,
    uint32_t peak_mtl_mb,
    uint32_t early_exit_layers_skipped,
    uint32_t early_exit_faster_than_full,
    uint32_t resume_prefix_recomputed,
    uint32_t resume_parity_ppm,
    uint32_t hard_query_full_depth_ok,
    uint32_t max_active_big_models,
    uint32_t total_nan_inf) {
#ifdef MUTANT_IDWR_DWW_SKIP_ZERO_COPY
    (void)anon_slab_bytes; (void)cpu_copy_bytes; (void)peak_mtl_mb;
#else
    if (anon_slab_bytes != 0u || cpu_copy_bytes != 0u ||
        peak_mtl_mb == 0u || peak_mtl_mb > 320u) return 0;
#endif
#ifdef MUTANT_IDWR_DWW_SKIP_EARLY_EXIT_GAIN
    (void)early_exit_layers_skipped; (void)early_exit_faster_than_full;
#else
    if (early_exit_layers_skipped == 0u || early_exit_faster_than_full != 1u) return 0;
#endif
#ifdef MUTANT_IDWR_DWW_SKIP_ZERO_RECOMP_PARITY
    (void)resume_prefix_recomputed; (void)resume_parity_ppm; (void)hard_query_full_depth_ok;
#else
    if (resume_prefix_recomputed != 0u || resume_parity_ppm > 10u ||
        hard_query_full_depth_ok != 1u) return 0;
#endif
    if (max_active_big_models > 1u || total_nan_inf != 0u) return 0;
    return 1;
}

#include "kont_idwr_wavefront_contracts.h"

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_SERVING_H */
