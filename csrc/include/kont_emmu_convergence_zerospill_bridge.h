/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Single-Source Formal Contract Header for ADR-0112:
 *   Adaptive Merkle-Pyramid Crossover x Online Residual-Convergence Depth-Skip
 *   x Zero-Spill Paired-AMX x Compact FP16 Activation Pipe x Autonomous Single-CB
 *   Cold-Tail VPT Migration x Heterogeneous Context-Ceiling Stage-0 Governor
 *   (`csrc/include/kont_emmu_convergence_zerospill_bridge.h`, `policy_bits == 0`).
 *
 * Composes `ADR-0111` (`kont_emmu_tiered_pyramid_ring_bridge.h`) with upstream
 * `REQ-EMMU-72..77` (`kont_emmu_vpt_migration_dag.h`,
 * `kont_emmu_parallel_coalesce_zerospill.h`,
 * `kont_emmu_convergence_skip_compact_act.h`) under formally proven
 * compositional co-invariants:
 *   1. Adaptive Merkle-Pyramid Crossover Governor:
 *      - Audit-Exact (`audit_exact != 0`) -> strictly FLAT `layer_tokens[l] = b_unique`
 *        (`pyramid_active = 0`).
 *      - Below Crossover (`b_unique < min_pyramid_b_uniq`) -> strictly FLAT
 *        `layer_tokens[l] = b_unique` (`pyramid_active = 0`), eliminating
 *        small-batch tile under-fill and per-layer radix-compactor overhead.
 *      - Above Crossover (`b_unique >= min_pyramid_b_uniq && audit_exact == 0`) ->
 *        monotone non-increasing `O(B)` Radix Pyramid strictly bounded below by
 *        `max(floor(b_unique * min_survival_bps / 10000), sink + tail + P_uniq)`.
 *   2. Audit-Exact Total Closure:
 *      `audit_exact != 0 => eff_conv_tau_bps == 0 && use_q2_cold == 0 && pyramid_active == 0`.
 *   3. Compact-FP16 & Zero-Spill Paired-AMX Soundness:
 *      `enable_compact_act != 0` requires `enable_par_zerospill != 0` and
 *      `hidden_dim % 64 == 0 && ffn_dim % 64 == 0`, strictly saving
 *      `layer_count * b_unique * hidden_dim * 4` activation write bytes.
 *   4. Spine-Immune & Layer-0-Immune Convergence Depth-Skip (`streak <= 3`).
 *   5. Heterogeneous Zero-Penalty Stage-0 Context-Ceiling Tiering
 *      (`plvl >= 2 => GPU_ATTN_OFFLOAD`, live RAM >= `min_headroom_mib`).
 */
#ifndef KONT_EMMU_CONVERGENCE_ZEROSPILL_BRIDGE_H
#define KONT_EMMU_CONVERGENCE_ZEROSPILL_BRIDGE_H

#include <stdint.h>
#include <stddef.h>
#include "kont_emmu_tiered_pyramid_ring_bridge.h"
#include "kont_emmu_vpt_migration_dag.h"
#include "kont_emmu_parallel_coalesce_zerospill.h"
#include "kont_emmu_convergence_skip_compact_act.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_CZW_CAP_ADAPTIVE_CROSSOVER   (1u << 0)
#define KONT_CZW_CAP_SINGLE_CB_MIGRATION  (1u << 1)
#define KONT_CZW_CAP_PAR_ZEROSPILL_AMX    (1u << 2)
#define KONT_CZW_CAP_CONV_SKIP_COMPACT    (1u << 3)
#define KONT_CZW_CAP_CTX_CEIL_STAGE0      (1u << 4)

#define KONT_CZW_DEFAULT_MIN_PYRAMID_B    768u
#define KONT_CZW_FLAG_MERKLE              (1u << 0)
#define KONT_CZW_FLAG_SERPENTINE          (1u << 1)
#define KONT_CZW_FLAG_WS_SHUF             (1u << 2)
#define KONT_CZW_FLAG_AUDIT_EXACT         (1u << 3)
#define KONT_CZW_FLAG_ONLINE_EXFOLD       (1u << 4)
#define KONT_CZW_FLAG_DECOUPLED_DAG       (1u << 5)
#define KONT_CZW_FLAG_PAR_ZEROSPILL       (1u << 6)
#define KONT_CZW_FLAG_COMPACT_ACT         (1u << 7)
#define KONT_CZW_FLAG_ADAPTIVE_CROSSOVER  (1u << 8)

typedef struct {
    uint32_t pyramid_active;
    uint32_t eff_conv_tau_bps;
    uint32_t eff_conv_max_streak;
    uint32_t use_par_zerospill;
    uint32_t use_compact_act;
    uint32_t use_decoupled_dag;
    uint32_t use_q2_cold;
    uint32_t eff_inflight_banks;
    uint32_t stage0_tier;
    uint32_t stage0_est_us;
    uint64_t saved_act_write_bytes;
} kont_czw_exec_plan_t;

