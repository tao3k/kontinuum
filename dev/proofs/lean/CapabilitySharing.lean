-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ClauseSuffixRejoin

namespace Kontinuum.CapabilitySharing
open ClauseSuffixRejoin

/-- The cut identifies one occurrence in one incarnation of one branch. -/
structure Demand where
  issuer : Nat
  branch : Nat
  generation : Nat
  cut : Nat
  deriving DecidableEq

structure Producer where
  scope : Nat
  program : Nat
  deriving DecidableEq

structure Entry (K V D : Type) where
  producer : Producer
  sourceRevision : Nat
  rows : List (K × V)
  value : D

inductive Phase (D : Type) where
  | waiting
  | cancelled
  | published (sourceRevision checkedRevision : Nat) (value : D)

structure Slot (D : Type) where
  demand : Demand
  producer : Producer
  revision : Nat
  shareAllowed : Bool
  phase : Phase D

/-- One atomic transition at a recipient. The lookup describes its frozen
revision. A value in an entry is immutable and independently retained. -/
def deliver [DecidableEq V] (address : Demand) (e : Entry K V D)
    (lookup : K → Option V) (s : Slot D) : Slot D :=
  match s.phase with
  | .waiting =>
    if address = s.demand ∧ e.producer = s.producer ∧ s.shareAllowed = true ∧
        covered lookup e.rows = true then
      {s with phase := .published e.sourceRevision s.revision e.value}
    else s
  | _ => s

theorem stale [DecidableEq V] (a : Demand) (e : Entry K V D)
    (view : K → Option V) (s : Slot D) (h : a ≠ s.demand) :
    deliver a e view s = s := by
  cases hs : s.phase <;> simp [deliver, hs, h]

theorem closed [DecidableEq V] (a : Demand) (e : Entry K V D)
    (view : K → Option V) (s : Slot D) (h : s.phase ≠ .waiting) :
    deliver a e view s = s := by
  cases hs : s.phase <;> simp_all [deliver]

theorem deliver_twice [DecidableEq V] (a : Demand) (e : Entry K V D)
    (view : K → Option V) (s : Slot D) :
    deliver a e view (deliver a e view s) = deliver a e view s := by
  by_cases hw : s.phase = .waiting
  · by_cases ok : a = s.demand ∧ e.producer = s.producer ∧ s.shareAllowed = true ∧
        covered view e.rows = true
    · have out : deliver a e view s =
          {s with phase := .published e.sourceRevision s.revision e.value} := by
        simp [deliver, hw, ok]
      rw [out]
      exact closed _ _ _ _ (by intro eq; cases eq)
    · have out : deliver a e view s = s := by simp [deliver, hw, ok]
      rw [out, out]
  · rw [closed a e view s hw, closed a e view s hw]

theorem retired_producer [DecidableEq V] (a : Demand) (e : Entry K V D)
    (view : K → Option V) (s : Slot D) (h : e.producer ≠ s.producer) :
    deliver a e view s = s := by
  cases hs : s.phase <;> simp [deliver, hs, h]

/-- The shared publication authority holds a non-recycled (home, term).
Checking it and updating the slot are one serialized transition. -/
structure Writer where
  home : Nat
  term : Nat
  deriving DecidableEq

def receiveAtHome [DecidableEq V] (current issued : Writer) (a : Demand)
    (e : Entry K V D) (view : K → Option V) (s : Slot D) :=
  if issued = current then deliver a e view s else s

theorem fenced [DecidableEq V] (now old : Writer) (h : old ≠ now) (a : Demand)
    (e : Entry K V D) (view : K → Option V) (s : Slot D) :
    receiveAtHome now old a e view s = s := by simp [receiveAtHome, h]

theorem duplicate_remote [DecidableEq V] (now issued : Writer) (a : Demand)
    (e : Entry K V D) (view : K → Option V) (s : Slot D) :
    receiveAtHome now issued a e view (receiveAtHome now issued a e view s) =
      receiveAtHome now issued a e view s := by
  by_cases h : issued = now <;> simp [receiveAtHome, h, deliver_twice]

