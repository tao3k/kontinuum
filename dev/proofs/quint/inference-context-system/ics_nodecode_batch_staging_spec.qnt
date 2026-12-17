// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsNoDecodeBatchStagingSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_nodecode_batch_staging_base {
  var um2aBudgetMiB: int
  var dkvMiB: int
  var tier1MiB: int
  var stageMiB: int
  var stageCap: int
  var coldExperts: int
  var microWaves: int
  var splitBufCount: int
  var maxAbiBufs: int
  var layerCap: int
  var defaultCap: int
  var dynamicUsed: int
  var submitEpoch: int
  var compEpoch: int
  var umaOvershootErr: int
  var multiWaveErr: int
  var abiOverflowErr: int
  var bloatErr: int
  var unquiescedErr: int
  var zeroStageErr: int
  var splitUndercountErr: int
  var coverageGapErr: int

  action init = all {
    um2aBudgetMiB' = 6400,
    dkvMiB' = 3541,
    tier1MiB' = 2250,
    stageMiB' = 53,
    stageCap' = 16,
    coldExperts' = 24,
    microWaves' = 2,
    splitBufCount' = 10,
    maxAbiBufs' = 12,
    layerCap' = 32,
    defaultCap' = 10,
    dynamicUsed' = 16,
    submitEpoch' = 1,
    compEpoch' = 1,
    umaOvershootErr' = 0,
    multiWaveErr' = 0,
    abiOverflowErr' = 0,
    bloatErr' = 0,
    unquiescedErr' = 0,
    zeroStageErr' = 0,
    splitUndercountErr' = 0,
    coverageGapErr' = 0,
  }

  action selectAdaptiveStageCap: bool = all {
    (((dkvMiB + tier1MiB) + 96) <= um2aBudgetMiB),
    stageCap' = 32,
    stageMiB' = 96,
    microWaves' = 1,
    um2aBudgetMiB' = um2aBudgetMiB, dkvMiB' = dkvMiB, tier1MiB' = tier1MiB, coldExperts' = coldExperts, splitBufCount' = splitBufCount, maxAbiBufs' = maxAbiBufs,
    layerCap' = layerCap, defaultCap' = defaultCap, dynamicUsed' = dynamicUsed, submitEpoch' = submitEpoch, compEpoch' = compEpoch, umaOvershootErr' = umaOvershootErr,
    multiWaveErr' = multiWaveErr, abiOverflowErr' = abiOverflowErr, bloatErr' = bloatErr, unquiescedErr' = unquiescedErr, zeroStageErr' = zeroStageErr, splitUndercountErr' = splitUndercountErr,
    coverageGapErr' = coverageGapErr,
  }

  action dispatchSplit4SliceWave: bool = all {
    (coldExperts <= stageCap),
    (11 <= maxAbiBufs),
    splitBufCount' = 11,
    microWaves' = 1,
    um2aBudgetMiB' = um2aBudgetMiB, dkvMiB' = dkvMiB, tier1MiB' = tier1MiB, stageMiB' = stageMiB, stageCap' = stageCap, coldExperts' = coldExperts,
    maxAbiBufs' = maxAbiBufs, layerCap' = layerCap, defaultCap' = defaultCap, dynamicUsed' = dynamicUsed, submitEpoch' = submitEpoch, compEpoch' = compEpoch,
    umaOvershootErr' = umaOvershootErr, multiWaveErr' = multiWaveErr, abiOverflowErr' = abiOverflowErr, bloatErr' = bloatErr, unquiescedErr' = unquiescedErr, zeroStageErr' = zeroStageErr,
    splitUndercountErr' = splitUndercountErr, coverageGapErr' = coverageGapErr,
  }

  action commitNoDecodeBatchWave: bool = all {
    submitEpoch' = (submitEpoch + 1),
    compEpoch' = (submitEpoch + 1),
    um2aBudgetMiB' = um2aBudgetMiB, dkvMiB' = dkvMiB, tier1MiB' = tier1MiB, stageMiB' = stageMiB, stageCap' = stageCap, coldExperts' = coldExperts,
    microWaves' = microWaves, splitBufCount' = splitBufCount, maxAbiBufs' = maxAbiBufs, layerCap' = layerCap, defaultCap' = defaultCap, dynamicUsed' = dynamicUsed,
    umaOvershootErr' = umaOvershootErr, multiWaveErr' = multiWaveErr, abiOverflowErr' = abiOverflowErr, bloatErr' = bloatErr, unquiescedErr' = unquiescedErr, zeroStageErr' = zeroStageErr,
    splitUndercountErr' = splitUndercountErr, coverageGapErr' = coverageGapErr,
  }

  action rebalanceQuiescedScope: bool = all {
    (submitEpoch <= compEpoch),
    dynamicUsed' = (layerCap - defaultCap),
    um2aBudgetMiB' = um2aBudgetMiB, dkvMiB' = dkvMiB, tier1MiB' = tier1MiB, stageMiB' = stageMiB, stageCap' = stageCap, coldExperts' = coldExperts,
    microWaves' = microWaves, splitBufCount' = splitBufCount, maxAbiBufs' = maxAbiBufs, layerCap' = layerCap, defaultCap' = defaultCap, submitEpoch' = submitEpoch,
    compEpoch' = compEpoch, umaOvershootErr' = umaOvershootErr, multiWaveErr' = multiWaveErr, abiOverflowErr' = abiOverflowErr, bloatErr' = bloatErr, unquiescedErr' = unquiescedErr,
    zeroStageErr' = zeroStageErr, splitUndercountErr' = splitUndercountErr, coverageGapErr' = coverageGapErr,
  }

  action baseStep = any {
    selectAdaptiveStageCap,
    dispatchSplit4SliceWave,
    commitNoDecodeBatchWave,
    rebalanceQuiescedScope,
  }

  val noDecodeBatchStagingSafetyInv = and {
    (stageCap > 0),
    (((dkvMiB + tier1MiB) + stageMiB) <= um2aBudgetMiB),
    (splitBufCount <= maxAbiBufs),
    ((coldExperts <= stageCap) implies (microWaves == 1)),
    (defaultCap <= layerCap),
    ((defaultCap + dynamicUsed) <= layerCap)
  }
  val zeroNoDecodeBatchStagingFaultsInv = and {
    (umaOvershootErr == 0),
    (multiWaveErr == 0),
    (abiOverflowErr == 0),
    (bloatErr == 0),
    (unquiescedErr == 0),
    (zeroStageErr == 0),
    (splitUndercountErr == 0),
    (coverageGapErr == 0)
  }

  val invAll = all {
    noDecodeBatchStagingSafetyInv,
    zeroNoDecodeBatchStagingFaultsInv,
  }
}

