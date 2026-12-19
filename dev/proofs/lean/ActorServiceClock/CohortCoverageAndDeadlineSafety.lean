-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ActorServiceClock.ClockTurnBudgetAndMaskNotification

namespace Kontinuum.ActorServiceClock
open StructuredBatch (Gate visitIndex)
open LineageAttention.Admission (Gates Route finish dispatch)

namespace Cohort

/-- Both functions see the same absolute time at which the older GPU work
    completes. `limit` includes the eager B cut and the agreed deadline. -/
def covers (cost limit : Nat → Nat) (lo : Nat) : Nat → Bool
  | 0 => decide (cost lo ≤ limit lo)
  | n+1 =>
    let hi := lo+n+1
    if cost hi ≤ limit lo then true
    else if limit hi < cost hi ∨ limit lo < cost lo then false
    else covers cost limit lo (n/2) &&
      covers cost limit (lo+n/2+1) (n-n/2)
termination_by width => width

/-- Every accepted interval is safe even between its endpoint samples.
    In a mixed interval subdivision preserves a failing interior phase. -/
theorem covers_exact (cost limit : Nat → Nat)
    (hc : ∀ a b, a ≤ b → cost a ≤ cost b) (hl : ∀ a b, a ≤ b → limit a ≤ limit b)
    (lo width : Nat) :
    covers cost limit lo width = true ↔ ∀ q, lo ≤ q → q ≤ lo+width → cost q ≤ limit q := by
  induction width using Nat.strongRecOn generalizing lo with
  | ind width ih =>
    cases width with
    | zero =>
      simp only [covers,decide_eq_true_eq,Nat.add_zero]
      constructor
      · intro ok q l r
        have eq : q = lo := by omega
        simpa [eq] using ok
      · intro all; exact all lo (by omega) (by omega)
    | succ n =>
      rw [covers]
      split
      · rename_i ok
        exact ⟨fun _ q l r => Nat.le_trans (hc _ _ (by omega : q ≤ lo+n+1))
          (Nat.le_trans ok (hl _ _ l)),fun _ => rfl⟩
      · split
        · rename_i bad
          constructor
          · intro h; contradiction
          · intro all
            have l := all lo (by omega) (by omega)
            have r := all (lo+n+1) (by omega) (by omega)
            omega
        · rw [Bool.and_eq_true,ih (n/2) (by omega), ih (n-n/2) (by omega)]
          constructor
          · rintro ⟨left,right⟩ q l r
            by_cases cut : q ≤ lo+n/2
            · exact left q l cut
            · exact right q (by omega) (by omega)
          · intro all
            exact ⟨fun q l r => all q l (by omega), fun q l r => all q (by omega) (by omega)⟩

def cutTime (c : Clock) (slot older : Nat) (p : Costs) (wake q : Nat) :=
  sealedAt c ⟨slot,q,older⟩ p wake

theorem seal_mono (c : Clock) (slot older : Nat) (p : Costs) (wake a b : Nat) (h : a ≤ b) :
    cutTime c slot older p wake a ≤ cutTime c slot older p wake b :=
  actual_seals_by_budget c (by exact ⟨Nat.le_refl _,h,Nat.le_refl _⟩)
    (by exact ⟨Nat.le_refl _,Nat.le_refl _,Nat.le_refl _,Nat.le_refl _,Nat.le_refl _⟩) (Nat.le_refl _)

/-- If the peer fails revalidation or never publishes, the same reserved
    wake must still serve B alone. Compare those two outcomes to eager B
    in each possible world, preserving the absolute deadline as well. -/
def canHold (c : Clock) (slot older : Nat) (eagerLower solo group : Costs)
    (eager wake due lo width : Nat) :=
  let fast := cutTime c slot older eagerLower eager
  let single := cutTime c slot older solo wake
  let pair := cutTime c slot older group wake
  covers (fun q => max (single q) (pair q)) (fun q => min (fast q) due) lo width

