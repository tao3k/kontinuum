// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Server.ServingPlane
// Feature:   NativeActorServingPlaneProtocol
//
// Bounded Fine-Grained Multi-Actor Concurrent Interleaving Specification for:
//   (A) Lock-free multi-waiter broadcast egress Completion gate + Dekker
//       2-phase close (`server/scheduler-plane/serve-egress-mailbox.ss`),
//   (B) Lock-free three-state scheduler ingress wake gate with outside-lock
//       sleep (`server/scheduler-plane/serve-ingress-lifecycle.ss` +
//       `server/scheduler-plane/scheduler-ingress-admit.ss`), and
//   (C) Zero-thread static DirectReplyPeer speculative tree gather under
//       concurrent worker appends and adversarial duplicate-reply storms
//       (`server/speculative-plane/spec-tree-actors.ss`).
//
// Strict Verification Division:
//   - Lean 4 (`NativeActorServingPlaneProtocolSafety.lean`) proves unbounded
//     universal invariants on `tao3k/lean-poo`.
//   - Quint strictly exercises bounded multi-Actor micro-step interleavings
//     (Dekker SeqCst races, multi-waiter epoch sharing, timeout/wake races,
//     outside-lock ingress signaler bursts, and duplicate DirectReplyPeer
//     settlement races).

module native_actor_serving_plane_spec {

  // =========================================================================
  // Part A: Multi-Waiter Broadcast Egress Completion Gate (2 Producers,
  //         1 Closer, 2 Concurrent Waiter Actors)
  // =========================================================================
  pure val EG_PRODS   = Set(0, 1)
  pure val EG_WAITERS = Set(0, 1)
  pure val EG_MAX_ITEMS = 6

  // Producer PC: "idle" | "entered" | "enqueued"
  // Closer PC:   "idle" | "claimed" | "published"
  // Waiter PC:   "idle" | "counted" | "armed" | "parked"
  var egClosed: int                      // 0=open, 1=closing, 2=closed
  var egActivePushes: int
  var egQNormal: int
  var egQDone: int
  var egEnqNormal: int
  var egEnqDone: int
  var egDeqNormal: int
  var egDeqDone: int
  var egDroppedLate: int
  var egGhostAfterDone: int
  var egWaiters: int
  var egWakeEpoch: int                   // 0 = IDLE, >0 = ARMED(epoch)
  var egNextEpoch: int
  var egPostedEpochs: Set[int]
  var egProdPc: int -> str
  var egClosePc: str
  var egWaitPc: int -> str
  var egWaitEpoch: int -> int

  // =========================================================================
  // Part B: Three-State Lock-Free Scheduler Ingress Wake Gate (3 Concurrent
  //         Signaler Actors + 1 Single-Consumer Scheduler Actor)
  // =========================================================================
  pure val ING_SIGNALERS = Set(0, 1, 2)
  pure val ING_MAX_WORK = 8

  // Wake slot encoding:
  //   0  = IDLE
  //  -1  = WAKE_PENDING
  //  >0  = SLEEPING(gen)
  // Signaler PC: "idle" | "published"
  // Scheduler PC: "run" | "cleared" | "armed" | "parked"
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

  // =========================================================================
  // Part C: Zero-Thread DirectReplyPeer Spec-Tree Gather (3 Worker Actors +
  //         Adversarial Duplicate-Reply Injector)
  // =========================================================================
  pure val ST_BRANCHES = Set(0, 1, 2)
  pure val ST_MAX_NODES = 6

  // Worker PC: "idle" | "reserved" | "replied"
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
    egClosed' = 0,
    egActivePushes' = 0,
    egQNormal' = 0,
    egQDone' = 0,
    egEnqNormal' = 0,
    egEnqDone' = 0,
    egDeqNormal' = 0,
    egDeqDone' = 0,
    egDroppedLate' = 0,
    egGhostAfterDone' = 0,
    egWaiters' = 0,
    egWakeEpoch' = 0,
    egNextEpoch' = 0,
    egPostedEpochs' = Set(),
    egProdPc' = EG_PRODS.mapBy(_ => "idle"),
    egClosePc' = "idle",
    egWaitPc' = EG_WAITERS.mapBy(_ => "idle"),
    egWaitEpoch' = EG_WAITERS.mapBy(_ => 0),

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

