-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import CowTimerInbox
import Slice3B2AtomicsChaseLevRefinement

namespace Kontinuum.CowTimerCasInbox
open CowWakeHelp
open Slice3B2AtomicsChaseLev (AtomicBoxState atomicCas atomicExchange)

/-- Object IDs stand for rooted, immutable heap identities. An empty image has
    its own identity. The arena describes already initialized objects, including
    unpublished private candidates; only the box determines reachability. -/
inductive Cell where
  | empty
  | node (payload : Alarm) (tail : Nat)
  deriving DecidableEq
abbrev Arena := Nat → Option Cell

inductive Spine (mem : Arena) : Nat → List Alarm → Prop where
  | empty (h : mem root = some .empty) : Spine mem root []
  | cons (h : mem node = some (.node a tail)) (rest : Spine mem tail xs) :
      Spine mem node (a :: xs)

structure Candidate where
  sampled : Nat
  node : Nat
  alarm : Alarm

def Prepared (mem : Arena) (c : Candidate) := mem c.node = some (.node c.alarm c.sampled)

def publish (s : AtomicBoxState) (c : Candidate) := atomicCas s c.sampled c.node

theorem cas_handoff (chain : Spine mem s.slot xs) (ready : Prepared mem c)
    (same : c.sampled = s.slot) :
    let r := publish s c
    r.2 = c.sampled ∧ Spine mem r.1.slot (c.alarm :: xs) := by
  simp only [publish,atomicCas,same,beq_self_eq_true,↓reduceIte]
  exact ⟨True.intro,.cons (same ▸ ready) chain⟩

theorem late_sample_preserves_root (stale : s.slot ≠ c.sampled) :
    publish s c = (s,s.slot) :=
  Slice3B2AtomicsChaseLev.srfi230_cas_failure_preserves_state s _ _ stale

/-- Includes stale attempts. Every successful intervening CAS extends the
    actual sampled suffix. A failed CAS cannot insert its candidate. -/
theorem intervening_pushes (ops : List Candidate) (s : AtomicBoxState)
    (chain : Spine mem s.slot xs) (ready : ∀ c ∈ ops, Prepared mem c) :
    ∃ newer, Spine mem (ops.foldl (fun b c => (publish b c).1) s).slot (newer ++ xs) ∧
      ∀ a ∈ newer, ∃ p ∈ ops, p.alarm = a := by
  induction ops generalizing s xs with
  | nil => exact ⟨[],chain,by simp⟩
  | cons c cs ih =>
    have rest : ∀ x ∈ cs, Prepared mem x := fun _ hx => ready _ (List.mem_cons_of_mem _ hx)
    by_cases h : c.sampled = s.slot
    · obtain ⟨ys,ok,origin⟩ := ih _ (cas_handoff chain (ready c (by simp)) h).2 rest
      refine ⟨ys ++ [c.alarm],by simpa using ok,?_⟩
      intro a ha
      rcases List.mem_append.mp ha with left | right
      · obtain ⟨p,hp,same⟩ := origin a left
        exact ⟨p,List.mem_cons_of_mem _ hp,same⟩
      · exact ⟨c,by simp,by simpa [eq_comm] using right⟩
    · obtain ⟨ys,ok,origin⟩ := ih _ chain rest
      refine ⟨ys,by simpa [List.foldl_cons,late_sample_preserves_root (Ne.symm h)] using ok,?_⟩
      intro a ha
      obtain ⟨p,hp,same⟩ := origin a ha
      exact ⟨p,List.mem_cons_of_mem _ hp,same⟩

/-- The single shard owns the old reference returned by exchange. It can
    pause before ingestion; other producers see only the new empty marker. -/
theorem exchange_cut (chain : Spine mem s.slot xs) (empty : mem fresh = some .empty) :
    let r := atomicExchange s fresh
    Spine mem r.2 xs ∧ Spine mem r.1.slot [] := ⟨chain,.empty empty⟩

theorem stale_after_cut (freshId : fresh ≠ c.sampled) :
    let r := atomicExchange s fresh
    publish r.1 c = (r.1,fresh) := late_sample_preserves_root (s := (atomicExchange s fresh).1) freshId

/-- Allocation of an empty marker leaves the old chain readable. A pinned
    expected reference, including the previous empty marker, cannot alias it. -/
def allocateMarker (mem : Arena) (id : Nat) : Arena :=
  fun i => if i = id then some .empty else mem i

theorem new_marker_excludes_old_sample (unused : mem fresh = none) (pinned : mem c.sampled ≠ none)
    (old : Spine mem s.slot xs) :
    let cut := atomicExchange s fresh
    Spine (allocateMarker mem fresh) cut.2 xs ∧ Spine (allocateMarker mem fresh) cut.1.slot [] ∧
      publish cut.1 c = (cut.1,fresh) := by
  have extend : ∀ {i x}, mem i = some x → allocateMarker mem fresh i = some x := by
    intro i x oldCell
    by_cases h : i = fresh
    · subst i; simp_all
    · simp [allocateMarker,h,oldCell]
  have preserve {id records} (chain : Spine mem id records) :
      Spine (allocateMarker mem fresh) id records := by
    induction chain with
    | empty h => exact .empty (extend h)
    | cons h _ ih => exact .cons (extend h) ih
  refine ⟨preserve old,.empty (by simp [atomicExchange,allocateMarker]),stale_after_cut ?_⟩
  exact fun eq => pinned (eq ▸ unused)

