-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import MetalReceiptCustody
import ParallelWorkStealingForkJoinRefinement

namespace Kontinuum.PoolRetirementProgress
open PoolIssuerRestart ShardTicketPublication MetalReceiptCustody
open Srfi230AtomicPairCasAndOrder (PairCell)
open GambitActorHandoff (RowOrigin)

/-- For the scope with one outstanding cold head. The parent is acquired
    before probing the queue. A retry repeats both operations. -/
def select (live : Bool) (idx : Index) (t : Ticket) (requested : Command) : Command :=
  if live then
    match query idx t with
    | some r => .terminal t (some r.original)
    | none => requested
  else requested

def ownerTurn (d : Directory) (who : Instance) (idx : Index) (t : Ticket)
    (requested : Command) : Option (Directory × Reply) := do
  let s ← read d
  let (staged,h) ← draft d (stamp d) (select (s.image.live.contains t) idx t requested)
  return perform staged (.running who) h

/-- A hot request can be the only serviced actor message. Its selected
    descriptor is the actual cold child in the engine's stamped directory. -/
theorem hot_installs_original (d : Directory) (n : Node) (idx : Index) (t : Ticket)
    (k : RowOrigin) (x : Exit) (entry : d.nodes[d.root.cdr]? = some n)
    (coherent : d.root.car = (n.parent.map (·.1+1)).getD 0)
    (pool : t.owner.pool = n.state.active.issuer.pool) (live : t ∈ n.state.image.live)
    (fresh : t ∉ n.state.done) (safe : n.state.image.safe) :
    let book := drainedIndex idx t k x
    ∃ next h, ownerTurn d n.state.active book t .issue = some (next,.installed (d.root.car+1,h)) ∧
      read next = some (settled n.state t) ∧
      (∀ p ∈ t.pages, ((settled n.state t).image.available.map Prod.fst).count p.1 = 1) ∧
      reclaim book next t = some (put book t none) := by
  have found := (independent_native_drain idx t k x).2.2
  simpa [ownerTurn,select,reconcile,PoolIssuerRestart.read,entry,live,found] using
    (recover_from_registry d n idx t k x entry coherent pool live fresh safe).2

/-- If a hot issue sampled before drain wins the one remaining bypass, its
    actual ranked issue child still contains the original lease and pages. -/
theorem old_issue_keeps_debt (s out : State) (t : Ticket) (rev : Nat)
    (safe : s.image.safe) (live : t ∈ s.image.live) (unpaid : t ∉ s.done)
    (built : change s rev .issue = some out) :
    out.active = s.active ∧ out.image.safe ∧ t ∈ out.image.live ∧ t ∉ out.done := by
  obtain ⟨image,made,rfl⟩ := Option.map_eq_some_iff.mp built
  have law := issue_refines_dispatch s.image s.active.issuer rev image safe made
  obtain ⟨newTicket,inventory,_⟩ := law.2.2.2
  exact ⟨rfl,law.1,inventory ▸ List.mem_cons_of_mem newTicket live,unpaid⟩

/-- Projection up to and including the first cold settlement. Later pool
    activity stutters in this observation. A handle denotes a sealed child
    of its immutable parent. All CAS replies come from the supplier primitive. -/
structure Race where
  root : PairCell
  refunds : Nat
  deriving DecidableEq

def base (s : Race) : Stamp := (s.root.car,s.root.cdr)

structure Attempt where
  parent : Stamp
  child : Nat
  returnsCold : Bool

def commit (s : Race) (a : Attempt) : Race :=
  if s.refunds ≠ 0 then s else
    match publish s.root a.parent a.child with
    | (root,.installed _) => ⟨root,if a.returnsCold then 1 else 0⟩
    | (_,.retry _) => s
    | (_,.denied) => s

theorem stale_child (s : Race) (a : Attempt) (stale : base s ≠ a.parent) :
    commit s a = s := by
  simp [commit,stale_returns_actual s.root a.parent a.child stale]

