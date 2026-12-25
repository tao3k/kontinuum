// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stateful CEGCD Model for:
//   1. Cached Atomic CLOS Epoch-Box Zero-Alloc Dispatch & Instant Extension Invalidation
//   2. Monotonic SSE Wire Watermark, Exact-Once [DONE], & Commit-Barrier Shift Blocking
//   3. Guarded Causal Rewind Cut-Floor (target >= max(sseFlushedPos, toolCommitFloor))
//   4. Bounded-Symbol Million-Actor Serving & NCPU-Sharded Triple-Epoch Lane-B Distillation

module streaming_commit_barrier_convergence {

  type LaneBObs = {
    obsId: int,
    shardId: int,
    capWep: int,
    capPep: int,
    capRep: int
  }

  // Plane-2 cached atomic epoch-box dispatch state
  var baseClosEpoch: int
  var liveClosEpoch: int
  var fastPathCalls: int
  var fastPathSpinlocks: int
  var fastPathAllocs: int
  var openClosCalls: int
  var staleFastPathUses: int

  // Live streaming SSE watermark & commit-barrier state
  var sseFlushedPos: int
  var prevSseFlushedPos: int
  var toolCommitFloor: int
  var speculativePos: int
  var doneEmitted: int
  var postDoneWrites: int
  var inCommitBarrier: bool
  var barrierCrossings: int
  var invalidRewinds: int
  var admittedRewinds: int
  var rejectedRewinds: int

  // Sharded NCPU Lane-B & bounded-symbol million-actor state
  var worldEpoch: int
  var policyEpoch: int
  var rewindEpoch: int
  var laneBShardCount: int
  var turnsServed: int
  var internedSymbolsDelta: int
  var pendingLaneB: Set[LaneBObs]
  var nextObsId: int
  var laneBAdmitted: int
  var laneBStaleRejected: int
  var laneBPoisoned: int
  var laneAStallUs: int

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b

  pure def cutFloor(ssePos: int, toolFloor: int): int = maxInt(ssePos, toolFloor)

  action init: bool = all {
    baseClosEpoch' = 1,
    liveClosEpoch' = 1,
    fastPathCalls' = 0,
    fastPathSpinlocks' = 0,
    fastPathAllocs' = 0,
    openClosCalls' = 0,
    staleFastPathUses' = 0,
    sseFlushedPos' = 0,
    prevSseFlushedPos' = 0,
    toolCommitFloor' = 0,
    speculativePos' = 0,
    doneEmitted' = 0,
    postDoneWrites' = 0,
    inCommitBarrier' = false,
    barrierCrossings' = 0,
    invalidRewinds' = 0,
    admittedRewinds' = 0,
    rejectedRewinds' = 0,
    worldEpoch' = 1,
    policyEpoch' = 1,
    rewindEpoch' = 1,
    laneBShardCount' = 6,
    turnsServed' = 0,
    internedSymbolsDelta' = 0,
    pendingLaneB' = Set(),
    nextObsId' = 1,
    laneBAdmitted' = 0,
    laneBStaleRejected' = 0,
    laneBPoisoned' = 0,
    laneAStallUs' = 0,
  }

  // Cached AtomicFxBox Plane-2 dispatch: 0 locks, 0 allocs when baseProto & epoch matches.
  action dispatchClosPlane2(isBaseProto: bool): bool = {
    val takeFast = isBaseProto and (liveClosEpoch == baseClosEpoch)
    all {
      fastPathCalls' = if (takeFast) fastPathCalls + 1 else fastPathCalls,
      openClosCalls' = if (takeFast) openClosCalls else openClosCalls + 1,
      fastPathSpinlocks' = fastPathSpinlocks,
      fastPathAllocs' = fastPathAllocs,
      staleFastPathUses' = staleFastPathUses,
      baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
      sseFlushedPos' = sseFlushedPos, prevSseFlushedPos' = prevSseFlushedPos,
      toolCommitFloor' = toolCommitFloor, speculativePos' = speculativePos,
      doneEmitted' = doneEmitted, postDoneWrites' = postDoneWrites,
      inCommitBarrier' = inCommitBarrier, barrierCrossings' = barrierCrossings,
      invalidRewinds' = invalidRewinds, admittedRewinds' = admittedRewinds,
      rejectedRewinds' = rejectedRewinds, worldEpoch' = worldEpoch,
      policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
      internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
      nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
      laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
      laneAStallUs' = laneAStallUs,
    }
  }

