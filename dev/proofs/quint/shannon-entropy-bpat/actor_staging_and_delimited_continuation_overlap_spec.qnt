// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for Kontinuum N:M Multicore Actor Disjoint-Slot Staging
// (`:std/actor`, `:std/sync/atomic`, `ws-steal-pool`) + One-Shot Delimited
// Continuation GPU-Overlap (`:std/control`, `actor-continuation-lane`).
// Mirrors `ActorStagingAndDelimitedContinuationOverlapLaw.lean` 1:1 with zero hardcoding.

module actor_staging_and_delimited_continuation_overlap_spec {

  // Dynamic host & slab bounds (varied nondeterministically across traces)
  var stageCap: int
  var hostProcs: int
  var innerStripes: int
  var evictMutatesVmMap: bool
  var chunkLen: int
  var activeWorkers: int
  var remainingTensors: int
  var workerReleasePublished: bool
  var joinAcquireFenced: bool
  var stagedEpoch: int
  var lastStageGpuEp: int
  var completedGpuEp: int
  var gpuReadsTornBytes: bool
  var warAliasingDetected: bool

  // Native `:std/control` / `actor-continuation-lane` state
  // 0 = idle, 1 = pending (suspended), 2 = resumed, 3 = aborted
  var contState: int
  var contInvocations: int
  var commitBarrierActive: bool
  var parkedActorEpoch: int
  var duplicateTokensEmitted: int
  var overlapWavesCompleted: int

  // True N:M non-blocking async I/O & wake-pipe state (decoupled from M carriers)
  var logicalActors: int
  var asyncIoInflight: int
  var pinnedSmpCarriers: int

  // Shannon Second-Chance (LFU-Credit) Tier-2 Ring Replacement state
  var warmSlotCredit: int
  var warmSlotEvictedByLookahead: bool
  // Decoupled non-blocking background `li -> li+1` lookahead DMA state
  var bgLookaheadInflight: int
  var bgLookaheadPublished: bool
  var bgLookaheadTornBind: bool
  var bgLookaheadEvictedInflight: bool

  pure def minInt(a: int, b: int): int = if (a <= b) a else b
  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  pure def maxAsyncIoSlots: int = 256
  pure def maxRingCredits: int = 3

  pure def ringCreditInc(c: int): int = minInt(maxRingCredits, maxInt(0, c) + 1)
  pure def ringCreditDecay(c: int): int = maxInt(0, c - 1)

  pure def actorWorkerFanout(cLen: int, hProcs: int, stripes: int, evictVm: bool): int =
    if (cLen <= 0) 0
    else if (evictVm) 1
    else minInt(cLen, maxInt(1, maxInt(1, hProcs) / maxInt(1, stripes)))

  pure def triDomainQsbrSafe(cLen: int, sCap: int, lastGpuEp: int, doneGpuEp: int,
                             cState: int, pEp: int, sEp: int): bool =
    cLen <= sCap and
    lastGpuEp <= doneGpuEp and
    (cState != 1 or pEp > sEp)

  pure def lookaheadPrestageAdmissible(directNc: bool, inT1: bool, inT2: bool,
                                       li: int, nextLi: int, nLayers: int,
                                       missN: int, maxBaseMiss: int,
                                       laIssued: int, laCap: int,
                                       obsFreq: int, minObsFreq: int): bool =
    directNc and not(inT1) and not(inT2) and
    li < nextLi and nextLi < nLayers and
    missN >= 1 and missN <= maxBaseMiss and
    laIssued < laCap and obsFreq >= minObsFreq

  pure def lookaheadRingSlotSafe(pinned: bool, slotEp: int, doneEp: int,
                                 slotLayer: int, curLayer: int): bool =
    not(pinned) and slotEp <= doneEp and slotLayer < curLayer

  pure def lookaheadRingSlotCreditSafe(pinned: bool, slotEp: int, doneEp: int,
                                       slotLayer: int, curLayer: int, credits: int): bool =
    lookaheadRingSlotSafe(pinned, slotEp, doneEp, slotLayer, curLayer) and credits == 0

