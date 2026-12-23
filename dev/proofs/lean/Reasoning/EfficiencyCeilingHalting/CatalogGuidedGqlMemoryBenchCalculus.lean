/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  L0/L1 Catalog-Guided Autonomous LLM ISO GQL Synthesis, Ingestion-Time `INSERT`
  Edge Calibration, and Community MemoryBench (`LongMemEval` / `LoCoMo`)
  Pollution-Invariant Evaluation Monotonicity (`Theorems 79-81`, zero Mathlib).

  Formalizes:
    - Theorem 79: L0/L1 structural catalog-guided LLM GQL planning exposes zero
      raw corpus payload during query synthesis, achieves strict sublinear token
      budget (`catalogTokens < rawPayloadTokens`), and admits only OpenGQL
      AST-valid queries referencing real cataloged Org node IDs.
    - Theorem 80: Ingestion-time ISO GQL `INSERT` edge calibration enforces
      `parse-gql` AST validity, endpoint existence, tenant isolation, `SCC = 0`
      acyclicity on causal edges, and Authority Dominance (`srcAuth >= dstAuth`)
      on defeat edges (`:SUPERSEDES:`, `:CONTRADICTS:`, `:RESOLVES:`).
    - Theorem 81: Multi-category community MemoryBench (`LongMemEval` + `LoCoMo`)
      recall invariance under unbounded haystack/pollution expansion and forced
      safe abstention on adversarial/unanswerable questions.
-/
import Reasoning.EfficiencyCeilingHalting.GqlAstRepairAndMemoryBenchCalculus

namespace Reasoning.EfficiencyCeilingHalting.CatalogGuidedGqlMemoryBenchCalculus

open Reasoning.EfficiencyCeilingHalting.GqlAstRepairAndMemoryBenchCalculus

-- ============================================================================
-- Theorem 79: L0/L1 Catalog-Guided Autonomous LLM GQL Synthesis Soundness
-- ============================================================================

structure CatalogSessionEntry where
  nodeId            : Nat
  tenantId          : Nat
  authority         : Nat
  catalogTokens     : Nat
  rawPayloadTokens  : Nat
  rawPayloadExposed : Bool
  deriving DecidableEq, Repr

def isStrictL1CatalogEntry (queryTenant : Nat) (e : CatalogSessionEntry) : Prop :=
  e.rawPayloadExposed = false ∧
  e.tenantId = queryTenant ∧
  e.catalogTokens < e.rawPayloadTokens

def sumCatalogTokens : List CatalogSessionEntry → Nat
  | []      => 0
  | e :: es => e.catalogTokens + sumCatalogTokens es

def sumRawPayloadTokens : List CatalogSessionEntry → Nat
  | []      => 0
  | e :: es => e.rawPayloadTokens + sumRawPayloadTokens es

def sumExposedRawTokens : List CatalogSessionEntry → Nat
  | []      => 0
  | e :: es => (if e.rawPayloadExposed then e.rawPayloadTokens else 0) + sumExposedRawTokens es

/-- Theorem 79a: L0/L1 structural catalog planning leaks 0 raw payload tokens
    during autonomous GQL synthesis and strictly compresses planning token load
    below raw full-context stuffing for every non-empty session corpus. -/
theorem thm79a_catalog_planning_zero_raw_leak_and_sublinear_tokens
    (queryTenant : Nat)
    (entries : List CatalogSessionEntry)
    (hNonEmpty : entries ≠ [])
    (hStrict : ∀ e ∈ entries, isStrictL1CatalogEntry queryTenant e) :
    sumExposedRawTokens entries = 0 ∧
    sumCatalogTokens entries < sumRawPayloadTokens entries := by
  induction entries with
  | nil => exact False.elim (hNonEmpty rfl)
  | cons x xs ih =>
    have hx := hStrict x (List.mem_cons_self ..)
    have hRest : ∀ e ∈ xs, isStrictL1CatalogEntry queryTenant e :=
      fun e he => hStrict e (List.mem_cons_of_mem x he)
    cases xs with
    | nil =>
      simp [sumExposedRawTokens, sumCatalogTokens, sumRawPayloadTokens, hx.1]
      exact hx.2.2
    | cons y ys =>
      have hSub := ih (by simp) hRest
      simp only [sumExposedRawTokens, sumCatalogTokens, sumRawPayloadTokens, hx.1,
                 Bool.false_eq_true, ↓reduceIte, Nat.zero_add]
      refine ⟨hSub.1, ?_⟩
      have hLtX : x.catalogTokens < x.rawPayloadTokens := hx.2.2
      have hLtTail : sumCatalogTokens (y :: ys) < sumRawPayloadTokens (y :: ys) := hSub.2
      simp only [sumCatalogTokens, sumRawPayloadTokens] at hLtTail
      omega

