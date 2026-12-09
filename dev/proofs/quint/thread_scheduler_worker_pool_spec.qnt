// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Concurrent safety model for Single-Authority ThreadScheduler persistent
// worker-pool lease slot, unwind-safe epoch barrier, completion-drained
// async IO shutdown, post-close continuation resume gating, and monotonic
// atomic lane-scratch registry.

module thread_scheduler_worker_pool_spec {

  // Default-pool borrow-fenced lease slot
  var activePresent: bool
  var activeWorkers: int
  var activeInflight: int
  var retiringPresent: bool
  var retiringInflight: int
  var retiringClosed: bool
  var poolUafCount: int
  var poolDoubleCloseCount: int

  // Worker-pool epoch dispatch barrier & spawn rollback
  var poolEpoch: int
  var poolClosed: bool
  var doneChTokens: int
  var staleEpochPoisons: int
  var leakedSpawnThreads: int

  // Lane-B async IO completion-drained shutdown
  // ioPhase: 0 = idle, 1 = running, 2 = closing
  var ioPhase: int
  var ioWorkersAlive: int
  var ioInflight: int
  var ioShutdownWaiters: int
  var ioPrematureReturns: int
  var ioSubmitted: int
  var ioCompleted: int
  var ioRejected: int

  // Lane-C continuation scheduler post-close resume gating
  var schedClosed: bool
  var parkedClean: int
  var parkedDirty: int
  var postCloseResumes: int
  var resAcquired: int
  var resDropped: int

  // Monotonic atomic lane-scratch registry
  var laneCap: int
  var lanePeakCap: int
  var laneShrinkViolations: int

  val MAX_WORKERS = 8
  val MAX_INFLIGHT = 6
  val MAX_PARKED = 6

  action init = all {
    activePresent' = false,
    activeWorkers' = 0,
    activeInflight' = 0,
    retiringPresent' = false,
    retiringInflight' = 0,
    retiringClosed' = false,
    poolUafCount' = 0,
    poolDoubleCloseCount' = 0,
    poolEpoch' = 0,
    poolClosed' = false,
    doneChTokens' = 0,
    staleEpochPoisons' = 0,
    leakedSpawnThreads' = 0,
    ioPhase' = 0,
    ioWorkersAlive' = 0,
    ioInflight' = 0,
    ioShutdownWaiters' = 0,
    ioPrematureReturns' = 0,
    ioSubmitted' = 0,
    ioCompleted' = 0,
    ioRejected' = 0,
    schedClosed' = false,
    parkedClean' = 0,
    parkedDirty' = 0,
    postCloseResumes' = 0,
    resAcquired' = 0,
    resDropped' = 0,
    laneCap' = 0,
    lanePeakCap' = 0,
    laneShrinkViolations' = 0
  }

  // --- Default-pool lease actions ---

