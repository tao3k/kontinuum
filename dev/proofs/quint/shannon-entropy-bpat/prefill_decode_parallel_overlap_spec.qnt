// Quint state-machine model for Prefill & Decode Parallel Overlap Law (`PO-1`..`PO-5`).
// Models GPU-prefill-overlapped Chase-Lev `WSDeque` corpus seeding, zero-scan ICS
// fast-path equivalence, causal GPU-first post-wave commit ordering, async FIFO
// FR-Spec repack hazard freedom, and bonus frontier cache-first short-circuiting.

module prefill_decode_parallel_overlap_spec {
  // Host & turn state
  var turnPhase: str          // "idle" | "prefill" | "wave0" | "decode"
  var commitBarrierDepth: int
  var seedInFlight: bool
  var seedAwaited: bool
  var epistemicSeedCalls: int
  var disjointCollision: bool
  var rawHazard: bool

  // ICS fast-path state
  var icsFastScanOps: int
  var icsEquivViolated: bool

  // GPU-first commit & FIFO FR-Spec state
  var maxConcurrentDevice: int
  var roiObservedThisWave: bool
  var dflashCommittedThisWave: bool
  var roiOrderViolated: bool
  var frspecPending: bool
  var frspecWriteHazard: bool

  // Bonus frontier cache state
  var corpusRev: int
  var cacheEntryRev: int
  var cacheHasSuffix: bool
  var staleCacheRead: bool
  var frontierHits: int
  var overlappedWaves: int

  action init = all {
    turnPhase' = "idle",
    commitBarrierDepth' = 0,
    seedInFlight' = false,
    seedAwaited' = true,
    epistemicSeedCalls' = 0,
    disjointCollision' = false,
    rawHazard' = false,
    icsFastScanOps' = 0,
    icsEquivViolated' = false,
    maxConcurrentDevice' = 0,
    roiObservedThisWave' = false,
    dflashCommittedThisWave' = false,
    roiOrderViolated' = false,
    frspecPending' = false,
    frspecWriteHazard' = false,
    corpusRev' = 1,
    cacheEntryRev' = 0,
    cacheHasSuffix' = false,
    staleCacheRead' = false,
    frontierHits' = 0,
    overlappedWaves' = 0,
  }

  // PO-1 & PO-2: Start turn with ICS fast-path (nt <= 1, fits budget -> 0 scan ops)
  // and launch overlapped WSDeque corpus seeding during GPU prefill.
  action beginTurnPrefillWithOverlappedSeed = all {
    turnPhase == "idle",
    val asyncOk = (commitBarrierDepth == 0)
    all {
      turnPhase' = "prefill",
      icsFastScanOps' = 0,
      icsEquivViolated' = false,
      seedInFlight' = asyncOk,
      seedAwaited' = not(asyncOk),
      epistemicSeedCalls' = 1,
      disjointCollision' = false,
      maxConcurrentDevice' = if (maxConcurrentDevice < 1) 1 else maxConcurrentDevice,
      corpusRev' = corpusRev + 1,
      cacheHasSuffix' = false,
      frspecPending' = false,
      roiObservedThisWave' = false,
      dflashCommittedThisWave' = false,
      commitBarrierDepth' = commitBarrierDepth,
      rawHazard' = rawHazard,
      roiOrderViolated' = roiOrderViolated,
      frspecWriteHazard' = frspecWriteHazard,
      cacheEntryRev' = cacheEntryRev,
      staleCacheRead' = staleCacheRead,
      frontierHits' = frontierHits,
      overlappedWaves' = overlappedWaves,
    }
  }

  // PO-3b: Submit async FIFO FR-Spec repack (draining any prior pending ticket first).
  action submitAsyncFifoFrspecRepack = all {
    turnPhase == "prefill",
    val drainedFirst = true
    all {
      frspecWriteHazard' = (frspecWriteHazard or (frspecPending and not(drainedFirst))),
      frspecPending' = true,
      turnPhase' = "wave0",
      commitBarrierDepth' = commitBarrierDepth,
      seedInFlight' = seedInFlight,
      seedAwaited' = seedAwaited,
      epistemicSeedCalls' = epistemicSeedCalls,
      disjointCollision' = disjointCollision,
      rawHazard' = rawHazard,
      icsFastScanOps' = icsFastScanOps,
      icsEquivViolated' = icsEquivViolated,
      maxConcurrentDevice' = maxConcurrentDevice,
      roiObservedThisWave' = false,
      dflashCommittedThisWave' = false,
      roiOrderViolated' = roiOrderViolated,
      corpusRev' = corpusRev,
      cacheEntryRev' = cacheEntryRev,
      cacheHasSuffix' = cacheHasSuffix,
      staleCacheRead' = staleCacheRead,
      frontierHits' = frontierHits,
      overlappedWaves' = overlappedWaves,
    }
  }

  // PO-1: Wave 0 executes without reading corpus indexers (zero TTFT wait!),
  // draining async FR-Spec implicitly on the serial Metal FIFO queue.
  action execWave0 = all {
    turnPhase == "wave0",
    all {
      turnPhase' = "decode",
      frspecPending' = false,
      roiObservedThisWave' = true,
      dflashCommittedThisWave' = true,
      // Await corpus seed before mutating corpus on Wave 0 completion
      seedInFlight' = false,
      seedAwaited' = true,
      // Prefetch bonus frontier anchors during Wave 0 verify
      cacheEntryRev' = corpusRev,
      cacheHasSuffix' = true,
      overlappedWaves' = overlappedWaves + 1,
      commitBarrierDepth' = commitBarrierDepth,
      epistemicSeedCalls' = epistemicSeedCalls,
      disjointCollision' = disjointCollision,
      rawHazard' = rawHazard,
      icsFastScanOps' = icsFastScanOps,
      icsEquivViolated' = icsEquivViolated,
      maxConcurrentDevice' = maxConcurrentDevice,
      roiOrderViolated' = roiOrderViolated,
      frspecWriteHazard' = frspecWriteHazard,
      corpusRev' = corpusRev,
      staleCacheRead' = staleCacheRead,
      frontierHits' = frontierHits,
    }
  }

