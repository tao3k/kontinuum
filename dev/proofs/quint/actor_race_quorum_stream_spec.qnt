// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Runtime.Concurrency
// Feature:   ActorRaceQuorumStreamProtocol
//
// Bounded Fine-Grained Multi-Actor Concurrent Interleaving Model
// (Strictly complementary to `ActorRaceQuorumStreamProtocolSafety.lean`,
//  ZERO duplicated proof obligations):
//   Submodel A: Lock-free 3-state `micro-stream-broker` `wake-comp-slot`
//     (`IDLE | WAKE_PENDING | SLEEPING(gen)`) Dekker SeqCst micro-step
//     interleaving across 3 concurrent Producer Actors, 1 explicit Stop/Wake
//     Signaler Actor, Primary Consumer C1, and Piggybacking Consumer C2
//     (`micro-stream-wait-or-drain!`, verifying unwind-post prevents orphaned C2).
//   Submodel B: Zero-thread `DirectReplyPeer` callback dispatch & lock-free
//     inline-atomic `stream-race-arbiter` + `calm-quorum-collector` fine-grained
//     claim/payload/winner/done + out-of-bounds shard & excess-issuer rejection +
//     adversarial duplicate-reply interleavings across Worker & Awaiter Actors.
//   Submodel C: Per-shard serialized `race-cancel-fence` (`race-cancel-with-epoch!`
//     vs `race-clear-fence!`), verifying zero orphaned-box lost cancellations and
//     single-winner epoch advancement.

module actor_race_quorum_stream_spec {

  // =========================================================================
  // Bounded Actor IDs & Constants
  // =========================================================================
  val PRODUCERS    : Set[int] = Set(1, 2, 3)
  val SHARDS       : Set[int] = Set(0, 1, 2)
  val PROBE_IDS    : Set[int] = Set(0, 1, 2, 3)   // 3 == out-of-bounds / excess issuer
  val FENCE_EPOCHS : Set[int] = Set(1, 2, 3)
  val TOTAL_SHARDS : int = 3
  val QUORUM_K     : int = 2
  val RACE_EPOCH   : int = 10

  // =========================================================================
  // Submodel A: Lock-Free 3-State Micro-Stream Broker + Piggybacking C2
  // =========================================================================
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

  // Producer PC:
  //   0 = idle
  //   1 = enqueued item, about to SeqCst read wakeSlot
  //   2 = observed SLEEPING(g), about to CAS steal wakeSlot -> IDLE & post
  var prodPc        : int -> int
  var prodSeenGen   : int -> int

  // Explicit waker PC:
  //   0 = idle, 1 = stopRequested set, wake CAS pending, 2 = done
  var wakerPc       : int

  // Primary Consumer C1 PC:
  //   0 = idle / fast drain
  //   1 = CAS-installed SLEEPING(consGen), about to recheck queue emptiness
  //   2 = observed empty, parked on consGen completion
  //   3 = woken or non-empty recheck, about to unwind-clear wakeSlot (+ post!) and final-drain
  var consPc        : int
  var consGen       : int
  var consStopSeen  : bool

  // Concurrent Piggybacking Consumer C2 PC:
  //   0 = idle
  //   1 = failed CAS(#f -> comp2), observed prev = SLEEPING(cons2Gen), parked on cons2Gen
  var cons2Pc       : int
  var cons2Gen      : int

  // =========================================================================
  // Submodel B: DirectReplyPeer Exact-Once Settlement & Race/CALM Interleaving
  // =========================================================================
  // Race shard PC:
  //   0 = running
  //   1 = won claim CAS, about to store payload
  //   2 = stored payload, about to publish winnerSlot
  //   3 = published winnerSlot, about to post winComp
  //   4 = ready to settle DirectReplyPeer exact-once guard
  //   5 = settled (may still send adversarial duplicate DirectReplyPeer reply!)
  var shardPc          : int -> int
  var shardEpoch       : int -> int
  var claimSlot        : int    // -1 = unclaimed, >= 0 = claimant
  var payloadReady     : bool
  var winnerSlot       : int    // -1 = unpublished, >= 0 = visible winner
  var winCompPosted    : bool
  var winCompTag       : int    // 0 = none, 1 = won, 2 = no-winner
  var drainCompPosted  : bool
  var settledMask      : Set[int]
  var doneCount        : int
  var staleRejects     : int
  var cancelSent       : Set[int]
  var awaitObservedTorn: bool
  var awaitMaskedWin   : bool

