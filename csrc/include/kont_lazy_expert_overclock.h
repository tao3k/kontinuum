/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0074: 5 GiB Resident Baseline Floor, Unified-Memory Headroom Overclocking
 * & C4-Linearized 6-State Lazy Expert Loader / Dynamic Exporter
 * (`csrc/core/lazy_expert_overclock.h`).
 *
 * Formally grounded by:
 *   - Quint:  `dev/proofs/quint/c4-lazy-expert-overclock/` (6/6 mutants)
 *   - Lean 4: `dev/proofs/lean/C4LazyExpertOverclockSafety.lean` (7/7 theorems)
 *   - CBMC:   `dev/proofs/cbmc/c4-lazy-expert-overclock-c11/harness.c` (5/5 mutants)
 *
 * Zero `getenv()`, zero model-specific names, 100% portable C11 `<stdatomic.h>`.
 */

#ifndef KONTINUUM_LAZY_EXPERT_OVERCLOCK_H
#define KONTINUUM_LAZY_EXPERT_OVERCLOCK_H

#include <stddef.h>
#include <stdint.h>

#ifdef CBMC
#define KONT_ATOMIC(T) T
#define KONT_ATOMIC_INIT(p, v)        (*(p) = (v))
#define KONT_ATOMIC_LOAD(p, mo)       (*(p))
#define KONT_ATOMIC_STORE(p, v, mo)   (*(p) = (v))
#define KONT_ATOMIC_FETCH_ADD(p, v, mo) ({ __CPROVER_atomic_begin(); __typeof__(*(p)) _old = *(p); *(p) = _old + (v); __CPROVER_atomic_end(); _old; })
#define KONT_ATOMIC_FETCH_SUB(p, v, mo) ({ __CPROVER_atomic_begin(); __typeof__(*(p)) _old = *(p); *(p) = _old - (v); __CPROVER_atomic_end(); _old; })
#define KONT_ATOMIC_CAS_STRONG(p, ep, des, ms, mf) ({ __CPROVER_atomic_begin(); int _ok = (*(p) == *(ep)); if (_ok) { *(p) = (des); } else { *(ep) = *(p); } __CPROVER_atomic_end(); _ok; })
#define KONT_ATOMIC_CAS_WEAK(p, ep, des, ms, mf) KONT_ATOMIC_CAS_STRONG((p), (ep), (des), (ms), (mf))
#else
#include <stdatomic.h>
#define KONT_ATOMIC(T) _Atomic T
#define KONT_ATOMIC_INIT(p, v)        atomic_init((p), (v))
#define KONT_ATOMIC_LOAD(p, mo)       atomic_load_explicit((p), (mo))
#define KONT_ATOMIC_STORE(p, v, mo)   atomic_store_explicit((p), (v), (mo))
#define KONT_ATOMIC_FETCH_ADD(p, v, mo) atomic_fetch_add_explicit((p), (v), (mo))
#define KONT_ATOMIC_FETCH_SUB(p, v, mo) atomic_fetch_sub_explicit((p), (v), (mo))
#define KONT_ATOMIC_CAS_STRONG(p, ep, des, ms, mf) atomic_compare_exchange_strong_explicit((p), (ep), (des), (ms), (mf))
#define KONT_ATOMIC_CAS_WEAK(p, ep, des, ms, mf)   atomic_compare_exchange_weak_explicit((p), (ep), (des), (ms), (mf))
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    KONT_LAZY_COLD_MMAP     = 0u,
    KONT_LAZY_PREFETCHING   = 1u,
    KONT_LAZY_HOT_RESIDENT  = 2u,
    KONT_LAZY_PINNED_ACTIVE = 3u,
    KONT_LAZY_DRAINING      = 4u,
    KONT_LAZY_EXPORTED_WARM = 5u
} kont_lazy_state_t;

/* Overclock headroom consumer lanes ordered from strongest retention (0)
 * to earliest C4 shedding / teardown (`active_oc_lanes - 1`).
 * Lanes 0..3 are default presets; lanes 4..(KONT_OC_MAX_LANES - 1) are open
 * dynamically-bound physical lanes (e.g. `kv-paged`, `federated-slab`, `ssm-ring`). */
typedef enum {
    KONT_OC_AMX_PRETRANS  = 0u,
    KONT_OC_SPEC_TREE     = 1u,
    KONT_OC_COW_PREFIX    = 2u,
    KONT_OC_LOOKAHEAD     = 3u,
    KONT_OC_DEFAULT_LANES = 4u,
    KONT_OC_MAX_LANES     = 16u,
    KONT_OC_LANE_COUNT    = 16u
} kont_oc_lane_t;

/* Packed 64-bit C11 atomic slot word (`state:3 | pins:13 | c4_rank:8 | epoch:40`):
 *   - `c4_rank == 0` denotes an immutable `AnchorFloor` (`suffix: #t`) entry: NEVER evicted.
 *   - `c4_rank in 1..255`: strictly higher rank is unloaded/exported FIRST (C4 child > parent).
 *   - 40-bit epoch supports > 1.09e12 waves without 16-bit ABA wrap. */