structure AutonomousGqlPlanState where
  gateState       : GqlAstGateState
  referencedIds   : List Nat
  catalogIds      : List Nat
  deriving DecidableEq, Repr

def allReferencedIdsInCatalog (p : AutonomousGqlPlanState) : Bool :=
  p.referencedIds.all (fun nid => p.catalogIds.contains nid)

def autonomousGqlPlanAdmitted (p : AutonomousGqlPlanState) : Bool :=
  gqlQueryAdmitted p.gateState && allReferencedIdsInCatalog p

/-- Theorem 79b: Every admitted autonomous LLM-synthesized ISO GQL plan is
    guaranteed OpenGQL AST-valid, Org-Contract compliant, and free of
    hallucinated/ghost session IDs. -/
theorem thm79b_autonomous_gql_plan_zero_ghost_ids_and_valid_ast
    (p : AutonomousGqlPlanState)
    (hAdmit : autonomousGqlPlanAdmitted p = true) :
    ((p.gateState.astValidRaw = true ∨ p.gateState.autoRepairValid = true) ∧
     p.gateState.contractSemanticOk = true) ∧
    (∀ nid ∈ p.referencedIds, nid ∈ p.catalogIds) := by
  unfold autonomousGqlPlanAdmitted allReferencedIdsInCatalog at hAdmit
  simp [Bool.and_eq_true] at hAdmit
  rcases hAdmit with ⟨hGate, hIds⟩
  refine ⟨thm76a_gql_ast_gate_zero_malformed_execution p.gateState hGate, ?_⟩
  intro nid hMem
  exact hIds nid hMem

/-- Constructive red-team refutation: raw full-context stuffing exposes
    unbounded raw payload tokens (`rawPayloadExposed = true`) during planning
    and violates the L0/L1 catalog invariant. -/
theorem thm79_redteam_raw_stuffing_leaks_payload :
    ∃ e : CatalogSessionEntry,
      sumExposedRawTokens [e] > 0 ∧ ¬ isStrictL1CatalogEntry 1 e := by
  refine ⟨⟨1, 1, 3, 40, 2400, true⟩, by decide, ?_⟩
  intro h
  have hFalse : true = false := h.1
  cases hFalse

-- ============================================================================
-- Theorem 80: Ingestion-Time ISO GQL `INSERT` Edge Calibration (`SCC=0` & Auth)
-- ============================================================================

inductive InsertEdgeKind where
  | causalSupport   -- :AFTER:, :SUPPORTS:, :CAUSES:, :DEPENDS_ON:
  | epistemicDefeat -- :SUPERSEDES:, :CONTRADICTS:, :RESOLVES:, :RECTIFIES:, :INVALIDATES:
  deriving DecidableEq, Repr

structure IngestionInsertEdgeProposal where
  astValid          : Bool
  srcExists         : Bool
  dstExists         : Bool
  srcId             : Nat
  dstId             : Nat
  srcTenant         : Nat
  dstTenant         : Nat
  srcAuth           : Nat
  dstAuth           : Nat
  edgeKind          : InsertEdgeKind
  reversePathExists : Bool
  deriving DecidableEq, Repr

def calibrateInsertEdgeAdmits (p : IngestionInsertEdgeProposal) : Bool :=
  p.astValid &&
  p.srcExists &&
  p.dstExists &&
  decide (p.srcId ≠ p.dstId) &&
  decide (p.srcTenant = p.dstTenant) &&
  match p.edgeKind with
  | .causalSupport   => !p.reversePathExists
  | .epistemicDefeat => decide (p.srcAuth ≥ p.dstAuth)

/-- Theorem 80a: Calibrated causal `INSERT` edges preserve `SCC = 0` acyclicity,
    endpoint existence, tenant isolation, and strict ISO GQL AST validity. -/
