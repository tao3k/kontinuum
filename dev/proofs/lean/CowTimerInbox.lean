-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import CowWakeHelp

namespace Kontinuum.CowTimerInbox
open CowWakeHelp

/-- None denotes the native infinite receive. The cap, when configured on a
    participating shard, is measured from the final locked empty check. -/
def limit (atCheck : Nat) (cap heapMin : Option Nat) : Option Nat :=
  match cap, heapMin with
  | none, other => other
  | some d, none => some (atCheck + d)
  | some d, some root => some (min (atCheck + d) root)

theorem capped_before_publication (h : atCheck ≤ atPublish) (heapMin : Option Nat) :
    ∃ d, limit atCheck (some span) heapMin = some d ∧ d ≤ atPublish + span := by
  cases heapMin with
  | none => exact ⟨_,rfl,by omega⟩
  | some v => exact ⟨_,rfl,Nat.le_trans (Nat.min_le_left _ _) (by omega)⟩

inductive Phase where
  | check | entering (cutoff : Option Nat) | sleeping (cutoff : Option Nat) | detach | stopped
  deriving DecidableEq

structure Wheel where
  phase : Phase
  inbox : List Alarm := []
  heap : List Alarm := []
  held : Bool := false
  mail : Bool := false
  deriving DecidableEq

def appendHeld (s : Wheel) (a : Alarm) := {s with inbox := a :: s.inbox, held := true}
def unlock (s : Wheel) := {s with held := false}
def nudge (s : Wheel) := {s with mail := true}

def expired (now : Nat) (d : Option Nat) := d.any (· ≤ now)

def heapMinimum (xs : List Alarm) := (xs.map (fun a => a.timer.deadline)).min?

/-- One daemon scheduling step at an observed time. Flushing coalesced
    mailbox messages precedes the last inbox check under in-lock. Detach
    ingests the actual list of records, with exact live payloads preserved. -/
def step (now : Nat) (cap : Option Nat) (s : Wheel) : Wheel :=
  match s.phase with
  | .check => if s.held then s else
      {s with phase := if s.inbox.isEmpty then .entering (limit now cap (heapMinimum s.heap))
                       else .detach, mail := false}
  | .entering d => if s.mail || expired now d then {s with phase := .detach, mail := false}
                   else {s with phase := .sleeping d}
  | .sleeping d => if s.mail || expired now d then {s with phase := .detach, mail := false} else s
  | .detach => if s.held then s else
      {s with phase := .check, inbox := [], heap := compact (s.inbox ++ s.heap)}
  | .stopped => s

/-- A check/detach can already run. An entering/sleeping daemon needs an
    actual mailbox token or its own saved expiry. No producer action occurs. -/
def CanObserve (now : Nat) (s : Wheel) : Prop := s.held = false ∧
  match s.phase with
  | .check | .detach => True
  | .entering d | .sleeping d => (s.mail || expired now d) = true
  | .stopped => False

theorem finds_exact (s : Wheel) (present : a ∈ s.inbox) (live : a.timer.state = 0)
    (enabled : CanObserve now s) (cap : Option Nat) (nextTurn : Nat := now) :
    a ∈ (step nextTurn cap (step now cap s)).heap := by
  have nonempty : s.inbox.isEmpty = false := List.isEmpty_eq_false_iff.mpr (List.ne_nil_of_mem present)
  have keep : a ∈ compact (s.inbox ++ s.heap) :=
    compact_retains_offer (List.mem_append_left _ present) live
  obtain ⟨unlocked,awake⟩ := enabled
  cases ph : s.phase <;> simp_all [step]

theorem published_on_capped_wait (s : Wheel) (free : s.held = false)
    (p : s.phase = .entering (limit checked (some span) root) ∨
         s.phase = .sleeping (limit checked (some span) root))
    (order : checked ≤ published) (clock : published + span ≤ now) : CanObserve now s := by
  obtain ⟨d,eq,bound⟩ := capped_before_publication (span := span) order root
  have expiredAt : expired now (some d) = true := by simp [expired, Nat.le_trans bound clock]
  exact ⟨free, by rcases p with h | h <;> simp [h,eq,expiredAt]⟩

/-- Construct the receiver's expiry from its actual preceding empty check.
    The store may race before or after entering receive. The proof starts
    with no signal, and the only producer action after the store is unlock. -/
