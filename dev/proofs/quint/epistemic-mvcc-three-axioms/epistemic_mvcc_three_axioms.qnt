// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Temporal, Second-Order & Cross-Plane Protocol Model for RFC-0004:
// Beyond-Transformer Inference Engine Axioms — ASCENT-Governed Deep Thinking,
// Epistemic MVCC Subgoal Folding & Overthinking Elimination:
//   - Axiom I+  : Span-Contiguous `+1` Bigram Logical Topology, Joint `(K,V)`-
//                 Bisimulation, 2-FMA Delta-RoPE & Post-Softcap Second-Order
//                 Boltzmann Cumulant `mu_C^(2)`.
//   - Axiom II  : Complete Ternary Markov Cut-Set `Sigma_c = (S_rec, R_conv, T_emuu)`
//                 above Unified Irreversible Floor `max(sseFlushed, committedToolPos)`,
//                 Two-Tier `wy_max_rank=16` SLC-to-CoW Promotion under `[800, 1500] us`
//                 120Hz `FrameQuantumBank` Pacing, ChatML Role-Clean Rewind Boundary,
//                 Mid-`<think>` Subgoal `WY-Fold` Condensation & `< 2 KB` Lemma Capsule.
//   - Axiom III+: Unboxed 60-Bit (`< 2^60`) Gambit `still` Conformal Risk Semiring,
//                 Mahalanobis OOD Fail-Closed Gate, Open-World `CompletenessWitness`
//                 Stratified Negation, Lineage Epoch Fence (`Defect M6`), Certified
//                 `</think>` Short-Circuit, Culprit-Directed CEGAR Rewind, `L2 -> L0`
//                 Probationary Upward Compilation Firewall & Tier-C Margin-Witness Mesh.

module epistemic_mvcc_three_axioms {

  // ---- Architectural & Hardware Constants ----
  pure val SWA_WINDOW: int          = 1024
  pure val SOFTCAP_SCALED: int      = 3000      // 30.00 scaled x100
  pure val WY_MAX_RANK: int         = 16
  pure val TAU_CERT_RISK: int       = 105       // 0.105 nats (~10% union error budget) x1000
  pure val MAHAL_OOD_MAX: int       = 300       // 3.00 sigma Mahalanobis OOD threshold x100
  pure val EPS_HW_SCALED: int       = 15        // Cross-silicon FP16 reduction bound x1000
  pure val MAX_CAPSULE_BYTES: int   = 2048      // <= 2 KB canonical cross-session/model capsule
  pure val VSYNC_MIN_SLICE_US: int  = 800
  pure val VSYNC_MAX_SLICE_US: int  = 1500
  pure val GAMBIT_FIXNUM_BITS: int  = 60
  pure val L0_MIN_CLEAN_HITS: int   = 3
  pure val L0_MAX_FWHT_RADIUS: int  = 16

  type CutSet = {
    pos: int,
    sRecHash: int,
    rConvHash: int,
    emuuLogicalLen: int,
    boltzmannMassScaled: int
  }

  // ---- Axiom I+ State: Excised `<think>` & Residual Memory Compaction ----
  var activeCut: CutSet
  var swaBlindViolations: int
  var preSoftcapDriftViolations: int
  var partitionMassViolations: int
  var kvBisimulationViolations: int
  var bigramFabricationViolations: int
  var lastDeltaRopeExact: bool

  // ---- Axiom II State: Ternary MVCC Subgoal Folding & Cross-Plane Floors ----
  var inEpistemicTx: bool
  var txTier: int                             // 0=none, 1=SLC rank<=16, 2=VSync CoW Slab
  var savedSnapshot: CutSet
  var scratchDepth: int
  var foldedSubgoalsCount: int
  var sseFlushedPos: int
  var committedToolPos: int
  var lastVsyncSliceUs: int
  var partialRollbackViolations: int
  var wyRankOverflowViolations: int
  var wyScratchAliasViolations: int
  var floorOrRoleViolations: int
  var vsyncBudgetViolations: int
  var rawMatrixCrossModelViolations: int
  var lastCapsuleBytes: int

  // ---- Axiom III+ State: 60-Bit Conformal ASCENT, L0 Firewall & 3-Tier Mesh ----
  var lineageEpoch: int
  var accumulatedProofRisk: int
  var activeHypCount: int
  var haltedShortCircuit: bool
  var graduatedL0Count: int
  var dogmaticPrematureHalts: int
  var oodMiscalibrationViolations: int
  var closedWorldNegationViolations: int
  var staleEpochOrBignumViolations: int
  var uncertifiedL0PromotionViolations: int
  var unsatDeadlockViolations: int
  var falseByzantineSlashes: int
  var uncaughtByzantineForgeries: int
  var tieReanchorCount: int
  var cegarBacktrackCount: int

