// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaWholeModelSpecSpec.lean`.
// POO-unified Whole-Model 35B-A3B Ceiling Saturation + M>=4/8 Weight-Shared
// 0-ULP Speculative Verification + Dynamic-CC TC OOPP Prefill + 6 delta mutants.

module beyond_transformer_cuda_whole_model_spec_positive {
  var waveWidthM: int
  var physicalDramGbs: int
  var equivWaveBwGbs: int
  var specRealTokPerSec: int
  var zeroUlpParity: bool
  var rollbackExact: bool
  var tcPrefillSpeedupPermille: int
  var dredPoisonLeak: int
  var completedSpecWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var diskSeeksPerToken: int
  var usedVramMib: int
  var freeVramMib: int
  var baselineTokPerSec: int
  var saturatedTokPerSec: int
  var completedCeilingSteps: int

  action init = all {
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 566,
    specRealTokPerSec' = 155,
    zeroUlpParity' = true,
    rollbackExact' = true,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 0,
    completedSpecWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 0,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 70,
    completedCeilingSteps' = 0,
  }

  action stepSpecWaveAndTcOoppPrefill(injectReject: bool): bool = all {
    (completedSpecWaves < 128),
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 566,
    specRealTokPerSec' = 155,
    zeroUlpParity' = true,
    rollbackExact' = true,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 0,
    completedSpecWaves' = (completedSpecWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, diskSeeksPerToken' = diskSeeksPerToken, usedVramMib' = usedVramMib, freeVramMib' = freeVramMib, baselineTokPerSec' = baselineTokPerSec,
    saturatedTokPerSec' = saturatedTokPerSec, completedCeilingSteps' = completedCeilingSteps,
  }

  action stepZeroSeekCeilingDecode(useCuGraph: bool): bool = all {
    (completedCeilingSteps < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 0,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 70,
    completedCeilingSteps' = (completedCeilingSteps + 1),
    waveWidthM' = waveWidthM, physicalDramGbs' = physicalDramGbs, equivWaveBwGbs' = equivWaveBwGbs, specRealTokPerSec' = specRealTokPerSec, zeroUlpParity' = zeroUlpParity, rollbackExact' = rollbackExact,
    tcPrefillSpeedupPermille' = tcPrefillSpeedupPermille, dredPoisonLeak' = dredPoisonLeak, completedSpecWaves' = completedSpecWaves,
  }

  action step = any {
    {
      nondet injectReject = oneOf(Set(false, true))
      stepSpecWaveAndTcOoppPrefill(injectReject)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroSeekCeilingDecode(useCuGraph)
    },
  }

  val invWholeModelSpecBreakthroughSafety = and {
    (waveWidthM >= 4),
    (equivWaveBwGbs > physicalDramGbs),
    (specRealTokPerSec > saturatedTokPerSec),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (tcPrefillSpeedupPermille > 4000),
    (dredPoisonLeak == 0),
    (completedSpecWaves >= 0)
  }
  val invWholeModelCeilingSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (diskSeeksPerToken == 0),
    (usedVramMib < freeVramMib),
    (saturatedTokPerSec > baselineTokPerSec),
    (completedCeilingSteps >= 0)
  }

  val invAll = all {
    invWholeModelSpecBreakthroughSafety,
    invWholeModelCeilingSafety,
  }

  run positiveBeyondTransformerCudaWholeModelSpecLifecycleTest =
    init
      .then(stepZeroSeekCeilingDecode(false))
      .then(stepZeroSeekCeilingDecode(true))
      .then(stepSpecWaveAndTcOoppPrefill(false))
      .then(stepSpecWaveAndTcOoppPrefill(true))
      .expect(and {
    invAll,
    (completedCeilingSteps == 2),
    (completedSpecWaves == 2),
    (diskSeeksPerToken == 0),
    (equivWaveBwGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (dredPoisonLeak == 0)
  })
}

module neg_disk_seek_per_token_embed {
  var waveWidthM: int
  var physicalDramGbs: int
  var equivWaveBwGbs: int
  var specRealTokPerSec: int
  var zeroUlpParity: bool
  var rollbackExact: bool
  var tcPrefillSpeedupPermille: int
  var dredPoisonLeak: int
  var completedSpecWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var diskSeeksPerToken: int
  var usedVramMib: int
  var freeVramMib: int
  var baselineTokPerSec: int
  var saturatedTokPerSec: int
  var completedCeilingSteps: int

