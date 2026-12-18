/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety Proofs for Single-Source Atomic Lifecycle Latches,
  Canonical Cluster-State Placement, and Canonical Session-DAG Persistence.

  Covers three excised legacy planes:
    1. Native EMMU-KV single-source atomic lifecycle latches:
       `emmu-direct-arena`, `smt-native-index`, `epoch-ring`, and
       `dram-offload-seq` derive every closed/destroyed/committed predicate
       strictly from acquire-ordered atomic latches with zero non-atomic
       shadow boolean fields.
    2. Canonical 16-field `cluster-state` without dead legacy `affinity`
       ABI shadow slot; routing consults monotonic-epoch `AffinityDirectory`.
    3. Canonical multi-branch session-DAG disk loader (`kont-idwr-session-dag-v2`)
       failing closed on legacy single-branch `v1` payloads even under valid
       envelope seals.
-/

import LeanPoo.Object.CodeContractSyntax
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.AtomicLifecycleClusterStateAndTimelineDagSafety

/-! ### Plane 1: Single-Source Atomic Lifecycle Latches -/

structure AtomicLatch where
  word : Nat
deriving Repr, DecidableEq

def latchOpen : AtomicLatch := { word := 0 }

def latchIsSet (l : AtomicLatch) : Bool :=
  l.word != 0

def latchCloseExactOnce (l : AtomicLatch) : AtomicLatch × Bool :=
  if l.word == 0 then ({ word := 1 }, true) else (l, false)

theorem latch_open_not_set : latchIsSet latchOpen = false := rfl

theorem latch_close_exact_once_sets (l : AtomicLatch) :
    latchIsSet (latchCloseExactOnce l).1 = true := by
  unfold latchCloseExactOnce latchIsSet
  by_cases h : l.word = 0
  · simp [h]
  · simp [h]

theorem latch_close_exact_once_winner_iff_open (l : AtomicLatch) :
    (latchCloseExactOnce l).2 = true ↔ latchIsSet l = false := by
  unfold latchCloseExactOnce latchIsSet
  by_cases h : l.word = 0
  · simp [h]
  · simp [h]

theorem latch_close_idempotent_second_loses (l : AtomicLatch) :
    (latchCloseExactOnce (latchCloseExactOnce l).1).2 = false := by
  unfold latchCloseExactOnce
  by_cases h : l.word = 0
  · simp [h]
  · simp [h]

/-- Unified acquire-gated operation admission for native arena, memo-index,
    and epoch-ring handles. Preemption between atomic swap and lock acquisition
    cannot create split-brain because no separate shadow boolean exists. -/
def admitLiveHandleOp (closedLatch : AtomicLatch) (inputsValid : Bool) : Bool :=
  (!latchIsSet closedLatch) && inputsValid

theorem handle_op_fails_closed_immediately_after_atomic_close
    (l : AtomicLatch) (inputsValid : Bool) :
    admitLiveHandleOp (latchCloseExactOnce l).1 inputsValid = false := by
  unfold admitLiveHandleOp
  rw [latch_close_exact_once_sets]
  rfl

/-- DRAM offload sequence lifecycle backed solely by `destroyedB` and `committedB`. -/
structure OffloadSeqLifecycle where
  destroyedB : AtomicLatch
  committedB : AtomicLatch
deriving Repr, DecidableEq

def offloadDestroyed (s : OffloadSeqLifecycle) : Bool :=
  latchIsSet s.destroyedB

def offloadCommitted (s : OffloadSeqLifecycle) : Bool :=
  latchIsSet s.committedB

def offloadCommit (s : OffloadSeqLifecycle) (allSlotsPresent : Bool) :
    OffloadSeqLifecycle × Bool :=
  if (!offloadDestroyed s) && allSlotsPresent then
    let (nextCommit, won) := latchCloseExactOnce s.committedB
    ({ s with committedB := nextCommit }, won)
  else
    (s, false)

