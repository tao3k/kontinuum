/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Red-Team Harness for Live Metal GPU Split-Tape Orthogonal
 * Repulsion Rewind & Automatic Self-Checked L0 Motif Distillation.
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint16_t nondet_u16(void);
extern uint8_t  nondet_u8(void);
extern bool     nondet_bool(void);

static bool split_tape_repulsion_admissible(uint16_t op_mid, uint16_t n_ops,
                                            uint16_t restored_pos, uint16_t post_pos,
                                            uint16_t alpha_milli, bool renorm) {
#ifdef MUTANT_SKIP_OPMID_BOUNDS
    bool bounds_ok = true;
#else
    bool bounds_ok = (op_mid > 0U) && (op_mid < n_ops);
#endif
#ifdef MUTANT_ALLOW_POS_DRIFT
    bool pos_ok = true;
#else
    bool pos_ok = (post_pos == restored_pos);
#endif
#ifdef MUTANT_SKIP_ALPHA_GUARD
    bool alpha_ok = renorm;
#else
    bool alpha_ok = (alpha_milli >= 1000U) && (alpha_milli <= 3000U) && renorm;
#endif
    return bounds_ok && pos_ok && alpha_ok;
}

static bool l0_distilled_entry_admissible(uint16_t eq_residual, bool dfa_bound,
                                          uint16_t entry_epoch, uint16_t live_epoch,
                                          uint8_t risk_mnats) {
#ifdef MUTANT_DROP_RESIDUAL_CHECK
    bool res_ok = true;
#else
    bool res_ok = (eq_residual == 0U);
#endif
#ifdef MUTANT_DROP_DRED_EPOCH_GUARD
    bool ep_ok = true;
#else
    bool ep_ok = (live_epoch <= entry_epoch);
#endif
#ifdef MUTANT_DROP_DFA_OR_ZERO_RISK
    bool out_ok = true;
#else
    bool out_ok = dfa_bound && (risk_mnats == 0U);
#endif
    return res_ok && ep_ok && out_ok;
}

int main(void) {
    uint16_t op_mid = nondet_u16();
    uint16_t n_ops  = nondet_u16();
    uint16_t rpos   = nondet_u16();
    uint16_t ppos   = nondet_u16();
    uint16_t alpha  = nondet_u16();
    bool     renorm = nondet_bool();
    __CPROVER_assume(n_ops <= 2048U && op_mid <= 2048U);
    if (split_tape_repulsion_admissible(op_mid, n_ops, rpos, ppos, alpha, renorm)) {
        assert(op_mid > 0U && op_mid < n_ops);
        assert((uint32_t)op_mid + (uint32_t)(n_ops - op_mid) == (uint32_t)n_ops);
        assert(ppos == rpos);
        assert(alpha >= 1000U && alpha <= 3000U && renorm);
    }

    uint16_t res = nondet_u16();
    bool     dfa = nondet_bool();
    uint16_t eep = nondet_u16();
    uint16_t lep = nondet_u16();
    uint8_t  rsk = nondet_u8();
    if (l0_distilled_entry_admissible(res, dfa, eep, lep, rsk)) {
        assert(res == 0U);
        assert(dfa);
        assert(lep <= eep);
        assert(rsk == 0U);
    }
    return 0;
}
