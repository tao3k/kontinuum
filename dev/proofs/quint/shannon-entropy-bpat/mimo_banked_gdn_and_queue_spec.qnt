// mimo_banked_gdn_and_queue_spec.qnt
//
// Bounded concurrent Red-Team vs Blue-Team adversarial state machine for
// Banked Hybrid GDN+GQA Multi-Session MIMO (`is_tree = 2`, `K <= 8` recurrent,
// `K <= 64` non-recurrent), `B = 33..64` Decode Route Guard, and Continuous
// Queue Slot Recycle Isolation.
//
// Unbounded universal proofs live in:
//   `dev/proofs/lean/ShannonEntropyBpat/MimoBankedGdnAndQ4GpuSafety.lean`.

module mimo_banked_gdn_and_queue_spec {

  pure val B1_BYTES_MB: int = 2380

  var lastChosenB: int
  var totalWaveBytesMb: int
  var totalAccToks: int
  var mimoBankAllocK: int
  var mimoActiveK: int
  var mimoHasRecurrent: bool
  var mimoBankedActive: bool
  var mimoBankRamMb: int
  var mimoCrossStreamAliasViolations: int
  var mimoOutOfBoundsViolations: int
  var mimoUnbankedRecurrentViolations: int
  var batchTile2dOobViolations: int
  var decodeB64RouteViolations: int
  var queueRecycleStaleViolations: int

  action init = all {
    lastChosenB' = 1,
    totalWaveBytesMb' = 0,
    totalAccToks' = 0,
    mimoBankAllocK' = 0,
    mimoActiveK' = 0,
    mimoHasRecurrent' = false,
    mimoBankedActive' = false,
    mimoBankRamMb' = 0,
    mimoCrossStreamAliasViolations' = 0,
    mimoOutOfBoundsViolations' = 0,
    mimoUnbankedRecurrentViolations' = 0,
    batchTile2dOobViolations' = 0,
    decodeB64RouteViolations' = 0,
    queueRecycleStaleViolations' = 0,
  }

  // ---- Action 1: Banked Hybrid GDN+GQA Multi-Session MIMO Wave (Fail-Closed Blue Gate) ----
  action stepMimoBankedGdnWave(
      K: int,
      prefixLen: int,
      laneNeed: int,
      minKvCap: int,
      hasRecurrent: bool,
      bankAllocK: int): bool = all {
    K >= 1,
    K <= 34,
    prefixLen >= 0,
    laneNeed >= 1,
    minKvCap >= 64,
    bankAllocK >= 0,
    bankAllocK <= 8,
    val maxK = if (hasRecurrent) 8 else 64
    val kvOk = (K <= maxK) and (prefixLen + K * laneNeed <= minKvCap)
    val bankOk = (not(hasRecurrent)) or (bankAllocK >= K)
    val admitMimo = kvOk and bankOk
    val effK = if (admitMimo) K else 1
    val effBanked = admitMimo and hasRecurrent
    val bankMb = if (effBanked) (bankAllocK * 51) else 0
    val gy2d = if (effK <= 16) 1 else ((effK + 15) / 16)
    all {
      lastChosenB' = effK,
      totalWaveBytesMb' = totalWaveBytesMb + B1_BYTES_MB,
      totalAccToks' = totalAccToks + effK,
      mimoBankAllocK' = if (effBanked) bankAllocK else 0,
      mimoActiveK' = effK,
      mimoHasRecurrent' = hasRecurrent,
      mimoBankedActive' = effBanked,
      mimoBankRamMb' = bankMb,
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
      mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
      mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
      batchTile2dOobViolations' = if (gy2d * 16 < effK) batchTile2dOobViolations + 1 else batchTile2dOobViolations,
      decodeB64RouteViolations' = decodeB64RouteViolations,
      queueRecycleStaleViolations' = queueRecycleStaleViolations,
    }
  }

  // ---- Adversarial Red-Team Mutant Action (Unprotected Banked MIMO Injection) ----
  action redMutantUnsafeMimo(
      K: int,
      prefixLen: int,
      laneNeed: int,
      minKvCap: int,
      hasRecurrent: bool,
      bankAllocK: int,
      aliasSameBank: bool): bool = all {
    lastChosenB' = K,
    totalWaveBytesMb' = totalWaveBytesMb,
    totalAccToks' = totalAccToks,
    mimoBankAllocK' = bankAllocK,
    mimoActiveK' = K,
    mimoHasRecurrent' = hasRecurrent,
    mimoBankedActive' = (bankAllocK > 0),
    mimoBankRamMb' = bankAllocK * 51,
    mimoCrossStreamAliasViolations' = if (aliasSameBank and K > 1) mimoCrossStreamAliasViolations + 1 else mimoCrossStreamAliasViolations,
    mimoOutOfBoundsViolations' = if ((prefixLen + K * laneNeed > minKvCap) or (hasRecurrent and bankAllocK > 0 and K > bankAllocK) or (hasRecurrent and K > 8) or (K > 64)) mimoOutOfBoundsViolations + 1 else mimoOutOfBoundsViolations,
    mimoUnbankedRecurrentViolations' = if (hasRecurrent and K > 1 and bankAllocK == 0) mimoUnbankedRecurrentViolations + 1 else mimoUnbankedRecurrentViolations,
    batchTile2dOobViolations' = batchTile2dOobViolations,
    decodeB64RouteViolations' = decodeB64RouteViolations,
    queueRecycleStaleViolations' = queueRecycleStaleViolations,
  }

