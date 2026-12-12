-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import CowJoinPark
import FiberTimerCompactOneshotTimeoutRefinement
import Srfi230AtomicPairCasAndOrderRefinement

namespace Kontinuum.CowWakeHelp
open CowJoinPark (WaitKey)
open Srfi230AtomicPairCasAndOrder (PairCell pairCas)
open FiberTimerCompactOneshotTimeout (TimerNode compactHeap)

/-- The original saved activation, at its immutable home FIFO ordinal.
    Ordinals never repeat in a home lifetime, even on physical slot reuse. -/
structure Ticket where
  wait : WaitKey
  node : Nat
  ordinal : Nat
  deriving DecidableEq

/-- The backup is armed only for an eligible offer. Its timer payload holds
    the scoped wait and pinned node; either participant resolves the same
    ordinal at reservation. Namespace and capacity are checked on admission. -/
structure Offer where
  wait : WaitKey
  node : Nat
  deriving DecidableEq

def timerNode (deadline : Nat) : TimerNode := ⟨deadline,0⟩

theorem backup_survives_compaction (heap : List TimerNode)
    (accepted : timerNode deadline ∈ heap) : timerNode deadline ∈ compactHeap heap :=
  (FiberTimerCompactOneshotTimeout.timer_compact_preserves_all_live _ _).2 ⟨accepted,rfl⟩

/-- The shard's inbox is detached before the due-root drain. Arrivals during
    this drain go into the next inbox. Track payload identity across equal
    deadlines and across the supplying compaction projection. -/
structure Alarm where
  who : Offer
  timer : TimerNode
  deriving DecidableEq

def compact (xs : List Alarm) := xs.filter (fun a => FiberTimerCompactOneshotTimeout.isLive a.timer)

theorem compact_retains_offer (present : a ∈ heap) (live : a.timer.state = 0) :
    a ∈ compact heap := by simp [compact,FiberTimerCompactOneshotTimeout.isLive,present,live]

theorem compact_projects (xs : List Alarm) :
    (compact xs).map Alarm.timer = compactHeap (xs.map Alarm.timer) := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
    by_cases live : FiberTimerCompactOneshotTimeout.isLive x.timer <;>
      simp_all [compact,compactHeap]

def due (now : Nat) (a : Alarm) : Prop := a.timer.state = 0 ∧ a.timer.deadline ≤ now

/-- Records an arbitrary legal extraction order, including ties. A live root
    above the clock may stop the shard only if it is a minimum. A dead root
    is discarded. Each extraction shrinks the in-service snapshot by one. -/
inductive Drain (now : Nat) : List Alarm → List Alarm → Prop
  | empty : Drain now [] []
  | future (a : Alarm) (xs : List Alarm) (unripe : now < a.timer.deadline)
      (minimum : ∀ b ∈ xs, a.timer.deadline ≤ b.timer.deadline) : Drain now (a :: xs) []
  | dead (l r : List Alarm) (a : Alarm) (gone : a.timer.state ≠ 0)
      (rest : Drain now (l ++ r) fired) : Drain now (l ++ a :: r) fired
  | fire (l r : List Alarm) (a : Alarm) (ripe : due now a)
      (rest : Drain now (l ++ r) fired) : Drain now (l ++ a :: r) (a :: fired)

theorem due_payload_runs (batch : Drain now heap fired) (present : a ∈ heap) (ripe : due now a) :
    a ∈ fired ∧ fired.length ≤ heap.length := by
  have all : ∀ x ∈ heap, due now x → x ∈ fired := by
    clear present ripe
    induction batch with
    | empty => simp
    | future root xs later min =>
      intro x hx ready
      have le := ready.2
      rcases List.mem_cons.mp hx with eq | mem
      · subst x; omega
      · have := min x mem; omega
    | dead l r root gone rest ih =>
      intro x hx ready
      simp only [List.mem_append,List.mem_cons] at hx
      rcases hx with hl | eq | hr
      · exact ih x (List.mem_append_left _ hl) ready
      · subst x; exact False.elim (gone ready.1)
      · exact ih x (List.mem_append_right _ hr) ready
    | fire l r root ready rest ih =>
      intro x hx dx
      simp only [List.mem_append,List.mem_cons] at hx ⊢
      rcases hx with hl | eq | hr
      · exact Or.inr (ih x (List.mem_append_left _ hl) dx)
      · exact Or.inl eq
      · exact Or.inr (ih x (List.mem_append_right _ hr) dx)
  refine ⟨all a present ripe,?_⟩
  clear present ripe all
  induction batch with
  | empty => simp
  | future => simp
  | dead _ _ _ _ _ ih => simp at ih ⊢; omega
  | fire _ _ _ _ _ ih => simp at ih ⊢; omega

