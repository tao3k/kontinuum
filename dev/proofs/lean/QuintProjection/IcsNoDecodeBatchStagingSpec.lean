import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Adaptive Single-Wave Tier-2 Staging (`S_cap`),
Split Gate+Up 4-Slice ABI Buffer Bounds (`<= 12`), and ICS
`+temporal-scope-residency` No-Decode Batch Turn Quiescence
(`IcsNoDecodeBatchStagingSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsNoDecodeBatchStaging

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure NoDecodeBatchStagingState where
  um2aBudgetMiB      : Nat
  dkvMiB             : Nat
  tier1MiB           : Nat
  stageMiB           : Nat
  stageCap           : Nat
  coldExperts        : Nat
  microWaves         : Nat
  splitBufCount      : Nat
  maxAbiBufs         : Nat
  layerCap           : Nat
  defaultCap         : Nat
  dynamicUsed        : Nat
  submitEpoch        : Nat
  compEpoch          : Nat
  umaOvershootErr    : Nat
  multiWaveErr       : Nat
  abiOverflowErr     : Nat
  bloatErr           : Nat
  unquiescedErr      : Nat
  zeroStageErr       : Nat
  splitUndercountErr : Nat
  coverageGapErr     : Nat

inductive NoDecodeBatchStagingEffect where
  | selectAdaptiveStageCap
  | dispatchSplit4SliceWave
  | commitNoDecodeBatchWave
  | rebalanceQuiescedScope

def noDecodeBatchStagingInv (s : NoDecodeBatchStagingState) : Prop :=
  0 < s.stageCap ∧
  s.dkvMiB + s.tier1MiB + s.stageMiB ≤ s.um2aBudgetMiB ∧
  s.splitBufCount ≤ s.maxAbiBufs ∧
  (s.coldExperts ≤ s.stageCap → s.microWaves = 1) ∧
  s.defaultCap ≤ s.layerCap ∧
  s.dynamicUsed ≤ s.layerCap - s.defaultCap ∧
  s.umaOvershootErr = 0 ∧
  s.multiWaveErr = 0 ∧
  s.abiOverflowErr = 0 ∧
  s.bloatErr = 0 ∧
  s.unquiescedErr = 0 ∧
  s.zeroStageErr = 0 ∧
  s.splitUndercountErr = 0 ∧
  s.coverageGapErr = 0

def noDecodeBatchStagingAuth (_s : NoDecodeBatchStagingState) : NoDecodeBatchStagingEffect → Prop
  | _ => True

def noDecodeBatchStagingTransition (s : NoDecodeBatchStagingState) :
    NoDecodeBatchStagingEffect → NoDecodeBatchStagingState
  | .selectAdaptiveStageCap =>
      if decide (s.dkvMiB + s.tier1MiB + 96 ≤ s.um2aBudgetMiB) then
        { s with
            stageCap := 32,
            stageMiB := 96,
            microWaves := if s.coldExperts ≤ 32 then 1 else s.microWaves }
      else
        s
  | .dispatchSplit4SliceWave =>
      if decide (s.coldExperts ≤ s.stageCap) && decide (11 ≤ s.maxAbiBufs) then
        { s with
            splitBufCount := 11,
            microWaves := 1 }
      else
        s
  | .commitNoDecodeBatchWave =>
      { s with
          submitEpoch := s.submitEpoch + 1,
          compEpoch := s.submitEpoch + 1 }
  | .rebalanceQuiescedScope =>
      if decide (s.submitEpoch ≤ s.compEpoch) then
        { s with dynamicUsed := s.layerCap - s.defaultCap }
      else
        s

@[instance_reducible]
def noDecodeBatchStagingProtocol :
    Protocol NoDecodeBatchStagingState NoDecodeBatchStagingEffect where
  inv := noDecodeBatchStagingInv
  authorized := noDecodeBatchStagingAuth
  transition := fun s e s' => s' = noDecodeBatchStagingTransition s e
  step_sound := by
    intro s e s' hinv _hauth hstep
    subst hstep
    unfold noDecodeBatchStagingInv at hinv ⊢
    rcases hinv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
    cases e <;> simp only [noDecodeBatchStagingTransition]
    · by_cases hfit : s.dkvMiB + s.tier1MiB + 96 ≤ s.um2aBudgetMiB
      · simp only [decide_eq_true hfit, ↓reduceIte]
        refine ⟨by omega, hfit, h3, ?_, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
        intro hc; simp [hc]
      · simp only [decide_eq_false hfit, Bool.false_eq_true, ↓reduceIte]
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
    · by_cases hc : s.coldExperts ≤ s.stageCap
      · by_cases habi : 11 ≤ s.maxAbiBufs
        · simp only [decide_eq_true hc, decide_eq_true habi, Bool.and_self, ↓reduceIte]
          exact ⟨h1, h2, habi, fun _ => trivial, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
        · simp only [decide_eq_true hc, decide_eq_false habi, Bool.and_false, Bool.false_eq_true, ↓reduceIte]
          exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
      · simp only [decide_eq_false hc, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩
    · by_cases hq : s.submitEpoch ≤ s.compEpoch
      · simp only [decide_eq_true hq, ↓reduceIte]
        exact ⟨h1, h2, h3, h4, h5, Nat.le_refl _, h7, h8, h9, h10, h11, h12, h13, h14⟩
      · simp only [decide_eq_false hq, Bool.false_eq_true, ↓reduceIte]
        exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14⟩

theorem no_decode_batch_staging_trace_soundness
    {s0 s1 : NoDecodeBatchStagingState} {tr : List NoDecodeBatchStagingEffect}
    (hinit : noDecodeBatchStagingInv s0)
    (htr : AuthorizedTrace noDecodeBatchStagingProtocol.toEffectSystem s0 tr s1) :
    noDecodeBatchStagingInv s1 :=
  noDecodeBatchStagingProtocol.trace_sound hinit htr

/-! ## 2. Layer-2 Declarative `QntSpec` Positive Model -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "noDecodeBatchStagingLifecycleRun",
            steps :=
              [ .call "selectAdaptiveStageCap" [],
                .call "dispatchSplit4SliceWave" [],
                .call "commitNoDecodeBatchWave" [],
                .call "rebalanceQuiescedScope" [],
                .expect (.conj
                  [ (v "stageCap").eq (.int 32),
                    (v "microWaves").eq (.int 1),
                    (v "splitBufCount").le (v "maxAbiBufs"),
                    (((v "dkvMiB").add (v "tier1MiB")).add (v "stageMiB")).le (v "um2aBudgetMiB"),
                    ((v "defaultCap").add (v "dynamicUsed")).le (v "layerCap"),
                    (v "umaOvershootErr").eq (.int 0),
                    (v "multiWaveErr").eq (.int 0),
                    (v "abiOverflowErr").eq (.int 0),
                    (v "bloatErr").eq (.int 0),
                    (v "unquiescedErr").eq (.int 0),
                    (v "zeroStageErr").eq (.int 0),
                    (v "splitUndercountErr").eq (.int 0),
                    (v "coverageGapErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "noDecodeBatchStagingSafetyInv",
            expr := .conj
              [ (v "stageCap").gt (.int 0),
                (((v "dkvMiB").add (v "tier1MiB")).add (v "stageMiB")).le (v "um2aBudgetMiB"),
                (v "splitBufCount").le (v "maxAbiBufs"),
                ((v "coldExperts").le (v "stageCap")).implies ((v "microWaves").eq (.int 1)),
                (v "defaultCap").le (v "layerCap"),
                ((v "defaultCap").add (v "dynamicUsed")).le (v "layerCap") ] },
          { name := "zeroNoDecodeBatchStagingFaultsInv",
            expr := .conj
              [ (v "umaOvershootErr").eq (.int 0),
                (v "multiWaveErr").eq (.int 0),
                (v "abiOverflowErr").eq (.int 0),
                (v "bloatErr").eq (.int 0),
                (v "unquiescedErr").eq (.int 0),
                (v "zeroStageErr").eq (.int 0),
                (v "splitUndercountErr").eq (.int 0),
                (v "coverageGapErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "selectAdaptiveStageCap",
            guards :=
              [ (((v "dkvMiB").add (v "tier1MiB")).add (.int 96)).le (v "um2aBudgetMiB") ],
            updates :=
              [ ("stageCap", .int 32),
                ("stageMiB", .int 96),
                ("microWaves", .int 1) ] },
          { name := "dispatchSplit4SliceWave",
            guards :=
              [ (v "coldExperts").le (v "stageCap"),
                (QntExpr.int 11).le (v "maxAbiBufs") ],
            updates :=
              [ ("splitBufCount", .int 11),
                ("microWaves", .int 1) ] },
          { name := "commitNoDecodeBatchWave",
            guards := [],
            updates :=
              [ ("submitEpoch", (v "submitEpoch").add (.int 1)),
                ("compEpoch", (v "submitEpoch").add (.int 1)) ] },
          { name := "rebalanceQuiescedScope",
            guards := [ (v "submitEpoch").le (v "compEpoch") ],
            updates :=
              [ ("dynamicUsed", (v "layerCap").sub (v "defaultCap")) ] } ],
      QntSpec.addVars
        [ { name := "um2aBudgetMiB",      ty := .int, init := .int 6400 },
          { name := "dkvMiB",             ty := .int, init := .int 3541 },
          { name := "tier1MiB",           ty := .int, init := .int 2250 },
          { name := "stageMiB",           ty := .int, init := .int 53 },
          { name := "stageCap",           ty := .int, init := .int 16 },
          { name := "coldExperts",        ty := .int, init := .int 24 },
          { name := "microWaves",         ty := .int, init := .int 2 },
          { name := "splitBufCount",      ty := .int, init := .int 10 },
          { name := "maxAbiBufs",         ty := .int, init := .int 12 },
          { name := "layerCap",           ty := .int, init := .int 32 },
          { name := "defaultCap",         ty := .int, init := .int 10 },
          { name := "dynamicUsed",        ty := .int, init := .int 16 },
          { name := "submitEpoch",        ty := .int, init := .int 1 },
          { name := "compEpoch",          ty := .int, init := .int 1 },
          { name := "umaOvershootErr",    ty := .int, init := .int 0 },
          { name := "multiWaveErr",       ty := .int, init := .int 0 },
          { name := "abiOverflowErr",     ty := .int, init := .int 0 },
          { name := "bloatErr",           ty := .int, init := .int 0 },
          { name := "unquiescedErr",      ty := .int, init := .int 0 },
          { name := "zeroStageErr",       ty := .int, init := .int 0 },
          { name := "splitUndercountErr", ty := .int, init := .int 0 },
          { name := "coverageGapErr",     ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_nodecode_batch_staging_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1UmaStageOvershoot : QntSpec :=
  mkMutant "neg1_uma_stage_overshoot" "attackUmaStageOvershoot" "umaOvershootErr"
    [ ("stageMiB", .int 1200) ]

def neg2UncollapsedMultiWave : QntSpec :=
  mkMutant "neg2_uncollapsed_multi_wave" "attackUncollapsedMultiWave" "multiWaveErr"
    [ ("stageCap", .int 32), ("coldExperts", .int 24), ("microWaves", .int 2) ]

def neg3AbiBufferOverflow : QntSpec :=
  mkMutant "neg3_abi_buffer_overflow" "attackAbiBufferOverflow" "abiOverflowErr"
    [ ("splitBufCount", .int 18) ]

def neg4ScopeBloatOverflow : QntSpec :=
  mkMutant "neg4_scope_bloat_overflow" "attackScopeBloatOverflow" "bloatErr"
    [ ("dynamicUsed", (v "layerCap").add (.int 1)) ]

def neg5UnquiescedBatchRebalance : QntSpec :=
  mkMutant "neg5_unquiesced_batch_rebalance" "attackUnquiescedBatchRebalance" "unquiescedErr"
    [ ("submitEpoch", (v "compEpoch").add (.int 1)) ]

def neg6ZeroStageCap : QntSpec :=
  mkMutant "neg6_zero_stage_cap" "attackZeroStageCap" "zeroStageErr"
    [ ("stageCap", .int 0) ]

def neg7SplitStrideUndercount : QntSpec :=
  mkMutant "neg7_split_stride_undercount" "attackSplitStrideUndercount" "splitUndercountErr"
    [ ("tier1MiB", .int 3500) ]

def neg8SplitCoverageGap : QntSpec :=
  mkMutant "neg8_split_coverage_gap" "attackSplitCoverageGap" "coverageGapErr"
    [ ("splitBufCount", .int 14) ]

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
    neg1UmaStageOvershoot.vars = positiveSpec.vars ∧
    neg1UmaStageOvershoot.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2UncollapsedMultiWave.vars = positiveSpec.vars ∧
    neg2UncollapsedMultiWave.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3AbiBufferOverflow.vars = positiveSpec.vars ∧
    neg3AbiBufferOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4ScopeBloatOverflow.vars = positiveSpec.vars ∧
    neg4ScopeBloatOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5UnquiescedBatchRebalance.vars = positiveSpec.vars ∧
    neg5UnquiescedBatchRebalance.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6ZeroStageCap.vars = positiveSpec.vars ∧
    neg6ZeroStageCap.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7SplitStrideUndercount.vars = positiveSpec.vars ∧
    neg7SplitStrideUndercount.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8SplitCoverageGap.vars = positiveSpec.vars ∧
    neg8SplitCoverageGap.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_nodecode_batch_staging_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsNoDecodeBatchStagingSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1UmaStageOvershoot,
      neg2UncollapsedMultiWave,
      neg3AbiBufferOverflow,
      neg4ScopeBloatOverflow,
      neg5UnquiescedBatchRebalance,
      neg6ZeroStageCap,
      neg7SplitStrideUndercount,
      neg8SplitCoverageGap ]
  deltaBase := some "ics_nodecode_batch_staging_base"

end Kontinuum.QuintProjection.IcsNoDecodeBatchStaging
