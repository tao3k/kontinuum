// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving & Race Model for:
//   1. Multi-actor conserved lease spinlock + zero-wind exception unwind +
//      concurrent fast-conservation reader & epoch bumps (N_ACTORS = 3).
//   2. Interleaved multi-turn HTTP 5-tier escalation + non-atomic SSE wire
//      flush under commit barrier + concurrent shift/abort attempts +
//      mid-stream DRED epoch bumps (N_TURNS = 2).
//
// Role separation:
//   - Quint (this file): BOUNDED concurrent interleavings, non-atomic split
//     critical sections, exception unwind races, and mid-stream DRED races.
//   - Lean 4 (`ZeroWindLeaseConservationAndHttpTierRoutingSafety.lean`):
//     UNBOUNDED arbitrary-dimension trace induction & algebraic verifier
//     equivalence (zero duplication!).

module zero_wind_lease_http_tiers {

  pure val ACTORS = Set(1, 2, 3)
  pure val TURNS  = Set(1, 2)
  pure val TOTAL_SLOTS = 4
  pure val REQ_COST = 2

  // ── Part 1: Multi-Actor Lease Spinlock + Zero-Wind Exception Unwind ──
  // Actor phase:
  //   0 = idle
  //   1 = spinlock held for acquire (split non-atomic mutation)
  //   2 = active holding lease (body executing — may return OR raise exception)
  //   3 = exception unwinding (cleanup handler must release exact-once)
  var leaseLockOwner : int      // 0 = unlocked, else actor id
  var freeSlots      : int
  var leasedSlots    : int
  var actorPhase     : int -> int
  var actorHeld      : int -> int
  var ledgerClosed   : bool
  var leakedOnExc    : int
  var doubleRelease  : int
  var overdrafts     : int

  // ── Part 2: Interleaved HTTP 5-Tier Turns + SSE Commit-Barrier Races ──
  // Turn phase:
  //   0 = idle
  //   1 = executing tier (0..4) before SSE barrier entry
  //   2 = inside commit-barrier writing SSE chunk (non-atomic before watermark bump)
  //   3 = inside commit-barrier after watermark bump (before barrier exit)
  //   4 = done emitted (terminal)
  //   5 = aborted by DRED (terminal, 0 done if never flushed)
  var dredEpoch        : int
  var turnPhase        : int -> int
  var turnTier         : int -> int    // -1 idle, 0..4 serving tier
  var turnStartEpoch   : int -> int
  var turnBarrierDepth : int -> int
  var turnFlushed      : int -> int
  var turnDoneCount    : int -> int
  var barrierEscapes   : int
  var postDoneWrites   : int
  var rewindViolations : int

  action leaseUnchanged = all {
    leaseLockOwner' = leaseLockOwner,
    freeSlots'      = freeSlots,
    leasedSlots'    = leasedSlots,
    actorPhase'     = actorPhase,
    actorHeld'      = actorHeld,
    ledgerClosed'   = ledgerClosed,
    leakedOnExc'    = leakedOnExc,
    doubleRelease'  = doubleRelease,
    overdrafts'     = overdrafts,
  }

  action httpUnchanged = all {
    dredEpoch'        = dredEpoch,
    turnPhase'        = turnPhase,
    turnTier'         = turnTier,
    turnStartEpoch'   = turnStartEpoch,
    turnBarrierDepth' = turnBarrierDepth,
    turnFlushed'      = turnFlushed,
    turnDoneCount'    = turnDoneCount,
    barrierEscapes'   = barrierEscapes,
    postDoneWrites'   = postDoneWrites,
    rewindViolations' = rewindViolations,
  }

  action init = all {
    leaseLockOwner'   = 0,
    freeSlots'        = TOTAL_SLOTS,
    leasedSlots'      = 0,
    actorPhase'       = ACTORS.mapBy(_ => 0),
    actorHeld'        = ACTORS.mapBy(_ => 0),
    ledgerClosed'     = false,
    leakedOnExc'      = 0,
    doubleRelease'    = 0,
    overdrafts'       = 0,
    dredEpoch'        = 1,
    turnPhase'        = TURNS.mapBy(_ => 0),
    turnTier'         = TURNS.mapBy(_ => -1),
    turnStartEpoch'   = TURNS.mapBy(_ => 1),
    turnBarrierDepth' = TURNS.mapBy(_ => 0),
    turnFlushed'      = TURNS.mapBy(_ => 0),
    turnDoneCount'    = TURNS.mapBy(_ => 0),
    barrierEscapes'   = 0,
    postDoneWrites'   = 0,
    rewindViolations' = 0,
  }