/* 1. Formally Verified Adaptive Merkle-Pyramid Crossover Schedule:
 *    - `audit_exact != 0` OR (`enable_adaptive != 0 && b_unique < min_pyramid_b_uniq`):
 *      strictly FLAT `layer_tokens[l] = b_unique`, `*out_pyramid_active = 0`.
 *    - Otherwise: delegates to `kont_tpr_build_pyramid_schedule` with strict
 *      monotone non-increasing floor `>= max(floor(B_uniq*min_surv/10000), pinned)`. */
static inline int32_t kont_czw_build_adaptive_schedule(
    uint32_t b_unique,
    uint32_t min_pyramid_b_uniq,
    uint32_t enable_adaptive,
    uint32_t layer_count,
    uint32_t shallow_layers,
    uint32_t mid_end_layer,
    uint32_t min_survival_bps,
    uint32_t sink_tokens,
    uint32_t local_tail_tokens,
    uint32_t unique_prot_cnt,
    uint32_t audit_exact,
    uint32_t *out_layer_tokens,
    uint32_t *out_pyramid_active)
{
    if (!out_layer_tokens || !out_pyramid_active) return 0;
    uint32_t force_flat = (audit_exact != 0u) ? 1u
                        : ((enable_adaptive != 0u && b_unique < min_pyramid_b_uniq) ? 1u : 0u);
    if (!kont_tpr_build_pyramid_schedule(
            b_unique, layer_count, shallow_layers, mid_end_layer,
            min_survival_bps, sink_tokens, local_tail_tokens,
            unique_prot_cnt, force_flat, out_layer_tokens)) {
        return 0;
    }
    *out_pyramid_active = (force_flat == 0u && layer_count > 1u &&
                           out_layer_tokens[layer_count - 1u] < b_unique) ? 1u : 0u;
    return 1;
}

/* 2. Compositional 11-Lever Execution Plan & Audit-Exact Closure Gate:
 *    - Validates Convergence-Skip, Compact-FP16 Pipe, Zero-Spill Paired-AMX,
 *      Open N-Bank Ring admission, and Heterogeneous Stage-0 Context Ceiling.
 *    - Guarantees `audit_exact != 0 => eff_conv_tau_bps == 0 && use_q2_cold == 0`. */
static inline int32_t kont_czw_plan_execution(
    uint32_t b_unique,
    uint32_t layer_count,
    uint32_t hidden_dim,
    uint32_t sparse_ffn_dim,
    uint32_t tenant_domain,
    uint32_t n_waves,
    uint32_t n_banks,
    uint32_t per_bank_ws_mib,
    uint32_t live_avail_mib,
    uint32_t min_headroom_mib,
    uint32_t os_pressure_level,
    uint32_t flags,
    uint32_t req_conv_tau_bps,
    uint32_t req_conv_streak,
    uint32_t req_use_q2_cold,
    uint32_t l_ctx_tokens,
    uint32_t gpu_wall_us,
    kont_czw_exec_plan_t *out_plan)
{
    if (!out_plan) return 0;
    if (b_unique == 0u || b_unique > KONT_RADIX_PYRAMID_MAX_MEGA_BATCH) return 0;
    if (layer_count == 0u || layer_count > KONT_TPR_MAX_LAYERS) return 0;

    uint32_t audit_exact = (flags & KONT_CZW_FLAG_AUDIT_EXACT) ? 1u : 0u;
    uint32_t eff_inflight = 1u;
    if (!kont_tpr_ring_exec_admit(tenant_domain, n_waves, n_banks, per_bank_ws_mib,
                                  live_avail_mib, min_headroom_mib, os_pressure_level,
                                  &eff_inflight)) {
        return 0;
    }

    uint32_t want_par_zs = (flags & KONT_CZW_FLAG_PAR_ZEROSPILL) ? 1u : 0u;
    uint32_t use_par_zs = (want_par_zs != 0u &&
                           kont_zerospill_paired_eligible(hidden_dim, sparse_ffn_dim, b_unique))
                          ? 1u : 0u;
    uint32_t want_compact = (flags & KONT_CZW_FLAG_COMPACT_ACT) ? 1u : 0u;
    uint32_t use_compact = (use_par_zs != 0u && want_compact != 0u) ? 1u : 0u;

    if (use_compact != 0u) {
        kont_compact_act_pipe_plan_t cpipe = {
            b_unique, hidden_dim, 1u, 0u, 1u, 256u
        };
        if (!kont_compact_act_pipe_plan_ok(&cpipe)) return 0;
    }

    uint32_t eff_tau = (audit_exact != 0u || use_compact == 0u) ? 0u : req_conv_tau_bps;
    uint32_t eff_streak = (eff_tau == 0u) ? 0u
                        : ((req_conv_streak == 0u) ? 2u : req_conv_streak);
    kont_conv_depth_skip_policy_t cpol = {
        eff_tau, eff_streak, audit_exact, 1u
    };
    if (!kont_conv_depth_skip_policy_ok(&cpol)) return 0;

    uint32_t stage0_tier = KONT_CTX_CEIL_TIER_LOW_POWER_CPU;
    uint32_t stage0_us = 0u;
    if (l_ctx_tokens > 0u && gpu_wall_us > 0u) {
        kont_context_ceiling_plan_t ccp = {
            l_ctx_tokens,
            KONT_CTX_CEIL_MIN_OOPP_KEEP_BPS,
            5000u,
            180u,
            120u,
            gpu_wall_us,
            live_avail_mib,
            min_headroom_mib,
            os_pressure_level
        };
        if (!kont_context_ceiling_select_tier(&ccp, &stage0_tier, &stage0_us)) return 0;
    }

    out_plan->pyramid_active        = 0u;
    out_plan->eff_conv_tau_bps      = eff_tau;
    out_plan->eff_conv_max_streak   = eff_streak;
    out_plan->use_par_zerospill     = use_par_zs;
    out_plan->use_compact_act       = use_compact;
    out_plan->use_decoupled_dag     = (flags & KONT_CZW_FLAG_DECOUPLED_DAG) ? 1u : 0u;
    out_plan->use_q2_cold           = (audit_exact != 0u) ? 0u : (req_use_q2_cold ? 1u : 0u);
    out_plan->eff_inflight_banks    = eff_inflight;
    out_plan->stage0_tier           = stage0_tier;
    out_plan->stage0_est_us         = stage0_us;
    out_plan->saved_act_write_bytes = (uint64_t)layer_count *
        kont_compact_act_saved_write_bytes(b_unique, hidden_dim, use_compact ? 0u : 1u);
    return 1;
}

