/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Gate-1 Standalone Zero-Import Lean 4 Safety Proof for
  Single-Writer Kernel-Locked Graceful Drain & Live Checkpoint Handoff Engine
  (`Runtime.emmu +graceful-drain-checkpoint`).

  Zero digits in filename, namespace, types, definitions, and theorem names.
  Mirrors `csrc/include/kont_emmu_graceful_drain_checkpoint.h` 1-to-1.
-/

namespace Kontinuum.EmmuGracefulDrainCheckpointSafety

inductive DrainState where
  | active
  | draining
  | sealed
  | stopped
  deriving DecidableEq, Repr

inductive HttpOutcome where
  | ok
  | badRequest
  | conflict
  | unprocessable
  | serviceUnavailable
  deriving DecidableEq, Repr

inductive AdmissionCode where
  | admitOk
  | rejectDraining
  | rejectStopped
  | rejectLockNotHeld
  | rejectStaleEpoch
  | rejectInvalidState
  deriving DecidableEq, Repr

inductive HandoffStatus where
  | handoffOk
  | sealMismatch
  | staleEpoch
  | stateNotSealed
  | unsealedSessions
  | leakedHandles
  | dirMismatch
  | invalid
  deriving DecidableEq, Repr

def drainRank : DrainState → Nat
  | DrainState.active   => 0
  | DrainState.draining => 1
  | DrainState.sealed   => 2
  | DrainState.stopped  => 3

structure LifecycleState where
  drainState         : DrainState
  lockHeld           : Bool
  writerFenceEpoch   : Nat
  inflightWaves      : Nat
  activeBankSlots    : Nat
  openSiliconHandles : Nat
  deriving DecidableEq, Repr

structure TransitionResult where
  admitted   : Bool
  nextState  : DrainState
  httpStatus : HttpOutcome
  code       : AdmissionCode
  policyBits : Nat
  deriving DecidableEq, Repr

structure HandoffTicket where
  magicValid               : Bool
  versionValid             : Bool
  sourceDrainState         : DrainState
  sourceFenceEpoch         : Nat
  targetMinEpoch           : Nat
  sealedSessionsCount      : Nat
  quarantinedSessionsCount : Nat
  remainingActiveSlots     : Nat
  remainingOpenHandles     : Nat
  remainingInflightWaves   : Nat
  directoryDigest          : Nat
  sealMatch                : Bool
  deriving DecidableEq, Repr

structure HandoffVerifyResult where
  admitted         : Bool
  status           : HandoffStatus
  httpStatus       : HttpOutcome
  targetFenceEpoch : Nat
  policyBits       : Nat
  deriving DecidableEq, Repr

def admitRequest (st : LifecycleState) (isNewStart : Bool) (reqFenceEpoch : Nat) : TransitionResult :=
  match st.drainState with
  | DrainState.sealed | DrainState.stopped =>
      { admitted := false, nextState := st.drainState,
        httpStatus := HttpOutcome.serviceUnavailable,
        code := AdmissionCode.rejectStopped, policyBits := 0 }
  | DrainState.draining =>
      if !st.lockHeld then
        { admitted := false, nextState := st.drainState,
          httpStatus := HttpOutcome.conflict,
          code := AdmissionCode.rejectLockNotHeld, policyBits := 0 }
      else if st.writerFenceEpoch == 0 || (reqFenceEpoch != 0 && reqFenceEpoch != st.writerFenceEpoch) then
        { admitted := false, nextState := st.drainState,
          httpStatus := HttpOutcome.conflict,
          code := AdmissionCode.rejectStaleEpoch, policyBits := 0 }
      else if isNewStart then
        { admitted := false, nextState := st.drainState,
          httpStatus := HttpOutcome.serviceUnavailable,
          code := AdmissionCode.rejectDraining, policyBits := 0 }
      else
        { admitted := true, nextState := st.drainState,
          httpStatus := HttpOutcome.ok,
          code := AdmissionCode.admitOk, policyBits := 0 }
  | DrainState.active =>
      if !st.lockHeld then
        { admitted := false, nextState := st.drainState,
          httpStatus := HttpOutcome.conflict,
          code := AdmissionCode.rejectLockNotHeld, policyBits := 0 }
      else if st.writerFenceEpoch == 0 || (reqFenceEpoch != 0 && reqFenceEpoch != st.writerFenceEpoch) then
        { admitted := false, nextState := st.drainState,
          httpStatus := HttpOutcome.conflict,
          code := AdmissionCode.rejectStaleEpoch, policyBits := 0 }
      else
        { admitted := true, nextState := st.drainState,
          httpStatus := HttpOutcome.ok,
          code := AdmissionCode.admitOk, policyBits := 0 }

