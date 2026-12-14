// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ActorFullServerConvergenceSpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Actor Full Server Convergence.

module actor_full_server_convergence_adversarial {
  import actor_full_server_convergence_spec.* from "./actor_full_server_convergence_spec"

  action faultPostCloseRogueClient: bool = all {
    postCloseRogueClients' = (postCloseRogueClients + 1),
    gwPhase' = gwPhase, listenerOpen' = listenerOpen, acceptAlive' = acceptAlive, poolState' = poolState, poolInFlight' = poolInFlight, configPublished' = configPublished,
    liveConfigActors' = liveConfigActors, configStartPending' = configStartPending, wfAlive' = wfAlive, wfClosed' = wfClosed, wfInboxLen' = wfInboxLen, wfStagedLen' = wfStagedLen,
    wfFlushedTotal' = wfFlushedTotal, wfSubmittedAccepted' = wfSubmittedAccepted, wfPostCloseAccepted' = wfPostCloseAccepted, wfCompState' = wfCompState, wfCompMixup' = wfCompMixup, ppState' = ppState,
    ppProducerAlive' = ppProducerAlive, ppLayer' = ppLayer, ppCompState' = ppCompState, ppConsumerDeadlocked' = ppConsumerDeadlocked, ppProducerLeaked' = ppProducerLeaked,
  }

  action faultGatewayStoppedWithInFlight: bool = all {
    (poolInFlight > 0),
    gwPhase' = "stopped",
    listenerOpen' = listenerOpen, acceptAlive' = acceptAlive, poolState' = poolState, poolInFlight' = poolInFlight, postCloseRogueClients' = postCloseRogueClients, configPublished' = configPublished,
    liveConfigActors' = liveConfigActors, configStartPending' = configStartPending, wfAlive' = wfAlive, wfClosed' = wfClosed, wfInboxLen' = wfInboxLen, wfStagedLen' = wfStagedLen,
    wfFlushedTotal' = wfFlushedTotal, wfSubmittedAccepted' = wfSubmittedAccepted, wfPostCloseAccepted' = wfPostCloseAccepted, wfCompState' = wfCompState, wfCompMixup' = wfCompMixup, ppState' = ppState,
    ppProducerAlive' = ppProducerAlive, ppLayer' = ppLayer, ppCompState' = ppCompState, ppConsumerDeadlocked' = ppConsumerDeadlocked, ppProducerLeaked' = ppProducerLeaked,
  }

  action faultLeakedDuplicateConfigActor: bool = all {
    (configPublished == 1),
    liveConfigActors' = 2,
    gwPhase' = gwPhase, listenerOpen' = listenerOpen, acceptAlive' = acceptAlive, poolState' = poolState, poolInFlight' = poolInFlight, postCloseRogueClients' = postCloseRogueClients,
    configPublished' = configPublished, configStartPending' = configStartPending, wfAlive' = wfAlive, wfClosed' = wfClosed, wfInboxLen' = wfInboxLen, wfStagedLen' = wfStagedLen,
    wfFlushedTotal' = wfFlushedTotal, wfSubmittedAccepted' = wfSubmittedAccepted, wfPostCloseAccepted' = wfPostCloseAccepted, wfCompState' = wfCompState, wfCompMixup' = wfCompMixup, ppState' = ppState,
    ppProducerAlive' = ppProducerAlive, ppLayer' = ppLayer, ppCompState' = ppCompState, ppConsumerDeadlocked' = ppConsumerDeadlocked, ppProducerLeaked' = ppProducerLeaked,
  }

  action faultWavefrontDroppedItem: bool = all {
    (wfInboxLen > 0),
    wfInboxLen' = (wfInboxLen - 1),
    gwPhase' = gwPhase, listenerOpen' = listenerOpen, acceptAlive' = acceptAlive, poolState' = poolState, poolInFlight' = poolInFlight, postCloseRogueClients' = postCloseRogueClients,
    configPublished' = configPublished, liveConfigActors' = liveConfigActors, configStartPending' = configStartPending, wfAlive' = wfAlive, wfClosed' = wfClosed, wfStagedLen' = wfStagedLen,
    wfFlushedTotal' = wfFlushedTotal, wfSubmittedAccepted' = wfSubmittedAccepted, wfPostCloseAccepted' = wfPostCloseAccepted, wfCompState' = wfCompState, wfCompMixup' = wfCompMixup, ppState' = ppState,
    ppProducerAlive' = ppProducerAlive, ppLayer' = ppLayer, ppCompState' = ppCompState, ppConsumerDeadlocked' = ppConsumerDeadlocked, ppProducerLeaked' = ppProducerLeaked,
  }

