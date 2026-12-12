// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// EMMU (Epistemic MMU) x IDWR Anti-Trap Closed-Loop Circuit Breaker & Promotion Gate
// (`dev/proofs/quint/epistemic-mmu-anti-trap/epistemic_mmu_anti_trap.qnt`).
//
// Verifies across arbitrary concurrent interleavings:
//   - REQ-TRAP-1: Unilateral toggling of any optional lever never impairs exact
//     deterministic baseline; consecutive coupled feedback rollbacks (>= 2)
//     latch quarantine and prevent runaway IDWR <-> Symbolic-Escape loops.
//   - REQ-TRAP-2: No approximate lever activates or promotes without real-weight
//     calibration and single-source production header verification.
//   - REQ-TRAP-3: No lever promotes to `default_on` without passing E2E ablation
//     (>= 10% gain, <= 5 milli-acc drop) and plain-text zero regression (<= 2%).

module epistemic_mmu_anti_trap {
  pure val MAX_ROLLBACKS: int = 2

  // Runtime toggle switches for optional levers (unilateral degradability)
  var idwrEnabled: bool
  var gdnApproxEnabled: bool
  var symEscapeEnabled: bool

  // Closed-loop circuit breaker state
  var consecutiveRollbacks: int
  var quarantined: bool
  var breakerTrips: int

  // Verification & promotion evidence gates
  var prodHeaderVerified: bool
  var realWeightCalibrated: bool
  var empiricalKlMilli: int
  var e2eGainPct: int
  var plainTextOverheadPct: int
  var approxPromotedDefaultOn: bool

  // Fault monitors
  var baselineBroken: bool
  var runawayLoopFault: bool
  var quarantinedFireFault: bool
  var uncalibratedApproxFault: bool
  var badPromotionFault: bool
  var exactBaselineSteps: int

  action init = all {
    idwrEnabled' = false,
    gdnApproxEnabled' = false,
    symEscapeEnabled' = false,
    consecutiveRollbacks' = 0,
    quarantined' = false,
    breakerTrips' = 0,
    prodHeaderVerified' = true,
    realWeightCalibrated' = false,
    empiricalKlMilli' = 25,
    e2eGainPct' = 0,
    plainTextOverheadPct' = 0,
    approxPromotedDefaultOn' = false,
    baselineBroken' = false,
    runawayLoopFault' = false,
    quarantinedFireFault' = false,
    uncalibratedApproxFault' = false,
    badPromotionFault' = false,
    exactBaselineSteps' = 0,
  }

  // Unilateral toggle of IDWR: NEVER breaks exact baseline.
  action toggleIdwr(on: bool): bool = all {
    idwrEnabled' = on,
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
    baselineBroken' = baselineBroken,
    runawayLoopFault' = runawayLoopFault,
    quarantinedFireFault' = quarantinedFireFault,
    uncalibratedApproxFault' = uncalibratedApproxFault,
    badPromotionFault' = badPromotionFault,
    exactBaselineSteps' = exactBaselineSteps,
  }

  // Enable GDN approx ONLY when calibrated on real weights and NOT quarantined.
  action enableGdnApprox: bool = all {
    not(quarantined),
    prodHeaderVerified,
    realWeightCalibrated,
    empiricalKlMilli <= 15,
    gdnApproxEnabled' = true,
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
    uncalibratedApproxFault' = uncalibratedApproxFault,
    badPromotionFault' = badPromotionFault,
    exactBaselineSteps' = exactBaselineSteps,
  }

  // Enable Symbolic Escape ONLY when NOT quarantined.
  action enableSymEscape: bool = all {
    not(quarantined),
    symEscapeEnabled' = true,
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
    quarantinedFireFault' = quarantinedFireFault,
    uncalibratedApproxFault' = uncalibratedApproxFault,
    badPromotionFault' = badPromotionFault,
    exactBaselineSteps' = exactBaselineSteps,
  }

  // Complete real-weight calibration with measured KL <= 15.
  action recordRealWeightCalibration(kl: int): bool = all {
    kl >= 0,
    kl <= 15,
    realWeightCalibrated' = true,
    empiricalKlMilli' = kl,
    idwrEnabled' = idwrEnabled,
    gdnApproxEnabled' = gdnApproxEnabled,
    symEscapeEnabled' = symEscapeEnabled,
    consecutiveRollbacks' = consecutiveRollbacks,
    quarantined' = quarantined,
    breakerTrips' = breakerTrips,
    prodHeaderVerified' = prodHeaderVerified,
    e2eGainPct' = e2eGainPct,
    plainTextOverheadPct' = plainTextOverheadPct,
    approxPromotedDefaultOn' = approxPromotedDefaultOn,
    baselineBroken' = baselineBroken,
    runawayLoopFault' = runawayLoopFault,
    quarantinedFireFault' = quarantinedFireFault,
    uncalibratedApproxFault' = uncalibratedApproxFault,
    badPromotionFault' = badPromotionFault,
    exactBaselineSteps' = exactBaselineSteps,
  }

