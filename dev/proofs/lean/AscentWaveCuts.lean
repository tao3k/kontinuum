-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.AscentWaveCuts

/-- Costs and timestamps are in one integer unit, frozen for this problem.
An edge represents an already semantically qualified contiguous wave. -/
structure Quote where
  ready : Nat
  ticks : Nat
  stop : Nat
  peak : Nat
  deriving DecidableEq, Repr

def finish (q : Quote) (t : Nat) := max t q.ready + q.ticks
def fits (cap : Nat) (q : Quote) (t : Nat) := q.peak ≤ cap ∧ finish q t < q.stop
abbrev Edges := Nat → Nat → Quote → Prop
abbrev Labels := Nat → Option Nat

/-- Reference semantics retains every feasible arrival from every partition. -/
inductive Arrival (edge : Edges) (cap : Nat) : Nat → Nat → Prop where
  | start : Arrival edge cap 0 0
  | wave (prior : Arrival edge cap i t) (forward : i < j) (quote : edge i j q)
      (legal : fits cap q t) : Arrival edge cap j (finish q t)

theorem earlier (q : Quote) (le : s ≤ t) (can : fits cap q t) :
    fits cap q s ∧ finish q s ≤ finish q t := by
  have h : finish q s ≤ finish q t := by
    unfold finish
    omega
  exact ⟨⟨can.1, Nat.lt_of_le_of_lt h can.2⟩, h⟩

/-- Two separately checkable facts about the settled relation. Closure ranges
over every admitted edge in the pinned snapshot, not just a proposed path.
Every non-origin label also has a tight incoming edge from a smaller cut. -/
structure Certificate (edge : Edges) (cap : Nat) (tab : Labels) : Prop where
  start : tab 0 = some 0
  relax : ∀ i j t q, i < j → tab i = some t → edge i j q → fits cap q t →
    ∃ s, tab j = some s ∧ s ≤ finish q t
  tight : ∀ j s, tab j = some s →
    (j = 0 ∧ s = 0) ∨ ∃ i t q, i < j ∧ tab i = some t ∧ edge i j q ∧
      fits cap q t ∧ s = finish q t

theorem lower (c : Certificate edge cap tab) (path : Arrival edge cap j t) :
    ∃ s, tab j = some s ∧ s ≤ t := by
  induction path with
  | start => exact ⟨0,c.start,Nat.le_refl _⟩
  | wave path forward quote legal ih =>
    obtain ⟨s, hs, le⟩ := ih
    obtain ⟨ok, faster⟩ := earlier _ le legal
    obtain ⟨v, hv, best⟩ := c.relax _ _ _ _ forward hs quote ok
    exact ⟨v, hv, Nat.le_trans best faster⟩

theorem realized (c : Certificate edge cap tab) (h : tab j = some s) :
    Arrival edge cap j s := by
  induction j using Nat.strongRecOn generalizing s with
  | ind j ih =>
    rcases c.tight j s h with ⟨rfl,rfl⟩ | ⟨i,t,q,ij,old,quote,ok,rfl⟩
    · exact .start
    · exact .wave (ih i ij old) ij quote ok

/-- An exact characterization of the entire rule result, including an
unreachable destination. It also gives a correctness criterion for a
specialized one-pass reducer that never runs ASCENT in a GPU kernel. -/
theorem exact_table :
    Certificate edge cap tab ↔
      (∀ j s, tab j = some s → Arrival edge cap j s) ∧
      (∀ j t, Arrival edge cap j t → ∃ s, tab j = some s ∧ s ≤ t) := by
  constructor
  · intro c
    exact ⟨fun _ _ h => realized c h, fun _ _ h => lower c h⟩
  · rintro ⟨actual, best⟩
    obtain ⟨s,hs,zero⟩ := best 0 0 .start
    have z : s = 0 := by omega
    refine ⟨z ▸ hs, ?_, ?_⟩
    · intro i j t q ij hi e ok
      exact best _ _ (.wave (actual i t hi) ij e ok)
    · intro j v hv
      cases actual j v hv with
      | start => exact Or.inl ⟨rfl,rfl⟩
      | @wave i t j q path ij e ok =>
        obtain ⟨u,hu,ut⟩ := best i t path
        obtain ⟨legal, le⟩ := earlier q ut ok
        obtain ⟨w,hw,upper⟩ := best j _ (.wave (actual i u hu) ij e legal)
        rw [hv] at hw
        cases hw
        exact Or.inr ⟨i,u,q,ij,hu,e,legal,Nat.le_antisymm upper le⟩

