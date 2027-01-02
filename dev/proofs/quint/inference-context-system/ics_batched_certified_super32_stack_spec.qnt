// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsBatchedCertifiedSuper32StackSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_batched_certified_super32_stack_base {
  pure val KV_CAP = 8192
  pure val SINK_B = 2
  pure val LOCAL_B = 2

  var hasCertSuper32: bool
  var hasHoloTap: bool
  var pvmSuspended: bool
  var certTier: int
  var lastWaveCert: int
  var waveMode: int
  var batchWidth: int
  var pos0: int
  var cbPrefixLen: int
  var kvWriteEpoch: int
  var envEpoch: int
  var kvCompactionEpoch: int
  var envCompactionEpoch: int
  var indexedNKv: int
  var envFullRebuilds: int
  var lastAdmitted: bool
  var lastEffHistBlks: int
  var lastSkippedPerLane: int
  var privateConeLeaks: int
  var doubleCountViolations: int
  var stalePrefixUses: int
  var tapTargetMutations: int
  var rawTapDropped: int
  var tapCount: int

  action init = all {
    hasCertSuper32' = true,
    hasHoloTap' = true,
    pvmSuspended' = false,
    certTier' = 0,
    lastWaveCert' = 0,
    waveMode' = 2,
    batchWidth' = 8,
    pos0' = 2560,
    cbPrefixLen' = 2560,
    kvWriteEpoch' = 1,
    envEpoch' = 1,
    kvCompactionEpoch' = 0,
    envCompactionEpoch' = 0,
    indexedNKv' = 2560,
    envFullRebuilds' = 0,
    lastAdmitted' = false,
    lastEffHistBlks' = 80,
    lastSkippedPerLane' = 0,
    privateConeLeaks' = 0,
    doubleCountViolations' = 0,
    stalePrefixUses' = 0,
    tapTargetMutations' = 0,
    rawTapDropped' = 0,
    tapCount' = 0,
  }

  action actSwitchCert(nextCert: int): bool = all {
    certTier' = nextCert,
    hasCertSuper32' = hasCertSuper32, hasHoloTap' = hasHoloTap, pvmSuspended' = pvmSuspended, lastWaveCert' = lastWaveCert, waveMode' = waveMode, batchWidth' = batchWidth,
    pos0' = pos0, cbPrefixLen' = cbPrefixLen, kvWriteEpoch' = kvWriteEpoch, envEpoch' = envEpoch, kvCompactionEpoch' = kvCompactionEpoch, envCompactionEpoch' = envCompactionEpoch,
    indexedNKv' = indexedNKv, envFullRebuilds' = envFullRebuilds, lastAdmitted' = lastAdmitted, lastEffHistBlks' = lastEffHistBlks, lastSkippedPerLane' = lastSkippedPerLane, privateConeLeaks' = privateConeLeaks,
    doubleCountViolations' = doubleCountViolations, stalePrefixUses' = stalePrefixUses, tapTargetMutations' = tapTargetMutations, rawTapDropped' = rawTapDropped, tapCount' = tapCount,
  }

  action actPrefillPrompt(newP: int, newMode: int, newB: int): bool = all {
    pos0' = newP,
    cbPrefixLen' = newP,
    waveMode' = newMode,
    batchWidth' = newB,
    kvWriteEpoch' = (kvWriteEpoch + 1),
    lastEffHistBlks' = (newP / 32),
    hasCertSuper32' = hasCertSuper32, hasHoloTap' = hasHoloTap, pvmSuspended' = pvmSuspended, certTier' = certTier, lastWaveCert' = lastWaveCert, envEpoch' = envEpoch,
    kvCompactionEpoch' = kvCompactionEpoch, envCompactionEpoch' = envCompactionEpoch, indexedNKv' = indexedNKv, envFullRebuilds' = envFullRebuilds, lastAdmitted' = lastAdmitted, lastSkippedPerLane' = lastSkippedPerLane,
    privateConeLeaks' = privateConeLeaks, doubleCountViolations' = doubleCountViolations, stalePrefixUses' = stalePrefixUses, tapTargetMutations' = tapTargetMutations, rawTapDropped' = rawTapDropped, tapCount' = tapCount,
  }

  action actRunAutoBatchedWave(candSkip: int): bool = all {
    val pBlks = (pos0 / 32)
    val cbBlks = (cbPrefixLen / 32)
    val eh = (if ((waveMode == 2)) (if ((pBlks <= cbBlks)) pBlks else cbBlks) else pBlks)
    val he = (eh * 32)
    val usesEnv = (certTier != 0)
    val dirty = (usesEnv and or {
    (envEpoch != kvWriteEpoch),
    (envCompactionEpoch != kvCompactionEpoch),
    (indexedNKv < he),
    (indexedNKv > pos0)
  })
    val nextEnvEp = (if (dirty) kvWriteEpoch else envEpoch)
    val nextEnvCep = (if (dirty) kvCompactionEpoch else envCompactionEpoch)
    val nextIdx = (if (dirty) he else indexedNKv)
    val adm = and {
    hasCertSuper32,
    (batchWidth >= 1),
    (batchWidth <= 16),
    ((pos0 + batchWidth) <= KV_CAP),
    (eh > (SINK_B + (LOCAL_B + 2)))
  }
    val midCap = (if ((eh > (SINK_B + LOCAL_B))) (eh - (SINK_B + LOCAL_B)) else 0)
    val effSkip = (if ((adm and usesEnv)) (if ((candSkip <= midCap)) candSkip else midCap) else 0)
    val tapAdd = (if ((hasHoloTap and (batchWidth >= 1))) 1 else 0)
    all {
      envEpoch' = nextEnvEp,
      envCompactionEpoch' = nextEnvCep,
      indexedNKv' = nextIdx,
      envFullRebuilds' = (if (dirty) (envFullRebuilds + 1) else envFullRebuilds),
      lastAdmitted' = adm,
      lastWaveCert' = certTier,
      lastEffHistBlks' = eh,
      lastSkippedPerLane' = effSkip,
      tapCount' = (tapCount + tapAdd),
      hasCertSuper32' = hasCertSuper32, hasHoloTap' = hasHoloTap, pvmSuspended' = pvmSuspended, certTier' = certTier, waveMode' = waveMode, batchWidth' = batchWidth,
      pos0' = pos0, cbPrefixLen' = cbPrefixLen, kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, privateConeLeaks' = privateConeLeaks, doubleCountViolations' = doubleCountViolations,
      stalePrefixUses' = stalePrefixUses, tapTargetMutations' = tapTargetMutations, rawTapDropped' = rawTapDropped,
    },
  }

  action actTogglePvmSuspend: bool = all {
    pvmSuspended' = not(pvmSuspended),
    hasCertSuper32' = hasCertSuper32, hasHoloTap' = hasHoloTap, certTier' = certTier, lastWaveCert' = lastWaveCert, waveMode' = waveMode, batchWidth' = batchWidth,
    pos0' = pos0, cbPrefixLen' = cbPrefixLen, kvWriteEpoch' = kvWriteEpoch, envEpoch' = envEpoch, kvCompactionEpoch' = kvCompactionEpoch, envCompactionEpoch' = envCompactionEpoch,
    indexedNKv' = indexedNKv, envFullRebuilds' = envFullRebuilds, lastAdmitted' = lastAdmitted, lastEffHistBlks' = lastEffHistBlks, lastSkippedPerLane' = lastSkippedPerLane, privateConeLeaks' = privateConeLeaks,
    doubleCountViolations' = doubleCountViolations, stalePrefixUses' = stalePrefixUses, tapTargetMutations' = tapTargetMutations, rawTapDropped' = rawTapDropped, tapCount' = tapCount,
  }

  action actToggleCertLayer: bool = all {
    hasCertSuper32' = not(hasCertSuper32),
    hasHoloTap' = hasHoloTap, pvmSuspended' = pvmSuspended, certTier' = certTier, lastWaveCert' = lastWaveCert, waveMode' = waveMode, batchWidth' = batchWidth,
    pos0' = pos0, cbPrefixLen' = cbPrefixLen, kvWriteEpoch' = kvWriteEpoch, envEpoch' = envEpoch, kvCompactionEpoch' = kvCompactionEpoch, envCompactionEpoch' = envCompactionEpoch,
    indexedNKv' = indexedNKv, envFullRebuilds' = envFullRebuilds, lastAdmitted' = lastAdmitted, lastEffHistBlks' = lastEffHistBlks, lastSkippedPerLane' = lastSkippedPerLane, privateConeLeaks' = privateConeLeaks,
    doubleCountViolations' = doubleCountViolations, stalePrefixUses' = stalePrefixUses, tapTargetMutations' = tapTargetMutations, rawTapDropped' = rawTapDropped, tapCount' = tapCount,
  }

  action actToggleHoloTap: bool = all {
    hasHoloTap' = not(hasHoloTap),
    hasCertSuper32' = hasCertSuper32, pvmSuspended' = pvmSuspended, certTier' = certTier, lastWaveCert' = lastWaveCert, waveMode' = waveMode, batchWidth' = batchWidth,
    pos0' = pos0, cbPrefixLen' = cbPrefixLen, kvWriteEpoch' = kvWriteEpoch, envEpoch' = envEpoch, kvCompactionEpoch' = kvCompactionEpoch, envCompactionEpoch' = envCompactionEpoch,
    indexedNKv' = indexedNKv, envFullRebuilds' = envFullRebuilds, lastAdmitted' = lastAdmitted, lastEffHistBlks' = lastEffHistBlks, lastSkippedPerLane' = lastSkippedPerLane, privateConeLeaks' = privateConeLeaks,
    doubleCountViolations' = doubleCountViolations, stalePrefixUses' = stalePrefixUses, tapTargetMutations' = tapTargetMutations, rawTapDropped' = rawTapDropped, tapCount' = tapCount,
  }

  action baseStep = any {
    {
      nondet nextCert = oneOf(Set(0, 1, 2))
      actSwitchCert(nextCert)
    },
    {
      nondet newP = oneOf(Set(512, 1024, 2560, 4096))
      nondet newMode = oneOf(Set(0, 1, 2))
      nondet newB = oneOf(Set(1, 4, 8, 16))
      actPrefillPrompt(newP, newMode, newB)
    },
    {
      nondet candSkip = oneOf(Set(0, 8, 16, 32, 48))
      actRunAutoBatchedWave(candSkip)
    },
    actTogglePvmSuspend,
    actToggleCertLayer,
    actToggleHoloTap,
  }

  val invZeroSafetyViolations = and {
    (privateConeLeaks == 0),
    (doubleCountViolations == 0),
    (stalePrefixUses == 0),
    (tapTargetMutations == 0)
  }
  val invZeroUlpExactNeverSkips = ((lastWaveCert == 0) implies (lastSkippedPerLane == 0))
  val invMconeTailDisjointFromPrefix = ((waveMode == 2) implies ((lastEffHistBlks * 32) <= cbPrefixLen))
  val invLinearAndTreeTailDisjoint = ((waveMode != 2) implies ((lastEffHistBlks * 32) <= pos0))
  val invHoloTapPreservedAcrossPvmSuspend = (rawTapDropped == 0)

  val invAll = all {
    invZeroSafetyViolations,
    invZeroUlpExactNeverSkips,
    invMconeTailDisjointFromPrefix,
    invLinearAndTreeTailDisjoint,
    invHoloTapPreservedAcrossPvmSuspend,
  }
}

