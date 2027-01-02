// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Red-Blue Adversarial Specification:
//   Actor Control-Plane Fault Accounting & Eager POO Prototype Materialization
//
// Positive model (`step`) verifies `InvSafe`.
// Five negative mutants (`stepMut1`..`stepMut5`) inject silent catch drops or
// unmaterialized static POO prototypes and must all be refuted by `InvSafe`.

module actor_control_plane_fault_accounting_and_prototype_materialization_negative_mutants {
  var inflight: int
  var closed: bool
  var replyDelivered: int
  var replyFaults: int
  var silentReplyDrops: int
  var probeFaults: int
  var silentProbeDrops: int
  var shutdownFaults: int
  var silentShutdownDrops: int
  var shardDepth: int
  var protoLazyCount: int
  var coldLookupRaces: int

  action init = all {
    inflight' = 0,
    closed' = false,
    replyDelivered' = 0,
    replyFaults' = 0,
    silentReplyDrops' = 0,
    probeFaults' = 0,
    silentProbeDrops' = 0,
    shutdownFaults' = 0,
    silentShutdownDrops' = 0,
    shardDepth' = 0,
    protoLazyCount' = 0,
    coldLookupRaces' = 0,
  }

  action admitDispatch = all {
    not(closed),
    inflight < 8,
    inflight' = inflight + 1,
    closed' = closed,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults,
    silentReplyDrops' = silentReplyDrops,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = coldLookupRaces,
  }

  action settleDispatchOk = all {
    inflight > 0,
    inflight' = inflight - 1,
    closed' = closed,
    replyDelivered' = replyDelivered + 1,
    replyFaults' = replyFaults,
    silentReplyDrops' = silentReplyDrops,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = coldLookupRaces,
  }

  action settleDispatchReplyFault = all {
    inflight > 0,
    inflight' = inflight - 1,
    closed' = closed,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults + 1,
    silentReplyDrops' = silentReplyDrops,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = coldLookupRaces,
  }

  action rejectClosedReplyFault = all {
    closed,
    inflight' = inflight,
    closed' = closed,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults + 1,
    silentReplyDrops' = silentReplyDrops,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = coldLookupRaces,
  }

  action reserveCredit = all {
    shardDepth < 8,
    inflight' = inflight,
    closed' = closed,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults,
    silentReplyDrops' = silentReplyDrops,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth + 1,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = coldLookupRaces,
  }

  action releaseAndReplyFault = all {
    shardDepth > 0,
    inflight' = inflight,
    closed' = closed,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults + 1,
    silentReplyDrops' = silentReplyDrops,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth - 1,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = coldLookupRaces,
  }

  action probeTelemetryFault = all {
    inflight' = inflight,
    closed' = closed,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults,
    silentReplyDrops' = silentReplyDrops,
    probeFaults' = probeFaults + 1,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = coldLookupRaces,
  }

  action beginClose = all {
    not(closed),
    inflight' = inflight,
    closed' = true,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults,
    silentReplyDrops' = silentReplyDrops,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = coldLookupRaces,
  }

  action closeConvergenceRpcFault = all {
    closed,
    inflight == 0,
    inflight' = inflight,
    closed' = closed,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults,
    silentReplyDrops' = silentReplyDrops,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults + 1,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = coldLookupRaces,
  }

  action concurrentProtoRead = all {
    inflight' = inflight,
    closed' = closed,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults,
    silentReplyDrops' = silentReplyDrops,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = if (protoLazyCount > 0) coldLookupRaces + 1 else coldLookupRaces,
  }

  action step = any {
    admitDispatch,
    settleDispatchOk,
    settleDispatchReplyFault,
    rejectClosedReplyFault,
    reserveCredit,
    releaseAndReplyFault,
    probeTelemetryFault,
    beginClose,
    closeConvergenceRpcFault,
    concurrentProtoRead,
  }

  // Negative Mutant 1: Silent dispatch-pool reply catch drops fault uncounted.
  action mut1SilentDispatchReply = all {
    inflight > 0,
    inflight' = inflight - 1,
    closed' = closed,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults,
    silentReplyDrops' = silentReplyDrops + 1,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = coldLookupRaces,
  }

  // Negative Mutant 2: Silent supervisor reply catch drops fault uncounted.
  action mut2SilentSupervisorReply = all {
    shardDepth > 0,
    inflight' = inflight,
    closed' = closed,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults,
    silentReplyDrops' = silentReplyDrops + 1,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth - 1,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = coldLookupRaces,
  }

  // Negative Mutant 3: Silent hardware telemetry probe catch drops fault uncounted.
  action mut3SilentProbeFault = all {
    inflight' = inflight,
    closed' = closed,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults,
    silentReplyDrops' = silentReplyDrops,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops + 1,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = coldLookupRaces,
  }

  // Negative Mutant 4: Silent convergence shutdown RPC catch drops fault uncounted.
  action mut4SilentShutdownRpc = all {
    closed,
    inflight == 0,
    inflight' = inflight,
    closed' = closed,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults,
    silentReplyDrops' = silentReplyDrops,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops + 1,
    shardDepth' = shardDepth,
    protoLazyCount' = protoLazyCount,
    coldLookupRaces' = coldLookupRaces,
  }

  // Negative Mutant 5: Static POO prototype left unmaterialized causes concurrent race.
  action mut5LazyStaticProtoRace = all {
    inflight' = inflight,
    closed' = closed,
    replyDelivered' = replyDelivered,
    replyFaults' = replyFaults,
    silentReplyDrops' = silentReplyDrops,
    probeFaults' = probeFaults,
    silentProbeDrops' = silentProbeDrops,
    shutdownFaults' = shutdownFaults,
    silentShutdownDrops' = silentShutdownDrops,
    shardDepth' = shardDepth,
    protoLazyCount' = protoLazyCount + 1,
    coldLookupRaces' = coldLookupRaces + 1,
  }

  action stepMut1 = any { step, mut1SilentDispatchReply }
  action stepMut2 = any { step, mut2SilentSupervisorReply }
  action stepMut3 = any { step, mut3SilentProbeFault }
  action stepMut4 = any { step, mut4SilentShutdownRpc }
  action stepMut5 = any { step, mut5LazyStaticProtoRace }

  val InvSafe = and {
    inflight >= 0,
    shardDepth >= 0,
    silentReplyDrops == 0,
    silentProbeDrops == 0,
    silentShutdownDrops == 0,
    protoLazyCount == 0,
    coldLookupRaces == 0,
  }
}
