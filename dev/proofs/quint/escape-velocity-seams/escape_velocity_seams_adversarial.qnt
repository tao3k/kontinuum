// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial transition-mutant suite for C9 cross-layer seams.
// Every mutant modifies an actual transition guard/update (Red-Line B) where
// local layer rules look plausible, yet cross-layer composition fails.

module escape_velocity_seams_adversarial {
  import escape_velocity_seams.* from "./escape_velocity_seams"

  // Mutant M1 (C4 x C2): dispatcher omits `mode == MODE_AUDIT => kernRed == RED_LEFT_FOLD`.
  action buggyDispatchNoModeCoupling(b: int, mode: int, chunkLen: int, kernRed: int): bool = all {
    b.in(BRANCHES),
    chunkLen >= 1,
    chunkLen <= MAX_CHUNK,
    bPos.get(b) + chunkLen <= MAX_POS,
    pleQueueDepth + chunkLen * COLD_PER_TOK <= PREFETCH_Q_CAP,
    val nextP = bPos.get(b) + chunkLen
    all {
      reqMode' = mode,
      lastKernelRed' = kernRed,
      lastKernelAuditViol' = (lastKernelAuditViol or (mode == MODE_AUDIT and kernRed != RED_LEFT_FOLD)),
      pleQueueDepth' = pleQueueDepth + chunkLen * COLD_PER_TOK,
      pleOverflow' = pleOverflow,
      bPos' = bPos.set(b, nextP),
      bQsaFullBlocks' = bQsaFullBlocks.set(b, fullBlocksForPos(nextP)),
      bTailToks' = bTailToks.set(b, nextP % 4),
      bSseFlushed' = bSseFlushed,
      bToolFloor' = bToolFloor,
      bFrameIsTop' = bFrameIsTop,
      bReadFacts' = bReadFacts,
      bHiddenFact' = bHiddenFact,
      bDepPos' = bDepPos,
      bNeedsRewind' = bNeedsRewind,
      bUnresolved' = bUnresolved,
      bThinkClosedNeg' = bThinkClosedNeg,
      keepPoolVars,
      keepFactVars,
      keepFlags,
    }
  }

  // Mutant M2 (C2 x C1): launches unchunked forced-decode wave L > MAX_CHUNK.
  action buggyDispatchUnchunked(b: int, spanLen: int): bool = all {
    b.in(BRANCHES),
    spanLen >= 1,
    bPos.get(b) + spanLen <= MAX_POS,
    val nextP = bPos.get(b) + spanLen
    val nextQ = pleQueueDepth + spanLen * COLD_PER_TOK
    all {
      reqMode' = MODE_AUDIT,
      lastKernelRed' = RED_LEFT_FOLD,
      lastKernelAuditViol' = lastKernelAuditViol,
      pleQueueDepth' = nextQ,
      pleOverflow' = (pleOverflow or (nextQ > PREFETCH_Q_CAP)),
      bPos' = bPos.set(b, nextP),
      bQsaFullBlocks' = bQsaFullBlocks.set(b, fullBlocksForPos(nextP)),
      bTailToks' = bTailToks.set(b, nextP % 4),
      bSseFlushed' = bSseFlushed,
      bToolFloor' = bToolFloor,
      bFrameIsTop' = bFrameIsTop,
      bReadFacts' = bReadFacts,
      bHiddenFact' = bHiddenFact,
      bDepPos' = bDepPos,
      bNeedsRewind' = bNeedsRewind,
      bUnresolved' = bUnresolved,
      bThinkClosedNeg' = bThinkClosedNeg,
      keepPoolVars,
      keepFactVars,
      keepFlags,
    }
  }

  // Mutant M3 (C1 x C6): single-wave pool sizing (cap = 3 < 6) while wave 1 awaits GPU fence.
  action buggyRotateUnderprovisionedPool(smallCap: int): bool = all {
    retiringSlots == 0,
    val fits = activeSlots + WAVE_SLOTS <= smallCap
    all {
      epoch' = epoch + 1,
      retiringSlots' = activeSlots,
      retireEpoch' = epoch,
      gpuInFlight' = activeSlots > 0,
      activeSlots' = if (fits) WAVE_SLOTS else activeSlots,
      poolDeadlock' = (poolDeadlock or not(fits)),
      cpuSafeEpoch' = cpuSafeEpoch,
      gpuFenceEpoch' = gpuFenceEpoch,
      uafDetected' = uafDetected,
      keepDispatchVars,
      keepBranchVars,
      keepFactVars,
      keepFlags,
    }
  }

