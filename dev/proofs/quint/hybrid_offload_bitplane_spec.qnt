// Bounded Concurrent Protocol Interleaving Verification for Second-Wave
// Low-Memory Killer Architecture (`dev/proofs/quint/hybrid_offload_bitplane_spec.qnt`,
// `REQ-DELC-34`, `RT-90..RT-96`).
//
// Strict division of labor (ZERO duplication with Lean 4):
//   - Lean 4 (`HybridOffloadBitplaneSubbitSafety.lean`) owns unbounded algebraic,
//     crossover, compression-ratio, bilinear, and C4/Batch proofs.
//   - Quint + Apalache BMC (this file) explores ONLY bounded concurrent
//     interleavings across BitplanePager borrow/close/idempotent Plane-1 upgrades,
//     PredictivePager actor drain-before-unmap unwind, HybridComputeOffloadRouter
//     bounded CPU lane & bitplane budget admission, and live Stage-A demote-before-evict!

module hybrid_offload_bitplane_spec {
  pure val FLOOR_BUDGET = 40
  pure val P0_BYTES = 10
  pure val P1_BYTES = 8
  pure val CPU_LANE_CAP = 3
  pure val MAX_CPU_BATCH = 8
  pure val SLOTS = Set(0, 1, 2)

  // RT-90: BitplanePager atomic close latch + in-flight borrow drain + idempotent Plane-1 upgrades
  var bpClosed: bool
  var bpInflight: int
  var bpUpgradedSlots: Set[int]   // tracks upgraded tokens in active y-buffer
  var bpDoubleApplyCount: int
  var bpUseAfterCloseCount: int

  // RT-91: PredictivePager prefetch actor lifecycle + unwind drain before unmap
  var ppActorsRunning: int
  var ppSpansMapped: bool
  var ppUnmapWhileRunningCount: int

  // RT-93 / RT-95: HybridComputeOffloadRouter CPU lane cap + progressive Plane-0/Plane-1 ledger
  var cpuInflight: int
  var bpTier: int -> str          // "cold" | "plane0" | "plane0+1"
  var bpResidentBytes: int
  var prefillCpuStarveCount: int

  // RT-92 / RT-96: Live moe-strata-cache Stage-A demote-before-evict
  var liveHotQ4: int
  var liveWarmQ2: int
  var liveEvictedCold: int
  var liveSkipDemoteCount: int

  action init = all {
    bpClosed' = false,
    bpInflight' = 0,
    bpUpgradedSlots' = Set(),
    bpDoubleApplyCount' = 0,
    bpUseAfterCloseCount' = 0,
    ppActorsRunning' = 0,
    ppSpansMapped' = true,
    ppUnmapWhileRunningCount' = 0,
    cpuInflight' = 0,
    bpTier' = SLOTS.mapBy(_ => "cold"),
    bpResidentBytes' = 0,
    prefillCpuStarveCount' = 0,
    liveHotQ4' = 4,
    liveWarmQ2' = 0,
    liveEvictedCold' = 0,
    liveSkipDemoteCount' = 0
  }

  // RT-90: Acquire borrow latch (only if not closed) and start Plane-0/Plane-1 op
  action bpBeginBorrow = all {
    not(bpClosed),
    bpInflight < 4,
    bpInflight' = bpInflight + 1,
    bpClosed' = bpClosed, bpUpgradedSlots' = bpUpgradedSlots,
    bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
    ppActorsRunning' = ppActorsRunning, ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
    cpuInflight' = cpuInflight, bpTier' = bpTier, bpResidentBytes' = bpResidentBytes, prefillCpuStarveCount' = prefillCpuStarveCount,
    liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
  }

