-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import PhaseShardAdmission
import Srfi230AtomicPairCasAndOrderRefinement

namespace Kontinuum.ShardTicketPublication
open PhaseShardAdmission ContinuationRegionDemand Srfi230AtomicPairCasAndOrder

/-- One existing admission domain, identified across actor restarts. The
    authenticated running actor context is supplied by the router. -/
structure Authority where
  pool : Nat
  actor : Nat
  incarnation : Nat
  deriving DecidableEq, Repr

inductive Turn where
  | carrier (worker : Nat)
  | actor (owner : Authority)
  deriving DecidableEq

abbrev Stamp := Nat × Nat -- publication revision, immutable descriptor handle
abbrev Page := Nat × Nat -- physical slot, allocation generation (within this pool)

structure Ticket where
  owner : Authority
  serial : Nat
  home : Nat
  work : Producer
  pages : List Page
  deriving DecidableEq, Repr

structure Image where
  queue : List Nat
  offer : Observation
  work : Nat → Producer
  hostTicks : Nat
  deviceTicks : Nat
  slots : Nat
  available : List Page
  live : List Ticket
  completed : List Producer

def Image.stock (s : Image) : Stock := ⟨s.hostTicks,s.deviceTicks,s.slots,s.available.length⟩

def Image.keys (s : Image) := s.live.map Ticket.work ++ s.completed

def Image.physical (s : Image) := (s.available ++ s.live.flatMap Ticket.pages).map Prod.fst

def Image.safe (s : Image) := s.physical.Nodup ∧ s.keys.Nodup

/-- Pure private construction. An uncommitted candidate carries no lease. -/
def reserve (s : Image) (owner : Authority) (serial home count : Nat) (d : Dispatch) : Image :=
  let t : Ticket := ⟨owner,serial,home,s.work home,s.available.take count⟩
  {s with queue := d.pending, hostTicks := d.free.host, deviceTicks := d.free.device,
          slots := d.free.slots, available := s.available.drop count, live := t :: s.live}

def planIssue (s : Image) (owner : Authority) (serial : Nat) : Option Image := do
  let o := protect s.queue s.offer s.stock
  let d := dispatch o s.stock s.queue
  let h ← d.winner
  let price ← o.next h
  guard (price.need.slots = 1 ∧ s.work h ∉ s.keys)
  return reserve s owner serial h price.need.pages d

theorem reserve_safe (s : Image) (owner : Authority) (serial h n : Nat) (d : Dispatch)
    (ok : s.safe) (fresh : s.work h ∉ s.keys) : (reserve s owner serial h n d).safe := by
  have perm : ((s.available.drop n) ++ (s.available.take n ++ s.live.flatMap Ticket.pages)).Perm
      (s.available ++ s.live.flatMap Ticket.pages) := by
    apply (List.perm_append_comm_assoc ..).trans
    rw [← List.append_assoc,List.take_append_drop]
  exact ⟨(perm.map Prod.fst).nodup_iff.mpr ok.1,List.nodup_cons.mpr ⟨fresh,ok.2⟩⟩

/-- The proposed child uses the actual ranked phase dispatch and its four
    debits. Page count comes from the exact taken IDs, never a cached counter. -/
theorem issue_refines_dispatch (s : Image) (a : Authority) (rev : Nat) (next : Image)
    (ok : s.safe) (built : planIssue s a rev = some next) :
    let chosen := dispatch (protect s.queue s.offer s.stock) s.stock s.queue
    next.safe ∧ next.stock = chosen.free ∧ next.queue = chosen.pending ∧
      ∃ t, next.live = t :: s.live ∧ chosen.winner = some t.home ∧
        t.owner = a ∧ t.serial = rev ∧ t.work ∉ s.keys := by
  unfold planIssue at built
  simp only [Option.bind_eq_bind,Option.bind_eq_some_iff,Option.pure_def,
    guard,Option.some.injEq] at built
  rcases built with ⟨h,won,price,quoted,token,g,rfl⟩
  split at g <;> simp_all only [Option.some.injEq,reduceCtorEq]
  rename_i allowed
  have backing := winner_has_backing _ _ _ _ won
  obtain ⟨q,hq,_,debit⟩ := backing
  rw [quoted] at hq
  cases hq
  refine ⟨reserve_safe _ _ _ _ _ _ ok allowed.2,?_,rfl,_,rfl,rfl,rfl,rfl,allowed.2⟩
  dsimp only [reserve]
  rw [debit]
  simp [Image.stock,Stock.debit]

