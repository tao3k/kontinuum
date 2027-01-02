-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ShardTicketPublication
import TicketIdentityAlgebra

namespace Kontinuum.PoolIssuerRestart
open ShardTicketPublication Srfi230AtomicPairCasAndOrder

/-- The actor name may survive a restart. The Gerbil LocalActor endpoint names
    the specific receiving thread, including for two proposed successors. -/
structure Instance where
  issuer : Authority
  endpoint : Nat
  deriving DecidableEq, Repr

def successor (i : Instance) (endpoint : Nat) : Instance :=
  ⟨{i.issuer with incarnation := i.issuer.incarnation+1},endpoint⟩

inductive Principal where
  | supervisor (pool : Nat)
  | running (i : Instance)
  | carrier (id : Nat)
  deriving DecidableEq

structure State where
  active : Instance
  image : Image
  done : List Ticket -- original ticket tombstones for acknowledgement replay

inductive Command where
  | replace (expected : Instance) (endpoint : Nat)
  | issue
  | terminal (original : Ticket) (verified : Option Ticket)

def writer (s : State) : Command → Principal
  | .replace .. => .supervisor s.active.issuer.pool
  | _ => .running s.active

def change (s : State) (revision : Nat) : Command → Option State
  | .replace expected e =>
    if expected = s.active ∧ e ≠ expected.endpoint then
      some {s with active := successor expected e} else none
  | .issue => (prepareImage s.image s.active.issuer revision .issue).map
      fun image => {s with image}
  | .terminal t receipt =>
    if t ∈ s.done then none else
    (prepareImage s.image s.active.issuer revision (.terminal t receipt)).map
      fun image => {s with image,done := t :: s.done}

def acknowledge (s : State) (t : Ticket) (receipt : Option Ticket) : Bool :=
  decide (receipt = some t ∧ t.owner.pool = s.active.issuer.pool ∧ t ∈ s.done)

/-- A restarted child holds no pool data privately. One stable pool cell
    outlives old and replacement actors. Each immutable node contains both
    the binding and the complete journal. Superseded nodes are read-only. -/
structure Node where
  parent : Option Stamp
  byTurn : Principal
  state : State

structure Directory where
  root : PairCell
  nodes : List Node

def stamp (d : Directory) : Stamp := (d.root.car,d.root.cdr)
def read (d : Directory) := (d.nodes[d.root.cdr]?).map Node.state

/-- Private preparation is allowed to race the supervisor. Only this
    transition creates nodes. Handles are fresh within the stable pool. -/
def prepare (d : Directory) (seen : Stamp) (cmd : Command) : Option (Directory × Nat) := do
  let parent ← d.nodes[seen.2]?
  guard (seen.1 = (parent.parent.map (·.1+1)).getD 0)
  let s ← change parent.state (seen.1+1) cmd
  let child := Node.mk (some seen) (writer parent.state cmd) s
  return ({d with nodes := d.nodes ++ [child]},d.nodes.length)

def authorized (who : Principal) (s : State) : Bool :=
  who == .running s.active || who == .supervisor s.active.issuer.pool

/-- Pin a real parent, build an immutable child and record its required writer
    from that parent. Staging does not grant its writer any authority. -/
def draft (d : Directory) (base : Stamp) (cmd : Command) : Option (Directory × Nat) := do
  let parent ← d.nodes[base.2]?
  guard (base.1 = (parent.parent.map (·.1+1)).getD 0)
  let next ← change parent.state (base.1+1) cmd
  let child : Node := ⟨some base,writer parent.state cmd,next⟩
  return ({d with nodes := d.nodes ++ [child]},d.nodes.length)

/-- Authentic turn check and root publication may themselves be interrupted.
    A permit binds its sealed node handle and exact immutable parent. -/
structure Permit where
  expected : Stamp
  handle : Nat
  deriving DecidableEq, Repr

def checkTurn (d : Directory) (who : Principal) (handle : Nat) : Option Permit := do
  let now ← read d
  let child ← d.nodes[handle]?
  if who = child.byTurn ∧ authorized who now = true then
    child.parent.map (fun base => ⟨base,handle⟩) else none

def finish (d : Directory) (permit : Permit) : Directory × Reply :=
  let (c,r) := publish d.root permit.expected permit.handle
  ({d with root := c},r)

def perform (d : Directory) (who : Principal) (handle : Nat) : Directory × Reply :=
  match checkTurn d who handle with
  | none => (d,.denied)
  | some p => finish d p

