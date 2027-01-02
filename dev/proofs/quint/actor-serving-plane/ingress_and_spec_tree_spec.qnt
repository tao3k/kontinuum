// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Server.ServingPlane.IngressAndSpecTree
// Feature:   ActorServingPlaneProtocol
//
// Bounded Fine-Grained Multi-Actor Concurrent Interleaving Specification for:
//   (B) Lock-free three-state scheduler ingress wake gate with outside-lock sleep
//       (`server/scheduler-plane/serve-ingress-lifecycle.ss` +
//       `server/scheduler-plane/scheduler-ingress-admit.ss`), and
//   (C) Zero-thread static DirectReplyPeer speculative tree gather under
//       concurrent worker appends and adversarial duplicate-reply storms
//       (`server/scheduler-plane/features/speculative-cascade/spec-tree-actors.ss`).
//
// Unbounded universal invariants live in:
//   `dev/proofs/lean/ActorServingPlane/SchedulerIngressAndSpecTreeGatherSafety.lean`.

module ingress_and_spec_tree_spec {

  pure val ING_SIGNALERS = Set(0, 1, 2)
  pure val ING_MAX_WORK = 8
  pure val ST_BRANCHES = Set(0, 1, 2)
  pure val ST_MAX_NODES = 6

  // Wake slot encoding: 0 = IDLE, -1 = WAKE_PENDING, >0 = SLEEPING(gen)
  var ingWakeSlot: int
  var ingNextGen: int
  var ingPostedGens: Set[int]
  var ingSubmitted: int
  var ingDrained: int
  var ingShutdown: bool
  var ingSchedLockHeld: bool
  var ingSigPc: int -> str
  var ingSchedPc: str
  var ingSchedGen: int

  var stNextNode: int
  var stParents: int -> int
  var stDepths: int -> int
  var stWorkPc: int -> str
  var stWorkSlot: int -> int
  var stWorkParent: int -> int
  var stSettled: Set[int]
  var stRemaining: int
  var stDonePosts: int
  var stDupDrops: int

  action init = all {
    ingWakeSlot' = 0,
    ingNextGen' = 0,
    ingPostedGens' = Set(),
    ingSubmitted' = 0,
    ingDrained' = 0,
    ingShutdown' = false,
    ingSchedLockHeld' = false,
    ingSigPc' = ING_SIGNALERS.mapBy(_ => "idle"),
    ingSchedPc' = "run",
    ingSchedGen' = 0,
    stNextNode' = 1,
    stParents' = Map(0 -> -1),
    stDepths' = Map(0 -> 0),
    stWorkPc' = ST_BRANCHES.mapBy(_ => "idle"),
    stWorkSlot' = ST_BRANCHES.mapBy(_ => 0),
    stWorkParent' = ST_BRANCHES.mapBy(_ => 0),
    stSettled' = Set(),
    stRemaining' = ST_BRANCHES.size(),
    stDonePosts' = 0,
    stDupDrops' = 0,
  }

  action keepSpecTree = all {
    stNextNode' = stNextNode,
    stParents' = stParents,
    stDepths' = stDepths,
    stWorkPc' = stWorkPc,
    stWorkSlot' = stWorkSlot,
    stWorkParent' = stWorkParent,
    stSettled' = stSettled,
    stRemaining' = stRemaining,
    stDonePosts' = stDonePosts,
    stDupDrops' = stDupDrops,
  }

  action keepIngress = all {
    ingWakeSlot' = ingWakeSlot,
    ingNextGen' = ingNextGen,
    ingPostedGens' = ingPostedGens,
    ingSubmitted' = ingSubmitted,
    ingDrained' = ingDrained,
    ingShutdown' = ingShutdown,
    ingSchedLockHeld' = ingSchedLockHeld,
    ingSigPc' = ingSigPc,
    ingSchedPc' = ingSchedPc,
    ingSchedGen' = ingSchedGen,
  }

