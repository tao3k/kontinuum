// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Reusable Pure Math & Typed Record Library for Composable N-Bound Efficiency
// Ceiling, Epistemic Halting, and Circuit-Breaker Safety (`epistemic_halt_calculus_lib.qnt`).
// Eliminates copy-paste boilerplate across adversarial Quint actions via typed
// records (`LoopCore`, `AdversarialTelemetry`, `SafetyViolations`) and shared
// pure functions aligned 1-to-1 with Lean 4 Theorems 1-28.

module epistemic_halt_calculus_lib {
  type LoopCore = {
    incCoding: int,
    incTg: int,
    incLatUs: int,
    incAllAdm: bool,
    incDigest: int,
    inFlightTurns: int,
    rollbackPending: bool,
    quarantinedDigests: Set[int],
    reopenCount: int,
    plateauStreak: int,
    detFailStreak: int,
    stutterStreak: int,
    halted: bool,
    haltDecision: str,
  }

  type AdversarialTelemetry = {
    inadmissibleTakeoversBlocked: int,
    feasibilityRecoveries: int,
    quarantineWallsHit: int,
    saddleEscapeWins: int,
    transientSpikesFiltered: int,
    persistentJittersRejected: int,
    falsePlateausBlocked: int,
    zeroLlmDetWins: int,
    detToOracleHandoffs: int,
    fourthBoundVetoes: int,
    stutterRecoveries: int,
    stutterLivelocksBlocked: int,
    mode0DredEvictions: int,
    reopenEpochStepsReset: int,
    openHeadroomContinuations: int,
    openHeadroomBasinHalts: int,
    crossOpTransferAdmissions: int,
    crossOpTransferVetoes: int,
    medianCeilingConfirmations: int,
    optimisticGlitchesRejected: int,
    paretoLosslessLawTransfers: int,
    unverifiedLossyLawsBlocked: int,
    dramStreamingMonotoneSaturations: int,
    cacheResidentMonotoneTiers: int,
    confirmedApexDischarges: int,
    jitteryApexDischargesBlocked: int,
    anchorPinnedCompactions: int,
    hysteresisPrefixWindowHits: int,
    calmFastPathApexDischarges: int,
    borderlineTwoWindowBlocks: int,
    paretoEnvelopeCalmWitnessRetained: int,
    hydratedReopenZeroOracleWins: int,
    dedupAnchorSingleFrontierWins: int,
    dedupGqlStrictTokenSavings: int,
    calibratedSlcHeadroomExposed: int,
    cacheCapacityInconsistencyFlagged: int,
    targetInfeasibilityCertified: int,
    disjunctiveOrSlaPreserved: int,
    telescopingBasinHalts: int,
    compoundClimbsPreserved: int,
    zeroCostDetPreservedOverVoi: int,
    voiDominatedHalts: int,
    median3BaselineSpikeFiltered: int,
    causalFactorConeInfeasibleHalts: int,
    causalFactorConeShannonLeapsPreserved: int,
    detSubBasinConsecutiveYields: int,
    unsaturatedAxisAdvances: int,
    rdTabooPreservedOnPromotion: int,
    rdTabooRetractedOnConstraintRev: int,
    informativeRdCutZeroLlmBackoffs: int,
    unprobedStructuralConeDeferrals: int,
    baselineDowngradeEscapesBlocked: int,
    boundaryCutPlateauPreserved: int,
    monotoneShannonDowngradesBlocked: int,
    conservationFrontierPrunes: int,
    baselineGhostConeShrinkages: int,
    multiMetricAmbiguityCatches: int,
    quarantinePuncturedEscapes: int,
    compositeFirstFrontierWins: int,
    inadmissibleTransferHijacksBlocked: int,
    boundaryCutStutterImmunities: int,
    tabooFreeAnchorBackoffRepairs: int,
    bottleneckAlignedTransferWins: int,
    empiricalFactorConeAdjustments: int,
    safeMultiEpochFallbacks: int,
    cleanAnchorDominanceWins: int,
    hwQuarantineSurvivalsAndRdUnlocks: int,
    evidenceRankMonotoneLawProtections: int,
    quarantineLawRevocationsIsolated: int,
    jointRdTailRevDemotions: int,
    multiAnchorCascadeLivenessWins: int,
    envelopeCalmAnchorAndTransferWins: int,
    filteredParetoGhostNonEclipseWins: int,
    hysteresisTranscriptFoldingWins: int,
    envelopeHarvestAndGainRankedTransferWins: int,
    filteredFactorConeGhostImmunityWins: int,
    toggleIndependentAdmAndTailRecoveryWins: int,
    fourBoundEnvelopeClosureWins: int,
    confirmedLedgerSyncAndCacheWins: int,
    multiEpochLedgerAndSealIsolationWins: int,
    proofCarryingProvenanceChainWins: int,
    confounderFreeFactorAndContextConeWins: int,
    paretoLyapunovAndCalibratedVoiWins: int,
  }