  // Mutant M4 (C5 x C8): rewind checks ONLY `pMin >= bSseFlushed[b]`, ignoring `bToolFloor[b]`.
  action buggyRewindSseOnly(b: int): bool = all {
    b.in(BRANCHES),
    bNeedsRewind.get(b),
    val pMin = bDepPos.get(b)
    all {
      pMin >= bSseFlushed.get(b),
      bPos' = bPos.set(b, pMin),
      bQsaFullBlocks' = bQsaFullBlocks.set(b, fullBlocksForPos(pMin)),
      bTailToks' = bTailToks.set(b, pMin % 4),
      bNeedsRewind' = bNeedsRewind.set(b, false),
      dupSideEffect' = (dupSideEffect or (pMin < bToolFloor.get(b))),
      qsaStaleLeak' = qsaStaleLeak,
      negCloseFlipped' = negCloseFlipped,
      missedOpaqueDirty' = missedOpaqueDirty,
      bSseFlushed' = bSseFlushed,
      bToolFloor' = bToolFloor,
      bFrameIsTop' = bFrameIsTop,
      bReadFacts' = bReadFacts,
      bHiddenFact' = bHiddenFact,
      bDepPos' = bDepPos.set(b, -1),
      bUnresolved' = bUnresolved,
      bThinkClosedNeg' = bThinkClosedNeg,
      keepPoolVars,
      keepDispatchVars,
      keepFactVars,
    }
  }

  // Mutant M5 (C7 x C5): negation close checks tracked `bReadFacts`, omitting `not(bFrameIsTop)`.
  action buggyCloseThinkIgnoringTop(b: int): bool = all {
    b.in(BRANCHES),
    bReadFacts.get(b).subseteq(closedFacts),
    bThinkClosedNeg' = bThinkClosedNeg.set(b, true),
    bPos' = bPos,
    bSseFlushed' = bSseFlushed,
    bToolFloor' = bToolFloor,
    bQsaFullBlocks' = bQsaFullBlocks,
    bTailToks' = bTailToks,
    bFrameIsTop' = bFrameIsTop,
    bReadFacts' = bReadFacts,
    bHiddenFact' = bHiddenFact,
    bDepPos' = bDepPos,
    bNeedsRewind' = bNeedsRewind,
    bUnresolved' = bUnresolved,
    keepPoolVars,
    keepDispatchVars,
    keepFactVars,
    keepFlags,
  }

  // Mutant M6 (C3 x C8): off-by-one `blk <= pMin / 4` retains straddling compressed QSA block!
  action buggyRewindKeepStraddlingQsa(b: int): bool = all {
    b.in(BRANCHES),
    bNeedsRewind.get(b),
    val pMin = bDepPos.get(b)
    val floor = maxInt(bSseFlushed.get(b), bToolFloor.get(b))
    val kept = bQsaFullBlocks.get(b).filter(blk => blk <= pMin / 4)
    all {
      pMin >= floor,
      bPos' = bPos.set(b, pMin),
      bQsaFullBlocks' = bQsaFullBlocks.set(b, kept),
      bTailToks' = bTailToks.set(b, pMin % 4),
      bNeedsRewind' = bNeedsRewind.set(b, false),
      qsaStaleLeak' = (qsaStaleLeak or kept.exists(blk => 4 * blk + 3 >= pMin)),
      dupSideEffect' = dupSideEffect,
      negCloseFlipped' = negCloseFlipped,
      missedOpaqueDirty' = missedOpaqueDirty,
      bSseFlushed' = bSseFlushed,
      bToolFloor' = bToolFloor,
      bFrameIsTop' = bFrameIsTop,
      bReadFacts' = bReadFacts,
      bHiddenFact' = bHiddenFact,
      bDepPos' = bDepPos.set(b, -1),
      bUnresolved' = bUnresolved,
      bThinkClosedNeg' = bThinkClosedNeg,
      keepPoolVars,
      keepDispatchVars,
      keepFactVars,
    }
  }

  // Mutant M7 (C7 ROI): runs DRed unconditionally without adaptive batch fallback.
  action buggyRetractNoBatchFallback(f: int, affectedEdges: int): bool = all {
    f.in(FACTS),
    not(f.in(closedFacts)),
    not(f.in(retractedFacts)),
    affectedEdges >= 1,
    retractedFacts' = retractedFacts.union(Set(f)),
    closedFacts' = closedFacts,
    lastMantWork' = 2 * affectedEdges,
    lastMantUsedBatch' = false,
    keepPoolVars,
    keepDispatchVars,
    keepBranchVars,
    keepFlags,
  }

  // --- Adversarial Tests (All 7 Mutants Must Break invAll) ---

  run m1AuditDispatchesSplitKTest = {
    init
      .then(buggyDispatchNoModeCoupling(0, MODE_AUDIT, 4, RED_SPLIT_K))
      .expect(not(invAll) and not(invNoC4C2ModeDivergence))
  }

  run m2UnchunkedForcedSpanPleOverflowTest = {
    init
      .then(buggyDispatchUnchunked(0, 6))   // 6 * 4 = 24 > PREFETCH_Q_CAP = 16
      .expect(not(invAll) and not(invNoC2C1PleOverflow))
  }

