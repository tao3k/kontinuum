// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Server.ActorTransportWireDirectReply
// Feature:   NativeActorTransportWireDirectReplyProtocol
//
// Bounded Fine-Grained Multi-Actor Interleaving Model (`REQ-NATWDRP-2/4/5`):
// Explores concrete micro-step concurrency races NOT duplicated from Lean 4:
//   (A) 3-way wire `DirectReplyPeer` race across `N=3` concurrent remote RPCs:
//       inbound RX reply (`kont-wire-rx`) vs. peer disconnect wakeup
//       (`deliver-disconnect-entry!`) vs. caller timeout/early-return cancel
//       (`ensemble-host-cancel-reply-waiter!`) competing on atomic `claimed`
//       (`0 -> 1`), `reply-waiters` map, and `waiter-live` counter.
//   (B) Disconnect-hook Drain-Before-Stop race: `remove-peer-channel!` racing
//       with `ensemble-host-close!` across `closed-b` flip, pool admission,
//       in-flight execution, and `native-actor-dispatch-pool-close!`.
//   (C) Structured `:std/sync/nursery` `K=3` parallel data-lane dial race:
//       concurrent lane network open, channel install, sibling error trigger,
//       nursery cancellation, and deterministic partial-dial rollback.

module native_actor_transport_wire_direct_reply_spec {
  pure val RPCS: Set[int] = Set(0, 1, 2)
  pure val LANES: Set[int] = Set(0, 1, 2)

  // --- (A) 3-way wire DirectReplyPeer waiter state ---
  var rpcRegistered: int -> bool
  var rpcClaimed: int -> bool
  var rpcInTable: int -> bool
  var rpcCallbackFires: int -> int
  var waiterLive: int

  // --- (B) Disconnect-hook Drain-Before-Stop state ---
  var hostClosedFlag: bool
  var disconnectPoolClosed: bool
  var disconnectInFlight: int
  var hostCloseComplete: bool
  var postCloseHookExecs: int
  var hooksAdmitted: int
  var hooksCompleted: int

  // --- (C) Structured nursery K=3 parallel dial state ---
  // laneState: "idle" | "net_open" | "chan_open" | "failed" | "rolled_back"
  var laneState: int -> str
  var nurseryFailed: bool
  var nurseryRolledBack: bool
  var activeDialActors: int
  var openDialNetworks: int
  var openDialChannels: int

  action init = all {
    rpcRegistered' = RPCS.mapBy(_ => true),
    rpcClaimed' = RPCS.mapBy(_ => false),
    rpcInTable' = RPCS.mapBy(_ => true),
    rpcCallbackFires' = RPCS.mapBy(_ => 0),
    waiterLive' = 3,

    hostClosedFlag' = false,
    disconnectPoolClosed' = false,
    disconnectInFlight' = 0,
    hostCloseComplete' = false,
    postCloseHookExecs' = 0,
    hooksAdmitted' = 0,
    hooksCompleted' = 0,

    laneState' = LANES.mapBy(_ => "idle"),
    nurseryFailed' = false,
    nurseryRolledBack' = false,
    activeDialActors' = 3,
    openDialNetworks' = 0,
    openDialChannels' = 0,
  }

  // --- (A) Wire DirectReplyPeer concurrent claim actions ---
  action rxInboundReply(r: int): bool = all {
    r.in(RPCS),
    rpcRegistered.get(r),
    if (not(rpcClaimed.get(r))) {
      all {
        rpcClaimed' = rpcClaimed.set(r, true),
        rpcInTable' = rpcInTable.set(r, false),
        rpcCallbackFires' = rpcCallbackFires.set(r, rpcCallbackFires.get(r) + 1),
        waiterLive' = waiterLive - 1,
      }
    } else {
      all {
        rpcClaimed' = rpcClaimed,
        rpcInTable' = rpcInTable,
        rpcCallbackFires' = rpcCallbackFires,
        waiterLive' = waiterLive,
      }
    },
    rpcRegistered' = rpcRegistered,
    hostClosedFlag' = hostClosedFlag,
    disconnectPoolClosed' = disconnectPoolClosed,
    disconnectInFlight' = disconnectInFlight,
    hostCloseComplete' = hostCloseComplete,
    postCloseHookExecs' = postCloseHookExecs,
    hooksAdmitted' = hooksAdmitted,
    hooksCompleted' = hooksCompleted,
    laneState' = laneState,
    nurseryFailed' = nurseryFailed,
    nurseryRolledBack' = nurseryRolledBack,
    activeDialActors' = activeDialActors,
    openDialNetworks' = openDialNetworks,
    openDialChannels' = openDialChannels,
  }

