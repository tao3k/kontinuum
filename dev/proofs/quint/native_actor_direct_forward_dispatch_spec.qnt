// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Server.ActorDirectForwardDispatch
// Feature:   NativeActorDirectForwardDispatchProtocol
//
// Bounded Fine-Grained Multi-Actor Concurrent Interleaving Specification for:
//   (A) 2 concurrent RPC callers + 2 persistent `spawn-actor` dispatch workers
//       + 1 concurrent closer executing fine-grained 4-step Drain-Before-Stop
//       (`setClosedBit -> waitDrain -> sendStop -> joinWorker`), including
//       worker exception unwind settlement vs. concurrent close race;
//   (B) 1 cluster router + 2 downstream `LocalActor` targets + adversarial
//       duplicate-reply, stale-seqno, and mid-flight disconnect injections
//       racing against `DirectReplyPeer` inline CAS `handled` exact-once guard.
//
// Strict Division of Labor (ZERO duplicated proofs from Lean 4):
//   - Lean 4 proves unbounded universal algebra (C3 precedence, RecordDescription
//     cold-slot framing, SharedCellRefinement, ComponentPublication, unbounded
//     hardware-adaptive worker sizing laws, unbounded packed admission bijection,
//     unbounded Drain-Before-Stop & DirectReplyPeer exact-once theorems).
//   - Quint strictly explores bounded fine-grained multi-Actor interleavings.

module native_actor_direct_forward_dispatch_spec {
  // ---- Domain A: Persistent Dispatch Pool + 4-Step Drain-Before-Stop ----
  val CALLERS = Set(0, 1)
  val WORKERS = Set(0, 1)

  // Caller request status: "idle", "queued", "running", "replied_ok", "replied_err", "rejected_closed"
  var callerState: int -> str
  var callerWorker: int -> int

  // Worker state: "idle", "busy", "stopping", "joined"
  var workerState: int -> str
  var workerQueue: int -> List[int]
  var workerRunningReq: int -> int
  var workerStopSent: int -> bool

  // Pool atomic state: packed (closedBit | inFlight) + drain Completion
  var poolClosed: bool
  var poolInFlight: int
  var poolDrainPosted: bool
  var poolAdmitted: int
  var poolSettledOk: int
  var poolSettledErr: int
  var poolRejectedClosed: int
  var rrCursor: int

  // ---- Domain B: Zero-Thread DirectReplyPeer Single-Hop Proxy Forward ----
  val TARGETS = Set(0, 1)
  // Forward slot state: "idle", "forwarded", "delivered_ok", "delivered_disconnect"
  var fwdState: int -> str
  var fwdExpectedSeq: int -> int
  var fwdHandledCas: int -> bool
  var fwdDeliveredCnt: int -> int
  var fwdDupSuppressed: int -> int
  var fwdStaleRejected: int -> int
  var fwdThreadSpawns: int

  action init = all {
    callerState' = Map(0 -> "idle", 1 -> "idle"),
    callerWorker' = Map(0 -> -1, 1 -> -1),
    workerState' = Map(0 -> "idle", 1 -> "idle"),
    workerQueue' = Map(0 -> [], 1 -> []),
    workerRunningReq' = Map(0 -> -1, 1 -> -1),
    workerStopSent' = Map(0 -> false, 1 -> false),
    poolClosed' = false,
    poolInFlight' = 0,
    poolDrainPosted' = false,
    poolAdmitted' = 0,
    poolSettledOk' = 0,
    poolSettledErr' = 0,
    poolRejectedClosed' = 0,
    rrCursor' = 0,

    fwdState' = Map(0 -> "idle", 1 -> "idle"),
    fwdExpectedSeq' = Map(0 -> 10, 1 -> 20),
    fwdHandledCas' = Map(0 -> false, 1 -> false),
    fwdDeliveredCnt' = Map(0 -> 0, 1 -> 0),
    fwdDupSuppressed' = Map(0 -> 0, 1 -> 0),
    fwdStaleRejected' = Map(0 -> 0, 1 -> 0),
    fwdThreadSpawns' = 0,
  }

  // ---- Domain A Actions ----

