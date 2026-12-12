// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Executable SysML v2 Adversarial Formal-Challenge Contract Definitions (C1..C9).
// Companion witness & audit suite lives in `escape-velocity-formal-challenges.sysml`.
// C3/C4 linearization, suffix preservation, and acyclic C4.Ranked invalidation are
// supplied upstream by `lean-poo` (`LeanPoo.C4.*`, `LeanPoo.Prototype.C3*`,
// `LeanPoo.Proof.Invalidation`, 292 C4 theorems, 0 sorry) via `C4ContextPrefix.lean`.
//
// Validate via:
//   sysml -strict -no-record-cache -validate -calc 'EscapeVelocityFormalChallenges::Audit()' project.sysml dev/sysml
package EscapeVelocityFormalContracts {
    private import ScalarValues::*;

    // =========================================================================
    // C1: Sparse MoE Speculative Window Phase Boundary & PLE Burst / ID-Pin
    // =========================================================================

    part def MoeSpecWaveContract {
        attribute windowW : Integer;
        attribute acceptedA : Integer;
        attribute topK : Integer;
        attribute uniqueExpertsU : Integer;
        attribute baseDenseMB : Integer;       // shared/attn/LM-head bytes read once per wave
        attribute expertSliceMB : Integer;     // per-routed-expert bytes across all MoE layers
        attribute draftCostMB : Integer;       // 0 for symbolic/CopySpec, e.g. 1125 for 2B Q4 MTP
        attribute pleColdPagesInWave : Integer;
        attribute plePrefetchQueueCap : Integer;
        attribute idLevelPinEviction : Boolean; // true = exact bucket-ID set, false = anonymous count
    }

    calc def MoeSpecWaveAdmitted {
        in w : MoeSpecWaveContract;
        return : Boolean =
            (w.windowW >= 1) and
            (w.acceptedA >= 1) and
            (w.acceptedA <= w.windowW) and
            (w.topK >= 1) and
            (w.uniqueExpertsU >= w.topK) and
            (w.uniqueExpertsU <= w.windowW * w.topK) and
            ((w.baseDenseMB + w.uniqueExpertsU * w.expertSliceMB + w.draftCostMB) <
             (w.acceptedA * (w.baseDenseMB + w.topK * w.expertSliceMB))) and
            (w.pleColdPagesInWave <= w.plePrefetchQueueCap) and
            w.idLevelPinEviction;
    }

    // =========================================================================
    // C2: Token-Level Singleton Jump-Forward & Audit0ULP Batch-Sync Reduction
    // =========================================================================

    part def JumpForwardSyncContract {
        attribute byteOutDegree : Integer;
        attribute legalTokenCount : Integer;   // MUST be 1 across entire vocab (`ForcedDecodeSpan`)
        attribute spanLenL : Integer;
        attribute audit0Ulp : Boolean;
        attribute leftFoldReduction : Boolean; // false = re-associated parallel scan (FastCommodity only)
        attribute specialTokenAliasChecked : Boolean;
    }

    calc def JumpForwardSyncAdmitted {
        in j : JumpForwardSyncContract;
        return : Boolean =
            (j.spanLenL >= 1) and
            (j.spanLenL <= 63) and
            (j.byteOutDegree >= 1) and
            (j.legalTokenCount == 1) and
            j.specialTokenAliasChecked and
            ((not j.audit0Ulp) or j.leftFoldReduction);
    }

    // =========================================================================
    // C3: QSA 1M Sparse Attention Dedup, Partial Tail & Tree-Ancestor Isolation
    // =========================================================================

    part def QsaSelectionContract {
        attribute queryPos : Integer;
        attribute blockSize : Integer;             // 4
        attribute budgetToks : Integer;            // 2048
        attribute maxCtx : Integer;                // 1048576
        attribute selectedFullBlocks : Integer;    // deduplicated union |sink U local U topK|
        attribute tailUncompressedToks : Integer;  // (queryPos + 1) % 4 in 0..3
        attribute maxSelectedBlockEnd : Integer;   // 4 * maxBlock + 3
        attribute deduplicatedUnion : Boolean;
        attribute versionedTreeBlockKey : Boolean; // committed(b) | speculative(b, lastNode)
        attribute ancestorMaskEnforced : Boolean;
    }

    calc def QsaSelectionAdmitted {
        in q : QsaSelectionContract;
        return : Boolean =
            (q.blockSize == 4) and
            (q.budgetToks == 2048) and
            (q.queryPos >= 0) and
            (q.queryPos < q.maxCtx) and
            q.deduplicatedUnion and
            (q.tailUncompressedToks >= 0) and
            (q.tailUncompressedToks <= 3) and
            ((q.tailUncompressedToks == 0 and q.selectedFullBlocks <= 512) or
             (q.tailUncompressedToks > 0 and q.selectedFullBlocks <= 511)) and
            (q.selectedFullBlocks * q.blockSize + q.tailUncompressedToks <= q.budgetToks) and
            (q.maxSelectedBlockEnd <= q.queryPos) and
            q.versionedTreeBlockKey and
            q.ancestorMaskEnforced;
    }

    // =========================================================================
    // C4: C4-Tile (Certifying Tile Algebra) & Pipeline Barriers
    // =========================================================================

    part def CertifyingTileSynthContract {
        attribute baseOffMod16 : Integer;
        attribute kMod32 : Integer;
        attribute usesSplitSoa : Boolean;
        attribute usesXorSwizzle : Boolean;
        attribute sramPadWasteBytes : Integer;
        attribute sramBytes : Integer;
        attribute maxSramBytes : Integer;
        attribute pipelineStagesS : Integer;
        attribute overlapsLoadAndMma : Boolean;
        attribute kTiles : Integer;
        attribute prodBarriers : Integer;
        attribute consBarriers : Integer;
        attribute audit0Ulp : Boolean;
        attribute structuralRedTreeEq : Boolean;   // b1Tree == bNTree (replaces trust-me boolean flag)
        attribute buildTimeCodegenWired : Boolean; // wired into metal-shader-gen.ss (no orphan algebra)
    }

    calc def CertifyingTileSynthAdmitted {
        in t : CertifyingTileSynthContract;
        return : Boolean =
            t.usesSplitSoa and
            (t.baseOffMod16 == 0) and
            (t.kMod32 == 0) and
            t.usesXorSwizzle and
            (t.sramPadWasteBytes == 0) and
            (t.sramBytes >= 0) and
            (t.sramBytes <= t.maxSramBytes) and
            (t.pipelineStagesS >= 1) and
            ((not t.overlapsLoadAndMma) or (t.pipelineStagesS >= 2)) and
            (t.kTiles >= 1) and
            (t.prodBarriers == t.kTiles) and
            (t.consBarriers == t.kTiles) and
            ((not t.audit0Ulp) or t.structuralRedTreeEq) and
            t.buildTimeCodegenWired;
    }

    // =========================================================================
    // C5: Continuation Compiler Frame Specialization, COW Ownership & Barriers
    // =========================================================================

    part def ContinuationFrameContract {
        // mode: 0=tail, 1=abort, 2=oneShot, 3=multiShot
        attribute promptMode : Integer;
        attribute capturesHeapFrame : Boolean;
        attribute ownedHandleCount : Integer;
        attribute cloneHookEmitted : Boolean;
        attribute crossesCommitBarrier : Boolean;  // flushed SSE or committed external write
        attribute shiftOrCloneAllowed : Boolean;
        attribute hasOpaqueIndirectCall : Boolean;
        attribute demandWidenedToTop : Boolean;
        attribute migrationDigestMatched : Boolean;
        attribute migrationEpoch : Integer;
        attribute targetMinEpoch : Integer;
    }

    calc def ContinuationFrameAdmitted {
        in f : ContinuationFrameContract;
        return : Boolean =
            (f.promptMode >= 0) and (f.promptMode <= 3) and
            (((f.promptMode != 0) and (f.promptMode != 1)) or (not f.capturesHeapFrame)) and
            ((f.promptMode != 3) or (f.ownedHandleCount == 0) or f.cloneHookEmitted) and
            ((not f.crossesCommitBarrier) or (not f.shiftOrCloneAllowed)) and
            ((not f.hasOpaqueIndirectCall) or f.demandWidenedToTop) and
            f.migrationDigestMatched and
            (f.migrationEpoch >= f.targetMinEpoch);
    }

    // =========================================================================
    // C6: Atomic Weak-Memory Lowering & Dual-Epoch QSBR Reclamation
    // =========================================================================

    part def DualEpochQsbrContract {
        attribute epochFieldBits : Integer;        // MUST be >= 48 (16-bit wraps at 65536 -> ABA!)
        attribute publishHasReleaseFence : Boolean;
        attribute gpuFenceHasReleaseFence : Boolean;
        attribute slotRetireEpoch : Integer;
        attribute cpuSafeEpoch : Integer;
        attribute gpuFenceEpoch : Integer;
        attribute reclaimPermitted : Boolean;
    }

    calc def DualEpochQsbrAdmitted {
        in r : DualEpochQsbrContract;
        return : Boolean =
            (r.epochFieldBits >= 48) and
            r.publishHasReleaseFence and
            r.gpuFenceHasReleaseFence and
            ((not r.reclaimPermitted) or
             ((r.cpuSafeEpoch > r.slotRetireEpoch) and (r.gpuFenceEpoch > r.slotRetireEpoch)));
    }

    // =========================================================================
    // C7: Bi-Temporal x Incremental Lattice ASCENT & CALM Early-Wake
    // =========================================================================

    part def BiTemporalAscentContract {
        attribute tracksBothValidAndKnownTime : Boolean;
        attribute usesDredOverDelete : Boolean;    // false = naive support refcount (phantom cycle!)
        attribute negationStrictlyStratified : Boolean;
        attribute queryIsMonotone : Boolean;
        attribute frontierClosed : Boolean;
        attribute issuerDedupEnforced : Boolean;   // false = replay [0,0] triggers 2-of-3!
        attribute earlyWakeOrThinkClose : Boolean;
    }

    calc def BiTemporalAscentAdmitted {
        in a : BiTemporalAscentContract;
        return : Boolean =
            a.tracksBothValidAndKnownTime and
            a.usesDredOverDelete and
            a.negationStrictlyStratified and
            a.issuerDedupEnforced and
            ((not a.earlyWakeOrThinkClose) or a.queryIsMonotone or a.frontierClosed);
    }

    // =========================================================================
    // C8: Surgical Rewind p_min, Ranking Termination & External Saga Recovery
    // =========================================================================

    part def RewindAndSagaContract {
        attribute earliestDirtyPMin : Integer;
        attribute actualCutPos : Integer;
        attribute sseFlushedPos : Integer;
        attribute rewindsUsed : Integer;
        attribute maxRewinds : Integer;
        attribute audit0Ulp : Boolean;
        attribute droppedCausalSuffix : Boolean;
        attribute immuneSiblingsUntouched : Boolean;
        attribute toolTimedOut : Boolean;
        attribute hasIdempotencyKey : Boolean;
        attribute blindRetryIssued : Boolean;
        attribute escalatedUnresolved : Boolean;
    }

    calc def RewindAndSagaAdmitted {
        in s : RewindAndSagaContract;
        return : Boolean =
            (s.actualCutPos == s.earliestDirtyPMin) and
            (s.actualCutPos >= s.sseFlushedPos) and
            (s.rewindsUsed >= 0) and
            (s.rewindsUsed <= s.maxRewinds) and
            ((not s.audit0Ulp) or s.droppedCausalSuffix) and
            s.immuneSiblingsUntouched and
            ((not s.toolTimedOut) or s.hasIdempotencyKey or
             ((not s.blindRetryIssued) and s.escalatedUnresolved));
    }

    // =========================================================================
    // C9a: Seven Cross-Layer Seam Composition Obligations
    // =========================================================================

    part def CrossLayerSeamContract {
        // Seam C4 x C2: request Audit0ULP MUST bind Audit0ULP left-fold kernel
        attribute reqAudit0Ulp : Boolean;
        attribute kernelCertAudit0Ulp : Boolean;
        // Seam C2 x C1: forced-decode chunk burst <= PREFETCH_Q_CAP
        attribute forcedChunkLen : Integer;
        attribute coldPagesPerTok : Integer;
        attribute prefetchQueueCap : Integer;
        // Seam C1 x C6: pool headroom >= (inFlightWaves + 1) * waveSlots & pins <= 16383
        attribute poolSlots : Integer;
        attribute inFlightWavesD : Integer;
        attribute waveSlots : Integer;
        attribute maxConcurrentPins : Integer;
        // Seam C5 x C8: rewind cut >= max(sseFlushed, committedToolFloor)
        attribute rewindCutPos : Integer;
        attribute sseFlushedPos : Integer;
        attribute committedToolFloor : Integer;
        // Seam C7 x C5: opaque `isTop` frame forbids tracked-only neg close
        attribute frameIsTop : Boolean;
        attribute closesNegThink : Boolean;
        // Seam C3 x C8: every kept QSA block end (4*b+3) strictly < rewindCutPos
        attribute keptQsaMaxBlockEnd : Integer;    // -1 when no compressed blocks kept
        // Seam LeanPoo C4 x C2: region-delimited tokenization prevents cross-node BPE merge
        attribute regionDelimitedBpe : Boolean;
    }

    calc def CrossLayerSeamAdmitted {
        in x : CrossLayerSeamContract;
        return : Boolean =
            ((not x.reqAudit0Ulp) or x.kernelCertAudit0Ulp) and
            (x.forcedChunkLen >= 1) and
            (x.coldPagesPerTok >= 1) and
            (x.forcedChunkLen * x.coldPagesPerTok <= x.prefetchQueueCap) and
            (x.poolSlots >= (x.inFlightWavesD + 1) * x.waveSlots) and
            (x.maxConcurrentPins >= 0) and
            (x.maxConcurrentPins <= 16383) and
            (x.rewindCutPos >= x.sseFlushedPos) and
            (x.rewindCutPos >= x.committedToolFloor) and
            ((not x.closesNegThink) or (not x.frameIsTop)) and
            (x.keptQsaMaxBlockEnd < x.rewindCutPos) and
            x.regionDelimitedBpe;
    }

    // =========================================================================
    // C9b: Five-Term Latency Budget & Adaptive Gain / ROI Crossovers (Red-Line C)
    // =========================================================================

    part def FiveTermLatencyContract {
        // Kontinuum candidate (us per useful task unit)
        attribute kBwUs : Integer;
        attribute kAmxUs : Integer;
        attribute kIpcUs : Integer;
        attribute kSyncUs : Integer;
        attribute kRedundantUs : Integer;
        // Baseline H0 (e.g. llama.cpp / SGLang, us per useful task unit)
        attribute h0BwUs : Integer;
        attribute h0AmxUs : Integer;
        attribute h0IpcUs : Integer;
        attribute h0SyncUs : Integer;
        attribute h0RedundantUs : Integer;
        // Claim flag: true when asserting BOTH raw_emitted_tok_s AND effective_task_tok_s win
        attribute claimsRawDominance : Boolean;
    }

    calc def FiveTermLatencyAdmitted {
        in b : FiveTermLatencyContract;
        return : Boolean =
            (b.kBwUs >= 0) and (b.kAmxUs >= 0) and (b.kIpcUs >= 0) and
            (b.kSyncUs >= 0) and (b.kRedundantUs >= 0) and
            (b.h0BwUs >= 0) and (b.h0AmxUs >= 0) and (b.h0IpcUs >= 0) and
            (b.h0SyncUs >= 0) and (b.h0RedundantUs >= 0) and
            // Must strictly beat H0 on effective total time:
            ((b.kBwUs + b.kAmxUs + b.kIpcUs + b.kSyncUs + b.kRedundantUs) <
             (b.h0BwUs + b.h0AmxUs + b.h0IpcUs + b.h0SyncUs + b.h0RedundantUs)) and
            // Red-Line C: claiming raw_emitted_tok_s dominance forbids hiding slower T_raw inside T_redundant!
            ((not b.claimsRawDominance) or
             ((b.kBwUs + b.kAmxUs + b.kIpcUs + b.kSyncUs) <
              (b.h0BwUs + b.h0AmxUs + b.h0IpcUs + b.h0SyncUs)));
    }

    part def AdaptiveGainCrossoverContract {
        // QSA sparse attention activated ONLY above crossover N > budget + cIdx
        attribute ctxLenN : Integer;
        attribute qsaBudget : Integer;
        attribute qsaIndexerCost : Integer;
        attribute qsaEnabled : Boolean;
        // DRed incremental activated ONLY when 2 * affected + cTrack < totalEdges
        attribute dredAffectedEdges : Integer;
        attribute dredTrackCost : Integer;
        attribute totalGraphEdges : Integer;
        attribute usesIncrementalDred : Boolean;
        // C4-Tile double-buffer fits 16 KiB occupancy threshold for 2 resident TGs in 32 KiB
        attribute doubleBufSramBytes : Integer;
        attribute twoTgOccupancyCapBytes : Integer;
    }

    calc def AdaptiveGainCrossoverAdmitted {
        in g : AdaptiveGainCrossoverContract;
        return : Boolean =
            ((not g.qsaEnabled) or (g.ctxLenN > g.qsaBudget + g.qsaIndexerCost)) and
            ((not g.usesIncrementalDred) or
             (2 * g.dredAffectedEdges + g.dredTrackCost < g.totalGraphEdges)) and
            (g.doubleBufSramBytes <= g.twoTgOccupancyCapBytes);
    }

    // Unified 60-bit continuation header & C5 x C6 Tri-Domain QSBR contract
    part def ContinuationEpochReclamationContract {
        attribute stateBits : Integer;
        attribute modeBits : Integer;
        attribute dirtyBits : Integer;
        attribute genBits : Integer;
        attribute epochBits : Integer;
        attribute maxFixnumPosBits : Integer;
        attribute dirtyCheckedInSameCas : Boolean;
        attribute cloneBeforePromote : Boolean;
        attribute delimitedFastAbort : Boolean;
        attribute retireEpoch : Integer;
        attribute cpuSafeEpoch : Integer;
        attribute gpuFenceEpoch : Integer;
        attribute hasLiveParkedCont : Boolean;
        attribute minParkedEpoch : Integer;
        attribute reclaimsNow : Boolean;
    }

    calc def ContinuationEpochReclamationAdmitted {
        in u : ContinuationEpochReclamationContract;
        return : Boolean =
            ((u.stateBits + u.modeBits + u.dirtyBits + u.genBits + u.epochBits) <= u.maxFixnumPosBits) and
            (u.epochBits >= 44) and
            (u.genBits >= 12) and
            u.dirtyCheckedInSameCas and
            u.cloneBeforePromote and
            u.delimitedFastAbort and
            ((not u.reclaimsNow) or
             ((u.cpuSafeEpoch > u.retireEpoch) and
              (u.gpuFenceEpoch > u.retireEpoch) and
              ((not u.hasLiveParkedCont) or (u.minParkedEpoch > u.retireEpoch))));
    }
}
