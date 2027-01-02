-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import PoolIssuerRestart

namespace Kontinuum.MetalReceiptCustody
open PoolIssuerRestart ShardTicketPublication
open GambitActorHandoff (RowOrigin)
namespace Supplier
export TicketCapabilityAst (reserve0Next initial enter0Next enter0Guard observeSuccess0Next
  observeFailure0Next observeSuccess0Guard observeFailure0Guard commit0Guard commit0Next)
export TicketIdentityAlgebra (view0)
end Supplier

inductive Exit where
  | success
  | failed
  deriving DecidableEq

structure Record where
  lease : Ticket
  origin : RowOrigin
  source : TicketCapabilityAst.State
  drained : Bool

/-- Producer-owned row in a stable pool's completion service. The finite pool
    live/settled lists are recovery indexes. No current actor or slot is the key. -/
abbrev Index := TicketIdentityAlgebra.Key → Option Record

def put (idx : Index) (t : Ticket) (value : Option Record) : Index :=
  fun k => if k = originalKey t then value else idx k

def lookup (idx : Index) (t : Ticket) :=
  (idx (originalKey t)).filter fun r => r.lease = t

@[simp] theorem overwrite_same (idx : Index) (t : Ticket) (a b : Option Record) :
    put (put idx t a) t b = put idx t b := by
  funext k
  by_cases eq : k = originalKey t <;> simp [put,eq]

@[simp] theorem lookup_written (idx : Index) (t : Ticket) (r : Record) (exactLease : r.lease = t) :
    lookup (put idx t (some r)) t = some r := by simp [lookup,put,Option.filter,exactLease]

theorem other_original_untouched (idx : Index) (t other : Ticket) (v : Option Record)
    (different : originalKey other ≠ originalKey t) : lookup (put idx t v) other = lookup idx other := by
  simp [lookup,put,different]

def reserved (t : Ticket) (k : RowOrigin) : Record :=
  ⟨t,k,Supplier.reserve0Next Supplier.initial,false⟩

/-- The producer has a real record credit before native submission. -/
def register (idx : Index) (s : State) (t : Ticket) (k : RowOrigin) (credit : Bool) : Option Index :=
  if credit ∧ t.owner.pool = s.active.issuer.pool ∧ t ∈ s.image.live ∧ t ∉ s.done ∧
      (idx (originalKey t)).isNone then some (put idx t (some (reserved t k))) else none

/-- Each invocation below is a turn of the native queue owner. A miss or
    duplicate cannot insert a record, including after deletion or slot reuse. -/
def modify (idx : Index) (t : Ticket) (k : RowOrigin) (f : Record → Option Record) : Option Index := do
  let r ← lookup idx t
  if r.origin = k then
    let updated ← f r
    return put idx t (some updated)
  else none

def submit (r : Record) : Option Record :=
  if r.source.t0phase = 1 then some {r with source := Supplier.enter0Next r.source} else none

def observe (x : Exit) (r : Record) : Option Record :=
  if r.source.t0phase = 2 ∧ r.source.t0exit = 0 then
    some {r with source := match x with
      | .success => Supplier.observeSuccess0Next r.source
      | .failed => Supplier.observeFailure0Next r.source}
  else none

def capture (r : Record) : Option Record :=
  if r.source.t0phase = 2 ∧ r.source.t0exit > 0 then
    some {r with source := Supplier.commit0Next r.source} else none

theorem capture_refines_supplier (r : Record) (observed : Supplier.commit0Guard r.source) :
    capture r = some {r with source := Supplier.commit0Next r.source} ∧
    Supplier.view0 (Supplier.commit0Next r.source) =
      TicketIdentityAlgebra.finish (Supplier.view0 r.source) 42 r.source.t0exit := by
  exact ⟨by simp [capture,show r.source.t0phase = 2 ∧ r.source.t0exit > 0 from observed],
    TicketIdentityAlgebra.commitProjection0 r.source observed⟩

