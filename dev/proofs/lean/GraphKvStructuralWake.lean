-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.GraphKvStructuralWake

/-- Interned keys denote the complete immutable origin tuple under its equality
    contract. Directory identity and the two independent binding checks remain
    distinct operands. Authority to observe this predicate is a precondition. -/
structure Input where
  sourceDir : Nat
  targetDir : Nat
  declared : Nat
  observed : Nat
  sourceBound : Bool
  targetBound : Bool
  deriving DecidableEq

def related (p : Input) : Bool :=
  p.sourceBound && p.targetBound && decide (p.sourceDir ≠ p.targetDir) &&
    decide (p.declared = p.observed)

theorem early_negative (p : Input) (h : p.sourceDir = p.targetDir) : related p = false := by
  simp [related, h]

theorem complete_match (p : Input) : related p = true ↔
    p.sourceBound = true ∧ p.targetBound = true ∧ p.sourceDir ≠ p.targetDir ∧
    p.declared = p.observed := by simp [related, and_assoc]

/-- A projection retaining only the two directories and origin keys cannot
    certify acceptance. A second physical binding can fail its own checks. -/
theorem alias_counterexample :
    let p : Input := ⟨0,1,4,4,true,true⟩
    related p ≠ related {p with targetBound := false} := by decide

/-- Count genuinely available single-stage opportunities; missing or occupied
    slots are absent from the list. Half-open intervals also allow idle gaps. -/
def slots (times : List Nat) (start stop : Nat) : Nat :=
  times.countP (fun t => decide (start ≤ t ∧ t < stop))

theorem split_slots (ts : List Nat) (a b d : Nat) (hab : a ≤ b) (hbd : b ≤ d) :
    slots ts a d = slots ts a b + slots ts b d := by
  induction ts with
  | nil => rfl
  | cons t ts ih =>
    by_cases ha : a ≤ t <;> by_cases hb : b ≤ t <;> by_cases hd : t < d <;>
      simp_all [slots] <;> omega

/-- For a serial prefix with a legal checkpoint at each unit step. The same
    receipt deadline and the same physical opportunities are given to both. -/
theorem useful_lead (ts : List Nat) (early native deadline work : Nat)
    (he : early ≤ native) (hn : native ≤ deadline) :
    min work (slots ts early deadline) - min work (slots ts native deadline) =
      min (slots ts early native) (work - slots ts native deadline) := by
  rw [split_slots ts early native deadline he hn]
  omega

theorem native_tie (ts : List Nat) (t deadline work : Nat) :
    min work (slots ts t deadline) - min work (slots ts t deadline) = 0 := Nat.sub_self _

/-- If an independently addressable subscriber receives no update, it keeps
    its old observation. Updates install the correct new observation. -/
def installed {I V : Type} (old fresh : I → V) (notify : I → Bool) (i : I) :=
  if notify i then fresh i else old i

theorem least_wakes {I V : Type} (old fresh : I → V) (notify : I → Bool) :
    (∀ i, installed old fresh notify i = fresh i) ↔
      ∀ i, old i ≠ fresh i → notify i = true := by
  constructor
  · intro correct i changed
    cases h : notify i with
    | false => exact False.elim (changed (by simpa [installed, h] using correct i))
    | true => rfl
  · intro cover i
    cases h : notify i with
    | true => simp [installed, h]
    | false =>
      by_cases same : old i = fresh i
      · simpa [installed, h] using same
      · have conflict := cover i same
        simp [h] at conflict

/-- Stable guard combines demand, scoped authorization and all other join
    predicates. A subscriber has exactly one declared origin key. -/
def observes (guard : Bool) (declared target : Nat) : Bool :=
  guard && decide (declared = target)

theorem changed_buckets (guard : Bool) (declared old fresh : Nat) (different : old ≠ fresh) :
    observes guard declared old ≠ observes guard declared fresh ↔
      guard = true ∧ (declared = old ∨ declared = fresh) := by
  cases guard <;> by_cases a : declared = old <;> by_cases b : declared = fresh <;>
    simp_all [observes]

/-- Switch from an empty bucket to an arbitrary subscribed bucket. If an
    owner must report the exact affected IDs without rereading subscriptions,
    even this single switch distinguishes all possible memberships. -/
theorem membership_lower {I S : Type} (save : (I → Bool) → S) (affected : S → I → Bool)
    (correct : ∀ members i, affected (save members) i = members i)
    (a b : I → Bool) (same : save a = save b) : a = b := by
  funext i
  rw [← correct a i, ← correct b i, same]

/-- A valid fresh ticket for the same relation can carry a new receipt. -/
theorem receipt_counterexample :
    observes true 4 4 = true ∧ ((true, 7) : Bool × Nat) ≠ (true, 8) := by decide

structure UseCut where
  task : Nat
  sourceVer : Nat
  targetVer : Nat
  sourceGrant : Nat
  targetGrant : Nat
  plan : Nat
  deriving DecidableEq

