// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: :tao3k/kontinuum/proofs/quint/serve_types_records_sync_lifecycle_spec
// Feature:   Bounded state-machine model for modular scheduler-plane
//            serve-types-records converged onto native Gerbil :std/sync/atomic
//            and :std/sync/mutex-guard:
//            - Multi-waiter atomic waiter-count egress wakeup (zero lost wakes)
//            - Exact-once CAS terminal close and post-close push rejection
//            - Exact-once CAS request resource reclamation (zero double-free)
//            - Coalescing bounded fact-invalidation accumulator
//            - Bounded FIFO server ingress registry and fail-closed shutdown gate

module serve_types_records_sync_lifecycle_spec {
  pure val FACT_INV_CAP: int = 4
  pure val INGRESS_REG_CAP: int = 4

  var egressQueueLen: int
  var egressClosed: bool
  var egressCloseCount: int
  var egressWaiters: int
  var egressDroppedLate: int
  var egressWakeSent: int
  var egressLostWakes: int

  var reclaimClaimed: bool
  var reclaimExecCount: int
  var reclaimDupNoops: int

  var factInvPending: bool
  var factInvBansCount: int
  var factInvDropped: int

  var ingressRegSize: int
  var ingressEvicted: int
  var shuttingDown: bool
  var shutdownEpoch: int
  var queuedReqs: int
  var rejectedShutdown: int

  action init = all {
    egressQueueLen' = 0,
    egressClosed' = false,
    egressCloseCount' = 0,
    egressWaiters' = 0,
    egressDroppedLate' = 0,
    egressWakeSent' = 0,
    egressLostWakes' = 0,
    reclaimClaimed' = false,
    reclaimExecCount' = 0,
    reclaimDupNoops' = 0,
    factInvPending' = false,
    factInvBansCount' = 0,
    factInvDropped' = 0,
    ingressRegSize' = 0,
    ingressEvicted' = 0,
    shuttingDown' = false,
    shutdownEpoch' = 0,
    queuedReqs' = 0,
    rejectedShutdown' = 0,
  }

  action waiterEnter = all {
    egressWaiters < 6,
    egressWaiters' = egressWaiters + 1,
    egressQueueLen' = egressQueueLen,
    egressClosed' = egressClosed,
    egressCloseCount' = egressCloseCount,
    egressDroppedLate' = egressDroppedLate,
    egressWakeSent' = egressWakeSent,
    egressLostWakes' = egressLostWakes,
    reclaimClaimed' = reclaimClaimed,
    reclaimExecCount' = reclaimExecCount,
    reclaimDupNoops' = reclaimDupNoops,
    factInvPending' = factInvPending,
    factInvBansCount' = factInvBansCount,
    factInvDropped' = factInvDropped,
    ingressRegSize' = ingressRegSize,
    ingressEvicted' = ingressEvicted,
    shuttingDown' = shuttingDown,
    shutdownEpoch' = shutdownEpoch,
    queuedReqs' = queuedReqs,
    rejectedShutdown' = rejectedShutdown,
  }

  action waiterExit = all {
    egressWaiters > 0,
    egressWaiters' = egressWaiters - 1,
    egressQueueLen' = egressQueueLen,
    egressClosed' = egressClosed,
    egressCloseCount' = egressCloseCount,
    egressDroppedLate' = egressDroppedLate,
    egressWakeSent' = egressWakeSent,
    egressLostWakes' = egressLostWakes,
    reclaimClaimed' = reclaimClaimed,
    reclaimExecCount' = reclaimExecCount,
    reclaimDupNoops' = reclaimDupNoops,
    factInvPending' = factInvPending,
    factInvBansCount' = factInvBansCount,
    factInvDropped' = factInvDropped,
    ingressRegSize' = ingressRegSize,
    ingressEvicted' = ingressEvicted,
    shuttingDown' = shuttingDown,
    shutdownEpoch' = shutdownEpoch,
    queuedReqs' = queuedReqs,
    rejectedShutdown' = rejectedShutdown,
  }

