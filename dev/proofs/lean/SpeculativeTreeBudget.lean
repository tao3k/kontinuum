-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ContinuationKV
import TreeMaskPlan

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
def requiredCuts [DecidableEq T] (cases : List C) (target : C → List T → T) (cut : C → Nat) :=
  distinctRows (cases.flatMap fun c => queries (target c) (cut c) [])

/-- A forecast case has its own externally demanded cut. The planner sees
    only its forecast prefixes and its demand. All selectors on the issued
    ticket still use the true target at their original qualified state. -/
theorem minimum_cut_rows [DecidableEq T] (cases : List C) (target : C → List T → T)
    (cut : C → Nat) (budget : Nat) :
    (∃ rows : List (List T), rows.length ≤ budget ∧
      ∀ c ∈ cases, (walk (qualified rows (target c)) (cut c) []).length = cut c) ↔
    (requiredCuts cases target cut).length ≤ budget := by
  let raw := cases.flatMap fun c => queries (target c) (cut c) []
  obtain ⟨nd,mem⟩ := distinct_spec raw
  constructor
  · rintro ⟨rows,cap,allWorlds⟩
    apply Nat.le_trans (nd.length_le_of_subset (l₂ := rows) ?_) cap
    intro p hp
    obtain ⟨c,inCases,inQueries⟩ := List.mem_flatMap.mp ((mem p).mp hp)
    exact (reaches_iff rows (target c) (cut c) []).mp (allWorlds c inCases) inQueries
  · intro cap
    refine ⟨requiredCuts cases target cut,cap,?_⟩
    intro o ho
    apply (reaches_iff _ _ _ _).mpr
    intro p hp
    exact (mem p).mpr (List.mem_flatMap.mpr ⟨o,ho,hp⟩)

def required [DecidableEq T] (worlds : List (List T → T)) (n : Nat) :=
  requiredCuts worlds id (fun _ => n)

theorem minimum_rows [DecidableEq T] (worlds : List (List T → T)) (n budget : Nat) :
    (∃ rows : List (List T), rows.length ≤ budget ∧
      ∀ o ∈ worlds, (walk (qualified rows o) n []).length = n) ↔
    (required worlds n).length ≤ budget :=
  minimum_cut_rows worlds id (fun _ => n) budget

/-- The branch program evaluates its stop predicate on the observed prefix
    before the next successor. At planning time the same program runs on
    forecast IDs; retirement uses only the actual selected rows. -/
def throughCut (table : List T → Option T) (stop : List T → Bool) : Nat → List T → List T
  | 0,_ => []
  | n+1,p => if stop p then [] else match table p with
    | none => []
    | some t => t :: throughCut table stop n (p ++ [t])

def cutDepth (o : List T → T) (stop : List T → Bool) : Nat → List T → Nat
  | 0,_ => 0
  | n+1,p => if stop p then 0 else 1 + cutDepth o stop n (p ++ [o p])

theorem observed_cut [DecidableEq T] (rows : List (List T)) (o : List T → T)
    (stop : List T → Bool) (limit : Nat) (p : List T) :
    throughCut (qualified rows o) stop limit p = walk (qualified rows o) (cutDepth o stop limit p) p := by
  induction limit generalizing p with
  | zero => rfl
  | succ n ih =>
    cases stopped : stop p <;> by_cases live : p ∈ rows <;>
      simp [throughCut,cutDepth,stopped,walk,qualified,live,Nat.one_add,ih]

theorem minimum_stopping_rows [DecidableEq T] (worlds : List (List T → T))
    (stop : List T → Bool) (limit budget : Nat) :
    (∃ rows : List (List T), rows.length ≤ budget ∧ ∀ o ∈ worlds,
      (throughCut (qualified rows o) stop limit []).length = cutDepth o stop limit []) ↔
    (requiredCuts worlds id (fun o => cutDepth o stop limit [])).length ≤ budget := by
  simpa only [observed_cut, id_eq] using
    (minimum_cut_rows worlds id (fun o => cutDepth o stop limit []) budget)

/-- Only the allowed-ID image may come from the representative. The true
    path still selects using its own scores and decides its own tool cut. -/
theorem masked_tree_cut (p : TreeMaskPlan.Program S) (state rep : List Nat → S)
    (rows : List (List Nat)) (same : ∀ path ∈ rows, p.signature (rep path) = p.signature (state path))
    (select : List Nat → (Nat → Bool) → Nat)
    (stop : List Nat → Bool) (limit : Nat) :
    let packed := fun path => select path (fun id => decide (id ∈ p.image (p.signature (rep path))))
    let serial := fun path => select path (fun id => (p.step (state path) id).isSome)
    throughCut (qualified rows packed) stop limit [] =
      walk (qualified rows serial) (cutDepth serial stop limit []) [] := by
  dsimp only
  rw [← observed_cut]
  congr 1
  funext path
  by_cases present : path ∈ rows
  · simp only [qualified,if_pos present]
    exact congrArg some (congrArg (select path) (funext (TreeMaskPlan.shared_bits p _ _ (same path present))))
  · simp [qualified,present]

-- Two forecasts diverge after the first ID. The last returned ID is pending.
def forecast (word : List Nat) (p : List Nat) := word[p.length]?.getD 7
def forkWorlds := [forecast [1,0,0,7], forecast [1,2,3,7]]
example : ([1,2,3,4].map fun n => (required forkWorlds n).length) = [1,2,4,6] := by decide
example : ([2,3,4].map fun nearCut => (requiredCuts [false,true]
    (fun far => forecast (if far then [1,2,3,7] else [1,0,0,7]))
    (fun far => if far then 4 else nearCut)).length) = [4,5,6] := by decide

example : let stop (p : List Nat) := decide (p.take 2 = [1,0] ∧ p.length ≥ 3)
    (requiredCuts forkWorlds id (fun o => cutDepth o stop 4 [])).length = 5 := by decide

#print axioms serial
#print axioms minimum_cut_rows
#print axioms minimum_stopping_rows
#print axioms masked_tree_cut
#print axioms minimum_rows
end Kontinuum.SpeculativeTreeBudget
