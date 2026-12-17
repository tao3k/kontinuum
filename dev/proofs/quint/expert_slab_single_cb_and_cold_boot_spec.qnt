// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Specification for UMA-Adaptive Expert-Slab Hot-Reload,
// Single-CB Metal 3 Indirect MoE ROI Gating & Cold-Boot Fast-Path Isolation
// (`dev/proofs/quint/expert_slab_single_cb_and_cold_boot_spec.qnt`).

module expert_slab_single_cb_and_cold_boot_spec {

  pure val MONO_MARGIN_MIB: int = 1536
  pure val POOL_MARGIN_MIB: int = 4096
  pure val PREFETCH_MIN_AVAIL_MIB: int = 1024
  pure val MIN_CAP_PCT: int = 25
  pure val MAX_BATCH: int = 16
  pure val PRUNER_OVF_CAP: int = 256
  pure val SYNCED_PRUNER_MIN_CAP: int = 48
  pure val ROI_COOLDOWN_FLOOR: int = 2
  pure val COOLDOWN_WAVES: int = 4
  pure val PROMOTE_CONSEC: int = 2
  pure val ROI_MAX: int = 16
  pure val SHALLOW_SPLIT: int = 4

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def calmHeadroom(availMb: int, swps: int, pres: int, marginMb: int): bool =
    marginMb >= POOL_MARGIN_MIB
      and pres >= 0 and pres < 2
      and swps == 0
      and availMb > marginMb

  pure def prefetchAdmissible(availMb: int, swps: int, pres: int): bool =
    pres >= 0 and pres < 2
      and swps == 0
      and availMb >= PREFETCH_MIN_AVAIL_MIB

  pure def adaptiveBudget(flMb: int, fullMb: int, availMb: int, swps: int, pres: int, marginMb: int, ocExtra: int): int =
    val fl = maxInt(1, flMb)
    val hi = maxInt(fl, fullMb)
    val effM = maxInt(POOL_MARGIN_MIB, marginMb)
    val calm = calmHeadroom(availMb, swps, pres, effM)
    val usable = if (calm) availMb - effM else fl
    val oc = if (calm and usable > fl) minInt(usable, maxInt(usable, fl + maxInt(0, ocExtra))) else fl
    minInt(hi, maxInt(fl, oc))

  pure def specAdmissible(closed: bool, hasRec: bool, cap: int, nExp: int, cd: int): bool =
    not(closed)
      and not(hasRec)
      and nExp > 0
      and cap > 0
      and cd <= 0
      and cap * 100 >= nExp * MIN_CAP_PCT

  pure def gpuHrMassOk(floorQ16: int, resK: int, actK: int, kMin: int, resWQ16: int, totWQ16: int): bool =
    if (floorQ16 >= 65536)
      actK > 0 and resK == actK
    else
      resK >= kMin and resK > 0 and totWQ16 > 0 and resWQ16 * 65536 >= totWQ16 * floorQ16

  pure def unbindOrderSafe(addrZeroed: bool, unbindCalled: bool): bool =
    not(unbindCalled) or addrZeroed

  pure def ticketReapSafe(nDisp: int, callerWaits: bool, zeroCbSent: bool, alreadyReaped: bool): bool =
    (nDisp > 0 or zeroCbSent) and not(callerWaits and alreadyReaped and not(zeroCbSent))

  pure def slabWarmStageAmx(useAmx: bool, slabActive: bool): bool =
    useAmx and not(slabActive)

  pure def slabAllowPruner(slabActive: bool): bool = not(slabActive)
  pure def slabAllowFullWillneed(slabActive: bool): bool = not(slabActive)
  pure def kmslFastPathOk(fullLoaded: bool, baseHit: bool, batchHit: bool): bool =
    not(fullLoaded) and baseHit and batchHit

  pure def batchAdmissible(closed: bool, hasRec: bool, batch: int, cap: int, nExp: int, cd: int): bool =
    batch >= 1 and batch <= MAX_BATCH and specAdmissible(closed, hasRec, cap, nExp, cd)

  pure def b1RoiAdmissible(batch: int, cap: int, nExp: int): bool =
    batch >= 1 and batch <= MAX_BATCH and nExp > 0 and cap * 100 >= nExp * MIN_CAP_PCT

  pure def rowFloorQ16(batch: int, rowIdx: int, flRoot: int, flSpec: int): int =
    if (batch > MAX_BATCH) 65536
    else {
      val raw = if (rowIdx <= 0) flRoot else flSpec
      if (raw >= 65536) 65536 else if (raw <= 39322) 39322 else raw
    }

