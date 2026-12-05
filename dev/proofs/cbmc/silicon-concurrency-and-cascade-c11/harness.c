/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 `--z3` bounded model-checking harness for Round 13:
 *   - M1: Boehm C11 Seqlock snapshot consistency & 128B cacheline alignment
 *   - M3a: Apple Silicon asymmetric P/E-core & L2-cluster worker budgeting
 *   - M2 (H21): Byte-DFA x H19 single-wave draft compaction & 0-ULP verify
 *   - H22: Unified 4-stage actor request cascade precedence
 *
 * 8 Negative Mutants (every single one must exit rc=10):
 *   1. MUTANT_SEQLOCK_ALLOW_ODD
 *   2. MUTANT_SEQLOCK_IGNORE_MISMATCH
 *   3. MUTANT_LANE_HOT_SPILL_ECORE
 *   4. MUTANT_LANE_IGNORE_L2_CLUSTER
 *   5. MUTANT_LANE_BG_STEAL_PCORE
 *   6. MUTANT_H21_ALLOW_OVER_63
 *   7. MUTANT_H21_VERIFY_SKIP_MISMATCH
 *   8. MUTANT_H22_INVERT_ORDER
 */

#include "../../../../csrc/include/kont_silicon_concurrency.h"
#include <assert.h>

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);
extern int32_t  nondet_s32(void);

int main(void) {
    /* 1. M1: Seqlock snapshot consistency & odd-writer rejection */
    uint64_t s0 = nondet_u64();
    uint64_t s1 = nondet_u64();
    int32_t ok = kont_seqlock_snapshot_valid(s0, s1);
    if (ok) {
        assert((s0 & 1ULL) == 0ULL);
        assert(s0 == s1);
    }
    if ((s0 & 1ULL) == 1ULL) {
        assert(ok == 0);
    }
    if (s0 != s1) {
        assert(ok == 0);
    }

    /* 2. M1: 128B cacheline & 16KiB page alignment */
    uint64_t sz = nondet_u64();
    __CPROVER_assume(sz <= 1048576ULL);
    uint64_t a128 = kont_silicon_align_up(sz, 128ULL);
    uint64_t a16k = kont_silicon_align_up(sz, 16384ULL);
    assert(a128 >= sz && (a128 % 128ULL) == 0ULL);
    assert(a16k >= sz && (a16k % 16384ULL) == 0ULL);

    /* 3. M3a: Apple M2 Pro asymmetric topology (2x4 P-cores 16MiB L2 + 4 E-cores 4MiB L2) */
    kont_silicon_topo_t topo = {
        .total_cores = 12u,
        .p_cores = 8u,
        .e_cores = 4u,
        .p_cpus_per_l2 = 4u,
        .e_cpus_per_l2 = 4u,
        .cacheline_bytes = 128u,
        .page_bytes = 16384u,
        .reserved = 0u,
        .p_l2_bytes = 16777216ULL,
        .e_l2_bytes = 4194304ULL,
        .p_l1d_bytes = 131072ULL,
        .e_l1d_bytes = 65536ULL,
        .unified_mem_bytes = 34359738368ULL
    };
    uint32_t want = nondet_u32();
    uint64_t wb = nondet_u64();
    __CPROVER_assume(want <= 64u);
    uint32_t wh = kont_silicon_choose_lane_workers(&topo, KONT_LANE_HOT_P_CORE, want, wb);
    assert(wh >= 1u && wh <= topo.p_cores);
    if (want >= 1u && want <= 8u && wb >= 1ULL && wb <= topo.p_l2_bytes) {
        assert(wh <= topo.p_cpus_per_l2);
    }
    uint32_t wbg = kont_silicon_choose_lane_workers(&topo, KONT_LANE_BG_E_CORE, want, wb);
    assert(wbg >= 1u && wbg <= topo.e_cores);
    uint32_t wall = kont_silicon_choose_lane_workers(&topo, KONT_LANE_ALL_ASYNC, want, wb);
    assert(wall >= 1u && wall <= topo.total_cores);

    /* 4. M2 (H21): Single-wave compaction cap <= 63, forced prefix & 0-ULP verify */
    uint32_t forced[4] = {10u, 20u, 30u, 40u};
    uint32_t memo[4]   = {50u, 60u, 70u, 80u};
    uint32_t wave[8]   = {0};
    uint32_t nf = nondet_u32();
    uint32_t nm = nondet_u32();
    uint32_t mw = nondet_u32();
    __CPROVER_assume(nf <= 4u && nm <= 4u && mw <= 128u);
    /* Test symbolic cap directly when passing big counts with NULL out_wave */
    kont_h21_compact_plan_t big_p = kont_h21_compact_draft(forced, 40u, memo, 40u, mw, NULL);
    assert(big_p.wave_len <= KONT_SILICON_MAX_WAVE_DRAFT);
    assert(big_p.wave_len == big_p.forced_count + big_p.memo_count);

    kont_h21_compact_plan_t p = kont_h21_compact_draft(forced, nf, memo, nm, 8u, wave);
    assert(p.wave_len == nf + nm);
    assert(p.forced_count == nf && p.memo_count == nm);
    uint32_t tgt[8];
    for (uint32_t i = 0u; i < 8u; ++i) {
        tgt[i] = (i < nf) ? forced[i] : nondet_u32();
    }
    uint32_t acc = kont_h21_verify_compacted(wave, tgt, p.wave_len);
    assert(acc >= nf && acc <= p.wave_len);
    for (uint32_t i = 0u; i < acc; ++i) {
        assert(wave[i] == tgt[i]);
    }
    if (acc < p.wave_len) {
        assert(wave[acc] != tgt[acc]);
    }

    /* 5. H22: 4-Stage Cascade exact precedence */
    int32_t sfe = nondet_s32() ? 1 : 0;
    int32_t sfh = nondet_s32() ? 1 : 0;
    uint32_t ma = nondet_u32();
    uint32_t pt = nondet_u32();
    uint32_t pm = nondet_u32();
    uint32_t qd = nondet_u32();
    uint32_t stg = kont_h22_select_cascade_stage(sfe, sfh, ma, pt, pm, qd);
    if (sfe && sfh) {
        assert(stg == KONT_CASCADE_SINGLE_FLIGHT);
    } else if (ma > 0u) {
        assert(stg == KONT_CASCADE_MEMO_GRAFT);
    } else if (pt >= KONT_SILICON_MIN_PROBE_TOKENS && pm > 0u) {
        assert(stg == KONT_CASCADE_PREFIX_ROUTE);
    } else if (qd >= KONT_SILICON_MIN_STEAL_DEPTH) {
        assert(stg == KONT_CASCADE_BRANCH_STEAL);
    } else {
        assert(stg == KONT_CASCADE_LOCAL_EXEC);
    }
    return 0;
}