theorem hold_exact (c : Clock) (slot older : Nat) (eagerLower solo group : Costs)
    (eager wake due lo width : Nat) :
    canHold c slot older eagerLower solo group eager wake due lo width = true ↔
    ∀ q, lo ≤ q → q ≤ lo+width →
      let target := min (cutTime c slot older eagerLower eager q) due
      cutTime c slot older solo wake q ≤ target ∧ cutTime c slot older group wake q ≤ target := by
  unfold canHold
  rw [covers_exact]
  · simp only [Nat.max_le]
  · intro a b h
    have hs := seal_mono c slot older solo wake a b h
    have hg := seal_mono c slot older group wake a b h
    omega
  · intro a b h
    have hs := seal_mono c slot older eagerLower eager a b h
    omega

/-- An earlier peer wake may take the group; a missing or stale peer uses
    the singleton. A slower eager quote would give the wrong comparison. -/
theorem actual_pick (c : Clock) (slot older : Nat) (low single pair eagerUsed used : Costs)
    (eager wake due lo width q actualWake : Nat)
    (permit : canHold c slot older low single pair eager wake due lo width = true)
    (world : lo ≤ q ∧ q ≤ lo+width) (inTime : actualWake ≤ wake)
    (fast : low.Within eagerUsed) (bound : used.Within single ∨ used.Within pair) :
    cutTime c slot older used actualWake q ≤ min (cutTime c slot older eagerUsed eager q) due := by
  have limits := (hold_exact c slot older low single pair eager wake due lo width).mp permit q world.1 world.2
  have same : Frontier.Within ⟨slot,q,older⟩ ⟨slot,q,older⟩ := ⟨Nat.le_refl _,Nat.le_refl _,Nat.le_refl _⟩
  have eagerBound : cutTime c slot older low eager q ≤ cutTime c slot older eagerUsed eager q :=
    actual_seals_by_budget c same fast (Nat.le_refl _)
  rcases bound with s | p
  · have h : cutTime c slot older used actualWake q ≤ cutTime c slot older single wake q :=
      actual_seals_by_budget c same s inTime
    have := limits.1
    omega
  · have h : cutTime c slot older used actualWake q ≤ cutTime c slot older pair wake q :=
      actual_seals_by_budget c same p inTime
    have := limits.2
    omega

#print axioms covers_exact
#print axioms hold_exact
#print axioms actual_pick

/-- Earlier GPU work in the same physical queue precedes the protected
    position. The next independent booking starts at otherStart. -/
def gpuEnd (c : Clock) (slot : Nat) (p : Costs) (wake q : Nat) :=
  max (starts c (max wake slot) .submit + p.pack) q + p.gpu

theorem gpu_room_exact (c : Clock) (slot : Nat) (single pair : Costs)
    (wake lo hi otherStart : Nat) (valid : lo ≤ hi) :
    max (gpuEnd c slot single wake hi) (gpuEnd c slot pair wake hi) ≤ otherStart ↔
      ∀ q, lo ≤ q → q ≤ hi → ∀ t, t ≤ wake →
        gpuEnd c slot single t q ≤ otherStart ∧ gpuEnd c slot pair t q ≤ otherStart := by
  constructor
  · intro fits q _ qHi t tWake
    have slotBound : max t slot ≤ max wake slot := by omega
    have submit := (visits_monotone c .submit slotBound).1
    unfold gpuEnd at *
    omega
  · intro all
    have both := all hi valid (Nat.le_refl _) wake (Nat.le_refl _)
    omega

#print axioms gpu_room_exact

theorem earlier_hold (c : Clock) (slot older : Nat) (low single pair : Costs)
    (eager t wake due lo width : Nat) (h : t ≤ wake)
    (ok : canHold c slot older low single pair eager wake due lo width = true) :
    canHold c slot older low single pair eager t due lo width = true := by
  apply (hold_exact c slot older low single pair eager t due lo width).mpr
  intro q l r
  have limits := (hold_exact c slot older low single pair eager wake due lo width).mp ok q l r
  have same : Frontier.Within ⟨slot,q,older⟩ ⟨slot,q,older⟩ := ⟨Nat.le_refl _,Nat.le_refl _,Nat.le_refl _⟩
  have before (p : Costs) : cutTime c slot older p t q ≤ cutTime c slot older p wake q :=
    actual_seals_by_budget c same (by exact ⟨Nat.le_refl _,Nat.le_refl _,Nat.le_refl _,Nat.le_refl _,Nat.le_refl _⟩) h
  exact ⟨Nat.le_trans (before single) limits.1,Nat.le_trans (before pair) limits.2⟩

