// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ActorDirectForwardDispatchSpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Actor Direct-Forward Dispatch.

module actor_direct_forward_dispatch_adversarial {
  import actor_direct_forward_dispatch_spec.* from "./actor_direct_forward_dispatch_spec"

  action faultAccountingInFlightDrift: bool = all {
    poolInFlight' = (poolInFlight + 1),
    callerState' = callerState, callerWorker' = callerWorker, workerState' = workerState, workerQueue' = workerQueue, workerRunningReq' = workerRunningReq, workerStopSent' = workerStopSent,
    poolClosed' = poolClosed, poolDrainPosted' = poolDrainPosted, poolAdmitted' = poolAdmitted, poolSettledOk' = poolSettledOk, poolSettledErr' = poolSettledErr, poolRejectedClosed' = poolRejectedClosed,
    rrCursor' = rrCursor, fwdState' = fwdState, fwdExpectedSeq' = fwdExpectedSeq, fwdHandledCas' = fwdHandledCas, fwdDeliveredCnt' = fwdDeliveredCnt, fwdDupSuppressed' = fwdDupSuppressed,
    fwdStaleRejected' = fwdStaleRejected, fwdThreadSpawns' = fwdThreadSpawns,
  }

  action faultStopWorkerBeforeDrain: bool = all {
    not(poolDrainPosted),
    workerStopSent' = workerStopSent.set(0, true),
    callerState' = callerState, callerWorker' = callerWorker, workerState' = workerState, workerQueue' = workerQueue, workerRunningReq' = workerRunningReq, poolClosed' = poolClosed,
    poolInFlight' = poolInFlight, poolDrainPosted' = poolDrainPosted, poolAdmitted' = poolAdmitted, poolSettledOk' = poolSettledOk, poolSettledErr' = poolSettledErr, poolRejectedClosed' = poolRejectedClosed,
    rrCursor' = rrCursor, fwdState' = fwdState, fwdExpectedSeq' = fwdExpectedSeq, fwdHandledCas' = fwdHandledCas, fwdDeliveredCnt' = fwdDeliveredCnt, fwdDupSuppressed' = fwdDupSuppressed,
    fwdStaleRejected' = fwdStaleRejected, fwdThreadSpawns' = fwdThreadSpawns,
  }

  action faultJoinWorkerWithPendingWork: bool = all {
    (workerQueue.get(0).length() > 0),
    workerState' = workerState.set(0, "joined"),
    callerState' = callerState, callerWorker' = callerWorker, workerQueue' = workerQueue, workerRunningReq' = workerRunningReq, workerStopSent' = workerStopSent, poolClosed' = poolClosed,
    poolInFlight' = poolInFlight, poolDrainPosted' = poolDrainPosted, poolAdmitted' = poolAdmitted, poolSettledOk' = poolSettledOk, poolSettledErr' = poolSettledErr, poolRejectedClosed' = poolRejectedClosed,
    rrCursor' = rrCursor, fwdState' = fwdState, fwdExpectedSeq' = fwdExpectedSeq, fwdHandledCas' = fwdHandledCas, fwdDeliveredCnt' = fwdDeliveredCnt, fwdDupSuppressed' = fwdDupSuppressed,
    fwdStaleRejected' = fwdStaleRejected, fwdThreadSpawns' = fwdThreadSpawns,
  }

  action faultDirectForwardDoubleDelivery: bool = all {
    fwdHandledCas.get(0),
    fwdDeliveredCnt' = fwdDeliveredCnt.set(0, 2),
    callerState' = callerState, callerWorker' = callerWorker, workerState' = workerState, workerQueue' = workerQueue, workerRunningReq' = workerRunningReq, workerStopSent' = workerStopSent,
    poolClosed' = poolClosed, poolInFlight' = poolInFlight, poolDrainPosted' = poolDrainPosted, poolAdmitted' = poolAdmitted, poolSettledOk' = poolSettledOk, poolSettledErr' = poolSettledErr,
    poolRejectedClosed' = poolRejectedClosed, rrCursor' = rrCursor, fwdState' = fwdState, fwdExpectedSeq' = fwdExpectedSeq, fwdHandledCas' = fwdHandledCas, fwdDupSuppressed' = fwdDupSuppressed,
    fwdStaleRejected' = fwdStaleRejected, fwdThreadSpawns' = fwdThreadSpawns,
  }

  action faultDirectForwardThreadSpawnLeak: bool = all {
    fwdThreadSpawns' = (fwdThreadSpawns + 1),
    callerState' = callerState, callerWorker' = callerWorker, workerState' = workerState, workerQueue' = workerQueue, workerRunningReq' = workerRunningReq, workerStopSent' = workerStopSent,
    poolClosed' = poolClosed, poolInFlight' = poolInFlight, poolDrainPosted' = poolDrainPosted, poolAdmitted' = poolAdmitted, poolSettledOk' = poolSettledOk, poolSettledErr' = poolSettledErr,
    poolRejectedClosed' = poolRejectedClosed, rrCursor' = rrCursor, fwdState' = fwdState, fwdExpectedSeq' = fwdExpectedSeq, fwdHandledCas' = fwdHandledCas, fwdDeliveredCnt' = fwdDeliveredCnt,
    fwdDupSuppressed' = fwdDupSuppressed, fwdStaleRejected' = fwdStaleRejected,
  }

  run actorDirectForwardFullConvergenceTest =
    init
      .then(callerSubmit(0))
      .then(closerSetClosedBit)
      .then(callerSubmit(1))
      .then(workerDequeue(0))
      .then(workerFinishReply(0, false))
      .then(closerSendStop(0))
      .then(closerSendStop(1))
      .then(closerJoinWorker(0))
      .then(closerJoinWorker(1))
      .then(routerDirectForward(0))
      .then(directForwardCallback(0, 999, false))
      .then(directForwardCallback(0, 10, false))
      .then(directForwardCallback(0, 10, true))
      .expect(and {
    invAll,
    poolDrainPosted,
    (poolInFlight == 0),
    (poolRejectedClosed == 1),
    (fwdDeliveredCnt.get(0) == 1),
    (fwdThreadSpawns == 0)
  })

  run faultAccountingInFlightDriftRefutedTest =
    init
      .then(faultAccountingInFlightDrift)
      .expect(not(invAll))

  run faultStopWorkerBeforeDrainRefutedTest =
    init
      .then(callerSubmit(0))
      .then(faultStopWorkerBeforeDrain)
      .expect(not(invAll))

  run faultJoinWorkerWithPendingWorkRefutedTest =
    init
      .then(callerSubmit(0))
      .then(faultJoinWorkerWithPendingWork)
      .expect(not(invAll))

  run faultDirectForwardDoubleDeliveryRefutedTest =
    init
      .then(routerDirectForward(0))
      .then(directForwardCallback(0, 10, false))
      .then(faultDirectForwardDoubleDelivery)
      .expect(not(invAll))

  run faultDirectForwardThreadSpawnLeakRefutedTest =
    init
      .then(faultDirectForwardThreadSpawnLeak)
      .expect(not(invAll))
}
