import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for Causal Branching,
Multi-Agent MVCC Isolation, QSBR Reclamation, Dynamic Structural Parser
Admission, and ASCENT Relational Closure (Inference Context System):
- Two-stage thermodynamic Top-M routing & strict quarter-ULP track honesty.
- C4 precedence-ordered causal branching with strict SCC=0 acyclicity.
- Multi-agent concurrent MVCC snapshot isolation & epoch/QSBR slab reclamation.
- Lossless dynamic parser span conservation, ASCENT anti-zombie epoch fence,
  and BPE merge-free seam certification.
- Exercises `LeanPoo.Quint`'s `postGuardLets` (guarded map `.get(k)` reads),
  `stepCalls` (multi-call concrete step sampling), automatic 16-variable
  framing, and 6 kernel-checked oracle-preserving delta mutants!
-/

namespace Kontinuum.QuintProjection.IcsCausalBranchingMvcc

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Prototype -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "runPositiveUnifiedFlowTest",
            steps :=
              [ .call "actThermodynamicRoute" [.str "star_causal_routed_top_m", .int 100, .int 1, .int 299, .int 8, .int 292, .int 1],
                .call "actExtendCausalBranch" [.str "a", .str "branch_1", .int 3],
                .call "actExtendCausalBranch" [.str "a", .str "branch_2", .int 4],
                .call "actAgentMvccCommit" [.str "agent1", .str "doc_x", .int 11, .int 101],
                .call "actAgentMvccCommit" [.str "agent2", .str "doc_y", .int 22, .int 102],
                .call "actAdvanceReaderEpochs" [],
                .call "actQsbrReclaim" [.int 101],
                .call "actDynamicParserIngest" [.str "markdown", .int 1024, .int 1024, .bool true, .bool true],
                .call "actDynamicParserIngest" [.str "excel_table", .int 4096, .int 4096, .bool true, .bool true],
                .call "actAscentRelateOrRetract" [.bool false, .str "q", .str "branch_1", .int 3],
                .expect (.conj
                  [ v "invAll",
                    (v "lastRoutedSharePct").eq (.int 93),
                    (v "reclaimedSlabs").contains (.int 101),
                    (v "registeredPlugins").contains (.str "excel_table") ]) ] },
          { name := "runNegIcs11StrictDilutionCaughtTest",
            steps :=
              [ .call "actThermodynamicRoute" [.str "flat_strict_zero_ulp", .int 100, .int 1, .int 299, .int 8, .int 50, .int 1],
                .expect (.conj
                  [ v "invAll",
                    (QntExpr.call "flatSharePct" [.int 100, .int 1, .int 299]).eq (.int 25),
                    (QntExpr.call "routedSharePct" [.int 100, .int 1, .int 8]).eq (.int 93) ]),
                .call "actBuggyStrictDrop" [],
                .expect (v "invZeroStrictDilutionLeak").not ] },
          { name := "runNegIcs12aCycleBreaksC4CaughtTest",
            steps :=
              [ .call "actAscentRelateOrRetract" [.bool false, .str "a", .str "root", .int 1],
                .expect ((v "invAll").and (((v "c4Edges").contains (.tuple [.str "a", .str "root"])).not)),
                .call "actBuggyCycleInject" [.str "a", .str "root"],
                .expect (v "invPrecedenceAcyclicity").not ] },
          { name := "runNegIcs12bPrematureQsbrReclaimCaughtTest",
            steps :=
              [ .call "actAgentMvccCommit" [.str "agent1", .str "doc_x", .int 11, .int 101],
                .call "actQsbrReclaim" [.int 101],
                .expect ((v "invAll").and (((v "reclaimedSlabs").contains (.int 101)).not)),
                .call "actBuggyPrematureReclaim" [.int 101],
                .expect (v "invQsbrZeroDanglingSlabs").not ] },
          { name := "runNegIcs13aLossyDynamicParserCaughtTest",
            steps :=
              [ .call "actDynamicParserIngest" [.str "bad_gap", .int 20, .int 18, .bool false, .bool true],
                .expect ((v "invAll").and (((v "registeredPlugins").contains (.str "bad_gap")).not)),
                .call "actBuggyLossyParser" [],
                .expect (v "invParserAndAscentClosure").not ] },
          { name := "runNegIcs13bStaleAscentZombieCaughtTest",
            steps :=
              [ .call "actAgentMvccCommit" [.str "agent1", .str "doc_x", .int 11, .int 101],
                .call "actAscentRelateOrRetract" [.bool true, .str "q", .str "a", .int 2],
                .call "actAscentRelateOrRetract" [.bool false, .str "root", .str "a", .int 1],
                .expect ((v "invAll").and (((v "c4Edges").contains (.tuple [.str "root", .str "a"])).not)),
                .call "actBuggyStaleAscent" [],
                .expect (v "invParserAndAscentClosure").not ] },
          { name := "runNegIcs13cBpeSeamMergeCaughtTest",
            steps :=
              [ .call "actDynamicParserIngest" [.str "bad_bpe", .int 20, .int 20, .bool true, .bool false],
                .expect ((v "invAll").and (((v "registeredPlugins").contains (.str "bad_bpe")).not)),
                .call "actBuggyBpeSeamMerge" [],
                .expect (v "invParserAndAscentClosure").not ] } ],
      QntSpec.addInvariants
        [ { name := "invPrecedenceAcyclicity",
            expr := ((v "cycleViolationCount").eq (.int 0)).and
              ((v "c4Edges").forall1 "e"
                (((v "c4Ranks").get (v "e").fst).lt ((v "c4Ranks").get (v "e").snd))) },
          { name := "invMultiAgentMvccIsolation",
            expr := .conj
              [ (((v "agentSnapshots").get (.str "agent1")).get (.str "anchor")).eq (.int 1),
                (((v "agentSnapshots").get (.str "agent2")).get (.str "anchor")).eq (.int 1),
                (((v "agentSnapshots").get (.str "agent1")).get (.str "doc_y")).eq (.int 20),
                (((v "agentSnapshots").get (.str "agent2")).get (.str "doc_x")).eq (.int 10) ] },
          { name := "invQsbrZeroDanglingSlabs",
            expr := (v "danglingReadCount").eq (.int 0) },
          { name := "invZeroStrictDilutionLeak",
            expr := (v "dilutedStrictDropCount").eq (.int 0) },
          { name := "invParserAndAscentClosure",
            expr := .conj
              [ (v "staleAscentAdmitCount").eq (.int 0),
                (v "lossyParserAdmitCount").eq (.int 0),
                (v "bpeSeamViolationCount").eq (.int 0) ] } ],
      QntSpec.addStepCalls
        [ .call "actThermodynamicRoute" [.str "star_causal_routed_top_m", .int 100, .int 1, .int 299, .int 8, .int 292, .int 1],
          .call "actThermodynamicRoute" [.str "flat_strict_zero_ulp", .int 100, .int 1, .int 299, .int 8, .int 1, .int 1],
          .call "actThermodynamicRoute" [.str "flat_strict_zero_ulp", .int 100, .int 1, .int 299, .int 8, .int 50, .int 1],
          .call "actExtendCausalBranch" [.str "a", .str "branch_1", .int 3],
          .call "actExtendCausalBranch" [.str "a", .str "branch_2", .int 4],
          .call "actAgentMvccCommit" [.str "agent1", .str "doc_x", .int 11, .int 101],
          .call "actAgentMvccCommit" [.str "agent2", .str "doc_y", .int 22, .int 102],
          .call "actDynamicParserIngest" [.str "markdown", .int 1024, .int 1024, .bool true, .bool true],
          .call "actDynamicParserIngest" [.str "org_mode", .int 2048, .int 2048, .bool true, .bool true],
          .call "actDynamicParserIngest" [.str "excel_table", .int 4096, .int 4096, .bool true, .bool true],
          .call "actDynamicParserIngest" [.str "buggy_gap", .int 20, .int 18, .bool false, .bool true],
          .call "actDynamicParserIngest" [.str "buggy_bpe_seam", .int 20, .int 20, .bool true, .bool false],
          .call "actAscentRelateOrRetract" [.bool false, .str "root", .str "a", v "currentEpoch"],
          .call "actAscentRelateOrRetract" [.bool false, .str "a", .str "root", v "currentEpoch"],
          .call "actAscentRelateOrRetract" [.bool true, .str "q", .str "a", v "currentEpoch"],
          .call "actAscentRelateOrRetract" [.bool false, .str "root", .str "a", .int 0] ],
      QntSpec.addActions
        [ { name := "actThermodynamicRoute",
            params :=
              [ { name := "track", ty := .str }, { name := "zRel", ty := .int },
                { name := "zBg", ty := .int }, { name := "nBg", ty := .int },
                { name := "topM", ty := .int }, { name := "droppedMass", ty := .int },
                { name := "qUlpFloor", ty := .int } ],
            guards :=
              [ (v "topM").ge (.int 1),
                ((v "topM").sub (.int 1)).le (v "nBg"),
                (v "zRel").gt (.int 0),
                (v "zBg").ge (.int 0) ],
            postGuardLets :=
              [ ("ok", .call "routingDropAllowed" [v "track", v "droppedMass", v "qUlpFloor"]) ],
            updates :=
              [ ("lastRoutedSharePct",
                  .ite ((v "ok").and ((v "track").eq (.str "star_causal_routed_top_m")))
                    (.call "routedSharePct" [v "zRel", v "zBg", v "topM"])
                    (.ite (v "ok") (.call "flatSharePct" [v "zRel", v "zBg", v "nBg"])
                      (v "lastRoutedSharePct"))) ],
            includeInStep := false },
          { name := "actExtendCausalBranch",
            params := [{ name := "parent", ty := .str }, { name := "child", ty := .str },
                       { name := "childRank", ty := .int }],
            guards := [(v "parent").inSet ((v "c4Ranks").keys)],
            postGuardLets :=
              [ ("pRank", (v "c4Ranks").get (v "parent")),
                ("admissible", ((v "pRank").lt (v "childRank")).and
                  (((v "child").inSet ((v "c4Ranks").keys)).not)) ],
            updates :=
              [ ("c4Ranks", .ite (v "admissible") ((v "c4Ranks").put (v "child") (v "childRank")) (v "c4Ranks")),
                ("c4Edges", .ite (v "admissible")
                  ((v "c4Edges").union (.setLit [.tuple [v "parent", v "child"]]))
                  (v "c4Edges")) ],
            includeInStep := false },
          { name := "actAgentMvccCommit",
            params := [{ name := "agent", ty := .str }, { name := "atom", ty := .str },
                       { name := "newVer", ty := .int }, { name := "slabId", ty := .int }],
            guards :=
              [ (v "agent").inSet ((v "agentSnapshots").keys),
                (v "atom").ne (.str "anchor"),
                ((v "slabId").inSet ((v "retiredSlabs").keys)).not,
                ((v "slabId").inSet (v "reclaimedSlabs")).not ],
            postGuardLets :=
              [ ("prev", (v "agentSnapshots").get (v "agent")),
                ("nextEp", (v "currentEpoch").add (.int 1)) ],
            updates :=
              [ ("agentSnapshots", (v "agentSnapshots").put (v "agent")
                  ((v "prev").put (v "atom") (v "newVer"))),
                ("retiredSlabs", (v "retiredSlabs").put (v "slabId") (v "currentEpoch")),
                ("currentEpoch", v "nextEp") ],
            includeInStep := false },
          { name := "actAdvanceReaderEpochs",
            updates := [("activeReaderEpochs", .setLit [v "currentEpoch"])],
            includeInStep := true },
          { name := "actQsbrReclaim",
            params := [{ name := "slabId", ty := .int, domain := .setLit [.int 101, .int 102] }],
            guards :=
              [ (v "slabId").inSet ((v "retiredSlabs").keys),
                ((v "slabId").inSet (v "reclaimedSlabs")).not ],
            postGuardLets :=
              [ ("retireEp", (v "retiredSlabs").get (v "slabId")),
                ("safe", .call "qsbrSafeToReclaim" [v "retireEp", v "activeReaderEpochs"]) ],
            updates :=
              [ ("reclaimedSlabs", .ite (v "safe")
                  ((v "reclaimedSlabs").union (.setLit [v "slabId"]))
                  (v "reclaimedSlabs")) ],
            includeInStep := true },
          { name := "actDynamicParserIngest",
            params := [{ name := "pluginId", ty := .str }, { name := "totalLen", ty := .int },
                       { name := "spanSum", ty := .int }, { name := "contiguous", ty := .bool },
                       { name := "seamMergeFree", ty := .bool }],
            lets :=
              [ ("valid", ((v "contiguous").and ((v "spanSum").eq (v "totalLen"))).and (v "seamMergeFree")) ],
            updates :=
              [ ("registeredPlugins", .ite (v "valid")
                  ((v "registeredPlugins").union (.setLit [v "pluginId"]))
                  (v "registeredPlugins")) ],
            includeInStep := false },
          { name := "actAscentRelateOrRetract",
            params := [{ name := "isRetract", ty := .bool }, { name := "src", ty := .str },
                       { name := "dst", ty := .str }, { name := "factEpoch", ty := .int }],
            guards :=
              [ (v "src").inSet ((v "c4Ranks").keys),
                (v "dst").inSet ((v "c4Ranks").keys) ],
            postGuardLets :=
              [ ("acyclic", ((v "c4Ranks").get (v "src")).lt ((v "c4Ranks").get (v "dst"))),
                ("fresh", (v "factEpoch").ge (v "minValidEpoch")) ],
            updates :=
              [ ("minValidEpoch", .ite (v "isRetract") (v "currentEpoch") (v "minValidEpoch")),
                ("c4Edges", .ite ((((v "isRetract").not).and (v "acyclic")).and (v "fresh"))
                  ((v "c4Edges").union (.setLit [.tuple [v "src", v "dst"]]))
                  (v "c4Edges")) ],
            includeInStep := false },
          -- Adversarial helper actions (`includeInStep := false` in positive module;
          -- promoted to `step` by red-team delta mutants below!).
          { name := "actBuggyStrictDrop",
            updates := [("dilutedStrictDropCount", (v "dilutedStrictDropCount").add (.int 1))],
            includeInStep := false },
          { name := "actBuggyCycleInject",
            params := [{ name := "src", ty := .str, fixedArg := some (.str "a") },
                       { name := "dst", ty := .str, fixedArg := some (.str "root") }],
            guards := [(v "src").inSet ((v "c4Ranks").keys), (v "dst").inSet ((v "c4Ranks").keys)],
            updates :=
              [ ("c4Edges", (v "c4Edges").union (.setLit [.tuple [v "src", v "dst"]])),
                ("cycleViolationCount", (v "cycleViolationCount").add (.int 1)) ],
            includeInStep := false },
          { name := "actBuggyPrematureReclaim",
            params := [{ name := "slabId", ty := .int, domain := .setLit [.int 101, .int 102] }],
            guards := [(v "slabId").inSet ((v "retiredSlabs").keys)],
            postGuardLets :=
              [ ("unsafe", (QntExpr.call "qsbrSafeToReclaim" [(v "retiredSlabs").get (v "slabId"),
                  v "activeReaderEpochs"]).not) ],
            updates :=
              [ ("reclaimedSlabs", .ite (v "unsafe") ((v "reclaimedSlabs").union (.setLit [v "slabId"])) (v "reclaimedSlabs")),
                ("danglingReadCount", .ite (v "unsafe") ((v "danglingReadCount").add (.int 1)) (v "danglingReadCount")) ],
            includeInStep := false },
          { name := "actBuggyLossyParser",
            updates := [("lossyParserAdmitCount", (v "lossyParserAdmitCount").add (.int 1))],
            includeInStep := false },
          { name := "actBuggyStaleAscent",
            updates := [("staleAscentAdmitCount", (v "staleAscentAdmitCount").add (.int 1))],
            includeInStep := false },
          { name := "actBuggyBpeSeamMerge",
            updates := [("bpeSeamViolationCount", (v "bpeSeamViolationCount").add (.int 1))],
            includeInStep := false } ],
      QntSpec.addHelpers
        [ "val baseSnap: str -> int = Map(\"anchor\" -> 1, \"doc_x\" -> 10, \"doc_y\" -> 20)" ],
      QntSpec.addPureDefs
        [ { name := "flatSharePct",
            params := [("zRel", .int), ("zBg", .int), ("nBg", .int)],
            retTy := .int,
            body := ((QntExpr.int 100).mul (v "zRel")).div ((v "zRel").add ((v "nBg").mul (v "zBg"))) },
          { name := "routedSharePct",
            params := [("zRel", .int), ("zBg", .int), ("topM", .int)],
            retTy := .int,
            body := ((QntExpr.int 100).mul (v "zRel")).div
              ((v "zRel").add (((v "topM").sub (.int 1)).mul (v "zBg"))) },
          { name := "routingDropAllowed",
            params := [("track", .str), ("droppedMass", .int), ("qUlpFloor", .int)],
            retTy := .bool,
            body := .ite ((v "track").eq (.str "flat_strict_zero_ulp"))
              ((v "droppedMass").le (v "qUlpFloor"))
              ((v "track").eq (.str "star_causal_routed_top_m")) },
          { name := "qsbrSafeToReclaim",
            params := [("retireEp", .int), ("readers", .set .int)],
            retTy := .bool,
            body := (v "readers").forall1 "r" ((v "retireEp").lt (v "r")) } ],
      QntSpec.addVars
        [ { name := "currentEpoch", ty := .int, init := .int 1 },
          { name := "minValidEpoch", ty := .int, init := .int 1 },
          { name := "c4Ranks", ty := .map .str .int,
            init := .mapLit [(.str "root", .int 0), (.str "q", .int 1), (.str "a", .int 2)] },
          { name := "c4Edges", ty := .set (.tuple [.str, .str]),
            init := .setLit [.tuple [.str "root", .str "q"], .tuple [.str "q", .str "a"]] },
          { name := "agentSnapshots", ty := .map .str (.map .str .int),
            init := .mapLit [(.str "agent1", v "baseSnap"), (.str "agent2", v "baseSnap")] },
          { name := "activeReaderEpochs", ty := .set .int, init := .setLit [.int 1] },
          { name := "retiredSlabs", ty := .map .int .int, init := .emptyMap },
          { name := "reclaimedSlabs", ty := .set .int, init := .emptySet },
          { name := "registeredPlugins", ty := .set .str, init := .emptySet },
          { name := "lastRoutedSharePct", ty := .int, init := .int 100 },
          { name := "danglingReadCount", ty := .int, init := .int 0 },
          { name := "dilutedStrictDropCount", ty := .int, init := .int 0 },
          { name := "cycleViolationCount", ty := .int, init := .int 0 },
          { name := "staleAscentAdmitCount", ty := .int, init := .int 0 },
          { name := "lossyParserAdmitCount", ty := .int, init := .int 0 },
          { name := "bpeSeamViolationCount", ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_causal_branching_mvcc_and_parser_spec")

/-! ## 2. Six Surgical Red-Team Delta Mutants (Oracle-Preserving) -/

private def promoteMutant (modName actName : String) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [], QntSpec.setActionInStep actName true ]

def neg1StrictDilution : QntSpec := promoteMutant "neg1_strict_dilution_drop" "actBuggyStrictDrop"
def neg2CycleInject : QntSpec := promoteMutant "neg2_cycle_breaks_c4" "actBuggyCycleInject"
def neg3PrematureQsbr : QntSpec := promoteMutant "neg3_premature_qsbr_reclaim" "actBuggyPrematureReclaim"
def neg4LossyParser : QntSpec := promoteMutant "neg4_lossy_dynamic_parser" "actBuggyLossyParser"
def neg5StaleAscent : QntSpec := promoteMutant "neg5_stale_ascent_zombie" "actBuggyStaleAscent"
def neg6BpeSeamMerge : QntSpec := promoteMutant "neg6_bpe_seam_merge" "actBuggyBpeSeamMerge"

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
  relPath := "dev/proofs/quint/inference-context-system/ics_causal_branching_mvcc_and_parser_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsCausalBranchingMvccSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1StrictDilution, neg2CycleInject, neg3PrematureQsbr,
              neg4LossyParser, neg5StaleAscent, neg6BpeSeamMerge]
  deltaBase := some "ics_causal_branching_mvcc_base"

end Kontinuum.QuintProjection.IcsCausalBranchingMvcc
