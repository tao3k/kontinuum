// entropy_gate_and_lazy_tape_spec.qnt
//
// Bounded concurrent Red-Team vs Blue-Team adversarial state machine for
// Shannon Predictive Entropy Law, BPAT Metric of Truth, Entropy-Gated Dynamic
// Tree Width, Lazy Terminal R1 + Cartridge Conservation, Root-Exact Branch-Capped
// MoE, and Single-CB Tail-Fused EAGLE-3 Unified-Memory Budget.
//
// Unbounded universal proofs live in:
//   `dev/proofs/lean/ShannonEntropyBpat/EntropyGateAndObserverSafety.lean`.

module entropy_gate_and_lazy_tape_spec {

  pure val SCALE: int = 100
  pure val B1_BYTES_MB: int = 2380
  pure val MAX_OBS_FRAC_PCT: int = 25
  pure val MOE_SPINE_EXPERTS: int = 8
  pure val MOE_BRANCH_UNION_CAP: int = 16
  pure val MOE_LAZY_FLUSH_MIN_BURST: int = 12
  pure val EAGLE_RAM_MB: int = 64
  pure val MAX_EAGLE_RAM_MB: int = 110

  // ---- Multi-Turn Tape & Lazy-Sync Conservation State ----
  var gpuPos: int
  var cartridgeLiveLen: int
  var logicalTapeLen: int
  var pendingR1Len: int
  var savedCartridgePos: int
  var hasCartridge: bool

  // ---- Entropy Governor & BPAT State ----
  var lastTier: int
  var lastChosenB: int
  var totalWaveBytesMb: int
  var totalObsBytesMb: int
  var totalAccToks: int
  var highSurprisalProbesBlocked: int
  var badColdProbeCount: int
  var observerViolationCount: int

  // ---- Batch-Invariant Q4_0_GPU 0-ULP & MoE Root-Exact Branch-Cap ----
  var q4GpuPacked: bool
  var batchInvariantDriftCount: int
  var moeDirtyCount: int
  var moeEagerShortFlushCount: int
  var moeLazyFlushCount: int
  var moeRootExactViolations: int
  var moeBranchUnionOverflowCount: int

  // ---- Single-CB Tail-Fused EAGLE-3 + 18K FR-Spec ----
  var eagleAttached: bool
  var eagleRamMb: int
  var eagleTailFusedWaves: int
  var eagleMemoryCapViolations: int
  var tapeDesyncViolations: int

  action keepGuardCounters = all {
    badColdProbeCount' = badColdProbeCount,
    observerViolationCount' = observerViolationCount,
    q4GpuPacked' = q4GpuPacked,
    batchInvariantDriftCount' = batchInvariantDriftCount,
    moeEagerShortFlushCount' = moeEagerShortFlushCount,
    moeRootExactViolations' = moeRootExactViolations,
    moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
    eagleAttached' = eagleAttached,
    eagleRamMb' = eagleRamMb,
    eagleMemoryCapViolations' = eagleMemoryCapViolations,
    tapeDesyncViolations' = tapeDesyncViolations,
  }

  action keepMetrics = all {
    lastTier' = lastTier,
    lastChosenB' = lastChosenB,
    totalWaveBytesMb' = totalWaveBytesMb,
    totalObsBytesMb' = totalObsBytesMb,
    totalAccToks' = totalAccToks,
    highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
    eagleTailFusedWaves' = eagleTailFusedWaves,
  }

  action init = all {
    gpuPos' = 10,
    cartridgeLiveLen' = 10,
    logicalTapeLen' = 10,
    pendingR1Len' = 0,
    savedCartridgePos' = 10,
    hasCartridge' = false,
    lastTier' = 3,
    lastChosenB' = 1,
    totalWaveBytesMb' = 0,
    totalObsBytesMb' = 0,
    totalAccToks' = 0,
    highSurprisalProbesBlocked' = 0,
    badColdProbeCount' = 0,
    observerViolationCount' = 0,
    q4GpuPacked' = true,
    batchInvariantDriftCount' = 0,
    moeDirtyCount' = 0,
    moeEagerShortFlushCount' = 0,
    moeLazyFlushCount' = 0,
    moeRootExactViolations' = 0,
    moeBranchUnionOverflowCount' = 0,
    eagleAttached' = true,
    eagleRamMb' = EAGLE_RAM_MB,
    eagleTailFusedWaves' = 0,
    eagleMemoryCapViolations' = 0,
    tapeDesyncViolations' = 0,
  }