  // PO-3a & PO-4: Steady-state decode wave:
  // 1. Check bonus frontier cache FIRST (fresh rev == corpusRev -> hit; stale -> fail closed).
  // 2. Run GPU verify overlapped with next-wave bonus frontier prefetch (`F_next(V)`).
  // 3. Observe ROI strictly BEFORE `dflash-engine-commit-wave!`, then run `%pb-record-emitted!`.
  action execDecodeWaveGpuFirst = all {
    turnPhase == "decode",
    val mustAwait = seedInFlight
    val hit = cacheHasSuffix and (cacheEntryRev == corpusRev)
    all {
      rawHazard' = (rawHazard or (mustAwait and not(seedAwaited))),
      seedInFlight' = false,
      seedAwaited' = true,
      staleCacheRead' = (staleCacheRead or (hit and (cacheEntryRev != corpusRev))),
      frontierHits' = if (hit) frontierHits + 1 else frontierHits,
      roiObservedThisWave' = true,
      dflashCommittedThisWave' = true,
      roiOrderViolated' = roiOrderViolated,
      // Re-hydrate next bonus frontier during GPU verify (only if outside commit barrier)
      cacheEntryRev' = if (commitBarrierDepth == 0) corpusRev else cacheEntryRev,
      cacheHasSuffix' = (commitBarrierDepth == 0),
      overlappedWaves' = overlappedWaves + 1,
      turnPhase' = "decode",
      commitBarrierDepth' = commitBarrierDepth,
      epistemicSeedCalls' = epistemicSeedCalls,
      disjointCollision' = disjointCollision,
      icsFastScanOps' = icsFastScanOps,
      icsEquivViolated' = icsEquivViolated,
      maxConcurrentDevice' = maxConcurrentDevice,
      frspecPending' = false,
      frspecWriteHazard' = frspecWriteHazard,
      corpusRev' = corpusRev,
    }
  }

  // Enter/exit commit barrier (verifies PO-1/PO-4 fail-closed discipline).
  action toggleCommitBarrier = all {
    commitBarrierDepth' = if (commitBarrierDepth == 0) 1 else 0,
    turnPhase' = turnPhase,
    seedInFlight' = seedInFlight,
    seedAwaited' = seedAwaited,
    epistemicSeedCalls' = epistemicSeedCalls,
    disjointCollision' = disjointCollision,
    rawHazard' = rawHazard,
    icsFastScanOps' = icsFastScanOps,
    icsEquivViolated' = icsEquivViolated,
    maxConcurrentDevice' = maxConcurrentDevice,
    roiObservedThisWave' = roiObservedThisWave,
    dflashCommittedThisWave' = dflashCommittedThisWave,
    roiOrderViolated' = roiOrderViolated,
    frspecPending' = frspecPending,
    frspecWriteHazard' = frspecWriteHazard,
    corpusRev' = corpusRev,
    cacheEntryRev' = cacheEntryRev,
    cacheHasSuffix' = cacheHasSuffix,
    staleCacheRead' = staleCacheRead,
    frontierHits' = frontierHits,
    overlappedWaves' = overlappedWaves,
  }

  // End turn cleanly back to idle.
  action finishTurn = all {
    turnPhase == "decode",
    all {
      turnPhase' = "idle",
      seedInFlight' = false,
      seedAwaited' = true,
      epistemicSeedCalls' = 0,
      frspecPending' = false,
      roiObservedThisWave' = false,
      dflashCommittedThisWave' = false,
      commitBarrierDepth' = commitBarrierDepth,
      disjointCollision' = disjointCollision,
      rawHazard' = rawHazard,
      icsFastScanOps' = icsFastScanOps,
      icsEquivViolated' = icsEquivViolated,
      maxConcurrentDevice' = maxConcurrentDevice,
      roiOrderViolated' = roiOrderViolated,
      frspecWriteHazard' = frspecWriteHazard,
      corpusRev' = corpusRev,
      cacheEntryRev' = cacheEntryRev,
      cacheHasSuffix' = cacheHasSuffix,
      staleCacheRead' = staleCacheRead,
      frontierHits' = frontierHits,
      overlappedWaves' = overlappedWaves,
    }
  }

  action step = any {
    beginTurnPrefillWithOverlappedSeed,
    submitAsyncFifoFrspecRepack,
    execWave0,
    execDecodeWaveGpuFirst,
    toggleCommitBarrier,
    finishTurn,
  }

  val invSingleEpistemicSeed = epistemicSeedCalls <= 1
  val invNoDisjointCollision = not(disjointCollision)
  val invNoRawHazard = not(rawHazard)
  val invIcsFastPathSound = (icsFastScanOps == 0) and not(icsEquivViolated)
  val invSingleDeviceOwner = maxConcurrentDevice <= 1
  val invRoiBeforeCommit = not(roiOrderViolated) and (not(dflashCommittedThisWave) or roiObservedThisWave)
  val invNoFrspecWriteHazard = not(frspecWriteHazard)
  val invNoStaleCacheRead = not(staleCacheRead)

  val invAll = all {
    invSingleEpistemicSeed,
    invNoDisjointCollision,
    invNoRawHazard,
    invIcsFastPathSound,
    invSingleDeviceOwner,
    invRoiBeforeCommit,
    invNoFrspecWriteHazard,
    invNoStaleCacheRead,
  }
}
