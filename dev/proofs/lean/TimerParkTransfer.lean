-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import TimeoutHomeTakeover
import Srfi226LockFreeOneShotRefinement
import Srfi230AtomicPairCasAndOrderRefinement

namespace Kontinuum.TimerParkTransfer
open FiberUnifiedWaiterKernel (Est parkStep claimStep timeoutStep)
open CowWakeHelp (Ticket Slot Valid)
open TimeoutHomeTakeover (Turn)
open Srfi230AtomicPairCasAndOrder (PairCell pairCas)

/-- With only the old public waiter and post-switch receipt, even an
    observer who knows park won cannot distinguish these two pauses. -/
inductive OldPC | beforeSwitch | inScheduler deriving DecidableEq
def legacyView (_ : OldPC) : Est × Bool := (.timedOut,false)
theorem no_legacy_decision (canTake : Est × Bool → Bool) :
    ¬ (canTake (legacyView .beforeSwitch) = false ∧ canTake (legacyView .inScheduler) = true) := by
  simp [legacyView]

/-- A protected activation keeps the origin of timeout IN the waiter
    transition. Its address names the retained payload; tag is a fresh
    ordinal for that exact scoped ticket. Terminal records are monotone. -/
inductive Word | arming | parked | normalPark | normalEarly | timeoutEarly | timeoutPark
  deriving DecidableEq
def code : Word → Nat
  | .arming => 0 | .parked => 1 | .normalPark => 2 | .normalEarly => 3
  | .timeoutEarly => 4 | .timeoutPark => 5
def project : Word → Est
  | .arming => .arming | .parked => .parked | .normalPark => .woken
  | .normalEarly => .earlyWoken | .timeoutEarly | .timeoutPark => .timedOut
inductive Op | park | timeout | normal deriving DecidableEq
def advance : Word → Op → Word
  | .arming,.park => .parked
  | .arming,.timeout => .timeoutEarly | .parked,.timeout => .timeoutPark
  | .arming,.normal => .normalEarly | .parked,.normal => .normalPark
  | w,_ => w
theorem c102_projection (w : Word) :
    project (advance w .park) = (parkStep (project w)).1 ∧
    project (advance w .normal) = (claimStep (project w)).1 ∧
    project (advance w .timeout) = (timeoutStep (project w)).1 ∧
    ((advance w .timeout = .timeoutPark ∧ w ≠ .timeoutPark) ↔
      (timeoutStep (project w)).2 = true) := by cases w <;> decide

/-- The graph enumerates every normal and exceptional successor of the
    successful park edge. A native lowering must cover indirect edges,
    unwinding, cancellation and outstanding writes/pins as well. -/
inductive Tail
  | switchAway | advisory | resumeOld | touchKV | recycleFk | afterThunk | unknown
  | branch (left right : Tail)
  deriving DecidableEq
def clean : Tail → Bool
  | .switchAway | .advisory => true
  | .branch l r => clean l && clean r
  | _ => false
def oldEffect : Tail → List Bool → Bool
  | .branch l r, b :: bs => if b then oldEffect l bs else oldEffect r bs
  | .branch l _, [] => oldEffect l []
  | .switchAway,_ | .advisory,_ => false
  | _,_ => true
theorem late_tail_cannot_touch (t : Tail) (h : clean t = true) (choices : List Bool) :
    oldEffect t choices = false := by
  induction t generalizing choices <;> try (simp_all [clean,oldEffect]; done)
  case branch l r il ir =>
    obtain ⟨hl,hr⟩ := Bool.and_eq_true_iff.mp h
    cases choices with
    | nil => exact il hl []
    | cons b bs => cases b <;> simp_all [oldEffect]

structure Capture where
  rooted : Bool
  frame : Srfi226LockFreeOneShot.PromptFrame
  privateOneShot : Bool
  operandsDrained : Bool
  tail : Tail
def prepared (p : Capture) := p.rooted && p.frame.frozen && p.privateOneShot &&
  p.operandsDrained && clean p.tail
theorem prepared_safe (p : Capture) (h : prepared p = true) (d t : Nat) (path : List Bool) :
    Srfi226LockFreeOneShot.canReclaimInPlace p.frame d t = false ∧ oldEffect p.tail path = false := by
  simp only [prepared,Bool.and_eq_true_iff] at h
  exact ⟨by simp [Srfi226LockFreeOneShot.canReclaimInPlace,h.1.1.1.2],late_tail_cannot_touch _ h.2 _⟩

/-- One compare publishes both the new phase and the origin evidence.
    Reports and switches are separate local steps and never write this cell. -/
def attempt (cell : PairCell) (tag : Nat) (seen : Word) (op : Op) (p : Capture) :=
  if advance seen op = seen ∨ (op = .park ∧ prepared p = false) then cell
  else (pairCas cell tag (code seen) tag (code (advance seen op))).1
