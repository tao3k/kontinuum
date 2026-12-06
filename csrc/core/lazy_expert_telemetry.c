/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0074 Modular C11 Telemetry, Open N-Lane Query & Cluster Policy Wrappers
 * (`csrc/core/lazy_expert_telemetry.c`).
 *
 * Split cleanly out of `lazy_expert_overclock.c` to keep every C11 translation
 * unit strictly below the 800-line modularity ceiling.
 */

#include "kont_lazy_expert_overclock.h"

uint64_t kont_lazy_oc_lane_bytes(const kont_lazy_overclock_t *ctx, uint32_t lane) {
    if (!ctx || lane >= KONT_OC_MAX_LANES) return 0ULL;
    return KONT_ATOMIC_LOAD(&ctx->oc_lane_bytes[lane], memory_order_acquire);
}

uint32_t kont_lazy_active_oc_lanes(const kont_lazy_overclock_t *ctx) {
    if (!ctx) return 0u;
    uint32_t n = KONT_ATOMIC_LOAD(&ctx->active_oc_lanes, memory_order_acquire);
    return (n > KONT_OC_MAX_LANES) ? KONT_OC_MAX_LANES : n;
}

uint64_t kont_lazy_overclock_stat_field(const kont_lazy_overclock_t *ctx, uint32_t field_id) {
    if (!ctx) return 0ULL;
    if (field_id >= 100u && field_id < 100u + KONT_OC_MAX_LANES) {
        return kont_lazy_oc_lane_bytes(ctx, field_id - 100u);
    }
    kont_lazy_overclock_stats_t st;
    kont_lazy_overclock_get_stats(ctx, &st);
    switch (field_id) {
    case 0u:  return st.usable_bytes;
    case 1u:  return st.floor_bytes;
    case 2u:  return st.headroom_cap_bytes;
    case 3u:  return st.hot_expert_bytes;
    case 4u:  return st.overclock_total_bytes;
    case 5u:  return st.oc_lane_bytes[KONT_OC_AMX_PRETRANS];
    case 6u:  return st.oc_lane_bytes[KONT_OC_SPEC_TREE];
    case 7u:  return st.oc_lane_bytes[KONT_OC_COW_PREFIX];
    case 8u:  return st.oc_lane_bytes[KONT_OC_LOOKAHEAD];
    case 9u:  return st.free_headroom_bytes;
    case 10u: return (uint64_t)st.hot_slots;
    case 11u: return (uint64_t)st.pinned_slots;
    case 12u: return (uint64_t)st.draining_slots;
    case 13u: return (uint64_t)st.exported_warm_slots;
    case 14u: return st.epoch_clock;
    case 15u: return st.lazy_loads;
    case 16u: return st.warm_rehydrates;
    case 17u: return st.dynamic_unloads;
    case 18u: return st.exports_to_warm;
    case 19u: return st.hysteresis_skips;
    case 20u: return st.qsbr_deferred;
    case 21u: return st.oc_shed_events;
    case 22u: return st.oc_shed_bytes;
    case 23u: return st.advised_dontneed_bytes;
    case 24u: return st.reclaimable_mmap_bytes;
    case 25u: return st.gpu_fence_epoch;
    case 26u: return st.gpu_zero_copy_moe_bytes;
    case 27u: return st.gpu_copied_moe_bytes;
    case 28u: return st.gpu_wave_retires;
    case 29u: return (uint64_t)st.hot_pool_slots;
    case 30u: return st.hot_pool_bytes;
    case 31u: return st.hot_pool_promotions;
    case 32u: return st.hot_pool_evictions;
    case 33u: return (uint64_t)st.hot_pool_cap_slots;
    case 34u: return st.hot_pool_dispatch_hits;
    case 35u: return (uint64_t)st.active_oc_lanes;
    case 36u: return st.bundle_zero_copy_hits;
    case 37u: return st.bundle_async_lookahead_issued;
    case 38u: return st.bundle_exact_reclaims;
    case 39u: return st.bundle_saved_heap_bytes;
    default:  return 0ULL;
    }
}

uint64_t kont_lazy_host_safe_headroom(uint64_t usable_bytes,
                                      uint64_t floor_bytes,
                                      uint64_t host_avail_bytes,
                                      uint64_t host_reserve_bytes,
                                      uint32_t vm_pressure_level) {
    return kont_lazy_compute_host_safe_headroom(
        usable_bytes, floor_bytes, host_avail_bytes, host_reserve_bytes, vm_pressure_level);
}

int32_t kont_lazy_cluster_peer_can_accept_offload(uint64_t peer_safe_headroom,
                                                  uint32_t peer_vm_pressure,
                                                  uint64_t expert_bytes) {
    return kont_lazy_peer_can_accept_offload(peer_safe_headroom, peer_vm_pressure, expert_bytes);
}

uint64_t kont_lazy_cluster_total_safe_headroom(uint64_t local_safe_headroom,
                                               uint64_t peer_safe_headroom) {
    return kont_lazy_cluster_safe_headroom(local_safe_headroom, peer_safe_headroom);
}

int32_t kont_lazy_cluster_peer_heartbeat_fresh(uint64_t now_epoch,
                                               uint64_t peer_epoch,
                                               uint64_t max_stale_epochs) {
    return kont_lazy_peer_heartbeat_fresh(now_epoch, peer_epoch, max_stale_epochs);
}

uint64_t kont_lazy_cluster_effective_peer_safe_headroom(uint64_t peer_safe_headroom,
                                                        uint32_t peer_vm_pressure,
                                                        uint64_t now_epoch,
                                                        uint64_t peer_epoch,
                                                        uint64_t max_stale_epochs) {
    return kont_lazy_effective_peer_safe_headroom(
        peer_safe_headroom, peer_vm_pressure, now_epoch, peer_epoch, max_stale_epochs);
}

int32_t kont_lazy_cluster_slab_transfer_admissible(uint64_t slab_bytes,
                                                   uint64_t oc_amx_bytes,
                                                   uint64_t hot_pool_bytes,
                                                   uint64_t src_digest,
                                                   uint64_t dst_digest) {
    return kont_lazy_slab_transfer_admissible(
        slab_bytes, oc_amx_bytes, hot_pool_bytes, src_digest, dst_digest);
}

uint32_t kont_lazy_cluster_select_transport(uint32_t same_host_shm_ok,
                                            uint64_t shm_cost_ns,
                                            uint32_t cross_host_roi_ok,
                                            uint64_t net_cost_ns,
                                            uint64_t nvme_cost_ns) {
    return kont_lazy_select_expert_transport(
        same_host_shm_ok, shm_cost_ns, cross_host_roi_ok, net_cost_ns, nvme_cost_ns);
}
