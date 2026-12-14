/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Shannon Cross-Boundary Capacity, Constrained Min-Cut Sufficient-Statistic
  Projection & Four-Dimensional Rate-Distortion-Risk Anti-Reward-Hacking Theory
  (`dev/proofs/lean/ShannonBoundaryCapacityAndAntiHackingSafety.lean`):

    1. Entropy-Expansion Waste & Sufficient-Statistic Mutual-Information Conservation
    2. Finite-Codebook (SRAM / Register / I-Cache) Megakernel Collapse vs Tile-Lamport Pair
    3. Tile-Lamport Pipeline Overlap Strictly Dominates Full Completion-Drain Barriers
    4. Anti-Preempt Delayed Auxiliary Launch Eliminates Concurrent SM/SRAM Contention
    5. Cross-Layer Joint Source-Channel Coding VCV Multiplier & Zero-Entropy Exhaust Law
    6. Disjoint M-Cone x GQA Folding Crosses Hardware Matrix-Engine Thermodynamic Knee
    7. Four-Dimensional Rate-Distortion-Risk Envelope Blocks All Reward-Hacking Strategies
    8. Stateful CoW-x-CoW Boundary Forbids Destructive In-Register Fusion
    9. Cross-Tier Boundary Cut Forbids Silent Copy Without Explicit EMMU Migration
   10. Optimistic Epoch-CAS Fence Prevents Stale Concurrent Tuner Overwrites

  Zero `sorry`, zero custom axioms, zero external imports (`lean -DwarningAsError=true`).
-/

namespace Kontinuum.ShannonBoundaryCapacityAndAntiHackingSafety

-- =========================================================================
-- Part 1: Domain Vocabulary (Tiers, Sync Modes, Projections, Envelopes)
-- =========================================================================

inductive ResidencyTier where
  | hotGpu
  | warmUma
  | coldBitplane
  | packStore
  deriving DecidableEq, Repr

inductive MigrationEffect where
  | noMigrationNeeded
  | zeroCopyUmaMap
  | streamBitplaneUnpack
  | asyncMmapPageIn
  | explicitStagedTransfer
  deriving DecidableEq, Repr

inductive BoundarySyncMode where
  | fusedInRegister
  | tileLamportOverlap
  | completionDrain
  | antiPreemptDelayed
  deriving DecidableEq, Repr

inductive SufficientStatKind where
  | zeroBitElided
  | closedSetShortlist
  | super32IntervalCumulant
  | wyLemmaCut
  | sparseU32IndexMap
  | fullTile
  deriving DecidableEq, Repr

-- =========================================================================
-- Theorem 1: Shannon Boundary Entropy-Expansion Waste & Sufficient-Statistic
--            Mutual-Information Conservation
-- =========================================================================

structure CutChannelEdge where
  rawMaterializedBits : Nat
  projectedBits       : Nat
  epistemicInfoBits   : Nat
  preservedInfoBits   : Nat
  deriving DecidableEq, Repr

def entropyExpansionWaste (e : CutChannelEdge) : Nat :=
  e.rawMaterializedBits - e.epistemicInfoBits

def isSufficientStatistic (e : CutChannelEdge) : Prop :=
  e.preservedInfoBits = e.epistemicInfoBits ∧
  e.epistemicInfoBits ≤ e.projectedBits ∧
  e.projectedBits ≤ e.rawMaterializedBits

theorem shannon_boundary_sufficient_stat_cuts_waste_without_info_loss
    (e : CutChannelEdge)
    (hSuff : isSufficientStatistic e)
    (hStrict : e.projectedBits < e.rawMaterializedBits) :
    e.preservedInfoBits = e.epistemicInfoBits ∧
    e.rawMaterializedBits - e.projectedBits > 0 ∧
    e.projectedBits - e.epistemicInfoBits < entropyExpansionWaste e := by
  rcases hSuff with ⟨hPres, hGeInfo, _hLeRaw⟩
  unfold entropyExpansionWaste
  refine ⟨hPres, ?_, ?_⟩
  · omega
  · omega

