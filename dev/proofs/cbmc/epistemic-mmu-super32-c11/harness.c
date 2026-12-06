/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 `--z3` Bounded Model-Checking Harness for EMMU Columnar Super32
 * Exact Interval Pruner & 3-Repo 6-Field Frame ABI (`REQ-EMMU-10..11`).
 * Directly `#include`s production `csrc/include/kont_emmu_super32.h`.
 *
 * Mutants (all 8 MUST fail closed with rc=10):
 *   MUTANT_S32_CROSS_TENANT, MUTANT_S32_DIRTY_DRED,
 *   MUTANT_S32_PRUNE_SINK, MUTANT_S32_PRUNE_LOCAL, MUTANT_S32_PRUNE_HOT,
 *   MUTANT_FRAME_ZERO_TENANT, MUTANT_FRAME_INVALID_ROLE,
 *   MUTANT_FRAME_UNORDERED_SPAN
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_super32.h"

extern uint32_t nondet_uint32(void);
extern int32_t nondet_int32(void);

int main(void) {
    /* 1. Super32 tenant + 2-bit Seqlock/DRed eligibility (`REQ-EMMU-10`) */
    uint32_t bdom = nondet_uint32() % 4u;
    uint32_t rdom = nondet_uint32() % 4u;
    uint32_t sv   = nondet_uint32() % 8u;
    if (kont_emmu_super32_block_eligible(bdom, rdom, sv)) {
        assert(rdom > 0u);
        assert(bdom == rdom);
        assert((sv & 3u) == 0u);
    }

    /* 2. Super32 sink + local window unconditional protection & threshold gate */
    uint32_t nb    = 64u;
    uint32_t nsink = 4u;
    uint32_t nloc  = 8u;
    uint32_t bidx  = nondet_uint32() % nb;
    int32_t  ub    = nondet_int32();
    int32_t  th    = nondet_int32();
    if (kont_emmu_super32_block_prunable(bidx, nb, nsink, nloc, ub, th)) {
        assert(bidx >= nsink);
        assert(bidx + nloc < nb);
        assert(ub < th);
    }

    /* 3. Canonical 6-field 3-repo frame validation (`REQ-EMMU-11`) */
    kont_emmu_frame_t f;
    f.weaver_domain_tag = nondet_uint32() % 4u;
    f.role = nondet_uint32() % 8u;
    f.verified_work_us = nondet_uint32();
    f.n_spans = nondet_uint32() % 4u;
    f.flags = 0u;
    for (uint32_t i = 0u; i < 3u; ++i) {
        f.def_use_spans[i].start_byte = nondet_uint32() % 100u;
        f.def_use_spans[i].end_byte   = nondet_uint32() % 100u;
    }
    if (kont_emmu_frame_validate(&f)) {
        assert(f.weaver_domain_tag > 0u);
        assert(f.role <= KONT_EMMU_FRAME_MAX_ROLE);
        assert(f.n_spans <= KONT_EMMU_FRAME_MAX_SPANS);
        for (uint32_t i = 0u; i < f.n_spans; ++i) {
            assert(f.def_use_spans[i].end_byte > f.def_use_spans[i].start_byte);
            if (i > 0u) {
                assert(f.def_use_spans[i].start_byte >= f.def_use_spans[i - 1u].end_byte);
            }
        }
    }
    return 0;
}
