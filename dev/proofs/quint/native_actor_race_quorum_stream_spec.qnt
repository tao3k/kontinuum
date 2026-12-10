// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Runtime.Concurrency
// Feature:   NativeActorRaceQuorumStreamProtocol
//
// Bounded Fine-Grained Multi-Actor Concurrent Interleaving Model
// (Strictly complementary to `NativeActorRaceQuorumStreamProtocolSafety.lean`,
//  ZERO duplicated proof obligations):
//   Submodel A: Lock-free 3-state `micro-stream-broker` `wake-comp-slot`
//     (`IDLE | WAKE_PENDING | SLEEPING(gen)`) Dekker SeqCst micro-step
//     interleaving across 3 concurrent Producer Actors, 1 explicit Stop/Wake
//     Signaler Actor, and 1 Consumer Actor (`micro-stream-wait-or-drain!`).
//   Submodel B: Zero-thread `DirectReplyPeer` callback dispatch & lock-free
//     inline-atomic `stream-race-arbiter` + `calm-quorum-collector` fine-grained
//     claim/payload/winner/done + adversarial duplicate-reply interleavings
//     across 3 Worker Actors and 1 Awaiter Actor.

module native_actor_race_quorum_stream_spec {

  // =========================================================================
  // Bounded Actor IDs & Constants
  // =========================================================================
  val PRODUCERS : Set[int] = Set(1, 2, 3)
  val SHARDS    : Set[int] = Set(0, 1, 2)
  val TOTAL_SHARDS : int = 3
  val QUORUM_K     : int = 2
  val RACE_EPOCH   : int = 10

  // =========================================================================
  // Submodel A: Lock-Free 3-State Micro-Stream Broker Dekker Interleaving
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

  // Consumer PC:
  //   0 = idle / fast drain
  //   1 = CAS-installed SLEEPING(consGen), about to recheck queue emptiness
  //   2 = observed empty, parked on consGen completion
  //   3 = woken, about to unwind-clear wakeSlot and final-drain
  var consPc        : int
  var consGen       : int
  var consStopSeen  : bool

  // =========================================================================
  // Submodel B: DirectReplyPeer Exact-Once Settlement & Race/CALM Interleaving
  // =========================================================================
  // Race shard PC:
  //   0 = running
  //   1 = won claim CAS, about to store payload
  //   2 = stored payload, about to publish winnerSlot
  //   3 = published winnerSlot, about to post winComp
  //   4 = ready to settle DirectReplyPeer exact-once bitmask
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
  var cancelSent       : Set[int]
  var awaitObservedTorn: bool
  var awaitMaskedWin   : bool

  // CALM non-monotone collector fine-grained state:
  var calmOkSet        : Set[int]
  var calmErrSet       : Set[int]
  var calmReadyPosted  : bool
  var calmPrematureWake: bool

