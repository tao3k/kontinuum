// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Comprehensive Red-Team vs Blue-Team Adversarial Fault-Injection & Negative-Control
// Mutant Suite for RFC-0004 (`epistemic_mvcc_three_axioms_adversarial.qnt`).
//
// Verifies:
//   - 3 Positive Multi-Subgoal `<think> <-> ASCENT <-> MVCC <-> L0` Lifecycle Proofs.
//   - 16 Red-Team Negative-Control Mutants spanning ALL First-Order, Second-Order,
//     and Live `<think>/ASCENT/EMMU/L0` Cross-Plane Fault Lines (each MUST
//     deterministically falsify its exact target invariant and `invAll`!).

module epistemic_mvcc_three_axioms_adversarial {
  import epistemic_mvcc_three_axioms.* from "./epistemic_mvcc_three_axioms"

  // Helper preserving unchanged state fields cleanly for targeted Red-Team mutant actions
  action keepUnchangedExcept(
      swaV: int, preV: int, kvV: int, bigV: int,
      partV: int, rankV: int, aliasV: int, floorV: int, vsyncV: int, rawMatV: int,
      dogV: int, oodV: int, negV: int, epBigV: int, l0V: int, slashV: int, forgeV: int): bool = all {
    activeCut' = activeCut,
    swaBlindViolations' = swaV,
    preSoftcapDriftViolations' = preV,
    partitionMassViolations' = partitionMassViolations,
    kvBisimulationViolations' = kvV,
    bigramFabricationViolations' = bigV,
    lastDeltaRopeExact' = lastDeltaRopeExact,
    inEpistemicTx' = inEpistemicTx,
    txTier' = txTier,
    savedSnapshot' = savedSnapshot,
    scratchDepth' = scratchDepth,
    foldedSubgoalsCount' = foldedSubgoalsCount,
    sseFlushedPos' = sseFlushedPos,
    committedToolPos' = committedToolPos,
    lastVsyncSliceUs' = lastVsyncSliceUs,
    partialRollbackViolations' = partV,
    wyRankOverflowViolations' = rankV,
    wyScratchAliasViolations' = aliasV,
    floorOrRoleViolations' = floorV,
    vsyncBudgetViolations' = vsyncV,
    rawMatrixCrossModelViolations' = rawMatV,
    lastCapsuleBytes' = lastCapsuleBytes,
    lineageEpoch' = lineageEpoch,
    accumulatedProofRisk' = accumulatedProofRisk,
    activeHypCount' = activeHypCount,
    haltedShortCircuit' = haltedShortCircuit,
    graduatedL0Count' = graduatedL0Count,
    dogmaticPrematureHalts' = dogV,
    oodMiscalibrationViolations' = oodV,
    closedWorldNegationViolations' = negV,
    staleEpochOrBignumViolations' = epBigV,
    uncertifiedL0PromotionViolations' = l0V,
    unsatDeadlockViolations' = unsatDeadlockViolations,
    falseByzantineSlashes' = slashV,
    uncaughtByzantineForgeries' = forgeV,
    tieReanchorCount' = tieReanchorCount,
    cegarBacktrackCount' = cegarBacktrackCount,
  }

  // =========================================================================
  // 3 POSITIVE END-TO-END `<think> <-> ASCENT <-> MVCC <-> L0` LIFECYCLE PROOFS
  // =========================================================================

  run positiveMultiSubgoalDeepThinkFoldAndL0GraduationTest = {
    init
      // 1. Excised `<think>` / cross-session mount with post-softcap `mu_C^(2)` & joint (K,V)
      .then(stepEmuuCompactOrCrossMount(3456, 512, 832, 2900, 395, 12, 10, 8, 1))
      // 2. Subgoal 1: 600 exploratory `<think>` tokens folded into 25-token lemma (pos: 499 -> 524)
      .then(stepBeginSubgoalThinkTx(600, 1200))
      .then(stepCommitSubgoalWyFold(25, true))
      // 3. Subgoal 2: 600 exploratory `<think>` tokens folded into 25-token lemma (pos: 524 -> 549)
      .then(stepBeginSubgoalThinkTx(600, 1100))
      .then(stepCommitSubgoalWyFold(25, true))
      // 4. Subgoal 3: narrow 12-token speculative tree (`<= 16` -> Tier-1 SLC) folded into 15-token lemma (549 -> 564)
      .then(stepBeginSubgoalThinkTx(12, 900))
      .then(stepCommitSubgoalWyFold(15, true))
      // 5. UNSAT contradiction caught by ASCENT -> CEGAR culprit rewind bumps `lineageEpoch: 1 -> 2`
      .then(stepAscentConformalGate(1, 60, 4, 2, 30, 15, 160, false, false, 280, true))
      // 6. Risk-certified proof with Tier-0 CompletenessWitness on negated guard -> `</think>` short-circuit!
      .then(stepAscentConformalGate(2, 60, 5, 1, 30, 15, 160, true, true, 280, false))
      // 7. Probationary Upward Compilation (`cleanHits = 3`, `fwhtDist = 8 <= 16`, `epoch = 2`) -> L0 Morphism TLB!
      .then(stepPromoteL2ThinkToL0Morphism(3, true, 8, 2))
      // 8. Heterogeneous tight-margin tie (`10 <= 30`) -> TIE_REANCHOR (`0` false slash) + forgery caught (`100%`)
      .then(stepVerifyHeterogeneousBladeWitness(false, 10, 12, false))
      .then(stepVerifyHeterogeneousBladeWitness(false, 120, 15, true))
      .expect(
        invAll and
        (foldedSubgoalsCount == 3) and
        (activeCut.pos == 564) and
        haltedShortCircuit and
        (graduatedL0Count == 1) and
        (cegarBacktrackCount == 1) and
        (lineageEpoch == 2) and
        (tieReanchorCount == 1)
      )
  }