def outcome (r : Record) := (Supplier.view0 r.source).bind TicketIdentityAlgebra.Ticket.outcome

/-- Capture is required before native unpin and slot recycling. Complete
    the existing FIFO retire, including any required row output handoff. -/
def drain (fifoHeadEpoch : Nat) (r : Record) : Option Record :=
  if r.origin.epoch = fifoHeadEpoch ∧ r.drained = false ∧ (outcome r).isSome then
    some {r with drained := true} else none

structure Receipt where
  original : Ticket
  native : RowOrigin
  status : Int
  deriving DecidableEq

/-- A notification may follow capture while ordered native retirement is still
    pending. Only a drained record supplies a page-settlement receipt. -/
def hint (r : Record) : Option Receipt :=
  (outcome r).map fun status => ⟨r.lease,r.origin,status⟩

def query (idx : Index) (t : Ticket) : Option Receipt := do
  let r ← lookup idx t
  if r.drained then hint r else none

def discover (s : State) (idx : Index) : List Receipt :=
  (s.image.live ++ s.done).filterMap (query idx)

theorem discover_by_original (s : State) (idx : Index) (t : Ticket) (copy : Receipt)
    (listed : t ∈ s.image.live ∨ t ∈ s.done) (found : query idx t = some copy) :
    copy ∈ discover s idx := List.mem_filterMap.mpr ⟨t,List.mem_append.mpr listed,found⟩

/-- Collection reads an authenticated, already published pool root. Query
    results are independent values. No registry pointer escapes the queue owner. -/
def reclaim (idx : Index) (d : Directory) (t : Ticket) : Option Index := do
  let s ← read d
  let receipt ← query idx t
  if acknowledge s t (some receipt.original) && !(s.image.live.contains t) then
    return put idx t none else none

theorem no_early_delete (idx : Index) (d : Directory) (t : Ticket) (s : State)
    (published : read d = some s) (openDebt : t ∉ s.done) :
    reclaim idx d t = none := by
  cases q : query idx t <;> simp [reclaim,published,q,acknowledge,openDebt]

theorem collected_key_cannot_reappear_from_callback (idx : Index) (t : Ticket)
    (origin : RowOrigin) (f : Record → Option Record) :
    modify (put idx t none) t origin f = none := by simp [modify,lookup,put]

/-- Audit trail from reservation through the old actor's notification; every
    field of the outcome comes from the supplier transitions. -/
private def nativeRun (t : Ticket) (k : RowOrigin) (x : Exit) : Record :=
  let running := Supplier.enter0Next (reserved t k).source
  let ended := match x with
    | .success => Supplier.observeSuccess0Next running
    | .failed => Supplier.observeFailure0Next running
  ⟨t,k,Supplier.commit0Next ended,false⟩

private def code : Exit → Int | .success => 1 | .failed => 2

theorem recorded_before_hint (t : Ticket) (k : RowOrigin) (x : Exit) :
    (submit (reserved t k) >>= observe x >>= capture) = some (nativeRun t k x) ∧
    hint (nativeRun t k x) = some ⟨t,k,code x⟩ ∧
    drain k.epoch (nativeRun t k x) = some {nativeRun t k x with drained := true} := by
  cases x <;> exact ⟨rfl,rfl,by simp [drain,nativeRun,reserved,outcome,TicketIdentityAlgebra.view0,
    TicketCapabilityAst.commit0Next,TicketCapabilityAst.observeSuccess0Next,
    TicketCapabilityAst.observeFailure0Next,TicketCapabilityAst.enter0Next,
    TicketCapabilityAst.reserve0Next,TicketCapabilityAst.initial]⟩

/-- The registry update itself, including exact origin checks, runs without a
    consumer mailbox. A command cannot enter through an unregistered binding. -/
private def backendRun (idx : Index) (s : State) (t : Ticket) (k : RowOrigin) (x : Exit) := do
  let allocated ← register idx s t k true
  let entered ← modify allocated t k submit
  let ended ← modify entered t k (observe x)
  modify ended t k capture

