// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: server/actor-protocol
// Feature:   adaptive-supervised-actor-protocol
//
// Strictly BOUNDED fine-grained multi-Actor concurrent interleaving model
// for Kontinuum's Native Scheme Hardware-Adaptive Supervised `:std/actor`
// & Delimited-Effect Protocol. Unbounded universal laws (C3 precedence,
// RecordDescription, Patch.frame, SharedCellRefinement, hardware-adaptive
// sizing monotonicity, restart-window algebra, and reduction conservation)
// live separately in `dev/proofs/lean/AdaptiveSupervisedActorProtocolSafety.lean`.
//
// Concurrent interleavings modeled here:
//   - N = 4 sharded `LocalActor` workers with bounded per-shard mailboxes
//     and Power-of-Two-Choices least-loaded admission;
//   - M = 6 concurrent client Actors issuing RPCs (`idle -> queued -> done | fault_replied | shed`);
//   - Live hardware pressure rescaling (`nominal -> warn -> critical -> nominal`)
//     mutating active shard count & mailbox cap atomically via generation-stamped
//     snapshot publication;
//   - Mid-flight worker shard faults triggering `one-for-one` or `rest-for-one`
//     restarts inside a sliding restart-intensity window, with fail-fast fault
//     reply delivery (zero caller hang) and fail-closed `escalated` trip;
//   - Native `:std/control` effect suspension (`ActorBackpressure` reroute/yield/shed)
//     and SRFI-226 continuation escape unwind with atomic exactly-once credit release.

module adaptive_supervised_actor_spec {

  pure val SHARDS: Set[int] = Set(0, 1, 2, 3)
  pure val CLIENTS: Set[int] = Set(0, 1, 2, 3, 4, 5)
  pure val MAX_RESTARTS: int = 3
  pure val RESTART_WINDOW: int = 6

  var clockTick: int
  var pressureLevel: int
  var activeShards: int
  var mailboxCap: int
  var planGen: int
  var strategy: str
  var escalated: bool

  var shardEpoch: int -> int
  var shardDepth: int -> int
  var shardBusy: int -> Set[int]

  var clientState: int -> str
  var clientShard: int -> int
  var clientTokenReleased: int -> bool

  var restartTimestamps: List[int]
  var totalRestarts: int
  var totalFaultReplies: int
  var totalShed: int
  var totalCompleted: int
  var totalEscapes: int
  var totalReroutes: int
  var totalInflight: int

  pure def capForPressure(p: int): int =
    if (p == 0) 3 else if (p == 1) 2 else 1

  pure def shardsForPressure(p: int): int =
    if (p == 0) 4 else if (p == 1) 2 else 1

  pure def leastLoadedSelect(sA: int, sB: int, depths: int -> int): int =
    if (depths.get(sA) <= depths.get(sB)) sA else sB

  action init: bool = all {
    clockTick' = 1,
    pressureLevel' = 0,
    activeShards' = 4,
    mailboxCap' = 3,
    planGen' = 1,
    strategy' = "one_for_one",
    escalated' = false,
    shardEpoch' = SHARDS.mapBy(_ => 1),
    shardDepth' = SHARDS.mapBy(_ => 0),
    shardBusy' = SHARDS.mapBy(_ => Set()),
    clientState' = CLIENTS.mapBy(_ => "idle"),
    clientShard' = CLIENTS.mapBy(_ => -1),
    clientTokenReleased' = CLIENTS.mapBy(_ => true),
    restartTimestamps' = List(),
    totalRestarts' = 0,
    totalFaultReplies' = 0,
    totalShed' = 0,
    totalCompleted' = 0,
    totalEscapes' = 0,
    totalReroutes' = 0,
    totalInflight' = 0,
  }

