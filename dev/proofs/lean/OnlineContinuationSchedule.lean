-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ContinuationSchedule

namespace Kontinuum.OnlineContinuationSchedule
open ContinuationSchedule

/- A cancelled incarnation can leave several ordered submissions in the device
queue. Page IDs below denote distinct allocation generations. Completion times
are relative to the opening of the recovery window. -/
structure Ticket where
  holds : List Nat
  signalAt : Nat
  retireCost : Nat
  deriving Repr

structure Retirement where
  pages : List Nat
  atTick : Nat
  deriving Repr

def fifo (previous : Nat) : List Ticket → List Retirement
  | [] => []
  | t :: rest =>
    let atTick := max previous t.signalAt + t.retireCost
    ⟨t.holds, atTick⟩ :: fifo atTick rest

def lastHold (page : Nat) : List Retirement → Nat
  | [] => 0
  | e :: rest => max (if page ∈ e.pages then e.atTick else 0) (lastHold page rest)

theorem still_pinned (page now : Nat) (events : List Retirement) :
    now < lastHold page events ↔ ∃ e ∈ events, page ∈ e.pages ∧ now < e.atTick := by
  induction events with
  | nil => simp [lastHold]
  | cons e rest ih =>
    by_cases h : page ∈ e.pages
    · simp [lastHold, h, ← ih]
      omega
    · simp [lastHold, h, ih]

/-- A width needing five pages under a six-page budget can issue as soon
as at least one of the two distinct orphan pages is free. -/
def distinctPins (u v now : Nat) (events : List Retirement) : Nat :=
  (if events.any (fun e => u ∈ e.pages && now < e.atTick) then 1 else 0) +
  (if u ≠ v && events.any (fun e => v ∈ e.pages && now < e.atTick) then 1 else 0)

theorem earliest_admission (u v now : Nat) (h : u ≠ v) (events : List Retirement) :
    distinctPins u v now events ≤ 1 ↔ min (lastHold u events) (lastHold v events) ≤ now := by
  simp [distinctPins, h, List.any_eq_true, ← still_pinned]
  split <;> split <;> omega

def admissionTick (queue : List Ticket) : Nat :=
  let ends := fifo 0 queue
  min (lastHold 8 ends) (lastHold 9 ends)

theorem same_count_different_wait :
    admissionTick [⟨[8],2,0⟩,⟨[9],7,0⟩] = 2 ∧
    admissionTick [⟨[8],2,0⟩,⟨[8,9],7,0⟩] = 7 ∧
    admissionTick [⟨[8],7,0⟩,⟨[9],1,0⟩] = 7 := by decide

/-- Costs of the actions used in the game are the feasible actions of the
previous model. Cold costs are charged once per trace. -/
theorem price_bridge :
    let p := exampleProfile 6
    entry p .replay = 10 ∧ entry p .keep = 19 ∧
    fixed p .replay (siblings 0) .serial = some 30 ∧
    fixed p .keep (siblings 0) .paired = some 26 ∧
    fixed p .keep (siblings 2) .serial = some 31 ∧
    fixed p .keep (siblings 2) .paired = none ∧
    (∀ pins ∈ [0,1,2], admitted p .replay (siblings pins) .serial = decide (pins ≤ 1) ∧
      admitted p .keep (siblings pins) .paired = decide (pins ≤ 1) ∧
      admitted p .keep (siblings pins) .serial = true ∧
      admitted p .replay (siblings pins) .paired = false) := by
  dsimp only
  refine ⟨rfl,rfl,rfl,rfl,rfl,rfl,?_⟩
  intro n hn
  simp at hn
  rcases hn with rfl | rfl | rfl <;> decide

inductive Demand | clean | freePair | pinnedPair (admission : Nat) deriving Repr, DecidableEq

/-- The cold decision has no demand observation. When a pair arrives, the
controller may see admissibility and elapsed time. 'stop t' chooses serial
service on a still-blocked observation at time t. An actionable release wins
a tie with the decision at the same tick. -/
structure Policy where
  layout : Layout
  stop : Nat → Bool

