import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Trace Soundness Proof for the First-Principles,
Machine-Agnostic, Model-Agnostic & Dynamic-Budget-Parameterized Roofline &
Engineering Constitution (`AR-1..AR-10` + 10 Oracle-Preserving Adversarial
Delta Mutants `neg1..neg10`).

Every observable in this state machine is an **architectural conservation invariant**
parameterized by dynamic policy budgets — ZERO hardcoded chip bandwidths, ZERO
hardcoded model sizes, and ZERO static fixed thresholds:
  - Dynamic budget variables `(maxDraftPct, maxKvPct, minAccPct)` may change at
    runtime as long as they preserve `100 + maxDraftPct + maxKvPct < minAccPct`.
  - Observed ratios `(draftOverheadPct, kvOverheadPct, acceptedGainPct)` must stay
    within the active dynamic budget so `100 + draftOverheadPct + kvOverheadPct < acceptedGainPct`.
  - Control-plane authority conservation: `memDeficit = 0 -> activeAuthorities = 0`;
    `memDeficit = 1 -> activeAuthorities = 1` (never `>= 2`).
  - Matrix-unit tile occupancy `tileOccupancyPct >= 100` & `cpuLayerSyncs = 0`.
  - Causal artifact dependency closure `uncoveredDeps = 0` & `ffiAdditions = 0`.
-/

namespace Kontinuum.QuintProjection.IcsRooflineAndEngineeringConstitution

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure RooflineConstitutionState where
  memDeficit                 : Nat   -- 0 = fits in memory, 1 = memory deficit
  maxDraftPct                : Nat   -- dynamic runtime budget (dimensionless %)
  maxKvPct                   : Nat   -- dynamic runtime budget (dimensionless %)
  minAccPct                  : Nat   -- dynamic runtime budget (dimensionless %)
  draftOverheadPct           : Nat   -- observed 100 * W_draft_tot / W_act
  kvOverheadPct              : Nat   -- observed 100 * W_kv / W_act
  acceptedGainPct            : Nat   -- observed 100 * E[L_acc]
  activeAuthorities          : Nat   -- 0 when memDeficit = 0, 1 when memDeficit = 1
  fragmentedSliceHandles     : Nat   -- 0 when memDeficit = 0
  cpuLayerSyncs              : Nat   -- 0 for 1-CB GPU execution
  tileOccupancyPct           : Nat   -- observed 100 * (B * K) / (E * T) (>= 100)
  uncoveredDeps              : Nat   -- 0 for total causal dependency closure
  ffiAdditions               : Nat   -- 0 (thin blind actuator boundary)
  silentFallbackErr          : Nat
  draftInversionErr          : Nat
  kvDominanceErr             : Nat
  multiAuthorityStackErr     : Nat
  zeroDeficitControlTaxErr   : Nat
  tileStarvationErr          : Nat
  partialDepClosureErr       : Nat
  verifyRollbackErr          : Nat
  heavyFfiCreepErr           : Nat
  strictContractBypassErr    : Nat

inductive RooflineConstitutionEffect where
  | enterZeroDeficitRegime
  | enterMemoryDeficitSingleAuth
  | executeTileSaturatedPrefill
  | updateDynamicBudgetAndVerify (newMaxDraft newMaxKv newMinAcc obsDraft obsKv obsAcc : Nat)
  | verifyCausalDependencyClosure
  | enforceStrictFastPathContract

def rcInv (s : RooflineConstitutionState) : Prop :=
  100 + s.maxDraftPct + s.maxKvPct < s.minAccPct ∧
  s.draftOverheadPct ≤ s.maxDraftPct ∧
  s.kvOverheadPct ≤ s.maxKvPct ∧
  s.minAccPct ≤ s.acceptedGainPct ∧
  100 + s.draftOverheadPct + s.kvOverheadPct < s.acceptedGainPct ∧
  s.activeAuthorities ≤ 1 ∧
  (s.memDeficit = 0 → s.activeAuthorities = 0 ∧ s.fragmentedSliceHandles = 0) ∧
  s.cpuLayerSyncs = 0 ∧
  s.tileOccupancyPct ≥ 100 ∧
  s.uncoveredDeps = 0 ∧
  s.ffiAdditions = 0 ∧
  s.silentFallbackErr = 0 ∧
  s.draftInversionErr = 0 ∧
  s.kvDominanceErr = 0 ∧
  s.multiAuthorityStackErr = 0 ∧
  s.zeroDeficitControlTaxErr = 0 ∧
  s.tileStarvationErr = 0 ∧
  s.partialDepClosureErr = 0 ∧
  s.verifyRollbackErr = 0 ∧
  s.heavyFfiCreepErr = 0 ∧
  s.strictContractBypassErr = 0

