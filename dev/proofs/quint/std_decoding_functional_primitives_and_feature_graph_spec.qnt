// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/decoding/funcs.ss` functional primitives &
// POO Feature-Graph config projection (1-to-1 with Lean 4).

module std_decoding_functional_primitives_and_feature_graph_spec {
  pure def clampInt(x: int, lo: int, hi: int): int =
    if (x < lo) lo else if (x > hi) hi else x

  pure def lerpAntitone(x: int, xLo: int, xHi: int, yHi: int, yLo: int): int =
    if (x <= xLo) yHi
    else if (x >= xHi) yLo
    else yHi - ((x - xLo) * (yHi - yLo)) / (xHi - xLo)

  pure def ewmaStep(prev: int, obs: int, wPrev: int, den: int): int =
    (wPrev * prev + (den - wPrev) * obs) / den

  pure def renewalDominates(elA: int, costA: int, elB: int, costB: int): bool =
    costA > 0 and costB > 0 and elA * costB > elB * costA

  // State modeling a composed Feature Graph with 2 tunable keys (10, 11) and 1 sealed key (99)
  var lastRampX: int
  var lastRampY: int
  var ewmaVal: int
  var projT10: int
  var projT11: int
  var sealedLeaked: bool
  var dominatesAsymOk: bool

  action init = all {
    lastRampX' = 1350,
    lastRampY' = 2100,
    ewmaVal' = 1500,
    projT10' = 2100,
    projT11' = 1750,
    sealedLeaked' = false,
    dominatesAsymOk' = true,
  }

  action stepRamp = {
    nondet x1 = oneOf(Set(1200, 1350, 1400, 1425, 1450, 1500, 1650))
    nondet x2 = oneOf(Set(1200, 1350, 1400, 1425, 1450, 1500, 1650))
    val y1 = lerpAntitone(x1, 1350, 1500, 2100, 1750)
    val y2 = lerpAntitone(x2, 1350, 1500, 2100, 1750)
    all {
      lastRampX' = x2,
      lastRampY' = y2,
      ewmaVal' = ewmaVal,
      projT10' = projT10,
      projT11' = projT11,
      sealedLeaked' = (sealedLeaked or ((x1 <= x2) and (y2 > y1))),
      dominatesAsymOk' = dominatesAsymOk,
    }
  }

  action stepEwma = {
    nondet obs = oneOf(Set(500, 1000, 1500, 2000, 3000))
    nondet wPrev = oneOf(Set(1, 2, 3))
    val nxt = ewmaStep(ewmaVal, obs, wPrev, 4)
    all {
      lastRampX' = lastRampX,
      lastRampY' = lastRampY,
      ewmaVal' = nxt,
      projT10' = projT10,
      projT11' = projT11,
      sealedLeaked' = sealedLeaked,
      dominatesAsymOk' = dominatesAsymOk,
    }
  }

  action stepProjectConfig = {
    nondet raw10 = oneOf(Set(-100, 1200, 1800, 2400, 9999))
    nondet raw11 = oneOf(Set(-50, 1400, 1750, 2000, 5000))
    nondet attemptKey = oneOf(Set(10, 11, 99))
    val c10 = clampInt(raw10, 1600, 2400)
    val c11 = clampInt(raw11, 1400, 2000)
    val isTunable = (attemptKey == 10) or (attemptKey == 11)
    all {
      lastRampX' = lastRampX,
      lastRampY' = lastRampY,
      ewmaVal' = ewmaVal,
      projT10' = c10,
      projT11' = c11,
      // Sealed key 99 is never admitted into projected tunable map
      sealedLeaked' = (sealedLeaked or (not(isTunable) and (attemptKey != 99))),
      dominatesAsymOk' = dominatesAsymOk,
    }
  }

  action stepRenewalCheck = {
    nondet elA = oneOf(Set(1500, 2500, 3500))
    nondet cA  = oneOf(Set(1000, 1400, 2000))
    nondet elB = oneOf(Set(1500, 2500, 3500))
    nondet cB  = oneOf(Set(1000, 1400, 2000))
    val ab = renewalDominates(elA, cA, elB, cB)
    val ba = renewalDominates(elB, cB, elA, cA)
    all {
      lastRampX' = lastRampX,
      lastRampY' = lastRampY,
      ewmaVal' = ewmaVal,
      projT10' = projT10,
      projT11' = projT11,
      sealedLeaked' = sealedLeaked,
      dominatesAsymOk' = (dominatesAsymOk and (not(ab and ba))),
    }
  }

  action step = any {
    stepRamp,
    stepEwma,
    stepProjectConfig,
    stepRenewalCheck,
  }

  val invRampBounded = lastRampY >= 1750 and lastRampY <= 2100
  val invEwmaBounded = ewmaVal >= 500 and ewmaVal <= 3000
  val invProjBounded =
    projT10 >= 1600 and projT10 <= 2400 and projT11 >= 1400 and projT11 <= 2000
  val invNoSealedLeak = not(sealedLeaked)
  val invRenewalAsym = dominatesAsymOk

  val invAll = invRampBounded and invEwmaBounded and invProjBounded and invNoSealedLeak and invRenewalAsym
}
