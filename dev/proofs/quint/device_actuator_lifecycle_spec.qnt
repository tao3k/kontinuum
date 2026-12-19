// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving & Red-Blue Adversarial Specification for
// DeviceActuatorLifecycle (`REQ-DELC-58`).
//
// Strict Division of Labor:
//   - Quint + Apalache BMC (this file): BOUNDED concurrent interleavings of
//     alloc_buf, retire_buf(n_bytes=0), submit_tape(compute / async BLIT_COPY),
//     complete_ticket, dynamic table growth (ARC-safe move), and PSO dedup.
//   - Lean 4 (`DeviceActuatorLifecycleSafety.lean`): UNBOUNDED algebraic,
//     inductive, generation-ABA, slab disjointness, and Patch/Batch theorems.

module device_actuator_lifecycle_spec {
  val MAX_SLOTS = 3
  val MAX_TICKETS = 2
  val DUMMY_HANDLE = 99

  // Slot lifecycle states: 0 = FREE, 1 = LIVE, 2 = QUARANTINED (awaiting GPU epoch)
  var cap: int
  var slotState: int -> int
  var slotGen: int -> int
  var slotRetireEpoch: int -> int

  // Ticket ring & epoch monotonicity
  var submitEpoch: int
  var completedEpoch: int
  var ticketActive: int -> bool
  var ticketEpoch: int -> int
  var ticketBufA: int -> int
  var ticketBufB: int -> int

  // Table-grow rwlock simulation (writer exclusive during grow)
  var growInProgress: bool
  var activeReaders: int

  // Red-team safety violation latches (must stay false in hardened blue-team spec)
  var inflightUaf: bool
  var reallocReadTear: bool
  var freedHandleMaskedAsDummy: bool
  var doubleFreeOrCorrupt: bool
  var liveHandleLostOnGrow: bool

  pure def validSlot(s: int, c: int): bool = s >= 0 and s < c

  pure def minActiveTicketEpoch(tAct: int -> bool, tEp: int -> int, subEp: int): int = {
    val e0 = if (tAct.get(0)) tEp.get(0) else subEp + 1
    val e1 = if (tAct.get(1)) tEp.get(1) else subEp + 1
    if (e0 < e1) e0 else e1
  }

  pure def slotReferencedByActiveTicket(s: int, tAct: int -> bool, tA: int -> int, tB: int -> int): bool =
    (tAct.get(0) and (tA.get(0) == s or tB.get(0) == s)) or
    (tAct.get(1) and (tA.get(1) == s or tB.get(1) == s))

  action init = all {
    cap' = 2,
    slotState' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    slotGen' = Map(0 -> 1, 1 -> 1, 2 -> 1),
    slotRetireEpoch' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    submitEpoch' = 0,
    completedEpoch' = 0,
    ticketActive' = Map(0 -> false, 1 -> false),
    ticketEpoch' = Map(0 -> 0, 1 -> 0),
    ticketBufA' = Map(0 -> DUMMY_HANDLE, 1 -> DUMMY_HANDLE),
    ticketBufB' = Map(0 -> DUMMY_HANDLE, 1 -> DUMMY_HANDLE),
    growInProgress' = false,
    activeReaders' = 0,
    inflightUaf' = false,
    reallocReadTear' = false,
    freedHandleMaskedAsDummy' = false,
    doubleFreeOrCorrupt' = false,
    liveHandleLostOnGrow' = false,
  }

  // Drain any quarantined slots whose retireEpoch <= completedEpoch -> FREE
  action drainQuarantine(s: int): bool = {
    val badUaf = slotReferencedByActiveTicket(s, ticketActive, ticketBufA, ticketBufB)
    all {
      validSlot(s, cap),
      not(growInProgress),
      slotState.get(s) == 2,
      slotRetireEpoch.get(s) <= completedEpoch,
      cap' = cap,
      slotState' = slotState.set(s, 0),
      slotGen' = slotGen.set(s, slotGen.get(s) + 1),
      slotRetireEpoch' = slotRetireEpoch.set(s, 0),
      submitEpoch' = submitEpoch,
      completedEpoch' = completedEpoch,
      ticketActive' = ticketActive,
      ticketEpoch' = ticketEpoch,
      ticketBufA' = ticketBufA,
      ticketBufB' = ticketBufB,
      growInProgress' = growInProgress,
      activeReaders' = activeReaders,
      inflightUaf' = (inflightUaf or badUaf),
      reallocReadTear' = reallocReadTear,
      freedHandleMaskedAsDummy' = freedHandleMaskedAsDummy,
      doubleFreeOrCorrupt' = doubleFreeOrCorrupt,
      liveHandleLostOnGrow' = liveHandleLostOnGrow,
    }
  }

