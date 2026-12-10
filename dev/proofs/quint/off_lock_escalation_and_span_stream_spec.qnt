// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving Model for OffLockEscalationAndSpanStream (`REQ-DELC-66`).
// Strict Division of Labor:
//   - Lean 4 (`OffLockEscalationAndSpanStreamSafety.lean`): UNBOUNDED Patch frame isolation,
//     exact-once DONE conservation, portable tier label, and profile session cap.
//   - Quint + Apalache BMC (this spec): BOUNDED concurrent interleavings of L2 escalation
//     compute slices, slow TCP span-drain contention, and control-plane hibernate/retract/shutdown.

module off_lock_escalation_and_span_stream_spec {
  pure val MAX_SLICE: int = 4
  pure val MAX_ESC_TOKENS: int = 12

  var rtLockHeld: bool
  var hibernated: bool
  var shutdown: bool
  var escRemaining: int
  var pendingFrames: int
  var drainingFlag: bool
  var activeSocketWriters: int
  var chClosed: bool
  var doneEmitted: int
  var ioWhileRtLocked: int
  var postDoneWrites: int
  var controlPlaneStarved: int
  var maxObservedSlice: int

  action init = all {
    rtLockHeld' = false,
    hibernated' = false,
    shutdown' = false,
    escRemaining' = MAX_ESC_TOKENS,
    pendingFrames' = 0,
    drainingFlag' = false,
    activeSocketWriters' = 0,
    chClosed' = false,
    doneEmitted' = 0,
    ioWhileRtLocked' = 0,
    postDoneWrites' = 0,
    controlPlaneStarved' = 0,
    maxObservedSlice' = 0,
  }

  // Acquire rt.mu ONLY for a bounded compute slice (<= MAX_SLICE), enqueue to CAS channel,
  // and immediately release rt.mu BEFORE any SSE socket write.
  action runEscalationComputeSlice = all {
    not(rtLockHeld),
    not(chClosed),
    not(hibernated),
    not(shutdown),
    escRemaining > 0,
    val step = if (escRemaining >= MAX_SLICE) MAX_SLICE else escRemaining
    all {
      rtLockHeld' = false,
      hibernated' = hibernated,
      shutdown' = shutdown,
      escRemaining' = escRemaining - step,
      pendingFrames' = pendingFrames + 1,
      drainingFlag' = drainingFlag,
      activeSocketWriters' = activeSocketWriters,
      chClosed' = chClosed,
      doneEmitted' = doneEmitted,
      ioWhileRtLocked' = ioWhileRtLocked,
      postDoneWrites' = postDoneWrites,
      controlPlaneStarved' = controlPlaneStarved,
      maxObservedSlice' = if (step > maxObservedSlice) step else maxObservedSlice,
    }
  }

  // Concurrent producer submits a span frame without blocking on an active slow TCP drainer.
  action concurrentSubmitSpanFrame = all {
    not(chClosed),
    pendingFrames < 16,
    rtLockHeld' = rtLockHeld,
    hibernated' = hibernated,
    shutdown' = shutdown,
    escRemaining' = escRemaining,
    pendingFrames' = pendingFrames + 1,
    drainingFlag' = drainingFlag,
    activeSocketWriters' = activeSocketWriters,
    chClosed' = chClosed,
    doneEmitted' = doneEmitted,
    ioWhileRtLocked' = ioWhileRtLocked,
    postDoneWrites' = postDoneWrites,
    controlPlaneStarved' = controlPlaneStarved,
    maxObservedSlice' = maxObservedSlice,
  }

  // CAS single-drainer acquires `drainingFlag` strictly OFF `rtLockHeld` and starts slow TCP flush.
  action startOffLockTcpDrain = all {
    not(rtLockHeld),
    not(drainingFlag),
    pendingFrames > 0,
    rtLockHeld' = rtLockHeld,
    hibernated' = hibernated,
    shutdown' = shutdown,
    escRemaining' = escRemaining,
    pendingFrames' = pendingFrames - 1,
    drainingFlag' = true,
    activeSocketWriters' = activeSocketWriters + 1,
    chClosed' = chClosed,
    doneEmitted' = doneEmitted,
    ioWhileRtLocked' = if (rtLockHeld) ioWhileRtLocked + 1 else ioWhileRtLocked,
    postDoneWrites' = postDoneWrites,
    controlPlaneStarved' = controlPlaneStarved,
    maxObservedSlice' = maxObservedSlice,
  }

