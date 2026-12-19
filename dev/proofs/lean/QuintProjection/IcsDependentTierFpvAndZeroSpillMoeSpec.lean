import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Dependent-Tier Single-Hole Direct `FPV`
Promotion, Multi-Lane `M-Cone` Shared-Stem Prefix Folding, Tight-MoE
Layer-Union Staging-Fit (`nw = 1`) & Cut-Digest Drafter Memoization (`ND-4a..4e`)
(`IcsDependentTierFpvAndZeroSpillMoeSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsDependentTierFpvAndZeroSpillMoe

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Nd4TraceState where
  liveEpoch            : Nat
  seededEpoch          : Nat
  activeCutLen         : Nat
  posAfterRestore      : Nat
  nd4Waves             : Nat
  nd3SerialWaves       : Nat
  layerUniqueCold      : Nat
  stageCap             : Nat
  multiHoleFpvErr      : Nat
  stalePromoteErr      : Nat
  emptyTailFoldErr     : Nat
  zeroUlpShedErr       : Nat
  protectedDropErr     : Nat
  hardFloorUnderErr    : Nat
  staleDrafterHitErr   : Nat
  cutRewindDriftErr    : Nat

inductive Nd4Effect where
  | promoteSingleHoleWarmFpv
  | promoteSingleHoleColdFpv
  | mconeFoldSharedStemBatch
  | layerUnionStagingFit
  | zeroUlpExactFusedWave
  | reuseCutDrafterMemo
  | bumpEpochAndFlushDrafter
  | resetTurnCounters

def nd4Inv (s : Nd4TraceState) : Prop :=
  s.seededEpoch ≤ s.liveEpoch ∧
  s.posAfterRestore = s.activeCutLen ∧
  s.nd4Waves ≤ s.nd3SerialWaves ∧
  s.layerUniqueCold ≤ s.stageCap ∧
  s.multiHoleFpvErr = 0 ∧
  s.stalePromoteErr = 0 ∧
  s.emptyTailFoldErr = 0 ∧
  s.zeroUlpShedErr = 0 ∧
  s.protectedDropErr = 0 ∧
  s.hardFloorUnderErr = 0 ∧
  s.staleDrafterHitErr = 0 ∧
  s.cutRewindDriftErr = 0

def nd4Auth (_s : Nd4TraceState) : Nd4Effect → Prop
  | _ => True

def nd4Transition (s : Nd4TraceState) : Nd4Effect → Nd4TraceState
  | .promoteSingleHoleWarmFpv =>
      { s with
        nd4Waves := s.nd4Waves + 1,
        nd3SerialWaves := s.nd3SerialWaves + 9,
        posAfterRestore := s.activeCutLen }
  | .promoteSingleHoleColdFpv =>
      { s with
        nd4Waves := s.nd4Waves + 3,
        nd3SerialWaves := s.nd3SerialWaves + 9,
        posAfterRestore := s.activeCutLen }
  | .mconeFoldSharedStemBatch =>
      { s with
        nd4Waves := s.nd4Waves + 4,
        nd3SerialWaves := s.nd3SerialWaves + 10,
        posAfterRestore := s.activeCutLen }
  | .layerUnionStagingFit =>
      { s with layerUniqueCold := Nat.min s.layerUniqueCold s.stageCap }
  | .zeroUlpExactFusedWave =>
      { s with
        nd4Waves := s.nd4Waves + 1,
        nd3SerialWaves := s.nd3SerialWaves + 1 }
  | .reuseCutDrafterMemo =>
      { s with seededEpoch := s.liveEpoch }
  | .bumpEpochAndFlushDrafter =>
      { s with
        liveEpoch := s.liveEpoch + 1,
        seededEpoch := s.liveEpoch + 1 }
  | .resetTurnCounters =>
      { s with
        nd4Waves := 0,
        nd3SerialWaves := 0,
        posAfterRestore := s.activeCutLen }

@[instance_reducible]
def nd4Protocol : Protocol Nd4TraceState Nd4Effect where
  inv := nd4Inv
  authorized := nd4Auth
  transition := fun s e s' => s' = nd4Transition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    cases e <;> simp only [nd4Transition, nd4Inv, nd4Auth, Nat.min_def] at hauth ⊢
    · exact ⟨h1, trivial, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h1, trivial, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h1, trivial, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · refine ⟨h1, h2, h3, ?_, h5, h6, h7, h8, h9, h10, h11, h12⟩
      split <;> omega
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨by omega, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨by omega, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h1, trivial, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩

theorem nd4_protocol_trace_sound
    {s0 s1 : Nd4TraceState} {tr : List Nd4Effect}
    (hinit : nd4Inv s0)
    (htr : AuthorizedTrace nd4Protocol.toEffectSystem s0 tr s1) :
    nd4Inv s1 :=
  nd4Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathDependentTierFpvZeroSpillRun",
            steps :=
              [ .call "reuseCutDrafterMemo" [],
                .call "promoteSingleHoleColdFpv" [],
                .call "layerUnionStagingFit" [],
                .call "promoteSingleHoleWarmFpv" [],
                .call "mconeFoldSharedStemBatch" [],
                .call "zeroUlpExactFusedWave" [],
                .call "bumpEpochAndFlushDrafter" [],
                .call "resetTurnCounters" [],
                .expect (.conj
                  [ (v "seededEpoch").le (v "liveEpoch"),
                    (v "posAfterRestore").eq (v "activeCutLen"),
                    (v "nd4Waves").le (v "nd3SerialWaves"),
                    (v "layerUniqueCold").le (v "stageCap"),
                    (v "multiHoleFpvErr").eq (.int 0),
                    (v "stalePromoteErr").eq (.int 0),
                    (v "emptyTailFoldErr").eq (.int 0),
                    (v "zeroUlpShedErr").eq (.int 0),
                    (v "protectedDropErr").eq (.int 0),
                    (v "hardFloorUnderErr").eq (.int 0),
                    (v "staleDrafterHitErr").eq (.int 0),
                    (v "cutRewindDriftErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "nd4WaveCollapseAndStagingFitInv",
            expr := .conj
              [ (v "seededEpoch").le (v "liveEpoch"),
                (v "posAfterRestore").eq (v "activeCutLen"),
                (v "nd4Waves").le (v "nd3SerialWaves"),
                (v "layerUniqueCold").le (v "stageCap") ] },
          { name := "zeroNd4FaultsInv",
            expr := .conj
              [ (v "multiHoleFpvErr").eq (.int 0),
                (v "stalePromoteErr").eq (.int 0),
                (v "emptyTailFoldErr").eq (.int 0),
                (v "zeroUlpShedErr").eq (.int 0),
                (v "protectedDropErr").eq (.int 0),
                (v "hardFloorUnderErr").eq (.int 0),
                (v "staleDrafterHitErr").eq (.int 0),
                (v "cutRewindDriftErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "promoteSingleHoleWarmFpv",
            guards := [],
            updates :=
              [ ("nd4Waves", (v "nd4Waves").add (.int 1)),
                ("nd3SerialWaves", (v "nd3SerialWaves").add (.int 9)),
                ("posAfterRestore", v "activeCutLen") ] },
          { name := "promoteSingleHoleColdFpv",
            guards := [],
            updates :=
              [ ("nd4Waves", (v "nd4Waves").add (.int 3)),
                ("nd3SerialWaves", (v "nd3SerialWaves").add (.int 9)),
                ("posAfterRestore", v "activeCutLen") ] },
          { name := "mconeFoldSharedStemBatch",
            guards := [],
            updates :=
              [ ("nd4Waves", (v "nd4Waves").add (.int 4)),
                ("nd3SerialWaves", (v "nd3SerialWaves").add (.int 10)),
                ("posAfterRestore", v "activeCutLen") ] },
          { name := "layerUnionStagingFit",
            guards := [],
            updates := [ ("layerUniqueCold", v "stageCap") ] },
          { name := "zeroUlpExactFusedWave",
            guards := [],
            updates :=
              [ ("nd4Waves", (v "nd4Waves").add (.int 1)),
                ("nd3SerialWaves", (v "nd3SerialWaves").add (.int 1)) ] },
          { name := "reuseCutDrafterMemo",
            guards := [ (v "seededEpoch").eq (v "liveEpoch") ],
            updates := [ ("seededEpoch", v "liveEpoch") ] },
          { name := "bumpEpochAndFlushDrafter",
            guards := [],
            updates :=
              [ ("liveEpoch", (v "liveEpoch").add (.int 1)),
                ("seededEpoch", (v "liveEpoch").add (.int 1)) ] },
          { name := "resetTurnCounters",
            guards := [],
            updates :=
              [ ("nd4Waves", .int 0),
                ("nd3SerialWaves", .int 0),
                ("posAfterRestore", v "activeCutLen") ] } ],
      QntSpec.addVars
        [ { name := "liveEpoch",          ty := .int, init := .int 1 },
          { name := "seededEpoch",        ty := .int, init := .int 1 },
          { name := "activeCutLen",       ty := .int, init := .int 512 },
          { name := "posAfterRestore",    ty := .int, init := .int 512 },
          { name := "nd4Waves",           ty := .int, init := .int 0 },
          { name := "nd3SerialWaves",     ty := .int, init := .int 0 },
          { name := "layerUniqueCold",    ty := .int, init := .int 48 },
          { name := "stageCap",           ty := .int, init := .int 48 },
          { name := "multiHoleFpvErr",    ty := .int, init := .int 0 },
          { name := "stalePromoteErr",    ty := .int, init := .int 0 },
          { name := "emptyTailFoldErr",   ty := .int, init := .int 0 },
          { name := "zeroUlpShedErr",     ty := .int, init := .int 0 },
          { name := "protectedDropErr",   ty := .int, init := .int 0 },
          { name := "hardFloorUnderErr",  ty := .int, init := .int 0 },
          { name := "staleDrafterHitErr", ty := .int, init := .int 0 },
          { name := "cutRewindDriftErr",  ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_dependent_tier_fpv_and_zero_spill_moe_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ND4-1..8`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1MultiHoleFpvPromote : QntSpec :=
  mkMutant "neg1_nd4_multi_hole_fpv_promote" "attackMultiHoleFpvPromote" "multiHoleFpvErr"

def neg2StaleCutFpvPromote : QntSpec :=
  mkMutant "neg2_nd4_stale_cut_fpv_promote" "attackStaleCutFpvPromote" "stalePromoteErr"

def neg3EmptyTailStemFold : QntSpec :=
  mkMutant "neg3_nd4_empty_tail_stem_fold" "attackEmptyTailStemFold" "emptyTailFoldErr"

def neg4ZeroUlpUnionShed : QntSpec :=
  mkMutant "neg4_nd4_zero_ulp_union_shed" "attackZeroUlpUnionShed" "zeroUlpShedErr"

def neg5ProtectedRoleDrop : QntSpec :=
  mkMutant "neg5_nd4_protected_role_drop" "attackProtectedRoleDrop" "protectedDropErr"

def neg6HardFloorUnderflow : QntSpec :=
  mkMutant "neg6_nd4_hard_floor_underflow" "attackHardFloorUnderflow" "hardFloorUnderErr"
    [ ("layerUniqueCold", .int 60) ]

def neg7StaleDrafterReuse : QntSpec :=
  mkMutant "neg7_nd4_stale_drafter_reuse" "attackStaleDrafterReuse" "staleDrafterHitErr"
    [ ("seededEpoch", .int 99) ]

def neg8CutRewindDrift : QntSpec :=
  mkMutant "neg8_nd4_cut_rewind_drift" "attackCutRewindDrift" "cutRewindDriftErr"
    [ ("posAfterRestore", .int 528) ]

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
    neg1MultiHoleFpvPromote.vars = positiveSpec.vars ∧
    neg1MultiHoleFpvPromote.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2StaleCutFpvPromote.vars = positiveSpec.vars ∧
    neg2StaleCutFpvPromote.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3EmptyTailStemFold.vars = positiveSpec.vars ∧
    neg3EmptyTailStemFold.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4ZeroUlpUnionShed.vars = positiveSpec.vars ∧
    neg4ZeroUlpUnionShed.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5ProtectedRoleDrop.vars = positiveSpec.vars ∧
    neg5ProtectedRoleDrop.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6HardFloorUnderflow.vars = positiveSpec.vars ∧
    neg6HardFloorUnderflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7StaleDrafterReuse.vars = positiveSpec.vars ∧
    neg7StaleDrafterReuse.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8CutRewindDrift.vars = positiveSpec.vars ∧
    neg8CutRewindDrift.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_dependent_tier_fpv_and_zero_spill_moe_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsDependentTierFpvAndZeroSpillMoeSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1MultiHoleFpvPromote,
      neg2StaleCutFpvPromote,
      neg3EmptyTailStemFold,
      neg4ZeroUlpUnionShed,
      neg5ProtectedRoleDrop,
      neg6HardFloorUnderflow,
      neg7StaleDrafterReuse,
      neg8CutRewindDrift ]
  deltaBase := some "ics_dependent_tier_fpv_and_zero_spill_moe_base"

end Kontinuum.QuintProjection.IcsDependentTierFpvAndZeroSpillMoe
