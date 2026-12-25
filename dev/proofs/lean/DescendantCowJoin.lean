-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import CowDispatchJoin
import NurseryCasCloseContinuableFinallyAndParkerSeqRefinement

namespace Kontinuum.DescendantCowJoin
open CowDispatchJoin (CopyOp Scope)

/-- One non-reused producer incarnation in an attempt. The left pair is the
    local actor's outbox. Only the right pair is readable by the packing owner. -/
structure Journal where
  sent : List CopyOp
  stopped : Bool
  imported : List CopyOp
  finalCount : Option Nat

def empty : Journal := ⟨[],false,[],none⟩

/-- Imported slots are a prefix; an authentic final count cannot subsequently grow. -/
def Journal.Sound (s : Journal) : Prop :=
  s.imported.length ≤ s.sent.length ∧ s.sent.take s.imported.length = s.imported ∧
  (∀ f, s.finalCount = some f → s.stopped = true ∧ f = s.sent.length)

def Released (s : Journal) := s.finalCount = some s.imported.length

/-- Sender provenance is in the delivery premises. The receiving actor checks
    the authenticated path, expected next serial and retained payload. Delivery
    of the final message can precede any of the earlier registration messages. -/
inductive Move : Journal → Journal → Prop
  | fork (s op) (active : s.stopped = false) :
      Move s {s with sent := s.sent ++ [op]}
  | stop (s) : Move s {s with stopped := true}
  | finish (s) (ended : s.stopped = true) :
      Move s {s with finalCount := some s.sent.length}
  | accept (s op) (packet : s.sent[s.imported.length]? = some op) :
      Move s {s with imported := s.imported ++ [op]}
  | idle (s) : Move s s

theorem empty_sound : empty.Sound := by simp [empty,Journal.Sound]

theorem move_sound (h : Move s t) (ok : s.Sound) : t.Sound := by
  obtain ⟨bound,prefixEq,auth⟩ := ok
  cases h with
  | fork op active =>
    refine ⟨by simp; omega,?_,?_⟩
    · simpa [List.take_append,Nat.sub_eq_zero_of_le bound] using prefixEq
    · intro f seen
      obtain ⟨done,_⟩ := auth f seen
      simp [active] at done
  | stop => exact ⟨bound,prefixEq,fun f p => ⟨rfl,(auth f p).2⟩⟩
  | finish ended => exact ⟨bound,prefixEq,by intro f eq; cases eq; exact ⟨ended,rfl⟩⟩
  | accept op packet =>
    have hasIndex := (List.getElem?_eq_some_iff.mp packet).1
    refine ⟨by simp; omega,?_,auth⟩
    simp [List.take_add_one,packet,prefixEq]
  | idle => exact ⟨bound,prefixEq,auth⟩

theorem release_covers_all (ok : s.Sound) (closed : Released s) :
    s.stopped = true ∧ s.sent = s.imported := by
  obtain ⟨done,eq⟩ := ok.2.2 _ closed
  have pre := ok.2.1
  rw [eq,List.take_length] at pre
  exact ⟨done,pre⟩

/-- Once a local producer ends, the owner can realize its release by real
    deliveries of the final and of every missing serial, with no global FIFO. -/
inductive Moves : Journal → Journal → Prop
  | refl (s) : Moves s s
  | next (h : Move s t) (rest : Moves t u) : Moves s u

theorem deliver_suffix (s : Journal) (ok : s.Sound) (ended : s.stopped = true) :
    ∃ t, Moves s t ∧ Released t ∧ t.sent = s.sent := by
  by_cases gap : s.imported.length < s.sent.length
  · let op := s.sent[s.imported.length]
    have step := Move.accept s op (List.getElem?_eq_getElem gap)
    let n := {s with imported := s.imported ++ [op]}
    obtain ⟨t,rest,closed,same⟩ := deliver_suffix n (move_sound step ok) ended
    exact ⟨t,.next step rest,closed,same⟩
  · have eq : s.sent.length = s.imported.length := Nat.le_antisymm (by omega) ok.1
    exact ⟨_,.next (.finish s ended) (.refl _),by simp [Released,eq],rfl⟩
termination_by s.sent.length - s.imported.length
decreasing_by simp; omega

/-- Paths use parent-local serials in reverse order within one scope. Outside
    the root's observed tree, no journal is inspected to decide closure. -/
abbrev Path := List Nat
abbrev World := Path → Journal

inductive Reach (entries : Path → List CopyOp) : Path → Prop
  | root : Reach entries []
  | child (parent : Reach entries p) (existsSlot : i < (entries p).length) : Reach entries (i :: p)

def Actual (w : World) := Reach (fun p => (w p).sent)
def Known (w : World) := Reach (fun p => (w p).imported)
def OwnerClosed (w : World) := ∀ p, Known w p → Released (w p)

inductive History : World → Prop
  | start : History (fun _ => empty)
  | atPath (past : History w) (localActor : Actual w p) (step : Move (w p) t)
      (knownForDelivery : ¬ Known w p → t.imported = (w p).imported ∧ t.finalCount = (w p).finalCount) :
      History (fun q => if q = p then t else w q)

