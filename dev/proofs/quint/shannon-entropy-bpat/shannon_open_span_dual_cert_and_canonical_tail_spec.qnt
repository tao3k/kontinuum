// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine for SG-9:
//   - SG-9a: Phase-Scoped Dual-Certificate Guard (`Stage B = ZeroUlpExact`, `Stage C = decodeCert`)
//   - SG-9b: Canonical Merged-Delimiter Open-Span Tail Retention (fail-closed on suffix mismatch)
//   - SG-9c: Contiguous Forced-Chain + Opening-Quote Canonical BPE Encoding

module shannon_open_span_dual_cert_and_canonical_tail_spec {

  pure def min2(a: int, b: int): int = if (a <= b) a else b
  pure def max2(a: int, b: int): int = if (a >= b) a else b

  // Stage codes: 0 = stageBShortlist, 1 = stageBPrefillDelta, 2 = stageCOpenSpan
  pure def structuralPhaseCertRank(stage: int, decodeCertRank: int, inramStrided: bool): int =
    val clamped = min2(2, max2(0, decodeCertRank))
    if (stage == 2) clamped
    else if (inramStrided) 2
    else clamped

  pure def lmheadShortlistCertAdmissible(
    certRank: int, hardEsc: bool, tempPos: bool, slValid: bool, slLen: int, vocabSize: int
  ): bool =
    (certRank < 2) and (not(hardEsc)) and (not(tempPos)) and slValid and
    (vocabSize > 65536) and (slLen >= 16384) and (slLen < vocabSize)

  pure def openSpanMergedTailAdmissible(
    afterLen: int, targetLen: int, afterPrefixMatch: bool
  ): bool =
    afterPrefixMatch and (afterLen >= 0) and (afterLen <= targetLen)

  pure def openSpanMergedRewindTargetPos(
    pos0: int, bodyN: int, closeToks: int, retainedExtra: int, pos1: int
  ): int =
    min2(pos1, pos0 + 1 + bodyN + closeToks + retainedExtra)

  pure def openSpanContiguousChainEncode(
    isStr: bool, hasTailCtx: bool, chainLen: int
  ): bool =
    isStr and (not(hasTailCtx)) and (chainLen > 0)

  var inramStrided: bool
  var decodeCertRank: int
  var activeCertRank: int
  var kvPos: int
  var dfAbsEnd: int
  var stageBCorruptCount: int
  var stageCZeroUlpLeakCount: int
  var tailMismatchRetainCount: int
  var splitColonQuoteCount: int
  var mergedTailHits: int
  var contigChainHits: int

  action init = all {
    inramStrided' = true,
    decodeCertRank' = 0,
    activeCertRank' = 0,
    kvPos' = 32,
    dfAbsEnd' = 32,
    stageBCorruptCount' = 0,
    stageCZeroUlpLeakCount' = 0,
    tailMismatchRetainCount' = 0,
    splitColonQuoteCount' = 0,
    mergedTailHits' = 0,
    contigChainHits' = 0,
  }

  // Toggle residency mode / turn decode certificate cleanly between turns
  action stepConfigureTurn = {
    nondet ir = oneOf(Set(true, false))
    nondet rk = oneOf(Set(0, 1, 2))
    all {
      inramStrided' = ir,
      decodeCertRank' = rk,
      activeCertRank' = rk,
      kvPos' = 32,
      dfAbsEnd' = 32,
      stageBCorruptCount' = stageBCorruptCount,
      stageCZeroUlpLeakCount' = stageCZeroUlpLeakCount,
      tailMismatchRetainCount' = tailMismatchRetainCount,
      splitColonQuoteCount' = splitColonQuoteCount,
      mergedTailHits' = mergedTailHits,
      contigChainHits' = contigChainHits,
    }
  }

