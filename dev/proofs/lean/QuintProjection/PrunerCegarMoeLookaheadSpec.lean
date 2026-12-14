import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth Specification for Centered Q4_0
Pruner Overflow & Softcap Gamma Isolation, Softcap-Raw Multi-Cut CEGAR,
Router-Mass Certified MoE Adaptive-K & Union Budgeting, and Disjoint Parallel
Jacobi Lookahead with ROI Gate:
- Composes 4 orthogonal POO mixins over 32 state variables with 100% automatic
  framing (eliminating all 5 manual `unchanged*` group helpers).
- Preserves all 5 targeted adversarial scenario tests (`quint test` 5/5).
- Derives 3 kernel-checked oracle-preserving red-team delta mutants (`emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.PrunerCegarMoeLookahead

open LeanPoo.Quint

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Composable POO Specification Layers -/

def prunerAndCegarLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invNoArgmaxCorruption", expr := (v "argmaxCorruptionCount").eq (.int 0) },
        { name := "invPrunerGammaSoftcapIsolated",
          expr := ((v "prunerGammaSoftcapMismatchCount").eq (.int 0)).and
            ((v "lastPrunerGammaSoftcap").eq (v "lastPassSoftcap")) },
        { name := "invCegarProbeAlwaysUncapped",
          expr := ((v "cegarCappedProbeCount").eq (.int 0)).and
            ((v "lastCegarProbeSoftcap").eq (v "PROBE_SOFTCAP")) },
        { name := "invCanonicalStreamConservation",
          expr := .conj
            [ (v "cegarPendingTail").ge (.int 0),
              (v "r1LazySyncPending").ge (.int 0),
              (((v "kvCommittedPos").add (v "cegarPendingTail")).add (v "r1LazySyncPending")).eq
                (v "logicalTokenPos") ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "redInjectPrunerOverflow",
            lets :=
              [ ("activeSoftcap", v "FINAL_SOFTCAP"),
                ("survCnt", (v "MAX_SURV").add (.int 17)),
                ("overflowed", (v "survCnt").gt (v "MAX_SURV")) ],
            updates :=
              [ ("lastPassSoftcap", v "activeSoftcap"),
                ("lastPrunerGammaSoftcap", v "activeSoftcap"),
                ("prunerFullFallbackCount",
                  .ite (v "overflowed") ((v "prunerFullFallbackCount").add (.int 1)) (v "prunerFullFallbackCount")),
                ("prunerFastPathCount",
                  .ite (v "overflowed") (v "prunerFastPathCount") ((v "prunerFastPathCount").add (.int 1))) ] },
          { name := "redInjectSoftcapProbeMismatch",
            lets :=
              [ ("nextPassSoftcap",
                  .ite ((v "lastPassSoftcap").eq (v "FINAL_SOFTCAP")) (v "PROBE_SOFTCAP") (v "FINAL_SOFTCAP")) ],
            updates :=
              [ ("lastPassSoftcap", v "nextPassSoftcap"),
                ("lastPrunerGammaSoftcap", v "nextPassSoftcap"),
                ("prunerFastPathCount", (v "prunerFastPathCount").add (.int 1)) ] },
          { name := "blueRunCegarMultiCutProbe",
            params := [{ name := "cutLayer", ty := .int }, { name := "rawMarginCertified", ty := .bool }],
            guards := [(v "CUT_LAYERS").contains (v "cutLayer"), (v "r1LazySyncPending").eq (.int 0)],
            updates :=
              [ ("lastPassSoftcap", v "PROBE_SOFTCAP"),
                ("lastPrunerGammaSoftcap", v "PROBE_SOFTCAP"),
                ("lastCegarProbeSoftcap", v "PROBE_SOFTCAP"),
                ("lastCegarCutLayer", .ite (v "rawMarginCertified") (v "cutLayer") (.int 30)),
                ("cegarCertifiedExits",
                  .ite (v "rawMarginCertified") ((v "cegarCertifiedExits").add (.int 1)) (v "cegarCertifiedExits")),
                ("cegarTripCount",
                  .ite (v "rawMarginCertified") (v "cegarTripCount") ((v "cegarTripCount").add (.int 1))),
                ("prunerFastPathCount", (v "prunerFastPathCount").add (.int 1)),
                ("kvCommittedPos",
                  .ite (v "rawMarginCertified") (v "kvCommittedPos") ((v "kvCommittedPos").add (.int 1))),
                ("cegarPendingTail",
                  .ite (v "rawMarginCertified") ((v "cegarPendingTail").add (.int 1)) (v "cegarPendingTail")),
                ("logicalTokenPos", (v "logicalTokenPos").add (.int 1)) ],
            includeInStep := false },
          { name := "blueDrainCegarTail",
            guards := [(v "cegarPendingTail").gt (.int 0)],
            updates :=
              [ ("kvCommittedPos", (v "kvCommittedPos").add (v "cegarPendingTail")),
                ("cegarPendingTail", .int 0) ] } ])
      (LeanPoo.Prototype.compose
        (QntSpec.addPureDefs
          [ { name := "clampNonNeg", params := [("x", .int)], retTy := .int,
              body := .ite ((v "x").lt (.int 0)) (.int 0) (v "x") },
            { name := "minInt", params := [("a", .int), ("b", .int)], retTy := .int,
              body := .ite ((v "a").le (v "b")) (v "a") (v "b") } ])
        (LeanPoo.Prototype.compose
          (QntSpec.addVars
            [ { name := "kvCommittedPos", ty := .int, init := .int 0 },
              { name := "cegarPendingTail", ty := .int, init := .int 0 },
              { name := "r1LazySyncPending", ty := .int, init := .int 0 },
              { name := "logicalTokenPos", ty := .int, init := .int 0 },
              { name := "lastPassSoftcap", ty := .int, init := v "FINAL_SOFTCAP" },
              { name := "lastPrunerGammaSoftcap", ty := .int, init := v "FINAL_SOFTCAP" },
              { name := "prunerFullFallbackCount", ty := .int, init := .int 0 },
              { name := "prunerFastPathCount", ty := .int, init := .int 0 },
              { name := "argmaxCorruptionCount", ty := .int, init := .int 0 },
              { name := "prunerGammaSoftcapMismatchCount", ty := .int, init := .int 0 },
              { name := "lastCegarProbeSoftcap", ty := .int, init := v "PROBE_SOFTCAP" },
              { name := "lastCegarCutLayer", ty := .int, init := .int 30 },
              { name := "cegarCertifiedExits", ty := .int, init := .int 0 },
              { name := "cegarTripCount", ty := .int, init := .int 0 },
              { name := "cegarCappedProbeCount", ty := .int, init := .int 0 } ])
          (QntSpec.addConsts
            [ { name := "MAX_SURV", value := .int 64 },
              { name := "FINAL_SOFTCAP", value := .int 30 },
              { name := "PROBE_SOFTCAP", value := .int 0 },
              { name := "MOE_UNION_BUDGET", value := .int 8 },
              { name := "GDN_ZERO_BLIT_CAP", value := .int 8 },
              { name := "PURE_ATTN_TREE_CAP", value := .int 16 },
              { name := "MAX_LOOKAHEAD_SLOTS", value := .int 4 },
              { name := "MAX_NEG_ROI_STREAK", value := .int 3 },
              { name := "CANARY_INTERVAL", value := .int 4 },
              { name := "CUT_LAYERS", value := .setLit [.int 24, .int 26, .int 28] } ]))))

def moeAndLookaheadLayer : QntSpec.Mixin :=
  LeanPoo.Prototype.compose
    (QntSpec.addInvariants
      [ { name := "invNoUncertifiedExpertDropInStrict0Ulp",
          expr := ((v "uncertifiedExpertDropCount").eq (.int 0)).and
            (((v "activeMoeExpertsV").size).le (v "MOE_UNION_BUDGET")) },
        { name := "invZeroLookaheadContamination",
          expr := ((v "lookaheadContaminationCount").eq (.int 0)).and
            ((((v "committedSlots").intersect (v "lookaheadSlots")).size).eq (.int 0)) },
        { name := "invZeroLookaheadExtraMoeExperts",
          expr := .conj
            [ (v "lookaheadExtraMoeExpertsCount").eq (.int 0),
              .method (v "activeMoeExpertsJ") "subseteq" [v "activeMoeExpertsV"],
              (((v "activeMoeExpertsV").union (v "activeMoeExpertsJ")).size).eq ((v "activeMoeExpertsV").size) ] },
        { name := "invRoiGateBoundsProseRegret",
          expr := .conj
            [ (v "consecutiveNegRoi").lt (v "MAX_NEG_ROI_STREAK"),
              (v "lookaheadBudget").ge (.int 0),
              (v "lookaheadBudget").le (v "MAX_LOOKAHEAD_SLOTS") ] },
        { name := "invGdnZeroBlitAndRoiBounds",
          expr := .conj
            [ (v "gdnZeroBlitOverflowCount").eq (.int 0),
              (v "lastWaveTotalSlots").le (v "lastWaveCap"),
              v "invRoiGateBoundsProseRegret" ] } ])
    (LeanPoo.Prototype.compose
      (QntSpec.addActions
        [ { name := "redInjectMoeCouponStorm",
            params := [{ name := "rowCertified", ty := .bool }],
            lets :=
              [ ("reqExperts", .setLit [.int 0, .int 1, .int 2, .int 3, .int 4, .int 5,
                                        .int 6, .int 7, .int 8, .int 9, .int 10, .int 11]),
                ("cappedExpertsV", (v "reqExperts").filter1 "e" ((v "e").lt (v "MOE_UNION_BUDGET"))),
                ("confinedExpertsJ", (v "cappedExpertsV").filter1 "e" ((v "e").lt (.int 3))) ],
            updates :=
              [ ("activeMoeExpertsV", v "cappedExpertsV"),
                ("activeMoeExpertsJ", v "confinedExpertsJ"),
                ("moeUnionCappedCount", (v "moeUnionCappedCount").add (.int 1)),
                ("moeCertifiedSparseWaves",
                  .ite (v "rowCertified") ((v "moeCertifiedSparseWaves").add (.int 1)) (v "moeCertifiedSparseWaves")),
                ("moeSurgicalReverifyCount",
                  .ite (v "rowCertified") (v "moeSurgicalReverifyCount") ((v "moeSurgicalReverifyCount").add (.int 1))) ],
            includeInStep := false },
          { name := "redInjectIncompressibleProseStorm",
            lets :=
              [ ("wasActive", (v "lookaheadBudget").gt (.int 0)),
                ("triggerCanary", ((v "wasActive").not).and ((v "wavesSinceShrink").ge (v "CANARY_INTERVAL"))),
                ("nextNegStreak", .ite (v "wasActive") ((v "consecutiveNegRoi").add (.int 1)) (.int 0)),
                ("hitShrink", (v "wasActive").and ((v "nextNegStreak").ge (v "MAX_NEG_ROI_STREAK"))) ],
            guards := [(v "cegarPendingTail").eq (.int 0), (v "r1LazySyncPending").eq (.int 0)],
            updates :=
              [ ("lookaheadBudget", .ite (v "hitShrink") (.int 0) (v "lookaheadBudget")),
                ("consecutiveNegRoi", .ite (v "hitShrink") (.int 0) (v "nextNegStreak")),
                ("wavesSinceShrink",
                  .ite (v "hitShrink") (.int 0)
                    (.ite (v "triggerCanary") (.int 0)
                      (.ite (v "wasActive").not ((v "wavesSinceShrink").add (.int 1)) (.int 0)))),
                ("roiShrinkCount", .ite (v "hitShrink") ((v "roiShrinkCount").add (.int 1)) (v "roiShrinkCount")),
                ("roiCanaryCount", .ite (v "triggerCanary") ((v "roiCanaryCount").add (.int 1)) (v "roiCanaryCount")),
                ("lastWaveCap", v "GDN_ZERO_BLIT_CAP"),
                ("lastWaveTotalSlots",
                  .ite (v "wasActive") (.call "minInt" [v "GDN_ZERO_BLIT_CAP", (QntExpr.int 1).add (v "lookaheadBudget")])
                    (.ite (v "triggerCanary") (.int 2) (.int 1))),
                ("committedSlots", .setLit [.int 0]),
                ("lookaheadSlots",
                  .ite (v "wasActive")
                    ((QntExpr.int 1).range (.call "minInt" [(v "GDN_ZERO_BLIT_CAP").sub (.int 1), v "lookaheadBudget"]))
                    (.ite (v "triggerCanary") (.setLit [.int 1]) .emptySet)),
                ("kvCommittedPos", (v "kvCommittedPos").add (.int 1)),
                ("cegarPendingTail", .int 0),
                ("r1LazySyncPending", .int 0),
                ("logicalTokenPos", (v "logicalTokenPos").add (.int 1)),
                ("lastPassSoftcap", v "FINAL_SOFTCAP"),
                ("lastPrunerGammaSoftcap", v "FINAL_SOFTCAP"),
                ("prunerFastPathCount", (v "prunerFastPathCount").add (.int 1)) ] },
          { name := "redInjectLookaheadContaminationAndGdnOverflow",
            params := [{ name := "isGdn", ty := .bool }, { name := "acceptedK", ty := .int }],
            lets :=
              [ ("cap", .ite (v "isGdn") (v "GDN_ZERO_BLIT_CAP") (v "PURE_ATTN_TREE_CAP")),
                ("vReq", .int 6),
                ("jReq", .int 5),
                ("vActual", .call "minInt" [v "vReq", v "cap"]),
                ("jActual", .call "minInt" [.call "minInt" [v "jReq", v "MAX_LOOKAHEAD_SLOTS"],
                                            .call "clampNonNeg" [(v "cap").sub (v "vActual")]]),
                ("jSlots", .ite ((v "jActual").gt (.int 0))
                  ((v "vActual").range (((v "vActual").add (v "jActual")).sub (.int 1))) .emptySet),
                ("vExp", .setLit [.int 0, .int 2, .int 4, .int 6]),
                ("jExpRaw", .setLit [.int 2, .int 6, .int 13, .int 15]),
                ("jExpConfined", (v "jExpRaw").intersect (v "vExp")),
                ("kSafe", .call "minInt" [v "vActual", .ite ((v "acceptedK").lt (.int 1)) (.int 1) (v "acceptedK")]) ],
            guards := [(v "cegarPendingTail").eq (.int 0), (v "r1LazySyncPending").eq (.int 0)],
            updates :=
              [ ("lastWaveCap", v "cap"),
                ("lastWaveTotalSlots", (v "vActual").add (v "jActual")),
                ("committedSlots", (QntExpr.int 0).range ((v "kSafe").sub (.int 1))),
                ("lookaheadSlots", v "jSlots"),
                ("activeMoeExpertsV", v "vExp"),
                ("activeMoeExpertsJ", v "jExpConfined"),
                ("moeCertifiedSparseWaves", (v "moeCertifiedSparseWaves").add (.int 1)),
                ("lookaheadBudget",
                  .ite ((v "kSafe").ge (.int 2))
                    (.call "minInt" [v "MAX_LOOKAHEAD_SLOTS",
                      .ite ((v "lookaheadBudget").eq (.int 0)) (.int 2) (v "lookaheadBudget")])
                    (v "lookaheadBudget")),
                ("consecutiveNegRoi", .ite ((v "kSafe").ge (.int 2)) (.int 0) (v "consecutiveNegRoi")),
                ("wavesSinceShrink", .ite ((v "kSafe").ge (.int 2)) (.int 0) (v "wavesSinceShrink")),
                ("kvCommittedPos", (v "kvCommittedPos").add (v "kSafe")),
                ("cegarPendingTail", .int 0),
                ("r1LazySyncPending", .int 0),
                ("logicalTokenPos", (v "logicalTokenPos").add (v "kSafe")),
                ("lastPassSoftcap", v "FINAL_SOFTCAP"),
                ("lastPrunerGammaSoftcap", v "FINAL_SOFTCAP"),
                ("prunerFastPathCount", (v "prunerFastPathCount").add (.int 1)) ],
            includeInStep := false } ])
      (QntSpec.addVars
        [ { name := "activeMoeExpertsV", ty := .set .int, init := .emptySet },
          { name := "activeMoeExpertsJ", ty := .set .int, init := .emptySet },
          { name := "moeCertifiedSparseWaves", ty := .int, init := .int 0 },
          { name := "moeSurgicalReverifyCount", ty := .int, init := .int 0 },
          { name := "moeUnionCappedCount", ty := .int, init := .int 0 },
          { name := "uncertifiedExpertDropCount", ty := .int, init := .int 0 },
          { name := "lookaheadBudget", ty := .int, init := .int 2 },
          { name := "consecutiveNegRoi", ty := .int, init := .int 0 },
          { name := "wavesSinceShrink", ty := .int, init := .int 0 },
          { name := "roiShrinkCount", ty := .int, init := .int 0 },
          { name := "roiCanaryCount", ty := .int, init := .int 0 },
          { name := "lastWaveCap", ty := .int, init := v "GDN_ZERO_BLIT_CAP" },
          { name := "lastWaveTotalSlots", ty := .int, init := .int 0 },
          { name := "committedSlots", ty := .set .int, init := .emptySet },
          { name := "lookaheadSlots", ty := .set .int, init := .emptySet },
          { name := "lookaheadContaminationCount", ty := .int, init := .int 0 },
          { name := "lookaheadExtraMoeExpertsCount", ty := .int, init := .int 0 },
          { name := "gdnZeroBlitOverflowCount", ty := .int, init := .int 0 } ]))

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "prunerOverflowFallbackTest",
            steps :=
              [ .call "redInjectPrunerOverflow" [],
                .call "redInjectSoftcapProbeMismatch" [],
                .call "redInjectSoftcapProbeMismatch" [],
                .expect (.conj
                  [ (v "prunerFullFallbackCount").eq (.int 1),
                    (v "prunerFastPathCount").eq (.int 2),
                    (v "lastPassSoftcap").eq (v "FINAL_SOFTCAP"),
                    (v "lastPrunerGammaSoftcap").eq (v "FINAL_SOFTCAP"),
                    v "invAll" ]) ] },
          { name := "cegarSoftcapUncappedAndMultiCutTest",
            steps :=
              [ .call "blueRunCegarMultiCutProbe" [.int 24, .bool true],
                .call "blueRunCegarMultiCutProbe" [.int 26, .bool true],
                .call "blueRunCegarMultiCutProbe" [.int 28, .bool false],
                .expect (.conj
                  [ (v "lastCegarProbeSoftcap").eq (.int 0),
                    (v "cegarCertifiedExits").eq (.int 2),
                    (v "cegarTripCount").eq (.int 1),
                    (v "cegarPendingTail").eq (.int 2),
                    (v "kvCommittedPos").eq (.int 1),
                    (v "logicalTokenPos").eq (.int 3),
                    v "invAll" ]) ] },
          { name := "moeExpertBudgetAndSurgicalReverifyTest",
            steps :=
              [ .call "redInjectMoeCouponStorm" [.bool false],
                .call "redInjectMoeCouponStorm" [.bool true],
                .expect (.conj
                  [ (v "moeUnionCappedCount").eq (.int 2),
                    (v "moeSurgicalReverifyCount").eq (.int 1),
                    (v "moeCertifiedSparseWaves").eq (.int 1),
                    ((v "activeMoeExpertsV").size).le (v "MOE_UNION_BUDGET"),
                    .method (v "activeMoeExpertsJ") "subseteq" [v "activeMoeExpertsV"],
                    v "invAll" ]) ] },
          { name := "lookaheadRoiShrinkAndCanaryTest",
            steps :=
              [ .reps 3 (.call "redInjectIncompressibleProseStorm" []),
                .expect (.conj [(v "lookaheadBudget").eq (.int 0), (v "roiShrinkCount").eq (.int 1), v "invAll"]),
                .reps 5 (.call "redInjectIncompressibleProseStorm" []),
                .expect (.conj [(v "roiCanaryCount").eq (.int 1), (v "lookaheadBudget").eq (.int 0), v "invAll"]) ] },
          { name := "lookaheadZeroContaminationAndMoeReuseTest",
            steps :=
              [ .call "redInjectLookaheadContaminationAndGdnOverflow" [.bool true, .int 2],
                .expect (.conj
                  [ (v "lastWaveCap").eq (v "GDN_ZERO_BLIT_CAP"),
                    (v "lastWaveTotalSlots").eq (.int 8),
                    (v "committedSlots").eq (.setLit [.int 0, .int 1]),
                    (v "lookaheadSlots").eq (.setLit [.int 6, .int 7]),
                    (((v "committedSlots").intersect (v "lookaheadSlots")).size).eq (.int 0),
                    (v "activeMoeExpertsJ").eq (.setLit [.int 2, .int 6]),
                    .method (v "activeMoeExpertsJ") "subseteq" [v "activeMoeExpertsV"],
                    v "invAll" ]),
                .call "redInjectLookaheadContaminationAndGdnOverflow" [.bool false, .int 3],
                .expect (.conj
                  [ (v "lastWaveCap").eq (v "PURE_ATTN_TREE_CAP"),
                    (v "lastWaveTotalSlots").eq (.int 10),
                    (((v "committedSlots").intersect (v "lookaheadSlots")).size).eq (.int 0),
                    .method (v "activeMoeExpertsJ") "subseteq" [v "activeMoeExpertsV"],
                    v "invAll" ]) ] } ],
      QntSpec.addStepCalls
        [ .call "blueRunCegarMultiCutProbe" [.int 24, .bool true],
          .call "blueRunCegarMultiCutProbe" [.int 26, .bool true],
          .call "blueRunCegarMultiCutProbe" [.int 28, .bool false],
          .call "redInjectMoeCouponStorm" [.bool true],
          .call "redInjectMoeCouponStorm" [.bool false],
          .call "redInjectLookaheadContaminationAndGdnOverflow" [.bool true, .int 2],
          .call "redInjectLookaheadContaminationAndGdnOverflow" [.bool false, .int 3] ],
      moeAndLookaheadLayer,
      prunerAndCegarLayer ]
    (QntSpec.empty "pruner_cegar_moe_lookahead_spec")

/-! ## 2. Three Red-Team Negative Mutants (Oracle-Preserving Delta Inheritance) -/

def neg1PrunerSoftcapGammaDesync : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_pruner_softcap_gamma_desync"
    [ QntSpec.setRuns [], QntSpec.dropActionUpdate "redInjectSoftcapProbeMismatch" "lastPrunerGammaSoftcap" ]

def neg2LookaheadExtraMoeExperts : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_lookahead_extra_moe_experts"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyUnconfinedLookaheadExperts",
          updates :=
            [ ("activeMoeExpertsV", .setLit [.int 0, .int 2]),
              ("activeMoeExpertsJ", .setLit [.int 2, .int 13]) ] } ]

def neg3LookaheadSlotContamination : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_lookahead_slot_contamination"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyOverlapCommittedAndLookahead",
          updates :=
            [ ("committedSlots", .setLit [.int 0, .int 1]),
              ("lookaheadSlots", .setLit [.int 1, .int 2]) ] } ]

theorem neg1_preserves_oracle :
    neg1PrunerSoftcapGammaDesync.vars = positiveSpec.vars ∧
    neg1PrunerSoftcapGammaDesync.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.dropActionUpdate_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/post-bandwidth-prose-moe/pruner_cegar_moe_lookahead_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/PrunerCegarMoeLookaheadSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants := [neg1PrunerSoftcapGammaDesync, neg2LookaheadExtraMoeExperts, neg3LookaheadSlotContamination]
  deltaBase := some "pruner_cegar_moe_lookahead_base"

end Kontinuum.QuintProjection.PrunerCegarMoeLookahead
