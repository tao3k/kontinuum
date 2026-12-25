-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ActorOffheapLanePipeline.ProtocolC3AndAdmissionDrainSafety

namespace Kontinuum.ActorOffheapLanePipelineProtocol
open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section E: Unbounded Multi-Waiter Zero-Condvar RX Progress Gate & Dekker Soundness -/

structure RxGateState where
  recvSlabs        : Nat
  closed           : Bool
  rxWakeArmed      : Bool
  busySkipCount    : Nat
  completionPosts  : Nat
  mutexAcquires    : Nat
  deriving Repr

def RxGateInvariant (st : RxGateState) : Prop :=
  st.mutexAcquires = 0 ∧
  (st.closed = true → st.rxWakeArmed = false)

def initRxGate : RxGateState :=
  { recvSlabs := 0
    closed := false
    rxWakeArmed := false
    busySkipCount := 0
    completionPosts := 0
    mutexAcquires := 0 }

def stepRxSealSlab (st : RxGateState) : RxGateState :=
  if st.closed then
    st
  else if st.rxWakeArmed then
    { st with
      recvSlabs := st.recvSlabs + 1
      rxWakeArmed := false
      completionPosts := st.completionPosts + 1 }
  else
    { st with
      recvSlabs := st.recvSlabs + 1
      busySkipCount := st.busySkipCount + 1 }

def stepRxArmWaiter (target : Nat) (st : RxGateState) : RxGateState :=
  if st.closed || st.recvSlabs ≥ target then
    st
  else
    { st with rxWakeArmed := true }

def stepRxClose (st : RxGateState) : RxGateState :=
  if st.closed then
    st
  else
    { st with
      closed := true
      rxWakeArmed := false
      completionPosts := if st.rxWakeArmed then st.completionPosts + 1 else st.completionPosts }

inductive RxGateAction where
  | sealSlab
  | armWaiter (target : Nat)
  | closeServer
  deriving Repr

def applyRxGateAction (st : RxGateState) : RxGateAction → RxGateState
  | .sealSlab         => stepRxSealSlab st
  | .armWaiter target => stepRxArmWaiter target st
  | .closeServer      => stepRxClose st

def runRxGateTrace (st : RxGateState) (acts : List RxGateAction) : RxGateState :=
  acts.foldl applyRxGateAction st

theorem rxSealWhenUnarmedZeroWakeZeroMutex (st : RxGateState)
    (hOpen : st.closed = false)
    (hUnarmed : st.rxWakeArmed = false)
    (hZeroMu : st.mutexAcquires = 0) :
    let stNext := stepRxSealSlab st
    stNext.recvSlabs = st.recvSlabs + 1 ∧
    stNext.completionPosts = st.completionPosts ∧
    stNext.busySkipCount = st.busySkipCount + 1 ∧
    stNext.mutexAcquires = 0 := by
  simp [stepRxSealSlab, hOpen, hUnarmed, hZeroMu]

theorem stepRxGatePreservesInvariant (st : RxGateState) (act : RxGateAction)
    (hInv : RxGateInvariant st) :
    RxGateInvariant (applyRxGateAction st act) := by
  rcases hInv with ⟨hMu, hClosed⟩
  unfold RxGateInvariant
  cases act with
  | sealSlab =>
    dsimp [applyRxGateAction, stepRxSealSlab]
    cases hC : st.closed with
    | true =>
      simp only [ite_true]
      exact ⟨hMu, hClosed⟩
    | false =>
      simp only [Bool.false_eq_true, ite_false]
      cases hA : st.rxWakeArmed with
      | true =>
        simp only [ite_true]
        exact ⟨hMu, fun _ => trivial⟩
      | false =>
        simp only [Bool.false_eq_true, ite_false]
        exact ⟨hMu, fun _ => trivial⟩
  | armWaiter target =>
    dsimp [applyRxGateAction, stepRxArmWaiter]
    by_cases hDone : (st.closed || decide (st.recvSlabs ≥ target)) = true
    · simp only [hDone, ite_true]
      exact ⟨hMu, hClosed⟩
    · simp only [hDone]
      have hOpen : st.closed = false := by
        cases hc : st.closed <;> simp [hc] at hDone ⊢
      exact ⟨hMu, fun h => by rw [hOpen] at h; cases h⟩
  | closeServer =>
    dsimp [applyRxGateAction, stepRxClose]
    cases hC : st.closed with
    | true =>
      simp only [ite_true]
      exact ⟨hMu, hClosed⟩
    | false =>
      simp only [Bool.false_eq_true, ite_false]
      exact ⟨hMu, fun _ => trivial⟩

theorem unboundedRxGateZeroMutexAndCloseClean (acts : List RxGateAction) :
    RxGateInvariant (runRxGateTrace initRxGate acts) := by
  suffices ∀ st, RxGateInvariant st → RxGateInvariant (runRxGateTrace st acts) from
    this initRxGate ⟨rfl, fun h => by cases h⟩
  induction acts with
  | nil => intro st h; exact h
  | cons a rest ih =>
    intro st h
    exact ih (applyRxGateAction st a) (stepRxGatePreservesInvariant st a h)

/-! ## Section F: Unbounded Zero-Thread DirectReplyPeer Dual-Slot Pair Gather -/

def dualSlotIndex (stepIdx : Nat) : Nat := stepIdx % 2
def dualSlotNext  (stepIdx : Nat) : Nat := 1 - dualSlotIndex stepIdx

