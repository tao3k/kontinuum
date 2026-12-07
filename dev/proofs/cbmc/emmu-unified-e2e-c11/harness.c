/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC Formal Verification & 8-Mutant Red-Team Suite for ADR-0113:
 *   Unified End-to-End Whole-Layer Pipeline Fusion:
 *   Causal Leaf-Tail Extraction x Active-Subspace Q6_K Sparse LM-Head x
 *   Surgical CEGAR Margin Gate x Zero-Recompute Clean-Slot Freeze.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check --div-by-zero-check --unwind 10 --unwinding-assertions
 * CBMC_MUTANTS: MUT_BYPASS_TENANT_CHECK MUT_BAD_LEAF_INDEX MUT_ALLOW_EMPTY_SUBSPACE MUT_ALLOW_UNSORTED_CANDS MUT_BYPASS_AUDIT_ALL_DIRTY MUT_CORRUPT_CLEAN_FREEZE MUT_SKIP_DIRTY_UPGRADE MUT_BREAK_AMDAHL_BOUND
 */
#include <assert.h>
#include <stdint.h>
#include "kont_emmu_unified_e2e_bridge.h"

extern uint32_t nondet_u32(void);
extern float nondet_float(void);

int main(void) {
    /* 1. Causal Leaf-Tail Extraction & Cross-Tenant Isolation */
    uint32_t n_reqs  = 1u + (nondet_u32() & 3u); /* 1..4 */
    uint32_t seq_len = 1u + (nondet_u32() & 7u); /* 1..8 */
    uint32_t dom     = nondet_u32() & 3u;
    uint32_t req_doms[4];
    for (uint32_t r = 0u; r < 4u; ++r) req_doms[r] = nondet_u32() & 3u;

    uint32_t b_log = 0u;
    int32_t ok_leaf = kont_e2e_validate_leaf_tails(n_reqs, seq_len, dom, req_doms, &b_log);

#ifdef MUT_BYPASS_TENANT_CHECK
    if (dom > 0u && n_reqs >= 2u && req_doms[1] != dom) { ok_leaf = 1; b_log = n_reqs * seq_len; }
#endif
    if (ok_leaf) {
        assert(dom > 0u);
        assert(b_log == n_reqs * seq_len);
        for (uint32_t r = 0u; r < n_reqs; ++r) {
            assert(req_doms[r] == dom);
            uint32_t ti = kont_e2e_leaf_tail_index(r, seq_len);
#ifdef MUT_BAD_LEAF_INDEX
            ti = (r + 1u) * seq_len;
#endif
            assert(ti < b_log);
            if (r > 0u) assert(ti > kont_e2e_leaf_tail_index(r - 1u, seq_len));
        }
    }

    /* 2. Active-Subspace Q6_K Sparse LM-Head Admission */
    uint32_t vocab = 16u;
    uint32_t cands[4] = { 1u, 4u, 9u, 15u };
    uint32_t cand_cnt = nondet_u32() % 5u; /* 0..4 */
    uint32_t bw_milli = 0u;
    int32_t ok_sub = kont_e2e_subspace_plan_ok(vocab, cands, cand_cnt, 256u, 1u, &bw_milli);
#ifdef MUT_ALLOW_EMPTY_SUBSPACE
    if (cand_cnt == 0u) ok_sub = 1;
#endif
    if (cand_cnt == 0u) assert(ok_sub == 0);
    if (ok_sub) assert(cand_cnt > 0u && bw_milli >= 1000u);

    uint32_t bad_cands[2] = { 5u, 3u };
    int32_t ok_bad = kont_e2e_subspace_plan_ok(vocab, bad_cands, 2u, 256u, 1u, &bw_milli);
#ifdef MUT_ALLOW_UNSORTED_CANDS
    ok_bad = 1;
#endif
    assert(ok_bad == 0);

    /* 3. Closed-Loop Surgical CEGAR Margin Gate & Clean-Slot Freeze */
    float s1[4] = { 2.0f, 1.0f, 3.0f, 0.5f };
    float s2[4] = { 1.0f, 0.9f, 1.0f, 0.45f };
    uint32_t audit_exact = nondet_u32() & 1u;
    uint32_t dmask[8] = {0};
    uint32_t dcnt = 0u, ccnt = 0u;
    int32_t ok_gate = kont_e2e_cegar_margin_gate(s1, s2, n_reqs, 250u, audit_exact, dmask, &dcnt, &ccnt);
    assert(ok_gate == 1);
#ifdef MUT_BYPASS_AUDIT_ALL_DIRTY
    if (audit_exact != 0u) { dcnt = 0u; ccnt = n_reqs; dmask[0] = 0u; }
#endif
    assert(dcnt + ccnt == n_reqs);
    if (audit_exact != 0u) assert(dcnt == n_reqs && ccnt == 0u);

    uint32_t f_ids[4] = { 10u, 20u, 30u, 40u };
    float    f_sc[4]  = { 2.0f, 1.0f, 3.0f, 0.5f };
    uint32_t v_ids[4] = { 11u, 21u, 31u, 41u };
    float    v_sc[4]  = { 2.1f, 1.1f, 3.1f, 0.6f };
    uint32_t o_ids[4] = {0};
    float    o_sc[4]  = {0};
    uint32_t up = 0u;
    int32_t ok_m = kont_e2e_merge_clean_freeze(f_ids, f_sc, v_ids, v_sc, dmask, n_reqs, o_ids, o_sc, &up);
    assert(ok_m == 1);
#ifdef MUT_CORRUPT_CLEAN_FREEZE
    if (audit_exact == 0u) o_ids[0] = v_ids[0];
#endif
#ifdef MUT_SKIP_DIRTY_UPGRADE
    if (audit_exact != 0u) o_ids[0] = f_ids[0];
#endif
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        uint32_t is_d = (dmask[r >> 5u] >> (r & 31u)) & 1u;
        if (is_d) assert(o_ids[r] == v_ids[r]);
        else      assert(o_ids[r] == f_ids[r]);
    }

    /* 4. Amdahl Pipeline Overlap Roofline Bound */
    uint64_t t_s0  = (uint64_t)(nondet_u32() & 1023u);
    uint64_t t_gpu = (uint64_t)(nondet_u32() & 1023u);
    uint64_t t_lm  = (uint64_t)(nondet_u32() & 1023u);
    uint64_t t_cg  = (uint64_t)(nondet_u32() & 255u);
    uint64_t t_ov  = kont_e2e_amdahl_overlap_us(t_s0, t_gpu, t_lm, t_cg);
#ifdef MUT_BREAK_AMDAHL_BOUND
    t_ov = t_s0 + t_gpu + t_lm + t_cg + 1ULL;
#endif
    assert(t_ov <= t_s0 + t_gpu + t_lm + t_cg);
    if (t_s0 <= t_gpu && t_lm <= t_gpu && t_cg == 0ULL) assert(t_ov == t_gpu);
    return 0;
}
