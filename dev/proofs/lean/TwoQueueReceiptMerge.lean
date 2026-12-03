-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import OrderedPoolRetirement
import FiberChannelCloseAndCrossSchedWakeRefinement

namespace Kontinuum.TwoQueueReceiptMerge
open ShardTicketPublication MetalReceiptCustody
open GambitActorHandoff (RowOrigin)
open FiberChannelCloseAndCrossSchedWake (routeWake routeTarget)

/-- The lane names are relative to the watched ticket. Each list is the
    unread suffix beginning at the pool merger's cursor into a native log.
    Global is the immutable history of imports, including later settlements. -/
inductive Lane where | watched | peer
  deriving DecidableEq, Repr

structure Merge where
  watched : List Receipt
  peer : List Receipt
  turn : Lane
  globalOrder : List Receipt

/-- Arrivals after this visit's acquire sample and before its stable commit.
    Either queue can receive arbitrarily many. -/
structure Arrivals where
  watched : List Receipt := []
  peer : List Receipt := []

def appendLocal (s : Merge) (r : Receipt) : Lane → Merge
  | .watched => {s with watched := s.watched ++ [r]}
  | .peer => {s with peer := s.peer ++ [r]}

/-- Called once on the supplying native drain transition. Repeated callbacks
    cannot create another drain for a consumed command. The native wake only
    identifies the owning scheduler. -/
def onDrain (s : Merge) (lane : Lane) (k : RowOrigin) (idx : Index) (t : Ticket) : Option Merge := do
  let r ← query idx t
  guard (r.native = k)
  return appendLocal s r lane

theorem native_cut_is_local (s : Merge) (idx : Index) (t : Ticket) (k : RowOrigin)
    (x : Exit) (scheduler : Nat) :
    ∃ r, r.original = t ∧ r.native = k ∧
      onDrain s .watched k (drainedIndex idx t k x) t = some {s with watched := s.watched ++ [r]} ∧
      routeTarget (routeWake none scheduler) = scheduler := by
  have q := (independent_native_drain idx t k x).2.2
  refine ⟨⟨t,k,match x with | .success => 1 | .failed => 2⟩,rfl,rfl,?_,
    FiberChannelCloseAndCrossSchedWake.wake_always_targets_owning_scheduler none scheduler⟩
  rw [onDrain,q]
  cases x <;> simp [guard,appendLocal] <;> rfl

def sample (s : Merge) : Option Receipt :=
  match s.turn with | .watched => s.watched.head? | .peer => s.peer.head?

/-- Single active merge owner. Import and advance the saved cursor in one
    owner publication. An empty sample still rotates. No data-pool CAS here. -/
def visit (s : Merge) (a : Arrivals) : Merge :=
  let ordered := s.globalOrder ++ (sample s).toList
  match s.turn with
  | .watched => ⟨s.watched.tail ++ a.watched,s.peer ++ a.peer,.peer,ordered⟩
  | .peer => ⟨s.watched ++ a.watched,s.peer.tail ++ a.peer,.watched,ordered⟩

def run (s : Merge) (turns : List Arrivals) := turns.foldl visit s

theorem visit_order (s : Merge) (a : Arrivals) :
    (visit s a).globalOrder = s.globalOrder ++ (sample s).toList := by
  cases h : s.turn <;> simp [visit,h]

private theorem retained (s : Merge) (turns : List Arrivals) (r : Receipt)
    (present : r ∈ s.globalOrder) : r ∈ (run s turns).globalOrder := by
  induction turns generalizing s with
  | nil => exact present
  | cons a turns ih =>
    apply ih
    rw [visit_order]
    exact List.mem_append_left _ present

private theorem two_visits (s : Merge) (r : Receipt) (rem : List Receipt)
    (head : s.watched = r :: rem) (a b : Arrivals) :
    let u := visit (visit s a) b
    u.watched = rem ++ (a.watched ++ b.watched) ∧ r ∈ u.globalOrder := by
  cases h : s.turn <;> simp [visit,sample,h,head,List.append_assoc]

/-- Even if the peer is nonempty on every visit, any watched original behind
    d locally drained rows is imported within 2(d+1) fresh completed visits. -/