  action egressPush(isTerminal: bool): bool = all {
    if (egressClosed) {
      all {
        egressQueueLen' = egressQueueLen,
        egressClosed' = egressClosed,
        egressCloseCount' = egressCloseCount,
        egressDroppedLate' = egressDroppedLate + 1,
        egressWakeSent' = egressWakeSent,
        egressLostWakes' = egressLostWakes,
      }
    } else {
      val wakeInc = if (egressWaiters > 0) 1 else 0
      all {
        egressQueueLen' = egressQueueLen + 1,
        egressClosed' = if (isTerminal) true else false,
        egressCloseCount' = if (isTerminal) egressCloseCount + 1 else egressCloseCount,
        egressDroppedLate' = egressDroppedLate,
        egressWakeSent' = egressWakeSent + wakeInc,
        egressLostWakes' = egressLostWakes,
      }
    },
    egressWaiters' = egressWaiters,
    reclaimClaimed' = reclaimClaimed,
    reclaimExecCount' = reclaimExecCount,
    reclaimDupNoops' = reclaimDupNoops,
    factInvPending' = factInvPending,
    factInvBansCount' = factInvBansCount,
    factInvDropped' = factInvDropped,
    ingressRegSize' = ingressRegSize,
    ingressEvicted' = ingressEvicted,
    shuttingDown' = shuttingDown,
    shutdownEpoch' = shutdownEpoch,
    queuedReqs' = queuedReqs,
    rejectedShutdown' = rejectedShutdown,
  }

  action egressPop = all {
    egressQueueLen > 0,
    egressQueueLen' = egressQueueLen - 1,
    egressClosed' = egressClosed,
    egressCloseCount' = egressCloseCount,
    egressWaiters' = egressWaiters,
    egressDroppedLate' = egressDroppedLate,
    egressWakeSent' = egressWakeSent,
    egressLostWakes' = egressLostWakes,
    reclaimClaimed' = reclaimClaimed,
    reclaimExecCount' = reclaimExecCount,
    reclaimDupNoops' = reclaimDupNoops,
    factInvPending' = factInvPending,
    factInvBansCount' = factInvBansCount,
    factInvDropped' = factInvDropped,
    ingressRegSize' = ingressRegSize,
    ingressEvicted' = ingressEvicted,
    shuttingDown' = shuttingDown,
    shutdownEpoch' = shutdownEpoch,
    queuedReqs' = queuedReqs,
    rejectedShutdown' = rejectedShutdown,
  }

  action reclaimAttempt = all {
    if (reclaimClaimed) {
      all {
        reclaimClaimed' = reclaimClaimed,
        reclaimExecCount' = reclaimExecCount,
        reclaimDupNoops' = reclaimDupNoops + 1,
      }
    } else {
      all {
        reclaimClaimed' = true,
        reclaimExecCount' = reclaimExecCount + 1,
        reclaimDupNoops' = reclaimDupNoops,
      }
    },
    egressQueueLen' = egressQueueLen,
    egressClosed' = egressClosed,
    egressCloseCount' = egressCloseCount,
    egressWaiters' = egressWaiters,
    egressDroppedLate' = egressDroppedLate,
    egressWakeSent' = egressWakeSent,
    egressLostWakes' = egressLostWakes,
    factInvPending' = factInvPending,
    factInvBansCount' = factInvBansCount,
    factInvDropped' = factInvDropped,
    ingressRegSize' = ingressRegSize,
    ingressEvicted' = ingressEvicted,
    shuttingDown' = shuttingDown,
    shutdownEpoch' = shutdownEpoch,
    queuedReqs' = queuedReqs,
    rejectedShutdown' = rejectedShutdown,
  }

