-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
namespace Kontinuum.OrgContextDemandBuffer

/-- One governed structural region. Production atoms denote exact, qualified
bindings. Context ownership and visibility survive erasure of agent identity. -/
structure Region where
  corpus : Nat
  sharingDomain : Nat
  selector : Nat
  operator : Nat
  positions : List Nat
  inputs : List Nat
  deriving DecidableEq, Repr

structure Cut where
  revision : Nat
  region : Region
  authorizedActors : List Nat
  deriving DecidableEq, Repr

structure Read where
  actor : Nat
  corpus : Nat
  revision : Nat
  domain : Nat
  selector : Nat
  active : Bool
  deriving DecidableEq, Repr

def eligible (cut : Cut) (r : Read) : Bool :=
  r.active && cut.authorizedActors.contains r.actor && r.corpus == cut.region.corpus && r.revision == cut.revision &&
    r.domain == cut.region.sharingDomain && r.selector == cut.region.selector

structure Held (V : Type) where
  region : Region
  value : V

structure Move (V : Type) where
  held : Option (Held V)
  answer : Option V
  builds : Nat

/-- A read barrier for this region. The trace cuts at changes in demand,
authority or publication that must be observed. Directory installation and
ticket retirement refine the single supplier separately. -/
def serve (eval : Region → V) (held : Option (Held V)) (key : Region) (demand : Bool) :
    Move V :=
  if demand then
    match held with
    | some h => if h.region = key then ⟨held,some h.value,0⟩
                else ⟨some ⟨key,eval key⟩,some (eval key),1⟩
    | none => ⟨some ⟨key,eval key⟩,some (eval key),1⟩
  else ⟨held,none,0⟩

def barrier (eval : Region → V) (held : Option (Held V)) (cut : Cut) (reads : List Read) :=
  serve eval held cut.region (reads.any (eligible cut))

def sound (eval : Region → V) (held : Option (Held V)) : Prop :=
  ∀ h, held = some h → h.value = eval h.region

theorem exact_at_barrier (eval : Region → V) (held : Option (Held V)) (key : Region)
    (need : Bool) (ok : sound eval held) :
    (serve eval held key need).answer = (if need then some (eval key) else none) ∧
    sound eval (serve eval held key need).held := by
  cases need with
  | false => exact ⟨rfl,ok⟩
  | true =>
    cases held with
    | none => simp [serve,sound]
    | some h =>
      by_cases eq : h.region = key
      · simpa [serve,eq] using And.intro ((ok h rfl).trans (congrArg eval eq)) ok
      · simp [serve,eq,sound]

theorem demand_iff (cut : Cut) (rs : List Read) :
    rs.any (eligible cut) = true ↔ ∃ r ∈ rs, eligible cut r = true := List.any_eq_true

def sameGrant (c : Cut) (assign : Nat → Nat) : Prop :=
  ∀ a, c.authorizedActors.contains (assign a) = c.authorizedActors.contains a

theorem reassign_readers (cut : Cut) (rs : List Read) (assign : Nat → Nat) (ok : sameGrant cut assign) :
    (rs.map (fun r => {r with actor := assign r.actor})).any (eligible cut) =
      rs.any (eligible cut) := by
  induction rs with
  | nil => rfl
  | cons r rest ih => simp only [List.map_cons,List.any_cons,ih,eligible,ok r.actor]

theorem regroup (eval : Region → V) (h : Option (Held V)) (c : Cut) (xs ys : List Read)
    (same : (∃ r ∈ xs, eligible c r = true) ↔ ∃ r ∈ ys, eligible c r = true) :
    barrier eval h c xs = barrier eval h c ys := by
  have e : xs.any (eligible c) = ys.any (eligible c) :=
    Bool.eq_iff_iff.mpr ((demand_iff c xs).trans (same.trans (demand_iff c ys).symm))
  simp [barrier,e]

inductive Event where
  | publish (cut : Cut)
  | demand (reads : List Read)
  | evict -- optional resident backing may be relinquished
structure Engine (V : Type) where
  cut : Cut
  held : Option (Held V)
  builds : Nat

def step (eval : Region → V) (s : Engine V) : Event → Engine V
  | .publish c => {s with cut := c}
  | .evict => {s with held := none}
  | .demand rs =>
    let m := barrier eval s.held s.cut rs
    {s with held := m.held, builds := s.builds + m.builds}

def reassignEvent (assign : Nat → Nat) : Event → Event
  | .demand rs => .demand (rs.map fun r => {r with actor := assign r.actor})
  | e => e

