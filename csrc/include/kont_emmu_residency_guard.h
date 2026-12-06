/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral Active-RSS, Wired-Stratum & Routing-Entropy
 * Residency Circuit-Breaker (`csrc/include/kont_emmu_residency_guard.h`,
 * `REQ-EMMU-39`).
 *
 * Strict Hexagonal Plane Separation:
 *   - Pure C11 math & deterministic fail-closed guards (zero Scheme/Gambit
 *     symbols, zero env-var reads, zero model-family names, zero vendor-specific
 *     assumptions).
 *   - Consumes hardware telemetry supplied by platform adapters and emits
 *     open-action bitmasks for Plane-2 Scheme orchestration (`ComposedStrataMesh.`).
 */

#ifndef KONT_EMMU_RESIDENCY_GUARD_H
#define KONT_EMMU_RESIDENCY_GUARD_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Open action bitmask returned by `kont_emmu_guard_evaluate`. */
#define KONT_GUARD_ACT_NONE                   0u
#define KONT_GUARD_ACT_DEMOTE_COLD_Q2         (1u << 0u)
#define KONT_GUARD_ACT_RECLAIM_INACTIVE_PAGES (1u << 1u)
#define KONT_GUARD_ACT_SPLIT_MICROBATCH       (1u << 2u)
#define KONT_GUARD_ACT_TRIP_CIRCUIT_BREAKER   (1u << 3u)

/* Default conservative policy bounds (always caller-parameterizable). */
#define KONT_GUARD_MAX_BPS                    10000u
#define KONT_GUARD_DEFAULT_RSS_WATERMARK_BPS  8000u  /* 80% of host RAM ceiling */
#define KONT_GUARD_DEFAULT_WIRED_CEILING_BPS  8000u  /* 80% of GPU working-set ceiling */
#define KONT_GUARD_DEFAULT_SCATTER_BPS        4000u  /* >= 40% unique experts => high entropy */

typedef struct kont_residency_pressure_budget {
    uint64_t host_ram_bytes;         /* Total physical host RAM (e.g., 32 GiB). */
    uint64_t gpu_working_set_bytes;  /* Hardware GPU max recommended working set. */
    uint64_t wave_bw_budget_bytes;   /* Per-wave DRAM read budget before Q2 cold relief. */
    uint32_t rss_watermark_bps;      /* Active-RSS safety ceiling in bps (1..10000). */
    uint32_t wired_ceiling_bps;      /* Multi-model wired-stratum ceiling in bps (1..10000). */
    uint32_t scatter_ratio_bps;      /* Unique-expert ratio threshold in bps (1..10000). */
    uint64_t pagein_trip_pages;      /* Host page-in delta per wave that trips breaker. */
    uint64_t majflt_trip_count;      /* Process major-fault delta that trips breaker. */
} kont_residency_pressure_budget_t;

typedef struct kont_residency_wave_telemetry {
    uint32_t unique_experts;         /* Distinct experts touched in this wave. */
    uint32_t total_experts;          /* Total experts across touched layers. */
    uint64_t estimated_wave_bytes;   /* Estimated DRAM bytes read by this wave. */
    uint64_t self_wired_bytes;       /* Bytes wired by this model's wave strata. */
    uint64_t peer_wired_bytes;       /* Bytes currently wired by co-resident peer models. */
    uint64_t active_rss_bytes;       /* Current combined resident/active working set. */
    uint64_t delta_pageins;          /* Hardware page-ins observed in previous window. */
    uint64_t delta_majflt;           /* Process major page faults in previous window. */
} kont_residency_wave_telemetry_t;

typedef struct kont_residency_guard_decision {
    uint32_t actions_mask;           /* Bitwise OR of `KONT_GUARD_ACT_*`. */
    uint64_t wired_ceiling_bytes;    /* Computed hard multi-model wired ceiling. */
    uint64_t rss_ceiling_bytes;      /* Computed active-RSS ceiling. */
    uint64_t combined_wired_bytes;   /* Overflow-clamped `self_wired + peer_wired`. */
    uint32_t scatter_bps;            /* Observed unique/total expert ratio in bps. */
    int      admit_without_shed;     /* 1 iff wave is safe to admit as-is; 0 => must shed/demote. */
} kont_residency_guard_decision_t;

/* Overflow-safe saturating addition. */
static inline uint64_t kont_guard_sat_add_u64(uint64_t a, uint64_t b) {
    return (UINT64_MAX - a < b) ? UINT64_MAX : (a + b);
}

/* Overflow-safe `floor(bytes * bps / 10000)`. */
static inline uint64_t kont_guard_scale_bps(uint64_t bytes, uint32_t bps) {
    if (bps == 0u || bytes == 0ULL) return 0ULL;
    if (bps >= KONT_GUARD_MAX_BPS) return bytes;
    uint64_t q = bytes / (uint64_t)KONT_GUARD_MAX_BPS;
    uint64_t r = bytes % (uint64_t)KONT_GUARD_MAX_BPS;
    return q * (uint64_t)bps + (r * (uint64_t)bps) / (uint64_t)KONT_GUARD_MAX_BPS;
}