def extra (gap : Nat) (stop : Nat → Bool) (elapsed : Nat) : Nat → Nat
  | 0 => 0
  | d+1 => if stop elapsed then gap else 1 + extra gap stop (elapsed+1) d

def time (p : Policy) : Demand → Nat
  | .clean => if p.layout == .keep then 19 else 10
  | .freePair => if p.layout == .keep then 26 else 30
  | .pinnedPair d => if p.layout == .keep then 26 + extra 5 p.stop 0 d else 30+d

def oracle : Demand → Nat
  | .clean => 10
  | .freePair => 26
  | .pinnedPair d => 26 + min 5 d

theorem wait_until_open (g t d : Nat) : extra g (fun _ => false) t d = d := by
  induction d generalizing t with
  | zero => rfl
  | succ d ih => simp [extra, ih, Nat.add_comm]

theorem dispatch_now (g t d : Nat) : extra g (fun _ => true) t d = if d=0 then 0 else g := by
  cases d <;> simp [extra]

/-- Before admission, a deterministic controller with these observations
has a unique pending history. Truncate its first fallback at the horizon. -/
def deadline (s : Nat → Bool) (t : Nat) : Nat → Nat
  | 0 => 0
  | n+1 => if s t then 0 else deadline s (t+1) n + 1

theorem deadline_normal_form (g : Nat) (s : Nat → Bool) (h t d : Nat) (inRange : d ≤ h) :
    extra g s t d = if d ≤ deadline s t h then d else deadline s t h + g := by
  induction h generalizing t d with
  | zero =>
    have : d = 0 := by omega
    subst d; simp [extra,deadline]
  | succ h ih =>
    cases d with
    | zero => simp [extra]
    | succ d =>
      have sub := ih (t+1) d (by omega)
      cases action : s t <;> simp [extra,deadline,action,sub] <;> split <;> omega

theorem oracle_lower (g d t : Nat) (stop : Nat → Bool) :
    min g d ≤ extra g stop t d := by
  induction d generalizing t with
  | zero => simp [extra]
  | succ d ih =>
    simp only [extra]
    split <;> have := ih (t+1) <;> omega

theorem oracle_exact (demand : Demand) :
    (∀ p, oracle demand ≤ time p demand) ∧ ∃ p, time p demand = oracle demand := by
  cases demand with
  | clean =>
    exact ⟨fun ⟨l,s⟩ => by cases l <;> simp [time,oracle], ⟨⟨.replay,fun _ => true⟩,rfl⟩⟩
  | freePair =>
    exact ⟨fun ⟨l,s⟩ => by cases l <;> simp [time,oracle], ⟨⟨.keep,fun _ => true⟩,rfl⟩⟩
  | pinnedPair d =>
    constructor
    · intro ⟨l,s⟩
      cases l
      · change 26 + min 5 d ≤ 30+d; omega
      · exact Nat.add_le_add_left (oracle_lower 5 d 0 s) 26
    · by_cases soon : d ≤ 5
      · exact ⟨⟨.keep,fun _ => false⟩,by simp [time,oracle, wait_until_open, Nat.min_eq_right soon]⟩
      · exact ⟨⟨.keep,fun _ => true⟩,by simp [time,oracle, dispatch_now, show d ≠ 0 by omega,
                                               Nat.min_eq_left (by omega : 5 ≤ d)]⟩

/-- Both choices share an earliest possible device start b. A ready job
may defer binding its width until b. Any old work on the same execution
lane must be accounted for here, as well as the separate page-admission d. -/
theorem service_and_admission (b d : Nat) :
    min (b+31) (max b d + 26) = b + oracle (.pinnedPair (d-b)) ∧
    (max b d + 26 < b+31 ↔ d < b+5) := by
  simp only [oracle]
  omega

def within (bound : Nat) : Demand → Prop
  | .pinnedPair d => d ≤ bound
  | _ => True

def Guarantees (p : Policy) (bound regret : Nat) : Prop :=
  ∀ w, within bound w → time p w ≤ oracle w + regret

