-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace Kontinuum.LineageAttention

/-- A handle denotes one immutable, pinned block in a fixed layer/layout and
    sharing domain. Its generation changes on physical reuse. Callers pass
    only readable *full* blocks and bind their logical origin in the plan. -/
structure Page where
  arena : Nat
  slab : Nat
  generation : Nat
  deriving DecidableEq

def commonBlocks : List Page → List Page → List Page
  | a :: as', b :: bs => if a = b then a :: commonBlocks as' bs else []
  | _, _ => []

/-- The certificate covers exactly the longest valid initial run. No
    assumption about the equality of the rows' private root IDs is needed. -/
theorem certified_prefix (a b : List Page) :
    let pages := commonBlocks a b
    a.take pages.length = pages ∧ b.take pages.length = pages ∧
    (a[pages.length]? = b[pages.length]? → a[pages.length]? = none) := by
  induction a generalizing b with
  | nil => cases b <;> simp [commonBlocks]
  | cons x xs ih =>
    cases b with
    | nil => simp [commonBlocks]
    | cons y ys =>
      by_cases eq : x = y
      · subst y
        simpa [commonBlocks] using ih ys
      · simp [commonBlocks, eq]

/-- Resolve only against the frozen storage map. Looking up the certificate
    once supplies precisely the words both original row tables would read. -/
theorem certified_loads (resolve : Page → K) (a b : List Page) :
    let pages := commonBlocks a b
    (a.take pages.length).map resolve = pages.map resolve ∧
    (b.take pages.length).map resolve = pages.map resolve := by
  obtain ⟨l,r,_⟩ := certified_prefix a b
  exact ⟨congrArg (List.map resolve) l,congrArg (List.map resolve) r⟩

def groupBlocks (first : List Page) (rest : List (List Page)) := rest.foldl commonBlocks first

theorem group_sound (first : List Page) (rest : List (List Page)) :
    ∀ row ∈ first :: rest, (groupBlocks first rest).IsPrefix row := by
  induction rest generalizing first with
  | nil => simp [groupBlocks]
  | cons r rs ih =>
    obtain ⟨left,right,_⟩ := certified_prefix first r
    have sub := ih (commonBlocks first r)
    have head := sub _ (List.mem_cons_self ..)
    intro row member
    change (groupBlocks (commonBlocks first r) rs).IsPrefix row
    rcases List.mem_cons.mp member with h | tail
    · subst row; exact head.trans (List.prefix_iff_eq_take.mpr left.symm)
    · rcases List.mem_cons.mp tail with h | inRest
      · subst row; exact head.trans (List.prefix_iff_eq_take.mpr right.symm)
      · exact sub _ (List.mem_cons_of_mem _ inRest)

/-- One reference work item can carry a slab index, split and lane layout.
    The row parameter carries Q, its mask, absolute positions and private
    state. The accumulator may contain all eight partials. No algebraic law
    is assumed of a rounded word operation. -/
def broadcast (step : Q → A → K → A) (tiles : List K) (rows : List (Q × A)) :
    List (Q × A) :=
  tiles.foldl (fun states tile => states.map fun (q,s) => (q,step q s tile)) rows

theorem broadcast_same_order (step : Q → A → K → A) (tiles : List K) (rows : List (Q × A)) :
    broadcast step tiles rows = rows.map (fun (q,s) => (q,tiles.foldl (step q) s)) := by
  induction tiles generalizing rows with
  | nil => simp [broadcast]
  | cons tile tiles ih =>
    change broadcast step tiles _ = _
    rw [ih]
    simp [List.map_map, Function.comp_def]

/-- Each row consumes its private suffix and uses its own final split merge.
    Row tags travel with the result through any packing order. -/
theorem shared_decode (step : Q → A → K → A) (shared : List K) (suffix : Q → List K)
    (finish : Q → A → O) (rows : List (Q × A)) :
    (broadcast step shared rows).map (fun (q,s) => (q,finish q ((suffix q).foldl (step q) s))) =
    rows.map (fun (q,s) => (q,finish q ((shared ++ suffix q).foldl (step q) s))) := by
  rw [broadcast_same_order]
  simp [List.map_map, Function.comp_def, List.foldl_append]

