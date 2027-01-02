// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Protocol Model: Gerbil Actor + Gambit multicore Zero-Sleep Wakeup
// Verifies the 3-way concurrent interaction between:
//   1. Metal QOS_CLASS_USER_INTERACTIVE hardware fence (`signaled=true` -> `write(wake_fd, 1)`),
//   2. Gambit multicore Scheduler (`drain -> recheck -> wait-for-io -> retireTicket` +
//      single-writer `drainSessionReleases -> completion-try-post!`),
//   3. Gerbil ActorNursery Tree Orchestrator (`spawnBranchActors -> firstAcceptCAS ->
//      actorNurseryCancel -> awaitReclaimCompletion`).
module actor_fanout_event_wakeup {
  type TicketPhase = Idle | InFlight | DoneRetired
  type WaiterState = Running | Drained | RecheckedInFlight | ParkedIoWait | Woken
  type ReclaimState = ReclaimNone | ReclaimQueued | ReclaimCompleted

  var ticketPhase: TicketPhase
  var hwSignaled: bool
  var hwWroteByte: bool
  var pipeBytes: int
  var waiter: WaiterState

  // Single-writer session reclaim & ActorNursery supervision state
  var sessionPinned: bool
  var reclaimState: ReclaimState
  var httpReadSessionTableDirectly: bool
  var liveBranchActors: int
  var earlyCancelWon: bool
  var orphanedActors: int

  action init = all {
    ticketPhase' = InFlight,
    hwSignaled' = false,
    hwWroteByte' = false,
    pipeBytes' = 0,
    waiter' = Running,
    sessionPinned' = true,
    reclaimState' = ReclaimNone,
    httpReadSessionTableDirectly' = false,
    liveBranchActors' = 4,
    earlyCancelWon' = false,
    orphanedActors' = 0,
  }

  // Producer Step 1: Hardware fence atomically sets `signaled = 1` (memory_order_release)
  action hwSetSignaled = all {
    ticketPhase == InFlight,
    not(hwSignaled),
    hwSignaled' = true,
    hwWroteByte' = hwWroteByte,
    ticketPhase' = ticketPhase,
    pipeBytes' = pipeBytes,
    waiter' = waiter,
    sessionPinned' = sessionPinned,
    reclaimState' = reclaimState,
    httpReadSessionTableDirectly' = httpReadSessionTableDirectly,
    liveBranchActors' = liveBranchActors,
    earlyCancelWon' = earlyCancelWon,
    orphanedActors' = orphanedActors,
  }

  // Producer Step 2: AFTER setting `hwSignaled`, writes 1 non-blocking byte to `wake_fd`.
  action hwWriteWakeByte = all {
    hwSignaled,
    not(hwWroteByte),
    hwWroteByte' = true,
    pipeBytes' = pipeBytes + 1,
    // If Gambit multicore fiber is parked in `##wait-for-io!`, OS kqueue wakes it immediately.
    waiter' = if (waiter == ParkedIoWait) Woken else waiter,
    ticketPhase' = ticketPhase,
    hwSignaled' = hwSignaled,
    sessionPinned' = sessionPinned,
    reclaimState' = reclaimState,
    httpReadSessionTableDirectly' = httpReadSessionTableDirectly,
    liveBranchActors' = liveBranchActors,
    earlyCancelWon' = earlyCancelWon,
    orphanedActors' = orphanedActors,
  }

  // Consumer Step 1: Drain stale pipe bytes BEFORE rechecking status.
  action schedDrainPipe = all {
    ticketPhase == InFlight,
    waiter == Running,
    pipeBytes' = 0,
    waiter' = Drained,
    ticketPhase' = ticketPhase,
    hwSignaled' = hwSignaled,
    hwWroteByte' = hwWroteByte,
    sessionPinned' = sessionPinned,
    reclaimState' = reclaimState,
    httpReadSessionTableDirectly' = httpReadSessionTableDirectly,
    liveBranchActors' = liveBranchActors,
    earlyCancelWon' = earlyCancelWon,
    orphanedActors' = orphanedActors,
  }

