-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import EmmuFederatedFabric.CapabilityCowAndTierConservationSafety

namespace EmmuFederatedFabricSafety

-- ============================================================================
-- Section D: Durable Checkpoint No-Follow & Monotonic Cache Proofs
-- ============================================================================

theorem checkpointReadAcceptsRegularWithinCap (sz cap : Nat) (h : sz ≤ cap) :
    checkpointReadAdmitted FileKind.regular sz cap = true := by
  unfold checkpointReadAdmitted
  simp [h]

theorem checkpointWriteAcceptsAbsentOrRegular :
    checkpointWriteTargetSafe none = true ∧
    checkpointWriteTargetSafe (some FileKind.regular) = true := by
  decide

theorem liveSessionCacheNeverRegressesEpoch (s : CheckpointCacheState) (tenant epoch : Nat)
    (hPres : s.present = true) :
    (updateLiveSessionMonotonic s tenant epoch).epoch ≥ s.epoch := by
  unfold updateLiveSessionMonotonic
  simp only [hPres, Bool.not_true, Bool.false_eq_true, ↓reduceIte]
  split
  · rename_i hCond
    dsimp only
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hCond
    exact hCond.2
  · dsimp only
    omega

theorem liveSessionCacheNeverFlipsTenant (s : CheckpointCacheState) (tenant epoch : Nat)
    (hPres : s.present = true) :
    (updateLiveSessionMonotonic s tenant epoch).tenant = s.tenant := by
  unfold updateLiveSessionMonotonic
  simp only [hPres, Bool.not_true, Bool.false_eq_true, ↓reduceIte]
  split <;> rfl

theorem liveSessionCacheRejectsCrossTenantUpdate (s : CheckpointCacheState) (tenant epoch : Nat)
    (hPres : s.present = true) (hDiff : tenant ≠ s.tenant) :
    (updateLiveSessionMonotonic s tenant epoch).regressRejects = s.regressRejects + 1 := by
  unfold updateLiveSessionMonotonic
  simp [hPres, hDiff]

-- ============================================================================
-- Section E: Deduplicated Evacuation & Tenant-Bound Monotonic Stream Proofs
-- ============================================================================

theorem evacuationDedupConservesRequests (req healthy cap : Nat) :
    let res := planEvacuationDedup req healthy cap
    res.1 + res.2 = req := by
  unfold planEvacuationDedup
  dsimp only
  split <;> omega

theorem evacuationDedupRespectsPhysicalCeiling (req healthy cap : Nat) :
    (planEvacuationDedup req healthy cap).1 ≤ healthy * cap := by
  unfold planEvacuationDedup
  dsimp only
  split <;> omega

theorem streamRegisterBlocksCrossTenantHijack (s : StreamRegistration)
    (tenant term epoch minRet : Nat)
    (hReg : s.registered = true) (hDiff : tenant ≠ s.ownerTenant) :
    (registerStreamGuarded s tenant term epoch minRet).2 = false ∧
    (registerStreamGuarded s tenant term epoch minRet).1.ownerTenant = s.ownerTenant := by
  unfold registerStreamGuarded
  split
  · exact ⟨rfl, rfl⟩
  · simp only [hReg, Bool.not_true, Bool.false_eq_true, ↓reduceIte]
    exact ⟨trivial, trivial⟩

theorem streamRegisterBlocksTermDowngrade (s : StreamRegistration)
    (term epoch minRet : Nat)
    (hReg : s.registered = true) (hLt : term < s.quorumTerm) :
    (registerStreamGuarded s s.ownerTenant term epoch minRet).2 = false ∧
    (registerStreamGuarded s s.ownerTenant term epoch minRet).1.quorumTerm = s.quorumTerm := by
  unfold registerStreamGuarded
  split
  · exact ⟨rfl, rfl⟩
  · simp [hReg, hLt]

theorem streamRegisterMonotonicTerm (s : StreamRegistration) (tenant term epoch minRet : Nat)
    (hReg : s.registered = true) :
    (registerStreamGuarded s tenant term epoch minRet).1.quorumTerm ≥ s.quorumTerm := by
  unfold registerStreamGuarded
  split
  · dsimp only; omega
  · split
    · rename_i hNotReg
      simp [hReg] at hNotReg
    · split
      · dsimp only; omega
      · split
        · dsimp only; omega
        · rename_i hNotDown
          dsimp only
          by_cases hLt : term < s.quorumTerm
          · simp [hLt] at hNotDown
          · omega

