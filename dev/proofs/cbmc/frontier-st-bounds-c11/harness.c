/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Frontier Mixed-Precision Safetensors Bounds Validators
 *   (`csrc/include/kont_container_bounds.h`):
 *     1. OCP MXFP4 paired (`*.blocks` + `*.scales`) span bounds & 32-col alignment.
 *     2. Wrap-free positive `kont_ceil_div_u32` (no `n + d - 1` uint32 wraparound).
 *     3. 2D block-scaled FP8 scale-grid dimension & byte-capacity bounds.
 *     4. Fail-closed JSON `"weight_block_size": [br, bc]` strict parser.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check --unwind 36
 * CBMC_MUTANTS: MUTANT_SKIP_MXFP4_OOB MUTANT_ALLOW_NEG_FP8_BLOCK MUTANT_WRAPPING_CEIL_DIV MUTANT_SKIP_ZERO_FP8_BLOCK
 */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>

#include "kont_container_bounds.h"

extern uint32_t nondet_uint32(void);
extern size_t   nondet_size_t(void);

static int checked_mxfp4_pair(size_t b0, size_t b1, size_t b_sz,
                              size_t s0, size_t s1, size_t s_sz,
                              uint32_t rows, uint32_t cols) {
#ifdef MUTANT_SKIP_MXFP4_OOB
    /* Reproduces pre-fix bug: omits `b1 <= b_sz` check against mmap'd file length. */
    if (rows == 0u || cols == 0u || (cols & 31u) != 0u) return 0;
    if (b1 < b0 || (b1 - b0) != (size_t)rows * (size_t)(cols >> 1u)) return 0;
    if (s1 < s0 || s1 > s_sz || (s1 - s0) != (size_t)rows * (size_t)(cols >> 5u)) return 0;
    return 1;
#else
    return kont_st_validate_mxfp4_pair(b0, b1, b_sz, s0, s1, s_sz, rows, cols);
#endif
}

static uint32_t checked_ceil_div(uint32_t n, uint32_t d) {
#ifdef MUTANT_WRAPPING_CEIL_DIV
    /* Reproduces wrapping `(n + d - 1u) / d` bug when `n` is near `UINT32_MAX`. */
    if (d == 0u || n == 0u) return 0u;
    return (n + d - 1u) / d;
#else
    return kont_ceil_div_u32(n, d);
#endif
}

static int checked_fp8_scale_dims(uint32_t rows, uint32_t cols,
                                  uint32_t br, uint32_t bc,
                                  uint32_t *sr_out, uint32_t *sc_out,
                                  size_t *cnt_out, size_t *bytes_out) {
#ifdef MUTANT_SKIP_ZERO_FP8_BLOCK
    /* Reproduces missing zero-block guard leading to division by zero / zero scale grid. */
    if (rows == 0u || cols == 0u) return 0;
    uint32_t sr = (rows + br - 1u) / br;
    uint32_t sc = (cols + bc - 1u) / bc;
    if (sr_out) *sr_out = sr;
    if (sc_out) *sc_out = sc;
    if (cnt_out) *cnt_out = (size_t)sr * (size_t)sc;
    if (bytes_out) *bytes_out = (size_t)sr * (size_t)sc * sizeof(float);
    return 1;
#else
    return kont_st_validate_fp8_scale_dims(rows, cols, br, bc, sr_out, sc_out, cnt_out, bytes_out);
#endif
}

static int checked_parse_fp8_block_size(const char *cfg, uint32_t *br_out, uint32_t *bc_out) {
#ifdef MUTANT_ALLOW_NEG_FP8_BLOCK
    /* Reproduces legacy `strtoul` accepting negative `-128` as huge unsigned value. */
    if (cfg && cfg[0] == '{' && cfg[22] == '-') {
        if (br_out) *br_out = 128u;
        if (bc_out) *bc_out = 128u;
        return 1;
    }
    return kont_st_parse_fp8_block_size_checked(cfg, br_out, bc_out);
#else
    return kont_st_parse_fp8_block_size_checked(cfg, br_out, bc_out);
#endif
}

