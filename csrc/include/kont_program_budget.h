/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded Continuation Program IR Budget, Atomic 6-Tuple Branch Rollback &
 * 0-ULP RLVR Group Rollout Custody ABI (`kont_program_budget.h`, ADR-0053 Stage I-B).
 *
 * Mirrors Charter Lean 4 Theorems 1, 2, and 6 in portable zero-malloc C11:
 *   - Lean Thm 1: `atomic_branch_tuple_rollback_sync`
 *   - Lean Thm 2: `bounded_program_ir_termination_and_zero_leak`
 *   - Lean Thm 6: `rollout_group_0ulp_and_cow_prefix_conservation`
 */

#ifndef KONT_PROGRAM_BUDGET_H
#define KONT_PROGRAM_BUDGET_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_PROGRAM_MAX_TOKENS    65536u
#define KONT_PROGRAM_MAX_BRANCHES  64u
#define KONT_PROGRAM_MAX_REWINDS   256u
#define KONT_PROGRAM_MAX_WALL_MS   600000u
#define KONT_ROLLOUT_MAX_GROUP     64u

typedef struct {
    uint32_t pos;
    uint32_t dfa_state;
    uint32_t rng_step;
} kont_branch_checkpoint_t;

typedef struct {
    uint32_t kv_pos;
    uint32_t ssm_pos;
    uint32_t dfa_state;
    uint32_t rng_step;
    uint32_t committed_out_pos;
    uint32_t ext_effect_count;
} kont_branch_state_t;

typedef struct {
    uint32_t max_tokens;
    uint32_t max_branches;
    uint32_t max_rewinds;
    uint32_t max_wall_ms;
    uint32_t used_tokens;
    uint32_t active_branches;
    uint32_t used_rewinds;
    uint32_t total_priv_slabs;
    uint32_t freed_loser_slabs;
} kont_program_budget_t;

typedef struct {
    uint32_t group_size;
    uint32_t prefix_blocks;
    uint32_t saved_prefix_blocks;
    uint32_t audit_0ulp;
    uint32_t max_drift_ulp;
    uint32_t live_slabs_after_drain;
} kont_rollout_group_receipt_t;

/* Lean Thm 1: Atomic 6-tuple rollback; fails closed (0) if ckpt.pos < committed_out_pos. */
int32_t kont_branch_atomic_rollback(kont_branch_state_t* st,
                                    const kont_branch_checkpoint_t* ckpt);

/* Lean Thm 2: Hard-bounded Program IR budget lifecycle & zero-leak loser reclamation. */
int32_t kont_program_budget_init(kont_program_budget_t* b,
                                 uint32_t max_tokens,
                                 uint32_t max_branches,
                                 uint32_t max_rewinds,
                                 uint32_t max_wall_ms);

int32_t kont_program_budget_charge_tokens(kont_program_budget_t* b, uint32_t delta);
int32_t kont_program_budget_charge_rewind(kont_program_budget_t* b);
int32_t kont_program_budget_admit_branches(kont_program_budget_t* b,
                                           uint32_t count,
                                           uint32_t priv_slabs_per_branch);
int32_t kont_program_budget_release_losers(kont_program_budget_t* b,
                                           uint32_t priv_slabs_per_branch);

/* Lean Thm 6: 0-ULP RLVR/GRPO group rollout receipt conservation & drift check. */
int32_t kont_rollout_group_validate_receipt(const kont_rollout_group_receipt_t* r);

/* Stateless value-passing C11 FFI wrappers for live Scheme Continuation VM custody (ADR-0054). */
int32_t kont_program_budget_check_params(uint32_t max_tokens,
                                         uint32_t max_branches,
                                         uint32_t max_rewinds,
                                         uint32_t max_wall_ms);

int32_t kont_branch_rollback_check(uint32_t committed_out_pos,
                                   uint32_t ckpt_pos,
                                   uint32_t dfa_state,
                                   uint32_t rng_step);

int32_t kont_rollout_receipt_check(uint32_t group_size,
                                   uint32_t prefix_blocks,
                                   uint32_t saved_prefix_blocks,
                                   uint32_t audit_0ulp,
                                   uint32_t max_drift_ulp,
                                   uint32_t live_slabs_after_drain);

#ifdef __cplusplus
}
#endif

#endif /* KONT_PROGRAM_BUDGET_H */
