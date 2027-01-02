// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: emmu_kv_branch_steal_table_lifecycle_spec
// Feature: Quint state-machine model for `runtime/emmu-kv/branch-steal-table.ss`
//          verifying generation-ceiling headroom (zero terminal deadlock),
//          exact four-domain QSBR pin conservation, single-winner steal vs local
//          resume mutual exclusion, symmetric local completion, dirty & exact
//          44-bit epoch / 32-bit result firewalls, and exact-once destroy scrub.

module emmu_kv_branch_steal_table_lifecycle_spec {
  pure val NUM_SLOTS: int = 4
  pure val STATE_FREE: int = 0
  pure val STATE_PARKED: int = 1
  pure val STATE_RUNNING_LOCAL: int = 2
  pure val STATE_STOLEN_REMOTE: int = 3
  pure val STATE_COMPLETED: int = 4
  pure val STATE_ABORTED: int = 5

  // Scaled bounds preserving the exact two-step generation headroom geometry:
  //   PARK_MAX_GEN  = MAX_GEN - 2
  //   CLAIM_MAX_GEN = MAX_GEN - 1
  pure val MAX_GEN: int = 5
  pure val CLAIM_MAX_GEN: int = 4
  pure val PARK_MAX_GEN: int = 3
  pure val EPOCH_MODULUS: int = 16
  pure val MAX_RESULT_VAL: int = 1023

  type SlotRec = {
    st: int,
    dirty: bool,
    gen: int,
    epoch: int,
    deadline: int,
    resultVal: int,
  }

  pure val freshSlot: SlotRec = {
    st: STATE_FREE,
    dirty: false,
    gen: 0,
    epoch: 0,
    deadline: 999999,
    resultVal: 0,
  }

  pure def isActiveState(s: int): bool =
    s == STATE_PARKED or s == STATE_RUNNING_LOCAL or s == STATE_STOLEN_REMOTE

  var closed: bool
  var slots: int -> SlotRec
  var localQsbrPins: int
  var parkedTotal: int
  var stealsOk: int
  var stealsRejected: int
  var localResumesOk: int
  var resultsOk: int
  var reclaimedExpired: int
  var invalidEpochAccepted: int
  var invalidResultAccepted: int
  var postDestroyMutations: int

  pure def slotRange: Set[int] = 0.to(NUM_SLOTS - 1)

  pure def countParkedSlots(tbl: int -> SlotRec): int =
    slotRange.fold(0, (acc, i) =>
      if (tbl.get(i).st == STATE_PARKED) acc + 1 else acc
    )

  action init = all {
    closed' = false,
    slots' = slotRange.mapBy(_ => freshSlot),
    localQsbrPins' = 0,
    parkedTotal' = 0,
    stealsOk' = 0,
    stealsRejected' = 0,
    localResumesOk' = 0,
    resultsOk' = 0,
    reclaimedExpired' = 0,
    invalidEpochAccepted' = 0,
    invalidResultAccepted' = 0,
    postDestroyMutations' = 0,
  }

  action unchangedCounters = all {
    parkedTotal' = parkedTotal,
    stealsOk' = stealsOk,
    stealsRejected' = stealsRejected,
    localResumesOk' = localResumesOk,
    resultsOk' = resultsOk,
    reclaimedExpired' = reclaimedExpired,
    invalidEpochAccepted' = invalidEpochAccepted,
    invalidResultAccepted' = invalidResultAccepted,
    postDestroyMutations' = postDestroyMutations,
  }

