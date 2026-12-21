// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine specification mirroring
// `VectorizedBf16GroundSymmetricRoiAndAdaptiveEblkLaw.lean`:
//   1. Vectorized 4-wide BF16 width-bucket dispatch & partition coverage
//   2. Symmetric direct-B=1 baseline ROI accounting (In-RAM vs Over-RAM isolation)
//   3. Async stash-cap FIFO flush safety (0 host blocking waits + drain safety)
//   4. Adaptive bounded exponential In-RAM eblk backoff (3 -> 6 -> 12) & calm wakeup

module vectorized_bf16_ground_symmetric_roi_and_adaptive_eblk_spec {
  pure val EBLK_TRIGGER: int = 2
  pure val EBLK_MIN_PAUSE: int = 3
  pure val EBLK_MAX_PAUSE: int = 12
  pure val EBLK_WAKE_H_MBITS: int = 900
  pure val STASH_CAP: int = 4
  pure val INRAM_MARGIN_BP: int = 11200

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def bf16GroundWidthBucket(g: int): int =
    if (g <= 1) 1
    else if (g <= 2) 2
    else if (g <= 4) 4
    else 8

  pure def bf16GroundRowsPerTg(bucket: int): int =
    if (bucket <= 4) 8 else 4

  pure def bf16V4Admissible(hasV4: bool, K: int): bool =
    hasV4 and (K > 0) and ((K % 4) == 0)

  pure def symmetricRoiBaseB1Us(inram: bool, rawB1Us: int, groundUnitUs: int): int =
    if (inram) rawB1Us + minInt(groundUnitUs, rawB1Us / 4)
    else rawB1Us

  pure def roiWouldEvict(specCostUs: int, baseUs: int, marginBp: int): bool =
    specCostUs * 10000 > baseUs * marginBp

  pure def asyncStashCapFlushAdmissible(
      realMtap: bool, sameFifo: bool, drained: bool, pending: int, cap: int): bool =
    realMtap and sameFifo and drained and (cap > 0) and (pending >= cap)

  pure def inramEblkNextConsec(isEblk: bool, consec: int): int =
    if (not(isEblk)) 0
    else if (consec + 1 >= EBLK_TRIGGER) 0
    else consec + 1

  pure def inramEblkEmitPause(isEblk: bool, consec: int, curPause: int): int =
    if (not(isEblk)) 0
    else if (consec + 1 >= EBLK_TRIGGER) minInt(EBLK_MAX_PAUSE, maxInt(EBLK_MIN_PAUSE, curPause * 2))
    else 0

  pure def inramEblkNextCurPause(isEblk: bool, consec: int, curPause: int): int =
    if (not(isEblk)) 0
    else if (consec + 1 >= EBLK_TRIGGER) minInt(EBLK_MAX_PAUSE, maxInt(EBLK_MIN_PAUSE, curPause * 2))
    else curPause

  pure def inramEblkCalmWakeup(pauseRem: int, liveHValid: bool, liveHMbits: int): bool =
    (pauseRem > 0) and liveHValid and (liveHMbits <= EBLK_WAKE_H_MBITS)

  var inramStrided: bool
  var rawB1Us: int
  var groundUnitUs: int
  var lastBaseB1Us: int
  var lastBucket: int
  var lastG: int
  var lastK: int
  var lastV4Used: bool
  var pendingStash: int
  var eblkConsec: int
  var eblkPauseRem: int
  var eblkCurPause: int
  var liveHValid: bool
  var liveHMbits: int
  var falseEvictionSeen: bool
  var overramDriftSeen: bool
  var blockingStashCapSeen: bool
  var calmWakeMissed: bool

  action init = all {
    inramStrided' = true,
    rawB1Us' = 16000,
    groundUnitUs' = 1200,
    lastBaseB1Us' = 17200,
    lastBucket' = 1,
    lastG' = 1,
    lastK' = 16896,
    lastV4Used' = true,
    pendingStash' = 0,
    eblkConsec' = 0,
    eblkPauseRem' = 0,
    eblkCurPause' = 0,
    liveHValid' = true,
    liveHMbits' = 800,
    falseEvictionSeen' = false,
    overramDriftSeen' = false,
    blockingStashCapSeen' = false,
    calmWakeMissed' = false,
  }

