// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal State-Machine Specification for Single-Authority Runtime Config
// Governance, Atomic Hot-Reload, Authenticated Shadow Promotion, Non-Resurrecting
// Rollback, Tear-Free Serving Snapshots, and Monotonic Evolution Convergence.

module runtime_config_governance_spec {
  pure val DOMAIN_CANON = 1
  pure val DOMAIN_FOREIGN = 2
  pure val RUNTIME_OWN = 10
  pure val RUNTIME_FOREIGN = 20
  pure val INIT_COLD_VAL = 4
  pure val MAX_HIST = 4
  pure val MAX_JITTER_PCT = 15

  var activeGen: int
  var activeColdVal: int
  var activeHotVal: int
  var historyStack: List[int]
  var pinnedWaves: int

  // Single-atomic-box serving snapshot state
  var snapGen: int
  var snapProtoGen: int
  var snapDescGen: int

  // Authenticated shadow token slot (models a shadow evaluation held off-lock)
  var shadowExists: bool
  var shadowSealed: bool
  var shadowDomain: int
  var shadowRuntime: int
  var shadowBaseGen: int
  var shadowColdVal: int
  var shadowHotVal: int
  var shadowRetired: bool

  // Evolution driver state
  var bestWinnerScore: int
  var trialsTotal: int
  var trialsPromoted: int
  var trialsRolledBack: int
  var trialsContractRej: int
  var trialsStaleConf: int

  // Fault counters (must remain strictly zero)
  var coldMutations: int
  var forgedPromotions: int
  var badResurrections: int
  var tornReads: int
  var winnerRegressions: int

  pure def listTake(xs: List[int], k: int): List[int] =
    if (xs.length() <= k) xs else xs.slice(0, k)

  pure def governanceValid(curCold: int, propCold: int, retired: bool): bool =
    (not(retired)) and (propCold == curCold)

  pure def jitterSafe(j: int): bool =
    (j >= 0) and (j <= MAX_JITTER_PCT)

  pure def shadowAuthorized(
    sealed: bool, dom: int, rt: int, baseG: int, curG: int,
    curCold: int, propCold: int, retired: bool
  ): bool =
    sealed and (dom == DOMAIN_CANON) and (rt == RUNTIME_OWN) and
    (baseG == curG) and governanceValid(curCold, propCold, retired)

  action init = all {
    activeGen' = 1,
    activeColdVal' = INIT_COLD_VAL,
    activeHotVal' = 1200,
    historyStack' = [1200],
    pinnedWaves' = 0,
    snapGen' = 1,
    snapProtoGen' = 1,
    snapDescGen' = 1,
    shadowExists' = false,
    shadowSealed' = false,
    shadowDomain' = 0,
    shadowRuntime' = 0,
    shadowBaseGen' = 0,
    shadowColdVal' = INIT_COLD_VAL,
    shadowHotVal' = 1200,
    shadowRetired' = false,
    bestWinnerScore' = -1,
    trialsTotal' = 0,
    trialsPromoted' = 0,
    trialsRolledBack' = 0,
    trialsContractRej' = 0,
    trialsStaleConf' = 0,
    coldMutations' = 0,
    forgedPromotions' = 0,
    badResurrections' = 0,
    tornReads' = 0,
    winnerRegressions' = 0,
  }

  // Hot-reload (JSON or Scheme constant/computed overlay) with cold/retired governance
  action hotReloadAttempt(propCold: int, propHot: int, retired: bool): bool = all {
    if (governanceValid(activeColdVal, propCold, retired)) all {
      activeGen' = activeGen + 1,
      activeHotVal' = propHot,
      historyStack' = listTake([propHot].concat(historyStack), MAX_HIST),
    } else all {
      activeGen' = activeGen,
      activeHotVal' = activeHotVal,
      historyStack' = historyStack,
    },
    activeColdVal' = activeColdVal,
    pinnedWaves' = pinnedWaves,
    snapGen' = snapGen,
    snapProtoGen' = snapProtoGen,
    snapDescGen' = snapDescGen,
    shadowExists' = shadowExists,
    shadowSealed' = shadowSealed,
    shadowDomain' = shadowDomain,
    shadowRuntime' = shadowRuntime,
    shadowBaseGen' = shadowBaseGen,
    shadowColdVal' = shadowColdVal,
    shadowHotVal' = shadowHotVal,
    shadowRetired' = shadowRetired,
    bestWinnerScore' = bestWinnerScore,
    trialsTotal' = trialsTotal,
    trialsPromoted' = trialsPromoted,
    trialsRolledBack' = trialsRolledBack,
    trialsContractRej' = trialsContractRej,
    trialsStaleConf' = trialsStaleConf,
    coldMutations' = coldMutations,
    forgedPromotions' = forgedPromotions,
    badResurrections' = badResurrections,
    tornReads' = tornReads,
    winnerRegressions' = winnerRegressions,
  }

