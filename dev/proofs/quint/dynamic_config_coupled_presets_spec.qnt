// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Runtime.Config
// Feature:   DynamicConfigCoupledPresetsSpec
//
// Bounded multi-actor concurrent TOCTOU, optimistic content-addressed digest
// CAS (`expected_digest`), and cross-domain obligation interleaving protocol.
//
// Strict separation of concerns vs. Lean 4:
//   - Lean 4 (`DynamicConfigCoupledPresetsSafety.lean`, deeply built on
//     `tao3k/lean-poo` `SlotSpec`, `C3`, `Patch`, `Invalidation.closePending`,
//     and `ComponentPublication.installChecked`) proves UNBOUNDED algebraic,
//     selective-invalidation, and batch-immunity properties.
//   - This Quint spec explores BOUNDED FINE-GRAINED MULTI-ACTOR INTERLEAVINGS
//     between:
//       * Actor 1 (`presetActor`): reads `liveDigest` off-lock, stages a preset
//         bundle, acquires locks, checks `stagedDigest == liveDigest` + coupled
//         obligations, commits or retries on 409 Conflict!
//       * Actor 2 (`raceActor`): concurrently mutates domains (advancing
//         `liveDigest` while Actor 1 is between off-lock plan and lock acquire!)
//         and also attempts invalid cross-domain states (dense + oversized tree,
//         truncated thinking budget, KV starvation) which MUST be rejected.
//       * Actor 3 (`doctorActor`): concurrently runs wait-free `doctor` and
//         `exportDigest` at ANY micro-step, verifying zero lost updates and
//         100% live cross-domain obligation satisfaction!

module dynamic_config_coupled_presets_spec {
  pure val NONE = 0
  pure val PRESET_ACTOR = 1
  pure val RACE_ACTOR = 2

  // Preset actor PCs:
  //   0 = Idle
  //   1 = PlannedOffLock  (captured stagedDigest, preparing candidate preset)
  //   2 = LockedCheck     (holds canonical bundle lock, ready for CAS + coupling check)
  pure val P_IDLE = 0
  pure val P_PLANNED = 1
  pure val P_LOCKED = 2

  // Race actor PCs:
  //   0 = Idle
  //   1 = LockedMutate
  pure val R_IDLE = 0
  pure val R_LOCKED = 1

  pure def coupledObligationsHold(
    activeCount: int,
    minLayers: int,
    hasDense: bool,
    sliceUs: int,
    maxTreeW: int,
    enableThink: bool,
    thinkMax: int,
    ansMax: int,
    rollingCold: int,
    poolWorkers: int,
    kvSlabs: int
  ): bool = and {
    rollingCold < minLayers,
    (not(hasDense)) or (sliceUs * maxTreeW <= 12000),
    (not(enableThink)) or (thinkMax >= ansMax),
    poolWorkers >= 1,
    (activeCount <= 1) or (kvSlabs >= activeCount * 32),
  }

  var lockOwner: int
  var pcPreset: int
  var pcRace: int
  var stagedDigest: int
  var stagedPresetKind: int // 0 = dense-high-throughput, 1 = deep-reasoning-verified, 2 = host-symbiotic-quiet

  // Live coupled configuration state across models x serving x headroom x concurrency
  var liveDigest: int
  var activeCount: int
  var minLayers: int
  var hasDense: bool
  var sliceUs: int
  var maxTreeW: int
  var enableThink: bool
  var thinkMax: int
  var ansMax: int
  var rollingCold: int
  var poolWorkers: int
  var kvSlabs: int

  // Witnesses & telemetry
  var presetCommits: int
  var presetDigestConflicts: int
  var raceCommits: int
  var raceCouplingRejects: int
  var doctorChecks: int
  var lastDoctorDigest: int
  var lostUpdateWitness: int
  var crossDomainViolationWitness: int