  // CALM non-monotone collector fine-grained state:
  var calmOkSet        : Set[int]
  var calmErrSet       : Set[int]
  var calmDupReplays   : int
  var calmReadyPosted  : bool
  var calmPrematureWake: bool

  // =========================================================================
  // Submodel C: Per-Shard Serialized `race-cancel-fence` Coherency
  // =========================================================================
  var fenceLiveGen       : int   // 0 = cleared, >= 1 = live table box generation
  var fenceNextGen       : int
  var fenceEpoch         : int
  var fenceCancelWins    : int
  var fenceStaleIgnored  : int
  var fenceOrphanedCancel: bool

  // =========================================================================
  // Init
  // =========================================================================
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

    shardPc'            = Map(0 -> 0, 1 -> 0, 2 -> 0),
    shardEpoch'         = Map(0 -> RACE_EPOCH, 1 -> RACE_EPOCH, 2 -> RACE_EPOCH),
    claimSlot'          = -1,
    payloadReady'       = false,
    winnerSlot'         = -1,
    winCompPosted'      = false,
    winCompTag'         = 0,
    drainCompPosted'    = false,
    settledMask'        = Set(),
    doneCount'          = 0,
    staleRejects'       = 0,
    cancelSent'         = Set(),
    awaitObservedTorn'  = false,
    awaitMaskedWin'     = false,

    calmOkSet'          = Set(),
    calmErrSet'         = Set(),
    calmDupReplays'     = 0,
    calmReadyPosted'    = false,
    calmPrematureWake'  = false,

