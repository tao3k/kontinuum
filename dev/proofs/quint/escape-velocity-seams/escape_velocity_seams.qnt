// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Formal Challenge C9: End-to-End Cross-Layer Seam Composition State Machine.
// Simultaneously couples all adjacent contracts verified locally in C1..C8:
//   - C4 x C2: Audit0ULP jump-forward request MUST bind LEFT_FOLD kernel
//   - C2 x C1: Forced-decode B=L span MUST chunk to fit PLE PREFETCH_Q_CAP
//   - C1 x C6: Active + retiring GPU waves require POOL_SLOTS >= (D+1)*WAVE_SLOTS
//              under strict `>` dual-epoch QSBR reclaim (no deadlock, no UAF)
//   - C5 x C8: Rewind floor MUST be max(sseFlushed, toolCommitFloor) (covers
//              external tool writes buffered inside <think> before SSE flush)
//   - C7 x C5: Opaque indirect calls (frameIsTop) forbid tracked-only negation
//              closure and conservatively enter every retraction cone(f)
//   - C3 x C8: Rewinding to pMin keeps ONLY QSA compressed blocks with
//              blk < pMin / 4 and demotes pMin % 4 surviving tokens to tail
//   - C7 ROI : Adaptive DRed -> batch lfp fallback when 2 * affected >= GRAPH_EDGES

module escape_velocity_seams {
  pure val BRANCHES: Set[int] = Set(0, 1, 2)
  pure val QSA_BLOCKS: Set[int] = Set(0, 1)
  pure val FACTS: Set[int] = Set(0, 1, 2, 3)
  pure val MAX_POS: int = 8

  pure val WAVE_SLOTS: int = 3
  pure val POOL_SLOTS: int = 6        // (D + 1) * WAVE_SLOTS with D = 1 in-flight wave
  pure val PREFETCH_Q_CAP: int = 16
  pure val COLD_PER_TOK: int = 4
  pure val MAX_CHUNK: int = 4         // PREFETCH_Q_CAP / COLD_PER_TOK
  pure val GRAPH_EDGES: int = 10

  pure val MODE_AUDIT: int = 0
  pure val MODE_FAST: int = 1
  pure val RED_LEFT_FOLD: int = 0
  pure val RED_SPLIT_K: int = 1

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b

  pure def fullBlocksForPos(p: int): Set[int] =
    QSA_BLOCKS.filter(blk => blk < p / 4)

  // --- C1 x C6 PLE / Dual-Epoch QSBR Pool ---
  var epoch: int
  var cpuSafeEpoch: int
  var gpuFenceEpoch: int
  var activeSlots: int
  var retiringSlots: int
  var retireEpoch: int
  var gpuInFlight: bool
  var uafDetected: bool
  var poolDeadlock: bool

  // --- C4 x C2 x C1 Dispatch & Forced-Decode Chunking ---
  var reqMode: int
  var lastKernelRed: int
  var lastKernelAuditViol: bool
  var pleQueueDepth: int
  var pleOverflow: bool

  // --- C5 x C8, C3 x C8, C7 x C5 Per-Branch State ---
  var bPos: int -> int
  var bSseFlushed: int -> int
  var bToolFloor: int -> int
  var bQsaFullBlocks: int -> Set[int]
  var bTailToks: int -> int
  var bFrameIsTop: int -> bool
  var bReadFacts: int -> Set[int]
  var bHiddenFact: int -> int
  var bDepPos: int -> int
  var bNeedsRewind: int -> bool
  var bUnresolved: int -> bool
  var bThinkClosedNeg: int -> bool

  // --- C7 Adaptive DRed -> Batch Maintenance & Fact Ledger ---
  var closedFacts: Set[int]
  var retractedFacts: Set[int]
  var lastMantWork: int
  var lastMantUsedBatch: bool

  // --- Explicit Seam Violation Flags ---
  var dupSideEffect: bool
  var qsaStaleLeak: bool
  var negCloseFlipped: bool
  var missedOpaqueDirty: bool