def replayPolicy : Policy := ⟨.replay, fun _ => true⟩
def keepPolicy : Policy := ⟨.keep, fun _ => true⟩

theorem replay_guarantee (s : Nat → Bool) (bound r : Nat) :
    Guarantees ⟨.replay,s⟩ bound r ↔ max 4 (bound-1) ≤ r := by
  constructor
  · intro ok
    have free := ok .freePair trivial
    have late := ok (.pinnedPair bound) (Nat.le_refl _)
    change 30 ≤ 26+r at free
    change 30+bound ≤ 26+min 5 bound+r at late
    omega
  · intro h w hw
    cases w with
    | clean => change 10 ≤ 10+r; omega
    | freePair => change 30 ≤ 26+r; omega
    | pinnedPair d =>
      change d ≤ bound at hw
      change 30+d ≤ 26+min 5 d+r
      omega

theorem keep_guarantee (bound r : Nat) : Guarantees keepPolicy bound r ↔ 9 ≤ r := by
  constructor
  · intro ok
    have h := ok .clean trivial
    change 19 ≤ 10+r at h
    omega
  · intro h w _
    cases w with
    | clean => change 19 ≤ 10+r; omega
    | freePair => change 26 ≤ 26+r; omega
    | pinnedPair d =>
      simp [keepPolicy,time,oracle,dispatch_now]; split <;> omega

/-- Exact deterministic minimax additive regret across every causal stop
rule, including rules that poll repeatedly. The comparator sees the trace. -/
theorem minimax (bound r : Nat) :
    (∃ p, Guarantees p bound r) ↔ min 9 (max 4 (bound-1)) ≤ r := by
  constructor
  · rintro ⟨⟨l,s⟩,h⟩
    cases l
    · have := (replay_guarantee s bound r).mp h; omega
    · have clean := h .clean trivial
      change 19 ≤ 10+r at clean; omega
  · intro h
    by_cases low : max 4 (bound-1) ≤ r
    · exact ⟨replayPolicy,(replay_guarantee _ _ _).mpr low⟩
    · exact ⟨keepPolicy,(keep_guarantee ..).mpr (by omega)⟩

theorem unbounded_choice (p : Policy) (r : Nat) (h : ∀ b, Guarantees p b r) :
    p.layout = .keep ∧ 9 ≤ r := by
  obtain ⟨l,s⟩ := p
  cases l with
  | replay =>
    have := (replay_guarantee s (r+2) r).mp (h (r+2))
    omega
  | keep =>
    have clean := h 0 .clean trivial
    change 19 ≤ 10+r at clean
    exact ⟨rfl, by omega⟩

/-- Information before the common lane opens consists only of the clock
and page admission. No width commitment is required during that interval.
Elapsed decision time is measured from the lane opening. -/
def afterLane (b : Nat) (cost : Demand → Nat) : Demand → Nat
  | .pinnedPair d => b + cost (.pinnedPair (d-b))
  | w => cost w

theorem residual_horizon (p : Policy) (b bound r : Nat) :
    (∀ w, within bound w → afterLane b (time p) w ≤ afterLane b oracle w + r) ↔
      Guarantees p (bound-b) r := by
  constructor
  · intro h w hw
    cases w with
    | clean => exact h .clean trivial
    | freePair => exact h .freePair trivial
    | pinnedPair d =>
      change d ≤ bound-b at hw
      let actual := min b bound + d
      have can : actual ≤ bound := by dsimp [actual]; omega
      have gap : actual-b = d := by dsimp [actual]; omega
      have seen := h (.pinnedPair actual) can
      simp only [afterLane,gap] at seen
      omega
  · intro h w hw
    cases w with
    | clean => exact h .clean trivial
    | freePair => exact h .freePair trivial
    | pinnedPair d =>
      change d ≤ bound at hw
      have remaining : d-b ≤ bound-b := by omega
      have ok := h (.pinnedPair (d-b)) remaining
      simp only [afterLane]
      omega

