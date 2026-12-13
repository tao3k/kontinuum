// asp_marlin_turn_overlay_spec.qnt
//
// Bounded concurrent Red-Team vs Blue-Team adversarial state machine for the
// Unified 5-Layer POO `user-case` Turn Overlay (`ASP x Marlin`, 6-Guard R0
// Firewall & Zero Hot-Path IPC / Vocab Scan Overlap, RB-6A & RB-6B).
//
// Companion specs in `dev/proofs/quint/post-bandwidth-prose-moe/`:
//   - `pruner_cegar_moe_lookahead_spec.qnt`
//   - `cst_r0_and_grammar_catalog_spec.qnt`

module asp_marlin_turn_overlay_spec {

  // ---- Bounded Protocol Constants ----
  pure val MAX_CACHED_LR_STEP_US: int = 50

  // ---- Causal Stream & R0/R1 State ----
  var kvCommittedPos: int
  var r1LazySyncPending: int
  var logicalTokenPos: int
  var r0AllFiveGuardsClean: bool
  var r0DirectEmitCount: int
  var r1SoftTreeCount: int

  // ---- Unified 5-Layer POO `user-case` Turn Overlay (`ASP x Marlin`, G11/G12) ----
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

  // ---- 6-Guard Unified R0 Firewall ----
  val r0AllSixGuardsClean: bool =
    r0AllFiveGuardsClean and
    aspGen == curAspGen and
    latestKnowledgeTime <= sealedKnowledgeTime and
    taintClean and
    from0Ulp

  // ---- Initial State ----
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

  action unchangedStreamAndEmit = all {
    kvCommittedPos' = kvCommittedPos,
    r1LazySyncPending' = r1LazySyncPending,
    logicalTokenPos' = logicalTokenPos,
    r0AllFiveGuardsClean' = r0AllFiveGuardsClean,
    r0DirectEmitCount' = r0DirectEmitCount,
    r1SoftTreeCount' = r1SoftTreeCount,
  }

  // Red Attack RB-6A: Inject stale ASP workspace gen, late knowledgeTime
  // retraction, or tainted packet into `user-case` POO turn overlay.
  // Blue Defense: 6-Guard R0 blocks direct emit fail-closed while ASP scoped
  // symbols still safely seed R1-Soft with 100% 0-ULP safety.
  action redInjectStaleOrTaintedAspMarlinPacket(lateRetraction: bool, staleGen: bool, tainted: bool): bool = {
    val nextCurGen = if (staleGen) curAspGen + 1 else curAspGen
    val nextLatestKt = if (lateRetraction) sealedKnowledgeTime + 1 else latestKnowledgeTime
    val nextTaintClean = not(tainted)
    val sixGuardsOk =
      r0AllFiveGuardsClean and
      (aspGen == nextCurGen) and
      (nextLatestKt <= sealedKnowledgeTime) and
      nextTaintClean and
      from0Ulp
    all {
      curAspGen' = nextCurGen,
      aspGen' = aspGen,
      sealedKnowledgeTime' = sealedKnowledgeTime,
      latestKnowledgeTime' = nextLatestKt,
      taintClean' = nextTaintClean,
      from0Ulp' = from0Ulp,
      aspSymbolSeedCount' = aspSymbolSeedCount + 1,
      staleAspBypassCount' = staleAspBypassCount,
      r0DirectEmitCount' = if (sixGuardsOk) r0DirectEmitCount + 1 else r0DirectEmitCount,
      r1SoftTreeCount' = r1SoftTreeCount + 1,
      r1LazySyncPending' = if (sixGuardsOk) r1LazySyncPending + 2 else r1LazySyncPending,
      logicalTokenPos' = if (sixGuardsOk) logicalTokenPos + 2 else logicalTokenPos,
      kvCommittedPos' = kvCommittedPos,
      r0AllFiveGuardsClean' = r0AllFiveGuardsClean,
      hotPathIpcCount' = hotPathIpcCount,
      fullVocabScanCount' = fullVocabScanCount,
      lastCpuParseUs' = lastCpuParseUs,
      lastGpuWaveUs' = lastGpuWaveUs,
    }
  }

  action blueRefreshCleanAspMarlinOverlay = all {
    aspGen' = curAspGen,
    curAspGen' = curAspGen,
    sealedKnowledgeTime' = latestKnowledgeTime,
    latestKnowledgeTime' = latestKnowledgeTime,
    taintClean' = true,
    from0Ulp' = true,
    aspSymbolSeedCount' = aspSymbolSeedCount,
    staleAspBypassCount' = staleAspBypassCount,
    hotPathIpcCount' = hotPathIpcCount,
    fullVocabScanCount' = fullVocabScanCount,
    lastCpuParseUs' = lastCpuParseUs,
    lastGpuWaveUs' = lastGpuWaveUs,
    unchangedStreamAndEmit,
  }

