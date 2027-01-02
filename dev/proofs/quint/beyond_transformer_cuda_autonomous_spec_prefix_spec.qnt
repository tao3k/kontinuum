// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaAutonomousSpecPrefixSpec.lean`.
// POO-unified Conformal uint4 dp4a VCE-2 + Zero-Oracle Autonomous Speculative
// Decoding + Multi-Turn EMMU-KV/GDN Prefix Reuse & Adaptive Prefill + 6 delta mutants.

module beyond_transformer_cuda_autonomous_spec_prefix_positive {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var dupWeightBytes: int
  var coldTtftUs: int
  var warmTtftUs: int
  var zeroUlpTtft: bool
  var dredStaleLeak: int
  var completedPrefixTurns: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var oraclePeeks: int
  var silentTruncation: int
  var denseLmUs: int
  var vce2LmUs: int
  var vce2PrunePermille: int
  var physicalDramGbs: int
  var autoEquivGbs: int
  var zeroUlpParity: bool
  var exactFailClosed: bool
  var completedAutoSpecWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 0,
    completedPrefixTurns' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 0,
    silentTruncation' = 0,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 420,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = 0,
  }

  action stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract: bool): bool = all {
    (completedPrefixTurns < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 0,
    completedPrefixTurns' = (completedPrefixTurns + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, oraclePeeks' = oraclePeeks, silentTruncation' = silentTruncation, denseLmUs' = denseLmUs, vce2LmUs' = vce2LmUs,
    vce2PrunePermille' = vce2PrunePermille, physicalDramGbs' = physicalDramGbs, autoEquivGbs' = autoEquivGbs, zeroUlpParity' = zeroUlpParity, exactFailClosed' = exactFailClosed, completedAutoSpecWaves' = completedAutoSpecWaves,
  }

  action stepConformalVce2AndAutoSpec(exactLosslessMode: bool): bool = all {
    (completedAutoSpecWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 0,
    silentTruncation' = 0,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 420,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = (completedAutoSpecWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, dupWeightBytes' = dupWeightBytes, coldTtftUs' = coldTtftUs, warmTtftUs' = warmTtftUs, zeroUlpTtft' = zeroUlpTtft,
    dredStaleLeak' = dredStaleLeak, completedPrefixTurns' = completedPrefixTurns,
  }

  action step = any {
    {
      nondet injectDredRetract = oneOf(Set(false, true))
      stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepConformalVce2AndAutoSpec(exactLosslessMode)
    },
  }

  val invMultiturnPrefixAndAdaptiveSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (dupWeightBytes == 0),
    (warmTtftUs < coldTtftUs),
    (zeroUlpTtft == true),
    (dredStaleLeak == 0),
    (completedPrefixTurns >= 0)
  }
  val invConformalVce2AndAutoSpecSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (vce2LmUs < denseLmUs),
    (vce2PrunePermille >= 980),
    (autoEquivGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (exactFailClosed == true),
    (completedAutoSpecWaves >= 0)
  }

  val invAll = all {
    invMultiturnPrefixAndAdaptiveSafety,
    invConformalVce2AndAutoSpecSafety,
  }

  run positiveBeyondTransformerCudaAutonomousSpecPrefixLifecycleTest =
    init
      .then(stepConformalVce2AndAutoSpec(false))
      .then(stepConformalVce2AndAutoSpec(true))
      .then(stepMultiturnPrefixAndAdaptivePrefill(false))
      .then(stepMultiturnPrefixAndAdaptivePrefill(true))
      .expect(and {
    invAll,
    (completedAutoSpecWaves == 2),
    (completedPrefixTurns == 2),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (autoEquivGbs > physicalDramGbs),
    (warmTtftUs < coldTtftUs),
    (dredStaleLeak == 0)
  })
}

