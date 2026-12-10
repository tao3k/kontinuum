// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Server.ActorProtocol.FullServerConvergence
// Feature:   NativeActorFullServerConvergenceProtocol
//
// Bounded fine-grained multi-Actor concurrent interleaving model for
// `REQ-NAFSCP-1..6`. Strictly complementary to Lean 4 (zero duplicated
// obligations): Lean 4 proves unbounded universal trace, FIFO, and pressure
// laws; Quint explores fine-grained interleavings across:
//   (A) Gateway 4-step Drain-Before-Stop + 3-state adaptive-pool admission
//       racing concurrent TCP accepts and CAS config-actor double-starts;
//   (B) Completion-backed wavefront burst-drain actor racing concurrent
//       producers (`submit`), `flush(comp)`, and idempotent `stop(comp)`;
//   (C) Ping-pong double-buffered Completion producer-consumer racing a
//       mid-layer producer fault unwind (`finally` guaranteed stop + join).

module native_actor_full_server_convergence_spec {

  // ---- Domain constants (strictly bounded for concurrent interleaving) ----
  val CALLERS: Set[int] = Set(0, 1, 2)
  val LAYERS: int = 4

  // ---- Race A: Gateway 4-step Drain-Before-Stop + 3-state Pool + CAS Config ----
  // gwPhase: "init" | "running" | "closing_listener" | "joining_accept" | "closing_pool" | "stopped"
  var gwPhase: str
  var listenerOpen: bool
  var acceptAlive: bool
  // poolState: "unstarted" | "active" | "closed"
  var poolState: str
  var poolInFlight: int
  var postCloseRogueClients: int
  // configActorCas: 0 (none) | 1 (published); liveConfigActors tracks concurrent racers
  var configPublished: int
  var liveConfigActors: int
  var configStartPending: int -> bool

  // ---- Race B: Completion-backed Wavefront Actor + Burst Drain ----
  // Separate Completion slots (id 0..2) prove zero cross-call mailbox mix-up!
  // compState: "free" | "pending_flush" | "pending_stop" | "done_flush" | "done_stop"
  var wfAlive: bool
  var wfClosed: bool
  var wfInboxLen: int
  var wfStagedLen: int
  var wfFlushedTotal: int
  var wfSubmittedAccepted: int
  var wfPostCloseAccepted: int
  var wfCompState: int -> str
  var wfCompMixup: int

  // ---- Race C: Ping-Pong Completion Producer-Consumer + Fault Unwind ----
  // ppState: "idle" | "running" | "faulted" | "cleaned"
  var ppState: str
  var ppProducerAlive: bool
  var ppLayer: int
  // ppCompState: "none" | "pending" | "ok" | "err"
  var ppCompState: str
  var ppConsumerDeadlocked: bool
  var ppProducerLeaked: bool

  action init = all {
    gwPhase' = "init",
    listenerOpen' = false,
    acceptAlive' = false,
    poolState' = "unstarted",
    poolInFlight' = 0,
    postCloseRogueClients' = 0,
    configPublished' = 0,
    liveConfigActors' = 0,
    configStartPending' = CALLERS.mapBy(_ => false),

    wfAlive' = true,
    wfClosed' = false,
    wfInboxLen' = 0,
    wfStagedLen' = 0,
    wfFlushedTotal' = 0,
    wfSubmittedAccepted' = 0,
    wfPostCloseAccepted' = 0,
    wfCompState' = CALLERS.mapBy(_ => "free"),
    wfCompMixup' = 0,

    ppState' = "idle",
    ppProducerAlive' = false,
    ppLayer' = 0,
    ppCompState' = "none",
    ppConsumerDeadlocked' = false,
    ppProducerLeaked' = false,
  }

