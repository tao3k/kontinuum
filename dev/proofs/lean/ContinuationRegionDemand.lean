-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import GambitActorHandoff
import ParallelWorkStealingForkJoinRefinement
import VMResizeTransaction
import Std.Data.HashSet.Lemmas

namespace Kontinuum.ContinuationRegionDemand

-- Return the keys for which an owner must start work. A retained entry spans
-- pending, running and ready until its residency epoch ends. Hash equality
-- is implemented by an exact key comparison, not a digest comparison.
def firstVisits [BEq K] [Hashable K] (seen : Std.HashSet K) : List K → List K
  | [] => []
  | x :: rest => if seen.contains x then firstVisits seen rest
      else x :: firstVisits (seen.insert x) rest

theorem firstVisits_mem [BEq K] [Hashable K] [LawfulBEq K]
    (seen : Std.HashSet K) (xs : List K) (k : K) :
    k ∈ firstVisits seen xs ↔ k ∈ xs ∧ k ∉ seen := by
  induction xs generalizing seen with
  | nil => simp [firstVisits]
  | cons x xs ih =>
    by_cases present : x ∈ seen
    · simp [firstVisits,present,ih]; grind
    · simp [firstVisits,present,ih]; grind

theorem firstVisits_nodup [BEq K] [Hashable K] [LawfulBEq K]
    (seen : Std.HashSet K) (xs : List K) : (firstVisits seen xs).Nodup := by
  induction xs generalizing seen with
  | nil => simp [firstVisits]
  | cons x xs ih =>
    by_cases present : x ∈ seen <;> simp [firstVisits,present,ih,firstVisits_mem]

def distinct [BEq K] [Hashable K] (xs : List K) := firstVisits ∅ xs

-- Interning is scoped to a producer that can legally serve all consumers.
-- Changed dependency projection, residency generation, placement or access
-- domain gives a different key. Branch-specific sampling/SSE stays local.
structure Producer where
  domain : Nat
  replica : Nat
  region : Nat
  inputView : Nat
  generation : Nat
  deriving DecidableEq, Hashable, Repr

abbrev Route := Nat × Producer  -- logical home identifier, qualified regional producer
def routes (admitted : List Route) := distinct admitted
def launches (admitted : List Route) := distinct ((routes admitted).map Prod.snd)

theorem launch_once (admitted : List Route) (key : Producer) :
    (launches admitted).count key = if admitted.any (fun r => r.2 == key) then 1 else 0 := by
  have nd : (launches admitted).Nodup := firstVisits_nodup _ _
  have present : key ∈ launches admitted ↔ admitted.any (fun r => r.2 == key) = true := by
    simp [launches,routes,distinct,firstVisits_mem,List.mem_map,List.any_eq_true]
  simp only [nd.count,present]

theorem sparse_bounds (admitted : List Route) :
    (launches admitted).length ≤ (routes admitted).length ∧
    (routes admitted).length ≤ admitted.length := by
  have small {K : Type} [BEq K] [Hashable K] [LawfulBEq K] (xs : List K) :
      (distinct xs).length ≤ xs.length := by
    apply (firstVisits_nodup _ _).length_le_of_subset
    intro x hx
    exact ((firstVisits_mem _ _ _).mp hx).1
  exact ⟨by simpa [launches] using small ((routes admitted).map Prod.snd), small admitted⟩

-- Sparse routing to homes, independently of the number of actors registered
-- at each home. This is the projection for a single hot producer.
def subscribers (key : Producer) (admitted : List Route) :=
  distinct ((admitted.filter (fun r => r.2 == key)).map Prod.fst)

theorem home_fanout_bound (homes : List Nat) (admitted : List Route) (key : Producer)
    (placed : ∀ r ∈ admitted, r.1 ∈ homes) :
    (subscribers key admitted).length ≤ homes.length := by
  apply (firstVisits_nodup _ _).length_le_of_subset
  intro h mem
  obtain ⟨r,hr,rfl⟩ := List.mem_map.mp ((firstVisits_mem _ _ _).mp mem).1
  exact placed r (List.mem_filter.mp hr).1

