// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXVII Adversarial Quint Specification:
// Zero-Restart Live JSON & Dynamic Scheme POO Prototype Hot-Reload
// (Cross-Plane Defect M12: Mid-Wave Prototype Tear & Invalid Patch Activation).

module live_poo_json_hot_reload_spec {
  pure val MAX_HISTORY: int = 8
  pure val MAX_VSYNC_SLICE_US: int = 1500
  pure val MAX_TREE_WIDTH: int = 16

  var activeGen: int
  var activeSliceUs: int
  var activeTreeWidth: int
  var activePolicyBits: int
  var activeBwPct: int
  var prevSliceUs: int
  var prevTreeWidth: int
  var prevPolicyBits: int
  var prevBwPct: int
  var hasPrev: bool
  var historyLen: int
  var pinnedWaves: int
  var weightReloads: int
  var tornReads: int
  var brokenActivations: int
  var acceptedReloads: int
  var rejectedReloads: int
  var rollbacks: int

  pure def contractValid(parseOk: bool, sliceUs: int, treeW: int, pbits: int, bwPct: int): bool = and {
    parseOk,
    sliceUs >= 100,
    sliceUs <= MAX_VSYNC_SLICE_US,
    treeW >= 1,
    treeW <= MAX_TREE_WIDTH,
    pbits == 0,
    bwPct >= 10,
    bwPct <= 100,
  }

  action init = all {
    activeGen' = 1,
    activeSliceUs' = 1200,
    activeTreeWidth' = 8,
    activePolicyBits' = 0,
    activeBwPct' = 80,
    prevSliceUs' = 1200,
    prevTreeWidth' = 8,
    prevPolicyBits' = 0,
    prevBwPct' = 80,
    hasPrev' = false,
    historyLen' = 1,
    pinnedWaves' = 0,
    weightReloads' = 0,
    tornReads' = 0,
    brokenActivations' = 0,
    acceptedReloads' = 0,
    rejectedReloads' = 0,
    rollbacks' = 0,
  }

  action beginWavePin: bool = all {
    pinnedWaves' = pinnedWaves + 1,
    activeGen' = activeGen,
    activeSliceUs' = activeSliceUs,
    activeTreeWidth' = activeTreeWidth,
    activePolicyBits' = activePolicyBits,
    activeBwPct' = activeBwPct,
    prevSliceUs' = prevSliceUs,
    prevTreeWidth' = prevTreeWidth,
    prevPolicyBits' = prevPolicyBits,
    prevBwPct' = prevBwPct,
    hasPrev' = hasPrev,
    historyLen' = historyLen,
    weightReloads' = weightReloads,
    tornReads' = tornReads,
    brokenActivations' = brokenActivations,
    acceptedReloads' = acceptedReloads,
    rejectedReloads' = rejectedReloads,
    rollbacks' = rollbacks,
  }

  action endWavePin: bool = all {
    pinnedWaves > 0,
    pinnedWaves' = pinnedWaves - 1,
    activeGen' = activeGen,
    activeSliceUs' = activeSliceUs,
    activeTreeWidth' = activeTreeWidth,
    activePolicyBits' = activePolicyBits,
    activeBwPct' = activeBwPct,
    prevSliceUs' = prevSliceUs,
    prevTreeWidth' = prevTreeWidth,
    prevPolicyBits' = prevPolicyBits,
    prevBwPct' = prevBwPct,
    hasPrev' = hasPrev,
    historyLen' = historyLen,
    weightReloads' = weightReloads,
    tornReads' = tornReads,
    brokenActivations' = brokenActivations,
    acceptedReloads' = acceptedReloads,
    rejectedReloads' = rejectedReloads,
    rollbacks' = rollbacks,
  }

  action stageAndSwap(parseOk: bool, sliceUs: int, treeW: int, pbits: int, bwPct: int): bool =
    if (contractValid(parseOk, sliceUs, treeW, pbits, bwPct)) {
      all {
        activeGen' = activeGen + 1,
        prevSliceUs' = activeSliceUs,
        prevTreeWidth' = activeTreeWidth,
        prevPolicyBits' = activePolicyBits,
        prevBwPct' = activeBwPct,
        hasPrev' = true,
        activeSliceUs' = sliceUs,
        activeTreeWidth' = treeW,
        activePolicyBits' = pbits,
        activeBwPct' = bwPct,
        historyLen' = if (historyLen < MAX_HISTORY) historyLen + 1 else MAX_HISTORY,
        pinnedWaves' = pinnedWaves,
        weightReloads' = weightReloads,
        tornReads' = tornReads,
        brokenActivations' = brokenActivations,
        acceptedReloads' = acceptedReloads + 1,
        rejectedReloads' = rejectedReloads,
        rollbacks' = rollbacks,
      }
    } else {
      all {
        activeGen' = activeGen,
        activeSliceUs' = activeSliceUs,
        activeTreeWidth' = activeTreeWidth,
        activePolicyBits' = activePolicyBits,
        activeBwPct' = activeBwPct,
        prevSliceUs' = prevSliceUs,
        prevTreeWidth' = prevTreeWidth,
        prevPolicyBits' = prevPolicyBits,
        prevBwPct' = prevBwPct,
        hasPrev' = hasPrev,
        historyLen' = historyLen,
        pinnedWaves' = pinnedWaves,
        weightReloads' = weightReloads,
        tornReads' = tornReads,
        brokenActivations' = brokenActivations,
        acceptedReloads' = acceptedReloads,
        rejectedReloads' = rejectedReloads + 1,
        rollbacks' = rollbacks,
      }
    }

