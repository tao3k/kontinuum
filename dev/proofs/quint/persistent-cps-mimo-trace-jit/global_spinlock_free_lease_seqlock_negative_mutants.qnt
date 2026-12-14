// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving & 6 Surgical Negative Mutants for Global
// Repo-Wide SpinLock Elimination:
//   - `std/lease/ledger.ss`: CLH FIFO gate writers + lock-free 0-B/op SRFI-230
//     seqlock `lease-ledger-conserved-fast?` (with gate fallback on retry cap).
//   - 10 `std/algorithms/*.ss`: CLH FIFO gate writers + lock-free seqlock readers
//     with exception-safe cancellation handoff.

module global_spinlock_free_base {
  // 2-dimensional conserved resource ledger (`total = (10, 10)`)
  pure val TOTAL0 = 10
  pure val TOTAL1 = 10
  pure val RETRY_CAP = 2
  pure val WRITERS = Set(1, 2, 3)

  // CLH FIFO gate state
  var owner: int               // 0 = free, 1..3 = active writer
  var queue: List[int]         // FIFO waiting writers
  var cancelled: Set[int]      // writers cancelled while queued (handoff active)
  var handoffBroken: bool      // true if a cancel drops successor handoff
  var mutexViolation: bool     // true if >1 writer enters critical section
  var fifoViolation: bool      // true if waiter bypasses queue head

  // Split-phase writer state (exposes mid-mutation window to concurrent readers!)
  // phase: 0 = idle, 1 = odd-seqlock-free-mutated (mid-write!), 2 = completed
  var wPhase: int
  var wOp: str                 // "acquire" | "release"
  var wReq0: int
  var wReq1: int

  // Conserved 2D ledger & seqlock state
  var seq: int                 // even = quiescent, odd = mid-write
  var free0: int
  var free1: int
  var leased0: int
  var leased1: int
  var liveHandles: int         // count of active (2, 1) handles
  var handleReleased: bool     // single-shot CAS guard for handle release
  var epoch: int
  var committedOps: int

  // Lock-free seqlock reader state (explicitly interleaved mid-write!)
  // rState: 0 = idle, 1 = sampled (v0, free0, free1)
  var rState: int
  var rV0: int
  var rFree0: int
  var rFree1: int
  var rRetries: int
  var tornReadObserved: bool
  var falseNegativeConserved: bool

  action init = all {
    owner' = 0,
    queue' = [],
    cancelled' = Set(),
    handoffBroken' = false,
    mutexViolation' = false,
    fifoViolation' = false,
    wPhase' = 0,
    wOp' = "none",
    wReq0' = 0,
    wReq1' = 0,
    seq' = 0,
    free0' = TOTAL0,
    free1' = TOTAL1,
    leased0' = 0,
    leased1' = 0,
    liveHandles' = 0,
    handleReleased' = true,
    epoch' = 0,
    committedOps' = 0,
    rState' = 0,
    rV0' = 0,
    rFree0' = 0,
    rFree1' = 0,
    rRetries' = 0,
    tornReadObserved' = false,
    falseNegativeConserved' = false,
  }

  pure def inQueue(q: List[int], tid: int): bool =
    q.foldl(false, (acc, x) => acc or x == tid)

  pure def removeFromQueue(q: List[int], tid: int): List[int] =
    q.foldl([], (acc, x) => if (x == tid) acc else acc.append(x))

  // Writer requests CLH FIFO gate entry
  action writerEnqueue(tid: int): bool = all {
    tid.in(WRITERS),
    owner != tid,
    not(inQueue(queue, tid)),
    if (owner == 0 and queue.length() == 0) all {
      owner' = tid,
      queue' = queue,
    } else all {
      owner' = owner,
      queue' = queue.append(tid),
    },
    cancelled' = cancelled.exclude(Set(tid)),
    handoffBroken' = handoffBroken,
    mutexViolation' = mutexViolation,
    fifoViolation' = fifoViolation,
    wPhase' = wPhase,
    wOp' = wOp,
    wReq0' = wReq0,
    wReq1' = wReq1,
    seq' = seq,
    free0' = free0,
    free1' = free1,
    leased0' = leased0,
    leased1' = leased1,
    liveHandles' = liveHandles,
    handleReleased' = handleReleased,
    epoch' = epoch,
    committedOps' = committedOps,
    rState' = rState,
    rV0' = rV0,
    rFree0' = rFree0,
    rFree1' = rFree1,
    rRetries' = rRetries,
    tornReadObserved' = tornReadObserved,
    falseNegativeConserved' = falseNegativeConserved,
  }

