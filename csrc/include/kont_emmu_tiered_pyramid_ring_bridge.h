/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Single-Source Formal Contract Header for ADR-0111:
 *   Tiered Q4_K / Q2_EMMU On-GPU Live Requantized Pyramidal Mega-Wave x
 *   0-ULP Radix Merkle Compaction x Open N-Bank Disjoint Async Ring
 *   (`csrc/include/kont_emmu_tiered_pyramid_ring_bridge.h`, `policy_bits == 0`).
 *
 * Composes `ADR-0110` (`kont_emmu_vpt_megawave_bridge.h`) with `REQ-EMMU-68..71`
 * (`kont_emmu_megawave_pyramid_radix.h`, `kont_emmu_tiered_vpt_ring.h`) under
 * formally proven compositional co-invariants:
 *   1. Pyramidal Survival Floor >= max(ceil(B_unique / 4), sink + tail + P_uniq)
 *      with strict monotone non-increasing `layer_tokens[l] <= layer_tokens[l-1]`,
 *      and strictly flat `layer_tokens[l] == B_unique` in Audit-Exact mode.
 *   2. Tiered Q4_K -> Q2_EMMU Atomic VPT Precision Lock:
 *      All SLC-pinned hot experts (`e < n_hot`) AND all experts in Audit-Exact
 *      mode (`audit_exact != 0`) strictly retain full `Q4_K` precision; cold
 *      experts compact 1.80x on-GPU into `Q2_EMMU` (`-39.3%` model weight RAM).
 *   3. Open N-Bank Disjoint Ring Admission (`2 <= n_banks <= 4`) with automatic
 *      single-bank degradation under live OS memory pressure (`plvl >= 2`).
 */
#ifndef KONT_EMMU_TIERED_PYRAMID_RING_BRIDGE_H
#define KONT_EMMU_TIERED_PYRAMID_RING_BRIDGE_H

#include <stdint.h>
#include <stddef.h>
#include "kont_emmu_megawave_pyramid_radix.h"
#include "kont_emmu_tiered_vpt_ring.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_TPR_CAP_ON_GPU_Q2_REQUANT   (1u << 0)
#define KONT_TPR_CAP_PYRAMID_MERKLE      (1u << 1)
#define KONT_TPR_CAP_OPEN_NBANK_RING     (1u << 2)
#define KONT_TPR_CAP_AUDIT_Q4K_LOCK      (1u << 3)

#define KONT_TPR_MAX_LAYERS              64u
#define KONT_TPR_MAX_EXPERTS             512u

/* 1. Compositional Safe Pyramidal Schedule over Merkle-Compacted Batch:
 *    - In Audit-Exact mode (`audit_exact != 0`): strictly FLAT `layer_tokens[l] = b_unique`.
 *    - In Pyramidal mode (`audit_exact == 0`): computes monotone non-increasing
 *      `layer_tokens[0..layer_count-1]` strictly bounded below by BOTH the 25%
 *      hard survival floor AND `pinned = sink + tail + unique_prot_cnt`. */
static inline int32_t kont_tpr_build_pyramid_schedule(
    uint32_t b_unique,
    uint32_t layer_count,
    uint32_t shallow_layers,
    uint32_t mid_end_layer,
    uint32_t min_survival_bps,
    uint32_t sink_tokens,
    uint32_t local_tail_tokens,
    uint32_t unique_prot_cnt,
    uint32_t audit_exact,
    uint32_t *out_layer_tokens)
{
    if (!out_layer_tokens) return 0;
    if (b_unique == 0u || b_unique > KONT_RADIX_PYRAMID_MAX_MEGA_BATCH) return 0;
    if (layer_count == 0u || layer_count > KONT_TPR_MAX_LAYERS) return 0;
    if (sink_tokens > b_unique || local_tail_tokens > b_unique || unique_prot_cnt > b_unique) {
        return 0;
    }
    uint64_t pinned64 = (uint64_t)sink_tokens + (uint64_t)local_tail_tokens + (uint64_t)unique_prot_cnt;
    if (pinned64 > (uint64_t)b_unique) return 0;
    uint32_t pinned = (uint32_t)pinned64;

    if (audit_exact != 0u) {
        for (uint32_t l = 0u; l < layer_count; ++l) out_layer_tokens[l] = b_unique;
        return 1;
    }

    if (shallow_layers > mid_end_layer) return 0;
    uint32_t prev = b_unique;
    for (uint32_t l = 0u; l < layer_count; ++l) {
        uint32_t lt = kont_megawave_pyramid_layer_tokens(
            b_unique, l, shallow_layers, mid_end_layer, min_survival_bps, pinned);
        if (lt > prev) lt = prev;
        if (lt < pinned) lt = pinned;
        if (lt == 0u) return 0;
        if (l > 0u && lt < prev) {
            if (!kont_megawave_pyramid_compact_ok(prev, lt, KONT_RADIX_PYRAMID_MAX_MEGA_BATCH,
                                                  sink_tokens, local_tail_tokens, unique_prot_cnt)) {
                return 0;
            }
        }
        out_layer_tokens[l] = lt;
        prev = lt;
    }
    return 1;
}

/* 2. Compositional Tiered Q4_K / Q2_EMMU Precision Plan & Monotonic Footprint Gate:
 *    - Enforces hot-core Q4_K immunity (`e < n_hot_experts`) and Audit-Exact Q4_K lock.
 *    - Outputs exact per-layer blk32 byte footprint (`tiered <= full_q4k`). */
