-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace PolicyPanel

/-- An order rank encodes the backend's finite score and token-ID tie break.
A banned ID can receive bottom rank. Only winner identity is observed. -/
structure TopTwo (base : α → Nat) where
  first : α
  second : α
  distinct : first ≠ second
  greatest : ∀ x, base x ≤ base first
  runnerUp : ∀ x, x ≠ first → base x ≤ base second

variable {α : Type} [DecidableEq α] {base : α → Nat}

def untouched (p : TopTwo base) (edit : α) : α :=
  if p.first = edit then p.second else p.first

theorem survives (p : TopTwo base) (edit : α) : untouched p edit ≠ edit := by
  unfold untouched
  split <;> rename_i h
  · simpa [← h] using Ne.symm p.distinct
  · exact h

theorem dominatesUntouched (p : TopTwo base) (edit x : α) (hx : x ≠ edit) :
    base x ≤ base (untouched p edit) := by
  unfold untouched
  split <;> rename_i h
  · exact p.runnerUp x (by simpa [h] using hx)
  · exact p.greatest x

def pick (p : TopTwo base) (edit : α) (after : α → Nat) : α :=
  if after (untouched p edit) < after edit then edit else untouched p edit

/-- Resolving two candidates suffices even if the edit crosses the entire row. -/
theorem denseMaximum (p : TopTwo base) (edit : α) (after : α → Nat)
    (locality : ∀ x, x ≠ edit → after x = base x) (x : α) :
    after x ≤ after (pick p edit after) := by
  have winner : after (untouched p edit) = base (untouched p edit) :=
    locality _ (survives p edit)
  by_cases eq : x = edit
  · subst x
    unfold pick
    split <;> omega
  · have le := dominatesUntouched p edit x eq
    rw [← winner, ← locality x eq] at le
    unfold pick
    split <;> omega

theorem exactToken (p : TopTwo base) (edit dense : α) (after : α → Nat)
    (locality : ∀ x, x ≠ edit → after x = base x)
    (unique : ∀ x, after dense ≤ after x → x = dense) :
    pick p edit after = dense :=
  unique _ (denseMaximum p edit after locality dense)

/-- Equal emitted IDs permit a deterministic state transition to be shared.
The state contains every future-observable input, including positions and resources. -/
theorem sameSuccessor (step : σ → α → σ) (state : σ) (p : TopTwo base)
    (edit dense : α) (after : α → Nat)
    (locality : ∀ x, x ≠ edit → after x = base x)
    (unique : ∀ x, after dense ≤ after x → x = dense) :
    step state (pick p edit after) = step state dense :=
  congrArg (step state) (exactToken p edit dense after locality unique)

/-- Two rows can agree on the original winner and its value yet need different
answers to a ban on that winner. -/
inductive Token where | a | b | c deriving DecidableEq
private def row (swap : Bool) : Token → Nat
  | .a => 9
  | .b => if swap then 7 else 8
  | .c => if swap then 8 else 7

private def banA (swap : Bool) (x : Token) :=
  if x = .a then 0 else row swap x

example : row false .a = row true .a ∧
    (∀ x, row false x ≤ row false .a ∧ row true x ≤ row true .a) ∧
    (∀ x, banA false .b ≤ banA false x → x = .b) ∧
    (∀ x, banA true .c ≤ banA true x → x = .c) := by
  refine ⟨rfl, ?_, ?_, ?_⟩ <;> intro x <;> cases x <;> decide

/-- With finite fixed logits and fixed tie order, increasing the edited
token's priority preserves every winning comparison against the fixed rival. -/
theorem increasingWins (score : Nat → Nat) (mono : ∀ i j, i ≤ j → score i ≤ score j)
    (r i j : Nat) (le : i ≤ j) (wins : r < score i) : r < score j :=
  Nat.lt_of_lt_of_le wins (mono i j le)

/-- A boundary certificate proves the answer for the whole domain. Bias index
zero encodes -99. The exclusive upper bound encodes the unreachable sentinel. -/
theorem thresholdExact (wins : Nat → Prop) (limit answer : Nat) (bound : answer ≤ limit)
    (mono : ∀ i j, i ≤ j → wins i → wins j)
    (atAnswer : answer < limit → wins answer)
    (before : ∀ i, i+1 = answer → ¬ wins i)
    (i : Nat) (inside : i < limit) : wins i ↔ answer ≤ i := by
  constructor
  · intro yes
    by_cases le : answer ≤ i
    · exact le
    · have prev : answer-1+1 = answer := by omega
      exact False.elim (before _ prev (mono i (answer-1) (by omega) yes))
  · intro le
    exact mono answer i le (atAnswer (by omega))