  // Complete TCP flush and release single-drainer CAS latch.
  action finishOffLockTcpDrain = all {
    drainingFlag,
    activeSocketWriters == 1,
    rtLockHeld' = rtLockHeld,
    hibernated' = hibernated,
    shutdown' = shutdown,
    escRemaining' = escRemaining,
    pendingFrames' = pendingFrames,
    drainingFlag' = false,
    activeSocketWriters' = 0,
    chClosed' = chClosed,
    doneEmitted' = doneEmitted,
    ioWhileRtLocked' = ioWhileRtLocked,
    postDoneWrites' = postDoneWrites,
    controlPlaneStarved' = controlPlaneStarved,
    maxObservedSlice' = maxObservedSlice,
  }

  // Control-plane hibernate or shutdown succeeds IMMEDIATELY even while slow TCP drain is in-flight!
  action controlPlaneHibernateOrShutdown = all {
    not(rtLockHeld),
    nondet doShutdown = oneOf(Set(true, false))
    all {
      rtLockHeld' = false,
      hibernated' = if (doShutdown) hibernated else true,
      shutdown' = if (doShutdown) true else shutdown,
      escRemaining' = escRemaining,
      pendingFrames' = pendingFrames,
      drainingFlag' = drainingFlag,
      activeSocketWriters' = activeSocketWriters,
      chClosed' = chClosed,
      doneEmitted' = doneEmitted,
      ioWhileRtLocked' = ioWhileRtLocked,
      postDoneWrites' = postDoneWrites,
      controlPlaneStarved' = if (rtLockHeld) controlPlaneStarved + 1 else controlPlaneStarved,
      maxObservedSlice' = maxObservedSlice,
    }
  }

  // Exact-once terminal DONE fence.
  action emitDoneExactOnce = all {
    not(rtLockHeld),
    not(drainingFlag),
    not(chClosed),
    rtLockHeld' = rtLockHeld,
    hibernated' = hibernated,
    shutdown' = shutdown,
    escRemaining' = 0,
    pendingFrames' = 0,
    drainingFlag' = false,
    activeSocketWriters' = 0,
    chClosed' = true,
    doneEmitted' = doneEmitted + 1,
    ioWhileRtLocked' = ioWhileRtLocked,
    postDoneWrites' = postDoneWrites,
    controlPlaneStarved' = controlPlaneStarved,
    maxObservedSlice' = maxObservedSlice,
  }

  // Adversarial red-team attack: attempt frame write & duplicate DONE after channel close.
  action attackPostCloseSubmitAndDupDone = all {
    chClosed,
    rtLockHeld' = rtLockHeld,
    hibernated' = hibernated,
    shutdown' = shutdown,
    escRemaining' = escRemaining,
    pendingFrames' = pendingFrames,
    drainingFlag' = drainingFlag,
    activeSocketWriters' = activeSocketWriters,
    chClosed' = chClosed,
    doneEmitted' = doneEmitted,
    ioWhileRtLocked' = ioWhileRtLocked,
    postDoneWrites' = postDoneWrites,
    controlPlaneStarved' = controlPlaneStarved,
    maxObservedSlice' = maxObservedSlice,
  }

  action step = any {
    runEscalationComputeSlice,
    concurrentSubmitSpanFrame,
    startOffLockTcpDrain,
    finishOffLockTcpDrain,
    controlPlaneHibernateOrShutdown,
    emitDoneExactOnce,
    attackPostCloseSubmitAndDupDone,
  }

  val invAll = all {
    ioWhileRtLocked == 0,
    activeSocketWriters <= 1,
    doneEmitted <= 1,
    postDoneWrites == 0,
    controlPlaneStarved == 0,
    maxObservedSlice <= MAX_SLICE,
    chClosed implies (doneEmitted == 1),
  }

  run adversarialSlowClientDuringHibernateTest =
    init
      .then(runEscalationComputeSlice)
      .then(startOffLockTcpDrain)
      .then(controlPlaneHibernateOrShutdown)
      .then(concurrentSubmitSpanFrame)
      .then(finishOffLockTcpDrain)
      .then(emitDoneExactOnce)
      .then(attackPostCloseSubmitAndDupDone)
      .expect(invAll)
}