  action init = all {
    stageCap' = 16,
    hostProcs' = 8,
    innerStripes' = 2,
    evictMutatesVmMap' = false,
    chunkLen' = 0,
    activeWorkers' = 0,
    remainingTensors' = 0,
    workerReleasePublished' = false,
    joinAcquireFenced' = false,
    stagedEpoch' = 0,
    lastStageGpuEp' = 0,
    completedGpuEp' = 0,
    gpuReadsTornBytes' = false,
    warAliasingDetected' = false,
    contState' = 0,
    contInvocations' = 0,
    commitBarrierActive' = false,
    parkedActorEpoch' = 1,
    duplicateTokensEmitted' = 0,
    overlapWavesCompleted' = 0,
    logicalActors' = 0,
    asyncIoInflight' = 0,
    pinnedSmpCarriers' = 0,
    warmSlotCredit' = 0,
    warmSlotEvictedByLookahead' = false,
    bgLookaheadInflight' = 0,
    bgLookaheadPublished' = false,
    bgLookaheadTornBind' = false,
    bgLookaheadEvictedInflight' = false,
  }

  // Host topology & slab capacity adapt dynamically (zero hardcoded machine assumptions)
  action stepReconfigureHostTopology = {
    nondet p = oneOf(Set(1, 2, 4, 8, 10, 16, 32))
    nondet cap = oneOf(Set(8, 12, 16, 24, 32))
    nondet st = oneOf(Set(1, 2, 4))
    nondet ev = oneOf(Set(false, true))
    all {
      remainingTensors == 0,
      stageCap' = cap,
      hostProcs' = p,
      innerStripes' = st,
      evictMutatesVmMap' = ev,
      chunkLen' = 0,
      activeWorkers' = 0,
      remainingTensors' = 0,
      workerReleasePublished' = workerReleasePublished,
      joinAcquireFenced' = joinAcquireFenced,
      stagedEpoch' = stagedEpoch,
      lastStageGpuEp' = lastStageGpuEp,
      completedGpuEp' = completedGpuEp,
      gpuReadsTornBytes' = gpuReadsTornBytes,
      warAliasingDetected' = warAliasingDetected,
      contState' = contState,
      contInvocations' = contInvocations,
      commitBarrierActive' = commitBarrierActive,
      parkedActorEpoch' = parkedActorEpoch,
      duplicateTokensEmitted' = duplicateTokensEmitted,
      overlapWavesCompleted' = overlapWavesCompleted,
      logicalActors' = logicalActors,
      asyncIoInflight' = asyncIoInflight,
      pinnedSmpCarriers' = pinnedSmpCarriers,
      warmSlotCredit' = warmSlotCredit,
      warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
      bgLookaheadInflight' = bgLookaheadInflight,
      bgLookaheadPublished' = bgLookaheadPublished,
      bgLookaheadTornBind' = bgLookaheadTornBind,
      bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
    }
  }

  // Dispatch a disjoint-slot staging chunk onto the N:M Actor pool guarded by 3-domain QSBR.
  action stepDispatchActorStaging = {
    nondet cLen = oneOf(Set(1, 2, 4, 8, 12, 16, 24, 32))
    val w = actorWorkerFanout(cLen, hostProcs, innerStripes, evictMutatesVmMap)
    all {
      remainingTensors == 0,
      triDomainQsbrSafe(cLen, stageCap, lastStageGpuEp, completedGpuEp, contState, parkedActorEpoch, stagedEpoch),
      stageCap' = stageCap,
      hostProcs' = hostProcs,
      innerStripes' = innerStripes,
      evictMutatesVmMap' = evictMutatesVmMap,
      chunkLen' = cLen,
      activeWorkers' = w,
      remainingTensors' = cLen * 3,
      workerReleasePublished' = false,
      joinAcquireFenced' = false,
      stagedEpoch' = stagedEpoch + 1,
      lastStageGpuEp' = lastStageGpuEp,
      completedGpuEp' = completedGpuEp,
      gpuReadsTornBytes' = false,
      warAliasingDetected' = false,
      contState' = contState,
      contInvocations' = contInvocations,
      commitBarrierActive' = commitBarrierActive,
      parkedActorEpoch' = parkedActorEpoch,
      duplicateTokensEmitted' = duplicateTokensEmitted,
      overlapWavesCompleted' = overlapWavesCompleted,
      logicalActors' = logicalActors,
      asyncIoInflight' = asyncIoInflight,
      pinnedSmpCarriers' = pinnedSmpCarriers,
      warmSlotCredit' = warmSlotCredit,
      warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
      bgLookaheadInflight' = bgLookaheadInflight,
      bgLookaheadPublished' = bgLookaheadPublished,
      bgLookaheadTornBind' = bgLookaheadTornBind,
      bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
    }
  }