theorem hot_burst (home : Nat) (key : Producer) (additional : Nat) :
    (launches (List.replicate (additional+1) (home,key))).count key = 1 := by
  rw [launch_once]
  simp [List.replicate_succ]

example (home : Nat) (key : Producer) :
    (launches (List.replicate 1000000 (home,key))).count key = 1 :=
  hot_burst home key 999999

-- Reuse the fan-out future CAS on one canonical entry. Racing demand or a reused
-- notification has no path back to pending. A failed submit/retry invalidates
-- the attempt, and a new generation is accounted for separately.
open ParallelWorkStealingForkJoin
def race : Nat → FutureState → FutureState
  | 0, f => f
  | n+1, f => race n (tryClaimFuture f).1

theorem all_racers_bounded (n : Nat) (f : FutureState) (valid : FutureInv f) :
    FutureInv (race n f) ∧ (race n f).runs ≤ 1 := by
  induction n generalizing f with
  | zero =>
    refine ⟨valid,?_⟩
    by_cases h : f.status = .pending
    · simp [race,valid.1 h]
    · simp [race,valid.2 h]
  | succ n ih => exact ih _ (future_claim_at_most_once f valid).1

private theorem already_running (n : Nat) (runs : Nat) :
    race n ⟨.running,runs⟩ = ⟨.running,runs⟩ := by
  induction n with
  | zero => rfl
  | succ n ih => exact ih

/-- The abstract directory launch count equals runs of Gambit's actual
single-run future model under one force attempt per registered home. -/
theorem cas_refines_directory (admitted : List Route) (key : Producer) :
    (race (((routes admitted).map Prod.snd).count key) ⟨.pending,0⟩).runs =
      (launches admitted).count key := by
  let contenders := (routes admitted).map Prod.snd
  have exactMem : key ∈ contenders ↔ admitted.any (fun r => r.2 == key) = true := by
    simp [contenders,routes,distinct,firstVisits_mem,List.mem_map,List.any_eq_true]
  rw [launch_once]
  change (race (contenders.count key) _).runs = _
  cases eqCount : contenders.count key with
  | zero =>
    have absent : key ∉ contenders := List.count_eq_zero.mp eqCount
    rw [ite_eq_right (fun present => absent (exactMem.mpr present))]
    rfl
  | succ n =>
    have present : key ∈ contenders := List.count_pos_iff.mp (by omega)
    simp [race,tryClaimFuture,already_running,exactMem.mp present]

-- Sizing a run is an operational decision made from the current calendar.
-- cpuTicks is residual service allocated to THIS home and phase, after
-- carrier fairness/reservations; credits are already backed writable cells.
structure Window where
  target : Nat
  cpuTicks : Nat
  ticksPerVisit : Nat
  positiveCost : 0 < ticksPerVisit
  credits : Nat

def quota (w : Window) := min w.target (min (w.cpuTicks / w.ticksPerVisit) w.credits)

theorem quota_exact (w : Window) (n : Nat) : n ≤ quota w ↔
    n ≤ w.target ∧ n * w.ticksPerVisit ≤ w.cpuTicks ∧ n ≤ w.credits := by
  simp [quota,Nat.le_min,Nat.le_div_iff_mul_le w.positiveCost]

-- FIFO cohort with available results. Count visits, including the cheap
-- rejection of retired waits. Later arrivals join behind the cohort.
def outstanding (pending : Nat) : List Window → Nat
  | [] => pending
  | w :: ws => outstanding (pending - quota w) ws

theorem variable_service (pending : Nat) (windows : List Window) :
    outstanding pending windows = pending - (windows.map quota).sum := by
  induction windows generalizing pending with
  | nil => simp [outstanding]
  | cons w ws ih => simp [outstanding,ih,Nat.sub_sub]

theorem cohort_drained (pending : Nat) (windows : List Window) :
    outstanding pending windows = 0 ↔ pending ≤ (windows.map quota).sum := by
  rw [variable_service,Nat.sub_eq_zero_iff_le]

theorem all_homes_drained (pending : H → Nat) (calendar : H → List Window) :
    (∀ h, outstanding (pending h) (calendar h) = 0) ↔
    ∀ h, pending h ≤ ((calendar h).map quota).sum :=
  forall_congr' (fun _ => cohort_drained ..)

