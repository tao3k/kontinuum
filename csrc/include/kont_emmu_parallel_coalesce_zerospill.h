/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Neutral C11 Mathematical Contract for All-Core Multi-TG Parallel
 * Epistemic Coalescing, Zero-Spill Full-Occupancy Paired-Block Compute
 * Tile Governance, and Heterogeneous Zero-Penalty Context Ceiling Control
 * (`REQ-EMMU-74..75`, `csrc/include/kont_emmu_parallel_coalesce_zerospill.h`).
 *
 * Strictly platform-agnostic & zero closed-cardinality naming: no backend
 * identifiers, no hardcoded tuning suffixes in public symbols.
 */

#ifndef KONT_EMMU_PARALLEL_COALESCE_ZEROSPILL_H
#define KONT_EMMU_PARALLEL_COALESCE_ZEROSPILL_H

#include <stdint.h>

#define KONT_PAR_COALESCE_MAX_EXPERTS        512u
#define KONT_PAR_COALESCE_MAX_BATCH          4096u
#define KONT_PAR_COALESCE_MAX_TOPK           16u
#define KONT_PAR_COALESCE_TG_THREADS         256u
#define KONT_PAR_COALESCE_LOCAL_SRAM_BYTES   4096u
#define KONT_PAR_COALESCE_HALF_CORE_CAP      16384u

/* Canonical 3-phase all-core parallel coalescer ordering */
#define KONT_PAR_COALESCE_PHASE_TOPK_HIST    0u
#define KONT_PAR_COALESCE_PHASE_EXFOLD_EMIT  1u
#define KONT_PAR_COALESCE_PHASE_SCATTER      2u
#define KONT_PAR_COALESCE_PHASE_SPARSE_GU    3u

/* Zero-spill full-occupancy paired-block compute invariants */
#define KONT_ZEROSPILL_HALF_CORE_SRAM_CAP    16384u
#define KONT_ZEROSPILL_MAX_ACCUM_PER_UNIT    8u
#define KONT_ZEROSPILL_MIN_FULL_OCCUPANCY    1024u
#define KONT_ZEROSPILL_PAIRED_K_ALIGN        64u
#define KONT_ZEROSPILL_TILE_CAP_STANDARD     64u

/* Heterogeneous Zero-Penalty Context Ceiling execution tiers */
#define KONT_CTX_CEIL_TIER_LOW_POWER_CPU     0u
#define KONT_CTX_CEIL_TIER_PERF_CPU          1u
#define KONT_CTX_CEIL_TIER_GPU_ATTN_OFFLOAD  2u
#define KONT_CTX_CEIL_MIN_OOPP_KEEP_BPS      2500u
#define KONT_CTX_CEIL_BPS_SCALE              10000u

typedef struct {
    uint32_t batch_tokens;
    uint32_t n_experts;
    uint32_t top_k;
    uint32_t k_min;
    uint32_t k_min_protected;
    uint32_t mass_threshold_bps;
    uint32_t bypass_tau_bps;
    uint32_t local_sram_bytes;
} kont_par_coalesce_plan_t;

typedef struct {
    uint32_t hidden_dim;
    uint32_t ffn_dim;
    uint32_t group_tile_cap;
    uint32_t sram_bytes;
    uint32_t accum_tiles_per_unit;
    uint32_t max_threads_per_tg;
    uint32_t paired_k_stride;
} kont_zerospill_tile_plan_t;

typedef struct {
    uint32_t l_ctx_tokens;
    uint32_t oopp_keep_bps;
    uint32_t attn_active_bps;
    uint32_t gdn_const_us;
    uint32_t attn_us_per_k_eff;
    uint32_t gpu_wall_us;
    uint32_t live_avail_mib;
    uint32_t min_headroom_mib;
    uint32_t os_pressure_level;
} kont_context_ceiling_plan_t;

