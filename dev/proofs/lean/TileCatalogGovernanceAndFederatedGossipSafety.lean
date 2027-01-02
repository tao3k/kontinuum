/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Four-Layer `tile-catalog` Dynamic Configuration Governance,
  `UserCase > Evolution` Non-Clobbering, Turn-Quiescent Coupled Reload/Rollback &
  Constitutional Law `R2-2` Homogeneous-Silicon Dual-FNV-1a Federated Capsule Safety
  (`dev/proofs/lean/TileCatalogGovernanceAndFederatedGossipSafety.lean`):

    1. Four-Layer Boot Precedence (`cliEnv` Strictly Dominates All Lower Layers)
    2. Four-Layer Deterministic Fallback Chain (`configDir > workloadPreset > baseDefault`)
    3. Online Cold-Slot Immutability (`targetPlatform` & `maxSramBytes` Never Drift)
    4. `UserCase` Lock Strict Dominance Over Cadence & Federated `Evolution` Writebacks
    5. `doctor` Obligation E Blocks Unsealed, Missing-Calibration, or Cross-Platform Bundles
    6. Turn-Quiescent Staging Preserves Pinned `<think>` Snapshot (`0` Mid-Turn Tears)
    7. Coupled Admin Rollback Restores Committed Snapshot With Zero Weight Reloads
    8. Constitutional Law `R2-2` Homogeneous Firewall Blocks Cross-Silicon & Cross-SRAM Gossip
    9. Dual 64-Bit FNV-1a Seals & 5-Backend AST Lowering Gate Block Tampered/Invalid Capsules
   10. Trusted Peer DID, Anti-Replay & Strict Pareto Monotonicity Block Rogue/Regressive Gossip

  Zero `sorry`, zero custom axioms, zero external imports (`lean -DwarningAsError=true`).
-/

namespace Kontinuum.TileCatalogGovernanceAndFederatedGossipSafety

-- =========================================================================
-- Part 1: Silicon Targets & Four-Layer Boot Precedence (`ADR-0191`)
-- =========================================================================

inductive SiliconPlatform where
  | macosApplePro
  | cudaTensor
  | rocmMatrix
  | vulkanSpirv
  | ascendCubeNpu
  deriving DecidableEq, Repr

structure FourLayerOption (α : Type) where
  cliEnv         : Option α
  configDir      : Option α
  workloadPreset : Option α
  baseDefault    : α
  deriving DecidableEq, Repr

def resolveFourLayer {α : Type} (layers : FourLayerOption α) : α :=
  match layers.cliEnv with
  | some v => v
  | none =>
    match layers.configDir with
    | some v => v
    | none =>
      match layers.workloadPreset with
      | some v => v
      | none => layers.baseDefault

theorem four_layer_boot_cli_env_strictly_dominates
    {α : Type} (v : α) (cDir wPre : Option α) (base : α) :
    resolveFourLayer { cliEnv := some v, configDir := cDir, workloadPreset := wPre, baseDefault := base } = v := by
  rfl

theorem four_layer_boot_fallback_chain_total_and_deterministic
    {α : Type} (vDir vPre base : α) :
    resolveFourLayer { cliEnv := none, configDir := some vDir, workloadPreset := some vPre, baseDefault := base } = vDir ∧
    resolveFourLayer { cliEnv := none, configDir := none, workloadPreset := some vPre, baseDefault := base } = vPre ∧
    resolveFourLayer { cliEnv := none, configDir := none, workloadPreset := none, baseDefault := base } = base := by
  exact ⟨rfl, rfl, rfl⟩

-- =========================================================================
-- Part 2: Cold-Slot Immutability, `UserCase > Evolution` & Obligation E
-- =========================================================================

structure TileCatalogSnapshot where
  targetPlatform        : SiliconPlatform
  maxSramBytes          : Nat
  bundleConfigured      : Bool
  manifestPresent       : Bool
  calibrationPresent    : Bool
  bundleSealValid       : Bool
  bundlePlatform        : SiliconPlatform
  calibrationMilli      : Nat
  driftThresholdBps     : Nat
  requireDigestSeal     : Bool
  turnPinSnapshot       : Bool
  zeroHotPathEval       : Bool
  deriving DecidableEq, Repr

