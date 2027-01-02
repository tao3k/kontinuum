// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Interleaved Multi-Actor Model for Single-Authority Epistemic Fabric Session,
// Zero-Raw-Mutex Storage/Transport, and Atomic Epoch-Ledger Convergence.

module emmu_kv_fabric_session_spec {
  var rawMutexCount: int
  var sessionSteps: int
  var sessionNodes: int
  var lastObsSteps: int
  var lastObsNodes: int
  var tornTelemetryCount: int

  var arenaOpen: bool
  var arenaIsFile: bool
  var arenaOwnedPath: int
  var arenaBufPinned: bool
  var arenaUnlinks: int
  var unownedUnlinkCount: int

  var bundleHasActive: bool
  var bundleActiveGen: int
  var bundlePrevGen: int
  var bundleMaxGen: int
  var bundleCanRollback: bool
  var bundleActiveTickets: int
  var bundleInactiveTickets: int
  var bundleResurrections: int
  var bundleDowngrades: int

  var diskEpoch: int
  var epochRegressions: int

  var memoClosed: bool
  var memoLiveTraces: int
  var memoRetainedSlots: int
  var forcedOobCount: int

  var ringClosed: bool
  var ringEpoch: int

  action init = all {
    rawMutexCount' = 0,
    sessionSteps' = 0,
    sessionNodes' = 0,
    lastObsSteps' = 0,
    lastObsNodes' = 0,
    tornTelemetryCount' = 0,
    arenaOpen' = true,
    arenaIsFile' = true,
    arenaOwnedPath' = 101,
    arenaBufPinned' = true,
    arenaUnlinks' = 0,
    unownedUnlinkCount' = 0,
    bundleHasActive' = false,
    bundleActiveGen' = 0,
    bundlePrevGen' = 0,
    bundleMaxGen' = 0,
    bundleCanRollback' = false,
    bundleActiveTickets' = 0,
    bundleInactiveTickets' = 0,
    bundleResurrections' = 0,
    bundleDowngrades' = 0,
    diskEpoch' = 0,
    epochRegressions' = 0,
    memoClosed' = false,
    memoLiveTraces' = 0,
    memoRetainedSlots' = 0,
    forcedOobCount' = 0,
    ringClosed' = false,
    ringEpoch' = 1,
  }

  action sessionExecuteTurn(addedNodes: int): bool = all {
    addedNodes >= 0,
    addedNodes <= 4,
    sessionSteps' = sessionSteps + 1,
    sessionNodes' = sessionNodes + addedNodes,
    lastObsSteps' = lastObsSteps,
    lastObsNodes' = lastObsNodes,
    tornTelemetryCount' = tornTelemetryCount,
    rawMutexCount' = rawMutexCount,
    arenaOpen' = arenaOpen,
    arenaIsFile' = arenaIsFile,
    arenaOwnedPath' = arenaOwnedPath,
    arenaBufPinned' = arenaBufPinned,
    arenaUnlinks' = arenaUnlinks,
    unownedUnlinkCount' = unownedUnlinkCount,
    bundleHasActive' = bundleHasActive,
    bundleActiveGen' = bundleActiveGen,
    bundlePrevGen' = bundlePrevGen,
    bundleMaxGen' = bundleMaxGen,
    bundleCanRollback' = bundleCanRollback,
    bundleActiveTickets' = bundleActiveTickets,
    bundleInactiveTickets' = bundleInactiveTickets,
    bundleResurrections' = bundleResurrections,
    bundleDowngrades' = bundleDowngrades,
    diskEpoch' = diskEpoch,
    epochRegressions' = epochRegressions,
    memoClosed' = memoClosed,
    memoLiveTraces' = memoLiveTraces,
    memoRetainedSlots' = memoRetainedSlots,
    forcedOobCount' = forcedOobCount,
    ringClosed' = ringClosed,
    ringEpoch' = ringEpoch,
  }

