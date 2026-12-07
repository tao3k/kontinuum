/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC Formal Verification & 8-Mutant Red-Team Suite for ADR-0114:
 *   Adaptive Inline-vs-Async UMA Head Dispatch Governor, Closed-Loop Surgical
 *   CEGAR Escalation & Live Serving Wave Admission.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check --div-by-zero-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUT_BREAK_DOMINANCE_INLINE MUT_BREAK_DOMINANCE_ASYNC MUT_BYPASS_AUDIT_INLINE MUT_ALLOW_INFINITE_CEGAR MUT_BREAK_CEGAR_CONSERVATION MUT_BYPASS_AUDIT_Q4K_LOCK MUT_ADMIT_ZERO_TENANT MUT_ADMIT_CRITICAL_PRESSURE
 */
#include <assert.h>
#include <stdint.h>
#include "kont_emmu_adaptive_serving_governor.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Dominant Inline-vs-Async UMA Head Dispatch Governor */
    uint64_t gpu_us   = 1ULL + (uint64_t)(nondet_u32() & 16383u);
    uint64_t lmh_us   = (uint64_t)(nondet_u32() & 16383u);
    uint64_t spawn_us = (uint64_t)(nondet_u32() & 4095u);
    uint32_t audit    = nondet_u32() & 1u;

    kont_asg_head_dispatch_plan_t dplan;
    int32_t ok_d = kont_asg_select_head_dispatch_mode(gpu_us, lmh_us, spawn_us, audit, &dplan);
    assert(ok_d == 1);

#ifdef MUT_BREAK_DOMINANCE_INLINE
    if (audit == 0u) dplan.chosen_cost_us = dplan.inline_cost_us + 1ULL;
#endif
#ifdef MUT_BREAK_DOMINANCE_ASYNC
    if (audit == 0u) dplan.chosen_cost_us = dplan.async_cost_us + 1ULL;
#endif
#ifdef MUT_BYPASS_AUDIT_INLINE
    if (audit != 0u) dplan.dispatch_mode = KONT_ASG_MODE_ASYNC_OVERLAP;
#endif

    if (audit != 0u) {
        assert(dplan.dispatch_mode == KONT_ASG_MODE_INLINE);
        assert(dplan.chosen_cost_us == dplan.inline_cost_us);
    } else {
        assert(dplan.chosen_cost_us <= dplan.inline_cost_us);
        assert(dplan.chosen_cost_us <= dplan.async_cost_us);
        if (lmh_us <= spawn_us) assert(dplan.dispatch_mode == KONT_ASG_MODE_INLINE);
    }

    /* 2. Closed-Loop Surgical CEGAR Escalation Plan */
    uint32_t n_reqs = 1u + (nondet_u32() & 31u);
    uint32_t dirty  = nondet_u32() % (n_reqs + 1u);
    kont_asg_cegar_plan_t cplan;
    int32_t ok_c = kont_asg_plan_cegar_escalation(n_reqs, dirty, audit, 1u, &cplan);
    assert(ok_c == 1);

#ifdef MUT_ALLOW_INFINITE_CEGAR
    cplan.surgical_rounds = 3u;
#endif
#ifdef MUT_BREAK_CEGAR_CONSERVATION
    cplan.eff_clean_frozen = cplan.eff_clean_frozen + 1u;
#endif
#ifdef MUT_BYPASS_AUDIT_Q4K_LOCK
    if (audit != 0u) cplan.require_q4k_lock = 0u;
#endif

    assert(cplan.surgical_rounds <= 1u);
    assert(cplan.eff_dirty_count + cplan.eff_clean_frozen == n_reqs);
    if (audit != 0u) {
        assert(cplan.eff_dirty_count == n_reqs);
        assert(cplan.eff_clean_frozen == 0u);
        assert(cplan.require_q4k_lock == 1u);
    } else if (dirty == 0u) {
        assert(cplan.surgical_rounds == 0u);
        assert(cplan.require_q4k_lock == 0u);
    }

    /* 3. Multi-Session Serving Wave Admission Gate */
    uint32_t dom    = nondet_u32() & 3u;
    uint32_t seq    = 1u + (nondet_u32() & 63u);
    uint32_t vocab  = 1024u;
    uint32_t cand   = nondet_u32() & 255u;
    uint32_t avail  = nondet_u32() & 4095u;
    uint32_t plvl   = nondet_u32() & 3u;
    int32_t ok_a = kont_asg_session_wave_admit(dom, n_reqs, seq, vocab, cand, avail, 1024u, plvl);
#ifdef MUT_ADMIT_ZERO_TENANT
    if (dom == 0u) ok_a = 1;
#endif
#ifdef MUT_ADMIT_CRITICAL_PRESSURE
    if (plvl >= 3u) ok_a = 1;
#endif
    if (dom == 0u) assert(ok_a == 0);
    if (plvl >= 3u) assert(ok_a == 0);
    if (cand == 0u || avail < 1024u) assert(ok_a == 0);
    return 0;
}
