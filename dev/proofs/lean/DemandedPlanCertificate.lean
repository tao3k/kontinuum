-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.DemandedPlanCertificate

/-- A pure, total tagged word primitive or an observable (port, value) write.
    Mutable memory, failures, randomness and device atomics require an
    effect model before lowering to this straight-line fragment. -/
inductive Op where
  | binary (dst tag left right : Nat)
  | emit (port src : Nat)
  deriving DecidableEq, Repr

structure State (Word : Type) where
  reg : Nat → Word
  trace : List (Nat × Word)

abbrev Math (Word : Type) := Nat → Word → Word → Word

def step (math : Math Word) (s : State Word) : Op → State Word
  | .binary dst tag a b =>
    {s with reg := fun i => if i = dst then math tag (s.reg a) (s.reg b) else s.reg i}
  | .emit p x => {s with trace := (p,s.reg x) :: s.trace}

def run (math : Math Word) (s : State Word) (ops : List Op) :=
  ops.foldl (step math) s

/-- Each kept calculation supplies its ordered operands. A write is
    retained even when its register does not appear in the final demand. -/
def slice : List Op → List Nat → List Op × List Nat
  | [], demand => ([],demand)
  | op :: rest, demand =>
    let (core,need) := slice rest demand
    match op with
    | .emit p x => (.emit p x :: core,x :: need)
    | .binary dst tag a b =>
      if dst ∈ need then
        (.binary dst tag a b :: core,a :: b :: need.filter (· != dst))
      else (core,need)

def Agree (demand : List Nat) (s t : State Word) :=
  s.trace = t.trace ∧ ∀ i ∈ demand, s.reg i = t.reg i

theorem slice_sound (math : Math Word) (ops : List Op) (demand : List Nat) (s t : State Word)
    (same : Agree (slice ops demand).2 s t) :
    Agree demand (run math s ops) (run math t (slice ops demand).1) := by
  induction ops generalizing s t with
  | nil => exact same
  | cons op rest ih =>
    obtain ⟨core, need, h⟩ : ∃ core need, slice rest demand = (core,need) :=
      ⟨_,_,rfl⟩
    cases op with
    | emit p x =>
      simp only [slice,h] at same ⊢
      have premise : Agree need (step math s (.emit p x)) (step math t (.emit p x)) := by
        refine ⟨?_,fun i mem => same.2 i (by simp [mem])⟩
        simp [step,same.1,same.2 x (by simp)]
      have result := ih (step math s (.emit p x)) (step math t (.emit p x)) (by simpa [h] using premise)
      simpa [run,h] using result
    | binary dst tag a b =>
      by_cases live : dst ∈ need
      · simp only [slice,h,ite_eq_left live] at same ⊢
        have premise : Agree need (step math s (.binary dst tag a b)) (step math t (.binary dst tag a b)) := by
          refine ⟨same.1,?_⟩
          intro i mem
          by_cases target : i = dst
          · simp [step,target,same.2 a (by simp),same.2 b (by simp)]
          · have kept : i ∈ need.filter (· != dst) := by simp [mem,target]
            simpa [step,target] using same.2 i (by simp [kept])
        have result := ih (step math s (.binary dst tag a b)) (step math t (.binary dst tag a b)) (by simpa [h] using premise)
        simpa [run,h] using result
      · simp only [slice,h,ite_eq_right live] at same ⊢
        have premise : Agree need (step math s (.binary dst tag a b)) t := by
          refine ⟨same.1,?_⟩
          intro i mem
          have ne : i ≠ dst := fun eq => live (eq ▸ mem)
          simpa [step,ne] using same.2 i mem
        have result := ih (step math s (.binary dst tag a b)) t (by simpa [h] using premise)
        simpa [run,h] using result

/-- Equal executable cores certify every declared output register and the
    entire ordered write trace for every input and interpretation of the same
    arithmetic tags. The producer must bind both actual operand maps and
    classify each operation's effects before issuing this certificate. -/
theorem equal_cores (math : Math Word) (ref candidate : List Op) (demand : List Nat)
    (s : State Word) (certificate : (slice ref demand).1 = (slice candidate demand).1) :
    Agree demand (run math s ref) (run math s candidate) := by
  have lhs := slice_sound math ref demand s s ⟨rfl,fun _ _ => rfl⟩
  have rhs := slice_sound math candidate demand s s ⟨rfl,fun _ _ => rfl⟩
  rw [certificate] at lhs
  exact ⟨lhs.1.trans rhs.1.symm,fun i hi => (lhs.2 i hi).trans (rhs.2 i hi).symm⟩

