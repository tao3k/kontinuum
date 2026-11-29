-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import TokenPieceMask

namespace Kontinuum.SharedSyntaxMask
open TokenPieceMask

/-- The reusable payload retains the reached parser state and original ID.
    The consumer supplies its own semantic policy and resulting checkpoint. -/
def withTerminal (s : Snapshot P C) (finish : P → Nat → Option D) : Snapshot P D :=
  ⟨s.bytes,s.start,s.step,finish⟩

def parserOnly (s : Snapshot P C) := withTerminal s (fun p _ => some p)

def resolve (finish : P → Nat → Option D) (entries : List (Nat × P)) :=
  entries.filterMap fun (id,p) => (finish p id).map (fun post => (id,post))

theorem factor (s : Snapshot P C) (finish : P → Nat → Option D) (tree : Trie) (p : P) :
    visit (withTerminal s finish) p tree =
    let shared := visit (parserOnly s) p tree
    (shared.1,resolve finish shared.2) := by
  induction tree generalizing p with
  | empty => rfl
  | terminal id => cases eq : finish p id <;> simp [visit,withTerminal,parserOnly,resolve,eq]
  | byte b t ih =>
    cases eq : s.step p b with
    | none => simp [visit,withTerminal,parserOnly,eq,resolve]
    | some q =>
      have a := congrArg Prod.fst (ih q)
      have b' := congrArg Prod.snd (ih q)
      simp [visit,withTerminal,parserOnly,eq,resolve] at a b' ⊢
      exact ⟨a,b'⟩
  | fork l r hl hr =>
    simp only [visit,hl,hr,resolve,List.filterMap_append]

/-- Extensional evidence for sharing can cover a new weight/owner binding.
    It compares reached lexical/parser states, including rejection, for every
    original ID. The consumer supplies its own finish and emission bytes. -/
theorem reusable_result (base : Snapshot P C) (row : Snapshot P D)
    (trees : Nat → Trie) (covered : Covers base trees rows width)
    (compatible : ∀ id, id < rows →
      (base.bytes id).bind (advance base.step base.start) =
      (row.bytes id).bind (advance row.step row.start))
    (id : Nat) (valid : id < rows) (post : D) :
    (id,post) ∈ resolve row.finish (visit (parserOnly base) base.start (trees (StructuredBatch.ownerOf width id))).2
      ↔ successor row id = some post := by
  have proof := worker_result (withTerminal base row.finish) trees covered id post valid
  rw [factor] at proof
  have eq := congrArg (fun q : Option P => q.bind (fun x => row.finish x id)) (compatible id valid)
  have same : successor (withTerminal base row.finish) id = successor row id := by
    simpa [successor,withTerminal,Option.bind_assoc] using eq
  rw [same] at proof
  exact proof

/-- Work bids are for qualified, individually feasible routes. Private is
    the least cost of the direct trie, a proven complete short list, or any
    already available exact final mask. Binding includes row-local finishing. -/
structure Bid where
  direct : Nat
  bind : Nat

def gain (b : Bid) := b.direct - b.bind
def sumOf (f : A → Nat) (xs : List A) := (xs.map f).sum

def rowsPrice (xs : List (Bid × Bool)) := sumOf (fun (b,use) => if use then b.bind else b.direct) xs
def price (setup : Nat) (xs : List (Bid × Bool)) :=
  rowsPrice xs + if xs.any Prod.snd then setup else 0
def warm (xs : List Bid) := xs.map fun b => (b,decide (b.bind < b.direct))
def choose (setup : Nat) (xs : List Bid) :=
  if setup < sumOf gain xs then warm xs else xs.map (fun b => (b,false))

private theorem savings (xs : List Bid) :
    rowsPrice (warm xs) + sumOf gain xs = sumOf Bid.direct xs := by
  induction xs with
  | nil => rfl
  | cons b bs ih =>
    change ((if decide (b.bind < b.direct) then b.bind else b.direct) + rowsPrice (warm bs)) +
      (gain b + sumOf gain bs) = b.direct + sumOf Bid.direct bs
    by_cases h : b.bind < b.direct <;> simp only [h,decide_true,decide_false,Bool.false_eq_true,ite_false,ite_true,gain] <;> omega