  action faultWavefrontExitWithPendingCompletion: bool = all {
    (wfCompState.get(0) == "pending_flush"),
    wfAlive' = false,
    gwPhase' = gwPhase, listenerOpen' = listenerOpen, acceptAlive' = acceptAlive, poolState' = poolState, poolInFlight' = poolInFlight, postCloseRogueClients' = postCloseRogueClients,
    configPublished' = configPublished, liveConfigActors' = liveConfigActors, configStartPending' = configStartPending, wfClosed' = wfClosed, wfInboxLen' = wfInboxLen, wfStagedLen' = wfStagedLen,
    wfFlushedTotal' = wfFlushedTotal, wfSubmittedAccepted' = wfSubmittedAccepted, wfPostCloseAccepted' = wfPostCloseAccepted, wfCompState' = wfCompState, wfCompMixup' = wfCompMixup, ppState' = ppState,
    ppProducerAlive' = ppProducerAlive, ppLayer' = ppLayer, ppCompState' = ppCompState, ppConsumerDeadlocked' = ppConsumerDeadlocked, ppProducerLeaked' = ppProducerLeaked,
  }

  action faultPingPongCleanedProducerLeak: bool = all {
    ppProducerAlive,
    ppState' = "cleaned",
    gwPhase' = gwPhase, listenerOpen' = listenerOpen, acceptAlive' = acceptAlive, poolState' = poolState, poolInFlight' = poolInFlight, postCloseRogueClients' = postCloseRogueClients,
    configPublished' = configPublished, liveConfigActors' = liveConfigActors, configStartPending' = configStartPending, wfAlive' = wfAlive, wfClosed' = wfClosed, wfInboxLen' = wfInboxLen,
    wfStagedLen' = wfStagedLen, wfFlushedTotal' = wfFlushedTotal, wfSubmittedAccepted' = wfSubmittedAccepted, wfPostCloseAccepted' = wfPostCloseAccepted, wfCompState' = wfCompState, wfCompMixup' = wfCompMixup,
    ppProducerAlive' = ppProducerAlive, ppLayer' = ppLayer, ppCompState' = ppCompState, ppConsumerDeadlocked' = ppConsumerDeadlocked, ppProducerLeaked' = ppProducerLeaked,
  }

  run actorFullServerThreeRaceConvergenceTest =
    init
      .then(gwConfigStartBegin(0))
      .then(gwConfigStartBegin(1))
      .then(gwConfigStartCasResolve(1))
      .then(gwConfigStartCasResolve(0))
      .then(gwStart)
      .then(gwAcceptDispatch)
      .then(gwStopStepCloseListener)
      .then(gwStopStepJoinAccept)
      .then(gwClientFinish)
      .then(gwStopStepDrainPoolAndConfig)
      .then(wfSubmit)
      .then(wfSubmit)
      .then(wfBurstDrain)
      .then(wfRequestFlush(0))
      .then(wfRequestStop(1))
      .then(wfSubmit)
      .then(wfCompleteStop)
      .then(ppStart)
      .then(ppSendPrefetch)
      .then(ppProducerPostErr)
      .then(ppConsumerWaitCompletion)
      .then(ppFinallyStopAndJoin)
      .expect(and {
    allInvariants,
    (gwPhase == "stopped"),
    not(wfAlive),
    (wfFlushedTotal == 2),
    (ppState == "cleaned"),
    not(ppProducerAlive)
  })

  run faultPostCloseRogueClientRefutedTest =
    init
      .then(faultPostCloseRogueClient)
      .expect(not(allInvariants))

  run faultGatewayStoppedWithInFlightRefutedTest =
    init
      .then(gwStart)
      .then(gwAcceptDispatch)
      .then(faultGatewayStoppedWithInFlight)
      .expect(not(allInvariants))

  run faultLeakedDuplicateConfigActorRefutedTest =
    init
      .then(gwStart)
      .then(faultLeakedDuplicateConfigActor)
      .expect(not(allInvariants))

  run faultWavefrontDroppedItemRefutedTest =
    init
      .then(wfSubmit)
      .then(faultWavefrontDroppedItem)
      .expect(not(allInvariants))

  run faultWavefrontExitWithPendingCompletionRefutedTest =
    init
      .then(wfRequestFlush(0))
      .then(faultWavefrontExitWithPendingCompletion)
      .expect(not(allInvariants))

  run faultPingPongCleanedProducerLeakRefutedTest =
    init
      .then(ppStart)
      .then(faultPingPongCleanedProducerLeak)
      .expect(not(allInvariants))
}
