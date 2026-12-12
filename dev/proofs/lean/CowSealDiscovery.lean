-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import SealedCowOutbox
import PoolAdmissionWake

namespace Kontinuum.CowSealDiscovery
open SealedCowOutbox (Image Key)
open DescendantCowJoin (Path)
open CowDispatchJoin (Scope CopyOp)

/-- The attempt custodian is the single writer of this root. Ordinals are
    assigned at commit. Payload pins, path index and the ready tail become
    visible through the same publication. -/
structure Root where
  scope : Scope
  log : Array Image
  position : Path → Option Nat

def empty (k : Scope) : Root := ⟨k,#[],fun _ => none⟩

def publish (d : Root) (im : Image) : Root :=
  if im.key.scope = d.scope ∧ d.position im.key.producer = none then
    ⟨d.scope,d.log.push im,fun p => if p = im.key.producer then some d.log.size else d.position p⟩
  else d

/-- Racing producers may prepare against the same tail. A stale sample
    installs nothing; the producer retains its private journal for retry. -/
def commitAt (d : Root) (sample : Nat) (im : Image) : Root :=
  if d.log.size = sample then publish d im else d

theorem stale_tail_preserves_root (stale : d.log.size ≠ sample) :
    commitAt d sample im = d := by simp [commitAt,stale]

def recorded (d : Root) (i : Nat) (im : Image) : Prop :=
  d.position im.key.producer = some i ∧ d.log[i]? = some im

theorem publishes_before_exit (same : im.key.scope = d.scope)
    (fresh : d.position im.key.producer = none) : recorded (publish d im) d.log.size im := by
  simp [recorded,publish,same,fresh]

theorem survives_publication (keep : recorded d i im) (other : Image) :
    recorded (publish d other) i im := by
  obtain ⟨pos,slot⟩ := keep
  unfold publish
  split
  next cond =>
    have diff : im.key.producer ≠ other.key.producer := by
      intro eq; rw [eq,cond.2] at pos; contradiction
    have lt := (Array.getElem?_eq_some_iff.mp slot).1
    refine ⟨by simp [diff,pos], ?_⟩
    simpa [Array.getElem?_push, Nat.ne_of_lt lt] using slot
  next => exact ⟨pos,slot⟩

def lookup (d : Root) (p : Path) : Option Image := do
  let i ← d.position p
  d.log[i]?

theorem enrollment_lookup (committed : recorded d i im) : lookup d im.key.producer = some im := by
  simp [lookup,committed.1,committed.2]

/-- A normal exit consumes the producer's private copy only after readback
    of the original frozen contents and key at the commit ordinal. -/
def depart (d : Root) (i : Nat) (im : Image) : Bool :=
  d.position im.key.producer == some i &&
    (d.log[i]?).any (fun x => x.key == im.key && x.slots == im.slots)

theorem exit_iff_custody : depart d i im = true ↔ recorded d i im := by
  unfold depart recorded
  cases h : d.log[i]? with
  | none => simp
  | some x =>
    cases x with | mk k a =>
      cases im with | mk l b =>
        simp [Bool.and_eq_true]

theorem failed_commit_cannot_exit (stale : d.log.size ≠ sample)
    (absent : d.position im.key.producer = none) :
    depart (commitAt d sample im) i im = false := by
  simp [stale_tail_preserves_root stale, depart, absent]

structure Reader where
  root : Root
  cursor : Nat

inductive Event where
  | publish (im : Image)
  | idle
  | visit

def advance (s : Reader) : Reader :=
  if s.cursor < s.root.log.size then {s with cursor := s.cursor+1} else s

def observations (s : Reader) : List Event → List Image
  | [] => []
  | .idle :: es => observations s es
  | .publish im :: es => observations {s with root := publish s.root im} es
  | .visit :: es => (s.root.log[s.cursor]?).toList ++ observations (advance s) es

def visits : List Event → Nat
  | [] => 0
  | .visit :: es => visits es + 1
  | _ :: es => visits es

/-- All traces with m+1 serviced cursor visits discover the committed seal
    behind m older records. Arbitrarily many appends and idle turns may race. -/
theorem discovered_by_rank (events : List Event) (s : Reader)
    (hold : recorded s.root i im) (ahead : s.cursor ≤ i)
    (turns : i - s.cursor < visits events) : im ∈ observations s events := by
  induction events generalizing s with
  | nil => simp [visits] at turns
  | cons e es ih =>
    cases e with
    | idle => exact ih s hold ahead turns
    | publish other => exact ih _ (survives_publication hold other) ahead turns
    | visit =>
      have lt := (Array.getElem?_eq_some_iff.mp hold.2).1
      have valid : s.cursor < s.root.log.size := by omega
      simp only [visits] at turns
      by_cases here : s.cursor = i
      · simp [observations,here,hold.2]
      · have next : im ∈ observations {s with cursor := s.cursor+1} es :=
          ih _ hold (by dsimp; omega) (by dsimp; omega)
        simp [observations,advance,valid,next]

