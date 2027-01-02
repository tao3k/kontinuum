-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.GraphKvCodedDelivery

/-- Exact storage bits, including packed scales and positions when part of the
    admitted representation. No floating-point operation occurs in transport. -/
theorem recover (a b : BitVec width) :
    (a ^^^ b) ^^^ b = a ∧ (a ^^^ b) ^^^ a = b := by
  constructor
  · simp [BitVec.xor_assoc]
  · rw [BitVec.xor_comm a b]
    simp [BitVec.xor_assoc]

theorem wrong_side (a b stale : BitVec width) :
    ((a ^^^ b) ^^^ stale = a) ↔ stale = b := by
  rw [← (BitVec.xor_right_inj (a ^^^ b) (x := stale) (y := b)), (recover a b).1]

/-- For fixed side information each output must have a distinguishable
    transcript. This lower bound applies to nonlinear encoders too. -/
theorem payload_lower {P M : Type} (encode : P → P → M) (left : M → P → P)
    (ok : ∀ a b, left (encode a b) b = a) (side x y : P)
    (same : encode x side = encode y side) : x = y := by
  rw [← ok x side, ← ok y side, same]

/-- If only one reverse holding edge is missing, the common transcript must
    distinguish the full pair. First decode A unaided, then give A to B's reader. -/
theorem broken_edge_lower {P M : Type} (encode : P → P → M) (left : M → P)
    (right : M → P → P) (l : ∀ a b, left (encode a b) = a)
    (r : ∀ a b, right (encode a b) a = b)
    (a b c d : P) (same : encode a b = encode c d) : a = c ∧ b = d := by
  have ac : a = c := by rw [← l a b, ← l c d, same]
  exact ⟨ac, by simpa [r, ac] using congrArg (fun m => right m c) same⟩

/-- For an (n+1)-cycle the first n readers know their successor's page.
    At fixed last page the transcript determines all n freely varying pages. -/
theorem cycle_lower {P M : Type} (n : Nat) (send : (Nat → P) → M)
    (read : Nat → M → P → P)
    (ok : ∀ w i, i < n → read i (send w) (w (i+1)) = w i)
    (u v : Nat → P) (same : send u = send v) (last : u n = v n) :
    ∀ i, i ≤ n → u i = v i := by
  have back (i : Nat) (lt : i < n) (h : u (i+1) = v (i+1)) : u i = v i := by
    rw [← ok u i lt, ← ok v i lt, same, h]
  intro i hi
  have descend (d : Nat) (hd : d ≤ n) : u (n-d) = v (n-d) := by
    induction d with
    | zero => simpa using last
    | succ d ih =>
      apply back (n-(d+1)) (by omega)
      have next : n-(d+1)+1 = n-d := by omega
      rw [next]
      exact ih (by omega)
  have h := descend (n-i) (by omega)
  simpa [Nat.sub_sub_self hi] using h

/-- Broadcast one difference for each non-pivot page. A reader owning any
    such page can reconstruct the pivot, then every page in the coding group.
    A reader owning the pivot applies the second inverse directly. -/
theorem cycle_delivery (pivot : BitVec width) (page : I → BitVec width) (owned target : I) :
    let messages := fun i => page i ^^^ pivot
    let recoveredPivot := messages owned ^^^ page owned
    recoveredPivot = pivot ∧ messages target ^^^ recoveredPivot = page target := by
  dsimp
  rw [(recover (page owned) pivot).2]
  exact ⟨rfl, (recover (page target) pivot).1⟩

/-- A pure observation may be evaluated at the page owner. A reply sent before
    the query must suffice for every later legal observation on the same cut. -/
theorem reply_iff {P Q M V : Type} [Inhabited V] (send : P → M) (observe : Q → P → V) :
    (∃ read : Q → M → V, ∀ q p, read q (send p) = observe q p) ↔
      ∀ p t, send p = send t → ∀ q, observe q p = observe q t := by
  constructor
  · rintro ⟨read, ok⟩ p t eq q
    rw [← ok q p, ← ok q t, eq]
  · intro consistent
    classical
    refine ⟨fun q m => if h : ∃ p, send p = m then observe q h.choose else default, ?_⟩
    intro q p
    have h : ∃ t, send t = send p := ⟨p, rfl⟩
    simp only [dite_eq_left h]
    exact consistent _ _ h.choose_spec q

/-- If every coordinate remains observable, a reply sent before the address
    is known must distinguish complete pages. With the address at the owner,
    a one-bit value suffices for this read and its original continuation. -/
theorem late_projection_lower {I M : Type} (send : (I → Bool) → M) (read : I → M → Bool)
    (ok : ∀ i p, read i (send p) = p i) (p t : I → Bool)
    (same : send p = send t) : p = t := by
  funext i
  rw [← ok i p, ← ok i t, same]

theorem early_projection {I S R : Type} (i : I) (page : I → Bool) (s : S)
    (finish : S → Bool → R) (ownerPage : I → Bool) (bound : ownerPage i = page i) :
    finish s (ownerPage i) = finish s (page i) := congrArg (finish s) bound

/-- Same request/reply envelopes, one remote dependency, no packet rounding.
    Include any incremental queue and execution delay at the owner in ticks.
    Multiplication by a positive rate converts time to equivalent bytes. -/
theorem observer_threshold (envelopes address reply pageBytes extraTicks rate : Nat) :
    envelopes + address + reply + extraTicks*rate < envelopes + pageBytes ↔
      address + reply + extraTicks*rate < pageBytes := by omega

/-- One shared trunk, two independent leaf deliveries. Common work is supplied
    by the caller. 'extra' includes formation, leases, encoding, decoding and
    incremental destination costs. Copies counts traversals of the bottleneck. -/
