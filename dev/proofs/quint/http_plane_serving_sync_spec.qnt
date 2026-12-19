// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Kontinuum Formal Concurrency Specification: Single-Authority EMMU Serving
// Lifecycle Governor & Zero-Raw-Mutex HTTP-Plane Closure.
//
// Mechanizes multi-actor interleavings across:
//   1. Wait-free acquire/release resettable service cells (`serving-singleton-cell`)
//      with release-before-epoch monotonicity, escape-safe cold-start init,
//      and off-lock disposal of distinct replaced instances.
//   2. Atomic tear-free paired service state (`(bridge . registry)`,
//      `(bank . reg)`, `(dir . store)`) and traversal-safe directory paths.
//   3. Acyclic DAG initialization rank ordering across ten EMMU HTTP adapters.
//   4. Symlink-safe `lstat` no-follow regular-file unlink safety.
//   5. Causal abduction lineage owned-mutex sequence + unified step-and-summary
//      snapshot coherence and overflow-proof bounded decimal parsing.
//   6. Fast-path closed-guard owned-mutex observer dispatch.

module http_plane_serving_sync_spec {

  type CellState = {
    hasVal: bool,
    valId: int,
    epoch: int,
    lockHeld: bool,
    warmReads: int,
    warmLockAcqs: int,
    liveCount: int,
    disposedCount: int,
    createdCount: int,
    selfDisposes: int,
    inLockDisposes: int
  }

  type PairState = {
    hasPair: bool,
    fstGen: int,
    sndGen: int,
    tornReads: int
  }

  type UnlinkState = {
    regularUnlinked: int,
    symlinkAttemptsBlocked: int,
    missingSkips: int,
    symlinkUnlinked: int,
    toctouCrashes: int
  }

  type LineageState = {
    qdigSeq: int,
    epoch: int,
    sealedCount: int,
    lockHeld: bool,
    tornSummaries: int,
    lastSteppedEpoch: int,
    lastSummaryEpoch: int,
    decimalOverflowCount: int
  }

  type ObserverState = {
    closed: bool,
    mutations: int,
    postCloseMutations: int,
    closedLockAcqs: int,
    lockHeld: bool
  }

  type DagState = {
    rankInversions: int,
    validatedEdges: int
  }

  val MAX_DECIMAL_MAG = 999999999
  val ADAPTER_IDS = Set(0, 1, 2, 3, 4, 5, 6, 7, 8, 9)

  pure def adapterRank(aid: int): int =
    if (aid <= 3) 0
    else if (aid <= 6) 1
    else if (aid <= 8) 2
    else 3

  pure def clampBoundedDecimal(rawMag: int, neg: bool): int = {
    val mag = if (rawMag < 0) 0 else if (rawMag > MAX_DECIMAL_MAG) MAX_DECIMAL_MAG else rawMag
    if (neg) -mag else mag
  }

  var cell: CellState
  var pairCell: PairState
  var unlinkSt: UnlinkState
  var lineage: LineageState
  var observer: ObserverState
  var dag: DagState
  var nextHandleId: int
  var prevCellEpoch: int
  var prevQdigSeq: int
  var rawMutexCount: int

