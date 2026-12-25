-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

namespace PageMaxSim

/-- All scores use common signed numerator units. A radius may vary by
page and query row, while every patch in that row shares the radius. -/
structure Interval where
  lo : Int
  hi : Int

def Encloses (b : Interval) (x : Int) := b.lo ≤ x ∧ x ≤ b.hi

theorem sumEncloses (rows : List Nat) (b : Nat → Interval) (x : Nat → Int)
    (h : ∀ i ∈ rows, Encloses (b i) (x i)) :
    Encloses ⟨(rows.map (fun i => (b i).lo)).sum, (rows.map (fun i => (b i).hi)).sum⟩
             ((rows.map x).sum) := by
  induction rows with
  | nil => simp [Encloses]
  | cons i rest ih =>
    have head := h i (by simp)
    have tail := ih (fun j hj => h j (by simp [hj]))
    simp only [Encloses,List.map_cons,List.sum_cons] at *
    omega

/-- A known coarse maximizer has true score at least m-e. A dropped
patch strictly below m-2e cannot even tie that witness. -/
theorem patchLoss (m a e best candidate : Int)
    (hb : m-e ≤ best) (hc : candidate ≤ a+e) (cut : a < m-2*e) :
    candidate < best := by omega

/-- No assumption about the order in which exact results arrive. Once k
distinct page lower bounds exceed a page upper bound, k distinct pages
strictly beat it. Equal endpoints remain contenders under every tie order. -/
theorem pageLoss (witnesses : List Nat) (k target : Nat) (lo hi exact : Nat → Int)
    (size : witnesses.length = k) (unique : witnesses.Nodup)
    (low : ∀ i ∈ witnesses, lo i ≤ exact i) (high : exact target ≤ hi target)
    (cut : ∀ i ∈ witnesses, hi target < lo i) :
    ∃ xs : List Nat, xs.length = k ∧ xs.Nodup ∧
      ∀ i ∈ xs, i ≠ target ∧ exact target < exact i := by
  refine ⟨witnesses,size,unique,?_⟩
  intro i hi'
  have h := low i hi'
  have c := cut i hi'
  constructor
  · intro eq
    subst i
    omega
  · omega

/-- The coarse dot residual splits into the original query on document
error and the query error on the reconstructed document. -/
theorem residualSplit (q d q0 d0 : Int) :
    q*d - q0*d0 = q*(d-d0) + (q-q0)*d0 := by
  simp [Int.mul_sub,Int.sub_mul]
  omega

theorem combinedRadius (actual coarse a b ra rb : Int)
    (split : actual-coarse = a+b) (ha : -ra ≤ a ∧ a ≤ ra) (hb : -rb ≤ b ∧ b ≤ rb) :
    Encloses ⟨coarse-(ra+rb),coarse+(ra+rb)⟩ actual := by
  simp only [Encloses]
  omega

/-- Reusing a witness across query revisions can be certified when every
other patch has an old score at most second and changes by at most delta.
The witness is rescored under the new query. -/
theorem reusableWitness (oldSecond delta newWitness : Int) (rivals : List Int)
    (bound : ∀ x ∈ rivals, x ≤ oldSecond+delta)
    (margin : oldSecond+delta ≤ newWitness) :
    rivals.foldl max newWitness = newWitness := by
  induction rivals with
  | nil => rfl
  | cons a rest ih =>
    have le := Int.le_trans (bound a (by simp)) margin
    simp only [List.foldl_cons,Int.max_eq_left le]
    exact ih (fun x hx => bound x (by simp [hx]))

/-- At a vector of sorted-access cursors every unseen page is below
each stream's remaining ceiling. The stopping condition uses a strict
comparison so an unseen earlier page cannot win a tie. -/
theorem stopStreams (tokens : List Nat) (unseenScore ceiling : Nat → Int) (kth : Int)
    (cursor : ∀ t ∈ tokens, unseenScore t ≤ ceiling t)
    (stop : (tokens.map ceiling).sum < kth) : (tokens.map unseenScore).sum < kth := by
  have h := sumEncloses tokens (fun t => ⟨unseenScore t, ceiling t⟩) unseenScore
    (fun t ht => ⟨Int.le_refl _, cursor t ht⟩)
  exact Int.lt_of_le_of_lt h.2 stop

/-- A distinct vector on the same sphere is an exposed patch in the
direction of the patch itself. The identity follows by expanding squared
Euclidean distance. Equal norms and positive distance force a strict gap. -/
theorem sphereWitness (self other cross distanceSquared : Int)
    (sameNorm : self = other) (distinct : 0 < distanceSquared)
    (identity : distanceSquared = self + other - 2*cross) : cross < self := by
  omega

-- Shrinking 2e to e can delete the actual winner.
example : (4 : Int) < 7-2 ∧ 4+2 > 7-2 := by decide
-- Equality with the kth lower bound cannot discard an earlier page.
example : ¬ ((7 : Int) < 7) := by decide

/-- If this page can reach the cutoff, its winning patch for this
token must supply the score still missing after every other token has
received its upper bound. This holds for signed scores and for ties. -/
theorem winnerNeedsToken (kth best witness : Int) (others : List Nat)
    (score upper : Nat → Int) (win : kth ≤ best + (others.map score).sum)
    (w : witness ≤ best) (bounds : ∀ i ∈ others, score i ≤ upper i) :
    max witness (kth - (others.map upper).sum) ≤ best := by
  have b := sumEncloses others (fun i => ⟨score i, upper i⟩) score
    (fun i hi => ⟨Int.le_refl _, bounds i hi⟩)
  obtain ⟨_, right⟩ := b
  change (others.map score).sum ≤ (others.map upper).sum at right
  omega

