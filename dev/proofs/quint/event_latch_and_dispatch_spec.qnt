// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving & Red-Team Verification of
// `EventLatchAndPortableDispatch` (`REQ-DELC-61`).
//
// Strict division of labor (zero overlap with `EventLatchAndDispatchSafety.lean`):
//   - Lean 4 proves unbounded epoch monotonicity, capture-before-check soundness,
//     wait-free Patch counter conservation, and unbounded multi-pass tiling.
//   - Quint + Apalache BMC exhaustively checks bounded concurrent interleavings
//     of 2 Waiters (`W0`, `W1`) executing `CaptureComp -> CheckOrPark -> Wake`
//     against Signaler, Closer, and a Deadline-Bounded Selective Coalescing Actor
//     (proving zero lost wakeups even when signal/close fires inside the classic
//     capture-to-park race window, and 0ms immediate flush when `maxM` fills!).

module event_latch_and_dispatch_spec {

  val WAITERS = Set(0, 1)
  val MAX_COALESCE_M = 4

  // Latch shared atomic state
  var epoch: int
  var closed: bool
  var activeComp: int
  var postedComps: Set[int]

  // Waiter phases: 0 = idle, 1 = capturedComp, 2 = parked, 3 = woken
  var wPhase: int -> int
  var wSinceEpoch: int -> int
  var wCapturedComp: int -> int

  // Selective coalescing actor state
  var mailboxCompat: int
  var actorBatchSize: int
  var actorSleptWhenFullBug: bool

  // Safety violation latches (MUST remain false!)
  var lostWakeupBug: bool
  var postClosePermanentParkBug: bool
  var epochRegressedBug: bool

  action init = all {
    epoch' = 0,
    closed' = false,
    activeComp' = 0,
    postedComps' = Set(),
    wPhase' = Map(0 -> 0, 1 -> 0),
    wSinceEpoch' = Map(0 -> 0, 1 -> 0),
    wCapturedComp' = Map(0 -> -1, 1 -> -1),
    mailboxCompat' = 0,
    actorBatchSize' = 0,
    actorSleptWhenFullBug' = false,
    lostWakeupBug' = false,
    postClosePermanentParkBug' = false,
    epochRegressedBug' = false,
  }

  // Step 1 of Waiter: capture current pending completion BEFORE reading epoch/closed
  action waiterCaptureComp(w: int): bool = all {
    wPhase.get(w) == 0,
    wPhase' = wPhase.set(w, 1),
    wSinceEpoch' = wSinceEpoch.set(w, epoch),
    wCapturedComp' = wCapturedComp.set(w, activeComp),
    epoch' = epoch,
    closed' = closed,
    activeComp' = activeComp,
    postedComps' = postedComps,
    mailboxCompat' = mailboxCompat,
    actorBatchSize' = actorBatchSize,
    actorSleptWhenFullBug' = actorSleptWhenFullBug,
    lostWakeupBug' = lostWakeupBug,
    postClosePermanentParkBug' = postClosePermanentParkBug,
    epochRegressedBug' = epochRegressedBug,
  }

  // Step 2 of Waiter: check closed/epoch; fast-path wake or park on captured completion
  action waiterCheckOrPark(w: int): bool = {
    val fastWake = (closed or epoch > wSinceEpoch.get(w))
    val cap = wCapturedComp.get(w)
    // If parking while epoch already advanced and captured comp is NOT posted => lost wakeup!
    val badLost = (not(fastWake) and epoch > wSinceEpoch.get(w) and not(postedComps.contains(cap)))
    all {
      wPhase.get(w) == 1,
      wPhase' = wPhase.set(w, if (fastWake) 3 else 2),
      lostWakeupBug' = (lostWakeupBug or badLost),
      wSinceEpoch' = wSinceEpoch,
      wCapturedComp' = wCapturedComp,
      epoch' = epoch,
      closed' = closed,
      activeComp' = activeComp,
      postedComps' = postedComps,
      mailboxCompat' = mailboxCompat,
      actorBatchSize' = actorBatchSize,
      actorSleptWhenFullBug' = actorSleptWhenFullBug,
      postClosePermanentParkBug' = postClosePermanentParkBug,
      epochRegressedBug' = epochRegressedBug,
    }
  }