  pure def topmCutoffOk(floorQ16: int, keptK: int, resK: int, actK: int, kMin: int, keptW: int, totW: int): bool =
    if (floorQ16 >= 65536)
      actK > 0 and keptK == actK and keptW == totW
    else
      keptK >= kMin and keptK > 0 and keptK <= resK and totW > 0 and keptW * 65536 >= totW * floorQ16

  pure def syncedPrunerAdmissible(slabActive: bool, marginSynced: bool, cap: int, availMb: int): bool =
    not(slabActive) or (marginSynced and cap >= SYNCED_PRUNER_MIN_CAP and availMb >= POOL_MARGIN_MIB)

  pure def prunerBoundedOvfCap(batch: int, exactOnly: bool, stoch: bool): int =
    if (batch >= 1 and batch <= 4 and not(exactOnly) and not(stoch)) PRUNER_OVF_CAP else 0

  pure def microSuffixB2Ok(hasMoe: bool, hasRec: bool, hasMtp: bool, capGamma: int, missStreak: int): bool =
    hasMoe and not(hasRec) and not(hasMtp) and capGamma >= 4 and missStreak == 0

  var availMb: int
  var swps: int
  var pgps: int
  var stickySwapMb: int
  var pressure: int
  var marginMb: int
  var um2aFloorMb: int
  var fullMb: int
  var budgetMb: int
  var prefetchOk: bool
  var capPerLayer: int
  var nExperts: int
  var hasRecurrent: bool
  var roiScore: int
  var consecClean: int
  var cooldownLeft: int
  var modeA: bool
  var slabActive: bool
  var amxStagedOnSlab: bool
  var prunerOnSlab: bool
  var fullWillneedOnSlab: bool
  var kmslHits: int
  var fullCodegenLoaded: bool
  var proseDlopenFault: bool
  var staleAddrHazard: bool
  var doubleReapFault: bool
  var lowCapSpecFault: bool
  var swapoutMarginFault: bool
  var restoreXCount: int
  var singleCbHits: int
  var shallowDemotions: int

  action init = all {
    availMb' = 14800,
    swps' = 0,
    pgps' = 0,
    stickySwapMb' = 12047,
    pressure' = 0,
    marginMb' = POOL_MARGIN_MIB,
    um2aFloorMb' = 4901,
    fullMb' = 14400,
    budgetMb' = 10704,
    prefetchOk' = true,
    capPerLayer' = 94,
    nExperts' = 128,
    hasRecurrent' = false,
    roiScore' = 8,
    consecClean' = 0,
    cooldownLeft' = 0,
    modeA' = false,
    slabActive' = true,
    amxStagedOnSlab' = false,
    prunerOnSlab' = false,
    fullWillneedOnSlab' = false,
    kmslHits' = 0,
    fullCodegenLoaded' = false,
    proseDlopenFault' = false,
    staleAddrHazard' = false,
    doubleReapFault' = false,
    lowCapSpecFault' = false,
    swapoutMarginFault' = false,
    restoreXCount' = 0,
    singleCbHits' = 0,
    shallowDemotions' = 0,
  }

  action sampleUmaSafe(av: int, sps: int, pgs: int, stSwp: int, prs: int, reqMargin: int): bool = {
    val effM = maxInt(POOL_MARGIN_MIB, reqMargin)
    val nb = adaptiveBudget(um2aFloorMb, fullMb, av, sps, prs, effM, 2000)
    val pok = prefetchAdmissible(av, sps, prs)
    val ncap = if (nb <= um2aFloorMb) 24 else if (nb >= 10000) 94 else 64
    all {
      availMb' = av,
      swps' = sps,
      pgps' = pgs,
      stickySwapMb' = stSwp,
      pressure' = prs,
      marginMb' = effM,
      um2aFloorMb' = um2aFloorMb,
      fullMb' = fullMb,
      budgetMb' = nb,
      prefetchOk' = pok,
      capPerLayer' = ncap,
      nExperts' = nExperts,
      hasRecurrent' = hasRecurrent,
      roiScore' = roiScore,
      consecClean' = consecClean,
      cooldownLeft' = cooldownLeft,
      modeA' = modeA,
      slabActive' = slabActive,
      amxStagedOnSlab' = amxStagedOnSlab,
      prunerOnSlab' = prunerOnSlab,
      fullWillneedOnSlab' = fullWillneedOnSlab,
      kmslHits' = kmslHits,
      fullCodegenLoaded' = fullCodegenLoaded,
      proseDlopenFault' = proseDlopenFault,
      staleAddrHazard' = staleAddrHazard,
      doubleReapFault' = doubleReapFault,
      lowCapSpecFault' = lowCapSpecFault,
      swapoutMarginFault' = (swapoutMarginFault or (effM < POOL_MARGIN_MIB)),
      restoreXCount' = restoreXCount,
      singleCbHits' = singleCbHits,
      shallowDemotions' = shallowDemotions,
    }
  }

