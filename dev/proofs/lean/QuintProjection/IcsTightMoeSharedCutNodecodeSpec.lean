import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Tight-Headroom Sparse-MoE Query-Prefix
Amortization, Union-Fold Same-Cut Coalescing, Multi-Hole Closed-Set Tree
Shortlist & Compressor-Aware Anti-Swap Guard (`ND-3a..3e`)
(`IcsTightMoeSharedCutNodecodeSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsTightMoeSharedCutNodecode

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Nd3TraceState where
  wiredBudgetMiB         : Nat
  fpBaselineBudgetMiB    : Nat
  hostUmaCapMiB          : Nat
  coalescedWaves         : Nat
  seqWaves               : Nat
  intraTurnCutSwitches   : Nat
  spineExactErr          : Nat
  zeroUlpPruneErr        : Nat
  verifyFidelityErr      : Nat
  silentFoldOmitErr      : Nat
  gdnTreeCoalesceErr     : Nat
  crossHoleLeakErr       : Nat
  compressorOvershootErr : Nat
  waveExpansionErr       : Nat

inductive Nd3Effect where
  | tightMoePrefixPrune
  | zeroUlpExactWave
  | unionFoldMountOnce
  | coalescedClosedSetTreeWave
  | gdnLinearClosedSetFallback
  | compressorAwareBudgetContract
  | resetTurnCounters

def nd3Inv (s : Nd3TraceState) : Prop :=
  s.wiredBudgetMiB ≤ s.fpBaselineBudgetMiB ∧
  s.wiredBudgetMiB ≤ s.hostUmaCapMiB ∧
  s.coalescedWaves ≤ s.seqWaves ∧
  s.intraTurnCutSwitches = 0 ∧
  s.spineExactErr = 0 ∧
  s.zeroUlpPruneErr = 0 ∧
  s.verifyFidelityErr = 0 ∧
  s.silentFoldOmitErr = 0 ∧
  s.gdnTreeCoalesceErr = 0 ∧
  s.crossHoleLeakErr = 0 ∧
  s.compressorOvershootErr = 0 ∧
  s.waveExpansionErr = 0

def nd3Auth (_s : Nd3TraceState) : Nd3Effect → Prop
  | _ => True

def nd3Transition (s : Nd3TraceState) : Nd3Effect → Nd3TraceState
  | .tightMoePrefixPrune =>
      { s with
        coalescedWaves := s.coalescedWaves + 1,
        seqWaves := s.seqWaves + 1 }
  | .zeroUlpExactWave =>
      { s with
        coalescedWaves := s.coalescedWaves + 1,
        seqWaves := s.seqWaves + 1 }
  | .unionFoldMountOnce =>
      { s with intraTurnCutSwitches := 0 }
  | .coalescedClosedSetTreeWave =>
      { s with
        coalescedWaves := s.coalescedWaves + 1,
        seqWaves := s.seqWaves + 2 }
  | .gdnLinearClosedSetFallback =>
      { s with
        coalescedWaves := s.coalescedWaves + 2,
        seqWaves := s.seqWaves + 2 }
  | .compressorAwareBudgetContract =>
      { s with
        wiredBudgetMiB := Nat.min s.hostUmaCapMiB (Nat.min s.fpBaselineBudgetMiB 4901) }
  | .resetTurnCounters =>
      { s with
        coalescedWaves := 0,
        seqWaves := 0,
        intraTurnCutSwitches := 0 }

@[instance_reducible]
def nd3Protocol : Protocol Nd3TraceState Nd3Effect where
  inv := nd3Inv
  authorized := nd3Auth
  transition := fun s e s' => s' = nd3Transition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    cases e <;> simp only [nd3Transition, nd3Inv, nd3Auth, Nat.min_def] at hauth ⊢
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h1, h2, h3, trivial, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩
    · refine ⟨?_, ?_, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12⟩ <;> repeat (first | split | omega)
    · exact ⟨h1, h2, by omega, trivial, h5, h6, h7, h8, h9, h10, h11, h12⟩

theorem nd3_protocol_trace_sound
    {s0 s1 : Nd3TraceState} {tr : List Nd3Effect}
    (hinit : nd3Inv s0)
    (htr : AuthorizedTrace nd3Protocol.toEffectSystem s0 tr s1) :
    nd3Inv s1 :=
  nd3Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathTightMoeSharedCutNodecodeRun",
            steps :=
              [ .call "unionFoldMountOnce" [],
                .call "compressorAwareBudgetContract" [],
                .call "coalescedClosedSetTreeWave" [],
                .call "tightMoePrefixPrune" [],
                .call "zeroUlpExactWave" [],
                .call "gdnLinearClosedSetFallback" [],
                .call "resetTurnCounters" [],
                .expect (.conj
                  [ (v "wiredBudgetMiB").le (v "fpBaselineBudgetMiB"),
                    (v "wiredBudgetMiB").le (v "hostUmaCapMiB"),
                    (v "coalescedWaves").le (v "seqWaves"),
                    (v "intraTurnCutSwitches").eq (.int 0),
                    (v "spineExactErr").eq (.int 0),
                    (v "zeroUlpPruneErr").eq (.int 0),
                    (v "verifyFidelityErr").eq (.int 0),
                    (v "silentFoldOmitErr").eq (.int 0),
                    (v "gdnTreeCoalesceErr").eq (.int 0),
                    (v "crossHoleLeakErr").eq (.int 0),
                    (v "compressorOvershootErr").eq (.int 0),
                    (v "waveExpansionErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "nd3BudgetAndWaveDominanceInv",
            expr := .conj
              [ (v "wiredBudgetMiB").le (v "fpBaselineBudgetMiB"),
                (v "wiredBudgetMiB").le (v "hostUmaCapMiB"),
                (v "coalescedWaves").le (v "seqWaves"),
                (v "intraTurnCutSwitches").eq (.int 0) ] },
          { name := "zeroNd3FaultsInv",
            expr := .conj
              [ (v "spineExactErr").eq (.int 0),
                (v "zeroUlpPruneErr").eq (.int 0),
                (v "verifyFidelityErr").eq (.int 0),
                (v "silentFoldOmitErr").eq (.int 0),
                (v "gdnTreeCoalesceErr").eq (.int 0),
                (v "crossHoleLeakErr").eq (.int 0),
                (v "compressorOvershootErr").eq (.int 0),
                (v "waveExpansionErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "tightMoePrefixPrune",
            guards := [],
            updates :=
              [ ("coalescedWaves", (v "coalescedWaves").add (.int 1)),
                ("seqWaves", (v "seqWaves").add (.int 1)) ] },
          { name := "zeroUlpExactWave",
            guards := [],
            updates :=
              [ ("coalescedWaves", (v "coalescedWaves").add (.int 1)),
                ("seqWaves", (v "seqWaves").add (.int 1)) ] },
          { name := "unionFoldMountOnce",
            guards := [],
            updates := [ ("intraTurnCutSwitches", .int 0) ] },
          { name := "coalescedClosedSetTreeWave",
            guards := [],
            updates :=
              [ ("coalescedWaves", (v "coalescedWaves").add (.int 1)),
                ("seqWaves", (v "seqWaves").add (.int 2)) ] },
          { name := "gdnLinearClosedSetFallback",
            guards := [],
            updates :=
              [ ("coalescedWaves", (v "coalescedWaves").add (.int 2)),
                ("seqWaves", (v "seqWaves").add (.int 2)) ] },
          { name := "compressorAwareBudgetContract",
            guards := [ (v "wiredBudgetMiB").le (v "fpBaselineBudgetMiB") ],
            updates := [ ("wiredBudgetMiB", .int 4901) ] },
          { name := "resetTurnCounters",
            guards := [],
            updates :=
              [ ("coalescedWaves", .int 0),
                ("seqWaves", .int 0),
                ("intraTurnCutSwitches", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "wiredBudgetMiB",         ty := .int, init := .int 4901 },
          { name := "fpBaselineBudgetMiB",    ty := .int, init := .int 7449 },
          { name := "hostUmaCapMiB",          ty := .int, init := .int 21300 },
          { name := "coalescedWaves",         ty := .int, init := .int 0 },
          { name := "seqWaves",               ty := .int, init := .int 0 },
          { name := "intraTurnCutSwitches",   ty := .int, init := .int 0 },
          { name := "spineExactErr",          ty := .int, init := .int 0 },
          { name := "zeroUlpPruneErr",        ty := .int, init := .int 0 },
          { name := "verifyFidelityErr",      ty := .int, init := .int 0 },
          { name := "silentFoldOmitErr",      ty := .int, init := .int 0 },
          { name := "gdnTreeCoalesceErr",     ty := .int, init := .int 0 },
          { name := "crossHoleLeakErr",       ty := .int, init := .int 0 },
          { name := "compressorOvershootErr", ty := .int, init := .int 0 },
          { name := "waveExpansionErr",       ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_tight_moe_shared_cut_nodecode_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ND3-1..8`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1SpineExactDrop : QntSpec :=
  mkMutant "neg1_nd3_spine_exact_drop" "attackDropSpineExact" "spineExactErr"

def neg2ZeroUlpPrune : QntSpec :=
  mkMutant "neg2_nd3_zero_ulp_prune" "attackZeroUlpPrune" "zeroUlpPruneErr"

def neg3VerifyFidelityDrop : QntSpec :=
  mkMutant "neg3_nd3_verify_fidelity_drop" "attackVerifyFidelityDrop" "verifyFidelityErr"

def neg4SilentFoldOmission : QntSpec :=
  mkMutant "neg4_nd3_silent_fold_omission" "attackSilentFoldOmit" "silentFoldOmitErr"
    [ ("intraTurnCutSwitches", .int 2) ]

def neg5GdnTreeCoalesce : QntSpec :=
  mkMutant "neg5_nd3_gdn_tree_coalesce" "attackGdnTreeCoalesce" "gdnTreeCoalesceErr"

def neg6CrossHoleLeak : QntSpec :=
  mkMutant "neg6_nd3_cross_hole_leak" "attackCrossHoleLeak" "crossHoleLeakErr"

def neg7CompressorOvershoot : QntSpec :=
  mkMutant "neg7_nd3_compressor_overshoot" "attackCompressorOvershoot" "compressorOvershootErr"
    [ ("wiredBudgetMiB", .int 8200) ]

def neg8WaveExpansion : QntSpec :=
  mkMutant "neg8_nd3_wave_expansion" "attackWaveExpansion" "waveExpansionErr"
    [ ("coalescedWaves", .int 3), ("seqWaves", .int 2) ]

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
    neg1SpineExactDrop.vars = positiveSpec.vars ∧
    neg1SpineExactDrop.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2ZeroUlpPrune.vars = positiveSpec.vars ∧
    neg2ZeroUlpPrune.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3VerifyFidelityDrop.vars = positiveSpec.vars ∧
    neg3VerifyFidelityDrop.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4SilentFoldOmission.vars = positiveSpec.vars ∧
    neg4SilentFoldOmission.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5GdnTreeCoalesce.vars = positiveSpec.vars ∧
    neg5GdnTreeCoalesce.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6CrossHoleLeak.vars = positiveSpec.vars ∧
    neg6CrossHoleLeak.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7CompressorOvershoot.vars = positiveSpec.vars ∧
    neg7CompressorOvershoot.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8WaveExpansion.vars = positiveSpec.vars ∧
    neg8WaveExpansion.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_tight_moe_shared_cut_nodecode_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsTightMoeSharedCutNodecodeSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1SpineExactDrop,
      neg2ZeroUlpPrune,
      neg3VerifyFidelityDrop,
      neg4SilentFoldOmission,
      neg5GdnTreeCoalesce,
      neg6CrossHoleLeak,
      neg7CompressorOvershoot,
      neg8WaveExpansion ]
  deltaBase := some "ics_tight_moe_shared_cut_nodecode_base"

end Kontinuum.QuintProjection.IcsTightMoeSharedCutNodecode
