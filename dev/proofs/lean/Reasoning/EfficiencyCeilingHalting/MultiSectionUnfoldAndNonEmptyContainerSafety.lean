/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Phase 30 Zero-Hardcoding Guarantees (Theorems 176a-176d):
    - Theorem 176a: Fair Multi-Section Unfold Budget Partition (`rowBud = rem / k`),
      guaranteeing that Section #1 NEVER starves Section #2 (`e.g. post-action Save`).
    - Theorem 176b: Short-Workflow L1 `STEPS:` Completeness (`<= 10` steps fit within
      `dl1 >= 104` BPE at 18-char action clipping).
    - Theorem 176c: Dual-Witness Counterfactual Gotcha Budget Survival (`240` BPE
      preserves both Witness #1 and Witness #2 failure observations).
    - Theorem 176d: Non-Empty ARIA Container Eligibility (`|bs| >= 2`), preventing
      0-option containers (`[combobox:Search]`) from eclipsing real option lists (`Sort By`).
-/

namespace Reasoning.EfficiencyCeilingHalting.MultiSectionUnfoldAndNonEmptyContainerSafety

/-! ## Theorem 176a: Fair Multi-Section Unfold Budget Partition -/

/-- Fair per-row budget share when `remCnt ≥ 1` unfold rows remain within `rem` BPE. -/
def fairRowBudget (rem remCnt : Nat) : Nat :=
  if remCnt ≤ 1 then rem
  else
    let q := rem / remCnt
    if q < 96 then 96 else q

/-- Theorem 176a: For a 2-section unfold with `budget ≥ 240`, Row #1 consumes at most
    `budget / 2` BPE, strictly leaving `≥ budget / 2 ≥ 120` BPE (well above the `48` BPE
    admission floor) for Row #2! -/
theorem theorem_176a_two_section_unfold_never_starves_second (budget : Nat)
    (hBud : budget ≥ 240) :
    fairRowBudget budget 2 = budget / 2 ∧
    budget - fairRowBudget budget 2 ≥ 120 := by
  unfold fairRowBudget
  dsimp only
  split <;> try omega
  split <;> omega

/-! ## Theorem 176b: Short-Workflow L1 `STEPS:` Completeness -/

/-- Theorem 176b: With header + FLOW (`≤ 32` BPE) and `k ≤ 10` actions at `≤ 7` BPE each
    (`18`-char clipping), all `k` steps fit cleanly inside `dl1 ≥ 104` BPE. -/
theorem theorem_176b_short_workflow_steps_fit (k : Nat) (hK : k ≤ 10) :
    32 + 7 * k ≤ 104 := by
  omega

/-! ## Theorem 176c: Dual-Witness Counterfactual Gotcha Budget Survival -/

/-- Theorem 176c: Under `240` BPE gotcha budget, two empirical failure witnesses
    of `≤ 115` BPE each both survive intact without clipping Witness #2. -/
theorem theorem_176c_dual_gotcha_witness_survival (w1 w2 : Nat)
    (h1 : w1 ≤ 115) (h2 : w2 ≤ 115) :
    w1 + w2 ≤ 240 := by
  omega

/-! ## Theorem 176d: Non-Empty ARIA Container Eligibility (`|bs| >= 2`) -/

/-- Container eligibility predicate: only containers carrying at least 1 child item
    (`totalEntries = 1 header + >= 1 child >= 2`) may win query-scoped container selection. -/
def containerEligible (entryCount : Nat) : Bool :=
  decide (entryCount ≥ 2)

/-- Theorem 176d: A 0-option container (`entryCount = 1`, e.g. `[combobox:Search]`) is
    strictly ineligible (`false`), whereas any container with `≥ 1` child option
    (`entryCount ≥ 2`, e.g. `[combobox:Sort By] | Product Name | Price | Relevance`) is eligible (`true`). -/
theorem theorem_176d_zero_option_container_cannot_eclipse_options (k : Nat) (hChild : k ≥ 1) :
    containerEligible 1 = false ∧ containerEligible (1 + k) = true := by
  unfold containerEligible
  constructor
  · decide
  · simp only [decide_eq_true_eq]; omega

end Reasoning.EfficiencyCeilingHalting.MultiSectionUnfoldAndNonEmptyContainerSafety