  run m3UnderprovisionedPoolDeadlockTest = {
    init
      .then(rotateGpuWave)
      .then(buggyRotateUnderprovisionedPool(3)) // smallCap = 3 < (1+1)*3 = 6
      .expect(not(invAll) and not(invC1C6PoolAndQsbr))
  }

  run m4RewindPastBufferedThinkToolTest = {
    init
      .then(dispatchJumpForward(0, MODE_AUDIT, 4, RED_LEFT_FOLD))
      .then(recordTrackedDep(0, 1, 1))      // pMin = 1
      .then(commitExternalTool(0, 3))       // buffered inside <think>; sseFlushed is STILL 0!
      .then(retractFact(1, 2))
      .then(buggyRewindSseOnly(0))          // 1 >= sse(0) passes locally, crosses toolFloor(4)!
      .expect(not(invAll) and not(invC5C8UnifiedBarrier))
  }

  run m5OpaqueTopFrameFalseNegCloseTest = {
    init
      .then(dispatchJumpForward(0, MODE_AUDIT, 4, RED_LEFT_FOLD))
      .then(recordTrackedDep(0, 0, 1))
      .then(enterOpaqueIndirectCall(0, 2, 2)) // hidden indirect read on fact 2
      .then(closeFactFrontier(0))             // closes ONLY tracked fact 0
      .then(buggyCloseThinkIgnoringTop(0))    // falsely closes negation </think>
      .then(retractFact(2, 1))                // delayed retract of hidden fact 2 flips result!
      .expect(not(invAll) and not(invC7C5OpaqueAndNegSound))
  }

  run m6QsaStraddlingBlockLeakOnRewindTest = {
    init
      .then(dispatchJumpForward(0, MODE_AUDIT, 4, RED_LEFT_FOLD))
      .then(drainPleQueue)
      .then(dispatchJumpForward(0, MODE_AUDIT, 4, RED_LEFT_FOLD)) // pos=8, blocks={0,1}
      .then(recordTrackedDep(0, 1, 5))                            // pMin = 5 (mid block 1!)
      .then(retractFact(1, 2))
      .then(buggyRewindKeepStraddlingQsa(0))                      // keeps block 1 [4..7]!
      .expect(not(invAll) and not(invC3C8QsaBlocksCausal))
  }

  run m7NoDredBatchFallbackHighChurnTest = {
    init
      .then(buggyRetractNoBatchFallback(0, 7)) // 2 * 7 = 14 > GRAPH_EDGES = 10
      .expect(not(invAll) and not(invAdaptiveDredBounded))
  }

  // --- Positive End-to-End Multi-Layer Seam Witness ---
  run validFullStackSeamLifecycleTest = {
    init
      // Branch 0: chunked B=4 + B=4 = 8 (blocks {0,1}, fits PLE queue cap 16)
      .then(dispatchJumpForward(0, MODE_AUDIT, 4, RED_LEFT_FOLD))
      .then(drainPleQueue)
      .then(dispatchJumpForward(0, MODE_AUDIT, 4, RED_LEFT_FOLD))
      .then(drainPleQueue)
      .then(recordTrackedDep(0, 1, 5))        // pMin = 5 inside compressed block 1
      // Branch 1: buffered <think> tool commit at pos 3 (sseFlushed remains 0)
      .then(dispatchJumpForward(1, MODE_AUDIT, 4, RED_LEFT_FOLD))
      .then(drainPleQueue)
      .then(recordTrackedDep(1, 1, 1))        // pMin = 1 < toolFloor = 4 -> UNRESOLVED
      .then(commitExternalTool(1, 3))
      // Branch 2: independent immune sibling reading closed fact 0
      .then(dispatchJumpForward(2, MODE_FAST, 4, RED_SPLIT_K))
      .then(recordTrackedDep(2, 0, 2))
      .then(closeFactFrontier(0))
      .then(closeThinkNegation(2))
      // Dual-epoch QSBR wave rotation with 2x headroom (active=3 + retiring=3 <= 6)
      .then(rotateGpuWave)
      .then(rotateGpuWave)
      .then(advanceCpuSafepoint)
      .then(signalGpuFence)
      .then(reclaimRetiredSlots)
      // High-churn retract of fact 1 (affected=7 -> adaptive batch fallback, work=10)
      .then(retractFact(1, 7))
      .then(executeSurgicalRewind(0))         // 8 -> 5, drops block 1, keeps {0} + tail 1!
      .then(executeSurgicalRewind(1))         // 1 < toolFloor 4 -> escalates UNRESOLVED!
      .expect(
        invAll and
        bPos.get(0) == 5 and
        bQsaFullBlocks.get(0) == Set(0) and
        bTailToks.get(0) == 1 and
        bUnresolved.get(1) and
        bPos.get(1) == 4 and
        bPos.get(2) == 4 and
        bThinkClosedNeg.get(2) and
        lastMantUsedBatch and
        lastMantWork == GRAPH_EDGES and
        retiringSlots == 0
      )
  }
}