module ics_batched_certified_super32_stack_spec {
  import ics_batched_certified_super32_stack_base.*
  export ics_batched_certified_super32_stack_base.*

  action step = baseStep

  run blueMconeOneShotEnvelopeAndTapTest =
    init
      .then(actSwitchCert(2))
      .then(actPrefillPrompt(2560, 2, 8))
      .then(actRunAutoBatchedWave(32))
      .then(actRunAutoBatchedWave(32))
      .then(actRunAutoBatchedWave(32))
      .expect(and {
    lastAdmitted,
    (envFullRebuilds == 1),
    (lastSkippedPerLane == 32),
    (tapCount == 3),
    invAll
  })

  run redNegEqualLengthPromptOverwriteGuardTest =
    init
      .then(actSwitchCert(1))
      .then(actPrefillPrompt(2560, 2, 8))
      .then(actRunAutoBatchedWave(16))
      .then(actPrefillPrompt(2560, 2, 8))
      .expect(and {
    (envEpoch != kvWriteEpoch),
    (stalePrefixUses == 0),
    invAll
  })
      .then(actRunAutoBatchedWave(16))
      .expect(and {
    (envEpoch == kvWriteEpoch),
    (envFullRebuilds == 2),
    invAll
  })

  run redNegZeroUlpContinuityAndPvmSuspendTest =
    init
      .then(actPrefillPrompt(4096, 2, 16))
      .then(actTogglePvmSuspend)
      .then(actRunAutoBatchedWave(48))
      .expect(and {
    lastAdmitted,
    (envFullRebuilds == 0),
    (lastSkippedPerLane == 0),
    hasCertSuper32,
    hasHoloTap,
    invAll
  })
}