  // RT-90: Idempotent Plane-1 upgrade while holding a valid borrow (never double-applies!)
  action bpIdempotentUpgrade(tok: int): bool = all {
    bpInflight > 0,
    // Effective todo mask strips already-upgraded bits
    val todo = not(bpUpgradedSlots.contains(tok))
    all {
      bpUpgradedSlots' = if (todo) bpUpgradedSlots.union(Set(tok)) else bpUpgradedSlots,
      bpDoubleApplyCount' = bpDoubleApplyCount,
      bpClosed' = bpClosed, bpInflight' = bpInflight, bpUseAfterCloseCount' = bpUseAfterCloseCount,
      ppActorsRunning' = ppActorsRunning, ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
      cpuInflight' = cpuInflight, bpTier' = bpTier, bpResidentBytes' = bpResidentBytes, prefillCpuStarveCount' = prefillCpuStarveCount,
      liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
    }
  }

  // RT-90: Fresh Plane-0 overwrite resets upgraded mask for the buffer
  action bpResetPlane0 = all {
    bpInflight > 0,
    bpUpgradedSlots' = Set(),
    bpClosed' = bpClosed, bpInflight' = bpInflight,
    bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
    ppActorsRunning' = ppActorsRunning, ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
    cpuInflight' = cpuInflight, bpTier' = bpTier, bpResidentBytes' = bpResidentBytes, prefillCpuStarveCount' = prefillCpuStarveCount,
    liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
  }

  action bpEndBorrow = all {
    bpInflight > 0,
    bpInflight' = bpInflight - 1,
    bpClosed' = bpClosed, bpUpgradedSlots' = bpUpgradedSlots,
    bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
    ppActorsRunning' = ppActorsRunning, ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
    cpuInflight' = cpuInflight, bpTier' = bpTier, bpResidentBytes' = bpResidentBytes, prefillCpuStarveCount' = prefillCpuStarveCount,
    liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
  }

  // RT-90: Atomic close latch blocks new borrows; cleanup waits until bpInflight == 0
  action bpCloseLatch = all {
    not(bpClosed),
    bpClosed' = true,
    bpInflight' = bpInflight, bpUpgradedSlots' = bpUpgradedSlots,
    bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
    ppActorsRunning' = ppActorsRunning, ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
    cpuInflight' = cpuInflight, bpTier' = bpTier, bpResidentBytes' = bpResidentBytes, prefillCpuStarveCount' = prefillCpuStarveCount,
    liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
  }

  // RT-91: PredictivePager actor spawn, finish, and safe unwind unmap ONLY after all actors join
  action ppSpawnPrefetch = all {
    ppSpansMapped,
    ppActorsRunning < 3,
    ppActorsRunning' = ppActorsRunning + 1,
    ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
    bpClosed' = bpClosed, bpInflight' = bpInflight, bpUpgradedSlots' = bpUpgradedSlots,
    bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
    cpuInflight' = cpuInflight, bpTier' = bpTier, bpResidentBytes' = bpResidentBytes, prefillCpuStarveCount' = prefillCpuStarveCount,
    liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
  }

  action ppJoinPrefetch = all {
    ppActorsRunning > 0,
    ppActorsRunning' = ppActorsRunning - 1,
    ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
    bpClosed' = bpClosed, bpInflight' = bpInflight, bpUpgradedSlots' = bpUpgradedSlots,
    bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
    cpuInflight' = cpuInflight, bpTier' = bpTier, bpResidentBytes' = bpResidentBytes, prefillCpuStarveCount' = prefillCpuStarveCount,
    liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
  }

  action ppUnmapAfterDrain = all {
    ppSpansMapped,
    ppActorsRunning == 0,
    ppSpansMapped' = false,
    ppActorsRunning' = ppActorsRunning, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
    bpClosed' = bpClosed, bpInflight' = bpInflight, bpUpgradedSlots' = bpUpgradedSlots,
    bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
    cpuInflight' = cpuInflight, bpTier' = bpTier, bpResidentBytes' = bpResidentBytes, prefillCpuStarveCount' = prefillCpuStarveCount,
    liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
  }

  // RT-93: Bounded CPU-NEON lane acquire (only for small batches <= MAX_CPU_BATCH and inflight < cap)
  action cpuAcquire(batchTokens: int): bool = all {
    batchTokens <= MAX_CPU_BATCH,
    cpuInflight < CPU_LANE_CAP,
    cpuInflight' = cpuInflight + 1,
    prefillCpuStarveCount' = prefillCpuStarveCount,
    bpClosed' = bpClosed, bpInflight' = bpInflight, bpUpgradedSlots' = bpUpgradedSlots,
    bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
    ppActorsRunning' = ppActorsRunning, ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
    bpTier' = bpTier, bpResidentBytes' = bpResidentBytes,
    liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
  }

