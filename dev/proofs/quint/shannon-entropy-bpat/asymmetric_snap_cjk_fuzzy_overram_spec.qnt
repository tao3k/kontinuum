// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine & Adversarial Mutant Verification for:
//   1. Asymmetric Root-Exact Prose Margin-Snap Decoupling
//   2. High-Diversity CJK Clause Fuzzy-Loop Separator
//   3. Over-RAM Recurrent 1-CB Split-Indirect Floor Law

module asymmetric_snap_cjk_fuzzy_overram_spec {
  pure val RANK_BKL: int = 0
  pure val RANK_ARGMAX: int = 1
  pure val RANK_ZERO_ULP: int = 2
  pure val H_HI: int = 2500
  pure val H_LO: int = 1100
  pure val HYST: int = 200
  pure val MIN_MARGIN: int = 250
  pure val MIN_DWELL: int = 2

  pure def max2(a: int, b: int): int = if (a >= b) a else b
  pure def min2(a: int, b: int): int = if (a <= b) a else b

  pure def asymProseNextRank(
    curRank: int, floorRank: int, dwell: int, fresh: bool, hMbits: int, marginMilli: int
  ): int =
    val c = min2(2, curRank)
    val f = min2(2, floorRank)
    if (not(fresh) or hMbits > H_HI)
      RANK_ZERO_ULP
    else if (marginMilli < MIN_MARGIN)
      max2(f, RANK_ARGMAX)
    else if (hMbits > H_LO)
      if (c < RANK_ARGMAX) max2(f, RANK_ARGMAX)
      else if (c == RANK_ZERO_ULP and hMbits + HYST <= H_HI and dwell >= MIN_DWELL) max2(f, RANK_ARGMAX)
      else max2(f, c)
    else
      if (c <= f) f
      else if (hMbits + HYST <= H_LO and dwell >= MIN_DWELL) max2(f, c - 1)
      else c

  pure def clauseFuzzyTriggered(
    exactDup: bool, skelDup: bool, cToks: int, d3Bp: int, r32Bp: int, novBp: int, minNovBp: int
  ): bool =
    not(exactDup) and not(skelDup) and (cToks >= 6) and (novBp < minNovBp) and (d3Bp < 8500 or r32Bp < 8500)

  pure def recurrentMinRank(hasRec: bool, wideUma: bool): int =
    if (hasRec and wideUma) RANK_ARGMAX else RANK_BKL

  var curRank: int
  var floorRank: int
  var dwell: int
  var lastFresh: bool
  var lastH: int
  var lastMargin: int
  var cToks: int
  var d3Bp: int
  var r32Bp: int
  var novBp: int
  var fuzzyHit: bool
  var hasRec: bool
  var wideUma: bool
  var recMinRk: int
  var b1SingleCbAdmitted: bool

  action init = all {
    curRank' = RANK_BKL,
    floorRank' = RANK_BKL,
    dwell' = 0,
    lastFresh' = true,
    lastH' = 600,
    lastMargin' = 1200,
    cToks' = 8,
    d3Bp' = 9500,
    r32Bp' = 9600,
    novBp' = 4000,
    fuzzyHit' = false,
    hasRec' = true,
    wideUma' = false,
    recMinRk' = RANK_BKL,
    b1SingleCbAdmitted' = true,
  }

  action stepProseWave = {
    nondet fl = oneOf(Set(0, 1, 2))
    nondet fr = oneOf(Set(true, false))
    nondet h = oneOf(Set(500, 1200, 2000, 2800))
    nondet m = oneOf(Set(80, 200, 500, 1500))
    val nxt = asymProseNextRank(curRank, fl, dwell, fr, h, m)
    val nxtDw = if (nxt == curRank and fr and h <= H_LO and m >= MIN_MARGIN) dwell + 1 else 0
    all {
      curRank' = nxt,
      floorRank' = fl,
      dwell' = nxtDw,
      lastFresh' = fr,
      lastH' = h,
      lastMargin' = m,
      cToks' = cToks,
      d3Bp' = d3Bp,
      r32Bp' = r32Bp,
      novBp' = novBp,
      fuzzyHit' = fuzzyHit,
      hasRec' = hasRec,
      wideUma' = wideUma,
      recMinRk' = recMinRk,
      b1SingleCbAdmitted' = b1SingleCbAdmitted,
    }
  }

