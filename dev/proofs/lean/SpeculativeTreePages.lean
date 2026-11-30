-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import SpeculativeTreeBudget

namespace Kontinuum.SpeculativeTreePages
open SpeculativeTreeBudget

/-- A protected peer consumes its physical positions in the same ticket. -/
theorem cuts_with_peer [DecidableEq T] (cases : List C) (target : C → List T → T)
    (cut : C → Nat) (peer capacity : Nat) :
    (∃ rows : List (List T), rows.length + peer ≤ capacity ∧
      ∀ c ∈ cases, (walk (qualified rows (target c)) (cut c) []).length = cut c) ↔
      (requiredCuts cases target cut).length + peer ≤ capacity := by
  constructor
  · rintro ⟨rows,cap,ok⟩
    have le := (minimum_cut_rows cases target cut rows.length).mp ⟨rows,Nat.le_refl _,ok⟩
    omega
  · intro fit
    obtain ⟨rows,cap,ok⟩ := (minimum_cut_rows cases target cut (requiredCuts cases target cut).length).mpr (Nat.le_refl _)
    exact ⟨rows,by omega,ok⟩

theorem with_peer [DecidableEq T] (worlds : List (List T → T)) (depth peer capacity : Nat) :
    (∃ rows : List (List T), rows.length + peer ≤ capacity ∧
      ∀ o ∈ worlds, (walk (qualified rows o) depth []).length = depth) ↔
      (required worlds depth).length + peer ≤ capacity :=
  cuts_with_peer worlds id (fun _ => depth) peer capacity

#print axioms cuts_with_peer

/-- Each resident page-table entry selects one physical page. Both children
    write the same absolute position; the two destinations must be isolated.
    Count extra stores of already-computed shared rows for a simultaneous
    scatter-before-attention layer with conventional path-local page reads. -/
def extras (splitAt : Nat → Bool) : List Nat → Nat
  | [] => 0
  | pos :: ps => (if splitAt pos then 1 else 0) + extras splitAt ps

private theorem fewer (f g : Nat → Bool) (xs : List Nat) (h : ∀ i, f i = true → g i = true) :
    extras f xs ≤ extras g xs := by
  induction xs with
  | nil => exact Nat.le_refl _
  | cons i xs ih =>
    have hi := h i
    cases hf : f i <;> cases hg : g i <;> simp_all [extras] <;> omega

def shared (start count : Nat) := (List.range count).map (start + ·)
def necessary (width start count : Nat) :=
  extras (fun p => decide (p/width = (start+count)/width)) (shared start count)

private theorem shared_succ (start n : Nat) :
    shared start (n+1) = start :: shared (start+1) n := by
  simp [shared,List.range_succ_eq_map,List.map_map,Function.comp_def,Nat.add_comm,Nat.add_left_comm]

private theorem count_since (cut start n : Nat) :
    extras (fun p => decide (cut ≤ p)) (shared start n) = min n (start+n-cut) := by
  induction n generalizing start with
  | zero => simp [shared,extras]
  | succ n ih =>
    rw [shared_succ,extras,ih]
    by_cases h : cut ≤ start <;> simp [h] <;> omega

private theorem count_congr (f g : Nat → Bool) (xs : List Nat) (h : ∀ p ∈ xs, f p = g p) :
    extras f xs = extras g xs := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
    simp only [extras,h x (by simp),ih (fun p hp => h p (by simp [hp]))]

/-- A constant-time cost for an arbitrary common run followed by two private
    children at the same position. Only the common part of their block fans out. -/
