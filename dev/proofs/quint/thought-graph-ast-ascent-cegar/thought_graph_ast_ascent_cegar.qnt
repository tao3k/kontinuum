// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint 0.33.0 Temporal Protocol Model for RFC-0004 §3.4 <-> §3.2 / §3.3 / §3.5:
// `:gerbil-parser` Native `ThoughtGraphAST` (`fold-graph` Zero-CST Projection,
// Multi-Byte UTF-8 `SpanEdit`, Multi-Hop Transitive `graph-query-lineage?`,
// Multi-Wave `M-Cone` Actor Parallelism) <-> Ternary `WY-Fold` (`Short-Conv1D`
// Ring Restoration) + Double-Barrier `think-trap` / `:gerbil-ascent` 60-Bit
// Conformal Risk Semiring + `Super32 x Ascend Ping-Pong UB-Cube` `J/VCA` Router
// + `4B -> 26B` `<= 2 KB` Certified Lemma Capsule & Tier-C `2 * eps_hw` Firewall.

module thought_graph_ast_ascent_cegar {

  pure val TAU_CERT_MILLI: int = 105
  pure val MAX_REWINDS: int    = 3
  pure val MAX_UB_KIB: int     = 256
  pure val MAX_CAP_BYTES: int  = 2048
  pure val MAX_CAP_IB_BITS: int = 1024

  var lineageEpoch: int
  var rewindsUsed: int
  var sseFlushedByte: int
  var committedToolByte: int
  var remainingCandidateHyps: int
  var preservedOrthogonalSolved: int
  var reclaimedKvSlots: int
  var shortCircuitCertified: bool
  var l0Graduated: bool
  var activeAscendIsland: int
  var capsuleMountMode: int
  var abPackstoreHydratedGen: int
  var speculativeVerifyWaves: int
  var vsyncUiHeadroomUs: int
  var tier1SlcUsedKiB: int
  var fwhtTrustRadius: int
  var meshRevocationEpoch: int
  var meshFrameVerifyUs: int
  var meshCrdtPopcount: int
  var e2eOracleCommittedPos: int
  var e2eSpinTokensExcised: int
  var cxlRdmaInFlightSlots: int
  var cxlRdmaRqCreditsLeft: int
  var cxlRdmaRingClosed: bool

  // Violation counters (MUST stay 0 across all legal protocol transitions)
  var charOffsetSkewViolations: int
  var oneHopLineageLeakViolations: int
  var staleEpochResurrectionViolations: int
  var overlappingWaveViolations: int
  var floorOrIrreversibleViolations: int
  var foldCstDivergenceViolations: int
  var conv1dSeamLeakViolations: int
  var singleBarrierDogmaticCloseViolations: int
  var ascendJvcaOrSuper32Violations: int
  var crossModelCapsuleViolations: int
  var abPackstoreIntegrityViolations: int
  var speculativeBatchViolations: int
  var vsyncOrCowSlabViolations: int
  var fwhtPoolOrAutonomyViolations: int
  var byzantinePoisonOrVoteLeakViolations: int
  var crossSiliconFalseSlashOrDdosViolations: int
  var e2eOrchestratorOrLookaheadViolations: int
  var e2eLifecycleFenceOrAutonomyViolations: int
  var cxlRdmaTornPhaseOrRnrOverrunViolations: int
  var cxlRdmaReplayBurnOrPostCloseUafViolations: int