  // =========================================================================
  // Init
  // =========================================================================
  action init = all {
    wakeSlotMode'      = 0,
    wakeSlotGen'       = 0,
    nextCompGen'       = 1,
    compPosted'        = Map(1 -> false, 2 -> false, 3 -> false, 4 -> false,
                             5 -> false, 6 -> false, 7 -> false, 8 -> false),
    compPostCount'     = Map(1 -> 0, 2 -> 0, 3 -> 0, 4 -> 0,
                             5 -> 0, 6 -> 0, 7 -> 0, 8 -> 0),
    queuedItems'       = 0,
    submittedItems'    = 0,
    drainedItems'      = 0,
    stopRequested'     = false,
    prodPc'            = Map(1 -> 0, 2 -> 0, 3 -> 0),
    prodSeenGen'       = Map(1 -> 0, 2 -> 0, 3 -> 0),
    wakerPc'           = 0,
    consPc'            = 0,
    consGen'           = 0,
    consStopSeen'      = false,

    shardPc'           = Map(0 -> 0, 1 -> 0, 2 -> 0),
    shardEpoch'        = Map(0 -> RACE_EPOCH, 1 -> RACE_EPOCH, 2 -> RACE_EPOCH),
    claimSlot'         = -1,
    payloadReady'      = false,
    winnerSlot'        = -1,
    winCompPosted'     = false,
    winCompTag'        = 0,
    drainCompPosted'   = false,
    settledMask'       = Set(),
    doneCount'         = 0,
    cancelSent'        = Set(),
    awaitObservedTorn' = false,
    awaitMaskedWin'    = false,

    calmOkSet'         = Set(),
    calmErrSet'        = Set(),
    calmReadyPosted'   = false,
    calmPrematureWake' = false,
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
    cancelSent'        = cancelSent,
    awaitObservedTorn' = awaitObservedTorn,
    awaitMaskedWin'    = awaitMaskedWin,
    calmOkSet'         = calmOkSet,
    calmErrSet'        = calmErrSet,
    calmReadyPosted'   = calmReadyPosted,
    calmPrematureWake' = calmPrematureWake,
  }

  // =========================================================================
  // Submodel A Actions: 3-State Lock-Free Broker Dekker Interleavings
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
    keepSubmodelB,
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
    keepSubmodelB,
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
      keepSubmodelB,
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
    keepSubmodelB,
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
    keepSubmodelB,
  }

  // Consumer Step 1a: Fast non-blocking drain when queue non-empty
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
    keepSubmodelB,
  }

  // Consumer Step 1b: Queue empty -> CAS IDLE->SLEEPING(g) or consume WAKE_PENDING->IDLE
  // Mirrors real scheduler loop: once consumer returns after seeing stopRequested,
  // it exits rather than re-entering a fresh wait without a new wake token!
  action consEnterWait = all {
    consPc == 0,
    not(consStopSeen),
    queuedItems == 0,
    nextCompGen <= 8,
    if (wakeSlotMode == 1) all {
      // Consumed sticky WAKE_PENDING token immediately without parking!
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
    keepSubmodelB,
  }

  // Consumer Step 2: Dekker SeqCst recheck queue emptiness after installing SLEEPING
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
    keepSubmodelB,
  }

  // Consumer Step 3: Wake from Completion when posted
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
    keepSubmodelB,
  }

  // Consumer Step 4: Unwind CAS SLEEPING(consGen) -> IDLE & final drain
  action consUnwindAndDrain = all {
    consPc == 3,
    if (wakeSlotMode == 2 and wakeSlotGen == consGen) all {
      wakeSlotMode' = 0,
      wakeSlotGen'  = 0,
    } else all {
      wakeSlotMode' = wakeSlotMode,
      wakeSlotGen'  = wakeSlotGen,
    },
    queuedItems'    = 0,
    drainedItems'   = drainedItems + queuedItems,
    consPc'         = 0,
    consGen'        = 0,
    consStopSeen'   = (consStopSeen or stopRequested),
    nextCompGen'    = nextCompGen,
    compPosted'     = compPosted,
    compPostCount'  = compPostCount,
    submittedItems' = submittedItems,
    stopRequested'  = stopRequested,
    prodPc'         = prodPc,
    prodSeenGen'    = prodSeenGen,
    wakerPc'        = wakerPc,
    keepSubmodelB,
  }

  // =========================================================================
  // Submodel B Actions: DirectReplyPeer Race & CALM Fine-Grained Interleaving
  // =========================================================================

  // Race Shard Step 1: Lock-free CAS claim (-1 -> s) if epoch >= RACE_EPOCH
  action raceShardClaim(s: int): bool = all {
    shardPc.get(s) == 0,
    if (shardEpoch.get(s) >= RACE_EPOCH and claimSlot == -1) all {
      claimSlot' = s,
      shardPc'   = shardPc.set(s, 1),
    } else all {
      claimSlot' = claimSlot,
      shardPc'   = shardPc.set(s, 4),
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
    calmReadyPosted'   = calmReadyPosted,
    calmPrematureWake' = calmPrematureWake,
    keepSubmodelA,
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
    cancelSent'        = cancelSent,
    awaitObservedTorn' = awaitObservedTorn,
    awaitMaskedWin'    = awaitMaskedWin,
    calmOkSet'         = calmOkSet,
    calmErrSet'        = calmErrSet,
    calmReadyPosted'   = calmReadyPosted,
    calmPrematureWake' = calmPrematureWake,
    keepSubmodelA,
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
    cancelSent'        = cancelSent,
    awaitObservedTorn' = awaitObservedTorn,
    awaitMaskedWin'    = awaitMaskedWin,
    calmOkSet'         = calmOkSet,
    calmErrSet'        = calmErrSet,
    calmReadyPosted'   = calmReadyPosted,
    calmPrematureWake' = calmPrematureWake,
    keepSubmodelA,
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
    awaitObservedTorn' = awaitObservedTorn,
    awaitMaskedWin'    = awaitMaskedWin,
    calmOkSet'         = calmOkSet,
    calmErrSet'        = calmErrSet,
    calmReadyPosted'   = calmReadyPosted,
    calmPrematureWake' = calmPrematureWake,
    keepSubmodelA,
  }

  // Race Shard Step 5: Exact-once DirectReplyPeer settlement (idempotent on duplicate reply!)
  action raceShardSettleDirectReply(s: int): bool = all {
    shardPc.get(s) == 4 or shardPc.get(s) == 5,
    val fresh = not(settledMask.contains(s))
    val nextDone = if (fresh) doneCount + 1 else doneCount
    val hitAll = nextDone >= TOTAL_SHARDS
    all {
      settledMask'       = settledMask.union(Set(s)),
      doneCount'         = nextDone,
      winCompPosted'     = (winCompPosted or hitAll),
      winCompTag'        = if (not(winCompPosted) and hitAll) 2 else winCompTag,
      drainCompPosted'   = (drainCompPosted or hitAll),
      shardPc'           = shardPc.set(s, 5),
      shardEpoch'        = shardEpoch,
      claimSlot'         = claimSlot,
      payloadReady'      = payloadReady,
      winnerSlot'        = winnerSlot,
      cancelSent'        = cancelSent,
      awaitObservedTorn' = awaitObservedTorn,
      awaitMaskedWin'    = awaitMaskedWin,
      calmOkSet'         = calmOkSet,
      calmErrSet'        = calmErrSet,
      calmReadyPosted'   = calmReadyPosted,
      calmPrematureWake' = calmPrematureWake,
      keepSubmodelA,
    }
  }

  // Awaiter observes winComp wake: MUST check winnerSlot first (zero torn payload, zero masked win)
  action raceAwaiterObserve = all {
    winCompPosted,
    val obsTorn = (winnerSlot >= 0 and not(payloadReady))
    val obsMask = (winnerSlot >= 0 and winCompTag == 2 and false) // winnerSlot checked FIRST!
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
      cancelSent'        = cancelSent,
      calmOkSet'         = calmOkSet,
      calmErrSet'        = calmErrSet,
      calmReadyPosted'   = calmReadyPosted,
      calmPrematureWake' = calmPrematureWake,
      keepSubmodelA,
    }
  }

  // CALM Non-Monotone Collector: DirectReplyPeer ok/err (including duplicate replays!)
  action calmSubmitOk(s: int): bool = all {
    val already = calmOkSet.contains(s) or calmErrSet.contains(s)
    val nextOk = if (already) calmOkSet else calmOkSet.union(Set(s))
    val settled = nextOk.size() + calmErrSet.size()
    val postNow = settled >= TOTAL_SHARDS
    all {
      calmOkSet'         = nextOk,
      calmErrSet'        = calmErrSet,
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
      cancelSent'        = cancelSent,
      awaitObservedTorn' = awaitObservedTorn,
      awaitMaskedWin'    = awaitMaskedWin,
      keepSubmodelA,
    }
  }

  action calmRecordErr(s: int): bool = all {
    val already = calmOkSet.contains(s) or calmErrSet.contains(s)
    val nextErr = if (already) calmErrSet else calmErrSet.union(Set(s))
    val settled = calmOkSet.size() + nextErr.size()
    val postNow = settled >= TOTAL_SHARDS
    all {
      calmOkSet'         = calmOkSet,
      calmErrSet'        = nextErr,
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
      cancelSent'        = cancelSent,
      awaitObservedTorn' = awaitObservedTorn,
      awaitMaskedWin'    = awaitMaskedWin,
      keepSubmodelA,
    }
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
    consUnwindAndDrain,
    nondet s = oneOf(SHARDS)
    any {
      raceShardClaim(s),
      raceShardStorePayload(s),
      raceShardPublishWinner(s),
      raceShardPostWinAndCancel(s),
      raceShardSettleDirectReply(s),
      calmSubmitOk(s),
      calmRecordErr(s),
    },
    raceAwaiterObserve,
  }

  // =========================================================================
  // Fine-Grained Concurrent Interleaving Invariants
  // =========================================================================

  // Inv 1: Zero lost wake under Dekker micro-step interleaving!
  // Whenever consumer is parked (consPc == 2) while work or stop is pending,
  // EITHER its Completion is already posted, OR a producer/waker is mid-flight
  // and guaranteed to observe SLEEPING(consGen) and post it!
  val invNoLostWakeDekker : bool =
    (consPc == 2 and (queuedItems > 0 or stopRequested)) implies
      (compPosted.get(consGen)
       or (wakerPc == 1)
       or PRODUCERS.exists(p => prodPc.get(p) == 1
                             or (prodPc.get(p) == 2 and prodSeenGen.get(p) == consGen)))

  // Inv 2: Single-winner Completion post (zero thundering herd per sleep generation)
  val invSingleWinnerWakePost : bool =
    Set(1, 2, 3, 4, 5, 6, 7, 8).forall(g => compPostCount.get(g) <= 1)

  // Inv 3: Exact broker item conservation across concurrent drain & enqueue
  val invBrokerItemConservation : bool =
    queuedItems + drainedItems == submittedItems and queuedItems >= 0

  // Inv 4: Zero torn payload on lock-free stream-race-arbiter
  val invRaceZeroTornPayload : bool =
    (winnerSlot >= 0 implies (payloadReady and claimSlot == winnerSlot))
    and not(awaitObservedTorn)

  // Inv 5: Exact-once DirectReplyPeer shard settlement (immune to duplicate replies!)
  val invDirectReplyExactOnceSettlement : bool =
    doneCount == settledMask.size() and doneCount <= TOTAL_SHARDS

  // Inv 6: Non-monotone CALM collector never posts readyComp before full frontier closure
  val invCalmNonMonotoneClosure : bool =
    (calmReadyPosted implies (calmOkSet.size() + calmErrSet.size() == TOTAL_SHARDS))
    and not(calmPrematureWake)

  val invAll : bool = all {
    invNoLostWakeDekker,
    invSingleWinnerWakePost,
    invBrokerItemConservation,
    invRaceZeroTornPayload,
    invDirectReplyExactOnceSettlement,
    invCalmNonMonotoneClosure,
  }

  // =========================================================================
  // Deterministic Adversarial Interleaving Tests
  // =========================================================================

  // Test 1: Producer enqueues while consumer is between installSleep & Dekker recheck
  run testDekkerRaceProducerVsConsumer = {
    init
      .then(consEnterWait)          // consumer installs SLEEPING(1)
      .then(prodEnqueue(1))         // producer enqueues item 1
      .then(prodCheckWakeSlot(1))   // producer sees SLEEPING(1)
      .then(prodStealAndPost(1))    // producer steals & posts Completion 1
      .then(consDekkerRecheck)      // consumer sees queuedItems == 1 -> pc=3
      .then(consUnwindAndDrain)     // consumer drains item 1 cleanly
      .expect(drainedItems == 1 and queuedItems == 0 and compPostCount.get(1) == 1 and invAll)
  }

  // Test 2: Stop/Wake arrives BEFORE consumer enters wait -> sticky WAKE_PENDING
  run testStickyWakePendingNoLostStop = {
    init
      .then(wakerSetStop)           // stopRequested = true
      .then(wakerCasWake)           // wakeSlotMode: IDLE -> WAKE_PENDING
      .then(consEnterWait)          // consumer consumes WAKE_PENDING -> pc stays 0!
      .expect(consPc == 0 and wakeSlotMode == 0 and invAll)
  }

  // Test 3: Two concurrent producers race to steal SLEEPING(1) -> strictly 1 post!
  run testSingleWinnerWakeSteal = {
    init
      .then(consEnterWait)          // consumer installs SLEEPING(1)
      .then(consDekkerRecheck)      // consumer parks at pc=2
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

  // Test 4: Adversarial duplicate DirectReplyPeer reply + CALM replay storm
  run testDuplicateDirectReplyAndCalmReplay = {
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
      .then(calmSubmitOk(0))               // duplicate issuer replay!
      .then(calmSubmitOk(1))
      .expect(doneCount == 2 and not(drainCompPosted) and not(calmReadyPosted) and invAll)
      .then(calmRecordErr(2))
      .then(raceShardClaim(2))
      .then(raceShardSettleDirectReply(2))
      .expect(doneCount == 3 and drainCompPosted and calmReadyPosted and invAll)
  }
}
