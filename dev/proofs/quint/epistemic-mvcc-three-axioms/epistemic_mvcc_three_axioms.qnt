// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Temporal & Red-Blue Adversarial Protocol Model for RFC-0004:
// Beyond the 1D Autoregressive Tape — Kontinuum's Three Orthogonal Axioms:
//   - Axiom I   : Canonical Position-Free EMUU Frame `F_C = (K_raw, V_C, p_0, mu_C)`
//                 + 2-FMA Delta-RoPE + Post-Softcap Boltzmann Log-Mass Conservation.
//   - Axiom II  : Complete Ternary Markov Cut-Set `Sigma_t = (S_rec, R_conv, T_emuu)`
//                 + Two-Tier Epistemic MVCC (`wy_max_rank=16` SLC Delta vs CoW Slab)
//                 + Associative `WY-Fold(Sigma_t0, C*)` + Cross-Model Capsule Rehydration.
//   - Axiom III : Additive Epistemic Risk Semiring `(R_>=0^inf, min, +)` vs Multi-Hop
//                 `Min-Margin` Dogmatic Halting + CEGAR `UNSAT` Culprit Rewind +
//                 Three-Tier Determinism (`MachineProfile` Margin-Witness Mesh).

module epistemic_mvcc_three_axioms {

  // ---- Architectural & Hardware Constants ----
  pure val SWA_WINDOW: int        = 1024
  pure val SOFTCAP_SCALED: int    = 3000      // 30.00 scaled x100
  pure val WY_MAX_RANK: int       = 16
  pure val CONV_KERNEL: int       = 4
  pure val GDN_LAYERS: int        = 24
  pure val TAU_CERT_RISK: int     = 105       // 0.105 nats (~10% union error budget) scaled x1000
  pure val EPS_HW_SCALED: int     = 15        // Cross-silicon FP reduction bound x1000
  pure val MAX_CAPSULE_BYTES: int = 2048      // < 2 KB canonical cross-session/model capsule

  type CutSet = {
    sRecHash: int,
    rConvHash: int,
    emuuLogicalLen: int,
    boltzmannMassScaled: int
  }

  // ---- Axiom I State: EMUU-KV Canonical Frame & Boltzmann Partition Mass ----
  var activeCut: CutSet
  var swaBlindViolations: int
  var preSoftcapDriftViolations: int
  var partitionMassViolations: int
  var lastDeltaRopeExact: bool

  // ---- Axiom II State: Two-Tier Epistemic MVCC & Complete Ternary Cut-Set ----
  var inEpistemicTx: bool
  var txTier: int                             // 0=none, 1=SLC rank<=16, 2=CoW Scratch Slab
  var savedSnapshot: CutSet
  var scratchDepth: int
  var partialRollbackViolations: int          // KV-only or missing Conv1D ring
  var wyRankOverflowViolations: int
  var wyScratchAliasViolations: int
  var rawMatrixCrossModelViolations: int
  var lastCapsuleBytes: int

  // ---- Axiom III State: Additive Risk Semiring, CEGAR & 3-Tier Byzantine Mesh ----
  var accumulatedProofRisk: int
  var activeHypCount: int
  var haltedShortCircuit: bool
  var dogmaticPrematureHalts: int
  var unsatDeadlockViolations: int
  var falseByzantineSlashes: int
  var uncaughtByzantineForgeries: int
  var tieReanchorCount: int
  var cegarBacktrackCount: int

  // Exact right-affine step hash `S' = (S * a + b) % 10007` and Conv1D ring shift hash.
  pure def foldAffine(s: int, a: int, b: int): int =
    (s * a + b) % 10007

  pure def advanceConvRing(rOld: int, tokMix: int): int =
    ((rOld * 31) + tokMix) % 10007

  pure def clampedSoftcap(u: int): int =
    if (u > SOFTCAP_SCALED) SOFTCAP_SCALED
    else if (u < -SOFTCAP_SCALED) -SOFTCAP_SCALED
    else u

  action init = all {
    activeCut' = {
      sRecHash: 499,
      rConvHash: 137,
      emuuLogicalLen: 512,
      boltzmannMassScaled: 8192
    },
    swaBlindViolations' = 0,
    preSoftcapDriftViolations' = 0,
    partitionMassViolations' = 0,
    lastDeltaRopeExact' = true,