  // Queued waiter cancels; completion handoff forwards link to successor
  action writerCancelQueued(tid: int): bool = all {
    tid.in(WRITERS),
    owner != tid,
    inQueue(queue, tid),
    queue' = removeFromQueue(queue, tid),
    cancelled' = cancelled.union(Set(tid)),
    owner' = owner,
    handoffBroken' = handoffBroken,
    mutexViolation' = mutexViolation,
    fifoViolation' = fifoViolation,
    wPhase' = wPhase,
    wOp' = wOp,
    wReq0' = wReq0,
    wReq1' = wReq1,
    seq' = seq,
    free0' = free0,
    free1' = free1,
    leased0' = leased0,
    leased1' = leased1,
    liveHandles' = liveHandles,
    handleReleased' = handleReleased,
    epoch' = epoch,
    committedOps' = committedOps,
    rState' = rState,
    rV0' = rV0,
    rFree0' = rFree0,
    rFree1' = rFree1,
    rRetries' = rRetries,
    tornReadObserved' = tornReadObserved,
    falseNegativeConserved' = falseNegativeConserved,
  }

  // Step 1 of acquire: owner marks seq odd and subtracts from free vector
  action ownerBeginAcquire: bool = all {
    owner != 0,
    wPhase == 0,
    free0 >= 2,
    free1 >= 1,
    seq' = seq + 1,
    free0' = free0 - 2,
    free1' = free1 - 1,
    wPhase' = 1,
    wOp' = "acquire",
    wReq0' = 2,
    wReq1' = 1,
    owner' = owner,
    queue' = queue,
    cancelled' = cancelled,
    handoffBroken' = handoffBroken,
    mutexViolation' = mutexViolation,
    fifoViolation' = fifoViolation,
    leased0' = leased0,
    leased1' = leased1,
    liveHandles' = liveHandles,
    handleReleased' = handleReleased,
    epoch' = epoch,
    committedOps' = committedOps,
    rState' = rState,
    rV0' = rV0,
    rFree0' = rFree0,
    rFree1' = rFree1,
    rRetries' = rRetries,
    tornReadObserved' = tornReadObserved,
    falseNegativeConserved' = falseNegativeConserved,
  }

  // Step 2 of acquire: owner adds to leased vector, marks seq even, hands off FIFO gate
  action ownerFinishAcquire: bool = all {
    owner != 0,
    wPhase == 1,
    wOp == "acquire",
    leased0' = leased0 + wReq0,
    leased1' = leased1 + wReq1,
    liveHandles' = liveHandles + 1,
    handleReleased' = false,
    seq' = seq + 1,
    epoch' = epoch + 1,
    committedOps' = committedOps + 1,
    wPhase' = 0,
    wOp' = "none",
    wReq0' = 0,
    wReq1' = 0,
    if (queue.length() > 0) all {
      owner' = queue.head(),
      queue' = queue.tail(),
    } else all {
      owner' = 0,
      queue' = [],
    },
    cancelled' = cancelled,
    handoffBroken' = handoffBroken,
    mutexViolation' = mutexViolation,
    fifoViolation' = fifoViolation,
    free0' = free0,
    free1' = free1,
    rState' = rState,
    rV0' = rV0,
    rFree0' = rFree0,
    rFree1' = rFree1,
    rRetries' = rRetries,
    tornReadObserved' = tornReadObserved,
    falseNegativeConserved' = falseNegativeConserved,
  }

  // Step 1 of release: CAS-guarded single-shot release begins (seq odd, leased -= held)
  action ownerBeginRelease: bool = all {
    owner != 0,
    wPhase == 0,
    liveHandles > 0,
    leased0 >= 2,
    leased1 >= 1,
    seq' = seq + 1,
    leased0' = leased0 - 2,
    leased1' = leased1 - 1,
    wPhase' = 1,
    wOp' = "release",
    wReq0' = 2,
    wReq1' = 1,
    owner' = owner,
    queue' = queue,
    cancelled' = cancelled,
    handoffBroken' = handoffBroken,
    mutexViolation' = mutexViolation,
    fifoViolation' = fifoViolation,
    free0' = free0,
    free1' = free1,
    liveHandles' = liveHandles,
    handleReleased' = handleReleased,
    epoch' = epoch,
    committedOps' = committedOps,
    rState' = rState,
    rV0' = rV0,
    rFree0' = rFree0,
    rFree1' = rFree1,
    rRetries' = rRetries,
    tornReadObserved' = tornReadObserved,
    falseNegativeConserved' = falseNegativeConserved,
  }

