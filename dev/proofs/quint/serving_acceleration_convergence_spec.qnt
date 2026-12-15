// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Serving Acceleration Convergence Protocol Spec (Quint stepSafe + Adversarial Goals).

module serving_acceleration_convergence_spec {
  var activeSlot: int
  var activeVocab: int
  var activeHasMoe: bool
  var arenaAttached: bool
  var pvmAttached: bool
  var arenaPackCount: int
  var activeTurns: int
  var availRamMb: int
  var estPackMb: int
  var floorRamMb: int

  var jitSlot: int
  var jitVocab: int
  var jitActiveEntries: int
  var crossModelLeakCount: int
  var stochasticJitFaultCount: int
  var graftOverflowCount: int
  var activeTurnPackFaultCount: int
  var moePackFaultCount: int
  var lastTierMask: int

  pure def canUpgradeDeferredArena(
    hasMoe: bool,
    attached: bool,
    allowSync: bool,
    turns: int,
    availMb: int,
    estMb: int,
    floorMb: int
  ): bool =
    (not(hasMoe)) and
    (not(attached)) and
    allowSync and
    (turns == 0) and
    (estMb > 0) and
    (availMb >= estMb + floorMb)

  pure def jitScopeValid(jSlot: int, aSlot: int, jVocab: int, aVocab: int): bool =
    (jSlot > 0) and (jSlot == aSlot) and (jVocab > 0) and (jVocab == aVocab)

  pure def minInt(a: int, b: int): int =
    if (a <= b) a else b

  pure def maxInt(a: int, b: int): int =
    if (a >= b) a else b

  pure def traceJitGraftBudget(
    lossless: bool,
    stoch: bool,
    capG: int,
    curTreeN: int,
    graftCap: int,
    macroLen: int
  ): int =
    if (not(lossless) or stoch or capG <= 0 or macroLen <= 0 or curTreeN >= graftCap) 0
    else maxInt(0, minInt(macroLen, minInt(graftCap - curTreeN, capG)))

  pure def traceJitObserveAdmissible(verifiedLen: int, minMacro: int, maxMacro: int, stoch: bool): bool =
    (not(stoch)) and (verifiedLen >= minMacro) and (verifiedLen <= maxMacro)

  pure def tierMask(ssf: bool, mimo: bool, q4: bool, pvm: bool, jit: bool): int =
    (if (ssf) 1 else 0) +
    (if (mimo) 2 else 0) +
    (if (q4) 4 else 0) +
    (if (pvm) 8 else 0) +
    (if (jit) 16 else 0)

  action init = all {
    activeSlot' = 1,
    activeVocab' = 262144,
    activeHasMoe' = true,
    arenaAttached' = false,
    pvmAttached' = false,
    arenaPackCount' = 0,
    activeTurns' = 0,
    availRamMb' = 12800,
    estPackMb' = 0,
    floorRamMb' = 8192,
    jitSlot' = 1,
    jitVocab' = 262144,
    jitActiveEntries' = 0,
    crossModelLeakCount' = 0,
    stochasticJitFaultCount' = 0,
    graftOverflowCount' = 0,
    activeTurnPackFaultCount' = 0,
    moePackFaultCount' = 0,
    lastTierMask' = tierMask(true, true, false, false, true)
  }

  action hotSwapToDenseSlot(newAvailMb: int): bool = all {
    activeTurns == 0,
    activeSlot' = 2,
    activeVocab' = 248320,
    activeHasMoe' = false,
    arenaAttached' = false,
    pvmAttached' = false,
    arenaPackCount' = 0,
    activeTurns' = 0,
    availRamMb' = newAvailMb,
    estPackMb' = 2400,
    floorRamMb' = floorRamMb,
    jitSlot' = 2,
    jitVocab' = 248320,
    jitActiveEntries' = 0,
    crossModelLeakCount' = crossModelLeakCount,
    stochasticJitFaultCount' = stochasticJitFaultCount,
    graftOverflowCount' = graftOverflowCount,
    activeTurnPackFaultCount' = activeTurnPackFaultCount,
    moePackFaultCount' = moePackFaultCount,
    lastTierMask' = tierMask(true, true, false, false, true)
  }