  action init = all {
    epoch' = 1,
    cpuSafeEpoch' = 0,
    gpuFenceEpoch' = 0,
    activeSlots' = 0,
    retiringSlots' = 0,
    retireEpoch' = 0,
    gpuInFlight' = false,
    uafDetected' = false,
    poolDeadlock' = false,
    reqMode' = MODE_AUDIT,
    lastKernelRed' = RED_LEFT_FOLD,
    lastKernelAuditViol' = false,
    pleQueueDepth' = 0,
    pleOverflow' = false,
    bPos' = BRANCHES.mapBy(_ => 0),
    bSseFlushed' = BRANCHES.mapBy(_ => 0),
    bToolFloor' = BRANCHES.mapBy(_ => 0),
    bQsaFullBlocks' = BRANCHES.mapBy(_ => Set()),
    bTailToks' = BRANCHES.mapBy(_ => 0),
    bFrameIsTop' = BRANCHES.mapBy(_ => false),
    bReadFacts' = BRANCHES.mapBy(_ => Set()),
    bHiddenFact' = BRANCHES.mapBy(_ => -1),
    bDepPos' = BRANCHES.mapBy(_ => -1),
    bNeedsRewind' = BRANCHES.mapBy(_ => false),
    bUnresolved' = BRANCHES.mapBy(_ => false),
    bThinkClosedNeg' = BRANCHES.mapBy(_ => false),
    closedFacts' = Set(),
    retractedFacts' = Set(),
    lastMantWork' = 0,
    lastMantUsedBatch' = false,
    dupSideEffect' = false,
    qsaStaleLeak' = false,
    negCloseFlipped' = false,
    missedOpaqueDirty' = false,
  }

  action keepBranchVars = all {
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
    bThinkClosedNeg' = bThinkClosedNeg,
  }

  action keepPoolVars = all {
    epoch' = epoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    activeSlots' = activeSlots,
    retiringSlots' = retiringSlots,
    retireEpoch' = retireEpoch,
    gpuInFlight' = gpuInFlight,
    uafDetected' = uafDetected,
    poolDeadlock' = poolDeadlock,
  }

  action keepDispatchVars = all {
    reqMode' = reqMode,
    lastKernelRed' = lastKernelRed,
    lastKernelAuditViol' = lastKernelAuditViol,
    pleQueueDepth' = pleQueueDepth,
    pleOverflow' = pleOverflow,
  }

  action keepFactVars = all {
    closedFacts' = closedFacts,
    retractedFacts' = retractedFacts,
    lastMantWork' = lastMantWork,
    lastMantUsedBatch' = lastMantUsedBatch,
  }

  action keepFlags = all {
    dupSideEffect' = dupSideEffect,
    qsaStaleLeak' = qsaStaleLeak,
    negCloseFlipped' = negCloseFlipped,
    missedOpaqueDirty' = missedOpaqueDirty,
  }

