// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Generated deterministically from `dev/proofs/lean/QuintProjection/GlobalSpinlockFreeLeaseSpec.lean`
// via `LeanPoo.Quint` (`composeSpecByC4` + `QntSpec.deriveMutant` + `emitDeltaSuite`).
// Zero manual 24-variable frame boilerplate; zero shadow drift.

module global_spinlock_free_base {
  pure val WRITERS = Set(1, 2, 3)
  pure val TOTAL0 = 10
  pure val TOTAL1 = 10
  pure val RETRY_CAP = 2

  var owner: int
  var queue: List[int]
  var cancelled: Set[int]
  var handoffBroken: bool
  var mutexViolation: bool
  var fifoViolation: bool
  var wPhase: int
  var wOp: str
  var wReq0: int
  var wReq1: int
  var seq: int
  var free0: int
  var free1: int
  var leased0: int
  var leased1: int
  var liveHandles: int
  var handleReleased: bool
  var epoch: int
  var committedOps: int
  var rState: int
  var rV0: int
  var rFree0: int
  var rFree1: int
  var rRetries: int
  var tornReadObserved: bool
  var falseNegativeConserved: bool

  pure def inQueue(q: List[int], tid: int): bool =
    q.foldl(false, (acc, x) => (acc or (x == tid)))

  pure def removeFromQueue(q: List[int], tid: int): List[int] =
    q.foldl([], (acc, x) => (if ((x == tid)) acc else acc.append(x)))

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

