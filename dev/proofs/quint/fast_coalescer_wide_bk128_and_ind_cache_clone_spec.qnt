// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State-Machine Model for:
//   1. 4-Warp 1-Expert-Per-Thread Zero-Overflow Coalescer Argmax & Prefix-Sum Equivalence
//   2. 8-Warp (`256t`) `BN=32, BK=128` Dual-Weight Hot-MoE & Shared-Expert SwiGLU Budget
//   3. O(1) Bijective `ind-cache` `stage-slot = 0 -> 1` Handle-Rebind Clone Closure

module fast_coalescer_wide_bk128_and_ind_cache_clone_spec {
  pure val PREFILL_WIDTHS: Set[int] = Set(1, 2, 4, 8, 16)
  pure val MAX_SRAM_BYTES: int = 32768

  pure def dualWeightBk128Bn32Sram(bm: int, bn: int, bk: int, pad: int): int =
    2 * (bm + 2 * bn) * (bk + pad)

  pure def hotMoeW8Admissible(b: int, h: int, ffE: int): bool =
    3 <= b and b <= 8 and h > 0 and (h % 256 == 0) and ffE > 0 and (ffE % 32 == 0)

  pure def fastCoalAdmissible(ee: int, b: int, k: int): bool =
    ee > 0 and ee <= 128 and b > 0 and b <= 16 and b * k <= 128

  pure def indCacheCloneEligible(bw: int, lm: bool, comp: bool, lin: bool, flSpec: int, slBuf: int): bool =
    PREFILL_WIDTHS.contains(bw) and
    not(comp) and lin and flSpec >= 65536 and slBuf < 0 and
    (not(lm) or bw <= 8)

  // Independent 4-warp reduction predicate vs canonical serial-scan oracle
  pure def warpBetter(g1: int, e1: int, g2: int, e2: int): bool =
    g1 > g2 or (g1 == g2 and e1 < e2)

  pure def warpJoin(a: (int, int), b: (int, int)): (int, int) =
    if (warpBetter(b._1, b._2, a._1, a._2)) b else a

  pure def warpMax(gains: int -> int, lo: int): (int, int) =
    warpJoin((gains.get(lo), lo), (gains.get(lo + 1), lo + 1))

  pure def fourWarpBest(gains: int -> int): (int, int) =
    val w0 = warpMax(gains, 0)
    val w1 = warpMax(gains, 2)
    val w2 = warpMax(gains, 4)
    val w3 = warpMax(gains, 6)
    warpJoin(warpJoin(warpJoin(w0, w1), w2), w3)

  pure def serialBest(gains: int -> int): (int, int) =
    0.to(7).fold((-1, 999), (acc, e) =>
      val ge = gains.get(e)
      if (ge > acc._1 or (ge == acc._1 and e < acc._2)) (ge, e) else acc)

  pure def fourWarpPrefix(counts: int -> int, sg: int, lane: int): int =
    val priorWarps = 0.to(sg - 1).fold(0, (s, w) => s + counts.get(2 * w) + counts.get(2 * w + 1))
    val inWarp = if (lane == 0) 0 else counts.get(2 * sg)
    priorWarps + inWarp

  pure def serialPrefix(counts: int -> int, idx: int): int =
    0.to(idx - 1).fold(0, (s, i) => s + counts.get(i))

  var gains: int -> int
  var counts: int -> int
  var ee: int
  var batchB: int
  var topK: int
  var hiddenH: int
  var ffE: int
  var hotModeW8: bool
  var slot0IndKeys: Set[(int, bool, bool, bool, int, int)] // (bw, lm, comp, lin, flSpec, slBuf)
  var slot1IndKeys: Set[(int, bool, bool, bool, int, int)]
  var indCloneDone: bool
  var slot1PrefillMisses: int

  action init = all {
    gains' = Map(0 -> 10, 1 -> 25, 2 -> 25, 3 -> 5, 4 -> 0, 5 -> 18, 6 -> 25, 7 -> 3),
    counts' = Map(0 -> 1, 1 -> 0, 2 -> 1, 3 -> 1, 4 -> 0, 5 -> 1, 6 -> 1, 7 -> 0),
    ee' = 128,
    batchB' = 8,
    topK' = 8,
    hiddenH' = 2816,
    ffE' = 704,
    hotModeW8' = hotMoeW8Admissible(8, 2816, 704),
    slot0IndKeys' =
      tuples(PREFILL_WIDTHS, Set(false), Set(false), Set(true), Set(65536), Set(-1))
        .union(tuples(Set(1, 2, 4, 8), Set(true), Set(false), Set(true), Set(65536), Set(-1)))
        .union(tuples(Set(8), Set(true), Set(false), Set(false), Set(39322), Set(5)))
        .union(tuples(Set(8), Set(true), Set(false), Set(true), Set(65536), Set(5)))
        .union(tuples(Set(16), Set(true), Set(false), Set(true), Set(65536), Set(-1))),
    slot1IndKeys' = Set(),
    indCloneDone' = false,
    slot1PrefillMisses' = 0,
  }

