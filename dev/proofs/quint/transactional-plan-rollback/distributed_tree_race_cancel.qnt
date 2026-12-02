// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Phase 19B — Quint Protocol Spec & Adversarial Mutants for Cross-Node
// Distributed Parallel SRFI-226/230 Tree-Race with Mid-Flight Remote Cancel
// Broadcast and Exact Remote COW Slab Reclamation over `:std/ensemble/network`.

module distributed_tree_race_cancel {
  pure val SHARDS: Set[int] = Set(0, 1, 2)
  // Shard 0 & 1 are Audit0ULP workers; Shard 2 is a FastCommodity-only worker.
  pure val AUDIT_SHARDS: Set[int] = Set(0, 1)

  var require0Ulp: bool
  var clusterEpoch: int
  var winner: int // -1 = none
  var sPhase: int -> str
  var sCancelFlag: int -> bool
  var sSlabs: int -> int

  val distributedRaceSafetyInv: bool = and {
    clusterEpoch >= 1,
    winner >= -1,
    SHARDS.forall(i => and {
      sSlabs.get(i) >= 0,
      // Fail-closed Audit0ULP custody: Shard 2 (fast-only) NEVER races under require0Ulp!
      (require0Ulp and not(AUDIT_SHARDS.contains(i))) implies (sPhase.get(i) == "idle" and sSlabs.get(i) == 0),
      (sPhase.get(i) == "won" or sPhase.get(i) == "reclaimed" or sPhase.get(i) == "idle") implies (sSlabs.get(i) == 0),
    }),
    (winner >= 0) implies and {
      sPhase.get(winner) == "won",
      sSlabs.get(winner) == 0,
      SHARDS.forall(i => (i != winner and sPhase.get(i) == "racing") implies sCancelFlag.get(i)),
    },
  }

  action init: bool = all {
    require0Ulp' = true,
    clusterEpoch' = 1,
    winner' = -1,
    sPhase' = SHARDS.mapBy(_ => "idle"),
    sCancelFlag' = SHARDS.mapBy(_ => false),
    sSlabs' = SHARDS.mapBy(_ => 0),
  }

  action dispatchAuditShard(i: int): bool = all {
    SHARDS.contains(i),
    winner == -1,
    sPhase.get(i) == "idle",
    (not(require0Ulp) or AUDIT_SHARDS.contains(i)),
    require0Ulp' = require0Ulp,
    clusterEpoch' = clusterEpoch,
    winner' = winner,
    sPhase' = sPhase.set(i, "racing"),
    sCancelFlag' = sCancelFlag.set(i, false),
    sSlabs' = sSlabs.set(i, 4),
  }

  // Coordinator SRFI-230 CAS winner claim + remote cancel broadcast to all losing racing shards.
  action coordinatorCasWinAndBroadcast(w: int): bool = all {
    SHARDS.contains(w),
    winner == -1,
    sPhase.get(w) == "racing",
    require0Ulp' = require0Ulp,
    clusterEpoch' = clusterEpoch + 1,
    winner' = w,
    sPhase' = sPhase.set(w, "won"),
    sCancelFlag' = SHARDS.mapBy(i => if (i != w and sPhase.get(i) == "racing") true else sCancelFlag.get(i)),
    sSlabs' = sSlabs.set(w, 0),
  }

  // Losing remote OS worker observes cancelFlag at wave safe-point and frees COW slabs in O(1).
  action remoteWorkerCancelAndReclaim(i: int): bool = all {
    SHARDS.contains(i),
    sPhase.get(i) == "racing",
    sCancelFlag.get(i),
    require0Ulp' = require0Ulp,
    clusterEpoch' = clusterEpoch,
    winner' = winner,
    sPhase' = sPhase.set(i, "reclaimed"),
    sCancelFlag' = sCancelFlag,
    sSlabs' = sSlabs.set(i, 0),
  }