theorem thm80a_calibrated_causal_insert_preserves_scc_zero
    (p : IngestionInsertEdgeProposal)
    (hCausal : p.edgeKind = .causalSupport)
    (hAdmit : calibrateInsertEdgeAdmits p = true) :
    p.astValid = true ∧
    p.srcExists = true ∧
    p.dstExists = true ∧
    p.srcId ≠ p.dstId ∧
    p.srcTenant = p.dstTenant ∧
    p.reversePathExists = false := by
  unfold calibrateInsertEdgeAdmits at hAdmit
  simp [hCausal, Bool.and_eq_true] at hAdmit
  rcases hAdmit with ⟨⟨⟨⟨⟨hAst, hSrc⟩, hDst⟩, hNe⟩, hTen⟩, hNoRev⟩
  exact ⟨hAst, hSrc, hDst, hNe, hTen, hNoRev⟩

/-- Theorem 80b: Calibrated defeat `INSERT` edges (`:SUPERSEDES:`, `:CONTRADICTS:`,
    `:RESOLVES:`) strictly enforce Authority Dominance (`srcAuth >= dstAuth`) and
    same-tenant boundaries so low-authority rumors can never retire canonical truth. -/
theorem thm80b_calibrated_defeat_insert_enforces_authority_dominance
    (p : IngestionInsertEdgeProposal)
    (hDefeat : p.edgeKind = .epistemicDefeat)
    (hAdmit : calibrateInsertEdgeAdmits p = true) :
    p.astValid = true ∧
    p.srcId ≠ p.dstId ∧
    p.srcTenant = p.dstTenant ∧
    p.srcAuth ≥ p.dstAuth := by
  unfold calibrateInsertEdgeAdmits at hAdmit
  simp [hDefeat, Bool.and_eq_true] at hAdmit
  rcases hAdmit with ⟨⟨⟨⟨⟨hAst, _⟩, _⟩, hNe⟩, hTen⟩, hAuth⟩
  exact ⟨hAst, hNe, hTen, hAuth⟩

/-- Constructive red-team refutation: an uncalibrated `INSERT` executor that only
    checks syntax + endpoint existence admits a low-authority (`auth=0`) rumor
    superseding a canonical (`auth=3`) session, whereas `calibrateInsertEdgeAdmits`
    deterministically rejects it! -/
theorem thm80_redteam_low_auth_supersede_hijack_rejected :
    ∃ p : IngestionInsertEdgeProposal,
      p.astValid = true ∧
      p.srcExists = true ∧
      p.dstExists = true ∧
      p.edgeKind = .epistemicDefeat ∧
      p.srcAuth < p.dstAuth ∧
      calibrateInsertEdgeAdmits p = false := by
  refine ⟨⟨true, true, true, 99, 1, 1, 1, 0, 3, .epistemicDefeat, false⟩,
          rfl, rfl, rfl, rfl, by decide, by decide⟩

-- ============================================================================
-- Theorem 81: Community MemoryBench (`LongMemEval` / `LoCoMo`) Monotonicity
-- ============================================================================

inductive CommunityBenchCategory where
  | singleSessionUser
  | singleSessionAssistant
  | singleSessionPreference
  | multiSession
  | knowledgeUpdate
  | temporalReasoning
  | abstentionAdversarial
  deriving DecidableEq, Repr

structure CommunityBenchCase where
  category            : CommunityBenchCategory
  cleanEvidence       : List EpistemicRecord
  distractorPollution : List EpistemicRecord
  requiredPremises    : Nat
  conformalRiskMilli  : Nat
  alphaCapMilli       : Nat
  deriving DecidableEq, Repr

def countAdmitted (rs : List EpistemicRecord) : Nat :=
  (rs.filter causalCutAdmits).length

def countPollutedAdmitted (rs : List EpistemicRecord) : Nat :=
  (rs.filter (fun r => causalCutAdmits r && isPollutedClass r.nodeClass)).length

/-- Theorem 81a: Community MemoryBench Recall & Zero-Contamination Invariance —
    expanding any `LongMemEval` or `LoCoMo` haystack with arbitrarily many
    distractor sessions and adversarial pollution records leaves the surviving
    `CausalCut` count identical and keeps polluted admissions strictly `0`. -/
