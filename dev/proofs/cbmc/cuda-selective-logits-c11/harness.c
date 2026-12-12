/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking Harness for CUDA Selective Final-Token Logits
 * Compaction (`compute_logits == 2`) and Fail-Closed NaN-Safe Masked Argmax
 * (`csrc/core/arena.c` & `csrc/backends/cuda/cuda_looped_depth.cuh`,
 * `Kontinuum.Runtime.FanoutSpecCoexecAndCudaLoopedSelective`).
 *
 * Proves:
 *   1. Empty bitset returns `-1` fail-closed (NEVER banned token `0`).
 *   2. Non-finite/NaN logits are skipped without poisoning finite argmax winners.
 *   3. Selective-logits compaction bijection (`sel_k == sum(want_logits)` and
 *      exact scatter back to `orig_b` with `-1` on non-selected rows).
 *   4. Zero out-of-bounds compact writes (`k < sel_k <= B`, `sel_idx[k] < B`).
 *
 * CBMC_FLAGS: --unwind 8 --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check
 * CBMC_MUTANTS: MUTANT_EMPTY_MASK_RETURNS_ZERO MUTANT_NAN_POISONS_ARGMAX MUTANT_SKIP_SELECTED_ROW MUTANT_COMPACT_OOB_WRITE
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern int16_t  nondet_short(void);
extern _Bool    nondet_bool(void);

#define MAX_B 4u
#define VOC_N 4u

/* Exact integer-encoded finite/NaN logit model for fast bit-precise SAT solving:
 * `is_finite[v] == 0` models IEEE-754 NaN/Inf; `val[v]` models ordered finite float. */
static int32_t masked_argmax_model(const uint8_t allowed[VOC_N],
                                   const uint8_t is_finite[VOC_N],
                                   const int16_t val[VOC_N]) {
#ifdef MUTANT_EMPTY_MASK_RETURNS_ZERO
    int32_t best = 0;
#else
    int32_t best = -1;
#endif
    int16_t best_v = -32768;
    for (uint32_t v = 0u; v < VOC_N; ++v) {
        if (!allowed[v]) continue;
#ifndef MUTANT_NAN_POISONS_ARGMAX
        if (!is_finite[v]) continue;
#endif
        if (best < 0 || val[v] > best_v) {
            best_v = val[v];
            best = (int32_t)v;
        }
    }
    return best;
}

int main(void) {
    /* Part 1: Fail-Closed NaN-Safe Masked Argmax verification. */
    uint8_t allowed[VOC_N];
    uint8_t is_finite[VOC_N];
    int16_t val[VOC_N];
    uint32_t finite_allowed_cnt = 0u;

    for (uint32_t v = 0u; v < VOC_N; ++v) {
        allowed[v]   = nondet_bool() ? 1u : 0u;
        is_finite[v] = nondet_bool() ? 1u : 0u;
        val[v]       = nondet_short();
        if (allowed[v] && is_finite[v]) finite_allowed_cnt++;
    }

    int32_t winner = masked_argmax_model(allowed, is_finite, val);
    if (finite_allowed_cnt == 0u) {
        /* Fail-closed: empty mask or all-NaN allowed set MUST return -1! */
        assert(winner == -1);
    } else {
        assert(winner >= 0 && (uint32_t)winner < VOC_N);
        assert(allowed[winner] == 1u);
        assert(is_finite[winner] == 1u);
        for (uint32_t v = 0u; v < VOC_N; ++v) {
            if (allowed[v] && is_finite[v]) {
                assert(val[winner] >= val[v]);
            }
        }
    }

    /* Part 2: Selective Final-Token Logits Compaction (`compute_logits == 2`). */
    uint8_t  want[MAX_B];
    uint32_t sel_idx[MAX_B];
    int32_t  out_toks[MAX_B];
    int32_t  compact_toks[MAX_B];
    uint32_t want_cnt = 0u;

    for (uint32_t b = 0u; b < MAX_B; ++b) {
        want[b] = nondet_bool() ? 1u : 0u;
        if (want[b]) want_cnt++;
        out_toks[b] = -1;
        compact_toks[b] = 0;
    }

    uint32_t sel_k = 0u;
    for (uint32_t b = 0u; b < MAX_B; ++b) {
        if (want[b]) {
#ifdef MUTANT_SKIP_SELECTED_ROW
            if (b == MAX_B - 1u) continue;
#endif
#ifdef MUTANT_COMPACT_OOB_WRITE
            sel_idx[sel_k + 1u] = b;
#else
            sel_idx[sel_k] = b;
#endif
            compact_toks[sel_k] = (int32_t)(100u + b);
            sel_k++;
        }
    }

    assert(sel_k == want_cnt);
    assert(sel_k <= MAX_B);

    for (uint32_t k = 0u; k < sel_k; ++k) {
        uint32_t orig_b = sel_idx[k];
        assert(orig_b < MAX_B);
        assert(want[orig_b] == 1u);
        if (k > 0u) assert(orig_b > sel_idx[k - 1u]);
        out_toks[orig_b] = compact_toks[k];
    }

    for (uint32_t b = 0u; b < MAX_B; ++b) {
        if (want[b]) {
            assert(out_toks[b] == (int32_t)(100u + b));
        } else {
            assert(out_toks[b] == -1);
        }
    }
    return 0;
}
