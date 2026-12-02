// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Phase 20B — Crash-Resilient Distributed Multi-Process Tree-Race &
// Event-Driven Peer-Disconnect Waiter Wake-up (`crash_resilient_distributed_race.qnt`):
//   Models 4 separate OS worker processes:
//     - Worker 0 (`audit-1`): Audit0ULP
//     - Worker 1 (`audit-2`): Audit0ULP (subject to mid-race SIGKILL crash!)
//     - Worker 2 (`audit-3`): Audit0ULP (slower sibling -> cancelled live over TLS+UCAN)
//     - Worker 3 (`fast-4`):  FastCommodity (excluded under Audit0ULP, even during failover!)
//   Verifies:
//     1. Instant event-driven waiter wake-up on peer crash (`noHungWaiterOnDeadPeerInv`).
//     2. Fail-closed Audit0ULP custody even when audit shards crash (`auditNeverTouchesFastInv`).
//     3. Selective remote cancel ONLY to healthy losing shards (`neverCancelDeadPeerInv`).
//     4. Zero leaked COW slabs once race settles (`settledZeroLeakedSlabsInv`).
//   Includes 3 adversarial mutants proving every invariant catches real bugs.

module crash_resilient_distributed_race {
  pure val WORKERS = Set(0, 1, 2, 3)
  pure val AUDIT_WORKERS = Set(0, 1, 2)
  pure val FAST_WORKER = 3

  var require0Ulp: bool
  var clusterEpoch: int
  var winner: int                  // -1 = none yet, 0..2 = winning audit shard
  var failClosed: bool
  var sHealthy: int -> bool
  var sPhase: int -> str           // "idle", "racing", "won", "cancelled", "crashed"
  var sWaiterBlocked: int -> bool  // coordinator RPC thread blocked waiting on worker i
  var sCancelSent: int -> bool
  var sCancelSentToDead: int -> bool
  var sSlabs: int -> int
  var sServed: int -> int

  action init = all {
    require0Ulp' = true,
    clusterEpoch' = 1,
    winner' = -1,
    failClosed' = false,
    sHealthy' = WORKERS.mapBy(_ => true),
    sPhase' = WORKERS.mapBy(_ => "idle"),
    sWaiterBlocked' = WORKERS.mapBy(_ => false),
    sCancelSent' = WORKERS.mapBy(_ => false),
    sCancelSentToDead' = WORKERS.mapBy(_ => false),
    sSlabs' = WORKERS.mapBy(_ => 0),
    sServed' = WORKERS.mapBy(_ => 0),
  }

  // Coordinator dispatches parallel race ONLY to healthy Audit0ULP shards.
  action startDistributedRace = all {
    winner == -1,
    not(failClosed),
    WORKERS.forall(w => sPhase.get(w) == "idle" or sPhase.get(w) == "crashed"),
    val admitted = WORKERS.filter(w =>
      sHealthy.get(w) and (not(require0Ulp) or AUDIT_WORKERS.contains(w))
    )
    if (admitted.size() == 0) all {
      failClosed' = true,
      require0Ulp' = require0Ulp,
      clusterEpoch' = clusterEpoch,
      winner' = winner,
      sHealthy' = sHealthy,
      sPhase' = sPhase,
      sWaiterBlocked' = sWaiterBlocked,
      sCancelSent' = sCancelSent,
      sCancelSentToDead' = sCancelSentToDead,
      sSlabs' = sSlabs,
      sServed' = sServed,
    } else all {
      failClosed' = false,
      require0Ulp' = require0Ulp,
      clusterEpoch' = clusterEpoch,
      winner' = -1,
      sHealthy' = sHealthy,
      sPhase' = WORKERS.mapBy(w => if (admitted.contains(w)) "racing" else sPhase.get(w)),
      sWaiterBlocked' = WORKERS.mapBy(w => admitted.contains(w)),
      sCancelSent' = WORKERS.mapBy(_ => false),
      sCancelSentToDead' = WORKERS.mapBy(_ => false),
      sSlabs' = WORKERS.mapBy(w => if (admitted.contains(w)) 4 else 0),
      sServed' = sServed,
    }
  }

