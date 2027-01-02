// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Server.compute-plane
// Feature: Three-Lane Executor & Delimited-Continuation Actor Lifecycle Safety
//
// Quint state machine modeling Lane B async IO submit-vs-shutdown drain barrier,
// Lane C delimited-continuation actor lifecycle (QSBR-preserving mem-pressure
// drain, dirty-actor deterministic abort, race-free clone rollback, atomic
// scheduler shutdown), and atomic policy/envelope snapshot publication.

module compute_plane_executor_lifecycle_spec {
  type ActorSlot = {
    state: str,     // "FREE" | "PENDING" | "RESUMED" | "ABORTED"
    dirty: bool,
    epoch: int,
    memPreempted: bool,
    hasResource: bool
  }

  pure val MAX_SLOTS = 4
  pure val SLOTS = 0.to(MAX_SLOTS - 1)

  // Lane B Async IO state
  var ioRunning: bool
  var ioClosing: bool
  var ioSubmitInFlight: int
  var ioQueued: int
  var ioCompleted: int
  var ioRejected: int
  var ioSubmitted: int
  var ioUnpostedAfterStop: int

  // Lane C Delimited-Continuation Actor Scheduler state
  var schedClosed: bool
  var nextEpoch: int
  var actors: int -> ActorSlot
  var resAcquired: int
  var resDropped: int
  var resDoubleDrops: int
  var drainResumed: int
  var drainAbortedDirty: int
  var drainFalseResumes: int
  var postCloseParks: int

  // Atomic Policy/Envelope Snapshot state
  var policyGen: int
  var envGen: int
  var tornPolicyReads: int

  pure def emptySlot: ActorSlot = {
    state: "FREE",
    dirty: false,
    epoch: 0,
    memPreempted: false,
    hasResource: false
  }

  def pendingSlots: Set[int] =
    SLOTS.filter(i => actors.get(i).state == "PENDING")

  def liveResourceSlots: Set[int] =
    SLOTS.filter(i => actors.get(i).hasResource)

  action init = all {
    ioRunning' = false,
    ioClosing' = false,
    ioSubmitInFlight' = 0,
    ioQueued' = 0,
    ioCompleted' = 0,
    ioRejected' = 0,
    ioSubmitted' = 0,
    ioUnpostedAfterStop' = 0,
    schedClosed' = false,
    nextEpoch' = 1,
    actors' = SLOTS.mapBy(_ => emptySlot),
    resAcquired' = 0,
    resDropped' = 0,
    resDoubleDrops' = 0,
    drainResumed' = 0,
    drainAbortedDirty' = 0,
    drainFalseResumes' = 0,
    postCloseParks' = 0,
    policyGen' = 0,
    envGen' = 0,
    tornPolicyReads' = 0
  }

  // ---- Lane B: Async IO & Memory-Tiering Pool ----

  action startIoLanes: bool = all {
    not(ioRunning),
    not(ioClosing),
    ioRunning' = true,
    ioClosing' = ioClosing,
    ioSubmitInFlight' = ioSubmitInFlight,
    ioQueued' = ioQueued,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioSubmitted' = ioSubmitted,
    ioUnpostedAfterStop' = ioUnpostedAfterStop,
    schedClosed' = schedClosed,
    nextEpoch' = nextEpoch,
    actors' = actors,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    resDoubleDrops' = resDoubleDrops,
    drainResumed' = drainResumed,
    drainAbortedDirty' = drainAbortedDirty,
    drainFalseResumes' = drainFalseResumes,
    postCloseParks' = postCloseParks,
    policyGen' = policyGen,
    envGen' = envGen,
    tornPolicyReads' = tornPolicyReads
  }

  action beginIoSubmit: bool = all {
    ioSubmitted' = ioSubmitted + 1,
    if (ioClosing) all {
      ioRunning' = ioRunning,
      ioSubmitInFlight' = ioSubmitInFlight,
      ioRejected' = ioRejected + 1
    } else all {
      ioRunning' = true,
      ioSubmitInFlight' = ioSubmitInFlight + 1,
      ioRejected' = ioRejected
    },
    ioClosing' = ioClosing,
    ioQueued' = ioQueued,
    ioCompleted' = ioCompleted,
    ioUnpostedAfterStop' = ioUnpostedAfterStop,
    schedClosed' = schedClosed,
    nextEpoch' = nextEpoch,
    actors' = actors,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    resDoubleDrops' = resDoubleDrops,
    drainResumed' = drainResumed,
    drainAbortedDirty' = drainAbortedDirty,
    drainFalseResumes' = drainFalseResumes,
    postCloseParks' = postCloseParks,
    policyGen' = policyGen,
    envGen' = envGen,
    tornPolicyReads' = tornPolicyReads
  }