  action disconnectWakeWaiter(r: int): bool = all {
    r.in(RPCS),
    rpcRegistered.get(r),
    if (not(rpcClaimed.get(r))) {
      all {
        rpcClaimed' = rpcClaimed.set(r, true),
        rpcInTable' = rpcInTable.set(r, false),
        rpcCallbackFires' = rpcCallbackFires.set(r, rpcCallbackFires.get(r) + 1),
        waiterLive' = waiterLive - 1,
      }
    } else {
      all {
        rpcClaimed' = rpcClaimed,
        rpcInTable' = rpcInTable,
        rpcCallbackFires' = rpcCallbackFires,
        waiterLive' = waiterLive,
      }
    },
    rpcRegistered' = rpcRegistered,
    hostClosedFlag' = hostClosedFlag,
    disconnectPoolClosed' = disconnectPoolClosed,
    disconnectInFlight' = disconnectInFlight,
    hostCloseComplete' = hostCloseComplete,
    postCloseHookExecs' = postCloseHookExecs,
    hooksAdmitted' = hooksAdmitted,
    hooksCompleted' = hooksCompleted,
    laneState' = laneState,
    nurseryFailed' = nurseryFailed,
    nurseryRolledBack' = nurseryRolledBack,
    activeDialActors' = activeDialActors,
    openDialNetworks' = openDialNetworks,
    openDialChannels' = openDialChannels,
  }

  action callerTimeoutCancelWaiter(r: int): bool = all {
    r.in(RPCS),
    rpcRegistered.get(r),
    if (not(rpcClaimed.get(r))) {
      all {
        rpcClaimed' = rpcClaimed.set(r, true),
        rpcInTable' = rpcInTable.set(r, false),
        waiterLive' = waiterLive - 1,
      }
    } else {
      all {
        rpcClaimed' = rpcClaimed,
        rpcInTable' = rpcInTable,
        waiterLive' = waiterLive,
      }
    },
    rpcCallbackFires' = rpcCallbackFires,
    rpcRegistered' = rpcRegistered,
    hostClosedFlag' = hostClosedFlag,
    disconnectPoolClosed' = disconnectPoolClosed,
    disconnectInFlight' = disconnectInFlight,
    hostCloseComplete' = hostCloseComplete,
    postCloseHookExecs' = postCloseHookExecs,
    hooksAdmitted' = hooksAdmitted,
    hooksCompleted' = hooksCompleted,
    laneState' = laneState,
    nurseryFailed' = nurseryFailed,
    nurseryRolledBack' = nurseryRolledBack,
    activeDialActors' = activeDialActors,
    openDialNetworks' = openDialNetworks,
    openDialChannels' = openDialChannels,
  }

  // --- (B) Disconnect-hook Drain-Before-Stop actions ---
  action submitDisconnectHook = all {
    not(hostClosedFlag),
    not(disconnectPoolClosed),
    hooksAdmitted < 4,
    disconnectInFlight' = disconnectInFlight + 1,
    hooksAdmitted' = hooksAdmitted + 1,
    hostClosedFlag' = hostClosedFlag,
    disconnectPoolClosed' = disconnectPoolClosed,
    hostCloseComplete' = hostCloseComplete,
    postCloseHookExecs' = postCloseHookExecs,
    hooksCompleted' = hooksCompleted,
    rpcRegistered' = rpcRegistered,
    rpcClaimed' = rpcClaimed,
    rpcInTable' = rpcInTable,
    rpcCallbackFires' = rpcCallbackFires,
    waiterLive' = waiterLive,
    laneState' = laneState,
    nurseryFailed' = nurseryFailed,
    nurseryRolledBack' = nurseryRolledBack,
    activeDialActors' = activeDialActors,
    openDialNetworks' = openDialNetworks,
    openDialChannels' = openDialChannels,
  }

