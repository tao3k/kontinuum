/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Neutral ISO C11 Formal Contract Header for:
 *   - REQ-EMMU-82: Closed-Loop Convergence-Novelty Pyramidal Compaction &
 *                  Governor Schedule Synthesis
 *   - REQ-EMMU-83: Shared-Gate Adaptive Token Compaction, Warmup-Safe
 *                  Non-Spine Router-Mass & Compact-Bucket Block-Sparse Layout
 *
 * Strict Neutrality Guarantee:
 *   - Pure ISO C11 (<stdint.h> only). Zero vendor/backend/runtime/model names.
 *   - Open-cardinality, semantic-parameterized structures and invariants.
 *   - Overflow-safe 32-bit bounded arithmetic verified by Lean 4, Quint, and CBMC.
 */

#ifndef KONT_EMMU_CONV_PYRAMID_GATE_COMPACT_H
#define KONT_EMMU_CONV_PYRAMID_GATE_COMPACT_H

#include <stdint.h>

#define KONT_CONV_PYR_BPS_SCALE              10000u
#define KONT_CONV_PYR_MIN_RETENTION_BPS      2500u
#define KONT_CONV_PYR_MAX_LAYERS             64u
#define KONT_CONV_PYR_MAX_BATCH              65536u
#define KONT_CONV_PYR_MAX_WARMUP_LAYERS      8u

#define KONT_SH_GATE_MAX_SKIP_TAU_BPS        5000u
#define KONT_WARMUP_RMASS_MIN_BPS            8000u
#define KONT_COMPACT_BLK_ENERGY_B4_BASE      0u
#define KONT_COMPACT_BLK_ENERGY_B4_CAP       1536u
#define KONT_COMPACT_BLK_ENERGY_B3_BASE      1536u
#define KONT_COMPACT_BLK_ENERGY_B3_CAP       512u
#define KONT_COMPACT_BLK_ENERGY_B2_BASE      2048u
#define KONT_COMPACT_BLK_ENERGY_B2_CAP       512u
#define KONT_COMPACT_BLK_ENERGY_TOTAL_SLOTS  2560u

typedef struct {
    uint32_t batch_tokens;
    uint32_t layer_count;
    uint32_t warmup_layers;
    uint32_t target_retention_bps;
    uint32_t sink_tokens;
    uint32_t local_tail_tokens;
    uint32_t spine_pinned_count;
    uint32_t align_quantum;
    uint64_t prunable_mask;
    uint32_t audit_exact;
    uint32_t use_conv_novelty;
} kont_conv_pyramid_sched_cfg_t;

typedef struct {
    uint32_t layer_count;
    uint32_t protected_floor;
    uint32_t terminal_tokens;
    uint32_t compaction_steps;
    uint32_t layer_tokens[KONT_CONV_PYR_MAX_LAYERS];
} kont_conv_pyramid_schedule_t;

typedef struct {
    uint32_t top_k;
    uint32_t sh_gate_skip_tau_bps;
    uint32_t warmup_mass_bps;
    uint32_t warmup_k_floor;
    uint32_t enable_compact_bucket_blk_sparse;
    uint32_t audit_exact;
} kont_sh_gate_warmup_cfg_t;

typedef struct {
    uint32_t exec_shared;
    uint32_t effective_mass_bps;
    uint32_t effective_k_floor;
} kont_sh_gate_warmup_decision_t;

static inline uint32_t kont_conv_pyr_ceil_div_u32(uint32_t num, uint32_t den) {
    return (num + den - 1u) / den;
}

static inline uint32_t kont_conv_pyr_round_up_u32(uint32_t val, uint32_t quantum, uint32_t cap) {
    uint32_t q = (quantum == 0u) ? 1u : quantum;
    uint32_t rem = val % q;
    uint32_t up = (rem == 0u) ? val : (val + (q - rem));
    return (up > cap) ? cap : up;
}

