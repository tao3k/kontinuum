-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace RankHistory

/-- The absent document has zero contribution. In a complete term projection,
equality includes every possible public document ID, including new IDs. -/
theorem sameSum {α : Type} (q : List α) (before after : α → Nat)
    (bound : ∀ t ∈ q, before t = after t) :
    (q.map before).sum = (q.map after).sum := by
  induction q with
  | nil => rfl
  | cons t rest ih =>
    simp only [List.map_cons,List.sum_cons]
    rw [bound t (by simp), ih (fun x hx => bound x (by simp [hx]))]

/-- With a positive last winner, unchanged totalized scores imply every
winner is still visible and every newly visible outsider strictly loses.
With a zero floor the caller must instead bind the whole eligible ID set. -/
theorem positiveFrontier (was now : Nat → Prop) (old fresh : Nat → Nat)
    (same : ∀ p, old p = fresh p)
    (absentOld : ∀ p, ¬ was p → old p = 0)
    (absentNew : ∀ p, ¬ now p → fresh p = 0)
    (winner : Nat) (positive : 0 < old winner) :
    now winner ∧ ∀ p, ¬ was p → fresh p < fresh winner := by
  constructor
  · apply Classical.byContradiction
    intro h
    have z := absentNew winner h
    have e := same winner
    omega
  · intro p h
    have z := absentOld p h
    have e := same p
    have ew := same winner
    omega

/-- A complete writer inventory for one key, ending at a demand cut. A
message can be an edit to another key (none), a tombstone, or a new blob.
Appending events after a read crosses a different observation boundary. -/
def collapse {α : Type} (writes : List (Option α)) : Option α :=
  writes.foldl (fun acc w => w.or acc) none

theorem replayCut {α : Type} (writes : List (Option α)) (initial : α) :
    writes.foldl (fun acc w => w.getD acc) initial = (collapse writes).getD initial := by
  suffices h : ∀ old : Option α,
      writes.foldl (fun acc w => w.getD acc) (old.getD initial) =
      (writes.foldl (fun acc w => w.or acc) old).getD initial by
    exact h none
  induction writes with
  | nil => simp
  | cons a rest ih =>
    intro old
    cases a with
    | none => exact ih old
    | some x => exact ih (some x)

/-- Count removal uses multiplicity. Reordering retained patches leaves
the histogram unchanged. This identity applies to each clipped impact bin. -/
theorem replaceBins (retired kept added : List Nat) (bin : Nat) :
    (retired ++ kept).count bin + added.count bin - retired.count bin =
    (kept ++ added).count bin := by
  simp [List.count_append]
  omega

/-- Reconstruct one score column using the low bit of a sum and its carry. -/
theorem sumBit (a b : Bool) :
    a.toNat + b.toNat = (xor a b).toNat + 2 * (a && b).toNat := by
  cases a <;> cases b <;> decide

/-- On a tied higher-bit prefix every member of the one-bit partition
beats the zero-bit partition regardless of its lower bits. -/
theorem partitionDominance (base scale highRest lowRest : Nat)
    (lowRange : lowRest < scale) :
    base + lowRest < base + scale + highRest := by omega

-- A membership edit with no positive impact can change a zero-score tie.
example : min (9 : Nat) 8 ≠ min 9 1 := by decide
-- One of two winning patches can disappear without lowering the maximum.
example : ([7,7,3] : List Nat).count 7 - 1 = 1 ∧ ([7,3] : List Nat).count 7 - 1 = 0 := by decide
-- Coalescing through a read can hide the value the reader was entitled to.
example : (collapse [some 2]).getD 0 ≠ (collapse [some 2,some 3]).getD 0 := by decide

/-- Once a nonpreemptive speculative compilation has actually started, a
reader arriving later can be delayed by at most that job's remaining work.
A prior queue or another device owner requires separate accounting. -/
theorem isolatedTimerWait (started work arrival : Nat) (began : started ≤ arrival) :
    started + work - arrival ≤ work ∧
    (started + work ≤ arrival → started + work - arrival = 0) := by omega

/-! ## Code-Bound Platform Catalog Port Geometry & Det-Flag Safety
    (`std/contracts/platform-catalog-port-capability.ss`) -/

private def platformCatalogGuardOk (kvDim kvDtype fmtKind : Nat) (detFlag : Int) : Bool :=
  decide (32 ≤ kvDim ∧ kvDim % 32 = 0 ∧ kvDtype ≤ 15 ∧ fmtKind ≤ 2 ∧
          (-1 : Int) ≤ detFlag ∧ detFlag ≤ 1)

theorem platformCatalogGuardFailClosed
    (kvDim kvDtype fmtKind : Nat) (detFlag : Int) :
    platformCatalogGuardOk kvDim kvDtype fmtKind detFlag = true ↔
      (32 ≤ kvDim ∧ kvDim % 32 = 0 ∧ kvDtype ≤ 15 ∧ fmtKind ≤ 2 ∧
       (-1 : Int) ≤ detFlag ∧ detFlag ≤ 1) := by
  simp [platformCatalogGuardOk, decide_eq_true_eq]

private def buggyCatalogStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (0, 1, false) => [("queryCatalogGeometry", (6, 2, false))]
  | (6, 2, false) => [("buggy_invalid_dtype_or_rogue_det_flag", (99, 9, true))]
  | _ => []

private def buggyCatalogSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 1, false))
    [(0, 1, false), (6, 2, false), (99, 9, true)]
    buggyCatalogStep

theorem backwardSearchRefutesCatalogBypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyCatalogSys [(99, 9, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (0, 1, false)
          , steps := [("queryCatalogGeometry", (6, 2, false)),
                      ("buggy_invalid_dtype_or_rogue_det_flag", (99, 9, true))] },
          by native_decide, rfl⟩

private def fixedCatalogStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (0, 1, false) => [("queryCatalogGeometry", (6, 2, false))]
  | (6, 2, false) => [("queryCatalogGeometry", (1, 1, false))]
  | _ => []

private def fixedCatalogSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 1, false))
    [(0, 1, false), (6, 2, false), (1, 1, false), (99, 9, true)]
    fixedCatalogStep

theorem backwardSearchProvesCatalogBypassUnreachable :
    (LeanPoo.Verification.backwardSearch fixedCatalogSys [(99, 9, true)] 6 32).isRefuted = false :=
  rfl

#guard platformCatalogGuardOk 128 6 2 1 == true
#guard platformCatalogGuardOk 128 99 9 7 == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: platformCatalogPortGeometryAndDetSafetyEntry
  proves: [
    partitionDominance,
    isolatedTimerWait,
    platformCatalogGuardFailClosed,
    backwardSearchRefutesCatalogBypass,
    backwardSearchProvesCatalogBypassUnreachable
  ]

end RankHistory
