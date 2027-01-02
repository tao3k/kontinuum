/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Submodule 32 of Kontinuum Composable Efficiency Ceiling & Epistemic Halting
  Safety Proofs (`Theorems 138-140`):
    - Theorem 138a (EMUU-KV Canonical Prefix Conservation Under Stratum-2 GQL
      `MATCH ... RETURN` Unfold):
      Appending an AST-native `#+RESULTS:` unfold block strictly into Stratum-2
      never mutates or evicts the Stratum-0/1 canonical prefix (`prefixAfter =
      prefixBefore`, `evictedPrefixSlabs = 0`).
    - Theorem 138b (Bounded Monotonic GQL Unfold Non-Interference):
      Evaluating a bounded model-driven `MATCH` unfold over a multi-tenant
      bitemporal DReD ledger with AGM tombstones produces ONLY rows belonging to
      `activeTenant`, NEVER reveals any tombstoned key, and strictly respects
      the unfold token ceiling (`unfoldTokens <= unfoldBudget`).
    - Theorem 139 (Declarative Template-Parameterized Gate Equivariance):
      Externalizing persistence-gate prompts from core into declarative POO Org
      templates `renderGate template turns` commutes with any bijection `π`
      over arbitrary multilingual turn encodings and template token streams:
        `renderGate (mapTemplate π t) (mapTurns π xs)
           = mapRendered π (renderGate t xs)`.
    - Theorem 140 (Compositional Multi-Module Core AST Anti-Hardcoding Closure):
      If every module `m ∈ coreBoundary` passes native Scheme S-expr AST
      verification (`rawOrgDisplayCount m = 0 ∧ nlBranchTableCount m = 0`), then
      the linked memory pipeline aggregate has zero raw `display` Org splicers
      and zero multi-branch natural-language heuristic tables.

  Zero Mathlib, zero `sorry`, `-DwarningAsError=true`.
-/

namespace Kontinuum.Reasoning.EfficiencyCeilingHalting.UnifiedGqlUnfoldAndTemplateEquivarianceSafety

-- ============================================================================
-- 1. Self-Contained Bijection & Multi-Stratum EMUU-KV Document Model
-- ============================================================================

structure Bijection (α β : Type) where
  toFun    : α → β
  invFun   : β → α
  leftInv  : ∀ x, invFun (toFun x) = x
  rightInv : ∀ y, toFun (invFun y) = y

structure EmuuStratumDoc (Tok : Type) where
  stratum0Anchor : List Tok
  stratum1Ledger : List Tok
  stratum2Unfold : List Tok
  deriving Repr, DecidableEq

/-- Canonical KV prefix hashed for `EMUU-KV` slab reuse consists strictly of
    Stratum-0 (static anchor) followed by Stratum-1 (materialized ledger). -/
def canonicalKvPrefix {Tok : Type} (doc : EmuuStratumDoc Tok) : List Tok :=
  doc.stratum0Anchor ++ doc.stratum1Ledger

/-- AST-native `orgize` Stratum-2 `#+RESULTS:` unfold append leaves Stratum-0
    and Stratum-1 untouched and appends unfolded witness tokens exclusively to
    Stratum-2. -/
def appendStratum2Unfold {Tok : Type}
    (doc : EmuuStratumDoc Tok) (resultsBlock : List Tok) : EmuuStratumDoc Tok :=
  { doc with stratum2Unfold := doc.stratum2Unfold ++ resultsBlock }

/-- Theorem 138a: Appending an AST-native GQL `MATCH` unfold `#+RESULTS:` block
    in Stratum-2 strictly conserves the canonical `EMUU-KV` prefix. -/
theorem theorem_138a_emuu_kv_prefix_conserved_under_gql_unfold
    {Tok : Type} (doc : EmuuStratumDoc Tok) (resultsBlock : List Tok) :
    canonicalKvPrefix (appendStratum2Unfold doc resultsBlock) =
      canonicalKvPrefix doc := by
  rfl

/-- Iterated multi-round interactive GQL `MATCH` unfolds conserve the exact
    canonical `EMUU-KV` prefix across any number of unfold rounds `k`. -/
def applyUnfoldRounds {Tok : Type}
    (doc : EmuuStratumDoc Tok) : List (List Tok) → EmuuStratumDoc Tok
  | [] => doc
  | blk :: rest => applyUnfoldRounds (appendStratum2Unfold doc blk) rest

