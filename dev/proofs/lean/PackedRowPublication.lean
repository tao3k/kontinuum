-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import SegmentedDevicePageTable

namespace Kontinuum.PackedRowPublication
open SegmentedDevicePageTable (RowId)

abbrev Branch := Nat × Nat
def branch (v : RowId) : Branch := (v.branch,v.incarnation)

structure Packing where
  base : Array RowId
  inverse : Std.HashMap Branch Nat

def Packing.Indexed (p : Packing) := ∀ i v, p.base[i]? = some v → p.inverse[branch v]? = some i

def push (p : Packing) (v : RowId) : Option Packing :=
  if p.inverse[branch v]? = none then some ⟨p.base.push v,p.inverse.insert (branch v) p.base.size⟩ else none

theorem push_indexed (p n : Packing) (v : RowId) (ok : p.Indexed) (added : push p v = some n) : n.Indexed := by
  unfold push at added
  split at added
  next fresh =>
    cases added
    intro i w atRow
    by_cases last : i = p.base.size
    · subst i
      simp at atRow
      subst w
      simp
    · have old : p.base[i]? = some w := by simpa [Array.getElem?_push,last,Ne.symm last] using atRow
      have rank := ok i w old
      have other : branch v ≠ branch w := by intro same; rw [same,rank] at fresh; contradiction
      simpa [Std.HashMap.getElem?_insert,other] using rank
  next => contradiction

def packFrom (p : Packing) : List RowId → Option Packing
  | [] => some p
  | v :: vs => (push p v).bind (fun n => packFrom n vs)

theorem pack_indexed (rows : List RowId) (p n : Packing) (ok : p.Indexed)
    (done : packFrom p rows = some n) : n.Indexed := by
  induction rows generalizing p with
  | nil => simp [packFrom] at done; subst n; exact ok
  | cons v vs ih =>
    cases step : push p v with
    | none => simp [packFrom,step] at done
    | some next => exact ih next (push_indexed p next v ok step) (by simpa [packFrom,step] using done)

/-- Positional replacements relative to one retained template. Overflow and lost
    custody are sticky until the owner publishes a new complete packing. -/
inductive Summary where
  | clean
  | one (i : Nat) (v : RowId)
  | two (i : Nat) (v : RowId) (j : Nat) (w : RowId)
  | rebuild
  deriving DecidableEq

def Summary.note (d : Summary) (k : Nat) (new : RowId) : Summary :=
  match d with
  | .clean => .one k new
  | .one i v => if k = i then .one i new else .two i v k new
  | .two i v j w =>
    if k = i then .two i new j w else if k = j then .two i v j new else .rebuild
  | .rebuild => .rebuild

def Summary.read (d : Summary) (base : Nat → Option RowId) (k : Nat) : Option RowId :=
  match d with
  | .clean => base k
  | .one i v => if k = i then some v else base k
  | .two i v j w => if k = i then some v else if k = j then some w else base k
  | .rebuild => none

theorem note_exact (d : Summary) (base : Nat → Option RowId) (k i : Nat) (v : RowId)
    (fits : d.note k v ≠ .rebuild) :
    (d.note k v).read base i = (if i = k then some v else d.read base i) := by
  cases d with
  | clean => rfl
  | rebuild => simp [Summary.note] at fits
  | one a x =>
    by_cases h : k = a <;> simp_all [Summary.note,Summary.read] <;> grind
  | two a x b y =>
    by_cases h : k = a <;> by_cases l : k = b <;> simp_all [Summary.note,Summary.read] <;> grind

structure Root where
  generation : Nat -- scoped to one issuer incarnation and directory
  serial : Nat
  packing : Packing
  live : Std.HashMap Nat RowId -- point bindings relative to the baseline
  edits : Summary

def Root.row (s : Root) (i : Nat) := s.live[i]? <|> s.packing.base[i]?
def Root.Sound (s : Root) := s.packing.Indexed ∧
  (s.edits ≠ .rebuild → ∀ i, s.edits.read (fun j => s.packing.base[j]?) i = s.row i)

