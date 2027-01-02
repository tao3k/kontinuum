// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/MimoBankedGdnQueueSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module mimo_banked_gdn_and_queue_base {
  pure val B1_BYTES_MB = 2380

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

  action stepMimoBankedGdnWave(K: int, prefixLen: int, laneNeed: int, minKvCap: int, hasRecurrent: bool, bankAllocK: int): bool = all {
    (K >= 1),
    (K <= 34),
    (prefixLen >= 0),
    (laneNeed >= 1),
    (minKvCap >= 64),
    (bankAllocK >= 0),
    (bankAllocK <= 8),
    val maxK = (if (hasRecurrent) 8 else 64)
    val kvOk = ((K <= maxK) and ((prefixLen + (K * laneNeed)) <= minKvCap))
    val bankOk = (not(hasRecurrent) or (bankAllocK >= K))
    val admitMimo = (kvOk and bankOk)
    val effK = (if (admitMimo) K else 1)
    val effBanked = (admitMimo and hasRecurrent)
    val bankMb = (if (effBanked) (bankAllocK * 51) else 0)
    val gy2d = (if ((effK <= 16)) 1 else ((effK + 15) / 16))
    all {
      lastChosenB' = effK,
      totalWaveBytesMb' = (totalWaveBytesMb + B1_BYTES_MB),
      totalAccToks' = (totalAccToks + effK),
      mimoBankAllocK' = (if (effBanked) bankAllocK else 0),
      mimoActiveK' = effK,
      mimoHasRecurrent' = hasRecurrent,
      mimoBankedActive' = effBanked,
      mimoBankRamMb' = bankMb,
      batchTile2dOobViolations' = (if (((gy2d * 16) < effK)) (batchTile2dOobViolations + 1) else batchTile2dOobViolations),
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations, mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations, mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations, decodeB64RouteViolations' = decodeB64RouteViolations, queueRecycleStaleViolations' = queueRecycleStaleViolations,
    },
  }

  action redMutantUnsafeMimo(K: int, prefixLen: int, laneNeed: int, minKvCap: int, hasRecurrent: bool, bankAllocK: int, aliasSameBank: bool): bool = all {
    lastChosenB' = K,
    mimoBankAllocK' = bankAllocK,
    mimoActiveK' = K,
    mimoHasRecurrent' = hasRecurrent,
    mimoBankedActive' = (bankAllocK > 0),
    mimoBankRamMb' = (bankAllocK * 51),
    mimoCrossStreamAliasViolations' = (if ((aliasSameBank and (K > 1))) (mimoCrossStreamAliasViolations + 1) else mimoCrossStreamAliasViolations),
    mimoOutOfBoundsViolations' = (if (or {
    ((prefixLen + (K * laneNeed)) > minKvCap),
    and {
    hasRecurrent,
    (bankAllocK > 0),
    (K > bankAllocK)
  },
    (hasRecurrent and (K > 8)),
    (K > 64)
  }) (mimoOutOfBoundsViolations + 1) else mimoOutOfBoundsViolations),
    mimoUnbankedRecurrentViolations' = (if (and {
    hasRecurrent,
    (K > 1),
    (bankAllocK == 0)
  }) (mimoUnbankedRecurrentViolations + 1) else mimoUnbankedRecurrentViolations),
    totalWaveBytesMb' = totalWaveBytesMb, totalAccToks' = totalAccToks, batchTile2dOobViolations' = batchTile2dOobViolations, decodeB64RouteViolations' = decodeB64RouteViolations, queueRecycleStaleViolations' = queueRecycleStaleViolations,
  }

  action stepDecodeB64AndQueueRecycle(B: int, runLm: bool, hasRecurrent: bool, bankAllocK: int, prefixLen: int, laneNeed: int, minKvCap: int, recycleCount: int): bool = all {
    (B >= 1),
    (B <= 64),
    (bankAllocK >= 0),
    (bankAllocK <= 8),
    (recycleCount >= 0),
    (recycleCount <= B),
    val maxK = (if (hasRecurrent) 8 else 64)
    val kvOk = ((B <= maxK) and ((prefixLen + (B * laneNeed)) <= minKvCap))
    val bankOk = (not(hasRecurrent) or (bankAllocK >= B))
    val admitMimo = (kvOk and bankOk)
    val effK = (if (admitMimo) B else 1)
    val effBanked = (admitMimo and hasRecurrent)
    val bankMb = (if (effBanked) (bankAllocK * 51) else 0)
    val epLinearDispatched = (not(runLm) and (effK >= 33))
    val approxMassDispatched = (not(runLm) and (effK >= 33))
    val decodeRouteBad = (runLm and (epLinearDispatched or approxMassDispatched))
    val staleLeak = false
    all {
      lastChosenB' = effK,
      totalWaveBytesMb' = (totalWaveBytesMb + B1_BYTES_MB),
      totalAccToks' = (totalAccToks + effK),
      mimoBankAllocK' = (if (effBanked) bankAllocK else 0),
      mimoActiveK' = effK,
      mimoHasRecurrent' = hasRecurrent,
      mimoBankedActive' = effBanked,
      mimoBankRamMb' = bankMb,
      decodeB64RouteViolations' = (if (decodeRouteBad) (decodeB64RouteViolations + 1) else decodeB64RouteViolations),
      queueRecycleStaleViolations' = (if (staleLeak) (queueRecycleStaleViolations + 1) else queueRecycleStaleViolations),
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations, mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations, mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations, batchTile2dOobViolations' = batchTile2dOobViolations,
    },
  }

  action redMutantUnsafeB64RouteOrStaleRecycle(B: int, runLm: bool, dispatchLinearEp: bool, omitDepthReset: bool, omitGdnBankBlit: bool): bool = all {
    lastChosenB' = B,
    decodeB64RouteViolations' = (if (and {
    runLm,
    (B >= 33),
    dispatchLinearEp
  }) (decodeB64RouteViolations + 1) else decodeB64RouteViolations),
    queueRecycleStaleViolations' = (if ((omitDepthReset or omitGdnBankBlit)) (queueRecycleStaleViolations + 1) else queueRecycleStaleViolations),
    totalWaveBytesMb' = totalWaveBytesMb, totalAccToks' = totalAccToks, mimoBankAllocK' = mimoBankAllocK, mimoActiveK' = mimoActiveK, mimoHasRecurrent' = mimoHasRecurrent, mimoBankedActive' = mimoBankedActive,
    mimoBankRamMb' = mimoBankRamMb, mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations, mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations, mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations, batchTile2dOobViolations' = batchTile2dOobViolations,
  }

  action baseStep = any {
    {
      nondet K = oneOf(Set(1, 2, 4, 8, 16, 32, 34))
      nondet prefixLen = oneOf(Set(0, 12))
      nondet laneNeed = oneOf(Set(45, 90))
      nondet hasRecurrent = oneOf(Set(false, true))
      nondet bankAllocK = oneOf(Set(0, 4, 8))
      stepMimoBankedGdnWave(K, prefixLen, laneNeed, 3072, hasRecurrent, bankAllocK)
    },
    {
      nondet B = oneOf(Set(1, 8, 32, 48, 64))
      nondet runLm = oneOf(Set(false, true))
      nondet hasRecurrent = oneOf(Set(false, true))
      nondet recycleCount = oneOf(Set(0, 1, 4))
      stepDecodeB64AndQueueRecycle(B, runLm, hasRecurrent, 8, 12, 45, 3072, recycleCount)
    },
  }

  val invMimoNoCrossStreamAlias = (mimoCrossStreamAliasViolations == 0)
  val invMimoNoOutOfBoundsWrite = ((mimoOutOfBoundsViolations == 0) and (if (mimoHasRecurrent) (mimoActiveK <= 8) else (mimoActiveK <= 64)))
  val invMimoRecurrentMustBeBanked = and {
    (mimoUnbankedRecurrentViolations == 0),
    (mimoBankRamMb <= 512),
    ((not(mimoHasRecurrent) or (mimoActiveK <= 1)) or (mimoBankedActive and (mimoBankAllocK >= mimoActiveK)))
  }
  val invBatchTile2dSafe = (batchTile2dOobViolations == 0)
  val invDecodeB64TreeRouteGuard = (decodeB64RouteViolations == 0)
  val invContinuousQueueRecycleIsolation = (queueRecycleStaleViolations == 0)

  val invAll = all {
    invMimoNoCrossStreamAlias,
    invMimoNoOutOfBoundsWrite,
    invMimoRecurrentMustBeBanked,
    invBatchTile2dSafe,
    invDecodeB64TreeRouteGuard,
    invContinuousQueueRecycleIsolation,
  }
}

