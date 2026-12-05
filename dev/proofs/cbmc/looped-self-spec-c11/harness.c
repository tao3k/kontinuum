/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness #20:
 *   1. O(1) zero-refold pass toggle (`T=target -> 1 -> T=target`) preserves `fold_epoch`.
 *   2. Exact greedy `T=1 -> T=3` self-speculation acceptance bounds (`1 <= acc <= w+1`)
 *      and bit-identical prefix agreement with serial `T=target` oracle.
 *   3. Cross-block decoupled SSM `fork_prefix` slot preservation & exact refcount conservation.
 *   4. SRFI-226 margin-triggered dynamic depth escalation & zero-leak draft fork teardown.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_REFOLD_ON_T1_SWITCH MUTANT_DROP_DECOUPLED_SSM_ON_CROSS_BLOCK_REJECT MUTANT_SKIP_ESCALATION_LOW_MARGIN MUTANT_LEAK_DRAFT_FORK_SLOT
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint32(void);
extern int32_t  nondet_int32(void);
extern void __CPROVER_assume(int);

typedef struct {
    uint32_t active_passes;
    uint32_t folded_for_passes;
    uint32_t max_passes;
    uint64_t fold_epoch;
} sim_adapter_t;

static void sim_set_loop_passes(sim_adapter_t *ad, uint32_t next_t) {
    assert(next_t >= 1u && next_t <= ad->max_passes);
    ad->active_passes = next_t;
#ifdef MUTANT_REFOLD_ON_T1_SWITCH
    ad->fold_epoch += 1ULL;
    ad->folded_for_passes = next_t;
#else
    if (next_t == 1u || next_t == ad->folded_for_passes) return;
    ad->folded_for_passes = next_t;
    ad->fold_epoch += 1ULL;
#endif
}

int main(void) {
    /* 1. 1-ns zero-refold pass switching T=3 -> 1 -> 3 preserves fold_epoch */
    sim_adapter_t ad = {3u, 3u, 4u, 1ULL};
    uint64_t ep0 = ad.fold_epoch;
    sim_set_loop_passes(&ad, 1u);
    assert(ad.active_passes == 1u);
    sim_set_loop_passes(&ad, 3u);
    assert(ad.active_passes == 3u && ad.folded_for_passes == 3u);
    assert(ad.fold_epoch == ep0);

    /* 2. Symbolic greedy self-spec verification: exact serial oracle equivalence */
    uint32_t w = nondet_uint32();
    __CPROVER_assume(w <= 4u);
    int32_t drafts[4];
    int32_t oracle[5];
    for (uint32_t i = 0u; i < 4u; ++i) drafts[i] = nondet_int32();
    for (uint32_t i = 0u; i < 5u; ++i) oracle[i] = nondet_int32();

    int32_t out[5];
    uint32_t acc = 0u;
    for (uint32_t i = 0u; i < 5u; ++i) {
        if (i > w) break;
        int32_t y_i = oracle[i];
        out[acc++] = y_i;
        if (i == w || y_i != drafts[i]) break;
    }
    assert(acc >= 1u && acc <= w + 1u);
    for (uint32_t i = 0u; i < 5u; ++i) {
        if (i < acc) assert(out[i] == oracle[i]);
    }

    /* 3. Cross-block decoupled SSM rewind retention & zero-leak draft fork */
    uint32_t scratch_blks = 2u;
    uint32_t keep_blks = nondet_uint32();
    __CPROVER_assume(keep_blks >= 1u && keep_blks <= scratch_blks);
    int32_t scratch_ssm = 0;
    uint32_t ssm_rc[2] = {1u, 0u};

    /* Draft COW fork lifecycle */
    ssm_rc[0] += 1u; /* draft_seq fork */
#ifndef MUTANT_LEAK_DRAFT_FORK_SLOT
    ssm_rc[0] -= 1u; /* draft_seq release */
#endif
    assert(ssm_rc[0] == 1u);

    /* Spec verify commit across block boundary */
    int32_t committed_ssm = (keep_blks == scratch_blks) ? scratch_ssm : -1;
    if (committed_ssm >= 0) ssm_rc[committed_ssm] += 1u;
#ifndef MUTANT_DROP_DECOUPLED_SSM_ON_CROSS_BLOCK_REJECT
    if (committed_ssm < 0 && scratch_ssm >= 0) {
        ssm_rc[scratch_ssm] += 1u;
        committed_ssm = scratch_ssm;
    }
#endif
    /* Release scratch */
    ssm_rc[scratch_ssm] -= 1u;
    assert(committed_ssm == 0);
    assert(ssm_rc[0] == 1u);

    /* 4. SRFI-226 margin-triggered dynamic depth escalation */
    uint32_t margin_milli = nondet_uint32();
    uint32_t thresh_milli = 2000u;
    __CPROVER_assume(margin_milli < thresh_milli);
    uint32_t escalated = 0u;
    uint32_t used_passes = 1u;
#ifndef MUTANT_SKIP_ESCALATION_LOW_MARGIN
    if (margin_milli < thresh_milli) {
        escalated = 1u;
        used_passes = 3u;
    }
#endif
    assert(escalated == 1u && used_passes == 3u);

    /* Final drain -> exact 0 refcount */
    ssm_rc[committed_ssm] -= 1u;
    assert(ssm_rc[0] == 0u && ssm_rc[1] == 0u);
    return 0;
}
