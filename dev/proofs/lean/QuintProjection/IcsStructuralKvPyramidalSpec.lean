import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for Structural KV-Hit
Lattice & Pyramidal Directed-Affine Super-Block Residency (Inference Context
System):
- 5-Mode Structural KV-Hit Lattice (C4 Prefix, Orthogonal Delta-RoPE, Opt-In
  Measure-Conserving Splice, Causal Diff Splice, Cross-Session Capsule Hit).
- 3-Level Pyramidal Directed-Affine Super-Block Residency scaling 500K..3M
  logical context tokens within a strict 1 GiB Tier-1 GPU budget.
- Closed-Loop Decode <-> Context Resonance with strict hysteresis
  (`PROMOTE_THRESH > FOLD_THRESH`).
- Zero-duplication automatic framing over 16 state variables plus derived
  red-team delta-mutant modules (`emitDeltaSuite`) with kernel-checked oracle
  preservation (`deriveMutant_preserves_oracle`).
-/

namespace Kontinuum.QuintProjection.IcsStructuralKvPyramidal

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Prototype -/

def pyramidalBudgetLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invTier1Bounded",
          expr := (((v "hotPages").ge (.int 0)).and ((v "hotPages").le (v "MAX_HOT_PAGES"))).and
            ((v "tier1TotalBytes").le (v "BUDGET_TIER1_BYTES")) },
        { name := "invPyramidalEnvelopeExact",
          expr := (QntExpr.setLit [.int (-4), .int 4]).forall1 "q"
            (((QntExpr.call "dirAffine" [v "q", .int (-10), .int 10]).ge
              (.call "dirAffine" [v "q", .int 2, .int 10])).and
             ((QntExpr.call "dirAffine" [v "q", .int (-10), .int 10]).ge
              (.call "dirAffine" [v "q", .int (-10), .int (-2)]))) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addHelpers
        [ "val pyramidIdxBytes: int = ((logicalContextToks + 31) / 32) * 2048",
          "val tier1TotalBytes: int = SWA_CONST_BYTES + hotPages * PAGE_BYTES + pyramidIdxBytes" ])
      (LeanPoo.Prototype.compose
        (QntSpec.addPureDefs
          [ { name := "dirAffine",
              params := [("q", .int), ("lo", .int), ("hi", .int)],
              retTy := .int,
              body := .ite ((v "q").ge (.int 0)) ((v "q").mul (v "hi")) ((v "q").mul (v "lo")) },
            { name := "maxInt",
              params := [("a", .int), ("b", .int)],
              retTy := .int,
              body := .ite ((v "a").ge (v "b")) (v "a") (v "b") },
            { name := "minInt",
              params := [("a", .int), ("b", .int)],
              retTy := .int,
              body := .ite ((v "a").le (v "b")) (v "a") (v "b") } ])
        (LeanPoo.Prototype.compose
          (QntSpec.addVars
            [ { name := "activeAnchorHash", ty := .int, init := .int 1001 },
              { name := "logicalContextToks", ty := .int, init := .int 500000 },
              { name := "hotPages", ty := .int, init := .int 1024 },
              { name := "warmPages", ty := .int, init := .int 2048 },
              { name := "coldPackPages", ty := .int, init := .int 8192 },
              { name := "regionTier", ty := .map .int .str,
                init := .mapLit [(.int 1, .str "tier1"), (.int 2, .str "tier2"),
                                 (.int 3, .str "tier3"), (.int 4, .str "tier3")] },
              { name := "regionAnchor", ty := .map .int .int,
                init := .mapLit [(.int 1, .int 1001), (.int 2, .int 1001),
                                 (.int 3, .int 1001), (.int 4, .int 9999)] },
              { name := "regionOrthogonal", ty := .map .int .bool,
                init := .mapLit [(.int 1, .bool true), (.int 2, .bool true),
                                 (.int 3, .bool false), (.int 4, .bool true)] },
              { name := "regionOrigPos", ty := .map .int .int,
                init := .mapLit [(.int 1, .int 4096), (.int 2, .int 50000),
                                 (.int 3, .int 150000), (.int 4, .int 250000)] },
              { name := "regionLogicalPos", ty := .map .int .int,
                init := .mapLit [(.int 1, .int 4096), (.int 2, .int 50000),
                                 (.int 3, .int 150000), (.int 4, .int 250000)] } ])
          (QntSpec.addConsts
            [ { name := "BUDGET_TIER1_BYTES", value := .int 1073741824 },
              { name := "SWA_CONST_BYTES", value := .int 104857600 },
              { name := "PAGE_BYTES", value := .int 131072 },
              { name := "MAX_HOT_PAGES", value := .int 5120 },
              { name := "FOLD_THRESH", value := .int 20 },
              { name := "PROMOTE_THRESH", value := .int 70 },
              { name := "KL_BUDGET_MILLI", value := .int 50 },
              { name := "REGIONS", value := .setLit [.int 1, .int 2, .int 3, .int 4] } ]))))

def structuralHitAndResonanceLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invStructuralDominatesPrefix",
          expr := (v "structuralHitToks").ge (v "prefixHitToks") },
        { name := "invStrictHysteresis",
          expr := (v "PROMOTE_THRESH").gt (v "FOLD_THRESH") },
        { name := "invZeroAgentLeak",
          expr := (v "agentLeakCount").eq (.int 0) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "mountContextScale",
            params := [{ name := "newLen", ty := .int,
                         domain := .setLit [.int 500000, .int 2000000, .int 3000000] }],
            guards := [((v "newLen").ge (.int 500000)).and ((v "newLen").le (.int 3000000))],
            updates :=
              [ ("logicalContextToks", v "newLen"),
                ("coldPackPages", (v "coldPackPages").add (.int 1024)),
                ("lastRejectedRed", .bool false) ] },
          { name := "hitOrthogonalDeltaRope",
            params :=
              [ { name := "rid", ty := .int, domain := v "REGIONS" },
                { name := "newPos", ty := .int, domain := .setLit [.int 8192, .int 220000, .int 1500000] },
                { name := "tokGain", ty := .int, fixedArg := some (.int 50000) } ],
            guards :=
              [ (v "REGIONS").contains (v "rid"),
                (v "newPos").ge (.int 4096),
                (v "tokGain").gt (.int 0),
                ((v "regionAnchor").get (v "rid")).eq (v "activeAnchorHash"),
                (v "regionOrthogonal").get (v "rid"),
                ((v "hotPages").add (.int 16)).le (v "MAX_HOT_PAGES") ],
            updates :=
              [ ("regionLogicalPos", (v "regionLogicalPos").set (v "rid") (v "newPos")),
                ("regionTier", (v "regionTier").set (v "rid") (.str "tier1")),
                ("hotPages", .ite (((v "regionTier").get (v "rid")).eq (.str "tier1"))
                  (v "hotPages") ((v "hotPages").add (.int 16))),
                ("structuralHitToks", (v "structuralHitToks").add (v "tokGain")),
                ("lastHitMode", .str "orthogonal-delta-rope"),
                ("lastRejectedRed", .bool false) ] },
          { name := "hitOptInCausalSplice",
            params :=
              [ { name := "rid", ty := .int, domain := v "REGIONS" },
                { name := "newPos", ty := .int, domain := .setLit [.int 8192, .int 220000, .int 1500000] },
                { name := "tokGain", ty := .int, fixedArg := some (.int 50000) },
                { name := "klMilli", ty := .int, domain := .setLit [.int 10, .int 40, .int 90] } ],
            guards :=
              [ (v "REGIONS").contains (v "rid"),
                (v "verifyTrack").eq (.str "measure-conserving-splice"),
                ((v "regionAnchor").get (v "rid")).eq (v "activeAnchorHash"),
                ((v "regionOrthogonal").get (v "rid")).not,
                (v "klMilli").le (v "KL_BUDGET_MILLI"),
                (v "tokGain").gt (.int 0),
                ((v "hotPages").add (.int 16)).le (v "MAX_HOT_PAGES") ],
            updates :=
              [ ("regionLogicalPos", (v "regionLogicalPos").set (v "rid") (v "newPos")),
                ("regionTier", (v "regionTier").set (v "rid") (.str "tier1")),
                ("hotPages", .ite (((v "regionTier").get (v "rid")).eq (.str "tier1"))
                  (v "hotPages") ((v "hotPages").add (.int 16))),
                ("structuralHitToks", (v "structuralHitToks").add (v "tokGain")),
                ("lastHitMode", .str "opt-in-causal-splice"),
                ("lastRejectedRed", .bool false) ] },
          { name := "hitCausalDiffSplice",
            params := [{ name := "preservedToks", ty := .int, fixedArg := some (.int 490000) }],
            guards := [(v "preservedToks").gt (.int 0)],
            updates :=
              [ ("structuralHitToks", (v "structuralHitToks").add (v "preservedToks")),
                ("lastHitMode", .str "causal-diff-splice"),
                ("lastRejectedRed", .bool false) ] },
          { name := "decodeResonanceFeedback",
            params :=
              [ { name := "rid", ty := .int, domain := v "REGIONS" },
                { name := "heatScore", ty := .int, domain := .setLit [.int 5, .int 45, .int 85] } ],
            guards :=
              [ (v "REGIONS").contains (v "rid"),
                ((v "heatScore").ge (.int 0)).and ((v "heatScore").le (.int 100)) ],
            postGuardLets :=
              [ ("curTier", (v "regionTier").get (v "rid")),
                ("nextTier",
                  .ite (((v "heatScore").ge (v "PROMOTE_THRESH")).and
                        (((v "hotPages").add (.int 16)).le (v "MAX_HOT_PAGES")))
                    (.str "tier1")
                    (.ite ((v "heatScore").le (v "FOLD_THRESH")) (.str "tier3") (v "curTier"))),
                ("deltaHot",
                  .ite (((v "curTier").ne (.str "tier1")).and ((v "nextTier").eq (.str "tier1")))
                    (.int 16)
                    (.ite ((((v "curTier").eq (.str "tier1")).and ((v "nextTier").eq (.str "tier3"))).and
                           ((v "hotPages").ge (.int 16)))
                      (.int (-16))
                      (.int 0))) ],
            updates :=
              [ ("regionTier", (v "regionTier").set (v "rid") (v "nextTier")),
                ("hotPages", (v "hotPages").add (v "deltaHot")),
                ("coldPackPages",
                  .ite (((v "nextTier").eq (.str "tier3")).and ((v "curTier").ne (.str "tier3")))
                    ((v "coldPackPages").add (.int 16))
                    (v "coldPackPages")),
                ("lastRejectedRed", .bool false) ] },
          { name := "switchTrack",
            params := [{ name := "nextTrack", ty := .str,
                         domain := .setLit [.str "strict-zero-ulp", .str "measure-conserving-splice"] }],
            guards := [((v "nextTrack").eq (.str "strict-zero-ulp")).or
                       ((v "nextTrack").eq (.str "measure-conserving-splice"))],
            updates :=
              [ ("verifyTrack", v "nextTrack"),
                ("lastRejectedRed", .bool false) ] },
          { name := "redRejectInvalidRelocation",
            params := [{ name := "rid", ty := .int, domain := v "REGIONS" }],
            guards := [(v "REGIONS").contains (v "rid")],
            postGuardLets :=
              [ ("badAnchor", ((v "regionAnchor").get (v "rid")).ne (v "activeAnchorHash")),
                ("badStrict", ((v "verifyTrack").eq (.str "strict-zero-ulp")).and
                  ((v "regionOrthogonal").get (v "rid")).not) ],
            updates :=
              [ ("lastRejectedRed", .ite ((v "badAnchor").or (v "badStrict")) (.bool true) (v "lastRejectedRed")) ] } ])
      (QntSpec.addVars
        [ { name := "verifyTrack", ty := .str, init := .str "strict-zero-ulp" },
          { name := "prefixHitToks", ty := .int, init := .int 4096 },
          { name := "structuralHitToks", ty := .int, init := .int 4096 },
          { name := "lastHitMode", ty := .str, init := .str "c4-prefix" },
          { name := "lastRejectedRed", ty := .bool, init := .bool false },
          { name := "agentLeakCount", ty := .int, init := .int 0 } ]))

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "orthogonalDeltaRopeZeroPrefixHitTest",
            steps :=
              [ .call "hitOrthogonalDeltaRope" [.int 2, .int 220000, .int 200000],
                .expect (.conj
                  [ (v "lastHitMode").eq (.str "orthogonal-delta-rope"),
                    ((v "regionLogicalPos").get (.int 2)).eq (.int 220000),
                    (v "structuralHitToks").eq (.int 204096),
                    (v "structuralHitToks").gt (v "prefixHitToks"),
                    v "invAll" ]) ] },
          { name := "scaleToThreeMillionBoundedTier1Test",
            steps :=
              [ .call "mountContextScale" [.int 2000000],
                .call "mountContextScale" [.int 3000000],
                .call "hitCausalDiffSplice" [.int 2990000],
                .expect (.conj
                  [ (v "logicalContextToks").eq (.int 3000000),
                    (v "tier1TotalBytes").le (v "BUDGET_TIER1_BYTES"),
                    v "invAll" ]) ] },
          { name := "resonanceDeadbandZeroThrashTest",
            steps :=
              [ .call "decodeResonanceFeedback" [.int 2, .int 45],
                .expect ((((v "regionTier").get (.int 2)).eq (.str "tier2")).and (v "invAll")),
                .call "decodeResonanceFeedback" [.int 2, .int 85],
                .expect ((((v "regionTier").get (.int 2)).eq (.str "tier1")).and (v "invAll")),
                .call "decodeResonanceFeedback" [.int 2, .int 5],
                .expect ((((v "regionTier").get (.int 2)).eq (.str "tier3")).and (v "invAll")) ] },
          { name := "redNegIcs1MeanEnvelopeFalsifiedTest",
            steps :=
              [ .expect ((((QntExpr.int 4).mul (((QntExpr.int 10).add (.int (-10))).div (.int 2))).lt
                  ((QntExpr.int 4).mul (.int 10))).and (v "invPyramidalEnvelopeExact")) ] },
          { name := "redNegIcs2NonOrthogonalStrictRejectedTest",
            steps :=
              [ .call "redRejectInvalidRelocation" [.int 3],
                .expect (.conj [v "lastRejectedRed",
                                (v "structuralHitToks").eq (v "prefixHitToks"),
                                v "invAll"]) ] },
          { name := "redNegIcs3AnchorMismatchRejectedTest",
            steps :=
              [ .call "redRejectInvalidRelocation" [.int 4],
                .expect (.conj [v "lastRejectedRed",
                                (v "structuralHitToks").eq (v "prefixHitToks"),
                                v "invAll"]) ] },
          { name := "redNegIcs4NaiveFlat500kOverflowsTest",
            steps :=
              [ .expect (((((QntExpr.int 30).mul (.int 500000)).mul (.int 4096)).gt (v "BUDGET_TIER1_BYTES")).and
                  ((v "tier1TotalBytes").le (v "BUDGET_TIER1_BYTES"))) ] },
          { name := "optInMeasureConservingSpliceBoundedKlTest",
            steps :=
              [ .call "switchTrack" [.str "measure-conserving-splice"],
                .call "hitOptInCausalSplice" [.int 3, .int 180000, .int 120000, .int 35],
                .expect (.conj
                  [ (v "lastHitMode").eq (.str "opt-in-causal-splice"),
                    (v "structuralHitToks").eq (.int 124096),
                    v "invAll" ]) ] } ],
      structuralHitAndResonanceLayer,
      pyramidalBudgetLayer ]
    (QntSpec.empty "ics_structural_kv_hit_and_pyramidal_residency")

/-! ## 2. Red-Team Negative Mutants (Oracle-Preserving Delta Inheritance) -/

def neg1NaiveFlatTier1Overflow : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_naive_flat_tier1_overflow"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyNaiveFlatMount",
          updates := [("hotPages", (v "MAX_HOT_PAGES").add (.int 256))] } ]

def neg2AgentBoundaryLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_agent_boundary_leak"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAgentInternalLeak",
          updates := [("agentLeakCount", (v "agentLeakCount").add (.int 1))] } ]

theorem neg1_preserves_oracle :
    neg1NaiveFlatTier1Overflow.vars = positiveSpec.vars ∧
    neg1NaiveFlatTier1Overflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2AgentBoundaryLeak.vars = positiveSpec.vars ∧
    neg2AgentBoundaryLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_structural_kv_hit_and_pyramidal_residency.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsStructuralKvPyramidalSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1NaiveFlatTier1Overflow, neg2AgentBoundaryLeak]
  deltaBase := some "ics_structural_kv_pyramidal_base"

end Kontinuum.QuintProjection.IcsStructuralKvPyramidal