def stepDrainFsm (st : LifecycleState) (target : DrainState) : TransitionResult :=
  match st.drainState, target with
  | DrainState.active, DrainState.draining =>
      if !st.lockHeld then
        { admitted := false, nextState := st.drainState,
          httpStatus := HttpOutcome.conflict,
          code := AdmissionCode.rejectLockNotHeld, policyBits := 0 }
      else if st.writerFenceEpoch == 0 then
        { admitted := false, nextState := st.drainState,
          httpStatus := HttpOutcome.conflict,
          code := AdmissionCode.rejectStaleEpoch, policyBits := 0 }
      else
        { admitted := true, nextState := DrainState.draining,
          httpStatus := HttpOutcome.ok,
          code := AdmissionCode.admitOk, policyBits := 0 }
  | DrainState.draining, DrainState.sealed =>
      if !st.lockHeld then
        { admitted := false, nextState := st.drainState,
          httpStatus := HttpOutcome.conflict,
          code := AdmissionCode.rejectLockNotHeld, policyBits := 0 }
      else if st.writerFenceEpoch == 0 then
        { admitted := false, nextState := st.drainState,
          httpStatus := HttpOutcome.conflict,
          code := AdmissionCode.rejectStaleEpoch, policyBits := 0 }
      else if st.inflightWaves != 0 || st.activeBankSlots != 0 || st.openSiliconHandles != 0 then
        { admitted := false, nextState := st.drainState,
          httpStatus := HttpOutcome.conflict,
          code := AdmissionCode.rejectDraining, policyBits := 0 }
      else
        { admitted := true, nextState := DrainState.sealed,
          httpStatus := HttpOutcome.ok,
          code := AdmissionCode.admitOk, policyBits := 0 }
  | DrainState.sealed, DrainState.stopped =>
      if st.lockHeld then
        { admitted := false, nextState := st.drainState,
          httpStatus := HttpOutcome.conflict,
          code := AdmissionCode.rejectInvalidState, policyBits := 0 }
      else
        { admitted := true, nextState := DrainState.stopped,
          httpStatus := HttpOutcome.ok,
          code := AdmissionCode.admitOk, policyBits := 0 }
  | _, _ =>
      { admitted := false, nextState := st.drainState,
        httpStatus := HttpOutcome.conflict,
        code := AdmissionCode.rejectInvalidState, policyBits := 0 }

def allowFencedWrite (lockHeld : Bool) (writerEpoch committedEpoch : Nat) : Bool :=
  lockHeld && (writerEpoch != 0) && (committedEpoch ≤ writerEpoch)

def verifyHandoffTicket
    (t : HandoffTicket)
    (targetLockHeld : Bool)
    (targetFenceEpoch : Nat)
    (expectedDirDigest : Nat)
    (rehydratedCount : Nat) : HandoffVerifyResult :=
  if !t.magicValid || !t.versionValid then
    { admitted := false, status := HandoffStatus.invalid,
      httpStatus := HttpOutcome.unprocessable,
      targetFenceEpoch := targetFenceEpoch, policyBits := 0 }
  else if t.sourceDrainState != DrainState.sealed then
    { admitted := false, status := HandoffStatus.stateNotSealed,
      httpStatus := HttpOutcome.conflict,
      targetFenceEpoch := targetFenceEpoch, policyBits := 0 }
  else if t.remainingActiveSlots != 0 || t.remainingOpenHandles != 0 || t.remainingInflightWaves != 0 then
    { admitted := false, status := HandoffStatus.leakedHandles,
      httpStatus := HttpOutcome.conflict,
      targetFenceEpoch := targetFenceEpoch, policyBits := 0 }
  else if t.quarantinedSessionsCount > t.sealedSessionsCount then
    { admitted := false, status := HandoffStatus.invalid,
      httpStatus := HttpOutcome.unprocessable,
      targetFenceEpoch := targetFenceEpoch, policyBits := 0 }
  else if t.directoryDigest != expectedDirDigest then
    { admitted := false, status := HandoffStatus.dirMismatch,
      httpStatus := HttpOutcome.conflict,
      targetFenceEpoch := targetFenceEpoch, policyBits := 0 }
  else if !targetLockHeld || t.sourceFenceEpoch == 0 ||
          t.targetMinEpoch ≤ t.sourceFenceEpoch ||
          targetFenceEpoch ≤ t.sourceFenceEpoch ||
          targetFenceEpoch < t.targetMinEpoch then
    { admitted := false, status := HandoffStatus.staleEpoch,
      httpStatus := HttpOutcome.conflict,
      targetFenceEpoch := targetFenceEpoch, policyBits := 0 }
  else if !t.sealMatch then
    { admitted := false, status := HandoffStatus.sealMismatch,
      httpStatus := HttpOutcome.unprocessable,
      targetFenceEpoch := targetFenceEpoch, policyBits := 0 }
  else if rehydratedCount < t.sealedSessionsCount then
    { admitted := false, status := HandoffStatus.unsealedSessions,
      httpStatus := HttpOutcome.conflict,
      targetFenceEpoch := targetFenceEpoch, policyBits := 0 }
  else
    { admitted := true, status := HandoffStatus.handoffOk,
      httpStatus := HttpOutcome.ok,
      targetFenceEpoch := targetFenceEpoch, policyBits := 0 }

