/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Lean 4 Formal Verification (Submodule 40, zero Mathlib):
    High-Specificity Causal Bridge Guard, DReD Frontier Citation Consistency,
    Strict Non-Adjacent Org-Tree Sibling Cohesion, and Lossless Tag / Next-State
    Transition Projection (`Theorems 162a, 162b, 162c`).
-/

namespace Kontinuum.Reasoning.HighSpecificityBridgeDredAndNextState

-- ============================================================================
-- Theorem 162a: High-Specificity Causal Bridge Guard (Boilerplate Immunity)
-- ============================================================================

/-- Exact integer-scaled Bayesian link weight `W_Bayes(sdf) = floor(1000 / (sdf - 1))`. -/
def bayesWeight (sdf : Nat) : Nat :=
  if sdf ≤ 1 then 0 else 1000 / (sdf - 1)

/-- Maximum single-atom Bayesian weight over a list of shared atom `sec_df` values. -/
def maxAtomWeight : List Nat → Nat
  | []      => 0
  | d :: ds => Nat.max (bayesWeight d) (maxAtomWeight ds)

/-- Admits a causal edge ONLY when at least one shared atom satisfies `W_Bayes >= minMaxBw`. -/
def bridgeAdmitted (sdfs : List Nat) (minMaxBw : Nat) : Prop :=
  minMaxBw ≤ maxAtomWeight sdfs

/-- Every boilerplate atom with `sdf >= 6` has `bayesWeight sdf <= 200 < 250`. -/
theorem boilerplate_atom_below_250 (sdf : Nat) (h : 6 ≤ sdf) :
    bayesWeight sdf < 250 := by
  unfold bayesWeight
  have hgt : ¬ (sdf ≤ 1) := by omega
  simp [hgt]
  have h5 : 5 ≤ sdf - 1 := by omega
  have hdiv : 1000 / (sdf - 1) ≤ 1000 / 5 := Nat.div_le_div_left h5 (by decide)
  omega

/-- Complete Boilerplate Immunity: ANY arbitrary list of `sdf >= 6` atoms is strictly rejected
    under `minMaxBw = 250`, regardless of list length or multi-atom coherence scaling! -/
theorem boilerplate_bundle_annihilated (sdfs : List Nat)
    (hall : ∀ d ∈ sdfs, 6 ≤ d) :
    ¬ bridgeAdmitted sdfs 250 := by
  unfold bridgeAdmitted
  have hlt : maxAtomWeight sdfs < 250 := by
    induction sdfs with
    | nil => decide
    | cons d ds ih =>
      simp only [maxAtomWeight]
      have hd : bayesWeight d < 250 := boilerplate_atom_below_250 d (hall d (by simp))
      have hds : maxAtomWeight ds < 250 := ih (fun x hx => hall x (by simp [hx]))
      simp only [Nat.max_def]
      split <;> omega
  omega

/-- Every genuine rare bridge (`2 <= sdf <= 5`) satisfies `bayesWeight sdf >= 250`. -/
theorem rare_bridge_admitted (sdf : Nat) (hlo : 2 ≤ sdf) (hhi : sdf ≤ 5) :
    bridgeAdmitted [sdf] 250 := by
  unfold bridgeAdmitted maxAtomWeight bayesWeight
  have hgt : ¬ (sdf ≤ 1) := by omega
  simp only [hgt, ↓reduceIte, maxAtomWeight, Nat.max_def]
  have h4 : sdf - 1 ≤ 4 := by omega
  have hpos : 0 < sdf - 1 := by omega
  have hdiv : 1000 / 4 ≤ 1000 / (sdf - 1) := Nat.div_le_div_left h4 hpos
  split <;> omega

-- ============================================================================
-- Theorem 162b: DReD Frontier Citation Consistency (Zero Phantom Citations)
-- ============================================================================

def dredBannerVisible (u v : Nat) (retired : List Nat) (l2Frontier : List Nat) : Prop :=
  u ∈ retired ∧ v ∈ l2Frontier

theorem dred_banner_implies_challenger_in_l2 (u v : Nat) (retired l2Frontier : List Nat)
    (hvis : dredBannerVisible u v retired l2Frontier) :
    v ∈ l2Frontier :=
  hvis.2

theorem dred_phantom_challenger_suppressed (u v : Nat) (retired l2Frontier : List Nat)
    (habs : v ∉ l2Frontier) :
    ¬ dredBannerVisible u v retired l2Frontier :=
  fun h => habs h.2

-- ============================================================================
-- Theorem 162c: Non-Adjacent Sibling Cohesion & Lossless Org Tag/Next-State
-- ============================================================================

def nonAdjacentSibling (s1 s2 : Nat) : Prop :=
  s1 + 2 ≤ s2 ∨ s2 + 2 ≤ s1

theorem adjacent_echo_excluded (k : Nat) :
    ¬ nonAdjacentSibling k (k + 1) := by
  unfold nonAdjacentSibling
  omega

theorem distant_rule_sibling_admitted (k d : Nat) (hd : 2 ≤ d) :
    nonAdjacentSibling k (k + d) := by
  left
  omega

structure EnrichedOrgLeaf (α β γ : Type) where
  verbatimPayload : α
  docTags         : List β
  nextState       : Option γ

def projectEnrichedLeaf {α β γ : Type} (p : α) (tags : List β) (nxt : Option γ) :
    EnrichedOrgLeaf α β γ :=
  ⟨p, tags, nxt⟩

/-- Projecting Org tags and next-sibling state transition strictly conserves verbatim payload. -/
theorem enriched_leaf_conserves_verbatim {α β γ : Type}
    (p : α) (tags : List β) (nxt : Option γ) :
    (projectEnrichedLeaf p tags nxt).verbatimPayload = p := rfl

/-- When a next sibling `s_{i+1}` exists, its state transition is strictly observable on Turn 1. -/
theorem next_state_visible_when_present {α β γ : Type}
    (p : α) (tags : List β) (sNext : γ) :
    (projectEnrichedLeaf p tags (some sNext)).nextState = some sNext := rfl

end Kontinuum.Reasoning.HighSpecificityBridgeDredAndNextState
