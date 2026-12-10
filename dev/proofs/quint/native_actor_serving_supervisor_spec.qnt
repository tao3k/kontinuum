// Namespace: Kontinuum.Specs.NativeActorServingSupervisorProtocol
// Feature:   Bounded fine-grained multi-Actor interleaving model for
//            NativeActorServingSupervisorProtocol:
//              (A) Startup publication barrier (`supReady`) vs. coordinator shard wakeup
//              (B) Pre-enqueue atomic admission (`packedInFlight`) racing with
//                  supervisor `stop` Drain-Before-Stop (eliminates pre-increment
//                  `activeTurns == 0` premature resource teardown + exception unwind)
//              (C) Event-driven gossip actor burst drain racing with immediate
//                  `stop-gossip` sentinel (zero timed poll wakeups, zero pre-stop drop)

module native_actor_serving_supervisor_spec {
  // ---- Subsystem A & B: Coordinator Shards + Persistent Dispatch Pool + Teardown ----
  var supPublished: bool
  var coordAwake: Set[int]
  var coordSawUninit: bool

  var supClosed: bool
  var poolInFlight: int
  var laneBQueued: int
  var laneBFlushed: bool
  var resourcesClosed: bool
  var useAfterCloseCount: int

  // Per-caller bounded request state (2 concurrent callers: 1, 2)
  // "idle" | "admitted_queued" | "running_turn" | "replied_ok" | "replied_unwind" | "rejected_closed"
  var reqState: int -> str
  var replyCount: int -> int

  // ---- Subsystem C: Event-Driven Gossip Actor (Zero Poll Wakeups) ----
  // 2 proposals sent before sentinel (1, 2), optional late proposal after sentinel (3)
  var gossipQueue: List[int]        // positive = proposal id, 0 = stopSentinel
  var gossipSentinelSent: bool
  var gossipStopped: bool
  var gossipIngested: Set[int]
  var gossipPreStopProposals: Set[int]
  var gossipPollWakeups: int
  var nextProposalId: int

  action init = all {
    supPublished' = false,
    coordAwake' = Set(),
    coordSawUninit' = false,

    supClosed' = false,
    poolInFlight' = 0,
    laneBQueued' = 0,
    laneBFlushed' = false,
    resourcesClosed' = false,
    useAfterCloseCount' = 0,

    reqState' = Map(1 -> "idle", 2 -> "idle"),
    replyCount' = Map(1 -> 0, 2 -> 0),

    gossipQueue' = List(),
    gossipSentinelSent' = false,
    gossipStopped' = false,
    gossipIngested' = Set(),
    gossipPreStopProposals' = Set(),
    gossipPollWakeups' = 0,
    nextProposalId' = 1
  }

  // ---- A: Startup Publication Barrier ----
  action publishSupervisorHandle = all {
    not(supPublished),
    supPublished' = true,
    coordAwake' = coordAwake,
    coordSawUninit' = coordSawUninit,
    supClosed' = supClosed,
    poolInFlight' = poolInFlight,
    laneBQueued' = laneBQueued,
    laneBFlushed' = laneBFlushed,
    resourcesClosed' = resourcesClosed,
    useAfterCloseCount' = useAfterCloseCount,
    reqState' = reqState,
    replyCount' = replyCount,
    gossipQueue' = gossipQueue,
    gossipSentinelSent' = gossipSentinelSent,
    gossipStopped' = gossipStopped,
    gossipIngested' = gossipIngested,
    gossipPreStopProposals' = gossipPreStopProposals,
    gossipPollWakeups' = gossipPollWakeups,
    nextProposalId' = nextProposalId
  }

  action wakeCoordinatorShard(sid: int): bool = all {
    sid.in(Set(1, 2)),
    not(sid.in(coordAwake)),
    // Barrier: coordinator MUST wait on `supReady` completion before reading handle!
    supPublished,
    coordAwake' = coordAwake.union(Set(sid)),
    coordSawUninit' = if (not(supPublished)) true else coordSawUninit,
    supPublished' = supPublished,
    supClosed' = supClosed,
    poolInFlight' = poolInFlight,
    laneBQueued' = laneBQueued,
    laneBFlushed' = laneBFlushed,
    resourcesClosed' = resourcesClosed,
    useAfterCloseCount' = useAfterCloseCount,
    reqState' = reqState,
    replyCount' = replyCount,
    gossipQueue' = gossipQueue,
    gossipSentinelSent' = gossipSentinelSent,
    gossipStopped' = gossipStopped,
    gossipIngested' = gossipIngested,
    gossipPreStopProposals' = gossipPreStopProposals,
    gossipPollWakeups' = gossipPollWakeups,
    nextProposalId' = nextProposalId
  }

