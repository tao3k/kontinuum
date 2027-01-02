// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/EntropyGateLazyTapeSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module entropy_gate_and_lazy_tape_base {
  pure val SCALE = 100
  pure val B1_BYTES_MB = 2380
  pure val MAX_OBS_FRAC_PCT = 25
  pure val MOE_SPINE_EXPERTS = 8
  pure val MOE_BRANCH_UNION_CAP = 16
  pure val MOE_LAZY_FLUSH_MIN_BURST = 12
  pure val EAGLE_RAM_MB = 64
  pure val MAX_EAGLE_RAM_MB = 110

  var gpuPos: int
  var cartridgeLiveLen: int
  var logicalTapeLen: int
  var pendingR1Len: int
  var savedCartridgePos: int
  var hasCartridge: bool
  var tapeDesyncViolations: int
  var lastTier: int
  var lastChosenB: int
  var totalWaveBytesMb: int
  var totalObsBytesMb: int
  var totalAccToks: int
  var highSurprisalProbesBlocked: int
  var badColdProbeCount: int
  var observerViolationCount: int
  var q4GpuPacked: bool
  var batchInvariantDriftCount: int
  var moeDirtyCount: int
  var moeEagerShortFlushCount: int
  var moeLazyFlushCount: int
  var moeRootExactViolations: int
  var moeBranchUnionOverflowCount: int
  var eagleAttached: bool
  var eagleRamMb: int
  var eagleTailFusedWaves: int
  var eagleMemoryCapViolations: int

  action init = all {
    gpuPos' = 10,
    cartridgeLiveLen' = 10,
    logicalTapeLen' = 10,
    pendingR1Len' = 0,
    savedCartridgePos' = 10,
    hasCartridge' = false,
    tapeDesyncViolations' = 0,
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
  }

  action stepLazyTerminalR1(forcedToks: int): bool = all {
    (forcedToks >= 1),
    (forcedToks <= 32),
    (pendingR1Len == 0),
    logicalTapeLen' = (logicalTapeLen + forcedToks),
    pendingR1Len' = forcedToks,
    lastTier' = 0,
    lastChosenB' = forcedToks,
    totalAccToks' = (totalAccToks + forcedToks),
    gpuPos' = gpuPos, cartridgeLiveLen' = cartridgeLiveLen, savedCartridgePos' = savedCartridgePos, hasCartridge' = hasCartridge, tapeDesyncViolations' = tapeDesyncViolations, totalWaveBytesMb' = totalWaveBytesMb,
    totalObsBytesMb' = totalObsBytesMb, highSurprisalProbesBlocked' = highSurprisalProbesBlocked, badColdProbeCount' = badColdProbeCount, observerViolationCount' = observerViolationCount, q4GpuPacked' = q4GpuPacked, batchInvariantDriftCount' = batchInvariantDriftCount,
    moeDirtyCount' = moeDirtyCount, moeEagerShortFlushCount' = moeEagerShortFlushCount, moeLazyFlushCount' = moeLazyFlushCount, moeRootExactViolations' = moeRootExactViolations, moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount, eagleAttached' = eagleAttached,
    eagleRamMb' = eagleRamMb, eagleTailFusedWaves' = eagleTailFusedWaves, eagleMemoryCapViolations' = eagleMemoryCapViolations,
  }

  action stepBeginNextTurn(userDelta: int): bool = all {
    (userDelta >= 1),
    (userDelta <= 32),
    val newLen = (logicalTapeLen + userDelta)
    all {
      gpuPos' = newLen,
      cartridgeLiveLen' = newLen,
      logicalTapeLen' = newLen,
      pendingR1Len' = 0,
      moeDirtyCount' = 0,
      moeLazyFlushCount' = (if ((moeDirtyCount > 0)) (moeLazyFlushCount + 1) else moeLazyFlushCount),
      savedCartridgePos' = savedCartridgePos, hasCartridge' = hasCartridge, tapeDesyncViolations' = tapeDesyncViolations, lastTier' = lastTier, lastChosenB' = lastChosenB, totalWaveBytesMb' = totalWaveBytesMb,
      totalObsBytesMb' = totalObsBytesMb, totalAccToks' = totalAccToks, highSurprisalProbesBlocked' = highSurprisalProbesBlocked, badColdProbeCount' = badColdProbeCount, observerViolationCount' = observerViolationCount, q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount, moeEagerShortFlushCount' = moeEagerShortFlushCount, moeRootExactViolations' = moeRootExactViolations, moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount, eagleAttached' = eagleAttached, eagleRamMb' = eagleRamMb,
      eagleTailFusedWaves' = eagleTailFusedWaves, eagleMemoryCapViolations' = eagleMemoryCapViolations,
    },
  }

  action stepCaptureCartridge: bool = all {
    savedCartridgePos' = gpuPos,
    hasCartridge' = true,
    gpuPos' = gpuPos, cartridgeLiveLen' = cartridgeLiveLen, logicalTapeLen' = logicalTapeLen, pendingR1Len' = pendingR1Len, tapeDesyncViolations' = tapeDesyncViolations, lastTier' = lastTier,
    lastChosenB' = lastChosenB, totalWaveBytesMb' = totalWaveBytesMb, totalObsBytesMb' = totalObsBytesMb, totalAccToks' = totalAccToks, highSurprisalProbesBlocked' = highSurprisalProbesBlocked, badColdProbeCount' = badColdProbeCount,
    observerViolationCount' = observerViolationCount, q4GpuPacked' = q4GpuPacked, batchInvariantDriftCount' = batchInvariantDriftCount, moeDirtyCount' = moeDirtyCount, moeEagerShortFlushCount' = moeEagerShortFlushCount, moeLazyFlushCount' = moeLazyFlushCount,
    moeRootExactViolations' = moeRootExactViolations, moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount, eagleAttached' = eagleAttached, eagleRamMb' = eagleRamMb, eagleTailFusedWaves' = eagleTailFusedWaves, eagleMemoryCapViolations' = eagleMemoryCapViolations,
  }

  action stepRestoreCartridgeAndBranch(branchDelta: int): bool = all {
    hasCartridge,
    (branchDelta >= 1),
    (branchDelta <= 32),
    val newLen = (savedCartridgePos + branchDelta)
    all {
      gpuPos' = newLen,
      cartridgeLiveLen' = newLen,
      logicalTapeLen' = newLen,
      pendingR1Len' = 0,
      moeDirtyCount' = 0,
      savedCartridgePos' = savedCartridgePos, hasCartridge' = hasCartridge, tapeDesyncViolations' = tapeDesyncViolations, lastTier' = lastTier, lastChosenB' = lastChosenB, totalWaveBytesMb' = totalWaveBytesMb,
      totalObsBytesMb' = totalObsBytesMb, totalAccToks' = totalAccToks, highSurprisalProbesBlocked' = highSurprisalProbesBlocked, badColdProbeCount' = badColdProbeCount, observerViolationCount' = observerViolationCount, q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount, moeEagerShortFlushCount' = moeEagerShortFlushCount, moeLazyFlushCount' = moeLazyFlushCount, moeRootExactViolations' = moeRootExactViolations, moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount, eagleAttached' = eagleAttached,
      eagleRamMb' = eagleRamMb, eagleTailFusedWaves' = eagleTailFusedWaves, eagleMemoryCapViolations' = eagleMemoryCapViolations,
    },
  }

  action stepEntropyGatedWave(expLenScaled: int, tauScaled: int, obsScaled: int, candB: int, spineExperts: int, branchUnion: int, reductionDrift: int): bool = all {
    (candB >= 1),
    (candB <= 16),
    (expLenScaled >= SCALE),
    (expLenScaled <= (candB * SCALE)),
    (tauScaled >= SCALE),
    (obsScaled >= 0),
    (spineExperts == MOE_SPINE_EXPERTS),
    (branchUnion >= spineExperts),
    val basePos = (gpuPos + pendingR1Len)
    val relGainOk = (expLenScaled > (tauScaled + obsScaled))
    val obsOk = ((obsScaled == 0) or (((obsScaled * expLenScaled) * 100) <= ((MAX_OBS_FRAC_PCT * (expLenScaled - SCALE)) * SCALE)))
    val unionOk = (branchUnion <= MOE_BRANCH_UNION_CAP)
    val driftOk = (reductionDrift == 0)
    val admitSpec = and {
    (candB > 1),
    relGainOk,
    obsOk,
    unionOk,
    driftOk
  }
    val effB = (if (admitSpec) candB else 1)
    val effAcc = (if (admitSpec) (expLenScaled / SCALE) else 1)
    val waveMb = (if (admitSpec) ((B1_BYTES_MB * tauScaled) / SCALE) else B1_BYTES_MB)
    val obsMb = (if (admitSpec) ((B1_BYTES_MB * obsScaled) / SCALE) else 0)
    all {
      gpuPos' = (basePos + effAcc),
      cartridgeLiveLen' = (basePos + effAcc),
      logicalTapeLen' = (basePos + effAcc),
      pendingR1Len' = 0,
      lastTier' = (if (admitSpec) 2 else 3),
      lastChosenB' = effB,
      totalWaveBytesMb' = (totalWaveBytesMb + waveMb),
      totalObsBytesMb' = (totalObsBytesMb + obsMb),
      totalAccToks' = (totalAccToks + effAcc),
      highSurprisalProbesBlocked' = (if (((candB > 1) and not(admitSpec))) (highSurprisalProbesBlocked + 1) else highSurprisalProbesBlocked),
      moeDirtyCount' = (if (not(admitSpec)) (if (((moeDirtyCount + 1) >= MOE_LAZY_FLUSH_MIN_BURST)) 0 else (moeDirtyCount + 1)) else moeDirtyCount),
      moeLazyFlushCount' = (if ((not(admitSpec) and ((moeDirtyCount + 1) >= MOE_LAZY_FLUSH_MIN_BURST))) (moeLazyFlushCount + 1) else moeLazyFlushCount),
      eagleTailFusedWaves' = (if ((admitSpec and eagleAttached)) (eagleTailFusedWaves + 1) else eagleTailFusedWaves),
      savedCartridgePos' = savedCartridgePos, hasCartridge' = hasCartridge, tapeDesyncViolations' = tapeDesyncViolations, badColdProbeCount' = badColdProbeCount, observerViolationCount' = observerViolationCount, q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount, moeEagerShortFlushCount' = moeEagerShortFlushCount, moeRootExactViolations' = moeRootExactViolations, moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount, eagleAttached' = eagleAttached, eagleRamMb' = eagleRamMb,
      eagleMemoryCapViolations' = eagleMemoryCapViolations,
    },
  }

  action baseStep = any {
    {
      nondet forcedToks = oneOf(Set(2, 8, 22))
      stepLazyTerminalR1(forcedToks)
    },
    {
      nondet userDelta = oneOf(Set(5, 16, 32))
      stepBeginNextTurn(userDelta)
    },
    stepCaptureCartridge,
    {
      nondet branchDelta = oneOf(Set(4, 12))
      stepRestoreCartridgeAndBranch(branchDelta)
    },
    {
      nondet expLenScaled = oneOf(Set(120, 260, 480, 620))
      nondet tauScaled = oneOf(Set(125, 180, 210))
      nondet obsScaled = oneOf(Set(0, 12, 65))
      nondet candB = oneOf(Set(1, 4, 8))
      nondet branchUnion = oneOf(Set(8, 14, 24))
      nondet reductionDrift = oneOf(Set(0, 1))
      stepEntropyGatedWave(expLenScaled, tauScaled, obsScaled, candB, MOE_SPINE_EXPERTS, branchUnion, reductionDrift)
    },
  }

  val invCartridgeMatchesGpuPos = (cartridgeLiveLen == gpuPos)
  val invExactLazyTapeConservation = ((gpuPos + pendingR1Len) == logicalTapeLen)
  val invNoTapeDesync = (tapeDesyncViolations == 0)
  val invNoBadColdProbes = (badColdProbeCount == 0)
  val invNoObserverViolation = (observerViolationCount == 0)
  val invNoBatchInvariantDrift = (batchInvariantDriftCount == 0)
  val invNoEagerShortMoeFlush = (moeEagerShortFlushCount == 0)
  val invNoMoeRootExactViolation = (moeRootExactViolations == 0)
  val invNoMoeBranchUnionOverflow = (moeBranchUnionOverflowCount == 0)
  val invEagleUnifiedMemorySafe = ((eagleRamMb <= MAX_EAGLE_RAM_MB) and (eagleMemoryCapViolations == 0))

  val invAll = all {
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
}

