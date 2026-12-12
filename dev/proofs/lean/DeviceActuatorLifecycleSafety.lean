/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Algebraic, Epoch-Quarantine, Generational-ABA, and Slab-Disjointness
  Proofs for DeviceActuatorLifecycle (`REQ-DELC-58`).

  Strict Division of Labor:
    - Lean 4 (this file, built on `tao3k/lean-poo`): UNBOUNDED invariants over
      arbitrary `Nat` buffer counts, capacities, epochs, generations, byte
      offsets, and `Patch`/`Batch` composition laws.
    - Quint + Apalache BMC (`device_actuator_lifecycle_spec.qnt`): BOUNDED
      concurrent multi-thread interleavings ONLY (zero duplication).
-/

import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch

namespace Kontinuum.DeviceActuatorLifecycleSafety

open LeanPoo.Proof

-- ---------------------------------------------------------------------------
-- 1. Unbounded Epoch-Quiesced Buffer Quarantine (Eliminates In-Flight GPU UAF)
-- ---------------------------------------------------------------------------

inductive SlotLifecycle where
  | free
  | live
  | quarantined (retireEpoch : Nat)
  deriving DecidableEq, Repr

def canReclaimQuarantined (st : SlotLifecycle) (completedEpoch : Nat) : Bool :=
  match st with
  | .quarantined rEp => rEp <= completedEpoch
  | _ => false

theorem quarantine_blocks_reclaim_while_inflight (rEp completedEpoch : Nat)
    (h : completedEpoch < rEp) :
    canReclaimQuarantined (.quarantined rEp) completedEpoch = false := by
  simp [canReclaimQuarantined]
  omega

theorem quarantine_admits_reclaim_once_quiesced (rEp completedEpoch : Nat)
    (h : rEp <= completedEpoch) :
    canReclaimQuarantined (.quarantined rEp) completedEpoch = true := by
  simp [canReclaimQuarantined, h]

theorem live_slot_never_reclaimed_as_quarantine (completedEpoch : Nat) :
    canReclaimQuarantined .live completedEpoch = false := by
  rfl

-- Out-of-order ticket completion safety: completedEpoch is bounded strictly
-- below every remaining active ticket epoch `minActiveEp`.
def advanceCompletedEpoch (oldCompleted minActiveEp : Nat) : Nat :=
  max oldCompleted (minActiveEp - 1)

theorem advance_completed_monotonic (oldCompleted minActiveEp : Nat) :
    oldCompleted <= advanceCompletedEpoch oldCompleted minActiveEp := by
  unfold advanceCompletedEpoch
  exact Nat.le_max_left _ _

theorem advance_completed_never_overtakes_active_ticket
    (oldCompleted minActiveEp : Nat)
    (hOld : oldCompleted < minActiveEp) :
    advanceCompletedEpoch oldCompleted minActiveEp < minActiveEp := by
  simp [advanceCompletedEpoch]
  omega

-- ---------------------------------------------------------------------------
-- 2. Unbounded Generational Handle ABA Immunity & Fail-Closed Dummy Sentinel
-- ---------------------------------------------------------------------------

def dummyHandleSentinel : Nat := 0x0FFFFFFF

structure GenHandle where
  slotId : Nat
  gen    : Nat
  deriving DecidableEq, Repr

def handleValid (h : GenHandle) (curGen : Nat) (isLive : Bool) : Bool :=
  isLive && (h.gen == curGen)

theorem stale_handle_rejected_after_k_recycles
    (slotId oldGen k : Nat) (hk : k > 0) (isLive : Bool) :
    handleValid { slotId := slotId, gen := oldGen } (oldGen + k) isLive = false := by
  cases isLive <;> simp [handleValid] <;> omega

theorem freed_handle_always_rejected (h : GenHandle) (curGen : Nat) :
    handleValid h curGen false = false := by
  simp [handleValid]

def resolveHandleAdmissible (rawIdx cap : Nat) (isLive : Bool) : Bool :=
  if rawIdx == dummyHandleSentinel then true
  else (rawIdx < cap) && isLive

theorem dummy_sentinel_always_admissible (cap : Nat) (isLive : Bool) :
    resolveHandleAdmissible dummyHandleSentinel cap isLive = true := by
  simp [resolveHandleAdmissible]

theorem non_dummy_freed_handle_fail_closed (rawIdx cap : Nat)
    (hNotDummy : rawIdx ≠ dummyHandleSentinel) :
    resolveHandleAdmissible rawIdx cap false = false := by
  simp [resolveHandleAdmissible, hNotDummy]

theorem non_dummy_oob_handle_fail_closed (rawIdx cap : Nat)
    (hNotDummy : rawIdx ≠ dummyHandleSentinel) (hOob : cap <= rawIdx) (isLive : Bool) :
    resolveHandleAdmissible rawIdx cap isLive = false := by
  have hlt : ¬(rawIdx < cap) := Nat.not_lt.mpr hOob
  simp [resolveHandleAdmissible, hNotDummy, hlt]