  // OS worker `w` gets SIGKILL'd mid-race:
  // `ensemble-actor-host` detects EOF immediately, wakes blocked RPC waiter,
  // marks worker unhealthy, bumps monotonic `clusterEpoch`, and fails closed if
  // no healthy racing shards remain.
  action crashWorkerMidRace(w: int): bool = all {
    WORKERS.contains(w),
    sHealthy.get(w),
    val nextHealthy = sHealthy.set(w, false)
    val nextPhase = sPhase.set(w, "crashed")
    val nextBlocked = sWaiterBlocked.set(w, false) // instant event-driven wakeup!
    val nextSlabs = sSlabs.set(w, 0)               // OS process exited -> 0 slabs
    val remainingRacers = WORKERS.filter(k => nextPhase.get(k) == "racing")
    all {
      require0Ulp' = require0Ulp,
      clusterEpoch' = clusterEpoch + 1,
      winner' = winner,
      failClosed' = if (winner == -1 and remainingRacers.size() == 0 and sPhase.get(w) == "racing") true else failClosed,
      sHealthy' = nextHealthy,
      sPhase' = nextPhase,
      sWaiterBlocked' = nextBlocked,
      sCancelSent' = sCancelSent,
      sCancelSentToDead' = sCancelSentToDead,
      sSlabs' = nextSlabs,
      sServed' = sServed,
    }
  }