  type SafetyViolations = {
    inadmissiblePromotionsCommitted: int,
    tornInflightReads: int,
    quarantinedReentries: int,
    falseInadmissiblePlateaus: int,
    persistentJittersAdmitted: int,
    oracleStarvations: int,
    fourthBoundOverflowsAdmitted: int,
    falseStutterAborts: int,
    stutterLivelocks: int,
    mode0ZombieSlabsLeaked: int,
    siblingSlabsCorrupted: int,
    reopenDoaFuseTrips: int,
    falseZeroHeadroomCertifications: int,
    unsafeTransferAdmissions: int,
    unmeasuredTransferPromotions: int,
    falseCeilingFromGlitch: int,
    unverifiedLossyTransfers: int,
    rooflineMonotonicityViolations: int,
    falseTailJitterApexDischarges: int,
    stratum0AnchorEvictions: int,
    hysteresisWindowThrashes: int,
    borderlineJitterSlips: int,
    calmLawWitnessErased: int,
    duplicateTurn1Frontiers: int,
    falseSlcDramSaturations: int,
    falseInfeasibilityDeclarations: int,
    inadmissibleInfeasibilityHalts: int,
    noisyBasinFuseLivelocks: int,
    zeroCostDetBlockedByVoi: int,
    baselineSpikeCorruptedInfeasibility: int,
    synergyBlindFalseFactorConeRefutations: int,
    detSubBasinOracleStarvations: int,
    rdTabooLostOnPromotion: int,
    staleRdTabooSurvivedConstraintRev: int,
    prematureUnprobedStructuralConeHalts: int,
    baselineDowngradeHijackedEscape: int,
    boundaryCutFalsePlateauHalts: int,
    nonMonotoneShannonDowngradesAdmitted: int,
    conservationFrontierDowngradesAdmitted: int,
    baselineGhostConeInflations: int,
    borderlineThroughputSlips: int,
    distantQuarantineEscapeMisses: int,
    frontierPriorityInversions: int,
    inadmissibleTransferHijacksAdmitted: int,
    boundaryCutFalseStutterAborts: int,
    tabooContaminatedAnchorEscapes: int,
    nonShannonTransferPreemptions: int,
    empiricalConeSensitivityViolations: int,
    unsafeFallbackResurrections: int,
    tabooAnchorShadowingViolations: int,
    hwQuarantineResurrectionsOnRelax: int,
    unsealedPoisonLawErasures: int,
    revokedQuarantineLawLeaks: int,
    jitteryIncumbentRevBypasses: int,
    exhaustedPrimaryAnchorStarvations: int,
    jitterBlindAnchorOrTransferLeaks: int,
    paretoGhostEclipseViolations: int,
    transcriptUnboundedOrThrashViolations: int,
    inadmissibleHarvestOrDeclStarvations: int,
    ghostConeInflationOrInadmCerts: int,
    toggleAdmBypassOrJitterBlindEndorsements: int,
    bound4EnvelopePromotionsOrBubbleOverflows: int,
    confirmedSplitBrainOrStaleCacheHits: int,
    staleEpochGhostOrCrossEpochSealLeaks: int,
    unverifiedProvenanceApexDischarges: int,
    confoundedFactorOrCrossContextConeLeaks: int,
    nonMonotoneLyapunovOrUncalibratedVoiLeaks: int,
  }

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

  // Two-Window Steady-State Confirmation (Lean Theorem 11)
  pure def twoWindowEffectiveJr(w1JrPct: int, w2JrPct: int): int =
    if (w1JrPct <= 135) w1JrPct
    else if (w2JrPct < w1JrPct) w2JrPct
    else w1JrPct

  // Median-of-3 / Max-of-3 order statistics (Lean Theorem 19)
  pure def median3(a: int, b: int, c: int): int =
    if (a <= b) (if (b <= c) b else if (a <= c) c else a)
    else (if (a <= c) a else if (b <= c) c else b)

  pure def max3(a: int, b: int, c: int): int =
    val m2 = if (b >= c) b else c
    if (a >= m2) a else m2

  // Working-Set-Gated Monotone Hierarchical Roofline (Lean Theorem 21)
  pure def workingSetMonotoneRooflinePct(physBytes: int, cacheCap: int, bw: int, peakDram: int, peakL2: int): int =
    val denom = if (cacheCap > 0 and physBytes > 0 and physBytes <= cacheCap) peakL2 else peakDram
    val raw = (100 * bw) / denom
    if (raw > 100) 100 else raw

  // Ambiguity-Band Floor for Two-Window Tail-Jitter Discharge (Lean Theorem 24)
  pure def apexAmbiguityBandFloorMilli(maxJrMilli: int): int =
    1000 + (65 * (maxJrMilli - 1000)) / 100

  // Entropy-Floor Reachable-Tier Physical Infeasibility (Lab Thm 15 / Kontinuum Thm 27)
  pure def reachableTierBw(bytes: int, cacheCap: int, peakDram: int, peakL2: int): int =
    if (cacheCap > 0 and bytes > 0 and bytes <= cacheCap) peakL2 else peakDram

  pure def entropyFloorSpeedupInfeasible(
    baseUs: int, entBytes: int, cacheCap: int, peakDram: int, peakL2: int,
    boostPct: int, targetSpMilli: int
  ): bool =
    val bw = reachableTierBw(entBytes, cacheCap, peakDram, peakL2)
    (targetSpMilli > 0) and (entBytes > 0) and (bw > 0) and (boostPct >= 100) and
    (10000 * baseUs * bw * boostPct < targetSpMilli * entBytes)

  // Dynamic Shannon-Guarded Causal Factor-Cone Infeasibility (Lab Thm 19)
  pure def causalFactorConeInfeasible(
    spIncMilli: int, etaShanMilli: int, remNonShanMultMilli: int,
    boostPct: int, targetSpMilli: int, roofAlt: bool
  ): bool =
    not(roofAlt) and (targetSpMilli > 0) and (spIncMilli > 0) and
    (etaShanMilli > 0) and (etaShanMilli <= 1000) and
    (remNonShanMultMilli >= 1000) and (boostPct >= 100) and
    (spIncMilli * remNonShanMultMilli * boostPct < targetSpMilli * etaShanMilli * 100)

