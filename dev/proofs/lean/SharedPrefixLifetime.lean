-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ShardTicketPublication

namespace Kontinuum.SharedPrefixLifetime
open ShardTicketPublication (Page)

/-- The immutable descriptor belongs to one arena incarnation and state
    layout. Each page carries its allocation generation. A handle is never
    reused for a different descriptor at the same generation. -/
structure Key where
  scope : Nat
  arena : Nat
  device : Nat
  abi : Nat
  generation : Nat
  layout : Nat
  descriptor : Nat
  deriving DecidableEq, Hashable

/-- Rows keep their individual output/mask/attempt bindings. Only read lifetime
    for one sealed backing until one exact command fence can be interned. -/
abbrev NativeCommand := Nat × Nat × Nat  -- physical queue instance, slot, epoch
abbrev PinKey := NativeCommand × Key

def commandPins (rowReads : List PinKey) := ContinuationRegionDemand.distinct rowReads

theorem exact_command_pins (rowReads : List PinKey) (k : PinKey) :
    (k ∈ commandPins rowReads ↔ k ∈ rowReads) ∧ (commandPins rowReads).Nodup := by
  exact ⟨by simpa [commandPins,ContinuationRegionDemand.distinct] using
    ContinuationRegionDemand.firstVisits_mem (∅ : Std.HashSet PinKey) rowReads k,
    ContinuationRegionDemand.firstVisits_nodup _ _⟩

inductive Owner where
  | sequence (branch incarnation : Nat)
  | continuation (branch incarnation waitGeneration : Nat)
  | device (command : NativeCommand)
  deriving DecidableEq

structure Holder where
  owner : Owner
  serial : Nat
  deriving DecidableEq

structure Family where
  key : Key
  pages : List Page
  holders : List Holder

/-- The backing service retains its high-water mark across actor takeover.
    Reacquiring by the same logical owner mints a different immutable lease. -/
structure Issuer where
  family : Family
  high : Nat

def attach (s : Issuer) (k : Key) (who : Owner) : Option (Issuer × Holder) :=
  if k = s.family.key ∧ !s.family.holders.isEmpty then
    let h : Holder := ⟨who,s.high+1⟩
    some (⟨{s.family with holders := h :: s.family.holders},s.high+1⟩,h)
  else none

theorem fork_keeps_directory (s : Issuer) (who : Owner) (live : s.family.holders.isEmpty = false) :
    ∃ next h, attach s s.family.key who = some (next,h) ∧ next.family.pages = s.family.pages ∧
      next.family.key = s.family.key ∧ h ∈ next.family.holders ∧
      (∀ old : Holder, old.serial ≤ s.high → h ≠ old) := by
  let h : Holder := ⟨who,s.high+1⟩
  refine ⟨⟨{s.family with holders := h :: s.family.holders},s.high+1⟩,h,by simp [attach,h,live],rfl,rfl,by simp,?_⟩
  intro old bound eq
  have := congrArg Holder.serial eq
  change s.high+1 = old.serial at this
  omega

/-- For one frozen prefix, each endpoint drops its *original* lease.
    A detached list owns the final page-edge walk. The physical allocator
    still checks other page owners and pins before recycling. -/
def drop (s : Family) (k : Key) (h : Holder) : Family × List Page :=
  if k = s.key ∧ h ∈ s.holders then
    let left := s.holders.erase h
    (⟨s.key,if left.isEmpty then [] else s.pages,left⟩,if left.isEmpty then s.pages else [])
  else (s,[])

theorem foreign_generation (s : Family) (k : Key) (h : Holder) (different : k ≠ s.key) :
    drop s k h = (s,[]) := by simp [drop,different]

theorem peer_keeps_pages (s : Family) (h other : Holder) (different : other ≠ h)
    (peer : other ∈ s.holders) :
    (drop s s.key h).2 = [] ∧ (drop s s.key h).1.pages = s.pages ∧
      other ∈ (drop s s.key h).1.holders := by
  have keep : other ∈ s.holders.erase h := (List.mem_erase_of_ne different).2 peer
  have nonempty : (s.holders.erase h).isEmpty = false := by
    cases e : s.holders.erase h <;> simp_all
  by_cases present : h ∈ s.holders <;> simp [drop,present,peer,keep,nonempty]

theorem last_holder (k : Key) (pages : List Page) (h : Holder) :
    drop ⟨k,pages,[h]⟩ k h = (⟨k,[],[]⟩,pages) ∧
    drop ⟨k,[],[]⟩ k h = (⟨k,[],[]⟩,[]) := by simp [drop]

def drain (s : Family) : List (Key × Holder) → Family × List Page
  | [] => (s,[])
  | (k,h) :: xs =>
    let (next,edges) := drop s k h
    let (last,rest) := drain next xs
    (last,edges ++ rest)

