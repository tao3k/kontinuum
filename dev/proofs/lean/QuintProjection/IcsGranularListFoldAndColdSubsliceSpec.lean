import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Engineering Rules & POO Policies `ND-6a..6e`:
Lossless Granular ORG Plain-List Partitioning & Shannon Self-Information Selective
Unfold, Prompt-Embedded Value Novelty Guard (`H(V|Q) > 0`), Bounded Defeat-Fenced
BPE Cold-Tail Sub-Slices, Monotonic Cross-Cut / Honest M-Cone Wave Accounting &
Multi-Clause Style Arity Generalization (`IcsGranularListFoldAndColdSubsliceSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsGranularListFoldAndColdSubslice

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Nd6TraceState where
  liveEpoch            : Nat
  listItemsTotal       : Nat
  listChunksActive     : Nat
  listChunkCap         : Nat
  coldWaves            : Nat
  baselineWaves        : Nat
  mconeReportedWaves   : Nat
  mconeActualWaves     : Nat
  omissionErr          : Nat
  embeddedFpvTaxErr    : Nat
  subsliceFenceErr     : Nat
  subsliceCapErr       : Nat
  negWaveDeltaErr      : Nat
  hiddenStemWaveErr    : Nat
  styleLeakageErr      : Nat
  arityIsolationErr    : Nat

inductive Nd6Effect where
  | granularSelectiveFoldMount
  | universalQueryFailClosedMount
  | embeddedValueSkipColdFpv
  | bpeSubsliceColdWave
  | crossCutResetWaveDelta
  | honestMconeBatch
  | multiClauseCrossSectionHit
  | bumpEpochReset

def nd6Inv (s : Nd6TraceState) : Prop :=
  s.listChunksActive ≤ s.listChunkCap ∧
  s.coldWaves ≤ s.baselineWaves ∧
  s.mconeReportedWaves = s.mconeActualWaves ∧
  s.omissionErr = 0 ∧
  s.embeddedFpvTaxErr = 0 ∧
  s.subsliceFenceErr = 0 ∧
  s.subsliceCapErr = 0 ∧
  s.negWaveDeltaErr = 0 ∧
  s.hiddenStemWaveErr = 0 ∧
  s.styleLeakageErr = 0 ∧
  s.arityIsolationErr = 0

def nd6Auth (_s : Nd6TraceState) : Nd6Effect → Prop
  | _ => True

def nd6Transition (s : Nd6TraceState) : Nd6Effect → Nd6TraceState
  | .granularSelectiveFoldMount =>
      { s with listChunksActive := Nat.min 2 s.listChunkCap }
  | .universalQueryFailClosedMount =>
      { s with listChunksActive := Nat.min s.listItemsTotal s.listChunkCap }
  | .embeddedValueSkipColdFpv =>
      { s with
        coldWaves := s.coldWaves + 1,
        baselineWaves := s.baselineWaves + 1 }
  | .bpeSubsliceColdWave =>
      { s with
        coldWaves := s.coldWaves + 2,
        baselineWaves := s.baselineWaves + 6 }
  | .crossCutResetWaveDelta =>
      { s with
        coldWaves := s.coldWaves + 3,
        baselineWaves := s.baselineWaves + 5 }
  | .honestMconeBatch =>
      { s with
        mconeReportedWaves := s.mconeReportedWaves + 26,
        mconeActualWaves := s.mconeActualWaves + 26 }
  | .multiClauseCrossSectionHit =>
      { s with
        coldWaves := s.coldWaves + 2,
        baselineWaves := s.baselineWaves + 8 }
  | .bumpEpochReset =>
      { s with
        liveEpoch := s.liveEpoch + 1,
        coldWaves := 0,
        baselineWaves := 0 }

@[instance_reducible]
def nd6Protocol : Protocol Nd6TraceState Nd6Effect where
  inv := nd6Inv
  authorized := nd6Auth
  transition := fun s e s' => s' = nd6Transition s e
  step_sound := by
    intro s e s' hinv hauth hstep
    subst hstep
    rcases hinv with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    cases e <;> simp only [nd6Transition, nd6Inv, nd6Auth, Nat.min_def] at hauth ⊢
    · refine ⟨?_, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
      split <;> omega
    · refine ⟨?_, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
      split <;> omega
    · exact ⟨h1, by omega, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨h1, by omega, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨h1, by omega, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨h1, h2, by omega, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨h1, by omega, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩
    · exact ⟨h1, by omega, h3, h4, h5, h6, h7, h8, h9, h10, h11⟩

theorem nd6_protocol_trace_sound
    {s0 s1 : Nd6TraceState} {tr : List Nd6Effect}
    (hinit : nd6Inv s0)
    (htr : AuthorizedTrace nd6Protocol.toEffectSystem s0 tr s1) :
    nd6Inv s1 :=
  nd6Protocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Spec + 8 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathGranularListFoldAndColdSubsliceRun",
            steps :=
              [ .call "granularSelectiveFoldMount" [],
                .call "universalQueryFailClosedMount" [],
                .call "embeddedValueSkipColdFpv" [],
                .call "bpeSubsliceColdWave" [],
                .call "crossCutResetWaveDelta" [],
                .call "honestMconeBatch" [],
                .call "multiClauseCrossSectionHit" [],
                .call "bumpEpochReset" [],
                .expect (.conj
                  [ (v "listChunksActive").le (v "listChunkCap"),
                    (v "coldWaves").le (v "baselineWaves"),
                    (v "mconeReportedWaves").eq (v "mconeActualWaves"),
                    (v "omissionErr").eq (.int 0),
                    (v "embeddedFpvTaxErr").eq (.int 0),
                    (v "subsliceFenceErr").eq (.int 0),
                    (v "subsliceCapErr").eq (.int 0),
                    (v "negWaveDeltaErr").eq (.int 0),
                    (v "hiddenStemWaveErr").eq (.int 0),
                    (v "styleLeakageErr").eq (.int 0),
                    (v "arityIsolationErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "nd6GranularFoldAndHonestWaveClosureInv",
            expr := .conj
              [ (v "listChunksActive").le (v "listChunkCap"),
                (v "coldWaves").le (v "baselineWaves"),
                (v "mconeReportedWaves").eq (v "mconeActualWaves") ] },
          { name := "zeroNd6FaultsInv",
            expr := .conj
              [ (v "omissionErr").eq (.int 0),
                (v "embeddedFpvTaxErr").eq (.int 0),
                (v "subsliceFenceErr").eq (.int 0),
                (v "subsliceCapErr").eq (.int 0),
                (v "negWaveDeltaErr").eq (.int 0),
                (v "hiddenStemWaveErr").eq (.int 0),
                (v "styleLeakageErr").eq (.int 0),
                (v "arityIsolationErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "granularSelectiveFoldMount",
            guards := [],
            updates := [ ("listChunksActive", .int 2) ] },
          { name := "universalQueryFailClosedMount",
            guards := [],
            updates := [ ("listChunksActive", v "listChunkCap") ] },
          { name := "embeddedValueSkipColdFpv",
            guards := [],
            updates :=
              [ ("coldWaves", (v "coldWaves").add (.int 1)),
                ("baselineWaves", (v "baselineWaves").add (.int 1)) ] },
          { name := "bpeSubsliceColdWave",
            guards := [],
            updates :=
              [ ("coldWaves", (v "coldWaves").add (.int 2)),
                ("baselineWaves", (v "baselineWaves").add (.int 6)) ] },
          { name := "crossCutResetWaveDelta",
            guards := [],
            updates :=
              [ ("coldWaves", (v "coldWaves").add (.int 3)),
                ("baselineWaves", (v "baselineWaves").add (.int 5)) ] },
          { name := "honestMconeBatch",
            guards := [],
            updates :=
              [ ("mconeReportedWaves", (v "mconeReportedWaves").add (.int 26)),
                ("mconeActualWaves", (v "mconeActualWaves").add (.int 26)) ] },
          { name := "multiClauseCrossSectionHit",
            guards := [],
            updates :=
              [ ("coldWaves", (v "coldWaves").add (.int 2)),
                ("baselineWaves", (v "baselineWaves").add (.int 8)) ] },
          { name := "bumpEpochReset",
            guards := [],
            updates :=
              [ ("liveEpoch", (v "liveEpoch").add (.int 1)),
                ("coldWaves", .int 0),
                ("baselineWaves", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "liveEpoch",          ty := .int, init := .int 1 },
          { name := "listItemsTotal",     ty := .int, init := .int 24 },
          { name := "listChunksActive",   ty := .int, init := .int 0 },
          { name := "listChunkCap",       ty := .int, init := .int 24 },
          { name := "coldWaves",          ty := .int, init := .int 0 },
          { name := "baselineWaves",      ty := .int, init := .int 0 },
          { name := "mconeReportedWaves", ty := .int, init := .int 0 },
          { name := "mconeActualWaves",   ty := .int, init := .int 0 },
          { name := "omissionErr",        ty := .int, init := .int 0 },
          { name := "embeddedFpvTaxErr",  ty := .int, init := .int 0 },
          { name := "subsliceFenceErr",   ty := .int, init := .int 0 },
          { name := "subsliceCapErr",     ty := .int, init := .int 0 },
          { name := "negWaveDeltaErr",    ty := .int, init := .int 0 },
          { name := "hiddenStemWaveErr",  ty := .int, init := .int 0 },
          { name := "styleLeakageErr",    ty := .int, init := .int 0 },
          { name := "arityIsolationErr",  ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_granular_list_fold_and_cold_subslice_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ND6-1..8`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

def neg1UniversalOmission : QntSpec :=
  mkMutant "neg1_nd6_universal_omission" "attackUniversalOmission" "omissionErr"

def neg2EmbeddedValueColdFpvTax : QntSpec :=
  mkMutant "neg2_nd6_embedded_value_cold_fpv_tax" "attackEmbeddedValueColdFpvTax" "embeddedFpvTaxErr"

def neg3StaleOrUnsyncedSubslice : QntSpec :=
  mkMutant "neg3_nd6_stale_or_unsynced_subslice" "attackStaleOrUnsyncedSubslice" "subsliceFenceErr"

def neg4SubsliceCapOverflow : QntSpec :=
  mkMutant "neg4_nd6_subslice_cap_overflow" "attackSubsliceCapOverflow" "subsliceCapErr"

def neg5NegativeCrossCutWaveDelta : QntSpec :=
  mkMutant "neg5_nd6_negative_crosscut_wave_delta" "attackNegativeCrossCutWaveDelta" "negWaveDeltaErr"

def neg6HiddenMconeStemWaves : QntSpec :=
  mkMutant "neg6_nd6_hidden_mcone_stem_waves" "attackHiddenMconeStemWaves" "hiddenStemWaveErr"
    [ ("mconeReportedWaves", (v "mconeActualWaves").add (.int 7)) ]

def neg7CrossTenantOrRawStyleLeak : QntSpec :=
  mkMutant "neg7_nd6_crosstenant_or_raw_style_leak" "attackCrossTenantOrRawStyleLeak" "styleLeakageErr"

def neg8SingleToMultiArityBreach : QntSpec :=
  mkMutant "neg8_nd6_single_to_multi_arity_breach" "attackSingleToMultiArityBreach" "arityIsolationErr"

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
    neg1UniversalOmission.vars = positiveSpec.vars ∧
    neg1UniversalOmission.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2EmbeddedValueColdFpvTax.vars = positiveSpec.vars ∧
    neg2EmbeddedValueColdFpvTax.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3StaleOrUnsyncedSubslice.vars = positiveSpec.vars ∧
    neg3StaleOrUnsyncedSubslice.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4SubsliceCapOverflow.vars = positiveSpec.vars ∧
    neg4SubsliceCapOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5NegativeCrossCutWaveDelta.vars = positiveSpec.vars ∧
    neg5NegativeCrossCutWaveDelta.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6HiddenMconeStemWaves.vars = positiveSpec.vars ∧
    neg6HiddenMconeStemWaves.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7CrossTenantOrRawStyleLeak.vars = positiveSpec.vars ∧
    neg7CrossTenantOrRawStyleLeak.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8SingleToMultiArityBreach.vars = positiveSpec.vars ∧
    neg8SingleToMultiArityBreach.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_granular_list_fold_and_cold_subslice_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsGranularListFoldAndColdSubsliceSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1UniversalOmission,
      neg2EmbeddedValueColdFpvTax,
      neg3StaleOrUnsyncedSubslice,
      neg4SubsliceCapOverflow,
      neg5NegativeCrossCutWaveDelta,
      neg6HiddenMconeStemWaves,
      neg7CrossTenantOrRawStyleLeak,
      neg8SingleToMultiArityBreach ]
  deltaBase := some "ics_granular_list_fold_and_cold_subslice_base"

end Kontinuum.QuintProjection.IcsGranularListFoldAndColdSubslice
