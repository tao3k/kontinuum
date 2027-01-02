// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Executable SysML v2 Adversarial Formal-Challenge Witnesses & Audit Gate (C1..C9).
// Contract `part def` / `calc def` definitions live in `escape-velocity-formal-contracts.sysml`.
// Total witnesses: 14 admitted + 35 rejected = 49 mechanized witnesses covering Waves 1-5.
//
// Validate via:
//   sysml -strict -no-record-cache -validate -calc 'EscapeVelocityFormalChallenges::Audit()' project.sysml dev/sysml
package EscapeVelocityFormalChallenges {
    private import ScalarValues::*;
    private import EscapeVelocityFormalContracts::*;

    // =========================================================================
    // Admitted Witnesses (14 Hardened Post-Challenge Contracts: C1..C9)
    // =========================================================================

    part admittedC1ClusteredMoeW6 : MoeSpecWaveContract {
        attribute :>> windowW = 6;
        attribute :>> acceptedA = 4;
        attribute :>> topK = 8;
        attribute :>> uniqueExpertsU = 16;     // clustered routing (2514 < 7880 MB, >3.1x win)
        attribute :>> baseDenseMB = 1426;
        attribute :>> expertSliceMB = 68;
        attribute :>> draftCostMB = 0;         // symbolic / CopySpec zero-GPU draft
        attribute :>> pleColdPagesInWave = 12;
        attribute :>> plePrefetchQueueCap = 16;
        attribute :>> idLevelPinEviction = true;
    }

    part admittedC2SingletonLeftFold : JumpForwardSyncContract {
        attribute :>> byteOutDegree = 1;
        attribute :>> legalTokenCount = 1;
        attribute :>> spanLenL = 12;
        attribute :>> audit0Ulp = true;
        attribute :>> leftFoldReduction = true;
        attribute :>> specialTokenAliasChecked = true;
    }

    part admittedC3QsaPos5Versioned : QsaSelectionContract {
        attribute :>> queryPos = 5;
        attribute :>> blockSize = 4;
        attribute :>> budgetToks = 2048;
        attribute :>> maxCtx = 1048576;
        attribute :>> selectedFullBlocks = 1;      // block 0 = [0..3]
        attribute :>> tailUncompressedToks = 2;    // tokens {4, 5} uncompressed
        attribute :>> maxSelectedBlockEnd = 3;     // 3 <= 5 strictly causal
        attribute :>> deduplicatedUnion = true;
        attribute :>> versionedTreeBlockKey = true;
        attribute :>> ancestorMaskEnforced = true;
    }

    part admittedC3Qsa1MBounded : QsaSelectionContract {
        attribute :>> queryPos = 1048574;          // (pos+1)%4 = 3 tail tokens
        attribute :>> blockSize = 4;
        attribute :>> budgetToks = 2048;
        attribute :>> maxCtx = 1048576;
        attribute :>> selectedFullBlocks = 511;    // 511*4 + 3 = 2047 <= 2048
        attribute :>> tailUncompressedToks = 3;
        attribute :>> maxSelectedBlockEnd = 1048571;
        attribute :>> deduplicatedUnion = true;
        attribute :>> versionedTreeBlockKey = true;
        attribute :>> ancestorMaskEnforced = true;
    }

    part admittedC4DoubleBufSwizzleAudit : CertifyingTileSynthContract {
        attribute :>> baseOffMod16 = 0;
        attribute :>> kMod32 = 0;
        attribute :>> usesSplitSoa = true;
        attribute :>> usesXorSwizzle = true;
        attribute :>> sramPadWasteBytes = 0;
        attribute :>> sramBytes = 16384;           // 2 x 8192B double-buffered 64x64 FP16
        attribute :>> maxSramBytes = 32768;
        attribute :>> pipelineStagesS = 2;
        attribute :>> overlapsLoadAndMma = true;
        attribute :>> kTiles = 4;
        attribute :>> prodBarriers = 4;
        attribute :>> consBarriers = 4;
        attribute :>> audit0Ulp = true;
        attribute :>> structuralRedTreeEq = true;
        attribute :>> buildTimeCodegenWired = true;
    }

    part admittedC5MultiShotClonedSafe : ContinuationFrameContract {
        attribute :>> promptMode = 3;              // multiShot
        attribute :>> capturesHeapFrame = true;
        attribute :>> ownedHandleCount = 2;
        attribute :>> cloneHookEmitted = true;
        attribute :>> crossesCommitBarrier = false;
        attribute :>> shiftOrCloneAllowed = true;
        attribute :>> hasOpaqueIndirectCall = false;
        attribute :>> demandWidenedToTop = false;
        attribute :>> migrationDigestMatched = true;
        attribute :>> migrationEpoch = 5;
        attribute :>> targetMinEpoch = 5;
    }

    part admittedC5BarrierFailClosed : ContinuationFrameContract {
        attribute :>> promptMode = 1;              // abortOnly, zero capture
        attribute :>> capturesHeapFrame = false;
        attribute :>> ownedHandleCount = 1;
        attribute :>> cloneHookEmitted = false;
        attribute :>> crossesCommitBarrier = true;
        attribute :>> shiftOrCloneAllowed = false; // properly refused at commit barrier
        attribute :>> hasOpaqueIndirectCall = true;
        attribute :>> demandWidenedToTop = true;   // widened to Top
        attribute :>> migrationDigestMatched = true;
        attribute :>> migrationEpoch = 7;
        attribute :>> targetMinEpoch = 5;
    }

    part admittedC6DualEpoch48BitSafe : DualEpochQsbrContract {
        attribute :>> epochFieldBits = 48;         // tier:2 | pins:14 | epoch:48 in 64-bit word
        attribute :>> publishHasReleaseFence = true;
        attribute :>> gpuFenceHasReleaseFence = true;
        attribute :>> slotRetireEpoch = 1;
        attribute :>> cpuSafeEpoch = 2;            // strict > 1
        attribute :>> gpuFenceEpoch = 2;           // strict > 1
        attribute :>> reclaimPermitted = true;
    }

    part admittedC7CalmMonotoneQuorumWake : BiTemporalAscentContract {
        attribute :>> tracksBothValidAndKnownTime = true;
        attribute :>> usesDredOverDelete = true;
        attribute :>> negationStrictlyStratified = true;
        attribute :>> queryIsMonotone = true;      // 2-of-3 distinct issuer quorum
        attribute :>> frontierClosed = false;      // monotone wake safe BEFORE slow tool 3!
        attribute :>> issuerDedupEnforced = true;
        attribute :>> earlyWakeOrThinkClose = true;
    }

    part admittedC7ClosedFrontierNegClose : BiTemporalAscentContract {
        attribute :>> tracksBothValidAndKnownTime = true;
        attribute :>> usesDredOverDelete = true;
        attribute :>> negationStrictlyStratified = true;
        attribute :>> queryIsMonotone = false;     // stratified negation `not(invalidated)`
        attribute :>> frontierClosed = true;       // safe once frontier closed
        attribute :>> issuerDedupEnforced = true;
        attribute :>> earlyWakeOrThinkClose = true;
    }

    part admittedC8SurgicalRewindAndUnresolvedEsc : RewindAndSagaContract {
        attribute :>> earliestDirtyPMin = 1;
        attribute :>> actualCutPos = 1;
        attribute :>> sseFlushedPos = 1;
        attribute :>> rewindsUsed = 2;
        attribute :>> maxRewinds = 3;
        attribute :>> audit0Ulp = true;
        attribute :>> droppedCausalSuffix = true;
        attribute :>> immuneSiblingsUntouched = true;
        attribute :>> toolTimedOut = true;
        attribute :>> hasIdempotencyKey = false;
        attribute :>> blindRetryIssued = false;
        attribute :>> escalatedUnresolved = true;
    }

    part admittedC9FullStackSeamAligned : CrossLayerSeamContract {
        attribute :>> reqAudit0Ulp = true;
        attribute :>> kernelCertAudit0Ulp = true;
        attribute :>> forcedChunkLen = 4;          // 4 * 4 = 16 <= PREFETCH_Q_CAP
        attribute :>> coldPagesPerTok = 4;
        attribute :>> prefetchQueueCap = 16;
        attribute :>> poolSlots = 32;              // (1 + 1) * 16 double-wave QSBR headroom
        attribute :>> inFlightWavesD = 1;
        attribute :>> waveSlots = 16;
        attribute :>> maxConcurrentPins = 2048;    // <= 16,383 (14-bit pin field)
        attribute :>> rewindCutPos = 5;            // >= max(sse=0, toolFloor=4)
        attribute :>> sseFlushedPos = 0;
        attribute :>> committedToolFloor = 4;
        attribute :>> frameIsTop = false;
        attribute :>> closesNegThink = true;
        attribute :>> keptQsaMaxBlockEnd = 3;      // block 0 [0..3], block 1 [4..7] dropped!
        attribute :>> regionDelimitedBpe = true;   // preserves LeanPoo C4 prefix across BPE
    }

    part admittedC9DualDominanceBudget : FiveTermLatencyContract {
        // Clustered W=6, U=16, A=4 (~628.5 MB/tok -> 4221 us @ 148.9 GB/s) vs B=1 (13230 us)
        attribute :>> kBwUs = 4221;
        attribute :>> kAmxUs = 180;
        attribute :>> kIpcUs = 15;
        attribute :>> kSyncUs = 25;
        attribute :>> kRedundantUs = 800;
        attribute :>> h0BwUs = 13230;
        attribute :>> h0AmxUs = 90;
        attribute :>> h0IpcUs = 120;
        attribute :>> h0SyncUs = 60;
        attribute :>> h0RedundantUs = 4000;
        attribute :>> claimsRawDominance = true;   // 4441 < 13500 AND 5241 < 17500!
    }

    part admittedC9AdaptiveGainCrossovers : AdaptiveGainCrossoverContract {
        attribute :>> ctxLenN = 1048576;
        attribute :>> qsaBudget = 2048;
        attribute :>> qsaIndexerCost = 256;
        attribute :>> qsaEnabled = true;           // 1M > 2304 (>455x net win)
        attribute :>> dredAffectedEdges = 8;
        attribute :>> dredTrackCost = 4;
        attribute :>> totalGraphEdges = 1000;
        attribute :>> usesIncrementalDred = true;  // 20 < 1000 (50x win)
        attribute :>> doubleBufSramBytes = 16384;  // XOR swizzle fits 2 TGs in 32 KiB!
        attribute :>> twoTgOccupancyCapBytes = 16384;
    }

    // =========================================================================
    // Rejected Legacy / Refuted Witnesses (35 Formal Counterexamples: C1..C9)
    // =========================================================================

    part rejectedC1IndependentW63Explosion : MoeSpecWaveContract {
        attribute :>> windowW = 63; attribute :>> acceptedA = 8; attribute :>> topK = 8;
        attribute :>> uniqueExpertsU = 221; attribute :>> baseDenseMB = 1426;
        attribute :>> expertSliceMB = 68; attribute :>> draftCostMB = 0;
        attribute :>> pleColdPagesInWave = 252; attribute :>> plePrefetchQueueCap = 16;
        attribute :>> idLevelPinEviction = true;
    }

    part rejectedC1CountOnlyEviction : MoeSpecWaveContract {
        attribute :>> windowW = 6; attribute :>> acceptedA = 4; attribute :>> topK = 8;
        attribute :>> uniqueExpertsU = 16; attribute :>> baseDenseMB = 1426;
        attribute :>> expertSliceMB = 68; attribute :>> draftCostMB = 0;
        attribute :>> pleColdPagesInWave = 12; attribute :>> plePrefetchQueueCap = 16;
        attribute :>> idLevelPinEviction = false;
    }

    part rejectedC2ByteUniqueBpeSplit : JumpForwardSyncContract {
        attribute :>> byteOutDegree = 1; attribute :>> legalTokenCount = 2;
        attribute :>> spanLenL = 2; attribute :>> audit0Ulp = true;
        attribute :>> leftFoldReduction = true; attribute :>> specialTokenAliasChecked = true;
    }

    part rejectedC2ParallelScanUnderAudit : JumpForwardSyncContract {
        attribute :>> byteOutDegree = 1; attribute :>> legalTokenCount = 1;
        attribute :>> spanLenL = 4; attribute :>> audit0Ulp = true;
        attribute :>> leftFoldReduction = false; attribute :>> specialTokenAliasChecked = true;
    }

    part rejectedC3NaiveUndedupQsa : QsaSelectionContract {
        attribute :>> queryPos = 100; attribute :>> blockSize = 4; attribute :>> budgetToks = 2048;
        attribute :>> maxCtx = 1048576; attribute :>> selectedFullBlocks = 10;
        attribute :>> tailUncompressedToks = 1; attribute :>> maxSelectedBlockEnd = 23;
        attribute :>> deduplicatedUnion = false; attribute :>> versionedTreeBlockKey = true;
        attribute :>> ancestorMaskEnforced = true;
    }

    part rejectedC3PartialTailFutureLeak : QsaSelectionContract {
        attribute :>> queryPos = 5; attribute :>> blockSize = 4; attribute :>> budgetToks = 2048;
        attribute :>> maxCtx = 1048576; attribute :>> selectedFullBlocks = 2;
        attribute :>> tailUncompressedToks = 0; attribute :>> maxSelectedBlockEnd = 7;
        attribute :>> deduplicatedUnion = true; attribute :>> versionedTreeBlockKey = true;
        attribute :>> ancestorMaskEnforced = true;
    }

    part rejectedC3PositionOnlyTreeAlias : QsaSelectionContract {
        attribute :>> queryPos = 6; attribute :>> blockSize = 4; attribute :>> budgetToks = 2048;
        attribute :>> maxCtx = 1048576; attribute :>> selectedFullBlocks = 1;
        attribute :>> tailUncompressedToks = 3; attribute :>> maxSelectedBlockEnd = 3;
        attribute :>> deduplicatedUnion = true; attribute :>> versionedTreeBlockKey = false;
        attribute :>> ancestorMaskEnforced = false;
    }

    part rejectedC4TrustMeBoolFlagSplitK : CertifyingTileSynthContract {
        attribute :>> baseOffMod16 = 0; attribute :>> kMod32 = 0; attribute :>> usesSplitSoa = true;
        attribute :>> usesXorSwizzle = true; attribute :>> sramPadWasteBytes = 0;
        attribute :>> sramBytes = 16384; attribute :>> maxSramBytes = 32768;
        attribute :>> pipelineStagesS = 2; attribute :>> overlapsLoadAndMma = true;
        attribute :>> kTiles = 4; attribute :>> prodBarriers = 4; attribute :>> consBarriers = 4;
        attribute :>> audit0Ulp = true; attribute :>> structuralRedTreeEq = false;
        attribute :>> buildTimeCodegenWired = true;
    }

    part rejectedC4SingleBufOverlap : CertifyingTileSynthContract {
        attribute :>> baseOffMod16 = 0; attribute :>> kMod32 = 0; attribute :>> usesSplitSoa = true;
        attribute :>> usesXorSwizzle = true; attribute :>> sramPadWasteBytes = 0;
        attribute :>> sramBytes = 8192; attribute :>> maxSramBytes = 32768;
        attribute :>> pipelineStagesS = 1; attribute :>> overlapsLoadAndMma = true;
        attribute :>> kTiles = 4; attribute :>> prodBarriers = 4; attribute :>> consBarriers = 4;
        attribute :>> audit0Ulp = true; attribute :>> structuralRedTreeEq = true;
        attribute :>> buildTimeCodegenWired = true;
    }

    part rejectedC4InterleavedMisaligned : CertifyingTileSynthContract {
        attribute :>> baseOffMod16 = 2; attribute :>> kMod32 = 16; attribute :>> usesSplitSoa = false;
        attribute :>> usesXorSwizzle = false; attribute :>> sramPadWasteBytes = 1024;
        attribute :>> sramBytes = 9216; attribute :>> maxSramBytes = 32768;
        attribute :>> pipelineStagesS = 2; attribute :>> overlapsLoadAndMma = true;
        attribute :>> kTiles = 4; attribute :>> prodBarriers = 3; attribute :>> consBarriers = 4;
        attribute :>> audit0Ulp = false; attribute :>> structuralRedTreeEq = false;
        attribute :>> buildTimeCodegenWired = false;
    }

    part rejectedC4OrphanUnwiredAlgebra : CertifyingTileSynthContract {
        attribute :>> baseOffMod16 = 0; attribute :>> kMod32 = 0; attribute :>> usesSplitSoa = true;
        attribute :>> usesXorSwizzle = true; attribute :>> sramPadWasteBytes = 0;
        attribute :>> sramBytes = 16384; attribute :>> maxSramBytes = 32768;
        attribute :>> pipelineStagesS = 2; attribute :>> overlapsLoadAndMma = true;
        attribute :>> kTiles = 4; attribute :>> prodBarriers = 4; attribute :>> consBarriers = 4;
        attribute :>> audit0Ulp = true; attribute :>> structuralRedTreeEq = true;
        attribute :>> buildTimeCodegenWired = false;
    }

    part rejectedC5MultiShotNoCloneHook : ContinuationFrameContract {
        attribute :>> promptMode = 3; attribute :>> capturesHeapFrame = true;
        attribute :>> ownedHandleCount = 1; attribute :>> cloneHookEmitted = false;
        attribute :>> crossesCommitBarrier = false; attribute :>> shiftOrCloneAllowed = true;
        attribute :>> hasOpaqueIndirectCall = false; attribute :>> demandWidenedToTop = false;
        attribute :>> migrationDigestMatched = true; attribute :>> migrationEpoch = 5;
        attribute :>> targetMinEpoch = 5;
    }

    part rejectedC5CrossBarrierReplay : ContinuationFrameContract {
        attribute :>> promptMode = 3; attribute :>> capturesHeapFrame = true;
        attribute :>> ownedHandleCount = 0; attribute :>> cloneHookEmitted = true;
        attribute :>> crossesCommitBarrier = true; attribute :>> shiftOrCloneAllowed = true;
        attribute :>> hasOpaqueIndirectCall = false; attribute :>> demandWidenedToTop = false;
        attribute :>> migrationDigestMatched = true; attribute :>> migrationEpoch = 5;
        attribute :>> targetMinEpoch = 5;
    }

    part rejectedC5OpaqueCallUnwidened : ContinuationFrameContract {
        attribute :>> promptMode = 2; attribute :>> capturesHeapFrame = false;
        attribute :>> ownedHandleCount = 1; attribute :>> cloneHookEmitted = false;
        attribute :>> crossesCommitBarrier = false; attribute :>> shiftOrCloneAllowed = true;
        attribute :>> hasOpaqueIndirectCall = true; attribute :>> demandWidenedToTop = false;
        attribute :>> migrationDigestMatched = true; attribute :>> migrationEpoch = 5;
        attribute :>> targetMinEpoch = 5;
    }

    part rejectedC5StaleMigrationEpoch : ContinuationFrameContract {
        attribute :>> promptMode = 2; attribute :>> capturesHeapFrame = false;
        attribute :>> ownedHandleCount = 0; attribute :>> cloneHookEmitted = false;
        attribute :>> crossesCommitBarrier = false; attribute :>> shiftOrCloneAllowed = true;
        attribute :>> hasOpaqueIndirectCall = false; attribute :>> demandWidenedToTop = false;
        attribute :>> migrationDigestMatched = true; attribute :>> migrationEpoch = 3;
        attribute :>> targetMinEpoch = 5;
    }

    part rejectedC6Legacy16BitEpochWrap : DualEpochQsbrContract {
        attribute :>> epochFieldBits = 16; attribute :>> publishHasReleaseFence = true;
        attribute :>> gpuFenceHasReleaseFence = true; attribute :>> slotRetireEpoch = 1;
        attribute :>> cpuSafeEpoch = 2; attribute :>> gpuFenceEpoch = 2;
        attribute :>> reclaimPermitted = true;
    }

    part rejectedC6OffByOneGeReclaim : DualEpochQsbrContract {
        attribute :>> epochFieldBits = 48; attribute :>> publishHasReleaseFence = true;
        attribute :>> gpuFenceHasReleaseFence = true; attribute :>> slotRetireEpoch = 1;
        attribute :>> cpuSafeEpoch = 1; attribute :>> gpuFenceEpoch = 1;
        attribute :>> reclaimPermitted = true;
    }

    part rejectedC6SkipGpuFence : DualEpochQsbrContract {
        attribute :>> epochFieldBits = 48; attribute :>> publishHasReleaseFence = true;
        attribute :>> gpuFenceHasReleaseFence = true; attribute :>> slotRetireEpoch = 1;
        attribute :>> cpuSafeEpoch = 2; attribute :>> gpuFenceEpoch = 0;
        attribute :>> reclaimPermitted = true;
    }

    part rejectedC6RelaxedGpuFence : DualEpochQsbrContract {
        attribute :>> epochFieldBits = 48; attribute :>> publishHasReleaseFence = true;
        attribute :>> gpuFenceHasReleaseFence = false; attribute :>> slotRetireEpoch = 1;
        attribute :>> cpuSafeEpoch = 2; attribute :>> gpuFenceEpoch = 2;
        attribute :>> reclaimPermitted = true;
    }

    part rejectedC7NaiveRefcountCycle : BiTemporalAscentContract {
        attribute :>> tracksBothValidAndKnownTime = true; attribute :>> usesDredOverDelete = false;
        attribute :>> negationStrictlyStratified = true; attribute :>> queryIsMonotone = true;
        attribute :>> frontierClosed = true; attribute :>> issuerDedupEnforced = true;
        attribute :>> earlyWakeOrThinkClose = false;
    }

    part rejectedC7PrematureNegThinkClose : BiTemporalAscentContract {
        attribute :>> tracksBothValidAndKnownTime = true; attribute :>> usesDredOverDelete = true;
        attribute :>> negationStrictlyStratified = true; attribute :>> queryIsMonotone = false;
        attribute :>> frontierClosed = false; attribute :>> issuerDedupEnforced = true;
        attribute :>> earlyWakeOrThinkClose = true;
    }

    part rejectedC7DuplicateIssuerReplay : BiTemporalAscentContract {
        attribute :>> tracksBothValidAndKnownTime = true; attribute :>> usesDredOverDelete = true;
        attribute :>> negationStrictlyStratified = true; attribute :>> queryIsMonotone = true;
        attribute :>> frontierClosed = false; attribute :>> issuerDedupEnforced = false;
        attribute :>> earlyWakeOrThinkClose = true;
    }

    part rejectedC8RewindPastSse : RewindAndSagaContract {
        attribute :>> earliestDirtyPMin = 0; attribute :>> actualCutPos = 0;
        attribute :>> sseFlushedPos = 1; attribute :>> rewindsUsed = 1;
        attribute :>> maxRewinds = 3; attribute :>> audit0Ulp = true;
        attribute :>> droppedCausalSuffix = true; attribute :>> immuneSiblingsUntouched = true;
        attribute :>> toolTimedOut = false; attribute :>> hasIdempotencyKey = true;
        attribute :>> blindRetryIssued = false; attribute :>> escalatedUnresolved = false;
    }

    part rejectedC8BlindRetryNoIdemKey : RewindAndSagaContract {
        attribute :>> earliestDirtyPMin = 1; attribute :>> actualCutPos = 1;
        attribute :>> sseFlushedPos = 0; attribute :>> rewindsUsed = 0;
        attribute :>> maxRewinds = 3; attribute :>> audit0Ulp = true;
        attribute :>> droppedCausalSuffix = true; attribute :>> immuneSiblingsUntouched = true;
        attribute :>> toolTimedOut = true; attribute :>> hasIdempotencyKey = false;
        attribute :>> blindRetryIssued = true; attribute :>> escalatedUnresolved = false;
    }

    part rejectedC8UnboundedLivelock : RewindAndSagaContract {
        attribute :>> earliestDirtyPMin = 0; attribute :>> actualCutPos = 0;
        attribute :>> sseFlushedPos = 0; attribute :>> rewindsUsed = 4;
        attribute :>> maxRewinds = 3; attribute :>> audit0Ulp = false;
        attribute :>> droppedCausalSuffix = true; attribute :>> immuneSiblingsUntouched = true;
        attribute :>> toolTimedOut = false; attribute :>> hasIdempotencyKey = true;
        attribute :>> blindRetryIssued = false; attribute :>> escalatedUnresolved = false;
    }

    part rejectedC8FakeAuditSuffixReuse : RewindAndSagaContract {
        attribute :>> earliestDirtyPMin = 0; attribute :>> actualCutPos = 0;
        attribute :>> sseFlushedPos = 0; attribute :>> rewindsUsed = 1;
        attribute :>> maxRewinds = 3; attribute :>> audit0Ulp = true;
        attribute :>> droppedCausalSuffix = false; attribute :>> immuneSiblingsUntouched = true;
        attribute :>> toolTimedOut = false; attribute :>> hasIdempotencyKey = true;
        attribute :>> blindRetryIssued = false; attribute :>> escalatedUnresolved = false;
    }

    // --- C9 Rejected Cross-Layer Seam & Negative-ROI Counterexamples (9) ---

    part rejectedC9SeamAuditDispatchesFastKernel : CrossLayerSeamContract {
        attribute :>> reqAudit0Ulp = true; attribute :>> kernelCertAudit0Ulp = false; // C4 x C2!
        attribute :>> forcedChunkLen = 4; attribute :>> coldPagesPerTok = 4; attribute :>> prefetchQueueCap = 16;
        attribute :>> poolSlots = 32; attribute :>> inFlightWavesD = 1; attribute :>> waveSlots = 16;
        attribute :>> maxConcurrentPins = 256; attribute :>> rewindCutPos = 5;
        attribute :>> sseFlushedPos = 0; attribute :>> committedToolFloor = 4;
        attribute :>> frameIsTop = false; attribute :>> closesNegThink = false;
        attribute :>> keptQsaMaxBlockEnd = 3; attribute :>> regionDelimitedBpe = true;
    }

    part rejectedC9SeamUnchunkedL40PleBurst : CrossLayerSeamContract {
        attribute :>> reqAudit0Ulp = true; attribute :>> kernelCertAudit0Ulp = true;
        attribute :>> forcedChunkLen = 40; attribute :>> coldPagesPerTok = 4; attribute :>> prefetchQueueCap = 16; // 160 > 16!
        attribute :>> poolSlots = 32; attribute :>> inFlightWavesD = 1; attribute :>> waveSlots = 16;
        attribute :>> maxConcurrentPins = 256; attribute :>> rewindCutPos = 5;
        attribute :>> sseFlushedPos = 0; attribute :>> committedToolFloor = 4;
        attribute :>> frameIsTop = false; attribute :>> closesNegThink = false;
        attribute :>> keptQsaMaxBlockEnd = 3; attribute :>> regionDelimitedBpe = true;
    }

    part rejectedC9SeamUnderprovisionedQsbrPool : CrossLayerSeamContract {
        attribute :>> reqAudit0Ulp = true; attribute :>> kernelCertAudit0Ulp = true;
        attribute :>> forcedChunkLen = 4; attribute :>> coldPagesPerTok = 4; attribute :>> prefetchQueueCap = 16;
        attribute :>> poolSlots = 16; attribute :>> inFlightWavesD = 1; attribute :>> waveSlots = 16; // 16 < 32 deadlock!
        attribute :>> maxConcurrentPins = 256; attribute :>> rewindCutPos = 5;
        attribute :>> sseFlushedPos = 0; attribute :>> committedToolFloor = 4;
        attribute :>> frameIsTop = false; attribute :>> closesNegThink = false;
        attribute :>> keptQsaMaxBlockEnd = 3; attribute :>> regionDelimitedBpe = true;
    }

    part rejectedC9SeamBufferedThinkToolRewind : CrossLayerSeamContract {
        attribute :>> reqAudit0Ulp = true; attribute :>> kernelCertAudit0Ulp = true;
        attribute :>> forcedChunkLen = 4; attribute :>> coldPagesPerTok = 4; attribute :>> prefetchQueueCap = 16;
        attribute :>> poolSlots = 32; attribute :>> inFlightWavesD = 1; attribute :>> waveSlots = 16;
        attribute :>> maxConcurrentPins = 256; attribute :>> rewindCutPos = 1;
        attribute :>> sseFlushedPos = 0; attribute :>> committedToolFloor = 4; // 1 >= 0 but 1 < 4!
        attribute :>> frameIsTop = false; attribute :>> closesNegThink = false;
        attribute :>> keptQsaMaxBlockEnd = -1; attribute :>> regionDelimitedBpe = true;
    }

    part rejectedC9SeamQsaStraddlingBlockLeak : CrossLayerSeamContract {
        attribute :>> reqAudit0Ulp = true; attribute :>> kernelCertAudit0Ulp = true;
        attribute :>> forcedChunkLen = 4; attribute :>> coldPagesPerTok = 4; attribute :>> prefetchQueueCap = 16;
        attribute :>> poolSlots = 32; attribute :>> inFlightWavesD = 1; attribute :>> waveSlots = 16;
        attribute :>> maxConcurrentPins = 256; attribute :>> rewindCutPos = 5;
        attribute :>> sseFlushedPos = 0; attribute :>> committedToolFloor = 4;
        attribute :>> frameIsTop = false; attribute :>> closesNegThink = false;
        attribute :>> keptQsaMaxBlockEnd = 7; attribute :>> regionDelimitedBpe = true; // leaks {5,6,7}!
    }

    part rejectedC9MetricConflationSlowRaw : FiveTermLatencyContract {
        // Red-Line C: tTotal 1400 < 2000, YET tRaw 1100 > 1000 — CANNOT claim raw dominance!
        attribute :>> kBwUs = 950; attribute :>> kAmxUs = 100; attribute :>> kIpcUs = 20;
        attribute :>> kSyncUs = 30; attribute :>> kRedundantUs = 300;
        attribute :>> h0BwUs = 800; attribute :>> h0AmxUs = 50; attribute :>> h0IpcUs = 100;
        attribute :>> h0SyncUs = 50; attribute :>> h0RedundantUs = 1000;
        attribute :>> claimsRawDominance = true;
    }

    part rejectedC9ShortCtxQsaLoss : AdaptiveGainCrossoverContract {
        attribute :>> ctxLenN = 1024; attribute :>> qsaBudget = 2048; attribute :>> qsaIndexerCost = 256;
        attribute :>> qsaEnabled = true; // 1024 <= 2304 -> indexer slowdown!
        attribute :>> dredAffectedEdges = 8; attribute :>> dredTrackCost = 4; attribute :>> totalGraphEdges = 1000;
        attribute :>> usesIncrementalDred = true;
        attribute :>> doubleBufSramBytes = 16384; attribute :>> twoTgOccupancyCapBytes = 16384;
    }

    part rejectedC9HighChurnDredNoFallback : AdaptiveGainCrossoverContract {
        attribute :>> ctxLenN = 1048576; attribute :>> qsaBudget = 2048; attribute :>> qsaIndexerCost = 256;
        attribute :>> qsaEnabled = true;
        attribute :>> dredAffectedEdges = 700; attribute :>> dredTrackCost = 4; attribute :>> totalGraphEdges = 1000;
        attribute :>> usesIncrementalDred = true; // 1404 >= 1000 -> must fallback to batch!
        attribute :>> doubleBufSramBytes = 16384; attribute :>> twoTgOccupancyCapBytes = 16384;
    }

    part rejectedC9PaddedSramOccupancyCliff : AdaptiveGainCrossoverContract {
        attribute :>> ctxLenN = 1048576; attribute :>> qsaBudget = 2048; attribute :>> qsaIndexerCost = 256;
        attribute :>> qsaEnabled = true;
        attribute :>> dredAffectedEdges = 8; attribute :>> dredTrackCost = 4; attribute :>> totalGraphEdges = 1000;
        attribute :>> usesIncrementalDred = true;
        attribute :>> doubleBufSramBytes = 18432; attribute :>> twoTgOccupancyCapBytes = 16384; // 2x9216B spills to 1 TG!
    }

    part admittedC5C6UnifiedTriDomainSafe : ContinuationEpochReclamationContract {
        attribute :>> stateBits = 2; attribute :>> modeBits = 1; attribute :>> dirtyBits = 1;
        attribute :>> genBits = 12; attribute :>> epochBits = 44; attribute :>> maxFixnumPosBits = 60;
        attribute :>> dirtyCheckedInSameCas = true; attribute :>> cloneBeforePromote = true;
        attribute :>> delimitedFastAbort = true;
        attribute :>> retireEpoch = 65536; attribute :>> cpuSafeEpoch = 65537; attribute :>> gpuFenceEpoch = 65537;
        attribute :>> hasLiveParkedCont = true; attribute :>> minParkedEpoch = 65537;
        attribute :>> reclaimsNow = true;
    }

    part rejectedC5C6DualEpochParkedUaf : ContinuationEpochReclamationContract {
        attribute :>> stateBits = 2; attribute :>> modeBits = 1; attribute :>> dirtyBits = 1;
        attribute :>> genBits = 12; attribute :>> epochBits = 44; attribute :>> maxFixnumPosBits = 60;
        attribute :>> dirtyCheckedInSameCas = true; attribute :>> cloneBeforePromote = true;
        attribute :>> delimitedFastAbort = true;
        attribute :>> retireEpoch = 1; attribute :>> cpuSafeEpoch = 2; attribute :>> gpuFenceEpoch = 2;
        attribute :>> hasLiveParkedCont = true; attribute :>> minParkedEpoch = 1;
        attribute :>> reclaimsNow = true; // BUG: parked continuation still pins epoch 1!
    }

    part rejectedC5C6SplitDirtyToctou : ContinuationEpochReclamationContract {
        attribute :>> stateBits = 2; attribute :>> modeBits = 1; attribute :>> dirtyBits = 1;
        attribute :>> genBits = 12; attribute :>> epochBits = 44; attribute :>> maxFixnumPosBits = 60;
        attribute :>> dirtyCheckedInSameCas = false; // BUG: split checkDirty(); casState() TOCTOU!
        attribute :>> cloneBeforePromote = true; attribute :>> delimitedFastAbort = true;
        attribute :>> retireEpoch = 1; attribute :>> cpuSafeEpoch = 2; attribute :>> gpuFenceEpoch = 2;
        attribute :>> hasLiveParkedCont = false; attribute :>> minParkedEpoch = 0; attribute :>> reclaimsNow = false;
    }

    part rejectedC5NestedWithCatchTimeTravel : ContinuationEpochReclamationContract {
        attribute :>> stateBits = 2; attribute :>> modeBits = 1; attribute :>> dirtyBits = 1;
        attribute :>> genBits = 12; attribute :>> epochBits = 44; attribute :>> maxFixnumPosBits = 60;
        attribute :>> dirtyCheckedInSameCas = true; attribute :>> cloneBeforePromote = true;
        attribute :>> delimitedFastAbort = false; // BUG: undelimited with-catch time-travel on multi-shot clone!
        attribute :>> retireEpoch = 1; attribute :>> cpuSafeEpoch = 2; attribute :>> gpuFenceEpoch = 2;
        attribute :>> hasLiveParkedCont = false; attribute :>> minParkedEpoch = 0; attribute :>> reclaimsNow = false;
    }

    calc def Audit {
        return : Boolean =
            MoeSpecWaveAdmitted(admittedC1ClusteredMoeW6) and
            JumpForwardSyncAdmitted(admittedC2SingletonLeftFold) and
            QsaSelectionAdmitted(admittedC3QsaPos5Versioned) and
            QsaSelectionAdmitted(admittedC3Qsa1MBounded) and
            CertifyingTileSynthAdmitted(admittedC4DoubleBufSwizzleAudit) and
            ContinuationFrameAdmitted(admittedC5MultiShotClonedSafe) and
            ContinuationFrameAdmitted(admittedC5BarrierFailClosed) and
            DualEpochQsbrAdmitted(admittedC6DualEpoch48BitSafe) and
            BiTemporalAscentAdmitted(admittedC7CalmMonotoneQuorumWake) and
            BiTemporalAscentAdmitted(admittedC7ClosedFrontierNegClose) and
            RewindAndSagaAdmitted(admittedC8SurgicalRewindAndUnresolvedEsc) and
            CrossLayerSeamAdmitted(admittedC9FullStackSeamAligned) and
            FiveTermLatencyAdmitted(admittedC9DualDominanceBudget) and
            AdaptiveGainCrossoverAdmitted(admittedC9AdaptiveGainCrossovers) and
            ContinuationEpochReclamationAdmitted(admittedC5C6UnifiedTriDomainSafe) and
            not MoeSpecWaveAdmitted(rejectedC1IndependentW63Explosion) and
            not MoeSpecWaveAdmitted(rejectedC1CountOnlyEviction) and
            not JumpForwardSyncAdmitted(rejectedC2ByteUniqueBpeSplit) and
            not JumpForwardSyncAdmitted(rejectedC2ParallelScanUnderAudit) and
            not QsaSelectionAdmitted(rejectedC3NaiveUndedupQsa) and
            not QsaSelectionAdmitted(rejectedC3PartialTailFutureLeak) and
            not QsaSelectionAdmitted(rejectedC3PositionOnlyTreeAlias) and
            not CertifyingTileSynthAdmitted(rejectedC4TrustMeBoolFlagSplitK) and
            not CertifyingTileSynthAdmitted(rejectedC4SingleBufOverlap) and
            not CertifyingTileSynthAdmitted(rejectedC4InterleavedMisaligned) and
            not CertifyingTileSynthAdmitted(rejectedC4OrphanUnwiredAlgebra) and
            not ContinuationFrameAdmitted(rejectedC5MultiShotNoCloneHook) and
            not ContinuationFrameAdmitted(rejectedC5CrossBarrierReplay) and
            not ContinuationFrameAdmitted(rejectedC5OpaqueCallUnwidened) and
            not ContinuationFrameAdmitted(rejectedC5StaleMigrationEpoch) and
            not DualEpochQsbrAdmitted(rejectedC6Legacy16BitEpochWrap) and
            not DualEpochQsbrAdmitted(rejectedC6OffByOneGeReclaim) and
            not DualEpochQsbrAdmitted(rejectedC6SkipGpuFence) and
            not DualEpochQsbrAdmitted(rejectedC6RelaxedGpuFence) and
            not BiTemporalAscentAdmitted(rejectedC7NaiveRefcountCycle) and
            not BiTemporalAscentAdmitted(rejectedC7PrematureNegThinkClose) and
            not BiTemporalAscentAdmitted(rejectedC7DuplicateIssuerReplay) and
            not RewindAndSagaAdmitted(rejectedC8RewindPastSse) and
            not RewindAndSagaAdmitted(rejectedC8BlindRetryNoIdemKey) and
            not RewindAndSagaAdmitted(rejectedC8UnboundedLivelock) and
            not RewindAndSagaAdmitted(rejectedC8FakeAuditSuffixReuse) and
            not CrossLayerSeamAdmitted(rejectedC9SeamAuditDispatchesFastKernel) and
            not CrossLayerSeamAdmitted(rejectedC9SeamUnchunkedL40PleBurst) and
            not CrossLayerSeamAdmitted(rejectedC9SeamUnderprovisionedQsbrPool) and
            not CrossLayerSeamAdmitted(rejectedC9SeamBufferedThinkToolRewind) and
            not CrossLayerSeamAdmitted(rejectedC9SeamQsaStraddlingBlockLeak) and
            not FiveTermLatencyAdmitted(rejectedC9MetricConflationSlowRaw) and
            not AdaptiveGainCrossoverAdmitted(rejectedC9ShortCtxQsaLoss) and
            not AdaptiveGainCrossoverAdmitted(rejectedC9HighChurnDredNoFallback) and
            not AdaptiveGainCrossoverAdmitted(rejectedC9PaddedSramOccupancyCliff) and
            not ContinuationEpochReclamationAdmitted(rejectedC5C6DualEpochParkedUaf) and
            not ContinuationEpochReclamationAdmitted(rejectedC5C6SplitDirtyToctou) and
            not ContinuationEpochReclamationAdmitted(rejectedC5NestedWithCatchTimeTravel);
    }
}