  action sessionReadTelemetryLocked: bool = all {
    lastObsSteps' = sessionSteps,
    lastObsNodes' = sessionNodes,
    tornTelemetryCount' = tornTelemetryCount,
    sessionSteps' = sessionSteps,
    sessionNodes' = sessionNodes,
    rawMutexCount' = rawMutexCount,
    arenaOpen' = arenaOpen,
    arenaIsFile' = arenaIsFile,
    arenaOwnedPath' = arenaOwnedPath,
    arenaBufPinned' = arenaBufPinned,
    arenaUnlinks' = arenaUnlinks,
    unownedUnlinkCount' = unownedUnlinkCount,
    bundleHasActive' = bundleHasActive,
    bundleActiveGen' = bundleActiveGen,
    bundlePrevGen' = bundlePrevGen,
    bundleMaxGen' = bundleMaxGen,
    bundleCanRollback' = bundleCanRollback,
    bundleActiveTickets' = bundleActiveTickets,
    bundleInactiveTickets' = bundleInactiveTickets,
    bundleResurrections' = bundleResurrections,
    bundleDowngrades' = bundleDowngrades,
    diskEpoch' = diskEpoch,
    epochRegressions' = epochRegressions,
    memoClosed' = memoClosed,
    memoLiveTraces' = memoLiveTraces,
    memoRetainedSlots' = memoRetainedSlots,
    forcedOobCount' = forcedOobCount,
    ringClosed' = ringClosed,
    ringEpoch' = ringEpoch,
  }

  action arenaCloseAttempt(reqPath: int, doUnlink: bool): bool = all {
    val exactOnceWon = arenaOpen
    val pathMatches = (reqPath == 0) or (reqPath == arenaOwnedPath)
    val shouldUnlink = exactOnceWon and arenaIsFile and doUnlink and pathMatches
    all {
      arenaOpen' = false,
      arenaBufPinned' = false,
      arenaUnlinks' = if (shouldUnlink) arenaUnlinks + 1 else arenaUnlinks,
      unownedUnlinkCount' = unownedUnlinkCount,
      arenaIsFile' = arenaIsFile,
      arenaOwnedPath' = arenaOwnedPath,
      rawMutexCount' = rawMutexCount,
      sessionSteps' = sessionSteps,
      sessionNodes' = sessionNodes,
      lastObsSteps' = lastObsSteps,
      lastObsNodes' = lastObsNodes,
      tornTelemetryCount' = tornTelemetryCount,
      bundleHasActive' = bundleHasActive,
      bundleActiveGen' = bundleActiveGen,
      bundlePrevGen' = bundlePrevGen,
      bundleMaxGen' = bundleMaxGen,
      bundleCanRollback' = bundleCanRollback,
      bundleActiveTickets' = bundleActiveTickets,
      bundleInactiveTickets' = bundleInactiveTickets,
      bundleResurrections' = bundleResurrections,
      bundleDowngrades' = bundleDowngrades,
      diskEpoch' = diskEpoch,
      epochRegressions' = epochRegressions,
      memoClosed' = memoClosed,
      memoLiveTraces' = memoLiveTraces,
      memoRetainedSlots' = memoRetainedSlots,
      forcedOobCount' = forcedOobCount,
      ringClosed' = ringClosed,
      ringEpoch' = ringEpoch,
    }
  }

  action bundleInstallAttempt(candGen: int): bool = all {
    val admitted = (candGen > 0) and (candGen > bundleMaxGen) and (bundleInactiveTickets == 0)
    all {
      bundleHasActive' = if (admitted) true else bundleHasActive,
      bundleActiveGen' = if (admitted) candGen else bundleActiveGen,
      bundlePrevGen' = if (admitted) (if (bundleHasActive) bundleActiveGen else 0) else bundlePrevGen,
      bundleMaxGen' = if (admitted) candGen else bundleMaxGen,
      bundleCanRollback' = if (admitted) bundleHasActive else bundleCanRollback,
      bundleActiveTickets' = if (admitted) 0 else bundleActiveTickets,
      bundleInactiveTickets' = if (admitted) bundleActiveTickets else bundleInactiveTickets,
      bundleResurrections' = bundleResurrections,
      bundleDowngrades' = bundleDowngrades,
      rawMutexCount' = rawMutexCount,
      sessionSteps' = sessionSteps,
      sessionNodes' = sessionNodes,
      lastObsSteps' = lastObsSteps,
      lastObsNodes' = lastObsNodes,
      tornTelemetryCount' = tornTelemetryCount,
      arenaOpen' = arenaOpen,
      arenaIsFile' = arenaIsFile,
      arenaOwnedPath' = arenaOwnedPath,
      arenaBufPinned' = arenaBufPinned,
      arenaUnlinks' = arenaUnlinks,
      unownedUnlinkCount' = unownedUnlinkCount,
      diskEpoch' = diskEpoch,
      epochRegressions' = epochRegressions,
      memoClosed' = memoClosed,
      memoLiveTraces' = memoLiveTraces,
      memoRetainedSlots' = memoRetainedSlots,
      forcedOobCount' = forcedOobCount,
      ringClosed' = ringClosed,
      ringEpoch' = ringEpoch,
    }
  }

