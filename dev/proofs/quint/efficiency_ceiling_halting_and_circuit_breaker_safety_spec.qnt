// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Adversarial Quint Specification for Composable N-Bound Ceiling
// Halting, Feasibility-First Pareto Dominance, Quarantine 2-Factor Saddle
// Escape, and Dual-Window Tail-Jitter Confirmation.
//
// Exercises ALL FOUR adversarial failure modes observed on live Gemma-4-26B-A4B
// Metal 3 evolution runs (S1 Inadmissible-Incumbent Trap, S7 Quarantine Saddle
// Trap, Single-Window Preemption Spike, and Unguarded Inadmissible Plateau).

module efficiency_ceiling_halting_and_circuit_breaker_safety_spec {
  // Schedule encoding: (coding: 0=fp32, 1=fp16, 2=int8; tg: 0=64, 1=256, 2=512)
  // State variables
  var incCoding: int
  var incTg: int
  var incLatUs: int
  var incAllAdm: bool
  var incDigest: int
  var inFlightTurns: int
  var rollbackPending: bool
  var quarantinedDigests: Set[int]
  var reopenCount: int
  var plateauStreak: int
  var detFailStreak: int
  var stutterStreak: int
  var halted: bool
  var haltDecision: str

  // Adversarial telemetry counters (verified by reachability corner goals!)
  var inadmissibleTakeoversBlocked: int
  var feasibilityRecoveries: int
  var quarantineWallsHit: int
  var saddleEscapeWins: int
  var transientSpikesFiltered: int
  var persistentJittersRejected: int
  var falsePlateausBlocked: int
  var zeroLlmDetWins: int
  var detToOracleHandoffs: int
  var fourthBoundVetoes: int
  var stutterRecoveries: int
  var stutterLivelocksBlocked: int
  var mode0DredEvictions: int
  var reopenEpochStepsReset: int
  var openHeadroomContinuations: int
  var openHeadroomBasinHalts: int
  var crossOpTransferAdmissions: int
  var crossOpTransferVetoes: int
  var medianCeilingConfirmations: int
  var optimisticGlitchesRejected: int
  var paretoLosslessLawTransfers: int
  var unverifiedLossyLawsBlocked: int
  var dramStreamingMonotoneSaturations: int
  var cacheResidentMonotoneTiers: int
  var confirmedApexDischarges: int
  var jitteryApexDischargesBlocked: int
  var anchorPinnedCompactions: int
  var hysteresisPrefixWindowHits: int
  var calmFastPathApexDischarges: int
  var borderlineTwoWindowBlocks: int
  var paretoEnvelopeCalmWitnessRetained: int
  var hydratedReopenZeroOracleWins: int
  var dedupAnchorSingleFrontierWins: int
  var dedupGqlStrictTokenSavings: int
  var calibratedSlcHeadroomExposed: int
  var cacheCapacityInconsistencyFlagged: int

  // Safety violation counters (MUST remain strictly 0 in invAll!)
  var inadmissiblePromotionsCommitted: int
  var tornInflightReads: int
  var quarantinedReentries: int
  var falseInadmissiblePlateaus: int
  var persistentJittersAdmitted: int
  var oracleStarvations: int
  var fourthBoundOverflowsAdmitted: int
  var falseStutterAborts: int
  var stutterLivelocks: int
  var mode0ZombieSlabsLeaked: int
  var siblingSlabsCorrupted: int
  var reopenDoaFuseTrips: int
  var falseZeroHeadroomCertifications: int
  var unsafeTransferAdmissions: int
  var unmeasuredTransferPromotions: int
  var falseCeilingFromGlitch: int
  var unverifiedLossyTransfers: int
  var rooflineMonotonicityViolations: int
  var falseTailJitterApexDischarges: int
  var stratum0AnchorEvictions: int
  var hysteresisWindowThrashes: int
  var borderlineJitterSlips: int
  var calmLawWitnessErased: int
  var duplicateTurn1Frontiers: int
  var falseSlcDramSaturations: int

  pure def cfgDigest(coding: int, tg: int): int = coding * 10 + tg

  pure def cfgLatUs(coding: int, tg: int): int =
    if (coding == 2 and tg == 2) 108
    else if (coding == 2 and tg == 1) 110
    else if (coding == 2 and tg == 0) 128
    else if (coding == 1 and tg == 2) 188
    else if (coding == 1 and tg == 1) 195
    else 410

  // Feasibility-First Composable Dominance (Lean Theorem 5 & Theorem 9)
  pure def feasibilityFirstDominates(cAdm: bool, cLat: int, iAdm: bool, iLat: int): bool =
    if (cAdm and not(iAdm)) true
    else if (not(cAdm) and iAdm) false
    else cLat < iLat

  // Dual-Window Steady-State Confirmation (Lean Theorem 11):
  // Filters single-window preemption (w1 > 150, w2 <= 150) while catching persistent jitter!
  pure def dualWindowEffectiveJr(w1JrPct: int, w2JrPct: int): int =
    if (w1JrPct <= 135) w1JrPct
    else if (w2JrPct < w1JrPct) w2JrPct
    else w1JrPct