module neg_vce2_silent_survivor_truncation {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var dupWeightBytes: int
  var coldTtftUs: int
  var warmTtftUs: int
  var zeroUlpTtft: bool
  var dredStaleLeak: int
  var completedPrefixTurns: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var oraclePeeks: int
  var silentTruncation: int
  var denseLmUs: int
  var vce2LmUs: int
  var vce2PrunePermille: int
  var physicalDramGbs: int
  var autoEquivGbs: int
  var zeroUlpParity: bool
  var exactFailClosed: bool
  var completedAutoSpecWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 0,
    completedPrefixTurns' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 0,
    silentTruncation' = 0,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 420,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = 0,
  }

  action stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract: bool): bool = all {
    (completedPrefixTurns < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 0,
    completedPrefixTurns' = (completedPrefixTurns + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, oraclePeeks' = oraclePeeks, silentTruncation' = silentTruncation, denseLmUs' = denseLmUs, vce2LmUs' = vce2LmUs,
    vce2PrunePermille' = vce2PrunePermille, physicalDramGbs' = physicalDramGbs, autoEquivGbs' = autoEquivGbs, zeroUlpParity' = zeroUlpParity, exactFailClosed' = exactFailClosed, completedAutoSpecWaves' = completedAutoSpecWaves,
  }

  action stepConformalVce2AndAutoSpec(exactLosslessMode: bool): bool = all {
    (completedAutoSpecWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 0,
    silentTruncation' = 16,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 420,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = (completedAutoSpecWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, dupWeightBytes' = dupWeightBytes, coldTtftUs' = coldTtftUs, warmTtftUs' = warmTtftUs, zeroUlpTtft' = zeroUlpTtft,
    dredStaleLeak' = dredStaleLeak, completedPrefixTurns' = completedPrefixTurns,
  }

  action step = any {
    {
      nondet injectDredRetract = oneOf(Set(false, true))
      stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepConformalVce2AndAutoSpec(exactLosslessMode)
    },
  }

  val invMultiturnPrefixAndAdaptiveSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (dupWeightBytes == 0),
    (warmTtftUs < coldTtftUs),
    (zeroUlpTtft == true),
    (dredStaleLeak == 0),
    (completedPrefixTurns >= 0)
  }
  val invConformalVce2AndAutoSpecSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (vce2LmUs < denseLmUs),
    (vce2PrunePermille >= 980),
    (autoEquivGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (exactFailClosed == true),
    (completedAutoSpecWaves >= 0)
  }

  val invAll = all {
    invMultiturnPrefixAndAdaptiveSafety,
    invConformalVce2AndAutoSpecSafety,
  }

  run positiveBeyondTransformerCudaAutonomousSpecPrefixLifecycleTest =
    init
      .then(stepConformalVce2AndAutoSpec(false))
      .then(stepConformalVce2AndAutoSpec(true))
      .then(stepMultiturnPrefixAndAdaptivePrefill(false))
      .then(stepMultiturnPrefixAndAdaptivePrefill(true))
      .expect(and {
    invAll,
    (completedAutoSpecWaves == 2),
    (completedPrefixTurns == 2),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (autoEquivGbs > physicalDramGbs),
    (warmTtftUs < coldTtftUs),
    (dredStaleLeak == 0)
  })
}

