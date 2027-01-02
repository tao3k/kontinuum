// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Server.ServingPlane.Egress
// Feature:   ActorServingPlaneProtocol
//
// Bounded Fine-Grained Multi-Actor Concurrent Interleaving Specification for
// lock-free multi-waiter broadcast egress Completion gate + Dekker 2-phase close
// (`server/scheduler-plane/serve-egress-mailbox.ss`).
//
// Unbounded universal invariants live in:
//   `dev/proofs/lean/ActorServingPlane/ProtocolC3AndEgressCompletionSafety.lean`.

module egress_multi_waiter_spec {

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
  }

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
  }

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
  }

  action egWaitWakeOrTimeout(w: int): bool = all {
    egWaitPc.get(w) == "parked",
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
  }

  action step = any {
    nondet p = EG_PRODS.oneOf()
    any { egProdEnter(p), egProdCheckAndEnqueue(p), egProdNotifyAndExit(p) },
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
  }

  val invEgressZeroGhostAfterDone: bool =
    egGhostAfterDone == 0 and egEnqDone <= 1

  val invEgressNoLostWakeMultiWaiter: bool =
    EG_WAITERS.forall(w =>
      (egWaitPc.get(w) == "parked"
        and (egQNormal > 0 or egQDone > 0 or egClosed == 2)
        and EG_PRODS.forall(p => egProdPc.get(p) != "enqueued")
        and egClosePc != "claimed")
      implies egPostedEpochs.contains(egWaitEpoch.get(w)))

  val invEgressWaiterCountExact: bool =
    egWaiters == EG_WAITERS.filter(w => egWaitPc.get(w) != "idle").size()

  val invEgressConservation: bool =
    egQNormal + egDeqNormal == egEnqNormal and
    egQDone + egDeqDone == egEnqDone

  val invAll: bool = and {
    invEgressZeroGhostAfterDone,
    invEgressNoLostWakeMultiWaiter,
    invEgressWaiterCountExact,
    invEgressConservation,
  }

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

  run testDekkerCloseZeroGhostInterleaving = {
    init
      .then(egProdEnter(0))
      .then(egProdCheckAndEnqueue(0))
      .then(egCloseClaim)
      .then(egProdEnter(1))
      .then(egProdCheckAndEnqueue(1))
      .then(egProdNotifyAndExit(0))
      .then(egClosePublishAndBroadcast)
      .expect(egClosed == 2 and egEnqNormal == 1 and egEnqDone == 1
              and egDroppedLate == 1 and egGhostAfterDone == 0 and invAll)
  }
}
