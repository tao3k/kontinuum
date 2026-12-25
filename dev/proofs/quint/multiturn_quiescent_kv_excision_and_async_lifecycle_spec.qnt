// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine model for Multi-Turn Quiescent Thought-KV Excision,
// Stream-End KV Position Alignment, Non-Blocking Async Drafter Registration,
// and O(1) Reasoning Parser Fastpath Safety.

module multiturn_quiescent_kv_excision_and_async_lifecycle_spec {
  pure val MAX_SEQ: int = 4096
  pure val SAFE_HEADROOM: int = 64
  pure val CHUNK_CAP: int = 64

  var activeTurns: int
  var hasRec: bool
  var slotId: int
  var kvGen: int
  var gpuPos: int
  var liveKvLen: int
  var lastPromptLen: int
  var lastThinkToks: int
  var lastAnsToks: int
  var excisionActive: bool
  var excisionTargetSlot: int
  var excisionTargetGen: int
  var excisionBasePos: int
  var excisionAnsToks: int
  var excisionDone: int
  var dflashCpuLoading: bool
  var dflashRegistered: bool
  var dflashHoldsTurnGateDuringCpu: bool
  var optionalPrewarmFaulted: bool
  var turnGateHeldByTurn: bool
  var fastpathUsedWithAngleBracket: bool

  pure def kvSyncAlignedPos(rec: bool, pBefore: int, pAfter: int, fedLen: int): int =
    if (pBefore <= pAfter)
      if (pAfter - pBefore <= fedLen) pAfter
      else if (not(rec)) pBefore + fedLen
      else 0
    else if (not(rec)) pAfter
    else 0

  pure def excisionAdmissible(rec: bool, thToks: int, aToks: int, act: int, pBefore: int, slotOk: bool, genOk: bool): bool =
    not(rec) and thToks > 0 and aToks >= 8 and act == 0 and
    (pBefore + aToks <= MAX_SEQ - SAFE_HEADROOM) and slotOk and genOk

  pure def fastpathAdmissible(hintReasoning: bool, partialEmpty: bool, labelDone: bool, hasAngle: bool): bool =
    hintReasoning and partialEmpty and labelDone and not(hasAngle)

  action init = all {
    activeTurns' = 0,
    hasRec' = false,
    slotId' = 1,
    kvGen' = 1,
    gpuPos' = 0,
    liveKvLen' = 0,
    lastPromptLen' = 0,
    lastThinkToks' = 0,
    lastAnsToks' = 0,
    excisionActive' = false,
    excisionTargetSlot' = 1,
    excisionTargetGen' = 1,
    excisionBasePos' = 0,
    excisionAnsToks' = 0,
    excisionDone' = 0,
    dflashCpuLoading' = false,
    dflashRegistered' = false,
    dflashHoldsTurnGateDuringCpu' = false,
    optionalPrewarmFaulted' = false,
    turnGateHeldByTurn' = false,
    fastpathUsedWithAngleBracket' = false,
  }

  // Turn starts: increments activeTurns atomically (preempting any quiescent work).
  action beginTurn = all {
    activeTurns == 0,
    not(turnGateHeldByTurn),
    nondet promptLen = oneOf(Set(30, 128, 512, 1024))
    all {
      activeTurns' = 1,
      turnGateHeldByTurn' = true,
      excisionActive' = false,
      kvGen' = kvGen + 1,
      gpuPos' = promptLen,
      liveKvLen' = promptLen,
      lastPromptLen' = promptLen,
      hasRec' = hasRec,
      slotId' = slotId,
      lastThinkToks' = lastThinkToks,
      lastAnsToks' = lastAnsToks,
      excisionTargetSlot' = excisionTargetSlot,
      excisionTargetGen' = excisionTargetGen,
      excisionBasePos' = excisionBasePos,
      excisionAnsToks' = excisionAnsToks,
      excisionDone' = excisionDone,
      dflashCpuLoading' = dflashCpuLoading,
      dflashRegistered' = dflashRegistered,
      dflashHoldsTurnGateDuringCpu' = false,
      optionalPrewarmFaulted' = optionalPrewarmFaulted,
      fastpathUsedWithAngleBracket' = fastpathUsedWithAngleBracket,
    }
  }

