// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Package #32 for ADR-0112:
//   Adaptive Merkle-Pyramid Crossover x Online Residual-Convergence Depth-Skip
//   x Zero-Spill Paired-AMX x Compact FP16 Pipe x Single-CB VPT Migration
//   (`Runtime.emmu +convergence-zerospill-wave`).

package KontinuumEmmuConvergenceZeroSpillProtocols {
    private import ScalarValues::*;

    requirement def <'REQ-EMMUCZW-1'> AdaptiveMerklePyramidCrossover {
        doc /* Adaptive Merkle-Pyramid Crossover stays strictly flat when Audit-Exact
             * is set OR b_unique < min_pyramid_b_uniq, and preserves pinned floor
             * monotonically when full pyramid executes above the crossover. */
    }

    requirement def <'REQ-EMMUCZW-2'> ConvergenceSkipZeroSpillClosure {
        doc /* Audit-Exact mode locks conv_skip_tau_bps == 0 and Q4_K precision;
             * compact FP16 activation pipe requires zero-spill paired AMX; protected
             * AST spine and warmup layer 0 are strictly immune to convergence skip. */
    }

    requirement def <'REQ-EMMUCZW-3'> Stage0ContextCeilingPressureGuard {
        doc /* Heterogeneous Stage-0 Context Ceiling routes to GPU offload and degrades
             * ring concurrency to 1 in-flight wave under elevated OS memory pressure. */
    }

    requirement <'REQ-EMMUCZW-1'> reqEmmuCzw1 : AdaptiveMerklePyramidCrossover;
    requirement <'REQ-EMMUCZW-2'> reqEmmuCzw2 : ConvergenceSkipZeroSpillClosure;
    requirement <'REQ-EMMUCZW-3'> reqEmmuCzw3 : Stage0ContextCeilingPressureGuard;

    calc def AdaptiveDeepTokens {
        in bUniq : Integer; in minPyrB : Integer; in quarterTarget : Integer;
        in pinned : Integer; in auditExact : Boolean; in enableAdapt : Boolean;
        attribute forceFlat : Boolean = auditExact or (enableAdapt and (bUniq < minPyrB));
        attribute raw : Integer = if quarterTarget >= pinned ? quarterTarget else pinned;
        return out : Integer = if forceFlat ? bUniq else (if raw <= bUniq ? raw else bUniq);
    }

    calc def EffConvSkipTau {
        in auditExact : Boolean; in useParZs : Boolean; in useCompact : Boolean; in reqTau : Integer;
        return tau : Integer = if (auditExact or (not useParZs) or (not useCompact)) ? 0 else reqTau;
    }

    calc def ConvSkipAdmit {
        in layerIdx : Integer; in isSpine : Boolean; in ratioBps : Integer;
        in tauBps : Integer; in curStreak : Integer; in maxStreak : Integer;
        return skip : Boolean =
            (tauBps > 0) and (tauBps <= 5000) and (layerIdx >= 1) and
            (not isSpine) and (curStreak < maxStreak) and (maxStreak <= 3) and
            (ratioBps < tauBps);
    }

    calc def Stage0Tier {
        in plvl : Integer; in totUs : Integer; in gpuWallUs : Integer;
        return tier : Integer =
            if (plvl >= 2 or totUs > gpuWallUs) ? 2
            else if (totUs * 4 <= gpuWallUs * 3) ? 0
            else 1;
    }

    calc def Audit {
        // 12 Executable Positive + Adversarial Negative Witnesses
        attribute w1_adapt_flat_below_768 : Boolean = (AdaptiveDeepTokens(568, 768, 142, 64, false, true) == 568);
        attribute w2_adapt_pyramid_above_768 : Boolean = (AdaptiveDeepTokens(1072, 768, 268, 64, false, true) == 268);
        attribute w3_adapt_respects_pinned : Boolean = (AdaptiveDeepTokens(1072, 768, 268, 320, false, true) == 320);
        attribute w4_audit_exact_flat : Boolean = (AdaptiveDeepTokens(1072, 768, 268, 64, true, true) == 1072);
        attribute w5_audit_locks_conv_tau : Boolean = (EffConvSkipTau(true, true, true, 2500) == 0);
        attribute w6_compact_requires_zerospill : Boolean = (EffConvSkipTau(false, false, true, 2500) == 0);
        attribute w7_conv_enabled_nominal : Boolean = (EffConvSkipTau(false, true, true, 2500) == 2500);
        attribute w8_spine_immune_conv_skip : Boolean = (ConvSkipAdmit(4, true, 100, 2500, 0, 2) == false);
        attribute w9_layer0_immune_conv_skip : Boolean = (ConvSkipAdmit(0, false, 100, 2500, 0, 2) == false);
        attribute w10_streak_ceiling_blocks : Boolean = (ConvSkipAdmit(4, false, 100, 2500, 2, 2) == false);
        attribute w11_stage0_ecore_nominal : Boolean = (Stage0Tier(0, 1200, 6000) == 0);
        attribute w12_stage0_pressure_offload : Boolean = (Stage0Tier(2, 1200, 6000) == 2);

        return ok : Boolean =
            w1_adapt_flat_below_768 and w2_adapt_pyramid_above_768 and w3_adapt_respects_pinned and
            w4_audit_exact_flat and w5_audit_locks_conv_tau and w6_compact_requires_zerospill and
            w7_conv_enabled_nominal and w8_spine_immune_conv_skip and w9_layer0_immune_conv_skip and
            w10_streak_ceiling_blocks and w11_stage0_ecore_nominal and w12_stage0_pressure_offload;
    }
}