theorem theorem_138a_multi_round_unfold_prefix_invariant
    {Tok : Type} (doc : EmuuStratumDoc Tok) (rounds : List (List Tok)) :
    canonicalKvPrefix (applyUnfoldRounds doc rounds) = canonicalKvPrefix doc := by
  induction rounds generalizing doc with
  | nil => rfl
  | cons blk rest ih =>
    simp [applyUnfoldRounds]
    exact ih (appendStratum2Unfold doc blk)

-- ============================================================================
-- 2. Bounded Multi-Tenant & Tombstone-Safe GQL `MATCH` Unfold (`Theorem 138b`)
-- ============================================================================

structure UnfoldCandidate (Tenant Key Val : Type) where
  tenant  : Tenant
  key     : Key
  val     : Val
  tokCost : Nat
  deriving Repr, DecidableEq

/-- Greedily packs only tenant-matching, non-tombstoned rows without exceeding
    `budget` tokens (`Trunc(unfold_results, budget)`). -/
def takeWithinBudget {Tenant Key Val : Type}
    (budget : Nat) : List (UnfoldCandidate Tenant Key Val) →
    List (UnfoldCandidate Tenant Key Val)
  | [] => []
  | r :: rs =>
    if r.tokCost ≤ budget then
      r :: takeWithinBudget (budget - r.tokCost) rs
    else
      takeWithinBudget budget rs

def sumTokCost {Tenant Key Val : Type} :
    List (UnfoldCandidate Tenant Key Val) → Nat
  | [] => 0
  | r :: rs => r.tokCost + sumTokCost rs

def evalBoundedGqlMatchUnfold {Tenant Key Val : Type}
    [DecidableEq Tenant] [DecidableEq Key]
    (activeTenant : Tenant)
    (tombstones : List Key)
    (budget : Nat)
    (candidates : List (UnfoldCandidate Tenant Key Val)) :
    List (UnfoldCandidate Tenant Key Val) :=
  let admitted :=
    candidates.filter (fun r =>
      (r.tenant == activeTenant) && !(tombstones.contains r.key))
  takeWithinBudget budget admitted

private theorem takeWithinBudget_subset {Tenant Key Val : Type}
    (budget : Nat) (xs : List (UnfoldCandidate Tenant Key Val))
    {r : UnfoldCandidate Tenant Key Val}
    (h : r ∈ takeWithinBudget budget xs) : r ∈ xs := by
  induction xs generalizing budget with
  | nil => cases h
  | cons y ys ih =>
    simp only [takeWithinBudget] at h
    split at h
    · cases h with
      | head => exact List.mem_cons_self
      | tail _ hmem => exact List.mem_cons_of_mem y (ih (budget - y.tokCost) hmem)
    · exact List.mem_cons_of_mem y (ih budget h)

private theorem sumTokCost_takeWithinBudget_le {Tenant Key Val : Type}
    (budget : Nat) (xs : List (UnfoldCandidate Tenant Key Val)) :
    sumTokCost (takeWithinBudget budget xs) ≤ budget := by
  induction xs generalizing budget with
  | nil => simp [takeWithinBudget, sumTokCost]
  | cons y ys ih =>
    simp only [takeWithinBudget]
    split
    · rename_i hle
      simp only [sumTokCost]
      have hrest := ih (budget - y.tokCost)
      omega
    · exact ih budget

/-- Theorem 138b: Bounded GQL `MATCH` unfold strictly enforces tenant
    non-interference, AGM tombstone exclusion, and token budget conservation. -/
