// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsGranularListFoldAndColdSubsliceSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_granular_list_fold_and_cold_subslice_base {
  var liveEpoch: int
  var listItemsTotal: int
  var listChunksActive: int
  var listChunkCap: int
  var coldWaves: int
  var baselineWaves: int
  var mconeReportedWaves: int
  var mconeActualWaves: int
  var omissionErr: int
  var embeddedFpvTaxErr: int
  var subsliceFenceErr: int
  var subsliceCapErr: int
  var negWaveDeltaErr: int
  var hiddenStemWaveErr: int
  var styleLeakageErr: int
  var arityIsolationErr: int

  action init = all {
    liveEpoch' = 1,
    listItemsTotal' = 24,
    listChunksActive' = 0,
    listChunkCap' = 24,
    coldWaves' = 0,
    baselineWaves' = 0,
    mconeReportedWaves' = 0,
    mconeActualWaves' = 0,
    omissionErr' = 0,
    embeddedFpvTaxErr' = 0,
    subsliceFenceErr' = 0,
    subsliceCapErr' = 0,
    negWaveDeltaErr' = 0,
    hiddenStemWaveErr' = 0,
    styleLeakageErr' = 0,
    arityIsolationErr' = 0,
  }

  action granularSelectiveFoldMount: bool = all {
    listChunksActive' = 2,
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunkCap' = listChunkCap, coldWaves' = coldWaves, baselineWaves' = baselineWaves, mconeReportedWaves' = mconeReportedWaves,
    mconeActualWaves' = mconeActualWaves, omissionErr' = omissionErr, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr, negWaveDeltaErr' = negWaveDeltaErr,
    hiddenStemWaveErr' = hiddenStemWaveErr, styleLeakageErr' = styleLeakageErr, arityIsolationErr' = arityIsolationErr,
  }

  action universalQueryFailClosedMount: bool = all {
    listChunksActive' = listChunkCap,
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunkCap' = listChunkCap, coldWaves' = coldWaves, baselineWaves' = baselineWaves, mconeReportedWaves' = mconeReportedWaves,
    mconeActualWaves' = mconeActualWaves, omissionErr' = omissionErr, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr, negWaveDeltaErr' = negWaveDeltaErr,
    hiddenStemWaveErr' = hiddenStemWaveErr, styleLeakageErr' = styleLeakageErr, arityIsolationErr' = arityIsolationErr,
  }

  action embeddedValueSkipColdFpv: bool = all {
    coldWaves' = (coldWaves + 1),
    baselineWaves' = (baselineWaves + 1),
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, mconeReportedWaves' = mconeReportedWaves, mconeActualWaves' = mconeActualWaves,
    omissionErr' = omissionErr, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr, negWaveDeltaErr' = negWaveDeltaErr, hiddenStemWaveErr' = hiddenStemWaveErr,
    styleLeakageErr' = styleLeakageErr, arityIsolationErr' = arityIsolationErr,
  }

  action bpeSubsliceColdWave: bool = all {
    coldWaves' = (coldWaves + 2),
    baselineWaves' = (baselineWaves + 6),
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, mconeReportedWaves' = mconeReportedWaves, mconeActualWaves' = mconeActualWaves,
    omissionErr' = omissionErr, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr, negWaveDeltaErr' = negWaveDeltaErr, hiddenStemWaveErr' = hiddenStemWaveErr,
    styleLeakageErr' = styleLeakageErr, arityIsolationErr' = arityIsolationErr,
  }

  action crossCutResetWaveDelta: bool = all {
    coldWaves' = (coldWaves + 3),
    baselineWaves' = (baselineWaves + 5),
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, mconeReportedWaves' = mconeReportedWaves, mconeActualWaves' = mconeActualWaves,
    omissionErr' = omissionErr, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr, negWaveDeltaErr' = negWaveDeltaErr, hiddenStemWaveErr' = hiddenStemWaveErr,
    styleLeakageErr' = styleLeakageErr, arityIsolationErr' = arityIsolationErr,
  }

  action honestMconeBatch: bool = all {
    mconeReportedWaves' = (mconeReportedWaves + 26),
    mconeActualWaves' = (mconeActualWaves + 26),
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, coldWaves' = coldWaves, baselineWaves' = baselineWaves,
    omissionErr' = omissionErr, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr, negWaveDeltaErr' = negWaveDeltaErr, hiddenStemWaveErr' = hiddenStemWaveErr,
    styleLeakageErr' = styleLeakageErr, arityIsolationErr' = arityIsolationErr,
  }

  action multiClauseCrossSectionHit: bool = all {
    coldWaves' = (coldWaves + 2),
    baselineWaves' = (baselineWaves + 8),
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, mconeReportedWaves' = mconeReportedWaves, mconeActualWaves' = mconeActualWaves,
    omissionErr' = omissionErr, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr, negWaveDeltaErr' = negWaveDeltaErr, hiddenStemWaveErr' = hiddenStemWaveErr,
    styleLeakageErr' = styleLeakageErr, arityIsolationErr' = arityIsolationErr,
  }

  action bumpEpochReset: bool = all {
    liveEpoch' = (liveEpoch + 1),
    coldWaves' = 0,
    baselineWaves' = 0,
    listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, mconeReportedWaves' = mconeReportedWaves, mconeActualWaves' = mconeActualWaves, omissionErr' = omissionErr,
    embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr, negWaveDeltaErr' = negWaveDeltaErr, hiddenStemWaveErr' = hiddenStemWaveErr, styleLeakageErr' = styleLeakageErr,
    arityIsolationErr' = arityIsolationErr,
  }

  action baseStep = any {
    granularSelectiveFoldMount,
    universalQueryFailClosedMount,
    embeddedValueSkipColdFpv,
    bpeSubsliceColdWave,
    crossCutResetWaveDelta,
    honestMconeBatch,
    multiClauseCrossSectionHit,
    bumpEpochReset,
  }

  val nd6GranularFoldAndHonestWaveClosureInv = and {
    (listChunksActive <= listChunkCap),
    (coldWaves <= baselineWaves),
    (mconeReportedWaves == mconeActualWaves)
  }
  val zeroNd6FaultsInv = and {
    (omissionErr == 0),
    (embeddedFpvTaxErr == 0),
    (subsliceFenceErr == 0),
    (subsliceCapErr == 0),
    (negWaveDeltaErr == 0),
    (hiddenStemWaveErr == 0),
    (styleLeakageErr == 0),
    (arityIsolationErr == 0)
  }

  val invAll = all {
    nd6GranularFoldAndHonestWaveClosureInv,
    zeroNd6FaultsInv,
  }
}