  action stutter: bool = all {
    require0Ulp' = require0Ulp,
    clusterEpoch' = clusterEpoch,
    winner' = winner,
    sPhase' = sPhase,
    sCancelFlag' = sCancelFlag,
    sSlabs' = sSlabs,
  }

  // Adversarial Mutant 1: Dispatches an Audit0ULP race onto FastCommodity-only Shard 2.
  action auditDowngradeToFastShardMutant: bool = all {
    require0Ulp,
    winner == -1,
    sPhase.get(2) == "idle",
    require0Ulp' = require0Ulp,
    clusterEpoch' = clusterEpoch,
    winner' = winner,
    sPhase' = sPhase.set(2, "racing"), // BUG: fast-only shard admitted into audit race!
    sCancelFlag' = sCancelFlag,
    sSlabs' = sSlabs.set(2, 4),
  }

  // Adversarial Mutant 2: Winner claims victory WITHOUT broadcasting cancel to losing shard.
  action forgotRemoteCancelBroadcastMutant(w: int): bool = all {
    SHARDS.contains(w),
    winner == -1,
    sPhase.get(w) == "racing",
    SHARDS.exists(i => i != w and sPhase.get(i) == "racing"),
    require0Ulp' = require0Ulp,
    clusterEpoch' = clusterEpoch + 1,
    winner' = w,
    sPhase' = sPhase.set(w, "won"),
    sCancelFlag' = sCancelFlag, // BUG: forgot to signal cancelFlag on losing racing worker!
    sSlabs' = sSlabs.set(w, 0),
  }

  // Adversarial Mutant 3: Remote worker transitions to reclaimed while leaking COW slabs.
  action leakedRemoteSlabOnCancelMutant(i: int): bool = all {
    SHARDS.contains(i),
    sPhase.get(i) == "racing",
    sCancelFlag.get(i),
    sSlabs.get(i) > 0,
    require0Ulp' = require0Ulp,
    clusterEpoch' = clusterEpoch,
    winner' = winner,
    sPhase' = sPhase.set(i, "reclaimed"),
    sCancelFlag' = sCancelFlag,
    sSlabs' = sSlabs, // BUG: remote COW slabs not released!
  }

  action step: bool = any {
    nondet i = oneOf(SHARDS)
    dispatchAuditShard(i),
    nondet w = oneOf(SHARDS)
    coordinatorCasWinAndBroadcast(w),
    nondet j = oneOf(SHARDS)
    remoteWorkerCancelAndReclaim(j),
    stutter,
  }

  run distributedRaceCancelLifecycleTest = {
    init
      .then(dispatchAuditShard(0))
      .then(dispatchAuditShard(1))
      .then(coordinatorCasWinAndBroadcast(0))
      .expect(distributedRaceSafetyInv and winner == 0 and sCancelFlag.get(1) and clusterEpoch == 2)
      .then(remoteWorkerCancelAndReclaim(1))
      .expect(distributedRaceSafetyInv and sSlabs.get(0) == 0 and sSlabs.get(1) == 0 and sPhase.get(1) == "reclaimed")
  }

  run auditDowngradeToFastShardMutantCaughtTest = {
    init
      .then(auditDowngradeToFastShardMutant)
      .expect(not(distributedRaceSafetyInv))
  }

  run forgotRemoteCancelBroadcastMutantCaughtTest = {
    init
      .then(dispatchAuditShard(0))
      .then(dispatchAuditShard(1))
      .then(forgotRemoteCancelBroadcastMutant(0))
      .expect(not(distributedRaceSafetyInv))
  }

  run leakedRemoteSlabOnCancelMutantCaughtTest = {
    init
      .then(dispatchAuditShard(0))
      .then(dispatchAuditShard(1))
      .then(coordinatorCasWinAndBroadcast(0))
      .then(leakedRemoteSlabOnCancelMutant(1))
      .expect(not(distributedRaceSafetyInv))
  }
}