  // SG-9a: Stage B shortlist or delta prefill enters ZeroUlpExact via dynamic-wind and restores decodeCert
  action stepStageBWave = {
    nondet stg = oneOf(Set(0, 1))
    nondet delta = oneOf(Set(1, 2, 4, 8, 16))
    val certUsed = structuralPhaseCertRank(stg, decodeCertRank, inramStrided)
    val badB = inramStrided and (certUsed < 2)
    val nextPos = kvPos + delta
    all {
      inramStrided' = inramStrided,
      decodeCertRank' = decodeCertRank,
      // dynamic-wind restores decodeCertRank upon exit from Stage B
      activeCertRank' = decodeCertRank,
      kvPos' = nextPos,
      dfAbsEnd' = nextPos,
      stageBCorruptCount' = if (badB) stageBCorruptCount + 1 else stageBCorruptCount,
      stageCZeroUlpLeakCount' = stageCZeroUlpLeakCount,
      tailMismatchRetainCount' = tailMismatchRetainCount,
      splitColonQuoteCount' = splitColonQuoteCount,
      mergedTailHits' = mergedTailHits,
      contigChainHits' = contigChainHits,
    }
  }

  // SG-9a + SG-9b + SG-9c: Stage C open-span decode followed by merged-delimiter tail transition
  action stepStageCOpenSpanAndTail = {
    nondet bodyN = oneOf(Set(2, 4, 8, 16))
    nondet extraN = oneOf(Set(0, 1, 3, 5))
    nondet afterLen = oneOf(Set(0, 1, 2))
    nondet targetLen = oneOf(Set(1, 4, 16, 22))
    nondet afterMatch = oneOf(Set(true, false))
    nondet isStrNext = oneOf(Set(true, false))
    val certC = structuralPhaseCertRank(2, decodeCertRank, inramStrided)
    val leakedC = inramStrided and (decodeCertRank == 0) and (certC == 2)
    val pos0 = kvPos
    val pos1 = pos0 + 1 + bodyN + 1 + extraN
    val canKeepClose = openSpanMergedTailAdmissible(afterLen, targetLen, afterMatch)
    val badKeep = canKeepClose and (not(afterMatch))
    val retExtra = if (canKeepClose) min2(extraN, max2(0, targetLen - afterLen)) else 0
    val rtgt = if (canKeepClose)
                 openSpanMergedRewindTargetPos(pos0, bodyN, 1, retExtra, pos1)
               else
                 pos0 + 1 + bodyN
    val hasTail = canKeepClose
    val useContig = openSpanContiguousChainEncode(isStrNext, hasTail, targetLen)
    val badSplit = isStrNext and (not(hasTail)) and (targetLen > 0) and (not(useContig))
    all {
      inramStrided' = inramStrided,
      decodeCertRank' = decodeCertRank,
      activeCertRank' = certC,
      kvPos' = rtgt,
      dfAbsEnd' = rtgt,
      stageBCorruptCount' = stageBCorruptCount,
      stageCZeroUlpLeakCount' = if (leakedC) stageCZeroUlpLeakCount + 1 else stageCZeroUlpLeakCount,
      tailMismatchRetainCount' = if (badKeep) tailMismatchRetainCount + 1 else tailMismatchRetainCount,
      splitColonQuoteCount' = if (badSplit) splitColonQuoteCount + 1 else splitColonQuoteCount,
      mergedTailHits' = if (canKeepClose and (afterLen > 0)) mergedTailHits + 1 else mergedTailHits,
      contigChainHits' = if (useContig) contigChainHits + 1 else contigChainHits,
    }
  }

  action step = any {
    stepConfigureTurn,
    stepStageBWave,
    stepStageCOpenSpanAndTail,
  }

  val invZeroStageBCorruption = stageBCorruptCount == 0
  val invZeroStageCZeroUlpLeak = stageCZeroUlpLeakCount == 0
  val invZeroMismatchRetention = tailMismatchRetainCount == 0
  val invZeroSplitColonQuote = splitColonQuoteCount == 0
  val invDflashCoherent = dfAbsEnd == kvPos
  val invCertRestored = activeCertRank == decodeCertRank

  val invAll = all {
    invZeroStageBCorruption,
    invZeroStageCZeroUlpLeak,
    invZeroMismatchRetention,
    invZeroSplitColonQuote,
    invDflashCoherent,
    invCertRestored,
  }
}
