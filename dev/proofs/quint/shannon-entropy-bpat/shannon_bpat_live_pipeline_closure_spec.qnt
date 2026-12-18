// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Live Decode Pipeline Closure Quint Spec & 8 Adversarial Negative Mutants (`SB-17..SB-23`).
// Bound 1-to-1 with:
//   - `dev/proofs/lean/ShannonEntropyBpat/ShannonBpatDecodeOptimality.lean` (`SB-17..SB-23`)
//   - `runtime/epistemic-collapse/features/jacobi-lookahead/shannon-bpat-optimality-policy.ss`
//   - `dev/proofs/attacks/shannon-bpat-decode-optimality-attack.json` (`RED-NEG-SB-11..18`)

module shannon_bpat_live_pipeline_closure_spec {

  pure val EXACT_FLOOR_Q16 = 65536
  pure val ARGMAX_FLOOR_Q16 = 52429
  pure val BKL_FLOOR_Q16 = 45875
  pure val MAX_TAP_ROWS = 448
  pure val STASH_BASE = 448
  pure val STASH_CAP = 64
  pure val TAP_BUF_ROWS = 512

  // SB-17: Mode codes: 0=fallback, 1=indirect-1cb, 2=coalesced-ind-1cb, 3=grouped-gemm-1cb
  pure def expectedDispatchMode(inramReady: bool, splitGu: bool, coalReady: bool,
                                tmpOk: bool, B: int, minGgB: int, resFloorQ16: int): int =
    if (not(inramReady)) 0
    else if (B == 1) 1
    else if (not(splitGu) and coalReady and B >= 2 and B <= 16 and resFloorQ16 < ARGMAX_FLOOR_Q16) 2
    else {
      val effMinGg = if (splitGu and minGgB > 4) 4 else minGgB
      if (B >= effMinGg and tmpOk) 3 else 1
    }

  var splitGu: bool
  var coalReady: bool
  var batchB: int
  var resFloorQ16: int
  var dispatchMode: int
  var dflashTapRegistered: bool
  var dflashTapActive: bool
  var dflashTapDoubleInvoked: bool
  var dflashTapNonDyadic: bool
  var ctxLen: int
  var pendingStash: int
  var targetPos: int
  var lastChunkRows: int
  var lastGroundRows: int
  var thinkDecRk: int
  var spanGuardRk: int
  var inProtectedSpan: bool
  var bridgeEffRk: int
  var mimoStackDepth: int
  var mimoTagEncodesSplit: bool
  var mimoGlobalWipeCount: int
  var lastCommittedRows: int
  var sensorPollRows: int
  var greedyBridgeObserved: bool
  var triParityOk: bool

  action init = all {
    splitGu' = false,
    coalReady' = true,
    batchB' = 1,
    resFloorQ16' = BKL_FLOOR_Q16,
    dispatchMode' = 1,
    dflashTapRegistered' = true,
    dflashTapActive' = true,
    dflashTapDoubleInvoked' = false,
    dflashTapNonDyadic' = false,
    ctxLen' = 23,
    pendingStash' = 0,
    targetPos' = 23,
    lastChunkRows' = 23,
    lastGroundRows' = 23,
    thinkDecRk' = 0,
    spanGuardRk' = 2,
    inProtectedSpan' = false,
    bridgeEffRk' = 0,
    mimoStackDepth' = 1,
    mimoTagEncodesSplit' = true,
    mimoGlobalWipeCount' = 0,
    lastCommittedRows' = 1,
    sensorPollRows' = 1,
    greedyBridgeObserved' = true,
    triParityOk' = true,
  }