static inline int kont_conv_pyramid_cfg_valid(const kont_conv_pyramid_sched_cfg_t *cfg) {
    if (!cfg) return 0;
    if (cfg->batch_tokens == 0u || cfg->batch_tokens > KONT_CONV_PYR_MAX_BATCH) return 0;
    if (cfg->layer_count == 0u || cfg->layer_count > KONT_CONV_PYR_MAX_LAYERS) return 0;
    if (cfg->warmup_layers == 0u || cfg->warmup_layers > KONT_CONV_PYR_MAX_WARMUP_LAYERS) return 0;
    if (cfg->warmup_layers > cfg->layer_count) return 0;
    if (cfg->target_retention_bps < KONT_CONV_PYR_MIN_RETENTION_BPS ||
        cfg->target_retention_bps > KONT_CONV_PYR_BPS_SCALE) return 0;
    if (cfg->sink_tokens > cfg->batch_tokens ||
        cfg->local_tail_tokens > cfg->batch_tokens ||
        cfg->spine_pinned_count > cfg->batch_tokens) return 0;
    if (cfg->sink_tokens + cfg->local_tail_tokens > cfg->batch_tokens) return 0;
    if (cfg->sink_tokens + cfg->local_tail_tokens + cfg->spine_pinned_count > cfg->batch_tokens) return 0;
    if (cfg->align_quantum == 0u || cfg->align_quantum > 1024u) return 0;
    if (cfg->audit_exact > 1u || cfg->use_conv_novelty > 1u) return 0;
    return 1;
}

/* REQ-EMMU-82 Closed-Loop Governor-to-Pyramid Schedule Synthesizer:
 *   - Audit-exact or 10000 bps retention -> strictly flat lossless schedule.
 *   - Warmup layers [0 .. warmup_layers-1] remain strictly at batch_tokens.
 *   - Non-prunable layers (prunable_mask bit l == 0) never compact.
 *   - Strictly monotonic non-increasing across depth.
 *   - Every layer >= max(sink + local_tail + spine_pinned, ceil(B * 25%)). */
static inline int kont_conv_pyramid_schedule_build(const kont_conv_pyramid_sched_cfg_t *cfg,
                                                   kont_conv_pyramid_schedule_t *out) {
    if (!kont_conv_pyramid_cfg_valid(cfg) || !out) return -1;

    uint32_t B = cfg->batch_tokens;
    uint32_t L = cfg->layer_count;
    uint32_t pinned_floor = cfg->sink_tokens + cfg->local_tail_tokens + cfg->spine_pinned_count;
    uint32_t ratio_floor  = kont_conv_pyr_ceil_div_u32(B * KONT_CONV_PYR_MIN_RETENTION_BPS, KONT_CONV_PYR_BPS_SCALE);
    uint32_t prot_floor   = (pinned_floor > ratio_floor) ? pinned_floor : ratio_floor;
    if (prot_floor > B) prot_floor = B;

    out->layer_count     = L;
    out->protected_floor = prot_floor;
    out->compaction_steps = 0u;

    if (cfg->audit_exact != 0u || cfg->target_retention_bps >= KONT_CONV_PYR_BPS_SCALE || L <= cfg->warmup_layers) {
        for (uint32_t l = 0u; l < L; ++l) out->layer_tokens[l] = B;
        out->terminal_tokens = B;
        return 0;
    }

    uint32_t raw_target = kont_conv_pyr_ceil_div_u32(B * cfg->target_retention_bps, KONT_CONV_PYR_BPS_SCALE);
    uint32_t eff_target = (raw_target < prot_floor) ? prot_floor : raw_target;
    eff_target = kont_conv_pyr_round_up_u32(eff_target, cfg->align_quantum, B);
    if (eff_target < prot_floor) eff_target = prot_floor;
    if (eff_target > B) eff_target = B;

    uint32_t total_prunable = 0u;
    for (uint32_t l = cfg->warmup_layers; l < L; ++l) {
        if (((cfg->prunable_mask >> l) & 1ULL) != 0ULL) total_prunable++;
    }
    if (total_prunable == 0u || eff_target >= B) {
        for (uint32_t l = 0u; l < L; ++l) out->layer_tokens[l] = B;
        out->terminal_tokens = B;
        return 0;
    }

    uint32_t drop_total = B - eff_target;
    uint32_t seen_prunable = 0u;
    uint32_t prev = B;
    for (uint32_t l = 0u; l < L; ++l) {
        uint32_t cur = prev;
        if (l >= cfg->warmup_layers && (((cfg->prunable_mask >> l) & 1ULL) != 0ULL)) {
            seen_prunable++;
            uint32_t drop_l = (drop_total * seen_prunable) / total_prunable;
            uint32_t cand = B - drop_l;
            cand = kont_conv_pyr_round_up_u32(cand, cfg->align_quantum, B);
            if (cand < eff_target) cand = eff_target;
            if (cand < prot_floor) cand = prot_floor;
            if (cand > prev) cand = prev;
            cur = cand;
            if (cur < prev) out->compaction_steps++;
        }
        out->layer_tokens[l] = cur;
        prev = cur;
    }
    out->terminal_tokens = out->layer_tokens[L - 1u];
    return 0;
}

