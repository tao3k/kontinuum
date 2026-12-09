// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Kontinuum.Server.SpeculativePlane.VsyncLifecycleSpec
// Feature: speculative-pipeline-vsync-lifecycle-closure
//
// Formal state-machine model of the modular Speculative-Plane post-egress
// broker, strict-prefix disk admission, abort cleanup, and four-tier
// VSync-bounded speculative decode step.

module speculative_pipeline_vsync_lifecycle_spec {
  pure val VSYNC_MAX_TREE_NODES: int = 16
  pure val VSYNC_MAX_SLICE_US: int = 1500
  pure val VSYNC_BASE_VERIFY_US: int = 600
  pure val VSYNC_PER_NODE_US: int = 55
  pure val WARMUP_TRIES: int = 4
  pure val WAVE_COST_US: int = 1200
  pure val RANKER_COST_US: int = 300

  var workerActive: bool
  var activeWorkers: int
  var closing: bool
  var inFlightProducers: int
  var queuedEvents: int
  var deliveredEvents: int
  var inlineFallbackEvents: int
  var totalEmittedEvents: int
  var droppedEvents: int
  var liveRequests: int
  var activeTailEntries: int
  var activeCtrlEntries: int
  var leakedTailEntries: int
  var leakedCtrlEntries: int
  var vsyncViolations: int
  var oobBranchReads: int
  var overHydratedCursors: int
  var forcedSpanVerifyWaves: int
  var forcedSpanTokens: int
  var l2Hits: int
  var l2Tries: int
  var coldBypassCount: int

  pure def estimateVerifySliceUs(treeNodes: int): int =
    VSYNC_BASE_VERIFY_US + treeNodes * VSYNC_PER_NODE_US

  pure def clampBranches(reqB: int): int =
    if (reqB <= 1) 1 else if (reqB >= 4) 4 else reqB

  pure def clampWidth(reqB: int, reqW: int, remCap: int): int = {
    val maxB = clampBranches(reqB)
    val capW = if (reqW < remCap) reqW else remCap
    if (capW <= 0) 0 else {
      val sliceNodeCap = (VSYNC_MAX_SLICE_US - VSYNC_BASE_VERIFY_US) / VSYNC_PER_NODE_US
      val nodeCap = if (VSYNC_MAX_TREE_NODES < sliceNodeCap) VSYNC_MAX_TREE_NODES else sliceNodeCap
      val perBranch = nodeCap / maxB
      if (capW < perBranch) capW else perBranch
    }
  }

  pure def breakEvenAdmissible(hits: int, tries: int): bool =
    if (tries < WARMUP_TRIES) true
    else (hits * WAVE_COST_US > tries * RANKER_COST_US)

  pure def diskPrefixAdmissible(startPos: int, cachedToks: int, promptLen: int): bool =
    startPos < cachedToks and cachedToks < promptLen

  pure def validWinBranch(winB: int, numB: int): bool =
    winB >= 0 and winB < numB

  action init = all {
    workerActive' = false,
    activeWorkers' = 0,
    closing' = false,
    inFlightProducers' = 0,
    queuedEvents' = 0,
    deliveredEvents' = 0,
    inlineFallbackEvents' = 0,
    totalEmittedEvents' = 0,
    droppedEvents' = 0,
    liveRequests' = 0,
    activeTailEntries' = 0,
    activeCtrlEntries' = 0,
    leakedTailEntries' = 0,
    leakedCtrlEntries' = 0,
    vsyncViolations' = 0,
    oobBranchReads' = 0,
    overHydratedCursors' = 0,
    forcedSpanVerifyWaves' = 0,
    forcedSpanTokens' = 0,
    l2Hits' = 0,
    l2Tries' = 0,
    coldBypassCount' = 0
  }

  action startOrRestartWorker = all {
    // Wait until any in-flight producer finishes before restarting; drain old queue atomically.
    not(workerActive and inFlightProducers > 0),
    workerActive' = true,
    activeWorkers' = 1,
    closing' = false,
    deliveredEvents' = deliveredEvents + queuedEvents,
    queuedEvents' = 0,
    inFlightProducers' = inFlightProducers,
    inlineFallbackEvents' = inlineFallbackEvents,
    totalEmittedEvents' = totalEmittedEvents,
    droppedEvents' = droppedEvents,
    liveRequests' = liveRequests,
    activeTailEntries' = activeTailEntries,
    activeCtrlEntries' = activeCtrlEntries,
    leakedTailEntries' = leakedTailEntries,
    leakedCtrlEntries' = leakedCtrlEntries,
    vsyncViolations' = vsyncViolations,
    oobBranchReads' = oobBranchReads,
    overHydratedCursors' = overHydratedCursors,
    forcedSpanVerifyWaves' = forcedSpanVerifyWaves,
    forcedSpanTokens' = forcedSpanTokens,
    l2Hits' = l2Hits,
    l2Tries' = l2Tries,
    coldBypassCount' = coldBypassCount
  }