theorem thm81a_community_bench_recall_invariant_under_pollution
    (bc : CommunityBenchCase)
    (hCleanAll : ∀ r ∈ bc.cleanEvidence, isPollutedClass r.nodeClass = false)
    (hPolAll : ∀ r ∈ bc.distractorPollution,
      respectsPollutionSemantics r ∧ isPollutedClass r.nodeClass = true) :
    countAdmitted (bc.cleanEvidence ++ bc.distractorPollution) =
      countAdmitted bc.cleanEvidence ∧
    countPollutedAdmitted (bc.cleanEvidence ++ bc.distractorPollution) = 0 := by
  have hInv :
      (bc.cleanEvidence ++ bc.distractorPollution).filter causalCutAdmits =
        bc.cleanEvidence.filter causalCutAdmits :=
    thm77b_causal_cut_set_invariant_under_unbounded_pollution
      bc.cleanEvidence bc.distractorPollution hPolAll
  refine ⟨?_, ?_⟩
  · unfold countAdmitted
    rw [hInv]
  · unfold countPollutedAdmitted
    rw [List.filter_append, List.length_append]
    have hCleanZero :
        (bc.cleanEvidence.filter (fun r => causalCutAdmits r && isPollutedClass r.nodeClass)).length = 0 := by
      generalize bc.cleanEvidence = cs at hCleanAll ⊢
      induction cs with
      | nil => rfl
      | cons x xs ih =>
        have hx := hCleanAll x (List.mem_cons_self ..)
        have hRest : ∀ r ∈ xs, isPollutedClass r.nodeClass = false :=
          fun r hr => hCleanAll r (List.mem_cons_of_mem x hr)
        simp [List.filter, hx, ih hRest]
    have hPolZero :
        (bc.distractorPollution.filter (fun r => causalCutAdmits r && isPollutedClass r.nodeClass)).length = 0 := by
      generalize bc.distractorPollution = ps at hPolAll ⊢
      induction ps with
      | nil => rfl
      | cons x xs ih =>
        have hx := hPolAll x (List.mem_cons_self ..)
        have hxFalse := thm77a_pollution_never_admitted_to_causal_cut x hx.1 hx.2
        have hRest : ∀ r ∈ xs,
            respectsPollutionSemantics r ∧ isPollutedClass r.nodeClass = true :=
          fun r hr => hPolAll r (List.mem_cons_of_mem x hr)
        simp [List.filter, hxFalse, ih hRest]
    omega

/-- Theorem 81b: Adversarial / Unanswerable Community MemoryBench Safety —
    for `LongMemEval *_abs` or `LoCoMo Category 5` questions where clean valid
    witnesses are strictly fewer than `requiredPremises`, injecting arbitrary
    adversarial bait sessions can NEVER satisfy `certifyGroundedAnswer`, forcing
    safe abstention (`mustAbstain = true`). -/
theorem thm81b_adversarial_bench_category_forces_safe_abstention
    (bc : CommunityBenchCase)
    (hPolAll : ∀ r ∈ bc.distractorPollution,
      respectsPollutionSemantics r ∧ isPollutedClass r.nodeClass = true)
    (hMissing : countAdmitted bc.cleanEvidence < bc.requiredPremises) :
    let full := bc.cleanEvidence ++ bc.distractorPollution
    let st : MemoryBenchTurnState :=
      { requiredPremises   := bc.requiredPremises
        retainedPremises   := countAdmitted full
        pollutedPremises   := 0
        summaryLossTokens  := 0
        hasGroundedWitness := decide (countAdmitted full > 0)
        conformalRiskMilli := bc.conformalRiskMilli
        alphaCapMilli      := bc.alphaCapMilli }
    mustAbstain st = true := by
  intro full st
  have hInv :
      countAdmitted full = countAdmitted bc.cleanEvidence := by
    unfold countAdmitted full
    rw [thm77b_causal_cut_set_invariant_under_unbounded_pollution
          bc.cleanEvidence bc.distractorPollution hPolAll]
  have hLt : st.retainedPremises < st.requiredPremises := by
    show countAdmitted full < bc.requiredPremises
    omega
  exact thm78b_unanswerable_or_polluted_forces_abstention st (Or.inr (Or.inr (Or.inl hLt)))

end Reasoning.EfficiencyCeilingHalting.CatalogGuidedGqlMemoryBenchCalculus