#print axioms earlier_hold

/-- On a protected calendar, host readiness and foreign GPU occupancy meet
    only at device start. The subsequent FIFO, checking and owner gates
    preserve order. Either the host arm or the queue arm sets the cut. -/
theorem cut_separates (c : Clock) (slot older : Nat) (p : Costs) (wake q : Nat) :
    cutTime c slot older p wake q =
      max (cutTime c slot older p wake 0) (cutTime c slot older p 0 q) := by
  let encode := fun t => starts c (max t slot) .submit + p.pack
  let afterStart := fun start =>
    let retired := retireAt c (start+p.gpu+p.notice) older
    let worker := doneBy c (retired+p.workerCredit) .workerBudget
    doneBy c (doneBy c (worker+p.check) .worker) .owner
  have host := (visits_monotone c .submit (show max 0 slot ≤ max wake slot by omega)).1
  have ordered : encode 0 ≤ encode wake := Nat.add_le_add_right host p.pack
  have zeroGate : cutTime c slot older p 0 q ≤ cutTime c slot older p wake q :=
    actual_seals_by_budget c ⟨Nat.le_refl _,Nat.le_refl _,Nat.le_refl _⟩
      ⟨Nat.le_refl _,Nat.le_refl _,Nat.le_refl _,Nat.le_refl _,Nat.le_refl _⟩ (Nat.zero_le _)
  have zeroQueue := seal_mono c slot older p wake 0 q (Nat.zero_le _)
  have equal (a b x y : Nat) (h : max (encode a) x = max (encode b) y) :
      cutTime c slot older p a x = cutTime c slot older p b y := congrArg afterStart h
  by_cases backlog : q ≤ encode wake
  · have same := equal wake wake q 0 (by omega)
    omega
  · have same := equal wake 0 q q (by omega)
    omega

/-- Qualify the entire queue interval once. Each candidate wake then
    needs only its two host arms against the smallest eager target.
    No per-wake interval search remains in this predicate. -/
theorem cached_window_exact (c : Clock) (slot older : Nat) (low single pair : Costs)
    (eager wake due lo width : Nat) :
    canHold c slot older low single pair eager wake due lo width = true ↔
    canHold c slot older low single pair eager 0 due lo width = true ∧
      max (cutTime c slot older single wake 0) (cutTime c slot older pair wake 0) ≤
        min (cutTime c slot older low eager lo) due := by
  constructor
  · intro ok
    refine ⟨earlier_hold c slot older low single pair eager 0 wake due lo width (Nat.zero_le _) ok,?_⟩
    obtain ⟨hs,hp⟩ := (hold_exact c slot older low single pair eager wake due lo width).mp ok lo (by omega) (by omega)
    have s := seal_mono c slot older single wake 0 lo (Nat.zero_le _)
    have p := seal_mono c slot older pair wake 0 lo (Nat.zero_le _)
    omega
  · rintro ⟨base,host⟩
    apply (hold_exact c slot older low single pair eager wake due lo width).mpr
    intro q l r
    obtain ⟨hs,hp⟩ := (hold_exact c slot older low single pair eager 0 due lo width).mp base q l r
    have target := seal_mono c slot older low eager lo q l
    rw [cut_separates c slot older single wake q,cut_separates c slot older pair wake q]
    omega

#print axioms cut_separates
#print axioms cached_window_exact

/-- A control turn starts on its absolute reservation or after the prior
    turn yields. Costs cover lookup, issue or fallback, and dispatch. -/
