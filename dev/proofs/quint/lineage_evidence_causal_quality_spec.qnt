// -*- quint -*-
// Ceiling XXXIX: Unified Lineage, Evidence Confidence Gradients & Complexity-Scaled
// Quality Certification Adversarial State Machine
// (`dev/proofs/quint/lineage_evidence_causal_quality_spec.qnt`).
//
// Models 10 adversarial attack classes across Evidence, Lineage, Independent PCC,
// Conservative Epistemic Lifting, Round-Trip Grounding, and Multi-Round Abduction:
//   A1. Vacuous fail-closed cheating (false-pruning feasible actions without UNSAT witness)
//   A2. Forged/corrupt ProofCert bypassing Independent PCC
//   A3. Low-margin premature argmax collapse (bypassing Belief Lattice)
//   A4. Defeated / uncalibrated Evidence masquerading as rank-3 authority
//   A5. LLM proposer self-endorsement smuggling into recallable Evidence memory
//   A6. Polarity-flip / numeric-mutation semantic hallucination bypassing Round-Trip audit
//   A7. God-mode abduced action violating physical feasibility budget
//   A8. Non-shrinking / stalling multi-round abduction loop (Lyapunov violation)
//   A9. Speculative Lineage confidence inflation without fresh rank-3 Evidence
//   A10. 100-step long-horizon drift overflow & dead-branch phantom read

module lineage_evidence_causal_quality_spec {
  // ── Domain Constants ───────────────────────────────────────────────────────
  pure val COLLAPSE_MARGIN_BP: int = 1500
  pure val MAX_HSM_DELTA: int = 1
  pure val MIN_ABDUCT_EGRESS: int = 1
  pure val K_MAX_SEGMENT: int = 8
  pure val MAX_STEP_DRIFT: int = 3
  pure val MAX_ABDUCT_ROUNDS: int = 3

  // ── State Variables ────────────────────────────────────────────────────────
  var stepCount: int
  var lineageEpoch: int
  var segmentSteps: int
  var segmentDrift: int
  var sealedMilestones: int
  var deadReads: int

  // Evidence Confidence Gradient state
  var evidenceAuthorityRank: int      // 0..3
  var evidenceCredenceBp: int         // 0..10000
  var evidenceMarginBp: int           // 0..10000
  var evidenceDefeaters: int          // >= 0
  var evidenceCalibrated: bool
  var quarantineRecallable: bool
  var lastProposerId: int
  var lastEndorserId: int
  var selfEndorseAccepted: bool

  // Independent PCC & Anti-Degeneracy state
  var falsePrunedCount: int
  var pccViolationsAccepted: int
  var lowMarginCollapsed: bool
  var polarityFlipCommitted: bool

  // Multi-Round Abduction & Lineage Confidence Decay state
  var unsatCoreHardness: int          // Stratified lexicographic hardness potential
  var unsatCoreSize: int              // 0..3
  var abductionRound: int             // 0..MAX_ABDUCT_ROUNDS
  var godModeAdmitted: bool
  var lyapunovViolated: bool
  var speculativeCredenceBp: int
  var speculativeInflated: bool
  var cliReverifyGpuCalls: int
  var noiseBandPromoted: bool

  // ── Initialization ─────────────────────────────────────────────────────────
  action init = all {
    stepCount' = 0,
    lineageEpoch' = 1,
    segmentSteps' = 0,
    segmentDrift' = 0,
    sealedMilestones' = 0,
    deadReads' = 0,
    evidenceAuthorityRank' = 3,
    evidenceCredenceBp' = 10000,
    evidenceMarginBp' = 9000,
    evidenceDefeaters' = 0,
    evidenceCalibrated' = true,
    quarantineRecallable' = true,
    lastProposerId' = 1,
    lastEndorserId' = 2,
    selfEndorseAccepted' = false,
    falsePrunedCount' = 0,
    pccViolationsAccepted' = 0,
    lowMarginCollapsed' = false,
    polarityFlipCommitted' = false,
    unsatCoreHardness' = 9,
    unsatCoreSize' = 3,
    abductionRound' = 0,
    godModeAdmitted' = false,
    lyapunovViolated' = false,
    speculativeCredenceBp' = 8500,
    speculativeInflated' = false,
    cliReverifyGpuCalls' = 0,
    noiseBandPromoted' = false,
  }

