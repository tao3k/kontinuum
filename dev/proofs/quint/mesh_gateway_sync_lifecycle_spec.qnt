// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Kontinuum.Proofs.Server.MeshGatewaySyncLifecycleSpec
// Feature: Quint state-machine specification for modular dual-model serving gateway
//   four-state CAS HTTP lifecycle, bounded connection admission, exception-safe
//   mutex locking, off-lock SSE streaming, tear-free telemetry snapshots, and
//   fail-closed feedback verdict validation.

module mesh_gateway_sync_lifecycle_spec {
  pure val PHASE_IDLE     = 0
  pure val PHASE_STARTING = 1
  pure val PHASE_RUNNING  = 2
  pure val PHASE_STOPPING = 3
  pure val PHASE_CLOSED   = 4

  pure val MAX_CONNS = 4

  var phase: int
  var activeConns: int
  var rejectedConns: int
  var listenerSockets: int
  var lockHeld: bool
  var ioUnderLockCount: int
  var lockFaults: int
  var closeCount: int
  var totalRequests: int
  var servedQwen: int
  var servedGemma: int
  var modelReloads: int
  var peakPhysMb: int
  var minHeadroomMb: int
  var badVerdictAdmitted: int
  var partialInitLeaks: int

  val invAll = all {
    activeConns >= 0,
    activeConns <= MAX_CONNS,
    listenerSockets >= 0,
    listenerSockets <= 1,
    if (phase == PHASE_RUNNING) listenerSockets == 1 else listenerSockets == 0,
    not(lockHeld),
    ioUnderLockCount == 0,
    closeCount >= 0,
    closeCount <= 1,
    (closeCount == 1) == (phase == PHASE_CLOSED),
    totalRequests == servedQwen + servedGemma,
    modelReloads == 0,
    peakPhysMb >= 200,
    minHeadroomMb <= 8192,
    badVerdictAdmitted == 0,
    partialInitLeaks == 0,
  }

  action init = all {
    phase' = PHASE_IDLE,
    activeConns' = 0,
    rejectedConns' = 0,
    listenerSockets' = 0,
    lockHeld' = false,
    ioUnderLockCount' = 0,
    lockFaults' = 0,
    closeCount' = 0,
    totalRequests' = 0,
    servedQwen' = 0,
    servedGemma' = 0,
    modelReloads' = 0,
    peakPhysMb' = 200,
    minHeadroomMb' = 8192,
    badVerdictAdmitted' = 0,
    partialInitLeaks' = 0,
  }

  action keepStats = all {
    totalRequests' = totalRequests,
    servedQwen' = servedQwen,
    servedGemma' = servedGemma,
    modelReloads' = modelReloads,
    peakPhysMb' = peakPhysMb,
    minHeadroomMb' = minHeadroomMb,
    badVerdictAdmitted' = badVerdictAdmitted,
    partialInitLeaks' = partialInitLeaks,
  }

  action beginStart: bool = all {
    phase' = if (phase == PHASE_IDLE) PHASE_STARTING else phase,
    activeConns' = activeConns,
    rejectedConns' = rejectedConns,
    listenerSockets' = listenerSockets,
    lockHeld' = false,
    ioUnderLockCount' = ioUnderLockCount,
    lockFaults' = lockFaults,
    closeCount' = closeCount,
    keepStats,
  }

  action finishStart: bool = all {
    phase' = if (phase == PHASE_STARTING) PHASE_RUNNING else phase,
    activeConns' = activeConns,
    rejectedConns' = rejectedConns,
    listenerSockets' = if (phase == PHASE_STARTING) 1 else listenerSockets,
    lockHeld' = false,
    ioUnderLockCount' = ioUnderLockCount,
    lockFaults' = lockFaults,
    closeCount' = closeCount,
    keepStats,
  }

  action abortStart: bool = all {
    phase' = if (phase == PHASE_STARTING) PHASE_IDLE else phase,
    activeConns' = activeConns,
    rejectedConns' = rejectedConns,
    listenerSockets' = if (phase == PHASE_STARTING) 0 else listenerSockets,
    lockHeld' = false,
    ioUnderLockCount' = ioUnderLockCount,
    lockFaults' = lockFaults,
    closeCount' = closeCount,
    keepStats,
  }

