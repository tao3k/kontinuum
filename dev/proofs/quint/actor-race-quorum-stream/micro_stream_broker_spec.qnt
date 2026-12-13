// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Runtime.Concurrency.MicroStreamBroker
// Feature:   ActorRaceQuorumStreamProtocol
//
// Bounded Fine-Grained Multi-Actor Concurrent Interleaving Model for the
// lock-free 3-state `micro-stream-broker` `wake-comp-slot`
// (`IDLE | WAKE_PENDING | SLEEPING(gen)`) Dekker SeqCst micro-step interleaving
// across 3 concurrent Producer Actors, 1 explicit Stop/Wake Signaler Actor,
// Primary Consumer C1, and Piggybacking Consumer C2.
//
// Unbounded universal invariants live in:
//   `dev/proofs/lean/ActorRaceQuorumStream/ProtocolC3AndMicroStreamBrokerSafety.lean`.

module micro_stream_broker_spec {

  val PRODUCERS : Set[int] = Set(1, 2, 3)

  // wakeSlotMode: 0 = IDLE, 1 = WAKE_PENDING, 2 = SLEEPING(wakeSlotGen)
  var wakeSlotMode  : int
  var wakeSlotGen   : int
  var nextCompGen   : int
  var compPosted    : int -> bool
  var compPostCount : int -> int
  var queuedItems   : int
  var submittedItems: int
  var drainedItems  : int
  var stopRequested : bool

  // Producer PC: 0=idle, 1=enqueued, 2=observed SLEEPING(g)
  var prodPc        : int -> int
  var prodSeenGen   : int -> int

  // Explicit waker PC: 0=idle, 1=stopRequested set, 2=done
  var wakerPc       : int

  // Primary Consumer C1 PC: 0=idle, 1=installed SLEEPING, 2=parked, 3=unwinding
  var consPc        : int
  var consGen       : int
  var consStopSeen  : bool

  // Piggybacking Consumer C2 PC: 0=idle, 1=parked on cons2Gen
  var cons2Pc       : int
  var cons2Gen      : int