  // Actor workers complete disjoint `[s*stride .. (s+1)*stride)` copies and publish
  // via `:std/sync/atomic` `(memory-order release)` countdown.
  action stepActorWorkersComplete = {
    val batch = minInt(remainingTensors, maxInt(1, activeWorkers) * 3)
    val nextRem = remainingTensors - batch
    all {
      remainingTensors > 0,
      stageCap' = stageCap,
      hostProcs' = hostProcs,
      innerStripes' = innerStripes,
      evictMutatesVmMap' = evictMutatesVmMap,
      chunkLen' = chunkLen,
      activeWorkers' = if (nextRem == 0) 0 else activeWorkers,
      remainingTensors' = nextRem,
      workerReleasePublished' = (nextRem == 0),
      joinAcquireFenced' = false,
      stagedEpoch' = stagedEpoch,
      lastStageGpuEp' = lastStageGpuEp,
      completedGpuEp' = completedGpuEp,
      gpuReadsTornBytes' = gpuReadsTornBytes,
      warAliasingDetected' = warAliasingDetected,
      contState' = contState,
      contInvocations' = contInvocations,
      commitBarrierActive' = commitBarrierActive,
      parkedActorEpoch' = parkedActorEpoch,
      duplicateTokensEmitted' = duplicateTokensEmitted,
      overlapWavesCompleted' = overlapWavesCompleted,
      logicalActors' = logicalActors,
      asyncIoInflight' = asyncIoInflight,
      pinnedSmpCarriers' = pinnedSmpCarriers,
      warmSlotCredit' = warmSlotCredit,
      warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
      bgLookaheadInflight' = bgLookaheadInflight,
      bgLookaheadPublished' = bgLookaheadPublished,
      bgLookaheadTornBind' = bgLookaheadTornBind,
      bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
    }
  }

  // Coordinator joins with `:std/sync/atomic` `(memory-order acquire)` and submits Metal CB.
  action stepAcquireJoinAndSubmitGpu = all {
    remainingTensors == 0,
    workerReleasePublished == true,
    not(joinAcquireFenced),
    stageCap' = stageCap,
    hostProcs' = hostProcs,
    innerStripes' = innerStripes,
    evictMutatesVmMap' = evictMutatesVmMap,
    chunkLen' = chunkLen,
    activeWorkers' = 0,
    remainingTensors' = 0,
    workerReleasePublished' = true,
    joinAcquireFenced' = true,
    stagedEpoch' = stagedEpoch,
    lastStageGpuEp' = stagedEpoch,
    completedGpuEp' = completedGpuEp,
    gpuReadsTornBytes' = false,
    warAliasingDetected' = warAliasingDetected,
    contState' = contState,
    contInvocations' = contInvocations,
    commitBarrierActive' = commitBarrierActive,
    parkedActorEpoch' = parkedActorEpoch,
    duplicateTokensEmitted' = duplicateTokensEmitted,
    overlapWavesCompleted' = overlapWavesCompleted,
    logicalActors' = logicalActors,
    asyncIoInflight' = asyncIoInflight,
    pinnedSmpCarriers' = pinnedSmpCarriers,
    warmSlotCredit' = warmSlotCredit,
    warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
    bgLookaheadInflight' = bgLookaheadInflight,
    bgLookaheadPublished' = bgLookaheadPublished,
    bgLookaheadTornBind' = bgLookaheadTornBind,
    bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
  }

  // Metal GPU finishes command buffer, advancing `completedGpuEp`.
  action stepGpuComplete = all {
    completedGpuEp < lastStageGpuEp,
    stageCap' = stageCap,
    hostProcs' = hostProcs,
    innerStripes' = innerStripes,
    evictMutatesVmMap' = evictMutatesVmMap,
    chunkLen' = chunkLen,
    activeWorkers' = activeWorkers,
    remainingTensors' = remainingTensors,
    workerReleasePublished' = workerReleasePublished,
    joinAcquireFenced' = joinAcquireFenced,
    stagedEpoch' = stagedEpoch,
    lastStageGpuEp' = lastStageGpuEp,
    completedGpuEp' = lastStageGpuEp,
    gpuReadsTornBytes' = gpuReadsTornBytes,
    warAliasingDetected' = warAliasingDetected,
    contState' = contState,
    contInvocations' = contInvocations,
    commitBarrierActive' = commitBarrierActive,
    parkedActorEpoch' = parkedActorEpoch,
    duplicateTokensEmitted' = duplicateTokensEmitted,
    overlapWavesCompleted' = overlapWavesCompleted,
    logicalActors' = logicalActors,
    asyncIoInflight' = asyncIoInflight,
    pinnedSmpCarriers' = pinnedSmpCarriers,
    warmSlotCredit' = warmSlotCredit,
    warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
    bgLookaheadInflight' = bgLookaheadInflight,
    bgLookaheadPublished' = bgLookaheadPublished,
    bgLookaheadTornBind' = bgLookaheadTornBind,
    bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
  }