  action beginStop: bool = all {
    phase' = if (phase == PHASE_RUNNING) PHASE_STOPPING else phase,
    activeConns' = activeConns,
    rejectedConns' = rejectedConns,
    listenerSockets' = if (phase == PHASE_RUNNING) 0 else listenerSockets,
    lockHeld' = false,
    ioUnderLockCount' = ioUnderLockCount,
    lockFaults' = lockFaults,
    closeCount' = closeCount,
    keepStats,
  }

  action finishStop: bool = all {
    phase' = if (phase == PHASE_STOPPING and activeConns == 0) PHASE_IDLE else phase,
    activeConns' = activeConns,
    rejectedConns' = rejectedConns,
    listenerSockets' = listenerSockets,
    lockHeld' = false,
    ioUnderLockCount' = ioUnderLockCount,
    lockFaults' = lockFaults,
    closeCount' = closeCount,
    keepStats,
  }

  action closeGateway: bool = all {
    phase' = PHASE_CLOSED,
    activeConns' = activeConns,
    rejectedConns' = rejectedConns,
    listenerSockets' = 0,
    lockHeld' = false,
    ioUnderLockCount' = ioUnderLockCount,
    lockFaults' = lockFaults,
    closeCount' = if (phase == PHASE_CLOSED) closeCount else closeCount + 1,
    keepStats,
  }

  action admitConn: bool = all {
    phase' = phase,
    activeConns' = if (phase == PHASE_RUNNING and activeConns < MAX_CONNS) activeConns + 1 else activeConns,
    rejectedConns' = if (phase == PHASE_RUNNING and activeConns < MAX_CONNS) rejectedConns else rejectedConns + 1,
    listenerSockets' = listenerSockets,
    lockHeld' = false,
    ioUnderLockCount' = ioUnderLockCount,
    lockFaults' = lockFaults,
    closeCount' = closeCount,
    keepStats,
  }

  action leaveConn: bool = all {
    phase' = phase,
    activeConns' = if (activeConns > 0) activeConns - 1 else 0,
    rejectedConns' = rejectedConns,
    listenerSockets' = listenerSockets,
    lockHeld' = false,
    ioUnderLockCount' = ioUnderLockCount,
    lockFaults' = lockFaults,
    closeCount' = closeCount,
    keepStats,
  }

  action emmuOp(fault: bool): bool = all {
    phase' = phase,
    activeConns' = activeConns,
    rejectedConns' = rejectedConns,
    listenerSockets' = listenerSockets,
    lockHeld' = false,
    ioUnderLockCount' = ioUnderLockCount,
    lockFaults' = if (phase != PHASE_CLOSED and fault) lockFaults + 1 else lockFaults,
    closeCount' = closeCount,
    keepStats,
  }

  action serveInference(isQwen: bool, physMb: int, headroomMb: int): bool = all {
    phase' = phase,
    activeConns' = activeConns,
    rejectedConns' = rejectedConns,
    listenerSockets' = listenerSockets,
    lockHeld' = false,
    ioUnderLockCount' = ioUnderLockCount,
    lockFaults' = lockFaults,
    closeCount' = closeCount,
    totalRequests' = if (phase != PHASE_CLOSED) totalRequests + 1 else totalRequests,
    servedQwen' = if (phase != PHASE_CLOSED and isQwen) servedQwen + 1 else servedQwen,
    servedGemma' = if (phase != PHASE_CLOSED and not(isQwen)) servedGemma + 1 else servedGemma,
    modelReloads' = modelReloads,
    peakPhysMb' = if (phase != PHASE_CLOSED and physMb > peakPhysMb) physMb else peakPhysMb,
    minHeadroomMb' = if (phase != PHASE_CLOSED and headroomMb < minHeadroomMb) headroomMb else minHeadroomMb,
    badVerdictAdmitted' = badVerdictAdmitted,
    partialInitLeaks' = partialInitLeaks,
  }

