/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Exhaustive C11 Verification & 8-Mutant Red-Team Suite (`REQ-EMMU-54..55`):
 *   - WS256 Weight-Pinned Multi-Tile Reuse & Half-Core 15,360 B SRAM
 *   - AMX GDN Stage-A Gram Half-Core 12,288 B SRAM
 *   - ATTN-1 Conservative FWHT 1-Bit Zero-False-Negative Short-Circuit
 *   - EXEC-5 Grammar-Pruned Sparse LM-Head (|V_valid| <= 2,048)
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_ws256_fwht_lmhead.h"
#include "platform/apple_silicon.h"

extern int64_t nondet_i64(void);

int main(void) {
    /* 1. WS256 Weight-Pinned Multi-Tile Reuse */
    assert(kont_gpu_ws_multitile_plan_ok(256u, 128u, 2048u, 512u) == 1);
    assert(kont_apple_vpt_ws256_sram_bytes() == 15360u);
    assert(kont_apple_vpt_ws256_sram_bytes() <= 16384u);
    assert(kont_apple_vpt_ws256_ok(256u, 2048u, 512u) == 1);
#ifdef MUTANT_1_ALLOW_BAD_GROUP_CAP
    assert(kont_gpu_ws_multitile_plan_ok(384u, 128u, 2048u, 512u) == 1);
#else
    assert(kont_gpu_ws_multitile_plan_ok(384u, 128u, 2048u, 512u) == 0);
#endif
#ifdef MUTANT_2_ALLOW_UNALIGNED_FFN
    assert(kont_gpu_ws_multitile_plan_ok(256u, 128u, 2048u, 500u) == 1);
#else
    assert(kont_gpu_ws_multitile_plan_ok(256u, 128u, 2048u, 500u) == 0);
#endif

    /* 2. AMX GDN Stage-A Gram */
    assert(kont_gpu_gdn_gram_tiled_plan_ok(32u, 32u, 128u) == 1);
    assert(kont_apple_gdn_gram_amx_sram_bytes() == 12288u);
    assert(kont_apple_gdn_gram_amx_sram_bytes() <= 16384u);
#ifdef MUTANT_3_ALLOW_T1_IN_TILED_GRAM
    assert(kont_gpu_gdn_gram_tiled_plan_ok(32u, 1u, 128u) == 1);
#else
    assert(kont_gpu_gdn_gram_tiled_plan_ok(32u, 1u, 128u) == 0);
#endif

    /* 3. ATTN-1 Conservative FWHT 1-Bit Short-Circuit (Zero False Negatives) */
    assert(kont_fwht_1bit_plan_ok(256u, 32u, 256u) == 1);
#ifdef MUTANT_4_ALLOW_WRONG_SKETCH_BYTES
    assert(kont_fwht_1bit_plan_ok(256u, 16u, 256u) == 1);
#else
    assert(kont_fwht_1bit_plan_ok(256u, 16u, 256u) == 0);
#endif
    int64_t s_true = nondet_i64();
    int64_t margin = nondet_i64();
    int64_t theta  = nondet_i64();
    int64_t m_run  = nondet_i64();
    if (s_true >= -100000 && s_true <= 100000 &&
        margin >= 0 && margin <= 50000 &&
        theta >= 1 && theta <= 50000 &&
        m_run >= -100000 && m_run <= 100000) {
        int64_t s_upper = s_true + margin;
        int skip = kont_fwht_1bit_can_skip(s_upper, theta, m_run, 1u);
        if (skip) {
            assert((s_true + theta) < m_run);
        }
    }
#ifdef MUTANT_5_ALLOW_UNVERIFIED_MARGIN_SKIP
    assert(kont_fwht_1bit_can_skip(1000, 18000, 30000, 0u) == 1);
#else
    assert(kont_fwht_1bit_can_skip(1000, 18000, 30000, 0u) == 0);
#endif
#ifdef MUTANT_6_ALLOW_ZERO_THETA_SKIP
    assert(kont_fwht_1bit_can_skip(1000, 0, 30000, 1u) == 1);
#else
    assert(kont_fwht_1bit_can_skip(1000, 0, 30000, 1u) == 0);
#endif

    /* 4. EXEC-5 Grammar-Pruned Sparse LM-Head */
    assert(kont_sparse_lm_head_plan_ok(152064u, 2048u, 2048u, 1u) == 1);
    assert(kont_sparse_lm_head_bw_saved_bps(152064u, 2048u) >= 9860u);
#ifdef MUTANT_7_ALLOW_ZERO_VALID_VOCAB
    assert(kont_sparse_lm_head_plan_ok(152064u, 0u, 2048u, 1u) == 1);
#else
    assert(kont_sparse_lm_head_plan_ok(152064u, 0u, 2048u, 1u) == 0);
#endif
#ifdef MUTANT_8_ALLOW_VALID_GT_2048
    assert(kont_sparse_lm_head_plan_ok(152064u, 2049u, 2048u, 1u) == 1);
#else
    assert(kont_sparse_lm_head_plan_ok(152064u, 2049u, 2048u, 1u) == 0);
#endif

    /* 5. Single-Primary Mutual Exclusion & >= 25% OS Headroom Guardrail */
    kont_residency_admission_guard_t rg;
    const uint64_t GIB = 1073741824ULL;
    assert(kont_residency_guard_init(&rg, 32ULL * GIB, 10ULL * GIB, 4ULL * GIB) == 1);
    /* Admit 1st primary (18 GiB <= 22 GiB budget) -> OK */
    assert(kont_residency_guard_admit(&rg, KONT_MODEL_ROLE_PRIMARY, 18ULL * GIB) == 1);
    /* Attempt to admit 2nd primary (even if small!) -> MUST FAIL CLOSED! */
#ifdef MUTANT_9_ALLOW_SECOND_PRIMARY
    assert(kont_residency_guard_admit(&rg, KONT_MODEL_ROLE_PRIMARY, 2ULL * GIB) == 1);
#else
    assert(kont_residency_guard_admit(&rg, KONT_MODEL_ROLE_PRIMARY, 2ULL * GIB) == 0);
#endif
    /* Admit small Easy-mode decision model (3 GiB <= 4 GiB aux cap, 18+3=21 <= 22 GiB) -> OK */
    assert(kont_residency_guard_admit(&rg, KONT_MODEL_ROLE_AUX_DECISION, 3ULL * GIB) == 1);
    assert(rg.wired_bytes + rg.os_reserve_bytes <= rg.total_ram_bytes);
    /* Release aux, then try admitting oversized model breaching 10 GiB OS reserve -> MUST FAIL! */
    assert(kont_residency_guard_release(&rg, KONT_MODEL_ROLE_AUX_DECISION, 3ULL * GIB) == 1);
    assert(kont_residency_guard_release(&rg, KONT_MODEL_ROLE_PRIMARY, 18ULL * GIB) == 1);
#ifdef MUTANT_10_ALLOW_OS_HEADROOM_BREACH
    assert(kont_residency_guard_admit(&rg, KONT_MODEL_ROLE_PRIMARY, 24ULL * GIB) == 1);
#else
    assert(kont_residency_guard_admit(&rg, KONT_MODEL_ROLE_PRIMARY, 24ULL * GIB) == 0);
#endif
    return 0;
}