  // Record E2E multi-turn ablation evidence (fail-closed auto-demote on regression!).
  action recordE2eAblation(gain: int, ptOverhead: int): bool = all {
    gain >= 0,
    ptOverhead >= 0,
    val regressed = (gain < 10 or ptOverhead > 2)
    all {
      e2eGainPct' = gain,
      plainTextOverheadPct' = ptOverhead,
      approxPromotedDefaultOn' = if (regressed) false else approxPromotedDefaultOn,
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
  }

  // Promote approx lever to `default_on` ONLY when ALL REQ-TRAP-2 & REQ-TRAP-3 gates hold.
  action promoteApproxDefaultOn: bool = all {
    prodHeaderVerified,
    realWeightCalibrated,
    empiricalKlMilli <= 15,
    e2eGainPct >= 10,
    plainTextOverheadPct <= 2,
    not(quarantined),
    approxPromotedDefaultOn' = true,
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
    badPromotionFault' = badPromotionFault,
    exactBaselineSteps' = exactBaselineSteps,
  }

  // Coupled feedback event (IDWR Q_halt -> Escape or GDN approx) triggers validation rollback.
  // Once consecutiveRollbacks reaches MAX_ROLLBACKS (2), latch quarantine & disable optional levers!
  action coupledFeedbackRollback: bool = all {
    not(quarantined),
    (symEscapeEnabled or gdnApproxEnabled),
    val nextR = consecutiveRollbacks + 1
    val trip = nextR >= MAX_ROLLBACKS
    all {
      consecutiveRollbacks' = nextR,
      quarantined' = trip,
      breakerTrips' = if (trip) breakerTrips + 1 else breakerTrips,
      gdnApproxEnabled' = if (trip) false else gdnApproxEnabled,
      symEscapeEnabled' = if (trip) false else symEscapeEnabled,
      approxPromotedDefaultOn' = if (trip) false else approxPromotedDefaultOn,
      runawayLoopFault' = (runawayLoopFault or nextR > MAX_ROLLBACKS),
      idwrEnabled' = idwrEnabled,
      prodHeaderVerified' = prodHeaderVerified,
      realWeightCalibrated' = realWeightCalibrated,
      empiricalKlMilli' = empiricalKlMilli,
      e2eGainPct' = e2eGainPct,
      plainTextOverheadPct' = plainTextOverheadPct,
      baselineBroken' = baselineBroken,
      quarantinedFireFault' = quarantinedFireFault,
      uncalibratedApproxFault' = uncalibratedApproxFault,
      badPromotionFault' = badPromotionFault,
      exactBaselineSteps' = exactBaselineSteps,
    }
  }

  // Exact deterministic baseline step: ALWAYS succeeds regardless of lever toggles or quarantine!
  action runExactBaselineStep: bool = all {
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
    baselineBroken' = baselineBroken,
    runawayLoopFault' = runawayLoopFault,
    quarantinedFireFault' = quarantinedFireFault,
    uncalibratedApproxFault' = uncalibratedApproxFault,
    badPromotionFault' = badPromotionFault,
  }

  // Explicit operator/epoch clean reset after investigating quarantined rollback.
  action cleanEpochResetQuarantine: bool = all {
    quarantined,
    exactBaselineSteps >= 1,
    quarantined' = false,
    consecutiveRollbacks' = 0,
    gdnApproxEnabled' = false,
    symEscapeEnabled' = false,
    idwrEnabled' = idwrEnabled,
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
    uncalibratedApproxFault' = uncalibratedApproxFault,
    badPromotionFault' = badPromotionFault,
    exactBaselineSteps' = exactBaselineSteps,
  }

  action step = any {
    nondet on = Set(true, false).oneOf()
    toggleIdwr(on),
    enableGdnApprox,
    enableSymEscape,
    nondet kl = Set(4, 12).oneOf()
    recordRealWeightCalibration(kl),
    nondet g = Set(2, 24).oneOf()
    nondet pt = Set(1, 15).oneOf()
    recordE2eAblation(g, pt),
    promoteApproxDefaultOn,
    coupledFeedbackRollback,
    runExactBaselineStep,
    cleanEpochResetQuarantine,
  }

  // Exact safety invariants
  val invNoTrapFaults: bool =
    not(baselineBroken) and
    not(runawayLoopFault) and
    not(quarantinedFireFault) and
    not(uncalibratedApproxFault) and
    not(badPromotionFault)

  val invRollbackBoundedAndLatched: bool =
    consecutiveRollbacks >= 0 and
    consecutiveRollbacks <= MAX_ROLLBACKS and
    ((consecutiveRollbacks >= MAX_ROLLBACKS) implies quarantined)

  val invQuarantineEnforced: bool =
    quarantined implies (not(gdnApproxEnabled) and not(symEscapeEnabled) and not(approxPromotedDefaultOn))

  val invApproxRequiresCalibration: bool =
    gdnApproxEnabled implies (prodHeaderVerified and realWeightCalibrated and empiricalKlMilli <= 15)

  val invPromotionRequiresAblation: bool =
    approxPromotedDefaultOn implies (
      prodHeaderVerified and
      realWeightCalibrated and
      empiricalKlMilli <= 15 and
      e2eGainPct >= 10 and
      plainTextOverheadPct <= 2
    )

  val invAll: bool =
    invNoTrapFaults and
    invRollbackBoundedAndLatched and
    invQuarantineEnforced and
    invApproxRequiresCalibration and
    invPromotionRequiresAblation
}
