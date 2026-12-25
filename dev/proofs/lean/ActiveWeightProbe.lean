-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.ActiveWeightProbe

/-- Four disjoint cells of one page inventory at a decision cut. -/
structure Inventory where
  activeResident : Nat
  activeAbsent : Nat
  coldResident : Nat
  coldAbsent : Nat

def Inventory.total (s : Inventory) :=
  s.activeResident + s.activeAbsent + s.coldResident + s.coldAbsent
def Inventory.cold (s : Inventory) := s.coldResident + s.coldAbsent
def Inventory.resident (s : Inventory) := s.activeResident + s.coldResident

theorem bounds (s : Inventory) :
    s.resident - s.cold ≤ s.activeResident ∧
    s.activeResident ≤ min s.resident (s.total - s.cold) := by
  simp [Inventory.resident, Inventory.cold, Inventory.total, Nat.le_min]
  omega

/-- Every integer in this interval is attainable with exactly the same totals. -/
theorem attainable (u c r a : Nat) (hc : c ≤ u)
    (lo : r - c ≤ a) (hi : a ≤ min r (u-c)) :
    ∃ s : Inventory, s.total = u ∧ s.cold = c ∧ s.resident = r ∧ s.activeResident = a := by
  rw [Nat.le_min] at hi
  refine ⟨⟨a, u-c-a, r-a, c-(r-a)⟩, ?_⟩
  simp only [Inventory.total, Inventory.cold, Inventory.resident]
  have hca : r-a ≤ c := by omega
  have hhot := Nat.add_sub_of_le hi.2
  have hcold := Nat.add_sub_of_le hca
  have hr2 := Nat.add_sub_of_le hi.1
  refine ⟨?_, hcold, hr2, trivial⟩
  rw [hhot, Nat.add_assoc, hcold, Nat.sub_add_cancel hc]

/-- Characterizes every scalar that can safely cap all inventories consistent
    with the observations, including the governor's sampled-peak candidate. -/
theorem safe_charge_iff (u c r charge : Nat) (hc : c ≤ u) (hr : r ≤ u) :
    (∀ s : Inventory, s.total = u → s.cold = c → s.resident = r →
      s.activeResident ≤ charge) ↔ min r (u-c) ≤ charge := by
  constructor
  · intro valid
    have lo : r-c ≤ min r (u-c) := Nat.le_min.mpr
      ⟨Nat.sub_le .., Nat.sub_le_sub_right hr c⟩
    obtain ⟨s, hu, hcold, hres, ha⟩ := attainable u c r _ hc lo (Nat.le_refl _)
    simpa [ha] using valid s hu hcold hres
  · intro safe s hu hcold hres
    have upper := (bounds s).2
    rw [hu, hcold, hres] at upper
    exact Nat.le_trans upper safe

/-- The caller supplies the eligible page count from the range index. The page
    reader is invoked only when the two completions could disagree. -/
def probe (limit seen : Nat) (pending : Nat) (readPage : Nat → Bool) : Bool × Nat :=
  match pending with
  | 0 => (decide (limit ≤ seen), 0)
  | n + 1 =>
    if limit ≤ seen then (true, 0)
    else if seen + n + 1 < limit then (false, 0)
    else
      let next := probe limit (seen + (readPage n).toNat) n readPage
      (next.1, next.2 + 1)

def ones (readPage : Nat → Bool) : Nat → Nat
  | 0 => 0
  | n + 1 => (readPage n).toNat + ones readPage n

theorem ones_le (f : Nat → Bool) (n : Nat) : ones f n ≤ n := by
  induction n with
  | zero => exact Nat.le_refl 0
  | succ n ih => cases h : f n <;> simp [ones,h] <;> omega

theorem probe_exact (limit seen n : Nat) (f : Nat → Bool) :
    ((probe limit seen n f).1 = true ↔ limit ≤ seen + ones f n) ∧
    (probe limit seen n f).2 ≤ n := by
  induction n generalizing seen with
  | zero => simp [probe, ones]
  | succ n ih =>
    have bound := ones_le f (n+1)
    simp only [probe, ones]
    split
    next h =>
      have yes : limit ≤ seen + ((f n).toNat + ones f n) := by omega
      simp [yes]
    next =>
      split
      next h =>
        simp only [ones] at bound
        have no : ¬ limit ≤ seen + ((f n).toNat + ones f n) := by omega
        simp [no]
      next =>
        obtain ⟨value, length⟩ := ih (seen + (f n).toNat)
        constructor
        · simpa only [Nat.add_assoc] using value
        · omega

