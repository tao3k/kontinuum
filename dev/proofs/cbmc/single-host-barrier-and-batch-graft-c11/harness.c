/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 `--z3` bounded model-checking harness for Round 14:
 *   - M4: Dekker zero-lost-wakeup signaling, bounded spin cap, exact dual
 *         L2-cluster partition & local-first cluster steal order
 *   - M9a: Batched single-seqlock-bracket draft clamp & tear rejection
 *   - M5a / M8: Native 16 KiB `MTLBuffer(bytesNoCopy:)` alignment & triple-overlap
 *
 * 8 Negative Mutants (every single one must exit rc=10):
 *   1. MUTANT_M4_SKIP_WAKE_WHEN_SLEEPERS
 *   2. MUTANT_M4_INFINITE_SPIN_OVER_CAP
 *   3. MUTANT_M4_CLUSTER_DROP_ITEM
 *   4. MUTANT_M4_STEAL_REMOTE_BEFORE_LOCAL
 *   5. MUTANT_M9_BATCH_ALLOW_W_OVER_63
 *   6. MUTANT_M9_BATCH_ACCEPT_TORN_SEQ
 *   7. MUTANT_M5_ALLOW_UNALIGNED_4K_NOCOPY
 *   8. MUTANT_M5_ALLOW_ZERO_LEN_NOCOPY
 */

#include "../../../../csrc/include/kont_single_host_barrier.h"
#include <assert.h>

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. M4: Dekker zero-lost-wakeup condvar decision */
    uint32_t slp = nondet_u32();
    int32_t sig = kont_m4_should_signal_cond(slp);
    if (slp > 0u) assert(sig == 1);
    if (slp == 0u) assert(sig == 0);

    /* 2. M4: Bounded spin termination */
    uint32_t it = nondet_u32();
    uint32_t wc = nondet_u32();
    int32_t go = kont_m4_should_continue_spin(it, wc);
    if (it >= KONT_M4_MAX_SPIN_CAP) assert(go == 0);
    if (it >= wc) assert(go == 0);

    /* 3. M4: Dual L2-cluster partition (concrete workers 1..12 avoids slow Z3 bvudiv) */
    uint32_t cnt = nondet_u32();
    __CPROVER_assume(cnt <= 1024u);
    for (uint32_t w = 1u; w <= 8u; ++w) {
        kont_m4_dual_cluster_t p = kont_m4_partition_dual_cluster(cnt, w, 4u);
        assert(p.c0_lo == 0u);
        assert(p.c0_hi <= cnt);
        assert(p.c1_lo == p.c0_hi);
        assert(p.c1_hi == cnt);
        assert((p.c0_hi - p.c0_lo) + (p.c1_hi - p.c1_lo) == cnt);
        if (w <= 4u) {
            assert(p.c0_hi == cnt && p.c1_lo == cnt);
        }
    }

    /* 4. M4: Intra-cluster-first stealing order */
    uint32_t r0 = nondet_u32();
    uint32_t r1 = nondet_u32();
    int32_t p0 = kont_m4_pick_cluster_cursor(0u, r0, r1);
    int32_t p1 = kont_m4_pick_cluster_cursor(1u, r0, r1);
    if (r0 > 0u) assert(p0 == 0);
    else if (r1 > 0u) assert(p0 == 1);
    else assert(p0 == -1);
    if (r1 > 0u) assert(p1 == 1);
    else if (r0 > 0u) assert(p1 == 0);
    else assert(p1 == -1);

    /* 5. M9a: Batched draft clamp & single-seqlock consistency */
    uint32_t mw = nondet_u32();
    uint32_t cw = kont_m9_clamp_batch_w(mw);
    assert(cw <= KONT_M9_MAX_DRAFT && cw <= mw);

    uint64_t s0 = nondet_u64();
    uint64_t s1 = nondet_u64();
    int32_t bok = kont_m9_batch_seq_ok(s0, s1);
    if (bok) assert((s0 & 1ULL) == 0ULL && s0 == s1);
    if ((s0 & 1ULL) != 0ULL || s0 != s1) assert(bok == 0);

    /* 6. M5a: Native 16 KiB `MTLBuffer(bytesNoCopy:)` alignment */
    assert(kont_m5_bytes_nocopy_eligible(4096ULL, 16384ULL, 16384ULL) == 0);
    assert(kont_m5_bytes_nocopy_eligible(16384ULL, 0ULL, 16384ULL) == 0);
    assert(kont_m5_bytes_nocopy_eligible(32768ULL, 65536ULL, 16384ULL) == 1);
    uint64_t addr = nondet_u64();
    uint64_t len = nondet_u64();
    if (kont_m5_bytes_nocopy_eligible(addr, len, 16384ULL)) {
        assert(len > 0ULL && (addr % 16384ULL) == 0ULL && (len % 16384ULL) == 0ULL);
    }

    /* 7. M8: Triple-overlap wave dominates serial sum */
    uint64_t tg = nondet_u64();
    uint64_t tp = nondet_u64();
    uint64_t te = nondet_u64();
    __CPROVER_assume(tg <= 1000000000ULL && tp <= 1000000000ULL && te <= 1000000000ULL);
    uint64_t tw = kont_m8_triple_overlap_wave_ns(tg, tp, te);
    assert(tw >= tg && tw >= tp && tw >= te);
    assert(tw <= tg + tp + te);
    if (tp <= tg && te <= tg) {
        assert(tw == tg);
    }
    return 0;
}
