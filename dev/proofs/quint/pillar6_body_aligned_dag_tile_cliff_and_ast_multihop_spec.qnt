// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State-Machine Model for Pillar 6:
//   1. Body-Aligned (ALAP-1) Concurrent GPU Tape DAG Scheduling
//   2. Shannon Hardware-Tile-Cliff Verify-Cap Law (M_tile = 8 quantum)
//   3. Multi-Hop Streaming AST, Block-Indentation & Symbol-Table Continuation
//
// Includes 6 explicit bug mutants verified caught by Quint simulation.

module pillar6_body_aligned_dag_tile_cliff_and_ast_multihop_spec {

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  // ---- 1. Body-Aligned (ALAP-1) DAG Scheduling ----
  pure def bodyAlignedRaw(asap: int, alap: int): int =
    if (alap - asap >= 2) alap - 1 else alap

  pure def bodyAlignedClamp(cur: int, succLvl: int): int =
    if (succLvl <= 0) 0
    else if (cur < succLvl) cur
    else succLvl - 1

  // ---- 2. Shannon Hardware-Tile-Cliff Verify-Cap ----
  pure def tileCliffCrossingAdmissible(
    tileM: int, candW: int, baseElMilli: int, extGainMilli: int,
    tauTileUs: int, tauOverUs: int
  ): bool =
    if (candW <= tileM) true
    else if (tauTileUs <= 0 or tauOverUs <= 0 or baseElMilli <= 0 or extGainMilli <= 0) false
    else (baseElMilli + extGainMilli) * tauTileUs > baseElMilli * tauOverUs

  pure def tileCliffVerifyCap(
    rawCap: int, tileM: int, baseElMilli: int, extGainMilli: int,
    tauTileUs: int, tauOverUs: int
  ): int =
    if (rawCap <= tileM or tileM < 2) rawCap
    else if (tileCliffCrossingAdmissible(tileM, rawCap, baseElMilli, extGainMilli, tauTileUs, tauOverUs)) rawCap
    else tileM

  // ---- 3. Multi-Hop Streaming AST & Indentation ----
  pure def astMultihopChainBudget(maxChain: int, hopsCap: int, availSlots: int, inCode: bool): int =
    if (not(inCode) or availSlots < 2 or maxChain < 2) 0
    else minInt(availSlots, minInt(maxChain, maxInt(2, hopsCap)))

  pure def astIndentContinuationAdmissible(
    inCode: bool, afterNl: bool, lastLineColon: bool, indentTokValid: bool, inString: bool
  ): bool =
    inCode and not(inString) and afterNl and lastLineColon and indentTokValid

  // ---- State Variables ----
  var dagMaxLvl: int
  var dagLastNodeLvl: int
  var dagLastSuccLvl: int
  var dagCriticalPreserved: bool

  var cfgTileM: int
  var lastRawCap: int
  var lastEffCap: int
  var lastBaseEl: int
  var lastExtGain: int
  var lastTauTile: int
  var lastTauOver: int

  var inCode: bool
  var inString: bool
  var afterNl: bool
  var lastColon: bool
  var indentValid: bool
  var lastAvailSlots: int
  var lastMaxChain: int
  var lastAstBudget: int
  var lastIndentFired: bool

  action init = all {
    dagMaxLvl' = 7,
    dagLastNodeLvl' = 4,
    dagLastSuccLvl' = 5,
    dagCriticalPreserved' = true,
    cfgTileM' = 8,
    lastRawCap' = 8,
    lastEffCap' = 8,
    lastBaseEl' = 3100,
    lastExtGain' = 0,
    lastTauTile' = 53274,
    lastTauOver' = 76450,
    inCode' = false,
    inString' = false,
    afterNl' = false,
    lastColon' = false,
    indentValid' = false,
    lastAvailSlots' = 4,
    lastMaxChain' = 12,
    lastAstBudget' = 0,
    lastIndentFired' = false,
  }

  action stepDagSchedule = {
    nondet maxl = oneOf(Set(3, 5, 7, 9))
    nondet asap = oneOf(Set(0, 1, 2, 3))
    nondet slack = oneOf(Set(0, 1, 2, 3, 4))
    nondet succDelta = oneOf(Set(1, 2))
    val alap = minInt(maxl, asap + slack)
    val succLvl = minInt(maxl, maxInt(1, alap + succDelta))
    val rawLvl = bodyAlignedRaw(asap, alap)
    val effLvl = bodyAlignedClamp(rawLvl, succLvl)
    val critOk = if (asap == alap) (rawLvl == asap) else true
    all {
      dagMaxLvl' = maxl,
      dagLastNodeLvl' = effLvl,
      dagLastSuccLvl' = succLvl,
      dagCriticalPreserved' = critOk,
      cfgTileM' = cfgTileM,
      lastRawCap' = lastRawCap,
      lastEffCap' = lastEffCap,
      lastBaseEl' = lastBaseEl,
      lastExtGain' = lastExtGain,
      lastTauTile' = lastTauTile,
      lastTauOver' = lastTauOver,
      inCode' = inCode,
      inString' = inString,
      afterNl' = afterNl,
      lastColon' = lastColon,
      indentValid' = indentValid,
      lastAvailSlots' = lastAvailSlots,
      lastMaxChain' = lastMaxChain,
      lastAstBudget' = lastAstBudget,
      lastIndentFired' = lastIndentFired,
    }
  }