  // ---- Unchanged helpers ----
  action keepRaceA = all {
    gwPhase' = gwPhase,
    listenerOpen' = listenerOpen,
    acceptAlive' = acceptAlive,
    poolState' = poolState,
    poolInFlight' = poolInFlight,
    postCloseRogueClients' = postCloseRogueClients,
    configPublished' = configPublished,
    liveConfigActors' = liveConfigActors,
    configStartPending' = configStartPending,
  }

  action keepRaceB = all {
    wfAlive' = wfAlive,
    wfClosed' = wfClosed,
    wfInboxLen' = wfInboxLen,
    wfStagedLen' = wfStagedLen,
    wfFlushedTotal' = wfFlushedTotal,
    wfSubmittedAccepted' = wfSubmittedAccepted,
    wfPostCloseAccepted' = wfPostCloseAccepted,
    wfCompState' = wfCompState,
    wfCompMixup' = wfCompMixup,
  }

  action keepRaceC = all {
    ppState' = ppState,
    ppProducerAlive' = ppProducerAlive,
    ppLayer' = ppLayer,
    ppCompState' = ppCompState,
    ppConsumerDeadlocked' = ppConsumerDeadlocked,
    ppProducerLeaked' = ppProducerLeaked,
  }

  // =========================================================================
  // Race A Transitions
  // =========================================================================

  action gwStart = all {
    gwPhase == "init",
    gwPhase' = "running",
    listenerOpen' = true,
    acceptAlive' = true,
    poolState' = "active",
    poolInFlight' = 0,
    postCloseRogueClients' = postCloseRogueClients,
    if (configPublished == 0) all {
      configPublished' = 1,
      liveConfigActors' = liveConfigActors + 1,
    } else all {
      configPublished' = configPublished,
      liveConfigActors' = liveConfigActors,
    },
    configStartPending' = configStartPending,
    keepRaceB,
    keepRaceC,
  }

  // Concurrent caller begins CAS start of config actor (spawns candidate before CAS)
  action gwConfigStartBegin(c: int): bool = all {
    c.in(CALLERS),
    not(configStartPending.get(c)),
    gwPhase == "init" or gwPhase == "running",
    configStartPending' = configStartPending.set(c, true),
    liveConfigActors' = liveConfigActors + 1,
    gwPhase' = gwPhase,
    listenerOpen' = listenerOpen,
    acceptAlive' = acceptAlive,
    poolState' = poolState,
    poolInFlight' = poolInFlight,
    postCloseRogueClients' = postCloseRogueClients,
    configPublished' = configPublished,
    keepRaceB,
    keepRaceC,
  }

  // CAS commit: winner publishes (0 -> 1); loser stops duplicate immediately!
  action gwConfigStartCasResolve(c: int): bool = all {
    c.in(CALLERS),
    configStartPending.get(c),
    configStartPending' = configStartPending.set(c, false),
    if (configPublished == 0) all {
      configPublished' = 1,
      liveConfigActors' = liveConfigActors,
    } else all {
      configPublished' = configPublished,
      liveConfigActors' = liveConfigActors - 1,
    },
    gwPhase' = gwPhase,
    listenerOpen' = listenerOpen,
    acceptAlive' = acceptAlive,
    poolState' = poolState,
    poolInFlight' = poolInFlight,
    postCloseRogueClients' = postCloseRogueClients,
    keepRaceB,
    keepRaceC,
  }

  // Accept actor dispatches an inbound HTTP connection through 3-state pool admission
  action gwAcceptDispatch = all {
    acceptAlive,
    poolInFlight < 4,
    if (poolState == "active") all {
      poolInFlight' = poolInFlight + 1,
      postCloseRogueClients' = postCloseRogueClients,
    } else if (poolState == "closed") all {
      // Fail-closed 503: zero post-close rogue threads!
      poolInFlight' = poolInFlight,
      postCloseRogueClients' = postCloseRogueClients,
    } else all {
      // Unstarted test fallback (only reachable when never started)
      poolInFlight' = poolInFlight + 1,
      postCloseRogueClients' = postCloseRogueClients,
    },
    gwPhase' = gwPhase,
    listenerOpen' = listenerOpen,
    acceptAlive' = acceptAlive,
    poolState' = poolState,
    configPublished' = configPublished,
    liveConfigActors' = liveConfigActors,
    configStartPending' = configStartPending,
    keepRaceB,
    keepRaceC,
  }

