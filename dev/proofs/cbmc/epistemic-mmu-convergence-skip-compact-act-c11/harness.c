/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking & 14-Mutant Red-Team Verification Harness for
 * Online Self-Measured Residual-Convergence Epistemic Depth-Skip & Unified
 * Compact-Activation Zero-Dead-Write FFN Pipeline (`REQ-EMMU-76..77`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_convergence_skip_compact_act.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Verify REQ-EMMU-76 Policy Admission & Closed-Loop Self-Skip Safety */
    kont_conv_depth_skip_policy_t pol;
    pol.conv_tau_bps      = nondet_u32();
    pol.max_skip_streak   = nondet_u32();
    pol.audit_exact       = nondet_u32();
    pol.min_warmup_layers = nondet_u32();

    uint32_t layer  = nondet_u32();
    uint32_t ratio  = nondet_u32();
    uint32_t streak = nondet_u32();

    if (kont_conv_depth_skip_policy_ok(&pol)) {
        assert(pol.conv_tau_bps <= KONT_CONV_SKIP_MAX_TAU_BPS);
        if (pol.audit_exact != 0u) assert(pol.conv_tau_bps == 0u);
        if (pol.conv_tau_bps > 0u) {
            assert(pol.max_skip_streak >= 1u && pol.max_skip_streak <= KONT_CONV_SKIP_MAX_STREAK_LIMIT);
            assert(pol.min_warmup_layers >= 1u);
        }
        /* Protected AST Spine NEVER skips */
        assert(kont_conv_depth_skip_admit(&pol, layer, 1u, ratio, streak) == 0u);
        /* Layer 0 warmup NEVER skips */
        assert(kont_conv_depth_skip_admit(&pol, 0u, 0u, ratio, streak) == 0u);
        /* Token at streak ceiling NEVER skips */
        if (streak >= pol.max_skip_streak) {
            assert(kont_conv_depth_skip_admit(&pol, layer, 0u, ratio, streak) == 0u);
        }
        /* Bounded next-streak transition */
        uint32_t sk = kont_conv_depth_skip_admit(&pol, layer, 0u, ratio, streak);
        if (streak <= pol.max_skip_streak) {
            uint32_t nxt = kont_conv_depth_skip_next_streak(streak, sk, pol.max_skip_streak);
            assert(nxt <= pol.max_skip_streak);
            if (sk == 0u) assert(nxt == 0u);
            if (sk == 1u) assert(nxt == streak + 1u);
        }
    }

    kont_conv_depth_skip_policy_t canonical = { 2500u, 2u, 0u, 1u };
    assert(kont_conv_depth_skip_policy_ok(&canonical) == 1);
    assert(kont_conv_depth_skip_admit(&canonical, 1u, 0u, 1000u, 0u) == 1u);
    assert(kont_conv_depth_skip_admit(&canonical, 1u, 0u, 1000u, 1u) == 1u);
    assert(kont_conv_depth_skip_admit(&canonical, 1u, 0u, 1000u, 2u) == 0u);
    assert(kont_conv_depth_skip_admit(&canonical, 0u, 0u, 1000u, 0u) == 0u);
    assert(kont_conv_depth_skip_admit(&canonical, 2u, 1u, 1000u, 0u) == 0u);
    assert(kont_conv_depth_skip_admit(&canonical, 2u, 0u, 3000u, 0u) == 0u);

#ifdef MUTANT_SKIP_AT_WARMUP_LAYER0
    assert(kont_conv_depth_skip_admit(&canonical, 0u, 0u, 100u, 0u) == 1u);
#endif
#ifdef MUTANT_SKIP_PROTECTED_SPINE
    assert(kont_conv_depth_skip_admit(&canonical, 3u, 1u, 100u, 0u) == 1u);
#endif
#ifdef MUTANT_EXCEED_STREAK_CEILING
    assert(kont_conv_depth_skip_admit(&canonical, 3u, 0u, 100u, 2u) == 1u);
#endif
#ifdef MUTANT_ALLOW_AUDIT_EXACT_SKIP
    kont_conv_depth_skip_policy_t pa = { 2500u, 2u, 1u, 1u };
    assert(kont_conv_depth_skip_policy_ok(&pa) == 1);
#endif
#ifdef MUTANT_ALLOW_EXCESSIVE_TAU
    kont_conv_depth_skip_policy_t pt = { 7500u, 2u, 0u, 1u };
    assert(kont_conv_depth_skip_policy_ok(&pt) == 1);
#endif
#ifdef MUTANT_ALLOW_UNBOUNDED_STREAK_POLICY
    kont_conv_depth_skip_policy_t ps = { 2500u, 5u, 0u, 1u };
    assert(kont_conv_depth_skip_policy_ok(&ps) == 1);
#endif
#ifdef MUTANT_ALLOW_ZERO_WARMUP
    kont_conv_depth_skip_policy_t pw = { 2500u, 2u, 0u, 0u };
    assert(kont_conv_depth_skip_policy_ok(&pw) == 1);
#endif
#ifdef MUTANT_STREAK_NO_RESET_ON_EXEC
    assert(kont_conv_depth_skip_next_streak(2u, 0u, 2u) == 2u);
#endif

    /* 2. Verify REQ-EMMU-77 Unified Compact-Activation Zero-Dead-Write Pipeline */
    kont_compact_act_pipe_plan_t cp;
    cp.batch_tokens          = nondet_u32();
    cp.hidden_dim            = nondet_u32();
    cp.all_consumers_compact = nondet_u32();
    cp.emit_wide_xnorm       = nondet_u32();
    cp.fused_conv_telemetry  = nondet_u32();
    cp.reduce_sram_bytes     = nondet_u32();

    if (kont_compact_act_pipe_plan_ok(&cp)) {
        assert(cp.batch_tokens >= 1u && cp.batch_tokens <= 8192u);
        assert((cp.hidden_dim & 63u) == 0u);
        assert(cp.reduce_sram_bytes <= KONT_COMPACT_ACT_HALF_CORE_CAP);
        if (cp.emit_wide_xnorm == 0u) {
            assert(cp.all_consumers_compact != 0u);
            if (cp.batch_tokens <= 4096u && cp.hidden_dim <= 4096u) {
                uint64_t saved = kont_compact_act_saved_write_bytes(cp.batch_tokens, cp.hidden_dim, 0u);
                assert(saved > 0ULL);
            }
        }
    }

    kont_compact_act_pipe_plan_t c_ok = { 4096u, 2048u, 1u, 0u, 1u, 256u };
    assert(kont_compact_act_pipe_plan_ok(&c_ok) == 1);
    assert(kont_compact_act_saved_write_bytes(4096u, 2048u, 0u) == 33554432ULL);
    assert(kont_compact_act_saved_write_bytes(4096u, 2048u, 1u) == 0ULL);

#ifdef MUTANT_DROP_WIDE_WITH_WIDE_CONSUMER
    kont_compact_act_pipe_plan_t c_bad1 = { 4096u, 2048u, 0u, 0u, 1u, 256u };
    assert(kont_compact_act_pipe_plan_ok(&c_bad1) == 1);
#endif
#ifdef MUTANT_EXCEED_REDUCE_HALF_CORE_SRAM
    kont_compact_act_pipe_plan_t c_bad2 = { 4096u, 2048u, 1u, 0u, 1u, 20480u };
    assert(kont_compact_act_pipe_plan_ok(&c_bad2) == 1);
#endif
#ifdef MUTANT_UNALIGNED_HIDDEN_DIM
    kont_compact_act_pipe_plan_t c_bad3 = { 4096u, 2016u, 1u, 0u, 1u, 256u };
    assert(kont_compact_act_pipe_plan_ok(&c_bad3) == 1);
#endif
#ifdef MUTANT_ZERO_BATCH_COMPACT_PIPE
    kont_compact_act_pipe_plan_t c_bad4 = { 0u, 2048u, 1u, 0u, 1u, 256u };
    assert(kont_compact_act_pipe_plan_ok(&c_bad4) == 1);
#endif
#ifdef MUTANT_CLAIM_SAVED_WHEN_EMITTING_WIDE
    assert(kont_compact_act_saved_write_bytes(4096u, 2048u, 1u) > 0ULL);
#endif
#ifdef MUTANT_SKIP_ABOVE_THRESHOLD
    assert(kont_conv_depth_skip_admit(&canonical, 2u, 0u, 2500u, 0u) == 1u);
#endif
    return 0;
}