module mimo_banked_gdn_and_queue_spec {
  import mimo_banked_gdn_and_queue_base.*
  export mimo_banked_gdn_and_queue_base.*

  action step = baseStep

  run testBankedHybridGdnMimoAdmitted =
    init
      .then(stepMimoBankedGdnWave(8, 24, 120, 4096, true, 8))
      .expect(and {
    invAll,
    (mimoActiveK == 8),
    mimoBankedActive,
    (mimoBankRamMb == 408)
  })

  run testUnbankedRecurrentMimoFailClosedToB1 =
    init
      .then(stepMimoBankedGdnWave(4, 24, 120, 4096, true, 0))
      .expect(and {
    invAll,
    (mimoActiveK == 1),
    not(mimoBankedActive)
  })

  run testNegMutantUnbankedRecurrentMimoCaught =
    init
      .then(redMutantUnsafeMimo(4, 24, 120, 4096, true, 0, false))
      .expect(and {
    not(invMimoRecurrentMustBeBanked),
    not(invAll)
  })

  run testNegMutantSwaKvWrapAliasingCaught =
    init
      .then(redMutantUnsafeMimo(8, 24, 130, 1024, false, 0, false))
      .expect(and {
    not(invMimoNoOutOfBoundsWrite),
    not(invAll)
  })

