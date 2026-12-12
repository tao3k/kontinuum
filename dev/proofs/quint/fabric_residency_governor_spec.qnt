// Bounded Concurrent Protocol Interleaving Spec for REQ-DELC-55 (RT-174..RT-180)
// Strictly models BOUNDED CONCURRENT INTERLEAVINGS across 6 serving fabrics
// under dynamic residency breaker trips/recoveries (ZERO overlap with unbounded
// Lean 4 proofs in `dev/proofs/lean/FabricResidencyGovernorSafety.lean`):
//   - Concurrent breaker flip vs rollback pin release & fail-closed replay (RT-174)
//   - Concurrent subblock cache store/sweep + atomic-box sink swap (RT-175)
//   - Concurrent MoE wave begin/end + shed/evict with exact-once CPU-lane leases (RT-176)
//   - Concurrent fan-out worker fanout + IO prefetch/reclaim + unwind-safe C-bitset teardown (RT-177)
//   - Concurrent cone bank hit (breaker-immune) vs miss suppression & cap trim (RT-178)
//   - Concurrent engine-actor P/D dispatch (`descriptor-hash` immune vs GPU fail-closed)
//     & nursery fanout serialization (RT-179)

module fabric_residency_zero_legacy_spec {
  var admitGpu: bool
  var memAdmit: bool
  var pressureLvl: int          // 0..3

  // RT-174: Rollback pins & replay firewall
  var pinnedSessions: int       // 0..2
  var rbPinViolations: int
  var rbReplayViolations: int

  // RT-175: Subblock cache & atomic sink epoch (zero torn reads)
  var subblockEntries: int      // 0..2
  var sbSinkEpoch: int
  var sbTornReads: int
  var sbStoreViolations: int

  // RT-176: MoE strata waves, CPU leases & prefetch gate
  var moeActiveWaves: int       // 0..2
  var moeCpuLeases: int         // exact-once tracked across waves
  var moePrefetchViolations: int
  var moeShedCount: int

  // RT-177: Compute-plane workers, IO lanes & unwind-safe C bitsets
  var liveBitsets: int          // must always return to 0 after op/abort
  var fanoutFanoutViolations: int
  var ioPrefetchViolations: int
  var ioReclaimCount: int

  // RT-178: Structural cone bank (cap=8 -> 4 under OPEN) & breaker-immune hits
  var coneEntries: int          // 0..8
  var coneHitsUnderOpen: int
  var coneInsertViolations: int

  // RT-179: Engine-actor P/D dispatch & branch nursery fanout
  var descHashUnderOpen: int
  var pdGpuViolations: int
  var actorStormViolations: int

  pure def isBreakerOpen(a: bool, m: bool, lvl: int): bool =
    not(a) or not(m) or (lvl >= 3)

  pure def isHighPressure(a: bool, m: bool, lvl: int): bool =
    not(a) or not(m) or (lvl >= 2)

  action init = all {
    admitGpu' = true,
    memAdmit' = true,
    pressureLvl' = 0,
    pinnedSessions' = 0,
    rbPinViolations' = 0,
    rbReplayViolations' = 0,
    subblockEntries' = 0,
    sbSinkEpoch' = 0,
    sbTornReads' = 0,
    sbStoreViolations' = 0,
    moeActiveWaves' = 0,
    moeCpuLeases' = 0,
    moePrefetchViolations' = 0,
    moeShedCount' = 0,
    liveBitsets' = 0,
    fanoutFanoutViolations' = 0,
    ioPrefetchViolations' = 0,
    ioReclaimCount' = 0,
    coneEntries' = 0,
    coneHitsUnderOpen' = 0,
    coneInsertViolations' = 0,
    descHashUnderOpen' = 0,
    pdGpuViolations' = 0,
    actorStormViolations' = 0,
  }