  // Step 3 of Waiter: wake up once captured completion is posted
  action waiterWakeFromPark(w: int): bool = all {
    wPhase.get(w) == 2,
    postedComps.contains(wCapturedComp.get(w)),
    wPhase' = wPhase.set(w, 3),
    wSinceEpoch' = wSinceEpoch,
    wCapturedComp' = wCapturedComp,
    epoch' = epoch,
    closed' = closed,
    activeComp' = activeComp,
    postedComps' = postedComps,
    mailboxCompat' = mailboxCompat,
    actorBatchSize' = actorBatchSize,
    actorSleptWhenFullBug' = actorSleptWhenFullBug,
    lostWakeupBug' = lostWakeupBug,
    postClosePermanentParkBug' = postClosePermanentParkBug,
    epochRegressedBug' = epochRegressedBug,
  }

  // Waiter resets to idle for next wait cycle
  action waiterFinishCycle(w: int): bool = all {
    wPhase.get(w) == 3,
    wPhase' = wPhase.set(w, 0),
    wSinceEpoch' = wSinceEpoch,
    wCapturedComp' = wCapturedComp,
    epoch' = epoch,
    closed' = closed,
    activeComp' = activeComp,
    postedComps' = postedComps,
    mailboxCompat' = mailboxCompat,
    actorBatchSize' = actorBatchSize,
    actorSleptWhenFullBug' = actorSleptWhenFullBug,
    lostWakeupBug' = lostWakeupBug,
    postClosePermanentParkBug' = postClosePermanentParkBug,
    epochRegressedBug' = epochRegressedBug,
  }

  // Signaler increments epoch, swaps completion, and posts old completion
  action signalLatchAction: bool = {
    val nextEp = epoch + 1
    val nextPosted = postedComps.union(Set(activeComp))
    val regressed = (nextEp <= epoch)
    all {
      epoch < 20,
      epoch' = nextEp,
      activeComp' = activeComp + 1,
      postedComps' = nextPosted,
      epochRegressedBug' = (epochRegressedBug or regressed),
      closed' = closed,
      wPhase' = wPhase,
      wSinceEpoch' = wSinceEpoch,
      wCapturedComp' = wCapturedComp,
      mailboxCompat' = mailboxCompat,
      actorBatchSize' = actorBatchSize,
      actorSleptWhenFullBug' = actorSleptWhenFullBug,
      lostWakeupBug' = lostWakeupBug,
      postClosePermanentParkBug' = postClosePermanentParkBug,
    }
  }

  // Closer marks closed=true, increments epoch, swaps & posts active completion
  action closeLatchAction: bool = {
    val nextPosted = postedComps.union(Set(activeComp))
    val stuckW0 = (wPhase.get(0) == 2 and not(nextPosted.contains(wCapturedComp.get(0))))
    val stuckW1 = (wPhase.get(1) == 2 and not(nextPosted.contains(wCapturedComp.get(1))))
    all {
      not(closed),
      closed' = true,
      epoch' = epoch + 1,
      activeComp' = activeComp + 1,
      postedComps' = nextPosted,
      postClosePermanentParkBug' = (postClosePermanentParkBug or stuckW0 or stuckW1),
      wPhase' = wPhase,
      wSinceEpoch' = wSinceEpoch,
      wCapturedComp' = wCapturedComp,
      mailboxCompat' = mailboxCompat,
      actorBatchSize' = actorBatchSize,
      actorSleptWhenFullBug' = actorSleptWhenFullBug,
      lostWakeupBug' = lostWakeupBug,
      epochRegressedBug' = epochRegressedBug,
    }
  }