def busyUntil (c : Clock) (work : Nat → Nat) : Nat → Nat
  | 0 => 0
  | n+1 => max (busyUntil c work n) (c.stamp n) + work n

theorem reservations_kept (c : Clock) (work : Nat → Nat)
    (within : ∀ i, c.stamp i + work i ≤ c.stamp (i+1)) (n : Nat) :
    busyUntil c work n ≤ c.stamp n := by
  induction n with
  | zero => simp [busyUntil]
  | succ n ih => simpa [busyUntil,Nat.max_eq_right ih] using within n

/-- Inverse stages on the unit service calendar. An issue visit consumes
    zero *additional* ticks before pack; a completed host visit publishes
    at its following boundary. -/
inductive Stage | release (atTime : Nat) | charge (ticks : Nat) | visit (g : Gate) (tail : Nat)

def Stage.run : Stage → Nat → Nat
  | .release r,t => max r t
  | .charge k,t => t+k
  | .visit g k,t => turn t g+k

def Stage.latest : Stage → Nat → Option Nat
  | .release r,d => if r ≤ d then some d else none
  | .charge k,d => if k ≤ d then some (d-k) else none
  | .visit g k,d =>
    if phase g+k ≤ d then some (phase g + (d-k-phase g) / period g * period g) else none

def withinCut (t : Nat) : Option Nat → Prop
  | none => False
  | some d => t ≤ d

theorem stage_inverse (s : Stage) (t d : Nat) : withinCut t (s.latest d) ↔ s.run t ≤ d := by
  cases s with
  | release r => simp only [Stage.latest,Stage.run]; split <;> simp [withinCut] <;> omega
  | charge k => simp only [Stage.latest,Stage.run]; split <;> simp [withinCut] <;> omega
  | visit g k =>
    have phased := (first_gate t g).2.1
    have afterT : t ≤ turn t g := Nat.le_add_right _ _
    by_cases fits : phase g+k ≤ d
    · simp only [Stage.latest,Stage.run,ite_eq_left fits,withinCut]
      let last := phase g+(d-k-phase g)/period g*period g
      have atLast : last % period g = phase g := by
        have valid : phase g < period g := by cases g <;> decide
        simp [last,Nat.add_mod,Nat.mod_eq_of_lt valid]
      have affordable : last+k ≤ d := by
        dsimp [last]; cases g <;> simp only [phase,period,visitIndex] at * <;> omega
      constructor
      · intro ok
        have chosen := (first_gate t g).2.2 last ok atLast
        omega
      · intro ok
        change t ≤ last
        have bound : turn t g ≤ last := by
          dsimp [last]; cases g <;> simp only [phase,period,visitIndex] at * <;> omega
        omega
    · simp only [Stage.latest,Stage.run,ite_eq_right fits,withinCut,false_iff]
      have earliest : phase g ≤ turn t g := phased ▸ Nat.mod_le _ _
      omega

def arrival (ops : List Stage) (t : Nat) := ops.foldl (fun x s => s.run x) t
def latestArrival (ops : List Stage) (due : Nat) :=
  ops.foldr (fun s last => last.bind s.latest) (some due)

theorem latest_arrival_exact (ops : List Stage) (due t : Nat) :
    withinCut t (latestArrival ops due) ↔ arrival ops t ≤ due := by
  induction ops generalizing t with
  | nil => simp [latestArrival,arrival,withinCut]
  | cons x xs ih =>
    change withinCut t ((latestArrival xs due).bind x.latest) ↔ arrival xs (x.run t) ≤ due
    rw [← ih]
    cases h : latestArrival xs due with
    | none => rfl
    | some v => exact stage_inverse x t v

private theorem unit_index (t : Nat) : first unit t = t := by
  induction t with
  | zero => rfl
  | succ t ih => rw [first,ih]; simp [unit,uniform]

private theorem unit_starts (g : Gate) (t : Nat) : starts unit t g = turn t g := by
  rw [starts,unit_index]; simp [unit,uniform]
private theorem unit_done (g : Gate) (t : Nat) : doneBy unit t g = turn t g+1 := by
  rw [doneBy,unit_index]; simp [unit,uniform]

