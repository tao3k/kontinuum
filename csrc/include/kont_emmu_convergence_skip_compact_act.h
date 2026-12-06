/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Neutral C11 Mathematical Contract for Online Self-Measured Residual-
 * Convergence Epistemic Depth-Skip (Closed-Loop Anti-Drift Streak) & Unified
 * Compact-Activation Zero-Dead-Write FFN Pipeline (`REQ-EMMU-76..77`,
 * `csrc/include/kont_emmu_convergence_skip_compact_act.h`).
 *
 * Strictly platform-agnostic & zero closed-cardinality naming: no backend
 * identifiers, no hardcoded tuning suffixes in public symbols.
 */

#ifndef KONT_EMMU_CONVERGENCE_SKIP_COMPACT_ACT_H
#define KONT_EMMU_CONVERGENCE_SKIP_COMPACT_ACT_H

#include <stdint.h>

#define KONT_CONV_SKIP_BPS_SCALE          10000u
#define KONT_CONV_SKIP_MAX_TAU_BPS        5000u  /* <= 50% max convergence threshold */
#define KONT_CONV_SKIP_MAX_STREAK_LIMIT   3u     /* strict anti-drift ceiling */
#define KONT_COMPACT_ACT_ELEM_BYTES       2u
#define KONT_WIDE_ACT_ELEM_BYTES          4u
#define KONT_COMPACT_ACT_HALF_CORE_CAP    16384u

typedef struct {
    uint32_t conv_tau_bps;
    uint32_t max_skip_streak;
    uint32_t audit_exact;
    uint32_t min_warmup_layers;
} kont_conv_depth_skip_policy_t;

typedef struct {
    uint32_t batch_tokens;
    uint32_t hidden_dim;
    uint32_t all_consumers_compact;
    uint32_t emit_wide_xnorm;
    uint32_t fused_conv_telemetry;
    uint32_t reduce_sram_bytes;
} kont_compact_act_pipe_plan_t;

/* REQ-EMMU-76: Online Residual-Convergence Depth-Skip Policy Admission */
static inline int kont_conv_depth_skip_policy_ok(const kont_conv_depth_skip_policy_t *p) {
    if (!p) return 0;
    if (p->conv_tau_bps > KONT_CONV_SKIP_MAX_TAU_BPS) return 0;
    if (p->audit_exact != 0u && p->conv_tau_bps != 0u) return 0;
    if (p->conv_tau_bps > 0u) {
        if (p->max_skip_streak == 0u || p->max_skip_streak > KONT_CONV_SKIP_MAX_STREAK_LIMIT) return 0;
        if (p->min_warmup_layers == 0u) return 0;
    }
    return 1;
}

/* REQ-EMMU-76: Closed-Loop Per-Token Convergence Self-Skip Predicate:
 *   - Strictly NEVER skips during warmup (`layer_idx < min_warmup_layers`).
 *   - Strictly NEVER skips protected AST Spine tokens (`is_spine_protected != 0`).
 *   - Strictly NEVER skips in Audit-Exact mode (`audit_exact != 0` or `conv_tau_bps == 0`).
 *   - Strictly enforces anti-drift ceiling (`cur_streak < max_skip_streak`). */
static inline uint32_t kont_conv_depth_skip_admit(const kont_conv_depth_skip_policy_t *p,
                                                  uint32_t layer_idx,
                                                  uint32_t is_spine_protected,
                                                  uint32_t conv_ratio_bps,
                                                  uint32_t cur_streak) {
    if (!p || !kont_conv_depth_skip_policy_ok(p)) return 0u;
    if (p->audit_exact != 0u || p->conv_tau_bps == 0u) return 0u;
    if (layer_idx < p->min_warmup_layers) return 0u;
    if (is_spine_protected != 0u) return 0u;
    if (cur_streak >= p->max_skip_streak) return 0u;
    return (conv_ratio_bps < p->conv_tau_bps) ? 1u : 0u;
}

/* REQ-EMMU-76: Anti-Drift Streak Transition Function:
 *   - Increments streak on skip (strictly bounded by `max_skip_streak`).
 *   - Resets streak to 0 immediately on any full Sparse MoE execution. */
static inline uint32_t kont_conv_depth_skip_next_streak(uint32_t cur_streak,
                                                        uint32_t skipped,
                                                        uint32_t max_skip_streak) {
    if (skipped == 0u || max_skip_streak == 0u) return 0u;
    return (cur_streak < max_skip_streak) ? (cur_streak + 1u) : max_skip_streak;
}

/* REQ-EMMU-77: Unified Compact-Activation Zero-Dead-Write Pipeline Contract:
 *   - Eliminating wide `x_norm` writes (`emit_wide_xnorm == 0`) is ONLY sound
 *     when `all_consumers_compact != 0` (Router, Shared, and ALL Sparse buckets
 *     consume compact activations directly!).
 *   - Fused Reduce + Next RMSNorm + Convergence Telemetry stays strictly within
 *     half-core SRAM (`<= 16,384 B`). */
static inline int kont_compact_act_pipe_plan_ok(const kont_compact_act_pipe_plan_t *p) {
    if (!p) return 0;
    if (p->batch_tokens == 0u || p->batch_tokens > 8192u) return 0;
    if (p->hidden_dim < 64u || (p->hidden_dim & 63u) != 0u || p->hidden_dim > 16384u) return 0;
    if (p->emit_wide_xnorm == 0u && p->all_consumers_compact == 0u) return 0;
    if (p->reduce_sram_bytes == 0u || p->reduce_sram_bytes > KONT_COMPACT_ACT_HALF_CORE_CAP) return 0;
    return 1;
}

/* REQ-EMMU-77: Per-Layer Activation Write Traffic Saved (Bytes) */
static inline uint64_t kont_compact_act_saved_write_bytes(uint32_t batch_tokens,
                                                          uint32_t hidden_dim,
                                                          uint32_t emit_wide_xnorm) {
    if (emit_wide_xnorm != 0u) return 0ULL;
    return (uint64_t)batch_tokens * (uint64_t)hidden_dim * (uint64_t)KONT_WIDE_ACT_ELEM_BYTES;
}

#endif /* KONT_EMMU_CONVERGENCE_SKIP_COMPACT_ACT_H */
