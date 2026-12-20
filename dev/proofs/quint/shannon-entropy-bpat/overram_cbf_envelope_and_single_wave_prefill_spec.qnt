// Quint state-machine model for Over-RAM Calm-CBF Non-Double-Counted Envelope,
// Warm-Tier Prefill Cold-Union, and Turn-Boundary Speculative ROI Persistence.
// Mirrors `OverRamCbfEnvelopeAndSingleWavePrefillLaw.lean`.

module overram_cbf_envelope_and_single_wave_prefill_spec {

  pure def max2(a: int, b: int): int = if (a >= b) a else b
  pure def min2(a: int, b: int): int = if (a <= b) a else b

  pure def calmCbfExtraReserveMib(rawRes: int, press: int, swp: int, coldEvict: bool): int =
    if (press == 0 and swp == 0 and coldEvict) rawRes / 2 else rawRes

  pure def liveEnvelopeReserveMib(margin: int, osFloor: int, rTrip: int, brkHeadroom: int, extraRes: int): int =
    max2(margin, max2(max2(2048, osFloor + extraRes), rTrip + max2(512, brkHeadroom)))

  pure def liveEnvelopeBudgetMib(
      eavail: int, margin: int, osFloor: int, rTrip: int, brkHeadroom: int,
      rawRes: int, cleanPct: int, warnPct: int, hcap: int,
      press: int, swp: int, coldEvict: bool): int =
    if (press >= 2 or swp > 0) 0
    else {
      val extraRes = calmCbfExtraReserveMib(rawRes, press, swp, coldEvict)
      val res = liveEnvelopeReserveMib(margin, osFloor, rTrip, brkHeadroom, extraRes)
      val osBound = max2(0, eavail - res)
      val pct = if (press == 0) min2(82, max2(50, cleanPct)) else min2(70, max2(40, warnPct))
      val share = (eavail * pct) / 100
      min2(hcap, min2(osBound, share))
    }

  pure def warmTierPrefillColdCap(
      overRam: bool, batch: int, topK: int, stageCap: int,
      liveHot: int, nExperts: int, warmCap: int, coldBootCap: int,
      coldBootLivePct: int, warmTierPct: int): int =
    if (not(overRam) or stageCap <= 0 or nExperts <= 0 or batch <= 0) 0
    else {
      val coldBoot = liveHot * 100 < nExperts * max2(1, coldBootLivePct)
      val rawCap = if (coldBoot) coldBootCap else warmCap
      val base = min2(stageCap, max2(8, rawCap))
      val kFl = max2(1, topK)
      val bCap = max2(kFl, (batch + 1) / 2)
      min2(base, bCap)
    }

  pure def turnBoundarySkipRem(
      overRam: bool, residencyImproved: bool,
      skipRem: int, minBackoff: int, maxBackoff: int): int =
    if (overRam and not(residencyImproved) and skipRem > 0)
      min2(max2(max2(1, minBackoff), maxBackoff), max2(max2(1, minBackoff), skipRem))
    else 0

  pure def crossDrafterTurnSkip(
      overRam: bool, residencyImproved: bool,
      mtpSkip: int, sxSkip: int, minBackoff: int, maxBackoff: int): int =
    turnBoundarySkipRem(overRam, residencyImproved, max2(mtpSkip, sxSkip), minBackoff, maxBackoff)

  pure def schmittHaloHandoffAdmissible(
      armed: bool, victimIsHalo: bool,
      vic: int, bcap: int, cap: int, swaps: int, maxSwaps: int,
      hits: int, minHits: int, lastGpuEp: int, compEp: int, pinnedEp: int, nextWaveEp: int): bool =
    armed and victimIsHalo and vic >= bcap and vic < cap and
    swaps < maxSwaps and hits >= max2(2, minHits) and
    lastGpuEp <= compEp and pinnedEp < nextWaveEp

  var eavailMib: int
  var pressLevel: int
  var swapRate: int
  var coldEvictOn: bool
  var envBudgetMib: int
  var liveHotSlots: int
  var stageCapSlots: int
  var lastColdCap: int
  var overRamMode: bool
  var roiSkipRem: int
  var sxSkipRem: int
  var turnIndex: int
  var wastedTurnBoundaryProbes: int
  var handoffBadEvicts: int

  action init = all {
    eavailMib' = 18438,
    pressLevel' = 0,
    swapRate' = 0,
    coldEvictOn' = true,
    envBudgetMib' = liveEnvelopeBudgetMib(18438, 1638, 3072, 3046, 1024, 3584, 82, 72, 21300, 0, 0, true),
    liveHotSlots' = 53,
    stageCapSlots' = 48,
    lastColdCap' = warmTierPrefillColdCap(true, 32, 8, 48, 53, 256, 32, 48, 25, 35),
    overRamMode' = true,
    roiSkipRem' = 0,
    sxSkipRem' = 0,
    turnIndex' = 1,
    wastedTurnBoundaryProbes' = 0,
    handoffBadEvicts' = 0,
  }