def hostStages (slot older : Nat) (p : Costs) : List Stage :=
  [.release slot,.visit .submit 0,.charge p.pack,.charge p.gpu,.charge p.notice,
   .visit .fence 1,.release older,.visit .retire 1,.charge p.workerCredit,
   .visit .workerBudget 1,.charge p.check,.visit .worker 1,.visit .owner 1]
def deviceStages (slot hi : Nat) (p : Costs) : List Stage :=
  [.release slot,.visit .submit 0,.charge p.pack,.release hi,.charge p.gpu]

theorem host_inverse (slot older : Nat) (p : Costs) (due wake : Nat) :
    withinCut wake (latestArrival (hostStages slot older p) due) ↔
      cutTime unit slot older p wake 0 ≤ due := by
  rw [latest_arrival_exact]
  simp [arrival,hostStages,Stage.run,cutTime,sealedAt,rowRetiredAt,retireAt,
    unit_starts,unit_done,Nat.max_comm]

theorem booking_inverse (slot hi : Nat) (p : Costs) (due wake : Nat) :
    withinCut wake (latestArrival (deviceStages slot hi p) due) ↔
      gpuEnd unit slot p wake hi ≤ due := by
  rw [latest_arrival_exact]
  simp [arrival,deviceStages,Stage.run,gpuEnd,unit_starts,Nat.max_comm]

#print axioms reservations_kept
#print axioms host_inverse
#print axioms booking_inverse

def intersectCut : Option Nat → Option Nat → Option Nat
  | some a,some b => some (min a b)
  | _,_ => none

private theorem in_both (a b : Option Nat) (t : Nat) :
    withinCut t (intersectCut a b) ↔ withinCut t a ∧ withinCut t b := by
  cases a <;> cases b <;> simp [withinCut,intersectCut,Nat.le_min]

/-- The clock profile is computed once on the worker. Each inverse uses
    a fixed list of stages. A present cutoff covers the live pair and
    the still-reserved solo route, including the next device booking. -/
def issuedCut (slot older : Nat) (low single pair : Costs)
    (eager due lo width booking : Nat) : Option Nat :=
  if canHold unit slot older low single pair eager 0 due lo width then
    let target := min (cutTime unit slot older low eager lo) due
    let last (p : Costs) := intersectCut (latestArrival (hostStages slot older p) target)
      (latestArrival (deviceStages slot (lo+width) p) booking)
    intersectCut (last single) (last pair)
  else none

theorem issued_cut_exact (slot older : Nat) (low single pair : Costs)
    (eager wake due lo width booking : Nat) :
    withinCut wake (issuedCut slot older low single pair eager due lo width booking) ↔
      canHold unit slot older low single pair eager wake due lo width = true ∧
      max (gpuEnd unit slot single wake (lo+width)) (gpuEnd unit slot pair wake (lo+width)) ≤ booking := by
  rw [cached_window_exact]
  unfold issuedCut
  split <;> rename_i base
  · simp only [in_both,host_inverse,booking_inverse,Nat.max_le,base,true_and]
    constructor <;> rintro ⟨⟨a,b⟩,c,d⟩ <;> exact ⟨⟨a,c⟩,b,d⟩
  · simp [withinCut,base]

#print axioms issued_cut_exact

/-- An interval for the end of an irrevocable physical predecessor chain.
    Times use the same origin as the protected actor appointments. -/
structure QueueBounds where
  earliest : Nat
  latest : Nat

structure PriorIssue where
  commitTime : QueueBounds
  elapsed : QueueBounds

def QueueBounds.Has (b : QueueBounds) (t : Nat) := b.earliest ≤ t ∧ t ≤ b.latest

def extendQueue (tail : QueueBounds) (issue : PriorIssue) : QueueBounds :=
  ⟨max tail.earliest issue.commitTime.earliest + issue.elapsed.earliest,
   max tail.latest issue.commitTime.latest + issue.elapsed.latest⟩

