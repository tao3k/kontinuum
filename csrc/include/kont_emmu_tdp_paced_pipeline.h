/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral Power-Proportional TDP Heterogeneous Pacing,
 * Zero-Bubble Open N-Slot Async CB Pipeline & Semantic Kernel-Family Contract
 * (`REQ-EMMU-60..61`, `ADR-0097`, `ADR-0104`, `ADR-0106`,
 * `csrc/include/kont_emmu_tdp_paced_pipeline.h`).
 *
 * Strict Hexagonal & Parameterized Design:
 *   - Pure C11 contract predicates (zero Scheme/Gambit symbols, zero env-var
 *     reads, zero model-family names, zero vendor-specific assumptions).
 */

#ifndef KONT_EMMU_TDP_PACED_PIPELINE_H
#define KONT_EMMU_TDP_PACED_PIPELINE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_TDP_QOS_EFFICIENCY_BG    0u
#define KONT_TDP_QOS_UTILITY_PACED    1u
#define KONT_TDP_QOS_INTERACTIVE_P    2u

#define KONT_ASYNC_CB_MIN_SLOTS       2u
#define KONT_ASYNC_CB_MAX_SLOTS       8u

static inline int kont_is_pow2_u32(uint32_t v) {
    return (v != 0u && (v & (v - 1u)) == 0u) ? 1 : 0;
}

/* REQ-EMMU-60: Power-Proportional TDP QoS Tier Selector:
 *   - Selects the lowest-wattage CPU execution tier whose Stage-0 latency stays
 *     hidden inside `gpu_ffn_us`, preventing SoC TDP cross-coupling from
 *     downclocking the GPU while keeping performance cores free for desktop UI! */
static inline uint32_t kont_hetero_select_tdp_qos_tier(uint64_t cpu_e_core_us,
                                                       uint64_t gpu_ffn_us,
                                                       uint32_t reserve_p_cores_for_os) {
    if (gpu_ffn_us == 0ULL) return KONT_TDP_QOS_UTILITY_PACED;
    if (reserve_p_cores_for_os != 0u && cpu_e_core_us <= gpu_ffn_us) {
        return KONT_TDP_QOS_EFFICIENCY_BG;
    }
    if (cpu_e_core_us <= (gpu_ffn_us + (gpu_ffn_us >> 1u))) {
        return KONT_TDP_QOS_UTILITY_PACED;
    }
    return KONT_TDP_QOS_INTERACTIVE_P;
}

/* REQ-EMMU-60: SoC Package Power Envelope Safety Predicate (in milliwatts). */
static inline int kont_hetero_tdp_budget_ok(uint32_t cpu_mw,
                                            uint32_t gpu_mw,
                                            uint32_t soc_tdp_mw,
                                            uint32_t p_cores_reserved_for_os) {
    if (soc_tdp_mw == 0u || p_cores_reserved_for_os == 0u) return 0;
    if (cpu_mw > soc_tdp_mw || gpu_mw > (soc_tdp_mw - cpu_mw)) return 0;
    return 1;
}

/* REQ-EMMU-60: Live Available-RAM Admission Guard (Multi-Session Desktop Protection):
 *   - Static `total_ram - os_reserve` is NOT enough when other apps/sessions are
 *     already consuming RAM! Fail-closed unless `model_bytes + min_live_headroom <= live_avail_bytes`
 *     AND `os_pressure_level < CRITICAL (2)`. */
static inline int kont_residency_live_avail_admit_ok(uint64_t model_bytes,
                                                     uint64_t live_avail_bytes,
                                                     uint64_t min_live_headroom_bytes,
                                                     uint32_t os_pressure_level) {
    if (os_pressure_level >= 2u) return 0;
    if (model_bytes == 0ULL || min_live_headroom_bytes == 0ULL) return 0;
    if (min_live_headroom_bytes >= live_avail_bytes) return 0;
    return (model_bytes <= (live_avail_bytes - min_live_headroom_bytes)) ? 1 : 0;
}

/* REQ-EMMU-61: Zero-Bubble Open N-Slot Async Command-Buffer Pipeline Contract:
 *   - Guarantees that encoding & committing `submit_epoch` while `await_epoch`
 *     is still executing on GPU targets a strictly disjoint transient scratch bank
 *     and never overruns the open N-slot ring (`2 <= n_slots <= 8`). */
static inline uint32_t kont_async_cb_pipeline_slot(uint64_t epoch, uint32_t n_slots) {
    if (n_slots < KONT_ASYNC_CB_MIN_SLOTS || n_slots > KONT_ASYNC_CB_MAX_SLOTS ||
        !kont_is_pow2_u32(n_slots)) return 0u;
    return (uint32_t)(epoch & (uint64_t)(n_slots - 1u));
}

static inline int kont_async_cb_overlap_safe(uint64_t submit_epoch,
                                             uint64_t await_epoch,
                                             uint32_t n_slots) {
    if (n_slots < KONT_ASYNC_CB_MIN_SLOTS || n_slots > KONT_ASYNC_CB_MAX_SLOTS ||
        !kont_is_pow2_u32(n_slots)) return 0;
    if (submit_epoch < await_epoch) return 0;
    if ((submit_epoch - await_epoch) >= (uint64_t)n_slots) return 0;
    if (submit_epoch > await_epoch) {
        if (kont_async_cb_pipeline_slot(submit_epoch, n_slots) ==
            kont_async_cb_pipeline_slot(await_epoch, n_slots)) return 0;
    }
    return 1;
}

/* REQ-EMMU-61: Semantic Parameterized Kernel-Family Descriptor Validator:
 *   - Validates profile-driven `(tile_m, tile_n, tile_k, sram_bytes, sram_cap, max_batch)`
 *     without embedding hardcoded numeric dimensions in symbol or file names. */
static inline int kont_semantic_kernel_family_ok(uint32_t tile_m,
                                                 uint32_t tile_n,
                                                 uint32_t tile_k,
                                                 uint32_t sram_bytes,
                                                 uint32_t sram_cap_bytes,
                                                 uint32_t max_batch) {
    if (!kont_is_pow2_u32(tile_m) || tile_m < 4u || tile_m > 512u) return 0;
    if (!kont_is_pow2_u32(tile_n) || tile_n < 4u || tile_n > 256u) return 0;
    if (!kont_is_pow2_u32(tile_k) || tile_k < 4u || tile_k > 256u) return 0;
    if (sram_cap_bytes == 0u || sram_bytes > sram_cap_bytes) return 0;
    if (max_batch < tile_m || max_batch > 4096u) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_TDP_PACED_PIPELINE_H */
