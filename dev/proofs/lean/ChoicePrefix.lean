-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

namespace ChoicePrefix

abbrev Path := List Nat
structure Choice where
  index : Nat
  path : Path
  deriving DecidableEq

def Covers (a b : Choice) : Prop := a.index < b.index ∧ a.path <+: b.path

instance (a b : Choice) : Decidable (Covers a b) := by unfold Covers; infer_instance

/-- A positive token cost is negative log probability. Zero-cost steps include
ties. The order argument also applies to finite nonincreasing floating scores
when the caller fixes accumulation and tie semantics. -/
def MonotoneCost (cost : Path → Nat) : Prop :=
  ∀ {p q}, p <+: q → cost p ≤ cost q

/-- With only monotonicity available, the prefix test is the strongest possible
unconditional pairwise certificate. The witness charges once at the first
departure from q. -/
theorem universalOrder (p q : Path) :
    (∀ c, MonotoneCost c → c p ≤ c q) ↔ p <+: q := by
  constructor
  · intro all
    apply Decidable.byContradiction
    intro h
    let witness := fun r : Path => if r <+: q then 0 else 1
    have mono : MonotoneCost witness := by
      intro a b hab
      by_cases hb : b <+: q
      · simp [witness, hb, hab.trans hb]
      · simp [witness, hb]
        split <;> decide
    have bad := all witness mono
    simp [witness,h] at bad
  · intro h c mc
    exact mc h

/-- Scan with the same retained-prefix rule as the Scheme planner. -/
def scan (seen : List Choice) : List Choice → List Choice
  | [] => seen
  | x :: xs => if seen.any (fun y => decide (Covers y x))
               then scan seen xs else scan (x :: seen) xs

theorem retains {x : Choice} {seen : List Choice} (hx : x ∈ seen) (rest : List Choice) :
    x ∈ scan seen rest := by
  induction rest generalizing seen with
  | nil => exact hx
  | cons y ys ih =>
    simp only [scan]
    split
    · exact ih hx
    · exact ih (List.mem_cons_of_mem y hx)

theorem coverage (seen rest : List Choice) (x : Choice) (hx : x ∈ rest) :
    x ∈ scan seen rest ∨ ∃ y ∈ scan seen rest, Covers y x := by
  induction rest generalizing seen with
  | nil => simp at hx
  | cons a xs ih =>
    simp only [scan]
    rcases List.mem_cons.mp hx with rfl | h
    · split
      · rename_i hit
        obtain ⟨y,hy,hc⟩ := List.any_eq_true.mp hit
        exact Or.inr ⟨y,retains hy xs,of_decide_eq_true hc⟩
      · exact Or.inl (retains List.mem_cons_self xs)
    · split <;> exact ih _ h

theorem origin {x : Choice} (seen rest : List Choice) (hx : x ∈ scan seen rest) :
    x ∈ seen ∨ x ∈ rest := by
  induction rest generalizing seen with
  | nil => exact Or.inl hx
  | cons a xs ih =>
    simp only [scan] at hx
    split at hx
    · rcases ih _ hx with h | h
      · exact Or.inl h
      · exact Or.inr (List.mem_cons_of_mem a h)
    · rcases ih _ hx with h | h
      · rcases List.mem_cons.mp h with rfl | h
        · exact Or.inr List.mem_cons_self
        · exact Or.inl h
      · exact Or.inr (List.mem_cons_of_mem a h)

def Before (cost : Path → Nat) (a b : Choice) :=
  cost a.path < cost b.path ∨ (cost a.path = cost b.path ∧ a.index < b.index)

def Wins (cost : Path → Nat) (xs : List Choice) (w : Choice) :=
  w ∈ xs ∧ ∀ x ∈ xs, ¬ Before cost x w

theorem sameWinner (cost : Path → Nat) (mc : MonotoneCost cost) (xs : List Choice) (w : Choice) :
    Wins cost xs w ↔ Wins cost (scan [] xs) w := by
  have subset : ∀ x ∈ scan [] xs, x ∈ xs := by
    intro x hx
    simpa using origin [] xs hx
  have beats : ∀ {a b}, Covers a b → Before cost a b := by
    rintro a b ⟨idx,path⟩
    have le := mc path
    unfold Before
    omega
  constructor
  · rintro ⟨hw,top⟩
    rcases coverage [] xs w hw with h | ⟨y,hy,hc⟩
    · exact ⟨h,fun x hx => top x (subset x hx)⟩
    · exact False.elim (top y (subset y hy) (beats hc))
  · rintro ⟨hw,top⟩
    refine ⟨subset w hw, ?_⟩
    intro x hx better
    rcases coverage [] xs x hx with kept | ⟨y,hy,hc⟩
    · exact top x kept better
    · apply top y hy
      have byx := beats hc
      unfold Before at *
      omega

theorem noForward (cost : Path → Nat) (mc : MonotoneCost cost) (xs : List Choice) (w : Choice)
    (only : scan [] xs = [w]) : Wins cost xs w := by
  apply (sameWinner cost mc xs w).mpr
  rw [only]
  simp [Wins,Before]

/-- A candidate loses to a completed incumbent when its prefix cost already
loses, after multiplying by the fixed positive denominators. Nat units can
represent finite dyadic edge costs. More generally, the ranking proof only
requires an upper bound in the public arithmetic. -/
theorem frontierLoss (partialCost finished incumbent dWinner dCandidate iWinner iCandidate : Nat)
    (extendsCost : partialCost ≤ finished)
    (cut : incumbent * dCandidate < partialCost * dWinner ∨
       (incumbent * dCandidate = partialCost * dWinner ∧ iWinner < iCandidate)) :
    incumbent * dCandidate < finished * dWinner ∨
       (incumbent * dCandidate = finished * dWinner ∧ iWinner < iCandidate) := by
  have h := Nat.mul_le_mul_right dWinner extendsCost
  omega

