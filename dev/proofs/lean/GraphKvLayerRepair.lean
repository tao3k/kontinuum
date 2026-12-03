-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace Kontinuum.GraphKvLayerRepair

/-- One fixed numerical binding. A hidden row includes the residual stream.
    Positions are absolute. A full causal layer can use lookback T-1. -/
structure Layer (T : Nat) (H K : Type) where
  lookback : Nat
  project : Fin T → H → K
  output : Fin T → H → (Fin T → K) → H
  locality : ∀ i h a b,
    (∀ j : Fin T, j.val ≤ i.val → i.val ≤ j.val + lookback → a j = b j) →
    output i h a = output i h b

inductive Stack (T : Nat) (H K : Type) where
  | input
  | layer (below : Stack T H K) (op : Layer T H K)

variable {T : Nat} {H K : Type}
abbrev Rows T H := Fin T → H

def reference (tokens : Rows T H) : Stack T H K → Rows T H
  | .input => tokens
  | .layer below op => fun i =>
    let h := reference tokens below
    op.output i (h i) (fun j => op.project j (h j))

def reach : Stack T H K → Nat
  | .input => 0
  | .layer below op => reach below + op.lookback

def marked (edit radius i : Nat) : Bool := decide (edit ≤ i ∧ i ≤ edit + radius)

/-- The token certificate fixes all positions except edit. Window composition
    transfers this equality through any number of deterministic layers. -/
theorem outside_eq (old new : Rows T H) (edit : Nat)
    (frame : ∀ i : Fin T, i.val ≠ edit → old i = new i)
    (s : Stack T H K) (i : Fin T) (clean : marked edit (reach s) i = false) :
    reference old s i = reference new s i := by
  induction s generalizing i with
  | input =>
    apply frame
    intro e
    simp [marked, reach, e] at clean
  | layer below op ih =>
    have safe (j : Fin T) (le : j.val ≤ i.val) (win : i.val ≤ j.val + op.lookback) :
        marked edit (reach below) j = false := by
      apply decide_eq_false
      intro hit
      have current : edit ≤ i.val ∧ i.val ≤ edit + (reach below + op.lookback) := by
        obtain ⟨_, _⟩ := hit
        constructor <;> omega
      simp [marked, reach, current] at clean
    dsimp [reference]
    rw [ih i (safe i (by omega) (by omega))]
    apply op.locality
    intro j le win
    rw [ih j (safe j le win)]

/-- The donor interface denotes already stored and version-qualified values.
    storedH may only be read at certified hidden checkpoints. All clean K/V
    rows needed by the full-image contract must be resident and addressable. -/
structure Donor (T : Nat) (H K : Type) where
  hasH : Stack T H K → Fin T → Bool
  storedH : Stack T H K → Fin T → H
  storedKV : Stack T H K → Layer T H K → Fin T → K

def mergeKV (op : Layer T H K) (bad : Fin T → Bool) (lower : Rows T H)
    (donor : Rows T K) (i : Fin T) := if bad i then op.project i (lower i) else donor i

/-- Requests flow down; full logical KV images and requested rows flow up.
    Missing hidden rows use a sentinel and have no observable consumer. -/
def repair (edit : Nat) (new : Rows T H) (d : Donor T H K) (unused : H) :
    (s : Stack T H K) → (Fin T → Bool) → Rows T H × List (Rows T K)
  | .input, need => (fun i => if need i then new i else unused, [])
  | .layer below op, need =>
    let s := Stack.layer below op
    let keep := fun i : Fin T => d.hasH s i && !marked edit (reach s) i
    let compute := fun i => need i && !keep i
    let bad := fun i : Fin T => marked edit (reach below) i
    let (h, images) := repair edit new d unused below (fun i => compute i || bad i)
    let kv := mergeKV op bad h (d.storedKV below op)
    (fun i => if !need i then unused else if keep i then d.storedH s i
              else op.output i (h i) kv, kv :: images)

def images (new : Rows T H) : Stack T H K → List (Rows T K)
  | .input => []
  | .layer below op => (fun i => op.project i (reference new below i)) :: images new below

