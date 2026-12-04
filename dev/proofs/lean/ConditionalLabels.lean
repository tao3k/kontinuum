-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace ConditionalLabels

/-- The vertices are the union of requested IDs. An edge means co-membership
in an authorized panel. Integers also model dyadic logits at a common scale. -/
inductive Reach {α : Type} (E : α → α → Prop) : α → α → Prop where
  | refl (i) : Reach E i i
  | step {i j k} : Reach E i j → (E j k ∨ E k j) → Reach E i k

def contrast (z : α → Int) (i j : α) := z i - z j

theorem sameObservations {α : Type} (E : α → α → Prop) (a b : α → Int) :
    (∀ i j, E i j → contrast a i j = contrast b i j) ↔
    (∀ i j, Reach E i j → a i - b i = a j - b j) := by
  constructor
  · intro h i j p
    induction p with
    | refl => rfl
    | @step j k _ e ih =>
      rcases e with e | e
      · have t := h j k e
        unfold contrast at t
        omega
      · have t := h k j e
        unfold contrast at t
        omega
  · intro h i j e
    have t := h i j (.step (.refl i) (.inl e))
    unfold contrast
    omega

/-- Any anchor in each component works, including one outside a particular
panel. The anchored differences suffice even for unlisted within-component pairs. -/
theorem reconstruct (z : α → Int) (anchor : α → α) (i j : α)
    (same : anchor i = anchor j) :
    contrast z i j = contrast z i (anchor i) - contrast z j (anchor j) := by
  simp only [contrast, same]
  omega

theorem anchorsIff {α : Type} (E : α → α → Prop) (a b : α → Int) (anchor : α → α)
    (covers : ∀ i, Reach E i (anchor i))
    (consistent : ∀ i j, E i j → anchor i = anchor j) :
    (∀ i j, E i j → contrast a i j = contrast b i j) ↔
    (∀ i, contrast a i (anchor i) = contrast b i (anchor i)) := by
  constructor
  · intro h i
    have t := (sameObservations E a b).mp h i (anchor i) (covers i)
    unfold contrast
    omega
  · intro h i j e
    rw [reconstruct a anchor i j (consistent i j e),
        reconstruct b anchor i j (consistent i j e), h i, h j]

/-- Assign arbitrary independent values to all non-anchor coordinates. With
one fixed anchor per component the integer quotient has U-C free coordinates.
This statement puts no bit bound on encodings of tuples of integers. -/
theorem realize (anchor : α → α) (fixed : ∀ i, anchor (anchor i) = anchor i)
    (v : α → Int) (zeroAtRoot : ∀ i, anchor i = i → v i = 0) :
    ∃ z : α → Int, ∀ i, contrast z i (anchor i) = v i := by
  exact ⟨v, fun i => by simp [contrast, zeroAtRoot (anchor i) (fixed i)]⟩

/-- Independent shifts preserve each of two panels but change a bridge. -/
private def shifted (i : Nat) : Int := if i < 2 then 0 else 6
example : contrast shifted 0 1 = 0 ∧ contrast shifted 2 3 = 0 ∧
    contrast shifted 1 2 ≠ 0 := by decide

/-- A factorization test over the actual reachable producer states. The decoder
only takes attainable summaries. This also applies to an opaque nonlinear head. -/
theorem factorsOnImage (keep : α → β) (observe : α → γ) :
    (∀ x y, keep x = keep y → observe x = observe y) ↔
    ∃ decode : {b : β // ∃ x, keep x = b} → γ,
      ∀ x, decode ⟨keep x, x, rfl⟩ = observe x := by
  classical
  constructor
  · intro h
    refine ⟨fun b => observe (Classical.choose b.property), ?_⟩
    intro x
    exact h _ x (Classical.choose_spec (show ∃ y, keep y = keep x from ⟨x, rfl⟩))
  · rintro ⟨decode, ok⟩ x y h
    have eq : (⟨keep x, x, rfl⟩ : {b : β // ∃ z, keep z = b}) = ⟨keep y, y, rfl⟩ :=
      Subtype.ext h
    exact (ok x).symm.trans ((congrArg decode eq).trans (ok y))

/-- For a linear producer and a linear retained statistic it suffices and is
necessary to test the null space. This uses an abstract difference operation
and its preservation by both maps; it does not assume floating-point linearity. -/
theorem kernelTest (delta : α → α → α) (origin : α)
    (keep : α → ι → Int) (observe : α → κ → Int)
    (zeroK : ∀ i, keep origin i = 0) (zeroO : ∀ j, observe origin j = 0)
    (subK : ∀ x y i, keep (delta x y) i = keep x i - keep y i)
    (subO : ∀ x y j, observe (delta x y) j = observe x j - observe y j) :
    (∀ x y, keep x = keep y → observe x = observe y) ↔
    (∀ x, (∀ i, keep x i = 0) → ∀ j, observe x j = 0) := by
  constructor
  · intro h x k j
    have hk : keep x = keep origin := funext fun i => (k i).trans (zeroK i).symm
    exact (congrFun (h x origin hk) j).trans (zeroO j)
  · intro h x y k
    funext j
    have hz := h (delta x y) (fun i => by rw [subK, k, Int.sub_self]) j
    rw [subO] at hz
    omega

end ConditionalLabels