theorem streamAppendRespectsMaxChunkSeq (s : StreamRegistration) (h : s.headSeq ≤ s.maxChunkSeq) :
    (appendStreamChunkGuarded s).1.headSeq ≤ s.maxChunkSeq := by
  unfold appendStreamChunkGuarded
  split
  · exact h
  · rename_i hCond
    dsimp only
    by_cases hGe : s.headSeq ≥ s.maxChunkSeq
    · simp [hGe] at hCond
    · omega

theorem streamAppendBlockedWhenQuarantined (s : StreamRegistration) (hQ : s.quarantined = true) :
    appendStreamChunkGuarded s = (s, false) := by
  unfold appendStreamChunkGuarded
  simp [hQ]

-- ============================================================================
-- Section F: Tenant-Isolated Bloom, TTL & Bridge Session Proofs
-- ============================================================================

theorem bloomZeroTenantRejectedWithoutMutation (m : TenantBloomMesh) (w : Nat) :
    (registerLocalPrefixIsolated m 0 w).2 = false ∧
    (registerLocalPrefixIsolated m 0 w).1.tenantABits = m.tenantABits ∧
    (registerLocalPrefixIsolated m 0 w).1.tenantBBits = m.tenantBBits := by
  unfold registerLocalPrefixIsolated
  simp

theorem bloomTenantAUpdatePreservesTenantBIsolation (m : TenantBloomMesh) (w : Nat) :
    (registerLocalPrefixIsolated m 1 w).1.tenantBBits = m.tenantBBits := by
  unfold registerLocalPrefixIsolated
  simp

theorem bloomTenantBUpdatePreservesTenantAIsolation (m : TenantBloomMesh) (w : Nat) :
    (registerLocalPrefixIsolated m 2 w).1.tenantABits = m.tenantABits := by
  unfold registerLocalPrefixIsolated
  simp

theorem gossipAdmitRejectsZeroTtl (sentMs nowMs : Nat) :
    admitGossipTimestampSafe sentMs nowMs 0 = false := by
  unfold admitGossipTimestampSafe
  simp

theorem gossipAdmitRejectsFutureTimestamp (sentMs nowMs ttlMs : Nat) (h : nowMs < sentMs) :
    admitGossipTimestampSafe sentMs nowMs ttlMs = false := by
  unfold admitGossipTimestampSafe
  have hNotGe : ¬(nowMs ≥ sentMs) := Nat.not_le.mpr h
  simp [hNotGe]

theorem bridgeRegisterBlocksCrossTenantHijack (b : BridgeSessionSlot) (tenant epoch : Nat)
    (hPres : b.present = true) (hDiff : tenant ≠ b.ownerTenant) :
    (registerBridgeSessionGuarded b tenant epoch).2 = false ∧
    (registerBridgeSessionGuarded b tenant epoch).1.ownerTenant = b.ownerTenant := by
  unfold registerBridgeSessionGuarded
  by_cases hZ : tenant = 0
  · simp [hZ]
  · simp [hZ, hPres, hDiff]

theorem bridgeRegisterBlocksEpochRegression (b : BridgeSessionSlot) (epoch : Nat)
    (hPres : b.present = true) (hOwn : b.ownerTenant > 0) (hLt : epoch < b.checkpointEpoch) :
    (registerBridgeSessionGuarded b b.ownerTenant epoch).2 = false ∧
    (registerBridgeSessionGuarded b b.ownerTenant epoch).1.checkpointEpoch = b.checkpointEpoch := by
  unfold registerBridgeSessionGuarded
  have hNe0 : b.ownerTenant ≠ 0 := Nat.ne_of_gt hOwn
  simp [hNe0, hPres, hLt]

-- ============================================================================
-- Section G: Atomic Lease Release, Park Rollback & Capacity Conservation Proofs
-- ============================================================================

theorem leaseAtomicReleaseExactOnce (s : SiliconLeaseAndParkState)
    (hRel : s.leaseReleased = true) :
    releaseLeaseAtomic s = (s, false) := by
  unfold releaseLeaseAtomic
  simp only [hRel, ↓reduceIte]

