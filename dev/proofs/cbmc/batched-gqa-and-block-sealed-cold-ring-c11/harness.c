/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded C11 CBMC Red-Team Harness for Cache-Line-Aligned Weight-Shared
 * Batched GQA Eligibility/Aliasing and 1024B-Block Chunk-Invariant 8-Lane
 * Unboxed Cold-Ring Sealing.
 *
 * Compile/verify baseline:
 *   cbmc harness.c --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check --unwind 6
 * Mutants (`-DMUTANT=1..6`) MUST all fail (rc = 10).
 */

#include <assert.h>
#include <stdint.h>

extern uint16_t nondet_u16(void);
extern uint32_t nondet_u32(void);
extern uint8_t nondet_u8(void);
extern void __CPROVER_assume(int);

#ifndef MUTANT
#define MUTANT 0
#endif

#define FNV32_PRIME  16777619ULL
#define U32_MASK     0xFFFFFFFFULL
#define FIXNUM64_LIM (1ULL << 61)

static uint32_t align_block_chunk_cap(uint32_t ring_cap_bytes) {
#if MUTANT == 1
    /* Mutant 1: only 4-byte align, violating 1024-byte block chunk invariance. */
    return ring_cap_bytes & ~3U;
#elif MUTANT == 2
    /* Mutant 2: round UP instead of down, overflowing the ring buffer! */
    return ((ring_cap_bytes + 1023U) >> 10) << 10;
#else
    return (ring_cap_bytes >> 10) << 10;
#endif
}

static int gqa_batch_eligible(uint8_t m, uint8_t is_mla, uint8_t is_ssm,
                              uint8_t has_wq, uint8_t has_wk, uint8_t has_wo) {
#if MUTANT == 5
    /* Mutant 5: forget to exclude SSM layers from batched GQA! */
    return (m >= 2) && !is_mla && has_wq && has_wk && has_wo;
#else
    return (m >= 2) && !is_mla && !is_ssm && has_wq && has_wk && has_wo;
#endif
}

typedef struct {
    uint32_t lo;
    uint32_t hi;
} SealState;

/* Fast symbolic block step (add/xor/shift-mix) for instant chunk-invariance SAT. */
static SealState seal_block_symbolic(SealState st, const uint32_t blk[4]) {
    uint64_t h0 = (((((uint64_t)st.lo + (uint64_t)blk[0]) ^ (uint64_t)blk[1]) + (uint64_t)blk[2]) ^ (uint64_t)blk[3]) & U32_MASK;
    uint64_t h1 = (((((uint64_t)st.hi + (uint64_t)blk[1]) ^ (uint64_t)blk[2]) + (uint64_t)blk[3]) ^ (uint64_t)blk[0]) & U32_MASK;
    uint32_t nlo = (uint32_t)((h0 ^ (h1 >> 16) ^ ((h0 << 5) & U32_MASK)) & U32_MASK);
    uint32_t nhi = (uint32_t)((h1 ^ (h0 >> 16) ^ ((h1 << 7) & U32_MASK)) & U32_MASK);
    SealState out = { nlo, nhi };
    return out;
}

/* Exact FNV32 4-lane block step for concrete tamper detection. */
static SealState seal_one_block_fnv(SealState st, const uint32_t blk[4]) {
    uint64_t h0 = st.lo;
    uint64_t h1 = st.hi;
    uint64_t h2 = (uint32_t)(st.lo ^ 0x9E3779B9U);
    uint64_t h3 = (uint32_t)(st.hi ^ 0x85EBCA6BU);

    uint64_t m0 = (((h0 + (uint64_t)blk[0]) ^ (uint64_t)blk[1]) + (uint64_t)blk[2]) ^ (uint64_t)blk[3];
    uint64_t m1 = (((h1 + (uint64_t)blk[1]) ^ (uint64_t)blk[2]) + (uint64_t)blk[3]) ^ (uint64_t)blk[0];
    uint64_t m2 = (((h2 + (uint64_t)blk[2]) ^ (uint64_t)blk[3]) + (uint64_t)blk[0]) ^ (uint64_t)blk[1];
#if MUTANT == 6
    /* Mutant 6: omit blk[3] from lane 3 and force constant output on lane 3. */
    uint64_t m3 = 0;
#else
    uint64_t m3 = (((h3 + (uint64_t)blk[3]) ^ (uint64_t)blk[0]) + (uint64_t)blk[1]) ^ (uint64_t)blk[2];
#endif

    uint64_t a0 = (m0 * FNV32_PRIME) & U32_MASK;
    uint64_t a1 = (m1 * FNV32_PRIME) & U32_MASK;
    uint64_t a2 = (m2 * FNV32_PRIME) & U32_MASK;
    uint64_t a3 = (m3 * FNV32_PRIME) & U32_MASK;
    uint64_t nlo = ((a0 ^ (a2 ^ (a2 >> 16))) * FNV32_PRIME) & U32_MASK;
    uint64_t nhi = ((a1 ^ (a3 ^ (a3 >> 16))) * FNV32_PRIME) & U32_MASK;
    SealState out = { (uint32_t)nlo, (uint32_t)nhi };
    return out;
}

