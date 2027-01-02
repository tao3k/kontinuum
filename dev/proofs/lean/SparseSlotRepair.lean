-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import TreeMaskService
import StructuredBatchService

namespace Kontinuum.SparseSlotRepair
open TreeMaskService

/-- One independently writable count or original-ID word. Unknown contents
    allow every old value. A skipped store must work for all of them. -/
def safe (old : Option Nat) (target : Nat) (store : Bool) : Prop :=
  ∀ v, (old = none ∨ old = some v) → (if store then target else v) = target

theorem safe_iff (old : Option Nat) (target : Nat) (store : Bool) :
    safe old target store ↔ store = true ∨ old = some target := by
  cases store with
  | true => simp [safe]
  | false =>
    cases old with
    | some v => simp [safe]
    | none =>
      simp [safe]
      exact ⟨target + 1, by omega⟩

/-- Bounded native words give the same criterion: zero and one suffice to
    witness a wrong skip on unknown RAM. Known readings are in range. -/
theorem bounded_word (limit : Nat) (width : 2 ≤ limit) (old : Option Nat)
    (target : Nat) (store : Bool) (valid : ∀ x, old = some x → x < limit) :
    (∀ v, v < limit → (old = none ∨ old = some v) → (if store then target else v) = target) ↔
      safe old target store := by
  constructor
  · intro native
    rw [safe_iff]
    cases store with
    | true => simp
    | false =>
      cases old with
      | some x =>
        have hx := native x (valid x rfl) (Or.inr rfl)
        simpa using hx
      | none =>
        have z := native 0 (by omega) (Or.inl rfl)
        have o := native 1 (by omega) (Or.inl rfl)
        simp only [Bool.false_eq_true, ite_false] at z o
        omega
  · intro h v _ ok
    exact h v ok

/-- Only active cells appear. The first pair is the distinct count resource,
    followed by the original-ID resource at b*stride+i. -/
def dirty (cells : List (Option Nat × Nat)) : Nat :=
  (cells.filter (fun c => c.1 != some c.2)).length

theorem minimum_stores (plan : List ((Option Nat × Nat) × Bool))
    (ok : ∀ e ∈ plan, safe e.1.1 e.1.2 e.2) :
    dirty (plan.map Prod.fst) ≤ (plan.filter Prod.snd).length := by
  induction plan with
  | nil => simp [dirty]
  | cons e xs ih =>
    have h := (safe_iff ..).mp (ok e (by simp))
    have tail := ih (fun x hx => ok x (by simp [hx]))
    unfold dirty at tail ⊢
    rcases e with ⟨⟨o,v⟩,w⟩
    dsimp only at h
    by_cases same : o = some v
    · cases w <;> simp_all <;> omega
    · have hw : w = true := h.resolve_right same
      simp_all

theorem repair_safe (old : Option Nat) (target : Nat) :
    safe old target (old != some target) := by
  rw [safe_iff]
  by_cases h : old = some target <;> simp [h]

/-- Dual certificate for a constrained physical layout. Any permitted
    placement is a bijection. Signed prices are encoded as a row credit
    and a column debit; this keeps all arithmetic in natural numbers. -/
def total (f : α → Nat) (xs : List α) := (xs.map f).sum

private theorem sumPerm {xs ys : List Nat} (h : xs.Perm ys) : xs.sum = ys.sum := by
  induction h <;> simp_all [Nat.add_left_comm]

theorem assignment_bound (pairs : List (R × S)) (rows : List R) (slots : List S)
    (rowPrice : R → Nat) (slotDebit : S → Nat) (cost : R → S → Nat)
    (hr : (pairs.map Prod.fst).Perm rows) (hs : (pairs.map Prod.snd).Perm slots)
    (edge : ∀ r s, rowPrice r ≤ cost r s + slotDebit s) :
    total rowPrice rows ≤ total (fun p : R × S => cost p.1 p.2) pairs + total slotDebit slots := by
  have r := sumPerm (hr.map rowPrice)
  have s := sumPerm (hs.map slotDebit)
  unfold total
  rw [← r, ← s, List.map_map, List.map_map]
  clear hr hs r s
  induction pairs with
  | nil => simp
  | cons p ps ih =>
    simp only [List.map_cons, List.sum_cons, Function.comp_apply]
    have h := edge p.1 p.2
    omega