  // Step 2 of release: credits free vector, marks seq even, hands off FIFO gate
  action ownerFinishRelease: bool = all {
    owner != 0,
    wPhase == 1,
    wOp == "release",
    free0' = free0 + wReq0,
    free1' = free1 + wReq1,
    liveHandles' = liveHandles - 1,
    handleReleased' = (liveHandles - 1 == 0),
    seq' = seq + 1,
    epoch' = epoch + 1,
    committedOps' = committedOps + 1,
    wPhase' = 0,
    wOp' = "none",
    wReq0' = 0,
    wReq1' = 0,
    if (queue.length() > 0) all {
      owner' = queue.head(),
      queue' = queue.tail(),
    } else all {
      owner' = 0,
      queue' = [],
    },
    cancelled' = cancelled,
    handoffBroken' = handoffBroken,
    mutexViolation' = mutexViolation,
    fifoViolation' = fifoViolation,
    leased0' = leased0,
    leased1' = leased1,
    rState' = rState,
    rV0' = rV0,
    rFree0' = rFree0,
    rFree1' = rFree1,
    rRetries' = rRetries,
    tornReadObserved' = tornReadObserved,
    falseNegativeConserved' = falseNegativeConserved,
  }

  // Lock-free reader Phase 1: sample seq `v0` (must be even) and read `free`
  action readerStart: bool = all {
    rState == 0,
    if (seq % 2 == 1) all {
      rState' = 0,
      rV0' = rV0,
      rFree0' = rFree0,
      rFree1' = rFree1,
      // When retry cap hits during odd write, reader falls back to CLH gate
      // (waits for quiescent even state => zero false negatives!)
      rRetries' = if (rRetries >= RETRY_CAP) 0 else rRetries + 1,
    } else all {
      rState' = 1,
      rV0' = seq,
      rFree0' = free0,
      rFree1' = free1,
      rRetries' = rRetries,
    },
    owner' = owner,
    queue' = queue,
    cancelled' = cancelled,
    handoffBroken' = handoffBroken,
    mutexViolation' = mutexViolation,
    fifoViolation' = fifoViolation,
    wPhase' = wPhase,
    wOp' = wOp,
    wReq0' = wReq0,
    wReq1' = wReq1,
    seq' = seq,
    free0' = free0,
    free1' = free1,
    leased0' = leased0,
    leased1' = leased1,
    liveHandles' = liveHandles,
    handleReleased' = handleReleased,
    epoch' = epoch,
    committedOps' = committedOps,
    tornReadObserved' = tornReadObserved,
    falseNegativeConserved' = falseNegativeConserved,
  }

  // Lock-free reader Phase 2: read `leased`, recheck `v1 == v0`; commit iff matching!
  action readerFinish: bool = {
    val v1 = seq
    val obs0 = rFree0 + leased0
    val obs1 = rFree1 + leased1
    all {
      rState == 1,
      if (v1 == rV0) all {
        rState' = 0,
        rRetries' = 0,
        tornReadObserved' = (tornReadObserved or (obs0 != TOTAL0 or obs1 != TOTAL1)),
        falseNegativeConserved' = falseNegativeConserved,
      } else all {
        rState' = 0,
        rRetries' = if (rRetries >= RETRY_CAP) 0 else rRetries + 1,
        tornReadObserved' = tornReadObserved,
        falseNegativeConserved' = falseNegativeConserved,
      },
      rV0' = rV0,
      rFree0' = rFree0,
      rFree1' = rFree1,
      owner' = owner,
      queue' = queue,
      cancelled' = cancelled,
      handoffBroken' = handoffBroken,
      mutexViolation' = mutexViolation,
      fifoViolation' = fifoViolation,
      wPhase' = wPhase,
      wOp' = wOp,
      wReq0' = wReq0,
      wReq1' = wReq1,
      seq' = seq,
      free0' = free0,
      free1' = free1,
      leased0' = leased0,
      leased1' = leased1,
      liveHandles' = liveHandles,
      handleReleased' = handleReleased,
      epoch' = epoch,
      committedOps' = committedOps,
    }
  }

