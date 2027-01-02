/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Org-Elements AST S-Expression Factor Enrichment, Factor-Induced ISO GQL
  Information Chain Synthesis (`:SUPPORTS:` / `:SUPERSEDES:`), and Zero-Fold
  Hierarchical L0-Factor -> L1-Session GQL Drill-Down Calculus (Theorems 82-84).

  Pure zero-Mathlib Lean 4 Core/Std proof module (`-DwarningAsError=true`).
  Directly governs:
    - `runtime/inference-context/features/org-gql-context/org-elements-gql-factor-enricher.ss`
    - `dev/proofs/quint/org_elements_factor_enrichment_gql_chain_spec.qnt`
-/
import Reasoning.EfficiencyCeilingHalting.CatalogGuidedGqlMemoryBenchCalculus

namespace Reasoning.EfficiencyCeilingHalting

-- ============================================================================
-- 1. Org-Elements AST Nodes & Provenance-Bound Epistemic Factors (Theorem 82)
-- ============================================================================

structure OrgAstNode where
  nodeId      : Nat
  tenantId    : Nat
  authority   : Nat
  validFrom   : Nat
  committed   : Bool
  quarantined : Bool
  deriving DecidableEq, Repr

structure OrgEpistemicFactor where
  sourceNodeId : Nat
  entityId     : Nat
  facetId      : Nat
  valueDigest  : Nat
  validFrom    : Nat
  authority    : Nat
  tenantId     : Nat
  deriving DecidableEq, Repr

def orgAstNodeAuthorized (minAuth queryTenant : Nat) (n : OrgAstNode) : Bool :=
  n.committed && (!n.quarantined) && (n.tenantId == queryTenant) && (n.authority >= minAuth)

def factorProvenanceMatchesNode (n : OrgAstNode) (f : OrgEpistemicFactor) : Bool :=
  (f.sourceNodeId == n.nodeId) &&
  (f.tenantId == n.tenantId) &&
  (f.authority == n.authority) &&
  (f.validFrom == n.validFrom)

def admitOrgElementFactor (minAuth queryTenant : Nat) (nodes : List OrgAstNode)
    (f : OrgEpistemicFactor) : Bool :=
  nodes.any (fun n => orgAstNodeAuthorized minAuth queryTenant n && factorProvenanceMatchesNode n f)

/-- Theorem 82a (Org-Elements AST Factor Provenance & Tenant/Authority Isolation):
    Every factor admitted into the Org-Elements S-Expr factor index is strictly
    backed by an existing committed, non-quarantined, same-tenant, authorized
    Org-Elements AST node with exact provenance coordinates. -/
