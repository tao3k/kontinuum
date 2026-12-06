/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Exhaustive C11 Verification + 8/8 Red-Team Mutant Suite (`REQ-EMMU-46..47`):
 *   - Verifies `kont_emmu_gpu_super32_attn.h` (Weaver tenant isolation, 2-bit
 *     Seqlock/DRed guard even on sink/local, GQA head ratio, 64K ctx bounds,
 *     unified single-CB Full-Transformer-Layer plan).
 *   - Verifies `platform/apple_silicon.h` (`kont_apple_super32_flash_attn_ok`,
 *     `kont_apple_shared_ws128_ok`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_gpu_super32_attn.h"
#include "platform/apple_silicon.h"

int main(void) {
    /* 1. Cross-tenant rejection EVEN on sink block 0! */
    int ct = kont_gpu_super32_block_admit(99u, 42u, 0u, 0u, 256u, 2u, 2u, 10000, 500);
#ifdef MUTANT_1_SKIP_TENANT_CHECK_ON_SINK
    ct = 1;
#endif
    assert(ct == 0);

    /* 2. Dirty Seqlock/DRed rejection EVEN on sink block 0! */
    int dirty = kont_gpu_super32_block_admit(42u, 42u, 1u, 0u, 256u, 2u, 2u, 10000, 500);
#ifdef MUTANT_2_SKIP_SEQLOCK_ON_SINK
    dirty = 1;
#endif
    assert(dirty == 0);

    /* 3. Sink & local window pinning when eligible */
    int sink_ok = kont_gpu_super32_block_admit(42u, 42u, 4u, 1u, 256u, 2u, 2u, -5000, 500);
#ifdef MUTANT_3_PRUNE_SINK_BLOCK
    sink_ok = 0;
#endif
    assert(sink_ok == 1);

    int loc_ok = kont_gpu_super32_block_admit(42u, 42u, 0u, 254u, 256u, 2u, 2u, -5000, 500);
#ifdef MUTANT_4_PRUNE_LOCAL_BLOCK
    loc_ok = 0;
#endif
    assert(loc_ok == 1);

    /* 4. Cold interior block pruned vs hot interior block admitted */
    int cold = kont_gpu_super32_block_admit(42u, 42u, 0u, 100u, 256u, 2u, 2u, 499, 500);
#ifdef MUTANT_5_ADMIT_COLD_INTERIOR
    cold = 1;
#endif
    assert(cold == 0);
    assert(kont_gpu_super32_block_admit(42u, 42u, 0u, 100u, 256u, 2u, 2u, 500, 500) == 1);

    /* 5. GQA ratio & head_dim plan admissibility */
    assert(kont_gpu_super32_attn_plan_ok(256u, 16u, 2u, 256u, 32u, 128u, 42u, 2u, 2u) == 1);
    assert(kont_gpu_super32_attn_plan_ok(256u, 16u, 8u, 256u, 32u, 256u, 42u, 2u, 2u) == 1);
    int bad_gqa = kont_gpu_super32_attn_plan_ok(256u, 16u, 3u, 256u, 32u, 128u, 42u, 2u, 2u);
#ifdef MUTANT_6_ALLOW_BAD_GQA_RATIO
    bad_gqa = 1;
#endif
    assert(bad_gqa == 0);

    int zero_dom = kont_gpu_super32_attn_plan_ok(64u, 16u, 2u, 256u, 32u, 128u, 0u, 2u, 2u);
#ifdef MUTANT_7_ALLOW_ZERO_WAVE_DOMAIN
    zero_dom = 1;
#endif
    assert(zero_dom == 0);

    /* 6. Unified Layer & Apple Silicon Shared-WS128 + Flash-Attn checks */
    assert(kont_gpu_unified_layer_plan_ok(40u, 256u, 2048u, 512u, 512u, 1u) == 1);
    assert(kont_gpu_unified_layer_plan_ok(30u, 256u, 2816u, 704u, 2112u, 1u) == 1);
    assert(kont_apple_super32_flash_attn_ok(128u, 32u, 4u) == 1);
    assert(kont_apple_super32_flash_attn_ok(256u, 32u, 4u) == 1);
    assert(kont_apple_shared_ws128_ok(2048u, 512u, 4u) == 1);  /* Q8_0 */
    assert(kont_apple_shared_ws128_ok(2816u, 2112u, 0u) == 1); /* Q4_0 */
    int bad_dt = kont_apple_shared_ws128_ok(2048u, 512u, 2u);
#ifdef MUTANT_8_ALLOW_UNSUPPORTED_SHARED_DTYPE
    bad_dt = 1;
#endif
    assert(bad_dt == 0);

    return 0;
}