/-- Exact-arithmetic Hydragen identity for one output lane. Inputs are the
    per-query (unnormalized weight × value, weight) terms on a common scale.
    Keeping both parts also covers an empty segment. -/
abbrev Pair := Rat × Rat
def combine (x y : Pair) : Pair := (x.1 + y.1, x.2 + y.2)
def totals : List Pair → Pair := List.foldr combine (0,0)

theorem segment_totals (p s : List Pair) : totals (p ++ s) = combine (totals p) (totals s) := by
  induction p with
  | nil => simp [totals,combine,Rat.zero_add]
  | cons x xs ih =>
    change combine x (totals (xs ++ s)) = combine (combine x (totals xs)) (totals s)
    rw [ih]
    simp [combine, Rat.add_assoc]

-- Three exactly representable FP16 inputs, added in FP32. Equal unnormalized
-- weights give different numerators under reassociation.
#guard (32768 + (-32768) + (1/2048) : Float32) != (32768 + ((-32768) + (1/2048)) : Float32)

/-- Slab-to-threadgroup traffic in one layer/head/block position. One entry
    per active row, one inner list per threadgroup. L2/DRAM bytes are outside
    this model. The split loop assigns each logical block to one split. -/
def slabLoads (groups : List (List Nat)) : Nat := (groups.map fun g => g.eraseDups.length).sum

def alternating : List Nat := [1,2,1,2,1,2,1,2]
example : slabLoads [alternating,alternating] = 4 := by decide
example : slabLoads [List.replicate 8 1,List.replicate 8 2] = 2 := by decide
example : 4096 * slabLoads [List.replicate 8 1,List.replicate 8 1] + 16*128 = 10240 := by decide
example : 4096 + 16*128 = 6144 := by decide
example : 10240 * 2 * 128 * 2 * 4 * 28 = 560 * 1048576 := by decide
example : 6144 * 2 * 128 * 2 * 4 * 28 = 336 * 1048576 := by decide
example : (16 * (64/8) + 16 * (32/8)) * (4096/16) = 49152 := by decide

/-- Two legal plans at the same exposed continuation boundary. Costs use a
    common time unit. Holding includes the estimated opportunity cost over
    the horizon. Forced device pins are outside this discretionary budget. -/
structure BoundaryPlan where
  exactResume : Bool
  extraBytes : Nat
  nowCost : Nat
  resumeCost : Nat
  deriving DecidableEq

def cost (p : BoundaryPlan) (hits trials : Nat) := trials*p.nowCost + hits*p.resumeCost
abbrev feasible (p : BoundaryPlan) (available : Nat) := p.exactResume = true ∧ p.extraBytes ≤ available

def choose (keep redo : BoundaryPlan) (space hits trials : Nat) : Option BoundaryPlan :=
  if feasible keep space then
    if feasible redo space ∧ cost redo hits trials < cost keep hits trials then some redo else some keep
  else if feasible redo space then some redo else none

theorem choose_minimum (a b p : BoundaryPlan) (space h n : Nat)
    (won : choose a b space h n = some p) :
    feasible p space ∧ (∀ x, (x = a ∨ x = b) → feasible x space → cost p h n ≤ cost x h n) := by
  unfold choose at won
  split at won <;> split at won <;> simp_all
  all_goals grind

-- Normalized illustrative costs, one possible use in four arrivals. Under
-- pressure the cheaper retained plan cannot borrow the outstanding pins.
example : choose ⟨true,8,2,0⟩ ⟨true,0,0,12⟩ 8 1 4 = some ⟨true,8,2,0⟩ := by decide
example : choose ⟨true,8,2,0⟩ ⟨true,0,0,12⟩ 7 1 4 = some ⟨true,0,0,12⟩ := by decide
example : choose ⟨true,8,2,0⟩ ⟨true,0,0,12⟩ 8 0 4 = some ⟨true,0,0,12⟩ := by decide
example : choose ⟨true,8,2,0⟩ ⟨false,0,0,0⟩ 7 1 4 = none := by decide

end Kontinuum.LineageAttention

namespace Kontinuum.LineageAttention.Admission

/-- Absolute times in one clock domain for a reserved FIFO position. The
    coalescer may inspect other messages while this opportunity is held. -/
