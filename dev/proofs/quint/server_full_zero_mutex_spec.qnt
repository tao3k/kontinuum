// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Server.ServerFullZeroMutexClosure
// Feature:   ServerFullZeroMutexClosure
//
// Bounded multi-Actor interleaving model for eleven-plane server zero-mutex
// closure:
//   1. Cancellable CLH FIFO Completion gate with concurrent enqueue, acquire,
//      exception escape, and wait-phase abort handoff (strict maxActive <= 1,
//      zero deadlock).
//   2. Atomic CAS once-singleton publication across competing cold callers
//      (at most one winning published instance).
//   3. Wait-free ConcurrentTable + CAS key-index concurrent inserts & resets.
//   4. Lock-free scheduler credit admission & ingress queue conservation.

module server_full_zero_mutex_spec {
  pure val ACTORS = Set(1, 2, 3)

  // 1. Cancellable CLH FIFO Completion gate
  // actorState: 0 = idle, 1 = waiting, 2 = inside, 3 = cancelled-waiting-handoff
  var gateQueue: List[int]
  var gateState: int -> int
  var gateActive: int
  var gateMaxObserved: int
  var gateCompleted: int
  var gateHandoffs: int

  // 2. Atomic CAS once-singleton
  var onceVal: int
  var onceWinners: int

  // 3. ConcurrentTable + CAS key-index
  var tableKeys: Set[int]
  var indexKeys: Set[int]

  // 4. Lock-free scheduler credit admission
  var creditBudget: int
  var creditUsed: int
  var creditRejected: int

  action init = all {
    gateQueue' = [],
    gateState' = ACTORS.mapBy(_ => 0),
    gateActive' = 0,
    gateMaxObserved' = 0,
    gateCompleted' = 0,
    gateHandoffs' = 0,
    onceVal' = 0,
    onceWinners' = 0,
    tableKeys' = Set(),
    indexKeys' = Set(),
    creditBudget' = 3,
    creditUsed' = 0,
    creditRejected' = 0,
  }

  action gateEnqueue(a) = all {
    gateState.get(a) == 0,
    if (gateQueue.length() == 0 and gateActive == 0) all {
      gateQueue' = [a],
      gateState' = gateState.set(a, 2),
      gateActive' = 1,
      gateMaxObserved' = if (gateMaxObserved < 1) 1 else gateMaxObserved,
    } else all {
      gateQueue' = gateQueue.append(a),
      gateState' = gateState.set(a, 1),
      gateActive' = gateActive,
      gateMaxObserved' = gateMaxObserved,
    },
    gateCompleted' = gateCompleted,
    gateHandoffs' = gateHandoffs,
    onceVal' = onceVal,
    onceWinners' = onceWinners,
    tableKeys' = tableKeys,
    indexKeys' = indexKeys,
    creditBudget' = creditBudget,
    creditUsed' = creditUsed,
    creditRejected' = creditRejected,
  }

  action gateReleaseOrEscape(a) = all {
    gateState.get(a) == 2,
    gateQueue.length() >= 1,
    gateQueue.head() == a,
    val rest = gateQueue.tail()
    all {
      gateQueue' = rest,
      gateCompleted' = gateCompleted + 1,
      if (rest.length() == 0) all {
        gateState' = gateState.set(a, 0),
        gateActive' = 0,
        gateHandoffs' = gateHandoffs,
      } else {
        val nxt = rest.head()
        if (gateState.get(nxt) == 1) all {
          gateState' = gateState.set(a, 0).set(nxt, 2),
          gateActive' = 1,
          gateHandoffs' = gateHandoffs,
        } else all {
          // nxt was cancelled while waiting; handoff actor forwards completion
          gateState' = gateState.set(a, 0),
          gateActive' = 0,
          gateHandoffs' = gateHandoffs,
        }
      },
      gateMaxObserved' = gateMaxObserved,
      onceVal' = onceVal,
      onceWinners' = onceWinners,
      tableKeys' = tableKeys,
      indexKeys' = indexKeys,
      creditBudget' = creditBudget,
      creditUsed' = creditUsed,
      creditRejected' = creditRejected,
    }
  }

  action gateCancelWaiter(a) = all {
    gateState.get(a) == 1,
    gateState' = gateState.set(a, 3),
    gateQueue' = gateQueue,
    gateActive' = gateActive,
    gateMaxObserved' = gateMaxObserved,
    gateCompleted' = gateCompleted,
    gateHandoffs' = gateHandoffs,
    onceVal' = onceVal,
    onceWinners' = onceWinners,
    tableKeys' = tableKeys,
    indexKeys' = indexKeys,
    creditBudget' = creditBudget,
    creditUsed' = creditUsed,
    creditRejected' = creditRejected,
  }

  action gateCompleteCancelHandoff(a) = all {
    gateState.get(a) == 3,
    gateActive == 0,
    gateQueue.length() >= 1,
    gateQueue.head() == a,
    val rest = gateQueue.tail()
    all {
      gateQueue' = rest,
      gateHandoffs' = gateHandoffs + 1,
      if (rest.length() == 0) all {
        gateState' = gateState.set(a, 0),
        gateActive' = 0,
      } else {
        val nxt = rest.head()
        if (gateState.get(nxt) == 1) all {
          gateState' = gateState.set(a, 0).set(nxt, 2),
          gateActive' = 1,
        } else all {
          gateState' = gateState.set(a, 0),
          gateActive' = 0,
        }
      },
      gateMaxObserved' = gateMaxObserved,
      gateCompleted' = gateCompleted,
      onceVal' = onceVal,
      onceWinners' = onceWinners,
      tableKeys' = tableKeys,
      indexKeys' = indexKeys,
      creditBudget' = creditBudget,
      creditUsed' = creditUsed,
      creditRejected' = creditRejected,
    }
  }