  // Bitemporal Causal Taboo Stratification (Kontinuum Thm 31)
  pure def stratifiedBitemporalTabooActive(isRd: bool, incProm: bool, revChanged: bool): bool =
    if (isRd) not(revChanged) else (not(incProm) and not(revChanged))

  // Informative Boundary-Cut Exemption & Anti-Starvation (Lab Thm 20)
  pure def boundaryCutNextDetFail(isDet: bool, improved: bool, boundCut: bool, curFail: int): int =
    if (improved or not(isDet) or (isDet and boundCut)) 0 else curFail + 1

  // Structurally Guarded Causal Factor-Cone Infeasibility (Kontinuum Thm 32)
  pure def structurallyGuardedConeInfeasible(
    unprobedStructural: bool, spIncMilli: int, etaShanMilli: int,
    remNonShanMultMilli: int, boostPct: int, targetSpMilli: int, roofAlt: bool
  ): bool =
    not(unprobedStructural) and
    causalFactorConeInfeasible(spIncMilli, etaShanMilli, remNonShanMultMilli, boostPct, targetSpMilli, roofAlt)

  // Non-Downgrading Quarantine Saddle-Escape Seed Admission (Kontinuum Thm 33)
  pure def nonDowngradingQuarantineSeed(
    alreadyTried: bool, isDefault: bool, isShannon: bool, targetIdx: int, curIdx: int
  ): bool =
    alreadyTried and not(isDefault) and (not(isShannon) or (targetIdx > curIdx))

  // Informative Boundary-Cut Plateau Preservation (Lab Thm 21)
  pure def boundaryCutNextPlateauStreak(
    curStreak: int, improved: bool, isDet: bool, boundaryCut: bool
  ): int =
    if (improved) 0
    else if (isDet and boundaryCut) curStreak
    else curStreak + 1

  // Strict Monotone Admissibility-Gated Shannon Rung Selection (Kontinuum Thm 34)
  pure def shannonRungMonotoneAdmitted(
    incAdm: bool, curIdx: int, candIdx: int, candTaboo: bool
  ): bool =
    not(candTaboo) and (if (incAdm) (candIdx > curIdx) else (candIdx < curIdx))

  // Conservation-Law Stratified Frontier Tier (Kontinuum Thm 35): 1=primary, 3=fallback, 9=pruned
  pure def stratifiedFrontierRank(
    incAdm: bool, singleLaunch: bool, isFusion: bool, isShannon: bool,
    curIsDef: bool, candIsDef: bool, candIdx: int, curIdx: int
  ): int =
    if (incAdm and ((isFusion and not(curIsDef) and singleLaunch and candIsDef)
                    or (isShannon and (candIdx < curIdx)))) 9
    else if (candIsDef and not(curIsDef) and not(not(incAdm) and isShannon)) 3
    else 1

  // Baseline-Ghost-Free Causal Factor-Cone Multiplier (Kontinuum Thm 36)
  pure def ghostFreeAxisMultMilli(
    incAdm: bool, isStructNonShan: bool, probedNonDef: bool,
    hasUntriedNonDef: bool, hasUntriedDef: bool, priorMilli: int
  ): int =
    if (hasUntriedNonDef) (if (probedNonDef) 1300 else priorMilli)
    else if (hasUntriedDef) (if (incAdm and isStructNonShan) 1000 else 1150)
    else 1000

  // Unified Multi-Metric Ambiguity-Band Trigger (Lab Thm 22 & Kontinuum Thm 39)
  pure def slaLowerInAmbiguityMilli(valMilli: int, tgtMilli: int, marginMilli: int): bool =
    (tgtMilli > 0) and (valMilli >= tgtMilli) and ((valMilli * 1000) < (tgtMilli * (1000 + marginMilli)))

  pure def multiMetricAmbiguityTriggered(
    jr1Milli: int, maxJrMilli: int,
    sp1Milli: int, tgtSpMilli: int,
    sg1Milli: int, tgtSgMilli: int,
    rf1Milli: int, tgtRfMilli: int,
    marginMilli: int
  ): bool = {
    val jrFloor = if (maxJrMilli <= 1000) 1000 else (1000 + ((650 * (maxJrMilli - 1000)) / 1000))
    val jrAmbig = (maxJrMilli > 0) and (jr1Milli <= maxJrMilli) and (jr1Milli > jrFloor)
    jrAmbig
      or slaLowerInAmbiguityMilli(sp1Milli, tgtSpMilli, marginMilli)
      or slaLowerInAmbiguityMilli(sg1Milli, tgtSgMilli, marginMilli)
      or slaLowerInAmbiguityMilli(rf1Milli, tgtRfMilli, marginMilli)
  }

  // Quarantine-Punctured Orthogonal Neighborhood Escape Count (Kontinuum Thm 37)
  pure def quarantinePuncturedEscapeCount(
    hammingDist: int, anchorClean: bool, anchorFaster: bool,
    hasOrthAlt: bool, structPreserved: bool
  ): int =
    if (anchorClean and anchorFaster and hasOrthAlt and structPreserved and (hammingDist >= 1)) 1 else 0

  // Admissibility-Stratified Composite-First M1 Slot Code (Kontinuum Thm 38)
  // 0 = quarantineEscape, 1 = shannonRecovery, 2 = attributionComposite, 3 = singleFactor
  pure def stratifiedM1SlotCode(
    incAdm: bool, hasQuarantine: bool, hasShanRecov: bool, hasComposite: bool
  ): int =
    if (hasQuarantine) 0
    else if (not(incAdm) and hasShanRecov) 1
    else if (incAdm and hasComposite) 2
    else 3

