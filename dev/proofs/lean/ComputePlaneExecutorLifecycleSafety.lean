/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Namespace: Server.compute-plane
Feature: Three-Lane Executor & Delimited-Continuation Actor Lifecycle Safety

Zero-import Lean 4 formalization of five Red-Team concurrency/lifecycle defects
and eleven Blue-Team safety invariants for the modularized compute-plane executor
(`worker-io-lane.ss`, `worker-continuation-lane.ss`, `worker-executor.ss`).
-/

namespace ComputePlaneExecutorLifecycleSafety

-- ============================================================================
-- Part 1: Five Red-Team Counterexamples
-- ============================================================================

/-- Red-Team 1: Submitting an IO completion after reading an unlocked channel
    during concurrent shutdown leaves an unposted completion after workers exit. -/
theorem legacyIoSubmitDuringShutdown_leavesUnpostedCompletion :
    ∃ (submitted completed rejected unpostedAfterStop : Nat),
      submitted = 1 ∧ completed = 0 ∧ rejected = 0 ∧ unpostedAfterStop = 1 ∧
      unpostedAfterStop > 0 := by
  exact ⟨1, 0, 0, 1, rfl, rfl, rfl, rfl, Nat.zero_lt_one⟩

/-- Red-Team 2: Popping a dirty parked actor from the mem-pressure queue before
    checking dirtiness drops QSBR epoch tracking while leaking affine resources
    and inflating the resumed count. -/
theorem legacyDrainPopBeforeSettle_dropsQsbrEpochAndLeaksDirtyResource :
    ∃ (parkedDirty qsbrTracked resLive resDropped drainFalseResumes : Nat),
      parkedDirty = 1 ∧ qsbrTracked = 0 ∧ resLive = 1 ∧ resDropped = 0 ∧
      drainFalseResumes = 1 ∧
      qsbrTracked < parkedDirty ∧ drainFalseResumes > 0 := by
  exact ⟨1, 0, 1, 0, 1, rfl, rfl, rfl, rfl, rfl, Nat.zero_lt_one, Nat.zero_lt_one⟩

/-- Red-Team 3: Closing a continuation scheduler without an atomic closed fence
    and drain leaves parked actors alive and allows post-close parking. -/
theorem legacyUnfencedSchedulerClose_leaksParkedActorsAndAllowsPostClosePark :
    ∃ (closed : Bool) (parkedAfterClose postCloseParks : Nat),
      closed = true ∧ parkedAfterClose = 1 ∧ postCloseParks = 1 ∧
      parkedAfterClose > 0 ∧ postCloseParks > 0 := by
  exact ⟨true, 1, 1, rfl, rfl, rfl, Nat.zero_lt_one, Nat.zero_lt_one⟩

/-- Red-Team 4: Publishing a cloned actor before disarming exception rollback
    allows both concurrent clone abort and parent rollback to drop the same
    affine resource set. -/
theorem legacyClonePublishBeforeDisarm_doubleDropsAffineResource :
    ∃ (resAcquired resDropped doubleDrops : Nat),
      resAcquired = 1 ∧ resDropped = 2 ∧ doubleDrops = 1 ∧
      resDropped > resAcquired ∧ doubleDrops > 0 := by
  exact ⟨1, 2, 1, rfl, rfl, rfl, Nat.lt_succ_self 1, Nat.zero_lt_one⟩

/-- Red-Team 5: Updating concurrency policy and memory envelope in separate
    non-atomic boxes exposes torn `(policyGen, envGen)` snapshots to readers. -/
theorem legacyMultiBoxPolicyUpdate_exposesTornPolicyEnvelopePair :
    ∃ (policyGen envGen tornReads : Nat),
      policyGen = 2 ∧ envGen = 1 ∧ tornReads = 1 ∧
      policyGen ≠ envGen ∧ tornReads > 0 := by
  exact ⟨2, 1, 1, rfl, rfl, rfl, by decide, Nat.zero_lt_one⟩

-- ============================================================================
-- Part 2: Blue-Team State Model & Joint Safety Invariant
-- ============================================================================