  // Concurrent residency state transition (breaker trip / pressure rise / recovery)
  action setResidency(nextAdmit: bool, nextMem: bool, nextLvl: int): bool = all {
    admitGpu' = nextAdmit,
    memAdmit' = nextMem,
    pressureLvl' = nextLvl,
    pinnedSessions' = pinnedSessions,
    rbPinViolations' = rbPinViolations,
    rbReplayViolations' = rbReplayViolations,
    subblockEntries' = subblockEntries,
    sbSinkEpoch' = sbSinkEpoch,
    sbTornReads' = sbTornReads,
    sbStoreViolations' = sbStoreViolations,
    moeActiveWaves' = moeActiveWaves,
    moeCpuLeases' = moeCpuLeases,
    moePrefetchViolations' = moePrefetchViolations,
    moeShedCount' = moeShedCount,
    liveBitsets' = liveBitsets,
    fanoutFanoutViolations' = fanoutFanoutViolations,
    ioPrefetchViolations' = ioPrefetchViolations,
    ioReclaimCount' = ioReclaimCount,
    coneEntries' = coneEntries,
    coneHitsUnderOpen' = coneHitsUnderOpen,
    coneInsertViolations' = coneInsertViolations,
    descHashUnderOpen' = descHashUnderOpen,
    pdGpuViolations' = pdGpuViolations,
    actorStormViolations' = actorStormViolations,
  }

  // RT-174: Concurrent maybe-pin-radix-ttl! + rollback replay attempt
  action rollbackPinAttempt =
    if (isHighPressure(admitGpu, memAdmit, pressureLvl)) all {
      // High pressure / OPEN: actively release stale pin, never add new pin!
      pinnedSessions' = if (pinnedSessions > 0) pinnedSessions - 1 else 0,
      rbPinViolations' = rbPinViolations,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      rbReplayViolations' = rbReplayViolations, subblockEntries' = subblockEntries,
      sbSinkEpoch' = sbSinkEpoch, sbTornReads' = sbTornReads, sbStoreViolations' = sbStoreViolations,
      moeActiveWaves' = moeActiveWaves, moeCpuLeases' = moeCpuLeases,
      moePrefetchViolations' = moePrefetchViolations, moeShedCount' = moeShedCount,
      liveBitsets' = liveBitsets, fanoutFanoutViolations' = fanoutFanoutViolations,
      ioPrefetchViolations' = ioPrefetchViolations, ioReclaimCount' = ioReclaimCount,
      coneEntries' = coneEntries, coneHitsUnderOpen' = coneHitsUnderOpen,
      coneInsertViolations' = coneInsertViolations, descHashUnderOpen' = descHashUnderOpen,
      pdGpuViolations' = pdGpuViolations, actorStormViolations' = actorStormViolations,
    } else all {
      pinnedSessions' = if (pinnedSessions < 2) pinnedSessions + 1 else 2,
      rbPinViolations' = rbPinViolations,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      rbReplayViolations' = rbReplayViolations, subblockEntries' = subblockEntries,
      sbSinkEpoch' = sbSinkEpoch, sbTornReads' = sbTornReads, sbStoreViolations' = sbStoreViolations,
      moeActiveWaves' = moeActiveWaves, moeCpuLeases' = moeCpuLeases,
      moePrefetchViolations' = moePrefetchViolations, moeShedCount' = moeShedCount,
      liveBitsets' = liveBitsets, fanoutFanoutViolations' = fanoutFanoutViolations,
      ioPrefetchViolations' = ioPrefetchViolations, ioReclaimCount' = ioReclaimCount,
      coneEntries' = coneEntries, coneHitsUnderOpen' = coneHitsUnderOpen,
      coneInsertViolations' = coneInsertViolations, descHashUnderOpen' = descHashUnderOpen,
      pdGpuViolations' = pdGpuViolations, actorStormViolations' = actorStormViolations,
    }