module neg_autonomous_spec_peeks_oracle {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var dupWeightBytes: int
  var coldTtftUs: int
  var warmTtftUs: int
  var zeroUlpTtft: bool
  var dredStaleLeak: int
  var completedPrefixTurns: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var oraclePeeks: int
  var silentTruncation: int
  var denseLmUs: int
  var vce2LmUs: int
  var vce2PrunePermille: int
  var physicalDramGbs: int
  var autoEquivGbs: int
  var zeroUlpParity: bool
  var exactFailClosed: bool
  var completedAutoSpecWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 0,
    completedPrefixTurns' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 0,
    silentTruncation' = 0,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 420,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = 0,
  }

  action stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract: bool): bool = all {
    (completedPrefixTurns < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 0,
    completedPrefixTurns' = (completedPrefixTurns + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, oraclePeeks' = oraclePeeks, silentTruncation' = silentTruncation, denseLmUs' = denseLmUs, vce2LmUs' = vce2LmUs,
    vce2PrunePermille' = vce2PrunePermille, physicalDramGbs' = physicalDramGbs, autoEquivGbs' = autoEquivGbs, zeroUlpParity' = zeroUlpParity, exactFailClosed' = exactFailClosed, completedAutoSpecWaves' = completedAutoSpecWaves,
  }

  action stepConformalVce2AndAutoSpec(exactLosslessMode: bool): bool = all {
    (completedAutoSpecWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 4,
    silentTruncation' = 0,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 420,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = (completedAutoSpecWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, dupWeightBytes' = dupWeightBytes, coldTtftUs' = coldTtftUs, warmTtftUs' = warmTtftUs, zeroUlpTtft' = zeroUlpTtft,
    dredStaleLeak' = dredStaleLeak, completedPrefixTurns' = completedPrefixTurns,
  }

  action step = any {
    {
      nondet injectDredRetract = oneOf(Set(false, true))
      stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepConformalVce2AndAutoSpec(exactLosslessMode)
    },
  }

  val invMultiturnPrefixAndAdaptiveSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (dupWeightBytes == 0),
    (warmTtftUs < coldTtftUs),
    (zeroUlpTtft == true),
    (dredStaleLeak == 0),
    (completedPrefixTurns >= 0)
  }
  val invConformalVce2AndAutoSpecSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (vce2LmUs < denseLmUs),
    (vce2PrunePermille >= 980),
    (autoEquivGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (exactFailClosed == true),
    (completedAutoSpecWaves >= 0)
  }

  val invAll = all {
    invMultiturnPrefixAndAdaptiveSafety,
    invConformalVce2AndAutoSpecSafety,
  }

  run positiveBeyondTransformerCudaAutonomousSpecPrefixLifecycleTest =
    init
      .then(stepConformalVce2AndAutoSpec(false))
      .then(stepConformalVce2AndAutoSpec(true))
      .then(stepMultiturnPrefixAndAdaptivePrefill(false))
      .then(stepMultiturnPrefixAndAdaptivePrefill(true))
      .expect(and {
    invAll,
    (completedAutoSpecWaves == 2),
    (completedPrefixTurns == 2),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (autoEquivGbs > physicalDramGbs),
    (warmTtftUs < coldTtftUs),
    (dredStaleLeak == 0)
  })
}

module neg_autonomous_spec_trapped_under_dram_wall {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var dupWeightBytes: int
  var coldTtftUs: int
  var warmTtftUs: int
  var zeroUlpTtft: bool
  var dredStaleLeak: int
  var completedPrefixTurns: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var oraclePeeks: int
  var silentTruncation: int
  var denseLmUs: int
  var vce2LmUs: int
  var vce2PrunePermille: int
  var physicalDramGbs: int
  var autoEquivGbs: int
  var zeroUlpParity: bool
  var exactFailClosed: bool
  var completedAutoSpecWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 0,
    completedPrefixTurns' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 0,
    silentTruncation' = 0,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 420,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = 0,
  }

  action stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract: bool): bool = all {
    (completedPrefixTurns < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 0,
    completedPrefixTurns' = (completedPrefixTurns + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, oraclePeeks' = oraclePeeks, silentTruncation' = silentTruncation, denseLmUs' = denseLmUs, vce2LmUs' = vce2LmUs,
    vce2PrunePermille' = vce2PrunePermille, physicalDramGbs' = physicalDramGbs, autoEquivGbs' = autoEquivGbs, zeroUlpParity' = zeroUlpParity, exactFailClosed' = exactFailClosed, completedAutoSpecWaves' = completedAutoSpecWaves,
  }

  action stepConformalVce2AndAutoSpec(exactLosslessMode: bool): bool = all {
    (completedAutoSpecWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 0,
    silentTruncation' = 0,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 195,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = (completedAutoSpecWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, dupWeightBytes' = dupWeightBytes, coldTtftUs' = coldTtftUs, warmTtftUs' = warmTtftUs, zeroUlpTtft' = zeroUlpTtft,
    dredStaleLeak' = dredStaleLeak, completedPrefixTurns' = completedPrefixTurns,
  }

  action step = any {
    {
      nondet injectDredRetract = oneOf(Set(false, true))
      stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepConformalVce2AndAutoSpec(exactLosslessMode)
    },
  }

  val invMultiturnPrefixAndAdaptiveSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (dupWeightBytes == 0),
    (warmTtftUs < coldTtftUs),
    (zeroUlpTtft == true),
    (dredStaleLeak == 0),
    (completedPrefixTurns >= 0)
  }
  val invConformalVce2AndAutoSpecSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (vce2LmUs < denseLmUs),
    (vce2PrunePermille >= 980),
    (autoEquivGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (exactFailClosed == true),
    (completedAutoSpecWaves >= 0)
  }

  val invAll = all {
    invMultiturnPrefixAndAdaptiveSafety,
    invConformalVce2AndAutoSpecSafety,
  }

  run positiveBeyondTransformerCudaAutonomousSpecPrefixLifecycleTest =
    init
      .then(stepConformalVce2AndAutoSpec(false))
      .then(stepConformalVce2AndAutoSpec(true))
      .then(stepMultiturnPrefixAndAdaptivePrefill(false))
      .then(stepMultiturnPrefixAndAdaptivePrefill(true))
      .expect(and {
    invAll,
    (completedAutoSpecWaves == 2),
    (completedPrefixTurns == 2),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (autoEquivGbs > physicalDramGbs),
    (warmTtftUs < coldTtftUs),
    (dredStaleLeak == 0)
  })
}

