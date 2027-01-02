import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for Scale-Free
Zero-Loss OrgContext Virtualization, Dual-Channel Graph Jump, Six-Guard
EMUU-KV Witness, Zero-LLM Maxwell Observer Tax, and Entropy-Gated Hot-Turn
Trigger Endorsement (Inference Context System):
- Automatic 16-variable framing, `postGuardLets`, `stepCalls`, 9 deterministic
  `quint test` traces, and 6 kernel-checked oracle-preserving red-team delta
  mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.IcsScaleFreeOrgGqlJump

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Prototype -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "runPositiveScaleFreeOrgGqlJumpTest",
            steps :=
              [ .call "actIngestLosslessOrgDiscourseBlock" [.int 4096, .int 5, .int 30, .int 64, .int 10, .int 20, .int 1200],
                .call "actIngestLosslessOrgDiscourseBlock" [.int 4096, .int 5, .int 30, .int 64, .int 10, .int 20, .int 1200],
                .call "actDualChannelJumpAndWriteback" [.bool false, .bool true, .int 4, .int 0, .int 4],
                .call "actMountJumpedKvStrict" [.bool true, .bool true, .bool true, .bool true, .bool true, .bool true, .int 4],
                .expect (.conj
                  [ v "invAll",
                    (v "totalOrgNodes").eq (.int 5),
                    (v "gqlEdges").contains (.tuple [.int 0, .int 4]),
                    (v "activeMountedNodes").eq (.int 4) ]) ] },
          { name := "runNegIcs14aLossyCompressionCaughtTest",
            steps :=
              [ .call "actBuggyLossySummarize" [],
                .expect (v "invZeroLossOrgAndGql").not ] },
          { name := "runNegIcs14bGqlOnlyMissesImplicitProseCaughtTest",
            steps :=
              [ .call "actDualChannelJumpAndWriteback" [.bool false, .bool true, .int 3, .int 0, .int 2],
                .expect ((v "invAll").and ((v "gqlEdges").contains (.tuple [.int 0, .int 2]))),
                .call "actBuggyGqlOnlyMissProse" [],
                .expect (v "invDualChannelZeroMissAndSccZero").not ] },
          { name := "runNegIcs15aUncertifiedGqlKvMountCaughtTest",
            steps :=
              [ .call "actMountJumpedKvStrict" [.bool true, .bool true, .bool true, .bool false, .bool true, .bool true, .int 7],
                .expect ((v "invAll").and ((v "activeMountedNodes").eq (.int 2))),
                .call "actBuggyUncertifiedGqlKvMount" [],
                .expect (v "invCertifiedKvAndDiscourseCoherence").not ] },
          { name := "runNegIcs15bMidParagraphProseCutCaughtTest",
            steps :=
              [ .call "actIngestLosslessOrgDiscourseBlock" [.int 1024, .int 10, .int 40, .int 25, .int 10, .int 20, .int 1000],
                .expect ((v "invAll").and ((v "totalOrgNodes").eq (.int 3))),
                .call "actBuggySeverCoRef" [],
                .expect (v "invCertifiedKvAndDiscourseCoherence").not ] },
          { name := "runNegIcs16HeavyLlmGraphRagMaxwellCaughtTest",
            steps :=
              [ .call "actIngestLosslessOrgDiscourseBlock" [.int 1024, .int 10, .int 40, .int 64, .int 900, .int 400, .int 1000],
                .expect ((v "invAll").and ((v "totalOrgNodes").eq (.int 3))),
                .call "actBuggyHeavyLlmGraphRagIndex" [],
                .expect (v "invZeroLlmMaxwellObserver").not ] },
          { name := "runPositiveHotModelR1UniqueAstRepairTest",
            steps :=
              [ .call "actHotModelR1TriggerPropose" [.bool true, .int 1, .int 0, .int 2, .bool true, .bool true, .int 20, .int 1000],
                .expect ((v "invAll").and ((v "gqlEdges").contains (.tuple [.int 0, .int 2]))) ] },
          { name := "runNegIcs17aAmbiguousAstRepairCaughtTest",
            steps :=
              [ .call "actHotModelR1TriggerPropose" [.bool true, .int 2, .int 0, .int 2, .bool true, .bool true, .int 20, .int 1000],
                .expect ((v "invAll").and (((v "gqlEdges").contains (.tuple [.int 0, .int 2])).not)),
                .call "actBuggyAdmitUnendorsedHotTrigger" [],
                .expect (v "invZeroLlmMaxwellObserver").not ] },
          { name := "runNegIcs17bHallucinatedIdEndorserCaughtTest",
            steps :=
              [ .call "actHotModelR1TriggerPropose" [.bool true, .int 0, .int 0, .int 99, .bool true, .bool true, .int 20, .int 1000],
                .call "actHotModelR1TriggerPropose" [.bool true, .int 0, .int 2, .int 0, .bool true, .bool true, .int 20, .int 1000],
                .call "actHotModelR1TriggerPropose" [.bool true, .int 0, .int 0, .int 2, .bool false, .bool true, .int 20, .int 1000],
                .expect (.conj
                  [ v "invAll",
                    ((v "gqlEdges").contains (.tuple [.int 0, .int 2])).not,
                    ((v "gqlEdges").contains (.tuple [.int 0, .int 99])).not ]),
                .call "actBuggyAdmitUnendorsedHotTrigger" [],
                .expect (v "invZeroLlmMaxwellObserver").not ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroLossOrgAndGql",
            expr := .conj
              [ (v "lossyCompressionCount").eq (.int 0),
                (v "retainedRawBytes").eq (v "totalRawBytes"),
                (v "retainedGqlEdges").eq (v "totalGqlEdges") ] },
          { name := "invScaleFreeBoundedGpuWorkingSet",
            expr := (v "activeMountedNodes").le (v "ACTIVE_NODE_CAP") },
          { name := "invDualChannelZeroMissAndSccZero",
            expr := .conj
              [ v "implicitTargetHit",
                (v "cycleWritebackCount").eq (.int 0),
                (v "gqlEdges").forall1 "e"
                  (((v "c4Ranks").get (v "e").fst).lt ((v "c4Ranks").get (v "e").snd)) ] },
          { name := "invCertifiedKvAndDiscourseCoherence",
            expr := ((v "uncertifiedKvMountCount").eq (.int 0)).and ((v "severedCoRefCount").eq (.int 0)) },
          { name := "invZeroLlmMaxwellObserver",
            expr := .conj
              [ (v "extraLlmIndexCalls").eq (.int 0),
                (v "maxwellViolations").eq (.int 0),
                (v "badHotTriggerAdmitCount").eq (.int 0) ] } ],
      QntSpec.addStepCalls
        [ .call "actIngestLosslessOrgDiscourseBlock" [.int 2048, .int 10, .int 40, .int 64, .int 15, .int 25, .int 1000],
          .call "actIngestLosslessOrgDiscourseBlock" [.int 2048, .int 10, .int 40, .int 25, .int 15, .int 25, .int 1000],
          .call "actIngestLosslessOrgDiscourseBlock" [.int 2048, .int 10, .int 40, .int 64, .int 800, .int 500, .int 1000],
          .call "actDualChannelJumpAndWriteback" [.bool true, .bool false, .int 4, .int 0, .int 2],
          .call "actDualChannelJumpAndWriteback" [.bool false, .bool true, .int 6, .int 0, .int 2],
          .call "actDualChannelJumpAndWriteback" [.bool false, .bool true, .int 6, .int 2, .int 0],
          .call "actMountJumpedKvStrict" [.bool true, .bool true, .bool true, .bool true, .bool true, .bool true, .int 5],
          .call "actMountJumpedKvStrict" [.bool true, .bool true, .bool true, .bool false, .bool true, .bool true, .int 5],
          .call "actHotModelR1TriggerPropose" [.bool true, .int 0, .int 0, .int 2, .bool true, .bool true, .int 20, .int 1000],
          .call "actHotModelR1TriggerPropose" [.bool true, .int 1, .int 0, .int 2, .bool true, .bool true, .int 20, .int 1000],
          .call "actHotModelR1TriggerPropose" [.bool true, .int 2, .int 0, .int 2, .bool true, .bool true, .int 20, .int 1000],
          .call "actHotModelR1TriggerPropose" [.bool true, .int 0, .int 0, .int 99, .bool true, .bool true, .int 20, .int 1000],
          .call "actHotModelR1TriggerPropose" [.bool true, .int 0, .int 2, .int 0, .bool true, .bool true, .int 20, .int 1000] ],
      QntSpec.addActions
        [ { name := "actIngestLosslessOrgDiscourseBlock",
            params := [{ name := "nodeBytes", ty := .int }, { name := "ant", ty := .int },
                       { name := "pro", ty := .int }, { name := "cutPos", ty := .int },
                       { name := "l0CstCost", ty := .int }, { name := "l1PiggybackCost", ty := .int },
                       { name := "savedWork", ty := .int }],
            guards := [(v "nodeBytes").gt (.int 0), (v "ant").lt (v "pro")],
            postGuardLets :=
              [ ("boundaryOk", .call "coRefIntact" [v "ant", v "pro", v "cutPos"]),
                ("maxwellOk", ((v "l0CstCost").add (v "l1PiggybackCost")).lt (v "savedWork")),
                ("newId", v "totalOrgNodes"),
                ("admit", (v "boundaryOk").and (v "maxwellOk")) ],
            updates :=
              [ ("totalOrgNodes", .ite (v "admit") ((v "totalOrgNodes").add (.int 1)) (v "totalOrgNodes")),
                ("totalRawBytes", .ite (v "admit") ((v "totalRawBytes").add (v "nodeBytes")) (v "totalRawBytes")),
                ("retainedRawBytes", .ite (v "admit") ((v "retainedRawBytes").add (v "nodeBytes")) (v "retainedRawBytes")),
                ("totalGqlEdges", .ite (v "admit") ((v "totalGqlEdges").add (.int 1)) (v "totalGqlEdges")),
                ("retainedGqlEdges", .ite (v "admit") ((v "retainedGqlEdges").add (.int 1)) (v "retainedGqlEdges")),
                ("c4Ranks", .ite (v "admit") ((v "c4Ranks").put (v "newId") (v "newId")) (v "c4Ranks")),
                ("gqlEdges", .ite (v "admit")
                  ((v "gqlEdges").union (.setLit [.tuple [(v "newId").sub (.int 1), v "newId"]]))
                  (v "gqlEdges")) ],
            includeInStep := false },
          { name := "actDualChannelJumpAndWriteback",
            params := [{ name := "gqlHit", ty := .bool }, { name := "pyrWakeHit", ty := .bool },
                       { name := "mountCount", ty := .int }, { name := "src", ty := .int },
                       { name := "dst", ty := .int }],
            guards :=
              [ (v "src").inSet ((v "c4Ranks").keys),
                (v "dst").inSet ((v "c4Ranks").keys),
                (v "mountCount").ge (.int 1),
                (v "mountCount").le (v "ACTIVE_NODE_CAP") ],
            postGuardLets :=
              [ ("joinedHit", (v "gqlHit").or (v "pyrWakeHit")),
                ("canWriteEdge",
                  ((v "pyrWakeHit").and (((v "c4Ranks").get (v "src")).lt ((v "c4Ranks").get (v "dst")))).and
                  (((v "gqlEdges").contains (.tuple [v "src", v "dst"])).not)) ],
            updates :=
              [ ("implicitTargetHit", v "joinedHit"),
                ("activeMountedNodes", .ite (v "joinedHit") (v "mountCount") (v "activeMountedNodes")),
                ("gqlEdges", .ite (v "canWriteEdge")
                  ((v "gqlEdges").union (.setLit [.tuple [v "src", v "dst"]])) (v "gqlEdges")),
                ("totalGqlEdges", .ite (v "canWriteEdge") ((v "totalGqlEdges").add (.int 1)) (v "totalGqlEdges")),
                ("retainedGqlEdges", .ite (v "canWriteEdge") ((v "retainedGqlEdges").add (.int 1)) (v "retainedGqlEdges")) ],
            includeInStep := false },
          { name := "actMountJumpedKvStrict",
            params := [{ name := "gqlMatched", ty := .bool }, { name := "sameWeights", ty := .bool },
                       { name := "sameCut", ty := .bool }, { name := "sameOrigin", ty := .bool },
                       { name := "bpeSeamOk", ty := .bool }, { name := "discourseOk", ty := .bool },
                       { name := "newActiveNodes", ty := .int }],
            guards :=
              [ (v "newActiveNodes").ge (.int 1),
                (v "newActiveNodes").le (v "ACTIVE_NODE_CAP") ],
            postGuardLets :=
              [ ("adm", .call "strictKvWitnessOk"
                  [v "gqlMatched", v "sameWeights", v "sameCut",
                   v "sameOrigin", v "bpeSeamOk", v "discourseOk"]) ],
            updates :=
              [ ("activeMountedNodes", .ite (v "adm") (v "newActiveNodes") (v "activeMountedNodes")) ],
            includeInStep := false },
          { name := "actHotModelR1TriggerPropose",
            params := [{ name := "highSurprisal", ty := .bool }, { name := "repairChoices", ty := .int },
                       { name := "src", ty := .int }, { name := "dst", ty := .int },
                       { name := "ascentConsistent", ty := .bool }, { name := "sideChannelIsolated", ty := .bool },
                       { name := "semanticBackboneCost", ty := .int }, { name := "savedWork", ty := .int }],
            lets :=
              [ ("srcExists", (v "src").inSet ((v "c4Ranks").keys)),
                ("dstExists", (v "dst").inSet ((v "c4Ranks").keys)),
                ("endorsed", .conj
                  [ v "highSurprisal",
                    (v "repairChoices").le (.int 1),
                    v "srcExists",
                    v "dstExists",
                    .ite ((v "srcExists").and (v "dstExists"))
                      (((v "c4Ranks").get (v "src")).lt ((v "c4Ranks").get (v "dst")))
                      (.bool false),
                    v "ascentConsistent",
                    v "sideChannelIsolated",
                    (v "semanticBackboneCost").lt (v "savedWork"),
                    ((v "gqlEdges").contains (.tuple [v "src", v "dst"])).not ]) ],
            updates :=
              [ ("gqlEdges", .ite (v "endorsed")
                  ((v "gqlEdges").union (.setLit [.tuple [v "src", v "dst"]])) (v "gqlEdges")),
                ("totalGqlEdges", .ite (v "endorsed") ((v "totalGqlEdges").add (.int 1)) (v "totalGqlEdges")),
                ("retainedGqlEdges", .ite (v "endorsed") ((v "retainedGqlEdges").add (.int 1)) (v "retainedGqlEdges")) ],
            includeInStep := false },
          -- Adversarial helper actions (off in positive `step`, promoted in delta mutants!)
          { name := "actBuggyLossySummarize",
            updates :=
              [ ("retainedRawBytes", (v "retainedRawBytes").div (.int 2)),
                ("retainedGqlEdges", .ite ((v "retainedGqlEdges").gt (.int 0))
                  ((v "retainedGqlEdges").sub (.int 1)) (.int 0)),
                ("lossyCompressionCount", (v "lossyCompressionCount").add (.int 1)) ],
            includeInStep := false },
          { name := "actBuggyGqlOnlyMissProse",
            updates := [("implicitTargetHit", .bool false)],
            includeInStep := false },
          { name := "actBuggyUncertifiedGqlKvMount",
            updates := [("uncertifiedKvMountCount", (v "uncertifiedKvMountCount").add (.int 1))],
            includeInStep := false },
          { name := "actBuggySeverCoRef",
            updates := [("severedCoRefCount", (v "severedCoRefCount").add (.int 1))],
            includeInStep := false },
          { name := "actBuggyHeavyLlmGraphRagIndex",
            updates :=
              [ ("extraLlmIndexCalls", (v "extraLlmIndexCalls").add (.int 1)),
                ("maxwellViolations", (v "maxwellViolations").add (.int 1)) ],
            includeInStep := false },
          { name := "actBuggyAdmitUnendorsedHotTrigger",
            updates := [("badHotTriggerAdmitCount", (v "badHotTriggerAdmitCount").add (.int 1))],
            includeInStep := false } ],
      QntSpec.addPureDefs
        [ { name := "strictKvWitnessOk",
            params := [("gqlMatched", .bool), ("sameWeights", .bool), ("sameCut", .bool),
                       ("sameOrigin", .bool), ("bpeSeamOk", .bool), ("discourseOk", .bool)],
            retTy := .bool,
            body := .conj [v "gqlMatched", v "sameWeights", v "sameCut",
                           v "sameOrigin", v "bpeSeamOk", v "discourseOk"] },
          { name := "coRefIntact",
            params := [("ant", .int), ("pro", .int), ("cutPos", .int)],
            retTy := .bool,
            body := ((v "cutPos").le (v "ant")).or ((v "pro").lt (v "cutPos")) } ],
      QntSpec.addVars
        [ { name := "totalOrgNodes", ty := .int, init := .int 3 },
          { name := "totalRawBytes", ty := .int, init := .int 3000 },
          { name := "retainedRawBytes", ty := .int, init := .int 3000 },
          { name := "totalGqlEdges", ty := .int, init := .int 2 },
          { name := "retainedGqlEdges", ty := .int, init := .int 2 },
          { name := "activeMountedNodes", ty := .int, init := .int 2 },
          { name := "c4Ranks", ty := .map .int .int,
            init := .mapLit [(.int 0, .int 0), (.int 1, .int 1), (.int 2, .int 2)] },
          { name := "gqlEdges", ty := .set (.tuple [.int, .int]),
            init := .setLit [.tuple [.int 0, .int 1], .tuple [.int 1, .int 2]] },
          { name := "implicitTargetHit", ty := .bool, init := .bool true },
          { name := "extraLlmIndexCalls", ty := .int, init := .int 0 },
          { name := "maxwellViolations", ty := .int, init := .int 0 },
          { name := "lossyCompressionCount", ty := .int, init := .int 0 },
          { name := "uncertifiedKvMountCount", ty := .int, init := .int 0 },
          { name := "severedCoRefCount", ty := .int, init := .int 0 },
          { name := "cycleWritebackCount", ty := .int, init := .int 0 },
          { name := "badHotTriggerAdmitCount", ty := .int, init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "ACTIVE_NODE_CAP", value := .int 8 } ] ]
    (QntSpec.empty "ics_scale_free_org_gql_jump_spec")