  // SB-17 + SB-22 + SB-23: Dispatch a wave under live certificate floor & composable subtag
  action dispatchWave = {
    nondet sg = oneOf(Set(false, true))
    nondet b  = oneOf(Set(1, 4, 8, 12, 16, 32, 64, 1024))
    nondet fl = oneOf(Set(BKL_FLOOR_Q16, ARGMAX_FLOOR_Q16, EXACT_FLOOR_Q16))
    nondet dp = oneOf(Set(0, 1, 2))
    nondet rawAcc = oneOf(Set(1, 2, 3, 4, 8))
    val accN = if (rawAcc <= b) rawAcc else b
    val cr = not(sg)
    val md = expectedDispatchMode(true, sg, cr, true, b, 8, fl)
    val nd = b > MAX_TAP_ROWS
    all {
      splitGu' = sg,
      coalReady' = cr,
      batchB' = b,
      resFloorQ16' = fl,
      dispatchMode' = md,
      dflashTapNonDyadic' = nd,
      dflashTapRegistered' = dflashTapRegistered,
      dflashTapActive' = dflashTapActive,
      dflashTapDoubleInvoked' = dflashTapDoubleInvoked,
      ctxLen' = ctxLen,
      pendingStash' = pendingStash,
      targetPos' = targetPos,
      lastChunkRows' = lastChunkRows,
      lastGroundRows' = lastGroundRows,
      thinkDecRk' = thinkDecRk,
      spanGuardRk' = spanGuardRk,
      inProtectedSpan' = inProtectedSpan,
      bridgeEffRk' = bridgeEffRk,
      mimoStackDepth' = dp,
      mimoTagEncodesSplit' = true,
      mimoGlobalWipeCount' = 0,
      lastCommittedRows' = accN,
      sensorPollRows' = accN,
      greedyBridgeObserved' = true,
      triParityOk' = true,
    }
  }

  // SB-18: C4 rewriter stack sync preserves registered DFlash post-op tap without double invoke
  action c4SyncPreservingTap = all {
    dflashTapRegistered' = dflashTapRegistered,
    dflashTapActive' = dflashTapRegistered,
    dflashTapDoubleInvoked' = false,
    splitGu' = splitGu, coalReady' = coalReady, batchB' = batchB,
    resFloorQ16' = resFloorQ16, dispatchMode' = dispatchMode,
    dflashTapNonDyadic' = dflashTapNonDyadic,
    ctxLen' = ctxLen, pendingStash' = pendingStash, targetPos' = targetPos,
    lastChunkRows' = lastChunkRows, lastGroundRows' = lastGroundRows,
    thinkDecRk' = thinkDecRk, spanGuardRk' = spanGuardRk,
    inProtectedSpan' = inProtectedSpan, bridgeEffRk' = bridgeEffRk,
    mimoStackDepth' = mimoStackDepth, mimoTagEncodesSplit' = mimoTagEncodesSplit,
    mimoGlobalWipeCount' = mimoGlobalWipeCount,
    lastCommittedRows' = lastCommittedRows, sensorPollRows' = sensorPollRows,
    greedyBridgeObserved' = greedyBridgeObserved, triParityOk' = triParityOk,
  }

  // SB-20: Lazy B=1 stash blit into disjoint [448..511] (flushes if full)
  action lazyStashB1Step = {
    val willFlush = pendingStash + 1 >= STASH_CAP
    val nextCtx = if (willFlush) ctxLen + pendingStash + 1 else ctxLen
    val nextPend = if (willFlush) 0 else pendingStash + 1
    all {
      ctxLen' = nextCtx,
      pendingStash' = nextPend,
      targetPos' = targetPos + 1,
      splitGu' = splitGu, coalReady' = coalReady, batchB' = 1,
      resFloorQ16' = resFloorQ16, dispatchMode' = 1,
      dflashTapRegistered' = dflashTapRegistered, dflashTapActive' = dflashTapActive,
      dflashTapDoubleInvoked' = dflashTapDoubleInvoked, dflashTapNonDyadic' = false,
      lastChunkRows' = lastChunkRows, lastGroundRows' = lastGroundRows,
      thinkDecRk' = thinkDecRk, spanGuardRk' = spanGuardRk,
      inProtectedSpan' = inProtectedSpan, bridgeEffRk' = bridgeEffRk,
      mimoStackDepth' = mimoStackDepth, mimoTagEncodesSplit' = mimoTagEncodesSplit,
      mimoGlobalWipeCount' = mimoGlobalWipeCount,
      lastCommittedRows' = 1, sensorPollRows' = 1,
      greedyBridgeObserved' = true, triParityOk' = true,
    }
  }