  action callerSubmit(c: int): bool = all {
    c.in(CALLERS),
    callerState.get(c) == "idle",
    if (poolClosed) all {
      callerState' = callerState.set(c, "rejected_closed"),
      poolRejectedClosed' = poolRejectedClosed + 1,
      callerWorker' = callerWorker,
      workerState' = workerState,
      workerQueue' = workerQueue,
      workerRunningReq' = workerRunningReq,
      workerStopSent' = workerStopSent,
      poolClosed' = poolClosed,
      poolInFlight' = poolInFlight,
      poolDrainPosted' = poolDrainPosted,
      poolAdmitted' = poolAdmitted,
      poolSettledOk' = poolSettledOk,
      poolSettledErr' = poolSettledErr,
      rrCursor' = rrCursor,
    } else {
      val w = rrCursor % 2
      all {
        callerState' = callerState.set(c, "queued"),
        callerWorker' = callerWorker.set(c, w),
        workerQueue' = workerQueue.set(w, workerQueue.get(w).append(c)),
        poolInFlight' = poolInFlight + 1,
        poolAdmitted' = poolAdmitted + 1,
        rrCursor' = rrCursor + 1,
        workerState' = workerState,
        workerRunningReq' = workerRunningReq,
        workerStopSent' = workerStopSent,
        poolClosed' = poolClosed,
        poolDrainPosted' = poolDrainPosted,
        poolSettledOk' = poolSettledOk,
        poolSettledErr' = poolSettledErr,
        poolRejectedClosed' = poolRejectedClosed,
      }
    },
    fwdState' = fwdState,
    fwdExpectedSeq' = fwdExpectedSeq,
    fwdHandledCas' = fwdHandledCas,
    fwdDeliveredCnt' = fwdDeliveredCnt,
    fwdDupSuppressed' = fwdDupSuppressed,
    fwdStaleRejected' = fwdStaleRejected,
    fwdThreadSpawns' = fwdThreadSpawns,
  }

  action workerDequeue(w: int): bool = all {
    w.in(WORKERS),
    workerState.get(w) == "idle",
    workerQueue.get(w).length() > 0,
    {
      val c = workerQueue.get(w)[0]
      all {
        workerState' = workerState.set(w, "busy"),
        workerRunningReq' = workerRunningReq.set(w, c),
        workerQueue' = workerQueue.set(w, workerQueue.get(w).tail()),
        callerState' = callerState.set(c, "running"),
        callerWorker' = callerWorker,
        workerStopSent' = workerStopSent,
        poolClosed' = poolClosed,
        poolInFlight' = poolInFlight,
        poolDrainPosted' = poolDrainPosted,
        poolAdmitted' = poolAdmitted,
        poolSettledOk' = poolSettledOk,
        poolSettledErr' = poolSettledErr,
        poolRejectedClosed' = poolRejectedClosed,
        rrCursor' = rrCursor,
        fwdState' = fwdState,
        fwdExpectedSeq' = fwdExpectedSeq,
        fwdHandledCas' = fwdHandledCas,
        fwdDeliveredCnt' = fwdDeliveredCnt,
        fwdDupSuppressed' = fwdDupSuppressed,
        fwdStaleRejected' = fwdStaleRejected,
        fwdThreadSpawns' = fwdThreadSpawns,
      }
    }
  }

  action workerFinishReply(w: int, faulted: bool): bool = all {
    w.in(WORKERS),
    workerState.get(w) == "busy",
    {
      val c = workerRunningReq.get(w)
      val nextInFlight = poolInFlight - 1
      val nextDrain = poolDrainPosted or (poolClosed and nextInFlight == 0)
      all {
        c >= 0,
        workerState' = workerState.set(w, "idle"),
        workerRunningReq' = workerRunningReq.set(w, -1),
        callerState' = callerState.set(c, if (faulted) "replied_err" else "replied_ok"),
        poolInFlight' = nextInFlight,
        poolSettledOk' = if (faulted) poolSettledOk else poolSettledOk + 1,
        poolSettledErr' = if (faulted) poolSettledErr + 1 else poolSettledErr,
        poolDrainPosted' = nextDrain,
        callerWorker' = callerWorker,
        workerQueue' = workerQueue,
        workerStopSent' = workerStopSent,
        poolClosed' = poolClosed,
        poolAdmitted' = poolAdmitted,
        poolRejectedClosed' = poolRejectedClosed,
        rrCursor' = rrCursor,
        fwdState' = fwdState,
        fwdExpectedSeq' = fwdExpectedSeq,
        fwdHandledCas' = fwdHandledCas,
        fwdDeliveredCnt' = fwdDeliveredCnt,
        fwdDupSuppressed' = fwdDupSuppressed,
        fwdStaleRejected' = fwdStaleRejected,
        fwdThreadSpawns' = fwdThreadSpawns,
      }
    }
  }