  // Turn completes (possibly with Stage-1 pipeline overshoot > fedLen):
  // aligns gpuPos & liveKvLen cleanly without nuking prompt KV!
  action finishTurn = all {
    activeTurns == 1,
    turnGateHeldByTurn,
    nondet thToks = oneOf(Set(0, 64, 256))
    nondet aToks = oneOf(Set(4, 32, 160, 400))
    nondet overshoot = oneOf(Set(0, 1, 4, 8))
    val fedLen = thToks + aToks
    val rawAfter = lastPromptLen + fedLen + overshoot
    val aligned = kvSyncAlignedPos(hasRec, lastPromptLen, rawAfter, fedLen)
    all {
      activeTurns' = 0,
      turnGateHeldByTurn' = false,
      gpuPos' = aligned,
      liveKvLen' = aligned,
      lastThinkToks' = thToks,
      lastAnsToks' = aToks,
      hasRec' = hasRec,
      slotId' = slotId,
      kvGen' = kvGen,
      lastPromptLen' = lastPromptLen,
      excisionActive' = false,
      excisionTargetSlot' = excisionTargetSlot,
      excisionTargetGen' = excisionTargetGen,
      excisionBasePos' = excisionBasePos,
      excisionAnsToks' = excisionAnsToks,
      excisionDone' = 0,
      dflashCpuLoading' = dflashCpuLoading,
      dflashRegistered' = dflashRegistered,
      dflashHoldsTurnGateDuringCpu' = false,
      optionalPrewarmFaulted' = optionalPrewarmFaulted,
      fastpathUsedWithAngleBracket' = fastpathUsedWithAngleBracket,
    }
  }

  // Start quiescent post-turn thought excision when idle (activeTurns == 0).
  action startQuiescentExcision = all {
    not(excisionActive),
    excisionAdmissible(hasRec, lastThinkToks, lastAnsToks, activeTurns, lastPromptLen, true, true),
    all {
      excisionActive' = true,
      excisionTargetSlot' = slotId,
      excisionTargetGen' = kvGen,
      excisionBasePos' = lastPromptLen,
      excisionAnsToks' = lastAnsToks,
      excisionDone' = 0,
      gpuPos' = lastPromptLen,
      liveKvLen' = lastPromptLen,
      activeTurns' = activeTurns,
      hasRec' = hasRec,
      slotId' = slotId,
      kvGen' = kvGen,
      lastPromptLen' = lastPromptLen,
      lastThinkToks' = lastThinkToks,
      lastAnsToks' = lastAnsToks,
      dflashCpuLoading' = dflashCpuLoading,
      dflashRegistered' = dflashRegistered,
      dflashHoldsTurnGateDuringCpu' = dflashHoldsTurnGateDuringCpu,
      optionalPrewarmFaulted' = optionalPrewarmFaulted,
      turnGateHeldByTurn' = turnGateHeldByTurn,
      fastpathUsedWithAngleBracket' = fastpathUsedWithAngleBracket,
    }
  }