  // SB-20: Batched single-CB flush right before DFlash propose-tree!
  action flushPendingStash = all {
    ctxLen' = ctxLen + pendingStash,
    pendingStash' = 0,
    targetPos' = targetPos,
    splitGu' = splitGu, coalReady' = coalReady, batchB' = batchB,
    resFloorQ16' = resFloorQ16, dispatchMode' = dispatchMode,
    dflashTapRegistered' = dflashTapRegistered, dflashTapActive' = dflashTapActive,
    dflashTapDoubleInvoked' = dflashTapDoubleInvoked, dflashTapNonDyadic' = dflashTapNonDyadic,
    lastChunkRows' = lastChunkRows, lastGroundRows' = lastGroundRows,
    thinkDecRk' = thinkDecRk, spanGuardRk' = spanGuardRk,
    inProtectedSpan' = inProtectedSpan, bridgeEffRk' = bridgeEffRk,
    mimoStackDepth' = mimoStackDepth, mimoTagEncodesSplit' = mimoTagEncodesSplit,
    mimoGlobalWipeCount' = mimoGlobalWipeCount,
    lastCommittedRows' = lastCommittedRows, sensorPollRows' = sensorPollRows,
    greedyBridgeObserved' = greedyBridgeObserved, triParityOk' = triParityOk,
  }

  // SB-19 + SB-21: New turn prefill (short or 4K chunked) + bridge init preserving think-oopp cert
  action beginTurnPrefillAndBridge = {
    nondet lchunk = oneOf(Set(15, 23, 228, 448, 1024))
    nondet decRk  = oneOf(Set(0, 1, 2))
    nondet prot   = oneOf(Set(false, true))
    val gRows = if (lchunk <= MAX_TAP_ROWS) lchunk else MAX_TAP_ROWS
    val bInit = if (prot and spanGuardRk > decRk) spanGuardRk else decRk
    val fl    = if (bInit >= 2) EXACT_FLOOR_Q16 else if (bInit == 1) ARGMAX_FLOOR_Q16 else BKL_FLOOR_Q16
    all {
      lastChunkRows' = lchunk,
      lastGroundRows' = gRows,
      ctxLen' = gRows,
      pendingStash' = 0,
      targetPos' = gRows,
      thinkDecRk' = decRk,
      inProtectedSpan' = prot,
      bridgeEffRk' = bInit,
      resFloorQ16' = fl,
      batchB' = lchunk,
      dispatchMode' = expectedDispatchMode(true, splitGu, coalReady, true, lchunk, 8, fl),
      dflashTapNonDyadic' = lchunk > MAX_TAP_ROWS,
      splitGu' = splitGu, coalReady' = coalReady,
      dflashTapRegistered' = dflashTapRegistered, dflashTapActive' = dflashTapActive,
      dflashTapDoubleInvoked' = dflashTapDoubleInvoked, spanGuardRk' = spanGuardRk,
      mimoStackDepth' = mimoStackDepth, mimoTagEncodesSplit' = mimoTagEncodesSplit,
      mimoGlobalWipeCount' = mimoGlobalWipeCount,
      lastCommittedRows' = 1, sensorPollRows' = 1,
      greedyBridgeObserved' = true, triParityOk' = true,
    }
  }

  action step = any {
    dispatchWave,
    c4SyncPreservingTap,
    lazyStashB1Step,
    flushPendingStash,
    beginTurnPrefillAndBridge,
  }

  // === Formal Invariants (`SB-17..SB-23`) ===
  val invSb17CertDispatch =
    dispatchMode == expectedDispatchMode(true, splitGu, coalReady, true, batchB, 8, resFloorQ16)

  val invSb18C4TapPreserved =
    (dflashTapRegistered implies dflashTapActive) and not(dflashTapDoubleInvoked)

  val invSb19DyadicAndBoundedGround =
    (dflashTapNonDyadic == (batchB > MAX_TAP_ROWS)) and
    (lastGroundRows <= lastChunkRows) and (lastGroundRows <= MAX_TAP_ROWS)