/-! ## 2. Six Surgical Red-Team Delta Mutants (Oracle-Preserving) -/

private def promoteMutant (modName actName : String) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [], QntSpec.setActionInStep actName true ]

def neg1LossySummarize : QntSpec := promoteMutant "neg1_lossy_summarize" "actBuggyLossySummarize"
def neg2GqlOnlyMissProse : QntSpec := promoteMutant "neg2_gql_only_miss_prose" "actBuggyGqlOnlyMissProse"
def neg3UncertifiedKvMount : QntSpec := promoteMutant "neg3_uncertified_kv_mount" "actBuggyUncertifiedGqlKvMount"
def neg4SeverCoRef : QntSpec := promoteMutant "neg4_sever_coref" "actBuggySeverCoRef"
def neg5HeavyLlmGraphRag : QntSpec := promoteMutant "neg5_heavy_llm_graphrag" "actBuggyHeavyLlmGraphRagIndex"
def neg6UnendorsedHotTrigger : QntSpec := promoteMutant "neg6_unendorsed_hot_trigger" "actBuggyAdmitUnendorsedHotTrigger"

theorem promoteMutant_preserves_oracle (modName actName : String) :
    (promoteMutant modName actName).vars = positiveSpec.vars ∧
    (promoteMutant modName actName).invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.setActionInStep_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_scale_free_org_gql_jump_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsScaleFreeOrgGqlJumpSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1LossySummarize, neg2GqlOnlyMissProse, neg3UncertifiedKvMount,
              neg4SeverCoRef, neg5HeavyLlmGraphRag, neg6UnendorsedHotTrigger]
  deltaBase := some "ics_scale_free_org_gql_jump_base"

end Kontinuum.QuintProjection.IcsScaleFreeOrgGqlJump