  run testNegMutantBankUnderAllocCaught =
    init
      .then(redMutantUnsafeMimo(8, 24, 120, 4096, true, 4, false))
      .expect(and {
    not(invMimoNoOutOfBoundsWrite),
    not(invMimoRecurrentMustBeBanked)
  })

  run testNegMutantCrossStreamBankAliasCaught =
    init
      .then(redMutantUnsafeMimo(4, 24, 120, 4096, true, 4, true))
      .expect(and {
    not(invMimoNoCrossStreamAlias),
    not(invAll)
  })

  run testNonRecurrentMimoK16Admitted =
    init
      .then(stepMimoBankedGdnWave(16, 17, 80, 2048, false, 0))
      .expect(and {
    invAll,
    (mimoActiveK == 16),
    (mimoBankRamMb == 0)
  })

  run testNegMutantRecurrentMimoK16BankOverflowCaught =
    init
      .then(redMutantUnsafeMimo(16, 16, 80, 4096, true, 16, false))
      .expect(and {
    not(invMimoNoOutOfBoundsWrite),
    not(invMimoRecurrentMustBeBanked),
    not(invAll)
  })

  run testNonRecurrentMimoK32Admitted =
    init
      .then(stepMimoBankedGdnWave(32, 17, 90, 3072, false, 0))
      .expect(and {
    invAll,
    (mimoActiveK == 32),
    (mimoBankRamMb == 0)
  })

  run testNonRecurrentMimoK64AndQueueRecycleAdmitted =
    init
      .then(stepDecodeB64AndQueueRecycle(64, true, false, 0, 12, 47, 3072, 4))
      .then(stepDecodeB64AndQueueRecycle(8, true, true, 8, 12, 120, 4096, 2))
      .expect(and {
    invAll,
    (mimoActiveK == 8),
    mimoBankedActive,
    (mimoBankRamMb == 408)
  })

  run testNegMutantDecodeB48LinearEpLeakCaught =
    init
      .then(redMutantUnsafeB64RouteOrStaleRecycle(48, true, true, false, false))
      .expect(and {
    not(invDecodeB64TreeRouteGuard),
    not(invAll)
  })

  run testNegMutantQueueRecycleStaleKvDepthCaught =
    init
      .then(redMutantUnsafeB64RouteOrStaleRecycle(32, true, false, true, false))
      .expect(and {
    not(invContinuousQueueRecycleIsolation),
    not(invAll)
  })

