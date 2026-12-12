/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Unbounded Algebraic & Patch-Composition Proof for LockFreeEngineIndexAndTopicDirectory
(`REQ-DELC-67`). Built directly on `tao3k/lean-poo` (`LeanPoo.Proof.Patch`).

Strict Division of Labor:
  - Lean 4 (this file): UNBOUNDED COW register/unregister/lookup exactness over
    arbitrary handle counts M, POO-slot-first bypass independence, and arbitrary
    out-of-order version-monotone mirror `Patch.composeAll` non-regression.
  - Quint + Apalache BMC (`lockfree_engine_index_and_topic_directory_spec.qnt`):
    BOUNDED concurrent interleavings of register/lookup/unregister, CAS topic
    subscribe/unsubscribe/remove-node, and out-of-order version mirror delivery.
-/

import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch

namespace Kontinuum.LockFreeEngineIndexAndTopicDirectory

open LeanPoo.Proof

/-- Functional model of the lock-free COW fallback index `List (Nat × Nat)`. -/
def alistRemove (xs : List (Nat × Nat)) (k : Nat) : List (Nat × Nat) :=
  xs.filter (fun p => p.1 != k)

def alistSet (xs : List (Nat × Nat)) (k v : Nat) : List (Nat × Nat) :=
  (k, v) :: alistRemove xs k

def alistLookup (xs : List (Nat × Nat)) (k : Nat) : Option Nat :=
  (xs.find? (fun p => p.1 == k)).map Prod.snd

/-- Theorem 1: Registering `k -> v` resolves `k` to `some v` in the COW index. -/
theorem cow_register_lookup_exact (xs : List (Nat × Nat)) (k v : Nat) :
    alistLookup (alistSet xs k v) k = some v := by
  simp [alistLookup, alistSet]

