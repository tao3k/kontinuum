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
  var rebalanceThrashErr: int
  var refineThrashErr: int
  var missedDefeatReclaimErr: int
  var pressureFillErr: int
  var singleCbFloorDropErr: int
  var emptyHoleReclaimErr: int
  var syncBindOverflowErr: int
  var doubleReloaderDriftErr: int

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
    rebalanceThrashErr' = 0,
    refineThrashErr' = 0,
    missedDefeatReclaimErr' = 0,
    pressureFillErr' = 0,
    singleCbFloorDropErr' = 0,
    emptyHoleReclaimErr' = 0,
    syncBindOverflowErr' = 0,
    doubleReloaderDriftErr' = 0,
  }

  action rebalanceWithCooldown: bool = all {
    ((rebalanceCount == 0) or (4 <= (turnSeq - lastRebalanceTurn))),
    turnSeq' = (turnSeq + 4),
    lastRebalanceTurn' = (turnSeq + 4),
    rebalanceCount' = (rebalanceCount + 1),
    minLayerCap' = 54,
    obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn, activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr,
    singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
  }

  action discoverNewDomainScope: bool = all {
    (obsScopes < 6),
    turnSeq' = (turnSeq + 1),
    obsScopes' = (obsScopes + 1),
    activeCutDigest' = (activeCutDigest + 1),
    lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr,
    pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
  }

  action refineOnNewScope: bool = all {
    (lastRefinedScopes < obsScopes),
    turnSeq' = (turnSeq + 1),
    lastRefinedScopes' = obsScopes,
    lastRefineTurn' = (turnSeq + 1),
    lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr,
    pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
  }

  action premountInramCalmFull: bool = all {
    (pressureLevel == 0),
    premountFilled' = 56,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, rebalanceThrashErr' = rebalanceThrashErr,
    refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr,
    doubleReloaderDriftErr' = doubleReloaderDriftErr,
  }

  action boundedReconcileSingleAuth: bool = all {
    turnSeq' = (turnSeq + 1),
    syncBindsPerLayer' = 4,
    lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn, activeCutDigest' = activeCutDigest,
    pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr,
    missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
  }

  action premountUnderPressure: bool = all {
    pressureLevel' = 1,
    premountFilled' = 0,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr,
    missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
  }

  action baseStep = any {
    rebalanceWithCooldown,
    discoverNewDomainScope,
    refineOnNewScope,
    premountInramCalmFull,
    boundedReconcileSingleAuth,
    premountUnderPressure,
  }

  val invMinLayerCapSingleCb = (54 <= minLayerCap)
  val invLiveHotZeroHoleFloor = (54 <= liveHotSlots)
  val invSyncBindPerLayerBounded = (syncBindsPerLayer <= 4)
  val invZeroPressurePremount = ((pressureLevel == 0) or (premountFilled == 0))
  val invZeroRebalanceThrash = (rebalanceThrashErr == 0)
  val invZeroRefineThrash = (refineThrashErr == 0)
  val invZeroMissedDefeatReclaim = (missedDefeatReclaimErr == 0)
  val invZeroPressureFillErr = (pressureFillErr == 0)
  val invZeroSingleCbFloorDrop = (singleCbFloorDropErr == 0)
  val invZeroEmptyHoleReclaim = (emptyHoleReclaimErr == 0)
  val invZeroSyncBindOverflow = (syncBindOverflowErr == 0)
  val invZeroDoubleReloaderDrift = (doubleReloaderDriftErr == 0)

  val invAll = all {
    invMinLayerCapSingleCb,
    invLiveHotZeroHoleFloor,
    invSyncBindPerLayerBounded,
    invZeroPressurePremount,
    invZeroRebalanceThrash,
    invZeroRefineThrash,
    invZeroMissedDefeatReclaim,
    invZeroPressureFillErr,
    invZeroSingleCbFloorDrop,
    invZeroEmptyHoleReclaim,
    invZeroSyncBindOverflow,
    invZeroDoubleReloaderDrift,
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
      .then(premountUnderPressure)
      .expect(and {
    (54 <= minLayerCap),
    (54 <= liveHotSlots),
    (syncBindsPerLayer <= 4),
    ((pressureLevel == 0) or (premountFilled == 0)),
    (rebalanceThrashErr == 0),
    (refineThrashErr == 0),
    (missedDefeatReclaimErr == 0),
    (pressureFillErr == 0),
    (singleCbFloorDropErr == 0),
    (emptyHoleReclaimErr == 0),
    (syncBindOverflowErr == 0),
    (doubleReloaderDriftErr == 0)
  })
}

module neg1_rebalance_thrash {
  import ics_domain_hot_reload_anti_thrash_base.*

  action attackRebalanceWithoutCooldown: bool = all {
    rebalanceThrashErr' = 1,
    turnSeq' = turnSeq, lastRebalanceTurn' = lastRebalanceTurn, rebalanceCount' = rebalanceCount, obsScopes' = obsScopes, lastRefinedScopes' = lastRefinedScopes, lastRefineTurn' = lastRefineTurn,
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer,
    refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr,
    doubleReloaderDriftErr' = doubleReloaderDriftErr,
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
    rebalanceThrashErr' = rebalanceThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr,
    doubleReloaderDriftErr' = doubleReloaderDriftErr,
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
    rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr,
    doubleReloaderDriftErr' = doubleReloaderDriftErr,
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
    activeCutDigest' = activeCutDigest, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr,
    missedDefeatReclaimErr' = missedDefeatReclaimErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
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
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, liveHotSlots' = liveHotSlots, syncBindsPerLayer' = syncBindsPerLayer, rebalanceThrashErr' = rebalanceThrashErr,
    refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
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
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, syncBindsPerLayer' = syncBindsPerLayer, rebalanceThrashErr' = rebalanceThrashErr,
    refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, syncBindOverflowErr' = syncBindOverflowErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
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
    activeCutDigest' = activeCutDigest, pressureLevel' = pressureLevel, premountFilled' = premountFilled, minLayerCap' = minLayerCap, liveHotSlots' = liveHotSlots, rebalanceThrashErr' = rebalanceThrashErr,
    refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr, doubleReloaderDriftErr' = doubleReloaderDriftErr,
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
    rebalanceThrashErr' = rebalanceThrashErr, refineThrashErr' = refineThrashErr, missedDefeatReclaimErr' = missedDefeatReclaimErr, pressureFillErr' = pressureFillErr, singleCbFloorDropErr' = singleCbFloorDropErr, emptyHoleReclaimErr' = emptyHoleReclaimErr,
    syncBindOverflowErr' = syncBindOverflowErr,
  }

  action step = any {
    baseStep,
    attackDoubleReloaderOwnershipDrift,
  }
}
