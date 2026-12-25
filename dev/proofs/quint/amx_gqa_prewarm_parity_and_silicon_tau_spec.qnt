// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Checking Spec for:
//   1. Single-Authority Pre-Submit `amx-gqa-tier` Subtag Parity
//   2. Complete 2D Attention-Regime Prewarm & Linear-Plan Shortlist Closure
//   3. Silicon-Aligned Double-Monotone In-RAM Coalesced `tau(B)` Priors

module amx_gqa_prewarm_parity_and_silicon_tau_spec {

  pure def amxTier(B: int, pos0: int): int =
    if (B < 5 or B > 32 or pos0 < 384) 0
    else if (pos0 < 1536) 1
    else 2

  pure def mimoSplits(pos0: int, B: int): int =
    if (pos0 + B <= 512) 1 else 2

  pure def inramTauMilli(sl: bool, lane: int, w: int): int =
    if (sl) (
      if (w <= 2) (if (lane == 0) 1280 else if (lane == 1) 1320 else 1400)
      else if (w <= 4) (if (lane == 0) 1800 else if (lane == 1) 1850 else 2050)
      else if (w <= 8) (if (lane == 0) 2050 else if (lane == 1) 2150 else 2650)
      else (if (lane == 0) 3150 else if (lane == 1) 3250 else 3700)
    ) else (
      if (w <= 2) (if (lane == 0) 1220 else if (lane == 1) 1260 else 1320)
      else if (w <= 4) (if (lane == 0) 1550 else if (lane == 1) 1650 else 1800)
      else if (w <= 8) (if (lane == 0) 1650 else if (lane == 1) 1900 else 2200)
      else (if (lane == 0) 2850 else if (lane == 1) 3050 else 3400)
    )

  pure def prewarmPosSet(cs32: bool): Set[int] =
    if (cs32) Set(0, 256, 400, 520, 1088, 2048) else Set(0, 400, 520, 1088, 2048)

  pure def shortlistWidths: Set[int] = Set(1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 16)

  pure def linearPrewarmAdmissible(bw: int): bool = bw >= 1 and bw <= 8

  pure def keyTuple(aq: int, sp: int, bw: int, lin: bool, sl: bool): (int, int, int, bool, bool) =
    (aq, sp, bw, lin, sl)

  var cs32Active: bool
  var closureRan: bool
  var prewarmed: Set[(int, int, int, bool, bool)]
  var subtagAq: int
  var liveMisses: int
  var poisonedKeySeen: bool
  var tauViolationSeen: bool

  action init = all {
    nondet c = oneOf(Set(false, true))
    cs32Active' = c,
    closureRan' = false,
    prewarmed' = Set(),
    subtagAq' = 0,
    liveMisses' = 0,
    poisonedKeySeen' = false,
    tauViolationSeen' = false,
  }

  // Compile-only prewarm step using shared pre-submit authority
  action prewarmStep = {
    nondet pos = oneOf(prewarmPosSet(cs32Active))
    nondet bw = oneOf(shortlistWidths)
    nondet lin = oneOf(if (linearPrewarmAdmissible(bw)) Set(false, true) else Set(false))
    nondet sl = oneOf(Set(false, true))
    val aq = amxTier(bw, pos)
    val sp = mimoSplits(pos, bw)
    val k = keyTuple(aq, sp, bw, lin, sl)
    all {
      subtagAq' = aq,
      prewarmed' = prewarmed.union(Set(k)),
      poisonedKeySeen' = (poisonedKeySeen or (bw >= 5 and pos >= 384 and aq == 0)),
      cs32Active' = cs32Active,
      closureRan' = closureRan,
      liveMisses' = liveMisses,
      tauViolationSeen' = tauViolationSeen,
    }
  }