theorem constant_ones (n : Nat) :
    ones (fun _ => false) n = 0 ∧ ones (fun _ => true) n = n := by
  induction n with
  | zero => decide
  | succ n ih => simp [ones, ih.1, ih.2, Nat.add_comm]

/-- A governor with multiple ordered watermarks can stop at exactly this
    frontier. Constant all-clear or all-set remaining pages realize both
    endpoints, so using a tighter answer requires more information. -/
theorem settled_band_iff (band : Nat → Nat) (mono : ∀ i j, i ≤ j → band i ≤ band j)
    (seen n : Nat) :
    (∀ f : Nat → Bool, band (seen + ones f n) = band seen) ↔
    band seen = band (seen+n) := by
  constructor
  · intro allPages
    simpa only [(constant_ones n).2] using (allPages (fun _ => true)).symm
  · intro ends f
    apply Nat.le_antisymm
    · rw [ends]
      exact mono _ _ (Nat.add_le_add_left (ones_le f n) seen)
    · exact mono _ _ (Nat.le_add_right ..)

/-- The all-absent and all-resident completions witness that a threshold
    decision is still underdetermined by the current observations. -/
theorem undecided (seen n limit : Nat) (lo : seen < limit) (hi : limit ≤ seen+n) :
    (probe limit seen n (fun _ => false)).1 = false ∧
    (probe limit seen n (fun _ => true)).1 = true := by
  constructor
  · have h := (probe_exact limit seen n (fun _ => false)).1
    rw [(constant_ones n).1, Nat.add_zero] at h
    cases hval : (probe limit seen n (fun _ => false)).1 <;> simp_all <;> omega
  · apply (probe_exact ..).1.mpr
    simpa only [(constant_ones n).2] using hi

-- A sampled high-water mark can be smaller than the mapped universe.
example : let s : Inventory := ⟨4350, 420, 0, 300⟩
          220 + min s.resident (4400 - s.cold) < 4516 ∧
          4516 ≤ 220 + s.activeResident ∧ s.total = 5070 := by decide

/-- One record per distinct backing page in one mapping epoch. Each user is
    its distance from the end (last layer = 1). Incomplete/protected pages
    are excluded by the owner before constructing the histogram. -/
def requiredDepth : List Nat → Nat
  | [] => 0
  | d :: ds => max d (requiredDepth ds)

theorem all_users_in_tail (users : List Nat) (k : Nat) :
    requiredDepth users ≤ k ↔ ∀ d ∈ users, d ≤ k := by
  induction users with
  | nil => simp [requiredDepth]
  | cons d ds ih => simp [requiredDepth, Nat.max_le, ih]

/-- Sum the bucket at each depth from one through k. Entries of depth zero
    represent ineligible pages. Repeated depths denote distinct pages. -/
def bucket (depths : List Nat) (d : Nat) : Nat := depths.count d

def prefixCredit (depths : List Nat) : Nat → Nat
  | 0 => 0
  | k+1 => prefixCredit depths k + bucket depths (k+1)

theorem indexed_credit (depths : List Nat) (k : Nat) :
    prefixCredit depths k = (depths.filter (fun d => decide (0 < d ∧ d ≤ k))).length := by
  induction depths with
  | nil => induction k <;> simp_all [prefixCredit,bucket]
  | cons d ds ih =>
    have add (j : Nat) : prefixCredit (d :: ds) j =
        prefixCredit ds j + (if 0 < d ∧ d ≤ j then 1 else 0) := by
      induction j with
      | zero => simp [prefixCredit]; omega
      | succ j hj =>
        simp only [prefixCredit, hj, bucket, List.count_cons]
        split <;> split <;> split <;> simp_all <;> omega
    rw [add, ih]
    by_cases h : 0 < d ∧ d ≤ k <;> simp [h]

/-- Gains are distinct eligible page counts for successive tail layers up
    to the policy cap. none carries a different decision from some cap. -/
def chooseTail (gains : List Nat) (need : Nat) : Option Nat :=
  if need = 0 then some 0 else
    match gains with
    | [] => none
    | x :: xs => (chooseTail xs (need-x)).map Nat.succ

theorem no_tail_iff (gains : List Nat) (need : Nat) :
    chooseTail gains need = none ↔ gains.sum < need := by
  induction gains generalizing need with
  | nil => by_cases h : need = 0 <;> simp [chooseTail, h] <;> omega
  | cons x xs ih =>
    by_cases h : need = 0
    · simp [chooseTail, h]
    · simp [chooseTail, h, ih]; omega

