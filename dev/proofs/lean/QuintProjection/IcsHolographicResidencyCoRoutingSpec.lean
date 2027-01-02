import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 33:
Cache-Aware Holographic Co-Routing, Zero-Weight Co-Router Elimination &
Entropy-Certified Resident-First Cold-Miss Mass Pruning
(`IcsHolographicResidencyCoRoutingSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsHolographicResidencyCoRouting

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure HrCoRoutingTraceState where
  certAlphaQ16             : Nat
  resMassFloorQ16          : Nat
  topK                     : Nat
  kMin                     : Nat
  batchSize                : Nat
  isPrefill                : Nat
  origMass                 : Nat
  survMass                 : Nat
  keptCount                : Nat
  droppedCold              : Nat
  droppedResident          : Nat
  zeroWeightMaterialized   : Nat
  renormApplied            : Nat
  capPerLayer              : Nat
  activeWaveExperts        : Nat
  zeroWeightErr            : Nat
  exactCertDropErr         : Nat
  prefillPruneErr          : Nat
  residentDropErr          : Nat
  massFloorErr             : Nat
  kMinBreachErr            : Nat
  missingRenormErr         : Nat
  spineRowExactErr         : Nat

inductive HrCoRoutingEffect where
  | morphToZeroUlpExact
  | morphToArgmaxCert
  | morphToBoundedKlCert
  | runExactPrefillWave
  | runCoRoutedDecodeB1
  | runCoRoutedSpecBatchB4
  | failClosedHighEntropyWave

def hrInv (s : HrCoRoutingTraceState) : Prop :=
  s.resMassFloorQ16 ≥ 39322 ∧
  s.resMassFloorQ16 ≤ 65536 ∧
  (s.certAlphaQ16 = 0 → s.resMassFloorQ16 = 65536) ∧
  s.kMin ≥ 1 ∧
  s.kMin ≤ s.topK ∧
  s.keptCount ≥ s.kMin ∧
  s.keptCount ≤ s.topK ∧
  s.droppedResident = 0 ∧
  s.zeroWeightMaterialized = 0 ∧
  (s.isPrefill = 1 → s.droppedCold = 0) ∧
  (s.resMassFloorQ16 = 65536 → s.droppedCold = 0) ∧
  s.survMass * 65536 ≥ s.origMass * s.resMassFloorQ16 ∧
  (s.droppedCold > 0 → s.renormApplied = 1) ∧
  s.activeWaveExperts ≤ s.capPerLayer ∧
  s.zeroWeightErr = 0 ∧
  s.exactCertDropErr = 0 ∧
  s.prefillPruneErr = 0 ∧
  s.residentDropErr = 0 ∧
  s.massFloorErr = 0 ∧
  s.kMinBreachErr = 0 ∧
  s.missingRenormErr = 0 ∧
  s.spineRowExactErr = 0

def hrAuth (s : HrCoRoutingTraceState) : HrCoRoutingEffect → Prop
  | .morphToZeroUlpExact =>
      s.zeroWeightMaterialized = 0 ∧ s.droppedResident = 0
  | .morphToArgmaxCert =>
      s.zeroWeightMaterialized = 0 ∧ s.droppedResident = 0
  | .morphToBoundedKlCert =>
      s.zeroWeightMaterialized = 0 ∧ s.droppedResident = 0
  | .runExactPrefillWave =>
      s.topK ≤ s.capPerLayer ∧ s.kMin ≤ s.topK
  | .runCoRoutedDecodeB1 =>
      s.resMassFloorQ16 ≤ 52431 ∧ s.topK ≥ 6 ∧ s.topK ≤ s.capPerLayer ∧ s.kMin ≤ 6
  | .runCoRoutedSpecBatchB4 =>
      s.resMassFloorQ16 ≤ 52431 ∧ s.topK ≥ 6 ∧ 22 ≤ s.capPerLayer ∧ s.kMin ≤ 6
  | .failClosedHighEntropyWave =>
      s.zeroWeightMaterialized = 0 ∧ s.topK ≤ s.capPerLayer

def hrStep (s : HrCoRoutingTraceState) : HrCoRoutingEffect → HrCoRoutingTraceState
  | .morphToZeroUlpExact =>
      { s with
          certAlphaQ16 := 0,
          resMassFloorQ16 := 65536,
          isPrefill := 0,
          origMass := 1000,
          survMass := 1000,
          keptCount := s.topK,
          droppedCold := 0,
          renormApplied := 0 }
  | .morphToArgmaxCert =>
      { s with
          certAlphaQ16 := 34499,
          resMassFloorQ16 := 52431,
          isPrefill := 0,
          origMass := 1000,
          survMass := 1000,
          keptCount := s.topK,
          droppedCold := 0,
          renormApplied := 0 }
  | .morphToBoundedKlCert =>
      { s with
          certAlphaQ16 := 16076,
          resMassFloorQ16 := 45430,
          isPrefill := 0,
          origMass := 1000,
          survMass := 1000,
          keptCount := s.topK,
          droppedCold := 0,
          renormApplied := 0 }
  | .runExactPrefillWave =>
      { s with
          batchSize := 81,
          isPrefill := 1,
          origMass := 1000,
          survMass := 1000,
          keptCount := s.topK,
          droppedCold := 0,
          droppedResident := 0,
          zeroWeightMaterialized := 0,
          renormApplied := 0,
          activeWaveExperts := s.capPerLayer }
  | .runCoRoutedDecodeB1 =>
      { s with
          batchSize := 1,
          isPrefill := 0,
          origMass := 1000,
          survMass := 850,
          keptCount := 6,
          droppedCold := s.topK - 6,
          renormApplied := 1,
          activeWaveExperts := 6 }
  | .runCoRoutedSpecBatchB4 =>
      { s with
          batchSize := 4,
          isPrefill := 0,
          origMass := 1000,
          survMass := 850,
          keptCount := 6,
          droppedCold := s.topK - 6,
          renormApplied := 1,
          activeWaveExperts := 20 }
  | .failClosedHighEntropyWave =>
      { s with
          certAlphaQ16 := 0,
          resMassFloorQ16 := 65536,
          batchSize := 1,
          isPrefill := 0,
          origMass := 1000,
          survMass := 1000,
          keptCount := s.topK,
          droppedCold := 0,
          renormApplied := 0,
          activeWaveExperts := s.topK }

def hrInit : HrCoRoutingTraceState :=
  { certAlphaQ16 := 0,
    resMassFloorQ16 := 65536,
    topK := 8,
    kMin := 4,
    batchSize := 1,
    isPrefill := 0,
    origMass := 1000,
    survMass := 1000,
    keptCount := 8,
    droppedCold := 0,
    droppedResident := 0,
    zeroWeightMaterialized := 0,
    renormApplied := 0,
    capPerLayer := 28,
    activeWaveExperts := 0,
    zeroWeightErr := 0,
    exactCertDropErr := 0,
    prefillPruneErr := 0,
    residentDropErr := 0,
    massFloorErr := 0,
    kMinBreachErr := 0,
    missingRenormErr := 0,
    spineRowExactErr := 0 }

@[instance_reducible]
def hrCoRoutingProtocol : Protocol HrCoRoutingTraceState HrCoRoutingEffect where
  inv := hrInv
  authorized := hrAuth
  transition := fun s e s' => s' = hrStep s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with
      ⟨hFlLo, hFlHi, hExFl, hKm1, hKmK, hKpLo, hKpHi, hDrRes, hZw, hPf,
       hExDr, _hMass, hRen, hAw, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    clear _hMass
    cases e <;> dsimp only [hrStep, hrInv, hrAuth] at hAuth ⊢
    all_goals
      refine ⟨by omega, by omega, by intro _; omega, by omega, by omega, by omega, by omega,
              by omega, by omega, by intro _; omega, by intro _; omega,
              by omega, by intro _; omega, by omega,
              hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩

theorem hrInit_inv : hrInv hrInit := by
  dsimp only [hrInv, hrInit]
  refine ⟨by omega, by omega, by intro _; omega, by omega, by omega, by omega, by omega,
          rfl, rfl, by intro _; omega, by intro _; omega, by omega, by intro _; omega, by omega,
          rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem hrCoRouting_trace_soundness
    {s0 s1 : HrCoRoutingTraceState} {tr : List HrCoRoutingEffect}
    (hinit : hrCoRoutingProtocol.inv s0)
    (htr : AuthorizedTrace hrCoRoutingProtocol.toEffectSystem s0 tr s1) :
    hrInv s1 :=
  hrCoRoutingProtocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Positive Model + 7 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathHolographicResidencyCoRoutingRun",
            steps :=
              [ .call "runExactPrefillWave" [],
                .call "morphToArgmaxCert" [],
                .call "runCoRoutedDecodeB1" [],
                .call "runCoRoutedSpecBatchB4" [],
                .call "morphToBoundedKlCert" [],
                .call "runCoRoutedDecodeB1" [],
                .call "failClosedHighEntropyWave" [],
                .expect (.conj
                  [ (v "certAlphaQ16").eq (.int 0),
                    (v "resMassFloorQ16").eq (.int 65536),
                    (v "droppedCold").eq (.int 0),
                    (v "droppedResident").eq (.int 0),
                    (v "zeroWeightMaterialized").eq (.int 0),
                    (v "activeWaveExperts").le (v "capPerLayer"),
                    (v "zeroWeightErr").eq (.int 0),
                    (v "exactCertDropErr").eq (.int 0),
                    (v "prefillPruneErr").eq (.int 0),
                    (v "residentDropErr").eq (.int 0),
                    (v "massFloorErr").eq (.int 0),
                    (v "kMinBreachErr").eq (.int 0),
                    (v "missingRenormErr").eq (.int 0),
                    (v "spineRowExactErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "hrCoRoutingMassFloorAndSanctityInv",
            expr := .conj
              [ (v "resMassFloorQ16").ge (.int 39322),
                (v "resMassFloorQ16").le (.int 65536),
                ((v "certAlphaQ16").eq (.int 0)).implies ((v "resMassFloorQ16").eq (.int 65536)),
                (v "kMin").ge (.int 1),
                (v "kMin").le (v "topK"),
                (v "keptCount").ge (v "kMin"),
                (v "keptCount").le (v "topK"),
                (v "droppedResident").eq (.int 0),
                (v "zeroWeightMaterialized").eq (.int 0),
                ((v "isPrefill").eq (.int 1)).implies ((v "droppedCold").eq (.int 0)),
                ((v "resMassFloorQ16").eq (.int 65536)).implies ((v "droppedCold").eq (.int 0)),
                ((v "survMass").mul (.int 65536)).ge ((v "origMass").mul (v "resMassFloorQ16")),
                ((v "droppedCold").gt (.int 0)).implies ((v "renormApplied").eq (.int 1)),
                (v "activeWaveExperts").le (v "capPerLayer") ] },
          { name := "zeroHrCoRoutingFaultsInv",
            expr := .conj
              [ (v "zeroWeightErr").eq (.int 0),
                (v "exactCertDropErr").eq (.int 0),
                (v "prefillPruneErr").eq (.int 0),
                (v "residentDropErr").eq (.int 0),
                (v "massFloorErr").eq (.int 0),
                (v "kMinBreachErr").eq (.int 0),
                (v "missingRenormErr").eq (.int 0),
                (v "spineRowExactErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "morphToZeroUlpExact",
            guards := [(v "zeroWeightMaterialized").eq (.int 0)],
            updates :=
              [ ("certAlphaQ16", .int 0),
                ("resMassFloorQ16", .int 65536),
                ("isPrefill", .int 0),
                ("origMass", .int 1000),
                ("survMass", .int 1000),
                ("keptCount", v "topK"),
                ("droppedCold", .int 0),
                ("renormApplied", .int 0) ] },
          { name := "morphToArgmaxCert",
            guards := [(v "zeroWeightMaterialized").eq (.int 0)],
            updates :=
              [ ("certAlphaQ16", .int 34499),
                ("resMassFloorQ16", .int 52431),
                ("isPrefill", .int 0),
                ("origMass", .int 1000),
                ("survMass", .int 1000),
                ("keptCount", v "topK"),
                ("droppedCold", .int 0),
                ("renormApplied", .int 0) ] },
          { name := "morphToBoundedKlCert",
            guards := [(v "zeroWeightMaterialized").eq (.int 0)],
            updates :=
              [ ("certAlphaQ16", .int 16076),
                ("resMassFloorQ16", .int 45430),
                ("isPrefill", .int 0),
                ("origMass", .int 1000),
                ("survMass", .int 1000),
                ("keptCount", v "topK"),
                ("droppedCold", .int 0),
                ("renormApplied", .int 0) ] },
          { name := "runExactPrefillWave",
            guards := [(v "topK").le (v "capPerLayer")],
            updates :=
              [ ("batchSize", .int 81),
                ("isPrefill", .int 1),
                ("origMass", .int 1000),
                ("survMass", .int 1000),
                ("keptCount", v "topK"),
                ("droppedCold", .int 0),
                ("droppedResident", .int 0),
                ("zeroWeightMaterialized", .int 0),
                ("renormApplied", .int 0),
                ("activeWaveExperts", v "capPerLayer") ] },
          { name := "runCoRoutedDecodeB1",
            guards :=
              [ (v "resMassFloorQ16").lt (.int 65536),
                (v "topK").le (v "capPerLayer") ],
            updates :=
              [ ("batchSize", .int 1),
                ("isPrefill", .int 0),
                ("origMass", .int 1000),
                ("survMass", .int 850),
                ("keptCount", .int 6),
                ("droppedCold", .int 2),
                ("renormApplied", .int 1),
                ("activeWaveExperts", .int 6) ] },
          { name := "runCoRoutedSpecBatchB4",
            guards :=
              [ (v "resMassFloorQ16").lt (.int 65536),
                (v "capPerLayer").ge (.int 22) ],
            updates :=
              [ ("batchSize", .int 4),
                ("isPrefill", .int 0),
                ("origMass", .int 1000),
                ("survMass", .int 850),
                ("keptCount", .int 6),
                ("droppedCold", .int 2),
                ("renormApplied", .int 1),
                ("activeWaveExperts", .int 20) ] },
          { name := "failClosedHighEntropyWave",
            guards := [(v "zeroWeightMaterialized").eq (.int 0)],
            updates :=
              [ ("certAlphaQ16", .int 0),
                ("resMassFloorQ16", .int 65536),
                ("batchSize", .int 1),
                ("isPrefill", .int 0),
                ("origMass", .int 1000),
                ("survMass", .int 1000),
                ("keptCount", v "topK"),
                ("droppedCold", .int 0),
                ("renormApplied", .int 0),
                ("activeWaveExperts", v "topK") ] } ],
      QntSpec.addVars
        [ { name := "certAlphaQ16",           ty := .int, init := .int 0 },
          { name := "resMassFloorQ16",        ty := .int, init := .int 65536 },
          { name := "topK",                   ty := .int, init := .int 8 },
          { name := "kMin",                   ty := .int, init := .int 4 },
          { name := "batchSize",              ty := .int, init := .int 1 },
          { name := "isPrefill",              ty := .int, init := .int 0 },
          { name := "origMass",               ty := .int, init := .int 1000 },
          { name := "survMass",               ty := .int, init := .int 1000 },
          { name := "keptCount",              ty := .int, init := .int 8 },
          { name := "droppedCold",            ty := .int, init := .int 0 },
          { name := "droppedResident",        ty := .int, init := .int 0 },
          { name := "zeroWeightMaterialized", ty := .int, init := .int 0 },
          { name := "renormApplied",          ty := .int, init := .int 0 },
          { name := "capPerLayer",            ty := .int, init := .int 28 },
          { name := "activeWaveExperts",      ty := .int, init := .int 0 },
          { name := "zeroWeightErr",          ty := .int, init := .int 0 },
          { name := "exactCertDropErr",       ty := .int, init := .int 0 },
          { name := "prefillPruneErr",        ty := .int, init := .int 0 },
          { name := "residentDropErr",        ty := .int, init := .int 0 },
          { name := "massFloorErr",           ty := .int, init := .int 0 },
          { name := "kMinBreachErr",          ty := .int, init := .int 0 },
          { name := "missingRenormErr",       ty := .int, init := .int 0 },
          { name := "spineRowExactErr",       ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_holographic_residency_corouting_spec")

private def mkNegMutant (modName actionName : String) (updates : List (String × QntExpr)) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [.bool true],
          updates := updates } ]

def neg1ZeroWeightMaterialized : QntSpec :=
  mkNegMutant "neg1_zero_weight_expert_materialized" "bugMaterializeZeroWeightSlot"
    [ ("zeroWeightMaterialized", .int 1), ("zeroWeightErr", .int 1) ]

def neg2ExactCertDrop : QntSpec :=
  mkNegMutant "neg2_exact_cert_drops_positive_expert" "bugDropUnderExactCert"
    [ ("certAlphaQ16", .int 0), ("resMassFloorQ16", .int 65536),
      ("droppedCold", .int 1), ("exactCertDropErr", .int 1) ]

def neg3PrefillPrune : QntSpec :=
  mkNegMutant "neg3_prefill_wave_prunes_cold_experts" "bugPrunePrefillWave"
    [ ("batchSize", .int 81), ("isPrefill", .int 1),
      ("droppedCold", .int 2), ("prefillPruneErr", .int 1) ]

def neg4ResidentHitDropped : QntSpec :=
  mkNegMutant "neg4_resident_hot_core_hit_dropped" "bugDropResidentHit"
    [ ("droppedResident", .int 1), ("residentDropErr", .int 1) ]

def neg5MassFloorBreach : QntSpec :=
  mkNegMutant "neg5_surviving_mass_below_cert_floor" "bugStopBelowMassFloor"
    [ ("certAlphaQ16", .int 34499), ("resMassFloorQ16", .int 52431),
      ("origMass", .int 1000), ("survMass", .int 700), ("massFloorErr", .int 1) ]

def neg6KMinFloorBreach : QntSpec :=
  mkNegMutant "neg6_kept_experts_below_kmin_floor" "bugDropBelowKMin"
    [ ("keptCount", .int 3), ("droppedCold", .int 5), ("kMinBreachErr", .int 1) ]

def neg7MissingRenorm : QntSpec :=
  mkNegMutant "neg7_missing_mass_conservation_renorm" "bugSkipRenormalization"
    [ ("certAlphaQ16", .int 34499), ("resMassFloorQ16", .int 52431),
      ("origMass", .int 1000), ("survMass", .int 850),
      ("droppedCold", .int 2), ("renormApplied", .int 0), ("missingRenormErr", .int 1) ]

def neg8SpineRowPruned : QntSpec :=
  mkNegMutant "neg8_spec_batch_prunes_spine_row" "bugPruneSpecSpineRow"
    [ ("batchSize", .int 4), ("droppedCold", .int 2), ("spineRowExactErr", .int 1) ]

theorem neg1_preserves_oracle :
    neg1ZeroWeightMaterialized.vars = positiveSpec.vars ∧
    neg1ZeroWeightMaterialized.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2ExactCertDrop.vars = positiveSpec.vars ∧
    neg2ExactCertDrop.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3PrefillPrune.vars = positiveSpec.vars ∧
    neg3PrefillPrune.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4ResidentHitDropped.vars = positiveSpec.vars ∧
    neg4ResidentHitDropped.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5MassFloorBreach.vars = positiveSpec.vars ∧
    neg5MassFloorBreach.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6KMinFloorBreach.vars = positiveSpec.vars ∧
    neg6KMinFloorBreach.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7MissingRenorm.vars = positiveSpec.vars ∧
    neg7MissingRenorm.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg8_preserves_oracle :
    neg8SpineRowPruned.vars = positiveSpec.vars ∧
    neg8SpineRowPruned.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_holographic_residency_corouting_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHolographicResidencyCoRoutingSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1ZeroWeightMaterialized,
      neg2ExactCertDrop,
      neg3PrefillPrune,
      neg4ResidentHitDropped,
      neg5MassFloorBreach,
      neg6KMinFloorBreach,
      neg7MissingRenorm,
      neg8SpineRowPruned ]
  deltaBase := some "ics_holographic_residency_corouting_base"

end Kontinuum.QuintProjection.IcsHolographicResidencyCoRouting