module entropy_gate_and_lazy_tape_spec {
  import entropy_gate_and_lazy_tape_base.*
  export entropy_gate_and_lazy_tape_base.*

  action step = baseStep

  run testLazyR1ThenNextTurnAndCartridgeSafe =
    init
      .then(stepCaptureCartridge)
      .then(stepLazyTerminalR1(22))
      .then(stepBeginNextTurn(32))
      .then(stepRestoreCartridgeAndBranch(12))
      .expect(and {
    invAll,
    (gpuPos == 22),
    (pendingR1Len == 0)
  })

  run testHighSurprisalProbeBlockedToB1 =
    init
      .then(stepEntropyGatedWave(140, 210, 0, 8, 8, 12, 0))
      .expect(and {
    invAll,
    (lastChosenB == 1),
    (highSurprisalProbesBlocked == 1)
  })

  run testMaxwellDemonHeavyObserverThrottled =
    init
      .then(stepEntropyGatedWave(300, 150, 90, 8, 8, 12, 0))
      .expect(and {
    invAll,
    (lastChosenB == 1),
    (highSurprisalProbesBlocked == 1)
  })

  run testEagle3LowObserverFusedTreeAdmitted =
    init
      .then(stepEntropyGatedWave(520, 180, 12, 8, 8, 14, 0))
      .expect(and {
    invAll,
    (lastChosenB == 8),
    (eagleTailFusedWaves == 1)
  })

