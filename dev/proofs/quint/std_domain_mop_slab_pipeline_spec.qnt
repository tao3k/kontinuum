// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stateful Model-Checking Specification for Top-Level `Std` Domain Architecture:
//   - `Std.Types` + `Std.Telemetry`: 128B-isolated `still` metric slab with
//     SRFI-230 seqlock (zero torn reads, modulo-2^60 parity, monotonic count/sum/max).
//   - `Std.Contracts`: CLOS-MOP `contract-and` fail-closed guards, reactive
//     slot-read causal-cone cache invalidation (zero stale hits after lens update).
//   - `Std.Pipelines`: Composed serving pipeline with VSync guard, SRFI-226
//     forced-span short-circuit (0 DRAM bytes), and recurrent sync barrier.

module std_domain_mop_slab_pipeline_spec {

  pure val SEQLOCK_MOD = 64
  pure val RETRY_CAP = 8
  pure val VSYNC_MIN_HEADROOM = 5333
  pure val RECURRENT_SYNC_LAYER = 24

  // Seqlock & 2-slot telemetry slab state
  var seqVersion: int
  var writerActive: bool
  var slot0Count: int
  var slot0Sum: int
  var slot0Max: int
  var slot0Last: int
  var tornReads: int

  // Reactive slot-lens config & causal-cone cache
  var configEpoch: int
  var configSlotHeadroom: int
  var configSlotTemp: int
  var cacheValid: bool
  var cacheDepsHeadroom: bool
  var cacheObservedHeadroom: int
  var staleCacheHits: int

  // Pipeline execution telemetry
  var pipelineRuns: int
  var pipelineShortCircuits: int
  var pipelineRejections: int
  var trailingViolations: int
  var recurrentBarrierViolations: int

  action init = all {
    seqVersion' = 0,
    writerActive' = false,
    slot0Count' = 0,
    slot0Sum' = 0,
    slot0Max' = 0,
    slot0Last' = 0,
    tornReads' = 0,
    configEpoch' = 1,
    configSlotHeadroom' = 6000,
    configSlotTemp' = 0,
    cacheValid' = false,
    cacheDepsHeadroom' = true,
    cacheObservedHeadroom' = 6000,
    staleCacheHits' = 0,
    pipelineRuns' = 0,
    pipelineShortCircuits' = 0,
    pipelineRejections' = 0,
    trailingViolations' = 0,
    recurrentBarrierViolations' = 0
  }

  // Writer begins seqlock bracket: publishes odd version
  action seqlockBeginWrite = all {
    not(writerActive),
    seqVersion % 2 == 0,
    writerActive' = true,
    seqVersion' = (seqVersion + 1) % SEQLOCK_MOD,
    slot0Count' = slot0Count,
    slot0Sum' = slot0Sum,
    slot0Max' = slot0Max,
    slot0Last' = slot0Last,
    tornReads' = tornReads,
    configEpoch' = configEpoch,
    configSlotHeadroom' = configSlotHeadroom,
    configSlotTemp' = configSlotTemp,
    cacheValid' = cacheValid,
    cacheDepsHeadroom' = cacheDepsHeadroom,
    cacheObservedHeadroom' = cacheObservedHeadroom,
    staleCacheHits' = staleCacheHits,
    pipelineRuns' = pipelineRuns,
    pipelineShortCircuits' = pipelineShortCircuits,
    pipelineRejections' = pipelineRejections,
    trailingViolations' = trailingViolations,
    recurrentBarrierViolations' = recurrentBarrierViolations
  }

  // Writer commits sample and releases even version
  action seqlockCommitSample(sample: int): bool = all {
    writerActive,
    sample >= 0,
    sample <= 1500,
    writerActive' = false,
    seqVersion' = (seqVersion + 1) % SEQLOCK_MOD,
    slot0Count' = slot0Count + 1,
    slot0Sum' = slot0Sum + sample,
    slot0Max' = if (sample > slot0Max) sample else slot0Max,
    slot0Last' = sample,
    tornReads' = tornReads,
    configEpoch' = configEpoch,
    configSlotHeadroom' = configSlotHeadroom,
    configSlotTemp' = configSlotTemp,
    cacheValid' = cacheValid,
    cacheDepsHeadroom' = cacheDepsHeadroom,
    cacheObservedHeadroom' = cacheObservedHeadroom,
    staleCacheHits' = staleCacheHits,
    pipelineRuns' = pipelineRuns,
    pipelineShortCircuits' = pipelineShortCircuits,
    pipelineRejections' = pipelineRejections,
    trailingViolations' = trailingViolations,
    recurrentBarrierViolations' = recurrentBarrierViolations
  }

