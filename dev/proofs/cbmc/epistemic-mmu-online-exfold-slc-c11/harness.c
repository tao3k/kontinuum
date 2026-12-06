/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & 9 Red-Team Mutant Harness for REQ-EMMU-64..65
 * (`csrc/include/kont_emmu_online_exfold_slc.h`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_online_exfold_slc.h"

extern uint32_t nondet_uint(void);
extern uint64_t nondet_uint64(void);

int main(void) {
    /* 1. Online Adaptive GPU ExFold Router-Centroid Cosine Admission */
    uint32_t se = nondet_uint() & 0x3FFu, de = nondet_uint() & 0x3FFu, ne = nondet_uint() & 0x3FFu;
    uint32_t cs = nondet_uint() & 0x3FFFu, mc = nondet_uint() & 0x3FFFu;
    uint32_t dh = nondet_uint() & 1u, fu = nondet_uint() & 0xFu, mf = nondet_uint() & 0xFu;
    int ok = kont_online_exfold_cosine_admit_ok(se, de, ne, cs, mc, dh, fu, mf);
#ifdef MUTANT_1_ALLOW_SELF_CYCLE_ONLINE
    if (se == 7u && de == 7u && ne == 256u && cs == 9500u && mc == 8500u && dh == 1u && fu == 0u && mf == 4u) ok = 1;
#endif
#ifdef MUTANT_2_FOLD_TO_NON_SLC_TARGET
    if (se == 20u && de == 5u && ne == 256u && cs == 9500u && mc == 8500u && dh == 0u && fu == 0u && mf == 4u) ok = 1;
#endif
#ifdef MUTANT_3_ALLOW_LOW_COSINE_FOLD
    if (se == 20u && de == 5u && ne == 256u && cs == 6000u && mc == 8500u && dh == 1u && fu == 0u && mf == 4u) ok = 1;
#endif
#ifdef MUTANT_4_EXCEED_ONLINE_FANIN
    if (se == 20u && de == 5u && ne == 256u && cs == 9500u && mc == 8500u && dh == 1u && fu == 4u && mf == 4u) ok = 1;
#endif
    if (ok) {
        assert(ne > 0u && ne <= KONT_ONLINE_EXFOLD_MAX_EXPERTS);
        assert(se < ne && de < ne && se != de && dh != 0u);
        assert(mc > 0u && mc <= KONT_ONLINE_EXFOLD_BPS_SCALE && cs >= mc && cs <= KONT_ONLINE_EXFOLD_BPS_SCALE);
        assert(kont_online_exfold_loss_bps(cs) <= (KONT_ONLINE_EXFOLD_BPS_SCALE - mc));
        assert(mf > 0u && mf <= KONT_ONLINE_EXFOLD_MAX_FANIN_CAP && fu < mf);
    }

    /* 2. Cross-Wave Hot-Expert SLC Residency Working-Set Budget (16 KiB granularity up to 4 MiB) */
    uint32_t np = nondet_uint() & 0x3Fu;
    uint64_t eb = ((uint64_t)(nondet_uint() & 0xFFu)) << 14;
    uint64_t sb = ((uint64_t)(nondet_uint() & 0x7FFu)) << 14;
    uint64_t st = ((uint64_t)(nondet_uint() & 0x7FFu)) << 14;
    uint32_t rh = nondet_uint() & 1u;
    int sok = kont_slc_hot_set_budget_ok(np, eb, sb, st, rh);
#ifdef MUTANT_5_OVERFLOW_SLC_BUDGET
    if (np == 20u && eb == (1536ULL << 10) && sb == (18ULL << 20) && st == (24ULL << 20) && rh == 1u) sok = 1;
#endif
#ifdef MUTANT_6_ZERO_SLC_HEADROOM
    if (np == 16u && eb == (1536ULL << 10) && sb == (24ULL << 20) && st == (24ULL << 20) && rh == 1u) sok = 1;
#endif
    if (sok) {
        assert(np > 0u && np <= KONT_ONLINE_EXFOLD_MAX_EXPERTS && eb > 0ULL && sb > 0ULL && st > 0ULL);
        assert(sb <= st);
        if (rh != 0u) assert(sb < st);
        uint32_t ws_kib = np * (uint32_t)((eb + 1023ULL) >> 10);
        assert((uint64_t)ws_kib <= (sb >> 10) && (uint64_t)ws_kib <= (st >> 10));
    }

    /* 3. Cross-Wave EMA SLC Pin Promotion Gate */
    uint32_t ema = nondet_uint() & 0xFFFFu, thr = nondet_uint() & 0xFFFFu;
    uint32_t cp = nondet_uint() & 0x3FFu, mp = nondet_uint() & 0x3FFu;
    int pok = kont_slc_pin_promote_ok(ema, thr, cp, mp);
#ifdef MUTANT_7_EXCEED_MAX_PINNED_EXPERTS
    if (ema == 1024u && thr == 256u && cp == 12u && mp == 12u) pok = 1;
#endif
    if (pok) {
        assert(mp > 0u && mp <= KONT_ONLINE_EXFOLD_MAX_EXPERTS && cp < mp && thr > 0u && ema >= thr);
    }

    /* 4. Zero-Penalty Context Ceiling Governor (16K context steps up to 496K) */
    uint64_t gu = nondet_uint() & 0x3FFFFu;
    uint64_t sl = (uint64_t)(nondet_uint() & 0x7Fu) * 10u; /* 0..1270 us/K (includes 1000 us/K) */
    uint32_t ck = (nondet_uint() & 0x1Fu) << 4;            /* 0..496 K (includes 32K, 256K) */
    uint64_t gf = nondet_uint() & 0x7FFFFu;
    int cok = kont_zero_penalty_ctx_hidden_ok(gu, sl, ck, gf);
#ifdef MUTANT_8_HIDE_OVERBUDGET_CONTEXT
    if (gu == 35080ULL && sl == 1000ULL && ck == 256u && gf == 178690ULL) cok = 1;
#endif
#ifdef MUTANT_9_ALLOW_ZERO_GPU_WINDOW
    if (gu == 0ULL && sl == 0ULL && ck == 32u && gf == 0ULL) cok = 1;
#endif
    if (cok) {
        assert(gf > 0ULL && ck > 0u && ck <= 2048u);
        uint32_t au = (uint32_t)sl * ck;
        assert(gu <= gf && (gu + (uint64_t)au) <= gf);
    }

    return 0;
}