  run testMoeUnionOverflowBlocked =
    init
      .then(stepEntropyGatedWave(520, 180, 10, 8, 8, 28, 0))
      .expect(and {
    invAll,
    (lastChosenB == 1)
  })

  run testBatchInvariantDriftBlocked =
    init
      .then(stepEntropyGatedWave(520, 180, 10, 8, 8, 12, 1))
      .expect(and {
    invAll,
    (lastChosenB == 1)
  })
}

module neg1_lazy_r1_desync_tape {
  import entropy_gate_and_lazy_tape_base.*

  action stepLazyTerminalR1__mut(forcedToks: int): bool = all {
    (forcedToks >= 1),
    (forcedToks <= 32),
    (pendingR1Len == 0),
    logicalTapeLen' = (logicalTapeLen + forcedToks),
    pendingR1Len' = 0,
    lastTier' = 0,
    lastChosenB' = forcedToks,
    gpuPos' = gpuPos, cartridgeLiveLen' = cartridgeLiveLen, savedCartridgePos' = savedCartridgePos, hasCartridge' = hasCartridge, tapeDesyncViolations' = tapeDesyncViolations, totalWaveBytesMb' = totalWaveBytesMb,
    totalObsBytesMb' = totalObsBytesMb, totalAccToks' = totalAccToks, highSurprisalProbesBlocked' = highSurprisalProbesBlocked, badColdProbeCount' = badColdProbeCount, observerViolationCount' = observerViolationCount, q4GpuPacked' = q4GpuPacked,
    batchInvariantDriftCount' = batchInvariantDriftCount, moeDirtyCount' = moeDirtyCount, moeEagerShortFlushCount' = moeEagerShortFlushCount, moeLazyFlushCount' = moeLazyFlushCount, moeRootExactViolations' = moeRootExactViolations, moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount,
    eagleAttached' = eagleAttached, eagleRamMb' = eagleRamMb, eagleTailFusedWaves' = eagleTailFusedWaves, eagleMemoryCapViolations' = eagleMemoryCapViolations,
  }