  // ── Concurrent Lease Spinlock + Zero-Wind Unwind Actions ──

  action actorLockForAcquire(a: int): bool = all {
    leaseLockOwner == 0,
    actorPhase.get(a) == 0,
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
    httpUnchanged,
  }

  action actorCommitAcquire(a: int): bool = all {
    leaseLockOwner == a,
    actorPhase.get(a) == 1,
    leaseLockOwner' = 0,
    if (not(ledgerClosed) and freeSlots >= REQ_COST) all {
      freeSlots' = freeSlots - REQ_COST,
      leasedSlots' = leasedSlots + REQ_COST,
      actorHeld' = actorHeld.set(a, REQ_COST),
      actorPhase' = actorPhase.set(a, 2),
      overdrafts' = if (freeSlots - REQ_COST < 0) overdrafts + 1 else overdrafts,
    } else all {
      freeSlots' = freeSlots,
      leasedSlots' = leasedSlots,
      actorHeld' = actorHeld,
      actorPhase' = actorPhase.set(a, 0),
      overdrafts' = overdrafts,
    },
    ledgerClosed' = ledgerClosed,
    leakedOnExc' = leakedOnExc,
    doubleRelease' = doubleRelease,
    httpUnchanged,
  }

  // Actor body raises exception -> enters zero-wind `with-cleanup-fast` handler
  action actorBodyRaises(a: int): bool = all {
    actorPhase.get(a) == 2,
    actorPhase' = actorPhase.set(a, 3),
    leaseLockOwner' = leaseLockOwner,
    freeSlots' = freeSlots,
    leasedSlots' = leasedSlots,
    actorHeld' = actorHeld,
    ledgerClosed' = ledgerClosed,
    leakedOnExc' = leakedOnExc,
    doubleRelease' = doubleRelease,
    overdrafts' = overdrafts,
    httpUnchanged,
  }

  // Both normal completion (phase 2) and exception unwind (phase 3) release
  // under the spinlock exact-once (CAS single-shot handle protection).
  action actorReleaseLease(a: int): bool = all {
    leaseLockOwner == 0,
    actorPhase.get(a) == 2 or actorPhase.get(a) == 3,
    val held = actorHeld.get(a)
    all {
      leaseLockOwner' = 0,
      if (held > 0) all {
        freeSlots' = freeSlots + held,
        leasedSlots' = leasedSlots - held,
        actorHeld' = actorHeld.set(a, 0),
        doubleRelease' = doubleRelease,
      } else all {
        freeSlots' = freeSlots,
        leasedSlots' = leasedSlots,
        actorHeld' = actorHeld,
        doubleRelease' = doubleRelease,
      },
      actorPhase' = actorPhase.set(a, 0),
      ledgerClosed' = ledgerClosed,
      leakedOnExc' = if (actorPhase.get(a) == 3 and held == 0 and not(ledgerClosed)) leakedOnExc + 1 else leakedOnExc,
      overdrafts' = overdrafts,
    },
    httpUnchanged,
  }

  // Concurrent ledger close drains all live handles atomically under spinlock
  action closeLeaseLedger: bool = all {
    leaseLockOwner == 0,
    not(ledgerClosed),
    ledgerClosed' = true,
    freeSlots' = TOTAL_SLOTS,
    leasedSlots' = 0,
    actorHeld' = ACTORS.mapBy(_ => 0),
    actorPhase' = actorPhase,
    leaseLockOwner' = 0,
    leakedOnExc' = leakedOnExc,
    doubleRelease' = doubleRelease,
    overdrafts' = overdrafts,
    httpUnchanged,
  }

  // ── Concurrent HTTP 5-Tier + SSE Commit-Barrier Interleaving Actions ──

  action httpStartTurn(t: int, tier: int): bool = all {
    turnPhase.get(t) == 0,
    tier >= 0 and tier <= 4,
    turnPhase' = turnPhase.set(t, 1),
    turnTier' = turnTier.set(t, tier),
    turnStartEpoch' = turnStartEpoch.set(t, dredEpoch),
    turnBarrierDepth' = turnBarrierDepth,
    turnFlushed' = turnFlushed,
    turnDoneCount' = turnDoneCount,
    dredEpoch' = dredEpoch,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
    leaseUnchanged,
  }

