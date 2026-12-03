/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 Implementation of Bounded Program IR Budget, Atomic 6-Tuple
 * Branch Rollback & 0-ULP RLVR Group Rollout Custody (`csrc/core/program_budget.c`).
 * Verified bit-accurately by CBMC Harness #41 (`program-ir-budget-and-rollout-c11`).
 */

#include "kont_program_budget.h"
#include <stddef.h>
#include <string.h>

int32_t kont_branch_atomic_rollback(kont_branch_state_t* st,
                                    const kont_branch_checkpoint_t* ckpt) {
    if (!st || !ckpt) return 0;
#ifndef MUTANT_ALLOW_OUTPUT_RETRACTION
    if (ckpt->pos < st->committed_out_pos) return 0;
#endif
    st->kv_pos = ckpt->pos;
#ifndef MUTANT_SKIP_SSM_SYNC_ON_ROLLBACK
    st->ssm_pos = ckpt->pos;
#endif
    st->dfa_state = ckpt->dfa_state;
    st->rng_step  = ckpt->rng_step;
    /* committed_out_pos and ext_effect_count are strictly preserved (monotonic). */
    return 1;
}

int32_t kont_program_budget_init(kont_program_budget_t* b,
                                 uint32_t max_tokens,
                                 uint32_t max_branches,
                                 uint32_t max_rewinds,
                                 uint32_t max_wall_ms) {
    if (!b) return 0;
    if (max_tokens == 0u || max_tokens > KONT_PROGRAM_MAX_TOKENS) return 0;
    if (max_branches == 0u || max_branches > KONT_PROGRAM_MAX_BRANCHES) return 0;
    if (max_rewinds > KONT_PROGRAM_MAX_REWINDS) return 0;
    if (max_wall_ms == 0u || max_wall_ms > KONT_PROGRAM_MAX_WALL_MS) return 0;
    memset(b, 0, sizeof(*b));
    b->max_tokens   = max_tokens;
    b->max_branches = max_branches;
    b->max_rewinds  = max_rewinds;
    b->max_wall_ms  = max_wall_ms;
    return 1;
}

int32_t kont_program_budget_charge_tokens(kont_program_budget_t* b, uint32_t delta) {
    if (!b) return 0;
#ifndef MUTANT_SKIP_PROGRAM_BUDGET_CAP
    if (delta > b->max_tokens || b->used_tokens > b->max_tokens - delta) return 0;
#endif
    b->used_tokens += delta;
    return 1;
}

int32_t kont_program_budget_charge_rewind(kont_program_budget_t* b) {
    if (!b) return 0;
#ifndef MUTANT_SKIP_PROGRAM_BUDGET_CAP
    if (b->used_rewinds >= b->max_rewinds) return 0;
#endif
    b->used_rewinds += 1u;
    return 1;
}

int32_t kont_program_budget_admit_branches(kont_program_budget_t* b,
                                           uint32_t count,
                                           uint32_t priv_slabs_per_branch) {
    if (!b || count == 0u) return 0;
    if (count > b->max_branches || b->active_branches > b->max_branches - count) return 0;
    uint64_t add_slabs = (uint64_t)count * (uint64_t)priv_slabs_per_branch;
    if (add_slabs > (uint64_t)UINT32_MAX - (uint64_t)b->total_priv_slabs) return 0;
    b->active_branches  += count;
    b->total_priv_slabs += (uint32_t)add_slabs;
    return 1;
}

int32_t kont_program_budget_release_losers(kont_program_budget_t* b,
                                           uint32_t priv_slabs_per_branch) {
    if (!b || b->active_branches < 1u) return 0;
    uint32_t losers = b->active_branches - 1u;
    uint64_t freed  = (uint64_t)losers * (uint64_t)priv_slabs_per_branch;
    if (freed > (uint64_t)b->total_priv_slabs) return 0;
    b->freed_loser_slabs += (uint32_t)freed;
    b->total_priv_slabs  -= (uint32_t)freed;
    b->active_branches    = 1u;
    return 1;
}

int32_t kont_rollout_group_validate_receipt(const kont_rollout_group_receipt_t* r) {
    if (!r) return 0;
    if (r->group_size < 1u || r->group_size > KONT_ROLLOUT_MAX_GROUP) return 0;
    uint64_t expected_saved = (uint64_t)(r->group_size - 1u) * (uint64_t)r->prefix_blocks;
    uint64_t total_virtual  = (uint64_t)r->group_size * (uint64_t)r->prefix_blocks;
    if (expected_saved > (uint64_t)UINT32_MAX) return 0;
    if ((uint64_t)r->saved_prefix_blocks != expected_saved) return 0;
    if ((uint64_t)r->saved_prefix_blocks + (uint64_t)r->prefix_blocks != total_virtual) return 0;
#ifndef MUTANT_ALLOW_ROLLOUT_DRIFT_UNDER_AUDIT
    if (r->audit_0ulp != 0u && r->max_drift_ulp != 0u) return 0;
#endif
    if (r->live_slabs_after_drain != 0u) return 0;
    return 1;
}

int32_t kont_program_budget_check_params(uint32_t max_tokens,
                                         uint32_t max_branches,
                                         uint32_t max_rewinds,
                                         uint32_t max_wall_ms) {
    kont_program_budget_t b;
    return kont_program_budget_init(&b, max_tokens, max_branches, max_rewinds, max_wall_ms);
}

int32_t kont_branch_rollback_check(uint32_t committed_out_pos,
                                   uint32_t ckpt_pos,
                                   uint32_t dfa_state,
                                   uint32_t rng_step) {
    kont_branch_state_t st;
    memset(&st, 0, sizeof(st));
    st.committed_out_pos = committed_out_pos;
    kont_branch_checkpoint_t ckpt;
    ckpt.pos       = ckpt_pos;
    ckpt.dfa_state = dfa_state;
    ckpt.rng_step  = rng_step;
    if (kont_branch_atomic_rollback(&st, &ckpt) != 1) return 0;
    return (st.kv_pos == ckpt_pos && st.ssm_pos == ckpt_pos
            && st.dfa_state == dfa_state && st.rng_step == rng_step
            && st.committed_out_pos == committed_out_pos) ? 1 : 0;
}

int32_t kont_rollout_receipt_check(uint32_t group_size,
                                   uint32_t prefix_blocks,
                                   uint32_t saved_prefix_blocks,
                                   uint32_t audit_0ulp,
                                   uint32_t max_drift_ulp,
                                   uint32_t live_slabs_after_drain) {
    kont_rollout_group_receipt_t r;
    r.group_size             = group_size;
    r.prefix_blocks          = prefix_blocks;
    r.saved_prefix_blocks    = saved_prefix_blocks;
    r.audit_0ulp             = audit_0ulp;
    r.max_drift_ulp          = max_drift_ulp;
    r.live_slabs_after_drain = live_slabs_after_drain;
    return kont_rollout_group_validate_receipt(&r);
}
