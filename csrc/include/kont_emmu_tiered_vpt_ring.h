/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Neutral C11 Mathematical Contract for Tiered Mixed-Precision VPT Strata
 * (Hot-Core Full Precision / Cold-Tail Compact Requantization) & Open N-Bank
 * Disjoint Async Overlapped Mega-Wave Pipeline (`REQ-EMMU-70..71`,
 * `csrc/include/kont_emmu_tiered_vpt_ring.h`).
 *
 * Strictly platform-agnostic & zero closed-cardinality naming: no backend
 * identifiers, no hardcoded tuning suffixes in public symbols.
 */

#ifndef KONT_EMMU_TIERED_VPT_RING_H
#define KONT_EMMU_TIERED_VPT_RING_H

#include <stdint.h>

#define KONT_TIERED_VPT_Q4K_BLK32_BYTES    18u /* 144 B / 8 sub-blocks = 18 B / 32 weights */
#define KONT_TIERED_VPT_Q2_BLK32_BYTES     10u /* 2 B scale + 8 B 2-bit codes / 32 weights */
#define KONT_MEGAWAVE_RING_MIN_BANKS       2u
#define KONT_MEGAWAVE_RING_MAX_BANKS       4u

typedef struct {
    uint32_t n_experts;
    uint32_t n_hot_experts;
    uint32_t min_hot_floor;
    uint32_t hot_blk32_bytes;
    uint32_t cold_blk32_bytes;
    uint32_t audit_exact;
} kont_tiered_precision_plan_t;

/* REQ-EMMU-70: Tiered Mixed-Precision Stratum Plan Contract:
 *   - Hot core experts retain full precision (`hot_blk32_bytes >= cold_blk32_bytes`).
 *   - Audit-exact mode (`audit_exact != 0`) strictly forbids cold-tail demotion
 *     (`cold_blk32_bytes == hot_blk32_bytes`).
 *   - Hot core count stays within `[min_hot_floor .. n_experts]`. */
static inline int kont_tiered_precision_plan_ok(const kont_tiered_precision_plan_t *p) {
    if (!p) return 0;
    if (p->n_experts == 0u || p->n_experts > 512u) return 0;
    if (p->min_hot_floor > p->n_experts) return 0;
    if (p->n_hot_experts < p->min_hot_floor || p->n_hot_experts > p->n_experts) return 0;
    if (p->hot_blk32_bytes == 0u || p->cold_blk32_bytes == 0u) return 0;
    if (p->cold_blk32_bytes > p->hot_blk32_bytes) return 0;
    if (p->audit_exact != 0u && p->cold_blk32_bytes != p->hot_blk32_bytes) return 0;
    return 1;
}

/* REQ-EMMU-70: Hot-Expert & Audit-Exact Precision Immunity Selector:
 *   - Any SLC-pinned hot expert OR any expert under audit-exact mode MUST retain
 *     `hot_dtype`; only non-hot cold tail experts may use `cold_dtype`. */
static inline uint32_t kont_tiered_precision_dtype_for_expert(uint32_t is_slc_hot,
                                                              uint32_t audit_exact,
                                                              uint32_t hot_dtype,
                                                              uint32_t cold_dtype) {
    if (is_slc_hot != 0u || audit_exact != 0u) return hot_dtype;
    return cold_dtype;
}

/* REQ-EMMU-70: Exact Symmetric 2-Bit Lloyd-Max Quantization Level (`{-3, -1, +1, +3}`):
 *   - Input `scaled_x_q8` is `round((w / d) * 256)` in signed 32-bit fixed point.
 *   - Maps `<-512 -> 0 (-3)`, `[-512..0) -> 1 (-1)`, `[0..512) -> 2 (+1)`, `>=512 -> 3 (+3)`.
 *   - Monotone non-decreasing and bounded in `{0, 1, 2, 3}`. */
static inline uint32_t kont_q2_emmu_quantize_level_q8(int32_t scaled_x_q8) {
    if (scaled_x_q8 < -512) return 0u;
    if (scaled_x_q8 <    0) return 1u;
    if (scaled_x_q8 <  512) return 2u;
    return 3u;
}

/* Exact total block32-bytes per layer across all experts (bounded 32-bit, overflow-free). */
static inline uint32_t kont_tiered_precision_layer_blk32_bytes(const kont_tiered_precision_plan_t *p) {
    if (!kont_tiered_precision_plan_ok(p)) return 0u;
    uint32_t n_cold = p->n_experts - p->n_hot_experts;
    return p->n_hot_experts * p->hot_blk32_bytes + n_cold * p->cold_blk32_bytes;
}

/* REQ-EMMU-71: Open N-Bank Disjoint Async Ring Slot Selector (`2 <= n_banks <= 4`). */
static inline uint32_t kont_megawave_ring_slot(uint64_t wave_epoch, uint32_t n_banks) {
    uint32_t nb = (n_banks < KONT_MEGAWAVE_RING_MIN_BANKS)
                  ? KONT_MEGAWAVE_RING_MIN_BANKS
                  : ((n_banks > KONT_MEGAWAVE_RING_MAX_BANKS) ? KONT_MEGAWAVE_RING_MAX_BANKS : n_banks);
    return (uint32_t)(wave_epoch % (uint64_t)nb);
}

/* REQ-EMMU-71: Strict Disjointness Predicate for Open N-Bank Overlapped Dispatch:
 *   - When `1 <= dist < n_banks`, `(epoch % n_banks) != ((epoch + dist) % n_banks)`. */
static inline int kont_megawave_ring_slots_disjoint(uint64_t epoch_a,
                                                    uint64_t epoch_b,
                                                    uint32_t n_banks) {
    if (n_banks < KONT_MEGAWAVE_RING_MIN_BANKS || n_banks > KONT_MEGAWAVE_RING_MAX_BANKS) return 0;
    return (kont_megawave_ring_slot(epoch_a, n_banks) !=
            kont_megawave_ring_slot(epoch_b, n_banks)) ? 1 : 0;
}

/* REQ-EMMU-71: Live-RAM & OS-Pressure Admission Gate for Open N-Bank Ring:
 *   - Under high OS pressure (`os_pressure_level >= 2`), strictly forbids overlapped
 *     in-flight waves (`max_in_flight == 1`, synchronous single-bank degradation).
 *   - Enforces total ring scratch `n_banks * per_bank_ws_mib <= live_avail_mib - min_headroom_mib`. */
static inline int kont_megawave_ring_admit_ok(uint32_t n_banks,
                                              uint32_t in_flight,
                                              uint32_t per_bank_ws_mib,
                                              uint32_t live_avail_mib,
                                              uint32_t min_headroom_mib,
                                              uint32_t os_pressure_level) {
    if (n_banks < KONT_MEGAWAVE_RING_MIN_BANKS || n_banks > KONT_MEGAWAVE_RING_MAX_BANKS) return 0;
    if (in_flight >= n_banks) return 0;
    if (os_pressure_level >= 2u && in_flight > 0u) return 0;
    if (per_bank_ws_mib == 0u || per_bank_ws_mib > 1024u) return 0;
    uint32_t total_ring_mib = n_banks * per_bank_ws_mib;
    if (live_avail_mib < min_headroom_mib) return 0;
    if (total_ring_mib > (live_avail_mib - min_headroom_mib)) return 0;
    return 1;
}

#endif /* KONT_EMMU_TIERED_VPT_RING_H */