  action singleCbStepSafe(mf: int, isRec: bool): bool = {
    val cdDec = if (cooldownLeft > 0) cooldownLeft - 1 else 0
    val admit = specAdmissible(false, isRec, capPerLayer, nExperts, cooldownLeft)
    val inModeA = consecClean >= PROMOTE_CONSEC
    val isShallow = mf > 0 and (mf - 1) < SHALLOW_SPLIT
    val nextRoi =
      if (not(admit)) roiScore
      else if (inModeA)
        if (mf == 0) minInt(ROI_MAX, roiScore + 2)
        else if (isShallow) roiScore
        else maxInt(0, roiScore - 2)
      else
        if (mf == 0) minInt(ROI_MAX, roiScore + 1)
        else maxInt(0, roiScore - 2)
    val nextCd =
      if (cooldownLeft > 0) cdDec
      else if (not(admit)) 0
      else if (mf == 0 or (inModeA and isShallow)) 0
      else if (nextRoi <= ROI_COOLDOWN_FLOOR) COOLDOWN_WAVES
      else 0
    val nextCc =
      if (not(admit)) consecClean
      else if (mf == 0) consecClean + 1
      else 0
    val restoreInc = if (admit and not(inModeA) and mf != 0) 1 else 0
    val hitInc = if (admit and mf == 0) 1 else 0
    val demInc = if (admit and inModeA and isShallow) 1 else 0
    all {
      availMb' = availMb,
      swps' = swps,
      pgps' = pgps,
      stickySwapMb' = stickySwapMb,
      pressure' = pressure,
      marginMb' = marginMb,
      um2aFloorMb' = um2aFloorMb,
      fullMb' = fullMb,
      budgetMb' = budgetMb,
      prefetchOk' = prefetchOk,
      capPerLayer' = capPerLayer,
      nExperts' = nExperts,
      hasRecurrent' = isRec,
      roiScore' = nextRoi,
      consecClean' = nextCc,
      cooldownLeft' = nextCd,
      modeA' = nextCc >= PROMOTE_CONSEC,
      slabActive' = slabActive,
      amxStagedOnSlab' = amxStagedOnSlab,
      prunerOnSlab' = prunerOnSlab,
      fullWillneedOnSlab' = fullWillneedOnSlab,
      kmslHits' = kmslHits,
      fullCodegenLoaded' = fullCodegenLoaded,
      proseDlopenFault' = proseDlopenFault,
      staleAddrHazard' = staleAddrHazard,
      doubleReapFault' = (doubleReapFault or (admit and not(ticketReapSafe(0, true, true, true)))),
      lowCapSpecFault' = (lowCapSpecFault or (admit and (capPerLayer * 100 < nExperts * MIN_CAP_PCT or isRec))),
      swapoutMarginFault' = swapoutMarginFault,
      restoreXCount' = restoreXCount + restoreInc,
      singleCbHits' = singleCbHits + hitInc,
      shallowDemotions' = shallowDemotions + demInc,
    }
  }

  action warmAndKmslSafe(baseHit: bool, batchHit: bool, useAmx: bool): bool = {
    val useFast = kmslFastPathOk(fullCodegenLoaded, baseHit, batchHit)
    val doAmx = slabWarmStageAmx(useAmx, slabActive)
    val doPrn = slabAllowPruner(slabActive)
    val doWn  = slabAllowFullWillneed(slabActive)
    all {
      availMb' = availMb,
      swps' = swps,
      pgps' = pgps,
      stickySwapMb' = stickySwapMb,
      pressure' = pressure,
      marginMb' = marginMb,
      um2aFloorMb' = um2aFloorMb,
      fullMb' = fullMb,
      budgetMb' = budgetMb,
      prefetchOk' = prefetchOk,
      capPerLayer' = capPerLayer,
      nExperts' = nExperts,
      hasRecurrent' = hasRecurrent,
      roiScore' = roiScore,
      consecClean' = consecClean,
      cooldownLeft' = cooldownLeft,
      modeA' = modeA,
      slabActive' = slabActive,
      amxStagedOnSlab' = (amxStagedOnSlab or (slabActive and doAmx)),
      prunerOnSlab' = (prunerOnSlab or (slabActive and doPrn)),
      fullWillneedOnSlab' = (fullWillneedOnSlab or (slabActive and doWn)),
      kmslHits' = kmslHits + (if (useFast) 1 else 0),
      fullCodegenLoaded' = (fullCodegenLoaded or not(useFast)),
      proseDlopenFault' = proseDlopenFault,
      staleAddrHazard' = staleAddrHazard,
      doubleReapFault' = doubleReapFault,
      lowCapSpecFault' = lowCapSpecFault,
      swapoutMarginFault' = swapoutMarginFault,
      restoreXCount' = restoreXCount,
      singleCbHits' = singleCbHits,
      shallowDemotions' = shallowDemotions,
    }
  }

