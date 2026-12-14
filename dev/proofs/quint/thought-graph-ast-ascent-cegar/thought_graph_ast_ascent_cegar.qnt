// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ThoughtGraphAstBase.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutant).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module thought_graph_ast_ascent_cegar_base {
  import thought_graph_ast_constants.* from "./thought_graph_ast_constants"

  var lineageEpoch: int
  var rewindsUsed: int
  var sseFlushedByte: int
  var committedToolByte: int
  var remainingCandidateHyps: int
  var preservedOrthogonalSolved: int
  var reclaimedKvSlots: int
  var shortCircuitCertified: bool
  var l0Graduated: bool
  var charOffsetSkewViolations: int
  var oneHopLineageLeakViolations: int
  var staleEpochResurrectionViolations: int
  var overlappingWaveViolations: int
  var floorOrIrreversibleViolations: int
  var foldCstDivergenceViolations: int
  var conv1dSeamLeakViolations: int
  var singleBarrierDogmaticCloseViolations: int
  var activeAscendIsland: int
  var capsuleMountMode: int
  var abPackstoreHydratedGen: int
  var speculativeVerifyWaves: int
  var ascendJvcaOrSuper32Violations: int
  var crossModelCapsuleViolations: int
  var abPackstoreIntegrityViolations: int
  var speculativeBatchViolations: int
  var vsyncUiHeadroomUs: int
  var tier1SlcUsedKiB: int
  var fwhtTrustRadius: int
  var meshRevocationEpoch: int
  var meshFrameVerifyUs: int
  var meshCrdtPopcount: int
  var vsyncOrCowSlabViolations: int
  var fwhtPoolOrAutonomyViolations: int
  var byzantinePoisonOrVoteLeakViolations: int
  var crossSiliconFalseSlashOrDdosViolations: int
  var e2eOracleCommittedPos: int
  var e2eSpinTokensExcised: int
  var cxlRdmaInFlightSlots: int
  var cxlRdmaRqCreditsLeft: int
  var cxlRdmaRingClosed: bool
  var e2eOrchestratorOrLookaheadViolations: int
  var e2eLifecycleFenceOrAutonomyViolations: int
  var cxlRdmaTornPhaseOrRnrOverrunViolations: int
  var cxlRdmaReplayBurnOrPostCloseUafViolations: int

  action init = all {
    lineageEpoch' = 1,
    rewindsUsed' = 0,
    sseFlushedByte' = 12,
    committedToolByte' = 24,
    remainingCandidateHyps' = 4,
    preservedOrthogonalSolved' = 2,
    reclaimedKvSlots' = 0,
    shortCircuitCertified' = false,
    l0Graduated' = false,
    charOffsetSkewViolations' = 0,
    oneHopLineageLeakViolations' = 0,
    staleEpochResurrectionViolations' = 0,
    overlappingWaveViolations' = 0,
    floorOrIrreversibleViolations' = 0,
    foldCstDivergenceViolations' = 0,
    conv1dSeamLeakViolations' = 0,
    singleBarrierDogmaticCloseViolations' = 0,
    activeAscendIsland' = 0,
    capsuleMountMode' = 0,
    abPackstoreHydratedGen' = 0,
    speculativeVerifyWaves' = 0,
    ascendJvcaOrSuper32Violations' = 0,
    crossModelCapsuleViolations' = 0,
    abPackstoreIntegrityViolations' = 0,
    speculativeBatchViolations' = 0,
    vsyncUiHeadroomUs' = 8333,
    tier1SlcUsedKiB' = 15360,
    fwhtTrustRadius' = 16,
    meshRevocationEpoch' = 1,
    meshFrameVerifyUs' = 0,
    meshCrdtPopcount' = 0,
    vsyncOrCowSlabViolations' = 0,
    fwhtPoolOrAutonomyViolations' = 0,
    byzantinePoisonOrVoteLeakViolations' = 0,
    crossSiliconFalseSlashOrDdosViolations' = 0,
    e2eOracleCommittedPos' = 0,
    e2eSpinTokensExcised' = 0,
    cxlRdmaInFlightSlots' = 0,
    cxlRdmaRqCreditsLeft' = 64,
    cxlRdmaRingClosed' = false,
    e2eOrchestratorOrLookaheadViolations' = 0,
    e2eLifecycleFenceOrAutonomyViolations' = 0,
    cxlRdmaTornPhaseOrRnrOverrunViolations' = 0,
    cxlRdmaReplayBurnOrPostCloseUafViolations' = 0,
  }

  action stepProjectFoldGraphToAscent(prefixChars: int, utf8ExtraBytes: int, keywordFilteredToPunct: bool, factEpoch: int, totalRiskMilli: int, hasConflict: bool, tripleBarrierOk: bool, cleanHits: int): bool = all {
    (prefixChars >= 16),
    (utf8ExtraBytes >= 0),
    val cstStartByte = (prefixChars + utf8ExtraBytes)
    val foldStartByte = (if (keywordFilteredToPunct) (prefixChars + utf8ExtraBytes) else ((prefixChars + utf8ExtraBytes) - 4))
    val epochMatch = (factEpoch == lineageEpoch)
    val ascentOk = and {
    epochMatch,
    not(hasConflict),
    (totalRiskMilli <= TAU_CERT_MILLI)
  }
    val canHalt = (ascentOk and tripleBarrierOk)
    val canGraduateL0 = (canHalt and (cleanHits >= 3))
    all {
      shortCircuitCertified' = canHalt,
      l0Graduated' = (l0Graduated or canGraduateL0),
      foldCstDivergenceViolations' = (if ((foldStartByte != cstStartByte)) (foldCstDivergenceViolations + 1) else foldCstDivergenceViolations),
      staleEpochResurrectionViolations' = (if ((not(epochMatch) and canHalt)) (staleEpochResurrectionViolations + 1) else staleEpochResurrectionViolations),
      singleBarrierDogmaticCloseViolations' = (if ((canHalt and (not(ascentOk) or not(tripleBarrierOk)))) (singleBarrierDogmaticCloseViolations + 1) else singleBarrierDogmaticCloseViolations),
      lineageEpoch' = lineageEpoch, rewindsUsed' = rewindsUsed, sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, remainingCandidateHyps' = remainingCandidateHyps, preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots, charOffsetSkewViolations' = charOffsetSkewViolations, oneHopLineageLeakViolations' = oneHopLineageLeakViolations, overlappingWaveViolations' = overlappingWaveViolations, floorOrIrreversibleViolations' = floorOrIrreversibleViolations, conv1dSeamLeakViolations' = conv1dSeamLeakViolations,
      activeAscendIsland' = activeAscendIsland, capsuleMountMode' = capsuleMountMode, abPackstoreHydratedGen' = abPackstoreHydratedGen, speculativeVerifyWaves' = speculativeVerifyWaves, ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations, crossModelCapsuleViolations' = crossModelCapsuleViolations,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations, speculativeBatchViolations' = speculativeBatchViolations, vsyncUiHeadroomUs' = vsyncUiHeadroomUs, tier1SlcUsedKiB' = tier1SlcUsedKiB, fwhtTrustRadius' = fwhtTrustRadius, meshRevocationEpoch' = meshRevocationEpoch,
      meshFrameVerifyUs' = meshFrameVerifyUs, meshCrdtPopcount' = meshCrdtPopcount, vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations, fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations, byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations, crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations,
      e2eOracleCommittedPos' = e2eOracleCommittedPos, e2eSpinTokensExcised' = e2eSpinTokensExcised, cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots, cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft, cxlRdmaRingClosed' = cxlRdmaRingClosed, e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations, cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations, cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    },
  }

  action stepScheduleMconeWaveAndTernaryWyFold(coneOverlap: bool, transitiveDepBetweenPair: bool, bothIrreversible: bool, restoreConvRing: bool, dirtyTokens: int, lemmaTokens: int): bool = all {
    not(shortCircuitCertified),
    (dirtyTokens > lemmaTokens),
    (lemmaTokens >= 1),
    not(coneOverlap),
    not(transitiveDepBetweenPair),
    not(bothIrreversible),
    restoreConvRing,
    val disjointOk = and {
    not(coneOverlap),
    not(transitiveDepBetweenPair),
    not(bothIrreversible)
  }
    all {
      reclaimedKvSlots' = (reclaimedKvSlots + (dirtyTokens - lemmaTokens)),
      overlappingWaveViolations' = (if (not(disjointOk)) (overlappingWaveViolations + 1) else overlappingWaveViolations),
      conv1dSeamLeakViolations' = (if (not(restoreConvRing)) (conv1dSeamLeakViolations + 1) else conv1dSeamLeakViolations),
      lineageEpoch' = lineageEpoch, rewindsUsed' = rewindsUsed, sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, remainingCandidateHyps' = remainingCandidateHyps, preservedOrthogonalSolved' = preservedOrthogonalSolved,
      shortCircuitCertified' = shortCircuitCertified, l0Graduated' = l0Graduated, charOffsetSkewViolations' = charOffsetSkewViolations, oneHopLineageLeakViolations' = oneHopLineageLeakViolations, staleEpochResurrectionViolations' = staleEpochResurrectionViolations, floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations, singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations, activeAscendIsland' = activeAscendIsland, capsuleMountMode' = capsuleMountMode, abPackstoreHydratedGen' = abPackstoreHydratedGen, speculativeVerifyWaves' = speculativeVerifyWaves,
      ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations, crossModelCapsuleViolations' = crossModelCapsuleViolations, abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations, speculativeBatchViolations' = speculativeBatchViolations, vsyncUiHeadroomUs' = vsyncUiHeadroomUs, tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius, meshRevocationEpoch' = meshRevocationEpoch, meshFrameVerifyUs' = meshFrameVerifyUs, meshCrdtPopcount' = meshCrdtPopcount, vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations, fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations, crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations, e2eOracleCommittedPos' = e2eOracleCommittedPos, e2eSpinTokensExcised' = e2eSpinTokensExcised, cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots, cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed, e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations, e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations, cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations, cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    },
  }

  action stepExecuteCulpritConeCegarRepair(prefixCharLen: int, utf8ExtraBytes: int, culpritIrreversible: bool, sfxIsTwoHopDescendant: bool, sfxConeOverlapsCulprit: bool): bool = {
    val unifiedFloor = maxInt(sseFlushedByte, committedToolByte)
    val culpritBytePos = (prefixCharLen + utf8ExtraBytes)
    val editStartByte = (prefixCharLen + utf8ExtraBytes)
    val floorSafe = ((culpritBytePos >= unifiedFloor) and not(culpritIrreversible))
    val admitSuffixR0 = (not(sfxIsTwoHopDescendant) and not(sfxConeOverlapsCulprit))
    all {
      not(shortCircuitCertified),
      (rewindsUsed < MAX_REWINDS),
      (remainingCandidateHyps >= 1),
      (prefixCharLen >= 32),
      (utf8ExtraBytes >= 1),
      floorSafe,
      lineageEpoch' = (lineageEpoch + 1),
      rewindsUsed' = (rewindsUsed + 1),
      remainingCandidateHyps' = (remainingCandidateHyps - 1),
      preservedOrthogonalSolved' = (if (admitSuffixR0) 2 else 1),
      shortCircuitCertified' = false,
      charOffsetSkewViolations' = (if ((editStartByte != culpritBytePos)) (charOffsetSkewViolations + 1) else charOffsetSkewViolations),
      oneHopLineageLeakViolations' = (if ((admitSuffixR0 and sfxIsTwoHopDescendant)) (oneHopLineageLeakViolations + 1) else oneHopLineageLeakViolations),
      floorOrIrreversibleViolations' = (if (not(floorSafe)) (floorOrIrreversibleViolations + 1) else floorOrIrreversibleViolations),
      sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, reclaimedKvSlots' = reclaimedKvSlots, l0Graduated' = l0Graduated, staleEpochResurrectionViolations' = staleEpochResurrectionViolations, overlappingWaveViolations' = overlappingWaveViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations, conv1dSeamLeakViolations' = conv1dSeamLeakViolations, singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations, activeAscendIsland' = activeAscendIsland, capsuleMountMode' = capsuleMountMode, abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves, ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations, crossModelCapsuleViolations' = crossModelCapsuleViolations, abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations, speculativeBatchViolations' = speculativeBatchViolations, vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB, fwhtTrustRadius' = fwhtTrustRadius, meshRevocationEpoch' = meshRevocationEpoch, meshFrameVerifyUs' = meshFrameVerifyUs, meshCrdtPopcount' = meshCrdtPopcount, vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations, byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations, crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations, e2eOracleCommittedPos' = e2eOracleCommittedPos, e2eSpinTokensExcised' = e2eSpinTokensExcised, cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft, cxlRdmaRingClosed' = cxlRdmaRingClosed, e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations, e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations, cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations, cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  action stepScheduleSuper32AndAscendUbCube(mEffRows: int, ubUsedKiB: int, eCubeUj: int, eVecUj: int, tCubeUs: int, tVecUs: int, super32FalseNegatives: int): bool = all {
    (super32FalseNegatives == 0),
    (ubUsedKiB <= MAX_UB_KIB),
    val wakeCube = and {
    (mEffRows >= 16),
    (ubUsedKiB <= MAX_UB_KIB),
    (eCubeUj < eVecUj),
    (tCubeUs < tVecUs)
  }
    val nextIsland = (if (wakeCube) 1 else 0)
    all {
      activeAscendIsland' = nextIsland,
      ascendJvcaOrSuper32Violations' = (if (or {
    (super32FalseNegatives > 0),
    (ubUsedKiB > MAX_UB_KIB),
    ((nextIsland == 1) and or {
    (mEffRows < 16),
    (eCubeUj >= eVecUj),
    (tCubeUs >= tVecUs)
  })
  }) (ascendJvcaOrSuper32Violations + 1) else ascendJvcaOrSuper32Violations),
      lineageEpoch' = lineageEpoch, rewindsUsed' = rewindsUsed, sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, remainingCandidateHyps' = remainingCandidateHyps, preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots, shortCircuitCertified' = shortCircuitCertified, l0Graduated' = l0Graduated, charOffsetSkewViolations' = charOffsetSkewViolations, oneHopLineageLeakViolations' = oneHopLineageLeakViolations, staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations, floorOrIrreversibleViolations' = floorOrIrreversibleViolations, foldCstDivergenceViolations' = foldCstDivergenceViolations, conv1dSeamLeakViolations' = conv1dSeamLeakViolations, singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations, capsuleMountMode' = capsuleMountMode,
      abPackstoreHydratedGen' = abPackstoreHydratedGen, speculativeVerifyWaves' = speculativeVerifyWaves, crossModelCapsuleViolations' = crossModelCapsuleViolations, abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations, speculativeBatchViolations' = speculativeBatchViolations, vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB, fwhtTrustRadius' = fwhtTrustRadius, meshRevocationEpoch' = meshRevocationEpoch, meshFrameVerifyUs' = meshFrameVerifyUs, meshCrdtPopcount' = meshCrdtPopcount, vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations, byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations, crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations, e2eOracleCommittedPos' = e2eOracleCommittedPos, e2eSpinTokensExcised' = e2eSpinTokensExcised, cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft, cxlRdmaRingClosed' = cxlRdmaRingClosed, e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations, e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations, cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations, cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    },
  }

  action stepMountCrossModelLemmaCapsule(byteSize: int, ibBits: int, macAndSpecOk: bool, factEpoch: int, targetRiskMilli: int, marginMilli: int, twoEpsHwMilli: int): bool = all {
    shortCircuitCertified,
    (byteSize > 0),
    (byteSize <= MAX_CAP_BYTES),
    (ibBits <= MAX_CAP_IB_BITS),
    macAndSpecOk,
    (factEpoch == lineageEpoch),
    (targetRiskMilli <= TAU_CERT_MILLI),
    (marginMilli >= 0),
    val nextMode = (if ((marginMilli > twoEpsHwMilli)) 2 else 1)
    all {
      capsuleMountMode' = nextMode,
      crossModelCapsuleViolations' = (if (or {
    (byteSize > MAX_CAP_BYTES),
    (ibBits > MAX_CAP_IB_BITS),
    not(macAndSpecOk),
    (factEpoch != lineageEpoch),
    (targetRiskMilli > TAU_CERT_MILLI),
    (marginMilli < 0),
    ((nextMode == 2) and (marginMilli <= twoEpsHwMilli))
  }) (crossModelCapsuleViolations + 1) else crossModelCapsuleViolations),
      lineageEpoch' = lineageEpoch, rewindsUsed' = rewindsUsed, sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, remainingCandidateHyps' = remainingCandidateHyps, preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots, shortCircuitCertified' = shortCircuitCertified, l0Graduated' = l0Graduated, charOffsetSkewViolations' = charOffsetSkewViolations, oneHopLineageLeakViolations' = oneHopLineageLeakViolations, staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations, floorOrIrreversibleViolations' = floorOrIrreversibleViolations, foldCstDivergenceViolations' = foldCstDivergenceViolations, conv1dSeamLeakViolations' = conv1dSeamLeakViolations, singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations, activeAscendIsland' = activeAscendIsland,
      abPackstoreHydratedGen' = abPackstoreHydratedGen, speculativeVerifyWaves' = speculativeVerifyWaves, ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations, abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations, speculativeBatchViolations' = speculativeBatchViolations, vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB, fwhtTrustRadius' = fwhtTrustRadius, meshRevocationEpoch' = meshRevocationEpoch, meshFrameVerifyUs' = meshFrameVerifyUs, meshCrdtPopcount' = meshCrdtPopcount, vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations, byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations, crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations, e2eOracleCommittedPos' = e2eOracleCommittedPos, e2eSpinTokensExcised' = e2eSpinTokensExcised, cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft, cxlRdmaRingClosed' = cxlRdmaRingClosed, e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations, e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations, cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations, cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    },
  }

  action stepHydrateAbPackstoreAndWarmL0(newestGen: int, newestCrcOk: bool, prevCrcOk: bool, firewall9Ok: bool, zeroPersistedClosures: bool): bool = all {
    (newestGen >= 2),
    firewall9Ok,
    zeroPersistedClosures,
    (newestCrcOk or prevCrcOk),
    val chosenGen = (if (newestCrcOk) newestGen else (newestGen - 1))
    all {
      abPackstoreHydratedGen' = chosenGen,
      l0Graduated' = true,
      abPackstoreIntegrityViolations' = (if (or {
    not(firewall9Ok),
    not(zeroPersistedClosures),
    (chosenGen < 1),
    (not(newestCrcOk) and (chosenGen == newestGen))
  }) (abPackstoreIntegrityViolations + 1) else abPackstoreIntegrityViolations),
      lineageEpoch' = lineageEpoch, rewindsUsed' = rewindsUsed, sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, remainingCandidateHyps' = remainingCandidateHyps, preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots, shortCircuitCertified' = shortCircuitCertified, charOffsetSkewViolations' = charOffsetSkewViolations, oneHopLineageLeakViolations' = oneHopLineageLeakViolations, staleEpochResurrectionViolations' = staleEpochResurrectionViolations, overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations, foldCstDivergenceViolations' = foldCstDivergenceViolations, conv1dSeamLeakViolations' = conv1dSeamLeakViolations, singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations, activeAscendIsland' = activeAscendIsland, capsuleMountMode' = capsuleMountMode,
      speculativeVerifyWaves' = speculativeVerifyWaves, ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations, crossModelCapsuleViolations' = crossModelCapsuleViolations, speculativeBatchViolations' = speculativeBatchViolations, vsyncUiHeadroomUs' = vsyncUiHeadroomUs, tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius, meshRevocationEpoch' = meshRevocationEpoch, meshFrameVerifyUs' = meshFrameVerifyUs, meshCrdtPopcount' = meshCrdtPopcount, vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations, fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations, crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations, e2eOracleCommittedPos' = e2eOracleCommittedPos, e2eSpinTokensExcised' = e2eSpinTokensExcised, cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots, cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed, e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations, e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations, cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations, cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    },
  }

  action stepCoalesceSpeculativeVerifyBatch(nClear: int, nTie: int, nRejected: int, taintedTouchedTargetKv: bool): bool = all {
    (nClear >= 0),
    (nTie >= 0),
    (nRejected >= 0),
    (((nClear + nTie) + nRejected) >= 1),
    not(taintedTouchedTargetKv),
    val vWaves = (if ((nTie > 0)) 1 else 0)
    val nextIsland = (if (((nClear + nTie) >= 1)) 1 else activeAscendIsland)
    all {
      speculativeVerifyWaves' = vWaves,
      activeAscendIsland' = nextIsland,
      reclaimedKvSlots' = (reclaimedKvSlots + ((nClear + nTie) * 160)),
      l0Graduated' = (l0Graduated or (nClear >= 1)),
      capsuleMountMode' = (if ((nClear >= 1)) 2 else capsuleMountMode),
      speculativeBatchViolations' = (if (or {
    taintedTouchedTargetKv,
    (vWaves > 1),
    ((nTie == 0) and (vWaves != 0))
  }) (speculativeBatchViolations + 1) else speculativeBatchViolations),
      lineageEpoch' = lineageEpoch, rewindsUsed' = rewindsUsed, sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, remainingCandidateHyps' = remainingCandidateHyps, preservedOrthogonalSolved' = preservedOrthogonalSolved,
      shortCircuitCertified' = shortCircuitCertified, charOffsetSkewViolations' = charOffsetSkewViolations, oneHopLineageLeakViolations' = oneHopLineageLeakViolations, staleEpochResurrectionViolations' = staleEpochResurrectionViolations, overlappingWaveViolations' = overlappingWaveViolations, floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations, conv1dSeamLeakViolations' = conv1dSeamLeakViolations, singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations, abPackstoreHydratedGen' = abPackstoreHydratedGen, ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations, crossModelCapsuleViolations' = crossModelCapsuleViolations,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations, vsyncUiHeadroomUs' = vsyncUiHeadroomUs, tier1SlcUsedKiB' = tier1SlcUsedKiB, fwhtTrustRadius' = fwhtTrustRadius, meshRevocationEpoch' = meshRevocationEpoch, meshFrameVerifyUs' = meshFrameVerifyUs,
      meshCrdtPopcount' = meshCrdtPopcount, vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations, fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations, byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations, crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations, e2eOracleCommittedPos' = e2eOracleCommittedPos,
      e2eSpinTokensExcised' = e2eSpinTokensExcised, cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots, cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft, cxlRdmaRingClosed' = cxlRdmaRingClosed, e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations, e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations, cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    },
  }

  action stepVsyncFrameQuantumAndTwoTierCowSlice(fgSliceUs: int, fgWaiting: int, hostPressure: int, exploreDepth: int, parkedSlots: int, parkedKiB: int): bool = {
    val bgGrant = (if (((fgWaiting > 0) or (hostPressure > 0))) 0 else 1100)
    val totalFrameUs = (fgSliceUs + bgGrant)
    val headroom = (8333 - totalFrameUs)
    val effRank = (if ((exploreDepth <= 16)) exploreDepth else 16)
    val slcKiB = (15360 + (effRank * 512))
    all {
      ((fgSliceUs == 0) or ((fgSliceUs >= 800) and (fgSliceUs <= 1500))),
      (fgWaiting >= 0),
      (hostPressure >= 0),
      (exploreDepth >= 0),
      (parkedSlots >= 0),
      (parkedSlots <= 4),
      (parkedKiB >= 0),
      (parkedKiB <= 1024),
      (totalFrameUs <= 4000),
      vsyncUiHeadroomUs' = headroom,
      tier1SlcUsedKiB' = slcKiB,
      vsyncOrCowSlabViolations' = (if (or {
    (headroom < 4333),
    (slcKiB > 24576),
    (((fgWaiting > 0) or (hostPressure > 0)) and (bgGrant > 0)),
    (parkedSlots > 4),
    (parkedKiB > 1024)
  }) (vsyncOrCowSlabViolations + 1) else vsyncOrCowSlabViolations),
      lineageEpoch' = lineageEpoch, rewindsUsed' = rewindsUsed, sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, remainingCandidateHyps' = remainingCandidateHyps, preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots, shortCircuitCertified' = shortCircuitCertified, l0Graduated' = l0Graduated, charOffsetSkewViolations' = charOffsetSkewViolations, oneHopLineageLeakViolations' = oneHopLineageLeakViolations, staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations, floorOrIrreversibleViolations' = floorOrIrreversibleViolations, foldCstDivergenceViolations' = foldCstDivergenceViolations, conv1dSeamLeakViolations' = conv1dSeamLeakViolations, singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations, activeAscendIsland' = activeAscendIsland,
      capsuleMountMode' = capsuleMountMode, abPackstoreHydratedGen' = abPackstoreHydratedGen, speculativeVerifyWaves' = speculativeVerifyWaves, ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations, crossModelCapsuleViolations' = crossModelCapsuleViolations, abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      speculativeBatchViolations' = speculativeBatchViolations, fwhtTrustRadius' = fwhtTrustRadius, meshRevocationEpoch' = meshRevocationEpoch, meshFrameVerifyUs' = meshFrameVerifyUs, meshCrdtPopcount' = meshCrdtPopcount, fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations, crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations, e2eOracleCommittedPos' = e2eOracleCommittedPos, e2eSpinTokensExcised' = e2eSpinTokensExcised, cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots, cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed, e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations, e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations, cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations, cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  action stepProbeFwhtSharedCapsulePoolAndShrink(fwhtDist: int, specComplete: bool, counterexampleDelta: int): bool = all {
    (fwhtDist >= 0),
    (counterexampleDelta >= 0),
    val targetR = (if ((counterexampleDelta > 0)) (counterexampleDelta - 1) else fwhtTrustRadius)
    val nextR = (if ((targetR < fwhtTrustRadius)) targetR else fwhtTrustRadius)
    val silentHit = and {
    specComplete,
    (fwhtDist <= nextR),
    (nextR <= 16)
  }
    all {
      fwhtTrustRadius' = nextR,
      l0Graduated' = (l0Graduated or silentHit),
      fwhtPoolOrAutonomyViolations' = (if (or {
    (nextR > fwhtTrustRadius),
    (nextR > 16),
    (not(specComplete) and silentHit),
    ((counterexampleDelta > 0) and (nextR >= counterexampleDelta))
  }) (fwhtPoolOrAutonomyViolations + 1) else fwhtPoolOrAutonomyViolations),
      lineageEpoch' = lineageEpoch, rewindsUsed' = rewindsUsed, sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, remainingCandidateHyps' = remainingCandidateHyps, preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots, shortCircuitCertified' = shortCircuitCertified, charOffsetSkewViolations' = charOffsetSkewViolations, oneHopLineageLeakViolations' = oneHopLineageLeakViolations, staleEpochResurrectionViolations' = staleEpochResurrectionViolations, overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations, foldCstDivergenceViolations' = foldCstDivergenceViolations, conv1dSeamLeakViolations' = conv1dSeamLeakViolations, singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations, activeAscendIsland' = activeAscendIsland, capsuleMountMode' = capsuleMountMode,
      abPackstoreHydratedGen' = abPackstoreHydratedGen, speculativeVerifyWaves' = speculativeVerifyWaves, ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations, crossModelCapsuleViolations' = crossModelCapsuleViolations, abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations, speculativeBatchViolations' = speculativeBatchViolations,
      vsyncUiHeadroomUs' = vsyncUiHeadroomUs, tier1SlcUsedKiB' = tier1SlcUsedKiB, meshRevocationEpoch' = meshRevocationEpoch, meshFrameVerifyUs' = meshFrameVerifyUs, meshCrdtPopcount' = meshCrdtPopcount, vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations, crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations, e2eOracleCommittedPos' = e2eOracleCommittedPos, e2eSpinTokensExcised' = e2eSpinTokensExcised, cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots, cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed, e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations, e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations, cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations, cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    },
  }

  action stepAdmitSuperByzantineCrossSiliconCapsule(peerVotes: int, verifyCostUs: int, logitDriftMilli: int, twoEpsHwMilli: int, marginMilli: int, proofAndCapOk: bool, pktEpoch: int): bool = all {
    (peerVotes >= 0),
    (verifyCostUs >= 1),
    (logitDriftMilli >= 0),
    (twoEpsHwMilli >= 0),
    val epochFresh = (pktEpoch >= meshRevocationEpoch)
    val withinClamp = ((meshFrameVerifyUs + verifyCostUs) <= 500)
    val driftOk = (logitDriftMilli <= twoEpsHwMilli)
    val validProof = and {
    withinClamp,
    epochFresh,
    proofAndCapOk,
    driftOk,
    (marginMilli >= 0)
  }
    val nextVerify = (if (withinClamp) (meshFrameVerifyUs + verifyCostUs) else 500)
    val nextHeadroom = (8333 - (1200 + nextVerify))
    val nextMode = (if (not(validProof)) capsuleMountMode else (if ((marginMilli > twoEpsHwMilli)) 2 else 1))
    all {
      meshFrameVerifyUs' = nextVerify,
      vsyncUiHeadroomUs' = nextHeadroom,
      meshCrdtPopcount' = (if (validProof) (meshCrdtPopcount + 1) else meshCrdtPopcount),
      capsuleMountMode' = nextMode,
      l0Graduated' = (l0Graduated or (validProof and (marginMilli > twoEpsHwMilli))),
      byzantinePoisonOrVoteLeakViolations' = (if ((validProof and or {
    not(proofAndCapOk),
    not(epochFresh),
    not(driftOk)
  })) (byzantinePoisonOrVoteLeakViolations + 1) else byzantinePoisonOrVoteLeakViolations),
      crossSiliconFalseSlashOrDdosViolations' = (if (or {
    (nextVerify > 500),
    (nextHeadroom < 4333),
    and {
    withinClamp,
    epochFresh,
    proofAndCapOk,
    driftOk,
    (marginMilli >= 0),
    not(validProof)
  }
  }) (crossSiliconFalseSlashOrDdosViolations + 1) else crossSiliconFalseSlashOrDdosViolations),
      lineageEpoch' = lineageEpoch, rewindsUsed' = rewindsUsed, sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, remainingCandidateHyps' = remainingCandidateHyps, preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots, shortCircuitCertified' = shortCircuitCertified, charOffsetSkewViolations' = charOffsetSkewViolations, oneHopLineageLeakViolations' = oneHopLineageLeakViolations, staleEpochResurrectionViolations' = staleEpochResurrectionViolations, overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations, foldCstDivergenceViolations' = foldCstDivergenceViolations, conv1dSeamLeakViolations' = conv1dSeamLeakViolations, singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations, activeAscendIsland' = activeAscendIsland, abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves, ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations, crossModelCapsuleViolations' = crossModelCapsuleViolations, abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations, speculativeBatchViolations' = speculativeBatchViolations, tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius, meshRevocationEpoch' = meshRevocationEpoch, vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations, fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations, e2eOracleCommittedPos' = e2eOracleCommittedPos, e2eSpinTokensExcised' = e2eSpinTokensExcised,
      cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots, cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft, cxlRdmaRingClosed' = cxlRdmaRingClosed, e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations, e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations, cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    },
  }

  action stepCrdtGossipJoinAndEpochConeRevoke(srcEpoch: int, srcPopcount: int, bumpRevokeEpoch: bool): bool = all {
    (srcEpoch >= 1),
    (srcPopcount >= 0),
    val nextRevEp = (if (bumpRevokeEpoch) (meshRevocationEpoch + 1) else meshRevocationEpoch)
    val canJoin = (srcEpoch >= nextRevEp)
    val joinedPop = (if ((canJoin and (srcPopcount > meshCrdtPopcount))) srcPopcount else meshCrdtPopcount)
    all {
      meshRevocationEpoch' = nextRevEp,
      meshFrameVerifyUs' = 0,
      meshCrdtPopcount' = joinedPop,
      byzantinePoisonOrVoteLeakViolations' = (if ((canJoin and (srcEpoch < nextRevEp))) (byzantinePoisonOrVoteLeakViolations + 1) else byzantinePoisonOrVoteLeakViolations),
      lineageEpoch' = lineageEpoch, rewindsUsed' = rewindsUsed, sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, remainingCandidateHyps' = remainingCandidateHyps, preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots, shortCircuitCertified' = shortCircuitCertified, l0Graduated' = l0Graduated, charOffsetSkewViolations' = charOffsetSkewViolations, oneHopLineageLeakViolations' = oneHopLineageLeakViolations, staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations, floorOrIrreversibleViolations' = floorOrIrreversibleViolations, foldCstDivergenceViolations' = foldCstDivergenceViolations, conv1dSeamLeakViolations' = conv1dSeamLeakViolations, singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations, activeAscendIsland' = activeAscendIsland,
      capsuleMountMode' = capsuleMountMode, abPackstoreHydratedGen' = abPackstoreHydratedGen, speculativeVerifyWaves' = speculativeVerifyWaves, ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations, crossModelCapsuleViolations' = crossModelCapsuleViolations, abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      speculativeBatchViolations' = speculativeBatchViolations, vsyncUiHeadroomUs' = vsyncUiHeadroomUs, tier1SlcUsedKiB' = tier1SlcUsedKiB, fwhtTrustRadius' = fwhtTrustRadius, vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations, fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations, e2eOracleCommittedPos' = e2eOracleCommittedPos, e2eSpinTokensExcised' = e2eSpinTokensExcised, cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots, cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft, cxlRdmaRingClosed' = cxlRdmaRingClosed,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations, e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations, cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations, cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    },
  }

  action stepUnifiedFourTierOrchestratorTurn(committedTokens: int, lookaheadDelta: int, spinTailTokens: int, specComplete: bool, coneClean: bool, pktEpoch: int): bool = all {
    (committedTokens >= 1),
    (lookaheadDelta >= 0),
    (spinTailTokens >= 0),
    val oraclePosAfterLookahead = committedTokens
    val allowTierL0 = and {
    specComplete,
    coneClean,
    (pktEpoch == meshRevocationEpoch)
  }
    val excised = spinTailTokens
    all {
      e2eOracleCommittedPos' = oraclePosAfterLookahead,
      e2eSpinTokensExcised' = (e2eSpinTokensExcised + excised),
      l0Graduated' = (l0Graduated or allowTierL0),
      shortCircuitCertified' = true,
      e2eOrchestratorOrLookaheadViolations' = (if (((oraclePosAfterLookahead != committedTokens) or (excised < spinTailTokens))) (e2eOrchestratorOrLookaheadViolations + 1) else e2eOrchestratorOrLookaheadViolations),
      e2eLifecycleFenceOrAutonomyViolations' = (if ((allowTierL0 and or {
    not(specComplete),
    not(coneClean),
    (pktEpoch != meshRevocationEpoch)
  })) (e2eLifecycleFenceOrAutonomyViolations + 1) else e2eLifecycleFenceOrAutonomyViolations),
      lineageEpoch' = lineageEpoch, rewindsUsed' = rewindsUsed, sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, remainingCandidateHyps' = remainingCandidateHyps, preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots, charOffsetSkewViolations' = charOffsetSkewViolations, oneHopLineageLeakViolations' = oneHopLineageLeakViolations, staleEpochResurrectionViolations' = staleEpochResurrectionViolations, overlappingWaveViolations' = overlappingWaveViolations, floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations, conv1dSeamLeakViolations' = conv1dSeamLeakViolations, singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations, activeAscendIsland' = activeAscendIsland, capsuleMountMode' = capsuleMountMode, abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves, ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations, crossModelCapsuleViolations' = crossModelCapsuleViolations, abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations, speculativeBatchViolations' = speculativeBatchViolations, vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB, fwhtTrustRadius' = fwhtTrustRadius, meshRevocationEpoch' = meshRevocationEpoch, meshFrameVerifyUs' = meshFrameVerifyUs, meshCrdtPopcount' = meshCrdtPopcount, vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations, byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations, crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations, cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots, cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft, cxlRdmaRingClosed' = cxlRdmaRingClosed,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations, cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    },
  }

  action stepCxlRdmaZeroCopyRingPublishConsumeOrClose(phaseAndCrcMacOk: bool, replaySeen: bool, burnWithinLimit: bool, doQuiescentClose: bool): bool = {
    val canTx = (not(cxlRdmaRingClosed) and (cxlRdmaRqCreditsLeft >= 1))
    val nextInFlightPreClose = (if (canTx) (cxlRdmaInFlightSlots + 1) else cxlRdmaInFlightSlots)
    val nextCreditsPreClose = (if (canTx) (cxlRdmaRqCreditsLeft - 1) else cxlRdmaRqCreditsLeft)
    val rxAdmitted = and {
    canTx,
    phaseAndCrcMacOk,
    not(replaySeen),
    burnWithinLimit
  }
    val afterRxInFlight = (if (canTx) (nextInFlightPreClose - 1) else nextInFlightPreClose)
    val afterRxCredits = (if (canTx) (nextCreditsPreClose + 1) else nextCreditsPreClose)
    val finalClosed = (cxlRdmaRingClosed or doQuiescentClose)
    val finalInFlight = (if (finalClosed) 0 else afterRxInFlight)
    val finalCredits = (if (finalClosed) 64 else afterRxCredits)
    all {
      cxlRdmaInFlightSlots' = finalInFlight,
      cxlRdmaRqCreditsLeft' = finalCredits,
      cxlRdmaRingClosed' = finalClosed,
      l0Graduated' = (l0Graduated or rxAdmitted),
      cxlRdmaTornPhaseOrRnrOverrunViolations' = (if (or {
    (finalCredits < 0),
    (finalInFlight < 0),
    ((finalInFlight + finalCredits) != 64),
    (rxAdmitted and not(phaseAndCrcMacOk))
  }) (cxlRdmaTornPhaseOrRnrOverrunViolations + 1) else cxlRdmaTornPhaseOrRnrOverrunViolations),
      cxlRdmaReplayBurnOrPostCloseUafViolations' = (if (((rxAdmitted and or {
    replaySeen,
    not(burnWithinLimit),
    cxlRdmaRingClosed
  }) or (finalClosed and (finalInFlight != 0)))) (cxlRdmaReplayBurnOrPostCloseUafViolations + 1) else cxlRdmaReplayBurnOrPostCloseUafViolations),
      lineageEpoch' = lineageEpoch, rewindsUsed' = rewindsUsed, sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, remainingCandidateHyps' = remainingCandidateHyps, preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots, shortCircuitCertified' = shortCircuitCertified, charOffsetSkewViolations' = charOffsetSkewViolations, oneHopLineageLeakViolations' = oneHopLineageLeakViolations, staleEpochResurrectionViolations' = staleEpochResurrectionViolations, overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations, foldCstDivergenceViolations' = foldCstDivergenceViolations, conv1dSeamLeakViolations' = conv1dSeamLeakViolations, singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations, activeAscendIsland' = activeAscendIsland, capsuleMountMode' = capsuleMountMode,
      abPackstoreHydratedGen' = abPackstoreHydratedGen, speculativeVerifyWaves' = speculativeVerifyWaves, ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations, crossModelCapsuleViolations' = crossModelCapsuleViolations, abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations, speculativeBatchViolations' = speculativeBatchViolations,
      vsyncUiHeadroomUs' = vsyncUiHeadroomUs, tier1SlcUsedKiB' = tier1SlcUsedKiB, fwhtTrustRadius' = fwhtTrustRadius, meshRevocationEpoch' = meshRevocationEpoch, meshFrameVerifyUs' = meshFrameVerifyUs, meshCrdtPopcount' = meshCrdtPopcount,
      vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations, fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations, byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations, crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations, e2eOracleCommittedPos' = e2eOracleCommittedPos, e2eSpinTokensExcised' = e2eSpinTokensExcised,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations, e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
    }
  }

  action baseStep = any {
    {
      nondet prefixChars = oneOf(Set(24, 48, 96))
      nondet utf8ExtraBytes = oneOf(Set(0, 9, 27))
      nondet totalRiskMilli = oneOf(Set(42, 95, 180))
      nondet hasConflict = oneOf(Set(false, true))
      nondet tripleBarrierOk = oneOf(Set(false, true))
      nondet cleanHits = oneOf(Set(1, 3))
      stepProjectFoldGraphToAscent(prefixChars, utf8ExtraBytes, true, lineageEpoch, totalRiskMilli, hasConflict, tripleBarrierOk, cleanHits)
    },
    {
      nondet dirtyTokens = oneOf(Set(180, 220))
      stepScheduleMconeWaveAndTernaryWyFold(false, false, false, true, dirtyTokens, 12)
    },
    {
      nondet prefixCharLen = oneOf(Set(40, 88))
      nondet utf8ExtraBytes = oneOf(Set(6, 24))
      nondet sfxIsTwoHopDescendant = oneOf(Set(false, true))
      nondet sfxConeOverlapsCulprit = oneOf(Set(false, true))
      stepExecuteCulpritConeCegarRepair(prefixCharLen, utf8ExtraBytes, false, sfxIsTwoHopDescendant, sfxConeOverlapsCulprit)
    },
    {
      nondet mEffRows = oneOf(Set(16, 32, 48, 64))
      nondet eCubeUj = oneOf(Set(326, 334))
      nondet eVecUj = oneOf(Set(267, 391))
      stepScheduleSuper32AndAscendUbCube(mEffRows, 152, eCubeUj, eVecUj, 11, 41, 0)
    },
    {
      nondet marginMilli = oneOf(Set(18, 52))
      stepMountCrossModelLemmaCapsule(220, 192, true, lineageEpoch, 42, marginMilli, 24)
    },
    {
      nondet newestCrcOk = oneOf(Set(false, true))
      stepHydrateAbPackstoreAndWarmL0(2, newestCrcOk, true, true, true)
    },
    {
      nondet nTie = oneOf(Set(0, 1, 3))
      stepCoalesceSpeculativeVerifyBatch(3, nTie, 1, false)
    },
    {
      nondet fgSliceUs = oneOf(Set(0, 1200))
      nondet fgWaiting = oneOf(Set(0, 2))
      nondet exploreDepth = oneOf(Set(12, 36))
      stepVsyncFrameQuantumAndTwoTierCowSlice(fgSliceUs, fgWaiting, 0, exploreDepth, 2, 256)
    },
    {
      nondet specComplete = oneOf(Set(false, true))
      nondet counterexampleDelta = oneOf(Set(0, 9))
      stepProbeFwhtSharedCapsulePoolAndShrink(4, specComplete, counterexampleDelta)
    },
    {
      nondet peerVotes = oneOf(Set(0, 9999))
      nondet logitDriftMilli = oneOf(Set(14, 95))
      nondet proofAndCapOk = oneOf(Set(false, true))
      stepAdmitSuperByzantineCrossSiliconCapsule(peerVotes, 25, logitDriftMilli, 24, 52, proofAndCapOk, meshRevocationEpoch)
    },
    {
      nondet bumpRevokeEpoch = oneOf(Set(false, true))
      stepCrdtGossipJoinAndEpochConeRevoke(meshRevocationEpoch, 2, bumpRevokeEpoch)
    },
    {
      nondet specComplete = oneOf(Set(false, true))
      nondet coneClean = oneOf(Set(false, true))
      stepUnifiedFourTierOrchestratorTurn(132, 4, 420, specComplete, coneClean, meshRevocationEpoch)
    },
    {
      nondet phaseAndCrcMacOk = oneOf(Set(false, true))
      nondet replaySeen = oneOf(Set(false, true))
      nondet burnWithinLimit = oneOf(Set(false, true))
      nondet doQuiescentClose = oneOf(Set(false, true))
      stepCxlRdmaZeroCopyRingPublishConsumeOrClose(phaseAndCrcMacOk, replaySeen, burnWithinLimit, doQuiescentClose)
    },
  }

  val invUtf8ByteExactSpanConservation = (charOffsetSkewViolations == 0)
  val invTransitiveDagLineageSuffixIsolation = (oneHopLineageLeakViolations == 0)
  val invEpochFencedStaleCulpritNonResurrection = ((staleEpochResurrectionViolations == 0) and (lineageEpoch >= 1))
  val invUnifiedIrreversibleFloorAndDisjointWaveSafe = and {
    (overlappingWaveViolations == 0),
    (floorOrIrreversibleViolations == 0),
    (rewindsUsed <= MAX_REWINDS),
    (remainingCandidateHyps >= 0)
  }
  val invFoldGraphZeroCstMatchesCstSpans = (foldCstDivergenceViolations == 0)
  val invTernaryWyFoldZeroConvLeakAndDoubleBarrierGate = and {
    (conv1dSeamLeakViolations == 0),
    (singleBarrierDogmaticCloseViolations == 0),
    (reclaimedKvSlots >= 0)
  }
  val invSuper32ZeroFnAndAscendPingPongJvcaPareto = ((ascendJvcaOrSuper32Violations == 0) and ((activeAscendIsland == 0) or (activeAscendIsland == 1)))
  val invCrossModel2KbCapsuleAndTierCMarginFirewall = ((crossModelCapsuleViolations == 0) and ((capsuleMountMode >= 0) and (capsuleMountMode <= 2)))
  val invAbPackstoreCrashAtomicFallbackAndFirewall = ((abPackstoreIntegrityViolations == 0) and (abPackstoreHydratedGen >= 0))
  val invCoalescedEpistemicSpeculativeBatchZeroTaint = and {
    (speculativeBatchViolations == 0),
    (speculativeVerifyWaves >= 0),
    (speculativeVerifyWaves <= 1)
  }
  val invVsync120HzFrameBankAndTwoTierCowCap = and {
    (vsyncOrCowSlabViolations == 0),
    (vsyncUiHeadroomUs >= 4333),
    (tier1SlcUsedKiB <= 24576)
  }
  val invFwhtSharedPoolMonotoneShrinkAndAutonomy = and {
    (fwhtPoolOrAutonomyViolations == 0),
    (fwhtTrustRadius >= 0),
    (fwhtTrustRadius <= 16)
  }
  val invSuperByzantineZeroVotePoisonAndAntiDos500Us = and {
    (byzantinePoisonOrVoteLeakViolations == 0),
    (meshFrameVerifyUs >= 0),
    (meshFrameVerifyUs <= 500)
  }
  val invCrossSiliconZeroFalseSlashAndEpochFencedCrdt = and {
    (crossSiliconFalseSlashOrDdosViolations == 0),
    (meshRevocationEpoch >= 1),
    (meshCrdtPopcount >= 0)
  }
  val invUnifiedFourTierPureLookaheadAndSpinExcision = and {
    (e2eOrchestratorOrLookaheadViolations == 0),
    (e2eOracleCommittedPos >= 0),
    (e2eSpinTokensExcised >= 0)
  }
  val invE2eAutonomyFirewallAndCoupledEpochConeFence = (e2eLifecycleFenceOrAutonomyViolations == 0)
  val invCxlRdmaZeroCopy376BPhaseFenceAndZeroRnrOverrun = and {
    (cxlRdmaTornPhaseOrRnrOverrunViolations == 0),
    (cxlRdmaRqCreditsLeft >= 0),
    (cxlRdmaInFlightSlots >= 0),
    ((cxlRdmaInFlightSlots + cxlRdmaRqCreditsLeft) == 64)
  }
  val invCxlRdmaReplayBurnFirewallAndQuiescentZeroUaf = ((cxlRdmaReplayBurnOrPostCloseUafViolations == 0) and (not(cxlRdmaRingClosed) or (cxlRdmaInFlightSlots == 0)))

  val invAll = all {
    invUtf8ByteExactSpanConservation,
    invTransitiveDagLineageSuffixIsolation,
    invEpochFencedStaleCulpritNonResurrection,
    invUnifiedIrreversibleFloorAndDisjointWaveSafe,
    invFoldGraphZeroCstMatchesCstSpans,
    invTernaryWyFoldZeroConvLeakAndDoubleBarrierGate,
    invSuper32ZeroFnAndAscendPingPongJvcaPareto,
    invCrossModel2KbCapsuleAndTierCMarginFirewall,
    invAbPackstoreCrashAtomicFallbackAndFirewall,
    invCoalescedEpistemicSpeculativeBatchZeroTaint,
    invVsync120HzFrameBankAndTwoTierCowCap,
    invFwhtSharedPoolMonotoneShrinkAndAutonomy,
    invSuperByzantineZeroVotePoisonAndAntiDos500Us,
    invCrossSiliconZeroFalseSlashAndEpochFencedCrdt,
    invUnifiedFourTierPureLookaheadAndSpinExcision,
    invE2eAutonomyFirewallAndCoupledEpochConeFence,
    invCxlRdmaZeroCopy376BPhaseFenceAndZeroRnrOverrun,
    invCxlRdmaReplayBurnFirewallAndQuiescentZeroUaf,
  }
}