#define KONT_LAZY_STATE_MASK       0x7ULL
#define KONT_LAZY_PINS_SHIFT       3u
#define KONT_LAZY_PINS_MASK        0x1FFFULL
#define KONT_LAZY_MAX_PINS         8190u
#define KONT_LAZY_RANK_SHIFT       16u
#define KONT_LAZY_RANK_MASK        0xFFULL
#define KONT_LAZY_EPOCH_SHIFT      24u
#define KONT_LAZY_EPOCH_MASK       0xFFFFFFFFFFULL
#define KONT_LAZY_NO_PARKED_EPOCH  UINT64_MAX

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L && !defined(__cplusplus)
_Static_assert(KONT_LAZY_EPOCH_MASK < KONT_LAZY_NO_PARKED_EPOCH,
               "40-bit lazy epoch must sit strictly below UINT64_MAX sentinel");
#endif

static inline uint64_t kont_lazy_pack(uint32_t state, uint32_t pins,
                                      uint32_t c4_rank, uint64_t epoch) {
    return ((uint64_t)(state & 7u)) |
           (((uint64_t)(pins & 0x1FFFu)) << KONT_LAZY_PINS_SHIFT) |
           (((uint64_t)(c4_rank & 0xFFu)) << KONT_LAZY_RANK_SHIFT) |
           ((epoch & KONT_LAZY_EPOCH_MASK) << KONT_LAZY_EPOCH_SHIFT);
}

static inline uint32_t kont_lazy_state(uint64_t w) {
    return (uint32_t)(w & KONT_LAZY_STATE_MASK);
}
static inline uint32_t kont_lazy_pins(uint64_t w) {
    return (uint32_t)((w >> KONT_LAZY_PINS_SHIFT) & KONT_LAZY_PINS_MASK);
}
static inline uint32_t kont_lazy_c4_rank(uint64_t w) {
    return (uint32_t)((w >> KONT_LAZY_RANK_SHIFT) & KONT_LAZY_RANK_MASK);
}
static inline uint64_t kont_lazy_epoch(uint64_t w) {
    return (w >> KONT_LAZY_EPOCH_SHIFT) & KONT_LAZY_EPOCH_MASK;
}

/* Strict `>` tri-domain QSBR reclaim guard before `MADV_DONTNEED` / warm export. */
static inline int32_t kont_lazy_qsbr_reclaimable(uint64_t retire_epoch,
                                                 uint64_t cpu_safe_epoch,
                                                 uint64_t gpu_fence_epoch,
                                                 uint64_t min_parked_epoch) {
#ifdef MUTANT_QSBR_OFF_BY_ONE
    return (cpu_safe_epoch >= retire_epoch &&
            gpu_fence_epoch >= retire_epoch &&
            min_parked_epoch >= retire_epoch) ? 1 : 0;
#else
    return (cpu_safe_epoch > retire_epoch &&
            gpu_fence_epoch > retire_epoch &&
            min_parked_epoch > retire_epoch) ? 1 : 0;
#endif
}

/* Hysteresis anti-thrashing cooldown predicate. */
static inline int32_t kont_lazy_hysteresis_cooled(uint64_t cur_epoch,
                                                  uint64_t admit_epoch,
                                                  uint64_t cooldown_epochs,
                                                  int32_t emergency_crit) {
#ifdef MUTANT_BYPASS_HYSTERESIS
    (void)cur_epoch; (void)admit_epoch; (void)cooldown_epochs; (void)emergency_crit;
    return 1;
#else
    if (emergency_crit != 0) return 1;
    if (cur_epoch < admit_epoch) return 0;
    return ((cur_epoch - admit_epoch) >= cooldown_epochs) ? 1 : 0;
#endif
}

typedef struct {
    uint64_t usable_bytes;
    uint64_t floor_bytes;
    uint64_t headroom_cap_bytes;
    uint64_t hot_expert_bytes;
    uint64_t overclock_total_bytes;
    uint32_t active_oc_lanes;
    uint64_t oc_lane_bytes[KONT_OC_MAX_LANES];
    uint64_t free_headroom_bytes;
    uint32_t hot_slots;
    uint32_t pinned_slots;
    uint32_t draining_slots;
    uint32_t exported_warm_slots;
    uint64_t epoch_clock;
    uint64_t lazy_loads;
    uint64_t warm_rehydrates;
    uint64_t dynamic_unloads;
    uint64_t exports_to_warm;
    uint64_t hysteresis_skips;
    uint64_t qsbr_deferred;
    uint64_t oc_shed_events;
    uint64_t oc_shed_bytes;
    uint64_t advised_dontneed_bytes;
    uint64_t reclaimable_mmap_bytes;
    uint64_t gpu_fence_epoch;
    uint64_t gpu_zero_copy_moe_bytes;
    uint64_t gpu_copied_moe_bytes;
    uint64_t gpu_wave_retires;
    uint32_t hot_pool_slots;
    uint32_t hot_pool_cap_slots;
    uint64_t hot_pool_bytes;
    uint64_t hot_pool_promotions;
    uint64_t hot_pool_evictions;
    uint64_t hot_pool_dispatch_hits;
    uint64_t bundle_zero_copy_hits;
    uint64_t bundle_async_lookahead_issued;
    uint64_t bundle_exact_reclaims;
    uint64_t bundle_saved_heap_bytes;
} kont_lazy_overclock_stats_t;