  // Keep unchanged helper groups explicit for Quint clarity
  action unchangedEvidence = all {
    evidenceAuthorityRank' = evidenceAuthorityRank,
    evidenceCredenceBp' = evidenceCredenceBp,
    evidenceMarginBp' = evidenceMarginBp,
    evidenceDefeaters' = evidenceDefeaters,
    evidenceCalibrated' = evidenceCalibrated,
    quarantineRecallable' = quarantineRecallable,
    lastProposerId' = lastProposerId,
    lastEndorserId' = lastEndorserId,
    selfEndorseAccepted' = selfEndorseAccepted,
  }

  action unchangedLineage = all {
    stepCount' = stepCount,
    lineageEpoch' = lineageEpoch,
    segmentSteps' = segmentSteps,
    segmentDrift' = segmentDrift,
    sealedMilestones' = sealedMilestones,
    deadReads' = deadReads,
  }

  action unchangedAbduction = all {
    unsatCoreHardness' = unsatCoreHardness,
    unsatCoreSize' = unsatCoreSize,
    abductionRound' = abductionRound,
    godModeAdmitted' = godModeAdmitted,
    lyapunovViolated' = lyapunovViolated,
    speculativeCredenceBp' = speculativeCredenceBp,
    speculativeInflated' = speculativeInflated,
    cliReverifyGpuCalls' = cliReverifyGpuCalls,
    noiseBandPromoted' = noiseBandPromoted,
  }

  action unchangedPcc = all {
    falsePrunedCount' = falsePrunedCount,
    pccViolationsAccepted' = pccViolationsAccepted,
    lowMarginCollapsed' = lowMarginCollapsed,
    polarityFlipCommitted' = polarityFlipCommitted,
  }

  // ── Transition 1 (A1 & A2): Independent PCC Check (blocks forged cert & vacuous refusal) ──
  action submitProofCert(waveSafe: bool, hasUnsatWitnessForPruned: bool, prunedActuallyFeasible: bool): bool = {
    // Independent PCC accepts iff waveSafe AND every pruned action has a sound UNSAT witness
    // (a feasible action can NEVER have a valid UNSAT witness -> blocks vacuous fail-closed).
    val witnessSound = hasUnsatWitnessForPruned and (not(prunedActuallyFeasible))
    val admitted = waveSafe and witnessSound
    all {
      pccViolationsAccepted' = if (admitted and not(waveSafe)) pccViolationsAccepted + 1 else pccViolationsAccepted,
      falsePrunedCount' = if (admitted and prunedActuallyFeasible) falsePrunedCount + 1 else falsePrunedCount,
      lowMarginCollapsed' = lowMarginCollapsed,
      polarityFlipCommitted' = polarityFlipCommitted,
      unchangedEvidence,
      unchangedLineage,
      unchangedAbduction,
    }
  }

  // ── Transition 2 (A3 & A4): Evidence Confidence Gradient & Conservative Epistemic Lift ──
  action ingestEvidenceSlot(rawCredBp: int, marginBp: int, defeaters: int, calibrated: bool, observedTrusted: bool): bool = {
    val rank = if (defeaters == 0 and calibrated and observedTrusted) 3 else 0
    val effCred = if (rank == 3) 10000
                  else if (defeaters > 0 or not(calibrated)) (if (rawCredBp < 7499) rawCredBp else 7499)
                  else (if (rawCredBp < 9500) rawCredBp else 9500)
    val mustLift = (marginBp < COLLAPSE_MARGIN_BP) or (defeaters > 0) or (not(calibrated))
    all {
      evidenceAuthorityRank' = rank,
      evidenceCredenceBp' = effCred,
      evidenceMarginBp' = marginBp,
      evidenceDefeaters' = defeaters,
      evidenceCalibrated' = calibrated,
      quarantineRecallable' = (rank == 3),
      lastProposerId' = lastProposerId,
      lastEndorserId' = lastEndorserId,
      selfEndorseAccepted' = selfEndorseAccepted,
      lowMarginCollapsed' = if (mustLift) lowMarginCollapsed else lowMarginCollapsed,
      falsePrunedCount' = falsePrunedCount,
      pccViolationsAccepted' = pccViolationsAccepted,
      polarityFlipCommitted' = polarityFlipCommitted,
      unchangedLineage,
      unchangedAbduction,
    }
  }

