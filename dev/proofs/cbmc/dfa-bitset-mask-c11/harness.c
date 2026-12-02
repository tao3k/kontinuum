/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Byte-DFA State Bounds, 64-Bit Vocab Bitset `allow & ~ban` Subset Invariant,
 *   Out-of-Range Vocab Fail-Closed Guard & Empty-Intersection UNSAT Detection (`dfa.c`).
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_ALLOW_OOB_TOKEN_WRAP MUTANT_INTERSECT_OR_INSTEAD_OF_AND MUTANT_SKIP_UNSAT_FAIL_CLOSED
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint32(void);
extern int32_t  nondet_int32(void);

#define TEST_VOCAB_SIZE 100u /* non-multiple of 64 to exercise tail-word masking */
#define TEST_WORDS      ((TEST_VOCAB_SIZE + 63u) / 64u)
#define TEST_STATES     4u

typedef struct {
    uint32_t vocab_size;
    uint64_t words[TEST_WORDS];
} cbmc_bitset_t;

static void bs_clear_all(cbmc_bitset_t *bs) {
    bs->vocab_size = TEST_VOCAB_SIZE;
    for (uint32_t w = 0u; w < TEST_WORDS; ++w) bs->words[w] = 0ULL;
}

static void bs_set_all(cbmc_bitset_t *bs) {
    bs->vocab_size = TEST_VOCAB_SIZE;
    for (uint32_t w = 0u; w < TEST_WORDS; ++w) bs->words[w] = ~0ULL;
    uint32_t rem = TEST_VOCAB_SIZE & 63u;
    if (rem != 0u) {
        bs->words[TEST_WORDS - 1u] = (1ULL << rem) - 1ULL;
    }
}

static void bs_allow(cbmc_bitset_t *bs, uint32_t tok) {
#ifdef MUTANT_ALLOW_OOB_TOKEN_WRAP
    tok = tok % TEST_VOCAB_SIZE;
#else
    if (tok >= bs->vocab_size) return;
#endif
    bs->words[tok >> 6] |= (1ULL << (tok & 63u));
}

static void bs_ban(cbmc_bitset_t *bs, uint32_t tok) {
    if (tok >= bs->vocab_size) return;
    bs->words[tok >> 6] &= ~(1ULL << (tok & 63u));
}

static int bs_test(const cbmc_bitset_t *bs, uint32_t tok) {
    if (tok >= bs->vocab_size) return 0;
    return ((bs->words[tok >> 6] >> (tok & 63u)) & 1ULL) != 0ULL ? 1 : 0;
}

static void bs_intersect(cbmc_bitset_t *dst, const cbmc_bitset_t *a, const cbmc_bitset_t *b) {
    dst->vocab_size = TEST_VOCAB_SIZE;
    for (uint32_t w = 0u; w < TEST_WORDS; ++w) {
#ifdef MUTANT_INTERSECT_OR_INSTEAD_OF_AND
        dst->words[w] = a->words[w] | b->words[w];
#else
        dst->words[w] = a->words[w] & b->words[w];
#endif
    }
}

static uint32_t popcount_u64_swar(uint64_t x) {
    x = x - ((x >> 1) & 0x5555555555555555ULL);
    x = (x & 0x3333333333333333ULL) + ((x >> 2) & 0x3333333333333333ULL);
    x = (x + (x >> 4)) & 0x0F0F0F0F0F0F0F0FULL;
    return (uint32_t)((x * 0x0101010101010101ULL) >> 56);
}

static uint32_t bs_popcount(const cbmc_bitset_t *bs) {
    uint32_t total = 0u;
    for (uint32_t w = 0u; w < TEST_WORDS; ++w) {
        total += popcount_u64_swar(bs->words[w]);
    }
    return total;
}

static int dfa_admit_step(const cbmc_bitset_t *step_bs, int32_t state) {
    if (state < 0 || (uint32_t)state >= TEST_STATES) return 0;
#ifdef MUTANT_SKIP_UNSAT_FAIL_CLOSED
    (void)step_bs;
    return 1;
#else
    return (bs_popcount(step_bs) > 0u) ? 1 : 0;
#endif
}

int main(void) {
    cbmc_bitset_t dfa_bs, ban_bs, out_bs;
    bs_clear_all(&dfa_bs);
    bs_set_all(&ban_bs);

    uint32_t t_ok  = nondet_uint32();
    uint32_t t_ban = nondet_uint32();
    uint32_t t_oob = nondet_uint32();
    __CPROVER_assume(t_ok < TEST_VOCAB_SIZE);
    __CPROVER_assume(t_ban < TEST_VOCAB_SIZE && t_ban != t_ok);
    __CPROVER_assume(t_oob >= TEST_VOCAB_SIZE && t_oob < 2u * TEST_VOCAB_SIZE);

    /* 1. Out-of-bounds token MUST NOT wrap or set any in-range token bit. */
    bs_allow(&dfa_bs, t_oob);
    assert(bs_popcount(&dfa_bs) == 0u);

    /* 2. Intersection `dfa_bs & ban_bs` is strictly subset of BOTH operands. */
    bs_allow(&dfa_bs, t_ok);
    bs_allow(&dfa_bs, t_ban);
    bs_ban(&ban_bs, t_ban);
    bs_intersect(&out_bs, &dfa_bs, &ban_bs);

    assert(bs_test(&out_bs, t_ok) == 1);
    assert(bs_test(&out_bs, t_ban) == 0);
    assert(bs_popcount(&out_bs) == 1u);
    assert(dfa_admit_step(&out_bs, 0) == 1);

    /* 3. Tail padding bits above `TEST_VOCAB_SIZE` MUST remain strictly zero. */
    uint64_t valid_hi_mask = (1ULL << (TEST_VOCAB_SIZE & 63u)) - 1ULL;
    assert((out_bs.words[TEST_WORDS - 1u] & ~valid_hi_mask) == 0ULL);

    /* 4. Banning the last remaining allowed token produces popcount == 0 -> fail-closed UNSAT! */
    bs_ban(&ban_bs, t_ok);
    bs_intersect(&out_bs, &dfa_bs, &ban_bs);
    assert(bs_popcount(&out_bs) == 0u);
    assert(dfa_admit_step(&out_bs, 0) == 0);

    /* 5. Dead/OOB DFA state MUST fail closed even if bitset were non-empty. */
    assert(dfa_admit_step(&dfa_bs, -1) == 0);
    assert(dfa_admit_step(&dfa_bs, (int32_t)TEST_STATES) == 0);
    return 0;
}