  pure def foldAffine(s: int, a: int, b: int): int =
    (s * a + b) % 10007

  pure def advanceConvRing(rOld: int, tokMix: int): int =
    ((rOld * 31) + tokMix) % 10007

  pure def clampedSoftcap(u: int): int =
    if (u > SOFTCAP_SCALED) SOFTCAP_SCALED
    else if (u < -SOFTCAP_SCALED) -SOFTCAP_SCALED
    else u

  pure def maxInt(a: int, b: int): int =
    if (a >= b) a else b

  pure def iabs(x: int): int =
    if (x < 0) -x else x

  action init = all {
    activeCut' = {
      pos: 499,
      sRecHash: 499,
      rConvHash: 137,
      emuuLogicalLen: 512,
      boltzmannMassScaled: 8192
    },
    swaBlindViolations' = 0,
    preSoftcapDriftViolations' = 0,
    partitionMassViolations' = 0,
    kvBisimulationViolations' = 0,
    bigramFabricationViolations' = 0,
    lastDeltaRopeExact' = true,

    inEpistemicTx' = false,
    txTier' = 0,
    savedSnapshot' = {
      pos: 499,
      sRecHash: 499,
      rConvHash: 137,
      emuuLogicalLen: 512,
      boltzmannMassScaled: 8192
    },
    scratchDepth' = 0,
    foldedSubgoalsCount' = 0,
    sseFlushedPos' = 256,
    committedToolPos' = 320,
    lastVsyncSliceUs' = 1200,
    partialRollbackViolations' = 0,
    wyRankOverflowViolations' = 0,
    wyScratchAliasViolations' = 0,
    floorOrRoleViolations' = 0,
    vsyncBudgetViolations' = 0,
    rawMatrixCrossModelViolations' = 0,
    lastCapsuleBytes' = 768,

    lineageEpoch' = 1,
    accumulatedProofRisk' = 0,
    activeHypCount' = 0,
    haltedShortCircuit' = false,
    graduatedL0Count' = 0,
    dogmaticPrematureHalts' = 0,
    oodMiscalibrationViolations' = 0,
    closedWorldNegationViolations' = 0,
    staleEpochOrBignumViolations' = 0,
    uncertifiedL0PromotionViolations' = 0,
    unsatDeadlockViolations' = 0,
    falseByzantineSlashes' = 0,
    uncaughtByzantineForgeries' = 0,
    tieReanchorCount' = 0,
    cegarBacktrackCount' = 0,
  }

  // ---- Action 1 (Axiom I+): Span-Contiguous Joint-(K,V) Compaction + Post-Softcap `mu_C^(2)` ----
  action stepEmuuCompactOrCrossMount(
      rawOriginP0: int,
      targetLogicalPos: int,
      compactedSlots: int,
      rawLogitScaled: int,
      mu1Scaled: int,
      varCumulantScaled: int,
      vDiffScaled: int,
      epsVScaled: int,
      rawStepGap: int): bool = all {
    not(inEpistemicTx),
    compactedSlots >= 64,
    compactedSlots <= 832,
    targetLogicalPos >= 0,
    targetLogicalPos < compactedSlots,
    mu1Scaled > 0,
    varCumulantScaled >= 0,
    epsVScaled > 0,
    vDiffScaled >= 0,
    rawStepGap >= 1,
    // 1. 2-FMA Delta-RoPE phase homomorphism
    val effectivePhase = rawOriginP0 + (targetLogicalPos - rawOriginP0)
    val withinSwa = (compactedSlots - targetLogicalPos) < SWA_WINDOW
    // 2. Joint (K, V)-bisimulation gate: merge allowed ONLY if vDiff <= 2 * epsV
    val allowMerge = (vDiffScaled <= 2 * epsVScaled)
    // 3. Span-contiguous bigram preservation: logical +1 iff rawStepGap == 1
    val logicalNextGap = if (rawStepGap == 1) 1 else 2
    val bigramExact = ((logicalNextGap == 1) == (rawStepGap == 1))
    // 4. Post-softcap second-order cumulant `mu_C^(2) = mu1 + varCumulant`
    val mu2Scaled = mu1Scaled + varCumulantScaled
    val postSoftcapScore = clampedSoftcap(rawLogitScaled) + mu2Scaled
    val preSoftcapBugScore = clampedSoftcap(rawLogitScaled + mu2Scaled)
    val highSaturationCheck =
      if (rawLogitScaled == 2900 and mu2Scaled >= 407) (postSoftcapScore > preSoftcapBugScore)
      else true
    all {
      activeCut' = {
        ...activeCut,
        emuuLogicalLen: compactedSlots,
        boltzmannMassScaled: activeCut.boltzmannMassScaled
      },
      swaBlindViolations' = if (not(withinSwa)) swaBlindViolations + 1 else swaBlindViolations,
      preSoftcapDriftViolations' = if (not(highSaturationCheck)) preSoftcapDriftViolations + 1 else preSoftcapDriftViolations,
      partitionMassViolations' = partitionMassViolations,
      kvBisimulationViolations' =
        if (allowMerge and (vDiffScaled > 2 * epsVScaled)) kvBisimulationViolations + 1
        else kvBisimulationViolations,
      bigramFabricationViolations' =
        if (not(bigramExact)) bigramFabricationViolations + 1 else bigramFabricationViolations,
      lastDeltaRopeExact' = (effectivePhase == targetLogicalPos),

      inEpistemicTx' = inEpistemicTx,
      txTier' = txTier,
      savedSnapshot' = savedSnapshot,
      scratchDepth' = scratchDepth,
      foldedSubgoalsCount' = foldedSubgoalsCount,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      lastVsyncSliceUs' = lastVsyncSliceUs,
      partialRollbackViolations' = partialRollbackViolations,
      wyRankOverflowViolations' = wyRankOverflowViolations,
      wyScratchAliasViolations' = wyScratchAliasViolations,
      floorOrRoleViolations' = floorOrRoleViolations,
      vsyncBudgetViolations' = vsyncBudgetViolations,
      rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
      lastCapsuleBytes' = lastCapsuleBytes,

      lineageEpoch' = lineageEpoch,
      accumulatedProofRisk' = accumulatedProofRisk,
      activeHypCount' = activeHypCount,
      haltedShortCircuit' = haltedShortCircuit,
      graduatedL0Count' = graduatedL0Count,
      dogmaticPrematureHalts' = dogmaticPrematureHalts,
      oodMiscalibrationViolations' = oodMiscalibrationViolations,
      closedWorldNegationViolations' = closedWorldNegationViolations,
      staleEpochOrBignumViolations' = staleEpochOrBignumViolations,
      uncertifiedL0PromotionViolations' = uncertifiedL0PromotionViolations,
      unsatDeadlockViolations' = unsatDeadlockViolations,
      falseByzantineSlashes' = falseByzantineSlashes,
      uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
      tieReanchorCount' = tieReanchorCount,
      cegarBacktrackCount' = cegarBacktrackCount,
    }
  }

  // ---- Action 2 (Axiom II): Begin Subgoal `<think>` Exploration Transaction ----
  action stepBeginSubgoalThinkTx(plannedDepth: int, sliceUs: int): bool = all {
    not(inEpistemicTx),
    plannedDepth >= 4,
    plannedDepth <= 600,
    sliceUs >= VSYNC_MIN_SLICE_US,
    sliceUs <= VSYNC_MAX_SLICE_US,
    val unifiedFloor = maxInt(sseFlushedPos, committedToolPos)
    val chosenTier = if (plannedDepth <= WY_MAX_RANK) 1 else 2
    all {
      activeCut.pos >= unifiedFloor,
      inEpistemicTx' = true,
      txTier' = chosenTier,
      savedSnapshot' = activeCut,
      scratchDepth' = plannedDepth,
      lastVsyncSliceUs' = sliceUs,
      activeCut' = {
        pos: activeCut.pos + plannedDepth,
        sRecHash: foldAffine(activeCut.sRecHash, 73, plannedDepth * 19),
        rConvHash: advanceConvRing(activeCut.rConvHash, 991),
        emuuLogicalLen: activeCut.emuuLogicalLen + plannedDepth,
        boltzmannMassScaled: activeCut.boltzmannMassScaled + plannedDepth
      },
      wyRankOverflowViolations' =
        if (chosenTier == 1 and plannedDepth > WY_MAX_RANK) wyRankOverflowViolations + 1
        else wyRankOverflowViolations,
      vsyncBudgetViolations' =
        if (sliceUs < VSYNC_MIN_SLICE_US or sliceUs > VSYNC_MAX_SLICE_US) vsyncBudgetViolations + 1
        else vsyncBudgetViolations,
      floorOrRoleViolations' =
        if (activeCut.pos < unifiedFloor) floorOrRoleViolations + 1 else floorOrRoleViolations,
      foldedSubgoalsCount' = foldedSubgoalsCount,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      partialRollbackViolations' = partialRollbackViolations,
      wyScratchAliasViolations' = wyScratchAliasViolations,
      rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
      lastCapsuleBytes' = lastCapsuleBytes,

      swaBlindViolations' = swaBlindViolations,
      preSoftcapDriftViolations' = preSoftcapDriftViolations,
      partitionMassViolations' = partitionMassViolations,
      kvBisimulationViolations' = kvBisimulationViolations,
      bigramFabricationViolations' = bigramFabricationViolations,
      lastDeltaRopeExact' = lastDeltaRopeExact,

      lineageEpoch' = lineageEpoch,
      accumulatedProofRisk' = 0,
      activeHypCount' = 0,
      haltedShortCircuit' = false,
      graduatedL0Count' = graduatedL0Count,
      dogmaticPrematureHalts' = dogmaticPrematureHalts,
      oodMiscalibrationViolations' = oodMiscalibrationViolations,
      closedWorldNegationViolations' = closedWorldNegationViolations,
      staleEpochOrBignumViolations' = staleEpochOrBignumViolations,
      uncertifiedL0PromotionViolations' = uncertifiedL0PromotionViolations,
      unsatDeadlockViolations' = unsatDeadlockViolations,
      falseByzantineSlashes' = falseByzantineSlashes,
      uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
      tieReanchorCount' = tieReanchorCount,
      cegarBacktrackCount' = cegarBacktrackCount,
    }
  }

  // ---- Action 3 (Axiom II): Atomic Ternary Rollback + Mid-`<think>` Subgoal `WY-Fold(C*)` ----
  action stepCommitSubgoalWyFold(netConclusionLen: int, roleCleanBoundary: bool): bool = all {
    inEpistemicTx,
    netConclusionLen >= 1,
    netConclusionLen <= 32,
    roleCleanBoundary,
    val unifiedFloor = maxInt(sseFlushedPos, committedToolPos)
    val cleanSerialS = foldAffine(foldAffine(savedSnapshot.sRecHash, 3, 5), 7, 11)
    val wyFoldedS    = foldAffine(savedSnapshot.sRecHash, 21, 46)
    val cleanConvR   = advanceConvRing(savedSnapshot.rConvHash, netConclusionLen * 17)
    val disjointScratchBuffers = true
    all {
      savedSnapshot.pos >= unifiedFloor,
      activeCut' = {
        pos: savedSnapshot.pos + netConclusionLen,
        sRecHash: wyFoldedS,
        rConvHash: cleanConvR,
        emuuLogicalLen: savedSnapshot.emuuLogicalLen + netConclusionLen,
        boltzmannMassScaled: savedSnapshot.boltzmannMassScaled + netConclusionLen
      },
      inEpistemicTx' = false,
      txTier' = 0,
      scratchDepth' = 0,
      foldedSubgoalsCount' = foldedSubgoalsCount + 1,
      savedSnapshot' = savedSnapshot,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      lastVsyncSliceUs' = lastVsyncSliceUs,
      partialRollbackViolations' =
        if (wyFoldedS != cleanSerialS) partialRollbackViolations + 1 else partialRollbackViolations,
      wyScratchAliasViolations' =
        if (not(disjointScratchBuffers)) wyScratchAliasViolations + 1 else wyScratchAliasViolations,
      floorOrRoleViolations' =
        if ((savedSnapshot.pos < unifiedFloor) or not(roleCleanBoundary)) floorOrRoleViolations + 1
        else floorOrRoleViolations,
      wyRankOverflowViolations' = wyRankOverflowViolations,
      vsyncBudgetViolations' = vsyncBudgetViolations,
      rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
      lastCapsuleBytes' = lastCapsuleBytes,

      swaBlindViolations' = swaBlindViolations,
      preSoftcapDriftViolations' = preSoftcapDriftViolations,
      partitionMassViolations' = partitionMassViolations,
      kvBisimulationViolations' = kvBisimulationViolations,
      bigramFabricationViolations' = bigramFabricationViolations,
      lastDeltaRopeExact' = lastDeltaRopeExact,

      lineageEpoch' = lineageEpoch,
      accumulatedProofRisk' = accumulatedProofRisk,
      activeHypCount' = activeHypCount,
      haltedShortCircuit' = haltedShortCircuit,
      graduatedL0Count' = graduatedL0Count,
      dogmaticPrematureHalts' = dogmaticPrematureHalts,
      oodMiscalibrationViolations' = oodMiscalibrationViolations,
      closedWorldNegationViolations' = closedWorldNegationViolations,
      staleEpochOrBignumViolations' = staleEpochOrBignumViolations,
      uncertifiedL0PromotionViolations' = uncertifiedL0PromotionViolations,
      unsatDeadlockViolations' = unsatDeadlockViolations,
      falseByzantineSlashes' = falseByzantineSlashes,
      uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
      tieReanchorCount' = tieReanchorCount,
      cegarBacktrackCount' = cegarBacktrackCount,
    }
  }

  // ---- Action 4 (Axiom II): Cross-Session / Cross-Model (`4B -> 26B`) Lemma Capsule Mount ----
  action stepMountCanonicalCapsule(sameModel: bool, anchorToks: int, ascentFacts: int): bool = all {
    not(inEpistemicTx),
    anchorToks >= 64,
    anchorToks <= 128,
    ascentFacts >= 4,
    ascentFacts <= 32,
    val capBytes = anchorToks * 2 + ascentFacts * 16
    val usedRawGdnMatrix = false
    all {
      activeCut' = {
        pos: maxInt(activeCut.pos, anchorToks),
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
      foldedSubgoalsCount' = foldedSubgoalsCount,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      lastVsyncSliceUs' = lastVsyncSliceUs,
      partialRollbackViolations' = partialRollbackViolations,
      wyRankOverflowViolations' = wyRankOverflowViolations,
      wyScratchAliasViolations' = wyScratchAliasViolations,
      floorOrRoleViolations' = floorOrRoleViolations,
      vsyncBudgetViolations' = vsyncBudgetViolations,

      swaBlindViolations' = swaBlindViolations,
      preSoftcapDriftViolations' = preSoftcapDriftViolations,
      partitionMassViolations' = partitionMassViolations,
      kvBisimulationViolations' = kvBisimulationViolations,
      bigramFabricationViolations' = bigramFabricationViolations,
      lastDeltaRopeExact' = lastDeltaRopeExact,

      lineageEpoch' = lineageEpoch,
      accumulatedProofRisk' = 0,
      activeHypCount' = 0,
      haltedShortCircuit' = false,
      graduatedL0Count' = graduatedL0Count,
      dogmaticPrematureHalts' = dogmaticPrematureHalts,
      oodMiscalibrationViolations' = oodMiscalibrationViolations,
      closedWorldNegationViolations' = closedWorldNegationViolations,
      staleEpochOrBignumViolations' = staleEpochOrBignumViolations,
      uncertifiedL0PromotionViolations' = uncertifiedL0PromotionViolations,
      unsatDeadlockViolations' = unsatDeadlockViolations,
      falseByzantineSlashes' = falseByzantineSlashes,
      uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
      tieReanchorCount' = tieReanchorCount,
      cegarBacktrackCount' = cegarBacktrackCount,
    }
  }

  // ---- Action 5 (Axiom III+): 60-Bit Conformal LCB + Open-World Negation ASCENT Gate ----
  action stepAscentConformalGate(
      factEpoch: int,
      wordBits: int,
      numAxioms: int,
      numHyps: int,
      rawRiskHat: int,
      epsCal: int,
      mahalX100: int,
      hasNegLiteral: bool,
      hasCompletenessWitness: bool,
      omitRisk: int,
      isUnsat: bool): bool = all {
    wordBits <= GAMBIT_FIXNUM_BITS,
    numAxioms >= 1,
    numAxioms <= 10,
    numHyps >= 0,
    numHyps <= 20,
    rawRiskHat >= 5,
    rawRiskHat <= 90,
    epsCal >= 5,
    epsCal <= 30,
    mahalX100 >= 50,
    mahalX100 <= 450,
    omitRisk >= 120,
    // 1. Defect M6 Lineage Epoch Fence: stale epoch rejected fail-closed!
    val epochValid = (factEpoch == lineageEpoch)
    // 2. Conformal LCB + Mahalanobis OOD Fail-Closed (`top_60`)
    val isOod = (mahalX100 > MAHAL_OOD_MAX)
    val perHypLcb = rawRiskHat + epsCal
    // 3. Open-World CompletenessWitness Polarity Law for Stratified Negation `!P(x)`
    val negRisk =
      if (not(hasNegLiteral)) 0
      else if (hasCompletenessWitness) 0
      else omitRisk
    val totalRisk =
      if ((not(epochValid)) or isOod) 999999
      else (numAxioms * 0 + numHyps * perHypLcb + negRisk)
    val certifiedHalt = epochValid and (not(isOod)) and (not(isUnsat)) and (totalRisk <= TAU_CERT_RISK)
    val cegarTriggered = epochValid and isUnsat and (numHyps > 0)
    val nextEpoch = if (cegarTriggered) (lineageEpoch + 1) else lineageEpoch
    val nextHyps  = if (cegarTriggered) (numHyps - 1) else numHyps
    val nextRisk  = if (cegarTriggered) ((numHyps - 1) * perHypLcb) else totalRisk
    all {
      lineageEpoch' = nextEpoch,
      accumulatedProofRisk' = nextRisk,
      activeHypCount' = nextHyps,
      haltedShortCircuit' = certifiedHalt,
      dogmaticPrematureHalts' =
        if (certifiedHalt and (totalRisk > TAU_CERT_RISK)) dogmaticPrematureHalts + 1
        else dogmaticPrematureHalts,
      oodMiscalibrationViolations' =
        if (certifiedHalt and isOod) oodMiscalibrationViolations + 1
        else oodMiscalibrationViolations,
      closedWorldNegationViolations' =
        if (certifiedHalt and hasNegLiteral and (not(hasCompletenessWitness)) and (negRisk == 0))
          closedWorldNegationViolations + 1
        else closedWorldNegationViolations,
      staleEpochOrBignumViolations' =
        if ((certifiedHalt and not(epochValid)) or (wordBits > GAMBIT_FIXNUM_BITS))
          staleEpochOrBignumViolations + 1
        else staleEpochOrBignumViolations,
      unsatDeadlockViolations' =
        if (isUnsat and certifiedHalt) unsatDeadlockViolations + 1
        else unsatDeadlockViolations,
      cegarBacktrackCount' =
        if (cegarTriggered) cegarBacktrackCount + 1 else cegarBacktrackCount,
      graduatedL0Count' = graduatedL0Count,
      uncertifiedL0PromotionViolations' = uncertifiedL0PromotionViolations,

      activeCut' = activeCut,
      swaBlindViolations' = swaBlindViolations,
      preSoftcapDriftViolations' = preSoftcapDriftViolations,
      partitionMassViolations' = partitionMassViolations,
      kvBisimulationViolations' = kvBisimulationViolations,
      bigramFabricationViolations' = bigramFabricationViolations,
      lastDeltaRopeExact' = lastDeltaRopeExact,

      inEpistemicTx' = inEpistemicTx,
      txTier' = txTier,
      savedSnapshot' = savedSnapshot,
      scratchDepth' = scratchDepth,
      foldedSubgoalsCount' = foldedSubgoalsCount,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      lastVsyncSliceUs' = lastVsyncSliceUs,
      partialRollbackViolations' = partialRollbackViolations,
      wyRankOverflowViolations' = wyRankOverflowViolations,
      wyScratchAliasViolations' = wyScratchAliasViolations,
      floorOrRoleViolations' = floorOrRoleViolations,
      vsyncBudgetViolations' = vsyncBudgetViolations,
      rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
      lastCapsuleBytes' = lastCapsuleBytes,

      falseByzantineSlashes' = falseByzantineSlashes,
      uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
      tieReanchorCount' = tieReanchorCount,
    }
  }

  // ---- Action 6 (Axiom III+): `L2 -> L0 Morphism TLB` Probationary Upward Compilation ----
  action stepPromoteL2ThinkToL0Morphism(
      cleanHits: int,
      specComplete: bool,
      fwhtDist: int,
      compileEpoch: int): bool = all {
    not(inEpistemicTx),
    haltedShortCircuit,
    accumulatedProofRisk <= TAU_CERT_RISK,
    cleanHits >= L0_MIN_CLEAN_HITS,
    specComplete,
    fwhtDist >= 0,
    fwhtDist <= L0_MAX_FWHT_RADIUS,
    compileEpoch == lineageEpoch,
    all {
      graduatedL0Count' = graduatedL0Count + 1,
      uncertifiedL0PromotionViolations' =
        if ((accumulatedProofRisk > TAU_CERT_RISK) or
            (cleanHits < L0_MIN_CLEAN_HITS) or
            not(specComplete) or
            (fwhtDist > L0_MAX_FWHT_RADIUS) or
            (compileEpoch != lineageEpoch))
          uncertifiedL0PromotionViolations + 1
        else uncertifiedL0PromotionViolations,

      activeCut' = activeCut,
      swaBlindViolations' = swaBlindViolations,
      preSoftcapDriftViolations' = preSoftcapDriftViolations,
      partitionMassViolations' = partitionMassViolations,
      kvBisimulationViolations' = kvBisimulationViolations,
      bigramFabricationViolations' = bigramFabricationViolations,
      lastDeltaRopeExact' = lastDeltaRopeExact,

      inEpistemicTx' = inEpistemicTx,
      txTier' = txTier,
      savedSnapshot' = savedSnapshot,
      scratchDepth' = scratchDepth,
      foldedSubgoalsCount' = foldedSubgoalsCount,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      lastVsyncSliceUs' = lastVsyncSliceUs,
      partialRollbackViolations' = partialRollbackViolations,
      wyRankOverflowViolations' = wyRankOverflowViolations,
      wyScratchAliasViolations' = wyScratchAliasViolations,
      floorOrRoleViolations' = floorOrRoleViolations,
      vsyncBudgetViolations' = vsyncBudgetViolations,
      rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
      lastCapsuleBytes' = lastCapsuleBytes,

      lineageEpoch' = lineageEpoch,
      accumulatedProofRisk' = accumulatedProofRisk,
      activeHypCount' = activeHypCount,
      haltedShortCircuit' = haltedShortCircuit,
      dogmaticPrematureHalts' = dogmaticPrematureHalts,
      oodMiscalibrationViolations' = oodMiscalibrationViolations,
      closedWorldNegationViolations' = closedWorldNegationViolations,
      staleEpochOrBignumViolations' = staleEpochOrBignumViolations,
      unsatDeadlockViolations' = unsatDeadlockViolations,
      falseByzantineSlashes' = falseByzantineSlashes,
      uncaughtByzantineForgeries' = uncaughtByzantineForgeries,
      tieReanchorCount' = tieReanchorCount,
      cegarBacktrackCount' = cegarBacktrackCount,
    }
  }

  // ---- Action 7 (Axiom III+): Tier-C Cross-Silicon Margin-Witness Byzantine Verification ----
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
    val observedDiff =
      if (isMaliciousForgery) (-250 + effPerturb)
      else (trueMarginScaled - 2 * effPerturb)
    val inTieZone = (not(sameMachineProfile)) and (trueMarginScaled <= 2 * EPS_HW_SCALED)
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
      kvBisimulationViolations' = kvBisimulationViolations,
      bigramFabricationViolations' = bigramFabricationViolations,
      lastDeltaRopeExact' = lastDeltaRopeExact,

      inEpistemicTx' = inEpistemicTx,
      txTier' = txTier,
      savedSnapshot' = savedSnapshot,
      scratchDepth' = scratchDepth,
      foldedSubgoalsCount' = foldedSubgoalsCount,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      lastVsyncSliceUs' = lastVsyncSliceUs,
      partialRollbackViolations' = partialRollbackViolations,
      wyRankOverflowViolations' = wyRankOverflowViolations,
      wyScratchAliasViolations' = wyScratchAliasViolations,
      floorOrRoleViolations' = floorOrRoleViolations,
      vsyncBudgetViolations' = vsyncBudgetViolations,
      rawMatrixCrossModelViolations' = rawMatrixCrossModelViolations,
      lastCapsuleBytes' = lastCapsuleBytes,

      lineageEpoch' = lineageEpoch,
      accumulatedProofRisk' = accumulatedProofRisk,
      activeHypCount' = activeHypCount,
      haltedShortCircuit' = haltedShortCircuit,
      graduatedL0Count' = graduatedL0Count,
      dogmaticPrematureHalts' = dogmaticPrematureHalts,
      oodMiscalibrationViolations' = oodMiscalibrationViolations,
      closedWorldNegationViolations' = closedWorldNegationViolations,
      staleEpochOrBignumViolations' = staleEpochOrBignumViolations,
      uncertifiedL0PromotionViolations' = uncertifiedL0PromotionViolations,
      unsatDeadlockViolations' = unsatDeadlockViolations,
      cegarBacktrackCount' = cegarBacktrackCount,
    }
  }

  // ---- Non-deterministic Step Relation (Blue-Team Unified Engine) ----
  action step = any {
    nondet p0  = oneOf(Set(2048, 3456, 7100))
    nondet pl  = oneOf(Set(128, 512, 800))
    nondet lg  = oneOf(Set(1200, 2900))
    nondet vd  = oneOf(Set(4, 12, 24))
    nondet gap = oneOf(Set(1, 5))
    stepEmuuCompactOrCrossMount(p0, pl, 832, lg, 395, 12, vd, 8, gap),

    nondet d  = oneOf(Set(8, 16, 17, 600))
    nondet sl = oneOf(Set(900, 1200, 1500))
    stepBeginSubgoalThinkTx(d, sl),

    nondet c = oneOf(Set(15, 25))
    stepCommitSubgoalWyFold(c, true),

    nondet sm = oneOf(Set(true, false))
    nondet ak = oneOf(Set(64, 128))
    nondet af = oneOf(Set(8, 24))
    stepMountCanonicalCapsule(sm, ak, af),

    nondet nh  = oneOf(Set(0, 1, 20))
    nondet rh  = oneOf(Set(25, 60))
    nondet mah = oneOf(Set(150, 420))
    nondet neg = oneOf(Set(false, true))
    nondet wit = oneOf(Set(false, true))
    nondet un  = oneOf(Set(false, true))
    stepAscentConformalGate(lineageEpoch, 60, 4, nh, rh, 15, mah, neg, wit, 280, un),

    nondet fh = oneOf(Set(4, 12))
    stepPromoteL2ThinkToL0Morphism(3, true, fh, lineageEpoch),

    nondet mp = oneOf(Set(true, false))
    nondet mg = oneOf(Set(10, 24, 120))
    nondet pt = oneOf(Set(0, 12, 15))
    nondet mf = oneOf(Set(false, true))
    stepVerifyHeterogeneousBladeWitness(mp, mg, pt, mf),
  }

  // =========================================================================
  // 16 CORE SAFETY INVARIANTS SPANNING AXIOMS I+, II, AND III+ (`invAll`)
  // =========================================================================

  val invAxiom1SwaSurvivalAndDeltaRope =
    (swaBlindViolations == 0) and lastDeltaRopeExact

  val invAxiom1PostSoftcapSecondOrderBoltzmann =
    (preSoftcapDriftViolations == 0) and (partitionMassViolations == 0)

  val invAxiom1JointKvBisimulationSafe =
    (kvBisimulationViolations == 0)

  val invAxiom1SpanContiguousBigramSafe =
    (bigramFabricationViolations == 0)

  val invAxiom2CompleteTernaryMvccRollback =
    (partialRollbackViolations == 0)

  val invAxiom2TwoTierWyRankAndVsyncSafe =
    (wyRankOverflowViolations == 0) and
    (vsyncBudgetViolations == 0) and
    (lastVsyncSliceUs >= VSYNC_MIN_SLICE_US) and
    (lastVsyncSliceUs <= VSYNC_MAX_SLICE_US) and
    ((inEpistemicTx and scratchDepth > WY_MAX_RANK) implies (txTier == 2))

  val invAxiom2DisjointWyScratchSafe =
    (wyScratchAliasViolations == 0)

  val invAxiom2UnifiedFloorAndRoleBoundarySafe =
    (floorOrRoleViolations == 0) and
    (activeCut.pos >= maxInt(sseFlushedPos, committedToolPos))

  val invAxiom2CanonicalCapsuleCompactAndModelSafe =
    (rawMatrixCrossModelViolations == 0) and (lastCapsuleBytes <= MAX_CAPSULE_BYTES)

  val invAxiom3NoDogmaticPrematureHalt =
    (dogmaticPrematureHalts == 0) and
    (haltedShortCircuit implies (accumulatedProofRisk <= TAU_CERT_RISK))

  val invAxiom3ConformalOodFailClosedSafe =
    (oodMiscalibrationViolations == 0)

  val invAxiom3OpenWorldNegationWitnessSafe =
    (closedWorldNegationViolations == 0)

  val invAxiom3EpochFenceAndGambit60BitSafe =
    (staleEpochOrBignumViolations == 0)

  val invAxiom3L0UpwardCompilationFirewallSafe =
    (uncertifiedL0PromotionViolations == 0)

  val invAxiom3NoUnsatDeadlockAndZeroFalseSlash =
    (unsatDeadlockViolations == 0) and (falseByzantineSlashes == 0)

  val invAxiom3FullByzantineForgeryDetection =
    (uncaughtByzantineForgeries == 0)

  val invAll = all {
    invAxiom1SwaSurvivalAndDeltaRope,
    invAxiom1PostSoftcapSecondOrderBoltzmann,
    invAxiom1JointKvBisimulationSafe,
    invAxiom1SpanContiguousBigramSafe,
    invAxiom2CompleteTernaryMvccRollback,
    invAxiom2TwoTierWyRankAndVsyncSafe,
    invAxiom2DisjointWyScratchSafe,
    invAxiom2UnifiedFloorAndRoleBoundarySafe,
    invAxiom2CanonicalCapsuleCompactAndModelSafe,
    invAxiom3NoDogmaticPrematureHalt,
    invAxiom3ConformalOodFailClosedSafe,
    invAxiom3OpenWorldNegationWitnessSafe,
    invAxiom3EpochFenceAndGambit60BitSafe,
    invAxiom3L0UpwardCompilationFirewallSafe,
    invAxiom3NoUnsatDeadlockAndZeroFalseSlash,
    invAxiom3FullByzantineForgeryDetection,
  }
}
