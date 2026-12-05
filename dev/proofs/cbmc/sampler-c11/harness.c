/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking Harness: Deterministic Multi-Mode Sampler
 * Mask Custody, NaN Isolation, Ascending Tie-Break & Fail-Closed UNSAT
 * (`dev/proofs/cbmc/sampler-c11/harness.c`, mirrors `csrc/core/sampler.c`).
 *
 * Negative Mutants (every single mutant MUST be caught by CBMC):
 *   1. -DMUTANT_IGNORE_BITSET_MASK     (samples a banned token with high bias)
 *   2. -DMUTANT_RETURN_ZERO_ON_UNSAT   (returns token 0 instead of -1 on UNSAT/all-NaN)
 *   3. -DMUTANT_BREAK_TIE_DESCENDING   (breaks equal-logit tie toward larger token_id)
 *   4. -DMUTANT_PROPAGATE_NAN_LOGIT    (fails to skip NaN logit, poisoning winner/sum)
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_IGNORE_BITSET_MASK MUTANT_RETURN_ZERO_ON_UNSAT MUTANT_BREAK_TIE_DESCENDING MUTANT_PROPAGATE_NAN_LOGIT
 */

#include <assert.h>
#include <stdint.h>

extern uint8_t  nondet_uint8(void);
extern int16_t  nondet_int16(void);
extern uint32_t nondet_uint32(void);
extern uint64_t nondet_uint64(void);

#define VOCAB_N 4u

typedef struct {
    int32_t  chosen_tok;
    int32_t  max_adj;
    uint32_t allowed_cnt;
    uint32_t nan_poisoned;
} sampler_res_t;

static int32_t clamp_bias(int32_t b) {
    if (b < -100) return -100;
    if (b >  100) return  100;
    return b;
}

static sampler_res_t model_sample_greedy_custody(
    const int32_t raw_logits[VOCAB_N],
    const uint8_t is_nan[VOCAB_N],
    uint8_t       mask_bits,
    uint32_t      bias_tok,
    int32_t       bias_val,
    uint32_t      pen_tok,
    int32_t       freq_pen,
    int32_t       pres_pen)
{
    sampler_res_t out;
    out.chosen_tok   = -1;
    out.max_adj      = -100000;
    out.allowed_cnt  = 0u;
    out.nan_poisoned = 0u;

    int32_t cbias = clamp_bias(bias_val);

    for (uint32_t v = 0u; v < VOCAB_N; ++v) {
#ifndef MUTANT_IGNORE_BITSET_MASK
        if (((mask_bits >> v) & 1u) == 0u) continue;
#endif
        if (is_nan[v]) {
#ifdef MUTANT_PROPAGATE_NAN_LOGIT
            out.nan_poisoned = 1u;
            out.chosen_tok = (int32_t)v;
#endif
            continue;
        }
        int32_t lv = raw_logits[v];
        if (v == bias_tok) lv += cbias;
        if (v == pen_tok)  lv -= (freq_pen + pres_pen);

        out.allowed_cnt++;
#ifdef MUTANT_BREAK_TIE_DESCENDING
        if (out.chosen_tok < 0 || lv >= out.max_adj) {
            out.max_adj = lv;
            out.chosen_tok = (int32_t)v;
        }
#else
        if (out.chosen_tok < 0 || lv > out.max_adj) {
            out.max_adj = lv;
            out.chosen_tok = (int32_t)v;
        }
#endif
    }

    if (out.allowed_cnt == 0u || out.chosen_tok < 0) {
#ifdef MUTANT_RETURN_ZERO_ON_UNSAT
        out.chosen_tok = 0;
#else
        out.chosen_tok = -1;
#endif
    }
    return out;
}

static uint64_t bijective_choice_seed(uint64_t base_seed, uint32_t choice_idx) {
    if (choice_idx == 0u) return base_seed;
    uint64_t salt = ((uint64_t)choice_idx << 17u) ^ ((uint64_t)choice_idx << 5u) ^ 0x9e3779b9ULL;
    if (salt == 0ULL) salt = 1ULL;
    return base_seed ^ salt;
}

int main(void) {
    int32_t logits[VOCAB_N];
    uint8_t is_nan[VOCAB_N];
    for (uint32_t v = 0u; v < VOCAB_N; ++v) {
        int16_t lv = nondet_int16();
        __CPROVER_assume(lv >= -128 && lv <= 128);
        logits[v] = (int32_t)lv;
        is_nan[v] = nondet_uint8() & 1u;
    }

    uint8_t  mask_bits = nondet_uint8() & 0x0Fu;
    uint32_t bias_tok  = (uint32_t)(nondet_uint8() & 3u);
    int16_t  bias_raw  = nondet_int16();
    __CPROVER_assume(bias_raw >= -200 && bias_raw <= 200);
    uint32_t pen_tok   = (uint32_t)(nondet_uint8() & 3u);
    int16_t  freq_raw  = nondet_int16();
    int16_t  pres_raw  = nondet_int16();
    __CPROVER_assume(freq_raw >= -16 && freq_raw <= 16);
    __CPROVER_assume(pres_raw >= -16 && pres_raw <= 16);

    int32_t bias_val = (int32_t)bias_raw;
    int32_t freq_pen = (int32_t)freq_raw;
    int32_t pres_pen = (int32_t)pres_raw;

    sampler_res_t r = model_sample_greedy_custody(
        logits, is_nan, mask_bits, bias_tok, bias_val, pen_tok, freq_pen, pres_pen);

    /* Property 4: NaN logits NEVER poison output or get selected. */
    assert(r.nan_poisoned == 0u);

    uint32_t expected_allowed = 0u;
    int32_t cbias = clamp_bias(bias_val);
    for (uint32_t v = 0u; v < VOCAB_N; ++v) {
        if (((mask_bits >> v) & 1u) != 0u && !is_nan[v]) {
            expected_allowed++;
        }
    }

    if (expected_allowed == 0u) {
        /* Property 2: UNSAT / all-NaN MUST fail closed returning -1. */
        assert(r.chosen_tok == -1);
    } else {
        /* Property 1: Chosen token MUST be in-bounds, allowed by bitset, and finite. */
        assert(r.chosen_tok >= 0 && (uint32_t)r.chosen_tok < VOCAB_N);
        uint32_t ct = (uint32_t)r.chosen_tok;
        assert(((mask_bits >> ct) & 1u) == 1u);
        assert(is_nan[ct] == 0u);

        /* Property 3: Exact argmax + deterministic ascending token_id tie-break. */
        int32_t chosen_lv = logits[ct]
                          + ((ct == bias_tok) ? cbias : 0)
                          - ((ct == pen_tok) ? (freq_pen + pres_pen) : 0);
        for (uint32_t v = 0u; v < VOCAB_N; ++v) {
            if (((mask_bits >> v) & 1u) == 0u || is_nan[v]) continue;
            int32_t lv = logits[v]
                       + ((v == bias_tok) ? cbias : 0)
                       - ((v == pen_tok) ? (freq_pen + pres_pen) : 0);
            assert(chosen_lv >= lv);
            if (lv == chosen_lv) {
                assert(ct <= v);
            }
        }
    }

    /* Property 5: Multi-choice seed derivation guarantees choice_idx > 0 => sub_seed != base_seed. */
    uint64_t base_seed = nondet_uint64();
    uint32_t cidx = (uint32_t)(nondet_uint8() & 15u);
    __CPROVER_assume(cidx > 0u);
    assert(bijective_choice_seed(base_seed, 0u) == base_seed);
    assert(bijective_choice_seed(base_seed, cidx) != base_seed);

    return 0;
}