theorem producer_retains (idx : Index) (s : State) (t : Ticket) (k : RowOrigin) (x : Exit)
    (pool : t.owner.pool = s.active.issuer.pool) (live : t ∈ s.image.live)
    (fresh : t ∉ s.done) (vacant : idx (originalKey t) = none) :
    backendRun idx s t k x = some (put idx t (some (nativeRun t k x))) := by
  cases x <;> simp [backendRun,register,pool,live,fresh,vacant,modify,
    submit,reserved,observe,capture,nativeRun,TicketCapabilityAst.initial,TicketCapabilityAst.reserve0Next,
    TicketCapabilityAst.enter0Next,TicketCapabilityAst.observeSuccess0Next,TicketCapabilityAst.observeFailure0Next]

private def loggedIndex (idx : Index) (t : Ticket) (k : RowOrigin) (x : Exit) :=
  put idx t (some (nativeRun t k x))

def drainedIndex (idx : Index) (t : Ticket) (k : RowOrigin) (x : Exit) :=
  put idx t (some {nativeRun t k x with drained := true})

theorem independent_native_drain (idx : Index) (t : Ticket) (k : RowOrigin) (x : Exit) :
    query (loggedIndex idx t k x) t = none ∧
    modify (loggedIndex idx t k x) t k (drain k.epoch) = some (drainedIndex idx t k x) ∧
    query (drainedIndex idx t k x) t = some ⟨t,k,code x⟩ := by
  have logged := recorded_before_hint t k x
  simp [query,loggedIndex,drainedIndex,modify,logged.2.2,
    show (nativeRun t k x).lease = t from rfl,show (nativeRun t k x).origin = k from rfl,
    show (nativeRun t k x).drained = false from rfl]
  exact logged.2.1

/-- Recovery takes the actor identity from its actual turn; it supplies no
    verified ticket parameter. Only a lookup in the producer index builds the
    terminal command. Concurrent invalidation uses the existing root CAS. -/
def reconcile (d : Directory) (who : Instance) (idx : Index) (t : Ticket) : Option (Directory × Reply) := do
  let copy ← query idx t
  let (staged,h) ← draft d (stamp d) (.terminal t (some copy.original))
  return perform staged (.running who) h

theorem recover_from_registry (d : Directory) (n : Node) (idx : Index) (t : Ticket)
    (k : RowOrigin) (x : Exit) (entry : d.nodes[d.root.cdr]? = some n)
    (coherent : d.root.car = (n.parent.map (·.1+1)).getD 0)
    (pool : t.owner.pool = n.state.active.issuer.pool) (held : t ∈ n.state.image.live)
    (fresh : t ∉ n.state.done) (safe : n.state.image.safe) :
    let producer := drainedIndex idx t k x
    (⟨t,k,code x⟩ : Receipt) ∈ discover n.state producer ∧
    ∃ next h, reconcile d n.state.active producer t = some (next,.installed (d.root.car+1,h)) ∧
      read next = some (settled n.state t) ∧
      (∀ p ∈ t.pages, ((settled n.state t).image.available.map Prod.fst).count p.1 = 1) ∧
      reclaim producer next t = some (put producer t none) := by
  let producer := drainedIndex idx t k x
  have found : query producer t = some ⟨t,k,code x⟩ := (independent_native_drain idx t k x).2.2
  let body := settled n.state t
  let child : Node := ⟨some (stamp d),.running n.state.active,body⟩
  let staged := {d with nodes := d.nodes ++ [child]}
  have settledLaw := historical_return_once n.state t (d.root.car+1) pool held fresh
  have made : draft d (stamp d) (.terminal t (some t)) = some (staged,d.nodes.length) := by
    simp [draft,stamp,entry,← coherent,guard,settledLaw.1,child,staged,body,writer]
  have stored : staged.nodes[d.nodes.length]? = some child := by simp [staged]
  have visible : read staged = some n.state := by
    simp [PoolIssuerRestart.read,staged,List.getElem?_append_left (List.getElem?_eq_some_iff.mp entry).1,entry]
  have permit := authorized_child staged (.running n.state.active) _ _ _ visible stored rfl
    (by simp [authorized]) rfl
  have win := installed staged _ _ stored
  refine ⟨discover_by_original _ _ _ _ (Or.inl held) found,(finish staged ⟨stamp staged,d.nodes.length⟩).1,
    d.nodes.length,?_,win.2.2,fun p ph => (exactly_one_free_copy _ _ _ ph held safe).1,?_⟩
  · dsimp only [producer] at found
    simp [reconcile,found,made,perform,permit]
    exact Prod.ext rfl win.1
  · dsimp only [producer] at found
    have uniqueWork : (n.state.image.live.map Ticket.work).Nodup :=
      (List.nodup_append.mp safe.2).1
    have uniqueTickets : n.state.image.live.Nodup :=
      List.Pairwise.of_map Ticket.work (fun _ _ distinct eq => distinct (congrArg Ticket.work eq)) uniqueWork
    have closed : t ∉ (settled n.state t).image.live := uniqueTickets.not_mem_erase
    simp [reclaim,win.2.2,found,child,body,settledLaw.2.2.1,closed]