theorem no_plan (c : Certificate edge cap tab) :
    tab j = none ↔ ¬ ∃ t, Arrival edge cap j t := by
  constructor
  · rintro h ⟨t,p⟩
    obtain ⟨s,hs,_⟩ := lower c p
    simp [h] at hs
  · intro h
    cases htab : tab j with
    | none => rfl
    | some t => exact False.elim (h ⟨t,realized c htab⟩)

/-- In a sweep with end cut j, store one last-use stamp per physical page.
Zero means absent and a use at row r writes r+1. The fact provider supplies
all touches at the immutable revision. Multiple aliases share a page key. -/
def stamp (uses : Nat → Bool) : Nat → Nat
  | 0 => 0
  | j+1 => if uses j then j+1 else stamp uses j

theorem page_needed (uses : Nat → Bool) (i j : Nat) :
    i < stamp uses j ↔ ∃ r, i ≤ r ∧ r < j ∧ uses r = true := by
  induction j with
  | zero => simp [stamp]
  | succ j ih =>
    by_cases hit : uses j = true
    · simp only [stamp, hit, ite_true]
      constructor
      · intro h
        exact ⟨j, by omega, by omega, hit⟩
      · rintro ⟨r, lo, hi, _⟩
        omega
    · simp only [stamp, hit, Bool.false_eq_true, ite_false]
      rw [ih]
      constructor
      · rintro ⟨r,lo,hi,on⟩
        exact ⟨r,lo,by omega,on⟩
      · rintro ⟨r,lo,hi,on⟩
        have neq : r ≠ j := fun eq => hit (eq ▸ on)
        exact ⟨r,lo,by omega,on⟩

/-- The same index tracks the last unknown row. A sealed but empty inventory
is a legitimate row and does not advance this stamp. -/
theorem sealed_interval (missing : Nat → Bool) (i j : Nat) :
    stamp missing j ≤ i ↔ ∀ r, i ≤ r → r < j → missing r = false := by
  constructor
  · intro le r lo hi
    cases h : missing r with
    | false => rfl
    | true =>
      have lt := (page_needed missing i j).2 ⟨r,lo,hi,h⟩
      omega
  · intro closed
    apply Nat.le_of_not_gt
    intro lt
    obtain ⟨r,lo,hi,on⟩ := (page_needed missing i j).1 lt
    simp [closed r lo hi] at on

/-- Count distinct candidate intervals by their right endpoint. For m rows
there are m new intervals. With no forced cuts each additional interior
boundary doubles the number of complete partitions. -/
def intervals : Nat → Nat
  | 0 => 0
  | n+1 => intervals n + (n+1)

theorem interval_count (n : Nat) : 2 * intervals n = n * (n+1) := by
  induction n with
  | zero => rfl
  | succ n ih =>
    rw [intervals, Nat.mul_add, ih, Nat.succ_mul n (n+1+1), Nat.mul_succ n (n+1)]
    omega

def cutMasks : Nat → List (List Bool)
  | 0 => [[]]
  | n+1 => (cutMasks n).map (false :: ·) ++ (cutMasks n).map (true :: ·)