theorem trunk_threshold (common trunk extra : Nat) :
    common + trunk + extra < common + 2*trunk ↔ extra < trunk := by omega

theorem duplicate_trunk (common trunk extra : Nat) :
    common + 2*trunk ≤ common + 2*trunk + extra := by omega

theorem placement_threshold (waves setup refresh perWave saved : Nat) :
    setup + refresh + waves*perWave < waves*saved ↔
      setup + refresh < waves*(saved-perWave) := by
  by_cases h : perWave ≤ saved
  · have eq := congrArg (fun rate => waves*rate) (Nat.sub_add_cancel h)
    simp only [Nat.mul_add] at eq
    omega
  · have le := Nat.mul_le_mul_left waves (Nat.le_of_lt (Nat.lt_of_not_ge h))
    have zero : saved-perWave = 0 := by omega
    rw [zero, Nat.mul_zero]
    omega

/-- Debit every candidate lookup, including the ones rejected by the join.
    A successful join here avoids 8 gross units before the lookup fee of 2. -/
def indexed (n hits : Nat) := 18 + 2*n + 42*hits + 50*(n-hits)

def onDemand (n hits fee : Nat) := fee*n + 42*hits + 50*(n-hits)

theorem index_vs_lookup (n hits fee : Nat) :
    indexed n hits < onDemand n hits fee ↔ 18 + 2*n < fee*n := by
  unfold indexed onDemand
  omega

theorem lookup_vs_raw (n hits fee : Nat) (h : hits ≤ n) :
    onDemand n hits fee < 50*n ↔ fee*n < 8*hits := by
  unfold onDemand
  omega

theorem index_threshold (n hits : Nat) (h : hits ≤ n) :
    indexed n hits < 50*n ↔ 18 + 2*n < 8*hits := by
  unfold indexed
  omega

def rawTimes (first second wire leaf : Nat) :=
  (first+wire+leaf, max second (first+wire)+wire+leaf)
def codedTime (first second joined encode wire leaf decode : Nat) :=
  max joined (max first second) + encode + wire + leaf + decode

theorem deadlines :
    rawTimes 1 1 3 1 = (5,8) ∧ codedTime 1 1 1 1 3 1 1 = 7 ∧
    rawTimes 1 4 3 1 = (5,8) ∧ codedTime 1 4 4 1 3 1 1 = 10 := by decide

theorem invoices :
    indexed 12 5 = 602 ∧ indexed 12 6 = 594 ∧ indexed 12 12 = 546 ∧
    indexed 12 0 = 642 ∧ 12*50 = 600 ∧
    2*32 + 4096 = 4160 ∧ 2*32 + 2 + 1 = 67 ∧
    onDemand 12 6 3 = 588 ∧ onDemand 12 5 3 = 596 := by decide

#print axioms recover
#print axioms wrong_side
#print axioms payload_lower
#print axioms broken_edge_lower
#print axioms cycle_lower
#print axioms cycle_delivery
#print axioms reply_iff
#print axioms late_projection_lower
#print axioms early_projection
#print axioms observer_threshold
#print axioms trunk_threshold
#print axioms duplicate_trunk
#print axioms placement_threshold
#print axioms index_threshold
#print axioms index_vs_lookup
#print axioms lookup_vs_raw
#print axioms deadlines
#print axioms invoices

def stdSubstratePlatformPortCapAdmissible (sliceCount : Nat)
    (badGenOrWrongCapAdmitted portCapSealed : Bool) : Bool :=
  decide (sliceCount = 8) && (!badGenOrWrongCapAdmitted) && portCapSealed

theorem stdSubstratePlatformPortCapAdmissibleFailClosed (sliceCount : Nat)
    (badGenOrWrongCapAdmitted portCapSealed : Bool)
    (h : stdSubstratePlatformPortCapAdmissible sliceCount badGenOrWrongCapAdmitted portCapSealed = true) :
    sliceCount = 8 ∧ badGenOrWrongCapAdmitted = false ∧ portCapSealed = true := by
  unfold stdSubstratePlatformPortCapAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

private def buggySubstratePlatformPortCapStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_bad_gen_or_wrong_cap", (0, false))]
  | _ => []

private def buggySubstratePlatformPortCapSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggySubstratePlatformPortCapStep

theorem backwardSearchRefutesSubstratePlatformPortCapBadGenOrWrongCap :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggySubstratePlatformPortCapSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_bad_gen_or_wrong_cap", (0, false))] },
   by rfl, rfl⟩

private def fixedSubstratePlatformPortCapStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepPort", (1, true))]
  | _ => []

private def fixedSubstratePlatformPortCapSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedSubstratePlatformPortCapStep

theorem backwardSearchProvesSubstratePlatformPortCapBadGenOrWrongCapUnreachable :
    (LeanPoo.Verification.backwardSearch fixedSubstratePlatformPortCapSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard stdSubstratePlatformPortCapAdmissible 8 false true == true
#guard stdSubstratePlatformPortCapAdmissible 8 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: stdSubstratePlatformPortCapSafetyEntry
  proves: [
    observer_threshold,
    trunk_threshold,
    duplicate_trunk,
    placement_threshold,
    index_vs_lookup,
    lookup_vs_raw,
    index_threshold,
    deadlines,
    invoices,
    stdSubstratePlatformPortCapAdmissibleFailClosed,
    backwardSearchRefutesSubstratePlatformPortCapBadGenOrWrongCap,
    backwardSearchProvesSubstratePlatformPortCapBadGenOrWrongCapUnreachable
  ]

end Kontinuum.GraphKvCodedDelivery