  // Advance one preemptible chunk of quiescent thought excision.
  action stepQuiescentExcisionChunk = all {
    excisionActive,
    activeTurns == 0,
    excisionTargetSlot == slotId,
    excisionTargetGen == kvGen,
    excisionDone < excisionAnsToks,
    val nextDone = if (excisionDone + CHUNK_CAP < excisionAnsToks) excisionDone + CHUNK_CAP else excisionAnsToks
    val nextPos = excisionBasePos + nextDone
    all {
      excisionDone' = nextDone,
      gpuPos' = nextPos,
      liveKvLen' = nextPos,
      excisionActive' = nextDone < excisionAnsToks,
      lastThinkToks' = if (nextDone == excisionAnsToks) 0 else lastThinkToks,
      activeTurns' = activeTurns,
      hasRec' = hasRec,
      slotId' = slotId,
      kvGen' = kvGen,
      lastPromptLen' = lastPromptLen,
      lastAnsToks' = lastAnsToks,
      excisionTargetSlot' = excisionTargetSlot,
      excisionTargetGen' = excisionTargetGen,
      excisionBasePos' = excisionBasePos,
      excisionAnsToks' = excisionAnsToks,
      dflashCpuLoading' = dflashCpuLoading,
      dflashRegistered' = dflashRegistered,
      dflashHoldsTurnGateDuringCpu' = dflashHoldsTurnGateDuringCpu,
      optionalPrewarmFaulted' = optionalPrewarmFaulted,
      turnGateHeldByTurn' = turnGateHeldByTurn,
      fastpathUsedWithAngleBracket' = fastpathUsedWithAngleBracket,
    }
  }

  // Background CPU DFlash preparation (NEVER holds turn gate!).
  action startAsyncDflashCpuLoad = all {
    not(dflashRegistered),
    not(dflashCpuLoading),
    all {
      dflashCpuLoading' = true,
      dflashHoldsTurnGateDuringCpu' = false,
      activeTurns' = activeTurns,
      hasRec' = hasRec,
      slotId' = slotId,
      kvGen' = kvGen,
      gpuPos' = gpuPos,
      liveKvLen' = liveKvLen,
      lastPromptLen' = lastPromptLen,
      lastThinkToks' = lastThinkToks,
      lastAnsToks' = lastAnsToks,
      excisionActive' = excisionActive,
      excisionTargetSlot' = excisionTargetSlot,
      excisionTargetGen' = excisionTargetGen,
      excisionBasePos' = excisionBasePos,
      excisionAnsToks' = excisionAnsToks,
      excisionDone' = excisionDone,
      dflashRegistered' = dflashRegistered,
      optionalPrewarmFaulted' = optionalPrewarmFaulted,
      turnGateHeldByTurn' = turnGateHeldByTurn,
      fastpathUsedWithAngleBracket' = fastpathUsedWithAngleBracket,
    }
  }

  // Register DFlash BEFORE optional prewarm (survives optional prewarm fault!).
  action attachDflashWithOptionalPrewarm = all {
    dflashCpuLoading,
    not(dflashRegistered),
    activeTurns == 0,
    nondet prewarmOk = oneOf(Set(true, false))
    all {
      dflashCpuLoading' = false,
      dflashRegistered' = true,
      optionalPrewarmFaulted' = not(prewarmOk),
      dflashHoldsTurnGateDuringCpu' = false,
      activeTurns' = activeTurns,
      hasRec' = hasRec,
      slotId' = slotId,
      kvGen' = kvGen,
      gpuPos' = gpuPos,
      liveKvLen' = liveKvLen,
      lastPromptLen' = lastPromptLen,
      lastThinkToks' = lastThinkToks,
      lastAnsToks' = lastAnsToks,
      excisionActive' = excisionActive,
      excisionTargetSlot' = excisionTargetSlot,
      excisionTargetGen' = excisionTargetGen,
      excisionBasePos' = excisionBasePos,
      excisionAnsToks' = excisionAnsToks,
      excisionDone' = excisionDone,
      turnGateHeldByTurn' = turnGateHeldByTurn,
      fastpathUsedWithAngleBracket' = fastpathUsedWithAngleBracket,
    }
  }