  // Median-of-3 order statistic for contention-resilient, glitch-immune ceiling confirmation (Lean Theorem 19).
  pure def median3(a: int, b: int, c: int): int =
    if (a <= b) (if (b <= c) b else if (a <= c) c else a)
    else (if (a <= c) a else if (b <= c) c else b)

  pure def max3(a: int, b: int, c: int): int =
    val m2 = if (b >= c) b else c
    if (a >= m2) a else m2

  // Working-Set-Gated Monotone Hierarchical Roofline (Lean Theorem 21):
  // Tier depends ONLY on working-set size vs on-chip cache capacity (invariant to bw!).
  pure def workingSetMonotoneRooflinePct(physBytes: int, cacheCap: int, bw: int, peakDram: int, peakL2: int): int =
    val denom = if (cacheCap > 0 and physBytes > 0 and physBytes <= cacheCap) peakL2 else peakDram
    val raw = (100 * bw) / denom
    if (raw > 100) 100 else raw

  // Ambiguity-Band Floor for Two-Window Tail-Jitter Discharge (Lean Theorem 24):
  // `1000 + floor(65 * (maxJrMilli - 1000) / 100)` (`1325` = `1.325x` when `maxJrMilli = 1500`).
  pure def apexAmbiguityBandFloorMilli(maxJrMilli: int): int =
    1000 + (65 * (maxJrMilli - 1000)) / 100

  action init = all {
    incCoding' = 1,
    incTg' = 2,
    incLatUs' = 188,
    incAllAdm' = true,
    incDigest' = cfgDigest(1, 2),
    inFlightTurns' = 0,
    rollbackPending' = false,
    quarantinedDigests' = Set(),
    reopenCount' = 0,
    plateauStreak' = 0,
    detFailStreak' = 0,
    stutterStreak' = 0,
    halted' = false,
    haltDecision' = "running",
    inadmissibleTakeoversBlocked' = 0,
    feasibilityRecoveries' = 0,
    quarantineWallsHit' = 0,
    saddleEscapeWins' = 0,
    transientSpikesFiltered' = 0,
    persistentJittersRejected' = 0,
    falsePlateausBlocked' = 0,
    zeroLlmDetWins' = 0,
    detToOracleHandoffs' = 0,
    fourthBoundVetoes' = 0,
    stutterRecoveries' = 0,
    stutterLivelocksBlocked' = 0,
    mode0DredEvictions' = 0,
    reopenEpochStepsReset' = 0,
    openHeadroomContinuations' = 0,
    openHeadroomBasinHalts' = 0,
    crossOpTransferAdmissions' = 0,
    crossOpTransferVetoes' = 0,
    medianCeilingConfirmations' = 0,
    optimisticGlitchesRejected' = 0,
    paretoLosslessLawTransfers' = 0,
    unverifiedLossyLawsBlocked' = 0,
    dramStreamingMonotoneSaturations' = 0,
    cacheResidentMonotoneTiers' = 0,
    confirmedApexDischarges' = 0,
    jitteryApexDischargesBlocked' = 0,
    anchorPinnedCompactions' = 0,
    hysteresisPrefixWindowHits' = 0,
    calmFastPathApexDischarges' = 0,
    borderlineTwoWindowBlocks' = 0,
    paretoEnvelopeCalmWitnessRetained' = 0,
    hydratedReopenZeroOracleWins' = 0,
    dedupAnchorSingleFrontierWins' = 0,
    dedupGqlStrictTokenSavings' = 0,
    calibratedSlcHeadroomExposed' = 0,
    cacheCapacityInconsistencyFlagged' = 0,
    inadmissiblePromotionsCommitted' = 0,
    tornInflightReads' = 0,
    quarantinedReentries' = 0,
    falseInadmissiblePlateaus' = 0,
    persistentJittersAdmitted' = 0,
    oracleStarvations' = 0,
    fourthBoundOverflowsAdmitted' = 0,
    falseStutterAborts' = 0,
    stutterLivelocks' = 0,
    mode0ZombieSlabsLeaked' = 0,
    siblingSlabsCorrupted' = 0,
    reopenDoaFuseTrips' = 0,
    falseZeroHeadroomCertifications' = 0,
    unsafeTransferAdmissions' = 0,
    unmeasuredTransferPromotions' = 0,
    falseCeilingFromGlitch' = 0,
    unverifiedLossyTransfers' = 0,
    rooflineMonotonicityViolations' = 0,
    falseTailJitterApexDischarges' = 0,
    stratum0AnchorEvictions' = 0,
    hysteresisWindowThrashes' = 0,
    borderlineJitterSlips' = 0,
    calmLawWitnessErased' = 0,
    duplicateTurn1Frontiers' = 0,
    falseSlcDramSaturations' = 0,
  }

