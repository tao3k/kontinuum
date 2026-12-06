/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking + 8 Red-Team Mutants for:
 *   - REQ-EMMU-34: Apple Silicon Platform Mixed-Precision FP16-Input / FP32-Acc
 *                  K64 Double-Step Bank-Conflict-Free AMX Tile Contract
 *   - REQ-EMMU-35: Single-Read Super-Block Pair Index Mapping & Open Pareto
 *                  Split-N (M8/M16) + Split-M (M32/M64 N16) Dispatch
 */

#include <assert.h>
#include <stdint.h>
#include "platform/apple_silicon.h"

extern uint32_t nondet_u32(void);

#ifndef KONT_MUTANT
#define KONT_MUTANT 0
#endif

static int checked_fp16_k64_ok(uint32_t cap, uint32_t h, uint32_t f, uint32_t sg) {
#if KONT_MUTANT == 1
    /* Mutant 1: Allow oversized M=128 cap (overflows 16 KiB SRAM cap!) */
    if (cap == 128u) return 1;
#elif KONT_MUTANT == 2
    /* Mutant 2: Drop K=64 alignment check on hidden_dim */
    h = (h == 0u) ? 0u : ((h + 63u) & ~63u);
#elif KONT_MUTANT == 3
    /* Mutant 3: Drop K=64 alignment check on ffn_dim */
    f = (f == 0u) ? 0u : ((f + 63u) & ~63u);
#elif KONT_MUTANT == 4
    /* Mutant 4: Accept wrong simdgroup count (breaks 4-SG = 128-thread cooperative decode!) */
    sg = KONT_APPLE_AMX_MAX_SG_PER_TG;
#endif
    return kont_apple_vpt_amx_fp16_k64_ok(cap, h, f, sg);
}

static uint32_t checked_select_cap(uint32_t b) {
#if KONT_MUTANT == 5
    /* Mutant 5: Collapse B=64 down to M32 (causes 2x redundant expert weight reload!) */
    if (b > 32u) return 32u;
#elif KONT_MUTANT == 6
    /* Mutant 6: Return nonzero cap for B=0 (violates fail-closed contract) */
    if (b == 0u) return 8u;
#endif
    return kont_apple_vpt_amx_select_group_cap(b);
}

static uint32_t checked_sram_stride_bytes(void) {
#if KONT_MUTANT == 7
    /* Mutant 7: Remove +8 half bank-skew padding (triggers 8-way SRAM bank conflicts!) */
    return KONT_APPLE_AMX_FP16_TILE_K * 2u;
#else
    return KONT_APPLE_AMX_FP16_SRAM_STRIDE * 2u;
#endif
}

static uint64_t checked_splitm_both_stage_bytes(uint32_t cap) {
#if KONT_MUTANT == 8
    /* Mutant 8: Under-estimate M64 Split-M staging by half (hides x_raw overflow!) */
    return (uint64_t)cap * (uint64_t)KONT_APPLE_AMX_SPLITM_TG_ROWS * 4ULL;
#else
    return 2ULL * (uint64_t)cap * (uint64_t)KONT_APPLE_AMX_SPLITM_TG_ROWS * 4ULL;
#endif
}

int main(void) {
    /* 1. Exact Pareto selector checks across symbolic batch sizes B in [0..127] */
    uint32_t b = nondet_u32() & 127u;
    uint32_t cap = checked_select_cap(b);
    if (b == 0u) {
        assert(cap == 0u);
    } else if (b <= 8u) {
        assert(cap == 8u);
    } else if (b <= 16u) {
        assert(cap == 16u);
    } else if (b <= 32u) {
        assert(cap == 32u);
    } else {
        assert(cap == 64u);
    }

    /* 2. All admitted caps satisfy 2-TG/core 32 KiB occupancy & in-place staging reuse */
    if (b > 0u) {
        uint32_t rows = kont_apple_vpt_amx_fp16_k64_tg_rows(cap);
        assert(rows == 16u || rows == 32u);
        uint64_t sram = kont_apple_vpt_amx_fp16_k64_sram_bytes(cap);
        assert(sram * 2ULL <= 32768ULL);
        if (rows == 32u) {
            uint64_t w_tile = (uint64_t)rows * (uint64_t)KONT_APPLE_AMX_FP16_SRAM_STRIDE * 2ULL;
            assert((uint64_t)cap * (uint64_t)rows * 4ULL <= w_tile);
        } else {
            uint64_t x_tile = (uint64_t)cap * (uint64_t)KONT_APPLE_AMX_FP16_SRAM_STRIDE * 2ULL;
            uint64_t both_st = checked_splitm_both_stage_bytes(cap);
            assert(both_st == 2ULL * (uint64_t)cap * 16ULL * 4ULL);
            assert(both_st <= x_tile);
        }
    }

    /* 3. Bank-skewed stride must never align to 128 B SRAM bank cycle */
    uint32_t stride_b = checked_sram_stride_bytes();
    assert((stride_b & 127u) != 0u);
    assert(stride_b >= KONT_APPLE_AMX_FP16_TILE_K * 2u);

    /* 4. Reject invalid cap=128, unaligned H/F (+32), wrong SG count; admit M32 & M64 */
    assert(checked_fp16_k64_ok(128u, 2048u, 512u, 4u) == 0);
    assert(checked_fp16_k64_ok(8u, 2080u, 512u, 4u) == 0);
    assert(checked_fp16_k64_ok(8u, 2048u, 544u, 4u) == 0);
    assert(checked_fp16_k64_ok(16u, 2048u, 512u, 2u) == 0);
    assert(checked_fp16_k64_ok(32u, 2048u, 512u, 4u) == 1);
    assert(checked_fp16_k64_ok(64u, 2048u, 512u, 4u) == 1);
    assert(checked_fp16_k64_ok(64u, 2816u, 704u, 4u) == 1);

    /* 5. Symbolic K64 pair-index mapping onto 256-weight super-blocks (Q4_K / IQ4_XS) */
    uint32_t kpair = nondet_u32() & 63u;
    uint32_t sb_idx = kpair >> 2u;
    uint32_t pair_in_sb = kpair & 3u;
    uint32_t ib_even = pair_in_sb << 1u;
    uint32_t ib_odd  = ib_even + 1u;
    assert(sb_idx * 8u + ib_even == kpair * 2u);
    assert((ib_even >> 1u) == (ib_odd >> 1u));
    assert(ib_odd < 8u);

    return 0;
}