/-- Post-takeover progress for one original row at the native FIFO head.
    The recipient services a pass over the acquired finite pool ledger.
    Non-serving turns include lost hints and invalidated CAS attempts.
    recover_from_registry supplies the successful turn's concrete root CAS. -/
inductive Service where | queue | recipient | other

structure Recovery where
  producer : Index
  pool : State
  refunds : Nat

def service (t : Ticket) (k : RowOrigin) (w : Recovery) : Service → Recovery
  | .queue => {w with producer := (modify w.producer t k (drain k.epoch)).getD w.producer}
  | .recipient =>
    match (query w.producer t).bind
        (fun copy => change w.pool 0 (.terminal t (some copy.original))) with
    | some s => {w with pool := s, refunds := w.refunds+1}
    | none => w
  | .other => w

private inductive Progress where | recorded | drained | booked

private def advance : Progress → Service → Progress
  | .recorded, .queue => .drained
  | .drained, .recipient => .booked
  | p, _ => p

private def project (s : State) (idx : Index) (t : Ticket) (k : RowOrigin) (x : Exit) :
    Progress → Recovery
  | .recorded => ⟨loggedIndex idx t k x,s,0⟩
  | .drained => ⟨drainedIndex idx t k x,s,0⟩
  | .booked => ⟨drainedIndex idx t k x,settled s t,1⟩

private theorem project_step (s : State) (idx : Index) (t : Ticket) (k : RowOrigin) (x : Exit)
    (pool : t.owner.pool = s.active.issuer.pool) (held : t ∈ s.image.live) (fresh : t ∉ s.done)
    (p : Progress) (e : Service) :
    service t k (project s idx t k x p) e = project s idx t k x (advance p e) := by
  have native := independent_native_drain idx t k x
  have once := historical_return_once s t 0 pool held fresh
  have duplicate := duplicate_only_acknowledges (settled s t) t 0 (by simp [settled]) pool
  have noDrain : modify (drainedIndex idx t k x) t k (drain k.epoch) = none := by
    simp [modify,drainedIndex,drain,show (nativeRun t k x).lease = t from rfl]
  cases p <;> cases e <;> simp [project,service,advance,native.1,native.2.1,native.2.2,noDrain,
    once.1,duplicate.1]

private theorem project_run (s : State) (idx : Index) (t : Ticket) (k : RowOrigin) (x : Exit)
    (pool : t.owner.pool = s.active.issuer.pool) (held : t ∈ s.image.live) (fresh : t ∉ s.done)
    (p : Progress) (events : List Service) :
    events.foldl (service t k) (project s idx t k x p) =
      project s idx t k x (events.foldl advance p) := by
  induction events generalizing p with
  | nil => rfl
  | cons e es ih => simp [List.foldl_cons,project_step s idx t k x pool held fresh,ih]