  action hotSwapToMoeSlot(newAvailMb: int): bool = all {
    activeTurns == 0,
    activeSlot' = 1,
    activeVocab' = 262144,
    activeHasMoe' = true,
    arenaAttached' = false,
    pvmAttached' = false,
    arenaPackCount' = 0,
    activeTurns' = 0,
    availRamMb' = newAvailMb,
    estPackMb' = 0,
    floorRamMb' = floorRamMb,
    jitSlot' = 1,
    jitVocab' = 262144,
    jitActiveEntries' = 0,
    crossModelLeakCount' = crossModelLeakCount,
    stochasticJitFaultCount' = stochasticJitFaultCount,
    graftOverflowCount' = graftOverflowCount,
    activeTurnPackFaultCount' = activeTurnPackFaultCount,
    moePackFaultCount' = moePackFaultCount,
    lastTierMask' = tierMask(true, true, false, false, true)
  }

  action beginActiveTurn: bool = all {
    activeTurns < 4,
    activeTurns' = activeTurns + 1,
    activeSlot' = activeSlot,
    activeVocab' = activeVocab,
    activeHasMoe' = activeHasMoe,
    arenaAttached' = arenaAttached,
    pvmAttached' = pvmAttached,
    arenaPackCount' = arenaPackCount,
    availRamMb' = availRamMb,
    estPackMb' = estPackMb,
    floorRamMb' = floorRamMb,
    jitSlot' = jitSlot,
    jitVocab' = jitVocab,
    jitActiveEntries' = jitActiveEntries,
    crossModelLeakCount' = crossModelLeakCount,
    stochasticJitFaultCount' = stochasticJitFaultCount,
    graftOverflowCount' = graftOverflowCount,
    activeTurnPackFaultCount' = activeTurnPackFaultCount,
    moePackFaultCount' = moePackFaultCount,
    lastTierMask' = lastTierMask
  }

  action endActiveTurn: bool = all {
    activeTurns > 0,
    activeTurns' = activeTurns - 1,
    activeSlot' = activeSlot,
    activeVocab' = activeVocab,
    activeHasMoe' = activeHasMoe,
    arenaAttached' = arenaAttached,
    pvmAttached' = pvmAttached,
    arenaPackCount' = arenaPackCount,
    availRamMb' = availRamMb,
    estPackMb' = estPackMb,
    floorRamMb' = floorRamMb,
    jitSlot' = jitSlot,
    jitVocab' = jitVocab,
    jitActiveEntries' = jitActiveEntries,
    crossModelLeakCount' = crossModelLeakCount,
    stochasticJitFaultCount' = stochasticJitFaultCount,
    graftOverflowCount' = graftOverflowCount,
    activeTurnPackFaultCount' = activeTurnPackFaultCount,
    moePackFaultCount' = moePackFaultCount,
    lastTierMask' = lastTierMask
  }

  action tryQuiescentArenaUpgrade(allowSync: bool): bool = {
    val admit = canUpgradeDeferredArena(
      activeHasMoe, arenaAttached, allowSync, activeTurns,
      availRamMb, estPackMb, floorRamMb
    )
    all {
      activeSlot' = activeSlot,
      activeVocab' = activeVocab,
      activeHasMoe' = activeHasMoe,
      arenaAttached' = if (admit) true else arenaAttached,
      pvmAttached' = if (admit) true else pvmAttached,
      arenaPackCount' = if (admit) arenaPackCount + 1 else arenaPackCount,
      activeTurns' = activeTurns,
      availRamMb' = availRamMb,
      estPackMb' = estPackMb,
      floorRamMb' = floorRamMb,
      jitSlot' = jitSlot,
      jitVocab' = jitVocab,
      jitActiveEntries' = jitActiveEntries,
      crossModelLeakCount' = crossModelLeakCount,
      stochasticJitFaultCount' = stochasticJitFaultCount,
      graftOverflowCount' = graftOverflowCount,
      activeTurnPackFaultCount' =
        if (admit and activeTurns > 0) activeTurnPackFaultCount + 1 else activeTurnPackFaultCount,
      moePackFaultCount' =
        if (admit and activeHasMoe) moePackFaultCount + 1 else moePackFaultCount,
      lastTierMask' =
        tierMask(true, true, if (admit) true else arenaAttached, if (admit) true else pvmAttached, true)
    }
  }