def published : Event → Option Cut
  | .publish c => some c
  | _ => none

theorem shared_trace (eval : Region → V) (s : Engine V) (events : List Event) (assign : Nat → Nat)
    (initial : sameGrant s.cut assign)
    (later : ∀ c ∈ events.filterMap published, sameGrant c assign) :
    (events.map (reassignEvent assign)).foldl (step eval) s = events.foldl (step eval) s := by
  induction events generalizing s with
  | nil => rfl
  | cons e rest ih =>
    have tailOk : ∀ c ∈ rest.filterMap published, sameGrant c assign := by
      intro c hc
      apply later
      cases e with
      | publish d => exact List.mem_cons_of_mem d hc
      | demand | evict => exact hc
    have one : step eval s (reassignEvent assign e) = step eval s e := by
      cases e with
      | publish | evict => rfl
      | demand rs => simp only [reassignEvent,step,barrier,reassign_readers s.cut rs assign initial]
    have nextOk : sameGrant (step eval s e).cut assign := by
      cases e with
      | publish c => exact later c (by simp [published])
      | demand | evict => exact initial
    simp only [List.map_cons,List.foldl_cons,one]
    exact ih _ nextOk tailOk

/-- Any number of intermediate publications leave the resident object intact
until a read or an explicit eviction. Snapshot-bound readers still observe
their barrier. -/
theorem publish_then_read (eval : Region → V) (s : Engine V) (middle : List Cut)
    (finalCut : Cut) (rs : List Read) :
    ((middle.map Event.publish) ++ [Event.publish finalCut,Event.demand rs]).foldl (step eval) s =
    step eval {s with cut := finalCut} (.demand rs) := by
  induction middle generalizing s with
  | nil => rfl
  | cons c rest ih =>
    simp only [List.map_cons,List.cons_append,List.foldl_cons]
    exact ih _

/- Small projection of parsed Org Elements. Source IDs are resolved in the
new cut. The canonical selector here is (explicit Org ID, property name).
Data outside this projection may change on each publication. -/
structure Element where
  anchor : String
  properties : List (String × List Nat)
  body : List Nat
  deriving DecidableEq, Repr

def unique : List α → Option α
  | [x] => some x
  | _ => none

def selectProperty (doc : List Element) (anchor name : String) : Option (List Nat) := do
  let node ← unique (doc.filter fun n => n.anchor == anchor)
  let prop ← unique (node.properties.filter fun p => p.1 == name)
  return prop.2

def qualify (doc : List Element) (anchor name : String) (bound : Region) :=
  (selectProperty doc anchor name).map (fun inputs => {bound with inputs := inputs})

private def region : Region := ⟨1,4,11,7,[9],[]⟩
private def node (v n : Nat) : Element := ⟨"decision",[("MODE",[v])],[n]⟩
private def propertyRegion (doc : List Element) := qualify doc "decision" "MODE" region

theorem structural_roundtrip (a b note : Nat) :
    propertyRegion [node a 0] = some {region with inputs := [a]} ∧
    propertyRegion [node b note] = some {region with inputs := [b]} ∧
    propertyRegion [node a note] = propertyRegion [node a 0] := by
  simp [propertyRegion,qualify,selectProperty,node,unique]

example : propertyRegion [node 10 0,node 10 0] = none ∧
    propertyRegion [{node 10 0 with properties := [("MODE",[10]),("MODE",[10])]}] = none := by decide

/-- One paid build is already resident at the first cut. The structural
A -> B -> A trace reissues no work at its last barrier. -/
theorem restored_region (eval : Region → V) (a b : Nat) (freshBody : Nat) :
    let assemble := fun (v note rev : Nat) => (propertyRegion [node v note]).map
      (fun k => (⟨rev,k,[1,2]⟩ : Cut))
    let read := (⟨1,1,3,4,11,true⟩ : Read)
    (do
      let first ← assemble a 0 1
      let changed ← assemble b 0 2
      let back ← assemble a freshBody 3
      let initial : Engine V := ⟨first,some ⟨first.region,eval first.region⟩,1⟩
      return ([Event.publish changed,Event.publish back,Event.demand [read]].foldl
        (step eval) initial).builds) = some 1 := by
  simp [propertyRegion,qualify,selectProperty,node,unique,region,step,barrier,eligible,serve]

/- A freely evictable, already materialized regional buffer. Before each
idle quantum the owner sees its nonnegative opportunity price. Rebuilding a
pure value on the next equal demand costs B. The quotes may vary by step. -/
structure Account where
  kept : Bool
  paid : Nat
  deriving DecidableEq, Repr