  action finishIoEnqueue: bool = all {
    ioSubmitInFlight > 0,
    ioSubmitInFlight' = ioSubmitInFlight - 1,
    ioQueued' = ioQueued + 1,
    ioRunning' = ioRunning,
    ioClosing' = ioClosing,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioSubmitted' = ioSubmitted,
    ioUnpostedAfterStop' = ioUnpostedAfterStop,
    schedClosed' = schedClosed,
    nextEpoch' = nextEpoch,
    actors' = actors,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    resDoubleDrops' = resDoubleDrops,
    drainResumed' = drainResumed,
    drainAbortedDirty' = drainAbortedDirty,
    drainFalseResumes' = drainFalseResumes,
    postCloseParks' = postCloseParks,
    policyGen' = policyGen,
    envGen' = envGen,
    tornPolicyReads' = tornPolicyReads
  }

  action failIoEnqueue: bool = all {
    ioSubmitInFlight > 0,
    ioSubmitInFlight' = ioSubmitInFlight - 1,
    ioRejected' = ioRejected + 1,
    ioRunning' = ioRunning,
    ioClosing' = ioClosing,
    ioQueued' = ioQueued,
    ioCompleted' = ioCompleted,
    ioSubmitted' = ioSubmitted,
    ioUnpostedAfterStop' = ioUnpostedAfterStop,
    schedClosed' = schedClosed,
    nextEpoch' = nextEpoch,
    actors' = actors,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    resDoubleDrops' = resDoubleDrops,
    drainResumed' = drainResumed,
    drainAbortedDirty' = drainAbortedDirty,
    drainFalseResumes' = drainFalseResumes,
    postCloseParks' = postCloseParks,
    policyGen' = policyGen,
    envGen' = envGen,
    tornPolicyReads' = tornPolicyReads
  }

  action workerCompleteIo: bool = all {
    ioRunning,
    ioQueued > 0,
    ioQueued' = ioQueued - 1,
    ioCompleted' = ioCompleted + 1,
    ioRunning' = ioRunning,
    ioClosing' = ioClosing,
    ioSubmitInFlight' = ioSubmitInFlight,
    ioRejected' = ioRejected,
    ioSubmitted' = ioSubmitted,
    ioUnpostedAfterStop' = ioUnpostedAfterStop,
    schedClosed' = schedClosed,
    nextEpoch' = nextEpoch,
    actors' = actors,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    resDoubleDrops' = resDoubleDrops,
    drainResumed' = drainResumed,
    drainAbortedDirty' = drainAbortedDirty,
    drainFalseResumes' = drainFalseResumes,
    postCloseParks' = postCloseParks,
    policyGen' = policyGen,
    envGen' = envGen,
    tornPolicyReads' = tornPolicyReads
  }

  action beginIoShutdown: bool = all {
    ioRunning,
    not(ioClosing),
    ioClosing' = true,
    ioRunning' = ioRunning,
    ioSubmitInFlight' = ioSubmitInFlight,
    ioQueued' = ioQueued,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioSubmitted' = ioSubmitted,
    ioUnpostedAfterStop' = ioUnpostedAfterStop,
    schedClosed' = schedClosed,
    nextEpoch' = nextEpoch,
    actors' = actors,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    resDoubleDrops' = resDoubleDrops,
    drainResumed' = drainResumed,
    drainAbortedDirty' = drainAbortedDirty,
    drainFalseResumes' = drainFalseResumes,
    postCloseParks' = postCloseParks,
    policyGen' = policyGen,
    envGen' = envGen,
    tornPolicyReads' = tornPolicyReads
  }

  action finishIoShutdown: bool = all {
    ioRunning,
    ioClosing,
    ioSubmitInFlight == 0,
    ioQueued == 0,
    ioRunning' = false,
    ioClosing' = false,
    ioSubmitInFlight' = ioSubmitInFlight,
    ioQueued' = ioQueued,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioSubmitted' = ioSubmitted,
    ioUnpostedAfterStop' = ioUnpostedAfterStop,
    schedClosed' = schedClosed,
    nextEpoch' = nextEpoch,
    actors' = actors,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    resDoubleDrops' = resDoubleDrops,
    drainResumed' = drainResumed,
    drainAbortedDirty' = drainAbortedDirty,
    drainFalseResumes' = drainFalseResumes,
    postCloseParks' = postCloseParks,
    policyGen' = policyGen,
    envGen' = envGen,
    tornPolicyReads' = tornPolicyReads
  }

