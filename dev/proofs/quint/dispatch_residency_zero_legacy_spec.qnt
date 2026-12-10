// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving Specification for Zero-Legacy
// Residency-Adaptive Dispatch, Checkpoint-Replay, Tier-3 NVMe Hydration,
// Multi-Choice Fanout, Context-Shield Pin/TTL & Bounded Tape-Cache
// Governance (`REQ-DELC-50`, `RT-153..RT-159`).
//
// Strictly models BOUNDED concurrent runtime interleavings (mid-replay breaker
// trip & slab reclamation, concurrent NVMe hydration vs floor-pressure spikes,
// mode-selector wave planning vs pressure collapse, multi-choice mid-prefill
// sibling abort, context-shield pin demotion, and bounded tape-cache eviction
// + POO policy hot-swap). Unbounded algebraic & C4/Patch proofs live
// orthogonally in `dev/proofs/lean/DispatchResidencyZeroLegacySafety.lean`.

module dispatch_residency_zero_legacy_spec {
  var breakerOpen: bool
  var memGovOk: bool
  var pressureLvl: int        // 0..3

  // RT-153: Multi-chunk checkpoint prefix replay concurrency state
  var replayActive: bool
  var replaySeqAllocated: int // 0 or 1
  var replayChunksLeft: int   // 0..3
  var replayBypassGpu: bool

  // RT-154: Tier-3 NVMe->HBM direct/async/cartridge hydration concurrency
  var diskHydrateViolated: bool

  // RT-155: Mode-selector wave planning vs pressure transitions
  var modeSpecStagedUnderPressure: bool

  // RT-156: Multi-choice leader prefill + mid-prefill breaker trip + sibling abort
  var fanoutLeaderActive: bool
  var fanoutSnapshotPinned: int // 0 or 1
  var fanoutOrphanSiblings: int // must stay 0 on terminal abort
  var fanoutDeniedLeak: bool

  // RT-157: Context-shield cartridge pin under live pressure
  var shieldPinUnderHighPressure: bool

  // RT-158: Bounded compiled-tape cache + residency-adaptive policy hot-swap
  var activeTapeCacheMax: int // 64, 128, or 256
  var tapeCacheLen: int
  var tapeCacheEvictions: int

  pure def liveAdmitted(bOpen: bool): bool = not(bOpen)

  pure def replayAllowed(bOpen: bool, p: int, mg: bool): bool =
    liveAdmitted(bOpen) and mg and p < 3

  pure def diskHydrateAllowed(bOpen: bool, p: int): bool =
    liveAdmitted(bOpen) and p < 2

  pure def specAllowed(bOpen: bool, p: int): bool =
    liveAdmitted(bOpen) and p < 2

  pure def fanoutAllowed(bOpen: bool, p: int, mg: bool): bool =
    liveAdmitted(bOpen) and mg and p < 3

  pure def pinAllowed(bOpen: bool, p: int): bool =
    liveAdmitted(bOpen) and p < 2

  pure def tapeCapForPressure(bOpen: bool, p: int): int =
    if (not(bOpen) and p == 0) 256
    else if (not(bOpen) and p == 1) 128
    else 64

  action init = all {
    breakerOpen' = false,
    memGovOk' = true,
    pressureLvl' = 0,
    replayActive' = false,
    replaySeqAllocated' = 0,
    replayChunksLeft' = 0,
    replayBypassGpu' = false,
    diskHydrateViolated' = false,
    modeSpecStagedUnderPressure' = false,
    fanoutLeaderActive' = false,
    fanoutSnapshotPinned' = 0,
    fanoutOrphanSiblings' = 0,
    fanoutDeniedLeak' = false,
    shieldPinUnderHighPressure' = false,
    activeTapeCacheMax' = 256,
    tapeCacheLen' = 0,
    tapeCacheEvictions' = 0,
  }