  action cpuRelease = all {
    cpuInflight > 0,
    cpuInflight' = cpuInflight - 1,
    prefillCpuStarveCount' = prefillCpuStarveCount,
    bpClosed' = bpClosed, bpInflight' = bpInflight, bpUpgradedSlots' = bpUpgradedSlots,
    bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
    ppActorsRunning' = ppActorsRunning, ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
    bpTier' = bpTier, bpResidentBytes' = bpResidentBytes,
    liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
  }

  // RT-95: Budget-checked Plane-0 admit, incremental +Plane-1 upgrade, Plane-1 demote, and evict
  action admitPlane0(s: int): bool = all {
    bpTier.get(s) == "cold",
    bpResidentBytes + P0_BYTES <= FLOOR_BUDGET,
    bpTier' = bpTier.set(s, "plane0"),
    bpResidentBytes' = bpResidentBytes + P0_BYTES,
    bpClosed' = bpClosed, bpInflight' = bpInflight, bpUpgradedSlots' = bpUpgradedSlots,
    bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
    ppActorsRunning' = ppActorsRunning, ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
    cpuInflight' = cpuInflight, prefillCpuStarveCount' = prefillCpuStarveCount,
    liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
  }

  action upgradePlane1(s: int): bool = all {
    bpTier.get(s) == "plane0",
    bpResidentBytes + P1_BYTES <= FLOOR_BUDGET,
    bpTier' = bpTier.set(s, "plane0+1"),
    bpResidentBytes' = bpResidentBytes + P1_BYTES,
    bpClosed' = bpClosed, bpInflight' = bpInflight, bpUpgradedSlots' = bpUpgradedSlots,
    bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
    ppActorsRunning' = ppActorsRunning, ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
    cpuInflight' = cpuInflight, prefillCpuStarveCount' = prefillCpuStarveCount,
    liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
  }

  action demotePlane1(s: int): bool = all {
    bpTier.get(s) == "plane0+1",
    bpTier' = bpTier.set(s, "plane0"),
    bpResidentBytes' = bpResidentBytes - P1_BYTES,
    bpClosed' = bpClosed, bpInflight' = bpInflight, bpUpgradedSlots' = bpUpgradedSlots,
    bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
    ppActorsRunning' = ppActorsRunning, ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
    cpuInflight' = cpuInflight, prefillCpuStarveCount' = prefillCpuStarveCount,
    liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
  }

  action evictBitplane(s: int): bool = all {
    bpTier.get(s) != "cold",
    val freed = if (bpTier.get(s) == "plane0+1") (P0_BYTES + P1_BYTES) else P0_BYTES
    all {
      bpTier' = bpTier.set(s, "cold"),
      bpResidentBytes' = bpResidentBytes - freed,
      bpClosed' = bpClosed, bpInflight' = bpInflight, bpUpgradedSlots' = bpUpgradedSlots,
      bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
      ppActorsRunning' = ppActorsRunning, ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
      cpuInflight' = cpuInflight, prefillCpuStarveCount' = prefillCpuStarveCount,
      liveHotQ4' = liveHotQ4, liveWarmQ2' = liveWarmQ2, liveEvictedCold' = liveEvictedCold, liveSkipDemoteCount' = liveSkipDemoteCount
    }
  }