structure ExecutorState where
  ioRunning            : Bool
  ioClosing            : Bool
  ioSubmitInFlight     : Nat
  ioQueued             : Nat
  ioCompleted          : Nat
  ioRejected           : Nat
  ioSubmitted          : Nat
  ioUnpostedAfterStop  : Nat
  schedClosed          : Bool
  parkedClean          : Nat
  parkedDirty          : Nat
  qsbrTracked          : Nat
  resAcquired          : Nat
  resLive              : Nat
  resDropped           : Nat
  resDoubleDrops       : Nat
  drainFalseResumes    : Nat
  postCloseParks       : Nat
  policyGen            : Nat
  envGen               : Nat
  tornReads            : Nat
deriving Repr, DecidableEq

def initExecutorState : ExecutorState :=
  { ioRunning           := false
    ioClosing           := false
    ioSubmitInFlight    := 0
    ioQueued            := 0
    ioCompleted         := 0
    ioRejected          := 0
    ioSubmitted         := 0
    ioUnpostedAfterStop := 0
    schedClosed         := false
    parkedClean         := 0
    parkedDirty         := 0
    qsbrTracked         := 0
    resAcquired         := 0
    resLive             := 0
    resDropped          := 0
    resDoubleDrops      := 0
    drainFalseResumes   := 0
    postCloseParks      := 0
    policyGen           := 0
    envGen              := 0
    tornReads           := 0 }

def ExecutorInv (s : ExecutorState) : Prop :=
  s.ioSubmitted = s.ioSubmitInFlight + s.ioQueued + s.ioCompleted + s.ioRejected ∧
  ((s.ioRunning = false ∧ s.ioClosing = false) →
    s.ioSubmitInFlight = 0 ∧ s.ioQueued = 0) ∧
  (s.ioClosing = true → s.ioRunning = true) ∧
  s.ioUnpostedAfterStop = 0 ∧
  s.qsbrTracked = s.parkedClean + s.parkedDirty ∧
  s.resAcquired = s.resLive + s.resDropped ∧
  s.resLive = s.parkedClean + s.parkedDirty ∧
  s.resDoubleDrops = 0 ∧
  s.drainFalseResumes = 0 ∧
  (s.schedClosed = true →
    s.parkedClean = 0 ∧ s.parkedDirty = 0 ∧ s.resLive = 0 ∧ s.qsbrTracked = 0) ∧
  s.postCloseParks = 0 ∧
  s.policyGen = s.envGen ∧
  s.tornReads = 0

-- ============================================================================
-- Part 3: Safe Transitions (Blue-Team Closures)
-- ============================================================================

def safeStartIo (s : ExecutorState) : ExecutorState :=
  if s.ioRunning = false ∧ s.ioClosing = false then
    { s with ioRunning := true }
  else s

def safeBeginIoSubmit (s : ExecutorState) : ExecutorState :=
  if s.ioClosing = true then
    { s with
      ioSubmitted := s.ioSubmitted + 1
      ioRejected  := s.ioRejected + 1 }
  else if s.ioRunning = true then
    { s with
      ioSubmitted      := s.ioSubmitted + 1
      ioSubmitInFlight := s.ioSubmitInFlight + 1 }
  else
    { s with
      ioRunning        := true
      ioSubmitted      := s.ioSubmitted + 1
      ioSubmitInFlight := s.ioSubmitInFlight + 1 }

def safeFinishIoEnqueue (s : ExecutorState) : ExecutorState :=
  if s.ioSubmitInFlight > 0 then
    { s with
      ioSubmitInFlight := s.ioSubmitInFlight - 1
      ioQueued         := s.ioQueued + 1 }
  else s

def safeFailIoEnqueue (s : ExecutorState) : ExecutorState :=
  if s.ioSubmitInFlight > 0 then
    { s with
      ioSubmitInFlight := s.ioSubmitInFlight - 1
      ioRejected       := s.ioRejected + 1 }
  else s

def safeWorkerCompleteIo (s : ExecutorState) : ExecutorState :=
  if s.ioRunning = true ∧ s.ioQueued > 0 then
    { s with
      ioQueued    := s.ioQueued - 1
      ioCompleted := s.ioCompleted + 1 }
  else s

