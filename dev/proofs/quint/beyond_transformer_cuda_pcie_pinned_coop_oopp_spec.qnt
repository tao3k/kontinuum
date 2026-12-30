// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaPciePinnedCoopOoppSpec.lean`.
// Two-Phase PCIe Wall Saturation (`99.03%`) -> `M=16` Shannon Shatter (`15.59x`) +
// 8-Warp Coop `float4` `OOPP` (`402 GB/s`) + `features/cuda/` + 6 red-team mutants.

module beyond_transformer_cuda_pcie_pinned_coop_oopp_positive {
  var pos535TpsX100: int
  var pos1024TpsX100: int
  var warmTreeDecEffGbs: int
  var physicalDramGbs: int
  var warmTreeE2eMs: int
  var warmSingleChainE2eMs: int
  var coldM1E2eMs: int
  var replayDispatches: int
  var flatCudaFilesCount: int
  var zeroUlpParity: bool
  var coopOoppTurnsCompleted: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var physicalPcieCeilingMbs: int
  var pageablePcieMbs: int
  var pinnedPcieMbs: int
  var m16EffMbs: int
  var pcieWavesCompleted: int

  action init = all {
    pos535TpsX100' = 7274,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 0,
    flatCudaFilesCount' = 0,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 12240,
    m16EffMbs' = 190840,
    pcieWavesCompleted' = 0,
  }

  action stepCoopOoppTreeServe(longContext1024: bool): bool = all {
    (coopOoppTurnsCompleted < 128),
    pos535TpsX100' = 7274,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 0,
    flatCudaFilesCount' = 0,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = (coopOoppTurnsCompleted + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, physicalPcieCeilingMbs' = physicalPcieCeilingMbs, pageablePcieMbs' = pageablePcieMbs, pinnedPcieMbs' = pinnedPcieMbs, m16EffMbs' = m16EffMbs,
    pcieWavesCompleted' = pcieWavesCompleted,
  }

  action stepPcieTwoPhaseShannonWave(useVce2: bool): bool = all {
    (pcieWavesCompleted < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 12240,
    m16EffMbs' = (if (useVce2) 174260 else 190840),
    pcieWavesCompleted' = (pcieWavesCompleted + 1),
    pos535TpsX100' = pos535TpsX100, pos1024TpsX100' = pos1024TpsX100, warmTreeDecEffGbs' = warmTreeDecEffGbs, physicalDramGbs' = physicalDramGbs, warmTreeE2eMs' = warmTreeE2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs,
    coldM1E2eMs' = coldM1E2eMs, replayDispatches' = replayDispatches, flatCudaFilesCount' = flatCudaFilesCount, zeroUlpParity' = zeroUlpParity, coopOoppTurnsCompleted' = coopOoppTurnsCompleted,
  }

  action step = any {
    {
      nondet longContext1024 = oneOf(Set(false, true))
      stepCoopOoppTreeServe(longContext1024)
    },
    {
      nondet useVce2 = oneOf(Set(false, true))
      stepPcieTwoPhaseShannonWave(useVce2)
    },
  }

  val invCoopOoppLongCtxAndDirectoryFeature = and {
    (pos535TpsX100 >= 6200),
    (pos1024TpsX100 >= 6000),
    (warmTreeDecEffGbs > physicalDramGbs),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    (replayDispatches == 0),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  }
  val invPcieTwoPhaseSaturationAndShatter = and {
    (explicitGpuFfiCount <= 13),
    (osMutexCount == 0),
    ((100 * pinnedPcieMbs) >= (95 * physicalPcieCeilingMbs)),
    (m16EffMbs > (14 * pinnedPcieMbs)),
    (m16EffMbs > (35 * pageablePcieMbs))
  }

  val invAll = all {
    invCoopOoppLongCtxAndDirectoryFeature,
    invPcieTwoPhaseSaturationAndShatter,
  }

  run positiveCudaPciePinnedSaturationAndCoopOoppTest =
    init
      .then(stepPcieTwoPhaseShannonWave(false))
      .then(stepPcieTwoPhaseShannonWave(true))
      .then(stepCoopOoppTreeServe(false))
      .then(stepCoopOoppTreeServe(true))
      .expect(and {
    invAll,
    (pcieWavesCompleted == 2),
    (coopOoppTurnsCompleted == 2),
    (explicitGpuFfiCount <= 13),
    (pos535TpsX100 >= 7200),
    (warmTreeDecEffGbs > physicalDramGbs),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  })
}

module neg_pcie_fails_to_saturate_physical_wall {
  var pos535TpsX100: int
  var pos1024TpsX100: int
  var warmTreeDecEffGbs: int
  var physicalDramGbs: int
  var warmTreeE2eMs: int
  var warmSingleChainE2eMs: int
  var coldM1E2eMs: int
  var replayDispatches: int
  var flatCudaFilesCount: int
  var zeroUlpParity: bool
  var coopOoppTurnsCompleted: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var physicalPcieCeilingMbs: int
  var pageablePcieMbs: int
  var pinnedPcieMbs: int
  var m16EffMbs: int
  var pcieWavesCompleted: int