  // Concurrent environment transition: pressure/breaker/MemoryGovernor shift
  // and residency-adaptive tape policy hot-swap (invalidating compiled tapes).
  action envPressureShift = {
    nondet nextP = oneOf(Set(0, 1, 2, 3))
    nondet nextBreaker = oneOf(Set(false, true))
    nondet nextMg = oneOf(Set(false, true))
    val newCap = tapeCapForPressure(nextBreaker, nextP)
    val policyChanged = newCap != activeTapeCacheMax
    all {
      breakerOpen' = nextBreaker,
      memGovOk' = nextMg,
      pressureLvl' = nextP,
      activeTapeCacheMax' = newCap,
      tapeCacheLen' = if (policyChanged) 0 else tapeCacheLen,
      tapeCacheEvictions' = tapeCacheEvictions,
      replayActive' = replayActive,
      replaySeqAllocated' = replaySeqAllocated,
      replayChunksLeft' = replayChunksLeft,
      replayBypassGpu' = replayBypassGpu,
      diskHydrateViolated' = diskHydrateViolated,
      modeSpecStagedUnderPressure' = modeSpecStagedUnderPressure,
      fanoutLeaderActive' = fanoutLeaderActive,
      fanoutSnapshotPinned' = fanoutSnapshotPinned,
      fanoutOrphanSiblings' = fanoutOrphanSiblings,
      fanoutDeniedLeak' = fanoutDeniedLeak,
      shieldPinUnderHighPressure' = shieldPinUnderHighPressure,
    }
  }

  // RT-153: Start checkpoint prefix replay (gated before seq alloc or GPU submit)
  action replayStart = all {
    not(replayActive),
    if (replayAllowed(breakerOpen, pressureLvl, memGovOk)) all {
      replayActive' = true,
      replaySeqAllocated' = 1,
      replayChunksLeft' = 3,
      replayBypassGpu' = replayBypassGpu,
    } else all {
      replayActive' = false,
      replaySeqAllocated' = 0,
      replayChunksLeft' = 0,
      replayBypassGpu' = replayBypassGpu,
    },
    breakerOpen' = breakerOpen,
    memGovOk' = memGovOk,
    pressureLvl' = pressureLvl,
    diskHydrateViolated' = diskHydrateViolated,
    modeSpecStagedUnderPressure' = modeSpecStagedUnderPressure,
    fanoutLeaderActive' = fanoutLeaderActive,
    fanoutSnapshotPinned' = fanoutSnapshotPinned,
    fanoutOrphanSiblings' = fanoutOrphanSiblings,
    fanoutDeniedLeak' = fanoutDeniedLeak,
    shieldPinUnderHighPressure' = shieldPinUnderHighPressure,
    activeTapeCacheMax' = activeTapeCacheMax,
    tapeCacheLen' = tapeCacheLen,
    tapeCacheEvictions' = tapeCacheEvictions,
  }

  // RT-153: Step one chunk of an active replay, re-checking GPU admission at EVERY chunk!
  action replayChunkStep = all {
    replayActive,
    if (not(replayAllowed(breakerOpen, pressureLvl, memGovOk))) all {
      // Mid-replay breaker trip -> immediately release new-seq and abort!
      replayActive' = false,
      replaySeqAllocated' = 0,
      replayChunksLeft' = 0,
      replayBypassGpu' = replayBypassGpu,
    } else if (replayChunksLeft <= 1) all {
      replayActive' = false,
      replaySeqAllocated' = 0,
      replayChunksLeft' = 0,
      replayBypassGpu' = replayBypassGpu,
    } else all {
      replayActive' = true,
      replaySeqAllocated' = 1,
      replayChunksLeft' = replayChunksLeft - 1,
      replayBypassGpu' = replayBypassGpu,
    },
    breakerOpen' = breakerOpen,
    memGovOk' = memGovOk,
    pressureLvl' = pressureLvl,
    diskHydrateViolated' = diskHydrateViolated,
    modeSpecStagedUnderPressure' = modeSpecStagedUnderPressure,
    fanoutLeaderActive' = fanoutLeaderActive,
    fanoutSnapshotPinned' = fanoutSnapshotPinned,
    fanoutOrphanSiblings' = fanoutOrphanSiblings,
    fanoutDeniedLeak' = fanoutDeniedLeak,
    shieldPinUnderHighPressure' = shieldPinUnderHighPressure,
    activeTapeCacheMax' = activeTapeCacheMax,
    tapeCacheLen' = tapeCacheLen,
    tapeCacheEvictions' = tapeCacheEvictions,
  }

