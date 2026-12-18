// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsDomainHotReloadAntiThrashSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_domain_hot_reload_anti_thrash_base {
  var turnSeq: int
  var lastRebalanceTurn: int
  var rebalanceCount: int
  var obsScopes: int
  var lastRefinedScopes: int
  var lastRefineTurn: int
  var activeCutDigest: int
  var pressureLevel: int
  var premountFilled: int
  var minLayerCap: int
  var liveHotSlots: int
  var syncBindsPerLayer: int
  var adviseIssuedPerLayer: int
  var shannonKMin: int
  var coldProbeBatchCap: int
  var splitIndMaxMisses: int
  var rebalanceThrashErr: int
  var refineThrashErr: int
  var missedDefeatReclaimErr: int
  var pressureFillErr: int
  var singleCbFloorDropErr: int
  var emptyHoleReclaimErr: int
  var syncBindOverflowErr: int
  var doubleReloaderDriftErr: int
  var unboundAdviseErr: int
  var dirtyFastSkipErr: int
  var shannonKMinErr: int
  var coldProbeOverflowErr: int
  var handoffEnvelopeErr: int
  var overRamSharedChunkErr: int
  var overRamHandoffThrashErr: int
  var coalescedScratchErr: int
  var prefillAmxWeightsErr: int

  action init = all {
    turnSeq' = 0,
    lastRebalanceTurn' = 0,
    rebalanceCount' = 0,
    obsScopes' = 1,
    lastRefinedScopes' = 0,
    lastRefineTurn' = 0,
    activeCutDigest' = 1,
    pressureLevel' = 0,
    premountFilled' = 0,
    minLayerCap' = 64,
    liveHotSlots' = 64,
    syncBindsPerLayer' = 0,
    adviseIssuedPerLayer' = 0,
    shannonKMin' = 2,
    coldProbeBatchCap' = 4,
    splitIndMaxMisses' = 4,
    rebalanceThrashErr' = 0,
    refineThrashErr' = 0,
    missedDefeatReclaimErr' = 0,
    pressureFillErr' = 0,
    singleCbFloorDropErr' = 0,
    emptyHoleReclaimErr' = 0,
    syncBindOverflowErr' = 0,
    doubleReloaderDriftErr' = 0,
    unboundAdviseErr' = 0,
    dirtyFastSkipErr' = 0,
    shannonKMinErr' = 0,
    coldProbeOverflowErr' = 0,
    handoffEnvelopeErr' = 0,
    overRamSharedChunkErr' = 0,
    overRamHandoffThrashErr' = 0,
    coalescedScratchErr' = 0,
    prefillAmxWeightsErr' = 0,
  }

  action rebalanceWithCooldown: bool = all {
    ((rebalanceCount == 0) or (4 <= (turnSeq - lastRebalanceTurn))),
    turnSeq' = (turnSeq + 4),
    lastRebalanceTurn' = (turnSeq + 4),
    rebalanceCount' = (rebalanceCount + 1),
    minLayerCap' = 54,
    obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn, activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses,
    rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr,
    syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr,
    handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action discoverNewDomainScope: bool = all {
    (obsScopes < 6),
    turnSeq' = (turnSeq + 1),
    obsScopes' = (obsScopes + 1),
    activeCutDigest' = (activeCutDigest + 1),
    lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap,
    splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr,
    emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr,
    coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action refineOnNewScope: bool = all {
    (lastRefinedScopes < obsScopes),
    turnSeq' = (turnSeq + 1),
    lastRefinedScopes' = obsScopes,
    lastRefineTurn' = (turnSeq + 1),
    lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap,
    splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr,
    emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr,
    coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action premountInramCalmFull: bool = all {
    (pressureLevel == 0),
    premountFilled' = 56,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, adviseIssuedPerLayer' = adviseIssuedPerLayer,
    shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr,
    pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr,
    dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr,
    coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action boundedReconcileSingleAuth: bool = all {
    turnSeq' = (turnSeq + 1),
    syncBindsPerLayer' = 4,
    adviseIssuedPerLayer' = 2,
    lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn, activeCutDigest' = activeCutDigest,
    pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap,
    splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr,
    emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr,
    coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action fastSkipCleanSameCut: bool = all {
    turnSeq' = (turnSeq + 1),
    syncBindsPerLayer' = 0,
    adviseIssuedPerLayer' = 0,
    lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn, activeCutDigest' = activeCutDigest,
    pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap,
    splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr,
    emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr,
    coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action shannonAdaptiveCollapse: bool = all {
    shannonKMin' = 2,
    coldProbeBatchCap' = 4,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    adviseIssuedPerLayer' = adviseIssuedPerLayer, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr,
    singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr,
    shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr,
    prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action prefillHandoffFillToCap: bool = all {
    liveHotSlots' = 60,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, syncBindsPerLayer' = syncBindsPerLayer, adviseIssuedPerLayer' = adviseIssuedPerLayer,
    shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr,
    pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr,
    dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr,
    coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action inramSharedChunkFullBind: bool = all {
    minLayerCap' = 128,
    liveHotSlots' = 128,
    splitIndMaxMisses' = 4,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, syncBindsPerLayer' = syncBindsPerLayer, adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin,
    coldProbeBatchCap' = coldProbeBatchCap, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr,
    emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr,
    coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action coalescedIndDecodeAndAmxPrefill: bool = all {
    (128 <= minLayerCap),
    turnSeq' = (turnSeq + 1),
    coldProbeBatchCap' = 8,
    lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn, activeCutDigest' = activeCutDigest,
    pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, adviseIssuedPerLayer' = adviseIssuedPerLayer,
    shannonKMin' = shannonKMin, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr,
    singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr,
    shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr,
    prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action premountUnderPressure: bool = all {
    pressureLevel' = 1,
    premountFilled' = 0,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin,
    coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr,
    singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr,
    shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr,
    prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action baseStep = any {
    rebalanceWithCooldown,
    discoverNewDomainScope,
    refineOnNewScope,
    premountInramCalmFull,
    boundedReconcileSingleAuth,
    fastSkipCleanSameCut,
    shannonAdaptiveCollapse,
    prefillHandoffFillToCap,
    inramSharedChunkFullBind,
    coalescedIndDecodeAndAmxPrefill,
    premountUnderPressure,
  }

  val invMinLayerCapSingleCb = (54 <= minLayerCap)
  val invLiveHotZeroHoleFloor = (54 <= liveHotSlots)
  val invSyncBindPerLayerBounded = (syncBindsPerLayer <= 4)
  val invBindMatchedAdviseBounded = (adviseIssuedPerLayer <= syncBindsPerLayer)
  val invShannonKMinPositive = (1 <= shannonKMin)
  val invColdProbeBatchBounded = (coldProbeBatchCap <= 8)
  val invSplitIndMaxMissesBounded = (splitIndMaxMisses <= 6)
  val invZeroPressurePremount = ((pressureLevel == 0) or (premountFilled == 0))
  val invZeroRebalanceThrash = (rebalanceThrashErr == 0)
  val invZeroRefineThrash = (refineThrashErr == 0)
  val invZeroMissedDefeatReclaim = (missedDefeatReclaimErr == 0)
  val invZeroPressureFillErr = (pressureFillErr == 0)
  val invZeroSingleCbFloorDrop = (singleCbFloorDropErr == 0)
  val invZeroEmptyHoleReclaim = (emptyHoleReclaimErr == 0)
  val invZeroSyncBindOverflow = (syncBindOverflowErr == 0)
  val invZeroDoubleReloaderDrift = (doubleReloaderDriftErr == 0)
  val invZeroUnboundAdvise = (unboundAdviseErr == 0)
  val invZeroDirtyFastSkip = (dirtyFastSkipErr == 0)
  val invZeroShannonKMinErr = (shannonKMinErr == 0)
  val invZeroColdProbeOverflow = (coldProbeOverflowErr == 0)
  val invZeroHandoffEnvelopeErr = (handoffEnvelopeErr == 0)
  val invZeroOverRamSharedChunkErr = (overRamSharedChunkErr == 0)
  val invZeroOverRamHandoffThrashErr = (overRamHandoffThrashErr == 0)
  val invZeroCoalescedScratchErr = (coalescedScratchErr == 0)
  val invZeroPrefillAmxWeightsErr = (prefillAmxWeightsErr == 0)

  val invAll = all {
    invMinLayerCapSingleCb,
    invLiveHotZeroHoleFloor,
    invSyncBindPerLayerBounded,
    invBindMatchedAdviseBounded,
    invShannonKMinPositive,
    invColdProbeBatchBounded,
    invSplitIndMaxMissesBounded,
    invZeroPressurePremount,
    invZeroRebalanceThrash,
    invZeroRefineThrash,
    invZeroMissedDefeatReclaim,
    invZeroPressureFillErr,
    invZeroSingleCbFloorDrop,
    invZeroEmptyHoleReclaim,
    invZeroSyncBindOverflow,
    invZeroDoubleReloaderDrift,
    invZeroUnboundAdvise,
    invZeroDirtyFastSkip,
    invZeroShannonKMinErr,
    invZeroColdProbeOverflow,
    invZeroHandoffEnvelopeErr,
    invZeroOverRamSharedChunkErr,
    invZeroOverRamHandoffThrashErr,
    invZeroCoalescedScratchErr,
    invZeroPrefillAmxWeightsErr,
  }
}

module ics_domain_hot_reload_anti_thrash_spec {
  import ics_domain_hot_reload_anti_thrash_base.*
  export ics_domain_hot_reload_anti_thrash_base.*

  action step = baseStep

  run domainHotReloadAntiThrashRun =
    init
      .then(rebalanceWithCooldown)
      .then(discoverNewDomainScope)
      .then(refineOnNewScope)
      .then(premountInramCalmFull)
      .then(boundedReconcileSingleAuth)
      .then(fastSkipCleanSameCut)
      .then(shannonAdaptiveCollapse)
      .then(prefillHandoffFillToCap)
      .then(inramSharedChunkFullBind)
      .then(premountUnderPressure)
      .expect(and {
    (54 <= minLayerCap),
    (54 <= liveHotSlots),
    (syncBindsPerLayer <= 4),
    (adviseIssuedPerLayer <= syncBindsPerLayer),
    (1 <= shannonKMin),
    (coldProbeBatchCap <= 8),
    (splitIndMaxMisses <= 6),
    ((pressureLevel == 0) or (premountFilled == 0)),
    (rebalanceThrashErr == 0),
    (refineThrashErr == 0),
    (missedDefeatReclaimErr == 0),
    (pressureFillErr == 0),
    (singleCbFloorDropErr == 0),
    (emptyHoleReclaimErr == 0),
    (syncBindOverflowErr == 0),
    (doubleReloaderDriftErr == 0),
    (unboundAdviseErr == 0),
    (dirtyFastSkipErr == 0),
    (shannonKMinErr == 0),
    (coldProbeOverflowErr == 0),
    (handoffEnvelopeErr == 0),
    (overRamSharedChunkErr == 0),
    (overRamHandoffThrashErr == 0)
  })
}

module neg1_rebalance_thrash {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackRebalanceWithoutCooldown: bool = all {
    rebalanceThrashErr' = 1,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr,
    pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr,
    dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr,
    coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackRebalanceWithoutCooldown,
  }
}

module neg2_refine_thrash {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackRefineSameScopeNoCooldown: bool = all {
    refineThrashErr' = 1,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr,
    pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr,
    dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr,
    coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackRefineSameScopeNoCooldown,
  }
}

module neg3_missed_defeat_reclaim {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackSkipAscentReclaimWhenFillZero: bool = all {
    missedDefeatReclaimErr' = 1,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr,
    pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr,
    dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr,
    coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackSkipAscentReclaimWhenFillZero,
  }
}

module neg4_pressure_premount {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackFillUnderPressure: bool = all {
    pressureFillErr' = 1,
    pressureLevel' = 1,
    premountFilled' = 16,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin,
    coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, singleCbFloorDropErr' = singleCbFloorDropErr,
    emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr,
    coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackFillUnderPressure,
  }
}

module neg5_single_cb_floor_drop {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackShrinkBelowSingleCbFloor: bool = all {
    singleCbFloorDropErr' = 1,
    minLayerCap' = 40,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, adviseIssuedPerLayer' = adviseIssuedPerLayer,
    shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr,
    pressureFillErr' = pressureFillErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr,
    shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr,
    prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackShrinkBelowSingleCbFloor,
  }
}

module neg6_empty_hole_reclaim {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackBlindReclaimDrainsLiveHot: bool = all {
    emptyHoleReclaimErr' = 1,
    liveHotSlots' = 40,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, syncBindsPerLayer' = syncBindsPerLayer, adviseIssuedPerLayer' = adviseIssuedPerLayer,
    shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr,
    pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr,
    shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr,
    prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackBlindReclaimDrainsLiveHot,
  }
}

module neg7_sync_bind_overflow {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackUnboundedReconcileSyncBinds: bool = all {
    syncBindOverflowErr' = 1,
    syncBindsPerLayer' = 24,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, adviseIssuedPerLayer' = adviseIssuedPerLayer,
    shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr,
    pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr,
    shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr,
    prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackUnboundedReconcileSyncBinds,
  }
}

module neg8_double_reloader_drift {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackDoubleReloaderOwnershipDrift: bool = all {
    doubleReloaderDriftErr' = 1,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr,
    missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, unboundAdviseErr' = unboundAdviseErr,
    dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr,
    coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackDoubleReloaderOwnershipDrift,
  }
}

module neg9_unbound_advise_thrash {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackAdviseUnboundColdExperts: bool = all {
    unboundAdviseErr' = 1,
    syncBindsPerLayer' = 0,
    adviseIssuedPerLayer' = 6,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, shannonKMin' = shannonKMin,
    coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr,
    singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr,
    coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackAdviseUnboundColdExperts,
  }
}

module neg10_dirty_fast_skip_stale {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackFastSkipWithDirtyScope: bool = all {
    dirtyFastSkipErr' = 1,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr,
    missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
    unboundAdviseErr' = unboundAdviseErr, shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr,
    coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackFastSkipWithDirtyScope,
  }
}

module neg11_shannon_kmin_zero {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackDropAllExpertsZeroKMin: bool = all {
    shannonKMinErr' = 1,
    shannonKMin' = 0,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    adviseIssuedPerLayer' = adviseIssuedPerLayer, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr,
    pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr,
    dirtyFastSkipErr' = dirtyFastSkipErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr,
    prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackDropAllExpertsZeroKMin,
  }
}

module neg12_cold_probe_overflow {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackUnboundedColdProbeBatch: bool = all {
    coldProbeOverflowErr' = 1,
    coldProbeBatchCap' = 32,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr,
    pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr,
    dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr,
    prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackUnboundedColdProbeBatch,
  }
}

module neg13_handoff_envelope_overflow {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackHandoffBreachEnvelope: bool = all {
    handoffEnvelopeErr' = 1,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr,
    missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
    unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, overRamSharedChunkErr' = overRamSharedChunkErr, overRamHandoffThrashErr' = overRamHandoffThrashErr,
    coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackHandoffBreachEnvelope,
  }
}

module neg14_overram_shared_chunk {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackSharedChunkOnOverRamModel: bool = all {
    overRamSharedChunkErr' = 1,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr,
    missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
    unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamHandoffThrashErr' = overRamHandoffThrashErr,
    coalescedScratchErr' = coalescedScratchErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackSharedChunkOnOverRamModel,
  }
}

module neg15_overram_handoff_or_rollback_thrash {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackOverRamHandoffAndSplitRollbackThrash: bool = all {
    overRamHandoffThrashErr' = 1,
    splitIndMaxMisses' = 13,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr,
    pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr, unboundAdviseErr' = unboundAdviseErr,
    dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr, coalescedScratchErr' = coalescedScratchErr,
    prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackOverRamHandoffAndSplitRollbackThrash,
  }
}

module neg16_coalesced_scratch_overflow {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackCoalescedDecodeScratchOverflow: bool = all {
    coalescedScratchErr' = 1,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr,
    missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
    unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr,
    overRamHandoffThrashErr' = overRamHandoffThrashErr, prefillAmxWeightsErr' = prefillAmxWeightsErr,
  }

  action step = any {
    baseStep,
    attackCoalescedDecodeScratchOverflow,
  }
}

module neg17_prefill_amx_missing_weights {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackPrefillAmxWithoutUseWeights: bool = all {
    prefillAmxWeightsErr' = 1,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    adviseIssuedPerLayer' = adviseIssuedPerLayer, shannonKMin' = shannonKMin, coldProbeBatchCap' = coldProbeBatchCap, splitIndMaxMisses' = splitIndMaxMisses, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr,
    missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
    unboundAdviseErr' = unboundAdviseErr, dirtyFastSkipErr' = dirtyFastSkipErr, shannonKMinErr' = shannonKMinErr, coldProbeOverflowErr' = coldProbeOverflowErr, handoffEnvelopeErr' = handoffEnvelopeErr, overRamSharedChunkErr' = overRamSharedChunkErr,
    overRamHandoffThrashErr' = overRamHandoffThrashErr, coalescedScratchErr' = coalescedScratchErr,
  }

  action step = any {
    baseStep,
    attackPrefillAmxWithoutUseWeights,
  }
}