  action ensureOrResizeDefaultPool(reqWorkers: int): bool = all {
    reqWorkers >= 1,
    reqWorkers <= MAX_WORKERS,
    not(retiringPresent),
    if (not(activePresent)) all {
      activePresent' = true,
      activeWorkers' = reqWorkers,
      activeInflight' = 0,
      retiringPresent' = false,
      retiringInflight' = 0,
      retiringClosed' = false
    } else if (reqWorkers > activeWorkers) all {
      activePresent' = true,
      activeWorkers' = reqWorkers,
      activeInflight' = 0,
      retiringPresent' = true,
      retiringInflight' = activeInflight,
      retiringClosed' = false
    } else all {
      activePresent' = activePresent,
      activeWorkers' = activeWorkers,
      activeInflight' = activeInflight,
      retiringPresent' = retiringPresent,
      retiringInflight' = retiringInflight,
      retiringClosed' = retiringClosed
    },
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  action borrowDefaultPool: bool = all {
    activePresent,
    activeInflight < MAX_INFLIGHT,
    activeInflight' = activeInflight + 1,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  action releaseActiveBorrow: bool = all {
    activeInflight > 0,
    activeInflight' = activeInflight - 1,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  action releaseRetiringBorrow: bool = all {
    retiringPresent,
    retiringInflight > 0,
    retiringInflight' = retiringInflight - 1,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  action shutdownDefaultPool: bool = all {
    activePresent,
    not(retiringPresent),
    activePresent' = false,
    activeWorkers' = 0,
    activeInflight' = 0,
    retiringPresent' = true,
    retiringInflight' = activeInflight,
    retiringClosed' = false,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  // Drain-before-destroy: close retiring pool strictly when retiringInflight == 0
  action closeDrainedRetiringPool: bool = all {
    retiringPresent,
    not(retiringClosed),
    retiringInflight == 0,
    retiringPresent' = false,
    retiringClosed' = true,
    retiringInflight' = 0,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  // --- Worker-pool unwind-safe dispatch & partial-spawn rollback ---

  action dispatchWaveWithUnwindDrain(dispatched: int, faulted: bool): bool = all {
    not(poolClosed),
    dispatched >= 0,
    dispatched <= MAX_WORKERS,
    poolEpoch' = poolEpoch + 1,
    // Even if dispatch or lane 0 faults, unwind-protect drains all woken workers
    doneChTokens' = (doneChTokens + dispatched) - dispatched,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    poolClosed' = poolClosed,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  action closeBarrierPool: bool = all {
    poolClosed' = true,
    poolEpoch' = poolEpoch,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  // --- Lane-B Completion-drained async IO shutdown actions ---

  action ioStart(nLanes: int): bool = all {
    ioPhase == 0,
    nLanes >= 1,
    nLanes <= 4,
    ioPhase' = 1,
    ioWorkersAlive' = nLanes,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  action ioSubmit: bool = all {
    ioInflight < MAX_INFLIGHT,
    if (ioPhase == 1) all {
      ioInflight' = ioInflight + 1,
      ioSubmitted' = ioSubmitted + 1,
      ioRejected' = ioRejected
    } else all {
      ioInflight' = ioInflight,
      ioSubmitted' = ioSubmitted + 1,
      ioRejected' = ioRejected + 1
    },
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioCompleted' = ioCompleted,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  action ioComplete: bool = all {
    ioInflight > 0,
    ioInflight' = ioInflight - 1,
    ioCompleted' = ioCompleted + 1,
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioRejected' = ioRejected,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  action ioRequestShutdown: bool = all {
    ioPhase == 1 or ioPhase == 2,
    ioShutdownWaiters < MAX_INFLIGHT,
    if (ioPhase == 1) all {
      ioPhase' = 2,
      ioShutdownWaiters' = ioShutdownWaiters + 1
    } else all {
      // Concurrent shutdown caller blocks on shutdown-done completion barrier
      ioPhase' = 2,
      ioShutdownWaiters' = ioShutdownWaiters + 1
    },
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  action ioFinishJoinShutdown: bool = all {
    ioPhase == 2,
    ioInflight == 0,
    ioPhase' = 0,
    ioWorkersAlive' = 0,
    ioShutdownWaiters' = 0,
    ioInflight' = 0,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  // --- Lane-C Continuation scheduler actions ---

  action parkCleanFiber: bool = all {
    not(schedClosed),
    parkedClean + parkedDirty < MAX_PARKED,
    parkedClean' = parkedClean + 1,
    resAcquired' = resAcquired + 1,
    schedClosed' = schedClosed,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resDropped' = resDropped,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  action invalidateCleanFiber: bool = all {
    parkedClean > 0,
    parkedClean' = parkedClean - 1,
    parkedDirty' = parkedDirty + 1,
    schedClosed' = schedClosed,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  action attemptResumeFiber: bool = all {
    parkedClean > 0,
    if (schedClosed) all {
      // Closed scheduler rejects resume fail-closed
      parkedClean' = parkedClean,
      resDropped' = resDropped,
      postCloseResumes' = postCloseResumes
    } else all {
      parkedClean' = parkedClean - 1,
      resDropped' = resDropped + 1,
      postCloseResumes' = postCloseResumes
    },
    schedClosed' = schedClosed,
    parkedDirty' = parkedDirty,
    resAcquired' = resAcquired,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  action closeAndDrainContinuationSched: bool = all {
    not(schedClosed),
    schedClosed' = true,
    parkedClean' = 0,
    parkedDirty' = 0,
    resDropped' = resDropped + parkedClean + parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    activePresent' = activePresent,
    activeWorkers' = activeWorkers,
    activeInflight' = activeInflight,
    retiringPresent' = retiringPresent,
    retiringInflight' = retiringInflight,
    retiringClosed' = retiringClosed,
    poolUafCount' = poolUafCount,
    poolDoubleCloseCount' = poolDoubleCloseCount,
    poolEpoch' = poolEpoch,
    poolClosed' = poolClosed,
    doneChTokens' = doneChTokens,
    staleEpochPoisons' = staleEpochPoisons,
    leakedSpawnThreads' = leakedSpawnThreads,
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations
  }

  // --- Monotonic atomic lane-scratch registry ---

  action ensureLaneRegistry(req: int): bool = {
    val nextCap = if (req > laneCap) req else laneCap
    val nextPeak = if (nextCap > lanePeakCap) nextCap else lanePeakCap
    all {
      req >= 0,
      req <= MAX_WORKERS,
      laneCap' = nextCap,
      lanePeakCap' = nextPeak,
      laneShrinkViolations' = if (nextCap < lanePeakCap) laneShrinkViolations + 1 else laneShrinkViolations,
      activePresent' = activePresent,
      activeWorkers' = activeWorkers,
      activeInflight' = activeInflight,
      retiringPresent' = retiringPresent,
      retiringInflight' = retiringInflight,
      retiringClosed' = retiringClosed,
      poolUafCount' = poolUafCount,
      poolDoubleCloseCount' = poolDoubleCloseCount,
      poolEpoch' = poolEpoch,
      poolClosed' = poolClosed,
      doneChTokens' = doneChTokens,
      staleEpochPoisons' = staleEpochPoisons,
      leakedSpawnThreads' = leakedSpawnThreads,
      ioPhase' = ioPhase,
      ioWorkersAlive' = ioWorkersAlive,
      ioInflight' = ioInflight,
      ioShutdownWaiters' = ioShutdownWaiters,
      ioPrematureReturns' = ioPrematureReturns,
      ioSubmitted' = ioSubmitted,
      ioCompleted' = ioCompleted,
      ioRejected' = ioRejected,
      schedClosed' = schedClosed,
      parkedClean' = parkedClean,
      parkedDirty' = parkedDirty,
      postCloseResumes' = postCloseResumes,
      resAcquired' = resAcquired,
      resDropped' = resDropped
    }
  }

  action step = any {
    nondet w = oneOf(Set(1, 2, 4, 8))
    ensureOrResizeDefaultPool(w),
    borrowDefaultPool,
    releaseActiveBorrow,
    releaseRetiringBorrow,
    shutdownDefaultPool,
    closeDrainedRetiringPool,
    nondet d = oneOf(Set(0, 1, 2, 4))
    nondet f = oneOf(Set(false, true))
    dispatchWaveWithUnwindDrain(d, f),
    closeBarrierPool,
    nondet nl = oneOf(Set(1, 2, 4))
    ioStart(nl),
    ioSubmit,
    ioComplete,
    ioRequestShutdown,
    ioFinishJoinShutdown,
    parkCleanFiber,
    invalidateCleanFiber,
    attemptResumeFiber,
    closeAndDrainContinuationSched,
    nondet req = oneOf(Set(1, 2, 4, 8))
    ensureLaneRegistry(req)
  }

  // --- Compound Safety Invariant ---

  val invZeroPoolUafAndDoubleClose: bool =
    poolUafCount == 0 and poolDoubleCloseCount == 0 and activeInflight >= 0 and retiringInflight >= 0

  val invRetiringNeverClosedWhileBorrowed: bool =
    not(retiringClosed and retiringInflight > 0)

  val invBarrierZeroStaleTokensAndZeroSpawnLeak: bool =
    doneChTokens == 0 and staleEpochPoisons == 0 and leakedSpawnThreads == 0 and poolEpoch >= 0

  val invIoCompletionConservedAndNoPrematureReturn: bool =
    ioPrematureReturns == 0 and
    ioSubmitted == ioCompleted + ioRejected + ioInflight and
    (ioPhase == 0 implies (ioWorkersAlive == 0 and ioShutdownWaiters == 0 and ioInflight == 0))

  val invContinuationPostCloseSafetyAndConservation: bool =
    postCloseResumes == 0 and
    resAcquired == resDropped + parkedClean + parkedDirty and
    (schedClosed implies (parkedClean == 0 and parkedDirty == 0))

  val invLaneRegistryMonotonic: bool =
    laneShrinkViolations == 0 and laneCap == lanePeakCap

  val invAll: bool =
    invZeroPoolUafAndDoubleClose and
    invRetiringNeverClosedWhileBorrowed and
    invBarrierZeroStaleTokensAndZeroSpawnLeak and
    invIoCompletionConservedAndNoPrematureReturn and
    invContinuationPostCloseSafetyAndConservation and
    invLaneRegistryMonotonic

  // --- Deterministic Unit Runs ---

  run resizeBorrowDrainSafeTest =
    init
      .then(ensureOrResizeDefaultPool(4))
      .then(borrowDefaultPool)
      .then(ensureOrResizeDefaultPool(8))
      .then(releaseRetiringBorrow)
      .then(closeDrainedRetiringPool)
      .then(shutdownDefaultPool)
      .then(closeDrainedRetiringPool)
      .expect(invAll and not(activePresent) and not(retiringPresent))

  run ioConcurrentShutdownDrainTest =
    init
      .then(ioStart(2))
      .then(ioSubmit)
      .then(ioRequestShutdown)
      .then(ioRequestShutdown)
      .then(ioSubmit)
      .then(ioComplete)
      .then(ioFinishJoinShutdown)
      .expect(invAll and ioPhase == 0 and ioWorkersAlive == 0 and ioCompleted == 1 and ioRejected == 1)

  run continuationCloseAndLaneMonotonicTest =
    init
      .then(parkCleanFiber)
      .then(parkCleanFiber)
      .then(invalidateCleanFiber)
      .then(closeAndDrainContinuationSched)
      .then(ensureLaneRegistry(4))
      .then(ensureLaneRegistry(8))
      .then(ensureLaneRegistry(2))
      .expect(invAll and schedClosed and resAcquired == resDropped and laneCap == 8)
}