/-- For this exact ordered chain the elapsed bounds cover the time from
    both commit and predecessor finish through physical completion, including
    dispatch gaps. A native status observation alone cannot supply them. -/
inductive QueueExecution : Nat → List PriorIssue → Nat → Prop where
  | stop (t) : QueueExecution t [] t
  | next {t r d finish i rest} (committed : i.commitTime.Has r) (cost : i.elapsed.Has d)
      (suffix : QueueExecution (max t r + d) rest finish) :
      QueueExecution t (i :: rest) finish

theorem queue_envelope {tail : QueueBounds} {start finish : Nat} {issues : List PriorIssue}
    (run : QueueExecution start issues finish) (origin : tail.Has start) :
    (issues.foldl extendQueue tail).Has finish := by
  induction run generalizing tail with
  | stop => exact origin
  | next committed cost _ ih =>
    apply ih
    simp only [QueueBounds.Has, extendQueue] at *
    omega

/-- Compose provenance of both endpoints with the previous same-world
    choice, including the delayed singleton and the next device booking. -/
theorem queue_cut_safe {tail : QueueBounds} {start finish : Nat} {issues : List PriorIssue}
    (run : QueueExecution start issues finish) (origin : tail.Has start)
    (slot older eager wake due booking : Nat) (low solo pair : Costs)
    (permit : let b := issues.foldl extendQueue tail
              withinCut wake (issuedCut slot older low solo pair eager due b.earliest
                (b.latest-b.earliest) booking)) :
    let target := min (cutTime unit slot older low eager finish) due
    cutTime unit slot older solo wake finish ≤ target ∧
    cutTime unit slot older pair wake finish ≤ target ∧
    max (gpuEnd unit slot solo wake finish) (gpuEnd unit slot pair wake finish) ≤ booking := by
  let b := issues.foldl extendQueue tail
  have hb : b.Has finish := queue_envelope run origin
  obtain ⟨hlo,hhi⟩ := hb
  have last : b.earliest + (b.latest-b.earliest) = b.latest := by omega
  obtain ⟨hold,device⟩ := (issued_cut_exact ..).mp permit
  have inRange : finish ≤ b.earliest + (b.latest-b.earliest) := by rw [last]; exact hhi
  obtain ⟨one,two⟩ := (hold_exact ..).mp hold finish hlo inRange
  refine ⟨one,two,?_⟩
  change max (gpuEnd unit slot solo wake (b.earliest + (b.latest-b.earliest)))
      (gpuEnd unit slot pair wake (b.earliest + (b.latest-b.earliest))) ≤ booking at device
  rw [last] at device
  unfold gpuEnd at device ⊢
  omega

#print axioms queue_envelope
#print axioms queue_cut_safe

/-- B is ready at turn 3; A will first be available at 11. Even an ideal
    instantaneous poll of both committed originals cannot distinguish these
    two futures. Among the two choices, any status-only policy that protects
    the early world's cut must give up waiting in the late world as well. -/
theorem pending_pair_indistinguishable (chooseHold : Bool × Bool → Bool)
    (safeEarly :
      (if chooseHold (decide (3 < 4), decide (3 < 7))
       then cutTime unit 0 0 ⟨2,5,1,0,2⟩ 11 7 else cutTime unit 0 0 ⟨1,4,1,0,2⟩ 3 7)
        ≤ cutTime unit 0 0 ⟨1,4,1,0,2⟩ 3 7) :
    chooseHold (decide (3 < 7), decide (3 < 15)) = false := by
  change chooseHold (true,true) = false
  change (if chooseHold (true,true) then _ else _) ≤ _ at safeEarly
  cases h : chooseHold (true,true) with
  | false => rfl
  | true =>
    rw [h] at safeEarly
    exact False.elim ((by decide : ¬ (cutTime unit 0 0 ⟨2,5,1,0,2⟩ 11 7
      ≤ cutTime unit 0 0 ⟨1,4,1,0,2⟩ 3 7)) safeEarly)

#print axioms pending_pair_indistinguishable
end Cohort

end Kontinuum.ActorServiceClock
