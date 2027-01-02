-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace Kontinuum.ClauseSuffixRejoin

/-- A finite suffix up to the next unrecorded input/effect. An answer may
select the next query. A leaf is a reusable delta on the current prefix. -/
inductive Suffix (K V D : Type) where
  | done (delta : D)
  | read (key : K) (next : V → Suffix K V D)

def record (world : K → V) : Suffix K V D → List (K × V) × D
  | .done d => ([], d)
  | .read k next =>
    let rest := record world (next (world k))
    ((k, world k) :: rest.1, rest.2)

def agrees (rows : List (K × V)) (view : K → Option V) : Prop :=
  ∀ row ∈ rows, view row.1 = some row.2

/-- All observations, including branch selectors and negative query answers,
are made against an immutable revision. Unknown differs from known absence. -/
theorem replay (old live : K → V) (p : Suffix K V D)
    (h : agrees (record old p).1 (some ∘ live)) : record live p = record old p := by
  induction p with
  | done => rfl
  | read k next ih =>
    have eq : live k = old k := Option.some.inj (h (k, old k) (by simp [record]))
    have tail := ih (old k) (fun row mem => h row (by simp [record, mem]))
    simp [record, eq, tail]

/-- A missing answer fails the join even when a candidate cut was found. -/
def covered [DecidableEq V] (view : K → Option V) (rows : List (K × V)) : Bool :=
  rows.all fun (k,v) => decide (view k = some v)

theorem covered_iff [DecidableEq V] (view : K → Option V) (rows : List (K × V)) :
    covered view rows = true ↔ agrees rows view := by
  simp [covered, agrees, List.all_eq_true]

/-- A POO entry certifies the complete old trace and delta for the aligned
continuation. Only lookup results resolved for this live head can be used. -/
theorem splice [DecidableEq V] (p : Suffix K V D) (old live : K → V)
    (rows : List (K × V)) (saved : D) (cert : record old p = (rows, saved))
    (lookup : K → Option V) (valid : ∀ k v, lookup k = some v → live k = v)
    (ok : covered lookup rows = true) (applyDelta : P → D → O) (livePrefix : P) :
    applyDelta livePrefix saved = applyDelta livePrefix (record live p).2 := by
  have equal := (covered_iff lookup rows).mp ok
  have h : agrees (record old p).1 (some ∘ live) := by
    rw [cert]
    intro row mem
    exact congrArg some (valid _ _ (equal row mem))
  rw [replay old live p h, cert]

/-- For opaque clients allowed to observe any key in need, the projected
values are necessary and sufficient. A qualified narrower operation can
observe a predicate instead of the raw field. -/
theorem minimal_view (need : K → Prop) (old live : K → V) :
    (∀ k, need k → live k = old k) ↔
    ∀ p : Suffix K V V, (∀ row ∈ (record old p).1, need row.1) →
      (record live p).2 = (record old p).2 := by
  constructor
  · intro same p allowed
    have observed : ∀ row ∈ (record old p).1, old row.1 = row.2 := by
      induction p with
      | done => simp [record]
      | read k next ih =>
        intro row mem
        rcases List.mem_cons.mp mem with rfl | tail
        · rfl
        · exact ih (old k) (fun r hr => allowed r (List.mem_cons_of_mem _ hr)) row tail
    apply congrArg Prod.snd (replay old live p ?_)
    intro row mem
    exact congrArg some ((same _ (allowed row mem)).trans (observed row mem))
  · intro all k hk
    exact all (.read k Suffix.done) (by simpa [record] using hk)

/-- Exact information lower bound for a fixed workload. Two states may
share an encoding only if no allowed future observation distinguishes them. -/
theorem sufficient_encoding (encode : S → Key) (observe : S → O) :
    (∃ decode : Key → Option O, ∀ s, decode (encode s) = some (observe s)) ↔
    ∀ x y, encode x = encode y → observe x = observe y := by
  classical
  constructor
  · rintro ⟨d,h⟩ x y eq
    exact Option.some.inj ((h x).symm.trans ((congrArg d eq).trans (h y)))
  · intro h
    refine ⟨fun k => if hit : ∃ s, encode s = k then some (observe hit.choose) else none, ?_⟩
    intro s
    have hit : ∃ x, encode x = encode s := ⟨s,rfl⟩
    dsimp only
    split
    next found => exact congrArg some (h _ s found.choose_spec)
    next no => exact False.elim (no hit)

inductive Field | text | kv | receipt deriving DecidableEq
private def sample (kv receipt : Nat) : Field → Nat
  | .text => 42 | .kv => kv | .receipt => receipt
private def finishB : Suffix Field Nat (Nat × Nat) :=
  .read .kv (fun k => .read .receipt (fun r => .done (k,r)))

theorem text_cannot_certify :
    sample 0 6 .text = sample 1 6 .text ∧ sample 0 6 .text = sample 0 7 .text ∧
    (record (sample 0 6) finishB).2 ≠ (record (sample 1 6) finishB).2 ∧
    (record (sample 0 6) finishB).2 ≠ (record (sample 0 7) finishB).2 := by decide

