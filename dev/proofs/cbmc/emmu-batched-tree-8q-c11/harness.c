/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC 6.11.0 Direct C11 Verification & Red-Team Mutation Harness (ADR-0108):
 *   Low-memory (< 120 MiB RSS, < 3s) verification of `kont_simd_emmu_batched_tree.h`
 *   (8-Query SMMLA GQA + Multi-Request Batched Q8_0 GDN) + 8 Red-Team mutants!
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check --unwind 34
 * CBMC_MUTANTS: MUTANT=1 MUTANT=2 MUTANT=3 MUTANT=4 MUTANT=5 MUTANT=6 MUTANT=7 MUTANT=8
 */
#include <assert.h>
#include <stdint.h>
#include <math.h>
#define KONT_CPU_FORCE_SCALAR 1
#ifdef __CPROVER__
#define expf(x) ((x) >= 0.0f ? 1.0f : (1.0f / (1.0f - (x))))
#endif
#include "kont_simd_emmu_batched_tree.h"

#ifndef MUTANT
#define MUTANT 0
#endif

int main(void) {
    float    q[16];
    uint16_t kmin[32], kmax[32];
    uint32_t bdom[2]  = {42u, 42u};
    uint32_t bseq[2]  = {4u, 4u};
    uint8_t  btier[2] = {0u, 1u};
    int8_t   k8[64], v8[64];
    float    k8s[4] = {0.1f, 0.1f, 0.1f, 0.1f}, v8s[4] = {0.1f, 0.1f, 0.1f, 0.1f};
    uint8_t  k4[32], v4[32];
    float    k4s[4] = {0.1f, 0.1f, 0.1f, 0.1f}, v4s[4] = {0.1f, 0.1f, 0.1f, 0.1f};
    uint32_t rdom[1] = {42u};
    float    out[16];
    uint32_t kept[1] = {0u};

    for (uint32_t i = 0u; i < 16u; ++i) { q[i] = 0.25f; out[i] = 0.0f; }
    for (uint32_t i = 0u; i < 32u; ++i) {
        kmin[i] = 0xB800u; kmax[i] = 0x3800u;
        k4[i] = 0x99u; v4[i] = 0xAAu;
        k8[2u * i] = 2; k8[2u * i + 1u] = 2;
        v8[2u * i] = 3; v8[2u * i + 1u] = 3;
    }

#if MUTANT == 0
    /* Positive 8Q Mixed-KV GQA (both Q8_HOT and Q4_WARM paths) */
    assert(kont_emmu_s32_8q_smmla_mixed_kv_range(
        q, kmin, kmax, bdom, bseq, btier,
        k8, k8s, v8, v8s, k4, k4s, v4, v4s,
        1u, 1u, 1u, 0u, 1u, 2u, 2u, 16u,
        42u, rdom, 1u, 0u, -10.0f, 0.25f, out, kept) == 1);
    assert(kept[0] == 2u);
#endif

#if MUTANT == 0 || MUTANT == 1
    /* RT-1: Downgrading pinned sink block 0 to Q4_WARM fails closed */
    uint8_t bad_tier[2] = {1u, 1u};
#if MUTANT == 1
    bad_tier[0] = 0u;
#endif
    assert(kont_emmu_s32_8q_smmla_mixed_kv_range(
        q, kmin, kmax, bdom, bseq, bad_tier,
        k8, k8s, v8, v8s, k4, k4s, v4, v4s,
        1u, 1u, 1u, 0u, 1u, 2u, 2u, 16u,
        42u, rdom, 1u, 0u, -10.0f, 0.25f, out, kept) == 0);
#endif

#if MUTANT == 0 || MUTANT == 2
    /* RT-2: Dirty Seqlock on block 1 (seq = 5) skips block 1 cleanly */
    uint32_t dirty_seq[2] = {4u, 5u};
#if MUTANT == 2
    dirty_seq[1] = 4u;
#endif
    assert(kont_emmu_s32_8q_smmla_mixed_kv_range(
        q, kmin, kmax, bdom, dirty_seq, btier,
        k8, k8s, v8, v8s, k4, k4s, v4, v4s,
        1u, 1u, 1u, 0u, 1u, 2u, 2u, 16u,
        42u, rdom, 1u, 0u, -10.0f, 0.25f, out, kept) == 1);
    assert(kept[0] == 1u);
#endif

#if MUTANT == 0 || MUTANT == 3
    /* RT-3: Cross-tenant request domain rejected fail-closed */
    uint32_t bad_rdom[1] = {99u};
#if MUTANT == 3
    bad_rdom[0] = 42u;
#endif
    assert(kont_emmu_s32_8q_smmla_mixed_kv_range(
        q, kmin, kmax, bdom, bseq, btier,
        k8, k8s, v8, v8s, k4, k4s, v4, v4s,
        1u, 1u, 1u, 0u, 1u, 2u, 2u, 16u,
        42u, bad_rdom, 1u, 0u, -10.0f, 0.25f, out, kept) == 0);
#endif

#if MUTANT == 0 || MUTANT == 4
    /* RT-3: Zero wave_domain rejected fail-closed */
    uint32_t zdom = 0u;
#if MUTANT == 4
    zdom = 42u;
#endif
    assert(kont_emmu_s32_8q_smmla_mixed_kv_range(
        q, kmin, kmax, bdom, bseq, btier,
        k8, k8s, v8, v8s, k4, k4s, v4, v4s,
        1u, 1u, 1u, 0u, 1u, 2u, 2u, 16u,
        zdom, NULL, 1u, 0u, -10.0f, 0.25f, out, kept) == 0);
#endif

#if MUTANT == 0 || MUTANT == 5 || MUTANT == 6
    /* Multi-Request Batched Q8_0 GDN: B_req=2, n_heads=1, K=2, dk=8, dv=2 */
    int8_t   si8[32];
    float    ssc[4] = {0.1f, 0.1f, 0.1f, 0.1f};
    float    gq[32], gk[32], gv[8], go[8];
    float    gal[4] = {0.9f, 0.9f, 0.9f, 0.9f}, gbe[4] = {0.2f, 0.2f, 0.2f, 0.2f};
    uint32_t par[2] = {0u, 0u};
    uint16_t msk[2] = {0x1u, 0x3u};
    uint32_t rdom2[2] = {42u, 42u};
    for (uint32_t i = 0u; i < 32u; ++i) { si8[i] = 2; gq[i] = 0.2f; gk[i] = 0.1f; }
    for (uint32_t i = 0u; i < 8u;  ++i) { gv[i] = 0.3f; go[i] = 0.0f; }
#if MUTANT == 0
    assert(kont_emmu_gdn_q8_i8mm_batched_req_range(
        si8, ssc, gq, gk, gv, gal, gbe, par, msk,
        2u, 1u, 0u, 2u, 2u, 8u, 2u, 42u, rdom2, go) == 1);
#endif
#if MUTANT == 0 || MUTANT == 5
    uint32_t bad_gdom[2] = {42u, 7u};
#if MUTANT == 5
    bad_gdom[1] = 42u;
#endif
    assert(kont_emmu_gdn_q8_i8mm_batched_req_range(
        si8, ssc, gq, gk, gv, gal, gbe, par, msk,
        2u, 1u, 0u, 2u, 2u, 8u, 2u, 42u, bad_gdom, go) == 0);
#endif
#if MUTANT == 0 || MUTANT == 6
    uint32_t bad_hi = 3u;
#if MUTANT == 6
    bad_hi = 2u;
#endif
    assert(kont_emmu_gdn_q8_i8mm_batched_req_range(
        si8, ssc, gq, gk, gv, gal, gbe, par, msk,
        2u, 1u, 0u, bad_hi, 2u, 8u, 2u, 42u, rdom2, go) == 0);
#endif
#endif

#if MUTANT == 0 || MUTANT == 7
    uint32_t odd_bt = 3u;
#if MUTANT == 7
    odd_bt = 2u;
#endif
    assert(kont_emmu_s32_8q_smmla_mixed_kv_range(
        q, kmin, kmax, bdom, bseq, btier,
        k8, k8s, v8, v8s, k4, k4s, v4, v4s,
        1u, 1u, 1u, 0u, 1u, 2u, odd_bt, 16u,
        42u, rdom, 1u, 0u, -10.0f, 0.25f, out, kept) == 0);
#endif

#if MUTANT == 0 || MUTANT == 8
    uint32_t ecaps = kont_emmu_batched_tree_ext_caps();
#if MUTANT == 8
    ecaps = 0u;
#endif
    assert((ecaps & (KONT_EMMU_EXT_CAP_8Q_SMMLA_TREE_GQA | KONT_EMMU_EXT_CAP_BATCHED_Q8_GDN)) == 3u);
#endif
    return 0;
}
