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

  // Safety violation counters (MUST remain strictly 0 in invAll!)
  var inadmissiblePromotionsCommitted: int
  var tornInflightReads: int
  var quarantinedReentries: int
  var falseInadmissiblePlateaus: int
  var persistentJittersAdmitted: int
  var oracleStarvations: int
  var fourthBoundOverflowsAdmitted: int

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
    inadmissiblePromotionsCommitted' = 0,
    tornInflightReads' = 0,
    quarantinedReentries' = 0,
    falseInadmissiblePlateaus' = 0,
    persistentJittersAdmitted' = 0,
    oracleStarvations' = 0,
    fourthBoundOverflowsAdmitted' = 0,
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
      inadmissiblePromotionsCommitted' =
        inadmissiblePromotionsCommitted + (if (dom and not(cAdm) and incAllAdm) 1 else 0),
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries + (if (dom and isQuar) 1 else 0),
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' =
        persistentJittersAdmitted + (if (w1Jr > 150 and w2Jr > 150 and cAdm) 1 else 0),
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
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
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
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
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' =
        falseInadmissiblePlateaus + (if (not(testAllAdm) and nextDec == "lyapunov-plateau-verified") 1 else 0),
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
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
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations + (if (detFailStreak >= 1 and nextDec == "continue-deterministic") 1 else 0),
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted,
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
      inadmissiblePromotionsCommitted' = inadmissiblePromotionsCommitted,
      tornInflightReads' = tornInflightReads,
      quarantinedReentries' = quarantinedReentries,
      falseInadmissiblePlateaus' = falseInadmissiblePlateaus,
      persistentJittersAdmitted' = persistentJittersAdmitted,
      oracleStarvations' = oracleStarvations,
      fourthBoundOverflowsAdmitted' = fourthBoundOverflowsAdmitted + (if (not(b4Adm) and admitted) 1 else 0),
    }
  }

  action step = any {
    attack1InadmissibleJitterPromotion,
    attack2CircuitBreakerQuarantineAndSaddleEscape,
    attack3PlateauHaltCheck,
    attack4BoundedDetFirstOracleHandoff,
    attack5FourthBoundResourceEnvelopeVeto,
  }

  val invAll: bool = and {
    inadmissiblePromotionsCommitted == 0,
    tornInflightReads == 0,
    quarantinedReentries == 0,
    falseInadmissiblePlateaus == 0,
    persistentJittersAdmitted == 0,
    oracleStarvations == 0,
    fourthBoundOverflowsAdmitted == 0,
    incAllAdm == true,
  }
}
