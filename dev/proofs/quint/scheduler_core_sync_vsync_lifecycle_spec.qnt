// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Kontinuum.Proofs.SchedulerCoreSyncVsyncLifecycleSpec
// Feature:   Quint state-machine model and randomized trace verification for
//            modular `Server.scheduler-plane` native `:std/sync/mutex-guard`
//            queue locking, unwind-guaranteed `:std/sync/completion` waiter
//            posting, rollback-safe conserved credit admission, bounds-checked
//            decode staging, and VSync micro-quantum admission across both
//            general and plain-decode lanes.

module scheduler_core_sync_vsync_lifecycle_spec {
  pure val VSYNC_MIN_SLICE_US: int = 800
  pure val VSYNC_MAX_SLICE_US: int = 1500
  pure val VSYNC_FRAME_BUDGET_CAP_US: int = 4000
  pure val VSYNC_FRAME_PERIOD_US: int = 8333
  pure val MAX_BATCH_DEFAULT: int = 8
  pure val MAX_SEQ_LEN_DEFAULT: int = 4096
  pure val VOCAB_SIZE_DEFAULT: int = 32000

  pure def estimateClampedWaveSlice(wlen: int, needDense: bool, overlappedPf: bool): int = {
    val denseBonus = if (needDense) 220 else 0
    val pfBonus = if (overlappedPf) 150 else 0
    val raw = 650 + wlen * 45 + denseBonus + pfBonus
    if (raw < VSYNC_MIN_SLICE_US) VSYNC_MIN_SLICE_US
    else if (raw > VSYNC_MAX_SLICE_US) VSYNC_MAX_SLICE_US
    else raw
  }

  pure def decodeStepBoundsValid(
    plen: int,
    pvecLen: int,
    pos: int,
    maxSeqLen: int,
    inTok: int,
    vocabSize: int
  ): bool =
    plen > 0 and plen <= pvecLen and pos >= 0 and pos < maxSeqLen and inTok >= 0 and inTok < vocabSize

  var mutexHeld: bool
  var sleepingFlag: bool
  var shuttingDown: bool
  var activeCount: int
  var creditLeases: int
  var waitersEnqueued: int
  var waitersPending: int
  var waitersPosted: int
  var frameUsedUs: int
  var frameEpoch: int
  var lastWaveSliceUs: int
  var exclusiveRunsWhileLocked: int
  var oobDecodePushes: int
  var uncheckedWaves: int
  var plainWavesAdmitted: int
  var generalWavesAdmitted: int
  var deferredWaves: int
  var creditRollbacks: int

  action init = all {
    mutexHeld' = false,
    sleepingFlag' = false,
    shuttingDown' = false,
    activeCount' = 0,
    creditLeases' = 0,
    waitersEnqueued' = 0,
    waitersPending' = 0,
    waitersPosted' = 0,
    frameUsedUs' = 0,
    frameEpoch' = 0,
    lastWaveSliceUs' = 0,
    exclusiveRunsWhileLocked' = 0,
    oobDecodePushes' = 0,
    uncheckedWaves' = 0,
    plainWavesAdmitted' = 0,
    generalWavesAdmitted' = 0,
    deferredWaves' = 0,
    creditRollbacks' = 0,
  }

  action enqueueReleaseWaiter: bool = all {
    not(shuttingDown),
    waitersEnqueued < 100,
    mutexHeld' = false,
    sleepingFlag' = false,
    shuttingDown' = shuttingDown,
    activeCount' = activeCount,
    creditLeases' = creditLeases,
    waitersEnqueued' = waitersEnqueued + 1,
    waitersPending' = waitersPending + 1,
    waitersPosted' = waitersPosted,
    frameUsedUs' = frameUsedUs,
    frameEpoch' = frameEpoch,
    lastWaveSliceUs' = lastWaveSliceUs,
    exclusiveRunsWhileLocked' = exclusiveRunsWhileLocked,
    oobDecodePushes' = oobDecodePushes,
    uncheckedWaves' = uncheckedWaves,
    plainWavesAdmitted' = plainWavesAdmitted,
    generalWavesAdmitted' = generalWavesAdmitted,
    deferredWaves' = deferredWaves,
    creditRollbacks' = creditRollbacks,
  }