private def add := Op.binary 2 0 0 1
private def sub := Op.binary 2 1 0 1
private def kv := Op.emit 7 2

example : (slice [add,kv,sub] []).1 = [add,kv] ∧
    (slice [add,kv,sub] [2]).1 = [add,kv,sub] ∧
    (slice [add,kv] []).1 ≠ (slice [sub,kv] []).1 := by decide

/-- Monomorphic `Nat`-word instantiation of `equal_cores` for code-contract witness binding. -/
theorem demanded_plan_certificate_nat_sound (math : Math Nat) (ref candidate : List Op)
    (demand : List Nat) (s : State Nat)
    (certificate : (slice ref demand).1 = (slice candidate demand).1) :
    Agree demand (run math s ref) (run math s candidate) :=
  equal_cores math ref candidate demand s certificate

/-- Code-bound admissibility model for `kernel/tile-schedule/tile-dispatch-solver.ss`. -/
def tileDispatchSolverAdmissible (batchB dimN dimK coreSram tileSram sliceUs : Nat) : Bool :=
  decide (1 ≤ batchB ∧ batchB ≤ 64) &&
  decide (1 ≤ dimN) &&
  decide (1 ≤ dimK) &&
  decide (1 ≤ coreSram) &&
  decide (tileSram ≤ coreSram) &&
  decide (500 ≤ sliceUs ∧ sliceUs ≤ 4000)

theorem tileDispatchSolverFailClosed
    (batchB dimN dimK coreSram tileSram sliceUs : Nat)
    (h : batchB = 0 ∨ batchB > 64 ∨ dimN = 0 ∨ dimK = 0 ∨ coreSram = 0 ∨
         tileSram > coreSram ∨ sliceUs < 500 ∨ sliceUs > 4000) :
    tileDispatchSolverAdmissible batchB dimN dimK coreSram tileSram sliceUs = false := by
  unfold tileDispatchSolverAdmissible
  rcases h with rfl | hb | rfl | rfl | rfl | hsr | hlo | hhi
  · simp
  · have : ¬(1 ≤ batchB ∧ batchB ≤ 64) := by omega
    simp [this]
  · simp
  · simp
  · simp
  · have : ¬(tileSram ≤ coreSram) := by omega
    simp [this]
  · have : ¬(500 ≤ sliceUs ∧ sliceUs ≤ 4000) := by omega
    simp [this]
  · have : ¬(500 ≤ sliceUs ∧ sliceUs ≤ 4000) := by omega
    simp [this]

private def buggyTileDispatchStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (1, 8192, false) => [("solveTileDispatchStep", (16, 12288, false))]
  | (16, 12288, false) => [("buggy_nonpos_dim_or_sram_overflow", (0, 65536, true))]
  | _ => []

private def buggyTileDispatchSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, 8192, false))
    [(1, 8192, false), (16, 12288, false), (0, 65536, true)]
    buggyTileDispatchStep

theorem backwardSearchRefutesTileDispatchBypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyTileDispatchSys [(0, 65536, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (1, 8192, false)
          , steps := [("solveTileDispatchStep", (16, 12288, false)),
                      ("buggy_nonpos_dim_or_sram_overflow", (0, 65536, true))] },
          by native_decide, rfl⟩

private def fixedTileDispatchStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (1, 8192, false) => [("solveTileDispatchStep", (16, 12288, false))]
  | (16, 12288, false) => [("solveTileDispatchStep", (32, 24576, false))]
  | _ => []

private def fixedTileDispatchSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, 8192, false))
    [(1, 8192, false), (16, 12288, false), (32, 24576, false), (0, 65536, true)]
    fixedTileDispatchStep

theorem backwardSearchProvesTileDispatchBypassUnreachable :
    (LeanPoo.Verification.backwardSearch fixedTileDispatchSys [(0, 65536, true)] 6 32).isRefuted = false :=
  rfl

#guard tileDispatchSolverAdmissible 16 512 512 32768 12288 1200 == true
#guard tileDispatchSolverAdmissible 0 512 512 32768 12288 1200 == false
#guard tileDispatchSolverAdmissible 16 512 512 32768 65536 1200 == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: tileDispatchSolverAdmissibilityAndParetoSafetyEntry
  proves: [
    demanded_plan_certificate_nat_sound,
    tileDispatchSolverFailClosed,
    backwardSearchRefutesTileDispatchBypass,
    backwardSearchProvesTileDispatchBypassUnreachable
  ]

end Kontinuum.DemandedPlanCertificate