  action clientAdmitLeastLoaded(c: int, candA: int, candB: int): bool = all {
    c.in(CLIENTS),
    candA >= 0 and candA < activeShards,
    candB >= 0 and candB < activeShards,
    clientState.get(c) == "idle",
    if (escalated) all {
      clientState' = clientState.set(c, "shed"),
      totalShed' = totalShed + 1,
      shardDepth' = shardDepth,
      shardBusy' = shardBusy,
      clientShard' = clientShard,
      clientTokenReleased' = clientTokenReleased,
      totalInflight' = totalInflight,
      totalReroutes' = totalReroutes,
    } else {
      val chosen = leastLoadedSelect(candA, candB, shardDepth)
      if (shardDepth.get(chosen) < mailboxCap) all {
        shardDepth' = shardDepth.set(chosen, shardDepth.get(chosen) + 1),
        shardBusy' = shardBusy.set(chosen, shardBusy.get(chosen).union(Set(c))),
        clientState' = clientState.set(c, "queued"),
        clientShard' = clientShard.set(c, chosen),
        clientTokenReleased' = clientTokenReleased.set(c, false),
        totalInflight' = totalInflight + 1,
        totalShed' = totalShed,
        totalReroutes' = totalReroutes,
      } else all {
        clientState' = clientState.set(c, "suspended_bp"),
        shardDepth' = shardDepth,
        shardBusy' = shardBusy,
        clientShard' = clientShard,
        clientTokenReleased' = clientTokenReleased,
        totalInflight' = totalInflight,
        totalShed' = totalShed,
        totalReroutes' = totalReroutes,
      }
    },
    clockTick' = clockTick + 1,
    pressureLevel' = pressureLevel,
    activeShards' = activeShards,
    mailboxCap' = mailboxCap,
    planGen' = planGen,
    strategy' = strategy,
    escalated' = escalated,
    shardEpoch' = shardEpoch,
    restartTimestamps' = restartTimestamps,
    totalRestarts' = totalRestarts,
    totalFaultReplies' = totalFaultReplies,
    totalCompleted' = totalCompleted,
    totalEscapes' = totalEscapes,
  }

  action effectResumeBackpressure(c: int, altShard: int): bool = all {
    c.in(CLIENTS),
    altShard >= 0 and altShard < activeShards,
    clientState.get(c) == "suspended_bp",
    if (not(escalated) and shardDepth.get(altShard) < mailboxCap) all {
      shardDepth' = shardDepth.set(altShard, shardDepth.get(altShard) + 1),
      shardBusy' = shardBusy.set(altShard, shardBusy.get(altShard).union(Set(c))),
      clientState' = clientState.set(c, "queued"),
      clientShard' = clientShard.set(c, altShard),
      clientTokenReleased' = clientTokenReleased.set(c, false),
      totalInflight' = totalInflight + 1,
      totalReroutes' = totalReroutes + 1,
      totalShed' = totalShed,
    } else all {
      clientState' = clientState.set(c, "shed"),
      shardDepth' = shardDepth,
      shardBusy' = shardBusy,
      clientShard' = clientShard,
      clientTokenReleased' = clientTokenReleased,
      totalInflight' = totalInflight,
      totalReroutes' = totalReroutes,
      totalShed' = totalShed + 1,
    },
    clockTick' = clockTick + 1,
    pressureLevel' = pressureLevel,
    activeShards' = activeShards,
    mailboxCap' = mailboxCap,
    planGen' = planGen,
    strategy' = strategy,
    escalated' = escalated,
    shardEpoch' = shardEpoch,
    restartTimestamps' = restartTimestamps,
    totalRestarts' = totalRestarts,
    totalFaultReplies' = totalFaultReplies,
    totalCompleted' = totalCompleted,
    totalEscapes' = totalEscapes,
  }

  action clientCompleteOrEscape(c: int, isEscape: bool): bool = all {
    c.in(CLIENTS),
    clientState.get(c) == "queued",
    not(clientTokenReleased.get(c)),
    val s = clientShard.get(c)
    all {
      s.in(SHARDS),
      c.in(shardBusy.get(s)),
      shardDepth.get(s) >= 1,
      shardDepth' = shardDepth.set(s, shardDepth.get(s) - 1),
      shardBusy' = shardBusy.set(s, shardBusy.get(s).exclude(Set(c))),
      clientState' = clientState.set(c, "done"),
      clientShard' = clientShard.set(c, -1),
      clientTokenReleased' = clientTokenReleased.set(c, true),
      totalInflight' = totalInflight - 1,
      totalCompleted' = if (isEscape) totalCompleted else totalCompleted + 1,
      totalEscapes' = if (isEscape) totalEscapes + 1 else totalEscapes,
    },
    clockTick' = clockTick + 1,
    pressureLevel' = pressureLevel,
    activeShards' = activeShards,
    mailboxCap' = mailboxCap,
    planGen' = planGen,
    strategy' = strategy,
    escalated' = escalated,
    shardEpoch' = shardEpoch,
    restartTimestamps' = restartTimestamps,
    totalRestarts' = totalRestarts,
    totalFaultReplies' = totalFaultReplies,
    totalShed' = totalShed,
    totalReroutes' = totalReroutes,
  }

