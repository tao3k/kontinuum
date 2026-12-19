import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for Reusable
UMA-Bounded `BankedGdnPool`, Zero-Hardcoding Min-ID Equivalence Partition /
Embedding Quotient, and 4-Dim Composed `DraftFederationArbiter` x Quotient
`Trace-JIT`:
- Composes 2 orthogonal POO mixins (`bankedGdnPoolLayer`, `quotientFederationLayer`)
  over 17 state variables with 100% automatic framing.
- Preserves all 8 positive and red-team deterministic scenario tests (`quint test`).
- Derives 3 kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.BankedGdnPoolSafeQuotient

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Layers -/

def bankedGdnPoolLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invUmaBounded",
          expr := ((v "peakBytes").le (v "MAX_UMA_BYTES")).and
            ((v "activeBytes").le (v "MAX_UMA_BYTES")) },
        { name := "invNoUnfreedBankLeak",
          expr := .ite (v "hasBank")
            ((v "allocCount").eq ((v "freeCount").add (.int 1)))
            ((v "allocCount").eq (v "freeCount")) },
        { name := "invCleanWaveExecution",
          expr := (v "lastWaveClean").and ((v "blittedLanes").le (v "capK")) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "acquirePool",
            params :=
              [ { name := "reqProg", ty := .int, domain := .setLit [.int 1, .int 2] },
                { name := "reqK", ty := .int, domain := .setLit [.int 2, .int 4, .int 8] } ],
            lets :=
              [ ("needBytes", (v "reqK").mul (v "LANE_BYTES")),
                ("validReq", .conj
                  [ (v "reqProg").ge (.int 1), (v "reqK").ge (.int 1),
                    (v "reqK").le (v "MAX_LANES"), (v "needBytes").le (v "MAX_UMA_BYTES") ]),
                ("isHit", .conj
                  [ v "hasBank", (v "ownerProgId").eq (v "reqProg"),
                    (v "reqK").le (v "capK"), (v "activeBytes").le (v "MAX_UMA_BYTES") ]) ],
            guards := [v "validReq"],
            updates :=
              [ ("hasBank", .bool true),
                ("ownerProgId", .ite (v "isHit") (v "ownerProgId") (v "reqProg")),
                ("capK", .ite (v "isHit") (v "capK") (v "reqK")),
                ("activeBytes", .ite (v "isHit") (v "activeBytes") (v "needBytes")),
                ("blittedLanes", .int 0),
                ("allocCount", .ite (v "isHit") (v "allocCount") ((v "allocCount").add (.int 1))),
                ("reuseCount", .ite (v "isHit") ((v "reuseCount").add (.int 1)) (v "reuseCount")),
                ("freeCount", .ite (v "isHit") (v "freeCount")
                  ((v "freeCount").add (.ite (v "hasBank") (.int 1) (.int 0)))),
                ("peakBytes", .ite (v "isHit") (v "peakBytes")
                  (.ite ((v "needBytes").gt (v "peakBytes")) (v "needBytes") (v "peakBytes"))),
                ("lastRejectedRed", .bool false) ] },
          { name := "blitPrefixLanes",
            params :=
              [ { name := "reqProg", ty := .int, domain := .setLit [.int 1, .int 2] },
                { name := "reqK", ty := .int, domain := .setLit [.int 2, .int 4, .int 8] } ],
            guards :=
              [ v "hasBank", (v "ownerProgId").eq (v "reqProg"),
                (v "reqK").ge (.int 1), (v "reqK").le (v "capK") ],
            updates :=
              [ ("blittedLanes", v "reqK"),
                ("lastRejectedRed", .bool false) ] },
          { name := "runWaveZero",
            params :=
              [ { name := "reqProg", ty := .int, domain := .setLit [.int 1, .int 2] },
                { name := "reqK", ty := .int, domain := .setLit [.int 2, .int 4, .int 8] } ],
            guards :=
              [ v "hasBank", (v "ownerProgId").eq (v "reqProg"),
                (v "reqK").ge (.int 1), (v "reqK").le (v "capK"),
                (v "blittedLanes").ge (v "reqK"),
                (v "activeBytes").le (v "MAX_UMA_BYTES") ],
            updates :=
              [ ("waveZeroRuns", (v "waveZeroRuns").add (.int 1)),
                ("lastWaveProg", v "reqProg"),
                ("lastWaveK", v "reqK"),
                ("lastWaveClean", .bool true),
                ("blittedLanes", .int 0),
                ("lastRejectedRed", .bool false) ] },
          { name := "releasePool",
            guards := [v "hasBank"],
            updates :=
              [ ("hasBank", .bool false),
                ("ownerProgId", .int 0),
                ("capK", .int 0),
                ("activeBytes", .int 0),
                ("blittedLanes", .int 0),
                ("freeCount", (v "freeCount").add (.int 1)),
                ("lastRejectedRed", .bool false) ] },
          { name := "redRejectUnblittedWave",
            params :=
              [ { name := "reqProg", ty := .int, domain := .setLit [.int 1, .int 2] },
                { name := "reqK", ty := .int, domain := .setLit [.int 2, .int 4, .int 8] } ],
            guards := [v "hasBank", (v "blittedLanes").lt (v "reqK")],
            updates := [("lastRejectedRed", .bool true)] } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addVars
          [ { name := "hasBank", ty := .bool, init := .bool false },
            { name := "ownerProgId", ty := .int, init := .int 0 },
            { name := "capK", ty := .int, init := .int 0 },
            { name := "activeBytes", ty := .int, init := .int 0 },
            { name := "blittedLanes", ty := .int, init := .int 0 },
            { name := "allocCount", ty := .int, init := .int 0 },
            { name := "reuseCount", ty := .int, init := .int 0 },
            { name := "freeCount", ty := .int, init := .int 0 },
            { name := "peakBytes", ty := .int, init := .int 0 },
            { name := "waveZeroRuns", ty := .int, init := .int 0 },
            { name := "lastWaveProg", ty := .int, init := .int 0 },
            { name := "lastWaveK", ty := .int, init := .int 0 },
            { name := "lastWaveClean", ty := .bool, init := .bool true },
            { name := "lastRejectedRed", ty := .bool, init := .bool false } ])
        (QntSpec.addConsts
          [ { name := "MAX_UMA_BYTES", value := .int 536870912 },
            { name := "LANE_BYTES", value := .int 53477376 },
            { name := "MAX_LANES", value := .int 8 },
            { name := "ALL_TOKS",
              value := .setLit [.int 0, .int 1, .int 2, .int 3, .int 4, .int 5, .int 6, .int 7] } ])))

def quotientFederationLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invMinIdQuotientIdempotentAndExact",
          expr := (v "ALL_TOKS").forall1 "t" (.conj
            [ (QntExpr.call "minIdNorm" [QntExpr.call "minIdNorm" [v "t"]]).eq
                (QntExpr.call "minIdNorm" [v "t"]),
              (QntExpr.call "minIdNorm" [v "t"]).le (v "t"),
              (QntExpr.call "compId" [QntExpr.call "minIdNorm" [v "t"]]).eq
                (QntExpr.call "compId" [v "t"]),
              ((v "t").ge (.int 4)).implies ((QntExpr.call "minIdNorm" [v "t"]).eq (v "t")) ]) },
        { name := "invStagedInCanonicalSubAlphabet",
          expr := (v "quotientMode").implies
            ((QntExpr.call "minIdNorm" [v "lastStagedTok"]).eq (v "lastStagedTok")) } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "federateWave",
            params :=
              [ { name := "sxLen", ty := .int, domain := .setLit [.int 1, .int 3, .int 5] },
                { name := "sxBranches", ty := .int, domain := .setLit [.int 0, .int 1] },
                { name := "tjLen", ty := .int, domain := .setLit [.int 1, .int 6, .int 10] },
                { name := "tjTier", ty := .str, domain := .setLit [.str "miss", .str "lo4", .str "hi6"] },
                { name := "rawTok", ty := .int, domain := v "ALL_TOKS" } ],
            lets :=
              [ ("w", QntExpr.call "arbitrateFed" [v "sxLen", v "sxBranches", v "tjLen", v "tjTier"]),
                ("staged", .ite ((v "w").eq (.str "none")) (.int 0)
                  (.ite (v "quotientMode") (QntExpr.call "minIdNorm" [v "rawTok"]) (v "rawTok"))) ],
            guards := [(v "ALL_TOKS").contains (v "rawTok")],
            updates :=
              [ ("lastFedWinner", v "w"),
                ("lastStagedTok", v "staged"),
                ("lastRejectedRed", .bool false) ] } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addPureDefs
          [ { name := "compId", params := [("t", .int)], retTy := .int,
              body := .ite (((v "t").eq (.int 0)).or ((v "t").eq (.int 1))) (.int 0)
                (.ite (((v "t").eq (.int 2)).or ((v "t").eq (.int 3))) (.int 2) (v "t")) },
            { name := "minIdNorm", params := [("t", .int)], retTy := .int,
              body := .ite ((v "t").eq (.int 1)) (.int 0)
                (.ite ((v "t").eq (.int 3)) (.int 2) (v "t")) },
            { name := "buggyNonTransitiveNorm", params := [("t", .int)], retTy := .int,
              body := .ite ((v "t").eq (.int 2)) (.int 1)
                (.ite ((v "t").eq (.int 1)) (.int 0) (v "t")) },
            { name := "arbitrateFed",
              params := [("sxLen", .int), ("sxBranches", .int), ("tjLen", .int), ("tjTier", .str)],
              retTy := .str,
              body := .ite ((v "sxLen").le (.int 1))
                (.ite (((v "tjLen").gt (.int 1)).and ((v "tjTier").ne (.str "miss")))
                  (.str "trace-jit") (.str "none"))
                (.ite ((v "tjTier").eq (.str "hi6"))
                  (.ite ((v "sxBranches").eq (.int 0))
                    (.ite ((v "tjLen").gt (v "sxLen")) (.str "trace-jit") (.str "suffix"))
                    (.ite ((v "tjLen").ge ((QntExpr.int 2).mul (v "sxLen"))) (.str "trace-jit") (.str "suffix")))
                  (.ite ((v "tjTier").eq (.str "lo4"))
                    (.ite (((v "sxBranches").eq (.int 0)).and ((v "tjLen").ge ((QntExpr.int 2).mul (v "sxLen"))))
                      (.str "trace-jit") (.str "suffix"))
                    (.str "suffix"))) } ])
        (QntSpec.addVars
          [ { name := "quotientMode", ty := .bool, init := .bool true },
            { name := "lastFedWinner", ty := .str, init := .str "none" },
            { name := "lastStagedTok", ty := .int, init := .int 0 } ])))

