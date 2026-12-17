-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.ContinuationDecisionDemand

/-- One deterministic reaction at a resume boundary. The observation includes
ordered effects, their owners, and every output the contract exposes. -/
abbrev Step (S E O : Type) := S → E → O × S

def trace (step : Step S E O) (s : S) : List E → List O
  | [] => []
  | e :: rest => (step s e).1 :: trace step (step s e).2 rest

def Equivalent (step : Step S E O) (a b : S) := ∀ es, trace step a es = trace step b es

theorem equivalent_unfold (step : Step S E O) (a b : S) :
    Equivalent step a b ↔ ∀ e, (step a e).1 = (step b e).1 ∧
      Equivalent step (step a e).2 (step b e).2 := by
  constructor
  · intro h e
    exact ⟨(List.cons.inj (h [e])).1, fun es => (List.cons.inj (h (e :: es))).2⟩
  · intro h es
    cases es with
    | nil => rfl
    | cons e es => simp only [trace, (h e).1, (h e).2 es]

theorem stable_relation (step : Step S E O) (r : S → S → Prop)
    (closed : ∀ a b, r a b → ∀ e, (step a e).1 = (step b e).1 ∧
      r (step a e).2 (step b e).2) {a b : S} (related : r a b) :
    Equivalent step a b := by
  intro es
  induction es generalizing a b with
  | nil => rfl
  | cons e es ih =>
    obtain ⟨same, successors⟩ := closed a b related e
    simp only [trace, same, ih successors]

/-- Requalify a control relation across a publication that uniformly
transforms outputs on each event. The new owner must deliver the new
output. Old output bytes and old effect receipts need not be valid. -/
theorem transport_relation (old : Step S E O) (fresh : Step S E P)
    (translate : E → O → P)
    (image : ∀ s e, fresh s e = (translate e (old s e).1, (old s e).2))
    {a b : S} (h : Equivalent old a b) : Equivalent fresh a b := by
  apply stable_relation fresh (Equivalent old) _ h
  intro x y related e
  obtain ⟨same,tail⟩ := (equivalent_unfold old x y).mp related e
  simp only [image, same, tail, and_self]

def selected (right : Bool) (a b : S) := if right then b else a

/-- The ranker is pure and bound to the original invocation. The evaluator
consults its latent answer only in the first divergent arm. The flag counts
consultation. Terminal release of an unforced binding is a caller operation. -/
def delayed [DecidableEq O] (step : Step S E O) (right : Bool) (a b : S) :
    List E → List O × Bool
  | [] => ([], false)
  | e :: es =>
    let x := step a e
    let y := step b e
    if x.1 = y.1 then
      let tail := delayed step right x.2 y.2 es
      (x.1 :: tail.1, tail.2)
    else (trace step (selected right a b) (e :: es), true)

theorem delayed_exact [DecidableEq O] (step : Step S E O) (right : Bool)
    (a b : S) (es : List E) :
    (delayed step right a b es).1 = trace step (selected right a b) es := by
  induction es generalizing a b with
  | nil => rfl
  | cons e es ih =>
    by_cases same : (step a e).1 = (step b e).1
    · cases right <;> simp [delayed, selected, trace, same, ih]
    · simp [delayed, same]

theorem unforced_iff [DecidableEq O] (step : Step S E O) (right : Bool)
    (a b : S) (es : List E) :
    (delayed step right a b es).2 = false ↔ trace step a es = trace step b es := by
  induction es generalizing a b with
  | nil => simp [delayed,trace]
  | cons e es ih =>
    by_cases same : (step a e).1 = (step b e).1 <;> simp [delayed,trace,same,ih]

/-- No answer-blind deterministic evaluator can serve both latent choices
on a distinguishing history. This is a query lower bound for opaque rankers. -/
theorem must_resolve (step : Step S E O) (a b : S) (es : List E)
    (different : trace step a es ≠ trace step b es) :
    ¬ ∃ out, ∀ right, out = trace step (selected right a b) es := by
  rintro ⟨out,all⟩
  exact different ((all false).symm.trans (all true))

/-- Per-wave setup and lookup already paid by both static-analysis arms.
In a two-event episode each pending request pays two comparisons, one
capture, one holding interval and one release. Forced work rechecks its cut. -/
def staticWork (common eligible score : Nat) := common + eligible * score
def delayWork (common eligible forced score : Nat) :=
  common + eligible * 5 + forced + forced * score

theorem demand_threshold (common eligible forced score : Nat) (h : forced ≤ eligible) :
    delayWork common eligible forced score < staticWork common eligible score ↔
    eligible * 5 + forced < (eligible - forced) * score := by
  have split : eligible * score = (eligible - forced) * score + forced * score := by
    rw [← Nat.add_mul, Nat.sub_add_cancel h]
  unfold delayWork staticWork
  omega

