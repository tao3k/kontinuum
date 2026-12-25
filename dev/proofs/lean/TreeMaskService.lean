-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import MaskWorkerCrew
import TreeMaskPlan

namespace Kontinuum.TreeMaskService
open ActorServiceClock ActorServiceClock.Cohort MaskWorkerCrew
open TreeMaskPlan.Fixture

/-- A sufficient lowering from the frozen byte parser. Group aliases only
    where their complete spelling and original-ID terminal policy agree.
    Controls excluded by the content view do not acquire an edge. -/
theorem from_token_pieces (p : TreeMaskPlan.Program S) (row : TokenPieceMask.Snapshot P S)
    (cursor : S) (word : Nat → List UInt8) (finish : P → Nat → Option S)
    (hidden : ∀ t, p.classify t = none → row.bytes t = none)
    (spelling : ∀ t c, p.classify t = some c → row.bytes t = some (word c))
    (terminal : ∀ t c, p.classify t = some c → ∀ s, row.finish s t = finish s c)
    (compiled : ∀ c, p.edge cursor c =
      (TokenPieceMask.advance row.step row.start (word c)).bind (fun s => finish s c)) (t : Nat) :
    p.step cursor t = TokenPieceMask.successor row t ∧
    (t ∈ p.image (p.signature cursor) ↔ (TokenPieceMask.successor row t).isSome = true) := by
  have same : p.step cursor t = TokenPieceMask.successor row t := by
    cases h : p.classify t with
    | none => simp [TreeMaskPlan.Program.step,TokenPieceMask.successor,h,hidden t h]
    | some c =>
      simp [TreeMaskPlan.Program.step,TokenPieceMask.successor,h,spelling t c h,compiled,terminal t c h]
  exact ⟨same, by rw [TreeMaskPlan.image_exact,same]⟩

/-- The notification ring may have no space. A durable, generation-checked
    mask bundle is acquired on the bounded scan turn. Charge that turn before
    the existing two-route admission, including its later GPU booking. -/
def lastPublication (slot older : Nat) (low solo pair : Costs)
    (eager due lo width booking : Nat) : Option Nat :=
  (issuedCut slot older low solo pair eager due lo width booking).bind (Stage.visit .scan 1).latest

theorem publication_exact (slot older : Nat) (low solo pair : Costs)
    (eager published due lo width booking : Nat) :
    let wake := (Stage.visit .scan 1).run published
    withinCut published (lastPublication slot older low solo pair eager due lo width booking) ↔
      canHold unit slot older low solo pair eager wake due lo width = true ∧
      max (gpuEnd unit slot solo wake (lo+width)) (gpuEnd unit slot pair wake (lo+width)) ≤ booking := by
  dsimp only
  rw [← issued_cut_exact]
  unfold lastPublication
  cases h : issuedCut slot older low solo pair eager due lo width booking with
  | none => rfl
  | some d => exact stage_inverse (.visit .scan 1) published d

/-- Same grant, a private mask materialization versus one per complete
    grammar signature. Setup must cover discovering every forecast state
    and binding the representatives. Worker cost includes the last release.
    The separate scan owns the acquire and final ticket validation. -/
def published (share : Bool) (warm : List (List Nat)) (grant setup job helpers : Nat) :=
  let jobs := (builds share warm).map (fun _ => job)
  lastTime (schedule (MaskWorkerCrew.uniform (grant+setup) helpers) jobs)

def group : Costs := {bCost with gpu := 5}
def cutoff := lastPublication 0 0 bCost bCost group 13 47 0 0 25
def reviewTime (t : Nat) := cutTime unit 0 0 group ((Stage.visit .scan 1).run t) 0

theorem full_ring_witness :
    cutoff = some 18 ∧
    published true [] 13 1 2 1 = 18 ∧ published false [] 13 0 2 1 = 19 ∧
    reviewTime 18 = 47 ∧ reviewTime 19 = 63 ∧
    published true [] 16 1 2 4 = 19 ∧ published false [] 16 0 2 4 = 18 ∧
    published false [] 13 0 1 1 = 16 := by
  unfold cutoff lastPublication issuedCut canHold
  rw [covers]
  decide

theorem earlier_publication {p t : Nat} {bound : Option Nat}
    (early : p ≤ t) (fits : withinCut t bound) : withinCut p bound := by
  cases bound with
  | none => exact fits
  | some _ => exact Nat.le_trans early fits

/-- Individual worker bounds also cover different actual return orders.
    This applies to cold jobs; warm cells must already be published and pinned. -/
