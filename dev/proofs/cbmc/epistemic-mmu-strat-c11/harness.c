/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 `--z3` Bounded Model-Checking Harness for EMMU Stratified CoW GDN & Ghost Scan
 * (`dev/proofs/cbmc/epistemic-mmu-strat-c11/harness.c`, REQ-EMMU-6..7):
 *   Directly `#include`s production header `csrc/include/kont_emmu_strat.h`.
 *
 * 7 Adversarial Negative Mutants (every mutant MUST exit rc=10):
 *   1. MUTANT_STRAT_SLOW_HEAD_Q4
 *   2. MUTANT_STRAT_ELIDE_SLOW_HEAD
 *   3. MUTANT_STRAT_COW_MUTABLE_PARENT
 *   4. MUTANT_STRAT_ELIDE_SHORT_CHUNK
 *   5. MUTANT_STRAT_GHOST_CROSS_TENANT
 *   6. MUTANT_STRAT_GHOST_DIRTY_DRED
 *   7. MUTANT_STRAT_GHOST_UNBOUNDED_HAMMING
 */

#include "../../../../csrc/include/kont_emmu_strat.h"
#include <assert.h>

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. REQ-EMMU-6: Head-Stratified CoW GDN Classification */
    uint32_t rho = nondet_u32();
    uint32_t delta = nondet_u32();
    uint32_t clen = nondet_u32();
    uint32_t pimm = nondet_u32() & 1u;
    if (rho <= 1000u && delta <= 1000u && clen <= 4096u) {
        uint32_t t = kont_emmu_classify_gdn_head(rho, delta, clen, pimm);
        assert(kont_emmu_tier_bytes_128x128(t) <= 32768u);
        /* Mutable parent MUST NEVER be CoW reused */
        if (pimm == 0u) assert(t != KONT_EMMU_HEAD_COW_PARENT);
        /* Slow memory heads (rho >= 50) MUST NEVER be elided or drop below 16-bit */
        if (rho >= KONT_EMMU_STRAT_SLOW_TAU_MILLI) {
            assert(t != KONT_EMMU_HEAD_FAST_ELIDED);
            assert(kont_emmu_tier_bits(t) >= 16u);
        }
        /* Fast elision ONLY allowed when rho <= 10 AND chunk_len >= 256 */
        if (t == KONT_EMMU_HEAD_FAST_ELIDED) {
            assert(rho <= KONT_EMMU_STRAT_FAST_ELIDE_MILLI);
            assert(clen >= KONT_EMMU_STRAT_ELIDE_MIN_CHUNK);
        }
    }

    assert(kont_emmu_classify_gdn_head(820u, 120u, 256u, 1u) == KONT_EMMU_HEAD_SLOW_FP16);
    assert(kont_emmu_classify_gdn_head(2u, 50u, 256u, 1u) == KONT_EMMU_HEAD_FAST_ELIDED);
    assert(kont_emmu_classify_gdn_head(2u, 50u, 64u, 1u) == KONT_EMMU_HEAD_FAST_Q4);
    assert(kont_emmu_classify_gdn_head(820u, 3u, 256u, 1u) == KONT_EMMU_HEAD_COW_PARENT);
    assert(kont_emmu_classify_gdn_head(820u, 3u, 256u, 0u) == KONT_EMMU_HEAD_SLOW_FP16);

    /* 2. REQ-EMMU-7: NEON 128-bit Ghost-Resonance Tenant & 2-bit Seqlock/DRed Guard */
    uint32_t sdom = nondet_u32(), rdom = nondet_u32();
    uint32_t seq = nondet_u32(), ham = nondet_u32(), mham = nondet_u32();
    if (kont_emmu_ghost_hit_admitted(sdom, rdom, seq, ham, mham)) {
        assert(rdom != 0u && sdom == rdom);
        assert((seq & 3u) == 0u);
        assert(mham <= KONT_EMMU_GHOST_MAX_HAMMING && ham <= mham);
    }
    assert(kont_emmu_ghost_hit_admitted(1u, 1u, 4u, 14u, 32u) == 1);
    assert(kont_emmu_ghost_hit_admitted(2u, 1u, 4u, 8u, 32u) == 0);
    assert(kont_emmu_ghost_hit_admitted(1u, 1u, 6u, 8u, 32u) == 0);  /* bit 1 = DRed dead */
    assert(kont_emmu_ghost_hit_admitted(1u, 1u, 5u, 8u, 32u) == 0);  /* bit 0 = odd writer */
    assert(kont_emmu_ghost_hit_admitted(1u, 1u, 4u, 48u, 48u) == 0); /* exceeds max 32 */
    return 0;
}