  action init = all {
    lockOwner' = NONE,
    pcPreset' = P_IDLE,
    pcRace' = R_IDLE,
    stagedDigest' = 1,
    stagedPresetKind' = 0,
    liveDigest' = 1,
    activeCount' = 1,
    minLayers' = 40,
    hasDense' = false,
    sliceUs' = 1200,
    maxTreeW' = 8,
    enableThink' = true,
    thinkMax' = 256,
    ansMax' = 128,
    rollingCold' = 0,
    poolWorkers' = 4,
    kvSlabs' = 192,
    presetCommits' = 0,
    presetDigestConflicts' = 0,
    raceCommits' = 0,
    raceCouplingRejects' = 0,
    doctorChecks' = 0,
    lastDoctorDigest' = 1,
    lostUpdateWitness' = 0,
    crossDomainViolationWitness' = 0,
  }

  // Actor 1 step 1: read liveDigest off-lock and stage a workload preset plan.
  action presetPlanOffLock(kind: int): bool = all {
    pcPreset == P_IDLE,
    lockOwner' = lockOwner,
    pcPreset' = P_PLANNED,
    pcRace' = pcRace,
    stagedDigest' = liveDigest,
    stagedPresetKind' = kind,
    liveDigest' = liveDigest,
    activeCount' = activeCount,
    minLayers' = minLayers,
    hasDense' = hasDense,
    sliceUs' = sliceUs,
    maxTreeW' = maxTreeW,
    enableThink' = enableThink,
    thinkMax' = thinkMax,
    ansMax' = ansMax,
    rollingCold' = rollingCold,
    poolWorkers' = poolWorkers,
    kvSlabs' = kvSlabs,
    presetCommits' = presetCommits,
    presetDigestConflicts' = presetDigestConflicts,
    raceCommits' = raceCommits,
    raceCouplingRejects' = raceCouplingRejects,
    doctorChecks' = doctorChecks,
    lastDoctorDigest' = lastDoctorDigest,
    lostUpdateWitness' = lostUpdateWitness,
    crossDomainViolationWitness' = crossDomainViolationWitness,
  }

  // Actor 1 step 2: acquire canonical multi-domain write lock.
  action presetAcquireLock: bool = all {
    pcPreset == P_PLANNED,
    lockOwner == NONE,
    lockOwner' = PRESET_ACTOR,
    pcPreset' = P_LOCKED,
    pcRace' = pcRace,
    stagedDigest' = stagedDigest,
    stagedPresetKind' = stagedPresetKind,
    liveDigest' = liveDigest,
    activeCount' = activeCount,
    minLayers' = minLayers,
    hasDense' = hasDense,
    sliceUs' = sliceUs,
    maxTreeW' = maxTreeW,
    enableThink' = enableThink,
    thinkMax' = thinkMax,
    ansMax' = ansMax,
    rollingCold' = rollingCold,
    poolWorkers' = poolWorkers,
    kvSlabs' = kvSlabs,
    presetCommits' = presetCommits,
    presetDigestConflicts' = presetDigestConflicts,
    raceCommits' = raceCommits,
    raceCouplingRejects' = raceCouplingRejects,
    doctorChecks' = doctorChecks,
    lastDoctorDigest' = lastDoctorDigest,
    lostUpdateWitness' = lostUpdateWitness,
    crossDomainViolationWitness' = crossDomainViolationWitness,
  }