module ics_nodecode_batch_staging_spec {
  import ics_nodecode_batch_staging_base.*
  export ics_nodecode_batch_staging_base.*

  action step = baseStep

  run noDecodeBatchStagingLifecycleRun =
    init
      .then(selectAdaptiveStageCap)
      .then(dispatchSplit4SliceWave)
      .then(commitNoDecodeBatchWave)
      .then(rebalanceQuiescedScope)
      .expect(and {
    (stageCap == 32),
    (microWaves == 1),
    (splitBufCount <= maxAbiBufs),
    (((dkvMiB + tier1MiB) + stageMiB) <= um2aBudgetMiB),
    ((defaultCap + dynamicUsed) <= layerCap),
    (umaOvershootErr == 0),
    (multiWaveErr == 0),
    (abiOverflowErr == 0),
    (bloatErr == 0),
    (unquiescedErr == 0),
    (zeroStageErr == 0),
    (splitUndercountErr == 0),
    (coverageGapErr == 0)
  })
}

module neg1_uma_stage_overshoot {
  import ics_nodecode_batch_staging_base.*

  action attackUmaStageOvershoot: bool = all {
    umaOvershootErr' = 1,
    stageMiB' = 1200,
    um2aBudgetMiB' = um2aBudgetMiB, dkvMiB' = dkvMiB, tier1MiB' = tier1MiB, stageCap' = stageCap, coldExperts' = coldExperts, microWaves' = microWaves,
    splitBufCount' = splitBufCount, maxAbiBufs' = maxAbiBufs, layerCap' = layerCap, defaultCap' = defaultCap, dynamicUsed' = dynamicUsed, submitEpoch' = submitEpoch,
    compEpoch' = compEpoch, multiWaveErr' = multiWaveErr, abiOverflowErr' = abiOverflowErr, bloatErr' = bloatErr, unquiescedErr' = unquiescedErr, zeroStageErr' = zeroStageErr,
    splitUndercountErr' = splitUndercountErr, coverageGapErr' = coverageGapErr,
  }