def mayDeliver (current prepared : UseCut) (live received : Bool) (ticket expected : Nat) : Bool :=
  live && received && decide (ticket = expected) && decide (current = prepared)

theorem delivery_cut (current prepared : UseCut) (live received : Bool) (ticket expected : Nat) :
    mayDeliver current prepared live received ticket expected = true ↔
      live = true ∧ received = true ∧ ticket = expected ∧ current = prepared := by
  simp [mayDeliver, and_assoc]

def packed (waves changed : Nat) := waves * (96 + changed)
def wordDirectory (waves occupied changed : Nat) := waves * (4 + 7*occupied + changed)
def postings (waves candidates : Nat) := waves * (2 + 2*candidates)
def dedicated (waves candidates rekeys : Nat) := 2048 + 4*rekeys + 4*waves + postings waves candidates

theorem sparse_threshold (waves common : Nat) :
    common + dedicated waves 4 6 < common + packed waves 4 ↔ 25 ≤ waves := by
  simp only [dedicated, postings, packed]
  omega

theorem directory_thresholds (waves common : Nat) :
    (common + dedicated waves 4 6 < common + wordDirectory waves 1 4 ↔ 2073 ≤ waves) ∧
    (common + dedicated waves 4 6 < common + wordDirectory waves 4 4 ↔ 95 ≤ waves) := by
  simp only [dedicated, postings, wordDirectory]
  constructor <;> omega

/-- One aborted dispatch rents the dedicated table. Only its subscription
    cursor has a gap. Mark incomplete, rebuild all entries, then validate and
    install the repaired cursor. Source reconciliation is common to both. -/
theorem repair_threshold (waves common : Nat) :
    common + dedicated waves 4 6 + 4 + (1+2048+2) < common + packed waves 4 ↔
    48 ≤ waves := by
  simp only [dedicated, postings, packed]
  omega

theorem existing_postings (waves candidates rekeys common : Nat) :
    common + postings waves candidates < common + dedicated waves candidates rekeys := by
  unfold dedicated
  omega

theorem dense_control (waves common : Nat) (h : 0 < waves) :
    common + packed waves 200 < common + postings waves 200 := by
  simp only [packed, postings]
  omega

#print axioms early_negative
#print axioms complete_match
#print axioms alias_counterexample
#print axioms split_slots
#print axioms useful_lead
#print axioms native_tie
#print axioms least_wakes
#print axioms changed_buckets
#print axioms membership_lower
#print axioms receipt_counterexample
#print axioms delivery_cut
#print axioms sparse_threshold
#print axioms directory_thresholds
#print axioms repair_threshold
#print axioms existing_postings
#print axioms dense_control

def runtimeFastRpcEncodeAdmissible (opcodeCount : Nat)
    (oobSlotOrShortVecAdmitted encodeSealed : Bool) : Bool :=
  decide (opcodeCount = 16) && (!oobSlotOrShortVecAdmitted) && encodeSealed

theorem runtimeFastRpcEncodeAdmissibleFailClosed (opcodeCount : Nat)
    (oobSlotOrShortVecAdmitted encodeSealed : Bool)
    (h : runtimeFastRpcEncodeAdmissible opcodeCount oobSlotOrShortVecAdmitted encodeSealed = true) :
    opcodeCount = 16 ∧ oobSlotOrShortVecAdmitted = false ∧ encodeSealed = true := by
  unfold runtimeFastRpcEncodeAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

private def buggyFastRpcEncodeStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_oob_slot_or_short_vec", (0, false))]
  | _ => []

private def buggyFastRpcEncodeSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyFastRpcEncodeStep

theorem backwardSearchRefutesFastRpcEncodeOobOrShortVec :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyFastRpcEncodeSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_oob_slot_or_short_vec", (0, false))] },
   by rfl, rfl⟩

private def fixedFastRpcEncodeStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepEncode", (1, true))]
  | _ => []

private def fixedFastRpcEncodeSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedFastRpcEncodeStep

theorem backwardSearchProvesFastRpcEncodeOobOrShortVecUnreachable :
    (LeanPoo.Verification.backwardSearch fixedFastRpcEncodeSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard runtimeFastRpcEncodeAdmissible 16 false true == true
#guard runtimeFastRpcEncodeAdmissible 16 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: runtimeFastRpcEncodeSafetyEntry
  proves: [
    early_negative,
    complete_match,
    alias_counterexample,
    split_slots,
    useful_lead,
    native_tie,
    changed_buckets,
    receipt_counterexample,
    delivery_cut,
    sparse_threshold,
    directory_thresholds,
    repair_threshold,
    existing_postings,
    dense_control,
    runtimeFastRpcEncodeAdmissibleFailClosed,
    backwardSearchRefutesFastRpcEncodeOobOrShortVec,
    backwardSearchProvesFastRpcEncodeOobOrShortVecUnreachable
  ]

end Kontinuum.GraphKvStructuralWake
