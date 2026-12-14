/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Unbounded Algebraic & Patch-Composition Proof for LockFreeEngineIndexAndTopicDirectory
(`REQ-DELC-67`). Built directly on `tao3k/lean-poo` (`LeanPoo.Proof.Patch`, `LeanPoo.Proof.Batch`).

Strict Division of Labor:
  - Lean 4 (this file): UNBOUNDED COW register/unregister/lookup exactness over
    arbitrary handle counts M, COW-first with POO-slot fallback resolution,
    unbounded out-of-order version-monotone `Patch.composeAll` non-regression
    for both topic-directory cells and affinity-directory versioned tombstone
    cells, plus unbounded monotonic epoch advancement.
  - Quint (`lockfree_engine_index_and_topic_directory_spec.qnt` +
    `lockfree_engine_index_and_topic_directory_negative_mutants.qnt`):
    BOUNDED concurrent interleavings of register/lookup/unregister, CAS topic
    subscribe/unsubscribe/remove-node, CAS affinity put/delete/evict/epoch-advance,
    multi-slot delayed stale mirrors, and 6 surgical negative mutants.
-/

import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.LockFreeEngineIndexAndTopicDirectory

open LeanPoo.Proof

/-- Functional model of the lock-free COW index `List (Nat × Nat)`. -/
def alistRemove (xs : List (Nat × Nat)) (k : Nat) : List (Nat × Nat) :=
  xs.filter (fun p => p.1 != k)

def alistSet (xs : List (Nat × Nat)) (k v : Nat) : List (Nat × Nat) :=
  (k, v) :: alistRemove xs k

def alistLookup (xs : List (Nat × Nat)) (k : Nat) : Option Nat :=
  (xs.find? (fun p => p.1 == k)).map Prod.snd

/-- Theorem 1: Registering `k -> v` resolves `k` to `some v` in the COW index. -/
theorem cow_register_lookup_exact (xs : List (Nat × Nat)) (k v : Nat) :
    alistLookup (alistSet xs k v) k = some v := by
  simp [alistLookup, alistSet]