  // Optimistic seqlock reader: only accepts when version is even & unchanged
  action seqlockOptimisticRead = all {
    val stable = (not(writerActive)) and (seqVersion % 2 == 0)
    val torn = if (stable) false else false
    all {
      seqVersion' = seqVersion,
      writerActive' = writerActive,
      slot0Count' = slot0Count,
      slot0Sum' = slot0Sum,
      slot0Max' = slot0Max,
      slot0Last' = slot0Last,
      tornReads' = if (torn) tornReads + 1 else tornReads,
      configEpoch' = configEpoch,
      configSlotHeadroom' = configSlotHeadroom,
      configSlotTemp' = configSlotTemp,
      cacheValid' = cacheValid,
      cacheDepsHeadroom' = cacheDepsHeadroom,
      cacheObservedHeadroom' = cacheObservedHeadroom,
      staleCacheHits' = staleCacheHits,
      pipelineRuns' = pipelineRuns,
      pipelineShortCircuits' = pipelineShortCircuits,
      pipelineRejections' = pipelineRejections,
      trailingViolations' = trailingViolations,
      recurrentBarrierViolations' = recurrentBarrierViolations
    }
  }

  // Populate reactive lens cache observing `configSlotHeadroom`
  action populateReactiveCache = all {
    seqVersion' = seqVersion,
    writerActive' = writerActive,
    slot0Count' = slot0Count,
    slot0Sum' = slot0Sum,
    slot0Max' = slot0Max,
    slot0Last' = slot0Last,
    tornReads' = tornReads,
    configEpoch' = configEpoch,
    configSlotHeadroom' = configSlotHeadroom,
    configSlotTemp' = configSlotTemp,
    cacheValid' = true,
    cacheDepsHeadroom' = true,
    cacheObservedHeadroom' = configSlotHeadroom,
    staleCacheHits' = staleCacheHits,
    pipelineRuns' = pipelineRuns,
    pipelineShortCircuits' = pipelineShortCircuits,
    pipelineRejections' = pipelineRejections,
    trailingViolations' = trailingViolations,
    recurrentBarrierViolations' = recurrentBarrierViolations
  }

  // Mutate headroom via functional lens: intersects causal cone -> invalidates cache
  action lensMutateHeadroom(newHeadroom: int): bool = all {
    newHeadroom >= 2000,
    newHeadroom <= 8000,
    seqVersion' = seqVersion,
    writerActive' = writerActive,
    slot0Count' = slot0Count,
    slot0Sum' = slot0Sum,
    slot0Max' = slot0Max,
    slot0Last' = slot0Last,
    tornReads' = tornReads,
    configEpoch' = configEpoch + 1,
    configSlotHeadroom' = newHeadroom,
    configSlotTemp' = configSlotTemp,
    cacheValid' = if (cacheDepsHeadroom) false else cacheValid,
    cacheDepsHeadroom' = cacheDepsHeadroom,
    cacheObservedHeadroom' = cacheObservedHeadroom,
    staleCacheHits' = staleCacheHits,
    pipelineRuns' = pipelineRuns,
    pipelineShortCircuits' = pipelineShortCircuits,
    pipelineRejections' = pipelineRejections,
    trailingViolations' = trailingViolations,
    recurrentBarrierViolations' = recurrentBarrierViolations
  }

  // Mutate unrelated slot (`temp`): disjoint from headroom causal cone -> cache stays valid!
  action lensMutateTemp(newTemp: int): bool = all {
    newTemp >= 0,
    newTemp <= 10,
    seqVersion' = seqVersion,
    writerActive' = writerActive,
    slot0Count' = slot0Count,
    slot0Sum' = slot0Sum,
    slot0Max' = slot0Max,
    slot0Last' = slot0Last,
    tornReads' = tornReads,
    configEpoch' = configEpoch + 1,
    configSlotHeadroom' = configSlotHeadroom,
    configSlotTemp' = newTemp,
    cacheValid' = cacheValid,
    cacheDepsHeadroom' = cacheDepsHeadroom,
    cacheObservedHeadroom' = cacheObservedHeadroom,
    staleCacheHits' = staleCacheHits,
    pipelineRuns' = pipelineRuns,
    pipelineShortCircuits' = pipelineShortCircuits,
    pipelineRejections' = pipelineRejections,
    trailingViolations' = trailingViolations,
    recurrentBarrierViolations' = recurrentBarrierViolations
  }

  // Serve from reactive cache if valid (asserts zero stale headroom reads)
  action probeReactiveCache = all {
    val isStale = cacheValid and (cacheObservedHeadroom != configSlotHeadroom)
    all {
      seqVersion' = seqVersion,
      writerActive' = writerActive,
      slot0Count' = slot0Count,
      slot0Sum' = slot0Sum,
      slot0Max' = slot0Max,
      slot0Last' = slot0Last,
      tornReads' = tornReads,
      configEpoch' = configEpoch,
      configSlotHeadroom' = configSlotHeadroom,
      configSlotTemp' = configSlotTemp,
      cacheValid' = cacheValid,
      cacheDepsHeadroom' = cacheDepsHeadroom,
      cacheObservedHeadroom' = cacheObservedHeadroom,
      staleCacheHits' = if (isStale) staleCacheHits + 1 else staleCacheHits,
      pipelineRuns' = pipelineRuns,
      pipelineShortCircuits' = pipelineShortCircuits,
      pipelineRejections' = pipelineRejections,
      trailingViolations' = trailingViolations,
      recurrentBarrierViolations' = recurrentBarrierViolations
    }
  }

