/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & 8-Mutant Red-Team Suite for `REQ-EMMU-38..39`:
 *   - `kont_apple_vpt_bucket_for_count` & `kont_apple_vpt_gemv_m4_ok`
 *   - `kont_emmu_guard_budget_ok`, `kont_emmu_guard_wired_admit_ok`,
 *     & `kont_emmu_guard_evaluate` (fail-closed overflow-safe circuit-breaker)
 */

#include <assert.h>
#include <stdint.h>

#include "kont_emmu_residency_guard.h"
#include "platform/apple_silicon.h"

uint32_t nondet_u32(void);
uint64_t nondet_u64(void);

int main(void) {
    /* 1. Exact 5-bucket partition for every count `0..70` */
    uint32_t c = nondet_u32();
    __CPROVER_assume(c <= 70u);
    uint32_t b = kont_apple_vpt_bucket_for_count(c);
#ifdef MUTANT_1_WRONG_GEMV_BUCKET_LIMIT
    if (c == 4u) b = 1u; /* Red-team mutant: misroutes M=4 out of GEMV bucket! */
#endif
    if (c == 0u || c > 64u) {
        assert(b == KONT_APPLE_VPT_BUCKET_COUNT);
    } else if (c <= 4u) {
        assert(b == KONT_APPLE_VPT_BUCKET_GEMV_M4);
    } else if (c <= 8u) {
        assert(b == KONT_APPLE_VPT_BUCKET_AMX_M8);
    } else if (c <= 16u) {
        assert(b == KONT_APPLE_VPT_BUCKET_AMX_M16);
    } else if (c <= 32u) {
        assert(b == KONT_APPLE_VPT_BUCKET_AMX_M32);
    } else {
        assert(b == KONT_APPLE_VPT_BUCKET_AMX_M64);
    }

    /* 2. Streaming GEMV `M1..4` dimension & SRAM contract */
    uint32_t h = nondet_u32();
    uint32_t f = nondet_u32();
    uint32_t sg = nondet_u32();
    __CPROVER_assume(h <= 8192u && f <= 4096u && sg <= 16u);
    int gok = kont_apple_vpt_gemv_m4_ok(h, f, sg);
#ifdef MUTANT_2_ALLOW_UNALIGNED_GEMV_DIM
    if (h == 2048u && f == 700u && sg == 4u) gok = 1;
#endif
    if (gok) {
        assert(sg == 4u);
        assert(h > 0u && (h % 64u) == 0u);
        assert(f > 0u && (f % 64u) == 0u);
        assert(KONT_APPLE_VPT_GEMV_SRAM_BYTES <= KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES);
    }
    /* Both representative model shapes (2048x512 and 2816x704) MUST be admitted! */
    assert(kont_apple_vpt_gemv_m4_ok(2048u, 512u, 4u) == 1);
    assert(kont_apple_vpt_gemv_m4_ok(2816u, 704u, 4u) == 1);

    /* 3. Wired-stratum multi-model budget & overflow-safe arithmetic */
    kont_residency_pressure_budget_t bud;
    bud.host_ram_bytes        = 32ULL * 1024ULL * 1024ULL * 1024ULL;
    bud.gpu_working_set_bytes = 25559ULL * 1024ULL * 1024ULL; /* ~24.96 GiB */
    bud.wave_bw_budget_bytes  = 6ULL * 1024ULL * 1024ULL * 1024ULL;
    bud.rss_watermark_bps     = 8000u;
    bud.wired_ceiling_bps     = 8000u;
    bud.scatter_ratio_bps     = 4000u;
    bud.pagein_trip_pages     = 16384ULL;
    bud.majflt_trip_count     = 64ULL;
    assert(kont_emmu_guard_budget_ok(&bud) == 1);

    /* 3A. Invalid zero-ram budget MUST fail closed */
    kont_residency_pressure_budget_t bad_bud = bud;
    bad_bud.host_ram_bytes = 0ULL;
    int bad_ok = kont_emmu_guard_budget_ok(&bad_bud);
#ifdef MUTANT_3_ACCEPT_ZERO_HOST_RAM
    bad_ok = 1;
#endif
    assert(bad_ok == 0);

    /* 3B. Overflowing self_wired + peer_wired MUST NOT wrap around and admit! */
    uint64_t ovf_a = UINT64_MAX - 4096ULL;
    uint64_t ovf_b = 8192ULL;
    int ovf_admit = kont_emmu_guard_wired_admit_ok(&bud, ovf_a, ovf_b);
#ifdef MUTANT_4_UNCHECKED_WIRED_OVERFLOW
    uint64_t wrap_sum = ovf_a + ovf_b;
    ovf_admit = (wrap_sum <= kont_guard_scale_bps(bud.gpu_working_set_bytes, bud.wired_ceiling_bps)) ? 1 : 0;
#endif
    assert(ovf_admit == 0);

    /* 4. Adversarial guard evaluation across symbolic telemetry */
    kont_residency_wave_telemetry_t tel;
    tel.unique_experts       = nondet_u32();
    tel.total_experts        = nondet_u32();
    tel.estimated_wave_bytes = nondet_u64();
    tel.self_wired_bytes     = nondet_u64();
    tel.peer_wired_bytes     = nondet_u64();
    tel.active_rss_bytes     = nondet_u64();
    tel.delta_pageins        = nondet_u64();
    tel.delta_majflt         = nondet_u64();
    __CPROVER_assume(tel.total_experts > 0u && tel.total_experts <= 16384u);
    __CPROVER_assume(tel.unique_experts <= tel.total_experts);

    kont_residency_guard_decision_t dec;
    int rc = kont_emmu_guard_evaluate(&bud, &tel, &dec);
    assert(rc == 0);

#ifdef MUTANT_5_SKIP_Q2_ON_HIGH_SCATTER
    if (dec.scatter_bps >= bud.scatter_ratio_bps) dec.actions_mask &= ~KONT_GUARD_ACT_DEMOTE_COLD_Q2;
#endif
#ifdef MUTANT_6_SKIP_BREAKER_ON_WIRED_BREACH
    if (dec.combined_wired_bytes > dec.wired_ceiling_bytes) {
        dec.actions_mask &= ~KONT_GUARD_ACT_TRIP_CIRCUIT_BREAKER;
        dec.admit_without_shed = 1;
    }
#endif
#ifdef MUTANT_7_SKIP_BREAKER_ON_PAGEIN_STORM
    if (tel.delta_pageins >= bud.pagein_trip_pages) {
        dec.actions_mask &= ~KONT_GUARD_ACT_TRIP_CIRCUIT_BREAKER;
        dec.admit_without_shed = 1;
    }
#endif
#ifdef MUTANT_8_SKIP_RECLAIM_ON_RSS_WATERMARK
    if (kont_guard_sat_add_u64(tel.active_rss_bytes, tel.estimated_wave_bytes) > dec.rss_ceiling_bytes) {
        dec.actions_mask &= ~KONT_GUARD_ACT_RECLAIM_INACTIVE_PAGES;
    }
#endif

    /* Formal Postconditions */
    if (dec.scatter_bps >= bud.scatter_ratio_bps) {
        assert((dec.actions_mask & KONT_GUARD_ACT_DEMOTE_COLD_Q2) != 0u);
    }
    if (kont_guard_sat_add_u64(tel.active_rss_bytes, tel.estimated_wave_bytes) > dec.rss_ceiling_bytes) {
        assert((dec.actions_mask & KONT_GUARD_ACT_RECLAIM_INACTIVE_PAGES) != 0u);
        assert((dec.actions_mask & KONT_GUARD_ACT_DEMOTE_COLD_Q2) != 0u);
    }
    if (dec.combined_wired_bytes > dec.wired_ceiling_bytes) {
        assert((dec.actions_mask & KONT_GUARD_ACT_TRIP_CIRCUIT_BREAKER) != 0u);
        assert(dec.admit_without_shed == 0);
    }
    if (tel.delta_pageins >= bud.pagein_trip_pages || tel.delta_majflt >= bud.majflt_trip_count) {
        assert((dec.actions_mask & KONT_GUARD_ACT_TRIP_CIRCUIT_BREAKER) != 0u);
        assert(dec.admit_without_shed == 0);
    }
    if ((dec.actions_mask & KONT_GUARD_ACT_TRIP_CIRCUIT_BREAKER) != 0u) {
        assert(dec.admit_without_shed == 0);
    }

    return 0;
}
