import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for:
  - Exact 128 MiB Tier-2 staging slot bound (`MGS-1`),
  - Split-MoE 4-slice/8-slice Expert-Grouped 12-buffer ABI (`MGS-2`),
  - Quant-exact `Q8_0` MTP dispatch & prompt-KV sync (`MGS-3`),
  - Superblock Down indirect 6-buffer ABI & Zero-ULP guard (`MGS-4`),
  - Turn-boundary quiescent Hot-Core promotion (`MGS-5`).
-/

namespace Kontinuum.QuintProjection.IcsMtpGroupedSplitMoe

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure MtpGroupedSplitMoeState where
  stageCap         : Nat
  stageMiB         : Nat
  maxStageMiB      : Nat
  groupedBufCount  : Nat
  downIndBufCount  : Nat
  maxAbiBufs       : Nat
  mtpQuantCode     : Nat
  kernelQuantCode  : Nat
  mainKvPos        : Nat
  mtpKvPos         : Nat
  liveHot          : Nat
  layerCap         : Nat
  activeWave       : Nat
  swapouts         : Nat
  stageCapErr      : Nat
  abiOverflowErr   : Nat
  quantMismatchErr : Nat
  kvDriftErr       : Nat
  nullDerefErr     : Nat
  quiescentErr     : Nat

inductive MtpGroupedSplitMoeEffect where
  | clampStageTo128MiB
  | dispatchGroupedSplitWave
  | syncMtpPromptKv
  | dispatchDownIndirect
  | quiescentPromoteTurnEnd

def mtpGroupedSplitMoeInv (s : MtpGroupedSplitMoeState) : Prop :=
  16 ≤ s.stageCap ∧
  s.stageCap ≤ 48 ∧
  s.stageMiB ≤ s.maxStageMiB ∧
  s.groupedBufCount ≤ s.maxAbiBufs ∧
  s.downIndBufCount ≤ s.maxAbiBufs ∧
  s.mtpQuantCode = s.kernelQuantCode ∧
  s.mtpKvPos = s.mainKvPos ∧
  s.liveHot ≤ s.layerCap ∧
  s.stageCapErr = 0 ∧
  s.abiOverflowErr = 0 ∧
  s.quantMismatchErr = 0 ∧
  s.kvDriftErr = 0 ∧
  s.nullDerefErr = 0 ∧
  s.quiescentErr = 0

def mtpGroupedSplitMoeAuth (_s : MtpGroupedSplitMoeState) : MtpGroupedSplitMoeEffect → Prop
  | _ => True

def mtpGroupedSplitMoeTransition (s : MtpGroupedSplitMoeState) :
    MtpGroupedSplitMoeEffect → MtpGroupedSplitMoeState
  | .clampStageTo128MiB =>
      if decide (125 ≤ s.maxStageMiB) then
        { s with stageCap := 30, stageMiB := 125 }
      else
        s
  | .dispatchGroupedSplitWave =>
      if decide (12 ≤ s.maxAbiBufs) then
        { s with groupedBufCount := 12 }
      else
        s
  | .syncMtpPromptKv =>
      { s with
          mainKvPos := s.mainKvPos + 16,
          mtpKvPos := s.mainKvPos + 16,
          kernelQuantCode := s.mtpQuantCode }
  | .dispatchDownIndirect =>
      if decide (6 ≤ s.maxAbiBufs) then
        { s with downIndBufCount := 6 }
      else
        s
  | .quiescentPromoteTurnEnd =>
      if decide (s.activeWave = 0) && decide (s.swapouts = 0) && decide (s.liveHot < s.layerCap) then
        { s with liveHot := s.liveHot + 1 }
      else
        s