-- The shorter prefix has cost 4. Extending it by a zero-cost token makes
-- mean cost 2. Adding a scored terminator also destroys prefix inclusion.
example : 4 / 1 > 4 / 2 := by decide
example : ¬ ([1,99] <+: [1,2,99]) := by decide
example : ¬ Covers ⟨1,[1]⟩ ⟨0,[1,2]⟩ := by decide

namespace ImageRanking

private theorem sumBound (items : List Nat) (f g : Nat → Int)
    (h : ∀ i ∈ items, f i ≤ g i) : (items.map f).sum ≤ (items.map g).sum := by
  induction items with
  | nil => simp
  | cons a rest ih =>
    simp only [List.map_cons,List.sum_cons]
    exact Int.add_le_add (h a (by simp)) (ih (fun i hi => h i (by simp [hi])))

private theorem maxBound (items : List Nat) (value : Nat → Int) (seed bound : Int)
    (start : seed ≤ bound) (h : ∀ i ∈ items, value i ≤ bound) :
    items.foldl (fun m i => max m (value i)) seed ≤ bound := by
  induction items generalizing seed with
  | nil => exact start
  | cons a rest ih =>
    apply ih
    · exact Int.max_le.mpr ⟨start,h a (by simp)⟩
    · exact fun i hi => h i (by simp [hi])

/-- Signed coordinates at a common fixed-point scale. Document patches are
nonempty. Repetitions of query tokens or coordinates remain observable. -/
theorem pageCeiling (queries coords : List Nat) (first : Nat) (others : List Nat)
    (q patch : Nat → Nat → Int) (lo hi : Nat → Int)
    (box : ∀ p ∈ first :: others, ∀ j ∈ coords, lo j ≤ patch p j ∧ patch p j ≤ hi j) :
    (queries.map (fun t =>
      let dot := fun p => (coords.map (fun j => q t j * patch p j)).sum
      others.foldl (fun m p => max m (dot p)) (dot first))).sum ≤
    (queries.map (fun t => (coords.map (fun j => max (q t j * lo j) (q t j * hi j))).sum)).sum := by
  apply sumBound
  intro t _
  have perPatch (p : Nat) (hp : p ∈ first :: others) :
      (coords.map (fun j => q t j * patch p j)).sum ≤
      (coords.map (fun j => max (q t j * lo j) (q t j * hi j))).sum := by
    apply sumBound
    intro j hj
    obtain ⟨lower,upper⟩ := box p hp j hj
    by_cases sign : 0 ≤ q t j
    · exact Int.le_trans (Int.mul_le_mul_of_nonneg_left upper sign) (Int.le_max_right _ _)
    · exact Int.le_trans (Int.mul_le_mul_of_nonpos_left (by omega) lower) (Int.le_max_left _ _)
  exact maxBound others _ _ _ (perPatch first (by simp)) (fun p hp => perPatch p (by simp [hp]))

/-- Count bytes on the same memory boundary for the same query. Reads of
survivors and of every consulted box are charged in full. -/
theorem tenfoldReads (summary survivor skipped : Nat) :
    10 * (summary + survivor) ≤ skipped + survivor ↔
    10 * summary + 9 * survivor ≤ skipped := by omega

-- Two patches (1,0) and (0,1) with query (1,1). The componentwise
-- box can combine coordinates that never occur in the same patch.
example : max (1*1 + 1*0 : Int) (1*0 + 1*1) < 1*1 + 1*1 := by decide

end ImageRanking

def kernelTileScheduleObjectsAdmissible (tilePrototypeCount : Nat)
    (invalidRewriteOrHazardAdmitted tileScheduleSealed : Bool) : Bool :=
  decide (tilePrototypeCount = 4) && (!invalidRewriteOrHazardAdmitted) && tileScheduleSealed

theorem kernelTileScheduleObjectsAdmissibleFailClosed (tilePrototypeCount : Nat)
    (invalidRewriteOrHazardAdmitted tileScheduleSealed : Bool)
    (h : kernelTileScheduleObjectsAdmissible tilePrototypeCount invalidRewriteOrHazardAdmitted tileScheduleSealed = true) :
    tilePrototypeCount = 4 ∧ invalidRewriteOrHazardAdmitted = false ∧ tileScheduleSealed = true := by
  unfold kernelTileScheduleObjectsAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

private def buggyTileScheduleStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_bad_rewrite_or_hazard", (0, false))]
  | _ => []

private def buggyTileScheduleSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyTileScheduleStep

theorem backwardSearchRefutesTileScheduleBadRewriteOrHazard :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyTileScheduleSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_bad_rewrite_or_hazard", (0, false))] },
   by rfl, rfl⟩

private def fixedTileScheduleStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepTileSchedule", (1, true))]
  | _ => []

private def fixedTileScheduleSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedTileScheduleStep

theorem backwardSearchProvesTileScheduleBadRewriteOrHazardUnreachable :
    (LeanPoo.Verification.backwardSearch fixedTileScheduleSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard kernelTileScheduleObjectsAdmissible 4 false true == true
#guard kernelTileScheduleObjectsAdmissible 4 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: kernelTileScheduleObjectsSafetyEntry
  proves: [
    universalOrder,
    coverage,
    sameWinner,
    noForward,
    frontierLoss,
    ImageRanking.pageCeiling,
    ImageRanking.tenfoldReads,
    kernelTileScheduleObjectsAdmissibleFailClosed,
    backwardSearchRefutesTileScheduleBadRewriteOrHazard,
    backwardSearchProvesTileScheduleBadRewriteOrHazardUnreachable
  ]

end ChoicePrefix
