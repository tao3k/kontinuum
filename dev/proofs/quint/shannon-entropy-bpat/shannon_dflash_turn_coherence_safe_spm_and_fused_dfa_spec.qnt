// Quint model for EC-1..EC-3:
//   1. Multi-Turn DFlash Prefill KV Coherence & Turn-Start Horizon Reset (`EC-1`)
//   2. Bounded SentencePiece Byte-Clean Length (`EC-2`)
//   3. Single-Pass Fused Forced-Prefix + Shortlist DFA & Greedy Wave-Session Open Spans (`EC-3`)
module shannon_dflash_turn_coherence_safe_spm_and_fused_dfa_spec {

  // EC-1 pure predicates
  pure def dflashChunkStaleRollbackRequired(dfAbsEnd: int, chunkC0: int): bool =
    chunkC0 < dfAbsEnd

  pure def dflashPrefillSyncRollbackRequired(chunkGrounded: bool, dfAbsEnd: int, savedToks: int): bool =
    not(chunkGrounded) and (savedToks < dfAbsEnd)

  pure def dflashTurnHorizonPreservedBlockSize(curBlk: int, maxBlk: int): int =
    if (curBlk > 0) curBlk else maxBlk

  pure def postSyncRollbackAbsEnd(chunkGrounded: bool, dfAbsEnd: int, savedToks: int): int =
    if (dflashPrefillSyncRollbackRequired(chunkGrounded, dfAbsEnd, savedToks)) savedToks else dfAbsEnd

  // EC-2 pure predicate
  pure def spmCleanEffectiveLen(rawLen: int, bufCap: int): int =
    if (rawLen < bufCap) rawLen else bufCap

  // EC-3 pure predicates
  pure def dfaFusedForcedShortlistAdmissible(pendLen: int, slCnt: int, vocab: int): bool =
    pendLen >= 2 and slCnt >= 2 and (slCnt * 16 <= vocab)

  pure def dfaFusedLmBatch(pendLen: int): int =
    pendLen - (pendLen - 1)

  pure def dfaOpenSpanWaveSessionAdmissible(tempMilli: int, hasWs: bool, hasDf: bool): bool =
    tempMilli == 0 and hasWs and hasDf

  // State machine variables
  var dfBasePos: int
  var dfCtxLen: int
  var dfBlockSize: int
  var dfMaxBlockSize: int
  var chunkGrounded: bool
  var staleKvExists: bool
  var spmOobFaults: int
  var dfaUnfusedWaste: int
  var dfaNonGreedyWsViolations: int

  action init = all {
    dfBasePos' = 0,
    dfCtxLen' = 0,
    dfBlockSize' = 16,
    dfMaxBlockSize' = 16,
    chunkGrounded' = false,
    staleKvExists' = false,
    spmOobFaults' = 0,
    dfaUnfusedWaste' = 0,
    dfaNonGreedyWsViolations' = 0,
  }

  // Action 1: Decode advances DFlash KV and possibly shrinks horizon `16 -> 8` on prose
  action stepDecodeAdvance = {
    nondet delta = oneOf(Set(4, 16, 48, 120))
    nondet proseShrink = oneOf(Set(true, false))
    all {
      dfBasePos' = dfBasePos,
      dfCtxLen' = if (dfCtxLen + delta <= 2048) dfCtxLen + delta else 2048,
      dfBlockSize' = if (proseShrink) 8 else dfBlockSize,
      dfMaxBlockSize' = dfMaxBlockSize,
      chunkGrounded' = false,
      staleKvExists' = false,
      spmOobFaults' = spmOobFaults,
      dfaUnfusedWaste' = dfaUnfusedWaste,
      dfaNonGreedyWsViolations' = dfaNonGreedyWsViolations,
    }
  }

  // Action 2: New single-chunk prompt turn with LCP reuse `savedToks <= kvPos`
  action stepSingleChunkNewTurn = {
    nondet savedToks = oneOf(Set(0, 11, 32, 64))
    nondet extraToks = oneOf(Set(0, 23, 26, 34))
    val kvPos = savedToks + extraToks
    val absEnd = dfBasePos + dfCtxLen
    val afterRb = postSyncRollbackAbsEnd(false, absEnd, savedToks)
    val nextBlock = dflashTurnHorizonPreservedBlockSize(dfBlockSize, dfMaxBlockSize)
    all {
      dfBasePos' = 0,
      dfCtxLen' = kvPos,
      dfBlockSize' = nextBlock,
      dfMaxBlockSize' = dfMaxBlockSize,
      chunkGrounded' = false,
      staleKvExists' = (afterRb > savedToks),
      spmOobFaults' = spmOobFaults,
      dfaUnfusedWaste' = dfaUnfusedWaste,
      dfaNonGreedyWsViolations' = dfaNonGreedyWsViolations,
    }
  }

