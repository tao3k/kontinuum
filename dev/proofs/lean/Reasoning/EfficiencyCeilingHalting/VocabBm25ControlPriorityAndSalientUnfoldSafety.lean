/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Phase 29 Zero-Hardcoding Guarantees (Theorems 175a-175d):
    - Theorem 175a: Document-Vocabulary BM25 Normalization & Single Ultra-Rare
      Anchor (`ddf <= 3` or `tdf <= 2`) Preservation (suppressing prose hubs).
    - Theorem 175b: Interactive Control Priority Dominance (`+140`) strictly over
      `HEADINGS` (`+40`) and `ACTIVE_LIST_CONTAINER` (`+180`) preserving option visibility.
    - Theorem 175c: Query-Salient Unfold Ranking (`salientMatch > blindAdjacency`)
      ensuring post-action target states outrank blind `idx+1` adjacency traps.
    - Theorem 175d: Expanded Dual-Observation Envelope (`24 <= obsBpe <= 76`)
      leaving strictly positive AST budget (`leafBudget >= 120 -> rem >= 44`).
-/

namespace Reasoning.EfficiencyCeilingHalting.VocabBm25ControlPriorityAndSalientUnfoldSafety

/-! ## Theorem 175a: Document-Vocabulary BM25 Normalization & Ultra-Rare Anchor Preservation -/

/-- BM25-style document-vocabulary scaling factor (in percent, capped at 125). -/
def docVocabScalePct (avgVocab docVocab : Nat) : Nat :=
  let den := 30 * avgVocab + 70 * docVocab
  if den = 0 then 100
  else
    let raw := 100 * 100 * avgVocab / den
    if raw > 125 then 125 else raw

/-- Theorem 175a-1: A bloated prose document (`docVocab >= 3 * avgVocab`) is strictly damped
    below `50%` scaling, preventing prose-heavy hubs from outscoring concise UI traces. -/
theorem theorem_175a_prose_hub_strictly_damped (avgVocab docVocab : Nat)
    (hAvg : avgVocab ≥ 10) (hBloat : docVocab ≥ 3 * avgVocab) :
    docVocabScalePct avgVocab docVocab ≤ 42 := by
  unfold docVocabScalePct
  have hDen : 30 * avgVocab + 70 * docVocab ≥ 240 * avgVocab := by omega
  have hDenPos : 30 * avgVocab + 70 * docVocab ≠ 0 := by omega
  simp only [hDenPos, ↓reduceIte]
  have hDiv : 100 * 100 * avgVocab / (30 * avgVocab + 70 * docVocab) ≤ 42 := by
    apply Nat.div_le_of_le_mul
    omega
  split <;> omega

/-- Single ultra-rare anchor qualification (`ddf ≤ 3` or title frequency `tdf ≤ 2`). -/
def ultraRareAnchorAdmitted (ddf tdf rc : Nat) : Bool :=
  decide (rc ≥ 2 ∨ (ddf ≥ 1 ∧ ddf ≤ 3) ∨ (tdf ≥ 1 ∧ tdf ≤ 2))

/-- Theorem 175a-2: A unique title match (`tdf = 1`) or ultra-rare corpus anchor (`ddf ≤ 3`)
    is admitted even when `rc = 1` (supporting comparative two-trajectory queries). -/
theorem theorem_175a_single_ultra_rare_admitted (ddf tdf : Nat)
    (hRare : (ddf ≥ 1 ∧ ddf ≤ 3) ∨ (tdf ≥ 1 ∧ tdf ≤ 2)) :
    ultraRareAnchorAdmitted ddf tdf 1 = true := by
  unfold ultraRareAnchorAdmitted
  simp only [decide_eq_true_eq]
  rcases hRare with h1 | h2
  · exact Or.inr (Or.inl h1)
  · exact Or.inr (Or.inr h2)

/-! ## Theorem 175b: Strict ARIA Bucket Priority Hierarchy -/

def ariaRolePriority : Nat → Nat
  | 0 => 180   -- active-list
  | 1 => 140   -- interactive controls (dropdown/choices/columns/banners/tabs/forms)
  | 2 => 40    -- headings
  | _ => 0

/-- Theorem 175b: `ACTIVE_LIST_CONTAINER` strictly dominates interactive form/table controls,
    which strictly dominate `HEADINGS` (so headings never crowd out radios/dropdowns/columns). -/
theorem theorem_175b_strict_aria_priority_hierarchy :
    ariaRolePriority 0 > ariaRolePriority 1 ∧
    ariaRolePriority 1 > ariaRolePriority 2 := by
  decide

/-! ## Theorem 175c: Query-Salient Unfold Ranking Over Blind Adjacency -/

def unfoldRowPriority (isBlindAdjacent : Bool) (salientMatchScore : Nat) : Nat :=
  (if isBlindAdjacent then 180 else 20) + salientMatchScore

/-- Theorem 175c: Any unfold row with a concrete action/`APPEARED`/initialism match (`≥ 400`)
    strictly outranks a non-matching blind `idx+1` adjacent step (`180`). -/
theorem theorem_175c_salient_unfold_beats_blind_adjacency (salientScore : Nat)
    (hMatch : salientScore ≥ 400) :
    unfoldRowPriority false salientScore > unfoldRowPriority true 0 := by
  unfold unfoldRowPriority
  simp only [Bool.false_eq_true, ↓reduceIte]
  omega

/-! ## Theorem 175d: Expanded Dual-Observation Envelope (`24 <= obsBpe <= 76`) -/

def obsReservedBpe29 (leafBudget : Nat) : Nat :=
  let raw := leafBudget * 32 / 100
  let lo  := if raw < 24 then 24 else raw
  if lo > 76 then 76 else lo

/-- Theorem 175d: Expanded observation budget stays within `[24, 76]` and preserves at least
    `44` BPE for AST controls whenever `leafBudget ≥ 120`. -/
theorem theorem_175d_expanded_obs_budget_safe (leafBudget : Nat) (hBud : leafBudget ≥ 120) :
    obsReservedBpe29 leafBudget ≥ 24 ∧
    obsReservedBpe29 leafBudget ≤ 76 ∧
    leafBudget - obsReservedBpe29 leafBudget ≥ 44 := by
  unfold obsReservedBpe29
  dsimp only
  split <;> split <;> omega

end Reasoning.EfficiencyCeilingHalting.VocabBm25ControlPriorityAndSalientUnfoldSafety