-- Open serving stream. An arrival here is a newly ready owner visit; parked
-- actors awaiting tools create no visit. Service unused in one window expires.
structure Interval where
  arrivals : Nat
  service : Window

def flow (backlog : Nat) : List Interval → Nat × Nat
  | [] => (backlog,0)
  | i :: rest =>
    let ready := backlog+i.arrivals
    let used := min ready (quota i.service)
    let (left,served) := flow (ready-used) rest
    (left,used+served)

theorem flow_conserves (backlog : Nat) (log : List Interval) :
    (flow backlog log).1 + (flow backlog log).2 = backlog + (log.map Interval.arrivals).sum := by
  induction log generalizing backlog with
  | nil => simp [flow]
  | cons i rest ih =>
    have tail := ih (backlog+i.arrivals - min (backlog+i.arrivals) (quota i.service))
    simp only [flow,List.map_cons,List.sum_cons]
    omega

-- Joining a new worker to a machine's service calendar is conditional on
-- the actual upstream create/initialization/roots evidence. Rooting alone
-- does not prove that the worker supplies a CPU time interval.
open Gambit.VMResizeTransaction
theorem qualified_members (required initialized created rooted : Nat → Prop)
    (ini : Complete required initialized) (cre : Complete required created)
    (roots : Complete initialized rooted) (i : Nat) (req : required i) :
    initialized i ∧ created i ∧ rooted i :=
  ⟨publishRequiresEveryInitialization _ _ _ ini cre i req,
   publishRequiresEveryCreate _ _ _ ini cre i req, parkedRootsCoverEntry _ _ _ roots ini i req⟩

-- Old and new roster advertisements may overlap during resize. Credit one
-- reserved slice per distinct confirmed carrier. ticks is the residual slice
-- of this window, measured in the same units as the phase's cost ceiling.
def committedRoster (advertised : List Nat) (initialized created rooted : Nat → Bool) :=
  (distinct advertised).filter (fun i => initialized i && created i && rooted i)

theorem roster_exact (ads : List Nat) (ini cre roots : Nat → Bool) (i : Nat) :
    i ∈ committedRoster ads ini cre roots ↔
    i ∈ ads ∧ ini i = true ∧ cre i = true ∧ roots i = true := by
  simp [committedRoster,distinct,firstVisits_mem,and_assoc]

theorem roster_unique (ads : List Nat) (ini cre roots : Nat → Bool) :
    (committedRoster ads ini cre roots).Nodup := List.Nodup.sublist List.filter_sublist (firstVisits_nodup _ _)

def fromCalendar (ads : List Nat) (ini cre roots : Nat → Bool) (reservedTicks : Nat → Nat)
    (target cost credits : Nat) (positive : 0 < cost) : Window :=
  ⟨target, ((committedRoster ads ini cre roots).map reservedTicks).sum, cost, positive, credits⟩

-- One carrier supplies one residual budget across ALL home/phase reservations
-- in a window. Ordering is an input policy. It can favor a deadline or starve
-- a home, so progress is stated against the service that home actually gets.
abbrev Reservation := Nat × Nat  -- home/phase ID, requested or granted ticks
def allocate (remaining : Nat) : List Reservation → List Reservation
  | [] => []
  | (owner,wanted) :: rest =>
    let used := min remaining wanted
    (owner,used) :: allocate (remaining-used) rest

theorem allocated_exact (ticks : Nat) (wants : List Reservation) :
    ((allocate ticks wants).map Prod.snd).sum = min ticks (wants.map Prod.snd).sum := by
  induction wants generalizing ticks with
  | nil => simp [allocate]
  | cons entry rest ih =>
    obtain ⟨h,n⟩ := entry
    simp only [allocate,List.map_cons,List.sum_cons,ih]
    omega

def reservedFor (owner : Nat) (ticks : Nat) (wants : List Reservation) :=
  (((allocate ticks wants).filter (fun x => x.1 == owner)).map Prod.snd).sum