theorem cuts_count (n : Nat) : (cutMasks n).length = 2^n := by
  induction n with
  | zero => rfl
  | succ n ih => simp [cutMasks, ih, Nat.pow_succ, Nat.mul_two]

-- Under equal future state, the earlier arrival wins. Ignoring retained
-- weights merges different states and can reverse the preferred plan.
example : 2 < 4 ∧ 4 + 1 < 2 + 12 := by decide
example : 2^19 = 524288 ∧ intervals 20 = 210 ∧ 100 * intervals 20 < 2^19 := by decide

#print axioms exact_table
#print axioms no_plan
#print axioms page_needed
#print axioms sealed_interval
#print axioms interval_count
#print axioms cuts_count

/-! ## Code-Bound LeanPoo Contract for `compiler/ascent-scheduler/objects.ss` -/

def schedTxValid (status tier flag eta cap : Int) : Bool :=
  (status == 0 || status == 1 || status == 2) &&
  (tier == 0 || tier == 1 || tier == 2) &&
  (flag == 0 || flag == 1) &&
  (eta ≥ 0) && (cap > 0)

theorem ascent_scheduler_edb_tx_validation_fail_closed :
    schedTxValid 0 0 1 500 8 = true ∧
    schedTxValid 9 0 1 500 8 = false ∧
    schedTxValid 0 3 1 500 8 = false ∧
    schedTxValid 0 0 2 500 8 = false ∧
    schedTxValid 0 0 1 (-1) 8 = false ∧
    schedTxValid 0 0 1 500 0 = false := by
  decide

private def buggyAscentStep :
    (Nat × Int × Bool) → List (String × (Nat × Int × Bool))
  | (0, 8, false) => [("admitValidWave", (1, 8, false))]
  | (1, 8, false) => [("buggy_admit_corrupted_status_zero_cap_or_invalidated_branch", (1, 0, true))]
  | _ => []

private def buggyAscentSys :
    LeanPoo.Verification.BackwardSystem (Nat × Int × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 8, false))
    [(0, 8, false), (1, 8, false), (1, 0, true)]
    buggyAscentStep

theorem backward_search_refutes_ascent_invalid_tx_or_blocked_bypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyAscentSys [(1, 0, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (0, 8, false)
          , steps := [("admitValidWave", (1, 8, false)),
                      ("buggy_admit_corrupted_status_zero_cap_or_invalidated_branch", (1, 0, true))] },
          by native_decide, rfl⟩

private def fixedAscentStep :
    (Nat × Int × Bool) → List (String × (Nat × Int × Bool))
  | (0, 8, false) => [("admitValidWave", (1, 8, false))]
  | (1, 8, false) => [("rejectMalformedTx", (1, 8, false))]
  | _ => []

private def fixedAscentSys :
    LeanPoo.Verification.BackwardSystem (Nat × Int × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 8, false))
    [(0, 8, false), (1, 8, false), (1, 0, true)]
    fixedAscentStep

theorem backward_search_fixed_ascent_scheduler_exhausts :
    (LeanPoo.Verification.backwardSearch fixedAscentSys [(1, 0, true)] 6 32).isRefuted = false :=
  rfl

private def exportedAscentAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggyAscentSys [(1, 0, true)] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("stage", Lean.Json.num s.1),
           ("nodeCap", Lean.Json.num s.2.1),
           ("unsafeAdmission", Lean.Json.bool s.2.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedAscentAttackJson).isOk == true
#guard (exportedAscentAttackJson.splitOn "buggy_admit_corrupted_status_zero_cap_or_invalidated_branch").length > 1

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  ascentSchedulerWaveFormationAndInvalidationSafetyEntry
  proves: [interval_count,
           cuts_count,
           ascent_scheduler_edb_tx_validation_fail_closed,
           backward_search_refutes_ascent_invalid_tx_or_blocked_bypass,
           backward_search_fixed_ascent_scheduler_exhausts]

end Kontinuum.AscentWaveCuts