  action bundleAcquireTicket: bool = all {
    bundleHasActive,
    bundleActiveTickets < 8,
    bundleActiveTickets' = bundleActiveTickets + 1,
    bundleHasActive' = bundleHasActive,
    bundleActiveGen' = bundleActiveGen,
    bundlePrevGen' = bundlePrevGen,
    bundleMaxGen' = bundleMaxGen,
    bundleCanRollback' = bundleCanRollback,
    bundleInactiveTickets' = bundleInactiveTickets,
    bundleResurrections' = bundleResurrections,
    bundleDowngrades' = bundleDowngrades,
    rawMutexCount' = rawMutexCount,
    sessionSteps' = sessionSteps,
    sessionNodes' = sessionNodes,
    lastObsSteps' = lastObsSteps,
    lastObsNodes' = lastObsNodes,
    tornTelemetryCount' = tornTelemetryCount,
    arenaOpen' = arenaOpen,
    arenaIsFile' = arenaIsFile,
    arenaOwnedPath' = arenaOwnedPath,
    arenaBufPinned' = arenaBufPinned,
    arenaUnlinks' = arenaUnlinks,
    unownedUnlinkCount' = unownedUnlinkCount,
    diskEpoch' = diskEpoch,
    epochRegressions' = epochRegressions,
    memoClosed' = memoClosed,
    memoLiveTraces' = memoLiveTraces,
    memoRetainedSlots' = memoRetainedSlots,
    forcedOobCount' = forcedOobCount,
    ringClosed' = ringClosed,
    ringEpoch' = ringEpoch,
  }

  action bundleReleaseTicket(isActive: bool): bool = all {
    bundleActiveTickets' = if (isActive and bundleActiveTickets > 0) bundleActiveTickets - 1 else bundleActiveTickets,
    bundleInactiveTickets' = if ((not(isActive)) and bundleInactiveTickets > 0) bundleInactiveTickets - 1 else bundleInactiveTickets,
    bundleHasActive' = bundleHasActive,
    bundleActiveGen' = bundleActiveGen,
    bundlePrevGen' = bundlePrevGen,
    bundleMaxGen' = bundleMaxGen,
    bundleCanRollback' = bundleCanRollback,
    bundleResurrections' = bundleResurrections,
    bundleDowngrades' = bundleDowngrades,
    rawMutexCount' = rawMutexCount,
    sessionSteps' = sessionSteps,
    sessionNodes' = sessionNodes,
    lastObsSteps' = lastObsSteps,
    lastObsNodes' = lastObsNodes,
    tornTelemetryCount' = tornTelemetryCount,
    arenaOpen' = arenaOpen,
    arenaIsFile' = arenaIsFile,
    arenaOwnedPath' = arenaOwnedPath,
    arenaBufPinned' = arenaBufPinned,
    arenaUnlinks' = arenaUnlinks,
    unownedUnlinkCount' = unownedUnlinkCount,
    diskEpoch' = diskEpoch,
    epochRegressions' = epochRegressions,
    memoClosed' = memoClosed,
    memoLiveTraces' = memoLiveTraces,
    memoRetainedSlots' = memoRetainedSlots,
    forcedOobCount' = forcedOobCount,
    ringClosed' = ringClosed,
    ringEpoch' = ringEpoch,
  }