def park (build : Nat) (paid : Nat) : List Nat → Account
  | [] => ⟨true,paid⟩
  | q :: rest =>
    if paid + q < build then park build (paid+q) rest else ⟨false,paid⟩

theorem rent_spec (build paid : Nat) (qs : List Nat) (budget : paid < build) :
    let a := park build paid qs
    a.paid < build ∧
      (a.kept = true → a.paid = paid + qs.sum) ∧
      (a.kept = false → build ≤ paid + qs.sum) := by
  induction qs generalizing paid with
  | nil => simp [park,budget]
  | cons q qs ih =>
    simp only [park,List.sum_cons]
    split
    · rename_i room
      simpa [Nat.add_assoc] using ih (paid+q) room
    · simp_all; omega

def gapCost (build : Nat) (qs : List Nat) (returns : Bool) :=
  let a := park build 0 qs
  a.paid + if returns && !a.kept then build else 0

/-- OPT for a returning gap can keep throughout or evict immediately.
Every intermediate eviction pays the same refill plus nonnegative rent. -/
def evictAfter (build : Nat) (quotes : List Nat) (t : Nat) :=
  if t < quotes.length then (quotes.take t).sum + build else quotes.sum

theorem offline_exact (build : Nat) (qs : List Nat) :
    (∀ t, min build qs.sum ≤ evictAfter build qs t) ∧
    (∃ t, evictAfter build qs t = min build qs.sum) := by
  constructor
  · intro t; unfold evictAfter; split <;> omega
  · by_cases cheap : qs.sum ≤ build
    · exact ⟨qs.length, by simp [evictAfter,Nat.min_eq_right cheap]⟩
    · cases qs with
      | nil => simp at cheap
      | cons q rest => exact ⟨0,by simp [evictAfter]; simp only [List.sum_cons] at cheap; omega⟩

theorem returning_gap (build : Nat) (qs : List Nat) (positive : 0 < build) :
    gapCost build qs true ≤ 2 * min build qs.sum := by
  obtain ⟨hb,hk,hd⟩ := rent_spec build 0 qs positive
  cases h : (park build 0 qs).kept <;> simp [gapCost,h] <;> grind

theorem terminal_waste (build : Nat) (qs : List Nat) (positive : 0 < build) :
    gapCost build qs false < build := by
  simpa [gapCost] using (rent_spec build 0 qs positive).1

/-- Connect idle quotes to the actual regional admission action. One completed
buffer is initially available. No other key or physical revocation intervenes. -/
theorem priced_return (build : Nat) (qs : List Nat) (eval : Region → V) (key : Region) :
    let a := park build 0 qs
    let resident := if a.kept then some (⟨key,eval key⟩ : Held V) else none
    let m := serve eval resident key true
    m.answer = some (eval key) ∧ a.paid + m.builds * build = gapCost build qs true := by
  cases h : (park build 0 qs).kept <;> simp [h,serve,gapCost]

/-- Each interval begins with a live, freely evictable entry. Terminal
intervals can follow a fresh compulsory build. Their additive waste is
charged individually. Common compulsory work is outside this ledger. -/
structure Gap where
  build : Nat
  quotes : List Nat
  returns : Bool
  positive : 0 < build

def online (g : Gap) := gapCost g.build g.quotes g.returns
def offline (g : Gap) := if g.returns then min g.build g.quotes.sum else 0
def terminalAllowance (g : Gap) := if g.returns then 0 else g.build - 1

theorem trace_cost (gaps : List Gap) :
    (gaps.map online).sum ≤ 2 * (gaps.map offline).sum + (gaps.map terminalAllowance).sum := by
  induction gaps with
  | nil => simp
  | cons g gs ih =>
    have localBound : online g ≤ 2 * offline g + terminalAllowance g := by
      cases h : g.returns with
      | false =>
        have := terminal_waste g.build g.quotes g.positive
        simp [online,offline,terminalAllowance,h]
        omega
      | true => simpa [online,offline,terminalAllowance,h] using returning_gap g.build g.quotes g.positive
    simp only [List.map_cons,List.sum_cons]
    omega

-- An invalidation with no future use can have zero offline cost.
example : gapCost 8 [2,2,1,4] true = 13 ∧ min 8 [2,2,1,4].sum = 8 ∧
    gapCost 8 [2,2,1,4] false = 5 := by decide

end Kontinuum.OrgContextDemandBuffer