  action executeDisconnectHook = all {
    disconnectInFlight > 0,
    disconnectInFlight' = disconnectInFlight - 1,
    hooksCompleted' = hooksCompleted + 1,
    postCloseHookExecs' = if (hostCloseComplete) { postCloseHookExecs + 1 } else { postCloseHookExecs },
    hostClosedFlag' = hostClosedFlag,
    disconnectPoolClosed' = disconnectPoolClosed,
    hostCloseComplete' = hostCloseComplete,
    hooksAdmitted' = hooksAdmitted,
    rpcRegistered' = rpcRegistered,
    rpcClaimed' = rpcClaimed,
    rpcInTable' = rpcInTable,
    rpcCallbackFires' = rpcCallbackFires,
    waiterLive' = waiterLive,
    laneState' = laneState,
    nurseryFailed' = nurseryFailed,
    nurseryRolledBack' = nurseryRolledBack,
    activeDialActors' = activeDialActors,
    openDialNetworks' = openDialNetworks,
    openDialChannels' = openDialChannels,
  }

  action hostBeginClose = all {
    not(hostClosedFlag),
    hostClosedFlag' = true,
    disconnectPoolClosed' = true,
    disconnectInFlight' = disconnectInFlight,
    hostCloseComplete' = hostCloseComplete,
    postCloseHookExecs' = postCloseHookExecs,
    hooksAdmitted' = hooksAdmitted,
    hooksCompleted' = hooksCompleted,
    rpcRegistered' = rpcRegistered,
    rpcClaimed' = rpcClaimed,
    rpcInTable' = rpcInTable,
    rpcCallbackFires' = rpcCallbackFires,
    waiterLive' = waiterLive,
    laneState' = laneState,
    nurseryFailed' = nurseryFailed,
    nurseryRolledBack' = nurseryRolledBack,
    activeDialActors' = activeDialActors,
    openDialNetworks' = openDialNetworks,
    openDialChannels' = openDialChannels,
  }

  // Strict Drain-Before-Stop gate: `ensemble-host-close!` waits on
  // `native-actor-dispatch-pool-close!` until `disconnectInFlight == 0`.
  action hostFinishCloseAfterDrain = all {
    hostClosedFlag,
    disconnectPoolClosed,
    not(hostCloseComplete),
    disconnectInFlight == 0,
    hostCloseComplete' = true,
    hostClosedFlag' = hostClosedFlag,
    disconnectPoolClosed' = disconnectPoolClosed,
    disconnectInFlight' = disconnectInFlight,
    postCloseHookExecs' = postCloseHookExecs,
    hooksAdmitted' = hooksAdmitted,
    hooksCompleted' = hooksCompleted,
    rpcRegistered' = rpcRegistered,
    rpcClaimed' = rpcClaimed,
    rpcInTable' = rpcInTable,
    rpcCallbackFires' = rpcCallbackFires,
    waiterLive' = waiterLive,
    laneState' = laneState,
    nurseryFailed' = nurseryFailed,
    nurseryRolledBack' = nurseryRolledBack,
    activeDialActors' = activeDialActors,
    openDialNetworks' = openDialNetworks,
    openDialChannels' = openDialChannels,
  }

  // --- (C) Structured nursery K=3 parallel dial actions ---
  action dialOpenNetwork(l: int): bool = all {
    l.in(LANES),
    not(nurseryRolledBack),
    laneState.get(l) == "idle",
    laneState' = laneState.set(l, "net_open"),
    openDialNetworks' = openDialNetworks + 1,
    nurseryFailed' = nurseryFailed,
    nurseryRolledBack' = nurseryRolledBack,
    activeDialActors' = activeDialActors,
    openDialChannels' = openDialChannels,
    rpcRegistered' = rpcRegistered,
    rpcClaimed' = rpcClaimed,
    rpcInTable' = rpcInTable,
    rpcCallbackFires' = rpcCallbackFires,
    waiterLive' = waiterLive,
    hostClosedFlag' = hostClosedFlag,
    disconnectPoolClosed' = disconnectPoolClosed,
    disconnectInFlight' = disconnectInFlight,
    hostCloseComplete' = hostCloseComplete,
    postCloseHookExecs' = postCloseHookExecs,
    hooksAdmitted' = hooksAdmitted,
    hooksCompleted' = hooksCompleted,
  }

