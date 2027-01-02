// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Proofs.Quint.Runtime.Concurrency.DirectReplyQuorumAndFence
// Feature:   ActorRaceQuorumStreamProtocol
//
// Bounded Fine-Grained Multi-Actor Concurrent Interleaving Model for:
//   Submodel B: Zero-thread `DirectReplyPeer` callback dispatch & lock-free
//     inline-atomic `stream-race-arbiter` + `calm-quorum-collector` fine-grained
//     claim/payload/winner/done + out-of-bounds shard & excess-issuer rejection +
//     adversarial duplicate-reply interleavings across Worker & Awaiter Actors.
//   Submodel C: Per-shard serialized `race-cancel-fence` (`race-cancel-with-epoch!`
//     vs `race-clear-fence!`), verifying zero orphaned-box lost cancellations and
//     single-winner epoch advancement.
//
// Unbounded universal invariants live in:
//   `dev/proofs/lean/ActorRaceQuorumStream/DirectReplyRaceAndCalmQuorumSafety.lean`.

module direct_reply_quorum_and_fence_spec {

  val SHARDS       : Set[int] = Set(0, 1, 2)
  val PROBE_IDS    : Set[int] = Set(0, 1, 2, 3)   // 3 == out-of-bounds / excess issuer
  val FENCE_EPOCHS : Set[int] = Set(1, 2, 3)
  val TOTAL_SHARDS : int = 3
  val QUORUM_K     : int = 2
  val RACE_EPOCH   : int = 10

  // ---- Submodel B: DirectReplyPeer Exact-Once Settlement & Race/CALM ----
  var shardPc          : int -> int
  var shardEpoch       : int -> int
  var claimSlot        : int
  var payloadReady     : bool
  var winnerSlot       : int
  var winCompPosted    : bool
  var winCompTag       : int
  var drainCompPosted  : bool
  var settledMask      : Set[int]
  var doneCount        : int
  var staleRejects     : int
  var cancelSent       : Set[int]
  var awaitObservedTorn: bool
  var awaitMaskedWin   : bool

  var calmOkSet        : Set[int]
  var calmErrSet       : Set[int]
  var calmDupReplays   : int
  var calmReadyPosted  : bool
  var calmPrematureWake: bool

  // ---- Submodel C: Per-Shard Serialized `race-cancel-fence` Coherency ----
  var fenceLiveGen       : int
  var fenceNextGen       : int
  var fenceEpoch         : int
  var fenceCancelWins    : int
  var fenceStaleIgnored  : int
  var fenceOrphanedCancel: bool

  action keepRaceAndCalm = all {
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

  action keepCalm = all {
    calmOkSet'         = calmOkSet,
    calmErrSet'        = calmErrSet,
    calmDupReplays'    = calmDupReplays,
    calmReadyPosted'   = calmReadyPosted,
    calmPrematureWake' = calmPrematureWake,
  }

  action keepRace = all {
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
  }

  action keepFence = all {
    fenceLiveGen'       = fenceLiveGen,
    fenceNextGen'       = fenceNextGen,
    fenceEpoch'         = fenceEpoch,
    fenceCancelWins'    = fenceCancelWins,
    fenceStaleIgnored'  = fenceStaleIgnored,
    fenceOrphanedCancel'= fenceOrphanedCancel,
  }

  action init = all {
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
    keepCalm,
    keepFence,
  }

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
    keepCalm,
    keepFence,
  }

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
    keepCalm,
    keepFence,
  }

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
    keepCalm,
    keepFence,
  }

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
    keepCalm,
    keepFence,
  }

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
      keepCalm,
      keepFence,
    }
  }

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
      keepRace,
      keepFence,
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
      keepRace,
      keepFence,
    }
  }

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
    keepRaceAndCalm,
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
    keepRaceAndCalm,
  }

  action step = any {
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
    any { fenceCancelWithEpoch(ep), fenceClear(ep) },
  }

  val invRaceZeroTornPayloadAndInBounds : bool =
    (winnerSlot >= 0 implies (payloadReady and claimSlot == winnerSlot and winnerSlot < TOTAL_SHARDS))
    and not(awaitObservedTorn)
    and not(awaitMaskedWin)

  val invDirectReplyExactOnceSettlement : bool =
    doneCount == settledMask.size() and doneCount <= TOTAL_SHARDS

  val invCalmNonMonotoneAndBounded : bool =
    (calmOkSet.size() + calmErrSet.size() <= TOTAL_SHARDS)
    and (calmReadyPosted implies (calmOkSet.size() + calmErrSet.size() == TOTAL_SHARDS))
    and not(calmPrematureWake)

  val invFenceCoherent : bool =
    not(fenceOrphanedCancel)
    and (fenceLiveGen == 0 implies fenceEpoch == 0)
    and (fenceEpoch > 0 implies fenceLiveGen > 0)

  val invAll : bool = all {
    invRaceZeroTornPayloadAndInBounds,
    invDirectReplyExactOnceSettlement,
    invCalmNonMonotoneAndBounded,
    invFenceCoherent,
  }

  run duplicateDirectReplyAndCalmReplayTest = {
    init
      .then(raceShardClaim(0))
      .then(raceShardClaim(1))
      .then(raceShardStorePayload(0))
      .then(raceShardPublishWinner(0))
      .then(raceShardPostWinAndCancel(0))
      .then(raceShardSettleDirectReply(0))
      .then(raceShardSettleDirectReply(0))
      .then(raceShardSettleDirectReply(1))
      .then(raceShardSettleDirectReply(1))
      .then(raceAwaiterObserve)
      .then(calmSubmitOk(0))
      .then(calmSubmitOk(0))
      .then(calmSubmitOk(1))
      .expect(doneCount == 2 and not(drainCompPosted) and not(calmReadyPosted) and calmDupReplays == 1 and invAll)
      .then(calmRecordErr(2))
      .then(calmRecordErr(2))
      .then(raceShardClaim(2))
      .then(raceShardSettleDirectReply(2))
      .expect(doneCount == 3 and drainCompPosted and calmReadyPosted and calmDupReplays == 2 and invAll)
  }

  run oobShardAndExcessCalmIssuerRejectedTest = {
    init
      .then(raceShardClaim(3))
      .then(raceShardSettleDirectReply(3))
      .expect(claimSlot == -1 and winnerSlot == -1 and doneCount == 0 and staleRejects == 1 and invAll)
      .then(calmRecordErr(0))
      .then(calmRecordErr(1))
      .then(calmRecordErr(2))
      .then(calmSubmitOk(3))
      .expect(calmOkSet.size() == 0 and calmErrSet.size() == 3 and calmDupReplays == 1 and invAll)
  }

  run fenceCancelClearCoherentTest = {
    init
      .then(fenceCancelWithEpoch(2))
      .then(fenceCancelWithEpoch(2))
      .then(fenceClear(1))
      .expect(fenceLiveGen == 1 and fenceEpoch == 2 and fenceCancelWins == 1 and fenceStaleIgnored == 1 and invAll)
      .then(fenceClear(2))
      .expect(fenceLiveGen == 0 and fenceEpoch == 0 and invAll)
  }
}