  action closerSetClosedBit: bool = {
    val nextDrain = poolDrainPosted or (poolInFlight == 0)
    all {
      not(poolClosed),
      poolClosed' = true,
      poolDrainPosted' = nextDrain,
      callerState' = callerState,
      callerWorker' = callerWorker,
      workerState' = workerState,
      workerQueue' = workerQueue,
      workerRunningReq' = workerRunningReq,
      workerStopSent' = workerStopSent,
      poolInFlight' = poolInFlight,
      poolAdmitted' = poolAdmitted,
      poolSettledOk' = poolSettledOk,
      poolSettledErr' = poolSettledErr,
      poolRejectedClosed' = poolRejectedClosed,
      rrCursor' = rrCursor,
      fwdState' = fwdState,
      fwdExpectedSeq' = fwdExpectedSeq,
      fwdHandledCas' = fwdHandledCas,
      fwdDeliveredCnt' = fwdDeliveredCnt,
      fwdDupSuppressed' = fwdDupSuppressed,
      fwdStaleRejected' = fwdStaleRejected,
      fwdThreadSpawns' = fwdThreadSpawns,
    }
  }

  action closerSendStop(w: int): bool = all {
    w.in(WORKERS),
    poolDrainPosted,
    not(workerStopSent.get(w)),
    workerStopSent' = workerStopSent.set(w, true),
    workerState' = workerState.set(w, "stopping"),
    callerState' = callerState,
    callerWorker' = callerWorker,
    workerQueue' = workerQueue,
    workerRunningReq' = workerRunningReq,
    poolClosed' = poolClosed,
    poolInFlight' = poolInFlight,
    poolDrainPosted' = poolDrainPosted,
    poolAdmitted' = poolAdmitted,
    poolSettledOk' = poolSettledOk,
    poolSettledErr' = poolSettledErr,
    poolRejectedClosed' = poolRejectedClosed,
    rrCursor' = rrCursor,
    fwdState' = fwdState,
    fwdExpectedSeq' = fwdExpectedSeq,
    fwdHandledCas' = fwdHandledCas,
    fwdDeliveredCnt' = fwdDeliveredCnt,
    fwdDupSuppressed' = fwdDupSuppressed,
    fwdStaleRejected' = fwdStaleRejected,
    fwdThreadSpawns' = fwdThreadSpawns,
  }

  action closerJoinWorker(w: int): bool = all {
    w.in(WORKERS),
    workerState.get(w) == "stopping",
    workerQueue.get(w).length() == 0,
    workerState' = workerState.set(w, "joined"),
    callerState' = callerState,
    callerWorker' = callerWorker,
    workerQueue' = workerQueue,
    workerRunningReq' = workerRunningReq,
    workerStopSent' = workerStopSent,
    poolClosed' = poolClosed,
    poolInFlight' = poolInFlight,
    poolDrainPosted' = poolDrainPosted,
    poolAdmitted' = poolAdmitted,
    poolSettledOk' = poolSettledOk,
    poolSettledErr' = poolSettledErr,
    poolRejectedClosed' = poolRejectedClosed,
    rrCursor' = rrCursor,
    fwdState' = fwdState,
    fwdExpectedSeq' = fwdExpectedSeq,
    fwdHandledCas' = fwdHandledCas,
    fwdDeliveredCnt' = fwdDeliveredCnt,
    fwdDupSuppressed' = fwdDupSuppressed,
    fwdStaleRejected' = fwdStaleRejected,
    fwdThreadSpawns' = fwdThreadSpawns,
  }

  // ---- Domain B Actions: Zero-Thread DirectReplyPeer Forwarding ----