  // ---- B: Pre-Enqueue Atomic Admission, Worker Execution/Unwind, Drain-Before-Stop ----
  action submitTurn(cid: int): bool = all {
    cid.in(Set(1, 2)),
    reqState.get(cid) == "idle",
    coordAwake.size() > 0,
    if (not(supClosed)) all {
      poolInFlight' = poolInFlight + 1,
      reqState' = reqState.set(cid, "admitted_queued"),
      replyCount' = replyCount
    } else all {
      poolInFlight' = poolInFlight,
      reqState' = reqState.set(cid, "rejected_closed"),
      replyCount' = replyCount.set(cid, replyCount.get(cid) + 1)
    },
    supPublished' = supPublished,
    coordAwake' = coordAwake,
    coordSawUninit' = coordSawUninit,
    supClosed' = supClosed,
    laneBQueued' = laneBQueued,
    laneBFlushed' = laneBFlushed,
    resourcesClosed' = resourcesClosed,
    useAfterCloseCount' = useAfterCloseCount,
    gossipQueue' = gossipQueue,
    gossipSentinelSent' = gossipSentinelSent,
    gossipStopped' = gossipStopped,
    gossipIngested' = gossipIngested,
    gossipPreStopProposals' = gossipPreStopProposals,
    gossipPollWakeups' = gossipPollWakeups,
    nextProposalId' = nextProposalId
  }

  action workerStartTurn(cid: int): bool = all {
    cid.in(Set(1, 2)),
    reqState.get(cid) == "admitted_queued",
    // Worker touches ledger/backbone/childSup — detect any use-after-close!
    useAfterCloseCount' = if (resourcesClosed) useAfterCloseCount + 1 else useAfterCloseCount,
    reqState' = reqState.set(cid, "running_turn"),
    supPublished' = supPublished,
    coordAwake' = coordAwake,
    coordSawUninit' = coordSawUninit,
    supClosed' = supClosed,
    poolInFlight' = poolInFlight,
    laneBQueued' = laneBQueued,
    laneBFlushed' = laneBFlushed,
    resourcesClosed' = resourcesClosed,
    replyCount' = replyCount,
    gossipQueue' = gossipQueue,
    gossipSentinelSent' = gossipSentinelSent,
    gossipStopped' = gossipStopped,
    gossipIngested' = gossipIngested,
    gossipPreStopProposals' = gossipPreStopProposals,
    gossipPollWakeups' = gossipPollWakeups,
    nextProposalId' = nextProposalId
  }

  action workerFinishTurnNormal(cid: int): bool = all {
    cid.in(Set(1, 2)),
    reqState.get(cid) == "running_turn",
    poolInFlight > 0,
    useAfterCloseCount' = if (resourcesClosed) useAfterCloseCount + 1 else useAfterCloseCount,
    poolInFlight' = poolInFlight - 1,
    laneBQueued' = if (not(supClosed)) laneBQueued + 1 else laneBQueued,
    reqState' = reqState.set(cid, "replied_ok"),
    replyCount' = replyCount.set(cid, replyCount.get(cid) + 1),
    supPublished' = supPublished,
    coordAwake' = coordAwake,
    coordSawUninit' = coordSawUninit,
    supClosed' = supClosed,
    laneBFlushed' = laneBFlushed,
    resourcesClosed' = resourcesClosed,
    gossipQueue' = gossipQueue,
    gossipSentinelSent' = gossipSentinelSent,
    gossipStopped' = gossipStopped,
    gossipIngested' = gossipIngested,
    gossipPreStopProposals' = gossipPreStopProposals,
    gossipPollWakeups' = gossipPollWakeups,
    nextProposalId' = nextProposalId
  }