  action init = all {
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 566,
    specRealTokPerSec' = 155,
    zeroUlpParity' = true,
    rollbackExact' = true,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 0,
    completedSpecWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 0,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 70,
    completedCeilingSteps' = 0,
  }

  action stepSpecWaveAndTcOoppPrefill(injectReject: bool): bool = all {
    (completedSpecWaves < 128),
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 566,
    specRealTokPerSec' = 155,
    zeroUlpParity' = true,
    rollbackExact' = true,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 0,
    completedSpecWaves' = (completedSpecWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, diskSeeksPerToken' = diskSeeksPerToken, usedVramMib' = usedVramMib, freeVramMib' = freeVramMib, baselineTokPerSec' = baselineTokPerSec,
    saturatedTokPerSec' = saturatedTokPerSec, completedCeilingSteps' = completedCeilingSteps,
  }

  action stepZeroSeekCeilingDecode(useCuGraph: bool): bool = all {
    (completedCeilingSteps < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 1,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 70,
    completedCeilingSteps' = (completedCeilingSteps + 1),
    waveWidthM' = waveWidthM, physicalDramGbs' = physicalDramGbs, equivWaveBwGbs' = equivWaveBwGbs, specRealTokPerSec' = specRealTokPerSec, zeroUlpParity' = zeroUlpParity, rollbackExact' = rollbackExact,
    tcPrefillSpeedupPermille' = tcPrefillSpeedupPermille, dredPoisonLeak' = dredPoisonLeak, completedSpecWaves' = completedSpecWaves,
  }

  action step = any {
    {
      nondet injectReject = oneOf(Set(false, true))
      stepSpecWaveAndTcOoppPrefill(injectReject)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroSeekCeilingDecode(useCuGraph)
    },
  }

  val invWholeModelSpecBreakthroughSafety = and {
    (waveWidthM >= 4),
    (equivWaveBwGbs > physicalDramGbs),
    (specRealTokPerSec > saturatedTokPerSec),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (tcPrefillSpeedupPermille > 4000),
    (dredPoisonLeak == 0),
    (completedSpecWaves >= 0)
  }
  val invWholeModelCeilingSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (diskSeeksPerToken == 0),
    (usedVramMib < freeVramMib),
    (saturatedTokPerSec > baselineTokPerSec),
    (completedCeilingSteps >= 0)
  }

  val invAll = all {
    invWholeModelSpecBreakthroughSafety,
    invWholeModelCeilingSafety,
  }

  run positiveBeyondTransformerCudaWholeModelSpecLifecycleTest =
    init
      .then(stepZeroSeekCeilingDecode(false))
      .then(stepZeroSeekCeilingDecode(true))
      .then(stepSpecWaveAndTcOoppPrefill(false))
      .then(stepSpecWaveAndTcOoppPrefill(true))
      .expect(and {
    invAll,
    (completedCeilingSteps == 2),
    (completedSpecWaves == 2),
    (diskSeeksPerToken == 0),
    (equivWaveBwGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (dredPoisonLeak == 0)
  })
}

module neg_saturated_tok_s_regresses_below_baseline {
  var waveWidthM: int
  var physicalDramGbs: int
  var equivWaveBwGbs: int
  var specRealTokPerSec: int
  var zeroUlpParity: bool
  var rollbackExact: bool
  var tcPrefillSpeedupPermille: int
  var dredPoisonLeak: int
  var completedSpecWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var diskSeeksPerToken: int
  var usedVramMib: int
  var freeVramMib: int
  var baselineTokPerSec: int
  var saturatedTokPerSec: int
  var completedCeilingSteps: int

  action init = all {
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 566,
    specRealTokPerSec' = 155,
    zeroUlpParity' = true,
    rollbackExact' = true,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 0,
    completedSpecWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 0,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 70,
    completedCeilingSteps' = 0,
  }

  action stepSpecWaveAndTcOoppPrefill(injectReject: bool): bool = all {
    (completedSpecWaves < 128),
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 566,
    specRealTokPerSec' = 155,
    zeroUlpParity' = true,
    rollbackExact' = true,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 0,
    completedSpecWaves' = (completedSpecWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, diskSeeksPerToken' = diskSeeksPerToken, usedVramMib' = usedVramMib, freeVramMib' = freeVramMib, baselineTokPerSec' = baselineTokPerSec,
    saturatedTokPerSec' = saturatedTokPerSec, completedCeilingSteps' = completedCeilingSteps,
  }