module neg_multiturn_prefix_dred_stale_leak {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var dupWeightBytes: int
  var coldTtftUs: int
  var warmTtftUs: int
  var zeroUlpTtft: bool
  var dredStaleLeak: int
  var completedPrefixTurns: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var oraclePeeks: int
  var silentTruncation: int
  var denseLmUs: int
  var vce2LmUs: int
  var vce2PrunePermille: int
  var physicalDramGbs: int
  var autoEquivGbs: int
  var zeroUlpParity: bool
  var exactFailClosed: bool
  var completedAutoSpecWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 0,
    completedPrefixTurns' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 0,
    silentTruncation' = 0,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 420,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = 0,
  }

  action stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract: bool): bool = all {
    (completedPrefixTurns < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 3,
    completedPrefixTurns' = (completedPrefixTurns + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, oraclePeeks' = oraclePeeks, silentTruncation' = silentTruncation, denseLmUs' = denseLmUs, vce2LmUs' = vce2LmUs,
    vce2PrunePermille' = vce2PrunePermille, physicalDramGbs' = physicalDramGbs, autoEquivGbs' = autoEquivGbs, zeroUlpParity' = zeroUlpParity, exactFailClosed' = exactFailClosed, completedAutoSpecWaves' = completedAutoSpecWaves,
  }

  action stepConformalVce2AndAutoSpec(exactLosslessMode: bool): bool = all {
    (completedAutoSpecWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 0,
    silentTruncation' = 0,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 420,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = (completedAutoSpecWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, dupWeightBytes' = dupWeightBytes, coldTtftUs' = coldTtftUs, warmTtftUs' = warmTtftUs, zeroUlpTtft' = zeroUlpTtft,
    dredStaleLeak' = dredStaleLeak, completedPrefixTurns' = completedPrefixTurns,
  }

  action step = any {
    {
      nondet injectDredRetract = oneOf(Set(false, true))
      stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepConformalVce2AndAutoSpec(exactLosslessMode)
    },
  }

  val invMultiturnPrefixAndAdaptiveSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (dupWeightBytes == 0),
    (warmTtftUs < coldTtftUs),
    (zeroUlpTtft == true),
    (dredStaleLeak == 0),
    (completedPrefixTurns >= 0)
  }
  val invConformalVce2AndAutoSpecSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (vce2LmUs < denseLmUs),
    (vce2PrunePermille >= 980),
    (autoEquivGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (exactFailClosed == true),
    (completedAutoSpecWaves >= 0)
  }

  val invAll = all {
    invMultiturnPrefixAndAdaptiveSafety,
    invConformalVce2AndAutoSpecSafety,
  }

  run positiveBeyondTransformerCudaAutonomousSpecPrefixLifecycleTest =
    init
      .then(stepConformalVce2AndAutoSpec(false))
      .then(stepConformalVce2AndAutoSpec(true))
      .then(stepMultiturnPrefixAndAdaptivePrefill(false))
      .then(stepMultiturnPrefixAndAdaptivePrefill(true))
      .expect(and {
    invAll,
    (completedAutoSpecWaves == 2),
    (completedPrefixTurns == 2),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (autoEquivGbs > physicalDramGbs),
    (warmTtftUs < coldTtftUs),
    (dredStaleLeak == 0)
  })
}