/* REQ-EMMU-74: All-Core Multi-TG Parallel Coalescer Admission Contract */
static inline int kont_par_coalesce_plan_ok(const kont_par_coalesce_plan_t *p) {
    if (!p) return 0;
    if (p->batch_tokens == 0u || p->batch_tokens > KONT_PAR_COALESCE_MAX_BATCH) return 0;
    if (p->n_experts == 0u || p->n_experts > KONT_PAR_COALESCE_MAX_EXPERTS) return 0;
    if (p->top_k == 0u || p->top_k > KONT_PAR_COALESCE_MAX_TOPK || p->top_k > p->n_experts) return 0;
    if (p->k_min == 0u || p->k_min > p->top_k) return 0;
    if (p->k_min_protected < p->k_min || p->k_min_protected > p->top_k) return 0;
    if (p->mass_threshold_bps < 5000u || p->mass_threshold_bps > KONT_CTX_CEIL_BPS_SCALE) return 0;
    if (p->bypass_tau_bps > KONT_CTX_CEIL_BPS_SCALE) return 0;
    if (p->local_sram_bytes == 0u || p->local_sram_bytes > KONT_PAR_COALESCE_HALF_CORE_CAP) return 0;
    return 1;
}

/* REQ-EMMU-74: Phase-1 Top-K & Local-Histogram TG count (full-GPU parallelism) */
static inline uint32_t kont_par_coalesce_topk_tgs(uint32_t batch_tokens) {
    if (batch_tokens == 0u) return 0u;
    return (batch_tokens + KONT_PAR_COALESCE_TG_THREADS - 1u) / KONT_PAR_COALESCE_TG_THREADS;
}

/* REQ-EMMU-74: Phase-3 ExFold Remap & Scatter TG count */
static inline uint32_t kont_par_coalesce_scatter_tgs(uint32_t batch_tokens, uint32_t top_k) {
    if (batch_tokens == 0u || top_k == 0u) return 0u;
    uint32_t pairs = batch_tokens * top_k;
    return (pairs + KONT_PAR_COALESCE_TG_THREADS - 1u) / KONT_PAR_COALESCE_TG_THREADS;
}

/* REQ-EMMU-74: 3-Phase Coalescer DAG Ordering Predicate */
static inline int kont_par_coalesce_phase_dag_ok(uint32_t ph_topk,
                                                 uint32_t ph_emit,
                                                 uint32_t ph_scatter,
                                                 uint32_t ph_sparse_gu) {
    return (ph_topk < ph_emit && ph_emit < ph_scatter && ph_scatter < ph_sparse_gu) ? 1 : 0;
}

/* REQ-EMMU-74: Spine-Immune Bypass Eligibility (Protected Spine NEVER bypassed) */
static inline uint32_t kont_par_coalesce_token_bypass_ok(uint32_t is_spine_protected,
                                                         uint32_t bypass_tau_bps,
                                                         uint32_t token_surprisal_bps) {
    if (is_spine_protected != 0u) return 0u;
    if (bypass_tau_bps == 0u || bypass_tau_bps > KONT_CTX_CEIL_BPS_SCALE) return 0u;
    return (token_surprisal_bps < bypass_tau_bps) ? 1u : 0u;
}

/* REQ-EMMU-75: Zero-Spill Full-Occupancy Paired-Block Compute Tile Contract */
static inline int kont_zerospill_tile_plan_ok(const kont_zerospill_tile_plan_t *p) {
    if (!p) return 0;
    if (p->hidden_dim < KONT_ZEROSPILL_PAIRED_K_ALIGN ||
        (p->hidden_dim & (KONT_ZEROSPILL_PAIRED_K_ALIGN - 1u)) != 0u) return 0;
    if (p->ffn_dim < KONT_ZEROSPILL_PAIRED_K_ALIGN ||
        (p->ffn_dim & (KONT_ZEROSPILL_PAIRED_K_ALIGN - 1u)) != 0u) return 0;
    if (p->paired_k_stride != KONT_ZEROSPILL_PAIRED_K_ALIGN) return 0;
    if (p->group_tile_cap == 0u || p->group_tile_cap > KONT_ZEROSPILL_TILE_CAP_STANDARD) return 0;
    if (p->sram_bytes == 0u || p->sram_bytes > KONT_ZEROSPILL_HALF_CORE_SRAM_CAP) return 0;
    if (p->accum_tiles_per_unit == 0u || p->accum_tiles_per_unit > KONT_ZEROSPILL_MAX_ACCUM_PER_UNIT) return 0;
    if (p->max_threads_per_tg < KONT_ZEROSPILL_MIN_FULL_OCCUPANCY) return 0;
    return 1;
}