  action init = all {
    wakeSlotMode'       = 0,
    wakeSlotGen'        = 0,
    nextCompGen'        = 1,
    compPosted'         = Map(1 -> false, 2 -> false, 3 -> false, 4 -> false,
                              5 -> false, 6 -> false, 7 -> false, 8 -> false),
    compPostCount'      = Map(1 -> 0, 2 -> 0, 3 -> 0, 4 -> 0,
                              5 -> 0, 6 -> 0, 7 -> 0, 8 -> 0),
    queuedItems'        = 0,
    submittedItems'     = 0,
    drainedItems'       = 0,
    stopRequested'      = false,
    prodPc'             = Map(1 -> 0, 2 -> 0, 3 -> 0),
    prodSeenGen'        = Map(1 -> 0, 2 -> 0, 3 -> 0),
    wakerPc'            = 0,
    consPc'             = 0,
    consGen'            = 0,
    consStopSeen'       = false,
    cons2Pc'            = 0,
    cons2Gen'           = 0,
  }

  action prodEnqueue(p: int): bool = all {
    prodPc.get(p) == 0,
    submittedItems < 12,
    queuedItems'    = queuedItems + 1,
    submittedItems' = submittedItems + 1,
    prodPc'         = prodPc.set(p, 1),
    prodSeenGen'    = prodSeenGen,
    wakeSlotMode'   = wakeSlotMode,
    wakeSlotGen'    = wakeSlotGen,
    nextCompGen'    = nextCompGen,
    compPosted'     = compPosted,
    compPostCount'  = compPostCount,
    drainedItems'   = drainedItems,
    stopRequested'  = stopRequested,
    wakerPc'        = wakerPc,
    consPc'         = consPc,
    consGen'        = consGen,
    consStopSeen'   = consStopSeen,
    cons2Pc'        = cons2Pc,
    cons2Gen'       = cons2Gen,
  }

  action prodCheckWakeSlot(p: int): bool = all {
    prodPc.get(p) == 1,
    if (wakeSlotMode == 2) all {
      prodPc'      = prodPc.set(p, 2),
      prodSeenGen' = prodSeenGen.set(p, wakeSlotGen),
    } else all {
      prodPc'      = prodPc.set(p, 0),
      prodSeenGen' = prodSeenGen,
    },
    wakeSlotMode'   = wakeSlotMode,
    wakeSlotGen'    = wakeSlotGen,
    nextCompGen'    = nextCompGen,
    compPosted'     = compPosted,
    compPostCount'  = compPostCount,
    queuedItems'    = queuedItems,
    submittedItems' = submittedItems,
    drainedItems'   = drainedItems,
    stopRequested'  = stopRequested,
    wakerPc'        = wakerPc,
    consPc'         = consPc,
    consGen'        = consGen,
    consStopSeen'   = consStopSeen,
    cons2Pc'        = cons2Pc,
    cons2Gen'       = cons2Gen,
  }

  action prodStealAndPost(p: int): bool = all {
    prodPc.get(p) == 2,
    val g = prodSeenGen.get(p)
    all {
      if (wakeSlotMode == 2 and wakeSlotGen == g) all {
        wakeSlotMode'  = 0,
        wakeSlotGen'   = 0,
        compPosted'    = compPosted.set(g, true),
        compPostCount' = compPostCount.set(g, compPostCount.get(g) + 1),
      } else all {
        wakeSlotMode'  = wakeSlotMode,
        wakeSlotGen'   = wakeSlotGen,
        compPosted'    = compPosted,
        compPostCount' = compPostCount,
      },
      prodPc'         = prodPc.set(p, 0),
      prodSeenGen'    = prodSeenGen.set(p, 0),
      nextCompGen'    = nextCompGen,
      queuedItems'    = queuedItems,
      submittedItems' = submittedItems,
      drainedItems'   = drainedItems,
      stopRequested'  = stopRequested,
      wakerPc'        = wakerPc,
      consPc'         = consPc,
      consGen'        = consGen,
      consStopSeen'   = consStopSeen,
      cons2Pc'        = cons2Pc,
      cons2Gen'       = cons2Gen,
    }
  }

  action wakerSetStop = all {
    wakerPc == 0,
    stopRequested'  = true,
    wakerPc'        = 1,
    wakeSlotMode'   = wakeSlotMode,
    wakeSlotGen'    = wakeSlotGen,
    nextCompGen'    = nextCompGen,
    compPosted'     = compPosted,
    compPostCount'  = compPostCount,
    queuedItems'    = queuedItems,
    submittedItems' = submittedItems,
    drainedItems'   = drainedItems,
    prodPc'         = prodPc,
    prodSeenGen'    = prodSeenGen,
    consPc'         = consPc,
    consGen'        = consGen,
    consStopSeen'   = consStopSeen,
    cons2Pc'        = cons2Pc,
    cons2Gen'       = cons2Gen,
  }

  action wakerCasWake = all {
    wakerPc == 1,
    if (wakeSlotMode == 2) all {
      val g = wakeSlotGen
      all {
        wakeSlotMode'  = 0,
        wakeSlotGen'   = 0,
        compPosted'    = compPosted.set(g, true),
        compPostCount' = compPostCount.set(g, compPostCount.get(g) + 1),
      }
    } else if (wakeSlotMode == 0) all {
      wakeSlotMode'  = 1,
      wakeSlotGen'   = 0,
      compPosted'    = compPosted,
      compPostCount' = compPostCount,
    } else all {
      wakeSlotMode'  = wakeSlotMode,
      wakeSlotGen'   = wakeSlotGen,
      compPosted'    = compPosted,
      compPostCount' = compPostCount,
    },
    wakerPc'        = 2,
    nextCompGen'    = nextCompGen,
    queuedItems'    = queuedItems,
    submittedItems' = submittedItems,
    drainedItems'   = drainedItems,
    stopRequested'  = stopRequested,
    prodPc'         = prodPc,
    prodSeenGen'    = prodSeenGen,
    consPc'         = consPc,
    consGen'        = consGen,
    consStopSeen'   = consStopSeen,
    cons2Pc'        = cons2Pc,
    cons2Gen'       = cons2Gen,
  }

  action consFastDrain = all {
    consPc == 0,
    queuedItems > 0,
    queuedItems'    = 0,
    drainedItems'   = drainedItems + queuedItems,
    consPc'         = 0,
    consGen'        = consGen,
    consStopSeen'   = (consStopSeen or stopRequested),
    wakeSlotMode'   = wakeSlotMode,
    wakeSlotGen'    = wakeSlotGen,
    nextCompGen'    = nextCompGen,
    compPosted'     = compPosted,
    compPostCount'  = compPostCount,
    submittedItems' = submittedItems,
    stopRequested'  = stopRequested,
    prodPc'         = prodPc,
    prodSeenGen'    = prodSeenGen,
    wakerPc'        = wakerPc,
    cons2Pc'        = cons2Pc,
    cons2Gen'       = cons2Gen,
  }

  action consEnterWait = all {
    consPc == 0,
    not(consStopSeen),
    queuedItems == 0,
    nextCompGen <= 8,
    if (wakeSlotMode == 1) all {
      wakeSlotMode' = 0,
      wakeSlotGen'  = 0,
      nextCompGen'  = nextCompGen,
      consPc'       = 0,
      consGen'      = 0,
      consStopSeen' = (consStopSeen or stopRequested),
    } else if (wakeSlotMode == 0) all {
      wakeSlotMode' = 2,
      wakeSlotGen'  = nextCompGen,
      nextCompGen'  = nextCompGen + 1,
      consPc'       = 1,
      consGen'      = nextCompGen,
      consStopSeen' = consStopSeen,
    } else all {
      wakeSlotMode' = wakeSlotMode,
      wakeSlotGen'  = wakeSlotGen,
      nextCompGen'  = nextCompGen,
      consPc'       = consPc,
      consGen'      = consGen,
      consStopSeen' = consStopSeen,
    },
    compPosted'     = compPosted,
    compPostCount'  = compPostCount,
    queuedItems'    = queuedItems,
    submittedItems' = submittedItems,
    drainedItems'   = drainedItems,
    stopRequested'  = stopRequested,
    prodPc'         = prodPc,
    prodSeenGen'    = prodSeenGen,
    wakerPc'        = wakerPc,
    cons2Pc'        = cons2Pc,
    cons2Gen'       = cons2Gen,
  }

  action consDekkerRecheck = all {
    consPc == 1,
    if (queuedItems > 0) all { consPc' = 3 } else all { consPc' = 2 },
    consGen'        = consGen,
    consStopSeen'   = consStopSeen,
    wakeSlotMode'   = wakeSlotMode,
    wakeSlotGen'    = wakeSlotGen,
    nextCompGen'    = nextCompGen,
    compPosted'     = compPosted,
    compPostCount'  = compPostCount,
    queuedItems'    = queuedItems,
    submittedItems' = submittedItems,
    drainedItems'   = drainedItems,
    stopRequested'  = stopRequested,
    prodPc'         = prodPc,
    prodSeenGen'    = prodSeenGen,
    wakerPc'        = wakerPc,
    cons2Pc'        = cons2Pc,
    cons2Gen'       = cons2Gen,
  }

  action consWakeFromComp = all {
    consPc == 2,
    compPosted.get(consGen),
    consPc'         = 3,
    consGen'        = consGen,
    consStopSeen'   = consStopSeen,
    wakeSlotMode'   = wakeSlotMode,
    wakeSlotGen'    = wakeSlotGen,
    nextCompGen'    = nextCompGen,
    compPosted'     = compPosted,
    compPostCount'  = compPostCount,
    queuedItems'    = queuedItems,
    submittedItems' = submittedItems,
    drainedItems'   = drainedItems,
    stopRequested'  = stopRequested,
    prodPc'         = prodPc,
    prodSeenGen'    = prodSeenGen,
    wakerPc'        = wakerPc,
    cons2Pc'        = cons2Pc,
    cons2Gen'       = cons2Gen,
  }

  action consTimeoutUnwind = all {
    consPc == 2,
    consPc'         = 3,
    consGen'        = consGen,
    consStopSeen'   = consStopSeen,
    wakeSlotMode'   = wakeSlotMode,
    wakeSlotGen'    = wakeSlotGen,
    nextCompGen'    = nextCompGen,
    compPosted'     = compPosted,
    compPostCount'  = compPostCount,
    queuedItems'    = queuedItems,
    submittedItems' = submittedItems,
    drainedItems'   = drainedItems,
    stopRequested'  = stopRequested,
    prodPc'         = prodPc,
    prodSeenGen'    = prodSeenGen,
    wakerPc'        = wakerPc,
    cons2Pc'        = cons2Pc,
    cons2Gen'       = cons2Gen,
  }

  action consUnwindAndDrain = all {
    consPc == 3,
    if (wakeSlotMode == 2 and wakeSlotGen == consGen) all {
      wakeSlotMode'  = 0,
      wakeSlotGen'   = 0,
      compPosted'    = compPosted.set(consGen, true),
      compPostCount' = compPostCount.set(consGen, compPostCount.get(consGen) + 1),
    } else all {
      wakeSlotMode'  = wakeSlotMode,
      wakeSlotGen'   = wakeSlotGen,
      compPosted'    = compPosted,
      compPostCount' = compPostCount,
    },
    queuedItems'    = 0,
    drainedItems'   = drainedItems + queuedItems,
    consPc'         = 0,
    consGen'        = 0,
    consStopSeen'   = (consStopSeen or stopRequested),
    nextCompGen'    = nextCompGen,
    submittedItems' = submittedItems,
    stopRequested'  = stopRequested,
    prodPc'         = prodPc,
    prodSeenGen'    = prodSeenGen,
    wakerPc'        = wakerPc,
    cons2Pc'        = cons2Pc,
    cons2Gen'       = cons2Gen,
  }

  action cons2Piggyback = all {
    cons2Pc == 0,
    wakeSlotMode == 2,
    queuedItems == 0,
    cons2Pc'        = 1,
    cons2Gen'       = wakeSlotGen,
    wakeSlotMode'   = wakeSlotMode,
    wakeSlotGen'    = wakeSlotGen,
    nextCompGen'    = nextCompGen,
    compPosted'     = compPosted,
    compPostCount'  = compPostCount,
    queuedItems'    = queuedItems,
    submittedItems' = submittedItems,
    drainedItems'   = drainedItems,
    stopRequested'  = stopRequested,
    prodPc'         = prodPc,
    prodSeenGen'    = prodSeenGen,
    wakerPc'        = wakerPc,
    consPc'         = consPc,
    consGen'        = consGen,
    consStopSeen'   = consStopSeen,
  }

  action cons2Wake = all {
    cons2Pc == 1,
    compPosted.get(cons2Gen),
    cons2Pc'        = 0,
    cons2Gen'       = 0,
    wakeSlotMode'   = wakeSlotMode,
    wakeSlotGen'    = wakeSlotGen,
    nextCompGen'    = nextCompGen,
    compPosted'     = compPosted,
    compPostCount'  = compPostCount,
    queuedItems'    = queuedItems,
    submittedItems' = submittedItems,
    drainedItems'   = drainedItems,
    stopRequested'  = stopRequested,
    prodPc'         = prodPc,
    prodSeenGen'    = prodSeenGen,
    wakerPc'        = wakerPc,
    consPc'         = consPc,
    consGen'        = consGen,
    consStopSeen'   = consStopSeen,
  }

  action step = any {
    nondet p = oneOf(PRODUCERS)
    any { prodEnqueue(p), prodCheckWakeSlot(p), prodStealAndPost(p) },
    wakerSetStop,
    wakerCasWake,
    consFastDrain,
    consEnterWait,
    consDekkerRecheck,
    consWakeFromComp,
    consTimeoutUnwind,
    consUnwindAndDrain,
    cons2Piggyback,
    cons2Wake,
  }

  val invNoLostWakeDekker : bool =
    (consPc == 2 and (queuedItems > 0 or stopRequested)) implies
      (compPosted.get(consGen)
       or (wakerPc == 1)
       or PRODUCERS.exists(p => prodPc.get(p) == 1
                             or (prodPc.get(p) == 2 and prodSeenGen.get(p) == consGen)))

  val invNoPiggybackOrphanDeadlock : bool =
    (cons2Pc == 1) implies
      (compPosted.get(cons2Gen) or (wakeSlotMode == 2 and wakeSlotGen == cons2Gen))

  val invSingleWinnerWakePost : bool =
    Set(1, 2, 3, 4, 5, 6, 7, 8).forall(g => compPostCount.get(g) <= 1)

  val invBrokerItemConservation : bool =
    queuedItems + drainedItems == submittedItems and queuedItems >= 0

  val invAll : bool = all {
    invNoLostWakeDekker,
    invNoPiggybackOrphanDeadlock,
    invSingleWinnerWakePost,
    invBrokerItemConservation,
  }

  run dekkerRaceProducerVsConsumerTest = {
    init
      .then(consEnterWait)
      .then(prodEnqueue(1))
      .then(prodCheckWakeSlot(1))
      .then(prodStealAndPost(1))
      .then(consDekkerRecheck)
      .then(consUnwindAndDrain)
      .expect(drainedItems == 1 and queuedItems == 0 and compPostCount.get(1) == 1 and invAll)
  }

  run stickyWakePendingNoLostStopTest = {
    init
      .then(wakerSetStop)
      .then(wakerCasWake)
      .then(consEnterWait)
      .expect(consPc == 0 and wakeSlotMode == 0 and invAll)
  }

  run singleWinnerWakeStealTest = {
    init
      .then(consEnterWait)
      .then(consDekkerRecheck)
      .then(prodEnqueue(1))
      .then(prodEnqueue(2))
      .then(prodCheckWakeSlot(1))
      .then(prodCheckWakeSlot(2))
      .then(prodStealAndPost(1))
      .then(prodStealAndPost(2))
      .then(consWakeFromComp)
      .then(consUnwindAndDrain)
      .expect(compPostCount.get(1) == 1 and drainedItems == 2 and invAll)
  }

  run piggybackConsumerUnwindWakesCleanlyTest = {
    init
      .then(consEnterWait)
      .then(consDekkerRecheck)
      .then(cons2Piggyback)
      .then(consTimeoutUnwind)
      .then(consUnwindAndDrain)
      .expect(compPosted.get(1) and compPostCount.get(1) == 1 and invAll)
      .then(cons2Wake)
      .expect(cons2Pc == 0 and invAll)
  }
}