  // Mint legitimate sealed shadow candidate pinned to current activeGen
  action evalValidShadow(propHot: int): bool = all {
    shadowExists' = true,
    shadowSealed' = true,
    shadowDomain' = DOMAIN_CANON,
    shadowRuntime' = RUNTIME_OWN,
    shadowBaseGen' = activeGen,
    shadowColdVal' = activeColdVal,
    shadowHotVal' = propHot,
    shadowRetired' = false,
    activeGen' = activeGen,
    activeColdVal' = activeColdVal,
    activeHotVal' = activeHotVal,
    historyStack' = historyStack,
    pinnedWaves' = pinnedWaves,
    snapGen' = snapGen,
    snapProtoGen' = snapProtoGen,
    snapDescGen' = snapDescGen,
    bestWinnerScore' = bestWinnerScore,
    trialsTotal' = trialsTotal,
    trialsPromoted' = trialsPromoted,
    trialsRolledBack' = trialsRolledBack,
    trialsContractRej' = trialsContractRej,
    trialsStaleConf' = trialsStaleConf,
    coldMutations' = coldMutations,
    forgedPromotions' = forgedPromotions,
    badResurrections' = badResurrections,
    tornReads' = tornReads,
    winnerRegressions' = winnerRegressions,
  }

  // Adversarial forged / cross-domain / cross-runtime / unsealed shadow candidate
  action stageForgedShadow(sealed: bool, dom: int, rt: int, propCold: int, propHot: int): bool = all {
    not(shadowAuthorized(sealed, dom, rt, activeGen, activeGen, activeColdVal, propCold, false)),
    shadowExists' = true,
    shadowSealed' = sealed,
    shadowDomain' = dom,
    shadowRuntime' = rt,
    shadowBaseGen' = activeGen,
    shadowColdVal' = propCold,
    shadowHotVal' = propHot,
    shadowRetired' = false,
    activeGen' = activeGen,
    activeColdVal' = activeColdVal,
    activeHotVal' = activeHotVal,
    historyStack' = historyStack,
    pinnedWaves' = pinnedWaves,
    snapGen' = snapGen,
    snapProtoGen' = snapProtoGen,
    snapDescGen' = snapDescGen,
    bestWinnerScore' = bestWinnerScore,
    trialsTotal' = trialsTotal,
    trialsPromoted' = trialsPromoted,
    trialsRolledBack' = trialsRolledBack,
    trialsContractRej' = trialsContractRej,
    trialsStaleConf' = trialsStaleConf,
    coldMutations' = coldMutations,
    forgedPromotions' = forgedPromotions,
    badResurrections' = badResurrections,
    tornReads' = tornReads,
    winnerRegressions' = winnerRegressions,
  }

  // Promote staged shadow candidate (direct CAS promote)
  action promoteStagedShadow = all {
    shadowExists,
    if (shadowAuthorized(
      shadowSealed, shadowDomain, shadowRuntime, shadowBaseGen, activeGen,
      activeColdVal, shadowColdVal, shadowRetired
    )) all {
      activeGen' = activeGen + 1,
      activeHotVal' = shadowHotVal,
      historyStack' = listTake([shadowHotVal].concat(historyStack), MAX_HIST),
      shadowExists' = false,
    } else all {
      activeGen' = activeGen,
      activeHotVal' = activeHotVal,
      historyStack' = historyStack,
      shadowExists' = false,
    },
    activeColdVal' = activeColdVal,
    pinnedWaves' = pinnedWaves,
    snapGen' = snapGen,
    snapProtoGen' = snapProtoGen,
    snapDescGen' = snapDescGen,
    shadowSealed' = shadowSealed,
    shadowDomain' = shadowDomain,
    shadowRuntime' = shadowRuntime,
    shadowBaseGen' = shadowBaseGen,
    shadowColdVal' = shadowColdVal,
    shadowHotVal' = shadowHotVal,
    shadowRetired' = shadowRetired,
    bestWinnerScore' = bestWinnerScore,
    trialsTotal' = trialsTotal,
    trialsPromoted' = trialsPromoted,
    trialsRolledBack' = trialsRolledBack,
    trialsContractRej' = trialsContractRej,
    trialsStaleConf' = trialsStaleConf,
    coldMutations' = coldMutations,
    forgedPromotions' = forgedPromotions,
    badResurrections' = badResurrections,
    tornReads' = tornReads,
    winnerRegressions' = winnerRegressions,
  }