theorem exit_to_discovery (s : Reader) (events : List Event)
    (exited : depart s.root i im = true) (ahead : s.cursor ≤ i)
    (serviced : i - s.cursor < visits events) :
    im ∈ observations s events ∧ lookup s.root im.key.producer = some im := by
  have keep := exit_iff_custody.mp exited
  exact ⟨discovered_by_rank events s keep ahead serviced, enrollment_lookup keep⟩

theorem starved_reader (s : Reader) (n : Nat) :
    observations s (List.replicate n .idle) = [] := by
  induction n with
  | zero => rfl
  | succ n ih => simpa [List.replicate_succ,observations] using ih

/-- At join entry link one service continuation on its home FIFO. Even an
    empty poll of a pending join must replace the link at the tail. The
    existing Gerbil/fan-out dispatch model services each such finite-rank link. -/
theorem linked_visit_runs (s : PoolAdmissionWake.Ready Reader) (pending : s.ran = false)
    (hot : Nat → Nat) (arrivals : Nat → List Nat) :
    let dispatched := (PoolAdmissionWake.schedule hot arrivals (PoolAdmissionWake.distance s)).foldl
      (PoolAdmissionWake.onCarrier advance) s
    dispatched.ran = true ∧ dispatched.engine = advance s.engine := by
  rw [PoolAdmissionWake.finite_hot_slices]
  exact ⟨(PoolAdmissionWake.lands advance arrivals s pending).1,
    (PoolAdmissionWake.lands advance arrivals s pending).2.1⟩

/-- Projection for the *same* immutable path and attempt. On enrollment,
    perform one directory lookup. On a cursor visit, consult the owner book.
    Commits are observed in one linearizable order with the two owner turns. -/
structure Match where
  enrolled : Bool := false
  published : Bool := false
  visited : Bool := false
  adopted : Bool := false

inductive Cut where | commit | enroll | visit | idle

def matchStep (s : Match) : Cut → Match
  | .commit => {s with published := true}
  | .enroll => {s with enrolled := true, adopted := s.adopted || s.published}
  | .visit => {s with visited := s.visited || s.published, adopted := s.adopted || (s.enrolled && s.published)}
  | .idle => s

def Matched (s : Match) : Prop :=
  (s.visited = true → s.published = true) ∧
  (s.enrolled = true → s.visited = true → s.adopted = true)

theorem matching_step (h : Matched s) (e : Cut) : Matched (matchStep s e) := by
  cases s with | mk k p v a =>
    cases e <;> cases k <;> cases p <;> cases v <;> cases a <;>
      simp_all [Matched,matchStep]

theorem no_missed_match (events : List Cut) : Matched (events.foldl matchStep {}) :=
  by
    suffices keep : ∀ s, Matched s → Matched (events.foldl matchStep s) from keep {} (by simp [Matched])
    induction events with
    | nil => exact fun _ h => h
    | cons e es ih => exact fun s h => ih _ (matching_step h e)

theorem unseen_end_blocks_close (counted : SealedCowOutbox.CountHistory book u)
    (enrolled : j ∈ book) (missing : j.finalCount = none) : u ≠ 0 := by
  intro zero; subst u
  have allDone := (SealedCowOutbox.zero_iff_closed book).mp
    (SealedCowOutbox.history_refines_scan counted).symm
  have done := allDone j enrolled
  simp [DescendantCowJoin.Released,missing] at done

/-- No transport event is present. The leaf committed before 17 and the
    owner already passed the unknown leaf. Reading 17 by cursor and the leaf
    by its newly enrolled path supplies the existing real row-reserve gate. -/
private def bothLost42 : Option Bool := do
  let k : Scope := ⟨7,⟨1,2,3,4,5,6,7⟩,9,5⟩
  let child : Path := [0,0]
  let op : CopyOp := ⟨⟨31,1,0⟩,⟨31,1,1⟩⟩
  let a : Image := ⟨⟨k,[0],7⟩,#[op]⟩
  let leaf : Image := ⟨⟨k,child,9⟩,#[]⟩
  let d := publish (publish (empty k) leaf) a
  guard (depart d 1 a)
  let header ← (observations ⟨d,1⟩ [.visit]).head?
  let grant ← SealedCowOutbox.readAt header (SealedCowOutbox.header header) 0 0
  let e ← lookup d (0 :: header.key.producer)
  DescendantCowJoin.recoveredGrandchild header.slots.size grant e.slots.size

set_option maxRecDepth 8192 in
set_option maxHeartbeats 2000000 in
theorem both_notifications_lost_submit_42 : bothLost42 = some true := by cbv

end Kontinuum.CowSealDiscovery
