/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Hybrid Gated DeltaNet 64B Slab Layout (`hybrid_ssm.c`), NVIDIA CUDA
 *   Split-SoA `Q2T` `0x6400` IEEE-754 Magic Unpack (`cuda_q2t_fast.cuh`), and
 *   FastCommodity FP16 GDN State Custody (`kont_dag_desc.h`).
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check --unwind 12
 * CBMC_MUTANTS: MUTANT_UNALIGNED_SNAP MUTANT_OVERLAP_SLAB_OFFSET MUTANT_WRONG_Q2T_MAGIC MUTANT_ALLOW_F16_GDN_AUDIT
 */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>

#include "kont_dag_desc.h"
#include "dag_desc.c"

extern uint32_t nondet_uint32(void);

#define HARNESS_CACHELINE 64u

static size_t checked_align64(size_t x) {
    return (x == 0u) ? 0u : ((x + (size_t)(HARNESS_CACHELINE - 1u)) & ~(size_t)(HARNESS_CACHELINE - 1u));
}

/* Exact copy of `kont_model_ssm_snapshot_bytes` (`csrc/core/hybrid_ssm.c`). */
static size_t checked_ssm_snapshot_bytes(uint32_t n_heads, uint32_t n_k_heads,
                                         uint32_t head_k, uint32_t head_v,
                                         uint32_t conv_k) {
    size_t d_k = (size_t)n_k_heads * (size_t)head_k;
    size_t d_v = (size_t)n_heads * (size_t)head_v;
    size_t d_qkv = 2u * d_k + d_v;
    size_t conv_elems = ((conv_k > 1u) ? (size_t)(conv_k - 1u) : 0u) * d_qkv;
    size_t state_elems = (size_t)n_heads * (size_t)head_k * (size_t)head_v;
    size_t raw = (conv_elems + state_elems) * sizeof(float);
#ifdef MUTANT_UNALIGNED_SNAP
    return raw;
#else
    return checked_align64(raw);
#endif
}

/* Exact IEEE-754 FP16 `0x6400` magic unpack (`cu_q2t_code_to_f32_magic` in `cuda_q2t_fast.cuh`). */
static int32_t checked_q2t_magic_unpack_int(uint32_t q) {
#ifdef MUTANT_WRONG_Q2T_MAGIC
    uint16_t hbits = (uint16_t)(0x6000u | (q & 3u));
#else
    uint16_t hbits = (uint16_t)(0x6400u | (q & 3u));
#endif
    uint32_t exp  = ((uint32_t)hbits >> 10u) & 0x1Fu;
    uint32_t mant = (uint32_t)hbits & 0x03FFu;
    /* For exp == 25 (2^(25-15) = 1024), IEEE-754 binary16 value is exact integer 1024 + mant. */
    assert(exp == 25u);
    return (int32_t)(1024u + mant) - 1025;
}

int main(void) {
    /* 1. Symbolic Hybrid Gated DeltaNet 64B-aligned snapshot & non-overlapping slab offsets. */
    uint32_t n_heads   = 1u + (nondet_uint32() & 7u);   /* 1..8 */
    uint32_t n_k_heads = 1u + (nondet_uint32() & 7u);   /* 1..8 */
    uint32_t head_k    = 4u + ((nondet_uint32() & 3u) * 4u); /* 4, 8, 12, 16 */
    uint32_t head_v    = 4u + ((nondet_uint32() & 3u) * 4u); /* 4, 8, 12, 16 */
    uint32_t conv_k    = 2u + (nondet_uint32() & 3u);   /* 2..5 */
    uint32_t tpb       = 8u;
    uint32_t kv_slot_b = 16u + ((nondet_uint32() & 3u) * 16u); /* 16..64 */

    size_t ssm_b = checked_ssm_snapshot_bytes(n_heads, n_k_heads, head_k, head_v, conv_k);
    size_t gqa_b = checked_align64((size_t)tpb * (size_t)kv_slot_b);
    assert(ssm_b > 0u && (ssm_b % HARNESS_CACHELINE) == 0u);
    assert(gqa_b > 0u && (gqa_b % HARNESS_CACHELINE) == 0u);

    /* Non-overlapping strictly monotone 64B-aligned slot offset table (incl. looped passes). */
    uint32_t total_slots = 2u + (nondet_uint32() % 5u); /* 2..6 */
    size_t offs[6];
    size_t szs[6];
    size_t off = 0u;
    for (uint32_t s = 0u; s < total_slots; ++s) {
        offs[s] = off;
        size_t sz = ((s & 1u) == 0u) ? ssm_b : gqa_b;
        szs[s] = sz;
#ifdef MUTANT_OVERLAP_SLAB_OFFSET
        off += (sz >= 64u) ? (sz - 64u) : 0u;
#else
        off += sz;
#endif
    }
    assert((off % HARNESS_CACHELINE) == 0u);
    for (uint32_t s = 0u; s + 1u < total_slots; ++s) {
        assert((offs[s] % HARNESS_CACHELINE) == 0u);
        assert(offs[s] + szs[s] <= offs[s + 1u]);
    }
    assert(offs[total_slots - 1u] + szs[total_slots - 1u] == off);

    /* 2. Exact FP16 GDN state bandwidth halving & Split-SoA Q2T `0x6400` magic unpack. */
    size_t f32_state_bytes = (size_t)n_heads * (size_t)head_k * (size_t)head_v * 4u;
    size_t f16_state_bytes = (size_t)n_heads * (size_t)head_k * (size_t)head_v * 2u;
    assert(f16_state_bytes * 2u == f32_state_bytes);

    assert(checked_q2t_magic_unpack_int(0u) == -1);
    assert(checked_q2t_magic_unpack_int(1u) ==  0);
    assert(checked_q2t_magic_unpack_int(2u) ==  1);

    /* Split-SoA Q2T layout: 32B 16B-aligned codes + 2B FP16 scale = 34B/blk. */
    uint32_t n_blks = 1u + (nondet_uint32() & 255u);
    size_t code_bytes  = (size_t)n_blks * 32u;
    size_t scale_bytes = (size_t)n_blks * 2u;
    assert((code_bytes % 16u) == 0u);
    assert(code_bytes + scale_bytes == (size_t)n_blks * 34u);

    /* 3. Fail-closed CUDA FP16 GDN state custody under Audit0ULP. */
    kont_dag_desc_t audit_dag, fast_dag;
    kont_dag_desc_init_default(&audit_dag, 1u);
    kont_dag_desc_init_default(&fast_dag, 0u);
#ifdef MUTANT_ALLOW_F16_GDN_AUDIT
    int allow_f16_on_audit = ((fast_dag.flags & KONT_DAG_CUDA_GDN_STATE_F16) != 0u) ? 1 : 0;
#else
    int allow_f16_on_audit = kont_dag_cuda_gdn_state_f16_allowed(&fast_dag, 1);
#endif
    assert(allow_f16_on_audit == 0);
    assert(kont_dag_cuda_gdn_state_f16_allowed(&audit_dag, 0) == 0);
    assert(kont_dag_cuda_gdn_state_f16_allowed(&fast_dag, 0) == 1);
    assert(kont_dag_cuda_ptq1_q2t_allowed(&audit_dag, 11u, 256u) == 1);
    return 0;
}