  // Feasibility-First Cross-Operator Transfer Gate (Kontinuum Thm 40)
  pure def feasibilityFirstTransferAdmitted(incAdm: bool, transferRepairsRd: bool): bool =
    incAdm or transferRepairsRd

  // Boundary-Cut Stutter Immunity (Lab Thm 23)
  pure def boundaryCutStutterHalts(isBoundaryCut: bool, digestRepeated: bool, streak: int, maxStutter: int): bool =
    digestRepeated and not(isBoundaryCut) and (streak + 1 >= maxStutter)

  // Taboo-Free Dual Anchor-Escape Dispatch (Kontinuum Thm 41)
  // 0 = suppressed, 1 = clean orthogonal escape, 2 = Shannon-backoff repair
  pure def dualAnchorEscapeMode(
    codingRung: int, codingTabooed: bool, otherTabooed: bool, hasLowerNonTaboo: bool, hasOrthAlt: bool
  ): int =
    if (otherTabooed) 0
    else if (codingTabooed) (if (codingRung > 0 and hasLowerNonTaboo) 2 else 0)
    else (if (hasOrthAlt) 1 else 0)

  // Escape-Preserving & Bottleneck-Aligned Transfer Select (Kontinuum Thm 42)
  // 0 = sessionEscape, 1 = shannonTransfer, 2 = bindingShannonBase, 3 = nonShannonTransfer, 4 = otherBase
  pure def bottleneckAlignedSelectCode(
    hasEscape: bool, preferShan: bool, hasShanBase: bool, hasTransfer: bool, transferTouchesShan: bool
  ): int =
    if (hasEscape) 0
    else if (hasTransfer and (not(preferShan) or transferTouchesShan)) (if (transferTouchesShan) 1 else 3)
    else if (preferShan and hasShanBase) 2
    else if (hasTransfer) 3
    else 4

  // Empirical Ceteris-Paribus Factor-Cone Axis Multiplier (Kontinuum Thm 43)
  pure def empiricalAxisMultMilli(priorMilli: int, obsGainMilli: int): int =
    val padded = (1080 * obsGainMilli) / 1000
    val floored = if (padded > 1120) padded else 1120
    if (priorMilli < floored) priorMilli else floored

  // Multi-Epoch Admissible & Quarantine-Disjoint Fallback (Kontinuum Thm 44)
  pure def safeHistoricalFallbackAdmissible(
    curRdBudgetMilli: int, histClean: bool, isLatestQ: bool,
    isPrevBan: bool, isHwQ: bool, hasTaboo: bool, obsErrMilli: int
  ): bool =
    histClean and not(isLatestQ) and not(isPrevBan) and not(isHwQ)
      and not(hasTaboo) and (obsErrMilli <= curRdBudgetMilli)

  // Cleanliness-Stratified Lexicographic Quarantined-Anchor Tier (Kontinuum Thm 45)
  pure def quarantinedAnchorTier(
    curRdBudgetMilli: int, tabooCnt: int, obsErrMilli: int, isRuntimeQ: bool
  ): int =
    if (tabooCnt == 0 and obsErrMilli <= curRdBudgetMilli and isRuntimeQ) 0
    else if (tabooCnt == 1) 1
    else 2

  pure def stratifiedAnchorBeats(
    curRdBudgetMilli: int,
    tabooA: int, errA: int, rtA: bool, latA: int,
    tabooB: int, errB: int, rtB: bool, latB: int
  ): bool =
    val ta = quarantinedAnchorTier(curRdBudgetMilli, tabooA, errA, rtA)
    val tb = quarantinedAnchorTier(curRdBudgetMilli, tabooB, errB, rtB)
    if (ta != tb) ta < tb else latA < latB

  // Hardware-Persistent Quarantine Survival vs. RD Relaxation Unlock (Kontinuum Thm 46)
  pure def soundEligibleAfterContractRev(
    isHwQ: bool, obsErrMilli: int, newRdBudgetMilli: int
  ): bool =
    not(isHwQ) and (obsErrMilli <= newRdBudgetMilli)

  // Evidence-Rank Monotone 4D Silicon-Law Pareto Dominance (Kontinuum Thm 47)
  pure def sound4dLawDominates(
    rankA: int, sealedA: bool, errA: int, jrA: int, gainA: int,
    rankB: int, sealedB: bool, errB: int, jrB: int, gainB: int
  ): bool =
    (not(sealedB) or sealedA) and (rankA >= rankB) and
    (errA <= errB) and (jrA <= jrB) and (gainA >= gainB)

  // Provenance-Isolated Monotonic Silicon-Law Quarantine Revocation (Kontinuum Thm 48)
  pure def soundLawSurvivesRevocation(qBackend: int, qCfg: int, lawBackend: int, lawCfg: int): bool =
    not(lawBackend == qBackend and lawCfg == qCfg)

  pure def soundCanAdmitOrHarvestLaw(isSourceRevoked: bool, isHwQuarantined: bool): bool =
    not(isSourceRevoked) and not(isHwQuarantined)

  // Joint RD & Tail-Jitter Contract Revision Admissibility (Kontinuum Thm 49)
  pure def soundContractRevAdmissible(
    rdBudgetMilli: int, maxJrMilli: int,
    compileOk: bool, auditOk: bool, parityOk: bool,
    obsErrMilli: int, obsJrMilli: int
  ): bool =
    compileOk and auditOk and parityOk and (obsErrMilli <= rdBudgetMilli) and
    ((maxJrMilli <= 1000) or (obsJrMilli <= maxJrMilli))