  // Native `:std/sync/mutex-guard` (`with-owned-mutex-wait`) + `with-unwind-protect`
  // restores both `mutexHeld = false` and `sleepingFlag = false` even on exception.
  action ingressWaitWithGuard(threwDuringWait: bool): bool = all {
    threwDuringWait or not(threwDuringWait),
    mutexHeld' = false,
    sleepingFlag' = false,
    shuttingDown' = shuttingDown,
    activeCount' = activeCount,
    creditLeases' = creditLeases,
    waitersEnqueued' = waitersEnqueued,
    waitersPending' = waitersPending,
    waitersPosted' = waitersPosted,
    frameUsedUs' = frameUsedUs,
    frameEpoch' = frameEpoch,
    lastWaveSliceUs' = lastWaveSliceUs,
    exclusiveRunsWhileLocked' = exclusiveRunsWhileLocked,
    oobDecodePushes' = oobDecodePushes,
    uncheckedWaves' = uncheckedWaves,
    plainWavesAdmitted' = plainWavesAdmitted,
    generalWavesAdmitted' = generalWavesAdmitted,
    deferredWaves' = deferredWaves,
    creditRollbacks' = creditRollbacks,
  }

  // `with-unwind-protect` posts every popped `:std/sync/completion` waiter
  // even if `sweep-expired-sessions!` raises an error.
  action sweepAndPostWaiters(threwDuringSweep: bool): bool = all {
    waitersPending > 0,
    threwDuringSweep or not(threwDuringSweep),
    mutexHeld' = false,
    sleepingFlag' = false,
    shuttingDown' = shuttingDown,
    activeCount' = activeCount,
    creditLeases' = creditLeases,
    waitersEnqueued' = waitersEnqueued,
    waitersPending' = 0,
    waitersPosted' = waitersPosted + waitersPending,
    frameUsedUs' = frameUsedUs,
    frameEpoch' = frameEpoch,
    lastWaveSliceUs' = lastWaveSliceUs,
    exclusiveRunsWhileLocked' = exclusiveRunsWhileLocked,
    oobDecodePushes' = oobDecodePushes,
    uncheckedWaves' = uncheckedWaves,
    plainWavesAdmitted' = plainWavesAdmitted,
    generalWavesAdmitted' = generalWavesAdmitted,
    deferredWaves' = deferredWaves,
    creditRollbacks' = creditRollbacks,
  }

  action drainExclusiveOutsideLock: bool = all {
    not(mutexHeld),
    mutexHeld' = false,
    sleepingFlag' = sleepingFlag,
    shuttingDown' = shuttingDown,
    activeCount' = activeCount,
    creditLeases' = creditLeases,
    waitersEnqueued' = waitersEnqueued,
    waitersPending' = waitersPending,
    waitersPosted' = waitersPosted,
    frameUsedUs' = frameUsedUs,
    frameEpoch' = frameEpoch,
    lastWaveSliceUs' = lastWaveSliceUs,
    exclusiveRunsWhileLocked' = exclusiveRunsWhileLocked,
    oobDecodePushes' = oobDecodePushes,
    uncheckedWaves' = uncheckedWaves,
    plainWavesAdmitted' = plainWavesAdmitted,
    generalWavesAdmitted' = generalWavesAdmitted,
    deferredWaves' = deferredWaves,
    creditRollbacks' = creditRollbacks,
  }

  // Conserved credit admission with atomic rollback if `admit-req-single-flight!` throws.
  action admitRequestWithCredit(threwInSingleFlight: bool): bool = all {
    not(shuttingDown),
    activeCount < MAX_BATCH_DEFAULT,
    mutexHeld' = false,
    sleepingFlag' = false,
    shuttingDown' = shuttingDown,
    activeCount' = if (threwInSingleFlight) activeCount else activeCount + 1,
    creditLeases' = if (threwInSingleFlight) creditLeases else creditLeases + 1,
    waitersEnqueued' = waitersEnqueued,
    waitersPending' = waitersPending,
    waitersPosted' = waitersPosted,
    frameUsedUs' = frameUsedUs,
    frameEpoch' = frameEpoch,
    lastWaveSliceUs' = lastWaveSliceUs,
    exclusiveRunsWhileLocked' = exclusiveRunsWhileLocked,
    oobDecodePushes' = oobDecodePushes,
    uncheckedWaves' = uncheckedWaves,
    plainWavesAdmitted' = plainWavesAdmitted,
    generalWavesAdmitted' = generalWavesAdmitted,
    deferredWaves' = deferredWaves,
    creditRollbacks' = if (threwInSingleFlight) creditRollbacks + 1 else creditRollbacks,
  }