  // Actor 1 step 3: verify optimistic digest CAS + coupled obligations, commit or 409 Conflict.
  action presetCommitOrConflict: bool = {
    val nActive = 1
    val nMinL = if (stagedPresetKind == 0) 60 else 40
    val nDense = stagedPresetKind == 0
    val nSlice = if (stagedPresetKind == 0) 900 else if (stagedPresetKind == 1) 1200 else 600
    val nTree = if (stagedPresetKind == 0) 4 else if (stagedPresetKind == 1) 8 else 4
    val nEnThink = stagedPresetKind == 1
    val nThink = if (stagedPresetKind == 1) 1024 else 0
    val nAns = if (stagedPresetKind == 1) 256 else 128
    val nKv = if (stagedPresetKind == 2) 128 else 256
    val digestFresh = stagedDigest == liveDigest
    val oblOk = coupledObligationsHold(
      nActive, nMinL, nDense, nSlice, nTree, nEnThink, nThink, nAns, rollingCold, poolWorkers, nKv
    )
    if (digestFresh and oblOk) all {
      pcPreset == P_LOCKED,
      lockOwner == PRESET_ACTOR,
      lockOwner' = NONE,
      pcPreset' = P_IDLE,
      pcRace' = pcRace,
      stagedDigest' = stagedDigest,
      stagedPresetKind' = stagedPresetKind,
      liveDigest' = liveDigest + 1,
      activeCount' = nActive,
      minLayers' = nMinL,
      hasDense' = nDense,
      sliceUs' = nSlice,
      maxTreeW' = nTree,
      enableThink' = nEnThink,
      thinkMax' = nThink,
      ansMax' = nAns,
      rollingCold' = rollingCold,
      poolWorkers' = poolWorkers,
      kvSlabs' = nKv,
      presetCommits' = presetCommits + 1,
      presetDigestConflicts' = presetDigestConflicts,
      raceCommits' = raceCommits,
      raceCouplingRejects' = raceCouplingRejects,
      doctorChecks' = doctorChecks,
      lastDoctorDigest' = lastDoctorDigest,
      lostUpdateWitness' = lostUpdateWitness,
      crossDomainViolationWitness' = crossDomainViolationWitness,
    } else all {
      pcPreset == P_LOCKED,
      lockOwner == PRESET_ACTOR,
      lockOwner' = NONE,
      pcPreset' = P_IDLE,
      pcRace' = pcRace,
      stagedDigest' = stagedDigest,
      stagedPresetKind' = stagedPresetKind,
      liveDigest' = liveDigest,
      activeCount' = activeCount,
      minLayers' = minLayers,
      hasDense' = hasDense,
      sliceUs' = sliceUs,
      maxTreeW' = maxTreeW,
      enableThink' = enableThink,
      thinkMax' = thinkMax,
      ansMax' = ansMax,
      rollingCold' = rollingCold,
      poolWorkers' = poolWorkers,
      kvSlabs' = kvSlabs,
      presetCommits' = presetCommits,
      presetDigestConflicts' = presetDigestConflicts + 1,
      raceCommits' = raceCommits,
      raceCouplingRejects' = raceCouplingRejects,
      doctorChecks' = doctorChecks,
      lastDoctorDigest' = lastDoctorDigest,
      lostUpdateWitness' = lostUpdateWitness,
      crossDomainViolationWitness' = crossDomainViolationWitness,
    }
  }

  // Actor 2 step 1: acquire lock to perform an interleaved mutation (may drift liveDigest!).
  action raceAcquireLock: bool = all {
    pcRace == R_IDLE,
    lockOwner == NONE,
    lockOwner' = RACE_ACTOR,
    pcPreset' = pcPreset,
    pcRace' = R_LOCKED,
    stagedDigest' = stagedDigest,
    stagedPresetKind' = stagedPresetKind,
    liveDigest' = liveDigest,
    activeCount' = activeCount,
    minLayers' = minLayers,
    hasDense' = hasDense,
    sliceUs' = sliceUs,
    maxTreeW' = maxTreeW,
    enableThink' = enableThink,
    thinkMax' = thinkMax,
    ansMax' = ansMax,
    rollingCold' = rollingCold,
    poolWorkers' = poolWorkers,
    kvSlabs' = kvSlabs,
    presetCommits' = presetCommits,
    presetDigestConflicts' = presetDigestConflicts,
    raceCommits' = raceCommits,
    raceCouplingRejects' = raceCouplingRejects,
    doctorChecks' = doctorChecks,
    lastDoctorDigest' = lastDoctorDigest,
    lostUpdateWitness' = lostUpdateWitness,
    crossDomainViolationWitness' = crossDomainViolationWitness,
  }

