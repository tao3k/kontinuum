-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import CowTimerWatch
import FiberUnifiedWaiterKernelRefinement

namespace Kontinuum.TimeoutHomeTakeover
open FiberUnifiedWaiterKernel (Est ParkOutcome timeoutStep parkStep)
open CowWakeHelp (Ticket Slot Valid applyOp)

/-- A frozen timeout payload and control activation are bound to this home
    ticket before arming. Only home publishes the receipt after the park
    succeeded AND the original carrier relinquished execution. -/
def acceptPark (ticket : Ticket) (result : ParkOutcome) (released : Bool) : Option Ticket :=
  if result = .parked ∧ released then some ticket else none

def eligible (occupant sample : Ticket) (receipt : Option Ticket) (est : Est) : Bool :=
  decide (occupant = sample ∧ receipt = some occupant ∧ est = .timedOut)

theorem terminal_alone_erases_ownership (k : Ticket) :
    (timeoutStep .arming).1 = (timeoutStep (parkStep .arming).1).1 ∧
    (timeoutStep .arming).2 = false ∧ (timeoutStep (parkStep .arming).1).2 = true ∧
    acceptPark k (parkStep (timeoutStep .arming).1).2 true = none ∧
    acceptPark k (parkStep .arming).2 false = none ∧
    acceptPark k (parkStep .arming).2 true = some k := by simp [acceptPark,parkStep,timeoutStep]

inductive Turn where | visit | hint | miss deriving DecidableEq

/-- A hint can only publish the frozen slot. A home visit performs ONE
    transition. A later visit is needed to take a slot it just made ready. -/
def service (s : Slot) : Turn → Slot
  | .hint => applyOp s .link
  | .visit => if s.phase = .reserved then applyOp s .link else applyOp s .take
  | .miss => s

def dispatch (k sample : Ticket) (receipt : Option Ticket) (est : Est) (s : Slot) (t : Turn) :=
  if eligible k sample receipt est then service s t else s

theorem no_touch_without_custody (k sample : Ticket) (est : Est) (s : Slot) (t : Turn)
    (receipt : Option Ticket) (bad : sample ≠ k ∨ receipt ≠ some k ∨ est ≠ .timedOut) :
    dispatch k sample receipt est s t = s := by
  rcases bad with h|h|h
  · simp [dispatch,eligible,Ne.symm h]
  · simp [dispatch,eligible,h]
  · simp [dispatch,eligible,h]

theorem guarded_step (k : Ticket) (s : Slot) (t : Turn) :
    dispatch k k (some k) .timedOut s t = service s t := by simp [dispatch,eligible]

/-- CowWakeHelp.physical_link discharges the ready publication. The same
    upstream pair CAS on (ordinal, ready) discharges the home take. -/
theorem physical_take (s : Slot) (ordinal allocs : Nat) (shaded : Bool) (sample : Nat) :
    let cell : Srfi230AtomicPairCasAndOrder.PairCell := ⟨ordinal,CowWakeHelp.code s.phase,allocs,shaded⟩
    let result := (Srfi230AtomicPairCasAndOrder.pairCas cell sample 1 sample 2).1
    result.cdr = CowWakeHelp.code (if sample = ordinal then (applyOp s .take).phase else s.phase) ∧
      (sample ≠ ordinal → result = cell) := by
  by_cases same : sample = ordinal
  · subst sample; cases ph : s.phase <;> simp [Srfi230AtomicPairCasAndOrder.pairCas,CowWakeHelp.code,applyOp,ph]
  · simp [Srfi230AtomicPairCasAndOrder.pairCas,beq_false_of_ne (Ne.symm same),same]

private def need (s : Slot) : Nat :=
  match s.phase with | .reserved => 2 | .ready => 1 | .taken => 0

private theorem one_turn (s : Slot) (t : Turn) (h : Valid s) :
    Valid (service s t) ∧ need (service s t) + (if t = .visit ∧ need s > 0 then 1 else 0) ≤ need s := by
  have link := CowWakeHelp.valid_step h .link
  have take := CowWakeHelp.valid_step h .take
  cases t <;> cases phase : s.phase <;> simp_all [service,need,applyOp]

/-- Counts lifetime links and takes across arbitrary late callbacks,
    spurious hints and misses. Two eligible home visits remove dependence
    on further steps from the original timer winner. -/
theorem visits_finish (events : List Turn) (s : Slot) (h : Valid s)
    (budget : need s ≤ events.count .visit) :
    let last := events.foldl service s
    last.phase = .taken ∧ last.links = 1 ∧ last.takes = 1 := by
  induction events generalizing s with
  | nil =>
    cases phase : s.phase <;> simp_all [need,Valid]
  | cons e rest ih =>
    have progress := one_turn s e h
    apply ih _ progress.1
    by_cases visit : e = .visit
    · subst e
      by_cases positive : 0 < need s <;> simp_all <;> omega
    · simp_all <;> omega

private def classify (target p : Nat) : Turn := if p = target then .visit else .miss

/-- The existing home watch rotation supplies the visits even if every
    hot-work flag is true. Each window can start at any valid cursor. -/
def window (width quota pos left target : Nat) (hot : List Bool) :=
  (CowTimerWatch.probes width quota pos left hot).map (classify target)

private theorem visit_in_window (hot : List Bool) (hp : pos < width) (ht : target < width)
    (hl : left ≤ quota) (budget : width*(quota+1) ≤ hot.length) :
    0 < (window width quota pos left target hot).count .visit := by
  apply List.count_pos_iff.mpr
  apply List.mem_map.mpr
  exact ⟨target, CowTimerWatch.visits_by_rank hot hp ht
    (Nat.le_trans (CowTimerWatch.full_lap_bound hp ht hl) budget), by simp [classify]⟩

theorem two_laps_without_winner (first second : List Bool) (hp : p < width) (hq : q < width)
    (ht : target < width) (ha : a ≤ quota) (hb : b ≤ quota)
    (x : width*(quota+1) ≤ first.length) (y : width*(quota+1) ≤ second.length) :
    let events := window width quota p a target first ++ window width quota q b target second
    let last := events.foldl service ({} : Slot)
    last.phase = .taken ∧ last.links = 1 ∧ last.takes = 1 := by
  apply visits_finish _ _ (by simp [Valid])
  have l := visit_in_window first hp ht ha x
  have r := visit_in_window second hq ht hb y
  simp [need,List.count_append]
  omega

theorem no_service_stalls (n : Nat) :
    (List.replicate n Turn.miss).foldl service ({} : Slot) = {} := by
  induction n with | zero => rfl | succ n ih => simpa [List.replicate_succ,service] using ih

theorem all_hot_boundary :
    ((window 3 2 0 2 2 (List.replicate 17 true)).foldl service {}).phase = .ready ∧
    ((window 3 2 0 2 2 (List.replicate 18 true)).foldl service {}).phase = .taken := by decide

end Kontinuum.TimeoutHomeTakeover