/-- Reservation creates one ordinal and records the resolver in the same home
    publication. Resolver entries survive dequeue for delayed observers. -/
structure Directory where
  tail : Nat
  atWait : WaitKey → Option Ticket

def reserve (h : Directory) (o : Offer) (eligible backupAccepted : Bool) : Directory :=
  if eligible && backupAccepted && (h.atWait o.wait).isNone then
    ⟨h.tail+1,fun k => if k = o.wait then some ⟨o.wait,o.node,h.tail⟩ else h.atWait k⟩
  else h

theorem reserve_once (free : h.atWait o.wait = none) :
    let pub := reserve h o true true
    pub.atWait o.wait = some ⟨o.wait,o.node,h.tail⟩ ∧ pub.tail = h.tail+1 ∧
      reserve pub o true true = pub := by simp [reserve,free]

theorem unarmed_reserves_nothing (h : Directory) (o : Offer) : reserve h o true false = h := by
  simp [reserve]

/-- The monotone tail is the projected version of a reservation-root CAS.
    A delayed preparer rereads the retained resolver even if its sampled tail lost. -/
def tryReserve (h : Directory) (sample : Nat) (registered o : Offer) (eligible armed : Bool) :=
  if h.tail = sample ∧ registered = o then reserve h o eligible armed else h

theorem old_backup_cannot_claim (stale : registered ≠ o) :
    tryReserve h sample registered o eligible armed = h := by simp [tryReserve,stale]

theorem same_sample_resolves_winner (free : h.atWait o.wait = none) :
    let first := tryReserve h h.tail o o true true
    let second := tryReserve first h.tail o o true true
    second = first ∧ second.atWait o.wait = some ⟨o.wait,o.node,h.tail⟩ := by
  simp [tryReserve,reserve,free]

inductive Phase where | reserved | ready | taken deriving DecidableEq
def code : Phase → Nat | .reserved => 0 | .ready => 1 | .taken => 2

/-- The FIFO reader observes the phase of this actual ordinal. Payload was
    frozen before reservation. The transition to ready is the sole enqueue. -/
structure Slot where
  phase : Phase := .reserved
  links : Nat := 0
  takes : Nat := 0
  nudged : Bool := false
  ack : Bool := false
  deriving DecidableEq

inductive Op where | link | nudge | recordAck | take deriving DecidableEq

def applyOp (s : Slot) : Op → Slot
  | .link => if s.phase = .reserved then {s with phase := .ready, links := s.links+1} else s
  | .take => if s.phase = .ready then {s with phase := .taken, takes := s.takes+1} else s
  | .nudge => if s.phase = .reserved then s else {s with nudged := true}
  | .recordAck => if s.nudged then {s with ack := true} else s

/-- This is the CAS linearization of a link prepared before either helper
    advanced. CAS failure does not touch the slot, including its GC metadata. -/
theorem physical_link (s : Slot) (ordinal allocs : Nat) (shaded : Bool) (sample : Nat) :
    let cell : PairCell := ⟨ordinal,code s.phase,allocs,shaded⟩
    let next := (pairCas cell sample 0 sample 1).1
    next.car = ordinal ∧
      next.cdr = code (if sample = ordinal then (applyOp s .link).phase else s.phase) ∧
      (sample ≠ ordinal → next = cell) := by
  by_cases eq : sample = ordinal
  · subst sample; cases h : s.phase <;> simp [pairCas,code,applyOp,h]
  · have ne := Ne.symm eq
    simp [pairCas,eq,beq_false_of_ne ne]

def act (current offered : Ticket) (s : Slot) (op : Op) :=
  if offered = current then applyOp s op else s

theorem stale_does_nothing (stale : offered ≠ current) :
    act current offered s op = s := by simp [act,stale]

def Valid (s : Slot) : Prop :=
  (match s.phase with
   | .reserved => s.links = 0 ∧ s.takes = 0 ∧ s.nudged = false
   | .ready => s.links = 1 ∧ s.takes = 0
   | .taken => s.links = 1 ∧ s.takes = 1) ∧
   (s.ack = true → s.nudged = true)

theorem valid_step (ok : Valid s) (op : Op) : Valid (applyOp s op) := by
  cases s with | mk p l t n a =>
    cases p <;> cases n <;> cases a <;> cases op <;> simp_all [Valid,applyOp]

/-- Includes stale samples, dequeue before nudge/ACK, and arbitrary replays
    by both original and helper. This property counts lifetime insertions. -/
theorem arbitrary_history (current : Ticket) (events : List (Ticket × Op)) :
    Valid (events.foldl (fun s e => act current e.1 s e.2) {}) := by
  suffices keep : ∀ s, Valid s → Valid (events.foldl (fun s e => act current e.1 s e.2) s) from
    keep {} (by simp [Valid])
  induction events with
  | nil => exact fun _ h => h
  | cons e rest ih =>
    intro s ok
    apply ih
    by_cases eq : e.1 = current <;> simp [act,eq,valid_step ok,ok]