-- ---------------------------------------------------------------------------
-- 3. Unbounded Dynamic Table Growth (Replaces Static 2048/4096/512/64/16 Caps)
-- ---------------------------------------------------------------------------

def growCapacity (cap : Nat) : Nat :=
  if cap == 0 then 16 else cap * 2

theorem grow_capacity_strictly_increases (cap : Nat) :
    cap < growCapacity cap := by
  unfold growCapacity
  by_cases h : cap = 0
  · subst h; decide
  · have hpos : cap > 0 := Nat.pos_of_ne_zero h
    simp [h]
    omega

theorem grow_capacity_preserves_existing_indices (idx cap : Nat) (h : idx < cap) :
    idx < growCapacity cap :=
  Nat.lt_trans h (grow_capacity_strictly_increases cap)

-- ---------------------------------------------------------------------------
-- 4. Pure-Scheme `DeviceSlab` Sub-Allocation Disjointness & Bounds Safety
-- ---------------------------------------------------------------------------

structure SlabSlice where
  off  : Nat
  size : Nat
  deriving DecidableEq, Repr

def sliceEnd (s : SlabSlice) : Nat := s.off + s.size

def slicesDisjoint (a b : SlabSlice) : Prop :=
  sliceEnd a <= b.off ∨ sliceEnd b <= a.off

def alignUp (x align : Nat) : Nat :=
  if align == 0 then x
  else ((x + align - 1) / align) * align

theorem align_up_ge (x align : Nat) (ha : align > 0) :
    x <= alignUp x align := by
  unfold alignUp
  have hne : (align == 0) = false := by
    simp [Nat.ne_of_gt ha]
  rw [hne]
  simp only [Bool.false_eq_true, ↓reduceIte]
  have h1 := Nat.div_add_mod (x + align - 1) align
  have hmod : (x + align - 1) % align < align := Nat.mod_lt _ ha
  have hmul : align * ((x + align - 1) / align) = ((x + align - 1) / align) * align :=
    Nat.mul_comm _ _
  omega

-- Monotonic bump sub-allocator produces slices strictly disjoint from all
-- prior slices with end <= cursor and strictly within slabCap.
theorem bump_slab_slice_disjoint_from_prior
    (prior : SlabSlice) (cursor align reqBytes slabCap : Nat)
    (ha : align > 0)
    (hPrior : sliceEnd prior <= cursor)
    (hFit : alignUp cursor align + reqBytes <= slabCap) :
    let next : SlabSlice := { off := alignUp cursor align, size := reqBytes }
    slicesDisjoint prior next ∧ sliceEnd next <= slabCap := by
  have hGe : cursor <= alignUp cursor align := align_up_ge cursor align ha
  refine ⟨Or.inl (Nat.le_trans hPrior hGe), ?_⟩
  simpa [sliceEnd] using hFit

-- ---------------------------------------------------------------------------
-- 5. Native `tao3k/lean-poo` Patch/Batch Composition for Actuator Metadata
-- ---------------------------------------------------------------------------

inductive ActuatorMetaSlot where
  | bufCap
  | weightCap
  | psoCap
  | liveBufs
  | quarantined
  | completedEpoch
  deriving Repr, DecidableEq

abbrev ActuatorMetaSlotType : ActuatorMetaSlot → Type
  | .bufCap         => Nat
  | .weightCap      => Nat
  | .psoCap         => Nat
  | .liveBufs       => Nat
  | .quarantined    => Nat
  | .completedEpoch => Nat

abbrev ActuatorMetaState := (s : ActuatorMetaSlot) → ActuatorMetaSlotType s

def recordActuatorMetaPatch (bc wc pc lb q ce : Nat) :
    Patch ActuatorMetaSlot ActuatorMetaSlotType :=
  Patch.setMany
    [ ⟨.bufCap, bc⟩
    , ⟨.weightCap, wc⟩
    , ⟨.psoCap, pc⟩
    , ⟨.liveBufs, lb⟩
    , ⟨.quarantined, q⟩
    , ⟨.completedEpoch, ce⟩ ]

theorem actuator_meta_patch_exact_unbounded
    (st : ActuatorMetaState) (bc wc pc lb q ce : Nat) :
    let st' := (recordActuatorMetaPatch bc wc pc lb q ce).apply st
    st' .bufCap = bc ∧
    st' .weightCap = wc ∧
    st' .psoCap = pc ∧
    st' .liveBufs = lb ∧
    st' .quarantined = q ∧
    st' .completedEpoch = ce := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩ <;>
    simp [recordActuatorMetaPatch, Patch.setMany, Patch.composeAll, Patch.then, Patch.empty, Patch.set]

theorem actuator_meta_patch_batch_fold_sound
    (obj : ProofObject ActuatorMetaSlot ActuatorMetaSlotType)
    (patches : List (Patch ActuatorMetaSlot ActuatorMetaSlotType)) :
    append obj (Patch.composeAll patches) = patches.foldl append obj :=
  append_composeAll obj patches

end Kontinuum.DeviceActuatorLifecycleSafety