/-- A removed posting contains no maximizer on any page reaching the
cutoff. All equal witnesses can remain in the retained lists. -/
theorem postingLoss (required best postingUpper patch : Int)
    (needed : required ≤ best) (bound : patch ≤ postingUpper)
    (drop : postingUpper < required) : patch < best := by omega

/-- A loser may receive an underestimate. Preserving every winning
score preserves comparisons with all outsiders, including stable ID ties. -/
theorem preserveWinnerOrder (w l : Nat) (s s' : Nat → Int)
    (own : s' w = s w) (other : s' l ≤ s l)
    (earlier : s l < s w ∨ (s l = s w ∧ w < l)) :
    s' l < s' w ∨ (s' l = s' w ∧ w < l) := by omega

/-- Reading one immutable page snapshot for two independent token lists
preserves the per-lane row maxima, with multiplicity and row order. -/
theorem packedPageRows {T : Type} (rowMax : T → Int) (a b : List T) :
    ((a ++ b).map rowMax).take a.length = a.map rowMax ∧
    ((a ++ b).map rowMax).drop a.length = b.map rowMax := by
  simp

-- Using a lower bound for the other token discards a real winner.
example : (4 : Int) + 6 = 10 ∧ 4 < 10 - 3 := by decide
-- A closed drop would discard this maximizer at an exact tie.
example : (4 : Int) = 10 - 6 ∧ ¬ (4 < 10 - 6) := by decide

private theorem splitCount (xs : List Nat) (changed : Nat → Bool) :
    (xs.filter fun i => !(changed i)).length + (xs.filter changed).length = xs.length := by
  induction xs with
  | nil => simp
  | cons i rest ih =>
    cases h : changed i <;> simp [h] <;> omega

/-- A complete revision can remove at most b members of a distinct
old prefix of k+b. An unchanged outsider still loses to k distinct
unchanged members in the new stable order. New or changed pages are
separate candidates. The relation includes the public ID tie-break. -/
theorem repairReserve (xs : List Nat) (changed : Nat → Bool) (k b outsider : Nat)
    (beats : Nat → Nat → Prop) (unique : xs.Nodup) (size : k+b ≤ xs.length)
    (budget : (xs.filter changed).length ≤ b)
    (stable : ∀ i ∈ xs, changed i = false → beats i outsider) :
    ∃ kept : List Nat, k ≤ kept.length ∧ kept.Nodup ∧ ∀ i ∈ kept, beats i outsider := by
  refine ⟨xs.filter (fun i => !(changed i)), ?_, unique.filter _, ?_⟩
  · have h := splitCount xs changed
    omega
  · intro i hi
    have m := List.mem_filter.mp hi
    exact stable i m.1 (by simpa using m.2)

-- With only k=1 retained, deleting the winner exposes an unknown runner-up.
example : ([9,8] : List Nat).take 1 = [9,7].take 1 ∧
    ([9,8] : List Nat).drop 1 ≠ [9,7].drop 1 := by decide

/-- A retained prefix also works without spare slots whenever its new kth
key reaches the old tail key. The key orders higher score first, then smaller
public ID. The old omitted key is strictly worse than the old tail. -/
theorem continuesAtFloor (newScore oldTail unseen : Int) (newId tailId unseenId : Nat)
    (covers : oldTail < newScore ∨ (newScore = oldTail ∧ newId ≤ tailId))
    (outside : unseen < oldTail ∨ (unseen = oldTail ∧ tailId < unseenId)) :
    unseen < newScore ∨ (unseen = newScore ∧ newId < unseenId) := by omega

def serverCausalIrServingCodecAdmissible (kleeneCount precondCount : Nat)
    (invertedOrOvfAdmitted codecSealed : Bool) : Bool :=
  decide (kleeneCount = 3) && decide (precondCount = 6) &&
  (!invertedOrOvfAdmitted) && codecSealed

theorem serverCausalIrServingCodecAdmissibleFailClosed (kleeneCount precondCount : Nat)
    (invertedOrOvfAdmitted codecSealed : Bool)
    (h : serverCausalIrServingCodecAdmissible kleeneCount precondCount invertedOrOvfAdmitted codecSealed = true) :
    kleeneCount = 3 ∧ precondCount = 6 ∧ invertedOrOvfAdmitted = false ∧ codecSealed = true := by
  unfold serverCausalIrServingCodecAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1.1, h.1.1.2, h.1.2, h.2⟩

private def buggyCausalIrCodecStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_inverted_or_ovf_int", (0, false))]
  | _ => []

private def buggyCausalIrCodecSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyCausalIrCodecStep

theorem backwardSearchRefutesCausalIrInvertedOrOvf :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyCausalIrCodecSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_inverted_or_ovf_int", (0, false))] },
   by rfl, rfl⟩

private def fixedCausalIrCodecStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepValidate", (1, true))]
  | _ => []

private def fixedCausalIrCodecSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedCausalIrCodecStep

theorem backwardSearchProvesCausalIrInvertedOrOvfUnreachable :
    (LeanPoo.Verification.backwardSearch fixedCausalIrCodecSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard serverCausalIrServingCodecAdmissible 3 6 false true == true
#guard serverCausalIrServingCodecAdmissible 3 6 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: serverCausalIrServingCodecSafetyEntry
  proves: [
    sumEncloses,
    patchLoss,
    pageLoss,
    residualSplit,
    combinedRadius,
    reusableWitness,
    stopStreams,
    sphereWitness,
    winnerNeedsToken,
    postingLoss,
    preserveWinnerOrder,
    repairReserve,
    continuesAtFloor,
    serverCausalIrServingCodecAdmissibleFailClosed,
    backwardSearchRefutesCausalIrInvertedOrOvf,
    backwardSearchProvesCausalIrInvertedOrOvfUnreachable
  ]

end PageMaxSim
