/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Exhaustive C11 Verification & 8-Mutant Red-Team Suite (`REQ-EMMU-52..53`):
 *   - OOPP-1 AST-Protected Pyramidal Schedule & Ascending Compaction Provenance
 *   - OOPP-3 GPU Loss-Gated ExFold Immunity, Audit0ULP & Fan-In Bound
 *   - ATTN-1/3/4 Head-Role Split & B<=512 Fused DynK-Coalescer
 *   - Apple Silicon Quarter-Core Compactor SRAM & 4-SG GDN Delta Solve
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_oopp_pyramid.h"
#include "platform/apple_silicon.h"

extern uint32_t nondet_uint(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. OOPP-1 Pyramidal Plan & GDN Non-Prunable Boundary Safety */
    uint32_t lt_ok[4] = { 512u, 512u, 384u, 256u };
    uint64_t prunable_ok = (1ULL << 2) | (1ULL << 3);
    assert(kont_oopp_pyramid_plan_ok(4u, 512u, 4u, 16u, 32u, prunable_ok, lt_ok) == 1);

    /* Non-prunable GDN layer (bit 1 == 0) MUST reject token drop! */
    uint32_t lt_gdn_drop[4] = { 512u, 384u, 384u, 256u };
#ifdef MUTANT_1_ALLOW_GDN_DROP
    assert(kont_oopp_pyramid_plan_ok(4u, 512u, 4u, 16u, 32u, prunable_ok, lt_gdn_drop) == 1);
#else
    assert(kont_oopp_pyramid_plan_ok(4u, 512u, 4u, 16u, 32u, prunable_ok, lt_gdn_drop) == 0);
#endif

    /* Below 25% ADR-0097 retention floor MUST be rejected! */
    uint32_t lt_below25[4] = { 512u, 512u, 100u, 100u };
#ifdef MUTANT_2_ALLOW_BELOW_25PCT
    assert(kont_oopp_pyramid_plan_ok(4u, 512u, 4u, 16u, 32u, prunable_ok, lt_below25) == 1);
#else
    assert(kont_oopp_pyramid_plan_ok(4u, 512u, 4u, 16u, 32u, prunable_ok, lt_below25) == 0);
#endif

    /* 2. OOPP-1 Ascending Provenance & Sink/Tail Pinning */
    uint32_t kept_ok[4] = { 0u, 1u, 5u, 7u }; /* prev=8, next=4, sink=2, tail=1 */
    assert(kont_oopp_compact_indices_ok(8u, 4u, 2u, 1u, kept_ok) == 1);
    uint32_t kept_bad_sink[4] = { 0u, 2u, 5u, 7u };
#ifdef MUTANT_3_ALLOW_DROP_SINK
    assert(kont_oopp_compact_indices_ok(8u, 4u, 2u, 1u, kept_bad_sink) == 1);
#else
    assert(kont_oopp_compact_indices_ok(8u, 4u, 2u, 1u, kept_bad_sink) == 0);
#endif
    uint32_t kept_non_mono[4] = { 0u, 1u, 6u, 7u };
    kept_non_mono[2] = 7u; kept_non_mono[3] = 7u;
    assert(kont_oopp_compact_indices_ok(8u, 4u, 2u, 1u, kept_non_mono) == 0);

    /* 3. OOPP-3 GPU ExFold Immunity, Audit0ULP & Fan-In Saturation */
    uint32_t loss = nondet_uint();
    uint32_t tau  = nondet_uint();
    uint32_t fan  = nondet_uint();
    uint32_t mfan = nondet_uint();
    if (loss <= 10000u && tau <= 10000u && fan <= 16u && mfan <= 16u) {
        /* Protected Spine N MUST NEVER fold */
#ifdef MUTANT_4_ALLOW_FOLD_PROTECTED
        assert(kont_oopp_exfold_admit(1u, 0u, 1u, 100u, 2000u, 0u, 4u) == 1);
#else
        assert(kont_oopp_exfold_admit(1u, 0u, 1u, loss, tau, fan, mfan) == 0);
#endif
        /* Audit0ULP (tau == 0) MUST NEVER fold */
#ifdef MUTANT_5_ALLOW_AUDIT_FOLD
        assert(kont_oopp_exfold_admit(0u, 0u, 1u, 0u, 0u, 0u, 4u) == 1);
#else
        assert(kont_oopp_exfold_admit(0u, 0u, 1u, loss, 0u, fan, mfan) == 0);
#endif
        /* Saturated fan-in MUST NEVER fold */
        if (fan >= mfan) {
#ifdef MUTANT_6_ALLOW_FANIN_OVERFLOW
            assert(kont_oopp_exfold_admit(0u, 0u, 1u, 100u, 2000u, 4u, 4u) == 1);
#else
            assert(kont_oopp_exfold_admit(0u, 0u, 1u, loss, tau, fan, mfan) == 0);
#endif
        }
    }

    /* 4. ATTN-3 Head-Role Split Mask & B<=512 Fused DynK-Coalescer */
    assert(kont_epistemic_attn_head_role_ok(16u, 2u, 256u, 2u, 2u, 0x0003ULL, 1u, 1u) == 1);
#ifdef MUTANT_7_ALLOW_OOB_HEAD_MASK
    assert(kont_epistemic_attn_head_role_ok(16u, 2u, 256u, 2u, 2u, (1ULL << 16), 1u, 1u) == 1);
#else
    assert(kont_epistemic_attn_head_role_ok(16u, 2u, 256u, 2u, 2u, (1ULL << 16), 1u, 1u) == 0);
#endif

    assert(kont_gpu_fused_dynk_coalesce_b512_ok(512u, 256u, 8u, 4u, 6500u, 256u) == 1);
#ifdef MUTANT_8_ALLOW_BATCH_GT_512
    assert(kont_gpu_fused_dynk_coalesce_b512_ok(513u, 256u, 8u, 4u, 6500u, 256u) == 1);
#else
    assert(kont_gpu_fused_dynk_coalesce_b512_ok(513u, 256u, 8u, 4u, 6500u, 256u) == 0);
#endif

    /* 5. Apple Silicon Quarter-Core Compactor SRAM & 4-SG GDN Delta Solve */
    assert(kont_apple_oopp_compact_sram_bytes() == 6144u);
    assert(kont_apple_oopp_compact_sram_bytes() <= 16384u);
    assert(kont_apple_oopp_compact_ok(512u, 256u) == 1);
    assert(kont_apple_gdn_4sg_delta_ok(32u, 4u) == 1);
    return 0;
}