/-- Four-byte ID/count/offset stores on cold resources with exact canonical
    images. Charge constructing one row-local count or an offset/count pair
    per physical row. An externally resident pool has a separate pin cost. -/
theorem compact_gain (allIds uniqueIds rows : Nat) :
    uniqueIds + 2 * rows < allIds + rows ↔ uniqueIds + rows < allIds := by omega

/-- A qualified greedy head may consume a permutation of the demanded IDs.
    Each excluded resident ID forces a store on that active lane. A bijective
    assignment preserving every still-eligible ID attains the bound. -/
def edits (pairs : List (Nat × Nat)) := (pairs.filter (fun p => p.1 != p.2)).length

def exclusions (allow : Nat → Bool) (pairs : List (Nat × Nat)) :=
  (pairs.filter (fun p => !(allow p.1))).length

theorem exclusion_bound (allow : Nat → Bool) (pairs : List (Nat × Nat))
    (valid : ∀ p ∈ pairs, allow p.2 = true) :
    exclusions allow pairs ≤ edits pairs := by
  induction pairs with
  | nil => simp [exclusions, edits]
  | cons p ps ih =>
    have tail := ih (fun x hx => valid x (by simp [hx]))
    have ok := valid p (by simp)
    unfold exclusions edits at tail ⊢
    by_cases eq : p.1 = p.2
    · simp [eq,ok,tail]
    · cases h : allow p.1 <;> simp [eq,h] <;> omega

theorem preserves_attain (allow : Nat → Bool) (pairs : List (Nat × Nat))
    (valid : ∀ p ∈ pairs, allow p.2 = true)
    (kept : ∀ p ∈ pairs, allow p.1 = true → p.1 = p.2) :
    edits pairs = exclusions allow pairs := by
  unfold edits exclusions
  congr 1
  apply List.filter_congr
  intro p hp
  have ok := valid p hp
  cases h : allow p.1 with
  | true => simp [kept p hp h]
  | false =>
    have diff : p.1 ≠ p.2 := fun eq => by rw [eq,ok] at h; contradiction
    simp [diff]

def fillMissing (allow : Nat → Bool) : List Nat → List Nat → List (Nat × Nat)
  | [], _ => []
  | a::xs, supply =>
    if allow a then (a,a)::fillMissing allow xs supply else
      match supply with
      | [] => []
      | z::zs => (a,z)::fillMissing allow xs zs

private theorem fill_realizes (allow : Nat → Bool) (xs supply : List Nat)
    (enough : supply.length = (xs.filter (fun v => !(allow v))).length)
    (legal : ∀ z ∈ supply, allow z = true) :
    let plan := fillMissing allow xs supply
    plan.map Prod.fst = xs ∧
    (plan.map Prod.snd).Perm (xs.filter allow ++ supply) ∧ edits plan = supply.length := by
  induction xs generalizing supply with
  | nil =>
    have h : supply = [] := List.length_eq_zero_iff.mp (by simpa using enough)
    simp [h,fillMissing,edits]
  | cons a xs ih =>
    cases h : allow a with
    | true =>
      obtain ⟨orig,perm,count⟩ := ih supply (by simpa [h] using enough) legal
      simpa [fillMissing,h,edits] using And.intro orig (And.intro (perm.cons a) count)
    | false =>
      cases supply with
      | nil => simp [h] at enough
      | cons z zs =>
        obtain ⟨orig,perm,count⟩ := ih zs (by simpa [h] using enough) (fun t ht => legal t (by simp [ht]))
        have diff : a ≠ z := fun eq => by rw [eq,legal z (by simp)] at h; contradiction
        have result := (perm.cons z).trans (List.perm_middle (l₁ := xs.filter allow) (l₂ := zs)).symm
        simp [fillMissing,h,diff,edits] at *
        exact ⟨orig,result,count⟩