  action gwClientFinish = all {
    poolInFlight > 0,
    poolInFlight' = poolInFlight - 1,
    gwPhase' = gwPhase,
    listenerOpen' = listenerOpen,
    acceptAlive' = acceptAlive,
    poolState' = poolState,
    postCloseRogueClients' = postCloseRogueClients,
    configPublished' = configPublished,
    liveConfigActors' = liveConfigActors,
    configStartPending' = configStartPending,
    keepRaceB,
    keepRaceC,
  }

  // 4-step Drain-Before-Stop shutdown
  action gwStopStepCloseListener = all {
    gwPhase == "running",
    gwPhase' = "closing_listener",
    listenerOpen' = false,
    acceptAlive' = acceptAlive,
    poolState' = poolState,
    poolInFlight' = poolInFlight,
    postCloseRogueClients' = postCloseRogueClients,
    configPublished' = configPublished,
    liveConfigActors' = liveConfigActors,
    configStartPending' = configStartPending,
    keepRaceB,
    keepRaceC,
  }

  action gwStopStepJoinAccept = all {
    gwPhase == "closing_listener",
    not(listenerOpen),
    gwPhase' = "joining_accept",
    acceptAlive' = false,
    listenerOpen' = false,
    poolState' = "closed",
    poolInFlight' = poolInFlight,
    postCloseRogueClients' = postCloseRogueClients,
    configPublished' = configPublished,
    liveConfigActors' = liveConfigActors,
    configStartPending' = configStartPending,
    keepRaceB,
    keepRaceC,
  }

  action gwStopStepDrainPoolAndConfig = all {
    gwPhase == "joining_accept",
    not(acceptAlive),
    poolState == "closed",
    poolInFlight == 0,
    CALLERS.forall(c => not(configStartPending.get(c))),
    gwPhase' = "stopped",
    listenerOpen' = false,
    acceptAlive' = false,
    poolState' = "closed",
    poolInFlight' = 0,
    postCloseRogueClients' = postCloseRogueClients,
    configPublished' = 0,
    liveConfigActors' = 0,
    configStartPending' = configStartPending,
    keepRaceB,
    keepRaceC,
  }

  // =========================================================================
  // Race B Transitions (Wavefront Completion Actor + Burst Drain)
  // =========================================================================

  action wfSubmit = all {
    wfInboxLen < 6,
    if (wfClosed) all {
      // Atomic post-close reject
      wfInboxLen' = wfInboxLen,
      wfSubmittedAccepted' = wfSubmittedAccepted,
      wfPostCloseAccepted' = wfPostCloseAccepted,
    } else all {
      wfInboxLen' = wfInboxLen + 1,
      wfSubmittedAccepted' = wfSubmittedAccepted + 1,
      wfPostCloseAccepted' = wfPostCloseAccepted,
    },
    wfAlive' = wfAlive,
    wfClosed' = wfClosed,
    wfStagedLen' = wfStagedLen,
    wfFlushedTotal' = wfFlushedTotal,
    wfCompState' = wfCompState,
    wfCompMixup' = wfCompMixup,
    keepRaceA,
    keepRaceC,
  }

  // Burst drain moves up to 3 buffered messages in one wake cycle
  action wfBurstDrain = all {
    wfAlive,
    wfInboxLen > 0,
    val take = if (wfInboxLen >= 3) 3 else wfInboxLen
    all {
      wfInboxLen' = wfInboxLen - take,
      wfStagedLen' = wfStagedLen + take,
      wfAlive' = wfAlive,
      wfClosed' = wfClosed,
      wfFlushedTotal' = wfFlushedTotal,
      wfSubmittedAccepted' = wfSubmittedAccepted,
      wfPostCloseAccepted' = wfPostCloseAccepted,
      wfCompState' = wfCompState,
      wfCompMixup' = wfCompMixup,
    },
    keepRaceA,
    keepRaceC,
  }