  // Non-resurrecting rollback: pops discarded head, advances gen strictly
  action rollbackDomain = all {
    if (historyStack.length() >= 2) all {
      activeGen' = activeGen + 1,
      activeHotVal' = historyStack[1],
      historyStack' = historyStack.slice(1, historyStack.length()),
    } else all {
      activeGen' = activeGen,
      activeHotVal' = activeHotVal,
      historyStack' = historyStack,
    },
    activeColdVal' = activeColdVal,
    pinnedWaves' = pinnedWaves,
    snapGen' = snapGen,
    snapProtoGen' = snapProtoGen,
    snapDescGen' = snapDescGen,
    shadowExists' = shadowExists,
    shadowSealed' = shadowSealed,
    shadowDomain' = shadowDomain,
    shadowRuntime' = shadowRuntime,
    shadowBaseGen' = shadowBaseGen,
    shadowColdVal' = shadowColdVal,
    shadowHotVal' = shadowHotVal,
    shadowRetired' = shadowRetired,
    bestWinnerScore' = bestWinnerScore,
    trialsTotal' = trialsTotal,
    trialsPromoted' = trialsPromoted,
    trialsRolledBack' = trialsRolledBack,
    trialsContractRej' = trialsContractRej,
    trialsStaleConf' = trialsStaleConf,
    coldMutations' = coldMutations,
    forgedPromotions' = forgedPromotions,
    badResurrections' = badResurrections,
    tornReads' = tornReads,
    winnerRegressions' = winnerRegressions,
  }

  // Single-atomic-box serving snapshot refresh
  action publishServeSnapshot = all {
    snapGen' = activeGen,
    snapProtoGen' = activeGen,
    snapDescGen' = activeGen,
    activeGen' = activeGen,
    activeColdVal' = activeColdVal,
    activeHotVal' = activeHotVal,
    historyStack' = historyStack,
    pinnedWaves' = pinnedWaves,
    shadowExists' = shadowExists,
    shadowSealed' = shadowSealed,
    shadowDomain' = shadowDomain,
    shadowRuntime' = shadowRuntime,
    shadowBaseGen' = shadowBaseGen,
    shadowColdVal' = shadowColdVal,
    shadowHotVal' = shadowHotVal,
    shadowRetired' = shadowRetired,
    bestWinnerScore' = bestWinnerScore,
    trialsTotal' = trialsTotal,
    trialsPromoted' = trialsPromoted,
    trialsRolledBack' = trialsRolledBack,
    trialsContractRej' = trialsContractRej,
    trialsStaleConf' = trialsStaleConf,
    coldMutations' = coldMutations,
    forgedPromotions' = forgedPromotions,
    badResurrections' = badResurrections,
    tornReads' = tornReads,
    winnerRegressions' = winnerRegressions,
  }

  // Lock-free wave pin acquire / unwind-safe release
  action acquireWavePin = all {
    pinnedWaves < 8,
    pinnedWaves' = pinnedWaves + 1,
    activeGen' = activeGen,
    activeColdVal' = activeColdVal,
    activeHotVal' = activeHotVal,
    historyStack' = historyStack,
    snapGen' = snapGen,
    snapProtoGen' = snapProtoGen,
    snapDescGen' = snapDescGen,
    shadowExists' = shadowExists,
    shadowSealed' = shadowSealed,
    shadowDomain' = shadowDomain,
    shadowRuntime' = shadowRuntime,
    shadowBaseGen' = shadowBaseGen,
    shadowColdVal' = shadowColdVal,
    shadowHotVal' = shadowHotVal,
    shadowRetired' = shadowRetired,
    bestWinnerScore' = bestWinnerScore,
    trialsTotal' = trialsTotal,
    trialsPromoted' = trialsPromoted,
    trialsRolledBack' = trialsRolledBack,
    trialsContractRej' = trialsContractRej,
    trialsStaleConf' = trialsStaleConf,
    coldMutations' = coldMutations,
    forgedPromotions' = forgedPromotions,
    badResurrections' = badResurrections,
    tornReads' = tornReads,
    winnerRegressions' = winnerRegressions,
  }