  // ---- Part B actions: 3-State Lock-Free Scheduler Ingress Wake Gate ----
  action ingSigPublish(k: int): bool = all {
    ingSigPc.get(k) == "idle",
    not(ingShutdown),
    ingSubmitted < ING_MAX_WORK,
    ingSubmitted' = ingSubmitted + 1,
    ingSigPc' = ingSigPc.set(k, "published"),
    ingWakeSlot' = ingWakeSlot,
    ingNextGen' = ingNextGen,
    ingPostedGens' = ingPostedGens,
    ingDrained' = ingDrained,
    ingShutdown' = ingShutdown,
    ingSchedLockHeld' = ingSchedLockHeld,
    ingSchedPc' = ingSchedPc,
    ingSchedGen' = ingSchedGen,
    keepSpecTree,
  }

  action ingSigNotify(k: int): bool = all {
    ingSigPc.get(k) == "published",
    ingSigPc' = ingSigPc.set(k, "idle"),
    if (ingWakeSlot == -1) all {
      ingWakeSlot' = -1,
      ingPostedGens' = ingPostedGens,
    } else if (ingWakeSlot == 0) all {
      ingWakeSlot' = -1,
      ingPostedGens' = ingPostedGens,
    } else all {
      ingWakeSlot' = -1,
      ingPostedGens' = ingPostedGens.union(Set(ingWakeSlot)),
    },
    ingNextGen' = ingNextGen,
    ingSubmitted' = ingSubmitted,
    ingDrained' = ingDrained,
    ingShutdown' = ingShutdown,
    ingSchedLockHeld' = ingSchedLockHeld,
    ingSchedPc' = ingSchedPc,
    ingSchedGen' = ingSchedGen,
    keepSpecTree,
  }

  action ingTriggerShutdown = all {
    not(ingShutdown),
    ingShutdown' = true,
    if (ingWakeSlot > 0) all {
      ingPostedGens' = ingPostedGens.union(Set(ingWakeSlot)),
      ingWakeSlot' = -1,
    } else all {
      ingPostedGens' = ingPostedGens,
      ingWakeSlot' = -1,
    },
    ingNextGen' = ingNextGen,
    ingSubmitted' = ingSubmitted,
    ingDrained' = ingDrained,
    ingSchedLockHeld' = ingSchedLockHeld,
    ingSigPc' = ingSigPc,
    ingSchedPc' = ingSchedPc,
    ingSchedGen' = ingSchedGen,
    keepSpecTree,
  }

  action ingSchedStepClearWake = all {
    ingSchedPc == "run",
    if (ingWakeSlot == -1) all {
      ingWakeSlot' = 0,
      ingSchedPc' = "run",
    } else all {
      ingWakeSlot' = ingWakeSlot,
      ingSchedPc' = "cleared",
    },
    ingSchedLockHeld' = false,
    ingNextGen' = ingNextGen,
    ingPostedGens' = ingPostedGens,
    ingSubmitted' = ingSubmitted,
    ingDrained' = ingDrained,
    ingShutdown' = ingShutdown,
    ingSigPc' = ingSigPc,
    ingSchedGen' = ingSchedGen,
    keepSpecTree,
  }

  action ingSchedStepArm = all {
    ingSchedPc == "cleared",
    if (ingWakeSlot == 0) all {
      ingNextGen' = ingNextGen + 1,
      ingWakeSlot' = ingNextGen + 1,
      ingSchedGen' = ingNextGen + 1,
      ingSchedPc' = "armed",
    } else all {
      ingNextGen' = ingNextGen,
      ingWakeSlot' = 0,
      ingSchedGen' = 0,
      ingSchedPc' = "run",
    },
    ingSchedLockHeld' = false,
    ingPostedGens' = ingPostedGens,
    ingSubmitted' = ingSubmitted,
    ingDrained' = ingDrained,
    ingShutdown' = ingShutdown,
    ingSigPc' = ingSigPc,
    keepSpecTree,
  }