  action stepZeroSeekCeilingDecode(useCuGraph: bool): bool = all {
    (completedCeilingSteps < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 0,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 54,
    completedCeilingSteps' = (completedCeilingSteps + 1),
    waveWidthM' = waveWidthM, physicalDramGbs' = physicalDramGbs, equivWaveBwGbs' = equivWaveBwGbs, specRealTokPerSec' = specRealTokPerSec, zeroUlpParity' = zeroUlpParity, rollbackExact' = rollbackExact,
    tcPrefillSpeedupPermille' = tcPrefillSpeedupPermille, dredPoisonLeak' = dredPoisonLeak, completedSpecWaves' = completedSpecWaves,
  }

  action step = any {
    {
      nondet injectReject = oneOf(Set(false, true))
      stepSpecWaveAndTcOoppPrefill(injectReject)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroSeekCeilingDecode(useCuGraph)
    },
  }

  val invWholeModelSpecBreakthroughSafety = and {
    (waveWidthM >= 4),
    (equivWaveBwGbs > physicalDramGbs),
    (specRealTokPerSec > saturatedTokPerSec),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (tcPrefillSpeedupPermille > 4000),
    (dredPoisonLeak == 0),
    (completedSpecWaves >= 0)
  }
  val invWholeModelCeilingSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (diskSeeksPerToken == 0),
    (usedVramMib < freeVramMib),
    (saturatedTokPerSec > baselineTokPerSec),
    (completedCeilingSteps >= 0)
  }

  val invAll = all {
    invWholeModelSpecBreakthroughSafety,
    invWholeModelCeilingSafety,
  }

  run positiveBeyondTransformerCudaWholeModelSpecLifecycleTest =
    init
      .then(stepZeroSeekCeilingDecode(false))
      .then(stepZeroSeekCeilingDecode(true))
      .then(stepSpecWaveAndTcOoppPrefill(false))
      .then(stepSpecWaveAndTcOoppPrefill(true))
      .expect(and {
    invAll,
    (completedCeilingSteps == 2),
    (completedSpecWaves == 2),
    (diskSeeksPerToken == 0),
    (equivWaveBwGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (dredPoisonLeak == 0)
  })
}

module neg_spec_wave_trapped_under_physical_dram_wall {
  var waveWidthM: int
  var physicalDramGbs: int
  var equivWaveBwGbs: int
  var specRealTokPerSec: int
  var zeroUlpParity: bool
  var rollbackExact: bool
  var tcPrefillSpeedupPermille: int
  var dredPoisonLeak: int
  var completedSpecWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var diskSeeksPerToken: int
  var usedVramMib: int
  var freeVramMib: int
  var baselineTokPerSec: int
  var saturatedTokPerSec: int
  var completedCeilingSteps: int

  action init = all {
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 566,
    specRealTokPerSec' = 155,
    zeroUlpParity' = true,
    rollbackExact' = true,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 0,
    completedSpecWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 0,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 70,
    completedCeilingSteps' = 0,
  }

  action stepSpecWaveAndTcOoppPrefill(injectReject: bool): bool = all {
    (completedSpecWaves < 128),
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 240,
    specRealTokPerSec' = 155,
    zeroUlpParity' = true,
    rollbackExact' = true,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 0,
    completedSpecWaves' = (completedSpecWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, diskSeeksPerToken' = diskSeeksPerToken, usedVramMib' = usedVramMib, freeVramMib' = freeVramMib, baselineTokPerSec' = baselineTokPerSec,
    saturatedTokPerSec' = saturatedTokPerSec, completedCeilingSteps' = completedCeilingSteps,
  }

