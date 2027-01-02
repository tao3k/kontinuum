import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Full-Line No-Decode Engineering Rules &
POO Policies (`ND-1a..1e`) Serving Authoritative Scientific Laws
(Shannon Predictive Entropy, Hardware Memory-Bandwidth Physics, MVCC/Causal
Consistency & Formal Soundness) (`IcsFullLineNoDecodeClosureSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsFullLineNoDecodeClosure

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure NdTraceState where
  fusedNodes          : Nat
  maxFusedNodes       : Nat
  coldDraftBudget     : Nat
  admittedFacts       : Nat
  missStreak          : Nat
  closedRiskMnats     : Nat
  maxRiskMnats        : Nat
  staleInCut          : Nat
  treeOnGdnErr        : Nat
  oversizeColdFpvErr  : Nat
  draftBeforeSpineErr : Nat
  styleLeakErr        : Nat
  defeatedFactErr     : Nat
  unsafeClosedSetErr  : Nat
  ungroundedTaxErr    : Nat
  lmHeadSliceErr      : Nat

inductive NdEffect where
  | coldFpvLinearWave
  | coldFpvTreeWavePureAttn
  | crystallizeStyleTemplate
  | closedSetShortlistCollapse
  | fanoEscapeClosedSet
  | ungroundedZeroTaxWave
  | tripColdMissBreaker
  | rearmOnEpochAdvance

def ndInv (s : NdTraceState) : Prop :=
  s.fusedNodes ≤ s.maxFusedNodes ∧
  s.closedRiskMnats ≤ s.maxRiskMnats ∧
  s.treeOnGdnErr = 0 ∧
  s.oversizeColdFpvErr = 0 ∧
  s.draftBeforeSpineErr = 0 ∧
  s.styleLeakErr = 0 ∧
  s.defeatedFactErr = 0 ∧
  s.unsafeClosedSetErr = 0 ∧
  s.ungroundedTaxErr = 0 ∧
  s.lmHeadSliceErr = 0

def ndAuth (s : NdTraceState) : NdEffect → Prop
  | .coldFpvLinearWave =>
      48 ≤ s.maxFusedNodes ∧ 1 ≤ s.admittedFacts ∧ s.missStreak < 2
  | .coldFpvTreeWavePureAttn =>
      58 ≤ s.maxFusedNodes ∧ 1 ≤ s.admittedFacts ∧ s.missStreak < 2
  | .crystallizeStyleTemplate =>
      1 ≤ s.admittedFacts
  | .closedSetShortlistCollapse =>
      24 ≤ s.maxFusedNodes ∧ s.staleInCut = 0 ∧ 40 ≤ s.maxRiskMnats
  | .fanoEscapeClosedSet =>
      24 ≤ s.maxFusedNodes
  | .ungroundedZeroTaxWave =>
      24 ≤ s.maxFusedNodes
  | .tripColdMissBreaker =>
      True
  | .rearmOnEpochAdvance =>
      True

def ndTransition (s : NdTraceState) : NdEffect → NdTraceState
  | .coldFpvLinearWave =>
      { s with fusedNodes := 48, coldDraftBudget := 24, missStreak := 0 }
  | .coldFpvTreeWavePureAttn =>
      { s with fusedNodes := 58, coldDraftBudget := 34, missStreak := 0 }
  | .crystallizeStyleTemplate =>
      { s with missStreak := 0 }
  | .closedSetShortlistCollapse =>
      { s with fusedNodes := 24, closedRiskMnats := 40 }
  | .fanoEscapeClosedSet =>
      { s with fusedNodes := 24, closedRiskMnats := 0 }
  | .ungroundedZeroTaxWave =>
      { s with fusedNodes := 24, admittedFacts := 0, coldDraftBudget := 0 }
  | .tripColdMissBreaker =>
      { s with missStreak := 2, coldDraftBudget := 0 }
  | .rearmOnEpochAdvance =>
      { s with admittedFacts := 2, missStreak := 0, coldDraftBudget := 32, staleInCut := 0 }

def ndInit : NdTraceState :=
  { fusedNodes          := 0
    maxFusedNodes       := 64
    coldDraftBudget     := 32
    admittedFacts       := 2
    missStreak          := 0
    closedRiskMnats     := 0
    maxRiskMnats        := 105
    staleInCut          := 0
    treeOnGdnErr        := 0
    oversizeColdFpvErr  := 0
    draftBeforeSpineErr := 0
    styleLeakErr        := 0
    defeatedFactErr     := 0
    unsafeClosedSetErr  := 0
    ungroundedTaxErr    := 0
    lmHeadSliceErr      := 0 }

@[instance_reducible]
def ndProtocol : Protocol NdTraceState NdEffect where
  inv := ndInv
  authorized := ndAuth
  transition := fun s e s' => s' = ndTransition s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hFn, hRk, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    cases e <;> dsimp only [ndInv, ndTransition, ndAuth] at hAuth ⊢
    all_goals
      refine ⟨by omega, by omega, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩

theorem ndInit_sound : ndInv ndInit := by
  dsimp only [ndInv, ndInit]
  refine ⟨by omega, by omega, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem ndProtocol_trace_soundness
    {s0 s1 : NdTraceState} {tr : List NdEffect}
    (hinit : ndProtocol.inv s0)
    (htr : AuthorizedTrace ndProtocol.toEffectSystem s0 tr s1) :
    ndInv s1 :=
  ndProtocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathFullLineNoDecodeClosureRun",
            steps :=
              [ .call "coldFpvLinearWave" [],
                .call "crystallizeStyleTemplate" [],
                .call "coldFpvTreeWavePureAttn" [],
                .call "closedSetShortlistCollapse" [],
                .call "fanoEscapeClosedSet" [],
                .call "ungroundedZeroTaxWave" [],
                .call "tripColdMissBreaker" [],
                .call "rearmOnEpochAdvance" [],
                .expect (.conj
                  [ (v "fusedNodes").le (v "maxFusedNodes"),
                    (v "closedRiskMnats").le (v "maxRiskMnats"),
                    (v "treeOnGdnErr").eq (.int 0),
                    (v "oversizeColdFpvErr").eq (.int 0),
                    (v "draftBeforeSpineErr").eq (.int 0),
                    (v "styleLeakErr").eq (.int 0),
                    (v "defeatedFactErr").eq (.int 0),
                    (v "unsafeClosedSetErr").eq (.int 0),
                    (v "ungroundedTaxErr").eq (.int 0),
                    (v "lmHeadSliceErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "ndFusedAndClosedRiskBoundsInv",
            expr := .conj
              [ (v "fusedNodes").le (v "maxFusedNodes"),
                (v "closedRiskMnats").le (v "maxRiskMnats") ] },
          { name := "zeroNdFaultsInv",
            expr := .conj
              [ (v "treeOnGdnErr").eq (.int 0),
                (v "oversizeColdFpvErr").eq (.int 0),
                (v "draftBeforeSpineErr").eq (.int 0),
                (v "styleLeakErr").eq (.int 0),
                (v "defeatedFactErr").eq (.int 0),
                (v "unsafeClosedSetErr").eq (.int 0),
                (v "ungroundedTaxErr").eq (.int 0),
                (v "lmHeadSliceErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "coldFpvLinearWave",
            guards :=
              [ (v "maxFusedNodes").ge (.int 48),
                (v "admittedFacts").ge (.int 1),
                (v "missStreak").lt (.int 2) ],
            updates :=
              [ ("fusedNodes", .int 48),
                ("coldDraftBudget", .int 24),
                ("missStreak", .int 0) ] },
          { name := "coldFpvTreeWavePureAttn",
            guards :=
              [ (v "maxFusedNodes").ge (.int 58),
                (v "admittedFacts").ge (.int 1),
                (v "missStreak").lt (.int 2) ],
            updates :=
              [ ("fusedNodes", .int 58),
                ("coldDraftBudget", .int 34),
                ("missStreak", .int 0) ] },
          { name := "crystallizeStyleTemplate",
            guards := [ (v "admittedFacts").ge (.int 1) ],
            updates := [ ("missStreak", .int 0) ] },
          { name := "closedSetShortlistCollapse",
            guards :=
              [ (v "maxFusedNodes").ge (.int 24),
                (v "staleInCut").eq (.int 0),
                (v "maxRiskMnats").ge (.int 40) ],
            updates :=
              [ ("fusedNodes", .int 24),
                ("closedRiskMnats", .int 40) ] },
          { name := "fanoEscapeClosedSet",
            guards := [ (v "maxFusedNodes").ge (.int 24) ],
            updates :=
              [ ("fusedNodes", .int 24),
                ("closedRiskMnats", .int 0) ] },
          { name := "ungroundedZeroTaxWave",
            guards := [ (v "maxFusedNodes").ge (.int 24) ],
            updates :=
              [ ("fusedNodes", .int 24),
                ("admittedFacts", .int 0),
                ("coldDraftBudget", .int 0) ] },
          { name := "tripColdMissBreaker",
            guards := [],
            updates :=
              [ ("missStreak", .int 2),
                ("coldDraftBudget", .int 0) ] },
          { name := "rearmOnEpochAdvance",
            guards := [],
            updates :=
              [ ("admittedFacts", .int 2),
                ("missStreak", .int 0),
                ("coldDraftBudget", .int 32),
                ("staleInCut", .int 0) ] } ] ]
    { moduleName := "ics_full_line_nodecode_closure_spec",
      vars :=
        [ { name := "fusedNodes",          ty := .int, init := .int 0 },
          { name := "maxFusedNodes",       ty := .int, init := .int 64 },
          { name := "coldDraftBudget",     ty := .int, init := .int 32 },
          { name := "admittedFacts",       ty := .int, init := .int 2 },
          { name := "missStreak",          ty := .int, init := .int 0 },
          { name := "closedRiskMnats",     ty := .int, init := .int 0 },
          { name := "maxRiskMnats",        ty := .int, init := .int 105 },
          { name := "staleInCut",          ty := .int, init := .int 0 },
          { name := "treeOnGdnErr",        ty := .int, init := .int 0 },
          { name := "oversizeColdFpvErr",  ty := .int, init := .int 0 },
          { name := "draftBeforeSpineErr", ty := .int, init := .int 0 },
          { name := "styleLeakErr",        ty := .int, init := .int 0 },
          { name := "defeatedFactErr",     ty := .int, init := .int 0 },
          { name := "unsafeClosedSetErr",  ty := .int, init := .int 0 },
          { name := "ungroundedTaxErr",    ty := .int, init := .int 0 },
          { name := "lmHeadSliceErr",      ty := .int, init := .int 0 } ],
      actions := [],
      invariants := [],
      runs := [] }

private def mkNeg (modName actName field : String) (val : QntExpr) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction { name := actName, guards := [], updates := [(field, val)] } ]

def neg1TreeOnGdn : QntSpec :=
  mkNeg "neg1_tree_cold_fpv_on_gdn" "attackTreeColdFpvOnGdn" "treeOnGdnErr" (.int 1)

def neg2OversizeColdFpv : QntSpec :=
  mkNeg "neg2_oversize_cold_fpv" "attackOversizeColdFpv" "oversizeColdFpvErr" (.int 1)

def neg3DraftBeforeSpine : QntSpec :=
  mkNeg "neg3_draft_before_spine" "attackDraftBeforeSpine" "draftBeforeSpineErr" (.int 1)

def neg4StyleValueOrTenantLeak : QntSpec :=
  mkNeg "neg4_style_value_or_tenant_leak" "attackStyleValueOrTenantLeak" "styleLeakErr" (.int 1)

def neg5DefeatedFactInColdFpv : QntSpec :=
  mkNeg "neg5_defeated_fact_in_cold_fpv" "attackDefeatedFactInColdFpv" "defeatedFactErr" (.int 1)

def neg6UnsafeClosedSetCollapse : QntSpec :=
  mkNeg "neg6_unsafe_closed_set_collapse" "attackUnsafeClosedSetCollapse" "unsafeClosedSetErr" (.int 1)

def neg7UngroundedDraftTax : QntSpec :=
  mkNeg "neg7_ungrounded_draft_tax" "attackUngroundedDraftTax" "ungroundedTaxErr" (.int 1)

def neg8LmHeadSliceSkipSpine : QntSpec :=
  mkNeg "neg8_lmhead_slice_skip_spine" "attackLmHeadSliceSkipSpine" "lmHeadSliceErr" (.int 1)

theorem neg1_preserves_oracle :
    neg1TreeOnGdn.vars = positiveSpec.vars ∧
    neg1TreeOnGdn.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2OversizeColdFpv.vars = positiveSpec.vars ∧
    neg2OversizeColdFpv.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3DraftBeforeSpine.vars = positiveSpec.vars ∧
    neg3DraftBeforeSpine.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4StyleValueOrTenantLeak.vars = positiveSpec.vars ∧
    neg4StyleValueOrTenantLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5DefeatedFactInColdFpv.vars = positiveSpec.vars ∧
    neg5DefeatedFactInColdFpv.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6UnsafeClosedSetCollapse.vars = positiveSpec.vars ∧
    neg6UnsafeClosedSetCollapse.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7UngroundedDraftTax.vars = positiveSpec.vars ∧
    neg7UngroundedDraftTax.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg8_preserves_oracle :
    neg8LmHeadSliceSkipSpine.vars = positiveSpec.vars ∧
    neg8LmHeadSliceSkipSpine.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_full_line_nodecode_closure_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsFullLineNoDecodeClosureSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1TreeOnGdn,
      neg2OversizeColdFpv,
      neg3DraftBeforeSpine,
      neg4StyleValueOrTenantLeak,
      neg5DefeatedFactInColdFpv,
      neg6UnsafeClosedSetCollapse,
      neg7UngroundedDraftTax,
      neg8LmHeadSliceSkipSpine ]
  deltaBase := some "ics_full_line_nodecode_closure_base"

end Kontinuum.QuintProjection.IcsFullLineNoDecodeClosure
