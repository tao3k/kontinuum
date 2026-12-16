-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.GraphKvTransitionReuse

/-- Exact scalar instance of a block map. A provider can supply a richer
    summary only if applying it refines the observed transition on every
    admitted incoming state. -/
structure Affine where
  scale : Int
  bias : Int
deriving DecidableEq, Repr

def applyTo (op : Affine) (x : Int) := op.scale * x + op.bias

/-- Run earlier, then later. Noncommutative even over exact integers. -/
def followedBy (earlier later : Affine) : Affine :=
  ⟨later.scale * earlier.scale, later.scale * earlier.bias + later.bias⟩

theorem order_exact (a b : Affine) (x : Int) :
    applyTo (followedBy a b) x = applyTo b (applyTo a x) := by
  simp [applyTo, followedBy, Int.mul_add, Int.mul_assoc, Int.add_assoc]

def summarize : List Affine → Affine
  | [] => ⟨1,0⟩
  | a :: rest => followedBy a (summarize rest)

theorem apply_fresh_input (ops : List Affine) (x : Int) :
    applyTo (summarize ops) x = ops.foldl (fun s op => applyTo op s) x := by
  induction ops generalizing x with
  | nil => simp [summarize, applyTo]
  | cons a rest ih => simpa [summarize, order_exact] using ih (applyTo a x)

def sample : List Affine := [⟨2,1⟩, ⟨3,-4⟩]
example : summarize sample = ⟨6,-1⟩ ∧ applyTo (summarize sample) 5 = 29 ∧
    applyTo (summarize sample) 2 = 11 ∧ summarize sample.reverse ≠ summarize sample := by decide

/-- A terminal map alone cannot reconstruct an observation inside the block. -/
example : let a : List Affine := [⟨1,2⟩, ⟨1,-2⟩]
          let b : List Affine := [⟨1,3⟩, ⟨1,-3⟩]
          summarize a = summarize b ∧ summarize (a.take 1) ≠ summarize (b.take 1) := by decide

-- Binary32 round-to-nearest-even fixture at 2^24. The real-algebra
-- translation summary evaluates differently from the original operation order.
#guard (let x : Float32 := 16777216; ((x + 1) - x) == 0 && (x + (1 - x)) == 1)

theorem break_even (visits setup applyCost saved : Nat) :
    setup + visits * applyCost < visits * (applyCost + saved) ↔ setup < visits * saved := by
  rw [Nat.mul_add]
  omega

/-! ## Code-Bound Plan Bytecode Liveness & Custody Safety
    (`compiler/graph-ir/plan-bytecode.ss`) -/

private def planBytecodeGuardOk
    (nLayers opCount extProviderOps : Nat) (fusedSavedOps generation : Int) (audit0Ulp : Bool) : Bool :=
  decide (1 ≤ nLayers ∧ 1 ≤ opCount ∧ opCount ≤ 4096 ∧
          0 ≤ fusedSavedOps ∧ 0 ≤ generation ∧
          (!audit0Ulp || extProviderOps == 0) = true)

theorem planBytecodeGuardFailClosed
    (nLayers opCount extProviderOps : Nat) (fusedSavedOps generation : Int) (audit0Ulp : Bool) :
    planBytecodeGuardOk nLayers opCount extProviderOps fusedSavedOps generation audit0Ulp = true ↔
      (1 ≤ nLayers ∧ 1 ≤ opCount ∧ opCount ≤ 4096 ∧
       0 ≤ fusedSavedOps ∧ 0 ≤ generation ∧
       (!audit0Ulp || extProviderOps == 0) = true) := by
  simp [planBytecodeGuardOk, decide_eq_true_eq]

private def buggyPlanBytecodeStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (4, 0, false) => [("compilePlanStep", (8, 0, false))]
  | (8, 0, false) => [("buggy_audit_ext_provider_or_neg_param", (4, 2, true))]
  | _ => []

private def buggyPlanBytecodeSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (4, 0, false))
    [(4, 0, false), (8, 0, false), (4, 2, true)]
    buggyPlanBytecodeStep

theorem backwardSearchRefutesPlanBytecodeBypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyPlanBytecodeSys [(4, 2, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (4, 0, false)
          , steps := [("compilePlanStep", (8, 0, false)),
                      ("buggy_audit_ext_provider_or_neg_param", (4, 2, true))] },
          by native_decide, rfl⟩

private def fixedPlanBytecodeStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (4, 0, false) => [("compilePlanStep", (8, 0, false))]
  | (8, 0, false) => [("compilePlanStep", (12, 0, false))]
  | _ => []

private def fixedPlanBytecodeSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (4, 0, false))
    [(4, 0, false), (8, 0, false), (12, 0, false), (4, 2, true)]
    fixedPlanBytecodeStep

theorem backwardSearchProvesPlanBytecodeBypassUnreachable :
    (LeanPoo.Verification.backwardSearch fixedPlanBytecodeSys [(4, 2, true)] 6 32).isRefuted = false :=
  rfl

#guard planBytecodeGuardOk 8 41 0 7 2 true == true
#guard planBytecodeGuardOk 4 21 2 (-1) (-1) true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: planBytecodeLivenessAndCustodySafetyEntry
  proves: [
    order_exact,
    apply_fresh_input,
    break_even,
    planBytecodeGuardFailClosed,
    backwardSearchRefutesPlanBytecodeBypass,
    backwardSearchProvesPlanBytecodeBypassUnreachable
  ]

end Kontinuum.GraphKvTransitionReuse
