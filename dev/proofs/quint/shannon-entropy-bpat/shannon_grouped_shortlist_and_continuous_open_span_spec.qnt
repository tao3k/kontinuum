// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for SG-8:
//   - SG-8a: Capability-derived Grouped-GEMM fused forced-prefix + shortlist batch cap
//   - SG-8b: Multi-field grouped shortlist wave admissibility & exact KV rewind
//   - SG-8c: Eager incremental open-span DFlash sync (zero prompt-wiping rebase) +
//            opening-quote tail retention
//   - SG-8d/e: Prefix-invariant soft-shadow const projection (0-ULP, suffix-immune)

module shannon_grouped_shortlist_and_continuous_open_span_spec {

  pure def groupedShortlistFusedBatchCap(
      inramStrided: bool, ggBatchCap: int, leanBatchCap: int, coalBatchCap: int): int =
    val effCoal = if (coalBatchCap > 1) coalBatchCap else 1
    if (inramStrided and ggBatchCap > coalBatchCap) {
      val c1 = if (ggBatchCap < leanBatchCap) ggBatchCap else leanBatchCap
      if (c1 < effCoal) effCoal else c1
    } else {
      if (leanBatchCap < effCoal) leanBatchCap else effCoal
    }

  pure def groupedShortlistFieldRegimeCap(
      inramStrided: bool, fieldCnt: int, minGgFields: int,
      ggBatchCap: int, leanBatchCap: int, coalBatchCap: int): int =
    val effCoal = if (coalBatchCap > 1) coalBatchCap else 1
    if (fieldCnt >= minGgFields)
      groupedShortlistFusedBatchCap(inramStrided, ggBatchCap, leanBatchCap, coalBatchCap)
    else
      if (leanBatchCap < effCoal) leanBatchCap else effCoal

  pure def multiFieldGroupedWaveAdmissible(
      isRecurrent: bool, batchN: int, fieldCnt: int, maxBatch: int, uCnt: int, slMaxU: int): bool =
    (not(isRecurrent)) and fieldCnt >= 2 and batchN >= 2 and batchN <= maxBatch and uCnt >= 2 and uCnt <= slMaxU

  pure def openSpanDflashContinuitySyncNeeded(
      hasDf: bool, kvPos: int, dfAbsEnd: int, lastTapRows: int): bool =
    hasDf and kvPos > dfAbsEnd and (kvPos - dfAbsEnd) <= lastTapRows

  pure def kvSynthPrefixInvariantFieldAdmissible(
      valEqT1T2: bool, isScalar: bool, inSuffixT1: bool, inSuffixT2: bool, hardR1: bool): bool =
    valEqT1T2 and isScalar and (not(inSuffixT1)) and (not(inSuffixT2)) and (not(hardR1))

  pure def softShadowBypassDflashAdmissible(
      hasSoftGram: bool, hardR1: bool, branchNodes: int, minBypassNodes: int): bool =
    val effMin = if (minBypassNodes > 2) minBypassNodes else 2
    hasSoftGram and (not(hardR1)) and branchNodes >= effMin

  var inramStrided: bool
  var isRecurrent: bool
  var ggBatchCap: int
  var leanBatchCap: int
  var coalBatchCap: int
  var kvPos: int
  var dfBasePos: int
  var dfCtxLen: int
  var dfMaxSpan: int
  var promptRebases: int
  var lastWaveBatch: int
  var lastWaveFields: int
  var lastShortlistU: int
  var softConstHardForced: bool
  var softConstFromSuffix: bool
  var softBypassHardForced: bool
  var ulpViolations: int

  action init = {
    nondet ir = oneOf(Set(true, false))
    nondet rec = oneOf(Set(true, false))
    all {
      inramStrided' = ir,
      isRecurrent' = rec,
      ggBatchCap' = 64,
      leanBatchCap' = 64,
      coalBatchCap' = 16,
      kvPos' = 32,
      dfBasePos' = 0,
      dfCtxLen' = 32,
      dfMaxSpan' = 240,
      promptRebases' = 0,
      lastWaveBatch' = 1,
      lastWaveFields' = 1,
      lastShortlistU' = 2,
      softConstHardForced' = false,
      softConstFromSuffix' = false,
      softBypassHardForced' = false,
      ulpViolations' = 0,
    }
  }