theorem current_child (s : Race) (a : Attempt) (openDebt : s.refunds = 0)
    (same : base s = a.parent) :
    (commit s a).root.car = s.root.car + 1 ∧ (commit s a).refunds = (if a.returnsCold then 1 else 0) := by
  have won := publish_match s.root a.child
  generalize eq : publish s.root (s.root.car,s.root.cdr) a.child = res at won
  obtain ⟨c,r⟩ := res
  obtain ⟨rev,_,rfl⟩ := won
  simpa [commit,openDebt,← same,base,eq] using (show c.car = s.root.car+1 from rev)

theorem root_never_rewinds (s : Race) (a : Attempt) : s.root.car ≤ (commit s a).root.car := by
  by_cases debt : s.refunds = 0
  · by_cases same : base s = a.parent
    · rw [(current_child s a debt same).1]; omega
    · rw [stale_child s a same]; exact Nat.le_refl _
  · simp [commit,debt]

/-- A pre-drain draft's parent was read during an actual earlier prefix.
    It cannot be transplanted to a later root, including on a CAS retry. -/
theorem previously_read_before_cut (s : Race) (xs : List Attempt) :
    s.root.car ≤ (xs.foldl commit s).root.car := by
  induction xs generalizing s with
  | nil => exact Nat.le_refl _
  | cons a more ih => exact Nat.le_trans (root_never_rewinds s a) (ih (commit s a))

inductive Candidate (cut : Nat) where
  | oldIssue (parent : Stamp) (child : Nat) (earlier : parent.1 ≤ cut)
  | sampled (parent : Stamp) (child : Nat)

def help (idx : Index) (t : Ticket) (p : Stamp) (child : Nat) : Attempt :=
  ⟨p,child,match select true idx t .issue with | .terminal .. => true | _ => false⟩

def resolve (idx : Index) (t : Ticket) {cut : Nat} : Candidate cut → Attempt
  | .oldIssue p h _ => ⟨p,h,false⟩
  | .sampled p h => help idx t p h

private theorem step_bound (idx : Index) (t : Ticket) (k : RowOrigin) (x : Exit) (cut : Nat)
    (s : Race) (c : Candidate cut) :
    let u := commit s (resolve (drainedIndex idx t k x) t c)
    u.refunds = 1 ∨ u = s ∨ (u.refunds = 0 ∧ s.root.car < u.root.car ∧ u.root.car ≤ cut+1) := by
  intro u
  let a := resolve (drainedIndex idx t k x) t c
  change (commit s a).refunds = 1 ∨ commit s a = s ∨ _
  by_cases debt : s.refunds = 0
  · by_cases same : base s = a.parent
    · have win := current_child s a debt same
      cases c with
      | oldIssue p h prior =>
        have atParent : s.root.car = p.1 := congrArg Prod.fst same
        right; right
        refine ⟨win.2,?_⟩
        change _ < (commit s a).root.car ∧ (commit s a).root.car ≤ _
        rw [win.1]; omega
      | sampled p h =>
        left
        simpa [a,resolve,help,select,(independent_native_drain idx t k x).2.2] using win.2
    · exact Or.inr (Or.inl (stale_child s a same))
  · exact Or.inr (Or.inl (by simp [commit,debt]))

def interfere (idx : Index) (t : Ticket) {cut : Nat} (s : Race) (ops : List (Candidate cut)) : Race :=
  ops.foldl (fun w c => commit w (resolve idx t c)) s

private theorem remains_booked (idx : Index) (t : Ticket) {cut : Nat} (s : Race)
    (done : s.refunds = 1) (ops : List (Candidate cut)) : interfere idx t s ops = s := by
  induction ops with
  | nil => rfl
  | cons a as ih => simpa [interfere,commit,done] using ih