def offloadDestroy (s : OffloadSeqLifecycle) : OffloadSeqLifecycle × Bool :=
  let (nextDestroy, won) := latchCloseExactOnce s.destroyedB
  ({ s with destroyedB := nextDestroy }, won)

theorem offload_commit_rejected_when_destroyed
    (s : OffloadSeqLifecycle) (allSlotsPresent : Bool)
    (hDest : offloadDestroyed s = true) :
    (offloadCommit s allSlotsPresent).2 = false := by
  unfold offloadCommit
  simp [hDest]

theorem offload_commit_rejected_after_destroy
    (s : OffloadSeqLifecycle) (allSlotsPresent : Bool) :
    (offloadCommit (offloadDestroy s).1 allSlotsPresent).2 = false := by
  apply offload_commit_rejected_when_destroyed
  unfold offloadDestroy offloadDestroyed
  exact latch_close_exact_once_sets s.destroyedB

theorem offload_commit_exact_once
    (s : OffloadSeqLifecycle) (allSlotsPresent : Bool) :
    (offloadCommit (offloadCommit s allSlotsPresent).1 allSlotsPresent).2 = false := by
  unfold offloadCommit
  by_cases hd : offloadDestroyed s = true
  · simp [hd]
  · by_cases hp : allSlotsPresent = true
    · simp only [hd, Bool.not_false, hp, Bool.and_self, ↓reduceIte]
      have hsub : offloadDestroyed { destroyedB := s.destroyedB, committedB := (latchCloseExactOnce s.committedB).1 } = false := by
        unfold offloadDestroyed at hd ⊢
        exact Bool.eq_false_iff.mpr hd
      simp only [hsub, Bool.not_false, Bool.and_self, ↓reduceIte]
      exact latch_close_idempotent_second_loses s.committedB
    · simp [hp]

theorem offload_destroy_preserves_committed_flag (s : OffloadSeqLifecycle) :
    offloadCommitted (offloadDestroy s).1 = offloadCommitted s := rfl

/-! ### Plane 2: Canonical Cluster-State Affinity Routing (No Dead Shadow Slot) -/

structure AffinityEntry where
  nodeId : Nat
  epoch  : Nat
deriving Repr, DecidableEq

structure CanonicalClusterState where
  clusterEpoch : Nat
  directory    : Option AffinityEntry
deriving Repr, DecidableEq

def lookupAffinityCanonical (st : CanonicalClusterState) : Option Nat :=
  match st.directory with
  | none => none
  | some e => if e.epoch == st.clusterEpoch then some e.nodeId else none

def bumpClusterEpoch (st : CanonicalClusterState) (deadNode : Option Nat) :
    CanonicalClusterState :=
  let nextEpoch := st.clusterEpoch + 1
  let nextDir :=
    match st.directory with
    | none => none
    | some e =>
        match deadNode with
        | some d => if e.nodeId == d then none else some { e with epoch := nextEpoch }
        | none => some { e with epoch := nextEpoch }
  { clusterEpoch := nextEpoch, directory := nextDir }

theorem canonical_affinity_rejects_stale_epoch
    (st : CanonicalClusterState) (e : AffinityEntry)
    (hDir : st.directory = some e) (hStale : e.epoch < st.clusterEpoch) :
    lookupAffinityCanonical st = none := by
  unfold lookupAffinityCanonical
  rw [hDir]
  have hNe : (e.epoch == st.clusterEpoch) = false := by
    apply beq_false_of_ne
    omega
  simp [hNe]

theorem canonical_bump_evicts_dead_node
    (st : CanonicalClusterState) (e : AffinityEntry)
    (hDir : st.directory = some e) :
    lookupAffinityCanonical (bumpClusterEpoch st (some e.nodeId)) = none := by
  unfold bumpClusterEpoch lookupAffinityCanonical
  simp [hDir]