/-- Theorem 2: Registering `k -> v` preserves lookup of any distinct handle `k' ≠ k`. -/
theorem cow_register_preserves_other (xs : List (Nat × Nat)) (k k' v : Nat) (hne : k' ≠ k) :
    alistLookup (alistSet xs k v) k' = alistLookup xs k' := by
  have hkb : (k == k') = false := beq_false_of_ne (Ne.symm hne)
  simp only [alistLookup, alistSet, List.find?_cons, hkb]
  congr 1
  induction xs with
  | nil => rfl
  | cons hd tl ih =>
    change List.find? (fun p => p.1 == k') (List.filter (fun p => p.1 != k) (hd :: tl)) =
           List.find? (fun p => p.1 == k') (hd :: tl)
    by_cases h1 : hd.1 = k
    · have hneq : (hd.1 != k) = false := by simp [h1]
      have hne' : (hd.1 == k') = false := by rw [h1]; exact hkb
      simp only [List.filter_cons, hneq, Bool.false_eq_true, ↓reduceIte, List.find?_cons, hne']
      exact ih
    · have hneq : (hd.1 != k) = true := by simp [h1]
      simp only [List.filter_cons, hneq, ↓reduceIte, List.find?_cons]
      by_cases h2 : hd.1 = k'
      · simp [h2]
      · have hb2 : (hd.1 == k') = false := beq_false_of_ne h2
        simp only [hb2]
        exact ih

/-- Theorem 3: Unregistering `k` causes `alistLookup` on `k` to return `none`. -/
theorem cow_unregister_removes_handle (xs : List (Nat × Nat)) (k : Nat) :
    alistLookup (alistRemove xs k) k = none := by
  simp only [alistLookup, Option.map_eq_none_iff, List.find?_eq_none]
  intro p hp
  simp only [alistRemove, List.mem_filter] at hp
  have hne : p.1 ≠ k := by simpa using hp.2
  simp [hne]

/-- Helper lemma: unfolding `Patch.composeAll` one patch at a time via `LeanPoo.Proof.Batch`. -/
theorem patch_composeAll_cons_apply {Slot : Type} {SlotType : Slot → Type}
    [DecidableEq Slot]
    (p : Patch Slot SlotType) (rest : List (Patch Slot SlotType))
    (o : ∀ s : Slot, SlotType s) :
    (Patch.composeAll (p :: rest)).apply o =
    (Patch.composeAll rest).apply (p.apply o) := by
  have hFold := append_composeAll (⟨o, []⟩ : ProofObject Slot SlotType) (p :: rest)
  have ha : (append (⟨o, []⟩ : ProofObject Slot SlotType) (Patch.composeAll (p :: rest))).state =
            ((p :: rest).foldl append ⟨o, []⟩).state :=
    congrArg ProofObject.state hFold
  have hb := append_composeAll (append (⟨o, []⟩ : ProofObject Slot SlotType) p) rest
  have hc : (append (append (⟨o, []⟩ : ProofObject Slot SlotType) p) (Patch.composeAll rest)).state =
            (rest.foldl append (append ⟨o, []⟩ p)).state :=
    congrArg ProofObject.state hb
  simpa [append] using ha.trans hc.symm

/-- Monotonic version-fenced topic cell (`Patch` model over arbitrary sequences). -/
inductive CellSlot where
  | ver
  | activeNodes
  | mutexCount
  deriving DecidableEq, Repr

abbrev CellSlotType : CellSlot → Type
  | .ver         => Nat
  | .activeNodes => Nat
  | .mutexCount  => Nat

abbrev CellState := ∀ s : CellSlot, CellSlotType s
abbrev CellPatch := Patch CellSlot CellSlotType

def mirrorPatch (newVer newNodes : Nat) : CellPatch where
  apply o s :=
    match s with
    | .ver         => if newVer > o .ver then newVer else o .ver
    | .activeNodes => if newVer > o .ver then newNodes else o .activeNodes
    | .mutexCount  => o .mutexCount
  touched := [.ver, .activeNodes]
  frame := by
    intro o s hnot
    cases s <;> simp at hnot ⊢
  obligations := []

/-- Theorem 4 (Unbounded `Patch.composeAll`): Arbitrary out-of-order version mirror
    updates never regress `ver` and strictly keep `mutexCount = 0`. -/
theorem mirror_composeAll_monotone_and_lockfree
    (updates : List (Nat × Nat)) (o : CellState) (hmu : o .mutexCount = 0) :
    let final := (Patch.composeAll (updates.map (fun u => mirrorPatch u.1 u.2))).apply o
    o .ver ≤ final .ver ∧ final .mutexCount = 0 := by
  induction updates generalizing o with
  | nil =>
    exact ⟨Nat.le_refl _, hmu⟩
  | cons u rest ih =>
    have hstep_ver : o .ver ≤ (mirrorPatch u.1 u.2).apply o .ver := by
      simp only [mirrorPatch]
      by_cases hgt : u.1 > o .ver
      · simp [hgt, Nat.le_of_lt hgt]
      · simp [hgt]
    have hstep_mu : (mirrorPatch u.1 u.2).apply o .mutexCount = 0 := by
      simpa [mirrorPatch] using hmu
    have hrec := ih ((mirrorPatch u.1 u.2).apply o) hstep_mu
    dsimp only
    rw [List.map_cons, patch_composeAll_cons_apply]
    exact ⟨Nat.le_trans hstep_ver hrec.1, hrec.2⟩

/-- Theorem 5: COW-first lookup with POO-slot fallback matches `engine-state-index-lookup` 1:1.
    - Explicit COW registration always takes precedence over any POO slot.
    - Unregistered POO objects resolve directly via their POO slot without fallback entries.
    - Unregistered non-POO handles resolve to `none`. -/
def cowFirstLookup (fallback : List (Nat × Nat)) (pooSlot : Option Nat) (k : Nat) : Option Nat :=
  match alistLookup fallback k with
  | some v => some v
  | none   => pooSlot

theorem cow_first_lookup_with_poo_fallback_exact
    (xs : List (Nat × Nat)) (pooSlot : Option Nat) (k v s : Nat) :
    cowFirstLookup (alistSet xs k v) pooSlot k = some v ∧
    cowFirstLookup (alistRemove xs k) (some s) k = some s ∧
    cowFirstLookup (alistRemove xs k) none k = none ∧
    cowFirstLookup [] (some s) k = some s := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · simp [cowFirstLookup, cow_register_lookup_exact]
  · simp [cowFirstLookup, cow_unregister_removes_handle]
  · simp [cowFirstLookup, cow_unregister_removes_handle]
  · simp [cowFirstLookup, alistLookup]

/-- Monotonic version-fenced affinity cell (`Patch` model for `affinity-directory`
    `prefix-ct` mirrors: puts, deletes, evictions with tombstones, and epoch advances). -/
inductive AffinitySlot where
  | ver
  | entry      -- `none` = tombstoned/evicted, `some (owner, epoch)` = live entry
  | mutexCount
  deriving DecidableEq, Repr

abbrev AffinitySlotType : AffinitySlot → Type
  | .ver        => Nat
  | .entry      => Option (Nat × Nat)
  | .mutexCount => Nat

abbrev AffinityState := ∀ s : AffinitySlot, AffinitySlotType s
abbrev AffinityPatch := Patch AffinitySlot AffinitySlotType

def affinityMirrorPatch (newVer : Nat) (newEntry : Option (Nat × Nat)) : AffinityPatch where
  apply o s :=
    match s with
    | .ver        => if newVer > o .ver then newVer else o .ver
    | .entry      => if newVer > o .ver then newEntry else o .entry
    | .mutexCount => o .mutexCount
  touched := [.ver, .entry]
  frame := by
    intro o s hnot
    cases s <;> simp at hnot ⊢
  obligations := []

/-- Theorem 6a (Unbounded `Patch.composeAll`): Arbitrary out-of-order affinity mirror
    updates (puts, deletes, and node-eviction tombstones) never regress `ver` and
    strictly preserve `mutexCount = 0`. -/
theorem affinityMirror_composeAll_monotone_and_lockfree
    (updates : List (Nat × Option (Nat × Nat))) (o : AffinityState) (hmu : o .mutexCount = 0) :
    let final := (Patch.composeAll (updates.map (fun u => affinityMirrorPatch u.1 u.2))).apply o
    o .ver ≤ final .ver ∧ final .mutexCount = 0 := by
  induction updates generalizing o with
  | nil =>
    exact ⟨Nat.le_refl _, hmu⟩
  | cons u rest ih =>
    have hstep_ver : o .ver ≤ (affinityMirrorPatch u.1 u.2).apply o .ver := by
      simp only [affinityMirrorPatch]
      by_cases hgt : u.1 > o .ver
      · simp [hgt, Nat.le_of_lt hgt]
      · simp [hgt]
    have hstep_mu : (affinityMirrorPatch u.1 u.2).apply o .mutexCount = 0 := by
      simpa [affinityMirrorPatch] using hmu
    have hrec := ih ((affinityMirrorPatch u.1 u.2).apply o) hstep_mu
    dsimp only
    rw [List.map_cons, patch_composeAll_cons_apply]
    exact ⟨Nat.le_trans hstep_ver hrec.1, hrec.2⟩

/-- Theorem 6b (Stale-Write & TOCTOU Immunity): Any delayed mirror patch with
    `vOld ≤ o .ver` (whether a delayed `put` after an eviction/delete, or a delayed
    `evict` after a fresh `put` onto a healthy node) is a total no-op. -/
theorem stale_affinity_patch_is_noop
    (o : AffinityState) (vOld : Nat) (payload : Option (Nat × Nat)) (hle : vOld ≤ o .ver) :
    (affinityMirrorPatch vOld payload).apply o = o := by
  funext s
  have hnot : ¬(vOld > o .ver) := Nat.not_lt.mpr hle
  cases s <;> simp [affinityMirrorPatch, hnot]

/-- Theorem 6c (Unbounded Tombstone Seal): Once a key is tombstoned (`o .entry = none`)
    at version `vEvict`, NO arbitrary sequence of delayed writes with versions `≤ vEvict`
    can ever resurrect a dead-node entry or alter `ver`. -/
theorem affinity_tombstone_sealed_against_older_writes
    (updates : List (Nat × Option (Nat × Nat))) (o : AffinityState)
    (htomb : o .entry = none)
    (hall : ∀ u ∈ updates, u.1 ≤ o .ver) :
    let final := (Patch.composeAll (updates.map (fun u => affinityMirrorPatch u.1 u.2))).apply o
    final .ver = o .ver ∧ final .entry = none := by
  induction updates with
  | nil =>
    exact ⟨rfl, htomb⟩
  | cons u rest ih =>
    have hu : u.1 ≤ o .ver := hall u (List.mem_cons_self)
    have hrest : ∀ x ∈ rest, x.1 ≤ o .ver := fun x hx => hall x (List.mem_cons_of_mem u hx)
    dsimp only
    rw [List.map_cons, patch_composeAll_cons_apply]
    rw [stale_affinity_patch_is_noop o u.1 u.2 hu]
    exact ih hrest

/-- Monotonic in-place epoch-advance `Patch` for surviving live affinity entries. -/
def affinityEpochAdvancePatch (newEpoch : Nat) (deadOwner : Option Nat) : AffinityPatch where
  apply o s :=
    match s with
    | .ver        => o .ver
    | .entry      =>
        match o .entry with
        | none => none
        | some (owner, ep) =>
            if deadOwner == some owner then some (owner, ep)
            else if newEpoch > ep then some (owner, newEpoch)
            else some (owner, ep)
    | .mutexCount => o .mutexCount
  touched := [.entry]
  frame := by
    intro o s hnot
    cases s <;> simp at hnot ⊢
  obligations := []

/-- Theorem 7 (Unbounded Monotonic Epoch Advance via `Patch.composeAll`):
    Arbitrary sequences of `affinityEpochAdvancePatch` requests:
      1. Preserve `mutexCount = 0` and `ver`.
      2. Never resurrect a tombstoned (`none`) entry.
      3. Never change owner or regress epoch of any live entry (`ep0 ≤ ep1`). -/
theorem affinity_epoch_advance_monotone
    (advances : List (Nat × Option Nat)) (o : AffinityState) (hmu : o .mutexCount = 0) :
    let final := (Patch.composeAll (advances.map (fun a => affinityEpochAdvancePatch a.1 a.2))).apply o
    final .mutexCount = 0 ∧
    final .ver = o .ver ∧
    (o .entry = none → final .entry = none) ∧
    (∀ owner ep0, o .entry = some (owner, ep0) →
      ∃ ep1, final .entry = some (owner, ep1) ∧ ep0 ≤ ep1) := by
  induction advances generalizing o with
  | nil =>
    refine ⟨hmu, rfl, fun h => h, ?_⟩
    intro owner ep0 h
    exact ⟨ep0, h, Nat.le_refl _⟩
  | cons a rest ih =>
    let o1 := (affinityEpochAdvancePatch a.1 a.2).apply o
    have hmu1 : o1 .mutexCount = 0 := by simpa [o1, affinityEpochAdvancePatch] using hmu
    have hver1 : o1 .ver = o .ver := rfl
    have hrec := ih o1 hmu1
    dsimp only
    rw [List.map_cons, patch_composeAll_cons_apply]
    refine ⟨hrec.1, hrec.2.1.trans hver1, ?_, ?_⟩
    · intro hnone
      have h1 : o1 .entry = none := by simp [o1, affinityEpochAdvancePatch, hnone]
      exact hrec.2.2.1 h1
    · intro owner ep0 hlive
      have hstep : ∃ epMid, o1 .entry = some (owner, epMid) ∧ ep0 ≤ epMid := by
        simp only [o1, affinityEpochAdvancePatch, hlive]
        by_cases hdead : (a.2 == some owner) = true
        · simp [hdead]
        · simp only [hdead, Bool.false_eq_true, ↓reduceIte]
          by_cases hgt : a.1 > ep0
          · exact ⟨a.1, by simp [hgt], Nat.le_of_lt hgt⟩
          · exact ⟨ep0, by simp [hgt], Nat.le_refl _⟩
      rcases hstep with ⟨epMid, hmid, hle1⟩
      rcases hrec.2.2.2 owner epMid hmid with ⟨ep1, hfin, hle2⟩
      exact ⟨ep1, hfin, Nat.le_trans hle1 hle2⟩

#eval IO.println "LEAN_LOCKFREE_ENGINE_TOPIC_OK"

open scoped LeanPoo.Object.CodeContractSyntax in
bind_code_contract realCodeContract
  entry:          Kontinuum.LiveRefutationReceipts.lockfreeTopicAndAffinityDirectoryEntry
  require_probes: [LeanPoo.Object.CodeContractSyntax.boundaryKillProbe "topic-directory:opaque-node-fanout-and-expert-bitmap-affinity",
                   LeanPoo.Object.CodeContractSyntax.concurrencyKillProbe "topic-directory:concurrent-affinity-put-evict-epoch-fence"]
  proves:         [mirror_composeAll_monotone_and_lockfree, affinityMirror_composeAll_monotone_and_lockfree, affinity_tombstone_sealed_against_older_writes, affinity_epoch_advance_monotone]

end Kontinuum.LockFreeEngineIndexAndTopicDirectory
