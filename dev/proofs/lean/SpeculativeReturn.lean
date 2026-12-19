-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ContinuationKV.FusedTreeSpecVerifyAndSlabSafety

namespace Kontinuum.SpeculativeReturn
open Kontinuum.Proofs

/-- Successful native verification emits the matched drafts followed by one
    correction or bonus. That last token is the next pending input. -/
structure Cut (T : Type) where
  matched : List T
  pending : T
  deriving DecidableEq

def Cut.emitted (c : Cut T) := c.matched ++ [c.pending]

def scan [DecidableEq T] (word : T) : List T → List T → Cut T
  | d :: ds, y :: ys =>
      if d = word then
        let c := scan y ds ys
        ⟨d :: c.matched,c.pending⟩
      else ⟨[],word⟩
  | _, _ => ⟨[],word⟩

/-- The native ran-count guard precedes the first result read. -/
def returned [DecidableEq T] (draft : List T) : List T → Option (Cut T)
  | [] => none
  | y :: ys => if ys.length = draft.length then some (scan y draft ys) else none

/-- Physical row zero follows the already pending input. Each further row
    follows one additional draft, even when a preceding draft will be rejected. -/
def tailRows (oracle : List T → T) (p : List T) : List T → List T
  | [] => []
  | d :: ds => oracle (p ++ [d]) :: tailRows oracle (p ++ [d]) ds

private theorem tail_length (o : List T → T) (p ds : List T) :
    (tailRows o p ds).length = ds.length := by
  induction ds generalizing p <;> simp [tailRows, *]

private theorem one [DecidableEq T] (o : List T → T) (p : List T) (pad : T) :
    specVerify o p [pad] = (p ++ [o p],1) := by
  simp only [specVerify]
  split <;> rfl

/-- The supplier's verifier stops at the end of its draft. One proof-only
    sentinel accounts for the extra target row. Its value is arbitrary and
    entails no device work. On an earlier mismatch it is never inspected. -/
private theorem bridge [DecidableEq T] (o : List T → T) (p ds : List T) (pad : T) :
    let c := scan (o p) ds (tailRows o p ds)
    specVerify o p (ds ++ [pad]) = (p ++ c.emitted,c.emitted.length) := by
  induction ds generalizing p with
  | nil => simpa [tailRows,scan,Cut.emitted] using one o p pad
  | cons d ds ih =>
    by_cases h : d = o p
    · simp [tailRows,scan,specVerify,h,ih,Cut.emitted,List.append_assoc]
    · simp [tailRows,scan,specVerify,h,Cut.emitted]

private theorem kept [DecidableEq T] (y : T) (ds ys : List T) :
    let c := scan y ds ys
    ds.take c.matched.length = c.matched ∧ c.matched.length ≤ ds.length := by
  induction ds generalizing y ys with
  | nil => simp [scan]
  | cons d ds ih =>
    cases ys with
    | nil => simp [scan]
    | cons z zs =>
      by_cases h : d = y <;> simp [scan,h,ih]

/-- p = prior ++ [input] is the history for result row zero. On success
    this establishes serial output through the pending token and identifies
    exactly the prefix of staged KV inputs that the next cursor may expose. -/
theorem step_refines [DecidableEq T] (o : List T → T) (prior : List T) (input : T)
    (draft rows : List T) (causal : rows = o (prior ++ [input]) :: tailRows o (prior ++ [input]) draft) :
    ∃ c, returned draft rows = some c ∧
      (prior ++ [input]) ++ c.emitted = arDecode o c.emitted.length (prior ++ [input]) ∧
      (input :: draft).take c.emitted.length = input :: c.matched ∧
      1 ≤ c.emitted.length ∧ c.emitted.length ≤ draft.length+1 := by
  let p := prior ++ [input]
  let c := scan (o p) draft (tailRows o p draft)
  have cut := bridge o p draft input
  have serial := speculative_cow_verify_equivalence o p (draft ++ [input])
  rw [cut] at serial
  obtain ⟨sameInputs,bound⟩ := kept (o p) draft (tailRows o p draft)
  refine ⟨c, ?_,serial,?_,?_,?_⟩
  · simp [causal,returned,tail_length,c,p]
  · simpa [Cut.emitted,c] using congrArg (input :: ·) sameInputs
  · simp [Cut.emitted]
  · simpa [Cut.emitted,c] using Nat.succ_le_succ bound

private theorem scan_hits [DecidableEq T] (d : T) (ds : List T) (bonus : T) :
    scan d (d :: ds) (ds ++ [bonus]) = ⟨d :: ds,bonus⟩ := by
  induction ds generalizing d with
  | nil => simp [scan]
  | cons x xs ih => simp [scan,ih]

theorem full_hit [DecidableEq T] (draft : List T) (bonus : T) :
    returned draft (draft ++ [bonus]) = some ⟨draft,bonus⟩ := by
  cases draft with
  | nil => rfl
  | cons d ds => simp [returned,scan_hits]

-- All-hit, mismatch, zero-draft and incomplete transfer exercise the C return convention.
example : returned [1,2] [1,2,7] = some (⟨[1,2],7⟩ : Cut Nat) ∧
    returned [1,2] [1,9,7] = some (⟨[1],9⟩ : Cut Nat) ∧
    returned [] [3] = some (⟨[],3⟩ : Cut Nat) ∧ returned [1,2] [1,2] = none := by decide

-- A grammar permitting only 1 and then only 2 changes the bonus row.
-- Reusing row zero's mask for the whole window admits the wrong output.
example : (returned [1] [1,1]).map Cut.emitted = some [1,1] ∧
    (returned [1] [1,2]).map Cut.emitted = some [1,2] ∧
    arDecode (fun p : List Nat => if p = [9] then 1 else 2) 2 [9] = [9,1,2] := by decide

#print axioms step_refines
#print axioms full_hit
end Kontinuum.SpeculativeReturn
