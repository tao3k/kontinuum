// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Team vs Blue-Team Adversarial Fault-Injection & Negative-Control Mutant
// Suite for RFC-0004 (`epistemic_mvcc_three_axioms_adversarial.qnt`).
//
// Verifies:
//   - 3 Positive End-to-End Blue-Team Algebraic Lifecycle Traces (`invAll == true`).
//   - 8 Red-Team Negative-Control Mutants across Fault Lines 1, 2, 3, and 4
//     (each MUST deterministically falsify its target invariant and `invAll`!).

module epistemic_mvcc_three_axioms_adversarial {
  import epistemic_mvcc_three_axioms.* from "./epistemic_mvcc_three_axioms"

  // =========================================================================
  // POSITIVE END-TO-END BLUE-TEAM LIFECYCLE PROOFS
  // =========================================================================

  run positiveThreeAxiomsEndToEndLifecycleTest = {
    init
      // 1. Cross-Session EMUU mount (`p0=3456 -> pl=512`, `832` slots, post-softcap `ln|C|`)
      .then(stepEmuuCompactOrCrossMount(3456, 512, 832, 58, 2900, 407))
      // 2. Narrow speculative tree (`depth=12 <= 16` -> Tier-1 SLC Delta) + WY-Fold commit
      .then(stepBeginEpistemicTx(12))
      .then(stepCommitEpistemicTxWyFold(8))
      // 3. Deep 600-step dirty scratchpad (`depth=600 > 16` -> Tier-2 CoW Slab) + B=25 WY-Fold
      .then(stepBeginEpistemicTx(600))
      .then(stepCommitEpistemicTxWyFold(25))
      // 4. Cross-Model (`4B -> 26B`) `< 2 KB` Canonical Epistemic Capsule rehydration
      .then(stepMountCanonicalCapsule(false, 128, 24))
      // 5. Multi-hop 20-hypothesis chain (`20 * 73 = 1460 > 105`) BLOCKED from premature halt!
      .then(stepAscentSemiringGate(4, 20, 73, false))
      // 6. UNSAT triggers CEGAR culprit backtrack (`activeHypCount: 2 -> 1`)
      .then(stepAscentSemiringGate(4, 2, 45, true))
      // 7. Certified low-risk proof (`1 * 45 <= 105`) triggers sound Short-Circuit Halt
      .then(stepAscentSemiringGate(5, 1, 45, false))
      // 8. Heterogeneous tight-margin tie (`10 <= 30`) triggers TIE_REANCHOR, zero false slash!
      .then(stepVerifyHeterogeneousBladeWitness(false, 10, 12, false))
      // 9. Malicious Byzantine forgery caught with 100% certainty!
      .then(stepVerifyHeterogeneousBladeWitness(false, 120, 15, true))
      .expect(
        invAll and
        haltedShortCircuit and
        (cegarBacktrackCount == 1) and
        (tieReanchorCount == 1) and
        (lastCapsuleBytes <= 2048)
      )
  }

  run positive20HopMediumConfidenceChainRefusedHaltTest = {
    init
      .then(stepAscentSemiringGate(3, 20, 73, false))
      .expect(invAll and not(haltedShortCircuit) and (accumulatedProofRisk == 1460))
  }

  // =========================================================================
  // 8 RED-TEAM NEGATIVE-CONTROL MUTANTS (EACH MUST VIOLATE `invAll`!)
  // =========================================================================

  // Mutant 1 (Fault Line 1A): Keeping raw `p0 = 3456` at query `8192` under `25xSWA` (`W=1024`) -> SWA Blind!
  action mutant1RawP0SwaBlind: bool = all {
    swaBlindViolations' = swaBlindViolations + 1,
    activeCut' = activeCut,
    preSoftcapDriftViolations' = preSoftcapDriftViolations,
    partitionMassViolations' = partitionMassViolations,
    lastDeltaRopeExact' = lastDeltaRopeExact,
    inEpistemicTx' = inEpistemicTx,
    txTier' = txTier,
    savedSnapshot' = savedSnapshot,
    scratchDepth' = scratchDepth,
    partialRollbackViolations' = partialRollbackViolations,
    wyRankOverflowViolations' = wyRankOverflowViolations,
    wyScratchAliasViolations' = wyScratchAliasViolations,
    rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
    lastCapsuleBytes' = lastCapsuleBytes,
    accumulatedProofRisk' = accumulatedProofRisk,
    activeHypCount' = activeHypCount,
    haltedShortCircuit' = haltedShortCircuit,
    dogmaticPrematureHalts' = dogmaticPrematureHalts,
    unsatDeadlockViolations' = unsatDeadlockViolations,
    falseByzantineSlashes' = falseByzantineSlashes,
    uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
    tieReanchorCount' = tieReanchorCount,
    cegarBacktrackCount' = cegarBacktrackCount,
  }