  action bundleRollbackAttempt: bool = all {
    val allowed = bundleHasActive and bundleCanRollback and (bundlePrevGen > 0)
    all {
      bundleActiveGen' = if (allowed) bundlePrevGen else bundleActiveGen,
      bundlePrevGen' = if (allowed) 0 else bundlePrevGen,
      bundleCanRollback' = if (allowed) false else bundleCanRollback,
      bundleActiveTickets' = if (allowed) bundleInactiveTickets else bundleActiveTickets,
      bundleInactiveTickets' = if (allowed) bundleActiveTickets else bundleInactiveTickets,
      bundleHasActive' = bundleHasActive,
      bundleMaxGen' = bundleMaxGen,
      bundleResurrections' = bundleResurrections,
      bundleDowngrades' = bundleDowngrades,
      rawMutexCount' = rawMutexCount,
      sessionSteps' = sessionSteps,
      sessionNodes' = sessionNodes,
      lastObsSteps' = lastObsSteps,
      lastObsNodes' = lastObsNodes,
      tornTelemetryCount' = tornTelemetryCount,
      arenaOpen' = arenaOpen,
      arenaIsFile' = arenaIsFile,
      arenaOwnedPath' = arenaOwnedPath,
      arenaBufPinned' = arenaBufPinned,
      arenaUnlinks' = arenaUnlinks,
      unownedUnlinkCount' = unownedUnlinkCount,
      diskEpoch' = diskEpoch,
      epochRegressions' = epochRegressions,
      memoClosed' = memoClosed,
      memoLiveTraces' = memoLiveTraces,
      memoRetainedSlots' = memoRetainedSlots,
      forcedOobCount' = forcedOobCount,
      ringClosed' = ringClosed,
      ringEpoch' = ringEpoch,
    }
  }

  action epochPersistAttempt(regularNoFollow: bool, candEpoch: int): bool = all {
    val ok = regularNoFollow and (candEpoch > 0) and (candEpoch > diskEpoch)
    all {
      diskEpoch' = if (ok) candEpoch else diskEpoch,
      epochRegressions' = epochRegressions,
      rawMutexCount' = rawMutexCount,
      sessionSteps' = sessionSteps,
      sessionNodes' = sessionNodes,
      lastObsSteps' = lastObsSteps,
      lastObsNodes' = lastObsNodes,
      tornTelemetryCount' = tornTelemetryCount,
      arenaOpen' = arenaOpen,
      arenaIsFile' = arenaIsFile,
      arenaOwnedPath' = arenaOwnedPath,
      arenaBufPinned' = arenaBufPinned,
      arenaUnlinks' = arenaUnlinks,
      unownedUnlinkCount' = unownedUnlinkCount,
      bundleHasActive' = bundleHasActive,
      bundleActiveGen' = bundleActiveGen,
      bundlePrevGen' = bundlePrevGen,
      bundleMaxGen' = bundleMaxGen,
      bundleCanRollback' = bundleCanRollback,
      bundleActiveTickets' = bundleActiveTickets,
      bundleInactiveTickets' = bundleInactiveTickets,
      bundleResurrections' = bundleResurrections,
      bundleDowngrades' = bundleDowngrades,
      memoClosed' = memoClosed,
      memoLiveTraces' = memoLiveTraces,
      memoRetainedSlots' = memoRetainedSlots,
      forcedOobCount' = forcedOobCount,
      ringClosed' = ringClosed,
      ringEpoch' = ringEpoch,
    }
  }

  action memoRecordAttempt: bool = all {
    memoLiveTraces' = if (memoClosed) memoLiveTraces else memoLiveTraces + 1,
    memoRetainedSlots' = if (memoClosed) memoRetainedSlots else memoRetainedSlots + 1,
    memoClosed' = memoClosed,
    forcedOobCount' = forcedOobCount,
    rawMutexCount' = rawMutexCount,
    sessionSteps' = sessionSteps,
    sessionNodes' = sessionNodes,
    lastObsSteps' = lastObsSteps,
    lastObsNodes' = lastObsNodes,
    tornTelemetryCount' = tornTelemetryCount,
    arenaOpen' = arenaOpen,
    arenaIsFile' = arenaIsFile,
    arenaOwnedPath' = arenaOwnedPath,
    arenaBufPinned' = arenaBufPinned,
    arenaUnlinks' = arenaUnlinks,
    unownedUnlinkCount' = unownedUnlinkCount,
    bundleHasActive' = bundleHasActive,
    bundleActiveGen' = bundleActiveGen,
    bundlePrevGen' = bundlePrevGen,
    bundleMaxGen' = bundleMaxGen,
    bundleCanRollback' = bundleCanRollback,
    bundleActiveTickets' = bundleActiveTickets,
    bundleInactiveTickets' = bundleInactiveTickets,
    bundleResurrections' = bundleResurrections,
    bundleDowngrades' = bundleDowngrades,
    diskEpoch' = diskEpoch,
    epochRegressions' = epochRegressions,
    ringClosed' = ringClosed,
    ringEpoch' = ringEpoch,
  }