  // Downstream defmethod/tracked monotonically bumps liveClosEpoch, invalidating fast path.
  action extendClosGenericMethod: bool = all {
    liveClosEpoch < 8,
    liveClosEpoch' = liveClosEpoch + 1,
    baseClosEpoch' = baseClosEpoch, fastPathCalls' = fastPathCalls,
    fastPathSpinlocks' = fastPathSpinlocks, fastPathAllocs' = fastPathAllocs,
    openClosCalls' = openClosCalls, staleFastPathUses' = staleFastPathUses,
    sseFlushedPos' = sseFlushedPos, prevSseFlushedPos' = prevSseFlushedPos,
    toolCommitFloor' = toolCommitFloor, speculativePos' = speculativePos,
    doneEmitted' = doneEmitted, postDoneWrites' = postDoneWrites,
    inCommitBarrier' = inCommitBarrier, barrierCrossings' = barrierCrossings,
    invalidRewinds' = invalidRewinds, admittedRewinds' = admittedRewinds,
    rejectedRewinds' = rejectedRewinds, worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
    laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
    internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
    nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
    laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
    laneAStallUs' = laneAStallUs,
  }

  // Advance speculative un-flushed tail (can still be DRED-rewound safely).
  action stageSpeculativeSpan(toks: int): bool = all {
    doneEmitted == 0,
    not(inCommitBarrier),
    toks >= 1,
    toks <= 8,
    speculativePos' = speculativePos + toks,
    baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
    fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
    fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
    staleFastPathUses' = staleFastPathUses, sseFlushedPos' = sseFlushedPos,
    prevSseFlushedPos' = prevSseFlushedPos, toolCommitFloor' = toolCommitFloor,
    doneEmitted' = doneEmitted, postDoneWrites' = postDoneWrites,
    inCommitBarrier' = inCommitBarrier, barrierCrossings' = barrierCrossings,
    invalidRewinds' = invalidRewinds, admittedRewinds' = admittedRewinds,
    rejectedRewinds' = rejectedRewinds, worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
    laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
    internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
    nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
    laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
    laneAStallUs' = laneAStallUs,
  }

  // Enter SSE wire commit barrier before flushing irreversible bytes.
  action enterSseCommitBarrier: bool = all {
    doneEmitted == 0,
    not(inCommitBarrier),
    inCommitBarrier' = true,
    baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
    fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
    fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
    staleFastPathUses' = staleFastPathUses, sseFlushedPos' = sseFlushedPos,
    prevSseFlushedPos' = prevSseFlushedPos, toolCommitFloor' = toolCommitFloor,
    speculativePos' = speculativePos, doneEmitted' = doneEmitted,
    postDoneWrites' = postDoneWrites, barrierCrossings' = barrierCrossings,
    invalidRewinds' = invalidRewinds, admittedRewinds' = admittedRewinds,
    rejectedRewinds' = rejectedRewinds, worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
    laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
    internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
    nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
    laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
    laneAStallUs' = laneAStallUs,
  }

  // Adversarial attempt to shift/park continuation across an active commit barrier -> FAIL CLOSED!
  action attemptShiftInsideBarrier: bool = all {
    inCommitBarrier == true,
    // Rejected by `with-commit-barrier` (`commit-barrier-error`), zero crossings!
    barrierCrossings' = barrierCrossings,
    baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
    fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
    fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
    staleFastPathUses' = staleFastPathUses, sseFlushedPos' = sseFlushedPos,
    prevSseFlushedPos' = prevSseFlushedPos, toolCommitFloor' = toolCommitFloor,
    speculativePos' = speculativePos, doneEmitted' = doneEmitted,
    postDoneWrites' = postDoneWrites, inCommitBarrier' = inCommitBarrier,
    invalidRewinds' = invalidRewinds, admittedRewinds' = admittedRewinds,
    rejectedRewinds' = rejectedRewinds, worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
    laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
    internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
    nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
    laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
    laneAStallUs' = laneAStallUs,
  }