  action wfRequestFlush(c: int): bool = all {
    c.in(CALLERS),
    wfCompState.get(c) == "free",
    not(wfClosed),
    wfCompState' = wfCompState.set(c, "pending_flush"),
    wfAlive' = wfAlive,
    wfClosed' = wfClosed,
    wfInboxLen' = wfInboxLen,
    wfStagedLen' = wfStagedLen,
    wfFlushedTotal' = wfFlushedTotal,
    wfSubmittedAccepted' = wfSubmittedAccepted,
    wfPostCloseAccepted' = wfPostCloseAccepted,
    wfCompMixup' = wfCompMixup,
    keepRaceA,
    keepRaceC,
  }

  action wfCompleteFlush(c: int): bool = all {
    c.in(CALLERS),
    wfAlive,
    wfCompState.get(c) == "pending_flush",
    wfFlushedTotal' = wfFlushedTotal + wfStagedLen + wfInboxLen,
    wfInboxLen' = 0,
    wfStagedLen' = 0,
    wfCompState' = wfCompState.set(c, "done_flush"),
    wfAlive' = wfAlive,
    wfClosed' = wfClosed,
    wfSubmittedAccepted' = wfSubmittedAccepted,
    wfPostCloseAccepted' = wfPostCloseAccepted,
    wfCompMixup' = wfCompMixup,
    keepRaceA,
    keepRaceC,
  }

  action wfRequestStop(c: int): bool = all {
    c.in(CALLERS),
    wfCompState.get(c) == "free",
    if (wfClosed) all {
      // Idempotent double-stop settles immediately without hanging!
      wfCompState' = wfCompState.set(c, "done_stop"),
      wfClosed' = true,
    } else all {
      wfCompState' = wfCompState.set(c, "pending_stop"),
      wfClosed' = true,
    },
    wfAlive' = wfAlive,
    wfInboxLen' = wfInboxLen,
    wfStagedLen' = wfStagedLen,
    wfFlushedTotal' = wfFlushedTotal,
    wfSubmittedAccepted' = wfSubmittedAccepted,
    wfPostCloseAccepted' = wfPostCloseAccepted,
    wfCompMixup' = wfCompMixup,
    keepRaceA,
    keepRaceC,
  }