/-- One sealed result delivered after A cancels. B publishes the value that
its own cold evaluation computes, with both revisions preserved. The shared
producer ID is assumed to denote this exact pure program for both parties. -/
theorem share_after_cancel [DecidableEq V] (p : Suffix K V D) (old live : K → V)
    (e : Entry K V D) (a b : Slot D) (view : K → Option V)
    (cert : record old p = (e.rows, e.value))
    (valid : ∀ k v, view k = some v → live k = v) (hit : covered view e.rows = true)
    (ha : a.phase = .cancelled) (hb : b.phase = .waiting)
    (same : e.producer = b.producer) (allow : b.shareAllowed = true) :
    deliver a.demand e view a = a ∧
    (deliver b.demand e view b).phase = .published e.sourceRevision b.revision (record live p).2 := by
  have v := splice p old live e.rows e.value cert view valid hit (fun (_ : Unit) d => d) ()
  exact ⟨closed _ _ _ _ (by simp [ha]), by simp [deliver, hb, same, allow, hit, v]⟩

/-- Full binary pure search for an existential result. -/
def search (left right : S → S) (accept : S → Bool) : Nat → S → Bool
  | 0, s => accept s
  | n + 1, s => search left right accept n (left s) || search left right accept n (right s)

def follow (next : Q → Q) (accept : Q → Bool) : Nat → Q → Bool
  | 0, q => accept q
  | n + 1, q => follow next accept n (next q)

/-- A compiler may erase the fork before launching either child when it has
a transition law for both successors and a factorization of the terminal
observer. State, raw inputs and histories may all differ. -/
theorem fold_search (key : S → Q) (left right : S → S) (next : Q → Q)
    (accept : S → Bool) (judge : Q → Bool)
    (terminal : ∀ s, accept s = judge (key s))
    (l : ∀ s, key (left s) = next (key s)) (r : ∀ s, key (right s) = next (key s))
    (depth : Nat) (s : S) :
    search left right accept depth s = follow next judge depth (key s) := by
  induction depth generalizing s with
  | zero => exact terminal s
  | succ n ih => simp [search, follow, ih, l, r]

/-- Each pure stage supplies a commuting square. Independently qualified
stages with the same intermediate projection can use each other's proof. -/
theorem compose_stages (input : A → I) (middle : B → J) (output : C → K)
    (f : A → B) (g : B → C) (fastF : I → J) (fastG : J → K)
    (hf : ∀ a, middle (f a) = fastF (input a))
    (hg : ∀ b, output (g b) = fastG (middle b)) (a : A) :
    output (g (f a)) = fastG (fastF (input a)) := by rw [hg, hf]

/-- A NEW policy can query an old read-only snapshot. Missing inputs stop
the experiment. A returned action is just data at this boundary. -/
def runKnown (view : K → Option V) : Suffix K V D → Option D
  | .done d => some d
  | .read k next => (view k).bind (fun v => runKnown view (next v))

theorem shadow_sound (p : Suffix K V D) (view : K → Option V) (world : K → V)
    (sound : ∀ k v, view k = some v → world k = v) (d : D) :
    runKnown view p = some d → (record world p).2 = d := by
  induction p with
  | done v => simp [runKnown, record]
  | read k next ih =>
    cases h : view k with
    | none => simp [runKnown, h]
    | some v => simpa [runKnown, record, h, sound k v h] using ih v

private def sampleView : Bool → Option Nat := fun k => if k then none else some 8
example : runKnown sampleView (.read false (fun n => .done (decide (n ≥ 7)))) = some true ∧
    runKnown sampleView (.read false (fun n => .done (decide (n ≥ 9)))) = some false ∧
    runKnown sampleView (.read true (fun n => .done (decide (n ≥ 7)))) = none := by decide