theorem final_check_covers_sender_pause (s : Wheel) (check : s.phase = .check)
    (free : s.held = false) (empty : s.inbox = []) (live : a.timer.state = 0)
    (order : checked ≤ published) (elapsed : published + span ≤ now)
    (entered : Bool) (nextTurn : Nat) :
    let armed := step checked (some span) s
    let before := if entered then step checked (some span) armed else armed
    let written := unlock (appendHeld before a)
    a ∈ (step nextTurn (some span) (step now (some span) written)).heap := by
  dsimp only
  refine finds_exact _ (by simp [unlock,appendHeld]) live ?_ (some span) nextTurn
  obtain ⟨d,eq,bound⟩ := capped_before_publication (span := span) order (heapMinimum s.heap)
  have reached : expired now (some d) = true := by simp [expired,Nat.le_trans bound elapsed]
  refine ⟨rfl,?_⟩
  cases entered <;> cases early : expired checked (some d) <;>
    simp [step,check,free,empty,eq,unlock,appendHeld,early,reached]

/-- The original generation enters a real due drain from the discovered
    inbox. Firing and the three assist stages use the supplying timer and
    home-slot proof; mere possession of an inbox record grants no enqueue. -/
theorem from_inbox_to_link (s : Wheel) (a : Alarm) (k : Ticket)
    (target : a.who = ⟨k.wait,k.node⟩) (present : a ∈ s.inbox)
    (can : CanObserve now s) (dueAt : due firedAt a)
    (drain : Drain firedAt (step now cap (step now cap s)).heap fired) :
    let trace : List Turn := [.helper,.helper,.helper]
    let result : Slot := if a ∈ fired ∧ a.who = ⟨k.wait,k.node⟩ then
        trace.foldl (runTurn k) {} else {}
    result.ack = true ∧ result.links = 1 :=
  timer_repairs_claim k a drain target (finds_exact s present dueAt.1 can cap) dueAt [] [] []

theorem late_doorbell_preserves_payload (s : Wheel) :
    (nudge s).inbox = s.inbox ∧ (nudge s).heap = s.heap ∧ (nudge s).phase = s.phase := by
  exact ⟨rfl,rfl,rfl⟩

theorem late_17_cannot_relink (s : Wheel) (slot : Slot) (current old : Ticket)
    (settled : old ≠ current ∨ slot.phase = .ready ∨ slot.phase = .taken) :
    (nudge s).inbox = s.inbox ∧ (nudge s).heap = s.heap ∧
      act current old slot .link = slot := by
  refine ⟨rfl,rfl,?_⟩
  rcases settled with stale | ready | taken
  · exact stale_does_nothing stale
  · simp [act,applyOp,ready]
  · simp [act,applyOp,taken]

/-- Even the passage of arbitrary time cannot release an unbounded receive
    or unlock a producer's critical section. Repeated daemon turns stutter. -/
theorem stranded_forever (s : Wheel)
    (cut : (s.phase = .sleeping none ∧ s.mail = false) ∨
           (s.phase = .detach ∧ s.held = true) ∨ s.phase = .stopped)
    (times : List Nat) : times.foldl (fun w t => step t cap w) s = s := by
  induction times with
  | nil => rfl
  | cons t ts ih =>
    have same : step t cap s = s := by
      rcases cut with ⟨p,m⟩ | ⟨p,l⟩ | p
      · simp [step,expired,p,m]
      · simp [step,p,l]
      · simp [step,p]
    simpa only [List.foldl_cons,same] using ih

/-- Replay uses the original pinned offer, ingestion, live/due test and real
    home directory reservation before a worker can take the saved activation. -/
private def serve (cap : Option Nat) (t : Ticket) : Bool := Id.run do
  let offer : Offer := ⟨t.wait,t.node⟩
  let a : Alarm := ⟨offer,timerNode 10⟩
  let armed := step 0 cap {phase := .check}
  let asleep := step 0 cap armed
  let written := unlock (appendHeld asleep a)
  let observed := step 16 cap (step 16 cap written)
  let some hit := observed.heap.find? (fun x => x == a && (x.timer.state == 0 && x.timer.deadline ≤ 16)) | return false
  let home : Directory := ⟨t.ordinal,fun _ => none⟩
  let some resolved := (tryReserve home home.tail offer hit.who true true).atWait offer.wait | return false
  let accepted := ([.helper,.helper,.helper] : List Turn).foldl (runTurn resolved) {}
  let q : PoolAdmissionWake.Ready Slot := ⟨PoolAdmissionWake.phase 31,[],[],false,accepted⟩
  let endState := PoolAdmissionWake.boundary (fun cell => act resolved t cell .take) [] q
  return endState.ran && endState.engine.ack && endState.engine.links == 1 && endState.engine.takes == 1

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem inbox_gap_42 :
    paused42 true (serve none) = none ∧
    paused42 false (serve (some 16)) = none ∧
    paused42 true (serve (some 16)) = some true := by constructor <;> first | cbv | (constructor <;> cbv)

end Kontinuum.CowTimerInbox