  action ingSchedRecheckOrPark = all {
    ingSchedPc == "armed",
    if (ingDrained < ingSubmitted or ingShutdown) all {
      ingWakeSlot' = if (ingWakeSlot == ingSchedGen) 0 else ingWakeSlot,
      ingSchedGen' = 0,
      ingSchedPc' = "run",
    } else all {
      ingWakeSlot' = ingWakeSlot,
      ingSchedGen' = ingSchedGen,
      ingSchedPc' = "parked",
    },
    ingSchedLockHeld' = false,
    ingNextGen' = ingNextGen,
    ingPostedGens' = ingPostedGens,
    ingSubmitted' = ingSubmitted,
    ingDrained' = ingDrained,
    ingShutdown' = ingShutdown,
    ingSigPc' = ingSigPc,
    keepSpecTree,
  }

  action ingSchedWakeAndCleanup = all {
    ingSchedPc == "parked",
    ingPostedGens.contains(ingSchedGen),
    ingWakeSlot' = if (ingWakeSlot == ingSchedGen) 0 else ingWakeSlot,
    ingSchedGen' = 0,
    ingSchedPc' = "run",
    ingSchedLockHeld' = false,
    ingNextGen' = ingNextGen,
    ingPostedGens' = ingPostedGens,
    ingSubmitted' = ingSubmitted,
    ingDrained' = ingDrained,
    ingShutdown' = ingShutdown,
    ingSigPc' = ingSigPc,
    keepSpecTree,
  }

  action ingSchedDrainAll = all {
    ingSchedPc == "run",
    ingDrained < ingSubmitted,
    ingDrained' = ingSubmitted,
    ingSchedLockHeld' = false,
    ingWakeSlot' = ingWakeSlot,
    ingNextGen' = ingNextGen,
    ingPostedGens' = ingPostedGens,
    ingSubmitted' = ingSubmitted,
    ingShutdown' = ingShutdown,
    ingSigPc' = ingSigPc,
    ingSchedPc' = ingSchedPc,
    ingSchedGen' = ingSchedGen,
    keepSpecTree,
  }

  // ---- Part C actions: Zero-Thread DirectReplyPeer Spec-Tree Gather ----
  action stWorkerReserve(b: int): bool = all {
    stWorkPc.get(b) == "idle",
    stNextNode < ST_MAX_NODES,
    nondet p = 0.to(stNextNode - 1).oneOf()
    all {
      stWorkSlot' = stWorkSlot.set(b, stNextNode),
      stWorkParent' = stWorkParent.set(b, p),
      stNextNode' = stNextNode + 1,
      stWorkPc' = stWorkPc.set(b, "reserved"),
      stParents' = stParents,
      stDepths' = stDepths,
      stSettled' = stSettled,
      stRemaining' = stRemaining,
      stDonePosts' = stDonePosts,
      stDupDrops' = stDupDrops,
      keepIngress,
    }
  }

  action stWorkerCommitAndDirectReply(b: int): bool = all {
    stWorkPc.get(b) == "reserved",
    val slot = stWorkSlot.get(b)
    val par  = stWorkParent.get(b)
    val parDepth = if (stDepths.keys().contains(par)) stDepths.get(par) else 0
    all {
      stParents' = stParents.put(slot, par),
      stDepths' = stDepths.put(slot, parDepth + 1),
      stWorkPc' = stWorkPc.set(b, "replied"),
      if (stSettled.contains(b)) all {
        stDupDrops' = stDupDrops + 1,
        stSettled' = stSettled,
        stRemaining' = stRemaining,
        stDonePosts' = stDonePosts,
      } else all {
        stSettled' = stSettled.union(Set(b)),
        stRemaining' = stRemaining - 1,
        stDonePosts' = if (stRemaining - 1 == 0) stDonePosts + 1 else stDonePosts,
        stDupDrops' = stDupDrops,
      },
      stNextNode' = stNextNode,
      stWorkSlot' = stWorkSlot,
      stWorkParent' = stWorkParent,
      keepIngress,
    }
  }

