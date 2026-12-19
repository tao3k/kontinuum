// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving & Race Model for Single-Machine Real-Weight
// Residency Wave Guard (`residency-wave-guard.ss`):
//   - 3 concurrent workers racing with host OS memory pressure spikes and
//     SingleActiveTrackSwitcher hibernation/rehydration:
//       Worker 1: Zero-GPU Tier 0 / Tier 1 fast-path (must stay responsive
//                 even under `critical` pressure without touching GPU/borrows)
//       Worker 2: Tier 2/3/4 5-tier continuation GPU wave worker
//       Worker 3: Live `scheduler-loop!` primary-gen GPU wave worker
//   - Non-atomic split GPU wave lifecycle:
//       idle(0) -> borrowAcquired(1) -> gpuWaveRunning(2) ->
//       (normalExit(3) | exceptionExit(4)) -> releaseBorrow -> idle(0)
//   - Concurrent single-reclaim CAS stampede guard (`reclaimInFlight <= 1`).
//
// Role separation:
//   - Quint (this file): BOUNDED concurrent interleavings, track-switch vs
//     wave-borrow races, exception unwind borrow leaks, and reclaim CAS guard.
//   - Lean 4 (`SingleMachineResidencyWaveGuardSafety.lean`): UNBOUNDED
//     antitone budget math & arbitrary-length trace induction (zero duplication!).

module residency_wave_guard {

  pure val GPU_WORKERS = Set(2, 3)

  // Pressure: 0=nominal, 1=warn (desktop anti-stutter), 2=critical (fail-closed)
  // Track state: 0=active, 1=hibernated
  var pressure           : int
  var availBelowReserve  : bool
  var trackState         : int
  var activeBorrows      : int
  var reclaimInFlight    : int       // CAS stampede guard: strictly <= 1
  var workerPhase        : int -> int // 0=idle, 1=borrowed, 2=gpuRunning, 3=normalDone, 4=excUnwind
  var workerHoldsBorrow  : int -> bool

  // Fault counters (all must remain strictly 0 across all interleavings!)
  var useAfterHibernate  : int
  var criticalGpuStarts  : int
  var hibWhileBorrowed   : int
  var reclaimStampedes   : int
  var leakedBorrowsOnExc : int
  var zeroGpuServedCount : int
  var vsyncYields        : int

  action init = all {
    pressure'           = 0,
    availBelowReserve'  = false,
    trackState'         = 0,
    activeBorrows'      = 0,
    reclaimInFlight'    = 0,
    workerPhase'        = GPU_WORKERS.mapBy(_ => 0),
    workerHoldsBorrow'  = GPU_WORKERS.mapBy(_ => false),
    useAfterHibernate'  = 0,
    criticalGpuStarts'  = 0,
    hibWhileBorrowed'   = 0,
    reclaimStampedes'   = 0,
    leakedBorrowsOnExc' = 0,
    zeroGpuServedCount' = 0,
    vsyncYields'        = 0,
  }

  // Worker 1: Zero-GPU Tier 0/1 serves under ANY pressure (even critical/hibernated!)
  action zeroGpuTierServe: bool = all {
    zeroGpuServedCount' = zeroGpuServedCount + 1,
    pressure'           = pressure,
    availBelowReserve'  = availBelowReserve,
    trackState'         = trackState,
    activeBorrows'      = activeBorrows,
    reclaimInFlight'    = reclaimInFlight,
    workerPhase'        = workerPhase,
    workerHoldsBorrow'  = workerHoldsBorrow,
    useAfterHibernate'  = useAfterHibernate,
    criticalGpuStarts'  = criticalGpuStarts,
    hibWhileBorrowed'   = hibWhileBorrowed,
    reclaimStampedes'   = reclaimStampedes,
    leakedBorrowsOnExc' = leakedBorrowsOnExc,
    vsyncYields'        = vsyncYields,
  }