theorem one_enabled_endpoint (s : State) (a b : Instance)
    (ha : authorized (.running a) s = true) (hb : authorized (.running b) s = true) :
    a = b := by simp_all [authorized]

theorem restart_preserves_custody (s : State) (e rev : Nat) (fresh : e ≠ s.active.endpoint) :
    change s rev (.replace s.active e) = some {s with active := successor s.active e} ∧
    authorized (.running s.active) {s with active := successor s.active e} = false := by
  simp [change,authorized,successor,fresh]
  intro h
  have := congrArg (fun i : Instance => i.issuer.incarnation) h
  simp at this

theorem delayed_restart_cannot_advance_again (s : State) (expected : Instance) (endpoint rev : Nat)
    (old : expected ≠ s.active) : change s rev (.replace expected endpoint) = none := by
  simp [change,old]

theorem no_relabel (d : Directory) (current : State) (node : Node) (h : Nat) (who : Principal)
    (observed : read d = some current) (entry : d.nodes[h]? = some node)
    (denied : who ≠ node.byTurn ∨ authorized who current = false) :
    perform d who h = (d,.denied) := by
  rcases denied with different|lost
  · simp [perform,checkTurn,observed,entry,different]
  · simp [perform,checkTurn,observed,entry,lost]

theorem authorized_child (d : Directory) (who : Principal) (h : Nat) (s : State) (n : Node)
    (root : read d = some s) (entry : d.nodes[h]? = some n) (byWhom : n.byTurn = who)
    (allow : authorized who s = true) (base : n.parent = some (stamp d)) :
    checkTurn d who h = some ⟨stamp d,h⟩ := by
  simp [checkTurn,root,entry,byWhom,allow,base]

theorem installed (d : Directory) (h : Nat) (n : Node) (entry : d.nodes[h]? = some n) :
    let win := finish d ⟨stamp d,h⟩
    win.2 = .installed (d.root.car+1,h) ∧ stamp win.1 = (d.root.car+1,h) ∧
      read win.1 = some n.state := by
  have ok := publish_match d.root h
  simp [finish,stamp,read,ok.1,ok.2.1,ok.2.2,entry]

/-- Includes a competing takeover, old issue, or return that passed the
    turn check before preemption. Both permits were valid for the SAME root. -/
theorem same_parent_has_one_winner (d : Directory) (x y : Nat) :
    let first := finish d ⟨stamp d,x⟩
    first.2 = .installed (d.root.car+1,x) ∧
      finish first.1 ⟨stamp d,y⟩ = (first.1,.retry (d.root.car+1,x)) := by
  have ok := publish_match d.root x
  let win := (finish d ⟨stamp d,x⟩).1
  have tip : stamp win = (d.root.car+1,x) := by simp [win,finish,stamp,ok.1,ok.2.1]
  have stale : stamp win ≠ stamp d := by rw [tip]; simp [stamp]
  have miss := stale_returns_actual win.root (stamp d) y stale
  change _ ∧ finish win _ = _
  refine ⟨ok.2.2,?_⟩
  simp only [finish,miss]
  rw [← tip]
  rfl

/-- The callback's immutable issuer key refines the supplier's qualified
    TicketId. Equality of the full engine ticket also checks work and pages.
    A verified terminal outcome comes from the original backend binding. -/
def originalKey (t : Ticket) : TicketIdentityAlgebra.Key :=
  ⟨t.owner.pool,t.owner.actor,t.owner.incarnation,t.serial⟩

theorem distinct_issuer_generation (a b : Ticket)
    (h : a.owner.incarnation ≠ b.owner.incarnation) : originalKey a ≠ originalKey b :=
  TicketIdentityAlgebra.differentGeneration _ _ h

private def inFlight : TicketIdentityAlgebra.Ticket := ⟨2,0,none⟩
private def returned : TicketIdentityAlgebra.Ticket := ⟨3,0,some 0⟩

/-- Per exact ticket observation. Payload/outcome zero abstract one already
    authenticated terminal event. Other native outcomes can release a lease
    only under the same terminal/no-more-access contract. -/
def observation (s : State) (t : Ticket) : Option TicketIdentityAlgebra.Ticket :=
  if t ∈ s.done then some returned else if t ∈ s.image.live then some inFlight else none

def settled (s : State) (t : Ticket) : State :=
  {s with image := retire s.image t,done := t :: s.done}

