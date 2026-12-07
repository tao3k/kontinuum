/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC Formal Verification & 8-Mutant Red-Team Suite for ADR-0112:
 *   Adaptive Merkle-Pyramid Crossover x Online Residual-Convergence Depth-Skip
 *   x Zero-Spill Paired-AMX x Compact FP16 Pipe x Stage-0 Context Ceiling.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check --div-by-zero-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUT_BYPASS_AUDIT_FLAT MUT_BYPASS_ADAPTIVE_CROSSOVER MUT_BYPASS_PINNED_FLOOR MUT_BYPASS_AUDIT_CONV_LOCK MUT_BYPASS_AUDIT_Q2_LOCK MUT_ALLOW_COMPACT_WITHOUT_ZEROSPILL MUT_BYPASS_SPINE_CONV_SKIP MUT_BYPASS_PRESSURE_STAGE0
 */
#include <assert.h>
#include <stdint.h>
#include "kont_emmu_convergence_zerospill_bridge.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Adaptive Merkle-Pyramid Crossover Governor */
    uint32_t b_uniq       = nondet_u32();
    uint32_t min_pyr_b    = nondet_u32();
    uint32_t enable_adapt = nondet_u32() & 1u;
    uint32_t layer_count  = nondet_u32();
    uint32_t shallow_l    = nondet_u32();
    uint32_t mid_end_l    = nondet_u32();
    uint32_t min_surv     = nondet_u32();
    uint32_t sink         = nondet_u32();
    uint32_t tail         = nondet_u32();
    uint32_t prot         = nondet_u32();
    uint32_t audit_exact  = nondet_u32() & 1u;

    __CPROVER_assume(b_uniq >= 1u && b_uniq <= 2048u);
    __CPROVER_assume(min_pyr_b >= 256u && min_pyr_b <= 1024u);
    __CPROVER_assume(layer_count >= 1u && layer_count <= 4u);
    __CPROVER_assume(shallow_l <= 2u && mid_end_l >= shallow_l && mid_end_l <= 4u);
    __CPROVER_assume(min_surv >= 2500u && min_surv <= 10000u);
    __CPROVER_assume(sink <= 16u && tail <= 16u && prot <= 16u);
    __CPROVER_assume(sink + tail + prot <= b_uniq);

    uint32_t lt[4] = {0u, 0u, 0u, 0u};
    uint32_t pyr_active = 0u;
    int32_t ok_sched = kont_czw_build_adaptive_schedule(
        b_uniq, min_pyr_b, enable_adapt, layer_count, shallow_l, mid_end_l,
        min_surv, sink, tail, prot, audit_exact, lt, &pyr_active);

#ifdef MUT_BYPASS_AUDIT_FLAT
    if (audit_exact != 0u && layer_count > 1u) { lt[layer_count - 1u] = b_uniq - 1u; pyr_active = 1u; }
#endif
#ifdef MUT_BYPASS_ADAPTIVE_CROSSOVER
    if (audit_exact == 0u && enable_adapt != 0u && b_uniq < min_pyr_b && layer_count > 1u) {
        lt[layer_count - 1u] = (b_uniq > 1u) ? (b_uniq - 1u) : b_uniq;
        pyr_active = 1u;
    }
#endif
#ifdef MUT_BYPASS_PINNED_FLOOR
    if (ok_sched && (sink + tail + prot) > 0u) { lt[layer_count - 1u] = (sink + tail + prot) - 1u; }
#endif

    if (ok_sched) {
        uint32_t pinned = sink + tail + prot;
        for (uint32_t l = 0u; l < layer_count; ++l) {
            assert(lt[l] <= b_uniq);
            assert(lt[l] >= pinned);
            if (l > 0u) assert(lt[l] <= lt[l - 1u]);
            if (audit_exact != 0u) assert(lt[l] == b_uniq);
            if (enable_adapt != 0u && b_uniq < min_pyr_b) assert(lt[l] == b_uniq);
        }
        if (audit_exact != 0u) assert(pyr_active == 0u);
        if (enable_adapt != 0u && b_uniq < min_pyr_b) assert(pyr_active == 0u);
    }

    /* 2. Compositional 11-Lever Execution Plan & Audit-Exact Total Closure */
    uint32_t hdim    = (nondet_u32() & 1u) ? 512u : 256u;
    uint32_t fdim    = (nondet_u32() & 1u) ? 256u : 512u;
    uint32_t dom     = nondet_u32() & 3u;
    uint32_t n_waves = 1u + (nondet_u32() & 3u);
    uint32_t n_banks = 2u + (nondet_u32() % 3u);
    uint32_t plvl    = nondet_u32() & 3u;
    uint32_t flags   = (nondet_u32() & 0x1FFu);
    uint32_t req_tau = (nondet_u32() % 5001u);
    uint32_t req_str = 1u + (nondet_u32() % 3u);
    uint32_t req_q2  = nondet_u32() & 1u;

    kont_czw_exec_plan_t plan;
    int32_t ok_plan = kont_czw_plan_execution(
        b_uniq, layer_count, hdim, fdim, dom, n_waves, n_banks, 64u,
        8192u, 2048u, plvl, flags, req_tau, req_str, req_q2,
        16384u, 6000u, &plan);

#ifdef MUT_BYPASS_AUDIT_CONV_LOCK
    if (ok_plan && (flags & KONT_CZW_FLAG_AUDIT_EXACT)) plan.eff_conv_tau_bps = 2500u;
#endif
#ifdef MUT_BYPASS_AUDIT_Q2_LOCK
    if (ok_plan && (flags & KONT_CZW_FLAG_AUDIT_EXACT)) plan.use_q2_cold = 1u;
#endif
#ifdef MUT_ALLOW_COMPACT_WITHOUT_ZEROSPILL
    if (ok_plan && plan.use_par_zerospill == 0u) plan.use_compact_act = 1u;
#endif
#ifdef MUT_BYPASS_PRESSURE_STAGE0
    if (ok_plan && plvl >= 2u) plan.stage0_tier = KONT_CTX_CEIL_TIER_LOW_POWER_CPU;
#endif

    if (ok_plan) {
        assert(dom > 0u);
        if (flags & KONT_CZW_FLAG_AUDIT_EXACT) {
            assert(plan.eff_conv_tau_bps == 0u);
            assert(plan.use_q2_cold == 0u);
        }
        if (plan.use_compact_act != 0u) {
            assert(plan.use_par_zerospill != 0u);
        }
        if (plvl >= 2u) {
            assert(plan.eff_inflight_banks == 1u);
            assert(plan.stage0_tier == KONT_CTX_CEIL_TIER_GPU_ATTN_OFFLOAD);
        }
    }

    /* 3. Closed-Loop Spine-Immune Convergence Depth-Skip */
    kont_conv_depth_skip_policy_t cpol = { 2500u, 2u, 0u, 1u };
    uint32_t is_spine = 1u;
    uint32_t ratio = nondet_u32() % 2500u;
    uint32_t skip_spine = kont_conv_depth_skip_admit(&cpol, 3u, is_spine, ratio, 0u);
#ifdef MUT_BYPASS_SPINE_CONV_SKIP
    skip_spine = 1u;
#endif
    assert(skip_spine == 0u);
    assert(kont_conv_depth_skip_admit(&cpol, 0u, 0u, ratio, 0u) == 0u);
    assert(kont_conv_depth_skip_admit(&cpol, 3u, 0u, ratio, 2u) == 0u);
    return 0;
}
