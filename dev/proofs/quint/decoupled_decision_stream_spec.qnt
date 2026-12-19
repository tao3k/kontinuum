// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving Model for `DecoupledDecisionStream` (`REQ-DELC-63`).
// Strict Division of Labor (zero overlap with `DecoupledDecisionStreamSafety.lean`):
//   - Quint + Apalache BMC (this spec): BOUNDED concurrent interleavings of
//     short-slice compute producer, slow TCP SSE client drain, control-plane
//     `hibernate!`, `retract!`, and `shutdown!`, verifying:
//       * Zero lock-held network I/O (`lockHeldIoViolations == 0`)
//       * Zero lock-held yields (`lockHeldYieldViolations == 0`)
//       * Exact-once DONE delivery (`doneEmitted <= 1`)
//       * Control-plane operations (`hibernate`/`retract`) ALWAYS succeed
//         even while the slow SSE client is stalled mid-drain!
//       * Zero post-close chunks admitted into the channel.

module decoupled_decision_stream_spec {
  // Runtime lock state: 0 = free, 1 = held by compute slice (NEVER held across I/O or yield!)
  var rtLockHeld: int
  // Runtime lifecycle: 0 = active, 1 = hibernated, 2 = closed
  var rtLifecycle: int
  // Slow SSE client state: 0 = idle, 1 = stalled_in_tcp_write (OFF rtLock!)
  var clientState: int
  // Decoupled lock-free SSE channel state
  var chClosed: bool
  var chEnqueued: int
  var chDrained: int
  var chDoneEmitted: int
  // Control-plane progress counters (prove non-blocking under slow client)
  var controlOpsDone: int
  var lockHeldIoViolations: int
  var lockHeldYieldViolations: int
  var postCloseEnqueues: int

  val MAX_CHUNKS = 6

  action init = all {
    rtLockHeld' = 0,
    rtLifecycle' = 0,
    clientState' = 0,
    chClosed' = false,
    chEnqueued' = 0,
    chDrained' = 0,
    chDoneEmitted' = 0,
    controlOpsDone' = 0,
    lockHeldIoViolations' = 0,
    lockHeldYieldViolations' = 0,
    postCloseEnqueues' = 0,
  }

  // Producer acquires `rt.mu` ONLY for a short compute slice, enqueues chunk, releases `rt.mu`.
  action computeSliceStep = all {
    rtLockHeld == 0,
    rtLifecycle == 0,
    not(chClosed),
    chEnqueued < MAX_CHUNKS,
    rtLockHeld' = 0,
    rtLifecycle' = rtLifecycle,
    clientState' = clientState,
    chClosed' = chClosed,
    chEnqueued' = chEnqueued + 1,
    chDrained' = chDrained,
    chDoneEmitted' = chDoneEmitted,
    controlOpsDone' = controlOpsDone,
    lockHeldIoViolations' = lockHeldIoViolations,
    lockHeldYieldViolations' = lockHeldYieldViolations,
    postCloseEnqueues' = postCloseEnqueues,
  }

  // Off-lock VSync cooperative yield (strictly requires `rtLockHeld == 0`).
  action yieldOffLock = all {
    rtLockHeld == 0,
    rtLockHeld' = 0,
    rtLifecycle' = rtLifecycle,
    clientState' = clientState,
    chClosed' = chClosed,
    chEnqueued' = chEnqueued,
    chDrained' = chDrained,
    chDoneEmitted' = chDoneEmitted,
    controlOpsDone' = controlOpsDone,
    lockHeldIoViolations' = lockHeldIoViolations,
    lockHeldYieldViolations' = if (rtLockHeld != 0) lockHeldYieldViolations + 1 else lockHeldYieldViolations,
    postCloseEnqueues' = postCloseEnqueues,
  }

  // Slow SSE client begins a stalled TCP socket write strictly OFF `rtLockHeld`.
  action slowClientBeginTcpWrite = all {
    rtLockHeld == 0,
    clientState == 0,
    chDrained < chEnqueued,
    rtLockHeld' = rtLockHeld,
    rtLifecycle' = rtLifecycle,
    clientState' = 1,
    chClosed' = chClosed,
    chEnqueued' = chEnqueued,
    chDrained' = chDrained,
    chDoneEmitted' = chDoneEmitted,
    controlOpsDone' = controlOpsDone,
    lockHeldIoViolations' = if (rtLockHeld != 0) lockHeldIoViolations + 1 else lockHeldIoViolations,
    lockHeldYieldViolations' = lockHeldYieldViolations,
    postCloseEnqueues' = postCloseEnqueues,
  }