-- =========================================================================
-- Standalone Zero-Import Safety Theorems (18 Theorems)
-- =========================================================================

theorem admit_zero_policy_bits (st : LifecycleState) (isNew : Bool) (reqEp : Nat) :
    (admitRequest st isNew reqEp).policyBits = 0 := by
  unfold admitRequest
  cases st.drainState <;> repeat (split <;> try rfl)

theorem step_zero_policy_bits (st : LifecycleState) (target : DrainState) :
    (stepDrainFsm st target).policyBits = 0 := by
  unfold stepDrainFsm
  cases st.drainState <;> cases target <;> repeat (split <;> try rfl)

theorem verify_zero_policy_bits
    (t : HandoffTicket) (lk : Bool) (tEp dDig rCnt : Nat) :
    (verifyHandoffTicket t lk tEp dDig rCnt).policyBits = 0 := by
  unfold verifyHandoffTicket
  repeat (split <;> try rfl)

theorem drain_fsm_strictly_monotone (st : LifecycleState) (target : DrainState)
    (hAdm : (stepDrainFsm st target).admitted = true) :
    drainRank st.drainState < drainRank (stepDrainFsm st target).nextState := by
  unfold stepDrainFsm at hAdm ⊢
  cases hS : st.drainState <;> cases hT : target <;> simp [hS, hT] at hAdm ⊢
  · split at hAdm <;> try contradiction
    split at hAdm <;> try contradiction
    simp [*, drainRank]
  · split at hAdm <;> try contradiction
    split at hAdm <;> try contradiction
    split at hAdm <;> try contradiction
    simp [*, drainRank]
  · split at hAdm <;> try contradiction
    simp [*, drainRank]

theorem drain_fsm_forbids_backward_resurrection (st : LifecycleState) (target : DrainState)
    (hBack : drainRank target ≤ drainRank st.drainState) :
    (stepDrainFsm st target).admitted = false := by
  unfold stepDrainFsm
  cases hS : st.drainState <;> cases hT : target <;>
    simp [hS, hT, drainRank] at hBack ⊢

theorem seal_requires_zero_inflight_and_zero_leaked_handles (st : LifecycleState)
    (hAdm : (stepDrainFsm st DrainState.sealed).admitted = true) :
    st.drainState = DrainState.draining ∧
    st.lockHeld = true ∧
    st.inflightWaves = 0 ∧
    st.activeBankSlots = 0 ∧
    st.openSiliconHandles = 0 := by
  unfold stepDrainFsm at hAdm
  cases hS : st.drainState <;> simp [hS] at hAdm
  split at hAdm
  · contradiction
  · split at hAdm
    · contradiction
    · split at hAdm
      · contradiction
      · rename_i hLk hEp hZero
        have hLkT : st.lockHeld = true := by cases hL : st.lockHeld <;> simp [hL] at hLk ⊢
        simp only [not_or, Decidable.not_not] at hZero
        exact ⟨rfl, hLkT, hZero.1.1, hZero.1.2, hZero.2⟩

