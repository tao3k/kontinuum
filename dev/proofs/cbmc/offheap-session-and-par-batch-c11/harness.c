/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bit-accurate CBMC 6.11.0 `--z3` verification harness for Round 8
 * (`csrc/include/kont_offheap_session.h`):
 *   1. Strict monotonic rekey epoch (`kont_oh_accept_rekey_epoch`) + wrap guard.
 *   2. 3-tier transport priority (`SHM > H8 AEAD > Bit-31 mTLS`), no plaintext
 *      downgrade under `require_aead = 1`, small-payload anti-negative-ROI guard.
 *   3. Exact parallel slice partitioning (`kont_oh_par_slice_bounds`): contiguous,
 *      zero gaps, zero overlap, zero `uint32_t` overflow across all symbolic inputs.
 *   4. Parallel fan-out threshold (`kont_oh_par_should_fanout`).
 *
 * Negative mutant checks (each MUST fail with rc=10):
 *   -DMUTANT_REKEY_ALLOW_STALE
 *   -DMUTANT_REKEY_SATURATE_WRAP
 *   -DMUTANT_TIER_ALLOW_PLAINTEXT
 *   -DMUTANT_TIER_PREFER_MTLS_OVER_SHM
 *   -DMUTANT_PAR_SLICE_GAP
 *   -DMUTANT_PAR_SLICE_OVERLAP
 *   -DMUTANT_PAR_ALWAYS_FANOUT
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_offheap_session.h"

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);
extern int32_t  nondet_i32(void);

static void check_rekey_epoch(void) {
    uint64_t cur = nondet_u64();
    uint64_t cand = nondet_u64();
    uint64_t old = nondet_u64();
    __CPROVER_assume(cand > cur && cand < UINT64_MAX);
    __CPROVER_assume(old <= cand);
    uint64_t st = cur;
    assert(kont_oh_accept_rekey_epoch(&st, cand) == 1);
    assert(st == cand);
    assert(kont_oh_accept_rekey_epoch(&st, old) == 0);
    assert(st == cand);
    /* Replay of same epoch & wrap sentinel UINT64_MAX always rejected. */
    uint64_t st2 = cur;
    assert(kont_oh_accept_rekey_epoch(&st2, cur) == 0);
    assert(kont_oh_accept_rekey_epoch(&st2, UINT64_MAX) == 0);
    assert(st2 == cur);
}

static void check_three_tier_routing(void) {
    int32_t shm  = nondet_i32() ? 1 : 0;
    int32_t oh   = nondet_i32() ? 1 : 0;
    int32_t aead = nondet_i32() ? 1 : 0;
    int32_t mtls = nondet_i32() ? 1 : 0;
    int32_t req  = nondet_i32() ? 1 : 0;
    uint32_t b   = nondet_u32();
    uint32_t sc  = nondet_u32();
    int32_t t = kont_oh_select_tier(shm, oh, aead, mtls, req, b, sc);
    if (shm) {
        assert(t == KONT_OH_TIER_SHM_BATCH);
    }
    if (req) {
        assert(t != KONT_OH_TIER_OFFHEAP_RAW);
    }
    if (!shm && !aead && !mtls && req) {
        assert(t == KONT_OH_TIER_REJECT_NO_AEAD);
    }
    if (!shm && oh && aead && (b >= KONT_OH_MIN_BULK_BYTES || sc >= 2u)) {
        assert(t == KONT_OH_TIER_OFFHEAP_AEAD);
    }
    if (!shm && mtls && b < KONT_OH_MIN_BULK_BYTES && sc <= 1u) {
        assert(t == KONT_OH_TIER_MTLS_BIT31);
    }
}

static void check_par_slice_for_workers(uint32_t count, uint32_t workers) {
    uint32_t prev_hi = 0u;
    uint32_t total = 0u;
    for (uint32_t w = 0u; w < workers; ++w) {
        uint32_t lo = 0u, hi = 0u;
        kont_oh_par_slice_bounds(count, workers, w, &lo, &hi);
        assert(lo == prev_hi); /* zero gap AND zero overlap! */
        assert(lo <= hi && hi <= count);
        total += (hi - lo);
        prev_hi = hi;
    }
    assert(prev_hi == count);
    assert(total == count);
}

static void check_par_slice_partition(void) {
    uint32_t count = nondet_u32();
    __CPROVER_assume(count >= 2u && count <= KONT_SHM_MAX_BATCH);
    /* Exhaustive over all worker counts 2..8 with symbolic count in [2..256] (avoids slow 64b bvudiv). */
    check_par_slice_for_workers(count, 2u);
    check_par_slice_for_workers(count, 3u);
    check_par_slice_for_workers(count, 4u);
    check_par_slice_for_workers(count, 5u);
    check_par_slice_for_workers(count, 6u);
    check_par_slice_for_workers(count, 7u);
    check_par_slice_for_workers(count, 8u);
    /* Anti-negative-ROI fanout guard. */
    assert(kont_oh_par_should_fanout(1u, 262144u, 4u) == 0);
    assert(kont_oh_par_should_fanout(4u, 65536u, 4u) == 0);   /* 256 KiB < 1 MiB */
    assert(kont_oh_par_should_fanout(4u, 262144u, 1u) == 0);  /* 1 worker */
    assert(kont_oh_par_should_fanout(4u, 262144u, 4u) == 1);  /* 1 MiB >= 1 MiB */
    assert(kont_oh_par_should_fanout(64u, 262144u, 8u) == 1); /* 16 MiB */
}

int main(void) {
    check_rekey_epoch();
    check_three_tier_routing();
    check_par_slice_partition();
    return 0;
}
