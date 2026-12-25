-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace Kontinuum.TreeMaskPlan

/-- The loaded tokenizer and policy classify original IDs. A class may stand
    for multiple spellings only if the transition law is valid on this scope.
    None also covers holes, controls and any out-of-range ID. -/
structure Program (S : Type) where
  classes : List Nat
  classify : Nat → Option Nat
  postings : Nat → List Nat
  edge : S → Nat → Option S
  complete : ∀ id c, classify id = some c → c ∈ classes
  indexed : ∀ c id, id ∈ postings c ↔ classify id = some c

def Program.step (p : Program S) (s : S) (id : Nat) := (p.classify id).bind (p.edge s)

def Program.signature (p : Program S) (s : S) := p.classes.filter fun c => (p.edge s c).isSome

/-- A sparse image of original IDs. sort/dedup also handles duplicate
    postings. The index is already bound to the versioned token domain. -/
def Program.image (p : Program S) (sig : List Nat) :=
  ((sig.flatMap p.postings).eraseDups).mergeSort

theorem image_exact (p : Program S) (s : S) (id : Nat) :
    id ∈ p.image (p.signature s) ↔ (p.step s id).isSome = true := by
  simp only [Program.image,List.mem_mergeSort,List.mem_eraseDups,List.mem_flatMap]
  cases h : p.classify id with
  | none =>
    simp [Program.step,h]
    intro c _ mem
    have := (p.indexed c id).mp mem
    simp [h] at this
  | some k =>
    simp only [Program.step,h,Option.bind_some]
    constructor
    · rintro ⟨c,hs,hm⟩
      have eq := (p.indexed c id).mp hm
      have same := Option.some.inj (h.symm.trans eq)
      subst c
      exact (List.mem_filter.mp hs).2
    · intro yes
      exact ⟨k,List.mem_filter.mpr ⟨p.complete _ _ h,yes⟩,(p.indexed k id).mpr h⟩

theorem shared_bits (p : Program S) (root row : S) (same : p.signature root = p.signature row)
    (id : Nat) : decide (id ∈ p.image (p.signature root)) = (p.step row id).isSome := by
  rw [same]
  cases h : (p.step row id).isSome <;> simp [image_exact,h]

/-- Frozen original row and a mask-only representative for that row. -/
theorem same_selector (p : Program S) (state rep : R → S)
    (qualified : ∀ r, p.signature (rep r) = p.signature (state r))
    (select : R → (Nat → Bool) → V) (r : R) :
    select r (fun id => decide (id ∈ p.image (p.signature (rep r)))) =
      select r (fun id => (p.step (state r) id).isSome) :=
  congrArg (select r) (funext (shared_bits p _ _ (qualified r)))

/-- A directory serving fixed, complete mask images must distinguish any
    pair separated by an original ID. Row-specific predicates at lookup
    would be a different representation and carry their own execution cost. -/
theorem different_image (p : Program S) (slot : S → K) (load : K → Nat → Bool)
    (exactRead : ∀ s id, load (slot s) id = (p.step s id).isSome)
    (a b : S) (id : Nat) (different : (p.step a id).isSome ≠ (p.step b id).isSome) :
    slot a ≠ slot b := by
  intro collision
  apply different
  rw [← exactRead,← exactRead,collision]

namespace Fixture
inductive Cursor | root | fork | near | far | last | tool | done
  deriving DecidableEq, Repr
open Cursor

def classify : Nat → Option Nat
  | 0 => some 0 | 1 | 65 => some 1 | 2 => some 2 | 3 | 130 => some 3
  | 7 => some 7 | _ => none
def edge : Cursor → Nat → Option Cursor
  | .root,1 => some fork | .root,7 => some done
  | .fork,0 => some near | .fork,2 => some far
  | .near,0 | .near,3 => some tool
  | .far,3 => some last | .far,0 => some done
  | .last,1 | .last,7 => some done | _,_ => none

def table : Program Cursor where
  classes := [0,1,2,3,7]
  classify := classify
  postings c := [0,1,2,3,7,65,130].filter fun id => classify id == some c
  edge := edge
  complete id c h := by unfold classify at h; split at h <;> simp_all
  indexed c id := by
    simp only [List.mem_filter,beq_iff_eq,and_iff_right_iff_imp]
    intro eq
    unfold classify at eq
    split at eq <;> simp_all

def atPath (path : List Nat) := path.foldlM table.step root
def paths : List (List Nat) := [[],[1],[1,0],[1,2],[1,2,3]]
def signatures := (paths.filterMap atPath).map table.signature
def misses (jobs warm : List (List Nat)) := jobs.filter fun sig => !warm.contains sig
def builds (share : Bool) (warm : List (List Nat)) :=
  misses (if share then signatures.eraseDups else signatures) warm

theorem cold_lower_bound (slot : Cursor → K) (load : K → Nat → Bool)
    (valid : ∀ q id, load (slot q) id = (table.step q id).isSome) :
    slot root ≠ slot fork ∧ slot root ≠ slot near ∧ slot fork ≠ slot near :=
  ⟨different_image table slot load valid _ _ 1 (by decide),
   different_image table slot load valid _ _ 1 (by decide),
   different_image table slot load valid _ _ 2 (by decide)⟩

example : paths.map atPath = [some root,some fork,some near,some far,some last] := by decide
example : signatures = [[1,7],[0,2],[0,3],[0,3],[1,7]] := by decide
example : (table.step near 130,table.step far 130) = (some tool,some last) := by decide
example : 130 ∈ table.image (table.signature near) ∧ 65 ∈ table.image (table.signature root) ∧
    64 ∉ table.image (table.signature root) := by
  simp only [image_exact]
  decide

end Fixture
#print axioms image_exact
#print axioms same_selector
#print axioms Fixture.cold_lower_bound
end Kontinuum.TreeMaskPlan
