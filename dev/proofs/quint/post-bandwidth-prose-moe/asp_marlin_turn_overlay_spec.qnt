// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/AspMarlinTurnOverlaySpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module asp_marlin_turn_overlay_base {
  pure val MAX_CACHED_LR_STEP_US = 50

  var kvCommittedPos: int
  var r1LazySyncPending: int
  var logicalTokenPos: int
  var r0AllFiveGuardsClean: bool
  var r0DirectEmitCount: int
  var r1SoftTreeCount: int
  var aspGen: int
  var curAspGen: int
  var sealedKnowledgeTime: int
  var latestKnowledgeTime: int
  var taintClean: bool
  var from0Ulp: bool
  var aspSymbolSeedCount: int
  var staleAspBypassCount: int
  var hotPathIpcCount: int
  var fullVocabScanCount: int
  var lastCpuParseUs: int
  var lastGpuWaveUs: int

  action init = all {
    kvCommittedPos' = 0,
    r1LazySyncPending' = 0,
    logicalTokenPos' = 0,
    r0AllFiveGuardsClean' = true,
    r0DirectEmitCount' = 0,
    r1SoftTreeCount' = 0,
    aspGen' = 1,
    curAspGen' = 1,
    sealedKnowledgeTime' = 10,
    latestKnowledgeTime' = 10,
    taintClean' = true,
    from0Ulp' = true,
    aspSymbolSeedCount' = 0,
    staleAspBypassCount' = 0,
    hotPathIpcCount' = 0,
    fullVocabScanCount' = 0,
    lastCpuParseUs' = 20,
    lastGpuWaveUs' = 12000,
  }

  val r0AllSixGuardsClean: bool = r0AllFiveGuardsClean and aspGen == curAspGen and latestKnowledgeTime <= sealedKnowledgeTime and taintClean and from0Ulp

  action redInjectStaleOrTaintedAspMarlinPacket(lateRetraction: bool, staleGen: bool, tainted: bool): bool = {
    val nextCurGen = (if (staleGen) (curAspGen + 1) else curAspGen)
    val nextLatestKt = (if (lateRetraction) (sealedKnowledgeTime + 1) else latestKnowledgeTime)
    val nextTaintClean = not(tainted)
    val sixGuardsOk = and {
    r0AllFiveGuardsClean,
    (aspGen == nextCurGen),
    (nextLatestKt <= sealedKnowledgeTime),
    nextTaintClean,
    from0Ulp
  }
    all {
      curAspGen' = nextCurGen,
      latestKnowledgeTime' = nextLatestKt,
      taintClean' = nextTaintClean,
      aspSymbolSeedCount' = (aspSymbolSeedCount + 1),
      r0DirectEmitCount' = (if (sixGuardsOk) (r0DirectEmitCount + 1) else r0DirectEmitCount),
      r1SoftTreeCount' = (r1SoftTreeCount + 1),
      r1LazySyncPending' = (if (sixGuardsOk) (r1LazySyncPending + 2) else r1LazySyncPending),
      logicalTokenPos' = (if (sixGuardsOk) (logicalTokenPos + 2) else logicalTokenPos),
      kvCommittedPos' = kvCommittedPos, r0AllFiveGuardsClean' = r0AllFiveGuardsClean, aspGen' = aspGen, sealedKnowledgeTime' = sealedKnowledgeTime,
      from0Ulp' = from0Ulp, staleAspBypassCount' = staleAspBypassCount, hotPathIpcCount' = hotPathIpcCount, fullVocabScanCount' = fullVocabScanCount,
      lastCpuParseUs' = lastCpuParseUs, lastGpuWaveUs' = lastGpuWaveUs,
    }
  }

  action blueRefreshCleanAspMarlinOverlay: bool = all {
    aspGen' = curAspGen,
    sealedKnowledgeTime' = latestKnowledgeTime,
    taintClean' = true,
    from0Ulp' = true,
    kvCommittedPos' = kvCommittedPos, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos, r0AllFiveGuardsClean' = r0AllFiveGuardsClean,
    r0DirectEmitCount' = r0DirectEmitCount, r1SoftTreeCount' = r1SoftTreeCount, curAspGen' = curAspGen, latestKnowledgeTime' = latestKnowledgeTime,
    aspSymbolSeedCount' = aspSymbolSeedCount, staleAspBypassCount' = staleAspBypassCount, hotPathIpcCount' = hotPathIpcCount, fullVocabScanCount' = fullVocabScanCount,
    lastCpuParseUs' = lastCpuParseUs, lastGpuWaveUs' = lastGpuWaveUs,
  }

  action blueEmitR0CleanCone: bool = all {
    r0AllSixGuardsClean,
    r0DirectEmitCount' = (r0DirectEmitCount + 1),
    r1LazySyncPending' = (r1LazySyncPending + 2),
    logicalTokenPos' = (logicalTokenPos + 2),
    kvCommittedPos' = kvCommittedPos, r0AllFiveGuardsClean' = r0AllFiveGuardsClean, r1SoftTreeCount' = r1SoftTreeCount, aspGen' = aspGen,
    curAspGen' = curAspGen, sealedKnowledgeTime' = sealedKnowledgeTime, latestKnowledgeTime' = latestKnowledgeTime, taintClean' = taintClean,
    from0Ulp' = from0Ulp, aspSymbolSeedCount' = aspSymbolSeedCount, staleAspBypassCount' = staleAspBypassCount, hotPathIpcCount' = hotPathIpcCount,
    fullVocabScanCount' = fullVocabScanCount, lastCpuParseUs' = lastCpuParseUs, lastGpuWaveUs' = lastGpuWaveUs,
  }

  action redInjectHotPathIpcOrVocabScan(gpuWaveUs: int): bool = {
    val safeGpuUs = (if ((gpuWaveUs < MAX_CACHED_LR_STEP_US)) MAX_CACHED_LR_STEP_US else gpuWaveUs)
    val cachedCpuUs = 35
    all {
      lastCpuParseUs' = cachedCpuUs,
      lastGpuWaveUs' = safeGpuUs,
      kvCommittedPos' = kvCommittedPos, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos, r0AllFiveGuardsClean' = r0AllFiveGuardsClean,
      r0DirectEmitCount' = r0DirectEmitCount, r1SoftTreeCount' = r1SoftTreeCount, aspGen' = aspGen, curAspGen' = curAspGen,
      sealedKnowledgeTime' = sealedKnowledgeTime, latestKnowledgeTime' = latestKnowledgeTime, taintClean' = taintClean, from0Ulp' = from0Ulp,
      aspSymbolSeedCount' = aspSymbolSeedCount, staleAspBypassCount' = staleAspBypassCount, hotPathIpcCount' = hotPathIpcCount, fullVocabScanCount' = fullVocabScanCount,
    }
  }

  action blueDrainR1LazySync: bool = all {
    (r1LazySyncPending > 0),
    kvCommittedPos' = (kvCommittedPos + r1LazySyncPending),
    r1LazySyncPending' = 0,
    logicalTokenPos' = logicalTokenPos, r0AllFiveGuardsClean' = r0AllFiveGuardsClean, r0DirectEmitCount' = r0DirectEmitCount, r1SoftTreeCount' = r1SoftTreeCount,
    aspGen' = aspGen, curAspGen' = curAspGen, sealedKnowledgeTime' = sealedKnowledgeTime, latestKnowledgeTime' = latestKnowledgeTime,
    taintClean' = taintClean, from0Ulp' = from0Ulp, aspSymbolSeedCount' = aspSymbolSeedCount, staleAspBypassCount' = staleAspBypassCount,
    hotPathIpcCount' = hotPathIpcCount, fullVocabScanCount' = fullVocabScanCount, lastCpuParseUs' = lastCpuParseUs, lastGpuWaveUs' = lastGpuWaveUs,
  }

  action baseStep = any {
    blueRefreshCleanAspMarlinOverlay,
    blueEmitR0CleanCone,
    blueDrainR1LazySync,
    redInjectStaleOrTaintedAspMarlinPacket(true, false, false),
    redInjectStaleOrTaintedAspMarlinPacket(false, true, false),
    redInjectStaleOrTaintedAspMarlinPacket(false, false, true),
    redInjectHotPathIpcOrVocabScan(12000),
  }

  val invStreamConservation = ((r1LazySyncPending >= 0) and ((kvCommittedPos + r1LazySyncPending) == logicalTokenPos))
  val invAspMarlinSixGuardAndZeroStaleBypass = and {
    (staleAspBypassCount == 0),
    (aspGen <= curAspGen),
    (sealedKnowledgeTime <= latestKnowledgeTime)
  }
  val invZeroHotPathIpcAndVocabScan = and {
    (hotPathIpcCount == 0),
    (fullVocabScanCount == 0),
    (lastCpuParseUs <= MAX_CACHED_LR_STEP_US),
    (lastCpuParseUs <= lastGpuWaveUs)
  }

  val invAll = all {
    invStreamConservation,
    invAspMarlinSixGuardAndZeroStaleBypass,
    invZeroHotPathIpcAndVocabScan,
  }
}