static inline int kont_conv_pyramid_schedule_verify(const kont_conv_pyramid_sched_cfg_t *cfg,
                                                    const kont_conv_pyramid_schedule_t *sch) {
    if (!kont_conv_pyramid_cfg_valid(cfg) || !sch) return 0;
    if (sch->layer_count != cfg->layer_count) return 0;
    uint32_t B = cfg->batch_tokens;
    uint32_t L = cfg->layer_count;
    uint32_t pinned_floor = cfg->sink_tokens + cfg->local_tail_tokens + cfg->spine_pinned_count;
    uint32_t ratio_floor  = kont_conv_pyr_ceil_div_u32(B * KONT_CONV_PYR_MIN_RETENTION_BPS, KONT_CONV_PYR_BPS_SCALE);
    uint32_t prot_floor   = (pinned_floor > ratio_floor) ? pinned_floor : ratio_floor;
    if (prot_floor > B) prot_floor = B;
    if (sch->protected_floor != prot_floor) return 0;
    if (sch->layer_tokens[0] != B) return 0;
    for (uint32_t l = 0u; l < L; ++l) {
        uint32_t lt = sch->layer_tokens[l];
        if (lt > B || lt < prot_floor) return 0;
        if (cfg->audit_exact != 0u && lt != B) return 0;
        if (l < cfg->warmup_layers && lt != B) return 0;
        if (l > 0u && lt > sch->layer_tokens[l - 1u]) return 0;
        if (l > 0u && (((cfg->prunable_mask >> l) & 1ULL) == 0ULL) && lt != sch->layer_tokens[l - 1u]) return 0;
    }
    if (sch->terminal_tokens != sch->layer_tokens[L - 1u]) return 0;
    return 1;
}

/* REQ-EMMU-83 Shared-Gate Adaptive Token Compaction & Warmup-Safe Router-Mass */
static inline int kont_sh_gate_warmup_cfg_valid(const kont_sh_gate_warmup_cfg_t *cfg) {
    if (!cfg) return 0;
    if (cfg->top_k == 0u || cfg->top_k > 16u) return 0;
    if (cfg->sh_gate_skip_tau_bps > KONT_SH_GATE_MAX_SKIP_TAU_BPS) return 0;
    if (cfg->warmup_mass_bps != 0u &&
        (cfg->warmup_mass_bps < KONT_WARMUP_RMASS_MIN_BPS || cfg->warmup_mass_bps > KONT_CONV_PYR_BPS_SCALE)) {
        return 0;
    }
    if (cfg->warmup_mass_bps != 0u && cfg->warmup_mass_bps < KONT_CONV_PYR_BPS_SCALE) {
        uint32_t min_safe_floor = (cfg->top_k >= 4u) ? 4u : cfg->top_k;
        if (cfg->warmup_k_floor < min_safe_floor || cfg->warmup_k_floor > cfg->top_k) return 0;
    } else if (cfg->warmup_k_floor > cfg->top_k) {
        return 0;
    }
    if (cfg->enable_compact_bucket_blk_sparse > 1u || cfg->audit_exact > 1u) return 0;
    return 1;
}