theorem leaseAtomicReleaseSecondCallNoop (s : SiliconLeaseAndParkState) :
    let first := (releaseLeaseAtomic s).1
    releaseLeaseAtomic first = (first, false) := by
  unfold releaseLeaseAtomic
  cases h : s.leaseReleased <;> simp [h]

theorem resumeAcquireFailurePreservesParkedCheckpoint (s : SiliconLeaseAndParkState)
    (hPk : s.checkpointStatus = CheckpointStatus.parked) :
    (resumeWithAcquireRollback s false).2 = false ∧
    (resumeWithAcquireRollback s false).1.checkpointStatus = CheckpointStatus.parked ∧
    (resumeWithAcquireRollback s false).1.resumedTotal = s.resumedTotal := by
  unfold resumeWithAcquireRollback
  simp [hPk]

theorem admitParkedSessionRespectsCapacity (s : SiliconLeaseAndParkState)
    (hCap : s.parkedSessions ≤ s.maxParkedSessions) :
    (admitParkedSessionLocked s).1.parkedSessions ≤
    (admitParkedSessionLocked s).1.maxParkedSessions := by
  unfold admitParkedSessionLocked
  split
  · rename_i hLt
    dsimp only
    omega
  · exact hCap

-- ============================================================================
-- Section H: Unified Multi-Actor Trace Induction
-- ============================================================================

theorem initialFederatedFabricSatisfiesInvariant :
    FederatedFabricInvariant initialFederatedFabricState := by
  unfold FederatedFabricInvariant initialFederatedFabricState
  decide