typedef struct kont_lazy_overclock {
    uint32_t          n_layers;
    uint32_t          n_experts;
    uint64_t          expert_bytes;
    uint64_t          usable_bytes;
    uint64_t          floor_bytes;
    uint64_t          headroom_cap_bytes;
    KONT_ATOMIC(uint64_t) cooldown_epochs;
    KONT_ATOMIC(uint64_t) *entries;         /* [n_layers * n_experts] packed atomic residency words */
    KONT_ATOMIC(uint64_t) *hit_counts;      /* [n_layers * n_experts] live CPU+GPU routing hit histogram */
    uint8_t               *hot_pool_flags;  /* [n_layers * n_experts] 1 iff resident in Tier-1 AMX hot pool */
    KONT_ATOMIC(uint64_t)  hot_expert_bytes;
    KONT_ATOMIC(uint32_t)  active_oc_lanes;
    KONT_ATOMIC(uint64_t)  oc_lane_bytes[KONT_OC_MAX_LANES];
    KONT_ATOMIC(uint32_t)  hot_slots;
    KONT_ATOMIC(uint32_t)  pinned_slots;
    KONT_ATOMIC(uint32_t)  draining_slots;
    KONT_ATOMIC(uint32_t)  exported_warm_slots;
    KONT_ATOMIC(uint64_t)  epoch_clock;
    KONT_ATOMIC(uint64_t)  lazy_loads;
    KONT_ATOMIC(uint64_t)  warm_rehydrates;
    KONT_ATOMIC(uint64_t)  dynamic_unloads;
    KONT_ATOMIC(uint64_t)  exports_to_warm;
    KONT_ATOMIC(uint64_t)  hysteresis_skips;
    KONT_ATOMIC(uint64_t)  qsbr_deferred;
    KONT_ATOMIC(uint64_t)  oc_shed_events;
    KONT_ATOMIC(uint64_t)  oc_shed_bytes;
    KONT_ATOMIC(uint64_t)  advised_dontneed_bytes;
    KONT_ATOMIC(uint64_t)  reclaimable_mmap_bytes;
    KONT_ATOMIC(uint64_t)  peak_mincore_bytes;
    KONT_ATOMIC(uint64_t)  gpu_fence_epoch;
    KONT_ATOMIC(uint64_t)  gpu_zero_copy_moe_bytes;
    KONT_ATOMIC(uint64_t)  gpu_copied_moe_bytes;
    KONT_ATOMIC(uint64_t)  gpu_wave_retires;
    KONT_ATOMIC(uint32_t)  hot_pool_slots;
    KONT_ATOMIC(uint64_t)  hot_pool_bytes;
    KONT_ATOMIC(uint64_t)  hot_pool_promotions;
    KONT_ATOMIC(uint64_t)  hot_pool_evictions;
    KONT_ATOMIC(uint64_t)  hot_pool_dispatch_hits;
    void                  *kexb_bundle;       /* Attached OS-page-aligned KEXB1 sidecar (`kont_emmu_bundle_t *`) */
    uint32_t               kexb_lookahead_depth;
    KONT_ATOMIC(uint64_t)  bundle_zero_copy_hits;
    KONT_ATOMIC(uint64_t)  bundle_async_lookahead_issued;
    KONT_ATOMIC(uint64_t)  bundle_exact_reclaims;
    KONT_ATOMIC(uint64_t)  bundle_saved_heap_bytes;
} kont_lazy_overclock_t;

kont_lazy_overclock_t *kont_lazy_overclock_create(uint32_t n_layers,
                                                  uint32_t n_experts,
                                                  uint64_t expert_bytes,
                                                  uint64_t usable_bytes,
                                                  uint64_t floor_bytes,
                                                  uint64_t cooldown_epochs);
void kont_lazy_overclock_destroy(kont_lazy_overclock_t *ctx);

/* Advance hardware GPU fence epoch monotonically (never regresses on out-of-order reports). */
uint64_t kont_lazy_record_gpu_fence(kont_lazy_overclock_t *ctx, uint64_t retired_epoch);

/* Cross-engine strictly monotonic hardware GPU wave fence (`max(prev + 1, retired_epoch)`). */
uint64_t kont_lazy_record_gpu_fence_wave(kont_lazy_overclock_t *ctx, uint64_t retired_epoch);

