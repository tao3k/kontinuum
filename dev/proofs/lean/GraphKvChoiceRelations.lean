-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import GraphKvDonorChoice

namespace Kontinuum.GraphKvChoiceRelations
open GraphKvSlotEdit

/-- An exact prefix length depends on the first mismatch or on end of input.
Reading both sides through k+1 also detects an extension at the old EOF. -/
private theorem lcp_take (source target : List Nat) (n : Nat) :
    lcp source (target.take n) = min (lcp source target) n := by
  induction n generalizing source target with
  | zero => cases source <;> simp [lcp]
  | succ n ih =>
    cases source with
    | nil => simp [lcp]
    | cons x xs =>
      cases target with
      | nil => simp [lcp]
      | cons y ys =>
        by_cases h : x = y <;> simp [lcp, h, ih, Nat.succ_min_succ]

private theorem lcp_suffix (source old fresh : List Nat) (k : Nat)
    (common : k ≤ lcp source old) (kept : old.take k = fresh.take k) :
    k + lcp (source.drop k) (fresh.drop k) = lcp source fresh := by
  induction k generalizing source old fresh with
  | zero => simp
  | succ k ih =>
    cases source with
    | nil => simp [lcp] at common
    | cons s ss =>
      cases old with
      | nil => simp [lcp] at common
      | cons o os =>
        by_cases eq : s = o
        · subst o
          simp [lcp] at common
          cases fresh with
          | nil => simp at kept
          | cons f fs =>
            simp at kept
            obtain ⟨rfl, tail⟩ := kept
            simpa [lcp, Nat.succ_add] using congrArg Nat.succ (ih ss os fs common tail)
        · simp [lcp, eq] at common

inductive Refresh | carried | fromBoundary | compared deriving BEq, Repr

def renew (source old fresh : List Nat) (k : Nat) : Nat × Refresh :=
  if old.take (k+1) = fresh.take (k+1) then (k, .carried)
  else if old.take k = fresh.take k then (k + lcp (source.drop k) (fresh.drop k), .fromBoundary)
  else (lcp source fresh, .compared)

theorem renew_exact (source old fresh : List Nat) :
    (renew source old fresh (lcp source old)).1 = lcp source fresh := by
  unfold renew
  split
  next same =>
    have eq := congrArg (lcp source) same
    simp only [lcp_take] at eq
    dsimp
    omega
  next =>
    split
    next kept => exact lcp_suffix source old fresh _ (Nat.le_refl _) kept
    next => rfl

#guard renew [1,2,3] [1,2] [1,2,3] 2 == (3, .fromBoundary)
#guard renew [1,2,3] [1,2,4] [1,0,4] 2 == (1, .compared)

-- Exact identities are interned in one namespace; there is no hash-collision
-- assumption. A match names immutable token views. Custody can change separately.
structure MatchRow where
  donor : Nat
  target : Nat
  count : Nat
  deriving BEq, DecidableEq, Repr

structure Inventory where
  id : Nat
  tokens : Nat
  origin : Nat
  scope : Nat
  ownerEpoch : Nat
  backing : Nat
  generation : Nat
  extent : Nat
  readable : Bool
  deriving BEq, DecidableEq, Repr

structure Target where
  key : LiveCut      -- scope includes request/receiver incarnation and numerical/tokenizer bindings
  tokens : Nat
  length : Nat
  previous : Nat

structure Route where
  id : Nat
  backing : Nat
  generation : Nat
  count : Nat
  deriving BEq, DecidableEq, Repr

def cold : Route := ⟨0,0,0,0⟩

/-- The edge from the authoritative previous head is part of this serialized
two-edit publication contract. Transitive provenance back to the donor is
also required. A closed but unrelated event is insufficient. -/
def hasSupport (t : Target) (events : List Event) (origin : Nat) : Bool :=
  closedEvents events &&
    events.any (fun e => e.id == t.key.causalCut && e.parents.contains t.previous) &&
    supportedBy events origin events.length t.previous