module neg1_unclamped_mcone_private_leak {
  import ics_batched_certified_super32_stack_base.*

  action buggyUnclampedMconeHist: bool = all {
    (waveMode == 2),
    lastEffHistBlks' = ((cbPrefixLen / 32) + 1),
    privateConeLeaks' = (privateConeLeaks + 1),
    hasCertSuper32' = hasCertSuper32, hasHoloTap' = hasHoloTap, pvmSuspended' = pvmSuspended, certTier' = certTier, lastWaveCert' = lastWaveCert, waveMode' = waveMode,
    batchWidth' = batchWidth, pos0' = pos0, cbPrefixLen' = cbPrefixLen, kvWriteEpoch' = kvWriteEpoch, envEpoch' = envEpoch, kvCompactionEpoch' = kvCompactionEpoch,
    envCompactionEpoch' = envCompactionEpoch, indexedNKv' = indexedNKv, envFullRebuilds' = envFullRebuilds, lastAdmitted' = lastAdmitted, lastSkippedPerLane' = lastSkippedPerLane, doubleCountViolations' = doubleCountViolations,
    stalePrefixUses' = stalePrefixUses, tapTargetMutations' = tapTargetMutations, rawTapDropped' = rawTapDropped, tapCount' = tapCount,
  }

  action step = any {
    baseStep,
    buggyUnclampedMconeHist,
  }
}