/-- F is common work, D and S are full reference and shared decision costs.
All times in the same ticks. -/
theorem tenfold (f d s : Nat) : 10 * (f+s) ≤ f+d ↔ 9*f + 10*s ≤ d := by omega

/-- At a fixed row and target set, threshold equality is *necessary* as well
as sufficient for all allowed "does this target win?" observations. The upper
bound is the unreachable sentinel and is never itself queried. -/
theorem sameAnswersIffSameThreshold {n a b : Nat} (ha : a ≤ n) (hb : b ≤ n) :
    (∀ i, i < n → (a ≤ i ↔ b ≤ i)) ↔ a = b := by
  constructor
  · intro h
    by_cases ab : a < b
    · have eq := (h a (by omega)).mp (Nat.le_refl a)
      omega
    · by_cases ba : b < a
      · have eq := (h b (by omega)).mpr (Nat.le_refl b)
        omega
      · omega
  · rintro rfl i hi
    exact Iff.rfl

/-- Any exact summary and decoder for this observer must distinguish any two
rows with different thresholds on a declared target. This is an observation
bound; it makes no claim about an optimal byte encoding. -/
theorem summaryCollision {Row Target Key : Type} (n : Nat) (value : Row → Target → Nat)
    (bounded : ∀ r t, value r t ≤ n) (encode : Row → Key)
    (decode : Key → Target → Nat → Prop)
    (correct : ∀ r t i, i < n → (decode (encode r) t i ↔ value r t ≤ i))
    {r s : Row} (same : encode r = encode s) (t : Target) : value r t = value s t := by
  apply (sameAnswersIffSameThreshold (bounded r t) (bounded s t)).mp
  intro i hi
  rw [← correct r t i hi, ← correct s t i hi, same]

-- In rows [0,8,7] and [0,7,8], target zero wins at bias eight,
-- including the tie. The rival returned below the threshold changes identity.
private def threeTokenWinner (bias left right : Int) : Nat :=
  if left ≤ bias ∧ right ≤ bias then 0 else if right ≤ left then 1 else 2

example : (∀ bias, (threeTokenWinner bias 8 7 = 0 ↔ threeTokenWinner bias 7 8 = 0)) ∧
    threeTokenWinner 0 8 7 ≠ threeTokenWinner 0 7 8 := by
  constructor
  · intro bias
    unfold threeTokenWinner
    by_cases h : 8 ≤ bias
    · have h' : 7 ≤ bias := by omega
      simp [h, h']
    · simp [h]
  · decide

#print axioms sameAnswersIffSameThreshold
#print axioms summaryCollision
#print axioms exactToken
#print axioms sameSuccessor
#print axioms thresholdExact
#print axioms tenfold

def cacheDomainsAdmissible (capacity prefixKind metricCount : Nat) (domainsSealed : Bool) : Bool :=
  decide (capacity ≥ 1) && decide (prefixKind ≥ 1) && decide (prefixKind ≤ 3) &&
  decide (metricCount = 7) && domainsSealed

theorem cacheDomainsAdmissibleFailClosed (capacity prefixKind metricCount : Nat)
    (domainsSealed : Bool)
    (h : cacheDomainsAdmissible capacity prefixKind metricCount domainsSealed = true) :
    capacity ≥ 1 ∧ prefixKind ≥ 1 ∧ prefixKind ≤ 3 ∧ metricCount = 7 ∧ domainsSealed = true := by
  unfold cacheDomainsAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1, h.1.1.1.2, h.1.1.2, h.1.2, h.2⟩

private def buggyCacheDomainsStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_bad_prefix_or_cap", (0, false))]
  | _ => []

private def buggyCacheDomainsSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyCacheDomainsStep

theorem backwardSearchRefutesCacheDomainsBadPrefixOrCap :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyCacheDomainsSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_bad_prefix_or_cap", (0, false))] },
   by rfl, rfl⟩

private def fixedCacheDomainsStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepCacheDomain", (1, true))]
  | _ => []

private def fixedCacheDomainsSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedCacheDomainsStep

theorem backwardSearchProvesCacheDomainsBadPrefixOrCapUnreachable :
    (LeanPoo.Verification.backwardSearch fixedCacheDomainsSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard cacheDomainsAdmissible 128 3 7 true == true
#guard cacheDomainsAdmissible 0 0 3 false == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: stdCacheDomainsSafetyEntry
  proves: [
    increasingWins,
    thresholdExact,
    tenfold,
    cacheDomainsAdmissibleFailClosed,
    backwardSearchRefutesCacheDomainsBadPrefixOrCap,
    backwardSearchProvesCacheDomainsBadPrefixOrCapUnreachable
  ]

end PolicyPanel