module ics_granular_list_fold_and_cold_subslice_spec {
  import ics_granular_list_fold_and_cold_subslice_base.*
  export ics_granular_list_fold_and_cold_subslice_base.*

  action step = baseStep

  run happyPathGranularListFoldAndColdSubsliceRun =
    init
      .then(granularSelectiveFoldMount)
      .then(universalQueryFailClosedMount)
      .then(embeddedValueSkipColdFpv)
      .then(bpeSubsliceColdWave)
      .then(crossCutResetWaveDelta)
      .then(honestMconeBatch)
      .then(multiClauseCrossSectionHit)
      .then(bumpEpochReset)
      .expect(and {
    (listChunksActive <= listChunkCap),
    (coldWaves <= baselineWaves),
    (mconeReportedWaves == mconeActualWaves),
    (omissionErr == 0),
    (embeddedFpvTaxErr == 0),
    (subsliceFenceErr == 0),
    (subsliceCapErr == 0),
    (negWaveDeltaErr == 0),
    (hiddenStemWaveErr == 0),
    (styleLeakageErr == 0),
    (arityIsolationErr == 0)
  })
}

module neg1_nd6_universal_omission {
  import ics_granular_list_fold_and_cold_subslice_base.*

  action attackUniversalOmission: bool = all {
    omissionErr' = 1,
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, coldWaves' = coldWaves, baselineWaves' = baselineWaves,
    mconeReportedWaves' = mconeReportedWaves, mconeActualWaves' = mconeActualWaves, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr, negWaveDeltaErr' = negWaveDeltaErr,
    hiddenStemWaveErr' = hiddenStemWaveErr, styleLeakageErr' = styleLeakageErr, arityIsolationErr' = arityIsolationErr,
  }

  action step = any {
    baseStep,
    attackUniversalOmission,
  }
}

module neg2_nd6_embedded_value_cold_fpv_tax {
  import ics_granular_list_fold_and_cold_subslice_base.*

  action attackEmbeddedValueColdFpvTax: bool = all {
    embeddedFpvTaxErr' = 1,
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, coldWaves' = coldWaves, baselineWaves' = baselineWaves,
    mconeReportedWaves' = mconeReportedWaves, mconeActualWaves' = mconeActualWaves, omissionErr' = omissionErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr, negWaveDeltaErr' = negWaveDeltaErr,
    hiddenStemWaveErr' = hiddenStemWaveErr, styleLeakageErr' = styleLeakageErr, arityIsolationErr' = arityIsolationErr,
  }

  action step = any {
    baseStep,
    attackEmbeddedValueColdFpvTax,
  }
}

module neg3_nd6_stale_or_unsynced_subslice {
  import ics_granular_list_fold_and_cold_subslice_base.*

