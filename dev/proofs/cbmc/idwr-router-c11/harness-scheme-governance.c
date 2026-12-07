/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Dedicated CBMC 6.11 `--z3` Formal Verification Harness for Scheme-First
 * Serving Governance Contracts (`csrc/include/kont_idwr_scheme_governance_contracts.h`,
 * starting at `REQ-IDWR-104`, keeping `harness-mesh-emmu-grand.c` strictly `< 800L`).
 */

#include <assert.h>
#include <stdint.h>

#include "kont_idwr_scheme_governance_contracts.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 104. REQ-IDWR-104: Production Single-Parse `SchemeModelBundle.` +
     *      Scheme-Owned Dynamic Spine Hysteresis Migration & Fiber-HDS Serving
     *      (3 orthogonal Z3 mutants -> 299/299 / 51st Verified IDWR SysML v2!) */
    {
        uint32_t nc = nondet_u32(), cd = nondet_u32(), sm = nondet_u32(), mp = nondet_u32();
        uint32_t ao = nondet_u32(), dl = nondet_u32(), an = nondet_u32(), hs = nondet_u32();
        uint32_t lm = nondet_u32(), wl = nondet_u32(), fh = nondet_u32(), gm = nondet_u32();
        uint32_t rl = nondet_u32(), pp = nondet_u32(), pm = nondet_u32(), dh = nondet_u32();
        uint32_t nf = nondet_u32();

        if (kont_idwr_scheme_bundle_serving_admitted(
                nc, cd, sm, mp, ao, dl, an, hs, lm, wl, fh, gm, rl, pp, pm, dh, nf)) {
            assert(nc == 1u && cd == 1u && sm >= 2u && mp == 1u && ao >= 4u && dl >= 100u);
            assert(an == 1u && hs >= 1u && lm >= 1u && wl >= 70u && fh >= 1u);
            assert(gm >= 2u && rl == 0u && pp >= 1u && pp <= 512u && pm <= 512u &&
                   dh >= 4096u && nf == 0u);
        }

        /* Positive witness: full dual-model 42.66 GiB single-parse serving */
        assert(kont_idwr_scheme_bundle_serving_admitted(
            1u, 1u, 2u, 1u, 4u, 130u, 1u, 1u, 1u, 70u, 1u, 2u, 0u, 441u, 353u, 32768u, 0u) == 1);

        /* Negative witness 1 (kills MUTANT_IDWR_SB104_ALLOW_MULTI_PARSE_OR_C_FALLBACK) */
        assert(kont_idwr_scheme_bundle_serving_admitted(
            1u, 0u, 1u, 3u, 2u, 20u, 1u, 1u, 1u, 70u, 1u, 2u, 0u, 441u, 353u, 32768u, 0u) == 0);

        /* Negative witness 2 (kills MUTANT_IDWR_SB104_SKIP_SPINE_RING_OR_HDS) */
        assert(kont_idwr_scheme_bundle_serving_admitted(
            1u, 1u, 2u, 1u, 4u, 130u, 0u, 0u, 0u, 30u, 0u, 2u, 0u, 441u, 353u, 32768u, 0u) == 0);

        /* Negative witness 3 (kills MUTANT_IDWR_SB104_ALLOW_MEM_OR_RELOAD_DRIFT) */
        assert(kont_idwr_scheme_bundle_serving_admitted(
            1u, 1u, 2u, 1u, 4u, 130u, 1u, 1u, 1u, 70u, 1u, 1u, 2u, 1024u, 1024u, 1024u, 1u) == 0);
    }
    return 0;
}
