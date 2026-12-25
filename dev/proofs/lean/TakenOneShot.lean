-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import TimerParkTransfer
import Srfi226BarrierFullExtentAndOneshotPrecheckRefinement

namespace Kontinuum.TakenOneShot
open CowWakeHelp (Ticket Slot)
open Srfi226LockFreeOneShot (CellState stepInvoke)
namespace Check
export Srfi226NoncompLcaDiffAndOneshotPrecheckRefinement (OneShotCell invokeOneShot)
end Check

/-- Pinned immutable binding in the home's existing watch slot. Distinct
    generations never allocate the same live cell identity. -/
structure Binding where
  ticket : Ticket
  cellId : Nat
  deriving DecidableEq

def lookup (seat : Option Binding) (key : Ticket) (slot : Slot) (route : Nat) : Option Binding := do
  let d ← seat
  if slot.phase = .taken ∧ d.ticket = key ∧ route = key.wait.home then some d else none

theorem take_preserves_lookup (d : Binding) :
    let k := d.ticket
    let ready : Slot := { phase := .ready, links := 1 }
    let taken := TimerParkTransfer.homeAt k k ⟨k.ordinal,5,0,false⟩ ready .visit
    taken.takes = 1 ∧ lookup (some d) k taken k.wait.home = some d ∧
      lookup none k taken k.wait.home = none := by
  simp [lookup,TimerParkTransfer.homeAt,TimerParkTransfer.home,TimerParkTransfer.witness,
    TimerParkTransfer.code,TimerParkTransfer.project,TimeoutHomeTakeover.dispatch,
    TimeoutHomeTakeover.eligible,TimeoutHomeTakeover.service,CowWakeHelp.applyOp]

/-- A dispatch-capable carrier services the existing home index. Hot flags
    may all be true. One rotation bounds discovery, not CAS or machine entry. -/
theorem independently_found (d : Binding) (bank : Nat → Option Binding) (seat : Slot)
    (retained : bank index = some d) (taken : seat.phase = .taken)
    (p : pos < width) (i : index < width) (l : left ≤ quota)
    (hot : List Bool) (service : width*(quota+1) ≤ hot.length) :
    some d ∈ (CowTimerWatch.probes width quota pos left hot).map
      (fun j => lookup (bank j) d.ticket seat d.ticket.wait.home) := by
  apply List.mem_map.mpr
  exact ⟨index, CowTimerWatch.visits_by_rank hot p i
    (Nat.le_trans (CowTimerWatch.full_lap_bound p i l) service), by simp [lookup,retained,taken]⟩

/-- The winner denotes the private return edge of the successful CAS, not
    a shared receipt. Its identity is a unique dispatch activation (not a
    reusable OS worker number). No nonwinner can execute that return edge. -/
inductive PC | live | between (frame : Nat) | entered (frame : Nat) deriving DecidableEq
structure S where
  pc : PC := .live
  wins : Nat := 0
  entries : Nat := 0
  deriving DecidableEq
def cell (s : S) : CellState :=
  ⟨if s.pc = .live then .live else .consumed,s.wins,false⟩
inductive Event
  | attempt (pin : Binding) (frame : Nat) (callerHome : Nat) (barrierBlocked promptPresent : Bool)
  | jump (frame : Nat)
  | idle
  deriving DecidableEq

def step (d : Binding) (s : S) : Event → S
  | .attempt pin frame route blocked prompt =>
    if pin ≠ d ∨ route ≠ d.ticket.wait.home ∨ blocked ∨ !prompt then s else
      let (next,won) := stepInvoke (cell s)
      if won then {s with pc := .between frame, wins := next.invokeWins} else s
  | .jump frame =>
    if s.pc = .between frame then {s with pc := .entered frame, entries := s.entries+1} else s
  | .idle => s

theorem precheck_matches_supplier (d : Binding) (s : S) (live : s.pc = .live) (f : Nat)
    (blocked prompt : Bool) (reject : blocked = true ∨ prompt = false) :
    step d s (.attempt d f d.ticket.wait.home blocked prompt) = s ∧ (cell s).st = .live ∧
      (Check.invokeOneShot ⟨.live,s.wins⟩ blocked prompt).2 = false := by
  refine ⟨?_,by simp [cell,live],?_⟩
  · rcases reject with h | h <;> simp [step,h]
  · exact (Srfi226NoncompLcaDiffAndOneshotPrecheckRefinement.rejected_oneshot_preserves_live_state
      ⟨.live,s.wins⟩ blocked prompt rfl reject).1