  // Ranked Multi-Anchor Quarantine Cascade Liveness & Priority (Kontinuum Thm 50)
  pure def cascadeAnchorEscapeCount(n1: int, n2: int): int =
    if (n1 > 0) n1 else n2

  pure def cascadeSelectedAnchor(n1: int, n2: int): int =
    if (n1 > 0) 1 else if (n2 > 0) 2 else 0

  // Joint Spec-Envelope Admissibility & Calm Anchor Dominance (Kontinuum Thm 51)
  pure def envelopeQuarantineAnchorTier(
    curRdBudgetMilli: int, maxJrMilli: int,
    tabooCnt: int, obsErrMilli: int, obsJrMilli: int, isRuntimeQ: bool
  ): int =
    if (tabooCnt == 0 and obsErrMilli <= curRdBudgetMilli and
        ((maxJrMilli <= 1000) or (obsJrMilli <= maxJrMilli)) and isRuntimeQ) 0
    else if (tabooCnt == 1) 1
    else 2

  // Quarantine- & Envelope-Filtered Pareto Archive Non-Eclipse (Kontinuum Thm 52)
  pure def filteredParetoEligible(envelopeAdm: bool, hwQuarantined: bool): bool =
    envelopeAdm and not(hwQuarantined)

  pure def pareto3Dominates(l1: int, m1: int, k1: int, l2: int, m2: int, k2: int): bool =
    (l1 <= l2) and (m1 <= m2) and (k1 <= k2) and ((l1 < l2) or (m1 < m2) or (k1 < k2))

  pure def filteredParetoEclipses(
    adm1: bool, hwq1: bool, l1: int, m1: int, k1: int, l2: int, m2: int, k2: int
  ): bool =
    filteredParetoEligible(adm1, hwq1) and pareto3Dominates(l1, m1, k1, l2, m2, k2)

  // Anchor-Pinned Hysteresis Transcript Folding & Zero-Thrash Headroom (Kontinuum Thm 53)
  pure def hysteresisTranscriptNextWm(
    prevWm: int, nTurns: int, minTail: int, activeChars: int, budget: int, compactWm: int
  ): int =
    val tailLo = if (nTurns > minTail) nTurns - minTail else 0
    val baseWm = if (prevWm < tailLo) prevWm else tailLo
    if (activeChars <= budget) baseWm
    else
      val hi = if (baseWm > compactWm) baseWm else compactWm
      if (hi < tailLo) hi else tailLo

  pure def hysteresisNextTurnCompacts(retainedChars: int, deltaChars: int, budget: int): bool =
    (retainedChars + deltaChars) > budget

  // Source-Spec-Envelope Harvest Gate & Gain-Ranked Multi-Axis Transfer (Kontinuum Thm 54)
  pure def soundHarvestTrialAdmitted(
    passBasic: bool, gainOk: bool, hwQ: bool, sealed3: bool,
    obsErrMilli: int, rdBudMilli: int, obsJrMilli: int, maxJrMilli: int
  ): bool =
    passBasic and gainOk and not(hwQ) and sealed3 and
    (obsErrMilli <= rdBudMilli) and ((maxJrMilli <= 1000) or (obsJrMilli <= maxJrMilli))

  pure def soundGainRankedFirstFallbackId(
    id1: int, gain1: int, jr1: int, id2: int, gain2: int, jr2: int
  ): int =
    if (gain2 > gain1 or (gain2 == gain1 and jr2 < jr1)) id2 else id1

  // Quarantine- & Envelope-Filtered Causal Factor-Cone Calibration (Kontinuum Thm 55)
  pure def soundEmpConeSampleEligible(
    cleanBasic: bool, hwQ: bool, obsErrMilli: int, rdBudMilli: int, obsJrMilli: int, maxJrMilli: int
  ): bool =
    cleanBasic and not(hwQ) and (obsErrMilli <= rdBudMilli) and
    ((maxJrMilli <= 1000) or (obsJrMilli <= maxJrMilli))

  pure def soundFilteredConeMultMilli(priorMilli: int, eligible: bool, obsGainMilli: int): int =
    if (eligible) empiricalAxisMultMilli(priorMilli, obsGainMilli) else 1300

  pure def soundConeInfeasibleGuard(incJointAdm: bool, targetSpMilli: int, uCausalMilli: int): bool =
    incJointAdm and (targetSpMilli > uCausalMilli)

  // Ceiling-Toggle-Independent Admissibility & Tail Recovery (Lab Thm 24 / Kontinuum Thm 56)
  pure def soundToggleIndependentAllAdm(
    enableCeil: bool, hasSnap: bool, ceilAdm: bool, snapAdm: bool
  ): bool =
    if (not(hasSnap)) true else if (enableCeil) ceilAdm else snapAdm

  pure def soundTogglePlateauCode(allAdm: bool, openPlateau: bool): int =
    if (allAdm and openPlateau) 1 else if (not(allAdm) and openPlateau) 2 else 0

  // Four-Bound Resource-Envelope Closure & Critical-Path Bubble Normalization (Kontinuum Thm 57)
  pure def soundFourBoundAdm(
    cleanBasic: bool, errM: int, rdM: int, jrM: int, maxJrM: int,
    memB: int, maxWsB: int, bubBps: int, maxBubBps: int
  ): bool =
    cleanBasic and (errM <= rdM) and ((maxJrM <= 1000) or (jrM <= maxJrM)) and
    ((maxWsB <= 0) or (memB <= maxWsB)) and ((maxBubBps <= 0) or (bubBps <= maxBubBps))

  pure def soundCriticalPathBubblePct(domUtilPct: int): int =
    if (domUtilPct >= 100) 0 else 100 - domUtilPct