theorem exact_transfer (p : Capture) (h : prepared p = true) (tag alloc : Nat) (shade : Bool) :
    let first := attempt ⟨tag,0,alloc,shade⟩ tag .arming .park p
    let timed := attempt first tag .parked .timeout p
    first.cdr = 1 ∧ timed.cdr = 5 ∧
    attempt timed tag .arming .park p = timed ∧ attempt timed tag .parked .timeout p = timed := by
  simp [attempt,advance,code,pairCas,h]
theorem no_unsafe_transfer (p : Capture) (h : prepared p = false) (cell : PairCell) (tag : Nat) :
    attempt cell tag .arming .park p = cell := by simp [attempt,h]
theorem stale_attempt (p : Capture) (cell : PairCell) (tag : Nat) (seen : Word) (op : Op)
    (stale : cell.car ≠ tag) : attempt cell tag seen op p = cell := by
  unfold attempt
  split
  · rfl
  · exact (Srfi230AtomicPairCasAndOrder.pair_cas_mismatch_zero_alloc _ _ _ _ _ stale).2.1

def witness (k : Ticket) (w : Word) : Option Ticket :=
  if w = .timeoutPark then some k else none
def home (k sample : Ticket) (w : Word) (s : Slot) (turn : Turn) :=
  TimeoutHomeTakeover.dispatch k sample (witness k w) (project w) s turn
theorem no_independent_resume_on_early (k sample : Ticket) (s : Slot) (e : Turn) :
    home k sample .timeoutEarly s e = s := by
  exact TimeoutHomeTakeover.no_touch_without_custody _ _ _ _ _ _ (Or.inr (Or.inl (by simp [witness])))

/-- The only services counted below are independent home visits. This
    composes the tagged waiter with the same physical ready and take slots,
    whether the carrier has switched or reported, or takes no further step. -/
theorem home_after_commit (k : Ticket) (turns : List Turn) (two : 2 ≤ turns.count .visit) :
    let last := turns.foldl (home k k .timeoutPark) ({} : Slot)
    last.phase = .taken ∧ last.links = 1 ∧ last.takes = 1 := by
  have eq : home k k .timeoutPark = TimeoutHomeTakeover.service := by
    funext s t
    exact TimeoutHomeTakeover.guarded_step k s t
  rw [eq]
  exact TimeoutHomeTakeover.visits_finish _ _ (by simp [Valid]) two

/-- Acquire the authoritative pair at the registered slot. Project the
    read, including the ordinal, without looking at carrier-local state. -/
def homeAt (k sample : Ticket) (cell : PairCell) (s : Slot) (turn : Turn) :=
  if cell.car = k.ordinal ∧ cell.cdr = code .timeoutPark then home k sample .timeoutPark s turn else s

theorem switched_before_report (p : Capture) (good : prepared p = true) (k : Ticket)
    (allocs : Nat) (shaded : Bool) (turns : List Turn) (two : 2 ≤ turns.count .visit) :
    let parked := attempt ⟨k.ordinal,0,allocs,shaded⟩ k.ordinal .arming .park p
    let staleTimer := attempt parked k.ordinal .arming .timeout p
    let won := attempt staleTimer k.ordinal .parked .timeout p
    let afterLatePark := attempt won k.ordinal .arming .park p
    let final := turns.foldl (homeAt k k afterLatePark) ({} : Slot)
    staleTimer = parked ∧ afterLatePark = won ∧ final.links = 1 ∧ final.takes = 1 := by
  have result := home_after_commit k turns two
  have consume (n : Nat) : homeAt k k ⟨k.ordinal,5,n,true⟩ = home k k .timeoutPark := by
    funext s t
    simp [homeAt,code]
  simpa [attempt,advance,code,pairCas,good,consume] using And.intro result.2.1 result.2.2

/-- Taking authorizes the home carrier to invoke the private SRFI-226
    one-shot. Even a duplicate invocation cannot win after that consume. -/
theorem invoke_after_take :
    let live : Srfi226LockFreeOneShot.CellState := ⟨.live,0,false⟩
    let first := Srfi226LockFreeOneShot.stepInvoke live
    first.2 = true ∧ first.1.invokeWins = 1 ∧
      (Srfi226LockFreeOneShot.stepInvoke first.1).2 = false ∧
      (Srfi226LockFreeOneShot.stepPromote first.1).2 = false := by
  exact ⟨rfl,rfl,(Srfi226LockFreeOneShot.consumed_is_absorbing _ rfl).1,
    (Srfi226LockFreeOneShot.consumed_is_absorbing _ rfl).2.1⟩

end Kontinuum.TimerParkTransfer
