-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import DescendantCowJoin

namespace Kontinuum.SealedCowOutbox
open CowDispatchJoin (Scope CopyOp)
open DescendantCowJoin (Path Journal Released Move openCount)

/-- Identity belongs to a producer incarnation in a single packing attempt.
    The storage allocator must not reissue the full key. -/
structure Key where
  scope : Scope
  producer : Path
  generation : Nat
  deriving DecidableEq

structure Image where
  key : Key
  slots : Array CopyOp

structure EndRef where
  key : Key
  count : Nat
  deriving DecidableEq

def freezeOutbox (key : Key) (s : Journal) (_ : s.stopped = true) : Image :=
  ⟨key, s.sent.toArray⟩

def header (im : Image) : EndRef := ⟨im.key, im.slots.size⟩

/-- Caller holds the image and the owner has accepted the authenticated header.
    On reply, compare both the sampled serial and the current cursor. -/
def readAt (im : Image) (e : EndRef) (sample cursor : Nat) : Option CopyOp :=
  if header im = e ∧ sample = cursor then im.slots[sample]? else none

theorem stale_reply (changed : header im ≠ e ∨ sample ≠ cursor) :
    readAt im e sample cursor = none := by
  rcases changed with h | h <;> simp [readAt,h]

/-- Optional authenticated payload in END. The sender can remember the last
    issued record; the owner never indexes the image on the inline path. -/
structure TailNotice where
  ref : EndRef
  lastOp : Option CopyOp

def tailNotice (im : Image) : TailNotice :=
  ⟨header im, im.slots[im.slots.size - 1]?⟩

def inlineAt (packet : TailNotice) (expected : EndRef) (cursor : Nat) :=
  if packet.ref = expected ∧ cursor + 1 = expected.count then packet.lastOp else none

theorem inline_exact (last : cursor + 1 = im.slots.size) :
    inlineAt (tailNotice im) (header im) cursor = readAt im (header im) cursor cursor := by
  have idx : im.slots.size - 1 = cursor := by omega
  simp [inlineAt,tailNotice,readAt,header,last,idx]

theorem inline_refines_accept (op : CopyOp) (im : Image) (s : Journal)
    (snapshot : im.slots = s.sent.toArray) (found : inlineAt (tailNotice im) (header im)
      s.imported.length = some op) : Move s {s with imported := s.imported ++ [op]} := by
  by_cases last : s.imported.length + 1 = im.slots.size
  · rw [inline_exact last] at found
    exact .accept s op (by simpa [readAt,snapshot] using found)
  · simp [inlineAt,tailNotice,header,last] at found

theorem inline_refuses (wrong : packet.ref ≠ expected ∨ cursor + 1 ≠ expected.count) :
    inlineAt packet expected cursor = none := by
  rcases wrong with h | h <;> simp [inlineAt,h]

/-- Counts successful owner imports. Each step uses the retained image alone
    to recover the exact operation authorized by the existing journal. -/
inductive Pulls (im : Image) (e : EndRef) : Nat → Journal → Journal → Prop
  | done (s) : Pulls im e 0 s s
  | next (s op k t)
      (found : readAt im e s.imported.length s.imported.length = some op)
      (auth : s.sent[s.imported.length]? = some op)
      (rest : Pulls im e k {s with imported := s.imported ++ [op]} t) :
      Pulls im e (k+1) s t

theorem pulls_refine (h : Pulls im e k s t) : DescendantCowJoin.Moves s t := by
  induction h with
  | done => exact .refl _
  | next s op k t found auth rest ih => exact .next (.accept _ _ auth) ih

theorem imports_exactly (h : Pulls im e k s t) :
    t.imported.length = s.imported.length + k := by
  induction h with
  | done => simp
  | next s op k t found auth rest ih => simp at ih; omega

/-- Arbitrary finite missing suffix. No fork-packet delivery appears in the
    transition relation. Eventual completion additionally needs owner service. -/
