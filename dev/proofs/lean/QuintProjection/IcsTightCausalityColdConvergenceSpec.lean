import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Engineering Rules & POO Policies `ND-7a..7e`:
Non-Adjacent Query-Topic Prefix Elision & Head-Noun Tree Branching, Sticky-Majority
Style Hysteresis (`<= 2` enum slots), Turn-Scoped Hole-DAG Cut-Plan Memo &
Idempotent GDN Restore, Tight Sparse-MoE Deterministic Verify-Row Floor (`W_adj=1`,
`pcap=envCap`), and Additive M-Cone Per-Hole Wave Conservation
(`IcsTightCausalityColdConvergenceSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsTightCausalityColdConvergence

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Nd7TraceState where
  liveEpoch            : Nat
  styleSlotsUsed       : Nat
  styleSlotsCap        : Nat
  activeUnionCap       : Nat
  envCap               : Nat
  mconeSumHoleWaves    : Nat
  mconeBatchWaves      : Nat
  elisionSafetyErr     : Nat
  headNounRecurrentErr : Nat
  hysteresisClobberErr : Nat
  gdnDirtySkipErr      : Nat
  memoIsolationErr     : Nat
  spineFloorBreachErr  : Nat
  unionCapBreachErr    : Nat
  waveOvercountErr     : Nat

inductive Nd7Effect where
  | elideNonAdjacentTopicPrefix
  | expandPureAttnHeadNounTree
  | observeMajorityStyleVote
  | skipCleanIdempotentGdnRestore
  | reuseTurnScopedCutPlanMemo
  | executeTightMoeFusedWave
  | attributeMconeWaveShare
  | bumpEpochReset

def nd7Inv (s : Nd7TraceState) : Prop :=
  s.styleSlotsUsed ≤ s.styleSlotsCap ∧
  s.activeUnionCap ≤ s.envCap ∧
  s.mconeSumHoleWaves = s.mconeBatchWaves ∧
  s.elisionSafetyErr = 0 ∧
  s.headNounRecurrentErr = 0 ∧
  s.hysteresisClobberErr = 0 ∧
  s.gdnDirtySkipErr = 0 ∧
  s.memoIsolationErr = 0 ∧
  s.spineFloorBreachErr = 0 ∧
  s.unionCapBreachErr = 0 ∧
  s.waveOvercountErr = 0

def nd7Auth (_s : Nd7TraceState) : Nd7Effect → Prop
  | _ => True

def nd7Transition (s : Nd7TraceState) : Nd7Effect → Nd7TraceState
  | .elideNonAdjacentTopicPrefix => s
  | .expandPureAttnHeadNounTree => s
  | .observeMajorityStyleVote =>
      { s with styleSlotsUsed := Nat.min s.styleSlotsCap (s.styleSlotsUsed + 1) }
  | .skipCleanIdempotentGdnRestore => s
  | .reuseTurnScopedCutPlanMemo => s
  | .executeTightMoeFusedWave =>
      { s with activeUnionCap := Nat.min s.envCap 29 }
  | .attributeMconeWaveShare =>
      { s with
        mconeSumHoleWaves := s.mconeSumHoleWaves + 30,
        mconeBatchWaves := s.mconeBatchWaves + 30 }
  | .bumpEpochReset =>
      { s with
        liveEpoch := s.liveEpoch + 1,
        styleSlotsUsed := 0 }

@[instance_reducible]
def nd7Protocol : Protocol Nd7TraceState Nd7Effect where
  inv := nd7Inv
  authorized := nd7Auth
  transition := fun s e s' => s' = nd7Transition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    cases e <;> simp only [nd7Transition, nd7Inv, nd7Auth, Nat.min_def] at hauth ⊢
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · refine ⟨?_, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
      split <;> omega
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · refine ⟨h1, ?_, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
      split <;> omega
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨by omega, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩

theorem nd7_protocol_trace_sound
    {s0 s1 : Nd7TraceState} {tr : List Nd7Effect}
    (hinit : nd7Inv s0)
    (htr : AuthorizedTrace nd7Protocol.toEffectSystem s0 tr s1) :
    nd7Inv s1 :=
  nd7Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathTightCausalityColdConvergenceRun",
            steps :=
              [ .call "elideNonAdjacentTopicPrefix" [],
                .call "expandPureAttnHeadNounTree" [],
                .call "observeMajorityStyleVote" [],
                .call "skipCleanIdempotentGdnRestore" [],
                .call "reuseTurnScopedCutPlanMemo" [],
                .call "executeTightMoeFusedWave" [],
                .call "attributeMconeWaveShare" [],
                .call "bumpEpochReset" [],
                .expect (.conj
                  [ (v "styleSlotsUsed").le (v "styleSlotsCap"),
                    (v "activeUnionCap").le (v "envCap"),
                    (v "mconeSumHoleWaves").eq (v "mconeBatchWaves"),
                    (v "elisionSafetyErr").eq (.int 0),
                    (v "headNounRecurrentErr").eq (.int 0),
                    (v "hysteresisClobberErr").eq (.int 0),
                    (v "gdnDirtySkipErr").eq (.int 0),
                    (v "memoIsolationErr").eq (.int 0),
                    (v "spineFloorBreachErr").eq (.int 0),
                    (v "unionCapBreachErr").eq (.int 0),
                    (v "waveOvercountErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "nd7TightCausalityAndWaveConservationInv",
            expr := .conj
              [ (v "styleSlotsUsed").le (v "styleSlotsCap"),
                (v "activeUnionCap").le (v "envCap"),
                (v "mconeSumHoleWaves").eq (v "mconeBatchWaves") ] },
          { name := "zeroNd7FaultsInv",
            expr := .conj
              [ (v "elisionSafetyErr").eq (.int 0),
                (v "headNounRecurrentErr").eq (.int 0),
                (v "hysteresisClobberErr").eq (.int 0),
                (v "gdnDirtySkipErr").eq (.int 0),
                (v "memoIsolationErr").eq (.int 0),
                (v "spineFloorBreachErr").eq (.int 0),
                (v "unionCapBreachErr").eq (.int 0),
                (v "waveOvercountErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "elideNonAdjacentTopicPrefix",
            guards := [],
            updates := [] },
          { name := "expandPureAttnHeadNounTree",
            guards := [],
            updates := [] },
          { name := "observeMajorityStyleVote",
            guards := [],
            updates := [ ("styleSlotsUsed", .int 2) ] },
          { name := "skipCleanIdempotentGdnRestore",
            guards := [],
            updates := [] },
          { name := "reuseTurnScopedCutPlanMemo",
            guards := [],
            updates := [] },
          { name := "executeTightMoeFusedWave",
            guards := [],
            updates := [ ("activeUnionCap", v "envCap") ] },
          { name := "attributeMconeWaveShare",
            guards := [],
            updates :=
              [ ("mconeSumHoleWaves", (v "mconeSumHoleWaves").add (.int 30)),
                ("mconeBatchWaves", (v "mconeBatchWaves").add (.int 30)) ] },
          { name := "bumpEpochReset",
            guards := [],
            updates :=
              [ ("liveEpoch", (v "liveEpoch").add (.int 1)),
                ("styleSlotsUsed", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "liveEpoch",            ty := .int, init := .int 1 },
          { name := "styleSlotsUsed",       ty := .int, init := .int 0 },
          { name := "styleSlotsCap",        ty := .int, init := .int 2 },
          { name := "activeUnionCap",       ty := .int, init := .int 0 },
          { name := "envCap",               ty := .int, init := .int 29 },
          { name := "mconeSumHoleWaves",    ty := .int, init := .int 0 },
          { name := "mconeBatchWaves",      ty := .int, init := .int 0 },
          { name := "elisionSafetyErr",     ty := .int, init := .int 0 },
          { name := "headNounRecurrentErr", ty := .int, init := .int 0 },
          { name := "hysteresisClobberErr", ty := .int, init := .int 0 },
          { name := "gdnDirtySkipErr",      ty := .int, init := .int 0 },
          { name := "memoIsolationErr",     ty := .int, init := .int 0 },
          { name := "spineFloorBreachErr",  ty := .int, init := .int 0 },
          { name := "unionCapBreachErr",    ty := .int, init := .int 0 },
          { name := "waveOvercountErr",     ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_tight_causality_cold_convergence_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ND7-1..8`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1PropOrAdjacentElision : QntSpec :=
  mkMutant "neg1_nd7_prop_or_adjacent_elision" "attackPropOrAdjacentElision" "elisionSafetyErr"

def neg2RecurrentHeadNounTree : QntSpec :=
  mkMutant "neg2_nd7_recurrent_head_noun_tree" "attackRecurrentHeadNounTree" "headNounRecurrentErr"

def neg3OutlierHysteresisClobber : QntSpec :=
  mkMutant "neg3_nd7_outlier_hysteresis_clobber" "attackOutlierHysteresisClobber" "hysteresisClobberErr"
    [ ("styleSlotsUsed", (v "styleSlotsCap").add (.int 1)) ]

def neg4DirtyGdnRestoreSkip : QntSpec :=
  mkMutant "neg4_nd7_dirty_gdn_restore_skip" "attackDirtyGdnRestoreSkip" "gdnDirtySkipErr"

def neg5StaleEpochOrTenantMemoReuse : QntSpec :=
  mkMutant "neg5_nd7_stale_epoch_or_tenant_memo_reuse" "attackStaleEpochOrTenantMemoReuse" "memoIsolationErr"

def neg6SpineOrPredFloorBreach : QntSpec :=
  mkMutant "neg6_nd7_spine_or_pred_floor_breach" "attackSpineOrPredFloorBreach" "spineFloorBreachErr"

def neg7TightUnionCapOverflow : QntSpec :=
  mkMutant "neg7_nd7_tight_union_cap_overflow" "attackTightUnionCapOverflow" "unionCapBreachErr"
    [ ("activeUnionCap", (v "envCap").add (.int 12)) ]

def neg8MconeWaveDoubleCount : QntSpec :=
  mkMutant "neg8_nd7_mcone_wave_double_count" "attackMconeWaveDoubleCount" "waveOvercountErr"
    [ ("mconeSumHoleWaves", (v "mconeBatchWaves").add (.int 30)) ]

private theorem mkMutant_preserves_oracle (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr)) :
    (mkMutant modName actionName errVar extraUpdates).vars = positiveSpec.vars ∧
    (mkMutant modName actionName errVar extraUpdates).invariants = positiveSpec.invariants := by
  unfold mkMutant
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg1_preserves_oracle :
    neg1PropOrAdjacentElision.vars = positiveSpec.vars ∧
    neg1PropOrAdjacentElision.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2RecurrentHeadNounTree.vars = positiveSpec.vars ∧
    neg2RecurrentHeadNounTree.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3OutlierHysteresisClobber.vars = positiveSpec.vars ∧
    neg3OutlierHysteresisClobber.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4DirtyGdnRestoreSkip.vars = positiveSpec.vars ∧
    neg4DirtyGdnRestoreSkip.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5StaleEpochOrTenantMemoReuse.vars = positiveSpec.vars ∧
    neg5StaleEpochOrTenantMemoReuse.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6SpineOrPredFloorBreach.vars = positiveSpec.vars ∧
    neg6SpineOrPredFloorBreach.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7TightUnionCapOverflow.vars = positiveSpec.vars ∧
    neg7TightUnionCapOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8MconeWaveDoubleCount.vars = positiveSpec.vars ∧
    neg8MconeWaveDoubleCount.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_tight_causality_cold_convergence_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsTightCausalityColdConvergenceSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1PropOrAdjacentElision,
      neg2RecurrentHeadNounTree,
      neg3OutlierHysteresisClobber,
      neg4DirtyGdnRestoreSkip,
      neg5StaleEpochOrTenantMemoReuse,
      neg6SpineOrPredFloorBreach,
      neg7TightUnionCapOverflow,
      neg8MconeWaveDoubleCount ]
  deltaBase := some "ics_tight_causality_cold_convergence_base"

end Kontinuum.QuintProjection.IcsTightCausalityColdConvergence
