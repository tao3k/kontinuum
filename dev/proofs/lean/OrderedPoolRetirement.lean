-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import PoolRetirementProgress

namespace Kontinuum.OrderedPoolRetirement
open ShardTicketPublication PoolIssuerRestart MetalReceiptCustody PoolRetirementProgress
open GambitActorHandoff (RowOrigin)
open Srfi230AtomicPairCasAndOrder (PairCell)

/-- One pool receipt owner serializes first native drains. Entries denote the
    live, unsettled projection of its order on the pinned pool root. -/
def enroll (order : List Ticket) (idx : Index) (root : State) (t : Ticket) : List Ticket :=
  if t ∈ root.image.live ∧ t ∉ root.done ∧ (query idx t).isSome ∧
      originalKey t ∉ order.map originalKey then order ++ [t] else order

theorem first_drain_and_replay (order : List Ticket) (idx : Index) (s : State) (t : Ticket)
    (k : RowOrigin) (x : Exit) (live : t ∈ s.image.live) (unpaid : t ∉ s.done)
    (newKey : originalKey t ∉ order.map originalKey) :
    let book := drainedIndex idx t k x
    enroll order book s t = order ++ [t] ∧
      enroll (enroll order book s t) book s t = order ++ [t] := by
  simp [enroll,live,unpaid,newKey,(independent_native_drain idx t k x).2.2]

/-- Count actual occupied original-key cells after enrolling the target.
    Their physical order can differ arbitrarily from retirement order. -/
theorem maximum_ahead (earlier : List Ticket) (t : Ticket)
    (cells : List TicketIdentityAlgebra.Key) (capacity : Nat)
    (distinct : (earlier.map originalKey).Nodup) (fresh : originalKey t ∉ earlier.map originalKey)
    (backed : (originalKey t :: earlier.map originalKey) ⊆ cells) (credits : cells.length ≤ capacity) :
    earlier.length < capacity := by
  have h := (List.nodup_cons.mpr ⟨fresh,distinct⟩).length_le_of_subset backed
  simp only [List.length_cons,List.length_map] at h
  omega

structure Queue where
  due : List Ticket
  paid : List Ticket

/-- All first drains since acquisition of this root, including drains after
    a helper's probe. The linearizable probe saw a prefix of this list. -/
structure Window where
  arrivals : List Ticket
  visible : Nat

def pick (s : Queue) (w : Window) := (s.due ++ w.arrivals.take w.visible).head?

def publishHead (s : Queue) (w : Window) : Queue :=
  let allDue := s.due ++ w.arrivals
  match pick s w with
  | none => ⟨allDue,s.paid⟩
  | some t => ⟨allDue.tail,t :: s.paid⟩

/-- On an unchanged stamped parent, readiness can only append. This makes a
    nonempty sampled head safe across any number of later native drains. -/
theorem sampled_head_is_first (s : Queue) (w : Window) (t : Ticket) (found : pick s w = some t) :
    (s.due ++ w.arrivals).head? = some t := by
  have parts := List.take_append_drop w.visible w.arrivals
  calc
    _ = ((s.due ++ w.arrivals.take w.visible) ++ w.arrivals.drop w.visible).head? := by
      rw [List.append_assoc,parts]
    _ = some t := by
      cases eq : s.due ++ w.arrivals.take w.visible with
      | nil => simp [pick,eq] at found
      | cons a rest => simpa [pick,eq] using found

/-- Only true root publications consume a window. Descriptor identity and
    revision both come from the supplier SRFI-230 compare-and-swap. -/
def tryPublish (cell : PairCell) (expected : Stamp) (child : Nat) (s : Queue) (w : Window) :=
  let (after,reply) := publish cell expected child
  (after,match reply with | .installed _ => publishHead s w | _ => s)

theorem cas_projection (cell : PairCell) (child : Nat) (expected : Stamp) (s : Queue) (w : Window) :
    (tryPublish cell (cell.car,cell.cdr) child s w).2 = publishHead s w ∧
    (expected ≠ (cell.car,cell.cdr) → tryPublish cell expected child s w = (cell,s)) := by
  constructor
  · have win := (publish_match cell child).2.2
    generalize eq : publish cell (cell.car,cell.cdr) child = res at win
    obtain ⟨c,r⟩ := res
    cases win
    simp [tryPublish,eq]
  · intro stale
    simp [tryPublish,stale_returns_actual _ _ _ (Ne.symm stale)]