theorem chosen_tail_minimum (gains : List Nat) (need k : Nat)
    (h : chooseTail gains need = some k) :
    k ≤ gains.length ∧ need ≤ (gains.take k).sum ∧
      ∀ j < k, (gains.take j).sum < need := by
  induction gains generalizing need k with
  | nil =>
    simp [chooseTail] at h
    obtain ⟨rfl, rfl⟩ := h
    simp
  | cons x xs ih =>
    by_cases zero : need = 0
    · simp [chooseTail, zero] at h; subst k; simp [zero]
    · cases rest : chooseTail xs (need-x) with
      | none => simp [chooseTail, zero, rest] at h
      | some r =>
        simp [chooseTail, zero, rest] at h
        subst k
        obtain ⟨hlen, hcover, hmin⟩ := ih _ _ rest
        refine ⟨by simp; omega, by simp; omega, ?_⟩
        intro j hj
        cases j with
        | zero => simp; omega
        | succ j =>
          have before := hmin j (by omega)
          simp; omega

-- Same mapped size, global charge and layer count as the upstream fixture.
-- The cap is 28 and both synthetic bodies sum to 4,800 MiB over 64 layers.
example : chooseTail (List.replicate 24 90 ++ List.replicate 4 66) 1761 = some 20 ∧
    chooseTail (List.replicate 24 60 ++ List.replicate 4 75) 1761 = none := by decide

/-! ## Code-Bound LeanPoo Contract for `kernel/tile-crucible/silicon-crucible-helpers.ss` -/

def crucibleOpAdmissible (cols nb ni : Nat) (nanDropped : Bool) : Bool :=
  decide (cols % 32 = 0) &&
  decide (nb ≤ 12) &&
  decide (ni ≤ 10) &&
  (!nanDropped)

theorem siliconCrucibleBoundsAndNanParityFailClosed :
    crucibleOpAdmissible 64 12 10 false = true ∧
    crucibleOpAdmissible 0 0 0 false = true ∧
    crucibleOpAdmissible 31 4 4 false = false ∧
    crucibleOpAdmissible 64 13 4 false = false ∧
    crucibleOpAdmissible 64 4 11 false = false ∧
    crucibleOpAdmissible 64 4 4 true = false := by
  decide

private def buggyCrucibleStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (0, 0, false) => [("packValidCapOp", (4, 6, false))]
  | (4, 6, false) => [("buggy_drop_nan_or_overflow_cap_op_slots", (13, 11, true))]
  | _ => []

private def buggyCrucibleSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 0, false))
    [(0, 0, false), (4, 6, false), (13, 11, true)]
    buggyCrucibleStep

theorem backwardSearchRefutesSiliconCrucibleBypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyCrucibleSys [(13, 11, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (0, 0, false)
          , steps := [("packValidCapOp", (4, 6, false)),
                      ("buggy_drop_nan_or_overflow_cap_op_slots", (13, 11, true))] },
          by native_decide, rfl⟩

private def fixedCrucibleStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (0, 0, false) => [("packValidCapOp", (4, 6, false))]
  | (4, 6, false) => [("rejectCrucibleViolation", (4, 6, false))]
  | _ => []

private def fixedCrucibleSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 0, false))
    [(0, 0, false), (4, 6, false), (13, 11, true)]
    fixedCrucibleStep

theorem backwardSearchFixedSiliconCrucibleExhausts :
    (LeanPoo.Verification.backwardSearch fixedCrucibleSys [(13, 11, true)] 6 32).isRefuted = false :=
  rfl

private def exportedSiliconCrucibleAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggyCrucibleSys [(13, 11, true)] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("lastBufCount", Lean.Json.num s.1),
           ("lastImmCount", Lean.Json.num s.2.1),
           ("unsafeCrucible", Lean.Json.bool s.2.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedSiliconCrucibleAttackJson).isOk == true
#guard (exportedSiliconCrucibleAttackJson.splitOn "buggy_drop_nan_or_overflow_cap_op_slots").length > 1

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  siliconCrucibleHelpersAndCapOpSafetyEntry
  proves: [bounds,
           ones_le,
           siliconCrucibleBoundsAndNanParityFailClosed,
           backwardSearchRefutesSiliconCrucibleBypass,
           backwardSearchFixedSiliconCrucibleExhausts]

end Kontinuum.ActiveWeightProbe
