// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerWholeModelMoeAndTiledPrefillSpec.lean`.
// POO-unified Whole-Model 1-CB GQA-MoE, Two-Stage Multi-TG Argmax & M=8 Tiled Prefill (`WMO-1`, `MTA-2`, `TPG-3`) + 6 mutants.

module beyond_transformer_whole_model_moe_and_tiled_prefill_positive {
  var mtaStage: int
  var twoStageArgmaxTieDrift: int
  var tiledPrefillBatchUlpDrift: int
  var staticSramAuditViolations: int
  var wmoStage: int
  var hostMoeRoutingRoundTrips: int
  var moeMaskOverflowErrors: int
  var moeExtraScratchSlotLeaks: int

  action init = all {
    mtaStage' = 0,
    twoStageArgmaxTieDrift' = 0,
    tiledPrefillBatchUlpDrift' = 0,
    staticSramAuditViolations' = 0,
    wmoStage' = 0,
    hostMoeRoutingRoundTrips' = 0,
    moeMaskOverflowErrors' = 0,
    moeExtraScratchSlotLeaks' = 0,
  }

  action stepTwoStageMultiTgArgmaxMerge: bool = all {
    (mtaStage == 0),
    mtaStage' = 1,
    twoStageArgmaxTieDrift' = 0,
    tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepZeroUlpM8RowTiledPrefillGemm: bool = all {
    (mtaStage == 1),
    mtaStage' = 2,
    tiledPrefillBatchUlpDrift' = 0,
    staticSramAuditViolations' = 0,
    twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepWholeModelMoeOneCbRouteAndAccum: bool = all {
    (wmoStage == 0),
    wmoStage' = 1,
    hostMoeRoutingRoundTrips' = 0,
    moeExtraScratchSlotLeaks' = 0,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, moeMaskOverflowErrors' = moeMaskOverflowErrors,
  }

  action stepEnforceMoeExpertBoundsAndMaskInjectivity: bool = all {
    (wmoStage == 1),
    wmoStage' = 2,
    moeMaskOverflowErrors' = 0,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action step = any {
    stepTwoStageMultiTgArgmaxMerge,
    stepZeroUlpM8RowTiledPrefillGemm,
    stepWholeModelMoeOneCbRouteAndAccum,
    stepEnforceMoeExpertBoundsAndMaskInjectivity,
  }

  val invZeroTwoStageArgmaxTieDrift = (twoStageArgmaxTieDrift == 0)
  val invZeroTiledPrefillBatchUlpDrift = (tiledPrefillBatchUlpDrift == 0)
  val invZeroStaticSramAuditViolations = (staticSramAuditViolations == 0)
  val invZeroHostMoeRoutingRoundTrips = (hostMoeRoutingRoundTrips == 0)
  val invZeroMoeMaskOverflowErrors = (moeMaskOverflowErrors == 0)
  val invZeroMoeExtraScratchSlotLeaks = (moeExtraScratchSlotLeaks == 0)

  val invAll = all {
    invZeroTwoStageArgmaxTieDrift,
    invZeroTiledPrefillBatchUlpDrift,
    invZeroStaticSramAuditViolations,
    invZeroHostMoeRoutingRoundTrips,
    invZeroMoeMaskOverflowErrors,
    invZeroMoeExtraScratchSlotLeaks,
  }

  run runWholeModelMoeMultiTgArgmaxAndTiledPrefillLifecycle =
    init
      .then(init)
      .then(stepWholeModelMoeOneCbRouteAndAccum)
      .then(stepEnforceMoeExpertBoundsAndMaskInjectivity)
      .then(stepTwoStageMultiTgArgmaxMerge)
      .then(stepZeroUlpM8RowTiledPrefillGemm)
}

module neg_host_moe_routing_round_trip {
  var mtaStage: int
  var twoStageArgmaxTieDrift: int
  var tiledPrefillBatchUlpDrift: int
  var staticSramAuditViolations: int
  var wmoStage: int
  var hostMoeRoutingRoundTrips: int
  var moeMaskOverflowErrors: int
  var moeExtraScratchSlotLeaks: int

  action init = all {
    mtaStage' = 0,
    twoStageArgmaxTieDrift' = 0,
    tiledPrefillBatchUlpDrift' = 0,
    staticSramAuditViolations' = 0,
    wmoStage' = 0,
    hostMoeRoutingRoundTrips' = 0,
    moeMaskOverflowErrors' = 0,
    moeExtraScratchSlotLeaks' = 0,
  }

  action stepTwoStageMultiTgArgmaxMerge: bool = all {
    (mtaStage == 0),
    mtaStage' = 1,
    twoStageArgmaxTieDrift' = 0,
    tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepZeroUlpM8RowTiledPrefillGemm: bool = all {
    (mtaStage == 1),
    mtaStage' = 2,
    tiledPrefillBatchUlpDrift' = 0,
    staticSramAuditViolations' = 0,
    twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepWholeModelMoeOneCbRouteAndAccum: bool = all {
    (wmoStage == 0),
    wmoStage' = 1,
    hostMoeRoutingRoundTrips' = 8,
    moeExtraScratchSlotLeaks' = 0,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, moeMaskOverflowErrors' = moeMaskOverflowErrors,
  }

  action stepEnforceMoeExpertBoundsAndMaskInjectivity: bool = all {
    (wmoStage == 1),
    wmoStage' = 2,
    moeMaskOverflowErrors' = 0,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action step = any {
    stepTwoStageMultiTgArgmaxMerge,
    stepZeroUlpM8RowTiledPrefillGemm,
    stepWholeModelMoeOneCbRouteAndAccum,
    stepEnforceMoeExpertBoundsAndMaskInjectivity,
  }

  val invZeroTwoStageArgmaxTieDrift = (twoStageArgmaxTieDrift == 0)
  val invZeroTiledPrefillBatchUlpDrift = (tiledPrefillBatchUlpDrift == 0)
  val invZeroStaticSramAuditViolations = (staticSramAuditViolations == 0)
  val invZeroHostMoeRoutingRoundTrips = (hostMoeRoutingRoundTrips == 0)
  val invZeroMoeMaskOverflowErrors = (moeMaskOverflowErrors == 0)
  val invZeroMoeExtraScratchSlotLeaks = (moeExtraScratchSlotLeaks == 0)

  val invAll = all {
    invZeroTwoStageArgmaxTieDrift,
    invZeroTiledPrefillBatchUlpDrift,
    invZeroStaticSramAuditViolations,
    invZeroHostMoeRoutingRoundTrips,
    invZeroMoeMaskOverflowErrors,
    invZeroMoeExtraScratchSlotLeaks,
  }

  run runWholeModelMoeMultiTgArgmaxAndTiledPrefillLifecycle =
    init
      .then(init)
      .then(stepWholeModelMoeOneCbRouteAndAccum)
      .then(stepEnforceMoeExpertBoundsAndMaskInjectivity)
      .then(stepTwoStageMultiTgArgmaxMerge)
      .then(stepZeroUlpM8RowTiledPrefillGemm)
}

module neg_moe_extra_scratch_slot_leak {
  var mtaStage: int
  var twoStageArgmaxTieDrift: int
  var tiledPrefillBatchUlpDrift: int
  var staticSramAuditViolations: int
  var wmoStage: int
  var hostMoeRoutingRoundTrips: int
  var moeMaskOverflowErrors: int
  var moeExtraScratchSlotLeaks: int

  action init = all {
    mtaStage' = 0,
    twoStageArgmaxTieDrift' = 0,
    tiledPrefillBatchUlpDrift' = 0,
    staticSramAuditViolations' = 0,
    wmoStage' = 0,
    hostMoeRoutingRoundTrips' = 0,
    moeMaskOverflowErrors' = 0,
    moeExtraScratchSlotLeaks' = 0,
  }

  action stepTwoStageMultiTgArgmaxMerge: bool = all {
    (mtaStage == 0),
    mtaStage' = 1,
    twoStageArgmaxTieDrift' = 0,
    tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepZeroUlpM8RowTiledPrefillGemm: bool = all {
    (mtaStage == 1),
    mtaStage' = 2,
    tiledPrefillBatchUlpDrift' = 0,
    staticSramAuditViolations' = 0,
    twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepWholeModelMoeOneCbRouteAndAccum: bool = all {
    (wmoStage == 0),
    wmoStage' = 1,
    hostMoeRoutingRoundTrips' = 0,
    moeExtraScratchSlotLeaks' = 1,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, moeMaskOverflowErrors' = moeMaskOverflowErrors,
  }

  action stepEnforceMoeExpertBoundsAndMaskInjectivity: bool = all {
    (wmoStage == 1),
    wmoStage' = 2,
    moeMaskOverflowErrors' = 0,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action step = any {
    stepTwoStageMultiTgArgmaxMerge,
    stepZeroUlpM8RowTiledPrefillGemm,
    stepWholeModelMoeOneCbRouteAndAccum,
    stepEnforceMoeExpertBoundsAndMaskInjectivity,
  }

  val invZeroTwoStageArgmaxTieDrift = (twoStageArgmaxTieDrift == 0)
  val invZeroTiledPrefillBatchUlpDrift = (tiledPrefillBatchUlpDrift == 0)
  val invZeroStaticSramAuditViolations = (staticSramAuditViolations == 0)
  val invZeroHostMoeRoutingRoundTrips = (hostMoeRoutingRoundTrips == 0)
  val invZeroMoeMaskOverflowErrors = (moeMaskOverflowErrors == 0)
  val invZeroMoeExtraScratchSlotLeaks = (moeExtraScratchSlotLeaks == 0)

  val invAll = all {
    invZeroTwoStageArgmaxTieDrift,
    invZeroTiledPrefillBatchUlpDrift,
    invZeroStaticSramAuditViolations,
    invZeroHostMoeRoutingRoundTrips,
    invZeroMoeMaskOverflowErrors,
    invZeroMoeExtraScratchSlotLeaks,
  }

  run runWholeModelMoeMultiTgArgmaxAndTiledPrefillLifecycle =
    init
      .then(init)
      .then(stepWholeModelMoeOneCbRouteAndAccum)
      .then(stepEnforceMoeExpertBoundsAndMaskInjectivity)
      .then(stepTwoStageMultiTgArgmaxMerge)
      .then(stepZeroUlpM8RowTiledPrefillGemm)
}

module neg_moe_mask_overflow_over_1024 {
  var mtaStage: int
  var twoStageArgmaxTieDrift: int
  var tiledPrefillBatchUlpDrift: int
  var staticSramAuditViolations: int
  var wmoStage: int
  var hostMoeRoutingRoundTrips: int
  var moeMaskOverflowErrors: int
  var moeExtraScratchSlotLeaks: int

  action init = all {
    mtaStage' = 0,
    twoStageArgmaxTieDrift' = 0,
    tiledPrefillBatchUlpDrift' = 0,
    staticSramAuditViolations' = 0,
    wmoStage' = 0,
    hostMoeRoutingRoundTrips' = 0,
    moeMaskOverflowErrors' = 0,
    moeExtraScratchSlotLeaks' = 0,
  }

  action stepTwoStageMultiTgArgmaxMerge: bool = all {
    (mtaStage == 0),
    mtaStage' = 1,
    twoStageArgmaxTieDrift' = 0,
    tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepZeroUlpM8RowTiledPrefillGemm: bool = all {
    (mtaStage == 1),
    mtaStage' = 2,
    tiledPrefillBatchUlpDrift' = 0,
    staticSramAuditViolations' = 0,
    twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepWholeModelMoeOneCbRouteAndAccum: bool = all {
    (wmoStage == 0),
    wmoStage' = 1,
    hostMoeRoutingRoundTrips' = 0,
    moeExtraScratchSlotLeaks' = 0,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, moeMaskOverflowErrors' = moeMaskOverflowErrors,
  }

  action stepEnforceMoeExpertBoundsAndMaskInjectivity: bool = all {
    (wmoStage == 1),
    wmoStage' = 2,
    moeMaskOverflowErrors' = 1,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action step = any {
    stepTwoStageMultiTgArgmaxMerge,
    stepZeroUlpM8RowTiledPrefillGemm,
    stepWholeModelMoeOneCbRouteAndAccum,
    stepEnforceMoeExpertBoundsAndMaskInjectivity,
  }

  val invZeroTwoStageArgmaxTieDrift = (twoStageArgmaxTieDrift == 0)
  val invZeroTiledPrefillBatchUlpDrift = (tiledPrefillBatchUlpDrift == 0)
  val invZeroStaticSramAuditViolations = (staticSramAuditViolations == 0)
  val invZeroHostMoeRoutingRoundTrips = (hostMoeRoutingRoundTrips == 0)
  val invZeroMoeMaskOverflowErrors = (moeMaskOverflowErrors == 0)
  val invZeroMoeExtraScratchSlotLeaks = (moeExtraScratchSlotLeaks == 0)

  val invAll = all {
    invZeroTwoStageArgmaxTieDrift,
    invZeroTiledPrefillBatchUlpDrift,
    invZeroStaticSramAuditViolations,
    invZeroHostMoeRoutingRoundTrips,
    invZeroMoeMaskOverflowErrors,
    invZeroMoeExtraScratchSlotLeaks,
  }

  run runWholeModelMoeMultiTgArgmaxAndTiledPrefillLifecycle =
    init
      .then(init)
      .then(stepWholeModelMoeOneCbRouteAndAccum)
      .then(stepEnforceMoeExpertBoundsAndMaskInjectivity)
      .then(stepTwoStageMultiTgArgmaxMerge)
      .then(stepZeroUlpM8RowTiledPrefillGemm)
}

module neg_two_stage_argmax_tie_drift {
  var mtaStage: int
  var twoStageArgmaxTieDrift: int
  var tiledPrefillBatchUlpDrift: int
  var staticSramAuditViolations: int
  var wmoStage: int
  var hostMoeRoutingRoundTrips: int
  var moeMaskOverflowErrors: int
  var moeExtraScratchSlotLeaks: int

  action init = all {
    mtaStage' = 0,
    twoStageArgmaxTieDrift' = 0,
    tiledPrefillBatchUlpDrift' = 0,
    staticSramAuditViolations' = 0,
    wmoStage' = 0,
    hostMoeRoutingRoundTrips' = 0,
    moeMaskOverflowErrors' = 0,
    moeExtraScratchSlotLeaks' = 0,
  }

  action stepTwoStageMultiTgArgmaxMerge: bool = all {
    (mtaStage == 0),
    mtaStage' = 1,
    twoStageArgmaxTieDrift' = 1,
    tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepZeroUlpM8RowTiledPrefillGemm: bool = all {
    (mtaStage == 1),
    mtaStage' = 2,
    tiledPrefillBatchUlpDrift' = 0,
    staticSramAuditViolations' = 0,
    twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepWholeModelMoeOneCbRouteAndAccum: bool = all {
    (wmoStage == 0),
    wmoStage' = 1,
    hostMoeRoutingRoundTrips' = 0,
    moeExtraScratchSlotLeaks' = 0,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, moeMaskOverflowErrors' = moeMaskOverflowErrors,
  }

  action stepEnforceMoeExpertBoundsAndMaskInjectivity: bool = all {
    (wmoStage == 1),
    wmoStage' = 2,
    moeMaskOverflowErrors' = 0,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action step = any {
    stepTwoStageMultiTgArgmaxMerge,
    stepZeroUlpM8RowTiledPrefillGemm,
    stepWholeModelMoeOneCbRouteAndAccum,
    stepEnforceMoeExpertBoundsAndMaskInjectivity,
  }

  val invZeroTwoStageArgmaxTieDrift = (twoStageArgmaxTieDrift == 0)
  val invZeroTiledPrefillBatchUlpDrift = (tiledPrefillBatchUlpDrift == 0)
  val invZeroStaticSramAuditViolations = (staticSramAuditViolations == 0)
  val invZeroHostMoeRoutingRoundTrips = (hostMoeRoutingRoundTrips == 0)
  val invZeroMoeMaskOverflowErrors = (moeMaskOverflowErrors == 0)
  val invZeroMoeExtraScratchSlotLeaks = (moeExtraScratchSlotLeaks == 0)

  val invAll = all {
    invZeroTwoStageArgmaxTieDrift,
    invZeroTiledPrefillBatchUlpDrift,
    invZeroStaticSramAuditViolations,
    invZeroHostMoeRoutingRoundTrips,
    invZeroMoeMaskOverflowErrors,
    invZeroMoeExtraScratchSlotLeaks,
  }

  run runWholeModelMoeMultiTgArgmaxAndTiledPrefillLifecycle =
    init
      .then(init)
      .then(stepWholeModelMoeOneCbRouteAndAccum)
      .then(stepEnforceMoeExpertBoundsAndMaskInjectivity)
      .then(stepTwoStageMultiTgArgmaxMerge)
      .then(stepZeroUlpM8RowTiledPrefillGemm)
}

module neg_tiled_prefill_mma_reorder_drift {
  var mtaStage: int
  var twoStageArgmaxTieDrift: int
  var tiledPrefillBatchUlpDrift: int
  var staticSramAuditViolations: int
  var wmoStage: int
  var hostMoeRoutingRoundTrips: int
  var moeMaskOverflowErrors: int
  var moeExtraScratchSlotLeaks: int

  action init = all {
    mtaStage' = 0,
    twoStageArgmaxTieDrift' = 0,
    tiledPrefillBatchUlpDrift' = 0,
    staticSramAuditViolations' = 0,
    wmoStage' = 0,
    hostMoeRoutingRoundTrips' = 0,
    moeMaskOverflowErrors' = 0,
    moeExtraScratchSlotLeaks' = 0,
  }

  action stepTwoStageMultiTgArgmaxMerge: bool = all {
    (mtaStage == 0),
    mtaStage' = 1,
    twoStageArgmaxTieDrift' = 0,
    tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepZeroUlpM8RowTiledPrefillGemm: bool = all {
    (mtaStage == 1),
    mtaStage' = 2,
    tiledPrefillBatchUlpDrift' = 1,
    staticSramAuditViolations' = 0,
    twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepWholeModelMoeOneCbRouteAndAccum: bool = all {
    (wmoStage == 0),
    wmoStage' = 1,
    hostMoeRoutingRoundTrips' = 0,
    moeExtraScratchSlotLeaks' = 0,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, moeMaskOverflowErrors' = moeMaskOverflowErrors,
  }

  action stepEnforceMoeExpertBoundsAndMaskInjectivity: bool = all {
    (wmoStage == 1),
    wmoStage' = 2,
    moeMaskOverflowErrors' = 0,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action step = any {
    stepTwoStageMultiTgArgmaxMerge,
    stepZeroUlpM8RowTiledPrefillGemm,
    stepWholeModelMoeOneCbRouteAndAccum,
    stepEnforceMoeExpertBoundsAndMaskInjectivity,
  }

  val invZeroTwoStageArgmaxTieDrift = (twoStageArgmaxTieDrift == 0)
  val invZeroTiledPrefillBatchUlpDrift = (tiledPrefillBatchUlpDrift == 0)
  val invZeroStaticSramAuditViolations = (staticSramAuditViolations == 0)
  val invZeroHostMoeRoutingRoundTrips = (hostMoeRoutingRoundTrips == 0)
  val invZeroMoeMaskOverflowErrors = (moeMaskOverflowErrors == 0)
  val invZeroMoeExtraScratchSlotLeaks = (moeExtraScratchSlotLeaks == 0)

  val invAll = all {
    invZeroTwoStageArgmaxTieDrift,
    invZeroTiledPrefillBatchUlpDrift,
    invZeroStaticSramAuditViolations,
    invZeroHostMoeRoutingRoundTrips,
    invZeroMoeMaskOverflowErrors,
    invZeroMoeExtraScratchSlotLeaks,
  }

  run runWholeModelMoeMultiTgArgmaxAndTiledPrefillLifecycle =
    init
      .then(init)
      .then(stepWholeModelMoeOneCbRouteAndAccum)
      .then(stepEnforceMoeExpertBoundsAndMaskInjectivity)
      .then(stepTwoStageMultiTgArgmaxMerge)
      .then(stepZeroUlpM8RowTiledPrefillGemm)
}

module neg_static_sram_audit_violation {
  var mtaStage: int
  var twoStageArgmaxTieDrift: int
  var tiledPrefillBatchUlpDrift: int
  var staticSramAuditViolations: int
  var wmoStage: int
  var hostMoeRoutingRoundTrips: int
  var moeMaskOverflowErrors: int
  var moeExtraScratchSlotLeaks: int

  action init = all {
    mtaStage' = 0,
    twoStageArgmaxTieDrift' = 0,
    tiledPrefillBatchUlpDrift' = 0,
    staticSramAuditViolations' = 0,
    wmoStage' = 0,
    hostMoeRoutingRoundTrips' = 0,
    moeMaskOverflowErrors' = 0,
    moeExtraScratchSlotLeaks' = 0,
  }

  action stepTwoStageMultiTgArgmaxMerge: bool = all {
    (mtaStage == 0),
    mtaStage' = 1,
    twoStageArgmaxTieDrift' = 0,
    tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepZeroUlpM8RowTiledPrefillGemm: bool = all {
    (mtaStage == 1),
    mtaStage' = 2,
    tiledPrefillBatchUlpDrift' = 0,
    staticSramAuditViolations' = 1,
    twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, wmoStage' = wmoStage, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeMaskOverflowErrors' = moeMaskOverflowErrors, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action stepWholeModelMoeOneCbRouteAndAccum: bool = all {
    (wmoStage == 0),
    wmoStage' = 1,
    hostMoeRoutingRoundTrips' = 0,
    moeExtraScratchSlotLeaks' = 0,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, moeMaskOverflowErrors' = moeMaskOverflowErrors,
  }

  action stepEnforceMoeExpertBoundsAndMaskInjectivity: bool = all {
    (wmoStage == 1),
    wmoStage' = 2,
    moeMaskOverflowErrors' = 0,
    mtaStage' = mtaStage, twoStageArgmaxTieDrift' = twoStageArgmaxTieDrift, tiledPrefillBatchUlpDrift' = tiledPrefillBatchUlpDrift, staticSramAuditViolations' = staticSramAuditViolations, hostMoeRoutingRoundTrips' = hostMoeRoutingRoundTrips, moeExtraScratchSlotLeaks' = moeExtraScratchSlotLeaks,
  }

  action step = any {
    stepTwoStageMultiTgArgmaxMerge,
    stepZeroUlpM8RowTiledPrefillGemm,
    stepWholeModelMoeOneCbRouteAndAccum,
    stepEnforceMoeExpertBoundsAndMaskInjectivity,
  }

  val invZeroTwoStageArgmaxTieDrift = (twoStageArgmaxTieDrift == 0)
  val invZeroTiledPrefillBatchUlpDrift = (tiledPrefillBatchUlpDrift == 0)
  val invZeroStaticSramAuditViolations = (staticSramAuditViolations == 0)
  val invZeroHostMoeRoutingRoundTrips = (hostMoeRoutingRoundTrips == 0)
  val invZeroMoeMaskOverflowErrors = (moeMaskOverflowErrors == 0)
  val invZeroMoeExtraScratchSlotLeaks = (moeExtraScratchSlotLeaks == 0)

  val invAll = all {
    invZeroTwoStageArgmaxTieDrift,
    invZeroTiledPrefillBatchUlpDrift,
    invZeroStaticSramAuditViolations,
    invZeroHostMoeRoutingRoundTrips,
    invZeroMoeMaskOverflowErrors,
    invZeroMoeExtraScratchSlotLeaks,
  }

  run runWholeModelMoeMultiTgArgmaxAndTiledPrefillLifecycle =
    init
      .then(init)
      .then(stepWholeModelMoeOneCbRouteAndAccum)
      .then(stepEnforceMoeExpertBoundsAndMaskInjectivity)
      .then(stepTwoStageMultiTgArgmaxMerge)
      .then(stepZeroUlpM8RowTiledPrefillGemm)
}