  val invSb20LazyStashFifo =
    (ctxLen + pendingStash == targetPos) and
    (pendingStash <= STASH_CAP) and
    (MAX_TAP_ROWS <= STASH_BASE) and (STASH_BASE + STASH_CAP <= TAP_BUF_ROWS)

  val invSb21BridgePreservesThinkCert =
    bridgeEffRk == (if (inProtectedSpan and spanGuardRk > thinkDecRk) spanGuardRk else thinkDecRk)

  val invSb22MimoSplitZeroWipe =
    (mimoStackDepth >= 0) and mimoTagEncodesSplit and (mimoGlobalWipeCount == 0)

  val invSb23GreedyClosedLoop =
    (lastCommittedRows >= 1) and (lastCommittedRows <= batchB) and
    (sensorPollRows == lastCommittedRows) and
    greedyBridgeObserved and triParityOk

  val invAll = all {
    invSb17CertDispatch,
    invSb18C4TapPreserved,
    invSb19DyadicAndBoundedGround,
    invSb20LazyStashFifo,
    invSb21BridgePreservesThinkCert,
    invSb22MimoSplitZeroWipe,
    invSb23GreedyClosedLoop,
  }

  // === 8 Adversarial Negative Mutants (`M11..M18` — MUST all be killed!) ===

  // M11: Hardcode Grouped-GEMM Exact on BoundedKl B=8 (forfeits 1.48x Wave-Union Free-Ride!)
  action m11_inramHardcodeExact = all {
    splitGu' = false, coalReady' = true, batchB' = 8,
    resFloorQ16' = BKL_FLOOR_Q16, dispatchMode' = 3,
    dflashTapRegistered' = dflashTapRegistered, dflashTapActive' = dflashTapActive,
    dflashTapDoubleInvoked' = dflashTapDoubleInvoked, dflashTapNonDyadic' = false,
    ctxLen' = ctxLen, pendingStash' = pendingStash, targetPos' = targetPos,
    lastChunkRows' = lastChunkRows, lastGroundRows' = lastGroundRows,
    thinkDecRk' = thinkDecRk, spanGuardRk' = spanGuardRk,
    inProtectedSpan' = inProtectedSpan, bridgeEffRk' = bridgeEffRk,
    mimoStackDepth' = mimoStackDepth, mimoTagEncodesSplit' = mimoTagEncodesSplit,
    mimoGlobalWipeCount' = mimoGlobalWipeCount,
    lastCommittedRows' = 1, sensorPollRows' = 1,
    greedyBridgeObserved' = true, triParityOk' = true,
  }
  action stepM11 = any { step, m11_inramHardcodeExact }

  // M12: c4-rewriter-stack-sync! restores stale external-post-op = #f, wiping dflash-mtap
  action m12_c4SyncWipesDflashTap = all {
    dflashTapRegistered' = true, dflashTapActive' = false, dflashTapDoubleInvoked' = false,
    splitGu' = splitGu, coalReady' = coalReady, batchB' = batchB,
    resFloorQ16' = resFloorQ16, dispatchMode' = dispatchMode,
    dflashTapNonDyadic' = dflashTapNonDyadic,
    ctxLen' = ctxLen, pendingStash' = pendingStash, targetPos' = targetPos,
    lastChunkRows' = lastChunkRows, lastGroundRows' = lastGroundRows,
    thinkDecRk' = thinkDecRk, spanGuardRk' = spanGuardRk,
    inProtectedSpan' = inProtectedSpan, bridgeEffRk' = bridgeEffRk,
    mimoStackDepth' = mimoStackDepth, mimoTagEncodesSplit' = mimoTagEncodesSplit,
    mimoGlobalWipeCount' = mimoGlobalWipeCount,
    lastCommittedRows' = lastCommittedRows, sensorPollRows' = sensorPollRows,
    greedyBridgeObserved' = greedyBridgeObserved, triParityOk' = triParityOk,
  }
  action stepM12 = any { step, m12_c4SyncWipesDflashTap }

