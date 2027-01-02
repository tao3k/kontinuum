-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import OrgFrontierRegistration
import FiberUnifiedWaiterKernelRefinement
import GerbilFiberBridgeRefinement

namespace Kontinuum.TimerKvFirstRead
open OrgFrontierRegistration
open FiberUnifiedWaiterKernel (Est timeoutStep parkStep)
open GerbilFiberBridgeRefinement (BridgeState bridgeTaskToComp)

/-- One pool-local reservation precedes exposure of this timer handle.
    Ticket identity is immutable until the first-read join is discharged. -/
structure Ticket where
  scope : Nat
  branch : Nat
  incarnation : Nat
  waitGeneration : Nat
  deriving DecidableEq

inductive Authority where
  | quiet | reserved | published
  deriving DecidableEq

structure Fence where
  serial : Nat
  phase : Authority
  ticket : Option Ticket

def reserve (old : Fence) (key : Ticket) : Fence :=
  if old.phase = .quiet then ⟨old.serial+1,.reserved,some key⟩ else old

def arm (current : Fence) (key : Ticket) : Option Ticket :=
  if current.phase = .reserved ∧ current.ticket = some key then some key else none

def publish (current : Fence) (key : Ticket) (waiter : Est) : Fence :=
  if current.phase = .reserved ∧ current.ticket = some key ∧ waiter = .timedOut then
    ⟨current.serial+1,.published,some key⟩ else current

def rootFor (base : Root) (key : Ticket) (a : Authority) : Root :=
  match a with
  | .published => activate base base ⟨key.waitGeneration,(key.branch,[.readKV])⟩
  | _ => base

/-- Even P=P does not validate a pair during the pre-registered wait.
    A genuine supersession/reuse requires a new cut and ticket. -/
def placeOld (c liveCut : Cut) (b : Built c.paths) (sampledSerial : Nat) (live : Fence) :=
  if live.phase = .quiet ∧ live.serial = sampledSerial then place c liveCut b else none

theorem pending_invalidates_pair (c : Cut) (b : Built c.paths) (key : Ticket) (n : Nat) :
    let original : Fence := ⟨n,.quiet,none⟩
    let pending := reserve original key
    arm original key = none ∧ arm pending key = some key ∧
    rootFor c.paths key pending.phase = c.paths ∧ placeOld c c b n pending = none ∧
    placeOld c {c with paths := rootFor c.paths key .published} b n (publish pending key .timedOut) = none := by
  simp [arm,reserve,publish,placeOld,rootFor]

theorem publication_requires_winning_ticket (f : Fence) (k : Ticket) (w : Est)
    (mismatch : f.ticket ≠ some k ∨ w ≠ .timedOut) : publish f k w = f := by
  rcases mismatch with h | h <;> simp [publish,h]

inductive Delivery where
  | onPark | wakeHome | post | settled
  deriving DecidableEq

/-- Project the actual C102 timeout CAS. A true return owes the parked fk
    its payload and home wake. A false return on ARMING owes a self-return;
    false on an already terminal entry creates no new obligation. -/
def winTimeout (est : Est) : Option Delivery :=
  if FiberUnifiedWaiterKernel.isTerminal est then none else
    let (next,wakeFk) := timeoutStep est
    if next = .timedOut then some (if wakeFk then .wakeHome else .onPark) else none

theorem phased_winner (other : Est) (terminal : FiberUnifiedWaiterKernel.isTerminal other = true) :
    winTimeout .arming = some .onPark ∧
    (parkStep (timeoutStep .arming).1).2 = .timedOut ∧
    winTimeout (parkStep .arming).1 = some .wakeHome ∧
    timeoutStep other = (other,false) ∧ winTimeout other = none := by
  exact ⟨rfl,rfl,rfl,FiberUnifiedWaiterKernel.terminal_blocks_timeout other terminal,
    by simp [winTimeout,terminal]⟩

/-- This successful task carries Timeout(key). Both early and parked wakes
    enter the same actor control handler before any numerical continuation. -/
private def timeoutTask : BridgeState :=
  {GerbilFiberBridgeRefinement.initState with taskState := .ok}
private def posted := bridgeTaskToComp timeoutTask

theorem completion_sticky :
    posted.compState = .ok ∧ posted.bridgeDeliveries = 1 ∧
    (bridgeTaskToComp posted).compState = .ok ∧ (bridgeTaskToComp posted).bridgeDeliveries = 1 :=
  ⟨rfl,rfl,rfl,rfl⟩

inductive Admission where
  | reserved | published | leased | spent
  deriving DecidableEq
structure Work where
  delivery : Delivery
  admission : Admission
  deriving DecidableEq
inductive Service where
  | parkReturn | homeReturn | post | publish | bindLease | read | idle
  deriving DecidableEq

/-- Returning the timeout and granting a lease can happen in either order.
    The retained waiter and per-ticket Completion are held across eviction.
    Re-reading the sticky inputs at service time needs no second edge. -/
def advance (s : Work) (e : Service) : Work :=
  match e with
  | .parkReturn => if s.delivery = .onPark && (parkStep .timedOut).2 = .timedOut
      then {s with delivery := .post} else s
  | .homeReturn => if s.delivery = .wakeHome then {s with delivery := .post} else s
  | .post => if s.delivery = .post && posted.compState = .ok
      then {s with delivery := .settled} else s
  | .publish => if s.admission = .reserved then {s with admission := .published} else s
  | .bindLease => if s.admission = .published then {s with admission := .leased} else s
  | .read => if s.delivery = .settled && s.admission = .leased
      then {s with admission := .spent} else s
  | .idle => s