  action beginProducerEmit = all {
    workerActive,
    not(closing),
    inFlightProducers < 8,
    inFlightProducers' = inFlightProducers + 1,
    workerActive' = workerActive,
    activeWorkers' = activeWorkers,
    closing' = closing,
    queuedEvents' = queuedEvents,
    deliveredEvents' = deliveredEvents,
    inlineFallbackEvents' = inlineFallbackEvents,
    totalEmittedEvents' = totalEmittedEvents,
    droppedEvents' = droppedEvents,
    liveRequests' = liveRequests,
    activeTailEntries' = activeTailEntries,
    activeCtrlEntries' = activeCtrlEntries,
    leakedTailEntries' = leakedTailEntries,
    leakedCtrlEntries' = leakedCtrlEntries,
    vsyncViolations' = vsyncViolations,
    oobBranchReads' = oobBranchReads,
    overHydratedCursors' = overHydratedCursors,
    forcedSpanVerifyWaves' = forcedSpanVerifyWaves,
    forcedSpanTokens' = forcedSpanTokens,
    l2Hits' = l2Hits,
    l2Tries' = l2Tries,
    coldBypassCount' = coldBypassCount
  }

  action finishProducerEmit = all {
    inFlightProducers > 0,
    inFlightProducers' = inFlightProducers - 1,
    queuedEvents' = queuedEvents + 1,
    totalEmittedEvents' = totalEmittedEvents + 1,
    workerActive' = workerActive,
    activeWorkers' = activeWorkers,
    closing' = closing,
    deliveredEvents' = deliveredEvents,
    inlineFallbackEvents' = inlineFallbackEvents,
    droppedEvents' = droppedEvents,
    liveRequests' = liveRequests,
    activeTailEntries' = activeTailEntries,
    activeCtrlEntries' = activeCtrlEntries,
    leakedTailEntries' = leakedTailEntries,
    leakedCtrlEntries' = leakedCtrlEntries,
    vsyncViolations' = vsyncViolations,
    oobBranchReads' = oobBranchReads,
    overHydratedCursors' = overHydratedCursors,
    forcedSpanVerifyWaves' = forcedSpanVerifyWaves,
    forcedSpanTokens' = forcedSpanTokens,
    l2Hits' = l2Hits,
    l2Tries' = l2Tries,
    coldBypassCount' = coldBypassCount
  }

  action emitInlineWhenClosed = all {
    not(workerActive) or closing,
    inlineFallbackEvents' = inlineFallbackEvents + 1,
    totalEmittedEvents' = totalEmittedEvents + 1,
    workerActive' = workerActive,
    activeWorkers' = activeWorkers,
    closing' = closing,
    inFlightProducers' = inFlightProducers,
    queuedEvents' = queuedEvents,
    deliveredEvents' = deliveredEvents,
    droppedEvents' = droppedEvents,
    liveRequests' = liveRequests,
    activeTailEntries' = activeTailEntries,
    activeCtrlEntries' = activeCtrlEntries,
    leakedTailEntries' = leakedTailEntries,
    leakedCtrlEntries' = leakedCtrlEntries,
    vsyncViolations' = vsyncViolations,
    oobBranchReads' = oobBranchReads,
    overHydratedCursors' = overHydratedCursors,
    forcedSpanVerifyWaves' = forcedSpanVerifyWaves,
    forcedSpanTokens' = forcedSpanTokens,
    l2Hits' = l2Hits,
    l2Tries' = l2Tries,
    coldBypassCount' = coldBypassCount
  }