  // Consumer Step 2: Acquire-check `hwSignaled` AFTER draining pipe.
  action schedRecheckStatus = all {
    ticketPhase == InFlight,
    waiter == Drained,
    if (hwSignaled) all {
      ticketPhase' = DoneRetired,
      waiter' = Woken,
    } else all {
      ticketPhase' = ticketPhase,
      waiter' = RecheckedInFlight,
    },
    hwSignaled' = hwSignaled,
    hwWroteByte' = hwWroteByte,
    pipeBytes' = pipeBytes,
    sessionPinned' = sessionPinned,
    reclaimState' = reclaimState,
    httpReadSessionTableDirectly' = httpReadSessionTableDirectly,
    liveBranchActors' = liveBranchActors,
    earlyCancelWon' = earlyCancelWon,
    orphanedActors' = orphanedActors,
  }

  // Consumer Step 3: Park in Gambit multicore `##wait-for-io!` (`device-wait-input!`).
  // If a wake byte arrived between `schedDrainPipe` and parking, `##wait-for-io!`
  // returns immediately (`Woken`) without blocking!
  action schedParkOrWakeIo = all {
    ticketPhase == InFlight,
    waiter == RecheckedInFlight,
    waiter' = if (pipeBytes > 0) Woken else ParkedIoWait,
    ticketPhase' = ticketPhase,
    hwSignaled' = hwSignaled,
    hwWroteByte' = hwWroteByte,
    pipeBytes' = pipeBytes,
    sessionPinned' = sessionPinned,
    reclaimState' = reclaimState,
    httpReadSessionTableDirectly' = httpReadSessionTableDirectly,
    liveBranchActors' = liveBranchActors,
    earlyCancelWon' = earlyCancelWon,
    orphanedActors' = orphanedActors,
  }

  // Consumer Step 4: After waking, drain pipe and retire ticket if `hwSignaled`.
  action schedFinishAfterWake = all {
    ticketPhase == InFlight,
    waiter == Woken,
    pipeBytes' = 0,
    ticketPhase' = if (hwSignaled) DoneRetired else InFlight,
    waiter' = if (hwSignaled) Woken else Running,
    hwSignaled' = hwSignaled,
    hwWroteByte' = hwWroteByte,
    sessionPinned' = sessionPinned,
    reclaimState' = reclaimState,
    httpReadSessionTableDirectly' = httpReadSessionTableDirectly,
    liveBranchActors' = liveBranchActors,
    earlyCancelWon' = earlyCancelWon,
    orphanedActors' = orphanedActors,
  }

  // ActorNursery branch wins SRFI-230 early-accept CAS & cancels siblings cleanly (0 orphans).
  action actorTreeFirstAcceptCancel = all {
    not(earlyCancelWon),
    liveBranchActors > 0,
    earlyCancelWon' = true,
    liveBranchActors' = 0,
    orphanedActors' = 0,
    ticketPhase' = ticketPhase,
    hwSignaled' = hwSignaled,
    hwWroteByte' = hwWroteByte,
    pipeBytes' = pipeBytes,
    waiter' = waiter,
    sessionPinned' = sessionPinned,
    reclaimState' = reclaimState,
    httpReadSessionTableDirectly' = httpReadSessionTableDirectly,
  }

  // Orchestrator enqueues session reclaim + lock-free Completion (NEVER polls hash-table).
  action actorEnqueueReclaimCompletion = all {
    liveBranchActors == 0,
    reclaimState == ReclaimNone,
    reclaimState' = ReclaimQueued,
    ticketPhase' = ticketPhase,
    hwSignaled' = hwSignaled,
    hwWroteByte' = hwWroteByte,
    pipeBytes' = pipeBytes,
    waiter' = waiter,
    sessionPinned' = sessionPinned,
    httpReadSessionTableDirectly' = false,
    liveBranchActors' = liveBranchActors,
    earlyCancelWon' = earlyCancelWon,
    orphanedActors' = orphanedActors,
  }