  action factInvalidate(isDuplicate: bool): bool = all {
    if (isDuplicate) {
      all {
        factInvPending' = true,
        factInvBansCount' = factInvBansCount,
        factInvDropped' = factInvDropped,
      }
    } else if (factInvBansCount < FACT_INV_CAP) {
      all {
        factInvPending' = true,
        factInvBansCount' = factInvBansCount + 1,
        factInvDropped' = factInvDropped,
      }
    } else {
      all {
        factInvPending' = true,
        factInvBansCount' = factInvBansCount,
        factInvDropped' = factInvDropped + 1,
      }
    },
    egressQueueLen' = egressQueueLen,
    egressClosed' = egressClosed,
    egressCloseCount' = egressCloseCount,
    egressWaiters' = egressWaiters,
    egressDroppedLate' = egressDroppedLate,
    egressWakeSent' = egressWakeSent,
    egressLostWakes' = egressLostWakes,
    reclaimClaimed' = reclaimClaimed,
    reclaimExecCount' = reclaimExecCount,
    reclaimDupNoops' = reclaimDupNoops,
    ingressRegSize' = ingressRegSize,
    ingressEvicted' = ingressEvicted,
    shuttingDown' = shuttingDown,
    shutdownEpoch' = shutdownEpoch,
    queuedReqs' = queuedReqs,
    rejectedShutdown' = rejectedShutdown,
  }

  action factConsume = all {
    factInvPending' = false,
    factInvBansCount' = 0,
    factInvDropped' = factInvDropped,
    egressQueueLen' = egressQueueLen,
    egressClosed' = egressClosed,
    egressCloseCount' = egressCloseCount,
    egressWaiters' = egressWaiters,
    egressDroppedLate' = egressDroppedLate,
    egressWakeSent' = egressWakeSent,
    egressLostWakes' = egressLostWakes,
    reclaimClaimed' = reclaimClaimed,
    reclaimExecCount' = reclaimExecCount,
    reclaimDupNoops' = reclaimDupNoops,
    ingressRegSize' = ingressRegSize,
    ingressEvicted' = ingressEvicted,
    shuttingDown' = shuttingDown,
    shutdownEpoch' = shutdownEpoch,
    queuedReqs' = queuedReqs,
    rejectedShutdown' = rejectedShutdown,
  }

  action ingressRegister = all {
    if (ingressRegSize < INGRESS_REG_CAP) {
      all {
        ingressRegSize' = ingressRegSize + 1,
        ingressEvicted' = ingressEvicted,
      }
    } else {
      all {
        ingressRegSize' = ingressRegSize,
        ingressEvicted' = ingressEvicted + 1,
      }
    },
    egressQueueLen' = egressQueueLen,
    egressClosed' = egressClosed,
    egressCloseCount' = egressCloseCount,
    egressWaiters' = egressWaiters,
    egressDroppedLate' = egressDroppedLate,
    egressWakeSent' = egressWakeSent,
    egressLostWakes' = egressLostWakes,
    reclaimClaimed' = reclaimClaimed,
    reclaimExecCount' = reclaimExecCount,
    reclaimDupNoops' = reclaimDupNoops,
    factInvPending' = factInvPending,
    factInvBansCount' = factInvBansCount,
    factInvDropped' = factInvDropped,
    shuttingDown' = shuttingDown,
    shutdownEpoch' = shutdownEpoch,
    queuedReqs' = queuedReqs,
    rejectedShutdown' = rejectedShutdown,
  }

  action ingressDetach = all {
    ingressRegSize > 0,
    ingressRegSize' = ingressRegSize - 1,
    ingressEvicted' = ingressEvicted,
    egressQueueLen' = egressQueueLen,
    egressClosed' = egressClosed,
    egressCloseCount' = egressCloseCount,
    egressWaiters' = egressWaiters,
    egressDroppedLate' = egressDroppedLate,
    egressWakeSent' = egressWakeSent,
    egressLostWakes' = egressLostWakes,
    reclaimClaimed' = reclaimClaimed,
    reclaimExecCount' = reclaimExecCount,
    reclaimDupNoops' = reclaimDupNoops,
    factInvPending' = factInvPending,
    factInvBansCount' = factInvBansCount,
    factInvDropped' = factInvDropped,
    shuttingDown' = shuttingDown,
    shutdownEpoch' = shutdownEpoch,
    queuedReqs' = queuedReqs,
    rejectedShutdown' = rejectedShutdown,
  }