  action stepUpdateGains = {
    nondet idx = oneOf(0.to(7))
    nondet g = oneOf(Set(0, 5, 10, 25, 40))
    nondet c = oneOf(Set(0, 1))
    all {
      gains' = gains.set(idx, g),
      counts' = counts.set(idx, c),
      ee' = ee,
      batchB' = batchB,
      topK' = topK,
      hiddenH' = hiddenH,
      ffE' = ffE,
      hotModeW8' = hotModeW8,
      slot0IndKeys' = slot0IndKeys,
      slot1IndKeys' = slot1IndKeys,
      indCloneDone' = indCloneDone,
      slot1PrefillMisses' = slot1PrefillMisses,
    }
  }

  action stepSelectBatch = {
    nondet b = oneOf(Set(1, 2, 3, 4, 8, 12, 16))
    nondet f = oneOf(Set(640, 704, 720))
    all {
      batchB' = b,
      ffE' = f,
      hotModeW8' = hotMoeW8Admissible(b, hiddenH, f),
      gains' = gains,
      counts' = counts,
      ee' = ee,
      topK' = topK,
      hiddenH' = hiddenH,
      slot0IndKeys' = slot0IndKeys,
      slot1IndKeys' = slot1IndKeys,
      indCloneDone' = indCloneDone,
      slot1PrefillMisses' = slot1PrefillMisses,
    }
  }

  action stepCloneIndCache = {
    val cloned = slot0IndKeys.filter(k =>
      indCacheCloneEligible(k._1, k._2, k._3, k._4, k._5, k._6))
    all {
      not(indCloneDone),
      slot1IndKeys' = cloned,
      indCloneDone' = true,
      gains' = gains,
      counts' = counts,
      ee' = ee,
      batchB' = batchB,
      topK' = topK,
      hiddenH' = hiddenH,
      ffE' = ffE,
      hotModeW8' = hotModeW8,
      slot0IndKeys' = slot0IndKeys,
      slot1PrefillMisses' = slot1PrefillMisses,
    }
  }

  action stepServeSlot1Prefill = {
    nondet bw = oneOf(PREFILL_WIDTHS)
    nondet lm = oneOf(Set(false, true))
    val eligible = not(lm) or bw <= 8
    val req = (bw, lm, false, true, 65536, -1)
    val miss = if (eligible and not(slot1IndKeys.contains(req))) 1 else 0
    all {
      indCloneDone,
      slot1PrefillMisses' = slot1PrefillMisses + miss,
      gains' = gains,
      counts' = counts,
      ee' = ee,
      batchB' = batchB,
      topK' = topK,
      hiddenH' = hiddenH,
      ffE' = ffE,
      hotModeW8' = hotModeW8,
      slot0IndKeys' = slot0IndKeys,
      slot1IndKeys' = slot1IndKeys,
      indCloneDone' = indCloneDone,
    }
  }

  action step = any {
    stepUpdateGains,
    stepSelectBatch,
    stepCloneIndCache,
    stepServeSlot1Prefill,
  }

  val invCoalescerArgmaxExact: bool =
    fourWarpBest(gains) == serialBest(gains)

  val invCoalescerPrefixExact: bool =
    0.to(3).forall(sg => 0.to(1).forall(ln =>
      fourWarpPrefix(counts, sg, ln) == serialPrefix(counts, 2 * sg + ln)))

  val invCoalescerScratchSafe: bool =
    fastCoalAdmissible(ee, batchB, topK) implies (ee - 1) * 16 + (batchB - 1) < 2048

  val invW8Bk128SramAndGridSafe: bool =
    dualWeightBk128Bn32Sram(8, 32, 128, 4) <= MAX_SRAM_BYTES and
    (hotModeW8 implies (batchB >= 3 and batchB <= 8 and ffE % 32 == 0 and hiddenH % 256 == 0))

  val invIndCacheCloneSoundAndZeroMiss: bool =
    slot1PrefillMisses == 0 and
    slot1IndKeys.forall(k => k._6 < 0 and k._5 >= 65536 and not(k._3) and k._4 and (not(k._2) or k._1 <= 8))

  val invAll: bool = all {
    invCoalescerArgmaxExact,
    invCoalescerPrefixExact,
    invCoalescerScratchSafe,
    invW8Bk128SramAndGridSafe,
    invIndCacheCloneSoundAndZeroMiss,
  }
}