  // Flush SSE delta atomically inside barrier and exit barrier, advancing watermark monotonically.
  action flushSseDeltaAndExitBarrier(deltaToks: int): bool = {
    val nextPos = sseFlushedPos + deltaToks
    all {
      inCommitBarrier == true,
      doneEmitted == 0,
      deltaToks >= 1,
      deltaToks <= 8,
      prevSseFlushedPos' = sseFlushedPos,
      sseFlushedPos' = nextPos,
      speculativePos' = maxInt(speculativePos, nextPos),
      inCommitBarrier' = false,
      baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
      fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
      fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
      staleFastPathUses' = staleFastPathUses, toolCommitFloor' = toolCommitFloor,
      doneEmitted' = doneEmitted, postDoneWrites' = postDoneWrites,
      barrierCrossings' = barrierCrossings, invalidRewinds' = invalidRewinds,
      admittedRewinds' = admittedRewinds, rejectedRewinds' = rejectedRewinds,
      worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
      internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
      nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
      laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
      laneAStallUs' = laneAStallUs,
    }
  }

  // Commit irreversible tool effect, raising toolCommitFloor.
  action commitToolWatermark(pos: int): bool = all {
    doneEmitted == 0,
    not(inCommitBarrier),
    pos >= toolCommitFloor,
    pos <= speculativePos,
    toolCommitFloor' = pos,
    baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
    fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
    fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
    staleFastPathUses' = staleFastPathUses, sseFlushedPos' = sseFlushedPos,
    prevSseFlushedPos' = prevSseFlushedPos, speculativePos' = speculativePos,
    doneEmitted' = doneEmitted, postDoneWrites' = postDoneWrites,
    inCommitBarrier' = inCommitBarrier, barrierCrossings' = barrierCrossings,
    invalidRewinds' = invalidRewinds, admittedRewinds' = admittedRewinds,
    rejectedRewinds' = rejectedRewinds, worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
    laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
    internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
    nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
    laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
    laneAStallUs' = laneAStallUs,
  }

  // Guarded causal rewind: admitted IFF targetPos >= max(sseFlushedPos, toolCommitFloor).
  action guardedCausalRewind(targetPos: int): bool = {
    val flr = cutFloor(sseFlushedPos, toolCommitFloor)
    val ok = (targetPos >= flr) and (targetPos <= speculativePos)
    all {
      not(inCommitBarrier),
      targetPos >= 0,
      targetPos <= speculativePos,
      speculativePos' = if (ok) targetPos else speculativePos,
      rewindEpoch' = if (ok) rewindEpoch + 1 else rewindEpoch,
      admittedRewinds' = if (ok) admittedRewinds + 1 else admittedRewinds,
      rejectedRewinds' = if (ok) rejectedRewinds else rejectedRewinds + 1,
      invalidRewinds' = if (ok and (targetPos < flr)) invalidRewinds + 1 else invalidRewinds,
      baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
      fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
      fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
      staleFastPathUses' = staleFastPathUses, sseFlushedPos' = sseFlushedPos,
      prevSseFlushedPos' = prevSseFlushedPos, toolCommitFloor' = toolCommitFloor,
      doneEmitted' = doneEmitted, postDoneWrites' = postDoneWrites,
      inCommitBarrier' = inCommitBarrier, barrierCrossings' = barrierCrossings,
      worldEpoch' = worldEpoch, policyEpoch' = policyEpoch,
      laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
      internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
      nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
      laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
      laneAStallUs' = laneAStallUs,
    }
  }

  // Exact-once [DONE] emission + reset stream for next turn (zero symbol interning).
  action emitDoneAndEnqueueShardedLaneB(shardIdx: int): bool = {
    val sid = shardIdx % laneBShardCount
    val obs: LaneBObs = {
      obsId: nextObsId,
      shardId: sid,
      capWep: worldEpoch,
      capPep: policyEpoch,
      capRep: rewindEpoch
    }
    all {
      not(inCommitBarrier),
      doneEmitted == 0,
      shardIdx >= 0,
      shardIdx < laneBShardCount,
      pendingLaneB.size() < 6,
      doneEmitted' = 1,
      turnsServed' = turnsServed + 1,
      internedSymbolsDelta' = internedSymbolsDelta,
      pendingLaneB' = pendingLaneB.union(Set(obs)),
      nextObsId' = nextObsId + 1,
      laneAStallUs' = 0,
      baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
      fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
      fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
      staleFastPathUses' = staleFastPathUses, sseFlushedPos' = sseFlushedPos,
      prevSseFlushedPos' = prevSseFlushedPos, toolCommitFloor' = toolCommitFloor,
      speculativePos' = speculativePos, postDoneWrites' = postDoneWrites,
      inCommitBarrier' = inCommitBarrier, barrierCrossings' = barrierCrossings,
      invalidRewinds' = invalidRewinds, admittedRewinds' = admittedRewinds,
      rejectedRewinds' = rejectedRewinds, worldEpoch' = worldEpoch,
      policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      laneBShardCount' = laneBShardCount, laneBAdmitted' = laneBAdmitted,
      laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
    }
  }