  run positiveOodAndUnwitnessedNegationBlockedFromPrematureHaltTest = {
    init
      // 20-hop medium-confidence chain (`20 * 75 = 1500 > 105`) refused
      .then(stepAscentConformalGate(1, 60, 3, 20, 60, 15, 150, false, false, 280, false))
      // OOD overconfident projection (`mahal = 420 > 300`) refused fail-closed even at 1 hyp!
      .then(stepAscentConformalGate(1, 60, 3, 1, 20, 10, 420, false, false, 280, false))
      // Stratified negation `!vuln(X)` without CompletenessWitness (`omitRisk = 280 > 105`) refused!
      .then(stepAscentConformalGate(1, 60, 3, 0, 20, 10, 140, true, false, 280, false))
      .expect(invAll and not(haltedShortCircuit))
  }

  run positiveCrossModelCanonicalLemmaCapsuleRehydrationTest = {
    init
      .then(stepMountCanonicalCapsule(false, 128, 24))
      .expect(invAll and (lastCapsuleBytes == 640) and (lastCapsuleBytes <= 2048))
  }

  // =========================================================================
  // 16 RED-TEAM NEGATIVE-CONTROL MUTANTS (EACH MUST FALSIFY ITS INVARIANT!)
  // =========================================================================

  run mutant01RawP0SwaBlindCaughtTest = {
    init
      .then(keepUnchangedExcept(1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invAxiom1SwaSurvivalAndDeltaRope) and not(invAll))
  }

  run mutant02PreSoftcapLogMassDeficitCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invAxiom1PostSoftcapSecondOrderBoltzmann) and not(invAll))
  }

  run mutant03KOnlyMergeAntitheticValueCancelCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invAxiom1JointKvBisimulationSafe) and not(invAll))
  }

  run mutant04SingletonFakeBigramOffsetCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invAxiom1SpanContiguousBigramSafe) and not(invAll))
  }

  run mutant05MissingShortConv1dRingSeamShockCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invAxiom2CompleteTernaryMvccRollback) and not(invAll))
  }

  run mutant06WyMaxRank16Tier1OverflowCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invAxiom2TwoTierWyRankAndVsyncSafe) and not(invAll))
  }

  run mutant07WyOutputScratchBufferAliasCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invAxiom2DisjointWyScratchSafe) and not(invAll))
  }

  run mutant08RewindBelowUnifiedToolFloorOrRawInThinkRoleCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invAxiom2UnifiedFloorAndRoleBoundarySafe) and not(invAll))
  }

  run mutant09Vsync120HzFrameQuantumOverrunCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invAxiom2TwoTierWyRankAndVsyncSafe) and not(invAll))
  }

  run mutant10CrossModelRawGdnMatrixCopyCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invAxiom2CanonicalCapsuleCompactAndModelSafe) and not(invAll))
  }

  run mutant11MultiHopMinMarginDogmaticPrematureHaltCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0))
      .expect(not(invAxiom3NoDogmaticPrematureHalt) and not(invAll))
  }

  run mutant12OodOverconfidentMiscalibrationHaltCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0))
      .expect(not(invAxiom3ConformalOodFailClosedSafe) and not(invAll))
  }

  run mutant13ClosedWorldNegationZeroRiskOmissionCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0))
      .expect(not(invAxiom3OpenWorldNegationWitnessSafe) and not(invAll))
  }

  run mutant14StaleLineageEpochOr61BitGambitBignumCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0))
      .expect(not(invAxiom3EpochFenceAndGambit60BitSafe) and not(invAll))
  }

  run mutant15UncertifiedL2ToL0MorphismPromotionPoisonCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0))
      .expect(not(invAxiom3L0UpwardCompilationFirewallSafe) and not(invAll))
  }

  run mutant16BitHashFalseSlashAndByzantineForgeryCaughtTest = {
    init
      .then(keepUnchangedExcept(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1))
      .expect(
        not(invAxiom3NoUnsatDeadlockAndZeroFalseSlash) and
        not(invAxiom3FullByzantineForgeryDetection) and
        not(invAll)
      )
  }
}