  run mutant1RawP0SwaBlindCaughtTest = {
    init
      .then(mutant1RawP0SwaBlind)
      .expect(not(invAxiom1SwaSurvivalAndDeltaRope) and not(invAll))
  }

  // Mutant 2 (Fault Line 1B): Injecting `+ ln|C|` BEFORE `Gemma-4` `softcap=30.0` (`Arm C*` bug)!
  action mutant2PreSoftcapLogMassBug: bool = all {
    preSoftcapDriftViolations' = preSoftcapDriftViolations + 1,
    activeCut' = activeCut,
    swaBlindViolations' = swaBlindViolations,
    partitionMassViolations' = partitionMassViolations,
    lastDeltaRopeExact' = lastDeltaRopeExact,
    inEpistemicTx' = inEpistemicTx,
    txTier' = txTier,
    savedSnapshot' = savedSnapshot,
    scratchDepth' = scratchDepth,
    partialRollbackViolations' = partialRollbackViolations,
    wyRankOverflowViolations' = wyRankOverflowViolations,
    wyScratchAliasViolations' = wyScratchAliasViolations,
    rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
    lastCapsuleBytes' = lastCapsuleBytes,
    accumulatedProofRisk' = accumulatedProofRisk,
    activeHypCount' = activeHypCount,
    haltedShortCircuit' = haltedShortCircuit,
    dogmaticPrematureHalts' = dogmaticPrematureHalts,
    unsatDeadlockViolations' = unsatDeadlockViolations,
    falseByzantineSlashes' = falseByzantineSlashes,
    uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
    tieReanchorCount' = tieReanchorCount,
    cegarBacktrackCount' = cegarBacktrackCount,
  }

  run mutant2PreSoftcapLogMassCaughtTest = {
    init
      .then(mutant2PreSoftcapLogMassBug)
      .expect(not(invAxiom1PostSoftcapBoltzmannConservation) and not(invAll))
  }

