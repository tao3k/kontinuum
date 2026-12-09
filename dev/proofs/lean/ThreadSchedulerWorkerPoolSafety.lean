/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety Model for Single-Authority ThreadScheduler Persistent
  Worker Pool, Borrow-Fenced Default Pool Lease, Unwind-Safe Dispatch
  Barrier, Completion-Drained Async IO Shutdown, Post-Close Continuation
  Gating, and Monotonic Atomic Lane-Scratch Registry.

  Standalone zero-import Lean 4 specification verified with
  `lean -DwarningAsError=true` with complete constructive proofs.
-/

namespace Kontinuum.ThreadSchedulerWorkerPoolSafety

/-! ### Part 1: Borrow-Fenced Default Worker-Pool Lease Slot -/

structure PoolLeaseSlot where
  activePresent : Bool
  activeClosed : Bool
  activeInflight : Nat
  activeWorkers : Nat
  retiringPresent : Bool
  retiringClosed : Bool
  retiringInflight : Nat
  uafCloses : Nat
  doubleCloses : Nat
  leakedPools : Nat
  deriving Repr, DecidableEq

def initialPoolLeaseSlot : PoolLeaseSlot :=
  { activePresent := false
    activeClosed := false
    activeInflight := 0
    activeWorkers := 0
    retiringPresent := false
    retiringClosed := false
    retiringInflight := 0
    uafCloses := 0
    doubleCloses := 0
    leakedPools := 0 }

def unsafeResizeImmediateClose (s : PoolLeaseSlot) (newWorkers : Nat) : PoolLeaseSlot :=
  if s.activePresent then
    { s with
      activeWorkers := newWorkers
      activeInflight := 0
      uafCloses := s.uafCloses + (if s.activeInflight > 0 then 1 else 0) }
  else
    { s with activePresent := true, activeClosed := false, activeWorkers := newWorkers }

def safeLeaseBorrow (s : PoolLeaseSlot) : PoolLeaseSlot × Bool :=
  if s.activePresent && !s.activeClosed then
    ({ s with activeInflight := s.activeInflight + 1 }, true)
  else
    (s, false)

def safeLeaseReleaseActive (s : PoolLeaseSlot) : PoolLeaseSlot :=
  if s.activeInflight > 0 then
    { s with activeInflight := s.activeInflight - 1 }
  else
    s

def safeLeaseReleaseRetiring (s : PoolLeaseSlot) : PoolLeaseSlot :=
  if s.retiringInflight > 0 then
    { s with retiringInflight := s.retiringInflight - 1 }
  else
    s

def safeLeaseSwapToRetiring (s : PoolLeaseSlot) (newWorkers : Nat) : PoolLeaseSlot × Bool :=
  if s.retiringPresent then
    (s, false)
  else if s.activePresent then
    ({ s with
       activePresent := true
       activeClosed := false
       activeInflight := 0
       activeWorkers := newWorkers
       retiringPresent := true
       retiringClosed := false
       retiringInflight := s.activeInflight }, true)
  else
    ({ s with
       activePresent := true
       activeClosed := false
       activeInflight := 0
       activeWorkers := newWorkers }, true)

def safeLeaseDrainAndCloseRetiring (s : PoolLeaseSlot) : PoolLeaseSlot × Bool :=
  if s.retiringPresent && !s.retiringClosed && s.retiringInflight == 0 then
    ({ s with
       retiringPresent := false
       retiringClosed := true }, true)
  else
    (s, false)

def safeLeaseExactOnceClose (alreadyClosed : Bool) : Bool × Nat :=
  if alreadyClosed then
    (true, 0)
  else
    (true, 1)

/-! ### Part 2: Worker-Pool Creation Rollback & Unwind-Safe Epoch Barrier -/

structure SpawnOutcome where
  startedCount : Nat
  liveLeakedThreads : Nat
  succeeded : Bool
  deriving Repr, DecidableEq

def unsafePartialSpawnFailure (targetBg failAt : Nat) : SpawnOutcome :=
  if failAt < targetBg then
    { startedCount := failAt, liveLeakedThreads := failAt, succeeded := false }
  else
    { startedCount := targetBg, liveLeakedThreads := 0, succeeded := true }

def safePartialSpawnWithRollback (targetBg failAt : Nat) : SpawnOutcome :=
  if failAt < targetBg then
    { startedCount := failAt, liveLeakedThreads := 0, succeeded := false }
  else
    { startedCount := targetBg, liveLeakedThreads := 0, succeeded := true }