  action workerFinishTurnUnwind(cid: int): bool = all {
    cid.in(Set(1, 2)),
    reqState.get(cid) == "running_turn",
    poolInFlight > 0,
    useAfterCloseCount' = if (resourcesClosed) useAfterCloseCount + 1 else useAfterCloseCount,
    poolInFlight' = poolInFlight - 1,
    reqState' = reqState.set(cid, "replied_unwind"),
    replyCount' = replyCount.set(cid, replyCount.get(cid) + 1),
    supPublished' = supPublished,
    coordAwake' = coordAwake,
    coordSawUninit' = coordSawUninit,
    supClosed' = supClosed,
    laneBQueued' = laneBQueued,
    laneBFlushed' = laneBFlushed,
    resourcesClosed' = resourcesClosed,
    gossipQueue' = gossipQueue,
    gossipSentinelSent' = gossipSentinelSent,
    gossipStopped' = gossipStopped,
    gossipIngested' = gossipIngested,
    gossipPreStopProposals' = gossipPreStopProposals,
    gossipPollWakeups' = gossipPollWakeups,
    nextProposalId' = nextProposalId
  }

  action initiateSupervisorStop = all {
    not(supClosed),
    supClosed' = true,
    supPublished' = supPublished,
    coordAwake' = coordAwake,
    coordSawUninit' = coordSawUninit,
    poolInFlight' = poolInFlight,
    laneBQueued' = laneBQueued,
    laneBFlushed' = laneBFlushed,
    resourcesClosed' = resourcesClosed,
    useAfterCloseCount' = useAfterCloseCount,
    reqState' = reqState,
    replyCount' = replyCount,
    gossipQueue' = gossipQueue,
    gossipSentinelSent' = gossipSentinelSent,
    gossipStopped' = gossipStopped,
    gossipIngested' = gossipIngested,
    gossipPreStopProposals' = gossipPreStopProposals,
    gossipPollWakeups' = gossipPollWakeups,
    nextProposalId' = nextProposalId
  }

  action drainLaneBOne = all {
    laneBQueued > 0,
    not(resourcesClosed),
    laneBQueued' = laneBQueued - 1,
    supPublished' = supPublished,
    coordAwake' = coordAwake,
    coordSawUninit' = coordSawUninit,
    supClosed' = supClosed,
    poolInFlight' = poolInFlight,
    laneBFlushed' = laneBFlushed,
    resourcesClosed' = resourcesClosed,
    useAfterCloseCount' = useAfterCloseCount,
    reqState' = reqState,
    replyCount' = replyCount,
    gossipQueue' = gossipQueue,
    gossipSentinelSent' = gossipSentinelSent,
    gossipStopped' = gossipStopped,
    gossipIngested' = gossipIngested,
    gossipPreStopProposals' = gossipPreStopProposals,
    gossipPollWakeups' = gossipPollWakeups,
    nextProposalId' = nextProposalId
  }

  action completeLaneBFlush = all {
    supClosed,
    poolInFlight == 0,
    laneBQueued == 0,
    not(laneBFlushed),
    laneBFlushed' = true,
    supPublished' = supPublished,
    coordAwake' = coordAwake,
    coordSawUninit' = coordSawUninit,
    supClosed' = supClosed,
    poolInFlight' = poolInFlight,
    laneBQueued' = laneBQueued,
    resourcesClosed' = resourcesClosed,
    useAfterCloseCount' = useAfterCloseCount,
    reqState' = reqState,
    replyCount' = replyCount,
    gossipQueue' = gossipQueue,
    gossipSentinelSent' = gossipSentinelSent,
    gossipStopped' = gossipStopped,
    gossipIngested' = gossipIngested,
    gossipPreStopProposals' = gossipPreStopProposals,
    gossipPollWakeups' = gossipPollWakeups,
    nextProposalId' = nextProposalId
  }

  action closeSupervisorResources = all {
    supClosed,
    poolInFlight == 0,
    laneBFlushed,
    not(resourcesClosed),
    resourcesClosed' = true,
    supPublished' = supPublished,
    coordAwake' = coordAwake,
    coordSawUninit' = coordSawUninit,
    supClosed' = supClosed,
    poolInFlight' = poolInFlight,
    laneBQueued' = laneBQueued,
    laneBFlushed' = laneBFlushed,
    useAfterCloseCount' = useAfterCloseCount,
    reqState' = reqState,
    replyCount' = replyCount,
    gossipQueue' = gossipQueue,
    gossipSentinelSent' = gossipSentinelSent,
    gossipStopped' = gossipStopped,
    gossipIngested' = gossipIngested,
    gossipPreStopProposals' = gossipPreStopProposals,
    gossipPollWakeups' = gossipPollWakeups,
    nextProposalId' = nextProposalId
  }