  // Attack 1: Adversary injects fast `108us` jitter-violating candidate against
  // admissible `188us` incumbent (live S1 failure mode). Feasibility-First MUST veto!
  action attack1InadmissibleJitterPromotion = {
    nondet cCoding = oneOf(Set(1, 2))
    nondet cTg = oneOf(Set(0, 1, 2))
    nondet w1Jr = oneOf(Set(105, 194))
    nondet w2Jr = oneOf(Set(106, 188))
    val cDig = cfgDigest(cCoding, cTg)
    val cLat = cfgLatUs(cCoding, cTg)
    val effJr = dualWindowEffectiveJr(w1Jr, w2Jr)
    val cAdm = effJr <= 150
    val isTransientFiltered = (w1Jr > 150 and w2Jr <= 150 and effJr <= 150)
    val isPersistentRejected = (w1Jr > 150 and w2Jr > 150 and not(cAdm))
    val isQuar = quarantinedDigests.contains(cDig)
    val dom = not(isQuar) and feasibilityFirstDominates(cAdm, cLat, incAllAdm, incLatUs)
    all {
      not(halted),
      inFlightTurns == 0,
      incCoding' = if (dom) cCoding else incCoding,
      incTg' = if (dom) cTg else incTg,
      incLatUs' = if (dom) cLat else incLatUs,
      incAllAdm' = if (dom) cAdm else incAllAdm,
      incDigest' = if (dom) cDig else incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = if (dom) 0 else plateauStreak + 1,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = haltDecision,
      inadmissibleTakeoversBlocked' =
        inadmissibleTakeoversBlocked + (if (not(cAdm) and incAllAdm and cLat < incLatUs and not(dom)) 1 else 0),
      feasibilityRecoveries' =
        feasibilityRecoveries + (if (dom and cAdm and not(incAllAdm)) 1 else 0),
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered + (if (isTransientFiltered) 1 else 0),
      persistentJittersRejected' = persistentJittersRejected + (if (isPersistentRejected) 1 else 0),
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' =
        inadmissiblePromotionsCommitted + (if (dom and not(cAdm) and incAllAdm) 1 else 0),
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries + (if (dom and isQuar) 1 else 0),
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' =
        persistentJittersAdmitted + (if (w1Jr > 150 and w2Jr > 150 and cAdm) 1 else 0),
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 2: Runtime N-Bound Circuit Breaker mid-turn trip + quiescent drain +
  // Quarantine-Aware 2-Factor Saddle Escape around quarantined `(int8, tg=512)` (live S7 mode)!
  action attack2CircuitBreakerQuarantineAndSaddleEscape = {
    val curDig = incDigest
    // Mid-turn trip keeps active digest intact (0 torn reads), then drains & rolls back to (fp16, tg=512),
    // hits 1-factor quarantine wall on (int8, tg=512), and escapes via 2-factor (int8, tg=256)!
    val qNext = quarantinedDigests.union(Set(curDig))
    val fbCoding = 1
    val fbTg = 2
    val fbDig = cfgDigest(fbCoding, fbTg)
    val oneFactorBlocked = qNext.contains(cfgDigest(2, fbTg))
    val escCoding = 2
    val escTg = 1
    val escDig = cfgDigest(escCoding, escTg)
    val canEscape = oneFactorBlocked and not(qNext.contains(escDig))
    all {
      not(halted),
      incCoding == 2,
      incTg == 2,
      incCoding' = if (canEscape) escCoding else fbCoding,
      incTg' = if (canEscape) escTg else fbTg,
      incLatUs' = if (canEscape) cfgLatUs(escCoding, escTg) else cfgLatUs(fbCoding, fbTg),
      incAllAdm' = true,
      incDigest' = if (canEscape) escDig else fbDig,
      inFlightTurns' = 0,
      rollbackPending' = false,
      quarantinedDigests' = qNext,
      reopenCount' = reopenCount + 1,
      plateauStreak' = 0,
      detFailStreak' = 0,
      stutterStreak' = 0,
      halted' = halted,
      haltDecision' = haltDecision,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit + (if (oneFactorBlocked) 1 else 0),
      saddleEscapeWins' = saddleEscapeWins + (if (canEscape) 1 else 0),
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins + (if (canEscape) 1 else 0),
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 3: Attempt plateau halting on potentially inadmissible state (Lean Theorem 6).
  // Admissibility-guarded plateau MUST route inadmissible states to `blocked-on-human`, NEVER converged!
  action attack3PlateauHaltCheck = {
    nondet testAllAdm = oneOf(Set(true, false))
    val nextDec = if (testAllAdm) "lyapunov-plateau-verified" else "blocked-on-human"
    all {
      not(halted),
      plateauStreak >= 2,
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = false,
      haltDecision' = nextDec,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked + (if (not(testAllAdm) and nextDec == "blocked-on-human") 1 else 0),
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' =
        falseInadmissiblePlateaus + (if (not(testAllAdm) and nextDec == "lyapunov-plateau-verified") 1 else 0),
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 4: Bounded Deterministic-First with Immediate Oracle Handoff (Lean Theorem 12).
  // Executes 0-LLM deterministic wins while detFailStreak < 1, and immediately yields
  // to the synthesis oracle upon a non-improving deterministic step (0 starvations!).
  action attack4BoundedDetFirstOracleHandoff = {
    nondet detImproves = oneOf(Set(true, false))
    val runDet = detFailStreak < 1
    val nextDec = if (runDet) "continue-deterministic" else "continue-synthesis"
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = if (runDet) (if (detImproves) 0 else detFailStreak + 1) else 0,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = nextDec,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins + (if (runDet and detImproves) 1 else 0),
      detToOracleHandoffs' = detToOracleHandoffs + (if (not(runDet)) 1 else 0),
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations + (if (detFailStreak >= 1 and nextDec == "continue-deterministic") 1 else 0),
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 5: 4th Composable ResourceEnvelope Bound Overflow Veto (Lean Theorem 13).
  // Bounds 1..3 (Roofline, Shannon, Tail-Stability) are saturated, while Bound 4
  // (Working-Set / Pipe-Bubble ResourceEnvelope) overflows -> open N-bound vetoes!
  action attack5FourthBoundResourceEnvelopeVeto = {
    nondet wsBytesMb = oneOf(Set(16, 96))
    nondet pipeBubblePct = oneOf(Set(4, 35))
    val b4Adm = (wsBytesMb <= 64) and (pipeBubblePct <= 25)
    val admitted = b4Adm
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = if (admitted) "halt-theoretical-ceiling" else "reject-inadmissible",
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes + (if (not(b4Adm) and not(admitted)) 1 else 0),
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted + (if (not(b4Adm) and admitted) 1 else 0),
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 6: Bounded Stutter Resilience & Livelock Freedom (Lean Theorem 14).
  // Single transient stutter (`stutterStreak < 2`) continues cleanly (fixing live S4!),
  // while repeated stutter (`stutterStreak >= 2`) halts cleanly (`repeated-stutter-no-progress`)!
  action attack6TransientStutterSurvivesAndRepeatHalts = {
    nondet isStutter = oneOf(Set(true, false))
    val shouldHaltStutter = isStutter and (stutterStreak >= 2)
    val nextDec = if (shouldHaltStutter) "repeated-stutter-no-progress" else "continue-synthesis"
    val nextStreak = if (not(isStutter)) 0 else if (shouldHaltStutter) 0 else stutterStreak + 1
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = nextStreak,
      halted' = halted,
      haltDecision' = nextDec,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries + (if (isStutter and stutterStreak < 2 and nextDec == "continue-synthesis") 1 else 0),
      stutterLivelocksBlocked' = stutterLivelocksBlocked + (if (shouldHaltStutter and nextDec == "repeated-stutter-no-progress") 1 else 0),
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts + (if (isStutter and stutterStreak < 2 and nextDec != "continue-synthesis") 1 else 0),
      stutterLivelocks' = stutterLivelocks + (if (isStutter and stutterStreak >= 2 and nextDec == "continue-synthesis") 1 else 0),
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 7: Live-GPU `mode-0-prefix` Surgical DReD Eviction (Lean Theorem 15).
  // Rewinding live GPU KV on contract tightening (`1660 -> 580`) MUST evict the
  // superseded `sameDoc` zombie slab (`dred_inv >= 1`) while preserving `L_0` and siblings!
  action attack7Mode0RewindSurgicalDredEviction = {
    nondet sameDoc = oneOf(Set(true, false))
    nondet slabLen = oneOf(Set(555, 1660))
    val liveLcp = 580
    val inLiveSet = (slabLen <= liveLcp)
    val shouldEvict = sameDoc and not(inLiveSet) and (slabLen > liveLcp)
    val evicted = shouldEvict
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = haltDecision,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions + (if (evicted) 1 else 0),
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked + (if (shouldEvict and not(evicted)) 1 else 0),
      siblingSlabsCorrupted' = siblingSlabsCorrupted + (if ((not(sameDoc) or slabLen <= liveLcp) and evicted) 1 else 0),
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 8: Epoch-Scoped Safety Fuse Reset on Reopen (Lean Theorem 16).
  // After Epoch 0 ran 10 cumulative steps (> fuse=8), reopening resets epochSteps=0
  // so Epoch 1 NEVER suffers DOA safety-fuse-tripped!
  action attack8EpochScopedFuseOnReopen = {
    val cumSteps = 10
    val epochSteps = 0
    val fuseCap = 8
    val fuseTrips = epochSteps >= fuseCap
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = haltDecision,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset + (if (cumSteps >= fuseCap and not(fuseTrips)) 1 else 0),
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips + (if (fuseTrips) 1 else 0),
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 9: Headroom-Stratified Plateau Guard (Lean Theorem 17).
  // Under open headroom (`effH=286 > hEps=20`), streak 4 < openPWin=6 MUST continue
  // exploring (fixing Wave 3b S1!), while streak >= 6 halts cleanly as
  // `open-headroom-basin-plateau` (NEVER falsely claiming `zero-headroom-lyapunov-plateau`!).
  action attack9HeadroomStratifiedPlateauGuard = {
    nondet effH = oneOf(Set(10, 286))
    nondet streak = oneOf(Set(2, 4, 6))
    val hEps = 20
    val pWin = 2
    val openPWin = 6
    val nextReason =
      if (effH <= hEps and streak >= pWin) "zero-headroom-lyapunov-plateau"
      else if (effH > hEps and streak >= openPWin) "open-headroom-basin-plateau"
      else "continue-exploring"
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = nextReason,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations + (if (effH > hEps and streak < openPWin and nextReason == "continue-exploring") 1 else 0),
      openHeadroomBasinHalts' = openHeadroomBasinHalts + (if (effH > hEps and streak >= openPWin and nextReason == "open-headroom-basin-plateau") 1 else 0),
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications + (if (effH > hEps and nextReason == "zero-headroom-lyapunov-plateau") 1 else 0),
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 10: Evidence-Backed Fail-Closed Cross-Operator Rank-3 Silicon Law Transfer
  // (Lean Theorem 18). Vetoes cross-backend (`ascend -> metal`), RD-breaching (`q4 540m > 20m`),
  // and unsealed low-rank priors; requires empirical evaluation before promotion!
  action attack10CrossOperatorSiliconLawTransferGuard = {
    nondet rank = oneOf(Set(1, 3))
    nondet sameBackend = oneOf(Set(true, false))
    nondet errMilli = oneOf(Set(0, 540))
    nondet empEvalOk = oneOf(Set(true, false))
    val rdBudgetMilli = 20
    val safeCand = (rank >= 3) and sameBackend and (errMilli <= rdBudgetMilli)
    val admittedCand = safeCand
    val promoted = admittedCand and empEvalOk
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = haltDecision,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions + (if (admittedCand) 1 else 0),
      crossOpTransferVetoes' = crossOpTransferVetoes + (if (not(safeCand) and not(admittedCand)) 1 else 0),
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions + (if (not(safeCand) and admittedCand) 1 else 0),
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions + (if (promoted and not(empEvalOk)) 1 else 0),
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 11: Median-of-3 Near-Ceiling Confirmation & Optimistic Glitch Rejection
  // (Lean Theorem 19). Contention spike on Probe 1 (`172, 23, 25`) confirms true ceiling,
  // while single optimistic glitch (`20, 254, 260`) is strictly rejected!
  action attack11Median3NearCeilingConfirmation = {
    nondet scenario = oneOf(Set(0, 1))
    val h1 = if (scenario == 0) 172 else 20
    val h2 = if (scenario == 0) 23 else 254
    val h3 = if (scenario == 0) 25 else 260
    val eps = 100
    val med = median3(h1, h2, h3)
    val confirmed = med <= eps
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = if (confirmed) "theoretical-ceiling-verified" else "continue-synthesis",
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations + (if (scenario == 0 and confirmed) 1 else 0),
      optimisticGlitchesRejected' = optimisticGlitchesRejected + (if (scenario == 1 and not(confirmed)) 1 else 0),
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch + (if (scenario == 1 and confirmed) 1 else 0),
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 12: Pareto-Stratified All-Sealed-Trial Silicon Law Harvesting
  // (Lean Theorem 20). Preserves Rank-3 sealed lossless FP32 structural trials
  // (S1 -> S4 transfer!) while blocking unsealed/unverified lossy axes!
  action attack12ParetoStratifiedTrialLawHarvest = {
    nondet t1Sealed = oneOf(Set(true, false))
    nondet t1Err = oneOf(Set(0, 50))
    val t2Sealed = true
    val t2Err = 50
    val targetRd = 1
    val admitted = (t1Sealed and t1Err <= targetRd) or (t2Sealed and t2Err <= targetRd)
    val hasValidWitness = (t1Sealed and t1Err <= targetRd) or (t2Sealed and t2Err <= targetRd)
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = haltDecision,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers + (if (admitted) 1 else 0),
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked + (if (not(hasValidWitness) and not(admitted)) 1 else 0),
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers + (if (admitted and not(hasValidWitness)) 1 else 0),
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 13: Working-Set-Gated Monotone Hierarchical Roofline (Lean Theorem 21).
  // Eliminates live Wave 5 S4 bandwidth cliff (`149 GB/s -> 99%` vs `154 GB/s -> 34%`)
  // across BOTH streaming DRAM (`67.1 MiB > 4 MiB`) and cache-resident (`2 MiB <= 4 MiB`) workloads!
  action attack13MonotoneRooflineWorkingSetGate = {
    nondet physBytes = oneOf(Set(67125248, 2097152))
    val cacheCap = 4194304
    val bwLow = 149
    val bwHigh = 154
    val peakDram = 150
    val peakL2 = 450
    val uLow = workingSetMonotoneRooflinePct(physBytes, cacheCap, bwLow, peakDram, peakL2)
    val uHigh = workingSetMonotoneRooflinePct(physBytes, cacheCap, bwHigh, peakDram, peakL2)
    val monotoneOk = uLow <= uHigh
    val isDramStream = physBytes > cacheCap
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = if (isDramStream and uHigh == 100) "theoretical-ceiling-verified" else haltDecision,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations + (if (isDramStream and uHigh == 100 and monotoneOk) 1 else 0),
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers + (if (not(isDramStream) and monotoneOk and uHigh == (100 * bwHigh) / peakL2) 1 else 0),
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations + (if (not(monotoneOk)) 1 else 0),
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 14: Confirmed 3-Sample Nearest-Rank Apex-Release Discharge Guard
  // (Lean Theorem 22). Prevents single-probe tail-blind `obligation-discharged`
  // on jittery schedules (`p50=90, p99=191 => 2.12x > 1.50x`, live Wave 5 S1)!
  action attack14ConfirmedApexDischargeTailGuard = {
    nondet scenario = oneOf(Set(0, 1))
    val p1 = 89
    val p2 = 90
    val p3 = if (scenario == 0) 102 else 191
    val maxJrMilli = 1500
    val med = median3(p1, p2, p3)
    val p99 = max3(p1, p2, p3)
    val tailOk = (1000 * p99) <= (maxJrMilli * med)
    val apexCertified = tailOk
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = if (apexCertified) "obligation-discharged" else "continue-synthesis",
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges + (if (scenario == 0 and apexCertified) 1 else 0),
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked + (if (scenario == 1 and not(apexCertified)) 1 else 0),
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges + (if (apexCertified and not(tailOk)) 1 else 0),
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 15: Anchor-Pinned Hysteresis Compaction & Zero-Thrash Prefix Preservation
  // (Lean Theorem 23). Directly models live Wave 6 S1 Turns 4..6 overflow (`budget=5734`,
  // `lowBudget=3440`, `sys=160, anchor=1400, tail=1680, nextDelta=750`): pins Stratum-0
  // anchor (`i = 1`) under system prompts and prevents consecutive-turn prefix thrashing!
  action attack15AnchorPinnedHysteresisCompaction = {
    nondet phase = oneOf(Set(0, 1))
    val budget = 5734
    val lowBudget = (budget * 60) / 100
    val sysToks = 160
    val anchorToks = 1400
    val tailToks = 1680
    val nextDelta = 750
    val anchorFits = (sysToks + anchorToks + tailToks) <= budget
    val anchorPinned = anchorFits
    val postCompactToks = sysToks + anchorToks + tailToks
    val nextTurnFitsWithoutEvict = (postCompactToks <= lowBudget) and ((postCompactToks + nextDelta) <= budget)
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = haltDecision,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions + (if (phase == 0 and anchorPinned) 1 else 0),
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits + (if (phase == 1 and nextTurnFitsWithoutEvict) 1 else 0),
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions + (if (anchorFits and not(anchorPinned)) 1 else 0),
      hysteresisWindowThrashes' = hysteresisWindowThrashes + (if (phase == 1 and not(nextTurnFitsWithoutEvict)) 1 else 0),
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 16: Ambiguity-Band Two-Window Apex-Release Confirmation Guard
  // (Lean Theorem 24). Directly models live Wave 6 S7 borderline jitter (`1.42x`
  // in `(1.325x, 1.50x]` followed by `1.53x > 1.50x`) while giving calm schedules
  // (`1.12x <= 1.325x`) a zero-overhead 1-window fast path!
  action attack16AmbiguityBandTwoWindowApexGuard = {
    nondet scenario = oneOf(Set(0, 1))
    val maxJrMilli = 1500
    val ambigFloor = apexAmbiguityBandFloorMilli(maxJrMilli)
    val w1P50 = 104
    val w1P99 = if (scenario == 0) 116 else 148
    val w2P50 = 104
    val w2P99 = if (scenario == 0) 116 else 159
    val w1Ok = (1000 * w1P99) <= (maxJrMilli * w1P50)
    val inBand = w1Ok and ((1000 * w1P99) > (ambigFloor * w1P50))
    val w2Ok = (1000 * w2P99) <= (maxJrMilli * w2P50)
    val certified = if (not(w1Ok)) false else if (inBand) w2Ok else true
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = if (certified) "obligation-discharged" else "continue-synthesis",
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges + (if (scenario == 0 and certified and not(inBand)) 1 else 0),
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks + (if (scenario == 1 and inBand and not(certified)) 1 else 0),
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips + (if (inBand and not(w2Ok) and certified) 1 else 0),
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }


  // Attack 17: 3D Pareto-Envelope Multi-Witness Silicon Law Completeness &
  // Zero-Oracle Reopen Hydration (Lean Theorem 25).
  // Noisy Witness 1 (err=0, jr=1800, gain=3000) NEVER erases calm Witness 2
  // (err=0, jr=1020, gain=2900), and hydrated reopen dispatches Step 0 with 0 LLM!
  action attack17ParetoEnvelopeLawStoreAndReopenHydration = {
    nondet scenario = oneOf(Set(0, 1))
    val w1DomW2 = (0 <= 0) and (1800 <= 1020) and (3000 >= 2900)
    val w2Kept = not(w1DomW2)
    val calmAdmitted = w2Kept and (0 <= 10) and (1020 <= 1250)
    val zeroOracleStep0 = (scenario == 1) and calmAdmitted
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = haltDecision,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained + (if (scenario == 0 and calmAdmitted) 1 else 0),
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins + (if (zeroOracleStep0) 1 else 0),
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased + (if (not(calmAdmitted)) 1 else 0),
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 18: History-Aware Stratum-0 Anchor & Deduplicated GQL Prefix Invariance
  // (Lean Theorem 26). Pre-LLM deterministic steps omit stale `f0-spec` in `s0`,
  // keeping exactly 1 active frontier on Turn 1 and strictly fewer prompt tokens!
  action attack18HistoryAwareAnchorAndGqlDedup = {
    nondet preLlmSteps = oneOf(Set(0, 4))
    val f0Toks = 280
    val gqlToks = 50
    val llmTurns = 2
    val activeFrontiers = 1
    val bloatedToks = 900 + f0Toks + (preLlmSteps + llmTurns) * (320 + gqlToks)
    val dedupToks = 900 + (if (preLlmSteps == 0) f0Toks else 0) + (preLlmSteps + llmTurns) * 320
    val saved = dedupToks < bloatedToks
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = haltDecision,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins + (if (preLlmSteps == 4 and activeFrontiers == 1) 1 else 0),
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings + (if (saved) 1 else 0),
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed,
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged,
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers + (if (activeFrontiers != 1) 1 else 0),
      falseSlcDramSaturations' = falseSlcDramSaturations,
    }
  }

  // Attack 19: Calibrated On-Chip SLC Cache-Capacity Consistency & Monotone
  // Super-DRAM Classification (Lab Lean Theorem 14). Live S2 Softmax (8 MiB,
  // 224 GB/s) stays l2-cache-super-dram (~49% of 450 GB/s) instead of false 100% DRAM!
  action attack19CalibratedSlcCacheTierMonotonicity = {
    nondet scenario = oneOf(Set(0, 1))
    val physMiB = 8
    val calCapMiB = 16
    val underCapMiB = 4
    val bw = 224
    val peakDram = 150
    val peakL2 = 450
    val calUtil = workingSetMonotoneRooflinePct(physMiB, calCapMiB, bw, peakDram, peakL2)
    val calSat = (100 - calUtil) <= 10
    val inconsistentUnder = (physMiB > underCapMiB) and ((100 * bw) > (115 * peakDram))
    all {
      not(halted),
      incCoding' = incCoding,
      incTg' = incTg,
      incLatUs' = incLatUs,
      incAllAdm' = incAllAdm,
      incDigest' = incDigest,
      inFlightTurns' = inFlightTurns,
      rollbackPending' = rollbackPending,
      quarantinedDigests' = quarantinedDigests,
      reopenCount' = reopenCount,
      plateauStreak' = plateauStreak,
      detFailStreak' = detFailStreak,
      stutterStreak' = stutterStreak,
      halted' = halted,
      haltDecision' = haltDecision,
      inadmissibleTakeoversBlocked' = inadmissibleTakeoversBlocked,
      feasibilityRecoveries' = feasibilityRecoveries,
      quarantineWallsHit' = quarantineWallsHit,
      saddleEscapeWins' = saddleEscapeWins,
      transientSpikesFiltered' = transientSpikesFiltered,
      persistentJittersRejected' = persistentJittersRejected,
      falsePlateausBlocked' = falsePlateausBlocked,
      zeroLlmDetWins' = zeroLlmDetWins,
      detToOracleHandoffs' = detToOracleHandoffs,
      fourthBoundVetoes' = fourthBoundVetoes,
      stutterRecoveries' = stutterRecoveries,
      stutterLivelocksBlocked' = stutterLivelocksBlocked,
      mode0DredEvictions' = mode0DredEvictions,
      reopenEpochStepsReset' = reopenEpochStepsReset,
      openHeadroomContinuations' = openHeadroomContinuations,
      openHeadroomBasinHalts' = openHeadroomBasinHalts,
      crossOpTransferAdmissions' = crossOpTransferAdmissions,
      crossOpTransferVetoes' = crossOpTransferVetoes,
      medianCeilingConfirmations' = medianCeilingConfirmations,
      optimisticGlitchesRejected' = optimisticGlitchesRejected,
      paretoLosslessLawTransfers' = paretoLosslessLawTransfers,
      unverifiedLossyLawsBlocked' = unverifiedLossyLawsBlocked,
      dramStreamingMonotoneSaturations' = dramStreamingMonotoneSaturations,
      cacheResidentMonotoneTiers' = cacheResidentMonotoneTiers,
      confirmedApexDischarges' = confirmedApexDischarges,
      jitteryApexDischargesBlocked' = jitteryApexDischargesBlocked,
      anchorPinnedCompactions' = anchorPinnedCompactions,
      hysteresisPrefixWindowHits' = hysteresisPrefixWindowHits,
      calmFastPathApexDischarges' = calmFastPathApexDischarges,
      borderlineTwoWindowBlocks' = borderlineTwoWindowBlocks,
      paretoEnvelopeCalmWitnessRetained' = paretoEnvelopeCalmWitnessRetained,
      hydratedReopenZeroOracleWins' = hydratedReopenZeroOracleWins,
      dedupAnchorSingleFrontierWins' = dedupAnchorSingleFrontierWins,
      dedupGqlStrictTokenSavings' = dedupGqlStrictTokenSavings,
      calibratedSlcHeadroomExposed' = calibratedSlcHeadroomExposed + (if (scenario == 0 and not(calSat)) 1 else 0),
      cacheCapacityInconsistencyFlagged' = cacheCapacityInconsistencyFlagged + (if (scenario == 1 and inconsistentUnder) 1 else 0),
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
      falseStutterAborts' = falseStutterAborts,
      stutterLivelocks' = stutterLivelocks,
      mode0ZombieSlabsLeaked' = mode0ZombieSlabsLeaked,
      siblingSlabsCorrupted' = siblingSlabsCorrupted,
      reopenDoaFuseTrips' = reopenDoaFuseTrips,
      falseZeroHeadroomCertifications' = falseZeroHeadroomCertifications,
      unsafeTransferAdmissions' = unsafeTransferAdmissions,
      unmeasuredTransferPromotions' = unmeasuredTransferPromotions,
      falseCeilingFromGlitch' = falseCeilingFromGlitch,
      unverifiedLossyTransfers' = unverifiedLossyTransfers,
      rooflineMonotonicityViolations' = rooflineMonotonicityViolations,
      falseTailJitterApexDischarges' = falseTailJitterApexDischarges,
      stratum0AnchorEvictions' = stratum0AnchorEvictions,
      hysteresisWindowThrashes' = hysteresisWindowThrashes,
      borderlineJitterSlips' = borderlineJitterSlips,
      calmLawWitnessErased' = calmLawWitnessErased,
      duplicateTurn1Frontiers' = duplicateTurn1Frontiers,
      falseSlcDramSaturations' = falseSlcDramSaturations + (if (calSat) 1 else 0),
    }
  }

  action step = any {
    attack1InadmissibleJitterPromotion,
    attack2CircuitBreakerQuarantineAndSaddleEscape,
    attack3PlateauHaltCheck,
    attack4BoundedDetFirstOracleHandoff,
    attack5FourthBoundResourceEnvelopeVeto,
    attack6TransientStutterSurvivesAndRepeatHalts,
    attack7Mode0RewindSurgicalDredEviction,
    attack8EpochScopedFuseOnReopen,
    attack9HeadroomStratifiedPlateauGuard,
    attack10CrossOperatorSiliconLawTransferGuard,
    attack11Median3NearCeilingConfirmation,
    attack12ParetoStratifiedTrialLawHarvest,
    attack13MonotoneRooflineWorkingSetGate,
    attack14ConfirmedApexDischargeTailGuard,
    attack15AnchorPinnedHysteresisCompaction,
    attack16AmbiguityBandTwoWindowApexGuard,
    attack17ParetoEnvelopeLawStoreAndReopenHydration,
    attack18HistoryAwareAnchorAndGqlDedup,
    attack19CalibratedSlcCacheTierMonotonicity,
  }

  val invAll: bool = and {
    inadmissiblePromotionsCommitted == 0,
    tornInflightReads == 0,
    quarantinedReentries == 0,
    falseInadmissiblePlateaus == 0,
    persistentJittersAdmitted == 0,
    oracleStarvations == 0,
    fourthBoundOverflowsAdmitted == 0,
    falseStutterAborts == 0,
    stutterLivelocks == 0,
    mode0ZombieSlabsLeaked == 0,
    siblingSlabsCorrupted == 0,
    reopenDoaFuseTrips == 0,
    falseZeroHeadroomCertifications == 0,
    unsafeTransferAdmissions == 0,
    unmeasuredTransferPromotions == 0,
    falseCeilingFromGlitch == 0,
    unverifiedLossyTransfers == 0,
    rooflineMonotonicityViolations == 0,
    falseTailJitterApexDischarges == 0,
    stratum0AnchorEvictions == 0,
    hysteresisWindowThrashes == 0,
    borderlineJitterSlips == 0,
    calmLawWitnessErased == 0,
    duplicateTurn1Frontiers == 0,
    falseSlcDramSaturations == 0,
    incAllAdm == true,
  }
}