  action init = all {
    pos535TpsX100' = 7274,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 0,
    flatCudaFilesCount' = 0,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 12240,
    m16EffMbs' = 190840,
    pcieWavesCompleted' = 0,
  }

  action stepCoopOoppTreeServe(longContext1024: bool): bool = all {
    (coopOoppTurnsCompleted < 128),
    pos535TpsX100' = 7274,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 0,
    flatCudaFilesCount' = 0,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = (coopOoppTurnsCompleted + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, physicalPcieCeilingMbs' = physicalPcieCeilingMbs, pageablePcieMbs' = pageablePcieMbs, pinnedPcieMbs' = pinnedPcieMbs, m16EffMbs' = m16EffMbs,
    pcieWavesCompleted' = pcieWavesCompleted,
  }

  action stepPcieTwoPhaseShannonWave(useVce2: bool): bool = all {
    (pcieWavesCompleted < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 4650,
    m16EffMbs' = (if (useVce2) 174260 else 190840),
    pcieWavesCompleted' = (pcieWavesCompleted + 1),
    pos535TpsX100' = pos535TpsX100, pos1024TpsX100' = pos1024TpsX100, warmTreeDecEffGbs' = warmTreeDecEffGbs, physicalDramGbs' = physicalDramGbs, warmTreeE2eMs' = warmTreeE2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs,
    coldM1E2eMs' = coldM1E2eMs, replayDispatches' = replayDispatches, flatCudaFilesCount' = flatCudaFilesCount, zeroUlpParity' = zeroUlpParity, coopOoppTurnsCompleted' = coopOoppTurnsCompleted,
  }

  action step = any {
    {
      nondet longContext1024 = oneOf(Set(false, true))
      stepCoopOoppTreeServe(longContext1024)
    },
    {
      nondet useVce2 = oneOf(Set(false, true))
      stepPcieTwoPhaseShannonWave(useVce2)
    },
  }

  val invCoopOoppLongCtxAndDirectoryFeature = and {
    (pos535TpsX100 >= 6200),
    (pos1024TpsX100 >= 6000),
    (warmTreeDecEffGbs > physicalDramGbs),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    (replayDispatches == 0),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  }
  val invPcieTwoPhaseSaturationAndShatter = and {
    (explicitGpuFfiCount <= 13),
    (osMutexCount == 0),
    ((100 * pinnedPcieMbs) >= (95 * physicalPcieCeilingMbs)),
    (m16EffMbs > (14 * pinnedPcieMbs)),
    (m16EffMbs > (35 * pageablePcieMbs))
  }

  val invAll = all {
    invCoopOoppLongCtxAndDirectoryFeature,
    invPcieTwoPhaseSaturationAndShatter,
  }

  run positiveCudaPciePinnedSaturationAndCoopOoppTest =
    init
      .then(stepPcieTwoPhaseShannonWave(false))
      .then(stepPcieTwoPhaseShannonWave(true))
      .then(stepCoopOoppTreeServe(false))
      .then(stepCoopOoppTreeServe(true))
      .expect(and {
    invAll,
    (pcieWavesCompleted == 2),
    (coopOoppTurnsCompleted == 2),
    (explicitGpuFfiCount <= 13),
    (pos535TpsX100 >= 7200),
    (warmTreeDecEffGbs > physicalDramGbs),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  })
}

module neg_pcie_expands_c_ffi_cap {
  var pos535TpsX100: int
  var pos1024TpsX100: int
  var warmTreeDecEffGbs: int
  var physicalDramGbs: int
  var warmTreeE2eMs: int
  var warmSingleChainE2eMs: int
  var coldM1E2eMs: int
  var replayDispatches: int
  var flatCudaFilesCount: int
  var zeroUlpParity: bool
  var coopOoppTurnsCompleted: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var physicalPcieCeilingMbs: int
  var pageablePcieMbs: int
  var pinnedPcieMbs: int
  var m16EffMbs: int
  var pcieWavesCompleted: int