  action step = any {
    {
      nondet forcedToks = oneOf(Set(2, 8, 22))
      stepLazyTerminalR1__mut(forcedToks)
    },
    {
      nondet userDelta = oneOf(Set(5, 16, 32))
      stepBeginNextTurn(userDelta)
    },
    stepCaptureCartridge,
    {
      nondet branchDelta = oneOf(Set(4, 12))
      stepRestoreCartridgeAndBranch(branchDelta)
    },
    {
      nondet expLenScaled = oneOf(Set(120, 260, 480, 620))
      nondet tauScaled = oneOf(Set(125, 180, 210))
      nondet obsScaled = oneOf(Set(0, 12, 65))
      nondet candB = oneOf(Set(1, 4, 8))
      nondet branchUnion = oneOf(Set(8, 14, 24))
      nondet reductionDrift = oneOf(Set(0, 1))
      stepEntropyGatedWave(expLenScaled, tauScaled, obsScaled, candB, MOE_SPINE_EXPERTS, branchUnion, reductionDrift)
    },
  }
}

module neg2_unbounded_eagle_ram {
  import entropy_gate_and_lazy_tape_base.*

  action stepEntropyGatedWave__mut(expLenScaled: int, tauScaled: int, obsScaled: int, candB: int, spineExperts: int, branchUnion: int, reductionDrift: int): bool = all {
    (candB >= 1),
    (candB <= 16),
    (expLenScaled >= SCALE),
    (expLenScaled <= (candB * SCALE)),
    (tauScaled >= SCALE),
    (obsScaled >= 0),
    (spineExperts == MOE_SPINE_EXPERTS),
    (branchUnion >= spineExperts),
    val basePos = (gpuPos + pendingR1Len)
    val relGainOk = (expLenScaled > (tauScaled + obsScaled))
    val obsOk = ((obsScaled == 0) or (((obsScaled * expLenScaled) * 100) <= ((MAX_OBS_FRAC_PCT * (expLenScaled - SCALE)) * SCALE)))
    val unionOk = (branchUnion <= MOE_BRANCH_UNION_CAP)
    val driftOk = (reductionDrift == 0)
    val admitSpec = and {
    (candB > 1),
    relGainOk,
    obsOk,
    unionOk,
    driftOk
  }
    val effB = (if (admitSpec) candB else 1)
    val effAcc = (if (admitSpec) (expLenScaled / SCALE) else 1)
    val waveMb = (if (admitSpec) ((B1_BYTES_MB * tauScaled) / SCALE) else B1_BYTES_MB)
    val obsMb = (if (admitSpec) ((B1_BYTES_MB * obsScaled) / SCALE) else 0)
    all {
      gpuPos' = (basePos + effAcc),
      cartridgeLiveLen' = (basePos + effAcc),
      logicalTapeLen' = (basePos + effAcc),
      pendingR1Len' = 0,
      lastTier' = (if (admitSpec) 2 else 3),
      lastChosenB' = effB,
      totalWaveBytesMb' = (totalWaveBytesMb + waveMb),
      totalObsBytesMb' = (totalObsBytesMb + obsMb),
      totalAccToks' = (totalAccToks + effAcc),
      highSurprisalProbesBlocked' = (if (((candB > 1) and not(admitSpec))) (highSurprisalProbesBlocked + 1) else highSurprisalProbesBlocked),
      moeDirtyCount' = (if (not(admitSpec)) (if (((moeDirtyCount + 1) >= MOE_LAZY_FLUSH_MIN_BURST)) 0 else (moeDirtyCount + 1)) else moeDirtyCount),
      moeLazyFlushCount' = (if ((not(admitSpec) and ((moeDirtyCount + 1) >= MOE_LAZY_FLUSH_MIN_BURST))) (moeLazyFlushCount + 1) else moeLazyFlushCount),
      eagleTailFusedWaves' = (if ((admitSpec and eagleAttached)) (eagleTailFusedWaves + 1) else eagleTailFusedWaves),
      eagleRamMb' = (MAX_EAGLE_RAM_MB + 64),
      savedCartridgePos' = savedCartridgePos, hasCartridge' = hasCartridge, tapeDesyncViolations' = tapeDesyncViolations, badColdProbeCount' = badColdProbeCount, observerViolationCount' = observerViolationCount, q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount, moeEagerShortFlushCount' = moeEagerShortFlushCount, moeRootExactViolations' = moeRootExactViolations, moeBranchUnionOverflowCount' = moeBranchUnionOverflowCount, eagleAttached' = eagleAttached, eagleMemoryCapViolations' = eagleMemoryCapViolations,
    },
  }

