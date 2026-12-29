// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaCeilingBreakthroughSpec.lean`.
// POO-unified Zero-Shackle CUDA Hardware-Ceiling Saturation +
// Shannon Source-Channel Hardware-Ceiling Breakthrough + 6 delta mutants.

module beyond_transformer_cuda_ceiling_breakthrough_base {
  var peakHwBwGbps: int
  var etaPermille: int
  var gShannonPermille: int
  var shannonEquivBwGbps: int
  var vceExactWinner: bool
  var deltanetOneCbResident: bool
  var completedBreakthroughWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var cHiddenPolicyBits: int
  var baseBwGbps: int
  var optBwGbps: int
  var batchWeightReadsRatio: int
  var completedCeilingWaves: int

  action init = all {
    peakHwBwGbps' = 300,
    etaPermille' = 816,
    gShannonPermille' = 8000,
    shannonEquivBwGbps' = 1958,
    vceExactWinner' = true,
    deltanetOneCbResident' = true,
    completedBreakthroughWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    cHiddenPolicyBits' = 0,
    baseBwGbps' = 61,
    optBwGbps' = 245,
    batchWeightReadsRatio' = 1,
    completedCeilingWaves' = 0,
  }

  action stepShannonBreakthroughWave(specTreeBatch4: bool): bool = all {
    (completedBreakthroughWaves < 128),
    peakHwBwGbps' = 300,
    etaPermille' = 816,
    gShannonPermille' = 8000,
    shannonEquivBwGbps' = 1958,
    vceExactWinner' = true,
    deltanetOneCbResident' = true,
    completedBreakthroughWaves' = (completedBreakthroughWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, cHiddenPolicyBits' = cHiddenPolicyBits, baseBwGbps' = baseBwGbps, optBwGbps' = optBwGbps, batchWeightReadsRatio' = batchWeightReadsRatio,
    completedCeilingWaves' = completedCeilingWaves,
  }

  action stepZeroShackleCeilingWave(useCuGraph: bool): bool = all {
    (completedCeilingWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    cHiddenPolicyBits' = 0,
    baseBwGbps' = 61,
    optBwGbps' = 245,
    batchWeightReadsRatio' = 1,
    completedCeilingWaves' = (completedCeilingWaves + 1),
    peakHwBwGbps' = peakHwBwGbps, etaPermille' = etaPermille, gShannonPermille' = gShannonPermille, shannonEquivBwGbps' = shannonEquivBwGbps, vceExactWinner' = vceExactWinner, deltanetOneCbResident' = deltanetOneCbResident,
    completedBreakthroughWaves' = completedBreakthroughWaves,
  }

  action baseStep = any {
    {
      nondet specTreeBatch4 = oneOf(Set(false, true))
      stepShannonBreakthroughWave(specTreeBatch4)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroShackleCeilingWave(useCuGraph)
    },
  }

  val invShannonCeilingBreakthroughSafety = and {
    ((etaPermille * gShannonPermille) > 1000000),
    (shannonEquivBwGbps > peakHwBwGbps),
    (vceExactWinner == true),
    (deltanetOneCbResident == true),
    (completedBreakthroughWaves >= 0)
  }
  val invZeroShackleHardwareCeilingSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (cHiddenPolicyBits == 0),
    (optBwGbps > baseBwGbps),
    (batchWeightReadsRatio == 1),
    (completedCeilingWaves >= 0)
  }

  val invAll = all {
    invShannonCeilingBreakthroughSafety,
    invZeroShackleHardwareCeilingSafety,
  }
}

module beyond_transformer_cuda_ceiling_breakthrough_positive {
  import beyond_transformer_cuda_ceiling_breakthrough_base.*
  export beyond_transformer_cuda_ceiling_breakthrough_base.*

  action step = baseStep

  run positiveBeyondTransformerCudaCeilingBreakthroughLifecycleTest =
    init
      .then(stepZeroShackleCeilingWave(false))
      .then(stepZeroShackleCeilingWave(true))
      .then(stepShannonBreakthroughWave(false))
      .then(stepShannonBreakthroughWave(true))
      .expect(and {
    invAll,
    (completedCeilingWaves == 2),
    (completedBreakthroughWaves == 2),
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (cHiddenPolicyBits == 0),
    (optBwGbps > baseBwGbps),
    (shannonEquivBwGbps > peakHwBwGbps),
    (vceExactWinner == true),
    (deltanetOneCbResident == true)
  })
}

module neg_pthread_mutex_shackle_in_cuda_c {
  import beyond_transformer_cuda_ceiling_breakthrough_base.*

