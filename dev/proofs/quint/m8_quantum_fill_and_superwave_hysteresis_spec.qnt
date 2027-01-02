// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine model for Core-Calibrated M=8 Hardware-Quantum Fill,
// Sustained-Saturation B=16 Super-Wave Hysteresis, and Silicon-Aligned
// Double-Monotone Tau Priors.

module m8_quantum_fill_and_superwave_hysteresis_spec {

  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def inramCoalInitTauMilli(sl: bool, lane: int, w: int): int =
    if (sl) {
      if (w <= 2) { if (lane == 0) 1290 else if (lane == 1) 1330 else 1400 }
      else if (w <= 4) { if (lane == 0) 1840 else if (lane == 1) 1880 else 2050 }
      else if (w <= 8) { if (lane == 0) 2000 else if (lane == 1) 2080 else 2380 }
      else { if (lane == 0) 3000 else if (lane == 1) 3140 else 3600 }
    } else {
      if (w <= 2) { if (lane == 0) 1220 else if (lane == 1) 1260 else 1320 }
      else if (w <= 4) { if (lane == 0) 1550 else if (lane == 1) 1650 else 1800 }
      else if (w <= 8) { if (lane == 0) 1650 else if (lane == 1) 1900 else 2200 }
      else { if (lane == 0) 2850 else if (lane == 1) 3050 else 3400 }
    }

  pure def coreCalibratedM8FillWidth(coreN: int, added: int, tauCore: int, tau8: int): int = {
    val lim = minInt(added, 8)
    if (coreN >= 3 and coreN < lim and tauCore > 0 and tau8 * 100 <= tauCore * 112)
      lim
    else
      minInt(coreN, added)
  }

  pure def coreCalibratedObsCount(nAcc: int, coreSpineW: int): int =
    minInt(nAcc, coreSpineW)

  pure def deadTokenHorizonCap(cfgBlk: int, maxVerifyCap: int): int = {
    val raw = if (maxVerifyCap > 0) minInt(cfgBlk, maxVerifyCap) else cfgBlk
    if (raw >= 16) 16 else if (raw >= 8) 8 else 4
  }

  pure def superWaveBlockSize(
    cfgBlk: int, curBlk: int, needK: int, obsWaves: int, satStreak: int, maxVerifyCap: int
  ): int = {
    val top = deadTokenHorizonCap(cfgBlk, maxVerifyCap)
    val cur = minInt(top, if (curBlk >= 16) 16 else if (curBlk >= 8) 8 else 4)
    if (top <= 8) top
    else if (obsWaves < 2) cur
    else if (cur <= 8) {
      if (satStreak >= 3) 16 else 8
    } else if (needK <= 8) 8
    else 16
  }

  var curBlk: int
  var obsWaves: int
  var satStreak: int
  var maxVerifyCap: int
  var lastLane: int
  var lastSl: bool
  var lastCoreN: int
  var lastAdded: int
  var lastFillW: int
  var lastNeedK: int
  var lastObsCap: int
  var prevBlk: int
  var prevSatStreak: int
  var prevObsWaves: int

  action init = all {
    curBlk' = 8,
    obsWaves' = 0,
    satStreak' = 0,
    maxVerifyCap' = 16,
    lastLane' = 0,
    lastSl' = true,
    lastCoreN' = 4,
    lastAdded' = 8,
    lastFillW' = 8,
    lastNeedK' = 0,
    lastObsCap' = 0,
    prevBlk' = 8,
    prevSatStreak' = 0,
    prevObsWaves' = 0,
  }