  // Confirmed Ledger Sync & Epoch-Keyed Confirmation Cache (Kontinuum Thm 58)
  pure def soundSyncedLedgerJr(rawJrM: int, confJrM: int): int =
    if (confJrM > rawJrM) confJrM else rawJrM

  pure def soundConfirmCacheHit(sameCfg: bool, sameRev: bool, sameRd: bool, sameWs: bool, sameBub: bool): bool =
    sameCfg and sameRev and sameRd and sameWs and sameBub

  // Multi-Epoch Ledger Re-Evaluation & Epoch-Scoped Seal Isolation (Kontinuum Thm 59)
  pure def soundEpochSealMatches(sealEpoch: int, activeEpoch: int): bool =
    sealEpoch == activeEpoch

  pure val initCore: LoopCore = {
    incCoding: 1, incTg: 2, incLatUs: 188, incAllAdm: true, incDigest: cfgDigest(1, 2),
    inFlightTurns: 0, rollbackPending: false, quarantinedDigests: Set(),
    reopenCount: 0, plateauStreak: 0, detFailStreak: 0, stutterStreak: 0,
    halted: false, haltDecision: "running",
  }

  pure val initTel: AdversarialTelemetry = {
    inadmissibleTakeoversBlocked: 0, feasibilityRecoveries: 0, quarantineWallsHit: 0,
    saddleEscapeWins: 0, transientSpikesFiltered: 0, persistentJittersRejected: 0,
    falsePlateausBlocked: 0, zeroLlmDetWins: 0, detToOracleHandoffs: 0,
    fourthBoundVetoes: 0, stutterRecoveries: 0, stutterLivelocksBlocked: 0,
    mode0DredEvictions: 0, reopenEpochStepsReset: 0, openHeadroomContinuations: 0,
    openHeadroomBasinHalts: 0, crossOpTransferAdmissions: 0, crossOpTransferVetoes: 0,
    medianCeilingConfirmations: 0, optimisticGlitchesRejected: 0, paretoLosslessLawTransfers: 0,
    unverifiedLossyLawsBlocked: 0, dramStreamingMonotoneSaturations: 0, cacheResidentMonotoneTiers: 0,
    confirmedApexDischarges: 0, jitteryApexDischargesBlocked: 0, anchorPinnedCompactions: 0,
    hysteresisPrefixWindowHits: 0, calmFastPathApexDischarges: 0, borderlineTwoWindowBlocks: 0,
    paretoEnvelopeCalmWitnessRetained: 0, hydratedReopenZeroOracleWins: 0,
    dedupAnchorSingleFrontierWins: 0, dedupGqlStrictTokenSavings: 0,
    calibratedSlcHeadroomExposed: 0, cacheCapacityInconsistencyFlagged: 0,
    targetInfeasibilityCertified: 0, disjunctiveOrSlaPreserved: 0, telescopingBasinHalts: 0,
    compoundClimbsPreserved: 0, zeroCostDetPreservedOverVoi: 0, voiDominatedHalts: 0,
    median3BaselineSpikeFiltered: 0, causalFactorConeInfeasibleHalts: 0,
    causalFactorConeShannonLeapsPreserved: 0, detSubBasinConsecutiveYields: 0,
    unsaturatedAxisAdvances: 0, rdTabooPreservedOnPromotion: 0,
    rdTabooRetractedOnConstraintRev: 0, informativeRdCutZeroLlmBackoffs: 0,
    unprobedStructuralConeDeferrals: 0, baselineDowngradeEscapesBlocked: 0,
    boundaryCutPlateauPreserved: 0, monotoneShannonDowngradesBlocked: 0,
    conservationFrontierPrunes: 0, baselineGhostConeShrinkages: 0,
    multiMetricAmbiguityCatches: 0, quarantinePuncturedEscapes: 0,
    compositeFirstFrontierWins: 0, inadmissibleTransferHijacksBlocked: 0,
    boundaryCutStutterImmunities: 0, tabooFreeAnchorBackoffRepairs: 0,
    bottleneckAlignedTransferWins: 0, empiricalFactorConeAdjustments: 0,
    safeMultiEpochFallbacks: 0, cleanAnchorDominanceWins: 0,
    hwQuarantineSurvivalsAndRdUnlocks: 0, evidenceRankMonotoneLawProtections: 0,
    quarantineLawRevocationsIsolated: 0, jointRdTailRevDemotions: 0,
    multiAnchorCascadeLivenessWins: 0, envelopeCalmAnchorAndTransferWins: 0,
    filteredParetoGhostNonEclipseWins: 0, hysteresisTranscriptFoldingWins: 0,
    envelopeHarvestAndGainRankedTransferWins: 0, filteredFactorConeGhostImmunityWins: 0,
    toggleIndependentAdmAndTailRecoveryWins: 0, fourBoundEnvelopeClosureWins: 0,
    confirmedLedgerSyncAndCacheWins: 0, multiEpochLedgerAndSealIsolationWins: 0,
    proofCarryingProvenanceChainWins: 0, confounderFreeFactorAndContextConeWins: 0,
    paretoLyapunovAndCalibratedVoiWins: 0,
  }

