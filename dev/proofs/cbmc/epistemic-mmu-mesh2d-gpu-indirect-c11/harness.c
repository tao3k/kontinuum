/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking + 8 Red-Team Mutants for:
 *   - REQ-EMMU-36: Apple Silicon 256-Thread 4M x 2N 2D-Mesh M64 x N32 x K64 AMX
 *   - REQ-EMMU-37: Platform-Neutral GPU-Resident Wave Coalescer & Indirect Plan
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_gpu_vpt.h"
#include "platform/apple_silicon.h"

extern uint32_t nondet_u32(void);

#ifndef KONT_MUTANT
#define KONT_MUTANT 0
#endif

static int checked_mesh2d_ok(uint32_t h, uint32_t f, uint32_t sg) {
#if KONT_MUTANT == 1
    /* Mutant 1: Accept 4 simdgroups instead of 8 for 256-thread 2D-mesh! */
    if (sg == 4u) sg = 8u;
#elif KONT_MUTANT == 2
    /* Mutant 2: Drop K=64 alignment guard on hidden_dim */
    h = (h == 0u) ? 0u : ((h + 63u) & ~63u);
#elif KONT_MUTANT == 3
    /* Mutant 3: Drop K=64 alignment guard on ffn_dim */
    f = (f == 0u) ? 0u : ((f + 63u) & ~63u);
#endif
    return kont_apple_vpt_amx_mesh2d_m64_ok(h, f, sg);
}

static int checked_indirect_ok(uint32_t e, uint32_t b, uint32_t k,
                               uint32_t cap, uint32_t max_g, uint32_t max_p,
                               uint32_t *out_w) {
#if KONT_MUTANT == 4
    /* Mutant 4: Drop worst-case group overflow guard (allows buf_groups OOB!) */
    max_g = 65536u;
#elif KONT_MUTANT == 5
    /* Mutant 5: Drop power-of-2 group capacity guard (breaks GPU shift division!) */
    if (cap == 24u) cap = 32u;
#elif KONT_MUTANT == 6
    /* Mutant 6: Drop max_pairs overflow guard (allows sorted_tok OOB!) */
    max_p = 65536u;
#elif KONT_MUTANT == 7
    /* Mutant 7: Allow zero batch_tokens (emits 0-group invalid indirect dispatch!) */
    if (b == 0u) return 1;
#endif
    return kont_gpu_vpt_indirect_plan_ok(e, b, k, cap, max_g, max_p, out_w);
}

static uint64_t checked_dn_sram(void) {
#if KONT_MUTANT == 8
    /* Mutant 8: Inflate dn_sram past 16 KiB (breaks 2-TG x 256t = 512 thr/core occupancy!) */
    return 18944ULL;
#else
    return kont_apple_vpt_amx_mesh2d_dn_sram_bytes();
#endif
}

int main(void) {
    /* 1. Apple Silicon 256-thread 4M x 2N 2D-Mesh tile & occupancy contract */
    assert(checked_mesh2d_ok(2048u, 512u, 8u) == 1);
    assert(checked_mesh2d_ok(2816u, 704u, 8u) == 1);
    assert(checked_mesh2d_ok(2048u, 512u, 4u) == 0);
    assert(checked_mesh2d_ok(2080u, 512u, 8u) == 0);
    assert(checked_mesh2d_ok(2048u, 544u, 8u) == 0);

    uint64_t gu_sram = kont_apple_vpt_amx_mesh2d_gu_sram_bytes();
    uint64_t dn_sram = checked_dn_sram();
    assert(gu_sram == 18944ULL && gu_sram <= 32768ULL);
    assert(dn_sram == 14080ULL && dn_sram * 2ULL <= 32768ULL);

    /* 2. Platform-neutral GPU-resident indirect coalescer bounds */
    uint32_t worst_q = 0u, worst_g = 0u;
    assert(checked_indirect_ok(256u, 64u, 8u, 64u, 512u, 4096u, &worst_q) == 1);
    assert(worst_q == 264u);
    assert(checked_indirect_ok(128u, 64u, 8u, 64u, 512u, 4096u, &worst_g) == 1);
    assert(worst_g == 136u);

    /* Fail-closed rejections: worst groups > max_groups, non-pow2 cap, pairs > max_pairs, B=0 */
    assert(checked_indirect_ok(512u, 64u, 8u, 64u, 512u, 4096u, NULL) == 0);
    assert(checked_indirect_ok(256u, 64u, 8u, 24u, 512u, 4096u, NULL) == 0);
    assert(checked_indirect_ok(256u, 64u, 8u, 64u, 512u, 256u,  NULL) == 0);
    assert(checked_indirect_ok(256u, 0u,  8u, 64u, 512u, 4096u, NULL) == 0);

    /* 3. Symbolic 4M x 2N simdgroup coordinate & 256-thread octant coverage */
    uint32_t tid = nondet_u32() & 255u;
    uint32_t sg  = tid >> 5u;
    uint32_t sg_m = sg >> 1u;
    uint32_t sg_n = sg & 1u;
    assert(sg_m < 4u && sg_n < 2u);
    assert((tid >> 3u) < 32u && (tid & 7u) < 8u);

    return 0;
}