  action init = all {
    pos535TpsX100' = 7274,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 0,
    flatCudaFilesCount' = 0,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 12240,
    m16EffMbs' = 190840,
    pcieWavesCompleted' = 0,
  }

  action stepCoopOoppTreeServe(longContext1024: bool): bool = all {
    (coopOoppTurnsCompleted < 128),
    pos535TpsX100' = 7274,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 0,
    flatCudaFilesCount' = 0,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = (coopOoppTurnsCompleted + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, physicalPcieCeilingMbs' = physicalPcieCeilingMbs, pageablePcieMbs' = pageablePcieMbs, pinnedPcieMbs' = pinnedPcieMbs, m16EffMbs' = m16EffMbs,
    pcieWavesCompleted' = pcieWavesCompleted,
  }

  action stepPcieTwoPhaseShannonWave(useVce2: bool): bool = all {
    (pcieWavesCompleted < 128),
    explicitGpuFfiCount' = 15,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 12240,
    m16EffMbs' = (if (useVce2) 174260 else 190840),
    pcieWavesCompleted' = (pcieWavesCompleted + 1),
    pos535TpsX100' = pos535TpsX100, pos1024TpsX100' = pos1024TpsX100, warmTreeDecEffGbs' = warmTreeDecEffGbs, physicalDramGbs' = physicalDramGbs, warmTreeE2eMs' = warmTreeE2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs,
    coldM1E2eMs' = coldM1E2eMs, replayDispatches' = replayDispatches, flatCudaFilesCount' = flatCudaFilesCount, zeroUlpParity' = zeroUlpParity, coopOoppTurnsCompleted' = coopOoppTurnsCompleted,
  }

  action step = any {
    {
      nondet longContext1024 = oneOf(Set(false, true))
      stepCoopOoppTreeServe(longContext1024)
    },
    {
      nondet useVce2 = oneOf(Set(false, true))
      stepPcieTwoPhaseShannonWave(useVce2)
    },
  }

  val invCoopOoppLongCtxAndDirectoryFeature = and {
    (pos535TpsX100 >= 6200),
    (pos1024TpsX100 >= 6000),
    (warmTreeDecEffGbs > physicalDramGbs),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    (replayDispatches == 0),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  }
  val invPcieTwoPhaseSaturationAndShatter = and {
    (explicitGpuFfiCount <= 13),
    (osMutexCount == 0),
    ((100 * pinnedPcieMbs) >= (95 * physicalPcieCeilingMbs)),
    (m16EffMbs > (14 * pinnedPcieMbs)),
    (m16EffMbs > (35 * pageablePcieMbs))
  }

  val invAll = all {
    invCoopOoppLongCtxAndDirectoryFeature,
    invPcieTwoPhaseSaturationAndShatter,
  }