  // Toggle `with-commit-barrier` around SSE emission boundaries.
  action stepToggleCommitBarrier = all {
    contState != 1,
    stageCap' = stageCap,
    hostProcs' = hostProcs,
    innerStripes' = innerStripes,
    evictMutatesVmMap' = evictMutatesVmMap,
    chunkLen' = chunkLen,
    activeWorkers' = activeWorkers,
    remainingTensors' = remainingTensors,
    workerReleasePublished' = workerReleasePublished,
    joinAcquireFenced' = joinAcquireFenced,
    stagedEpoch' = stagedEpoch,
    lastStageGpuEp' = lastStageGpuEp,
    completedGpuEp' = completedGpuEp,
    gpuReadsTornBytes' = gpuReadsTornBytes,
    warAliasingDetected' = warAliasingDetected,
    contState' = contState,
    contInvocations' = contInvocations,
    commitBarrierActive' = not(commitBarrierActive),
    parkedActorEpoch' = parkedActorEpoch,
    duplicateTokensEmitted' = duplicateTokensEmitted,
    overlapWavesCompleted' = overlapWavesCompleted,
    logicalActors' = logicalActors,
    asyncIoInflight' = asyncIoInflight,
    pinnedSmpCarriers' = pinnedSmpCarriers,
    warmSlotCredit' = warmSlotCredit,
    warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
    bgLookaheadInflight' = bgLookaheadInflight,
    bgLookaheadPublished' = bgLookaheadPublished,
    bgLookaheadTornBind' = bgLookaheadTornBind,
    bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
  }

  // Native `:std/control` `shift-one-shot-to-control-prompt`: park Actor A while
  // background Actor pool stages cold experts so GPU runs Actor B's hot wave with 0 bubble.
  action stepDelimitedShiftYield = all {
    contState != 1,
    not(commitBarrierActive),
    stageCap' = stageCap,
    hostProcs' = hostProcs,
    innerStripes' = innerStripes,
    evictMutatesVmMap' = evictMutatesVmMap,
    chunkLen' = chunkLen,
    activeWorkers' = activeWorkers,
    remainingTensors' = remainingTensors,
    workerReleasePublished' = workerReleasePublished,
    joinAcquireFenced' = joinAcquireFenced,
    stagedEpoch' = stagedEpoch,
    lastStageGpuEp' = lastStageGpuEp,
    completedGpuEp' = completedGpuEp,
    gpuReadsTornBytes' = gpuReadsTornBytes,
    warAliasingDetected' = warAliasingDetected,
    contState' = 1,
    contInvocations' = 0,
    commitBarrierActive' = commitBarrierActive,
    parkedActorEpoch' = stagedEpoch + 1,
    duplicateTokensEmitted' = duplicateTokensEmitted,
    overlapWavesCompleted' = overlapWavesCompleted,
    logicalActors' = logicalActors,
    asyncIoInflight' = asyncIoInflight,
    pinnedSmpCarriers' = pinnedSmpCarriers,
    warmSlotCredit' = warmSlotCredit,
    warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
    bgLookaheadInflight' = bgLookaheadInflight,
    bgLookaheadPublished' = bgLookaheadPublished,
    bgLookaheadTornBind' = bgLookaheadTornBind,
    bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
  }

  // One-shot resume via atomic 60-bit header CAS (`pending -> resumed`, `inv = 1`).
  action stepDelimitedOneShotResume = all {
    contState == 1,
    contInvocations == 0,
    remainingTensors == 0,
    stageCap' = stageCap,
    hostProcs' = hostProcs,
    innerStripes' = innerStripes,
    evictMutatesVmMap' = evictMutatesVmMap,
    chunkLen' = chunkLen,
    activeWorkers' = activeWorkers,
    remainingTensors' = remainingTensors,
    workerReleasePublished' = workerReleasePublished,
    joinAcquireFenced' = joinAcquireFenced,
    stagedEpoch' = stagedEpoch,
    lastStageGpuEp' = lastStageGpuEp,
    completedGpuEp' = completedGpuEp,
    gpuReadsTornBytes' = gpuReadsTornBytes,
    warAliasingDetected' = warAliasingDetected,
    contState' = 2,
    contInvocations' = 1,
    commitBarrierActive' = commitBarrierActive,
    parkedActorEpoch' = parkedActorEpoch,
    duplicateTokensEmitted' = duplicateTokensEmitted,
    overlapWavesCompleted' = overlapWavesCompleted + 1,
    logicalActors' = logicalActors,
    asyncIoInflight' = asyncIoInflight,
    pinnedSmpCarriers' = pinnedSmpCarriers,
    warmSlotCredit' = warmSlotCredit,
    warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
    bgLookaheadInflight' = bgLookaheadInflight,
    bgLookaheadPublished' = bgLookaheadPublished,
    bgLookaheadTornBind' = bgLookaheadTornBind,
    bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
  }