-- Each choice appends a different history bit. Only the number of
-- transitions matters to this verifier. Reading history would change the law.
example (d : Nat) (s : Nat × Nat) :
    search (fun x => (x.1+1, 2*x.2)) (fun x => (x.1+1, 2*x.2+1))
        (fun x => decide (x.1 ≥ 7)) d s =
    follow Nat.succ (fun n => decide (n ≥ 7)) d s.1 :=
  fold_search Prod.fst
    (fun x => (x.1+1, 2*x.2)) (fun x => (x.1+1, 2*x.2+1)) Nat.succ
    (fun x => decide (x.1 ≥ 7)) (fun n => decide (n ≥ 7))
    (fun _ => rfl) (fun _ => rfl) (fun _ => rfl) d s

/-- Eager reference expansion including the root. The folded path costs
depth + 1 visits when each transition and the final judgment cost one. -/
def fullVisits : Nat → Nat
  | 0 => 1
  | n + 1 => 1 + 2 * fullVisits n

/-- Instrument the eager reference, charging both child visits even when the
left answer is true. An implementation that short-circuits has a different cost. -/
def measuredTree (l r : S → S) (ok : S → Bool) : Nat → S → Bool × Nat
  | 0, s => (ok s, 1)
  | n + 1, s =>
    let a := measuredTree l r ok n (l s)
    let b := measuredTree l r ok n (r s)
    (a.1 || b.1, 1 + a.2 + b.2)

def measuredPath (step : Q → Q) (ok : Q → Bool) : Nat → Q → Bool × Nat
  | 0, q => (ok q, 1)
  | n + 1, q =>
    let rest := measuredPath step ok n (step q)
    (rest.1, rest.2 + 1)

theorem tree_work (l r : S → S) (ok : S → Bool) (d : Nat) (s : S) :
    measuredTree l r ok d s = (search l r ok d s, fullVisits d) := by
  induction d generalizing s with
  | zero => rfl
  | succ n ih => simp [measuredTree, search, fullVisits, ih, Nat.two_mul, Nat.add_assoc]

theorem path_work (step : Q → Q) (ok : Q → Bool) (d : Nat) (q : Q) :
    measuredPath step ok d q = (follow step ok d q, d+1) := by
  induction d generalizing q with
  | zero => rfl
  | succ n ih => simp [measuredPath, follow, ih]

theorem visits (n : Nat) : fullVisits n + 1 = 2^(n+1) := by
  induction n with
  | zero => decide
  | succ n ih => rw [fullVisits, Nat.pow_succ 2 (n+1), ← ih]; omega

example : fullVisits 7 = 255 ∧ fullVisits 10 = 2047 := by decide

-- Two pixels, identical geometry. Dropping the observed left pixel keeps
-- the incomplete cache key unchanged and adopts the wrong value.
private def pixel (mirror : Bool) (right : Bool) : Nat := if mirror == right then 1 else 0
private def leftPixel : Suffix Bool Nat Nat := .read false .done
example : covered (fun k => some (pixel true k)) ([] : List (Bool × Nat)) = true ∧
    covered (fun k => some (pixel true k)) (record (pixel false) leftPixel).1 = false ∧
    (record (pixel false) leftPixel).2 ≠ (record (pixel true) leftPixel).2 := by decide

-- The current observations agree, but the right successor has a distinct
-- future decision. Omitting the right-transition law loses the only success.
example : search (fun _ => false) (fun _ => true) id 1 false ≠
    follow (fun _ => false) id 1 false := by decide

#print axioms share_after_cancel
#print axioms deliver_twice
#print axioms stale
#print axioms retired_producer
#print axioms fenced
#print axioms duplicate_remote
#print axioms fold_search
#print axioms compose_stages
#print axioms shadow_sound
#print axioms tree_work
#print axioms path_work
#print axioms visits
end Kontinuum.CapabilitySharing
