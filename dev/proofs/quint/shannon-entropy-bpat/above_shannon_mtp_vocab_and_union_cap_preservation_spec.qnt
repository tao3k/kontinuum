// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Above-Shannon Native MTP Optimal Vocabulary Recall,
// Mutual-Information-Preserving Batch-Scaled Wave-Union Cap, and Scoped
// Shortlist 1-CB Tape Prewarm Closure.

module above_shannon_mtp_vocab_and_union_cap_preservation_spec {

  // ---- Pure model-blind functions (1-to-1 with Lean 4 + Scheme) ----

  pure def max2(a: int, b: int): int = if (a >= b) a else b
  pure def min2(a: int, b: int): int = if (a <= b) a else b

  pure def mtpOptimalShortlistCap(overrideCap: int, vocabSize: int, overRam: bool): int =
    if (overrideCap >= 0) (
      if (overrideCap == 0) 0 else min2(vocabSize, max2(64, overrideCap))
    ) else if (vocabSize <= 32768 or overRam) (
      0
    ) else (
      min2(vocabSize, 32768)
    )

  pure def adaptiveUnionCapPct(certRank: int, liveHValid: bool, liveHMbits: int, basePct: int): int =
    if (certRank >= 2 or basePct <= 0) 0
    else (
      val effBase = max2(125, min2(300, basePct))
      if (certRank == 1 or not(liveHValid)) effBase
      else if (liveHMbits <= 1500) min2(effBase, 125)
      else if (liveHMbits <= 2500) min2(effBase, 150)
      else effBase
    )

  pure def miPreservingUnionCapPct(B: int, certRank: int, liveHValid: bool, liveHMbits: int, basePct: int): int =
    if (certRank >= 2 or basePct <= 0 or B <= 1 or B > 16) 0
    else (
      val adapt = adaptiveUnionCapPct(certRank, liveHValid, liveHMbits, basePct)
      val bFloor =
        if (B == 2) 125
        else if (B <= 4) 175
        else if (certRank == 0 and liveHValid and liveHMbits <= 1500) 200
        else if (certRank == 0 and liveHValid and liveHMbits <= 2500) 225
        else 250
      min2(300, max2(adapt, bFloor))
    )

  pure def speculativeUnionCap(inramStrided: bool, waveUnion: bool, flSpecQ16: int, B: int, K: int, E: int, capPct: int): int =
    if (not(inramStrided) or not(waveUnion) or flSpecQ16 >= 65536 or B < 2 or B > 16 or K <= 0 or capPct <= 0) 0
    else (
      val effPct = max2(100, min2(300, capPct))
      val rawCap = (K * effPct + 99) / 100
      val minCap = K + (if (K >= 4) 2 else 1)
      val bBudget = K + max2(1, B - 1) * max2(1, (K + 3) / 4)
      val bounded = max2(minCap, min2(rawCap, bBudget))
      val limE = if (E > 0) min2(bounded, E) else bounded
      min2(255, limE)
    )

  pure def shortlistPrewarmAdmissible(inramStrided: bool, slBufValid: bool, kfr: int, vocabSize: int): bool =
    inramStrided and slBufValid and vocabSize > 65536 and kfr >= 16384 and kfr < vocabSize

  // ---- State variables ----
  var overRam: bool
  var vocabSize: int
  var overrideCap: int
  var mtpSlCap: int
  var B: int
  var certRank: int
  var liveHValid: bool
  var liveHMbits: int
  var basePct: int
  var effCapPct: int
  var uCap: int
  var slBufActive: int
  var slLenActive: int
  var prewarmedCount: int

  action init: bool = all {
    overRam' = false,
    vocabSize' = 262144,
    overrideCap' = -1,
    mtpSlCap' = 32768,
    B' = 4,
    certRank' = 0,
    liveHValid' = true,
    liveHMbits' = 800,
    basePct' = 150,
    effCapPct' = miPreservingUnionCapPct(4, 0, true, 800, 150),
    uCap' = speculativeUnionCap(true, true, 39322, 4, 8, 128, miPreservingUnionCapPct(4, 0, true, 800, 150)),
    slBufActive' = -1,
    slLenActive' = 0,
    prewarmedCount' = 0,
  }

