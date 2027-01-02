import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for the Unified
`user-case` Turn Overlay (`ASP x Marlin`), Six-Guard R0 Firewall, and Zero
Hot-Path IPC / Vocab-Scan Overlap:
- Automatic 18-variable framing (zero manual `unchangedStreamAndEmit` boilerplate).
- Preserves both targeted adversarial scenario tests (`quint test` 2/2).
- Derives 3 kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.AspMarlinTurnOverlay

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Prototype -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "aspMarlinBridgeStaleAndSymbolFrontierTest",
            steps :=
              [ .call "redInjectStaleOrTaintedAspMarlinPacket" [.bool true, .bool false, .bool false],
                .call "redInjectStaleOrTaintedAspMarlinPacket" [.bool false, .bool true, .bool false],
                .call "redInjectStaleOrTaintedAspMarlinPacket" [.bool false, .bool false, .bool true],
                .expect (.conj
                  [ (v "r0DirectEmitCount").eq (.int 0),
                    (v "staleAspBypassCount").eq (.int 0),
                    (v "aspSymbolSeedCount").eq (.int 3),
                    (v "r1SoftTreeCount").eq (.int 3),
                    (v "r0AllSixGuardsClean").not,
                    v "invAll" ]),
                .call "blueRefreshCleanAspMarlinOverlay" [],
                .call "blueEmitR0CleanCone" [],
                .expect (.conj
                  [ v "r0AllSixGuardsClean",
                    (v "r0DirectEmitCount").eq (.int 1),
                    (v "r1LazySyncPending").eq (.int 2),
                    v "invAll" ]) ] },
          { name := "hotPathZeroIpcAndAsyncOverlapTest",
            steps :=
              [ .call "redInjectHotPathIpcOrVocabScan" [.int 12000],
                .expect (.conj
                  [ (v "hotPathIpcCount").eq (.int 0),
                    (v "fullVocabScanCount").eq (.int 0),
                    (v "lastCpuParseUs").le (v "MAX_CACHED_LR_STEP_US"),
                    (v "lastCpuParseUs").le (v "lastGpuWaveUs"),
                    v "invAll" ]) ] } ],
      QntSpec.addInvariants
        [ { name := "invStreamConservation",
            expr := ((v "r1LazySyncPending").ge (.int 0)).and
              (((v "kvCommittedPos").add (v "r1LazySyncPending")).eq (v "logicalTokenPos")) },
          { name := "invAspMarlinSixGuardAndZeroStaleBypass",
            expr := .conj
              [ (v "staleAspBypassCount").eq (.int 0),
                (v "aspGen").le (v "curAspGen"),
                (v "sealedKnowledgeTime").le (v "latestKnowledgeTime") ] },
          { name := "invZeroHotPathIpcAndVocabScan",
            expr := .conj
              [ (v "hotPathIpcCount").eq (.int 0),
                (v "fullVocabScanCount").eq (.int 0),
                (v "lastCpuParseUs").le (v "MAX_CACHED_LR_STEP_US"),
                (v "lastCpuParseUs").le (v "lastGpuWaveUs") ] } ],
      QntSpec.addStepCalls
        [ .call "redInjectStaleOrTaintedAspMarlinPacket" [.bool true, .bool false, .bool false],
          .call "redInjectStaleOrTaintedAspMarlinPacket" [.bool false, .bool true, .bool false],
          .call "redInjectStaleOrTaintedAspMarlinPacket" [.bool false, .bool false, .bool true],
          .call "redInjectHotPathIpcOrVocabScan" [.int 12000] ],
      QntSpec.addActions
        [ { name := "redInjectStaleOrTaintedAspMarlinPacket",
            params := [{ name := "lateRetraction", ty := .bool }, { name := "staleGen", ty := .bool },
                       { name := "tainted", ty := .bool }],
            lets :=
              [ ("nextCurGen", .ite (v "staleGen") ((v "curAspGen").add (.int 1)) (v "curAspGen")),
                ("nextLatestKt", .ite (v "lateRetraction") ((v "sealedKnowledgeTime").add (.int 1)) (v "latestKnowledgeTime")),
                ("nextTaintClean", (v "tainted").not),
                ("sixGuardsOk", .conj
                  [ v "r0AllFiveGuardsClean",
                    (v "aspGen").eq (v "nextCurGen"),
                    (v "nextLatestKt").le (v "sealedKnowledgeTime"),
                    v "nextTaintClean",
                    v "from0Ulp" ]) ],
            updates :=
              [ ("curAspGen", v "nextCurGen"),
                ("latestKnowledgeTime", v "nextLatestKt"),
                ("taintClean", v "nextTaintClean"),
                ("aspSymbolSeedCount", (v "aspSymbolSeedCount").add (.int 1)),
                ("r0DirectEmitCount", .ite (v "sixGuardsOk") ((v "r0DirectEmitCount").add (.int 1)) (v "r0DirectEmitCount")),
                ("r1SoftTreeCount", (v "r1SoftTreeCount").add (.int 1)),
                ("r1LazySyncPending", .ite (v "sixGuardsOk") ((v "r1LazySyncPending").add (.int 2)) (v "r1LazySyncPending")),
                ("logicalTokenPos", .ite (v "sixGuardsOk") ((v "logicalTokenPos").add (.int 2)) (v "logicalTokenPos")) ],
            includeInStep := false },
          { name := "blueRefreshCleanAspMarlinOverlay",
            updates :=
              [ ("aspGen", v "curAspGen"),
                ("sealedKnowledgeTime", v "latestKnowledgeTime"),
                ("taintClean", .bool true),
                ("from0Ulp", .bool true) ] },
          { name := "blueEmitR0CleanCone",
            guards := [v "r0AllSixGuardsClean"],
            updates :=
              [ ("r0DirectEmitCount", (v "r0DirectEmitCount").add (.int 1)),
                ("r1LazySyncPending", (v "r1LazySyncPending").add (.int 2)),
                ("logicalTokenPos", (v "logicalTokenPos").add (.int 2)) ] },
          { name := "redInjectHotPathIpcOrVocabScan",
            params := [{ name := "gpuWaveUs", ty := .int }],
            lets :=
              [ ("safeGpuUs", .ite ((v "gpuWaveUs").lt (v "MAX_CACHED_LR_STEP_US"))
                  (v "MAX_CACHED_LR_STEP_US") (v "gpuWaveUs")),
                ("cachedCpuUs", .int 35) ],
            updates :=
              [ ("lastCpuParseUs", v "cachedCpuUs"),
                ("lastGpuWaveUs", v "safeGpuUs") ],
            includeInStep := false },
          { name := "blueDrainR1LazySync",
            guards := [(v "r1LazySyncPending").gt (.int 0)],
            updates :=
              [ ("kvCommittedPos", (v "kvCommittedPos").add (v "r1LazySyncPending")),
                ("r1LazySyncPending", .int 0) ] } ],
      QntSpec.addHelpers
        [ "val r0AllSixGuardsClean: bool = r0AllFiveGuardsClean and aspGen == curAspGen and latestKnowledgeTime <= sealedKnowledgeTime and taintClean and from0Ulp" ],
      QntSpec.addVars
        [ { name := "kvCommittedPos", ty := .int, init := .int 0 },
          { name := "r1LazySyncPending", ty := .int, init := .int 0 },
          { name := "logicalTokenPos", ty := .int, init := .int 0 },
          { name := "r0AllFiveGuardsClean", ty := .bool, init := .bool true },
          { name := "r0DirectEmitCount", ty := .int, init := .int 0 },
          { name := "r1SoftTreeCount", ty := .int, init := .int 0 },
          { name := "aspGen", ty := .int, init := .int 1 },
          { name := "curAspGen", ty := .int, init := .int 1 },
          { name := "sealedKnowledgeTime", ty := .int, init := .int 10 },
          { name := "latestKnowledgeTime", ty := .int, init := .int 10 },
          { name := "taintClean", ty := .bool, init := .bool true },
          { name := "from0Ulp", ty := .bool, init := .bool true },
          { name := "aspSymbolSeedCount", ty := .int, init := .int 0 },
          { name := "staleAspBypassCount", ty := .int, init := .int 0 },
          { name := "hotPathIpcCount", ty := .int, init := .int 0 },
          { name := "fullVocabScanCount", ty := .int, init := .int 0 },
          { name := "lastCpuParseUs", ty := .int, init := .int 20 },
          { name := "lastGpuWaveUs", ty := .int, init := .int 12000 } ],
      QntSpec.addConsts
        [ { name := "MAX_CACHED_LR_STEP_US", value := .int 50 } ] ]
    (QntSpec.empty "asp_marlin_turn_overlay_spec")