/* Phase 19 Tier-1 Overclock Hot-Expert Pool: hit recording & C4-ordered capacity sync. */
uint64_t kont_lazy_record_slot_hits(kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert, uint64_t delta);
uint64_t kont_lazy_slot_hits(const kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert);
uint32_t kont_lazy_slot_in_hot_pool(const kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert);
int32_t  kont_lazy_hot_pool_sync_step(kont_lazy_overclock_t *ctx,
                                      int32_t *action_out,
                                      uint32_t *layer_out,
                                      uint32_t *expert_out);
int32_t  kont_lazy_hot_pool_evict_slot(kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert);

/* Advance monotonic wave epoch clock and return the new 40-bit epoch. */
uint64_t kont_lazy_advance_epoch(kont_lazy_overclock_t *ctx);

/* Phase 24: Lock-free Slow-Cadence Self-Evolution live cooldown tuning (clamped >= 1). */
uint64_t kont_lazy_set_cooldown_epochs(kont_lazy_overclock_t *ctx, uint64_t new_cooldown);
uint64_t kont_lazy_get_cooldown_epochs(const kont_lazy_overclock_t *ctx);

/* Stamp C4 linearization precedence ranks (`0 = AnchorFloor`, `1..255` higher = unload first). */
int32_t kont_lazy_set_c4_rank(kont_lazy_overclock_t *ctx,
                              uint32_t layer, uint32_t expert,
                              uint32_t c4_rank);

/* Overclock headroom allocation (strictly preserves `floor + hot + oc <= usable`). */
int32_t kont_lazy_alloc_overclock(kont_lazy_overclock_t *ctx,
                                  uint32_t lane, uint64_t delta_bytes);

/* Shed overclock lanes in C4 teardown order (`LOOKAHEAD -> COW_PREFIX -> SPEC_TREE -> AMX_PRETRANS`).
 * Returns actual bytes reclaimed; NEVER breaches `floor_bytes`. */
uint64_t kont_lazy_shed_overclock(kont_lazy_overclock_t *ctx, uint64_t target_bytes);

/* Demand-driven lazy load (`COLD_MMAP` / `EXPORTED_WARM` -> `PREFETCHING` -> `HOT_RESIDENT`).
 * Automatically sheds overclock headroom if needed to stay within `usable_bytes`.
 * Returns 1 if resident on return, 0 if budget exhausted (fail-closed). */
int32_t kont_lazy_load_expert(kont_lazy_overclock_t *ctx,
                              uint32_t layer, uint32_t expert,
                              int mmap_fd, void *mmap_base, uint64_t byte_offset);

/* Pin/unpin active expert for lock-free GPU wave execution (`PINNED_ACTIVE`, UAF-immune). */
int32_t kont_lazy_pin_expert(kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert);
int32_t kont_lazy_unpin_expert(kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert);

/* Select the highest-C4-rank (`c4_rank > 0`) unpinned `HOT_RESIDENT` expert that has cooled
 * past `cooldown_epochs` (or any unpinned non-floor slot when `emergency_crit != 0`) and
 * transition it atomically to `DRAINING`. Returns 1 if a victim transitioned, 0 otherwise. */
int32_t kont_lazy_begin_drain_c4(kont_lazy_overclock_t *ctx,
                                 int32_t emergency_crit,
                                 uint32_t *out_layer,
                                 uint32_t *out_expert);

/* Complete dynamic unload or warm export of a `DRAINING` slot ONLY after strict tri-domain QSBR
 * (`cpu_safe > retire && gpu_fence > retire && min_parked > retire`). Issues `MADV_DONTNEED`
 * when purging to `COLD_MMAP` with `mmap_base != NULL`. Returns 1 on completion, 0 if deferred. */
int32_t kont_lazy_complete_drain_qsbr(kont_lazy_overclock_t *ctx,
                                      uint32_t layer, uint32_t expert,
                                      uint64_t cpu_safe_epoch,
                                      uint64_t gpu_fence_epoch,
                                      uint64_t min_parked_epoch,
                                      int32_t export_to_warm,
                                      void *mmap_base, uint64_t byte_offset);

uint64_t kont_lazy_slot_word(const kont_lazy_overclock_t *ctx,
                             uint32_t layer, uint32_t expert);

/* FFI-friendly packed drain helper: returns `((int64_t)layer << 32) | expert`, or `-1` if none. */
int64_t kont_lazy_begin_drain_c4_packed(kont_lazy_overclock_t *ctx, int32_t emergency_crit);

/* FFI-friendly scalar telemetry getter (field 0..20 from `kont_lazy_overclock_stats_t`). */
uint64_t kont_lazy_overclock_stat_field(const kont_lazy_overclock_t *ctx, uint32_t field_id);

/* Emergent physical floor report computed directly from a loaded model's real tensors
 * (ZERO hardcoded 5 GiB constant!). */