theorem historical_return_once (s : State) (t : Ticket) (rev : Nat)
    (pool : t.owner.pool = s.active.issuer.pool) (live : t ∈ s.image.live) (fresh : t ∉ s.done) :
    change s rev (.terminal t (some t)) = some (settled s t) ∧
    change (settled s t) (rev+1) (.terminal t (some t)) = none ∧
    acknowledge (settled s t) t (some t) = true ∧
    (settled s t).image.available = s.image.available ++ t.pages.map (fun (p,g) => (p,g+1)) ∧
    (settled s t).image.slots = s.image.slots+1 ∧
    observation (settled s t) t = TicketIdentityAlgebra.finish (observation s t) 0 0 := by
  simp [change,prepareImage,live,pool,fresh,acknowledge,settled,retire,observation,
    TicketIdentityAlgebra.finish,inFlight,returned]

/-- In a valid original inventory, the physical pages are conserved and
    each returned slot occurs exactly once in the free list. -/
theorem exactly_one_free_copy (s : State) (t : Ticket) (page : Page)
    (owns : page ∈ t.pages) (live : t ∈ s.image.live) (safe : s.image.safe) :
    ((settled s t).image.available.map Prod.fst).count page.1 = 1 ∧
    (settled s t).image.safe := by
  have after := retire_safe s.image t live safe
  have partition := after.1
  simp only [Image.physical,List.map_append,List.nodup_append] at partition
  have present : (page.1,page.2+1) ∈ (settled s t).image.available := by
    apply List.mem_append_right
    exact List.mem_map.mpr ⟨page,owns,rfl⟩
  have slot : page.1 ∈ (settled s t).image.available.map Prod.fst :=
    List.mem_map.mpr ⟨_,present,rfl⟩
  exact ⟨partition.1.count_of_mem slot,after⟩

theorem unknown_keeps_lease (s : State) (t : Ticket) (rev : Nat) :
    change s rev (.terminal t none) = none := by
  simp [change,prepareImage]

/-- Intervening reissue can reuse the same physical slot at another
    generation. A duplicate cannot reach retire after a committed tombstone. -/
theorem duplicate_only_acknowledges (s : State) (t : Ticket) (r : Nat)
    (done : t ∈ s.done) (pool : t.owner.pool = s.active.issuer.pool) :
    change s r (.terminal t (some t)) = none ∧ acknowledge s t (some t) = true := by
  simp [change,acknowledge,done,pool]

theorem other_ticket_survives (s : State) (t other : Ticket)
    (distinct : originalKey other ≠ originalKey t) :
    other ∈ (settled s t).image.live ↔ other ∈ s.image.live := by
  have ne : other ≠ t := fun eq => distinct (congrArg originalKey eq)
  exact List.mem_erase_of_ne ne

/-- No issuing or terminal operation can construct a successor activation. -/
theorem binding_change_requires_supervisor (s out : State) (rev : Nat) (cmd : Command)
    (built : change s rev cmd = some out) (changed : out.active ≠ s.active) :
    writer s cmd = .supervisor s.active.issuer.pool ∧ out.image = s.image ∧
      out.done = s.done ∧ out.active.issuer.incarnation = s.active.issuer.incarnation+1 := by
  cases cmd with
  | replace expected endpoint =>
    simp only [change] at built
    split at built
    · rename_i valid
      obtain ⟨rfl,_⟩ := valid
      cases built
      exact ⟨rfl,rfl,rfl,rfl⟩
    · contradiction
  | issue =>
    obtain ⟨_,_,rfl⟩ := Option.map_eq_some_iff.mp built
    exact (changed rfl).elim
  | terminal t receipt =>
    simp only [change] at built
    split at built
    · contradiction
    · obtain ⟨_,_,rfl⟩ := Option.map_eq_some_iff.mp built
      exact (changed rfl).elim

/-- The takeover linearization and its fence on a prechecked old permit. -/
theorem takeover_fences (d : Directory) (s : State) (e h : Nat) (pending : Permit)
    (oldRoot : read d = some s)
    (prepared : d.nodes[h]? = some
      ⟨some (stamp d),.supervisor s.active.issuer.pool,{s with active := successor s.active e}⟩)
    (prechecked : pending.expected = stamp d) :
    let won := perform d (.supervisor s.active.issuer.pool) h
    won.2 = .installed (d.root.car+1,h) ∧
      read won.1 = some {s with active := successor s.active e} ∧
      finish won.1 pending = (won.1,.retry (d.root.car+1,h)) := by
  have ok := authorized_child d (.supervisor s.active.issuer.pool) h s _ oldRoot prepared rfl
    (by simp [authorized]) rfl
  obtain ⟨base,other⟩ := pending
  change base = stamp d at prechecked
  subst base
  simpa [perform,ok] using And.intro (installed d h _ prepared).1
    (And.intro (installed d h _ prepared).2.2 (same_parent_has_one_winner d h other).2)