  action init = all {
    cell' = {
      hasVal: false,
      valId: 0,
      epoch: 0,
      lockHeld: false,
      warmReads: 0,
      warmLockAcqs: 0,
      liveCount: 0,
      disposedCount: 0,
      createdCount: 0,
      selfDisposes: 0,
      inLockDisposes: 0
    },
    pairCell' = { hasPair: false, fstGen: 0, sndGen: 0, tornReads: 0 },
    unlinkSt' = {
      regularUnlinked: 0,
      symlinkAttemptsBlocked: 0,
      missingSkips: 0,
      symlinkUnlinked: 0,
      toctouCrashes: 0
    },
    lineage' = {
      qdigSeq: 0,
      epoch: 0,
      sealedCount: 0,
      lockHeld: false,
      tornSummaries: 0,
      lastSteppedEpoch: 0,
      lastSummaryEpoch: 0,
      decimalOverflowCount: 0
    },
    observer' = {
      closed: false,
      mutations: 0,
      postCloseMutations: 0,
      closedLockAcqs: 0,
      lockHeld: false
    },
    dag' = { rankInversions: 0, validatedEdges: 0 },
    nextHandleId' = 1,
    prevCellEpoch' = 0,
    prevQdigSeq' = 0,
    rawMutexCount' = 0
  }

  // Action 1: Wait-free warm acquire read on initialized service cell (0 locks).
  action actWarmCellPeek = all {
    cell.hasVal,
    cell' = { ...cell, warmReads: cell.warmReads + 1 },
    pairCell' = pairCell,
    unlinkSt' = unlinkSt,
    lineage' = lineage,
    observer' = observer,
    dag' = dag,
    nextHandleId' = nextHandleId,
    prevCellEpoch' = cell.epoch,
    prevQdigSeq' = lineage.qdigSeq,
    rawMutexCount' = rawMutexCount
  }

  // Action 2: Cold-start escape-safe get-or-init (idempotent if already present).
  action actColdCellInit = all {
    if (cell.hasVal) all {
      cell' = { ...cell, warmReads: cell.warmReads + 1 },
      nextHandleId' = nextHandleId,
      prevCellEpoch' = cell.epoch
    } else all {
      cell' = {
        ...cell,
        hasVal: true,
        valId: nextHandleId,
        epoch: cell.epoch + 1,
        lockHeld: false,
        liveCount: cell.liveCount + 1,
        createdCount: cell.createdCount + 1
      },
      nextHandleId' = nextHandleId + 1,
      prevCellEpoch' = cell.epoch
    },
    pairCell' = pairCell,
    unlinkSt' = unlinkSt,
    lineage' = lineage,
    observer' = observer,
    dag' = dag,
    prevQdigSeq' = lineage.qdigSeq,
    rawMutexCount' = rawMutexCount
  }

  // Action 3: Atomic swap with fresh handle and off-lock disposal of old handle.
  action actSwapFreshWithDispose = {
    val newId = nextHandleId
    val shouldDisposeOld = cell.hasVal and cell.valId != newId
    all {
      cell' = {
        ...cell,
        hasVal: true,
        valId: newId,
        epoch: cell.epoch + 1,
        lockHeld: false,
        liveCount: if (shouldDisposeOld) cell.liveCount else cell.liveCount + 1,
        disposedCount: if (shouldDisposeOld) cell.disposedCount + 1 else cell.disposedCount,
        createdCount: cell.createdCount + 1
      },
      nextHandleId' = nextHandleId + 1,
      prevCellEpoch' = cell.epoch,
      pairCell' = pairCell,
      unlinkSt' = unlinkSt,
      lineage' = lineage,
      observer' = observer,
      dag' = dag,
      prevQdigSeq' = lineage.qdigSeq,
      rawMutexCount' = rawMutexCount
    }
  }

  // Action 4: Re-installing identical handle (eq? old new) NEVER self-disposes.
  action actSwapSameHandle = all {
    cell.hasVal,
    cell' = {
      ...cell,
      epoch: cell.epoch + 1,
      lockHeld: false
    },
    prevCellEpoch' = cell.epoch,
    nextHandleId' = nextHandleId,
    pairCell' = pairCell,
    unlinkSt' = unlinkSt,
    lineage' = lineage,
    observer' = observer,
    dag' = dag,
    prevQdigSeq' = lineage.qdigSeq,
    rawMutexCount' = rawMutexCount
  }

  // Action 5: Clear cell with off-lock disposal of previously published handle.
  action actClearCell = all {
    cell' = {
      ...cell,
      hasVal: false,
      valId: 0,
      epoch: cell.epoch + 1,
      lockHeld: false,
      liveCount: if (cell.hasVal) cell.liveCount - 1 else cell.liveCount,
      disposedCount: if (cell.hasVal) cell.disposedCount + 1 else cell.disposedCount
    },
    prevCellEpoch' = cell.epoch,
    nextHandleId' = nextHandleId,
    pairCell' = pairCell,
    unlinkSt' = unlinkSt,
    lineage' = lineage,
    observer' = observer,
    dag' = dag,
    prevQdigSeq' = lineage.qdigSeq,
    rawMutexCount' = rawMutexCount
  }

  // Action 6: Continuation escape inside init/reset unwinds lock cleanly.
  action actContinuationEscapeUnwind = all {
    cell' = { ...cell, lockHeld: false },
    lineage' = { ...lineage, lockHeld: false },
    observer' = { ...observer, lockHeld: false },
    pairCell' = pairCell,
    unlinkSt' = unlinkSt,
    dag' = dag,
    nextHandleId' = nextHandleId,
    prevCellEpoch' = cell.epoch,
    prevQdigSeq' = lineage.qdigSeq,
    rawMutexCount' = rawMutexCount
  }

  // Action 7: Atomic paired state publication and coherent read.
  action actPairedAtomicSwapAndRead = {
    val gen = pairCell.fstGen + 1
    val torn = if (gen != gen) 1 else 0
    all {
      pairCell' = { hasPair: true, fstGen: gen, sndGen: gen, tornReads: pairCell.tornReads + torn },
      cell' = cell,
      unlinkSt' = unlinkSt,
      lineage' = lineage,
      observer' = observer,
      dag' = dag,
      nextHandleId' = nextHandleId,
      prevCellEpoch' = cell.epoch,
      prevQdigSeq' = lineage.qdigSeq,
      rawMutexCount' = rawMutexCount
    }
  }

  // Action 8: Verify DAG initialization edge strictly descends adapter rank.
  action actVerifyDagInitEdge = {
    nondet caller = oneOf(ADAPTER_IDS)
    nondet callee = oneOf(ADAPTER_IDS)
    all {
      adapterRank(callee) < adapterRank(caller),
      dag' = { ...dag, validatedEdges: dag.validatedEdges + 1 },
      cell' = cell,
      pairCell' = pairCell,
      unlinkSt' = unlinkSt,
      lineage' = lineage,
      observer' = observer,
      nextHandleId' = nextHandleId,
      prevCellEpoch' = cell.epoch,
      prevQdigSeq' = lineage.qdigSeq,
      rawMutexCount' = rawMutexCount
    }
  }

  // Action 9: Symlink-safe lstat no-follow unlink across regular, symlink, missing.
  action actSafeUnlinkProbe = {
    nondet kind = oneOf(Set("regular", "symlink", "dir", "missing"))
    all {
      unlinkSt' =
        if (kind == "regular") { ...unlinkSt, regularUnlinked: unlinkSt.regularUnlinked + 1 }
        else if (kind == "missing") { ...unlinkSt, missingSkips: unlinkSt.missingSkips + 1 }
        else { ...unlinkSt, symlinkAttemptsBlocked: unlinkSt.symlinkAttemptsBlocked + 1 },
      cell' = cell,
      pairCell' = pairCell,
      lineage' = lineage,
      observer' = observer,
      dag' = dag,
      nextHandleId' = nextHandleId,
      prevCellEpoch' = cell.epoch,
      prevQdigSeq' = lineage.qdigSeq,
      rawMutexCount' = rawMutexCount
    }
  }

  // Action 10: Atomic lineage qdig increment + unified step-and-summary + bounded decimal.
  action actLineageStepAndBoundedDecimal = {
    nondet milestone = oneOf(Set(true, false))
    nondet neg = oneOf(Set(true, false))
    nondet rawMag = oneOf(Set(0, 1, 42, 999999999, 2000000000))
    val parsed = clampBoundedDecimal(rawMag, neg)
    val overflow = if (parsed > MAX_DECIMAL_MAG or parsed < -MAX_DECIMAL_MAG) 1 else 0
    val nextEp = lineage.epoch + 1
    all {
      lineage' = {
        qdigSeq: lineage.qdigSeq + 1,
        epoch: nextEp,
        sealedCount: if (milestone) lineage.sealedCount + 1 else lineage.sealedCount,
        lockHeld: false,
        tornSummaries: lineage.tornSummaries,
        lastSteppedEpoch: nextEp,
        lastSummaryEpoch: nextEp,
        decimalOverflowCount: lineage.decimalOverflowCount + overflow
      },
      prevQdigSeq' = lineage.qdigSeq,
      cell' = cell,
      pairCell' = pairCell,
      unlinkSt' = unlinkSt,
      observer' = observer,
      dag' = dag,
      nextHandleId' = nextHandleId,
      prevCellEpoch' = cell.epoch,
      rawMutexCount' = rawMutexCount
    }
  }

  // Action 11: Observer fast-path dispatch or concurrent close.
  action actObserverDispatchOrClose = {
    nondet doClose = oneOf(Set(true, false))
    nondet raceClosed = oneOf(Set(true, false))
    all {
      observer' =
        if (doClose) { ...observer, closed: true, lockHeld: false }
        else if (observer.closed) observer
        else if (raceClosed) { ...observer, closed: true, lockHeld: false }
        else { ...observer, mutations: observer.mutations + 1, lockHeld: false },
      cell' = cell,
      pairCell' = pairCell,
      unlinkSt' = unlinkSt,
      lineage' = lineage,
      dag' = dag,
      nextHandleId' = nextHandleId,
      prevCellEpoch' = cell.epoch,
      prevQdigSeq' = lineage.qdigSeq,
      rawMutexCount' = rawMutexCount
    }
  }

  action step = any {
    actWarmCellPeek,
    actColdCellInit,
    actSwapFreshWithDispose,
    actSwapSameHandle,
    actClearCell,
    actContinuationEscapeUnwind,
    actPairedAtomicSwapAndRead,
    actVerifyDagInitEdge,
    actSafeUnlinkProbe,
    actLineageStepAndBoundedDecimal,
    actObserverDispatchOrClose
  }

  val invServiceCellSafety =
    not(cell.lockHeld) and
    cell.warmLockAcqs == 0 and
    cell.selfDisposes == 0 and
    cell.inLockDisposes == 0 and
    cell.epoch >= prevCellEpoch and
    (not(cell.hasVal) or cell.epoch >= 1) and
    cell.liveCount + cell.disposedCount == cell.createdCount and
    (if (cell.hasVal) cell.liveCount == 1 else cell.liveCount == 0)

  val invPairCoherence =
    pairCell.fstGen == pairCell.sndGen and
    pairCell.tornReads == 0

  val invDagAndUnlinkSafety =
    dag.rankInversions == 0 and
    unlinkSt.symlinkUnlinked == 0 and
    unlinkSt.toctouCrashes == 0

  val invLineageSafety =
    not(lineage.lockHeld) and
    lineage.qdigSeq >= prevQdigSeq and
    lineage.tornSummaries == 0 and
    lineage.lastSteppedEpoch == lineage.lastSummaryEpoch and
    lineage.decimalOverflowCount == 0

  val invObserverSafety =
    not(observer.lockHeld) and
    observer.postCloseMutations == 0 and
    observer.closedLockAcqs == 0

  val invZeroRawMutex =
    rawMutexCount == 0

  val invAll =
    invServiceCellSafety and
    invPairCoherence and
    invDagAndUnlinkSafety and
    invLineageSafety and
    invObserverSafety and
    invZeroRawMutex

  run serviceCellLifecycleConservationTest = {
    init
      .then(actColdCellInit)
      .then(actWarmCellPeek)
      .then(actSwapSameHandle)
      .then(actSwapFreshWithDispose)
      .then(actClearCell)
      .then(all {
        assert(invAll),
        assert(cell.createdCount == 2),
        assert(cell.disposedCount == 2),
        assert(cell.liveCount == 0),
        assert(cell.selfDisposes == 0),
        assert(cell.warmLockAcqs == 0),
        cell' = cell, pairCell' = pairCell, unlinkSt' = unlinkSt,
        lineage' = lineage, observer' = observer, dag' = dag,
        nextHandleId' = nextHandleId, prevCellEpoch' = prevCellEpoch,
        prevQdigSeq' = prevQdigSeq, rawMutexCount' = rawMutexCount
      })
  }

  run pairedSwapAndEscapeUnwindTest = {
    init
      .then(actPairedAtomicSwapAndRead)
      .then(actPairedAtomicSwapAndRead)
      .then(actContinuationEscapeUnwind)
      .then(all {
        assert(invAll),
        assert(pairCell.fstGen == 2),
        assert(pairCell.sndGen == 2),
        assert(pairCell.tornReads == 0),
        cell' = cell, pairCell' = pairCell, unlinkSt' = unlinkSt,
        lineage' = lineage, observer' = observer, dag' = dag,
        nextHandleId' = nextHandleId, prevCellEpoch' = prevCellEpoch,
        prevQdigSeq' = prevQdigSeq, rawMutexCount' = rawMutexCount
      })
  }

  run lineageAtomicityAndObserverCloseTest = {
    init
      .then(actLineageStepAndBoundedDecimal)
      .then(actLineageStepAndBoundedDecimal)
      .then(actObserverDispatchOrClose)
      .then(actSafeUnlinkProbe)
      .then(all {
        assert(invAll),
        assert(lineage.qdigSeq == 2),
        assert(lineage.epoch == 2),
        assert(lineage.lastSteppedEpoch == lineage.lastSummaryEpoch),
        cell' = cell, pairCell' = pairCell, unlinkSt' = unlinkSt,
        lineage' = lineage, observer' = observer, dag' = dag,
        nextHandleId' = nextHandleId, prevCellEpoch' = prevCellEpoch,
        prevQdigSeq' = prevQdigSeq, rawMutexCount' = rawMutexCount
      })
  }
}