  // ---- C: Event-Driven Gossip Actor Burst Drain & Sentinel ----
  action sendGossipProposal = {
    val pid = nextProposalId
    all {
      nextProposalId <= 3,
      gossipQueue' = gossipQueue.append(pid),
      gossipPreStopProposals' =
        if (not(gossipSentinelSent)) gossipPreStopProposals.union(Set(pid))
        else gossipPreStopProposals,
      nextProposalId' = nextProposalId + 1,
      supPublished' = supPublished,
      coordAwake' = coordAwake,
      coordSawUninit' = coordSawUninit,
      supClosed' = supClosed,
      poolInFlight' = poolInFlight,
      laneBQueued' = laneBQueued,
      laneBFlushed' = laneBFlushed,
      resourcesClosed' = resourcesClosed,
      useAfterCloseCount' = useAfterCloseCount,
      reqState' = reqState,
      replyCount' = replyCount,
      gossipSentinelSent' = gossipSentinelSent,
      gossipStopped' = gossipStopped,
      gossipIngested' = gossipIngested,
      gossipPollWakeups' = gossipPollWakeups
    }
  }

  action sendGossipStopSentinel = all {
    not(gossipSentinelSent),
    gossipSentinelSent' = true,
    gossipQueue' = gossipQueue.append(0),
    supPublished' = supPublished,
    coordAwake' = coordAwake,
    coordSawUninit' = coordSawUninit,
    supClosed' = supClosed,
    poolInFlight' = poolInFlight,
    laneBQueued' = laneBQueued,
    laneBFlushed' = laneBFlushed,
    resourcesClosed' = resourcesClosed,
    useAfterCloseCount' = useAfterCloseCount,
    reqState' = reqState,
    replyCount' = replyCount,
    gossipStopped' = gossipStopped,
    gossipIngested' = gossipIngested,
    gossipPreStopProposals' = gossipPreStopProposals,
    gossipPollWakeups' = gossipPollWakeups,
    nextProposalId' = nextProposalId
  }

  action gossipActorTakeOne = {
    val headMsg = gossipQueue.head()
    val tailQueue = gossipQueue.tail()
    all {
      not(gossipStopped),
      gossipQueue.length() > 0,
      if (headMsg == 0) all {
        gossipStopped' = true,
        gossipIngested' = gossipIngested,
        gossipQueue' = tailQueue
      } else all {
        gossipStopped' = false,
        gossipIngested' = gossipIngested.union(Set(headMsg)),
        gossipQueue' = tailQueue
      },
      supPublished' = supPublished,
      coordAwake' = coordAwake,
      coordSawUninit' = coordSawUninit,
      supClosed' = supClosed,
      poolInFlight' = poolInFlight,
      laneBQueued' = laneBQueued,
      laneBFlushed' = laneBFlushed,
      resourcesClosed' = resourcesClosed,
      useAfterCloseCount' = useAfterCloseCount,
      reqState' = reqState,
      replyCount' = replyCount,
      gossipSentinelSent' = gossipSentinelSent,
      gossipPreStopProposals' = gossipPreStopProposals,
      gossipPollWakeups' = gossipPollWakeups,
      nextProposalId' = nextProposalId
    }
  }

  action step = any {
    publishSupervisorHandle,
    nondet sid = oneOf(Set(1, 2))
    wakeCoordinatorShard(sid),
    nondet cid = oneOf(Set(1, 2))
    submitTurn(cid),
    nondet cid = oneOf(Set(1, 2))
    workerStartTurn(cid),
    nondet cid = oneOf(Set(1, 2))
    workerFinishTurnNormal(cid),
    nondet cid = oneOf(Set(1, 2))
    workerFinishTurnUnwind(cid),
    initiateSupervisorStop,
    drainLaneBOne,
    completeLaneBFlush,
    closeSupervisorResources,
    sendGossipProposal,
    sendGossipStopSentinel,
    gossipActorTakeOne
  }

