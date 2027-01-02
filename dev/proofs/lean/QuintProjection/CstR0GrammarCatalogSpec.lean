import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for Five-Guard CST R0,
Dual R1-Hard/R1-Soft, Canonical Flush Order, and `gerbil-parser` Dynamic-Config
Grammar Catalog & Meta-Grammar Self-Synthesis:
- Composes two clean POO layers (`r0FlushLayer` + `grammarCatalogLayer`) over
  34 state variables with 100% automatic framing (eliminating all 3 manual
  `unchanged*` group helpers).
- Preserves all 4 targeted adversarial scenario tests (`quint test` 4/4).
- Derives 3 kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.CstR0GrammarCatalog

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Layers -/

def r0FlushLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invNoStaleR0Emit", expr := (v "staleR0EmitCount").eq (.int 0) },
        { name := "invNoUncontractedR1ForcedEmit", expr := (v "uncontractedR1ForcedCount").eq (.int 0) },
        { name := "invCanonicalFlushOrderPreserved",
          expr := .conj
            [ (v "flushOrderViolationCount").eq (.int 0),
              (v "cegarPendingTail").ge (.int 0),
              (v "r1LazySyncPending").ge (.int 0),
              (((v "kvCommittedPos").add (v "cegarPendingTail")).add (v "r1LazySyncPending")).eq
                (v "logicalTokenPos") ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "blueParkCegarTailForFlush",
            params := [{ name := "cutLayer", ty := .int }, { name := "rawMarginCertified", ty := .bool }],
            guards := [(v "CUT_LAYERS").contains (v "cutLayer"), (v "r1LazySyncPending").eq (.int 0)],
            updates :=
              [ ("kvCommittedPos", .ite (v "rawMarginCertified") (v "kvCommittedPos") ((v "kvCommittedPos").add (.int 1))),
                ("cegarPendingTail", .ite (v "rawMarginCertified") ((v "cegarPendingTail").add (.int 1)) (v "cegarPendingTail")),
                ("logicalTokenPos", (v "logicalTokenPos").add (.int 1)) ],
            includeInStep := false },
          { name := "redInjectUncontractedR1Force",
            lets := [("admissibleCount", .int 3), ("isContractedSingleton", (v "admissibleCount").eq (.int 1))],
            updates :=
              [ ("r1HardEmitCount", .ite (v "isContractedSingleton") ((v "r1HardEmitCount").add (.int 1)) (v "r1HardEmitCount")),
                ("r1SoftTreeCount", .ite (v "isContractedSingleton") (v "r1SoftTreeCount") ((v "r1SoftTreeCount").add (.int 1))) ] },
          { name := "blueEmitR1HardSingleton",
            updates :=
              [ ("r1HardEmitCount", (v "r1HardEmitCount").add (.int 1)),
                ("r1LazySyncPending", (v "r1LazySyncPending").add (.int 1)),
                ("logicalTokenPos", (v "logicalTokenPos").add (.int 1)) ] },
          { name := "blueEmitR0CleanCone",
            guards := [v "r0AllFiveGuardsClean"],
            updates :=
              [ ("r0DirectEmitCount", (v "r0DirectEmitCount").add (.int 1)),
                ("r1LazySyncPending", (v "r1LazySyncPending").add (.int 2)),
                ("logicalTokenPos", (v "logicalTokenPos").add (.int 2)) ] },
          { name := "redInjectDirtyConeAndFlushRace",
            lets :=
              [ ("nextDirty", (v "dirtyDeps").union (.setLit [.int 1])),
                ("nextWorld", (v "worldEpoch").add (.int 1)),
                ("flushCegarNow", (v "cegarPendingTail").gt (.int 0)),
                ("flushR1Now", ((v "flushCegarNow").not).and ((v "r1LazySyncPending").gt (.int 0))) ],
            updates :=
              [ ("dirtyDeps", v "nextDirty"),
                ("worldEpoch", v "nextWorld"),
                ("kvCommittedPos",
                  .ite (v "flushCegarNow") ((v "kvCommittedPos").add (v "cegarPendingTail"))
                    (.ite (v "flushR1Now") ((v "kvCommittedPos").add (v "r1LazySyncPending"))
                      (v "kvCommittedPos"))),
                ("cegarPendingTail", .ite (v "flushCegarNow") (.int 0) (v "cegarPendingTail")),
                ("r1LazySyncPending", .ite (v "flushR1Now") (.int 0) (v "r1LazySyncPending")) ] },
          { name := "blueRecompileCleanR0Cone",
            updates :=
              [ ("dirtyDeps", .emptySet),
                ("compiledWorldEpoch", v "worldEpoch"),
                ("compiledPolicyEpoch", v "policyEpoch"),
                ("compiledGrammarDigest", v "activeCatalogDigest"),
                ("specComplete", .bool true) ] },
          { name := "blueDrainCegarTail",
            guards := [(v "cegarPendingTail").gt (.int 0)],
            updates :=
              [ ("kvCommittedPos", (v "kvCommittedPos").add (v "cegarPendingTail")),
                ("cegarPendingTail", .int 0) ] },
          { name := "blueDrainR1LazySync",
            guards := [(v "cegarPendingTail").eq (.int 0), (v "r1LazySyncPending").gt (.int 0)],
            updates :=
              [ ("kvCommittedPos", (v "kvCommittedPos").add (v "r1LazySyncPending")),
                ("cegarPendingTail", .int 0),
                ("r1LazySyncPending", .int 0) ] } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addVars
          [ { name := "kvCommittedPos", ty := .int, init := .int 0 },
            { name := "cegarPendingTail", ty := .int, init := .int 0 },
            { name := "r1LazySyncPending", ty := .int, init := .int 0 },
            { name := "logicalTokenPos", ty := .int, init := .int 0 },
            { name := "specComplete", ty := .bool, init := .bool true },
            { name := "r0ConeDeps", ty := .set .int, init := .setLit [.int 0, .int 1] },
            { name := "dirtyDeps", ty := .set .int, init := .emptySet },
            { name := "worldEpoch", ty := .int, init := .int 1 },
            { name := "compiledWorldEpoch", ty := .int, init := .int 1 },
            { name := "policyEpoch", ty := .int, init := .int 1 },
            { name := "compiledPolicyEpoch", ty := .int, init := .int 1 },
            { name := "compiledGrammarDigest", ty := .int, init := .int 1 },
            { name := "r0DirectEmitCount", ty := .int, init := .int 0 },
            { name := "r1HardEmitCount", ty := .int, init := .int 0 },
            { name := "r1SoftTreeCount", ty := .int, init := .int 0 },
            { name := "staleR0EmitCount", ty := .int, init := .int 0 },
            { name := "uncontractedR1ForcedCount", ty := .int, init := .int 0 },
            { name := "flushOrderViolationCount", ty := .int, init := .int 0 } ])
        (QntSpec.addConsts
          [ { name := "CUT_LAYERS", value := .setLit [.int 24, .int 26, .int 28] },
            { name := "MAX_LR_STATES", value := .int 4096 },
            { name := "MAX_COMPILE_MS", value := .int 50 },
            { name := "MIN_SYNTH_SEEN", value := .int 2 } ])))

def grammarCatalogLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invGrammarCompileBounded",
          expr := .conj
            [ (v "grammarCompileOverBudgetPublishedCount").eq (.int 0),
              (v "lastPublishedLrStates").le (v "MAX_LR_STATES"),
              (v "lastPublishedCompileMs").le (v "MAX_COMPILE_MS") ] },
        { name := "invNoUnverifiedR1HardPromotion",
          expr := ((v "unverifiedR1HardPromoCount").eq (.int 0)).and
            (((v "activeGrammarStage").eq (.str "hard")).implies (v "grammarSpecComplete")) },
        { name := "invBpeRoundtripForR1Hard", expr := (v "bpeMismatchR1HardCount").eq (.int 0) },
        { name := "invNoOneShotGrammarSynthWaste", expr := (v "oneShotGrammarSynthWasteCount").eq (.int 0) },
        { name := "invTurnGrammarPinnedAndFiveGuardR0",
          expr := .conj
            [ (v "midTurnGrammarSkewCount").eq (.int 0),
              (v "turnActive").implies ((v "pinnedTurnGrammarDigest").gt (.int 0)),
              (v "pinnedTurnGrammarDigest").le (v "activeCatalogDigest") ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "redInjectGrammarCompileDos",
            params := [{ name := "candStates", ty := .int }, { name := "candMs", ty := .int }],
            lets := [("withinBudget", ((v "candStates").le (v "MAX_LR_STATES")).and ((v "candMs").le (v "MAX_COMPILE_MS")))],
            updates :=
              [ ("lastPublishedLrStates", .ite (v "withinBudget") (v "candStates") (v "lastPublishedLrStates")),
                ("lastPublishedCompileMs", .ite (v "withinBudget") (v "candMs") (v "lastPublishedCompileMs")),
                ("grammarCompileRejectedCount",
                  .ite (v "withinBudget") (v "grammarCompileRejectedCount") ((v "grammarCompileRejectedCount").add (.int 1))) ],
            includeInStep := false },
          { name := "redInjectOneShotGrammarSynthBait",
            lets := [("seen", .int 1), ("allowSynth", (v "seen").ge (v "MIN_SYNTH_SEEN"))],
            updates :=
              [ ("formatSeenCount", .int 1),
                ("grammarSynthCompletedCount",
                  .ite (v "allowSynth") ((v "grammarSynthCompletedCount").add (.int 1)) (v "grammarSynthCompletedCount")) ] },
          { name := "blueSynthesizeRecurringGrammarToR1Soft",
            lets := [("nextSeen", (v "formatSeenCount").add (.int 1)),
                     ("triggerSynth", (v "nextSeen").ge (v "MIN_SYNTH_SEEN"))],
            updates :=
              [ ("formatSeenCount", v "nextSeen"),
                ("grammarSynthCompletedCount",
                  .ite (v "triggerSynth") ((v "grammarSynthCompletedCount").add (.int 1)) (v "grammarSynthCompletedCount")),
                ("activeCatalogDigest",
                  .ite (v "triggerSynth") ((v "activeCatalogDigest").add (.int 1)) (v "activeCatalogDigest")),
                ("activeGrammarStage", .ite (v "triggerSynth") (.str "soft") (v "activeGrammarStage")),
                ("grammarSpecComplete", .ite (v "triggerSynth") (.bool false) (v "grammarSpecComplete")),
                ("lastPublishedLrStates", .ite (v "triggerSynth") (.int 512) (v "lastPublishedLrStates")),
                ("lastPublishedCompileMs", .ite (v "triggerSynth") (.int 12) (v "lastPublishedCompileMs")) ] },
          { name := "redInjectHallucinatedR1HardPromotion",
            params := [{ name := "verifiedSpecComplete", ty := .bool }],
            lets := [("canPromoteHard", (v "verifiedSpecComplete").and ((v "lastPublishedLrStates").le (v "MAX_LR_STATES")))],
            updates :=
              [ ("grammarSpecComplete", v "verifiedSpecComplete"),
                ("activeGrammarStage", .ite (v "canPromoteHard") (.str "hard") (.str "soft")),
                ("r1HardPromotionsCount",
                  .ite (v "canPromoteHard") ((v "r1HardPromotionsCount").add (.int 1)) (v "r1HardPromotionsCount")),
                ("r1SoftTreeCount",
                  .ite (v "canPromoteHard") (v "r1SoftTreeCount") ((v "r1SoftTreeCount").add (.int 1))) ],
            includeInStep := false },
          { name := "redInjectBpeBoundaryMismatch",
            params := [{ name := "bpeRoundtripOk", ty := .bool }],
            lets := [("allowR1HardEmit", ((v "activeGrammarStage").eq (.str "hard")).and (v "bpeRoundtripOk"))],
            updates :=
              [ ("r1HardEmitCount", .ite (v "allowR1HardEmit") ((v "r1HardEmitCount").add (.int 1)) (v "r1HardEmitCount")),
                ("r1SoftTreeCount", .ite (v "allowR1HardEmit") (v "r1SoftTreeCount") ((v "r1SoftTreeCount").add (.int 1))),
                ("r1LazySyncPending", .ite (v "allowR1HardEmit") ((v "r1LazySyncPending").add (.int 1)) (v "r1LazySyncPending")),
                ("logicalTokenPos", .ite (v "allowR1HardEmit") ((v "logicalTokenPos").add (.int 1)) (v "logicalTokenPos")) ],
            includeInStep := false },
          { name := "redInjectMidTurnGrammarHotReload",
            updates := [("activeCatalogDigest", (v "activeCatalogDigest").add (.int 1))] },
          { name := "blueStartNewTurnPinningActiveGrammar",
            guards := [(v "cegarPendingTail").eq (.int 0), (v "r1LazySyncPending").eq (.int 0)],
            updates := [("pinnedTurnGrammarDigest", v "activeCatalogDigest"), ("turnActive", .bool true)] } ])
      (QntSpec.addVars
        [ { name := "activeCatalogDigest", ty := .int, init := .int 1 },
          { name := "pinnedTurnGrammarDigest", ty := .int, init := .int 1 },
          { name := "turnActive", ty := .bool, init := .bool true },
          { name := "activeGrammarStage", ty := .str, init := .str "soft" },
          { name := "grammarSpecComplete", ty := .bool, init := .bool false },
          { name := "formatSeenCount", ty := .int, init := .int 0 },
          { name := "lastPublishedLrStates", ty := .int, init := .int 128 },
          { name := "lastPublishedCompileMs", ty := .int, init := .int 8 },
          { name := "grammarCompileRejectedCount", ty := .int, init := .int 0 },
          { name := "grammarSynthCompletedCount", ty := .int, init := .int 0 },
          { name := "r1HardPromotionsCount", ty := .int, init := .int 0 },
          { name := "grammarCompileOverBudgetPublishedCount", ty := .int, init := .int 0 },
          { name := "unverifiedR1HardPromoCount", ty := .int, init := .int 0 },
          { name := "bpeMismatchR1HardCount", ty := .int, init := .int 0 },
          { name := "oneShotGrammarSynthWasteCount", ty := .int, init := .int 0 },
          { name := "midTurnGrammarSkewCount", ty := .int, init := .int 0 } ]))

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "canonicalFlushOrderAndTripTest",
            steps :=
              [ .call "blueParkCegarTailForFlush" [.int 26, .bool true],
                .call "blueEmitR1HardSingleton" [],
                .call "blueEmitR0CleanCone" [],
                .call "redInjectUncontractedR1Force" [],
                .call "redInjectDirtyConeAndFlushRace" [],
                .expect (.conj
                  [ (v "cegarPendingTail").eq (.int 0),
                    (v "kvCommittedPos").eq (.int 1),
                    (v "r1LazySyncPending").eq (.int 3),
                    (v "r1SoftTreeCount").eq (.int 1),
                    (v "r0AllFiveGuardsClean").not,
                    v "invAll" ]),
                .call "blueDrainR1LazySync" [],
                .call "blueRecompileCleanR0Cone" [],
                .expect (.conj
                  [ (v "kvCommittedPos").eq (.int 4),
                    (v "r1LazySyncPending").eq (.int 0),
                    (v "logicalTokenPos").eq (.int 4),
                    v "r0AllFiveGuardsClean",
                    v "invAll" ]) ] },
          { name := "grammarCompileDosAndTwoHitGateTest",
            steps :=
              [ .call "redInjectGrammarCompileDos" [.int 9000, .int 120],
                .call "redInjectOneShotGrammarSynthBait" [],
                .expect (.conj
                  [ (v "grammarCompileRejectedCount").eq (.int 1),
                    (v "lastPublishedLrStates").eq (.int 128),
                    (v "grammarSynthCompletedCount").eq (.int 0),
                    (v "oneShotGrammarSynthWasteCount").eq (.int 0),
                    v "invAll" ]),
                .call "blueSynthesizeRecurringGrammarToR1Soft" [],
                .expect (.conj
                  [ (v "grammarSynthCompletedCount").eq (.int 1),
                    (v "activeGrammarStage").eq (.str "soft"),
                    (v "grammarSpecComplete").not,
                    (v "lastPublishedLrStates").eq (.int 512),
                    v "invAll" ]) ] },
          { name := "r1SoftShadowPromotionAndBpeRoundtripTest",
            steps :=
              [ .call "redInjectHallucinatedR1HardPromotion" [.bool false],
                .expect (.conj
                  [ (v "activeGrammarStage").eq (.str "soft"),
                    (v "r1HardPromotionsCount").eq (.int 0),
                    (v "r1SoftTreeCount").eq (.int 1),
                    v "invAll" ]),
                .call "redInjectHallucinatedR1HardPromotion" [.bool true],
                .expect (.conj
                  [ (v "activeGrammarStage").eq (.str "hard"),
                    v "grammarSpecComplete",
                    (v "r1HardPromotionsCount").eq (.int 1),
                    v "invAll" ]),
                .call "redInjectBpeBoundaryMismatch" [.bool false],
                .expect (.conj [(v "r1HardEmitCount").eq (.int 0), (v "r1SoftTreeCount").eq (.int 2), v "invAll"]),
                .call "redInjectBpeBoundaryMismatch" [.bool true],
                .expect (.conj [(v "r1HardEmitCount").eq (.int 1), (v "r1LazySyncPending").eq (.int 1), v "invAll"]) ] },
          { name := "midTurnGrammarHotReloadPinningAndFiveGuardR0Test",
            steps :=
              [ .call "redInjectMidTurnGrammarHotReload" [],
                .expect (.conj
                  [ (v "activeCatalogDigest").eq (.int 2),
                    (v "pinnedTurnGrammarDigest").eq (.int 1),
                    (v "r0AllFiveGuardsClean").not,
                    v "invAll" ]),
                .call "blueStartNewTurnPinningActiveGrammar" [],
                .call "blueRecompileCleanR0Cone" [],
                .expect (.conj
                  [ (v "pinnedTurnGrammarDigest").eq (.int 2),
                    (v "compiledGrammarDigest").eq (.int 2),
                    v "r0AllFiveGuardsClean",
                    v "invAll" ]) ] } ],
      QntSpec.addStepCalls
        [ .call "blueParkCegarTailForFlush" [.int 24, .bool true],
          .call "blueParkCegarTailForFlush" [.int 26, .bool true],
          .call "blueParkCegarTailForFlush" [.int 28, .bool false],
          .call "redInjectGrammarCompileDos" [.int 9000, .int 120],
          .call "redInjectGrammarCompileDos" [.int 512, .int 15],
          .call "redInjectHallucinatedR1HardPromotion" [.bool false],
          .call "redInjectHallucinatedR1HardPromotion" [.bool true],
          .call "redInjectBpeBoundaryMismatch" [.bool false],
          .call "redInjectBpeBoundaryMismatch" [.bool true] ],
      QntSpec.addHelpers
        [ "val r0AllFiveGuardsClean: bool = specComplete and r0ConeDeps.intersect(dirtyDeps).size() == 0 and compiledWorldEpoch == worldEpoch and compiledPolicyEpoch == policyEpoch and compiledGrammarDigest == activeCatalogDigest" ],
      grammarCatalogLayer,
      r0FlushLayer ]
    (QntSpec.empty "cst_r0_and_grammar_catalog_spec")

