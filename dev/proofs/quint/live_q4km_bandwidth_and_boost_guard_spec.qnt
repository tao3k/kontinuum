// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal State Machine for Live Q4_K_M Bandwidth, Shift-Boost Zero-IOMMU Guard,
// Mixed-Quant Exact Avg Slab Sizing, Bounded Pruner Overflow & Thinking Precedence
// (`dev/proofs/quint/live_q4km_bandwidth_and_boost_guard_spec.qnt`).

module live_q4km_bandwidth_and_boost_guard_spec {
  pure val VOCAB_GEMMA4: int = 262144
  pure val MAX_SURV: int = 65536
  pure val OVF_CAP_BOUNDED: int = 256

  pure def min2(a: int, b: int): int = if (a <= b) a else b
  pure def max2(a: int, b: int): int = if (a >= b) a else b

  pure def b1PromoteAdmissible(
    isPf: bool, batch: int, wavePromotes: int, dwaves: int, maxB1: int, minDw: int
  ): bool = {
    isPf or batch != 1 or (wavePromotes < min2(4, maxB1) and dwaves >= max2(1, minDw))
  }

  pure def shiftBoostPromoteAllowed(
    hasVictim: bool, boost: bool, isPf: bool,
    batch: int, wavePromotes: int, dwaves: int, maxB1: int, minDw: int,
    onlineShiftOk: bool
  ): bool = {
    hasVictim and boost and b1PromoteAdmissible(isPf, batch, wavePromotes, dwaves, maxB1, minDw) and onlineShiftOk
  }

  pure def mixedQuantAvgSlabBytes(totalBytes: int, nLayers: int): int = {
    if (nLayers <= 0) 0 else (totalBytes + nLayers - 1) / nLayers
  }

  pure def lmheadOvfCap(batch: int, certRank: int, stoch: bool): int = {
    if (batch >= 1 and batch <= 4 and certRank == 0 and not(stoch)) OVF_CAP_BOUNDED else 0
  }

  pure def lmheadOvfMode(survCnt: int, maxSurv: int, ovfCap: int): int = {
    if (survCnt <= maxSurv) 0
    else if (ovfCap > 0) 2
    else 1
  }

  pure def lmheadNeff(survCnt: int, maxSurv: int, vocab: int, ovfCap: int): int = {
    if (survCnt <= maxSurv) survCnt
    else if (ovfCap > 0) min2(ovfCap, vocab)
    else vocab
  }

  pure def lmheadGx(neff: int): int = {
    if (neff == 0) 1 else (neff + 15) / 16
  }

  pure def prunerTripsBreaker(ovfMode: int, neff: int): bool = {
    ovfMode == 1 or neff > 1024
  }

  // topVal / kwVal encoding: -1 = omitted, 0 = false, 1 = true
  pure def resolveEnableThinking(topVal: int, kwVal: int, defVal: bool): bool = {
    if (topVal == 1) true
    else if (topVal == 0) false
    else if (kwVal == 1) true
    else if (kwVal == 0) false
    else defVal
  }

  var stepCount: int
  var b1IommuStalls: int
  var activeSlabAvgBytes: int
  var activeSlabTotalBytes: int
  var activeSlabLayers: int
  var activeSlabMaxSum: int
  var lastCertRank: int
  var lastStoch: bool
  var lastBatch: int
  var lastOvfMode: int
  var lastNeff: int
  var lastGx: int
  var breakerTrips: int
  var q4kHoisted2SbEnabled: bool
  var kmslTracksZeroShift: bool
  var unsafeObserved: bool

  action init = all {
    stepCount' = 0,
    b1IommuStalls' = 0,
    activeSlabTotalBytes' = 14 * 4336640 + 16 * 3593216,
    activeSlabLayers' = 30,
    activeSlabMaxSum' = 4336640,
    activeSlabAvgBytes' = mixedQuantAvgSlabBytes(14 * 4336640 + 16 * 3593216, 30),
    lastCertRank' = 0,
    lastStoch' = false,
    lastBatch' = 1,
    lastOvfMode' = 0,
    lastNeff' = 64,
    lastGx' = 4,
    breakerTrips' = 0,
    q4kHoisted2SbEnabled' = true,
    kmslTracksZeroShift' = true,
    unsafeObserved' = false,
  }

  action doB1DecodeWaveWithShiftBoost(boost: bool, dwaves: int, maxB1: int): bool = {
    val promote = shiftBoostPromoteAllowed(true, boost, false, 1, 0, dwaves, maxB1, 3, true)
    val badStall = (maxB1 == 0) and promote
    all {
      stepCount' = stepCount + 1,
      b1IommuStalls' = if (promote) b1IommuStalls + 1 else b1IommuStalls,
      activeSlabAvgBytes' = activeSlabAvgBytes,
      activeSlabTotalBytes' = activeSlabTotalBytes,
      activeSlabLayers' = activeSlabLayers,
      activeSlabMaxSum' = activeSlabMaxSum,
      lastCertRank' = lastCertRank,
      lastStoch' = lastStoch,
      lastBatch' = 1,
      lastOvfMode' = lastOvfMode,
      lastNeff' = lastNeff,
      lastGx' = lastGx,
      breakerTrips' = breakerTrips,
      q4kHoisted2SbEnabled' = q4kHoisted2SbEnabled,
      kmslTracksZeroShift' = kmslTracksZeroShift,
      unsafeObserved' = (unsafeObserved or badStall),
    }
  }

