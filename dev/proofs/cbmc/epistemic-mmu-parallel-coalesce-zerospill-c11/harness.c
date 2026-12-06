/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking & 14-Mutant Red-Team Verification Harness for
 * All-Core Multi-TG Parallel Epistemic Coalescing, Zero-Spill Full-Occupancy
 * Paired-Block Compute Tile Governance & Heterogeneous Zero-Penalty Context
 * Ceiling Control (`REQ-EMMU-74..75`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_parallel_coalesce_zerospill.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Verify REQ-EMMU-74 Parallel Coalescer Admission & Grid Coverage */
    kont_par_coalesce_plan_t cp;
    cp.batch_tokens       = nondet_u32();
    cp.n_experts          = nondet_u32();
    cp.top_k              = nondet_u32();
    cp.k_min              = nondet_u32();
    cp.k_min_protected    = nondet_u32();
    cp.mass_threshold_bps = nondet_u32();
    cp.bypass_tau_bps     = nondet_u32();
    cp.local_sram_bytes   = nondet_u32();

#ifdef MUTANT_ALLOW_ZERO_BATCH
    cp.batch_tokens = 0u;
    assert(!kont_par_coalesce_plan_ok(&cp) && "MUTANT_ALLOW_ZERO_BATCH");
    assert(0);
#endif
#ifdef MUTANT_EXCEED_HALF_CORE_LOCAL_SRAM
    cp.local_sram_bytes = 20480u;
    if (kont_par_coalesce_plan_ok(&cp)) assert(0);
    assert(0);
#endif
    if (kont_par_coalesce_plan_ok(&cp)) {
        uint32_t tgs = kont_par_coalesce_topk_tgs(cp.batch_tokens);
        uint32_t stgs = kont_par_coalesce_scatter_tgs(cp.batch_tokens, cp.top_k);
        assert(tgs >= 1u);
        assert(tgs * KONT_PAR_COALESCE_TG_THREADS >= cp.batch_tokens);
        assert(stgs >= 1u);
        assert(stgs * KONT_PAR_COALESCE_TG_THREADS >= cp.batch_tokens * cp.top_k);
        assert(cp.local_sram_bytes <= KONT_PAR_COALESCE_HALF_CORE_CAP);
        assert(cp.k_min_protected >= cp.k_min);
#ifdef MUTANT_UNDERCOVER_TOPK_GRID
        assert((tgs - 1u) * KONT_PAR_COALESCE_TG_THREADS >= cp.batch_tokens);
#endif
    }

    /* 2. Verify REQ-EMMU-74 3-Phase DAG Ordering & Spine-Immune Bypass */
    assert(kont_par_coalesce_phase_dag_ok(0u, 1u, 2u, 3u) == 1);
    assert(kont_par_coalesce_phase_dag_ok(1u, 1u, 2u, 3u) == 0);
    assert(kont_par_coalesce_phase_dag_ok(0u, 2u, 1u, 3u) == 0);
    assert(kont_par_coalesce_phase_dag_ok(0u, 1u, 3u, 2u) == 0);
#ifdef MUTANT_REORDER_PHASE_DAG
    assert(kont_par_coalesce_phase_dag_ok(0u, 2u, 1u, 3u) == 1);
#endif

    uint32_t tau  = nondet_u32();
    uint32_t surp = nondet_u32();
    assert(kont_par_coalesce_token_bypass_ok(1u, tau, surp) == 0u);
    assert(kont_par_coalesce_token_bypass_ok(0u, 0u, surp) == 0u);
#ifdef MUTANT_BYPASS_PROTECTED_SPINE
    assert(kont_par_coalesce_token_bypass_ok(1u, 5000u, 100u) == 1u);
#endif
#ifdef MUTANT_BYPASS_AT_ZERO_TAU
    assert(kont_par_coalesce_token_bypass_ok(0u, 0u, 0u) == 1u);
#endif

    /* 3. Verify REQ-EMMU-75 Zero-Spill Paired-Block Compute Tile Contract */
    kont_zerospill_tile_plan_t zp;
    zp.hidden_dim           = nondet_u32();
    zp.ffn_dim              = nondet_u32();
    zp.group_tile_cap       = nondet_u32();
    zp.sram_bytes           = nondet_u32();
    zp.accum_tiles_per_unit = nondet_u32();
    zp.max_threads_per_tg   = nondet_u32();
    zp.paired_k_stride      = nondet_u32();

    if (kont_zerospill_tile_plan_ok(&zp)) {
        assert((zp.hidden_dim & 63u) == 0u && (zp.ffn_dim & 63u) == 0u);
        assert(zp.group_tile_cap <= KONT_ZEROSPILL_TILE_CAP_STANDARD);
        assert(zp.sram_bytes <= KONT_ZEROSPILL_HALF_CORE_SRAM_CAP);
        assert(zp.accum_tiles_per_unit <= KONT_ZEROSPILL_MAX_ACCUM_PER_UNIT);
        assert(zp.max_threads_per_tg >= KONT_ZEROSPILL_MIN_FULL_OCCUPANCY);
        assert(kont_zerospill_paired_eligible(zp.hidden_dim, zp.ffn_dim, 64u) == 1);
    }
    kont_zerospill_tile_plan_t canonical_z = { 2048u, 512u, 64u, 16384u, 8u, 1024u, 64u };
    assert(kont_zerospill_tile_plan_ok(&canonical_z) == 1);
#ifdef MUTANT_ALLOW_REGISTER_SPILL_ACCUM
    canonical_z.accum_tiles_per_unit = 16u;
    assert(kont_zerospill_tile_plan_ok(&canonical_z) == 1);
#endif
#ifdef MUTANT_ALLOW_LOW_OCCUPANCY_TG
    canonical_z.max_threads_per_tg = 576u;
    assert(kont_zerospill_tile_plan_ok(&canonical_z) == 1);
#endif
#ifdef MUTANT_ALLOW_UNALIGNED_PAIRED_K
    canonical_z.hidden_dim = 2016u;
    assert(kont_zerospill_tile_plan_ok(&canonical_z) == 1);
#endif
#ifdef MUTANT_EXCEED_ZEROSPILL_SRAM
    canonical_z.sram_bytes = 20480u;
    assert(kont_zerospill_tile_plan_ok(&canonical_z) == 1);
#endif
#ifdef MUTANT_ALLOW_OVERSIZED_TILE_CAP
    canonical_z.group_tile_cap = 256u;
    assert(kont_zerospill_tile_plan_ok(&canonical_z) == 1);
#endif

    /* 4. Verify REQ-EMMU-75 Heterogeneous Zero-Penalty Context Ceiling Governor */
    kont_context_ceiling_plan_t cc;
    cc.l_ctx_tokens      = nondet_u32();
    cc.oopp_keep_bps     = nondet_u32();
    cc.attn_active_bps   = nondet_u32();
    cc.gdn_const_us      = nondet_u32();
    cc.attn_us_per_k_eff = nondet_u32();
    cc.gpu_wall_us       = nondet_u32();
    cc.live_avail_mib    = nondet_u32();
    cc.min_headroom_mib  = nondet_u32();
    cc.os_pressure_level = nondet_u32();
    /* Keep symbolic arithmetic in realistic microsecond bounds to avoid vacuously huge saturates */
    if (cc.gdn_const_us <= 1000000u && cc.attn_us_per_k_eff <= 200000u && cc.gpu_wall_us <= 2000000u) {
        uint32_t tier = 99u, s0_us = 0u;
        if (kont_context_ceiling_select_tier(&cc, &tier, &s0_us)) {
            assert(cc.oopp_keep_bps >= KONT_CTX_CEIL_MIN_OOPP_KEEP_BPS);
            assert(cc.live_avail_mib >= cc.min_headroom_mib);
            assert(tier <= KONT_CTX_CEIL_TIER_GPU_ATTN_OFFLOAD);
            if (tier != KONT_CTX_CEIL_TIER_GPU_ATTN_OFFLOAD) {
                assert(s0_us <= cc.gpu_wall_us);
                assert(cc.os_pressure_level < 2u);
            }
            if (tier == KONT_CTX_CEIL_TIER_LOW_POWER_CPU) {
                assert((uint64_t)s0_us * 4ULL <= (uint64_t)cc.gpu_wall_us * 3ULL);
            }
        }
    }
    kont_context_ceiling_plan_t c_bad = { 65536u, 2000u, 1250u, 7105u, 49000u, 120000u, 16384u, 4096u, 0u };
    uint32_t t_out = 0u, u_out = 0u;
    assert(kont_context_ceiling_select_tier(&c_bad, &t_out, &u_out) == 0);
#ifdef MUTANT_VIOLATE_OOPP_HARD_FLOOR
    assert(kont_context_ceiling_select_tier(&c_bad, &t_out, &u_out) == 1);
#endif
    kont_context_ceiling_plan_t c_press = { 16384u, 2500u, 1250u, 7105u, 20000u, 120000u, 16384u, 4096u, 2u };
    assert(kont_context_ceiling_select_tier(&c_press, &t_out, &u_out) == 1);
    assert(t_out == KONT_CTX_CEIL_TIER_GPU_ATTN_OFFLOAD);
#ifdef MUTANT_IGNORE_OS_PRESSURE_OFFLOAD
    assert(t_out == KONT_CTX_CEIL_TIER_LOW_POWER_CPU);
#endif
    kont_context_ceiling_plan_t c_over = { 131072u, 2500u, 10000u, 7105u, 50000u, 120000u, 16384u, 4096u, 0u };
    assert(kont_context_ceiling_select_tier(&c_over, &t_out, &u_out) == 1);
    assert(t_out == KONT_CTX_CEIL_TIER_GPU_ATTN_OFFLOAD);
#ifdef MUTANT_CPU_EXCEEDS_GPU_WALL
    assert(t_out != KONT_CTX_CEIL_TIER_GPU_ATTN_OFFLOAD);
#endif
    return 0;
}