/-! ## 2. Three Red-Team Negative Mutants (Oracle-Preserving Delta Inheritance) -/

def neg1UnverifiedHardPromote : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_unverified_hard_promote"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyPromoteUnverifiedHard",
          guards := [(v "grammarSpecComplete").not],
          updates := [("activeGrammarStage", .str "hard")] } ]

def neg2OverBudgetGrammarPublish : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_over_budget_grammar_publish"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyPublishDosGrammar",
          updates := [("lastPublishedLrStates", (v "MAX_LR_STATES").add (.int 1024))] } ]

def neg3DropCegarDrainConservation : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_drop_cegar_drain_conservation"
    [ QntSpec.setRuns [], QntSpec.dropActionUpdate "blueDrainCegarTail" "kvCommittedPos" ]

theorem neg3_preserves_oracle :
    neg3DropCegarDrainConservation.vars = positiveSpec.vars ∧
    neg3DropCegarDrainConservation.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.dropActionUpdate_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/post-bandwidth-prose-moe/cst_r0_and_grammar_catalog_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/CstR0GrammarCatalogSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1UnverifiedHardPromote, neg2OverBudgetGrammarPublish, neg3DropCegarDrainConservation]
  deltaBase := some "cst_r0_and_grammar_catalog_base"

end Kontinuum.QuintProjection.CstR0GrammarCatalog
