/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking Harness for:
 *   - REQ-EMMU-32: Per-Tensor Independent Open Strata & Native 256-Weight Super-Blocks (IQ4_XS, Q4_K)
 *   - REQ-EMMU-33: Zero-Sync Single-CB Multi-Layer VPT Invariants
 *
 * Red-team mutants (`-DMUTANT=1..8`) inject safety violations and MUST be killed (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_gpu_vpt.h"

#ifndef MUTANT
#define MUTANT 0
#endif

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. Super-block (256-weight) dtype byte length & alignment checks */
    uint32_t rows = nondet_u32() & 0x3Fu;
    uint32_t cols = (nondet_u32() & 0x07u) * 256u;
    uint32_t dt = nondet_u32() & 7u;

    uint64_t tb = 0ULL;
    int ok_tb = kont_gpu_vpt_dtype_tensor_bytes(rows, cols, dt, &tb);
#if MUTANT == 1
    if (rows > 0u && cols > 0u && dt >= 4u) { ok_tb = 1; tb = 136ULL; }
#elif MUTANT == 2
    uint32_t bad_cols = cols + 128u; /* divisible by 32, NOT by 256! */
    if (rows > 0u && (dt == KONT_GPU_VPT_DTYPE_IQ4_XS || dt == KONT_GPU_VPT_DTYPE_Q4_K)) {
        cols = bad_cols; ok_tb = 1; tb = 136ULL;
    }
#endif
    if (ok_tb) {
        assert(rows > 0u && cols > 0u);
        assert(dt <= 3u);
        uint32_t grp = kont_gpu_vpt_dtype_group_weights(dt);
        uint32_t blk = kont_gpu_vpt_dtype_block_bytes(dt);
        assert((cols & (grp - 1u)) == 0u);
        assert(tb == (uint64_t)rows * (uint64_t)(cols / grp) * (uint64_t)blk);
    }

    /* Exact Qwen4-35B-A3B witness checks (512x2048 IQ4_XS = 557,056 B; 2048x512 Q4_K = 589,824 B) */
    uint64_t qwen_g = 0ULL, qwen_d = 0ULL;
    assert(kont_gpu_vpt_dtype_tensor_bytes(512u, 2048u, KONT_GPU_VPT_DTYPE_IQ4_XS, &qwen_g) == 1 && qwen_g == 557056ULL);
    assert(kont_gpu_vpt_dtype_tensor_bytes(2048u, 512u, KONT_GPU_VPT_DTYPE_Q4_K,   &qwen_d) == 1 && qwen_d == 589824ULL);

    /* 2. Independent per-tensor open strata validation (e.g., gate/up in Window 0, down in Window 1) */
    kont_gpu_stratum_desc_t strata[4];
    for (uint32_t i = 0u; i < 4u; ++i) {
        strata[i].base_gpu_va = (uint64_t)(i + 1u) * 0x10000000ULL;
        strata[i].byte_len = 0x01000000ULL;
        strata[i].retire_epoch = 0ULL;
        strata[i].host_base_ptr = NULL;
        strata[i].metal_buf_opaque = NULL;
        strata[i].active = (i < 3u) ? 1u : 0u;
        strata[i].refcount = 0u;
        strata[i].stratum_kind = i;
        strata[i].flags = 0u;
    }

    kont_gpu_expert_pte_t pte = {0};
    pte.stratum_id      = nondet_u32() & 3u;
    pte.up_stratum_id   = nondet_u32() & 3u;
    pte.down_stratum_id = nondet_u32() & 3u;
    pte.dtype_flags     = KONT_GPU_VPT_PACK_DTYPES(KONT_GPU_VPT_DTYPE_IQ4_XS,
                                                   KONT_GPU_VPT_DTYPE_IQ4_XS,
                                                   KONT_GPU_VPT_DTYPE_Q4_K)
                        | KONT_GPU_VPT_PER_TENSOR_STRATA_BIT
                        | KONT_GPU_VPT_PTE_VALID_BIT;
    pte.gate_gpu_va = nondet_u64();
    pte.up_gpu_va   = nondet_u64();
    pte.down_gpu_va = nondet_u64();
    pte.gate_bytes  = nondet_u32() & 0xFFFFu;
    pte.up_bytes    = nondet_u32() & 0xFFFFu;
    pte.down_bytes  = nondet_u32() & 0xFFFFu;

    int ok_pte = kont_gpu_vpt_pte_valid(&pte, strata, 4u);
#if MUTANT == 3
    if (pte.down_stratum_id == 3u) ok_pte = 1; /* Accept inactive down stratum! */
#elif MUTANT == 4
    if (pte.up_stratum_id == 3u) ok_pte = 1;   /* Accept inactive up stratum! */
#elif MUTANT == 5
    if (pte.down_stratum_id < 3u && pte.down_bytes > 0u) {
        pte.down_gpu_va = strata[pte.down_stratum_id].base_gpu_va + strata[pte.down_stratum_id].byte_len;
        ok_pte = 1; /* Accept OOB down_gpu_va in Window 1! */
    }
#endif
    if (ok_pte) {
        assert(pte.stratum_id < 3u && strata[pte.stratum_id].active == 1u);
        assert(pte.up_stratum_id < 3u && strata[pte.up_stratum_id].active == 1u);
        assert(pte.down_stratum_id < 3u && strata[pte.down_stratum_id].active == 1u);
        assert(pte.gate_gpu_va >= strata[pte.stratum_id].base_gpu_va);
        assert(pte.gate_gpu_va + pte.gate_bytes <= strata[pte.stratum_id].base_gpu_va + strata[pte.stratum_id].byte_len);
        assert(pte.up_gpu_va >= strata[pte.up_stratum_id].base_gpu_va);
        assert(pte.up_gpu_va + pte.up_bytes <= strata[pte.up_stratum_id].base_gpu_va + strata[pte.up_stratum_id].byte_len);
        assert(pte.down_gpu_va >= strata[pte.down_stratum_id].base_gpu_va);
        assert(pte.down_gpu_va + pte.down_bytes <= strata[pte.down_stratum_id].base_gpu_va + strata[pte.down_stratum_id].byte_len);
    }

    /* 3. Per-PTE mixed IQ4_XS + Q4_K byte coverage */
    uint32_t H = 256u * (1u + (nondet_u32() & 3u));
    uint32_t F = 256u * (1u + (nondet_u32() & 1u));
    kont_gpu_expert_pte_t p2 = {0};
    p2.dtype_flags = KONT_GPU_VPT_PACK_DTYPES(KONT_GPU_VPT_DTYPE_IQ4_XS,
                                              KONT_GPU_VPT_DTYPE_IQ4_XS,
                                              KONT_GPU_VPT_DTYPE_Q4_K);
    p2.gate_bytes = nondet_u32() & 0x3FFFFFu;
    p2.up_bytes   = nondet_u32() & 0x3FFFFFu;
    p2.down_bytes = nondet_u32() & 0x3FFFFFu;

    int ok_cov = kont_gpu_vpt_pte_dtype_covers(&p2, H, F);
#if MUTANT == 6
    p2.gate_bytes = 0u; ok_cov = 1;
#elif MUTANT == 7
    p2.up_bytes = 0u; ok_cov = 1;
#elif MUTANT == 8
    p2.down_bytes = (uint32_t)((uint64_t)H * (F >> 8) * 136ULL); /* 136 < 144 Q4_K! */
    ok_cov = 1;
#endif
    if (ok_cov) {
        uint64_t ng = 0ULL, nu = 0ULL, nd = 0ULL;
        assert(kont_gpu_vpt_dtype_tensor_bytes(F, H, KONT_GPU_VPT_DTYPE_IQ4_XS, &ng) == 1);
        assert(kont_gpu_vpt_dtype_tensor_bytes(F, H, KONT_GPU_VPT_DTYPE_IQ4_XS, &nu) == 1);
        assert(kont_gpu_vpt_dtype_tensor_bytes(H, F, KONT_GPU_VPT_DTYPE_Q4_K,   &nd) == 1);
        assert((uint64_t)p2.gate_bytes >= ng);
        assert((uint64_t)p2.up_bytes   >= nu);
        assert((uint64_t)p2.down_bytes >= nd);
    }

    return 0;
}