private theorem active (xs : List Bid) : (warm xs).any Prod.snd = true ↔ 0 < sumOf gain xs := by
  induction xs with
  | nil => simp [warm,sumOf]
  | cons b bs ih =>
    simp only [warm,List.map_cons,List.any_cons,Bool.or_eq_true,decide_eq_true_eq,sumOf,List.sum_cons] at *
    rw [ih]
    unfold gain
    omega

private theorem allPrivate (xs : List Bid) (setup : Nat) :
    price setup (xs.map fun b => (b,false)) = sumOf Bid.direct xs := by
  simp [price,rowsPrice,sumOf,List.map_map,Function.comp_def]

theorem chosen_price (setup : Nat) (xs : List Bid) :
    price setup (choose setup xs) = sumOf Bid.direct xs - (sumOf gain xs - setup) := by
  have s := savings xs
  by_cases h : setup < sumOf gain xs
  · have a := (active xs).mpr (by omega)
    simp [choose,h,price,a]; omega
  · simp [choose,h,allPrivate]; omega

private theorem floor_rows (xs : List (Bid × Bool)) :
    sumOf Bid.direct (xs.map Prod.fst) ≤ rowsPrice xs + sumOf gain (xs.map Prod.fst) := by
  induction xs with
  | nil => simp [sumOf,rowsPrice]
  | cons x xs ih =>
    obtain ⟨b,used⟩ := x
    cases used <;> simp [sumOf,rowsPrice,gain] at * <;> omega

private theorem idle_price (xs : List (Bid × Bool)) (idle : xs.any Prod.snd = false) :
    rowsPrice xs = sumOf Bid.direct (xs.map Prod.fst) := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
    obtain ⟨b,used⟩ := x
    cases used <;> simp_all [rowsPrice,sumOf,List.map_map,Function.comp_def]

theorem cheapest (setup : Nat) (alternative : List (Bid × Bool)) :
    price setup (choose setup (alternative.map Prod.fst)) ≤ price setup alternative := by
  rw [chosen_price]
  have floor := floor_rows alternative
  cases h : alternative.any Prod.snd with
  | false => simp [price,h,idle_price alternative h]
  | true => simp [price,h]; omega

/-- A restricted candidate iterator can replace a full scan exactly when it
    covers every successful terminal. Aliases keep their separate IDs. -/
theorem short_list (row : Snapshot P C) (candidates : List Nat) :
    (∀ id post, (id ∈ candidates ∧ successor row id = some post) ↔ successor row id = some post) ↔
    (∀ id post, successor row id = some post → id ∈ candidates) := by
  constructor
  · intro h id post accepted
    exact ((h id post).mpr accepted).1
  · intro cover id post
    exact ⟨And.right, fun h => ⟨cover id post h,h⟩⟩

/-- Stop waiting early enough for the worst delay to the bypass turn and
    the entire protected private route, including B's own local flush. -/
theorem bypass_deadline (now due lag solo start : Nat) (fits : now+lag+solo ≤ due)
    (serviced : start ≤ due-lag-solo+lag) : now ≤ due-lag-solo ∧ start+solo ≤ due := by omega

/-- The independently serviced eight-class controller supplies the scan.
    The private quote and its reservations run from dispatch to local flush. -/
theorem scan_before_deadline (now due solo : Nat) (fits : now+7+solo ≤ due) :
    ∃ t, now ≤ due-7-solo ∧ due-7-solo ≤ t ∧ t%8 = 2 ∧ t+solo ≤ due := by
  obtain ⟨d,hd,turn⟩ := StructuredBatch.next_visit (due-7-solo) .scan
  exact ⟨due-7-solo+d, by omega, by omega, turn, by omega⟩

#print axioms factor
#print axioms reusable_result
#print axioms chosen_price
#print axioms cheapest
#print axioms short_list
#print axioms bypass_deadline
#print axioms scan_before_deadline
end Kontinuum.SharedSyntaxMask