  action unbindSlotSafe(zeroedFirst: bool): bool = all {
    zeroedFirst,
    availMb' = availMb,
    swps' = swps,
    pgps' = pgps,
    stickySwapMb' = stickySwapMb,
    pressure' = pressure,
    marginMb' = marginMb,
    um2aFloorMb' = um2aFloorMb,
    fullMb' = fullMb,
    budgetMb' = budgetMb,
    prefetchOk' = prefetchOk,
    capPerLayer' = capPerLayer,
    nExperts' = nExperts,
    hasRecurrent' = hasRecurrent,
    roiScore' = roiScore,
    consecClean' = consecClean,
    cooldownLeft' = cooldownLeft,
    modeA' = modeA,
    slabActive' = slabActive,
    amxStagedOnSlab' = amxStagedOnSlab,
    prunerOnSlab' = prunerOnSlab,
    fullWillneedOnSlab' = fullWillneedOnSlab,
    kmslHits' = kmslHits,
    fullCodegenLoaded' = fullCodegenLoaded,
    proseDlopenFault' = proseDlopenFault,
    staleAddrHazard' = (staleAddrHazard or not(unbindOrderSafe(zeroedFirst, true))),
    doubleReapFault' = doubleReapFault,
    lowCapSpecFault' = lowCapSpecFault,
    swapoutMarginFault' = swapoutMarginFault,
    restoreXCount' = restoreXCount,
    singleCbHits' = singleCbHits,
    shallowDemotions' = shallowDemotions,
  }

  action stepSafe = any {
    nondet av = oneOf(Set(2048, 8192, 14800, 22000))
    nondet sps = oneOf(Set(0, 0, 12))
    nondet pgs = oneOf(Set(0, 42, 300))
    nondet stSwp = oneOf(Set(0, 12047))
    nondet prs = oneOf(Set(0, 1, 2))
    nondet reqM = oneOf(Set(2560, 4096, 6144))
    sampleUmaSafe(av, sps, pgs, stSwp, prs, reqM),
    nondet mf = oneOf(Set(0, 0, 2, 11))
    nondet isRec = oneOf(Set(false, false, true))
    singleCbStepSafe(mf, isRec),
    nondet bh = oneOf(Set(true, false))
    nondet ba = oneOf(Set(true, false))
    nondet amx = oneOf(Set(true, false))
    warmAndKmslSafe(bh, ba, amx),
    unbindSlotSafe(true),
  }

  action step = stepSafe

  val invMarginSwapSafe: bool =
    marginMb >= POOL_MARGIN_MIB and not(swapoutMarginFault)

  val invBudgetBounds: bool =
    budgetMb >= um2aFloorMb and budgetMb <= maxInt(um2aFloorMb, fullMb)

  val invPgpsAndStickySwapImmune: bool =
    (pressure < 2 and swps == 0 and availMb >= PREFETCH_MIN_AVAIL_MIB) implies prefetchOk

  val invSingleCbSafe: bool =
    not(lowCapSpecFault) and not(doubleReapFault) and not(staleAddrHazard)
      and roiScore >= 0 and roiScore <= ROI_MAX and cooldownLeft >= 0
      and not(batchAdmissible(false, false, 17, capPerLayer, nExperts, 0))
      and rowFloorQ16(17, 1, 40960, 40960) == 65536
      and not(topmCutoffOk(65536, 7, 8, 8, 3, 60000, 65536))

  val invSlabIsolationSafe: bool =
    not(amxStagedOnSlab) and not(prunerOnSlab) and not(fullWillneedOnSlab) and not(proseDlopenFault)
      and prunerBoundedOvfCap(1, true, false) == 0
      and prunerBoundedOvfCap(1, false, true) == 0
      and prunerBoundedOvfCap(5, false, false) == 0
      and not(syncedPrunerAdmissible(true, false, capPerLayer, availMb))
      and not(microSuffixB2Ok(true, false, false, 4, 1))

  val invAll: bool =
    invMarginSwapSafe and invBudgetBounds and invPgpsAndStickySwapImmune
      and invSingleCbSafe and invSlabIsolationSafe
}