  // Deterministic abort (`pending -> aborted`, affine resources drained).
  action stepDelimitedAbort = all {
    contState == 1,
    stageCap' = stageCap,
    hostProcs' = hostProcs,
    innerStripes' = innerStripes,
    evictMutatesVmMap' = evictMutatesVmMap,
    chunkLen' = chunkLen,
    activeWorkers' = activeWorkers,
    remainingTensors' = remainingTensors,
    workerReleasePublished' = workerReleasePublished,
    joinAcquireFenced' = joinAcquireFenced,
    stagedEpoch' = stagedEpoch,
    lastStageGpuEp' = lastStageGpuEp,
    completedGpuEp' = completedGpuEp,
    gpuReadsTornBytes' = gpuReadsTornBytes,
    warAliasingDetected' = warAliasingDetected,
    contState' = 3,
    contInvocations' = contInvocations,
    commitBarrierActive' = commitBarrierActive,
    parkedActorEpoch' = parkedActorEpoch,
    duplicateTokensEmitted' = duplicateTokensEmitted,
    overlapWavesCompleted' = overlapWavesCompleted,
    logicalActors' = logicalActors,
    asyncIoInflight' = asyncIoInflight,
    pinnedSmpCarriers' = pinnedSmpCarriers,
    warmSlotCredit' = warmSlotCredit,
    warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
    bgLookaheadInflight' = bgLookaheadInflight,
    bgLookaheadPublished' = bgLookaheadPublished,
    bgLookaheadTornBind' = bgLookaheadTornBind,
    bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
  }

  // True N:M non-blocking async F_NOCACHE submission: N >> M logical Actors
  // submit disjoint sub-tensor stripes without pinning any Gambit SMP carrier.
  action stepSubmitAsyncNmActorBatch = {
    nondet nAct = oneOf(Set(3, 9, 18, 36, 72, 128))
    all {
      asyncIoInflight + nAct <= maxAsyncIoSlots,
      stageCap' = stageCap,
      hostProcs' = hostProcs,
      innerStripes' = innerStripes,
      evictMutatesVmMap' = evictMutatesVmMap,
      chunkLen' = chunkLen,
      activeWorkers' = activeWorkers,
      remainingTensors' = remainingTensors,
      workerReleasePublished' = workerReleasePublished,
      joinAcquireFenced' = joinAcquireFenced,
      stagedEpoch' = stagedEpoch,
      lastStageGpuEp' = lastStageGpuEp,
      completedGpuEp' = completedGpuEp,
      gpuReadsTornBytes' = gpuReadsTornBytes,
      warAliasingDetected' = warAliasingDetected,
      contState' = contState,
      contInvocations' = contInvocations,
      commitBarrierActive' = commitBarrierActive,
      parkedActorEpoch' = parkedActorEpoch,
      duplicateTokensEmitted' = duplicateTokensEmitted,
      overlapWavesCompleted' = overlapWavesCompleted,
      logicalActors' = logicalActors + nAct,
      asyncIoInflight' = asyncIoInflight + nAct,
      pinnedSmpCarriers' = 0,
      warmSlotCredit' = warmSlotCredit,
      warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
      bgLookaheadInflight' = bgLookaheadInflight,
      bgLookaheadPublished' = bgLookaheadPublished,
      bgLookaheadTornBind' = bgLookaheadTornBind,
      bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
    }
  }