theorem exact_count (w start count : Nat) (positive : 0 < w) :
    necessary w start count = min count ((start+count)%w) := by
  let fork := start+count
  let cut := fork/w*w
  have decomposition : fork%w + cut = fork := by simpa [cut,Nat.mul_comm] using Nat.mod_add_div fork w
  have tally := count_since cut start count
  have changeTest : necessary w start count = extras (fun p => decide (cut ≤ p)) (shared start count) := by
    apply count_congr
    intro p hp
    obtain ⟨i,hi,rfl⟩ := List.mem_map.mp hp
    have top : start+i ≤ fork := by
      have := List.mem_range.mp hi
      dsimp [fork]; omega
    have upper : (start+i)/w ≤ fork/w := Nat.div_le_div_right top
    have test : (start+i)/w = fork/w ↔ cut ≤ start+i := by
      constructor
      · intro eq
        exact (Nat.le_div_iff_mul_le positive).mp (Nat.le_of_eq eq.symm)
      · intro fits
        exact Nat.le_antisymm upper ((Nat.le_div_iff_mul_le positive).mpr fits)
    change decide ((start+i)/w = fork/w) = decide (cut ≤ start+i)
    simp [test]
  rw [changeTest,tally]
  change min count (fork-cut) = min count (fork%w)
  omega

def copies [DecidableEq P] (width : Nat) (l r : Nat → P) :=
  extras (fun p => decide (l (p/width) ≠ r (p/width)))

theorem lower_bound [DecidableEq P] (w start count : Nat) (l r : Nat → P)
    (isolated : l ((start+count)/w) ≠ r ((start+count)/w)) :
    necessary w start count ≤ copies w l r (shared start count) := by
  apply fewer
  intro p h
  simp only [decide_eq_true_eq] at h ⊢
  rwa [h]

/-- Distinct pinned pages may be allocated for the divergent block only.
    Projecting a table entry to its first component recovers its logical
    block, so different blocks cannot alias in this construction. -/
def pages (forkBlock : Nat) (right : Bool) (block : Nat) : Nat × Bool :=
  (block, right && decide (block = forkBlock))

theorem attained (w start count : Nat) :
    let b := (start+count)/w
    pages b false b ≠ pages b true b ∧
    copies w (pages b false) (pages b true) (shared start count) = necessary w start count := by
  dsimp only
  constructor
  · simp [pages]
  · unfold copies necessary
    congr 1
    funext i
    by_cases h : i/w = (start+count)/w <;> simp [pages,h]

def address (w forkBlock : Nat) (right : Bool) (pos : Nat) :=
  (pages forkBlock right (pos/w),pos%w)

theorem alias_iff (w forkBlock : Nat) (_positive : 0 < w) (s t : Bool) (p q : Nat) :
    address w forkBlock s p = address w forkBlock t q ↔
    p = q ∧ (p/w ≠ forkBlock ∨ s = t) := by
  constructor
  · intro eq
    have divEq := congrArg (fun k => k.1.1) eq
    have modEq := congrArg Prod.snd eq
    change p / w = q / w at divEq
    change p % w = q % w at modEq
    have same : p = q := by
      calc p = p%w + w*(p/w) := (Nat.mod_add_div ..).symm
           _ = q%w + w*(q/w) := by rw [divEq,modEq]
           _ = q := Nat.mod_add_div ..
    subst q
    refine ⟨rfl,?_⟩
    by_cases split : p/w = forkBlock
    · exact Or.inr (by simpa [address,pages,split] using eq)
    · exact Or.inl split
  · rintro ⟨rfl,h⟩
    rcases h with diff | rfl <;> simp_all [address,pages]

/-- Read from an actual sequence of writes in any physical issue order.
    Resident slots either retain their old value or are initialized with it.
    New slots require a producer of the reference word. -/
def scatter [DecidableEq A] (mem : A → V) : List (A × V) → A → V
  | [],a => mem a
  | (dest,word) :: ws,a => scatter (fun k => if k=dest then word else mem k) ws a

theorem read_scatter [DecidableEq A] (ws : List (A × V)) (mem : A → V) (a : A) (value : V)
    (coherent : ∀ write ∈ ws, write.1 = a → write.2 = value)
    (available : (a,value) ∈ ws ∨ mem a = value) : scatter mem ws a = value := by
  induction ws generalizing mem with
  | nil => simpa [scatter] using available
  | cons x xs ih =>
    obtain ⟨dest,word⟩ := x
    apply ih _ (fun z hz => coherent z (by simp [hz]))
    by_cases h : a = dest
    · exact Or.inr (by simpa [h] using coherent (dest,word) (by simp) h.symm)
    · rcases available with found | old
      · exact Or.inl (by simpa [h] using found)
      · exact Or.inr (by simp [h,old])

