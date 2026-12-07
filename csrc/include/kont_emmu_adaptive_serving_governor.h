/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Single-Source Formal Contract Header for ADR-0114:
 *   Adaptive Inline-vs-Async UMA Head Dispatch Governor, Closed-Loop Surgical
 *   CEGAR Audit-Exact Escalation & Live Serving Wave Admission
 *   (`csrc/include/kont_emmu_adaptive_serving_governor.h`, `policy_bits == 0`).
 *
 * Strictly zero policy bits in C, zero hardcoded model names or layer counts,
 * zero env-var reads, and shared verbatim with CBMC 6.11.0 harnesses.
 */
#ifndef KONT_EMMU_ADAPTIVE_SERVING_GOVERNOR_H
#define KONT_EMMU_ADAPTIVE_SERVING_GOVERNOR_H

#include <stdint.h>
#include "kont_emmu_unified_e2e_bridge.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_ASG_MODE_INLINE                0u
#define KONT_ASG_MODE_ASYNC_OVERLAP         1u
#define KONT_ASG_DEFAULT_SPAWN_OVERHEAD_US  1500u
#define KONT_ASG_MAX_SURGICAL_ROUNDS        2u

typedef struct {
    uint32_t dispatch_mode;      /* KONT_ASG_MODE_INLINE or KONT_ASG_MODE_ASYNC_OVERLAP */
    uint64_t inline_cost_us;     /* gpu_wave_us + est_lmhead_us */
    uint64_t async_cost_us;      /* max(gpu_wave_us, est_lmhead_us) + spawn_overhead_us */
    uint64_t chosen_cost_us;     /* min(inline, async) in nominal; inline in audit_exact */
} kont_asg_head_dispatch_plan_t;

typedef struct {
    uint32_t surgical_rounds;    /* 0 (all clean) or 1 (dirty > 0 or audit_exact) */
    uint32_t eff_dirty_count;
    uint32_t eff_clean_frozen;
    uint32_t require_q4k_lock;
} kont_asg_cegar_plan_t;

/* 1. Empirically-Grounded Dominant Inline-vs-Async UMA Head Dispatch Governor:
 *    - Inline total latency  = gpu_wave_us + est_lmhead_us
 *    - Async overlap latency = max(gpu_wave_us, est_lmhead_us) + spawn_overhead_us
 *    - Audit-Exact (`audit_exact != 0`) strictly selects INLINE for deterministic
 *      sequential execution.
 *    - Nominal mode selects ASYNC_OVERLAP iff `async_cost_us < inline_cost_us`,
 *      mathematically guaranteeing `chosen_cost_us <= min(inline, async)`! */
static inline int32_t kont_asg_select_head_dispatch_mode(
    uint64_t gpu_wave_us,
    uint64_t est_lmhead_us,
    uint64_t spawn_overhead_us,
    uint32_t audit_exact,
    kont_asg_head_dispatch_plan_t *out_plan)
{
    if (!out_plan || gpu_wave_us == 0ULL) return 0;
    uint64_t inline_us = gpu_wave_us + est_lmhead_us;
    uint64_t max_stage = (gpu_wave_us >= est_lmhead_us) ? gpu_wave_us : est_lmhead_us;
    uint64_t async_us  = max_stage + spawn_overhead_us;

    uint32_t mode = KONT_ASG_MODE_INLINE;
    uint64_t chosen = inline_us;
    if (audit_exact == 0u && async_us < inline_us) {
        mode = KONT_ASG_MODE_ASYNC_OVERLAP;
        chosen = async_us;
    }

    out_plan->dispatch_mode  = mode;
    out_plan->inline_cost_us = inline_us;
    out_plan->async_cost_us  = async_us;
    out_plan->chosen_cost_us = chosen;
    return 1;
}

/* 2. Closed-Loop Surgical CEGAR Audit-Exact Escalation Plan:
 *    - Strictly terminates in <= 1 surgical round (`0` if all clean, `1` if dirty > 0).
 *    - Enforces `eff_dirty_count + eff_clean_frozen == n_reqs`.
 *    - Audit-Exact forces `eff_dirty_count == n_reqs`, `eff_clean_frozen == 0`,
 *      and `require_q4k_lock == 1`. */
static inline int32_t kont_asg_plan_cegar_escalation(
    uint32_t n_reqs,
    uint32_t dirty_count,
    uint32_t audit_exact,
    uint32_t max_surgical_rounds,
    kont_asg_cegar_plan_t *out_plan)
{
    if (!out_plan) return 0;
    if (n_reqs == 0u || n_reqs > KONT_E2E_MAX_REQS) return 0;
    if (dirty_count > n_reqs) return 0;
    if (max_surgical_rounds == 0u || max_surgical_rounds > KONT_ASG_MAX_SURGICAL_ROUNDS) return 0;

    if (audit_exact != 0u) {
        out_plan->surgical_rounds  = 1u;
        out_plan->eff_dirty_count  = n_reqs;
        out_plan->eff_clean_frozen = 0u;
        out_plan->require_q4k_lock = 1u;
        return 1;
    }

    out_plan->surgical_rounds  = (dirty_count > 0u) ? 1u : 0u;
    out_plan->eff_dirty_count  = dirty_count;
    out_plan->eff_clean_frozen = n_reqs - dirty_count;
    out_plan->require_q4k_lock = (dirty_count > 0u) ? 1u : 0u;
    return 1;
}

/* 3. Live Multi-Session Serving Wave Admission Gate:
 *    - Enforces positive tenant domain, bounded logical wave <= 4,096,
 *      non-empty subspace <= vocab, live RAM headroom, and OS pressure < 3. */
static inline int32_t kont_asg_session_wave_admit(
    uint32_t tenant_domain,
    uint32_t n_reqs,
    uint32_t seq_len,
    uint32_t vocab_size,
    uint32_t cand_count,
    uint32_t live_avail_mib,
    uint32_t min_headroom_mib,
    uint32_t os_pressure_level)
{
    if (tenant_domain == 0u) return 0;
    if (n_reqs == 0u || n_reqs > KONT_E2E_MAX_REQS) return 0;
    if (seq_len == 0u || seq_len > KONT_E2E_MAX_LOGICAL) return 0;
    uint64_t bl64 = (uint64_t)n_reqs * (uint64_t)seq_len;
    if (bl64 == 0ULL || bl64 > (uint64_t)KONT_E2E_MAX_LOGICAL) return 0;
    if (vocab_size == 0u || cand_count == 0u || cand_count > KONT_E2E_MAX_CANDS || cand_count > vocab_size) {
        return 0;
    }
    if (live_avail_mib < min_headroom_mib) return 0;
    if (os_pressure_level >= 3u) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_ADAPTIVE_SERVING_GOVERNOR_H */