def homeWindow (ads : List Nat) (ini cre roots : Nat → Bool) (ticks : Nat → Nat)
    (wants : Nat → List Reservation) (owner target cost credits : Nat) (positive : 0 < cost) :=
  fromCalendar ads ini cre roots (fun i => reservedFor owner (ticks i) (wants i))
    target cost credits positive

-- A submitted producer reserves its completion route and physical resources.
-- A ready wait has different requirements, and can drain during a GPU stall.
def newIssues (host : Window) (coldReady freeSlots kvGrants : Nat) :=
  min (quota host) (min coldReady (min freeSlots kvGrants))

theorem issue_exact (w : Window) (d slots kv n : Nat) :
    n ≤ newIssues w d slots kv ↔ n ≤ quota w ∧ n ≤ d ∧ n ≤ slots ∧ n ≤ kv := by
  simp [newIssues,Nat.le_min]

-- Cancellation addresses the immutable issued wait; neither a duplicate
-- cancel nor another incarnation can remove a sibling from local demand.
def detach (live : GambitActorHandoff.WaitKey → Prop) (issued k : GambitActorHandoff.WaitKey) :=
  live k ∧ k ≠ issued
theorem other_wait_survives (live : GambitActorHandoff.WaitKey → Prop) (issued k)
    (other : k ≠ issued) : detach live issued k ↔ live k := by simp [detach,other]
theorem repeat_detach (live : GambitActorHandoff.WaitKey → Prop) (issued) :
    detach (detach live issued) issued = detach live issued := by
  funext k; apply propext; simp [detach]

open GambitActorHandoff
-- Immutable per-wait subscription recorded before parking. 'actual' is
-- supplied by original ticket retirement. Every stage-specific owner offer
-- is requalified at landing; a cancel/rebind there suppresses adoption.
inductive ReplyPath
  | direct (cellGeneration protocol sequence : Nat)
  | mailbox (protocol sequence : Nat)
  | fiber
  deriving DecidableEq

structure Subscription where
  key : Producer
  reply : Binding
  path : ReplyPath

structure Returned where
  key : Producer
  original : RowOrigin
  value : Nat

-- Direct replies and selected messages run on a subsequent owner turn.
-- Only the explicit fiber-backed wait asks Gambit's SC park/wake model
-- for a home-scheduler notice. The receipt path is independently observed.
def notified (expected observed : ReplyPath) (p : Parked)
    (order : FiberChannelDekkerCrossSchedNursery.ScOrder) (carrier : Option Nat) : Bool :=
  decide (expected = observed) && match expected with
    | .fiber => decide ((notice order carrier p).map noticeTarget = some p.home)
    | _ => true

def consume (s : Subscription) (r : Returned) (nowKey : Producer) (p landing : Parked)
    (self : Nat) (observed : ReplyPath) (order : FiberChannelDekkerCrossSchedNursery.ScOrder)
    (carrier : Option Nat) (ctx : ComposableAndEffectResumeDynwindBarrier.CtrlState)
    (d : ComposableAndEffectResumeDynwindBarrier.ComposedDelta) (wind ex : Bool) :=
  if s.key = r.key ∧ nowKey = r.key ∧ s.reply.row = r.original ∧
      notified s.path observed p order carrier then
    let turn := actorTurn p self s.reply ctx d wind ex
    (turn.1, if landing.current = p.current ∧ landing.revoked = false then
      turn.2.map (fun _ => r.value) else none)
  else (p.cell, none)

theorem fiber_route_refines (s : Subscription) (r : Returned) (p landing : Parked)
    (self order carrier ctx d wind ex) (issued : s.path = .fiber) (key : s.key = r.key)
    (origin : s.reply.row = r.original) :
    (consume s r r.key p landing self .fiber order carrier ctx d wind ex).2 =
      (deliverFiberRow order carrier p landing self s.reply ctx d wind ex).2.map (fun _ => r.value) := by
  simp [consume,notified,issued,key,origin,deliverFiberRow,notice_reaches_home]
  split <;> rfl