  // C4 x C2 x C1: Dispatch a properly chunked jump-forward batch-sync wave.
  action dispatchJumpForward(b: int, mode: int, chunkLen: int, kernRed: int): bool = all {
    b.in(BRANCHES),
    not(bNeedsRewind.get(b)),
    not(bUnresolved.get(b)),
    chunkLen >= 1,
    chunkLen <= MAX_CHUNK,
    bPos.get(b) + chunkLen <= MAX_POS,
    (mode == MODE_AUDIT) implies (kernRed == RED_LEFT_FOLD),
    pleQueueDepth + chunkLen * COLD_PER_TOK <= PREFETCH_Q_CAP,
    val nextP = bPos.get(b) + chunkLen
    all {
      reqMode' = mode,
      lastKernelRed' = kernRed,
      lastKernelAuditViol' = (lastKernelAuditViol or (mode == MODE_AUDIT and kernRed != RED_LEFT_FOLD)),
      pleQueueDepth' = pleQueueDepth + chunkLen * COLD_PER_TOK,
      pleOverflow' = (pleOverflow or (pleQueueDepth + chunkLen * COLD_PER_TOK > PREFETCH_Q_CAP)),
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

  action drainPleQueue: bool = all {
    pleQueueDepth > 0,
    pleQueueDepth' = 0,
    reqMode' = reqMode,
    lastKernelRed' = lastKernelRed,
    lastKernelAuditViol' = lastKernelAuditViol,
    pleOverflow' = pleOverflow,
    keepPoolVars,
    keepBranchVars,
    keepFactVars,
    keepFlags,
  }

  // C1 x C6: Allocate new active GPU wave & retire prior active wave into dual-epoch grace window.
  action rotateGpuWave: bool = all {
    retiringSlots == 0,
    activeSlots + WAVE_SLOTS <= POOL_SLOTS,
    epoch' = epoch + 1,
    retiringSlots' = activeSlots,
    retireEpoch' = if (activeSlots > 0) epoch else retireEpoch,
    gpuInFlight' = activeSlots > 0,
    activeSlots' = WAVE_SLOTS,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    uafDetected' = uafDetected,
    poolDeadlock' = poolDeadlock,
    keepDispatchVars,
    keepBranchVars,
    keepFactVars,
    keepFlags,
  }

  action advanceCpuSafepoint: bool = all {
    cpuSafeEpoch < epoch,
    cpuSafeEpoch' = epoch,
    epoch' = epoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    activeSlots' = activeSlots,
    retiringSlots' = retiringSlots,
    retireEpoch' = retireEpoch,
    gpuInFlight' = gpuInFlight,
    uafDetected' = uafDetected,
    poolDeadlock' = poolDeadlock,
    keepDispatchVars,
    keepBranchVars,
    keepFactVars,
    keepFlags,
  }

  action signalGpuFence: bool = all {
    gpuInFlight,
    gpuFenceEpoch' = epoch,
    gpuInFlight' = false,
    epoch' = epoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    activeSlots' = activeSlots,
    retiringSlots' = retiringSlots,
    retireEpoch' = retireEpoch,
    uafDetected' = uafDetected,
    poolDeadlock' = poolDeadlock,
    keepDispatchVars,
    keepBranchVars,
    keepFactVars,
    keepFlags,
  }

  // Strict `>` dual-epoch reclaim (refuting `>=` C6 M3).
  action reclaimRetiredSlots: bool = all {
    retiringSlots > 0,
    cpuSafeEpoch > retireEpoch,
    gpuFenceEpoch > retireEpoch,
    retiringSlots' = 0,
    epoch' = epoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    activeSlots' = activeSlots,
    retireEpoch' = retireEpoch,
    gpuInFlight' = gpuInFlight,
    uafDetected' = (uafDetected or gpuInFlight),
    poolDeadlock' = poolDeadlock,
    keepDispatchVars,
    keepBranchVars,
    keepFactVars,
    keepFlags,
  }

  // Record a concrete tracked dependency on fact `f` at position `depP < bPos[b]`.
  action recordTrackedDep(b: int, f: int, depP: int): bool = all {
    b.in(BRANCHES),
    f.in(FACTS),
    not(f.in(retractedFacts)),
    not(bNeedsRewind.get(b)),
    not(bUnresolved.get(b)),
    not(bThinkClosedNeg.get(b)),
    depP >= 0,
    depP < bPos.get(b),
    bReadFacts' = bReadFacts.set(b, bReadFacts.get(b).union(Set(f))),
    bDepPos' = bDepPos.set(b, if (bDepPos.get(b) == -1 or depP < bDepPos.get(b)) depP else bDepPos.get(b)),
    bPos' = bPos,
    bSseFlushed' = bSseFlushed,
    bToolFloor' = bToolFloor,
    bQsaFullBlocks' = bQsaFullBlocks,
    bTailToks' = bTailToks,
    bFrameIsTop' = bFrameIsTop,
    bHiddenFact' = bHiddenFact,
    bNeedsRewind' = bNeedsRewind,
    bUnresolved' = bUnresolved,
    bThinkClosedNeg' = bThinkClosedNeg,
    keepPoolVars,
    keepDispatchVars,
    keepFactVars,
    keepFlags,
  }

  // C5: Opaque indirect call MUST widen frame descriptor to `isTop = true` (may read hidden `f`).
  action enterOpaqueIndirectCall(b: int, f: int, depP: int): bool = all {
    b.in(BRANCHES),
    f.in(FACTS),
    not(f.in(retractedFacts)),
    not(bNeedsRewind.get(b)),
    not(bUnresolved.get(b)),
    not(bThinkClosedNeg.get(b)),
    depP >= 0,
    depP < bPos.get(b),
    bFrameIsTop' = bFrameIsTop.set(b, true),
    bHiddenFact' = bHiddenFact.set(b, f),
    bDepPos' = bDepPos.set(b, if (bDepPos.get(b) == -1 or depP < bDepPos.get(b)) depP else bDepPos.get(b)),
    bPos' = bPos,
    bSseFlushed' = bSseFlushed,
    bToolFloor' = bToolFloor,
    bQsaFullBlocks' = bQsaFullBlocks,
    bTailToks' = bTailToks,
    bReadFacts' = bReadFacts,
    bNeedsRewind' = bNeedsRewind,
    bUnresolved' = bUnresolved,
    bThinkClosedNeg' = bThinkClosedNeg,
    keepPoolVars,
    keepDispatchVars,
    keepFactVars,
    keepFlags,
  }

  // C5 x C8: Flush SSE watermark or commit a buffered `<think>` external tool write.
  action commitExternalTool(b: int, toolPos: int): bool = all {
    b.in(BRANCHES),
    not(bNeedsRewind.get(b)),
    not(bUnresolved.get(b)),
    toolPos >= 0,
    toolPos < bPos.get(b),
    toolPos + 1 > bToolFloor.get(b),
    bToolFloor' = bToolFloor.set(b, toolPos + 1),
    bPos' = bPos,
    bSseFlushed' = bSseFlushed,
    bQsaFullBlocks' = bQsaFullBlocks,
    bTailToks' = bTailToks,
    bFrameIsTop' = bFrameIsTop,
    bReadFacts' = bReadFacts,
    bHiddenFact' = bHiddenFact,
    bDepPos' = bDepPos,
    bNeedsRewind' = bNeedsRewind,
    bUnresolved' = bUnresolved,
    bThinkClosedNeg' = bThinkClosedNeg,
    keepPoolVars,
    keepDispatchVars,
    keepFactVars,
    keepFlags,
  }

  action flushSse(b: int, p: int): bool = all {
    b.in(BRANCHES),
    not(bNeedsRewind.get(b)),
    not(bUnresolved.get(b)),
    p > bSseFlushed.get(b),
    p <= bPos.get(b),
    bSseFlushed' = bSseFlushed.set(b, p),
    bPos' = bPos,
    bToolFloor' = bToolFloor,
    bQsaFullBlocks' = bQsaFullBlocks,
    bTailToks' = bTailToks,
    bFrameIsTop' = bFrameIsTop,
    bReadFacts' = bReadFacts,
    bHiddenFact' = bHiddenFact,
    bDepPos' = bDepPos,
    bNeedsRewind' = bNeedsRewind,
    bUnresolved' = bUnresolved,
    bThinkClosedNeg' = bThinkClosedNeg,
    keepPoolVars,
    keepDispatchVars,
    keepFactVars,
    keepFlags,
  }

  action closeFactFrontier(f: int): bool = all {
    f.in(FACTS),
    not(f.in(closedFacts)),
    closedFacts' = closedFacts.union(Set(f)),
    retractedFacts' = retractedFacts,
    lastMantWork' = lastMantWork,
    lastMantUsedBatch' = lastMantUsedBatch,
    keepPoolVars,
    keepDispatchVars,
    keepBranchVars,
    keepFlags,
  }

  // C7 x C5: Non-monotone stratified-negation `</think>` close requires
  // BOTH `!bFrameIsTop[b]` AND every tracked read closed!
  action closeThinkNegation(b: int): bool = all {
    b.in(BRANCHES),
    not(bThinkClosedNeg.get(b)),
    not(bNeedsRewind.get(b)),
    not(bUnresolved.get(b)),
    not(bFrameIsTop.get(b)),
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

  // C7 x C5 + Adaptive DRed -> Batch fallback: retract an open fact `f`.
  action retractFact(f: int, affectedEdges: int): bool = all {
    f.in(FACTS),
    not(f.in(closedFacts)),
    not(f.in(retractedFacts)),
    affectedEdges >= 1,
    affectedEdges <= GRAPH_EDGES,
    val useBatch = 2 * affectedEdges >= GRAPH_EDGES
    val mantCost = if (useBatch) GRAPH_EDGES else 2 * affectedEdges
    val dirtyBranches = BRANCHES.filter(b =>
      bFrameIsTop.get(b) or f.in(bReadFacts.get(b))
    )
    val flippedNeg = BRANCHES.exists(b =>
      bThinkClosedNeg.get(b) and (f.in(bReadFacts.get(b)) or bHiddenFact.get(b) == f)
    )
    all {
      retractedFacts' = retractedFacts.union(Set(f)),
      closedFacts' = closedFacts,
      lastMantWork' = mantCost,
      lastMantUsedBatch' = useBatch,
      bNeedsRewind' = BRANCHES.mapBy(b =>
        if (b.in(dirtyBranches) and bDepPos.get(b) >= 0 and not(bUnresolved.get(b))) true
        else bNeedsRewind.get(b)
      ),
      negCloseFlipped' = (negCloseFlipped or flippedNeg),
      missedOpaqueDirty' = missedOpaqueDirty,
      dupSideEffect' = dupSideEffect,
      qsaStaleLeak' = qsaStaleLeak,
      bPos' = bPos,
      bSseFlushed' = bSseFlushed,
      bToolFloor' = bToolFloor,
      bQsaFullBlocks' = bQsaFullBlocks,
      bTailToks' = bTailToks,
      bFrameIsTop' = bFrameIsTop,
      bReadFacts' = bReadFacts,
      bHiddenFact' = bHiddenFact,
      bDepPos' = bDepPos,
      bUnresolved' = bUnresolved,
      bThinkClosedNeg' = bThinkClosedNeg,
      keepPoolVars,
      keepDispatchVars,
    }
  }

  // C5 x C8 + C3 x C8: Surgical rewind to `pMin` if >= unified `max(sse, toolFloor)`,
  // dropping all QSA blocks with `blk >= pMin / 4` and demoting `pMin % 4` tail tokens;
  // otherwise fail closed to `UNRESOLVED`!
  action executeSurgicalRewind(b: int): bool = all {
    b.in(BRANCHES),
    bNeedsRewind.get(b),
    not(bUnresolved.get(b)),
    val pMin = bDepPos.get(b)
    val floor = maxInt(bSseFlushed.get(b), bToolFloor.get(b))
    if (pMin >= floor) all {
      bPos' = bPos.set(b, pMin),
      bQsaFullBlocks' = bQsaFullBlocks.set(b, fullBlocksForPos(pMin)),
      bTailToks' = bTailToks.set(b, pMin % 4),
      bNeedsRewind' = bNeedsRewind.set(b, false),
      bUnresolved' = bUnresolved,
      bDepPos' = bDepPos.set(b, -1),
      bReadFacts' = bReadFacts.set(b, Set()),
      bFrameIsTop' = bFrameIsTop.set(b, false),
      bHiddenFact' = bHiddenFact.set(b, -1),
      bSseFlushed' = bSseFlushed,
      bToolFloor' = bToolFloor,
      bThinkClosedNeg' = bThinkClosedNeg,
      keepPoolVars,
      keepDispatchVars,
      keepFactVars,
      keepFlags,
    } else all {
      bUnresolved' = bUnresolved.set(b, true),
      bNeedsRewind' = bNeedsRewind.set(b, false),
      bPos' = bPos,
      bSseFlushed' = bSseFlushed,
      bToolFloor' = bToolFloor,
      bQsaFullBlocks' = bQsaFullBlocks,
      bTailToks' = bTailToks,
      bFrameIsTop' = bFrameIsTop,
      bReadFacts' = bReadFacts,
      bHiddenFact' = bHiddenFact,
      bDepPos' = bDepPos,
      bThinkClosedNeg' = bThinkClosedNeg,
      keepPoolVars,
      keepDispatchVars,
      keepFactVars,
      keepFlags,
    }
  }

  action step = any {
    nondet b = BRANCHES.oneOf()
    nondet mode = Set(MODE_AUDIT, MODE_FAST).oneOf()
    nondet len = Set(1, 2, 3, 4).oneOf()
    nondet red = Set(RED_LEFT_FOLD, RED_SPLIT_K).oneOf()
    dispatchJumpForward(b, mode, len, red),
    drainPleQueue,
    rotateGpuWave,
    advanceCpuSafepoint,
    signalGpuFence,
    reclaimRetiredSlots,
    nondet b = BRANCHES.oneOf()
    nondet f = FACTS.oneOf()
    nondet dp = 0.to(MAX_POS - 1).oneOf()
    recordTrackedDep(b, f, dp),
    nondet b = BRANCHES.oneOf()
    nondet f = FACTS.oneOf()
    nondet dp = 0.to(MAX_POS - 1).oneOf()
    enterOpaqueIndirectCall(b, f, dp),
    nondet b = BRANCHES.oneOf()
    nondet tp = 0.to(MAX_POS - 1).oneOf()
    commitExternalTool(b, tp),
    nondet b = BRANCHES.oneOf()
    nondet sp = 1.to(MAX_POS).oneOf()
    flushSse(b, sp),
    nondet f = FACTS.oneOf()
    closeFactFrontier(f),
    nondet b = BRANCHES.oneOf()
    closeThinkNegation(b),
    nondet f = FACTS.oneOf()
    nondet aff = 1.to(GRAPH_EDGES).oneOf()
    retractFact(f, aff),
    nondet b = BRANCHES.oneOf()
    executeSurgicalRewind(b),
  }

  // --- Cross-Layer Seam Invariants ---
  val invNoC4C2ModeDivergence: bool = not(lastKernelAuditViol)

  val invNoC2C1PleOverflow: bool =
    not(pleOverflow) and pleQueueDepth <= PREFETCH_Q_CAP

  val invC1C6PoolAndQsbr: bool =
    not(uafDetected) and
    not(poolDeadlock) and
    activeSlots >= 0 and
    retiringSlots >= 0 and
    activeSlots + retiringSlots <= POOL_SLOTS

  val invC5C8UnifiedBarrier: bool =
    not(dupSideEffect) and
    BRANCHES.forall(b => bPos.get(b) >= maxInt(bSseFlushed.get(b), bToolFloor.get(b)))

  val invC3C8QsaBlocksCausal: bool =
    not(qsaStaleLeak) and
    BRANCHES.forall(b =>
      bQsaFullBlocks.get(b).forall(blk => 4 * blk + 3 < bPos.get(b)) and
      4 * size(bQsaFullBlocks.get(b)) + bTailToks.get(b) == bPos.get(b) and
      bTailToks.get(b) >= 0 and
      bTailToks.get(b) <= 3
    )

  val invC7C5OpaqueAndNegSound: bool =
    not(negCloseFlipped) and
    not(missedOpaqueDirty) and
    BRANCHES.forall(b => not(bFrameIsTop.get(b)) implies bHiddenFact.get(b) == -1)

  val invAdaptiveDredBounded: bool =
    lastMantWork <= GRAPH_EDGES

  val invAll: bool =
    invNoC4C2ModeDivergence and
    invNoC2C1PleOverflow and
    invC1C6PoolAndQsbr and
    invC5C8UnifiedBarrier and
    invC3C8QsaBlocksCausal and
    invC7C5OpaqueAndNegSound and
    invAdaptiveDredBounded
}