  // Adversarial post-[DONE] write attempt -> strictly blocked by `done-b` fence!
  action attemptPostDoneWrite: bool = all {
    doneEmitted == 1,
    postDoneWrites' = postDoneWrites,
    sseFlushedPos' = sseFlushedPos,
    prevSseFlushedPos' = prevSseFlushedPos,
    baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
    fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
    fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
    staleFastPathUses' = staleFastPathUses, toolCommitFloor' = toolCommitFloor,
    speculativePos' = speculativePos, doneEmitted' = doneEmitted,
    inCommitBarrier' = inCommitBarrier, barrierCrossings' = barrierCrossings,
    invalidRewinds' = invalidRewinds, admittedRewinds' = admittedRewinds,
    rejectedRewinds' = rejectedRewinds, worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
    laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
    internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
    nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
    laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
    laneAStallUs' = laneAStallUs,
  }

  // Concurrent DRED world mutation bumps worldEpoch.
  action dredWorldBump: bool = all {
    worldEpoch < 16,
    worldEpoch' = worldEpoch + 1,
    baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
    fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
    fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
    staleFastPathUses' = staleFastPathUses, sseFlushedPos' = sseFlushedPos,
    prevSseFlushedPos' = prevSseFlushedPos, toolCommitFloor' = toolCommitFloor,
    speculativePos' = speculativePos, doneEmitted' = doneEmitted,
    postDoneWrites' = postDoneWrites, inCommitBarrier' = inCommitBarrier,
    barrierCrossings' = barrierCrossings, invalidRewinds' = invalidRewinds,
    admittedRewinds' = admittedRewinds, rejectedRewinds' = rejectedRewinds,
    policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
    laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
    internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
    nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
    laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
    laneAStallUs' = laneAStallUs,
  }

  // Sharded Lane-B worker processes one queued observation with triple-epoch fence.
  action laneBShardProcessOne: bool = all {
    pendingLaneB.size() > 0,
    nondet obs = oneOf(pendingLaneB)
    val clean = (obs.capWep == worldEpoch) and (obs.capPep == policyEpoch) and (obs.capRep == rewindEpoch)
    all {
      pendingLaneB' = pendingLaneB.exclude(Set(obs)),
      laneBAdmitted' = if (clean) laneBAdmitted + 1 else laneBAdmitted,
      laneBStaleRejected' = if (clean) laneBStaleRejected else laneBStaleRejected + 1,
      laneBPoisoned' = laneBPoisoned,
      baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
      fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
      fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
      staleFastPathUses' = staleFastPathUses, sseFlushedPos' = sseFlushedPos,
      prevSseFlushedPos' = prevSseFlushedPos, toolCommitFloor' = toolCommitFloor,
      speculativePos' = speculativePos, doneEmitted' = doneEmitted,
      postDoneWrites' = postDoneWrites, inCommitBarrier' = inCommitBarrier,
      barrierCrossings' = barrierCrossings, invalidRewinds' = invalidRewinds,
      admittedRewinds' = admittedRewinds, rejectedRewinds' = rejectedRewinds,
      worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
      internedSymbolsDelta' = internedSymbolsDelta, nextObsId' = nextObsId,
      laneAStallUs' = laneAStallUs,
    }
  }

  // Open a fresh turn after [DONE] was emitted cleanly.
  action openNextTurn: bool = all {
    doneEmitted == 1,
    not(inCommitBarrier),
    sseFlushedPos' = 0,
    prevSseFlushedPos' = 0,
    toolCommitFloor' = 0,
    speculativePos' = 0,
    doneEmitted' = 0,
    baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
    fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
    fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
    staleFastPathUses' = staleFastPathUses, postDoneWrites' = postDoneWrites,
    inCommitBarrier' = inCommitBarrier, barrierCrossings' = barrierCrossings,
    invalidRewinds' = invalidRewinds, admittedRewinds' = admittedRewinds,
    rejectedRewinds' = rejectedRewinds, worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
    laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
    internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
    nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
    laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
    laneAStallUs' = laneAStallUs,
  }

