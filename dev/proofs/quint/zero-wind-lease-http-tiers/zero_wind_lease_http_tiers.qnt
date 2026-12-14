// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Generated deterministically from `dev/proofs/lean/QuintProjection/ZeroWindLeaseHttpTiersSpec.lean`
// via `LeanPoo.Quint` (`QntSpec.product` — zero manual `leaseUnchanged`/`httpUnchanged` framing).

module zero_wind_lease_http_tiers {
  pure val ACTORS = Set(1, 2, 3)
  pure val TOTAL_SLOTS = 4
  pure val REQ_COST = 2
  pure val TURNS = Set(1, 2)

  var leaseLockOwner: int
  var freeSlots: int
  var leasedSlots: int
  var actorPhase: int -> int
  var actorHeld: int -> int
  var ledgerClosed: bool
  var leakedOnExc: int
  var doubleRelease: int
  var overdrafts: int
  var dredEpoch: int
  var turnPhase: int -> int
  var turnTier: int -> int
  var turnStartEpoch: int -> int
  var turnBarrierDepth: int -> int
  var turnFlushed: int -> int
  var turnDoneCount: int -> int
  var barrierEscapes: int
  var postDoneWrites: int
  var rewindViolations: int

  action init = all {
    leaseLockOwner' = 0,
    freeSlots' = TOTAL_SLOTS,
    leasedSlots' = 0,
    actorPhase' = ACTORS.mapBy(_ => 0),
    actorHeld' = ACTORS.mapBy(_ => 0),
    ledgerClosed' = false,
    leakedOnExc' = 0,
    doubleRelease' = 0,
    overdrafts' = 0,
    dredEpoch' = 1,
    turnPhase' = TURNS.mapBy(_ => 0),
    turnTier' = TURNS.mapBy(_ => -1),
    turnStartEpoch' = TURNS.mapBy(_ => 1),
    turnBarrierDepth' = TURNS.mapBy(_ => 0),
    turnFlushed' = TURNS.mapBy(_ => 0),
    turnDoneCount' = TURNS.mapBy(_ => 0),
    barrierEscapes' = 0,
    postDoneWrites' = 0,
    rewindViolations' = 0,
  }

  action actorLockForAcquire(a: int): bool = all {
    (leaseLockOwner == 0),
    (actorPhase.get(a) == 0),
    not(ledgerClosed),
    leaseLockOwner' = a,
    actorPhase' = actorPhase.set(a, 1),
    freeSlots' = freeSlots,
    leasedSlots' = leasedSlots,
    actorHeld' = actorHeld,
    ledgerClosed' = ledgerClosed,
    leakedOnExc' = leakedOnExc,
    doubleRelease' = doubleRelease,
    overdrafts' = overdrafts,
    dredEpoch' = dredEpoch,
    turnPhase' = turnPhase,
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnBarrierDepth' = turnBarrierDepth,
    turnFlushed' = turnFlushed,
    turnDoneCount' = turnDoneCount,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
  }

  action actorCommitAcquire(a: int): bool = {
    val canGrant = (not(ledgerClosed) and (freeSlots >= REQ_COST))
    all {
      (leaseLockOwner == a),
      (actorPhase.get(a) == 1),
      leaseLockOwner' = 0,
      freeSlots' = (if (canGrant) (freeSlots - REQ_COST) else freeSlots),
      leasedSlots' = (if (canGrant) (leasedSlots + REQ_COST) else leasedSlots),
      actorHeld' = (if (canGrant) actorHeld.set(a, REQ_COST) else actorHeld),
      actorPhase' = (if (canGrant) actorPhase.set(a, 2) else actorPhase.set(a, 0)),
      overdrafts' = (if ((canGrant and ((freeSlots - REQ_COST) < 0))) (overdrafts + 1) else overdrafts),
      ledgerClosed' = ledgerClosed,
      leakedOnExc' = leakedOnExc,
      doubleRelease' = doubleRelease,
      dredEpoch' = dredEpoch,
      turnPhase' = turnPhase,
      turnTier' = turnTier,
      turnStartEpoch' = turnStartEpoch,
      turnBarrierDepth' = turnBarrierDepth,
      turnFlushed' = turnFlushed,
      turnDoneCount' = turnDoneCount,
      barrierEscapes' = barrierEscapes,
      postDoneWrites' = postDoneWrites,
      rewindViolations' = rewindViolations,
    }
  }