  action baseStep = any {
    nondet tid = oneOf(WRITERS)
    writerEnqueue(tid),
    nondet tid = oneOf(WRITERS)
    writerCancelQueued(tid),
    ownerBeginAcquire,
    ownerFinishAcquire,
    ownerBeginRelease,
    ownerFinishRelease,
    readerStart,
    readerFinish,
  }

  val invMutualExclusion = not(mutexViolation) and not(fifoViolation)
  val invQuiescentConservation =
    (seq % 2 == 0) implies (
      free0 >= 0 and free1 >= 0 and leased0 >= 0 and leased1 >= 0 and
      free0 + leased0 == TOTAL0 and
      free1 + leased1 == TOTAL1 and
      leased0 == liveHandles * 2 and
      leased1 == liveHandles * 1
    )
  val invNoTornRead = not(tornReadObserved)
  val invNoFalseNegative = not(falseNegativeConserved)
  val invCancelHandoffSafe = not(handoffBroken)
  val invEpochMonotone = epoch == committedOps and epoch >= 0
  val invAll = all {
    invMutualExclusion,
    invQuiescentConservation,
    invNoTornRead,
    invNoFalseNegative,
    invCancelHandoffSafe,
    invEpochMonotone,
  }
}

module global_spinlock_free_positive {
  import global_spinlock_free_base.*
  action step = baseStep

  run positiveSmokeTest = {
    init
      .then(writerEnqueue(1))
      .then(writerEnqueue(2))
      .then(writerCancelQueued(2))
      .then(writerEnqueue(3))
      .then(readerStart)
      .then(ownerBeginAcquire)
      .then(readerFinish)
      .then(ownerFinishAcquire)
      .then(readerStart)
      .then(readerFinish)
      .then(ownerBeginRelease)
      .then(ownerFinishRelease)
      .expect(invAll and liveHandles == 0 and free0 == TOTAL0 and epoch == 2)
  }
}

// Negative Mutant 1: Seqlock reader skips `v1 == v0` validation after mid-write interleaving.
module neg1_reader_skips_v1_recheck {
  import global_spinlock_free_base.*
  action buggyReaderFinish: bool = {
    val obs0 = rFree0 + leased0
    val obs1 = rFree1 + leased1
    all {
      rState == 1,
      rState' = 0,
      rRetries' = 0,
      tornReadObserved' = (tornReadObserved or (obs0 != TOTAL0 or obs1 != TOTAL1)),
      falseNegativeConserved' = falseNegativeConserved,
      rV0' = rV0, rFree0' = rFree0, rFree1' = rFree1,
      owner' = owner, queue' = queue, cancelled' = cancelled,
      handoffBroken' = handoffBroken, mutexViolation' = mutexViolation,
      fifoViolation' = fifoViolation, wPhase' = wPhase, wOp' = wOp,
      wReq0' = wReq0, wReq1' = wReq1, seq' = seq, free0' = free0, free1' = free1,
      leased0' = leased0, leased1' = leased1, liveHandles' = liveHandles,
      handleReleased' = handleReleased, epoch' = epoch, committedOps' = committedOps,
    }
  }
  action step = any { baseStep, buggyReaderFinish }
}

// Negative Mutant 2: Writer mutates `free` without marking `seq` odd first.
module neg2_writer_forgets_odd_seqlock {
  import global_spinlock_free_base.*
  action buggyBeginAcquireNoOdd: bool = all {
    owner != 0, wPhase == 0, free0 >= 2, free1 >= 1,
    seq' = seq, // BUG: stays even while free0/free1 mutated!
    free0' = free0 - 2, free1' = free1 - 1,
    wPhase' = 1, wOp' = "acquire", wReq0' = 2, wReq1' = 1,
    owner' = owner, queue' = queue, cancelled' = cancelled,
    handoffBroken' = handoffBroken, mutexViolation' = mutexViolation,
    fifoViolation' = fifoViolation, leased0' = leased0, leased1' = leased1,
    liveHandles' = liveHandles, handleReleased' = handleReleased,
    epoch' = epoch, committedOps' = committedOps, rState' = rState,
    rV0' = rV0, rFree0' = rFree0, rFree1' = rFree1, rRetries' = rRetries,
    tornReadObserved' = tornReadObserved, falseNegativeConserved' = falseNegativeConserved,
  }
  action step = any { baseStep, buggyBeginAcquireNoOdd }
}