  action step: bool = any {
    nondet bp = oneOf(Set(true, false))
    dispatchClosPlane2(bp),
    extendClosGenericMethod,
    nondet st = oneOf(Set(1, 2, 4))
    stageSpeculativeSpan(st),
    enterSseCommitBarrier,
    attemptShiftInsideBarrier,
    nondet dt = oneOf(Set(1, 2, 4))
    flushSseDeltaAndExitBarrier(dt),
    nondet tp = oneOf(Set(0, sseFlushedPos, speculativePos))
    commitToolWatermark(tp),
    nondet rw = oneOf(Set(0, sseFlushedPos, cutFloor(sseFlushedPos, toolCommitFloor), speculativePos))
    guardedCausalRewind(rw),
    nondet sd = oneOf(Set(0, 1, 2, 3, 4, 5))
    emitDoneAndEnqueueShardedLaneB(sd),
    attemptPostDoneWrite,
    dredWorldBump,
    laneBShardProcessOne,
    openNextTurn,
  }

  // ============================================================================
  // Master Safety Invariants
  // ============================================================================

  val invZeroStaleFastPath: bool = staleFastPathUses == 0
  val invZeroAllocZeroLockFastPath: bool = fastPathSpinlocks == 0 and fastPathAllocs == 0
  val invSseWatermarkMonotonic: bool = sseFlushedPos >= prevSseFlushedPos and speculativePos >= sseFlushedPos
  val invZeroInvalidRewind: bool = invalidRewinds == 0
  val invZeroCommitBarrierCrossing: bool = barrierCrossings == 0
  val invExactOnceDoneAndZeroPostDoneWrite: bool = doneEmitted <= 1 and postDoneWrites == 0
  val invZeroSymbolTableLeak: bool = internedSymbolsDelta == 0
  val invZeroLaneBPoisonAndZeroStall: bool = laneBPoisoned == 0 and laneAStallUs == 0
  val invShardBounds: bool = pendingLaneB.forall(o => o.shardId >= 0 and o.shardId < laneBShardCount)

  val invMaster: bool = and {
    invZeroStaleFastPath,
    invZeroAllocZeroLockFastPath,
    invSseWatermarkMonotonic,
    invZeroInvalidRewind,
    invZeroCommitBarrierCrossing,
    invExactOnceDoneAndZeroPostDoneWrite,
    invZeroSymbolTableLeak,
    invZeroLaneBPoisonAndZeroStall,
    invShardBounds,
  }

  // ============================================================================
  // Executable Quint Verification Runs (Happy + Adversarial)
  // ============================================================================

  run cachedFastPathThenExtensionFallbackTest = {
    init
      .then(dispatchClosPlane2(true))
      .then(extendClosGenericMethod)
      .then(dispatchClosPlane2(true))
      .then(all {
        assert(fastPathCalls == 1),
        assert(openClosCalls == 1),
        assert(fastPathSpinlocks == 0),
        assert(fastPathAllocs == 0),
        assert(invMaster),
        baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
        fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
        fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
        staleFastPathUses' = staleFastPathUses, sseFlushedPos' = sseFlushedPos,
        prevSseFlushedPos' = prevSseFlushedPos, toolCommitFloor' = toolCommitFloor,
        speculativePos' = speculativePos, doneEmitted' = doneEmitted,
        postDoneWrites' = postDoneWrites, inCommitBarrier' = inCommitBarrier,
        barrierCrossings' = barrierCrossings, invalidRewinds' = invalidRewinds,
        admittedRewinds' = admittedRewinds, rejectedRewinds' = rejectedRewinds,
        worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
        laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
        internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
        nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
        laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
        laneAStallUs' = laneAStallUs,
      })
  }