module thought_graph_ast_ascent_cegar {
  import thought_graph_ast_ascent_cegar_base.*
  export thought_graph_ast_ascent_cegar_base.*

  action step = baseStep
}

module neg1_fold_cst_keyword_drift {
  import thought_graph_ast_constants.* from "./thought_graph_ast_constants"
  import thought_graph_ast_ascent_cegar_base.*

  action step = any {
    {
      nondet prefixChars = oneOf(Set(24, 48, 96))
      nondet utf8ExtraBytes = oneOf(Set(0, 9, 27))
      nondet totalRiskMilli = oneOf(Set(42, 95, 180))
      nondet hasConflict = oneOf(Set(false, true))
      nondet tripleBarrierOk = oneOf(Set(false, true))
      nondet cleanHits = oneOf(Set(1, 3))
      stepProjectFoldGraphToAscent(prefixChars, utf8ExtraBytes, false, lineageEpoch, totalRiskMilli, hasConflict, tripleBarrierOk, cleanHits)
    },
    {
      nondet dirtyTokens = oneOf(Set(180, 220))
      stepScheduleMconeWaveAndTernaryWyFold(false, false, false, true, dirtyTokens, 12)
    },
    {
      nondet prefixCharLen = oneOf(Set(40, 88))
      nondet utf8ExtraBytes = oneOf(Set(6, 24))
      nondet sfxIsTwoHopDescendant = oneOf(Set(false, true))
      nondet sfxConeOverlapsCulprit = oneOf(Set(false, true))
      stepExecuteCulpritConeCegarRepair(prefixCharLen, utf8ExtraBytes, false, sfxIsTwoHopDescendant, sfxConeOverlapsCulprit)
    },
    {
      nondet mEffRows = oneOf(Set(16, 32, 48, 64))
      nondet eCubeUj = oneOf(Set(326, 334))
      nondet eVecUj = oneOf(Set(267, 391))
      stepScheduleSuper32AndAscendUbCube(mEffRows, 152, eCubeUj, eVecUj, 11, 41, 0)
    },
    {
      nondet marginMilli = oneOf(Set(18, 52))
      stepMountCrossModelLemmaCapsule(220, 192, true, lineageEpoch, 42, marginMilli, 24)
    },
    {
      nondet newestCrcOk = oneOf(Set(false, true))
      stepHydrateAbPackstoreAndWarmL0(2, newestCrcOk, true, true, true)
    },
    {
      nondet nTie = oneOf(Set(0, 1, 3))
      stepCoalesceSpeculativeVerifyBatch(3, nTie, 1, false)
    },
    {
      nondet fgSliceUs = oneOf(Set(0, 1200))
      nondet fgWaiting = oneOf(Set(0, 2))
      nondet exploreDepth = oneOf(Set(12, 36))
      stepVsyncFrameQuantumAndTwoTierCowSlice(fgSliceUs, fgWaiting, 0, exploreDepth, 2, 256)
    },
    {
      nondet specComplete = oneOf(Set(false, true))
      nondet counterexampleDelta = oneOf(Set(0, 9))
      stepProbeFwhtSharedCapsulePoolAndShrink(4, specComplete, counterexampleDelta)
    },
    {
      nondet peerVotes = oneOf(Set(0, 9999))
      nondet logitDriftMilli = oneOf(Set(14, 95))
      nondet proofAndCapOk = oneOf(Set(false, true))
      stepAdmitSuperByzantineCrossSiliconCapsule(peerVotes, 25, logitDriftMilli, 24, 52, proofAndCapOk, meshRevocationEpoch)
    },
    {
      nondet bumpRevokeEpoch = oneOf(Set(false, true))
      stepCrdtGossipJoinAndEpochConeRevoke(meshRevocationEpoch, 2, bumpRevokeEpoch)
    },
    {
      nondet specComplete = oneOf(Set(false, true))
      nondet coneClean = oneOf(Set(false, true))
      stepUnifiedFourTierOrchestratorTurn(132, 4, 420, specComplete, coneClean, meshRevocationEpoch)
    },
    {
      nondet phaseAndCrcMacOk = oneOf(Set(false, true))
      nondet replaySeen = oneOf(Set(false, true))
      nondet burnWithinLimit = oneOf(Set(false, true))
      nondet doQuiescentClose = oneOf(Set(false, true))
      stepCxlRdmaZeroCopyRingPublishConsumeOrClose(phaseAndCrcMacOk, replaySeen, burnWithinLimit, doQuiescentClose)
    },
  }
}