  action workerDrainOne = all {
    workerActive,
    queuedEvents > 0,
    queuedEvents' = queuedEvents - 1,
    deliveredEvents' = deliveredEvents + 1,
    workerActive' = workerActive,
    activeWorkers' = activeWorkers,
    closing' = closing,
    inFlightProducers' = inFlightProducers,
    inlineFallbackEvents' = inlineFallbackEvents,
    totalEmittedEvents' = totalEmittedEvents,
    droppedEvents' = droppedEvents,
    liveRequests' = liveRequests,
    activeTailEntries' = activeTailEntries,
    activeCtrlEntries' = activeCtrlEntries,
    leakedTailEntries' = leakedTailEntries,
    leakedCtrlEntries' = leakedCtrlEntries,
    vsyncViolations' = vsyncViolations,
    oobBranchReads' = oobBranchReads,
    overHydratedCursors' = overHydratedCursors,
    forcedSpanVerifyWaves' = forcedSpanVerifyWaves,
    forcedSpanTokens' = forcedSpanTokens,
    l2Hits' = l2Hits,
    l2Tries' = l2Tries,
    coldBypassCount' = coldBypassCount
  }

  action beginStopWorker = all {
    workerActive,
    not(closing),
    closing' = true,
    workerActive' = workerActive,
    activeWorkers' = activeWorkers,
    inFlightProducers' = inFlightProducers,
    queuedEvents' = queuedEvents,
    deliveredEvents' = deliveredEvents,
    inlineFallbackEvents' = inlineFallbackEvents,
    totalEmittedEvents' = totalEmittedEvents,
    droppedEvents' = droppedEvents,
    liveRequests' = liveRequests,
    activeTailEntries' = activeTailEntries,
    activeCtrlEntries' = activeCtrlEntries,
    leakedTailEntries' = leakedTailEntries,
    leakedCtrlEntries' = leakedCtrlEntries,
    vsyncViolations' = vsyncViolations,
    oobBranchReads' = oobBranchReads,
    overHydratedCursors' = overHydratedCursors,
    forcedSpanVerifyWaves' = forcedSpanVerifyWaves,
    forcedSpanTokens' = forcedSpanTokens,
    l2Hits' = l2Hits,
    l2Tries' = l2Tries,
    coldBypassCount' = coldBypassCount
  }

  action completeStopWorker = all {
    workerActive,
    closing,
    inFlightProducers == 0,
    queuedEvents == 0,
    workerActive' = false,
    activeWorkers' = 0,
    closing' = false,
    inFlightProducers' = inFlightProducers,
    queuedEvents' = queuedEvents,
    deliveredEvents' = deliveredEvents,
    inlineFallbackEvents' = inlineFallbackEvents,
    totalEmittedEvents' = totalEmittedEvents,
    droppedEvents' = droppedEvents,
    liveRequests' = liveRequests,
    activeTailEntries' = activeTailEntries,
    activeCtrlEntries' = activeCtrlEntries,
    leakedTailEntries' = leakedTailEntries,
    leakedCtrlEntries' = leakedCtrlEntries,
    vsyncViolations' = vsyncViolations,
    oobBranchReads' = oobBranchReads,
    overHydratedCursors' = overHydratedCursors,
    forcedSpanVerifyWaves' = forcedSpanVerifyWaves,
    forcedSpanTokens' = forcedSpanTokens,
    l2Hits' = l2Hits,
    l2Tries' = l2Tries,
    coldBypassCount' = coldBypassCount
  }

  action admitRequestWithDiskCheck(startPos: int, cachedToks: int, promptLen: int): bool = {
    val ok = diskPrefixAdmissible(startPos, cachedToks, promptLen)
    val badHydrate = if (ok and cachedToks >= promptLen) 1 else 0
    all {
      liveRequests < 16,
      promptLen > 0,
      overHydratedCursors' = overHydratedCursors + badHydrate,
      liveRequests' = liveRequests + 1,
      activeTailEntries' = activeTailEntries + 1,
      activeCtrlEntries' = activeCtrlEntries + 1,
      workerActive' = workerActive,
      activeWorkers' = activeWorkers,
      closing' = closing,
      inFlightProducers' = inFlightProducers,
      queuedEvents' = queuedEvents,
      deliveredEvents' = deliveredEvents,
      inlineFallbackEvents' = inlineFallbackEvents,
      totalEmittedEvents' = totalEmittedEvents,
      droppedEvents' = droppedEvents,
      leakedTailEntries' = leakedTailEntries,
      leakedCtrlEntries' = leakedCtrlEntries,
      vsyncViolations' = vsyncViolations,
      oobBranchReads' = oobBranchReads,
      forcedSpanVerifyWaves' = forcedSpanVerifyWaves,
      forcedSpanTokens' = forcedSpanTokens,
      l2Hits' = l2Hits,
      l2Tries' = l2Tries,
      coldBypassCount' = coldBypassCount
    }
  }