  action step = any {
    baseStep,
    attackUmaStageOvershoot,
  }
}

module neg2_uncollapsed_multi_wave {
  import ics_nodecode_batch_staging_base.*

  action attackUncollapsedMultiWave: bool = all {
    multiWaveErr' = 1,
    stageCap' = 32,
    coldExperts' = 24,
    microWaves' = 2,
    um2aBudgetMiB' = um2aBudgetMiB, dkvMiB' = dkvMiB, tier1MiB' = tier1MiB, stageMiB' = stageMiB, splitBufCount' = splitBufCount, maxAbiBufs' = maxAbiBufs,
    layerCap' = layerCap, defaultCap' = defaultCap, dynamicUsed' = dynamicUsed, submitEpoch' = submitEpoch, compEpoch' = compEpoch, umaOvershootErr' = umaOvershootErr,
    abiOverflowErr' = abiOverflowErr, bloatErr' = bloatErr, unquiescedErr' = unquiescedErr, zeroStageErr' = zeroStageErr, splitUndercountErr' = splitUndercountErr, coverageGapErr' = coverageGapErr,
  }

  action step = any {
    baseStep,
    attackUncollapsedMultiWave,
  }
}

module neg3_abi_buffer_overflow {
  import ics_nodecode_batch_staging_base.*

  action attackAbiBufferOverflow: bool = all {
    abiOverflowErr' = 1,
    splitBufCount' = 18,
    um2aBudgetMiB' = um2aBudgetMiB, dkvMiB' = dkvMiB, tier1MiB' = tier1MiB, stageMiB' = stageMiB, stageCap' = stageCap, coldExperts' = coldExperts,
    microWaves' = microWaves, maxAbiBufs' = maxAbiBufs, layerCap' = layerCap, defaultCap' = defaultCap, dynamicUsed' = dynamicUsed, submitEpoch' = submitEpoch,
    compEpoch' = compEpoch, umaOvershootErr' = umaOvershootErr, multiWaveErr' = multiWaveErr, bloatErr' = bloatErr, unquiescedErr' = unquiescedErr, zeroStageErr' = zeroStageErr,
    splitUndercountErr' = splitUndercountErr, coverageGapErr' = coverageGapErr,
  }

  action step = any {
    baseStep,
    attackAbiBufferOverflow,
  }
}

module neg4_scope_bloat_overflow {
  import ics_nodecode_batch_staging_base.*

  action attackScopeBloatOverflow: bool = all {
    bloatErr' = 1,
    dynamicUsed' = (layerCap + 1),
    um2aBudgetMiB' = um2aBudgetMiB, dkvMiB' = dkvMiB, tier1MiB' = tier1MiB, stageMiB' = stageMiB, stageCap' = stageCap, coldExperts' = coldExperts,
    microWaves' = microWaves, splitBufCount' = splitBufCount, maxAbiBufs' = maxAbiBufs, layerCap' = layerCap, defaultCap' = defaultCap, submitEpoch' = submitEpoch,
    compEpoch' = compEpoch, umaOvershootErr' = umaOvershootErr, multiWaveErr' = multiWaveErr, abiOverflowErr' = abiOverflowErr, unquiescedErr' = unquiescedErr, zeroStageErr' = zeroStageErr,
    splitUndercountErr' = splitUndercountErr, coverageGapErr' = coverageGapErr,
  }

  action step = any {
    baseStep,
    attackScopeBloatOverflow,
  }
}

module neg5_unquiesced_batch_rebalance {
  import ics_nodecode_batch_staging_base.*

