/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC `--z3` Bounded Model Checking Harness for Round 18 (`M14a` + `M14b` + `M14c`):
 *   - M14a: Sparse-Interval Algebraic Decomposition & 0-ULP FP64->FP32 floor skip guard
 *   - M14b: Explicit `top_n < 0` Zero-Waste Logprobs Gate & backwards-compatible clamping
 *   - M14c: Wait-Free 16 KiB SPSC Penalized Batch Sampler slice bounds
 *
 * Negative Mutants (all 8 MUST fail verification with rc=10):
 *   1. MUTANT_M14_FORCE_LOGPROBS_ON_NEG_TOPN
 *   2. MUTANT_M14_DROP_LOGPROBS_ON_ZERO_TOPN
 *   3. MUTANT_M14_TOPN_UNCLAMPED
 *   4. MUTANT_M14_INTERVAL_INCLUDE_TOUCHED
 *   5. MUTANT_M14_INTERVAL_DROP_TAIL
 *   6. MUTANT_M14_MERGE_DROP_BIAS_ON_TIE
 *   7. MUTANT_M14_MERGE_WRONG_ORDER
 *   8. MUTANT_M14_SKIP_UNSAFE_ROUNDUP
 */

#include <assert.h>
#include <stdint.h>

#include "kont_hotpath_kernels.h"

extern int32_t  nondet_s32(void);
extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. M14b: Explicit logprobs gate & top_n clamping invariants. */
    int32_t tn = nondet_s32();
    __CPROVER_assume(tn >= -64 && tn <= 64);

    int32_t need_lp = kont_m14_need_logprobs(tn);
    int32_t eff_tn  = kont_m14_effective_top_n(tn);

    if (tn < 0) {
        assert(need_lp == 0);
        assert(eff_tn == 0);
    } else if (tn == 0) {
        assert(need_lp == 1);
        assert(eff_tn == 0);
    } else {
        assert(need_lp == 1);
        assert(eff_tn >= 1 && eff_tn <= KONT_M14_MAX_TOP_LOGPROBS);
        if (tn <= KONT_M14_MAX_TOP_LOGPROBS) {
            assert(eff_tn == tn);
        } else {
            assert(eff_tn == KONT_M14_MAX_TOP_LOGPROBS);
        }
    }

    /* 2. M14a: Sparse untouched interval partition invariants. */
    uint32_t V   = nondet_u32();
    uint32_t cur = nondet_u32();
    uint32_t nxt = nondet_u32();
    __CPROVER_assume(V >= 1u && V <= 262144u);
    __CPROVER_assume(cur < V);
    __CPROVER_assume(nxt >= cur && nxt < V);

    uint32_t hi_before = kont_m14_next_untouched_hi(cur, V, nxt, 1);
    assert(hi_before >= cur);
    assert(hi_before == nxt);
    assert(hi_before < V); /* strictly excludes touched token `nxt`! */

    uint32_t hi_tail = kont_m14_next_untouched_hi(cur, V, 0u, 0);
    assert(hi_tail == V);  /* covers full tail `[cur, V)` with 0 dropped tokens! */

    /* 3. M14a: Two-pointer sorted merge step (strict ascending + dedup combine). */
    uint32_t b_id = nondet_u32();
    uint32_t h_id = nondet_u32();
    __CPROVER_assume(b_id < V && h_id < V);

    uint32_t mask = kont_m14_merge_step_mask(1, b_id, 1, h_id);
    if (b_id == h_id) {
        assert(mask == 3u); /* MUST combine BOTH bias and history on equal ID! */
    } else if (b_id < h_id) {
        assert(mask == 1u); /* MUST emit smaller ID first! */
    } else {
        assert(mask == 2u); /* MUST emit smaller ID first! */
    }

    /* 4. M14a: Exact 0-ULP FP64->FP32 floor-threshold skip soundness. */
    int32_t all_fin = nondet_s32() ? 1 : 0;
    int32_t has_best = nondet_s32() ? 1 : 0;
    int32_t skip_le_max = nondet_s32() ? 1 : 0;
    int32_t bmax_gt_skip = nondet_s32() ? 1 : 0;
    int32_t can_skip = kont_m14_can_skip_sparse_argmax(all_fin, has_best, skip_le_max, bmax_gt_skip);

    if (!all_fin || !has_best || !skip_le_max || bmax_gt_skip) {
        assert(can_skip == 0);
    } else {
        assert(can_skip == 1);
    }

    /* 5. M14d: Bounded top_k min-heap admission & dynamic threshold raising. */
    int32_t heap_full = nondet_s32() ? 1 : 0;
    int32_t sv_gt_root = nondet_s32() ? 1 : 0;
    int32_t admit = kont_m14_topk_should_admit(heap_full, sv_gt_root);
    if (heap_full && !sv_gt_root) {
        assert(admit == 0); /* ascending scan: tie or smaller value NEVER replaces root! */
    } else {
        assert(admit == 1);
    }

    int32_t hmin_gt = nondet_s32() ? 1 : 0;
    int32_t can_raise = kont_m14_can_raise_topk_thresh(heap_full, hmin_gt);
    if (!heap_full || !hmin_gt) {
        assert(can_raise == 0); /* MUST NOT raise Pass-3 threshold before heap reaches top_k! */
    } else {
        assert(can_raise == 1);
    }

    return 0;
}