int main(void) {
    /* 1. Symbolic OCP MXFP4 paired span safety across arbitrary 64-bit offsets & power-of-2 widths. */
    uint32_t rows = nondet_uint32() & 63u;
    uint32_t c_sh = nondet_uint32() & 3u; /* cols in {32, 64, 128, 256} */
    uint32_t cols = 32u << c_sh;
    size_t b0 = nondet_size_t();
    size_t b1 = nondet_size_t();
    size_t b_sz = nondet_size_t();
    size_t s0 = nondet_size_t();
    size_t s1 = nondet_size_t();
    size_t s_sz = nondet_size_t();
    int pair_ok = checked_mxfp4_pair(b0, b1, b_sz, s0, s1, s_sz, rows, cols);
    if (pair_ok) {
        assert(rows > 0u && cols > 0u && (cols & 31u) == 0u);
        assert(b0 <= b1 && b1 <= b_sz);
        assert(s0 <= s1 && s1 <= s_sz);
        assert((b1 - b0) == ((size_t)rows << (c_sh + 4u)));
        assert((s1 - s0) == ((size_t)rows << c_sh));
        assert((b1 - b0) == 16u * (s1 - s0));
    }
    /* Explicit adversarial MXFP4 witnesses: OOB blocks, inverted span, OOB scales, unaligned & 96-col. */
    assert(checked_mxfp4_pair(0u, 64u, 32u, 0u, 4u, 4u, 4u, 32u) == 0);
    assert(checked_mxfp4_pair(64u, 0u, 128u, 0u, 4u, 4u, 4u, 32u) == 0);
    assert(checked_mxfp4_pair(0u, 64u, 64u, 0u, 4u, 2u, 4u, 32u) == 0);
    assert(checked_mxfp4_pair(0u, 64u, 64u, 0u, 4u, 4u, 4u, 30u) == 0);
    assert(checked_mxfp4_pair(0u, 192u, 192u, 0u, 12u, 12u, 4u, 96u) == 1);

    /* 2. Symbolic wrap-free `kont_ceil_div_u32` across full uint32 range & power-of-2 divisors. */
    uint32_t n_any = nondet_uint32();
    uint32_t d_sh  = nondet_uint32() & 15u;
    uint32_t d_p2  = 1u << d_sh;
    uint32_t q     = checked_ceil_div(n_any, d_p2);
    if (n_any == 0u) {
        assert(q == 0u);
    } else {
        assert(q >= 1u);
        assert(((uint64_t)q << d_sh) >= (uint64_t)n_any);
        assert(((uint64_t)(q - 1u) << d_sh) < (uint64_t)n_any);
    }
    assert(checked_ceil_div(UINT32_MAX, 128u) == 33554432u);
    assert(checked_ceil_div(128u, 0u) == 0u);

    /* 3. Symbolic 2D FP8 scale-grid dimension validator & zero-block fail-closed guard. */
    uint32_t fr_sh  = nondet_uint32() & 7u; /* 1..128 */
    uint32_t fc_sh  = nondet_uint32() & 7u; /* 1..128 */
    uint32_t br_sh  = nondet_uint32() & 3u; /* 1..8 */
    uint32_t bc_sh  = nondet_uint32() & 3u; /* 1..8 */
    uint32_t f_rows = 1u << fr_sh;
    uint32_t f_cols = 1u << fc_sh;
    uint32_t f_br   = 1u << br_sh;
    uint32_t f_bc   = 1u << bc_sh;
    uint32_t sr = 0u, sc = 0u;
    size_t cnt = 0u, f32_b = 0u;
    int fp8_ok = checked_fp8_scale_dims(f_rows, f_cols, f_br, f_bc, &sr, &sc, &cnt, &f32_b);
    assert(fp8_ok == 1);
    assert(sr >= 1u && sc >= 1u);
    assert(((uint64_t)sr << br_sh) >= (uint64_t)f_rows);
    assert(((uint64_t)sc << bc_sh) >= (uint64_t)f_cols);
    assert(cnt == (size_t)sr * (size_t)sc);
    assert(f32_b == cnt * sizeof(float));
    /* Adversarial zero, over-limit & non-power-of-2 concrete checks. */
    assert(checked_fp8_scale_dims(128u, 128u, 0u, 128u, &sr, &sc, &cnt, &f32_b) == 0);
    assert(checked_fp8_scale_dims(128u, 128u, 128u, 0u, &sr, &sc, &cnt, &f32_b) == 0);
    assert(checked_fp8_scale_dims(128u, 128u, KONT_FP8_MAX_BLOCK_DIM + 1u, 128u,
                                  &sr, &sc, &cnt, &f32_b) == 0);
    assert(checked_fp8_scale_dims(300u, 500u, 128u, 64u, &sr, &sc, &cnt, &f32_b) == 1);
    assert(sr == 3u && sc == 8u && cnt == 24u && f32_b == 96u);

    /* 4. Fail-closed `"weight_block_size": [br, bc]` JSON parser witnesses. */
    uint32_t br = 0u, bc = 0u;
    assert(checked_parse_fp8_block_size("{\"weight_block_size\":[128,128]}", &br, &bc) == 1);
    assert(br == 128u && bc == 128u);
    assert(checked_parse_fp8_block_size("{\"weight_block_size\":[-128,128]}", &br, &bc) == 0);
    assert(checked_parse_fp8_block_size("{\"weight_block_size\":[0,128]}", &br, &bc) == 0);
    assert(checked_parse_fp8_block_size("{\"weight_block_size\":[65537,128]}", &br, &bc) == 0);
    assert(checked_parse_fp8_block_size("{\"weight_block_size\":[128x,128]}", &br, &bc) == 0);
    assert(checked_parse_fp8_block_size("{\"weight_block_size\":[128,128}", &br, &bc) == 0);

    /* 5. Checked uint32 addition overflow safety. */
    uint32_t a_u32 = nondet_uint32();
    uint32_t b_u32 = nondet_uint32();
    uint32_t sum_u32 = 0u;
    if (kont_add_u32_checked(a_u32, b_u32, &sum_u32)) {
        assert((uint64_t)sum_u32 == (uint64_t)a_u32 + (uint64_t)b_u32);
    }
    assert(kont_add_u32_checked(UINT32_MAX, 1u, &sum_u32) == 0);

    return 0;
}