theorem equal_length_repair (old wanted : List Nat)
    (oldKeys : old.Nodup) (newKeys : wanted.Nodup) (size : old.length = wanted.length) :
    let holes := old.filter (fun v => !(wanted.contains v))
    let supply := wanted.filter (fun v => !(old.contains v))
    let plan := fillMissing wanted.contains old supply
    plan.map Prod.fst = old ∧ (plan.map Prod.snd).Perm wanted ∧ edits plan = holes.length := by
  have common : (old.filter wanted.contains).Perm (wanted.filter old.contains) := by
    apply (List.perm_ext_iff_of_nodup (oldKeys.filter _) (newKeys.filter _)).mpr
    intro x
    simp [and_comm]
  have target := (common.append_right _).trans (List.filter_append_perm old.contains wanted)
  have lengths := target.length_eq
  have oldParts := (List.filter_append_perm wanted.contains old).length_eq
  simp only [List.length_append] at lengths oldParts
  have n : (wanted.filter (fun v => !(old.contains v))).length =
      (old.filter (fun v => !(wanted.contains v))).length := by omega
  obtain ⟨same,perm,changes⟩ := fill_realizes wanted.contains old _ n
    (fun z hz => List.contains_iff_mem.mpr (List.mem_filter.mp hz).1)
  exact ⟨same,perm.trans target,changes.trans n⟩

theorem equal_length_minimum (old wanted : List Nat)
    (oldKeys : old.Nodup) (newKeys : wanted.Nodup) (size : old.length = wanted.length)
    (other : List (Nat × Nat)) (src : other.map Prod.fst = old)
    (dest : (other.map Prod.snd).Perm wanted) :
    edits (fillMissing wanted.contains old (wanted.filter (fun v => !(old.contains v)))) ≤ edits other := by
  have result := (equal_length_repair old wanted oldKeys newKeys size).2.2
  rw [result]
  have bound := exclusion_bound wanted.contains other (fun p hp =>
    List.contains_iff_mem.mpr (dest.mem_iff.mp (List.mem_map.mpr ⟨p,hp,rfl⟩)))
  rw [← src]
  simpa [exclusions, List.filter_map, Function.comp_def] using bound

theorem ordered_slide (base n : Nat) :
    edits ((List.range n).map fun i => (base+i,base+i+1)) = n := by
  have different (i : Nat) : (base+i != base+i+1) = true := by simp only [bne_iff_ne]; omega
  simp [edits, List.filter_map, Function.comp_def, different]
  rw [List.filter_eq_self.mpr (by simp), List.length_range]

theorem rotated_slide (first last : Nat) (middle : List Nat) (diff : first ≠ last) :
    edits ((first,last)::middle.map (fun v => (v,v))) = 1 ∧
    (last::middle).Perm (middle++[last]) := by
  constructor
  · simp [edits,diff,List.filter_map,Function.comp_def]
  · exact (List.perm_append_singleton ..).symm

theorem sparse_choice (width : Nat) (offered canonical : List Nat)
    (mask : Nat → Bool) (rank : Nat → Nat) (same : offered.Perm canonical) :
    StructuredBatch.Greedy.laneMax width mask rank offered =
      StructuredBatch.Greedy.laneMax width mask rank canonical :=
  StructuredBatch.Greedy.reorder (same.map _)

namespace Fixture

def original : List (List Nat) := [[1,7,65],[0,2],[0,3,130],[0,3,130],[1,7,65],[67,193]]
def updated := original.set 1 [0,2,130]

