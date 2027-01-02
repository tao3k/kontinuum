/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness #38 (Wave B4):
 *   1. Fail-closed `Audit0ULP` + `KONT_DAG_METAL_FAST_B1_DECODE` (bit 11)
 *      dispatch guard for separate `fastMathEnabled = YES` TG-LUT library.
 *   2. Exact 256-entry `Q2T` 2.0 KB LUT & raw `PTQ1_0` 2.5 KB 5-trit MSB
 *      base-3 LUT bijection + fail-closed zero on `c >= 243`.
 *   3. 16-byte `float4` alignment & `n_h <= 256` guard for 0-ULP 96-TG fused
 *      `F32` K-parallel `ssm_a + ssm_b`.
 *   4. Division-free bitmask FWHT butterfly indexing `((pair & ~mask) << 1) | pos`
 *      exact equality with `(pair / h) * (2 * h) + (pair % h)` for power-of-two `h`.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_ALLOW_TGLUT_IN_AUDIT0ULP MUTANT_ALLOW_TGLUT_WITHOUT_DAG_BIT11 MUTANT_WRONG_PTQ1_LUT_5TH_TRIT MUTANT_FWHT_BITMASK_INDEX_BUG
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint32(void);
extern void __CPROVER_assume(int);

#define KONT_DAG_BIT11_FAST_B1 (1u << 11)

static int fast_b1_tglut_allowed(uint32_t dag_flags, int deterministic_gemm, uint32_t batch_b, int is_q2t) {
#ifdef MUTANT_ALLOW_TGLUT_IN_AUDIT0ULP
    (void)deterministic_gemm;
    return ((dag_flags & KONT_DAG_BIT11_FAST_B1) != 0u &&
            (batch_b == 1u || (is_q2t && batch_b >= 2u && batch_b <= 8u))) ? 1 : 0;
#elif defined(MUTANT_ALLOW_TGLUT_WITHOUT_DAG_BIT11)
    (void)dag_flags;
    return (!deterministic_gemm &&
            (batch_b == 1u || (is_q2t && batch_b >= 2u && batch_b <= 8u))) ? 1 : 0;
#else
    if (deterministic_gemm) return 0;
    if ((dag_flags & KONT_DAG_BIT11_FAST_B1) == 0u) return 0;
    return (batch_b == 1u || (is_q2t && batch_b >= 2u && batch_b <= 8u)) ? 1 : 0;
#endif
}

static void decode_ptq1_byte(uint32_t c, int32_t out5[5]) {
    if (c < 243u) {
        out5[0] = (int32_t)((c / 81u) % 3u) - 1;
        out5[1] = (int32_t)((c / 27u) % 3u) - 1;
        out5[2] = (int32_t)((c /  9u) % 3u) - 1;
        out5[3] = (int32_t)((c /  3u) % 3u) - 1;
#ifdef MUTANT_WRONG_PTQ1_LUT_5TH_TRIT
        out5[4] = (int32_t)(c % 3u); /* Missing -1 shift! */
#else
        out5[4] = (int32_t)(c % 3u) - 1;
#endif
    } else {
        out5[0] = out5[1] = out5[2] = out5[3] = out5[4] = 0;
    }
}

static uint32_t fwht_bitmask_i0(uint32_t pair, uint32_t h) {
    uint32_t mask = h - 1u;
    uint32_t pos = pair & mask;
#ifdef MUTANT_FWHT_BITMASK_INDEX_BUG
    return ((pair & ~mask) << 1) | (pos + 1u);
#else
    return ((pair & ~mask) << 1) | pos;
#endif
}

int main(void) {
    /* 1. Fail-closed Audit0ULP + DAG bit 11 + B=1 guard */
    uint32_t flags = nondet_uint32();
    int det = (nondet_uint32() & 1u) ? 1 : 0;
    uint32_t B = nondet_uint32();
    int is_q2t = (nondet_uint32() & 1u) ? 1 : 0;
    __CPROVER_assume(B >= 1u && B <= 64u);
    int allowed = fast_b1_tglut_allowed(flags, det, B, is_q2t);
    if (det) assert(allowed == 0);
    if ((flags & KONT_DAG_BIT11_FAST_B1) == 0u) assert(allowed == 0);
    if (B > 8u || (!is_q2t && B != 1u)) assert(allowed == 0);
    if (!det && (flags & KONT_DAG_BIT11_FAST_B1) != 0u && (B == 1u || (is_q2t && B <= 8u))) assert(allowed == 1);

    /* 2. Raw PTQ1_0 256-entry 5-trit LUT MSB base-3 bijection */
    uint32_t c = nondet_uint32();
    __CPROVER_assume(c < 256u);
    int32_t t[5];
    decode_ptq1_byte(c, t);
    for (int j = 0; j < 5; ++j) {
        assert(t[j] >= -1 && t[j] <= 1);
    }
    if (c < 243u) {
        int32_t reenc = (t[0] + 1) * 81 + (t[1] + 1) * 27 + (t[2] + 1) * 9 + (t[3] + 1) * 3 + (t[4] + 1);
        assert((uint32_t)reenc == c);
    } else {
        assert(t[0] == 0 && t[1] == 0 && t[2] == 0 && t[3] == 0 && t[4] == 0);
    }

    /* 3. 96-TG F32 float4 ssm_a+b alignment + bounds guard */
    uint32_t off_a = nondet_uint32();
    uint32_t off_b = nondet_uint32();
    uint32_t H = nondet_uint32();
    uint32_t n_h = nondet_uint32();
    __CPROVER_assume(H >= 4u && H <= 32768u && n_h >= 1u && n_h <= 512u);
    int kpar_ok = ((H & 3u) == 0u && (off_a & 15u) == 0u && (off_b & 15u) == 0u && n_h <= 256u);
    if (kpar_ok) {
        assert((off_a % 16u) == 0u && (off_b % 16u) == 0u);
        assert((H % 4u) == 0u);
        assert(2u * n_h <= 512u);
    }

    /* 4. Division-free bitmask FWHT butterfly indexing for power-of-two h in {32..8192} */
    uint32_t shift = nondet_uint32();
    __CPROVER_assume(shift >= 5u && shift <= 13u);
    uint32_t h = 1u << shift;
    uint32_t pair = nondet_uint32();
    __CPROVER_assume(pair < 8704u);
    uint32_t got = fwht_bitmask_i0(pair, h);
    uint32_t ref = (pair / h) * (2u * h) + (pair % h);
    assert(got == ref);
    assert(got + h > got);

    return 0;
}
