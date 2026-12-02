/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness #13:
 *   1. Exact PTQ1_0 <-> Split-SoA Q2T strided 16/8/2 trit bijection across
 *      symbolic byte `uint8_t b` and symbolic element `idx in [0..127]`.
 *   2. IEEE-754 FP16 magic `0x6400 | q - 1025.0h` exact ternary mapping.
 *   3. `dag_desc.c` fail-closed custody non-downgrade for `KONT_DAG_METAL_PTQ1_Q2T`,
 *      `KONT_DAG_METAL_GDN_STATE_F16`, and `KONT_DAG_METAL_PTQ1_AMX_PREFILL`.
 *   4. Zero-OOB padded AMX batch bounds (`align = 8` for `B<=24`, `align = 64` for `B>=25`).
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_ALLOW_GDN_F16_IN_AUDIT MUTANT_ALLOW_PTQ1_AMX_IN_AUDIT MUTANT_WRONG_PTQ1_INDEX_DIV5 MUTANT_UNPADDED_AMX_B
 */

#include <assert.h>
#include <stdint.h>

#include "kont_dag_desc.h"
#include "dag_desc.c"

extern uint8_t  nondet_uint8(void);
extern uint32_t nondet_uint32(void);
extern void __CPROVER_assume(int);

static uint32_t ptq1_pow3(uint32_t n) {
    return (n == 0u) ? 1u : ((n == 1u) ? 3u : ((n == 2u) ? 9u : ((n == 3u) ? 27u : 81u)));
}

/* Exact C11 mirror of `q2t_ptq1_trit_q_at` in `shaders_q2t.h`. */
static uint32_t q2t_trit_q_strided(uint8_t byte_val, uint32_t idx, uint32_t *byte_idx_out) {
    uint32_t n;
#ifdef MUTANT_WRONG_PTQ1_INDEX_DIV5
    if (idx < 80u) { *byte_idx_out = idx / 5u; n = idx % 5u; }
    else if (idx < 120u) { uint32_t r = idx - 80u; *byte_idx_out = 16u + r / 5u; n = r % 5u; }
    else { uint32_t r = idx - 120u; *byte_idx_out = 24u + (r >> 2u); n = r & 3u; }
#else
    if (idx < 80u) {
        n = idx >> 4u;
        *byte_idx_out = idx & 15u;
    } else if (idx < 120u) {
        uint32_t r = idx - 80u;
        n = r >> 3u;
        *byte_idx_out = 16u + (r & 7u);
    } else {
        uint32_t r = idx - 120u;
        n = r >> 1u;
        *byte_idx_out = 24u + (r & 1u);
    }
#endif
    uint32_t pw = ptq1_pow3(n);
    uint8_t rem = (uint8_t)((uint32_t)byte_val * pw);
    return ((uint32_t)rem * 3u) >> 8u;
}