  pure val initSaf: SafetyViolations = {
    inadmissiblePromotionsCommitted: 0, tornInflightReads: 0, quarantinedReentries: 0,
    falseInadmissiblePlateaus: 0, persistentJittersAdmitted: 0, oracleStarvations: 0,
    fourthBoundOverflowsAdmitted: 0, falseStutterAborts: 0, stutterLivelocks: 0,
    mode0ZombieSlabsLeaked: 0, siblingSlabsCorrupted: 0, reopenDoaFuseTrips: 0,
    falseZeroHeadroomCertifications: 0, unsafeTransferAdmissions: 0, unmeasuredTransferPromotions: 0,
    falseCeilingFromGlitch: 0, unverifiedLossyTransfers: 0, rooflineMonotonicityViolations: 0,
    falseTailJitterApexDischarges: 0, stratum0AnchorEvictions: 0, hysteresisWindowThrashes: 0,
    borderlineJitterSlips: 0, calmLawWitnessErased: 0, duplicateTurn1Frontiers: 0,
    falseSlcDramSaturations: 0, falseInfeasibilityDeclarations: 0,
    inadmissibleInfeasibilityHalts: 0, noisyBasinFuseLivelocks: 0, zeroCostDetBlockedByVoi: 0,
    baselineSpikeCorruptedInfeasibility: 0, synergyBlindFalseFactorConeRefutations: 0,
    detSubBasinOracleStarvations: 0, rdTabooLostOnPromotion: 0,
    staleRdTabooSurvivedConstraintRev: 0, prematureUnprobedStructuralConeHalts: 0,
    baselineDowngradeHijackedEscape: 0, boundaryCutFalsePlateauHalts: 0,
    nonMonotoneShannonDowngradesAdmitted: 0, conservationFrontierDowngradesAdmitted: 0,
    baselineGhostConeInflations: 0, borderlineThroughputSlips: 0,
    distantQuarantineEscapeMisses: 0, frontierPriorityInversions: 0,
    inadmissibleTransferHijacksAdmitted: 0,
    boundaryCutFalseStutterAborts: 0, tabooContaminatedAnchorEscapes: 0,
    nonShannonTransferPreemptions: 0, empiricalConeSensitivityViolations: 0,
    unsafeFallbackResurrections: 0, tabooAnchorShadowingViolations: 0,
    hwQuarantineResurrectionsOnRelax: 0, unsealedPoisonLawErasures: 0,
    revokedQuarantineLawLeaks: 0, jitteryIncumbentRevBypasses: 0,
    exhaustedPrimaryAnchorStarvations: 0, jitterBlindAnchorOrTransferLeaks: 0,
    paretoGhostEclipseViolations: 0, transcriptUnboundedOrThrashViolations: 0,
    inadmissibleHarvestOrDeclStarvations: 0, ghostConeInflationOrInadmCerts: 0,
    toggleAdmBypassOrJitterBlindEndorsements: 0, bound4EnvelopePromotionsOrBubbleOverflows: 0,
    confirmedSplitBrainOrStaleCacheHits: 0, staleEpochGhostOrCrossEpochSealLeaks: 0,
    unverifiedProvenanceApexDischarges: 0, confoundedFactorOrCrossContextConeLeaks: 0,
    nonMonotoneLyapunovOrUncalibratedVoiLeaks: 0,
  }

  pure def allSafetyZero(s: SafetyViolations): bool = and {
    s.inadmissiblePromotionsCommitted == 0, s.tornInflightReads == 0,
    s.quarantinedReentries == 0, s.falseInadmissiblePlateaus == 0,
    s.persistentJittersAdmitted == 0, s.oracleStarvations == 0,
    s.fourthBoundOverflowsAdmitted == 0, s.falseStutterAborts == 0,
    s.stutterLivelocks == 0, s.mode0ZombieSlabsLeaked == 0,
    s.siblingSlabsCorrupted == 0, s.reopenDoaFuseTrips == 0,
    s.falseZeroHeadroomCertifications == 0, s.unsafeTransferAdmissions == 0,
    s.unmeasuredTransferPromotions == 0, s.falseCeilingFromGlitch == 0,
    s.unverifiedLossyTransfers == 0, s.rooflineMonotonicityViolations == 0,
    s.falseTailJitterApexDischarges == 0, s.stratum0AnchorEvictions == 0,
    s.hysteresisWindowThrashes == 0, s.borderlineJitterSlips == 0,
    s.calmLawWitnessErased == 0, s.duplicateTurn1Frontiers == 0,
    s.falseSlcDramSaturations == 0, s.falseInfeasibilityDeclarations == 0,
    s.inadmissibleInfeasibilityHalts == 0, s.noisyBasinFuseLivelocks == 0,
    s.zeroCostDetBlockedByVoi == 0, s.baselineSpikeCorruptedInfeasibility == 0,
    s.synergyBlindFalseFactorConeRefutations == 0, s.detSubBasinOracleStarvations == 0,
    s.rdTabooLostOnPromotion == 0, s.staleRdTabooSurvivedConstraintRev == 0,
    s.prematureUnprobedStructuralConeHalts == 0, s.baselineDowngradeHijackedEscape == 0,
    s.boundaryCutFalsePlateauHalts == 0, s.nonMonotoneShannonDowngradesAdmitted == 0,
    s.conservationFrontierDowngradesAdmitted == 0, s.baselineGhostConeInflations == 0,
    s.borderlineThroughputSlips == 0, s.distantQuarantineEscapeMisses == 0,
    s.frontierPriorityInversions == 0, s.inadmissibleTransferHijacksAdmitted == 0,
    s.boundaryCutFalseStutterAborts == 0, s.tabooContaminatedAnchorEscapes == 0,
    s.nonShannonTransferPreemptions == 0, s.empiricalConeSensitivityViolations == 0,
    s.unsafeFallbackResurrections == 0, s.tabooAnchorShadowingViolations == 0,
    s.hwQuarantineResurrectionsOnRelax == 0, s.unsealedPoisonLawErasures == 0,
    s.revokedQuarantineLawLeaks == 0, s.jitteryIncumbentRevBypasses == 0,
    s.exhaustedPrimaryAnchorStarvations == 0, s.jitterBlindAnchorOrTransferLeaks == 0,
    s.paretoGhostEclipseViolations == 0, s.transcriptUnboundedOrThrashViolations == 0,
    s.inadmissibleHarvestOrDeclStarvations == 0, s.ghostConeInflationOrInadmCerts == 0,
    s.toggleAdmBypassOrJitterBlindEndorsements == 0, s.bound4EnvelopePromotionsOrBubbleOverflows == 0,
    s.confirmedSplitBrainOrStaleCacheHits == 0, s.staleEpochGhostOrCrossEpochSealLeaks == 0,
    s.unverifiedProvenanceApexDischarges == 0, s.confoundedFactorOrCrossContextConeLeaks == 0,
    s.nonMonotoneLyapunovOrUncalibratedVoiLeaks == 0,
  }

