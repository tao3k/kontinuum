/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 `--z3` Verification Harness for Round 16 Levers:
 *   - M10: Silicon-aware dynamic active-worker sub-wake (`1 / 4 / 8`) &
 *     per-worker independent SPSC sequence preservation across sub-wakes
 *   - M7b: Bounded canonical prefix-block clamping (`n_blks <= blk_stride`)
 *   - M11: `16 KiB` double-buffered unified staging slot disjointness (`wave & 1`)
 *
 * 8 Negative Mutants (all must fail with CBMC exit code `rc=10`):
 *   1. MUTANT_M10_ALLOW_ZERO_WORKERS
 *   2. MUTANT_M10_IGNORE_L2_CLUSTER_CAP
 *   3. MUTANT_M10_EXCEED_MAX_WORKERS
 *   4. MUTANT_M10_ADVANCE_IDLE_WORKER_SEQ
 *   5. MUTANT_M10_SKIP_ACTIVE_SEQ
 *   6. MUTANT_M7B_UNBOUNDED_PREFIX_BLOCKS
 *   7. MUTANT_M11_ALIAS_STAGING_SLOTS
 *   8. MUTANT_M11_ALLOW_SAME_SLOT
 */

#include <assert.h>
#include <stdint.h>
#include "kont_spsc_worker_ring.h"

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. M10 dynamic active-worker sub-wake bounds & M2 Pro 3-regime geometry */
    uint32_t wu = nondet_u32();
    uint32_t unit_ns = nondet_u32();
    uint32_t p_l2 = nondet_u32();
    uint32_t max_w = nondet_u32();
    __CPROVER_assume(wu <= 4096u);
    __CPROVER_assume(unit_ns <= 1000u);
    __CPROVER_assume(p_l2 >= 1u && p_l2 <= 8u);
    __CPROVER_assume(max_w >= 1u && max_w <= KONT_SPSC_MAX_WORKERS);

    uint32_t aw = kont_m10_select_active_workers(wu, unit_ns, p_l2, max_w);
    assert(aw >= 1u);
    assert(aw <= max_w);
    assert(aw <= KONT_SPSC_MAX_WORKERS);
    if (wu >= 1u) {
        assert(aw <= wu);
    }

    /* Micro-wave regime: 2,000 <= est < 40,000 ns MUST clamp to 1 P-L2 cluster! */
    uint32_t aw_micro = kont_m10_select_active_workers(256u, 35u, 4u, 8u);
    assert(aw_micro == 4u);
    /* Inline tiny regime: < 2,000 ns -> 1 worker (0 helper wakes) */
    assert(kont_m10_select_active_workers(4u, 200u, 4u, 8u) == 1u);
    /* Large bulk regime: >= 40,000 ns -> full 8 P-cores */
    assert(kont_m10_select_active_workers(1024u, 240u, 4u, 8u) == 8u);
    /* Small work_units < max_w MUST never exceed work_units */
    uint32_t aw_small = kont_m10_select_active_workers(3u, 20000u, 4u, 8u);
    assert(aw_small <= 3u && aw_small <= 8u);

    /* 2. M10 per-worker independent sequence advancement across sub-wake + resume */
    uint64_t prev_seq = nondet_u64();
    uint32_t wid = nondet_u32();
    uint32_t sub_w = nondet_u32();
    __CPROVER_assume(prev_seq < UINT64_MAX - 4ULL);
    __CPROVER_assume(sub_w >= 1u && sub_w <= 8u);
    __CPROVER_assume(wid < 8u);

    uint64_t next_s = kont_m10_worker_next_seq(prev_seq, wid, sub_w);
    if (wid < sub_w) {
        assert(next_s == prev_seq + 1ULL);
        assert(kont_spsc_worker_has_cmd(next_s, prev_seq) == 1);
    } else {
        /* Idle worker stays untouched -> 0 cacheline traffic & still owns no cmd! */
        assert(next_s == prev_seq);
        assert(kont_spsc_dispatcher_owns(next_s, prev_seq) == 1);
        /* On a subsequent full 8-worker wave, idle worker resumes with exact +1! */
        uint64_t resume_s = kont_m10_worker_next_seq(next_s, wid, 8u);
        assert(resume_s == prev_seq + 1ULL);
        assert(kont_spsc_worker_has_cmd(resume_s, prev_seq) == 1);
    }

    /* 3. M7b bounded prefix-block clamping (`n_blks <= blk_stride`) */
    uint32_t n_toks = nondet_u32();
    uint32_t tpb = nondet_u32();
    uint32_t stride = nondet_u32();
    __CPROVER_assume(n_toks <= 2048u);
    __CPROVER_assume(tpb >= 1u && tpb <= 32u);
    __CPROVER_assume(stride >= 1u && stride <= 64u);
    uint32_t nb = kont_m7b_clamped_prefix_blocks(n_toks, tpb, stride);
    assert(nb <= stride);
    assert((uint64_t)nb * (uint64_t)tpb <= (uint64_t)n_toks);

    /* 4. M11 `16 KiB` double-buffered staging ring slot disjointness */
    uint64_t wave = nondet_u64();
    __CPROVER_assume(wave < UINT64_MAX - 2ULL);
    uint32_t s_gpu = kont_m11_staging_slot(wave);
    uint32_t s_pcore = kont_m11_staging_slot(wave + 1ULL);
    assert(s_gpu < 2u && s_pcore < 2u);
    assert(s_gpu != s_pcore);
    assert(kont_m11_slots_disjoint(wave, wave + 1ULL) == 1);
    assert(kont_m11_slots_disjoint(wave, wave) == 0);

    return 0;
}