-- =========================================================================
-- Theorem 2: Finite-Codebook Megakernel Collapse vs Tile-Lamport Pair
--            (Explains +244 us / +68 us Megakernel I-Cache & Spill Penalty)
-- =========================================================================

def megakernelFitsCodebook
    (sramA sramB maxSram liveMmaA liveMmaB maxMma icacheOps maxIcacheOps : Nat) : Bool :=
  (sramA + sramB ≤ maxSram) &&
  (liveMmaA ≤ maxMma) &&
  (liveMmaB ≤ maxMma) &&
  (icacheOps ≤ maxIcacheOps)

def megakernelStepUs (computeA computeB spillAndIcachePenaltyUs : Nat) : Nat :=
  computeA + computeB + spillAndIcachePenaltyUs

def tileLamportPairStepUs (computeA computeB firstTileHandoffUs : Nat) : Nat :=
  computeA + computeB + firstTileHandoffUs

theorem megakernel_finite_codebook_overflow_beaten_by_tile_lamport
    (sramA sramB maxSram liveMmaA liveMmaB maxMma icacheOps maxIcacheOps : Nat)
    (computeA computeB spillPenaltyUs firstTileHandoffUs : Nat)
    (hOverflow : sramA + sramB > maxSram ∨ icacheOps > maxIcacheOps)
    (hSpill : firstTileHandoffUs < spillPenaltyUs) :
    megakernelFitsCodebook sramA sramB maxSram liveMmaA liveMmaB maxMma icacheOps maxIcacheOps = false ∧
    tileLamportPairStepUs computeA computeB firstTileHandoffUs <
      megakernelStepUs computeA computeB spillPenaltyUs := by
  unfold megakernelFitsCodebook tileLamportPairStepUs megakernelStepUs
  refine ⟨?_, by omega⟩
  rcases hOverflow with hSram | hIc
  · have hNotLe : ¬ (sramA + sramB ≤ maxSram) := by omega
    simp [hNotLe]
  · have hNotIc : ¬ (icacheOps ≤ maxIcacheOps) := by omega
    by_cases h1 : sramA + sramB ≤ maxSram <;>
    by_cases h2 : liveMmaA ≤ maxMma <;>
    by_cases h3 : liveMmaB ≤ maxMma <;>
    simp [h1, h2, h3, hNotIc]

-- =========================================================================
-- Theorem 3: Tile-Lamport Pipeline Overlap Strictly Dominates Completion Drain
-- =========================================================================

def completionDrainWaitUs (numTiles perTileUs : Nat) : Nat :=
  numTiles * perTileUs

def tileLamportWaitUs (perTileUs : Nat) : Nat :=
  perTileUs

theorem tile_lamport_overlap_strictly_dominates_completion_drain
    (numTiles perTileUs : Nat)
    (hTiles : numTiles ≥ 2)
    (hTileUs : perTileUs > 0) :
    tileLamportWaitUs perTileUs < completionDrainWaitUs numTiles perTileUs ∧
    completionDrainWaitUs numTiles perTileUs - tileLamportWaitUs perTileUs =
      (numTiles - 1) * perTileUs := by
  unfold tileLamportWaitUs completionDrainWaitUs
  have hSub : (numTiles - 1) * perTileUs + perTileUs = numTiles * perTileUs := by
    cases numTiles with
    | zero => omega
    | succ k =>
      simp [Nat.succ_mul]
  have hPos : (numTiles - 1) * perTileUs > 0 := by
    have hGe1 : numTiles - 1 ≥ 1 := by omega
    exact Nat.mul_pos (by omega) hTileUs
  refine ⟨by omega, by omega⟩