theorem finite_merge (older : List Receipt) (target : Receipt) (tail : List Receipt)
    (s : Merge) (cut : s.watched = older ++ target :: tail) (turns : List Arrivals)
    (service : 2*(older.length+1) ≤ turns.length) : target ∈ (run s turns).globalOrder := by
  induction older generalizing s turns tail with
  | nil =>
    cases turns with
    | nil => simp at service
    | cons a turns =>
      cases turns with
      | nil => simp at service
      | cons b rest =>
        exact retained _ rest target (two_visits s target tail cut a b).2
  | cons h older ih =>
    cases turns with
    | nil => simp at service
    | cons a turns =>
      cases turns with
      | nil => simp at service; omega
      | cons b rest =>
        have next := (two_visits s h (older ++ target :: tail) cut a b).1
        apply ih (tail ++ (a.watched ++ b.watched)) (visit (visit s a) b) (by simpa [List.append_assoc] using next)
        simp only [List.length_cons] at service
        omega

/-- Fresh visit bound from a source-generated receipt. Extending local lists
    while servicing other work cannot invalidate the sampled head. -/
theorem native_drain_eventually_imports (s : Merge) (idx : Index) (t : Ticket) (k : RowOrigin)
    (x : Exit) (turns : List Arrivals) (service : 2*(s.watched.length+1) ≤ turns.length) :
    ∃ r next, r.original = t ∧ r.native = k ∧ onDrain s .watched k (drainedIndex idx t k x) t = some next ∧
      next.globalOrder = s.globalOrder ∧ r ∈ (run next turns).globalOrder := by
  obtain ⟨r,original,native,localCut,_⟩ := native_cut_is_local s idx t k x 0
  exact ⟨r,_,original,native,localCut,rfl,finite_merge s.watched r [] _ rfl turns service⟩

/-- Identify the first actual importing visit so its pool prefix can be
    passed to the publication theorem. Merely observing a local wake or an
    already present key cannot witness this transition. -/
theorem first_import (s : Merge) (turns : List Arrivals) (r : Receipt)
    (before : r ∉ s.globalOrder) (after : r ∈ (run s turns).globalOrder) :
    ∃ pre a post, turns = pre ++ a :: post ∧ r ∉ (run s pre).globalOrder ∧
      sample (run s pre) = some r := by
  induction turns generalizing s with
  | nil => exact (before after).elim
  | cons a rest ih =>
    by_cases picked : sample s = some r
    · exact ⟨[],a,rest,rfl,before,picked⟩
    · have absent : r ∉ (visit s a).globalOrder := by
        rw [visit_order]
        cases h : sample s with
        | none => simpa [h] using before
        | some other =>
          have ne : r ≠ other := fun eq => picked (eq ▸ h)
          simp [ne,before]
      obtain ⟨pre,b,post,shape,unseen,selected⟩ := ih (visit s a) absent after
      exact ⟨a :: pre,b,post,congrArg (List.cons a) shape,unseen,selected⟩

/-- A visit can have sampled the empty watched lane before the native cut.
    Its later commit can leave every local predecessor intact, or remove one.
    Charge this one in-flight visit separately from fresh visits. -/
theorem overlapping_sample (s : Merge) (older tail other : List Receipt) (target : Receipt)
    (turns : List Arrivals) (enough : 2*(s.watched.length + older.length + 1) ≤ turns.length) :
    let u := visit s ⟨older ++ target :: tail,other⟩
    target ∈ (run u turns).globalOrder := by
  intro u
  cases h : s.turn with
  | watched =>
    apply finite_merge (s.watched.tail ++ older) target tail u _ turns
    · simp only [List.length_append,List.length_tail]; omega
    · simp [u,visit,h,List.append_assoc]
  | peer =>
    apply finite_merge (s.watched ++ older) target tail u _ turns
    · simpa using enough
    · simp [u,visit,h,List.append_assoc]

/-- Project admission onto the actual SRFI-230 root. Qualified means at least
    one frozen candidate can spend a visit earned for the current parent.
    Conflating all such candidates overapproximates their write authority.
    Allow one already qualified parent at the cut (including a pending old
    sample). A successful write exhausts all certificates for that parent. -/
structure Traffic where
  cell : Srfi230AtomicPairCasAndOrder.PairCell
  qualified : Bool
  fresh : List Arrivals

inductive Event where
  | visited (pinned : Stamp) (window : Arrivals)
  | cas (expected : Stamp) (child : Nat)