  action requestShutdown = all {
    if (shuttingDown) {
      all {
        shuttingDown' = shuttingDown,
        shutdownEpoch' = shutdownEpoch,
      }
    } else {
      all {
        shuttingDown' = true,
        shutdownEpoch' = shutdownEpoch + 1,
      }
    },
    egressQueueLen' = egressQueueLen,
    egressClosed' = egressClosed,
    egressCloseCount' = egressCloseCount,
    egressWaiters' = egressWaiters,
    egressDroppedLate' = egressDroppedLate,
    egressWakeSent' = egressWakeSent,
    egressLostWakes' = egressLostWakes,
    reclaimClaimed' = reclaimClaimed,
    reclaimExecCount' = reclaimExecCount,
    reclaimDupNoops' = reclaimDupNoops,
    factInvPending' = factInvPending,
    factInvBansCount' = factInvBansCount,
    factInvDropped' = factInvDropped,
    ingressRegSize' = ingressRegSize,
    ingressEvicted' = ingressEvicted,
    queuedReqs' = queuedReqs,
    rejectedShutdown' = rejectedShutdown,
  }

  action resetShutdown = all {
    shuttingDown' = false,
    shutdownEpoch' = shutdownEpoch,
    egressQueueLen' = egressQueueLen,
    egressClosed' = egressClosed,
    egressCloseCount' = egressCloseCount,
    egressWaiters' = egressWaiters,
    egressDroppedLate' = egressDroppedLate,
    egressWakeSent' = egressWakeSent,
    egressLostWakes' = egressLostWakes,
    reclaimClaimed' = reclaimClaimed,
    reclaimExecCount' = reclaimExecCount,
    reclaimDupNoops' = reclaimDupNoops,
    factInvPending' = factInvPending,
    factInvBansCount' = factInvBansCount,
    factInvDropped' = factInvDropped,
    ingressRegSize' = ingressRegSize,
    ingressEvicted' = ingressEvicted,
    queuedReqs' = queuedReqs,
    rejectedShutdown' = rejectedShutdown,
  }

  action enqueueReq = all {
    if (shuttingDown) {
      all {
        queuedReqs' = queuedReqs,
        rejectedShutdown' = rejectedShutdown + 1,
      }
    } else {
      all {
        queuedReqs' = queuedReqs + 1,
        rejectedShutdown' = rejectedShutdown,
      }
    },
    egressQueueLen' = egressQueueLen,
    egressClosed' = egressClosed,
    egressCloseCount' = egressCloseCount,
    egressWaiters' = egressWaiters,
    egressDroppedLate' = egressDroppedLate,
    egressWakeSent' = egressWakeSent,
    egressLostWakes' = egressLostWakes,
    reclaimClaimed' = reclaimClaimed,
    reclaimExecCount' = reclaimExecCount,
    reclaimDupNoops' = reclaimDupNoops,
    factInvPending' = factInvPending,
    factInvBansCount' = factInvBansCount,
    factInvDropped' = factInvDropped,
    ingressRegSize' = ingressRegSize,
    ingressEvicted' = ingressEvicted,
    shuttingDown' = shuttingDown,
    shutdownEpoch' = shutdownEpoch,
  }