  action writerEnqueue(tid: int): bool = all {
    tid.in(WRITERS),
    (owner != tid),
    not(inQueue(queue, tid)),
    owner' = (if (((owner == 0) and (queue.length() == 0))) tid else owner),
    queue' = (if (((owner == 0) and (queue.length() == 0))) queue else queue.append(tid)),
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

  action writerCancelQueued(tid: int): bool = all {
    tid.in(WRITERS),
    (owner != tid),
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

  action ownerBeginAcquire: bool = all {
    (owner != 0),
    (wPhase == 0),
    (free0 >= 2),
    (free1 >= 1),
    seq' = (seq + 1),
    free0' = (free0 - 2),
    free1' = (free1 - 1),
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

  action ownerFinishAcquire: bool = all {
    (owner != 0),
    (wPhase == 1),
    (wOp == "acquire"),
    leased0' = (leased0 + wReq0),
    leased1' = (leased1 + wReq1),
    liveHandles' = (liveHandles + 1),
    handleReleased' = false,
    seq' = (seq + 1),
    epoch' = (epoch + 1),
    committedOps' = (committedOps + 1),
    wPhase' = 0,
    wOp' = "none",
    wReq0' = 0,
    wReq1' = 0,
    owner' = (if ((queue.length() > 0)) queue.head() else 0),
    queue' = (if ((queue.length() > 0)) queue.tail() else []),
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

  action ownerBeginRelease: bool = all {
    (owner != 0),
    (wPhase == 0),
    (liveHandles > 0),
    (leased0 >= 2),
    (leased1 >= 1),
    seq' = (seq + 1),
    leased0' = (leased0 - 2),
    leased1' = (leased1 - 1),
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

  action ownerFinishRelease: bool = all {
    (owner != 0),
    (wPhase == 1),
    (wOp == "release"),
    free0' = (free0 + wReq0),
    free1' = (free1 + wReq1),
    liveHandles' = (liveHandles - 1),
    handleReleased' = ((liveHandles - 1) == 0),
    seq' = (seq + 1),
    epoch' = (epoch + 1),
    committedOps' = (committedOps + 1),
    wPhase' = 0,
    wOp' = "none",
    wReq0' = 0,
    wReq1' = 0,
    owner' = (if ((queue.length() > 0)) queue.head() else 0),
    queue' = (if ((queue.length() > 0)) queue.tail() else []),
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

  action readerStart: bool = all {
    (rState == 0),
    rState' = (if (((seq % 2) == 1)) 0 else 1),
    rV0' = (if (((seq % 2) == 1)) rV0 else seq),
    rFree0' = (if (((seq % 2) == 1)) rFree0 else free0),
    rFree1' = (if (((seq % 2) == 1)) rFree1 else free1),
    rRetries' = (if (((seq % 2) == 1)) (if ((rRetries >= RETRY_CAP)) 0 else (rRetries + 1)) else rRetries),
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

  action readerFinish: bool = {
    val v1 = seq
    val obs0 = (rFree0 + leased0)
    val obs1 = (rFree1 + leased1)
    all {
      (rState == 1),
      rState' = 0,
      rRetries' = (if ((v1 == rV0)) 0 else (if ((rRetries >= RETRY_CAP)) 0 else (rRetries + 1))),
      tornReadObserved' = (if ((v1 == rV0)) (tornReadObserved or ((obs0 != TOTAL0) or (obs1 != TOTAL1))) else tornReadObserved),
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
      rV0' = rV0,
      rFree0' = rFree0,
      rFree1' = rFree1,
      falseNegativeConserved' = falseNegativeConserved,
    }
  }

  action baseStep = any {
    {
      nondet tid = oneOf(WRITERS)
      writerEnqueue(tid)
    },
    {
      nondet tid = oneOf(WRITERS)
      writerCancelQueued(tid)
    },
    ownerBeginAcquire,
    ownerFinishAcquire,
    ownerBeginRelease,
    ownerFinishRelease,
    readerStart,
    readerFinish,
  }

  val invMutualExclusion = (not(mutexViolation) and not(fifoViolation))
  val invCancelHandoffSafe = not(handoffBroken)
  val invQuiescentConservation = (((seq % 2) == 0) implies and {
    (free0 >= 0),
    (free1 >= 0),
    (leased0 >= 0),
    (leased1 >= 0),
    ((free0 + leased0) == TOTAL0),
    ((free1 + leased1) == TOTAL1),
    (leased0 == (liveHandles * 2)),
    (leased1 == liveHandles)
  })
  val invEpochMonotone = ((epoch == committedOps) and (epoch >= 0))
  val invNoTornRead = not(tornReadObserved)
  val invNoFalseNegative = not(falseNegativeConserved)

  val invAll = all {
    invMutualExclusion,
    invCancelHandoffSafe,
    invQuiescentConservation,
    invEpochMonotone,
    invNoTornRead,
    invNoFalseNegative,
  }
}

module global_spinlock_free_positive {
  import global_spinlock_free_base.*

  action step = baseStep

  run positiveSmokeTest =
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
      .expect(and {
    invAll,
    (liveHandles == 0),
    (free0 == TOTAL0),
    (epoch == 2)
  })
}

module neg1_reader_skips_v1_recheck {
  import global_spinlock_free_base.*

  action buggyReaderFinish: bool = {
    val obs0 = (rFree0 + leased0)
    val obs1 = (rFree1 + leased1)
    all {
      (rState == 1),
      rState' = 0,
      rRetries' = 0,
      tornReadObserved' = (tornReadObserved or ((obs0 != TOTAL0) or (obs1 != TOTAL1))),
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
      rV0' = rV0,
      rFree0' = rFree0,
      rFree1' = rFree1,
      falseNegativeConserved' = falseNegativeConserved,
    }
  }

  action step = any {
    baseStep,
    buggyReaderFinish,
  }
}

module neg2_writer_forgets_odd_seqlock {
  import global_spinlock_free_base.*

  action ownerBeginAcquire__mut: bool = all {
    (owner != 0),
    (wPhase == 0),
    (free0 >= 2),
    (free1 >= 1),
    free0' = (free0 - 2),
    free1' = (free1 - 1),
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
    seq' = seq,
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

  action step = any {
    {
      nondet tid = oneOf(WRITERS)
      writerEnqueue(tid)
    },
    {
      nondet tid = oneOf(WRITERS)
      writerCancelQueued(tid)
    },
    ownerBeginAcquire__mut,
    ownerFinishAcquire,
    ownerBeginRelease,
    ownerFinishRelease,
    readerStart,
    readerFinish,
  }
}

module neg3_clh_bypass_mutex {
  import global_spinlock_free_base.*

  action buggyBypassGate: bool = all {
    (owner != 0),
    mutexViolation' = true,
    owner' = owner,
    queue' = queue,
    cancelled' = cancelled,
    handoffBroken' = handoffBroken,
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

  action step = any {
    baseStep,
    buggyBypassGate,
  }
}

module neg4_cancel_drops_handoff {
  import global_spinlock_free_base.*

  action buggyCancelDropsHandoff(tid: int): bool = all {
    tid.in(WRITERS),
    (owner != tid),
    inQueue(queue, tid),
    queue' = removeFromQueue(queue, tid),
    cancelled' = cancelled.union(Set(tid)),
    handoffBroken' = true,
    owner' = owner,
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

  action step = any {
    baseStep,
    {
      nondet tid = oneOf(WRITERS)
      buggyCancelDropsHandoff(tid)
    },
  }
}

module neg5_release_without_cas_double_credit {
  import global_spinlock_free_base.*

  action buggyDoubleRelease: bool = all {
    (owner != 0),
    (wPhase == 0),
    handleReleased,
    free0' = (free0 + 2),
    free1' = (free1 + 1),
    seq' = (seq + 2),
    epoch' = (epoch + 1),
    committedOps' = (committedOps + 1),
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
    leased0' = leased0,
    leased1' = leased1,
    liveHandles' = liveHandles,
    handleReleased' = handleReleased,
    rState' = rState,
    rV0' = rV0,
    rFree0' = rFree0,
    rFree1' = rFree1,
    rRetries' = rRetries,
    tornReadObserved' = tornReadObserved,
    falseNegativeConserved' = falseNegativeConserved,
  }

  action step = any {
    baseStep,
    buggyDoubleRelease,
  }
}

module neg6_fallback_returns_false_on_retry_exhaust {
  import global_spinlock_free_base.*

  action buggyReaderExhaustFalse: bool = all {
    (rState == 0),
    ((seq % 2) == 1),
    (rRetries >= RETRY_CAP),
    rRetries' = 0,
    falseNegativeConserved' = true,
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
    rState' = rState,
    rV0' = rV0,
    rFree0' = rFree0,
    rFree1' = rFree1,
    tornReadObserved' = tornReadObserved,
  }

  action step = any {
    baseStep,
    buggyReaderExhaustFalse,
  }
}