def charge (s : Traffic) : Event → Traffic
  | .visited pinned window =>
    {s with qualified := s.qualified || decide (pinned = (s.cell.car,s.cell.cdr)),
            fresh := s.fresh ++ [window]}
  | .cas expected child =>
    if s.qualified then
      match publish s.cell expected child with
      | (c,.installed _) => {s with cell := c,qualified := false}
      | _ => s
    else s

private def credit (cut : Nat) (s : Traffic) :=
  s.cell.car + (if s.qualified then 1 else 0) ≤ cut + s.fresh.length + 1

private theorem charge_bound (cut : Nat) (s : Traffic) (valid : credit cut s) (e : Event) :
    credit cut (charge s e) := by
  cases e with
  | visited parent w =>
    cases q : s.qualified <;> by_cases same : parent = (s.cell.car,s.cell.cdr) <;>
      simp [credit,charge,q,same] at * <;> omega
  | cas parent h =>
    cases q : s.qualified with
    | false => simpa [charge,q] using valid
    | true =>
      by_cases same : (s.cell.car,s.cell.cdr) = parent
      · have win := publish_match s.cell h
        generalize eq : publish s.cell (s.cell.car,s.cell.cdr) h = res at win
        obtain ⟨c,reply⟩ := res
        obtain ⟨advance,_,rfl⟩ := win
        change c.car = s.cell.car+1 at advance
        simpa [credit,charge,q,← same,eq,advance] using (show credit cut s from valid)
      · simpa [charge,q,stale_returns_actual _ _ _ same] using valid

private theorem trace_bound (cut : Nat) (s : Traffic) (valid : credit cut s) (events : List Event) :
    credit cut (events.foldl charge s) := by
  induction events generalizing s with
  | nil => exact valid
  | cons e es ih => exact ih _ (charge_bound cut s valid e)

/-- While the target is still absent from the merged order, at most 2(d+1)
    successful root publications may occur. Their competing prepares, losses,
    independent idle visits and late stale certificates are unrestricted. -/
theorem publications_before_import (initial : Srfi230AtomicPairCasAndOrder.PairCell)
    (s : Merge) (older tail : List Receipt) (target : Receipt)
    (localCut : s.watched = older ++ target :: tail) (events : List Event) :
    let w := events.foldl charge ⟨initial,true,[]⟩
    target ∉ (run s w.fresh).globalOrder → w.cell.car ≤ initial.car + 2*(older.length+1) := by
  intro w absent
  have bound : credit initial.car w :=
    trace_bound initial.car ⟨initial,true,[]⟩ (by simp [credit]) events
  have few : w.fresh.length < 2*(older.length+1) :=
    Nat.lt_of_not_ge (fun enough => absent (finite_merge older target tail s localCut _ enough))
  unfold credit at bound
  split at bound <;> omega

/-- The old bound uses the successful import of this exact key, the live
    prefix on the pool parent, and only subsequent successful root writes.
    published and newlyReady split the unsettled prefix at the last root. -/
theorem at_pool_import (s : Merge) (a : Arrivals) (r : Receipt) (picked : sample s = some r)
    (live : Ticket → Bool) (prefixAtRoot sinceRoot later paid : List Ticket)
    (inventory : (s.globalOrder.map Receipt.original).filter live = prefixAtRoot ++ sinceRoot)
    (held : live r.original = true)
    (visible : Nat) (rest : List OrderedPoolRetirement.Window)
    (enough : (prefixAtRoot ++ sinceRoot).length + 1 ≤ rest.length) :
    ((visit s a).globalOrder.map Receipt.original).filter live = (prefixAtRoot ++ sinceRoot) ++ [r.original] ∧
    r.original ∈ (OrderedPoolRetirement.run ⟨prefixAtRoot,paid⟩
      (⟨sinceRoot ++ r.original :: later,visible⟩ :: rest)).paid := by
  constructor
  · simp [visit_order,picked,held,inventory]
  · apply OrderedPoolRetirement.drain_to_publication_bound _ _ _ (prefixAtRoot ++ sinceRoot) later _
        (by simp [List.append_assoc])
    split <;> omega

/-- Compose the actual source cut, the first poll which imports its original,
    and the rank measured at that poll. All later pool windows are arbitrary.
    The two clocks start at different events on the same path. -/