/-- Only an authenticated terminal receipt for the exact live ticket can
    return pages. Its page set is the committed record's page set. -/
def retire (s : Image) (t : Ticket) : Image :=
  {s with available := s.available ++ t.pages.map (fun (i,g) => (i,g+1)),
          slots := s.slots+1,live := s.live.erase t,completed := t.work :: s.completed}

theorem retire_safe (s : Image) (t : Ticket) (held : t ∈ s.live) (ok : s.safe) :
    (retire s t).safe := by
  have split := List.perm_cons_erase held
  have pages := (split.flatMap_right Ticket.pages).map Prod.fst
  have keys := split.map Ticket.work
  simp only [List.flatMap_cons,List.map_append,List.map_cons] at pages keys
  constructor
  · have h := ((pages.append_left (s.available.map Prod.fst)).nodup_iff).mp
        (by simpa [Image.physical] using ok.1)
    simpa [Image.physical,retire,List.map_map,Function.comp_def,List.append_assoc] using h
  · have perm := keys.append_right s.completed
    have moved := List.perm_middle (a := t.work) (l₁ := (s.live.erase t).map Ticket.work)
      (l₂ := s.completed)
    exact (perm.trans moved.symm).nodup_iff.mp ok.2

inductive Operation where
  | issue
  | terminal (original : Ticket) (backendReceipt : Option Ticket)

def prepareImage (s : Image) (a : Authority) (newRev : Nat) : Operation → Option Image
  | .issue => planIssue s a newRev
  | .terminal t receipt =>
    if receipt = some t ∧ t.owner.pool = a.pool ∧ t ∈ s.live then some (retire s t) else none

structure Entry where
  parent : Option Stamp -- genesis has no publishable parent
  body : Image

structure Pool where
  owner : Authority
  cell : PairCell
  heap : List Entry -- initialized immutable descriptors in this pool incarnation

def tip (p : Pool) : Stamp := (p.cell.car,p.cell.cdr)
def visible (p : Pool) := (p.heap[p.cell.cdr]?).map Entry.body

structure Request where
  domain : Authority
  base : Stamp

structure Candidate where
  domain : Authority
  handle : Nat

/-- Read/pick/prepare can finish on either carrier long after the root moves.
    Extending the pinned descriptor store leaves the published cell untouched. -/
def stage (p : Pool) (r : Request) (op : Operation) : Option (Pool × Candidate) := do
  guard (r.domain = p.owner)
  let base ← p.heap[r.base.2]?
  guard (r.base.1 = (base.parent.map (·.1+1)).getD 0)
  let body ← prepareImage base.body p.owner (r.base.1+1) op
  let entry : Entry := ⟨some r.base,body⟩
  return ({p with heap := p.heap ++ [entry]},⟨p.owner,p.heap.length⟩)

/-- Retry is an acquire-read of this actor incarnation. The CAS reply can be
    out of date by the time a carrier is scheduled again. -/
def reread (p : Pool) (domain : Authority) : Option Request :=
  if domain = p.owner then some ⟨domain,tip p⟩ else none

def Pool.safeHeap (p : Pool) := ∀ e ∈ p.heap, e.body.safe