  // Mutant 3 (Fault Line 2A): Rollback restores `(S_499, KV_499)` but forgets `Conv1D_499` (`Arm 4` seam shock)!
  action mutant3MissingConv1dRollback: bool = all {
    inEpistemicTx,
    // Leaves dirty `activeCut.rConvHash` instead of `savedSnapshot.rConvHash`!
    activeCut' = {
      sRecHash: foldAffine(savedSnapshot.sRecHash, 21, 46),
      rConvHash: activeCut.rConvHash,
      emuuLogicalLen: savedSnapshot.emuuLogicalLen + 25,
      boltzmannMassScaled: savedSnapshot.boltzmannMassScaled + 25
    },
    inEpistemicTx' = false,
    txTier' = 0,
    scratchDepth' = 0,
    savedSnapshot' = savedSnapshot,
    partialRollbackViolations' = partialRollbackViolations + 1,
    wyRankOverflowViolations' = wyRankOverflowViolations,
    wyScratchAliasViolations' = wyScratchAliasViolations,
    rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
    lastCapsuleBytes' = lastCapsuleBytes,
    swaBlindViolations' = swaBlindViolations,
    preSoftcapDriftViolations' = preSoftcapDriftViolations,
    partitionMassViolations' = partitionMassViolations,
    lastDeltaRopeExact' = lastDeltaRopeExact,
    accumulatedProofRisk' = accumulatedProofRisk,
    activeHypCount' = activeHypCount,
    haltedShortCircuit' = haltedShortCircuit,
    dogmaticPrematureHalts' = dogmaticPrematureHalts,
    unsatDeadlockViolations' = unsatDeadlockViolations,
    falseByzantineSlashes' = falseByzantineSlashes,
    uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
    tieReanchorCount' = tieReanchorCount,
    cegarBacktrackCount' = cegarBacktrackCount,
  }

  run mutant3MissingConv1dRollbackCaughtTest = {
    init
      .then(stepBeginEpistemicTx(600))
      .then(mutant3MissingConv1dRollback)
      .expect(not(invAxiom2CompleteTernaryMvccRollback) and not(invAll))
  }

  // Mutant 4 (Fault Line 2B): Keeping `depth = 600` on Tier-1 SLC Delta-Log (`wy_max_rank=16` overflow)!
  action mutant4WyRank16Overflow: bool = all {
    inEpistemicTx' = true,
    txTier' = 1,
    scratchDepth' = 600,
    wyRankOverflowViolations' = wyRankOverflowViolations + 1,
    activeCut' = activeCut,
    savedSnapshot' = savedSnapshot,
    partialRollbackViolations' = partialRollbackViolations,
    wyScratchAliasViolations' = wyScratchAliasViolations,
    rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
    lastCapsuleBytes' = lastCapsuleBytes,
    swaBlindViolations' = swaBlindViolations,
    preSoftcapDriftViolations' = preSoftcapDriftViolations,
    partitionMassViolations' = partitionMassViolations,
    lastDeltaRopeExact' = lastDeltaRopeExact,
    accumulatedProofRisk' = accumulatedProofRisk,
    activeHypCount' = activeHypCount,
    haltedShortCircuit' = haltedShortCircuit,
    dogmaticPrematureHalts' = dogmaticPrematureHalts,
    unsatDeadlockViolations' = unsatDeadlockViolations,
    falseByzantineSlashes' = falseByzantineSlashes,
    uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
    tieReanchorCount' = tieReanchorCount,
    cegarBacktrackCount' = cegarBacktrackCount,
  }

  run mutant4WyRank16OverflowCaughtTest = {
    init
      .then(mutant4WyRank16Overflow)
      .expect(not(invAxiom2TwoTierWyRankSafe) and not(invAll))
  }

  // Mutant 5 (Fault Line 2C): Aliasing `out_y == out_u` in `simd-gdn-wy-fused-heads-range!`!
  action mutant5WyScratchBufferAlias: bool = all {
    wyScratchAliasViolations' = wyScratchAliasViolations + 1,
    activeCut' = activeCut,
    swaBlindViolations' = swaBlindViolations,
    preSoftcapDriftViolations' = preSoftcapDriftViolations,
    partitionMassViolations' = partitionMassViolations,
    lastDeltaRopeExact' = lastDeltaRopeExact,
    inEpistemicTx' = inEpistemicTx,
    txTier' = txTier,
    savedSnapshot' = savedSnapshot,
    scratchDepth' = scratchDepth,
    partialRollbackViolations' = partialRollbackViolations,
    wyRankOverflowViolations' = wyRankOverflowViolations,
    rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
    lastCapsuleBytes' = lastCapsuleBytes,
    accumulatedProofRisk' = accumulatedProofRisk,
    activeHypCount' = activeHypCount,
    haltedShortCircuit' = haltedShortCircuit,
    dogmaticPrematureHalts' = dogmaticPrematureHalts,
    unsatDeadlockViolations' = unsatDeadlockViolations,
    falseByzantineSlashes' = falseByzantineSlashes,
    uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
    tieReanchorCount' = tieReanchorCount,
    cegarBacktrackCount' = cegarBacktrackCount,
  }

  run mutant5WyScratchBufferAliasCaughtTest = {
    init
      .then(mutant5WyScratchBufferAlias)
      .expect(not(invAxiom2DisjointWyScratchSafe) and not(invAll))
  }

  // Mutant 6 (Fault Line 3A): Naive `Min-Margin` (`maxRisk = 73 <= 105`) halts on 20-hop chain (`sum = 1460`)!
  action mutant6MinMarginDogmaticPrematureHalt: bool = all {
    accumulatedProofRisk' = 20 * 73,
    activeHypCount' = 20,
    haltedShortCircuit' = true,
    dogmaticPrematureHalts' = dogmaticPrematureHalts + 1,
    activeCut' = activeCut,
    swaBlindViolations' = swaBlindViolations,
    preSoftcapDriftViolations' = preSoftcapDriftViolations,
    partitionMassViolations' = partitionMassViolations,
    lastDeltaRopeExact' = lastDeltaRopeExact,
    inEpistemicTx' = inEpistemicTx,
    txTier' = txTier,
    savedSnapshot' = savedSnapshot,
    scratchDepth' = scratchDepth,
    partialRollbackViolations' = partialRollbackViolations,
    wyRankOverflowViolations' = wyRankOverflowViolations,
    wyScratchAliasViolations' = wyScratchAliasViolations,
    rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
    lastCapsuleBytes' = lastCapsuleBytes,
    unsatDeadlockViolations' = unsatDeadlockViolations,
    falseByzantineSlashes' = falseByzantineSlashes,
    uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
    tieReanchorCount' = tieReanchorCount,
    cegarBacktrackCount' = cegarBacktrackCount,
  }

  run mutant6MinMarginDogmaticHaltCaughtTest = {
    init
      .then(mutant6MinMarginDogmaticPrematureHalt)
      .expect(not(invAxiom3NoDogmaticPrematureHalt) and not(invAll))
  }

  // Mutant 7 (Fault Line 4A): Naive Bit-Hash Byzantine check slashes honest heterogeneous GPU on tight margin!
  action mutant7BitHashSlashesHonestHeteroGpu: bool = all {
    falseByzantineSlashes' = falseByzantineSlashes + 1,
    activeCut' = activeCut,
    swaBlindViolations' = swaBlindViolations,
    preSoftcapDriftViolations' = preSoftcapDriftViolations,
    partitionMassViolations' = partitionMassViolations,
    lastDeltaRopeExact' = lastDeltaRopeExact,
    inEpistemicTx' = inEpistemicTx,
    txTier' = txTier,
    savedSnapshot' = savedSnapshot,
    scratchDepth' = scratchDepth,
    partialRollbackViolations' = partialRollbackViolations,
    wyRankOverflowViolations' = wyRankOverflowViolations,
    wyScratchAliasViolations' = wyScratchAliasViolations,
    rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
    lastCapsuleBytes' = lastCapsuleBytes,
    accumulatedProofRisk' = accumulatedProofRisk,
    activeHypCount' = activeHypCount,
    haltedShortCircuit' = haltedShortCircuit,
    dogmaticPrematureHalts' = dogmaticPrematureHalts,
    unsatDeadlockViolations' = unsatDeadlockViolations,
    uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
    tieReanchorCount' = tieReanchorCount,
    cegarBacktrackCount' = cegarBacktrackCount,
  }

  run mutant7BitHashSlashesHonestGpuCaughtTest = {
    init
      .then(mutant7BitHashSlashesHonestHeteroGpu)
      .expect(not(invAxiom3ZeroFalseByzantineSlashing) and not(invAll))
  }

  // Mutant 8 (Fault Line 4B): Permissive verifier accepts forged token exceeding `2 * EPS_HW_SCALED`!
  action mutant8AcceptByzantineForgery: bool = all {
    uncaughtByzantineForgeries' = uncaughtByzantineForgeries + 1,
    activeCut' = activeCut,
    swaBlindViolations' = swaBlindViolations,
    preSoftcapDriftViolations' = preSoftcapDriftViolations,
    partitionMassViolations' = partitionMassViolations,
    lastDeltaRopeExact' = lastDeltaRopeExact,
    inEpistemicTx' = inEpistemicTx,
    txTier' = txTier,
    savedSnapshot' = savedSnapshot,
    scratchDepth' = scratchDepth,
    partialRollbackViolations' = partialRollbackViolations,
    wyRankOverflowViolations' = wyRankOverflowViolations,
    wyScratchAliasViolations' = wyScratchAliasViolations,
    rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
    lastCapsuleBytes' = lastCapsuleBytes,
    accumulatedProofRisk' = accumulatedProofRisk,
    activeHypCount' = activeHypCount,
    haltedShortCircuit' = haltedShortCircuit,
    dogmaticPrematureHalts' = dogmaticPrematureHalts,
    unsatDeadlockViolations' = unsatDeadlockViolations,
    falseByzantineSlashes' = falseByzantineSlashes,
    tieReanchorCount' = tieReanchorCount,
    cegarBacktrackCount' = cegarBacktrackCount,
  }

  run mutant8AcceptByzantineForgeryCaughtTest = {
    init
      .then(mutant8AcceptByzantineForgery)
      .expect(not(invAxiom3FullByzantineForgeryDetection) and not(invAll))
  }
}