theorem from_native_to_pool_payment (s : Merge) (idx : Index) (t : Ticket) (k : RowOrigin)
    (x : Exit) (turns : List Arrivals) (unseen : t ∉ s.globalOrder.map Receipt.original)
    (service : 2*(s.watched.length+1) ≤ turns.length) :
    ∃ r next pre a post, r.original = t ∧ onDrain s .watched k (drainedIndex idx t k x) t = some next ∧
      turns.take (2*(s.watched.length+1)) = pre ++ a :: post ∧
      r ∉ (run next pre).globalOrder ∧ sample (run next pre) = some r ∧
      ∀ (live : Ticket → Bool) (prefixAtRoot sinceRoot later paid : List Ticket) (visible : Nat)
        (rest : List OrderedPoolRetirement.Window),
        ((run next pre).globalOrder.map Receipt.original).filter live = prefixAtRoot ++ sinceRoot →
        live t = true → (prefixAtRoot ++ sinceRoot).length + 1 ≤ rest.length →
        t ∈ (OrderedPoolRetirement.run ⟨prefixAtRoot,paid⟩
          (⟨sinceRoot ++ t :: later,visible⟩ :: rest)).paid := by
  let limit := 2*(s.watched.length+1)
  have enough : limit ≤ (turns.take limit).length := by simp [List.length_take,limit,service]
  obtain ⟨r,next,original,_,cut,unchanged,arrived⟩ :=
    native_drain_eventually_imports s idx t k x (turns.take limit) enough
  have absent : r ∉ next.globalOrder := by
    rw [unchanged]
    intro already
    exact unseen (original ▸ List.mem_map_of_mem already)
  obtain ⟨pre,a,post,shape,first,picked⟩ := first_import next _ r absent arrived
  refine ⟨r,next,pre,a,post,original,cut,shape,first,picked,?_⟩
  intro live prefixAtRoot sinceRoot later paid visible rest inventory held serviced
  subst t
  exact (at_pool_import _ a r picked live prefixAtRoot sinceRoot later paid inventory held
    visible rest serviced).2

/-- Negative control: give a nonempty peer priority on every scheduled merge
    visit. Each actual import is preserved. The watched row stays local. -/
def hotPriority (s : Merge) (fresh : Receipt) : Merge :=
  let ready := appendLocal s fresh .peer
  visit {ready with turn := if ready.peer.isEmpty then .watched else .peer} {}

def stream (s : Merge) (hot : Nat → Receipt) : Nat → Merge
  | 0 => s
  | n+1 => hotPriority (stream s hot n) (hot n)

theorem priority_starves (cold : Receipt) (hot : Nat → Receipt) (foreign : ∀ n, hot n ≠ cold) (n : Nat) :
    let w := stream ⟨[cold],[],.watched,[]⟩ hot n
    w.watched = [cold] ∧ w.peer = [] ∧ cold ∉ w.globalOrder ∧ w.globalOrder.length = n := by
  induction n with
  | zero => exact ⟨rfl,rfl,by simp [stream],rfl⟩
  | succ n ih =>
    obtain ⟨c,p,absent,count⟩ := ih
    simp [stream,hotPriority,appendLocal,visit,sample,p,c,absent,Ne.symm (foreign n),count]

/-- A fair merge can miss the numerical native-cut deadline too. The watched
    lane was sampled empty; both originals drain during that visit. Publish
    one funded ordinary issue, settle the peer, then import and settle cold.
    The watched original has zero pooled predecessors at its import. -/
theorem three_publications (cold hot : Receipt) (distinct : hot.original ≠ cold.original) :
    let s : Merge := ⟨[],[],.watched,[]⟩
    let first := visit s ⟨[cold],[hot]⟩
    let second := visit first {}
    let third := visit second {}
    let arrivals := fun w : Merge => (sample w).toList.map Receipt.original
    let q : OrderedPoolRetirement.Queue := ⟨[],[]⟩
    let r1 := OrderedPoolRetirement.publishHead q ⟨arrivals s,1⟩
    let r2 := OrderedPoolRetirement.publishHead r1 ⟨arrivals first,1⟩
    let r3 := OrderedPoolRetirement.publishHead r2 ⟨arrivals second,1⟩
    first.globalOrder = [] ∧ second.globalOrder = [hot] ∧ third.globalOrder = [hot,cold] ∧
      cold.original ∉ r2.paid ∧ r2.due = [] ∧ r3.paid = [cold.original,hot.original] := by
  simp [visit,sample,OrderedPoolRetirement.publishHead,OrderedPoolRetirement.pick,Ne.symm distinct]

end Kontinuum.TwoQueueReceiptMerge