typedef struct {
    uint64_t embed_and_head_bytes;
    uint64_t per_layer_spine_bytes;
    uint64_t total_spine_bytes;
    uint64_t total_routed_expert_bytes;
    uint64_t per_expert_bytes;
    uint64_t active_scratch_bytes;
    uint64_t emergent_floor_bytes;
    uint32_t total_layers;
    uint32_t resident_spine_layers;
    uint32_t n_routed_experts;
    uint32_t mmap_backed;
} kont_physical_floor_report_t;

/* Pure overflow-checked emergent floor calculation (CBMC-verified). */
int32_t kont_lazy_compute_emergent_floor(uint64_t embed_and_head_bytes,
                                         uint64_t total_spine_bytes,
                                         uint64_t total_routed_expert_bytes,
                                         uint64_t active_scratch_bytes,
                                         uint32_t total_layers,
                                         uint32_t n_routed_experts,
                                         uint32_t rolling_window_layers,
                                         kont_physical_floor_report_t *out);

/* Overflow-checked physical mmap byte-range guard (`offset + len <= mmap_size`). */
static inline int32_t kont_lazy_mmap_range_ok(uint64_t offset, uint64_t len, uint64_t mmap_size) {
    if (len == 0ULL || offset > mmap_size) return 0;
    return (len <= mmap_size - offset) ? 1 : 0;
}

/* 3-Segment physical mmap descriptor for one expert (`0=gate`, `1=up`, `2=down`).
 * Enables 100% physical RSS prefetch (`F_RDADVISE`/`MADV_WILLNEED`) and
 * 100% physical RSS release (`MADV_DONTNEED`) across disjoint GGUF/Safetensors tensors. */
#define KONT_LAZY_MAX_SEGMENTS 3u

typedef struct {
    uint64_t off[KONT_LAZY_MAX_SEGMENTS];
    uint64_t len[KONT_LAZY_MAX_SEGMENTS];
    uint32_t count;
    uint64_t last_reclaimed_bytes;
} kont_lazy_expert_extents_t;

static inline int32_t kont_lazy_extents_all_in_bounds(const kont_lazy_expert_extents_t *ext,
                                                      uint64_t mmap_size) {
    if (!ext || ext->count == 0u || ext->count > KONT_LAZY_MAX_SEGMENTS) return 0;
    for (uint32_t i = 0u; i < ext->count; ++i) {
        if (!kont_lazy_mmap_range_ok(ext->off[i], ext->len[i], mmap_size)) return 0;
    }
    return 1;
}

void     kont_lazy_advise_extents_prefetch(int mmap_fd, void *mmap_base, uint64_t mmap_size,
                                           const kont_lazy_expert_extents_t *ext);
uint64_t kont_lazy_advise_extents_dontneed(void *mmap_base, uint64_t mmap_size,
                                           const kont_lazy_expert_extents_t *ext);

/* Phase 20: Two-Level Host-Safe Overclock Load Balancer (CBMC-verified, overflow-safe). */
static inline uint64_t kont_lazy_compute_host_safe_headroom(uint64_t usable_bytes,
                                                            uint64_t floor_bytes,
                                                            uint64_t host_avail_bytes,
                                                            uint64_t host_reserve_bytes,
                                                            uint32_t vm_pressure_level) {
    if (vm_pressure_level >= 2u) return 0ULL;
    const uint64_t model_free = (usable_bytes > floor_bytes) ? (usable_bytes - floor_bytes) : 0ULL;
    const uint64_t host_free  = (host_avail_bytes > host_reserve_bytes)
                                    ? (host_avail_bytes - host_reserve_bytes)
                                    : 0ULL;
    const uint64_t raw = (model_free < host_free) ? model_free : host_free;
    return (vm_pressure_level == 1u) ? (raw / 2ULL) : raw;
}

static inline void kont_lazy_rebalance_lane_weights(uint32_t amx_score,
                                                    uint32_t spec_score,
                                                    uint32_t prefix_score,
                                                    uint32_t miss_score,
                                                    uint32_t out_pct[KONT_OC_LANE_COUNT]) {
    if (!out_pct) return;
    /* Reserve 5% base floor per lane (20% total) and allocate remaining 80% strictly
     * proportional to marginal-return telemetry scores (sum == 100%, zero overflow). */
    const uint64_t s0 = (uint64_t)amx_score;
    const uint64_t s1 = (uint64_t)spec_score;
    const uint64_t s2 = (uint64_t)prefix_score;
    const uint64_t s3 = (uint64_t)miss_score;
    const uint64_t tot = s0 + s1 + s2 + s3;
    if (tot == 0ULL) {
        out_pct[0] = 45u; out_pct[1] = 20u; out_pct[2] = 25u; out_pct[3] = 10u;
        return;
    }
    const uint32_t d0 = (uint32_t)((s0 * 80ULL) / tot);
    const uint32_t d1 = (uint32_t)((s1 * 80ULL) / tot);
    const uint32_t d2 = (uint32_t)((s2 * 80ULL) / tot);
    const uint32_t d3 = (uint32_t)((s3 * 80ULL) / tot);
    const uint32_t rem = 80u - (d0 + d1 + d2 + d3);
    out_pct[0] = 5u + d0 + rem;
    out_pct[1] = 5u + d1;
    out_pct[2] = 5u + d2;
    out_pct[3] = 5u + d3;
}