private theorem run_bound (idx : Index) (t : Ticket) (k : RowOrigin) (x : Exit) (cut : Nat)
    (s : Race) (ops : List (Candidate cut)) :
    let u := interfere (drainedIndex idx t k x) t s ops
    u.refunds = 1 ∨ u = s ∨ (u.refunds = 0 ∧ s.root.car < u.root.car ∧ u.root.car ≤ cut+1) := by
  induction ops generalizing s with
  | nil => exact Or.inr (Or.inl rfl)
  | cons a ops ih =>
    let next := commit s (resolve (drainedIndex idx t k x) t a)
    change let u := interfere (drainedIndex idx t k x) t next ops
           u.refunds = 1 ∨ u = s ∨ (u.refunds = 0 ∧ s.root.car < u.root.car ∧ u.root.car ≤ cut+1)
    dsimp only
    rcases step_bound idx t k x cut s a with done | same | moved
    · rw [remains_booked _ t next done ops]; exact Or.inl done
    · change next = s at same
      rw [same]; exact ih s
    · rcases ih next with done | same | later
      · exact Or.inl done
      · rw [same]; exact Or.inr (Or.inr moved)
      · exact Or.inr (Or.inr ⟨later.1,Nat.lt_trans moved.2.1 later.2.1,later.2.2⟩)

/-- While the original is outstanding, the only possible unhelpful advance
    after the drain cut consumes that cut's own parent. -/
theorem no_second_bypass (idx : Index) (t : Ticket) (k : RowOrigin) (x : Exit)
    (s : Race) (ops : List (Candidate s.root.car)) :
    let u := interfere (drainedIndex idx t k x) t s ops
    u.root.car ≥ s.root.car + 2 → u.refunds = 1 := by
  intro u advances
  rcases run_bound idx t k x _ s ops with paid | same | moved
  · exact paid
  · change u = s at same
    rw [same] at advances
    omega
  · have bound : u.root.car ≤ s.root.car+1 := moved.2.2
    omega

/-- One completed attempt has a read, a non-consuming producer probe, then
    arbitrarily many rival CAS operations before its own strong CAS. The
    caller need not be the cold recipient. -/
def attempt (idx : Index) (t : Ticket) {cut : Nat} (s : Race) (handle : Nat)
    (rivals : List (Candidate cut)) : Race :=
  commit (interfere idx t s rivals) (help idx t (base s) handle)

private theorem serviced (idx : Index) (t : Ticket) (k : RowOrigin) (x : Exit) (cut : Nat)
    (s : Race) (valid : s.refunds = 0 ∨ s.refunds = 1) (h : Nat) (rivals : List (Candidate cut)) :
    let u := attempt (drainedIndex idx t k x) t s h rivals
    u.refunds = 1 ∨ (u.refunds = 0 ∧ s.root.car < u.root.car ∧ u.root.car ≤ cut+1) := by
  let book := drainedIndex idx t k x
  let v := interfere book t s rivals
  let a := help book t (base s) h
  change (commit v a).refunds = 1 ∨ _
  have marks : a.returnsCold = true := by simp [a,help,select,book,(independent_native_drain idx t k x).2.2]
  rcases valid with debt | paid
  · rcases run_bound idx t k x cut s rivals with done | same | growth
    · left; change v.refunds = 1 at done; simp [commit,done]
    · change v = s at same
      left; rw [same,(current_child s a debt rfl).2,marks]; rfl
    · have stale : base v ≠ a.parent := by
        intro eq
        have rev : v.root.car = s.root.car := congrArg Prod.fst eq
        exact (Nat.ne_of_gt growth.2.1) rev
      right
      change (commit v a).refunds = 0 ∧ s.root.car < (commit v a).root.car ∧ (commit v a).root.car ≤ cut+1
      rw [stale_child v a stale]
      exact growth
  · have stayed := remains_booked book t s paid rivals
    change v = s at stayed
    left; rw [stayed]; simp [commit,paid]