  action stepCjkClause = {
    nondet ct = oneOf(Set(2, 4, 6, 10))
    nondet d3 = oneOf(Set(4500, 7200, 9200, 10000))
    nondet r32 = oneOf(Set(4500, 7500, 9000, 10000))
    nondet nb = oneOf(Set(1000, 3500, 8000))
    all {
      curRank' = curRank,
      floorRank' = floorRank,
      dwell' = dwell,
      lastFresh' = lastFresh,
      lastH' = lastH,
      lastMargin' = lastMargin,
      cToks' = ct,
      d3Bp' = d3,
      r32Bp' = r32,
      novBp' = nb,
      fuzzyHit' = clauseFuzzyTriggered(false, false, ct, d3, r32, nb, 4500),
      hasRec' = hasRec,
      wideUma' = wideUma,
      recMinRk' = recMinRk,
      b1SingleCbAdmitted' = b1SingleCbAdmitted,
    }
  }

  action stepRecurrentHost = {
    nondet rec = oneOf(Set(true, false))
    nondet wide = oneOf(Set(true, false))
    val rk = recurrentMinRank(rec, wide)
    val flQ16 = if (rk == 0) 39322 else 52429
    val cap = if (wide) 256 else 97
    val req = if (flQ16 <= 42598) 28 else 75
    all {
      curRank' = curRank,
      floorRank' = floorRank,
      dwell' = dwell,
      lastFresh' = lastFresh,
      lastH' = lastH,
      lastMargin' = lastMargin,
      cToks' = cToks,
      d3Bp' = d3Bp,
      r32Bp' = r32Bp,
      novBp' = novBp,
      fuzzyHit' = fuzzyHit,
      hasRec' = rec,
      wideUma' = wide,
      recMinRk' = rk,
      b1SingleCbAdmitted' = (cap * 100 >= 256 * req),
    }
  }

  action step = any {
    stepProseWave,
    stepCjkClause,
    stepRecurrentHost,
  }

  // Inv 1: Floor monotonicity & fail-closed on stale/high-entropy
  val invAsymCertSafe: bool = all {
    curRank >= floorRank,
    (not(lastFresh) or lastH > H_HI) implies (curRank == RANK_ZERO_ULP),
    (lastFresh and lastH <= H_HI and lastMargin < MIN_MARGIN and floorRank < RANK_ZERO_ULP) implies (curRank == RANK_ARGMAX),
  }

  // Inv 2: Zero false fuzzy triggers on diverse or short CJK clauses; real low-d3 loops caught
  val invCjkFuzzyExact: bool = all {
    (cToks < 6) implies not(fuzzyHit),
    (d3Bp >= 8500 and r32Bp >= 8500) implies not(fuzzyHit),
    (cToks >= 6 and novBp < 4500 and (d3Bp < 8500 or r32Bp < 8500)) implies fuzzyHit,
  }

  // Inv 3: Over-RAM recurrent admits 1-CB (`B=1`), while wide-UMA recurrent preserves ArgmaxInvariant
  val invRecurrent1CbUnlock: bool = all {
    (hasRec and wideUma) implies (recMinRk == RANK_ARGMAX),
    (hasRec and not(wideUma)) implies (recMinRk == RANK_BKL and b1SingleCbAdmitted),
  }

  val allInvariants: bool = all {
    invAsymCertSafe,
    invCjkFuzzyExact,
    invRecurrent1CbUnlock,
  }
}