/* C11 FFI-callable wrapper for host-safe headroom calculation. */
uint64_t kont_lazy_host_safe_headroom(uint64_t usable_bytes,
                                      uint64_t floor_bytes,
                                      uint64_t host_avail_bytes,
                                      uint64_t host_reserve_bytes,
                                      uint32_t vm_pressure_level);

/* Phase 21: Cluster Host-Yield Offload Gate & Federated Safe Overclock Pool (CBMC-verified). */
static inline int32_t kont_lazy_peer_can_accept_offload(uint64_t peer_safe_headroom,
                                                        uint32_t peer_vm_pressure,
                                                        uint64_t expert_bytes) {
    return (peer_vm_pressure == 0u && expert_bytes > 0ULL && peer_safe_headroom >= expert_bytes)
               ? 1
               : 0;
}

static inline uint64_t kont_lazy_cluster_safe_headroom(uint64_t local_safe_headroom,
                                                       uint64_t peer_safe_headroom) {
    if (local_safe_headroom > UINT64_MAX - peer_safe_headroom) return UINT64_MAX;
    return local_safe_headroom + peer_safe_headroom;
}

int32_t  kont_lazy_cluster_peer_can_accept_offload(uint64_t peer_safe_headroom,
                                                   uint32_t peer_vm_pressure,
                                                   uint64_t expert_bytes);
uint64_t kont_lazy_cluster_total_safe_headroom(uint64_t local_safe_headroom,
                                               uint64_t peer_safe_headroom);

/* Phase 22: Decentralized Heartbeat Freshness & Zero-Copy Slab Transfer Guards (CBMC-verified). */
static inline int32_t kont_lazy_peer_heartbeat_fresh(uint64_t now_epoch,
                                                     uint64_t peer_epoch,
                                                     uint64_t max_stale_epochs) {
    if (peer_epoch > now_epoch) return 0;
    return ((now_epoch - peer_epoch) <= max_stale_epochs) ? 1 : 0;
}

static inline uint64_t kont_lazy_effective_peer_safe_headroom(uint64_t peer_safe_headroom,
                                                              uint32_t peer_vm_pressure,
                                                              uint64_t now_epoch,
                                                              uint64_t peer_epoch,
                                                              uint64_t max_stale_epochs) {
    if (peer_vm_pressure != 0u) return 0ULL;
    if (!kont_lazy_peer_heartbeat_fresh(now_epoch, peer_epoch, max_stale_epochs)) return 0ULL;
    return peer_safe_headroom;
}

static inline int32_t kont_lazy_slab_transfer_admissible(uint64_t slab_bytes,
                                                         uint64_t oc_amx_bytes,
                                                         uint64_t hot_pool_bytes,
                                                         uint64_t src_digest,
                                                         uint64_t dst_digest) {
    if (slab_bytes == 0ULL || src_digest != dst_digest) return 0;
    if (hot_pool_bytes > oc_amx_bytes) return 0;
    return (slab_bytes <= (oc_amx_bytes - hot_pool_bytes)) ? 1 : 0;
}

int32_t  kont_lazy_cluster_peer_heartbeat_fresh(uint64_t now_epoch,
                                                uint64_t peer_epoch,
                                                uint64_t max_stale_epochs);
uint64_t kont_lazy_cluster_effective_peer_safe_headroom(uint64_t peer_safe_headroom,
                                                        uint32_t peer_vm_pressure,
                                                        uint64_t now_epoch,
                                                        uint64_t peer_epoch,
                                                        uint64_t max_stale_epochs);
int32_t  kont_lazy_cluster_slab_transfer_admissible(uint64_t slab_bytes,
                                                    uint64_t oc_amx_bytes,
                                                    uint64_t hot_pool_bytes,
                                                    uint64_t src_digest,
                                                    uint64_t dst_digest);

/* Phase 23: Tier-1 Contiguous Slab Sub-Extent & Cross-Host Raw-Slab Chunk Guards (CBMC-verified). */
static inline int32_t kont_lazy_tier1_offsets_ok(uint64_t len0, uint64_t len1,
                                                 uint64_t len2, uint64_t slab_len) {
    if (len0 == 0ULL || len1 == 0ULL || len2 == 0ULL) return 0;
    if (len0 > slab_len) return 0;
    if (len1 > slab_len - len0) return 0;
    return (len2 <= (slab_len - len0 - len1)) ? 1 : 0;
}

static inline int32_t kont_lazy_raw_slab_chunk_ok(uint64_t chunk_off,
                                                  uint64_t chunk_len,
                                                  uint64_t total_bytes) {
    if (chunk_len == 0ULL || chunk_off > total_bytes) return 0;
    return (chunk_len <= (total_bytes - chunk_off)) ? 1 : 0;
}