def run (s : Queue) (windows : List Window) := windows.foldl publishHead s

/-- Split one authorized actor turn at its real CAS. Every intervening root
    write uses the same SRFI-230 cell. An attempt can lose and still advance
    the publication count used in the bound. -/
private def rival (c : PairCell) (offer : Stamp × Nat) := (publish c offer.1 offer.2).1

private theorem rival_outcome (c : PairCell) (offers : List (Stamp × Nat)) :
    offers.foldl rival c = c ∨ c.car < (offers.foldl rival c).car := by
  induction offers generalizing c with
  | nil => exact Or.inl rfl
  | cons a rest ih =>
    simp only [List.foldl_cons]
    by_cases same : (c.car,c.cdr) = a.1
    · have up : (rival c a).car = c.car+1 := by
        simpa [rival,← same] using (publish_match c a.2).1
      rcases ih (rival c a) with noChange | further
      · rw [noChange]; exact Or.inr (by omega)
      · exact Or.inr (by omega)
    · have noChange : rival c a = c := by simp [rival,stale_returns_actual _ _ _ same]
      rw [noChange]; exact ih c

theorem serviced_attempt_advances (c : PairCell) (rivals : List (Stamp × Nat)) (child : Nat) :
    let current := rivals.foldl rival c
    c.car < (publish current (c.car,c.cdr) child).1.car := by
  intro current
  rcases rival_outcome c rivals with same | moved
  · change current = c at same
    rw [same,(publish_match c child).1]; omega
  · have stale : (current.car,current.cdr) ≠ (c.car,c.cdr) :=
      fun eq => (Nat.ne_of_gt moved) (congrArg Prod.fst eq)
    rw [stale_returns_actual _ _ _ stale]; exact moved

private theorem paid_survives (s : Queue) (t : Ticket) (paid : t ∈ s.paid) (ws : List Window) :
    t ∈ (run s ws).paid := by
  induction ws generalizing s with
  | nil => exact paid
  | cons w ws ih =>
    apply ih
    simp only [publishHead]
    split <;> simp_all

private theorem pop_known (a : Ticket) (rest paid : List Ticket) (w : Window) :
    publishHead ⟨a :: rest,paid⟩ w = ⟨rest ++ w.arrivals,a :: paid⟩ := by
  simp [publishHead,pick]

/-- At a published root already containing the target, each successive
    installed child consumes one member of its finite prefix. -/
theorem published_prefix_bound (ahead : List Ticket) (t : Ticket) (tail paid : List Ticket)
    (ws : List Window) (enough : ahead.length+1 ≤ ws.length) :
    t ∈ (run ⟨ahead ++ t :: tail,paid⟩ ws).paid := by
  induction ahead generalizing ws tail paid with
  | nil =>
    cases ws with
    | nil => simp at enough
    | cons w ws =>
      simp only [List.nil_append,run,List.foldl_cons,pop_known]
      exact paid_survives _ t (List.mem_cons_self ..) ws
  | cons a ahead ih =>
    cases ws with
    | nil => simp at enough
    | cons w ws =>
      simp only [List.length_cons] at enough
      simp only [List.cons_append,run,List.foldl_cons,pop_known,List.append_assoc]
      exact ih _ _ ws (by omega)

/-- Cut at first visibility of #2, possibly between an older helper's probe
    and its CAS. Count from the very next successful publication. -/
theorem drain_to_publication_bound (s : Queue) (first : Window) (later : List Window)
    (ahead tail : List Ticket) (t : Ticket)
    (atCut : s.due ++ first.arrivals = ahead ++ t :: tail)
    (enough : ahead.length + (if (pick s first).isNone then 1 else 0) ≤ later.length) :
    t ∈ (run s (first :: later)).paid := by
  change t ∈ (run (publishHead s first) later).paid
  cases seen : pick s first with
  | none =>
    simp [seen] at enough
    simpa [publishHead,seen,atCut] using published_prefix_bound ahead t tail s.paid later enough
  | some a =>
    have head := sampled_head_is_first s first a seen
    rw [atCut] at head
    simp [seen] at enough
    cases ahead with
    | nil =>
      simp only [List.nil_append,List.head?_cons,Option.some.injEq] at head
      apply paid_survives
      simp [publishHead,seen,head]
    | cons b rest =>
      simp only [List.length_cons] at enough
      simpa [publishHead,seen,atCut] using published_prefix_bound rest t tail (a :: s.paid) later enough