theorem stop_requires_lock_released (st : LifecycleState)
    (hAdm : (stepDrainFsm st DrainState.stopped).admitted = true) :
    st.drainState = DrainState.sealed ∧ st.lockHeld = false := by
  unfold stepDrainFsm at hAdm
  cases hS : st.drainState <;> simp [hS] at hAdm
  split at hAdm
  · contradiction
  · rename_i hNLk
    have hF : st.lockHeld = false := by cases hL : st.lockHeld <;> simp [hL] at hNLk ⊢
    exact ⟨rfl, hF⟩

theorem draining_rejects_new_start_fail_closed (st : LifecycleState) (reqEp : Nat)
    (hDr : st.drainState = DrainState.draining) :
    (admitRequest st true reqEp).admitted = false := by
  unfold admitRequest
  rw [hDr]
  simp only []
  repeat (split <;> try rfl)

theorem draining_admits_inflight_resume_with_valid_fence (st : LifecycleState)
    (hDr : st.drainState = DrainState.draining)
    (hLk : st.lockHeld = true)
    (hEp : st.writerFenceEpoch > 0) :
    (admitRequest st false st.writerFenceEpoch).admitted = true ∧
    (admitRequest st false st.writerFenceEpoch).httpStatus = HttpOutcome.ok := by
  unfold admitRequest
  rw [hDr, hLk]
  have hNe : st.writerFenceEpoch ≠ 0 := Nat.ne_of_gt hEp
  simp [hNe]

theorem sealed_or_stopped_rejects_all_requests (st : LifecycleState) (isNew : Bool) (reqEp : Nat)
    (hDone : st.drainState = DrainState.sealed ∨ st.drainState = DrainState.stopped) :
    (admitRequest st isNew reqEp).admitted = false ∧
    (admitRequest st isNew reqEp).httpStatus = HttpOutcome.serviceUnavailable := by
  unfold admitRequest
  rcases hDone with hS | hP
  · rw [hS]; simp
  · rw [hP]; simp

theorem unlocked_writer_always_rejected (st : LifecycleState) (isNew : Bool) (reqEp : Nat)
    (hULk : st.lockHeld = false) :
    (admitRequest st isNew reqEp).admitted = false := by
  unfold admitRequest
  cases st.drainState <;> simp [hULk]

theorem stale_fence_epoch_rejected_conflict (st : LifecycleState) (isNew : Bool) (reqEp : Nat)
    (hAct : st.drainState = DrainState.active)
    (hLk : st.lockHeld = true)
    (hReqPos : reqEp ≠ 0)
    (hMismatch : reqEp ≠ st.writerFenceEpoch) :
    (admitRequest st isNew reqEp).admitted = false ∧
    (admitRequest st isNew reqEp).httpStatus = HttpOutcome.conflict := by
  unfold admitRequest
  rw [hAct, hLk]
  simp [hReqPos, hMismatch]

theorem zombie_writer_blocked_after_epoch_advance (lockHeld : Bool) (writerEp committedEp : Nat)
    (hStale : writerEp < committedEp) :
    allowFencedWrite lockHeld writerEp committedEp = false := by
  unfold allowFencedWrite
  have hNotLe : ¬ (committedEp ≤ writerEp) := Nat.not_le_of_gt hStale
  simp [hNotLe]

theorem zombie_writer_blocked_without_lock (writerEp committedEp : Nat) :
    allowFencedWrite false writerEp committedEp = false := by
  rfl

theorem handoff_rejects_tampered_seal (t : HandoffTicket) (lk : Bool) (tEp dDig rCnt : Nat)
    (hBadSeal : t.sealMatch = false) :
    (verifyHandoffTicket t lk tEp dDig rCnt).admitted = false := by
  unfold verifyHandoffTicket
  simp [hBadSeal]
  repeat (split <;> try rfl)

theorem handoff_rejects_leaked_handles_or_slots (t : HandoffTicket) (lk : Bool) (tEp dDig rCnt : Nat)
    (hLeak : t.remainingActiveSlots ≠ 0 ∨ t.remainingOpenHandles ≠ 0 ∨ t.remainingInflightWaves ≠ 0) :
    (verifyHandoffTicket t lk tEp dDig rCnt).admitted = false := by
  unfold verifyHandoffTicket
  split
  · rfl
  · split
    · rfl
    · split
      · rfl
      · rename_i hNoLeak
        exfalso
        simp only [Bool.or_eq_true, bne_iff_ne, ne_eq, not_or, Decidable.not_not] at hNoLeak
        rcases hLeak with hA | hB | hC
        · exact hA hNoLeak.1.1
        · exact hB hNoLeak.1.2
        · exact hC hNoLeak.2

