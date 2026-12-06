/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for:
 *   - REQ-EMMU-26: OS-Page-Aligned QSBR Ephemeral Re-Expansion Arena
 *                  (Single-MTLBuffer NoCopy Cache, Zero Per-Token Malloc)
 *   - REQ-EMMU-27: Lock-Free Speculative Wave Coalescer & Prefetch Deduplicator
 *
 * Pure Plane-3 Native Actuator:
 *   - Zero Scheme callbacks, zero hardcoded model names, zero closed
 *     cardinality locks, zero env-var overrides.
 *   - Directly `#include`d by CBMC (`dev/proofs/cbmc/epistemic-mmu-ephemeral-wave-mesh-c11`).
 */

#ifndef KONTINUUM_EMMU_EPHEMERAL_ARENA_H
#define KONTINUUM_EMMU_EPHEMERAL_ARENA_H

#include "kont_emmu_gguf_kexb.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint64_t os_page_bytes;
    uint64_t slot_stride_bytes;
    uint64_t total_arena_bytes;
    uint32_t cap_slots;
    uint32_t occupied_slots;
    uint32_t pinned_slots;
    uint64_t cache_hits;
    uint64_t cache_misses;
    uint64_t qsbr_skips;
    uint64_t reexpanded_bytes;
    uint64_t saved_reexpand_bytes;
    uint64_t coalesced_waves;
    uint64_t coalesced_pairs_total;
    uint64_t coalesced_unique_total;
    uint64_t dedup_prefetches_issued;
} kont_emmu_ephemeral_stats_t;

typedef struct kont_emmu_ephemeral_arena kont_emmu_ephemeral_arena_t;

/* --- Single-Source Inline Contract Predicates (Verified by CBMC & Runtime) --- */

static inline int kont_emmu_ephemeral_victim_reusable(uint32_t pins,
                                                      uint64_t cpu_safe_epoch,
                                                      uint64_t gpu_fence_epoch,
                                                      uint64_t min_parked_epoch,
                                                      uint64_t retire_epoch) {
#ifdef MUTANT_ARENA_EVICT_PINNED
    (void)pins;
    pins = 0u;
#endif
#ifdef MUTANT_ARENA_CPU_RACE
    (void)cpu_safe_epoch;
    cpu_safe_epoch = retire_epoch + 1u;
#endif
#ifdef MUTANT_ARENA_GPU_RACE
    (void)gpu_fence_epoch;
    gpu_fence_epoch = retire_epoch + 1u;
#endif
#ifdef MUTANT_ARENA_PARKED_RACE
    (void)min_parked_epoch;
    min_parked_epoch = retire_epoch + 1u;
#endif
    if (pins != 0u) return 0;
    if (cpu_safe_epoch <= retire_epoch) return 0;
    if (gpu_fence_epoch <= retire_epoch) return 0;
    if (min_parked_epoch <= retire_epoch) return 0;
    return 1;
}

static inline int kont_emmu_ephemeral_slot_offset(uint32_t slot_idx,
                                                  uint32_t cap_slots,
                                                  uint64_t slot_stride,
                                                  uint64_t os_page_bytes,
                                                  uint64_t total_bytes,
                                                  uint64_t *out_off) {
    if (out_off) *out_off = 0u;
    if (cap_slots == 0u || slot_stride == 0u || os_page_bytes == 0u) return 0;
#ifdef MUTANT_ARENA_UNALIGNED_STRIDE
    (void)os_page_bytes;
#else
    if ((slot_stride % os_page_bytes) != 0u) return 0;
#endif
#ifdef MUTANT_ARENA_OOB_SLOT
    (void)cap_slots;
#else
    if (slot_idx >= cap_slots) return 0;
#endif
    uint64_t off = (uint64_t)slot_idx * slot_stride;
    if (off > total_bytes || slot_stride > total_bytes - off) return 0;
    if (out_off) *out_off = off;
    return 1;
}

/* Lock-free O(B*K) bitset wave coalescer: deduplicates routed `(token, expert_id)`
 * pairs into strictly ascending canonical unique expert IDs (`0-ULP batch invariance`). */