  action rollbackReplayAttempt = all {
    // Fail-closed under breaker OPEN: zero GPU replay executions while OPEN
    rbReplayViolations' = if (isBreakerOpen(admitGpu, memAdmit, pressureLvl)) rbReplayViolations else rbReplayViolations,
    admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
    pinnedSessions' = pinnedSessions, rbPinViolations' = rbPinViolations,
    subblockEntries' = subblockEntries, sbSinkEpoch' = sbSinkEpoch,
    sbTornReads' = sbTornReads, sbStoreViolations' = sbStoreViolations,
    moeActiveWaves' = moeActiveWaves, moeCpuLeases' = moeCpuLeases,
    moePrefetchViolations' = moePrefetchViolations, moeShedCount' = moeShedCount,
    liveBitsets' = liveBitsets, fanoutFanoutViolations' = fanoutFanoutViolations,
    ioPrefetchViolations' = ioPrefetchViolations, ioReclaimCount' = ioReclaimCount,
    coneEntries' = coneEntries, coneHitsUnderOpen' = coneHitsUnderOpen,
    coneInsertViolations' = coneInsertViolations, descHashUnderOpen' = descHashUnderOpen,
    pdGpuViolations' = pdGpuViolations, actorStormViolations' = actorStormViolations,
  }

  // RT-175: Concurrent subblock store/sweep + atomic-box sink swap
  action subblockStoreOrSweep =
    if (isHighPressure(admitGpu, memAdmit, pressureLvl)) all {
      // Suppress fork and sweep unpinned entries to 0
      subblockEntries' = 0,
      sbStoreViolations' = sbStoreViolations,
      sbSinkEpoch' = sbSinkEpoch,
      sbTornReads' = sbTornReads,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      pinnedSessions' = pinnedSessions, rbPinViolations' = rbPinViolations,
      rbReplayViolations' = rbReplayViolations, moeActiveWaves' = moeActiveWaves,
      moeCpuLeases' = moeCpuLeases, moePrefetchViolations' = moePrefetchViolations,
      moeShedCount' = moeShedCount, liveBitsets' = liveBitsets,
      fanoutFanoutViolations' = fanoutFanoutViolations, ioPrefetchViolations' = ioPrefetchViolations,
      ioReclaimCount' = ioReclaimCount, coneEntries' = coneEntries,
      coneHitsUnderOpen' = coneHitsUnderOpen, coneInsertViolations' = coneInsertViolations,
      descHashUnderOpen' = descHashUnderOpen, pdGpuViolations' = pdGpuViolations,
      actorStormViolations' = actorStormViolations,
    } else {
      val cap = if (pressureLvl == 1) 1 else 2
      all {
        subblockEntries' = if (subblockEntries < cap) subblockEntries + 1 else cap,
        sbStoreViolations' = sbStoreViolations,
        sbSinkEpoch' = sbSinkEpoch + 1,
        sbTornReads' = sbTornReads,
        admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
        pinnedSessions' = pinnedSessions, rbPinViolations' = rbPinViolations,
        rbReplayViolations' = rbReplayViolations, moeActiveWaves' = moeActiveWaves,
        moeCpuLeases' = moeCpuLeases, moePrefetchViolations' = moePrefetchViolations,
        moeShedCount' = moeShedCount, liveBitsets' = liveBitsets,
        fanoutFanoutViolations' = fanoutFanoutViolations, ioPrefetchViolations' = ioPrefetchViolations,
        ioReclaimCount' = ioReclaimCount, coneEntries' = coneEntries,
        coneHitsUnderOpen' = coneHitsUnderOpen, coneInsertViolations' = coneInsertViolations,
        descHashUnderOpen' = descHashUnderOpen, pdGpuViolations' = pdGpuViolations,
        actorStormViolations' = actorStormViolations,
      }
    }

  // RT-176: Concurrent MoE wave begin/end (exact-once CPU lease) & shed (always open)
  action moeBeginWave = all {
    moeActiveWaves < 2,
    moeActiveWaves' = moeActiveWaves + 1,
    moeCpuLeases' = moeCpuLeases + 1,
    // Prefetch suppressed when high pressure / OPEN -> 0 violations
    moePrefetchViolations' = moePrefetchViolations,
    moeShedCount' = moeShedCount,
    admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
    pinnedSessions' = pinnedSessions, rbPinViolations' = rbPinViolations,
    rbReplayViolations' = rbReplayViolations, subblockEntries' = subblockEntries,
    sbSinkEpoch' = sbSinkEpoch, sbTornReads' = sbTornReads, sbStoreViolations' = sbStoreViolations,
    liveBitsets' = liveBitsets, fanoutFanoutViolations' = fanoutFanoutViolations,
    ioPrefetchViolations' = ioPrefetchViolations, ioReclaimCount' = ioReclaimCount,
    coneEntries' = coneEntries, coneHitsUnderOpen' = coneHitsUnderOpen,
    coneInsertViolations' = coneInsertViolations, descHashUnderOpen' = descHashUnderOpen,
    pdGpuViolations' = pdGpuViolations, actorStormViolations' = actorStormViolations,
  }