/-- Construct the fence from an actual coherent published root and fresh
    endpoint. The supervisor need not await the old instance's cooperation. -/
theorem replace_from_current (d : Directory) (n : Node) (e : Nat)
    (atRoot : d.nodes[d.root.cdr]? = some n)
    (coherent : d.root.car = (n.parent.map (·.1+1)).getD 0)
    (fresh : e ≠ n.state.active.endpoint) :
    ∃ staged h, draft d (stamp d) (.replace n.state.active e) = some (staged,h) ∧
      let won := perform staged (.supervisor n.state.active.issuer.pool) h
      won.2 = .installed (d.root.car+1,h) ∧
      read won.1 = some {n.state with active := successor n.state.active e} ∧
      ∀ oldHandle, finish won.1 ⟨stamp d,oldHandle⟩ = (won.1,.retry (d.root.car+1,h)) := by
  let child : Node := ⟨some (stamp d),.supervisor n.state.active.issuer.pool,
    {n.state with active := successor n.state.active e}⟩
  let staged := {d with nodes := d.nodes ++ [child]}
  have bound := (List.getElem?_eq_some_iff.mp atRoot).1
  have observed : read staged = some n.state := by
    simp [read,staged,List.getElem?_append_left bound,atRoot]
  have stored : staged.nodes[d.nodes.length]? = some child := by simp [staged]
  refine ⟨staged,d.nodes.length,?_,?_,?_,?_⟩
  · simp [draft,stamp,atRoot,coherent,guard,change,fresh,staged,child,writer]
  · exact (takeover_fences staged n.state e _ ⟨stamp d,0⟩ observed stored rfl).1
  · exact (takeover_fences staged n.state e _ ⟨stamp d,0⟩ observed stored rfl).2.1
  · intro oldHandle
    exact (takeover_fences staged n.state e _ ⟨stamp d,oldHandle⟩ observed stored rfl).2.2

/-- Logical outcome after retry at the actual root in either winning order. -/
theorem retirement_takeover_diamond (s : State) (e r : Nat) (t : Ticket)
    (freshEndpoint : e ≠ s.active.endpoint) (pool : t.owner.pool = s.active.issuer.pool)
    (held : t ∈ s.image.live) (unsettled : t ∉ s.done) :
    let replace := Command.replace s.active e
    let close := Command.terminal t (some t)
    let finalState := {settled s t with active := successor s.active e}
    (change s r replace >>= fun x => change x (r+1) close) = some finalState ∧
    (change s r close >>= fun x => change x (r+1) replace) = some finalState := by
  simp [change,prepareImage,successor,settled,freshEndpoint,pool,held,unsettled]

/-- A protocol run can finish only a permit produced by an authenticated
    check. Keep old permits in the set to model arbitrary deferred replays. -/
structure Machine where
  directory : Directory
  permits : List Permit

inductive Reach (initial : Directory) : Machine → Prop where
  | start : Reach initial ⟨initial,[]⟩
  | prepare {m base cmd d h} : Reach initial m → draft m.directory base cmd = some (d,h) →
      Reach initial {m with directory := d}
  | enter {m who h p} : Reach initial m → checkTurn m.directory who h = some p →
      Reach initial {m with permits := p :: m.permits}
  | complete {m p} : Reach initial m → p ∈ m.permits →
      Reach initial {m with directory := (finish m.directory p).1}

def Directory.safe (d : Directory) := ∀ n ∈ d.nodes, n.state.image.safe

private theorem change_safe (s out : State) (r : Nat) (cmd : Command) (safe : s.image.safe)
    (built : change s r cmd = some out) : out.image.safe := by
  cases cmd with
  | replace expected e =>
    simp only [change] at built
    split at built
    · cases built; exact safe
    · contradiction
  | issue =>
    obtain ⟨im,ok,rfl⟩ := Option.map_eq_some_iff.mp built
    exact (issue_refines_dispatch _ _ _ _ safe ok).1
  | terminal t receipt =>
    simp only [change] at built
    split at built
    · contradiction
    · obtain ⟨im,ok,rfl⟩ := Option.map_eq_some_iff.mp built
      simp only [prepareImage] at ok
      split at ok
      · rename_i valid
        cases ok
        exact retire_safe _ _ valid.2.2 safe
      · contradiction