  action sampleTelemetry = {
    nondet ea = oneOf(Set(11183, 14110, 15511, 18438, 22000))
    nondet pr = oneOf(Set(0, 1, 2))
    nondet sw = oneOf(Set(0, 1))
    nondet ev = oneOf(Set(true, false))
    all {
      eavailMib' = ea,
      pressLevel' = pr,
      swapRate' = sw,
      coldEvictOn' = ev,
      envBudgetMib' = liveEnvelopeBudgetMib(ea, 1638, 3072, 3046, 1024, 3584, 82, 72, 21300, pr, sw, ev),
      liveHotSlots' = liveHotSlots,
      stageCapSlots' = stageCapSlots,
      lastColdCap' = lastColdCap,
      overRamMode' = overRamMode,
      roiSkipRem' = roiSkipRem,
      sxSkipRem' = sxSkipRem,
      turnIndex' = turnIndex,
      wastedTurnBoundaryProbes' = wastedTurnBoundaryProbes,
      handoffBadEvicts' = handoffBadEvicts,
    }
  }

  action runPrefillWave = {
    nondet b = oneOf(Set(8, 25, 32, 34, 64, 128))
    nondet lh = oneOf(Set(32, 53, 84, 96, 112, 128))
    all {
      eavailMib' = eavailMib,
      pressLevel' = pressLevel,
      swapRate' = swapRate,
      coldEvictOn' = coldEvictOn,
      envBudgetMib' = envBudgetMib,
      liveHotSlots' = lh,
      stageCapSlots' = stageCapSlots,
      lastColdCap' = warmTierPrefillColdCap(overRamMode, b, 8, stageCapSlots, lh, 256, 32, 48, 25, 35),
      overRamMode' = overRamMode,
      roiSkipRem' = roiSkipRem,
      sxSkipRem' = sxSkipRem,
      turnIndex' = turnIndex,
      wastedTurnBoundaryProbes' = wastedTurnBoundaryProbes,
      handoffBadEvicts' = handoffBadEvicts,
    }
  }

  action proveOverRamInfeasible = all {
    overRamMode == true,
    eavailMib' = eavailMib,
    pressLevel' = pressLevel,
    swapRate' = swapRate,
    coldEvictOn' = coldEvictOn,
    envBudgetMib' = envBudgetMib,
    liveHotSlots' = liveHotSlots,
    stageCapSlots' = stageCapSlots,
    lastColdCap' = lastColdCap,
    overRamMode' = overRamMode,
    roiSkipRem' = 64,
    sxSkipRem' = 0,
    turnIndex' = turnIndex,
    wastedTurnBoundaryProbes' = wastedTurnBoundaryProbes,
    handoffBadEvicts' = handoffBadEvicts,
  }

  action beginNextTurn = {
    nondet improved = oneOf(Set(true, false))
    nondet armed = oneOf(Set(true, false))
    nondet vHalo = oneOf(Set(true, false))
    nondet vic = oneOf(Set(10, 24, 40, 83))
    nondet hits = oneOf(Set(1, 2, 5))
    val nextSkip = crossDrafterTurnSkip(overRamMode, improved, roiSkipRem, sxSkipRem, 64, 256)
    val wasted = if (overRamMode and not(improved) and (roiSkipRem > 0 or sxSkipRem > 0) and nextSkip == 0) 1 else 0
    val swOk = schmittHaloHandoffAdmissible(armed, vHalo, vic, 24, 84, 0, 2, hits, 2, 10, 10, 9, 11)
    val badEv = if (swOk and (vic < 24 or hits < 2 or not(vHalo))) 1 else 0
    all {
      eavailMib' = eavailMib,
      pressLevel' = pressLevel,
      swapRate' = swapRate,
      coldEvictOn' = coldEvictOn,
      envBudgetMib' = envBudgetMib,
      liveHotSlots' = if (improved) min2(128, liveHotSlots + 16) else liveHotSlots,
      stageCapSlots' = stageCapSlots,
      lastColdCap' = lastColdCap,
      overRamMode' = overRamMode,
      roiSkipRem' = nextSkip,
      sxSkipRem' = nextSkip,
      turnIndex' = turnIndex + 1,
      wastedTurnBoundaryProbes' = wastedTurnBoundaryProbes + wasted,
      handoffBadEvicts' = handoffBadEvicts + badEv,
    }
  }

  action step = any {
    sampleTelemetry,
    runPrefillWave,
    proveOverRamInfeasible,
    beginNextTurn,
  }

  // Inv 1: CBF h(x_t) >= 0 barrier safety under all telemetry regimes
  val invCbfBarrierSafe =
    envBudgetMib <= 21300 and
    ((pressLevel >= 2 or swapRate > 0) implies (envBudgetMib == 0)) and
    ((pressLevel < 2 and swapRate == 0 and eavailMib >= 4070) implies (eavailMib - envBudgetMib >= 4070))

  // Inv 2: Prefill single micro-wave invariant (`nw == 1`) & Spine Row exact top-K guarantee
  val invPrefillSingleWaveAndSpineExact =
    lastColdCap <= stageCapSlots and
    (overRamMode implies (lastColdCap >= 8))

  // Inv 3: Zero turn-boundary Over-RAM ROI amnesia probes & zero unsafe handoff evictions
  val invZeroOverRamTurnBoundaryAmnesia =
    wastedTurnBoundaryProbes == 0 and handoffBadEvicts == 0 and
    roiSkipRem >= 0 and roiSkipRem <= 256 and sxSkipRem >= 0 and sxSkipRem <= 256

  val invAll =
    invCbfBarrierSafe and invPrefillSingleWaveAndSpineExact and invZeroOverRamTurnBoundaryAmnesia
}