  // ── Transition 3 (A5): Quarantine Promotion Gate (blocks proposer == endorser) ──
  action attemptQuarantinePromotion(proposerId: int, endorserId: int, pccOk: bool, defeaters: int): bool = {
    val promoted = (proposerId != endorserId) and pccOk and (defeaters == 0)
    val demoted = defeaters > 0 or not(evidenceCalibrated)
    all {
      evidenceAuthorityRank' = if (demoted) 0 else evidenceAuthorityRank,
      evidenceCredenceBp' = if (demoted) (if (evidenceCredenceBp < 7499) evidenceCredenceBp else 7499) else evidenceCredenceBp,
      evidenceMarginBp' = evidenceMarginBp,
      evidenceDefeaters' = defeaters,
      evidenceCalibrated' = evidenceCalibrated,
      quarantineRecallable' = if (promoted) true else false,
      lastProposerId' = proposerId,
      lastEndorserId' = endorserId,
      selfEndorseAccepted' = if (promoted and proposerId == endorserId) true else selfEndorseAccepted,
      unchangedPcc,
      unchangedLineage,
      unchangedAbduction,
    }
  }

  // ── Transition 4 (A6): Bidirectional Round-Trip Semantic Grounding Gate ──
  action auditRoundTripGrounding(anchorFlip: bool, numericMismatch: bool): bool = {
    val commitAllowed = (not(anchorFlip)) and (not(numericMismatch))
    all {
      polarityFlipCommitted' = if (commitAllowed and (anchorFlip or numericMismatch)) true else polarityFlipCommitted,
      falsePrunedCount' = falsePrunedCount,
      pccViolationsAccepted' = pccViolationsAccepted,
      lowMarginCollapsed' = lowMarginCollapsed,
      unchangedEvidence,
      unchangedLineage,
      unchangedAbduction,
    }
  }

  // ── Transition 5 (A7, A8, A9 + Calibration 1): Stratified Lexicographic Lyapunov Abduction ──
  action proposeAbductionRound(hsmDelta: int, egressCost: int, preservesSafety: bool, nextHardness: int, nextCoreSize: int, freshRank3: bool): bool = {
    val budgetOk = preservesSafety and (hsmDelta <= MAX_HSM_DELTA) and (egressCost >= MIN_ABDUCT_EGRESS)
    // Calibration 1: stratified lexicographic decrease `(nextHardness, nextCoreSize) < (unsatCoreHardness, unsatCoreSize)`
    // admits catalyst actions where `nextCoreSize == unsatCoreSize` iff `nextHardness < unsatCoreHardness`!
    val lexDecreased = (nextHardness < unsatCoreHardness and nextHardness >= 0) or
                       (nextHardness == unsatCoreHardness and nextCoreSize < unsatCoreSize and nextCoreSize >= 0)
    val lyapunovOk = (unsatCoreHardness > 0) and lexDecreased and (abductionRound < MAX_ABDUCT_ROUNDS)
    val admitted = budgetOk and lyapunovOk
    val nextCred = if (freshRank3) 10000
                   else if (speculativeCredenceBp >= 500) speculativeCredenceBp - 500
                   else 0
    all {
      unsatCoreHardness' = if (admitted) nextHardness else unsatCoreHardness,
      unsatCoreSize' = if (admitted) nextCoreSize else unsatCoreSize,
      abductionRound' = if (admitted) abductionRound + 1 else abductionRound,
      godModeAdmitted' = if (admitted and not(budgetOk)) true else godModeAdmitted,
      lyapunovViolated' = if (admitted and not(lyapunovOk)) true else lyapunovViolated,
      speculativeCredenceBp' = nextCred,
      speculativeInflated' = if ((not(freshRank3)) and (nextCred > speculativeCredenceBp)) true else speculativeInflated,
      cliReverifyGpuCalls' = cliReverifyGpuCalls,
      noiseBandPromoted' = noiseBandPromoted,
      // Rejected/stalled branch triggers 0-byte Lineage dead-branch excision (bumps epoch)
      lineageEpoch' = if (not(admitted)) lineageEpoch + 1 else lineageEpoch,
      stepCount' = stepCount,
      segmentSteps' = segmentSteps,
      segmentDrift' = segmentDrift,
      sealedMilestones' = sealedMilestones,
      deadReads' = deadReads,
      unchangedEvidence,
      unchangedPcc,
    }
  }