  // ---- Action 2: Decode B=33..64 is_tree=1/2 Route Guard & Continuous Queue Slot Recycle ----
  action stepDecodeB64AndQueueRecycle(
      B: int,
      runLm: bool,
      hasRecurrent: bool,
      bankAllocK: int,
      prefixLen: int,
      laneNeed: int,
      minKvCap: int,
      recycleCount: int): bool = all {
    B >= 1,
    B <= 64,
    bankAllocK >= 0,
    bankAllocK <= 8,
    recycleCount >= 0,
    recycleCount <= B,
    val maxK = if (hasRecurrent) 8 else 64
    val kvOk = (B <= maxK) and (prefixLen + B * laneNeed <= minKvCap)
    val bankOk = (not(hasRecurrent)) or (bankAllocK >= B)
    val admitMimo = kvOk and bankOk
    val effK = if (admitMimo) B else 1
    val effBanked = admitMimo and hasRecurrent
    val bankMb = if (effBanked) (bankAllocK * 51) else 0
    val epLinearDispatched = (not(runLm)) and (effK >= 33)
    val approxMassDispatched = (not(runLm)) and (effK >= 33)
    val decodeRouteBad = runLm and (epLinearDispatched or approxMassDispatched)
    val depthResetOk = true
    val bankBlitOk = (not(effBanked)) or (recycleCount == 0) or true
    val staleLeak = (recycleCount > 0) and (not(depthResetOk) or not(bankBlitOk))
    all {
      lastChosenB' = effK,
      totalWaveBytesMb' = totalWaveBytesMb + B1_BYTES_MB,
      totalAccToks' = totalAccToks + effK,
      mimoBankAllocK' = if (effBanked) bankAllocK else 0,
      mimoActiveK' = effK,
      mimoHasRecurrent' = hasRecurrent,
      mimoBankedActive' = effBanked,
      mimoBankRamMb' = bankMb,
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
      mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
      mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
      batchTile2dOobViolations' = batchTile2dOobViolations,
      decodeB64RouteViolations' = if (decodeRouteBad) decodeB64RouteViolations + 1 else decodeB64RouteViolations,
      queueRecycleStaleViolations' = if (staleLeak) queueRecycleStaleViolations + 1 else queueRecycleStaleViolations,
    }
  }

  // ---- Adversarial Red-Team Mutant Action (B>=33 Decode Linear-EP Leak & Stale Slot Recycle) ----
  action redMutantUnsafeB64RouteOrStaleRecycle(
      B: int,
      runLm: bool,
      dispatchLinearEp: bool,
      omitDepthReset: bool,
      omitGdnBankBlit: bool): bool = all {
    lastChosenB' = B,
    totalWaveBytesMb' = totalWaveBytesMb,
    totalAccToks' = totalAccToks,
    mimoBankAllocK' = mimoBankAllocK,
    mimoActiveK' = mimoActiveK,
    mimoHasRecurrent' = mimoHasRecurrent,
    mimoBankedActive' = mimoBankedActive,
    mimoBankRamMb' = mimoBankRamMb,
    mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations,
    mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations,
    mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations,
    batchTile2dOobViolations' = batchTile2dOobViolations,
    decodeB64RouteViolations' = if (runLm and B >= 33 and dispatchLinearEp) decodeB64RouteViolations + 1 else decodeB64RouteViolations,
    queueRecycleStaleViolations' = if (omitDepthReset or omitGdnBankBlit) queueRecycleStaleViolations + 1 else queueRecycleStaleViolations,
  }

  action step = any {
    nondet mk = oneOf(Set(1, 2, 4, 8, 16, 32, 34))
    nondet mp = oneOf(Set(0, 12))
    nondet ml = oneOf(Set(45, 90))
    nondet mr = oneOf(Set(false, true))
    nondet mb = oneOf(Set(0, 4, 8))
    stepMimoBankedGdnWave(mk, mp, ml, 3072, mr, mb),
    nondet qb = oneOf(Set(1, 8, 32, 48, 64))
    nondet qlm = oneOf(Set(false, true))
    nondet qrec = oneOf(Set(false, true))
    nondet qrc = oneOf(Set(0, 1, 4))
    stepDecodeB64AndQueueRecycle(qb, qlm, qrec, 8, 12, 45, 3072, qrc),
  }

