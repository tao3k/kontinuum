// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Model-checked state machine & 10-mutant adversarial suite for vLLM/SGLang-aligned
// SRFI-226 Delimited-Control + SRFI-230 Wait-Free Atomic Streaming ReasoningParser.

module delimited_streaming_reasoning_spec {

  val PHASE_INIT = 0
  val PHASE_REASONING = 1
  val PHASE_CONTENT = 2
  val PHASE_DONE = 3
  val FIXNUM_CEILING60 = 1152921504606846976

  pure def packStreamWord60(ph: int, canc: int, ep: int, rCnt: int, cCnt: int): int =
    (ph % 4) + (canc % 2) * 4 + (ep % 4096) * 8 +
    (rCnt % 16777216) * 32768 + (cCnt % 2097152) * 549755813888

  pure def tenantAffected(abortedTag: int, targetTag: int, sharedSlot: bool): bool =
    sharedSlot or abortedTag == targetTag

  pure def phaseTransitionValid(cur: int, nxt: int): bool =
    cur <= nxt and nxt <= PHASE_DONE

  pure def eofPromotesFallback(allowFb: bool, contentEmitted: int, reasoningBuf: int): bool =
    allowFb and contentEmitted == 0 and reasoningBuf > 0

  pure def postCloseEosBlocked(inThink: bool, ansEmitted: int, candIsEos: bool): bool =
    not(inThink) and ansEmitted == 0 and candIsEos

  pure def naturalForkAllowed(strategyCode: int): bool =
    strategyCode == 1

  var phase: int
  var cancelled: int
  var reasoningEmitted: int
  var contentEmitted: int
  var trailingAfterCancel: int
  var handleClosed: int
  var mutexAcquires: int
  var extraGpuWaves: int

  action init = all {
    phase' = PHASE_INIT,
    cancelled' = 0,
    reasoningEmitted' = 0,
    contentEmitted' = 0,
    trailingAfterCancel' = 0,
    handleClosed' = 0,
    mutexAcquires' = 0,
    extraGpuWaves' = 0,
  }

  action stepEnterReasoning = all {
    phase == PHASE_INIT,
    cancelled == 0,
    phase' = PHASE_REASONING,
    cancelled' = 0,
    reasoningEmitted' = reasoningEmitted + 1,
    contentEmitted' = contentEmitted,
    trailingAfterCancel' = 0,
    handleClosed' = 0,
    mutexAcquires' = mutexAcquires,
    extraGpuWaves' = extraGpuWaves,
  }

  action stepEmitReasoning = all {
    phase == PHASE_REASONING,
    cancelled == 0,
    phase' = PHASE_REASONING,
    cancelled' = 0,
    reasoningEmitted' = reasoningEmitted + 1,
    contentEmitted' = contentEmitted,
    trailingAfterCancel' = 0,
    handleClosed' = 0,
    mutexAcquires' = mutexAcquires,
    extraGpuWaves' = extraGpuWaves,
  }

  action stepCloseThinkToContent = all {
    phase == PHASE_INIT or phase == PHASE_REASONING,
    cancelled == 0,
    phase' = PHASE_CONTENT,
    cancelled' = 0,
    reasoningEmitted' = reasoningEmitted,
    contentEmitted' = contentEmitted + 1,
    trailingAfterCancel' = 0,
    handleClosed' = 0,
    mutexAcquires' = mutexAcquires,
    extraGpuWaves' = extraGpuWaves,
  }

  action stepEmitContent = all {
    phase == PHASE_CONTENT,
    cancelled == 0,
    phase' = PHASE_CONTENT,
    cancelled' = 0,
    reasoningEmitted' = reasoningEmitted,
    contentEmitted' = contentEmitted + 1,
    trailingAfterCancel' = 0,
    handleClosed' = 0,
    mutexAcquires' = mutexAcquires,
    extraGpuWaves' = extraGpuWaves,
  }