module asp_marlin_turn_overlay_spec {
  import asp_marlin_turn_overlay_base.*

  action step = baseStep

  run aspMarlinBridgeStaleAndSymbolFrontierTest =
    init
      .then(redInjectStaleOrTaintedAspMarlinPacket(true, false, false))
      .then(redInjectStaleOrTaintedAspMarlinPacket(false, true, false))
      .then(redInjectStaleOrTaintedAspMarlinPacket(false, false, true))
      .expect(and {
    (r0DirectEmitCount == 0),
    (staleAspBypassCount == 0),
    (aspSymbolSeedCount == 3),
    (r1SoftTreeCount == 3),
    not(r0AllSixGuardsClean),
    invAll
  })
      .then(blueRefreshCleanAspMarlinOverlay)
      .then(blueEmitR0CleanCone)
      .expect(and {
    r0AllSixGuardsClean,
    (r0DirectEmitCount == 1),
    (r1LazySyncPending == 2),
    invAll
  })

  run hotPathZeroIpcAndAsyncOverlapTest =
    init
      .then(redInjectHotPathIpcOrVocabScan(12000))
      .expect(and {
    (hotPathIpcCount == 0),
    (fullVocabScanCount == 0),
    (lastCpuParseUs <= MAX_CACHED_LR_STEP_US),
    (lastCpuParseUs <= lastGpuWaveUs),
    invAll
  })
}

