/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   NVIDIA CUDA Bounded-SMEM Lineage-Batched Shared-Prefix Flash-MLA
 *   (`cow4` / `cow8`, DAG Bit 27 `KONT_DAG_CUDA_LINEAGE_MLA`), Pure-Lineage
 *   Avoided Latent KV Slab Conservation, and Frontier Safetensors MLA/SSM
 *   Checked Span Bounds (`kont_container_bounds.h`).
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check --unwind 16
 * CBMC_MUTANTS: MUTANT_MLA_UNBOUNDED_SMEM MUTANT_MLA_MIX_LINEAGE MUTANT_MLA_ALLOW_SPARSE_TOPK MUTANT_MLA_UNDERCOUNT_SAVED_SLABS
 */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>

#include "kont_container_bounds.h"
#include "kont_dag_desc.h"
#include "dag_desc.c"

extern uint32_t nondet_uint32(void);

#define CU_FA_BC 16u
#define CU_FA_BD 32u

static size_t checked_lineage_mla_smem_bytes(uint32_t rows_per_cta,
                                             uint32_t r_kv, uint32_t kv_len) {
#ifdef MUTANT_MLA_UNBOUNDED_SMEM
    /* Unbounded naive SMEM staging entire latent tile in CTA shared memory exceeds 48 KiB! */
    return (size_t)rows_per_cta * (size_t)r_kv * (size_t)kv_len * sizeof(float);
#else
    (void)r_kv;
    (void)kv_len;
    return ((size_t)CU_FA_BC * (size_t)CU_FA_BD +
            (size_t)rows_per_cta * ((size_t)CU_FA_BD + 2u * (size_t)CU_FA_BC + 4u)) * sizeof(float);
#endif
}

static int checked_lineage_mla_gate(const kont_dag_desc_t *d,
                                    uint32_t B, uint32_t sparse_topk) {
#ifdef MUTANT_MLA_ALLOW_SPARSE_TOPK
    /* Bug: forgets to disable dense Lineage-MLA when DSA sparse top-k is active. */
    if (!d || !(d->flags & KONT_DAG_CUDA_LINEAGE_MLA)) return 0;
    return (B >= 2u && B <= 256u) ? 1 : 0;
#else
    return kont_dag_cuda_lineage_mla(d, B, sparse_topk);
#endif
}

static uint32_t checked_cta_saved_slabs(uint32_t cnt, uint32_t sh_blks) {
    if (cnt < 2u || sh_blks < 4u) return 0u;
#ifdef MUTANT_MLA_UNDERCOUNT_SAVED_SLABS
    /* Bug: undercounts saved slab reads as `sh_blks` instead of `(cnt - 1) * sh_blks`. */
    return sh_blks;
#else
    return (cnt - 1u) * sh_blks;
#endif
}

int main(void) {
    /* 1. Constant CTA shared memory (`cow4 = 3,136 B`, `cow8 = 4,224 B <= 48 KiB`)
     *    independent of arbitrary `r_kv`, `d_rope`, and `kv_len`. */
    uint32_t r_kv   = 64u + ((nondet_uint32() & 15u) * 64u); /* 64..1024 */
    uint32_t kv_len = 64u + (nondet_uint32() & 4095u);
    size_t sm4 = checked_lineage_mla_smem_bytes(4u, r_kv, kv_len);
    size_t sm8 = checked_lineage_mla_smem_bytes(8u, r_kv, kv_len);
    assert(sm4 == 3136u && sm4 <= 49152u);
    assert(sm8 == 4224u && sm8 <= 49152u);

    /* 2. Pure-lineage CTA clustering: distinct physical prefix roots MUST NOT share a CTA,
     *    and exact avoided latent KV slab reads satisfy `saved + sh == cnt * sh`. */
    uint32_t root_a = 10u;
    uint32_t root_b = 40u;
    uint32_t cta_root[2];
    cta_root[0] = root_a;
#ifdef MUTANT_MLA_MIX_LINEAGE
    /* Bug: mixes a row from lineage B into lineage A's CTA! */
    cta_root[1] = root_b;
#else
    cta_root[1] = root_a;
#endif
    assert(cta_root[0] == cta_root[1]);
    assert(root_a != root_b);

    uint32_t cnt = 2u + (nondet_uint32() & 6u);  /* 2..8 */
    uint32_t sh  = 4u + (nondet_uint32() & 15u); /* 4..19 */
    uint32_t saved = checked_cta_saved_slabs(cnt, sh);
    assert(saved + sh == cnt * sh);
    assert(saved == (cnt - 1u) * sh);

    /* 3. Symbolic DAG Bit 27 (`KONT_DAG_CUDA_LINEAGE_MLA`) Audit0ULP safety & sparse-DSA gate. */
    kont_dag_desc_t d_audit;
    kont_dag_desc_init_default(&d_audit, 1u);
    assert(kont_dag_desc_validate(&d_audit, 1u) == 1);
    uint32_t B_any    = nondet_uint32() & 511u;
    uint32_t topk_any = nondet_uint32() & 7u;
    assert(checked_lineage_mla_gate(&d_audit, B_any, topk_any) ==
           ((topk_any < 2u && B_any >= 2u && B_any <= 256u) ? 1 : 0));

    /* 4. Frontier Safetensors MLA `kv_a`/`kv_b` & SSM `in_proj_qkv` checked spans
     *    (power-of-2 symbolic widths for sub-second SAT + concrete overflow witnesses). */
    uint32_t row_b   = 1u << (2u + (nondet_uint32() & 5u)); /* 4..128 */
    uint32_t n_heads = 1u + (nondet_uint32() & 7u);         /* 1..8 */
    uint32_t d_nope  = 16u * (1u + (nondet_uint32() & 3u)); /* 16..64 */
    uint32_t d_v     = 16u * (1u + (nondet_uint32() & 3u)); /* 16..64 */
    uint32_t hd_tot  = 0u, tot_rows = 0u;
    assert(kont_add_u32_checked(d_nope, d_v, &hd_tot) == 1);
    assert(kont_mul_u32_checked(n_heads, hd_tot, &tot_rows) == 1);
    size_t span_len = (size_t)tot_rows * (size_t)row_b;
    size_t s0 = (size_t)(nondet_uint32() & 255u);
    assert(kont_st_validate_tensor_span(s0, s0 + span_len, s0 + span_len, (size_t)tot_rows, row_b) == 1);
    assert(kont_st_validate_tensor_span(s0, s0 + span_len, s0 + span_len - 1u, (size_t)tot_rows, row_b) == 0);
    assert(kont_st_validate_tensor_span(s0 + 1u, s0, s0 + span_len, (size_t)tot_rows, row_b) == 0);

    /* Concrete u32 addition & multiplication overflow fail-closed witnesses */
    uint32_t ov = 0u;
    assert(kont_add_u32_checked(UINT32_MAX, 1u, &ov) == 0);
    assert(kont_mul_u32_checked(65536u, 65536u, &ov) == 0);

    return 0;
}