/* REQ-EMMU-75: Zero-Spill Paired-Block Activation Predicate for Dispatch */
static inline int kont_zerospill_paired_eligible(uint32_t hidden_dim,
                                                 uint32_t ffn_dim,
                                                 uint32_t batch_tokens) {
    if (batch_tokens == 0u) return 0;
    if (hidden_dim < KONT_ZEROSPILL_PAIRED_K_ALIGN ||
        (hidden_dim & (KONT_ZEROSPILL_PAIRED_K_ALIGN - 1u)) != 0u) return 0;
    if (ffn_dim < KONT_ZEROSPILL_PAIRED_K_ALIGN ||
        (ffn_dim & (KONT_ZEROSPILL_PAIRED_K_ALIGN - 1u)) != 0u) return 0;
    return 1;
}

/* REQ-EMMU-75: Effective Retained Attention Context (Tokens) & Stage-0 Latency Estimate (us) */
static inline uint32_t kont_context_ceiling_eff_kv_tokens(uint32_t l_ctx_tokens,
                                                          uint32_t oopp_keep_bps,
                                                          uint32_t attn_active_bps) {
    if (oopp_keep_bps < KONT_CTX_CEIL_MIN_OOPP_KEEP_BPS || oopp_keep_bps > KONT_CTX_CEIL_BPS_SCALE) return 0u;
    if (attn_active_bps == 0u || attn_active_bps > KONT_CTX_CEIL_BPS_SCALE) return 0u;
    uint64_t after_oopp = ((uint64_t)l_ctx_tokens * (uint64_t)oopp_keep_bps) / (uint64_t)KONT_CTX_CEIL_BPS_SCALE;
    uint64_t eff = (after_oopp * (uint64_t)attn_active_bps) / (uint64_t)KONT_CTX_CEIL_BPS_SCALE;
    return (eff > 0xFFFFFFFFULL) ? 0xFFFFFFFFu : (uint32_t)eff;
}

/* REQ-EMMU-75: Heterogeneous Zero-Penalty Context Ceiling Governor:
 *   - Enforces ADR-0097 hard floor (`oopp_keep_bps >= 2500`) and live RAM safety.
 *   - Selects LOW_POWER_CPU when estimated Stage-0 latency <= 75% of GPU wall,
 *     PERF_CPU when <= 100% of GPU wall (strictly zero-penalty!), and
 *     GPU_ATTN_OFFLOAD when Stage-0 exceeds GPU wall or OS memory pressure rises. */
static inline int kont_context_ceiling_select_tier(const kont_context_ceiling_plan_t *p,
                                                   uint32_t *out_tier,
                                                   uint32_t *out_stage0_us) {
    if (!p || !out_tier || !out_stage0_us) return 0;
    if (p->l_ctx_tokens == 0u || p->l_ctx_tokens > 1048576u) return 0;
    if (p->oopp_keep_bps < KONT_CTX_CEIL_MIN_OOPP_KEEP_BPS || p->oopp_keep_bps > KONT_CTX_CEIL_BPS_SCALE) return 0;
    if (p->attn_active_bps == 0u || p->attn_active_bps > KONT_CTX_CEIL_BPS_SCALE) return 0;
    if (p->gpu_wall_us == 0u) return 0;
    if (p->live_avail_mib < p->min_headroom_mib) return 0;
    uint32_t eff_kv = kont_context_ceiling_eff_kv_tokens(p->l_ctx_tokens, p->oopp_keep_bps, p->attn_active_bps);
    uint64_t attn_us = ((uint64_t)eff_kv * (uint64_t)p->attn_us_per_k_eff) / 1024ULL;
    uint64_t tot_us  = (uint64_t)p->gdn_const_us + attn_us;
    *out_stage0_us = (tot_us > 0xFFFFFFFFULL) ? 0xFFFFFFFFu : (uint32_t)tot_us;
    if (p->os_pressure_level >= 2u || tot_us > (uint64_t)p->gpu_wall_us) {
        *out_tier = KONT_CTX_CEIL_TIER_GPU_ATTN_OFFLOAD;
    } else if (tot_us * 4ULL <= (uint64_t)p->gpu_wall_us * 3ULL) {
        *out_tier = KONT_CTX_CEIL_TIER_LOW_POWER_CPU;
    } else {
        *out_tier = KONT_CTX_CEIL_TIER_PERF_CPU;
    }
    return 1;
}

#endif /* KONT_EMMU_PARALLEL_COALESCE_ZEROSPILL_H */