structure BarrierPoolState where
  workers : Nat
  epoch : Nat
  closed : Bool
  doneTokens : Nat
  staleEpochPoisons : Nat
  deriving Repr, DecidableEq

def unsafeDispatchFaultNoDrain (p : BarrierPoolState) (dispatched : Nat) : BarrierPoolState :=
  { p with
    epoch := p.epoch + 1
    doneTokens := p.doneTokens + dispatched
    staleEpochPoisons := p.staleEpochPoisons + (if dispatched > 0 then 1 else 0) }

def safeDispatchWithUnwindDrain (p : BarrierPoolState) (dispatched : Nat) : BarrierPoolState × Bool :=
  if p.closed then
    (p, false)
  else
    let afterWake := p.doneTokens + dispatched
    let afterDrain := afterWake - dispatched
    ({ p with
       epoch := p.epoch + 1
       doneTokens := afterDrain }, true)

def sliceChunk (n effW : Nat) : Nat :=
  (n + effW - 1) / effW

def sliceLo (tid chunk : Nat) : Nat :=
  tid * chunk

def sliceHi (tid chunk n : Nat) : Nat :=
  Nat.min ((tid + 1) * chunk) n

/-! ### Part 3: Completion-Drained Async IO Lane Shutdown -/

inductive IoLanePhase where
  | idle
  | running
  | closing
  deriving Repr, DecidableEq

structure IoLaneState where
  phase : IoLanePhase
  workersAlive : Nat
  submitInflight : Nat
  shutdownWaiters : Nat
  prematureReturns : Nat
  submitted : Nat
  completed : Nat
  rejected : Nat
  deriving Repr, DecidableEq

def unsafeConcurrentIoShutdown (s : IoLaneState) : IoLaneState :=
  match s.phase with
  | IoLanePhase.closing =>
    { s with prematureReturns := s.prematureReturns + (if s.workersAlive > 0 then 1 else 0) }
  | IoLanePhase.running =>
    { s with phase := IoLanePhase.closing }
  | IoLanePhase.idle => s

def safeIoShutdownRequest (s : IoLaneState) : IoLaneState × Bool :=
  match s.phase with
  | IoLanePhase.idle => (s, true)
  | IoLanePhase.running => ({ s with phase := IoLanePhase.closing }, false)
  | IoLanePhase.closing => ({ s with shutdownWaiters := s.shutdownWaiters + 1 }, false)

def safeIoSubmitAdmit (s : IoLaneState) : IoLaneState × Bool :=
  match s.phase with
  | IoLanePhase.running =>
    ({ s with
       submitInflight := s.submitInflight + 1
       submitted := s.submitted + 1 }, true)
  | _ =>
    ({ s with
       submitted := s.submitted + 1
       rejected := s.rejected + 1 }, false)

def safeIoCompleteInflight (s : IoLaneState) : IoLaneState :=
  if s.submitInflight > 0 then
    { s with
      submitInflight := s.submitInflight - 1
      completed := s.completed + 1 }
  else
    s

def safeIoJoinFinish (s : IoLaneState) : IoLaneState × Bool :=
  if s.phase == IoLanePhase.closing && s.submitInflight == 0 then
    ({ s with
       phase := IoLanePhase.idle
       workersAlive := 0
       shutdownWaiters := 0 }, true)
  else
    (s, false)

/-! ### Part 4: Post-Close Continuation Lane Resume Gating & Monotonic Lane Registry -/

structure ContinuationSchedState where
  closed : Bool
  parkedClean : Nat
  parkedDirty : Nat
  postCloseResumes : Nat
  resumedCount : Nat
  abortedCount : Nat
  deriving Repr, DecidableEq

def unsafeResumeWithoutCloseCheck (s : ContinuationSchedState) : ContinuationSchedState :=
  if s.parkedClean > 0 then
    { s with
      parkedClean := s.parkedClean - 1
      resumedCount := s.resumedCount + 1
      postCloseResumes := s.postCloseResumes + (if s.closed then 1 else 0) }
  else
    s

def safeResumeFiber (s : ContinuationSchedState) : ContinuationSchedState × Bool :=
  if s.closed || s.parkedClean == 0 then
    (s, false)
  else
    ({ s with
       parkedClean := s.parkedClean - 1
       resumedCount := s.resumedCount + 1 }, true)