  // SRFI-230 atomic disconnect -> immediate SRFI-226 abort-current-continuation + finally close
  action stepClientDisconnectAbort = all {
    phase != PHASE_DONE,
    cancelled == 0,
    phase' = PHASE_DONE,
    cancelled' = 1,
    reasoningEmitted' = reasoningEmitted,
    contentEmitted' = contentEmitted,
    trailingAfterCancel' = 0,
    handleClosed' = 1,
    mutexAcquires' = mutexAcquires,
    extraGpuWaves' = extraGpuWaves,
  }

  // Normal EOF finalization with vLLM gemma4_utils fallback promotion when content == 0
  action stepFinalizeEof = all {
    phase != PHASE_DONE,
    cancelled == 0,
    val promoted = if (eofPromotesFallback(true, contentEmitted, reasoningEmitted)) reasoningEmitted else 0
    all {
      phase' = PHASE_DONE,
      cancelled' = 0,
      reasoningEmitted' = reasoningEmitted,
      contentEmitted' = contentEmitted + promoted,
      trailingAfterCancel' = 0,
      handleClosed' = 1,
      mutexAcquires' = mutexAcquires,
      extraGpuWaves' = extraGpuWaves,
    }
  }

  action step = any {
    stepEnterReasoning,
    stepEmitReasoning,
    stepCloseThinkToContent,
    stepEmitContent,
    stepClientDisconnectAbort,
    stepFinalizeEof,
  }

  val invPhaseBounds = phase >= PHASE_INIT and phase <= PHASE_DONE
  val invAbortClean = (cancelled == 1) implies (trailingAfterCancel == 0 and handleClosed == 1 and phase == PHASE_DONE)
  val invEofFallbackNonEmpty =
    (phase == PHASE_DONE and cancelled == 0 and reasoningEmitted > 0) implies (contentEmitted > 0)
  val invWaitFreeZeroOverhead = mutexAcquires == 0 and extraGpuWaves == 0

  val invAllSafe = all {
    invPhaseBounds,
    invAbortClean,
    invEofFallbackNonEmpty,
    invWaitFreeZeroOverhead,
  }

  // 14 Adversarial Mutants (Every mutant MUST be killed)
  val invMutant1PhaseReopensThink = phaseTransitionValid(PHASE_CONTENT, PHASE_REASONING)
  val invMutant2DoneRevertsToContent = phaseTransitionValid(PHASE_DONE, PHASE_CONTENT)
  val invMutant3FallbackSkippedWhenContentZero = not(eofPromotesFallback(true, 0, 112))
  val invMutant4FallbackFiresWhenContentPresent = eofPromotesFallback(true, 50, 112)
  val invMutant5PostCloseEosLeaksEmptyAnswer = not(postCloseEosBlocked(false, 0, true))
  val invMutant6NaturalEosBlockedAfterAnswer = postCloseEosBlocked(false, 10, true)
  val invMutant7NaturalForkHijacksDefaultChat = naturalForkAllowed(0)
  val invMutant8OptInNaturalForkDenied = not(naturalForkAllowed(1))
  val invMutant9PhaseOverflowsLattice = phaseTransitionValid(PHASE_DONE, 4)
  val invMutant10FallbackPromotesZeroBuffer = eofPromotesFallback(true, 0, 0)
  // M11: 60-bit SRFI-230 control word overflows Gambit fixnum ceiling 2^60
  val invMutant11ControlWord60Overflows = packStreamWord60(3, 1, 4095, 16777215, 2097151) >= FIXNUM_CEILING60
  // M12: Shared mutable callback slot causes Tenant A abort to clobber Tenant B
  val invMutant12SharedSlotClobbersSiblingTenant = not(tenantAffected(1, 2, true))
  // M13: Per-fiber SRFI-226 prompt tag abort leaks collateral damage to distinct Tenant B
  val invMutant13PerFiberAbortHurtsSiblingTenant = tenantAffected(1, 2, false)
  // M14: Per-fiber SRFI-226 prompt tag abort fails to cancel its own Tenant A
  val invMutant14PerFiberAbortMissesSelf = not(tenantAffected(1, 1, false))
}
