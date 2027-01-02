// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stateful Quint verification of:
//   1. Canonical `mimo-flash-splits` subtag normalization under `oopp-compacted? = true`
//   2. Split-K equivalence-class prewarm deduplication & single-pass pre-DFlash fast-warm
//   3. In-RAM background `MADV_WILLNEED` admissibility under idle warn pressure (`<= 1`)
//   4. Parameter-free Shannon geometric horizon tail gain (`8 -> 16`) dominance gate

module oopp_subtag_prewarm_dedup_madvise_and_horizon_tail_spec {
  pure def mimoFlashEffectiveSubtag(ooppCompacted: bool, wantP: int): int =
    if (ooppCompacted) 0
    else if (wantP < 1) 1
    else wantP

  pure def mimoShortCtxSplits(seqLen: int): int =
    if (seqLen <= 512) 1 else 2

  pure def inramPrewarmDecodePosCount(cs32: bool, fastWarm: bool): int =
    if (fastWarm) (if (cs32) 2 else 1)
    else (if (cs32) 4 else 3)

  pure def silenceWarmPreDflashFastWarm(hasDflash: bool, postHook: bool): bool =
    hasDflash and not(postHook)

  pure def inramBgAdviseAdmissible(
    inram: bool, yld: bool, activeTurns: int, pressure: int, swapout: int
  ): bool =
    inram and not(yld) and (activeTurns == 0) and (pressure <= 1) and (swapout == 0)

  pure def milliMul(a: int, b: int): int = (a * b) / 1000

  pure def p8Milli(p: int): int = {
    val p2 = milliMul(p, p)
    val p4 = milliMul(p2, p2)
    milliMul(p4, p4)
  }

  pure def dflashHorizonTailGainMilli(empP: int): int = {
    val p = if (empP > 960) 960 else empP
    if (p < 500) 0
    else {
      val t0 = p8Milli(p)
      val t1 = milliMul(t0, p)
      val t2 = milliMul(t1, p)
      val t3 = milliMul(t2, p)
      val t4 = milliMul(t3, p)
      val t5 = milliMul(t4, p)
      val t6 = milliMul(t5, p)
      val t7 = milliMul(t6, p)
      t0 + t1 + t2 + t3 + t4 + t5 + t6 + t7
    }
  }

  pure def horizonCrossingDominant(baseEl: int, empP: int, tau8: int, tau16: int): bool =
    if (tau8 <= 0 or tau16 <= 0 or baseEl <= 0) false
    else ((baseEl + dflashHorizonTailGainMilli(empP)) * tau8) > (baseEl * tau16)

  var ooppCompacted: bool
  var activeSubtag: int
  var hasDflash: bool
  var fullPrewarmCount: int
  var tapHookInstalled: bool
  var inram: bool
  var pressure: int
  var swapout: int
  var activeTurns: int
  var yld: bool
  var advisedLast: bool
  var lastCrossed: bool
  var lastBaseEl: int
  var lastEmpP: int
  var lastTau8: int
  var lastTau16: int

  action init = all {
    ooppCompacted' = false,
    activeSubtag' = 1,
    hasDflash' = true,
    fullPrewarmCount' = 0,
    tapHookInstalled' = false,
    inram' = true,
    pressure' = 0,
    swapout' = 0,
    activeTurns' = 0,
    yld' = false,
    advisedLast' = false,
    lastCrossed' = false,
    lastBaseEl' = 4850,
    lastEmpP' = 850,
    lastTau8' = 1860,
    lastTau16' = 2660,
  }

  action stepUncompactedWave = {
    nondet wantP = oneOf(Set(1, 2, 4, 8, 16))
    all {
      ooppCompacted' = false,
      activeSubtag' = mimoFlashEffectiveSubtag(false, wantP),
      hasDflash' = hasDflash,
      fullPrewarmCount' = fullPrewarmCount,
      tapHookInstalled' = tapHookInstalled,
      inram' = inram,
      pressure' = pressure,
      swapout' = swapout,
      activeTurns' = activeTurns,
      yld' = yld,
      advisedLast' = false,
      lastCrossed' = lastCrossed,
      lastBaseEl' = lastBaseEl,
      lastEmpP' = lastEmpP,
      lastTau8' = lastTau8,
      lastTau16' = lastTau16,
    }
  }

  action stepCompactedWave = {
    nondet staleP = oneOf(Set(1, 2, 4, 8, 16))
    all {
      ooppCompacted' = true,
      activeSubtag' = mimoFlashEffectiveSubtag(true, staleP),
      hasDflash' = hasDflash,
      fullPrewarmCount' = fullPrewarmCount,
      tapHookInstalled' = tapHookInstalled,
      inram' = inram,
      pressure' = pressure,
      swapout' = swapout,
      activeTurns' = activeTurns,
      yld' = yld,
      advisedLast' = false,
      lastCrossed' = lastCrossed,
      lastBaseEl' = lastBaseEl,
      lastEmpP' = lastEmpP,
      lastTau8' = lastTau8,
      lastTau16' = lastTau16,
    }
  }

