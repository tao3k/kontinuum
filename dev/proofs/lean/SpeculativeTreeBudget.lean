-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ContinuationKV.FusedTreeSpecVerifyAndSlabSafety

namespace Kontinuum.SpeculativeTreeBudget
open Kontinuum.Proofs

/-- Read only returned rows of the frozen ticket. Paths are relative to its
    root, which includes the pending input. Missing children end this pass. -/
def walk (table : List T → Option T) : Nat → List T → List T
  | 0, _ => []
  | n+1, p => match table p with
    | none => []
    | some t => t :: walk table n (p ++ [t])

def queries (o : List T → T) : Nat → List T → List (List T)
  | 0, _ => []
  | n+1, p => p :: queries o n (p ++ [o p])

/-- The backend obligation for this abstraction includes missing/stale rows,
    ancestor-only reads and the current selector at every resident prefix. -/
def qualified [DecidableEq T] (rows : List (List T)) (o : List T → T) (p : List T) : Option T :=
  if p ∈ rows then some (o p) else none

theorem serial [DecidableEq T] (rows : List (List T)) (o : List T → T)
    (n : Nat) (p : List T) :
    let output := walk (qualified rows o) n p
    p ++ output = arDecode o output.length p := by
  induction n generalizing p with
  | zero => simp [walk,arDecode]
  | succ n ih =>
    by_cases h : p ∈ rows
    · simpa [walk,qualified,h,arDecode,List.append_assoc] using ih (p ++ [o p])
    · simp [walk,qualified,h,arDecode]

theorem reaches_iff [DecidableEq T] (rows : List (List T)) (o : List T → T)
    (n : Nat) (p : List T) :
    (walk (qualified rows o) n p).length = n ↔ queries o n p ⊆ rows := by
  induction n generalizing p with
  | zero => simp [walk,queries]
  | succ n ih =>
    by_cases h : p ∈ rows <;> simp [walk,qualified,queries,h,List.cons_subset,ih]

private def distinctRows [DecidableEq T] : List T → List T
  | [] => []
  | x :: xs => let tail := distinctRows xs
               if x ∈ tail then tail else x :: tail

private theorem distinct_spec [DecidableEq T] (xs : List T) :
    (distinctRows xs).Nodup ∧ ∀ x, x ∈ distinctRows xs ↔ x ∈ xs := by
  induction xs with
  | nil => simp [distinctRows]
  | cons a xs ih =>
    obtain ⟨nd,mem⟩ := ih
    by_cases h : a ∈ distinctRows xs
    · have ha := (mem a).mp h
      refine ⟨by simpa [distinctRows,h] using nd, ?_⟩
      intro x
      simp only [distinctRows,h,ite_true,mem,List.mem_cons]
      exact ⟨Or.inr,fun v => v.elim (fun eq => eq ▸ ha) id⟩
    · simp [distinctRows,h,nd,mem]

/-- Construct from forecast token paths (world functions here expose only
    their first n-1 choices to the row planner). Real rows evaluate the actual
    target independently. Even an inaccurate forecast cannot change serial. -/
def required [DecidableEq T] (worlds : List (List T → T)) (n : Nat) :=
  distinctRows (worlds.flatMap fun o => queries o n [])

theorem minimum_rows [DecidableEq T] (worlds : List (List T → T)) (n budget : Nat) :
    (∃ rows : List (List T), rows.length ≤ budget ∧
      ∀ o ∈ worlds, (walk (qualified rows o) n []).length = n) ↔
    (required worlds n).length ≤ budget := by
  let raw := worlds.flatMap fun o => queries o n []
  obtain ⟨nd,mem⟩ := distinct_spec raw
  constructor
  · rintro ⟨rows,cap,allWorlds⟩
    apply Nat.le_trans (nd.length_le_of_subset (l₂ := rows) ?_) cap
    intro p hp
    obtain ⟨o,inWorlds,inQueries⟩ := List.mem_flatMap.mp ((mem p).mp hp)
    exact (reaches_iff rows o n []).mp (allWorlds o inWorlds) inQueries
  · intro cap
    refine ⟨required worlds n,cap,?_⟩
    intro o ho
    apply (reaches_iff _ _ _ _).mpr
    intro p hp
    exact (mem p).mpr (List.mem_flatMap.mpr ⟨o,ho,hp⟩)

-- Two forecasts diverge after the first ID. The last returned ID is pending.
def forecast (word : List Nat) (p : List Nat) := word[p.length]?.getD 7
def forkWorlds := [forecast [1,0,0,7], forecast [1,2,3,7]]
example : ([1,2,3,4].map fun n => (required forkWorlds n).length) = [1,2,4,6] := by decide

#print axioms serial
#print axioms minimum_rows
end Kontinuum.SpeculativeTreeBudget