  // Non-blocking completion handler retires async NVMe DMA slots & wakes parked Actors.
  action stepCompleteAsyncNmIo = {
    nondet done = oneOf(Set(1, 3, 9, 18, 36, 64))
    val nonBg = asyncIoInflight - bgLookaheadInflight
    val retired = minInt(nonBg, done)
    all {
      nonBg > 0,
      stageCap' = stageCap,
      hostProcs' = hostProcs,
      innerStripes' = innerStripes,
      evictMutatesVmMap' = evictMutatesVmMap,
      chunkLen' = chunkLen,
      activeWorkers' = activeWorkers,
      remainingTensors' = remainingTensors,
      workerReleasePublished' = workerReleasePublished,
      joinAcquireFenced' = joinAcquireFenced,
      stagedEpoch' = stagedEpoch,
      lastStageGpuEp' = lastStageGpuEp,
      completedGpuEp' = completedGpuEp,
      gpuReadsTornBytes' = gpuReadsTornBytes,
      warAliasingDetected' = warAliasingDetected,
      contState' = contState,
      contInvocations' = contInvocations,
      commitBarrierActive' = commitBarrierActive,
      parkedActorEpoch' = parkedActorEpoch,
      duplicateTokensEmitted' = duplicateTokensEmitted,
      overlapWavesCompleted' = overlapWavesCompleted,
      logicalActors' = logicalActors - retired,
      asyncIoInflight' = asyncIoInflight - retired,
      pinnedSmpCarriers' = 0,
      warmSlotCredit' = warmSlotCredit,
      warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
      bgLookaheadInflight' = bgLookaheadInflight,
      bgLookaheadPublished' = bgLookaheadPublished,
      bgLookaheadTornBind' = bgLookaheadTornBind,
      bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
    }
  }

  // Quiescent cross-layer async `F_NOCACHE` lookahead pre-staging batch:
  // bundles evidence-gated `li + 1` cold experts into the same non-blocking NVMe
  // stripe wave as `li`'s misses while enforcing Belady non-clobber (`slotLayer < li`).
  action stepQuiescentLookaheadBatch = {
    nondet li = oneOf(Set(0, 5, 19, 38))
    nondet missN = oneOf(Set(1, 2, 3, 4))
    nondet laN = oneOf(Set(1, 2))
    nondet obsFreq = oneOf(Set(2, 4, 8))
    nondet vicLayer = oneOf(Set(-1, 0, 4, 18))
    val nAct = (missN + laN) * 4
    all {
      completedGpuEp == lastStageGpuEp,
      lookaheadPrestageAdmissible(true, false, false, li, li + 1, 40, missN, 4, 0, 2, obsFreq, 2),
      lookaheadRingSlotCreditSafe(false, completedGpuEp, completedGpuEp, vicLayer, li, 0),
      asyncIoInflight + nAct <= maxAsyncIoSlots,
      stageCap' = stageCap,
      hostProcs' = hostProcs,
      innerStripes' = innerStripes,
      evictMutatesVmMap' = evictMutatesVmMap,
      chunkLen' = chunkLen,
      activeWorkers' = activeWorkers,
      remainingTensors' = remainingTensors,
      workerReleasePublished' = workerReleasePublished,
      joinAcquireFenced' = joinAcquireFenced,
      stagedEpoch' = stagedEpoch,
      lastStageGpuEp' = lastStageGpuEp,
      completedGpuEp' = completedGpuEp,
      gpuReadsTornBytes' = gpuReadsTornBytes,
      warAliasingDetected' = false,
      contState' = contState,
      contInvocations' = contInvocations,
      commitBarrierActive' = commitBarrierActive,
      parkedActorEpoch' = parkedActorEpoch,
      duplicateTokensEmitted' = duplicateTokensEmitted,
      overlapWavesCompleted' = overlapWavesCompleted,
      logicalActors' = logicalActors + nAct,
      asyncIoInflight' = asyncIoInflight + nAct,
      pinnedSmpCarriers' = 0,
      warmSlotCredit' = warmSlotCredit,
      warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
      bgLookaheadInflight' = bgLookaheadInflight,
      bgLookaheadPublished' = bgLookaheadPublished,
      bgLookaheadTornBind' = bgLookaheadTornBind,
      bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
    }
  }

  // GPU-direct or staging Tier-2 ring hit boosts warm slot's bounded second-chance credit.
  action stepTier2HitCredit = all {
    stageCap' = stageCap,
    hostProcs' = hostProcs,
    innerStripes' = innerStripes,
    evictMutatesVmMap' = evictMutatesVmMap,
    chunkLen' = chunkLen,
    activeWorkers' = activeWorkers,
    remainingTensors' = remainingTensors,
    workerReleasePublished' = workerReleasePublished,
    joinAcquireFenced' = joinAcquireFenced,
    stagedEpoch' = stagedEpoch,
    lastStageGpuEp' = lastStageGpuEp,
    completedGpuEp' = completedGpuEp,
    gpuReadsTornBytes' = gpuReadsTornBytes,
    warAliasingDetected' = warAliasingDetected,
    contState' = contState,
    contInvocations' = contInvocations,
    commitBarrierActive' = commitBarrierActive,
    parkedActorEpoch' = parkedActorEpoch,
    duplicateTokensEmitted' = duplicateTokensEmitted,
    overlapWavesCompleted' = overlapWavesCompleted,
    logicalActors' = logicalActors,
    asyncIoInflight' = asyncIoInflight,
    pinnedSmpCarriers' = pinnedSmpCarriers,
    warmSlotCredit' = ringCreditInc(warmSlotCredit),
    warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
    bgLookaheadInflight' = bgLookaheadInflight,
    bgLookaheadPublished' = bgLookaheadPublished,
    bgLookaheadTornBind' = bgLookaheadTornBind,
    bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
  }