def offer (t : Target) (events : List Event) (i : Inventory) (m : MatchRow) : Option Route := do
  guard (i.id != 0 && i.tokens == m.donor && m.target == t.tokens && i.scope == t.key.scope &&
    i.ownerEpoch == t.key.ownerEpoch && i.readable && hasSupport t events i.origin)
  let k := min m.count (min i.extent (t.length-1))
  guard (k > 0)
  return ⟨i.id,i.backing,i.generation,k⟩

-- Positive offers join by token view identity, independently of row order.
-- A source projection provides at most one current backing per alternative ID.
def offers (t : Target) (events : List Event) (inventory : List Inventory)
    (rows : List MatchRow) : List Route :=
  cold :: inventory.flatMap fun i => rows.filterMap (offer t events i)

namespace Ground
open Ascent.FiniteChoice

-- Single-request grounded slice. At one published frame, separate source
-- attributes name the current cut, the sealed Offer projection and the policy
-- projection. The latter two versions are exact identities of immutable sets.
-- Both closed heads constrain the same choice. The trace budgets cold explicitly.
structure Frame where
  cutId : Nat
  offerVersion : Nat
  policyVersion : Nat
  offered : List Nat
  permitted : List Nat

def eligibility (f : Frame) : Rule :=
  ⟨[(0,f.cutId),(1,f.offerVersion)], .closed 3 f.offered⟩

def policy (f : Frame) : Rule :=
  ⟨[(0,f.cutId),(2,f.policyVersion)], .closed 3 f.permitted⟩

def rules (f : Frame) := [eligibility f, policy f]

def db (f : Frame) (picked : Option Nat) : Database
  | 0 => some f.cutId
  | 1 => some f.offerVersion
  | 2 => some f.policyVersion
  | 3 => picked
  | _ => none

private theorem bodies (f : Frame) (x : Option Nat) :
    enabled (db f x) (eligibility f) ∧ enabled (db f x) (policy f) := by
  constructor <;> intro fact mem
  · simp [eligibility] at mem
    rcases mem with rfl | rfl <;> rfl
  · simp [policy] at mem
    rcases mem with rfl | rfl <;> rfl

/-- Relative to the current extensional facts, a selected database is
saturated exactly on the intersection of the two sets. -/
theorem reads_exact (f : Frame) (id : Nat) :
    saturated (rules f) (db f (some id)) ↔ id ∈ f.offered ∧ id ∈ f.permitted := by
  have he : saturatesHead (db f (some id)) (eligibility f).head ↔ id ∈ f.offered := by
    simp [eligibility, db, closed_saturated_iff]
  have hp : saturatesHead (db f (some id)) (policy f).head ↔ id ∈ f.permitted := by
    simp [policy, db, closed_saturated_iff]
  constructor
  · intro sat
    exact ⟨he.mp (sat _ (by simp [rules]) (bodies f _).1),
           hp.mp (sat _ (by simp [rules]) (bodies f _).2)⟩
  · rintro ⟨a,b⟩ r mem _
    simp [rules] at mem
    rcases mem with rfl | rfl
    · exact he.mpr a
    · exact hp.mpr b

theorem reachable_pick (f : Frame) (id : Nat) (allowed : id ∈ f.offered ∧ id ∈ f.permitted) :
    ∃ r ∈ rules f, enabled (db f none) r ∧
      db f (some id) ∈ evolve (db f none) r.head ∧ saturated (rules f) (db f (some id)) := by
  refine ⟨eligibility f, by simp [rules], (bodies f none).1, ?_, (reads_exact f id).mpr allowed⟩
  apply List.mem_flatMap.mpr
  refine ⟨id, allowed.1, ?_⟩
  have same : db f (some id) = assign (db f none) 3 id := by
    funext k
    match k with
    | 0 | 1 | 2 | 3 | _+4 => rfl
  exact List.mem_singleton.mpr same

