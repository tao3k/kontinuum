// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Specification for Closed-Loop Convergence-Novelty Pyramidal
// Compaction (`REQ-EMMU-82`) and Shared-Gate Adaptive Token Compaction,
// Warmup-Safe Non-Spine Router-Mass & Compact-Bucket Block-Sparse Execution
// (`REQ-EMMU-83`, `KontinuumEmmuConvPyramidGateCompact`).

package KontinuumEmmuConvPyramidGateCompact {
    public import ScalarValues::*;

    requirement <'REQ-EMMU-82'> ClosedLoopConvergenceNoveltyPyramid {
        doc /* Synthesize a monotonic non-increasing per-layer token pyramid
             * schedule directly from runtime context-ceiling retention targets,
             * preserving warmup layers, non-prunable layers, Attention Sinks,
             * Local-Tail windows, AST Spine tokens, and the >= 25% retention
             * floor. On compaction boundaries, record live residual convergence
             * novelty before radix-histogram selection so already-converged
             * non-protected tokens are compacted ahead of high-novelty tokens. */
        attribute batchTokens           : Integer = 4096;
        attribute layerCount            : Integer = 8;
        attribute warmupLayers          : Integer = 1;
        attribute targetRetentionBps    : Integer = 2500;
        attribute minRetentionBps       : Integer = 2500;
        attribute fullRetentionBps      : Integer = 10000;
        attribute sinkTokens            : Integer = 64;
        attribute localTailTokens       : Integer = 128;
        attribute spinePinnedCount      : Integer = 256;
        attribute terminalTokens        : Integer = 1024;
        attribute protectedFloor        : Integer = 1024;
        attribute spineDroppedCount     : Integer = 0;

        require constraint {
            batchTokens >= 1 and
            layerCount >= 1 and layerCount <= 64 and
            warmupLayers >= 1 and warmupLayers <= layerCount and
            targetRetentionBps >= minRetentionBps and targetRetentionBps <= fullRetentionBps and
            sinkTokens + localTailTokens + spinePinnedCount <= protectedFloor and
            protectedFloor <= terminalTokens and terminalTokens <= batchTokens and
            spineDroppedCount == 0
        }
    }

    requirement <'REQ-EMMU-83'> SharedGateWarmupMassCompactSparse {
        doc /* Compact low-gate non-Spine tokens out of Shared Expert execution
             * via live shared-gate thresholds while preserving 100% AST Spine,
             * warmup-layer, and Audit-Exact immunity; allow warmup-safe
             * high-confidence router-mass pruning (>= 8000 bps, floor >= 4)
             * exclusively on non-Spine tokens; and extend zero-spill paired
             * block-sparse execution to compact medium buckets using strictly
             * disjoint block-energy buffer slots. */
        attribute topK                  : Integer = 8;
        attribute shGateSkipTauBps      : Integer = 2500;
        attribute maxShGateSkipTauBps   : Integer = 5000;
        attribute warmupMassBps         : Integer = 8500;
        attribute minWarmupMassBps      : Integer = 8000;
        attribute warmupKFloor          : Integer = 4;
        attribute b4EnergyBase          : Integer = 0;
        attribute b4EnergyCap           : Integer = 1536;
        attribute b3EnergyBase          : Integer = 1536;
        attribute b3EnergyCap           : Integer = 512;
        attribute b2EnergyBase          : Integer = 2048;
        attribute b2EnergyCap           : Integer = 512;
        attribute totalEnergySlots      : Integer = 2560;
        attribute spineSharedSkipped    : Integer = 0;
        attribute spineWarmupPruned     : Integer = 0;

        require constraint {
            topK >= 2 and topK <= 16 and
            shGateSkipTauBps >= 0 and shGateSkipTauBps <= maxShGateSkipTauBps and
            warmupMassBps >= minWarmupMassBps and warmupMassBps <= 10000 and
            warmupKFloor >= 4 and warmupKFloor <= topK and
            b4EnergyBase + b4EnergyCap == b3EnergyBase and
            b3EnergyBase + b3EnergyCap == b2EnergyBase and
            b2EnergyBase + b2EnergyCap == totalEnergySlots and
            spineSharedSkipped == 0 and
            spineWarmupPruned == 0
        }
    }

    calc def Audit {
        return : Boolean =
            (4096 >= 1024) and
            (64 + 128 + 256 <= 1024) and
            (2500 >= 2500) and
            (2500 <= 5000) and
            (8500 >= 8000) and
            (4 >= 4) and (4 <= 8) and
            (0 + 1536 == 1536) and
            (1536 + 512 == 2048) and
            (2048 + 512 == 2560);
    }
}