  action memoCompactChecked(srcOffset: int, requested: int, vecLen: int): bool = all {
    val avail = if (srcOffset >= vecLen) 0 else (vecLen - srcOffset)
    val take = if (requested < avail) requested else avail
    val bad = (take > 0) and (srcOffset + take > vecLen)
    all {
      forcedOobCount' = if (bad) forcedOobCount + 1 else forcedOobCount,
      memoClosed' = memoClosed,
      memoLiveTraces' = memoLiveTraces,
      memoRetainedSlots' = memoRetainedSlots,
      rawMutexCount' = rawMutexCount,
      sessionSteps' = sessionSteps,
      sessionNodes' = sessionNodes,
      lastObsSteps' = lastObsSteps,
      lastObsNodes' = lastObsNodes,
      tornTelemetryCount' = tornTelemetryCount,
      arenaOpen' = arenaOpen,
      arenaIsFile' = arenaIsFile,
      arenaOwnedPath' = arenaOwnedPath,
      arenaBufPinned' = arenaBufPinned,
      arenaUnlinks' = arenaUnlinks,
      unownedUnlinkCount' = unownedUnlinkCount,
      bundleHasActive' = bundleHasActive,
      bundleActiveGen' = bundleActiveGen,
      bundlePrevGen' = bundlePrevGen,
      bundleMaxGen' = bundleMaxGen,
      bundleCanRollback' = bundleCanRollback,
      bundleActiveTickets' = bundleActiveTickets,
      bundleInactiveTickets' = bundleInactiveTickets,
      bundleResurrections' = bundleResurrections,
      bundleDowngrades' = bundleDowngrades,
      diskEpoch' = diskEpoch,
      epochRegressions' = epochRegressions,
      ringClosed' = ringClosed,
      ringEpoch' = ringEpoch,
    }
  }

  action memoDestroy: bool = all {
    memoClosed' = true,
    memoLiveTraces' = 0,
    memoRetainedSlots' = 0,
    forcedOobCount' = forcedOobCount,
    rawMutexCount' = rawMutexCount,
    sessionSteps' = sessionSteps,
    sessionNodes' = sessionNodes,
    lastObsSteps' = lastObsSteps,
    lastObsNodes' = lastObsNodes,
    tornTelemetryCount' = tornTelemetryCount,
    arenaOpen' = arenaOpen,
    arenaIsFile' = arenaIsFile,
    arenaOwnedPath' = arenaOwnedPath,
    arenaBufPinned' = arenaBufPinned,
    arenaUnlinks' = arenaUnlinks,
    unownedUnlinkCount' = unownedUnlinkCount,
    bundleHasActive' = bundleHasActive,
    bundleActiveGen' = bundleActiveGen,
    bundlePrevGen' = bundlePrevGen,
    bundleMaxGen' = bundleMaxGen,
    bundleCanRollback' = bundleCanRollback,
    bundleActiveTickets' = bundleActiveTickets,
    bundleInactiveTickets' = bundleInactiveTickets,
    bundleResurrections' = bundleResurrections,
    bundleDowngrades' = bundleDowngrades,
    diskEpoch' = diskEpoch,
    epochRegressions' = epochRegressions,
    ringClosed' = ringClosed,
    ringEpoch' = ringEpoch,
  }

  action ringFenceOrDestroy(doDestroy: bool): bool = all {
    ringClosed' = if (doDestroy) true else ringClosed,
    ringEpoch' = if (doDestroy or ringClosed) ringEpoch else ringEpoch + 1,
    rawMutexCount' = rawMutexCount,
    sessionSteps' = sessionSteps,
    sessionNodes' = sessionNodes,
    lastObsSteps' = lastObsSteps,
    lastObsNodes' = lastObsNodes,
    tornTelemetryCount' = tornTelemetryCount,
    arenaOpen' = arenaOpen,
    arenaIsFile' = arenaIsFile,
    arenaOwnedPath' = arenaOwnedPath,
    arenaBufPinned' = arenaBufPinned,
    arenaUnlinks' = arenaUnlinks,
    unownedUnlinkCount' = unownedUnlinkCount,
    bundleHasActive' = bundleHasActive,
    bundleActiveGen' = bundleActiveGen,
    bundlePrevGen' = bundlePrevGen,
    bundleMaxGen' = bundleMaxGen,
    bundleCanRollback' = bundleCanRollback,
    bundleActiveTickets' = bundleActiveTickets,
    bundleInactiveTickets' = bundleInactiveTickets,
    bundleResurrections' = bundleResurrections,
    bundleDowngrades' = bundleDowngrades,
    diskEpoch' = diskEpoch,
    epochRegressions' = epochRegressions,
    memoClosed' = memoClosed,
    memoLiveTraces' = memoLiveTraces,
    memoRetainedSlots' = memoRetainedSlots,
    forcedOobCount' = forcedOobCount,
  }