/* Phase 24: Transport-Adaptive 3-Tier Federated Expert Carrier Selector (CBMC-verified). */
#define KONT_LAZY_XFER_LOCAL_NVME          0u
#define KONT_LAZY_XFER_SAME_HOST_SHM       1u
#define KONT_LAZY_XFER_CROSS_HOST_RAW_SLAB 2u

static inline uint32_t kont_lazy_select_expert_transport(uint32_t same_host_shm_ok,
                                                         uint64_t shm_cost_ns,
                                                         uint32_t cross_host_roi_ok,
                                                         uint64_t net_cost_ns,
                                                         uint64_t nvme_cost_ns) {
    if (same_host_shm_ok != 0u && shm_cost_ns < nvme_cost_ns) {
        return KONT_LAZY_XFER_SAME_HOST_SHM;
    }
    if (cross_host_roi_ok != 0u && net_cost_ns < nvme_cost_ns) {
        return KONT_LAZY_XFER_CROSS_HOST_RAW_SLAB;
    }
    return KONT_LAZY_XFER_LOCAL_NVME;
}

uint32_t kont_lazy_cluster_select_transport(uint32_t same_host_shm_ok,
                                            uint64_t shm_cost_ns,
                                            uint32_t cross_host_roi_ok,
                                            uint64_t net_cost_ns,
                                            uint64_t nvme_cost_ns);

/* Live model-attached physical mmap & emergent-floor C4 Lazy Loader API (`csrc/core/lazy_expert_model.c`). */
struct kont_model;
int32_t  kont_model_compute_physical_floor(const struct kont_model *m,
                                           uint32_t rolling_window_layers,
                                           uint32_t active_batch_cap,
                                           kont_physical_floor_report_t *out);
uint64_t kont_model_physical_floor_field(const struct kont_model *m,
                                         uint32_t rolling_window_layers,
                                         uint32_t active_batch_cap,
                                         uint32_t field_id);
int32_t  kont_model_attach_lazy_overclock(struct kont_model *m,
                                          uint64_t usable_bytes,
                                          uint32_t rolling_window_layers,
                                          uint32_t active_batch_cap,
                                          uint64_t cooldown_epochs);
void     kont_model_detach_lazy_overclock(struct kont_model *m);
int32_t  kont_model_lazy_set_c4_rank(struct kont_model *m,
                                     uint32_t layer, uint32_t expert, uint32_t c4_rank);
int32_t  kont_model_lazy_load_expert(struct kont_model *m,
                                     uint32_t layer, uint32_t expert);
int32_t  kont_model_lazy_pin_expert(struct kont_model *m,
                                    uint32_t layer, uint32_t expert);
int32_t  kont_model_lazy_unpin_expert(struct kont_model *m,
                                      uint32_t layer, uint32_t expert);
int32_t  kont_model_lazy_alloc_overclock(struct kont_model *m,
                                         uint32_t lane, uint64_t delta_bytes);
uint64_t kont_model_lazy_shed_overclock(struct kont_model *m, uint64_t target_bytes);
uint64_t kont_model_lazy_advance_epoch(struct kont_model *m);
int64_t  kont_model_lazy_begin_drain_c4_packed(struct kont_model *m, int32_t emergency_crit);
int32_t  kont_model_lazy_complete_drain_qsbr(struct kont_model *m,
                                             uint32_t layer, uint32_t expert,
                                             uint64_t cpu_safe_epoch,
                                             uint64_t gpu_fence_epoch,
                                             uint64_t min_parked_epoch,
                                             int32_t export_to_warm);
uint64_t kont_model_lazy_slot_word(const struct kont_model *m,
                                   uint32_t layer, uint32_t expert);
uint64_t kont_model_lazy_stat_field(const struct kont_model *m, uint32_t field_id);
uint64_t kont_model_lazy_expert_mmap_offset(const struct kont_model *m,
                                            uint32_t layer, uint32_t expert);
uint32_t kont_model_lazy_expert_segment_count(const struct kont_model *m,
                                              uint32_t layer, uint32_t expert);
uint64_t kont_model_lazy_expert_segment_offset(const struct kont_model *m,
                                               uint32_t layer, uint32_t expert, uint32_t seg);
uint64_t kont_model_lazy_expert_segment_len(const struct kont_model *m,
                                            uint32_t layer, uint32_t expert, uint32_t seg);
uint64_t kont_model_lazy_resident_mmap_bytes(const struct kont_model *m);
void     kont_model_lazy_wave_enter(struct kont_model *m, uint32_t layer,
                                    const uint32_t *expert_ids, uint32_t n_ids);
void     kont_model_lazy_wave_exit(struct kont_model *m, uint32_t layer,
                                   const uint32_t *expert_ids, uint32_t n_ids);