  run positiveCudaPciePinnedSaturationAndCoopOoppTest =
    init
      .then(stepPcieTwoPhaseShannonWave(false))
      .then(stepPcieTwoPhaseShannonWave(true))
      .then(stepCoopOoppTreeServe(false))
      .then(stepCoopOoppTreeServe(true))
      .expect(and {
    invAll,
    (pcieWavesCompleted == 2),
    (coopOoppTurnsCompleted == 2),
    (explicitGpuFfiCount <= 13),
    (pos535TpsX100 >= 7200),
    (warmTreeDecEffGbs > physicalDramGbs),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  })
}

module neg_shannon_m16_fails_to_shatter_saturated_wall {
  var pos535TpsX100: int
  var pos1024TpsX100: int
  var warmTreeDecEffGbs: int
  var physicalDramGbs: int
  var warmTreeE2eMs: int
  var warmSingleChainE2eMs: int
  var coldM1E2eMs: int
  var replayDispatches: int
  var flatCudaFilesCount: int
  var zeroUlpParity: bool
  var coopOoppTurnsCompleted: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var physicalPcieCeilingMbs: int
  var pageablePcieMbs: int
  var pinnedPcieMbs: int
  var m16EffMbs: int
  var pcieWavesCompleted: int

  action init = all {
    pos535TpsX100' = 7274,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 0,
    flatCudaFilesCount' = 0,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 12240,
    m16EffMbs' = 190840,
    pcieWavesCompleted' = 0,
  }

  action stepCoopOoppTreeServe(longContext1024: bool): bool = all {
    (coopOoppTurnsCompleted < 128),
    pos535TpsX100' = 7274,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 0,
    flatCudaFilesCount' = 0,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = (coopOoppTurnsCompleted + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, physicalPcieCeilingMbs' = physicalPcieCeilingMbs, pageablePcieMbs' = pageablePcieMbs, pinnedPcieMbs' = pinnedPcieMbs, m16EffMbs' = m16EffMbs,
    pcieWavesCompleted' = pcieWavesCompleted,
  }

  action stepPcieTwoPhaseShannonWave(useVce2: bool): bool = all {
    (pcieWavesCompleted < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 12240,
    m16EffMbs' = 12240,
    pcieWavesCompleted' = (pcieWavesCompleted + 1),
    pos535TpsX100' = pos535TpsX100, pos1024TpsX100' = pos1024TpsX100, warmTreeDecEffGbs' = warmTreeDecEffGbs, physicalDramGbs' = physicalDramGbs, warmTreeE2eMs' = warmTreeE2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs,
    coldM1E2eMs' = coldM1E2eMs, replayDispatches' = replayDispatches, flatCudaFilesCount' = flatCudaFilesCount, zeroUlpParity' = zeroUlpParity, coopOoppTurnsCompleted' = coopOoppTurnsCompleted,
  }

  action step = any {
    {
      nondet longContext1024 = oneOf(Set(false, true))
      stepCoopOoppTreeServe(longContext1024)
    },
    {
      nondet useVce2 = oneOf(Set(false, true))
      stepPcieTwoPhaseShannonWave(useVce2)
    },
  }

  val invCoopOoppLongCtxAndDirectoryFeature = and {
    (pos535TpsX100 >= 6200),
    (pos1024TpsX100 >= 6000),
    (warmTreeDecEffGbs > physicalDramGbs),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    (replayDispatches == 0),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  }
  val invPcieTwoPhaseSaturationAndShatter = and {
    (explicitGpuFfiCount <= 13),
    (osMutexCount == 0),
    ((100 * pinnedPcieMbs) >= (95 * physicalPcieCeilingMbs)),
    (m16EffMbs > (14 * pinnedPcieMbs)),
    (m16EffMbs > (35 * pageablePcieMbs))
  }

  val invAll = all {
    invCoopOoppLongCtxAndDirectoryFeature,
    invPcieTwoPhaseSaturationAndShatter,
  }

  run positiveCudaPciePinnedSaturationAndCoopOoppTest =
    init
      .then(stepPcieTwoPhaseShannonWave(false))
      .then(stepPcieTwoPhaseShannonWave(true))
      .then(stepCoopOoppTreeServe(false))
      .then(stepCoopOoppTreeServe(true))
      .expect(and {
    invAll,
    (pcieWavesCompleted == 2),
    (coopOoppTurnsCompleted == 2),
    (explicitGpuFfiCount <= 13),
    (pos535TpsX100 >= 7200),
    (warmTreeDecEffGbs > physicalDramGbs),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  })
}

module neg_oopp_longctx_regresses_to_scalar_cliff {
  var pos535TpsX100: int
  var pos1024TpsX100: int
  var warmTreeDecEffGbs: int
  var physicalDramGbs: int
  var warmTreeE2eMs: int
  var warmSingleChainE2eMs: int
  var coldM1E2eMs: int
  var replayDispatches: int
  var flatCudaFilesCount: int
  var zeroUlpParity: bool
  var coopOoppTurnsCompleted: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var physicalPcieCeilingMbs: int
  var pageablePcieMbs: int
  var pinnedPcieMbs: int
  var m16EffMbs: int
  var pcieWavesCompleted: int