static inline int kont_sh_gate_warmup_eval(const kont_sh_gate_warmup_cfg_t *cfg,
                                           uint32_t is_spine,
                                           uint32_t is_warmup,
                                           uint32_t conv_bypassed,
                                           uint32_t sh_gate_bps,
                                           uint32_t active_sh_enabled,
                                           kont_sh_gate_warmup_decision_t *out) {
    if (!kont_sh_gate_warmup_cfg_valid(cfg) || !out) return -1;
    if (is_spine > 1u || is_warmup > 1u || conv_bypassed > 1u || active_sh_enabled > 1u) return -1;
    if (sh_gate_bps > KONT_CONV_PYR_BPS_SCALE) return -1;

    /* 1. Shared-Expert Execution Decision:
     *    Spine tokens, audit-exact mode, warmup layers, or disabled active-shared
     *    ALWAYS execute the shared expert unconditionally. */
    uint32_t skip_sh = 0u;
    if (cfg->audit_exact == 0u && active_sh_enabled != 0u && is_spine == 0u && is_warmup == 0u) {
        if (conv_bypassed != 0u) {
            skip_sh = 1u;
        } else if (cfg->sh_gate_skip_tau_bps > 0u && sh_gate_bps < cfg->sh_gate_skip_tau_bps) {
            skip_sh = 1u;
        }
    }
    out->exec_shared = (skip_sh == 0u) ? 1u : 0u;

    /* 2. Warmup-Layer Router-Mass Decision:
     *    Spine tokens and audit-exact mode ALWAYS retain 100% mass & full top_k.
     *    Non-Spine tokens on warmup layers may prune only above warmup_mass_bps
     *    (>= 8000 bps) with hard floor >= min(4, top_k). */
    if (cfg->audit_exact != 0u || is_spine != 0u || is_warmup == 0u ||
        cfg->warmup_mass_bps == 0u || cfg->warmup_mass_bps >= KONT_CONV_PYR_BPS_SCALE) {
        out->effective_mass_bps = KONT_CONV_PYR_BPS_SCALE;
        out->effective_k_floor  = cfg->top_k;
    } else {
        out->effective_mass_bps = cfg->warmup_mass_bps;
        out->effective_k_floor  = cfg->warmup_k_floor;
    }
    return 0;
}

/* REQ-EMMU-83 Disjoint Per-Bucket Block-Energy Addressing (b4, b3, b2):
 * Guarantees zero cross-bucket aliasing and strict bounds < total_slots. */
static inline int kont_compact_bucket_energy_slot(uint32_t bucket_idx,
                                                  uint32_t group_idx,
                                                  uint32_t total_slots,
                                                  uint32_t *out_slot) {
    if (!out_slot || total_slots < KONT_COMPACT_BLK_ENERGY_TOTAL_SLOTS) return -1;
    uint32_t base = 0u, cap = 0u;
    if (bucket_idx == 4u) {
        base = KONT_COMPACT_BLK_ENERGY_B4_BASE; cap = KONT_COMPACT_BLK_ENERGY_B4_CAP;
    } else if (bucket_idx == 3u) {
        base = KONT_COMPACT_BLK_ENERGY_B3_BASE; cap = KONT_COMPACT_BLK_ENERGY_B3_CAP;
    } else if (bucket_idx == 2u) {
        base = KONT_COMPACT_BLK_ENERGY_B2_BASE; cap = KONT_COMPACT_BLK_ENERGY_B2_CAP;
    } else {
        return -1;
    }
    if (group_idx >= cap) return -1;
    *out_slot = base + group_idx;
    return 0;
}

#endif /* KONT_EMMU_CONV_PYRAMID_GATE_COMPACT_H */