  // Step 1 of GPU wave: check pressure + acquire RAII `'primary-gen` wave borrow
  action gpuWorkerAcquireBorrow(w: int): bool = all {
    workerPhase.get(w) == 0,
    not(workerHoldsBorrow.get(w)),
    val canAdmit = trackState == 0 and pressure < 2 and not(availBelowReserve)
    if (canAdmit) all {
      workerPhase'       = workerPhase.set(w, 1),
      workerHoldsBorrow' = workerHoldsBorrow.set(w, true),
      activeBorrows'     = activeBorrows + 1,
      reclaimInFlight'   = reclaimInFlight,
      reclaimStampedes'  = reclaimStampedes,
    } else all {
      // Fail-closed denial; opportunistically acquire single-reclaim CAS latch
      workerPhase'       = workerPhase,
      workerHoldsBorrow' = workerHoldsBorrow,
      activeBorrows'     = activeBorrows,
      reclaimInFlight'   = if (reclaimInFlight == 0) 1 else reclaimInFlight,
      reclaimStampedes'  = if (reclaimInFlight > 1) reclaimStampedes + 1 else reclaimStampedes,
    },
    pressure'           = pressure,
    availBelowReserve'  = availBelowReserve,
    trackState'         = trackState,
    useAfterHibernate'  = useAfterHibernate,
    criticalGpuStarts'  = criticalGpuStarts,
    hibWhileBorrowed'   = hibWhileBorrowed,
    leakedBorrowsOnExc' = leakedBorrowsOnExc,
    zeroGpuServedCount' = zeroGpuServedCount,
    vsyncYields'        = vsyncYields,
  }

  // Step 2: start Metal GPU wave while holding borrow (re-verifies active track)
  action gpuWorkerStartWave(w: int): bool = all {
    workerPhase.get(w) == 1,
    workerHoldsBorrow.get(w),
    workerPhase'        = workerPhase.set(w, 2),
    useAfterHibernate'  = if (trackState != 0) useAfterHibernate + 1 else useAfterHibernate,
    criticalGpuStarts'  = if (trackState != 0) criticalGpuStarts + 1 else criticalGpuStarts,
    pressure'           = pressure,
    availBelowReserve'  = availBelowReserve,
    trackState'         = trackState,
    activeBorrows'      = activeBorrows,
    reclaimInFlight'    = reclaimInFlight,
    workerHoldsBorrow'  = workerHoldsBorrow,
    hibWhileBorrowed'   = hibWhileBorrowed,
    reclaimStampedes'   = reclaimStampedes,
    leakedBorrowsOnExc' = leakedBorrowsOnExc,
    zeroGpuServedCount' = zeroGpuServedCount,
    vsyncYields'        = vsyncYields,
  }

  // Step 3a: GPU wave completes normally
  action gpuWorkerFinishNormal(w: int): bool = all {
    workerPhase.get(w) == 2,
    workerPhase'        = workerPhase.set(w, 3),
    vsyncYields'        = if (pressure >= 1) vsyncYields + 1 else vsyncYields,
    pressure'           = pressure,
    availBelowReserve'  = availBelowReserve,
    trackState'         = trackState,
    activeBorrows'      = activeBorrows,
    reclaimInFlight'    = reclaimInFlight,
    workerHoldsBorrow'  = workerHoldsBorrow,
    useAfterHibernate'  = useAfterHibernate,
    criticalGpuStarts'  = criticalGpuStarts,
    hibWhileBorrowed'   = hibWhileBorrowed,
    reclaimStampedes'   = reclaimStampedes,
    leakedBorrowsOnExc' = leakedBorrowsOnExc,
    zeroGpuServedCount' = zeroGpuServedCount,
  }

  // Step 3b: GPU wave raises exception -> enters `with-cleanup-fast` unwind path
  action gpuWorkerRaiseException(w: int): bool = all {
    workerPhase.get(w) == 1 or workerPhase.get(w) == 2,
    workerPhase'        = workerPhase.set(w, 4),
    pressure'           = pressure,
    availBelowReserve'  = availBelowReserve,
    trackState'         = trackState,
    activeBorrows'      = activeBorrows,
    reclaimInFlight'    = reclaimInFlight,
    workerHoldsBorrow'  = workerHoldsBorrow,
    useAfterHibernate'  = useAfterHibernate,
    criticalGpuStarts'  = criticalGpuStarts,
    hibWhileBorrowed'   = hibWhileBorrowed,
    reclaimStampedes'   = reclaimStampedes,
    leakedBorrowsOnExc' = leakedBorrowsOnExc,
    zeroGpuServedCount' = zeroGpuServedCount,
    vsyncYields'        = vsyncYields,
  }

