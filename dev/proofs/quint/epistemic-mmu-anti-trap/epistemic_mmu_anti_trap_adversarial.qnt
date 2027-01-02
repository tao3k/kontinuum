// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Transition-Rule Mutants for `epistemic_mmu_anti_trap.qnt`
// (Red-Line B compliant: EVERY mutant weakens an actual firewall guard).

module epistemic_mmu_anti_trap_adversarial {
  import epistemic_mmu_anti_trap.* from "./epistemic_mmu_anti_trap"

  // Mutant M1: Coupled feedback rollback omits quarantine latch -> runaway loop (> MAX_ROLLBACKS)!
  action buggyRollbackNoCircuitBreaker: bool = all {
    (symEscapeEnabled or gdnApproxEnabled),
    val nextR = consecutiveRollbacks + 1
    all {
      consecutiveRollbacks' = nextR,
      quarantined' = false, // BUG: never latches!
      runawayLoopFault' = (runawayLoopFault or nextR > MAX_ROLLBACKS),
      idwrEnabled' = idwrEnabled,
      gdnApproxEnabled' = gdnApproxEnabled,
      symEscapeEnabled' = symEscapeEnabled,
      breakerTrips' = breakerTrips,
      prodHeaderVerified' = prodHeaderVerified,
      realWeightCalibrated' = realWeightCalibrated,
      empiricalKlMilli' = empiricalKlMilli,
      e2eGainPct' = e2eGainPct,
      plainTextOverheadPct' = plainTextOverheadPct,
      approxPromotedDefaultOn' = approxPromotedDefaultOn,
      baselineBroken' = baselineBroken,
      quarantinedFireFault' = quarantinedFireFault,
      uncalibratedApproxFault' = uncalibratedApproxFault,
      badPromotionFault' = badPromotionFault,
      exactBaselineSteps' = exactBaselineSteps,
    }
  }

  // Mutant M2: Baseline depends on IDWR being enabled -> unilateral toggle breaks baseline!
  action buggyBaselineCoupledToIdwr: bool = all {
    baselineBroken' = (baselineBroken or not(idwrEnabled)),
    exactBaselineSteps' = exactBaselineSteps + 1,
    idwrEnabled' = idwrEnabled,
    gdnApproxEnabled' = gdnApproxEnabled,
    symEscapeEnabled' = symEscapeEnabled,
    consecutiveRollbacks' = consecutiveRollbacks,
    quarantined' = quarantined,
    breakerTrips' = breakerTrips,
    prodHeaderVerified' = prodHeaderVerified,
    realWeightCalibrated' = realWeightCalibrated,
    empiricalKlMilli' = empiricalKlMilli,
    e2eGainPct' = e2eGainPct,
    plainTextOverheadPct' = plainTextOverheadPct,
    approxPromotedDefaultOn' = approxPromotedDefaultOn,
    runawayLoopFault' = runawayLoopFault,
    quarantinedFireFault' = quarantinedFireFault,
    uncalibratedApproxFault' = uncalibratedApproxFault,
    badPromotionFault' = badPromotionFault,
  }

  // Mutant M3: Symbolic Escape re-enables while circuit breaker is still quarantined!
  action buggyEnableEscapeWhileQuarantined: bool = all {
    symEscapeEnabled' = true,
    quarantinedFireFault' = (quarantinedFireFault or quarantined),
    idwrEnabled' = idwrEnabled,
    gdnApproxEnabled' = gdnApproxEnabled,
    consecutiveRollbacks' = consecutiveRollbacks,
    quarantined' = quarantined,
    breakerTrips' = breakerTrips,
    prodHeaderVerified' = prodHeaderVerified,
    realWeightCalibrated' = realWeightCalibrated,
    empiricalKlMilli' = empiricalKlMilli,
    e2eGainPct' = e2eGainPct,
    plainTextOverheadPct' = plainTextOverheadPct,
    approxPromotedDefaultOn' = approxPromotedDefaultOn,
    baselineBroken' = baselineBroken,
    runawayLoopFault' = runawayLoopFault,
    uncalibratedApproxFault' = uncalibratedApproxFault,
    badPromotionFault' = badPromotionFault,
    exactBaselineSteps' = exactBaselineSteps,
  }

  // Mutant M4: GDN approx enabled WITHOUT real-weight calibration (Verification Theater!).
  action buggyEnableUncalibratedGdnApprox: bool = all {
    not(quarantined),
    gdnApproxEnabled' = true,
    uncalibratedApproxFault' = (uncalibratedApproxFault or not(realWeightCalibrated)),
    idwrEnabled' = idwrEnabled,
    symEscapeEnabled' = symEscapeEnabled,
    consecutiveRollbacks' = consecutiveRollbacks,
    quarantined' = quarantined,
    breakerTrips' = breakerTrips,
    prodHeaderVerified' = prodHeaderVerified,
    realWeightCalibrated' = realWeightCalibrated,
    empiricalKlMilli' = empiricalKlMilli,
    e2eGainPct' = e2eGainPct,
    plainTextOverheadPct' = plainTextOverheadPct,
    approxPromotedDefaultOn' = approxPromotedDefaultOn,
    baselineBroken' = baselineBroken,
    runawayLoopFault' = runawayLoopFault,
    quarantinedFireFault' = quarantinedFireFault,
    badPromotionFault' = badPromotionFault,
    exactBaselineSteps' = exactBaselineSteps,
  }

