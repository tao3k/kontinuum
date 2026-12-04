/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XVIII-2 (ADR-0070): Predictive 3-Tier Speculative Router-Lookahead
 * MoE Strata Cache & Expert-Centric Route Coalescing (`csrc/core/moe_strata_cache.h`).
 *
 * Formally grounded by:
 *   - Lean 4: `dev/proofs/lean/MoeStrataLookaheadSafety.lean` (6 theorems, 0 sorry)
 *   - Quint Apalache: `dev/proofs/quint/moe-strata-lookahead/moe_strata_lookahead.qnt`
 *
 * Key invariants enforced by C11 `<stdatomic.h>` (exact bit-isomorphic mirror of
 * Gerbil SRFI-230 `:std/sync/atomic` packed residency word):
 *   - Word layout (`uint32_t`): `tier:2 (0=Cold, 1=Warm, 2=Hot) | pins:14 | epoch:16`
 *   - `hot_bytes <= hot_cap_bytes` and `warm_bytes <= warm_cap_bytes` always.
 *   - Use-after-evict impossibility: `pins > 0` experts are strictly un-evictable.
 *   - Zero `getenv()`, 100% portable POSIX C11 (`F_RDADVISE` on Darwin, `MADV_WILLNEED`
 *     on POSIX), zero Metal/CUDA dependencies.
 */

#ifndef KONTINUUM_MOE_STRATA_CACHE_H
#define KONTINUUM_MOE_STRATA_CACHE_H

#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    KONT_STRATA_COLD_NVME = 0u,
    KONT_STRATA_WARM_RAM  = 1u,
    KONT_STRATA_HOT_VRAM  = 2u
} kont_strata_tier_t;

/* Packed 32-bit SRFI-230 / C11 atomic residency word (Lean Theorem 6 bijection):
 *   bits [0..1]   : tier  (0..2)
 *   bits [2..15]  : pins  (0..16383)
 *   bits [16..31] : epoch (0..65535) */
static inline uint32_t kont_strata_pack(uint32_t tier, uint32_t pins, uint32_t epoch) {
    return (tier & 3u) | ((pins & 0x3FFFu) << 2u) | ((epoch & 0xFFFFu) << 16u);
}
static inline uint32_t kont_strata_tier(uint32_t w)  { return w & 3u; }
static inline uint32_t kont_strata_pins(uint32_t w)  { return (w >> 2u) & 0x3FFFu; }
static inline uint32_t kont_strata_epoch(uint32_t w) { return (w >> 16u) & 0xFFFFu; }

typedef struct {
    uint64_t lookahead_pins;
    uint64_t lookahead_cold_prefetched;
    uint64_t lookahead_hits;
    uint64_t reactive_cold_stalls;
    uint64_t evictions_hot_to_warm;
    uint64_t evictions_to_cold;
    uint64_t cas_retries;
    uint64_t coalesced_waves;
    uint64_t coalesced_token_expert_pairs;
    uint64_t coalesced_unique_experts;
    uint32_t hot_count;
    uint32_t warm_count;
    uint32_t pinned_hot;
    uint64_t hot_bytes;
    uint64_t warm_bytes;
} kont_moe_strata_stats_t;

typedef struct kont_moe_strata_cache {
    uint32_t         n_layers;
    uint32_t         n_experts;
    uint64_t         expert_bytes;
    uint64_t         hot_cap_bytes;
    uint64_t         warm_cap_bytes;
    uint32_t         hot_cap_slots;
    uint32_t         warm_cap_slots;
    _Atomic uint32_t *entries;     /* [n_layers * n_experts] packed atomic residency words */
    _Atomic uint32_t hot_count;
    _Atomic uint32_t warm_count;
    _Atomic uint32_t pinned_hot;
    _Atomic uint32_t epoch_clock;
    _Atomic uint64_t lookahead_pins;
    _Atomic uint64_t lookahead_cold_prefetched;
    _Atomic uint64_t lookahead_hits;
    _Atomic uint64_t reactive_cold_stalls;
    _Atomic uint64_t evictions_hot_to_warm;
    _Atomic uint64_t evictions_to_cold;
    _Atomic uint64_t cas_retries;
    _Atomic uint64_t coalesced_waves;
    _Atomic uint64_t coalesced_token_expert_pairs;
    _Atomic uint64_t coalesced_unique_experts;
} kont_moe_strata_cache_t;

