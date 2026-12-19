// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ThoughtGraphAstAdversarialSpec.lean`
// via `LeanPoo.Quint` (`.extension` SSOT auto-framed adversarial suite).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module thought_graph_ast_ascent_cegar_adversarial {
  import thought_graph_ast_ascent_cegar.* from "./thought_graph_ast_ascent_cegar"

  action injectMutantViolation(skewV: int, leakV: int, staleV: int, waveV: int, floorV: int, foldV: int, convV: int, dogmV: int, ascendV: int, capV: int, packV: int, specV: int, vsyncV: int, fwhtV: int, byzV: int, slashV: int, e2eOrchV: int, e2eFenceV: int, cxlPhaseRnrV: int, cxlReplayUafV: int): bool = all {
    charOffsetSkewViolations' = skewV,
    oneHopLineageLeakViolations' = leakV,
    staleEpochResurrectionViolations' = staleV,
    overlappingWaveViolations' = waveV,
    floorOrIrreversibleViolations' = floorV,
    foldCstDivergenceViolations' = foldV,
    conv1dSeamLeakViolations' = convV,
    singleBarrierDogmaticCloseViolations' = dogmV,
    ascendJvcaOrSuper32Violations' = ascendV,
    crossModelCapsuleViolations' = capV,
    abPackstoreIntegrityViolations' = packV,
    speculativeBatchViolations' = specV,
    vsyncOrCowSlabViolations' = vsyncV,
    fwhtPoolOrAutonomyViolations' = fwhtV,
    byzantinePoisonOrVoteLeakViolations' = byzV,
    crossSiliconFalseSlashOrDdosViolations' = slashV,
    e2eOrchestratorOrLookaheadViolations' = e2eOrchV,
    e2eLifecycleFenceOrAutonomyViolations' = e2eFenceV,
    cxlRdmaTornPhaseOrRnrOverrunViolations' = cxlPhaseRnrV,
    cxlRdmaReplayBurnOrPostCloseUafViolations' = cxlReplayUafV,
    lineageEpoch' = lineageEpoch, rewindsUsed' = rewindsUsed, sseFlushedByte' = sseFlushedByte, committedToolByte' = committedToolByte, remainingCandidateHyps' = remainingCandidateHyps, preservedOrthogonalSolved' = preservedOrthogonalSolved,
    reclaimedKvSlots' = reclaimedKvSlots, shortCircuitCertified' = shortCircuitCertified, l0Graduated' = l0Graduated, activeAscendIsland' = activeAscendIsland, capsuleMountMode' = capsuleMountMode, abPackstoreHydratedGen' = abPackstoreHydratedGen,
    speculativeVerifyWaves' = speculativeVerifyWaves, vsyncUiHeadroomUs' = vsyncUiHeadroomUs, tier1SlcUsedKiB' = tier1SlcUsedKiB, fwhtTrustRadius' = fwhtTrustRadius, meshRevocationEpoch' = meshRevocationEpoch, meshFrameVerifyUs' = meshFrameVerifyUs,
    meshCrdtPopcount' = meshCrdtPopcount, e2eOracleCommittedPos' = e2eOracleCommittedPos, e2eSpinTokensExcised' = e2eSpinTokensExcised, cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots, cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft, cxlRdmaRingClosed' = cxlRdmaRingClosed,
  }

  run positiveTwoWaveUtf8CulpritConeWyFoldAndL0GraduationTest =
    init
      .then(stepScheduleMconeWaveAndTernaryWyFold(false, false, false, true, 180, 12))
      .then(stepProjectFoldGraphToAscent(48, 18, true, 1, 90, true, true, 3))
      .then(stepExecuteCulpritConeCegarRepair(48, 18, false, true, false))
      .then(stepProjectFoldGraphToAscent(48, 18, true, 1, 42, false, true, 3))
      .then(stepProjectFoldGraphToAscent(48, 18, true, 2, 42, false, false, 3))
      .then(stepProjectFoldGraphToAscent(48, 18, true, 2, 42, false, true, 3))
      .expect(and {
    invAll,
    shortCircuitCertified,
    l0Graduated,
    (reclaimedKvSlots == 168),
    (lineageEpoch == 2),
    (rewindsUsed == 1),
    (remainingCandidateHyps == 3),
    (preservedOrthogonalSolved == 1)
  })

  run positiveBiDirectionalR0PreservesOrthogonalSuffixTest =
    init
      .then(stepScheduleMconeWaveAndTernaryWyFold(false, false, false, true, 200, 12))
      .then(stepExecuteCulpritConeCegarRepair(64, 24, false, false, false))
      .expect(and {
    invAll,
    (preservedOrthogonalSolved == 2),
    (reclaimedKvSlots == 188),
    (lineageEpoch == 2)
  })

  run positiveAscendSuper32JvcaAndCrossModel4BTo26BCapsuleTest =
    init
      .then(stepScheduleSuper32AndAscendUbCube(32, 152, 326, 267, 11, 28, 0))
      .expect((invAll and (activeAscendIsland == 0)))
      .then(stepScheduleSuper32AndAscendUbCube(48, 152, 334, 391, 11, 41, 0))
      .expect((invAll and (activeAscendIsland == 1)))
      .then(stepProjectFoldGraphToAscent(48, 18, true, 1, 42, false, true, 3))
      .then(stepMountCrossModelLemmaCapsule(251, 256, true, 1, 42, 18, 24))
      .expect((invAll and (capsuleMountMode == 1)))
      .then(stepMountCrossModelLemmaCapsule(220, 192, true, 1, 42, 52, 24))
      .expect(and {
    invAll,
    shortCircuitCertified,
    l0Graduated,
    (capsuleMountMode == 2)
  })

  run positiveAbPackstoreFallbackAndCoalescedSpeculativeBatchTest =
    init
      .then(stepHydrateAbPackstoreAndWarmL0(2, false, true, true, true))
      .expect(and {
    invAll,
    l0Graduated,
    (abPackstoreHydratedGen == 1)
  })
      .then(stepHydrateAbPackstoreAndWarmL0(3, true, true, true, true))
      .expect((invAll and (abPackstoreHydratedGen == 3)))
      .then(stepCoalesceSpeculativeVerifyBatch(3, 2, 1, false))
      .expect(and {
    invAll,
    (speculativeVerifyWaves == 1),
    (activeAscendIsland == 1),
    (capsuleMountMode == 2),
    (reclaimedKvSlots == 800)
  })

  run positiveVsync120HzTwoTierCowAndFwhtSharedPoolLifecycleTest =
    init
      .then(stepVsyncFrameQuantumAndTwoTierCowSlice(1200, 2, 0, 36, 2, 256))
      .expect(and {
    invAll,
    (vsyncUiHeadroomUs == 7133),
    (tier1SlcUsedKiB == 23552)
  })
      .then(stepProbeFwhtSharedCapsulePoolAndShrink(4, true, 9))
      .expect(and {
    invAll,
    l0Graduated,
    (fwhtTrustRadius == 8)
  })
      .then(stepVsyncFrameQuantumAndTwoTierCowSlice(0, 0, 0, 0, 0, 0))
      .expect(and {
    invAll,
    (vsyncUiHeadroomUs == 7233),
    (tier1SlcUsedKiB == 15360)
  })

  run positiveSuperByzantineCrossSiliconGossipCrdtAndEpochRevokeTest =
    init
      .then(stepAdmitSuperByzantineCrossSiliconCapsule(9999, 25, 95, 24, 52, true, 1))
      .expect((invAll and (meshCrdtPopcount == 0)))
      .then(stepAdmitSuperByzantineCrossSiliconCapsule(0, 25, 16, 24, 18, true, 1))
      .expect(and {
    invAll,
    (meshCrdtPopcount == 1),
    (capsuleMountMode == 1)
  })
      .then(stepAdmitSuperByzantineCrossSiliconCapsule(0, 25, 12, 24, 52, true, 1))
      .expect(and {
    invAll,
    l0Graduated,
    (meshCrdtPopcount == 2),
    (capsuleMountMode == 2)
  })
      .then(stepCrdtGossipJoinAndEpochConeRevoke(1, 5, true))
      .expect(and {
    invAll,
    (meshRevocationEpoch == 2),
    (meshCrdtPopcount == 2)
  })

  run positiveUnifiedFourTierDecodeEngineClusterLifecycleTest =
    init
      .then(stepUnifiedFourTierOrchestratorTurn(132, 4, 420, false, true, 1))
      .then(stepHydrateAbPackstoreAndWarmL0(2, false, true, true, true))
      .then(stepAdmitSuperByzantineCrossSiliconCapsule(9999, 25, 14, 24, 52, true, 1))
      .then(stepCoalesceSpeculativeVerifyBatch(3, 3, 1, false))
      .then(stepUnifiedFourTierOrchestratorTurn(20, 0, 420, true, true, 1))
      .then(stepCrdtGossipJoinAndEpochConeRevoke(1, 4, true))
      .expect(and {
    invAll,
    shortCircuitCertified,
    l0Graduated,
    (e2eOracleCommittedPos == 20),
    (e2eSpinTokensExcised == 840),
    (abPackstoreHydratedGen == 1),
    (speculativeVerifyWaves == 1),
    (meshRevocationEpoch == 2)
  })

  run positiveZeroCopyCxlRdma376BRingCreditReplayAndQuiescentCloseTest =
    init
      .then(stepCxlRdmaZeroCopyRingPublishConsumeOrClose(true, false, true, false))
      .expect(and {
    invAll,
    l0Graduated,
    (cxlRdmaInFlightSlots == 0),
    (cxlRdmaRqCreditsLeft == 64)
  })
      .then(stepCxlRdmaZeroCopyRingPublishConsumeOrClose(true, true, true, false))
      .then(stepCxlRdmaZeroCopyRingPublishConsumeOrClose(false, false, true, false))
      .then(stepCxlRdmaZeroCopyRingPublishConsumeOrClose(true, false, true, true))
      .then(stepCxlRdmaZeroCopyRingPublishConsumeOrClose(true, false, true, false))
      .expect(and {
    invAll,
    cxlRdmaRingClosed,
    (cxlRdmaInFlightSlots == 0),
    (cxlRdmaRqCreditsLeft == 64)
  })

  run mutant01CharOffsetUtf8SpanSkewCaughtTest =
    init
      .then(injectMutantViolation(1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invUtf8ByteExactSpanConservation) and not(invAll)))

  run mutant02OneHopDiamondLineageLeakCaughtTest =
    init
      .then(injectMutantViolation(0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invTransitiveDagLineageSuffixIsolation) and not(invAll)))

  run mutant03StaleEpochCulpritResurrectionCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invEpochFencedStaleCulpritNonResurrection) and not(invAll)))

  run mutant04OverlappingMconeWaveCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invUnifiedIrreversibleFloorAndDisjointWaveSafe) and not(invAll)))

  run mutant05CulpritRewindBelowUnifiedFloorCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invUnifiedIrreversibleFloorAndDisjointWaveSafe) and not(invAll)))

  run mutant06FoldGraphKeywordCaptureDriftCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invFoldGraphZeroCstMatchesCstSpans) and not(invAll)))

  run mutant07GdnOnlyWyFoldConv1dSeamShockCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invTernaryWyFoldZeroConvLeakAndDoubleBarrierGate) and not(invAll)))

  run mutant08SingleBarrierDogmaticThinkCloseCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invTernaryWyFoldZeroConvLeakAndDoubleBarrierGate) and not(invAll)))

  run mutant09Super32AntitheticFnOrPrematureCubeJouleWasteCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invSuper32ZeroFnAndAscendPingPongJvcaPareto) and not(invAll)))

  run mutant10OversizedOrTierCTieBypassCapsuleCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invCrossModel2KbCapsuleAndTierCMarginFirewall) and not(invAll)))

  run mutant11AbPackstoreTornWriteOrUnverifiedClosureCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invAbPackstoreCrashAtomicFallbackAndFirewall) and not(invAll)))

  run mutant12UncoalescedTieWavesOrTaintedDraftKvLeakCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invCoalescedEpistemicSpeculativeBatchZeroTaint) and not(invAll)))

  run mutant13VsyncBgStealsFgOrTier1SlcOverflowCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0))
      .expect((not(invVsync120HzFrameBankAndTwoTierCowCap) and not(invAll)))

  run mutant14FwhtTrustRadiusWidenOrIntentOpenSilentCommitCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0))
      .expect((not(invFwhtSharedPoolMonotoneShrinkAndAutonomy) and not(invAll)))

  run mutant15SybilMajorityVotePoisonOrStaleEpochJoinCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0))
      .expect((not(invSuperByzantineZeroVotePoisonAndAntiDos500Us) and not(invAll)))

  run mutant16HonestCrossSiliconFp16FalseSlashOrVerifyDdosCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0))
      .expect((not(invCrossSiliconZeroFalseSlashAndEpochFencedCrdt) and not(invAll)))

  run mutant17SpeculativeLookaheadMutatesSpanOracleOrLeaksSpinCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0))
      .expect((not(invUnifiedFourTierPureLookaheadAndSpinExcision) and not(invAll)))

  run mutant18E2eAutonomyBypassOrUncoupledRevocationFenceCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0))
      .expect((not(invE2eAutonomyFirewallAndCoupledEpochConeFence) and not(invAll)))

  run mutant19CxlRdmaTornPhaseOrUncreditedRnrOverrunCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0))
      .expect((not(invCxlRdmaZeroCopy376BPhaseFenceAndZeroRnrOverrun) and not(invAll)))

  run mutant20CxlRdmaReplayBurnBypassOrPostCloseUafCaughtTest =
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
      .expect((not(invCxlRdmaReplayBurnFirewallAndQuiescentZeroUaf) and not(invAll)))
}