static inline int kont_emmu_wave_coalesce_dedup(const uint32_t *routed_ids,
                                                uint32_t n_pairs,
                                                uint32_t max_experts,
                                                uint32_t *out_unique_ids,
                                                uint32_t *out_counts,
                                                uint32_t *out_unique_n) {
    if (out_unique_n) *out_unique_n = 0u;
    if (!routed_ids || !out_unique_ids || !out_unique_n ||
        n_pairs == 0u || max_experts == 0u || max_experts > 512u) {
        return -1;
    }
    uint64_t bits[8] = { 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u };
    uint32_t counts_local[512];
    for (uint32_t i = 0u; i < max_experts; i++) counts_local[i] = 0u;

    for (uint32_t i = 0u; i < n_pairs; i++) {
        uint32_t e = routed_ids[i];
        if (e >= max_experts) return -1;
        bits[e >> 6u] |= (UINT64_C(1) << (e & 63u));
        counts_local[e]++;
    }

    uint32_t u = 0u;
#ifdef MUTANT_WAVE_UNSORTED_ORDER
    for (uint32_t e = max_experts; e > 0u; e--) {
        uint32_t idx = e - 1u;
        if ((bits[idx >> 6u] & (UINT64_C(1) << (idx & 63u))) != 0u) {
            out_unique_ids[u] = idx;
            if (out_counts) out_counts[u] = counts_local[idx];
            u++;
        }
    }
#else
    for (uint32_t e = 0u; e < max_experts; e++) {
        if ((bits[e >> 6u] & (UINT64_C(1) << (e & 63u))) != 0u) {
            out_unique_ids[u] = e;
            if (out_counts) out_counts[u] = counts_local[e];
            u++;
#ifdef MUTANT_WAVE_DUP_EXPERT
            if (u < n_pairs) {
                out_unique_ids[u] = e;
                if (out_counts) out_counts[u] = counts_local[e];
                u++;
            }
#endif
        }
    }
#endif
    *out_unique_n = u;
    return 0;
}

/* --- Plane-3 Ephemeral Arena Lifecycle & Zero-Copy Acquisition API --- */

int kont_emmu_ephemeral_create(const kont_residency_cmd_t *cmd,
                               uint32_t cap_slots,
                               uint64_t raw_slot_bytes,
                               kont_emmu_ephemeral_arena_t **out_arena);

void kont_emmu_ephemeral_destroy(kont_emmu_ephemeral_arena_t *arena);

/* Expose contiguous OS-page-aligned base & total size for single-MTLBuffer NoCopy bind! */
int kont_emmu_ephemeral_backing(const kont_emmu_ephemeral_arena_t *arena,
                                void **out_base,
                                uint64_t *out_total_bytes);

/* Acquire an expert Q4_0 view:
 *   - Native KEXB1 slot: returns zero-copy KEXB1 mmap view directly (`out_slot_idx = -1`).
 *   - Compact Q2_0_EMMU slot: serves from Ephemeral Arena on hit (~8 ns, 0 NEON!),
 *     or re-expands via NEON into an unpinned QSBR-retired victim slot on miss. */
int kont_emmu_ephemeral_acquire_q4(kont_emmu_ephemeral_arena_t *arena,
                                   const kont_emmu_bundle_t *bundle,
                                   uint32_t layer_id,
                                   uint32_t expert_id,
                                   uint32_t verify_crc,
                                   uint64_t cpu_safe_epoch,
                                   uint64_t gpu_fence_epoch,
                                   uint64_t min_parked_epoch,
                                   kont_emmu_bundle_view_t *out_view,
                                   int32_t *out_slot_idx,
                                   uint64_t *out_arena_byte_off,
                                   uint32_t *out_was_hit);

int kont_emmu_ephemeral_release(kont_emmu_ephemeral_arena_t *arena,
                                int32_t slot_idx,
                                uint64_t retire_epoch);

/* Coalesce B*K speculative pairs into canonical ascending unique experts & enqueue
 * at most ONE async E-Core KEXB1 lookahead burst per unique expert on `next_layer`. */
int kont_emmu_wave_coalesce_and_prefetch(kont_emmu_ephemeral_arena_t *arena,
                                         kont_emmu_bundle_t *bundle,
                                         uint32_t next_layer,
                                         const uint32_t *routed_ids,
                                         uint32_t n_pairs,
                                         uint32_t max_experts,
                                         uint32_t *out_unique_ids,
                                         uint32_t *out_counts,
                                         uint32_t *out_unique_n);

/* Surface heating-up compact experts back to Plane-2 POO promotion policy. */
uint32_t kont_emmu_ephemeral_promotion_candidates(const kont_emmu_ephemeral_arena_t *arena,
                                                  uint32_t min_hits,
                                                  uint32_t *out_layers,
                                                  uint32_t *out_experts,
                                                  uint32_t *out_hits,
                                                  uint32_t max_out);

int kont_emmu_ephemeral_get_stats(const kont_emmu_ephemeral_arena_t *arena,
                                  kont_emmu_ephemeral_stats_t *out_stats);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_EMMU_EPHEMERAL_ARENA_H */