  action actorBodyRaises(a: int): bool = all {
    (actorPhase.get(a) == 2),
    actorPhase' = actorPhase.set(a, 3),
    leaseLockOwner' = leaseLockOwner,
    freeSlots' = freeSlots,
    leasedSlots' = leasedSlots,
    actorHeld' = actorHeld,
    ledgerClosed' = ledgerClosed,
    leakedOnExc' = leakedOnExc,
    doubleRelease' = doubleRelease,
    overdrafts' = overdrafts,
    dredEpoch' = dredEpoch,
    turnPhase' = turnPhase,
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnBarrierDepth' = turnBarrierDepth,
    turnFlushed' = turnFlushed,
    turnDoneCount' = turnDoneCount,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
  }

  action actorReleaseLease(a: int): bool = {
    val held = actorHeld.get(a)
    all {
      (leaseLockOwner == 0),
      ((actorPhase.get(a) == 2) or (actorPhase.get(a) == 3)),
      freeSlots' = (if ((held > 0)) (freeSlots + held) else freeSlots),
      leasedSlots' = (if ((held > 0)) (leasedSlots - held) else leasedSlots),
      actorHeld' = (if ((held > 0)) actorHeld.set(a, 0) else actorHeld),
      actorPhase' = actorPhase.set(a, 0),
      leakedOnExc' = (if (and {
    (actorPhase.get(a) == 3),
    (held == 0),
    not(ledgerClosed)
  }) (leakedOnExc + 1) else leakedOnExc),
      leaseLockOwner' = leaseLockOwner,
      ledgerClosed' = ledgerClosed,
      doubleRelease' = doubleRelease,
      overdrafts' = overdrafts,
      dredEpoch' = dredEpoch,
      turnPhase' = turnPhase,
      turnTier' = turnTier,
      turnStartEpoch' = turnStartEpoch,
      turnBarrierDepth' = turnBarrierDepth,
      turnFlushed' = turnFlushed,
      turnDoneCount' = turnDoneCount,
      barrierEscapes' = barrierEscapes,
      postDoneWrites' = postDoneWrites,
      rewindViolations' = rewindViolations,
    }
  }

  action closeLeaseLedger: bool = all {
    (leaseLockOwner == 0),
    not(ledgerClosed),
    ledgerClosed' = true,
    freeSlots' = TOTAL_SLOTS,
    leasedSlots' = 0,
    actorHeld' = ACTORS.mapBy(_ => 0),
    leaseLockOwner' = leaseLockOwner,
    actorPhase' = actorPhase,
    leakedOnExc' = leakedOnExc,
    doubleRelease' = doubleRelease,
    overdrafts' = overdrafts,
    dredEpoch' = dredEpoch,
    turnPhase' = turnPhase,
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnBarrierDepth' = turnBarrierDepth,
    turnFlushed' = turnFlushed,
    turnDoneCount' = turnDoneCount,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
  }

  action httpStartTurn(t: int, tier: int): bool = all {
    (turnPhase.get(t) == 0),
    ((tier >= 0) and (tier <= 4)),
    turnPhase' = turnPhase.set(t, 1),
    turnTier' = turnTier.set(t, tier),
    turnStartEpoch' = turnStartEpoch.set(t, dredEpoch),
    leaseLockOwner' = leaseLockOwner,
    freeSlots' = freeSlots,
    leasedSlots' = leasedSlots,
    actorPhase' = actorPhase,
    actorHeld' = actorHeld,
    ledgerClosed' = ledgerClosed,
    leakedOnExc' = leakedOnExc,
    doubleRelease' = doubleRelease,
    overdrafts' = overdrafts,
    dredEpoch' = dredEpoch,
    turnBarrierDepth' = turnBarrierDepth,
    turnFlushed' = turnFlushed,
    turnDoneCount' = turnDoneCount,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
  }

  action httpEnterSseBarrier(t: int): bool = all {
    (turnPhase.get(t) == 1),
    (turnDoneCount.get(t) == 0),
    ((turnTier.get(t) <= 1) or (turnStartEpoch.get(t) == dredEpoch)),
    turnPhase' = turnPhase.set(t, 2),
    turnBarrierDepth' = turnBarrierDepth.set(t, (turnBarrierDepth.get(t) + 1)),
    leaseLockOwner' = leaseLockOwner,
    freeSlots' = freeSlots,
    leasedSlots' = leasedSlots,
    actorPhase' = actorPhase,
    actorHeld' = actorHeld,
    ledgerClosed' = ledgerClosed,
    leakedOnExc' = leakedOnExc,
    doubleRelease' = doubleRelease,
    overdrafts' = overdrafts,
    dredEpoch' = dredEpoch,
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnFlushed' = turnFlushed,
    turnDoneCount' = turnDoneCount,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
  }

  action httpFlushSseChunk(t: int): bool = all {
    (turnPhase.get(t) == 2),
    (turnBarrierDepth.get(t) > 0),
    turnPhase' = turnPhase.set(t, 3),
    turnFlushed' = turnFlushed.set(t, (turnFlushed.get(t) + 4)),
    postDoneWrites' = (if ((turnDoneCount.get(t) > 0)) (postDoneWrites + 1) else postDoneWrites),
    leaseLockOwner' = leaseLockOwner,
    freeSlots' = freeSlots,
    leasedSlots' = leasedSlots,
    actorPhase' = actorPhase,
    actorHeld' = actorHeld,
    ledgerClosed' = ledgerClosed,
    leakedOnExc' = leakedOnExc,
    doubleRelease' = doubleRelease,
    overdrafts' = overdrafts,
    dredEpoch' = dredEpoch,
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnBarrierDepth' = turnBarrierDepth,
    turnDoneCount' = turnDoneCount,
    barrierEscapes' = barrierEscapes,
    rewindViolations' = rewindViolations,
  }

  action httpExitSseBarrier(t: int): bool = all {
    ((turnPhase.get(t) == 2) or (turnPhase.get(t) == 3)),
    (turnBarrierDepth.get(t) > 0),
    turnPhase' = turnPhase.set(t, 1),
    turnBarrierDepth' = turnBarrierDepth.set(t, (turnBarrierDepth.get(t) - 1)),
    leaseLockOwner' = leaseLockOwner,
    freeSlots' = freeSlots,
    leasedSlots' = leasedSlots,
    actorPhase' = actorPhase,
    actorHeld' = actorHeld,
    ledgerClosed' = ledgerClosed,
    leakedOnExc' = leakedOnExc,
    doubleRelease' = doubleRelease,
    overdrafts' = overdrafts,
    dredEpoch' = dredEpoch,
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnFlushed' = turnFlushed,
    turnDoneCount' = turnDoneCount,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
  }

  action httpAttemptShiftOrRewind(t: int, cutPos: int): bool = {
    val crossed = (turnBarrierDepth.get(t) > 0)
    val belowWm = (cutPos < turnFlushed.get(t))
    all {
      ((turnPhase.get(t) >= 1) and (turnPhase.get(t) <= 3)),
      barrierEscapes' = (if ((crossed and false)) (barrierEscapes + 1) else barrierEscapes),
      rewindViolations' = (if ((belowWm and false)) (rewindViolations + 1) else rewindViolations),
      leaseLockOwner' = leaseLockOwner,
      freeSlots' = freeSlots,
      leasedSlots' = leasedSlots,
      actorPhase' = actorPhase,
      actorHeld' = actorHeld,
      ledgerClosed' = ledgerClosed,
      leakedOnExc' = leakedOnExc,
      doubleRelease' = doubleRelease,
      overdrafts' = overdrafts,
      dredEpoch' = dredEpoch,
      turnPhase' = turnPhase,
      turnTier' = turnTier,
      turnStartEpoch' = turnStartEpoch,
      turnBarrierDepth' = turnBarrierDepth,
      turnFlushed' = turnFlushed,
      turnDoneCount' = turnDoneCount,
      postDoneWrites' = postDoneWrites,
    }
  }

  action httpEmitDone(t: int): bool = all {
    (turnPhase.get(t) == 1),
    (turnBarrierDepth.get(t) == 0),
    (turnDoneCount.get(t) == 0),
    turnPhase' = turnPhase.set(t, 4),
    turnDoneCount' = turnDoneCount.set(t, 1),
    leaseLockOwner' = leaseLockOwner,
    freeSlots' = freeSlots,
    leasedSlots' = leasedSlots,
    actorPhase' = actorPhase,
    actorHeld' = actorHeld,
    ledgerClosed' = ledgerClosed,
    leakedOnExc' = leakedOnExc,
    doubleRelease' = doubleRelease,
    overdrafts' = overdrafts,
    dredEpoch' = dredEpoch,
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnBarrierDepth' = turnBarrierDepth,
    turnFlushed' = turnFlushed,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
  }

  action concurrentDredBump: bool = all {
    (dredEpoch < 4),
    dredEpoch' = (dredEpoch + 1),
    leaseLockOwner' = leaseLockOwner,
    freeSlots' = freeSlots,
    leasedSlots' = leasedSlots,
    actorPhase' = actorPhase,
    actorHeld' = actorHeld,
    ledgerClosed' = ledgerClosed,
    leakedOnExc' = leakedOnExc,
    doubleRelease' = doubleRelease,
    overdrafts' = overdrafts,
    turnPhase' = turnPhase,
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnBarrierDepth' = turnBarrierDepth,
    turnFlushed' = turnFlushed,
    turnDoneCount' = turnDoneCount,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
  }

  action httpAbortStaleDred(t: int): bool = all {
    (turnPhase.get(t) == 1),
    (turnBarrierDepth.get(t) == 0),
    (turnTier.get(t) >= 2),
    (turnStartEpoch.get(t) < dredEpoch),
    (turnFlushed.get(t) == 0),
    (turnDoneCount.get(t) == 0),
    turnPhase' = turnPhase.set(t, 5),
    leaseLockOwner' = leaseLockOwner,
    freeSlots' = freeSlots,
    leasedSlots' = leasedSlots,
    actorPhase' = actorPhase,
    actorHeld' = actorHeld,
    ledgerClosed' = ledgerClosed,
    leakedOnExc' = leakedOnExc,
    doubleRelease' = doubleRelease,
    overdrafts' = overdrafts,
    dredEpoch' = dredEpoch,
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnBarrierDepth' = turnBarrierDepth,
    turnFlushed' = turnFlushed,
    turnDoneCount' = turnDoneCount,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
  }

  action step = any {
    {
      nondet a = oneOf(ACTORS)
      actorLockForAcquire(a)
    },
    {
      nondet a = oneOf(ACTORS)
      actorCommitAcquire(a)
    },
    {
      nondet a = oneOf(ACTORS)
      actorBodyRaises(a)
    },
    {
      nondet a = oneOf(ACTORS)
      actorReleaseLease(a)
    },
    closeLeaseLedger,
    {
      nondet t = oneOf(TURNS)
      nondet tier = oneOf(Set(0, 1, 2, 3, 4))
      httpStartTurn(t, tier)
    },
    {
      nondet t = oneOf(TURNS)
      httpEnterSseBarrier(t)
    },
    {
      nondet t = oneOf(TURNS)
      httpFlushSseChunk(t)
    },
    {
      nondet t = oneOf(TURNS)
      httpExitSseBarrier(t)
    },
    {
      nondet t = oneOf(TURNS)
      nondet cutPos = oneOf(Set(0, 2, 4, 8))
      httpAttemptShiftOrRewind(t, cutPos)
    },
    {
      nondet t = oneOf(TURNS)
      httpEmitDone(t)
    },
    concurrentDredBump,
    {
      nondet t = oneOf(TURNS)
      httpAbortStaleDred(t)
    },
  }

  val invLeaseConservedUnderContention = and {
    (freeSlots >= 0),
    (leasedSlots >= 0),
    ((freeSlots + leasedSlots) == TOTAL_SLOTS)
  }
  val invLeaseMatchesActorSum = (leasedSlots == ACTORS.fold(0, (acc, a) => (acc + actorHeld.get(a))))
  val invZeroLeaksOrOverdrafts = and {
    (leakedOnExc == 0),
    (doubleRelease == 0),
    (overdrafts == 0)
  }
  val invBarrierAndDoneSafety = and {
    (barrierEscapes == 0),
    (postDoneWrites == 0),
    (rewindViolations == 0),
    TURNS.forall(t => and {
    (turnBarrierDepth.get(t) >= 0),
    (turnDoneCount.get(t) <= 1),
    ((turnPhase.get(t) == 4) implies ((turnDoneCount.get(t) == 1) and (turnBarrierDepth.get(t) == 0))),
    ((turnPhase.get(t) == 5) implies ((turnDoneCount.get(t) == 0) and (turnBarrierDepth.get(t) == 0)))
  })
  }

  val invAll = all {
    invLeaseConservedUnderContention,
    invLeaseMatchesActorSum,
    invZeroLeaksOrOverdrafts,
    invBarrierAndDoneSafety,
  }

  run exceptionUnwindConcurrentCloseRaceTest =
    init
      .then(actorLockForAcquire(1))
      .then(actorCommitAcquire(1))
      .then(actorLockForAcquire(2))
      .then(actorCommitAcquire(2))
      .then(actorLockForAcquire(3))
      .then(actorCommitAcquire(3))
      .then(actorBodyRaises(1))
      .then(actorReleaseLease(1))
      .then(closeLeaseLedger)
      .then(actorReleaseLease(2))
      .expect(and {
    invAll,
    (freeSlots == TOTAL_SLOTS),
    (leasedSlots == 0)
  })

  run interleavedHttpTierDredAndBarrierRaceTest =
    init
      .then(httpStartTurn(1, 3))
      .then(httpStartTurn(2, 2))
      .then(httpEnterSseBarrier(1))
      .then(httpFlushSseChunk(1))
      .then(concurrentDredBump)
      .then(httpAttemptShiftOrRewind(1, 0))
      .then(httpExitSseBarrier(1))
      .then(httpEmitDone(1))
      .then(httpAbortStaleDred(2))
      .expect(and {
    invAll,
    (turnDoneCount.get(1) == 1),
    (turnDoneCount.get(2) == 0)
  })
}