  action stepTileCliffArbitrate = {
    nondet rawCap = oneOf(Set(1, 2, 4, 8, 9, 10, 12, 16))
    nondet baseEl = oneOf(Set(1800, 2800, 3100, 4000))
    nondet extGain = oneOf(Set(0, 200, 350, 800, 1600, 2400))
    nondet tauTile = oneOf(Set(45000, 53274))
    nondet tauOver = oneOf(Set(65000, 73953, 76450, 83918))
    val effCap = tileCliffVerifyCap(rawCap, cfgTileM, baseEl, extGain, tauTile, tauOver)
    all {
      dagMaxLvl' = dagMaxLvl,
      dagLastNodeLvl' = dagLastNodeLvl,
      dagLastSuccLvl' = dagLastSuccLvl,
      dagCriticalPreserved' = dagCriticalPreserved,
      cfgTileM' = cfgTileM,
      lastRawCap' = rawCap,
      lastEffCap' = effCap,
      lastBaseEl' = baseEl,
      lastExtGain' = extGain,
      lastTauTile' = tauTile,
      lastTauOver' = tauOver,
      inCode' = inCode,
      inString' = inString,
      afterNl' = afterNl,
      lastColon' = lastColon,
      indentValid' = indentValid,
      lastAvailSlots' = lastAvailSlots,
      lastMaxChain' = lastMaxChain,
      lastAstBudget' = lastAstBudget,
      lastIndentFired' = lastIndentFired,
    }
  }

  action stepAstMultihop = {
    nondet codeF = oneOf(Set(false, true))
    nondet strF = oneOf(Set(false, true))
    nondet nlF = oneOf(Set(false, true))
    nondet colF = oneOf(Set(false, true))
    nondet indF = oneOf(Set(false, true))
    nondet avail = oneOf(Set(0, 1, 2, 4, 6, 8))
    nondet hopsCap = oneOf(Set(1, 2, 4, 6, 10))
    nondet maxCh = oneOf(Set(4, 8, 12))
    val bud = astMultihopChainBudget(maxCh, hopsCap, avail, codeF)
    val indFire = astIndentContinuationAdmissible(codeF, nlF, colF, indF, strF)
    all {
      dagMaxLvl' = dagMaxLvl,
      dagLastNodeLvl' = dagLastNodeLvl,
      dagLastSuccLvl' = dagLastSuccLvl,
      dagCriticalPreserved' = dagCriticalPreserved,
      cfgTileM' = cfgTileM,
      lastRawCap' = lastRawCap,
      lastEffCap' = lastEffCap,
      lastBaseEl' = lastBaseEl,
      lastExtGain' = lastExtGain,
      lastTauTile' = lastTauTile,
      lastTauOver' = lastTauOver,
      inCode' = codeF,
      inString' = strF,
      afterNl' = nlF,
      lastColon' = colF,
      indentValid' = indF,
      lastAvailSlots' = avail,
      lastMaxChain' = maxCh,
      lastAstBudget' = bud,
      lastIndentFired' = indFire,
    }
  }

  action step = any {
    stepDagSchedule,
    stepTileCliffArbitrate,
    stepAstMultihop,
  }

  // ---- Safety Invariants ----
  val invDagStrictHazardOrder: bool =
    dagLastNodeLvl < dagLastSuccLvl and dagLastNodeLvl <= dagMaxLvl and dagCriticalPreserved

  val invTileCliffThroughputDominance: bool =
    if (lastEffCap > cfgTileM)
      (lastBaseEl + lastExtGain) * lastTauTile > lastBaseEl * lastTauOver
    else
      true

  val invTileCliffCapBounded: bool =
    lastEffCap >= 1 and lastEffCap <= lastRawCap

  val invAstProseAndStringSafe: bool =
    (if (not(inCode)) (lastAstBudget == 0 and not(lastIndentFired)) else true) and
    (if (inString) not(lastIndentFired) else true)

  val invAstMultihopBounded: bool =
    lastAstBudget >= 0 and lastAstBudget <= lastAvailSlots and lastAstBudget <= lastMaxChain

  val invAll: bool =
    invDagStrictHazardOrder and
    invTileCliffThroughputDominance and
    invTileCliffCapBounded and
    invAstProseAndStringSafe and
    invAstMultihopBounded