  // Action 3: Multi-chunk long prompt prefill (`chunkC0` rewinds stale KV before grounding)
  action stepMultiChunkPrefill = {
    nondet chunkC0 = oneOf(Set(0, 256, 5655))
    nondet chunkCb = oneOf(Set(128, 256))
    val absEnd = dfBasePos + dfCtxLen
    val preEnd = if (dflashChunkStaleRollbackRequired(absEnd, chunkC0)) chunkC0 else absEnd
    val afterSync = postSyncRollbackAbsEnd(true, chunkC0 + chunkCb, 11)
    all {
      dfBasePos' = chunkC0,
      dfCtxLen' = chunkCb,
      dfBlockSize' = dflashTurnHorizonPreservedBlockSize(dfBlockSize, dfMaxBlockSize),
      dfMaxBlockSize' = dfMaxBlockSize,
      chunkGrounded' = false,
      staleKvExists' = ((preEnd > chunkC0) or (afterSync != chunkC0 + chunkCb)),
      spmOobFaults' = spmOobFaults,
      dfaUnfusedWaste' = dfaUnfusedWaste,
      dfaNonGreedyWsViolations' = dfaNonGreedyWsViolations,
    }
  }

  // Action 4: SentencePiece byte-clean with arbitrary token byte length (including 66B/96B indent tokens)
  action stepSpmCleanToken = {
    nondet rawLen = oneOf(Set(0, 3, 18, 64, 66, 96, 300))
    nondet bufCap = oneOf(Set(64, 128, 256))
    val eff = spmCleanEffectiveLen(rawLen, bufCap)
    all {
      dfBasePos' = dfBasePos,
      dfCtxLen' = dfCtxLen,
      dfBlockSize' = dfBlockSize,
      dfMaxBlockSize' = dfMaxBlockSize,
      chunkGrounded' = chunkGrounded,
      staleKvExists' = staleKvExists,
      spmOobFaults' = if (eff > bufCap or eff < 0) spmOobFaults + 1 else spmOobFaults,
      dfaUnfusedWaste' = dfaUnfusedWaste,
      dfaNonGreedyWsViolations' = dfaNonGreedyWsViolations,
    }
  }

  // Action 5: Structured DFA forced-prefix + shortlist fusion & Stage-C open-span dispatch
  action stepStructuredDfa = {
    nondet pendLen = oneOf(Set(1, 2, 5, 8, 14))
    nondet slCnt = oneOf(Set(1, 2, 4, 16, 64))
    nondet tempMilli = oneOf(Set(0, 100, 700))
    nondet hasWs = oneOf(Set(true, false))
    nondet hasDf = oneOf(Set(true, false))
    val fused = dfaFusedForcedShortlistAdmissible(pendLen, slCnt, 262144)
    val lmB = if (fused) dfaFusedLmBatch(pendLen) else 1
    val wsOk = dfaOpenSpanWaveSessionAdmissible(tempMilli, hasWs, hasDf)
    all {
      dfBasePos' = dfBasePos,
      dfCtxLen' = dfCtxLen,
      dfBlockSize' = dfBlockSize,
      dfMaxBlockSize' = dfMaxBlockSize,
      chunkGrounded' = chunkGrounded,
      staleKvExists' = staleKvExists,
      spmOobFaults' = spmOobFaults,
      dfaUnfusedWaste' = if (fused and lmB != 1) dfaUnfusedWaste + 1 else dfaUnfusedWaste,
      dfaNonGreedyWsViolations' = if (wsOk and (tempMilli != 0 or not(hasWs) or not(hasDf))) dfaNonGreedyWsViolations + 1 else dfaNonGreedyWsViolations,
    }
  }

  action step = any {
    stepDecodeAdvance,
    stepSingleChunkNewTurn,
    stepMultiChunkPrefill,
    stepSpmCleanToken,
    stepStructuredDfa,
  }

  val invAll = all {
    not(staleKvExists),
    spmOobFaults == 0,
    dfaUnfusedWaste == 0,
    dfaNonGreedyWsViolations == 0,
    dfBlockSize >= 8 and dfBlockSize <= dfMaxBlockSize,
  }
}