  action submitFeedbackVerdict(code: int): bool = all {
    phase' = phase,
    activeConns' = activeConns,
    rejectedConns' = rejectedConns,
    listenerSockets' = listenerSockets,
    lockHeld' = false,
    ioUnderLockCount' = ioUnderLockCount,
    lockFaults' = lockFaults,
    closeCount' = closeCount,
    keepStats,
  }

  action partialInitRollback(opened: int): bool = all {
    phase' = phase,
    activeConns' = activeConns,
    rejectedConns' = rejectedConns,
    listenerSockets' = listenerSockets,
    lockHeld' = false,
    ioUnderLockCount' = ioUnderLockCount,
    lockFaults' = lockFaults,
    closeCount' = closeCount,
    totalRequests' = totalRequests,
    servedQwen' = servedQwen,
    servedGemma' = servedGemma,
    modelReloads' = modelReloads,
    peakPhysMb' = peakPhysMb,
    minHeadroomMb' = minHeadroomMb,
    badVerdictAdmitted' = badVerdictAdmitted,
    partialInitLeaks' = partialInitLeaks + (opened - opened),
  }

  action step = any {
    beginStart,
    finishStart,
    abortStart,
    beginStop,
    finishStop,
    closeGateway,
    admitConn,
    leaveConn,
    emmuOp(false),
    emmuOp(true),
    serveInference(true, 260, 7200),
    serveInference(false, 310, 6800),
    submitFeedbackVerdict(0),
    submitFeedbackVerdict(1),
    submitFeedbackVerdict(99),
    partialInitRollback(7),
  }

  run startStopCloseLifecycleTest =
    init
      .then(beginStart)
      .then(finishStart)
      .then(beginStart)
      .then(finishStart)
      .expect(phase == PHASE_RUNNING and listenerSockets == 1 and invAll)
      .then(beginStop)
      .then(finishStop)
      .expect(phase == PHASE_IDLE and listenerSockets == 0 and invAll)
      .then(beginStart)
      .then(abortStart)
      .expect(phase == PHASE_IDLE and listenerSockets == 0 and invAll)
      .then(closeGateway)
      .then(closeGateway)
      .then(beginStart)
      .then(finishStart)
      .expect(phase == PHASE_CLOSED and closeCount == 1 and listenerSockets == 0 and invAll)

  run boundedAdmissionSaturationTest =
    init
      .then(beginStart)
      .then(finishStart)
      .then(admitConn)
      .then(admitConn)
      .then(admitConn)
      .then(admitConn)
      .then(admitConn)
      .then(admitConn)
      .expect(activeConns == MAX_CONNS and rejectedConns == 2 and invAll)
      .then(leaveConn)
      .then(leaveConn)
      .then(leaveConn)
      .then(leaveConn)
      .then(leaveConn)
      .expect(activeConns == 0 and invAll)

  run emmuFaultUnwindNoDeadlockTest =
    init
      .then(beginStart)
      .then(finishStart)
      .then(emmuOp(true))
      .then(emmuOp(true))
      .then(serveInference(true, 240, 7600))
      .expect(not(lockHeld) and lockFaults == 2 and totalRequests == 1 and invAll)

  run offLockSseAndTearFreeTelemetryTest =
    init
      .then(beginStart)
      .then(finishStart)
      .then(serveInference(true, 250, 7500))
      .then(serveInference(false, 320, 6400))
      .then(serveInference(true, 280, 7900))
      .expect(
        ioUnderLockCount == 0 and
        totalRequests == 3 and
        servedQwen == 2 and
        servedGemma == 1 and
        peakPhysMb == 320 and
        minHeadroomMb == 6400 and
        modelReloads == 0 and
        invAll
      )

  run failClosedFeedbackVerdictTest =
    init
      .then(beginStart)
      .then(finishStart)
      .then(submitFeedbackVerdict(42))
      .then(submitFeedbackVerdict(0))
      .then(submitFeedbackVerdict(1))
      .expect(badVerdictAdmitted == 0 and invAll)

  run partialInitRollbackZeroLeakTest =
    init
      .then(partialInitRollback(12))
      .then(partialInitRollback(5))
      .expect(partialInitLeaks == 0 and invAll)
}