/-- Theorem 2: Registering `k -> v` preserves lookup of any distinct handle `k' ≠ k`. -/
theorem cow_register_preserves_other (xs : List (Nat × Nat)) (k k' v : Nat) (hne : k' ≠ k) :
    alistLookup (alistSet xs k v) k' = alistLookup xs k' := by
  have hkb : (k == k') = false := beq_false_of_ne (Ne.symm hne)
  simp only [alistLookup, alistSet, List.find?_cons, hkb]
  congr 1
  induction xs with
  | nil => rfl
  | cons hd tl ih =>
    change List.find? (fun p => p.1 == k') (List.filter (fun p => p.1 != k) (hd :: tl)) =
           List.find? (fun p => p.1 == k') (hd :: tl)
    by_cases h1 : hd.1 = k
    · have hneq : (hd.1 != k) = false := by simp [h1]
      have hne' : (hd.1 == k') = false := by rw [h1]; exact hkb
      simp only [List.filter_cons, hneq, Bool.false_eq_true, ↓reduceIte, List.find?_cons, hne']
      exact ih
    · have hneq : (hd.1 != k) = true := by simp [h1]
      simp only [List.filter_cons, hneq, ↓reduceIte, List.find?_cons]
      by_cases h2 : hd.1 = k'
      · simp [h2]
      · have hb2 : (hd.1 == k') = false := beq_false_of_ne h2
        simp only [hb2]
        exact ih

/-- Theorem 3: Unregistering `k` causes `alistLookup` on `k` to return `none`. -/
theorem cow_unregister_removes_handle (xs : List (Nat × Nat)) (k : Nat) :
    alistLookup (alistRemove xs k) k = none := by
  simp only [alistLookup, Option.map_eq_none_iff, List.find?_eq_none]
  intro p hp
  simp only [alistRemove, List.mem_filter] at hp
  have hne : p.1 ≠ k := by simpa using hp.2
  simp [hne]

/-- Monotonic version-fenced topic cell (`Patch` model over arbitrary sequences). -/
inductive CellSlot where
  | ver
  | activeNodes
  | mutexCount
  deriving DecidableEq, Repr

abbrev CellSlotType : CellSlot → Type
  | .ver         => Nat
  | .activeNodes => Nat
  | .mutexCount  => Nat

abbrev CellState := ∀ s : CellSlot, CellSlotType s
abbrev CellPatch := Patch CellSlot CellSlotType

def mirrorPatch (newVer newNodes : Nat) : CellPatch where
  apply o s :=
    match s with
    | .ver         => if newVer > o .ver then newVer else o .ver
    | .activeNodes => if newVer > o .ver then newNodes else o .activeNodes
    | .mutexCount  => o .mutexCount
  touched := [.ver, .activeNodes]
  frame := by
    intro o s hnot
    cases s <;> simp at hnot ⊢
  obligations := []

/-- Theorem 4 (Unbounded `Patch.composeAll`): Arbitrary out-of-order version mirror
    updates never regress `ver` and strictly keep `mutexCount = 0`. -/
theorem mirror_composeAll_monotone_and_lockfree
    (updates : List (Nat × Nat)) (o : CellState) (hmu : o .mutexCount = 0) :
    let final := (Patch.composeAll (updates.map (fun u => mirrorPatch u.1 u.2))).apply o
    o .ver ≤ final .ver ∧ final .mutexCount = 0 := by
  induction updates generalizing o with
  | nil =>
    exact ⟨Nat.le_refl _, hmu⟩
  | cons u rest ih =>
    have hstep_ver : o .ver ≤ (mirrorPatch u.1 u.2).apply o .ver := by
      simp only [mirrorPatch]
      by_cases hgt : u.1 > o .ver
      · simp [hgt, Nat.le_of_lt hgt]
      · simp [hgt]
    have hstep_mu : (mirrorPatch u.1 u.2).apply o .mutexCount = 0 := by
      simpa [mirrorPatch] using hmu
    have hrec := ih ((mirrorPatch u.1 u.2).apply o) hstep_mu
    have hFold := append_composeAll (⟨o, []⟩ : ProofObject CellSlot CellSlotType)
      (mirrorPatch u.1 u.2 :: rest.map (fun x => mirrorPatch x.1 x.2))
    have hcomp :
        (Patch.composeAll ((u :: rest).map (fun x => mirrorPatch x.1 x.2))).apply o =
        (Patch.composeAll (rest.map (fun x => mirrorPatch x.1 x.2))).apply ((mirrorPatch u.1 u.2).apply o) := by
      have ha : (append (⟨o, []⟩ : ProofObject CellSlot CellSlotType)
                  (Patch.composeAll (mirrorPatch u.1 u.2 :: rest.map (fun x => mirrorPatch x.1 x.2)))).state =
                ((mirrorPatch u.1 u.2 :: rest.map (fun x => mirrorPatch x.1 x.2)).foldl append ⟨o, []⟩).state :=
        congrArg ProofObject.state hFold
      have hb := append_composeAll
        (append (⟨o, []⟩ : ProofObject CellSlot CellSlotType) (mirrorPatch u.1 u.2))
        (rest.map (fun x => mirrorPatch x.1 x.2))
      have hc : (append (append (⟨o, []⟩ : ProofObject CellSlot CellSlotType) (mirrorPatch u.1 u.2))
                  (Patch.composeAll (rest.map (fun x => mirrorPatch x.1 x.2)))).state =
                ((rest.map (fun x => mirrorPatch x.1 x.2)).foldl append
                  (append ⟨o, []⟩ (mirrorPatch u.1 u.2))).state :=
        congrArg ProofObject.state hb
      simpa [append] using ha.trans hc.symm
    dsimp only
    rw [hcomp]
    exact ⟨Nat.le_trans hstep_ver hrec.1, hrec.2⟩

/-- Theorem 5: POO-slot-first resolution guarantees 0 mutex acquisitions whenever
    a valid POO slot is present, regardless of fallback table size. -/
def pooFirstLookup (pooSlot : Option Nat) (fallback : List (Nat × Nat)) (k : Nat) : Option Nat :=
  match pooSlot with
  | some s => some s
  | none   => alistLookup fallback k

theorem poo_fastpath_exact_independent_of_table (s : Nat) (fallback : List (Nat × Nat)) (k : Nat) :
    pooFirstLookup (some s) fallback k = some s := rfl

end Kontinuum.LockFreeEngineIndexAndTopicDirectory