  action step = any {
    {
      nondet forcedToks = oneOf(Set(2, 8, 22))
      stepLazyTerminalR1(forcedToks)
    },
    {
      nondet userDelta = oneOf(Set(5, 16, 32))
      stepBeginNextTurn(userDelta)
    },
    stepCaptureCartridge,
    {
      nondet branchDelta = oneOf(Set(4, 12))
      stepRestoreCartridgeAndBranch(branchDelta)
    },
    {
      nondet expLenScaled = oneOf(Set(120, 260, 480, 620))
      nondet tauScaled = oneOf(Set(125, 180, 210))
      nondet obsScaled = oneOf(Set(0, 12, 65))
      nondet candB = oneOf(Set(1, 4, 8))
      nondet branchUnion = oneOf(Set(8, 14, 24))
      nondet reductionDrift = oneOf(Set(0, 1))
      stepEntropyGatedWave__mut(expLenScaled, tauScaled, obsScaled, candB, MOE_SPINE_EXPERTS, branchUnion, reductionDrift)
    },
  }
}

module neg3_admit_moe_union_overflow {
  import entropy_gate_and_lazy_tape_base.*

  action stepEntropyGatedWave__mut(expLenScaled: int, tauScaled: int, obsScaled: int, candB: int, spineExperts: int, branchUnion: int, reductionDrift: int): bool = all {
    (candB >= 1),
    (candB <= 16),
    (expLenScaled >= SCALE),
    (expLenScaled <= (candB * SCALE)),
    (tauScaled >= SCALE),
    (obsScaled >= 0),
    (spineExperts == MOE_SPINE_EXPERTS),
    (branchUnion >= spineExperts),
    val basePos = (gpuPos + pendingR1Len)
    val relGainOk = (expLenScaled > (tauScaled + obsScaled))
    val obsOk = ((obsScaled == 0) or (((obsScaled * expLenScaled) * 100) <= ((MAX_OBS_FRAC_PCT * (expLenScaled - SCALE)) * SCALE)))
    val unionOk = (branchUnion <= MOE_BRANCH_UNION_CAP)
    val driftOk = (reductionDrift == 0)
    val admitSpec = and {
    (candB > 1),
    relGainOk,
    obsOk,
    unionOk,
    driftOk
  }
    val effB = (if (admitSpec) candB else 1)
    val effAcc = (if (admitSpec) (expLenScaled / SCALE) else 1)
    val waveMb = (if (admitSpec) ((B1_BYTES_MB * tauScaled) / SCALE) else B1_BYTES_MB)
    val obsMb = (if (admitSpec) ((B1_BYTES_MB * obsScaled) / SCALE) else 0)
    all {
      gpuPos' = (basePos + effAcc),
      cartridgeLiveLen' = (basePos + effAcc),
      logicalTapeLen' = (basePos + effAcc),
      pendingR1Len' = 0,
      lastTier' = (if (admitSpec) 2 else 3),
      lastChosenB' = effB,
      totalWaveBytesMb' = (totalWaveBytesMb + waveMb),
      totalObsBytesMb' = (totalObsBytesMb + obsMb),
      totalAccToks' = (totalAccToks + effAcc),
      highSurprisalProbesBlocked' = (if (((candB > 1) and not(admitSpec))) (highSurprisalProbesBlocked + 1) else highSurprisalProbesBlocked),
      moeDirtyCount' = (if (not(admitSpec)) (if (((moeDirtyCount + 1) >= MOE_LAZY_FLUSH_MIN_BURST)) 0 else (moeDirtyCount + 1)) else moeDirtyCount),
      moeLazyFlushCount' = (if ((not(admitSpec) and ((moeDirtyCount + 1) >= MOE_LAZY_FLUSH_MIN_BURST))) (moeLazyFlushCount + 1) else moeLazyFlushCount),
      eagleTailFusedWaves' = (if ((admitSpec and eagleAttached)) (eagleTailFusedWaves + 1) else eagleTailFusedWaves),
      moeBranchUnionOverflowCount' = (if ((branchUnion > MOE_BRANCH_UNION_CAP)) (moeBranchUnionOverflowCount + 1) else moeBranchUnionOverflowCount),
      savedCartridgePos' = savedCartridgePos, hasCartridge' = hasCartridge, tapeDesyncViolations' = tapeDesyncViolations, badColdProbeCount' = badColdProbeCount, observerViolationCount' = observerViolationCount, q4GpuPacked' = q4GpuPacked,
      batchInvariantDriftCount' = batchInvariantDriftCount, moeEagerShortFlushCount' = moeEagerShortFlushCount, moeRootExactViolations' = moeRootExactViolations, eagleAttached' = eagleAttached, eagleRamMb' = eagleRamMb, eagleMemoryCapViolations' = eagleMemoryCapViolations,
    },
  }

  action step = any {
    {
      nondet forcedToks = oneOf(Set(2, 8, 22))
      stepLazyTerminalR1(forcedToks)
    },
    {
      nondet userDelta = oneOf(Set(5, 16, 32))
      stepBeginNextTurn(userDelta)
    },
    stepCaptureCartridge,
    {
      nondet branchDelta = oneOf(Set(4, 12))
      stepRestoreCartridgeAndBranch(branchDelta)
    },
    {
      nondet expLenScaled = oneOf(Set(120, 260, 480, 620))
      nondet tauScaled = oneOf(Set(125, 180, 210))
      nondet obsScaled = oneOf(Set(0, 12, 65))
      nondet candB = oneOf(Set(1, 4, 8))
      nondet branchUnion = oneOf(Set(8, 14, 24))
      nondet reductionDrift = oneOf(Set(0, 1))
      stepEntropyGatedWave__mut(expLenScaled, tauScaled, obsScaled, candB, MOE_SPINE_EXPERTS, branchUnion, reductionDrift)
    },
  }
}