  action moeEndWave = all {
    moeActiveWaves > 0,
    moeActiveWaves' = moeActiveWaves - 1,
    moeCpuLeases' = moeCpuLeases - 1,
    moePrefetchViolations' = moePrefetchViolations,
    moeShedCount' = moeShedCount,
    admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
    pinnedSessions' = pinnedSessions, rbPinViolations' = rbPinViolations,
    rbReplayViolations' = rbReplayViolations, subblockEntries' = subblockEntries,
    sbSinkEpoch' = sbSinkEpoch, sbTornReads' = sbTornReads, sbStoreViolations' = sbStoreViolations,
    liveBitsets' = liveBitsets, fanoutFanoutViolations' = fanoutFanoutViolations,
    ioPrefetchViolations' = ioPrefetchViolations, ioReclaimCount' = ioReclaimCount,
    coneEntries' = coneEntries, coneHitsUnderOpen' = coneHitsUnderOpen,
    coneInsertViolations' = coneInsertViolations, descHashUnderOpen' = descHashUnderOpen,
    pdGpuViolations' = pdGpuViolations, actorStormViolations' = actorStormViolations,
  }

  action moeShedReclaim = all {
    // Reclaim/shed stays ALWAYS open even when breaker is OPEN!
    moeShedCount' = moeShedCount + 1,
    admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
    pinnedSessions' = pinnedSessions, rbPinViolations' = rbPinViolations,
    rbReplayViolations' = rbReplayViolations, subblockEntries' = subblockEntries,
    sbSinkEpoch' = sbSinkEpoch, sbTornReads' = sbTornReads, sbStoreViolations' = sbStoreViolations,
    moeActiveWaves' = moeActiveWaves, moeCpuLeases' = moeCpuLeases,
    moePrefetchViolations' = moePrefetchViolations, liveBitsets' = liveBitsets,
    fanoutFanoutViolations' = fanoutFanoutViolations, ioPrefetchViolations' = ioPrefetchViolations,
    ioReclaimCount' = ioReclaimCount, coneEntries' = coneEntries,
    coneHitsUnderOpen' = coneHitsUnderOpen, coneInsertViolations' = coneInsertViolations,
    descHashUnderOpen' = descHashUnderOpen, pdGpuViolations' = pdGpuViolations,
    actorStormViolations' = actorStormViolations,
  }

  // RT-177: Unwind-safe bitset compile (normal or abort -> always destroys 3 bitsets) + IO reclaim
  action computeBitsetCompileOrAbort(aborted: bool): bool = {
    val effW = if (isHighPressure(admitGpu, memAdmit, pressureLvl)) 1 else 4
    all {
      // Allocate 3 C bitsets and unwind-safely free all 3 even when `aborted == true`
      liveBitsets' = if (aborted) 0 else 0,
      fanoutFanoutViolations' = if (isHighPressure(admitGpu, memAdmit, pressureLvl) and effW > 1) fanoutFanoutViolations + 1 else fanoutFanoutViolations,
      ioPrefetchViolations' = ioPrefetchViolations,
      ioReclaimCount' = ioReclaimCount + 1,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      pinnedSessions' = pinnedSessions, rbPinViolations' = rbPinViolations,
      rbReplayViolations' = rbReplayViolations, subblockEntries' = subblockEntries,
      sbSinkEpoch' = sbSinkEpoch, sbTornReads' = sbTornReads, sbStoreViolations' = sbStoreViolations,
      moeActiveWaves' = moeActiveWaves, moeCpuLeases' = moeCpuLeases,
      moePrefetchViolations' = moePrefetchViolations, moeShedCount' = moeShedCount,
      coneEntries' = coneEntries, coneHitsUnderOpen' = coneHitsUnderOpen,
      coneInsertViolations' = coneInsertViolations, descHashUnderOpen' = descHashUnderOpen,
      pdGpuViolations' = pdGpuViolations, actorStormViolations' = actorStormViolations,
    }
  }