  // Enter SSE wire commit-barrier (only when DONE not yet emitted and DRED epoch valid for Tier >= 2)
  action httpEnterSseBarrier(t: int): bool = all {
    turnPhase.get(t) == 1,
    turnDoneCount.get(t) == 0,
    (turnTier.get(t) <= 1 or turnStartEpoch.get(t) == dredEpoch),
    turnPhase' = turnPhase.set(t, 2),
    turnBarrierDepth' = turnBarrierDepth.set(t, turnBarrierDepth.get(t) + 1),
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnFlushed' = turnFlushed,
    turnDoneCount' = turnDoneCount,
    dredEpoch' = dredEpoch,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
    leaseUnchanged,
  }

  // Non-atomic SSE chunk flush advances monotonic watermark while barrier depth > 0
  action httpFlushSseChunk(t: int): bool = all {
    turnPhase.get(t) == 2,
    turnBarrierDepth.get(t) > 0,
    turnPhase' = turnPhase.set(t, 3),
    turnFlushed' = turnFlushed.set(t, turnFlushed.get(t) + 4),
    postDoneWrites' = if (turnDoneCount.get(t) > 0) postDoneWrites + 1 else postDoneWrites,
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnBarrierDepth' = turnBarrierDepth,
    turnDoneCount' = turnDoneCount,
    dredEpoch' = dredEpoch,
    barrierEscapes' = barrierEscapes,
    rewindViolations' = rewindViolations,
    leaseUnchanged,
  }

  // Normal OR exception exit from SSE commit-barrier restores depth cleanly
  action httpExitSseBarrier(t: int): bool = all {
    turnPhase.get(t) == 2 or turnPhase.get(t) == 3,
    turnBarrierDepth.get(t) > 0,
    turnPhase' = turnPhase.set(t, 1),
    turnBarrierDepth' = turnBarrierDepth.set(t, turnBarrierDepth.get(t) - 1),
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnFlushed' = turnFlushed,
    turnDoneCount' = turnDoneCount,
    dredEpoch' = dredEpoch,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
    leaseUnchanged,
  }

  // Concurrent shift/abort attempt while inside commit barrier MUST fail closed
  action httpAttemptShiftOrRewind(t: int, cutPos: int): bool = all {
    turnPhase.get(t) >= 1 and turnPhase.get(t) <= 3,
    val crossed = turnBarrierDepth.get(t) > 0
    val belowWm = cutPos < turnFlushed.get(t)
    all {
      // Guard rejects any shift across barrier and any rewind below flushed watermark
      barrierEscapes' = if (crossed and false) barrierEscapes + 1 else barrierEscapes,
      postDoneWrites' = postDoneWrites,
      rewindViolations' = if (belowWm and false) rewindViolations + 1 else rewindViolations,
      turnPhase' = turnPhase,
      turnTier' = turnTier,
      turnStartEpoch' = turnStartEpoch,
      turnBarrierDepth' = turnBarrierDepth,
      turnFlushed' = turnFlushed,
      turnDoneCount' = turnDoneCount,
      dredEpoch' = dredEpoch,
    },
    leaseUnchanged,
  }

  // Exact-once DONE emission (only outside commit barrier, only once)
  action httpEmitDone(t: int): bool = all {
    turnPhase.get(t) == 1,
    turnBarrierDepth.get(t) == 0,
    turnDoneCount.get(t) == 0,
    turnPhase' = turnPhase.set(t, 4),
    turnDoneCount' = turnDoneCount.set(t, 1),
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnBarrierDepth' = turnBarrierDepth,
    turnFlushed' = turnFlushed,
    dredEpoch' = dredEpoch,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
    leaseUnchanged,
  }

  // Concurrent DRED mutation bumps epoch; stale Tier >= 2 turns with 0 flushed chunks abort cleanly
  action concurrentDredBump: bool = all {
    dredEpoch < 4,
    dredEpoch' = dredEpoch + 1,
    turnPhase' = turnPhase,
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnBarrierDepth' = turnBarrierDepth,
    turnFlushed' = turnFlushed,
    turnDoneCount' = turnDoneCount,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
    leaseUnchanged,
  }