def rcAuth (_s : RooflineConstitutionState) : RooflineConstitutionEffect → Prop
  | .updateDynamicBudgetAndVerify md mk ma od ok oa =>
      100 + md + mk < ma ∧ od ≤ md ∧ ok ≤ mk ∧ ma ≤ oa
  | _ => True

def rcTransition (s : RooflineConstitutionState) :
    RooflineConstitutionEffect → RooflineConstitutionState
  | .enterZeroDeficitRegime =>
      { s with
          memDeficit := 0,
          activeAuthorities := 0,
          fragmentedSliceHandles := 0,
          cpuLayerSyncs := 0 }
  | .enterMemoryDeficitSingleAuth =>
      { s with
          memDeficit := 1,
          activeAuthorities := 1 }
  | .executeTileSaturatedPrefill =>
      { s with
          tileOccupancyPct := 100,
          cpuLayerSyncs := 0 }
  | .updateDynamicBudgetAndVerify md mk ma od ok oa =>
      { s with
          maxDraftPct := md,
          maxKvPct := mk,
          minAccPct := ma,
          draftOverheadPct := od,
          kvOverheadPct := ok,
          acceptedGainPct := oa }
  | .verifyCausalDependencyClosure =>
      { s with uncoveredDeps := 0 }
  | .enforceStrictFastPathContract =>
      { s with silentFallbackErr := 0, strictContractBypassErr := 0 }

@[instance_reducible]
def rcProtocol : Protocol RooflineConstitutionState RooflineConstitutionEffect where
  inv := rcInv
  authorized := rcAuth
  transition := fun s e s' => s' = rcTransition s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    unfold rcInv at hInv ⊢
    rcases hInv with
      ⟨hBud, hDr, hKv, hAcc, hGain, hAuthCnt, hZeroDef, hSync, hTile, hDeps, hFfi,
       hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
    cases e with
    | enterZeroDeficitRegime =>
        simp only [rcTransition]
        exact ⟨hBud, hDr, hKv, hAcc, hGain, by omega, fun _ => ⟨trivial, trivial⟩, trivial,
               hTile, hDeps, hFfi, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
    | enterMemoryDeficitSingleAuth =>
        simp only [rcTransition]
        refine ⟨hBud, hDr, hKv, hAcc, hGain, by omega, ?_, hSync, hTile, hDeps, hFfi,
                hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
        intro hContra
        omega
    | executeTileSaturatedPrefill =>
        simp only [rcTransition]
        exact ⟨hBud, hDr, hKv, hAcc, hGain, hAuthCnt, hZeroDef, trivial, by omega, hDeps, hFfi,
               hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
    | updateDynamicBudgetAndVerify md mk ma od ok oa =>
        simp only [rcTransition]
        unfold rcAuth at hAuth
        rcases hAuth with ⟨hB, hD, hK, hA⟩
        exact ⟨hB, hD, hK, hA, by omega, hAuthCnt, hZeroDef, hSync, hTile, hDeps, hFfi,
               hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
    | verifyCausalDependencyClosure =>
        simp only [rcTransition]
        exact ⟨hBud, hDr, hKv, hAcc, hGain, hAuthCnt, hZeroDef, hSync, hTile, trivial, hFfi,
               hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10⟩
    | enforceStrictFastPathContract =>
        simp only [rcTransition]
        exact ⟨hBud, hDr, hKv, hAcc, hGain, hAuthCnt, hZeroDef, hSync, hTile, hDeps, hFfi,
               trivial, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, trivial⟩

theorem rc_trace_soundness
    {s0 s1 : RooflineConstitutionState} {tr : List RooflineConstitutionEffect}
    (hinit : rcInv s0)
    (htr : AuthorizedTrace rcProtocol.toEffectSystem s0 tr s1) :
    rcInv s1 :=
  rcProtocol.trace_sound hinit htr