theorem journals_sound (history : History w) (p : Path) : (w p).Sound := by
  induction history with
  | start => exact empty_sound
  | atPath past localActor step knownForDelivery ih =>
    dsimp only
    split
    next eq => subst p; exact move_sound step ih
    next => exact ih

/-- Any locally issued descendant, at arbitrary depth, has already reached the
    owner if the owner-visible tree is closed. This also covers a whole subtree
    whose root registration is still on the wire. -/
theorem no_hidden_descendant (run : History w) (closed : OwnerClosed w) (issued : Actual w p) :
    Known w p ∧ (w p).stopped = true ∧ (w p).sent = (w p).imported := by
  induction issued with
  | root =>
    exact ⟨.root,release_covers_all (journals_sound run _) (closed _ .root)⟩
  | child parent slot ih =>
    obtain ⟨known,_,complete⟩ := ih
    have kid := Reach.child known (complete ▸ slot)
    exact ⟨kid,release_covers_all (journals_sound run _) (closed _ kid)⟩

theorem pending_registration_blocks (run : History w) (localActor : Actual w p)
    (missing : (w p).imported.length < (w p).sent.length) : ¬OwnerClosed w := by
  intro closed
  rw [(no_hidden_descendant run closed localActor).2.2] at missing
  omega

theorem released_cannot_spawn (ok : s.Sound) (closed : Released s) :
    s.stopped ≠ false := by simp [(release_covers_all ok closed).1]

inductive Role where
  | packing (key : Scope)
  | producer (key : Scope) (path : Path)
  deriving DecidableEq

def CanClose (who : Role) (key : Scope) (w : World) :=
  who = .packing key ∧ OwnerClosed w

theorem producer_cannot_close (w : World) (k : Scope) (p : Path) : ¬CanClose (.producer k p) k w := by
  simp [CanClose]

/-- Each imported edge is bound to a distinct flat grant when its child
    producer is enrolled. The path index and that enrollment are installed in
    the same root. Row evidence comes from the existing COW receipt ledger. -/
def HasRow (s : CowDispatchJoin.State) (index : Path → Option Nat) (p : Path) (op : CopyOp) :=
  ∃ n, index p = some n ∧ s.cursor.issued[n]? = some op ∧ CowDispatchJoin.present s n op = true

def Ready (who : Role) (s : CowDispatchJoin.State) (w : World) (index : Path → Option Nat) :=
  CanClose who s.key w ∧ ∀ p, Known w p →
    ∀ i op, (w p).imported[i]? = some op → HasRow s index (i :: p) op

theorem ready_includes_every_fork (run : History w) (ok : Ready who s w index)
    (actor : Actual w p) (issued : (w p).sent[i]? = some op) :
    HasRow s index (i :: p) op := by
  obtain ⟨known,_,complete⟩ := no_hidden_descendant run ok.1.2 actor
  rw [complete] at issued
  exact ok.2 _ known _ _ issued

/-- The nested entry point combines the owner barrier with the old exact
    row reservation. The projected flat reservation alone is insufficient. -/
def Submits (who : Role) (s : CowDispatchJoin.State) (w : World) (index : Path → Option Nat)
    (sample : Nat × Nat) (width : Nat) (t : CowDispatchJoin.State) (b : PackedRowPublication.Binding) :=
  Ready who s w index ∧ CowDispatchJoin.reserve s s.key sample width = some (t,b)

theorem submit_waits_for_every_descendant (run : History w)
    (reserved : Submits who s w index sample width t b)
    (actor : Actual w p) (issued : (w p).sent[i]? = some op) :
    who = .packing s.key ∧ HasRow s index (i :: p) op := by
  exact ⟨reserved.1.1.1,ready_includes_every_fork run reserved.1 actor issued⟩

theorem registration_in_flight_refuses_submit (run : History w) (actor : Actual w p)
    (gap : (w p).imported.length < (w p).sent.length) :
    ¬Submits who s w index sample width t b := by
  intro reserved
  exact pending_registration_blocks run actor gap reserved.1.1.2

/-- At a current cut freeze always produces a binding, including the dense
    fallback on three distinct ordinals. This gives an enabled owner step
    once producer release and the independent row checks have finished. -/
theorem owner_can_reserve (s : CowDispatchJoin.State) (w : World) (who : Role)
    (ready : Ready who s w index) (fresh : s.spent = false)
    (pc : s.cursor.pc = .submit) (samePacking : s.key.packing = s.root.generation)
    (receipts : CowDispatchJoin.covered s = true) (width : Nat) :
    ∃ t b, Submits who s w index (s.root.generation,s.root.serial) width t b := by
  have enabled : ∃ t b, CowDispatchJoin.reserve s s.key (s.root.generation,s.root.serial) width = some (t,b) := by
    simp [CowDispatchJoin.reserve,fresh,pc,samePacking,receipts,PackedRowPublication.freeze]
    split <;> simp
  obtain ⟨t,b,installed⟩ := enabled
  exact ⟨t,b,ready,installed⟩

/-- Finite projection onto the supplying Gambit nursery's zero-active CAS.
    Only unresolved spawning rights contribute to this registration count. -/
