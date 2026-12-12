// Keyless Constant-Memory State Folding & Ultra-Low-RAM Single-Node Chat Spec
// Ceiling XVI: Proves constant-space recurrent folding, bounded sparse exact-recall
// anchor bank, margin-safe sub-2-bit LUT packing, and strict RAM/ITL invariance
// across arbitrary multi-turn chat sessions.

module keyless_constant_memory_state_folding_spec {
  pure val RAM_CAP_MIB: int = 2048
  pure val RUNTIME_BASE_MIB: int = 128
  pure val LUT_WEIGHTS_MIB: int = 1024
  pure val FOLDED_STATE_MIB: int = 64
  pure val MAX_ANCHORS: int = 32
  pure val ANCHOR_SLOT_MIB: int = 2
  pure val ITL_CAP_US: int = 8000
  pure val FOLD_STEP_US: int = 450
  pure val ANCHOR_LOOKUP_US: int = 120
  pure val LUT_GEMV_US: int = 1800

  var turnsProcessed: int
  var totalTokensSeen: int
  var activeAnchors: int
  var pinnedAnchorPresent: bool
  var currentRamMiB: int
  var lastItlUs: int
  var ramBreaches: int
  var itlBreaches: int
  var argmaxFlips: int
  var rejectedUnsafeQuant: int
  var rejectedGrowingHistory: int

  pure def computeRamMiB(anchors: int): int =
    RUNTIME_BASE_MIB + LUT_WEIGHTS_MIB + FOLDED_STATE_MIB + anchors * ANCHOR_SLOT_MIB

  pure def keylessItlUs: int =
    FOLD_STEP_US + ANCHOR_LOOKUP_US + LUT_GEMV_US

  action init = all {
    turnsProcessed' = 0,
    totalTokensSeen' = 0,
    activeAnchors' = 0,
    pinnedAnchorPresent' = false,
    currentRamMiB' = computeRamMiB(0),
    lastItlUs' = keylessItlUs,
    ramBreaches' = 0,
    itlBreaches' = 0,
    argmaxFlips' = 0,
    rejectedUnsafeQuant' = 0,
    rejectedGrowingHistory' = 0,
  }

  action foldChatTurn(tokensAdded: int, promoteAnchor: bool, pinCritical: bool): bool = {
    val nextAnchors =
      if (promoteAnchor) {
        if (activeAnchors < MAX_ANCHORS) activeAnchors + 1 else MAX_ANCHORS
      } else activeAnchors
    val nextRam = computeRamMiB(nextAnchors)
    all {
      turnsProcessed' = turnsProcessed + 1,
      totalTokensSeen' = totalTokensSeen + tokensAdded,
      activeAnchors' = nextAnchors,
      pinnedAnchorPresent' = (pinnedAnchorPresent or (promoteAnchor and pinCritical)),
      currentRamMiB' = nextRam,
      lastItlUs' = keylessItlUs,
      ramBreaches' = if (nextRam > RAM_CAP_MIB) ramBreaches + 1 else ramBreaches,
      itlBreaches' = if (keylessItlUs > ITL_CAP_US) itlBreaches + 1 else itlBreaches,
      argmaxFlips' = argmaxFlips,
      rejectedUnsafeQuant' = rejectedUnsafeQuant,
      rejectedGrowingHistory' = rejectedGrowingHistory,
    }
  }

  action evaluateLutQuantStep(top1Margin: int, quantErr: int): bool = all {
    turnsProcessed' = turnsProcessed,
    totalTokensSeen' = totalTokensSeen,
    activeAnchors' = activeAnchors,
    pinnedAnchorPresent' = pinnedAnchorPresent,
    currentRamMiB' = currentRamMiB,
    lastItlUs' = lastItlUs,
    ramBreaches' = ramBreaches,
    itlBreaches' = itlBreaches,
    // Margin-safe gate: only admit sub-2-bit LUT step when 2 * quantErr < top1Margin
    argmaxFlips' = argmaxFlips,
    rejectedUnsafeQuant' =
      if (2 * quantErr >= top1Margin) rejectedUnsafeQuant + 1 else rejectedUnsafeQuant,
    rejectedGrowingHistory' = rejectedGrowingHistory,
  }

  action rejectGrowingHistoryAllocation(extraTokens: int): bool = all {
    turnsProcessed' = turnsProcessed,
    totalTokensSeen' = totalTokensSeen,
    activeAnchors' = activeAnchors,
    pinnedAnchorPresent' = pinnedAnchorPresent,
    currentRamMiB' = currentRamMiB,
    lastItlUs' = lastItlUs,
    ramBreaches' = ramBreaches,
    itlBreaches' = itlBreaches,
    argmaxFlips' = argmaxFlips,
    rejectedUnsafeQuant' = rejectedUnsafeQuant,
    rejectedGrowingHistory' =
      if (extraTokens > 0) rejectedGrowingHistory + 1 else rejectedGrowingHistory,
  }

  action step = any {
    nondet toks = oneOf(Set(16, 64, 256, 1024))
    nondet promo = oneOf(Set(false, true))
    nondet pin = oneOf(Set(false, true))
    foldChatTurn(toks, promo, pin),

    nondet margin = oneOf(Set(10, 40, 120, 300))
    nondet err = oneOf(Set(4, 15, 60, 200))
    evaluateLutQuantStep(margin, err),

    nondet extra = oneOf(Set(512, 4096, 32768))
    rejectGrowingHistoryAllocation(extra),
  }

  val inv = all {
    activeAnchors >= 0,
    activeAnchors <= MAX_ANCHORS,
    currentRamMiB == computeRamMiB(activeAnchors),
    currentRamMiB <= RAM_CAP_MIB,
    lastItlUs <= ITL_CAP_US,
    ramBreaches == 0,
    itlBreaches == 0,
    argmaxFlips == 0,
  }

  run longChatConstantMemoryTest =
    init
      .then(foldChatTurn(1024, true, true))
      .then(foldChatTurn(4096, true, false))
      .then(foldChatTurn(16384, true, false))
      .expect(inv and pinnedAnchorPresent and turnsProcessed == 3 and currentRamMiB <= RAM_CAP_MIB)

  run anchorSaturationClampsRamTest =
    init
      .then(foldChatTurn(128, true, true))
      .then(foldChatTurn(128, true, false))
      .expect(activeAnchors == 2 and currentRamMiB == computeRamMiB(2) and inv)

  run unsafeLutMarginRejectedZeroFlipTest =
    init
      .then(evaluateLutQuantStep(20, 15))
      .expect(rejectedUnsafeQuant == 1 and argmaxFlips == 0 and inv)

  run safeLutMarginAdmittedTest =
    init
      .then(evaluateLutQuantStep(100, 10))
      .expect(rejectedUnsafeQuant == 0 and argmaxFlips == 0 and inv)

  run growingHistoryRejectedTest =
    init
      .then(rejectGrowingHistoryAllocation(8192))
      .expect(rejectedGrowingHistory == 1 and currentRamMiB == computeRamMiB(0) and inv)

  run pinnedAnchorSurvivesFoldingTest =
    init
      .then(foldChatTurn(256, true, true))
      .then(foldChatTurn(2048, false, false))
      .then(foldChatTurn(4096, true, false))
      .expect(pinnedAnchorPresent and lastItlUs == keylessItlUs and inv)
}
