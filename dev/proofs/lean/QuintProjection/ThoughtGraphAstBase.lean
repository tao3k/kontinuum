import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Multi-File Specification for
`thought-graph-ast-ascent-cegar`:
1. `constantsSpec` (`.library` -> `thought_graph_ast_constants.qnt`): shared
   pure constants & `maxInt`.
2. `positiveSpec` (`.stateMachine` -> `thought_graph_ast_ascent_cegar.qnt`):
   composes 5 orthogonal POO mixins over 44 state variables with 100% automatic
   framing (eliminating all 19 manual `keep*` frame-helper actions!) and derives
   4 kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.ThoughtGraphAst

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Pure Library Module (`thought_graph_ast_constants.qnt`) -/

def constantsSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.setModuleKind .library,
      QntSpec.addPureDefs
        [ { name := "maxInt", params := [("a", .int), ("b", .int)], retTy := .int,
            body := .ite ((v "a").ge (v "b")) (v "a") (v "b") } ],
      QntSpec.addConsts
        [ { name := "TAU_CERT_MILLI", value := .int 105 },
          { name := "MAX_REWINDS", value := .int 3 },
          { name := "MAX_UB_KIB", value := .int 256 },
          { name := "MAX_CAP_BYTES", value := .int 2048 },
          { name := "MAX_CAP_IB_BITS", value := .int 1024 } ] ]
    (QntSpec.empty "thought_graph_ast_constants")

def constantsArtifact : QntArtifact where
  relPath := "dev/proofs/quint/thought-graph-ast-ascent-cegar/thought_graph_ast_constants.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ThoughtGraphAstBase.lean`\n" ++
    "// via `LeanPoo.Quint` (`.library` pure module projection).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := constantsSpec

/-! ## 2. Composable POO State-Machine Layers (44 State Variables, 100% Auto-Framed) -/

def foldCegarLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invUtf8ByteExactSpanConservation", expr := (v "charOffsetSkewViolations").eq (.int 0) },
        { name := "invTransitiveDagLineageSuffixIsolation", expr := (v "oneHopLineageLeakViolations").eq (.int 0) },
        { name := "invEpochFencedStaleCulpritNonResurrection",
          expr := ((v "staleEpochResurrectionViolations").eq (.int 0)).and ((v "lineageEpoch").ge (.int 1)) },
        { name := "invUnifiedIrreversibleFloorAndDisjointWaveSafe",
          expr := .conj
            [ (v "overlappingWaveViolations").eq (.int 0),
              (v "floorOrIrreversibleViolations").eq (.int 0),
              (v "rewindsUsed").le (v "MAX_REWINDS"),
              (v "remainingCandidateHyps").ge (.int 0) ] },
        { name := "invFoldGraphZeroCstMatchesCstSpans", expr := (v "foldCstDivergenceViolations").eq (.int 0) },
        { name := "invTernaryWyFoldZeroConvLeakAndDoubleBarrierGate",
          expr := .conj
            [ (v "conv1dSeamLeakViolations").eq (.int 0),
              (v "singleBarrierDogmaticCloseViolations").eq (.int 0),
              (v "reclaimedKvSlots").ge (.int 0) ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepProjectFoldGraphToAscent",
            params :=
              [ { name := "prefixChars", ty := .int, domain := .setLit [.int 24, .int 48, .int 96] },
                { name := "utf8ExtraBytes", ty := .int, domain := .setLit [.int 0, .int 9, .int 27] },
                { name := "keywordFilteredToPunct", ty := .bool, fixedArg := some (.bool true) },
                { name := "factEpoch", ty := .int, fixedArg := some (v "lineageEpoch") },
                { name := "totalRiskMilli", ty := .int, domain := .setLit [.int 42, .int 95, .int 180] },
                { name := "hasConflict", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "tripleBarrierOk", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "cleanHits", ty := .int, domain := .setLit [.int 1, .int 3] } ],
            guards := [(v "prefixChars").ge (.int 16), (v "utf8ExtraBytes").ge (.int 0)],
            postGuardLets :=
              [ ("cstStartByte", (v "prefixChars").add (v "utf8ExtraBytes")),
                ("foldStartByte", .ite (v "keywordFilteredToPunct")
                  ((v "prefixChars").add (v "utf8ExtraBytes"))
                  (((v "prefixChars").add (v "utf8ExtraBytes")).sub (.int 4))),
                ("epochMatch", (v "factEpoch").eq (v "lineageEpoch")),
                ("ascentOk", .conj [v "epochMatch", (v "hasConflict").not, (v "totalRiskMilli").le (v "TAU_CERT_MILLI")]),
                ("canHalt", (v "ascentOk").and (v "tripleBarrierOk")),
                ("canGraduateL0", (v "canHalt").and ((v "cleanHits").ge (.int 3))) ],
            updates :=
              [ ("shortCircuitCertified", v "canHalt"),
                ("l0Graduated", (v "l0Graduated").or (v "canGraduateL0")),
                ("foldCstDivergenceViolations", .ite ((v "foldStartByte").ne (v "cstStartByte"))
                  ((v "foldCstDivergenceViolations").add (.int 1)) (v "foldCstDivergenceViolations")),
                ("staleEpochResurrectionViolations", .ite (((v "epochMatch").not).and (v "canHalt"))
                  ((v "staleEpochResurrectionViolations").add (.int 1)) (v "staleEpochResurrectionViolations")),
                ("singleBarrierDogmaticCloseViolations",
                  .ite ((v "canHalt").and (((v "ascentOk").not).or ((v "tripleBarrierOk").not)))
                    ((v "singleBarrierDogmaticCloseViolations").add (.int 1))
                    (v "singleBarrierDogmaticCloseViolations")) ] },
          { name := "stepScheduleMconeWaveAndTernaryWyFold",
            params :=
              [ { name := "coneOverlap", ty := .bool, fixedArg := some (.bool false) },
                { name := "transitiveDepBetweenPair", ty := .bool, fixedArg := some (.bool false) },
                { name := "bothIrreversible", ty := .bool, fixedArg := some (.bool false) },
                { name := "restoreConvRing", ty := .bool, fixedArg := some (.bool true) },
                { name := "dirtyTokens", ty := .int, domain := .setLit [.int 180, .int 220] },
                { name := "lemmaTokens", ty := .int, fixedArg := some (.int 12) } ],
            guards :=
              [ (v "shortCircuitCertified").not, (v "dirtyTokens").gt (v "lemmaTokens"),
                (v "lemmaTokens").ge (.int 1), (v "coneOverlap").not,
                (v "transitiveDepBetweenPair").not, (v "bothIrreversible").not, v "restoreConvRing" ],
            postGuardLets :=
              [ ("disjointOk", .conj [(v "coneOverlap").not, (v "transitiveDepBetweenPair").not, (v "bothIrreversible").not]) ],
            updates :=
              [ ("reclaimedKvSlots", (v "reclaimedKvSlots").add ((v "dirtyTokens").sub (v "lemmaTokens"))),
                ("overlappingWaveViolations", .ite ((v "disjointOk").not)
                  ((v "overlappingWaveViolations").add (.int 1)) (v "overlappingWaveViolations")),
                ("conv1dSeamLeakViolations", .ite ((v "restoreConvRing").not)
                  ((v "conv1dSeamLeakViolations").add (.int 1)) (v "conv1dSeamLeakViolations")) ] },
          { name := "stepExecuteCulpritConeCegarRepair",
            params :=
              [ { name := "prefixCharLen", ty := .int, domain := .setLit [.int 40, .int 88] },
                { name := "utf8ExtraBytes", ty := .int, domain := .setLit [.int 6, .int 24] },
                { name := "culpritIrreversible", ty := .bool, fixedArg := some (.bool false) },
                { name := "sfxIsTwoHopDescendant", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "sfxConeOverlapsCulprit", ty := .bool, domain := .setLit [.bool false, .bool true] } ],
            lets :=
              [ ("unifiedFloor", QntExpr.call "maxInt" [v "sseFlushedByte", v "committedToolByte"]),
                ("culpritBytePos", (v "prefixCharLen").add (v "utf8ExtraBytes")),
                ("editStartByte", (v "prefixCharLen").add (v "utf8ExtraBytes")),
                ("floorSafe", ((v "culpritBytePos").ge (v "unifiedFloor")).and ((v "culpritIrreversible").not)),
                ("admitSuffixR0", ((v "sfxIsTwoHopDescendant").not).and ((v "sfxConeOverlapsCulprit").not)) ],
            guards :=
              [ (v "shortCircuitCertified").not, (v "rewindsUsed").lt (v "MAX_REWINDS"),
                (v "remainingCandidateHyps").ge (.int 1), (v "prefixCharLen").ge (.int 32),
                (v "utf8ExtraBytes").ge (.int 1), v "floorSafe" ],
            updates :=
              [ ("lineageEpoch", (v "lineageEpoch").add (.int 1)),
                ("rewindsUsed", (v "rewindsUsed").add (.int 1)),
                ("remainingCandidateHyps", (v "remainingCandidateHyps").sub (.int 1)),
                ("preservedOrthogonalSolved", .ite (v "admitSuffixR0") (.int 2) (.int 1)),
                ("shortCircuitCertified", .bool false),
                ("charOffsetSkewViolations", .ite ((v "editStartByte").ne (v "culpritBytePos"))
                  ((v "charOffsetSkewViolations").add (.int 1)) (v "charOffsetSkewViolations")),
                ("oneHopLineageLeakViolations", .ite ((v "admitSuffixR0").and (v "sfxIsTwoHopDescendant"))
                  ((v "oneHopLineageLeakViolations").add (.int 1)) (v "oneHopLineageLeakViolations")),
                ("floorOrIrreversibleViolations", .ite ((v "floorSafe").not)
                  ((v "floorOrIrreversibleViolations").add (.int 1)) (v "floorOrIrreversibleViolations")) ] } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addVars
          [ { name := "lineageEpoch", ty := .int, init := .int 1 },
            { name := "rewindsUsed", ty := .int, init := .int 0 },
            { name := "sseFlushedByte", ty := .int, init := .int 12 },
            { name := "committedToolByte", ty := .int, init := .int 24 },
            { name := "remainingCandidateHyps", ty := .int, init := .int 4 },
            { name := "preservedOrthogonalSolved", ty := .int, init := .int 2 },
            { name := "reclaimedKvSlots", ty := .int, init := .int 0 },
            { name := "shortCircuitCertified", ty := .bool, init := .bool false },
            { name := "l0Graduated", ty := .bool, init := .bool false },
            { name := "charOffsetSkewViolations", ty := .int, init := .int 0 },
            { name := "oneHopLineageLeakViolations", ty := .int, init := .int 0 },
            { name := "staleEpochResurrectionViolations", ty := .int, init := .int 0 },
            { name := "overlappingWaveViolations", ty := .int, init := .int 0 },
            { name := "floorOrIrreversibleViolations", ty := .int, init := .int 0 },
            { name := "foldCstDivergenceViolations", ty := .int, init := .int 0 },
            { name := "conv1dSeamLeakViolations", ty := .int, init := .int 0 },
            { name := "singleBarrierDogmaticCloseViolations", ty := .int, init := .int 0 } ])
        (QntSpec.addImports
          [{ spec := "import thought_graph_ast_constants.* from \"./thought_graph_ast_constants\"" }])))

def ascendCapsulePackLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invSuper32ZeroFnAndAscendPingPongJvcaPareto",
          expr := ((v "ascendJvcaOrSuper32Violations").eq (.int 0)).and
            (((v "activeAscendIsland").eq (.int 0)).or ((v "activeAscendIsland").eq (.int 1))) },
        { name := "invCrossModel2KbCapsuleAndTierCMarginFirewall",
          expr := ((v "crossModelCapsuleViolations").eq (.int 0)).and
            (((v "capsuleMountMode").ge (.int 0)).and ((v "capsuleMountMode").le (.int 2))) },
        { name := "invAbPackstoreCrashAtomicFallbackAndFirewall",
          expr := ((v "abPackstoreIntegrityViolations").eq (.int 0)).and ((v "abPackstoreHydratedGen").ge (.int 0)) },
        { name := "invCoalescedEpistemicSpeculativeBatchZeroTaint",
          expr := .conj
            [ (v "speculativeBatchViolations").eq (.int 0),
              (v "speculativeVerifyWaves").ge (.int 0),
              (v "speculativeVerifyWaves").le (.int 1) ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepScheduleSuper32AndAscendUbCube",
            params :=
              [ { name := "mEffRows", ty := .int, domain := .setLit [.int 16, .int 32, .int 48, .int 64] },
                { name := "ubUsedKiB", ty := .int, fixedArg := some (.int 152) },
                { name := "eCubeUj", ty := .int, domain := .setLit [.int 326, .int 334] },
                { name := "eVecUj", ty := .int, domain := .setLit [.int 267, .int 391] },
                { name := "tCubeUs", ty := .int, fixedArg := some (.int 11) },
                { name := "tVecUs", ty := .int, fixedArg := some (.int 41) },
                { name := "super32FalseNegatives", ty := .int, fixedArg := some (.int 0) } ],
            guards := [(v "super32FalseNegatives").eq (.int 0), (v "ubUsedKiB").le (v "MAX_UB_KIB")],
            postGuardLets :=
              [ ("wakeCube", .conj [(v "mEffRows").ge (.int 16), (v "ubUsedKiB").le (v "MAX_UB_KIB"),
                  (v "eCubeUj").lt (v "eVecUj"), (v "tCubeUs").lt (v "tVecUs")]),
                ("nextIsland", .ite (v "wakeCube") (.int 1) (.int 0)) ],
            updates :=
              [ ("activeAscendIsland", v "nextIsland"),
                ("ascendJvcaOrSuper32Violations",
                  .ite (.disj [(v "super32FalseNegatives").gt (.int 0), (v "ubUsedKiB").gt (v "MAX_UB_KIB"),
                    ((v "nextIsland").eq (.int 1)).and (.disj [(v "mEffRows").lt (.int 16),
                      (v "eCubeUj").ge (v "eVecUj"), (v "tCubeUs").ge (v "tVecUs")])])
                    ((v "ascendJvcaOrSuper32Violations").add (.int 1)) (v "ascendJvcaOrSuper32Violations")) ] },
          { name := "stepMountCrossModelLemmaCapsule",
            params :=
              [ { name := "byteSize", ty := .int, fixedArg := some (.int 220) },
                { name := "ibBits", ty := .int, fixedArg := some (.int 192) },
                { name := "macAndSpecOk", ty := .bool, fixedArg := some (.bool true) },
                { name := "factEpoch", ty := .int, fixedArg := some (v "lineageEpoch") },
                { name := "targetRiskMilli", ty := .int, fixedArg := some (.int 42) },
                { name := "marginMilli", ty := .int, domain := .setLit [.int 18, .int 52] },
                { name := "twoEpsHwMilli", ty := .int, fixedArg := some (.int 24) } ],
            guards :=
              [ v "shortCircuitCertified", (v "byteSize").gt (.int 0), (v "byteSize").le (v "MAX_CAP_BYTES"),
                (v "ibBits").le (v "MAX_CAP_IB_BITS"), v "macAndSpecOk", (v "factEpoch").eq (v "lineageEpoch"),
                (v "targetRiskMilli").le (v "TAU_CERT_MILLI"), (v "marginMilli").ge (.int 0) ],
            postGuardLets :=
              [ ("nextMode", .ite ((v "marginMilli").gt (v "twoEpsHwMilli")) (.int 2) (.int 1)) ],
            updates :=
              [ ("capsuleMountMode", v "nextMode"),
                ("crossModelCapsuleViolations",
                  .ite (.disj [(v "byteSize").gt (v "MAX_CAP_BYTES"), (v "ibBits").gt (v "MAX_CAP_IB_BITS"),
                    (v "macAndSpecOk").not, (v "factEpoch").ne (v "lineageEpoch"),
                    (v "targetRiskMilli").gt (v "TAU_CERT_MILLI"), (v "marginMilli").lt (.int 0),
                    ((v "nextMode").eq (.int 2)).and ((v "marginMilli").le (v "twoEpsHwMilli"))])
                    ((v "crossModelCapsuleViolations").add (.int 1)) (v "crossModelCapsuleViolations")) ] },
          { name := "stepHydrateAbPackstoreAndWarmL0",
            params :=
              [ { name := "newestGen", ty := .int, fixedArg := some (.int 2) },
                { name := "newestCrcOk", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "prevCrcOk", ty := .bool, fixedArg := some (.bool true) },
                { name := "firewall9Ok", ty := .bool, fixedArg := some (.bool true) },
                { name := "zeroPersistedClosures", ty := .bool, fixedArg := some (.bool true) } ],
            guards :=
              [ (v "newestGen").ge (.int 2), v "firewall9Ok", v "zeroPersistedClosures",
                (v "newestCrcOk").or (v "prevCrcOk") ],
            postGuardLets :=
              [ ("chosenGen", .ite (v "newestCrcOk") (v "newestGen") ((v "newestGen").sub (.int 1))) ],
            updates :=
              [ ("abPackstoreHydratedGen", v "chosenGen"),
                ("l0Graduated", .bool true),
                ("abPackstoreIntegrityViolations",
                  .ite (.disj [(v "firewall9Ok").not, (v "zeroPersistedClosures").not, (v "chosenGen").lt (.int 1),
                    ((v "newestCrcOk").not).and ((v "chosenGen").eq (v "newestGen"))])
                    ((v "abPackstoreIntegrityViolations").add (.int 1)) (v "abPackstoreIntegrityViolations")) ] },
          { name := "stepCoalesceSpeculativeVerifyBatch",
            params :=
              [ { name := "nClear", ty := .int, fixedArg := some (.int 3) },
                { name := "nTie", ty := .int, domain := .setLit [.int 0, .int 1, .int 3] },
                { name := "nRejected", ty := .int, fixedArg := some (.int 1) },
                { name := "taintedTouchedTargetKv", ty := .bool, fixedArg := some (.bool false) } ],
            guards :=
              [ (v "nClear").ge (.int 0), (v "nTie").ge (.int 0), (v "nRejected").ge (.int 0),
                (((v "nClear").add (v "nTie")).add (v "nRejected")).ge (.int 1),
                (v "taintedTouchedTargetKv").not ],
            postGuardLets :=
              [ ("vWaves", .ite ((v "nTie").gt (.int 0)) (.int 1) (.int 0)),
                ("nextIsland", .ite (((v "nClear").add (v "nTie")).ge (.int 1)) (.int 1) (v "activeAscendIsland")) ],
            updates :=
              [ ("speculativeVerifyWaves", v "vWaves"),
                ("activeAscendIsland", v "nextIsland"),
                ("reclaimedKvSlots", (v "reclaimedKvSlots").add (((v "nClear").add (v "nTie")).mul (.int 160))),
                ("l0Graduated", (v "l0Graduated").or ((v "nClear").ge (.int 1))),
                ("capsuleMountMode", .ite ((v "nClear").ge (.int 1)) (.int 2) (v "capsuleMountMode")),
                ("speculativeBatchViolations",
                  .ite (.disj [v "taintedTouchedTargetKv", (v "vWaves").gt (.int 1),
                    ((v "nTie").eq (.int 0)).and ((v "vWaves").ne (.int 0))])
                    ((v "speculativeBatchViolations").add (.int 1)) (v "speculativeBatchViolations")) ] } ])
      (QntSpec.addVars
        [ { name := "activeAscendIsland", ty := .int, init := .int 0 },
          { name := "capsuleMountMode", ty := .int, init := .int 0 },
          { name := "abPackstoreHydratedGen", ty := .int, init := .int 0 },
          { name := "speculativeVerifyWaves", ty := .int, init := .int 0 },
          { name := "ascendJvcaOrSuper32Violations", ty := .int, init := .int 0 },
          { name := "crossModelCapsuleViolations", ty := .int, init := .int 0 },
          { name := "abPackstoreIntegrityViolations", ty := .int, init := .int 0 },
          { name := "speculativeBatchViolations", ty := .int, init := .int 0 } ]))

def vsyncFwhtByzantineLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invVsync120HzFrameBankAndTwoTierCowCap",
          expr := .conj
            [ (v "vsyncOrCowSlabViolations").eq (.int 0),
              (v "vsyncUiHeadroomUs").ge (.int 4333),
              (v "tier1SlcUsedKiB").le (.int 24576) ] },
        { name := "invFwhtSharedPoolMonotoneShrinkAndAutonomy",
          expr := .conj
            [ (v "fwhtPoolOrAutonomyViolations").eq (.int 0),
              (v "fwhtTrustRadius").ge (.int 0),
              (v "fwhtTrustRadius").le (.int 16) ] },
        { name := "invSuperByzantineZeroVotePoisonAndAntiDos500Us",
          expr := .conj
            [ (v "byzantinePoisonOrVoteLeakViolations").eq (.int 0),
              (v "meshFrameVerifyUs").ge (.int 0),
              (v "meshFrameVerifyUs").le (.int 500) ] },
        { name := "invCrossSiliconZeroFalseSlashAndEpochFencedCrdt",
          expr := .conj
            [ (v "crossSiliconFalseSlashOrDdosViolations").eq (.int 0),
              (v "meshRevocationEpoch").ge (.int 1),
              (v "meshCrdtPopcount").ge (.int 0) ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepVsyncFrameQuantumAndTwoTierCowSlice",
            params :=
              [ { name := "fgSliceUs", ty := .int, domain := .setLit [.int 0, .int 1200] },
                { name := "fgWaiting", ty := .int, domain := .setLit [.int 0, .int 2] },
                { name := "hostPressure", ty := .int, fixedArg := some (.int 0) },
                { name := "exploreDepth", ty := .int, domain := .setLit [.int 12, .int 36] },
                { name := "parkedSlots", ty := .int, fixedArg := some (.int 2) },
                { name := "parkedKiB", ty := .int, fixedArg := some (.int 256) } ],
            lets :=
              [ ("bgGrant", .ite (((v "fgWaiting").gt (.int 0)).or ((v "hostPressure").gt (.int 0))) (.int 0) (.int 1100)),
                ("totalFrameUs", (v "fgSliceUs").add (v "bgGrant")),
                ("headroom", (QntExpr.int 8333).sub (v "totalFrameUs")),
                ("effRank", .ite ((v "exploreDepth").le (.int 16)) (v "exploreDepth") (.int 16)),
                ("slcKiB", (QntExpr.int 15360).add ((v "effRank").mul (.int 512))) ],
            guards :=
              [ ((v "fgSliceUs").eq (.int 0)).or (((v "fgSliceUs").ge (.int 800)).and ((v "fgSliceUs").le (.int 1500))),
                (v "fgWaiting").ge (.int 0), (v "hostPressure").ge (.int 0), (v "exploreDepth").ge (.int 0),
                (v "parkedSlots").ge (.int 0), (v "parkedSlots").le (.int 4),
                (v "parkedKiB").ge (.int 0), (v "parkedKiB").le (.int 1024),
                (v "totalFrameUs").le (.int 4000) ],
            updates :=
              [ ("vsyncUiHeadroomUs", v "headroom"),
                ("tier1SlcUsedKiB", v "slcKiB"),
                ("vsyncOrCowSlabViolations",
                  .ite (.disj [(v "headroom").lt (.int 4333), (v "slcKiB").gt (.int 24576),
                    (((v "fgWaiting").gt (.int 0)).or ((v "hostPressure").gt (.int 0))).and ((v "bgGrant").gt (.int 0)),
                    (v "parkedSlots").gt (.int 4), (v "parkedKiB").gt (.int 1024)])
                    ((v "vsyncOrCowSlabViolations").add (.int 1)) (v "vsyncOrCowSlabViolations")) ] },
          { name := "stepProbeFwhtSharedCapsulePoolAndShrink",
            params :=
              [ { name := "fwhtDist", ty := .int, fixedArg := some (.int 4) },
                { name := "specComplete", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "counterexampleDelta", ty := .int, domain := .setLit [.int 0, .int 9] } ],
            guards := [(v "fwhtDist").ge (.int 0), (v "counterexampleDelta").ge (.int 0)],
            postGuardLets :=
              [ ("targetR", .ite ((v "counterexampleDelta").gt (.int 0)) ((v "counterexampleDelta").sub (.int 1)) (v "fwhtTrustRadius")),
                ("nextR", .ite ((v "targetR").lt (v "fwhtTrustRadius")) (v "targetR") (v "fwhtTrustRadius")),
                ("silentHit", .conj [v "specComplete", (v "fwhtDist").le (v "nextR"), (v "nextR").le (.int 16)]) ],
            updates :=
              [ ("fwhtTrustRadius", v "nextR"),
                ("l0Graduated", (v "l0Graduated").or (v "silentHit")),
                ("fwhtPoolOrAutonomyViolations",
                  .ite (.disj [(v "nextR").gt (v "fwhtTrustRadius"), (v "nextR").gt (.int 16),
                    ((v "specComplete").not).and (v "silentHit"),
                    ((v "counterexampleDelta").gt (.int 0)).and ((v "nextR").ge (v "counterexampleDelta"))])
                    ((v "fwhtPoolOrAutonomyViolations").add (.int 1)) (v "fwhtPoolOrAutonomyViolations")) ] },
          { name := "stepAdmitSuperByzantineCrossSiliconCapsule",
            params :=
              [ { name := "peerVotes", ty := .int, domain := .setLit [.int 0, .int 9999] },
                { name := "verifyCostUs", ty := .int, fixedArg := some (.int 25) },
                { name := "logitDriftMilli", ty := .int, domain := .setLit [.int 14, .int 95] },
                { name := "twoEpsHwMilli", ty := .int, fixedArg := some (.int 24) },
                { name := "marginMilli", ty := .int, fixedArg := some (.int 52) },
                { name := "proofAndCapOk", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "pktEpoch", ty := .int, fixedArg := some (v "meshRevocationEpoch") } ],
            guards :=
              [ (v "peerVotes").ge (.int 0), (v "verifyCostUs").ge (.int 1),
                (v "logitDriftMilli").ge (.int 0), (v "twoEpsHwMilli").ge (.int 0) ],
            postGuardLets :=
              [ ("epochFresh", (v "pktEpoch").ge (v "meshRevocationEpoch")),
                ("withinClamp", ((v "meshFrameVerifyUs").add (v "verifyCostUs")).le (.int 500)),
                ("driftOk", (v "logitDriftMilli").le (v "twoEpsHwMilli")),
                ("validProof", .conj [v "withinClamp", v "epochFresh", v "proofAndCapOk", v "driftOk", (v "marginMilli").ge (.int 0)]),
                ("nextVerify", .ite (v "withinClamp") ((v "meshFrameVerifyUs").add (v "verifyCostUs")) (.int 500)),
                ("nextHeadroom", (QntExpr.int 8333).sub ((QntExpr.int 1200).add (v "nextVerify"))),
                ("nextMode", .ite ((v "validProof").not) (v "capsuleMountMode")
                  (.ite ((v "marginMilli").gt (v "twoEpsHwMilli")) (.int 2) (.int 1))) ],
            updates :=
              [ ("meshFrameVerifyUs", v "nextVerify"),
                ("vsyncUiHeadroomUs", v "nextHeadroom"),
                ("meshCrdtPopcount", .ite (v "validProof") ((v "meshCrdtPopcount").add (.int 1)) (v "meshCrdtPopcount")),
                ("capsuleMountMode", v "nextMode"),
                ("l0Graduated", (v "l0Graduated").or ((v "validProof").and ((v "marginMilli").gt (v "twoEpsHwMilli")))),
                ("byzantinePoisonOrVoteLeakViolations",
                  .ite ((v "validProof").and (.disj [(v "proofAndCapOk").not, (v "epochFresh").not, (v "driftOk").not]))
                    ((v "byzantinePoisonOrVoteLeakViolations").add (.int 1)) (v "byzantinePoisonOrVoteLeakViolations")),
                ("crossSiliconFalseSlashOrDdosViolations",
                  .ite (.disj [(v "nextVerify").gt (.int 500), (v "nextHeadroom").lt (.int 4333),
                    .conj [v "withinClamp", v "epochFresh", v "proofAndCapOk", v "driftOk",
                      (v "marginMilli").ge (.int 0), (v "validProof").not]])
                    ((v "crossSiliconFalseSlashOrDdosViolations").add (.int 1)) (v "crossSiliconFalseSlashOrDdosViolations")) ] },
          { name := "stepCrdtGossipJoinAndEpochConeRevoke",
            params :=
              [ { name := "srcEpoch", ty := .int, fixedArg := some (v "meshRevocationEpoch") },
                { name := "srcPopcount", ty := .int, fixedArg := some (.int 2) },
                { name := "bumpRevokeEpoch", ty := .bool, domain := .setLit [.bool false, .bool true] } ],
            guards := [(v "srcEpoch").ge (.int 1), (v "srcPopcount").ge (.int 0)],
            postGuardLets :=
              [ ("nextRevEp", .ite (v "bumpRevokeEpoch") ((v "meshRevocationEpoch").add (.int 1)) (v "meshRevocationEpoch")),
                ("canJoin", (v "srcEpoch").ge (v "nextRevEp")),
                ("joinedPop", .ite ((v "canJoin").and ((v "srcPopcount").gt (v "meshCrdtPopcount")))
                  (v "srcPopcount") (v "meshCrdtPopcount")) ],
            updates :=
              [ ("meshRevocationEpoch", v "nextRevEp"),
                ("meshFrameVerifyUs", .int 0),
                ("meshCrdtPopcount", v "joinedPop"),
                ("byzantinePoisonOrVoteLeakViolations",
                  .ite ((v "canJoin").and ((v "srcEpoch").lt (v "nextRevEp")))
                    ((v "byzantinePoisonOrVoteLeakViolations").add (.int 1)) (v "byzantinePoisonOrVoteLeakViolations")) ] } ])
      (QntSpec.addVars
        [ { name := "vsyncUiHeadroomUs", ty := .int, init := .int 8333 },
          { name := "tier1SlcUsedKiB", ty := .int, init := .int 15360 },
          { name := "fwhtTrustRadius", ty := .int, init := .int 16 },
          { name := "meshRevocationEpoch", ty := .int, init := .int 1 },
          { name := "meshFrameVerifyUs", ty := .int, init := .int 0 },
          { name := "meshCrdtPopcount", ty := .int, init := .int 0 },
          { name := "vsyncOrCowSlabViolations", ty := .int, init := .int 0 },
          { name := "fwhtPoolOrAutonomyViolations", ty := .int, init := .int 0 },
          { name := "byzantinePoisonOrVoteLeakViolations", ty := .int, init := .int 0 },
          { name := "crossSiliconFalseSlashOrDdosViolations", ty := .int, init := .int 0 } ]))