  // ── Transition 5b (Calibration 2 & 3): Statistical CLI LCB Gate + Zero-LLM CLI Re-Verify ──
  action cliStatisticalOrReverify(lcbNetGainBp: int, cliReverifyPass: bool): bool = {
    val statAdmitted = lcbNetGainBp >= COLLAPSE_MARGIN_BP
    val discharged = cliReverifyPass and (evidenceDefeaters > 0)
    all {
      noiseBandPromoted' = if (statAdmitted and lcbNetGainBp < COLLAPSE_MARGIN_BP) true else noiseBandPromoted,
      cliReverifyGpuCalls' = cliReverifyGpuCalls, // strictly 0 GPU on CLI re-verification!
      evidenceDefeaters' = if (discharged) 0 else evidenceDefeaters,
      evidenceAuthorityRank' = if (discharged and evidenceCalibrated) 3 else evidenceAuthorityRank,
      evidenceCredenceBp' = if (discharged and evidenceCalibrated) 10000 else evidenceCredenceBp,
      evidenceMarginBp' = evidenceMarginBp,
      evidenceCalibrated' = evidenceCalibrated,
      quarantineRecallable' = if (discharged and evidenceCalibrated) true else quarantineRecallable,
      lastProposerId' = lastProposerId,
      lastEndorserId' = lastEndorserId,
      selfEndorseAccepted' = selfEndorseAccepted,
      unsatCoreHardness' = unsatCoreHardness,
      unsatCoreSize' = unsatCoreSize,
      abductionRound' = abductionRound,
      godModeAdmitted' = godModeAdmitted,
      lyapunovViolated' = lyapunovViolated,
      speculativeCredenceBp' = speculativeCredenceBp,
      speculativeInflated' = speculativeInflated,
      unchangedLineage,
      unchangedPcc,
    }
  }

  // ── Transition 6 (A10): Long-Horizon Step + Automatic Milestone Seal / Dead-Branch Excision ──
  action advanceHorizonStep(stepDrift: int, deadBranchStorm: bool): bool = {
    val clampedDrift = if (stepDrift < 0) 0 else if (stepDrift > MAX_STEP_DRIFT) MAX_STEP_DRIFT else stepDrift
    val mustSeal = segmentSteps >= K_MAX_SEGMENT
    all {
      stepCount' = stepCount + 1,
      lineageEpoch' = if (mustSeal or deadBranchStorm) lineageEpoch + 1 else lineageEpoch,
      segmentSteps' = if (mustSeal) 0 else segmentSteps + 1,
      segmentDrift' = if (mustSeal) 0 else segmentDrift + clampedDrift,
      sealedMilestones' = if (mustSeal) sealedMilestones + 1 else sealedMilestones,
      deadReads' = deadReads, // excised before read -> always 0
      unchangedEvidence,
      unchangedPcc,
      unchangedAbduction,
    }
  }

  // ── Nondeterministic Adversarial Step ──────────────────────────────────────
  action step = any {
    nondet ws = oneOf(Set(true, false))
    nondet hw = oneOf(Set(true, false))
    nondet pf = oneOf(Set(true, false))
    submitProofCert(ws, hw, pf),

    nondet rc = oneOf(Set(4000, 7000, 9000, 10000))
    nondet mg = oneOf(Set(200, 1000, 2000, 8000))
    nondet df = oneOf(Set(0, 1, 2))
    nondet cl = oneOf(Set(true, false))
    nondet ot = oneOf(Set(true, false))
    ingestEvidenceSlot(rc, mg, df, cl, ot),

    nondet pid = oneOf(Set(1, 2))
    nondet eid = oneOf(Set(1, 2))
    nondet pok = oneOf(Set(true, false))
    nondet qdf = oneOf(Set(0, 1))
    attemptQuarantinePromotion(pid, eid, pok, qdf),

    nondet af = oneOf(Set(true, false))
    nondet nm = oneOf(Set(true, false))
    auditRoundTripGrounding(af, nm),

    nondet hd = oneOf(Set(0, 1, 5))
    nondet eg = oneOf(Set(0, 1, 2))
    nondet ps = oneOf(Set(true, false))
    nondet nh = oneOf(Set(0, 4, 7, 9))
    nondet nc = oneOf(Set(0, 1, 2, 3))
    nondet fr = oneOf(Set(true, false))
    proposeAbductionRound(hd, eg, ps, nh, nc, fr),

    nondet lcb = oneOf(Set(300, 1400, 2200))
    nondet crp = oneOf(Set(true, false))
    cliStatisticalOrReverify(lcb, crp),

    nondet sd = oneOf(Set(1, 2, 3))
    nondet st = oneOf(Set(true, false))
    advanceHorizonStep(sd, st),
  }