module neg_adaptive_prefill_hardcoded_gpu_sku {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var dupWeightBytes: int
  var coldTtftUs: int
  var warmTtftUs: int
  var zeroUlpTtft: bool
  var dredStaleLeak: int
  var completedPrefixTurns: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var oraclePeeks: int
  var silentTruncation: int
  var denseLmUs: int
  var vce2LmUs: int
  var vce2PrunePermille: int
  var physicalDramGbs: int
  var autoEquivGbs: int
  var zeroUlpParity: bool
  var exactFailClosed: bool
  var completedAutoSpecWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 0,
    completedPrefixTurns' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 0,
    silentTruncation' = 0,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 420,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = 0,
  }

  action stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract: bool): bool = all {
    (completedPrefixTurns < 128),
    hardcodedGpuSkus' = 1,
    flashAttentionCount' = 0,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 0,
    completedPrefixTurns' = (completedPrefixTurns + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, oraclePeeks' = oraclePeeks, silentTruncation' = silentTruncation, denseLmUs' = denseLmUs, vce2LmUs' = vce2LmUs,
    vce2PrunePermille' = vce2PrunePermille, physicalDramGbs' = physicalDramGbs, autoEquivGbs' = autoEquivGbs, zeroUlpParity' = zeroUlpParity, exactFailClosed' = exactFailClosed, completedAutoSpecWaves' = completedAutoSpecWaves,
  }

  action stepConformalVce2AndAutoSpec(exactLosslessMode: bool): bool = all {
    (completedAutoSpecWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 0,
    silentTruncation' = 0,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 420,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = (completedAutoSpecWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, dupWeightBytes' = dupWeightBytes, coldTtftUs' = coldTtftUs, warmTtftUs' = warmTtftUs, zeroUlpTtft' = zeroUlpTtft,
    dredStaleLeak' = dredStaleLeak, completedPrefixTurns' = completedPrefixTurns,
  }

  action step = any {
    {
      nondet injectDredRetract = oneOf(Set(false, true))
      stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepConformalVce2AndAutoSpec(exactLosslessMode)
    },
  }

  val invMultiturnPrefixAndAdaptiveSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (dupWeightBytes == 0),
    (warmTtftUs < coldTtftUs),
    (zeroUlpTtft == true),
    (dredStaleLeak == 0),
    (completedPrefixTurns >= 0)
  }
  val invConformalVce2AndAutoSpecSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (vce2LmUs < denseLmUs),
    (vce2PrunePermille >= 980),
    (autoEquivGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (exactFailClosed == true),
    (completedAutoSpecWaves >= 0)
  }

  val invAll = all {
    invMultiturnPrefixAndAdaptiveSafety,
    invConformalVce2AndAutoSpecSafety,
  }

  run positiveBeyondTransformerCudaAutonomousSpecPrefixLifecycleTest =
    init
      .then(stepConformalVce2AndAutoSpec(false))
      .then(stepConformalVce2AndAutoSpec(true))
      .then(stepMultiturnPrefixAndAdaptivePrefill(false))
      .then(stepMultiturnPrefixAndAdaptivePrefill(true))
      .expect(and {
    invAll,
    (completedAutoSpecWaves == 2),
    (completedPrefixTurns == 2),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (autoEquivGbs > physicalDramGbs),
    (warmTtftUs < coldTtftUs),
    (dredStaleLeak == 0)
  })
}