  action stepWarmPhase = all {
    not(tapHookInstalled),
    val fast = silenceWarmPreDflashFastWarm(hasDflash, false)
    val postFast = silenceWarmPreDflashFastWarm(hasDflash, true)
    all {
      tapHookInstalled' = true,
      fullPrewarmCount' = fullPrewarmCount + (if (fast) 0 else 1) + (if (postFast) 0 else 1),
      ooppCompacted' = ooppCompacted,
      activeSubtag' = activeSubtag,
      hasDflash' = hasDflash,
      inram' = inram,
      pressure' = pressure,
      swapout' = swapout,
      activeTurns' = activeTurns,
      yld' = yld,
      advisedLast' = false,
      lastCrossed' = lastCrossed,
      lastBaseEl' = lastBaseEl,
      lastEmpP' = lastEmpP,
      lastTau8' = lastTau8,
      lastTau16' = lastTau16,
    }
  }

  action stepBgAdvise = {
    nondet ir = oneOf(Set(true, false))
    nondet y = oneOf(Set(true, false))
    nondet act = oneOf(Set(0, 1))
    nondet prs = oneOf(Set(0, 1, 2))
    nondet swp = oneOf(Set(0, 1))
    all {
      inram' = ir,
      yld' = y,
      activeTurns' = act,
      pressure' = prs,
      swapout' = swp,
      advisedLast' = inramBgAdviseAdmissible(ir, y, act, prs, swp),
      ooppCompacted' = ooppCompacted,
      activeSubtag' = activeSubtag,
      hasDflash' = hasDflash,
      fullPrewarmCount' = fullPrewarmCount,
      tapHookInstalled' = tapHookInstalled,
      lastCrossed' = lastCrossed,
      lastBaseEl' = lastBaseEl,
      lastEmpP' = lastEmpP,
      lastTau8' = lastTau8,
      lastTau16' = lastTau16,
    }
  }

  action stepHorizonDecision = {
    nondet empP = oneOf(Set(400, 750, 850, 900, 920, 950))
    nondet baseEl = oneOf(Set(3600, 4850, 6090, 6730))
    nondet tau8 = oneOf(Set(1860, 2040))
    nondet tau16 = oneOf(Set(2660, 2940))
    all {
      lastBaseEl' = baseEl,
      lastEmpP' = empP,
      lastTau8' = tau8,
      lastTau16' = tau16,
      lastCrossed' = horizonCrossingDominant(baseEl, empP, tau8, tau16),
      ooppCompacted' = ooppCompacted,
      activeSubtag' = activeSubtag,
      hasDflash' = hasDflash,
      fullPrewarmCount' = fullPrewarmCount,
      tapHookInstalled' = tapHookInstalled,
      inram' = inram,
      pressure' = pressure,
      swapout' = swapout,
      activeTurns' = activeTurns,
      yld' = yld,
      advisedLast' = false,
    }
  }

  action step = any {
    stepUncompactedWave,
    stepCompactedWave,
    stepWarmPhase,
    stepBgAdvise,
    stepHorizonDecision,
  }

  val invCompactedSubtagCanonical =
    if (ooppCompacted) (activeSubtag == 0) else (activeSubtag >= 1)

  val invSinglePassFullWarm =
    fullPrewarmCount <= 1

  val invDecodePosDedup =
    inramPrewarmDecodePosCount(false, false) < inramPrewarmDecodePosCount(true, false) and
    mimoShortCtxSplits(0 + 16) == mimoShortCtxSplits(256 + 16)

  val invBgAdviseFailClosed =
    if (advisedLast)
      (inram and not(yld) and activeTurns == 0 and pressure <= 1 and swapout == 0)
    else true

  val invBgAdviseAdmitsIdleWarn =
    inramBgAdviseAdmissible(true, false, 0, 1, 0)

  val invHorizonGainBoundedAndDominant = {
    val g = dflashHorizonTailGainMilli(lastEmpP)
    val domOk =
      if (lastCrossed)
        ((lastBaseEl + g) * lastTau8 > lastBaseEl * lastTau16)
      else true
    g <= 8000 and domOk and
    not(horizonCrossingDominant(4850, 850, 1860, 2660)) and
    horizonCrossingDominant(6090, 920, 1860, 2660)
  }

  val invAll =
    invCompactedSubtagCanonical and
    invSinglePassFullWarm and
    invDecodePosDedup and
    invBgAdviseFailClosed and
    invBgAdviseAdmitsIdleWarn and
    invHorizonGainBoundedAndDominant
}