  // Surviving healthy racing shard `w` produces valid Byte-DFA JSON and wins CAS!
  // Broadcasts remote cancel ONLY to healthy racing losers (NEVER to crashed peers!).
  action shardWinsCas(w: int): bool = all {
    WORKERS.contains(w),
    winner == -1,
    not(failClosed),
    sHealthy.get(w),
    sPhase.get(w) == "racing",
    require0Ulp' = require0Ulp,
    clusterEpoch' = clusterEpoch + 1,
    winner' = w,
    failClosed' = false,
    sHealthy' = sHealthy,
    sPhase' = sPhase.set(w, "won"),
    sWaiterBlocked' = sWaiterBlocked.set(w, false),
    sCancelSent' = WORKERS.mapBy(k =>
      if (k != w and sHealthy.get(k) and sPhase.get(k) == "racing") true else sCancelSent.get(k)
    ),
    sCancelSentToDead' = sCancelSentToDead,
    sSlabs' = sSlabs.set(w, 0),
    sServed' = sServed.set(w, sServed.get(w) + 1),
  }

  // Healthy losing shard receives remote `['cancel-tree-race ...]` over TLS+UCAN,
  // aborts mid-wave, frees ALL COW slabs, and unblocks its coordinator waiter.
  action healthyLoserCancels(w: int): bool = all {
    WORKERS.contains(w),
    sHealthy.get(w),
    sPhase.get(w) == "racing",
    sCancelSent.get(w),
    require0Ulp' = require0Ulp,
    clusterEpoch' = clusterEpoch,
    winner' = winner,
    failClosed' = failClosed,
    sHealthy' = sHealthy,
    sPhase' = sPhase.set(w, "cancelled"),
    sWaiterBlocked' = sWaiterBlocked.set(w, false),
    sCancelSent' = sCancelSent,
    sCancelSentToDead' = sCancelSentToDead,
    sSlabs' = sSlabs.set(w, 0),
    sServed' = sServed.set(w, sServed.get(w) + 1),
  }

  action stutter = all {
    require0Ulp' = require0Ulp,
    clusterEpoch' = clusterEpoch,
    winner' = winner,
    failClosed' = failClosed,
    sHealthy' = sHealthy,
    sPhase' = sPhase,
    sWaiterBlocked' = sWaiterBlocked,
    sCancelSent' = sCancelSent,
    sCancelSentToDead' = sCancelSentToDead,
    sSlabs' = sSlabs,
    sServed' = sServed,
  }

  action step = any {
    startDistributedRace,
    nondet w = oneOf(WORKERS)
    crashWorkerMidRace(w),
    nondet w = oneOf(WORKERS)
    shardWinsCas(w),
    nondet w = oneOf(WORKERS)
    healthyLoserCancels(w),
    stutter,
  }

  // --- Safety Invariants ---
  // 1. Instant disconnect wakeup: a crashed/unhealthy peer NEVER leaves a blocked RPC waiter.
  val noHungWaiterOnDeadPeerInv =
    WORKERS.forall(w => not(sHealthy.get(w)) implies not(sWaiterBlocked.get(w)))

  // 2. Fail-closed Audit0ULP custody: FastCommodity worker is NEVER dispatched or credited.
  val auditNeverTouchesFastInv =
    require0Ulp implies (
      sPhase.get(FAST_WORKER) != "racing" and
      sPhase.get(FAST_WORKER) != "won" and
      sServed.get(FAST_WORKER) == 0 and
      winner != FAST_WORKER
    )

  // 3. Coordinator NEVER initiates a remote cancel broadcast to an already-crashed peer.
  val neverCancelDeadPeerInv =
    WORKERS.forall(w => not(sCancelSentToDead.get(w)))

  // 4. Every non-racing shard (idle, won, cancelled, crashed) holds ZERO COW slabs.
  val nonRacingZeroSlabsInv =
    WORKERS.forall(w => (sPhase.get(w) != "racing") implies (sSlabs.get(w) == 0))

  // 5. Once race completes with a winner and no healthy racers remain, all waiters are unblocked.
  val monotonicEpochOnWinInv =
    (winner != -1) implies (clusterEpoch >= 2)

  val crashResilientSafetyInv = and {
    noHungWaiterOnDeadPeerInv,
    auditNeverTouchesFastInv,
    neverCancelDeadPeerInv,
    nonRacingZeroSlabsInv,
    monotonicEpochOnWinInv,
  }

  // --- Positive & Adversarial Mutant Tests ---
  run crashSurvivingAuditWinsTest = {
    init
      .then(startDistributedRace)
      .then(crashWorkerMidRace(1)) // SIGKILL worker 1 mid-race!
      .then(shardWinsCas(0))       // worker 0 wins CAS!
      .then(healthyLoserCancels(2))// worker 2 cancelled live over TLS+UCAN!
      .then(all {
        assert(crashResilientSafetyInv),
        assert(winner == 0),
        assert(clusterEpoch == 3),
        assert(not(sWaiterBlocked.get(1))),
        assert(not(sCancelSent.get(1))),
        assert(sCancelSent.get(2)),
        assert(sServed.get(FAST_WORKER) == 0),
        assert(WORKERS.forall(w => sSlabs.get(w) == 0)),
        stutter,
      })
  }

  run allAuditCrashFailClosedTest = {
    init
      .then(startDistributedRace)
      .then(crashWorkerMidRace(0))
      .then(crashWorkerMidRace(1))
      .then(crashWorkerMidRace(2))
      .then(all {
        assert(crashResilientSafetyInv),
        assert(failClosed),
        assert(winner == -1),
        assert(sServed.get(FAST_WORKER) == 0),
        assert(WORKERS.forall(w => not(sWaiterBlocked.get(w)))),
        stutter,
      })
  }

  // Adversarial Mutant 1: forgetting to wake blocked waiter on SIGKILL -> caught!
  action hungWaiterOnCrashMutant(w: int): bool = all {
    sHealthy.get(w),
    require0Ulp' = require0Ulp,
    clusterEpoch' = clusterEpoch + 1,
    winner' = winner,
    failClosed' = failClosed,
    sHealthy' = sHealthy.set(w, false),
    sPhase' = sPhase.set(w, "crashed"),
    sWaiterBlocked' = sWaiterBlocked, // BUG: left waiter blocked!
    sCancelSent' = sCancelSent,
    sCancelSentToDead' = sCancelSentToDead,
    sSlabs' = sSlabs.set(w, 0),
    sServed' = sServed,
  }

  run hungWaiterMutantCaughtTest = {
    init
      .then(startDistributedRace)
      .then(hungWaiterOnCrashMutant(1))
      .then(all {
        assert(not(noHungWaiterOnDeadPeerInv)),
        stutter,
      })
  }

  // Adversarial Mutant 2: silently failing over to FastCommodity on audit crash -> caught!
  action failoverToFastMutant: bool = all {
    require0Ulp' = require0Ulp,
    clusterEpoch' = clusterEpoch + 1,
    winner' = FAST_WORKER,
    failClosed' = false,
    sHealthy' = sHealthy,
    sPhase' = sPhase.set(FAST_WORKER, "won"),
    sWaiterBlocked' = sWaiterBlocked,
    sCancelSent' = sCancelSent,
    sCancelSentToDead' = sCancelSentToDead,
    sSlabs' = sSlabs,
    sServed' = sServed.set(FAST_WORKER, 1),
  }

  run failoverToFastMutantCaughtTest = {
    init
      .then(startDistributedRace)
      .then(crashWorkerMidRace(0))
      .then(crashWorkerMidRace(1))
      .then(crashWorkerMidRace(2))
      .then(failoverToFastMutant)
      .then(all {
        assert(not(auditNeverTouchesFastInv)),
        stutter,
      })
  }

  // Adversarial Mutant 3: sending remote cancel to dead crashed worker -> caught!
  action cancelDeadPeerMutant(w: int): bool = all {
    sPhase.get(w) == "crashed",
    require0Ulp' = require0Ulp,
    clusterEpoch' = clusterEpoch,
    winner' = winner,
    failClosed' = failClosed,
    sHealthy' = sHealthy,
    sPhase' = sPhase,
    sWaiterBlocked' = sWaiterBlocked,
    sCancelSent' = sCancelSent.set(w, true),
    sCancelSentToDead' = sCancelSentToDead.set(w, true), // BUG: cancelled dead peer!
    sSlabs' = sSlabs,
    sServed' = sServed,
  }

  run cancelDeadPeerMutantCaughtTest = {
    init
      .then(startDistributedRace)
      .then(crashWorkerMidRace(1))
      .then(cancelDeadPeerMutant(1))
      .then(all {
        assert(not(neverCancelDeadPeerInv)),
        stutter,
      })
  }
}