  action traceJitWaveStep(
    lossless: bool,
    stoch: bool,
    capG: int,
    curTreeN: int,
    graftCap: int,
    macroLen: int,
    verifiedLen: int
  ): bool = {
    val scopeOk = jitScopeValid(jitSlot, activeSlot, jitVocab, activeVocab)
    val bud = if (scopeOk) traceJitGraftBudget(lossless, stoch, capG, curTreeN, graftCap, macroLen) else 0
    val obsOk = scopeOk and traceJitObserveAdmissible(verifiedLen, 4, 48, stoch)
    all {
      activeTurns > 0,
      activeSlot' = activeSlot,
      activeVocab' = activeVocab,
      activeHasMoe' = activeHasMoe,
      arenaAttached' = arenaAttached,
      pvmAttached' = pvmAttached,
      arenaPackCount' = arenaPackCount,
      activeTurns' = activeTurns,
      availRamMb' = availRamMb,
      estPackMb' = estPackMb,
      floorRamMb' = floorRamMb,
      jitSlot' = jitSlot,
      jitVocab' = jitVocab,
      jitActiveEntries' = if (obsOk and jitActiveEntries < 512) jitActiveEntries + 1 else jitActiveEntries,
      crossModelLeakCount' =
        if (not(scopeOk) and (bud > 0 or obsOk)) crossModelLeakCount + 1 else crossModelLeakCount,
      stochasticJitFaultCount' =
        if (stoch and (bud > 0 or obsOk)) stochasticJitFaultCount + 1 else stochasticJitFaultCount,
      graftOverflowCount' =
        if (bud > 0 and (curTreeN + bud > graftCap or bud > capG)) graftOverflowCount + 1 else graftOverflowCount,
      activeTurnPackFaultCount' = activeTurnPackFaultCount,
      moePackFaultCount' = moePackFaultCount,
      lastTierMask' = lastTierMask
    }
  }

  action stepSafe = any {
    hotSwapToDenseSlot(12800),
    hotSwapToDenseSlot(9000),
    hotSwapToMoeSlot(12800),
    beginActiveTurn,
    endActiveTurn,
    tryQuiescentArenaUpgrade(true),
    tryQuiescentArenaUpgrade(false),
    traceJitWaveStep(true, false, 15, 1, 8, 12, 8),
    traceJitWaveStep(true, true, 15, 1, 8, 12, 8),
    traceJitWaveStep(true, false, 7, 6, 8, 12, 6),
    traceJitWaveStep(false, false, 15, 1, 8, 12, 8)
  }

  action step = stepSafe

  val invNoDoublePack: bool = arenaPackCount <= 1
  val invNoMoEPack: bool = (not(activeHasMoe) or (not(arenaAttached) and not(pvmAttached))) and moePackFaultCount == 0
  val invNoActiveTurnPack: bool = activeTurnPackFaultCount == 0
  val invPvmRequiresArena: bool = (not(pvmAttached)) or arenaAttached
  val invNoCrossModelLeak: bool = jitScopeValid(jitSlot, activeSlot, jitVocab, activeVocab) and crossModelLeakCount == 0
  val invNoStochasticJitMutation: bool = stochasticJitFaultCount == 0
  val invGraftWithinCap: bool = graftOverflowCount == 0
  val invTierMaskConsistent: bool =
    lastTierMask == tierMask(true, true, arenaAttached, pvmAttached, true)

  val invAll: bool = all {
    invNoDoublePack,
    invNoMoEPack,
    invNoActiveTurnPack,
    invPvmRequiresArena,
    invNoCrossModelLeak,
    invNoStochasticJitMutation,
    invGraftWithinCap,
    invTierMaskConsistent
  }
}