theorem federatedFabricStepPreservesInvariant (st : FederatedFabricState)
    (ev : FederatedFabricEvent)
    (hInv : FederatedFabricInvariant st) :
    FederatedFabricInvariant (applyFederatedFabricEvent st ev) := by
  rcases hInv with ⟨hMu, hPar, hLock, hCapsValid, hDf, hTier, hSib, hCkpt, hStr, hBr,
                    hCloseLe, hCloseZero, hLost, hPark, hDepth⟩
  cases ev with
  | publishCaps probeOk =>
    dsimp only [applyFederatedFabricEvent]
    exact ⟨hMu, hPar, capabilityPublishNeverLeaksLock st.caps probeOk hLock,
           capabilityPublishPreservesValid st.caps probeOk hCapsValid,
           hDf, hTier, hSib, hCkpt, hStr, hBr, hCloseLe, hCloseZero, hLost, hPark, hDepth⟩
  | cowReclaim =>
    dsimp only [applyFederatedFabricEvent]
    by_cases hGuard : (st.cow.siblingAlive && decide (st.cow.sharedRefcount ≤ 1)) = true
    · simp only [hGuard, ↓reduceIte]
      exact ⟨hMu, hPar, hLock, hCapsValid, hDf, hTier, hSib, hCkpt, hStr, hBr,
             hCloseLe, hCloseZero, hLost, hPark, hDepth⟩
    · simp only [hGuard, Bool.false_eq_true, ↓reduceIte]
      have hDf' : (cowReclaimAtomic st.cow).1.doubleFreeCount = 0 := by
        rw [cowAtomicReclaimNeverIncrementsDoubleFree]; exact hDf
      have hTier' : (cowReclaimAtomic st.cow).1.hbmBlocks +
                    (cowReclaimAtomic st.cow).1.dramBlocks +
                    (cowReclaimAtomic st.cow).1.rdmaBlocks =
                    (cowReclaimAtomic st.cow).1.liveBlocks := by
        unfold cowReclaimAtomic
        cases hr : st.cow.branchReclaimed
        · simp only [Bool.false_eq_true, ↓reduceIte]
          split
          · rename_i hCond
            simp only [Bool.and_eq_true, decide_eq_true_eq] at hCond
            omega
          · omega
        · simp only [↓reduceIte]; exact hTier
      have hSib' : (cowReclaimAtomic st.cow).1.siblingAlive = true →
                   (cowReclaimAtomic st.cow).1.sharedRefcount ≥ 1 := by
        intro hAlive
        have hGe2 : st.cow.sharedRefcount ≥ 2 := by
          have hNotLe : ¬(st.cow.sharedRefcount ≤ 1) := by
            intro hLe
            have : (st.cow.siblingAlive && decide (st.cow.sharedRefcount ≤ 1)) = true := by
              have hS : st.cow.siblingAlive = true := by
                unfold cowReclaimAtomic at hAlive
                cases hr : st.cow.branchReclaimed <;> simp [hr] at hAlive <;> exact hAlive
              simp [hS, hLe]
            exact hGuard this
          omega
        exact cowAtomicReclaimPreservesSiblingLive st.cow hGe2
      exact ⟨hMu, hPar, hLock, hCapsValid, hDf', hTier', hSib', hCkpt, hStr, hBr,
             hCloseLe, hCloseZero, hLost, hPark, hDepth⟩
  | cowFork =>
    dsimp only [applyFederatedFabricEvent]
    refine ⟨hMu, hPar, hLock, hCapsValid, ?_, ?_, ?_, hCkpt, hStr, hBr,
            hCloseLe, hCloseZero, hLost, hPark, hDepth⟩
    · unfold cowForkGuarded; split <;> simp [hDf]
    · unfold cowForkGuarded; split <;> simp [hTier]
    · unfold cowForkGuarded; split
      · exact hSib
      · intro hA; dsimp only at *; have := hSib hA; omega
  | cowRetier validTier fromTier toTier =>
    dsimp only [applyFederatedFabricEvent]
    exact ⟨hMu, hPar, hLock, hCapsValid,
           (cowRetierPreservesDoubleFree st.cow validTier fromTier toTier).trans hDf,
           cowRetierPreservesTierConservation st.cow validTier fromTier toTier hTier,
           cowRetierPreservesSibling st.cow validTier fromTier toTier hSib,
           hCkpt, hStr, hBr, hCloseLe, hCloseZero, hLost, hPark, hDepth⟩
  | ckptUpdate tenant epoch =>
    dsimp only [applyFederatedFabricEvent]
    refine ⟨hMu, hPar, hLock, hCapsValid, hDf, hTier, hSib, ?_, hStr, hBr,
            hCloseLe, hCloseZero, hLost, hPark, hDepth⟩
    unfold updateLiveSessionMonotonic
    cases hp : st.ckpt.present
    · simp only [Bool.not_false, ↓reduceIte]
      split
      · rename_i hPos
        intro _
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hPos
        exact hPos
      · intro hP; rw [hp] at hP; cases hP
    · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      have hOld := hCkpt hp
      split
      · rename_i hCond
        intro _
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hCond
        exact ⟨hOld.1, Nat.lt_of_lt_of_le hOld.2 hCond.2⟩
      · intro _; exact hOld
  | streamRegister tenant term epoch minRet =>
    dsimp only [applyFederatedFabricEvent]
    refine ⟨hMu, hPar, hLock, hCapsValid, hDf, hTier, hSib, hCkpt, ?_, hBr,
            hCloseLe, hCloseZero, hLost, hPark, hDepth⟩
    unfold registerStreamGuarded
    split
    · exact hStr
    · rename_i hOk
      have hT : tenant > 0 := by
        by_cases hz : tenant = 0
        · simp [hz] at hOk
        · omega
      have hTm : term > 0 := by
        by_cases hz : term = 0
        · simp [hz] at hOk
        · omega
      have hMr : minRet ≤ st.stream.maxChunkSeq := by
        by_cases hgt : minRet > st.stream.maxChunkSeq
        · simp [hgt] at hOk
        · omega
      split
      · intro _; exact ⟨hT, hTm, hMr⟩
      · rename_i hRegNotFalse
        have hReg : st.stream.registered = true := by
          cases hr : st.stream.registered
          · simp [hr] at hRegNotFalse
          · rfl
        have hOld := hStr hReg
        split
        · exact hStr
        · split
          · exact hStr
          · intro _
            dsimp only
            refine ⟨hOld.1, hTm, ?_⟩
            split
            · exact hMr
            · exact hOld.2.2
  | streamAppend =>
    dsimp only [applyFederatedFabricEvent]
    refine ⟨hMu, hPar, hLock, hCapsValid, hDf, hTier, hSib, hCkpt, ?_, hBr,
            hCloseLe, hCloseZero, hLost, hPark, hDepth⟩
    unfold appendStreamChunkGuarded
    split
    · exact hStr
    · rename_i hNotStop
      intro hReg
      have hRegOld : st.stream.registered = true := by
        cases hr : st.stream.registered
        · simp [hr] at hNotStop
        · rfl
      have hOld := hStr hRegOld
      have hLt : st.stream.headSeq < st.stream.maxChunkSeq := by
        by_cases hGe : st.stream.headSeq ≥ st.stream.maxChunkSeq
        · simp [hGe] at hNotStop
        · omega
      exact ⟨hOld.1, hOld.2.1, hLt⟩
  | bloomRegister tenant bitWeight =>
    dsimp only [applyFederatedFabricEvent]
    exact ⟨hMu, hPar, hLock, hCapsValid, hDf, hTier, hSib, hCkpt, hStr, hBr,
           hCloseLe, hCloseZero, hLost, hPark, hDepth⟩
  | bridgeRegister tenant epoch =>
    dsimp only [applyFederatedFabricEvent]
    refine ⟨hMu, hPar, hLock, hCapsValid, hDf, hTier, hSib, hCkpt, hStr, ?_,
            hCloseLe, hCloseZero, hLost, hPark, hDepth⟩
    unfold registerBridgeSessionGuarded
    split
    · exact hBr
    · rename_i hNz
      split
      · intro _
        dsimp only
        by_cases hz : tenant = 0
        · simp [hz] at hNz
        · omega
      · split
        · exact hBr
        · exact hBr
  | leaseRelease =>
    dsimp only [applyFederatedFabricEvent]
    refine ⟨hMu, hPar, hLock, hCapsValid, hDf, hTier, hSib, hCkpt, hStr, hBr,
            ?_, ?_, ?_, ?_, hDepth⟩
    · unfold releaseLeaseAtomic
      cases hr : st.silicon.leaseReleased
      · simp only [Bool.false_eq_true, ↓reduceIte]
        have hZ := hCloseZero hr
        omega
      · simp only [↓reduceIte]; exact hCloseLe
    · unfold releaseLeaseAtomic
      cases hr : st.silicon.leaseReleased
      · intro hF; simp at hF
      · intro hF; simp [hr] at hF
    · unfold releaseLeaseAtomic; cases hr : st.silicon.leaseReleased <;> simp [hLost]
    · unfold releaseLeaseAtomic; cases hr : st.silicon.leaseReleased <;> simp [hPark]
  | resumeCheckpoint acquireOk =>
    dsimp only [applyFederatedFabricEvent]
    refine ⟨hMu, hPar, hLock, hCapsValid, hDf, hTier, hSib, hCkpt, hStr, hBr,
            ?_, ?_, ?_, ?_, hDepth⟩
    · unfold resumeWithAcquireRollback; split <;> try exact hCloseLe
      split <;> exact hCloseLe
    · unfold resumeWithAcquireRollback; split <;> try exact hCloseZero
      split <;> exact hCloseZero
    · unfold resumeWithAcquireRollback; split <;> try exact hLost
      split <;> exact hLost
    · unfold resumeWithAcquireRollback; split <;> try exact hPark
      split <;> exact hPark
  | admitPark =>
    dsimp only [applyFederatedFabricEvent]
    refine ⟨hMu, hPar, hLock, hCapsValid, hDf, hTier, hSib, hCkpt, hStr, hBr,
            ?_, ?_, ?_, admitParkedSessionRespectsCapacity st.silicon hPark, hDepth⟩
    · unfold admitParkedSessionLocked; split <;> exact hCloseLe
    · unfold admitParkedSessionLocked; split <;> exact hCloseZero
    · unfold admitParkedSessionLocked; split <;> exact hLost

theorem federatedFabricTracePreservesInvariant (trace : List FederatedFabricEvent)
    (st : FederatedFabricState) (hInv : FederatedFabricInvariant st) :
    FederatedFabricInvariant (applyFederatedFabricTrace st trace) := by
  induction trace generalizing st with
  | nil =>
    dsimp only [applyFederatedFabricTrace]
    exact hInv
  | cons ev rest ih =>
    dsimp only [applyFederatedFabricTrace]
    exact ih (applyFederatedFabricEvent st ev) (federatedFabricStepPreservesInvariant st ev hInv)

theorem federatedFabricAnyTraceFromInitialSafe (trace : List FederatedFabricEvent) :
    FederatedFabricInvariant (applyFederatedFabricTrace initialFederatedFabricState trace) :=
  federatedFabricTracePreservesInvariant trace initialFederatedFabricState
    initialFederatedFabricSatisfiesInvariant


end EmmuFederatedFabricSafety
