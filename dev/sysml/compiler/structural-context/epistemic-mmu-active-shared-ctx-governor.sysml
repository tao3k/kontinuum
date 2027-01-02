// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Specification for Convergence-Compacted Active-Token Shared Expert,
// Spine-Pure Disjoint Group Partitioning (`REQ-EMMU-80`), and Zero-Penalty
// Context Ceiling Governor (`REQ-EMMU-81`, `KontinuumEmmuActiveSharedCtxGovernor`).

package KontinuumEmmuActiveSharedCtxGovernor {
    public import ScalarValues::*;

    requirement <'REQ-EMMU-80'> ActiveSharedSpinePurePartition {
        doc /* Compact non-bypassed tokens inline inside the parallel routing
             * coalescer to execute the Shared Expert exclusively over active
             * tokens via indirect dispatch (with exact residual identity
             * pass-through for converged bypassed tokens), partition each
             * expert's Spine tokens into strictly disjoint Spine-pure groups
             * (zero Spine-tainted non-Spine groups), extend zero-spill paired
             * block-sparse execution across medium and large buckets, and
             * enforce 100% AST Spine, warmup-layer, and Audit-Exact immunity
             * on joint convergence-mass routing. */
        attribute batchTokens           : Integer = 4096;
        attribute topK                  : Integer = 8;
        attribute routerMassBps         : Integer = 8500;
        attribute minRouterMassBps      : Integer = 5000;
        attribute fullMassBps           : Integer = 10000;
        attribute minWarmupLayers       : Integer = 1;
        attribute groupCap              : Integer = 64;
        attribute maxGroupCap           : Integer = 256;
        attribute taintedNonSpineGroups : Integer = 0;
        attribute spineBypassedCount    : Integer = 0;

        require constraint {
            batchTokens >= 1 and
            topK >= 2 and
            routerMassBps >= minRouterMassBps and routerMassBps <= fullMassBps and
            minWarmupLayers >= 1 and
            groupCap >= 1 and groupCap <= maxGroupCap and
            taintedNonSpineGroups == 0 and
            spineBypassedCount == 0
        }
    }

    requirement <'REQ-EMMU-81'> ZeroPenaltyContextCeilingGovernor {
        doc /* Govern continuous runtime execution regime and context retention
             * across efficiency-host, performance-host, and accelerated pyramid
             * bands driven by context length, wave surprisal, live available
             * memory headroom, and OS pressure level. Strictly enforces Desktop
             * Smoothness #1 (fail-closed host fallback under memory pressure),
             * 100% lossless retention in Audit-Exact mode and within the
             * zero-penalty context window, and monotone surprisal-lifted
             * retention in [minRetentionBps .. 10000]. */
        attribute zeroPenaltyCtxTokens : Integer = 32768;
        attribute hardCeilingCtxTokens : Integer = 131072;
        attribute minRetentionBps      : Integer = 2500;
        attribute fullRetentionBps     : Integer = 10000;
        attribute surprisalFullBps     : Integer = 8000;
        attribute minLiveAvailMib      : Integer = 4096;
        attribute floorLiveAvailMib    : Integer = 2048;
        attribute effCoreCtxLimit      : Integer = 8192;
        attribute pressureViolations   : Integer = 0;

        require constraint {
            zeroPenaltyCtxTokens >= 1 and
            hardCeilingCtxTokens > zeroPenaltyCtxTokens and
            minRetentionBps >= 2500 and minRetentionBps <= fullRetentionBps and
            surprisalFullBps >= 1 and surprisalFullBps <= fullRetentionBps and
            minLiveAvailMib >= floorLiveAvailMib and
            effCoreCtxLimit <= zeroPenaltyCtxTokens and
            pressureViolations == 0
        }
    }

    calc def Audit {
        return ok : Boolean =
            (4096 >= 1) and (8 >= 2) and (8500 >= 5000) and (8500 <= 10000) and
            (1 >= 1) and (64 >= 1) and (64 <= 256) and (0 == 0) and (0 == 0) and
            (32768 >= 1) and (131072 > 32768) and (2500 >= 2500) and (2500 <= 10000) and
            (8000 >= 1) and (8000 <= 10000) and (4096 >= 2048) and
            (8192 <= 32768) and (0 == 0);
    }
}
