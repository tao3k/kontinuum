-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.StructuralDecisionPanel

/-- The authority resolves a closed structural observation or admits a ranked
choice. Missing authority, insufficient evidence and a closed empty inventory
may all decline, but carry different receipts in the protocol model. -/
inductive Gate (A Q : Type) where
  | closed (answer : A)
  | rank (question : Q)

def interpret (ranker : Q → A) : Gate A Q → A
  | .closed a => a
  | .rank q => ranker q

/-- A required choice can skip any lawful ranker precisely when every legal
target has the same downstream observation. The observer may expose an ID
or a coarser routing decision. Every candidate is attainable in this law. -/
theorem uniform_choices (first : A) (rest : List A) (observe : A → O) :
    (∀ i ∈ first :: rest, ∀ j ∈ first :: rest, observe i = observe j) ↔
      ∀ x ∈ rest, observe x = observe first := by
  constructor
  · intro same x hx
    exact same x (by simp [hx]) first (by simp)
  · intro tail i hi j hj
    have atFirst (x : A) (hx : x ∈ first :: rest) : observe x = observe first := by
      rcases List.mem_cons.mp hx with h|h
      · exact congrArg observe h
      · exact tail x h
    exact (atFirst i hi).trans (atFirst j hj).symm

/-- Characterize exactly when every possible ranker is observationally
irrelevant, for a Boolean action observable with two possible rankings. -/
theorem can_omit_iff (g : Gate Bool Q) :
    (∀ f h : Q → Bool, interpret f g = interpret h g) ↔ ∃ a, g = .closed a := by
  cases g with
  | closed a => simp [interpret]
  | rank q =>
    constructor
    · intro allAgree
      simpa [interpret] using allAgree (fun _ => false) (fun _ => true)
    · simp

/-- An addressed residual answer depends only on its prefix and its own head.
Candidate IDs, calibration, numeric contract and view belong to these keys. -/
theorem isolated_panel (encode : K → E) (head : E → Q → A) (jobs : List (Gate A Q))
    (k : K) (batch : List Q → Q → A)
    (isolated : ∀ q ∈ jobs, ∀ id, q = .rank id →
      batch (jobs.filterMap (fun | .rank x => some x | .closed _ => none)) id = head (encode k) id) :
    jobs.map (interpret (batch (jobs.filterMap (fun | .rank x => some x | .closed _ => none)))) =
      jobs.map (interpret (head (encode k))) := by
  apply List.map_congr_left
  intro g hg
  cases g with
  | closed a => rfl
  | rank q => exact isolated (.rank q) hg q rfl

/-- A registered dependency projection justifies carrying the answer only
when both the graph gate and the model's full input/head observation survive. -/
theorem carry_answer (a b : Gate A Q) (old fresh : Q → A) (sameGate : a = b)
    (equiv : ∀ q, b = .rank q → old q = fresh q) :
    interpret old a = interpret fresh b := by
  subst a
  cases b with
  | closed x => rfl
  | rank q => exact equiv q rfl

theorem unread_head [DecidableEq Q] (seen : List Q) (q : Q) (missing : q ∉ seen) :
    ∃ f h : Q → Bool, (∀ j ∈ seen, f j = h j) ∧ f q ≠ h q := by
  refine ⟨fun _ => false, fun x => decide (x = q), ?_, by simp⟩
  intro j hj
  have ne : j ≠ q := fun eq => missing (eq ▸ hj)
  simp [ne]

structure Family where
  total : Nat
  residual : Nat
  prefill : Nat
  head : Nat
  bundle : Nat
  early : Nat

inductive Mode where
  | eagerSingle | eagerPanel | earlySingle | earlyPanel
  deriving DecidableEq, Repr

def runCost (f : Family) (count : Nat) (shared : Bool) :=
  if count = 0 then 0 else count*f.head +
    (if shared then f.prefill+f.bundle else count*f.prefill)

def price (f : Family) : Mode → Nat
  | .eagerSingle => runCost f f.total false
  | .eagerPanel => runCost f f.total true
  | .earlySingle => f.early + runCost f f.residual false
  | .earlyPanel => f.early + runCost f f.residual true

def cheapest (f : Family) := min (min (price f .eagerSingle) (price f .eagerPanel))
                                 (min (price f .earlySingle) (price f .earlyPanel))

theorem family_optimum (f : Family) :
    (∃ m, price f m = cheapest f) ∧ ∀ m, cheapest f ≤ price f m := by
  have pick (a b : Nat) : min a b = a ∨ min a b = b := by omega
  constructor
  · rcases pick (min (price f .eagerSingle) (price f .eagerPanel))
                (min (price f .earlySingle) (price f .earlyPanel)) with h|h
    · rcases pick (price f .eagerSingle) (price f .eagerPanel) with a|a
      · exact ⟨.eagerSingle,(h.trans a).symm⟩
      · exact ⟨.eagerPanel,(h.trans a).symm⟩
    · rcases pick (price f .earlySingle) (price f .earlyPanel) with a|a
      · exact ⟨.earlySingle,(h.trans a).symm⟩
      · exact ⟨.earlyPanel,(h.trans a).symm⟩
  · intro m
    cases m <;> unfold cheapest <;> omega

theorem independent_optimum (fs : List Family) (choose : Family → Mode) :
    (fs.map cheapest).sum ≤ (fs.map (fun f => price f (choose f))).sum := by
  induction fs with
  | nil => simp
  | cons f fs ih => exact Nat.add_le_add ((family_optimum f).2 _) ih