  action step = {
    nondet addN = oneOf(Set(0, 1, 2, 3))
    nondet reqP = oneOf(Set(0, 101, 999))
    nondet doUnl = oneOf(Set(true, false))
    nondet cGen = oneOf(Set(0, 1, 2, 3, 4, 5, 6))
    nondet isAct = oneOf(Set(true, false))
    nondet regNf = oneOf(Set(true, false))
    nondet cEp = oneOf(Set(0, 1, 2, 3, 5, 8))
    nondet sOff = oneOf(Set(0, 4, 8))
    nondet reqT = oneOf(Set(0, 2, 6, 12))
    nondet vLen = oneOf(Set(0, 4, 8, 10))
    nondet doDest = oneOf(Set(true, false))
    any {
      sessionExecuteTurn(addN),
      sessionReadTelemetryLocked,
      arenaCloseAttempt(reqP, doUnl),
      bundleInstallAttempt(cGen),
      bundleAcquireTicket,
      bundleReleaseTicket(isAct),
      bundleRollbackAttempt,
      epochPersistAttempt(regNf, cEp),
      memoRecordAttempt,
      memoCompactChecked(sOff, reqT, vLen),
      memoDestroy,
      ringFenceOrDestroy(doDest),
    }
  }

  val invAll: bool = and {
    rawMutexCount == 0,
    tornTelemetryCount == 0,
    lastObsSteps <= sessionSteps,
    lastObsNodes <= sessionNodes,
    (not(arenaOpen)) implies (not(arenaBufPinned)),
    arenaUnlinks <= 1,
    unownedUnlinkCount == 0,
    bundleActiveGen <= bundleMaxGen,
    bundlePrevGen <= bundleMaxGen,
    bundleCanRollback implies (bundleHasActive and (bundlePrevGen > 0)),
    bundleActiveTickets >= 0,
    bundleInactiveTickets >= 0,
    bundleResurrections == 0,
    bundleDowngrades == 0,
    diskEpoch >= 0,
    epochRegressions == 0,
    memoClosed implies ((memoLiveTraces == 0) and (memoRetainedSlots == 0)),
    forcedOobCount == 0,
    ringEpoch >= 1,
  }

  run bundleNonResurrectingAndReplayBlockedTest = {
    init
      .then(bundleInstallAttempt(1))
      .then(bundleInstallAttempt(2))
      .then(bundleRollbackAttempt)
      .then(bundleRollbackAttempt)
      .then(bundleInstallAttempt(2))
      .then(bundleInstallAttempt(3))
      .then(all {
        assert(bundleActiveGen == 3),
        assert(bundlePrevGen == 1),
        assert(bundleMaxGen == 3),
        assert(bundleCanRollback),
        assert(invAll),
        rawMutexCount' = rawMutexCount,
        sessionSteps' = sessionSteps,
        sessionNodes' = sessionNodes,
        lastObsSteps' = lastObsSteps,
        lastObsNodes' = lastObsNodes,
        tornTelemetryCount' = tornTelemetryCount,
        arenaOpen' = arenaOpen,
        arenaIsFile' = arenaIsFile,
        arenaOwnedPath' = arenaOwnedPath,
        arenaBufPinned' = arenaBufPinned,
        arenaUnlinks' = arenaUnlinks,
        unownedUnlinkCount' = unownedUnlinkCount,
        bundleHasActive' = bundleHasActive,
        bundleActiveGen' = bundleActiveGen,
        bundlePrevGen' = bundlePrevGen,
        bundleMaxGen' = bundleMaxGen,
        bundleCanRollback' = bundleCanRollback,
        bundleActiveTickets' = bundleActiveTickets,
        bundleInactiveTickets' = bundleInactiveTickets,
        bundleResurrections' = bundleResurrections,
        bundleDowngrades' = bundleDowngrades,
        diskEpoch' = diskEpoch,
        epochRegressions' = epochRegressions,
        memoClosed' = memoClosed,
        memoLiveTraces' = memoLiveTraces,
        memoRetainedSlots' = memoRetainedSlots,
        forcedOobCount' = forcedOobCount,
        ringClosed' = ringClosed,
        ringEpoch' = ringEpoch,
      })
  }