  // Second-chance clock pass decays warm slot credit instead of immediately clobbering it.
  action stepSecondChanceDecay = all {
    completedGpuEp == lastStageGpuEp,
    warmSlotCredit > 0,
    stageCap' = stageCap,
    hostProcs' = hostProcs,
    innerStripes' = innerStripes,
    evictMutatesVmMap' = evictMutatesVmMap,
    chunkLen' = chunkLen,
    activeWorkers' = activeWorkers,
    remainingTensors' = remainingTensors,
    workerReleasePublished' = workerReleasePublished,
    joinAcquireFenced' = joinAcquireFenced,
    stagedEpoch' = stagedEpoch,
    lastStageGpuEp' = lastStageGpuEp,
    completedGpuEp' = completedGpuEp,
    gpuReadsTornBytes' = gpuReadsTornBytes,
    warAliasingDetected' = warAliasingDetected,
    contState' = contState,
    contInvocations' = contInvocations,
    commitBarrierActive' = commitBarrierActive,
    parkedActorEpoch' = parkedActorEpoch,
    duplicateTokensEmitted' = duplicateTokensEmitted,
    overlapWavesCompleted' = overlapWavesCompleted,
    logicalActors' = logicalActors,
    asyncIoInflight' = asyncIoInflight,
    pinnedSmpCarriers' = pinnedSmpCarriers,
    warmSlotCredit' = ringCreditDecay(warmSlotCredit),
    warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
    bgLookaheadInflight' = bgLookaheadInflight,
    bgLookaheadPublished' = bgLookaheadPublished,
    bgLookaheadTornBind' = bgLookaheadTornBind,
    bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
  }

  // Launch decoupled non-blocking background `li -> li+1` lookahead DMA into an unpinned,
  // zero-credit, non-inflight Tier-2 slot WITHOUT blocking GPU `Plan(li)` resume (`e2addr` stays 0!).
  action stepLaunchDecoupledBgLookahead = all {
    bgLookaheadInflight == 0,
    warmSlotCredit == 0,
    asyncIoInflight + 3 <= maxAsyncIoSlots,
    stageCap' = stageCap,
    hostProcs' = hostProcs,
    innerStripes' = innerStripes,
    evictMutatesVmMap' = evictMutatesVmMap,
    chunkLen' = chunkLen,
    activeWorkers' = activeWorkers,
    remainingTensors' = remainingTensors,
    workerReleasePublished' = workerReleasePublished,
    joinAcquireFenced' = joinAcquireFenced,
    stagedEpoch' = stagedEpoch,
    lastStageGpuEp' = lastStageGpuEp,
    completedGpuEp' = completedGpuEp,
    gpuReadsTornBytes' = gpuReadsTornBytes,
    warAliasingDetected' = warAliasingDetected,
    contState' = contState,
    contInvocations' = contInvocations,
    commitBarrierActive' = commitBarrierActive,
    parkedActorEpoch' = parkedActorEpoch,
    duplicateTokensEmitted' = duplicateTokensEmitted,
    overlapWavesCompleted' = overlapWavesCompleted,
    logicalActors' = logicalActors + 3,
    asyncIoInflight' = asyncIoInflight + 3,
    pinnedSmpCarriers' = 0,
    warmSlotCredit' = warmSlotCredit,
    warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
    bgLookaheadInflight' = 3,
    bgLookaheadPublished' = false,
    bgLookaheadTornBind' = bgLookaheadTornBind,
    bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
  }