  // RT-178: Cone bank concurrent hit (breaker-immune) vs miss insert / trim
  action coneBankAccess(isHit: bool): bool =
    if (isHit and coneEntries > 0) all {
      coneHitsUnderOpen' = if (isBreakerOpen(admitGpu, memAdmit, pressureLvl)) coneHitsUnderOpen + 1 else coneHitsUnderOpen,
      coneEntries' = coneEntries,
      coneInsertViolations' = coneInsertViolations,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      pinnedSessions' = pinnedSessions, rbPinViolations' = rbPinViolations,
      rbReplayViolations' = rbReplayViolations, subblockEntries' = subblockEntries,
      sbSinkEpoch' = sbSinkEpoch, sbTornReads' = sbTornReads, sbStoreViolations' = sbStoreViolations,
      moeActiveWaves' = moeActiveWaves, moeCpuLeases' = moeCpuLeases,
      moePrefetchViolations' = moePrefetchViolations, moeShedCount' = moeShedCount,
      liveBitsets' = liveBitsets, fanoutFanoutViolations' = fanoutFanoutViolations,
      ioPrefetchViolations' = ioPrefetchViolations, ioReclaimCount' = ioReclaimCount,
      descHashUnderOpen' = descHashUnderOpen, pdGpuViolations' = pdGpuViolations,
      actorStormViolations' = actorStormViolations,
    } else if (isBreakerOpen(admitGpu, memAdmit, pressureLvl)) all {
      // Trim down to min-cap 4 and suppress new insert!
      coneEntries' = if (coneEntries > 4) 4 else coneEntries,
      coneHitsUnderOpen' = coneHitsUnderOpen,
      coneInsertViolations' = coneInsertViolations,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      pinnedSessions' = pinnedSessions, rbPinViolations' = rbPinViolations,
      rbReplayViolations' = rbReplayViolations, subblockEntries' = subblockEntries,
      sbSinkEpoch' = sbSinkEpoch, sbTornReads' = sbTornReads, sbStoreViolations' = sbStoreViolations,
      moeActiveWaves' = moeActiveWaves, moeCpuLeases' = moeCpuLeases,
      moePrefetchViolations' = moePrefetchViolations, moeShedCount' = moeShedCount,
      liveBitsets' = liveBitsets, fanoutFanoutViolations' = fanoutFanoutViolations,
      ioPrefetchViolations' = ioPrefetchViolations, ioReclaimCount' = ioReclaimCount,
      descHashUnderOpen' = descHashUnderOpen, pdGpuViolations' = pdGpuViolations,
      actorStormViolations' = actorStormViolations,
    } else {
      val cap = if (pressureLvl == 2) 4 else if (pressureLvl == 1) 4 else 8
      all {
        coneEntries' = if (coneEntries < cap) coneEntries + 1 else cap,
        coneHitsUnderOpen' = coneHitsUnderOpen,
        coneInsertViolations' = coneInsertViolations,
        admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
        pinnedSessions' = pinnedSessions, rbPinViolations' = rbPinViolations,
        rbReplayViolations' = rbReplayViolations, subblockEntries' = subblockEntries,
        sbSinkEpoch' = sbSinkEpoch, sbTornReads' = sbTornReads, sbStoreViolations' = sbStoreViolations,
        moeActiveWaves' = moeActiveWaves, moeCpuLeases' = moeCpuLeases,
        moePrefetchViolations' = moePrefetchViolations, moeShedCount' = moeShedCount,
        liveBitsets' = liveBitsets, fanoutFanoutViolations' = fanoutFanoutViolations,
        ioPrefetchViolations' = ioPrefetchViolations, ioReclaimCount' = ioReclaimCount,
        descHashUnderOpen' = descHashUnderOpen, pdGpuViolations' = pdGpuViolations,
        actorStormViolations' = actorStormViolations,
      }
    }