  run testNegMutantQueueRecycleMissingGdnBlitCaught =
    init
      .then(redMutantUnsafeB64RouteOrStaleRecycle(8, true, false, false, true))
      .expect(and {
    not(invContinuousQueueRecycleIsolation),
    not(invAll)
  })
}

module neg1_unbanked_recurrent_mimo {
  import mimo_banked_gdn_and_queue_base.*

  action step = any {
    baseStep,
    {
      nondet K = oneOf(Set(4, 8, 16))
      nondet bankAllocK = oneOf(Set(0, 4))
      nondet aliasSameBank = oneOf(Set(false, true))
      redMutantUnsafeMimo(K, 24, 120, 4096, true, bankAllocK, aliasSameBank)
    },
  }
}

module neg2_decode_b64_linear_ep_leak {
  import mimo_banked_gdn_and_queue_base.*

  action step = any {
    baseStep,
    redMutantUnsafeB64RouteOrStaleRecycle(48, true, true, false, false),
  }
}

module neg3_stale_queue_recycle {
  import mimo_banked_gdn_and_queue_base.*

  action stepDecodeB64AndQueueRecycle__mut(B: int, runLm: bool, hasRecurrent: bool, bankAllocK: int, prefixLen: int, laneNeed: int, minKvCap: int, recycleCount: int): bool = all {
    (B >= 1),
    (B <= 64),
    (bankAllocK >= 0),
    (bankAllocK <= 8),
    (recycleCount >= 0),
    (recycleCount <= B),
    val maxK = (if (hasRecurrent) 8 else 64)
    val kvOk = ((B <= maxK) and ((prefixLen + (B * laneNeed)) <= minKvCap))
    val bankOk = (not(hasRecurrent) or (bankAllocK >= B))
    val admitMimo = (kvOk and bankOk)
    val effK = (if (admitMimo) B else 1)
    val effBanked = (admitMimo and hasRecurrent)
    val bankMb = (if (effBanked) (bankAllocK * 51) else 0)
    val epLinearDispatched = (not(runLm) and (effK >= 33))
    val approxMassDispatched = (not(runLm) and (effK >= 33))
    val decodeRouteBad = (runLm and (epLinearDispatched or approxMassDispatched))
    val staleLeak = false
    all {
      lastChosenB' = effK,
      totalWaveBytesMb' = (totalWaveBytesMb + B1_BYTES_MB),
      totalAccToks' = (totalAccToks + effK),
      mimoBankAllocK' = (if (effBanked) bankAllocK else 0),
      mimoActiveK' = effK,
      mimoHasRecurrent' = hasRecurrent,
      mimoBankedActive' = effBanked,
      mimoBankRamMb' = bankMb,
      decodeB64RouteViolations' = (if (decodeRouteBad) (decodeB64RouteViolations + 1) else decodeB64RouteViolations),
      queueRecycleStaleViolations' = (if ((recycleCount > 0)) (queueRecycleStaleViolations + 1) else queueRecycleStaleViolations),
      mimoCrossStreamAliasViolations' = mimoCrossStreamAliasViolations, mimoOutOfBoundsViolations' = mimoOutOfBoundsViolations, mimoUnbankedRecurrentViolations' = mimoUnbankedRecurrentViolations, batchTile2dOobViolations' = batchTile2dOobViolations,
    },
  }

  action step = any {
    {
      nondet K = oneOf(Set(1, 2, 4, 8, 16, 32, 34))
      nondet prefixLen = oneOf(Set(0, 12))
      nondet laneNeed = oneOf(Set(45, 90))
      nondet hasRecurrent = oneOf(Set(false, true))
      nondet bankAllocK = oneOf(Set(0, 4, 8))
      stepMimoBankedGdnWave(K, prefixLen, laneNeed, 3072, hasRecurrent, bankAllocK)
    },
    {
      nondet B = oneOf(Set(1, 8, 32, 48, 64))
      nondet runLm = oneOf(Set(false, true))
      nondet hasRecurrent = oneOf(Set(false, true))
      nondet recycleCount = oneOf(Set(0, 1, 4))
      stepDecodeB64AndQueueRecycle__mut(B, runLm, hasRecurrent, 8, 12, 45, 3072, recycleCount)
    },
  }
}