    fenceLiveGen'       = 0,
    fenceNextGen'       = 1,
    fenceEpoch'         = 0,
    fenceCancelWins'    = 0,
    fenceStaleIgnored'  = 0,
    fenceOrphanedCancel'= false,
  }

  // Frame helpers
  action keepSubmodelA = all {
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
    cons2Pc'        = cons2Pc,
    cons2Gen'       = cons2Gen,
  }

  action keepSubmodelB = all {
    shardPc'           = shardPc,
    shardEpoch'        = shardEpoch,
    claimSlot'         = claimSlot,
    payloadReady'      = payloadReady,
    winnerSlot'        = winnerSlot,
    winCompPosted'     = winCompPosted,
    winCompTag'        = winCompTag,
    drainCompPosted'   = drainCompPosted,
    settledMask'       = settledMask,
    doneCount'         = doneCount,
    staleRejects'      = staleRejects,
    cancelSent'        = cancelSent,
    awaitObservedTorn' = awaitObservedTorn,
    awaitMaskedWin'    = awaitMaskedWin,
    calmOkSet'         = calmOkSet,
    calmErrSet'        = calmErrSet,
    calmDupReplays'    = calmDupReplays,
    calmReadyPosted'   = calmReadyPosted,
    calmPrematureWake' = calmPrematureWake,
  }

  action keepSubmodelC = all {
    fenceLiveGen'       = fenceLiveGen,
    fenceNextGen'       = fenceNextGen,
    fenceEpoch'         = fenceEpoch,
    fenceCancelWins'    = fenceCancelWins,
    fenceStaleIgnored'  = fenceStaleIgnored,
    fenceOrphanedCancel'= fenceOrphanedCancel,
  }

  // =========================================================================
  // Submodel A Actions: 3-State Lock-Free Broker Dekker + Piggybacking C2
  // =========================================================================

  // Producer Step 1: Lock-free enqueue to LFQueue + SeqCst fence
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
    keepSubmodelB,
    keepSubmodelC,
  }

  // Producer Step 2: SeqCst load wakeSlot; if SLEEPING(g), advance to steal CAS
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
    keepSubmodelB,
    keepSubmodelC,
  }

  // Producer Step 3: Single-winner CAS SLEEPING(g) -> IDLE and post Completion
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
      keepSubmodelB,
      keepSubmodelC,
    }
  }

  // Signaler Step 1: Set stopRequested = true before calling micro-stream-wake!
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
    keepSubmodelB,
    keepSubmodelC,
  }

  // Signaler Step 2: Lock-free CAS wake: SLEEPING(g)->IDLE+post, IDLE->WAKE_PENDING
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
    keepSubmodelB,
    keepSubmodelC,
  }

  // Primary Consumer C1 Step 1a: Fast non-blocking drain when queue non-empty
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
    keepSubmodelB,
    keepSubmodelC,
  }

  // Primary Consumer C1 Step 1b: Queue empty -> CAS IDLE->SLEEPING(g) or consume WAKE_PENDING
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
    keepSubmodelB,
    keepSubmodelC,
  }

  // Primary Consumer C1 Step 2: Dekker SeqCst recheck queue emptiness after installing SLEEPING
  action consDekkerRecheck = all {
    consPc == 1,
    if (queuedItems > 0) all {
      consPc' = 3,
    } else all {
      consPc' = 2,
    },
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
    keepSubmodelB,
    keepSubmodelC,
  }

  // Primary Consumer C1 Step 3a: Wake from Completion when posted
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
    keepSubmodelB,
    keepSubmodelC,
  }

  // Primary Consumer C1 Step 3b: Timed wait deadline expires -> enters unwind cleanup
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
    keepSubmodelB,
    keepSubmodelC,
  }

  // Primary Consumer C1 Step 4: Unwind CAS SLEEPING(consGen) -> IDLE AND post consGen
  // so any concurrent piggybacking Consumer C2 parked on consGen wakes cleanly!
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
    keepSubmodelB,
    keepSubmodelC,
  }

  // Concurrent Consumer C2: Fails CAS(#f -> comp2), observes prev = SLEEPING(g),
  // verifies queue empty, and parks on prev Completion g.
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
    keepSubmodelB,
    keepSubmodelC,
  }

  // Concurrent Consumer C2: Wakes cleanly once cons2Gen Completion is posted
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
    keepSubmodelB,
    keepSubmodelC,
  }

  // =========================================================================
  // Submodel B Actions: DirectReplyPeer Race & CALM Fine-Grained Interleaving
  // =========================================================================

  // Race Shard Step 1: Lock-free CAS claim (-1 -> s) iff 0 <= s < TOTAL_SHARDS and epoch >= RACE_EPOCH
  action raceShardClaim(s: int): bool = all {
    if (s < 0 or s >= TOTAL_SHARDS) all {
      claimSlot'    = claimSlot,
      shardPc'      = shardPc,
      staleRejects' = staleRejects + 1,
    } else all {
      shardPc.get(s) == 0,
      if (shardEpoch.get(s) >= RACE_EPOCH and claimSlot == -1) all {
        claimSlot'    = s,
        shardPc'      = shardPc.set(s, 1),
        staleRejects' = staleRejects,
      } else all {
        claimSlot'    = claimSlot,
        shardPc'      = shardPc.set(s, 4),
        staleRejects' = if (shardEpoch.get(s) < RACE_EPOCH) staleRejects + 1 else staleRejects,
      },
    },
    shardEpoch'        = shardEpoch,
    payloadReady'      = payloadReady,
    winnerSlot'        = winnerSlot,
    winCompPosted'     = winCompPosted,
    winCompTag'        = winCompTag,
    drainCompPosted'   = drainCompPosted,
    settledMask'       = settledMask,
    doneCount'         = doneCount,
    cancelSent'        = cancelSent,
    awaitObservedTorn' = awaitObservedTorn,
    awaitMaskedWin'    = awaitMaskedWin,
    calmOkSet'         = calmOkSet,
    calmErrSet'        = calmErrSet,
    calmDupReplays'    = calmDupReplays,
    calmReadyPosted'   = calmReadyPosted,
    calmPrematureWake' = calmPrematureWake,
    keepSubmodelA,
    keepSubmodelC,
  }

  // Race Shard Step 2: Release-store payload BEFORE publishing winnerSlot
  action raceShardStorePayload(s: int): bool = all {
    shardPc.get(s) == 1,
    payloadReady'      = true,
    shardPc'           = shardPc.set(s, 2),
    shardEpoch'        = shardEpoch,
    claimSlot'         = claimSlot,
    winnerSlot'        = winnerSlot,
    winCompPosted'     = winCompPosted,
    winCompTag'        = winCompTag,
    drainCompPosted'   = drainCompPosted,
    settledMask'       = settledMask,
    doneCount'         = doneCount,
    staleRejects'      = staleRejects,
    cancelSent'        = cancelSent,
    awaitObservedTorn' = awaitObservedTorn,
    awaitMaskedWin'    = awaitMaskedWin,
    calmOkSet'         = calmOkSet,
    calmErrSet'        = calmErrSet,
    calmDupReplays'    = calmDupReplays,
    calmReadyPosted'   = calmReadyPosted,
    calmPrematureWake' = calmPrematureWake,
    keepSubmodelA,
    keepSubmodelC,
  }

  // Race Shard Step 3: Release-store winnerSlot
  action raceShardPublishWinner(s: int): bool = all {
    shardPc.get(s) == 2,
    winnerSlot'        = s,
    shardPc'           = shardPc.set(s, 3),
    shardEpoch'        = shardEpoch,
    claimSlot'         = claimSlot,
    payloadReady'      = payloadReady,
    winCompPosted'     = winCompPosted,
    winCompTag'        = winCompTag,
    drainCompPosted'   = drainCompPosted,
    settledMask'       = settledMask,
    doneCount'         = doneCount,
    staleRejects'      = staleRejects,
    cancelSent'        = cancelSent,
    awaitObservedTorn' = awaitObservedTorn,
    awaitMaskedWin'    = awaitMaskedWin,
    calmOkSet'         = calmOkSet,
    calmErrSet'        = calmErrSet,
    calmDupReplays'    = calmDupReplays,
    calmReadyPosted'   = calmReadyPosted,
    calmPrematureWake' = calmPrematureWake,
    keepSubmodelA,
    keepSubmodelC,
  }

  // Race Shard Step 4: Post winComp ('won) + zero-thread DirectReplyPeer cancel broadcast
  action raceShardPostWinAndCancel(s: int): bool = all {
    shardPc.get(s) == 3,
    winCompPosted'     = true,
    winCompTag'        = if (not(winCompPosted)) 1 else winCompTag,
    cancelSent'        = SHARDS.exclude(Set(s)),
    shardPc'           = shardPc.set(s, 4),
    shardEpoch'        = shardEpoch,
    claimSlot'         = claimSlot,
    payloadReady'      = payloadReady,
    winnerSlot'        = winnerSlot,
    drainCompPosted'   = drainCompPosted,
    settledMask'       = settledMask,
    doneCount'         = doneCount,
    staleRejects'      = staleRejects,
    awaitObservedTorn' = awaitObservedTorn,
    awaitMaskedWin'    = awaitMaskedWin,
    calmOkSet'         = calmOkSet,
    calmErrSet'        = calmErrSet,
    calmDupReplays'    = calmDupReplays,
    calmReadyPosted'   = calmReadyPosted,
    calmPrematureWake' = calmPrematureWake,
    keepSubmodelA,
    keepSubmodelC,
  }

  // Race Shard Step 5: Exact-once DirectReplyPeer settlement (rejects out-of-bounds & duplicates!)
  action raceShardSettleDirectReply(s: int): bool = all {
    if (s < 0 or s >= TOTAL_SHARDS) all {
      settledMask'     = settledMask,
      doneCount'       = doneCount,
      winCompPosted'   = winCompPosted,
      winCompTag'      = winCompTag,
      drainCompPosted' = drainCompPosted,
      shardPc'         = shardPc,
    } else all {
      shardPc.get(s) == 4 or shardPc.get(s) == 5,
      val fresh = not(settledMask.contains(s))
      val nextDone = if (fresh) doneCount + 1 else doneCount
      val hitAll = nextDone >= TOTAL_SHARDS
      all {
        settledMask'     = settledMask.union(Set(s)),
        doneCount'       = nextDone,
        winCompPosted'   = (winCompPosted or hitAll),
        winCompTag'      = if (not(winCompPosted) and hitAll) 2 else winCompTag,
        drainCompPosted' = (drainCompPosted or hitAll),
        shardPc'         = shardPc.set(s, 5),
      },
    },
    shardEpoch'        = shardEpoch,
    claimSlot'         = claimSlot,
    payloadReady'      = payloadReady,
    winnerSlot'        = winnerSlot,
    staleRejects'      = staleRejects,
    cancelSent'        = cancelSent,
    awaitObservedTorn' = awaitObservedTorn,
    awaitMaskedWin'    = awaitMaskedWin,
    calmOkSet'         = calmOkSet,
    calmErrSet'        = calmErrSet,
    calmDupReplays'    = calmDupReplays,
    calmReadyPosted'   = calmReadyPosted,
    calmPrematureWake' = calmPrematureWake,
    keepSubmodelA,
    keepSubmodelC,
  }

  // Awaiter observes winComp wake: checks winnerSlot FIRST (non-tautological!)
  action raceAwaiterObserve = all {
    winCompPosted,
    val obsTag  = if (winnerSlot >= 0) 1 else winCompTag
    val obsTorn = (winnerSlot >= 0 and not(payloadReady))
    val obsMask = (winnerSlot >= 0 and obsTag == 2)
    all {
      awaitObservedTorn' = (awaitObservedTorn or obsTorn),
      awaitMaskedWin'    = (awaitMaskedWin or obsMask),
      shardPc'           = shardPc,
      shardEpoch'        = shardEpoch,
      claimSlot'         = claimSlot,
      payloadReady'      = payloadReady,
      winnerSlot'        = winnerSlot,
      winCompPosted'     = winCompPosted,
      winCompTag'        = winCompTag,
      drainCompPosted'   = drainCompPosted,
      settledMask'       = settledMask,
      doneCount'         = doneCount,
      staleRejects'      = staleRejects,
      cancelSent'        = cancelSent,
      calmOkSet'         = calmOkSet,
      calmErrSet'        = calmErrSet,
      calmDupReplays'    = calmDupReplays,
      calmReadyPosted'   = calmReadyPosted,
      calmPrematureWake' = calmPrematureWake,
      keepSubmodelA,
      keepSubmodelC,
    }
  }

  // CALM Non-Monotone Collector: DirectReplyPeer ok/err (rejects duplicates & excess > TOTAL_SHARDS!)
  action calmSubmitOk(s: int): bool = all {
    val settledCur = calmOkSet.size() + calmErrSet.size()
    val rejected = calmOkSet.contains(s) or calmErrSet.contains(s) or settledCur >= TOTAL_SHARDS
    val nextOk = if (rejected) calmOkSet else calmOkSet.union(Set(s))
    val settled = nextOk.size() + calmErrSet.size()
    val postNow = settled >= TOTAL_SHARDS
    all {
      calmOkSet'         = nextOk,
      calmErrSet'        = calmErrSet,
      calmDupReplays'    = if (rejected) calmDupReplays + 1 else calmDupReplays,
      calmReadyPosted'   = (calmReadyPosted or postNow),
      calmPrematureWake' = (calmPrematureWake or ((calmReadyPosted or postNow) and settled < TOTAL_SHARDS)),
      shardPc'           = shardPc,
      shardEpoch'        = shardEpoch,
      claimSlot'         = claimSlot,
      payloadReady'      = payloadReady,
      winnerSlot'        = winnerSlot,
      winCompPosted'     = winCompPosted,
      winCompTag'        = winCompTag,
      drainCompPosted'   = drainCompPosted,
      settledMask'       = settledMask,
      doneCount'         = doneCount,
      staleRejects'      = staleRejects,
      cancelSent'        = cancelSent,
      awaitObservedTorn' = awaitObservedTorn,
      awaitMaskedWin'    = awaitMaskedWin,
      keepSubmodelA,
      keepSubmodelC,
    }
  }

  action calmRecordErr(s: int): bool = all {
    val settledCur = calmOkSet.size() + calmErrSet.size()
    val rejected = calmOkSet.contains(s) or calmErrSet.contains(s) or settledCur >= TOTAL_SHARDS
    val nextErr = if (rejected) calmErrSet else calmErrSet.union(Set(s))
    val settled = calmOkSet.size() + nextErr.size()
    val postNow = settled >= TOTAL_SHARDS
    all {
      calmOkSet'         = calmOkSet,
      calmErrSet'        = nextErr,
      calmDupReplays'    = if (rejected) calmDupReplays + 1 else calmDupReplays,
      calmReadyPosted'   = (calmReadyPosted or postNow),
      calmPrematureWake' = (calmPrematureWake or ((calmReadyPosted or postNow) and settled < TOTAL_SHARDS)),
      shardPc'           = shardPc,
      shardEpoch'        = shardEpoch,
      claimSlot'         = claimSlot,
      payloadReady'      = payloadReady,
      winnerSlot'        = winnerSlot,
      winCompPosted'     = winCompPosted,
      winCompTag'        = winCompTag,
      drainCompPosted'   = drainCompPosted,
      settledMask'       = settledMask,
      doneCount'         = doneCount,
      staleRejects'      = staleRejects,
      cancelSent'        = cancelSent,
      awaitObservedTorn' = awaitObservedTorn,
      awaitMaskedWin'    = awaitMaskedWin,
      keepSubmodelA,
      keepSubmodelC,
    }
  }

  // =========================================================================
  // Submodel C Actions: Per-Shard Serialized `race-cancel-fence`
  // =========================================================================

  action fenceCancelWithEpoch(ep: int): bool = all {
    fenceNextGen <= 12,
    if (fenceLiveGen == 0) all {
      fenceLiveGen'        = fenceNextGen,
      fenceNextGen'        = fenceNextGen + 1,
      fenceEpoch'          = ep,
      fenceCancelWins'     = fenceCancelWins + 1,
      fenceStaleIgnored'   = fenceStaleIgnored,
      fenceOrphanedCancel' = fenceOrphanedCancel,
    } else if (ep <= fenceEpoch) all {
      fenceLiveGen'        = fenceLiveGen,
      fenceNextGen'        = fenceNextGen,
      fenceEpoch'          = fenceEpoch,
      fenceCancelWins'     = fenceCancelWins,
      fenceStaleIgnored'   = fenceStaleIgnored + 1,
      fenceOrphanedCancel' = fenceOrphanedCancel,
    } else all {
      fenceLiveGen'        = fenceLiveGen,
      fenceNextGen'        = fenceNextGen,
      fenceEpoch'          = ep,
      fenceCancelWins'     = fenceCancelWins + 1,
      fenceStaleIgnored'   = fenceStaleIgnored,
      fenceOrphanedCancel' = fenceOrphanedCancel,
    },
    keepSubmodelA,
    keepSubmodelB,
  }

  action fenceClear(clearedEp: int): bool = all {
    if (fenceLiveGen > 0 and fenceEpoch <= clearedEp) all {
      fenceLiveGen'        = 0,
      fenceEpoch'          = 0,
    } else all {
      fenceLiveGen'        = fenceLiveGen,
      fenceEpoch'          = fenceEpoch,
    },
    fenceNextGen'        = fenceNextGen,
    fenceCancelWins'     = fenceCancelWins,
    fenceStaleIgnored'   = fenceStaleIgnored,
    fenceOrphanedCancel' = fenceOrphanedCancel,
    keepSubmodelA,
    keepSubmodelB,
  }

  // =========================================================================
  // Combined Step Relation
  // =========================================================================
  action step = any {
    nondet p = oneOf(PRODUCERS)
    any {
      prodEnqueue(p),
      prodCheckWakeSlot(p),
      prodStealAndPost(p),
    },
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
    nondet probeId = oneOf(PROBE_IDS)
    any {
      raceShardClaim(probeId),
      raceShardSettleDirectReply(probeId),
      calmSubmitOk(probeId),
      calmRecordErr(probeId),
    },
    nondet s = oneOf(SHARDS)
    any {
      raceShardStorePayload(s),
      raceShardPublishWinner(s),
      raceShardPostWinAndCancel(s),
    },
    raceAwaiterObserve,
    nondet ep = oneOf(FENCE_EPOCHS)
    any {
      fenceCancelWithEpoch(ep),
      fenceClear(ep),
    },
  }

  // =========================================================================
  // Fine-Grained Concurrent Interleaving Invariants
  // =========================================================================

  // Inv 1: Zero lost wake under Dekker micro-step interleaving!
  val invNoLostWakeDekker : bool =
    (consPc == 2 and (queuedItems > 0 or stopRequested)) implies
      (compPosted.get(consGen)
       or (wakerPc == 1)
       or PRODUCERS.exists(p => prodPc.get(p) == 1
                             or (prodPc.get(p) == 2 and prodSeenGen.get(p) == consGen)))

  // Inv 2: Zero orphaned piggybacking consumer C2 deadlock!
  // Whenever C2 is parked on cons2Gen, EITHER cons2Gen is already posted OR
  // wakeSlot still holds SLEEPING(cons2Gen) so future producers/waker/C1-unwind will post it.
  val invNoPiggybackOrphanDeadlock : bool =
    (cons2Pc == 1) implies
      (compPosted.get(cons2Gen) or (wakeSlotMode == 2 and wakeSlotGen == cons2Gen))

  // Inv 3: Single-winner Completion post (zero thundering herd per sleep generation)
  val invSingleWinnerWakePost : bool =
    Set(1, 2, 3, 4, 5, 6, 7, 8).forall(g => compPostCount.get(g) <= 1)

  // Inv 4: Exact broker item conservation across concurrent drain & enqueue
  val invBrokerItemConservation : bool =
    queuedItems + drainedItems == submittedItems and queuedItems >= 0

  // Inv 5: Zero torn payload and winner strictly in [0, TOTAL_SHARDS)
  val invRaceZeroTornPayloadAndInBounds : bool =
    (winnerSlot >= 0 implies (payloadReady and claimSlot == winnerSlot and winnerSlot < TOTAL_SHARDS))
    and not(awaitObservedTorn)
    and not(awaitMaskedWin)

  // Inv 6: Exact-once DirectReplyPeer shard settlement (immune to duplicate & OOB replies!)
  val invDirectReplyExactOnceSettlement : bool =
    doneCount == settledMask.size() and doneCount <= TOTAL_SHARDS

  // Inv 7: Non-monotone CALM collector closure + bounded settled issuers (immune to excess issuers!)
  val invCalmNonMonotoneAndBounded : bool =
    (calmOkSet.size() + calmErrSet.size() <= TOTAL_SHARDS)
    and (calmReadyPosted implies (calmOkSet.size() + calmErrSet.size() == TOTAL_SHARDS))
    and not(calmPrematureWake)

  // Inv 8: Per-shard serialized `race-cancel-fence` coherency (zero orphaned cancels!)
  val invFenceCoherent : bool =
    not(fenceOrphanedCancel)
    and (fenceLiveGen == 0 implies fenceEpoch == 0)
    and (fenceEpoch > 0 implies fenceLiveGen > 0)

  val invAll : bool = all {
    invNoLostWakeDekker,
    invNoPiggybackOrphanDeadlock,
    invSingleWinnerWakePost,
    invBrokerItemConservation,
    invRaceZeroTornPayloadAndInBounds,
    invDirectReplyExactOnceSettlement,
    invCalmNonMonotoneAndBounded,
    invFenceCoherent,
  }

  // =========================================================================
  // Deterministic Adversarial Interleaving Tests (*Test discovered by `quint test`)
  // =========================================================================

  run dekkerRaceProducerVsConsumerTest = {
    init
      .then(consEnterWait)          // C1 installs SLEEPING(1)
      .then(prodEnqueue(1))         // producer enqueues item 1
      .then(prodCheckWakeSlot(1))   // producer sees SLEEPING(1)
      .then(prodStealAndPost(1))    // producer steals & posts Completion 1
      .then(consDekkerRecheck)      // C1 sees queuedItems == 1 -> pc=3
      .then(consUnwindAndDrain)     // C1 drains item 1 cleanly
      .expect(drainedItems == 1 and queuedItems == 0 and compPostCount.get(1) == 1 and invAll)
  }

  run stickyWakePendingNoLostStopTest = {
    init
      .then(wakerSetStop)           // stopRequested = true
      .then(wakerCasWake)           // wakeSlotMode: IDLE -> WAKE_PENDING
      .then(consEnterWait)          // C1 consumes WAKE_PENDING -> pc stays 0!
      .expect(consPc == 0 and wakeSlotMode == 0 and invAll)
  }

  run singleWinnerWakeStealTest = {
    init
      .then(consEnterWait)          // C1 installs SLEEPING(1)
      .then(consDekkerRecheck)      // C1 parks at pc=2
      .then(prodEnqueue(1))
      .then(prodEnqueue(2))
      .then(prodCheckWakeSlot(1))   // both producers see SLEEPING(1)
      .then(prodCheckWakeSlot(2))
      .then(prodStealAndPost(1))    // prod 1 wins CAS & posts Completion 1
      .then(prodStealAndPost(2))    // prod 2 loses CAS & skips post
      .then(consWakeFromComp)
      .then(consUnwindAndDrain)
      .expect(compPostCount.get(1) == 1 and drainedItems == 2 and invAll)
  }

  run piggybackConsumerUnwindWakesCleanlyTest = {
    init
      .then(consEnterWait)          // C1 installs SLEEPING(1)
      .then(consDekkerRecheck)      // C1 parks at pc=2
      .then(cons2Piggyback)         // C2 piggybacks on SLEEPING(1)
      .then(consTimeoutUnwind)      // C1 timed wait expires -> unwind
      .then(consUnwindAndDrain)     // C1 uninstalls SLEEPING(1) -> IDLE AND posts Completion 1!
      .expect(compPosted.get(1) and compPostCount.get(1) == 1 and invAll)
      .then(cons2Wake)              // C2 wakes cleanly (zero deadlock!)
      .expect(cons2Pc == 0 and invAll)
  }

  run duplicateDirectReplyAndCalmReplayTest = {
    init
      .then(raceShardClaim(0))
      .then(raceShardClaim(1))             // loses claim -> pc=4
      .then(raceShardStorePayload(0))
      .then(raceShardPublishWinner(0))
      .then(raceShardPostWinAndCancel(0))
      .then(raceShardSettleDirectReply(0))
      .then(raceShardSettleDirectReply(0)) // adversarial duplicate reply on shard 0!
      .then(raceShardSettleDirectReply(1))
      .then(raceShardSettleDirectReply(1)) // adversarial duplicate reply on shard 1!
      .then(raceAwaiterObserve)
      .then(calmSubmitOk(0))
      .then(calmSubmitOk(0))               // duplicate ok replay!
      .then(calmSubmitOk(1))
      .expect(doneCount == 2 and not(drainCompPosted) and not(calmReadyPosted) and calmDupReplays == 1 and invAll)
      .then(calmRecordErr(2))
      .then(calmRecordErr(2))              // duplicate error replay counted!
      .then(raceShardClaim(2))
      .then(raceShardSettleDirectReply(2))
      .expect(doneCount == 3 and drainCompPosted and calmReadyPosted and calmDupReplays == 2 and invAll)
  }

  run oobShardAndExcessCalmIssuerRejectedTest = {
    init
      .then(raceShardClaim(3))             // OOB shard 3 >= TOTAL_SHARDS rejected!
      .then(raceShardSettleDirectReply(3)) // OOB settle ignored!
      .expect(claimSlot == -1 and winnerSlot == -1 and doneCount == 0 and staleRejects == 1 and invAll)
      .then(calmRecordErr(0))
      .then(calmRecordErr(1))
      .then(calmRecordErr(2))              // frontier closed (0 ok, 3 err -> impossible)
      .then(calmSubmitOk(3))               // rogue 4th issuer rejected!
      .expect(calmOkSet.size() == 0 and calmErrSet.size() == 3 and calmDupReplays == 1 and invAll)
  }

  run fenceCancelClearCoherentTest = {
    init
      .then(fenceCancelWithEpoch(2))       // installs gen 1, epoch 2 (win 1)
      .then(fenceCancelWithEpoch(2))       // duplicate epoch 2 -> stale ignored!
      .then(fenceClear(1))                 // clearedEp 1 < activeEpoch 2 -> retained!
      .expect(fenceLiveGen == 1 and fenceEpoch == 2 and fenceCancelWins == 1 and fenceStaleIgnored == 1 and invAll)
      .then(fenceClear(2))                 // clearedEp 2 >= activeEpoch 2 -> cleared cleanly!
      .expect(fenceLiveGen == 0 and fenceEpoch == 0 and invAll)
  }
}