theorem all_holders_release (k : Key) (pages : List Page) (h : Holder) (others : List Holder) :
    drain ⟨k,pages,h :: others⟩ ((h :: others).map (fun who => (k,who))) = (⟨k,[],[]⟩,pages) := by
  induction others generalizing h with
  | nil => simp [drain,drop]
  | cons j rest ih => simpa [drain,drop] using ih j

/-- Even with replays or arbitrary ordering there is at most one transfer
    of the entire leaf list. A surviving holder retains the whole list. -/
theorem edges_once (s : Family) (xs : List (Key × Holder)) :
    let last := drain s xs
    (last.1.pages = s.pages ∧ last.2 = []) ∨ (last.1.pages = [] ∧ last.2 = s.pages) := by
  induction xs generalizing s with
  | nil => exact Or.inl ⟨rfl,rfl⟩
  | cons x xs ih =>
    obtain ⟨k,h⟩ := x
    by_cases valid : k = s.key ∧ h ∈ s.holders
    · cases e : (s.holders.erase h).isEmpty with
      | false => simpa [drain,drop,valid,e] using ih ⟨s.key,s.pages,s.holders.erase h⟩
      | true =>
        rcases ih ⟨s.key,[],s.holders.erase h⟩ with a | a <;>
          right <;> simp [drain,drop,valid,e,a.1,a.2]
    · simpa [drain,drop,valid] using ih s

/-- A sibling reads the frozen directory. The writer can install a private
    page at one logical position while all other positions still resolve
    as in the original materialized table. -/
def lookup (base : List Page) (override : Option (Nat × Page)) (i : Nat) : Option Page :=
  match override with
  | none => base[i]?
  | some (j,p) => if i = j then some p else base[i]?

theorem fork_and_detach (base : List Page) (i j : Nat) (fresh : Page) (inside : j < base.length) :
    lookup base none i = base[i]? ∧ lookup base (some (j,fresh)) i = (base.set j fresh)[i]? := by
  by_cases same : i = j <;> simp [lookup,same,List.getElem?_set,inside] <;> grind

/-- A physical leaf can have just the frozen directory as its sole direct
    owner even when multiple logical views and a parked continuation exist. -/
def writeWord (heap : Page → Nat → Nat) (source dest : Page) (pos value : Nat) :=
  fun page i => if page = dest then (if i = pos then value else heap source i) else heap page i

theorem leaf_count_alone_breaks_isolation (heap : Page → Nat → Nat) (base fresh : Page) (pos value : Nat)
    (other : base ≠ fresh) (changed : heap base pos ≠ value) :
    (let directLeafRefs := 1
     let dest := if directLeafRefs ≤ 1 then base else fresh
     writeWord heap base dest pos value base pos ≠ heap base pos) ∧
    (∀ i, writeWord heap base fresh pos value base i = heap base i) ∧
    (∀ i, writeWord heap base fresh pos value fresh i = if i = pos then value else heap base i) := by
  simp [writeWord,other,Ne.symm changed]

/-- Increment and decrement each flat edge per fork, versus one pair of
    root operations per child plus a conservative full promote/dismantle. -/
theorem construction_break_even (forks pages : Nat) :
    2*forks + 2*pages < 2*(forks*pages) ↔ forks + pages < forks*pages := by omega

example : 2*(64*256) = 32768 ∧ 2*64+2*256 = 640 := by decide

/-- Same F distinct sequences in each of R commands, all reading one sealed
    P-page prefix. Counts cover command pins alone. Model a strong middle
    baseline which interns page generations per command. Seq lifetimes and
    the dense GPU ABI page-table writes are common, separately charged work. -/
structure PinWork where
  pageInspectionsAtAcquire : Nat
  leafRefUpdates : Nat
  rootRefUpdates : Nat
  deriving DecidableEq

def flatPins (commands fanout pages : Nat) : PinWork :=
  ⟨commands*fanout*pages,2*(commands*fanout*pages),0⟩
def uniquePagePins (commands fanout pages : Nat) : PinWork :=
  ⟨commands*fanout*pages,2*(commands*pages),0⟩
def directoryPins (commands pages : Nat) : PinWork :=
  ⟨pages,2*pages,2*commands⟩

theorem pin_break_even (commands fanout pages : Nat) :
    (directoryPins commands pages).leafRefUpdates + (directoryPins commands pages).rootRefUpdates <
      (uniquePagePins commands fanout pages).leafRefUpdates ↔ pages + commands < commands*pages := by
  simp [directoryPins,uniquePagePins]; omega

theorem one_command_control :
    flatPins 1 64 256 = ⟨16384,32768,0⟩ ∧
    uniquePagePins 1 64 256 = ⟨16384,512,0⟩ ∧ directoryPins 1 256 = ⟨256,512,2⟩ := by decide

theorem repeated_command_control :
    uniquePagePins 8 64 256 = ⟨131072,4096,0⟩ ∧ directoryPins 8 256 = ⟨256,512,16⟩ := by decide

end Kontinuum.SharedPrefixLifetime