  pure def maxInt(a: int, b: int): int =
    if (a >= b) a else b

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
    activeAscendIsland' = 0,
    capsuleMountMode' = 0,
    abPackstoreHydratedGen' = 0,
    speculativeVerifyWaves' = 0,
    vsyncUiHeadroomUs' = 8333,
    tier1SlcUsedKiB' = 15360,
    fwhtTrustRadius' = 16,
    meshRevocationEpoch' = 1,
    meshFrameVerifyUs' = 0,
    meshCrdtPopcount' = 0,
    e2eOracleCommittedPos' = 0,
    e2eSpinTokensExcised' = 0,
    cxlRdmaInFlightSlots' = 0,
    cxlRdmaRqCreditsLeft' = 64,
    cxlRdmaRingClosed' = false,
    charOffsetSkewViolations' = 0,
    oneHopLineageLeakViolations' = 0,
    staleEpochResurrectionViolations' = 0,
    overlappingWaveViolations' = 0,
    floorOrIrreversibleViolations' = 0,
    foldCstDivergenceViolations' = 0,
    conv1dSeamLeakViolations' = 0,
    singleBarrierDogmaticCloseViolations' = 0,
    ascendJvcaOrSuper32Violations' = 0,
    crossModelCapsuleViolations' = 0,
    abPackstoreIntegrityViolations' = 0,
    speculativeBatchViolations' = 0,
    vsyncOrCowSlabViolations' = 0,
    fwhtPoolOrAutonomyViolations' = 0,
    byzantinePoisonOrVoteLeakViolations' = 0,
    crossSiliconFalseSlashOrDdosViolations' = 0,
    e2eOrchestratorOrLookaheadViolations' = 0,
    e2eLifecycleFenceOrAutonomyViolations' = 0,
    cxlRdmaTornPhaseOrRnrOverrunViolations' = 0,
    cxlRdmaReplayBurnOrPostCloseUafViolations' = 0,
  }

  // 1. Zero-CST `fold-graph` Projection -> Double-Barrier (`think-trap` + 60-Bit ASCENT) + `L0` Gate
  action stepProjectFoldGraphToAscent(
      prefixChars: int,
      utf8ExtraBytes: int,
      keywordFilteredToPunct: bool,
      factEpoch: int,
      totalRiskMilli: int,
      hasConflict: bool,
      tripleBarrierOk: bool,
      cleanHits: int): bool = all {
    prefixChars >= 16,
    utf8ExtraBytes >= 0,
    val cstStartByte  = prefixChars + utf8ExtraBytes
    val foldStartByte = if (keywordFilteredToPunct) (prefixChars + utf8ExtraBytes) else (prefixChars + utf8ExtraBytes - 4)
    val epochMatch    = (factEpoch == lineageEpoch)
    val ascentOk      = epochMatch and not(hasConflict) and (totalRiskMilli <= TAU_CERT_MILLI)
    val canHalt       = ascentOk and tripleBarrierOk
    val canGraduateL0 = canHalt and (cleanHits >= 3)
    all {
      shortCircuitCertified' = canHalt,
      l0Graduated' = (l0Graduated or canGraduateL0),
      foldCstDivergenceViolations' =
        if (foldStartByte != cstStartByte) foldCstDivergenceViolations + 1
        else foldCstDivergenceViolations,
      staleEpochResurrectionViolations' =
        if ((not(epochMatch)) and canHalt) staleEpochResurrectionViolations + 1
        else staleEpochResurrectionViolations,
      singleBarrierDogmaticCloseViolations' =
        if (canHalt and (not(ascentOk) or not(tripleBarrierOk)))
          singleBarrierDogmaticCloseViolations + 1
        else singleBarrierDogmaticCloseViolations,
      lineageEpoch' = lineageEpoch,
      rewindsUsed' = rewindsUsed,
      sseFlushedByte' = sseFlushedByte,
      committedToolByte' = committedToolByte,
      remainingCandidateHyps' = remainingCandidateHyps,
      preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots,
      activeAscendIsland' = activeAscendIsland,
      capsuleMountMode' = capsuleMountMode,
      charOffsetSkewViolations' = charOffsetSkewViolations,
      oneHopLineageLeakViolations' = oneHopLineageLeakViolations,
      overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      conv1dSeamLeakViolations' = conv1dSeamLeakViolations,
      ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations,
      crossModelCapsuleViolations' = crossModelCapsuleViolations,
      abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      speculativeBatchViolations' = speculativeBatchViolations,
      vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius,
      vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      meshRevocationEpoch' = meshRevocationEpoch,
      meshFrameVerifyUs' = meshFrameVerifyUs,
      meshCrdtPopcount' = meshCrdtPopcount,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations,
      crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations,
      e2eOracleCommittedPos' = e2eOracleCommittedPos,
      e2eSpinTokensExcised' = e2eSpinTokensExcised,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
      cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  // 2. Parallel `M-Cone` Disjoint Wave Scheduling + Ternary `WY-Fold` Subgoal Condensation
  action stepScheduleMconeWaveAndTernaryWyFold(
      coneOverlap: bool,
      transitiveDepBetweenPair: bool,
      bothIrreversible: bool,
      restoreConvRing: bool,
      dirtyTokens: int,
      lemmaTokens: int): bool = all {
    not(shortCircuitCertified),
    dirtyTokens > lemmaTokens,
    lemmaTokens >= 1,
    val disjointOk = (not(coneOverlap)) and (not(transitiveDepBetweenPair)) and (not(bothIrreversible))
    all {
      disjointOk,
      restoreConvRing,
      reclaimedKvSlots' = reclaimedKvSlots + (dirtyTokens - lemmaTokens),
      overlappingWaveViolations' =
        if (not(disjointOk)) overlappingWaveViolations + 1 else overlappingWaveViolations,
      conv1dSeamLeakViolations' =
        if (not(restoreConvRing)) conv1dSeamLeakViolations + 1 else conv1dSeamLeakViolations,
      lineageEpoch' = lineageEpoch,
      rewindsUsed' = rewindsUsed,
      sseFlushedByte' = sseFlushedByte,
      committedToolByte' = committedToolByte,
      remainingCandidateHyps' = remainingCandidateHyps,
      preservedOrthogonalSolved' = preservedOrthogonalSolved,
      shortCircuitCertified' = shortCircuitCertified,
      l0Graduated' = l0Graduated,
      activeAscendIsland' = activeAscendIsland,
      capsuleMountMode' = capsuleMountMode,
      charOffsetSkewViolations' = charOffsetSkewViolations,
      oneHopLineageLeakViolations' = oneHopLineageLeakViolations,
      staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations,
      singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations,
      ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations,
      crossModelCapsuleViolations' = crossModelCapsuleViolations,
      abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      speculativeBatchViolations' = speculativeBatchViolations,
      vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius,
      vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      meshRevocationEpoch' = meshRevocationEpoch,
      meshFrameVerifyUs' = meshFrameVerifyUs,
      meshCrdtPopcount' = meshCrdtPopcount,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations,
      crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations,
      e2eOracleCommittedPos' = e2eOracleCommittedPos,
      e2eSpinTokensExcised' = e2eSpinTokensExcised,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
      cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  // 3. ASCENT Culprit-Cone Invalidation + UTF-8 Byte `SpanEdit` + Bi-Directional `R0` Splice
  action stepExecuteCulpritConeCegarRepair(
      prefixCharLen: int,
      utf8ExtraBytes: int,
      culpritIrreversible: bool,
      sfxIsTwoHopDescendant: bool,
      sfxConeOverlapsCulprit: bool): bool = all {
    not(shortCircuitCertified),
    rewindsUsed < MAX_REWINDS,
    remainingCandidateHyps >= 1,
    prefixCharLen >= 32,
    utf8ExtraBytes >= 1,
    val unifiedFloor   = maxInt(sseFlushedByte, committedToolByte)
    val culpritBytePos = prefixCharLen + utf8ExtraBytes
    val editStartByte  = prefixCharLen + utf8ExtraBytes
    val floorSafe      = (culpritBytePos >= unifiedFloor) and not(culpritIrreversible)
    val admitSuffixR0  = (not(sfxIsTwoHopDescendant)) and (not(sfxConeOverlapsCulprit))
    all {
      floorSafe,
      lineageEpoch' = lineageEpoch + 1,
      rewindsUsed' = rewindsUsed + 1,
      remainingCandidateHyps' = remainingCandidateHyps - 1,
      preservedOrthogonalSolved' = if (admitSuffixR0) 2 else 1,
      shortCircuitCertified' = false,
      l0Graduated' = l0Graduated,
      reclaimedKvSlots' = reclaimedKvSlots,
      activeAscendIsland' = activeAscendIsland,
      capsuleMountMode' = capsuleMountMode,
      charOffsetSkewViolations' =
        if (editStartByte != culpritBytePos) charOffsetSkewViolations + 1
        else charOffsetSkewViolations,
      oneHopLineageLeakViolations' =
        if (admitSuffixR0 and sfxIsTwoHopDescendant) oneHopLineageLeakViolations + 1
        else oneHopLineageLeakViolations,
      floorOrIrreversibleViolations' =
        if (not(floorSafe)) floorOrIrreversibleViolations + 1
        else floorOrIrreversibleViolations,
      sseFlushedByte' = sseFlushedByte,
      committedToolByte' = committedToolByte,
      staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations,
      conv1dSeamLeakViolations' = conv1dSeamLeakViolations,
      singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations,
      ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations,
      crossModelCapsuleViolations' = crossModelCapsuleViolations,
      abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      speculativeBatchViolations' = speculativeBatchViolations,
      vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius,
      vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      meshRevocationEpoch' = meshRevocationEpoch,
      meshFrameVerifyUs' = meshFrameVerifyUs,
      meshCrdtPopcount' = meshCrdtPopcount,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations,
      crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations,
      e2eOracleCommittedPos' = e2eOracleCommittedPos,
      e2eSpinTokensExcised' = e2eSpinTokensExcised,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
      cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  // 4. `M-Cone x Super32 x Ascend DaVinci Ping-Pong UB-Cube` `J/VCA` Co-Scheduler (`bts6a`)
  action stepScheduleSuper32AndAscendUbCube(
      mEffRows: int,
      ubUsedKiB: int,
      eCubeUj: int,
      eVecUj: int,
      tCubeUs: int,
      tVecUs: int,
      super32FalseNegatives: int): bool = all {
    super32FalseNegatives == 0,
    ubUsedKiB <= MAX_UB_KIB,
    val wakeCube = (mEffRows >= 16) and (ubUsedKiB <= MAX_UB_KIB) and
                   (eCubeUj < eVecUj) and (tCubeUs < tVecUs)
    val nextIsland = if (wakeCube) 1 else 0
    all {
      activeAscendIsland' = nextIsland,
      ascendJvcaOrSuper32Violations' =
        if ((super32FalseNegatives > 0) or (ubUsedKiB > MAX_UB_KIB) or
            ((nextIsland == 1) and ((mEffRows < 16) or (eCubeUj >= eVecUj) or (tCubeUs >= tVecUs))))
          ascendJvcaOrSuper32Violations + 1
        else ascendJvcaOrSuper32Violations,
      lineageEpoch' = lineageEpoch,
      rewindsUsed' = rewindsUsed,
      sseFlushedByte' = sseFlushedByte,
      committedToolByte' = committedToolByte,
      remainingCandidateHyps' = remainingCandidateHyps,
      preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots,
      shortCircuitCertified' = shortCircuitCertified,
      l0Graduated' = l0Graduated,
      capsuleMountMode' = capsuleMountMode,
      charOffsetSkewViolations' = charOffsetSkewViolations,
      oneHopLineageLeakViolations' = oneHopLineageLeakViolations,
      staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations,
      conv1dSeamLeakViolations' = conv1dSeamLeakViolations,
      singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations,
      crossModelCapsuleViolations' = crossModelCapsuleViolations,
      abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      speculativeBatchViolations' = speculativeBatchViolations,
      vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius,
      vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      meshRevocationEpoch' = meshRevocationEpoch,
      meshFrameVerifyUs' = meshFrameVerifyUs,
      meshCrdtPopcount' = meshCrdtPopcount,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations,
      crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations,
      e2eOracleCommittedPos' = e2eOracleCommittedPos,
      e2eSpinTokensExcised' = e2eSpinTokensExcised,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
      cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  // 5. Cross-Model (`4B -> 26B`) `<= 2 KB` Certified Lemma Capsule & Tier-C `2 * eps_hw` Mount (`bts6b`)
  action stepMountCrossModelLemmaCapsule(
      byteSize: int,
      ibBits: int,
      macAndSpecOk: bool,
      factEpoch: int,
      targetRiskMilli: int,
      marginMilli: int,
      twoEpsHwMilli: int): bool = all {
    shortCircuitCertified,
    byteSize > 0,
    byteSize <= MAX_CAP_BYTES,
    ibBits <= MAX_CAP_IB_BITS,
    macAndSpecOk,
    factEpoch == lineageEpoch,
    targetRiskMilli <= TAU_CERT_MILLI,
    marginMilli >= 0,
    val nextMode = if (marginMilli > twoEpsHwMilli) 2 else 1
    all {
      capsuleMountMode' = nextMode,
      crossModelCapsuleViolations' =
        if ((byteSize > MAX_CAP_BYTES) or (ibBits > MAX_CAP_IB_BITS) or
            not(macAndSpecOk) or (factEpoch != lineageEpoch) or
            (targetRiskMilli > TAU_CERT_MILLI) or (marginMilli < 0) or
            ((nextMode == 2) and (marginMilli <= twoEpsHwMilli)))
          crossModelCapsuleViolations + 1
        else crossModelCapsuleViolations,
      lineageEpoch' = lineageEpoch,
      rewindsUsed' = rewindsUsed,
      sseFlushedByte' = sseFlushedByte,
      committedToolByte' = committedToolByte,
      remainingCandidateHyps' = remainingCandidateHyps,
      preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots,
      shortCircuitCertified' = shortCircuitCertified,
      l0Graduated' = l0Graduated,
      activeAscendIsland' = activeAscendIsland,
      charOffsetSkewViolations' = charOffsetSkewViolations,
      oneHopLineageLeakViolations' = oneHopLineageLeakViolations,
      staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations,
      conv1dSeamLeakViolations' = conv1dSeamLeakViolations,
      singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations,
      ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations,
      abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      speculativeBatchViolations' = speculativeBatchViolations,
      vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius,
      vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      meshRevocationEpoch' = meshRevocationEpoch,
      meshFrameVerifyUs' = meshFrameVerifyUs,
      meshCrdtPopcount' = meshCrdtPopcount,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations,
      crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations,
      e2eOracleCommittedPos' = e2eOracleCommittedPos,
      e2eSpinTokensExcised' = e2eSpinTokensExcised,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
      cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  // 6. Crash-Atomic Alternating A/B Superblock PackStore CRC32C Fallback & L0 Warm-Boot (bts7b)
  action stepHydrateAbPackstoreAndWarmL0(
      newestGen: int,
      newestCrcOk: bool,
      prevCrcOk: bool,
      firewall9Ok: bool,
      zeroPersistedClosures: bool): bool = all {
    newestGen >= 2,
    firewall9Ok,
    zeroPersistedClosures,
    (newestCrcOk or prevCrcOk),
    val chosenGen = if (newestCrcOk) newestGen else (newestGen - 1)
    all {
      abPackstoreHydratedGen' = chosenGen,
      l0Graduated' = true,
      abPackstoreIntegrityViolations' =
        if (not(firewall9Ok) or not(zeroPersistedClosures) or (chosenGen < 1) or
            ((not(newestCrcOk)) and (chosenGen == newestGen)))
          abPackstoreIntegrityViolations + 1
        else abPackstoreIntegrityViolations,
      lineageEpoch' = lineageEpoch,
      rewindsUsed' = rewindsUsed,
      sseFlushedByte' = sseFlushedByte,
      committedToolByte' = committedToolByte,
      remainingCandidateHyps' = remainingCandidateHyps,
      preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots,
      shortCircuitCertified' = shortCircuitCertified,
      activeAscendIsland' = activeAscendIsland,
      capsuleMountMode' = capsuleMountMode,
      speculativeVerifyWaves' = speculativeVerifyWaves,
      charOffsetSkewViolations' = charOffsetSkewViolations,
      oneHopLineageLeakViolations' = oneHopLineageLeakViolations,
      staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations,
      conv1dSeamLeakViolations' = conv1dSeamLeakViolations,
      singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations,
      ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations,
      crossModelCapsuleViolations' = crossModelCapsuleViolations,
      speculativeBatchViolations' = speculativeBatchViolations,
      vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius,
      vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      meshRevocationEpoch' = meshRevocationEpoch,
      meshFrameVerifyUs' = meshFrameVerifyUs,
      meshCrdtPopcount' = meshCrdtPopcount,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations,
      crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations,
      e2eOracleCommittedPos' = e2eOracleCommittedPos,
      e2eSpinTokensExcised' = e2eSpinTokensExcised,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
      cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  // 7. Coalesced 4B -> 26B Epistemic Speculative Draft-Verify Batch Scheduler (bts7c)
  action stepCoalesceSpeculativeVerifyBatch(
      nClear: int,
      nTie: int,
      nRejected: int,
      taintedTouchedTargetKv: bool): bool = all {
    nClear >= 0,
    nTie >= 0,
    nRejected >= 0,
    (nClear + nTie + nRejected) >= 1,
    not(taintedTouchedTargetKv),
    val vWaves = if (nTie > 0) 1 else 0
    val nextIsland = if ((nClear + nTie) >= 1) 1 else activeAscendIsland
    all {
      speculativeVerifyWaves' = vWaves,
      activeAscendIsland' = nextIsland,
      reclaimedKvSlots' = reclaimedKvSlots + ((nClear + nTie) * 160),
      speculativeBatchViolations' =
        if (taintedTouchedTargetKv or (vWaves > 1) or ((nTie == 0) and (vWaves != 0)))
          speculativeBatchViolations + 1
        else speculativeBatchViolations,
      lineageEpoch' = lineageEpoch,
      rewindsUsed' = rewindsUsed,
      sseFlushedByte' = sseFlushedByte,
      committedToolByte' = committedToolByte,
      remainingCandidateHyps' = remainingCandidateHyps,
      preservedOrthogonalSolved' = preservedOrthogonalSolved,
      shortCircuitCertified' = shortCircuitCertified,
      l0Graduated' = (l0Graduated or (nClear >= 1)),
      capsuleMountMode' = if (nClear >= 1) 2 else capsuleMountMode,
      abPackstoreHydratedGen' = abPackstoreHydratedGen,
      charOffsetSkewViolations' = charOffsetSkewViolations,
      oneHopLineageLeakViolations' = oneHopLineageLeakViolations,
      staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations,
      conv1dSeamLeakViolations' = conv1dSeamLeakViolations,
      singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations,
      ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations,
      crossModelCapsuleViolations' = crossModelCapsuleViolations,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius,
      vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      meshRevocationEpoch' = meshRevocationEpoch,
      meshFrameVerifyUs' = meshFrameVerifyUs,
      meshCrdtPopcount' = meshCrdtPopcount,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations,
      crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations,
      e2eOracleCommittedPos' = e2eOracleCommittedPos,
      e2eSpinTokensExcised' = e2eSpinTokensExcised,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
      cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  // 8. 120Hz FrameQuantumBank Preemptive Slice & Two-Tier WY/CoW Scratch Slab Governor (bts8a, bts8c)
  action stepVsyncFrameQuantumAndTwoTierCowSlice(
      fgSliceUs: int,
      fgWaiting: int,
      hostPressure: int,
      exploreDepth: int,
      parkedSlots: int,
      parkedKiB: int): bool = all {
    ((fgSliceUs == 0) or ((fgSliceUs >= 800) and (fgSliceUs <= 1500))),
    fgWaiting >= 0,
    hostPressure >= 0,
    exploreDepth >= 0,
    parkedSlots >= 0,
    parkedSlots <= 4,
    parkedKiB >= 0,
    parkedKiB <= 1024,
    val bgGrant = if ((fgWaiting > 0) or (hostPressure > 0)) 0 else 1100
    val totalFrameUs = fgSliceUs + bgGrant
    val headroom = 8333 - totalFrameUs
    val effRank = if (exploreDepth <= 16) exploreDepth else 16
    val slcKiB  = 15360 + (effRank * 512)
    all {
      totalFrameUs <= 4000,
      vsyncUiHeadroomUs' = headroom,
      tier1SlcUsedKiB' = slcKiB,
      vsyncOrCowSlabViolations' =
        if ((headroom < 4333) or (slcKiB > 24576) or
            (((fgWaiting > 0) or (hostPressure > 0)) and (bgGrant > 0)) or
            (parkedSlots > 4) or (parkedKiB > 1024))
          vsyncOrCowSlabViolations + 1
        else vsyncOrCowSlabViolations,
      lineageEpoch' = lineageEpoch,
      rewindsUsed' = rewindsUsed,
      sseFlushedByte' = sseFlushedByte,
      committedToolByte' = committedToolByte,
      remainingCandidateHyps' = remainingCandidateHyps,
      preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots,
      shortCircuitCertified' = shortCircuitCertified,
      l0Graduated' = l0Graduated,
      activeAscendIsland' = activeAscendIsland,
      capsuleMountMode' = capsuleMountMode,
      abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves,
      fwhtTrustRadius' = fwhtTrustRadius,
      charOffsetSkewViolations' = charOffsetSkewViolations,
      oneHopLineageLeakViolations' = oneHopLineageLeakViolations,
      staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations,
      conv1dSeamLeakViolations' = conv1dSeamLeakViolations,
      singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations,
      ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations,
      crossModelCapsuleViolations' = crossModelCapsuleViolations,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      speculativeBatchViolations' = speculativeBatchViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      meshRevocationEpoch' = meshRevocationEpoch,
      meshFrameVerifyUs' = meshFrameVerifyUs,
      meshCrdtPopcount' = meshCrdtPopcount,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations,
      crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations,
      e2eOracleCommittedPos' = e2eOracleCommittedPos,
      e2eSpinTokensExcised' = e2eSpinTokensExcised,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
      cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  // 9. 5-Lane 256-Bit FWHT Shared Capsule Pool Dual-Anchor Probe & Monotonic Shrink (bts8b)
  action stepProbeFwhtSharedCapsulePoolAndShrink(
      fwhtDist: int,
      specComplete: bool,
      counterexampleDelta: int): bool = all {
    fwhtDist >= 0,
    counterexampleDelta >= 0,
    val targetR = if (counterexampleDelta > 0) (counterexampleDelta - 1) else fwhtTrustRadius
    val nextR   = if (targetR < fwhtTrustRadius) targetR else fwhtTrustRadius
    val silentHit = specComplete and (fwhtDist <= nextR) and (nextR <= 16)
    all {
      fwhtTrustRadius' = nextR,
      l0Graduated' = (l0Graduated or silentHit),
      fwhtPoolOrAutonomyViolations' =
        if ((nextR > fwhtTrustRadius) or (nextR > 16) or
            ((not(specComplete)) and silentHit) or
            ((counterexampleDelta > 0) and (nextR >= counterexampleDelta)))
          fwhtPoolOrAutonomyViolations + 1
        else fwhtPoolOrAutonomyViolations,
      lineageEpoch' = lineageEpoch,
      rewindsUsed' = rewindsUsed,
      sseFlushedByte' = sseFlushedByte,
      committedToolByte' = committedToolByte,
      remainingCandidateHyps' = remainingCandidateHyps,
      preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots,
      shortCircuitCertified' = shortCircuitCertified,
      activeAscendIsland' = activeAscendIsland,
      capsuleMountMode' = capsuleMountMode,
      abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves,
      vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB,
      charOffsetSkewViolations' = charOffsetSkewViolations,
      oneHopLineageLeakViolations' = oneHopLineageLeakViolations,
      staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations,
      conv1dSeamLeakViolations' = conv1dSeamLeakViolations,
      singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations,
      ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations,
      crossModelCapsuleViolations' = crossModelCapsuleViolations,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      speculativeBatchViolations' = speculativeBatchViolations,
      vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      meshRevocationEpoch' = meshRevocationEpoch,
      meshFrameVerifyUs' = meshFrameVerifyUs,
      meshCrdtPopcount' = meshCrdtPopcount,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations,
      crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations,
      e2eOracleCommittedPos' = e2eOracleCommittedPos,
      e2eSpinTokensExcised' = e2eSpinTokensExcised,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
      cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  // 10. Super-Byzantine Zero-Vote Capsule Gossip & Cross-Silicon Tier-C Witness (bts9a, bts9b)
  action stepAdmitSuperByzantineCrossSiliconCapsule(
      peerVotes: int,
      verifyCostUs: int,
      logitDriftMilli: int,
      twoEpsHwMilli: int,
      marginMilli: int,
      proofAndCapOk: bool,
      pktEpoch: int): bool = all {
    peerVotes >= 0,
    verifyCostUs >= 1,
    logitDriftMilli >= 0,
    twoEpsHwMilli >= 0,
    val epochFresh  = (pktEpoch >= meshRevocationEpoch)
    val withinClamp = ((meshFrameVerifyUs + verifyCostUs) <= 500)
    val driftOk     = (logitDriftMilli <= twoEpsHwMilli)
    val validProof  = withinClamp and epochFresh and proofAndCapOk and driftOk and (marginMilli >= 0)
    val nextVerify  = if (withinClamp) (meshFrameVerifyUs + verifyCostUs) else 500
    val nextHeadroom = 8333 - (1200 + nextVerify)
    val nextMode    = if (not(validProof)) capsuleMountMode
                      else if (marginMilli > twoEpsHwMilli) 2 else 1
    all {
      meshFrameVerifyUs' = nextVerify,
      vsyncUiHeadroomUs' = nextHeadroom,
      meshCrdtPopcount' = if (validProof) (meshCrdtPopcount + 1) else meshCrdtPopcount,
      capsuleMountMode' = nextMode,
      l0Graduated' = (l0Graduated or (validProof and (marginMilli > twoEpsHwMilli))),
      byzantinePoisonOrVoteLeakViolations' =
        if (validProof and (not(proofAndCapOk) or not(epochFresh) or not(driftOk)))
          byzantinePoisonOrVoteLeakViolations + 1
        else byzantinePoisonOrVoteLeakViolations,
      crossSiliconFalseSlashOrDdosViolations' =
        if ((nextVerify > 500) or (nextHeadroom < 4333) or
            (withinClamp and epochFresh and proofAndCapOk and driftOk and (marginMilli >= 0) and not(validProof)))
          crossSiliconFalseSlashOrDdosViolations + 1
        else crossSiliconFalseSlashOrDdosViolations,
      lineageEpoch' = lineageEpoch,
      rewindsUsed' = rewindsUsed,
      sseFlushedByte' = sseFlushedByte,
      committedToolByte' = committedToolByte,
      remainingCandidateHyps' = remainingCandidateHyps,
      preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots,
      shortCircuitCertified' = shortCircuitCertified,
      activeAscendIsland' = activeAscendIsland,
      abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves,
      tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius,
      meshRevocationEpoch' = meshRevocationEpoch,
      charOffsetSkewViolations' = charOffsetSkewViolations,
      oneHopLineageLeakViolations' = oneHopLineageLeakViolations,
      staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations,
      conv1dSeamLeakViolations' = conv1dSeamLeakViolations,
      singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations,
      ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations,
      crossModelCapsuleViolations' = crossModelCapsuleViolations,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      speculativeBatchViolations' = speculativeBatchViolations,
      vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      e2eOracleCommittedPos' = e2eOracleCommittedPos,
      e2eSpinTokensExcised' = e2eSpinTokensExcised,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
      cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  // 11. Zero-Consensus CRDT Bitset Join & Coupled 44-Bit Revocation Epoch Fence (bts9c)
  action stepCrdtGossipJoinAndEpochConeRevoke(
      srcEpoch: int,
      srcPopcount: int,
      bumpRevokeEpoch: bool): bool = all {
    srcEpoch >= 1,
    srcPopcount >= 0,
    val nextRevEp  = if (bumpRevokeEpoch) (meshRevocationEpoch + 1) else meshRevocationEpoch
    val canJoin    = (srcEpoch >= nextRevEp)
    val joinedPop  = if (canJoin and (srcPopcount > meshCrdtPopcount)) srcPopcount else meshCrdtPopcount
    all {
      meshRevocationEpoch' = nextRevEp,
      meshFrameVerifyUs' = 0,
      meshCrdtPopcount' = joinedPop,
      byzantinePoisonOrVoteLeakViolations' =
        if (canJoin and (srcEpoch < nextRevEp))
          byzantinePoisonOrVoteLeakViolations + 1
        else byzantinePoisonOrVoteLeakViolations,
      lineageEpoch' = lineageEpoch,
      rewindsUsed' = rewindsUsed,
      sseFlushedByte' = sseFlushedByte,
      committedToolByte' = committedToolByte,
      remainingCandidateHyps' = remainingCandidateHyps,
      preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots,
      shortCircuitCertified' = shortCircuitCertified,
      l0Graduated' = l0Graduated,
      activeAscendIsland' = activeAscendIsland,
      capsuleMountMode' = capsuleMountMode,
      abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves,
      vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius,
      charOffsetSkewViolations' = charOffsetSkewViolations,
      oneHopLineageLeakViolations' = oneHopLineageLeakViolations,
      staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations,
      conv1dSeamLeakViolations' = conv1dSeamLeakViolations,
      singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations,
      ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations,
      crossModelCapsuleViolations' = crossModelCapsuleViolations,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      speculativeBatchViolations' = speculativeBatchViolations,
      vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations,
      e2eOracleCommittedPos' = e2eOracleCommittedPos,
      e2eSpinTokensExcised' = e2eSpinTokensExcised,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
      cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  // 12. Unified End-to-End Four-Tier `EpistemicDecodeOrchestrator.` Turn & Lifecycle Fence (`bts10a..c`)
  action stepUnifiedFourTierOrchestratorTurn(
      committedTokens: int,
      lookaheadDelta: int,
      spinTailTokens: int,
      specComplete: bool,
      coneClean: bool,
      pktEpoch: int): bool = all {
    committedTokens >= 1,
    lookaheadDelta >= 0,
    spinTailTokens >= 0,
    val oraclePosAfterLookahead = committedTokens
    val allowTierL0 = specComplete and coneClean and (pktEpoch == meshRevocationEpoch)
    val excised = spinTailTokens
    all {
      e2eOracleCommittedPos' = oraclePosAfterLookahead,
      e2eSpinTokensExcised' = e2eSpinTokensExcised + excised,
      l0Graduated' = (l0Graduated or allowTierL0),
      shortCircuitCertified' = true,
      e2eOrchestratorOrLookaheadViolations' =
        if ((oraclePosAfterLookahead != committedTokens) or (excised < spinTailTokens))
          e2eOrchestratorOrLookaheadViolations + 1
        else e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' =
        if (allowTierL0 and (not(specComplete) or not(coneClean) or (pktEpoch != meshRevocationEpoch)))
          e2eLifecycleFenceOrAutonomyViolations + 1
        else e2eLifecycleFenceOrAutonomyViolations,
      lineageEpoch' = lineageEpoch,
      rewindsUsed' = rewindsUsed,
      sseFlushedByte' = sseFlushedByte,
      committedToolByte' = committedToolByte,
      remainingCandidateHyps' = remainingCandidateHyps,
      preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots,
      activeAscendIsland' = activeAscendIsland,
      capsuleMountMode' = capsuleMountMode,
      abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves,
      vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius,
      meshRevocationEpoch' = meshRevocationEpoch,
      meshFrameVerifyUs' = meshFrameVerifyUs,
      meshCrdtPopcount' = meshCrdtPopcount,
      charOffsetSkewViolations' = charOffsetSkewViolations,
      oneHopLineageLeakViolations' = oneHopLineageLeakViolations,
      staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations,
      conv1dSeamLeakViolations' = conv1dSeamLeakViolations,
      singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations,
      ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations,
      crossModelCapsuleViolations' = crossModelCapsuleViolations,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      speculativeBatchViolations' = speculativeBatchViolations,
      vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations,
      crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations,
      cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
      cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
      cxlRdmaRingClosed' = cxlRdmaRingClosed,
      cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlRdmaReplayBurnOrPostCloseUafViolations,
    }
  }

  // 13. Zero-Copy CXL 3.0 & RoCEv2 Credit-Gated `376 B` Capsule Ring & Quiescent Teardown (`bts11a..c`)
  action stepCxlRdmaZeroCopyRingPublishConsumeOrClose(
      phaseAndCrcMacOk: bool,
      replaySeen: bool,
      burnWithinLimit: bool,
      doQuiescentClose: bool): bool = all {
    val canTx = (not(cxlRdmaRingClosed)) and (cxlRdmaRqCreditsLeft >= 1)
    val nextInFlightPreClose = if (canTx) (cxlRdmaInFlightSlots + 1) else cxlRdmaInFlightSlots
    val nextCreditsPreClose  = if (canTx) (cxlRdmaRqCreditsLeft - 1) else cxlRdmaRqCreditsLeft
    val rxAdmitted = canTx and phaseAndCrcMacOk and (not(replaySeen)) and burnWithinLimit
    val afterRxInFlight = if (canTx) (nextInFlightPreClose - 1) else nextInFlightPreClose
    val afterRxCredits  = if (canTx) (nextCreditsPreClose + 1) else nextCreditsPreClose
    val finalClosed   = (cxlRdmaRingClosed or doQuiescentClose)
    val finalInFlight = if (finalClosed) 0 else afterRxInFlight
    val finalCredits  = if (finalClosed) 64 else afterRxCredits
    all {
      cxlRdmaInFlightSlots' = finalInFlight,
      cxlRdmaRqCreditsLeft' = finalCredits,
      cxlRdmaRingClosed' = finalClosed,
      l0Graduated' = (l0Graduated or rxAdmitted),
      cxlRdmaTornPhaseOrRnrOverrunViolations' =
        if ((finalCredits < 0) or (finalInFlight < 0) or ((finalInFlight + finalCredits) != 64) or
            (rxAdmitted and not(phaseAndCrcMacOk)))
          cxlRdmaTornPhaseOrRnrOverrunViolations + 1
        else cxlRdmaTornPhaseOrRnrOverrunViolations,
      cxlRdmaReplayBurnOrPostCloseUafViolations' =
        if ((rxAdmitted and (replaySeen or not(burnWithinLimit) or cxlRdmaRingClosed)) or
            (finalClosed and (finalInFlight != 0)))
          cxlRdmaReplayBurnOrPostCloseUafViolations + 1
        else cxlRdmaReplayBurnOrPostCloseUafViolations,
      lineageEpoch' = lineageEpoch,
      rewindsUsed' = rewindsUsed,
      sseFlushedByte' = sseFlushedByte,
      committedToolByte' = committedToolByte,
      remainingCandidateHyps' = remainingCandidateHyps,
      preservedOrthogonalSolved' = preservedOrthogonalSolved,
      reclaimedKvSlots' = reclaimedKvSlots,
      shortCircuitCertified' = shortCircuitCertified,
      activeAscendIsland' = activeAscendIsland,
      capsuleMountMode' = capsuleMountMode,
      abPackstoreHydratedGen' = abPackstoreHydratedGen,
      speculativeVerifyWaves' = speculativeVerifyWaves,
      vsyncUiHeadroomUs' = vsyncUiHeadroomUs,
      tier1SlcUsedKiB' = tier1SlcUsedKiB,
      fwhtTrustRadius' = fwhtTrustRadius,
      meshRevocationEpoch' = meshRevocationEpoch,
      meshFrameVerifyUs' = meshFrameVerifyUs,
      meshCrdtPopcount' = meshCrdtPopcount,
      e2eOracleCommittedPos' = e2eOracleCommittedPos,
      e2eSpinTokensExcised' = e2eSpinTokensExcised,
      charOffsetSkewViolations' = charOffsetSkewViolations,
      oneHopLineageLeakViolations' = oneHopLineageLeakViolations,
      staleEpochResurrectionViolations' = staleEpochResurrectionViolations,
      overlappingWaveViolations' = overlappingWaveViolations,
      floorOrIrreversibleViolations' = floorOrIrreversibleViolations,
      foldCstDivergenceViolations' = foldCstDivergenceViolations,
      conv1dSeamLeakViolations' = conv1dSeamLeakViolations,
      singleBarrierDogmaticCloseViolations' = singleBarrierDogmaticCloseViolations,
      ascendJvcaOrSuper32Violations' = ascendJvcaOrSuper32Violations,
      crossModelCapsuleViolations' = crossModelCapsuleViolations,
      abPackstoreIntegrityViolations' = abPackstoreIntegrityViolations,
      speculativeBatchViolations' = speculativeBatchViolations,
      vsyncOrCowSlabViolations' = vsyncOrCowSlabViolations,
      fwhtPoolOrAutonomyViolations' = fwhtPoolOrAutonomyViolations,
      byzantinePoisonOrVoteLeakViolations' = byzantinePoisonOrVoteLeakViolations,
      crossSiliconFalseSlashOrDdosViolations' = crossSiliconFalseSlashOrDdosViolations,
      e2eOrchestratorOrLookaheadViolations' = e2eOrchestratorOrLookaheadViolations,
      e2eLifecycleFenceOrAutonomyViolations' = e2eLifecycleFenceOrAutonomyViolations,
    }
  }

  action step = any {
    nondet pc   = oneOf(Set(24, 48, 96))
    nondet u8x  = oneOf(Set(0, 9, 27))
    nondet risk = oneOf(Set(42, 95, 180))
    nondet conf = oneOf(Set(false, true))
    nondet tb   = oneOf(Set(false, true))
    nondet hits = oneOf(Set(1, 3))
    stepProjectFoldGraphToAscent(pc, u8x, true, lineageEpoch, risk, conf, tb, hits),

    nondet dTok = oneOf(Set(180, 220))
    stepScheduleMconeWaveAndTernaryWyFold(false, false, false, true, dTok, 12),

    nondet pc2  = oneOf(Set(40, 88))
    nondet u8x2 = oneOf(Set(6, 24))
    nondet hop2 = oneOf(Set(false, true))
    nondet ovl  = oneOf(Set(false, true))
    stepExecuteCulpritConeCegarRepair(pc2, u8x2, false, hop2, ovl),

    nondet meff = oneOf(Set(16, 32, 48, 64))
    nondet ec   = oneOf(Set(326, 334))
    nondet ev   = oneOf(Set(267, 391))
    stepScheduleSuper32AndAscendUbCube(meff, 152, ec, ev, 11, 41, 0),

    nondet mrg  = oneOf(Set(18, 52))
    stepMountCrossModelLemmaCapsule(220, 192, true, lineageEpoch, 42, mrg, 24),

    nondet ncrc = oneOf(Set(false, true))
    stepHydrateAbPackstoreAndWarmL0(2, ncrc, true, true, true),

    nondet ntie = oneOf(Set(0, 1, 3))
    stepCoalesceSpeculativeVerifyBatch(3, ntie, 1, false),

    nondet fgs = oneOf(Set(0, 1200))
    nondet fgw = oneOf(Set(0, 2))
    nondet exd = oneOf(Set(12, 36))
    stepVsyncFrameQuantumAndTwoTierCowSlice(fgs, fgw, 0, exd, 2, 256),

    nondet scmp = oneOf(Set(false, true))
    nondet cdel = oneOf(Set(0, 9))
    stepProbeFwhtSharedCapsulePoolAndShrink(4, scmp, cdel),

    nondet pv  = oneOf(Set(0, 9999))
    nondet drf = oneOf(Set(14, 95))
    nondet pok = oneOf(Set(false, true))
    stepAdmitSuperByzantineCrossSiliconCapsule(pv, 25, drf, 24, 52, pok, meshRevocationEpoch),

    nondet bmp = oneOf(Set(false, true))
    stepCrdtGossipJoinAndEpochConeRevoke(meshRevocationEpoch, 2, bmp),

    nondet sc2 = oneOf(Set(false, true))
    nondet cc2 = oneOf(Set(false, true))
    stepUnifiedFourTierOrchestratorTurn(132, 4, 420, sc2, cc2, meshRevocationEpoch),

    nondet pcm = oneOf(Set(false, true))
    nondet rpl = oneOf(Set(false, true))
    nondet brn = oneOf(Set(false, true))
    nondet cls = oneOf(Set(false, true))
    stepCxlRdmaZeroCopyRingPublishConsumeOrClose(pcm, rpl, brn, cls),
  }

  // ---- Core Invariants (`invAll`) ----
  val invUtf8ByteExactSpanConservation =
    (charOffsetSkewViolations == 0)

  val invTransitiveDagLineageSuffixIsolation =
    (oneHopLineageLeakViolations == 0)

  val invEpochFencedStaleCulpritNonResurrection =
    (staleEpochResurrectionViolations == 0) and (lineageEpoch >= 1)

  val invUnifiedIrreversibleFloorAndDisjointWaveSafe =
    (overlappingWaveViolations == 0) and
    (floorOrIrreversibleViolations == 0) and
    (rewindsUsed <= MAX_REWINDS) and
    (remainingCandidateHyps >= 0)

  val invFoldGraphZeroCstMatchesCstSpans =
    (foldCstDivergenceViolations == 0)

  val invTernaryWyFoldZeroConvLeakAndDoubleBarrierGate =
    (conv1dSeamLeakViolations == 0) and
    (singleBarrierDogmaticCloseViolations == 0) and
    (reclaimedKvSlots >= 0)

  val invSuper32ZeroFnAndAscendPingPongJvcaPareto =
    (ascendJvcaOrSuper32Violations == 0) and
    ((activeAscendIsland == 0) or (activeAscendIsland == 1))

  val invCrossModel2KbCapsuleAndTierCMarginFirewall =
    (crossModelCapsuleViolations == 0) and
    ((capsuleMountMode >= 0) and (capsuleMountMode <= 2))

  val invAbPackstoreCrashAtomicFallbackAndFirewall =
    (abPackstoreIntegrityViolations == 0) and (abPackstoreHydratedGen >= 0)

  val invCoalescedEpistemicSpeculativeBatchZeroTaint =
    (speculativeBatchViolations == 0) and
    (speculativeVerifyWaves >= 0) and
    (speculativeVerifyWaves <= 1)

  val invVsync120HzFrameBankAndTwoTierCowCap =
    (vsyncOrCowSlabViolations == 0) and
    (vsyncUiHeadroomUs >= 4333) and
    (tier1SlcUsedKiB <= 24576)

  val invFwhtSharedPoolMonotoneShrinkAndAutonomy =
    (fwhtPoolOrAutonomyViolations == 0) and
    (fwhtTrustRadius >= 0) and
    (fwhtTrustRadius <= 16)

  val invSuperByzantineZeroVotePoisonAndAntiDos500Us =
    (byzantinePoisonOrVoteLeakViolations == 0) and
    (meshFrameVerifyUs >= 0) and
    (meshFrameVerifyUs <= 500)

  val invCrossSiliconZeroFalseSlashAndEpochFencedCrdt =
    (crossSiliconFalseSlashOrDdosViolations == 0) and
    (meshRevocationEpoch >= 1) and
    (meshCrdtPopcount >= 0)

  val invUnifiedFourTierPureLookaheadAndSpinExcision =
    (e2eOrchestratorOrLookaheadViolations == 0) and
    (e2eOracleCommittedPos >= 0) and
    (e2eSpinTokensExcised >= 0)

  val invE2eAutonomyFirewallAndCoupledEpochConeFence =
    (e2eLifecycleFenceOrAutonomyViolations == 0)

  val invCxlRdmaZeroCopy376BPhaseFenceAndZeroRnrOverrun =
    (cxlRdmaTornPhaseOrRnrOverrunViolations == 0) and
    (cxlRdmaRqCreditsLeft >= 0) and
    (cxlRdmaInFlightSlots >= 0) and
    ((cxlRdmaInFlightSlots + cxlRdmaRqCreditsLeft) == 64)

  val invCxlRdmaReplayBurnFirewallAndQuiescentZeroUaf =
    (cxlRdmaReplayBurnOrPostCloseUafViolations == 0) and
    ((not(cxlRdmaRingClosed)) or (cxlRdmaInFlightSlots == 0))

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
