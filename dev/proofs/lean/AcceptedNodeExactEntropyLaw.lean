/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Accepted-Node-Exact Silicon Entropy & Logit-Margin
  Reduction (`AcceptedNodeExactEntropyLaw.lean`).
-/

namespace AcceptedNodeExactEntropyLaw

/-- Exact maximum entropy across an explicit list of accepted tree node indices. -/
def acceptedMaxEntropy (entRow : Nat → Nat) (accNodes : List Nat) : Nat :=
  accNodes.foldl (fun mx idx => max mx (entRow idx)) 0

/-- Exact minimum logit margin across an explicit list of accepted tree node indices. -/
def acceptedMinMargin (mrgRow : Nat → Nat) (accNodes : List Nat) (initMax : Nat) : Nat :=
  accNodes.foldl (fun mn idx => min mn (mrgRow idx)) initMax

/-- Baseline contiguous `[0 .. n-1]` entropy reduction that includes rejected tree forks. -/
def contiguousMaxEntropy (entRow : Nat → Nat) (n : Nat) : Nat :=
  (List.range n).foldl (fun mx idx => max mx (entRow idx)) 0

theorem accepted_entropy_invariant_to_rejected_fork
    (entA entB : Nat → Nat) (accNodes : List Nat)
    (hEq : ∀ i ∈ accNodes, entA i = entB i) :
    acceptedMaxEntropy entA accNodes = acceptedMaxEntropy entB accNodes := by
  unfold acceptedMaxEntropy
  have hgen : ∀ (xs : List Nat) (init : Nat),
      (∀ i ∈ xs, entA i = entB i) →
      xs.foldl (fun mx idx => max mx (entA idx)) init =
      xs.foldl (fun mx idx => max mx (entB idx)) init := by
    intro xs
    induction xs with
    | nil => intro init _; rfl
    | cons x tl ih =>
      intro init h
      simp only [List.foldl_cons]
      have hx : entA x = entB x := h x (by simp)
      rw [hx]
      apply ih
      intro i hi
      exact h i (by simp [hi])
  exact hgen accNodes 0 hEq

theorem accepted_margin_invariant_to_rejected_fork
    (mrgA mrgB : Nat → Nat) (accNodes : List Nat) (initMax : Nat)
    (hEq : ∀ i ∈ accNodes, mrgA i = mrgB i) :
    acceptedMinMargin mrgA accNodes initMax = acceptedMinMargin mrgB accNodes initMax := by
  unfold acceptedMinMargin
  have hgen : ∀ (xs : List Nat) (init : Nat),
      (∀ i ∈ xs, mrgA i = mrgB i) →
      xs.foldl (fun mn idx => min mn (mrgA idx)) init =
      xs.foldl (fun mn idx => min mn (mrgB idx)) init := by
    intro xs
    induction xs with
    | nil => intro init _; rfl
    | cons x tl ih =>
      intro init h
      simp only [List.foldl_cons]
      have hx : mrgA x = mrgB x := h x (by simp)
      rw [hx]
      apply ih
      intro i hi
      exact h i (by simp [hi])
  exact hgen accNodes initMax hEq

theorem accepted_entropy_bounded_by_accepted_rows
    (entRow : Nat → Nat) (accNodes : List Nat) (cap : Nat)
    (hCap : ∀ i ∈ accNodes, entRow i <= cap) :
    acceptedMaxEntropy entRow accNodes <= cap := by
  unfold acceptedMaxEntropy
  have hgen : ∀ (xs : List Nat) (init : Nat),
      init <= cap →
      (∀ i ∈ xs, entRow i <= cap) →
      xs.foldl (fun mx idx => max mx (entRow idx)) init <= cap := by
    intro xs
    induction xs with
    | nil => intro init hi _; exact hi
    | cons x tl ih =>
      intro init hi h
      simp only [List.foldl_cons]
      have hx : entRow x <= cap := h x (by simp)
      apply ih
      · omega
      · intro i hmem; exact h i (by simp [hmem])
  exact hgen accNodes 0 (Nat.zero_le cap) hCap

theorem rejected_fork_at_idx2_pollutes_contiguous_not_accepted :
    let entRow : Nat → Nat := fun i => if i == 2 then 16000 else 500
    let accNodes : List Nat := [0, 1, 3, 4]
    acceptedMaxEntropy entRow accNodes = 500 ∧
    contiguousMaxEntropy entRow 4 = 16000 := by
  decide

end AcceptedNodeExactEntropyLaw
