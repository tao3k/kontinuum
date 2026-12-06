/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & 8 Red-Team Mutant Harness for REQ-EMMU-56..57
 * (`csrc/include/kont_emmu_fused_reduce_attn2.h` + `csrc/include/platform/apple_silicon.h`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_fused_reduce_attn2.h"
#include "platform/apple_silicon.h"

extern uint32_t nondet_uint(void);

int main(void) {
    /* 1. Fused Reduce + Next-RMSNorm safety contract */
    uint32_t cur_B   = nondet_uint();
    uint32_t next_B  = nondet_uint();
    uint32_t hdim    = nondet_uint();
    uint32_t top_k   = nondet_uint();
    uint32_t mut_in  = nondet_uint();
    int fused_ok = kont_gpu_fused_reduce_rmsnorm_ok(cur_B, next_B, hdim, top_k, mut_in);
#ifdef MUTANT_1_ALLOW_STEPDOWN_FUSION
    fused_ok = 1;
#endif
#ifdef MUTANT_2_ALLOW_INPLACE_MUTATION_FUSION
    if (cur_B == next_B && cur_B == 512u && hdim == 2048u && top_k == 8u) fused_ok = 1;
#endif
    if (fused_ok) {
        assert(cur_B > 0u && cur_B <= 512u);
        assert(cur_B == next_B);
        assert(mut_in == 0u);
        assert(hdim >= 256u && hdim <= 4096u && (hdim & 31u) == 0u);
        assert(top_k >= 1u && top_k <= 16u);
    }

    /* 2. Half-core M64 FP16-input Router SRAM & in-place output staging */
    uint32_t r_sram = kont_apple_router_m64_fp16_sram_bytes();
    uint32_t f_sram = kont_apple_fused_reduce_rmsnorm_sram_bytes();
#ifdef MUTANT_3_OVERFLOW_ROUTER_SRAM
    r_sram = 18432u;
#endif
    assert(r_sram == 13824u);
    assert(r_sram <= KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES);
    assert(f_sram == 160u);
    assert(f_sram <= KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES);
    assert(kont_apple_router_m64_fp16_ok(2048u, 8u) == 1);
    assert(kont_apple_router_m64_fp16_ok(2816u, 8u) == 1);
    assert(kont_apple_router_m64_fp16_ok(2048u, 4u) == 0);

    uint32_t rb = nondet_uint();
    uint32_t re = nondet_uint();
    uint32_t rh = nondet_uint();
    int r_ok = kont_gpu_router_m64_fp16_ok(rb, re, rh);
#ifdef MUTANT_4_ALLOW_UNALIGNED_ROUTER_K
    if (rb == 512u && re == 256u && rh == 96u) r_ok = 1;
#endif
    if (r_ok) {
        assert(rb >= 17u && rb <= 512u);
        assert(re >= 1u && re <= 512u);
        assert(rh >= 64u && (rh & 63u) == 0u);
    }

    /* 3. ATTN-2 Intensional Zero-Mask Predicate (DFS interval + 2-bit Dusa exclusion) */
    uint32_t q_in = nondet_uint(), q_out = nondet_uint(), q_d = nondet_uint();
    uint32_t k_in = nondet_uint(), k_out = nondet_uint(), k_d = nondet_uint();
    int vis = kont_attn2_intensional_visible(q_in, q_out, q_d, k_in, k_out, k_d);
#ifdef MUTANT_5_ALLOW_DUSA_BRANCH_CONFLICT
    if (q_in == 5u && q_out == 6u && k_in == 1u && k_out == 10u && q_d == 1u && k_d == 1u) vis = 1;
#endif
#ifdef MUTANT_6_ALLOW_MALFORMED_DFS_INTERVAL
    if (q_in == 8u && q_out == 4u && k_in == 1u && k_out == 10u && q_d == 0u && k_d == 0u) vis = 1;
#endif
    if (vis) {
        assert(q_in <= q_out && k_in <= k_out);
        assert(q_d <= 3u && k_d <= 3u);
        assert(k_in <= q_in && q_out <= k_out);
        assert((q_d & k_d) == 0u);
    }

    /* 4. Live OS VM Pressure classification & admission gate */
    uint32_t pct = nondet_uint();
    uint32_t role = nondet_uint();
    uint32_t lvl = kont_os_pressure_level_from_avail_pct(pct);
    int allow = kont_os_pressure_allows_role(lvl, role);
#ifdef MUTANT_7_ALLOW_ADMIT_UNDER_CRITICAL_PRESSURE
    if (pct < 15u && role == KONT_PRESSURE_ROLE_PRIMARY) allow = 1;
#endif
#ifdef MUTANT_8_ALLOW_AUX_UNDER_WARN_PRESSURE
    if (pct >= 15u && pct < 25u && role == KONT_PRESSURE_ROLE_AUX_DECISION) allow = 1;
#endif
    if (pct < 15u) {
        assert(lvl == KONT_OS_PRESSURE_CRITICAL);
        assert(allow == 0);
    } else if (pct < 25u) {
        assert(lvl == KONT_OS_PRESSURE_WARN);
        if (role == KONT_PRESSURE_ROLE_AUX_DECISION) assert(allow == 0);
    } else {
        assert(lvl == KONT_OS_PRESSURE_NOMINAL);
    }

    /* 5. Disjoint Stage-0 || Stage-2A/2B overlap safety */
    uint32_t fp = nondet_uint(), ig = nondet_uint(), ia = nondet_uint(), ad = nondet_uint();
    int ov_ok = kont_gpu_stage0_overlap_ok(fp, ig, ia, ad);
#ifdef MUTANT_9_ALLOW_ALIASED_STAGE0_OVERLAP
    if (fp == 1u && ig == 0u && ia == 1u && ad == 0u) ov_ok = 1;
#endif
    if (ov_ok) {
        assert(fp != 0u);
        assert(!(ig != 0u && ia != 0u));
        assert(ig != 0u || (ia != 0u && ad != 0u));
    }

    return 0;
}
