-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import FiniteChoice
import GraphKvSlotEdit

namespace Kontinuum.GraphKvDonorChoice
open Ascent.FiniteChoice GraphKvSlotEdit

private def rule (ids : List Nat) : Rule := ⟨[], .closed 0 ids⟩
private def picked (id : Nat) := assign (fun _ => none) 0 id

/-- Every listed donor, including cold, gives a reachable saturated
one-attribute model of ASCENT's ground finite-choice semantics. Conversely
that semantics forbids selecting an unlisted donor. -/
theorem choice_iff (ids : List Nat) (id : Nat) :
    solution [rule ids] (picked id) ↔ id ∈ ids := by
  have enabledRule (db : Database) : enabled db (rule ids) := by simp [enabled, rule]
  have headIff : saturatesHead (picked id) (rule ids).head ↔ id ∈ ids := by
    simp [rule, closed_saturated_iff, picked, assign]
  constructor
  · intro h
    exact headIff.mp (h.2 _ (by simp) (enabledRule _))
  · intro member
    constructor
    · apply Reachable.step (rule := rule ids) Reachable.empty (by simp) (enabledRule _)
      apply List.mem_flatMap.mpr
      exact ⟨id, member, by simp [choose, picked]⟩
    · intro r hr _
      simp only [List.mem_singleton] at hr
      exact hr ▸ headIff.mpr member

theorem sibling_retirement (id : Nat) :
    solution [rule (donorIds 51 0)] (picked id) ↔ id = 0 ∨ id = 1 := by
  rw [choice_iff]
  simp [donorIds]

end Kontinuum.GraphKvDonorChoice