theorem repair_suffix (im : Image) (e : EndRef) (s : Journal) (ok : s.Sound)
    (snapshot : im.slots = s.sent.toArray) (identity : header im = e)
    (ended : s.finalCount = some s.sent.length) :
    ∃ t, Pulls im e (s.sent.length - s.imported.length) s t ∧ Released t ∧
      t.imported = s.sent := by
  by_cases gap : s.imported.length < s.sent.length
  · let op := s.sent[s.imported.length]
    have auth : s.sent[s.imported.length]? = some op := List.getElem?_eq_getElem gap
    have found : readAt im e s.imported.length s.imported.length = some op := by
      simpa [readAt, identity, snapshot] using auth
    let n := {s with imported := s.imported ++ [op]}
    have valid := DescendantCowJoin.move_sound (.accept s op auth) ok
    obtain ⟨t,tail,complete,eq⟩ := repair_suffix im e n valid snapshot identity ended
    refine ⟨t,?_,complete,eq⟩
    have step := Pulls.next s op _ t found auth tail
    have count : n.sent.length - n.imported.length + 1 =
        s.sent.length - s.imported.length := by simp [n]; omega
    exact count ▸ step
  · have eq : s.sent.length = s.imported.length := by have := ok.1; omega
    have same := ok.2.1
    rw [← eq,List.take_length] at same
    exact ⟨s,by simp [eq,Pulls.done],by simpa [Released,eq] using ended,same.symm⟩
termination_by s.sent.length - s.imported.length
decreasing_by simp; omega

theorem sealed_repair (key : Key) (s : Journal) (ok : s.Sound) (stopped : s.stopped = true) :
    let im := freezeOutbox key s stopped
    let owner := {s with finalCount := some s.sent.length}
    ∃ t, Pulls im (header im) (s.sent.length - s.imported.length) owner t ∧
      Released t ∧ t.imported = s.sent :=
  repair_suffix _ _ _ (DescendantCowJoin.move_sound (.finish s stopped) ok) rfl rfl rfl

/-- Given a retained authentic last record, count payload sources separately.
    All row imports still occur. Indexing an earlier serial and using a saved
    END payload are distinct owner operations. -/
inductive PayloadReads (im : Image) : Nat → Nat → Journal → Journal → Prop
  | done (s) : PayloadReads im 0 0 s s
  | indexed (s op r a t) (earlier : s.imported.length + 1 < im.slots.size)
      (hit : readAt im (header im) s.imported.length s.imported.length = some op)
      (auth : s.sent[s.imported.length]? = some op)
      (rest : PayloadReads im r a {s with imported := s.imported ++ [op]} t) :
      PayloadReads im (r+1) a s t
  | inlineLast (s op t)
      (hit : inlineAt (tailNotice im) (header im) s.imported.length = some op)
      (auth : s.sent[s.imported.length]? = some op)
      (rest : PayloadReads im 0 0 {s with imported := s.imported ++ [op]} t) :
      PayloadReads im 0 1 s t

/-- Transform the full indexed repair of any sealed suffix. Retaining the
    terminal record across earlier pulls saves precisely its one image read. -/
theorem retained_tail_cost (run : Pulls im (header im) k s t)
    (finished : t.imported.length = im.slots.size) :
    PayloadReads im (k-1) (min 1 k) s t := by
  induction run with
  | done => exact .done _
  | next s op k t found auth rest ih =>
    have length := imports_exactly rest
    simp at length
    cases k with
    | zero =>
      have last : s.imported.length + 1 = im.slots.size := by omega
      exact .inlineLast _ _ _ (by rw [inline_exact last]; exact found) auth (ih finished)
    | succ n =>
      have earlier : s.imported.length + 1 < im.slots.size := by omega
      simpa using (PayloadReads.indexed s op _ _ t earlier found auth (ih finished))

/-- Only the touched producer and a freshly enrolled child contribute to a
    counter update. The list and openCount are the independent scan oracle. -/
def debt (j : Journal) : Nat := if j.finalCount = some j.imported.length then 0 else 1

def charge (total : Nat) (old updated : Journal) (child : Bool) :=
  total - debt old + debt updated + (if child then 1 else 0)

private theorem count_cons (j : Journal) (r : List Journal) :
    openCount (j :: r) = debt j + openCount r := by
  by_cases h : j.finalCount = some j.imported.length <;>
    simp [openCount, debt, h, Nat.add_comm]

private theorem count_append (l r : List Journal) :
    openCount (l ++ r) = openCount l + openCount r := by
  simp [openCount,List.filter_append]

def insertChild (child : Bool) : List Journal := if child then [DescendantCowJoin.empty] else []