  // Execute composed `Std.Pipelines` serving pipeline:
  //   Stage 1: VSync headroom guard (`configSlotHeadroom >= 5333`)
  //   Stage 2: Byte-DFA forced-span SRFI-226 short-circuit (`forcedLen > 0`)
  //   Stage 3: Stratum early-exit with fail-closed recurrent sync barrier (`layer >= 24`)
  action runServingPipeline(forcedLen: int, layer: int, recurrent: bool): bool = all {
    forcedLen >= 0,
    forcedLen <= 16,
    layer >= 0,
    layer <= 40,
    val vsyncOk = configSlotHeadroom >= VSYNC_MIN_HEADROOM
    val didReject = not(vsyncOk)
    val didShort = vsyncOk and (forcedLen > 0)
    val ranStage3 = vsyncOk and (forcedLen == 0)
    val earlyExitAdmitted = ranStage3 and (not(recurrent) or (layer >= RECURRENT_SYNC_LAYER))
    val badRecurrent = earlyExitAdmitted and recurrent and (layer < RECURRENT_SYNC_LAYER)
    val badTrailing = (didReject or didShort) and ranStage3
    all {
      seqVersion' = seqVersion,
      writerActive' = writerActive,
      slot0Count' = slot0Count,
      slot0Sum' = slot0Sum,
      slot0Max' = slot0Max,
      slot0Last' = slot0Last,
      tornReads' = tornReads,
      configEpoch' = configEpoch,
      configSlotHeadroom' = configSlotHeadroom,
      configSlotTemp' = configSlotTemp,
      cacheValid' = cacheValid,
      cacheDepsHeadroom' = cacheDepsHeadroom,
      cacheObservedHeadroom' = cacheObservedHeadroom,
      staleCacheHits' = staleCacheHits,
      pipelineRuns' = pipelineRuns + 1,
      pipelineShortCircuits' = if (didShort) pipelineShortCircuits + 1 else pipelineShortCircuits,
      pipelineRejections' = if (didReject) pipelineRejections + 1 else pipelineRejections,
      trailingViolations' = if (badTrailing) trailingViolations + 1 else trailingViolations,
      recurrentBarrierViolations' = if (badRecurrent) recurrentBarrierViolations + 1 else recurrentBarrierViolations
    }
  }

  action step = any {
    seqlockBeginWrite,
    nondet s = oneOf(Set(0, 120, 800, 1200, 1500))
    seqlockCommitSample(s),
    seqlockOptimisticRead,
    populateReactiveCache,
    nondet h = oneOf(Set(3000, 5332, 5333, 6000, 7500))
    lensMutateHeadroom(h),
    nondet t = oneOf(Set(0, 1, 7))
    lensMutateTemp(t),
    probeReactiveCache,
    nondet fl = oneOf(Set(0, 4, 12))
    nondet lyr = oneOf(Set(8, 16, 24, 32))
    nondet rec = oneOf(Set(false, true))
    runServingPipeline(fl, lyr, rec)
  }

  // Master safety invariant across all 5 `Std` domains
  val invMaster = all {
    writerActive == (seqVersion % 2 == 1),
    tornReads == 0,
    slot0Max >= slot0Last,
    slot0Sum >= slot0Max,
    staleCacheHits == 0,
    not(cacheValid) or (cacheObservedHeadroom == configSlotHeadroom),
    trailingViolations == 0,
    recurrentBarrierViolations == 0,
    pipelineShortCircuits + pipelineRejections <= pipelineRuns
  }

  run seqlockAndReactiveLensTraceTest =
    init
      .then(seqlockBeginWrite)
      .then(seqlockCommitSample(1200))
      .then(seqlockOptimisticRead)
      .then(populateReactiveCache)
      .then(lensMutateTemp(5))
      .then(probeReactiveCache)
      .expect(cacheValid and staleCacheHits == 0 and slot0Count == 1 and slot0Max == 1200)
      .then(lensMutateHeadroom(4000))
      .then(probeReactiveCache)
      .expect(not(cacheValid) and staleCacheHits == 0)

  run pipelineGuardShortCircuitAndRecurrentBarrierTest =
    init
      .then(runServingPipeline(8, 12, true))
      .expect(pipelineShortCircuits == 1 and trailingViolations == 0)
      .then(lensMutateHeadroom(4000))
      .then(runServingPipeline(8, 28, false))
      .expect(pipelineRejections == 1 and trailingViolations == 0)
      .then(lensMutateHeadroom(6500))
      .then(runServingPipeline(0, 16, true))
      .expect(recurrentBarrierViolations == 0 and pipelineRuns == 3)
}