/-- Read the daemon's own saved cutoff. This path has no producer spinlock.
    The actor may be suspended with the CAS return still in its stack. -/
def canTake (phase : CowTimerInbox.Phase) (now : Nat) (mail : Bool) : Bool :=
  match phase with
  | .check | .detach => true
  | .entering d | .sleeping d => mail || CowTimerInbox.expired now d
  | .stopped => false

def takeCut (phase : CowTimerInbox.Phase) (now : Nat) (mail : Bool) (s : AtomicBoxState) (emptyId : Nat) :=
  if canTake phase now mail then some (atomicExchange s emptyId) else none

/-- Once 17 wins, arbitrarily many finite hot publications before this take
    still leave its complete alarm in this batch. No consumer CAS retry. -/
theorem sleeping_shard_takes_publication (s : AtomicBoxState) (chain : Spine mem s.slot xs)
    (ready : Prepared mem c) (won : c.sampled = s.slot) (hot : List Candidate)
    (prepared : ∀ p ∈ hot, Prepared mem p) (empty : mem fresh = some .empty)
    (distinct : ∀ p ∈ hot, p.alarm ≠ c.alarm) (first : c.alarm ∉ xs)
    (ordered : checked ≤ published) (elapsed : published + span ≤ now) (heapMin : Option Nat) :
    let current := hot.foldl (fun b p => (publish b p).1) (publish s c).1
    ∃ cut front, takeCut (.sleeping (CowTimerInbox.limit checked (some span) heapMin)) now false
        current fresh = some cut ∧
      Spine mem cut.2 (front ++ c.alarm :: xs) ∧ Spine mem cut.1.slot [] ∧
      (front ++ c.alarm :: xs).count c.alarm = 1 := by
  obtain ⟨front,suffix,origin⟩ := intervening_pushes hot _ (cas_handoff chain ready won).2 prepared
  have absent : c.alarm ∉ front := fun member => by
    obtain ⟨p,hp,same⟩ := origin _ member
    exact distinct p hp same
  obtain ⟨d,hd,bound⟩ := CowTimerInbox.capped_before_publication (span := span) ordered heapMin
  have dueNow : CowTimerInbox.expired now (some d) = true := by
    simp [CowTimerInbox.expired,Nat.le_trans bound elapsed]
  exact ⟨_,front,by simp [takeCut,canTake,hd,dueNow],(exchange_cut suffix empty).1,
    (exchange_cut suffix empty).2,by simp [List.count_append,List.count_eq_zero.mpr absent,List.count_eq_zero.mpr first]⟩

/-- Refinement of the finite immutable chain walk and the ordinary timer
    heap. No actor-supplied list or registration flag enters the drain. -/
def readSpine (mem : Arena) (root : Nat) : Nat → Option (List Alarm)
  | 0 => none
  | fuel+1 => do
    match ← mem root with
    | .empty => return []
    | .node a tail => return a :: (← readSpine mem tail fuel)

theorem reads_returned_chain (chain : Spine mem root xs) :
    readSpine mem root (xs.length+1) = some xs := by
  induction chain with
  | empty h => simp [readSpine,h]
  | cons h _ ih =>
    simp only [List.length_cons]
    rw [readSpine]
    simp [h,ih]

theorem fires_from_returned_root (chain : Spine mem root xs) (inBatch : a ∈ xs)
    (ripe : due now a) (drain : Drain now (compact (xs ++ older)) fired) :
    readSpine mem root (xs.length+1) = some xs ∧ a ∈ fired := by
  exact ⟨reads_returned_chain chain,(due_payload_runs drain
    (compact_retains_offer (List.mem_append_left _ inBatch) ripe.1) ripe).1⟩

private def serve (didCas : Bool) (t : Ticket) : Bool := Id.run do
  let o : Offer := ⟨t.wait,t.node⟩
  let a : Alarm := ⟨o,timerNode 10⟩
  let mem : Arena := fun i => match i with
    | 0 | 2 => some .empty
    | 1 => some (.node a 0)
    | _ => none
  let initial : AtomicBoxState := ⟨0,false,true,[]⟩
  let p : Candidate := ⟨0,1,a⟩
  let root := if didCas then (publish initial p).1 else initial
  let some cut := takeCut (.sleeping (CowTimerInbox.limit 0 (some 16) none)) 16 false root 2 | return false
  let some batch := readSpine mem cut.2 2 | return false
  let some hit := (compact batch).find? (fun x => x == a && x.timer.deadline ≤ 16) | return false
  let home : Directory := ⟨t.ordinal,fun _ => none⟩
  let some k := (tryReserve home home.tail o hit.who true true).atWait o.wait | return false
  let linked := ([.helper,.helper,.helper] : List Turn).foldl (runTurn k) {}
  let worker : PoolAdmissionWake.Ready Slot := ⟨PoolAdmissionWake.phase 31,[],[],false,linked⟩
  let done := PoolAdmissionWake.boundary (fun s => act k t s .take) [] worker
  return done.ran && done.engine.ack && done.engine.links == 1 && done.engine.takes == 1 &&
    (publish cut.1 p).2 != p.sampled && (act k t done.engine .link).links == 1

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem cas_cut_42 : paused42 true (serve false) = none ∧
    paused42 false (serve true) = none ∧ paused42 true (serve true) = some true := by
  constructor <;> first | cbv | (constructor <;> cbv)

end Kontinuum.CowTimerCasInbox