theorem canonical_bump_retains_live_node_at_new_epoch
    (st : CanonicalClusterState) (e : AffinityEntry) (deadId : Nat)
    (hDir : st.directory = some e) (hLive : e.nodeId ≠ deadId) :
    lookupAffinityCanonical (bumpClusterEpoch st (some deadId)) = some e.nodeId := by
  unfold bumpClusterEpoch lookupAffinityCanonical
  have hBeq : (e.nodeId == deadId) = false := beq_false_of_ne hLive
  simp [hDir, hBeq]

/-! ### Plane 3: Canonical Multi-Branch Session-DAG Persistence Loader -/

inductive SnapshotFormatTag where
  | canonicalDagV2
  | legacySingleBranchV1
  | unknownTag
deriving Repr, DecidableEq

structure DiskSnapshotRecord where
  tag           : SnapshotFormatTag
  envelopeValid : Bool
  dagValid      : Bool
deriving Repr, DecidableEq

structure TimelineStoreState where
  closed      : AtomicLatch
  sealRejects : Nat
  diskLoads   : Nat
deriving Repr, DecidableEq

def loadTimelineDiskCanonical
    (st : TimelineStoreState) (rec : DiskSnapshotRecord) :
    TimelineStoreState × Bool :=
  if latchIsSet st.closed then
    (st, false)
  else if rec.envelopeValid && (rec.tag == SnapshotFormatTag.canonicalDagV2) && rec.dagValid then
    ({ st with diskLoads := st.diskLoads + 1 }, true)
  else
    ({ st with sealRejects := st.sealRejects + 1 }, false)

theorem timeline_loader_rejects_legacy_v1_even_if_sealed
    (st : TimelineStoreState) (envOk dagOk : Bool) :
    (loadTimelineDiskCanonical st
      { tag := SnapshotFormatTag.legacySingleBranchV1
        envelopeValid := envOk
        dagValid := dagOk }).2 = false := by
  unfold loadTimelineDiskCanonical
  split <;> simp

theorem timeline_loader_legacy_v1_bumps_rejects_when_open
    (st : TimelineStoreState) (envOk dagOk : Bool)
    (hOpen : latchIsSet st.closed = false) :
    let res := loadTimelineDiskCanonical st
      { tag := SnapshotFormatTag.legacySingleBranchV1
        envelopeValid := envOk
        dagValid := dagOk }
    res.2 = false ∧
    res.1.sealRejects = st.sealRejects + 1 ∧
    res.1.diskLoads = st.diskLoads := by
  dsimp only [loadTimelineDiskCanonical]
  simp [hOpen]

theorem timeline_loader_rejects_tampered_envelope
    (st : TimelineStoreState) (tag : SnapshotFormatTag) (dagOk : Bool) :
    (loadTimelineDiskCanonical st
      { tag := tag, envelopeValid := false, dagValid := dagOk }).2 = false := by
  unfold loadTimelineDiskCanonical
  split <;> simp

theorem timeline_loader_rejects_closed_store
    (st : TimelineStoreState) (rec : DiskSnapshotRecord)
    (hClosed : latchIsSet st.closed = true) :
    loadTimelineDiskCanonical st rec = (st, false) := by
  unfold loadTimelineDiskCanonical
  simp [hClosed]

theorem timeline_loader_admits_canonical_v2_when_open_and_valid
    (st : TimelineStoreState) (hOpen : latchIsSet st.closed = false) :
    let res := loadTimelineDiskCanonical st
      { tag := SnapshotFormatTag.canonicalDagV2
        envelopeValid := true
        dagValid := true }
    res.2 = true ∧
    res.1.diskLoads = st.diskLoads + 1 ∧
    res.1.sealRejects = st.sealRejects := by
  dsimp only [loadTimelineDiskCanonical]
  simp [hOpen]

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: reasoningEvolutionCapacityRebalanceSafetyEntry
  proves: [
    latch_open_not_set,
    latch_close_exact_once_sets,
    latch_close_exact_once_winner_iff_open,
    latch_close_idempotent_second_loses,
    handle_op_fails_closed_immediately_after_atomic_close,
    offload_commit_rejected_when_destroyed
  ]

end Kontinuum.AtomicLifecycleClusterStateAndTimelineDagSafety