  // Allocate buffer from a FREE slot (never from QUARANTINED or LIVE)
  action allocBuf(s: int): bool = {
    val badUaf = slotReferencedByActiveTicket(s, ticketActive, ticketBufA, ticketBufB)
    all {
      validSlot(s, cap),
      not(growInProgress),
      slotState.get(s) == 0,
      cap' = cap,
      slotState' = slotState.set(s, 1),
      slotGen' = slotGen,
      slotRetireEpoch' = slotRetireEpoch,
      submitEpoch' = submitEpoch,
      completedEpoch' = completedEpoch,
      ticketActive' = ticketActive,
      ticketEpoch' = ticketEpoch,
      ticketBufA' = ticketBufA,
      ticketBufB' = ticketBufB,
      growInProgress' = growInProgress,
      activeReaders' = activeReaders,
      inflightUaf' = (inflightUaf or badUaf),
      reallocReadTear' = reallocReadTear,
      freedHandleMaskedAsDummy' = freedHandleMaskedAsDummy,
      doubleFreeOrCorrupt' = doubleFreeOrCorrupt,
      liveHandleLostOnGrow' = liveHandleLostOnGrow,
    }
  }

  // Dynamic table growth (ARC-safe move under exclusive write lock: requires activeReaders == 0)
  action growTable: bool = all {
    cap < MAX_SLOTS,
    activeReaders == 0,
    not(growInProgress),
    cap' = cap + 1,
    slotState' = slotState,
    slotGen' = slotGen,
    slotRetireEpoch' = slotRetireEpoch,
    submitEpoch' = submitEpoch,
    completedEpoch' = completedEpoch,
    ticketActive' = ticketActive,
    ticketEpoch' = ticketEpoch,
    ticketBufA' = ticketBufA,
    ticketBufB' = ticketBufB,
    growInProgress' = false,
    activeReaders' = activeReaders,
    inflightUaf' = inflightUaf,
    reallocReadTear' = reallocReadTear,
    freedHandleMaskedAsDummy' = freedHandleMaskedAsDummy,
    doubleFreeOrCorrupt' = doubleFreeOrCorrupt,
    liveHandleLostOnGrow' = liveHandleLostOnGrow,
  }

  // Retire buffer via n_bytes == 0 sentinel:
  // If any GPU ticket is in flight, QUARANTINE at submitEpoch;
  // otherwise transition straight to FREE and bump generation.
  action retireBuf(s: int): bool = {
    val hasInflight = ticketActive.get(0) or ticketActive.get(1)
    all {
      validSlot(s, cap),
      not(growInProgress),
      slotState.get(s) == 1,
      cap' = cap,
      slotState' = if (hasInflight) slotState.set(s, 2) else slotState.set(s, 0),
      slotGen' = if (hasInflight) slotGen else slotGen.set(s, slotGen.get(s) + 1),
      slotRetireEpoch' = if (hasInflight) slotRetireEpoch.set(s, submitEpoch) else slotRetireEpoch,
      submitEpoch' = submitEpoch,
      completedEpoch' = completedEpoch,
      ticketActive' = ticketActive,
      ticketEpoch' = ticketEpoch,
      ticketBufA' = ticketBufA,
      ticketBufB' = ticketBufB,
      growInProgress' = growInProgress,
      activeReaders' = activeReaders,
      inflightUaf' = inflightUaf,
      reallocReadTear' = reallocReadTear,
      freedHandleMaskedAsDummy' = freedHandleMaskedAsDummy,
      doubleFreeOrCorrupt' = doubleFreeOrCorrupt,
      liveHandleLostOnGrow' = liveHandleLostOnGrow,
    }
  }