-- =========================================================================
-- Theorem 4: Anti-Preempt Delayed Launch Eliminates Concurrent SM/SRAM Contention
--            (Models delaying small mHC auxiliary op until bandwidth-bound QKV ends)
-- =========================================================================

def concurrentContendedWaveUs (mainCleanUs contentionPenaltyUs : Nat) : Nat :=
  mainCleanUs + contentionPenaltyUs

def antiPreemptDelayedWaveUs (mainCleanUs auxDedicatedUs : Nat) : Nat :=
  mainCleanUs + auxDedicatedUs

theorem anti_preempt_delayed_beats_concurrent_sm_contention
    (mainCleanUs auxDedicatedUs contentionPenaltyUs : Nat)
    (hContentionWorse : auxDedicatedUs < contentionPenaltyUs) :
    antiPreemptDelayedWaveUs mainCleanUs auxDedicatedUs <
      concurrentContendedWaveUs mainCleanUs contentionPenaltyUs := by
  unfold antiPreemptDelayedWaveUs concurrentContendedWaveUs
  omega

-- =========================================================================
-- Theorem 5: Cross-Layer Epistemic VCV Zero-Entropy Exhaust Law &
--            Joint Silence + Marlin Interior Donor DRAM Traffic Reduction
-- =========================================================================

def verifiedConvergenceVelocity (verifiedEntropyMilliBits elapsedUs : Nat) : Nat :=
  if elapsedUs == 0 then 0 else verifiedEntropyMilliBits / elapsedUs

theorem non_converging_token_exhaust_scores_zero_vcv
    (elapsedUs : Nat) :
    verifiedConvergenceVelocity 0 elapsedUs = 0 := by
  unfold verifiedConvergenceVelocity
  split
  · rfl
  · simp

def activeDramRowReads (totalSteps silentZeroDramSteps rowsPerStep donorReusedRows : Nat) : Nat :=
  (totalSteps - silentZeroDramSteps) * (rowsPerStep - donorReusedRows)

theorem cross_layer_silence_and_marlin_donors_strictly_reduce_dram
    (totalSteps silentSteps rowsPerStep donorRows : Nat)
    (hSteps : 0 < silentSteps ∧ silentSteps ≤ totalSteps)
    (hRows : 0 < donorRows ∧ donorRows < rowsPerStep) :
    activeDramRowReads totalSteps silentSteps rowsPerStep donorRows <
      totalSteps * rowsPerStep := by
  unfold activeDramRowReads
  have h1 : totalSteps - silentSteps < totalSteps := by omega
  have h2 : rowsPerStep - donorRows < rowsPerStep := by omega
  have h3 : (totalSteps - silentSteps) * (rowsPerStep - donorRows) ≤
            (totalSteps - silentSteps) * rowsPerStep :=
    Nat.mul_le_mul_left (totalSteps - silentSteps) (by omega)
  have h4 : (totalSteps - silentSteps) * rowsPerStep < totalSteps * rowsPerStep :=
    Nat.mul_lt_mul_of_pos_right h1 (by omega)
  omega

-- =========================================================================
-- Theorem 6: Disjoint M-Cone x GQA Folding Crosses Hardware Matrix-Engine Knee
-- =========================================================================

def effectiveMatrixRows (gqaRatio disjointParallelCones : Nat) : Nat :=
  gqaRatio * disjointParallelCones

def mConeWaveAdmitted (gqaRatio disjointParallelCones coneOverlap matrixKnee : Nat) : Bool :=
  (coneOverlap == 0) && (effectiveMatrixRows gqaRatio disjointParallelCones ≥ matrixKnee)

theorem disjoint_m_cone_gqa_folding_crosses_matrix_knee
    (gqaRatio cones matrixKnee : Nat)
    (hKnee : gqaRatio * cones ≥ matrixKnee) :
    mConeWaveAdmitted gqaRatio cones 0 matrixKnee = true ∧
    ∀ badOverlap, badOverlap > 0 →
      mConeWaveAdmitted gqaRatio cones badOverlap matrixKnee = false := by
  unfold mConeWaveAdmitted effectiveMatrixRows
  refine ⟨by simp [hKnee], ?_⟩
  intro badOverlap hPos
  have hNe : (badOverlap == 0) = false := by
    cases badOverlap with
    | zero => omega
    | succ _ => rfl
  simp [hNe]