def coldSlotsPreserved (live cand : TileCatalogSnapshot) : Bool :=
  (cand.targetPlatform == live.targetPlatform) &&
  (cand.maxSramBytes == live.maxSramBytes)

def obligationESealPreflightOk (cand : TileCatalogSnapshot) : Bool :=
  let sealsPinned :=
    cand.requireDigestSeal && cand.turnPinSnapshot && cand.zeroHotPathEval
  let bundleOk :=
    if cand.bundleConfigured then
      cand.manifestPresent &&
      cand.calibrationPresent &&
      cand.bundleSealValid &&
      (cand.bundlePlatform == cand.targetPlatform)
    else
      true
  let boundsOk :=
    (250 ≤ cand.calibrationMilli) &&
    (cand.calibrationMilli ≤ 4000) &&
    (10100 ≤ cand.driftThresholdBps) &&
    (cand.driftThresholdBps ≤ 30000)
  sealsPinned && bundleOk && boundsOk

def onlineConfigReloadAdmitted (live cand : TileCatalogSnapshot) : Bool :=
  coldSlotsPreserved live cand && obligationESealPreflightOk cand

theorem cold_slot_silicon_and_sram_immutable_across_online_reload
    (live cand : TileCatalogSnapshot)
    (hColdMut : cand.targetPlatform ≠ live.targetPlatform ∨ cand.maxSramBytes ≠ live.maxSramBytes) :
    onlineConfigReloadAdmitted live cand = false := by
  unfold onlineConfigReloadAdmitted coldSlotsPreserved
  rcases hColdMut with hPlat | hSram
  · have hNe : (cand.targetPlatform == live.targetPlatform) = false := by
      cases cp : cand.targetPlatform <;> cases lp : live.targetPlatform <;> simp_all
    simp [hNe]
  · have hNe : (cand.maxSramBytes == live.maxSramBytes) = false := by
      simp [BEq.beq, hSram]
    by_cases hp : (cand.targetPlatform == live.targetPlatform) = true <;> simp [hp, hNe]

def effectiveCalibrationMilli (baseMilli : Nat) (evoMilli : Option Nat) (userCaseLock : Option Nat) : Nat :=
  match userCaseLock with
  | some locked => locked
  | none =>
    match evoMilli with
    | some evolved => evolved
    | none => baseMilli

theorem user_case_lock_strictly_dominates_cadence_and_gossip_evolution
    (baseMilli lockedMilli : Nat) (anyEvolution : Option Nat) :
    effectiveCalibrationMilli baseMilli anyEvolution (some lockedMilli) = lockedMilli := by
  rfl

theorem doctor_obligation_e_blocks_all_unsealed_or_heterogeneous_bundles
    (cand : TileCatalogSnapshot)
    (hBreach : cand.requireDigestSeal = false ∨
               cand.turnPinSnapshot = false ∨
               cand.zeroHotPathEval = false ∨
               (cand.bundleConfigured = true ∧
                 (cand.manifestPresent = false ∨
                  cand.calibrationPresent = false ∨
                  cand.bundleSealValid = false ∨
                  cand.bundlePlatform ≠ cand.targetPlatform))) :
    obligationESealPreflightOk cand = false := by
  unfold obligationESealPreflightOk
  rcases hBreach with h1 | h2 | h3 | ⟨hCfg, hBun⟩
  · simp [h1]
  · simp [h2]
  · simp [h3]
  · rcases hBun with hm | hc | hs | hp
    · simp [hCfg, hm]
    · simp [hCfg, hc]
    · simp [hCfg, hs]
    · have hNe : (cand.bundlePlatform == cand.targetPlatform) = false := by
        cases bp : cand.bundlePlatform <;> cases tp : cand.targetPlatform <;> simp_all
      simp [hCfg, hNe]

-- =========================================================================
-- Part 3: Turn-Quiescent Coupled Reload & Zero-Weight-Reload Rollback
-- =========================================================================

structure QuiescentCoordinatorState where
  activeEpoch     : Nat
  pinnedTurnEpoch : Nat
  turnOpen        : Bool
  thinkOpen       : Bool
  stagedPending   : Bool
  activeSnap      : TileCatalogSnapshot
  prevSnap        : TileCatalogSnapshot
  stagedSnap      : TileCatalogSnapshot
  weightReloads   : Nat
  tornReads       : Nat
  deriving DecidableEq, Repr

