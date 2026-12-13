// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Runtime.Concurrency
// Feature:   ActorRaceQuorumStreamProtocolNegativeMutants
//
// Surgical single-fault negative mutant suite for `actor_race_quorum_stream_spec.qnt`.
// Every module injects EXACTLY ONE protocol defect and MUST fail its target
// invariant (`[violation]` under `quint run`), proving all 8 positive invariants
// are non-vacuous and catch real concurrency and boundary bugs before Scheme edits.

// Mutant 1: C1 unwind clears SLEEPING(g) -> IDLE WITHOUT posting Completion g,
// stranding concurrent piggybacking Consumer C2 in permanent deadlock.
module neg_piggyback_unwind_no_post_deadlock {
  var wakeSlotMode : int
  var wakeSlotGen  : int
  var nextCompGen  : int
  var compPosted   : int -> bool
  var consPc       : int
  var consGen      : int
  var cons2Pc      : int
  var cons2Gen     : int

  action init = all {
    wakeSlotMode' = 0,
    wakeSlotGen'  = 0,
    nextCompGen'  = 1,
    compPosted'   = Map(1 -> false, 2 -> false, 3 -> false, 4 -> false),
    consPc'       = 0,
    consGen'      = 0,
    cons2Pc'      = 0,
    cons2Gen'     = 0,
  }

  action step = any {
    all {
      consPc == 0,
      wakeSlotMode == 0,
      nextCompGen <= 4,
      wakeSlotMode' = 2,
      wakeSlotGen'  = nextCompGen,
      nextCompGen'  = nextCompGen + 1,
      consPc'       = 2,
      consGen'      = nextCompGen,
      compPosted'   = compPosted,
      cons2Pc'      = cons2Pc,
      cons2Gen'     = cons2Gen,
    },
    all {
      cons2Pc == 0,
      wakeSlotMode == 2,
      cons2Pc'      = 1,
      cons2Gen'     = wakeSlotGen,
      wakeSlotMode' = wakeSlotMode,
      wakeSlotGen'  = wakeSlotGen,
      nextCompGen'  = nextCompGen,
      compPosted'   = compPosted,
      consPc'       = consPc,
      consGen'      = consGen,
    },
    // FAULT: C1 unwinds SLEEPING(consGen) -> IDLE WITHOUT posting compPosted[consGen]!
    all {
      consPc == 2,
      wakeSlotMode == 2,
      wakeSlotGen == consGen,
      wakeSlotMode' = 0,
      wakeSlotGen'  = 0,
      compPosted'   = compPosted,
      consPc'       = 0,
      consGen'      = 0,
      nextCompGen'  = nextCompGen,
      cons2Pc'      = cons2Pc,
      cons2Gen'     = cons2Gen,
    },
  }

  val invNoPiggybackOrphanDeadlock : bool =
    (cons2Pc == 1) implies
      (compPosted.get(cons2Gen) or (wakeSlotMode == 2 and wakeSlotGen == cons2Gen))
}

// Mutant 2: Producer enqueues item without checking wakeSlot -> Dekker lost wake!
module neg_dekker_producer_skips_wake {
  var wakeSlotMode : int
  var wakeSlotGen  : int
  var compPosted   : int -> bool
  var queuedItems  : int
  var consPc       : int
  var consGen      : int

  action init = all {
    wakeSlotMode' = 0,
    wakeSlotGen'  = 0,
    compPosted'   = Map(1 -> false, 2 -> false),
    queuedItems'  = 0,
    consPc'       = 0,
    consGen'      = 0,
  }

  action step = any {
    all {
      consPc == 0,
      queuedItems == 0,
      wakeSlotMode' = 2,
      wakeSlotGen'  = 1,
      consPc'       = 2,
      consGen'      = 1,
      compPosted'   = compPosted,
      queuedItems'  = queuedItems,
    },
    // FAULT: Producer enqueues item directly without scanning/posting wakeSlot!
    all {
      queuedItems < 4,
      queuedItems'  = queuedItems + 1,
      wakeSlotMode' = wakeSlotMode,
      wakeSlotGen'  = wakeSlotGen,
      compPosted'   = compPosted,
      consPc'       = consPc,
      consGen'      = consGen,
    },
  }