  // Reasoning parser piece observation checking O(1) fastpath safety.
  action observeReasoningPiece = all {
    activeTurns == 1,
    nondet hintR = oneOf(Set(true, false))
    nondet pEmpty = oneOf(Set(true, false))
    nondet lDone = oneOf(Set(true, false))
    nondet hasAngle = oneOf(Set(true, false))
    val useFast = fastpathAdmissible(hintR, pEmpty, lDone, hasAngle)
    all {
      fastpathUsedWithAngleBracket' = (fastpathUsedWithAngleBracket or (useFast and hasAngle)),
      activeTurns' = activeTurns,
      hasRec' = hasRec,
      slotId' = slotId,
      kvGen' = kvGen,
      gpuPos' = gpuPos,
      liveKvLen' = liveKvLen,
      lastPromptLen' = lastPromptLen,
      lastThinkToks' = lastThinkToks,
      lastAnsToks' = lastAnsToks,
      excisionActive' = excisionActive,
      excisionTargetSlot' = excisionTargetSlot,
      excisionTargetGen' = excisionTargetGen,
      excisionBasePos' = excisionBasePos,
      excisionAnsToks' = excisionAnsToks,
      excisionDone' = excisionDone,
      dflashCpuLoading' = dflashCpuLoading,
      dflashRegistered' = dflashRegistered,
      dflashHoldsTurnGateDuringCpu' = dflashHoldsTurnGateDuringCpu,
      optionalPrewarmFaulted' = optionalPrewarmFaulted,
      turnGateHeldByTurn' = turnGateHeldByTurn,
    }
  }

  // Switch model slot (recurrent vs non-recurrent) when idle.
  action switchSlot = all {
    activeTurns == 0,
    not(excisionActive),
    nondet nextRec = oneOf(Set(true, false))
    all {
      hasRec' = nextRec,
      slotId' = if (nextRec) 2 else 1,
      kvGen' = kvGen + 1,
      gpuPos' = 0,
      liveKvLen' = 0,
      lastPromptLen' = 0,
      lastThinkToks' = 0,
      lastAnsToks' = 0,
      excisionActive' = false,
      excisionTargetSlot' = excisionTargetSlot,
      excisionTargetGen' = excisionTargetGen,
      excisionBasePos' = 0,
      excisionAnsToks' = 0,
      excisionDone' = 0,
      dflashCpuLoading' = false,
      dflashRegistered' = false,
      dflashHoldsTurnGateDuringCpu' = false,
      optionalPrewarmFaulted' = false,
      activeTurns' = activeTurns,
      turnGateHeldByTurn' = turnGateHeldByTurn,
      fastpathUsedWithAngleBracket' = fastpathUsedWithAngleBracket,
    }
  }

  action step = any {
    beginTurn,
    finishTurn,
    startQuiescentExcision,
    stepQuiescentExcisionChunk,
    startAsyncDflashCpuLoad,
    attachDflashWithOptionalPrewarm,
    observeReasoningPiece,
    switchSlot,
  }

  // Core Safety Invariants
  val invKvCoherent: bool = liveKvLen == gpuPos
  val invNoPromptWipeOnNonRec: bool =
    (not(hasRec) and lastPromptLen > 0) implies (liveKvLen >= lastPromptLen)
  val invExcisionRespectsQuiescenceAndNonRec: bool =
    excisionActive implies (not(hasRec) and activeTurns == 0 and excisionDone <= excisionAnsToks)
  val invExcisionPrefixBounded: bool =
    excisionActive implies (gpuPos == excisionBasePos + excisionDone and gpuPos <= MAX_SEQ - SAFE_HEADROOM)
  val invAsyncDflashNeverBlocksTurnGateOnCpu: bool =
    not(dflashHoldsTurnGateDuringCpu)
  val invDflashSurvivesOptionalPrewarmFault: bool =
    optionalPrewarmFaulted implies dflashRegistered
  val invFastpathNeverSkipsAngleBracket: bool =
    not(fastpathUsedWithAngleBracket)

  val safetyInvariant: bool = all {
    invKvCoherent,
    invNoPromptWipeOnNonRec,
    invExcisionRespectsQuiescenceAndNonRec,
    invExcisionPrefixBounded,
    invAsyncDflashNeverBlocksTurnGateOnCpu,
    invDflashSurvivesOptionalPrewarmFault,
    invFastpathNeverSkipsAngleBracket,
  }
}