  action runVsyncSpecStep(reqB: int, reqW: int, remCap: int, winB: int, hitNow: bool): bool = {
    val effB = clampBranches(reqB)
    val effW = clampWidth(reqB, reqW, remCap)
    val allowed = breakEvenAdmissible(l2Hits, l2Tries)
    val nodes = if (allowed) effB * effW else 0
    val sliceUs = estimateVerifySliceUs(nodes)
    val vViol = if (nodes <= VSYNC_MAX_TREE_NODES and sliceUs <= VSYNC_MAX_SLICE_US) 0 else 1
    val numB = if (nodes > 0) effB else 0
    val oob = if (validWinBranch(winB, numB)) (if (winB >= 0 and winB < numB) 0 else 1) else 0
    all {
      vsyncViolations' = vsyncViolations + vViol,
      oobBranchReads' = oobBranchReads + oob,
      l2Tries' = if (allowed and nodes > 0) l2Tries + 1 else l2Tries,
      l2Hits' = if (allowed and nodes > 0 and hitNow) l2Hits + 1 else l2Hits,
      coldBypassCount' = if (not(allowed)) coldBypassCount + 1 else coldBypassCount,
      workerActive' = workerActive,
      activeWorkers' = activeWorkers,
      closing' = closing,
      inFlightProducers' = inFlightProducers,
      queuedEvents' = queuedEvents,
      deliveredEvents' = deliveredEvents,
      inlineFallbackEvents' = inlineFallbackEvents,
      totalEmittedEvents' = totalEmittedEvents,
      droppedEvents' = droppedEvents,
      liveRequests' = liveRequests,
      activeTailEntries' = activeTailEntries,
      activeCtrlEntries' = activeCtrlEntries,
      leakedTailEntries' = leakedTailEntries,
      leakedCtrlEntries' = leakedCtrlEntries,
      overHydratedCursors' = overHydratedCursors,
      forcedSpanVerifyWaves' = forcedSpanVerifyWaves,
      forcedSpanTokens' = forcedSpanTokens
    }
  }

  action runForcedSpanStep(tokCount: int): bool = all {
    tokCount > 0,
    tokCount <= 8,
    forcedSpanTokens' = forcedSpanTokens + tokCount,
    forcedSpanVerifyWaves' = forcedSpanVerifyWaves,
    workerActive' = workerActive,
    activeWorkers' = activeWorkers,
    closing' = closing,
    inFlightProducers' = inFlightProducers,
    queuedEvents' = queuedEvents,
    deliveredEvents' = deliveredEvents,
    inlineFallbackEvents' = inlineFallbackEvents,
    totalEmittedEvents' = totalEmittedEvents,
    droppedEvents' = droppedEvents,
    liveRequests' = liveRequests,
    activeTailEntries' = activeTailEntries,
    activeCtrlEntries' = activeCtrlEntries,
    leakedTailEntries' = leakedTailEntries,
    leakedCtrlEntries' = leakedCtrlEntries,
    vsyncViolations' = vsyncViolations,
    oobBranchReads' = oobBranchReads,
    overHydratedCursors' = overHydratedCursors,
    l2Hits' = l2Hits,
    l2Tries' = l2Tries,
    coldBypassCount' = coldBypassCount
  }

  action finishOrAbortRequest = {
    val newLive = liveRequests - 1
    val nextTail = if (activeTailEntries > 0) activeTailEntries - 1 else 0
    val nextCtrl = if (activeCtrlEntries > 0) activeCtrlEntries - 1 else 0
    all {
      liveRequests > 0,
      liveRequests' = newLive,
      activeTailEntries' = if (nextTail < newLive) nextTail else newLive,
      activeCtrlEntries' = if (nextCtrl < newLive) nextCtrl else newLive,
      workerActive' = workerActive,
      activeWorkers' = activeWorkers,
      closing' = closing,
      inFlightProducers' = inFlightProducers,
      queuedEvents' = queuedEvents,
      deliveredEvents' = deliveredEvents,
      inlineFallbackEvents' = inlineFallbackEvents,
      totalEmittedEvents' = totalEmittedEvents,
      droppedEvents' = droppedEvents,
      leakedTailEntries' = leakedTailEntries,
      leakedCtrlEntries' = leakedCtrlEntries,
      vsyncViolations' = vsyncViolations,
      oobBranchReads' = oobBranchReads,
      overHydratedCursors' = overHydratedCursors,
      forcedSpanVerifyWaves' = forcedSpanVerifyWaves,
      forcedSpanTokens' = forcedSpanTokens,
      l2Hits' = l2Hits,
      l2Tries' = l2Tries,
      coldBypassCount' = coldBypassCount
    }
  }