theorem update_refines_scan (l r : List Journal) (old updated : Journal) (child : Bool)
    (accurate : total = openCount (l ++ old :: r)) :
    charge total old updated child = openCount (l ++ updated :: (insertChild child ++ r)) := by
  rw [accurate]
  cases child <;> simp [charge,insertChild,count_append,count_cons,DescendantCowJoin.empty,debt]
  all_goals omega

theorem zero_iff_closed (book : List Journal) :
    openCount book = 0 ↔ ∀ j ∈ book, Released j := by
  simp [openCount,List.filter_eq_nil_iff,Released]

/-- Publication history of the cached projection. Rows, leases, stale packets
    and failed probes leave this projection unchanged. -/
inductive CountHistory : List Journal → Nat → Prop
  | root : CountHistory [DescendantCowJoin.empty] 1
  | publish (l r old updated child) (prior : CountHistory (l ++ old :: r) total) :
      CountHistory (l ++ updated :: (insertChild child ++ r)) (charge total old updated child)

theorem history_refines_scan (h : CountHistory book total) : total = openCount book := by
  induction h with
  | root => decide
  | publish l r old updated child prior ih => exact update_refines_scan _ _ _ _ _ ih

/-- Only the root is initially visible. Every successful import records
    the child at the old serial in the same turn as incrementing that cursor.
    Receipts, ENDs and duplicate messages preserve both projections. -/
def advance (sizes : Path → Nat) (p q : Path) := if q = p then sizes p + 1 else sizes q

inductive IndexHistory : List Path → (Path → Nat) → Prop
  | root : IndexHistory [[]] (fun _ => 0)
  | transfer (past : IndexHistory paths sizes) (parent : p ∈ paths)
      (fresh : (sizes p :: p) ∉ paths) :
      IndexHistory ((sizes p :: p) :: paths) (advance sizes p)

structure IndexOK (paths : List Path) (sizes : Path → Nat) : Prop where
  root : [] ∈ paths
  children : ∀ p ∈ paths, ∀ i < sizes p, (i :: p) ∈ paths
  unseen : ∀ p ∉ paths, sizes p = 0

theorem index_sound (history : IndexHistory paths sizes) : IndexOK paths sizes := by
  induction history with
  | root => exact ⟨by simp, by simp, by simp⟩
  | @transfer paths sizes p past parent fresh ih =>
    refine ⟨List.mem_cons_of_mem _ ih.root, ?_, ?_⟩
    · intro q _ i hi
      by_cases same : q = p
      · subst q
        simp [advance] at hi
        by_cases last : i = sizes p
        · simp [last]
        · exact List.mem_cons_of_mem _ (ih.children p parent i (by omega))
      · have old : i < sizes q := by simpa [advance,same] using hi
        by_cases present : q ∈ paths
        · exact List.mem_cons_of_mem _ (ih.children q present i old)
        · rw [ih.unseen q present] at old; omega
    · intro q absent
      have old : q ∉ paths := fun h => absent (List.mem_cons_of_mem _ h)
      have other : q ≠ p := fun eq => old (eq ▸ parent)
      simp [advance, other, ih.unseen q old]

theorem cached_close_covers_descendants {w : DescendantCowJoin.World}
    (history : DescendantCowJoin.History w)
    (index : IndexHistory paths (fun q => (w q).imported.length))
    (counts : CountHistory (paths.map w) 0) (spawned : DescendantCowJoin.Actual w p) :
    DescendantCowJoin.Known w p ∧ (w p).stopped = true ∧ (w p).sent = (w p).imported := by
  have book := index_sound index
  have covered : ∀ q, DescendantCowJoin.Known w q → q ∈ paths := by
    intro q known
    induction known with
    | root => exact book.root
    | child _ slot ih => exact book.children _ ih _ slot
  have closed := (zero_iff_closed _).mp (history_refines_scan counts).symm
  exact DescendantCowJoin.no_hidden_descendant history
    (fun q known => closed (w q) (List.mem_map.mpr ⟨q,covered q known,rfl⟩)) spawned

/-- If the last missing fork releases its parent, the newborn child keeps one
    obligation alive in that same publication, at arbitrary roster size. -/
theorem last_import_transfers (owe : debt old = 1) (done : Released updated)
    (positive : 0 < total) : charge total old updated true = total := by
  have zero : debt updated = 0 := by simp [debt, show updated.finalCount = some updated.imported.length from done]
  simp [charge, owe, zero]
  omega

end Kontinuum.SealedCowOutbox
