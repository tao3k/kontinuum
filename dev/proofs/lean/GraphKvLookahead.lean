-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.GraphKvLookahead

/-- Need contains only missing authorized immutable physical page incarnations.
    A world supplies the actual model-native mask and continuation observations. -/
def common {W P : Type} (possible : W → Prop) (need : W → P → Prop) (p : P) :=
  ∀ w, possible w → need w p

theorem largest_safe_prefetch {W P : Type} (possible : W → Prop)
    (need : W → P → Prop) (early : P → Prop) :
    (∀ w, possible w → ∀ p, early p → need w p) ↔
    (∀ p, early p → common possible need p) := by
  constructor
  · exact fun h p ep w hw => h w hw p ep
  · exact fun h w hw p ep => h p ep w hw

/-- Equal-size pages, one transfer lane, and one reveal before one deadline.
    Any subset of the common set is fetchable and remains resident. The
    largest scenario has peak missing pages. Slot counts are for completed I/O. -/
theorem deadline_iff (shared peak before after : Nat) :
    (∃ early : Nat, early ≤ shared ∧ early ≤ before ∧ peak ≤ early+after) ↔
    peak ≤ min shared before + after := by
  constructor
  · rintro ⟨e,h,k,l⟩
    omega
  · exact fun h => ⟨min shared before, Nat.min_le_left _ _, Nat.min_le_right _ _, h⟩

/-- Transparent numerical reuse reads the authoritative ordered sequence.
    Page placement/deduplication may change the location of reads. -/
theorem ordered_reads {P V S : Type} (order : List P) (localRead reference : P → V)
    (step : S → V → S) (s : S) (exact : ∀ p ∈ order, localRead p = reference p) :
    order.foldl (fun a p => step a (localRead p)) s =
      order.foldl (fun a p => step a (reference p)) s := by
  induction order generalizing s with
  | nil => rfl
  | cons p ps ih =>
    simp only [List.foldl_cons]
    rw [exact p (by simp)]
    exact ih _ (fun q h => exact q (by simp [h]))

theorem empty_world {W P : Type} (possible : W → Prop) (need : W → P → Prop)
    (w : W) (live : possible w) (skip : ∀ p, ¬ need w p) :
    ∀ p, ¬ common possible need p := fun p h => skip p (h w live)

theorem witness :
    4 ≤ min 2 2 + 2 ∧ ¬ (4 ≤ min 0 2 + 2) ∧ ¬ (4 ≤ min 2 1 + 2) := by decide

#print axioms largest_safe_prefetch
#print axioms deadline_iff
#print axioms ordered_reads
#print axioms empty_world
#print axioms witness

/-! ## Code-Bound Program IR Budget, Rollback & Verifier Safety
    (`compiler/program-ir/core.ss`) -/

private def programIrGuardOk
    (maxToks maxBranches maxRewinds : Nat)
    (usedToks usedRewinds savedPrefixBlocks : Int) : Bool :=
  decide (1 ≤ maxToks ∧ maxToks ≤ 4096 ∧
          1 ≤ maxBranches ∧ maxBranches ≤ 16 ∧
          maxRewinds ≤ 8 ∧
          0 ≤ usedToks ∧ usedToks ≤ maxToks ∧
          0 ≤ usedRewinds ∧ usedRewinds ≤ maxRewinds ∧
          0 ≤ savedPrefixBlocks)

theorem programIrGuardFailClosed
    (maxToks maxBranches maxRewinds : Nat)
    (usedToks usedRewinds savedPrefixBlocks : Int) :
    programIrGuardOk maxToks maxBranches maxRewinds usedToks usedRewinds savedPrefixBlocks = true ↔
      (1 ≤ maxToks ∧ maxToks ≤ 4096 ∧
       1 ≤ maxBranches ∧ maxBranches ≤ 16 ∧
       maxRewinds ≤ 8 ∧
       0 ≤ usedToks ∧ usedToks ≤ maxToks ∧
       0 ≤ usedRewinds ∧ usedRewinds ≤ maxRewinds ∧
       0 ≤ savedPrefixBlocks) := by
  simp [programIrGuardOk, decide_eq_true_eq]

private def buggyProgramIrStep :
    (Int × Int × Bool) → List (String × (Int × Int × Bool))
  | (0, 0, false) => [("admitStepAndRollback", (16, 1, false))]
  | (16, 1, false) => [("buggy_rlvr_eval_or_neg_budget", (-1, -1, true))]
  | _ => []

private def buggyProgramIrSys :
    LeanPoo.Verification.BackwardSystem (Int × Int × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 0, false))
    [(0, 0, false), (16, 1, false), (-1, -1, true)]
    buggyProgramIrStep

theorem backwardSearchRefutesProgramIrBypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyProgramIrSys [(-1, -1, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (0, 0, false)
          , steps := [("admitStepAndRollback", (16, 1, false)),
                      ("buggy_rlvr_eval_or_neg_budget", (-1, -1, true))] },
          by native_decide, rfl⟩

private def fixedProgramIrStep :
    (Int × Int × Bool) → List (String × (Int × Int × Bool))
  | (0, 0, false) => [("admitStepAndRollback", (16, 1, false))]
  | (16, 1, false) => [("admitStepAndRollback", (48, 2, false))]
  | _ => []

private def fixedProgramIrSys :
    LeanPoo.Verification.BackwardSystem (Int × Int × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 0, false))
    [(0, 0, false), (16, 1, false), (48, 2, false), (-1, -1, true)]
    fixedProgramIrStep

theorem backwardSearchProvesProgramIrBypassUnreachable :
    (LeanPoo.Verification.backwardSearch fixedProgramIrSys [(-1, -1, true)] 6 32).isRefuted = false :=
  rfl

#guard programIrGuardOk 256 4 2 16 1 6 == true
#guard programIrGuardOk 256 4 2 (-1) (-1) (-3) == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: programIrBudgetRollbackAndVerifierSafetyEntry
  proves: [
    deadline_iff,
    witness,
    programIrGuardFailClosed,
    backwardSearchRefutesProgramIrBypass,
    backwardSearchProvesProgramIrBypassUnreachable
  ]

end Kontinuum.GraphKvLookahead