  action runWave = {
    nondet sl = Set(false, true).oneOf()
    nondet lane = Set(0, 1, 2).oneOf()
    nondet coreN = Set(2, 3, 4, 5, 6, 8).oneOf()
    nondet added = Set(4, 6, 8, 12, 16).oneOf()
    nondet needK = Set(1, 3, 6, 8, 9, 12, 16).oneOf()
    nondet cap = Set(8, 16).oneOf()
    val effCore = minInt(coreN, added)
    val tCore = inramCoalInitTauMilli(sl, lane, if (effCore <= 2) 2 else if (effCore <= 4) 4 else 8)
    val t8 = inramCoalInitTauMilli(sl, lane, 8)
    val fillW = coreCalibratedM8FillWidth(effCore, added, tCore, t8)
    val clampedNeed = minInt(needK, curBlk)
    val nextSat = if (clampedNeed >= curBlk) satStreak + 1 else 0
    val nextObs = obsWaves + 1
    val nextBlk = superWaveBlockSize(16, curBlk, clampedNeed, nextObs, nextSat, cap)
    val finalSat = if (nextBlk == curBlk) nextSat else 0
    all {
      prevBlk' = curBlk,
      prevSatStreak' = nextSat,
      prevObsWaves' = nextObs,
      curBlk' = nextBlk,
      obsWaves' = nextObs,
      satStreak' = finalSat,
      maxVerifyCap' = cap,
      lastLane' = lane,
      lastSl' = sl,
      lastCoreN' = effCore,
      lastAdded' = added,
      lastFillW' = fillW,
      lastNeedK' = clampedNeed,
      lastObsCap' = coreCalibratedObsCount(clampedNeed, effCore),
    }
  }

  action step = runWave

  // Inv 1: M=8 fill never shrinks coreN and never crosses min(added, 8) when coreN <= 8
  val invFillBounds =
    lastFillW >= lastCoreN and (lastCoreN > 8 or lastFillW <= minInt(lastAdded, 8))

  // Inv 2: Shortlist lanes 0 and 1 ALWAYS fill coreN in [3..7] to min(added, 8) on wave 1
  val invShortlistCalmFillsM8 =
    (lastSl and (lastLane == 0 or lastLane == 1) and lastCoreN >= 3 and lastCoreN < minInt(lastAdded, 8))
      implies (lastFillW == minInt(lastAdded, 8))

  // Inv 3: Full-vocab shortlist lane 2 (tau8/tau4 = 2380/2050 = 1.161 > 1.12) does NOT fill coreN=4 -> 8
  val invSteepCliffRejected =
    (lastSl and lastLane == 2 and lastCoreN == 4 and lastAdded >= 8)
      implies (lastFillW == 4)

  // Inv 4: Unbiased core observation count never exceeds core spine width
  val invUnbiasedObsCap =
    lastObsCap <= lastCoreN and lastObsCap <= lastNeedK

  // Inv 5: Super-wave block size never escalates 8 -> 16 on transient saturation (satStreak < 3)
  val invNoTransientSuperWaveEscalation =
    (prevBlk <= 8 and prevSatStreak < 3) implies (curBlk <= 8)

  // Inv 6: Super-wave block size immediately demotes 16 -> 8 whenever realized demand <= 8
  val invInstantDemotionOnB8Demand =
    (prevBlk == 16 and prevObsWaves >= 2 and lastNeedK <= 8) implies (curBlk == 8)

  // Inv 7: Super-wave block size never exceeds dead-token horizon cap
  val invHorizonCapRespected =
    curBlk <= deadTokenHorizonCap(16, maxVerifyCap)

  // Inv 8: Double-monotone & B=16 cliff-bounded tau priors
  val invTauPriorSiliconMonotone =
    Set(false, true).forall(sl =>
      Set(0, 1, 2).forall(l =>
        inramCoalInitTauMilli(sl, l, 2) <= inramCoalInitTauMilli(sl, l, 4) and
        inramCoalInitTauMilli(sl, l, 4) <= inramCoalInitTauMilli(sl, l, 8) and
        inramCoalInitTauMilli(sl, l, 8) <= inramCoalInitTauMilli(sl, l, 16)
      )
    ) and
    Set(0, 1).forall(l =>
      inramCoalInitTauMilli(true, l, 8) * 150 <= inramCoalInitTauMilli(true, l, 16) * 100 and
      inramCoalInitTauMilli(true, l, 16) * 100 <= inramCoalInitTauMilli(true, l, 8) * 155
    )

  val invAll =
    invFillBounds and
    invShortlistCalmFillsM8 and
    invSteepCliffRejected and
    invUnbiasedObsCap and
    invNoTransientSuperWaveEscalation and
    invInstantDemotionOnB8Demand and
    invHorizonCapRespected and
    invTauPriorSiliconMonotone
}
