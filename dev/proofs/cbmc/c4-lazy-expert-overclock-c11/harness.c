/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: -Icsrc/include --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 20 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_EVICT_PINNED MUTANT_EVICT_ANCHOR_FLOOR MUTANT_HEADROOM_OVERFLOW MUTANT_QSBR_OFF_BY_ONE MUTANT_BYPASS_HYSTERESIS
 *
 * ADR-0074 Bit-Accurate C11 Verification Harness (`c4-lazy-expert-overclock-c11`):
 * Directly includes production `csrc/core/lazy_expert_overclock.c` and verifies:
 *   1. Packed 64-bit residency word (`state:3|pins:13|c4_rank:8|epoch:40`) lossless bijection
 *      across the 16-bit ABA wrap boundary (`65535 -> 65536`).
 *   2. 5 GiB Floor + Headroom Overclock budget conservation (`floor + hot + oc <= usable`).
 *   3. C4 precedence shedding (`LOOKAHEAD -> COW_PREFIX -> SPEC_TREE -> AMX_PRETRANS`)
 *      and C4 diamond teardown ordering (child rank 30 -> child rank 20 -> parent rank 10;
 *      AnchorFloor rank 0 NEVER evicted).
 *   4. Pinned-active UAF impossibility (`pins > 0` NEVER drained).
 *   5. Anti-thrashing cooldown hysteresis & strict `>` tri-domain QSBR completion.
 */

#include <assert.h>
#include <stdint.h>

#define CBMC 1
#include "../../../../csrc/core/lazy_expert_overclock.c"
#include "../../../../csrc/core/lazy_expert_telemetry.c"

static void check_packed_word_bijection(void) {
    uint64_t w0 = kont_lazy_pack(KONT_LAZY_PINNED_ACTIVE, 7u, 30u, 0ULL);
    uint64_t wh = kont_lazy_pack(KONT_LAZY_PINNED_ACTIVE, 7u, 30u, 65535ULL);
    uint64_t wn = kont_lazy_pack(KONT_LAZY_PINNED_ACTIVE, 7u, 30u, 65536ULL);
    assert(kont_lazy_state(wn) == KONT_LAZY_PINNED_ACTIVE);
    assert(kont_lazy_pins(wn) == 7u);
    assert(kont_lazy_c4_rank(wn) == 30u);
    assert(kont_lazy_epoch(wh) == 65535ULL);
    assert(kont_lazy_epoch(wn) == 65536ULL);
    assert(wn != w0);
}

static void check_emergent_floor_and_mmap_bounds(void) {
    kont_physical_floor_report_t r_full, r_roll;
    /* 30-layer MoE: 200M embed+head, 1500M non-expert spine, 12000M routed experts, 128M scratch */
    assert(kont_lazy_compute_emergent_floor(200ULL, 1500ULL, 12000ULL, 128ULL, 30u, 128u, 0u, &r_full) == 0);
    assert(kont_lazy_compute_emergent_floor(200ULL, 1500ULL, 12000ULL, 128ULL, 30u, 128u, 4u, &r_roll) == 0);
    /* Rolling window strictly squeezes emergent floor below full-spine residency! */
    assert(r_full.emergent_floor_bytes == 1828ULL);
    assert(r_roll.emergent_floor_bytes == 528ULL);
    assert(r_roll.emergent_floor_bytes < r_full.emergent_floor_bytes);
    assert(r_full.per_expert_bytes > 0ULL);
    /* Overflow-safe mmap range & 3-segment (gate, up, down) bounds check */
    assert(kont_lazy_mmap_range_ok(100ULL, 50ULL, 150ULL) == 1);
    assert(kont_lazy_mmap_range_ok(100ULL, 51ULL, 150ULL) == 0);
    assert(kont_lazy_mmap_range_ok(UINT64_MAX - 10ULL, 20ULL, UINT64_MAX) == 0);
    kont_lazy_expert_extents_t ext;
    ext.count = 3u;
    ext.off[0] = 64ULL;   ext.len[0] = 4096ULL;
    ext.off[1] = 8192ULL; ext.len[1] = 4096ULL;
    ext.off[2] = 16384ULL; ext.len[2] = 4096ULL;
    assert(kont_lazy_extents_all_in_bounds(&ext, 32768ULL) == 1);
    assert(kont_lazy_extents_all_in_bounds(&ext, 20000ULL) == 0);
}