theorem jobs_meet_cut {a b : Times k} {actual budget : List Nat}
    (supply : Within a b) (work : CostsFit actual budget) (publish atGrant : Nat)
    (visible : ∃ e ∈ shardEnds a actual, publish ≤ atGrant+e)
    (fits : withinCut (atGrant+lastTime (schedule b budget)) cutoff) :
    withinCut publish cutoff :=
  earlier_publication (publication_in_budget supply work atGrant publish visible) fits

/-- A two-worker booking can reserve a lane for each whole job. All jobs
    are ready at the quoted dispatch, with no intervening reservations.
    Enumerate classifications on the compiler side, outside the actor turn. -/
structure Bid where
  privateJobs : List Nat
  sharedJob : Nat

def laneFinish (jobs : List Nat) (a b : Nat) : Nat :=
  match jobs with
  | [] => max a b
  | w::ws => min (laneFinish ws (a+w) b) (laneFinish ws a (b+w))

inductive LanePlan : List Nat → Nat → Nat → Nat → Prop
  | done : a ≤ d → b ≤ d → LanePlan [] a b d
  | left : LanePlan ws (a+w) b d → LanePlan (w::ws) a b d
  | right : LanePlan ws a (b+w) d → LanePlan (w::ws) a b d

private theorem minFits (a b d : Nat) : min a b ≤ d ↔ a ≤ d ∨ b ≤ d := by omega

theorem lanes_exact (jobs : List Nat) (a b d : Nat) :
    laneFinish jobs a b ≤ d ↔ LanePlan jobs a b d := by
  induction jobs generalizing a b with
  | nil =>
    constructor
    · intro h; exact .done (Nat.le_trans (Nat.le_max_left ..) h) (Nat.le_trans (Nat.le_max_right ..) h)
    · intro h; cases h with | done x y => exact Nat.max_le.mpr ⟨x,y⟩
  | cons w ws ih =>
    simp only [laneFinish,minFits,ih]
    exact ⟨fun h => h.elim LanePlan.left LanePlan.right,
      fun h => by cases h with | left l => exact Or.inl l | right r => exact Or.inr r⟩

def best : List Bid → List Nat → Bool → Nat → Nat → Nat
  | [],jobs,borrow,start,setup =>
    let grant := start + if borrow then setup else 0
    laneFinish jobs grant grant
  | x::xs,jobs,borrow,start,setup =>
    min (best xs (jobs++x.privateJobs) borrow start setup) (best xs (x.sharedJob::jobs) true start setup)

inductive Choice (start setup due : Nat) : List Bid → List Nat → Bool → Prop
  | issued : LanePlan jobs (start + if b then setup else 0) (start + if b then setup else 0) due →
      Choice start setup due [] jobs b
  | own : Choice start setup due xs (jobs++x.privateJobs) b → Choice start setup due (x::xs) jobs b
  | share : Choice start setup due xs (x.sharedJob::jobs) true → Choice start setup due (x::xs) jobs b

theorem best_exact (xs : List Bid) (jobs : List Nat) (borrow : Bool) (start setup due : Nat) :
    best xs jobs borrow start setup ≤ due ↔ Choice start setup due xs jobs borrow := by
  induction xs generalizing jobs borrow with
  | nil =>
    rw [best,lanes_exact]
    exact ⟨Choice.issued,fun h => by cases h with | issued ok => exact ok⟩
  | cons x xs ih =>
    simp only [best,minFits,ih]
    exact ⟨fun h => h.elim Choice.own Choice.share,
      fun h => by cases h with | own o => exact Or.inl o | share s => exact Or.inr s⟩

def bids := signatures.eraseDups.map fun sig =>
  let own := if sig = [0,3] then 4 else 1
  let pool := if sig = [1,7] then 5 else if sig = [0,3] then 4 else 1
  Bid.mk (List.replicate (signatures.count sig) own) pool

theorem selective_witness :
    laneFinish (bids.flatMap Bid.privateJobs) 13 13 = 19 ∧
    laneFinish (bids.map Bid.sharedJob) 14 14 = 19 ∧
    best bids [] false 13 1 = 18 ∧ Choice 13 1 18 bids [] false ∧
    ¬Choice 13 1 17 bids [] false := by
  simp only [← best_exact]
  decide

#print axioms publication_exact
#print axioms from_token_pieces
#print axioms full_ring_witness
#print axioms jobs_meet_cut
#print axioms best_exact
#print axioms selective_witness
end Kontinuum.TreeMaskService