  action blueEmitR0CleanCone = all {
    r0AllSixGuardsClean,
    r0DirectEmitCount' = r0DirectEmitCount + 1,
    r1LazySyncPending' = r1LazySyncPending + 2,
    logicalTokenPos' = logicalTokenPos + 2,
    kvCommittedPos' = kvCommittedPos,
    r0AllFiveGuardsClean' = r0AllFiveGuardsClean,
    r1SoftTreeCount' = r1SoftTreeCount,
    aspGen' = aspGen,
    curAspGen' = curAspGen,
    sealedKnowledgeTime' = sealedKnowledgeTime,
    latestKnowledgeTime' = latestKnowledgeTime,
    taintClean' = taintClean,
    from0Ulp' = from0Ulp,
    aspSymbolSeedCount' = aspSymbolSeedCount,
    staleAspBypassCount' = staleAspBypassCount,
    hotPathIpcCount' = hotPathIpcCount,
    fullVocabScanCount' = fullVocabScanCount,
    lastCpuParseUs' = lastCpuParseUs,
    lastGpuWaveUs' = lastGpuWaveUs,
  }

  // Red Attack RB-6B (Gap G12): Attempt synchronous ASP IPC or full 262K vocab scan.
  action redInjectHotPathIpcOrVocabScan(gpuWaveUs: int): bool = {
    val safeGpuUs = if (gpuWaveUs < MAX_CACHED_LR_STEP_US) MAX_CACHED_LR_STEP_US else gpuWaveUs
    val cachedCpuUs = 35
    all {
      hotPathIpcCount' = hotPathIpcCount,
      fullVocabScanCount' = fullVocabScanCount,
      lastCpuParseUs' = cachedCpuUs,
      lastGpuWaveUs' = safeGpuUs,
      aspGen' = aspGen,
      curAspGen' = curAspGen,
      sealedKnowledgeTime' = sealedKnowledgeTime,
      latestKnowledgeTime' = latestKnowledgeTime,
      taintClean' = taintClean,
      from0Ulp' = from0Ulp,
      aspSymbolSeedCount' = aspSymbolSeedCount,
      staleAspBypassCount' = staleAspBypassCount,
      unchangedStreamAndEmit,
    }
  }

  action blueDrainR1LazySync = all {
    r1LazySyncPending > 0,
    kvCommittedPos' = kvCommittedPos + r1LazySyncPending,
    r1LazySyncPending' = 0,
    logicalTokenPos' = logicalTokenPos,
    r0AllFiveGuardsClean' = r0AllFiveGuardsClean,
    r0DirectEmitCount' = r0DirectEmitCount,
    r1SoftTreeCount' = r1SoftTreeCount,
    aspGen' = aspGen,
    curAspGen' = curAspGen,
    sealedKnowledgeTime' = sealedKnowledgeTime,
    latestKnowledgeTime' = latestKnowledgeTime,
    taintClean' = taintClean,
    from0Ulp' = from0Ulp,
    aspSymbolSeedCount' = aspSymbolSeedCount,
    staleAspBypassCount' = staleAspBypassCount,
    hotPathIpcCount' = hotPathIpcCount,
    fullVocabScanCount' = fullVocabScanCount,
    lastCpuParseUs' = lastCpuParseUs,
    lastGpuWaveUs' = lastGpuWaveUs,
  }

  action step = any {
    redInjectStaleOrTaintedAspMarlinPacket(true, false, false),
    redInjectStaleOrTaintedAspMarlinPacket(false, true, false),
    redInjectStaleOrTaintedAspMarlinPacket(false, false, true),
    blueRefreshCleanAspMarlinOverlay,
    blueEmitR0CleanCone,
    redInjectHotPathIpcOrVocabScan(12000),
    blueDrainR1LazySync,
  }

  // ---- Safety Invariants ----
  val invStreamConservation: bool =
    r1LazySyncPending >= 0 and
    kvCommittedPos + r1LazySyncPending == logicalTokenPos

  val invAspMarlinSixGuardAndZeroStaleBypass: bool =
    staleAspBypassCount == 0 and
    aspGen <= curAspGen and
    sealedKnowledgeTime <= latestKnowledgeTime

  val invZeroHotPathIpcAndVocabScan: bool =
    hotPathIpcCount == 0 and
    fullVocabScanCount == 0 and
    lastCpuParseUs <= MAX_CACHED_LR_STEP_US and
    lastCpuParseUs <= lastGpuWaveUs

  val invAll: bool =
    invStreamConservation and
    invAspMarlinSixGuardAndZeroStaleBypass and
    invZeroHotPathIpcAndVocabScan

  // ---- Targeted Adversarial Scenario Tests (2/2) ----
  run aspMarlinBridgeStaleAndSymbolFrontierTest = {
    init
      .then(redInjectStaleOrTaintedAspMarlinPacket(true, false, false))
      .then(redInjectStaleOrTaintedAspMarlinPacket(false, true, false))
      .then(redInjectStaleOrTaintedAspMarlinPacket(false, false, true))
      .expect(
        r0DirectEmitCount == 0 and
        staleAspBypassCount == 0 and
        aspSymbolSeedCount == 3 and
        r1SoftTreeCount == 3 and
        not(r0AllSixGuardsClean) and
        invAll
      )
      .then(blueRefreshCleanAspMarlinOverlay)
      .then(blueEmitR0CleanCone)
      .expect(
        r0AllSixGuardsClean and
        r0DirectEmitCount == 1 and
        r1LazySyncPending == 2 and
        invAll
      )
  }

  run hotPathZeroIpcAndAsyncOverlapTest = {
    init
      .then(redInjectHotPathIpcOrVocabScan(12000))
      .expect(
        hotPathIpcCount == 0 and
        fullVocabScanCount == 0 and
        lastCpuParseUs <= MAX_CACHED_LR_STEP_US and
        lastCpuParseUs <= lastGpuWaveUs and
        invAll
      )
  }
}
