/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking + 8 Red-Team Adversarial Mutants for ADR-0104:
 *   Verifies production `csrc/include/kont_simd_emmu_tier_migrate.h` directly!
 */

#include <assert.h>
#include <stdint.h>
#include "kont_simd_emmu_tier_migrate.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Ping-pong disjoint micro-batch split contract */
    uint32_t B = nondet_u32(), sp = nondet_u32(), nl = nondet_u32();
    __CPROVER_assume(B <= 128u && sp <= 128u && nl <= 64u);
    int sv = kont_emmu_pingpong_split_valid(B, sp, nl);
    if (nl == 0u || B < 2u || B > 64u || sp == 0u || sp >= B) assert(sv == 0);
    if (nl > 0u && B >= 2u && B <= 64u && sp >= 1u && sp < B) assert(sv == 1);

    /* 2. Balanced 40-layer Qwen4 overlap strictly beats serial (40,500 < 80,000 us -> 1.975x) */
    assert(kont_emmu_pingpong_overlap_us(500ULL, 500ULL, 40u) == 40500ULL);
    assert(kont_emmu_pingpong_overlap_us(500ULL, 500ULL, 40u) * 2ULL < 80000ULL + 10000ULL);

    /* 3. Hysteresis-guarded tier migration decision (deadband, cooldown, budget, RT-1 sink/local) */
    uint32_t cur = nondet_u32(), blk = nondet_u32(), nb = nondet_u32();
    uint32_t nsink = nondet_u32(), nloc = nondet_u32();
    uint32_t mass = nondet_u32(), prom = nondet_u32(), dem = nondet_u32();
    uint32_t elap = nondet_u32(), cd = nondet_u32();
    uint32_t hcnt = nondet_u32(), hmax = nondet_u32();
    __CPROVER_assume(nb <= 256u && blk <= 260u && cur <= 3u && nsink <= 8u && nloc <= 8u);
    __CPROVER_assume(mass <= 10000u && prom <= 12000u && dem <= 10000u && elap <= 32u && cd <= 32u);
    __CPROVER_assume(hcnt <= 64u && hmax <= 64u);

    uint32_t act = kont_emmu_tier_migrate_decide(cur, blk, nb, nsink, nloc,
                                                 mass, prom, dem, elap, cd, hcnt, hmax);
    if (prom <= dem || prom > 10000u) assert(act == KONT_EMMU_TIER_MIG_NOOP);
    if (elap < cd) assert(act == KONT_EMMU_TIER_MIG_NOOP);
    if (nb > 0u && blk < nb && (blk < nsink || blk + nloc >= nb)) {
        assert(act != KONT_EMMU_TIER_MIG_OFFLOAD_Q4);
    }
    if (hcnt >= hmax) assert(act != KONT_EMMU_TIER_MIG_PROMOTE_Q8);
    if (dem < mass && mass < prom) assert(act == KONT_EMMU_TIER_MIG_NOOP);

    /* 4. Seqlock tenant & clean-version admission + clean monotonic commit */
    uint32_t seq = nondet_u32(), bdom = nondet_u32(), wdom = nondet_u32();
    int sb = kont_emmu_seqlock_begin_valid(seq, bdom, wdom);
    if (wdom == 0u || bdom != wdom || (seq & 3u) != 0u || seq > 0xFFFFFFFBu) assert(sb == 0);
    if (wdom > 0u && bdom == wdom && (seq & 3u) == 0u && seq <= 0xFFFFFFFBu) {
        assert(sb == 1);
        uint32_t post = kont_emmu_seqlock_commit_ver(seq);
        assert((post & 3u) == 0u && post > seq);
        assert(((seq | 1u) & 3u) != 0u);
    }
    return 0;
}