int main(void) {
    check_packed_word_bijection();
    check_emergent_floor_and_mmap_bounds();

    /* Scaled 28-unit usable, 5-unit AnchorFloor, 23-unit headroom, 4-unit experts, cooldown=2 */
    kont_lazy_overclock_t *ctx = kont_lazy_overclock_create(1u, 4u, 4ULL, 28ULL, 5ULL, 2ULL);
    __CPROVER_assume(ctx != NULL);

    /* Stamp C4 linearization ranks:
     *   e0: AnchorFloor (`c4_rank = 0`, NEVER evictable)
     *   e1: SharedParent (`c4_rank = 10`)
     *   e2: ChildA (`c4_rank = 20`)
     *   e3: ChildB (`c4_rank = 30` — unloaded FIRST!) */
    assert(kont_lazy_set_c4_rank(ctx, 0u, 0u, 0u)  == 0);
    assert(kont_lazy_set_c4_rank(ctx, 0u, 1u, 10u) == 0);
    assert(kont_lazy_set_c4_rank(ctx, 0u, 2u, 20u) == 0);
    assert(kont_lazy_set_c4_rank(ctx, 0u, 3u, 30u) == 0);

    /* Load all 4 slots (16 units of headroom used; 7 units left for overclock). */
    assert(kont_lazy_load_expert(ctx, 0u, 0u, -1, NULL, 0ULL) == 1);
    assert(kont_lazy_load_expert(ctx, 0u, 1u, -1, NULL, 0ULL) == 1);
    assert(kont_lazy_load_expert(ctx, 0u, 2u, -1, NULL, 0ULL) == 1);
    assert(kont_lazy_load_expert(ctx, 0u, 3u, -1, NULL, 0ULL) == 1);

    /* Allocate overclock within headroom (3 + 4 = 7 -> total 5 + 16 + 7 = 28 == usable). */
    assert(kont_lazy_alloc_overclock(ctx, KONT_OC_AMX_PRETRANS, 3ULL) == 1);
    assert(kont_lazy_alloc_overclock(ctx, KONT_OC_LOOKAHEAD, 4ULL) == 1);

    /* Attempting to overflow usable RAM MUST fail closed (refutes MUTANT_HEADROOM_OVERFLOW). */
    int32_t overflow_ok = kont_lazy_alloc_overclock(ctx, KONT_OC_SPEC_TREE, 1ULL);
    assert(overflow_ok == 0);

    kont_lazy_overclock_stats_t st;
    kont_lazy_overclock_get_stats(ctx, &st);
    assert(st.floor_bytes + st.hot_expert_bytes + st.overclock_total_bytes <= st.usable_bytes);

    /* Pin ChildB (e3) -> MUST NOT be evicted even though it has highest C4 rank (30)! */
    assert(kont_lazy_pin_expert(ctx, 0u, 3u) == 1);

    /* Before cooldown (epoch=1, admit=1, cooldown=2), non-emergency drain MUST be blocked
     * by hysteresis (refutes MUTANT_BYPASS_HYSTERESIS). */
    uint32_t vl = 99u, ve = 99u;
    int32_t early_drain = kont_lazy_begin_drain_c4(ctx, 0, &vl, &ve);
    assert(early_drain == 0);

    /* Advance 2 epochs -> cooldown satisfied (epoch=3, admit=1, diff=2 >= 2). */
    (void)kont_lazy_advance_epoch(ctx);
    (void)kont_lazy_advance_epoch(ctx);

    /* First drain MUST skip pinned e3 (rank 30) and pick ChildA e2 (rank 20)!
     * Refutes MUTANT_EVICT_PINNED. */
    assert(kont_lazy_begin_drain_c4(ctx, 0, &vl, &ve) == 1);
    assert(vl == 0u && ve == 2u);
    assert(kont_lazy_state(kont_lazy_slot_word(ctx, 0u, 3u)) == KONT_LAZY_PINNED_ACTIVE);

    /* Completing drain at retire_ep == cpu_safe_ep == 3 MUST defer (strict `>` required!
     * Refutes MUTANT_QSBR_OFF_BY_ONE). */
    assert(kont_lazy_complete_drain_qsbr(ctx, 0u, 2u, 3ULL, 4ULL, KONT_LAZY_NO_PARKED_EPOCH, 0, NULL, 0ULL) == 0);

    /* Advance QSBR past retire_ep=3 -> succeeds and frees 4 units to COLD_MMAP! */
    assert(kont_lazy_complete_drain_qsbr(ctx, 0u, 2u, 4ULL, 4ULL, 5ULL, 0, NULL, 0ULL) == 1);
    assert(kont_lazy_state(kont_lazy_slot_word(ctx, 0u, 2u)) == KONT_LAZY_COLD_MMAP);

    /* Unpin e3, drain e3 (rank 30) -> warm export, then drain e1 (rank 10) -> cold unload. */
    assert(kont_lazy_unpin_expert(ctx, 0u, 3u) == 1);
    assert(kont_lazy_begin_drain_c4(ctx, 0, &vl, &ve) == 1);
    assert(ve == 3u);
    assert(kont_lazy_complete_drain_qsbr(ctx, 0u, 3u, 5ULL, 5ULL, 6ULL, 1, NULL, 0ULL) == 1);
    assert(kont_lazy_state(kont_lazy_slot_word(ctx, 0u, 3u)) == KONT_LAZY_EXPORTED_WARM);

    assert(kont_lazy_begin_drain_c4(ctx, 0, &vl, &ve) == 1);
    assert(ve == 1u);
    assert(kont_lazy_complete_drain_qsbr(ctx, 0u, 1u, 6ULL, 6ULL, 7ULL, 0, NULL, 0ULL) == 1);

    /* Only AnchorFloor e0 (rank 0) remains HOT_RESIDENT; even emergency CRIT drain MUST refuse!
     * Refutes MUTANT_EVICT_ANCHOR_FLOOR. */
    int32_t floor_drain = kont_lazy_begin_drain_c4(ctx, 1, &vl, &ve);
    assert(floor_drain == 0);
    assert(kont_lazy_state(kont_lazy_slot_word(ctx, 0u, 0u)) == KONT_LAZY_HOT_RESIDENT);

    /* Shed overclock by 5 units -> MUST empty LOOKAHEAD (4) first, then take 1 from AMX (3->2). */
    uint64_t shed = kont_lazy_shed_overclock(ctx, 5ULL);
    assert(shed == 5ULL);
    kont_lazy_overclock_get_stats(ctx, &st);
    assert(st.oc_lane_bytes[KONT_OC_LOOKAHEAD] == 0ULL);
    assert(st.oc_lane_bytes[KONT_OC_AMX_PRETRANS] == 2ULL);
    assert(st.floor_bytes == 5ULL);
    assert(st.floor_bytes + st.hot_expert_bytes + st.overclock_total_bytes <= st.usable_bytes);

    /* Phase 18-19: Cross-engine strict GPU fence monotonicity & Tier-1 Hot-Expert Pool conservation. */
    assert(kont_lazy_record_gpu_fence(ctx, 5ULL) == 5ULL);
    assert(kont_lazy_record_gpu_fence(ctx, 3ULL) == 5ULL);
    assert(kont_lazy_record_gpu_fence(ctx, 9ULL) == 9ULL);
    /* New engine restarts at retired_epoch=1 -> wave fence strictly advances 9 -> 10! */
    assert(kont_lazy_record_gpu_fence_wave(ctx, 1ULL) == 10ULL);
    assert(kont_lazy_overclock_stat_field(ctx, 25u) == 10ULL);

    /* Allocate 8 units to Tier-1 AMX lane (`cap = 8 / 4 = 2` hot-pool slots), record Zipfian hits,
     * promote 2 hottest slots, then shed Tier-1 to 4 units (`cap = 1`) and prove C4-order shrink! */
    assert(kont_lazy_load_expert(ctx, 0u, 1u, -1, NULL, 0ULL) == 1);
    assert(kont_lazy_load_expert(ctx, 0u, 2u, -1, NULL, 0ULL) == 1);
    assert(kont_lazy_alloc_overclock(ctx, KONT_OC_AMX_PRETRANS, 6ULL) == 1); /* 2 + 6 = 8 -> cap 2 */
    assert(kont_lazy_record_slot_hits(ctx, 0u, 1u, 10ULL) == 10ULL);
    assert(kont_lazy_record_slot_hits(ctx, 0u, 2u, 20ULL) == 20ULL);
    int32_t act = 0; uint32_t pl = 0u, pe = 0u;
    assert(kont_lazy_hot_pool_sync_step(ctx, &act, &pl, &pe) == 1 && act == 1 && pe == 2u);
    assert(kont_lazy_hot_pool_sync_step(ctx, &act, &pl, &pe) == 1 && act == 1 && pe == 1u);
    assert(kont_lazy_hot_pool_sync_step(ctx, &act, &pl, &pe) == 0);
    kont_lazy_overclock_get_stats(ctx, &st);
    assert(st.hot_pool_slots == 2u);
    assert(st.hot_pool_bytes <= st.oc_lane_bytes[KONT_OC_AMX_PRETRANS]);
    /* Shed 4 units from Tier-1 AMX (8 -> 4 -> cap=1) -> MUST evict higher C4 rank e2 (rank 20) before e1 (rank 10)! */
    assert(kont_lazy_shed_overclock(ctx, 4ULL) == 4ULL);
    assert(kont_lazy_hot_pool_sync_step(ctx, &act, &pl, &pe) == 1 && act == -1 && pe == 2u);
    assert(kont_lazy_hot_pool_sync_step(ctx, &act, &pl, &pe) == 0);
    kont_lazy_overclock_get_stats(ctx, &st);
    assert(st.hot_pool_slots == 1u);
    assert(st.hot_pool_bytes <= st.oc_lane_bytes[KONT_OC_AMX_PRETRANS]);
    assert(kont_lazy_slot_in_hot_pool(ctx, 0u, 1u) == 1u);
    assert(kont_lazy_slot_in_hot_pool(ctx, 0u, 2u) == 0u);

    /* Phase 20: Host-Coexistence Safe Overclock Headroom & 4-Lane Load Balancer Conservation. */
    assert(kont_lazy_compute_host_safe_headroom(28ULL, 5ULL, 24ULL, 6ULL, 0u) == 18ULL);
    assert(kont_lazy_compute_host_safe_headroom(28ULL, 5ULL, 24ULL, 6ULL, 1u) == 9ULL);
    assert(kont_lazy_compute_host_safe_headroom(28ULL, 5ULL, 24ULL, 6ULL, 2u) == 0ULL);
    assert(kont_lazy_compute_host_safe_headroom(28ULL, 5ULL, 4ULL, 6ULL, 0u) == 0ULL);
    uint32_t pcts[KONT_OC_LANE_COUNT];
    kont_lazy_rebalance_lane_weights(70u, 10u, 15u, 5u, pcts);
    assert(pcts[0] + pcts[1] + pcts[2] + pcts[3] == 100u);
    assert(pcts[0] > pcts[1] && pcts[2] > pcts[3]);
    kont_lazy_rebalance_lane_weights(0u, 0u, 0u, 0u, pcts);
    assert(pcts[0] + pcts[1] + pcts[2] + pcts[3] == 100u);

    /* Phase 21: Cluster Host-Yield Offload Gate & Federated Safe Overclock Pool. */
    assert(kont_lazy_peer_can_accept_offload(20ULL, 0u, 4ULL) == 1);
    assert(kont_lazy_peer_can_accept_offload(20ULL, 1u, 4ULL) == 0);
    assert(kont_lazy_peer_can_accept_offload(20ULL, 2u, 4ULL) == 0);
    assert(kont_lazy_peer_can_accept_offload(3ULL,  0u, 4ULL) == 0);
    assert(kont_lazy_peer_can_accept_offload(20ULL, 0u, 0ULL) == 0);
    assert(kont_lazy_cluster_safe_headroom(0ULL, 20ULL) == 20ULL);
    assert(kont_lazy_cluster_safe_headroom(18ULL, 20ULL) == 38ULL);
    assert(kont_lazy_cluster_safe_headroom(UINT64_MAX - 5ULL, 10ULL) == UINT64_MAX);

    /* Phase 22: Decentralized Heartbeat Freshness & Zero-Copy Slab Transfer 0-ULP Guards. */
    assert(kont_lazy_peer_heartbeat_fresh(10ULL, 8ULL, 5ULL) == 1);
    assert(kont_lazy_peer_heartbeat_fresh(10ULL, 4ULL, 5ULL) == 0);
    assert(kont_lazy_peer_heartbeat_fresh(10ULL, 11ULL, 5ULL) == 0);
    assert(kont_lazy_effective_peer_safe_headroom(20ULL, 0u, 10ULL, 8ULL, 5ULL) == 20ULL);
    assert(kont_lazy_effective_peer_safe_headroom(20ULL, 0u, 10ULL, 3ULL, 5ULL) == 0ULL);
    assert(kont_lazy_effective_peer_safe_headroom(20ULL, 1u, 10ULL, 9ULL, 5ULL) == 0ULL);
    assert(kont_lazy_slab_transfer_admissible(4ULL, 12ULL, 8ULL, 0xCAFEULL, 0xCAFEULL) == 1);
    assert(kont_lazy_slab_transfer_admissible(5ULL, 12ULL, 8ULL, 0xCAFEULL, 0xCAFEULL) == 0);
    assert(kont_lazy_slab_transfer_admissible(4ULL, 12ULL, 8ULL, 0xCAFEULL, 0xCAFFULL) == 0);
    assert(kont_lazy_slab_transfer_admissible(0ULL, 12ULL, 8ULL, 0xCAFEULL, 0xCAFEULL) == 0);

    /* Phase 23: Tier-1 Contiguous Slab Sub-Extent & Cross-Host Raw-Slab Chunk Bounds. */
    assert(kont_lazy_tier1_offsets_ok(4096ULL, 4096ULL, 4096ULL, 12288ULL) == 1);
    assert(kont_lazy_tier1_offsets_ok(4096ULL, 4096ULL, 4097ULL, 12288ULL) == 0);
    assert(kont_lazy_tier1_offsets_ok(0ULL, 4096ULL, 4096ULL, 12288ULL) == 0);
    assert(kont_lazy_tier1_offsets_ok(UINT64_MAX - 1ULL, 4ULL, 4ULL, UINT64_MAX) == 0);
    assert(kont_lazy_raw_slab_chunk_ok(0ULL, 65536ULL, 131072ULL) == 1);
    assert(kont_lazy_raw_slab_chunk_ok(65536ULL, 65536ULL, 131072ULL) == 1);
    assert(kont_lazy_raw_slab_chunk_ok(65536ULL, 65537ULL, 131072ULL) == 0);
    assert(kont_lazy_raw_slab_chunk_ok(UINT64_MAX - 10ULL, 20ULL, UINT64_MAX) == 0);

    /* Phase 24: Transport-Adaptive 3-Tier Carrier Selector (SHM > Bit-31 Raw-Slab > Local NVMe). */
    assert(kont_lazy_select_expert_transport(1u, 100ULL, 1u, 300ULL, 1000ULL) == KONT_LAZY_XFER_SAME_HOST_SHM);
    assert(kont_lazy_select_expert_transport(0u, 100ULL, 1u, 300ULL, 1000ULL) == KONT_LAZY_XFER_CROSS_HOST_RAW_SLAB);
    assert(kont_lazy_select_expert_transport(0u, 100ULL, 1u, 1200ULL, 1000ULL) == KONT_LAZY_XFER_LOCAL_NVME);
    assert(kont_lazy_select_expert_transport(1u, 1500ULL, 0u, 300ULL, 1000ULL) == KONT_LAZY_XFER_LOCAL_NVME);
    /* Live Self-Evolution cooldown tuning MUST clamp 0 -> 1 (NEVER weakens hysteresis!). */
    assert(kont_lazy_set_cooldown_epochs(ctx, 0ULL) == 1ULL);
    assert(kont_lazy_get_cooldown_epochs(ctx) == 1ULL);
    assert(kont_lazy_set_cooldown_epochs(ctx, 5ULL) == 5ULL);
    assert(kont_lazy_get_cooldown_epochs(ctx) == 5ULL);

    /* Phase 28: Open N-Lane Physical C11 Accounting (lanes 4..15) & Reverse-Priority Shedding. */
    assert(kont_lazy_alloc_overclock(ctx, 4u, 3ULL) == 1); /* e.g. kv-paged */
    assert(kont_lazy_alloc_overclock(ctx, 5u, 2ULL) == 1); /* e.g. federated-slab */
    assert(kont_lazy_active_oc_lanes(ctx) == 6u);
    assert(kont_lazy_overclock_stat_field(ctx, 35u) == 6ULL);
    assert(kont_lazy_oc_lane_bytes(ctx, 4u) == 3ULL);
    assert(kont_lazy_oc_lane_bytes(ctx, 5u) == 2ULL);
    assert(kont_lazy_overclock_stat_field(ctx, 104u) == 3ULL);
    assert(kont_lazy_overclock_stat_field(ctx, 105u) == 2ULL);
    /* Out-of-bounds lane >= KONT_OC_MAX_LANES rejected fail-closed */
    assert(kont_lazy_alloc_overclock(ctx, KONT_OC_MAX_LANES, 1ULL) == 0);
    /* Shed 3 units -> MUST drain lane 5 (2->0) FIRST, then lane 4 (3->2), leaving AMX lane 0 intact! */
    uint64_t amx_before = kont_lazy_oc_lane_bytes(ctx, KONT_OC_AMX_PRETRANS);
    assert(kont_lazy_shed_overclock(ctx, 3ULL) == 3ULL);
    assert(kont_lazy_oc_lane_bytes(ctx, 5u) == 0ULL);
    assert(kont_lazy_oc_lane_bytes(ctx, 4u) == 2ULL);
    assert(kont_lazy_oc_lane_bytes(ctx, KONT_OC_AMX_PRETRANS) == amx_before);

    kont_lazy_overclock_destroy(ctx);
    return 0;
}