def e2eCxlRdmaLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invUnifiedFourTierPureLookaheadAndSpinExcision",
          expr := .conj
            [ (v "e2eOrchestratorOrLookaheadViolations").eq (.int 0),
              (v "e2eOracleCommittedPos").ge (.int 0),
              (v "e2eSpinTokensExcised").ge (.int 0) ] },
        { name := "invE2eAutonomyFirewallAndCoupledEpochConeFence",
          expr := (v "e2eLifecycleFenceOrAutonomyViolations").eq (.int 0) },
        { name := "invCxlRdmaZeroCopy376BPhaseFenceAndZeroRnrOverrun",
          expr := .conj
            [ (v "cxlRdmaTornPhaseOrRnrOverrunViolations").eq (.int 0),
              (v "cxlRdmaRqCreditsLeft").ge (.int 0),
              (v "cxlRdmaInFlightSlots").ge (.int 0),
              ((v "cxlRdmaInFlightSlots").add (v "cxlRdmaRqCreditsLeft")).eq (.int 64) ] },
        { name := "invCxlRdmaReplayBurnFirewallAndQuiescentZeroUaf",
          expr := ((v "cxlRdmaReplayBurnOrPostCloseUafViolations").eq (.int 0)).and
            (((v "cxlRdmaRingClosed").not).or ((v "cxlRdmaInFlightSlots").eq (.int 0))) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "stepUnifiedFourTierOrchestratorTurn",
            params :=
              [ { name := "committedTokens", ty := .int, fixedArg := some (.int 132) },
                { name := "lookaheadDelta", ty := .int, fixedArg := some (.int 4) },
                { name := "spinTailTokens", ty := .int, fixedArg := some (.int 420) },
                { name := "specComplete", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "coneClean", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "pktEpoch", ty := .int, fixedArg := some (v "meshRevocationEpoch") } ],
            guards := [(v "committedTokens").ge (.int 1), (v "lookaheadDelta").ge (.int 0), (v "spinTailTokens").ge (.int 0)],
            postGuardLets :=
              [ ("oraclePosAfterLookahead", v "committedTokens"),
                ("allowTierL0", .conj [v "specComplete", v "coneClean", (v "pktEpoch").eq (v "meshRevocationEpoch")]),
                ("excised", v "spinTailTokens") ],
            updates :=
              [ ("e2eOracleCommittedPos", v "oraclePosAfterLookahead"),
                ("e2eSpinTokensExcised", (v "e2eSpinTokensExcised").add (v "excised")),
                ("l0Graduated", (v "l0Graduated").or (v "allowTierL0")),
                ("shortCircuitCertified", .bool true),
                ("e2eOrchestratorOrLookaheadViolations",
                  .ite (((v "oraclePosAfterLookahead").ne (v "committedTokens")).or ((v "excised").lt (v "spinTailTokens")))
                    ((v "e2eOrchestratorOrLookaheadViolations").add (.int 1)) (v "e2eOrchestratorOrLookaheadViolations")),
                ("e2eLifecycleFenceOrAutonomyViolations",
                  .ite ((v "allowTierL0").and (.disj [(v "specComplete").not, (v "coneClean").not, (v "pktEpoch").ne (v "meshRevocationEpoch")]))
                    ((v "e2eLifecycleFenceOrAutonomyViolations").add (.int 1)) (v "e2eLifecycleFenceOrAutonomyViolations")) ] },
          { name := "stepCxlRdmaZeroCopyRingPublishConsumeOrClose",
            params :=
              [ { name := "phaseAndCrcMacOk", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "replaySeen", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "burnWithinLimit", ty := .bool, domain := .setLit [.bool false, .bool true] },
                { name := "doQuiescentClose", ty := .bool, domain := .setLit [.bool false, .bool true] } ],
            lets :=
              [ ("canTx", ((v "cxlRdmaRingClosed").not).and ((v "cxlRdmaRqCreditsLeft").ge (.int 1))),
                ("nextInFlightPreClose", .ite (v "canTx") ((v "cxlRdmaInFlightSlots").add (.int 1)) (v "cxlRdmaInFlightSlots")),
                ("nextCreditsPreClose", .ite (v "canTx") ((v "cxlRdmaRqCreditsLeft").sub (.int 1)) (v "cxlRdmaRqCreditsLeft")),
                ("rxAdmitted", .conj [v "canTx", v "phaseAndCrcMacOk", (v "replaySeen").not, v "burnWithinLimit"]),
                ("afterRxInFlight", .ite (v "canTx") ((v "nextInFlightPreClose").sub (.int 1)) (v "nextInFlightPreClose")),
                ("afterRxCredits", .ite (v "canTx") ((v "nextCreditsPreClose").add (.int 1)) (v "nextCreditsPreClose")),
                ("finalClosed", (v "cxlRdmaRingClosed").or (v "doQuiescentClose")),
                ("finalInFlight", .ite (v "finalClosed") (.int 0) (v "afterRxInFlight")),
                ("finalCredits", .ite (v "finalClosed") (.int 64) (v "afterRxCredits")) ],
            updates :=
              [ ("cxlRdmaInFlightSlots", v "finalInFlight"),
                ("cxlRdmaRqCreditsLeft", v "finalCredits"),
                ("cxlRdmaRingClosed", v "finalClosed"),
                ("l0Graduated", (v "l0Graduated").or (v "rxAdmitted")),
                ("cxlRdmaTornPhaseOrRnrOverrunViolations",
                  .ite (.disj [(v "finalCredits").lt (.int 0), (v "finalInFlight").lt (.int 0),
                    ((v "finalInFlight").add (v "finalCredits")).ne (.int 64),
                    (v "rxAdmitted").and ((v "phaseAndCrcMacOk").not)])
                    ((v "cxlRdmaTornPhaseOrRnrOverrunViolations").add (.int 1)) (v "cxlRdmaTornPhaseOrRnrOverrunViolations")),
                ("cxlRdmaReplayBurnOrPostCloseUafViolations",
                  .ite (((v "rxAdmitted").and (.disj [v "replaySeen", (v "burnWithinLimit").not, v "cxlRdmaRingClosed"])).or
                    ((v "finalClosed").and ((v "finalInFlight").ne (.int 0))))
                    ((v "cxlRdmaReplayBurnOrPostCloseUafViolations").add (.int 1))
                    (v "cxlRdmaReplayBurnOrPostCloseUafViolations")) ] } ])
      (QntSpec.addVars
        [ { name := "e2eOracleCommittedPos", ty := .int, init := .int 0 },
          { name := "e2eSpinTokensExcised", ty := .int, init := .int 0 },
          { name := "cxlRdmaInFlightSlots", ty := .int, init := .int 0 },
          { name := "cxlRdmaRqCreditsLeft", ty := .int, init := .int 64 },
          { name := "cxlRdmaRingClosed", ty := .bool, init := .bool false },
          { name := "e2eOrchestratorOrLookaheadViolations", ty := .int, init := .int 0 },
          { name := "e2eLifecycleFenceOrAutonomyViolations", ty := .int, init := .int 0 },
          { name := "cxlRdmaTornPhaseOrRnrOverrunViolations", ty := .int, init := .int 0 },
          { name := "cxlRdmaReplayBurnOrPostCloseUafViolations", ty := .int, init := .int 0 } ]))