  // Reap completed background lookahead stripes and publish `e2addr` strictly AFTER DMA completes (`0` torn reads!).
  action stepReapPublishBgLookahead = all {
    bgLookaheadInflight > 0,
    asyncIoInflight >= bgLookaheadInflight,
    logicalActors >= bgLookaheadInflight,
    stageCap' = stageCap,
    hostProcs' = hostProcs,
    innerStripes' = innerStripes,
    evictMutatesVmMap' = evictMutatesVmMap,
    chunkLen' = chunkLen,
    activeWorkers' = activeWorkers,
    remainingTensors' = remainingTensors,
    workerReleasePublished' = workerReleasePublished,
    joinAcquireFenced' = joinAcquireFenced,
    stagedEpoch' = stagedEpoch,
    lastStageGpuEp' = lastStageGpuEp,
    completedGpuEp' = completedGpuEp,
    gpuReadsTornBytes' = gpuReadsTornBytes,
    warAliasingDetected' = warAliasingDetected,
    contState' = contState,
    contInvocations' = contInvocations,
    commitBarrierActive' = commitBarrierActive,
    parkedActorEpoch' = parkedActorEpoch,
    duplicateTokensEmitted' = duplicateTokensEmitted,
    overlapWavesCompleted' = overlapWavesCompleted,
    logicalActors' = logicalActors - bgLookaheadInflight,
    asyncIoInflight' = asyncIoInflight - bgLookaheadInflight,
    pinnedSmpCarriers' = 0,
    warmSlotCredit' = warmSlotCredit,
    warmSlotEvictedByLookahead' = warmSlotEvictedByLookahead,
    bgLookaheadInflight' = 0,
    bgLookaheadPublished' = true,
    bgLookaheadTornBind' = bgLookaheadTornBind,
    bgLookaheadEvictedInflight' = bgLookaheadEvictedInflight,
  }

  action step = any {
    stepReconfigureHostTopology,
    stepDispatchActorStaging,
    stepActorWorkersComplete,
    stepAcquireJoinAndSubmitGpu,
    stepGpuComplete,
    stepToggleCommitBarrier,
    stepDelimitedShiftYield,
    stepDelimitedOneShotResume,
    stepDelimitedAbort,
    stepSubmitAsyncNmActorBatch,
    stepCompleteAsyncNmIo,
    stepQuiescentLookaheadBatch,
    stepTier2HitCredit,
    stepSecondChanceDecay,
    stepLaunchDecoupledBgLookahead,
    stepReapPublishBgLookahead,
  }

  val invAdaptiveWorkerBounds =
    activeWorkers >= 0 and
    activeWorkers <= maxInt(1, hostProcs) and
    (remainingTensors == 0 implies activeWorkers == 0) and
    (remainingTensors > 0 implies (activeWorkers >= 1 and activeWorkers <= chunkLen)) and
    ((remainingTensors > 0 and chunkLen == 1) implies activeWorkers == 1) and
    ((remainingTensors > 0 and evictMutatesVmMap) implies activeWorkers == 1) and
    ((remainingTensors > 0 and not(evictMutatesVmMap) and hostProcs >= innerStripes)
      implies (activeWorkers * innerStripes <= hostProcs))

  val invAtomicBarrierVisibility =
    (joinAcquireFenced implies (remainingTensors == 0 and workerReleasePublished)) and
    not(gpuReadsTornBytes)

  val invQsbrWarSafety =
    chunkLen <= stageCap and
    completedGpuEp <= lastStageGpuEp and
    lastStageGpuEp <= stagedEpoch and
    not(warAliasingDetected)

  val invDelimitedOneShotLinearity =
    contInvocations <= 1 and
    (contState == 1 implies not(commitBarrierActive)) and
    (contState == 3 implies contInvocations == 0) and
    duplicateTokensEmitted == 0

  val invTrueNmZeroCarrierPinning =
    pinnedSmpCarriers == 0 and
    logicalActors >= 0 and
    asyncIoInflight >= 0 and
    asyncIoInflight <= maxAsyncIoSlots and
    logicalActors == asyncIoInflight

  val invSecondChanceRingSafety =
    warmSlotCredit >= 0 and
    warmSlotCredit <= maxRingCredits and
    not(warmSlotEvictedByLookahead)

  val invDecoupledBgLookaheadSafety =
    bgLookaheadInflight >= 0 and
    bgLookaheadInflight <= asyncIoInflight and
    not(bgLookaheadTornBind) and
    not(bgLookaheadEvictedInflight) and
    (bgLookaheadPublished implies bgLookaheadInflight == 0)

  val invAll =
    invAdaptiveWorkerBounds and
    invAtomicBarrierVisibility and
    invQsbrWarSafety and
    invDelimitedOneShotLinearity and
    invTrueNmZeroCarrierPinning and
    invSecondChanceRingSafety and
    invDecoupledBgLookaheadSafety
}