  run arenaUnlinkAndEpochMonotonicTest = {
    init
      .then(arenaCloseAttempt(999, true))
      .then(arenaCloseAttempt(101, true))
      .then(epochPersistAttempt(true, 5))
      .then(epochPersistAttempt(false, 9))
      .then(epochPersistAttempt(true, 3))
      .then(epochPersistAttempt(true, 7))
      .then(all {
        assert(not(arenaOpen)),
        assert(not(arenaBufPinned)),
        assert(arenaUnlinks == 0),
        assert(diskEpoch == 7),
        assert(invAll),
        rawMutexCount' = rawMutexCount,
        sessionSteps' = sessionSteps,
        sessionNodes' = sessionNodes,
        lastObsSteps' = lastObsSteps,
        lastObsNodes' = lastObsNodes,
        tornTelemetryCount' = tornTelemetryCount,
        arenaOpen' = arenaOpen,
        arenaIsFile' = arenaIsFile,
        arenaOwnedPath' = arenaOwnedPath,
        arenaBufPinned' = arenaBufPinned,
        arenaUnlinks' = arenaUnlinks,
        unownedUnlinkCount' = unownedUnlinkCount,
        bundleHasActive' = bundleHasActive,
        bundleActiveGen' = bundleActiveGen,
        bundlePrevGen' = bundlePrevGen,
        bundleMaxGen' = bundleMaxGen,
        bundleCanRollback' = bundleCanRollback,
        bundleActiveTickets' = bundleActiveTickets,
        bundleInactiveTickets' = bundleInactiveTickets,
        bundleResurrections' = bundleResurrections,
        bundleDowngrades' = bundleDowngrades,
        diskEpoch' = diskEpoch,
        epochRegressions' = epochRegressions,
        memoClosed' = memoClosed,
        memoLiveTraces' = memoLiveTraces,
        memoRetainedSlots' = memoRetainedSlots,
        forcedOobCount' = forcedOobCount,
        ringClosed' = ringClosed,
        ringEpoch' = ringEpoch,
      })
  }

  run memoDestroyAndCompactBoundsTest = {
    init
      .then(memoRecordAttempt)
      .then(memoRecordAttempt)
      .then(memoCompactChecked(8, 16, 4))
      .then(memoDestroy)
      .then(memoRecordAttempt)
      .then(ringFenceOrDestroy(false))
      .then(ringFenceOrDestroy(true))
      .then(ringFenceOrDestroy(false))
      .then(all {
        assert(memoClosed),
        assert(memoLiveTraces == 0),
        assert(memoRetainedSlots == 0),
        assert(forcedOobCount == 0),
        assert(ringClosed),
        assert(ringEpoch == 2),
        assert(invAll),
        rawMutexCount' = rawMutexCount,
        sessionSteps' = sessionSteps,
        sessionNodes' = sessionNodes,
        lastObsSteps' = lastObsSteps,
        lastObsNodes' = lastObsNodes,
        tornTelemetryCount' = tornTelemetryCount,
        arenaOpen' = arenaOpen,
        arenaIsFile' = arenaIsFile,
        arenaOwnedPath' = arenaOwnedPath,
        arenaBufPinned' = arenaBufPinned,
        arenaUnlinks' = arenaUnlinks,
        unownedUnlinkCount' = unownedUnlinkCount,
        bundleHasActive' = bundleHasActive,
        bundleActiveGen' = bundleActiveGen,
        bundlePrevGen' = bundlePrevGen,
        bundleMaxGen' = bundleMaxGen,
        bundleCanRollback' = bundleCanRollback,
        bundleActiveTickets' = bundleActiveTickets,
        bundleInactiveTickets' = bundleInactiveTickets,
        bundleResurrections' = bundleResurrections,
        bundleDowngrades' = bundleDowngrades,
        diskEpoch' = diskEpoch,
        epochRegressions' = epochRegressions,
        memoClosed' = memoClosed,
        memoLiveTraces' = memoLiveTraces,
        memoRetainedSlots' = memoRetainedSlots,
        forcedOobCount' = forcedOobCount,
        ringClosed' = ringClosed,
        ringEpoch' = ringEpoch,
      })
  }
}