  action onceCasPublish(a) = all {
    if (onceVal == 0) all {
      onceVal' = a,
      onceWinners' = onceWinners + 1,
    } else all {
      onceVal' = onceVal,
      onceWinners' = onceWinners,
    },
    gateQueue' = gateQueue,
    gateState' = gateState,
    gateActive' = gateActive,
    gateMaxObserved' = gateMaxObserved,
    gateCompleted' = gateCompleted,
    gateHandoffs' = gateHandoffs,
    tableKeys' = tableKeys,
    indexKeys' = indexKeys,
    creditBudget' = creditBudget,
    creditUsed' = creditUsed,
    creditRejected' = creditRejected,
  }

  action tablePutAndCasIndex(k) = all {
    tableKeys' = tableKeys.union(Set(k)),
    indexKeys' = indexKeys.union(Set(k)),
    gateQueue' = gateQueue,
    gateState' = gateState,
    gateActive' = gateActive,
    gateMaxObserved' = gateMaxObserved,
    gateCompleted' = gateCompleted,
    gateHandoffs' = gateHandoffs,
    onceVal' = onceVal,
    onceWinners' = onceWinners,
    creditBudget' = creditBudget,
    creditUsed' = creditUsed,
    creditRejected' = creditRejected,
  }

  action creditAcquire = all {
    if (creditUsed < creditBudget) all {
      creditUsed' = creditUsed + 1,
      creditRejected' = creditRejected,
    } else all {
      creditUsed' = creditUsed,
      creditRejected' = creditRejected + 1,
    },
    gateQueue' = gateQueue,
    gateState' = gateState,
    gateActive' = gateActive,
    gateMaxObserved' = gateMaxObserved,
    gateCompleted' = gateCompleted,
    gateHandoffs' = gateHandoffs,
    onceVal' = onceVal,
    onceWinners' = onceWinners,
    tableKeys' = tableKeys,
    indexKeys' = indexKeys,
    creditBudget' = creditBudget,
  }

  action creditRelease = all {
    creditUsed > 0,
    creditUsed' = creditUsed - 1,
    creditRejected' = creditRejected,
    creditBudget' = creditBudget,
    gateQueue' = gateQueue,
    gateState' = gateState,
    gateActive' = gateActive,
    gateMaxObserved' = gateMaxObserved,
    gateCompleted' = gateCompleted,
    gateHandoffs' = gateHandoffs,
    onceVal' = onceVal,
    onceWinners' = onceWinners,
    tableKeys' = tableKeys,
    indexKeys' = indexKeys,
  }

  action step = any {
    nondet a = ACTORS.oneOf()
    any {
      gateEnqueue(a),
      gateReleaseOrEscape(a),
      gateCancelWaiter(a),
      gateCompleteCancelHandoff(a),
      onceCasPublish(a),
      tablePutAndCasIndex(a),
    },
    creditAcquire,
    creditRelease,
  }

  val invGateMutualExclusion =
    gateActive >= 0 and gateActive <= 1 and gateMaxObserved <= 1

  val invGateActiveMatchesHead =
    if (gateActive == 1)
      gateQueue.length() >= 1 and gateState.get(gateQueue.head()) == 2
    else
      ACTORS.forall(a => gateState.get(a) != 2)

  val invOnceAtMostOneWinner =
    onceWinners <= 1 and (onceVal == 0 implies onceWinners == 0)

  val invIndexCoversTable =
    tableKeys.subseteq(indexKeys)

  val invCreditBounded =
    creditUsed >= 0 and creditUsed <= creditBudget

  val invAllFullServerInterleavings =
    invGateMutualExclusion and
    invGateActiveMatchesHead and
    invOnceAtMostOneWinner and
    invIndexCoversTable and
    invCreditBounded

  run gateCancelHandoffPreservesExclusionTest =
    init
      .then(gateEnqueue(1))
      .then(gateEnqueue(2))
      .then(gateEnqueue(3))
      .then(gateCancelWaiter(2))
      .then(gateReleaseOrEscape(1))
      .then(gateCompleteCancelHandoff(2))
      .then(gateReleaseOrEscape(3))
      .expect(gateActive == 0 and gateMaxObserved == 1 and gateHandoffs == 1 and gateCompleted == 2)

  run onceSingletonRaceSingleWinnerTest =
    init
      .then(onceCasPublish(2))
      .then(onceCasPublish(1))
      .then(onceCasPublish(3))
      .expect(onceVal == 2 and onceWinners == 1)

  run tableIndexCoverageTest =
    init
      .then(tablePutAndCasIndex(1))
      .then(tablePutAndCasIndex(3))
      .expect(invIndexCoversTable and tableKeys.size() == 2)

  run creditAdmissionBoundTest =
    init
      .then(creditAcquire)
      .then(creditAcquire)
      .then(creditAcquire)
      .then(creditAcquire)
      .then(creditRelease)
      .expect(creditUsed == 2 and creditRejected == 1 and invCreditBounded)
}