  // M13: Unconditional mark-nd! on B=53 <= 448 causes +31..62 tape misses/turn
  action m13_dflashTapNonDyadicThrash = all {
    batchB' = 53, dflashTapNonDyadic' = true,
    splitGu' = splitGu, coalReady' = coalReady,
    resFloorQ16' = resFloorQ16,
    dispatchMode' = expectedDispatchMode(true, splitGu, coalReady, true, 53, 8, resFloorQ16),
    dflashTapRegistered' = dflashTapRegistered, dflashTapActive' = dflashTapActive,
    dflashTapDoubleInvoked' = dflashTapDoubleInvoked,
    ctxLen' = ctxLen, pendingStash' = pendingStash, targetPos' = targetPos,
    lastChunkRows' = lastChunkRows, lastGroundRows' = lastGroundRows,
    thinkDecRk' = thinkDecRk, spanGuardRk' = spanGuardRk,
    inProtectedSpan' = inProtectedSpan, bridgeEffRk' = bridgeEffRk,
    mimoStackDepth' = mimoStackDepth, mimoTagEncodesSplit' = mimoTagEncodesSplit,
    mimoGlobalWipeCount' = mimoGlobalWipeCount,
    lastCommittedRows' = 1, sensorPollRows' = 1,
    greedyBridgeObserved' = true, triParityOk' = true,
  }
  action stepM13 = any { step, m13_dflashTapNonDyadicThrash }

  // M14: Skipping B=1 ground without stashing causes ctxLen + pendingStash != targetPos
  action m14_dflashStashPositionDrift = all {
    ctxLen' = ctxLen, pendingStash' = pendingStash, targetPos' = targetPos + 1,
    splitGu' = splitGu, coalReady' = coalReady, batchB' = batchB,
    resFloorQ16' = resFloorQ16, dispatchMode' = dispatchMode,
    dflashTapRegistered' = dflashTapRegistered, dflashTapActive' = dflashTapActive,
    dflashTapDoubleInvoked' = dflashTapDoubleInvoked, dflashTapNonDyadic' = dflashTapNonDyadic,
    lastChunkRows' = lastChunkRows, lastGroundRows' = lastGroundRows,
    thinkDecRk' = thinkDecRk, spanGuardRk' = spanGuardRk,
    inProtectedSpan' = inProtectedSpan, bridgeEffRk' = bridgeEffRk,
    mimoStackDepth' = mimoStackDepth, mimoTagEncodesSplit' = mimoTagEncodesSplit,
    mimoGlobalWipeCount' = mimoGlobalWipeCount,
    lastCommittedRows' = lastCommittedRows, sensorPollRows' = sensorPollRows,
    greedyBridgeObserved' = greedyBridgeObserved, triParityOk' = triParityOk,
  }
  action stepM14 = any { step, m14_dflashStashPositionDrift }

  // M15: entropy-certificate-bridge-reset! clobbers think-oopp BoundedKl (0) back to ZeroUlpExact (2)
  action m15_bridgeClobbersThinkCert = all {
    thinkDecRk' = 0, inProtectedSpan' = false, bridgeEffRk' = 2,
    splitGu' = splitGu, coalReady' = coalReady, batchB' = batchB,
    resFloorQ16' = resFloorQ16, dispatchMode' = dispatchMode,
    dflashTapRegistered' = dflashTapRegistered, dflashTapActive' = dflashTapActive,
    dflashTapDoubleInvoked' = dflashTapDoubleInvoked, dflashTapNonDyadic' = dflashTapNonDyadic,
    ctxLen' = ctxLen, pendingStash' = pendingStash, targetPos' = targetPos,
    lastChunkRows' = lastChunkRows, lastGroundRows' = lastGroundRows,
    spanGuardRk' = spanGuardRk,
    mimoStackDepth' = mimoStackDepth, mimoTagEncodesSplit' = mimoTagEncodesSplit,
    mimoGlobalWipeCount' = mimoGlobalWipeCount,
    lastCommittedRows' = lastCommittedRows, sensorPollRows' = sensorPollRows,
    greedyBridgeObserved' = greedyBridgeObserved, triParityOk' = triParityOk,
  }
  action stepM15 = any { step, m15_bridgeClobbersThinkCert }