theorem stage_preserves_heap (p next : Pool) (r : Request) (k : Candidate) (op : Operation)
    (safe : p.safeHeap) (made : stage p r op = some (next,k)) : next.safeHeap := by
  unfold stage at made
  simp only [Option.bind_eq_bind,Option.bind_eq_some_iff,Option.pure_def,guard] at made
  rcases made with ⟨_,_,base,found,_,_,body,built,eq⟩
  simp only [Option.some.injEq,Prod.mk.injEq] at eq
  obtain ⟨rfl,rfl⟩ := eq
  have baseSafe := safe base (List.mem_of_getElem? found)
  intro e mem
  simp at mem
  rcases mem with prior|rfl
  · exact safe e prior
  · cases op with
    | issue => exact (issue_refines_dispatch _ _ _ _ baseSafe built).1
    | terminal t receipt =>
      simp only [prepareImage] at built
      split at built
      · rename_i owned
        cases built
        exact retire_safe _ _ owned.2.2 baseSafe
      · contradiction

inductive Reply where
  | denied
  | installed (root : Stamp)
  | retry (observed : Stamp)
  deriving DecidableEq, Repr

/-- The only shared RMW is Gambit's pair CAS on the published root. All work
    selecting a home, assigning page IDs and constructing the outbox precedes it. -/
def publish (c : PairCell) (expected : Stamp) (handle : Nat) : PairCell × Reply :=
  let (after,seen) := pairCas c expected.1 expected.2 (expected.1+1) handle
  (after,if seen = expected then .installed (expected.1+1,handle) else .retry seen)

def commit (who : Turn) (p : Pool) (k : Candidate) : Pool × Reply :=
  if who = .actor p.owner ∧ k.domain = p.owner then
    match (p.heap[k.handle]?).bind Entry.parent with
    | some expected =>
      let (c,reply) := publish p.cell expected k.handle
      ({p with cell := c},reply)
    | none => (p,.denied)
  else (p,.denied)

theorem foreign_cannot_issue (p : Pool) (who : Turn) (k : Candidate)
    (foreign : who ≠ .actor p.owner ∨ k.domain ≠ p.owner) :
    commit who p k = (p,.denied) := by
  rcases foreign with h|h <;> simp [commit,h]

theorem stage_is_invisible (p next : Pool) (r : Request) (k : Candidate) (op : Operation)
    (valid : p.cell.cdr < p.heap.length) (made : stage p r op = some (next,k)) :
    next.cell = p.cell ∧ visible next = visible p ∧
      (next.heap[k.handle]?).bind Entry.parent = some r.base := by
  unfold stage at made
  simp only [Option.bind_eq_bind,Option.bind_eq_some_iff,Option.pure_def,guard] at made
  rcases made with ⟨_,g,base,_,_,g',body,_,eq⟩
  simp only [Option.some.injEq,Prod.mk.injEq] at eq
  obtain ⟨rfl,rfl⟩ := eq
  simp [visible,List.getElem?_append_left valid]

theorem publish_match (c : PairCell) (handle : Nat) :
    let r := publish c (c.car,c.cdr) handle
    r.1.car = c.car+1 ∧ r.1.cdr = handle ∧ r.2 = .installed (c.car+1,handle) := by
  have h := pair_cas_match_linearizable_and_satb_shaded c (c.car+1) handle
  unfold publish
  generalize pairCas c c.car c.cdr (c.car+1) handle = step at h ⊢
  obtain ⟨after,seen⟩ := step
  simp_all

theorem stale_returns_actual (c : PairCell) (expected : Stamp) (handle : Nat)
    (stale : (c.car,c.cdr) ≠ expected) :
    publish c expected handle = (c,.retry (c.car,c.cdr)) := by
  obtain ⟨rev,root⟩ := expected
  by_cases diff : c.car ≠ rev
  · have h := pair_cas_mismatch_zero_alloc c rev root (rev+1) handle diff
    unfold publish
    generalize pairCas c rev root (rev+1) handle = step at h ⊢
    obtain ⟨after,seen⟩ := step
    simp_all
  · have mismatch : c.cdr ≠ root := by grind
    simp [publish,pairCas,mismatch,stale]

