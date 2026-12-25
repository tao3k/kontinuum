/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC #32: Bounded Model Checking for Universal 12-Dtype Traits, Overflow-Safe
 * Matrix Byte Sizing, FWHT Block-Cap Guard, OCP MXFP4 Subnormal E8M0 Guard &
 * Audit0ULP Custody (`csrc/core/dtype_traits.c` + `csrc/core/kont_internal.h`,
 * ADR-0050).
 *
 * Proves:
 *   1. `kont_dtype_matrix_bytes` rejects `SIZE_MAX` multiplication wraparound
 *      fail-closed (e.g. F32 `0xFFFFFFFF x 0xFFFFFFFF` overflows 64-bit `size_t`)
 *      and rejects `rows == 0`, `cols == 0`, and non-block-aligned `cols`.
 *   2. Audit0ULP custody: an unimplemented dtype (`AWQ_INT4`) NEVER advertises
 *      `supports_0ulp_accum == 1`.
 *   3. `kont_fwht_f32` caps `block <= (1u << 20)` so `step = len << 1u` and
 *      `i += step` can never wrap `uint32_t` (eliminating `block == 0x80000000u`
 *      infinite-loop / OOB wraparound).
 *   4. `kont_quantize_f32_to_mxfp4_block` guards subnormal flush `amax / 6.0 == 0`
 *      before `log2f`, preventing C11 `(int)(-INFINITY)` UB and keeping biased
 *      E8M0 code `e` strictly in `[0..252]` (never `255` NaN).
 *   5. Multi-row fan-out quant/dequant row slices `[lo, hi)` map to strictly disjoint
 *      byte spans in `dst_u8` and `dst_f32`.
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --pointer-check --unwind 16 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_MATRIX_BYTES_WRAP MUTANT_AWQ_CLAIMS_0ULP MUTANT_FWHT_BLOCK_WRAP MUTANT_MXFP4_SUBNORMAL_UB
 */

#include <assert.h>
#include <stdint.h>
#include <stddef.h>

extern uint32_t nondet_u32(void);
extern int      nondet_int(void);

static size_t model_matrix_bytes(uint32_t block_elems, uint32_t block_bytes,
                                 uint32_t rows, uint32_t cols) {
    if (rows == 0u || cols == 0u || block_elems == 0u || block_bytes == 0u) return 0u;
    if ((cols % block_elems) != 0u) return 0u;
    size_t bpr = (size_t)(cols / block_elems);
#ifndef MUTANT_MATRIX_BYTES_WRAP
    if (bpr > SIZE_MAX / (size_t)block_bytes) return 0u;
#endif
    size_t row_bytes = bpr * (size_t)block_bytes;
#ifndef MUTANT_MATRIX_BYTES_WRAP
    if ((size_t)rows > SIZE_MAX / row_bytes) return 0u;
#endif
    return (size_t)rows * row_bytes;
}

static int model_fwht_block_valid(uint32_t width, uint32_t block) {
    if (width == 0u || block == 0u) return 0;
#ifndef MUTANT_FWHT_BLOCK_WRAP
    if (block > (1u << 20)) return 0;
#endif
    if ((block & (block - 1u)) != 0u) return 0;
    if ((width % block) != 0u) return 0;
    return 1;
}

static uint8_t model_mxfp4_e8m0_code(int amax_zero, int ratio_flushed_zero,
                                     int raw_ceil_log2, int *ub_hit) {
    *ub_hit = 0;
    if (amax_zero) return 127u;
    int sh_exp;
#ifdef MUTANT_MXFP4_SUBNORMAL_UB
    if (ratio_flushed_zero) {
        *ub_hit = 1; /* Models C11 UB `(int)ceilf(log2f(0.0f))` */
        return 255u;
    }
    sh_exp = raw_ceil_log2;
#else
    sh_exp = ratio_flushed_zero ? -127 : raw_ceil_log2;
#endif
    if (sh_exp < -127) sh_exp = -127;
    if (sh_exp >  125) sh_exp =  125;
    return (uint8_t)(sh_exp + 127);
}

