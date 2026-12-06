/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & 9 Red-Team Mutant Harness for REQ-EMMU-62..63
 * (`csrc/include/kont_emmu_epistemic_bypass_exfold.h`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_epistemic_bypass_exfold.h"

extern uint32_t nondet_uint(void);

int main(void) {
    /* 1. Epistemic Shared-Only Bypass (K_eff = 0) & Protected Spine Immunity */
    uint32_t is_prot = nondet_uint() & 1u;
    uint32_t surp    = nondet_uint() & 0x3FFFu;
    uint32_t btau    = nondet_uint() & 0x3FFFu;
    uint32_t kmp     = nondet_uint() & 0xFu;
    uint32_t kmn     = nondet_uint() & 0xFu;
    uint32_t kmax    = (nondet_uint() & 0xFu) + 1u;
    uint32_t keff    = kont_epistemic_bypass_select_k(is_prot, surp, btau, kmp, kmn, kmax);
#ifdef MUTANT_1_BYPASS_PROTECTED_SPINE
    if (is_prot == 1u && surp == 0u && btau == 3000u) keff = 0u;
#endif
#ifdef MUTANT_2_BYPASS_IN_AUDIT_0ULP
    if (is_prot == 0u && btau == 0u && surp == 0u) keff = 0u;
#endif
    assert(keff <= kmax);
    if (is_prot != 0u) {
        assert(keff >= 1u);
    }
    if (btau == 0u) {
        assert(keff >= 1u);
    }
    if (is_prot == 0u && btau > 0u && btau <= KONT_BPS_SCALE && surp < btau) {
        assert(keff == 0u);
    }

    /* 2. Wave-Local Hot-Set ExFold-2 Cold-Tail Consolidation */
    uint32_t se = nondet_uint() & 0x1FFu, de = nondet_uint() & 0x1FFu, ne = nondet_uint() & 0x1FFu;
    uint32_t sc = nondet_uint() & 0xFu, sp = nondet_uint() & 3u, cm = nondet_uint() & 7u;
    uint32_t dc = nondet_uint() & 0x1Fu, mh = nondet_uint() & 0xFu;
    uint32_t ls = nondet_uint() & 0x3FFFu, tf = nondet_uint() & 0x3FFFu;
    uint32_t fu = nondet_uint() & 0xFu, mf = nondet_uint() & 0xFu;
    int fok = kont_exfold_hot_tail_consolidate_ok(se, de, ne, sc, sp, cm, dc, mh, ls, tf, fu, mf);
#ifdef MUTANT_3_FOLD_PROTECTED_EXPERT
    if (se == 1u && de == 2u && ne == 256u && sc == 1u && sp == 1u && cm == 2u && dc == 16u && mh == 8u && ls == 100u && tf == 1000u && fu == 0u && mf == 4u) fok = 1;
#endif
#ifdef MUTANT_4_ALLOW_SELF_FOLD_CYCLE
    if (se == 5u && de == 5u && ne == 256u && sc == 1u && sp == 0u && cm == 2u && dc == 16u && mh == 8u && ls == 100u && tf == 1000u && fu == 0u && mf == 4u) fok = 1;
#endif
#ifdef MUTANT_5_FOLD_INTO_COLD_TARGET
    if (se == 1u && de == 2u && ne == 256u && sc == 2u && sp == 0u && cm == 2u && dc == 2u && mh == 8u && ls == 100u && tf == 1000u && fu == 0u && mf == 4u) fok = 1;
#endif
#ifdef MUTANT_6_EXCEED_EXFOLD_FANIN
    if (se == 1u && de == 2u && ne == 256u && sc == 1u && sp == 0u && cm == 2u && dc == 16u && mh == 8u && ls == 100u && tf == 1000u && fu == 4u && mf == 4u) fok = 1;
#endif
    if (fok) {
        assert(ne > 0u && se < ne && de < ne && se != de);
        assert(tf > 0u && tf <= KONT_BPS_SCALE && ls < tf);
        assert(sp == 0u && sc > 0u && sc <= cm && mh > cm && dc >= mh && dc > sc);
        assert(mf > 0u && mf <= KONT_EXFOLD_MAX_FANIN_CAP && fu < mf);
    }

    /* 3. Monotonic DRAM Expert-Fetch Reduction */
    uint32_t fu_cnt = nondet_uint() & 0x1FFu, ru_cnt = nondet_uint() & 0x1FFu;
    int dok = kont_dram_fetch_reduction_ok(fu_cnt, ru_cnt, ne);
#ifdef MUTANT_7_ALLOW_DRAM_FETCH_INCREASE
    if (fu_cnt == 200u && ru_cnt == 150u && ne == 256u) dok = 1;
#endif
    if (dok) {
        assert(ne > 0u && ru_cnt <= ne && fu_cnt <= ru_cnt);
    }

    /* 4. Semantic Entropy-Adaptive OOPP-2 Survival Floor */
    uint32_t ws1 = nondet_uint() & 0x3FFFu;
    uint32_t ws2 = ws1 + (nondet_uint() & 0xFFFu);
    uint32_t mins = nondet_uint() & 0x3FFFu, maxs = nondet_uint() & 0x3FFFu;
    uint32_t sb1 = kont_oopp_adaptive_survival_bps(ws1, mins, maxs);
    uint32_t sb2 = kont_oopp_adaptive_survival_bps(ws2, mins, maxs);
#ifdef MUTANT_8_DROP_BELOW_SURVIVAL_FLOOR
    if (ws1 == 0u && mins == 500u && maxs == 10000u) sb1 = 500u;
#endif
    assert(sb1 >= 1500u && sb1 <= KONT_BPS_SCALE);
    assert(sb2 >= 1500u && sb2 <= KONT_BPS_SCALE);
    assert(sb1 <= sb2);

    /* 5. Parallel Prefix-Sum Coalescer Bounds */
    uint32_t bt = nondet_uint() & 0x1FFFu, mb = nondet_uint() & 0x1FFFu, tk = nondet_uint() & 0x1Fu;
    int cok = kont_epistemic_coalesce_plan_ok(bt, mb, ne, tk, btau, tf);
#ifdef MUTANT_9_ALLOW_BATCH_OVERFLOW
    if (bt == 2048u && mb == 1024u && ne == 256u && tk == 8u && btau == 2000u && tf == 1000u) cok = 1;
#endif
    if (cok) {
        assert(bt > 0u && bt <= mb && mb <= 4096u);
        assert(ne > 0u && ne <= 512u && tk > 0u && tk <= 16u && tk <= ne);
        assert(btau <= KONT_BPS_SCALE && tf <= KONT_BPS_SCALE);
    }

    return 0;
}