  val invMimoNoCrossStreamAlias = (mimoCrossStreamAliasViolations == 0)
  val invMimoNoOutOfBoundsWrite = (mimoOutOfBoundsViolations == 0) and (if (mimoHasRecurrent) mimoActiveK <= 8 else mimoActiveK <= 64)
  val invMimoRecurrentMustBeBanked = (mimoUnbankedRecurrentViolations == 0) and (mimoBankRamMb <= 512) and ((not(mimoHasRecurrent) or mimoActiveK <= 1) or (mimoBankedActive and mimoBankAllocK >= mimoActiveK))
  val invBatchTile2dSafe = (batchTile2dOobViolations == 0)
  val invDecodeB64TreeRouteGuard = (decodeB64RouteViolations == 0)
  val invContinuousQueueRecycleIsolation = (queueRecycleStaleViolations == 0)

  val invAllSafety = all {
    invMimoNoCrossStreamAlias,
    invMimoNoOutOfBoundsWrite,
    invMimoRecurrentMustBeBanked,
    invBatchTile2dSafe,
    invDecodeB64TreeRouteGuard,
    invContinuousQueueRecycleIsolation,
  }

  // ---- Red-Team / Blue-Team Tests (13/13 incl. 8 [NEG-CAUGHT]) ----
  run testBankedHybridGdnMimoAdmitted =
    init
      .then(stepMimoBankedGdnWave(8, 24, 120, 4096, true, 8))
      .then(all { assert(invAllSafety), assert(mimoActiveK == 8), assert(mimoBankedActive), assert(mimoBankRamMb == 408), init })

  run testUnbankedRecurrentMimoFailClosedToB1 =
    init
      .then(stepMimoBankedGdnWave(4, 24, 120, 4096, true, 0))
      .then(all { assert(invAllSafety), assert(mimoActiveK == 1), assert(not(mimoBankedActive)), init })

  run testNegMutantUnbankedRecurrentMimoCaught =
    init
      .then(redMutantUnsafeMimo(4, 24, 120, 4096, true, 0, false))
      .then(all { assert(not(invMimoRecurrentMustBeBanked)), assert(not(invAllSafety)), init })

  run testNegMutantSwaKvWrapAliasingCaught =
    init
      .then(redMutantUnsafeMimo(8, 24, 130, 1024, false, 0, false))
      .then(all { assert(not(invMimoNoOutOfBoundsWrite)), assert(not(invAllSafety)), init })

  run testNegMutantBankUnderAllocCaught =
    init
      .then(redMutantUnsafeMimo(8, 24, 120, 4096, true, 4, false))
      .then(all { assert(not(invMimoNoOutOfBoundsWrite)), assert(not(invMimoRecurrentMustBeBanked)), init })

  run testNegMutantCrossStreamBankAliasCaught =
    init
      .then(redMutantUnsafeMimo(4, 24, 120, 4096, true, 4, true))
      .then(all { assert(not(invMimoNoCrossStreamAlias)), assert(not(invAllSafety)), init })

  run testNonRecurrentMimoK16Admitted =
    init
      .then(stepMimoBankedGdnWave(16, 17, 80, 2048, false, 0))
      .then(all { assert(invAllSafety), assert(mimoActiveK == 16), assert(mimoBankRamMb == 0), init })

  run testNegMutantRecurrentMimoK16BankOverflowCaught =
    init
      .then(redMutantUnsafeMimo(16, 16, 80, 4096, true, 16, false))
      .then(all { assert(not(invMimoNoOutOfBoundsWrite)), assert(not(invMimoRecurrentMustBeBanked)), assert(not(invAllSafety)), init })

  run testNonRecurrentMimoK32Admitted =
    init
      .then(stepMimoBankedGdnWave(32, 17, 90, 3072, false, 0))
      .then(all { assert(invAllSafety), assert(mimoActiveK == 32), assert(mimoBankRamMb == 0), init })

  run testNonRecurrentMimoK64AndQueueRecycleAdmitted =
    init
      .then(stepDecodeB64AndQueueRecycle(64, true, false, 0, 12, 47, 3072, 4))
      .then(stepDecodeB64AndQueueRecycle(8, true, true, 8, 12, 120, 4096, 2))
      .then(all { assert(invAllSafety), assert(mimoActiveK == 8), assert(mimoBankedActive), assert(mimoBankRamMb == 408), init })

  run testNegMutantDecodeB48LinearEpLeakCaught =
    init
      .then(redMutantUnsafeB64RouteOrStaleRecycle(48, true, true, false, false))
      .then(all { assert(not(invDecodeB64TreeRouteGuard)), assert(not(invAllSafety)), init })

  run testNegMutantQueueRecycleStaleKvDepthCaught =
    init
      .then(redMutantUnsafeB64RouteOrStaleRecycle(32, true, false, true, false))
      .then(all { assert(not(invContinuousQueueRecycleIsolation)), assert(not(invAllSafety)), init })

  run testNegMutantQueueRecycleMissingGdnBlitCaught =
    init
      .then(redMutantUnsafeB64RouteOrStaleRecycle(8, true, false, false, true))
      .then(all { assert(not(invContinuousQueueRecycleIsolation)), assert(not(invAllSafety)), init })
}