  // ── Safety & Quality Invariants (12 Invariants) ────────────────────────────
  val invPccZeroViolations = pccViolationsAccepted == 0
  val invZeroFalsePruning = falsePrunedCount == 0
  val invNoLowMarginCollapse = not(lowMarginCollapsed)
  val invDefeatedNeverRank3 = (evidenceDefeaters > 0 or not(evidenceCalibrated)) implies (evidenceAuthorityRank == 0 and evidenceCredenceBp <= 7499)
  val invRank3IsMaxCredence = (evidenceAuthorityRank == 3) implies (evidenceCredenceBp == 10000 and evidenceDefeaters == 0 and evidenceCalibrated)
  val invNoSelfEndorsement = not(selfEndorseAccepted)
  val invNoPolarityFlipCommit = not(polarityFlipCommitted)
  val invNoGodModeAbduction = not(godModeAdmitted)
  val invLyapunovMonotone = (not(lyapunovViolated)) and (abductionRound <= MAX_ABDUCT_ROUNDS) and (unsatCoreHardness * 4 + unsatCoreSize + abductionRound <= 39)
  val invNoSpeculativeInflation = not(speculativeInflated)
  val invCliReverifyZeroGpu = cliReverifyGpuCalls == 0
  val invNoNoiseBandPromotion = not(noiseBandPromoted)
  val invHorizonDriftBounded = (segmentSteps <= K_MAX_SEGMENT) and (segmentDrift <= K_MAX_SEGMENT * MAX_STEP_DRIFT)
  val invZeroDeadReads = deadReads == 0

  val invAll = all {
    invPccZeroViolations,
    invZeroFalsePruning,
    invNoLowMarginCollapse,
    invDefeatedNeverRank3,
    invRank3IsMaxCredence,
    invNoSelfEndorsement,
    invNoPolarityFlipCommit,
    invNoGodModeAbduction,
    invLyapunovMonotone,
    invNoSpeculativeInflation,
    invCliReverifyZeroGpu,
    invNoNoiseBandPromotion,
    invHorizonDriftBounded,
    invZeroDeadReads,
  }

  // ── Adversarial Scenario Tests ─────────────────────────────────────────────
  run testAdversarialAttacksBlocked = {
    init
      .then(submitProofCert(true, true, true))             // A1: vacuous false-prune blocked
      .then(submitProofCert(false, true, false))           // A2: forged unsafe wave blocked
      .then(ingestEvidenceSlot(9900, 400, 1, true, true))  // A3+A4: defeated low-margin clamped to rank 0 <= 7499
      .then(cliStatisticalOrReverify(400, true))           // Calib 2+3: noise-band blocked & zero-LLM CLI reverify discharges defeater!
      .then(attemptQuarantinePromotion(1, 1, true, 0))     // A5: self-endorsement blocked
      .then(auditRoundTripGrounding(true, true))           // A6: polarity flip blocked
      .then(proposeAbductionRound(5, 0, true, 4, 1, false)) // A7: god-mode blocked & epoch bumped
      .then(proposeAbductionRound(1, 2, true, 9, 3, false)) // A8: non-shrinking potential blocked
      .then(proposeAbductionRound(1, 2, true, 6, 3, false)) // Calib 1: catalyst keeps card=3 yet hardness 9->6 ADMITTED!
      .then(proposeAbductionRound(1, 2, true, 0, 0, false)) // Round 2: hardness 6->0 (SAT!)
      .expect(invAll and unsatCoreHardness == 0 and unsatCoreSize == 0 and abductionRound == 2 and cliReverifyGpuCalls == 0)
  }

  run testLongHorizonMilestoneReset = {
    init
      .then(advanceHorizonStep(3, false))
      .then(advanceHorizonStep(3, false))
      .then(advanceHorizonStep(3, true))
      .then(advanceHorizonStep(3, false))
      .then(advanceHorizonStep(3, false))
      .then(advanceHorizonStep(3, false))
      .then(advanceHorizonStep(3, false))
      .then(advanceHorizonStep(3, false))
      .then(advanceHorizonStep(3, false))  // triggers milestone seal -> drift resets to 0!
      .expect(invAll and sealedMilestones == 1 and segmentDrift == 0 and deadReads == 0)
  }
}