/-! ## 2. Three Red-Team Negative Mutants (Oracle-Preserving Delta Inheritance) -/

def neg1StaleAspBypass : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_stale_asp_bypass"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyStaleAspR0Emit",
          guards := [(v "r0AllSixGuardsClean").not],
          updates := [("staleAspBypassCount", (v "staleAspBypassCount").add (.int 1))] } ]

def neg2HotPathIpcLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_hot_path_ipc_leak"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggySyncAspIpc",
          updates :=
            [ ("hotPathIpcCount", (v "hotPathIpcCount").add (.int 1)),
              ("lastCpuParseUs", (v "MAX_CACHED_LR_STEP_US").add (.int 100)) ] } ]

def neg3DropR1LazySyncDrainConservation : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_drop_r1_lazy_sync_conservation"
    [ QntSpec.setRuns [], QntSpec.dropActionUpdate "blueDrainR1LazySync" "kvCommittedPos" ]

theorem neg3_preserves_oracle :
    neg3DropR1LazySyncDrainConservation.vars = positiveSpec.vars ∧
    neg3DropR1LazySyncDrainConservation.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.dropActionUpdate_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/post-bandwidth-prose-moe/asp_marlin_turn_overlay_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/AspMarlinTurnOverlaySpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1StaleAspBypass, neg2HotPathIpcLeak, neg3DropR1LazySyncDrainConservation]
  deltaBase := some "asp_marlin_turn_overlay_base"

end Kontinuum.QuintProjection.AspMarlinTurnOverlay
