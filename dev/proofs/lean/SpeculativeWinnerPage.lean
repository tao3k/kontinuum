-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import SpeculativeTreePages

namespace Kontinuum.SpeculativeWinnerPage
open SpeculativeTreePages

/-- One encoded K/V word coordinate across positions. Each layer, KV head
    and component has the same transfer law. Sources remain pinned. -/
structure Buffers (V : Type) where
  parent : Nat → V
  trunk : Nat → V
  side : Nat → V

def overlay (b : Buffers V) (start fork : Nat) (right : Bool) (i : Nat) :=
  if i < start then b.parent i else if right && decide (i = fork) then b.side i else b.trunk i

def base (w start : Nat) := start - start%w

def copyPositions (w start common kept : Nat) (right : Bool) : List Nat :=
  if kept = 0 then [] else
    (List.range (start%w)).map (base w start + ·) ++
      (if right && decide (common < kept) && decide ((start+common)%w ≠ 0) then [start+common] else [])

def copySource (b : Buffers V) (start i : Nat) := if i < start then b.parent i else b.side i

def prepared (b : Buffers V) (w start common kept : Nat) (right : Bool) :=
  scatter b.trunk ((copyPositions w start common kept right).map fun i => (i,copySource b start i))

private theorem copy_at (b : Buffers V) (xs : List Nat) (start i : Nat) :
    scatter b.trunk (xs.map fun j => (j,copySource b start j)) i =
    (if i ∈ xs then copySource b start i else b.trunk i) := by
  apply read_scatter
  · intro e he eq
    obtain ⟨j,hj,rfl⟩ := List.mem_map.mp he
    change j = i at eq
    subst j
    simp [hj]
  · by_cases h : i ∈ xs
    · left; simpa only [h, ↓reduceIte] using (List.mem_map.mpr ⟨i,h,rfl⟩ : (i, copySource b start i) ∈ xs.map (fun j => (j,copySource b start j)))
    · right; simp [h]

private theorem resident (w start i : Nat) :
    i ∈ (List.range (start%w)).map (base w start + ·) ↔ base w start ≤ i ∧ i < start := by
  have rem := Nat.mod_le start w
  unfold base
  simp only [List.mem_map,List.mem_range]
  constructor
  · rintro ⟨j,lt,rfl⟩; omega
  · rintro ⟨lo,hi⟩; exact ⟨i-(start-start%w),by omega,by omega⟩

/-- Ordinary pages below the touched interval stay resident. An aligned
    winning side page can replace its whole block by handle. The committed
    cursor bounds reads, including when review accepts a shorter cut. -/
def ordinary (b : Buffers V) (w start common kept : Nat) (right : Bool) (i : Nat) :=
  if kept = 0 ∨ i < base w start then b.parent i else
  if right && decide (common < kept) && decide ((start+common)%w = 0) &&
       decide (i/w = (start+common)/w) then b.side i else prepared b w start common kept right i

theorem published_view (b : Buffers V) (w start common kept i : Nat) (right : Bool)
    (_width : 0 < w) (accepted : kept ≤ common+1) (visible : i < start+kept) :
    ordinary b w start common kept right i = overlay b start (start+common) right i := by
  have baseBound : base w start ≤ start := Nat.sub_le ..
  have aligned (block : i/w = (start+common)/w) (zero : (start+common)%w = 0) :
      start+common ≤ i := by
    have a := Nat.mod_add_div i w
    have f := Nat.mod_add_div (start+common) w
    rw [block] at a
    rw [zero] at f
    omega
  simp only [ordinary,prepared,copy_at,copyPositions,overlay]
  by_cases empty : kept = 0
  · subst kept; simp_all
  by_cases before : i < base w start
  · have prior : i < start := by omega
    simp [before,prior]
  by_cases prior : i < start
  · have mem := (resident w start i).mpr ⟨by omega,prior⟩
    have distinct : i ≠ start+common := by omega
    have noFlip : ¬ ((start+common)%w = 0 ∧ i/w = (start+common)/w) := by
      rintro ⟨z,k⟩; have := aligned k z; omega
    cases right <;> simp_all [copySource] <;> grind
  · have miss : i ∉ (List.range (start%w)).map (base w start + ·) := fun h => prior ((resident ..).mp h).2
    by_cases last : i = start+common
    · subst i
      have full : common < kept := by omega
      cases right <;> by_cases zero : (start+common)%w = 0 <;> simp_all [copySource] <;> grind
    · have noFlip : ¬ ((start+common)%w = 0 ∧ i/w = (start+common)/w) := by
        rintro ⟨z,k⟩; have := aligned k z; omega
      cases right <;> simp_all [copySource] <;> grind

theorem winner_cost (w start common kept : Nat) (right : Bool) :
    (copyPositions w start common kept right).length =
      if kept = 0 then 0 else start%w +
        (if right && decide (common < kept) && decide ((start+common)%w ≠ 0) then 1 else 0) := by
  unfold copyPositions
  split <;> simp_all <;> split <;> simp

/-- Live resident payload initialization in a fresh canonical tail, plus
    the duplicate resident prefix and duplicated common projections in the
    fork block of the two ordinary pre-filled leaf views. -/
def eager (w start common : Nat) :=
  start%w + (if start/w = (start+common)/w then start%w else 0) + necessary w start common

theorem eager_cost (w start common : Nat) (hw : 0 < w) :
    eager w start common = start%w + (start+common)%w := by
  rw [eager,exact_count w start common hw]
  by_cases same : start/w = (start+common)/w
  · have a := Nat.mod_add_div start w
    have f := Nat.mod_add_div (start+common) w
    rw [same] at a
    simp [same]; omega
  · have lt : start/w < (start+common)/w := by
      have le : start/w ≤ (start+common)/w := Nat.div_le_div_right (by omega)
      omega
    have after : start < (start+common)/w*w := (Nat.div_lt_iff_lt_mul hw).mp lt
    have f := Nat.mod_add_div (start+common) w
    rw [Nat.mul_comm] at after
    simp [same]; omega

theorem no_more_copy_work (w start common kept : Nat) (hw : 0 < w) (right : Bool) :
    (copyPositions w start common kept right).length ≤ eager w start common := by
  rw [winner_cost,eager_cost _ _ _ hw]
  by_cases z : kept = 0 <;> by_cases edge : (start+common)%w = 0 <;> cases right <;> by_cases full : common < kept <;> simp [z,edge,full] <;> omega

#print axioms published_view
#print axioms eager_cost
#print axioms no_more_copy_work
end Kontinuum.SpeculativeWinnerPage
