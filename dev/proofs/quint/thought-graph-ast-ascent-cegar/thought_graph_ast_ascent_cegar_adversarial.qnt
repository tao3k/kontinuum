// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Team vs Blue-Team Adversarial Mutant Suite for RFC-0004 §3.4 <-> §3.2 / §3.3 / §3.5:
// `thought_graph_ast_ascent_cegar_adversarial.qnt` (3 Positive Closed-Loop
// Lifecycles + 10 Red-Team Negative-Control Mutants).

module thought_graph_ast_ascent_cegar_adversarial {
  import thought_graph_ast_ascent_cegar.* from "./thought_graph_ast_ascent_cegar"

  action injectMutantViolation(
      skewV: int, leakV: int, staleV: int, waveV: int,
      floorV: int, foldV: int, convV: int, dogmV: int,
      ascendV: int, capV: int, packV: int, specV: int, vsyncV: int, fwhtV: int, byzV: int, slashV: int, e2eOrchV: int, e2eFenceV: int, cxlPhaseRnrV: int, cxlReplayUafV: int): bool = all {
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
    meshRevocationEpoch' = meshRevocationEpoch,
    meshFrameVerifyUs' = meshFrameVerifyUs,
    meshCrdtPopcount' = meshCrdtPopcount,
    e2eOracleCommittedPos' = e2eOracleCommittedPos,
    e2eSpinTokensExcised' = e2eSpinTokensExcised,
    cxlRdmaInFlightSlots' = cxlRdmaInFlightSlots,
    cxlRdmaRqCreditsLeft' = cxlRdmaRqCreditsLeft,
    cxlRdmaRingClosed' = cxlRdmaRingClosed,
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
  }

  // ---- 3 Positive End-to-End Closed-Loop Proofs ----

  run positiveTwoWaveUtf8CulpritConeWyFoldAndL0GraduationTest = {
    init
      .then(stepScheduleMconeWaveAndTernaryWyFold(false, false, false, true, 180, 12))
      // Wave 1: conflict detected on multi-byte UTF-8 document -> culprit `g2` + 2-hop `g3` invalidated, epoch 1 -> 2
      .then(stepProjectFoldGraphToAscent(48, 18, true, 1, 90, true, true, 3))
      .then(stepExecuteCulpritConeCegarRepair(48, 18, false, true, false))
      // Stale epoch-1 fact rejected at epoch 2 (does NOT halt prematurely!)
      .then(stepProjectFoldGraphToAscent(48, 18, true, 1, 42, false, true, 3))
      // High-risk or missing triple-barrier does NOT halt prematurely!
      .then(stepProjectFoldGraphToAscent(48, 18, true, 2, 42, false, false, 3))
      // Wave 2: fresh epoch-2 orthogonal facts + Triple-Barrier + k>=3 clean hits -> short-circuit & L0 graduation!
      .then(stepProjectFoldGraphToAscent(48, 18, true, 2, 42, false, true, 3))
      .expect(
        invAll and
        shortCircuitCertified and
        l0Graduated and
        (reclaimedKvSlots == 168) and
        (lineageEpoch == 2) and
        (rewindsUsed == 1) and
        (remainingCandidateHyps == 3) and
        (preservedOrthogonalSolved == 1)
      )
  }

  run positiveBiDirectionalR0PreservesOrthogonalSuffixTest = {
    init
      .then(stepScheduleMconeWaveAndTernaryWyFold(false, false, false, true, 200, 12))
      .then(stepExecuteCulpritConeCegarRepair(64, 24, false, false, false))
      .expect(
        invAll and
        (preservedOrthogonalSolved == 2) and
        (reclaimedKvSlots == 188) and
        (lineageEpoch == 2)
      )
  }

  run positiveAscendSuper32JvcaAndCrossModel4BTo26BCapsuleTest = {
    init
      // Below wakeup-amortization knee (eCube=326 > eVec=267): stays on Asymmetric-Vector/UB (0)
      .then(stepScheduleSuper32AndAscendUbCube(32, 152, 326, 267, 11, 28, 0))
      .expect(invAll and (activeAscendIsland == 0))
      // M-Cone B_Q>=3 with WY-Fold L1-spine (eCube=334 < eVec=391): wakes Ping-Pong UB-Cube (1)
      .then(stepScheduleSuper32AndAscendUbCube(48, 152, 334, 391, 11, 41, 0))
      .expect(invAll and (activeAscendIsland == 1))
      // Certify 4B scout thought and mount <=2KB capsule into 26B target:
      .then(stepProjectFoldGraphToAscent(48, 18, true, 1, 42, false, true, 3))
      // Tier-C tie band (18 <= 24): requires 1-wave tie-reanchor audit (mode 1)
      .then(stepMountCrossModelLemmaCapsule(251, 256, true, 1, 42, 18, 24))
      .expect(invAll and (capsuleMountMode == 1))
      // Tier-C clear margin (52 > 24): zero-re-reasoning mount (mode 2)
      .then(stepMountCrossModelLemmaCapsule(220, 192, true, 1, 42, 52, 24))
      .expect(invAll and shortCircuitCertified and l0Graduated and (capsuleMountMode == 2))
  }

