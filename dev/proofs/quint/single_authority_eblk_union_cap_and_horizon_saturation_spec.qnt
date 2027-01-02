// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine specification for Batch 7:
//   1. Single-Authority In-RAM `eblk` ROI isolation (`stdDecodingRoiObserveAdmissible`)
//   2. Entropy-Stratified Asymmetric Root-Exact Union Cap (`stdDecodingMiPreservingUnionCapPct`)
//   3. Full-Horizon Saturation Guard (`stdDecodingHorizonSaturated` / `satStreak`)

module single_authority_eblk_union_cap_and_horizon_saturation_spec {
  pure def clampInt(lo: int, hi: int, x: int): int =
    if (x < lo) lo else if (x > hi) hi else x

  pure def minInt(a: int, b: int): int = if (a <= b) a else b
  pure def maxInt(a: int, b: int): int = if (a >= b) a else b

  pure def roiObserveAdmissible(inramStrided: bool, verified: bool, forceUnthrottled: bool): bool =
    (not(forceUnthrottled)) and (verified or not(inramStrided))

  pure def adaptiveUnionCapPct(certRank: int, liveHValid: bool, liveHMbits: int, basePct: int): int =
    if (certRank >= 2 or basePct <= 0) 0
    else
      val effBase = clampInt(125, 300, basePct)
      if (certRank == 1 or not(liveHValid)) effBase
      else if (liveHMbits <= 1500) minInt(effBase, 125)
      else if (liveHMbits <= 2500) minInt(effBase, 150)
      else effBase

  pure def entropyStratifiedUnionFloorPct(B: int, liveHValid: bool, liveHMbits: int): int =
    if (B == 2) 125
    else if (B <= 4) 175
    else if (liveHValid and liveHMbits <= 1500) 200
    else if (liveHValid and liveHMbits <= 2500) 225
    else 250

  pure def miPreservingUnionCapPct(B: int, certRank: int, liveHValid: bool, liveHMbits: int, basePct: int): int =
    if (certRank >= 2 or basePct <= 0 or B <= 1 or B > 16) 0
    else
      val adapt = adaptiveUnionCapPct(certRank, liveHValid, liveHMbits, basePct)
      val bFloor = entropyStratifiedUnionFloorPct(B, liveHValid, liveHMbits)
      minInt(300, maxInt(adapt, bFloor))

  pure def horizonSaturated(needK: int, curBlk: int): bool =
    needK >= maxInt(8, curBlk)

  pure def nextHorizonSatStreak(needK: int, curBlk: int, prevStreak: int): int =
    if (horizonSaturated(needK, curBlk)) prevStreak + 1 else 0

  pure def nextBlockSize(curBlk: int, needK: int, obsWaves: int, satStreak: int): int =
    if (obsWaves < 4) curBlk
    else if (curBlk <= 8) (if (satStreak >= 3) 16 else 8)
    else if (needK <= 6) 8
    else 16

  var inram: bool
  var roiObsVerified: int
  var roiObsInramEblk: int
  var roiObsOverramEblk: int
  var curBlk: int
  var obsWaves: int
  var satStreak: int
  var lastB: int
  var lastCert: int
  var lastHValid: bool
  var lastHMbits: int
  var lastBasePct: int
  var lastCapPct: int

  action init = all {
    inram' = true,
    roiObsVerified' = 0,
    roiObsInramEblk' = 0,
    roiObsOverramEblk' = 0,
    curBlk' = 8,
    obsWaves' = 0,
    satStreak' = 0,
    lastB' = 8,
    lastCert' = 0,
    lastHValid' = true,
    lastHMbits' = 800,
    lastBasePct' = 150,
    lastCapPct' = 200,
  }