def openCount (book : List Journal) := (book.filter (fun j => j.finalCount != some j.imported.length)).length

theorem closed_nursery_absorbs_refill (book : List Journal) (delta : Nat)
    (ended : ∀ j ∈ book, Released j) :
    let (next,ok) := NurseryCasFinallyParkerRefinement.nurseryRefillCas ⟨openCount book,true,0⟩ delta
    ok = false ∧ next.active = 0 ∧ next.orphans = 0 := by
  have zero : openCount book = 0 := by
    unfold openCount
    simpa [List.filter_eq_nil_iff,Released] using ended
  rw [zero]
  exact NurseryCasFinallyParkerRefinement.zero_active_absorbing_no_orphan ⟨0,true,0⟩ delta rfl rfl

/-- Executable owner projection for the concrete regression. Path records,
    cursors and grants are installed together. The wire supplies messages
    minted by Move.fork/stop; a registration with a missing parent is retried. -/
private structure Entry where
  cursor : Nat := 0
  finalCount : Option Nat := none
  grant : Option CowDispatchJoin.Grant := none

private structure Book where
  batch : CowDispatchJoin.State
  entries : List (Path × Entry)

private def Book.find (s : Book) (p : Path) := (s.entries.find? (fun e => e.1 == p)).map Prod.snd
private def Book.update (s : Book) (p : Path) (v : Entry) :=
  s.entries.map (fun e => if e.1 = p then (p,v) else e)

private def register (s : Book) (p : Path) (i : Nat) (op : CopyOp) : Option Book := do
  let e ← s.find p
  if i != e.cursor || e.finalCount.any (· ≤ i) || (s.find (i::p)).isSome then none else
    let cursor := s.batch.cursor
    let g : CowDispatchJoin.Grant := ⟨s.batch.key,cursor.issued.size,op⟩
    return ⟨{s.batch with cursor := {cursor with issued := cursor.issued.push op}},
      ((i::p),{grant := some g}) :: s.update p {e with cursor := i+1}⟩

private def endpoint (s : Book) (p : Path) (n : Nat) : Option Book := do
  let e ← s.find p
  if n < e.cursor || e.finalCount.isSome then none
  else return {s with entries := s.update p {e with finalCount := some n}}

private def pay (s : Book) (p : Path) : Option Book := do
  let e ← s.find p
  let g ← e.grant
  let child ← CowDispatchJoin.account s.batch g (s.batch.root.generation,s.batch.root.serial) true
  return {s with batch := child}

private def trySubmit (s : Book) (who : Role) :=
  if who == .packing s.batch.key && s.entries.all (fun (_,e) => e.finalCount == some e.cursor)
  then CowDispatchJoin.reserve s.batch s.batch.key (s.batch.root.generation,s.batch.root.serial) 2 else none

private def row (b rev : Nat) : SegmentedDevicePageTable.RowId := ⟨b,1,rev⟩
private def copy (b : Nat) : CopyOp := ⟨row b 0,row b 1⟩

/-- Reuse the same 64-row reservation witness when the caller supplies the
    parent and leaf bounds and the exact fork recovered at the owner. -/
def recoveredGrandchild (parentEnd : Nat) (issued : CopyOp) (leafEnd : Nat) : Option Bool := do
  let root ← PackedRowPublication.repack 9 0 ((List.range 64).map (row · 0))
  let key : Scope := ⟨7,⟨1,2,3,4,5,6,7⟩,root.generation,5⟩
  let old := PackedRowPublication.Binding.patched root.packing.base .clean
  let initial : Book := ⟨CowDispatchJoin.start key .submit root,[([], {})]⟩
  let a ← register initial [] 0 (copy 17)
  let b ← register a [] 1 (copy 23)
  let parent ← endpoint b [] 2
  let pa ← pay parent [0]
  let pb ← pay pa [1]
  let leaf23 ← endpoint pb [1] 0
  let wait ← endpoint leaf23 [0] parentEnd
  let blocked := (trySubmit wait (.packing key)).isNone
  let child ← register wait [0] 0 issued
  let blockedOnChild := (trySubmit child (.packing key)).isNone
  let closed ← endpoint child [0,0] leafEnd
  let stillUnpaid := (trySubmit closed (.packing key)).isNone
  let fullyPaid ← pay closed [0,0]
  let wrongActor := (trySubmit fullyPaid (.producer key [0])).isNone
  let (used,binding) ← trySubmit fullyPaid (.packing key)
  match binding with
  | .patched .. => return false
  | .dense xs =>
    return blocked && blockedOnChild && stillUnpaid && wrongActor && used.spent && xs.size == 64 &&
      (List.range 64).all (fun i =>
        let rev := if i == 17 || i == 23 || i == 31 then 1 else 0
        binding.get i == some (row i rev) && old.get i == some (row i 0))

private def delayed31 := recoveredGrandchild 1 (copy 31) 0

set_option maxRecDepth 8192 in
set_option maxHeartbeats 2000000 in
theorem delayed_grandchild_then_dense_submit : delayed31 = some true := by cbv

end Kontinuum.DescendantCowJoin