structure Gates where
  actorLag : Nat       -- both the notice and the slot are ready to the next coalescer turn
  slotFree : Nat       -- one reusable command slot
  deviceFree : Nat     -- completion of earlier work on the ordered device queue
  olderRetired : Nat   -- delivery/reap of earlier FIFO tickets

structure Route where
  pack : Nat           -- validate, freeze, encode and submit after slot acquisition
  device : Nat         -- device service through completion
  adopt : Nat          -- fence delivery/retire plus check, owner turn and seal

def finish (g : Gates) (r : Route) (wake : Nat) : Nat :=
  max (max (max wake g.slotFree + g.actorLag + r.pack) g.deviceFree + r.device)
    g.olderRetired + r.adopt

theorem finish_bounds (g : Gates) (r : Route) (t d : Nat) :
    finish g r t ≤ d ↔ t + g.actorLag + r.pack + r.device + r.adopt ≤ d ∧
      g.slotFree + g.actorLag + r.pack + r.device + r.adopt ≤ d ∧
      g.deviceFree + r.device + r.adopt ≤ d ∧ g.olderRetired + r.adopt ≤ d := by
  unfold finish
  omega

/-- None means even an immediate notification at the clock origin cannot
    certify this reservation. A Nat subtraction alone would hide this case. -/
def latest (g : Gates) (r : Route) (d : Nat) : Option Nat :=
  if finish g r 0 ≤ d then some (d - (g.actorLag + r.pack + r.device + r.adopt)) else none

theorem last_wake_exact (g : Gates) (r : Route) (d t : Nat) :
    finish g r t ≤ d ↔ ∃ last, latest g r d = some last ∧ t ≤ last := by
  simp only [latest,finish_bounds]
  split <;> simp_all <;> omega

theorem actual_finish (g actual : Gates) (r used : Route) (t d : Nat)
    (lag : actual.actorLag ≤ g.actorLag) (slot : actual.slotFree ≤ g.slotFree)
    (queue : actual.deviceFree ≤ g.deviceFree) (fifo : actual.olderRetired ≤ g.olderRetired)
    (pack : used.pack ≤ r.pack) (gpu : used.device ≤ r.device) (adopt : used.adopt ≤ r.adopt)
    (fit : finish g r t ≤ d) : finish actual used t ≤ d := by
  rw [finish_bounds] at fit ⊢
  omega

/-- A timely group requires its live grants as well as its cost bound.
    Every possible wake (including a timeout or cancellation of a peer)
    may instead select the protected solo route. -/
def dispatch (g : Gates) (solo group : Route) (d : Nat) (cohort : Nat → Bool)
    (horizon t : Nat) : Nat × Route :=
  match horizon with
  | 0 => if cohort t && decide (finish g group t ≤ d) then (t, group) else (t, solo)
  | n+1 =>
    if cohort t && decide (finish g group t ≤ d) then (t,group)
    else if finish g solo (t+1) ≤ d ∧ finish g group (t+1) ≤ d then
      dispatch g solo group d cohort n (t+1)
    else (t,solo)

theorem any_arrivals (g : Gates) (solo group : Route) (d : Nat) (cohort : Nat → Bool)
    (horizon t : Nat) (reserve : finish g solo t ≤ d) :
    let pick := dispatch g solo group d cohort horizon t
    t ≤ pick.1 ∧ pick.1 ≤ t+horizon ∧ finish g pick.2 pick.1 ≤ d := by
  induction horizon generalizing t with
  | zero => simp only [dispatch]; split <;> simp_all
  | succ n ih =>
    simp only [dispatch]
    split
    · simp_all
    · split
      · rename_i waitOK
        have h := ih (t+1) waitOK.1
        dsimp at h ⊢
        omega
      · simp_all

def exampleGates : Gates := ⟨1,3,5,9⟩
def soloB : Route := ⟨1,4,2⟩
def cohortB : Route := ⟨2,5,2⟩
example : latest exampleGates soloB 15 = some 7 ∧ latest exampleGates cohortB 15 = some 5 := by decide
example : (dispatch exampleGates soloB cohortB 15 (fun _ => false) 15 0).1 = 5 := by decide
example : latest {exampleGates with olderRetired := 14} soloB 15 = none := by decide

end Kontinuum.LineageAttention.Admission