theorem handoff_requires_strict_epoch_advance (t : HandoffTicket) (lk : Bool) (tEp dDig rCnt : Nat)
    (hAdm : (verifyHandoffTicket t lk tEp dDig rCnt).admitted = true) :
    lk = true ∧
    t.sourceDrainState = DrainState.sealed ∧
    t.sourceFenceEpoch < tEp ∧
    t.sealMatch = true ∧
    t.sealedSessionsCount ≤ rCnt := by
  unfold verifyHandoffTicket at hAdm
  split at hAdm; · contradiction
  split at hAdm; · contradiction
  split at hAdm; · contradiction
  split at hAdm; · contradiction
  split at hAdm; · contradiction
  split at hAdm; · contradiction
  split at hAdm; · contradiction
  split at hAdm; · contradiction
  rename_i _ hSt _ _ _ hEp hSeal hRehyd
  have hStEq : t.sourceDrainState = DrainState.sealed := by
    simp only [bne_iff_ne, ne_eq, Decidable.not_not] at hSt
    exact hSt
  have hSealT : t.sealMatch = true := by
    cases hSM : t.sealMatch <;> simp [hSM] at hSeal ⊢
  have hRehLe : t.sealedSessionsCount ≤ rCnt := Nat.not_lt.mp hRehyd
  simp only [Bool.or_eq_true, Bool.not_eq_true', decide_eq_true_eq, not_or] at hEp
  have hLkT : lk = true := by
    cases hL : lk <;> simp [hL] at hEp ⊢
  have hGt : t.sourceFenceEpoch < tEp := Nat.lt_of_not_ge hEp.1.2
  exact ⟨hLkT, hStEq, hGt, hSealT, hRehLe⟩

theorem handoff_valid_ticket_succeeds
    (t : HandoffTicket) (tEp dDig rCnt : Nat)
    (hMag : t.magicValid = true)
    (hVer : t.versionValid = true)
    (hSealed : t.sourceDrainState = DrainState.sealed)
    (hSlots : t.remainingActiveSlots = 0)
    (hHandles : t.remainingOpenHandles = 0)
    (hInflight : t.remainingInflightWaves = 0)
    (hQuar : t.quarantinedSessionsCount ≤ t.sealedSessionsCount)
    (hDir : t.directoryDigest = dDig)
    (hSrcPos : t.sourceFenceEpoch > 0)
    (hMinGt : t.sourceFenceEpoch < t.targetMinEpoch)
    (hTgtGe : t.targetMinEpoch ≤ tEp)
    (hSeal : t.sealMatch = true)
    (hRehyd : t.sealedSessionsCount ≤ rCnt) :
    (verifyHandoffTicket t true tEp dDig rCnt).admitted = true ∧
    (verifyHandoffTicket t true tEp dDig rCnt).status = HandoffStatus.handoffOk := by
  unfold verifyHandoffTicket
  have hSrcNe : (t.sourceFenceEpoch == 0) = false := by simp [Nat.ne_of_gt hSrcPos]
  have hNotMinLe : ¬ (t.targetMinEpoch ≤ t.sourceFenceEpoch) := Nat.not_le_of_gt hMinGt
  have hNotTgtLe : ¬ (tEp ≤ t.sourceFenceEpoch) := Nat.not_le_of_gt (Nat.lt_of_lt_of_le hMinGt hTgtGe)
  have hNotTgtLt : ¬ (tEp < t.targetMinEpoch) := Nat.not_lt_of_ge hTgtGe
  have hNotQGt : ¬ (t.quarantinedSessionsCount > t.sealedSessionsCount) := Nat.not_lt_of_ge hQuar
  have hNotRehLt : ¬ (rCnt < t.sealedSessionsCount) := Nat.not_lt_of_ge hRehyd
  simp [hMag, hVer, hSealed, hSlots, hHandles, hInflight, hNotQGt, hDir,
        hSrcNe, hNotMinLe, hNotTgtLe, hNotTgtLt, hSeal, hNotRehLt]

end Kontinuum.EmmuGracefulDrainCheckpointSafety