/-- The count starts at the producer's first drain. Older cells may already
    have been settled and filtered from the pinned live inventory. New drains
    between the cut and the winning CAS are all in laterArrivals. -/
theorem from_enrolled_cut (baseDue older laterArrivals paid : List Ticket) (t : Ticket)
    (visible : Nat) (rest : List Window) (capacity : Nat) (cells : List TicketIdentityAlgebra.Key)
    (unique : ((baseDue ++ older).map originalKey).Nodup)
    (firstDrain : originalKey t ∉ (baseDue ++ older).map originalKey)
    (occupied : (originalKey t :: (baseDue ++ older).map originalKey) ⊆ cells)
    (credits : cells.length ≤ capacity) :
    let first : Window := ⟨older ++ t :: laterArrivals,visible⟩
    let w : Queue := ⟨baseDue,paid⟩
    let ahead := (baseDue ++ older).length
    ahead < capacity ∧
      (ahead + (if (pick w first).isNone then 1 else 0) ≤ rest.length →
        t ∈ (run w (first :: rest)).paid) ∧
      (capacity ≤ rest.length → t ∈ (run w (first :: rest)).paid) := by
  intro first w ahead
  have finite : ahead < capacity := maximum_ahead _ t cells capacity unique firstDrain occupied credits
  have cut : w.due ++ first.arrivals = (baseDue ++ older) ++ t :: laterArrivals := by
    simp [w,first,List.append_assoc]
  have bound := drain_to_publication_bound w first rest (baseDue ++ older) laterArrivals t cut
  refine ⟨finite,bound,fun serviced => bound ?_⟩
  change ahead + (if (pick w first).isNone then 1 else 0) ≤ rest.length
  split <;> omega

/-- With admissions frozen, every rival settled before the target consumes
    a different member of the finite issued inventory at the cut. -/
theorem closed_stock_cannot_supply_forever (cold : Ticket) (served issued : List TicketIdentityAlgebra.Key)
    (distinct : served.Nodup) (waiting : originalKey cold ∉ served)
    (fromStock : (originalKey cold :: served) ⊆ issued) : served.length < issued.length := by
  have h := (List.nodup_cons.mpr ⟨waiting,distinct⟩).length_le_of_subset fromStock
  simp only [List.length_cons] at h
  omega

/-- The publication that selects the watched head constructs the actual
    directory child, credits each original physical page once and leaves
    the duplicate terminal command disabled, independently of other rows. -/
theorem settle_selected_head (d : Directory) (n : Node) (q : Queue) (w : Window)
    (idx : Index) (t : Ticket) (k : RowOrigin) (x : Exit) (chosen : pick q w = some t)
    (entry : d.nodes[d.root.cdr]? = some n) (coherent : d.root.car = (n.parent.map (·.1+1)).getD 0)
    (pool : t.owner.pool = n.state.active.issuer.pool) (live : t ∈ n.state.image.live)
    (unpaid : t ∉ n.state.done) (safe : n.state.image.safe) :
    (publishHead q w).paid = t :: q.paid ∧
    ∃ next h, ownerTurn d n.state.active (drainedIndex idx t k x) t .issue =
      some (next,.installed (d.root.car+1,h)) ∧
      read next = some (settled n.state t) ∧
      (∀ p ∈ t.pages, ((settled n.state t).image.available.map Prod.fst).count p.1 = 1) ∧
      change (settled n.state t) (d.root.car+2) (.terminal t (some t)) = none := by
  obtain ⟨next,h,installed,booked,once,_⟩ := hot_installs_original d n idx t k x entry coherent pool live unpaid safe
  exact ⟨by simp [publishHead,chosen],next,h,installed,booked,once,
    (historical_return_once n.state t (d.root.car+1) pool live unpaid).2.1⟩

/-- Replaying any prefix of genuine other-ticket settlements preserves all
    cold ledger premises used by the final selected-head proof. -/