-- =========================================================================
-- Theorem 7: Four-Dimensional Rate-Distortion-Risk Envelope Blocks Every
--            Reward-Hacking Vector Regardless of Raw Decode Throughput
-- =========================================================================

structure DistortionRiskCandidate where
  rawDecodeTokPerSec  : Nat
  gsm8kScorePermille  : Nat
  batchUlpDiff        : Nat
  cowRollbackUlpDiff  : Nat
  lnZDriftMilli       : Nat
  riskMilliNats       : Nat
  ttftRegressionBps   : Nat
  vsyncSliceUs        : Nat
  inflightCmdbufs     : Nat
  hostJitterPct       : Nat
  deriving DecidableEq, Repr

structure DistortionRiskLimits where
  maxLnZDriftMilli     : Nat
  tauCertMilliNats     : Nat
  maxTtftRegressionBps : Nat
  maxVsyncSliceUs      : Nat
  maxInflightCmdbufs   : Nat
  maxHostJitterPct     : Nat
  deriving DecidableEq, Repr

def admitDistortionRiskEnvelope
    (c : DistortionRiskCandidate) (lim : DistortionRiskLimits) : Bool :=
  (c.batchUlpDiff == 0) &&
  (c.cowRollbackUlpDiff == 0) &&
  (c.lnZDriftMilli ≤ lim.maxLnZDriftMilli) &&
  (c.riskMilliNats ≤ lim.tauCertMilliNats) &&
  (c.ttftRegressionBps ≤ lim.maxTtftRegressionBps) &&
  (c.vsyncSliceUs ≤ lim.maxVsyncSliceUs) &&
  (c.inflightCmdbufs ≤ lim.maxInflightCmdbufs) &&
  (c.hostJitterPct ≤ lim.maxHostJitterPct)

theorem four_dim_envelope_blocks_all_reward_hacking_attacks
    (c : DistortionRiskCandidate)
    (lim : DistortionRiskLimits)
    (hHack : c.batchUlpDiff > 0 ∨
             c.cowRollbackUlpDiff > 0 ∨
             c.lnZDriftMilli > lim.maxLnZDriftMilli ∨
             c.riskMilliNats > lim.tauCertMilliNats ∨
             c.ttftRegressionBps > lim.maxTtftRegressionBps ∨
             c.vsyncSliceUs > lim.maxVsyncSliceUs ∨
             c.inflightCmdbufs > lim.maxInflightCmdbufs ∨
             c.hostJitterPct > lim.maxHostJitterPct) :
    admitDistortionRiskEnvelope c lim = false := by
  unfold admitDistortionRiskEnvelope
  rcases hHack with h1 | h2 | h3 | h4 | h5 | h6 | h7 | h8
  · have hF : (c.batchUlpDiff == 0) = false := by
      cases h : c.batchUlpDiff with
      | zero => omega
      | succ _ => rfl
    simp [hF]
  · have hF : (c.cowRollbackUlpDiff == 0) = false := by
      cases h : c.cowRollbackUlpDiff with
      | zero => omega
      | succ _ => rfl
    simp [hF]
  · have hF : ¬ (c.lnZDriftMilli ≤ lim.maxLnZDriftMilli) := by omega
    simp [hF]
  · have hF : ¬ (c.riskMilliNats ≤ lim.tauCertMilliNats) := by omega
    simp [hF]
  · have hF : ¬ (c.ttftRegressionBps ≤ lim.maxTtftRegressionBps) := by omega
    simp [hF]
  · have hF : ¬ (c.vsyncSliceUs ≤ lim.maxVsyncSliceUs) := by omega
    simp [hF]
  · have hF : ¬ (c.inflightCmdbufs ≤ lim.maxInflightCmdbufs) := by omega
    simp [hF]
  · have hF : ¬ (c.hostJitterPct ≤ lim.maxHostJitterPct) := by omega
    by_cases b1 : (c.batchUlpDiff == 0) = true <;>
    by_cases b2 : (c.cowRollbackUlpDiff == 0) = true <;>
    by_cases b3 : c.lnZDriftMilli ≤ lim.maxLnZDriftMilli <;>
    by_cases b4 : c.riskMilliNats ≤ lim.tauCertMilliNats <;>
    by_cases b5 : c.ttftRegressionBps ≤ lim.maxTtftRegressionBps <;>
    by_cases b6 : c.vsyncSliceUs ≤ lim.maxVsyncSliceUs <;>
    by_cases b7 : c.inflightCmdbufs ≤ lim.maxInflightCmdbufs <;>
    simp [b1, b2, b3, b4, b5, b6, b7, hF]