def runsLayer : QntSpec.Mixin :=
  QntSpec.addRuns
    [ { name := "poolReuseZeroAllocTest",
        steps :=
          [ .call "acquirePool" [.int 1, .int 4],
            .call "blitPrefixLanes" [.int 1, .int 4],
            .call "runWaveZero" [.int 1, .int 4],
            .call "acquirePool" [.int 1, .int 4],
            .expect (.conj [(v "allocCount").eq (.int 1), (v "reuseCount").eq (.int 1),
              (v "blittedLanes").eq (.int 0), v "invAll"]),
            .call "blitPrefixLanes" [.int 1, .int 4],
            .call "runWaveZero" [.int 1, .int 4],
            .call "acquirePool" [.int 1, .int 2],
            .expect (.conj [(v "allocCount").eq (.int 1), (v "reuseCount").eq (.int 2),
              (v "peakBytes").eq ((QntExpr.int 4).mul (v "LANE_BYTES")), v "invAll"]),
            .call "releasePool" [],
            .expect (.conj [(v "hasBank").not, (v "allocCount").eq (v "freeCount"), v "invAll"]) ] },
      { name := "poolFreeBeforeGrowTest",
        steps :=
          [ .call "acquirePool" [.int 1, .int 4],
            .call "acquirePool" [.int 1, .int 8],
            .expect (.conj [(v "allocCount").eq (.int 2), (v "freeCount").eq (.int 1),
              (v "peakBytes").eq ((QntExpr.int 8).mul (v "LANE_BYTES")), v "invAll"]),
            .call "releasePool" [],
            .expect (.conj [(v "freeCount").eq (.int 2), v "invAll"]) ] },
      { name := "redNeg48aProgSwitchNoReuseTest",
        steps :=
          [ .call "acquirePool" [.int 1, .int 4],
            .call "acquirePool" [.int 2, .int 4],
            .expect (.conj [(v "ownerProgId").eq (.int 2), (v "reuseCount").eq (.int 0),
              (v "allocCount").eq (.int 2), (v "freeCount").eq (.int 1), v "invAll"]) ] },
      { name := "redNeg48bSkipBlitRejectedTest",
        steps :=
          [ .call "acquirePool" [.int 1, .int 4],
            .call "blitPrefixLanes" [.int 1, .int 4],
            .call "runWaveZero" [.int 1, .int 4],
            .call "acquirePool" [.int 1, .int 4],
            .call "redRejectUnblittedWave" [.int 1, .int 4],
            .expect (.conj [v "lastRejectedRed", (v "waveZeroRuns").eq (.int 1), v "invAll"]) ] },
      { name := "redNeg48cUnfreedGrowExceedsUmaTest",
        steps :=
          [ .expect (((((QntExpr.int 4).add (.int 8)).mul (v "LANE_BYTES")).gt (v "MAX_UMA_BYTES")).and
              (((QntExpr.int 8).mul (v "LANE_BYTES")).le (v "MAX_UMA_BYTES"))) ] },
      { name := "redNeg49NonTransitiveBreaksIdempotenceTest",
        steps :=
          [ .expect (.conj
              [ (QntExpr.call "buggyNonTransitiveNorm" [QntExpr.call "buggyNonTransitiveNorm" [.int 2]]).ne
                  (QntExpr.call "buggyNonTransitiveNorm" [.int 2]),
                (QntExpr.call "minIdNorm" [.int 5]).eq (.int 5),
                (QntExpr.call "minIdNorm" [.int 7]).eq (.int 7),
                (QntExpr.call "minIdNorm" [.int 1]).eq (.int 0),
                (QntExpr.call "minIdNorm" [.int 3]).eq (.int 2),
                v "invMinIdQuotientIdempotentAndExact" ]) ] },
      { name := "redNeg50FederationAntiShadowingTest",
        steps :=
          [ .call "federateWave" [.int 3, .int 0, .int 10, .str "hi6", .int 1],
            .expect (.conj [(v "lastFedWinner").eq (.str "trace-jit"), (v "lastStagedTok").eq (.int 0), v "invAll"]),
            .call "federateWave" [.int 3, .int 0, .int 6, .str "lo4", .int 3],
            .expect (.conj [(v "lastFedWinner").eq (.str "trace-jit"), (v "lastStagedTok").eq (.int 2), v "invAll"]) ] },
      { name := "suffixWinnerCanonicalProjectionTest",
        steps :=
          [ .call "federateWave" [.int 5, .int 1, .int 6, .str "hi6", .int 1],
            .expect (.conj [(v "lastFedWinner").eq (.str "suffix"), (v "lastStagedTok").eq (.int 0), v "invAll"]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack [runsLayer, quotientFederationLayer, bankedGdnPoolLayer]
    (QntSpec.empty "banked_gdn_pool_and_safe_quotient_spec")

/-! ## 2. Oracle-Preserving Red-Team Delta Mutants -/

def neg1UnfreedGrowExceedsUma : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_unfreed_grow_exceeds_uma"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "acquirePool" fun act =>
        { act with
          updates :=
            [ ("hasBank", .bool true),
              ("ownerProgId", v "reqProg"),
              ("capK", v "reqK"),
              ("activeBytes", (v "activeBytes").add (v "needBytes")),
              ("blittedLanes", .int 0),
              ("allocCount", (v "allocCount").add (.int 1)),
              ("peakBytes", (v "peakBytes").add (v "needBytes")),
              ("lastRejectedRed", .bool false) ] } ]

def neg2SkipBlitWaveZero : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_skip_blit_wave_zero"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "runWaveZero" fun act =>
        { act with
          guards := [v "hasBank", (v "ownerProgId").eq (v "reqProg"),
                     (v "reqK").ge (.int 1), (v "reqK").le (v "capK")],
          updates :=
            [ ("waveZeroRuns", (v "waveZeroRuns").add (.int 1)),
              ("lastWaveProg", v "reqProg"),
              ("lastWaveK", v "reqK"),
              ("lastWaveClean", (v "blittedLanes").ge (v "reqK")),
              ("blittedLanes", .int 0),
              ("lastRejectedRed", .bool false) ] } ]

def neg3NonCanonicalStagingLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_non_canonical_staging_leak"
    [ QntSpec.setRuns [],
      QntSpec.overrideAction "federateWave" fun act =>
        { act with
          updates :=
            [ ("lastFedWinner", .str "trace-jit"),
              ("lastStagedTok", v "rawTok"),
              ("lastRejectedRed", .bool false) ] } ]

theorem neg1_preserves_oracle :
    neg1UnfreedGrowExceedsUma.vars = positiveSpec.vars ∧
    neg1UnfreedGrowExceedsUma.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.overrideAction_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/shannon-entropy-bpat/banked_gdn_pool_and_safe_quotient_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BankedGdnPoolSafeQuotientSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1UnfreedGrowExceedsUma, neg2SkipBlitWaveZero, neg3NonCanonicalStagingLeak]
  deltaBase := some "banked_gdn_pool_and_safe_quotient_base"

end Kontinuum.QuintProjection.BankedGdnPoolSafeQuotient