def Valid (s : S) : Prop :=
  match s.pc with
  | .live => s.wins = 0 ∧ s.entries = 0
  | .between _ => s.wins = 1 ∧ s.entries = 0
  | .entered _ => s.wins = 1 ∧ s.entries = 1

theorem valid_step (d : Binding) (s : S) (event : Event) (h : Valid s) : Valid (step d s event) := by
  obtain ⟨pc,w,n⟩ := s
  cases event with
  | idle => exact h
  | attempt pin f route b p =>
    by_cases skip : pin ≠ d ∨ route ≠ d.ticket.wait.home ∨ b = true ∨ (!p) = true
    · simpa only [step,skip,↓reduceIte] using h
    · cases pc <;> simp_all [step,Valid,cell,stepInvoke]
  | jump f =>
    by_cases ok : pc = .between f
    · subst pc; simp_all [step,Valid]
    · simpa [step,ok] using h

theorem arbitrary_races (d : Binding) (es : List Event) :
    Valid (es.foldl (step d) {}) := by
  suffices ∀ s, Valid s → Valid (es.foldl (step d) s) from this {} (by simp [Valid])
  induction es with
  | nil => exact fun _ h => h
  | cons e rest ih => exact fun s h => ih _ (valid_step d s e h)

theorem helper_then_late_taker (d : Binding) (helper original : Nat) (other : helper ≠ original) :
    let tryAt := fun f => Event.attempt d f d.ticket.wait.home false true
    let won := step d {} (tryAt helper)
    let late := step d won (tryAt original)
    let entered := step d late (.jump helper)
    won.pc = .between helper ∧ late = won ∧ step d late (.jump original) = late ∧
      entered.entries = 1 ∧ step d entered (.jump helper) = entered := by
  simp [step,cell,stepInvoke,other]

theorem stale_pin (d other : Binding) (mismatch : other ≠ d) (s : S) (f route : Nat) :
    step d s (.attempt other f route false true) = s := by simp [step,mismatch]

/-- For as many other carrier steps as desired, the consumed cell can
    coexist with zero entries. This progress failure already holds on the
    unbounded constant trace which schedules attempts from a live helper. -/
theorem winner_absent (d : Binding) (winner : Nat) (es : List Event)
    (absent : Event.jump winner ∉ es) :
    let stuck : S := ⟨.between winner,1,0⟩
    es.foldl (step d) stuck = stuck := by
  induction es with
  | nil => rfl
  | cons e rest ih =>
    simp only [List.mem_cons,not_or] at absent
    have same : step d ⟨.between winner,1,0⟩ e = ⟨.between winner,1,0⟩ := by
      cases e with
      | idle => rfl
      | attempt pin f route b p => simp [step,cell,stepInvoke]
      | jump f =>
        have ne : winner ≠ f := fun eq => absent.1 (by rw [eq])
        simp [step,ne]
    simpa only [List.foldl_cons,same] using ih absent.2

/-- No constraint on the old taker or on intervening attempts. If the
    winning frame reaches its entry edge, entry happens exactly once. -/
theorem winner_serviced (d : Binding) (winner : Nat) (es : List Event)
    (scheduled : Event.jump winner ∈ es) :
    es.foldl (step d) ⟨.between winner,1,0⟩ = ⟨.entered winner,1,1⟩ := by
  have closed (rest : List Event) :
      rest.foldl (step d) ⟨.entered winner,1,1⟩ = ⟨.entered winner,1,1⟩ := by
    induction rest with
    | nil => rfl
    | cons e xs ih =>
      have fixed : step d ⟨.entered winner,1,1⟩ e = ⟨.entered winner,1,1⟩ := by
        cases e <;> simp [step,cell,stepInvoke]
      simpa only [List.foldl_cons,fixed] using ih
  induction es with
  | nil => contradiction
  | cons e xs ih =>
    by_cases first : e = .jump winner
    · subst e; simpa [step] using closed xs
    · have no : Event.jump winner ∉ [e] := by simpa using Ne.symm first
      have fixed : step d ⟨.between winner,1,0⟩ e = ⟨.between winner,1,0⟩ :=
        winner_absent d winner [e] no
      rw [List.foldl_cons,fixed]
      exact ih ((List.mem_cons.mp scheduled).resolve_left (Ne.symm first))

end Kontinuum.TakenOneShot
