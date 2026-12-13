// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Concurrent safety model for Single-Authority ThreadScheduler completion-drained
// async IO shutdown, post-close continuation resume gating, and monotonic
// atomic lane-scratch registry.

module async_io_and_continuation_sched_spec {

  // Lane-B async IO completion-drained shutdown (0=idle, 1=running, 2=closing)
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

  action keepIo = all {
    ioPhase' = ioPhase,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioShutdownWaiters' = ioShutdownWaiters,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
  }

  action keepSched = all {
    schedClosed' = schedClosed,
    parkedClean' = parkedClean,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
  }

  action keepLane = all {
    laneCap' = laneCap,
    lanePeakCap' = lanePeakCap,
    laneShrinkViolations' = laneShrinkViolations,
  }

  action init = all {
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
    laneShrinkViolations' = 0,
  }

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
    keepSched,
    keepLane,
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
    keepSched,
    keepLane,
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
    keepSched,
    keepLane,
  }

  action ioRequestShutdown: bool = all {
    ioPhase == 1 or ioPhase == 2,
    ioShutdownWaiters < MAX_INFLIGHT,
    ioPhase' = 2,
    ioShutdownWaiters' = ioShutdownWaiters + 1,
    ioWorkersAlive' = ioWorkersAlive,
    ioInflight' = ioInflight,
    ioPrematureReturns' = ioPrematureReturns,
    ioSubmitted' = ioSubmitted,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    keepSched,
    keepLane,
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
    keepSched,
    keepLane,
  }

  action parkCleanFiber: bool = all {
    not(schedClosed),
    parkedClean + parkedDirty < MAX_PARKED,
    parkedClean' = parkedClean + 1,
    resAcquired' = resAcquired + 1,
    schedClosed' = schedClosed,
    parkedDirty' = parkedDirty,
    postCloseResumes' = postCloseResumes,
    resDropped' = resDropped,
    keepIo,
    keepLane,
  }

  action invalidateCleanFiber: bool = all {
    parkedClean > 0,
    parkedClean' = parkedClean - 1,
    parkedDirty' = parkedDirty + 1,
    schedClosed' = schedClosed,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    keepIo,
    keepLane,
  }

  action attemptResumeFiber: bool = all {
    parkedClean > 0,
    if (schedClosed) all {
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
    keepIo,
    keepLane,
  }

  action closeAndDrainContinuationSched: bool = all {
    not(schedClosed),
    schedClosed' = true,
    parkedClean' = 0,
    parkedDirty' = 0,
    resDropped' = resDropped + parkedClean + parkedDirty,
    postCloseResumes' = postCloseResumes,
    resAcquired' = resAcquired,
    keepIo,
    keepLane,
  }

  action ensureLaneRegistry(req: int): bool = {
    val nextCap = if (req > laneCap) req else laneCap
    val nextPeak = if (nextCap > lanePeakCap) nextCap else lanePeakCap
    all {
      req >= 0,
      req <= MAX_WORKERS,
      laneCap' = nextCap,
      lanePeakCap' = nextPeak,
      laneShrinkViolations' = if (nextCap < lanePeakCap) laneShrinkViolations + 1 else laneShrinkViolations,
      keepIo,
      keepSched,
    }
  }

  action step = any {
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
    ensureLaneRegistry(req),
  }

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
    invIoCompletionConservedAndNoPrematureReturn and
    invContinuationPostCloseSafetyAndConservation and
    invLaneRegistryMonotonic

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