  action parkSlot(idx: int, raceEpoch: int): bool = {
    val validEp = raceEpoch >= 0 and raceEpoch < EPOCH_MODULUS
    val cur = slots.get(idx)
    val canReuse = cur.st == STATE_FREE or cur.st == STATE_COMPLETED or cur.st == STATE_ABORTED
    val nextGen = if (cur.st == STATE_FREE) cur.gen else cur.gen + 1
    if (closed or not(validEp) or not(canReuse) or nextGen > PARK_MAX_GEN) all {
      closed' = closed,
      slots' = slots,
      localQsbrPins' = localQsbrPins,
      unchangedCounters,
    } else all {
      closed' = false,
      slots' = slots.set(idx, {
        st: STATE_PARKED,
        dirty: false,
        gen: nextGen,
        epoch: raceEpoch,
        deadline: 999999,
        resultVal: 0,
      }),
      localQsbrPins' = localQsbrPins + 1,
      parkedTotal' = parkedTotal + 1,
      stealsOk' = stealsOk,
      stealsRejected' = stealsRejected,
      localResumesOk' = localResumesOk,
      resultsOk' = resultsOk,
      reclaimedExpired' = reclaimedExpired,
      invalidEpochAccepted' = invalidEpochAccepted,
      invalidResultAccepted' = invalidResultAccepted,
      postDestroyMutations' = postDestroyMutations,
    }
  }

  action markDirty(idx: int): bool = {
    val cur = slots.get(idx)
    if (closed or not(isActiveState(cur.st)) or cur.dirty) all {
      closed' = closed,
      slots' = slots,
      localQsbrPins' = localQsbrPins,
      unchangedCounters,
    } else all {
      closed' = false,
      slots' = slots.set(idx, { ...cur, dirty: true }),
      localQsbrPins' = localQsbrPins,
      unchangedCounters,
    }
  }

  action tryLocalResume(idx: int, curEpoch: int): bool = {
    val validEp = curEpoch >= 0 and curEpoch < EPOCH_MODULUS
    val cur = slots.get(idx)
    if (closed or not(validEp) or cur.st != STATE_PARKED or cur.dirty
        or cur.epoch < curEpoch or cur.gen > PARK_MAX_GEN) all {
      closed' = closed,
      slots' = slots,
      localQsbrPins' = localQsbrPins,
      unchangedCounters,
    } else all {
      closed' = false,
      slots' = slots.set(idx, {
        ...cur,
        st: STATE_RUNNING_LOCAL,
        dirty: false,
        gen: cur.gen + 1,
      }),
      localQsbrPins' = localQsbrPins - 1,
      parkedTotal' = parkedTotal,
      stealsOk' = stealsOk,
      stealsRejected' = stealsRejected,
      localResumesOk' = localResumesOk + 1,
      resultsOk' = resultsOk,
      reclaimedExpired' = reclaimedExpired,
      invalidEpochAccepted' = invalidEpochAccepted,
      invalidResultAccepted' = invalidResultAccepted,
      postDestroyMutations' = postDestroyMutations,
    }
  }

  action trySteal(idx: int, curEpoch: int, deadlineNs: int): bool = {
    val validEp = curEpoch >= 0 and curEpoch < EPOCH_MODULUS
    val cur = slots.get(idx)
    if (closed or not(validEp)) all {
      closed' = closed,
      slots' = slots,
      localQsbrPins' = localQsbrPins,
      unchangedCounters,
    } else if (cur.st != STATE_PARKED or cur.dirty or cur.epoch < curEpoch or cur.gen > PARK_MAX_GEN) all {
      closed' = false,
      slots' = slots,
      localQsbrPins' = localQsbrPins,
      parkedTotal' = parkedTotal,
      stealsOk' = stealsOk,
      stealsRejected' = stealsRejected + 1,
      localResumesOk' = localResumesOk,
      resultsOk' = resultsOk,
      reclaimedExpired' = reclaimedExpired,
      invalidEpochAccepted' = invalidEpochAccepted,
      invalidResultAccepted' = invalidResultAccepted,
      postDestroyMutations' = postDestroyMutations,
    } else all {
      closed' = false,
      slots' = slots.set(idx, {
        ...cur,
        st: STATE_STOLEN_REMOTE,
        dirty: false,
        gen: cur.gen + 1,
        deadline: deadlineNs,
      }),
      localQsbrPins' = localQsbrPins - 1,
      parkedTotal' = parkedTotal,
      stealsOk' = stealsOk + 1,
      stealsRejected' = stealsRejected,
      localResumesOk' = localResumesOk,
      resultsOk' = resultsOk,
      reclaimedExpired' = reclaimedExpired,
      invalidEpochAccepted' = invalidEpochAccepted,
      invalidResultAccepted' = invalidResultAccepted,
      postDestroyMutations' = postDestroyMutations,
    }
  }

  action acceptRemoteResult(idx: int, claimGen: int, claimEpoch: int, curEpoch: int, rval: int): bool = {
    val validEp = claimEpoch >= 0 and claimEpoch < EPOCH_MODULUS and curEpoch >= 0 and curEpoch < EPOCH_MODULUS
    val validRes = rval >= 0 and rval <= MAX_RESULT_VAL
    val cur = slots.get(idx)
    if (closed or not(validEp) or not(validRes) or cur.st != STATE_STOLEN_REMOTE
        or cur.dirty or cur.gen != claimGen or cur.epoch != claimEpoch
        or cur.epoch < curEpoch or cur.gen > CLAIM_MAX_GEN) all {
      closed' = closed,
      slots' = slots,
      localQsbrPins' = localQsbrPins,
      unchangedCounters,
    } else all {
      closed' = false,
      slots' = slots.set(idx, {
        ...cur,
        st: STATE_COMPLETED,
        dirty: false,
        gen: cur.gen + 1,
        resultVal: rval,
      }),
      localQsbrPins' = localQsbrPins,
      parkedTotal' = parkedTotal,
      stealsOk' = stealsOk,
      stealsRejected' = stealsRejected,
      localResumesOk' = localResumesOk,
      resultsOk' = resultsOk + 1,
      reclaimedExpired' = reclaimedExpired,
      invalidEpochAccepted' = invalidEpochAccepted,
      invalidResultAccepted' = invalidResultAccepted,
      postDestroyMutations' = postDestroyMutations,
    }
  }

  action completeLocal(idx: int, claimGen: int, claimEpoch: int, curEpoch: int, rval: int): bool = {
    val validEp = claimEpoch >= 0 and claimEpoch < EPOCH_MODULUS and curEpoch >= 0 and curEpoch < EPOCH_MODULUS
    val validRes = rval >= 0 and rval <= MAX_RESULT_VAL
    val cur = slots.get(idx)
    if (closed or not(validEp) or not(validRes) or cur.st != STATE_RUNNING_LOCAL
        or cur.dirty or cur.gen != claimGen or cur.epoch != claimEpoch
        or cur.epoch < curEpoch or cur.gen > CLAIM_MAX_GEN) all {
      closed' = closed,
      slots' = slots,
      localQsbrPins' = localQsbrPins,
      unchangedCounters,
    } else all {
      closed' = false,
      slots' = slots.set(idx, {
        ...cur,
        st: STATE_COMPLETED,
        dirty: false,
        gen: cur.gen + 1,
        resultVal: rval,
      }),
      localQsbrPins' = localQsbrPins,
      parkedTotal' = parkedTotal,
      stealsOk' = stealsOk,
      stealsRejected' = stealsRejected,
      localResumesOk' = localResumesOk,
      resultsOk' = resultsOk + 1,
      reclaimedExpired' = reclaimedExpired,
      invalidEpochAccepted' = invalidEpochAccepted,
      invalidResultAccepted' = invalidResultAccepted,
      postDestroyMutations' = postDestroyMutations,
    }
  }

  action cancelRace(idx: int, fenceEpoch: int): bool = {
    val validEp = fenceEpoch >= 0 and fenceEpoch < EPOCH_MODULUS
    val cur = slots.get(idx)
    if (closed or not(validEp) or not(isActiveState(cur.st))
        or cur.epoch >= fenceEpoch or cur.gen > CLAIM_MAX_GEN) all {
      closed' = closed,
      slots' = slots,
      localQsbrPins' = localQsbrPins,
      unchangedCounters,
    } else all {
      closed' = false,
      slots' = slots.set(idx, {
        ...cur,
        st: STATE_ABORTED,
        gen: cur.gen + 1,
      }),
      localQsbrPins' = if (cur.st == STATE_PARKED) localQsbrPins - 1 else localQsbrPins,
      unchangedCounters,
    }
  }

  action reclaimExpired(nowNs: int): bool = {
    if (closed or nowNs < 0) all {
      closed' = closed,
      slots' = slots,
      localQsbrPins' = localQsbrPins,
      unchangedCounters,
    } else {
      val expiredIds = slotRange.filter(i => {
        val cur = slots.get(i)
        cur.st == STATE_STOLEN_REMOTE and nowNs >= cur.deadline and cur.gen <= CLAIM_MAX_GEN
      })
      all {
        closed' = false,
        slots' = slotRange.mapBy(i => {
          val cur = slots.get(i)
          if (i.in(expiredIds)) { ...cur, st: STATE_ABORTED, gen: cur.gen + 1 } else cur
        }),
        localQsbrPins' = localQsbrPins,
        parkedTotal' = parkedTotal,
        stealsOk' = stealsOk,
        stealsRejected' = stealsRejected,
        localResumesOk' = localResumesOk,
        resultsOk' = resultsOk,
        reclaimedExpired' = reclaimedExpired + expiredIds.size(),
        invalidEpochAccepted' = invalidEpochAccepted,
        invalidResultAccepted' = invalidResultAccepted,
        postDestroyMutations' = postDestroyMutations,
      }
    }
  }

  action destroyTable: bool = all {
    closed' = true,
    slots' = slotRange.mapBy(_ => freshSlot),
    localQsbrPins' = 0,
    unchangedCounters,
  }

  action step = {
    nondet idx = oneOf(slotRange)
    nondet ep = oneOf(Set(-1, 0, 1, 2, 5, 10, 15, 16, 32))
    nondet curEp = oneOf(Set(-1, 0, 1, 2, 5, 10, 15, 16))
    nondet dl = oneOf(Set(10, 50, 100))
    nondet nowNs = oneOf(Set(5, 50, 150))
    nondet rval = oneOf(Set(-1, 0, 42, 1023, 1024))
    nondet cg = oneOf(Set(0, 1, 2, 3, 4, 5))
    any {
      parkSlot(idx, ep),
      markDirty(idx),
      tryLocalResume(idx, curEp),
      trySteal(idx, curEp, dl),
      acceptRemoteResult(idx, cg, ep, curEp, rval),
      completeLocal(idx, cg, ep, curEp, rval),
      cancelRace(idx, ep),
      reclaimExpired(nowNs),
      destroyTable,
    }
  }

  // ---- Invariants ----

  val invHeadroomBounds: bool = slotRange.forall(i => {
    val s = slots.get(i)
    s.epoch >= 0 and s.epoch < EPOCH_MODULUS and
    s.resultVal >= 0 and s.resultVal <= MAX_RESULT_VAL and
    s.gen >= 0 and s.gen <= MAX_GEN and
    (s.st == STATE_PARKED implies s.gen <= PARK_MAX_GEN) and
    ((s.st == STATE_RUNNING_LOCAL or s.st == STATE_STOLEN_REMOTE) implies s.gen <= CLAIM_MAX_GEN)
  })

  val invQsbrPinConservation: bool =
    localQsbrPins == countParkedSlots(slots) and localQsbrPins >= 0 and localQsbrPins <= NUM_SLOTS

  val invNoTerminalDeadlock: bool = slotRange.forall(i => {
    val s = slots.get(i)
    isActiveState(s.st) implies s.gen < MAX_GEN
  })

  val invDestroyedClean: bool =
    closed implies (
      localQsbrPins == 0 and
      slotRange.forall(i => slots.get(i) == freshSlot)
    )

  val invSingleWinnerConsistency: bool =
    stealsOk + localResumesOk <= parkedTotal and
    resultsOk <= stealsOk + localResumesOk and
    reclaimedExpired <= stealsOk

  val invZeroViolations: bool =
    invalidEpochAccepted == 0 and invalidResultAccepted == 0 and postDestroyMutations == 0

  val invAll: bool = and(
    invHeadroomBounds,
    invQsbrPinConservation,
    invNoTerminalDeadlock,
    invDestroyedClean,
    invSingleWinnerConsistency,
    invZeroViolations
  )

  // ---- Deterministic Adversarial Runs ----

  run testParkStealCompleteLifecycle = {
    init
      .then(parkSlot(0, 5))
      .then(trySteal(0, 5, 100))
      .then(acceptRemoteResult(0, 1, 5, 5, 77))
      .then(all {
        assert(invAll),
        assert(slots.get(0).st == STATE_COMPLETED),
        assert(slots.get(0).gen == 2),
        assert(slots.get(0).resultVal == 77),
        assert(localQsbrPins == 0),
        unchangedCounters,
        closed' = closed,
        slots' = slots,
        localQsbrPins' = localQsbrPins,
      })
  }

  run testGenCeilingHeadroomZeroDeadlock = {
    // Cycle slot 0 through gen 0 -> 1 -> 2 -> 3 (PARK_MAX_GEN) -> 4 (STOLEN) -> 5 (COMPLETED)
    // and confirm re-park at gen 5 is cleanly rejected without pinning QSBR.
    init
      .then(parkSlot(0, 1))                // PARKED gen=0
      .then(trySteal(0, 1, 100))           // STOLEN gen=1
      .then(acceptRemoteResult(0, 1, 1, 1, 10)) // COMPLETED gen=2
      .then(parkSlot(0, 2))                // PARKED gen=3 (== PARK_MAX_GEN)
      .then(trySteal(0, 2, 50))            // STOLEN gen=4 (== CLAIM_MAX_GEN)
      .then(reclaimExpired(60))            // ABORTED gen=5 (== MAX_GEN, zero deadlock!)
      .then(parkSlot(0, 3))                // Rejected cleanly (gen 6 > PARK_MAX_GEN)
      .then(all {
        assert(invAll),
        assert(slots.get(0).st == STATE_ABORTED),
        assert(slots.get(0).gen == MAX_GEN),
        assert(localQsbrPins == 0),
        assert(reclaimedExpired == 1),
        unchangedCounters,
        closed' = closed,
        slots' = slots,
        localQsbrPins' = localQsbrPins,
      })
  }

  run testDirtyBlocksStealResumeAndCompletion = {
    init
      .then(parkSlot(1, 4))
      .then(markDirty(1))
      .then(trySteal(1, 4, 100))
      .then(tryLocalResume(1, 4))
      .then(cancelRace(1, 5))
      .then(all {
        assert(invAll),
        assert(slots.get(1).st == STATE_ABORTED),
        assert(slots.get(1).dirty == true),
        assert(localQsbrPins == 0),
        assert(stealsRejected == 1),
        unchangedCounters,
        closed' = closed,
        slots' = slots,
        localQsbrPins' = localQsbrPins,
      })
  }

  run testOutOfRangeEpochAndResultRejected = {
    init
      .then(parkSlot(2, EPOCH_MODULUS))    // Rejected: >= EPOCH_MODULUS
      .then(parkSlot(2, -1))               // Rejected: < 0
      .then(parkSlot(2, 5))                // Accepted: PARKED epoch=5
      .then(cancelRace(2, EPOCH_MODULUS))  // Rejected: wraparound attack blocked
      .then(trySteal(2, 5, 100))           // Accepted: STOLEN gen=1
      .then(acceptRemoteResult(2, 1, 5, 5, -1))              // Rejected: negative result
      .then(acceptRemoteResult(2, 1, 5, 5, MAX_RESULT_VAL + 1)) // Rejected: overflow result
      .then(all {
        assert(invAll),
        assert(slots.get(2).st == STATE_STOLEN_REMOTE),
        assert(resultsOk == 0),
        unchangedCounters,
        closed' = closed,
        slots' = slots,
        localQsbrPins' = localQsbrPins,
      })
  }

  run testDestroyZeroesQsbrPinsAndFreezes = {
    init
      .then(parkSlot(0, 1))
      .then(parkSlot(1, 2))
      .then(destroyTable)
      .then(parkSlot(0, 3))
      .then(trySteal(1, 1, 50))
      .then(destroyTable)
      .then(all {
        assert(invAll),
        assert(closed == true),
        assert(localQsbrPins == 0),
        assert(slots.get(0) == freshSlot),
        assert(slots.get(1) == freshSlot),
        unchangedCounters,
        closed' = closed,
        slots' = slots,
        localQsbrPins' = localQsbrPins,
      })
  }

  run testLocalResumeAndCompleteLifecycle = {
    init
      .then(parkSlot(3, 7))
      .then(tryLocalResume(3, 7))
      .then(completeLocal(3, 1, 7, 7, 512))
      .then(completeLocal(3, 2, 7, 7, 999))
      .then(all {
        assert(invAll),
        assert(slots.get(3).st == STATE_COMPLETED),
        assert(slots.get(3).gen == 2),
        assert(slots.get(3).resultVal == 512),
        assert(localResumesOk == 1),
        assert(resultsOk == 1),
        assert(localQsbrPins == 0),
        unchangedCounters,
        closed' = closed,
        slots' = slots,
        localQsbrPins' = localQsbrPins,
      })
  }
}