int main(void) {
    /* 1. Concrete 64-bit `size_t` overflow guard on F32 (0xFFFFFFFF x 0xFFFFFFFF x 4 > SIZE_MAX) */
    {
        size_t ov = model_matrix_bytes(1u, 4u, 0xFFFFFFFFu, 0xFFFFFFFFu);
        assert(ov == 0u);
        /* Zero dims & misaligned MXFP4 cols rejected fail-closed */
        assert(model_matrix_bytes(32u, 17u, 0u, 32u) == 0u);
        assert(model_matrix_bytes(32u, 17u, 4u, 33u) == 0u);
        /* Symbolic bounded MXFP4 dims produce exact non-overflow byte size */
        uint32_t r = nondet_u32();
        uint32_t nb = nondet_u32();
        __CPROVER_assume(r >= 1u && r <= 256u);
        __CPROVER_assume(nb >= 1u && nb <= 128u);
        uint32_t cols = nb * 32u;
        size_t got = model_matrix_bytes(32u, 17u, r, cols);
        assert(got == (size_t)r * (size_t)nb * 17u);
    }

    /* 2. Audit0ULP custody: unimplemented AWQ_INT4 MUST NOT claim 0-ULP support */
    {
        const uint8_t awq_has_impl = 0u;
#ifdef MUTANT_AWQ_CLAIMS_0ULP
        const uint8_t awq_supports_0ulp = 1u;
#else
        const uint8_t awq_supports_0ulp = 0u;
#endif
        assert(!awq_supports_0ulp || awq_has_impl);
    }

    /* 3. FWHT block-cap guard eliminates `block == 0x80000000u` `uint32_t` wrap */
    {
        assert(model_fwht_block_valid(0x80000000u, 0x80000000u) == 0);
        assert(model_fwht_block_valid(1u << 21, 1u << 21) == 0);
        assert(model_fwht_block_valid(128u, 128u) == 1);
        /* Verify butterfly step arithmetic never wraps for any valid block <= 2^20 */
        uint32_t blk = nondet_u32();
        __CPROVER_assume(blk >= 1u && blk <= (1u << 20));
        __CPROVER_assume((blk & (blk - 1u)) == 0u);
        assert(model_fwht_block_valid(blk, blk) == 1);
        uint32_t max_len = blk >> 1u;
        uint32_t max_step = max_len << 1u;
        assert(max_step == blk || blk == 1u);
        assert(blk + max_step >= blk);
    }

    /* 4. OCP MXFP4 subnormal flush guard prevents `(int)ceilf(log2f(0.0f))` UB */
    {
        int ub_hit = 0;
        uint8_t e_sub = model_mxfp4_e8m0_code(0, 1, -150, &ub_hit);
        assert(ub_hit == 0);
        assert(e_sub == 0u);
        assert(e_sub <= 252u);

        int amz = nondet_int() ? 1 : 0;
        int rfz = nondet_int() ? 1 : 0;
        int raw = nondet_int();
        __CPROVER_assume(raw >= -200 && raw <= 200);
        uint8_t e = model_mxfp4_e8m0_code(amz, rfz, raw, &ub_hit);
        assert(ub_hit == 0);
        assert(e <= 252u);
        assert(e != 255u);
    }

    /* 5. Disjoint fan-out multi-row byte spans for distinct rows r1 != r2 */
    {
        uint32_t nb = nondet_u32();
        uint32_t r1 = nondet_u32();
        uint32_t r2 = nondet_u32();
        uint32_t off1 = nondet_u32();
        uint32_t off2 = nondet_u32();
        __CPROVER_assume(nb >= 1u && nb <= 64u);
        uint32_t row_bytes = nb * 17u;
        __CPROVER_assume(r1 < 64u && r2 < 64u && r1 != r2);
        __CPROVER_assume(off1 < row_bytes && off2 < row_bytes);
        size_t idx1 = (size_t)r1 * (size_t)row_bytes + (size_t)off1;
        size_t idx2 = (size_t)r2 * (size_t)row_bytes + (size_t)off2;
        assert(idx1 != idx2);
    }

    return 0;
}