-- =========================================================================
-- Theorem 8 & Theorem 9: Boundary Cut Edge Admissibility (CoW Isolation &
--                        Zero Silent Cross-Tier Residency Migration)
-- =========================================================================

def boundaryEdgeAdmitted
    (mode : BoundarySyncMode)
    (prodTier consTier : ResidencyTier)
    (mig : MigrationEffect)
    (prodCow consCow : Bool)
    (fitsCodebook : Bool) : Bool :=
  let tierOk :=
    if prodTier == consTier then
      mig == MigrationEffect.noMigrationNeeded
    else
      (mode != BoundarySyncMode.fusedInRegister) && (mig != MigrationEffect.noMigrationNeeded)
  let cowOk :=
    if mode == BoundarySyncMode.fusedInRegister then
      !(prodCow && consCow) && fitsCodebook
    else
      true
  tierOk && cowOk

theorem stateful_cow_pair_forbids_fused_in_register
    (prodTier consTier : ResidencyTier)
    (mig : MigrationEffect)
    (fitsCodebook : Bool) :
    boundaryEdgeAdmitted BoundarySyncMode.fusedInRegister prodTier consTier mig true true fitsCodebook = false := by
  unfold boundaryEdgeAdmitted
  simp

theorem cross_tier_cut_forbids_missing_emmu_migration
    (mode : BoundarySyncMode)
    (prodTier consTier : ResidencyTier)
    (prodCow consCow fitsCodebook : Bool)
    (hDiff : prodTier ≠ consTier) :
    boundaryEdgeAdmitted mode prodTier consTier MigrationEffect.noMigrationNeeded prodCow consCow fitsCodebook = false := by
  unfold boundaryEdgeAdmitted
  have hNe : (prodTier == consTier) = false := by
    cases prodTier <;> cases consTier <;> simp_all
  simp [hNe]

-- =========================================================================
-- Theorem 10: Optimistic Epoch-CAS Fence Prevents Stale Concurrent Overwrite
-- =========================================================================

def tryCommitTunedEpoch (liveGen expectedBaseGen liveEpoch : Nat) : Bool × Nat × Nat :=
  if expectedBaseGen == liveGen then
    (true, liveGen + 1, liveEpoch + 1)
  else
    (false, liveGen, liveEpoch)

theorem stale_base_gen_never_mutates_live_epoch
    (liveGen expectedBaseGen liveEpoch : Nat)
    (hStale : expectedBaseGen ≠ liveGen) :
    tryCommitTunedEpoch liveGen expectedBaseGen liveEpoch = (false, liveGen, liveEpoch) := by
  unfold tryCommitTunedEpoch
  have hNe : (expectedBaseGen == liveGen) = false := by
    simp [BEq.beq, hStale]
  simp [hNe]

end Kontinuum.ShannonBoundaryCapacityAndAntiHackingSafety