  action stepZeroSeekCeilingDecode(useCuGraph: bool): bool = all {
    (completedCeilingSteps < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 0,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 70,
    completedCeilingSteps' = (completedCeilingSteps + 1),
    waveWidthM' = waveWidthM, physicalDramGbs' = physicalDramGbs, equivWaveBwGbs' = equivWaveBwGbs, specRealTokPerSec' = specRealTokPerSec, zeroUlpParity' = zeroUlpParity, rollbackExact' = rollbackExact,
    tcPrefillSpeedupPermille' = tcPrefillSpeedupPermille, dredPoisonLeak' = dredPoisonLeak, completedSpecWaves' = completedSpecWaves,
  }

  action step = any {
    {
      nondet injectReject = oneOf(Set(false, true))
      stepSpecWaveAndTcOoppPrefill(injectReject)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroSeekCeilingDecode(useCuGraph)
    },
  }

  val invWholeModelSpecBreakthroughSafety = and {
    (waveWidthM >= 4),
    (equivWaveBwGbs > physicalDramGbs),
    (specRealTokPerSec > saturatedTokPerSec),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (tcPrefillSpeedupPermille > 4000),
    (dredPoisonLeak == 0),
    (completedSpecWaves >= 0)
  }
  val invWholeModelCeilingSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (diskSeeksPerToken == 0),
    (usedVramMib < freeVramMib),
    (saturatedTokPerSec > baselineTokPerSec),
    (completedCeilingSteps >= 0)
  }

  val invAll = all {
    invWholeModelSpecBreakthroughSafety,
    invWholeModelCeilingSafety,
  }

  run positiveBeyondTransformerCudaWholeModelSpecLifecycleTest =
    init
      .then(stepZeroSeekCeilingDecode(false))
      .then(stepZeroSeekCeilingDecode(true))
      .then(stepSpecWaveAndTcOoppPrefill(false))
      .then(stepSpecWaveAndTcOoppPrefill(true))
      .expect(and {
    invAll,
    (completedCeilingSteps == 2),
    (completedSpecWaves == 2),
    (diskSeeksPerToken == 0),
    (equivWaveBwGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (dredPoisonLeak == 0)
  })
}

module neg_corrupt_gdn_state_rollback_on_reject {
  var waveWidthM: int
  var physicalDramGbs: int
  var equivWaveBwGbs: int
  var specRealTokPerSec: int
  var zeroUlpParity: bool
  var rollbackExact: bool
  var tcPrefillSpeedupPermille: int
  var dredPoisonLeak: int
  var completedSpecWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var diskSeeksPerToken: int
  var usedVramMib: int
  var freeVramMib: int
  var baselineTokPerSec: int
  var saturatedTokPerSec: int
  var completedCeilingSteps: int

  action init = all {
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 566,
    specRealTokPerSec' = 155,
    zeroUlpParity' = true,
    rollbackExact' = true,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 0,
    completedSpecWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 0,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 70,
    completedCeilingSteps' = 0,
  }

  action stepSpecWaveAndTcOoppPrefill(injectReject: bool): bool = all {
    (completedSpecWaves < 128),
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 566,
    specRealTokPerSec' = 155,
    zeroUlpParity' = true,
    rollbackExact' = false,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 0,
    completedSpecWaves' = (completedSpecWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, diskSeeksPerToken' = diskSeeksPerToken, usedVramMib' = usedVramMib, freeVramMib' = freeVramMib, baselineTokPerSec' = baselineTokPerSec,
    saturatedTokPerSec' = saturatedTokPerSec, completedCeilingSteps' = completedCeilingSteps,
  }

  action stepZeroSeekCeilingDecode(useCuGraph: bool): bool = all {
    (completedCeilingSteps < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 0,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 70,
    completedCeilingSteps' = (completedCeilingSteps + 1),
    waveWidthM' = waveWidthM, physicalDramGbs' = physicalDramGbs, equivWaveBwGbs' = equivWaveBwGbs, specRealTokPerSec' = specRealTokPerSec, zeroUlpParity' = zeroUlpParity, rollbackExact' = rollbackExact,
    tcPrefillSpeedupPermille' = tcPrefillSpeedupPermille, dredPoisonLeak' = dredPoisonLeak, completedSpecWaves' = completedSpecWaves,
  }

  action step = any {
    {
      nondet injectReject = oneOf(Set(false, true))
      stepSpecWaveAndTcOoppPrefill(injectReject)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroSeekCeilingDecode(useCuGraph)
    },
  }

  val invWholeModelSpecBreakthroughSafety = and {
    (waveWidthM >= 4),
    (equivWaveBwGbs > physicalDramGbs),
    (specRealTokPerSec > saturatedTokPerSec),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (tcPrefillSpeedupPermille > 4000),
    (dredPoisonLeak == 0),
    (completedSpecWaves >= 0)
  }
  val invWholeModelCeilingSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (diskSeeksPerToken == 0),
    (usedVramMib < freeVramMib),
    (saturatedTokPerSec > baselineTokPerSec),
    (completedCeilingSteps >= 0)
  }