inductive EarlierReturns (cold : Ticket) : State → State → Prop where
  | start (s : State) : EarlierReturns cold s s
  | append {s u : State} (prior : EarlierReturns cold s u) (t : Ticket) (revision : Nat)
      (distinct : originalKey cold ≠ originalKey t) (live : t ∈ u.image.live)
      (won : change u revision (.terminal t (some t)) = some (settled u t)) :
      EarlierReturns cold s (settled u t)

theorem predecessors_preserve_lease {cold : Ticket} {s u : State} (path : EarlierReturns cold s u)
    (safe : s.image.safe) (live : cold ∈ s.image.live) (unpaid : cold ∉ s.done) :
    u.image.safe ∧ cold ∈ u.image.live ∧ cold ∉ u.done ∧ u.active = s.active := by
  induction path with
  | start => exact ⟨safe,live,unpaid,rfl⟩
  | append _ t _ distinct held _ ih =>
    have ne : cold ≠ t := fun eq => distinct (congrArg originalKey eq)
    exact ⟨retire_safe _ t held ih.1,(other_ticket_survives _ t cold distinct).2 ih.2.1,
      by simpa [settled,ne] using ih.2.2.1,ih.2.2.2⟩

theorem unpaid_has_winning_child (s : Queue) (ws : List Window) (t : Ticket)
    (before : t ∉ s.paid) (after : t ∈ (run s ws).paid) :
    ∃ pre w post, ws = pre ++ w :: post ∧ pick (run s pre) w = some t := by
  induction ws generalizing s with
  | nil => exact (before after).elim
  | cons w ws ih =>
    by_cases accepts : pick s w = some t
    · exact ⟨[],w,ws,rfl,accepts⟩
    · have stillOpen : t ∉ (publishHead s w).paid := by
        cases found : pick s w with
        | none => simpa [publishHead,found] using before
        | some a =>
          have ne : t ≠ a := fun eq => accepts (eq ▸ found)
          simp [publishHead,found,ne,before]
      obtain ⟨pre,next,post,shape,win⟩ := ih (publishHead s w) stillOpen after
      exact ⟨w :: pre,next,post,congrArg (List.cons w) shape,win⟩

/-- Mutant: incoming first drains enter at the front. Each round admits a
    distinct successor on the renewable hot lane and services a real head. -/
def frontCycle (hot : Nat → Ticket) (s : Queue) : Nat → Queue
  | 0 => s
  | n+1 =>
    let prev := frontCycle hot s n
    publishHead {prev with due := hot n :: prev.due} ⟨[],0⟩

theorem overtaking_starves (hot : Nat → Ticket) (cold : Ticket) (distinct : ∀ n, hot n ≠ cold) (n : Nat) :
    let s := frontCycle hot ⟨[cold],[]⟩ n
    s.due = [cold] ∧ cold ∉ s.paid ∧ s.paid.length = n := by
  induction n with
  | zero => exact ⟨rfl,by simp [frontCycle],rfl⟩
  | succ n ih =>
    simp only [frontCycle,pop_known,List.append_nil,List.mem_cons,List.length_cons]
    exact ⟨ih.1,fun h => h.elim (fun eq => distinct n eq.symm) ih.2.1,congrArg Nat.succ ih.2.2⟩

def hotGeneration (cold : Ticket) (g : Nat) : Ticket :=
  {cold with
    serial := cold.serial + g + 1
    home := cold.home + 1
    work := {cold.work with region := cold.work.region+1, generation := g}
    pages := [(90,g)]}

theorem fresh_stream_starves (cold : Ticket) :
    (∀ i j, originalKey (hotGeneration cold i) = originalKey (hotGeneration cold j) → i = j) ∧
    ∀ n, let s := frontCycle (hotGeneration cold) ⟨[cold],[]⟩ n
         s.due = [cold] ∧ cold ∉ s.paid ∧ s.paid.length = n := by
  constructor
  · intro i j eq
    have serial := congrArg TicketIdentityAlgebra.Key.serial eq
    simp only [originalKey,hotGeneration] at serial
    omega
  · apply overtaking_starves
    intro n eq
    have serial := congrArg Ticket.serial eq
    simp only [hotGeneration] at serial
    omega

end Kontinuum.OrderedPoolRetirement