  action doPrunerWave(batch: int, certRank: int, stoch: bool, survCnt: int): bool = {
    val cap = lmheadOvfCap(batch, certRank, stoch)
    val mode = lmheadOvfMode(survCnt, MAX_SURV, cap)
    val neff = lmheadNeff(survCnt, MAX_SURV, VOCAB_GEMMA4, cap)
    val gx = lmheadGx(neff)
    val badExact = (certRank >= 1 or stoch or batch > 4) and (mode == 2)
    val badBkl = (certRank == 0 and not(stoch) and batch >= 1 and batch <= 4 and survCnt > MAX_SURV) and (gx > 16)
    all {
      stepCount' = stepCount + 1,
      b1IommuStalls' = b1IommuStalls,
      activeSlabAvgBytes' = activeSlabAvgBytes,
      activeSlabTotalBytes' = activeSlabTotalBytes,
      activeSlabLayers' = activeSlabLayers,
      activeSlabMaxSum' = activeSlabMaxSum,
      lastCertRank' = certRank,
      lastStoch' = stoch,
      lastBatch' = batch,
      lastOvfMode' = mode,
      lastNeff' = neff,
      lastGx' = gx,
      breakerTrips' = if (prunerTripsBreaker(mode, neff)) breakerTrips + 1 else breakerTrips,
      q4kHoisted2SbEnabled' = q4kHoisted2SbEnabled,
      kmslTracksZeroShift' = kmslTracksZeroShift,
      unsafeObserved' = (unsafeObserved or badExact or badBkl),
    }
  }

  action step = any {
    nondet boost = oneOf(Set(false, true))
    nondet dw = oneOf(Set(1, 3, 12))
    doB1DecodeWaveWithShiftBoost(boost, dw, 0),
    nondet b = oneOf(Set(1, 2, 4, 8))
    nondet rk = oneOf(Set(0, 1, 2))
    nondet st = oneOf(Set(false, true))
    nondet sc = oneOf(Set(32, 80000, 262144))
    doPrunerWave(b, rk, st, sc),
  }

  val invZeroB1IommuStalls = b1IommuStalls == 0
  val invSlabExactAndTighter =
    activeSlabAvgBytes * activeSlabLayers >= activeSlabTotalBytes
      and activeSlabAvgBytes <= activeSlabMaxSum
  val invExactCertNeverUsesBoundedOvf =
    not((lastCertRank >= 1 or lastStoch or lastBatch > 4) and lastOvfMode == 2)
  val invBoundedOvfTgsCapped =
    (lastOvfMode == 2) implies (lastNeff <= OVF_CAP_BOUNDED and lastGx <= 16)
  val invNoUnsafeObserved = not(unsafeObserved) and q4kHoisted2SbEnabled and kmslTracksZeroShift

  val safetyInv = all {
    invZeroB1IommuStalls,
    invSlabExactAndTighter,
    invExactCertNeverUsesBoundedOvf,
    invBoundedOvfTgsCapped,
    invNoUnsafeObserved,
  }

  run redNegQbg1ShiftBoostZeroCapTest = {
    init
      .then(doB1DecodeWaveWithShiftBoost(true, 10, 0))
      .expect(b1IommuStalls == 0 and not(unsafeObserved))
  }

  run redNegQbg2MixedQuantSlabTest = {
    init
      .expect(activeSlabAvgBytes == 3940148 and activeSlabAvgBytes < activeSlabMaxSum)
  }

  run redNegQbg3PrunerBoundedVsZeroUlpTest = {
    init
      .then(doPrunerWave(1, 0, false, 180000))
      .expect(lastOvfMode == 2 and lastNeff == 256 and lastGx == 16 and breakerTrips == 0)
      .then(doPrunerWave(1, 2, false, 180000))
      .expect(lastOvfMode == 1 and lastNeff == VOCAB_GEMMA4 and lastGx == 16384 and breakerTrips == 1)
      .then(doPrunerWave(1, 0, true, 180000))
      .expect(lastOvfMode == 1 and lastNeff == VOCAB_GEMMA4)
  }

  run redNegQbg4ChatTemplateKwargsThinkingTest = {
    init
      .expect(resolveEnableThinking(-1, 0, true) == false
        and resolveEnableThinking(1, 0, false) == true
        and resolveEnableThinking(-1, -1, true) == true)
  }
}