  action init = all {
    pos535TpsX100' = 7274,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 0,
    flatCudaFilesCount' = 0,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 12240,
    m16EffMbs' = 190840,
    pcieWavesCompleted' = 0,
  }

  action stepCoopOoppTreeServe(longContext1024: bool): bool = all {
    (coopOoppTurnsCompleted < 128),
    pos535TpsX100' = 4808,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 0,
    flatCudaFilesCount' = 0,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = (coopOoppTurnsCompleted + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, physicalPcieCeilingMbs' = physicalPcieCeilingMbs, pageablePcieMbs' = pageablePcieMbs, pinnedPcieMbs' = pinnedPcieMbs, m16EffMbs' = m16EffMbs,
    pcieWavesCompleted' = pcieWavesCompleted,
  }

  action stepPcieTwoPhaseShannonWave(useVce2: bool): bool = all {
    (pcieWavesCompleted < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 12240,
    m16EffMbs' = (if (useVce2) 174260 else 190840),
    pcieWavesCompleted' = (pcieWavesCompleted + 1),
    pos535TpsX100' = pos535TpsX100, pos1024TpsX100' = pos1024TpsX100, warmTreeDecEffGbs' = warmTreeDecEffGbs, physicalDramGbs' = physicalDramGbs, warmTreeE2eMs' = warmTreeE2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs,
    coldM1E2eMs' = coldM1E2eMs, replayDispatches' = replayDispatches, flatCudaFilesCount' = flatCudaFilesCount, zeroUlpParity' = zeroUlpParity, coopOoppTurnsCompleted' = coopOoppTurnsCompleted,
  }

  action step = any {
    {
      nondet longContext1024 = oneOf(Set(false, true))
      stepCoopOoppTreeServe(longContext1024)
    },
    {
      nondet useVce2 = oneOf(Set(false, true))
      stepPcieTwoPhaseShannonWave(useVce2)
    },
  }

  val invCoopOoppLongCtxAndDirectoryFeature = and {
    (pos535TpsX100 >= 6200),
    (pos1024TpsX100 >= 6000),
    (warmTreeDecEffGbs > physicalDramGbs),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    (replayDispatches == 0),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  }
  val invPcieTwoPhaseSaturationAndShatter = and {
    (explicitGpuFfiCount <= 13),
    (osMutexCount == 0),
    ((100 * pinnedPcieMbs) >= (95 * physicalPcieCeilingMbs)),
    (m16EffMbs > (14 * pinnedPcieMbs)),
    (m16EffMbs > (35 * pageablePcieMbs))
  }

  val invAll = all {
    invCoopOoppLongCtxAndDirectoryFeature,
    invPcieTwoPhaseSaturationAndShatter,
  }

  run positiveCudaPciePinnedSaturationAndCoopOoppTest =
    init
      .then(stepPcieTwoPhaseShannonWave(false))
      .then(stepPcieTwoPhaseShannonWave(true))
      .then(stepCoopOoppTreeServe(false))
      .then(stepCoopOoppTreeServe(true))
      .expect(and {
    invAll,
    (pcieWavesCompleted == 2),
    (coopOoppTurnsCompleted == 2),
    (explicitGpuFfiCount <= 13),
    (pos535TpsX100 >= 7200),
    (warmTreeDecEffGbs > physicalDramGbs),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  })
}

module neg_tree_oopp_triggers_layer_replay {
  var pos535TpsX100: int
  var pos1024TpsX100: int
  var warmTreeDecEffGbs: int
  var physicalDramGbs: int
  var warmTreeE2eMs: int
  var warmSingleChainE2eMs: int
  var coldM1E2eMs: int
  var replayDispatches: int
  var flatCudaFilesCount: int
  var zeroUlpParity: bool
  var coopOoppTurnsCompleted: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var physicalPcieCeilingMbs: int
  var pageablePcieMbs: int
  var pinnedPcieMbs: int
  var m16EffMbs: int
  var pcieWavesCompleted: int