/* Exported C11 ABI (`csrc/core/substrate_convergence_zerospill_wave.c`) */
uint32_t kont_substrate_czw_caps(void);

void *kont_substrate_czw_open(uint32_t n_layers,
                              uint32_t n_experts,
                              uint32_t hidden_dim,
                              uint32_t sparse_ffn_dim,
                              uint32_t shared_ffn_dim,
                              uint32_t max_batch,
                              uint32_t top_k,
                              uint32_t n_banks,
                              uint32_t ram_budget_mib,
                              uint32_t min_headroom_mib);

void kont_substrate_czw_close(void *handle);

uint32_t kont_substrate_czw_hidden_dim(void *handle);

/* Autonomous Single-CB On-GPU Cold-Tail Q4_K -> Q2_EMMU VPT Migration (`REQ-EMMU-72`):
 *   out_f64_2: [0]=single_cb_gpu_ms, [1]=ram_savings_pct
 *   out_u64_3: [0]=full_q4k_weight_bytes, [1]=tiered_weight_bytes, [2]=migrated_experts */
int32_t kont_substrate_czw_migrate_cold_tail_online(void *handle,
                                                    uint32_t n_hot_experts,
                                                    uint32_t min_hot_floor,
                                                    uint32_t audit_exact,
                                                    double *out_f64_2,
                                                    uint64_t *out_u64_3);

/* Atomically restore full Q4_K precision on all experts (for Audit-Exact parity). */
int32_t kont_substrate_czw_restore_full_q4k(void *handle);

/* Execute 11-Lever Convergence-ZeroSpill Adaptive Mega-Wave Ring:
 * cfg_u32_22:
 *   [0] n_waves, [1] n_banks, [2] n_reqs, [3] seq_len, [4] layer_start, [5] layer_count,
 *   [6] shallow_layers, [7] mid_end_layer, [8] min_survival_bps, [9] sink_tokens,
 *   [10] local_tail_tokens, [11] waves_fused, [12] group_cap, [13] bypass_tau_bps,
 *   [14] tau_fold_bps, [15] flags (KONT_CZW_FLAG_*), [16] tenant_domain, [17] n_hot_experts,
 *   [18] min_pyramid_b_uniq, [19] conv_skip_tau_bps, [20] conv_max_skip_streak,
 *   [21] l_ctx_tokens
 * out_f64_4: [0]=total_gpu_ms, [1]=wall_ms, [2]=eff_tok_per_sec, [3]=saved_act_mib
 * out_u32_9: [0]=b_logical, [1]=b_unique, [2]=b_final_layer, [3]=prot_bypasses,
 *            [4]=unprot_bypasses, [5]=nan_count, [6]=pyramid_active,
 *            [7]=stage0_tier, [8]=eff_conv_tau_bps */
int32_t kont_substrate_czw_execute_ring(void *handle,
                                        const float *x_logical,
                                        const uint32_t *tokens,
                                        const uint32_t *req_domains,
                                        const uint64_t *req_policy_seals,
                                        const uint32_t *logical_spine_bits,
                                        uint32_t logical_spine_words,
                                        const float *logical_surprisal,
                                        const uint32_t *cfg_u32_22,
                                        uint64_t base_epoch,
                                        float *y_final_out,
                                        double *out_f64_4,
                                        uint32_t *out_u32_9);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_CONVERGENCE_ZEROSPILL_BRIDGE_H */