end Ground

/-- Authoritatively published immutable projections. Versions are scoped
by the full cut. Route IDs must identify one backing and extent in a frame. -/
structure Projection (α : Type) where
  atCut : LiveCut
  version : Nat
  rows : List α

def choiceFrame (now : LiveCut) (routes : Projection Route) (budget : Projection Nat) : Option Ground.Frame :=
  let ids := routes.rows.map Route.id
  if routes.atCut == now && budget.atCut == now && ids.eraseDups.length == ids.length
  then some ⟨now.causalCut, routes.version, budget.version, ids, budget.rows⟩
  else none

structure Decision where
  atCut : LiveCut
  offerVersion : Nat
  policyVersion : Nat
  route : Route

def adopt (now : LiveCut) (routes : Projection Route) (budget : Projection Nat) (d : Decision) : Bool :=
  decide (d.atCut = now) && ((choiceFrame now routes budget).any fun f =>
    d.offerVersion == f.offerVersion && d.policyVersion == f.policyVersion &&
    (routes.rows.any fun row => decide (row = d.route)) && f.permitted.contains d.route.id)

theorem old_decision_invalid (d : Decision) (now : LiveCut) (routes : Projection Route)
    (budget : Projection Nat) (changed : d.atCut ≠ now) :
    adopt now routes budget d = false := by simp [adopt, changed]

structure ActiveChoice where
  head : LiveCut
  selected : Option Decision

-- Called only by the authoritative publication transition. Delivery of
-- derived rows and decisions cannot set the head.
def onPublication (next : LiveCut) : ActiveChoice := ⟨next, none⟩

def onReply (s : ActiveChoice) (routes : Projection Route) (budget : Projection Nat)
    (d : Decision) : ActiveChoice :=
  if adopt s.head routes budget d then { s with selected := some d } else s

theorem stale_reply_preserves_selection (s : ActiveChoice) (routes : Projection Route)
    (budget : Projection Nat) (d : Decision) (stale : d.atCut ≠ s.head) :
    onReply s routes budget d = s := by
  simp [onReply, old_decision_invalid d s.head routes budget stale]

/-- Every accepted physical route projects to a saturated choice of the
actual guarded rules. The converse also needs custody of that exact route. -/
theorem adopted_saturates (d : Decision) (now : LiveCut) (routes : Projection Route)
    (budget : Projection Nat) (f : Ground.Frame) (frame : choiceFrame now routes budget = some f)
    (accepted : adopt now routes budget d = true) :
    Ascent.FiniteChoice.saturated (Ground.rules f) (Ground.db f (some d.route.id)) := by
  simp [adopt, frame] at accepted
  obtain ⟨_, ⟨⟨_, _⟩, member⟩, permitted⟩ := accepted
  apply (Ground.reads_exact f d.route.id).mpr
  refine ⟨?_, permitted⟩
  unfold choiceFrame at frame
  dsimp only at frame
  split at frame
  · cases frame
    exact List.mem_map.mpr ⟨d.route, member, rfl⟩
  · contradiction

namespace Trace
private def head (v event : Nat) : LiveCut := ⟨1,7,v,event,4⟩
private def a : Inventory := ⟨1,100,10,1,4,21,5,72,true⟩
private def b : Inventory := ⟨2,200,10,1,4,22,6,72,true⟩
private def e1 : List Event := [⟨10,0,[]⟩, ⟨11,1,[10]⟩]
private def e2 : List Event := e1 ++ [⟨12,2,[11]⟩]

private def compareRow (i : Inventory) (source : ClassObservation) (view : Nat)
    (target : ClassObservation) : MatchRow := ⟨i.tokens,view,lcp source.tokens target.tokens⟩

private def renewRow (i : Inventory) (source old fresh : ClassObservation) (m : MatchRow)
    (view : Nat) := Id.run do
  let (k, action) := renew source.tokens old.tokens fresh.tokens m.count
  return ((⟨i.tokens,view,k⟩ : MatchRow), action)

