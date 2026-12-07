/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model-Checking & 14-Mutant Red-Team Harness for:
 *   - REQ-EMMU-82: Closed-Loop Convergence-Novelty Pyramidal Schedule Synthesis
 *   - REQ-EMMU-83: Shared-Gate Adaptive Token Compaction, Warmup-Safe
 *                  Non-Spine Router-Mass & Disjoint Compact-Bucket Energy Layout
 */

#include <assert.h>
#include <stdint.h>
#include "csrc/include/kont_emmu_conv_pyramid_gate_compact.h"

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

#ifndef MUTANT_ID
#define MUTANT_ID 0
#endif

int main(void) {
    /* ---- 1. REQ-EMMU-82: Symbolic Pyramid Schedule Synthesis ---- */
    kont_conv_pyramid_sched_cfg_t pcfg;
    uint32_t b_sel = nondet_u32() % 4u;
    pcfg.batch_tokens = (b_sel == 0u) ? 1024u : ((b_sel == 1u) ? 2048u : ((b_sel == 2u) ? 4096u : 512u));
    pcfg.layer_count = 1u + (nondet_u32() % 8u);
    pcfg.warmup_layers = 1u + (nondet_u32() % 2u);
    if (pcfg.warmup_layers > pcfg.layer_count) pcfg.warmup_layers = pcfg.layer_count;
    pcfg.target_retention_bps = 2500u + (nondet_u32() % 7501u);
    pcfg.sink_tokens = nondet_u32() % 65u;
    pcfg.local_tail_tokens = nondet_u32() % 129u;
    pcfg.spine_pinned_count = nondet_u32() % 257u;
    pcfg.align_quantum = (nondet_u32() & 1u) ? 64u : 256u;
    pcfg.prunable_mask = nondet_u64();
    pcfg.audit_exact = nondet_u32() & 1u;
    pcfg.use_conv_novelty = nondet_u32() & 1u;

    kont_conv_pyramid_schedule_t sch;
    int rc_p = kont_conv_pyramid_schedule_build(&pcfg, &sch);
    assert(rc_p == 0);

#if MUTANT_ID == 1
    /* M1: Break protected floor on terminal layer */
    if (sch.layer_tokens[sch.layer_count - 1u] > 0u) sch.layer_tokens[sch.layer_count - 1u] = 0u;
#elif MUTANT_ID == 2
    /* M2: Break monotonic non-increasing property */
    if (sch.layer_count >= 2u) sch.layer_tokens[1] = sch.layer_tokens[0] + 1u;
#elif MUTANT_ID == 3
    /* M3: Break audit-exact flat schedule lock */
    if (pcfg.audit_exact == 1u) sch.layer_tokens[sch.layer_count - 1u] = sch.protected_floor - 1u;
#elif MUTANT_ID == 4
    /* M4: Break warmup layer immunity */
    sch.layer_tokens[0] = pcfg.batch_tokens - 1u;
#elif MUTANT_ID == 5
    /* M5: Break non-prunable layer immunity */
    if (pcfg.layer_count >= 2u && (((pcfg.prunable_mask >> 1u) & 1ULL) == 0ULL)) {
        sch.layer_tokens[1] = sch.layer_tokens[0] - 1u;
    }
#endif

    assert(kont_conv_pyramid_schedule_verify(&pcfg, &sch) == 1);
    assert(sch.layer_tokens[0] == pcfg.batch_tokens);
    uint32_t pf_expect = pcfg.sink_tokens + pcfg.local_tail_tokens + pcfg.spine_pinned_count;
    assert(sch.protected_floor >= pf_expect);
    assert(sch.terminal_tokens >= sch.protected_floor);
    assert(sch.terminal_tokens <= pcfg.batch_tokens);
    if (pcfg.audit_exact == 1u) {
        assert(sch.terminal_tokens == pcfg.batch_tokens);
    }

    /* Fail-closed invalid retention (< 2500 bps) & overflow pinned rejection */
    kont_conv_pyramid_sched_cfg_t bad_p = pcfg;
    bad_p.target_retention_bps = 2499u;
    int rc_bad_ret = kont_conv_pyramid_schedule_build(&bad_p, &sch);
#if MUTANT_ID == 6
    rc_bad_ret = 0; /* M6: Bypass < 25% retention floor guard */
#endif
    assert(rc_bad_ret == -1);

    kont_conv_pyramid_sched_cfg_t bad_pin = pcfg;
    bad_pin.sink_tokens = pcfg.batch_tokens;
    bad_pin.local_tail_tokens = 1u;
    int rc_bad_pin = kont_conv_pyramid_schedule_build(&bad_pin, &sch);
#if MUTANT_ID == 7
    rc_bad_pin = 0; /* M7: Bypass pinned > batch guard */
#endif
    assert(rc_bad_pin == -1);

    /* ---- 2. REQ-EMMU-83: Shared-Gate Compaction & Warmup Router-Mass ---- */
    kont_sh_gate_warmup_cfg_t gcfg;
    gcfg.top_k = 4u + (nondet_u32() % 5u); /* 4..8 */
    gcfg.sh_gate_skip_tau_bps = nondet_u32() % (KONT_SH_GATE_MAX_SKIP_TAU_BPS + 1u);
    gcfg.warmup_mass_bps = (nondet_u32() & 1u) ? 0u : (KONT_WARMUP_RMASS_MIN_BPS + (nondet_u32() % 2001u));
    gcfg.warmup_k_floor = 4u;
    gcfg.enable_compact_bucket_blk_sparse = nondet_u32() & 1u;
    gcfg.audit_exact = nondet_u32() & 1u;

    uint32_t is_spine = nondet_u32() & 1u;
    uint32_t is_warm  = nondet_u32() & 1u;
    uint32_t conv_byp = nondet_u32() & 1u;
    uint32_t gate_bps = nondet_u32() % (KONT_CONV_PYR_BPS_SCALE + 1u);
    uint32_t act_sh   = nondet_u32() & 1u;

    kont_sh_gate_warmup_decision_t gdec;
    int rc_g = kont_sh_gate_warmup_eval(&gcfg, is_spine, is_warm, conv_byp, gate_bps, act_sh, &gdec);
    assert(rc_g == 0);

#if MUTANT_ID == 8
    /* M8: Skip Shared Expert on an AST Spine token */
    if (is_spine == 1u) gdec.exec_shared = 0u;
#elif MUTANT_ID == 9
    /* M9: Skip Shared Expert in Audit-Exact mode */
    if (gcfg.audit_exact == 1u) gdec.exec_shared = 0u;
#elif MUTANT_ID == 10
    /* M10: Prune warmup router mass on an AST Spine token */
    if (is_spine == 1u) gdec.effective_mass_bps = 8500u;
#elif MUTANT_ID == 11
    /* M11: Skip Shared Expert on a warmup layer */
    if (is_warm == 1u) gdec.exec_shared = 0u;
#endif

    if (is_spine == 1u) {
        assert(gdec.exec_shared == 1u);
        assert(gdec.effective_mass_bps == KONT_CONV_PYR_BPS_SCALE);
        assert(gdec.effective_k_floor == gcfg.top_k);
    }
    if (gcfg.audit_exact == 1u) {
        assert(gdec.exec_shared == 1u);
        assert(gdec.effective_mass_bps == KONT_CONV_PYR_BPS_SCALE);
        assert(gdec.effective_k_floor == gcfg.top_k);
    }
    if (is_warm == 1u) {
        assert(gdec.exec_shared == 1u);
        assert(gdec.effective_mass_bps >= KONT_WARMUP_RMASS_MIN_BPS);
        assert(gdec.effective_k_floor >= 4u && gdec.effective_k_floor <= gcfg.top_k);
    }

    /* Fail-closed invalid sh_gate_tau (> 5000) & invalid warmup_mass (< 8000) */
    kont_sh_gate_warmup_cfg_t bad_g = gcfg;
    bad_g.sh_gate_skip_tau_bps = 5001u;
    int rc_bad_tau = kont_sh_gate_warmup_eval(&bad_g, 0u, 0u, 0u, 1000u, 1u, &gdec);
#if MUTANT_ID == 12
    rc_bad_tau = 0; /* M12: Bypass sh_gate_skip_tau_bps <= 5000 bound */
#endif
    assert(rc_bad_tau == -1);

    kont_sh_gate_warmup_cfg_t bad_wm = gcfg;
    bad_wm.warmup_mass_bps = 7999u;
    int rc_bad_wm = kont_sh_gate_warmup_eval(&bad_wm, 0u, 1u, 0u, 5000u, 1u, &gdec);
#if MUTANT_ID == 13
    rc_bad_wm = 0; /* M13: Bypass warmup_mass_bps >= 8000 bound */
#endif
    assert(rc_bad_wm == -1);

    /* ---- 3. REQ-EMMU-83: Disjoint Compact-Bucket Energy Addressing ---- */
    uint32_t b1 = 2u + (nondet_u32() % 3u); /* 2, 3, 4 */
    uint32_t b2 = 2u + (nondet_u32() % 3u);
    uint32_t g1 = nondet_u32() % 512u;
    uint32_t g2 = nondet_u32() % 512u;
    uint32_t s1 = 0u, s2 = 0u;
    assert(kont_compact_bucket_energy_slot(b1, g1, KONT_COMPACT_BLK_ENERGY_TOTAL_SLOTS, &s1) == 0);
    assert(kont_compact_bucket_energy_slot(b2, g2, KONT_COMPACT_BLK_ENERGY_TOTAL_SLOTS, &s2) == 0);
#if MUTANT_ID == 14
    /* M14: Force cross-bucket aliasing between b2 and b3 */
    if (b1 == 2u && b2 == 3u) s1 = s2;
#endif
    assert(s1 < KONT_COMPACT_BLK_ENERGY_TOTAL_SLOTS);
    assert(s2 < KONT_COMPACT_BLK_ENERGY_TOTAL_SLOTS);
    if (b1 != b2) assert(s1 != s2);

    /* Reject OOB group index */
    assert(kont_compact_bucket_energy_slot(2u, 512u, KONT_COMPACT_BLK_ENERGY_TOTAL_SLOTS, &s1) == -1);
    assert(kont_compact_bucket_energy_slot(1u, 0u, KONT_COMPACT_BLK_ENERGY_TOTAL_SLOTS, &s1) == -1);

    return 0;
}