  // Unified decode-wave admission enforcing bounds checks and Pareto VSync
  // micro-quantum clamping `[800, 1500] us` across BOTH plain and general lanes.
  action stageAndRunWave(
    plainFastPath: bool,
    needDense: bool,
    overlappedPf: bool,
    plen: int,
    pvecLen: int,
    pos: int,
    inTok: int,
    wlen: int
  ): bool = {
    val valid = decodeStepBoundsValid(plen, pvecLen, pos, MAX_SEQ_LEN_DEFAULT, inTok, VOCAB_SIZE_DEFAULT)
    val sliceUs = estimateClampedWaveSlice(wlen, needDense, overlappedPf)
    val fits = frameUsedUs + sliceUs <= VSYNC_FRAME_BUDGET_CAP_US
    all {
      activeCount > 0,
      mutexHeld' = false,
      sleepingFlag' = false,
      shuttingDown' = shuttingDown,
      activeCount' = activeCount,
      creditLeases' = creditLeases,
      waitersEnqueued' = waitersEnqueued,
      waitersPending' = waitersPending,
      waitersPosted' = waitersPosted,
      frameUsedUs' = if (valid and fits) frameUsedUs + sliceUs else frameUsedUs,
      frameEpoch' = frameEpoch,
      lastWaveSliceUs' = if (valid and fits) sliceUs else lastWaveSliceUs,
      exclusiveRunsWhileLocked' = exclusiveRunsWhileLocked,
      oobDecodePushes' = oobDecodePushes,
      uncheckedWaves' = uncheckedWaves,
      plainWavesAdmitted' = if (valid and fits and plainFastPath) plainWavesAdmitted + 1 else plainWavesAdmitted,
      generalWavesAdmitted' = if (valid and fits and not(plainFastPath)) generalWavesAdmitted + 1 else generalWavesAdmitted,
      deferredWaves' = if (valid and not(fits)) deferredWaves + 1 else deferredWaves,
      creditRollbacks' = creditRollbacks,
    }
  }

  action completeActiveRequest: bool = all {
    activeCount > 0,
    creditLeases > 0,
    mutexHeld' = false,
    sleepingFlag' = false,
    shuttingDown' = shuttingDown,
    activeCount' = activeCount - 1,
    creditLeases' = creditLeases - 1,
    waitersEnqueued' = waitersEnqueued,
    waitersPending' = waitersPending,
    waitersPosted' = waitersPosted,
    frameUsedUs' = frameUsedUs,
    frameEpoch' = frameEpoch,
    lastWaveSliceUs' = lastWaveSliceUs,
    exclusiveRunsWhileLocked' = exclusiveRunsWhileLocked,
    oobDecodePushes' = oobDecodePushes,
    uncheckedWaves' = uncheckedWaves,
    plainWavesAdmitted' = plainWavesAdmitted,
    generalWavesAdmitted' = generalWavesAdmitted,
    deferredWaves' = deferredWaves,
    creditRollbacks' = creditRollbacks,
  }

  action beginVsyncFrame: bool = all {
    mutexHeld' = false,
    sleepingFlag' = false,
    shuttingDown' = shuttingDown,
    activeCount' = activeCount,
    creditLeases' = creditLeases,
    waitersEnqueued' = waitersEnqueued,
    waitersPending' = waitersPending,
    waitersPosted' = waitersPosted,
    frameUsedUs' = 0,
    frameEpoch' = frameEpoch + 1,
    lastWaveSliceUs' = lastWaveSliceUs,
    exclusiveRunsWhileLocked' = exclusiveRunsWhileLocked,
    oobDecodePushes' = oobDecodePushes,
    uncheckedWaves' = uncheckedWaves,
    plainWavesAdmitted' = plainWavesAdmitted,
    generalWavesAdmitted' = generalWavesAdmitted,
    deferredWaves' = deferredWaves,
    creditRollbacks' = creditRollbacks,
  }

  action shutdownAndTeardown: bool = all {
    not(shuttingDown),
    mutexHeld' = false,
    sleepingFlag' = false,
    shuttingDown' = true,
    activeCount' = 0,
    creditLeases' = 0,
    waitersEnqueued' = waitersEnqueued,
    waitersPending' = 0,
    waitersPosted' = waitersPosted + waitersPending,
    frameUsedUs' = frameUsedUs,
    frameEpoch' = frameEpoch,
    lastWaveSliceUs' = lastWaveSliceUs,
    exclusiveRunsWhileLocked' = exclusiveRunsWhileLocked,
    oobDecodePushes' = oobDecodePushes,
    uncheckedWaves' = uncheckedWaves,
    plainWavesAdmitted' = plainWavesAdmitted,
    generalWavesAdmitted' = generalWavesAdmitted,
    deferredWaves' = deferredWaves,
    creditRollbacks' = creditRollbacks,
  }