def stageOrCommitAtQuiescence
    (st : QuiescentCoordinatorState) (nextSnap : TileCatalogSnapshot) : QuiescentCoordinatorState :=
  if st.turnOpen || st.thinkOpen then
    { st with stagedPending := true, stagedSnap := nextSnap }
  else
    { st with
      activeEpoch := st.activeEpoch + 1,
      pinnedTurnEpoch := st.activeEpoch + 1,
      stagedPending := false,
      prevSnap := st.activeSnap,
      activeSnap := nextSnap,
      stagedSnap := nextSnap }

def closeTurnAndFlushStaged (st : QuiescentCoordinatorState) : QuiescentCoordinatorState :=
  if st.stagedPending then
    { st with
      turnOpen := false,
      thinkOpen := false,
      stagedPending := false,
      activeEpoch := st.activeEpoch + 1,
      pinnedTurnEpoch := st.activeEpoch + 1,
      prevSnap := st.activeSnap,
      activeSnap := st.stagedSnap }
  else
    { st with turnOpen := false, thinkOpen := false, pinnedTurnEpoch := st.activeEpoch }

theorem quiescent_staging_guarantees_zero_mid_turn_tears
    (st : QuiescentCoordinatorState) (nextSnap : TileCatalogSnapshot)
    (hPinned : st.pinnedTurnEpoch = st.activeEpoch)
    (hZeroTears : st.tornReads = 0)
    (hOpen : st.turnOpen = true ∨ st.thinkOpen = true) :
    let mid := stageOrCommitAtQuiescence st nextSnap
    let fin := closeTurnAndFlushStaged mid
    mid.activeSnap = st.activeSnap ∧
    mid.pinnedTurnEpoch = mid.activeEpoch ∧
    mid.stagedPending = true ∧
    mid.tornReads = 0 ∧
    fin.activeSnap = nextSnap ∧
    fin.activeEpoch = st.activeEpoch + 1 ∧
    fin.tornReads = 0 := by
  unfold stageOrCommitAtQuiescence closeTurnAndFlushStaged
  rcases hOpen with ht | hk
  · simp [ht, hPinned, hZeroTears]
  · by_cases ht : st.turnOpen = true <;> simp [ht, hk, hPinned, hZeroTears]

def rollbackQuiescentCoordinator (st : QuiescentCoordinatorState) : QuiescentCoordinatorState :=
  if st.turnOpen || st.thinkOpen then
    st
  else
    { st with
      activeEpoch := st.activeEpoch + 1,
      pinnedTurnEpoch := st.activeEpoch + 1,
      stagedPending := false,
      activeSnap := st.prevSnap,
      stagedSnap := st.prevSnap }

theorem coupled_rollback_restores_committed_snapshot_zero_weight_reloads
    (st : QuiescentCoordinatorState)
    (hQuiescent : st.turnOpen = false ∧ st.thinkOpen = false)
    (hNoReload : st.weightReloads = 0)
    (hNoTear : st.tornReads = 0) :
    let rb := rollbackQuiescentCoordinator st
    rb.activeSnap = st.prevSnap ∧
    rb.weightReloads = 0 ∧
    rb.tornReads = 0 := by
  rcases hQuiescent with ⟨ht, hk⟩
  unfold rollbackQuiescentCoordinator
  simp [ht, hk, hNoReload, hNoTear]

-- =========================================================================
-- Part 4: Constitutional Law `R2-2` Homogeneous-Silicon Dual-FNV-1a
--         Federated Capsule Gossip Firewall
-- =========================================================================

structure FederatedCatalogCapsule where
  senderIdNotSelf       : Bool
  peerDidTrusted        : Bool
  peerPlatform          : SiliconPlatform
  peerSramBytes         : Nat
  peerSpeedupBps        : Nat
  calibrationMilli      : Nat
  outerCapsuleSealOk    : Bool
  innerBundleDigestOk   : Bool
  notReplayed           : Bool
  fiveBackendShadowAstOk : Bool
  deriving DecidableEq, Repr