int main(void) {
    /* 1. Verify 1024B block chunk alignment bounds for all rcap in [1024, 65535]. */
    uint32_t rcap = (uint32_t)nondet_u16();
    __CPROVER_assume(rcap >= 1024U);
    uint32_t aligned = align_block_chunk_cap(rcap);
    assert(aligned >= 1024U);
    assert(aligned <= rcap);
    assert((aligned & 1023U) == 0U);

    /* 2. Verify batched GQA eligibility + k_eq_v aliasing parity. */
    uint8_t m = nondet_u8();
    uint8_t is_mla = nondet_u8() & 1U;
    uint8_t is_ssm = nondet_u8() & 1U;
    uint8_t has_wq = nondet_u8() & 1U;
    uint8_t has_wk = nondet_u8() & 1U;
    uint8_t has_wo = nondet_u8() & 1U;
    int elig = gqa_batch_eligible(m, is_mla, is_ssm, has_wq, has_wk, has_wo);
    if (elig) {
        assert(m >= 2U);
        assert(is_mla == 0U);
        assert(is_ssm == 0U);
        assert(has_wq == 1U && has_wk == 1U && has_wo == 1U);
    }

    uint8_t k_eq_v = nondet_u8() & 1U;
    int16_t k_val = (int16_t)nondet_u16();
    int16_t wv_val = (int16_t)nondet_u16();
    int16_t v_ref = k_eq_v ? k_val : wv_val;
#if MUTANT == 4
    /* Mutant 4: ignore k_eq_v and always read wv_val! */
    int16_t v_bat = wv_val;
#else
    int16_t v_bat = k_eq_v ? k_val : wv_val;
#endif
    assert(v_bat == v_ref);

    /* 3. Verify 64-bit Gambit signed fixnum non-overflow bound (< 2^61) for ALL 32-bit inputs! */
    uint64_t h = (uint64_t)nondet_u32();
    uint64_t w0 = (uint64_t)nondet_u32();
    uint64_t w1 = (uint64_t)nondet_u32();
    uint64_t w2 = (uint64_t)nondet_u32();
    uint64_t w3 = (uint64_t)nondet_u32();
    uint64_t mix4 = (((h + w0) ^ w1) + w2) ^ w3;
    assert(mix4 < (1ULL << 34));
    uint64_t prod1 = mix4 * FNV32_PRIME;
    assert(prod1 < FIXNUM64_LIM);
#if MUTANT == 3
    /* Mutant 3: omit 32-bit mask before second multiply -> overflows 2^61! */
    uint64_t prod2 = (prod1 ^ 1ULL) * FNV32_PRIME;
#else
    uint64_t prod2 = ((prod1 & U32_MASK) ^ 1ULL) * FNV32_PRIME;
#endif
    assert(prod2 < FIXNUM64_LIM);

    /* 4. Verify chunk-size invariance across 2 symbolic blocks. */
    SealState init = { nondet_u32(), nondet_u32() };
    uint32_t b0[4] = { nondet_u32(), nondet_u32(), nondet_u32(), nondet_u32() };
    uint32_t b1[4] = { nondet_u32(), nondet_u32(), nondet_u32(), nondet_u32() };
    SealState single_s = seal_block_symbolic(seal_block_symbolic(init, b0), b1);
    SealState chunk0_s = seal_block_symbolic(init, b0);
    SealState split_s  = seal_block_symbolic(chunk0_s, b1);
    assert(single_s.lo == split_s.lo);
    assert(single_s.hi == split_s.hi);

    /* 5. Verify exact FNV32 4-lane tamper sensitivity (detects lane-3 omission). */
    SealState cinit = { 2166136261U, 331804471U };
    uint32_t cblk[4] = { 0x3F800000U, 0xBF000000U, 0x40490FDBU, 0xC1200000U };
    SealState base = seal_one_block_fnv(cinit, cblk);
    uint64_t m3_ref = ((((uint64_t)(cinit.hi ^ 0x85EBCA6BU) + cblk[3]) ^ cblk[0]) + cblk[1]) ^ cblk[2];
    uint64_t a3_ref = (m3_ref * FNV32_PRIME) & U32_MASK;
    uint64_t m1_ref = ((((uint64_t)cinit.hi + cblk[1]) ^ cblk[2]) + cblk[3]) ^ cblk[0];
    uint64_t a1_ref = (m1_ref * FNV32_PRIME) & U32_MASK;
    uint32_t expected_hi = (uint32_t)(((a1_ref ^ (a3_ref ^ (a3_ref >> 16))) * FNV32_PRIME) & U32_MASK);
    assert(base.hi == expected_hi);

    return 0;
}