/-- Candidates are in newly reached execution order (including occurrences
inside loops). Each test includes authority, coverage, and adoption rights. -/
theorem earliest (pass : B → Bool) (cuts : List B) (b : B) :
    cuts.find? pass = some b ↔ ∃ pre post, cuts = pre ++ b :: post ∧
      (∀ a ∈ pre, pass a = false) ∧ pass b = true := by
  induction cuts with
  | nil => simp
  | cons a rest ih =>
    constructor
    · intro found
      by_cases hit : pass a = true
      · simp [List.find?, hit] at found
        subst b; exact ⟨[], rest, rfl, by simp, hit⟩
      · have missed : pass a = false := by simpa using hit
        obtain ⟨pre, post, split, prev, ok⟩ := ih.mp (by simpa [List.find?, missed] using found)
        exact ⟨a :: pre, post, by simp [split], by simpa using And.intro missed prev, ok⟩
    · rintro ⟨pre, post, split, prev, ok⟩
      cases pre with
      | nil => simp at split; obtain ⟨rfl,rfl⟩ := split; simp [List.find?,ok]
      | cons z zs =>
        simp at split
        obtain ⟨rfl,rfl⟩ := split
        have missed := prev a (by simp)
        have later := ih.mpr ⟨zs, post, rfl, fun x hx => prev x (by simp [hx]), ok⟩
        simp [List.find?, missed, later]

structure Boundary where
  probe : Nat
  recompute : Nat
  attach : Nat
  hit : Bool

def coldCost (xs : List Boundary) := (xs.map Boundary.recompute).sum
def repairCost : List Boundary → Nat
  | [] => 0
  | b :: bs => b.probe + (if b.hit then b.attach else b.recompute + repairCost bs)

theorem miss_prefix (pre tail : List Boundary) (miss : ∀ b ∈ pre, b.hit = false) :
    repairCost (pre ++ tail) = (pre.map Boundary.probe).sum + coldCost pre + repairCost tail := by
  induction pre with
  | nil => simp [coldCost]
  | cons b bs ih =>
    have h := ih (fun x hx => miss x (by simp [hx]))
    simp [repairCost, coldCost, miss b (by simp), coldCost] at h ⊢
    omega

theorem profitable (upkeep : Nat) (pre : List Boundary) (b : Boundary) (tail : List Boundary)
    (miss : ∀ x ∈ pre, x.hit = false) (hit : b.hit = true) :
    upkeep + repairCost (pre ++ b :: tail) < coldCost (pre ++ b :: tail) ↔
    upkeep + (pre.map Boundary.probe).sum + b.probe + b.attach < b.recompute + coldCost tail := by
  rw [miss_prefix pre _ miss]
  simp [coldCost, repairCost, hit, List.sum_append]
  omega

theorem amortized (upkeep uses repair cold : Nat) (le : repair ≤ cold) :
    upkeep + uses * repair < uses * cold ↔ upkeep < uses * (cold - repair) := by
  have split : uses * (cold - repair) + uses * repair = uses * cold := by
    rw [← Nat.mul_add, Nat.sub_add_cancel le]
  omega

/-- A verifier consumes the logical commit prefix and terminal delta.
Reach is a proof about the comparator's own legal, funded path through
the deadline; a checkpoint identity alone cannot discharge it. -/
theorem offer_terminal_splice [DecidableEq V] (p : Suffix K V D) (old alt : K → V)
    (rows : List (K × V)) (saved : D) (cert : record old p = (rows, saved))
    (view : K → Option V) (sound : ∀ k v, view k = some v → alt k = v)
    (coveredAtCut : covered view rows = true) (verify : P → D → Bool)
    (oldCommit altCommit : P) (sameCommit : altCommit = oldCommit)
    (chosen other : Bool) (receipt : chosen = verify oldCommit saved)
    (reach : other = verify altCommit (record alt p).2) : other = chosen := by
  rw [reach, ← splice p old alt rows saved cert view sound coveredAtCut verify altCommit,
    sameCommit, ← receipt]

/-- The first *absorbing* verifier decision at the committed boundary wins.
An ordinary nonterminal rejection is represented by none. -/
def settledVerdict (commits : List (Option Bool)) (tail : Bool) : Bool :=
  match commits with
  | [] => tail
  | none :: xs => settledVerdict xs tail
  | some v :: _ => v

theorem offer_absorbing_prefix (commits : List (Option Bool)) (x y : Bool)
    (sealed : (commits.filterMap id).head? = some false) :
    settledVerdict commits x = false ∧ settledVerdict commits y = false := by
  induction commits with
  | nil => simp at sealed
  | cons e es ih => cases e with
    | none => exact ih (by simpa using sealed)
    | some b => simpa [settledVerdict] using (show b = false ∧ b = false from
        ⟨by simpa using sealed, by simpa using sealed⟩)

theorem offer_open_prefix : settledVerdict [none,none] false ≠ settledVerdict [none,none] true := by decide

#print axioms offer_terminal_splice
#print axioms offer_absorbing_prefix
#print axioms offer_open_prefix
#print axioms splice
#print axioms minimal_view
#print axioms sufficient_encoding
#print axioms text_cannot_certify
#print axioms earliest
#print axioms profitable
#print axioms amortized
end Kontinuum.ClauseSuffixRejoin