  action stepZeroShackleCeilingWave__mut(useCuGraph: bool): bool = all {
    (completedCeilingWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 2,
    cHiddenPolicyBits' = 0,
    baseBwGbps' = 61,
    optBwGbps' = 245,
    batchWeightReadsRatio' = 1,
    completedCeilingWaves' = (completedCeilingWaves + 1),
    peakHwBwGbps' = peakHwBwGbps, etaPermille' = etaPermille, gShannonPermille' = gShannonPermille, shannonEquivBwGbps' = shannonEquivBwGbps, vceExactWinner' = vceExactWinner, deltanetOneCbResident' = deltanetOneCbResident,
    completedBreakthroughWaves' = completedBreakthroughWaves,
  }

  action step = any {
    {
      nondet specTreeBatch4 = oneOf(Set(false, true))
      stepShannonBreakthroughWave(specTreeBatch4)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroShackleCeilingWave__mut(useCuGraph)
    },
  }

  run positiveBeyondTransformerCudaCeilingBreakthroughLifecycleTest =
    init
      .then(stepZeroShackleCeilingWave(false))
      .then(stepZeroShackleCeilingWave(true))
      .then(stepShannonBreakthroughWave(false))
      .then(stepShannonBreakthroughWave(true))
      .expect(and {
    invAll,
    (completedCeilingWaves == 2),
    (completedBreakthroughWaves == 2),
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (cHiddenPolicyBits == 0),
    (optBwGbps > baseBwGbps),
    (shannonEquivBwGbps > peakHwBwGbps),
    (vceExactWinner == true),
    (deltanetOneCbResident == true)
  })
}

module neg_hidden_c_disk_cache_staging_policy {
  import beyond_transformer_cuda_ceiling_breakthrough_base.*

  action stepZeroShackleCeilingWave__mut(useCuGraph: bool): bool = all {
    (completedCeilingWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    cHiddenPolicyBits' = 3,
    baseBwGbps' = 61,
    optBwGbps' = 245,
    batchWeightReadsRatio' = 1,
    completedCeilingWaves' = (completedCeilingWaves + 1),
    peakHwBwGbps' = peakHwBwGbps, etaPermille' = etaPermille, gShannonPermille' = gShannonPermille, shannonEquivBwGbps' = shannonEquivBwGbps, vceExactWinner' = vceExactWinner, deltanetOneCbResident' = deltanetOneCbResident,
    completedBreakthroughWaves' = completedBreakthroughWaves,
  }

  action step = any {
    {
      nondet specTreeBatch4 = oneOf(Set(false, true))
      stepShannonBreakthroughWave(specTreeBatch4)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroShackleCeilingWave__mut(useCuGraph)
    },
  }

  run positiveBeyondTransformerCudaCeilingBreakthroughLifecycleTest =
    init
      .then(stepZeroShackleCeilingWave(false))
      .then(stepZeroShackleCeilingWave(true))
      .then(stepShannonBreakthroughWave(false))
      .then(stepShannonBreakthroughWave(true))
      .expect(and {
    invAll,
    (completedCeilingWaves == 2),
    (completedBreakthroughWaves == 2),
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (cHiddenPolicyBits == 0),
    (optBwGbps > baseBwGbps),
    (shannonEquivBwGbps > peakHwBwGbps),
    (vceExactWinner == true),
    (deltanetOneCbResident == true)
  })
}

module neg_uncoalesced_scalar_byte_regression {
  import beyond_transformer_cuda_ceiling_breakthrough_base.*

  action stepZeroShackleCeilingWave__mut(useCuGraph: bool): bool = all {
    (completedCeilingWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    cHiddenPolicyBits' = 0,
    baseBwGbps' = 61,
    optBwGbps' = 48,
    batchWeightReadsRatio' = 1,
    completedCeilingWaves' = (completedCeilingWaves + 1),
    peakHwBwGbps' = peakHwBwGbps, etaPermille' = etaPermille, gShannonPermille' = gShannonPermille, shannonEquivBwGbps' = shannonEquivBwGbps, vceExactWinner' = vceExactWinner, deltanetOneCbResident' = deltanetOneCbResident,
    completedBreakthroughWaves' = completedBreakthroughWaves,
  }

  action step = any {
    {
      nondet specTreeBatch4 = oneOf(Set(false, true))
      stepShannonBreakthroughWave(specTreeBatch4)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroShackleCeilingWave__mut(useCuGraph)
    },
  }

  run positiveBeyondTransformerCudaCeilingBreakthroughLifecycleTest =
    init
      .then(stepZeroShackleCeilingWave(false))
      .then(stepZeroShackleCeilingWave(true))
      .then(stepShannonBreakthroughWave(false))
      .then(stepShannonBreakthroughWave(true))
      .expect(and {
    invAll,
    (completedCeilingWaves == 2),
    (completedBreakthroughWaves == 2),
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (cHiddenPolicyBits == 0),
    (optBwGbps > baseBwGbps),
    (shannonEquivBwGbps > peakHwBwGbps),
    (vceExactWinner == true),
    (deltanetOneCbResident == true)
  })
}

module neg_roofline_g1_trapped_below_hw_wall {
  import beyond_transformer_cuda_ceiling_breakthrough_base.*