theorem panel_threshold (f : Family) (n : Nat) :
    runCost f (n+1) true < runCost f (n+1) false ↔ f.bundle < n*f.prefill := by
  simp [runCost,Nat.add_mul]
  omega

theorem partial_filter_threshold (f : Family) (n r : Nat) (hr : 0 < r) (hn : 0 < n) :
    f.early + runCost f r true < runCost f n true ↔ f.early+r*f.head < n*f.head := by
  simp [runCost,Nat.ne_of_gt hr,Nat.ne_of_gt hn]
  omega

/-- The first head builds once or reads an already warm prefix at its marginal
price. Each additional solo head pays one marginal KV hit. Both arms pay for
the same heads. This comparator can retain the full prefix across the wave. -/
def memoSolo (f : Family) (n hit : Nat) :=
  if n = 0 then 0 else f.prefill + n*f.head + (n-1)*hit

theorem memo_panel_threshold (f : Family) (n hit : Nat) :
    runCost f (n+1) true < memoSolo f (n+1) hit ↔ f.bundle < n*hit := by
  simp [runCost,memoSolo]
  omega

def fixture (p r : Nat) : Family := ⟨4,r,p,3,2,2⟩
def bill (p : Nat) (m : Mode) := 34 + ([0,2,3].map (fun r => price (fixture p r) m)).sum

def memoBill (p hit : Nat) (early : Bool) :=
  34 + ([0,2,3].map (fun r =>
    if early then 2 + memoSolo (fixture p r) r hit else memoSolo (fixture p r) 4 hit)).sum

theorem memo_comparator :
    memoBill 24 0 false = 142 ∧ memoBill 24 0 true = 103 ∧
    memoBill 24 1 true = 106 ∧ memoBill 24 2 true = 109 := by decide

/-- Scope 1's two residual targets can be projected to their sole observable
queue. Scope 2 still sees the actual ID. Charge four extra qualification
units even when the prefix was already resident. -/
theorem queue_consumer_invoices :
    34 + 3*2 + 4 + runCost (fixture 24 3) 3 true = 79 ∧
    34 + 3*2 + 4 + memoSolo (fixture 24 3) 3 0 = 77 ∧
    34 + 3*2 + 4 + memoSolo (fixture 0 3) 3 0 = 53 := by decide

theorem campaign_invoices :
    ([Mode.eagerSingle,.eagerPanel,.earlySingle,.earlyPanel].map (bill 24)) = [358,148,175,107] ∧
    ([Mode.eagerSingle,.eagerPanel,.earlySingle,.earlyPanel].map (bill 0)) = [70,76,55,59] ∧
    34 + ([0,2,3].map (fun r => cheapest (fixture 24 r))).sum = 107 ∧
    34 + ([0,2,3].map (fun r => cheapest (fixture 0 r))).sum = 55 := by decide

#print axioms can_omit_iff
#print axioms uniform_choices
#print axioms isolated_panel
#print axioms carry_answer
#print axioms unread_head
#print axioms family_optimum
#print axioms independent_optimum
#print axioms panel_threshold
#print axioms partial_filter_threshold
#print axioms memo_panel_threshold
#print axioms memo_comparator
#print axioms queue_consumer_invoices
#print axioms campaign_invoices

def serverWireRouteContractAdmissible (admittedRouteCount : Nat)
    (travOrBadEnvelopeAdmitted routeContractSealed : Bool) : Bool :=
  decide (admittedRouteCount = 5) && (!travOrBadEnvelopeAdmitted) && routeContractSealed

theorem serverWireRouteContractAdmissibleFailClosed (admittedRouteCount : Nat)
    (travOrBadEnvelopeAdmitted routeContractSealed : Bool)
    (h : serverWireRouteContractAdmissible admittedRouteCount travOrBadEnvelopeAdmitted routeContractSealed = true) :
    admittedRouteCount = 5 ∧ travOrBadEnvelopeAdmitted = false ∧ routeContractSealed = true := by
  unfold serverWireRouteContractAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

private def buggyRouteContractStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_trav_or_bad_envelope", (0, false))]
  | _ => []

private def buggyRouteContractSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyRouteContractStep

theorem backwardSearchRefutesRouteContractTravOrBadEnvelope :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyRouteContractSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_trav_or_bad_envelope", (0, false))] },
   by rfl, rfl⟩

private def fixedRouteContractStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepValidate", (1, true))]
  | _ => []

private def fixedRouteContractSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedRouteContractStep

theorem backwardSearchProvesRouteContractTravOrBadEnvelopeUnreachable :
    (LeanPoo.Verification.backwardSearch fixedRouteContractSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard serverWireRouteContractAdmissible 5 false true == true
#guard serverWireRouteContractAdmissible 5 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: serverWireRouteContractSafetyEntry
  proves: [
    family_optimum,
    independent_optimum,
    panel_threshold,
    partial_filter_threshold,
    memo_panel_threshold,
    memo_comparator,
    queue_consumer_invoices,
    campaign_invoices,
    serverWireRouteContractAdmissibleFailClosed,
    backwardSearchRefutesRouteContractTravOrBadEnvelope,
    backwardSearchProvesRouteContractTravOrBadEnvelopeUnreachable
  ]

end Kontinuum.StructuralDecisionPanel