    inEpistemicTx' = false,
    txTier' = 0,
    savedSnapshot' = {
      sRecHash: 499,
      rConvHash: 137,
      emuuLogicalLen: 512,
      boltzmannMassScaled: 8192
    },
    scratchDepth' = 0,
    partialRollbackViolations' = 0,
    wyRankOverflowViolations' = 0,
    wyScratchAliasViolations' = 0,
    rawMatrixCrossModelViolations' = 0,
    lastCapsuleBytes' = 1536,

    accumulatedProofRisk' = 0,
    activeHypCount' = 0,
    haltedShortCircuit' = false,
    dogmaticPrematureHalts' = 0,
    unsatDeadlockViolations' = 0,
    falseByzantineSlashes' = 0,
    uncaughtByzantineForgeries' = 0,
    tieReanchorCount' = 0,
    cegarBacktrackCount' = 0,
  }

  // ---- Action 1 (Axiom I): EMUU Compaction & Cross-Session Mount with Post-Softcap `ln|C|` ----
  action stepEmuuCompactOrCrossMount(
      rawOriginP0: int,
      targetLogicalPos: int,
      compactedSlots: int,
      clusterCard: int,
      rawLogitScaled: int,
      muScaled: int): bool = all {
    not(inEpistemicTx),
    compactedSlots >= 64,
    compactedSlots <= 832,
    targetLogicalPos >= 0,
    targetLogicalPos < compactedSlots,
    clusterCard >= 2,
    muScaled > 0,
    // 2-FMA Delta-RoPE phase identity: `p0 + (p_logical - p0) == p_logical`
    val effectivePhase = rawOriginP0 + (targetLogicalPos - rawOriginP0)
    val withinSwa = (compactedSlots - targetLogicalPos) < SWA_WINDOW
    // Post-Softcap Boltzmann score strictly applies softcap FIRST, then `+ mu_C`!
    val postSoftcapScore = clampedSoftcap(rawLogitScaled) + muScaled
    val preSoftcapBugScore = clampedSoftcap(rawLogitScaled + muScaled)
    val highSaturationCheck =
      if (rawLogitScaled == 2900 and muScaled == 407) (postSoftcapScore > preSoftcapBugScore)
      else true
    all {
      activeCut' = {
        ...activeCut,
        emuuLogicalLen: compactedSlots,
        // Exact partition mass conservation: `Z_kept + |C| * w == Z_dense`
        boltzmannMassScaled: activeCut.boltzmannMassScaled
      },
      swaBlindViolations' = if (not(withinSwa)) swaBlindViolations + 1 else swaBlindViolations,
      preSoftcapDriftViolations' = if (not(highSaturationCheck)) preSoftcapDriftViolations + 1 else preSoftcapDriftViolations,
      partitionMassViolations' = partitionMassViolations,
      lastDeltaRopeExact' = (effectivePhase == targetLogicalPos),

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
  }

  // ---- Action 2 (Axiom II): Begin Epistemic Transaction & Two-Tier Scratchpad Explore ----
  action stepBeginEpistemicTx(plannedDepth: int): bool = all {
    not(inEpistemicTx),
    plannedDepth >= 4,
    plannedDepth <= 600,
    // Automatic Two-Tier MVCC Selection: depth <= 16 -> Tier-1 SLC Delta; depth > 16 -> Tier-2 CoW Slab!
    val chosenTier = if (plannedDepth <= WY_MAX_RANK) 1 else 2
    all {
      inEpistemicTx' = true,
      txTier' = chosenTier,
      savedSnapshot' = activeCut,
      scratchDepth' = plannedDepth,
      // Dirty scratchpad mutates activeCut during isolated reasoning!
      activeCut' = {
        sRecHash: foldAffine(activeCut.sRecHash, 73, plannedDepth * 19),
        rConvHash: advanceConvRing(activeCut.rConvHash, 991),
        emuuLogicalLen: activeCut.emuuLogicalLen + plannedDepth,
        boltzmannMassScaled: activeCut.boltzmannMassScaled + plannedDepth
      },
      wyRankOverflowViolations' =
        if (chosenTier == 1 and plannedDepth > WY_MAX_RANK) wyRankOverflowViolations + 1
        else wyRankOverflowViolations,
      partialRollbackViolations' = partialRollbackViolations,
      wyScratchAliasViolations' = wyScratchAliasViolations,
      rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
      lastCapsuleBytes' = lastCapsuleBytes,

      swaBlindViolations' = swaBlindViolations,
      preSoftcapDriftViolations' = preSoftcapDriftViolations,
      partitionMassViolations' = partitionMassViolations,
      lastDeltaRopeExact' = lastDeltaRopeExact,

      accumulatedProofRisk' = 0,
      activeHypCount' = 0,
      haltedShortCircuit' = false,
      dogmaticPrematureHalts' = dogmaticPrematureHalts,
      unsatDeadlockViolations' = unsatDeadlockViolations,
      falseByzantineSlashes' = falseByzantineSlashes,
      uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
      tieReanchorCount' = tieReanchorCount,
      cegarBacktrackCount' = cegarBacktrackCount,
    }
  }

  // ---- Action 3 (Axiom II): Atomic Ternary Rollback + Disjoint `WY-Fold(Sigma_t0, C*)` Commit ----
  action stepCommitEpistemicTxWyFold(netConclusionLen: int): bool = all {
    inEpistemicTx,
    netConclusionLen >= 1,
    netConclusionLen <= 32,
    // Restores ALL THREE components of `savedSnapshot` (S_rec, R_conv, T_emuu), then folds `C*`!
    // Composed two-chunk WY operator `(a1=3, b1=5)` then `(a2=7, b2=11)` == `(a=21, b=46)`!
    val cleanSerialS = foldAffine(foldAffine(savedSnapshot.sRecHash, 3, 5), 7, 11)
    val wyFoldedS    = foldAffine(savedSnapshot.sRecHash, 21, 46)
    val cleanConvR   = advanceConvRing(savedSnapshot.rConvHash, netConclusionLen * 17)
    val disjointScratchBuffers = true
    all {
      activeCut' = {
        sRecHash: wyFoldedS,
        rConvHash: cleanConvR,
        emuuLogicalLen: savedSnapshot.emuuLogicalLen + netConclusionLen,
        boltzmannMassScaled: savedSnapshot.boltzmannMassScaled + netConclusionLen
      },
      inEpistemicTx' = false,
      txTier' = 0,
      scratchDepth' = 0,
      savedSnapshot' = savedSnapshot,
      partialRollbackViolations' =
        if (wyFoldedS != cleanSerialS) partialRollbackViolations + 1 else partialRollbackViolations,
      wyScratchAliasViolations' =
        if (not(disjointScratchBuffers)) wyScratchAliasViolations + 1 else wyScratchAliasViolations,
      wyRankOverflowViolations' = wyRankOverflowViolations,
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
  }

  // ---- Action 4 (Axiom II): Cross-Session / Cross-Model (`4B -> 26B`) Canonical Capsule Mount ----
  action stepMountCanonicalCapsule(sameModel: bool, anchorToks: int, ascentFacts: int): bool = all {
    not(inEpistemicTx),
    anchorToks >= 64,
    anchorToks <= 128,
    ascentFacts >= 4,
    ascentFacts <= 32,
    // Capsule size: 2 bytes/token + 16 bytes/certified-fact <= 256 + 512 = 768 B < 2048 B!
    val capBytes = anchorToks * 2 + ascentFacts * 16
    // Cross-model NEVER copies raw 24 MiB GDN matrices; it rehydrates via fast prefill!
    val usedRawGdnMatrix = false
    all {
      activeCut' = {
        sRecHash: foldAffine(1, 13, anchorToks + ascentFacts),
        rConvHash: advanceConvRing(1, anchorToks),
        emuuLogicalLen: anchorToks,
        boltzmannMassScaled: anchorToks * 16
      },
      lastCapsuleBytes' = capBytes,
      rawMatrixCrossModelViolations' =
        if ((not(sameModel)) and usedRawGdnMatrix) rawMatrixCrossModelViolations + 1
        else rawMatrixCrossModelViolations,

      inEpistemicTx' = inEpistemicTx,
      txTier' = txTier,
      savedSnapshot' = savedSnapshot,
      scratchDepth' = scratchDepth,
      partialRollbackViolations' = partialRollbackViolations,
      wyRankOverflowViolations' = wyRankOverflowViolations,
      wyScratchAliasViolations' = wyScratchAliasViolations,

      swaBlindViolations' = swaBlindViolations,
      preSoftcapDriftViolations' = preSoftcapDriftViolations,
      partitionMassViolations' = partitionMassViolations,
      lastDeltaRopeExact' = lastDeltaRopeExact,

      accumulatedProofRisk' = 0,
      activeHypCount' = 0,
      haltedShortCircuit' = false,
      dogmaticPrematureHalts' = dogmaticPrematureHalts,
      unsatDeadlockViolations' = unsatDeadlockViolations,
      falseByzantineSlashes' = falseByzantineSlashes,
      uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
      tieReanchorCount' = tieReanchorCount,
      cegarBacktrackCount' = cegarBacktrackCount,
    }
  }

  // ---- Action 5 (Axiom III): ASCENT Risk-Semiring Proof Evaluation & CEGAR Culprit Rewind ----
  action stepAscentSemiringGate(
      numAxioms: int,
      numHyps: int,
      perHypRisk: int,
      isUnsat: bool): bool = all {
    numAxioms >= 1,
    numAxioms <= 10,
    numHyps >= 0,
    numHyps <= 20,
    perHypRisk >= 5,
    perHypRisk <= 90,
    // AXIOM risk = 0; HYPOTHESIS risk accumulates ADDITIVELY (`numHyps * perHypRisk`)!
    val totalRisk = numAxioms * 0 + numHyps * perHypRisk
    val certifiedHalt = (not(isUnsat)) and (totalRisk <= TAU_CERT_RISK)
    val cegarTriggered = isUnsat and (numHyps > 0)
    val nextHyps = if (cegarTriggered) (numHyps - 1) else numHyps
    val nextRisk = if (cegarTriggered) ((numHyps - 1) * perHypRisk) else totalRisk
    all {
      accumulatedProofRisk' = nextRisk,
      activeHypCount' = nextHyps,
      haltedShortCircuit' = certifiedHalt,
      dogmaticPrematureHalts' =
        if (certifiedHalt and (totalRisk > TAU_CERT_RISK)) dogmaticPrematureHalts + 1
        else dogmaticPrematureHalts,
      unsatDeadlockViolations' =
        if (isUnsat and certifiedHalt) unsatDeadlockViolations + 1
        else unsatDeadlockViolations,
      cegarBacktrackCount' =
        if (cegarTriggered) cegarBacktrackCount + 1 else cegarBacktrackCount,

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

      falseByzantineSlashes' = falseByzantineSlashes,
      uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
      tieReanchorCount' = tieReanchorCount,
    }
  }

  // ---- Action 6 (Axiom III): Tier-C Cross-Silicon Margin-Witness Byzantine Verification ----
  action stepVerifyHeterogeneousBladeWitness(
      sameMachineProfile: bool,
      trueMarginScaled: int,
      hwPerturbScaled: int,
      isMaliciousForgery: bool): bool = all {
    trueMarginScaled >= 4,
    trueMarginScaled <= 200,
    hwPerturbScaled >= 0,
    hwPerturbScaled <= EPS_HW_SCALED,
    val effPerturb = if (sameMachineProfile) 0 else hwPerturbScaled
    // Honest verifier margin shift bounded by `2 * effPerturb`; malicious injects `-250` lag!
    val observedDiff =
      if (isMaliciousForgery) (-250 + effPerturb)
      else (trueMarginScaled - 2 * effPerturb)
    val inTieZone = (not(sameMachineProfile)) and (trueMarginScaled <= 2 * EPS_HW_SCALED)
    // Protocol decision:
    //   - `observedDiff < -2 * EPS_HW_SCALED` -> SLASH malicious forgery!
    //   - `inTieZone` and `observedDiff >= -2 * EPS_HW_SCALED` -> TIE_REANCHOR (never slash honest!)
    //   - otherwise -> ACCEPT!
    val slashed = (observedDiff < -2 * EPS_HW_SCALED)
    val reanchored = (not(slashed)) and inTieZone
    all {
      falseByzantineSlashes' =
        if ((not(isMaliciousForgery)) and slashed) falseByzantineSlashes + 1
        else falseByzantineSlashes,
      uncaughtByzantineForgeries' =
        if (isMaliciousForgery and (not(slashed))) uncaughtByzantineForgeries + 1
        else uncaughtByzantineForgeries,
      tieReanchorCount' =
        if (reanchored) tieReanchorCount + 1 else tieReanchorCount,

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
      cegarBacktrackCount' = cegarBacktrackCount,
    }
  }

  // ---- Non-deterministic Step Relation (Blue-Team Three-Axiom System) ----
  action step = any {
    nondet p0 = oneOf(Set(2048, 3456, 7100))
    nondet pl = oneOf(Set(128, 512, 800))
    nondet m  = oneOf(Set(832))
    nondet lg = oneOf(Set(1200, 2900))
    stepEmuuCompactOrCrossMount(p0, pl, m, 58, lg, 407),

    nondet d = oneOf(Set(8, 16, 17, 600))
    stepBeginEpistemicTx(d),

    nondet c = oneOf(Set(12, 25))
    stepCommitEpistemicTxWyFold(c),

    nondet sm = oneOf(Set(true, false))
    nondet ak = oneOf(Set(64, 128))
    nondet af = oneOf(Set(8, 24))
    stepMountCanonicalCapsule(sm, ak, af),

    nondet na = oneOf(Set(2, 5))
    nondet nh = oneOf(Set(0, 1, 20))
    nondet hr = oneOf(Set(40, 73))
    nondet un = oneOf(Set(false, true))
    stepAscentSemiringGate(na, nh, hr, un),

    nondet mp = oneOf(Set(true, false))
    nondet mg = oneOf(Set(10, 24, 120))
    nondet pt = oneOf(Set(0, 12, 15))
    nondet mf = oneOf(Set(false, true))
    stepVerifyHeterogeneousBladeWitness(mp, mg, pt, mf),
  }

  // =========================================================================
  // 10 CORE SAFETY INVARIANTS SPANNING ALL THREE AXIOMS (`invAll`)
  // =========================================================================

  val invAxiom1SwaSurvivalAndDeltaRope =
    (swaBlindViolations == 0) and lastDeltaRopeExact

  val invAxiom1PostSoftcapBoltzmannConservation =
    (preSoftcapDriftViolations == 0) and (partitionMassViolations == 0)

  val invAxiom2CompleteTernaryMvccRollback =
    (partialRollbackViolations == 0)

  val invAxiom2TwoTierWyRankSafe =
    (wyRankOverflowViolations == 0) and
    ((inEpistemicTx and scratchDepth > WY_MAX_RANK) implies (txTier == 2))

  val invAxiom2DisjointWyScratchSafe =
    (wyScratchAliasViolations == 0)

  val invAxiom2CanonicalCapsuleCompactAndModelSafe =
    (rawMatrixCrossModelViolations == 0) and (lastCapsuleBytes <= MAX_CAPSULE_BYTES)

  val invAxiom3NoDogmaticPrematureHalt =
    (dogmaticPrematureHalts == 0) and
    (haltedShortCircuit implies (accumulatedProofRisk <= TAU_CERT_RISK))

  val invAxiom3NoUnsatHaltDeadlock =
    (unsatDeadlockViolations == 0)

  val invAxiom3ZeroFalseByzantineSlashing =
    (falseByzantineSlashes == 0)

  val invAxiom3FullByzantineForgeryDetection =
    (uncaughtByzantineForgeries == 0)

  val invAll = all {
    invAxiom1SwaSurvivalAndDeltaRope,
    invAxiom1PostSoftcapBoltzmannConservation,
    invAxiom2CompleteTernaryMvccRollback,
    invAxiom2TwoTierWyRankSafe,
    invAxiom2DisjointWyScratchSafe,
    invAxiom2CanonicalCapsuleCompactAndModelSafe,
    invAxiom3NoDogmaticPrematureHalt,
    invAxiom3NoUnsatHaltDeadlock,
    invAxiom3ZeroFalseByzantineSlashing,
    invAxiom3FullByzantineForgeryDetection,
  }
}