  action dialInstallChannel(l: int): bool = all {
    l.in(LANES),
    not(nurseryFailed),
    not(nurseryRolledBack),
    laneState.get(l) == "net_open",
    laneState' = laneState.set(l, "chan_open"),
    openDialChannels' = openDialChannels + 1,
    activeDialActors' = activeDialActors - 1,
    nurseryFailed' = nurseryFailed,
    nurseryRolledBack' = nurseryRolledBack,
    openDialNetworks' = openDialNetworks,
    rpcRegistered' = rpcRegistered,
    rpcClaimed' = rpcClaimed,
    rpcInTable' = rpcInTable,
    rpcCallbackFires' = rpcCallbackFires,
    waiterLive' = waiterLive,
    hostClosedFlag' = hostClosedFlag,
    disconnectPoolClosed' = disconnectPoolClosed,
    disconnectInFlight' = disconnectInFlight,
    hostCloseComplete' = hostCloseComplete,
    postCloseHookExecs' = postCloseHookExecs,
    hooksAdmitted' = hooksAdmitted,
    hooksCompleted' = hooksCompleted,
  }

  // Sibling dial fails after opening its local data Network; its own catch closes `dn`.
  action dialSiblingFail(l: int): bool = all {
    l.in(LANES),
    not(nurseryRolledBack),
    laneState.get(l) == "net_open",
    laneState' = laneState.set(l, "failed"),
    nurseryFailed' = true,
    openDialNetworks' = openDialNetworks - 1,
    activeDialActors' = activeDialActors - 1,
    nurseryRolledBack' = nurseryRolledBack,
    openDialChannels' = openDialChannels,
    rpcRegistered' = rpcRegistered,
    rpcClaimed' = rpcClaimed,
    rpcInTable' = rpcInTable,
    rpcCallbackFires' = rpcCallbackFires,
    waiterLive' = waiterLive,
    hostClosedFlag' = hostClosedFlag,
    disconnectPoolClosed' = disconnectPoolClosed,
    disconnectInFlight' = disconnectInFlight,
    hostCloseComplete' = hostCloseComplete,
    postCloseHookExecs' = postCloseHookExecs,
    hooksAdmitted' = hooksAdmitted,
    hooksCompleted' = hooksCompleted,
  }

  // Nursery cancels remaining in-flight dial actor (`idle` or `net_open`) cleanly.
  action dialCancelSibling(l: int): bool = all {
    l.in(LANES),
    nurseryFailed,
    not(nurseryRolledBack),
    laneState.get(l) == "idle" or laneState.get(l) == "net_open",
    openDialNetworks' = if (laneState.get(l) == "net_open") { openDialNetworks - 1 } else { openDialNetworks },
    laneState' = laneState.set(l, "failed"),
    activeDialActors' = activeDialActors - 1,
    nurseryFailed' = nurseryFailed,
    nurseryRolledBack' = nurseryRolledBack,
    openDialChannels' = openDialChannels,
    rpcRegistered' = rpcRegistered,
    rpcClaimed' = rpcClaimed,
    rpcInTable' = rpcInTable,
    rpcCallbackFires' = rpcCallbackFires,
    waiterLive' = waiterLive,
    hostClosedFlag' = hostClosedFlag,
    disconnectPoolClosed' = disconnectPoolClosed,
    disconnectInFlight' = disconnectInFlight,
    hostCloseComplete' = hostCloseComplete,
    postCloseHookExecs' = postCloseHookExecs,
    hooksAdmitted' = hooksAdmitted,
    hooksCompleted' = hooksCompleted,
  }

  // Once all dial actors have exited (`activeDialActors == 0`), outer `with-catch`
  // closes every already-installed channel + its data network.
  action nurseryRollbackInstalled = all {
    nurseryFailed,
    not(nurseryRolledBack),
    activeDialActors == 0,
    laneState' = LANES.mapBy(_ => "rolled_back"),
    nurseryRolledBack' = true,
    openDialChannels' = 0,
    openDialNetworks' = 0,
    nurseryFailed' = nurseryFailed,
    activeDialActors' = activeDialActors,
    rpcRegistered' = rpcRegistered,
    rpcClaimed' = rpcClaimed,
    rpcInTable' = rpcInTable,
    rpcCallbackFires' = rpcCallbackFires,
    waiterLive' = waiterLive,
    hostClosedFlag' = hostClosedFlag,
    disconnectPoolClosed' = disconnectPoolClosed,
    disconnectInFlight' = disconnectInFlight,
    hostCloseComplete' = hostCloseComplete,
    postCloseHookExecs' = postCloseHookExecs,
    hooksAdmitted' = hooksAdmitted,
    hooksCompleted' = hooksCompleted,
  }