  run positiveAbPackstoreFallbackAndCoalescedSpeculativeBatchTest = {
    init
      .then(stepHydrateAbPackstoreAndWarmL0(2, false, true, true, true))
      .expect(invAll and l0Graduated and (abPackstoreHydratedGen == 1))
      .then(stepHydrateAbPackstoreAndWarmL0(3, true, true, true, true))
      .expect(invAll and (abPackstoreHydratedGen == 3))
      .then(stepCoalesceSpeculativeVerifyBatch(3, 2, 1, false))
      .expect(
        invAll and
        (speculativeVerifyWaves == 1) and
        (activeAscendIsland == 1) and
        (capsuleMountMode == 2) and
        (reclaimedKvSlots == 800)
      )
  }

  run positiveVsync120HzTwoTierCowAndFwhtSharedPoolLifecycleTest = {
    init
      // Deep explore d=36 > 16 promotes CoW, caps Tier-1 SLC at 23552 <= 24576 KiB, keeps UI headroom 7133 >= 4333 us!
      .then(stepVsyncFrameQuantumAndTwoTierCowSlice(1200, 2, 0, 36, 2, 256))
      .expect(invAll and (vsyncUiHeadroomUs == 7133) and (tier1SlcUsedKiB == 23552))
      // Counterexample at delta=9 shrinks trustRadius 16 -> 8, while d_FWHT=4 <= 8 hits L0!
      .then(stepProbeFwhtSharedCapsulePoolAndShrink(4, true, 9))
      .expect(invAll and l0Graduated and (fwhtTrustRadius == 8))
      // Warm L0 FWHT hit runs 0 us foreground GPU slice while calm frame runs 1100 us background verify!
      .then(stepVsyncFrameQuantumAndTwoTierCowSlice(0, 0, 0, 0, 0, 0))
      .expect(invAll and (vsyncUiHeadroomUs == 7233) and (tier1SlcUsedKiB == 15360))
  }

  run positiveSuperByzantineCrossSiliconGossipCrdtAndEpochRevokeTest = {
    init
      // 9999 Sybil votes + forged drift 95 > 24 rejected with 0 popcount increase!
      .then(stepAdmitSuperByzantineCrossSiliconCapsule(9999, 25, 95, 24, 52, true, 1))
      .expect(invAll and (meshCrdtPopcount == 0))
      // Honest Ascend->GPU tie-band capsule (drift 16 <= 24, margin 18 <= 24) admitted without false slashing!
      .then(stepAdmitSuperByzantineCrossSiliconCapsule(0, 25, 16, 24, 18, true, 1))
      .expect(invAll and (meshCrdtPopcount == 1) and (capsuleMountMode == 1))
      // Honest clear capsule (drift 12 <= 24, margin 52 > 24) seeds L0!
      .then(stepAdmitSuperByzantineCrossSiliconCapsule(0, 25, 12, 24, 52, true, 1))
      .expect(invAll and l0Graduated and (meshCrdtPopcount == 2) and (capsuleMountMode == 2))
      // Epoch bump 1 -> 2 blocks stale epoch-1 CRDT join!
      .then(stepCrdtGossipJoinAndEpochConeRevoke(1, 5, true))
      .expect(invAll and (meshRevocationEpoch == 2) and (meshCrdtPopcount == 2))
  }


  run positiveUnifiedFourTierDecodeEngineClusterLifecycleTest = {
    init
      // Phase 1 & 2: Cold edge 4B turn excises 420 spin tokens + A/B PackStore fallback
      .then(stepUnifiedFourTierOrchestratorTurn(132, 4, 420, false, true, 1))
      .then(stepHydrateAbPackstoreAndWarmL0(2, false, true, true, true))
      // Phase 3: Cross-silicon gossip + calm-frame 1-wave coalesced tie re-anchor
      .then(stepAdmitSuperByzantineCrossSiliconCapsule(9999, 25, 14, 24, 52, true, 1))
      .then(stepCoalesceSpeculativeVerifyBatch(3, 3, 1, false))
      // Phase 4: Warm 26B FWHT Tier-L0 turn + Epoch/Cone revocation fence!
      .then(stepUnifiedFourTierOrchestratorTurn(20, 0, 420, true, true, 1))
      .then(stepCrdtGossipJoinAndEpochConeRevoke(1, 4, true))
      .expect(
        invAll and
        shortCircuitCertified and
        l0Graduated and
        (e2eOracleCommittedPos == 20) and
        (e2eSpinTokensExcised == 840) and
        (abPackstoreHydratedGen == 1) and
        (speculativeVerifyWaves == 1) and
        (meshRevocationEpoch == 2)
      )
  }