  action init = all {
    pos535TpsX100' = 7274,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 0,
    flatCudaFilesCount' = 0,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 12240,
    m16EffMbs' = 190840,
    pcieWavesCompleted' = 0,
  }

  action stepCoopOoppTreeServe(longContext1024: bool): bool = all {
    (coopOoppTurnsCompleted < 128),
    pos535TpsX100' = 7274,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 40,
    flatCudaFilesCount' = 0,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = (coopOoppTurnsCompleted + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, physicalPcieCeilingMbs' = physicalPcieCeilingMbs, pageablePcieMbs' = pageablePcieMbs, pinnedPcieMbs' = pinnedPcieMbs, m16EffMbs' = m16EffMbs,
    pcieWavesCompleted' = pcieWavesCompleted,
  }

  action stepPcieTwoPhaseShannonWave(useVce2: bool): bool = all {
    (pcieWavesCompleted < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 12240,
    m16EffMbs' = (if (useVce2) 174260 else 190840),
    pcieWavesCompleted' = (pcieWavesCompleted + 1),
    pos535TpsX100' = pos535TpsX100, pos1024TpsX100' = pos1024TpsX100, warmTreeDecEffGbs' = warmTreeDecEffGbs, physicalDramGbs' = physicalDramGbs, warmTreeE2eMs' = warmTreeE2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs,
    coldM1E2eMs' = coldM1E2eMs, replayDispatches' = replayDispatches, flatCudaFilesCount' = flatCudaFilesCount, zeroUlpParity' = zeroUlpParity, coopOoppTurnsCompleted' = coopOoppTurnsCompleted,
  }

  action step = any {
    {
      nondet longContext1024 = oneOf(Set(false, true))
      stepCoopOoppTreeServe(longContext1024)
    },
    {
      nondet useVce2 = oneOf(Set(false, true))
      stepPcieTwoPhaseShannonWave(useVce2)
    },
  }

  val invCoopOoppLongCtxAndDirectoryFeature = and {
    (pos535TpsX100 >= 6200),
    (pos1024TpsX100 >= 6000),
    (warmTreeDecEffGbs > physicalDramGbs),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    (replayDispatches == 0),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  }
  val invPcieTwoPhaseSaturationAndShatter = and {
    (explicitGpuFfiCount <= 13),
    (osMutexCount == 0),
    ((100 * pinnedPcieMbs) >= (95 * physicalPcieCeilingMbs)),
    (m16EffMbs > (14 * pinnedPcieMbs)),
    (m16EffMbs > (35 * pageablePcieMbs))
  }

  val invAll = all {
    invCoopOoppLongCtxAndDirectoryFeature,
    invPcieTwoPhaseSaturationAndShatter,
  }

  run positiveCudaPciePinnedSaturationAndCoopOoppTest =
    init
      .then(stepPcieTwoPhaseShannonWave(false))
      .then(stepPcieTwoPhaseShannonWave(true))
      .then(stepCoopOoppTreeServe(false))
      .then(stepCoopOoppTreeServe(true))
      .expect(and {
    invAll,
    (pcieWavesCompleted == 2),
    (coopOoppTurnsCompleted == 2),
    (explicitGpuFfiCount <= 13),
    (pos535TpsX100 >= 7200),
    (warmTreeDecEffGbs > physicalDramGbs),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  })
}

module neg_cuda_reintroduces_flat_files_pollution {
  var pos535TpsX100: int
  var pos1024TpsX100: int
  var warmTreeDecEffGbs: int
  var physicalDramGbs: int
  var warmTreeE2eMs: int
  var warmSingleChainE2eMs: int
  var coldM1E2eMs: int
  var replayDispatches: int
  var flatCudaFilesCount: int
  var zeroUlpParity: bool
  var coopOoppTurnsCompleted: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var physicalPcieCeilingMbs: int
  var pageablePcieMbs: int
  var pinnedPcieMbs: int
  var m16EffMbs: int
  var pcieWavesCompleted: int