def cells (old goal : List Nat) (tail : Option Nat) : List (Option Nat × Nat) :=
  (some old.length,goal.length) :: goal.zipIdx.map fun (v,i) =>
    ((old[i]?).orElse (fun _ => if i = old.length then tail else none), v)

theorem initial_images :
    original.take 5 = TreeMaskPlan.Fixture.signatures.map TreeMaskPlan.Fixture.table.image := by
  cbv

abbrev Pos := Fin 6
def ords : List Pos := [0,1,2,3,4,5]
def oldPrice (r : Pos) := [0,2,1,1,0,0][r.val]?.getD 0
def debit (s : Pos) := [0,0,1,1,0,0][s.val]?.getD 0
def cost (tail : Option Nat) (r s : Pos) :=
  dirty (cells (original[s.val]?.getD []) (updated[r.val]?.getD [])
    (if s == 1 then tail else none))

theorem reload_minimum (p : List (Pos × Pos))
    (rows : (p.map Prod.fst).Perm ords) (slots : (p.map Prod.snd).Perm ords) :
    2 ≤ total (fun x : Pos × Pos => cost none x.1 x.2) p := by
  have prices : ∀ r s, oldPrice r ≤ cost none r s + debit s := by decide
  have h := assignment_bound p ords ords oldPrice debit (cost none) rows slots prices
  have a : total oldPrice ords = 4 := by decide
  have b : total debit ords = 2 := by decide
  omega

theorem known_tail_minimum (p : List (Pos × Pos))
    (rows : (p.map Prod.fst).Perm ords) (slots : (p.map Prod.snd).Perm ords) :
    1 ≤ total (fun x : Pos × Pos => cost (some 130) x.1 x.2) p := by
  let rp := fun (r : Pos) => if r == 1 then 1 else 0
  have prices : ∀ r s, rp r ≤ cost (some 130) r s + 0 := by decide
  have h := assignment_bound p ords ords rp (fun _ => 0) (cost (some 130)) rows slots prices
  have a : total rp ords = 1 := by decide
  have b : total (fun _ : Pos => 0) ords = 0 := by decide
  omega

theorem attainable :
    total (fun r : Pos => cost none r r) ords = 2 ∧
    total (fun r : Pos => cost (some 130) r r) ords = 1 ∧
    total (fun p : Pos × Pos => cost none p.1 p.2) (([2,5,3,0,4,1] : List Pos).zip ords) = 12 := by decide

/-- A store costs one lane tick in this calendar. Other per-job costs
    cover the comparisons, directory binding and publication through exit. -/
def jobs (writes : Nat) : List Bid :=
  [⟨[1,1],5⟩,⟨[1+writes],1+writes⟩,⟨[4,4],4⟩]

theorem last_scan :
    best (jobs 1) [] false 13 1 = 18 ∧ best (jobs 2) [] false 13 1 = 19 ∧
    Choice 13 1 18 (jobs 1) [] false ∧ ¬Choice 13 1 18 (jobs 2) [] false := by
  simp only [← best_exact]
  decide

/-- Also excludes a faster policy that redistributes the two necessary
    stores among already booked jobs on another physical permutation. -/
theorem two_stores_exceed_supply : ∀ (root fork near : Bool),
    let shared := root || fork || near
    let work := (if root then 5 else 2) + 1 + (if near then 4 else 8)
    work + 2 > 2 * (18 - (13 + if shared then 1 else 0)) := by decide

end Fixture
#print axioms minimum_stores
#print axioms assignment_bound
#print axioms bounded_word
#print axioms equal_length_minimum
#print axioms equal_length_repair
#print axioms ordered_slide
#print axioms preserves_attain
#print axioms rotated_slide
#print axioms sparse_choice
#print axioms Fixture.initial_images
#print axioms Fixture.reload_minimum
#print axioms Fixture.known_tail_minimum
#print axioms Fixture.last_scan
#print axioms Fixture.two_stores_exceed_supply
end Kontinuum.SparseSlotRepair