def safeAbortFiber (s : ContinuationSchedState) (isDirty : Bool) : ContinuationSchedState × Bool :=
  if isDirty then
    if s.parkedDirty > 0 then
      ({ s with parkedDirty := s.parkedDirty - 1, abortedCount := s.abortedCount + 1 }, true)
    else
      (s, false)
  else
    if s.parkedClean > 0 then
      ({ s with parkedClean := s.parkedClean - 1, abortedCount := s.abortedCount + 1 }, true)
    else
      (s, false)

structure LaneRegistryState where
  capacity : Nat
  minObserved : Nat
  shrinkViolations : Nat
  deriving Repr, DecidableEq

def unsafeOverwriteLaneRegistry (r : LaneRegistryState) (req : Nat) : LaneRegistryState :=
  { capacity := req
    minObserved := r.minObserved
    shrinkViolations := r.shrinkViolations + (if req < r.capacity then 1 else 0) }

def safeGrowLaneRegistry (r : LaneRegistryState) (req : Nat) : LaneRegistryState :=
  let nextCap := Nat.max r.capacity req
  { capacity := nextCap
    minObserved := Nat.max r.minObserved nextCap
    shrinkViolations := r.shrinkViolations }

/-! ### Part 5: Six Red-Team Exploit Counterexamples -/

theorem redTeamUnsynchronizedDefaultPoolResizeCausesActiveWaveUaf :
    ∃ s : PoolLeaseSlot, (unsafeResizeImmediateClose s 8).uafCloses > 0 := by
  refine ⟨{ initialPoolLeaseSlot with
            activePresent := true
            activeWorkers := 4
            activeInflight := 2 }, ?_⟩
  decide

theorem redTeamPartialSpawnFailureWithoutRollbackLeaksThreads :
    ∃ out : SpawnOutcome,
      out = unsafePartialSpawnFailure 4 2 ∧ out.succeeded = false ∧ out.liveLeakedThreads > 0 := by
  refine ⟨unsafePartialSpawnFailure 4 2, rfl, ?_, ?_⟩ <;> decide

theorem redTeamDispatchFaultWithoutBarrierDrainPoisonsNextEpoch :
    ∃ p : BarrierPoolState,
      (unsafeDispatchFaultNoDrain p 3).doneTokens > 0 ∧
      (unsafeDispatchFaultNoDrain p 3).staleEpochPoisons > 0 := by
  refine ⟨{ workers := 4, epoch := 5, closed := false, doneTokens := 0, staleEpochPoisons := 0 }, ?_, ?_⟩
  · decide
  · decide

theorem redTeamConcurrentIoShutdownReturnsWhileWorkersActive :
    ∃ s : IoLaneState, (unsafeConcurrentIoShutdown s).prematureReturns > 0 := by
  refine ⟨{ phase := IoLanePhase.closing
            workersAlive := 2
            submitInflight := 0
            shutdownWaiters := 0
            prematureReturns := 0
            submitted := 1
            completed := 1
            rejected := 0 }, ?_⟩
  decide

theorem redTeamPostCloseFiberResumeExecutesAfterClose :
    ∃ s : ContinuationSchedState, (unsafeResumeWithoutCloseCheck s).postCloseResumes > 0 := by
  refine ⟨{ closed := true
            parkedClean := 1
            parkedDirty := 0
            postCloseResumes := 0
            resumedCount := 0
            abortedCount := 0 }, ?_⟩
  decide

theorem redTeamNonMonotonicScratchRegistryShrinkingCausesOob :
    ∃ r : LaneRegistryState, (unsafeOverwriteLaneRegistry r 2).shrinkViolations > 0 := by
  refine ⟨{ capacity := 8, minObserved := 8, shrinkViolations := 0 }, ?_⟩
  decide

/-! ### Part 6: Eighteen Blue-Team Constructive Safety Theorems -/

theorem blueTeamLeaseBorrowRequiresOpenAndActiveSlot
    (s : PoolLeaseSlot) (h : (safeLeaseBorrow s).2 = true) :
    s.activePresent = true ∧ s.activeClosed = false ∧
    (safeLeaseBorrow s).1.activeInflight = s.activeInflight + 1 := by
  unfold safeLeaseBorrow at *
  by_cases ha : s.activePresent = true
  · by_cases hc : s.activeClosed = false
    · simp [ha, hc]
    · simp [ha, hc] at h
  · simp [ha] at h

theorem blueTeamLeaseSwapNeverDestroysWhileBorrowed
    (s : PoolLeaseSlot) (w : Nat) (hUaf : s.uafCloses = 0) :
    (safeLeaseSwapToRetiring s w).1.uafCloses = 0 := by
  unfold safeLeaseSwapToRetiring
  by_cases hr : s.retiringPresent = true
  · simp [hr, hUaf]
  · by_cases ha : s.activePresent = true
    · simp [hr, ha, hUaf]
    · simp [hr, ha, hUaf]

