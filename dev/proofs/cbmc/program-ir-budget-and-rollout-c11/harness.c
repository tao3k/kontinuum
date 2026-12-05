/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC #41 (`program-ir-budget-and-rollout-c11`, ADR-0053 Stage I-B):
 * Bit-accurate symbolic C11 verification of production `csrc/core/program_budget.c`
 * covering Charter Lean Theorems 1, 2, and 6:
 *   1. Lean Thm 1: Atomic 6-tuple branch rollback keeps `kv_pos == ssm_pos == ckpt.pos`,
 *      preserves monotonic `committed_out_pos` & `ext_effect_count`, and refuses
 *      any rollback below `committed_out_pos`.
 *   2. Lean Thm 2: Hard-bounded `kont_program_budget_t` never exceeds `max_tokens`,
 *      `max_branches`, or `max_rewinds`, and `release_losers` conserves exact
 *      private COW slabs (`freed + winner == total`, `0` after final drain).
 *   3. Lean Thm 6: `kont_rollout_group_validate_receipt` enforces exact
 *      `(G - 1) * P` COW prefix block conservation and `max_drift_ulp == 0`
 *      under `Audit0ULP`.
 *
 * 4 Negative-Control Mutants (each MUST trigger CBMC assertion failure):
 *   - MUTANT_SKIP_SSM_SYNC_ON_ROLLBACK
 *   - MUTANT_ALLOW_OUTPUT_RETRACTION
 *   - MUTANT_SKIP_PROGRAM_BUDGET_CAP
 *   - MUTANT_ALLOW_ROLLOUT_DRIFT_UNDER_AUDIT
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check --unwind 8
 * CBMC_MUTANTS: MUTANT_SKIP_SSM_SYNC_ON_ROLLBACK MUTANT_ALLOW_OUTPUT_RETRACTION MUTANT_SKIP_PROGRAM_BUDGET_CAP MUTANT_ALLOW_ROLLOUT_DRIFT_UNDER_AUDIT
 */

#include "../../../../csrc/core/program_budget.c"
#include <assert.h>

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Lean Theorem 1: Atomic 6-tuple branch rollback coherence & monotonicity. */
    kont_branch_state_t st;
    st.kv_pos            = nondet_u32();
    st.ssm_pos           = nondet_u32();
    st.dfa_state         = nondet_u32();
    st.rng_step          = nondet_u32();
    st.committed_out_pos = nondet_u32();
    st.ext_effect_count  = nondet_u32();

    kont_branch_checkpoint_t ckpt;
    ckpt.pos       = nondet_u32();
    ckpt.dfa_state = nondet_u32();
    ckpt.rng_step  = nondet_u32();

    uint32_t old_comm = st.committed_out_pos;
    uint32_t old_ext  = st.ext_effect_count;

    int32_t rb_ok = kont_branch_atomic_rollback(&st, &ckpt);
    if (ckpt.pos < old_comm) {
        assert(rb_ok == 0);
    } else {
        assert(rb_ok == 1);
        assert(st.kv_pos == st.ssm_pos);
        assert(st.kv_pos == ckpt.pos);
        assert(st.dfa_state == ckpt.dfa_state);
        assert(st.rng_step == ckpt.rng_step);
        assert(st.committed_out_pos == old_comm);
        assert(st.committed_out_pos <= st.kv_pos);
        assert(st.ext_effect_count == old_ext);
    }

    /* 2. Lean Theorem 2: Bounded Program IR budget & winner/loser slab conservation. */
    uint32_t max_tok = (nondet_u32() % 256u) + 1u;
    uint32_t max_br  = (nondet_u32() % 16u) + 1u;
    uint32_t max_rew = (nondet_u32() % 8u);
    uint32_t max_ms  = 30000u;

    kont_program_budget_t b;
    assert(kont_program_budget_init(&b, max_tok, max_br, max_rew, max_ms) == 1);
    assert(kont_program_budget_init(&b, 0u, max_br, max_rew, max_ms) == 0);
    assert(kont_program_budget_init(&b, KONT_PROGRAM_MAX_TOKENS + 1u, max_br, max_rew, max_ms) == 0);

    uint32_t charge = nondet_u32();
    if (kont_program_budget_charge_tokens(&b, charge) == 1) {
        assert(b.used_tokens <= b.max_tokens);
    }
    /* Charging max_tokens + 1 MUST fail closed. */
    assert(kont_program_budget_charge_tokens(&b, max_tok + 1u) == 0);

    /* Rewind beyond max_rewinds MUST fail closed. */
    b.used_rewinds = b.max_rewinds;
    assert(kont_program_budget_charge_rewind(&b) == 0);

    uint32_t active = (nondet_u32() % max_br) + 1u;
    uint32_t priv   = (nondet_u32() % 32u) + 1u;
    assert(kont_program_budget_admit_branches(&b, active, priv) == 1);
    uint32_t total_priv = active * priv;
    assert(b.total_priv_slabs == total_priv);
    assert(kont_program_budget_release_losers(&b, priv) == 1);
    assert(b.active_branches == 1u);
    assert(b.freed_loser_slabs == (active - 1u) * priv);
    assert(b.total_priv_slabs == priv);
    assert(b.freed_loser_slabs + b.total_priv_slabs == total_priv);

    /* 3. Lean Theorem 6: 0-ULP RLVR group rollout receipt conservation & zero drift. */
    uint32_t G = (nondet_u32() % 16u) + 1u;
    uint32_t P = (nondet_u32() % 128u);
    kont_rollout_group_receipt_t r;
    r.group_size             = G;
    r.prefix_blocks          = P;
    r.saved_prefix_blocks    = (G - 1u) * P;
    r.audit_0ulp             = 1u;
    r.max_drift_ulp          = 0u;
    r.live_slabs_after_drain = 0u;
    assert(kont_rollout_group_validate_receipt(&r) == 1);

    /* Non-zero ULP drift under Audit0ULP MUST fail closed. */
    r.max_drift_ulp = 1u;
    assert(kont_rollout_group_validate_receipt(&r) == 0);

    /* Leaked slabs after drain MUST fail closed. */
    r.max_drift_ulp          = 0u;
    r.live_slabs_after_drain = 1u;
    assert(kont_rollout_group_validate_receipt(&r) == 0);

    /* 4. Live Scheme FFI value-passing C11 custody wrappers (ADR-0054). */
    assert(kont_program_budget_check_params(max_tok, max_br, max_rew, max_ms) == 1);
    assert(kont_program_budget_check_params(0u, max_br, max_rew, max_ms) == 0);
    assert(kont_branch_rollback_check(2u, 4u, 7u, 9u) == 1);
    assert(kont_branch_rollback_check(5u, 4u, 7u, 9u) == 0);
    assert(kont_rollout_receipt_check(G, P, (G - 1u) * P, 1u, 0u, 0u) == 1);
    assert(kont_rollout_receipt_check(G, P, (G - 1u) * P, 1u, 1u, 0u) == 0);
    return 0;
}