theorem two_candidates_one_publication (p : Pool) (x y : Candidate)
    (domainX : x.domain = p.owner) (domainY : y.domain = p.owner)
    (fromX : (p.heap[x.handle]?).bind Entry.parent = some (tip p))
    (fromY : (p.heap[y.handle]?).bind Entry.parent = some (tip p)) :
    let win := commit (.actor p.owner) p x
    let lose := commit (.actor p.owner) win.1 y
    win.2 = .installed (p.cell.car+1,x.handle) ∧
      lose = (win.1,.retry (p.cell.car+1,x.handle)) := by
  have h := publish_match p.cell x.handle
  have old : ((publish p.cell (tip p) x.handle).1.car,
      (publish p.cell (tip p) x.handle).1.cdr) ≠ tip p := by
    simp [tip,h.1]
  have miss := stale_returns_actual _ _ y.handle old
  simp [commit,domainX,domainY,fromX,fromY,tip,h.2.2,tip] at *
  simp_all

theorem installed_image (p : Pool) (k : Candidate) (e : Entry)
    (here : k.domain = p.owner) (found : p.heap[k.handle]? = some e)
    (based : e.parent = some (tip p)) :
    visible (commit (.actor p.owner) p k).1 = some e.body := by
  have h := publish_match p.cell k.handle
  simp [visible,commit,here,found,based,tip,h.2.1]

/-- Only a successful publication may expose its newly minted admission
    ticket. The revision and pool bind that record to this turn. -/
def issued : Pool × Reply → Option Ticket
  | (p,.installed stamp) => do
    let s ← visible p
    s.live.find? fun t => t.owner == p.owner && t.serial == stamp.1
  | _ => none

theorem two_turns_one_ticket (p : Pool) (x y : Candidate) (e : Entry) (t : Ticket)
    (dx : x.domain = p.owner) (dy : y.domain = p.owner)
    (found : p.heap[x.handle]? = some e) (parent : e.parent = some (tip p))
    (same : (p.heap[y.handle]?).bind Entry.parent = some (tip p))
    (prior : List Ticket) (newTicket : e.body.live = t :: prior)
    (issuer : t.owner = p.owner) (serial : t.serial = p.cell.car+1) :
    let win := commit (.actor p.owner) p x
    issued win = some t ∧ issued (commit (.actor p.owner) win.1 y) = none := by
  have base : (p.heap[x.handle]?).bind Entry.parent = some (tip p) := by simp [found,parent]
  have law := two_candidates_one_publication p x y dx dy base same
  have body := installed_image p x e dx found parent
  have owned : (commit (.actor p.owner) p x).1.owner = p.owner := by
    simp [commit,dx,base]
  let win := commit (.actor p.owner) p x
  have first : win.2 = .installed (p.cell.car+1,x.handle) := law.1
  have result : issued win = some t := by
    change issued (win.1,win.2) = some t
    rw [first]
    change (visible win.1).bind _ = some t
    rw [show visible win.1 = some e.body from body]
    simp only [Option.bind_some]
    rw [newTicket]
    simp [win,owned,issuer,serial]
  exact ⟨result,by rw [law.2]; rfl⟩

theorem visible_safe (p : Pool) (image : Image) (h : visible p = some image)
    (safe : p.safeHeap) : image.physical.Nodup ∧ image.keys.Nodup := by
  obtain ⟨e,found,rfl⟩ := Option.map_eq_some_iff.mp h
  exact safe e (List.mem_of_getElem? found)

/-- All reachable preparations and owner turns, including arbitrary replays
    and direct carrier attempts. Neither reads nor failure require exclusion. -/
inductive Reach (initial : Pool) : Pool → Prop where
  | start : Reach initial initial
  | staged {p next r op k} : Reach initial p → stage p r op = some (next,k) → Reach initial next
  | attempted {p} (who : Turn) (k : Candidate) : Reach initial p →
      Reach initial (commit who p k).1

theorem reachable_safe (initial p : Pool) (start : initial.safeHeap) (trace : Reach initial p) :
    p.safeHeap := by
  induction trace with
  | start => exact start
  | staged _ built ih => exact stage_preserves_heap _ _ _ _ _ ih built
  | attempted who k _ ih =>
    unfold commit
    split
    · split
      · split <;> exact ih
      · exact ih
    · exact ih