  val invAll = all {
    invWholeModelSpecBreakthroughSafety,
    invWholeModelCeilingSafety,
  }

  run positiveBeyondTransformerCudaWholeModelSpecLifecycleTest =
    init
      .then(stepZeroSeekCeilingDecode(false))
      .then(stepZeroSeekCeilingDecode(true))
      .then(stepSpecWaveAndTcOoppPrefill(false))
      .then(stepSpecWaveAndTcOoppPrefill(true))
      .expect(and {
    invAll,
    (completedCeilingSteps == 2),
    (completedSpecWaves == 2),
    (diskSeeksPerToken == 0),
    (equivWaveBwGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (dredPoisonLeak == 0)
  })
}

module neg_spec_wave_breaks_zero_ulp_parity {
  var waveWidthM: int
  var physicalDramGbs: int
  var equivWaveBwGbs: int
  var specRealTokPerSec: int
  var zeroUlpParity: bool
  var rollbackExact: bool
  var tcPrefillSpeedupPermille: int
  var dredPoisonLeak: int
  var completedSpecWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var diskSeeksPerToken: int
  var usedVramMib: int
  var freeVramMib: int
  var baselineTokPerSec: int
  var saturatedTokPerSec: int
  var completedCeilingSteps: int

  action init = all {
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 566,
    specRealTokPerSec' = 155,
    zeroUlpParity' = true,
    rollbackExact' = true,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 0,
    completedSpecWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 0,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 70,
    completedCeilingSteps' = 0,
  }

  action stepSpecWaveAndTcOoppPrefill(injectReject: bool): bool = all {
    (completedSpecWaves < 128),
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 566,
    specRealTokPerSec' = 155,
    zeroUlpParity' = false,
    rollbackExact' = true,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 0,
    completedSpecWaves' = (completedSpecWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, diskSeeksPerToken' = diskSeeksPerToken, usedVramMib' = usedVramMib, freeVramMib' = freeVramMib, baselineTokPerSec' = baselineTokPerSec,
    saturatedTokPerSec' = saturatedTokPerSec, completedCeilingSteps' = completedCeilingSteps,
  }

  action stepZeroSeekCeilingDecode(useCuGraph: bool): bool = all {
    (completedCeilingSteps < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 0,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 70,
    completedCeilingSteps' = (completedCeilingSteps + 1),
    waveWidthM' = waveWidthM, physicalDramGbs' = physicalDramGbs, equivWaveBwGbs' = equivWaveBwGbs, specRealTokPerSec' = specRealTokPerSec, zeroUlpParity' = zeroUlpParity, rollbackExact' = rollbackExact,
    tcPrefillSpeedupPermille' = tcPrefillSpeedupPermille, dredPoisonLeak' = dredPoisonLeak, completedSpecWaves' = completedSpecWaves,
  }

  action step = any {
    {
      nondet injectReject = oneOf(Set(false, true))
      stepSpecWaveAndTcOoppPrefill(injectReject)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroSeekCeilingDecode(useCuGraph)
    },
  }

  val invWholeModelSpecBreakthroughSafety = and {
    (waveWidthM >= 4),
    (equivWaveBwGbs > physicalDramGbs),
    (specRealTokPerSec > saturatedTokPerSec),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (tcPrefillSpeedupPermille > 4000),
    (dredPoisonLeak == 0),
    (completedSpecWaves >= 0)
  }
  val invWholeModelCeilingSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (diskSeeksPerToken == 0),
    (usedVramMib < freeVramMib),
    (saturatedTokPerSec > baselineTokPerSec),
    (completedCeilingSteps >= 0)
  }

  val invAll = all {
    invWholeModelSpecBreakthroughSafety,
    invWholeModelCeilingSafety,
  }