  // Actor 2 step 2: attempt either valid or adversarial cross-domain mutation.
  //   mode 0 = valid multi-model + sufficient KV slabs
  //   mode 1 = adversarial dense + oversized slice*tree (1500*16 = 24000 > 12000 -> MUST reject!)
  //   mode 2 = adversarial thinking enabled with thinkMax < ansMax (64 < 512 -> MUST reject!)
  //   mode 3 = adversarial multi-model KV starvation (activeCount=3, kvSlabs=32 < 96 -> MUST reject!)
  action raceAttemptMutate(mode: int): bool = {
    val nActive = if (mode == 0) 2 else if (mode == 3) 3 else activeCount
    val nDense = if (mode == 1) true else hasDense
    val nSlice = if (mode == 1) 1500 else if (mode == 0) 800 else sliceUs
    val nTree = if (mode == 1) 16 else if (mode == 0) 4 else maxTreeW
    val nEnThink = if (mode == 2) true else enableThink
    val nThink = if (mode == 2) 64 else thinkMax
    val nAns = if (mode == 2) 512 else ansMax
    val nKv = if (mode == 0) 192 else if (mode == 3) 32 else kvSlabs
    val oblOk = coupledObligationsHold(
      nActive, minLayers, nDense, nSlice, nTree, nEnThink, nThink, nAns, rollingCold, poolWorkers, nKv
    )
    if (oblOk) all {
      pcRace == R_LOCKED,
      lockOwner == RACE_ACTOR,
      lockOwner' = NONE,
      pcPreset' = pcPreset,
      pcRace' = R_IDLE,
      stagedDigest' = stagedDigest,
      stagedPresetKind' = stagedPresetKind,
      liveDigest' = liveDigest + 1,
      activeCount' = nActive,
      minLayers' = minLayers,
      hasDense' = nDense,
      sliceUs' = nSlice,
      maxTreeW' = nTree,
      enableThink' = nEnThink,
      thinkMax' = nThink,
      ansMax' = nAns,
      rollingCold' = rollingCold,
      poolWorkers' = poolWorkers,
      kvSlabs' = nKv,
      presetCommits' = presetCommits,
      presetDigestConflicts' = presetDigestConflicts,
      raceCommits' = raceCommits + 1,
      raceCouplingRejects' = raceCouplingRejects,
      doctorChecks' = doctorChecks,
      lastDoctorDigest' = lastDoctorDigest,
      lostUpdateWitness' = lostUpdateWitness,
      crossDomainViolationWitness' = crossDomainViolationWitness,
    } else all {
      pcRace == R_LOCKED,
      lockOwner == RACE_ACTOR,
      lockOwner' = NONE,
      pcPreset' = pcPreset,
      pcRace' = R_IDLE,
      stagedDigest' = stagedDigest,
      stagedPresetKind' = stagedPresetKind,
      liveDigest' = liveDigest,
      activeCount' = activeCount,
      minLayers' = minLayers,
      hasDense' = hasDense,
      sliceUs' = sliceUs,
      maxTreeW' = maxTreeW,
      enableThink' = enableThink,
      thinkMax' = thinkMax,
      ansMax' = ansMax,
      rollingCold' = rollingCold,
      poolWorkers' = poolWorkers,
      kvSlabs' = kvSlabs,
      presetCommits' = presetCommits,
      presetDigestConflicts' = presetDigestConflicts,
      raceCommits' = raceCommits,
      raceCouplingRejects' = raceCouplingRejects + 1,
      doctorChecks' = doctorChecks,
      lastDoctorDigest' = lastDoctorDigest,
      lostUpdateWitness' = lostUpdateWitness,
      crossDomainViolationWitness' = crossDomainViolationWitness,
    }
  }