/-! ## 2. Positive `QntSpec` (Layer-2 Executable Specification — Dynamic-Budget Parameterized) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "rooflineAndEngineeringConstitutionRun",
            steps :=
              [ .call "enterZeroDeficitRegime" [],
                .call "executeTileSaturatedPrefill" [],
                .call "retuneDynamicBudgetConservative" [],
                .call "retuneDynamicBudgetAggressive" [],
                .call "verifyCausalDependencyClosure" [],
                .call "enforceStrictFastPathContract" [],
                .call "enterMemoryDeficitSingleAuth" [],
                .call "enterZeroDeficitRegime" [],
                .expect (.conj
                  [ (((QntExpr.int 100).add (v "maxDraftPct")).add (v "maxKvPct")).lt
                      (v "minAccPct"),
                    (v "draftOverheadPct").le (v "maxDraftPct"),
                    (v "kvOverheadPct").le (v "maxKvPct"),
                    (v "minAccPct").le (v "acceptedGainPct"),
                    (((QntExpr.int 100).add (v "draftOverheadPct")).add (v "kvOverheadPct")).lt
                      (v "acceptedGainPct"),
                    (v "activeAuthorities").le (.int 1),
                    ((v "memDeficit").eq (.int 1)).or
                      (((v "activeAuthorities").eq (.int 0)).and
                       ((v "fragmentedSliceHandles").eq (.int 0))),
                    (v "cpuLayerSyncs").eq (.int 0),
                    (QntExpr.int 100).le (v "tileOccupancyPct"),
                    (v "uncoveredDeps").eq (.int 0),
                    (v "ffiAdditions").eq (.int 0),
                    (v "silentFallbackErr").eq (.int 0),
                    (v "draftInversionErr").eq (.int 0),
                    (v "kvDominanceErr").eq (.int 0),
                    (v "multiAuthorityStackErr").eq (.int 0),
                    (v "zeroDeficitControlTaxErr").eq (.int 0),
                    (v "tileStarvationErr").eq (.int 0),
                    (v "partialDepClosureErr").eq (.int 0),
                    (v "verifyRollbackErr").eq (.int 0),
                    (v "heavyFfiCreepErr").eq (.int 0),
                    (v "strictContractBypassErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "invAr7DynamicBudgetConservation",
            expr := (((QntExpr.int 100).add (v "maxDraftPct")).add (v "maxKvPct")).lt
              (v "minAccPct") },
          { name := "invAr7aDraftWithinDynamicBudget",
            expr := (v "draftOverheadPct").le (v "maxDraftPct") },
          { name := "invAr7bKvWithinDynamicBudget",
            expr := (v "kvOverheadPct").le (v "maxKvPct") },
          { name := "invAr7cNetBandwidthAmplification",
            expr := (((QntExpr.int 100).add (v "draftOverheadPct")).add (v "kvOverheadPct")).lt
              (v "acceptedGainPct") },
          { name := "invAr8SingleAuthorityBound",
            expr := (v "activeAuthorities").le (.int 1) },
          { name := "invAr2Ar8ZeroDeficitZeroTax",
            expr := ((v "memDeficit").eq (.int 1)).or
              (((v "activeAuthorities").eq (.int 0)).and
               ((v "fragmentedSliceHandles").eq (.int 0))) },
          { name := "invAr3ZeroCpuLayerSyncs",
            expr := (v "cpuLayerSyncs").eq (.int 0) },
          { name := "invAr9MatrixTileSaturation",
            expr := (QntExpr.int 100).le (v "tileOccupancyPct") },
          { name := "invAr10CausalDependencyClosure",
            expr := (v "uncoveredDeps").eq (.int 0) },
          { name := "invAr6ZeroFfiAdditions",
            expr := (v "ffiAdditions").eq (.int 0) },
          { name := "invAr5ZeroSilentFallback",
            expr := (v "silentFallbackErr").eq (.int 0) },
          { name := "invZeroDraftInversion",
            expr := (v "draftInversionErr").eq (.int 0) },
          { name := "invZeroKvDominance",
            expr := (v "kvDominanceErr").eq (.int 0) },
          { name := "invZeroMultiAuthorityStack",
            expr := (v "multiAuthorityStackErr").eq (.int 0) },
          { name := "invZeroDeficitControlTax",
            expr := (v "zeroDeficitControlTaxErr").eq (.int 0) },
          { name := "invZeroTileStarvation",
            expr := (v "tileStarvationErr").eq (.int 0) },
          { name := "invZeroPartialDepClosure",
            expr := (v "partialDepClosureErr").eq (.int 0) },
          { name := "invZeroVerifyRollback",
            expr := (v "verifyRollbackErr").eq (.int 0) },
          { name := "invZeroHeavyFfiCreep",
            expr := (v "heavyFfiCreepErr").eq (.int 0) },
          { name := "invZeroStrictContractBypass",
            expr := (v "strictContractBypassErr").eq (.int 0) } ],
      QntSpec.addActions
        [ { name := "enterZeroDeficitRegime",
            guards := [],
            updates :=
              [ ("memDeficit", .int 0),
                ("activeAuthorities", .int 0),
                ("fragmentedSliceHandles", .int 0),
                ("cpuLayerSyncs", .int 0) ] },
          { name := "enterMemoryDeficitSingleAuth",
            guards := [],
            updates :=
              [ ("memDeficit", .int 1),
                ("activeAuthorities", .int 1) ] },
          { name := "executeTileSaturatedPrefill",
            guards := [],
            updates :=
              [ ("tileOccupancyPct", .int 100),
                ("cpuLayerSyncs", .int 0) ] },
          { name := "retuneDynamicBudgetConservative",
            guards := [],
            updates :=
              [ ("maxDraftPct", .int 10),
                ("maxKvPct", .int 15),
                ("minAccPct", .int 150),
                ("draftOverheadPct", .int 8),
                ("kvOverheadPct", .int 10),
                ("acceptedGainPct", .int 160) ] },
          { name := "retuneDynamicBudgetAggressive",
            guards := [],
            updates :=
              [ ("maxDraftPct", .int 40),
                ("maxKvPct", .int 30),
                ("minAccPct", .int 220),
                ("draftOverheadPct", .int 35),
                ("kvOverheadPct", .int 25),
                ("acceptedGainPct", .int 240) ] },
          { name := "verifyCausalDependencyClosure",
            guards := [],
            updates :=
              [ ("uncoveredDeps", .int 0) ] },
          { name := "enforceStrictFastPathContract",
            guards := [],
            updates :=
              [ ("silentFallbackErr", .int 0),
                ("strictContractBypassErr", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "memDeficit",               ty := .int, init := .int 0 },
          { name := "maxDraftPct",              ty := .int, init := .int 25 },
          { name := "maxKvPct",                 ty := .int, init := .int 25 },
          { name := "minAccPct",                ty := .int, init := .int 180 },
          { name := "draftOverheadPct",         ty := .int, init := .int 0 },
          { name := "kvOverheadPct",            ty := .int, init := .int 10 },
          { name := "acceptedGainPct",          ty := .int, init := .int 200 },
          { name := "activeAuthorities",        ty := .int, init := .int 0 },
          { name := "fragmentedSliceHandles",   ty := .int, init := .int 0 },
          { name := "cpuLayerSyncs",            ty := .int, init := .int 0 },
          { name := "tileOccupancyPct",         ty := .int, init := .int 100 },
          { name := "uncoveredDeps",            ty := .int, init := .int 0 },
          { name := "ffiAdditions",             ty := .int, init := .int 0 },
          { name := "silentFallbackErr",        ty := .int, init := .int 0 },
          { name := "draftInversionErr",        ty := .int, init := .int 0 },
          { name := "kvDominanceErr",           ty := .int, init := .int 0 },
          { name := "multiAuthorityStackErr",   ty := .int, init := .int 0 },
          { name := "zeroDeficitControlTaxErr", ty := .int, init := .int 0 },
          { name := "tileStarvationErr",        ty := .int, init := .int 0 },
          { name := "partialDepClosureErr",     ty := .int, init := .int 0 },
          { name := "verifyRollbackErr",        ty := .int, init := .int 0 },
          { name := "heavyFfiCreepErr",         ty := .int, init := .int 0 },
          { name := "strictContractBypassErr",  ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_roofline_and_engineering_constitution_spec")

/-! ## 3. 10 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-AR-1..16`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

theorem mkMutant_preserves_oracle (m a e : String) (xs : List (String × QntExpr)) :
    (mkMutant m a e xs).vars = positiveSpec.vars ∧
    (mkMutant m a e xs).invariants = positiveSpec.invariants := ⟨rfl, rfl⟩

def neg1DraftBandwidthInversion : QntSpec :=
  mkMutant "neg1_draft_bandwidth_inversion" "attackExcessiveDraftRatio" "draftInversionErr"
    [ ("draftOverheadPct", .int 150) ]

def neg2KvBandwidthDominance : QntSpec :=
  mkMutant "neg2_kv_bandwidth_dominance" "attackUnboundedKvDominance" "kvDominanceErr"
    [ ("kvOverheadPct", .int 120) ]

def neg3MultiAuthorityStacking : QntSpec :=
  mkMutant "neg3_multi_authority_stacking" "attackStackMultipleAuthorities" "multiAuthorityStackErr"
    [ ("memDeficit", .int 1), ("activeAuthorities", .int 2) ]

def neg4ZeroDeficitControlTax : QntSpec :=
  mkMutant "neg4_zero_deficit_control_tax" "attackFragmentedControlOnZeroDeficit" "zeroDeficitControlTaxErr"
    [ ("memDeficit", .int 0), ("activeAuthorities", .int 1), ("fragmentedSliceHandles", .int 1) ]

def neg5MatrixTileStarvation : QntSpec :=
  mkMutant "neg5_matrix_tile_starvation" "attackUnderfilledMatrixTilePrefill" "tileStarvationErr"
    [ ("tileOccupancyPct", .int 25), ("cpuLayerSyncs", .int 1) ]

def neg6PartialDependencyClosure : QntSpec :=
  mkMutant "neg6_partial_dependency_closure" "attackUncoveredCacheDependency" "partialDepClosureErr"
    [ ("uncoveredDeps", .int 1) ]

def neg7SilentSlowFallback : QntSpec :=
  mkMutant "neg7_silent_slow_fallback" "attackSilentFastPathDegradation" "silentFallbackErr"
    [ ("cpuLayerSyncs", .int 1) ]

def neg8MultiTokenVerifyRollback : QntSpec :=
  mkMutant "neg8_multi_token_verify_rollback" "attackVerifyRollback" "verifyRollbackErr" []

def neg9HeavyFfiActuatorCreep : QntSpec :=
  mkMutant "neg9_heavy_ffi_actuator_creep" "attackHeavyFfiExpansion" "heavyFfiCreepErr"
    [ ("ffiAdditions", .int 1) ]

def neg10StrictContractBypass : QntSpec :=
  mkMutant "neg10_strict_contract_bypass" "attackSkipFailClosedContractGate" "strictContractBypassErr" []

theorem neg1_preserves_oracle :
    neg1DraftBandwidthInversion.vars = positiveSpec.vars ∧
    neg1DraftBandwidthInversion.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2KvBandwidthDominance.vars = positiveSpec.vars ∧
    neg2KvBandwidthDominance.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3MultiAuthorityStacking.vars = positiveSpec.vars ∧
    neg3MultiAuthorityStacking.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4ZeroDeficitControlTax.vars = positiveSpec.vars ∧
    neg4ZeroDeficitControlTax.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5MatrixTileStarvation.vars = positiveSpec.vars ∧
    neg5MatrixTileStarvation.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6PartialDependencyClosure.vars = positiveSpec.vars ∧
    neg6PartialDependencyClosure.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7SilentSlowFallback.vars = positiveSpec.vars ∧
    neg7SilentSlowFallback.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8MultiTokenVerifyRollback.vars = positiveSpec.vars ∧
    neg8MultiTokenVerifyRollback.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg9_preserves_oracle :
    neg9HeavyFfiActuatorCreep.vars = positiveSpec.vars ∧
    neg9HeavyFfiActuatorCreep.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg10_preserves_oracle :
    neg10StrictContractBypass.vars = positiveSpec.vars ∧
    neg10StrictContractBypass.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_roofline_and_engineering_constitution_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsRooflineAndEngineeringConstitutionSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + 10 oracle-preserving delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1DraftBandwidthInversion,
      neg2KvBandwidthDominance,
      neg3MultiAuthorityStacking,
      neg4ZeroDeficitControlTax,
      neg5MatrixTileStarvation,
      neg6PartialDependencyClosure,
      neg7SilentSlowFallback,
      neg8MultiTokenVerifyRollback,
      neg9HeavyFfiActuatorCreep,
      neg10StrictContractBypass ]
  deltaBase := some "ics_roofline_and_engineering_constitution_base"

end Kontinuum.QuintProjection.IcsRooflineAndEngineeringConstitution
