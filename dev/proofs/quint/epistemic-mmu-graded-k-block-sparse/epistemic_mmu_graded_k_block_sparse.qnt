// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State-Machine Specification for Continuous Convergence-Modulated
// Graded-K Expert Budgeting (REQ-EMMU-78) and Same-Layer Exact Activation-Energy
// Block-Sparse Down-Projection (REQ-EMMU-79).

module epistemic_mmu_graded_k_block_sparse {
  pure val TOP_K : int = 8
  pure val GRADED_FLOOR : int = 2
  pure val CONV_TAU_BPS : int = 2500
  pure val GRADED_CEIL_BPS : int = 7500
  pure val MAX_SKIP_STREAK : int = 2
  pure val N_BLOCKS : int = 8
  pure val ENERGY_MASS_BPS : int = 9000
  pure val MIN_ACTIVE_BLOCKS : int = 2
  pure val MAX_LAYERS : int = 40

  var layerIdx : int
  var isAuditMode : bool
  var spineK : int
  var normalK : int
  var normalStreak : int
  var lastRhoBps : int
  var spineActiveBlocks : int
  var normalActiveBlocks : int
  var normalEnergyCoveredBps : int
  var spineViolations : int
  var auditViolations : int
  var floorViolations : int

  pure def computeGradedK(isSpine : bool, audit : bool, l : int, rho : int, streak : int) : int =
    if (audit or isSpine or l < 1) TOP_K
    else if (rho < CONV_TAU_BPS and streak < MAX_SKIP_STREAK) 0
    else if (rho >= GRADED_CEIL_BPS) TOP_K
    else {
      val num = if (rho > CONV_TAU_BPS) rho - CONV_TAU_BPS else 0
      val den = GRADED_CEIL_BPS - CONV_TAU_BPS
      val k = GRADED_FLOOR + (num * (TOP_K - GRADED_FLOOR)) / den
      if (k < GRADED_FLOOR) GRADED_FLOOR else if (k > TOP_K) TOP_K else k
    }

  pure def computeActiveBlocks(grpSpine : bool, audit : bool, rawBlocks : int) : int =
    if (audit or grpSpine) N_BLOCKS
    else if (rawBlocks < MIN_ACTIVE_BLOCKS) MIN_ACTIVE_BLOCKS
    else if (rawBlocks > N_BLOCKS) N_BLOCKS
    else rawBlocks

  action init = all {
    layerIdx' = 0,
    isAuditMode' = false,
    spineK' = TOP_K,
    normalK' = TOP_K,
    normalStreak' = 0,
    lastRhoBps' = 10000,
    spineActiveBlocks' = N_BLOCKS,
    normalActiveBlocks' = N_BLOCKS,
    normalEnergyCoveredBps' = 10000,
    spineViolations' = 0,
    auditViolations' = 0,
    floorViolations' = 0,
  }

  action stepLayer = {
    nondet rho = oneOf(Set(500, 1800, 2500, 4000, 5500, 7400, 8500, 10000))
    nondet rawBlk = oneOf(Set(1, 2, 3, 4, 6, 8))
    nondet covBps = oneOf(Set(9000, 9300, 9600, 10000))
    val nextL = if (layerIdx + 1 >= MAX_LAYERS) 0 else layerIdx + 1
    val curStreak = if (nextL == 0) 0 else normalStreak
    val sK = computeGradedK(true, isAuditMode, nextL, rho, 0)
    val nK = computeGradedK(false, isAuditMode, nextL, rho, curStreak)
    val nextStreak = if (nK == 0) curStreak + 1 else 0
    val sBlk = computeActiveBlocks(true, isAuditMode, rawBlk)
    val nBlk = computeActiveBlocks(false, isAuditMode, rawBlk)
    val sv = spineViolations + (if (sK != TOP_K or sBlk != N_BLOCKS) 1 else 0)
    val av = auditViolations + (if (isAuditMode and (nK != TOP_K or nBlk != N_BLOCKS)) 1 else 0)
    val fv = floorViolations + (if ((nK != 0 and nK < GRADED_FLOOR) or nBlk < MIN_ACTIVE_BLOCKS) 1 else 0)
    all {
      layerIdx' = nextL,
      isAuditMode' = isAuditMode,
      spineK' = sK,
      normalK' = nK,
      normalStreak' = nextStreak,
      lastRhoBps' = rho,
      spineActiveBlocks' = sBlk,
      normalActiveBlocks' = nBlk,
      normalEnergyCoveredBps' = if (isAuditMode) 10000 else covBps,
      spineViolations' = sv,
      auditViolations' = av,
      floorViolations' = fv,
    }
  }

  action toggleAudit = all {
    layerIdx' = 0,
    isAuditMode' = not(isAuditMode),
    spineK' = TOP_K,
    normalK' = TOP_K,
    normalStreak' = 0,
    lastRhoBps' = 10000,
    spineActiveBlocks' = N_BLOCKS,
    normalActiveBlocks' = N_BLOCKS,
    normalEnergyCoveredBps' = 10000,
    spineViolations' = spineViolations,
    auditViolations' = auditViolations,
    floorViolations' = floorViolations,
  }

  action step = any {
    stepLayer,
    toggleAudit,
  }

  val invSpineImmune : bool =
    spineK == TOP_K and spineActiveBlocks == N_BLOCKS and spineViolations == 0

  val invAuditExact : bool =
    (not(isAuditMode) or (normalK == TOP_K and normalActiveBlocks == N_BLOCKS)) and auditViolations == 0

  val invStreakBounded : bool =
    normalStreak >= 0 and normalStreak <= MAX_SKIP_STREAK

  val invGradedKBounded : bool =
    (normalK == 0 or (normalK >= GRADED_FLOOR and normalK <= TOP_K)) and floorViolations == 0

  val invBlockSparseBounded : bool =
    normalActiveBlocks >= MIN_ACTIVE_BLOCKS and normalActiveBlocks <= N_BLOCKS and
    normalEnergyCoveredBps >= ENERGY_MASS_BPS

  val invWarmupFull : bool =
    (layerIdx != 0) or (normalK == TOP_K and normalStreak == 0)

  val allInvariants : bool = and {
    invSpineImmune,
    invAuditExact,
    invStreakBounded,
    invGradedKBounded,
    invBlockSparseBounded,
    invWarmupFull,
  }
}