  // M16: Buried mimo-flash (depth=1 under certified-super32) falls back to global tape wipe (+1,333 misses!)
  action m16_mimoSplitGlobalWipe = all {
    mimoStackDepth' = 1, mimoTagEncodesSplit' = true, mimoGlobalWipeCount' = 1,
    splitGu' = splitGu, coalReady' = coalReady, batchB' = batchB,
    resFloorQ16' = resFloorQ16, dispatchMode' = dispatchMode,
    dflashTapRegistered' = dflashTapRegistered, dflashTapActive' = dflashTapActive,
    dflashTapDoubleInvoked' = dflashTapDoubleInvoked, dflashTapNonDyadic' = dflashTapNonDyadic,
    ctxLen' = ctxLen, pendingStash' = pendingStash, targetPos' = targetPos,
    lastChunkRows' = lastChunkRows, lastGroundRows' = lastGroundRows,
    thinkDecRk' = thinkDecRk, spanGuardRk' = spanGuardRk,
    inProtectedSpan' = inProtectedSpan, bridgeEffRk' = bridgeEffRk,
    lastCommittedRows' = lastCommittedRows, sensorPollRows' = sensorPollRows,
    greedyBridgeObserved' = greedyBridgeObserved, triParityOk' = triParityOk,
  }
  action stepM16 = any { step, m16_mimoSplitGlobalWipe }

  // M17: Polling all batchB=8 speculative rows (instead of nAcc=3 committed rows) poisons min_margin
  action m17_rejectedDraftMarginPoison = all {
    batchB' = 8, lastCommittedRows' = 3, sensorPollRows' = 8,
    greedyBridgeObserved' = true, triParityOk' = true,
    splitGu' = splitGu, coalReady' = coalReady, resFloorQ16' = resFloorQ16,
    dispatchMode' = expectedDispatchMode(true, splitGu, coalReady, true, 8, 8, resFloorQ16),
    dflashTapRegistered' = dflashTapRegistered, dflashTapActive' = dflashTapActive,
    dflashTapDoubleInvoked' = dflashTapDoubleInvoked, dflashTapNonDyadic' = false,
    ctxLen' = ctxLen, pendingStash' = pendingStash, targetPos' = targetPos,
    lastChunkRows' = lastChunkRows, lastGroundRows' = lastGroundRows,
    thinkDecRk' = thinkDecRk, spanGuardRk' = spanGuardRk,
    inProtectedSpan' = inProtectedSpan, bridgeEffRk' = bridgeEffRk,
    mimoStackDepth' = mimoStackDepth, mimoTagEncodesSplit' = mimoTagEncodesSplit,
    mimoGlobalWipeCount' = mimoGlobalWipeCount,
  }
  action stepM17 = any { step, m17_rejectedDraftMarginPoison }

  // M18: Unpolled greedy wave or unsynced </think> close breaks tri-parity & traps answer phase
  action m18_greedyUnpolledTriParityDrift = all {
    greedyBridgeObserved' = false, triParityOk' = false,
    splitGu' = splitGu, coalReady' = coalReady, batchB' = batchB,
    resFloorQ16' = resFloorQ16, dispatchMode' = dispatchMode,
    dflashTapRegistered' = dflashTapRegistered, dflashTapActive' = dflashTapActive,
    dflashTapDoubleInvoked' = dflashTapDoubleInvoked, dflashTapNonDyadic' = dflashTapNonDyadic,
    ctxLen' = ctxLen, pendingStash' = pendingStash, targetPos' = targetPos,
    lastChunkRows' = lastChunkRows, lastGroundRows' = lastGroundRows,
    thinkDecRk' = thinkDecRk, spanGuardRk' = spanGuardRk,
    inProtectedSpan' = inProtectedSpan, bridgeEffRk' = bridgeEffRk,
    mimoStackDepth' = mimoStackDepth, mimoTagEncodesSplit' = mimoTagEncodesSplit,
    mimoGlobalWipeCount' = mimoGlobalWipeCount,
    lastCommittedRows' = lastCommittedRows, sensorPollRows' = sensorPollRows,
  }
  action stepM18 = any { step, m18_greedyUnpolledTriParityDrift }
}