  action step = any {
    nondet r = oneOf(RPCS)
    rxInboundReply(r),
    nondet r = oneOf(RPCS)
    disconnectWakeWaiter(r),
    nondet r = oneOf(RPCS)
    callerTimeoutCancelWaiter(r),
    submitDisconnectHook,
    executeDisconnectHook,
    hostBeginClose,
    hostFinishCloseAfterDrain,
    nondet l = oneOf(LANES)
    dialOpenNetwork(l),
    nondet l = oneOf(LANES)
    dialInstallChannel(l),
    nondet l = oneOf(LANES)
    dialSiblingFail(l),
    nondet l = oneOf(LANES)
    dialCancelSibling(l),
    nurseryRollbackInstalled,
  }

  // --- Global Safety Invariants ---
  val invExactOnceWireDirectCallbacks: bool =
    RPCS.forall(r =>
      rpcCallbackFires.get(r) <= 1 and
      (rpcClaimed.get(r) implies not(rpcInTable.get(r))) and
      (not(rpcClaimed.get(r)) implies (rpcInTable.get(r) and rpcCallbackFires.get(r) == 0))
    )

  val invWaiterLiveMatchesUnclaimed: bool =
    waiterLive == RPCS.filter(r => not(rpcClaimed.get(r))).size()

  val invZeroPostCloseDisconnectHooks: bool =
    postCloseHookExecs == 0 and
    (hostCloseComplete implies (disconnectInFlight == 0 and hooksCompleted == hooksAdmitted))

  val invNurseryRollbackZeroLeaks: bool =
    activeDialActors >= 0 and
    openDialNetworks >= 0 and
    openDialChannels >= 0 and
    (nurseryRolledBack implies (activeDialActors == 0 and openDialNetworks == 0 and openDialChannels == 0))

  val safetyInv: bool =
    invExactOnceWireDirectCallbacks and
    invWaiterLiveMatchesUnclaimed and
    invZeroPostCloseDisconnectHooks and
    invNurseryRollbackZeroLeaks

  // --- Adversarial Multi-Actor Concurrency Tests ---
  run threeWayDirectReplyRaceTest =
    init
      .then(rxInboundReply(0))
      .then(disconnectWakeWaiter(0))
      .then(callerTimeoutCancelWaiter(0))
      .then(disconnectWakeWaiter(1))
      .then(rxInboundReply(1))
      .then(callerTimeoutCancelWaiter(2))
      .then(rxInboundReply(2))
      .expect(
        rpcCallbackFires.get(0) == 1 and
        rpcCallbackFires.get(1) == 1 and
        rpcCallbackFires.get(2) == 0 and
        waiterLive == 0 and
        safetyInv
      )

  run disconnectHookDrainBeforeStopTest =
    init
      .then(submitDisconnectHook)
      .then(submitDisconnectHook)
      .then(hostBeginClose)
      .then(executeDisconnectHook)
      .then(executeDisconnectHook)
      .then(hostFinishCloseAfterDrain)
      .expect(
        hostCloseComplete and
        hooksCompleted == 2 and
        postCloseHookExecs == 0 and
        safetyInv
      )

  run nurseryPartialDialRollbackTest =
    init
      .then(dialOpenNetwork(0))
      .then(dialInstallChannel(0))
      .then(dialOpenNetwork(1))
      .then(dialOpenNetwork(2))
      .then(dialSiblingFail(1))
      .then(dialCancelSibling(2))
      .then(nurseryRollbackInstalled)
      .expect(
        nurseryRolledBack and
        activeDialActors == 0 and
        openDialNetworks == 0 and
        openDialChannels == 0 and
        safetyInv
      )

  run fullCombinedConcurrencyRaceTest =
    init
      .then(submitDisconnectHook)
      .then(dialOpenNetwork(0))
      .then(dialInstallChannel(0))
      .then(dialOpenNetwork(1))
      .then(dialSiblingFail(1))
      .then(dialCancelSibling(2))
      .then(nurseryRollbackInstalled)
      .then(rxInboundReply(0))
      .then(disconnectWakeWaiter(1))
      .then(callerTimeoutCancelWaiter(2))
      .then(hostBeginClose)
      .then(executeDisconnectHook)
      .then(hostFinishCloseAfterDrain)
      .expect(
        waiterLive == 0 and
        hostCloseComplete and
        nurseryRolledBack and
        safetyInv
      )
}
