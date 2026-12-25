// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage A: Shannon Entropy-Driven Zero-Halt Split-Ind 1-CB Residency & OOPP Cache Spec.

module shannon_entropy_split_ind_residency_spec {

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def shannonSplitIndRootFloorQ16(rawFloor: int, hValid: bool, hMbits: int): int =
    if (rawFloor >= 65536) 65536
    else if (rawFloor >= 52429) rawFloor
    else if (not(hValid) or hMbits > 1800) 39322
    else if (hMbits <= 600) 19661
    else 22938

  pure def shannonSplitIndRootKMin(K: int, rawFloor: int, hValid: bool, hMbits: int): int =
    if (rawFloor >= 65536) K
    else if (rawFloor >= 52429) minInt(K, maxInt(2, K / 2))
    else if (not(hValid) or hMbits > 1800) minInt(K, 3)
    else minInt(K, 2)

  pure def splitIndTop1FloorQ16(fl: int): int =
    if (fl >= 52429) fl
    else if (fl >= 42598) 39322
    else if (fl >= 39322) 32768
    else 16384

  pure def splitIndRow0AdmitOk(fl: int, kMin: int, resK: int, resW: int, totW: int, top1Res: bool): bool =
    if (fl >= 65536) false
    else
      (resK >= kMin and totW > 0 and resW * 65536 >= totW * fl) or
      (top1Res and resK >= kMin and resK > 0 and totW > 0 and resW * 65536 >= totW * splitIndTop1FloorQ16(fl))

  pure def splitIndOoppSbCacheAdmissible(comp: bool, s: int, e: int, m: int, extNd: int): bool =
    extNd <= 16 and (not(comp) or (s == 0 and m > 0 and e + 1 == m))

  pure def splitIndBatchColdCompileObserved(B: int, okG: bool, ins: bool, cm0: int, cm1: int): bool =
    B > 1 and okG and (ins or cm1 > cm0)

  var rawFloor: int
  var hValid: bool
  var hMbits: int
  var rootFloor: int
  var rootKMin: int
  var keepFloor: int
  var calmZeroHaltHits: int
  var gdnSingleExpertViolations: int
  var distinctBklFloors: Set[int]
  var ooppCompacted: bool
  var ooppPartialViolations: int
  var coldCompileExempts: int
  var warmFalseExempts: int

  action init = all {
    rawFloor' = 39322,
    hValid' = true,
    hMbits' = 400,
    rootFloor' = 19661,
    rootKMin' = 2,
    keepFloor' = 39322,
    calmZeroHaltHits' = 0,
    gdnSingleExpertViolations' = 0,
    distinctBklFloors' = Set(19661),
    ooppCompacted' = false,
    ooppPartialViolations' = 0,
    coldCompileExempts' = 0,
    warmFalseExempts' = 0,
  }

  action stepWaveEntropy = {
    nondet rf = oneOf(Set(39322, 52429, 65536))
    nondet hv = oneOf(Set(true, false))
    nondet hm = oneOf(Set(100, 400, 900, 1500, 2400, 4000))
    nondet resK = oneOf(Set(1, 2, 3, 5))
    nondet resW = oneOf(Set(12000, 24000, 31457, 45000))
    nondet t1 = oneOf(Set(true, false))
    val fl = shannonSplitIndRootFloorQ16(rf, hv, hm)
    val km = shannonSplitIndRootKMin(8, rf, hv, hm)
    val kf = maxInt(fl, 39322)
    val admitted = splitIndRow0AdmitOk(fl, km, resK, resW, 65536, t1)
    val badGdn = if (admitted and resK < 2) 1 else 0
    val calmHit = if (rf < 52429 and hv and hm <= 1800 and admitted) 1 else 0
    all {
      rawFloor' = rf,
      hValid' = hv,
      hMbits' = hm,
      rootFloor' = fl,
      rootKMin' = km,
      keepFloor' = kf,
      calmZeroHaltHits' = calmZeroHaltHits + calmHit,
      gdnSingleExpertViolations' = gdnSingleExpertViolations + badGdn,
      distinctBklFloors' = if (rf < 52429) distinctBklFloors.union(Set(fl)) else distinctBklFloors,
      ooppCompacted' = ooppCompacted,
      ooppPartialViolations' = ooppPartialViolations,
      coldCompileExempts' = coldCompileExempts,
      warmFalseExempts' = warmFalseExempts,
    }
  }

  action stepOoppCacheAndRoi = {
    nondet comp = oneOf(Set(true, false))
    nondet isFull = oneOf(Set(true, false))
    nondet isCold = oneOf(Set(true, false))
    val e = if (isFull) 39 else 9
    val canCache = splitIndOoppSbCacheAdmissible(comp, 0, e, 40, 0)
    val cm1 = if (isCold) 40 else 0
    val obs = splitIndBatchColdCompileObserved(2, true, isCold and canCache, 0, cm1)
    all {
      rawFloor' = rawFloor,
      hValid' = hValid,
      hMbits' = hMbits,
      rootFloor' = rootFloor,
      rootKMin' = rootKMin,
      keepFloor' = keepFloor,
      calmZeroHaltHits' = calmZeroHaltHits,
      gdnSingleExpertViolations' = gdnSingleExpertViolations,
      distinctBklFloors' = distinctBklFloors,
      ooppCompacted' = comp,
      ooppPartialViolations' = ooppPartialViolations + (if (comp and not(isFull) and canCache) 1 else 0),
      coldCompileExempts' = coldCompileExempts + (if (isCold and obs) 1 else 0),
      warmFalseExempts' = warmFalseExempts + (if (not(isCold) and obs) 1 else 0),
    }
  }

  action step = any { stepWaveEntropy, stepOoppCacheAndRoi }

  val invAll =
    rootKMin >= 2 and
    keepFloor >= 39322 and
    gdnSingleExpertViolations == 0 and
    distinctBklFloors.size() <= 3 and
    ooppPartialViolations == 0 and
    warmFalseExempts == 0 and
    ((rawFloor >= 65536) implies rootFloor == 65536)
}