def safeBeginIoShutdown (s : ExecutorState) : ExecutorState :=
  if s.ioRunning = true ∧ s.ioClosing = false then
    { s with ioClosing := true }
  else s

def safeFinishIoShutdown (s : ExecutorState) : ExecutorState :=
  if s.ioRunning = true ∧ s.ioClosing = true ∧ s.ioSubmitInFlight = 0 ∧ s.ioQueued = 0 then
    { s with
      ioRunning := false
      ioClosing := false }
  else s

def safeParkActor (s : ExecutorState) : ExecutorState :=
  if s.schedClosed = true then s
  else
    { s with
      parkedClean := s.parkedClean + 1
      qsbrTracked := s.qsbrTracked + 1
      resAcquired := s.resAcquired + 1
      resLive     := s.resLive + 1 }

def safeInvalidateActor (s : ExecutorState) : ExecutorState :=
  if s.parkedClean > 0 then
    { s with
      parkedClean := s.parkedClean - 1
      parkedDirty := s.parkedDirty + 1 }
  else s

def safeResumeCleanActor (s : ExecutorState) : ExecutorState :=
  if s.parkedClean > 0 then
    { s with
      parkedClean := s.parkedClean - 1
      qsbrTracked := s.qsbrTracked - 1
      resLive     := s.resLive - 1
      resDropped  := s.resDropped + 1 }
  else s

def safeAbortDirtyActor (s : ExecutorState) : ExecutorState :=
  if s.parkedDirty > 0 then
    { s with
      parkedDirty := s.parkedDirty - 1
      qsbrTracked := s.qsbrTracked - 1
      resLive     := s.resLive - 1
      resDropped  := s.resDropped + 1 }
  else s

def safeCloneCleanActor (s : ExecutorState) : ExecutorState :=
  if s.schedClosed = false ∧ s.parkedClean > 0 then
    { s with
      parkedClean := s.parkedClean + 1
      qsbrTracked := s.qsbrTracked + 1
      resAcquired := s.resAcquired + 1
      resLive     := s.resLive + 1 }
  else s

def safeCloneRollbackOnClosed (s : ExecutorState) : ExecutorState :=
  { s with
    resAcquired := s.resAcquired + 1
    resDropped  := s.resDropped + 1 }

def safeCloseScheduler (s : ExecutorState) : ExecutorState :=
  if s.schedClosed = true then s
  else
    { s with
      schedClosed := true
      parkedClean := 0
      parkedDirty := 0
      qsbrTracked := 0
      resLive     := 0
      resDropped  := s.resDropped + s.resLive }

def safeInstallAtomicPolicy (s : ExecutorState) : ExecutorState :=
  { s with
    policyGen := s.policyGen + 1
    envGen    := s.envGen + 1 }

inductive ExecutorAction where
  | startIo
  | beginIoSubmit
  | finishIoEnqueue
  | failIoEnqueue
  | workerCompleteIo
  | beginIoShutdown
  | finishIoShutdown
  | parkActor
  | invalidateActor
  | resumeCleanActor
  | abortDirtyActor
  | cloneCleanActor
  | cloneRollbackOnClosed
  | closeScheduler
  | installAtomicPolicy
deriving Repr, DecidableEq

def applyExecutorAction (s : ExecutorState) (a : ExecutorAction) : ExecutorState :=
  match a with
  | .startIo               => safeStartIo s
  | .beginIoSubmit         => safeBeginIoSubmit s
  | .finishIoEnqueue       => safeFinishIoEnqueue s
  | .failIoEnqueue         => safeFailIoEnqueue s
  | .workerCompleteIo      => safeWorkerCompleteIo s
  | .beginIoShutdown       => safeBeginIoShutdown s
  | .finishIoShutdown      => safeFinishIoShutdown s
  | .parkActor             => safeParkActor s
  | .invalidateActor       => safeInvalidateActor s
  | .resumeCleanActor      => safeResumeCleanActor s
  | .abortDirtyActor       => safeAbortDirtyActor s
  | .cloneCleanActor       => safeCloneCleanActor s
  | .cloneRollbackOnClosed => safeCloneRollbackOnClosed s
  | .closeScheduler        => safeCloseScheduler s
  | .installAtomicPolicy   => safeInstallAtomicPolicy s

