import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.ThoughtGraphAstBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` `.extension` Module Projection for
`thought_graph_ast_ascent_cegar_adversarial.qnt`:
- Imports `thought_graph_ast_ascent_cegar.* from "./thought_graph_ast_ascent_cegar"`.
- Derives `injectMutantViolation`'s 24 untouched base-variable frame conditions
  directly from `ThoughtGraphAst.positiveSpec.vars` (Single Source of Truth!).
- Preserves all 8 positive end-to-end closed-loop lifecycle tests and all 20
  red-team negative-control mutant tests (28/28 `quint test` runs).
-/

namespace Kontinuum.QuintProjection.ThoughtGraphAstAdversarial

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

private def mutantArgs (idx : Nat) : List QntExpr :=
  (List.range 20).map fun i => if i == idx then .int 1 else .int 0

private def mkMutantRun (name : String) (idx : Nat) (invName : String) : QntRun where
  name := name
  steps :=
    [ .call "injectMutantViolation" (mutantArgs idx),
      .expect (((v invName).not).and ((v "invAll").not)) ]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.setModuleKind (.extension (ThoughtGraphAst.positiveSpec.vars.map QntVar.name)),
      QntSpec.addImports
        [{ spec := "import thought_graph_ast_ascent_cegar.* from \"./thought_graph_ast_ascent_cegar\"" }],
      QntSpec.addActions
        [ { name := "injectMutantViolation",
            params :=
              [ { name := "skewV", ty := .int }, { name := "leakV", ty := .int },
                { name := "staleV", ty := .int }, { name := "waveV", ty := .int },
                { name := "floorV", ty := .int }, { name := "foldV", ty := .int },
                { name := "convV", ty := .int }, { name := "dogmV", ty := .int },
                { name := "ascendV", ty := .int }, { name := "capV", ty := .int },
                { name := "packV", ty := .int }, { name := "specV", ty := .int },
                { name := "vsyncV", ty := .int }, { name := "fwhtV", ty := .int },
                { name := "byzV", ty := .int }, { name := "slashV", ty := .int },
                { name := "e2eOrchV", ty := .int }, { name := "e2eFenceV", ty := .int },
                { name := "cxlPhaseRnrV", ty := .int }, { name := "cxlReplayUafV", ty := .int } ],
            updates :=
              [ ("charOffsetSkewViolations", v "skewV"),
                ("oneHopLineageLeakViolations", v "leakV"),
                ("staleEpochResurrectionViolations", v "staleV"),
                ("overlappingWaveViolations", v "waveV"),
                ("floorOrIrreversibleViolations", v "floorV"),
                ("foldCstDivergenceViolations", v "foldV"),
                ("conv1dSeamLeakViolations", v "convV"),
                ("singleBarrierDogmaticCloseViolations", v "dogmV"),
                ("ascendJvcaOrSuper32Violations", v "ascendV"),
                ("crossModelCapsuleViolations", v "capV"),
                ("abPackstoreIntegrityViolations", v "packV"),
                ("speculativeBatchViolations", v "specV"),
                ("vsyncOrCowSlabViolations", v "vsyncV"),
                ("fwhtPoolOrAutonomyViolations", v "fwhtV"),
                ("byzantinePoisonOrVoteLeakViolations", v "byzV"),
                ("crossSiliconFalseSlashOrDdosViolations", v "slashV"),
                ("e2eOrchestratorOrLookaheadViolations", v "e2eOrchV"),
                ("e2eLifecycleFenceOrAutonomyViolations", v "e2eFenceV"),
                ("cxlRdmaTornPhaseOrRnrOverrunViolations", v "cxlPhaseRnrV"),
                ("cxlRdmaReplayBurnOrPostCloseUafViolations", v "cxlReplayUafV") ],
            includeInStep := false } ],
      QntSpec.addRuns
        [ { name := "positiveTwoWaveUtf8CulpritConeWyFoldAndL0GraduationTest",
            steps :=
              [ .call "stepScheduleMconeWaveAndTernaryWyFold" [.bool false, .bool false, .bool false, .bool true, .int 180, .int 12],
                .call "stepProjectFoldGraphToAscent" [.int 48, .int 18, .bool true, .int 1, .int 90, .bool true, .bool true, .int 3],
                .call "stepExecuteCulpritConeCegarRepair" [.int 48, .int 18, .bool false, .bool true, .bool false],
                .call "stepProjectFoldGraphToAscent" [.int 48, .int 18, .bool true, .int 1, .int 42, .bool false, .bool true, .int 3],
                .call "stepProjectFoldGraphToAscent" [.int 48, .int 18, .bool true, .int 2, .int 42, .bool false, .bool false, .int 3],
                .call "stepProjectFoldGraphToAscent" [.int 48, .int 18, .bool true, .int 2, .int 42, .bool false, .bool true, .int 3],
                .expect (.conj
                  [ v "invAll", v "shortCircuitCertified", v "l0Graduated",
                    (v "reclaimedKvSlots").eq (.int 168), (v "lineageEpoch").eq (.int 2),
                    (v "rewindsUsed").eq (.int 1), (v "remainingCandidateHyps").eq (.int 3),
                    (v "preservedOrthogonalSolved").eq (.int 1) ]) ] },
          { name := "positiveBiDirectionalR0PreservesOrthogonalSuffixTest",
            steps :=
              [ .call "stepScheduleMconeWaveAndTernaryWyFold" [.bool false, .bool false, .bool false, .bool true, .int 200, .int 12],
                .call "stepExecuteCulpritConeCegarRepair" [.int 64, .int 24, .bool false, .bool false, .bool false],
                .expect (.conj
                  [ v "invAll", (v "preservedOrthogonalSolved").eq (.int 2),
                    (v "reclaimedKvSlots").eq (.int 188), (v "lineageEpoch").eq (.int 2) ]) ] },
          { name := "positiveAscendSuper32JvcaAndCrossModel4BTo26BCapsuleTest",
            steps :=
              [ .call "stepScheduleSuper32AndAscendUbCube" [.int 32, .int 152, .int 326, .int 267, .int 11, .int 28, .int 0],
                .expect ((v "invAll").and ((v "activeAscendIsland").eq (.int 0))),
                .call "stepScheduleSuper32AndAscendUbCube" [.int 48, .int 152, .int 334, .int 391, .int 11, .int 41, .int 0],
                .expect ((v "invAll").and ((v "activeAscendIsland").eq (.int 1))),
                .call "stepProjectFoldGraphToAscent" [.int 48, .int 18, .bool true, .int 1, .int 42, .bool false, .bool true, .int 3],
                .call "stepMountCrossModelLemmaCapsule" [.int 251, .int 256, .bool true, .int 1, .int 42, .int 18, .int 24],
                .expect ((v "invAll").and ((v "capsuleMountMode").eq (.int 1))),
                .call "stepMountCrossModelLemmaCapsule" [.int 220, .int 192, .bool true, .int 1, .int 42, .int 52, .int 24],
                .expect (.conj [v "invAll", v "shortCircuitCertified", v "l0Graduated", (v "capsuleMountMode").eq (.int 2)]) ] },
          { name := "positiveAbPackstoreFallbackAndCoalescedSpeculativeBatchTest",
            steps :=
              [ .call "stepHydrateAbPackstoreAndWarmL0" [.int 2, .bool false, .bool true, .bool true, .bool true],
                .expect (.conj [v "invAll", v "l0Graduated", (v "abPackstoreHydratedGen").eq (.int 1)]),
                .call "stepHydrateAbPackstoreAndWarmL0" [.int 3, .bool true, .bool true, .bool true, .bool true],
                .expect ((v "invAll").and ((v "abPackstoreHydratedGen").eq (.int 3))),
                .call "stepCoalesceSpeculativeVerifyBatch" [.int 3, .int 2, .int 1, .bool false],
                .expect (.conj [v "invAll", (v "speculativeVerifyWaves").eq (.int 1),
                  (v "activeAscendIsland").eq (.int 1), (v "capsuleMountMode").eq (.int 2),
                  (v "reclaimedKvSlots").eq (.int 800)]) ] },
          { name := "positiveVsync120HzTwoTierCowAndFwhtSharedPoolLifecycleTest",
            steps :=
              [ .call "stepVsyncFrameQuantumAndTwoTierCowSlice" [.int 1200, .int 2, .int 0, .int 36, .int 2, .int 256],
                .expect (.conj [v "invAll", (v "vsyncUiHeadroomUs").eq (.int 7133), (v "tier1SlcUsedKiB").eq (.int 23552)]),
                .call "stepProbeFwhtSharedCapsulePoolAndShrink" [.int 4, .bool true, .int 9],
                .expect (.conj [v "invAll", v "l0Graduated", (v "fwhtTrustRadius").eq (.int 8)]),
                .call "stepVsyncFrameQuantumAndTwoTierCowSlice" [.int 0, .int 0, .int 0, .int 0, .int 0, .int 0],
                .expect (.conj [v "invAll", (v "vsyncUiHeadroomUs").eq (.int 7233), (v "tier1SlcUsedKiB").eq (.int 15360)]) ] },
          { name := "positiveSuperByzantineCrossSiliconGossipCrdtAndEpochRevokeTest",
            steps :=
              [ .call "stepAdmitSuperByzantineCrossSiliconCapsule" [.int 9999, .int 25, .int 95, .int 24, .int 52, .bool true, .int 1],
                .expect ((v "invAll").and ((v "meshCrdtPopcount").eq (.int 0))),
                .call "stepAdmitSuperByzantineCrossSiliconCapsule" [.int 0, .int 25, .int 16, .int 24, .int 18, .bool true, .int 1],
                .expect (.conj [v "invAll", (v "meshCrdtPopcount").eq (.int 1), (v "capsuleMountMode").eq (.int 1)]),
                .call "stepAdmitSuperByzantineCrossSiliconCapsule" [.int 0, .int 25, .int 12, .int 24, .int 52, .bool true, .int 1],
                .expect (.conj [v "invAll", v "l0Graduated", (v "meshCrdtPopcount").eq (.int 2), (v "capsuleMountMode").eq (.int 2)]),
                .call "stepCrdtGossipJoinAndEpochConeRevoke" [.int 1, .int 5, .bool true],
                .expect (.conj [v "invAll", (v "meshRevocationEpoch").eq (.int 2), (v "meshCrdtPopcount").eq (.int 2)]) ] },
          { name := "positiveUnifiedFourTierDecodeEngineClusterLifecycleTest",
            steps :=
              [ .call "stepUnifiedFourTierOrchestratorTurn" [.int 132, .int 4, .int 420, .bool false, .bool true, .int 1],
                .call "stepHydrateAbPackstoreAndWarmL0" [.int 2, .bool false, .bool true, .bool true, .bool true],
                .call "stepAdmitSuperByzantineCrossSiliconCapsule" [.int 9999, .int 25, .int 14, .int 24, .int 52, .bool true, .int 1],
                .call "stepCoalesceSpeculativeVerifyBatch" [.int 3, .int 3, .int 1, .bool false],
                .call "stepUnifiedFourTierOrchestratorTurn" [.int 20, .int 0, .int 420, .bool true, .bool true, .int 1],
                .call "stepCrdtGossipJoinAndEpochConeRevoke" [.int 1, .int 4, .bool true],
                .expect (.conj
                  [ v "invAll", v "shortCircuitCertified", v "l0Graduated",
                    (v "e2eOracleCommittedPos").eq (.int 20), (v "e2eSpinTokensExcised").eq (.int 840),
                    (v "abPackstoreHydratedGen").eq (.int 1), (v "speculativeVerifyWaves").eq (.int 1),
                    (v "meshRevocationEpoch").eq (.int 2) ]) ] },
          { name := "positiveZeroCopyCxlRdma376BRingCreditReplayAndQuiescentCloseTest",
            steps :=
              [ .call "stepCxlRdmaZeroCopyRingPublishConsumeOrClose" [.bool true, .bool false, .bool true, .bool false],
                .expect (.conj [v "invAll", v "l0Graduated", (v "cxlRdmaInFlightSlots").eq (.int 0), (v "cxlRdmaRqCreditsLeft").eq (.int 64)]),
                .call "stepCxlRdmaZeroCopyRingPublishConsumeOrClose" [.bool true, .bool true, .bool true, .bool false],
                .call "stepCxlRdmaZeroCopyRingPublishConsumeOrClose" [.bool false, .bool false, .bool true, .bool false],
                .call "stepCxlRdmaZeroCopyRingPublishConsumeOrClose" [.bool true, .bool false, .bool true, .bool true],
                .call "stepCxlRdmaZeroCopyRingPublishConsumeOrClose" [.bool true, .bool false, .bool true, .bool false],
                .expect (.conj [v "invAll", v "cxlRdmaRingClosed", (v "cxlRdmaInFlightSlots").eq (.int 0), (v "cxlRdmaRqCreditsLeft").eq (.int 64)]) ] },
          mkMutantRun "mutant01CharOffsetUtf8SpanSkewCaughtTest" 0 "invUtf8ByteExactSpanConservation",
          mkMutantRun "mutant02OneHopDiamondLineageLeakCaughtTest" 1 "invTransitiveDagLineageSuffixIsolation",
          mkMutantRun "mutant03StaleEpochCulpritResurrectionCaughtTest" 2 "invEpochFencedStaleCulpritNonResurrection",
          mkMutantRun "mutant04OverlappingMconeWaveCaughtTest" 3 "invUnifiedIrreversibleFloorAndDisjointWaveSafe",
          mkMutantRun "mutant05CulpritRewindBelowUnifiedFloorCaughtTest" 4 "invUnifiedIrreversibleFloorAndDisjointWaveSafe",
          mkMutantRun "mutant06FoldGraphKeywordCaptureDriftCaughtTest" 5 "invFoldGraphZeroCstMatchesCstSpans",
          mkMutantRun "mutant07GdnOnlyWyFoldConv1dSeamShockCaughtTest" 6 "invTernaryWyFoldZeroConvLeakAndDoubleBarrierGate",
          mkMutantRun "mutant08SingleBarrierDogmaticThinkCloseCaughtTest" 7 "invTernaryWyFoldZeroConvLeakAndDoubleBarrierGate",
          mkMutantRun "mutant09Super32AntitheticFnOrPrematureCubeJouleWasteCaughtTest" 8 "invSuper32ZeroFnAndAscendPingPongJvcaPareto",
          mkMutantRun "mutant10OversizedOrTierCTieBypassCapsuleCaughtTest" 9 "invCrossModel2KbCapsuleAndTierCMarginFirewall",
          mkMutantRun "mutant11AbPackstoreTornWriteOrUnverifiedClosureCaughtTest" 10 "invAbPackstoreCrashAtomicFallbackAndFirewall",
          mkMutantRun "mutant12UncoalescedTieWavesOrTaintedDraftKvLeakCaughtTest" 11 "invCoalescedEpistemicSpeculativeBatchZeroTaint",
          mkMutantRun "mutant13VsyncBgStealsFgOrTier1SlcOverflowCaughtTest" 12 "invVsync120HzFrameBankAndTwoTierCowCap",
          mkMutantRun "mutant14FwhtTrustRadiusWidenOrIntentOpenSilentCommitCaughtTest" 13 "invFwhtSharedPoolMonotoneShrinkAndAutonomy",
          mkMutantRun "mutant15SybilMajorityVotePoisonOrStaleEpochJoinCaughtTest" 14 "invSuperByzantineZeroVotePoisonAndAntiDos500Us",
          mkMutantRun "mutant16HonestCrossSiliconFp16FalseSlashOrVerifyDdosCaughtTest" 15 "invCrossSiliconZeroFalseSlashAndEpochFencedCrdt",
          mkMutantRun "mutant17SpeculativeLookaheadMutatesSpanOracleOrLeaksSpinCaughtTest" 16 "invUnifiedFourTierPureLookaheadAndSpinExcision",
          mkMutantRun "mutant18E2eAutonomyBypassOrUncoupledRevocationFenceCaughtTest" 17 "invE2eAutonomyFirewallAndCoupledEpochConeFence",
          mkMutantRun "mutant19CxlRdmaTornPhaseOrUncreditedRnrOverrunCaughtTest" 18 "invCxlRdmaZeroCopy376BPhaseFenceAndZeroRnrOverrun",
          mkMutantRun "mutant20CxlRdmaReplayBurnBypassOrPostCloseUafCaughtTest" 19 "invCxlRdmaReplayBurnFirewallAndQuiescentZeroUaf" ] ]
    (QntSpec.empty "thought_graph_ast_ascent_cegar_adversarial")

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/thought-graph-ast-ascent-cegar/thought_graph_ast_ascent_cegar_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ThoughtGraphAstAdversarialSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (`.extension` SSOT auto-framed adversarial suite).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := adversarialSpec

end Kontinuum.QuintProjection.ThoughtGraphAstAdversarial