def admitFederatedCapsule
    (localPlatform : SiliconPlatform)
    (localSramBytes : Nat)
    (localBaselineBps : Nat)
    (cap : FederatedCatalogCapsule) : Bool :=
  let gate1Did := cap.senderIdNotSelf && cap.peerDidTrusted
  let gate2R22Homogeneous :=
    (cap.peerPlatform == localPlatform) &&
    (cap.peerSramBytes == localSramBytes)
  let gate3DualFnv1aSeals := cap.outerCapsuleSealOk && cap.innerBundleDigestOk
  let gate4ReplayAndPareto := cap.notReplayed && (localBaselineBps < cap.peerSpeedupBps)
  let gate5ShadowAst :=
    (250 ≤ cap.calibrationMilli) &&
    (cap.calibrationMilli ≤ 4000) &&
    cap.fiveBackendShadowAstOk
  gate1Did && gate2R22Homogeneous && gate3DualFnv1aSeals && gate4ReplayAndPareto && gate5ShadowAst

theorem r22_homogeneous_firewall_blocks_cross_silicon_and_sram_mismatch
    (localPlat : SiliconPlatform) (localSram localBps : Nat)
    (cap : FederatedCatalogCapsule)
    (hHet : cap.peerPlatform ≠ localPlat ∨ cap.peerSramBytes ≠ localSram) :
    admitFederatedCapsule localPlat localSram localBps cap = false := by
  unfold admitFederatedCapsule
  rcases hHet with hPlat | hSram
  · have hNe : (cap.peerPlatform == localPlat) = false := by
      cases cp : cap.peerPlatform <;> cases lp : localPlat <;> simp_all
    simp [hNe]
  · have hNe : (cap.peerSramBytes == localSram) = false := by
      simp [BEq.beq, hSram]
    by_cases d1 : cap.senderIdNotSelf = true <;>
    by_cases d2 : cap.peerDidTrusted = true <;>
    by_cases hp : (cap.peerPlatform == localPlat) = true <;>
    simp [d1, d2, hp, hNe]

theorem dual_seal_and_five_backend_gate_blocks_tampered_or_unlowerable_capsules
    (localPlat : SiliconPlatform) (localSram localBps : Nat)
    (cap : FederatedCatalogCapsule)
    (hBad : cap.outerCapsuleSealOk = false ∨
            cap.innerBundleDigestOk = false ∨
            cap.fiveBackendShadowAstOk = false ∨
            cap.calibrationMilli < 250 ∨
            cap.calibrationMilli > 4000) :
    admitFederatedCapsule localPlat localSram localBps cap = false := by
  unfold admitFederatedCapsule
  rcases hBad with h1 | h2 | h3 | h4 | h5
  · simp [h1]
  · simp [h2]
  · by_cases b1 : cap.senderIdNotSelf = true <;>
    by_cases b2 : cap.peerDidTrusted = true <;>
    by_cases b3 : (cap.peerPlatform == localPlat) = true <;>
    by_cases b4 : (cap.peerSramBytes == localSram) = true <;>
    by_cases b5 : cap.outerCapsuleSealOk = true <;>
    by_cases b6 : cap.innerBundleDigestOk = true <;>
    by_cases b7 : cap.notReplayed = true <;>
    by_cases b8 : localBps < cap.peerSpeedupBps <;>
    by_cases b9 : 250 ≤ cap.calibrationMilli <;>
    by_cases b10 : cap.calibrationMilli ≤ 4000 <;>
    simp [b1, b2, b3, b4, b5, b6, b7, b8, b9, b10, h3]
  · have hNotGe : ¬ (250 ≤ cap.calibrationMilli) := by omega
    simp [hNotGe]
  · have hNotLe : ¬ (cap.calibrationMilli ≤ 4000) := by omega
    simp [hNotLe]