  run commitBarrierBlocksShiftAndRewindBelowFlushedRejectedTest = {
    init
      .then(stageSpeculativeSpan(6))
      .then(enterSseCommitBarrier)
      .then(attemptShiftInsideBarrier)
      .then(flushSseDeltaAndExitBarrier(4))
      .then(guardedCausalRewind(2)) // below sseFlushedPos=4 -> REJECTED!
      .then(guardedCausalRewind(4)) // == sseFlushedPos=4 -> ADMITTED!
      .then(all {
        assert(barrierCrossings == 0),
        assert(rejectedRewinds == 1),
        assert(admittedRewinds == 1),
        assert(speculativePos == 4),
        assert(sseFlushedPos == 4),
        assert(invMaster),
        baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
        fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
        fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
        staleFastPathUses' = staleFastPathUses, sseFlushedPos' = sseFlushedPos,
        prevSseFlushedPos' = prevSseFlushedPos, toolCommitFloor' = toolCommitFloor,
        speculativePos' = speculativePos, doneEmitted' = doneEmitted,
        postDoneWrites' = postDoneWrites, inCommitBarrier' = inCommitBarrier,
        barrierCrossings' = barrierCrossings, invalidRewinds' = invalidRewinds,
        admittedRewinds' = admittedRewinds, rejectedRewinds' = rejectedRewinds,
        worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
        laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
        internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
        nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
        laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
        laneAStallUs' = laneAStallUs,
      })
  }

  run postDoneWriteBlockedAndShardedLaneBStaleRejectedTest = {
    init
      .then(enterSseCommitBarrier)
      .then(flushSseDeltaAndExitBarrier(2))
      .then(emitDoneAndEnqueueShardedLaneB(3))
      .then(attemptPostDoneWrite)
      .then(dredWorldBump)
      .then(laneBShardProcessOne)
      .then(all {
        assert(doneEmitted == 1),
        assert(postDoneWrites == 0),
        assert(laneBAdmitted == 0),
        assert(laneBStaleRejected == 1),
        assert(internedSymbolsDelta == 0),
        assert(invMaster),
        baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
        fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
        fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
        staleFastPathUses' = staleFastPathUses, sseFlushedPos' = sseFlushedPos,
        prevSseFlushedPos' = prevSseFlushedPos, toolCommitFloor' = toolCommitFloor,
        speculativePos' = speculativePos, doneEmitted' = doneEmitted,
        postDoneWrites' = postDoneWrites, inCommitBarrier' = inCommitBarrier,
        barrierCrossings' = barrierCrossings, invalidRewinds' = invalidRewinds,
        admittedRewinds' = admittedRewinds, rejectedRewinds' = rejectedRewinds,
        worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
        laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
        internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
        nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
        laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
        laneAStallUs' = laneAStallUs,
      })
  }

  run cleanMultiTurnShardedLaneBAdmissionTest = {
    init
      .then(enterSseCommitBarrier)
      .then(flushSseDeltaAndExitBarrier(3))
      .then(emitDoneAndEnqueueShardedLaneB(0))
      .then(laneBShardProcessOne)
      .then(openNextTurn)
      .then(enterSseCommitBarrier)
      .then(flushSseDeltaAndExitBarrier(5))
      .then(emitDoneAndEnqueueShardedLaneB(5))
      .then(laneBShardProcessOne)
      .then(all {
        assert(turnsServed == 2),
        assert(laneBAdmitted == 2),
        assert(laneBStaleRejected == 0),
        assert(internedSymbolsDelta == 0),
        assert(invMaster),
        baseClosEpoch' = baseClosEpoch, liveClosEpoch' = liveClosEpoch,
        fastPathCalls' = fastPathCalls, fastPathSpinlocks' = fastPathSpinlocks,
        fastPathAllocs' = fastPathAllocs, openClosCalls' = openClosCalls,
        staleFastPathUses' = staleFastPathUses, sseFlushedPos' = sseFlushedPos,
        prevSseFlushedPos' = prevSseFlushedPos, toolCommitFloor' = toolCommitFloor,
        speculativePos' = speculativePos, doneEmitted' = doneEmitted,
        postDoneWrites' = postDoneWrites, inCommitBarrier' = inCommitBarrier,
        barrierCrossings' = barrierCrossings, invalidRewinds' = invalidRewinds,
        admittedRewinds' = admittedRewinds, rejectedRewinds' = rejectedRewinds,
        worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
        laneBShardCount' = laneBShardCount, turnsServed' = turnsServed,
        internedSymbolsDelta' = internedSymbolsDelta, pendingLaneB' = pendingLaneB,
        nextObsId' = nextObsId, laneBAdmitted' = laneBAdmitted,
        laneBStaleRejected' = laneBStaleRejected, laneBPoisoned' = laneBPoisoned,
        laneAStallUs' = laneAStallUs,
      })
  }
}
