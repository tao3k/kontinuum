/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC #36: Bounded Model Checking for Unified 4-State Speculative Mask
 * Resolution Contract (`csrc/core/spec_batch.c` + `server/smp-spec-verify.ss`),
 * Scheme-Driven GQA QKV Op-Schedule Lowering (`csrc/core/model_spec.c`), and
 * Single-Source Auto-Generated DAG Flag Custody Disjointness
 * (`csrc/include/kont_dag_flags_gen.h`, ADR-0051).
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --pointer-check --unwind 20 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_DFA_FALLBACK_UNCONSTRAINED MUTANT_DFA_BAD_STATE_BYPASS MUTANT_QKV_SPLIT_WRONG_COUNT MUTANT_DAG_FLAG_CUSTODY_OVERLAP
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_dag_flags_gen.h"

extern int      nondet_int(void);
extern uint32_t nondet_u32(void);

enum {
    MASK_UNCONSTRAINED = 0,
    MASK_READY         = 1,
    MASK_UNSAT         = 2,
    MASK_FAILED        = 3
};

static int resolve_spec_mask_4state(int has_dfa, int tok_ok, int state_valid,
                                    int dfa_lookup_ok, int has_base, int inter_ok,
                                    uint32_t popcount) {
    if (has_dfa) {
#ifndef MUTANT_DFA_BAD_STATE_BYPASS
        if (!tok_ok || !state_valid) return MASK_FAILED;
#endif
        if (!dfa_lookup_ok) {
#ifdef MUTANT_DFA_FALLBACK_UNCONSTRAINED
            return has_base ? (popcount == 0u ? MASK_UNSAT : MASK_READY) : MASK_UNCONSTRAINED;
#else
            return MASK_FAILED;
#endif
        }
        if (has_base && !inter_ok) return MASK_FAILED;
        return (popcount == 0u) ? MASK_UNSAT : MASK_READY;
    }
    if (!has_base) return MASK_UNCONSTRAINED;
    return (popcount == 0u) ? MASK_UNSAT : MASK_READY;
}

static uint32_t apply_dag_qkv_plan(const uint32_t *in_ops, uint32_t in_n,
                                   uint32_t flags, uint32_t *out_ops, uint32_t cap) {
    if ((flags & KONT_DAG_METAL_FUSED_QKV) != 0u) {
        for (uint32_t i = 0u; i < in_n; ++i) out_ops[i] = in_ops[i];
        return in_n;
    }
    uint32_t out_n = 0u;
    for (uint32_t i = 0u; i < in_n; ++i) {
        if (in_ops[i] == 1u) { /* KONT_GRAPH_OP_QKV_PROJ */
#ifdef MUTANT_QKV_SPLIT_WRONG_COUNT
            if (out_n + 2u > cap) return 0u;
            out_ops[out_n++] = 14u;
            out_ops[out_n++] = 15u;
#else
            if (out_n + 3u > cap) return 0u;
            out_ops[out_n++] = 14u; /* Q_PROJ */
            out_ops[out_n++] = 15u; /* K_PROJ */
            out_ops[out_n++] = 16u; /* V_PROJ */
#endif
        } else {
            if (out_n + 1u > cap) return 0u;
            out_ops[out_n++] = in_ops[i];
        }
    }
    return out_n;
}

int main(void) {
    /* 1. Unified 4-state speculative mask contract: active DFA NEVER falls back unconstrained */
    {
        int has_dfa = nondet_int() ? 1 : 0;
        int tok_ok  = nondet_int() ? 1 : 0;
        int st_ok   = nondet_int() ? 1 : 0;
        int lk_ok   = nondet_int() ? 1 : 0;
        int has_bs  = nondet_int() ? 1 : 0;
        int int_ok  = nondet_int() ? 1 : 0;
        uint32_t pop = nondet_u32();
        __CPROVER_assume(pop <= 16u);

        int res = resolve_spec_mask_4state(has_dfa, tok_ok, st_ok, lk_ok, has_bs, int_ok, pop);
        assert(res >= MASK_UNCONSTRAINED && res <= MASK_FAILED);
        if (has_dfa && (!tok_ok || !st_ok || !lk_ok)) {
            assert(res == MASK_FAILED);
        }
        if (has_dfa && has_bs && !int_ok) {
            assert(res == MASK_FAILED);
        }
        if (res == MASK_UNCONSTRAINED) {
            assert(!has_dfa && !has_bs);
        }
        if (res == MASK_READY) {
            assert(pop > 0u);
        }
    }

    /* 2. Scheme-driven GQA QKV split lowers exact 8 -> 10 layer ops (`Q_PROJ, K_PROJ, V_PROJ`) */
    {
        uint32_t gqa_ops[8] = { 0u, 1u, 3u, 4u, 8u, 9u, 10u, 12u };
        uint32_t out_fused[16];
        uint32_t out_split[16];
        uint32_t nf = apply_dag_qkv_plan(gqa_ops, 8u, KONT_DAG_DEFAULT_FLAGS, out_fused, 16u);
        uint32_t ns = apply_dag_qkv_plan(gqa_ops, 8u,
                                         KONT_DAG_DEFAULT_FLAGS & ~KONT_DAG_METAL_FUSED_QKV,
                                         out_split, 16u);
        assert(nf == 8u);
        assert(out_fused[1] == 1u);
        assert(ns == 10u);
        assert(out_split[1] == 14u && out_split[2] == 15u && out_split[3] == 16u);
        assert(out_split[4] == 3u && out_split[9] == 12u);
    }

    /* 3. Single-source generated DAG flags custody disjointness */
    {
        uint32_t def_flags = KONT_DAG_DEFAULT_FLAGS;
#ifdef MUTANT_DAG_FLAG_CUSTODY_OVERLAP
        def_flags |= KONT_DAG_METAL_FAST_B1_DECODE;
#endif
        assert((def_flags & KONT_DAG_FAST_ONLY_FLAGS_MASK) == 0u);
        assert((KONT_DAG_REQUIRE_0ULP & KONT_DAG_FAST_ONLY_FLAGS_MASK) == 0u);
        assert((def_flags & ~KONT_DAG_KNOWN_FLAGS_MASK) == 0u);
    }

    return 0;
}