  action shardCrashAndSupervise(s: int): bool = all {
    s.in(SHARDS),
    not(escalated),
    val affectedShards =
      if (strategy == "one_for_one") Set(s)
      else SHARDS.filter(k => k >= s)
    val affectedClients =
      CLIENTS.filter(c => clientState.get(c) == "queued" and clientShard.get(c).in(affectedShards))
    val releasedCount = affectedClients.size()
    val recentRestarts =
      restartTimestamps.select(ts => clockTick - ts <= RESTART_WINDOW)
    val withinBudget = recentRestarts.length() < MAX_RESTARTS
    all {
      shardDepth' = SHARDS.mapBy(k => if (k.in(affectedShards)) 0 else shardDepth.get(k)),
      shardBusy' = SHARDS.mapBy(k => if (k.in(affectedShards)) Set() else shardBusy.get(k)),
      clientState' = CLIENTS.mapBy(c => if (c.in(affectedClients)) "fault_replied" else clientState.get(c)),
      clientShard' = CLIENTS.mapBy(c => if (c.in(affectedClients)) -1 else clientShard.get(c)),
      clientTokenReleased' = CLIENTS.mapBy(c => if (c.in(affectedClients)) true else clientTokenReleased.get(c)),
      totalInflight' = totalInflight - releasedCount,
      totalFaultReplies' = totalFaultReplies + releasedCount,
      if (withinBudget) all {
        escalated' = false,
        shardEpoch' = SHARDS.mapBy(k => if (k.in(affectedShards)) shardEpoch.get(k) + 1 else shardEpoch.get(k)),
        restartTimestamps' = recentRestarts.append(clockTick),
        totalRestarts' = totalRestarts + 1,
      } else all {
        escalated' = true,
        shardEpoch' = shardEpoch,
        restartTimestamps' = recentRestarts,
        totalRestarts' = totalRestarts,
      },
      clockTick' = clockTick + 1,
      pressureLevel' = pressureLevel,
      activeShards' = activeShards,
      mailboxCap' = mailboxCap,
      planGen' = planGen,
      strategy' = strategy,
      totalShed' = totalShed,
      totalCompleted' = totalCompleted,
      totalEscapes' = totalEscapes,
      totalReroutes' = totalReroutes,
    }
  }

  action hardwarePressureRescale(newPressure: int): bool = all {
    newPressure.in(Set(0, 1, 2)),
    newPressure != pressureLevel,
    pressureLevel' = newPressure,
    activeShards' = shardsForPressure(newPressure),
    mailboxCap' = capForPressure(newPressure),
    planGen' = planGen + 1,
    clockTick' = clockTick + 1,
    strategy' = strategy,
    escalated' = escalated,
    shardEpoch' = shardEpoch,
    shardDepth' = shardDepth,
    shardBusy' = shardBusy,
    clientState' = clientState,
    clientShard' = clientShard,
    clientTokenReleased' = clientTokenReleased,
    restartTimestamps' = restartTimestamps,
    totalRestarts' = totalRestarts,
    totalFaultReplies' = totalFaultReplies,
    totalShed' = totalShed,
    totalCompleted' = totalCompleted,
    totalEscapes' = totalEscapes,
    totalReroutes' = totalReroutes,
    totalInflight' = totalInflight,
  }

  action clientRecycle(c: int): bool = all {
    c.in(CLIENTS),
    clientState.get(c).in(Set("done", "fault_replied", "shed")),
    clientTokenReleased.get(c),
    clientState' = clientState.set(c, "idle"),
    clockTick' = clockTick + 1,
    pressureLevel' = pressureLevel,
    activeShards' = activeShards,
    mailboxCap' = mailboxCap,
    planGen' = planGen,
    strategy' = strategy,
    escalated' = escalated,
    shardEpoch' = shardEpoch,
    shardDepth' = shardDepth,
    shardBusy' = shardBusy,
    clientShard' = clientShard,
    clientTokenReleased' = clientTokenReleased,
    restartTimestamps' = restartTimestamps,
    totalRestarts' = totalRestarts,
    totalFaultReplies' = totalFaultReplies,
    totalShed' = totalShed,
    totalCompleted' = totalCompleted,
    totalEscapes' = totalEscapes,
    totalReroutes' = totalReroutes,
    totalInflight' = totalInflight,
  }

  action switchStrategy(newStrat: str): bool = all {
    newStrat.in(Set("one_for_one", "rest_for_one")),
    totalInflight == 0,
    not(escalated),
    strategy' = newStrat,
    clockTick' = clockTick + 1,
    pressureLevel' = pressureLevel,
    activeShards' = activeShards,
    mailboxCap' = mailboxCap,
    planGen' = planGen,
    escalated' = escalated,
    shardEpoch' = shardEpoch,
    shardDepth' = shardDepth,
    shardBusy' = shardBusy,
    clientState' = clientState,
    clientShard' = clientShard,
    clientTokenReleased' = clientTokenReleased,
    restartTimestamps' = restartTimestamps,
    totalRestarts' = totalRestarts,
    totalFaultReplies' = totalFaultReplies,
    totalShed' = totalShed,
    totalCompleted' = totalCompleted,
    totalEscapes' = totalEscapes,
    totalReroutes' = totalReroutes,
    totalInflight' = totalInflight,
  }