  run positiveZeroCopyCxlRdma376BRingCreditReplayAndQuiescentCloseTest = {
    init
      .then(stepCxlRdmaZeroCopyRingPublishConsumeOrClose(true, false, true, false))
      .expect(invAll and l0Graduated and (cxlRdmaInFlightSlots == 0) and (cxlRdmaRqCreditsLeft == 64))
      .then(stepCxlRdmaZeroCopyRingPublishConsumeOrClose(true, true, true, false))
      .then(stepCxlRdmaZeroCopyRingPublishConsumeOrClose(false, false, true, false))
      .then(stepCxlRdmaZeroCopyRingPublishConsumeOrClose(true, false, true, true))
      .then(stepCxlRdmaZeroCopyRingPublishConsumeOrClose(true, false, true, false))
      .expect(invAll and cxlRdmaRingClosed and (cxlRdmaInFlightSlots == 0) and (cxlRdmaRqCreditsLeft == 64))
  }

  // ---- 20 Red-Team Negative-Control Mutants (Each MUST Falsify `invAll`!) ----

  run mutant01CharOffsetUtf8SpanSkewCaughtTest = {
    init
      .then(injectMutantViolation(1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invUtf8ByteExactSpanConservation) and not(invAll))
  }

  run mutant02OneHopDiamondLineageLeakCaughtTest = {
    init
      .then(injectMutantViolation(0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invTransitiveDagLineageSuffixIsolation) and not(invAll))
  }

  run mutant03StaleEpochCulpritResurrectionCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invEpochFencedStaleCulpritNonResurrection) and not(invAll))
  }

  run mutant04OverlappingMconeWaveCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invUnifiedIrreversibleFloorAndDisjointWaveSafe) and not(invAll))
  }

  run mutant05CulpritRewindBelowUnifiedFloorCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invUnifiedIrreversibleFloorAndDisjointWaveSafe) and not(invAll))
  }

  run mutant06FoldGraphKeywordCaptureDriftCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invFoldGraphZeroCstMatchesCstSpans) and not(invAll))
  }

  run mutant07GdnOnlyWyFoldConv1dSeamShockCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invTernaryWyFoldZeroConvLeakAndDoubleBarrierGate) and not(invAll))
  }

  run mutant08SingleBarrierDogmaticThinkCloseCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invTernaryWyFoldZeroConvLeakAndDoubleBarrierGate) and not(invAll))
  }

  run mutant09Super32AntitheticFnOrPrematureCubeJouleWasteCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invSuper32ZeroFnAndAscendPingPongJvcaPareto) and not(invAll))
  }

  run mutant10OversizedOrTierCTieBypassCapsuleCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invCrossModel2KbCapsuleAndTierCMarginFirewall) and not(invAll))
  }

  run mutant11AbPackstoreTornWriteOrUnverifiedClosureCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invAbPackstoreCrashAtomicFallbackAndFirewall) and not(invAll))
  }

  run mutant12UncoalescedTieWavesOrTaintedDraftKvLeakCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invCoalescedEpistemicSpeculativeBatchZeroTaint) and not(invAll))
  }

  run mutant13VsyncBgStealsFgOrTier1SlcOverflowCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0))
      .expect(not(invVsync120HzFrameBankAndTwoTierCowCap) and not(invAll))
  }

  run mutant14FwhtTrustRadiusWidenOrIntentOpenSilentCommitCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0))
      .expect(not(invFwhtSharedPoolMonotoneShrinkAndAutonomy) and not(invAll))
  }

  run mutant15SybilMajorityVotePoisonOrStaleEpochJoinCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0))
      .expect(not(invSuperByzantineZeroVotePoisonAndAntiDos500Us) and not(invAll))
  }

  run mutant16HonestCrossSiliconFp16FalseSlashOrVerifyDdosCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0))
      .expect(not(invCrossSiliconZeroFalseSlashAndEpochFencedCrdt) and not(invAll))
  }

  run mutant17SpeculativeLookaheadMutatesSpanOracleOrLeaksSpinCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0))
      .expect(not(invUnifiedFourTierPureLookaheadAndSpinExcision) and not(invAll))
  }

  run mutant18E2eAutonomyBypassOrUncoupledRevocationFenceCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0))
      .expect(not(invE2eAutonomyFirewallAndCoupledEpochConeFence) and not(invAll))
  }

  run mutant19CxlRdmaTornPhaseOrUncreditedRnrOverrunCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0))
      .expect(not(invCxlRdmaZeroCopy376BPhaseFenceAndZeroRnrOverrun) and not(invAll))
  }

  run mutant20CxlRdmaReplayBurnBypassOrPostCloseUafCaughtTest = {
    init
      .then(injectMutantViolation(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
      .expect(not(invCxlRdmaReplayBurnFirewallAndQuiescentZeroUaf) and not(invAll))
  }
}