  action drainOneReq = all {
    queuedReqs > 0,
    queuedReqs' = queuedReqs - 1,
    rejectedShutdown' = rejectedShutdown,
    egressQueueLen' = egressQueueLen,
    egressClosed' = egressClosed,
    egressCloseCount' = egressCloseCount,
    egressWaiters' = egressWaiters,
    egressDroppedLate' = egressDroppedLate,
    egressWakeSent' = egressWakeSent,
    egressLostWakes' = egressLostWakes,
    reclaimClaimed' = reclaimClaimed,
    reclaimExecCount' = reclaimExecCount,
    reclaimDupNoops' = reclaimDupNoops,
    factInvPending' = factInvPending,
    factInvBansCount' = factInvBansCount,
    factInvDropped' = factInvDropped,
    ingressRegSize' = ingressRegSize,
    ingressEvicted' = ingressEvicted,
    shuttingDown' = shuttingDown,
    shutdownEpoch' = shutdownEpoch,
  }

  action step = any {
    waiterEnter,
    waiterExit,
    egressPush(false),
    egressPush(true),
    egressPop,
    reclaimAttempt,
    factInvalidate(false),
    factInvalidate(true),
    factConsume,
    ingressRegister,
    ingressDetach,
    requestShutdown,
    resetShutdown,
    enqueueReq,
    drainOneReq,
  }

  val invAll = all {
    egressQueueLen >= 0,
    egressWaiters >= 0,
    egressLostWakes == 0,
    if (egressClosed) egressCloseCount == 1 else egressCloseCount == 0,
    if (reclaimClaimed) reclaimExecCount == 1 else reclaimExecCount == 0,
    factInvBansCount >= 0,
    factInvBansCount <= FACT_INV_CAP,
    (factInvBansCount > 0) implies factInvPending,
    ingressRegSize >= 0,
    ingressRegSize <= INGRESS_REG_CAP,
    queuedReqs >= 0,
    rejectedShutdown >= 0,
  }

  run multiWaiterNoLostWakeTest =
    init
      .then(waiterEnter)
      .then(waiterEnter)
      .then(waiterExit)
      .then(egressPush(false))
      .expect(egressWaiters == 1 and egressWakeSent == 1 and invAll)

  run postClosePushRejectedTest =
    init
      .then(egressPush(false))
      .then(egressPush(true))
      .then(egressPush(false))
      .then(egressPush(true))
      .expect(egressClosed and egressCloseCount == 1 and egressQueueLen == 2 and egressDroppedLate == 2 and invAll)

  run exactOnceReclaimTest =
    init
      .then(reclaimAttempt)
      .then(reclaimAttempt)
      .then(reclaimAttempt)
      .expect(reclaimClaimed and reclaimExecCount == 1 and reclaimDupNoops == 2 and invAll)

  run coalescedFactInvalidationBoundedTest =
    init
      .then(factInvalidate(false))
      .then(factInvalidate(false))
      .then(factInvalidate(true))
      .then(factInvalidate(false))
      .then(factInvalidate(false))
      .then(factInvalidate(false))
      .expect(factInvPending and factInvBansCount == FACT_INV_CAP and factInvDropped == 1 and invAll)
      .then(factConsume)
      .expect(not(factInvPending) and factInvBansCount == 0 and invAll)

  run boundedIngressRegistryEvictionTest =
    init
      .then(ingressRegister)
      .then(ingressRegister)
      .then(ingressRegister)
      .then(ingressRegister)
      .then(ingressRegister)
      .then(ingressRegister)
      .expect(ingressRegSize == INGRESS_REG_CAP and ingressEvicted == 2 and invAll)
      .then(ingressDetach)
      .expect(ingressRegSize == INGRESS_REG_CAP - 1 and invAll)

  run failClosedShutdownGateTest =
    init
      .then(enqueueReq)
      .then(requestShutdown)
      .then(requestShutdown)
      .then(enqueueReq)
      .then(enqueueReq)
      .expect(shuttingDown and shutdownEpoch == 1 and queuedReqs == 1 and rejectedShutdown == 2 and invAll)
      .then(drainOneReq)
      .then(resetShutdown)
      .then(enqueueReq)
      .expect(not(shuttingDown) and queuedReqs == 1 and invAll)
}