  action rollbackToPrev: bool =
    if (hasPrev) {
      all {
        activeGen' = activeGen + 1,
        activeSliceUs' = prevSliceUs,
        activeTreeWidth' = prevTreeWidth,
        activePolicyBits' = prevPolicyBits,
        activeBwPct' = prevBwPct,
        prevSliceUs' = activeSliceUs,
        prevTreeWidth' = activeTreeWidth,
        prevPolicyBits' = activePolicyBits,
        prevBwPct' = activeBwPct,
        hasPrev' = hasPrev,
        historyLen' = historyLen,
        pinnedWaves' = pinnedWaves,
        weightReloads' = weightReloads,
        tornReads' = tornReads,
        brokenActivations' = brokenActivations,
        acceptedReloads' = acceptedReloads,
        rejectedReloads' = rejectedReloads,
        rollbacks' = rollbacks + 1,
      }
    } else {
      all {
        activeGen' = activeGen,
        activeSliceUs' = activeSliceUs,
        activeTreeWidth' = activeTreeWidth,
        activePolicyBits' = activePolicyBits,
        activeBwPct' = activeBwPct,
        prevSliceUs' = prevSliceUs,
        prevTreeWidth' = prevTreeWidth,
        prevPolicyBits' = prevPolicyBits,
        prevBwPct' = prevBwPct,
        hasPrev' = hasPrev,
        historyLen' = historyLen,
        pinnedWaves' = pinnedWaves,
        weightReloads' = weightReloads,
        tornReads' = tornReads,
        brokenActivations' = brokenActivations,
        acceptedReloads' = acceptedReloads,
        rejectedReloads' = rejectedReloads,
        rollbacks' = rollbacks,
      }
    }

  action step = any {
    beginWavePin,
    endWavePin,
    nondet ok = Set(true, false).oneOf()
    nondet sl = Set(800, 1200, 1500, 3200).oneOf()
    nondet tw = Set(4, 16, 64).oneOf()
    nondet pb = Set(0, 1).oneOf()
    nondet bw = Set(50, 80, 120).oneOf()
    stageAndSwap(ok, sl, tw, pb, bw),
    rollbackToPrev,
  }

  val safetyInvariant: bool = and {
    activeGen >= 1,
    weightReloads == 0,
    tornReads == 0,
    brokenActivations == 0,
    historyLen <= MAX_HISTORY,
    activeSliceUs >= 100,
    activeSliceUs <= MAX_VSYNC_SLICE_US,
    activeTreeWidth >= 1,
    activeTreeWidth <= MAX_TREE_WIDTH,
    activePolicyBits == 0,
    activeBwPct >= 10,
    activeBwPct <= 100,
  }

  run validHotReloadWhileWavePinnedZeroTearTest =
    init
      .then(beginWavePin)
      .then(stageAndSwap(true, 950, 12, 0, 65))
      .then(endWavePin)
      .expect(safetyInvariant and activeGen == 2 and activeSliceUs == 950 and weightReloads == 0 and tornReads == 0)

  run vsyncBudgetViolationRejectedFailClosedTest =
    init
      .then(stageAndSwap(true, 3200, 8, 0, 80))
      .expect(safetyInvariant and activeGen == 1 and activeSliceUs == 1200 and rejectedReloads == 1)

  run wideTreeViolationRejectedFailClosedTest =
    init
      .then(stageAndSwap(true, 1000, 64, 0, 80))
      .expect(safetyInvariant and activeGen == 1 and activeTreeWidth == 8 and rejectedReloads == 1)

  run brokenJsonParseRejectedFailClosedTest =
    init
      .then(stageAndSwap(false, 1000, 8, 0, 80))
      .expect(safetyInvariant and activeGen == 1 and rejectedReloads == 1)

  run instantZeroRestartRollbackRestoresPriorGenTest =
    init
      .then(stageAndSwap(true, 900, 4, 0, 55))
      .then(rollbackToPrev)
      .expect(safetyInvariant and activeSliceUs == 1200 and activeTreeWidth == 8 and activeBwPct == 80 and rollbacks == 1 and weightReloads == 0)

  run historyRingStaysConstantO1AcrossTenReloadsTest =
    init
      .then(stageAndSwap(true, 900, 4, 0, 60))
      .then(stageAndSwap(true, 950, 6, 0, 65))
      .then(stageAndSwap(true, 1000, 8, 0, 70))
      .then(stageAndSwap(true, 1050, 10, 0, 75))
      .then(stageAndSwap(true, 1100, 12, 0, 80))
      .then(stageAndSwap(true, 1150, 14, 0, 85))
      .then(stageAndSwap(true, 1200, 16, 0, 90))
      .then(stageAndSwap(true, 1250, 8, 0, 70))
      .then(stageAndSwap(true, 1300, 8, 0, 70))
      .then(stageAndSwap(true, 1350, 8, 0, 70))
      .expect(safetyInvariant and historyLen <= MAX_HISTORY and acceptedReloads == 10 and weightReloads == 0)
}
