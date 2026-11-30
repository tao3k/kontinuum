-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import PlanStartup

namespace Kontinuum.QwenPlanStartup
open Kontinuum.PlanStartup

-- Exact counts in compile.ss, counting op occurrences and ordered port occurrences.
inductive Op | step | capture | validate | commit deriving DecidableEq, Repr
def schedule : List Op := [.step,.capture,.step,.capture,.step,.validate,.commit]
def cut (op : Op) := op != .step
def arity : Op → Nat × Nat | .step => (3,2) | .capture => (3,1) | _ => (2,1)
structure Row where
  id : Nat
  backend : Nat
  encoding : Nat
  lo : Nat
  hi : Nat
def candidates : List Row :=
  [⟨10,1,4,0,0⟩,⟨11,1,4,2,2⟩,⟨12,1,4,4,4⟩,⟨20,2,4,0,0⟩,⟨21,2,4,2,2⟩,
   ⟨22,2,4,4,4⟩,⟨30,2,4,2,4⟩,⟨31,3,4,2,2⟩,⟨32,2,4,1,2⟩]
def supports : List (Nat × Nat) := [(1,4),(2,4),(3,32)]
def cuts := (List.range schedule.length).filter (fun i => (schedule[i]?.map cut).getD false)
def admissible (r : Row) := supports.contains (r.backend,r.encoding) &&
  !cuts.any (fun i => r.lo ≤ i && i ≤ r.hi)

theorem witness_profile :
    cuts = [1,3,5,6] ∧ (candidates.filter admissible).map Row.id = [10,11,12,20,21,22] ∧
    (schedule.map (fun x => (arity x).1)).sum = 19 ∧ (schedule.map (fun x => (arity x).2)).sum = 10 := by decide

/-- Recheck just the three selected regions against the authoritative rows.
The fixed registry has exactly one legal Metal Q4 entry at each step. -/
def metalAt (i id : Nat) := candidates.any fun r =>
  r.id == id && r.backend == 2 && r.lo == i && r.hi == i && admissible r
def checkMetal (ids : List Nat) := ids.length == 3 &&
  ([0,2,4].zip ids).all (fun (pos,id) => metalAt pos id)

theorem metal_slot_unique (i id : Nat) : metalAt i id = true ↔
    (i = 0 ∧ id = 20) ∨ (i = 2 ∧ id = 21) ∨ (i = 4 ∧ id = 22) := by
  have e : ∀ r ∈ candidates, (r.backend == 2 && admissible r) =
      ([20,21,22].contains r.id) := by
    have allRows : candidates.all (fun r =>
      (r.backend == 2 && admissible r) == [20,21,22].contains r.id) = true := by decide
    simpa using List.all_eq_true.mp allRows
  simp only [metalAt,List.any_eq_true,Bool.and_eq_true,beq_iff_eq]
  constructor
  · rintro ⟨r,mem,⟨⟨⟨⟨eq,backend⟩,lo⟩,hi⟩,ok⟩⟩
    have elig := e r mem
    simp [backend,ok] at elig
    simp [candidates] at mem
    rcases mem with h|h|h|h|h|h|h|h|h <;> subst r <;> simp_all <;> omega
  · rintro (⟨rfl,rfl⟩ | ⟨rfl,rfl⟩ | ⟨rfl,rfl⟩) <;> decide

theorem metal_certificate_exact (ids : List Nat) :
    checkMetal ids = true ↔ ids = [20,21,22] := by
  cases ids with
  | nil => decide
  | cons a rest =>
    cases rest with
    | nil => simp [checkMetal]
    | cons b rest =>
      cases rest with
      | nil => simp [checkMetal]
      | cons c rest =>
        cases rest <;> simp [checkMetal,metal_slot_unique]

-- Hypothetical prices, not time. The seven ordered bundles each inline their
-- ports and Metal instruction. The GraphAr profile separates ten role nodes
-- and 29 ordinal-bearing edges. Both validate the same normalized plan.
def exampleCold (rowPrice : Nat) := schedule.length + (candidates.length+supports.length+cuts.length)
  + candidates.length*rowPrice + schedule.length
def ports := (schedule.map (fun o => (arity o).1 + (arity o).2)).sum
def verifyUnits := 4 + schedule.length + ports
def nativePrice : CachePrice := ⟨4+schedule.length,schedule.length,verifyUnits⟩
def graphPrice : CachePrice :=
  let transport := 6+schedule.length+10+ports
  ⟨transport,transport,verifyUnits⟩
def packedGraphPrice : CachePrice :=
  let transport := 6+schedule.length
  ⟨transport,transport,verifyUnits⟩

theorem worked_examples :
    (exampleCold 1,exampleCold 7,exampleCold 12) = (39,93,138) ∧
    (hit nativePrice,hit graphPrice,hit packedGraphPrice) = (47,92,53) ∧
    graphPrice.exportOnce/(exampleCold 7-hit graphPrice)+1 = 53 ∧
    graphPrice.exportOnce/(exampleCold 12-hit graphPrice)+1 = 2 ∧
    nativePrice.exportOnce/(exampleCold 12-hit nativePrice)+1 = 1 := by decide

end Kontinuum.QwenPlanStartup