  action init = all {
    pos535TpsX100' = 7274,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 0,
    flatCudaFilesCount' = 0,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 12240,
    m16EffMbs' = 190840,
    pcieWavesCompleted' = 0,
  }

  action stepCoopOoppTreeServe(longContext1024: bool): bool = all {
    (coopOoppTurnsCompleted < 128),
    pos535TpsX100' = 7274,
    pos1024TpsX100' = 6990,
    warmTreeDecEffGbs' = 402,
    physicalDramGbs' = 300,
    warmTreeE2eMs' = 512,
    warmSingleChainE2eMs' = 597,
    coldM1E2eMs' = 2680,
    replayDispatches' = 0,
    flatCudaFilesCount' = 21,
    zeroUlpParity' = true,
    coopOoppTurnsCompleted' = (coopOoppTurnsCompleted + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, physicalPcieCeilingMbs' = physicalPcieCeilingMbs, pageablePcieMbs' = pageablePcieMbs, pinnedPcieMbs' = pinnedPcieMbs, m16EffMbs' = m16EffMbs,
    pcieWavesCompleted' = pcieWavesCompleted,
  }

  action stepPcieTwoPhaseShannonWave(useVce2: bool): bool = all {
    (pcieWavesCompleted < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    physicalPcieCeilingMbs' = 12360,
    pageablePcieMbs' = 4650,
    pinnedPcieMbs' = 12240,
    m16EffMbs' = (if (useVce2) 174260 else 190840),
    pcieWavesCompleted' = (pcieWavesCompleted + 1),
    pos535TpsX100' = pos535TpsX100, pos1024TpsX100' = pos1024TpsX100, warmTreeDecEffGbs' = warmTreeDecEffGbs, physicalDramGbs' = physicalDramGbs, warmTreeE2eMs' = warmTreeE2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs,
    coldM1E2eMs' = coldM1E2eMs, replayDispatches' = replayDispatches, flatCudaFilesCount' = flatCudaFilesCount, zeroUlpParity' = zeroUlpParity, coopOoppTurnsCompleted' = coopOoppTurnsCompleted,
  }

  action step = any {
    {
      nondet longContext1024 = oneOf(Set(false, true))
      stepCoopOoppTreeServe(longContext1024)
    },
    {
      nondet useVce2 = oneOf(Set(false, true))
      stepPcieTwoPhaseShannonWave(useVce2)
    },
  }

  val invCoopOoppLongCtxAndDirectoryFeature = and {
    (pos535TpsX100 >= 6200),
    (pos1024TpsX100 >= 6000),
    (warmTreeDecEffGbs > physicalDramGbs),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    (replayDispatches == 0),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  }
  val invPcieTwoPhaseSaturationAndShatter = and {
    (explicitGpuFfiCount <= 13),
    (osMutexCount == 0),
    ((100 * pinnedPcieMbs) >= (95 * physicalPcieCeilingMbs)),
    (m16EffMbs > (14 * pinnedPcieMbs)),
    (m16EffMbs > (35 * pageablePcieMbs))
  }

  val invAll = all {
    invCoopOoppLongCtxAndDirectoryFeature,
    invPcieTwoPhaseSaturationAndShatter,
  }

  run positiveCudaPciePinnedSaturationAndCoopOoppTest =
    init
      .then(stepPcieTwoPhaseShannonWave(false))
      .then(stepPcieTwoPhaseShannonWave(true))
      .then(stepCoopOoppTreeServe(false))
      .then(stepCoopOoppTreeServe(true))
      .expect(and {
    invAll,
    (pcieWavesCompleted == 2),
    (coopOoppTurnsCompleted == 2),
    (explicitGpuFfiCount <= 13),
    (pos535TpsX100 >= 7200),
    (warmTreeDecEffGbs > physicalDramGbs),
    (flatCudaFilesCount == 0),
    (zeroUlpParity == true)
  })
}