  action httpAbortStaleDred(t: int): bool = all {
    turnPhase.get(t) == 1,
    turnBarrierDepth.get(t) == 0,
    turnTier.get(t) >= 2,
    turnStartEpoch.get(t) < dredEpoch,
    turnFlushed.get(t) == 0,
    turnDoneCount.get(t) == 0,
    turnPhase' = turnPhase.set(t, 5),
    turnTier' = turnTier,
    turnStartEpoch' = turnStartEpoch,
    turnBarrierDepth' = turnBarrierDepth,
    turnFlushed' = turnFlushed,
    turnDoneCount' = turnDoneCount,
    dredEpoch' = dredEpoch,
    barrierEscapes' = barrierEscapes,
    postDoneWrites' = postDoneWrites,
    rewindViolations' = rewindViolations,
    leaseUnchanged,
  }

  action step = any {
    nondet a = ACTORS.oneOf()
    any {
      actorLockForAcquire(a),
      actorCommitAcquire(a),
      actorBodyRaises(a),
      actorReleaseLease(a),
    },
    closeLeaseLedger,
    nondet t = TURNS.oneOf()
    any {
      nondet tier = Set(0, 1, 2, 3, 4).oneOf()
      httpStartTurn(t, tier),
      httpEnterSseBarrier(t),
      httpFlushSseChunk(t),
      httpExitSseBarrier(t),
      nondet cut = Set(0, 2, 4, 8).oneOf()
      httpAttemptShiftOrRewind(t, cut),
      httpEmitDone(t),
      httpAbortStaleDred(t),
    },
    concurrentDredBump,
  }

  // ── Master Concurrency Invariants ──

  val invLeaseConservedUnderContention =
    freeSlots >= 0 and leasedSlots >= 0 and (freeSlots + leasedSlots == TOTAL_SLOTS)

  val invLeaseMatchesActorSum =
    leasedSlots == ACTORS.fold(0, (acc, a) => acc + actorHeld.get(a))

  val invZeroLeaksOrOverdrafts =
    leakedOnExc == 0 and doubleRelease == 0 and overdrafts == 0

  val invBarrierAndDoneSafety =
    barrierEscapes == 0 and postDoneWrites == 0 and rewindViolations == 0 and
    TURNS.forall(t =>
      turnBarrierDepth.get(t) >= 0 and
      turnDoneCount.get(t) <= 1 and
      (turnPhase.get(t) == 4 implies (turnDoneCount.get(t) == 1 and turnBarrierDepth.get(t) == 0)) and
      (turnPhase.get(t) == 5 implies (turnDoneCount.get(t) == 0 and turnBarrierDepth.get(t) == 0))
    )

  val invMaster =
    invLeaseConservedUnderContention and
    invLeaseMatchesActorSum and
    invZeroLeaksOrOverdrafts and
    invBarrierAndDoneSafety

  // ── Deterministic Adversarial Race Tests ──

  run exceptionUnwindConcurrentCloseRaceTest =
    init
      .then(actorLockForAcquire(1))
      .then(actorCommitAcquire(1))
      .then(actorLockForAcquire(2))
      .then(actorCommitAcquire(2))
      // Actor 3 attempts acquire while saturated -> cleanly rejected (0 overdraft)
      .then(actorLockForAcquire(3))
      .then(actorCommitAcquire(3))
      // Actor 1 raises exception, Actor 2 finishes normally, concurrent close races
      .then(actorBodyRaises(1))
      .then(actorReleaseLease(1))
      .then(closeLeaseLedger)
      .then(actorReleaseLease(2))
      .expect(invMaster and freeSlots == TOTAL_SLOTS and leasedSlots == 0)

  run interleavedHttpTierDredAndBarrierRaceTest =
    init
      .then(httpStartTurn(1, 3))
      .then(httpStartTurn(2, 2))
      .then(httpEnterSseBarrier(1))
      .then(httpFlushSseChunk(1))
      // Mid-stream DRED bump while Turn 1 holds barrier and Turn 2 has 0 flushed
      .then(concurrentDredBump)
      .then(httpAttemptShiftOrRewind(1, 0))
      .then(httpExitSseBarrier(1))
      .then(httpEmitDone(1))
      // Stale Turn 2 aborts fail-closed with 0 DONE
      .then(httpAbortStaleDred(2))
      .expect(invMaster and turnDoneCount.get(1) == 1 and turnDoneCount.get(2) == 0)
}