  action configureMtp: bool = {
    nondet ov = oneOf(Set(false, true))
    nondet vs = oneOf(Set(16384, 32768, 151936, 248320, 262144))
    nondet oc = oneOf(Set(-1, 0, 4096, 32768))
    val wu = certRank < 2 and B >= 2 and B <= 16
    val flSpec = if (certRank >= 2) 65536 else if (certRank == 1) 52429 else 39322
    all {
      overRam' = ov,
      vocabSize' = vs,
      overrideCap' = oc,
      mtpSlCap' = mtpOptimalShortlistCap(oc, vs, ov),
      B' = B,
      certRank' = certRank,
      liveHValid' = liveHValid,
      liveHMbits' = liveHMbits,
      basePct' = basePct,
      effCapPct' = effCapPct,
      uCap' = speculativeUnionCap(not(ov), wu, flSpec, B, 8, 128, effCapPct),
      slBufActive' = slBufActive,
      slLenActive' = slLenActive,
      prewarmedCount' = prewarmedCount,
    }
  }

  action observeWave: bool = {
    nondet bNext = oneOf(Set(1, 2, 3, 4, 6, 8, 16, 32))
    nondet ckNext = oneOf(Set(0, 1, 2))
    nondet hvNext = oneOf(Set(false, true))
    nondet hNext = oneOf(Set(200, 1200, 1500, 2000, 2500, 3200))
    nondet bpNext = oneOf(Set(0, 125, 150, 200, 250))
    val pct = miPreservingUnionCapPct(bNext, ckNext, hvNext, hNext, bpNext)
    val wu = ckNext < 2 and bNext >= 2 and bNext <= 16
    val flSpec = if (ckNext >= 2) 65536 else if (ckNext == 1) 52429 else 39322
    val uc = speculativeUnionCap(not(overRam), wu, flSpec, bNext, 8, 128, pct)
    all {
      overRam' = overRam,
      vocabSize' = vocabSize,
      overrideCap' = overrideCap,
      mtpSlCap' = mtpSlCap,
      B' = bNext,
      certRank' = ckNext,
      liveHValid' = hvNext,
      liveHMbits' = hNext,
      basePct' = bpNext,
      effCapPct' = pct,
      uCap' = uc,
      slBufActive' = -1,
      slLenActive' = 0,
      prewarmedCount' = prewarmedCount,
    }
  }

  action runScopedShortlistPrewarm: bool = {
    nondet slValid = oneOf(Set(false, true))
    nondet kfr = oneOf(Set(8192, 16384, 32768, 49152))
    val adm = shortlistPrewarmAdmissible(not(overRam), slValid, kfr, vocabSize)
    all {
      overRam' = overRam,
      vocabSize' = vocabSize,
      overrideCap' = overrideCap,
      mtpSlCap' = mtpSlCap,
      B' = B,
      certRank' = certRank,
      liveHValid' = liveHValid,
      liveHMbits' = liveHMbits,
      basePct' = basePct,
      effCapPct' = effCapPct,
      uCap' = uCap,
      // `dynamic-wind` ALWAYS clears shortlist back to (-1, 0) on exit!
      slBufActive' = -1,
      slLenActive' = 0,
      prewarmedCount' = if (adm) prewarmedCount + 1 else prewarmedCount,
    }
  }

  action step: bool = any {
    configureMtp,
    observeWave,
    runScopedShortlistPrewarm,
  }

  // ---- Safety Invariants ----

  // Inv 1: Over-RAM auto MTP NEVER truncates vocabulary (`0` = 100% recall).
  val invOverRamMtpZeroOov: bool =
    (overrideCap < 0 and overRam) implies (mtpSlCap == 0)

  // Inv 2: Auto MTP shortlist is always either 0 (full) or >= 32768 (never 4096 blindfold!).
  val invAutoMtpNever4kBlindfold: bool =
    (overrideCap < 0) implies (mtpSlCap == 0 or mtpSlCap >= 32768)

  // Inv 3: ZeroUlpExact (`certRank >= 2`) ALWAYS yields unbounded (`effCapPct == 0` and `uCap == 0`).
  val invZeroUlpExactUnbounded: bool =
    (certRank >= 2) implies (effCapPct == 0 and uCap == 0)

  // Inv 4: No 2-expert starvation on `B >= 4` In-RAM calm/active waves (`K = 8, E = 128`).
  val invNoSpeculativeStarvation: bool =
    (not(overRam) and certRank < 2 and basePct > 0 and B >= 4 and B <= 16) implies (
      effCapPct >= 175 and uCap >= 14 and (B >= 8 implies uCap >= 16)
    )

  // Inv 5: Scoped shortlist prewarm NEVER leaks an active shortlist buffer across steps.
  val invShortlistNeverLeaks: bool =
    slBufActive == -1 and slLenActive == 0

  val safetyInv: bool = all {
    invOverRamMtpZeroOov,
    invAutoMtpNever4kBlindfold,
    invZeroUlpExactUnbounded,
    invNoSpeculativeStarvation,
    invShortlistNeverLeaks,
  }
}