def remaining (s : Slot) : Nat :=
  if s.ack then 0 else if s.nudged then 1 else if s.phase = .reserved then 3 else 2

def assist (s : Slot) :=
  if s.phase = .reserved then applyOp s .link
  else if !s.nudged then applyOp s .nudge else applyOp s .recordAck

theorem ordinary_never_increases (s : Slot) (op : Op) : remaining (applyOp s op) ≤ remaining s := by
  cases s with | mk p l t n a =>
    cases p <;> cases n <;> cases a <;> cases op <;> simp [remaining,applyOp]

theorem help_consumes_one (s : Slot) (ok : Valid s) :
    remaining (assist s) = remaining s - 1 ∧ Valid (assist s) := by
  constructor
  · cases s with | mk p l t n a =>
      cases p <;> cases n <;> cases a <;> simp_all [Valid,remaining,assist,applyOp]
  · unfold assist; split <;> first | exact valid_step ok _ | (split <;> exact valid_step ok _)

inductive Turn where | helper | other (ticket : Ticket) (op : Op) | idle

def runTurn (k : Ticket) (s : Slot) : Turn → Slot
  | .helper => assist s
  | .other ticket op => act k ticket s op
  | .idle => s

def visits (xs : List Turn) := (xs.filter (fun x => match x with | .helper => true | _ => false)).length

/-- Three fresh services suffice after claim, regardless of how often 17
    runs or whether it ever runs. Dequeue may precede receipt publication. -/
theorem independent_completion (k : Ticket) (xs : List Turn) (s : Slot) (ok : Valid s)
    (budget : remaining s ≤ visits xs) :
    let last := xs.foldl (runTurn k) s
    last.ack = true ∧ last.links = 1 ∧ Valid last := by
  induction xs generalizing s with
  | nil =>
    simp [visits] at budget
    cases s with | mk p l t n a =>
      cases p <;> cases n <;> cases a <;> simp_all [remaining,Valid]
  | cons x rest ih =>
    cases x with
    | idle => exact ih s ok budget
    | helper =>
      have v := help_consumes_one s ok
      apply ih _ v.2
      simp [visits] at budget ⊢
      omega
    | other t op =>
      by_cases same : t = k
      · subst t
        simpa [runTurn,act] using ih _ (valid_step ok op)
          (Nat.le_trans (ordinary_never_increases s op) budget)
      · simpa [runTurn,act,same] using ih s ok budget

/-- One due timer handler executes a finite repair epilogue independently
    of the original actor. Model arbitrary other work before each fresh
    inspection; no particular actor has to win a CAS against the others. -/
theorem timer_repairs_claim (k : Ticket) (a : Alarm) (batch : Drain now heap fired)
    (target : a.who = ⟨k.wait,k.node⟩) (present : a ∈ heap) (ripe : due now a)
    (before between afterLink : List Turn) :
    let trace := before ++ [.helper] ++ between ++ [.helper] ++ afterLink ++ [.helper]
    let last : Slot := if a ∈ fired ∧ a.who = ⟨k.wait,k.node⟩ then trace.foldl (runTurn k) {} else ({} : Slot)
    last.ack = true ∧ last.links = 1 := by
  dsimp only
  have fires : a ∈ fired ∧ a.who = ⟨k.wait,k.node⟩ := ⟨(due_payload_runs batch present ripe).1,target⟩
  simp only [fires]
  have done := independent_completion k
    (before ++ [.helper] ++ between ++ [.helper] ++ afterLink ++ [.helper]) {}
    (by simp [Valid]) (by simp [visits,remaining,List.filter_append]; omega)
  exact ⟨done.1,done.2.1⟩

theorem no_service_no_progress (k : Ticket) (n : Nat) :
    (List.replicate n Turn.idle).foldl (runTurn k) ({} : Slot) = {} := by
  induction n with
  | zero => rfl
  | succ n ih => simpa [List.replicate_succ,runTurn] using ih

/-- A capable helper has issued the worker parker operation. Apply the existing
    fan-out FIFO service law to a real retained seal; 17 contributes no turn. -/