  // ---- 6 Explicit Bug Mutants (each must violate invAll) ----
  action mutant1DropBackwardClamp = all {
    dagMaxLvl' = 7,
    dagLastNodeLvl' = 5,
    dagLastSuccLvl' = 5,
    dagCriticalPreserved' = true,
    cfgTileM' = cfgTileM, lastRawCap' = lastRawCap, lastEffCap' = lastEffCap,
    lastBaseEl' = lastBaseEl, lastExtGain' = lastExtGain,
    lastTauTile' = lastTauTile, lastTauOver' = lastTauOver,
    inCode' = inCode, inString' = inString, afterNl' = afterNl,
    lastColon' = lastColon, indentValid' = indentValid,
    lastAvailSlots' = lastAvailSlots, lastMaxChain' = lastMaxChain,
    lastAstBudget' = lastAstBudget, lastIndentFired' = lastIndentFired,
  }

  action mutant2AllowLowGainCliffCrossing = all {
    dagMaxLvl' = dagMaxLvl, dagLastNodeLvl' = dagLastNodeLvl,
    dagLastSuccLvl' = dagLastSuccLvl, dagCriticalPreserved' = dagCriticalPreserved,
    cfgTileM' = 8, lastRawCap' = 12, lastEffCap' = 12,
    lastBaseEl' = 3100, lastExtGain' = 350, lastTauTile' = 53274, lastTauOver' = 76450,
    inCode' = inCode, inString' = inString, afterNl' = afterNl,
    lastColon' = lastColon, indentValid' = indentValid,
    lastAvailSlots' = lastAvailSlots, lastMaxChain' = lastMaxChain,
    lastAstBudget' = lastAstBudget, lastIndentFired' = lastIndentFired,
  }

  action mutant3CapExceedsRawCap = all {
    dagMaxLvl' = dagMaxLvl, dagLastNodeLvl' = dagLastNodeLvl,
    dagLastSuccLvl' = dagLastSuccLvl, dagCriticalPreserved' = dagCriticalPreserved,
    cfgTileM' = 8, lastRawCap' = 4, lastEffCap' = 8,
    lastBaseEl' = lastBaseEl, lastExtGain' = lastExtGain,
    lastTauTile' = lastTauTile, lastTauOver' = lastTauOver,
    inCode' = inCode, inString' = inString, afterNl' = afterNl,
    lastColon' = lastColon, indentValid' = indentValid,
    lastAvailSlots' = lastAvailSlots, lastMaxChain' = lastMaxChain,
    lastAstBudget' = lastAstBudget, lastIndentFired' = lastIndentFired,
  }

  action mutant4IndentInsideString = all {
    dagMaxLvl' = dagMaxLvl, dagLastNodeLvl' = dagLastNodeLvl,
    dagLastSuccLvl' = dagLastSuccLvl, dagCriticalPreserved' = dagCriticalPreserved,
    cfgTileM' = cfgTileM, lastRawCap' = lastRawCap, lastEffCap' = lastEffCap,
    lastBaseEl' = lastBaseEl, lastExtGain' = lastExtGain,
    lastTauTile' = lastTauTile, lastTauOver' = lastTauOver,
    inCode' = true, inString' = true, afterNl' = true,
    lastColon' = true, indentValid' = true,
    lastAvailSlots' = 4, lastMaxChain' = 12,
    lastAstBudget' = 4, lastIndentFired' = true,
  }

  action mutant5MultihopInProse = all {
    dagMaxLvl' = dagMaxLvl, dagLastNodeLvl' = dagLastNodeLvl,
    dagLastSuccLvl' = dagLastSuccLvl, dagCriticalPreserved' = dagCriticalPreserved,
    cfgTileM' = cfgTileM, lastRawCap' = lastRawCap, lastEffCap' = lastEffCap,
    lastBaseEl' = lastBaseEl, lastExtGain' = lastExtGain,
    lastTauTile' = lastTauTile, lastTauOver' = lastTauOver,
    inCode' = false, inString' = false, afterNl' = false,
    lastColon' = false, indentValid' = false,
    lastAvailSlots' = 4, lastMaxChain' = 12,
    lastAstBudget' = 3, lastIndentFired' = false,
  }

  action mutant6BudgetExceedsAvailSlots = all {
    dagMaxLvl' = dagMaxLvl, dagLastNodeLvl' = dagLastNodeLvl,
    dagLastSuccLvl' = dagLastSuccLvl, dagCriticalPreserved' = dagCriticalPreserved,
    cfgTileM' = cfgTileM, lastRawCap' = lastRawCap, lastEffCap' = lastEffCap,
    lastBaseEl' = lastBaseEl, lastExtGain' = lastExtGain,
    lastTauTile' = lastTauTile, lastTauOver' = lastTauOver,
    inCode' = true, inString' = false, afterNl' = false,
    lastColon' = false, indentValid' = false,
    lastAvailSlots' = 3, lastMaxChain' = 12,
    lastAstBudget' = 6, lastIndentFired' = false,
  }
}
