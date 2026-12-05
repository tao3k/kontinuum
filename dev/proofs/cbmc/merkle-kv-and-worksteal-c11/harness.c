/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bit-accurate CBMC 6.11.0 `--z3` verification harness for Round 9
 * (`csrc/include/kont_merkle_kv.h`):
 *   1. Dynamic work-stealing cursor claim: exact disjoint coverage `[0, count)`
 *      with zero skipped slots and zero out-of-bounds over-claims.
 *   2. Contention-aware adaptive worker clamp (`kont_oh_par_choose_workers`).
 *   3. `O(log M)` binary-search Merkle first-divergence exact match vs linear scan.
 *   4. Bi-temporal causal retraction prefix cut (drops dirty/stale block + ALL
 *      downstream descendants; preserves immune branches).
 *   5. Anti-negative-ROI prompt token probe threshold (`>= 512`).
 *
 * Negative mutant checks (each MUST fail with rc=10):
 *   -DMUTANT_IGNORE_HIGH_PRESSURE
 *   -DMUTANT_CLAIM_OVERFLOW_COUNT
 *   -DMUTANT_CLAIM_SKIP_ONE
 *   -DMUTANT_PROBE_TINY_PROMPT
 *   -DMUTANT_DIV_OFF_BY_ONE
 *   -DMUTANT_KEEP_DIRTY_SUFFIX
 *   -DMUTANT_KEEP_STALE_KT
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_merkle_kv.h"

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

static void check_worksteal_cursor(void) {
    uint32_t count = nondet_u32();
    uint32_t chunk = nondet_u32();
    __CPROVER_assume(count >= 1u && count <= 8u);
    __CPROVER_assume(chunk >= 1u && chunk <= 4u);
    uint32_t cursor = 0u;
    uint32_t prev_hi = 0u;
    uint32_t total = 0u;
    for (uint32_t s = 0u; s < 8u; ++s) {
        uint32_t lo = 0u, hi = 0u;
        int32_t got = kont_oh_par_claim_range(&cursor, count, chunk, &lo, &hi);
        if (got) {
            assert(lo == prev_hi); /* zero skip AND zero overlap! */
            assert(lo < hi && hi <= count);
            total += (hi - lo);
            prev_hi = hi;
        } else {
            assert(lo == count && hi == count);
        }
    }
    assert(prev_hi == count);
    assert(total == count);
}

static void check_adaptive_workers(void) {
    uint32_t count = nondet_u32();
    uint32_t blen = nondet_u32();
    uint32_t press = nondet_u32();
    uint32_t maxw = nondet_u32();
    __CPROVER_assume(count <= 256u && blen <= 1048576u && press <= 100u && maxw <= 16u);
    uint32_t w = kont_oh_par_choose_workers(count, blen, press, maxw);
    assert(w >= 1u);
    if (press >= KONT_OH_PRESSURE_HIGH_PCT) {
        assert(w == 1u);
    }
    if (press >= KONT_OH_PRESSURE_MED_PCT) {
        assert(w <= 4u);
    }
    if (count < 2u || maxw < 2u || (uint64_t)count * (uint64_t)blen < KONT_OH_PAR_MIN_BYTES) {
        assert(w == 1u);
    }
    if (count >= 1u && maxw >= 1u) {
        uint32_t m = (count < maxw) ? count : maxw;
        assert(w <= m);
    }
}

static void check_merkle_binary_search(void) {
    uint32_t count = nondet_u32();
    uint32_t div = nondet_u32();
    uint32_t flip_pos = nondet_u32();
    __CPROVER_assume(count <= 8u);
    __CPROVER_assume(div <= count);
    __CPROVER_assume(flip_pos < KONT_MKV_HASH_BYTES);
    uint8_t a[8 * KONT_MKV_HASH_BYTES] = {0};
    uint8_t b[8 * KONT_MKV_HASH_BYTES] = {0};
    for (uint32_t i = 0u; i < 8u; ++i) {
        if (i >= div && i < count) {
            b[i * KONT_MKV_HASH_BYTES + flip_pos] = 0x5Au;
        }
    }
    uint32_t got = kont_merkle_kv_first_divergence(a, b, count);
    assert(got == div);
    /* Anti-negative-ROI prompt probe gate. */
    uint32_t toks = nondet_u32();
    assert(kont_merkle_kv_should_probe(toks) == ((toks >= KONT_MKV_MIN_PROBE_TOKENS) ? 1 : 0));
}

static void check_bitemporal_retraction(void) {
    uint64_t kts[5];
    uint32_t zones[5];
    uint64_t max_kt = nondet_u64();
    uint64_t dmask = nondet_u64();
    uint32_t count = nondet_u32();
    __CPROVER_assume(count <= 5u);
    for (uint32_t i = 0u; i < count; ++i) {
        kts[i] = nondet_u64();
        zones[i] = nondet_u32();
    }
    uint32_t p = kont_merkle_kv_valid_prefix_len(kts, zones, count, max_kt, dmask);
    assert(p <= count);
    for (uint32_t j = 0u; j < p; ++j) {
        assert(kts[j] <= max_kt);
        if (zones[j] < 64u) {
            assert((dmask & (1ULL << zones[j])) == 0ULL);
        }
    }
    if (p < count) {
        int stale = (kts[p] > max_kt);
        int dirty = (zones[p] < 64u && (dmask & (1ULL << zones[p])) != 0ULL);
        assert(stale || dirty);
    }
}

int main(void) {
    check_worksteal_cursor();
    check_adaptive_workers();
    check_merkle_binary_search();
    check_bitemporal_retraction();
    return 0;
}