theorem home_services_after_help (d : CowSealDiscovery.Root) (im : SealedCowOutbox.Image)
    (same : im.key.scope = d.scope) (fresh : d.position im.key.producer = none)
    (k : Ticket) (xs : List Turn) (enough : 3 ≤ visits xs)
    (matching : k.wait.scope = d.scope)
    (notYetTaken : (xs.foldl (runTurn k) {}).takes = 0)
    (workerOrder : FiberChannelDekkerCrossSchedNursery.ScOrder)
    (tick : Nat) (ahead : List Nat) (work : Nat → Nat) (arrivals : Nat → List Nat) :
    let last := xs.foldl (runTurn k) {}
    let r : CowSealDiscovery.Reader := ⟨CowSealDiscovery.publish d im,d.log.size⟩
    let q : PoolAdmissionWake.Ready CowSealDiscovery.Reader :=
      ⟨PoolAdmissionWake.phase tick,ahead,[],false,r⟩
    let awake := FiberChannelDekkerCrossSchedNursery.parkerDekkerOutcome workerOrder
    let endState := if last.ack && (k.wait.scope == d.scope) && (last.takes == 0) && (awake.1 || awake.2) then
        (PoolAdmissionWake.schedule work arrivals (PoolAdmissionWake.distance q)).foldl
          (PoolAdmissionWake.onCarrier CowSealDiscovery.advance) q else q
    last.links = 1 ∧ endState.ran = true ∧ endState.engine.cursor = r.cursor+1 := by
  dsimp only
  have done := independent_completion k xs {} (by simp [Valid]) enough
  have awake : ((FiberChannelDekkerCrossSchedNursery.parkerDekkerOutcome workerOrder).1 ||
      (FiberChannelDekkerCrossSchedNursery.parkerDekkerOutcome workerOrder).2) = true :=
    Bool.or_eq_true_iff.mpr (FiberChannelDekkerCrossSchedNursery.parker_dekker_seq_cst_no_missed_work _)
  simp only [done.1,matching,notYetTaken,beq_self_eq_true,awake,Bool.and_self,↓reduceIte]
  have ran := CowSealDiscovery.linked_visit_runs
    (s := ⟨PoolAdmissionWake.phase tick,ahead,[],false,⟨CowSealDiscovery.publish d im,d.log.size⟩⟩)
    rfl work arrivals
  refine ⟨done.2.1,ran.1,?_⟩
  rw [ran.2]
  have lt := (Array.getElem?_eq_some_iff.mp (CowSealDiscovery.publishes_before_exit same fresh).2).1
  simp [CowSealDiscovery.advance,lt]

/-- Concrete consumer of the wake. The home takes the exact linked slot at
    its protected boundary. The producer has no execution step in this trace. -/
private def helpedHome (t : Ticket) : Bool :=
  let s := ([.helper,.helper,.helper] : List Turn).foldl (runTurn t) {}
  let q : PoolAdmissionWake.Ready Slot := ⟨PoolAdmissionWake.phase 31,[],[],false,s⟩
  let h := PoolAdmissionWake.boundary (fun cell => act t t cell .take) [] q
  h.ran && h.engine.ack && h.engine.links == 1 && h.engine.takes == 1

def paused42WithEvidence (rowArrived : Bool)
    (homeService : Ticket → Nat → CowSealDiscovery.Root → Bool → Bool) : Option Bool := do
  let k : CowDispatchJoin.Scope := ⟨7,⟨1,2,3,4,5,6,7⟩,9,5⟩
  let ticket := fun i => (⟨⟨k,2,3,7+i⟩,1007+i,i⟩ : Ticket)
  let op : CowDispatchJoin.CopyOp := ⟨⟨31,1,0⟩,⟨31,1,1⟩⟩
  let parent : SealedCowOutbox.Image := ⟨⟨k,[0],7⟩,#[op]⟩
  let leaf : SealedCowOutbox.Image := ⟨⟨k,[0,0],9⟩,#[]⟩
  let d := CowSealDiscovery.publish (CowSealDiscovery.empty k) parent
  guard (homeService (ticket 0) 0 d false)
  let im ← (CowSealDiscovery.observations ⟨d,0⟩ [.visit]).head?
  let grant ← SealedCowOutbox.readAt im (SealedCowOutbox.header im) 0 0
  let e := CowSealDiscovery.publish d leaf
  guard (homeService (ticket 1) d.log.size e false)
  let child ← (CowSealDiscovery.observations ⟨e,1⟩ [.visit]).head?
  guard (child.key.producer == 0 :: im.key.producer)
  guard (homeService (ticket 2) e.log.size e rowArrived && rowArrived)
  DescendantCowJoin.recoveredGrandchild im.slots.size grant child.slots.size

def paused42 (rowArrived : Bool) (homeService : Ticket → Bool := helpedHome) : Option Bool :=
  paused42WithEvidence rowArrived (fun t _ _ _ => homeService t)

set_option maxRecDepth 8192 in
set_option maxHeartbeats 2000000 in
theorem paused_17_submits_after_row_31 :
    paused42 false = none ∧ paused42 true = some true := by constructor <;> cbv

end Kontinuum.CowWakeHelp