theorem live_owner_can_adopt (s : Subscription) (r : Returned) (p : Parked)
    (order carrier ctx d wind) (live : p.cell.st = .live) (active : p.revoked = false)
    (key : s.key = r.key) (binding : s.reply = p.current) (origin : s.reply.row = r.original) :
    (consume s r r.key p p p.current.key.actor s.path order carrier ctx d wind false).2 =
      some r.value := by
  have seen : notified s.path s.path p order carrier = true := by
    cases s.path <;> simp [notified,notice_reaches_home]
  have entered := (successful_wake_and_replay order carrier p ctx d wind live active).2.1
  rw [binding] at origin
  simp [consume,key,origin,seen,active,binding,entered]

theorem old_or_cancelled (s : Subscription) (r : Returned) (nowKey : Producer)
    (p landing : Parked) (self observed order carrier ctx d wind ex)
    (lost : nowKey ≠ r.key ∨ s.reply.row ≠ r.original ∨ s.path ≠ observed ∨
      landing.current ≠ p.current ∨ landing.revoked = true) :
    (consume s r nowKey p landing self observed order carrier ctx d wind ex).2 = none := by
  unfold consume
  split
  · rename_i checks
    rcases lost with h | h | h | h | h
    · exact (h checks.2.1).elim
    · exact (h checks.2.2.1).elim
    · have bad : notified s.path observed p order carrier = false := by simp [notified,h]
      simp [bad] at checks
    · simp [h]
    · simp [h]
  · rfl

theorem accepted_equals_private (eval : Producer → Nat) (s : Subscription) (r : Returned)
    (nowKey : Producer) (p landing : Parked) (self observed order carrier ctx d wind ex value)
    (correct : r.value = eval r.key)
    (ok : (consume s r nowKey p landing self observed order carrier ctx d wind ex).2 = some value) :
    value = eval nowKey := by
  unfold consume at ok
  split at ok
  · rename_i checks
    by_cases current : landing.current = p.current ∧ landing.revoked = false
    · cases entered : (actorTurn p self s.reply ctx d wind ex).2 <;>
        simp [current,entered] at ok
      rw [← ok,checks.2.1,correct]
    · simp [current] at ok
  · simp at ok

namespace Controls
private def key : Producer := ⟨7,3,29,10,2⟩
private def wave : List Route := [(4,key),(9,key),(4,key)]
#guard (routes wave).length == 2 && (launches wave).length == 1
#guard (launches ((4,{key with inputView := 11}) :: wave)).length == 2
#guard (launches ((4,{key with replica := 5}) :: wave)).length == 2
#guard (launches ((4,{key with domain := 9}) :: wave)).length == 2
-- A larger target, duplicate carrier announcement and uncreated worker
-- cannot create service. A later window can admit and use the new worker.
private def budget (ads : List Nat) (cre : Nat → Bool) (cost target credits : Nat)
    (positive : 0 < cost) := fromCalendar ads (fun _ => true) cre (fun _ => true)
      (fun _ => 12) target cost credits positive
private def partialRoster := budget [5,5,9] (· == 5) 3 200 40 (by decide)
private def grown := budget [5,9] (fun _ => true) 3 200 40 (by decide)
private def blocked := {grown with credits := 0}
private def shrunk := budget [5] (fun _ => true) 6 200 40 (by decide)
#guard [partialRoster,grown,blocked,shrunk].map quota == [4,8,0,2]
#guard outstanding 14 [partialRoster,grown,blocked,shrunk] == 0
#guard outstanding 15 [partialRoster,grown,blocked,shrunk] == 1
#guard newIssues grown 30 0 20 == 0 && outstanding 8 [grown] == 0
-- Idle service on other homes cannot drain this home's cohort.
#guard outstanding 1 [blocked,blocked] == 1
#guard flow 0 [⟨0,grown⟩,⟨8,blocked⟩] == (8,0)
#guard flow 0 [⟨8,blocked⟩,⟨0,grown⟩] == (0,8)
private def contention (owner : Nat) := homeWindow [5,5] (fun _ => true) (fun _ => true)
  (fun _ => true) (fun _ => 12) (fun _ => [(7,8),(9,8)]) owner 200 1 20 (by decide)
#guard (quota (contention 7),quota (contention 9)) == (8,4)
end Controls

end Kontinuum.ContinuationRegionDemand