  action attackUnquiescedBatchRebalance: bool = all {
    unquiescedErr' = 1,
    submitEpoch' = (compEpoch + 1),
    um2aBudgetMiB' = um2aBudgetMiB, dkvMiB' = dkvMiB, tier1MiB' = tier1MiB, stageMiB' = stageMiB, stageCap' = stageCap, coldExperts' = coldExperts,
    microWaves' = microWaves, splitBufCount' = splitBufCount, maxAbiBufs' = maxAbiBufs, layerCap' = layerCap, defaultCap' = defaultCap, dynamicUsed' = dynamicUsed,
    compEpoch' = compEpoch, umaOvershootErr' = umaOvershootErr, multiWaveErr' = multiWaveErr, abiOverflowErr' = abiOverflowErr, bloatErr' = bloatErr, zeroStageErr' = zeroStageErr,
    splitUndercountErr' = splitUndercountErr, coverageGapErr' = coverageGapErr,
  }

  action step = any {
    baseStep,
    attackUnquiescedBatchRebalance,
  }
}

module neg6_zero_stage_cap {
  import ics_nodecode_batch_staging_base.*

  action attackZeroStageCap: bool = all {
    zeroStageErr' = 1,
    stageCap' = 0,
    um2aBudgetMiB' = um2aBudgetMiB, dkvMiB' = dkvMiB, tier1MiB' = tier1MiB, stageMiB' = stageMiB, coldExperts' = coldExperts, microWaves' = microWaves,
    splitBufCount' = splitBufCount, maxAbiBufs' = maxAbiBufs, layerCap' = layerCap, defaultCap' = defaultCap, dynamicUsed' = dynamicUsed, submitEpoch' = submitEpoch,
    compEpoch' = compEpoch, umaOvershootErr' = umaOvershootErr, multiWaveErr' = multiWaveErr, abiOverflowErr' = abiOverflowErr, bloatErr' = bloatErr, unquiescedErr' = unquiescedErr,
    splitUndercountErr' = splitUndercountErr, coverageGapErr' = coverageGapErr,
  }

  action step = any {
    baseStep,
    attackZeroStageCap,
  }
}

module neg7_split_stride_undercount {
  import ics_nodecode_batch_staging_base.*

  action attackSplitStrideUndercount: bool = all {
    splitUndercountErr' = 1,
    tier1MiB' = 3500,
    um2aBudgetMiB' = um2aBudgetMiB, dkvMiB' = dkvMiB, stageMiB' = stageMiB, stageCap' = stageCap, coldExperts' = coldExperts, microWaves' = microWaves,
    splitBufCount' = splitBufCount, maxAbiBufs' = maxAbiBufs, layerCap' = layerCap, defaultCap' = defaultCap, dynamicUsed' = dynamicUsed, submitEpoch' = submitEpoch,
    compEpoch' = compEpoch, umaOvershootErr' = umaOvershootErr, multiWaveErr' = multiWaveErr, abiOverflowErr' = abiOverflowErr, bloatErr' = bloatErr, unquiescedErr' = unquiescedErr,
    zeroStageErr' = zeroStageErr, coverageGapErr' = coverageGapErr,
  }

  action step = any {
    baseStep,
    attackSplitStrideUndercount,
  }
}

module neg8_split_coverage_gap {
  import ics_nodecode_batch_staging_base.*

  action attackSplitCoverageGap: bool = all {
    coverageGapErr' = 1,
    splitBufCount' = 14,
    um2aBudgetMiB' = um2aBudgetMiB, dkvMiB' = dkvMiB, tier1MiB' = tier1MiB, stageMiB' = stageMiB, stageCap' = stageCap, coldExperts' = coldExperts,
    microWaves' = microWaves, maxAbiBufs' = maxAbiBufs, layerCap' = layerCap, defaultCap' = defaultCap, dynamicUsed' = dynamicUsed, submitEpoch' = submitEpoch,
    compEpoch' = compEpoch, umaOvershootErr' = umaOvershootErr, multiWaveErr' = multiWaveErr, abiOverflowErr' = abiOverflowErr, bloatErr' = bloatErr, unquiescedErr' = unquiescedErr,
    zeroStageErr' = zeroStageErr, splitUndercountErr' = splitUndercountErr,
  }

  action step = any {
    baseStep,
    attackSplitCoverageGap,
  }
}