  action stepVerifiedOrEblkWave = {
    nondet ir = oneOf(Set(true, false))
    nondet g = oneOf(Set(1, 2, 3, 4, 5, 6, 8))
    nondet K = oneOf(Set(16896, 8448, 2816, 1022))
    nondet b1 = oneOf(Set(15500, 16500, 22000, 60000))
    nondet gr = oneOf(Set(600, 1200, 2200, 6000))
    nondet specCost = oneOf(Set(14000, 17500, 18500, 26000))
    nondet isEblk = oneOf(Set(true, false))
    nondet hVal = oneOf(Set(true, false))
    nondet hMb = oneOf(Set(200, 850, 900, 1200, 2400))
    val bkt = bf16GroundWidthBucket(g)
    val v4 = bf16V4Admissible(true, K)
    val baseUs = symmetricRoiBaseB1Us(ir, b1, gr)
    val evict = roiWouldEvict(specCost, baseUs, INRAM_MARGIN_BP)
    val falseEv = ir and (specCost <= baseUs) and evict
    val orDrift = (not(ir)) and (baseUs != b1)
    // Wakeup check before wave
    val wake = inramEblkCalmWakeup(eblkPauseRem, hVal, hMb)
    val pRem0 = if (wake) 0 else eblkPauseRem
    val curP0 = if (wake) 0 else eblkCurPause
    val wakeMiss = (eblkPauseRem > 0) and hVal and (hMb <= EBLK_WAKE_H_MBITS) and (pRem0 != 0 or curP0 != 0)
    // If paused, decrement pause and stash 1 tap; otherwise transition eblk state
    val nextP = if (pRem0 > 0) pRem0 - 1 else inramEblkEmitPause(isEblk, eblkConsec, curP0)
    val nextC = if (pRem0 > 0) 0 else inramEblkNextConsec(isEblk, eblkConsec)
    val nextCP = if (pRem0 > 0) curP0 else inramEblkNextCurPause(isEblk, eblkConsec, curP0)
    val st1 = if (pRem0 > 0 or isEblk) pendingStash + 1 else 0
    val doAsyncFlush = asyncStashCapFlushAdmissible(true, true, true, st1, STASH_CAP)
    val st2 = if (doAsyncFlush) 0 else st1
    val blkFlush = (st1 >= STASH_CAP) and (not(doAsyncFlush))
    all {
      inramStrided' = ir,
      rawB1Us' = b1,
      groundUnitUs' = gr,
      lastBaseB1Us' = baseUs,
      lastBucket' = bkt,
      lastG' = g,
      lastK' = K,
      lastV4Used' = v4,
      pendingStash' = st2,
      eblkConsec' = nextC,
      eblkPauseRem' = nextP,
      eblkCurPause' = nextCP,
      liveHValid' = hVal,
      liveHMbits' = hMb,
      falseEvictionSeen' = (falseEvictionSeen or falseEv),
      overramDriftSeen' = (overramDriftSeen or orDrift),
      blockingStashCapSeen' = (blockingStashCapSeen or blkFlush),
      calmWakeMissed' = (calmWakeMissed or wakeMiss),
    }
  }

  // Sustained high-entropy prose episode: exercises full 3 -> 6 -> 12 -> 12 ceiling
  action stepSustainedHighEntropyEblk = {
    val pRem0 = eblkPauseRem
    val curP0 = eblkCurPause
    val nextP = if (pRem0 > 0) pRem0 - 1 else inramEblkEmitPause(true, eblkConsec, curP0)
    val nextC = if (pRem0 > 0) 0 else inramEblkNextConsec(true, eblkConsec)
    val nextCP = if (pRem0 > 0) curP0 else inramEblkNextCurPause(true, eblkConsec, curP0)
    val st1 = pendingStash + 1
    val doAsyncFlush = asyncStashCapFlushAdmissible(true, true, true, st1, STASH_CAP)
    val st2 = if (doAsyncFlush) 0 else st1
    all {
      inramStrided' = true,
      rawB1Us' = rawB1Us,
      groundUnitUs' = groundUnitUs,
      lastBaseB1Us' = symmetricRoiBaseB1Us(true, rawB1Us, groundUnitUs),
      lastBucket' = lastBucket,
      lastG' = lastG,
      lastK' = lastK,
      lastV4Used' = lastV4Used,
      pendingStash' = st2,
      eblkConsec' = nextC,
      eblkPauseRem' = nextP,
      eblkCurPause' = nextCP,
      liveHValid' = true,
      liveHMbits' = 1500,
      falseEvictionSeen' = falseEvictionSeen,
      overramDriftSeen' = overramDriftSeen,
      blockingStashCapSeen' = (blockingStashCapSeen or ((st1 >= STASH_CAP) and (not(doAsyncFlush)))),
      calmWakeMissed' = calmWakeMissed,
    }
  }

  action step = any {
    stepVerifiedOrEblkWave,
    stepSustainedHighEntropyEblk,
  }

  val invBucketCoversAndSmall =
    (lastG <= lastBucket) and (lastBucket <= 8) and
    ((lastG > 4) or (lastBucket <= 4 and bf16GroundRowsPerTg(lastBucket) == 8))

  val invV4AlignmentSafe =
    (not(lastV4Used)) or (lastK > 0 and (lastK % 4) == 0)

  val invSymmetricRoiBounds =
    (not(falseEvictionSeen)) and (not(overramDriftSeen)) and
    (lastBaseB1Us >= rawB1Us) and
    (lastBaseB1Us <= (5 * rawB1Us) / 4)

  val invStashCapAsyncAndBounded =
    (not(blockingStashCapSeen)) and (pendingStash < STASH_CAP)

  val invEblkBackoffBoundedAndWake =
    (not(calmWakeMissed)) and
    (eblkConsec < EBLK_TRIGGER) and
    (eblkPauseRem <= EBLK_MAX_PAUSE) and
    (eblkCurPause <= EBLK_MAX_PAUSE) and
    (eblkCurPause == 0 or eblkCurPause == 3 or eblkCurPause == 6 or eblkCurPause == 12)

  val allInvariants =
    invBucketCoversAndSmall and
    invV4AlignmentSafe and
    invSymmetricRoiBounds and
    invStashCapAsyncAndBounded and
    invEblkBackoffBoundedAndWake
}