  action stDuplicateReplyAdversary(b: int): bool = all {
    stSettled.contains(b),
    stDupDrops' = stDupDrops + 1,
    stNextNode' = stNextNode,
    stParents' = stParents,
    stDepths' = stDepths,
    stWorkPc' = stWorkPc,
    stWorkSlot' = stWorkSlot,
    stWorkParent' = stWorkParent,
    stSettled' = stSettled,
    stRemaining' = stRemaining,
    stDonePosts' = stDonePosts,
    keepIngress,
  }

  action step = any {
    nondet k = ING_SIGNALERS.oneOf()
    any { ingSigPublish(k), ingSigNotify(k) },
    ingTriggerShutdown,
    ingSchedStepClearWake,
    ingSchedStepArm,
    ingSchedRecheckOrPark,
    ingSchedWakeAndCleanup,
    ingSchedDrainAll,
    nondet b = ST_BRANCHES.oneOf()
    any { stWorkerReserve(b), stWorkerCommitAndDirectReply(b), stDuplicateReplyAdversary(b) },
  }

  val invIngressNoLostWakeThreeState: bool =
    (ingSchedPc == "parked"
      and (ingDrained < ingSubmitted or ingShutdown)
      and ING_SIGNALERS.forall(k => ingSigPc.get(k) != "published"))
    implies ingPostedGens.contains(ingSchedGen)

  val invIngressNoMutexAndConserved: bool =
    not(ingSchedLockHeld) and ingDrained <= ingSubmitted

  val invSpecTreeExactOnceGatherPost: bool =
    stRemaining == ST_BRANCHES.size() - stSettled.size() and
    ((stRemaining > 0) implies stDonePosts == 0) and
    ((stRemaining == 0) implies stDonePosts == 1)

  val invSpecTreeTopologicalCausality: bool =
    stParents.keys().forall(idx =>
      idx == 0 or (0 <= stParents.get(idx) and stParents.get(idx) < idx))

  val invAll: bool = and {
    invIngressNoLostWakeThreeState,
    invIngressNoMutexAndConserved,
    invSpecTreeExactOnceGatherPost,
    invSpecTreeTopologicalCausality,
  }

  run testIngressThreeStateConcurrentWakeNoLoss = {
    init
      .then(ingSchedStepClearWake)
      .then(ingSigPublish(0))
      .then(ingSigNotify(0))
      .then(ingSchedStepArm)
      .expect(ingSchedPc == "run" and ingWakeSlot == 0 and ingSubmitted == 1 and invAll)
      .then(ingSchedDrainAll)
      .then(ingSchedStepClearWake)
      .then(ingSchedStepArm)
      .then(ingSchedRecheckOrPark)
      .then(ingSigPublish(1))
      .then(ingSigNotify(1))
      .expect(ingPostedGens.contains(ingSchedGen) and invAll)
      .then(ingSchedWakeAndCleanup)
      .then(ingSchedDrainAll)
      .expect(ingDrained == 2 and not(ingSchedLockHeld) and invAll)
  }

  run testSpecTreeDirectReplyDuplicateStorm = {
    init
      .then(stWorkerReserve(0))
      .then(stWorkerReserve(1))
      .then(stWorkerReserve(2))
      .then(stWorkerCommitAndDirectReply(0))
      .then(stDuplicateReplyAdversary(0))
      .then(stDuplicateReplyAdversary(0))
      .then(stWorkerCommitAndDirectReply(1))
      .then(stDuplicateReplyAdversary(1))
      .then(stWorkerCommitAndDirectReply(2))
      .then(stDuplicateReplyAdversary(2))
      .expect(stRemaining == 0 and stDonePosts == 1 and stDupDrops == 4 and invAll)
  }
}