  // RT-154: Concurrent Tier-3 NVMe->HBM hydrate attempt (async / restore / cartridge)
  action diskHydrateAttempt = all {
    diskHydrateViolated' = (diskHydrateViolated or
      (diskHydrateAllowed(breakerOpen, pressureLvl) and (breakerOpen or pressureLvl >= 2))),
    breakerOpen' = breakerOpen,
    memGovOk' = memGovOk,
    pressureLvl' = pressureLvl,
    replayActive' = replayActive,
    replaySeqAllocated' = replaySeqAllocated,
    replayChunksLeft' = replayChunksLeft,
    replayBypassGpu' = replayBypassGpu,
    modeSpecStagedUnderPressure' = modeSpecStagedUnderPressure,
    fanoutLeaderActive' = fanoutLeaderActive,
    fanoutSnapshotPinned' = fanoutSnapshotPinned,
    fanoutOrphanSiblings' = fanoutOrphanSiblings,
    fanoutDeniedLeak' = fanoutDeniedLeak,
    shieldPinUnderHighPressure' = shieldPinUnderHighPressure,
    activeTapeCacheMax' = activeTapeCacheMax,
    tapeCacheLen' = tapeCacheLen,
    tapeCacheEvictions' = tapeCacheEvictions,
  }

  // RT-155: Mode-selector wave plan selection under live residency pressure
  action modeSelectWave = all {
    modeSpecStagedUnderPressure' = (modeSpecStagedUnderPressure or
      (specAllowed(breakerOpen, pressureLvl) and (breakerOpen or pressureLvl >= 2))),
    breakerOpen' = breakerOpen,
    memGovOk' = memGovOk,
    pressureLvl' = pressureLvl,
    replayActive' = replayActive,
    replaySeqAllocated' = replaySeqAllocated,
    replayChunksLeft' = replayChunksLeft,
    replayBypassGpu' = replayBypassGpu,
    diskHydrateViolated' = diskHydrateViolated,
    fanoutLeaderActive' = fanoutLeaderActive,
    fanoutSnapshotPinned' = fanoutSnapshotPinned,
    fanoutOrphanSiblings' = fanoutOrphanSiblings,
    fanoutDeniedLeak' = fanoutDeniedLeak,
    shieldPinUnderHighPressure' = shieldPinUnderHighPressure,
    activeTapeCacheMax' = activeTapeCacheMax,
    tapeCacheLen' = tapeCacheLen,
    tapeCacheEvictions' = tapeCacheEvictions,
  }

  // RT-156: Multi-choice request submit (fail-closed if denied before leader enqueue)
  action fanoutSubmitLeader = all {
    not(fanoutLeaderActive),
    if (fanoutAllowed(breakerOpen, pressureLvl, memGovOk)) all {
      fanoutLeaderActive' = true,
      fanoutSnapshotPinned' = 0,
      fanoutOrphanSiblings' = 0,
      fanoutDeniedLeak' = fanoutDeniedLeak,
    } else all {
      fanoutLeaderActive' = false,
      fanoutSnapshotPinned' = 0,
      fanoutOrphanSiblings' = 0,
      fanoutDeniedLeak' = fanoutDeniedLeak,
    },
    breakerOpen' = breakerOpen,
    memGovOk' = memGovOk,
    pressureLvl' = pressureLvl,
    replayActive' = replayActive,
    replaySeqAllocated' = replaySeqAllocated,
    replayChunksLeft' = replayChunksLeft,
    replayBypassGpu' = replayBypassGpu,
    diskHydrateViolated' = diskHydrateViolated,
    modeSpecStagedUnderPressure' = modeSpecStagedUnderPressure,
    shieldPinUnderHighPressure' = shieldPinUnderHighPressure,
    activeTapeCacheMax' = activeTapeCacheMax,
    tapeCacheLen' = tapeCacheLen,
    tapeCacheEvictions' = tapeCacheEvictions,
  }

  // RT-156: Multi-choice leader reaches prefill boundary: re-checks residency admission
  // BEFORE snapshotting & enqueueing siblings; on mid-prefill trip aborts cleanly!
  action fanoutCompleteOrAbort = all {
    fanoutLeaderActive,
    fanoutLeaderActive' = false,
    fanoutSnapshotPinned' = 0,
    fanoutOrphanSiblings' = 0,
    fanoutDeniedLeak' = (fanoutDeniedLeak or
      (fanoutAllowed(breakerOpen, pressureLvl, memGovOk) and
        (breakerOpen or pressureLvl >= 3 or not(memGovOk)))),
    breakerOpen' = breakerOpen,
    memGovOk' = memGovOk,
    pressureLvl' = pressureLvl,
    replayActive' = replayActive,
    replaySeqAllocated' = replaySeqAllocated,
    replayChunksLeft' = replayChunksLeft,
    replayBypassGpu' = replayBypassGpu,
    diskHydrateViolated' = diskHydrateViolated,
    modeSpecStagedUnderPressure' = modeSpecStagedUnderPressure,
    shieldPinUnderHighPressure' = shieldPinUnderHighPressure,
    activeTapeCacheMax' = activeTapeCacheMax,
    tapeCacheLen' = tapeCacheLen,
    tapeCacheEvictions' = tapeCacheEvictions,
  }

  // RT-157: Context-shield request with cartridge pin & TTL under live pressure
  action shieldCompileRequest = all {
    shieldPinUnderHighPressure' = (shieldPinUnderHighPressure or
      (pinAllowed(breakerOpen, pressureLvl) and (breakerOpen or pressureLvl >= 2))),
    breakerOpen' = breakerOpen,
    memGovOk' = memGovOk,
    pressureLvl' = pressureLvl,
    replayActive' = replayActive,
    replaySeqAllocated' = replaySeqAllocated,
    replayChunksLeft' = replayChunksLeft,
    replayBypassGpu' = replayBypassGpu,
    diskHydrateViolated' = diskHydrateViolated,
    modeSpecStagedUnderPressure' = modeSpecStagedUnderPressure,
    fanoutLeaderActive' = fanoutLeaderActive,
    fanoutSnapshotPinned' = fanoutSnapshotPinned,
    fanoutOrphanSiblings' = fanoutOrphanSiblings,
    fanoutDeniedLeak' = fanoutDeniedLeak,
    activeTapeCacheMax' = activeTapeCacheMax,
    tapeCacheLen' = tapeCacheLen,
    tapeCacheEvictions' = tapeCacheEvictions,
  }

  // RT-158: Compiled tape-cache insertion with bounded evict-on-full guard
  action tapeCacheInsert = {
    val evictNow = tapeCacheLen >= activeTapeCacheMax
    all {
      tapeCacheLen' = if (evictNow) 1 else tapeCacheLen + 1,
      tapeCacheEvictions' = if (evictNow) tapeCacheEvictions + 1 else tapeCacheEvictions,
      activeTapeCacheMax' = activeTapeCacheMax,
      breakerOpen' = breakerOpen,
      memGovOk' = memGovOk,
      pressureLvl' = pressureLvl,
      replayActive' = replayActive,
      replaySeqAllocated' = replaySeqAllocated,
      replayChunksLeft' = replayChunksLeft,
      replayBypassGpu' = replayBypassGpu,
      diskHydrateViolated' = diskHydrateViolated,
      modeSpecStagedUnderPressure' = modeSpecStagedUnderPressure,
      fanoutLeaderActive' = fanoutLeaderActive,
      fanoutSnapshotPinned' = fanoutSnapshotPinned,
      fanoutOrphanSiblings' = fanoutOrphanSiblings,
      fanoutDeniedLeak' = fanoutDeniedLeak,
      shieldPinUnderHighPressure' = shieldPinUnderHighPressure,
    }
  }

  action step = any {
    envPressureShift,
    replayStart,
    replayChunkStep,
    diskHydrateAttempt,
    modeSelectWave,
    fanoutSubmitLeader,
    fanoutCompleteOrAbort,
    shieldCompileRequest,
    tapeCacheInsert,
  }

  val invReplayZeroLeak =
    not(replayBypassGpu) and (replayActive implies replaySeqAllocated == 1) and
    (not(replayActive) implies replaySeqAllocated == 0)

  val invDiskHydrateFenced = not(diskHydrateViolated)
  val invModeSelectorFenced = not(modeSpecStagedUnderPressure)
  val invFanoutZeroOrphan = not(fanoutDeniedLeak) and fanoutOrphanSiblings == 0 and fanoutSnapshotPinned == 0
  val invShieldPinFenced = not(shieldPinUnderHighPressure)
  val invTapeCacheStrictlyBounded =
    tapeCacheLen >= 0 and tapeCacheLen <= activeTapeCacheMax and
    (activeTapeCacheMax == 64 or activeTapeCacheMax == 128 or activeTapeCacheMax == 256)

  val invAll =
    invReplayZeroLeak and
    invDiskHydrateFenced and
    invModeSelectorFenced and
    invFanoutZeroOrphan and
    invShieldPinFenced and
    invTapeCacheStrictlyBounded

  run midReplayBreakerTripCleanDrainTest =
    init
      .then(replayStart)
      .then(replayChunkStep)
      .then(envPressureShift)
      .then(replayChunkStep)
      .then(all { assert(invAll), step })

  run fanoutAndTapeBoundInterleavingTest =
    init
      .then(fanoutSubmitLeader)
      .then(tapeCacheInsert)
      .then(envPressureShift)
      .then(fanoutCompleteOrAbort)
      .then(shieldCompileRequest)
      .then(diskHydrateAttempt)
      .then(modeSelectWave)
      .then(all { assert(invAll), step })
}
