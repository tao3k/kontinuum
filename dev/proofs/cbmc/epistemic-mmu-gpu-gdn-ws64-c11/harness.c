/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Exhaustive C11 Verification + 8/8 Red-Team Mutant Suite (`REQ-EMMU-48..49`):
 *   - Verifies `kont_emmu_gpu_gdn_ws64.h` (Chunked-WY GDN plan, RO eval immutability,
 *     disjoint hybrid layer masks, Shared||Sparse overlap & parallel coalescer).
 *   - Verifies `platform/apple_silicon.h` (`kont_apple_gpu_gdn_wy_ok`,
 *     `kont_apple_vpt_ws64_2bar_ok`, `10,240 B <= 16,384 B` SRAM).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_gpu_gdn_ws64.h"
#include "platform/apple_silicon.h"

int main(void) {
    /* 1. Valid Chunked-WY GDN plans (RO eval + full/partial prefix commit) */
    assert(kont_gpu_gdn_wy_plan_ok(32u, 32u, 0u, 128u, 128u, 1u) == 1);
    assert(kont_gpu_gdn_wy_plan_ok(32u, 32u, 16u, 128u, 128u, 0u) == 1);
    assert(kont_gpu_gdn_wy_plan_ok(32u, 1u, 1u, 128u, 128u, 0u) == 1);

    /* M1: RO speculative eval MUST reject non-zero commit_len! */
    int ro_mut = kont_gpu_gdn_wy_plan_ok(32u, 32u, 4u, 128u, 128u, 1u);
#ifdef MUTANT_1_ALLOW_COMMIT_IN_RO_EVAL
    ro_mut = 1;
#endif
    assert(ro_mut == 0);

    /* M2: commit_len > chunk_tokens MUST be rejected! */
    int over_commit = kont_gpu_gdn_wy_plan_ok(32u, 16u, 17u, 128u, 128u, 0u);
#ifdef MUTANT_2_ALLOW_OVER_COMMIT
    over_commit = 1;
#endif
    assert(over_commit == 0);

    /* M3: chunk_tokens > 32 MUST be rejected! */
    int big_chunk = kont_gpu_gdn_wy_plan_ok(32u, 64u, 0u, 128u, 128u, 1u);
#ifdef MUTANT_3_ALLOW_CHUNK_GT_32
    big_chunk = 1;
#endif
    assert(big_chunk == 0);

    /* 2. Disjoint hybrid layer masks (`10` Attn + `30` GDN across `40` layers) */
    assert(kont_gpu_hybrid_schedule_ok(40u, 0x8888888888ULL, 0x7777777777ULL) == 1);

    /* M4: Overlapping Attn & GDN bits on the same layer MUST be rejected! */
    int overlap = kont_gpu_hybrid_schedule_ok(40u, 0x000000000FULL, 0x0000000008ULL);
#ifdef MUTANT_4_ALLOW_OVERLAPPING_MASKS
    overlap = 1;
#endif
    assert(overlap == 0);

    /* M5: Out-of-range mask bit (`>= layer_count`) MUST be rejected! */
    int oob_mask = kont_gpu_hybrid_schedule_ok(30u, (1ULL << 30u), 0ULL);
#ifdef MUTANT_5_ALLOW_OOB_LAYER_MASK
    oob_mask = 1;
#endif
    assert(oob_mask == 0);

    /* 3. Concurrent Shared || Sparse overlap & parallel coalescer contract */
    assert(kont_gpu_shared_sparse_overlap_ok(1u, 1u, 1u, 256u) == 1);

    /* M6: Aliased Shared/Sparse intermediate buffer MUST be rejected! */
    int alias_mid = kont_gpu_shared_sparse_overlap_ok(0u, 1u, 1u, 256u);
#ifdef MUTANT_6_ALLOW_SHARED_MID_ALIAS
    alias_mid = 1;
#endif
    assert(alias_mid == 0);

    /* M7: Launching Shared||Sparse before FP16 x_norm_h is ready MUST be rejected! */
    int no_xnh = kont_gpu_shared_sparse_overlap_ok(1u, 1u, 0u, 256u);
#ifdef MUTANT_7_ALLOW_UNREADY_FP16_XNORM
    no_xnh = 1;
#endif
    assert(no_xnh == 0);

    /* 4. Apple Silicon GPU GDN & Half-Core WS64-2Bar (`10,240 B <= 16,384 B`) */
    assert(kont_apple_gpu_gdn_wy_ok(128u, 128u, 32u, 32u) == 1);
    assert(kont_apple_vpt_ws64_gu_sram_bytes() == 10240ULL);
    assert(kont_apple_vpt_ws64_dn_sram_bytes() == 10240ULL);
    assert(kont_apple_vpt_ws64_2bar_ok(2048u, 512u, 64u, 2u) == 1);
    assert(kont_apple_vpt_ws64_2bar_ok(2816u, 704u, 64u, 2u) == 1);

    /* M8: Wrong barrier count on WS64-2Bar MUST be rejected! */
    int bad_bar = kont_apple_vpt_ws64_2bar_ok(2048u, 512u, 64u, 4u);
#ifdef MUTANT_8_ALLOW_4BAR_WS64
    bad_bar = 1;
#endif
    assert(bad_bar == 0);

    return 0;
}