/-- Two nonoverlapping serviced attempts suffice even if every attempt by
    the cold actor loses. Rivals may number arbitrarily and may themselves
    be paused between a sample and the final CAS. -/
theorem two_attempts_return_once (idx : Index) (t : Ticket) (k : RowOrigin) (x : Exit)
    (start : Race) (live : start.refunds = 0) (h j : Nat)
    (first second : List (Candidate start.root.car)) :
    let book := drainedIndex idx t k x
    (attempt book t (attempt book t start h first) j second).refunds = 1 := by
  let mid := attempt (drainedIndex idx t k x) t start h first
  change (attempt (drainedIndex idx t k x) t mid j second).refunds = 1
  rcases serviced idx t k x _ start (Or.inl live) h first with paid | moved
  · change mid.refunds = 1 at paid
    change (commit (interfere _ t mid second) _).refunds = 1
    rw [remains_booked _ t mid paid second]
    simp [commit,paid]
  · have growing : start.root.car < mid.root.car := moved.2.1
    rcases serviced idx t k x _ mid (Or.inl moved.1) j second with paid | more
    · exact paid
    · obtain ⟨_,strict,bound⟩ := more
      omega

def bypassCycle (s : Race) : Race :=
  let parent := base s
  -- Starting with an empty private backlog, stage cold then hot in fresh
  -- descriptor cells. The winning hot handle is also the new high-water mark.
  let first := commit s ⟨parent,s.root.cdr+2,false⟩
  commit first ⟨parent,s.root.cdr+1,true⟩

def cycles (s : Race) : Nat → Race
  | 0 => s
  | n+1 => bypassCycle (cycles s n)

theorem starvation_for_all_cycles (s : Race) (debt : s.refunds = 0) (n : Nat) :
    let u := cycles s n
    u.refunds = 0 ∧ u.root.car = s.root.car+n := by
  induction n with
  | zero => exact ⟨debt,rfl⟩
  | succ n ih =>
    let w := cycles s n
    let a : Attempt := ⟨base w,w.root.cdr+2,false⟩
    let b : Attempt := ⟨base w,w.root.cdr+1,true⟩
    have win := current_child w a ih.1 rfl
    have stale : base (commit w a) ≠ b.parent := by
      intro eq
      have rev : (commit w a).root.car = w.root.car := congrArg Prod.fst eq
      omega
    change (commit (commit w a) b).refunds = 0 ∧ (commit (commit w a) b).root.car = _
    rw [stale_child _ _ stale]
    exact ⟨win.2,by rw [win.1,ih.2]; omega⟩

/-- The C27 enqueue can actually wake a worker. The losing schedule still
    services both the hot write and the cold CAS in every cycle. -/
theorem awake_worker_allows_starvation (sleepers : Nat) (s : Race) (debt : s.refunds = 0) :
    ∃ awake : ParallelWorkStealingForkJoin.PoolState,
      ParallelWorkStealingForkJoin.PoolInv awake ∧ awake.work > 0 ∧ awake.awake > 0 ∧
      ∀ n, (cycles s n).refunds = 0 ∧ (cycles s n).root.car = s.root.car+n := by
  let parked : ParallelWorkStealingForkJoin.PoolState := ⟨0,sleepers+1,sleepers+1,0⟩
  have valid : ParallelWorkStealingForkJoin.PoolInv parked := by
    simp [parked,ParallelWorkStealingForkJoin.PoolInv]
  have woken := ParallelWorkStealingForkJoin.push_wakes_if_sleeping parked valid (by simp [parked])
  let awake : ParallelWorkStealingForkJoin.PoolState := ⟨1,sleepers,sleepers,1⟩
  exact ⟨awake,by simpa [parked,awake] using woken,by simp [awake],by simp [awake],
    starvation_for_all_cycles s debt⟩

end Kontinuum.PoolRetirementProgress
