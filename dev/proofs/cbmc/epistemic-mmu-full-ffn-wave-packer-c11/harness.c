/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & 8-Mutant Red-Team Suite for `REQ-EMMU-42..43`:
 *   - `KONT_GPU_VPT_DTYPE_Q8_0` (`34 B / 32w`) & `kont_gpu_vpt_full_ffn_plan_ok`
 *   - `kont_wave_packer_can_admit` & `kont_wave_packer_build_plan` (starvation-free
 *     affinity wave packing)
 */

#include <assert.h>
#include <stdint.h>

#include "kont_emmu_gpu_vpt.h"
#include "kont_emmu_wave_packer.h"

int main(void) {
    /* 1. Native GGML Q8_0 (`34 B / 32w`) exact sizing & Full-FFN admissibility */
    uint64_t q8_bytes = 0ULL;
    assert(kont_gpu_vpt_dtype_tensor_bytes(512u, 2048u, KONT_GPU_VPT_DTYPE_Q8_0, &q8_bytes) == 1);
#ifdef MUTANT_1_WRONG_Q8_BLOCK_BYTES
    q8_bytes = 512ULL * 64ULL * 32ULL;
#endif
    assert(q8_bytes == 1114112ULL);

    assert(kont_gpu_vpt_full_ffn_plan_ok(64u, 256u, 8u, 2048u, 512u, 512u, KONT_GPU_VPT_DTYPE_Q8_0) == 1);
    assert(kont_gpu_vpt_full_ffn_plan_ok(64u, 128u, 8u, 2816u, 704u, 2112u, KONT_GPU_VPT_DTYPE_Q4_0) == 1);

    int bad_sh_dt = kont_gpu_vpt_full_ffn_plan_ok(64u, 256u, 8u, 2048u, 512u, 512u, 99u);
#ifdef MUTANT_2_ALLOW_INVALID_SHARED_DTYPE
    bad_sh_dt = 1;
#endif
    assert(bad_sh_dt == 0);

    int bad_sh_dim = kont_gpu_vpt_full_ffn_plan_ok(64u, 256u, 8u, 2048u, 512u, 500u, KONT_GPU_VPT_DTYPE_Q8_0);
#ifdef MUTANT_3_ALLOW_UNALIGNED_SHARED_DIM
    bad_sh_dim = 1;
#endif
    assert(bad_sh_dim == 0);

    /* 2. Wave Affinity Packer policy & starvation-free fairness invariants */
    kont_wave_packer_policy_t pol = { 64u, 12u, 4u };
    assert(kont_wave_packer_policy_ok(&pol) == 1);

    kont_wave_packer_policy_t bad_pol = { 64u, 12u, 0u }; /* max_defer == 0 invalid */
    int bad_pok = kont_wave_packer_policy_ok(&bad_pol);
#ifdef MUTANT_4_ALLOW_ZERO_DEFER_CEILING
    bad_pok = 1;
#endif
    assert(bad_pok == 0);

    /* 2A. Disjoint non-starving request exceeding max_union_bits MUST be deferred */
    kont_wave_packer_req_t disjoint_fresh = { 10u, 8u, 1u, 0x0000FFFF00000000ULL };
    int ff = 0;
    int adm_disjoint = kont_wave_packer_can_admit(&pol, 8u, 0x00000000000000FFULL, &disjoint_fresh, &ff);
#ifdef MUTANT_5_IGNORE_UNION_COHESION_LIMIT
    adm_disjoint = 1;
#endif
    assert(adm_disjoint == 0);

    /* 2B. Starving disjoint request (`wait_epochs == max_defer_epochs`) MUST force-admit! */
    kont_wave_packer_req_t disjoint_starve = { 11u, 8u, 4u, 0x0000FFFF00000000ULL };
    int adm_starve = kont_wave_packer_can_admit(&pol, 8u, 0x00000000000000FFULL, &disjoint_starve, &ff);
#ifdef MUTANT_6_STARVE_DISJOINT_REQUEST
    adm_starve = 0; ff = 0;
#endif
    assert(adm_starve == 1 && ff == 1);

    /* 2C. Request exceeding max_batch_tokens MUST fail even if starving! */
    kont_wave_packer_req_t oversized = { 12u, 16u, 10u, 0x1ULL };
    int adm_ovf = kont_wave_packer_can_admit(&pol, 56u, 0x1ULL, &oversized, &ff);
#ifdef MUTANT_7_OVERFLOW_WAVE_BATCH_CAP
    adm_ovf = 1;
#endif
    assert(adm_ovf == 0);

    /* 3. End-to-end greedy planner packs starving + cohesive cluster, deferring fresh outlier */
    kont_wave_packer_req_t q[4] = {
        { 1u, 16u, 0u, 0x00000000000000FFULL }, /* Cluster A (8 bits) */
        { 2u, 16u, 0u, 0x00000000000003FCULL }, /* Cluster A overlap (union = 10 bits <= 12) */
        { 3u, 16u, 0u, 0xFFFF000000000000ULL }, /* Fresh disjoint outlier (16 bits -> defer!) */
        { 4u,  8u, 4u, 0x0000000300000000ULL }  /* Starving request (2 bits -> MUST pick!) */
    };
    uint32_t sel[4] = {0};
    kont_wave_packer_plan_t plan = {0};
    assert(kont_wave_packer_build_plan(&pol, q, 4u, sel, 4u, &plan) == 0);
#ifdef MUTANT_8_DROP_STARVING_IN_PLANNER
    plan.forced_fair_count = 0u;
#endif
    assert(plan.forced_fair_count == 1u);
    assert(plan.total_tokens <= pol.max_batch_tokens);
    assert(sel[0] == 3u); /* Starving req #4 admitted first! */
    assert(plan.selected_count == 3u); /* Picked #4 (starving) + #1 + #2, deferred fresh outlier #3! */

    return 0;
}
