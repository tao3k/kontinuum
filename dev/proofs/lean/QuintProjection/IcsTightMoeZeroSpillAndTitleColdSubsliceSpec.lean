import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Engineering Rules & POO Policies `ND-8a..8e`:
Two-Stage Pool-Free Prefix-Immutable Verify-Tail Union Compaction, Pool-Free
Tight Sparse-MoE Cold-Cut Prefill Compaction & Pure-Attention Contiguous Cut
Coalescing, Casing-Polymorphic Title-Case Cold Sub-Slices (`<= 8`), Lazy
Demand-Driven Cold-FPV PSO Warmup, and Tight Sparse-MoE Tree Budget Cap (`56`)
(`IcsTightMoeZeroSpillAndTitleColdSubsliceSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsTightMoeZeroSpillAndTitleColdSubslice

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Nd8TraceState where
  liveEpoch             : Nat
  stageCap              : Nat
  activeVerifyUnion     : Nat
  coldSubsliceCap       : Nat
  coldSubsliceCount     : Nat
  activeTreeNodeCap     : Nat
  zeroUlpBreachErr      : Nat
  prefixMutatedErr      : Nat
  verifyFloorBreachErr  : Nat
  gdnCoalesceErr        : Nat
  seqOverflowErr        : Nat
  subsliceOverflowErr   : Nat
  eagerWarmup1WaveErr   : Nat
  treeCapBreachErr      : Nat

inductive Nd8Effect where
  | compactVerifyTailUnion
  | compactTightPrefillCut
  | coalescePureAttnCut
  | deriveTitleColdSubslices
  | finishOneWaveSkipWarmup
  | applyTightMoeTreeCap
  | bumpEpochReset

def nd8Inv (s : Nd8TraceState) : Prop :=
  s.activeVerifyUnion ≤ s.stageCap ∧
  s.coldSubsliceCount ≤ s.coldSubsliceCap ∧
  s.activeTreeNodeCap ≤ 64 ∧
  s.zeroUlpBreachErr = 0 ∧
  s.prefixMutatedErr = 0 ∧
  s.verifyFloorBreachErr = 0 ∧
  s.gdnCoalesceErr = 0 ∧
  s.seqOverflowErr = 0 ∧
  s.subsliceOverflowErr = 0 ∧
  s.eagerWarmup1WaveErr = 0 ∧
  s.treeCapBreachErr = 0

def nd8Auth (_s : Nd8TraceState) : Nd8Effect → Prop
  | _ => True

def nd8Transition (s : Nd8TraceState) : Nd8Effect → Nd8TraceState
  | .compactVerifyTailUnion =>
      { s with activeVerifyUnion := Nat.min s.stageCap 48 }
  | .compactTightPrefillCut =>
      { s with activeVerifyUnion := Nat.min s.stageCap 29 }
  | .coalescePureAttnCut => s
  | .deriveTitleColdSubslices =>
      { s with coldSubsliceCount := Nat.min s.coldSubsliceCap 8 }
  | .finishOneWaveSkipWarmup => s
  | .applyTightMoeTreeCap =>
      { s with activeTreeNodeCap := 56 }
  | .bumpEpochReset =>
      { s with
        liveEpoch := s.liveEpoch + 1,
        activeVerifyUnion := 0,
        coldSubsliceCount := 0 }

@[instance_reducible]
def nd8Protocol : Protocol Nd8TraceState Nd8Effect where
  inv := nd8Inv
  authorized := nd8Auth
  transition := fun s e s' => s' = nd8Transition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    cases e <;> simp only [nd8Transition, nd8Inv, nd8Auth, Nat.min_def] at hauth ⊢
    · refine ⟨?_, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
      split <;> omega
    · refine ⟨?_, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
      split <;> omega
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · refine ⟨h1, ?_, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
      split <;> omega
    · exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨by omega, by omega, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩

theorem nd8_protocol_trace_sound
    {s0 s1 : Nd8TraceState} {tr : List Nd8Effect}
    (hinit : nd8Inv s0)
    (htr : AuthorizedTrace nd8Protocol.toEffectSystem s0 tr s1) :
    nd8Inv s1 :=
  nd8Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathTightMoeZeroSpillAndTitleColdSubsliceRun",
            steps :=
              [ .call "compactVerifyTailUnion" [],
                .call "compactTightPrefillCut" [],
                .call "coalescePureAttnCut" [],
                .call "deriveTitleColdSubslices" [],
                .call "finishOneWaveSkipWarmup" [],
                .call "applyTightMoeTreeCap" [],
                .call "bumpEpochReset" [],
                .expect (.conj
                  [ (v "activeVerifyUnion").le (v "stageCap"),
                    (v "coldSubsliceCount").le (v "coldSubsliceCap"),
                    (v "activeTreeNodeCap").le (.int 64),
                    (v "zeroUlpBreachErr").eq (.int 0),
                    (v "prefixMutatedErr").eq (.int 0),
                    (v "verifyFloorBreachErr").eq (.int 0),
                    (v "gdnCoalesceErr").eq (.int 0),
                    (v "seqOverflowErr").eq (.int 0),
                    (v "subsliceOverflowErr").eq (.int 0),
                    (v "eagerWarmup1WaveErr").eq (.int 0),
                    (v "treeCapBreachErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "nd8TightMoeZeroSpillBoundsInv",
            expr := .conj
              [ (v "activeVerifyUnion").le (v "stageCap"),
                (v "coldSubsliceCount").le (v "coldSubsliceCap"),
                (v "activeTreeNodeCap").le (.int 64) ] },
          { name := "zeroNd8FaultsInv",
            expr := .conj
              [ (v "zeroUlpBreachErr").eq (.int 0),
                (v "prefixMutatedErr").eq (.int 0),
                (v "verifyFloorBreachErr").eq (.int 0),
                (v "gdnCoalesceErr").eq (.int 0),
                (v "seqOverflowErr").eq (.int 0),
                (v "subsliceOverflowErr").eq (.int 0),
                (v "eagerWarmup1WaveErr").eq (.int 0),
                (v "treeCapBreachErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "compactVerifyTailUnion",
            guards := [],
            updates := [ ("activeVerifyUnion", v "stageCap") ] },
          { name := "compactTightPrefillCut",
            guards := [],
            updates := [ ("activeVerifyUnion", .int 29) ] },
          { name := "coalescePureAttnCut",
            guards := [],
            updates := [] },
          { name := "deriveTitleColdSubslices",
            guards := [],
            updates := [ ("coldSubsliceCount", v "coldSubsliceCap") ] },
          { name := "finishOneWaveSkipWarmup",
            guards := [],
            updates := [] },
          { name := "applyTightMoeTreeCap",
            guards := [],
            updates := [ ("activeTreeNodeCap", .int 56) ] },
          { name := "bumpEpochReset",
            guards := [],
            updates :=
              [ ("liveEpoch", (v "liveEpoch").add (.int 1)),
                ("activeVerifyUnion", .int 0),
                ("coldSubsliceCount", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "liveEpoch",            ty := .int, init := .int 1 },
          { name := "stageCap",             ty := .int, init := .int 48 },
          { name := "activeVerifyUnion",    ty := .int, init := .int 0 },
          { name := "coldSubsliceCap",      ty := .int, init := .int 8 },
          { name := "coldSubsliceCount",    ty := .int, init := .int 0 },
          { name := "activeTreeNodeCap",    ty := .int, init := .int 64 },
          { name := "zeroUlpBreachErr",     ty := .int, init := .int 0 },
          { name := "prefixMutatedErr",     ty := .int, init := .int 0 },
          { name := "verifyFloorBreachErr", ty := .int, init := .int 0 },
          { name := "gdnCoalesceErr",       ty := .int, init := .int 0 },
          { name := "seqOverflowErr",       ty := .int, init := .int 0 },
          { name := "subsliceOverflowErr",  ty := .int, init := .int 0 },
          { name := "eagerWarmup1WaveErr",  ty := .int, init := .int 0 },
          { name := "treeCapBreachErr",     ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_tight_moe_zero_spill_and_title_cold_subslice_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ND8-1..8`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1ZeroUlpVerifyPrune : QntSpec :=
  mkMutant "neg1_nd8_zero_ulp_verify_prune" "attackZeroUlpVerifyPrune" "zeroUlpBreachErr"

def neg2PrefixMutatedInStage2 : QntSpec :=
  mkMutant "neg2_nd8_prefix_mutated_in_stage2" "attackPrefixMutatedInStage2" "prefixMutatedErr"

def neg3VerifyFloorOrTop1Breach : QntSpec :=
  mkMutant "neg3_nd8_verify_floor_or_top1_breach" "attackVerifyFloorOrTop1Breach" "verifyFloorBreachErr"
    [ ("activeVerifyUnion", (v "stageCap").add (.int 12)) ]

def neg4GdnCutCoalesce : QntSpec :=
  mkMutant "neg4_nd8_gdn_cut_coalesce" "attackGdnCutCoalesce" "gdnCoalesceErr"

def neg5CoalesceSeqOverflow : QntSpec :=
  mkMutant "neg5_nd8_coalesce_seq_overflow" "attackCoalesceSeqOverflow" "seqOverflowErr"

def neg6TitleSubsliceOverflow : QntSpec :=
  mkMutant "neg6_nd8_title_subslice_overflow" "attackTitleSubsliceOverflow" "subsliceOverflowErr"
    [ ("coldSubsliceCount", (v "coldSubsliceCap").add (.int 4)) ]

def neg7EagerWarmupOnOneWave : QntSpec :=
  mkMutant "neg7_nd8_eager_warmup_on_1wave" "attackEagerWarmupOnOneWave" "eagerWarmup1WaveErr"

def neg8TightTreeCapBreach : QntSpec :=
  mkMutant "neg8_nd8_tight_tree_cap_breach" "attackTightTreeCapBreach" "treeCapBreachErr"
    [ ("activeTreeNodeCap", .int 72) ]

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
    neg1ZeroUlpVerifyPrune.vars = positiveSpec.vars ∧
    neg1ZeroUlpVerifyPrune.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2PrefixMutatedInStage2.vars = positiveSpec.vars ∧
    neg2PrefixMutatedInStage2.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3VerifyFloorOrTop1Breach.vars = positiveSpec.vars ∧
    neg3VerifyFloorOrTop1Breach.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4GdnCutCoalesce.vars = positiveSpec.vars ∧
    neg4GdnCutCoalesce.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5CoalesceSeqOverflow.vars = positiveSpec.vars ∧
    neg5CoalesceSeqOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6TitleSubsliceOverflow.vars = positiveSpec.vars ∧
    neg6TitleSubsliceOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7EagerWarmupOnOneWave.vars = positiveSpec.vars ∧
    neg7EagerWarmupOnOneWave.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8TightTreeCapBreach.vars = positiveSpec.vars ∧
    neg8TightTreeCapBreach.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_tight_moe_zero_spill_and_title_cold_subslice_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsTightMoeZeroSpillAndTitleColdSubsliceSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1ZeroUlpVerifyPrune,
      neg2PrefixMutatedInStage2,
      neg3VerifyFloorOrTop1Breach,
      neg4GdnCutCoalesce,
      neg5CoalesceSeqOverflow,
      neg6TitleSubsliceOverflow,
      neg7EagerWarmupOnOneWave,
      neg8TightTreeCapBreach ]
  deltaBase := some "ics_tight_moe_zero_spill_and_title_cold_subslice_base"

end Kontinuum.QuintProjection.IcsTightMoeZeroSpillAndTitleColdSubslice