theorem lane_minimax (b bound r : Nat) :
    (∃ p, ∀ w, within bound w → afterLane b (time p) w ≤ afterLane b oracle w + r) ↔
      min 9 (max 4 ((bound-b)-1)) ≤ r := by
  simpa only [residual_horizon] using minimax (bound-b) r

/-- h[d] is the number of pinned-pair requests becoming admissible at tick d.
The policy knows the histogram. On any request it observes only time and
whether admission is possible. Scores below are unnormalized weighted sums. -/
def weighted : List Nat → (Nat → Nat) → Nat
  | [], _ => 0
  | m :: tail, f => m * f 0 + weighted tail (fun d => f (d+1))

theorem constant_weight (h : List Nat) (x : Nat) : weighted h (fun _ => x) = h.sum*x := by
  induction h with
  | nil => simp [weighted]
  | cons _ _ ih => simp [weighted, ih, Nat.add_mul]

theorem one_tick (h : List Nat) (f : Nat → Nat) :
    weighted h (fun d => 1+f d) = h.sum + weighted h f := by
  induction h generalizing f with
  | nil => simp [weighted]
  | cons m tail ih =>
    simp only [weighted, List.sum_cons, Nat.mul_add, Nat.mul_one]
    rw [ih (fun d => f (d+1))]
    omega

def value (g : Nat) : List Nat → Nat
  | [] => 0
  | _ :: rest => min (g * rest.sum) (rest.sum + value g rest)

def decisions (g : Nat) : List Nat → Nat → Bool
  | [], _ => true
  | _ :: tail, 0 => decide (g * tail.sum ≤ tail.sum + value g tail)
  | _ :: tail, t+1 => decisions g tail t

theorem score_step (g m : Nat) (h : List Nat) (s : Nat → Bool) (t : Nat) :
    weighted (m::h) (extra g s t) =
    (if s t then g*h.sum else h.sum + weighted h (extra g s (t+1))) := by
  cases act : s t <;> simp [weighted, extra, act, constant_weight, one_tick, Nat.mul_comm]

theorem value_lower (g : Nat) (h : List Nat) (s : Nat → Bool) (t : Nat) :
    value g h ≤ weighted h (extra g s t) := by
  induction h generalizing t with
  | nil => simp [value, weighted]
  | cons m rest ih =>
    rw [score_step]
    simp only [value]
    cases s t <;> have := ih (t+1) <;> simp only [Bool.false_eq_true, ite_false, ite_true] <;> omega

private theorem shift_extra (g : Nat) (s : Nat → Bool) (t d : Nat) :
    extra g s (t+1) d = extra g (fun n => s (n+1)) t d := by
  induction d generalizing t with
  | zero => rfl
  | succ d ih => simp [extra, ih]

theorem value_attained (g : Nat) (h : List Nat) :
    weighted h (extra g (decisions g h) 0) = value g h := by
  induction h with
  | nil => rfl
  | cons m tail ih =>
    rw [score_step]
    have shift : extra g (decisions g (m::tail)) 1 = extra g (decisions g tail) 0 := by
      funext d
      exact shift_extra g (decisions g (m::tail)) 0 d
    rw [shift, ih]
    simp only [decisions, value, decide_eq_true_eq]
    split <;> omega

def blindReplay (clean free : Nat) (h : List Nat) : Nat :=
  10*clean + 30*free + 30*h.sum + weighted h id
def blindKeep (clean free : Nat) (h : List Nat) : Nat :=
  19*clean + 26*free + 26*h.sum + value 5 h

theorem keep_crossover (clean free : Nat) (h : List Nat) :
    blindKeep clean free h < blindReplay clean free h ↔
    9*clean + value 5 h < 4*(free+h.sum) + weighted h id := by
  unfold blindKeep blindReplay
  omega

private theorem offset_weight (h : List Nat) (offset : Nat) (f : Nat → Nat) :
    weighted h (fun d => offset + f d) = offset*h.sum + weighted h f := by
  induction h generalizing f with
  | nil => simp [weighted]
  | cons m rest ih =>
    simp only [weighted, List.sum_cons, Nat.mul_add]
    rw [ih (fun d => f (d+1)), Nat.mul_comm m offset]
    omega