module neg2_equal_length_stale_prefix_reuse {
  import ics_batched_certified_super32_stack_base.*

  action buggySkipEpochCheck: bool = all {
    (envEpoch != kvWriteEpoch),
    (certTier != 0),
    stalePrefixUses' = (stalePrefixUses + 1),
    hasCertSuper32' = hasCertSuper32, hasHoloTap' = hasHoloTap, pvmSuspended' = pvmSuspended, certTier' = certTier, lastWaveCert' = lastWaveCert, waveMode' = waveMode,
    batchWidth' = batchWidth, pos0' = pos0, cbPrefixLen' = cbPrefixLen, kvWriteEpoch' = kvWriteEpoch, envEpoch' = envEpoch, kvCompactionEpoch' = kvCompactionEpoch,
    envCompactionEpoch' = envCompactionEpoch, indexedNKv' = indexedNKv, envFullRebuilds' = envFullRebuilds, lastAdmitted' = lastAdmitted, lastEffHistBlks' = lastEffHistBlks, lastSkippedPerLane' = lastSkippedPerLane,
    privateConeLeaks' = privateConeLeaks, doubleCountViolations' = doubleCountViolations, tapTargetMutations' = tapTargetMutations, rawTapDropped' = rawTapDropped, tapCount' = tapCount,
  }

  action step = any {
    baseStep,
    buggySkipEpochCheck,
  }
}

module neg3_zero_ulp_skips_blocks {
  import ics_batched_certified_super32_stack_base.*

  action buggyZeroUlpSkip: bool = all {
    (certTier == 0),
    lastWaveCert' = 0,
    lastSkippedPerLane' = 4,
    hasCertSuper32' = hasCertSuper32, hasHoloTap' = hasHoloTap, pvmSuspended' = pvmSuspended, certTier' = certTier, waveMode' = waveMode, batchWidth' = batchWidth,
    pos0' = pos0, cbPrefixLen' = cbPrefixLen, kvWriteEpoch' = kvWriteEpoch, envEpoch' = envEpoch, kvCompactionEpoch' = kvCompactionEpoch, envCompactionEpoch' = envCompactionEpoch,
    indexedNKv' = indexedNKv, envFullRebuilds' = envFullRebuilds, lastAdmitted' = lastAdmitted, lastEffHistBlks' = lastEffHistBlks, privateConeLeaks' = privateConeLeaks, doubleCountViolations' = doubleCountViolations,
    stalePrefixUses' = stalePrefixUses, tapTargetMutations' = tapTargetMutations, rawTapDropped' = rawTapDropped, tapCount' = tapCount,
  }

  action step = any {
    baseStep,
    buggyZeroUlpSkip,
  }
}

module neg4_raw_tap_dropped_by_sync {
  import ics_batched_certified_super32_stack_base.*

  action buggySyncWipesRawTap: bool = all {
    hasHoloTap,
    hasHoloTap' = false,
    rawTapDropped' = (rawTapDropped + 1),
    hasCertSuper32' = hasCertSuper32, pvmSuspended' = pvmSuspended, certTier' = certTier, lastWaveCert' = lastWaveCert, waveMode' = waveMode, batchWidth' = batchWidth,
    pos0' = pos0, cbPrefixLen' = cbPrefixLen, kvWriteEpoch' = kvWriteEpoch, envEpoch' = envEpoch, kvCompactionEpoch' = kvCompactionEpoch, envCompactionEpoch' = envCompactionEpoch,
    indexedNKv' = indexedNKv, envFullRebuilds' = envFullRebuilds, lastAdmitted' = lastAdmitted, lastEffHistBlks' = lastEffHistBlks, lastSkippedPerLane' = lastSkippedPerLane, privateConeLeaks' = privateConeLeaks,
    doubleCountViolations' = doubleCountViolations, stalePrefixUses' = stalePrefixUses, tapTargetMutations' = tapTargetMutations, tapCount' = tapCount,
  }

  action step = any {
    baseStep,
    buggySyncWipesRawTap,
  }
}