  run positiveBeyondTransformerCudaWholeModelSpecLifecycleTest =
    init
      .then(stepZeroSeekCeilingDecode(false))
      .then(stepZeroSeekCeilingDecode(true))
      .then(stepSpecWaveAndTcOoppPrefill(false))
      .then(stepSpecWaveAndTcOoppPrefill(true))
      .expect(and {
    invAll,
    (completedCeilingSteps == 2),
    (completedSpecWaves == 2),
    (diskSeeksPerToken == 0),
    (equivWaveBwGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (dredPoisonLeak == 0)
  })
}

module neg_chunked_prefill_dred_poison_leak {
  var waveWidthM: int
  var physicalDramGbs: int
  var equivWaveBwGbs: int
  var specRealTokPerSec: int
  var zeroUlpParity: bool
  var rollbackExact: bool
  var tcPrefillSpeedupPermille: int
  var dredPoisonLeak: int
  var completedSpecWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var diskSeeksPerToken: int
  var usedVramMib: int
  var freeVramMib: int
  var baselineTokPerSec: int
  var saturatedTokPerSec: int
  var completedCeilingSteps: int

  action init = all {
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 566,
    specRealTokPerSec' = 155,
    zeroUlpParity' = true,
    rollbackExact' = true,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 0,
    completedSpecWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 0,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 70,
    completedCeilingSteps' = 0,
  }

  action stepSpecWaveAndTcOoppPrefill(injectReject: bool): bool = all {
    (completedSpecWaves < 128),
    waveWidthM' = 8,
    physicalDramGbs' = 300,
    equivWaveBwGbs' = 566,
    specRealTokPerSec' = 155,
    zeroUlpParity' = true,
    rollbackExact' = true,
    tcPrefillSpeedupPermille' = 5054,
    dredPoisonLeak' = 6,
    completedSpecWaves' = (completedSpecWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, diskSeeksPerToken' = diskSeeksPerToken, usedVramMib' = usedVramMib, freeVramMib' = freeVramMib, baselineTokPerSec' = baselineTokPerSec,
    saturatedTokPerSec' = saturatedTokPerSec, completedCeilingSteps' = completedCeilingSteps,
  }

  action stepZeroSeekCeilingDecode(useCuGraph: bool): bool = all {
    (completedCeilingSteps < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    diskSeeksPerToken' = 0,
    usedVramMib' = 21070,
    freeVramMib' = 22564,
    baselineTokPerSec' = 58,
    saturatedTokPerSec' = 70,
    completedCeilingSteps' = (completedCeilingSteps + 1),
    waveWidthM' = waveWidthM, physicalDramGbs' = physicalDramGbs, equivWaveBwGbs' = equivWaveBwGbs, specRealTokPerSec' = specRealTokPerSec, zeroUlpParity' = zeroUlpParity, rollbackExact' = rollbackExact,
    tcPrefillSpeedupPermille' = tcPrefillSpeedupPermille, dredPoisonLeak' = dredPoisonLeak, completedSpecWaves' = completedSpecWaves,
  }

  action step = any {
    {
      nondet injectReject = oneOf(Set(false, true))
      stepSpecWaveAndTcOoppPrefill(injectReject)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroSeekCeilingDecode(useCuGraph)
    },
  }

  val invWholeModelSpecBreakthroughSafety = and {
    (waveWidthM >= 4),
    (equivWaveBwGbs > physicalDramGbs),
    (specRealTokPerSec > saturatedTokPerSec),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (tcPrefillSpeedupPermille > 4000),
    (dredPoisonLeak == 0),
    (completedSpecWaves >= 0)
  }
  val invWholeModelCeilingSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (diskSeeksPerToken == 0),
    (usedVramMib < freeVramMib),
    (saturatedTokPerSec > baselineTokPerSec),
    (completedCeilingSteps >= 0)
  }

  val invAll = all {
    invWholeModelSpecBreakthroughSafety,
    invWholeModelCeilingSafety,
  }

  run positiveBeyondTransformerCudaWholeModelSpecLifecycleTest =
    init
      .then(stepZeroSeekCeilingDecode(false))
      .then(stepZeroSeekCeilingDecode(true))
      .then(stepSpecWaveAndTcOoppPrefill(false))
      .then(stepSpecWaveAndTcOoppPrefill(true))
      .expect(and {
    invAll,
    (completedCeilingSteps == 2),
    (completedSpecWaves == 2),
    (diskSeeksPerToken == 0),
    (equivWaveBwGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (rollbackExact == true),
    (dredPoisonLeak == 0)
  })
}