  // Full compile-only closure over all (pos, bw, lin, sl)
  action prewarmFullClosure = {
    val fullKeys =
      prewarmPosSet(cs32Active).fold(Set(), (accP, pos) =>
        shortlistWidths.fold(accP, (accB, bw) => {
          val lins = if (linearPrewarmAdmissible(bw)) Set(false, true) else Set(false)
          lins.fold(accB, (accL, lin) =>
            Set(false, true).fold(accL, (accS, sl) =>
              accS.union(Set(keyTuple(amxTier(bw, pos), mimoSplits(pos, bw), bw, lin, sl)))))
        }))
    all {
      prewarmed' = prewarmed.union(fullKeys),
      closureRan' = true,
      subtagAq' = 0,
      cs32Active' = cs32Active,
      liveMisses' = liveMisses,
      poisonedKeySeen' = poisonedKeySeen,
      tauViolationSeen' = tauViolationSeen,
    }
  }

  // Live wave after full closure: MUST observe 0 misses across all horizons & widths
  action liveWaveAfterClosure = {
    nondet pos = oneOf(Set(0, 64, 256, 384, 420, 496, 520, 640, 1024, 1100, 2048))
    nondet bw = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 16))
    nondet lin = oneOf(if (bw <= 8) Set(false, true) else Set(false))
    nondet sl = oneOf(Set(false, true))
    val aq = amxTier(bw, pos)
    val sp = mimoSplits(pos, bw)
    val k = keyTuple(aq, sp, bw, lin, sl)
    val miss = closureRan and not(prewarmed.contains(k))
    all {
      subtagAq' = aq,
      liveMisses' = if (miss) liveMisses + 1 else liveMisses,
      prewarmed' = prewarmed,
      cs32Active' = cs32Active,
      closureRan' = closureRan,
      poisonedKeySeen' = (poisonedKeySeen or (bw >= 5 and pos >= 384 and aq == 0)),
      tauViolationSeen' = tauViolationSeen,
    }
  }

  // Check silicon-aligned tau prior monotonicity, shortlist dominance, 4->8 fill, and B16 bounds
  action checkTauPriors = {
    nondet sl = oneOf(Set(false, true))
    nondet l1 = oneOf(Set(0, 1, 2))
    nondet l2 = oneOf(Set(0, 1, 2))
    nondet w1 = oneOf(Set(2, 4, 8, 16))
    nondet w2 = oneOf(Set(2, 4, 8, 16))
    val badLane = (l1 <= l2) and (inramTauMilli(sl, l1, w1) > inramTauMilli(sl, l2, w1))
    val badWidth = (w1 <= w2) and (inramTauMilli(sl, l1, w1) > inramTauMilli(sl, l1, w2))
    val badSl = inramTauMilli(false, l1, w1) > inramTauMilli(true, l1, w1)
    val badQ48 = (l1 <= 1) and (inramTauMilli(sl, l1, 8) * 10000 > inramTauMilli(sl, l1, 4) * 11800)
    val badB16 = (l1 <= 1) and (
      inramTauMilli(true, l1, 16) * 100 < inramTauMilli(true, l1, 8) * 150 or
      inramTauMilli(true, l1, 16) * 100 > inramTauMilli(true, l1, 8) * 155
    )
    all {
      tauViolationSeen' = (tauViolationSeen or badLane or badWidth or badSl or badQ48 or badB16),
      cs32Active' = cs32Active,
      closureRan' = closureRan,
      prewarmed' = prewarmed,
      subtagAq' = subtagAq,
      liveMisses' = liveMisses,
      poisonedKeySeen' = poisonedKeySeen,
    }
  }

  action step = any {
    prewarmStep,
    prewarmFullClosure,
    liveWaveAfterClosure,
    checkTauPriors,
  }

  val invNoPoisonedSubtag = not(poisonedKeySeen)
  val invZeroLiveMissesAfterClosure = liveMisses == 0
  val invTauPriorLaws = not(tauViolationSeen)
  val invSubtagBounded = subtagAq >= 0 and subtagAq <= 2

  val invAll =
    invNoPoisonedSubtag and
    invZeroLiveMissesAfterClosure and
    invTauPriorLaws and
    invSubtagBounded
}