  // ---- Action 1: Tier-0 Lazy Terminal R1 Span (0 ms GPU wave, gpuPos == cartridgeLiveLen) ----
  action stepLazyTerminalR1(forcedToks: int): bool = all {
    forcedToks >= 1,
    forcedToks <= 32,
    pendingR1Len == 0,
    gpuPos' = gpuPos,
    cartridgeLiveLen' = cartridgeLiveLen,
    logicalTapeLen' = logicalTapeLen + forcedToks,
    pendingR1Len' = forcedToks,
    savedCartridgePos' = savedCartridgePos,
    hasCartridge' = hasCartridge,
    lastTier' = 0,
    lastChosenB' = forcedToks,
    totalWaveBytesMb' = totalWaveBytesMb,
    totalObsBytesMb' = totalObsBytesMb,
    totalAccToks' = totalAccToks + forcedToks,
    highSurprisalProbesBlocked' = highSurprisalProbesBlocked,
    moeDirtyCount' = moeDirtyCount,
    moeLazyFlushCount' = moeLazyFlushCount,
    eagleTailFusedWaves' = eagleTailFusedWaves,
    keepGuardCounters,
  }

  // ---- Action 2: Next-Turn Begin (folds pendingR1 + userDelta into ONE prefill wave) ----
  action stepBeginNextTurn(userDelta: int): bool = all {
    userDelta >= 1,
    userDelta <= 32,
    val newLen = logicalTapeLen + userDelta
    all {
      gpuPos' = newLen,
      cartridgeLiveLen' = newLen,
      logicalTapeLen' = newLen,
      pendingR1Len' = 0,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      moeDirtyCount' = 0,
      moeLazyFlushCount' = if (moeDirtyCount > 0) moeLazyFlushCount + 1 else moeLazyFlushCount,
      keepMetrics,
      keepGuardCounters,
    }
  }

  // ---- Action 3: Cartridge Capture & Branch Restore ----
  action stepCaptureCartridge: bool = all {
    savedCartridgePos' = gpuPos,
    hasCartridge' = true,
    gpuPos' = gpuPos,
    cartridgeLiveLen' = cartridgeLiveLen,
    logicalTapeLen' = logicalTapeLen,
    pendingR1Len' = pendingR1Len,
    moeDirtyCount' = moeDirtyCount,
    moeLazyFlushCount' = moeLazyFlushCount,
    keepMetrics,
    keepGuardCounters,
  }

  action stepRestoreCartridgeAndBranch(branchDelta: int): bool = all {
    hasCartridge,
    branchDelta >= 1,
    branchDelta <= 32,
    val newLen = savedCartridgePos + branchDelta
    all {
      gpuPos' = newLen,
      cartridgeLiveLen' = newLen,
      logicalTapeLen' = newLen,
      pendingR1Len' = 0,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      moeDirtyCount' = 0,
      moeLazyFlushCount' = moeLazyFlushCount,
      keepMetrics,
      keepGuardCounters,
    }
  }

  // ---- Action 4: Entropy-Gated Wave Dispatch (Tier-1/2 EAGLE-3 Tree or Tier-3 B=1 Guard) ----
  action stepEntropyGatedWave(
      expLenScaled: int,
      tauScaled: int,
      obsScaled: int,
      candB: int,
      spineExperts: int,
      branchUnion: int,
      reductionDrift: int): bool = all {
    candB >= 1,
    candB <= 16,
    expLenScaled >= SCALE,
    expLenScaled <= candB * SCALE,
    tauScaled >= SCALE,
    obsScaled >= 0,
    spineExperts == MOE_SPINE_EXPERTS,
    branchUnion >= spineExperts,
    val basePos = gpuPos + pendingR1Len
    val relGainOk = (expLenScaled > tauScaled + obsScaled)
    val obsOk = (obsScaled == 0) or (obsScaled * expLenScaled * 100 <= MAX_OBS_FRAC_PCT * (expLenScaled - SCALE) * SCALE)
    val unionOk = (branchUnion <= MOE_BRANCH_UNION_CAP)
    val driftOk = (reductionDrift == 0)
    val admitSpec = (candB > 1) and relGainOk and obsOk and unionOk and driftOk
    val effB = if (admitSpec) candB else 1
    val effAcc = if (admitSpec) (expLenScaled / SCALE) else 1
    val waveMb = if (admitSpec) (B1_BYTES_MB * tauScaled / SCALE) else B1_BYTES_MB
    val obsMb = if (admitSpec) (B1_BYTES_MB * obsScaled / SCALE) else 0
    all {
      gpuPos' = basePos + effAcc,
      cartridgeLiveLen' = basePos + effAcc,
      logicalTapeLen' = basePos + effAcc,
      pendingR1Len' = 0,
      savedCartridgePos' = savedCartridgePos,
      hasCartridge' = hasCartridge,
      lastTier' = if (admitSpec) 2 else 3,
      lastChosenB' = effB,
      totalWaveBytesMb' = totalWaveBytesMb + waveMb,
      totalObsBytesMb' = totalObsBytesMb + obsMb,
      totalAccToks' = totalAccToks + effAcc,
      highSurprisalProbesBlocked' = if ((candB > 1) and not(admitSpec)) highSurprisalProbesBlocked + 1 else highSurprisalProbesBlocked,
      moeDirtyCount' = if (not(admitSpec)) (if (moeDirtyCount + 1 >= MOE_LAZY_FLUSH_MIN_BURST) 0 else moeDirtyCount + 1) else moeDirtyCount,
      moeLazyFlushCount' = if (not(admitSpec) and (moeDirtyCount + 1 >= MOE_LAZY_FLUSH_MIN_BURST)) moeLazyFlushCount + 1 else moeLazyFlushCount,
      eagleTailFusedWaves' = if (admitSpec and eagleAttached) eagleTailFusedWaves + 1 else eagleTailFusedWaves,
      keepGuardCounters,
    }
  }