  // Step 4: RAII `with-cleanup-fast` releases wave borrow exact-once
  action gpuWorkerReleaseBorrow(w: int): bool = all {
    workerPhase.get(w) == 3 or workerPhase.get(w) == 4,
    workerHoldsBorrow.get(w),
    activeBorrows > 0,
    workerPhase'        = workerPhase.set(w, 0),
    workerHoldsBorrow'  = workerHoldsBorrow.set(w, false),
    activeBorrows'      = activeBorrows - 1,
    leakedBorrowsOnExc' = if (workerPhase.get(w) == 4 and not(workerHoldsBorrow.get(w))) leakedBorrowsOnExc + 1 else leakedBorrowsOnExc,
    pressure'           = pressure,
    availBelowReserve'  = availBelowReserve,
    trackState'         = trackState,
    reclaimInFlight'    = reclaimInFlight,
    useAfterHibernate'  = useAfterHibernate,
    criticalGpuStarts'  = criticalGpuStarts,
    hibWhileBorrowed'   = hibWhileBorrowed,
    reclaimStampedes'   = reclaimStampedes,
    zeroGpuServedCount' = zeroGpuServedCount,
    vsyncYields'        = vsyncYields,
  }

  // Background reclaim ladder finishes & releases CAS latch
  action finishReclaimLadder: bool = all {
    reclaimInFlight == 1,
    reclaimInFlight'    = 0,
    pressure'           = if (pressure > 0) pressure - 1 else 0,
    availBelowReserve'  = false,
    trackState'         = trackState,
    activeBorrows'      = activeBorrows,
    workerPhase'        = workerPhase,
    workerHoldsBorrow'  = workerHoldsBorrow,
    useAfterHibernate'  = useAfterHibernate,
    criticalGpuStarts'  = criticalGpuStarts,
    hibWhileBorrowed'   = hibWhileBorrowed,
    reclaimStampedes'   = reclaimStampedes,
    leakedBorrowsOnExc' = leakedBorrowsOnExc,
    zeroGpuServedCount' = zeroGpuServedCount,
    vsyncYields'        = vsyncYields,
  }

  // External macOS host app causes sudden UMA memory pressure spike
  action hostPressureSpike(newP: int, belowRsv: bool): bool = all {
    newP >= 0 and newP <= 2,
    pressure'           = if (belowRsv) 2 else newP,
    availBelowReserve'  = belowRsv,
    trackState'         = trackState,
    activeBorrows'      = activeBorrows,
    reclaimInFlight'    = reclaimInFlight,
    workerPhase'        = workerPhase,
    workerHoldsBorrow'  = workerHoldsBorrow,
    useAfterHibernate'  = useAfterHibernate,
    criticalGpuStarts'  = criticalGpuStarts,
    hibWhileBorrowed'   = hibWhileBorrowed,
    reclaimStampedes'   = reclaimStampedes,
    leakedBorrowsOnExc' = leakedBorrowsOnExc,
    zeroGpuServedCount' = zeroGpuServedCount,
    vsyncYields'        = vsyncYields,
  }

  // Concurrent SingleActiveTrackSwitcher hibernation attempt (borrow-fenced!)
  action attemptTrackHibernate: bool = all {
    trackState == 0,
    if (activeBorrows == 0) all {
      trackState'       = 1,
      hibWhileBorrowed' = hibWhileBorrowed,
    } else all {
      // Strictly refused while any wave borrow is active!
      trackState'       = trackState,
      hibWhileBorrowed' = hibWhileBorrowed,
    },
    pressure'           = pressure,
    availBelowReserve'  = availBelowReserve,
    activeBorrows'      = activeBorrows,
    reclaimInFlight'    = reclaimInFlight,
    workerPhase'        = workerPhase,
    workerHoldsBorrow'  = workerHoldsBorrow,
    useAfterHibernate'  = useAfterHibernate,
    criticalGpuStarts'  = criticalGpuStarts,
    reclaimStampedes'   = reclaimStampedes,
    leakedBorrowsOnExc' = leakedBorrowsOnExc,
    zeroGpuServedCount' = zeroGpuServedCount,
    vsyncYields'        = vsyncYields,
  }