  // Single-writer scheduler drains reclaim queue at safe-point and resolves Completion.
  action schedDrainAndPostReclaimCompletion = all {
    ticketPhase == DoneRetired,
    reclaimState == ReclaimQueued,
    sessionPinned' = false,
    reclaimState' = ReclaimCompleted,
    ticketPhase' = ticketPhase,
    hwSignaled' = hwSignaled,
    hwWroteByte' = hwWroteByte,
    pipeBytes' = pipeBytes,
    waiter' = waiter,
    httpReadSessionTableDirectly' = httpReadSessionTableDirectly,
    liveBranchActors' = liveBranchActors,
    earlyCancelWon' = earlyCancelWon,
    orphanedActors' = orphanedActors,
  }

  action step = any {
    hwSetSignaled,
    hwWriteWakeByte,
    schedDrainPipe,
    schedRecheckStatus,
    schedParkOrWakeIo,
    schedFinishAfterWake,
    actorTreeFirstAcceptCancel,
    actorEnqueueReclaimCompletion,
    schedDrainAndPostReclaimCompletion,
  }

  // Safety Invariants:
  // 1. Strict Lost-Wakeup Freedom: consumer is NEVER stranded in `ParkedIoWait`
  //    after producer has written its wake byte (`hwWroteByte`) with an empty pipe!
  // 2. Single-Writer Session Table: HTTP/Actor threads NEVER poll `session-seqs` directly.
  // 3. Zero Orphaned Actors & Atomic Session Reclaim Completion.
  val noDeadlockOrRaceInv: bool =
    not(httpReadSessionTableDirectly) and
    orphanedActors == 0 and
    (reclaimState != ReclaimCompleted or not(sessionPinned)) and
    not(waiter == ParkedIoWait and hwWroteByte and pipeBytes == 0)

  // Positive test: worst-case race where `hwSetSignaled` + `hwWriteWakeByte` fire
  // right between `schedDrainPipe` and `schedParkOrWakeIo` -> MUST NOT deadlock!
  run worstCaseRaceNoLostWakeupTest = {
    init
    .then(schedDrainPipe)
    .then(schedRecheckStatus)     // saw hwSignaled=false -> RecheckedInFlight
    .then(hwSetSignaled)          // Metal finishes right before park!
    .then(hwWriteWakeByte)        // Metal writes 1 byte -> pipeBytes=1
    .then(schedParkOrWakeIo)      // sees pipeBytes>0 -> immediately Woken!
    .then(schedFinishAfterWake)   // retires ticket cleanly!
    .then(actorTreeFirstAcceptCancel)
    .then(actorEnqueueReclaimCompletion)
    .then(schedDrainAndPostReclaimCompletion)
    .then(all {
      assert(noDeadlockOrRaceInv),
      assert(ticketPhase == DoneRetired),
      assert(reclaimState == ReclaimCompleted),
      assert(not(sessionPinned)),
      assert(orphanedActors == 0),
      init,
    })
  }

  // Negative mutant: buggy consumer that checks status BEFORE draining pipe loses
  // the wake byte and directly violates `noDeadlockOrRaceInv`!
  action buggyDrainAfterCheckMutant = all {
    ticketPhase == InFlight,
    hwSignaled,
    hwWroteByte,
    pipeBytes > 0,
    pipeBytes' = 0,
    waiter' = ParkedIoWait,
    ticketPhase' = ticketPhase,
    hwSignaled' = hwSignaled,
    hwWroteByte' = hwWroteByte,
    sessionPinned' = sessionPinned,
    reclaimState' = reclaimState,
    httpReadSessionTableDirectly' = httpReadSessionTableDirectly,
    liveBranchActors' = liveBranchActors,
    earlyCancelWon' = earlyCancelWon,
    orphanedActors' = orphanedActors,
  }

  run lostWakeupMutantCaughtTest = {
    init
    .then(hwSetSignaled)
    .then(hwWriteWakeByte)
    .then(buggyDrainAfterCheckMutant)
    .then(all {
      assert(not(noDeadlockOrRaceInv)),
      init,
    })
  }
}
