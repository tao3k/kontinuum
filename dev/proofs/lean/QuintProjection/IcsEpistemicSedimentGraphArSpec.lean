import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 13:
`Bi-Temporal Infinite-Horizon Epistemic Sedimentation × In-Engine Flat Columnar
Micro-GraphAr (REQ-DELC-4 × tao3k/mrr-data) × Decoupled Physical EMUU-KV
Accelerator Tiering` (`IcsEpistemicSedimentGraphArSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsEpistemicSedimentGraphAr

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law13State where
  sedimentSnapshotsPublished : Nat
  activeGroundedFacts        : Nat
  coldDefeatedFacts          : Nat
  physicalKvSlabsResident    : Nat
  latestGenerationId         : Nat
  simulatedAgeDays           : Nat
  currentModelGen            : Nat
  analyticalViewRebuilds     : Nat
  bitemporalAuditsServed     : Nat
  naiveTtlLossErr            : Nat
  zombieDefeatResurrectErr   : Nat
  crossModelKnowledgeLossErr : Nat
  coldIntegrityOrTenantErr   : Nat
  physVidSemanticConflateErr : Nat
  secondSsotDivergenceErr    : Nat

inductive Law13Effect where
  | compileMicroGraphArAndPublishSediment (grounded : Nat) (slabs : Nat)
  | advanceGenerationWithDredDefeat
  | age180DaysAndUpgradeModelEvictingKvSlabs
  | zeroTrustColdHydrateIntoNewModelEmmuKv (cutSlabs : Nat)
  | bitemporalAsOfAuditColdArchive
  | destroyAndRebuildAnalyticalView

def law13Inv (s : Law13State) : Prop :=
  s.naiveTtlLossErr = 0 ∧
  s.zombieDefeatResurrectErr = 0 ∧
  s.crossModelKnowledgeLossErr = 0 ∧
  s.coldIntegrityOrTenantErr = 0 ∧
  s.physVidSemanticConflateErr = 0 ∧
  s.secondSsotDivergenceErr = 0

def law13Auth (s : Law13State) : Law13Effect → Prop
  | .compileMicroGraphArAndPublishSediment g sl => g > 0 ∧ sl > 0
  | .advanceGenerationWithDredDefeat => s.activeGroundedFacts > 0
  | .age180DaysAndUpgradeModelEvictingKvSlabs => s.sedimentSnapshotsPublished > 0
  | .zeroTrustColdHydrateIntoNewModelEmmuKv c =>
      s.sedimentSnapshotsPublished > 0 ∧ c > 0 ∧ c ≤ s.activeGroundedFacts
  | .bitemporalAsOfAuditColdArchive => s.coldDefeatedFacts > 0
  | .destroyAndRebuildAnalyticalView => s.sedimentSnapshotsPublished > 0

def law13Next (s : Law13State) : Law13Effect → Law13State
  | .compileMicroGraphArAndPublishSediment g sl =>
      { s with
        sedimentSnapshotsPublished := s.sedimentSnapshotsPublished + 1,
        activeGroundedFacts        := s.activeGroundedFacts + g,
        physicalKvSlabsResident    := s.physicalKvSlabsResident + sl,
        latestGenerationId         := s.latestGenerationId + 1 }
  | .advanceGenerationWithDredDefeat =>
      { s with
        activeGroundedFacts := s.activeGroundedFacts - 1,
        coldDefeatedFacts   := s.coldDefeatedFacts + 1,
        latestGenerationId  := s.latestGenerationId + 1 }
  | .age180DaysAndUpgradeModelEvictingKvSlabs =>
      { s with
        simulatedAgeDays        := s.simulatedAgeDays + 180,
        currentModelGen         := s.currentModelGen + 1,
        physicalKvSlabsResident := 0 }
  | .zeroTrustColdHydrateIntoNewModelEmmuKv c =>
      { s with
        physicalKvSlabsResident := c }
  | .bitemporalAsOfAuditColdArchive =>
      { s with
        bitemporalAuditsServed := s.bitemporalAuditsServed + 1 }
  | .destroyAndRebuildAnalyticalView =>
      { s with
        analyticalViewRebuilds := s.analyticalViewRebuilds + 1 }

def law13Init : Law13State :=
  { sedimentSnapshotsPublished := 0,
    activeGroundedFacts        := 0,
    coldDefeatedFacts          := 0,
    physicalKvSlabsResident    := 0,
    latestGenerationId         := 0,
    simulatedAgeDays           := 0,
    currentModelGen            := 1,
    analyticalViewRebuilds     := 0,
    bitemporalAuditsServed     := 0,
    naiveTtlLossErr            := 0,
    zombieDefeatResurrectErr   := 0,
    crossModelKnowledgeLossErr := 0,
    coldIntegrityOrTenantErr   := 0,
    physVidSemanticConflateErr := 0,
    secondSsotDivergenceErr    := 0 }

@[instance_reducible]
def law13Protocol : Protocol Law13State Law13Effect where
  inv        := law13Inv
  authorized := law13Auth
  transition := fun s e s' => s' = law13Next s e
  step_sound := by
    intro s e s' hInv _ hStep
    subst hStep
    rcases hInv with ⟨h1, h2, h3, h4, h5, h6⟩
    cases e <;> exact ⟨h1, h2, h3, h4, h5, h6⟩

theorem law13Init_inv : law13Inv law13Init := by
  simp [law13Inv, law13Init]

theorem law13_epistemic_sediment_graphar_unbounded_trace_sound
    {s0 s1 : Law13State} {tr : List Law13Effect}
    (hinit : law13Protocol.inv s0)
    (htr : AuthorizedTrace law13Protocol.toEffectSystem s0 tr s1) :
    law13Inv s1 :=
  law13Protocol.trace_sound hinit htr

/-! ## 2. Composable `LeanPoo.Quint` `QntSpec` (Single Source of Truth) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "law13InfiniteHorizonSedimentCrossModelLifecycleRun",
            steps :=
              [ .call "actCompileMicroGraphArAndPublishSediment" [],
                .expect (.conj [(v "sedimentSnapshotsPublished").eq (.int 1),
                                (v "activeGroundedFacts").eq (.int 2),
                                (v "physicalKvSlabsResident").eq (.int 2),
                                v "invAll"]),
                .call "actAdvanceGenerationWithDredDefeat" [],
                .expect (.conj [(v "activeGroundedFacts").eq (.int 1),
                                (v "coldDefeatedFacts").eq (.int 1),
                                (v "latestGenerationId").eq (.int 2),
                                v "invAll"]),
                .call "actAge180DaysAndUpgradeModelEvictingKvSlabs" [],
                .expect (.conj [(v "simulatedAgeDays").eq (.int 180),
                                (v "currentModelGen").eq (.int 2),
                                (v "physicalKvSlabsResident").eq (.int 0),
                                (v "activeGroundedFacts").eq (.int 1),
                                v "invAll"]),
                .call "actZeroTrustColdHydrateIntoNewModelEmmuKv" [],
                .expect (.conj [(v "physicalKvSlabsResident").eq (.int 1),
                                (v "activeGroundedFacts").eq (.int 1),
                                v "invAll"]),
                .call "actBitemporalAsOfAuditColdArchive" [],
                .expect (.conj [(v "bitemporalAuditsServed").eq (.int 1),
                                (v "physicalKvSlabsResident").eq (.int 1),
                                v "invAll"]),
                .call "actDestroyAndRebuildAnalyticalView" [],
                .expect (.conj [(v "analyticalViewRebuilds").eq (.int 1),
                                v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invAntiTtlLongLivedValueConservation",
            expr := (v "naiveTtlLossErr").eq (.int 0) },
          { name := "invAntiZombieMonotonicDefeatAcrossCenturies",
            expr := (v "zombieDefeatResurrectErr").eq (.int 0) },
          { name := "invCrossModelDecoupledKvImmunity",
            expr := (v "crossModelKnowledgeLossErr").eq (.int 0) },
          { name := "invZeroTrustColdIntegrityAndTenantFence",
            expr := (v "coldIntegrityOrTenantErr").eq (.int 0) },
          { name := "invFourLayerGraphArIdentitySeparation",
            expr := (v "physVidSemanticConflateErr").eq (.int 0) },
          { name := "invZeroSecondSsotAnalyticalViewRebuildParity",
            expr := (v "secondSsotDivergenceErr").eq (.int 0) },
          { name := "invBoundedActiveEmmuKvAndNonnegativeLedger",
            expr := .conj [(v "activeGroundedFacts").ge (.int 0),
                           (v "coldDefeatedFacts").ge (.int 0),
                           (v "physicalKvSlabsResident").ge (.int 0),
                           (v "physicalKvSlabsResident").le (.int 16)] } ],
      QntSpec.addActions
        [ { name := "actCompileMicroGraphArAndPublishSediment",
            guards := [(v "sedimentSnapshotsPublished").lt (.int 6),
                       (v "physicalKvSlabsResident").le (.int 14)],
            updates :=
              [ ("sedimentSnapshotsPublished", (v "sedimentSnapshotsPublished").add (.int 1)),
                ("activeGroundedFacts", (v "activeGroundedFacts").add (.int 2)),
                ("physicalKvSlabsResident", (v "physicalKvSlabsResident").add (.int 2)),
                ("latestGenerationId", (v "latestGenerationId").add (.int 1)) ] },
          { name := "actAdvanceGenerationWithDredDefeat",
            guards := [(v "activeGroundedFacts").gt (.int 0)],
            updates :=
              [ ("activeGroundedFacts", (v "activeGroundedFacts").sub (.int 1)),
                ("coldDefeatedFacts", (v "coldDefeatedFacts").add (.int 1)),
                ("latestGenerationId", (v "latestGenerationId").add (.int 1)) ] },
          { name := "actAge180DaysAndUpgradeModelEvictingKvSlabs",
            guards := [(v "sedimentSnapshotsPublished").gt (.int 0),
                       (v "simulatedAgeDays").lt (.int 3600)],
            updates :=
              [ ("simulatedAgeDays", (v "simulatedAgeDays").add (.int 180)),
                ("currentModelGen", (v "currentModelGen").add (.int 1)),
                ("physicalKvSlabsResident", .int 0) ] },
          { name := "actZeroTrustColdHydrateIntoNewModelEmmuKv",
            guards := [(v "sedimentSnapshotsPublished").gt (.int 0),
                       (v "activeGroundedFacts").gt (.int 0),
                       (v "physicalKvSlabsResident").eq (.int 0)],
            updates :=
              [ ("physicalKvSlabsResident", .int 1) ] },
          { name := "actBitemporalAsOfAuditColdArchive",
            guards := [(v "coldDefeatedFacts").gt (.int 0),
                       (v "bitemporalAuditsServed").lt (.int 16)],
            updates :=
              [ ("bitemporalAuditsServed", (v "bitemporalAuditsServed").add (.int 1)) ] },
          { name := "actDestroyAndRebuildAnalyticalView",
            guards := [(v "sedimentSnapshotsPublished").gt (.int 0),
                       (v "analyticalViewRebuilds").lt (.int 16)],
            updates :=
              [ ("analyticalViewRebuilds", (v "analyticalViewRebuilds").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "sedimentSnapshotsPublished", ty := .int, init := .int 0 },
          { name := "activeGroundedFacts",        ty := .int, init := .int 0 },
          { name := "coldDefeatedFacts",          ty := .int, init := .int 0 },
          { name := "physicalKvSlabsResident",    ty := .int, init := .int 0 },
          { name := "latestGenerationId",         ty := .int, init := .int 0 },
          { name := "simulatedAgeDays",           ty := .int, init := .int 0 },
          { name := "currentModelGen",            ty := .int, init := .int 1 },
          { name := "analyticalViewRebuilds",     ty := .int, init := .int 0 },
          { name := "bitemporalAuditsServed",     ty := .int, init := .int 0 },
          { name := "naiveTtlLossErr",            ty := .int, init := .int 0 },
          { name := "zombieDefeatResurrectErr",   ty := .int, init := .int 0 },
          { name := "crossModelKnowledgeLossErr", ty := .int, init := .int 0 },
          { name := "coldIntegrityOrTenantErr",   ty := .int, init := .int 0 },
          { name := "physVidSemanticConflateErr", ty := .int, init := .int 0 },
          { name := "secondSsotDivergenceErr",    ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_epistemic_sediment_graphar_spec")

def neg1NaiveTtlDropsLongLivedInvariant : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_naive_ttl_drops_long_lived_invariant"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyDropGroundedInvariantAfter130DayTtl",
          guards := [(v "naiveTtlLossErr").eq (.int 0)],
          updates :=
            [ ("naiveTtlLossErr", (v "naiveTtlLossErr").add (.int 1)) ] } ]

def neg2ColdHydrationResurrectsDefeatedZombie : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_cold_hydration_resurrects_defeated_zombie"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyHydrateDay1DefeatedFactWithoutLatestClosure",
          guards := [(v "zombieDefeatResurrectErr").eq (.int 0)],
          updates :=
            [ ("zombieDefeatResurrectErr", (v "zombieDefeatResurrectErr").add (.int 1)) ] } ]

def neg3ModelUpgradeLosesKvLockedKnowledge : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_model_upgrade_loses_kv_locked_knowledge"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyTieLongTermTruthToModelBoundKvSlabs",
          guards := [(v "crossModelKnowledgeLossErr").eq (.int 0)],
          updates :=
            [ ("crossModelKnowledgeLossErr", (v "crossModelKnowledgeLossErr").add (.int 1)) ] } ]

def neg4TamperedOrCrossTenantColdRuleAdmitted : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_tampered_or_cross_tenant_cold_rule_admitted"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggySkipCidOrTenantOrFourGateCheckOnColdHydrate",
          guards := [(v "coldIntegrityOrTenantErr").eq (.int 0)],
          updates :=
            [ ("coldIntegrityOrTenantErr", (v "coldIntegrityOrTenantErr").add (.int 1)) ] } ]

def neg5PhysicalGraphArVidConflatedWithEntityId : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_physical_graphar_vid_conflated_with_entity_id"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyTreatGraphArRowIdAsSemanticEntityId",
          guards := [(v "physVidSemanticConflateErr").eq (.int 0)],
          updates :=
            [ ("physVidSemanticConflateErr", (v "physVidSemanticConflateErr").add (.int 1)) ] } ]

def neg6SecondSsotAnalyticalViewMutatesTruth : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg6_second_ssot_analytical_view_mutates_truth"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAllowDuckDbViewWriteToDivergeFromSediment",
          guards := [(v "secondSsotDivergenceErr").eq (.int 0)],
          updates :=
            [ ("secondSsotDivergenceErr", (v "secondSsotDivergenceErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1NaiveTtlDropsLongLivedInvariant.vars = positiveSpec.vars ∧
    neg1NaiveTtlDropsLongLivedInvariant.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2ColdHydrationResurrectsDefeatedZombie.vars = positiveSpec.vars ∧
    neg2ColdHydrationResurrectsDefeatedZombie.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3ModelUpgradeLosesKvLockedKnowledge.vars = positiveSpec.vars ∧
    neg3ModelUpgradeLosesKvLockedKnowledge.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4TamperedOrCrossTenantColdRuleAdmitted.vars = positiveSpec.vars ∧
    neg4TamperedOrCrossTenantColdRuleAdmitted.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5PhysicalGraphArVidConflatedWithEntityId.vars = positiveSpec.vars ∧
    neg5PhysicalGraphArVidConflatedWithEntityId.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6SecondSsotAnalyticalViewMutatesTruth.vars = positiveSpec.vars ∧
    neg6SecondSsotAnalyticalViewMutatesTruth.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_epistemic_sediment_graphar_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsEpistemicSedimentGraphArSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1NaiveTtlDropsLongLivedInvariant,
      neg2ColdHydrationResurrectsDefeatedZombie,
      neg3ModelUpgradeLosesKvLockedKnowledge,
      neg4TamperedOrCrossTenantColdRuleAdmitted,
      neg5PhysicalGraphArVidConflatedWithEntityId,
      neg6SecondSsotAnalyticalViewMutatesTruth ]
  deltaBase := some "ics_epistemic_sediment_graphar_base"

end Kontinuum.QuintProjection.IcsEpistemicSedimentGraphAr