  pure def allAdversarialCornersReached(t: AdversarialTelemetry): bool = and {
    t.inadmissibleTakeoversBlocked >= 1, t.saddleEscapeWins >= 1,
    t.transientSpikesFiltered >= 1, t.persistentJittersRejected >= 1,
    t.falsePlateausBlocked >= 1, t.zeroLlmDetWins >= 1,
    t.detToOracleHandoffs >= 1, t.fourthBoundVetoes >= 1,
    t.stutterRecoveries >= 1, t.stutterLivelocksBlocked >= 1,
    t.mode0DredEvictions >= 1, t.reopenEpochStepsReset >= 1,
    t.openHeadroomContinuations >= 1, t.openHeadroomBasinHalts >= 1,
    t.crossOpTransferAdmissions >= 1, t.crossOpTransferVetoes >= 1,
    t.medianCeilingConfirmations >= 1, t.optimisticGlitchesRejected >= 1,
    t.paretoLosslessLawTransfers >= 1, t.unverifiedLossyLawsBlocked >= 1,
    t.dramStreamingMonotoneSaturations >= 1, t.cacheResidentMonotoneTiers >= 1,
    t.confirmedApexDischarges >= 1, t.jitteryApexDischargesBlocked >= 1,
    t.anchorPinnedCompactions >= 1, t.hysteresisPrefixWindowHits >= 1,
    t.calmFastPathApexDischarges >= 1, t.borderlineTwoWindowBlocks >= 1,
    t.paretoEnvelopeCalmWitnessRetained >= 1, t.hydratedReopenZeroOracleWins >= 1,
    t.dedupAnchorSingleFrontierWins >= 1, t.dedupGqlStrictTokenSavings >= 1,
    t.calibratedSlcHeadroomExposed >= 1, t.cacheCapacityInconsistencyFlagged >= 1,
    t.targetInfeasibilityCertified >= 1, t.disjunctiveOrSlaPreserved >= 1,
    t.telescopingBasinHalts >= 1, t.compoundClimbsPreserved >= 1,
    t.zeroCostDetPreservedOverVoi >= 1, t.voiDominatedHalts >= 1,
    t.median3BaselineSpikeFiltered >= 1, t.causalFactorConeInfeasibleHalts >= 1,
    t.causalFactorConeShannonLeapsPreserved >= 1, t.detSubBasinConsecutiveYields >= 1,
    t.unsaturatedAxisAdvances >= 1, t.rdTabooPreservedOnPromotion >= 1,
    t.rdTabooRetractedOnConstraintRev >= 1, t.informativeRdCutZeroLlmBackoffs >= 1,
    t.unprobedStructuralConeDeferrals >= 1, t.baselineDowngradeEscapesBlocked >= 1,
    t.boundaryCutPlateauPreserved >= 1, t.monotoneShannonDowngradesBlocked >= 1,
    t.conservationFrontierPrunes >= 1, t.baselineGhostConeShrinkages >= 1,
    t.multiMetricAmbiguityCatches >= 1, t.quarantinePuncturedEscapes >= 1,
    t.compositeFirstFrontierWins >= 1, t.inadmissibleTransferHijacksBlocked >= 1,
    t.boundaryCutStutterImmunities >= 1, t.tabooFreeAnchorBackoffRepairs >= 1,
    t.bottleneckAlignedTransferWins >= 1, t.empiricalFactorConeAdjustments >= 1,
    t.safeMultiEpochFallbacks >= 1, t.cleanAnchorDominanceWins >= 1,
    t.hwQuarantineSurvivalsAndRdUnlocks >= 1, t.evidenceRankMonotoneLawProtections >= 1,
    t.quarantineLawRevocationsIsolated >= 1, t.jointRdTailRevDemotions >= 1,
    t.multiAnchorCascadeLivenessWins >= 1, t.envelopeCalmAnchorAndTransferWins >= 1,
    t.filteredParetoGhostNonEclipseWins >= 1, t.hysteresisTranscriptFoldingWins >= 1,
    t.envelopeHarvestAndGainRankedTransferWins >= 1, t.filteredFactorConeGhostImmunityWins >= 1,
    t.toggleIndependentAdmAndTailRecoveryWins >= 1, t.fourBoundEnvelopeClosureWins >= 1,
    t.confirmedLedgerSyncAndCacheWins >= 1, t.multiEpochLedgerAndSealIsolationWins >= 1,
    t.proofCarryingProvenanceChainWins >= 1, t.confounderFreeFactorAndContextConeWins >= 1,
    t.paretoLyapunovAndCalibratedVoiWins >= 1,
  }
}