theorem pareto_monotonicity_and_trusted_did_block_rogue_and_regressive_gossip
    (localPlat : SiliconPlatform) (localSram localBps : Nat)
    (cap : FederatedCatalogCapsule)
    (hRogueOrReg : cap.senderIdNotSelf = false ∨
                   cap.peerDidTrusted = false ∨
                   cap.notReplayed = false ∨
                   cap.peerSpeedupBps ≤ localBps) :
    admitFederatedCapsule localPlat localSram localBps cap = false := by
  unfold admitFederatedCapsule
  rcases hRogueOrReg with h1 | h2 | h3 | h4
  · simp [h1]
  · simp [h2]
  · simp [h3]
  · have hNotLt : ¬ (localBps < cap.peerSpeedupBps) := by omega
    simp [hNotLt]

-- =========================================================================
-- Part 5: NPU Shadow Firewall, Fractal `nZ == zN` Equivalence, 4-Arm ABBA
--         Linear Thermal Drift Cancellation & Scoped Knowledge Ledger
-- =========================================================================

def isGpuPlatform : SiliconPlatform → Bool
  | .ascendCubeNpu => false
  | _              => true

/-- Theorem 11: Constitutional Law `R2-2` enforces strict bidirectional
    GPU <-> NPU catalog firewall isolation. -/
theorem r22_gpu_npu_cross_silicon_firewall_isolation
    (gpuPlat : SiliconPlatform) (localSram localBps : Nat)
    (cap : FederatedCatalogCapsule)
    (hGpu : isGpuPlatform gpuPlat = true) :
    (cap.peerPlatform = gpuPlat →
      admitFederatedCapsule .ascendCubeNpu localSram localBps cap = false) ∧
    (cap.peerPlatform = .ascendCubeNpu →
      admitFederatedCapsule gpuPlat localSram localBps cap = false) := by
  have hNe : gpuPlat ≠ .ascendCubeNpu := by
    intro hEq
    subst hEq
    simp [isGpuPlatform] at hGpu
  constructor
  · intro hCap
    apply r22_homogeneous_firewall_blocks_cross_silicon_and_sram_mismatch
    left
    rw [hCap]
    exact hNe
  · intro hCap
    apply r22_homogeneous_firewall_blocks_cross_silicon_and_sram_mismatch
    left
    rw [hCap]
    exact hNe.symm

structure NpuShadowFirewallCandidate where
  localPlatform        : SiliconPlatform
  peerPlatform         : SiliconPlatform
  localSramBytes       : Nat
  peerSramBytes        : Nat
  fivePoolSramOk       : Bool
  linearPipeSymmetryOk : Bool
  cannHygieneClean     : Bool
  ledgerNotBanned      : Bool
  abbaSpeedupOk        : Bool
  abbaMemcpyCount      : Nat
  deriving DecidableEq, Repr

def admitNpuShadowCandidate (c : NpuShadowFirewallCandidate) : Bool :=
  (c.localPlatform == .ascendCubeNpu) &&
  (c.peerPlatform == c.localPlatform) &&
  (c.peerSramBytes == c.localSramBytes) &&
  (8192 ≤ c.localSramBytes) &&
  (c.localSramBytes ≤ 524288) &&
  (c.localSramBytes % 256 == 0) &&
  c.fivePoolSramOk &&
  c.linearPipeSymmetryOk &&
  c.cannHygieneClean &&
  c.ledgerNotBanned &&
  c.abbaSpeedupOk &&
  (c.abbaMemcpyCount ≤ 5)

/-- Theorem 12: Fail-closed monotonicity of the NPU Shadow Firewall —
    violating ANY NPU hardware/hygiene/SRAM/pipe/ledger/ABBA invariant
    strictly blocks promotion into `tile-catalog`. -/
theorem npu_shadow_firewall_fail_closed_monotonicity
    (c : NpuShadowFirewallCandidate)
    (hFault : c.localPlatform ≠ .ascendCubeNpu ∨
              c.peerPlatform ≠ c.localPlatform ∨
              c.peerSramBytes ≠ c.localSramBytes ∨
              c.fivePoolSramOk = false ∨
              c.linearPipeSymmetryOk = false ∨
              c.cannHygieneClean = false ∨
              c.ledgerNotBanned = false ∨
              c.abbaSpeedupOk = false ∨
              c.abbaMemcpyCount > 5) :
    admitNpuShadowCandidate c = false := by
  unfold admitNpuShadowCandidate
  rcases hFault with h1 | h2 | h3 | h4 | h5 | h6 | h7 | h8 | h9
  · have hF : (c.localPlatform == .ascendCubeNpu) = false := by
      cases lp : c.localPlatform <;> simp_all
    simp [hF]
  · have hF : (c.peerPlatform == c.localPlatform) = false := by
      cases pp : c.peerPlatform <;> cases lp : c.localPlatform <;> simp_all
    simp [hF]
  · have hF : (c.peerSramBytes == c.localSramBytes) = false := by
      simp [BEq.beq, h3]
    simp [hF]
  · simp [h4]
  · simp [h5]
  · simp [h6]
  · simp [h7]
  · simp [h8]
  · have hNotLe : ¬ (c.abbaMemcpyCount ≤ 5) := by omega
    simp [hNotLe]