void     kont_model_lazy_record_gpu_backing(struct kont_model *m,
                                            uint64_t zero_copy_bytes,
                                            uint64_t copied_bytes);
void     kont_model_lazy_gpu_wave_retire(struct kont_model *m,
                                         uint64_t retired_epoch,
                                         const uint32_t *layer_counts,
                                         uint32_t n_layers, uint32_t n_experts,
                                         uint32_t counts_stride,
                                         uint32_t ls, uint32_t le);
uint64_t kont_model_lazy_slot_hits(const struct kont_model *m, uint32_t layer, uint32_t expert);
uint32_t kont_model_lazy_slot_in_hot_pool(const struct kont_model *m, uint32_t layer, uint32_t expert);
int32_t  kont_model_lazy_sync_hot_pool(struct kont_model *m);
int32_t  kont_model_lazy_hot_pool_verify_0ulp(const struct kont_model *m);

/* Phase 22: Zero-Scheme-copy contiguous `(gate|up|down)` expert slab export/import (SHM/mTLS). */
const kont_lazy_expert_extents_t *kont_model_lazy_slot_extents(const struct kont_model *m,
                                                               uint32_t layer, uint32_t expert);
uint64_t kont_model_lazy_expert_slab_bytes(const struct kont_model *m,
                                           uint32_t layer, uint32_t expert);
int32_t  kont_model_lazy_export_expert_to_addr(const struct kont_model *m,
                                               uint32_t layer, uint32_t expert,
                                               uint64_t dst_addr, uint64_t dst_cap,
                                               uint64_t *out_bytes, uint64_t *out_digest);
int32_t  kont_model_lazy_import_expert_from_addr(struct kont_model *m,
                                                 uint32_t layer, uint32_t expert,
                                                 uint64_t src_addr, uint64_t src_len,
                                                 uint64_t expected_digest);

/* Phase 23: Live CPU/Metal Tier-1 Contiguous Hot-Slab Dispatch & Cross-Host Raw-Slab Codec. */
int32_t  kont_model_lazy_resolve_expert_slab(const struct kont_model *m,
                                             uint32_t layer, uint32_t expert,
                                             const void **out_gate, const void **out_up,
                                             const void **out_down,
                                             uint64_t *out_gate_len, uint64_t *out_up_len,
                                             uint64_t *out_down_len);
int32_t  kont_model_lazy_export_expert_slab_bytes(const struct kont_model *m,
                                                  uint32_t layer, uint32_t expert,
                                                  uint8_t *dst_buf, uint64_t dst_cap,
                                                  uint64_t *out_bytes, uint64_t *out_digest);
int32_t  kont_model_lazy_import_expert_slab_bytes(struct kont_model *m,
                                                  uint32_t layer, uint32_t expert,
                                                  const uint8_t *src_buf, uint64_t src_len,
                                                  uint64_t expected_digest);
int32_t  kont_model_lazy_hot_slab_metal_nocopy_ok(const struct kont_model *m,
                                                  uint32_t layer, uint32_t expert);
uint64_t kont_model_lazy_set_cooldown_epochs(struct kont_model *m, uint64_t new_cooldown);
uint64_t kont_model_lazy_get_cooldown_epochs(const struct kont_model *m);

/* Native Loader + Expert VM + Hot/Cold Reload KEXB1 Fusion (`REQ-EMMU-19..20`):
 * Attaches an OS-page-aligned interleaved `KEXB1` expert-bundle sidecar directly
 * onto `m->lazy_oc` so hot-pool promotion uses 0 anonymous heap bytes, wave entry
 * triggers lock-free E-core cross-layer lookahead, `resolve_expert_slab` returns
 * zero-copy Metal-aligned pointers, and QSBR drain executes 100% page-exact reclaim. */
int32_t  kont_model_lazy_materialize_bundle(const struct kont_model *m,
                                            const char *bundle_path);
int32_t  kont_model_lazy_attach_bundle(struct kont_model *m,
                                       const char *bundle_path,
                                       uint32_t ring_capacity,
                                       uint32_t start_async_worker,
                                       uint32_t lookahead_depth);
uint32_t kont_model_lazy_prefetch_sketch_lookahead(struct kont_model *m,
                                                   uint32_t next_layer,
                                                   uint64_t moe_routing_sketch,
                                                   uint32_t max_experts);
int32_t  kont_model_lazy_drain_async_prefetch(struct kont_model *m);

/* Open N-lane physical accounting query helpers (`lane in 0..KONT_OC_MAX_LANES-1`). */
uint64_t kont_lazy_oc_lane_bytes(const kont_lazy_overclock_t *ctx, uint32_t lane);
uint32_t kont_lazy_active_oc_lanes(const kont_lazy_overclock_t *ctx);

void kont_lazy_overclock_get_stats(const kont_lazy_overclock_t *ctx,
                                   kont_lazy_overclock_stats_t *out);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_LAZY_EXPERT_OVERCLOCK_H */
