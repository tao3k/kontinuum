/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Exhaustive C11 Verification + 8/8 Red-Team Mutant Suite (`REQ-EMMU-50..51`):
 *   - Verifies `kont_emmu_gpu_gdn_fused.h` (Split-stage GDN L2 Gram scratch sizing,
 *     RO zero-commit immutability, `T=1` fast path, Fused DynK-Softmax + Coalescer).
 *   - Verifies `platform/apple_silicon.h` (`12,800 B` half-core GDN sweep SRAM,
 *     `6,400 B` Quarter-Core `WS16-2Bar` GU/DN SRAM).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_gpu_gdn_fused.h"
#include "platform/apple_silicon.h"

int main(void) {
    uint64_t need32 = kont_gpu_gdn_gram_scratch_bytes(32u);
    assert(need32 == 270848ULL);
    assert(kont_gpu_gdn_split_plan_ok(32u, 32u, 0u, 128u, 128u, 1u, need32) == 1);
    assert(kont_gpu_gdn_split_plan_ok(32u, 32u, 16u, 128u, 128u, 0u, need32) == 1);
    assert(kont_gpu_gdn_split_plan_ok(32u, 1u, 1u, 128u, 128u, 0u, 0ULL) == 1);
    assert(kont_gpu_gdn_use_t1_fast(1u, 1u, 0u) == 1);
    assert(kont_gpu_gdn_use_t1_fast(1u, 0u, 1u) == 1);

    /* M1: Under-sized Gram scratch MUST be rejected for T > 1! */
    int small_sc = kont_gpu_gdn_split_plan_ok(32u, 32u, 16u, 128u, 128u, 0u, need32 - 1ULL);
#ifdef MUTANT_1_ALLOW_UNDERSIZED_GRAM_SCRATCH
    small_sc = 1;
#endif
    assert(small_sc == 0);

    /* M2: RO eval with commit_len > 0 MUST be rejected! */
    int ro_mut = kont_gpu_gdn_split_plan_ok(32u, 32u, 1u, 128u, 128u, 1u, need32);
#ifdef MUTANT_2_ALLOW_RO_COMMIT
    ro_mut = 1;
#endif
    assert(ro_mut == 0);

    /* M3: T=1 fast path MUST reject T > 1! */
    int bad_t1 = kont_gpu_gdn_use_t1_fast(2u, 1u, 0u);
#ifdef MUTANT_3_ALLOW_T1_FAST_ON_T2
    bad_t1 = 1;
#endif
    assert(bad_t1 == 0);

    /* 2. Fused DynK-Softmax + Parallel Coalescer bounds */
    assert(kont_gpu_fused_dynk_coalesce_ok(256u, 256u, 8u, 4u, 6500u, 256u) == 1);
    assert(kont_gpu_fused_dynk_coalesce_ok(1u, 128u, 8u, 4u, 10000u, 256u) == 1);

    /* M4: Batch > 256 exceeds 1-thread-per-token fused TG capacity! */
    int over_b = kont_gpu_fused_dynk_coalesce_ok(257u, 256u, 8u, 4u, 6500u, 256u);
#ifdef MUTANT_4_ALLOW_BATCH_GT_256
    over_b = 1;
#endif
    assert(over_b == 0);

    /* M5: thresh_bps < 5000 violates mass-retention floor! */
    int low_th = kont_gpu_fused_dynk_coalesce_ok(256u, 256u, 8u, 4u, 4999u, 256u);
#ifdef MUTANT_5_ALLOW_LOW_MASS_THRESH
    low_th = 1;
#endif
    assert(low_th == 0);

    /* M6: Wrong TG thread count != 256 MUST be rejected! */
    int bad_thr = kont_gpu_fused_dynk_coalesce_ok(256u, 256u, 8u, 4u, 6500u, 128u);
#ifdef MUTANT_6_ALLOW_128_FUSED_THREADS
    bad_thr = 1;
#endif
    assert(bad_thr == 0);

    /* 3. Apple Silicon Half-Core GDN (`12,800 B`) & Quarter-Core `WS16-2Bar` (`6,400 B`) */
    assert(kont_apple_gdn_halfcore_sram_bytes() == 12800ULL);
    assert(kont_apple_gdn_halfcore_sram_bytes() <= (uint64_t)KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES);
    assert(kont_apple_vpt_ws16_gu_sram_bytes() == 6400ULL);
    assert(kont_apple_vpt_ws16_dn_sram_bytes() == 6400ULL);
    assert(kont_apple_vpt_ws16_2bar_ok(2048u, 512u, 16u, 2u) == 1);

    /* M7: Wrong M-tile on WS16-2Bar MUST be rejected! */
    int bad_m = kont_apple_vpt_ws16_2bar_ok(2048u, 512u, 32u, 2u);
#ifdef MUTANT_7_ALLOW_M32_ON_WS16
    bad_m = 1;
#endif
    assert(bad_m == 0);

    /* M8: Wrong barrier count on WS16-2Bar MUST be rejected! */
    int bad_bar = kont_apple_vpt_ws16_2bar_ok(2048u, 512u, 16u, 4u);
#ifdef MUTANT_8_ALLOW_4BAR_WS16
    bad_bar = 1;
#endif
    assert(bad_bar == 0);

    return 0;
}