  // Actor 3: wait-free concurrent doctor + digest export at ANY micro-step!
  action doctorInspectWaitFree: bool = {
    val okNow = coupledObligationsHold(
      activeCount, minLayers, hasDense, sliceUs, maxTreeW, enableThink, thinkMax, ansMax, rollingCold, poolWorkers, kvSlabs
    )
    all {
      lockOwner' = lockOwner,
      pcPreset' = pcPreset,
      pcRace' = pcRace,
      stagedDigest' = stagedDigest,
      stagedPresetKind' = stagedPresetKind,
      liveDigest' = liveDigest,
      activeCount' = activeCount,
      minLayers' = minLayers,
      hasDense' = hasDense,
      sliceUs' = sliceUs,
      maxTreeW' = maxTreeW,
      enableThink' = enableThink,
      thinkMax' = thinkMax,
      ansMax' = ansMax,
      rollingCold' = rollingCold,
      poolWorkers' = poolWorkers,
      kvSlabs' = kvSlabs,
      presetCommits' = presetCommits,
      presetDigestConflicts' = presetDigestConflicts,
      raceCommits' = raceCommits,
      raceCouplingRejects' = raceCouplingRejects,
      doctorChecks' = doctorChecks + 1,
      lastDoctorDigest' = liveDigest,
      lostUpdateWitness' = lostUpdateWitness,
      crossDomainViolationWitness' =
        if (okNow) crossDomainViolationWitness else crossDomainViolationWitness + 1,
    }
  }

  action step = any {
    nondet k = oneOf(Set(0, 1, 2))
    presetPlanOffLock(k),
    presetAcquireLock,
    presetCommitOrConflict,
    raceAcquireLock,
    nondet m = oneOf(Set(0, 1, 2, 3))
    raceAttemptMutate(m),
    doctorInspectWaitFree,
  }

  val invCrossDomainAlwaysCertified = and {
    coupledObligationsHold(
      activeCount, minLayers, hasDense, sliceUs, maxTreeW, enableThink, thinkMax, ansMax, rollingCold, poolWorkers, kvSlabs
    ),
    crossDomainViolationWitness == 0,
  }

  val invOptimisticCasAndMutexClean = and {
    lostUpdateWitness == 0,
    liveDigest >= 1,
    lastDoctorDigest <= liveDigest,
    not(pcPreset == P_LOCKED and pcRace == R_LOCKED),
    (pcPreset == P_LOCKED) implies (lockOwner == PRESET_ACTOR),
    (pcRace == R_LOCKED) implies (lockOwner == RACE_ACTOR),
  }

  val invAll = and {
    invCrossDomainAlwaysCertified,
    invOptimisticCasAndMutexClean,
  }

  // Adversarial TOCTOU race: Actor 1 plans at digest=1, Actor 2 drifts to digest=2,
  // Actor 1 gets 409 Conflict (zero lost update!), then re-plans at digest=2 and commits!
  run toctouDigestConflictAndRetryConvergenceTest =
    init
      .then(presetPlanOffLock(0))
      .then(raceAcquireLock)
      .then(raceAttemptMutate(0))
      .then(presetAcquireLock)
      .then(presetCommitOrConflict)
      .expect(liveDigest == 2 and presetCommits == 0 and presetDigestConflicts == 1 and invAll)
      .then(presetPlanOffLock(0))
      .then(presetAcquireLock)
      .then(presetCommitOrConflict)
      .expect(liveDigest == 3 and presetCommits == 1 and hasDense and sliceUs == 900 and invAll)

  // Adversarial cross-domain violations MUST be rejected fail-closed without drifting digest
  run adversarialCrossDomainCouplingRejectedTest =
    init
      .then(raceAcquireLock)
      .then(raceAttemptMutate(1))
      .then(raceAcquireLock)
      .then(raceAttemptMutate(2))
      .then(raceAcquireLock)
      .then(raceAttemptMutate(3))
      .then(doctorInspectWaitFree)
      .expect(liveDigest == 1 and raceCommits == 0 and raceCouplingRejects == 3 and invAll)

  // Wait-free doctor observes valid cross-domain state during mid-lock contention
  run concurrentDoctorDuringLockedPresetTest =
    init
      .then(presetPlanOffLock(1))
      .then(presetAcquireLock)
      .then(doctorInspectWaitFree)
      .then(presetCommitOrConflict)
      .then(doctorInspectWaitFree)
      .expect(liveDigest == 2 and doctorChecks == 2 and thinkMax == 1024 and invAll)
}