theorem reachable_inventory (initial : Directory) (m : Machine) (safe : initial.safe)
    (run : Reach initial m) : m.directory.safe := by
  induction run with
  | start => exact safe
  | enter _ _ ih => exact ih
  | complete _ _ ih => exact ih
  | prepare _ built ih =>
    unfold draft at built
    simp only [Option.bind_eq_bind,Option.bind_eq_some_iff,Option.pure_def,guard] at built
    rcases built with ⟨parent,found,_,_,child,changed,eq⟩
    simp only [Option.some.injEq,Prod.mk.injEq] at eq
    obtain ⟨rfl,rfl⟩ := eq
    intro n mem
    simp at mem
    rcases mem with prior|rfl
    · exact ih n prior
    · exact change_safe _ _ _ _ (ih parent (List.mem_of_getElem? found)) changed

namespace Controls
open PhaseShardAdmission ContinuationRegionDemand
private def before : Instance := ⟨⟨4,12,3⟩,70⟩
private def cold : Producer := ⟨1,4,20,100,7⟩
private def ticket : Ticket := ⟨before.issuer,2,20,cold,[(51,4),(52,9)]⟩
private def price : Quote := ⟨.decode,⟨7,7,false⟩,0,2⟩
private def input : Observation := ⟨fun _ => some price,fun _ => true,[],fun _ => false⟩
private def inventory : Image := ⟨[10],input,(fun h => {cold with region := h}),6,10,2,[],[ticket],[]⟩
-- Root (2,2) is the already committed cold grant. The two older descriptors
-- are pinned placeholders and cannot be submitted as candidates.
private def start : Directory :=
  let state : State := ⟨before,inventory,[]⟩
  let oldNode : Node := ⟨none,.running before,state⟩
  ⟨⟨2,2,0,false⟩,[oldNode,oldNode,⟨some (1,1),.running before,state⟩]⟩

private def trace (reverse : Bool) : Option Bool := do
  let (one,oldHandle) ← draft start (stamp start) .issue
  let checked ← checkTurn one (.running before) oldHandle
  let (two,a) ← draft one (stamp one) (.replace before 71)
  let (three,b) ← draft two (stamp two) (.replace before 72)
  let (win,lose,target,other) := if reverse then (b,a,72,71) else (a,b,71,72)
  let superTurn := Principal.supervisor 4
  let wrong := perform three (.running before) win
  let (elected,ok) := perform three superTurn win
  let loser := perform elected superTurn lose
  let now := successor before target
  let live ← read elected
  let (staged,callback) ← draft elected (stamp elected) (.terminal ticket (some ticket))
  let (returnedDir,ret) := perform staged (.running now) callback
  let after ← read returnedDir
  let (nextDir,nextHandle) ← draft returnedDir (stamp returnedDir) .issue
  let (hotRoot,grant) := perform nextDir (.running now) nextHandle
  let hotState ← read hotRoot
  let hot ← hotState.image.live.head?
  return wrong.2 == .denied && ok == .installed (3,win) && live.active == now &&
    live.image.live == [ticket] && live.image.available.isEmpty &&
    loser.2 == .retry (3,win) && (finish elected checked).2 == .retry (3,win) &&
    (perform elected (.running before) oldHandle).2 == .denied &&
    (perform elected (.running now) oldHandle).2 == .denied &&
    (draft elected (stamp elected) (.replace before other)).isNone &&
    (perform staged (.running (successor before other)) callback).2 == .denied &&
    (draft elected (stamp elected) (.terminal ticket none)).isNone &&
    (draft elected (stamp elected) (.terminal ticket (some {ticket with serial := 1}))).isNone &&
    ret == .installed (4,callback) && after.image.available == [(51,5),(52,10)] &&
    after.image.slots == 3 && after.image.live.isEmpty && after.done == [ticket] &&
    acknowledge after ticket (some ticket) && (draft returnedDir (stamp returnedDir)
      (.terminal ticket (some ticket))).isNone &&
    grant == .installed (5,nextHandle) && hot.owner == now.issuer && hot.home == 10 &&
    (perform hotRoot (.running now) callback).2 == .retry (5,nextHandle)

#guard trace false == some true
#guard trace true == some true
end Controls

end Kontinuum.PoolIssuerRestart