  action stepWave = {
    nondet ir = oneOf(Set(true, false))
    nondet ver = oneOf(Set(true, false))
    nondet fu = oneOf(Set(true, false))
    nondet B = oneOf(Set(1, 2, 4, 6, 8, 16, 32))
    nondet ck = oneOf(Set(0, 1, 2))
    nondet lv = oneOf(Set(true, false))
    nondet h = oneOf(Set(400, 1500, 1800, 2500, 3000))
    nondet bp = oneOf(Set(0, 125, 150, 200, 250))
    nondet needK = oneOf(Set(1, 2, 5, 6, 7, 8, 12, 16))
    val adm = roiObserveAdmissible(ir, ver, fu)
    val cap = miPreservingUnionCapPct(B, ck, lv, h, bp)
    val nobs = obsWaves + 1
    val nsat = if (ver) nextHorizonSatStreak(needK, curBlk, satStreak) else satStreak
    val nblk = if (ver) nextBlockSize(curBlk, needK, nobs, nsat) else curBlk
    all {
      inram' = ir,
      roiObsVerified' = roiObsVerified + (if (adm and ver) 1 else 0),
      roiObsInramEblk' = roiObsInramEblk + (if (adm and ir and not(ver)) 1 else 0),
      roiObsOverramEblk' = roiObsOverramEblk + (if (adm and not(ir) and not(ver)) 1 else 0),
      curBlk' = nblk,
      obsWaves' = nobs,
      satStreak' = if (nblk == curBlk) nsat else 0,
      lastB' = B,
      lastCert' = ck,
      lastHValid' = lv,
      lastHMbits' = h,
      lastBasePct' = bp,
      lastCapPct' = cap,
    }
  }

  action step = stepWave

  // Inv 1: In-RAM unverified eblk NEVER feeds outer ROI gate
  val invNoInramEblkRoiPoison = roiObsInramEblk == 0

  // Inv 2: ZeroUlpExact / disabled / out-of-range strictly yields 0 (unbounded exact)
  val invExactAndDisabledUnbounded =
    if (lastCert >= 2 or lastBasePct <= 0 or lastB <= 1 or lastB > 16)
      lastCapPct == 0
    else
      lastCapPct >= 125 and lastCapPct <= 300

  // Inv 3: Monotonicity in H and zero 250% spike on calm ArgmaxInvariant margin snap
  val invCalmMarginSnapNo250Spike =
    miPreservingUnionCapPct(8, 1, true, 500, 150) == 200 and
    miPreservingUnionCapPct(8, 1, true, 2000, 150) == 225 and
    miPreservingUnionCapPct(8, 0, true, 500, 150) <= miPreservingUnionCapPct(8, 1, true, 500, 150) and
    miPreservingUnionCapPct(8, 1, true, 500, 150) <= miPreservingUnionCapPct(8, 1, true, 2000, 150)

  // Inv 4: Monotonicity in B and dominance over legacy adaptive cap
  val invBatchMonotoneAndDominant =
    miPreservingUnionCapPct(2, 0, true, 500, 150) <= miPreservingUnionCapPct(4, 0, true, 500, 150) and
    miPreservingUnionCapPct(4, 0, true, 500, 150) <= miPreservingUnionCapPct(8, 0, true, 500, 150) and
    miPreservingUnionCapPct(8, 1, true, 500, 150) >= adaptiveUnionCapPct(1, true, 500, 150)

  // Inv 5: Partial 7/8 reject never saturates bd=8, full 8/8 always saturates, curBlk in {8, 16}
  val invHorizonSaturationAndBounds =
    not(horizonSaturated(7, 8)) and
    horizonSaturated(8, 8) and
    (curBlk == 8 or curBlk == 16) and
    roiObserveAdmissible(false, false, false) and
    roiObserveAdmissible(true, true, false)

  val allInvariants =
    invNoInramEblkRoiPoison and
    invExactAndDisabledUnbounded and
    invCalmMarginSnapNo250Spike and
    invBatchMonotoneAndDominant and
    invHorizonSaturationAndBounds
}