  action stepSingleFieldFusedShortlist = {
    nondet rawN = oneOf(Set(4, 12, 18, 24, 48, 64))
    val cap = groupedShortlistFieldRegimeCap(inramStrided, 1, 3, ggBatchCap, leanBatchCap, coalBatchCap)
    val effB = if (rawN <= cap) rawN else cap
    val nextPos = kvPos + effB
    val canSync = openSpanDflashContinuitySyncNeeded(true, nextPos, dfBasePos + dfCtxLen, effB)
    val withinSpan = dfCtxLen + effB <= dfMaxSpan
    all {
      kvPos' = nextPos,
      lastWaveBatch' = effB,
      lastWaveFields' = 1,
      lastShortlistU' = 4,
      dfBasePos' = dfBasePos,
      dfCtxLen' = if (canSync and withinSpan) dfCtxLen + effB else dfCtxLen,
      promptRebases' = promptRebases,
      inramStrided' = inramStrided,
      isRecurrent' = isRecurrent,
      ggBatchCap' = ggBatchCap,
      leanBatchCap' = leanBatchCap,
      coalBatchCap' = coalBatchCap,
      dfMaxSpan' = dfMaxSpan,
      softConstHardForced' = softConstHardForced,
      softConstFromSuffix' = softConstFromSuffix,
      softBypassHardForced' = softBypassHardForced,
      ulpViolations' = ulpViolations,
    }
  }

  action stepMultiFieldGroupedWave = {
    nondet bN = oneOf(Set(8, 16, 28, 44, 60))
    nondet fCnt = oneOf(Set(1, 2, 3, 5))
    nondet uCnt = oneOf(Set(2, 4, 10, 15, 18))
    val cap = groupedShortlistFieldRegimeCap(inramStrided, fCnt, 3, ggBatchCap, leanBatchCap, coalBatchCap)
    val adm = multiFieldGroupedWaveAdmissible(isRecurrent, bN, fCnt, cap, uCnt, 15)
    val nextPos = if (adm) kvPos + bN else kvPos
    val canSync = adm and openSpanDflashContinuitySyncNeeded(true, nextPos, dfBasePos + dfCtxLen, bN)
    val withinSpan = dfCtxLen + bN <= dfMaxSpan
    all {
      kvPos' = nextPos,
      lastWaveBatch' = if (adm) bN else lastWaveBatch,
      lastWaveFields' = if (adm) fCnt else lastWaveFields,
      lastShortlistU' = if (adm) uCnt else lastShortlistU,
      dfBasePos' = dfBasePos,
      dfCtxLen' = if (canSync and withinSpan) dfCtxLen + bN else dfCtxLen,
      promptRebases' = promptRebases,
      inramStrided' = inramStrided,
      isRecurrent' = isRecurrent,
      ggBatchCap' = ggBatchCap,
      leanBatchCap' = leanBatchCap,
      coalBatchCap' = coalBatchCap,
      dfMaxSpan' = dfMaxSpan,
      softConstHardForced' = softConstHardForced,
      softConstFromSuffix' = softConstFromSuffix,
      softBypassHardForced' = softBypassHardForced,
      ulpViolations' = ulpViolations,
    }
  }

  action stepPrefixInvariantKvSynthesis = {
    nondet valEq = oneOf(Set(true, false))
    nondet isSc = oneOf(Set(true, false))
    nondet inS1 = oneOf(Set(true, false))
    nondet inS2 = oneOf(Set(true, false))
    nondet hardR1 = oneOf(Set(true, false))
    nondet nodes = oneOf(Set(3, 5, 6, 12, 16))
    val prom = kvSynthPrefixInvariantFieldAdmissible(valEq, isSc, inS1, inS2, hardR1)
    val byp = softShadowBypassDflashAdmissible(prom, hardR1, nodes, 6)
    all {
      softConstHardForced' = (softConstHardForced or (prom and hardR1)),
      softConstFromSuffix' = (softConstFromSuffix or (prom and (inS1 or inS2))),
      softBypassHardForced' = (softBypassHardForced or (byp and hardR1)),
      ulpViolations' = ulpViolations + (if (prom and hardR1) 1 else 0),
      kvPos' = kvPos,
      dfBasePos' = dfBasePos,
      dfCtxLen' = dfCtxLen,
      dfMaxSpan' = dfMaxSpan,
      promptRebases' = promptRebases,
      lastWaveBatch' = lastWaveBatch,
      lastWaveFields' = lastWaveFields,
      lastShortlistU' = lastShortlistU,
      inramStrided' = inramStrided,
      isRecurrent' = isRecurrent,
      ggBatchCap' = ggBatchCap,
      leanBatchCap' = leanBatchCap,
      coalBatchCap' = coalBatchCap,
    }
  }

  action step = any {
    stepSingleFieldFusedShortlist,
    stepMultiFieldGroupedWave,
    stepPrefixInvariantKvSynthesis,
  }

  val invBatchWithinCap =
    lastWaveBatch <= groupedShortlistFusedBatchCap(inramStrided, ggBatchCap, leanBatchCap, coalBatchCap) and
    lastWaveBatch <= leanBatchCap and
    (lastWaveFields >= 3 or lastWaveBatch <= coalBatchCap)

  val invShortlistBounded = lastShortlistU <= 15
  val invZeroPromptRebase = promptRebases == 0 and dfBasePos == 0
  val invPrefixInvariantSafe =
    (not(softConstHardForced)) and (not(softConstFromSuffix)) and
    (not(softBypassHardForced)) and ulpViolations == 0

  val invAll =
    invBatchWithinCap and invShortlistBounded and invZeroPromptRebase and invPrefixInvariantSafe
}