module neg1_stale_asp_bypass {
  import asp_marlin_turn_overlay_base.*

  action buggyStaleAspR0Emit: bool = all {
    not(r0AllSixGuardsClean),
    staleAspBypassCount' = (staleAspBypassCount + 1),
    kvCommittedPos' = kvCommittedPos, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos, r0AllFiveGuardsClean' = r0AllFiveGuardsClean,
    r0DirectEmitCount' = r0DirectEmitCount, r1SoftTreeCount' = r1SoftTreeCount, aspGen' = aspGen, curAspGen' = curAspGen,
    sealedKnowledgeTime' = sealedKnowledgeTime, latestKnowledgeTime' = latestKnowledgeTime, taintClean' = taintClean, from0Ulp' = from0Ulp,
    aspSymbolSeedCount' = aspSymbolSeedCount, hotPathIpcCount' = hotPathIpcCount, fullVocabScanCount' = fullVocabScanCount, lastCpuParseUs' = lastCpuParseUs,
    lastGpuWaveUs' = lastGpuWaveUs,
  }

  action step = any {
    baseStep,
    buggyStaleAspR0Emit,
  }
}

module neg2_hot_path_ipc_leak {
  import asp_marlin_turn_overlay_base.*

  action buggySyncAspIpc: bool = all {
    hotPathIpcCount' = (hotPathIpcCount + 1),
    lastCpuParseUs' = (MAX_CACHED_LR_STEP_US + 100),
    kvCommittedPos' = kvCommittedPos, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos, r0AllFiveGuardsClean' = r0AllFiveGuardsClean,
    r0DirectEmitCount' = r0DirectEmitCount, r1SoftTreeCount' = r1SoftTreeCount, aspGen' = aspGen, curAspGen' = curAspGen,
    sealedKnowledgeTime' = sealedKnowledgeTime, latestKnowledgeTime' = latestKnowledgeTime, taintClean' = taintClean, from0Ulp' = from0Ulp,
    aspSymbolSeedCount' = aspSymbolSeedCount, staleAspBypassCount' = staleAspBypassCount, fullVocabScanCount' = fullVocabScanCount, lastGpuWaveUs' = lastGpuWaveUs,
  }

  action step = any {
    baseStep,
    buggySyncAspIpc,
  }
}

module neg3_drop_r1_lazy_sync_conservation {
  import asp_marlin_turn_overlay_base.*

  action blueDrainR1LazySync__mut: bool = all {
    (r1LazySyncPending > 0),
    r1LazySyncPending' = 0,
    kvCommittedPos' = kvCommittedPos, logicalTokenPos' = logicalTokenPos, r0AllFiveGuardsClean' = r0AllFiveGuardsClean, r0DirectEmitCount' = r0DirectEmitCount,
    r1SoftTreeCount' = r1SoftTreeCount, aspGen' = aspGen, curAspGen' = curAspGen, sealedKnowledgeTime' = sealedKnowledgeTime,
    latestKnowledgeTime' = latestKnowledgeTime, taintClean' = taintClean, from0Ulp' = from0Ulp, aspSymbolSeedCount' = aspSymbolSeedCount,
    staleAspBypassCount' = staleAspBypassCount, hotPathIpcCount' = hotPathIpcCount, fullVocabScanCount' = fullVocabScanCount, lastCpuParseUs' = lastCpuParseUs,
    lastGpuWaveUs' = lastGpuWaveUs,
  }

  action step = any {
    blueRefreshCleanAspMarlinOverlay,
    blueEmitR0CleanCone,
    blueDrainR1LazySync__mut,
    redInjectStaleOrTaintedAspMarlinPacket(true, false, false),
    redInjectStaleOrTaintedAspMarlinPacket(false, true, false),
    redInjectStaleOrTaintedAspMarlinPacket(false, false, true),
    redInjectHotPathIpcOrVocabScan(12000),
  }
}