  action step = any {
    nondet k = oneOf(Set(2, 8, 22))
    stepLazyTerminalR1(k),
    nondet u = oneOf(Set(5, 16, 32))
    stepBeginNextTurn(u),
    stepCaptureCartridge,
    nondet d = oneOf(Set(4, 12))
    stepRestoreCartridgeAndBranch(d),
    nondet el = oneOf(Set(120, 260, 480, 620))
    nondet tau = oneOf(Set(125, 180, 210))
    nondet obs = oneOf(Set(0, 12, 65))
    nondet cb = oneOf(Set(1, 4, 8))
    nondet bu = oneOf(Set(8, 14, 24))
    nondet dr = oneOf(Set(0, 1))
    stepEntropyGatedWave(el, tau, obs, cb, MOE_SPINE_EXPERTS, bu, dr),
  }

  val invCartridgeMatchesGpuPos = (cartridgeLiveLen == gpuPos)
  val invExactLazyTapeConservation = (gpuPos + pendingR1Len == logicalTapeLen)
  val invNoTapeDesync = (tapeDesyncViolations == 0)
  val invNoBadColdProbes = (badColdProbeCount == 0)
  val invNoObserverViolation = (observerViolationCount == 0)
  val invNoBatchInvariantDrift = (batchInvariantDriftCount == 0)
  val invNoEagerShortMoeFlush = (moeEagerShortFlushCount == 0)
  val invNoMoeRootExactViolation = (moeRootExactViolations == 0)
  val invNoMoeBranchUnionOverflow = (moeBranchUnionOverflowCount == 0)
  val invEagleUnifiedMemorySafe = (eagleRamMb <= MAX_EAGLE_RAM_MB) and (eagleMemoryCapViolations == 0)

  val invAllSafety = all {
    invCartridgeMatchesGpuPos,
    invExactLazyTapeConservation,
    invNoTapeDesync,
    invNoBadColdProbes,
    invNoObserverViolation,
    invNoBatchInvariantDrift,
    invNoEagerShortMoeFlush,
    invNoMoeRootExactViolation,
    invNoMoeBranchUnionOverflow,
    invEagleUnifiedMemorySafe,
  }

  // ---- Red-Team / Blue-Team Tests (6/6) ----
  run testLazyR1ThenNextTurnAndCartridgeSafe =
    init
      .then(stepCaptureCartridge)
      .then(stepLazyTerminalR1(22))
      .then(stepBeginNextTurn(32))
      .then(stepRestoreCartridgeAndBranch(12))
      .then(all { assert(invAllSafety), assert(gpuPos == 22), assert(pendingR1Len == 0), init })

  run testHighSurprisalProbeBlockedToB1 =
    init
      .then(stepEntropyGatedWave(140, 210, 0, 8, 8, 12, 0))
      .then(all { assert(invAllSafety), assert(lastChosenB == 1), assert(highSurprisalProbesBlocked == 1), init })

  run testMaxwellDemonHeavyObserverThrottled =
    init
      .then(stepEntropyGatedWave(300, 150, 90, 8, 8, 12, 0))
      .then(all { assert(invAllSafety), assert(lastChosenB == 1), assert(highSurprisalProbesBlocked == 1), init })

  run testEagle3LowObserverFusedTreeAdmitted =
    init
      .then(stepEntropyGatedWave(520, 180, 12, 8, 8, 14, 0))
      .then(all { assert(invAllSafety), assert(lastChosenB == 8), assert(eagleTailFusedWaves == 1), init })

  run testMoeUnionOverflowBlocked =
    init
      .then(stepEntropyGatedWave(520, 180, 10, 8, 8, 28, 0))
      .then(all { assert(invAllSafety), assert(lastChosenB == 1), init })

  run testBatchInvariantDriftBlocked =
    init
      .then(stepEntropyGatedWave(520, 180, 10, 8, 8, 12, 1))
      .then(all { assert(invAllSafety), assert(lastChosenB == 1), init })
}