theorem theorem_138b_bounded_gql_unfold_non_interference_and_budget
    {Tenant Key Val : Type} [DecidableEq Tenant] [DecidableEq Key]
    (activeTenant : Tenant) (tombstones : List Key)
    (budget : Nat) (candidates : List (UnfoldCandidate Tenant Key Val)) :
    (∀ r ∈ evalBoundedGqlMatchUnfold activeTenant tombstones budget candidates,
        r.tenant = activeTenant ∧ r.key ∉ tombstones) ∧
    sumTokCost (evalBoundedGqlMatchUnfold activeTenant tombstones budget candidates) ≤ budget := by
  constructor
  · intro r hr
    unfold evalBoundedGqlMatchUnfold at hr
    have hmem := takeWithinBudget_subset budget _ hr
    rw [List.mem_filter] at hmem
    have hpred := hmem.2
    simp only [Bool.and_eq_true, beq_iff_eq, Bool.not_eq_true'] at hpred
    constructor
    · exact hpred.1
    · intro htomb
      have hct : tombstones.contains r.key = true := List.contains_iff_mem.mpr htomb
      rw [hct] at hpred
      cases hpred.2
  · unfold evalBoundedGqlMatchUnfold
    exact sumTokCost_takeWithinBudget_le budget _

-- ============================================================================
-- 3. Declarative Template-Parameterized Gate Equivariance (`Theorem 139`)
-- ============================================================================

structure GateTemplate (Tok : Type) where
  headerTokens : List Tok
  footerTokens : List Tok
  deriving Repr, DecidableEq

/-- Parametric Org gate composer: combines a declarative `$LAB` Org template
    with arbitrary clipped user turns without inspecting token content. -/
def renderParametricGate {Tok : Type}
    (tmpl : GateTemplate Tok) (turns : List (List Tok)) : List Tok :=
  tmpl.headerTokens ++ turns.flatten ++ tmpl.footerTokens

def mapGateTemplate {A B : Type} (f : A → B) (t : GateTemplate A) : GateTemplate B :=
  { headerTokens := t.headerTokens.map f
    footerTokens := t.footerTokens.map f }

/-- Theorem 139: Declarative template-parameterized gate rendering strictly
    commutes with any bijection `e` over arbitrary multilingual token alphabets. -/
theorem theorem_139_template_parameterized_gate_equivariance
    {A B : Type} (e : Bijection A B)
    (tmpl : GateTemplate A) (turns : List (List A)) :
    renderParametricGate (mapGateTemplate e.toFun tmpl) (turns.map (List.map e.toFun)) =
      (renderParametricGate tmpl turns).map e.toFun := by
  simp [renderParametricGate, mapGateTemplate, List.map_append, List.map_flatten]

-- ============================================================================
-- 4. Compositional Multi-Module Core AST Closure (`Theorem 140`)
-- ============================================================================

structure ModuleAstAudit where
  moduleId            : Nat
  rawOrgDisplayCount  : Nat
  nlBranchTableCount  : Nat
  corePromptLeakCount : Nat
  deriving Repr, DecidableEq

def moduleAstClean (m : ModuleAstAudit) : Bool :=
  (m.rawOrgDisplayCount == 0) &&
  (m.nlBranchTableCount == 0) &&
  (m.corePromptLeakCount == 0)

def totalAstViolations : List ModuleAstAudit → Nat
  | [] => 0
  | m :: ms =>
      m.rawOrgDisplayCount + m.nlBranchTableCount + m.corePromptLeakCount +
      totalAstViolations ms

/-- Theorem 140: Compositional Multi-Module Core AST Closure.
    The linked core memory boundary has zero total AST anti-hardcoding
    violations IF AND ONLY IF every audited module passes `moduleAstClean`. -/
theorem theorem_140_compositional_core_ast_closure (mods : List ModuleAstAudit) :
    (totalAstViolations mods = 0) ↔ (∀ m ∈ mods, moduleAstClean m = true) := by
  induction mods with
  | nil =>
    simp [totalAstViolations]
  | cons m ms ih =>
    constructor
    · intro hzero x hx
      simp only [totalAstViolations] at hzero
      have hm1 : m.rawOrgDisplayCount = 0 := by omega
      have hm2 : m.nlBranchTableCount = 0 := by omega
      have hm3 : m.corePromptLeakCount = 0 := by omega
      have hrest : totalAstViolations ms = 0 := by omega
      cases hx with
      | head =>
        simp [moduleAstClean, hm1, hm2, hm3]
      | tail _ hmem =>
        exact ih.mp hrest x hmem
    · intro hall
      have hm : moduleAstClean m = true := hall m List.mem_cons_self
      simp only [moduleAstClean, Bool.and_eq_true, beq_iff_eq] at hm
      have hrest : totalAstViolations ms = 0 :=
        ih.mpr (fun x hx => hall x (List.mem_cons_of_mem m hx))
      simp only [totalAstViolations]
      omega

end Kontinuum.Reasoning.EfficiencyCeilingHalting.UnifiedGqlUnfoldAndTemplateEquivarianceSafety