  action stepShannonBreakthroughWave__mut(specTreeBatch4: bool): bool = all {
    (completedBreakthroughWaves < 128),
    peakHwBwGbps' = 300,
    etaPermille' = 816,
    gShannonPermille' = 8000,
    shannonEquivBwGbps' = 255,
    vceExactWinner' = true,
    deltanetOneCbResident' = true,
    completedBreakthroughWaves' = (completedBreakthroughWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, cHiddenPolicyBits' = cHiddenPolicyBits, baseBwGbps' = baseBwGbps, optBwGbps' = optBwGbps, batchWeightReadsRatio' = batchWeightReadsRatio,
    completedCeilingWaves' = completedCeilingWaves,
  }

  action step = any {
    {
      nondet specTreeBatch4 = oneOf(Set(false, true))
      stepShannonBreakthroughWave__mut(specTreeBatch4)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroShackleCeilingWave(useCuGraph)
    },
  }

  run positiveBeyondTransformerCudaCeilingBreakthroughLifecycleTest =
    init
      .then(stepZeroShackleCeilingWave(false))
      .then(stepZeroShackleCeilingWave(true))
      .then(stepShannonBreakthroughWave(false))
      .then(stepShannonBreakthroughWave(true))
      .expect(and {
    invAll,
    (completedCeilingWaves == 2),
    (completedBreakthroughWaves == 2),
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (cHiddenPolicyBits == 0),
    (optBwGbps > baseBwGbps),
    (shannonEquivBwGbps > peakHwBwGbps),
    (vceExactWinner == true),
    (deltanetOneCbResident == true)
  })
}

module neg_vce_pruning_violates_0ulp_winner {
  import beyond_transformer_cuda_ceiling_breakthrough_base.*

  action stepShannonBreakthroughWave__mut(specTreeBatch4: bool): bool = all {
    (completedBreakthroughWaves < 128),
    peakHwBwGbps' = 300,
    etaPermille' = 816,
    gShannonPermille' = 8000,
    shannonEquivBwGbps' = 1958,
    vceExactWinner' = false,
    deltanetOneCbResident' = true,
    completedBreakthroughWaves' = (completedBreakthroughWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, cHiddenPolicyBits' = cHiddenPolicyBits, baseBwGbps' = baseBwGbps, optBwGbps' = optBwGbps, batchWeightReadsRatio' = batchWeightReadsRatio,
    completedCeilingWaves' = completedCeilingWaves,
  }

  action step = any {
    {
      nondet specTreeBatch4 = oneOf(Set(false, true))
      stepShannonBreakthroughWave__mut(specTreeBatch4)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroShackleCeilingWave(useCuGraph)
    },
  }

  run positiveBeyondTransformerCudaCeilingBreakthroughLifecycleTest =
    init
      .then(stepZeroShackleCeilingWave(false))
      .then(stepZeroShackleCeilingWave(true))
      .then(stepShannonBreakthroughWave(false))
      .then(stepShannonBreakthroughWave(true))
      .expect(and {
    invAll,
    (completedCeilingWaves == 2),
    (completedBreakthroughWaves == 2),
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (cHiddenPolicyBits == 0),
    (optBwGbps > baseBwGbps),
    (shannonEquivBwGbps > peakHwBwGbps),
    (vceExactWinner == true),
    (deltanetOneCbResident == true)
  })
}

module neg_deltanet_host_bounce_fallback {
  import beyond_transformer_cuda_ceiling_breakthrough_base.*

  action stepShannonBreakthroughWave__mut(specTreeBatch4: bool): bool = all {
    (completedBreakthroughWaves < 128),
    peakHwBwGbps' = 300,
    etaPermille' = 816,
    gShannonPermille' = 8000,
    shannonEquivBwGbps' = 1958,
    vceExactWinner' = true,
    deltanetOneCbResident' = false,
    completedBreakthroughWaves' = (completedBreakthroughWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, cHiddenPolicyBits' = cHiddenPolicyBits, baseBwGbps' = baseBwGbps, optBwGbps' = optBwGbps, batchWeightReadsRatio' = batchWeightReadsRatio,
    completedCeilingWaves' = completedCeilingWaves,
  }

  action step = any {
    {
      nondet specTreeBatch4 = oneOf(Set(false, true))
      stepShannonBreakthroughWave__mut(specTreeBatch4)
    },
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepZeroShackleCeilingWave(useCuGraph)
    },
  }

  run positiveBeyondTransformerCudaCeilingBreakthroughLifecycleTest =
    init
      .then(stepZeroShackleCeilingWave(false))
      .then(stepZeroShackleCeilingWave(true))
      .then(stepShannonBreakthroughWave(false))
      .then(stepShannonBreakthroughWave(true))
      .expect(and {
    invAll,
    (completedCeilingWaves == 2),
    (completedBreakthroughWaves == 2),
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (cHiddenPolicyBits == 0),
    (optBwGbps > baseBwGbps),
    (shannonEquivBwGbps > peakHwBwGbps),
    (vceExactWinner == true),
    (deltanetOneCbResident == true)
  })
}