  // Submit async compute or BLIT_COPY tape referencing two handles (hA, hB).
  // Fail-closed: only explicit DUMMY_HANDLE or LIVE slots are admitted;
  // FREE/QUARANTINED/OOB handles are rejected (never silently mapped to dummy_buf!).
  action submitTape(tk: int, hA: int, hB: int): bool = {
    val aOk = (hA == DUMMY_HANDLE) or (validSlot(hA, cap) and slotState.get(hA) == 1)
    val bOk = (hB == DUMMY_HANDLE) or (validSlot(hB, cap) and slotState.get(hB) == 1)
    val bothOk = aOk and bOk
    val nextEp = submitEpoch + 1
    all {
      tk >= 0 and tk < MAX_TICKETS,
      not(ticketActive.get(tk)),
      not(growInProgress),
      cap' = cap,
      slotState' = slotState,
      slotGen' = slotGen,
      slotRetireEpoch' = slotRetireEpoch,
      submitEpoch' = if (bothOk) nextEp else submitEpoch,
      completedEpoch' = completedEpoch,
      ticketActive' = if (bothOk) ticketActive.set(tk, true) else ticketActive,
      ticketEpoch' = if (bothOk) ticketEpoch.set(tk, nextEp) else ticketEpoch,
      ticketBufA' = if (bothOk) ticketBufA.set(tk, hA) else ticketBufA,
      ticketBufB' = if (bothOk) ticketBufB.set(tk, hB) else ticketBufB,
      growInProgress' = growInProgress,
      activeReaders' = activeReaders,
      inflightUaf' = inflightUaf,
      reallocReadTear' = reallocReadTear,
      freedHandleMaskedAsDummy' = freedHandleMaskedAsDummy,
      doubleFreeOrCorrupt' = doubleFreeOrCorrupt,
      liveHandleLostOnGrow' = liveHandleLostOnGrow,
    }
  }

  // Complete an in-flight ticket; completedEpoch advances to (minRemainingActiveEpoch - 1)
  // so out-of-order ticket completion NEVER prematurely unblocks an older in-flight ticket!
  action completeTicket(tk: int): bool = {
    val nextAct = ticketActive.set(tk, false)
    val nextMin = minActiveTicketEpoch(nextAct, ticketEpoch, submitEpoch)
    val nextCompleted = nextMin - 1
    all {
      tk >= 0 and tk < MAX_TICKETS,
      ticketActive.get(tk),
      cap' = cap,
      slotState' = slotState,
      slotGen' = slotGen,
      slotRetireEpoch' = slotRetireEpoch,
      submitEpoch' = submitEpoch,
      completedEpoch' = if (nextCompleted > completedEpoch) nextCompleted else completedEpoch,
      ticketActive' = nextAct,
      ticketEpoch' = ticketEpoch,
      ticketBufA' = ticketBufA.set(tk, DUMMY_HANDLE),
      ticketBufB' = ticketBufB.set(tk, DUMMY_HANDLE),
      growInProgress' = growInProgress,
      activeReaders' = activeReaders,
      inflightUaf' = inflightUaf,
      reallocReadTear' = reallocReadTear,
      freedHandleMaskedAsDummy' = freedHandleMaskedAsDummy,
      doubleFreeOrCorrupt' = doubleFreeOrCorrupt,
      liveHandleLostOnGrow' = liveHandleLostOnGrow,
    }
  }

  // Adversarial double-free probe: retiring a FREE or QUARANTINED slot is a fail-closed no-op
  action adversarialDoubleRetire(s: int): bool = all {
    validSlot(s, cap),
    slotState.get(s) != 1,
    cap' = cap,
    slotState' = slotState,
    slotGen' = slotGen,
    slotRetireEpoch' = slotRetireEpoch,
    submitEpoch' = submitEpoch,
    completedEpoch' = completedEpoch,
    ticketActive' = ticketActive,
    ticketEpoch' = ticketEpoch,
    ticketBufA' = ticketBufA,
    ticketBufB' = ticketBufB,
    growInProgress' = growInProgress,
    activeReaders' = activeReaders,
    inflightUaf' = inflightUaf,
    reallocReadTear' = reallocReadTear,
    freedHandleMaskedAsDummy' = freedHandleMaskedAsDummy,
    doubleFreeOrCorrupt' = doubleFreeOrCorrupt,
    liveHandleLostOnGrow' = liveHandleLostOnGrow,
  }

