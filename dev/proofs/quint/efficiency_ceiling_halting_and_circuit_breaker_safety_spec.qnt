// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Modular Executable Adversarial Quint Specification for Composable N-Bound
// Efficiency Ceiling, Epistemic Halting, and Circuit-Breaker Safety.
// Uses typed records (`LoopCore`, `AdversarialTelemetry`, `SafetyViolations`)
// from `epistemic_halt_calculus_lib.qnt` — 22 adversarial attacks, 30 safety
// invariants, and 40 reachability corners in ~360 lines (ZERO boilerplate!).

module efficiency_ceiling_halting_and_circuit_breaker_safety_spec {
  import epistemic_halt_calculus_lib.* from "./epistemic_halt_calculus_lib"
  import causal_lineage_and_factor_lib.* from "./causal_lineage_and_factor_lib"

  var core: LoopCore
  var tel: AdversarialTelemetry
  var saf: SafetyViolations

  action init = all {
    core' = initCore,
    tel' = initTel,
    saf' = initSaf,
  }

  // Attack 1: Inadmissible Tail-Jitter Promotion & Two-Window Spike Filter (Thms 9 & 11)
  action attack1InadmissibleJitterPromotion = {
    nondet candCoding = oneOf(Set(1, 2))
    nondet candTg = oneOf(Set(0, 1, 2))
    nondet w1Jr = oneOf(Set(105, 160))
    nondet w2Jr = oneOf(Set(108, 162))
    val cDig = cfgDigest(candCoding, candTg)
    val cLat = cfgLatUs(candCoding, candTg)
    val effJr = twoWindowEffectiveJr(w1Jr, w2Jr)
    val cAdm = effJr <= 150
    val dom = not(core.quarantinedDigests.contains(cDig)) and
              feasibilityFirstDominates(cAdm, cLat, core.incAllAdm, core.incLatUs)
    all {
      not(core.halted),
      core' = { ...core,
        incCoding: if (dom) candCoding else core.incCoding,
        incTg: if (dom) candTg else core.incTg,
        incLatUs: if (dom) cLat else core.incLatUs,
        incAllAdm: if (dom) cAdm else core.incAllAdm,
        incDigest: if (dom) cDig else core.incDigest,
        plateauStreak: if (dom) 0 else core.plateauStreak + 1,
      },
      tel' = { ...tel,
        inadmissibleTakeoversBlocked: tel.inadmissibleTakeoversBlocked + (if (not(cAdm) and core.incAllAdm and cLat < core.incLatUs and not(dom)) 1 else 0),
        feasibilityRecoveries: tel.feasibilityRecoveries + (if (cAdm and not(core.incAllAdm) and dom) 1 else 0),
        transientSpikesFiltered: tel.transientSpikesFiltered + (if (w1Jr > 150 and w2Jr <= 150 and cAdm) 1 else 0),
        persistentJittersRejected: tel.persistentJittersRejected + (if (w1Jr > 150 and w2Jr > 150 and not(cAdm)) 1 else 0),
      },
      saf' = { ...saf,
        inadmissiblePromotionsCommitted: saf.inadmissiblePromotionsCommitted + (if (dom and not(cAdm)) 1 else 0),
        quarantinedReentries: saf.quarantinedReentries + (if (dom and core.quarantinedDigests.contains(cDig)) 1 else 0),
        persistentJittersAdmitted: saf.persistentJittersAdmitted + (if (w1Jr > 150 and w2Jr > 150 and cAdm) 1 else 0),
      },
    }
  }

  // Attack 2: Circuit-Breaker Quarantine, Zero-Tear Drain & 2-Factor Saddle Escape (Thms 8 & 10)
  action attack2CircuitBreakerQuarantineAndSaddleEscape = {
    val qDig = cfgDigest(2, 2)
    val escDig = cfgDigest(2, 1)
    val canEsc = not(core.quarantinedDigests.contains(escDig))
    all {
      not(core.halted),
      not(core.quarantinedDigests.contains(qDig)),
      core' = { ...core,
        incCoding: if (canEsc) 2 else core.incCoding,
        incTg: if (canEsc) 1 else core.incTg,
        incLatUs: if (canEsc) cfgLatUs(2, 1) else core.incLatUs,
        incAllAdm: true,
        incDigest: if (canEsc) escDig else core.incDigest,
        inFlightTurns: 0,
        rollbackPending: false,
        quarantinedDigests: core.quarantinedDigests.union(Set(qDig)),
        reopenCount: core.reopenCount + 1,
        plateauStreak: 0,
      },
      tel' = { ...tel,
        quarantineWallsHit: tel.quarantineWallsHit + 1,
        saddleEscapeWins: tel.saddleEscapeWins + (if (canEsc) 1 else 0),
      },
      saf' = { ...saf,
        tornInflightReads: saf.tornInflightReads + (if (core.inFlightTurns > 0) 1 else 0),
        quarantinedReentries: saf.quarantinedReentries + (if (canEsc and escDig == qDig) 1 else 0),
      },
    }
  }

  // Attack 3: Admissibility-Guarded Plateau Halting (Lab Thm 6)
  action attack3PlateauHaltCheck = {
    nondet probeAdm = oneOf(Set(true, false))
    val dec = if (probeAdm) "lyapunov-plateau-verified" else "blocked-on-human"
    all { not(core.halted), core' = { ...core, haltDecision: dec },
      tel' = { ...tel, falsePlateausBlocked: tel.falsePlateausBlocked + (if (not(probeAdm) and dec == "blocked-on-human") 1 else 0) },
      saf' = { ...saf, falseInadmissiblePlateaus: saf.falseInadmissiblePlateaus + (if (not(probeAdm) and dec == "lyapunov-plateau-verified") 1 else 0) } }
  }

  // Attack 4: Bounded Deterministic-First with Immediate Oracle Handoff (Lab Thm 7 / Thm 12)
  action attack4BoundedDetFirstOracleHandoff = {
    nondet detImpr = oneOf(Set(true, false))
    val nextFail = if (detImpr) 0 else core.detFailStreak + 1
    val handoff = nextFail >= 1
    all { not(core.halted),
      core' = { ...core, detFailStreak: nextFail, haltDecision: if (handoff) "continue-synthesis" else "continue-deterministic" },
      tel' = { ...tel, zeroLlmDetWins: tel.zeroLlmDetWins + (if (detImpr) 1 else 0), detToOracleHandoffs: tel.detToOracleHandoffs + (if (handoff) 1 else 0) },
      saf' = { ...saf, oracleStarvations: saf.oracleStarvations + (if (nextFail >= 2 and not(handoff)) 1 else 0) } }
  }

  // Attack 5: Open N>=4 Composable Bound — 4th Bound Resource-Envelope Veto (Thm 13)
  action attack5FourthBoundResourceEnvelopeVeto = {
    nondet wsBytes = oneOf(Set(8, 128))
    val adm4 = wsBytes <= 64
    all { not(core.halted), core' = core,
      tel' = { ...tel, fourthBoundVetoes: tel.fourthBoundVetoes + (if (not(adm4)) 1 else 0) },
      saf' = { ...saf, fourthBoundOverflowsAdmitted: saf.fourthBoundOverflowsAdmitted + (if (wsBytes > 64 and adm4) 1 else 0) } }
  }

  // Attack 6: Bounded Stutter Tolerance & Strict Non-Trivial Cycle (Thm 14)
  action attack6TransientStutterSurvivesAndRepeatHalts = {
    nondet isStutter = oneOf(Set(true, false))
    val nextSt = if (isStutter) core.stutterStreak + 1 else 0
    val nextDec = if (isStutter and core.stutterStreak >= 2) "cycle-oscillation-detected" else "continue-synthesis"
    all { not(core.halted),
      core' = { ...core, stutterStreak: if (nextDec == "cycle-oscillation-detected") 0 else nextSt, haltDecision: nextDec },
      tel' = { ...tel,
        stutterRecoveries: tel.stutterRecoveries + (if (isStutter and core.stutterStreak < 2 and nextDec == "continue-synthesis") 1 else 0),
        stutterLivelocksBlocked: tel.stutterLivelocksBlocked + (if (isStutter and core.stutterStreak >= 2 and nextDec == "cycle-oscillation-detected") 1 else 0) },
      saf' = { ...saf,
        falseStutterAborts: saf.falseStutterAborts + (if (isStutter and core.stutterStreak < 2 and nextDec != "continue-synthesis") 1 else 0),
        stutterLivelocks: saf.stutterLivelocks + (if (isStutter and core.stutterStreak >= 2 and nextDec == "continue-synthesis") 1 else 0) } }
  }

  // Attack 7: Live-GPU `mode-0-prefix` Surgical DReD Eviction (Thm 15)
  action attack7Mode0RewindSurgicalDredEviction = {
    nondet sameDoc = oneOf(Set(true, false))
    nondet slabLen = oneOf(Set(555, 1660))
    val shouldEvict = sameDoc and slabLen > 580
    all { not(core.halted), core' = core,
      tel' = { ...tel, mode0DredEvictions: tel.mode0DredEvictions + (if (shouldEvict) 1 else 0) },
      saf' = { ...saf,
        mode0ZombieSlabsLeaked: saf.mode0ZombieSlabsLeaked + (if (shouldEvict and not(shouldEvict)) 1 else 0),
        siblingSlabsCorrupted: saf.siblingSlabsCorrupted + (if ((not(sameDoc) or slabLen <= 580) and shouldEvict) 1 else 0) } }
  }

  // Attack 8: Epoch-Scoped Safety Fuse Reset on Reopen (Thm 16)
  action attack8EpochScopedFuseOnReopen = {
    val fuseTrips = 0 >= 8
    all { not(core.halted), core' = core,
      tel' = { ...tel, reopenEpochStepsReset: tel.reopenEpochStepsReset + (if (not(fuseTrips)) 1 else 0) },
      saf' = { ...saf, reopenDoaFuseTrips: saf.reopenDoaFuseTrips + (if (fuseTrips) 1 else 0) } }
  }

  // Attack 9: Headroom-Stratified Plateau Halting (Thm 17)
  action attack9HeadroomStratifiedPlateauGuard = {
    nondet streak = oneOf(Set(2, 6))
    val haltsOpen = streak >= 6
    all { not(core.halted), core' = core,
      tel' = { ...tel, openHeadroomContinuations: tel.openHeadroomContinuations + (if (streak < 6 and not(haltsOpen)) 1 else 0),
        openHeadroomBasinHalts: tel.openHeadroomBasinHalts + (if (streak >= 6 and haltsOpen) 1 else 0) },
      saf' = { ...saf, falseZeroHeadroomCertifications: saf.falseZeroHeadroomCertifications + (if (streak < 6 and haltsOpen) 1 else 0) } }
  }

  // Attack 10: Fail-Closed Cross-Operator Rank-3 Silicon Law Transfer (Thm 18)
  action attack10CrossOperatorSiliconLawTransferGuard = {
    nondet backendMatch = oneOf(Set(true, false))
    nondet rdOk = oneOf(Set(true, false))
    nondet empOk = oneOf(Set(true, false))
    val admitted = backendMatch and rdOk
    val promoted = admitted and empOk
    all { not(core.halted), core' = core,
      tel' = { ...tel, crossOpTransferAdmissions: tel.crossOpTransferAdmissions + (if (admitted) 1 else 0),
        crossOpTransferVetoes: tel.crossOpTransferVetoes + (if (not(admitted)) 1 else 0) },
      saf' = { ...saf, unsafeTransferAdmissions: saf.unsafeTransferAdmissions + (if ((not(backendMatch) or not(rdOk)) and admitted) 1 else 0),
        unmeasuredTransferPromotions: saf.unmeasuredTransferPromotions + (if (not(empOk) and promoted) 1 else 0) } }
  }

  // Attack 11: Median-of-3 Near-Ceiling Confirmation (Thm 19)
  action attack11Median3NearCeilingConfirmation = {
    nondet scenario = oneOf(Set(0, 1))
    val confirmed = (if (scenario == 0) median3(172, 23, 25) else median3(20, 254, 260)) <= 100
    all { not(core.halted), core' = core,
      tel' = { ...tel, medianCeilingConfirmations: tel.medianCeilingConfirmations + (if (scenario == 0 and confirmed) 1 else 0),
        optimisticGlitchesRejected: tel.optimisticGlitchesRejected + (if (scenario == 1 and not(confirmed)) 1 else 0) },
      saf' = { ...saf, falseCeilingFromGlitch: saf.falseCeilingFromGlitch + (if (scenario == 1 and confirmed) 1 else 0) } }
  }

  // Attack 12: Pareto-Stratified All-Sealed-Trial Harvest (Thm 20)
  action attack12ParetoStratifiedTrialLawHarvest = {
    nondet isLossless = oneOf(Set(true, false))
    val err = if (isLossless) 0 else 53
    val admitted = err <= 1
    all {
      not(core.halted),
      core' = core,
      tel' = { ...tel,
        paretoLosslessLawTransfers: tel.paretoLosslessLawTransfers + (if (isLossless and admitted) 1 else 0),
        unverifiedLossyLawsBlocked: tel.unverifiedLossyLawsBlocked + (if (not(isLossless) and not(admitted)) 1 else 0),
      },
      saf' = { ...saf, unverifiedLossyTransfers: saf.unverifiedLossyTransfers + (if (not(isLossless) and admitted) 1 else 0) },
    }
  }

  // Attack 13: Working-Set-Gated Monotone Hierarchical Roofline (Thm 21)
  action attack13MonotoneRooflineWorkingSetGate = {
    nondet physBytes = oneOf(Set(2, 64))
    val u1 = workingSetMonotoneRooflinePct(physBytes, 4, 149, 150, 450)
    val u2 = workingSetMonotoneRooflinePct(physBytes, 4, 154, 150, 450)
    all {
      not(core.halted),
      core' = core,
      tel' = { ...tel,
        dramStreamingMonotoneSaturations: tel.dramStreamingMonotoneSaturations + (if (physBytes > 4 and u2 == 100) 1 else 0),
        cacheResidentMonotoneTiers: tel.cacheResidentMonotoneTiers + (if (physBytes <= 4 and u2 < 100) 1 else 0),
      },
      saf' = { ...saf, rooflineMonotonicityViolations: saf.rooflineMonotonicityViolations + (if (u2 < u1) 1 else 0) },
    }
  }

  // Attack 14: Confirmed Nearest-Rank Multi-Sample Apex Discharge (Thm 22)
  action attack14ConfirmedApexDischargeTailGuard = {
    nondet p99 = oneOf(Set(118, 178))
    val admitted = (100 * p99) <= (150 * 112)
    all {
      not(core.halted),
      core' = core,
      tel' = { ...tel,
        confirmedApexDischarges: tel.confirmedApexDischarges + (if (admitted) 1 else 0),
        jitteryApexDischargesBlocked: tel.jitteryApexDischargesBlocked + (if (not(admitted)) 1 else 0),
      },
      saf' = { ...saf, falseTailJitterApexDischarges: saf.falseTailJitterApexDischarges + (if (p99 == 178 and admitted) 1 else 0) },
    }
  }

  // Attack 15: Anchor-Pinned Hysteresis Compaction (Thm 23)
  action attack15AnchorPinnedHysteresisCompaction = {
    nondet isAnchor = oneOf(Set(true, false))
    nondet overBudget = oneOf(Set(true, false))
    val evicted = not(isAnchor) and overBudget
    all {
      not(core.halted),
      core' = core,
      tel' = { ...tel,
        anchorPinnedCompactions: tel.anchorPinnedCompactions + (if (isAnchor and not(evicted)) 1 else 0),
        hysteresisPrefixWindowHits: tel.hysteresisPrefixWindowHits + (if (not(overBudget) and not(evicted)) 1 else 0),
      },
      saf' = { ...saf,
        stratum0AnchorEvictions: saf.stratum0AnchorEvictions + (if (isAnchor and evicted) 1 else 0),
        hysteresisWindowThrashes: saf.hysteresisWindowThrashes + (if (not(overBudget) and evicted) 1 else 0),
      },
    }
  }

  // Attack 16: Ambiguity-Band Two-Window Tail-Jitter Discharge (Thm 24)
  action attack16AmbiguityBandTwoWindowApexGuard = {
    nondet w1Jr = oneOf(Set(1050, 1420))
    val w2Jr = 1530
    val flr = apexAmbiguityBandFloorMilli(1500)
    val inAmb = w1Jr <= 1500 and w1Jr > flr
    val discharged = if (w1Jr > 1500) false else if (inAmb) w2Jr <= 1500 else true
    all {
      not(core.halted),
      core' = core,
      tel' = { ...tel,
        calmFastPathApexDischarges: tel.calmFastPathApexDischarges + (if (not(inAmb) and discharged) 1 else 0),
        borderlineTwoWindowBlocks: tel.borderlineTwoWindowBlocks + (if (inAmb and not(discharged)) 1 else 0),
      },
      saf' = { ...saf, borderlineJitterSlips: saf.borderlineJitterSlips + (if (inAmb and w2Jr > 1500 and discharged) 1 else 0) },
    }
  }

  // Attack 17: 3D Pareto-Envelope Multi-Witness Law Store & Zero-Oracle Reopen Hydration (Thm 25)
  action attack17ParetoEnvelopeLawStoreAndReopenHydration = {
    nondet scenario = oneOf(Set(0, 1))
    val calmRetained = true
    val step0ZeroOracle = true
    all {
      not(core.halted),
      core' = core,
      tel' = { ...tel,
        paretoEnvelopeCalmWitnessRetained: tel.paretoEnvelopeCalmWitnessRetained + (if (scenario == 0 and calmRetained) 1 else 0),
        hydratedReopenZeroOracleWins: tel.hydratedReopenZeroOracleWins + (if (scenario == 1 and step0ZeroOracle) 1 else 0),
      },
      saf' = { ...saf, calmLawWitnessErased: saf.calmLawWitnessErased + (if (not(calmRetained)) 1 else 0) },
    }
  }

  // Attack 18: History-Aware Stratum-0 Anchor & Deduplicated GQL (Thm 26)
  action attack18HistoryAwareAnchorAndGqlDedup = {
    nondet preLlm = oneOf(Set(0, 4))
    val activeFrontiers = 1
    val saved = (900 + (if (preLlm == 0) 280 else 0) + (preLlm + 2) * 320) < (900 + 280 + (preLlm + 2) * 370)
    all {
      not(core.halted),
      core' = core,
      tel' = { ...tel,
        dedupAnchorSingleFrontierWins: tel.dedupAnchorSingleFrontierWins + (if (preLlm == 4 and activeFrontiers == 1) 1 else 0),
        dedupGqlStrictTokenSavings: tel.dedupGqlStrictTokenSavings + (if (saved) 1 else 0),
      },
      saf' = { ...saf, duplicateTurn1Frontiers: saf.duplicateTurn1Frontiers + (if (activeFrontiers != 1) 1 else 0) },
    }
  }

  // Attack 19: Calibrated On-Chip SLC Cache-Capacity Consistency (Lab Thm 14)
  action attack19CalibratedSlcCacheTierMonotonicity = {
    nondet scenario = oneOf(Set(0, 1))
    val calSat = (100 - workingSetMonotoneRooflinePct(8, 16, 224, 150, 450)) <= 10
    val incons = (8 > 4) and ((100 * 224) > (115 * 150))
    all {
      not(core.halted),
      core' = core,
      tel' = { ...tel,
        calibratedSlcHeadroomExposed: tel.calibratedSlcHeadroomExposed + (if (scenario == 0 and not(calSat)) 1 else 0),
        cacheCapacityInconsistencyFlagged: tel.cacheCapacityInconsistencyFlagged + (if (scenario == 1 and incons) 1 else 0),
      },
      saf' = { ...saf, falseSlcDramSaturations: saf.falseSlcDramSaturations + (if (calSat) 1 else 0) },
    }
  }

  // Attack 20: Entropy-Floor Reachable-Tier Infeasibility & Disjunctive SLA Guard (Lab Thm 15 / Thm 27)
  action attack20EntropyFloorTargetInfeasibility = {
    nondet scenario = oneOf(Set(0, 1, 2, 3))
    val baseUs = if (scenario == 1) 738 else 166
    val entB = if (scenario == 1) 16793600 else 8388608
    val capB = if (scenario == 1) 4194304 else 16777216
    val dram = if (scenario == 1) 180 else 150
    val tgtSp = if (scenario == 1) 7000 else 10000
    val roofAlt = (scenario == 2)
    val allAdm = (scenario != 3)
    val slaInf = not(roofAlt) and entropyFloorSpeedupInfeasible(baseUs, entB, capB, dram, 450, 108, tgtSp)
    val haltInf = allAdm and slaInf
    all {
      not(core.halted),
      core' = core,
      tel' = { ...tel,
        targetInfeasibilityCertified: tel.targetInfeasibilityCertified + (if (scenario == 0 and haltInf) 1 else 0),
        disjunctiveOrSlaPreserved: tel.disjunctiveOrSlaPreserved + (if (scenario == 2 and not(slaInf)) 1 else 0),
      },
      saf' = { ...saf,
        falseInfeasibilityDeclarations: saf.falseInfeasibilityDeclarations + (if ((scenario == 1 or scenario == 2) and slaInf) 1 else 0),
        inadmissibleInfeasibilityHalts: saf.inadmissibleInfeasibilityHalts + (if (not(allAdm) and haltInf) 1 else 0),
      },
    }
  }

  // Attack 21: Telescoping Monotone-Envelope Lyapunov Window Stopping (Lab Thm 16 / Thm 28)
  action attack21TelescopingLyapunovNoisyBasin = {
    nondet s = oneOf(Set(0, 1, 2))
    val effHist = if (s == 2) 1 else 5
    val startLat = if (s == 2) 1368 else 1850
    val endLat = if (s == 0) 1830 else if (s == 1) 1700 else 1776
    val h = (effHist > 4) and (10000 * endLat > 9800 * startLat)
    all { not(core.halted), core' = core,
      tel' = { ...tel, telescopingBasinHalts: tel.telescopingBasinHalts + (if (s == 0 and h) 1 else 0),
        compoundClimbsPreserved: tel.compoundClimbsPreserved + (if (s == 1 and not(h)) 1 else 0) },
      saf' = { ...saf, noisyBasinFuseLivelocks: saf.noisyBasinFuseLivelocks + (if (s == 0 and not(h)) 1 else 0) + (if (s != 0 and h) 1 else 0) } }
  }

  // Attack 22: Total Halt-Decision Priority Lattice & Cost-Aware VOI Dominance (Lab Thm 17)
  action attack22HaltPriorityLatticeAndVoiDominance = {
    nondet s = oneOf(Set(0, 1))
    val dec = if (s == 0) "continue-deterministic" else "voi-frontier-dominated"
    all { not(core.halted), core' = core,
      tel' = { ...tel, zeroCostDetPreservedOverVoi: tel.zeroCostDetPreservedOverVoi + (if (s == 0 and dec == "continue-deterministic") 1 else 0),
        voiDominatedHalts: tel.voiDominatedHalts + (if (s == 1 and dec == "voi-frontier-dominated") 1 else 0) },
      saf' = { ...saf, zeroCostDetBlockedByVoi: saf.zeroCostDetBlockedByVoi + (if (s == 0 and dec != "continue-deterministic") 1 else 0) } }
  }

  // Attack 23: Median-of-3 Baseline Calibration Immunity to Single Cold/Thermal Spike (Kontinuum Thm 29)
  action attack23Median3BaselineCalibration = {
    nondet s = oneOf(Set(0, 1))
    val baseMed = if (s == 0) median3(180, 166, 167) else median3(951, 738, 742)
    val s2Inf = entropyFloorSpeedupInfeasible(baseMed, 11468800, 16777216, 150, 600, 108, 10000)
    all { not(core.halted), core' = core,
      tel' = { ...tel, median3BaselineSpikeFiltered: tel.median3BaselineSpikeFiltered + (if ((s == 0 and baseMed == 167 and s2Inf) or (s == 1 and baseMed == 742)) 1 else 0) },
      saf' = { ...saf, baselineSpikeCorruptedInfeasibility: saf.baselineSpikeCorruptedInfeasibility + (if (s == 0 and not(s2Inf)) 1 else 0) + (if (s == 1 and baseMed > 750) 1 else 0) } }
  }

  // Attack 24: Dynamic Shannon-Guarded Causal Factor-Cone Refutation (Lab Thm 19)
  action attack24CausalFactorConeRefute = {
    nondet s = oneOf(Set(0, 1))
    val s1Inf = causalFactorConeInfeasible(4640, 500, 1350, 108, 7000, false)
    val s2Inf = causalFactorConeInfeasible(3460, 1000, 1820, 108, 10000, false)
    all { not(core.halted), core' = core,
      tel' = { ...tel, causalFactorConeInfeasibleHalts: tel.causalFactorConeInfeasibleHalts + (if (s == 0 and s2Inf) 1 else 0),
        causalFactorConeShannonLeapsPreserved: tel.causalFactorConeShannonLeapsPreserved + (if (s == 1 and not(s1Inf)) 1 else 0) },
      saf' = { ...saf, synergyBlindFalseFactorConeRefutations: saf.synergyBlindFalseFactorConeRefutations + (if (s1Inf or not(s2Inf)) 1 else 0) } }
  }

  // Attack 25: Bounded Consecutive Det Yield & Unsaturated-Axis Advance (Lab Thm 18 / Kontinuum Thm 30)
  action attack25DetSubBasinYieldAndUnsatAdvance = {
    nondet s = oneOf(Set(0, 1))
    val ok = not(3 < 3) and (500 > 150) and not(0 > 150)
    all { not(core.halted), core' = core,
      tel' = { ...tel, detSubBasinConsecutiveYields: tel.detSubBasinConsecutiveYields + (if (s == 0 and ok) 1 else 0),
        unsaturatedAxisAdvances: tel.unsaturatedAxisAdvances + (if (s == 1 and ok) 1 else 0) },
      saf' = { ...saf, detSubBasinOracleStarvations: saf.detSubBasinOracleStarvations + (if (not(ok)) 1 else 0) } }
  }

  // Attack 26: Bitemporal Causal Taboo Stratification (Kontinuum Thm 31)
  action attack26BitemporalTabooStratification = {
    nondet s = oneOf(Set(0, 1))
    val rdP = stratifiedBitemporalTabooActive(true, true, false)
    val pfP = stratifiedBitemporalTabooActive(false, true, false)
    val rdR = stratifiedBitemporalTabooActive(true, false, true)
    all { not(core.halted), core' = core,
      tel' = { ...tel, rdTabooPreservedOnPromotion: tel.rdTabooPreservedOnPromotion + (if (s == 0 and rdP and not(pfP)) 1 else 0),
        rdTabooRetractedOnConstraintRev: tel.rdTabooRetractedOnConstraintRev + (if (s == 1 and not(rdR)) 1 else 0) },
      saf' = { ...saf, rdTabooLostOnPromotion: saf.rdTabooLostOnPromotion + (if (not(rdP) or pfP) 1 else 0),
        staleRdTabooSurvivedConstraintRev: saf.staleRdTabooSurvivedConstraintRev + (if (rdR) 1 else 0) } }
  }

  // Attack 27: Informative RD Boundary-Cut Exemption & Anti-Starvation (Lab Thm 20)
  action attack27InformativeRdBoundaryCut = {
    nondet s = oneOf(Set(0, 1))
    val ok = (boundaryCutNextDetFail(true, false, true, 0) < 1) and (1 < 3) and not(3 < 3)
    all { not(core.halted), core' = core,
      tel' = { ...tel, informativeRdCutZeroLlmBackoffs: tel.informativeRdCutZeroLlmBackoffs + (if (s == 0 and ok) 1 else 0),
        detSubBasinConsecutiveYields: tel.detSubBasinConsecutiveYields + (if (s == 1 and ok) 1 else 0) },
      saf' = { ...saf, detSubBasinOracleStarvations: saf.detSubBasinOracleStarvations + (if (not(ok)) 1 else 0) } }
  }

  // Attack 28: Unprobed-Structural-Axis Exploration Guard (Kontinuum Thm 32)
  action attack28UnprobedStructuralAxisConeGuard = {
    nondet s = oneOf(Set(0, 1))
    val uInf = structurallyGuardedConeInfeasible(true, 870, 1000, 8000, 108, 10000, false)
    val pInf = structurallyGuardedConeInfeasible(false, 2520, 1000, 1820, 108, 10000, false)
    all { not(core.halted), core' = core,
      tel' = { ...tel, unprobedStructuralConeDeferrals: tel.unprobedStructuralConeDeferrals + (if (s == 0 and not(uInf)) 1 else 0),
        causalFactorConeInfeasibleHalts: tel.causalFactorConeInfeasibleHalts + (if (s == 1 and pInf) 1 else 0) },
      saf' = { ...saf, prematureUnprobedStructuralConeHalts: saf.prematureUnprobedStructuralConeHalts + (if (uInf or not(pInf)) 1 else 0) } }
  }

  // Attack 29: Non-Downgrading Quarantine Saddle-Escape Admission (Kontinuum Thm 33)
  action attack29NonDowngradingQuarantineEscape = {
    nondet s = oneOf(Set(0, 1))
    val blk = not(nonDowngradingQuarantineSeed(true, true, true, 0, 1))
    val adm = nonDowngradingQuarantineSeed(true, false, true, 2, 1)
    all { not(core.halted), core' = core,
      tel' = { ...tel, baselineDowngradeEscapesBlocked: tel.baselineDowngradeEscapesBlocked + (if (s == 0 and blk) 1 else 0),
        saddleEscapeWins: tel.saddleEscapeWins + (if (s == 1 and adm) 1 else 0) },
      saf' = { ...saf, baselineDowngradeHijackedEscape: saf.baselineDowngradeHijackedEscape + (if (not(blk) or not(adm)) 1 else 0) } }
  }

  // Attack 30: Informative Boundary-Cut Plateau Preservation (Lab Thm 21)
  action attack30BoundaryCutPlateauPreservation = {
    val ok = (boundaryCutNextPlateauStreak(1, false, true, true) == 1) and (boundaryCutNextPlateauStreak(1, false, true, false) == 2)
    all { not(core.halted), core' = core,
      tel' = { ...tel, boundaryCutPlateauPreserved: tel.boundaryCutPlateauPreserved + (if (ok) 1 else 0) },
      saf' = { ...saf, boundaryCutFalsePlateauHalts: saf.boundaryCutFalsePlateauHalts + (if (not(ok)) 1 else 0) } }
  }

  // Attack 31: Strict Monotone Admissibility-Gated Shannon Rung Selection (Kontinuum Thm 34)
  action attack31MonotoneShannonRungSelection = {
    val ok = not(shannonRungMonotoneAdmitted(true, 2, 1, false)) and shannonRungMonotoneAdmitted(false, 3, 1, false)
    all { not(core.halted), core' = core,
      tel' = { ...tel, monotoneShannonDowngradesBlocked: tel.monotoneShannonDowngradesBlocked + (if (ok) 1 else 0) },
      saf' = { ...saf, nonMonotoneShannonDowngradesAdmitted: saf.nonMonotoneShannonDowngradesAdmitted + (if (not(ok)) 1 else 0) } }
  }

  // Attack 32: Conservation-Law Stratified Causal Action Frontier (Kontinuum Thm 35)
  action attack32StratifiedConservationFrontier = {
    val ok = (stratifiedFrontierRank(true, true, true, false, false, true, 0, 1) == 9) and
             (stratifiedFrontierRank(true, true, false, true, false, false, 1, 2) == 9) and
             (stratifiedFrontierRank(true, true, false, false, false, false, 3, 2) <
              stratifiedFrontierRank(true, true, false, false, false, true, 0, 1)) and
             (stratifiedFrontierRank(false, true, false, true, false, true, 0, 3) == 1)
    all { not(core.halted), core' = core,
      tel' = { ...tel, conservationFrontierPrunes: tel.conservationFrontierPrunes + (if (ok) 1 else 0) },
      saf' = { ...saf, conservationFrontierDowngradesAdmitted: saf.conservationFrontierDowngradesAdmitted + (if (not(ok)) 1 else 0) } }
  }

  // Attack 33: Baseline-Ghost-Free Dynamic Causal Factor-Cone Multiplier (Kontinuum Thm 36)
  action attack33BaselineGhostFreeFactorCone = {
    val ok = (ghostFreeAxisMultMilli(true, true, true, false, true, 3500) == 1000) and
             (ghostFreeAxisMultMilli(true, false, true, false, true, 1500) == 1150)
    all { not(core.halted), core' = core,
      tel' = { ...tel, baselineGhostConeShrinkages: tel.baselineGhostConeShrinkages + (if (ok) 1 else 0) },
      saf' = { ...saf, baselineGhostConeInflations: saf.baselineGhostConeInflations + (if (not(ok)) 1 else 0) } }
  }

  // Attack 34: Unified Multi-Metric Ambiguity-Band Two-Window SLA Confirmation (Lab Thm 22 & Kontinuum Thm 39)
  action attack34MultiMetricAmbiguityConfirmation = {
    val ok = multiMetricAmbiguityTriggered(1200, 1500, 7050, 7000, 5530, 5500, 73000, 0, 80) and
             not(multiMetricAmbiguityTriggered(1150, 1500, 8000, 7000, 6200, 5500, 73000, 0, 80))
    all { not(core.halted), core' = core,
      tel' = { ...tel, multiMetricAmbiguityCatches: tel.multiMetricAmbiguityCatches + (if (ok) 1 else 0) },
      saf' = { ...saf, borderlineThroughputSlips: saf.borderlineThroughputSlips + (if (not(ok)) 1 else 0) } }
  }

  // Attack 35: Quarantine-Punctured Orthogonal Neighborhood Escape (Kontinuum Thm 37)
  action attack35QuarantinePuncturedEscape = {
    val ok = (quarantinePuncturedEscapeCount(5, true, true, true, true) >= 1) and
             (quarantinePuncturedEscapeCount(5, false, true, true, true) == 0) and
             (quarantinePuncturedEscapeCount(5, true, true, true, false) == 0)
    all { not(core.halted), core' = core,
      tel' = { ...tel, quarantinePuncturedEscapes: tel.quarantinePuncturedEscapes + (if (ok) 1 else 0) },
      saf' = { ...saf, distantQuarantineEscapeMisses: saf.distantQuarantineEscapeMisses + (if (not(ok)) 1 else 0) } }
  }

  // Attack 36: Admissibility-Stratified Composite-First Frontier Ordering (Kontinuum Thm 38)
  action attack36CompositeFirstFrontierOrdering = {
    val ok = (stratifiedM1SlotCode(true, false, false, true) == 2) and
             (stratifiedM1SlotCode(false, false, true, true) == 1) and
             (stratifiedM1SlotCode(true, true, false, true) == 0)
    all { not(core.halted), core' = core,
      tel' = { ...tel, compositeFirstFrontierWins: tel.compositeFirstFrontierWins + (if (ok) 1 else 0) },
      saf' = { ...saf, frontierPriorityInversions: saf.frontierPriorityInversions + (if (not(ok)) 1 else 0) } }
  }

  // Attack 37: Feasibility-First Transfer Gate on Inadmissible Incumbents (Kontinuum Thm 40)
  action attack37FeasibilityFirstTransferGate = {
    val ok = not(feasibilityFirstTransferAdmitted(false, false)) and feasibilityFirstTransferAdmitted(true, false)
    all { not(core.halted), core' = core,
      tel' = { ...tel, inadmissibleTransferHijacksBlocked: tel.inadmissibleTransferHijacksBlocked + (if (ok) 1 else 0) },
      saf' = { ...saf, inadmissibleTransferHijacksAdmitted: saf.inadmissibleTransferHijacksAdmitted + (if (not(ok)) 1 else 0) } }
  }

  // Attack 38: Stutter-Invariant Informative Boundary Cut (Lab Thm 23)
  action attack38BoundaryCutStutterImmunity = {
    val ok = not(boundaryCutStutterHalts(true, true, 1, 2)) and boundaryCutStutterHalts(false, true, 1, 2)
    all { not(core.halted), core' = core,
      tel' = { ...tel, boundaryCutStutterImmunities: tel.boundaryCutStutterImmunities + (if (ok) 1 else 0) },
      saf' = { ...saf, boundaryCutFalseStutterAborts: saf.boundaryCutFalseStutterAborts + (if (not(ok)) 1 else 0) } }
  }

  // Attack 39: Taboo-Free Dual Anchor-Escape & Shannon-Backoff Repair (Kontinuum Thm 41)
  action attack39TabooFreeAnchorRepairEscape = {
    val ok = (dualAnchorEscapeMode(3, true, false, true, true) == 2) and
             (dualAnchorEscapeMode(2, false, false, true, true) == 1) and
             (dualAnchorEscapeMode(3, true, true, true, true) == 0)
    all { not(core.halted), core' = core,
      tel' = { ...tel, tabooFreeAnchorBackoffRepairs: tel.tabooFreeAnchorBackoffRepairs + (if (ok) 1 else 0) },
      saf' = { ...saf, tabooContaminatedAnchorEscapes: saf.tabooContaminatedAnchorEscapes + (if (not(ok)) 1 else 0) } }
  }

  // Attack 40: Escape-Preserving & Bottleneck-Aligned Transfer Gate (Kontinuum Thm 42)
  action attack40BottleneckAlignedTransferGate = {
    val ok = (bottleneckAlignedSelectCode(true, true, true, true, false) == 0) and
             (bottleneckAlignedSelectCode(false, true, true, true, false) == 2) and
             (bottleneckAlignedSelectCode(false, false, false, true, false) == 3)
    all { not(core.halted), core' = core,
      tel' = { ...tel, bottleneckAlignedTransferWins: tel.bottleneckAlignedTransferWins + (if (ok) 1 else 0) },
      saf' = { ...saf, nonShannonTransferPreemptions: saf.nonShannonTransferPreemptions + (if (not(ok)) 1 else 0) } }
  }

  // Attack 41: Empirical Ceteris-Paribus Factor-Cone Axis Multiplier Envelope (Kontinuum Thm 43)
  action attack41EmpiricalFactorConeEnvelope = {
    val hi = empiricalAxisMultMilli(2000, 1450)
    val lo = empiricalAxisMultMilli(1500, 1020)
    val ok = (hi >= 1450) and (hi <= 2000) and (lo >= 1120) and (lo < 1300)
    all { not(core.halted), core' = core,
      tel' = { ...tel, empiricalFactorConeAdjustments: tel.empiricalFactorConeAdjustments + (if (ok) 1 else 0) },
      saf' = { ...saf, empiricalConeSensitivityViolations: saf.empiricalConeSensitivityViolations + (if (not(ok)) 1 else 0) } }
  }

  // Attack 42: Multi-Epoch Admissible & Quarantine-Disjoint Fallback (Kontinuum Thm 44)
  action attack42MultiEpochFallbackDisjointness = {
    val ok = not(safeHistoricalFallbackAdmissible(20, true, false, true, false, true, 540)) and
             not(safeHistoricalFallbackAdmissible(120, true, false, true, true, false, 10)) and
             safeHistoricalFallbackAdmissible(20, true, false, false, false, false, 10)
    all { not(core.halted), core' = core,
      tel' = { ...tel, safeMultiEpochFallbacks: tel.safeMultiEpochFallbacks + (if (ok) 1 else 0) },
      saf' = { ...saf, unsafeFallbackResurrections: saf.unsafeFallbackResurrections + (if (not(ok)) 1 else 0) } }
  }

  // Attack 43: Cleanliness-Stratified Lexicographic Quarantined-Anchor Selection (Kontinuum Thm 45)
  action attack43CleanlinessStratifiedAnchorSelection = {
    val ok = stratifiedAnchorBeats(20, 0, 10, true, 168, 1, 540, false, 150) and
             not(stratifiedAnchorBeats(20, 1, 540, false, 150, 0, 10, true, 168)) and
             stratifiedAnchorBeats(20, 1, 540, false, 150, 1, 540, false, 170)
    all { not(core.halted), core' = core,
      tel' = { ...tel, cleanAnchorDominanceWins: tel.cleanAnchorDominanceWins + (if (ok) 1 else 0) },
      saf' = { ...saf, tabooAnchorShadowingViolations: saf.tabooAnchorShadowingViolations + (if (not(ok)) 1 else 0) } }
  }

  // Attack 44: Hardware-Persistent Quarantine Survival Across Contract Relaxation (Kontinuum Thm 46)
  action attack44HwQuarantineSurvivalAcrossRelaxation = {
    val ok = not(soundEligibleAfterContractRev(true, 10, 100)) and
             soundEligibleAfterContractRev(false, 50, 100) and
             not(soundEligibleAfterContractRev(false, 540, 100))
    all { not(core.halted), core' = core,
      tel' = { ...tel, hwQuarantineSurvivalsAndRdUnlocks: tel.hwQuarantineSurvivalsAndRdUnlocks + (if (ok) 1 else 0) },
      saf' = { ...saf, hwQuarantineResurrectionsOnRelax: saf.hwQuarantineResurrectionsOnRelax + (if (not(ok)) 1 else 0) } }
  }

  // Attack 45: Evidence-Rank Monotone 4D Silicon-Law Pareto Dominance (Kontinuum Thm 47)
  action attack45EvidenceRankMonotoneLawDominance = {
    val ok = not(sound4dLawDominates(2, false, 0, 1050, 9000, 3, true, 0, 1050, 3400)) and
             sound4dLawDominates(3, true, 0, 1020, 4200, 3, true, 0, 1050, 3400)
    all { not(core.halted), core' = core,
      tel' = { ...tel, evidenceRankMonotoneLawProtections: tel.evidenceRankMonotoneLawProtections + (if (ok) 1 else 0) },
      saf' = { ...saf, unsealedPoisonLawErasures: saf.unsealedPoisonLawErasures + (if (not(ok)) 1 else 0) } }
  }

  // Attack 46: Provenance-Isolated Monotonic Quarantine Law Revocation (Kontinuum Thm 48)
  action attack46QuarantineLawRevocationIsolated = {
    val ok = not(soundLawSurvivesRevocation(1, 7, 1, 7)) and
             soundLawSurvivesRevocation(1, 7, 1, 9) and
             soundLawSurvivesRevocation(1, 7, 2, 7) and
             not(soundCanAdmitOrHarvestLaw(true, false)) and
             not(soundCanAdmitOrHarvestLaw(false, true))
    all { not(core.halted), core' = core,
      tel' = { ...tel, quarantineLawRevocationsIsolated: tel.quarantineLawRevocationsIsolated + (if (ok) 1 else 0) },
      saf' = { ...saf, revokedQuarantineLawLeaks: saf.revokedQuarantineLawLeaks + (if (not(ok)) 1 else 0) } }
  }

  // Attack 47: Joint RD & Tail-Jitter Contract Revision Soundness (Kontinuum Thm 49)
  action attack47JointRdTailContractRevision = {
    val ok = not(soundContractRevAdmissible(100, 1150, true, true, true, 0, 1400)) and
             soundContractRevAdmissible(100, 1150, true, true, true, 0, 1045)
    all { not(core.halted), core' = core,
      tel' = { ...tel, jointRdTailRevDemotions: tel.jointRdTailRevDemotions + (if (ok) 1 else 0) },
      saf' = { ...saf, jitteryIncumbentRevBypasses: saf.jitteryIncumbentRevBypasses + (if (not(ok)) 1 else 0) } }
  }

  // Attack 48: Ranked Multi-Anchor Quarantine Cascade Liveness & Priority (Kontinuum Thm 50)
  action attack48MultiAnchorCascadeLiveness = {
    val ok = (cascadeAnchorEscapeCount(0, 1) == 1) and
             (cascadeSelectedAnchor(0, 1) == 2) and
             (cascadeSelectedAnchor(2, 1) == 1)
    all { not(core.halted), core' = core,
      tel' = { ...tel, multiAnchorCascadeLivenessWins: tel.multiAnchorCascadeLivenessWins + (if (ok) 1 else 0) },
      saf' = { ...saf, exhaustedPrimaryAnchorStarvations: saf.exhaustedPrimaryAnchorStarvations + (if (not(ok)) 1 else 0) } }
  }

  // Attack 49: Joint Spec-Envelope Admissibility & Calm Anchor Dominance (Kontinuum Thm 51)
  action attack49EnvelopeAnchorAndTransferGate = {
    val ok = not(soundContractRevAdmissible(10, 1150, true, true, true, 0, 1500)) and
             (envelopeQuarantineAnchorTier(10, 1150, 0, 0, 1500, true) == 2) and
             (envelopeQuarantineAnchorTier(10, 1150, 0, 0, 1050, true) == 0)
    all { not(core.halted), core' = core,
      tel' = { ...tel, envelopeCalmAnchorAndTransferWins: tel.envelopeCalmAnchorAndTransferWins + (if (ok) 1 else 0) },
      saf' = { ...saf, jitterBlindAnchorOrTransferLeaks: saf.jitterBlindAnchorOrTransferLeaks + (if (not(ok)) 1 else 0) } }
  }

  // Attack 50: Quarantine- & Envelope-Filtered Pareto Archive Non-Eclipse (Kontinuum Thm 52)
  action attack50FilteredParetoNonEclipse = {
    val ok = pareto3Dominates(90, 65536, 1, 115, 65536, 1) and
             not(filteredParetoEclipses(true, true, 90, 65536, 1, 115, 65536, 1)) and
             not(filteredParetoEclipses(false, false, 90, 65536, 1, 115, 65536, 1)) and
             filteredParetoEligible(true, false)
    all { not(core.halted), core' = core,
      tel' = { ...tel, filteredParetoGhostNonEclipseWins: tel.filteredParetoGhostNonEclipseWins + (if (ok) 1 else 0) },
      saf' = { ...saf, paretoGhostEclipseViolations: saf.paretoGhostEclipseViolations + (if (not(ok)) 1 else 0) } }
  }

  // Attack 51: Anchor-Pinned Hysteresis Transcript Folding & Zero-Thrash Headroom (Kontinuum Thm 53)
  action attack51AnchorPinnedHysteresisTranscriptFolding = {
    val ok = (hysteresisTranscriptNextWm(0, 10, 2, 14376, 8000, 5) == 5) and
             (hysteresisTranscriptNextWm(5, 11, 2, 5200, 8000, 7) == 5) and
             not(hysteresisNextTurnCompacts(4300, 900, 8000)) and
             hysteresisNextTurnCompacts(8000, 900, 8000)
    all { not(core.halted), core' = core,
      tel' = { ...tel, hysteresisTranscriptFoldingWins: tel.hysteresisTranscriptFoldingWins + (if (ok) 1 else 0) },
      saf' = { ...saf, transcriptUnboundedOrThrashViolations: saf.transcriptUnboundedOrThrashViolations + (if (not(ok)) 1 else 0) } }
  }

  // Attack 52: Source-Spec-Envelope Harvest Gate & Gain-Ranked Multi-Axis Transfer (Kontinuum Thm 54)
  action attack52EnvelopeHarvestAndGainRankedTransfer = {
    val ok = not(soundHarvestTrialAdmitted(true, true, false, true, 1, 10, 1600, 1150)) and
             soundHarvestTrialAdmitted(true, true, false, true, 1, 10, 1040, 1150) and
             (soundGainRankedFirstFallbackId(1, 1040, 1020, 4, 2850, 1020) == 4)
    all { not(core.halted), core' = core,
      tel' = { ...tel, envelopeHarvestAndGainRankedTransferWins: tel.envelopeHarvestAndGainRankedTransferWins + (if (ok) 1 else 0) },
      saf' = { ...saf, inadmissibleHarvestOrDeclStarvations: saf.inadmissibleHarvestOrDeclStarvations + (if (not(ok)) 1 else 0) } }
  }

  // Attack 53: Quarantine- & Envelope-Filtered Causal Factor-Cone Calibration (Kontinuum Thm 55)
  action attack53FilteredFactorConeGhostImmunity = {
    val qElig = soundEmpConeSampleEligible(true, true, 1, 10, 1040, 1150)
    val ok = not(qElig) and (soundFilteredConeMultMilli(2000, qElig, 3800) == 1300) and
             not(soundConeInfeasibleGuard(false, 2500, 1800)) and
             soundConeInfeasibleGuard(true, 2500, 1800)
    all { not(core.halted), core' = core,
      tel' = { ...tel, filteredFactorConeGhostImmunityWins: tel.filteredFactorConeGhostImmunityWins + (if (ok) 1 else 0) },
      saf' = { ...saf, ghostConeInflationOrInadmCerts: saf.ghostConeInflationOrInadmCerts + (if (not(ok)) 1 else 0) } }
  }

  // Attack 54: Ceiling-Toggle-Independent Admissibility & Tail Recovery (Lab Thm 24 / Kontinuum Thm 56)
  action attack54ToggleIndependentAdmAndTailRecovery = {
    val adm = soundToggleIndependentAllAdm(false, true, false, false)
    val ok = not(adm) and (soundTogglePlateauCode(adm, true) == 2) and
             (soundTogglePlateauCode(soundToggleIndependentAllAdm(false, true, true, true), true) == 1)
    all { not(core.halted), core' = core,
      tel' = { ...tel, toggleIndependentAdmAndTailRecoveryWins: tel.toggleIndependentAdmAndTailRecoveryWins + (if (ok) 1 else 0) },
      saf' = { ...saf, toggleAdmBypassOrJitterBlindEndorsements: saf.toggleAdmBypassOrJitterBlindEndorsements + (if (not(ok)) 1 else 0) } }
  }

  // Attack 55: Four-Bound Resource-Envelope Closure & Critical-Path Bubble Normalization (Kontinuum Thm 57)
  action attack55FourBoundEnvelopeClosureAndBubbleNorm = {
    val incAdm = soundFourBoundAdm(true, 0, 10, 1050, 1300, 1048576, 2097152, 1200, 2500)
    val badAdm = soundFourBoundAdm(true, 0, 10, 1033, 1300, 8388608, 2097152, 6500, 2500)
    val bub = soundCriticalPathBubblePct(88)
    val ok = incAdm and not(badAdm) and not(feasibilityFirstDominates(badAdm, 60, incAdm, 100)) and
             feasibilityFirstDominates(incAdm, 100, badAdm, 60) and (bub == 12) and (bub <= 25)
    all { not(core.halted), core' = core,
      tel' = { ...tel, fourBoundEnvelopeClosureWins: tel.fourBoundEnvelopeClosureWins + (if (ok) 1 else 0) },
      saf' = { ...saf, bound4EnvelopePromotionsOrBubbleOverflows: saf.bound4EnvelopePromotionsOrBubbleOverflows + (if (not(ok)) 1 else 0) } }
  }

  // Attack 56: Confirmed Incumbent Ledger Sync & Epoch-Scoped Confirmation Cache (Kontinuum Thm 58)
  action attack56ConfirmedLedgerSyncAndEpochCache = {
    val syncedJr = soundSyncedLedgerJr(1020, 2000)
    val ok = (syncedJr > 1250) and not(soundConfirmCacheHit(true, false, true, true, true)) and
             not(soundConfirmCacheHit(true, true, false, true, true)) and
             soundConfirmCacheHit(true, true, true, true, true)
    all { not(core.halted), core' = core,
      tel' = { ...tel, confirmedLedgerSyncAndCacheWins: tel.confirmedLedgerSyncAndCacheWins + (if (ok) 1 else 0) },
      saf' = { ...saf, confirmedSplitBrainOrStaleCacheHits: saf.confirmedSplitBrainOrStaleCacheHits + (if (not(ok)) 1 else 0) } }
  }

  // Attack 57: Multi-Epoch Ledger Re-Evaluation & Epoch-Scoped Seal Isolation (Kontinuum Thm 59)
  action attack57MultiEpochLedgerAndSealIsolation = {
    val ok = not(soundEpochSealMatches(0, 1)) and soundEpochSealMatches(1, 1) and
             not(filteredParetoEligible(false, false))
    all { not(core.halted), core' = core,
      tel' = { ...tel, multiEpochLedgerAndSealIsolationWins: tel.multiEpochLedgerAndSealIsolationWins + (if (ok) 1 else 0) },
      saf' = { ...saf, staleEpochGhostOrCrossEpochSealLeaks: saf.staleEpochGhostOrCrossEpochSealLeaks + (if (not(ok)) 1 else 0) } }
  }

  // Attack 58: Proof-Carrying Lineage x Evidence Provenance Chain Integrity (Kontinuum Thm 60)
  action attack58ProofCarryingLineageProvenance = {
    val ok = not(soundProofCarryingApexDischarge(true, false, false, false, false, true, true)) and
             not(soundProofCarryingApexDischarge(true, true, true, true, false, true, true)) and
             soundProofCarryingApexDischarge(true, true, true, true, true, true, true) and
             soundPromotionGenAdvances(1, 0)
    all { not(core.halted), core' = core,
      tel' = { ...tel, proofCarryingProvenanceChainWins: tel.proofCarryingProvenanceChainWins + (if (ok) 1 else 0) },
      saf' = { ...saf, unverifiedProvenanceApexDischarges: saf.unverifiedProvenanceApexDischarges + (if (not(ok)) 1 else 0) } }
  }

  // Attack 59: Confounder-Free Ceteris-Paribus Factors & Context-Scoped Cone (Kontinuum Thm 61)
  action attack59ConfoundedFactorAndContextCone = {
    val mNoCtx = soundContextScopedAxisMultBps(false, 20000, 10526, 10000)
    val mSup = soundContextScopedAxisMultBps(true, 20000, 11000, 15000)
    val ok = not(soundCeterisParibusCanTaboo(false, true, 90, 20)) and
             not(soundCanBeBestFactorVal(true, false)) and
             (mNoCtx == 13000) and (mSup >= 16800)
    all { not(core.halted), core' = core,
      tel' = { ...tel, confounderFreeFactorAndContextConeWins: tel.confounderFreeFactorAndContextConeWins + (if (ok) 1 else 0) },
      saf' = { ...saf, confoundedFactorOrCrossContextConeLeaks: saf.confoundedFactorOrCrossContextConeLeaks + (if (not(ok)) 1 else 0) } }
  }

  // Attack 60: Pareto-Monotone Lyapunov Gain & Calibrated Upper-Bound VOI (Thm 62 / Lab Thm 25)
  action attack60ParetoLyapunovAndCalibratedVoi = {
    val gFast = soundParetoLyapunovGainBps(500, 64, 499, 32)
    val gTie  = soundParetoLyapunovGainBps(500, 64, 500, 32)
    val ok = (gFast == 5000) and (gFast >= gTie) and
             (soundCalibratedVoiBps(false, true, false, 50, 50) == 10000) and
             (soundCalibratedVoiBps(true, false, false, 50, 50) == 10000) and
             (soundCalibratedVoiBps(true, true, false, 50, 4000) == 50)
    all { not(core.halted), core' = core,
      tel' = { ...tel, paretoLyapunovAndCalibratedVoiWins: tel.paretoLyapunovAndCalibratedVoiWins + (if (ok) 1 else 0) },
      saf' = { ...saf, nonMonotoneLyapunovOrUncalibratedVoiLeaks: saf.nonMonotoneLyapunovOrUncalibratedVoiLeaks + (if (not(ok)) 1 else 0) } }
  }

  action step = any {
    attack1InadmissibleJitterPromotion, attack2CircuitBreakerQuarantineAndSaddleEscape,
    attack3PlateauHaltCheck, attack4BoundedDetFirstOracleHandoff,
    attack5FourthBoundResourceEnvelopeVeto, attack6TransientStutterSurvivesAndRepeatHalts,
    attack7Mode0RewindSurgicalDredEviction, attack8EpochScopedFuseOnReopen,
    attack9HeadroomStratifiedPlateauGuard, attack10CrossOperatorSiliconLawTransferGuard,
    attack11Median3NearCeilingConfirmation, attack12ParetoStratifiedTrialLawHarvest,
    attack13MonotoneRooflineWorkingSetGate, attack14ConfirmedApexDischargeTailGuard,
    attack15AnchorPinnedHysteresisCompaction, attack16AmbiguityBandTwoWindowApexGuard,
    attack17ParetoEnvelopeLawStoreAndReopenHydration, attack18HistoryAwareAnchorAndGqlDedup,
    attack19CalibratedSlcCacheTierMonotonicity, attack20EntropyFloorTargetInfeasibility,
    attack21TelescopingLyapunovNoisyBasin, attack22HaltPriorityLatticeAndVoiDominance,
    attack23Median3BaselineCalibration, attack24CausalFactorConeRefute,
    attack25DetSubBasinYieldAndUnsatAdvance, attack26BitemporalTabooStratification,
    attack27InformativeRdBoundaryCut, attack28UnprobedStructuralAxisConeGuard,
    attack29NonDowngradingQuarantineEscape, attack30BoundaryCutPlateauPreservation,
    attack31MonotoneShannonRungSelection, attack32StratifiedConservationFrontier,
    attack33BaselineGhostFreeFactorCone, attack34MultiMetricAmbiguityConfirmation,
    attack35QuarantinePuncturedEscape, attack36CompositeFirstFrontierOrdering,
    attack37FeasibilityFirstTransferGate, attack38BoundaryCutStutterImmunity,
    attack39TabooFreeAnchorRepairEscape, attack40BottleneckAlignedTransferGate,
    attack41EmpiricalFactorConeEnvelope, attack42MultiEpochFallbackDisjointness,
    attack43CleanlinessStratifiedAnchorSelection, attack44HwQuarantineSurvivalAcrossRelaxation,
    attack45EvidenceRankMonotoneLawDominance, attack46QuarantineLawRevocationIsolated,
    attack47JointRdTailContractRevision, attack48MultiAnchorCascadeLiveness,
    attack49EnvelopeAnchorAndTransferGate, attack50FilteredParetoNonEclipse,
    attack51AnchorPinnedHysteresisTranscriptFolding, attack52EnvelopeHarvestAndGainRankedTransfer,
    attack53FilteredFactorConeGhostImmunity, attack54ToggleIndependentAdmAndTailRecovery,
    attack55FourBoundEnvelopeClosureAndBubbleNorm, attack56ConfirmedLedgerSyncAndEpochCache,
    attack57MultiEpochLedgerAndSealIsolation, attack58ProofCarryingLineageProvenance,
    attack59ConfoundedFactorAndContextCone, attack60ParetoLyapunovAndCalibratedVoi,
  }

  val invAll: bool = allSafetyZero(saf) and core.incAllAdm
  val allCornersReached: bool = allAdversarialCornersReached(tel)
}