  // ---- Safety Invariants ----
  val invNoUninitHandleObservation = not(coordSawUninit) and (coordAwake.size() > 0 implies supPublished)

  val invNoUseAfterClose = useAfterCloseCount == 0

  val invExactOnceReplies =
    Set(1, 2).forall(cid => {
      val st = reqState.get(cid)
      val rc = replyCount.get(cid)
      if (st == "idle" or st == "admitted_queued" or st == "running_turn") rc == 0
      else rc == 1
    })

  val invInFlightMatchesActiveReqs =
    poolInFlight == Set(1, 2).filter(cid =>
      reqState.get(cid) == "admitted_queued" or reqState.get(cid) == "running_turn"
    ).size()

  val invTeardownStrictlyAfterDrain =
    resourcesClosed implies (supClosed and poolInFlight == 0 and laneBFlushed and laneBQueued == 0)

  val invGossipZeroPollAndNoPreStopDrop =
    gossipPollWakeups == 0 and
    (gossipStopped implies gossipPreStopProposals.subseteq(gossipIngested))

  val invAllSafe =
    invNoUninitHandleObservation and
    invNoUseAfterClose and
    invExactOnceReplies and
    invInFlightMatchesActiveReqs and
    invTeardownStrictlyAfterDrain and
    invGossipZeroPollAndNoPreStopDrop

  // ---- Adversarial Deterministic Tests ----
  // Test 1: Pre-increment drain race — turn admitted_queued BEFORE worker wakes, closer initiates stop,
  //         worker wakes and executes normal turn, flushes Lane-B, ONLY THEN closes resources!
  run preIncrementDrainRaceTest = {
    init
      .then(publishSupervisorHandle)
      .then(wakeCoordinatorShard(1))
      .then(submitTurn(1))
      .then(initiateSupervisorStop)
      .then(submitTurn(2))           // rejected post-close
      .then(workerStartTurn(1))      // worker starts AFTER stop initiated — resources MUST still be open!
      .then(workerFinishTurnNormal(1))
      .then(completeLaneBFlush)
      .then(closeSupervisorResources)
      .expect(
        invAllSafe and
        resourcesClosed and
        reqState.get(1) == "replied_ok" and
        reqState.get(2) == "rejected_closed" and
        useAfterCloseCount == 0
      )
  }

  // Test 2: Exception unwind during Drain-Before-Stop must release inFlight and allow teardown.
  run unwindDuringStopTest = {
    init
      .then(publishSupervisorHandle)
      .then(wakeCoordinatorShard(1))
      .then(submitTurn(1))
      .then(workerStartTurn(1))
      .then(initiateSupervisorStop)
      .then(workerFinishTurnUnwind(1))
      .then(completeLaneBFlush)
      .then(closeSupervisorResources)
      .expect(
        invAllSafe and
        resourcesClosed and
        reqState.get(1) == "replied_unwind" and
        replyCount.get(1) == 1
      )
  }

  // Test 3: Lane-B queued async work must drain before flush & resource teardown.
  run laneBFlushBeforeTeardownTest = {
    init
      .then(publishSupervisorHandle)
      .then(wakeCoordinatorShard(1))
      .then(wakeCoordinatorShard(2))
      .then(submitTurn(1))
      .then(workerStartTurn(1))
      .then(workerFinishTurnNormal(1))
      .then(initiateSupervisorStop)
      .then(drainLaneBOne)
      .then(completeLaneBFlush)
      .then(closeSupervisorResources)
      .expect(
        invAllSafe and
        laneBQueued == 0 and
        resourcesClosed
      )
  }

  // Test 4: Event-driven gossip actor drains all pre-stop proposals before exiting on sentinel with 0 poll wakeups.
  run eventDrivenGossipSentinelTest = {
    init
      .then(sendGossipProposal)
      .then(sendGossipProposal)
      .then(sendGossipStopSentinel)
      .then(sendGossipProposal)      // late proposal after sentinel
      .then(gossipActorTakeOne)
      .then(gossipActorTakeOne)
      .then(gossipActorTakeOne)
      .expect(
        invAllSafe and
        gossipStopped and
        gossipPreStopProposals == Set(1, 2) and
        gossipIngested == Set(1, 2) and
        gossipPollWakeups == 0
      )
  }
}