  // ---- Part A frame helpers ----
  action keepIngressAndSpecTree = all {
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

  action keepEgressAndSpecTree = all {
    egClosed' = egClosed,
    egActivePushes' = egActivePushes,
    egQNormal' = egQNormal,
    egQDone' = egQDone,
    egEnqNormal' = egEnqNormal,
    egEnqDone' = egEnqDone,
    egDeqNormal' = egDeqNormal,
    egDeqDone' = egDeqDone,
    egDroppedLate' = egDroppedLate,
    egGhostAfterDone' = egGhostAfterDone,
    egWaiters' = egWaiters,
    egWakeEpoch' = egWakeEpoch,
    egNextEpoch' = egNextEpoch,
    egPostedEpochs' = egPostedEpochs,
    egProdPc' = egProdPc,
    egClosePc' = egClosePc,
    egWaitPc' = egWaitPc,
    egWaitEpoch' = egWaitEpoch,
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

  action keepEgressAndIngress = all {
    egClosed' = egClosed,
    egActivePushes' = egActivePushes,
    egQNormal' = egQNormal,
    egQDone' = egQDone,
    egEnqNormal' = egEnqNormal,
    egEnqDone' = egEnqDone,
    egDeqNormal' = egDeqNormal,
    egDeqDone' = egDeqDone,
    egDroppedLate' = egDroppedLate,
    egGhostAfterDone' = egGhostAfterDone,
    egWaiters' = egWaiters,
    egWakeEpoch' = egWakeEpoch,
    egNextEpoch' = egNextEpoch,
    egPostedEpochs' = egPostedEpochs,
    egProdPc' = egProdPc,
    egClosePc' = egClosePc,
    egWaitPc' = egWaitPc,
    egWaitEpoch' = egWaitEpoch,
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

  // ---- Part A actions: Egress Producers, Closer, Multi-Waiters ----
  action egProdEnter(p: int): bool = all {
    egProdPc.get(p) == "idle",
    egEnqNormal < EG_MAX_ITEMS,
    egActivePushes' = egActivePushes + 1,
    egProdPc' = egProdPc.set(p, "entered"),
    egClosed' = egClosed,
    egQNormal' = egQNormal,
    egQDone' = egQDone,
    egEnqNormal' = egEnqNormal,
    egEnqDone' = egEnqDone,
    egDeqNormal' = egDeqNormal,
    egDeqDone' = egDeqDone,
    egDroppedLate' = egDroppedLate,
    egGhostAfterDone' = egGhostAfterDone,
    egWaiters' = egWaiters,
    egWakeEpoch' = egWakeEpoch,
    egNextEpoch' = egNextEpoch,
    egPostedEpochs' = egPostedEpochs,
    egClosePc' = egClosePc,
    egWaitPc' = egWaitPc,
    egWaitEpoch' = egWaitEpoch,
    keepIngressAndSpecTree,
  }

  action egProdCheckAndEnqueue(p: int): bool = all {
    egProdPc.get(p) == "entered",
    if (egClosed > 0) all {
      egDroppedLate' = egDroppedLate + 1,
      egActivePushes' = egActivePushes - 1,
      egProdPc' = egProdPc.set(p, "idle"),
      egQNormal' = egQNormal,
      egEnqNormal' = egEnqNormal,
      egGhostAfterDone' = egGhostAfterDone,
    } else all {
      egQNormal' = egQNormal + 1,
      egEnqNormal' = egEnqNormal + 1,
      egGhostAfterDone' = if (egEnqDone > 0) egGhostAfterDone + 1 else egGhostAfterDone,
      egProdPc' = egProdPc.set(p, "enqueued"),
      egDroppedLate' = egDroppedLate,
      egActivePushes' = egActivePushes,
    },
    egClosed' = egClosed,
    egQDone' = egQDone,
    egEnqDone' = egEnqDone,
    egDeqNormal' = egDeqNormal,
    egDeqDone' = egDeqDone,
    egWaiters' = egWaiters,
    egWakeEpoch' = egWakeEpoch,
    egNextEpoch' = egNextEpoch,
    egPostedEpochs' = egPostedEpochs,
    egClosePc' = egClosePc,
    egWaitPc' = egWaitPc,
    egWaitEpoch' = egWaitEpoch,
    keepIngressAndSpecTree,
  }

  action egProdNotifyAndExit(p: int): bool = all {
    egProdPc.get(p) == "enqueued",
    egActivePushes' = egActivePushes - 1,
    egProdPc' = egProdPc.set(p, "idle"),
    if (egWaiters > 0 and egWakeEpoch > 0) all {
      egPostedEpochs' = egPostedEpochs.union(Set(egWakeEpoch)),
      egWakeEpoch' = 0,
    } else all {
      egPostedEpochs' = egPostedEpochs,
      egWakeEpoch' = egWakeEpoch,
    },
    egClosed' = egClosed,
    egQNormal' = egQNormal,
    egQDone' = egQDone,
    egEnqNormal' = egEnqNormal,
    egEnqDone' = egEnqDone,
    egDeqNormal' = egDeqNormal,
    egDeqDone' = egDeqDone,
    egDroppedLate' = egDroppedLate,
    egGhostAfterDone' = egGhostAfterDone,
    egWaiters' = egWaiters,
    egNextEpoch' = egNextEpoch,
    egClosePc' = egClosePc,
    egWaitPc' = egWaitPc,
    egWaitEpoch' = egWaitEpoch,
    keepIngressAndSpecTree,
  }

  action egCloseClaim = all {
    egClosePc == "idle",
    egClosed == 0,
    egClosed' = 1,
    egClosePc' = "claimed",
    egActivePushes' = egActivePushes,
    egQNormal' = egQNormal,
    egQDone' = egQDone,
    egEnqNormal' = egEnqNormal,
    egEnqDone' = egEnqDone,
    egDeqNormal' = egDeqNormal,
    egDeqDone' = egDeqDone,
    egDroppedLate' = egDroppedLate,
    egGhostAfterDone' = egGhostAfterDone,
    egWaiters' = egWaiters,
    egWakeEpoch' = egWakeEpoch,
    egNextEpoch' = egNextEpoch,
    egPostedEpochs' = egPostedEpochs,
    egProdPc' = egProdPc,
    egWaitPc' = egWaitPc,
    egWaitEpoch' = egWaitEpoch,
    keepIngressAndSpecTree,
  }

  // Closer waits for activePushes == 0, enqueues terminal 'done, sets closed=2, broadcasts wake gate.
  action egClosePublishAndBroadcast = all {
    egClosePc == "claimed",
    egActivePushes == 0,
    egQDone' = egQDone + 1,
    egEnqDone' = egEnqDone + 1,
    egClosed' = 2,
    egClosePc' = "published",
    if (egWaiters > 0 and egWakeEpoch > 0) all {
      egPostedEpochs' = egPostedEpochs.union(Set(egWakeEpoch)),
      egWakeEpoch' = 0,
    } else all {
      egPostedEpochs' = egPostedEpochs,
      egWakeEpoch' = egWakeEpoch,
    },
    egActivePushes' = egActivePushes,
    egQNormal' = egQNormal,
    egEnqNormal' = egEnqNormal,
    egDeqNormal' = egDeqNormal,
    egDeqDone' = egDeqDone,
    egDroppedLate' = egDroppedLate,
    egGhostAfterDone' = egGhostAfterDone,
    egWaiters' = egWaiters,
    egNextEpoch' = egNextEpoch,
    egProdPc' = egProdPc,
    egWaitPc' = egWaitPc,
    egWaitEpoch' = egWaitEpoch,
    keepIngressAndSpecTree,
  }

  action egWaitFastDequeue(w: int): bool = all {
    egWaitPc.get(w) == "idle",
    (egQNormal > 0 or egQDone > 0),
    if (egQNormal > 0) all {
      egQNormal' = egQNormal - 1,
      egDeqNormal' = egDeqNormal + 1,
      egQDone' = egQDone,
      egDeqDone' = egDeqDone,
    } else all {
      egQNormal' = egQNormal,
      egDeqNormal' = egDeqNormal,
      egQDone' = egQDone - 1,
      egDeqDone' = egDeqDone + 1,
    },
    egClosed' = egClosed,
    egActivePushes' = egActivePushes,
    egEnqNormal' = egEnqNormal,
    egEnqDone' = egEnqDone,
    egDroppedLate' = egDroppedLate,
    egGhostAfterDone' = egGhostAfterDone,
    egWaiters' = egWaiters,
    egWakeEpoch' = egWakeEpoch,
    egNextEpoch' = egNextEpoch,
    egPostedEpochs' = egPostedEpochs,
    egProdPc' = egProdPc,
    egClosePc' = egClosePc,
    egWaitPc' = egWaitPc,
    egWaitEpoch' = egWaitEpoch,
    keepIngressAndSpecTree,
  }

  action egWaitEnterCount(w: int): bool = all {
    egWaitPc.get(w) == "idle",
    egQNormal == 0,
    egQDone == 0,
    egClosed < 2,
    egWaiters' = egWaiters + 1,
    egWaitPc' = egWaitPc.set(w, "counted"),
    egClosed' = egClosed,
    egActivePushes' = egActivePushes,
    egQNormal' = egQNormal,
    egQDone' = egQDone,
    egEnqNormal' = egEnqNormal,
    egEnqDone' = egEnqDone,
    egDeqNormal' = egDeqNormal,
    egDeqDone' = egDeqDone,
    egDroppedLate' = egDroppedLate,
    egGhostAfterDone' = egGhostAfterDone,
    egWakeEpoch' = egWakeEpoch,
    egNextEpoch' = egNextEpoch,
    egPostedEpochs' = egPostedEpochs,
    egProdPc' = egProdPc,
    egClosePc' = egClosePc,
    egWaitEpoch' = egWaitEpoch,
    keepIngressAndSpecTree,
  }

  action egWaitArmOrJoinEpoch(w: int): bool = all {
    egWaitPc.get(w) == "counted",
    if (egWakeEpoch == 0) all {
      egNextEpoch' = egNextEpoch + 1,
      egWakeEpoch' = egNextEpoch + 1,
      egWaitEpoch' = egWaitEpoch.set(w, egNextEpoch + 1),
    } else all {
      egNextEpoch' = egNextEpoch,
      egWakeEpoch' = egWakeEpoch,
      egWaitEpoch' = egWaitEpoch.set(w, egWakeEpoch),
    },
    egWaitPc' = egWaitPc.set(w, "armed"),
    egClosed' = egClosed,
    egActivePushes' = egActivePushes,
    egQNormal' = egQNormal,
    egQDone' = egQDone,
    egEnqNormal' = egEnqNormal,
    egEnqDone' = egEnqDone,
    egDeqNormal' = egDeqNormal,
    egDeqDone' = egDeqDone,
    egDroppedLate' = egDroppedLate,
    egGhostAfterDone' = egGhostAfterDone,
    egWaiters' = egWaiters,
    egPostedEpochs' = egPostedEpochs,
    egProdPc' = egProdPc,
    egClosePc' = egClosePc,
    keepIngressAndSpecTree,
  }

  action egWaitRecheckOrPark(w: int): bool = all {
    egWaitPc.get(w) == "armed",
    if (egQNormal > 0) all {
      egQNormal' = egQNormal - 1,
      egDeqNormal' = egDeqNormal + 1,
      egQDone' = egQDone,
      egDeqDone' = egDeqDone,
      egWaiters' = egWaiters - 1,
      egWaitPc' = egWaitPc.set(w, "idle"),
      egWaitEpoch' = egWaitEpoch.set(w, 0),
    } else if (egQDone > 0) all {
      egQNormal' = egQNormal,
      egDeqNormal' = egDeqNormal,
      egQDone' = egQDone - 1,
      egDeqDone' = egDeqDone + 1,
      egWaiters' = egWaiters - 1,
      egWaitPc' = egWaitPc.set(w, "idle"),
      egWaitEpoch' = egWaitEpoch.set(w, 0),
    } else if (egClosed == 2) all {
      egQNormal' = egQNormal,
      egDeqNormal' = egDeqNormal,
      egQDone' = egQDone,
      egDeqDone' = egDeqDone,
      egWaiters' = egWaiters - 1,
      egWaitPc' = egWaitPc.set(w, "idle"),
      egWaitEpoch' = egWaitEpoch.set(w, 0),
    } else all {
      egQNormal' = egQNormal,
      egDeqNormal' = egDeqNormal,
      egQDone' = egQDone,
      egDeqDone' = egDeqDone,
      egWaiters' = egWaiters,
      egWaitPc' = egWaitPc.set(w, "parked"),
      egWaitEpoch' = egWaitEpoch,
    },
    egClosed' = egClosed,
    egActivePushes' = egActivePushes,
    egEnqNormal' = egEnqNormal,
    egEnqDone' = egEnqDone,
    egDroppedLate' = egDroppedLate,
    egGhostAfterDone' = egGhostAfterDone,
    egWakeEpoch' = egWakeEpoch,
    egNextEpoch' = egNextEpoch,
    egPostedEpochs' = egPostedEpochs,
    egProdPc' = egProdPc,
    egClosePc' = egClosePc,
    keepIngressAndSpecTree,
  }

  action egWaitWakeOrTimeout(w: int): bool = all {
    egWaitPc.get(w) == "parked",
    // Either our armed epoch was broadcast-posted OR timeout expired.
    egWaiters' = egWaiters - 1,
    egWaitPc' = egWaitPc.set(w, "idle"),
    egWaitEpoch' = egWaitEpoch.set(w, 0),
    egClosed' = egClosed,
    egActivePushes' = egActivePushes,
    egQNormal' = egQNormal,
    egQDone' = egQDone,
    egEnqNormal' = egEnqNormal,
    egEnqDone' = egEnqDone,
    egDeqNormal' = egDeqNormal,
    egDeqDone' = egDeqDone,
    egDroppedLate' = egDroppedLate,
    egGhostAfterDone' = egGhostAfterDone,
    egWakeEpoch' = egWakeEpoch,
    egNextEpoch' = egNextEpoch,
    egPostedEpochs' = egPostedEpochs,
    egProdPc' = egProdPc,
    egClosePc' = egClosePc,
    keepIngressAndSpecTree,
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
    keepEgressAndSpecTree,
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
    keepEgressAndSpecTree,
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
    keepEgressAndSpecTree,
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
    keepEgressAndSpecTree,
  }

  action ingSchedStepArm = all {
    ingSchedPc == "cleared",
    if (ingWakeSlot == 0) all {
      ingNextGen' = ingNextGen + 1,
      ingWakeSlot' = ingNextGen + 1,
      ingSchedGen' = ingNextGen + 1,
      ingSchedPc' = "armed",
    } else all {
      // Concurrent signaler latched WAKE_PENDING before our CAS: clear and re-drain!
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
    keepEgressAndSpecTree,
  }

  action ingSchedRecheckOrPark = all {
    ingSchedPc == "armed",
    if (ingDrained < ingSubmitted or ingShutdown) all {
      // Predicate became true before parking: cancel armed slot if still ours.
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
    keepEgressAndSpecTree,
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
    keepEgressAndSpecTree,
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
    keepEgressAndSpecTree,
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
      keepEgressAndIngress,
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
      keepEgressAndIngress,
    }
  }

  // Adversarial duplicate DirectReplyPeer callback storm targeting an already-replied branch.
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
    keepEgressAndIngress,
  }

  action step = any {
    nondet p = EG_PRODS.oneOf()
    any {
      egProdEnter(p),
      egProdCheckAndEnqueue(p),
      egProdNotifyAndExit(p),
    },
    egCloseClaim,
    egClosePublishAndBroadcast,
    nondet w = EG_WAITERS.oneOf()
    any {
      egWaitFastDequeue(w),
      egWaitEnterCount(w),
      egWaitArmOrJoinEpoch(w),
      egWaitRecheckOrPark(w),
      egWaitWakeOrTimeout(w),
    },
    nondet k = ING_SIGNALERS.oneOf()
    any {
      ingSigPublish(k),
      ingSigNotify(k),
    },
    ingTriggerShutdown,
    ingSchedStepClearWake,
    ingSchedStepArm,
    ingSchedRecheckOrPark,
    ingSchedWakeAndCleanup,
    ingSchedDrainAll,
    nondet b = ST_BRANCHES.oneOf()
    any {
      stWorkerReserve(b),
      stWorkerCommitAndDirectReply(b),
      stDuplicateReplyAdversary(b),
    },
  }

  // =========================================================================
  // Bounded Fine-Grained Multi-Actor Concurrent Interleaving Invariants
  // =========================================================================

  // A1: Dekker 2-phase close guarantees ZERO ghost normal items enqueued after terminal 'done.
  val invEgressZeroGhostAfterDone: bool =
    egGhostAfterDone == 0 and egEnqDone <= 1

  // A2: Multi-waiter broadcast no-lost-wake: if any waiter is parked on epoch e and
  //     (queue is non-empty or stream closed=2) with no producer/closer still in-flight
  //     before its notify step, then epoch e MUST ALREADY be in egPostedEpochs!
  val invEgressNoLostWakeMultiWaiter: bool =
    EG_WAITERS.forall(w =>
      (egWaitPc.get(w) == "parked"
        and (egQNormal > 0 or egQDone > 0 or egClosed == 2)
        and EG_PRODS.forall(p => egProdPc.get(p) != "enqueued")
        and egClosePc != "claimed")
      implies egPostedEpochs.contains(egWaitEpoch.get(w)))

  // A3: Waiter counter exact match with non-idle waiter actors.
  val invEgressWaiterCountExact: bool =
    egWaiters == EG_WAITERS.filter(w => egWaitPc.get(w) != "idle").size()

  // A4: Exact egress item conservation.
  val invEgressConservation: bool =
    egQNormal + egDeqNormal == egEnqNormal and
    egQDone + egDeqDone == egEnqDone

  // B1: Lock-free 3-state scheduler ingress no-lost-wake: if scheduler is parked
  //     on gen g and (work pending or shutdown) with all signalers finished notify,
  //     then g MUST ALREADY be in ingPostedGens!
  val invIngressNoLostWakeThreeState: bool =
    (ingSchedPc == "parked"
      and (ingDrained < ingSubmitted or ingShutdown)
      and ING_SIGNALERS.forall(k => ingSigPc.get(k) != "published"))
    implies ingPostedGens.contains(ingSchedGen)

  // B2: Zero mutex held during scheduler sleep/wake handoff + work conservation.
  val invIngressNoMutexAndConserved: bool =
    not(ingSchedLockHeld) and ingDrained <= ingSubmitted

  // C1: Exact-once DirectReplyPeer gather completion post despite duplicate storms.
  val invSpecTreeExactOnceGatherPost: bool =
    stRemaining == ST_BRANCHES.size() - stSettled.size() and
    ((stRemaining > 0) implies stDonePosts == 0) and
    ((stRemaining == 0) implies stDonePosts == 1)

  // C2: Parent-index topological causality for all committed speculative tree nodes.
  val invSpecTreeTopologicalCausality: bool =
    stParents.keys().forall(idx =>
      idx == 0 or (0 <= stParents.get(idx) and stParents.get(idx) < idx))

  val invAll: bool = and {
    invEgressZeroGhostAfterDone,
    invEgressNoLostWakeMultiWaiter,
    invEgressWaiterCountExact,
    invEgressConservation,
    invIngressNoLostWakeThreeState,
    invIngressNoMutexAndConserved,
    invSpecTreeExactOnceGatherPost,
    invSpecTreeTopologicalCausality,
  }

  // =========================================================================
  // Deterministic Adversarial Multi-Actor Interleaving Tests
  // =========================================================================

  // Test 1: Multi-waiter broadcast race — 2 waiters share one armed Completion epoch,
  //         producer enqueues and broadcasts -> BOTH waiters see their shared epoch posted!
  run testMultiWaiterSharedEpochBroadcast = {
    init
      .then(egWaitEnterCount(0))
      .then(egWaitArmOrJoinEpoch(0))
      .then(egWaitRecheckOrPark(0))
      .then(egWaitEnterCount(1))
      .then(egWaitArmOrJoinEpoch(1))
      .then(egWaitRecheckOrPark(1))
      .then(egProdEnter(0))
      .then(egProdCheckAndEnqueue(0))
      .then(egProdNotifyAndExit(0))
      .expect(egWaitEpoch.get(0) == egWaitEpoch.get(1)
              and egPostedEpochs.contains(egWaitEpoch.get(0))
              and egPostedEpochs.contains(egWaitEpoch.get(1))
              and invAll)
      .then(egWaitWakeOrTimeout(0))
      .then(egWaitWakeOrTimeout(1))
      .then(egWaitFastDequeue(0))
      .expect(egWaiters == 0 and egDeqNormal == 1 and invAll)
  }

  // Test 2: Dekker 2-phase close race — producer enters BEFORE close CAS, closer claims
  //         close=1, producer finishes enqueue BEFORE closer publishes 'done + closed=2,
  //         late producer is rejected -> ZERO ghost items after 'done!
  run testDekkerCloseZeroGhostInterleaving = {
    init
      .then(egProdEnter(0))
      .then(egProdCheckAndEnqueue(0))
      .then(egCloseClaim)
      .then(egProdEnter(1))
      .then(egProdCheckAndEnqueue(1)) // sees egClosed == 1 -> rejected late!
      .then(egProdNotifyAndExit(0))   // pre-close producer exits activePushes -> 0
      .then(egClosePublishAndBroadcast)
      .expect(egClosed == 2 and egEnqNormal == 1 and egEnqDone == 1
              and egDroppedLate == 1 and egGhostAfterDone == 0 and invAll)
  }

  // Test 3: 3-state scheduler ingress race — scheduler clears IDLE, signaler latches
  //         WAKE_PENDING right before scheduler CAS(#f -> comp) -> CAS fails,
  //         scheduler immediately returns to "run" and drains without losing wake!
  run testIngressThreeStateConcurrentWakeNoLoss = {
    init
      .then(ingSchedStepClearWake)
      .then(ingSigPublish(0))
      .then(ingSigNotify(0))
      .then(ingSchedStepArm) // observes WAKE_PENDING, resets to "run" without parking!
      .expect(ingSchedPc == "run" and ingWakeSlot == 0 and ingSubmitted == 1 and invAll)
      .then(ingSchedDrainAll)
      .then(ingSchedStepClearWake)
      .then(ingSchedStepArm)
      .then(ingSchedRecheckOrPark) // now genuinely parks on gen 1
      .then(ingSigPublish(1))
      .then(ingSigNotify(1))       // posts gen 1!
      .expect(ingPostedGens.contains(ingSchedGen) and invAll)
      .then(ingSchedWakeAndCleanup)
      .then(ingSchedDrainAll)
      .expect(ingDrained == 2 and not(ingSchedLockHeld) and invAll)
  }

  // Test 4: DirectReplyPeer speculative tree gather under duplicate-reply storm ->
  //         exact-once completion post (stDonePosts == 1) & valid topological causality.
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