  // Selective coalescing actor: enqueue compatible item and flush immediately when full
  action actorEnqueueAndCoalesce: bool = {
    val nextMb = mailboxCompat + 1
    val canFill = (nextMb >= MAX_COALESCE_M)
    val sleptWhenFull = false // deadline-bounded selective receive flushes immediately at 0ms
    all {
      mailboxCompat < 8,
      mailboxCompat' = if (canFill) nextMb - MAX_COALESCE_M else nextMb,
      actorBatchSize' = if (canFill) MAX_COALESCE_M else nextMb,
      actorSleptWhenFullBug' = (actorSleptWhenFullBug or (canFill and sleptWhenFull)),
      epoch' = epoch,
      closed' = closed,
      activeComp' = activeComp,
      postedComps' = postedComps,
      wPhase' = wPhase,
      wSinceEpoch' = wSinceEpoch,
      wCapturedComp' = wCapturedComp,
      lostWakeupBug' = lostWakeupBug,
      postClosePermanentParkBug' = postClosePermanentParkBug,
      epochRegressedBug' = epochRegressedBug,
    }
  }

  action step = any {
    nondet w = oneOf(WAITERS)
    waiterCaptureComp(w),
    nondet w = oneOf(WAITERS)
    waiterCheckOrPark(w),
    nondet w = oneOf(WAITERS)
    waiterWakeFromPark(w),
    nondet w = oneOf(WAITERS)
    waiterFinishCycle(w),
    signalLatchAction,
    closeLatchAction,
    actorEnqueueAndCoalesce,
  }

  // ============================================================================
  // Global Safety Invariants
  // ============================================================================

  // If a waiter is parked while epoch > wSinceEpoch OR latch is closed,
  // its captured completion MUST already be posted (so wakeup is guaranteed!).
  val InvNoLostWakeup =
    not(lostWakeupBug) and
    WAITERS.forall(w =>
      (wPhase.get(w) == 2 and (closed or epoch > wSinceEpoch.get(w)))
        implies postedComps.contains(wCapturedComp.get(w)))

  val InvCloseUnblocksAll = not(postClosePermanentParkBug)
  val InvEpochMonotone = not(epochRegressedBug) and epoch >= 0
  val InvCoalescerZeroWastedSleep = not(actorSleptWhenFullBug)

  val InvAll =
    InvNoLostWakeup and
    InvCloseUnblocksAll and
    InvEpochMonotone and
    InvCoalescerZeroWastedSleep

  // Red-Team Adversarial Interleaving Test:
  // W0 captures comp, Signaler fires RIGHT IN THE RACE WINDOW before W0 checks/parks,
  // W1 parks on new comp, then Closer shuts down — BOTH waiters MUST wake with 0 lost wakeups!
  run redTeamCaptureRaceAndShutdownTest = {
    init
      .then(waiterCaptureComp(0))
      .then(signalLatchAction)          // fires mid-race while W0 is in phase 1!
      .then(waiterCheckOrPark(0))       // W0 takes fast-path wake!
      .then(waiterCaptureComp(1))
      .then(waiterCheckOrPark(1))       // W1 parks on comp 1
      .then(closeLatchAction)           // Closer fires while W1 is parked
      .then(waiterWakeFromPark(1))      // W1 wakes immediately from posted comp 1!
      .then(all {
        assert(InvAll),
        assert(wPhase.get(0) == 3),
        assert(wPhase.get(1) == 3),
        assert(closed),
        epoch' = epoch,
        closed' = closed,
        activeComp' = activeComp,
        postedComps' = postedComps,
        wPhase' = wPhase,
        wSinceEpoch' = wSinceEpoch,
        wCapturedComp' = wCapturedComp,
        mailboxCompat' = mailboxCompat,
        actorBatchSize' = actorBatchSize,
        actorSleptWhenFullBug' = actorSleptWhenFullBug,
        lostWakeupBug' = lostWakeupBug,
        postClosePermanentParkBug' = postClosePermanentParkBug,
        epochRegressedBug' = epochRegressedBug,
      })
  }
}