static inline int32_t kont_tpr_plan_tiered_vpt(
    uint32_t n_experts,
    uint32_t n_hot_experts,
    uint32_t min_hot_floor,
    uint32_t audit_exact,
    uint32_t *out_full_blk32_bytes,
    uint32_t *out_tiered_blk32_bytes)
{
    uint32_t cold_b = (audit_exact != 0u)
                      ? KONT_TIERED_VPT_Q4K_BLK32_BYTES
                      : KONT_TIERED_VPT_Q2_BLK32_BYTES;
    kont_tiered_precision_plan_t plan = {
        n_experts, n_hot_experts, min_hot_floor,
        KONT_TIERED_VPT_Q4K_BLK32_BYTES, cold_b, audit_exact
    };
    if (!kont_tiered_precision_plan_ok(&plan)) return 0;
    uint32_t full_b   = n_experts * KONT_TIERED_VPT_Q4K_BLK32_BYTES;
    uint32_t tiered_b = kont_tiered_precision_layer_blk32_bytes(&plan);
    if (tiered_b == 0u || tiered_b > full_b) return 0;
    if (out_full_blk32_bytes)   *out_full_blk32_bytes   = full_b;
    if (out_tiered_blk32_bytes) *out_tiered_blk32_bytes = tiered_b;
    return 1;
}

/* 3. Compositional Open N-Bank Ring Execution Admission Gate:
 *    - Enforces `tenant_domain > 0`, `2 <= n_banks <= 4`, `n_waves >= 1`,
 *      and live OS pressure smooth degradation (`plvl >= 2 => eff_inflight = 1`). */
static inline int32_t kont_tpr_ring_exec_admit(
    uint32_t tenant_domain,
    uint32_t n_waves,
    uint32_t n_banks,
    uint32_t per_bank_ws_mib,
    uint32_t live_avail_mib,
    uint32_t min_headroom_mib,
    uint32_t os_pressure_level,
    uint32_t *out_eff_inflight)
{
    if (tenant_domain == 0u || n_waves == 0u || n_waves > 64u) return 0;
    if (n_banks < KONT_MEGAWAVE_RING_MIN_BANKS || n_banks > KONT_MEGAWAVE_RING_MAX_BANKS) return 0;
    if (live_avail_mib < min_headroom_mib) return 0;
    uint32_t eff = kont_megawave_ring_admit_ok(
        n_banks, 1u, per_bank_ws_mib, live_avail_mib, min_headroom_mib, os_pressure_level)
        ? n_banks : 1u;
    if (out_eff_inflight) *out_eff_inflight = eff;
    return 1;
}

/* Exported C11 ABI (`csrc/core/substrate_tiered_pyramid_ring.c`) */
uint32_t kont_substrate_tpr_caps(void);

void *kont_substrate_tpr_open(uint32_t n_layers,
                              uint32_t n_experts,
                              uint32_t hidden_dim,
                              uint32_t sparse_ffn_dim,
                              uint32_t shared_ffn_dim,
                              uint32_t max_batch,
                              uint32_t top_k,
                              uint32_t n_banks,
                              uint32_t ram_budget_mib,
                              uint32_t min_headroom_mib);

void kont_substrate_tpr_close(void *handle);

uint32_t kont_substrate_tpr_hidden_dim(void *handle);

/* Live on-GPU Q4_K -> Q2_EMMU cold-tail requantizer + atomic VPT bank flip.
 * out_f64_2: [0]=requant_gpu_ms, [1]=ram_savings_pct
 * out_u64_2: [0]=full_q4k_weight_bytes, [1]=tiered_weight_bytes */
int32_t kont_substrate_tpr_requant_cold_to_q2(void *handle,
                                              uint32_t n_hot_experts,
                                              double *out_f64_2,
                                              uint64_t *out_u64_2);

/* Atomically restore full Q4_K precision on all experts (for Audit-Exact). */
int32_t kont_substrate_tpr_restore_full_q4k(void *handle);

/* Execute Open N-Bank Disjoint Tiered Pyramidal Mega-Wave Ring:
 * cfg_u32_18:
 *   [0] n_waves, [1] n_banks, [2] n_reqs, [3] seq_len, [4] layer_start, [5] layer_count,
 *   [6] shallow_layers, [7] mid_end_layer, [8] min_survival_bps, [9] sink_tokens,
 *   [10] local_tail_tokens, [11] waves_fused, [12] group_cap, [13] bypass_tau_bps,
 *   [14] tau_fold_bps, [15] flags (bit0=merkle, bit1=serp, bit2=shuf, bit3=audit_exact, bit4=online_exfold),
 *   [16] tenant_domain, [17] n_hot_experts
 * out_f64_3: [0]=total_gpu_ms, [1]=wall_ms, [2]=eff_tok_per_sec
 * out_u32_6: [0]=b_logical, [1]=b_unique, [2]=b_final_layer, [3]=prot_bypasses, [4]=unprot_bypasses, [5]=nan_count */
int32_t kont_substrate_tpr_execute_ring(void *handle,
                                        const float *x_logical,
                                        const uint32_t *tokens,
                                        const uint32_t *req_domains,
                                        const uint64_t *req_policy_seals,
                                        const uint32_t *logical_spine_bits,
                                        uint32_t logical_spine_words,
                                        const float *logical_surprisal,
                                        const uint32_t *cfg_u32_18,
                                        uint64_t base_epoch,
                                        float *y_final_out,
                                        double *out_f64_3,
                                        uint32_t *out_u32_6);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_TIERED_PYRAMID_RING_BRIDGE_H */