structure Lease where
  key : Ticket
  paths : Root
  pageGeneration : Nat

/-- The recurrent-state owner admits the first actual bind/read/submit.
    Issuer scope and page generation stand for the governed KV binding.
    A stale message or physically evicted allocation cannot spend the wake. -/
def touch (s : Work) (base live : Root) (key request : Ticket) (lease : Lease)
    (resident : Option Nat) : Option Work :=
  if s.delivery = .settled ∧ s.admission = .leased ∧ request = key ∧ lease.key = key ∧
      live = rootFor base key .published ∧ lease.paths = live ∧ resident = some lease.pageGeneration
  then some (advance s .read) else none

theorem accepted_read (s : Work) (base live : Root) (key request : Ticket)
    (lease : Lease) (resident : Option Nat) (out : Work)
    (ok : touch s base live key request lease resident = some out) :
    s.delivery = .settled ∧ s.admission = .leased ∧ request = key ∧ lease.key = key ∧
    live = rootFor base key .published ∧ lease.paths = live ∧ resident = some lease.pageGeneration ∧
    out.admission = .spent ∧ touch out base live key request lease resident = none := by
  unfold touch at ok
  split at ok
  next h =>
    obtain ⟨d,a,k,l,r,p,g⟩ := h
    simp [advance,d,a] at ok
    subst out
    exact ⟨d,a,k,l,r,p,g,rfl,by simp [touch]⟩
  next => contradiction

private def depth : Root → Nat
  | .install .. => 0
  | .append p .. | .replace p .. => depth p + 1

theorem fire_to_publication_gap (s : Work) (base : Root) (key request : Ticket)
    (lease : Lease) (resident : Option Nat) : touch s base base key request lease resident = none := by
  have distinct : base ≠ rootFor base key .published := by
    intro eq
    have impossible := congrArg depth eq
    simp [depth,rootFor,activate] at impossible
  simp [touch,distinct]

theorem ready_read_refines_service (base : Root) (key : Ticket) (gen : Nat) :
    let q := rootFor base key .published
    let s : Work := ⟨.settled,.leased⟩
    touch s base q key key ⟨key,q,gen⟩ (some gen) = some (advance s .read) := by simp [touch]

def rank (s : Work) :=
  (match s.delivery with | .onPark | .wakeHome => 2 | .post => 1 | .settled => 0) +
  (match s.admission with | .reserved => 3 | .published => 2 | .leased => 1 | .spent => 0)
def needed (s : Work) : Service :=
  match s.delivery, s.admission with
  | .onPark,_ => .parkReturn | .wakeHome,_ => .homeReturn | .post,_ => .post
  | .settled,.reserved => .publish | .settled,.published => .bindLease
  | .settled,.leased => .read | .settled,.spent => .idle

private theorem unchanged_or_less (s : Work) (e : Service) :
    advance s e = s ∨ rank (advance s e) < rank s := by
  obtain ⟨d,a⟩ := s; cases d <;> cases a <;> cases e <;> decide
private theorem next_changes (s : Work) (waiting : s.admission ≠ .spent) :
    advance s (needed s) ≠ s := by
  obtain ⟨d,a⟩ := s; cases d <;> cases a <;> (first | contradiction | decide)

/-- Weak fairness is per enabled service, including carrier dispatch, owner
    publication and usable backing/lease. No fixed time bound follows.
    All claims concern one live ticket in a stable, uncancelled generation. -/
theorem eventually_first_read (states : Nat → Work) (events : Nat → Service)
    (step : ∀ i, states (i+1) = advance (states i) (events i))
    (fair : ∀ t e, (∀ j, t ≤ j → advance (states j) e ≠ states j) → ∃ j, t ≤ j ∧ events j=e)
    (start : Nat) : ∃ j, start ≤ j ∧ (states j).admission = .spent := by
  generalize bound : rank (states start) = n
  induction n using Nat.strongRecOn generalizing start with
  | ind n ih =>
    by_cases done : (states start).admission = .spent
    · exact ⟨start,Nat.le_refl _,done⟩
    have lower : ∃ d, rank (states (start+d)) < n := by
      apply Classical.byContradiction
      intro no
      have fixed : ∀ d, states (start+d) = states start := by
        intro d; induction d with
        | zero => rfl
        | succ d prev =>
          rw [Nat.add_succ,step,prev]
          rcases unchanged_or_less (states start) (events (start+d)) with same | less
          · exact same
          · exact False.elim (no ⟨d+1,by rw [Nat.add_succ,step,prev,←bound]; exact less⟩)
      have tail : ∀ j, start ≤ j → states j = states start := by
        intro j ge; obtain ⟨d,rfl⟩ := Nat.exists_eq_add_of_le ge; exact fixed d
      obtain ⟨j,ge,turn⟩ := fair start (needed (states start))
        (fun j h => by rw [tail j h]; exact next_changes _ done)
      have eq := step j
      rw [tail (j+1) (by omega),tail j ge,turn] at eq
      exact next_changes _ done eq.symm
    obtain ⟨d,less⟩ := lower
    obtain ⟨j,ge,spent⟩ := ih _ less (start+d) rfl
    exact ⟨j,by omega,spent⟩

private def stalled (_ : Nat) : Work := ⟨.wakeHome,.leased⟩
theorem stalled_home :
    (∀ n, stalled (n+1) = advance (stalled n) .idle) ∧
    (∀ n, (stalled n).delivery = .wakeHome ∧ (stalled n).admission ≠ .spent) :=
  ⟨fun _ => rfl,fun _ => ⟨rfl,by change Admission.leased ≠ .spent; decide⟩⟩

end Kontinuum.TimerKvFirstRead