theorem thm82a_org_elements_factor_provenance_and_isolation
    (minAuth queryTenant : Nat) (nodes : List OrgAstNode) (f : OrgEpistemicFactor)
    (hAdmit : admitOrgElementFactor minAuth queryTenant nodes f = true) :
    ∃ n ∈ nodes,
      n.committed = true ∧
      n.quarantined = false ∧
      n.tenantId = queryTenant ∧
      n.authority ≥ minAuth ∧
      f.sourceNodeId = n.nodeId ∧
      f.tenantId = queryTenant ∧
      f.authority ≥ minAuth ∧
      f.validFrom = n.validFrom := by
  unfold admitOrgElementFactor at hAdmit
  rw [List.any_eq_true] at hAdmit
  rcases hAdmit with ⟨n, hMem, hAnd⟩
  simp only [orgAstNodeAuthorized, factorProvenanceMatchesNode, Bool.and_eq_true,
    Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at hAnd
  rcases hAnd with ⟨⟨⟨⟨hCom, hNotQ⟩, hTen⟩, hAuth⟩, ⟨⟨⟨hSrc, hFTen⟩, hFAuth⟩, hFVf⟩⟩
  refine ⟨n, hMem, hCom, hNotQ, hTen, hAuth, hSrc, ?_, ?_, hFVf⟩
  · omega
  · omega

/-- Structural factor S-Expr predicate `(and (authority>= minAuth) (prop "FACTOR_KEY" (e,k)))`
    and its isomorphic ISO GQL `WHERE` projection. -/
structure FactorQueryKey where
  entityId : Nat
  facetId  : Nat
  deriving DecidableEq, Repr

def sexprFactorMatches (minAuth queryTenant : Nat) (k : FactorQueryKey)
    (f : OrgEpistemicFactor) : Bool :=
  (f.tenantId == queryTenant) && (f.authority >= minAuth) &&
  (f.entityId == k.entityId) && (f.facetId == k.facetId)

def isoGqlFactorWhereMatches (minAuth queryTenant : Nat) (k : FactorQueryKey)
    (f : OrgEpistemicFactor) : Bool :=
  (f.entityId == k.entityId) && (f.facetId == k.facetId) &&
  (f.authority >= minAuth) && (f.tenantId == queryTenant)

/-- Theorem 82b (Lossless Org-Elements S-Expr <-> ISO GQL Factor Query Equivalence):
    Evaluating a typed factor predicate in Org-Elements S-Expr form is
    extensionally identical to evaluating its translated ISO GQL `WHERE` predicate. -/
theorem thm82b_factor_sexpr_gql_roundtrip_soundness
    (minAuth queryTenant : Nat) (k : FactorQueryKey) (f : OrgEpistemicFactor) :
    sexprFactorMatches minAuth queryTenant k f =
      isoGqlFactorWhereMatches minAuth queryTenant k f := by
  unfold sexprFactorMatches isoGqlFactorWhereMatches
  cases h1 : (f.tenantId == queryTenant) <;>
  cases h2 : decide (f.authority ≥ minAuth) <;>
  cases h3 : (f.entityId == k.entityId) <;>
  cases h4 : (f.facetId == k.facetId) <;>
  simp_all

/-- Red-Team 82 (Refutation of Unauthorized / Cross-Tenant / Quarantined Factor Injection):
    A foreign-tenant or low-authority node cannot inject any factor into the primary index. -/
theorem red_team_82_unauthorized_factor_injection_refuted :
    let foreignNode : OrgAstNode :=
      { nodeId := 90, tenantId := 2, authority := 3, validFrom := 100, committed := true, quarantined := false }
    let lowAuthNode : OrgAstNode :=
      { nodeId := 91, tenantId := 1, authority := 0, validFrom := 101, committed := true, quarantined := false }
    let quarNode : OrgAstNode :=
      { nodeId := 92, tenantId := 1, authority := 2, validFrom := 102, committed := true, quarantined := true }
    let fForeign : OrgEpistemicFactor :=
      { sourceNodeId := 90, entityId := 7, facetId := 1, valueDigest := 999, validFrom := 100, authority := 3, tenantId := 2 }
    let fLow : OrgEpistemicFactor :=
      { sourceNodeId := 91, entityId := 7, facetId := 1, valueDigest := 999, validFrom := 101, authority := 0, tenantId := 1 }
    let fQuar : OrgEpistemicFactor :=
      { sourceNodeId := 92, entityId := 7, facetId := 1, valueDigest := 999, validFrom := 102, authority := 2, tenantId := 1 }
    let nodes := [foreignNode, lowAuthNode, quarNode]
    admitOrgElementFactor 2 1 nodes fForeign = false ∧
    admitOrgElementFactor 2 1 nodes fLow = false ∧
    admitOrgElementFactor 2 1 nodes fQuar = false := by
  decide

-- ============================================================================
-- 2. Factor-Induced ISO GQL Information Chains & DReD Shadowing (Theorem 83)
-- ============================================================================

inductive FactorEdgeKind where
  | supports
  | supersedes
  deriving DecidableEq, Repr

structure FactorInducedEdge where
  srcId : Nat
  dstId : Nat
  kind  : FactorEdgeKind
  deriving DecidableEq, Repr

/-- Chronological strict-order pair key for causal acyclicity (`SCC = 0`):
    `(a.validFrom < b.validFrom) || (a.validFrom == b.validFrom && a.sourceNodeId < b.sourceNodeId)`. -/
def strictChronoLt (a b : OrgEpistemicFactor) : Bool :=
  (a.validFrom < b.validFrom) || (a.validFrom == b.validFrom && a.sourceNodeId < b.sourceNodeId)

def factorChronoRank (f : OrgEpistemicFactor) : Nat × Nat :=
  (f.validFrom, f.sourceNodeId)

def lexLt (p q : Nat × Nat) : Prop :=
  p.1 < q.1 ∨ (p.1 = q.1 ∧ p.2 < q.2)

/-- Calibrated factor-induced ISO GQL `INSERT` edge synthesizer:
    - `:SUPPORTS:` links `earlier -> later` across complementary same-`(entity, facet)`
      or same-`entity` episode sessions with strictly increasing chronological rank (`SCC = 0`).
    - `:SUPERSEDES:` links `later -> earlier` ONLY when same `(entity, facet)`, strictly newer
      `validFrom`, distinct `valueDigest`, same tenant, AND Authority Dominance (`later.authority >= earlier.authority`). -/
def synthesizeFactorGqlEdge (earlier later : OrgEpistemicFactor) : Option FactorInducedEdge :=
  if earlier.tenantId != later.tenantId then none
  else if earlier.sourceNodeId == later.sourceNodeId then none
  else if earlier.entityId != later.entityId then none
  else if (earlier.facetId == later.facetId) &&
          (earlier.validFrom < later.validFrom) &&
          (earlier.valueDigest != later.valueDigest) &&
          (later.authority >= earlier.authority) then
    some { srcId := later.sourceNodeId, dstId := earlier.sourceNodeId, kind := FactorEdgeKind.supersedes }
  else if strictChronoLt earlier later then
    some { srcId := earlier.sourceNodeId, dstId := later.sourceNodeId, kind := FactorEdgeKind.supports }
  else
    none

/-- Theorem 83a (Factor-Induced Information Chain Safety: SCC = 0, Tenant Isolation,
    and Authority Dominance):
    Every ISO GQL edge synthesized from Org-Elements AST factors guarantees:
      1. Strict tenant isolation and non-self-loop;
      2. For `:SUPPORTS:`, strictly increasing chronological rank (`lexLt`) -> `SCC = 0` DAG;
      3. For `:SUPERSEDES:`, strictly newer `validFrom`, changed value, and `later.authority >= earlier.authority`. -/
theorem thm83a_factor_induced_chain_acyclic_and_authority_dominant
    (earlier later : OrgEpistemicFactor) (e : FactorInducedEdge)
    (hSyn : synthesizeFactorGqlEdge earlier later = some e) :
    earlier.tenantId = later.tenantId ∧
    e.srcId ≠ e.dstId ∧
    (e.kind = FactorEdgeKind.supports →
      e.srcId = earlier.sourceNodeId ∧
      e.dstId = later.sourceNodeId ∧
      lexLt (factorChronoRank earlier) (factorChronoRank later)) ∧
    (e.kind = FactorEdgeKind.supersedes →
      e.srcId = later.sourceNodeId ∧
      e.dstId = earlier.sourceNodeId ∧
      earlier.validFrom < later.validFrom ∧
      earlier.valueDigest ≠ later.valueDigest ∧
      later.authority ≥ earlier.authority) := by
  unfold synthesizeFactorGqlEdge at hSyn
  by_cases hTen : (earlier.tenantId != later.tenantId) = true
  · simp [hTen] at hSyn
  · simp only [hTen, Bool.false_eq_true, ↓reduceIte] at hSyn
    have hTenEq : earlier.tenantId = later.tenantId := by
      simp [bne_iff_ne] at hTen
      exact hTen
    by_cases hEqId : (earlier.sourceNodeId == later.sourceNodeId) = true
    · simp [hEqId] at hSyn
    · simp only [hEqId, Bool.false_eq_true, ↓reduceIte] at hSyn
      have hNeId : earlier.sourceNodeId ≠ later.sourceNodeId := by
        simp [beq_iff_eq] at hEqId
        exact hEqId
      by_cases hEnt : (earlier.entityId != later.entityId) = true
      · simp [hEnt] at hSyn
      · simp only [hEnt, Bool.false_eq_true, ↓reduceIte] at hSyn
        by_cases hSup :
            ((earlier.facetId == later.facetId) &&
             (earlier.validFrom < later.validFrom) &&
             (earlier.valueDigest != later.valueDigest) &&
             (later.authority >= earlier.authority)) = true
        · simp only [hSup, ↓reduceIte, Option.some.injEq] at hSyn
          subst hSyn
          simp only [Bool.and_eq_true, beq_iff_eq, bne_iff_ne, decide_eq_true_eq] at hSup
          rcases hSup with ⟨⟨⟨_, hLt⟩, hVal⟩, hAuth⟩
          refine ⟨hTenEq, Ne.symm hNeId, ?_, ?_⟩
          · intro hK; cases hK
          · intro _; exact ⟨rfl, rfl, hLt, hVal, hAuth⟩
        · simp only [hSup, Bool.false_eq_true, ↓reduceIte] at hSyn
          by_cases hChr : strictChronoLt earlier later = true
          · simp only [hChr, ↓reduceIte, Option.some.injEq] at hSyn
            subst hSyn
            unfold strictChronoLt at hChr
            simp only [Bool.or_eq_true, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hChr
            refine ⟨hTenEq, hNeId, ?_, ?_⟩
            · intro _
              refine ⟨rfl, rfl, ?_⟩
              unfold lexLt factorChronoRank
              exact hChr
            · intro hK; cases hK
          · simp [hChr] at hSyn

/-- DReD active witness projection under a `:SUPERSEDES:` edge:
    any node targeted by an admitted `:SUPERSEDES:` edge is shadowed (`0` GPU KV tokens),
    leaving ONLY the superseding newer witness active. -/
def dredShadowedBy (edges : List FactorInducedEdge) (nid : Nat) : Bool :=
  edges.any (fun e => (e.kind == FactorEdgeKind.supersedes) && (e.dstId == nid))

/-- Theorem 83b (Knowledge-Update DReD Supersession Soundness):
    When `later` supersedes `earlier` via `synthesizeFactorGqlEdge`, `earlier` is
    deterministically shadowed while `later` remains active (cannot self-shadow). -/
theorem thm83b_factor_supersedes_shadows_outdated_witness
    (earlier later : OrgEpistemicFactor) (e : FactorInducedEdge)
    (hSyn : synthesizeFactorGqlEdge earlier later = some e)
    (hSup : e.kind = FactorEdgeKind.supersedes) :
    dredShadowedBy [e] earlier.sourceNodeId = true ∧
    dredShadowedBy [e] later.sourceNodeId = false := by
  have h := thm83a_factor_induced_chain_acyclic_and_authority_dominant earlier later e hSyn
  rcases h with ⟨_, hNe, _, hS⟩
  rcases hS hSup with ⟨hSrc, hDst, _, _, _⟩
  unfold dredShadowedBy
  constructor
  · simp [hSup, hDst]
  · simp only [List.any_cons, List.any_nil, Bool.or_false, hSup, beq_self_eq_true, Bool.true_and,
      beq_eq_false_iff_ne]
    rw [hDst]
    rw [hSrc, hDst] at hNe
    exact Ne.symm hNe

/-- Red-Team 83 (Refutation of Reverse-Chronological or Low-Authority Supersession):
    An older fact or a lower-authority rumor can NEVER emit `:SUPERSEDES:` over a
    newer or higher-authority committed ground-truth fact. -/
theorem red_team_83_reverse_chronological_or_low_auth_supersedes_refuted :
    let truthNew : OrgEpistemicFactor :=
      { sourceNodeId := 2, entityId := 5, facetId := 1, valueDigest := 2550, validFrom := 200, authority := 3, tenantId := 1 }
    let rumorNew : OrgEpistemicFactor :=
      { sourceNodeId := 9, entityId := 5, facetId := 1, valueDigest := 1800, validFrom := 300, authority := 0, tenantId := 1 }
    let truthOld : OrgEpistemicFactor :=
      { sourceNodeId := 1, entityId := 5, facetId := 1, valueDigest := 2712, validFrom := 100, authority := 3, tenantId := 1 }
    synthesizeFactorGqlEdge truthNew truthOld = none ∧
    ((synthesizeFactorGqlEdge truthNew rumorNew).map (fun e => e.kind == FactorEdgeKind.supersedes) ≠ some true) := by
  decide

-- ============================================================================
-- 3. Zero-Fold Hierarchical L0-Factor -> L1-Session Drill-Down (Theorem 84)
-- ============================================================================

structure CatalogCluster where
  clusterId    : Nat
  memberIds    : List Nat
  l0EntryToks  : Nat
  l1SliceToks  : Nat
  deriving DecidableEq, Repr

/-- Models `serve.ss` `prefill-folding-default.json` (`oversized-turn-fold-threshold-toks = 640`):
    when a single prompt's token count is strictly below `foldThreshold`, `oopp_comp = 0`
    and 100% of catalog lines stay verbatim (0 evicted lines). -/
def ooppFoldingTriggered (promptToks foldThreshold : Nat) : Bool :=
  decide (promptToks >= foldThreshold)

def sumL0Tokens (clusters : List CatalogCluster) : Nat :=
  clusters.foldl (fun acc c => acc + c.l0EntryToks) 0

/-- Theorem 84a (Zero-Fold `< Threshold` Hierarchical L0 -> L1 Budget Safety):
    If the L0 factor-cluster index plus overhead is strictly below `foldThreshold`
    AND every selected L1 cluster slice plus overhead is strictly below `foldThreshold`,
    then `ooppFoldingTriggered = false` (`oopp_comp = 0`) on BOTH Stage 1a and Stage 1b! -/
theorem thm84a_zero_fold_hierarchical_l0_l1_budget_safety
    (clusters : List CatalogCluster) (selected : CatalogCluster)
    (l0Overhead l1Overhead foldThreshold : Nat)
    (hSel : selected ∈ clusters)
    (hL0 : l0Overhead + sumL0Tokens clusters < foldThreshold)
    (hL1 : ∀ c ∈ clusters, l1Overhead + c.l1SliceToks < foldThreshold) :
    ooppFoldingTriggered (l0Overhead + sumL0Tokens clusters) foldThreshold = false ∧
    ooppFoldingTriggered (l1Overhead + selected.l1SliceToks) foldThreshold = false := by
  have hSelL1 := hL1 selected hSel
  unfold ooppFoldingTriggered
  constructor
  · simp [Nat.not_le.mpr hL0]
  · simp [Nat.not_le.mpr hSelL1]

/-- Theorem 84b (Zero-Fold Drill-Down Target Session Recall Completeness):
    When a target session ID belongs to `selected.memberIds` and `ooppFoldingTriggered = false`,
    zero lines are evicted from the L1 slice, so the target ID remains 100% visible verbatim
    to the Stage-1b ISO GQL planner. -/
theorem thm84b_zero_fold_drilldown_target_recall_completeness
    (selected : CatalogCluster) (targetId l1Overhead foldThreshold : Nat)
    (hMem : targetId ∈ selected.memberIds)
    (hZeroFold : ooppFoldingTriggered (l1Overhead + selected.l1SliceToks) foldThreshold = false) :
    let visibleIds :=
      if ooppFoldingTriggered (l1Overhead + selected.l1SliceToks) foldThreshold then []
      else selected.memberIds
    targetId ∈ visibleIds := by
  simpa [hZeroFold] using hMem

/-- Red-Team 84 (Flat Oversized Catalog Folding Refutation):
    A flat 19-session catalog of `1925` BPE tokens exceeds `foldThreshold = 640`,
    triggering `ooppFoldingTriggered = true` (`oopp_comp = 1`), whereas a 4-cluster
    hierarchical L0 (`320` tok) -> L1 (`480` tok) plan stays strictly `oopp_comp = 0`! -/
theorem red_team_84_flat_oversized_catalog_triggers_folding_while_hierarchical_stays_zero_fold :
    ooppFoldingTriggered 1925 640 = true ∧
    ooppFoldingTriggered 320 640 = false ∧
    ooppFoldingTriggered 480 640 = false := by
  decide

end Reasoning.EfficiencyCeilingHalting