int main(void) {
    /* 1. Symbolic PTQ1_0 <-> Q2T strided 16/8/2 bijection & 2-bit roundtrip. */
    uint8_t  b   = nondet_uint8();
    uint32_t idx = nondet_uint32();
    __CPROVER_assume(idx < 128u);

    uint32_t bi = 0u;
    uint32_t q = q2t_trit_q_strided(b, idx, &bi);
    assert(bi < 26u);
    assert(q <= 2u);

    /* Canonical inverse map from (bi, n) back to exact element index in [0..127] */
    uint32_t ref_bi, ref_n;
    if (idx < 80u)       { ref_n = idx / 16u;        ref_bi = idx % 16u; }
    else if (idx < 120u) { ref_n = (idx - 80u) / 8u; ref_bi = 16u + ((idx - 80u) % 8u); }
    else                 { ref_n = (idx - 120u) / 2u; ref_bi = 24u + ((idx - 120u) % 2u); }
    assert(bi == ref_bi);
    uint8_t ref_rem = (uint8_t)((uint32_t)b * ptq1_pow3(ref_n));
    int32_t ref_t   = (int32_t)(((uint32_t)ref_rem * 3u) >> 8u) - 1;

    /* Pack into 2-bit slot of uint32 word and unpack via IEEE-754 0x6400 FP16 magic */
    uint32_t bit_off = (idx & 15u) * 2u;
    uint32_t packed_word = q << bit_off;
    uint32_t unpacked_q = (packed_word >> bit_off) & 3u;
    assert(unpacked_q == q);
    uint16_t h16_bits = (uint16_t)(0x6400u | unpacked_q);
    uint32_t h16_exp  = (h16_bits >> 10u) & 0x1Fu;
    uint32_t h16_man  = h16_bits & 0x3FFu;
    assert(h16_exp == 25u);
    assert(h16_man == unpacked_q);
    int32_t magic_t = (int32_t)(1024u + h16_man) - 1025;
    assert(magic_t == ref_t);
    assert(magic_t >= -1 && magic_t <= 1);

    /* 2. Fail-closed Scheme DAG custody checks for all 3 Wave A flags. */
    kont_dag_desc_t def_audit, def_fast;
    kont_dag_desc_init_default(&def_audit, 1u);
    kont_dag_desc_init_default(&def_fast, 0u);
    assert(kont_dag_desc_validate(&def_audit, 1u) == 1);
    assert(kont_dag_desc_validate(&def_fast, 0u) == 1);

    /* Q2T is lossless bijective -> allowed in BOTH Audit0ULP and FastCommodity! */
    assert(kont_dag_metal_ptq1_q2t_allowed(&def_audit) == 1);
    assert(kont_dag_metal_ptq1_q2t_allowed(&def_fast) == 1);

    /* GDN_STATE_F16 and PTQ1_AMX_PREFILL MUST fail closed under Audit0ULP! */
    assert(kont_dag_metal_gdn_state_f16_allowed(&def_audit, 1) == 0);
    assert(kont_dag_metal_gdn_state_f16_allowed(&def_audit, 0) == 0);
    assert(kont_dag_metal_gdn_state_f16_allowed(&def_fast,  1) == 0);
    assert(kont_dag_metal_gdn_state_f16_allowed(&def_fast,  0) == 1);

    assert(kont_dag_metal_ptq1_amx_allowed(&def_audit, 1) == 0);
    assert(kont_dag_metal_ptq1_amx_allowed(&def_audit, 0) == 0);
    assert(kont_dag_metal_ptq1_amx_allowed(&def_fast,  1) == 0);
    assert(kont_dag_metal_ptq1_amx_allowed(&def_fast,  0) == 1);

    kont_dag_desc_t bad_gdn = def_audit;
    bad_gdn.flags |= KONT_DAG_METAL_GDN_STATE_F16;
    bad_gdn.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&bad_gdn);
#ifdef MUTANT_ALLOW_GDN_F16_IN_AUDIT
    int32_t v_gdn = 1;
#else
    int32_t v_gdn = kont_dag_desc_validate(&bad_gdn, 1u);
#endif
    assert(v_gdn == 0);

    kont_dag_desc_t bad_amx = def_audit;
    bad_amx.flags |= KONT_DAG_METAL_PTQ1_AMX_PREFILL;
    bad_amx.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&bad_amx);
#ifdef MUTANT_ALLOW_PTQ1_AMX_IN_AUDIT
    int32_t v_amx = 1;
#else
    int32_t v_amx = kont_dag_desc_validate(&bad_amx, 1u);
#endif
    assert(v_amx == 0);

    /* 3. Symbolic zero-OOB padded AMX batch bounds across arbitrary B in [2..256]. */
    uint32_t B = nondet_uint32();
    __CPROVER_assume(B >= 2u && B <= 256u);
    uint32_t align = (B >= 25u) ? 64u : 8u;
#ifdef MUTANT_UNPADDED_AMX_B
    uint32_t B_pad = B;
#else
    uint32_t B_pad = (B + align - 1u) & ~(align - 1u);
#endif
    assert(B_pad >= B);
    assert((B_pad % align) == 0u);
    assert(B_pad < B + align);

    return 0;
}