private theorem booked_stays (es : List Service) : es.foldl advance .booked = .booked := by
  induction es with
  | nil => rfl
  | cons e es ih => cases e <;> exact ih

private theorem funded_stays (es : List Service) (p : Progress) (ready : p ≠ .recorded) :
    es.foldl advance p ≠ .recorded := by
  induction es generalizing p with
  | nil => exact ready
  | cons e es ih =>
    apply ih
    cases p <;> cases e <;> simp_all [advance]

/-- Any ordering with a native retire service followed by a recipient pass
    suffices. Arbitrary other turns, repeated observations and zero notifications
    are allowed. The terminal in the initial index is constructed by backendRun. -/
theorem eventually_one_refund (s : State) (idx : Index) (t : Ticket) (k : RowOrigin) (x : Exit)
    (pool : t.owner.pool = s.active.issuer.pool) (held : t ∈ s.image.live) (fresh : t ∉ s.done)
    (safe : s.image.safe) (before between after : List Service) :
    let events := before ++ [.queue] ++ between ++ [.recipient] ++ after
    let w := events.foldl (service t k) ⟨loggedIndex idx t k x,s,0⟩
    w.refunds = 1 ∧ w.pool = settled s t ∧
      ∀ p ∈ t.pages, (w.pool.image.available.map Prod.fst).count p.1 = 1 := by
  intro events w
  have run := project_run s idx t k x pool held fresh .recorded events
  have nonempty : advance (before.foldl advance .recorded) .queue ≠ .recorded := by
    cases before.foldl advance .recorded <;> simp [advance]
  have funded := funded_stays between _ nonempty
  have done : advance (between.foldl advance (advance (before.foldl advance .recorded) .queue))
      .recipient = .booked := by generalize between.foldl advance _ = q at *; cases q <;> simp_all [advance]
  have terminal : events.foldl advance .recorded = .booked := by
    simp [events,List.foldl_append,done,booked_stays]
  have eq : w = project s idx t k x .booked := run.trans (congrArg (project s idx t k x) terminal)
  rw [eq]
  exact ⟨rfl,rfl,fun p ph => (exactly_one_free_copy _ _ _ ph held safe).1⟩

/-- Start at producer reservation. Lose the notified actor before any booking.
    Only the stable pool root and the separate queue owner carry information
    across the restart. No actor-local receipt or redelivery is an input. -/
theorem crash_after_hint_recovers (idx : Index) (s : State) (t : Ticket) (k : RowOrigin)
    (x : Exit) (revision endpoint : Nat) (newEndpoint : endpoint ≠ s.active.endpoint)
    (pool : t.owner.pool = s.active.issuer.pool) (live : t ∈ s.image.live)
    (fresh : t ∉ s.done) (vacant : idx (originalKey t) = none) (safe : s.image.safe)
    (before between after : List Service) :
    ∃ registry replacement,
      backendRun idx s t k x = some registry ∧
      ((lookup registry t).bind hint = some ⟨t,k,code x⟩) ∧
      change s revision (.replace s.active endpoint) = some replacement ∧
      replacement.active = successor s.active endpoint ∧
      (let events := before ++ [.queue] ++ between ++ [.recipient] ++ after
       let w := events.foldl (service t k) ⟨registry,replacement,0⟩
       w.refunds = 1 ∧ w.pool = settled replacement t ∧
         ∀ p ∈ t.pages, (w.pool.image.available.map Prod.fst).count p.1 = 1) := by
  let replacement := {s with active := successor s.active endpoint}
  refine ⟨loggedIndex idx t k x,replacement,producer_retains _ _ _ _ _ pool live fresh vacant,?_,
    by simp [change,newEndpoint,replacement],rfl,?_⟩
  · simpa [loggedIndex,show (nativeRun t k x).lease = t from rfl] using (recorded_before_hint t k x).2.1
  · exact eventually_one_refund replacement idx t k x pool live fresh safe before between after

end Kontinuum.MetalReceiptCustody