  action routerDirectForward(t: int): bool = all {
    t.in(TARGETS),
    fwdState.get(t) == "idle",
    fwdState' = fwdState.set(t, "forwarded"),
    fwdExpectedSeq' = fwdExpectedSeq,
    fwdHandledCas' = fwdHandledCas,
    fwdDeliveredCnt' = fwdDeliveredCnt,
    fwdDupSuppressed' = fwdDupSuppressed,
    fwdStaleRejected' = fwdStaleRejected,
    fwdThreadSpawns' = fwdThreadSpawns,
    callerState' = callerState,
    callerWorker' = callerWorker,
    workerState' = workerState,
    workerQueue' = workerQueue,
    workerRunningReq' = workerRunningReq,
    workerStopSent' = workerStopSent,
    poolClosed' = poolClosed,
    poolInFlight' = poolInFlight,
    poolDrainPosted' = poolDrainPosted,
    poolAdmitted' = poolAdmitted,
    poolSettledOk' = poolSettledOk,
    poolSettledErr' = poolSettledErr,
    poolRejectedClosed' = poolRejectedClosed,
    rrCursor' = rrCursor,
  }

  action directForwardCallback(t: int, seqno: int, disconnected: bool): bool = all {
    t.in(TARGETS),
    fwdState.get(t) != "idle",
    if (seqno != fwdExpectedSeq.get(t)) all {
      fwdStaleRejected' = fwdStaleRejected.set(t, fwdStaleRejected.get(t) + 1),
      fwdState' = fwdState,
      fwdHandledCas' = fwdHandledCas,
      fwdDeliveredCnt' = fwdDeliveredCnt,
      fwdDupSuppressed' = fwdDupSuppressed,
    } else if (fwdHandledCas.get(t)) all {
      fwdDupSuppressed' = fwdDupSuppressed.set(t, fwdDupSuppressed.get(t) + 1),
      fwdState' = fwdState,
      fwdHandledCas' = fwdHandledCas,
      fwdDeliveredCnt' = fwdDeliveredCnt,
      fwdStaleRejected' = fwdStaleRejected,
    } else all {
      fwdHandledCas' = fwdHandledCas.set(t, true),
      fwdDeliveredCnt' = fwdDeliveredCnt.set(t, fwdDeliveredCnt.get(t) + 1),
      fwdState' = fwdState.set(t, if (disconnected) "delivered_disconnect" else "delivered_ok"),
      fwdDupSuppressed' = fwdDupSuppressed,
      fwdStaleRejected' = fwdStaleRejected,
    },
    fwdExpectedSeq' = fwdExpectedSeq,
    fwdThreadSpawns' = fwdThreadSpawns,
    callerState' = callerState,
    callerWorker' = callerWorker,
    workerState' = workerState,
    workerQueue' = workerQueue,
    workerRunningReq' = workerRunningReq,
    workerStopSent' = workerStopSent,
    poolClosed' = poolClosed,
    poolInFlight' = poolInFlight,
    poolDrainPosted' = poolDrainPosted,
    poolAdmitted' = poolAdmitted,
    poolSettledOk' = poolSettledOk,
    poolSettledErr' = poolSettledErr,
    poolRejectedClosed' = poolRejectedClosed,
    rrCursor' = rrCursor,
  }

  action step = any {
    nondet c = oneOf(CALLERS)
    callerSubmit(c),
    nondet w = oneOf(WORKERS)
    workerDequeue(w),
    nondet w = oneOf(WORKERS)
    nondet faulted = oneOf(Set(false, true))
    workerFinishReply(w, faulted),
    closerSetClosedBit,
    nondet w = oneOf(WORKERS)
    closerSendStop(w),
    nondet w = oneOf(WORKERS)
    closerJoinWorker(w),
    nondet t = oneOf(TARGETS)
    routerDirectForward(t),
    nondet t = oneOf(TARGETS)
    nondet seqno = oneOf(Set(10, 20, 999))
    nondet disc = oneOf(Set(false, true))
    directForwardCallback(t, seqno, disc),
  }

  // ---- Concurrent Interleaving Invariants ----

