/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   NVIDIA CUDA Split-8 Bounded-SMEM Flash-MLA (DAG Bit 25), FastCommodity
 *   Split-SoA `Q8_0` GDN State (DAG Bit 26), and Tier-3 Speculative Parallel
 *   Hydrate Contiguous Prefix + Zero-Leak Trailing Slab Release.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check --unwind 16
 * CBMC_MUTANTS: MUTANT_SPLIT_GAP MUTANT_SMEM_OVERFLOW MUTANT_Q8_WRONG_BYTES MUTANT_LEAK_TRAILING_SLAB
 */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>

#include "kont_dag_desc.h"
#include "dag_desc.c"

extern uint32_t nondet_uint32(void);
extern int32_t  nondet_int32(void);

#define CU_MLA_SPLITS 8u
#define CU_FA_BC      16u
#define CU_FA_BD      32u

static uint32_t checked_split_chunk(uint32_t kv_len) {
#ifdef MUTANT_SPLIT_GAP
    /* Floor division drops trailing `kv_len % 8` tokens whenever `kv_len % 8 != 0`. */
    return kv_len / CU_MLA_SPLITS;
#else
    return (kv_len + CU_MLA_SPLITS - 1u) / CU_MLA_SPLITS;
#endif
}

static size_t checked_splitk_mla_smem_bytes(uint32_t r_kv, uint32_t d_rope, uint32_t kv_len) {
#ifdef MUTANT_SMEM_OVERFLOW
    /* Unbounded naive SMEM staging entire latent tile in shared memory exceeds 48 KiB. */
    return (size_t)r_kv * (size_t)kv_len * sizeof(float) + (size_t)d_rope * sizeof(float);
#else
    (void)r_kv;
    (void)d_rope;
    (void)kv_len;
    return ((size_t)CU_FA_BD + (size_t)CU_FA_BC * (size_t)CU_FA_BD +
            2u * (size_t)CU_FA_BC + 4u) * sizeof(float);
#endif
}

static size_t checked_gdn_q8_head_bytes(uint32_t d_k, uint32_t d_v) {
#ifdef MUTANT_Q8_WRONG_BYTES
    /* Omits per-32 FP16 scale bytes, breaking exact Split-SoA Q8_0 17/64 layout. */
    return (size_t)d_v * (size_t)d_k;
#else
    return (size_t)d_v * ((size_t)d_k + (size_t)(d_k >> 5u) * 2u);
#endif
}