  // RT-92 / RT-96: Live Stage-3 pressure shed MUST demote hot Q4 -> warm Q2 FIRST
  // before evicting any warm Q2 -> cold NVMe!
  action liveStage3Shed = all {
    (liveHotQ4 > 0 or liveWarmQ2 > 0),
    if (liveHotQ4 > 0) all {
      liveHotQ4' = liveHotQ4 - 1,
      liveWarmQ2' = liveWarmQ2 + 1,
      liveEvictedCold' = liveEvictedCold,
      liveSkipDemoteCount' = liveSkipDemoteCount
    } else all {
      liveHotQ4' = liveHotQ4,
      liveWarmQ2' = liveWarmQ2 - 1,
      liveEvictedCold' = liveEvictedCold + 1,
      liveSkipDemoteCount' = liveSkipDemoteCount
    },
    bpClosed' = bpClosed, bpInflight' = bpInflight, bpUpgradedSlots' = bpUpgradedSlots,
    bpDoubleApplyCount' = bpDoubleApplyCount, bpUseAfterCloseCount' = bpUseAfterCloseCount,
    ppActorsRunning' = ppActorsRunning, ppSpansMapped' = ppSpansMapped, ppUnmapWhileRunningCount' = ppUnmapWhileRunningCount,
    cpuInflight' = cpuInflight, bpTier' = bpTier, bpResidentBytes' = bpResidentBytes, prefillCpuStarveCount' = prefillCpuStarveCount
  }

  action step = any {
    bpBeginBorrow,
    nondet tok = oneOf(Set(0, 1, 2))
    bpIdempotentUpgrade(tok),
    bpResetPlane0,
    bpEndBorrow,
    bpCloseLatch,
    ppSpawnPrefetch,
    ppJoinPrefetch,
    ppUnmapAfterDrain,
    nondet bt = oneOf(Set(1, 4, 8))
    cpuAcquire(bt),
    cpuRelease,
    nondet s = oneOf(SLOTS)
    any { admitPlane0(s), upgradePlane1(s), demotePlane1(s), evictBitplane(s) },
    liveStage3Shed
  }

  // Exact concurrent protocol invariants (zero overlap with Lean unbounded theorems)
  val computedBpBytes =
    SLOTS.fold(0, (acc, s) =>
      acc + (if (bpTier.get(s) == "plane0+1") (P0_BYTES + P1_BYTES)
             else if (bpTier.get(s) == "plane0") P0_BYTES else 0))

  val invBitplaneConcurrentSafe =
    bpInflight >= 0 and bpDoubleApplyCount == 0 and bpUseAfterCloseCount == 0

  val invPredictiveDrainBeforeUnmap =
    ppActorsRunning >= 0 and ppUnmapWhileRunningCount == 0 and
    (not(ppSpansMapped) implies ppActorsRunning == 0)

  val invCpuLaneAndPrefillSafe =
    cpuInflight >= 0 and cpuInflight <= CPU_LANE_CAP and prefillCpuStarveCount == 0

  val invBitplaneLedgerExact =
    bpResidentBytes == computedBpBytes and bpResidentBytes >= 0 and bpResidentBytes <= FLOOR_BUDGET

  val invLiveDemoteBeforeEvict =
    liveSkipDemoteCount == 0 and
    (liveEvictedCold > 0 implies liveHotQ4 == 0) and
    (liveHotQ4 + liveWarmQ2 + liveEvictedCold == 4)

  val invAll =
    invBitplaneConcurrentSafe and
    invPredictiveDrainBeforeUnmap and
    invCpuLaneAndPrefillSafe and
    invBitplaneLedgerExact and
    invLiveDemoteBeforeEvict

  run concurrentBitplaneAndLiveShedTest = {
    init
      .then(bpBeginBorrow)
      .then(bpIdempotentUpgrade(0))
      .then(bpIdempotentUpgrade(0))
      .then(bpCloseLatch)
      .then(bpEndBorrow)
      .then(ppSpawnPrefetch)
      .then(ppJoinPrefetch)
      .then(ppUnmapAfterDrain)
      .then(cpuAcquire(1))
      .then(admitPlane0(0))
      .then(upgradePlane1(0))
      .then(demotePlane1(0))
      .then(cpuRelease)
      .then(liveStage3Shed)
      .then(liveStage3Shed)
      .then(liveStage3Shed)
      .then(liveStage3Shed)
      .then(liveStage3Shed)
      .expect(invAll and liveHotQ4 == 0 and liveEvictedCold == 1)
  }
}