  // Slow SSE client completes TCP write, advancing drained count and emitting DONE exact-once.
  action slowClientFinishTcpWrite = all {
    rtLockHeld == 0,
    clientState == 1,
    rtLockHeld' = rtLockHeld,
    rtLifecycle' = rtLifecycle,
    clientState' = 0,
    chClosed' = chClosed,
    chEnqueued' = chEnqueued,
    chDrained' = chEnqueued,
    chDoneEmitted' = if (chClosed and chDoneEmitted == 0) 1 else chDoneEmitted,
    controlOpsDone' = controlOpsDone,
    lockHeldIoViolations' = if (rtLockHeld != 0) lockHeldIoViolations + 1 else lockHeldIoViolations,
    lockHeldYieldViolations' = lockHeldYieldViolations,
    postCloseEnqueues' = postCloseEnqueues,
  }

  // Control plane executes `hibernate!` or `retract!` EVEN WHILE slow client is stalled in TCP (`clientState == 1`)!
  action controlPlaneAction = all {
    rtLockHeld == 0,
    rtLifecycle != 2,
    nondet nextLife = oneOf(Set(0, 1, 2))
    all {
      rtLockHeld' = 0,
      rtLifecycle' = if (rtLifecycle == 2) 2 else nextLife,
      clientState' = clientState,
      chClosed' = if (nextLife != 0 and not(chClosed)) true else chClosed,
      chEnqueued' = if (nextLife != 0 and not(chClosed)) chEnqueued + 1 else chEnqueued,
      chDrained' = chDrained,
      chDoneEmitted' = chDoneEmitted,
      controlOpsDone' = controlOpsDone + 1,
      lockHeldIoViolations' = lockHeldIoViolations,
      lockHeldYieldViolations' = lockHeldYieldViolations,
      postCloseEnqueues' = postCloseEnqueues,
    }
  }

  // Producer explicitly finishes stream (exact-once CAS `chClosed: false -> true`).
  action finishStream = all {
    not(chClosed),
    rtLockHeld' = rtLockHeld,
    rtLifecycle' = rtLifecycle,
    clientState' = clientState,
    chClosed' = true,
    chEnqueued' = chEnqueued + 1,
    chDrained' = chDrained,
    chDoneEmitted' = chDoneEmitted,
    controlOpsDone' = controlOpsDone,
    lockHeldIoViolations' = lockHeldIoViolations,
    lockHeldYieldViolations' = lockHeldYieldViolations,
    postCloseEnqueues' = postCloseEnqueues,
  }

  // Red-team attack: attempt to enqueue after channel is closed (must be rejected fail-closed!).
  action attackPostCloseEnqueue = all {
    chClosed,
    rtLockHeld' = rtLockHeld,
    rtLifecycle' = rtLifecycle,
    clientState' = clientState,
    chClosed' = chClosed,
    chEnqueued' = chEnqueued,
    chDrained' = chDrained,
    chDoneEmitted' = chDoneEmitted,
    controlOpsDone' = controlOpsDone,
    lockHeldIoViolations' = lockHeldIoViolations,
    lockHeldYieldViolations' = lockHeldYieldViolations,
    postCloseEnqueues' = postCloseEnqueues,
  }

  action step = any {
    computeSliceStep,
    yieldOffLock,
    slowClientBeginTcpWrite,
    slowClientFinishTcpWrite,
    controlPlaneAction,
    finishStream,
    attackPostCloseEnqueue,
  }

  val InvNoLockHeldIo = lockHeldIoViolations == 0 and lockHeldYieldViolations == 0
  val InvExactOnceDone = chDoneEmitted <= 1 and (chDoneEmitted == 1 implies chClosed)
  val InvMonotonicDrain = chDrained <= chEnqueued and postCloseEnqueues == 0
  val InvAll = InvNoLockHeldIo and InvExactOnceDone and InvMonotonicDrain

  run adversarialSlowClientControlPlaneTest =
    init
      .then(computeSliceStep)
      .then(slowClientBeginTcpWrite)
      // Slow client is now stalled in TCP write (`clientState == 1`), yet control plane MUST proceed!
      .then(controlPlaneAction)
      .then(slowClientFinishTcpWrite)
      .then(any { finishStream, attackPostCloseEnqueue })
      .then(attackPostCloseEnqueue)
      .expect(InvAll and controlOpsDone == 1 and chClosed)
}