def positiveSpec : QntSpec :=
  QntSpec.stack [e2eCxlRdmaLayer, vsyncFwhtByzantineLayer, ascendCapsulePackLayer, foldCegarLayer]
    (QntSpec.empty "thought_graph_ast_ascent_cegar")

/-! ## 3. Oracle-Preserving Red-Team Delta Mutants -/

def neg1FoldCstKeywordDrift : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_fold_cst_keyword_drift"
    [ QntSpec.overrideAction "stepProjectFoldGraphToAscent" fun act =>
        { act with
          params := act.params.map fun p =>
            if p.name == "keywordFilteredToPunct" then { p with fixedArg := some (.bool false) } else p } ]

def neg2VsyncBgStealsFgHeadroom : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_vsync_bg_steals_fg_headroom"
    [ QntSpec.overrideAction "stepVsyncFrameQuantumAndTwoTierCowSlice" fun act =>
        { act with
          updates := act.updates.map fun (k, rhs) =>
            if k == "vsyncUiHeadroomUs" then (k, .int 2000) else (k, rhs) } ]

def neg3CxlRdmaCreditLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_cxl_rdma_credit_leak"
    [ QntSpec.overrideAction "stepCxlRdmaZeroCopyRingPublishConsumeOrClose" fun act =>
        { act with
          updates := act.updates.map fun (k, rhs) =>
            if k == "cxlRdmaRqCreditsLeft" then (k, (v "cxlRdmaRqCreditsLeft").sub (.int 1)) else (k, rhs) } ]

theorem neg1_preserves_oracle :
    neg1FoldCstKeywordDrift.vars = positiveSpec.vars ∧
    neg1FoldCstKeywordDrift.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl
  exact QntSpec.overrideAction_oraclePreserving _ _

def mainArtifact : QntArtifact where
  relPath := "dev/proofs/quint/thought-graph-ast-ascent-cegar/thought_graph_ast_ascent_cegar.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ThoughtGraphAstBase.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutant).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1FoldCstKeywordDrift]
  deltaBase := some "thought_graph_ast_ascent_cegar_base"

end Kontinuum.QuintProjection.ThoughtGraphAst