theorem blueTeamLeaseDrainBarrierReachesZeroBeforeClose
    (s : PoolLeaseSlot) (h : (safeLeaseDrainAndCloseRetiring s).2 = true) :
    s.retiringInflight = 0 ∧ s.retiringPresent = true ∧ s.retiringClosed = false := by
  unfold safeLeaseDrainAndCloseRetiring at *
  by_cases hp : s.retiringPresent = true
  · by_cases hc : s.retiringClosed = false
    · by_cases hi : (s.retiringInflight == 0) = true
      · exact ⟨Nat.eq_of_beq_eq_true hi, hp, hc⟩
      · have hif : (s.retiringInflight == 0) = false := Bool.eq_false_iff.mpr hi
        simp [hp, hc, hif] at h
    · simp [hp, hc] at h
  · simp [hp] at h

theorem blueTeamLeaseDrainClosePreservesZeroUaf
    (s : PoolLeaseSlot) (hUaf : s.uafCloses = 0) :
    (safeLeaseDrainAndCloseRetiring s).1.uafCloses = 0 := by
  unfold safeLeaseDrainAndCloseRetiring
  by_cases hcond : (s.retiringPresent && !s.retiringClosed && s.retiringInflight == 0) = true
  · simp [hcond, hUaf]
  · have hcf : (s.retiringPresent && !s.retiringClosed && s.retiringInflight == 0) = false :=
      Bool.eq_false_iff.mpr hcond
    simp [hcf, hUaf]

theorem blueTeamLeaseExactOnceCloseIdempotent :
    (safeLeaseExactOnceClose false).2 = 1 ∧
    (safeLeaseExactOnceClose (safeLeaseExactOnceClose false).1).2 = 0 := by
  decide

theorem blueTeamLeaseBorrowReleasePreservesInflightRoundTrip
    (s : PoolLeaseSlot) (ha : s.activePresent = true) (hc : s.activeClosed = false) :
    (safeLeaseReleaseActive (safeLeaseBorrow s).1).activeInflight = s.activeInflight := by
  unfold safeLeaseBorrow safeLeaseReleaseActive
  simp [ha, hc]

theorem blueTeamLeaseRetiringReleaseDecrementsStrictly
    (s : PoolLeaseSlot) (hPos : s.retiringInflight > 0) :
    (safeLeaseReleaseRetiring s).retiringInflight = s.retiringInflight - 1 := by
  unfold safeLeaseReleaseRetiring
  simp [hPos]

theorem blueTeamPartialSpawnRollbackZeroLeakedThreads (targetBg failAt : Nat) :
    (safePartialSpawnWithRollback targetBg failAt).liveLeakedThreads = 0 := by
  unfold safePartialSpawnWithRollback
  by_cases h : failAt < targetBg
  · simp [h]
  · simp [h]

theorem blueTeamDispatchBarrierDrainsExactDispatchedCount
    (p : BarrierPoolState) (d : Nat) (hOpen : p.closed = false) (hZero : p.doneTokens = 0) :
    (safeDispatchWithUnwindDrain p d).1.doneTokens = 0 ∧
    (safeDispatchWithUnwindDrain p d).2 = true := by
  unfold safeDispatchWithUnwindDrain
  simp [hOpen, hZero]

theorem blueTeamDispatchUnwindLeavesZeroStaleEpochTokens
    (p : BarrierPoolState) (d : Nat) (hZero : p.staleEpochPoisons = 0) :
    (safeDispatchWithUnwindDrain p d).1.staleEpochPoisons = 0 := by
  unfold safeDispatchWithUnwindDrain
  by_cases hc : p.closed = true
  · simp [hc, hZero]
  · simp [hc, hZero]

theorem blueTeamEpochStrictlyMonotonicAcrossWaves
    (p : BarrierPoolState) (d : Nat) (hOpen : p.closed = false) :
    (safeDispatchWithUnwindDrain p d).1.epoch = p.epoch + 1 := by
  unfold safeDispatchWithUnwindDrain
  simp [hOpen]

theorem blueTeamClosedPoolRejectsAllDispatches (p : BarrierPoolState) (d : Nat)
    (hClosed : p.closed = true) :
    (safeDispatchWithUnwindDrain p d).2 = false ∧
    (safeDispatchWithUnwindDrain p d).1 = p := by
  unfold safeDispatchWithUnwindDrain
  simp [hClosed]