/* Validate budget configuration fail-closed. */
static inline int kont_emmu_guard_budget_ok(const kont_residency_pressure_budget_t *b) {
    if (!b) return 0;
    if (b->host_ram_bytes == 0ULL || b->gpu_working_set_bytes == 0ULL) return 0;
    if (b->rss_watermark_bps == 0u || b->rss_watermark_bps > KONT_GUARD_MAX_BPS) return 0;
    if (b->wired_ceiling_bps == 0u || b->wired_ceiling_bps > KONT_GUARD_MAX_BPS) return 0;
    if (b->scatter_ratio_bps == 0u || b->scatter_ratio_bps > KONT_GUARD_MAX_BPS) return 0;
    if (b->pagein_trip_pages == 0ULL && b->majflt_trip_count == 0ULL) return 0;
    return 1;
}

/* Hard multi-model wired-stratum admission contract (`REQ-EMMU-39`):
 * Prevents IOGPU/kernel residency-eviction storms by forbidding combined wired
 * buffers across co-resident models from exceeding the hardware working-set
 * ceiling (`gpu_working_set_bytes * wired_ceiling_bps / 10000`). */
static inline int kont_emmu_guard_wired_admit_ok(const kont_residency_pressure_budget_t *b,
                                                 uint64_t self_wired_bytes,
                                                 uint64_t peer_wired_bytes) {
    if (!kont_emmu_guard_budget_ok(b)) return 0;
    uint64_t ceiling = kont_guard_scale_bps(b->gpu_working_set_bytes, b->wired_ceiling_bps);
    uint64_t combined = kont_guard_sat_add_u64(self_wired_bytes, peer_wired_bytes);
    return (combined <= ceiling) ? 1 : 0;
}

/* Deterministic fail-closed evaluator for high-entropy scatter, Active-RSS
 * watermark pressure, wired-stratum oversubscription, and page-fault spikes. */
static inline int kont_emmu_guard_evaluate(const kont_residency_pressure_budget_t *b,
                                           const kont_residency_wave_telemetry_t *t,
                                           kont_residency_guard_decision_t *out) {
    if (!out) return -1;
    out->actions_mask = KONT_GUARD_ACT_NONE;
    out->wired_ceiling_bytes = 0ULL;
    out->rss_ceiling_bytes = 0ULL;
    out->combined_wired_bytes = 0ULL;
    out->scatter_bps = 0u;
    out->admit_without_shed = 0;

    if (!kont_emmu_guard_budget_ok(b) || !t) {
        out->actions_mask = KONT_GUARD_ACT_TRIP_CIRCUIT_BREAKER;
        return -1;
    }

    uint64_t wired_ceil = kont_guard_scale_bps(b->gpu_working_set_bytes, b->wired_ceiling_bps);
    uint64_t rss_ceil   = kont_guard_scale_bps(b->host_ram_bytes, b->rss_watermark_bps);
    uint64_t comb_wired = kont_guard_sat_add_u64(t->self_wired_bytes, t->peer_wired_bytes);
    uint64_t proj_rss   = kont_guard_sat_add_u64(t->active_rss_bytes, t->estimated_wave_bytes);

    uint32_t scatter_bps = 0u;
    if (t->total_experts > 0u) {
        uint64_t num = (uint64_t)t->unique_experts * (uint64_t)KONT_GUARD_MAX_BPS;
        uint64_t ratio = num / (uint64_t)t->total_experts;
        scatter_bps = (ratio > (uint64_t)KONT_GUARD_MAX_BPS) ? KONT_GUARD_MAX_BPS : (uint32_t)ratio;
    }

    uint32_t acts = KONT_GUARD_ACT_NONE;

    /* Rule 1: High-entropy expert scatter or DRAM bandwidth cliff -> Q2 cold relief. */
    if (scatter_bps >= b->scatter_ratio_bps ||
        (b->wave_bw_budget_bytes > 0ULL && t->estimated_wave_bytes > b->wave_bw_budget_bytes)) {
        acts |= KONT_GUARD_ACT_DEMOTE_COLD_Q2;
    }

    /* Rule 2: Active-RSS watermark pressure -> Q2 cold demotion + cold page reclaim. */
    if (proj_rss > rss_ceil) {
        acts |= (KONT_GUARD_ACT_DEMOTE_COLD_Q2 | KONT_GUARD_ACT_RECLAIM_INACTIVE_PAGES);
    }

    /* Rule 3: Multi-model wired-stratum ceiling breach -> trip breaker + reclaim + Q2. */
    if (comb_wired > wired_ceil) {
        acts |= (KONT_GUARD_ACT_TRIP_CIRCUIT_BREAKER |
                 KONT_GUARD_ACT_RECLAIM_INACTIVE_PAGES |
                 KONT_GUARD_ACT_DEMOTE_COLD_Q2);
    }

    /* Rule 4: Observed NVMe page-in or major-fault storm -> trip breaker + micro-batch split. */
    if ((b->pagein_trip_pages > 0ULL && t->delta_pageins >= b->pagein_trip_pages) ||
        (b->majflt_trip_count > 0ULL && t->delta_majflt >= b->majflt_trip_count)) {
        acts |= (KONT_GUARD_ACT_TRIP_CIRCUIT_BREAKER |
                 KONT_GUARD_ACT_RECLAIM_INACTIVE_PAGES |
                 KONT_GUARD_ACT_SPLIT_MICROBATCH);
    }

    out->actions_mask = acts;
    out->wired_ceiling_bytes = wired_ceil;
    out->rss_ceiling_bytes = rss_ceil;
    out->combined_wired_bytes = comb_wired;
    out->scatter_bps = scatter_bps;
    out->admit_without_shed = ((acts & KONT_GUARD_ACT_TRIP_CIRCUIT_BREAKER) == 0u) ? 1 : 0;
    return 0;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_RESIDENCY_GUARD_H */