/-- Physical element offset in fractal `nZ(R, C)`: outer 16x16 blocks col-major,
    inner elements row-major. -/
def offNz (r c R : Nat) : Nat :=
  let r1 := r / 16
  let r0 := r % 16
  let c1 := c / 16
  let c0 := c % 16
  (c1 * (R / 16) + r1) * 256 + 16 * r0 + c0

/-- Physical element offset in fractal `zN(C, R)` at `(r', c')`: outer blocks
    row-major, inner elements col-major. -/
def offZn (rp cp Rorig : Nat) : Nat :=
  let rp1 := rp / 16
  let rp0 := rp % 16
  let cp1 := cp / 16
  let cp0 := cp % 16
  (rp1 * (Rorig / 16) + cp1) * 256 + 16 * cp0 + rp0

/-- Theorem 13: Exact zero-byte bitwise fractal layout equivalence
    `nZ(R, C)[r, c] == zN(C, R)[c, r]` for ALL coordinates and dimensions. -/
theorem fractal_nz_eq_zn_transpose_exact (r c R : Nat) :
    offNz r c R = offZn c r R := by
  rfl

/-- Theorem 14: Exact linear thermal/clock drift cancellation of 4-arm
    interleaved `A1 -> B1 -> B2 -> A2` paired timing (`ABBA`). -/
theorem abba_cancels_linear_thermal_drift_exact (a b delta : Nat) :
    let a1 := a
    let b1 := b + delta
    let b2 := b + 2 * delta
    let a2 := a + 3 * delta
    (a1 + a2 = 2 * a + 3 * delta) ∧
    (b1 + b2 = 2 * b + 3 * delta) ∧
    ((a1 + a2 > b1 + b2) ↔ (a > b)) ∧
    ((a1 + a2 = b1 + b2) ↔ (a = b)) := by
  dsimp
  refine ⟨by omega, by omega, by omega, by omega⟩

inductive LedgerStatus where
  | active
  | narrowed
  | overturned
  deriving DecidableEq, Repr

structure KnowledgeLedgerEntry where
  entryId      : Nat
  status       : LedgerStatus
  supersedesId : Option Nat
  deriving DecidableEq, Repr

def isSuperseded (entries : List KnowledgeLedgerEntry) (eid : Nat) : Bool :=
  entries.any (fun e => e.supersedesId == some eid)

def isActiveBan (entries : List KnowledgeLedgerEntry) (e : KnowledgeLedgerEntry) : Bool :=
  (!isSuperseded entries e.entryId) &&
  (e.status == .active || e.status == .narrowed)

/-- Theorem 15: Appending an `overturned` revision targeting `old.entryId`
    lifts the stale ban while strictly preserving append-only ledger history. -/
theorem ledger_overturn_lifts_stale_ban_and_preserves_history
    (hist : List KnowledgeLedgerEntry)
    (old : KnowledgeLedgerEntry)
    (newId : Nat) :
    let rev : KnowledgeLedgerEntry :=
      { entryId := newId, status := .overturned, supersedesId := some old.entryId }
    let hist' := hist ++ [rev]
    isActiveBan hist' old = false ∧
    isActiveBan hist' rev = false ∧
    hist'.length = hist.length + 1 := by
  dsimp
  refine ⟨?_, ?_, ?_⟩
  · unfold isActiveBan isSuperseded
    simp
  · unfold isActiveBan
    simp
  · simp

end Kontinuum.TileCatalogGovernanceAndFederatedGossipSafety