theorem dualSlotDisjointForAllSteps (stepIdx : Nat) :
    dualSlotIndex stepIdx ≠ dualSlotNext stepIdx ∧
    dualSlotIndex stepIdx < 2 ∧
    dualSlotNext stepIdx < 2 := by
  simp only [dualSlotIndex, dualSlotNext]
  omega

structure DualSlotGatherState where
  expectedSeqno   : Nat
  gpuDone         : Bool
  prepDone        : Bool
  remaining       : Nat
  completionPosts : Nat
  staleDrops      : Nat
  dupDrops        : Nat
  deriving Repr

def DualSlotGatherInvariant (st : DualSlotGatherState) : Prop :=
  st.remaining = (if st.gpuDone then 0 else 1) + (if st.prepDone then 0 else 1) ∧
  st.completionPosts = (if st.gpuDone && st.prepDone then 1 else 0)

def initDualSlotGather (seqno : Nat) : DualSlotGatherState :=
  { expectedSeqno := seqno
    gpuDone := false
    prepDone := false
    remaining := 2
    completionPosts := 0
    staleDrops := 0
    dupDrops := 0 }

inductive DualSlotReplySource where
  | gpuLane
  | prepLane
  deriving DecidableEq, Repr

def applyDualSlotDirectReply (st : DualSlotGatherState)
    (src : DualSlotReplySource) (replySeqno : Nat) : DualSlotGatherState :=
  if replySeqno ≠ st.expectedSeqno then
    { st with staleDrops := st.staleDrops + 1 }
  else
    match src with
    | .gpuLane =>
      if st.gpuDone then
        { st with dupDrops := st.dupDrops + 1 }
      else
        let nextRem := st.remaining - 1
        { st with
          gpuDone := true
          remaining := nextRem
          completionPosts := if nextRem = 0 then st.completionPosts + 1 else st.completionPosts }
    | .prepLane =>
      if st.prepDone then
        { st with dupDrops := st.dupDrops + 1 }
      else
        let nextRem := st.remaining - 1
        { st with
          prepDone := true
          remaining := nextRem
          completionPosts := if nextRem = 0 then st.completionPosts + 1 else st.completionPosts }

def runDualSlotReplyTrace (st : DualSlotGatherState)
    (replies : List (DualSlotReplySource × Nat)) : DualSlotGatherState :=
  replies.foldl (fun acc r => applyDualSlotDirectReply acc r.1 r.2) st

theorem stepDualSlotDirectReplyPreservesInvariant
    (st : DualSlotGatherState)
    (src : DualSlotReplySource) (replySeqno : Nat)
    (hInv : DualSlotGatherInvariant st) :
    DualSlotGatherInvariant (applyDualSlotDirectReply st src replySeqno) := by
  rcases hInv with ⟨hRem, hPosts⟩
  unfold DualSlotGatherInvariant
  dsimp [applyDualSlotDirectReply]
  by_cases hSeq : replySeqno ≠ st.expectedSeqno
  · simp only [hSeq]
    exact ⟨hRem, hPosts⟩
  · simp only [hSeq, ite_false]
    cases src with
    | gpuLane =>
      cases hG : st.gpuDone with
      | true =>
        simp only [ite_true]
        simp [hG] at hRem hPosts ⊢
        exact ⟨hRem, hPosts⟩
      | false =>
        cases hP : st.prepDone with
        | true =>
          simp [hG, hP] at hRem hPosts ⊢
          simp [hRem, hPosts]
        | false =>
          simp [hG, hP] at hRem hPosts ⊢
          simp [hRem, hPosts]
    | prepLane =>
      cases hP : st.prepDone with
      | true =>
        simp only [ite_true]
        simp [hP] at hRem hPosts ⊢
        exact ⟨hRem, hPosts⟩
      | false =>
        cases hG : st.gpuDone with
        | true =>
          simp [hG, hP] at hRem hPosts ⊢
          simp [hRem, hPosts]
        | false =>
          simp [hG, hP] at hRem hPosts ⊢
          simp [hRem, hPosts]

theorem unboundedDualSlotDirectReplyExactOnce
    (seqno : Nat) (replies : List (DualSlotReplySource × Nat)) :
    DualSlotGatherInvariant (runDualSlotReplyTrace (initDualSlotGather seqno) replies) := by
  suffices ∀ st, DualSlotGatherInvariant st → DualSlotGatherInvariant (runDualSlotReplyTrace st replies) from
    this (initDualSlotGather seqno) ⟨rfl, rfl⟩
  induction replies with
  | nil => intro st h; exact h
  | cons r rest ih =>
    intro st h
    exact ih (applyDualSlotDirectReply st r.1 r.2)
      (stepDualSlotDirectReplyPreservesInvariant st r.1 r.2 h)

#print axioms directReplyDualSlotWins
#print axioms hotTxAdmissionUpdatePreservesColdSlots
#print axioms unboundedHotOlpPatchesPreserveColdSlots
#print axioms hotOlpStepPreservesRepoZeroCondvarObligation
#print axioms sharedActorLaneTableSingleBuild
#print axioms sharedActorLaneTableWaitFreeHit
#print axioms componentPublicationRejectsAnyInvalidOffheapContract
#print axioms componentPublicationPermanentOnceValid
#print axioms packUnpackAdmissionBijection
#print axioms unboundedTxClientDrainBeforeStopConservation
#print axioms unboundedRxGateZeroMutexAndCloseClean
#print axioms dualSlotDisjointForAllSteps
#print axioms unboundedDualSlotDirectReplyExactOnce


end Kontinuum.ActorOffheapLanePipelineProtocol
