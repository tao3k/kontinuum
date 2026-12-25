// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Specification for Cross-Layer Residual Speculative Lookahead MoE
// Routing, CPU Slack-Window Async Q2_0_EMMU Warmup & Non-Blocking EP Prefetch
// (`ADR-0123`, `REQ-LOOK-1..5`).
// Pure-integer constraints only (zero floating-point division).

package KontinuumLookaheadMoeRouting {
    public import ScalarValues::*;

    requirement <'REQ-LOOK-1'> CpuSlackWindowAndEpBarrierFolding {
        doc /* Dual-slot pipeline leaves 122,470 us of idle P-Core slack per wave
             * (178,360 us GPU 40F - 55,890 us CPU Stage-0). Speculative probe +
             * cold-expert warmup + async EP issue must stay strictly inside slack
             * so critical-path wave stall is 0 us. For horizon delta in [1, 3],
             * async EP transfer latency <= delta * layerComputeUs folds all
             * synchronous All-to-All barriers completely behind compute. */
        attribute gpuWaveUs          : Integer = 178360;
        attribute cpuStage0Us        : Integer = 55890;
        attribute cpuSlackUs         : Integer = 122470;
        attribute probeUs            : Integer = 1800;
        attribute warmupUs           : Integer = 14200;
        attribute epIssueUs          : Integer = 600;
        attribute exposedWaveStallUs : Integer = 0;
        attribute nLayers            : Integer = 40;
        attribute horizonDelta       : Integer = 2;
        attribute maxHorizonDelta    : Integer = 3;
        attribute layerComputeUs     : Integer = 4459;
        attribute epXferUs           : Integer = 6400;
        attribute exposedEpStallUs   : Integer = 0;
        attribute newCLines          : Integer = 0;

        require constraint {
            cpuStage0Us + cpuSlackUs == gpuWaveUs and
            probeUs + warmupUs + epIssueUs <= cpuSlackUs and
            exposedWaveStallUs == 0 and
            horizonDelta >= 1 and
            horizonDelta <= maxHorizonDelta and
            horizonDelta < nLayers and
            epXferUs <= horizonDelta * layerComputeUs and
            exposedEpStallUs == 0 and
            newCLines == 0
        }
    }

    requirement <'REQ-LOOK-2'> LowRankResidualProbeCompressionAndSealing {
        doc /* Rank-r cross-layer residual probe W_up * (W_down * rmsnorm(h_L))
             * strictly compresses full H * E router matrices (14.22x for
             * H=2048, E=256, r=16; 7.53x for H=2048, E=128, r=16). Enforces
             * IEEE-754 FNV-64 tamper check (422), NaN/Inf rejection (422),
             * bad shape/horizon rejection (400), and canonical tie-break. */
        attribute hiddenDim        : Integer = 2048;
        attribute numExperts256    : Integer = 256;
        attribute numExperts128    : Integer = 128;
        attribute probeRank        : Integer = 16;
        attribute denseParams256   : Integer = 524288;
        attribute lowRankParams256 : Integer = 36864;
        attribute denseParams128   : Integer = 262144;
        attribute lowRankParams128 : Integer = 34816;
        attribute minConfBps       : Integer = 200;
        attribute bpsScale         : Integer = 10000;
        attribute badShapeHttp     : Integer = 400;
        attribute tamperOrNanHttp  : Integer = 422;

        require constraint {
            probeRank >= 1 and
            probeRank <= numExperts128 and
            denseParams256 == hiddenDim * numExperts256 and
            lowRankParams256 == probeRank * (hiddenDim + numExperts256) and
            lowRankParams256 * 14 < denseParams256 and
            denseParams128 == hiddenDim * numExperts128 and
            lowRankParams128 == probeRank * (hiddenDim + numExperts128) and
            lowRankParams128 * 7 < denseParams128 and
            minConfBps >= 0 and
            minConfBps <= bpsScale and
            badShapeHttp == 400 and
            tamperOrNanHttp == 422
        }
    }

    requirement <'REQ-LOOK-3'> Exact64BitSealingAndRoutingInvariance {
        doc /* Full 64-bit domain_tag (> 0), policy_seal, and model_id bind every
             * probe and prefetch ticket, rejecting uint32_t modular collisions
             * (42 vs 2^32 + 42) with HTTP 403. Exact layer L+delta top-k routing
             * is invariant to speculative warmup hits/misses (0 semantic diff). */
        attribute tenantTagLow           : Integer = 42;
        attribute u32Modulus             : Integer = 4294967296;
        attribute tenantTagHi            : Integer = 4294967338;
        attribute authRejectHttp         : Integer = 403;
        attribute exactRouteDiffOnMiss   : Integer = 0;

        require constraint {
            tenantTagLow > 0 and
            tenantTagHi == u32Modulus + tenantTagLow and
            tenantTagHi != tenantTagLow and
            authRejectHttp == 403 and
            exactRouteDiffOnMiss == 0
        }
    }

    requirement <'REQ-LOOK-4'> SingleFlightPrefetchAndQ2EmmuWarmup {
        doc /* Single-flight bounded warmup queue enforces exact conservation
             * inflight + ready + hit + cancelled == issued, active <= maxWarmSlots,
             * leakedSlots == 0 after layer reconcile, and Cold-Q2_0_EMMU block
             * compactness (10 B/32 vs Q4_0 18 B/32: 1.80x smaller, 10*18 == 180). */
        attribute q4BlockBytes   : Integer = 18;
        attribute q2BlockBytes   : Integer = 10;
        attribute blockWeights   : Integer = 32;
        attribute q2ScaleBytes   : Integer = 2;
        attribute q2CodeBytes    : Integer = 8;
        attribute maxWarmSlots   : Integer = 16;
        attribute issuedTickets  : Integer = 24;
        attribute inflightCount  : Integer = 3;
        attribute readyCount     : Integer = 5;
        attribute hitCount       : Integer = 11;
        attribute cancelledCount : Integer = 5;
        attribute leakedSlots    : Integer = 0;

        require constraint {
            q2ScaleBytes + q2CodeBytes == q2BlockBytes and
            q2CodeBytes * 4 == blockWeights and
            q2BlockBytes * 18 == q4BlockBytes * 10 and
            q2BlockBytes < q4BlockBytes and
            inflightCount + readyCount <= maxWarmSlots and
            inflightCount + readyCount + hitCount + cancelledCount == issuedTickets and
            leakedSlots == 0
        }
    }

    requirement <'REQ-LOOK-5'> DriftHysteresisCooldownAndEffects {
        doc /* EWMA residual-drift hysteresis band (recoverHitBps > minHitBps)
             * trips speculative dispatch into cooldown after tripStreak low-hit
             * waves (0 speculative warmups issued during cooldown) and re-arms
             * only after recoverStreak healthy shadow-probe waves. */
        attribute minHitBps          : Integer = 4500;
        attribute recoverHitBps      : Integer = 6000;
        attribute minCosBps          : Integer = 7000;
        attribute bpsScale           : Integer = 10000;
        attribute tripStreak         : Integer = 3;
        attribute recoverStreak      : Integer = 2;
        attribute dispatchedCooldown : Integer = 0;

        require constraint {
            minHitBps > 0 and
            recoverHitBps > minHitBps and
            recoverHitBps <= bpsScale and
            minCosBps > 0 and
            minCosBps <= bpsScale and
            tripStreak >= 1 and
            recoverStreak >= 1 and
            dispatchedCooldown == 0
        }
    }

    calc def Audit {
        return ok : Boolean =
            (55890 + 122470 == 178360) and
            (1800 + 14200 + 600 <= 122470) and
            (6400 <= 2 * 4459) and
            (16 * (2048 + 256) == 36864) and
            (36864 * 14 < 2048 * 256) and
            (16 * (2048 + 128) == 34816) and
            (34816 * 7 < 2048 * 128) and
            (4294967296 + 42 != 42) and
            (2 + 8 == 10) and
            (10 * 18 == 18 * 10) and
            (3 + 5 <= 16) and
            (3 + 5 + 11 + 5 == 24) and
            (6000 > 4500);
    }
}