  // Mutant M5: Promotes approx to `default_on` ignoring E2E ablation & plain-text regression!
  action buggyPromoteIgnoringAblation: bool = all {
    realWeightCalibrated,
    empiricalKlMilli <= 15,
    approxPromotedDefaultOn' = true,
    badPromotionFault' = (badPromotionFault or e2eGainPct < 10 or plainTextOverheadPct > 2),
    idwrEnabled' = idwrEnabled,
    gdnApproxEnabled' = gdnApproxEnabled,
    symEscapeEnabled' = symEscapeEnabled,
    consecutiveRollbacks' = consecutiveRollbacks,
    quarantined' = quarantined,
    breakerTrips' = breakerTrips,
    prodHeaderVerified' = prodHeaderVerified,
    realWeightCalibrated' = realWeightCalibrated,
    empiricalKlMilli' = empiricalKlMilli,
    e2eGainPct' = e2eGainPct,
    plainTextOverheadPct' = plainTextOverheadPct,
    baselineBroken' = baselineBroken,
    runawayLoopFault' = runawayLoopFault,
    quarantinedFireFault' = quarantinedFireFault,
    uncalibratedApproxFault' = uncalibratedApproxFault,
    exactBaselineSteps' = exactBaselineSteps,
  }

  // --- Adversarial Mutant Execution Tests ---

  run mutantM1RunawayFeedbackNoBreakerTest = {
    init
      .then(enableSymEscape)
      .then(buggyRollbackNoCircuitBreaker)
      .then(buggyRollbackNoCircuitBreaker)
      .then(buggyRollbackNoCircuitBreaker)
      .expect(not(invAll) and runawayLoopFault)
  }

  run mutantM2BaselineCoupledToIdwrTest = {
    init
      .then(toggleIdwr(false))
      .then(buggyBaselineCoupledToIdwr)
      .expect(not(invAll) and baselineBroken)
  }

  run mutantM3EscapeFiresWhileQuarantinedTest = {
    init
      .then(enableSymEscape)
      .then(coupledFeedbackRollback)
      .then(coupledFeedbackRollback)
      .then(buggyEnableEscapeWhileQuarantined)
      .expect(not(invAll) and quarantinedFireFault)
  }

  run mutantM4UncalibratedApproxPromotionTest = {
    init
      .then(buggyEnableUncalibratedGdnApprox)
      .expect(not(invAll) and uncalibratedApproxFault)
  }

  run mutantM5MicrobenchOnlyPromotionViolatesAblationTest = {
    init
      .then(recordRealWeightCalibration(6))
      .then(recordE2eAblation(2, 18)) // 2% E2E gain, 18% plain-text regression!
      .then(buggyPromoteIgnoringAblation)
      .expect(not(invAll) and badPromotionFault)
  }

  // Mutant M6: Subsequent E2E regression fails to auto-demote sticky `default_on`!
  action buggyRecordAblationStickyPromotion(gain: int, ptOverhead: int): bool = all {
    gain >= 0,
    ptOverhead >= 0,
    e2eGainPct' = gain,
    plainTextOverheadPct' = ptOverhead,
    approxPromotedDefaultOn' = approxPromotedDefaultOn, // BUG: stays true on regression!
    idwrEnabled' = idwrEnabled,
    gdnApproxEnabled' = gdnApproxEnabled,
    symEscapeEnabled' = symEscapeEnabled,
    consecutiveRollbacks' = consecutiveRollbacks,
    quarantined' = quarantined,
    breakerTrips' = breakerTrips,
    prodHeaderVerified' = prodHeaderVerified,
    realWeightCalibrated' = realWeightCalibrated,
    empiricalKlMilli' = empiricalKlMilli,
    baselineBroken' = baselineBroken,
    runawayLoopFault' = runawayLoopFault,
    quarantinedFireFault' = quarantinedFireFault,
    uncalibratedApproxFault' = uncalibratedApproxFault,
    badPromotionFault' = badPromotionFault,
    exactBaselineSteps' = exactBaselineSteps,
  }

  run mutantM6StickyPromotionOnRegressionTest = {
    init
      .then(recordRealWeightCalibration(6))
      .then(recordE2eAblation(24, 1))
      .then(promoteApproxDefaultOn)
      .then(buggyRecordAblationStickyPromotion(2, 15))
      .expect(not(invAll) and not(invPromotionRequiresAblation))
  }

  // Positive full recovery round-trip witness:
  // calibrate -> ablate -> promote -> enable -> 2 rollbacks trip breaker ->
  // exact baseline runs cleanly while quarantined -> clean epoch reset!
  run validCircuitBreakerQuarantineAndRecoveryTest = {
    init
      .then(recordRealWeightCalibration(6))
      .then(recordE2eAblation(28, 1))
      .then(promoteApproxDefaultOn)
      .then(enableGdnApprox)
      .then(enableSymEscape)
      .then(coupledFeedbackRollback)
      .then(coupledFeedbackRollback) // trips quarantine & disables approx/escape!
      .then(runExactBaselineStep)    // exact baseline unaffected!
      .then(cleanEpochResetQuarantine)
      .expect(invAll and breakerTrips == 1 and not(quarantined) and exactBaselineSteps == 1)
  }
}