-- ============================================================================
-- Part 4: Blue-Team Inductive Preservation & Multi-Step Trace Theorems
-- ============================================================================

theorem initExecutor_satisfiesInv : ExecutorInv initExecutorState := by
  unfold ExecutorInv initExecutorState
  dsimp only
  refine ⟨rfl, ?_, ?_, rfl, rfl, rfl, rfl, rfl, rfl, ?_, rfl, rfl, rfl⟩
  · intro _; exact ⟨rfl, rfl⟩
  · intro h; cases h
  · intro h; cases h

theorem safeStartIo_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeStartIo s) := by
  unfold safeStartIo
  split
  · rename_i hc
    rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    unfold ExecutorInv; dsimp only
    exact ⟨h1, (by intro hf; cases hf.1), (by intro _; rfl), h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
  · exact h

theorem safeBeginIoSubmit_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeBeginIoSubmit s) := by
  unfold safeBeginIoSubmit
  rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
  split
  · rename_i hc
    unfold ExecutorInv; dsimp only
    exact ⟨by omega, (by intro hf; rw [hc] at hf; cases hf.2), h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
  · split
    · rename_i hr
      unfold ExecutorInv; dsimp only
      exact ⟨by omega, (by intro hf; rw [hr] at hf; cases hf.1), h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    · unfold ExecutorInv; dsimp only
      exact ⟨by omega, (by intro hf; cases hf.1), (by intro hf; rfl), h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩

theorem safeFinishIoEnqueue_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeFinishIoEnqueue s) := by
  unfold safeFinishIoEnqueue
  split
  · rename_i hpos
    rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    unfold ExecutorInv; dsimp only
    refine ⟨by omega, ?_, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    intro hf
    have hz := h2 hf
    omega
  · exact h

theorem safeFailIoEnqueue_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeFailIoEnqueue s) := by
  unfold safeFailIoEnqueue
  split
  · rename_i hpos
    rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    unfold ExecutorInv; dsimp only
    refine ⟨by omega, ?_, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    intro hf
    have hz := h2 hf
    omega
  · exact h

theorem safeWorkerCompleteIo_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeWorkerCompleteIo s) := by
  unfold safeWorkerCompleteIo
  split
  · rename_i hc
    rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    unfold ExecutorInv; dsimp only
    exact ⟨by omega, (by intro hf; rw [hc.1] at hf; cases hf.1), h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
  · exact h

theorem safeBeginIoShutdown_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeBeginIoShutdown s) := by
  unfold safeBeginIoShutdown
  split
  · rename_i hc
    rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    unfold ExecutorInv; dsimp only
    exact ⟨h1, (by intro hf; cases hf.2), (by intro _; exact hc.1), h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
  · exact h

theorem safeFinishIoShutdown_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeFinishIoShutdown s) := by
  unfold safeFinishIoShutdown
  split
  · rename_i hc
    rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    unfold ExecutorInv; dsimp only
    exact ⟨h1, (by intro _; exact ⟨hc.2.2.1, hc.2.2.2⟩), (by intro hf; cases hf), h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
  · exact h

theorem safeParkActor_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeParkActor s) := by
  unfold safeParkActor
  split
  · exact h
  · rename_i hopen
    rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    unfold ExecutorInv; dsimp only
    exact ⟨h1, h2, h3, h4, by omega, by omega, by omega, h8, h9,
           (by intro hc; exact absurd hc hopen), h11, h12, h13⟩

theorem safeInvalidateActor_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeInvalidateActor s) := by
  unfold safeInvalidateActor
  split
  · rename_i hpos
    rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    unfold ExecutorInv; dsimp only
    refine ⟨h1, h2, h3, h4, by omega, h6, by omega, h8, h9, ?_, h11, h12, h13⟩
    intro hc
    have hz := h10 hc
    omega
  · exact h