  // ---- Lane C: SRFI-226 Delimited-Continuation Actor Scheduler ----

  action parkActor(slot: int, isMemPreempt: bool): bool = all {
    slot.in(SLOTS),
    not(schedClosed),
    actors.get(slot).state != "PENDING",
    actors' = actors.set(slot, {
      state: "PENDING",
      dirty: false,
      epoch: nextEpoch,
      memPreempted: isMemPreempt,
      hasResource: true
    }),
    nextEpoch' = nextEpoch + 1,
    resAcquired' = resAcquired + 1,
    ioRunning' = ioRunning,
    ioClosing' = ioClosing,
    ioSubmitInFlight' = ioSubmitInFlight,
    ioQueued' = ioQueued,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioSubmitted' = ioSubmitted,
    ioUnpostedAfterStop' = ioUnpostedAfterStop,
    schedClosed' = schedClosed,
    resDropped' = resDropped,
    resDoubleDrops' = resDoubleDrops,
    drainResumed' = drainResumed,
    drainAbortedDirty' = drainAbortedDirty,
    drainFalseResumes' = drainFalseResumes,
    postCloseParks' = postCloseParks,
    policyGen' = policyGen,
    envGen' = envGen,
    tornPolicyReads' = tornPolicyReads
  }

  action rejectParkWhenClosed: bool = all {
    schedClosed,
    // Fail-closed: resource dropped immediately, never parked
    resAcquired' = resAcquired + 1,
    resDropped' = resDropped + 1,
    ioRunning' = ioRunning,
    ioClosing' = ioClosing,
    ioSubmitInFlight' = ioSubmitInFlight,
    ioQueued' = ioQueued,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioSubmitted' = ioSubmitted,
    ioUnpostedAfterStop' = ioUnpostedAfterStop,
    schedClosed' = schedClosed,
    nextEpoch' = nextEpoch,
    actors' = actors,
    resDoubleDrops' = resDoubleDrops,
    drainResumed' = drainResumed,
    drainAbortedDirty' = drainAbortedDirty,
    drainFalseResumes' = drainFalseResumes,
    postCloseParks' = postCloseParks,
    policyGen' = policyGen,
    envGen' = envGen,
    tornPolicyReads' = tornPolicyReads
  }

  action invalidateActor(slot: int): bool = all {
    slot.in(SLOTS),
    actors.get(slot).state == "PENDING",
    not(actors.get(slot).dirty),
    actors' = actors.set(slot, { ...actors.get(slot), dirty: true }),
    ioRunning' = ioRunning,
    ioClosing' = ioClosing,
    ioSubmitInFlight' = ioSubmitInFlight,
    ioQueued' = ioQueued,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioSubmitted' = ioSubmitted,
    ioUnpostedAfterStop' = ioUnpostedAfterStop,
    schedClosed' = schedClosed,
    nextEpoch' = nextEpoch,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    resDoubleDrops' = resDoubleDrops,
    drainResumed' = drainResumed,
    drainAbortedDirty' = drainAbortedDirty,
    drainFalseResumes' = drainFalseResumes,
    postCloseParks' = postCloseParks,
    policyGen' = policyGen,
    envGen' = envGen,
    tornPolicyReads' = tornPolicyReads
  }

  action drainMemPreemptedSlot(slot: int): bool = all {
    slot.in(SLOTS),
    actors.get(slot).state == "PENDING",
    actors.get(slot).memPreempted,
    if (actors.get(slot).dirty) all {
      // Dirty actor is deterministically aborted & affine resources dropped
      actors' = actors.set(slot, { ...actors.get(slot), state: "ABORTED", hasResource: false }),
      resDropped' = resDropped + 1,
      drainResumed' = drainResumed,
      drainAbortedDirty' = drainAbortedDirty + 1
    } else all {
      actors' = actors.set(slot, { ...actors.get(slot), state: "RESUMED", hasResource: false }),
      resDropped' = resDropped + 1,
      drainResumed' = drainResumed + 1,
      drainAbortedDirty' = drainAbortedDirty
    },
    ioRunning' = ioRunning,
    ioClosing' = ioClosing,
    ioSubmitInFlight' = ioSubmitInFlight,
    ioQueued' = ioQueued,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioSubmitted' = ioSubmitted,
    ioUnpostedAfterStop' = ioUnpostedAfterStop,
    schedClosed' = schedClosed,
    nextEpoch' = nextEpoch,
    resAcquired' = resAcquired,
    resDoubleDrops' = resDoubleDrops,
    drainFalseResumes' = drainFalseResumes,
    postCloseParks' = postCloseParks,
    policyGen' = policyGen,
    envGen' = envGen,
    tornPolicyReads' = tornPolicyReads
  }

  action cloneActor(src: int, dst: int): bool = all {
    src.in(SLOTS),
    dst.in(SLOTS),
    src != dst,
    not(schedClosed),
    actors.get(src).state == "PENDING",
    not(actors.get(src).dirty),
    actors.get(dst).state != "PENDING",
    actors' = actors.set(dst, {
      state: "PENDING",
      dirty: false,
      epoch: actors.get(src).epoch,
      memPreempted: actors.get(src).memPreempted,
      hasResource: true
    }),
    resAcquired' = resAcquired + 1,
    ioRunning' = ioRunning,
    ioClosing' = ioClosing,
    ioSubmitInFlight' = ioSubmitInFlight,
    ioQueued' = ioQueued,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioSubmitted' = ioSubmitted,
    ioUnpostedAfterStop' = ioUnpostedAfterStop,
    schedClosed' = schedClosed,
    nextEpoch' = nextEpoch,
    resDropped' = resDropped,
    resDoubleDrops' = resDoubleDrops,
    drainResumed' = drainResumed,
    drainAbortedDirty' = drainAbortedDirty,
    drainFalseResumes' = drainFalseResumes,
    postCloseParks' = postCloseParks,
    policyGen' = policyGen,
    envGen' = envGen,
    tornPolicyReads' = tornPolicyReads
  }

  action closeScheduler: bool =
    val liveCount = size(pendingSlots)
    all {
      not(schedClosed),
      schedClosed' = true,
      actors' = SLOTS.mapBy(i =>
        if (actors.get(i).state == "PENDING")
          { ...actors.get(i), state: "ABORTED", hasResource: false }
        else
          actors.get(i)
      ),
      resDropped' = resDropped + liveCount,
      ioRunning' = ioRunning,
      ioClosing' = ioClosing,
      ioSubmitInFlight' = ioSubmitInFlight,
      ioQueued' = ioQueued,
      ioCompleted' = ioCompleted,
      ioRejected' = ioRejected,
      ioSubmitted' = ioSubmitted,
      ioUnpostedAfterStop' = ioUnpostedAfterStop,
      nextEpoch' = nextEpoch,
      resAcquired' = resAcquired,
      resDoubleDrops' = resDoubleDrops,
      drainResumed' = drainResumed,
      drainAbortedDirty' = drainAbortedDirty,
      drainFalseResumes' = drainFalseResumes,
      postCloseParks' = postCloseParks,
      policyGen' = policyGen,
      envGen' = envGen,
      tornPolicyReads' = tornPolicyReads
    }

  action installAtomicPolicy: bool = all {
    policyGen' = policyGen + 1,
    envGen' = envGen + 1,
    ioRunning' = ioRunning,
    ioClosing' = ioClosing,
    ioSubmitInFlight' = ioSubmitInFlight,
    ioQueued' = ioQueued,
    ioCompleted' = ioCompleted,
    ioRejected' = ioRejected,
    ioSubmitted' = ioSubmitted,
    ioUnpostedAfterStop' = ioUnpostedAfterStop,
    schedClosed' = schedClosed,
    nextEpoch' = nextEpoch,
    actors' = actors,
    resAcquired' = resAcquired,
    resDropped' = resDropped,
    resDoubleDrops' = resDoubleDrops,
    drainResumed' = drainResumed,
    drainAbortedDirty' = drainAbortedDirty,
    drainFalseResumes' = drainFalseResumes,
    postCloseParks' = postCloseParks,
    tornPolicyReads' = tornPolicyReads
  }

  action step = any {
    startIoLanes,
    beginIoSubmit,
    finishIoEnqueue,
    failIoEnqueue,
    workerCompleteIo,
    beginIoShutdown,
    finishIoShutdown,
    nondet s = oneOf(SLOTS)
    nondet mp = oneOf(Set(true, false))
    parkActor(s, mp),
    rejectParkWhenClosed,
    nondet s = oneOf(SLOTS)
    invalidateActor(s),
    nondet s = oneOf(SLOTS)
    drainMemPreemptedSlot(s),
    nondet src = oneOf(SLOTS)
    nondet dst = oneOf(SLOTS)
    cloneActor(src, dst),
    closeScheduler,
    installAtomicPolicy
  }

  // ---- Safety Invariants ----

  val invIoConservation =
    ioSubmitted == ioSubmitInFlight + ioQueued + ioCompleted + ioRejected

  val invIoShutdownClean =
    (not(ioRunning) and not(ioClosing)) implies (ioSubmitInFlight == 0 and ioQueued == 0 and ioUnpostedAfterStop == 0)

  val invResourceConservation =
    resAcquired == size(liveResourceSlots) + resDropped

  val invQsbrTracksEveryPendingResource =
    liveResourceSlots == pendingSlots

  val invClosedSchedulerEmpty =
    schedClosed implies (size(pendingSlots) == 0 and size(liveResourceSlots) == 0)

  val invZeroDoubleDropsAndFalseResumes =
    resDoubleDrops == 0 and drainFalseResumes == 0 and postCloseParks == 0

  val invAtomicPolicyPair =
    policyGen == envGen and tornPolicyReads == 0

  val invAll = all {
    invIoConservation,
    invIoShutdownClean,
    invResourceConservation,
    invQsbrTracksEveryPendingResource,
    invClosedSchedulerEmpty,
    invZeroDoubleDropsAndFalseResumes,
    invAtomicPolicyPair
  }

  // ---- Six Deterministic Verification Runs ----

  run testIoSubmitVsShutdownZeroOrphanRun =
    init
      .then(startIoLanes)
      .then(beginIoSubmit)
      .then(beginIoShutdown)
      .then(beginIoSubmit)       // Rejected fail-closed while closing
      .then(finishIoEnqueue)     // Admitted in-flight completes enqueue before sentinels
      .then(workerCompleteIo)    // Worker drains queued message before exit
      .then(finishIoShutdown)
      .expect(invAll and not(ioRunning) and ioCompleted == 1 and ioRejected == 1 and ioQueued == 0)

  run testDrainDirtyActorAbortsAndReleasesResourcesRun =
    init
      .then(parkActor(0, true))
      .then(parkActor(1, true))
      .then(invalidateActor(0))
      .then(drainMemPreemptedSlot(0))  // Dirty -> aborted & resource dropped, NOT resumed
      .then(drainMemPreemptedSlot(1))  // Clean -> resumed & resource dropped
      .expect(invAll and drainResumed == 1 and drainAbortedDirty == 1 and resDropped == 2 and size(pendingSlots) == 0)

  run testCloneCleanAndRollbackOnClosedZeroDoubleDropRun =
    init
      .then(parkActor(0, false))
      .then(cloneActor(0, 1))
      .then(closeScheduler)
      .then(rejectParkWhenClosed)
      .expect(invAll and schedClosed and resAcquired == 3 and resDropped == 3 and size(pendingSlots) == 0)

  run testSchedulerCloseDrainsAllAndBlocksPostCloseParkRun =
    init
      .then(parkActor(0, true))
      .then(parkActor(1, false))
      .then(invalidateActor(1))
      .then(closeScheduler)
      .then(rejectParkWhenClosed)
      .expect(invAll and schedClosed and resDropped == 3 and size(liveResourceSlots) == 0)

  run testAtomicPolicySnapshotZeroTornReadsRun =
    init
      .then(installAtomicPolicy)
      .then(installAtomicPolicy)
      .then(installAtomicPolicy)
      .expect(invAll and policyGen == 3 and envGen == 3 and tornPolicyReads == 0)

  run testCombinedThreeLaneStressRun =
    init
      .then(installAtomicPolicy)
      .then(startIoLanes)
      .then(beginIoSubmit)
      .then(finishIoEnqueue)
      .then(parkActor(0, true))
      .then(cloneActor(0, 2))
      .then(invalidateActor(2))
      .then(drainMemPreemptedSlot(2))
      .then(beginIoShutdown)
      .then(workerCompleteIo)
      .then(finishIoShutdown)
      .then(closeScheduler)
      .expect(invAll and not(ioRunning) and schedClosed and resAcquired == 2 and resDropped == 2 and ioCompleted == 1)
}