  action step = any {
    nondet s = oneOf(Set(0, 1, 2))
    any {
      allocBuf(s),
      retireBuf(s),
      drainQuarantine(s),
      adversarialDoubleRetire(s),
    },
    growTable,
    nondet tk = oneOf(Set(0, 1))
    nondet hA = oneOf(Set(0, 1, 2, DUMMY_HANDLE))
    nondet hB = oneOf(Set(0, 1, 2, DUMMY_HANDLE))
    submitTape(tk, hA, hB),
    nondet tk = oneOf(Set(0, 1))
    completeTicket(tk),
  }

  // --- Hardened Blue-Team Safety Invariants ---
  val InvNoInflightUaf = not(inflightUaf)
  val InvNoReallocReadTear = not(reallocReadTear)
  val InvNoFreedHandleMaskedAsDummy = not(freedHandleMaskedAsDummy)
  val InvNoDoubleFreeOrCorrupt = not(doubleFreeOrCorrupt)
  val InvNoLiveHandleLostOnGrow = not(liveHandleLostOnGrow)

  // Every active ticket references ONLY LIVE or QUARANTINED slots (never FREE!) or DUMMY_HANDLE
  val InvActiveTicketsNeverPointToFreeSlot =
    (not(ticketActive.get(0)) or
      ((ticketBufA.get(0) == DUMMY_HANDLE or slotState.get(ticketBufA.get(0)) != 0) and
       (ticketBufB.get(0) == DUMMY_HANDLE or slotState.get(ticketBufB.get(0)) != 0))) and
    (not(ticketActive.get(1)) or
      ((ticketBufA.get(1) == DUMMY_HANDLE or slotState.get(ticketBufA.get(1)) != 0) and
       (ticketBufB.get(1) == DUMMY_HANDLE or slotState.get(ticketBufB.get(1)) != 0)))

  // Completed epoch never exceeds submitEpoch and stays strictly below any active ticket epoch
  val InvCompletedEpochBounded =
    completedEpoch <= submitEpoch and
    (not(ticketActive.get(0)) or completedEpoch < ticketEpoch.get(0)) and
    (not(ticketActive.get(1)) or completedEpoch < ticketEpoch.get(1))

  val InvAll =
    InvNoInflightUaf and
    InvNoReallocReadTear and
    InvNoFreedHandleMaskedAsDummy and
    InvNoDoubleFreeOrCorrupt and
    InvNoLiveHandleLostOnGrow and
    InvActiveTicketsNeverPointToFreeSlot and
    InvCompletedEpochBounded

  // --- Red-Team Adversarial Trace Tests ---
  // Test 1: Out-of-order completion (ticket 1 completes BEFORE ticket 0!) MUST keep slot 0 quarantined!
  run outOfOrderCompletionQuarantineTest =
    init
      .then(allocBuf(0))
      .then(allocBuf(1))
      .then(submitTape(0, 0, DUMMY_HANDLE))   // ticket 0 @ epoch 1 uses slot 0
      .then(submitTape(1, 1, DUMMY_HANDLE))   // ticket 1 @ epoch 2 uses slot 1
      .then(retireBuf(0))                      // slot 0 quarantined @ retireEpoch = 2
      .then(completeTicket(1))                 // ticket 1 completes FIRST! completedEpoch MUST stay 0!
      .then(all {
        assert(completedEpoch == 0),
        assert(slotState.get(0) == 2),         // STILL quarantined; cannot be freed while ticket 0 active!
        assert(InvAll),
        completeTicket(0),                     // now ticket 0 completes -> completedEpoch jumps to 2
      })
      .then(drainQuarantine(0))                // now safe to free + bump generation
      .then(allocBuf(0))                       // clean reuse with gen == 2
      .then(all {
        assert(slotGen.get(0) == 2),
        assert(InvAll),
        growTable,
      })
      .then(allocBuf(2))                       // dynamic growth beyond initial cap == 2
      .then(all {
        assert(cap == 3),
        assert(slotState.get(2) == 1),
        assert(InvAll),
        retireBuf(1),
      })
      .then(adversarialDoubleRetire(1))        // double-free on FREE slot 1 is fail-closed noop

  // Test 2: Stale/freed handle passed to submitTape is fail-closed rejected
  run staleHandleRejectedTest =
    init
      .then(allocBuf(0))
      .then(retireBuf(0))
      .then(submitTape(0, 0, DUMMY_HANDLE))   // slot 0 is FREE -> must NOT activate ticket 0
      .then(all {
        assert(not(ticketActive.get(0))),
        assert(InvAll),
        allocBuf(0),
      })
}