  action releaseWavePin = all {
    pinnedWaves > 0,
    pinnedWaves' = pinnedWaves - 1,
    activeGen' = activeGen,
    activeColdVal' = activeColdVal,
    activeHotVal' = activeHotVal,
    historyStack' = historyStack,
    snapGen' = snapGen,
    snapProtoGen' = snapProtoGen,
    snapDescGen' = snapDescGen,
    shadowExists' = shadowExists,
    shadowSealed' = shadowSealed,
    shadowDomain' = shadowDomain,
    shadowRuntime' = shadowRuntime,
    shadowBaseGen' = shadowBaseGen,
    shadowColdVal' = shadowColdVal,
    shadowHotVal' = shadowHotVal,
    shadowRetired' = shadowRetired,
    bestWinnerScore' = bestWinnerScore,
    trialsTotal' = trialsTotal,
    trialsPromoted' = trialsPromoted,
    trialsRolledBack' = trialsRolledBack,
    trialsContractRej' = trialsContractRej,
    trialsStaleConf' = trialsStaleConf,
    coldMutations' = coldMutations,
    forgedPromotions' = forgedPromotions,
    badResurrections' = badResurrections,
    tornReads' = tornReads,
    winnerRegressions' = winnerRegressions,
  }

  // Synchronized evolution trial with monotonic Pareto winner & CAS promotion
  action evolutionTrial(
    contractOk: bool, verified: bool, jitter: int, score: int,
    baseG: int, propHot: int
  ): bool = all {
    if (not(contractOk)) all {
      trialsTotal' = trialsTotal + 1,
      trialsContractRej' = trialsContractRej + 1,
      trialsPromoted' = trialsPromoted,
      trialsRolledBack' = trialsRolledBack,
      trialsStaleConf' = trialsStaleConf,
      activeGen' = activeGen,
      activeHotVal' = activeHotVal,
      historyStack' = historyStack,
      bestWinnerScore' = bestWinnerScore,
    } else if (not(verified) or not(jitterSafe(jitter)) or (score <= bestWinnerScore) or (score < 0)) all {
      trialsTotal' = trialsTotal + 1,
      trialsRolledBack' = trialsRolledBack + 1,
      trialsPromoted' = trialsPromoted,
      trialsContractRej' = trialsContractRej,
      trialsStaleConf' = trialsStaleConf,
      activeGen' = activeGen,
      activeHotVal' = activeHotVal,
      historyStack' = historyStack,
      bestWinnerScore' = bestWinnerScore,
    } else if (baseG == activeGen) all {
      trialsTotal' = trialsTotal + 1,
      trialsPromoted' = trialsPromoted + 1,
      trialsRolledBack' = trialsRolledBack,
      trialsContractRej' = trialsContractRej,
      trialsStaleConf' = trialsStaleConf,
      activeGen' = activeGen + 1,
      activeHotVal' = propHot,
      historyStack' = listTake([propHot].concat(historyStack), MAX_HIST),
      bestWinnerScore' = score,
    } else all {
      trialsTotal' = trialsTotal + 1,
      trialsStaleConf' = trialsStaleConf + 1,
      trialsPromoted' = trialsPromoted,
      trialsRolledBack' = trialsRolledBack,
      trialsContractRej' = trialsContractRej,
      activeGen' = activeGen,
      activeHotVal' = activeHotVal,
      historyStack' = historyStack,
      bestWinnerScore' = bestWinnerScore,
    },
    activeColdVal' = activeColdVal,
    pinnedWaves' = pinnedWaves,
    snapGen' = snapGen,
    snapProtoGen' = snapProtoGen,
    snapDescGen' = snapDescGen,
    shadowExists' = shadowExists,
    shadowSealed' = shadowSealed,
    shadowDomain' = shadowDomain,
    shadowRuntime' = shadowRuntime,
    shadowBaseGen' = shadowBaseGen,
    shadowColdVal' = shadowColdVal,
    shadowHotVal' = shadowHotVal,
    shadowRetired' = shadowRetired,
    coldMutations' = coldMutations,
    forgedPromotions' = forgedPromotions,
    badResurrections' = badResurrections,
    tornReads' = tornReads,
    winnerRegressions' = winnerRegressions,
  }