theorem repair_exact (old new : Rows T H) (edit : Nat) (d : Donor T H K) (unused : H)
    (frame : ∀ i : Fin T, i.val ≠ edit → old i = new i)
    (held : ∀ s i, d.hasH s i = true → d.storedH s i = reference old s i)
    (pinned : ∀ s op (i : Fin T), marked edit (reach s) i = false →
      d.storedKV s op i = op.project i (reference old s i))
    (s : Stack T H K) (need : Fin T → Bool) :
    (∀ i, need i = true → (repair edit new d unused s need).1 i = reference new s i) ∧
    (repair edit new d unused s need).2 = images new s := by
  induction s generalizing need with
  | input => exact ⟨fun i hi => by simp [repair, reference, hi], rfl⟩
  | layer below op ih =>
    let s := Stack.layer below op
    let keep := fun i : Fin T => d.hasH s i && !marked edit (reach s) i
    let bad := fun i : Fin T => marked edit (reach below) i
    let wants := fun i => (need i && !keep i) || bad i
    let lower := repair edit new d unused below wants
    obtain ⟨rows, tables⟩ := ih wants
    have kv : mergeKV op bad lower.1 (d.storedKV below op) =
        fun i => op.project i (reference new below i) := by
      funext i
      cases h : bad i with
      | true => simp [mergeKV, h, lower, rows i (by simp [wants, h])]
      | false => simp only [mergeKV, h, Bool.false_eq_true, ↓reduceIte]
                 rw [pinned below op i h, outside_eq old new edit frame below i h]
    constructor
    · intro i hi
      change (if !need i then unused else if keep i then d.storedH s i
              else op.output i (lower.1 i) (mergeKV op bad lower.1 (d.storedKV below op))) = _
      cases hk : keep i with
      | false =>
        simp [hi, kv, lower, rows i (by simp [wants, hi, hk]), reference]
      | true =>
        obtain ⟨present, clean⟩ : d.hasH s i = true ∧ marked edit (reach s) i = false := by
          simpa [keep] using hk
        simpa [hi, hk] using (held s i present).trans (outside_eq old new edit frame s i clean)
    · change mergeKV op bad lower.1 (d.storedKV below op) :: lower.2 = _
      rw [kv, show lower.2 = images new below from tables]
      rfl

/-- Count row evaluations for the full-image/one-last-hidden-row contract.
    R is the nonempty suffix from the edit, L positive, c an interior cut.
    U is the last projection's dirty rows union the final output position. -/
def width (R w l : Nat) := min R (1 + l * (w - 1))
def envelope (R w L : Nat) := min R (width R w (L-1) + 1)
def kvRows (R w L : Nat) := ((List.range L).map (width R w)).sum
def hiddenRows (R w L : Nat) := (L-1) * envelope R w L + 1
def cutSaving (R w L c : Nat) := c * (envelope R w L - width R w c)
def interiorCuts (L : Nat) := (List.range L).drop 1
def bestSaving (R w L : Nat) := ((interiorCuts L).map (cutSaving R w L)).foldl max 0

/-- Position sets in the reverse pass are a prefix of the suffix and
    optionally its final row. The full set and its last row must not be
    counted twice. Walk layer boundaries once in each direction. -/
structure Demand where
  span : Nat
  lastRow : Bool

def Demand.size (d : Demand) (R : Nat) :=
  d.span + if d.lastRow && decide (d.span < R) then 1 else 0

structure Counts where
  kv : Nat := 0
  hidden : Nat := 0
  donorHiddenReads : Nat := 0
  deriving BEq, DecidableEq

def schedule (R : Nat) (lookbacks : List Nat) (cut : Option Nat) : Counts := Id.run do
  let mut width := 1
  let mut edges := []
  for (back, index) in lookbacks.zipIdx do
    let next := min R (width + back)
    edges := (index+1, width, next) :: edges
    width := next
  let mut need : Demand := ⟨0,true⟩
  let mut counts : Counts := {}
  for (layer, badKV, badH) in edges do
    let eval := if cut == some layer then
      { span := min need.span badH, lastRow := need.lastRow && decide (badH = R) : Demand }
      else need
    counts := ⟨counts.kv + badKV, counts.hidden + eval.size R,
               counts.donorHiddenReads + (need.size R - eval.size R)⟩
    need := { eval with span := max eval.span badKV }
  return counts

example : schedule 19 [2,2,2,2] none = ⟨16,25,0⟩ ∧
    schedule 19 [2,2,2,2] (some 2) = ⟨16,19,3⟩ ∧
    schedule 19 [2,2,2,2] (some 4) = ⟨16,21,1⟩ := by decide
#guard schedule 24576 (List.replicate 32 4095) none == ⟨700402,761857,0⟩
#guard schedule 24576 (List.replicate 32 4095) (some 3) == ⟨700402,724987,12290⟩

example : kvRows 19 3 4 = 16 ∧ hiddenRows 19 3 4 = 25 ∧ bestSaving 19 3 4 = 6 := by decide
example : kvRows 24576 4096 32 = 700402 ∧ hiddenRows 24576 4096 32 = 761857 ∧
    bestSaving 24576 4096 32 = 36870 ∧ cutSaving 24576 4096 32 3 = 36870 := by decide
example : kvRows 24576 24576 32 = 761857 ∧ hiddenRows 24576 24576 32 = 761857 ∧
    bestSaving 24576 24576 32 = 0 := by decide

end Kontinuum.GraphKvLayerRepair