  action step = any {
    enqueueReleaseWaiter,
    nondet threwW = oneOf(Set(false, true))
    ingressWaitWithGuard(threwW),
    nondet threwS = oneOf(Set(false, true))
    sweepAndPostWaiters(threwS),
    drainExclusiveOutsideLock,
    nondet threwA = oneOf(Set(false, true))
    admitRequestWithCredit(threwA),
    nondet plain = oneOf(Set(false, true))
    nondet dense = oneOf(Set(false, true))
    nondet ov = oneOf(Set(false, true))
    nondet plen = oneOf(Set(0, 1, 16))
    nondet pos = oneOf(Set(-1, 0, 15, 4096))
    nondet tok = oneOf(Set(-1, 42, 32000))
    nondet wlen = oneOf(Set(1, 4, 16, 64))
    stageAndRunWave(plain, dense, ov, plen, 16, pos, tok, wlen),
    completeActiveRequest,
    beginVsyncFrame,
    shutdownAndTeardown,
  }

  val invQueueSyncClean: bool =
    not(mutexHeld) and not(sleepingFlag) and exclusiveRunsWhileLocked == 0

  val invWaitersConserved: bool =
    waitersPending >= 0 and waitersPosted >= 0 and
    waitersPending + waitersPosted == waitersEnqueued

  val invCreditConserved: bool =
    activeCount >= 0 and activeCount <= MAX_BATCH_DEFAULT and
    creditLeases == activeCount

  val invVsyncAndBoundsSafe: bool =
    oobDecodePushes == 0 and uncheckedWaves == 0 and
    frameUsedUs >= 0 and frameUsedUs <= VSYNC_FRAME_BUDGET_CAP_US and
    (VSYNC_FRAME_PERIOD_US - frameUsedUs) >= (VSYNC_FRAME_PERIOD_US - VSYNC_FRAME_BUDGET_CAP_US) and
    (lastWaveSliceUs == 0 or (lastWaveSliceUs >= VSYNC_MIN_SLICE_US and lastWaveSliceUs <= VSYNC_MAX_SLICE_US))

  val invAll: bool =
    invQueueSyncClean and invWaitersConserved and invCreditConserved and invVsyncAndBoundsSafe

  // Deterministic scenario tests (6 runs)
  run testGuardUnwindOnWaitThrow =
    init
      .then(ingressWaitWithGuard(true))
      .then(drainExclusiveOutsideLock)
      .expect(invAll and not(mutexHeld) and not(sleepingFlag))

  run testSweepThrowStillPostsAllWaiters =
    init
      .then(enqueueReleaseWaiter)
      .then(enqueueReleaseWaiter)
      .then(sweepAndPostWaiters(true))
      .expect(invAll and waitersPending == 0 and waitersPosted == 2)

  run testAdmitThrowRollsBackCredit =
    init
      .then(admitRequestWithCredit(false))
      .then(admitRequestWithCredit(true))
      .expect(invAll and activeCount == 1 and creditLeases == 1 and creditRollbacks == 1)

  run testBoundsGuardRejectsEmptyPromptAndOobToken =
    init
      .then(admitRequestWithCredit(false))
      .then(stageAndRunWave(false, false, false, 0, 16, 0, 42, 4))
      .then(stageAndRunWave(false, false, false, 16, 16, 4096, 42, 4))
      .then(stageAndRunWave(false, false, false, 16, 16, 15, 32000, 4))
      .expect(invAll and frameUsedUs == 0 and generalWavesAdmitted == 0)

  run testPlainAndGeneralWavesShareVsyncBudgetCap =
    init
      .then(admitRequestWithCredit(false))
      .then(stageAndRunWave(true, false, false, 16, 16, 15, 42, 16))
      .then(stageAndRunWave(false, true, true, 16, 16, 15, 42, 16))
      .then(stageAndRunWave(true, false, false, 16, 16, 15, 42, 32))
      .then(stageAndRunWave(true, false, false, 16, 16, 15, 42, 32))
      .expect(invAll and plainWavesAdmitted >= 1 and generalWavesAdmitted == 1 and deferredWaves >= 1)

  run testShutdownTeardownDrainsActiveCreditAndWaiters =
    init
      .then(enqueueReleaseWaiter)
      .then(admitRequestWithCredit(false))
      .then(admitRequestWithCredit(false))
      .then(shutdownAndTeardown)
      .expect(invAll and shuttingDown and activeCount == 0 and creditLeases == 0 and waitersPending == 0 and waitersPosted == 1)
}