  val invPoolInFlightMatchesActiveCallers: bool =
    val active = CALLERS.filter(c => callerState.get(c) == "queued" or callerState.get(c) == "running").size()
    poolInFlight == active and
    poolInFlight + poolSettledOk + poolSettledErr == poolAdmitted

  val invDrainBeforeStopNeverDropsQueuedOrRunningWork: bool =
    (poolDrainPosted implies (poolClosed and poolInFlight == 0)) and
    WORKERS.forall(w =>
      workerStopSent.get(w) implies (
        poolDrainPosted and
        workerQueue.get(w).length() == 0 and
        workerRunningReq.get(w) == -1
      )
    )

  val invJoinedWorkersHaveZeroPendingWork: bool =
    WORKERS.forall(w =>
      workerState.get(w) == "joined" implies (
        workerStopSent.get(w) and
        workerQueue.get(w).length() == 0 and
        workerRunningReq.get(w) == -1
      )
    )

  val invDirectForwardExactOnceZeroSpawns: bool =
    fwdThreadSpawns == 0 and
    TARGETS.forall(t =>
      fwdDeliveredCnt.get(t) <= 1 and
      (fwdHandledCas.get(t) iff (fwdDeliveredCnt.get(t) == 1))
    )

  val invAll: bool =
    invPoolInFlightMatchesActiveCallers and
    invDrainBeforeStopNeverDropsQueuedOrRunningWork and
    invJoinedWorkersHaveZeroPendingWork and
    invDirectForwardExactOnceZeroSpawns

  // ---- Deterministic Adversarial Multi-Actor Runs ----

  run runConcurrentAdmitCloseDrainRaceTest = {
    init
      .then(callerSubmit(0))
      .then(closerSetClosedBit)
      .then(callerSubmit(1))         // post-close admission must fail-closed
      .then(workerDequeue(0))
      .then(workerFinishReply(0, false))
      .then(closerSendStop(0))
      .then(closerSendStop(1))
      .then(closerJoinWorker(0))
      .then(closerJoinWorker(1))
      .expect(
        invAll and
        callerState.get(0) == "replied_ok" and
        callerState.get(1) == "rejected_closed" and
        poolDrainPosted and
        poolInFlight == 0 and
        poolRejectedClosed == 1
      )
  }

  run runWorkerFaultUnwindDrainTest = {
    init
      .then(callerSubmit(0))
      .then(callerSubmit(1))
      .then(closerSetClosedBit)
      .then(workerDequeue(0))
      .then(workerDequeue(1))
      .then(workerFinishReply(0, true))  // worker exception unwind still settles & decrements inFlight
      .then(workerFinishReply(1, false))
      .then(closerSendStop(0))
      .then(closerSendStop(1))
      .then(closerJoinWorker(0))
      .then(closerJoinWorker(1))
      .expect(
        invAll and
        callerState.get(0) == "replied_err" and
        callerState.get(1) == "replied_ok" and
        poolSettledErr == 1 and
        poolSettledOk == 1 and
        poolDrainPosted
      )
  }

  run runDirectForwardDuplicateAndStaleInjectionTest = {
    init
      .then(routerDirectForward(0))
      .then(directForwardCallback(0, 999, false))  // stale seqno rejected
      .then(directForwardCallback(0, 10, false))   // first matching reply settles
      .then(directForwardCallback(0, 10, false))   // duplicate reply suppressed by CAS
      .then(directForwardCallback(0, 10, true))    // late disconnect after reply suppressed
      .expect(
        invAll and
        fwdState.get(0) == "delivered_ok" and
        fwdDeliveredCnt.get(0) == 1 and
        fwdStaleRejected.get(0) == 1 and
        fwdDupSuppressed.get(0) == 2 and
        fwdThreadSpawns == 0
      )
  }

  run runDirectForwardDisconnectFailClosedTest = {
    init
      .then(routerDirectForward(1))
      .then(directForwardCallback(1, 20, true))    // downstream LocalActor disconnect
      .then(directForwardCallback(1, 20, false))   // late normal reply suppressed
      .expect(
        invAll and
        fwdState.get(1) == "delivered_disconnect" and
        fwdDeliveredCnt.get(1) == 1 and
        fwdDupSuppressed.get(1) == 1 and
        fwdThreadSpawns == 0
      )
  }
}