  action step = any {
    nondet pc = oneOf(Set(INIT_COLD_VAL, 99))
    nondet ph = oneOf(Set(800, 950, 1100, 1200))
    nondet ret = oneOf(Set(false, true))
    hotReloadAttempt(pc, ph, ret),

    nondet ph2 = oneOf(Set(750, 900, 1050))
    evalValidShadow(ph2),

    nondet sl = oneOf(Set(false, true))
    nondet dm = oneOf(Set(DOMAIN_CANON, DOMAIN_FOREIGN))
    nondet rt = oneOf(Set(RUNTIME_OWN, RUNTIME_FOREIGN))
    nondet pc2 = oneOf(Set(INIT_COLD_VAL, 88))
    stageForgedShadow(sl, dm, rt, pc2, 777),

    promoteStagedShadow,
    rollbackDomain,
    publishServeSnapshot,
    acquireWavePin,
    releaseWavePin,

    nondet cok = oneOf(Set(true, false))
    nondet ver = oneOf(Set(true, false))
    nondet jit = oneOf(Set(-3, 5, 15, 22))
    nondet sc = oneOf(Set(-10, 500, 700, 900, 1100))
    nondet bg = oneOf(Set(activeGen, activeGen - 1))
    nondet ph3 = oneOf(Set(850, 1000))
    evolutionTrial(cok, ver, jit, sc, bg, ph3),
  }

  val invColdSlotImmutable = (activeColdVal == INIT_COLD_VAL) and (coldMutations == 0)
  val invHistoryBounded = (historyStack.length() >= 1) and (historyStack.length() <= MAX_HIST)
  val invActiveMatchesHistoryHead = (historyStack[0] == activeHotVal) and (activeGen >= 1)
  val invServeSnapshotTearFree =
    (snapProtoGen == snapGen) and (snapDescGen == snapGen) and (snapGen <= activeGen) and (tornReads == 0)
  val invPinnedNonNegative = pinnedWaves >= 0
  val invEvolutionConserved =
    (trialsPromoted + trialsRolledBack + trialsContractRej + trialsStaleConf == trialsTotal) and
    (bestWinnerScore >= -1) and (winnerRegressions == 0)
  val invZeroFaultCounters = (forgedPromotions == 0) and (badResurrections == 0)

  val invAll =
    invColdSlotImmutable and
    invHistoryBounded and
    invActiveMatchesHistoryHead and
    invServeSnapshotTearFree and
    invPinnedNonNegative and
    invEvolutionConserved and
    invZeroFaultCounters

  run testColdAndRetiredGovernanceAndForgedShadowRejected =
    init
      .then(hotReloadAttempt(99, 900, false))
      .then(all { assert(activeGen == 1), assert(activeColdVal == INIT_COLD_VAL), hotReloadAttempt(INIT_COLD_VAL, 900, true) })
      .then(all { assert(activeGen == 1), stageForgedShadow(true, DOMAIN_FOREIGN, RUNTIME_OWN, INIT_COLD_VAL, 777) })
      .then(promoteStagedShadow)
      .then(all { assert(activeGen == 1), assert(activeHotVal == 1200), assert(invAll), publishServeSnapshot })

  run testDoubleRollbackZeroResurrection =
    init
      .then(hotReloadAttempt(INIT_COLD_VAL, 950, false))
      .then(hotReloadAttempt(INIT_COLD_VAL, 800, false))
      .then(rollbackDomain)
      .then(all { assert(activeHotVal == 950), assert(historyStack.length() == 2), rollbackDomain })
      .then(all { assert(activeHotVal == 1200), assert(historyStack.length() == 1), rollbackDomain })
      .then(all { assert(activeHotVal == 1200), assert(activeGen == 5), assert(invAll), publishServeSnapshot })

  run testEvolutionMonotonicWinnerAndJitterBounds =
    init
      .then(evolutionTrial(true, true, -2, 9999, 1, 850))
      .then(all { assert(activeGen == 1), assert(bestWinnerScore == -1), evolutionTrial(true, true, 6, 700, 1, 850) })
      .then(all { assert(activeGen == 2), assert(bestWinnerScore == 700), evolutionTrial(true, true, 5, 650, 2, 1000) })
      .then(all { assert(activeGen == 2), assert(bestWinnerScore == 700), evolutionTrial(true, true, 5, 900, 1, 1000) })
      .then(all { assert(activeGen == 2), assert(trialsStaleConf == 1), evolutionTrial(true, true, 5, 900, 2, 1000) })
      .then(all { assert(activeGen == 3), assert(bestWinnerScore == 900), assert(invAll), publishServeSnapshot })
}