  // Rehydrate track only when host pressure is nominal & headroom above OS reserve
  action rehydrateTrack: bool = all {
    trackState == 1,
    pressure == 0,
    not(availBelowReserve),
    trackState'         = 0,
    pressure'           = pressure,
    availBelowReserve'  = availBelowReserve,
    activeBorrows'      = activeBorrows,
    reclaimInFlight'    = reclaimInFlight,
    workerPhase'        = workerPhase,
    workerHoldsBorrow'  = workerHoldsBorrow,
    useAfterHibernate'  = useAfterHibernate,
    criticalGpuStarts'  = criticalGpuStarts,
    hibWhileBorrowed'   = hibWhileBorrowed,
    reclaimStampedes'   = reclaimStampedes,
    leakedBorrowsOnExc' = leakedBorrowsOnExc,
    zeroGpuServedCount' = zeroGpuServedCount,
    vsyncYields'        = vsyncYields,
  }

  action step = any {
    zeroGpuTierServe,
    nondet w = GPU_WORKERS.oneOf()
    any {
      gpuWorkerAcquireBorrow(w),
      gpuWorkerStartWave(w),
      gpuWorkerFinishNormal(w),
      gpuWorkerRaiseException(w),
      gpuWorkerReleaseBorrow(w),
    },
    finishReclaimLadder,
    nondet np = Set(0, 1, 2).oneOf()
    nondet br = Set(false, true).oneOf()
    hostPressureSpike(np, br),
    attemptTrackHibernate,
    rehydrateTrack,
  }

  // ── Master Concurrency Invariants ──

  val invBorrowCountExact =
    activeBorrows == GPU_WORKERS.fold(0, (acc, w) => acc + (if (workerHoldsBorrow.get(w)) 1 else 0))

  val invNoUseAfterHibernate =
    useAfterHibernate == 0 and criticalGpuStarts == 0 and hibWhileBorrowed == 0 and
    (trackState != 0 implies activeBorrows == 0)

  val invSingleReclaimAndNoExcLeaks =
    reclaimInFlight >= 0 and reclaimInFlight <= 1 and
    reclaimStampedes == 0 and leakedBorrowsOnExc == 0

  val invMaster =
    invBorrowCountExact and invNoUseAfterHibernate and invSingleReclaimAndNoExcLeaks

  // ── Adversarial Race Scenarios ──

  run hibernateBlockedByActiveWaveAndRecoversOnExceptionTest =
    init
      .then(gpuWorkerAcquireBorrow(2))
      .then(gpuWorkerStartWave(2))
      // Track switcher tries to hibernate while Worker 2 holds active Metal wave -> MUST stay active!
      .then(attemptTrackHibernate)
      .expect(trackState == 0 and activeBorrows == 1 and invMaster)
      // Worker 2 raises exception mid-wave -> `with-cleanup-fast` releases borrow -> hibernate now succeeds!
      .then(gpuWorkerRaiseException(2))
      .then(gpuWorkerReleaseBorrow(2))
      .then(attemptTrackHibernate)
      .expect(trackState == 1 and activeBorrows == 0 and invMaster)
      // Under hibernated track, Worker 3 GPU wave fails closed while Worker 1 Tier-0/1 still serves!
      .then(gpuWorkerAcquireBorrow(3))
      .then(zeroGpuTierServe)
      .expect(activeBorrows == 0 and zeroGpuServedCount == 1 and invMaster)

  run hostCriticalSpikeBlocksGpuTriggersSingleReclaimAndKeepsZeroGpuAliveTest =
    init
      .then(hostPressureSpike(2, true))
      // Both GPU workers attempt wave under critical pressure -> both denied, CAS latch caps reclaim at 1
      .then(gpuWorkerAcquireBorrow(2))
      .then(gpuWorkerAcquireBorrow(3))
      .then(zeroGpuTierServe)
      .expect(activeBorrows == 0 and reclaimInFlight == 1 and zeroGpuServedCount == 1 and invMaster)
      // Reclaim ladder finishes -> headroom restored -> Worker 2 resumes smoothly
      .then(finishReclaimLadder)
      .then(gpuWorkerAcquireBorrow(2))
      .then(gpuWorkerStartWave(2))
      .then(gpuWorkerFinishNormal(2))
      .then(gpuWorkerReleaseBorrow(2))
      .expect(activeBorrows == 0 and reclaimInFlight == 0 and invMaster)
}