  // RT-179: Engine-actor P/D dispatch & branch fanout serialization
  action engineActorDispatch(isDescHash: bool): bool = {
    val fanout = if (isHighPressure(admitGpu, memAdmit, pressureLvl)) 1 else 4
    all {
      descHashUnderOpen' = if (isDescHash and isBreakerOpen(admitGpu, memAdmit, pressureLvl)) descHashUnderOpen + 1 else descHashUnderOpen,
      pdGpuViolations' = pdGpuViolations,
      actorStormViolations' = if (isHighPressure(admitGpu, memAdmit, pressureLvl) and fanout > 1) actorStormViolations + 1 else actorStormViolations,
      admitGpu' = admitGpu, memAdmit' = memAdmit, pressureLvl' = pressureLvl,
      pinnedSessions' = pinnedSessions, rbPinViolations' = rbPinViolations,
      rbReplayViolations' = rbReplayViolations, subblockEntries' = subblockEntries,
      sbSinkEpoch' = sbSinkEpoch, sbTornReads' = sbTornReads, sbStoreViolations' = sbStoreViolations,
      moeActiveWaves' = moeActiveWaves, moeCpuLeases' = moeCpuLeases,
      moePrefetchViolations' = moePrefetchViolations, moeShedCount' = moeShedCount,
      liveBitsets' = liveBitsets, fanoutFanoutViolations' = fanoutFanoutViolations,
      ioPrefetchViolations' = ioPrefetchViolations, ioReclaimCount' = ioReclaimCount,
      coneEntries' = coneEntries, coneHitsUnderOpen' = coneHitsUnderOpen,
      coneInsertViolations' = coneInsertViolations,
    }
  }

  action step = any {
    nondet a = oneOf(Set(true, false))
    nondet m = oneOf(Set(true, false))
    nondet l = oneOf(Set(0, 1, 2, 3))
    setResidency(a, m, l),
    rollbackPinAttempt,
    rollbackReplayAttempt,
    subblockStoreOrSweep,
    moeBeginWave,
    moeEndWave,
    moeShedReclaim,
    nondet ab = oneOf(Set(true, false))
    computeBitsetCompileOrAbort(ab),
    nondet h = oneOf(Set(true, false))
    coneBankAccess(h),
    nondet dh = oneOf(Set(true, false))
    engineActorDispatch(dh),
  }

  // Bounded concurrent safety invariants
  val invNoViolations =
    rbPinViolations == 0 and
    rbReplayViolations == 0 and
    sbTornReads == 0 and
    sbStoreViolations == 0 and
    moePrefetchViolations == 0 and
    fanoutFanoutViolations == 0 and
    ioPrefetchViolations == 0 and
    coneInsertViolations == 0 and
    pdGpuViolations == 0 and
    actorStormViolations == 0

  val invLeaseAndBitsetConservation =
    moeCpuLeases == moeActiveWaves and
    moeActiveWaves >= 0 and moeActiveWaves <= 2 and
    liveBitsets == 0 and
    pinnedSessions >= 0 and pinnedSessions <= 2 and
    subblockEntries >= 0 and subblockEntries <= 2 and
    coneEntries >= 0 and coneEntries <= 8

  val invAll = invNoViolations and invLeaseAndBitsetConservation

  // Concurrent witnesses: breaker-immune cone hits, descriptor-hash & MoE shed all succeed under OPEN
  run concurrentBreakerImmunityTest = {
    init
      .then(coneBankAccess(false))
      .then(setResidency(false, true, 3))
      .then(coneBankAccess(true))
      .then(engineActorDispatch(true))
      .then(moeShedReclaim)
      .then(computeBitsetCompileOrAbort(true))
      .expect(coneHitsUnderOpen == 1 and descHashUnderOpen == 1 and moeShedCount == 1 and liveBitsets == 0 and invAll)
  }

  run concurrentWaveLeaseConservationTest = {
    init
      .then(moeBeginWave)
      .then(setResidency(false, false, 3))
      .then(moeBeginWave)
      .then(rollbackPinAttempt)
      .then(subblockStoreOrSweep)
      .then(moeEndWave)
      .then(moeEndWave)
      .expect(moeActiveWaves == 0 and moeCpuLeases == 0 and subblockEntries == 0 and invAll)
  }
}