  val invNoLostWakeDekker : bool =
    (consPc == 2 and queuedItems > 0) implies compPosted.get(consGen)
}

// Mutant 3: Producer posts Completion without CAS-stealing SLEEPING(g) -> IDLE (thundering herd)!
module neg_broker_double_post_thundering_herd {
  val PRODUCERS : Set[int] = Set(1, 2)
  var wakeSlotMode  : int
  var wakeSlotGen   : int
  var compPostCount : int -> int
  var prodPc        : int -> int

  action init = all {
    wakeSlotMode'  = 2,
    wakeSlotGen'   = 1,
    compPostCount' = Map(1 -> 0),
    prodPc'        = Map(1 -> 0, 2 -> 0),
  }

  action step = {
    nondet p = oneOf(PRODUCERS)
    all {
      prodPc.get(p) == 0,
      wakeSlotMode == 2,
      // FAULT: posts Completion 1 WITHOUT CAS-stealing wakeSlotMode -> 0!
      compPostCount' = compPostCount.set(1, compPostCount.get(1) + 1),
      prodPc'        = prodPc.set(p, 1),
      wakeSlotMode'  = wakeSlotMode,
      wakeSlotGen'   = wakeSlotGen,
    }
  }

  val invSingleWinnerWakePost : bool =
    compPostCount.get(1) <= 1
}

// Mutant 4: Race shard publishes winnerSlot BEFORE payloadReady = true (torn payload)!
module neg_race_publish_winner_before_payload {
  var claimSlot    : int
  var payloadReady : bool
  var winnerSlot   : int

  action init = all {
    claimSlot'    = -1,
    payloadReady' = false,
    winnerSlot'   = -1,
  }

  action step = any {
    all {
      claimSlot == -1,
      claimSlot'    = 0,
      payloadReady' = false,
      winnerSlot'   = -1,
    },
    // FAULT: publishes winnerSlot before setting payloadReady = true!
    all {
      claimSlot == 0,
      winnerSlot == -1,
      claimSlot'    = 0,
      payloadReady' = false,
      winnerSlot'   = 0,
    },
  }

  val invRaceZeroTornPayloadAndInBounds : bool =
    winnerSlot >= 0 implies (payloadReady and claimSlot == winnerSlot and winnerSlot < 3)
}

// Mutant 5: Race arbiter omits shardIdx < TOTAL_SHARDS guard -> out-of-bounds winner!
module neg_race_oob_propose_accepted {
  val TOTAL_SHARDS : int = 3
  var claimSlot    : int
  var payloadReady : bool
  var winnerSlot   : int

  action init = all {
    claimSlot'    = -1,
    payloadReady' = false,
    winnerSlot'   = -1,
  }

  action step = all {
    claimSlot == -1,
    // FAULT: accepts shardIdx == TOTAL_SHARDS (3) without upper-bound guard!
    claimSlot'    = 3,
    payloadReady' = true,
    winnerSlot'   = 3,
  }

  val invRaceZeroTornPayloadAndInBounds : bool =
    winnerSlot >= 0 implies (payloadReady and claimSlot == winnerSlot and winnerSlot < TOTAL_SHARDS)
}

// Mutant 6: DirectReplyPeer settle omits exact-once mask -> duplicate reply double-counts!
module neg_race_dup_direct_reply_double_counts {
  val TOTAL_SHARDS : int = 3
  var settledMask : Set[int]
  var doneCount   : int

  action init = all {
    settledMask' = Set(),
    doneCount'   = 0,
  }

  action step = all {
    doneCount < 5,
    // FAULT: increments doneCount even when shard 0 is already in settledMask!
    settledMask' = settledMask.union(Set(0)),
    doneCount'   = doneCount + 1,
  }

  val invDirectReplyExactOnceSettlement : bool =
    doneCount == settledMask.size() and doneCount <= TOTAL_SHARDS
}

// Mutant 7: Non-monotone CALM collector wakes early at k=2 before all 3 shards settle!
module neg_calm_nonmonotone_premature_wake {
  val TOTAL_SHARDS : int = 3
  val QUORUM_K     : int = 2
  var calmOkSet       : Set[int]
  var calmErrSet      : Set[int]
  var calmReadyPosted : bool