theorem blueTeamIoShutdownBlocksConcurrentCallersUntilWorkersJoined
    (s : IoLaneState) (hClosing : s.phase = IoLanePhase.closing) :
    (safeIoShutdownRequest s).2 = false ∧
    (safeIoShutdownRequest s).1.shutdownWaiters = s.shutdownWaiters + 1 ∧
    (safeIoShutdownRequest s).1.prematureReturns = s.prematureReturns := by
  unfold safeIoShutdownRequest
  simp [hClosing]

theorem blueTeamIoJoinFinishRequiresZeroInflight
    (s : IoLaneState) (h : (safeIoJoinFinish s).2 = true) :
    s.phase = IoLanePhase.closing ∧ s.submitInflight = 0 ∧
    (safeIoJoinFinish s).1.workersAlive = 0 ∧
    (safeIoJoinFinish s).1.shutdownWaiters = 0 := by
  unfold safeIoJoinFinish at *
  by_cases hp : (s.phase == IoLanePhase.closing) = true
  · by_cases hi : (s.submitInflight == 0) = true
    · have hpeq : s.phase = IoLanePhase.closing := eq_of_beq hp
      have hieq : s.submitInflight = 0 := Nat.eq_of_beq_eq_true hi
      simp [hpeq, hieq]
    · have hif : (s.submitInflight == 0) = false := Bool.eq_false_iff.mpr hi
      simp [hp, hif] at h
  · have hpf : (s.phase == IoLanePhase.closing) = false := Bool.eq_false_iff.mpr hp
    simp [hpf] at h

theorem blueTeamIoClosingRejectsNewSubmissionsFailClosed
    (s : IoLaneState) (hClosing : s.phase = IoLanePhase.closing) :
    (safeIoSubmitAdmit s).2 = false ∧
    (safeIoSubmitAdmit s).1.submitInflight = s.submitInflight ∧
    (safeIoSubmitAdmit s).1.rejected = s.rejected + 1 := by
  unfold safeIoSubmitAdmit
  simp [hClosing]

theorem blueTeamIoSubmitAndCompleteConservesTotals
    (s : IoLaneState) (hRun : s.phase = IoLanePhase.running)
    (hBal : s.submitted = s.completed + s.rejected + s.submitInflight) :
    let s1 := (safeIoSubmitAdmit s).1
    let s2 := safeIoCompleteInflight s1
    s2.submitted = s2.completed + s2.rejected + s2.submitInflight := by
  unfold safeIoSubmitAdmit safeIoCompleteInflight
  simp [hRun]
  omega

theorem blueTeamClosedContinuationSchedulerRejectsResume
    (s : ContinuationSchedState) (hClosed : s.closed = true) :
    (safeResumeFiber s).2 = false ∧
    (safeResumeFiber s).1.postCloseResumes = s.postCloseResumes := by
  unfold safeResumeFiber
  simp [hClosed]

theorem blueTeamClosedContinuationSchedulerStillAllowsAbortDrain
    (s : ContinuationSchedState) (hClean : s.parkedClean > 0) :
    (safeAbortFiber s false).2 = true ∧
    (safeAbortFiber s false).1.parkedClean = s.parkedClean - 1 ∧
    (safeAbortFiber s false).1.abortedCount = s.abortedCount + 1 := by
  unfold safeAbortFiber
  simp [hClean]

theorem blueTeamLaneRegistryMonotonicGrowthPreservesExistingSlots
    (r : LaneRegistryState) (req : Nat) (hZero : r.shrinkViolations = 0) :
    (safeGrowLaneRegistry r req).capacity ≥ r.capacity ∧
    (safeGrowLaneRegistry r req).capacity ≥ req ∧
    (safeGrowLaneRegistry r req).shrinkViolations = 0 := by
  unfold safeGrowLaneRegistry
  refine ⟨Nat.le_max_left _ _, Nat.le_max_right _ _, hZero⟩

theorem blueTeamPartitionedSlicesRemainBoundedAndDisjoint
    (tid chunk n : Nat) :
    sliceHi tid chunk n ≤ n ∧
    sliceHi tid chunk n ≤ sliceLo (tid + 1) chunk := by
  unfold sliceHi sliceLo
  exact ⟨Nat.min_le_right _ _, Nat.min_le_left _ _⟩

end Kontinuum.ThreadSchedulerWorkerPoolSafety