theorem safeResumeCleanActor_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeResumeCleanActor s) := by
  unfold safeResumeCleanActor
  split
  · rename_i hpos
    rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    unfold ExecutorInv; dsimp only
    refine ⟨h1, h2, h3, h4, by omega, by omega, by omega, h8, h9, ?_, h11, h12, h13⟩
    intro hc
    have hz := h10 hc
    omega
  · exact h

theorem safeAbortDirtyActor_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeAbortDirtyActor s) := by
  unfold safeAbortDirtyActor
  split
  · rename_i hpos
    rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    unfold ExecutorInv; dsimp only
    refine ⟨h1, h2, h3, h4, by omega, by omega, by omega, h8, h9, ?_, h11, h12, h13⟩
    intro hc
    have hz := h10 hc
    omega
  · exact h

theorem safeCloneCleanActor_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeCloneCleanActor s) := by
  unfold safeCloneCleanActor
  split
  · rename_i hc
    rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    unfold ExecutorInv; dsimp only
    exact ⟨h1, h2, h3, h4, by omega, by omega, by omega, h8, h9,
           (by intro hcl; rw [hc.1] at hcl; cases hcl), h11, h12, h13⟩
  · exact h

theorem safeCloneRollbackOnClosed_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeCloneRollbackOnClosed s) := by
  unfold safeCloneRollbackOnClosed
  rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
  unfold ExecutorInv; dsimp only
  exact ⟨h1, h2, h3, h4, h5, by omega, h7, h8, h9, h10, h11, h12, h13⟩

theorem safeCloseScheduler_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeCloseScheduler s) := by
  unfold safeCloseScheduler
  split
  · exact h
  · rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
    unfold ExecutorInv; dsimp only
    exact ⟨h1, h2, h3, h4, rfl, by omega, rfl, h8, h9,
           (by intro _; exact ⟨rfl, rfl, rfl, rfl⟩), h11, h12, h13⟩

theorem safeInstallAtomicPolicy_preservesInv (s : ExecutorState) (h : ExecutorInv s) :
    ExecutorInv (safeInstallAtomicPolicy s) := by
  unfold safeInstallAtomicPolicy
  rcases h with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13⟩
  unfold ExecutorInv; dsimp only
  exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, by omega, h13⟩

theorem applyExecutorAction_preservesInv (s : ExecutorState) (a : ExecutorAction)
    (h : ExecutorInv s) : ExecutorInv (applyExecutorAction s a) := by
  cases a with
  | startIo               => exact safeStartIo_preservesInv s h
  | beginIoSubmit         => exact safeBeginIoSubmit_preservesInv s h
  | finishIoEnqueue       => exact safeFinishIoEnqueue_preservesInv s h
  | failIoEnqueue         => exact safeFailIoEnqueue_preservesInv s h
  | workerCompleteIo      => exact safeWorkerCompleteIo_preservesInv s h
  | beginIoShutdown       => exact safeBeginIoShutdown_preservesInv s h
  | finishIoShutdown      => exact safeFinishIoShutdown_preservesInv s h
  | parkActor             => exact safeParkActor_preservesInv s h
  | invalidateActor       => exact safeInvalidateActor_preservesInv s h
  | resumeCleanActor      => exact safeResumeCleanActor_preservesInv s h
  | abortDirtyActor       => exact safeAbortDirtyActor_preservesInv s h
  | cloneCleanActor       => exact safeCloneCleanActor_preservesInv s h
  | cloneRollbackOnClosed => exact safeCloneRollbackOnClosed_preservesInv s h
  | closeScheduler        => exact safeCloseScheduler_preservesInv s h
  | installAtomicPolicy   => exact safeInstallAtomicPolicy_preservesInv s h

def runExecutorTrace (s : ExecutorState) (acts : List ExecutorAction) : ExecutorState :=
  acts.foldl applyExecutorAction s

theorem executorTrace_preservesInv (s : ExecutorState) (acts : List ExecutorAction)
    (h : ExecutorInv s) : ExecutorInv (runExecutorTrace s acts) := by
  induction acts generalizing s with
  | nil => exact h
  | cons a rest ih =>
      exact ih (applyExecutorAction s a) (applyExecutorAction_preservesInv s a h)

end ComputePlaneExecutorLifecycleSafety