  action step: bool = any {
    nondet c = CLIENTS.oneOf()
    nondet a = SHARDS.oneOf()
    nondet b = SHARDS.oneOf()
    clientAdmitLeastLoaded(c, a, b),
    nondet c = CLIENTS.oneOf()
    nondet alt = SHARDS.oneOf()
    effectResumeBackpressure(c, alt),
    nondet c = CLIENTS.oneOf()
    nondet esc = Set(false, true).oneOf()
    clientCompleteOrEscape(c, esc),
    nondet s = SHARDS.oneOf()
    shardCrashAndSupervise(s),
    nondet p = Set(0, 1, 2).oneOf()
    hardwarePressureRescale(p),
    nondet c = CLIENTS.oneOf()
    clientRecycle(c),
    nondet st = Set("one_for_one", "rest_for_one").oneOf()
    switchStrategy(st),
  }

  val invExactCreditConservation: bool = all {
    SHARDS.forall(s => shardDepth.get(s) == shardBusy.get(s).size() and shardDepth.get(s) >= 0),
    totalInflight == SHARDS.fold(0, (acc, s) => acc + shardDepth.get(s)),
    totalInflight == CLIENTS.filter(c => clientState.get(c) == "queued").size(),
  }

  val invExactlyOnceTokenOwnership: bool =
    CLIENTS.forall(c =>
      if (clientState.get(c) == "queued")
        not(clientTokenReleased.get(c)) and clientShard.get(c).in(SHARDS) and c.in(shardBusy.get(clientShard.get(c)))
      else
        clientTokenReleased.get(c) and clientShard.get(c) == -1
    )

  val invNoClientShardAliasing: bool =
    SHARDS.forall(s1 => SHARDS.forall(s2 =>
      s1 != s2 implies shardBusy.get(s1).intersect(shardBusy.get(s2)).size() == 0))

  val invAdaptiveBoundsPositive: bool = all {
    activeShards >= 1 and activeShards <= 4,
    mailboxCap >= 1 and mailboxCap <= 3,
    planGen >= 1,
    SHARDS.forall(s => shardEpoch.get(s) >= 1),
  }

  val invRestartIntensityBounded: bool =
    restartTimestamps.length() <= MAX_RESTARTS

  val invAll: bool = all {
    invExactCreditConservation,
    invExactlyOnceTokenOwnership,
    invNoClientShardAliasing,
    invAdaptiveBoundsPositive,
    invRestartIntensityBounded,
  }

  run backpressureRerouteAndEscapeUnwindTest =
    init
      .then(hardwarePressureRescale(2))
      .then(clientAdmitLeastLoaded(0, 0, 0))
      .then(clientAdmitLeastLoaded(1, 0, 0))
      .then(hardwarePressureRescale(0))
      .then(effectResumeBackpressure(1, 2))
      .then(clientCompleteOrEscape(0, true))
      .then(clientCompleteOrEscape(1, false))
      .expect(and {
        invAll,
        totalInflight == 0,
        totalReroutes == 1,
        totalEscapes == 1,
        totalCompleted == 1,
      })

  run supervisedOneForOneCrashIsolationTest =
    init
      .then(clientAdmitLeastLoaded(0, 0, 0))
      .then(clientAdmitLeastLoaded(1, 2, 2))
      .then(shardCrashAndSupervise(0))
      .expect(and {
        invAll,
        not(escalated),
        shardEpoch.get(0) == 2,
        shardEpoch.get(2) == 1,
        clientState.get(0) == "fault_replied",
        clientState.get(1) == "queued",
        totalFaultReplies == 1,
        totalInflight == 1,
      })

  run supervisedRestForOneDownstreamRestartTest =
    init
      .then(switchStrategy("rest_for_one"))
      .then(clientAdmitLeastLoaded(0, 0, 0))
      .then(clientAdmitLeastLoaded(1, 1, 1))
      .then(clientAdmitLeastLoaded(2, 3, 3))
      .then(shardCrashAndSupervise(1))
      .expect(and {
        invAll,
        shardEpoch.get(0) == 1,
        shardEpoch.get(1) == 2,
        shardEpoch.get(2) == 2,
        shardEpoch.get(3) == 2,
        clientState.get(0) == "queued",
        clientState.get(1) == "fault_replied",
        clientState.get(2) == "fault_replied",
        totalInflight == 1,
      })

  run supervisedRestartStormEscalatesFailClosedTest =
    init
      .then(shardCrashAndSupervise(0))
      .then(shardCrashAndSupervise(0))
      .then(shardCrashAndSupervise(0))
      .then(shardCrashAndSupervise(0))
      .then(clientAdmitLeastLoaded(0, 0, 1))
      .expect(and {
        invAll,
        escalated,
        clientState.get(0) == "shed",
        totalShed == 1,
        totalInflight == 0,
      })
}