  action attackStaleOrUnsyncedSubslice: bool = all {
    subsliceFenceErr' = 1,
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, coldWaves' = coldWaves, baselineWaves' = baselineWaves,
    mconeReportedWaves' = mconeReportedWaves, mconeActualWaves' = mconeActualWaves, omissionErr' = omissionErr, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceCapErr' = subsliceCapErr, negWaveDeltaErr' = negWaveDeltaErr,
    hiddenStemWaveErr' = hiddenStemWaveErr, styleLeakageErr' = styleLeakageErr, arityIsolationErr' = arityIsolationErr,
  }

  action step = any {
    baseStep,
    attackStaleOrUnsyncedSubslice,
  }
}

module neg4_nd6_subslice_cap_overflow {
  import ics_granular_list_fold_and_cold_subslice_base.*

  action attackSubsliceCapOverflow: bool = all {
    subsliceCapErr' = 1,
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, coldWaves' = coldWaves, baselineWaves' = baselineWaves,
    mconeReportedWaves' = mconeReportedWaves, mconeActualWaves' = mconeActualWaves, omissionErr' = omissionErr, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, negWaveDeltaErr' = negWaveDeltaErr,
    hiddenStemWaveErr' = hiddenStemWaveErr, styleLeakageErr' = styleLeakageErr, arityIsolationErr' = arityIsolationErr,
  }

  action step = any {
    baseStep,
    attackSubsliceCapOverflow,
  }
}

module neg5_nd6_negative_crosscut_wave_delta {
  import ics_granular_list_fold_and_cold_subslice_base.*

  action attackNegativeCrossCutWaveDelta: bool = all {
    negWaveDeltaErr' = 1,
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, coldWaves' = coldWaves, baselineWaves' = baselineWaves,
    mconeReportedWaves' = mconeReportedWaves, mconeActualWaves' = mconeActualWaves, omissionErr' = omissionErr, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr,
    hiddenStemWaveErr' = hiddenStemWaveErr, styleLeakageErr' = styleLeakageErr, arityIsolationErr' = arityIsolationErr,
  }

  action step = any {
    baseStep,
    attackNegativeCrossCutWaveDelta,
  }
}

module neg6_nd6_hidden_mcone_stem_waves {
  import ics_granular_list_fold_and_cold_subslice_base.*

  action attackHiddenMconeStemWaves: bool = all {
    hiddenStemWaveErr' = 1,
    mconeReportedWaves' = (mconeActualWaves + 7),
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, coldWaves' = coldWaves, baselineWaves' = baselineWaves,
    mconeActualWaves' = mconeActualWaves, omissionErr' = omissionErr, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr, negWaveDeltaErr' = negWaveDeltaErr,
    styleLeakageErr' = styleLeakageErr, arityIsolationErr' = arityIsolationErr,
  }

  action step = any {
    baseStep,
    attackHiddenMconeStemWaves,
  }
}

module neg7_nd6_crosstenant_or_raw_style_leak {
  import ics_granular_list_fold_and_cold_subslice_base.*

  action attackCrossTenantOrRawStyleLeak: bool = all {
    styleLeakageErr' = 1,
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, coldWaves' = coldWaves, baselineWaves' = baselineWaves,
    mconeReportedWaves' = mconeReportedWaves, mconeActualWaves' = mconeActualWaves, omissionErr' = omissionErr, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr,
    negWaveDeltaErr' = negWaveDeltaErr, hiddenStemWaveErr' = hiddenStemWaveErr, arityIsolationErr' = arityIsolationErr,
  }

  action step = any {
    baseStep,
    attackCrossTenantOrRawStyleLeak,
  }
}

module neg8_nd6_single_to_multi_arity_breach {
  import ics_granular_list_fold_and_cold_subslice_base.*

  action attackSingleToMultiArityBreach: bool = all {
    arityIsolationErr' = 1,
    liveEpoch' = liveEpoch, listItemsTotal' = listItemsTotal, listChunksActive' = listChunksActive, listChunkCap' = listChunkCap, coldWaves' = coldWaves, baselineWaves' = baselineWaves,
    mconeReportedWaves' = mconeReportedWaves, mconeActualWaves' = mconeActualWaves, omissionErr' = omissionErr, embeddedFpvTaxErr' = embeddedFpvTaxErr, subsliceFenceErr' = subsliceFenceErr, subsliceCapErr' = subsliceCapErr,
    negWaveDeltaErr' = negWaveDeltaErr, hiddenStemWaveErr' = hiddenStemWaveErr, styleLeakageErr' = styleLeakageErr,
  }

  action step = any {
    baseStep,
    attackSingleToMultiArityBreach,
  }
}