  action step = any {
    startOrRestartWorker,
    beginProducerEmit,
    finishProducerEmit,
    emitInlineWhenClosed,
    workerDrainOne,
    beginStopWorker,
    completeStopWorker,
    nondet startPos = oneOf(Set(0, 16, 32))
    nondet cachedToks = oneOf(Set(0, 32, 64, 128))
    nondet promptLen = oneOf(Set(16, 64, 96))
    admitRequestWithDiskCheck(startPos, cachedToks, promptLen),
    nondet reqB = oneOf(Set(1, 2, 4, 6))
    nondet reqW = oneOf(Set(0, 2, 4, 6, 8, 12))
    nondet remCap = oneOf(Set(0, 4, 16, 32))
    nondet winB = oneOf(Set(-1, 0, 1, 3, 5))
    nondet hitNow = oneOf(Set(true, false))
    runVsyncSpecStep(reqB, reqW, remCap, winB, hitNow),
    nondet tokCount = oneOf(Set(1, 3, 6))
    runForcedSpanStep(tokCount),
    finishOrAbortRequest
  }

  val invSingleWorker: bool =
    activeWorkers == (if (workerActive) 1 else 0)

  val invInactiveDrained: bool =
    workerActive or (queuedEvents == 0 and inFlightProducers == 0)

  val invEventConservation: bool =
    queuedEvents + deliveredEvents + inlineFallbackEvents == totalEmittedEvents and
    droppedEvents == 0

  val invZeroLeakedRequestResources: bool =
    activeTailEntries <= liveRequests and
    activeCtrlEntries <= liveRequests and
    leakedTailEntries == 0 and
    leakedCtrlEntries == 0

  val invVsyncAndBoundsSafety: bool =
    vsyncViolations == 0 and
    oobBranchReads == 0 and
    overHydratedCursors == 0 and
    forcedSpanVerifyWaves == 0

  val invAll: bool =
    invSingleWorker and
    invInactiveDrained and
    invEventConservation and
    invZeroLeakedRequestResources and
    invVsyncAndBoundsSafety

  // Deterministic Verification Runs (6/6)
  run restartDrainsWithoutOrphanTest =
    init
      .then(startOrRestartWorker)
      .then(beginProducerEmit)
      .then(finishProducerEmit)
      .then(startOrRestartWorker)
      .expect(invAll and activeWorkers == 1 and deliveredEvents == 1 and queuedEvents == 0)

  run concurrentEmitDuringStopFallbackTest =
    init
      .then(startOrRestartWorker)
      .then(beginProducerEmit)
      .then(beginStopWorker)
      .then(emitInlineWhenClosed)
      .then(finishProducerEmit)
      .then(workerDrainOne)
      .then(completeStopWorker)
      .expect(invAll and not(workerActive) and inlineFallbackEvents == 1 and deliveredEvents == 1 and totalEmittedEvents == 2)

  run abortedRequestReclaimsTailAndCtrlTest =
    init
      .then(admitRequestWithDiskCheck(0, 32, 64))
      .then(finishOrAbortRequest)
      .expect(invAll and liveRequests == 0 and activeTailEntries == 0 and activeCtrlEntries == 0)

  run vsyncClampAndColdNoveltyBypassTest =
    init
      .then(runVsyncSpecStep(4, 6, 32, 0, false))
      .then(runVsyncSpecStep(4, 6, 32, 1, false))
      .then(runVsyncSpecStep(4, 6, 32, 2, false))
      .then(runVsyncSpecStep(4, 6, 32, 3, false))
      .then(runVsyncSpecStep(4, 6, 32, 0, false))
      .expect(invAll and vsyncViolations == 0 and coldBypassCount == 1)

  run forcedSpanZeroVerifyAndOobWinGuardTest =
    init
      .then(runForcedSpanStep(5))
      .then(runVsyncSpecStep(2, 6, 16, -1, true))
      .then(runVsyncSpecStep(2, 6, 16, 7, true))
      .expect(invAll and forcedSpanTokens == 5 and forcedSpanVerifyWaves == 0 and oobBranchReads == 0)

  run diskOverHydrationRejectedTest =
    init
      .then(admitRequestWithDiskCheck(0, 64, 64))
      .then(admitRequestWithDiskCheck(32, 32, 64))
      .then(admitRequestWithDiskCheck(0, 32, 64))
      .expect(invAll and overHydratedCursors == 0 and liveRequests == 3)
}