/-- Build the inverse on initial pack and on every membership/order change.
    The supplied rows are frozen from the admitted owners at that cut. -/
def repack (priorGeneration serial : Nat) (rows : List RowId) : Option Root :=
  (packFrom ⟨#[],{}⟩ rows).map (fun p => ⟨priorGeneration+1,serial+1,p,{},.clean⟩)

theorem repack_sound (g n : Nat) (rows : List RowId) (s : Root) (made : repack g n rows = some s) :
    s.Sound ∧ s.generation = g+1 ∧ s.serial = n+1 := by
  cases built : packFrom ⟨#[],{}⟩ rows with
  | none => simp [repack,built] at made
  | some p =>
    simp [repack,built] at made
    subst s
    exact ⟨⟨pack_indexed rows _ _ (by intro i v h; simp at h) built,
      by intro _ i; simp [Summary.read,Root.row]⟩,rfl,rfl⟩

def commitAt (s : Root) (j : Nat) (v : RowId) : Root :=
  {s with serial := s.serial+1, live := s.live.insert j v, edits := s.edits.note j v}

theorem commit_sound (s : Root) (j : Nat) (v : RowId) (safe : s.Sound) : (commitAt s j v).Sound := by
  refine ⟨safe.1,?_⟩
  intro fits i
  change (s.edits.note j v).read (fun n => s.packing.base[n]?) i = _
  rw [note_exact _ _ _ _ _ fits]
  have prev : s.edits ≠ .rebuild := by intro e; simp [commitAt,e,Summary.note] at fits
  rw [safe.2 prev]
  by_cases same : i = j
  · subst i; simp [commitAt,Root.row]
  · simp [commitAt,Root.row,Std.HashMap.getElem?_insert,same,Ne.symm same]

/-- A COW proposal is only effective for this packing after the sole root owner
    installs this child of the actual parent. Notifications carry no authority. -/
def publish (s : Root) (parent : Nat × Nat) (expected fresh : RowId) : Option Root := do
  if parent ≠ (s.generation,s.serial) ∨ branch expected ≠ branch fresh ∨ fresh.version ≤ expected.version then none else
  let j ← s.packing.inverse[branch expected]?
  if s.row j = some expected then some (commitAt s j fresh) else none

theorem publish_sound (s next : Root) (parent : Nat × Nat) (old v : RowId) (ok : s.Sound)
    (made : publish s parent old v = some next) :
    next.Sound ∧ next.generation = s.generation ∧ next.serial = s.serial+1 := by
  unfold publish at made
  split at made
  · contradiction
  · cases atRow : s.packing.inverse[branch old]? with
    | none => simp [atRow] at made
    | some j =>
      simp [atRow] at made
      obtain ⟨_,rfl⟩ := made
      exact ⟨commit_sound _ _ _ ok,rfl,rfl⟩

inductive Binding where
  | patched (base : Array RowId) (edits : Summary)
  | dense (rows : Array (Option RowId))

def Binding.get (b : Binding) (i : Nat) : Option RowId :=
  match b with
  | .patched xs d => d.read (fun n => xs[n]?) i
  | .dense xs => xs[i]?.join

def Root.dense (s : Root) := Array.ofFn (fun i : Fin s.packing.base.size => s.row i)
def Summary.count : Summary → Nat | .clean => 0 | .one .. => 1 | .two .. => 2 | .rebuild => 0

/-- This owner turn captures the newest root. A race between prepare and freeze
    returns none before accessing the proposed payload. baseGeneration names the
    retained template actually offered to Metal in this issuer/device scope. -/
def freeze (s : Root) (observed : Nat × Nat) (baseGeneration slots : Nat) : Option Binding :=
  if observed ≠ (s.generation,s.serial) then none
  else if baseGeneration = s.generation ∧ s.edits ≠ .rebuild ∧ s.edits.count ≤ slots then
    some (.patched s.packing.base s.edits)
  else some (.dense s.dense)

theorem seal_exact (s : Root) (sound : s.Sound) (sample : Nat × Nat) (base slots : Nat)
    (b : Binding) (sealed : freeze s sample base slots = some b) (i : Nat) (visible : i < s.packing.base.size) :
    b.get i = s.row i := by
  unfold freeze at sealed
  split at sealed
  · contradiction
  · split at sealed
    next h => cases sealed; exact sound.2 h.2.1 i
    next => cases sealed; simp [Binding.get,Root.dense,visible]

theorem missed_parent_retries (s : Root) (stale : Nat × Nat) (different : stale ≠ (s.generation,s.serial))
    (base slots : Nat) : freeze s stale base slots = none := by simp [freeze,different]

theorem two_commits (s : Root) (clean : s.edits = .clean) (a b : Nat) (u v : RowId)
    (distinct : b ≠ a) :
    let after := commitAt (commitAt s a u) b v
    after.edits = .two a u b v ∧ after.generation = s.generation ∧
    freeze after (s.generation,s.serial+2) s.generation 2 = some (.patched s.packing.base (.two a u b v)) := by
  simp [commitAt,clean,Summary.note,distinct,freeze,Summary.count]

theorem current_cut_decision (s : Root) (base slots : Nat) :
    (freeze s (s.generation,s.serial) base slots = some (.patched s.packing.base s.edits) ↔
      base = s.generation ∧ s.edits ≠ .rebuild ∧ s.edits.count ≤ slots) ∧
    (freeze s (s.generation,s.serial) base slots = some (.dense s.dense) ↔
      ¬ (base = s.generation ∧ s.edits ≠ .rebuild ∧ s.edits.count ≤ slots)) := by
  by_cases eligible : base = s.generation ∧ s.edits ≠ .rebuild ∧ s.edits.count ≤ slots <;>
    simp [freeze,eligible]

/-- A mailbox-only selector with the same observation on two histories
    cannot return the two different correct row versions at a hidden ordinal. -/
theorem hint_cannot_identify_hidden_edit {Hint : Type} (choose : Hint → Nat → Option RowId)
    (hint : Hint) (i : Nat) (old newer : RowId) (changed : old ≠ newer) :
    ¬ (choose hint i = some old ∧ choose hint i = some newer) := by
  rintro ⟨a,b⟩
  exact changed (Option.some.inj (a.symm.trans b))

/-- The protected immutable root also carries the dense rebuild oracle. Losing
    the summary must change its stamp and clear eligibility until a new pack. -/
def invalidate (s : Root) : Root := {s with edits := .rebuild,serial := s.serial+1}

theorem invalidation_rebuilds (s : Root) (base slots : Nat) :
    freeze (invalidate s) (s.generation,s.serial+1) base slots = some (.dense s.dense) := by
  simp [freeze,invalidate,Root.dense,Root.row]

theorem guarded_point (s : Root) (expected fresh : RowId) (i : Nat)
    (atRank : s.packing.inverse[branch expected]? = some i)
    (current : s.row i = some expected) (same : branch expected = branch fresh)
    (newer : expected.version < fresh.version) :
    publish s (s.generation,s.serial) expected fresh = some (commitAt s i fresh) := by
  simp [publish,atRank,current,← same,Nat.not_le_of_lt newer]

/-- End to end from two branch COWs. The inverse was produced by pack_indexed.
    Each edit checks the old version by one rank lookup. The reference array
    and forall over ordinals appear only in the specification and proof. -/
theorem two_guarded_publications (s : Root) (a b : Nat) (oldA newA oldB newB : RowId)
    (ok : s.Sound) (clean : s.edits = .clean) (distinct : b ≠ a)
    (atA : s.packing.base[a]? = some oldA) (atB : s.packing.base[b]? = some oldB)
    (idA : branch oldA = branch newA) (idB : branch oldB = branch newB)
    (advanceA : oldA.version < newA.version) (advanceB : oldB.version < newB.version) :
    let one := commitAt s a newA
    let both := commitAt one b newB
    publish s (s.generation,s.serial) oldA newA = some one ∧
    publish one (one.generation,one.serial) oldB newB = some both ∧
    freeze both (s.generation,s.serial+2) s.generation 2 =
      some (.patched s.packing.base (.two a newA b newB)) ∧
    ∀ i, (Binding.patched s.packing.base .clean).get i = s.row i ∧
      (Binding.patched s.packing.base (.two a newA b newB)).get i = both.row i := by
  have original (i : Nat) : s.packing.base[i]? = s.row i := by
    simpa [clean,Summary.read] using ok.2 (by simp [clean]) i
  have rowB : (commitAt s a newA).row b = some oldB := by
    simpa [commitAt,Root.row,Std.HashMap.getElem?_insert,Ne.symm distinct] using
      ((original b).symm.trans atB)
  refine ⟨guarded_point s _ _ a (ok.1 _ _ atA) ((original a).symm.trans atA) idA advanceA,
    guarded_point (commitAt s a newA) _ _ b (ok.1 _ _ atB) rowB idB advanceB,
    (two_commits s clean a b newA newB distinct).2.2,?_⟩
  intro i
  have sound := commit_sound (commitAt s a newA) b newB (commit_sound s a newA ok)
  have summary := (two_commits s clean a b newA newB distinct).1
  have eq := sound.2 (by rw [summary]; simp) i
  rw [summary] at eq
  exact ⟨original i,eq⟩


/-- A surviving incarnation is rebound through the captured authoritative root
    when a scheduler proposes a new order. New members supply admitted handles. -/
def admittedRow (s : Root) (offer : RowId) : RowId :=
  ((s.packing.inverse[branch offer]?).bind s.row).getD offer

def changeOrder (s : Root) (offers : List RowId) :=
  repack s.generation s.serial (offers.map (admittedRow s))

inductive Step (s : Root) : Root → Prop
  | cow (parent old new next) (accepted : publish s parent old new = some next) : Step s next
  | order (offers next) (accepted : changeOrder s offers = some next) : Step s next
  | lost : Step s (invalidate s)

theorem step_integrity (s t : Root) (safe : s.Sound) (step : Step s t) :
    t.Sound ∧ s.generation ≤ t.generation ∧
    (s.generation = t.generation → s.packing.base = t.packing.base) := by
  cases step with
  | cow parent old new next h =>
    have sound := (publish_sound _ _ _ _ _ safe h).1
    unfold publish at h
    split at h
    · contradiction
    · cases rank : s.packing.inverse[branch old]? with
      | none => simp [rank] at h
      | some j => simp [rank] at h; obtain ⟨_,rfl⟩ := h; exact ⟨sound,Nat.le_refl _,fun _ => rfl⟩
  | order offers next h =>
    obtain ⟨sound,g,_⟩ := repack_sound _ _ _ _ h
    exact ⟨sound,by omega,by omega⟩
  | lost => exact ⟨⟨safe.1,by simp [invalidate]⟩,Nat.le_refl _,fun _ => rfl⟩

inductive History (s : Root) : Root → Prop
  | start : History s s
  | advance {u v} (past : History s u) (step : Step u v) : History s v

/-- Generation equality entails the original order across all admitted traces,
    including reorder-then-reorder-back. Lost coverage cannot re-enter the fast
    path until a new packing establishes a fresh baseline. -/
theorem history_integrity (s t : Root) (initial : s.Sound) (history : History s t) :
    t.Sound ∧ s.generation ≤ t.generation ∧
    (s.generation = t.generation → s.packing.base = t.packing.base) := by
  induction history with
  | start => exact ⟨initial,Nat.le_refl _,fun _ => rfl⟩
  | advance past step ih =>
    obtain ⟨prev,lo,prior⟩ := ih
    obtain ⟨ok,hi,here⟩ := step_integrity _ _ prev step
    exact ⟨ok,Nat.le_trans lo hi,fun eq => (prior (by omega)).trans (here (by omega))⟩

end Kontinuum.PackedRowPublication