int main(void) {
    /* 1. Symbolic Split-8 Flash-MLA disjoint exact cover over `[0, kv_len)`. */
    uint32_t kv_len = 1u + (nondet_uint32() & 4095u); /* 1..4096 */
    uint32_t chunk  = checked_split_chunk(kv_len);
    uint32_t covered = 0u;
    uint32_t prev_end = 0u;
    for (uint32_t s = 0u; s < CU_MLA_SPLITS; ++s) {
        uint32_t t0 = s * chunk;
        uint32_t t1 = (t0 >= kv_len) ? t0 : ((t0 + chunk < kv_len) ? (t0 + chunk) : kv_len);
        if (t0 < t1) {
            assert(t0 == prev_end);
            assert(t1 <= kv_len);
            covered += (t1 - t0);
            prev_end = t1;
        }
    }
    assert(covered == kv_len);
    assert(prev_end == kv_len);

    /* 2. Symbolic constant bounded SMEM (`2,320 B <= 48 KiB`) independent of `r_kv`/`d_rope`/`kv_len`. */
    uint32_t r_kv   = 64u + ((nondet_uint32() & 15u) * 64u);   /* 64..1024 */
    uint32_t d_rope = 32u + ((nondet_uint32() & 3u) * 32u);    /* 32..128 */
    uint32_t big_kv = 64u + (nondet_uint32() & 4095u);
    size_t smem = checked_splitk_mla_smem_bytes(r_kv, d_rope, big_kv);
    assert(smem == 2320u);
    assert(smem <= 49152u);

    /* 3. Symbolic Split-SoA Q8_0 GDN state exact `17/64` footprint (3.76x BW reduction). */
    uint32_t k_blks = 1u + (nondet_uint32() & 7u); /* d_k in {32, 64, ..., 256} */
    uint32_t d_k    = k_blks * 32u;
    uint32_t d_v    = 32u + ((nondet_uint32() & 7u) * 32u); /* 32..256 */
    size_t q8_bytes  = checked_gdn_q8_head_bytes(d_k, d_v);
    size_t f32_bytes = (size_t)d_k * (size_t)d_v * sizeof(float);
    assert(q8_bytes * 64u == f32_bytes * 17u);
    assert(q8_bytes < f32_bytes);

    /* 4. Symbolic DAG Bit 25 (`KONT_DAG_CUDA_SPLITK_MLA`) & Bit 26 (`KONT_DAG_CUDA_GDN_STATE_Q8`). */
    kont_dag_desc_t d_audit, d_fast;
    kont_dag_desc_init_default(&d_audit, 1u);
    kont_dag_desc_init_default(&d_fast, 0u);
    assert(kont_dag_desc_validate(&d_audit, 1u) == 1);
    assert(kont_dag_desc_validate(&d_fast, 0u) == 1);

    uint32_t pos_any  = nondet_uint32();
    uint32_t topk_any = nondet_uint32() & 7u;
    assert(kont_dag_cuda_splitk_mla(&d_audit, pos_any, topk_any) ==
           ((topk_any < 2u && pos_any >= 63u) ? 1 : 0));

    /* Bit 26 MUST fail closed under Audit0ULP or deterministic_gemm == 1. */
    assert(kont_dag_cuda_gdn_state_q8_allowed(&d_audit, 1) == 0);
    assert(kont_dag_cuda_gdn_state_q8_allowed(&d_audit, 0) == 0);
    assert(kont_dag_cuda_gdn_state_q8_allowed(&d_fast, 1) == 0);
    kont_dag_desc_t fast_q8 = d_fast;
    fast_q8.flags |= KONT_DAG_CUDA_GDN_STATE_Q8;
    fast_q8.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&fast_q8);
    assert(kont_dag_desc_validate(&fast_q8, 0u) == 1);
    assert(kont_dag_desc_validate(&fast_q8, 1u) == 0);
    assert(kont_dag_cuda_gdn_state_q8_allowed(&fast_q8, 0) == 1);
    assert(kont_dag_cuda_gdn_state_q8_allowed(&fast_q8, 1) == 0);

    /* 5. Symbolic Tier-3 speculative parallel hydrate: contiguous prefix + zero-leak trailing release. */
    uint32_t n_blocks   = 1u + (nondet_uint32() & 7u); /* 1..8 */
    uint32_t max_blocks = 1u + (nondet_uint32() & 7u); /* 1..8 */
    int32_t  bids[8];
    uint32_t total_alloc = 0u;
    for (uint32_t i = 0u; i < n_blocks; ++i) {
        int32_t hit = (nondet_uint32() & 1u) ? (int32_t)i : -1;
        bids[i] = hit;
        if (hit >= 0) total_alloc++;
    }

    uint32_t limit = (n_blocks < max_blocks) ? n_blocks : max_blocks;
    uint32_t prefix_len = 0u;
    while (prefix_len < limit && bids[prefix_len] >= 0) {
        prefix_len++;
    }

    uint32_t released = 0u;
#ifdef MUTANT_LEAK_TRAILING_SLAB
    /* Bug: forgets to release speculatively hydrated slabs strictly after the first miss. */
    released = 0u;
#else
    for (uint32_t i = prefix_len; i < n_blocks; ++i) {
        if (bids[i] >= 0) released++;
    }
#endif
    uint32_t live_after_assemble = total_alloc - released;
    assert(prefix_len <= max_blocks);
    assert(prefix_len + released == total_alloc);
    assert(live_after_assemble == prefix_len);
    /* Sequence release frees exact `prefix_len` slabs -> zero leaks. */
    assert(live_after_assemble - prefix_len == 0u);

    return 0;
}