abbrev Location := Bool × Nat
abbrev Slot := (Nat × Bool) × Nat

/-- Canonical source of a word. Both histories have the same projected
    word before the divergent position, and independent words at that position. -/
def source (fork : Nat) (x : Location) := (x.2,x.1 && decide (fork ≤ x.2))
def slotOf (w fork : Nat) (x : Location) : Slot := address w (fork/w) x.1 x.2

private theorem source_of_alias (w fork : Nat) (hw : 0 < w) (x y : Location)
    (within : x.2 ≤ fork) (eq : slotOf w fork x = slotOf w fork y) :
    source fork x = source fork y := by
  obtain ⟨s,p⟩ := x
  obtain ⟨t,q⟩ := y
  obtain ⟨same,sides⟩ := (alias_iff w (fork/w) hw s t p q).mp eq
  subst q
  change p ≤ fork at within
  by_cases early : p < fork
  · have before : ¬ fork ≤ p := by omega
    simp [source,before]
  · have last : p = fork := by omega
    have st : s = t := by simpa [last] using sides
    simp [st]

/-- Deduplicate destinations before scattering one layer's projected words.
    Different slots may name the same common SSA value. -/
def bindings (w fork : Nat) (xs : List Location) :=
  (xs.map fun x => (slotOf w fork x,source fork x)).eraseDups
def writes (w fork : Nat) (xs : List Location) (word : Nat × Bool → V) :=
  (bindings w fork xs).map fun (a,k) => (a,word k)

theorem visible_word (w fork : Nat) (hw : 0 < w) (xs : List Location)
    (within : ∀ x ∈ xs, x.2 ≤ fork) (word : Nat × Bool → V) (mem : Slot → V) (q : Location)
    (covered : q ∈ xs ∨ mem (slotOf w fork q) = word (source fork q)) :
    scatter mem (writes w fork xs word) (slotOf w fork q) = word (source fork q) := by
  apply read_scatter
  · intro entry he sameSlot
    obtain ⟨⟨a,k⟩,hb,rfl⟩ := List.mem_map.mp he
    obtain ⟨x,hx,eq⟩ := List.mem_map.mp (List.mem_eraseDups.mp hb)
    cases eq
    exact congrArg word (source_of_alias w fork hw x q (within x hx) sameSlot)
  · rcases covered with member | resident
    · apply Or.inl
      apply List.mem_map.mpr
      refine ⟨(slotOf w fork q,source fork q),?_,rfl⟩
      exact List.mem_eraseDups.mpr (List.mem_map.mpr ⟨q,member,rfl⟩)
    · exact Or.inr resident

/-- The unchanged row kernel receives the reference K/V in logical order.
    Any deterministic finish with the same query, state and arithmetic
    schedule therefore produces the reference observation. -/
theorem query (w fork : Nat) (hw : 0 < w) (xs path : List Location)
    (within : ∀ x ∈ xs, x.2 ≤ fork) (word : Nat × Bool → V) (mem : Slot → V)
    (covered : ∀ q ∈ path, q ∈ xs ∨ mem (slotOf w fork q) = word (source fork q))
    (finish : List V → H) :
    finish (path.map fun q => scatter mem (writes w fork xs word) (slotOf w fork q)) =
      finish (path.map fun q => word (source fork q)) := by
  apply congrArg finish
  apply List.map_congr_left
  intro q hq
  exact visible_word w fork hw xs within word mem q (covered q hq)

example : ((List.range 16).map fun start => necessary 16 start 2) =
    [2,2,2,2,2,2,2,2,2,2,2,2,2,2,0,1] := by decide

#print axioms with_peer
#print axioms lower_bound
#print axioms attained
#print axioms exact_count
#print axioms alias_iff
#print axioms read_scatter
#print axioms query
end Kontinuum.SpeculativeTreePages
