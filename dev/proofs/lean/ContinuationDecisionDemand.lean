-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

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

#print axioms equivalent_unfold
#print axioms stable_relation
#print axioms delayed_exact
#print axioms unforced_iff
#print axioms must_resolve
#print axioms demand_threshold
#print axioms demand_accounts
end Kontinuum.ContinuationDecisionDemand