private def checkTrace : Except LeanPoo.C4.Error Bool := do
  let asrc ← observePublication "A" []
  let b0 ← observePublication "B" []
  let b1 ← observePublication "B" [⟨2,9⟩]
  let b2 ← observePublication "B" [⟨2,9⟩,⟨3,8⟩]
  let t1 : Target := ⟨head 2 11,201,b1.tokens.length,10⟩
  let t2 : Target := ⟨head 3 12,202,b2.tokens.length,11⟩
  let a1 := compareRow a asrc t1.tokens b1
  let m1 := compareRow b b0 t1.tokens b1
  let (a2, howA) := renewRow a asrc b1 b2 a1 t2.tokens
  let (m2, howB) := renewRow b b0 b1 b2 m1 t2.tokens
  let prior := offers t1 e1 [a,b] [a1,m1]
  let current := offers t2 e2 [a,b] [a2,m2]
  let complete := offers t2 e2 [a,b] [compareRow a asrc t2.tokens b2, compareRow b b0 t2.tokens b2]
  let hot : Route := ⟨2,22,6,53⟩
  let ticket1 : Decision := ⟨t1.key,31,41,hot⟩
  let ticket2 : Decision := ⟨t2.key,32,42,hot⟩
  let onlyA := [cold, (⟨1,21,5,51⟩ : Route)]
  let recycled := { b with generation := 7 }
  let policy1 : Projection Nat := ⟨t1.key,41,[0,1,2]⟩
  let policy2 : Projection Nat := ⟨t2.key,42,[0,1,2]⟩
  let priorRows : Projection Route := ⟨t1.key,31,prior⟩
  let rows (rs : List Route) : Projection Route := ⟨t2.key,32,rs⟩
  let rejected := onReply (onPublication t2.key) priorRows policy2 ticket1
  let chosen := onReply rejected (rows current) policy2 ticket2
  let replay := onReply chosen (rows current) policy2 ticket1
  return b0.order == b1.order && b1.order == b2.order &&
    [b0.mask,b1.mask,b2.mask] == [some 9,some 10,some 9] &&
    b0.tokens != b2.tokens && [b0.tokens.length,b1.tokens.length,b2.tokens.length] == [72,72,73] &&
    (howA,howB) == (.carried,.fromBoundary) && a2.count == 51 && m2.count == 53 &&
    prior == onlyA ++ [hot] && current == prior && current == complete &&
    adopt t1.key priorRows policy1 ticket1 && !adopt t2.key (rows current) policy2 ticket1 &&
    adopt t2.key (rows current) policy2 ticket2 && rejected.selected.isNone &&
    (replay.selected.any fun d => d.atCut == t2.key && d.route == hot) &&
    (choiceFrame t2.key priorRows policy2).isNone && (choiceFrame t2.key (rows current) policy1).isNone &&
    (choiceFrame t2.key (rows (hot :: current)) policy2).isNone &&
    offers t2 e2 [a,b] [a1,m1] == [cold] &&
    offers t2 e1 [a,b] [a2,m2] == [cold] &&
    offers t2 (e1 ++ [⟨12,2,[10]⟩]) [a,b] [a2,m2] == [cold] &&
    offers t2 e2 [a,{ b with readable := false }] [a2,m2] == onlyA &&
    !adopt t2.key (rows (offers t2 e2 [a,recycled] [a2,m2])) policy2 ticket2 &&
    !adopt t2.key (rows (offers t2 e2 [a,{ b with extent := 49 }] [a2,m2])) policy2 ticket2 &&
    !adopt t2.key (rows current) { policy2 with version := 43 } ticket2 &&
    !adopt t2.key (rows current) { policy2 with version := 43, rows := [0,1] }
      { ticket2 with policyVersion := 43 }

#guard checkTrace.toOption == some true
end Trace
end Kontinuum.GraphKvChoiceRelations