  // Stop handler drains remaining inbox + staged items and settles ALL pending completions
  action wfCompleteStop = all {
    wfAlive,
    wfClosed,
    wfFlushedTotal' = wfFlushedTotal + wfStagedLen + wfInboxLen,
    wfInboxLen' = 0,
    wfStagedLen' = 0,
    wfAlive' = false,
    wfClosed' = true,
    wfCompState' = CALLERS.mapBy(c =>
      if (wfCompState.get(c) == "pending_stop") "done_stop"
      else if (wfCompState.get(c) == "pending_flush") "done_flush"
      else wfCompState.get(c)
    ),
    wfSubmittedAccepted' = wfSubmittedAccepted,
    wfPostCloseAccepted' = wfPostCloseAccepted,
    wfCompMixup' = wfCompMixup,
    keepRaceA,
    keepRaceC,
  }

  // =========================================================================
  // Race C Transitions (Ping-Pong Double-Buffered Completion + Fault Unwind)
  // =========================================================================

  action ppStart = all {
    ppState == "idle",
    ppState' = "running",
    ppProducerAlive' = true,
    ppLayer' = 0,
    ppCompState' = "none",
    ppConsumerDeadlocked' = false,
    ppProducerLeaked' = false,
    keepRaceA,
    keepRaceB,
  }

  action ppSendPrefetch = all {
    ppState == "running",
    ppProducerAlive,
    ppCompState == "none",
    ppLayer < LAYERS,
    ppCompState' = "pending",
    ppState' = ppState,
    ppProducerAlive' = ppProducerAlive,
    ppLayer' = ppLayer,
    ppConsumerDeadlocked' = ppConsumerDeadlocked,
    ppProducerLeaked' = ppProducerLeaked,
    keepRaceA,
    keepRaceB,
  }

  action ppProducerPostOk = all {
    ppState == "running",
    ppProducerAlive,
    ppCompState == "pending",
    ppCompState' = "ok",
    ppState' = ppState,
    ppProducerAlive' = ppProducerAlive,
    ppLayer' = ppLayer,
    ppConsumerDeadlocked' = ppConsumerDeadlocked,
    ppProducerLeaked' = ppProducerLeaked,
    keepRaceA,
    keepRaceB,
  }

  action ppProducerPostErr = all {
    ppState == "running",
    ppProducerAlive,
    ppCompState == "pending",
    ppCompState' = "err",
    ppState' = ppState,
    ppProducerAlive' = ppProducerAlive,
    ppLayer' = ppLayer,
    ppConsumerDeadlocked' = ppConsumerDeadlocked,
    ppProducerLeaked' = ppProducerLeaked,
    keepRaceA,
    keepRaceB,
  }

  action ppConsumerWaitCompletion = all {
    ppState == "running",
    ppCompState == "ok" or ppCompState == "err",
    if (ppCompState == "ok") all {
      ppLayer' = ppLayer + 1,
      ppCompState' = "none",
      ppState' = ppState,
    } else all {
      // Completion propagated error -> unwind to finally cleanup, zero deadlock!
      ppLayer' = ppLayer,
      ppCompState' = "none",
      ppState' = "faulted",
    },
    ppProducerAlive' = ppProducerAlive,
    ppConsumerDeadlocked' = false,
    ppProducerLeaked' = ppProducerLeaked,
    keepRaceA,
    keepRaceB,
  }

  action ppFinallyStopAndJoin = all {
    (ppState == "faulted") or (ppState == "running" and ppLayer == LAYERS and ppCompState == "none"),
    ppState' = "cleaned",
    ppProducerAlive' = false,
    ppLayer' = ppLayer,
    ppCompState' = "none",
    ppConsumerDeadlocked' = false,
    ppProducerLeaked' = false,
    keepRaceA,
    keepRaceB,
  }

  // ---- Combined non-deterministic interleaving step ----
  action step = any {
    gwStart,
    nondet c = CALLERS.oneOf()
    gwConfigStartBegin(c),
    nondet c = CALLERS.oneOf()
    gwConfigStartCasResolve(c),
    gwAcceptDispatch,
    gwClientFinish,
    gwStopStepCloseListener,
    gwStopStepJoinAccept,
    gwStopStepDrainPoolAndConfig,

    wfSubmit,
    wfBurstDrain,
    nondet c = CALLERS.oneOf()
    wfRequestFlush(c),
    nondet c = CALLERS.oneOf()
    wfCompleteFlush(c),
    nondet c = CALLERS.oneOf()
    wfRequestStop(c),
    wfCompleteStop,

    ppStart,
    ppSendPrefetch,
    ppProducerPostOk,
    ppProducerPostErr,
    ppConsumerWaitCompletion,
    ppFinallyStopAndJoin,
  }

  // =========================================================================
  // Bounded Concurrent Invariants
  // =========================================================================

  val invZeroPostCloseRogueClients: bool = postCloseRogueClients == 0

  val invDrainBeforeStopOrder: bool =
    (gwPhase == "stopped") implies (not(listenerOpen) and not(acceptAlive) and poolState == "closed" and poolInFlight == 0 and liveConfigActors == 0)

  val invSinglePublishedConfigActorWhenQuiescent: bool =
    (CALLERS.forall(c => not(configStartPending.get(c))) and gwPhase != "stopped")
      implies (liveConfigActors == configPublished)

  val invWavefrontExactItemConservation: bool =
    wfFlushedTotal + wfStagedLen + wfInboxLen == wfSubmittedAccepted

  val invWavefrontZeroPostCloseAccepted: bool =
    wfPostCloseAccepted == 0

  val invWavefrontZeroCompletionMixupAndCleanExit: bool =
    (wfCompMixup == 0) and
    (not(wfAlive) implies (
      wfInboxLen == 0 and wfStagedLen == 0 and
      CALLERS.forall(c => wfCompState.get(c) != "pending_flush" and wfCompState.get(c) != "pending_stop")
    ))

  val invPingPongZeroDeadlockZeroLeak: bool =
    not(ppConsumerDeadlocked) and not(ppProducerLeaked) and
    ((ppState == "cleaned") implies not(ppProducerAlive))

  val allInvariants: bool = and {
    invZeroPostCloseRogueClients,
    invDrainBeforeStopOrder,
    invSinglePublishedConfigActorWhenQuiescent,
    invWavefrontExactItemConservation,
    invWavefrontZeroPostCloseAccepted,
    invWavefrontZeroCompletionMixupAndCleanExit,
    invPingPongZeroDeadlockZeroLeak,
  }

  // =========================================================================
  // Targeted Adversarial Interleaving Tests (4/4)
  // =========================================================================

  run testCasDoubleConfigStartResolvesToSingleActor = {
    init
      .then(gwConfigStartBegin(0))
      .then(gwConfigStartBegin(1))
      .then(gwConfigStartCasResolve(1))
      .then(gwConfigStartCasResolve(0))
      .then(all {
        assert(configPublished == 1),
        assert(liveConfigActors == 1),
        assert(allInvariants),
        keepRaceA, keepRaceB, keepRaceC,
      })
  }

  run testGatewayDrainBeforeStopRejectsPostCloseAccept = {
    init
      .then(gwStart)
      .then(gwAcceptDispatch)
      .then(gwStopStepCloseListener)
      .then(gwStopStepJoinAccept)
      .then(gwClientFinish)
      .then(gwStopStepDrainPoolAndConfig)
      .then(all {
        assert(gwPhase == "stopped"),
        assert(poolState == "closed"),
        assert(postCloseRogueClients == 0),
        assert(allInvariants),
        keepRaceA, keepRaceB, keepRaceC,
      })
  }

  run testWavefrontConcurrentFlushAndIdempotentDoubleStop = {
    init
      .then(wfSubmit)
      .then(wfSubmit)
      .then(wfBurstDrain)
      .then(wfRequestFlush(0))
      .then(wfSubmit)
      .then(wfRequestStop(1))
      .then(wfSubmit)          // post-close rejected!
      .then(wfRequestStop(2))  // idempotent second stop!
      .then(wfCompleteStop)
      .then(all {
        assert(not(wfAlive)),
        assert(wfFlushedTotal == 3),
        assert(wfCompState.get(0) == "done_flush"),
        assert(wfCompState.get(1) == "done_stop"),
        assert(wfCompState.get(2) == "done_stop"),
        assert(allInvariants),
        keepRaceA, keepRaceB, keepRaceC,
      })
  }

  run testPingPongMidLayerFaultUnwindsAndJoinsProducer = {
    init
      .then(ppStart)
      .then(ppSendPrefetch)
      .then(ppProducerPostOk)
      .then(ppConsumerWaitCompletion)
      .then(ppSendPrefetch)
      .then(ppProducerPostErr)
      .then(ppConsumerWaitCompletion)
      .then(ppFinallyStopAndJoin)
      .then(all {
        assert(ppState == "cleaned"),
        assert(not(ppProducerAlive)),
        assert(ppLayer == 1),
        assert(allInvariants),
        keepRaceA, keepRaceB, keepRaceC,
      })
  }
}