theorem demand_accounts :
    (48 + 12 * 27, staticWork 72 8 27, delayWork 72 8 3 27) = (372,288,196) ∧
    (48 + 12 * 3, staticWork 72 8 3, delayWork 72 8 3 3) = (84,96,124) ∧
    delayWork 72 8 6 27 < staticWork 72 8 27 ∧
    delayWork 72 8 7 27 > staticWork 72 8 27 := by decide

theorem dispatch_threshold (base comparisons build lookup : Nat) :
    base + build + comparisons * lookup < base + comparisons ↔
      build + comparisons * lookup < comparisons := by omega

/-- Frames along a path in the original physical expression, from the edited
leaf towards the root. Each frame names the sibling subtree and original
operator. leftHole preserves the original argument order. -/
structure Frame (K I : Type) where
  operator : K
  sibling : I
  leftHole : Bool

def ascend (op : K → V → V → V) (readSibling : I → V) (v : V) : List (Frame K I) → V
  | [] => v
  | f :: fs =>
    let sibling := readSibling f.sibling
    let parent := if f.leftHole then op f.operator v sibling else op f.operator sibling v
    ascend op readSibling parent fs

theorem repair_path (op : K → V → V → V) (saved current : I → V)
    (fs : List (Frame K I)) (v : V) (covered : ∀ f ∈ fs, saved f.sibling = current f.sibling) :
    ascend op saved v fs = ascend op current v fs := by
  induction fs generalizing v with
  | nil => rfl
  | cons f fs ih =>
    simp only [ascend, covered f (by simp)]
    exact ih _ (fun g h => covered g (by simp [h]))

theorem joint_accounts :
    staticWork 72 8 63 = 576 ∧ delayWork 72 8 3 63 = 304 ∧
    144 + staticWork 72 8 14 = 328 ∧ 144 + delayWork 72 8 3 14 = 301 ∧
    144 + delayWork 72 8 2 14 > delayWork 72 8 2 63 := by decide

#print axioms equivalent_unfold
#print axioms stable_relation
#print axioms transport_relation
#print axioms delayed_exact
#print axioms unforced_iff
#print axioms must_resolve
#print axioms demand_threshold
#print axioms demand_accounts
#print axioms dispatch_threshold
#print axioms repair_path
#print axioms joint_accounts

def appleSiliconProAdmissible (tierCode narrowMilli zeroShiftMilli epilogueMilli : Nat)
    (machineSealed : Bool) : Bool :=
  decide (tierCode ≥ 1) && decide (tierCode ≤ 3) &&
  decide (narrowMilli ≥ 1) && decide (zeroShiftMilli ≥ 1) &&
  decide (epilogueMilli ≥ 1) && machineSealed

theorem appleSiliconProAdmissibleFailClosed (tierCode narrowMilli zeroShiftMilli epilogueMilli : Nat)
    (machineSealed : Bool)
    (h : appleSiliconProAdmissible tierCode narrowMilli zeroShiftMilli epilogueMilli machineSealed = true) :
    tierCode ≥ 1 ∧ tierCode ≤ 3 ∧ narrowMilli ≥ 1 ∧ zeroShiftMilli ≥ 1 ∧
    epilogueMilli ≥ 1 ∧ machineSealed = true := by
  unfold appleSiliconProAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1.1, h.1.1.1.1.2, h.1.1.1.2, h.1.1.2, h.1.2, h.2⟩

private def buggyAppleSiliconProStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_bad_factor_or_tier", (0, false))]
  | _ => []

private def buggyAppleSiliconProSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyAppleSiliconProStep

theorem backwardSearchRefutesAppleSiliconProBadFactorOrTier :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyAppleSiliconProSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_bad_factor_or_tier", (0, false))] },
   by rfl, rfl⟩

private def fixedAppleSiliconProStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepProSpec", (1, true))]
  | _ => []

private def fixedAppleSiliconProSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedAppleSiliconProStep

theorem backwardSearchProvesAppleSiliconProBadFactorOrTierUnreachable :
    (LeanPoo.Verification.backwardSearch fixedAppleSiliconProSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard appleSiliconProAdmissible 2 900 800 1050 true == true
#guard appleSiliconProAdmissible 0 0 0 0 false == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: profilesPlatformsAppleSiliconProSafetyEntry
  proves: [
    demand_threshold,
    demand_accounts,
    dispatch_threshold,
    joint_accounts,
    appleSiliconProAdmissibleFailClosed,
    backwardSearchRefutesAppleSiliconProBadFactorOrTier,
    backwardSearchProvesAppleSiliconProBadFactorOrTierUnreachable
  ]

end Kontinuum.ContinuationDecisionDemand