def total (p : Policy) (clean free : Nat) (h : List Nat) : Nat :=
  clean*time p .clean + free*time p .freePair + weighted h (fun d => time p (.pinnedPair d))

theorem optimal_prior (clean free : Nat) (h : List Nat) :
    Fastest (fun n => ∃ p, total p clean free h = n)
      (some (min (blindReplay clean free h) (blindKeep clean free h))) := by
  have r (s : Nat → Bool) : total ⟨.replay,s⟩ clean free h = blindReplay clean free h := by
    unfold total blindReplay
    change clean*10 + free*30 + weighted h (fun d => 30 + id d) = _
    rw [offset_weight]; omega
  have k (s : Nat → Bool) : total ⟨.keep,s⟩ clean free h =
      19*clean + 26*free + 26*h.sum + weighted h (extra 5 s 0) := by
    unfold total
    change clean*19 + free*26 + weighted h (fun d => 26+extra 5 s 0 d) = _
    rw [offset_weight]; omega
  constructor
  · by_cases low : blindReplay clean free h ≤ blindKeep clean free h
    · exact ⟨replayPolicy,by rw [Nat.min_eq_left low]; exact r _⟩
    · refine ⟨⟨.keep,decisions 5 h⟩,?_⟩
      rw [Nat.min_eq_right (by omega), k, value_attained]; rfl
  · rintro t ⟨⟨l,stop⟩,rfl⟩
    cases l with
    | replay => rw [r]; exact Nat.min_le_left ..
    | keep =>
      rw [k]
      apply Nat.le_trans (Nat.min_le_right ..)
      exact Nat.add_le_add_left (value_lower 5 h stop 0) _

/-- Observing a tag at the blocked window partitions a prior into two
histograms. A scheduler may either exploit the tag or ignore it. -/
def blend : List Nat → List Nat → List Nat
  | [], y => y
  | x, [] => x
  | a::as', b::bs => (a+b) :: blend as' bs

theorem weighted_blend (a b : List Nat) (f : Nat → Nat) :
    weighted (blend a b) f = weighted a f + weighted b f := by
  induction a generalizing b f with
  | nil => simp [blend,weighted]
  | cons x xs ih =>
    cases b with
    | nil => simp [blend,weighted]
    | cons y ys =>
      simp only [blend, weighted, Nat.add_mul]
      rw [ih]; omega

theorem information_bound (g : Nat) (a b : List Nat) :
    value g a + value g b ≤ value g (blend a b) := by
  let s := decisions g (blend a b)
  have ha := value_lower g a s 0
  have hb := value_lower g b s 0
  rw [← value_attained g (blend a b), weighted_blend]
  exact Nat.add_le_add ha hb

theorem ownership_value :
    let disjointPages := [0,0,1]
    let overlappingPages := [0,0,0,0,0,0,0,1]
    2*26 + value 5 (blend disjointPages overlappingPages) = 61 ∧
    2*26 + value 5 disjointPages + value 5 overlappingPages = 59 ∧
    ∀ fee : Nat, 59 + fee < 61 ↔ fee < 2 := by
  refine ⟨by decide, by decide, ?_⟩
  omega

def sameSix : List Nat := [0,0,0,0,0,0,2]
def splitSix : List Nat := [0,1,0,0,0,0,0,0,0,0,0,1]

theorem equal_means_opposite_actions :
    sameSix.sum = 2 ∧ splitSix.sum = 2 ∧ weighted sameSix id = 12 ∧ weighted splitSix id = 12 ∧
    decisions 5 sameSix 0 = true ∧ decisions 5 splitSix 0 = false ∧ decisions 5 splitSix 1 = true ∧
    (2*26 + value 5 sameSix = 62) ∧ (2*26 + value 5 splitSix = 59) := by decide

end Kontinuum.OnlineContinuationSchedule