theorem reachable_no_double_charge (initial p : Pool) (s : Image)
    (start : initial.safeHeap) (trace : Reach initial p) (observed : visible p = some s) :
    s.physical.Nodup ∧ s.keys.Nodup := visible_safe _ _ observed (reachable_safe _ _ start trace)

namespace Controls
private def owner : Authority := ⟨4,12,3⟩
private def cold : Producer := ⟨1,4,20,100,7⟩
private def old : Ticket := ⟨owner,0,30,{cold with region := 30},[(52,8)]⟩
private def chunk : Quote := ⟨.prefill 7,⟨7,7,true⟩,1,5⟩
private def hot : Quote := ⟨.decode,⟨7,8,false⟩,0,2⟩
private def observation : Observation :=
  ⟨fun h => if h = 20 then some chunk else some hot,fun _ => true,[],(· == 10)⟩
private def genesis : Image :=
  ⟨[20,10],observation,(fun h => {cold with region := h}),6,10,2,[(51,4)],[old],[]⟩
private def start : Pool := ⟨owner,⟨0,0,0,false⟩,[⟨none,genesis⟩]⟩
private def prepare (p : Pool) (op : Operation) := stage p ⟨owner,tip p⟩ op
private def ownerTurn := commit (.actor owner)

-- Both carriers have completed read and private preparation before either
-- request reaches the owner. Test both mailbox orders, foreign turns, a
-- pre-return reading, a replayed return, and a delayed failure reply.
private def raceCheck (reverseOrder : Bool) : Option Bool := do
  let (withReturn,returnKey) ← prepare start (.terminal old (some old))
  let (funded,_) := ownerTurn withReturn returnKey
  let acquired ← reread funded owner
  let (withX,x) ← stage funded acquired .issue
  let (withBoth,y) ← stage withX acquired .issue
  let (first,second) := if reverseOrder then (y,x) else (x,y)
  let (won,success) := ownerTurn withBoth first
  let (lost,retryAt) := ownerTurn won second
  let image ← visible lost
  let issued ← image.live.head?
  let fresh ← reread lost owner
  let (retiring,k) ← stage lost fresh (.terminal issued (some issued))
  let later := (ownerTurn retiring k).1
  let latest ← reread later owner
  let after ← visible later
  let (hotStaged,hotKey) ← stage later latest .issue
  let hotImage ← visible (ownerTurn hotStaged hotKey).1
  return (prepare start (.terminal old none)).isNone &&
    (stage lost fresh (.terminal issued (some old))).isNone && (prepare start .issue).isNone && tip funded == (1,1) &&
    ((visible withBoth).map (·.available)) == some [(51,4),(52,9)] &&
    (commit (.carrier 0) withBoth first).2 == .denied &&
    (commit (.actor {owner with incarnation := 2}) withBoth first).2 == .denied &&
    success == .installed (2,first.handle) && retryAt == .retry (2,first.handle) &&
    fresh.base == (2,first.handle) && image.available.isEmpty &&
    image.live == [⟨owner,2,20,cold,[(51,4),(52,9)]⟩] && image.queue == [10] &&
    (ShardTicketPublication.issued (won,success) == some issued &&
      (ShardTicketPublication.issued (lost,retryAt)).isNone) &&
    (stage lost fresh .issue).isNone && (stage lost fresh (.terminal old (some old))).isNone &&
    (ownerTurn lost returnKey).2 == .retry fresh.base &&
    (stage lost ⟨owner,(2,1)⟩ .issue).isNone &&
    latest.base == (3,k.handle) && after.available == [(51,5),(52,10)] &&
    (ownerTurn later second).2 == .retry latest.base && hotImage.live.map Ticket.home == [10] &&
    cold ∈ after.completed

#guard raceCheck false == some true
#guard raceCheck true == some true
end Controls

end Kontinuum.ShardTicketPublication