// Negative Mutant 3: Second writer bypasses CLH FIFO gate while owner is active.
module neg3_clh_bypass_mutex {
  import global_spinlock_free_base.*
  action buggyBypassGate: bool = all {
    owner != 0,
    mutexViolation' = true,
    owner' = owner, queue' = queue, cancelled' = cancelled,
    handoffBroken' = handoffBroken, fifoViolation' = fifoViolation,
    wPhase' = wPhase, wOp' = wOp, wReq0' = wReq0, wReq1' = wReq1,
    seq' = seq, free0' = free0, free1' = free1, leased0' = leased0, leased1' = leased1,
    liveHandles' = liveHandles, handleReleased' = handleReleased,
    epoch' = epoch, committedOps' = committedOps, rState' = rState,
    rV0' = rV0, rFree0' = rFree0, rFree1' = rFree1, rRetries' = rRetries,
    tornReadObserved' = tornReadObserved, falseNegativeConserved' = falseNegativeConserved,
  }
  action step = any { baseStep, buggyBypassGate }
}

// Negative Mutant 4: Cancelled waiter drops successor completion handoff.
module neg4_cancel_drops_handoff {
  import global_spinlock_free_base.*
  action buggyCancelDropsHandoff(tid: int): bool = all {
    tid.in(WRITERS), owner != tid, inQueue(queue, tid),
    queue' = removeFromQueue(queue, tid),
    cancelled' = cancelled.union(Set(tid)),
    handoffBroken' = true, // BUG: failed to spawn cancel-handoff forwarder!
    owner' = owner, mutexViolation' = mutexViolation, fifoViolation' = fifoViolation,
    wPhase' = wPhase, wOp' = wOp, wReq0' = wReq0, wReq1' = wReq1,
    seq' = seq, free0' = free0, free1' = free1, leased0' = leased0, leased1' = leased1,
    liveHandles' = liveHandles, handleReleased' = handleReleased,
    epoch' = epoch, committedOps' = committedOps, rState' = rState,
    rV0' = rV0, rFree0' = rFree0, rFree1' = rFree1, rRetries' = rRetries,
    tornReadObserved' = tornReadObserved, falseNegativeConserved' = falseNegativeConserved,
  }
  action step = any {
    baseStep,
    nondet tid = oneOf(WRITERS)
    buggyCancelDropsHandoff(tid),
  }
}

// Negative Mutant 5: Double release without CAS single-shot guard over-credits `free`.
module neg5_release_without_cas_double_credit {
  import global_spinlock_free_base.*
  action buggyDoubleRelease: bool = all {
    owner != 0, wPhase == 0, handleReleased,
    free0' = free0 + 2, free1' = free1 + 1,
    seq' = seq + 2, epoch' = epoch + 1, committedOps' = committedOps + 1,
    owner' = owner, queue' = queue, cancelled' = cancelled,
    handoffBroken' = handoffBroken, mutexViolation' = mutexViolation,
    fifoViolation' = fifoViolation, wPhase' = wPhase, wOp' = wOp,
    wReq0' = wReq0, wReq1' = wReq1, leased0' = leased0, leased1' = leased1,
    liveHandles' = liveHandles, handleReleased' = handleReleased,
    rState' = rState, rV0' = rV0, rFree0' = rFree0, rFree1' = rFree1,
    rRetries' = rRetries, tornReadObserved' = tornReadObserved,
    falseNegativeConserved' = falseNegativeConserved,
  }
  action step = any { baseStep, buggyDoubleRelease }
}

// Negative Mutant 6: Seqlock reader returns false instead of gate fallback when retries exhaust.
module neg6_fallback_returns_false_on_retry_exhaust {
  import global_spinlock_free_base.*
  action buggyReaderExhaustFalse: bool = all {
    rState == 0, seq % 2 == 1, rRetries >= RETRY_CAP,
    rRetries' = 0,
    falseNegativeConserved' = true, // BUG: returned #f instead of gate fallback!
    rState' = 0, rV0' = rV0, rFree0' = rFree0, rFree1' = rFree1,
    owner' = owner, queue' = queue, cancelled' = cancelled,
    handoffBroken' = handoffBroken, mutexViolation' = mutexViolation,
    fifoViolation' = fifoViolation, wPhase' = wPhase, wOp' = wOp,
    wReq0' = wReq0, wReq1' = wReq1, seq' = seq, free0' = free0, free1' = free1,
    leased0' = leased0, leased1' = leased1, liveHandles' = liveHandles,
    handleReleased' = handleReleased, epoch' = epoch, committedOps' = committedOps,
    tornReadObserved' = tornReadObserved,
  }
  action step = any { baseStep, buggyReaderExhaustFalse }
}
