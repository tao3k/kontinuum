/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & 9 Red-Team Mutant Harness for REQ-EMMU-60..61
 * (`csrc/include/kont_emmu_tdp_paced_pipeline.h` + `csrc/include/platform/apple_silicon.h`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_tdp_paced_pipeline.h"
#include "platform/apple_silicon.h"

extern uint32_t nondet_uint(void);
extern uint64_t nondet_uint64(void);

int main(void) {
    /* 1. Power-Proportional TDP QoS Tier Selection */
    uint64_t ce = nondet_uint64() & 0xFFFFFFULL;
    uint64_t gf = (nondet_uint64() & 0xFFFFFFULL) + 1ULL;
    uint32_t tier = kont_hetero_select_tdp_qos_tier(ce, gf, 1u);
#ifdef MUTANT_1_FORCE_INTERACTIVE_WHEN_HIDDEN
    if (ce <= gf) tier = KONT_TDP_QOS_INTERACTIVE_P;
#endif
    if (ce <= gf) {
        assert(tier == KONT_TDP_QOS_EFFICIENCY_BG);
    }

    /* 2. SoC Package Power Envelope & OS P-Core Headroom */
    uint32_t cmw = nondet_uint(), gmw = nondet_uint(), tdp = nondet_uint(), pres = nondet_uint();
    int tok = kont_hetero_tdp_budget_ok(cmw, gmw, tdp, pres);
#ifdef MUTANT_2_ALLOW_TDP_OVERSHOOT
    if (cmw == 16000u && gmw == 28000u && tdp == 30000u && pres == 8u) tok = 1;
#endif
#ifdef MUTANT_3_ALLOW_ZERO_OS_PCORES
    if (cmw == 1200u && gmw == 28000u && tdp == 30000u && pres == 0u) tok = 1;
#endif
    if (tok) {
        assert(tdp > 0u && pres > 0u);
        assert(cmw <= tdp && gmw <= (tdp - cmw));
    }

    /* 3. Apple Silicon E-Core Headroom Guard */
    uint32_t ew = nondet_uint(), ec = nondet_uint(), pr = nondet_uint();
    int eok = kont_apple_tdp_e_core_headroom_ok(ew, ec, pr);
#ifdef MUTANT_4_ALLOW_ECORE_OVERCOMMIT
    if (ew == 8u && ec == 4u && pr == 8u) eok = 1;
#endif
    if (eok) {
        assert(ec >= 1u && ec <= 16u && ew >= 1u && ew <= ec && pr >= 1u);
    }

    /* 4. Open N-Slot Zero-Bubble Async CB Pipeline Overlap */
    uint64_t se = nondet_uint64(), ae = nondet_uint64();
    uint32_t ns = nondet_uint();
    int ov = kont_async_cb_overlap_safe(se, ae, ns);
#ifdef MUTANT_5_ALLOW_CB_RING_OVERRUN
    if (ae == 4ULL && se == 6ULL && ns == 2u) ov = 1;
#endif
#ifdef MUTANT_6_ALLOW_SINGLE_SLOT_OVERLAP
    if (ae == 4ULL && se == 4ULL && ns == 1u) ov = 1;
#endif
    if (ov) {
        assert(ns >= 2u && ns <= 8u);
        assert(se >= ae && (se - ae) < (uint64_t)ns);
        if (se > ae) {
            assert(kont_async_cb_pipeline_slot(se, ns) != kont_async_cb_pipeline_slot(ae, ns));
        }
    }

    /* 5. Semantic Parameterized Kernel-Family Descriptor Validator */
    uint32_t tm = nondet_uint(), tn = nondet_uint(), tk = nondet_uint();
    uint32_t sb = nondet_uint(), sc = nondet_uint(), mb = nondet_uint();
    int fok = kont_semantic_kernel_family_ok(tm, tn, tk, sb, sc, mb);
#ifdef MUTANT_7_ALLOW_FAMILY_SRAM_OVERFLOW
    if (tm == 128u && tn == 32u && tk == 32u && sb == 20000u && sc == 16384u && mb == 1024u) fok = 1;
#endif
#ifdef MUTANT_8_ALLOW_NONPOW2_TILE
    if (tm == 96u && tn == 32u && tk == 32u && sb == 8192u && sc == 16384u && mb == 1024u) fok = 1;
#endif
    if (fok) {
        assert(kont_is_pow2_u32(tm) && kont_is_pow2_u32(tn) && kont_is_pow2_u32(tk));
        assert(sc > 0u && sb <= sc && mb >= tm && mb <= 4096u);
    }

    /* 6. Live Available-RAM Multi-Session Admission Guard */
    uint64_t mb_sz = nondet_uint64(), la_sz = nondet_uint64(), mh_sz = nondet_uint64();
    uint32_t pl_lv = nondet_uint();
    int lok = kont_residency_live_avail_admit_ok(mb_sz, la_sz, mh_sz, pl_lv);
#ifdef MUTANT_9_IGNORE_LIVE_AVAIL_RAM
    if (mb_sz == 19ULL && la_sz == 11ULL && mh_sz == 4ULL && pl_lv == 0u) lok = 1;
#endif
    if (lok) {
        assert(pl_lv < 2u && mb_sz > 0ULL && mh_sz > 0ULL && mh_sz < la_sz);
        assert(mb_sz <= (la_sz - mh_sz));
    }

    return 0;
}