module neg_adaptive_prefill_flash_attention_pollution {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var dupWeightBytes: int
  var coldTtftUs: int
  var warmTtftUs: int
  var zeroUlpTtft: bool
  var dredStaleLeak: int
  var completedPrefixTurns: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var oraclePeeks: int
  var silentTruncation: int
  var denseLmUs: int
  var vce2LmUs: int
  var vce2PrunePermille: int
  var physicalDramGbs: int
  var autoEquivGbs: int
  var zeroUlpParity: bool
  var exactFailClosed: bool
  var completedAutoSpecWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 0,
    completedPrefixTurns' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 0,
    silentTruncation' = 0,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 420,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = 0,
  }

  action stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract: bool): bool = all {
    (completedPrefixTurns < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 1,
    dupWeightBytes' = 0,
    coldTtftUs' = 280000,
    warmTtftUs' = 45000,
    zeroUlpTtft' = true,
    dredStaleLeak' = 0,
    completedPrefixTurns' = (completedPrefixTurns + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, oraclePeeks' = oraclePeeks, silentTruncation' = silentTruncation, denseLmUs' = denseLmUs, vce2LmUs' = vce2LmUs,
    vce2PrunePermille' = vce2PrunePermille, physicalDramGbs' = physicalDramGbs, autoEquivGbs' = autoEquivGbs, zeroUlpParity' = zeroUlpParity, exactFailClosed' = exactFailClosed, completedAutoSpecWaves' = completedAutoSpecWaves,
  }

  action stepConformalVce2AndAutoSpec(exactLosslessMode: bool): bool = all {
    (completedAutoSpecWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    oraclePeeks' = 0,
    silentTruncation' = 0,
    denseLmUs' = 1727,
    vce2LmUs' = 720,
    vce2PrunePermille' = 995,
    physicalDramGbs' = 300,
    autoEquivGbs' = 420,
    zeroUlpParity' = true,
    exactFailClosed' = true,
    completedAutoSpecWaves' = (completedAutoSpecWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, dupWeightBytes' = dupWeightBytes, coldTtftUs' = coldTtftUs, warmTtftUs' = warmTtftUs, zeroUlpTtft' = zeroUlpTtft,
    dredStaleLeak' = dredStaleLeak, completedPrefixTurns' = completedPrefixTurns,
  }

  action step = any {
    {
      nondet injectDredRetract = oneOf(Set(false, true))
      stepMultiturnPrefixAndAdaptivePrefill(injectDredRetract)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepConformalVce2AndAutoSpec(exactLosslessMode)
    },
  }

  val invMultiturnPrefixAndAdaptiveSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (dupWeightBytes == 0),
    (warmTtftUs < coldTtftUs),
    (zeroUlpTtft == true),
    (dredStaleLeak == 0),
    (completedPrefixTurns >= 0)
  }
  val invConformalVce2AndAutoSpecSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (vce2LmUs < denseLmUs),
    (vce2PrunePermille >= 980),
    (autoEquivGbs > physicalDramGbs),
    (zeroUlpParity == true),
    (exactFailClosed == true),
    (completedAutoSpecWaves >= 0)
  }

  val invAll = all {
    invMultiturnPrefixAndAdaptiveSafety,
    invConformalVce2AndAutoSpecSafety,
  }

  run positiveBeyondTransformerCudaAutonomousSpecPrefixLifecycleTest =
    init
      .then(stepConformalVce2AndAutoSpec(false))
      .then(stepConformalVce2AndAutoSpec(true))
      .then(stepMultiturnPrefixAndAdaptivePrefill(false))
      .then(stepMultiturnPrefixAndAdaptivePrefill(true))
      .expect(and {
    invAll,
    (completedAutoSpecWaves == 2),
    (completedPrefixTurns == 2),
    (oraclePeeks == 0),
    (silentTruncation == 0),
    (autoEquivGbs > physicalDramGbs),
    (warmTtftUs < coldTtftUs),
    (dredStaleLeak == 0)
  })
}