@[instance_reducible]
def mtpGroupedSplitMoeProtocol : Protocol MtpGroupedSplitMoeState MtpGroupedSplitMoeEffect where
  inv := mtpGroupedSplitMoeInv
  authorized := mtpGroupedSplitMoeAuth
  transition := fun s e s' => s' = mtpGroupedSplitMoeTransition s e
  step_sound := by
    intro s e s' hinv _hauth hstep
    subst hstep
    unfold mtpGroupedSplitMoeInv at hinv ⊢
    rcases hinv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
    cases e <;> simp only [mtpGroupedSplitMoeTransition]
    · by_cases hfit : 125 ≤ s.maxStageMiB
      · simp only [decide_eq_true hfit, ↓reduceIte]
        exact ⟨by omega, by omega, hfit, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
      · simp only [decide_eq_false hfit, Bool.false_eq_true, ↓reduceIte]
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
    · by_cases habi : 12 ≤ s.maxAbiBufs
      · simp only [decide_eq_true habi, ↓reduceIte]
        exact ⟨h1, h2, h3, habi, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
      · simp only [decide_eq_false habi, Bool.false_eq_true, ↓reduceIte]
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
    · exact ⟨h1, h2, h3, h4, h5, trivial, trivial, h8, h9, h10, h11, h12, h13, h14⟩
    · by_cases habi : 6 ≤ s.maxAbiBufs
      · simp only [decide_eq_true habi, ↓reduceIte]
        exact ⟨h1, h2, h3, h4, habi, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
      · simp only [decide_eq_false habi, Bool.false_eq_true, ↓reduceIte]
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
    · by_cases haw : s.activeWave = 0
      · by_cases hsw : s.swapouts = 0
        · by_cases hlt : s.liveHot < s.layerCap
          · simp only [decide_eq_true haw, decide_eq_true hsw, decide_eq_true hlt,
                       Bool.and_self, ↓reduceIte]
            exact ⟨h1, h2, h3, h4, h5, h6, h7, by omega, h9, h10, h11, h12, h13, h14⟩
          · simp only [decide_eq_true haw, decide_eq_true hsw, decide_eq_false hlt,
                       Bool.and_self, Bool.and_false, Bool.false_eq_true, ↓reduceIte]
            exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
        · simp only [decide_eq_true haw, decide_eq_false hsw, Bool.and_false,
                     Bool.false_and, Bool.false_eq_true, ↓reduceIte]
          exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
      · simp only [decide_eq_false haw, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩

theorem mtp_grouped_split_moe_trace_soundness
    {s0 s1 : MtpGroupedSplitMoeState} {tr : List MtpGroupedSplitMoeEffect}
    (hinit : mtpGroupedSplitMoeInv s0)
    (htr : AuthorizedTrace mtpGroupedSplitMoeProtocol.toEffectSystem s0 tr s1) :
    mtpGroupedSplitMoeInv s1 :=
  mtpGroupedSplitMoeProtocol.trace_sound hinit htr

/-! ## 2. Layer-2 Declarative `QntSpec` Positive Model -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "mtpGroupedSplitMoeLifecycleRun",
            steps :=
              [ .call "clampStageTo128MiB" [],
                .call "dispatchGroupedSplitWave" [],
                .call "syncMtpPromptKv" [],
                .call "dispatchDownIndirect" [],
                .call "quiescentPromoteTurnEnd" [],
                .expect (.conj
                  [ (QntExpr.int 16).le (v "stageCap"),
                    (v "stageCap").le (.int 48),
                    (v "stageMiB").le (v "maxStageMiB"),
                    (v "groupedBufCount").le (v "maxAbiBufs"),
                    (v "downIndBufCount").le (v "maxAbiBufs"),
                    (v "mtpQuantCode").eq (v "kernelQuantCode"),
                    (v "mtpKvPos").eq (v "mainKvPos"),
                    (v "liveHot").le (v "layerCap"),
                    (v "stageCapErr").eq (.int 0),
                    (v "abiOverflowErr").eq (.int 0),
                    (v "quantMismatchErr").eq (.int 0),
                    (v "kvDriftErr").eq (.int 0),
                    (v "nullDerefErr").eq (.int 0),
                    (v "quiescentErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "mtpGroupedSplitMoeSafetyInv",
            expr := .conj
              [ (QntExpr.int 16).le (v "stageCap"),
                (v "stageCap").le (.int 48),
                (v "stageMiB").le (v "maxStageMiB"),
                (v "groupedBufCount").le (v "maxAbiBufs"),
                (v "downIndBufCount").le (v "maxAbiBufs"),
                (v "mtpQuantCode").eq (v "kernelQuantCode"),
                (v "mtpKvPos").eq (v "mainKvPos"),
                (v "liveHot").le (v "layerCap") ] },
          { name := "zeroMtpGroupedSplitMoeFaultsInv",
            expr := .conj
              [ (v "stageCapErr").eq (.int 0),
                (v "abiOverflowErr").eq (.int 0),
                (v "quantMismatchErr").eq (.int 0),
                (v "kvDriftErr").eq (.int 0),
                (v "nullDerefErr").eq (.int 0),
                (v "quiescentErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "clampStageTo128MiB",
            guards := [ (QntExpr.int 125).le (v "maxStageMiB") ],
            updates :=
              [ ("stageCap", .int 30),
                ("stageMiB", .int 125) ] },
          { name := "dispatchGroupedSplitWave",
            guards := [ (QntExpr.int 12).le (v "maxAbiBufs") ],
            updates :=
              [ ("groupedBufCount", .int 12) ] },
          { name := "syncMtpPromptKv",
            guards := [],
            updates :=
              [ ("mainKvPos", (v "mainKvPos").add (.int 16)),
                ("mtpKvPos", (v "mainKvPos").add (.int 16)),
                ("kernelQuantCode", v "mtpQuantCode") ] },
          { name := "dispatchDownIndirect",
            guards := [ (QntExpr.int 6).le (v "maxAbiBufs") ],
            updates :=
              [ ("downIndBufCount", .int 6) ] },
          { name := "quiescentPromoteTurnEnd",
            guards :=
              [ (v "activeWave").eq (.int 0),
                (v "swapouts").eq (.int 0),
                (v "liveHot").lt (v "layerCap") ],
            updates :=
              [ ("liveHot", (v "liveHot").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "stageCap",         ty := .int, init := .int 30 },
          { name := "stageMiB",         ty := .int, init := .int 125 },
          { name := "maxStageMiB",      ty := .int, init := .int 128 },
          { name := "groupedBufCount",  ty := .int, init := .int 12 },
          { name := "downIndBufCount",  ty := .int, init := .int 6 },
          { name := "maxAbiBufs",       ty := .int, init := .int 12 },
          { name := "mtpQuantCode",     ty := .int, init := .int 8 },
          { name := "kernelQuantCode",  ty := .int, init := .int 8 },
          { name := "mainKvPos",        ty := .int, init := .int 32 },
          { name := "mtpKvPos",         ty := .int, init := .int 32 },
          { name := "liveHot",          ty := .int, init := .int 48 },
          { name := "layerCap",         ty := .int, init := .int 54 },
          { name := "activeWave",       ty := .int, init := .int 0 },
          { name := "swapouts",         ty := .int, init := .int 0 },
          { name := "stageCapErr",      ty := .int, init := .int 0 },
          { name := "abiOverflowErr",   ty := .int, init := .int 0 },
          { name := "quantMismatchErr", ty := .int, init := .int 0 },
          { name := "kvDriftErr",       ty := .int, init := .int 0 },
          { name := "nullDerefErr",     ty := .int, init := .int 0 },
          { name := "quiescentErr",     ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_mtp_grouped_split_moe_spec")

/-! ## 3. 6 Oracle-Preserving Adversarial Delta Mutants -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1StageExceeds128MiB : QntSpec :=
  mkMutant "neg1_stage_exceeds_128_mib" "attackStageExceeds128" "stageCapErr"
    [ ("stageCap", .int 48), ("stageMiB", .int 199) ]

def neg2GroupedAbiOverflow : QntSpec :=
  mkMutant "neg2_grouped_abi_overflow" "attackGroupedAbiOverflow" "abiOverflowErr"
    [ ("groupedBufCount", .int 16) ]

def neg3MtpQuantMismatch : QntSpec :=
  mkMutant "neg3_mtp_quant_mismatch" "attackMtpQuantMismatch" "quantMismatchErr"
    [ ("mtpQuantCode", .int 8), ("kernelQuantCode", .int 23) ]

def neg4MtpKvPosDrift : QntSpec :=
  mkMutant "neg4_mtp_kv_pos_drift" "attackMtpKvPosDrift" "kvDriftErr"
    [ ("mainKvPos", .int 64), ("mtpKvPos", .int 0) ]

def neg5DownIndNullDeref : QntSpec :=
  mkMutant "neg5_down_ind_null_deref" "attackDownIndNullDeref" "nullDerefErr"
    [ ("downIndBufCount", .int 13) ]

def neg6ActiveWaveQuiescentPromote : QntSpec :=
  mkMutant "neg6_active_wave_quiescent_promote" "attackActiveWaveQuiescentPromote" "quiescentErr"
    [ ("activeWave", .int 1), ("liveHot", (v "layerCap").add (.int 1)) ]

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
    neg1StageExceeds128MiB.vars = positiveSpec.vars ∧
    neg1StageExceeds128MiB.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2GroupedAbiOverflow.vars = positiveSpec.vars ∧
    neg2GroupedAbiOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3MtpQuantMismatch.vars = positiveSpec.vars ∧
    neg3MtpQuantMismatch.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4MtpKvPosDrift.vars = positiveSpec.vars ∧
    neg4MtpKvPosDrift.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5DownIndNullDeref.vars = positiveSpec.vars ∧
    neg5DownIndNullDeref.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6ActiveWaveQuiescentPromote.vars = positiveSpec.vars ∧
    neg6ActiveWaveQuiescentPromote.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_mtp_grouped_split_moe_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsMtpGroupedSplitMoeSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1StageExceeds128MiB,
      neg2GroupedAbiOverflow,
      neg3MtpQuantMismatch,
      neg4MtpKvPosDrift,
      neg5DownIndNullDeref,
      neg6ActiveWaveQuiescentPromote ]
  deltaBase := some "ics_mtp_grouped_split_moe_base"

end Kontinuum.QuintProjection.IcsMtpGroupedSplitMoe