kont_moe_strata_cache_t *kont_moe_strata_create(uint32_t n_layers, uint32_t n_experts,
                                                uint64_t expert_bytes,
                                                uint64_t hot_cap_bytes,
                                                uint64_t warm_cap_bytes);
void kont_moe_strata_destroy(kont_moe_strata_cache_t *c);

/* Speculative Router-Lookahead Admission:
 * Atomically promotes & pins `expert_ids[0..n_ids-1]` into HOT_VRAM (evicting strictly
 * `pins == 0` Hot entries to Warm/Cold to uphold `hot_bytes <= hot_cap_bytes`).
 * When `mmap_base != NULL` and `expert_offsets != NULL`, issues non-blocking OS
 * lookahead prefetch (`MADV_WILLNEED` / `F_RDADVISE`) for any Cold-NVMe promotion.
 * Returns number of experts successfully pinned into HOT_VRAM. */
uint32_t kont_moe_strata_pin_lookahead(kont_moe_strata_cache_t *c,
                                       uint32_t layer,
                                       const uint32_t *expert_ids,
                                       uint32_t n_ids,
                                       int mmap_fd,
                                       void *mmap_base,
                                       const uint64_t *expert_offsets);

/* Lock-free GPU Wave Access Accounting:
 * Verifies residency for `active_experts[0..n_active-1]` with zero mutexes; counts
 * lookahead-served Hot hits vs remaining synchronous Cold-NVMe stalls. */
void kont_moe_strata_record_wave_access(kont_moe_strata_cache_t *c,
                                        uint32_t layer,
                                        const uint32_t *active_experts,
                                        uint32_t n_active,
                                        uint32_t *out_lookahead_hits,
                                        uint32_t *out_cold_stalls);

/* Wait-free CAS epoch unpin (fail-closed against pin underflow). */
void kont_moe_strata_unpin_lookahead(kont_moe_strata_cache_t *c,
                                     uint32_t layer,
                                     const uint32_t *expert_ids,
                                     uint32_t n_ids);

/* Deterministic Tier-2 Governor Reclamation:
 * Drops all strictly unpinned (`pins == 0`) Hot/Warm experts back to Cold-NVMe
 * (issuing `MADV_DONTNEED` if `mmap_base != NULL`). NEVER touches `pins > 0` entries!
 * Returns number of reclaimed experts. */
uint32_t kont_moe_strata_reclaim_unpinned(kont_moe_strata_cache_t *c,
                                          void *mmap_base,
                                          const uint64_t *layer_expert_offsets);

/* Expert-Centric Route Coalescing (O(B*K + E), canonical ascending token_idx order):
 * Groups `(b, k) -> top_ids[b * top_k + k]` across `B` concurrent/speculative tokens
 * by `expert_id` so each unique active expert `U <= min(E, B * top_k)` streams ONCE
 * per wave (`io_amp = (B * top_k) / U`, preserving `0-ULP` reduction determinism). */
uint32_t kont_moe_strata_coalesce_routes(kont_moe_strata_cache_t *c,
                                         const uint32_t *top_ids,
                                         uint32_t B, uint32_t top_k, uint32_t n_experts,
                                         uint32_t *out_unique_experts,
                                         uint32_t *out_expert_offsets,
                                         uint32_t *out_sorted_tok,
                                         uint32_t *out_sorted_k);

void kont_moe_strata_get_stats(const kont_moe_strata_cache_t *c,
                               kont_moe_strata_stats_t *out);

/* Live model-attached MoE Strata Cache lifecycle & telemetry API (csrc/core/mla_moe.c). */
struct kont_model;
int32_t  kont_model_attach_moe_strata(struct kont_model *m, uint64_t expert_bytes,
                                      uint64_t hot_cap_bytes, uint64_t warm_cap_bytes);
uint32_t kont_model_moe_strata_pin_lookahead(struct kont_model *m, uint32_t layer,
                                             const uint32_t *expert_ids, uint32_t n_ids);
void     kont_model_moe_strata_unpin_lookahead(struct kont_model *m, uint32_t layer,
                                               const uint32_t *expert_ids, uint32_t n_ids);
uint32_t kont_model_moe_strata_reclaim(struct kont_model *m);
int32_t  kont_model_moe_strata_get_stats(const struct kont_model *m, kont_moe_strata_stats_t *out);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_MOE_STRATA_CACHE_H */