  action init = all {
    calmOkSet'       = Set(),
    calmErrSet'      = Set(),
    calmReadyPosted' = false,
  }

  action step = {
    nondet s = oneOf(Set(0, 1, 2))
    val nextOk = calmOkSet.union(Set(s))
    all {
      not(calmOkSet.contains(s)),
      calmOkSet'       = nextOk,
      calmErrSet'      = calmErrSet,
      // FAULT: uses monotone early-wake (size >= QUORUM_K) on a non-monotone collector!
      calmReadyPosted' = (calmReadyPosted or nextOk.size() >= QUORUM_K),
    }
  }

  val invCalmNonMonotoneAndBounded : bool =
    (calmOkSet.size() + calmErrSet.size() <= TOTAL_SHARDS)
    and (calmReadyPosted implies (calmOkSet.size() + calmErrSet.size() == TOTAL_SHARDS))
}

// Mutant 8: CALM collector accepts rogue 4th issuer beyond TOTAL_SHARDS -> frontier overflow!
module neg_calm_excess_issuer_overflow {
  val TOTAL_SHARDS : int = 3
  var calmOkSet  : Set[int]
  var calmErrSet : Set[int]

  action init = all {
    calmOkSet'  = Set(),
    calmErrSet' = Set(),
  }

  action step = {
    nondet s = oneOf(Set(0, 1, 2, 3))
    all {
      not(calmOkSet.contains(s)),
      not(calmErrSet.contains(s)),
      // FAULT: omits settled < TOTAL_SHARDS guard, accepting 4th issuer s=3!
      calmOkSet'  = calmOkSet.union(Set(s)),
      calmErrSet' = calmErrSet,
    }
  }

  val invCalmNonMonotoneAndBounded : bool =
    calmOkSet.size() + calmErrSet.size() <= TOTAL_SHARDS
}

// Mutant 9: Unserialized `race-cancel-with-epoch!` fetches box before `race-clear-fence!`
// deletes it, then updates the orphaned box -> lost cancellation!
module neg_fence_clear_orphans_concurrent_cancel {
  var fenceLiveGen        : int
  var fenceEpoch          : int
  var cancelerPc          : int   // 0 = idle, 1 = fetched liveGen=1 outside lock
  var cancelerBoxGen      : int
  var fenceOrphanedCancel : bool

  action init = all {
    fenceLiveGen'        = 1,
    fenceEpoch'          = 0,
    cancelerPc'          = 0,
    cancelerBoxGen'      = 0,
    fenceOrphanedCancel' = false,
  }

  action step = any {
    // Step 1: Canceler fetches live box gen 1 OUTSIDE shard gate
    all {
      cancelerPc == 0,
      fenceLiveGen > 0,
      cancelerPc'          = 1,
      cancelerBoxGen'      = fenceLiveGen,
      fenceLiveGen'        = fenceLiveGen,
      fenceEpoch'          = fenceEpoch,
      fenceOrphanedCancel' = fenceOrphanedCancel,
    },
    // Step 2: Clearer deletes live box gen 1 under shard gate while fenceEpoch == 0 <= 10
    all {
      fenceLiveGen > 0,
      fenceEpoch <= 10,
      fenceLiveGen'        = 0,
      fenceEpoch'          = 0,
      cancelerPc'          = cancelerPc,
      cancelerBoxGen'      = cancelerBoxGen,
      fenceOrphanedCancel' = fenceOrphanedCancel,
    },
    // Step 3 (FAULT): Canceler writes epoch=5 to orphaned box gen 1 after deletion!
    all {
      cancelerPc == 1,
      cancelerPc'          = 0,
      cancelerBoxGen'      = 0,
      fenceLiveGen'        = fenceLiveGen,
      fenceEpoch'          = if (fenceLiveGen == cancelerBoxGen) 5 else fenceEpoch,
      fenceOrphanedCancel' = (fenceOrphanedCancel or (fenceLiveGen != cancelerBoxGen)),
    },
  }

  val invFenceCoherent : bool =
    not(fenceOrphanedCancel)
    and (fenceLiveGen == 0 implies fenceEpoch == 0)
    and (fenceEpoch > 0 implies fenceLiveGen > 0)
}
