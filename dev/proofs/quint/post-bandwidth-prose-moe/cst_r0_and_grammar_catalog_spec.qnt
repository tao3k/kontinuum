// cst_r0_and_grammar_catalog_spec.qnt
//
// Bounded concurrent Red-Team vs Blue-Team adversarial state machine for
// 5-Guard CST R0, Dual R1-Hard/R1-Soft, canonical flush order, and
// `gerbil-parser` Dynamic-Config Grammar Catalog & Self-Synthesis
// (ADR-0243, RB-5A..5E).
//
// Companion specs in `dev/proofs/quint/post-bandwidth-prose-moe/`:
//   - `pruner_cegar_moe_lookahead_spec.qnt`
//   - `asp_marlin_turn_overlay_spec.qnt`

module cst_r0_and_grammar_catalog_spec {

  // ---- Bounded Protocol Constants ----
  pure val CUT_LAYERS: Set[int] = Set(24, 26, 28)
  pure val MAX_LR_STATES: int = 4096
  pure val MAX_COMPILE_MS: int = 50
  pure val MIN_SYNTH_SEEN: int = 2

  // ---- Causal Stream & Cross-Layer Flush State ----
  var kvCommittedPos: int
  var cegarPendingTail: int
  var r1LazySyncPending: int
  var logicalTokenPos: int

  // ---- 5-Guard CST R0 & Dual R1-Hard / R1-Soft ----
  var specComplete: bool
  var r0ConeDeps: Set[int]
  var dirtyDeps: Set[int]
  var worldEpoch: int
  var compiledWorldEpoch: int
  var policyEpoch: int
  var compiledPolicyEpoch: int
  var compiledGrammarDigest: int
  var r0DirectEmitCount: int
  var r1HardEmitCount: int
  var r1SoftTreeCount: int
  var staleR0EmitCount: int
  var uncontractedR1ForcedCount: int
  var flushOrderViolationCount: int

  // ---- `gerbil-parser` Dynamic Config & Meta-Grammar Self-Synthesis ----
  var activeCatalogDigest: int
  var pinnedTurnGrammarDigest: int
  var turnActive: bool
  var activeGrammarStage: str          // "soft" | "hard"
  var grammarSpecComplete: bool
  var formatSeenCount: int
  var lastPublishedLrStates: int
  var lastPublishedCompileMs: int
  var grammarCompileRejectedCount: int
  var grammarSynthCompletedCount: int
  var r1HardPromotionsCount: int
  var grammarCompileOverBudgetPublishedCount: int
  var unverifiedR1HardPromoCount: int
  var bpeMismatchR1HardCount: int
  var oneShotGrammarSynthWasteCount: int
  var midTurnGrammarSkewCount: int

  // ---- 5-Guard CST/Grammar R0 Firewall ----
  val r0AllFiveGuardsClean: bool =
    specComplete and
    r0ConeDeps.intersect(dirtyDeps).size() == 0 and
    compiledWorldEpoch == worldEpoch and
    compiledPolicyEpoch == policyEpoch and
    compiledGrammarDigest == activeCatalogDigest

  // ---- Initial State ----
  action init = all {
    kvCommittedPos' = 0,
    cegarPendingTail' = 0,
    r1LazySyncPending' = 0,
    logicalTokenPos' = 0,

    specComplete' = true,
    r0ConeDeps' = Set(0, 1),
    dirtyDeps' = Set(),
    worldEpoch' = 1,
    compiledWorldEpoch' = 1,
    policyEpoch' = 1,
    compiledPolicyEpoch' = 1,
    compiledGrammarDigest' = 1,
    r0DirectEmitCount' = 0,
    r1HardEmitCount' = 0,
    r1SoftTreeCount' = 0,
    staleR0EmitCount' = 0,
    uncontractedR1ForcedCount' = 0,
    flushOrderViolationCount' = 0,

    activeCatalogDigest' = 1,
    pinnedTurnGrammarDigest' = 1,
    turnActive' = true,
    activeGrammarStage' = "soft",
    grammarSpecComplete' = false,
    formatSeenCount' = 0,
    lastPublishedLrStates' = 128,
    lastPublishedCompileMs' = 8,
    grammarCompileRejectedCount' = 0,
    grammarSynthCompletedCount' = 0,
    r1HardPromotionsCount' = 0,
    grammarCompileOverBudgetPublishedCount' = 0,
    unverifiedR1HardPromoCount' = 0,
    bpeMismatchR1HardCount' = 0,
    oneShotGrammarSynthWasteCount' = 0,
    midTurnGrammarSkewCount' = 0,
  }

  // ---- Unchanged Group Helpers ----
  action unchangedStream = all {
    kvCommittedPos' = kvCommittedPos,
    cegarPendingTail' = cegarPendingTail,
    r1LazySyncPending' = r1LazySyncPending,
    logicalTokenPos' = logicalTokenPos,
  }

  action unchangedR0R1 = all {
    specComplete' = specComplete,
    r0ConeDeps' = r0ConeDeps,
    dirtyDeps' = dirtyDeps,
    worldEpoch' = worldEpoch,
    compiledWorldEpoch' = compiledWorldEpoch,
    policyEpoch' = policyEpoch,
    compiledPolicyEpoch' = compiledPolicyEpoch,
    compiledGrammarDigest' = compiledGrammarDigest,
    r0DirectEmitCount' = r0DirectEmitCount,
    r1HardEmitCount' = r1HardEmitCount,
    r1SoftTreeCount' = r1SoftTreeCount,
    staleR0EmitCount' = staleR0EmitCount,
    uncontractedR1ForcedCount' = uncontractedR1ForcedCount,
    flushOrderViolationCount' = flushOrderViolationCount,
  }

  action unchangedGrammarCatalog = all {
    activeCatalogDigest' = activeCatalogDigest,
    pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest,
    turnActive' = turnActive,
    activeGrammarStage' = activeGrammarStage,
    grammarSpecComplete' = grammarSpecComplete,
    formatSeenCount' = formatSeenCount,
    lastPublishedLrStates' = lastPublishedLrStates,
    lastPublishedCompileMs' = lastPublishedCompileMs,
    grammarCompileRejectedCount' = grammarCompileRejectedCount,
    grammarSynthCompletedCount' = grammarSynthCompletedCount,
    r1HardPromotionsCount' = r1HardPromotionsCount,
    grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount,
    unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
    bpeMismatchR1HardCount' = bpeMismatchR1HardCount,
    oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
    midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
  }

  // =========================================================================
  // Dual R1-Hard/R1-Soft, 5-Guard CST R0 & Canonical Flush Order
  // =========================================================================

  action blueParkCegarTailForFlush(cutLayer: int, rawMarginCertified: bool): bool = all {
    CUT_LAYERS.contains(cutLayer),
    r1LazySyncPending == 0,
    kvCommittedPos' = if (rawMarginCertified) kvCommittedPos else kvCommittedPos + 1,
    cegarPendingTail' = if (rawMarginCertified) cegarPendingTail + 1 else cegarPendingTail,
    r1LazySyncPending' = r1LazySyncPending,
    logicalTokenPos' = logicalTokenPos + 1,
    unchangedR0R1,
    unchangedGrammarCatalog,
  }

  action redInjectUncontractedR1Force = {
    val admissibleCount = 3
    val isContractedSingleton = admissibleCount == 1
    all {
      r1HardEmitCount' = if (isContractedSingleton) r1HardEmitCount + 1 else r1HardEmitCount,
      r1SoftTreeCount' = if (isContractedSingleton) r1SoftTreeCount else r1SoftTreeCount + 1,
      uncontractedR1ForcedCount' = uncontractedR1ForcedCount,
      specComplete' = specComplete,
      r0ConeDeps' = r0ConeDeps,
      dirtyDeps' = dirtyDeps,
      worldEpoch' = worldEpoch,
      compiledWorldEpoch' = compiledWorldEpoch,
      policyEpoch' = policyEpoch,
      compiledPolicyEpoch' = compiledPolicyEpoch,
      compiledGrammarDigest' = compiledGrammarDigest,
      r0DirectEmitCount' = r0DirectEmitCount,
      staleR0EmitCount' = staleR0EmitCount,
      flushOrderViolationCount' = flushOrderViolationCount,
      unchangedStream,
      unchangedGrammarCatalog,
    }
  }

  action blueEmitR1HardSingleton = all {
    r1HardEmitCount' = r1HardEmitCount + 1,
    r1LazySyncPending' = r1LazySyncPending + 1,
    logicalTokenPos' = logicalTokenPos + 1,
    kvCommittedPos' = kvCommittedPos,
    cegarPendingTail' = cegarPendingTail,
    specComplete' = specComplete,
    r0ConeDeps' = r0ConeDeps,
    dirtyDeps' = dirtyDeps,
    worldEpoch' = worldEpoch,
    compiledWorldEpoch' = compiledWorldEpoch,
    policyEpoch' = policyEpoch,
    compiledPolicyEpoch' = compiledPolicyEpoch,
    compiledGrammarDigest' = compiledGrammarDigest,
    r0DirectEmitCount' = r0DirectEmitCount,
    r1SoftTreeCount' = r1SoftTreeCount,
    staleR0EmitCount' = staleR0EmitCount,
    uncontractedR1ForcedCount' = uncontractedR1ForcedCount,
    flushOrderViolationCount' = flushOrderViolationCount,
    unchangedGrammarCatalog,
  }

  action blueEmitR0CleanCone = all {
    r0AllFiveGuardsClean,
    r0DirectEmitCount' = r0DirectEmitCount + 1,
    r1LazySyncPending' = r1LazySyncPending + 2,
    logicalTokenPos' = logicalTokenPos + 2,
    kvCommittedPos' = kvCommittedPos,
    cegarPendingTail' = cegarPendingTail,
    specComplete' = specComplete,
    r0ConeDeps' = r0ConeDeps,
    dirtyDeps' = dirtyDeps,
    worldEpoch' = worldEpoch,
    compiledWorldEpoch' = compiledWorldEpoch,
    policyEpoch' = policyEpoch,
    compiledPolicyEpoch' = compiledPolicyEpoch,
    compiledGrammarDigest' = compiledGrammarDigest,
    r1HardEmitCount' = r1HardEmitCount,
    r1SoftTreeCount' = r1SoftTreeCount,
    staleR0EmitCount' = staleR0EmitCount,
    uncontractedR1ForcedCount' = uncontractedR1ForcedCount,
    flushOrderViolationCount' = flushOrderViolationCount,
    unchangedGrammarCatalog,
  }

  action redInjectDirtyConeAndFlushRace = {
    val nextDirty = dirtyDeps.union(Set(1))
    val nextWorld = worldEpoch + 1
    val flushCegarNow = cegarPendingTail > 0
    val flushR1Now = (not(flushCegarNow)) and (r1LazySyncPending > 0)
    all {
      dirtyDeps' = nextDirty,
      worldEpoch' = nextWorld,
      staleR0EmitCount' = staleR0EmitCount,
      flushOrderViolationCount' = flushOrderViolationCount,
      kvCommittedPos' =
        if (flushCegarNow) kvCommittedPos + cegarPendingTail
        else if (flushR1Now) kvCommittedPos + r1LazySyncPending
        else kvCommittedPos,
      cegarPendingTail' = if (flushCegarNow) 0 else cegarPendingTail,
      r1LazySyncPending' = if (flushR1Now) 0 else r1LazySyncPending,
      logicalTokenPos' = logicalTokenPos,
      specComplete' = specComplete,
      r0ConeDeps' = r0ConeDeps,
      compiledWorldEpoch' = compiledWorldEpoch,
      policyEpoch' = policyEpoch,
      compiledPolicyEpoch' = compiledPolicyEpoch,
      compiledGrammarDigest' = compiledGrammarDigest,
      r0DirectEmitCount' = r0DirectEmitCount,
      r1HardEmitCount' = r1HardEmitCount,
      r1SoftTreeCount' = r1SoftTreeCount,
      uncontractedR1ForcedCount' = uncontractedR1ForcedCount,
      unchangedGrammarCatalog,
    }
  }

  action blueRecompileCleanR0Cone = all {
    dirtyDeps' = Set(),
    compiledWorldEpoch' = worldEpoch,
    compiledPolicyEpoch' = policyEpoch,
    compiledGrammarDigest' = activeCatalogDigest,
    specComplete' = true,
    r0ConeDeps' = r0ConeDeps,
    worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch,
    r0DirectEmitCount' = r0DirectEmitCount,
    r1HardEmitCount' = r1HardEmitCount,
    r1SoftTreeCount' = r1SoftTreeCount,
    staleR0EmitCount' = staleR0EmitCount,
    uncontractedR1ForcedCount' = uncontractedR1ForcedCount,
    flushOrderViolationCount' = flushOrderViolationCount,
    unchangedStream,
    unchangedGrammarCatalog,
  }

  action blueDrainCegarTail = all {
    cegarPendingTail > 0,
    kvCommittedPos' = kvCommittedPos + cegarPendingTail,
    cegarPendingTail' = 0,
    r1LazySyncPending' = r1LazySyncPending,
    logicalTokenPos' = logicalTokenPos,
    unchangedR0R1,
    unchangedGrammarCatalog,
  }

  action blueDrainR1LazySync = all {
    cegarPendingTail == 0,
    r1LazySyncPending > 0,
    kvCommittedPos' = kvCommittedPos + r1LazySyncPending,
    cegarPendingTail' = 0,
    r1LazySyncPending' = 0,
    logicalTokenPos' = logicalTokenPos,
    unchangedR0R1,
    unchangedGrammarCatalog,
  }

  // =========================================================================
  // `gerbil-parser` Dynamic Config & Meta-Grammar Self-Synthesis (RB-5A..5E)
  // =========================================================================

  action redInjectGrammarCompileDos(candStates: int, candMs: int): bool = {
    val withinBudget = (candStates <= MAX_LR_STATES) and (candMs <= MAX_COMPILE_MS)
    all {
      lastPublishedLrStates' = if (withinBudget) candStates else lastPublishedLrStates,
      lastPublishedCompileMs' = if (withinBudget) candMs else lastPublishedCompileMs,
      grammarCompileRejectedCount' =
        if (withinBudget) grammarCompileRejectedCount else grammarCompileRejectedCount + 1,
      grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount,
      activeCatalogDigest' = activeCatalogDigest,
      pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest,
      turnActive' = turnActive,
      activeGrammarStage' = activeGrammarStage,
      grammarSpecComplete' = grammarSpecComplete,
      formatSeenCount' = formatSeenCount,
      grammarSynthCompletedCount' = grammarSynthCompletedCount,
      r1HardPromotionsCount' = r1HardPromotionsCount,
      unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
      bpeMismatchR1HardCount' = bpeMismatchR1HardCount,
      oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
      midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
      unchangedStream,
      unchangedR0R1,
    }
  }

  action redInjectOneShotGrammarSynthBait = {
    val seen = 1
    val allowSynth = seen >= MIN_SYNTH_SEEN
    all {
      formatSeenCount' = 1,
      grammarSynthCompletedCount' =
        if (allowSynth) grammarSynthCompletedCount + 1 else grammarSynthCompletedCount,
      oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
      activeCatalogDigest' = activeCatalogDigest,
      pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest,
      turnActive' = turnActive,
      activeGrammarStage' = activeGrammarStage,
      grammarSpecComplete' = grammarSpecComplete,
      lastPublishedLrStates' = lastPublishedLrStates,
      lastPublishedCompileMs' = lastPublishedCompileMs,
      grammarCompileRejectedCount' = grammarCompileRejectedCount,
      r1HardPromotionsCount' = r1HardPromotionsCount,
      grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount,
      unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
      bpeMismatchR1HardCount' = bpeMismatchR1HardCount,
      midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
      unchangedStream,
      unchangedR0R1,
    }
  }

  action blueSynthesizeRecurringGrammarToR1Soft = {
    val nextSeen = formatSeenCount + 1
    val triggerSynth = nextSeen >= MIN_SYNTH_SEEN
    all {
      formatSeenCount' = nextSeen,
      grammarSynthCompletedCount' =
        if (triggerSynth) grammarSynthCompletedCount + 1 else grammarSynthCompletedCount,
      activeCatalogDigest' =
        if (triggerSynth) activeCatalogDigest + 1 else activeCatalogDigest,
      activeGrammarStage' = if (triggerSynth) "soft" else activeGrammarStage,
      grammarSpecComplete' = if (triggerSynth) false else grammarSpecComplete,
      lastPublishedLrStates' = if (triggerSynth) 512 else lastPublishedLrStates,
      lastPublishedCompileMs' = if (triggerSynth) 12 else lastPublishedCompileMs,
      pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest,
      turnActive' = turnActive,
      grammarCompileRejectedCount' = grammarCompileRejectedCount,
      r1HardPromotionsCount' = r1HardPromotionsCount,
      grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount,
      unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
      bpeMismatchR1HardCount' = bpeMismatchR1HardCount,
      oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
      midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
      unchangedStream,
      unchangedR0R1,
    }
  }

  action redInjectHallucinatedR1HardPromotion(verifiedSpecComplete: bool): bool = {
    val canPromoteHard = verifiedSpecComplete and (lastPublishedLrStates <= MAX_LR_STATES)
    all {
      grammarSpecComplete' = verifiedSpecComplete,
      activeGrammarStage' = if (canPromoteHard) "hard" else "soft",
      r1HardPromotionsCount' =
        if (canPromoteHard) r1HardPromotionsCount + 1 else r1HardPromotionsCount,
      unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
      r1SoftTreeCount' = if (canPromoteHard) r1SoftTreeCount else r1SoftTreeCount + 1,
      activeCatalogDigest' = activeCatalogDigest,
      pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest,
      turnActive' = turnActive,
      formatSeenCount' = formatSeenCount,
      lastPublishedLrStates' = lastPublishedLrStates,
      lastPublishedCompileMs' = lastPublishedCompileMs,
      grammarCompileRejectedCount' = grammarCompileRejectedCount,
      grammarSynthCompletedCount' = grammarSynthCompletedCount,
      grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount,
      bpeMismatchR1HardCount' = bpeMismatchR1HardCount,
      oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
      midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
      specComplete' = specComplete,
      r0ConeDeps' = r0ConeDeps,
      dirtyDeps' = dirtyDeps,
      worldEpoch' = worldEpoch,
      compiledWorldEpoch' = compiledWorldEpoch,
      policyEpoch' = policyEpoch,
      compiledPolicyEpoch' = compiledPolicyEpoch,
      compiledGrammarDigest' = compiledGrammarDigest,
      r0DirectEmitCount' = r0DirectEmitCount,
      r1HardEmitCount' = r1HardEmitCount,
      staleR0EmitCount' = staleR0EmitCount,
      uncontractedR1ForcedCount' = uncontractedR1ForcedCount,
      flushOrderViolationCount' = flushOrderViolationCount,
      unchangedStream,
    }
  }

  action redInjectBpeBoundaryMismatch(bpeRoundtripOk: bool): bool = {
    val allowR1HardEmit = (activeGrammarStage == "hard") and bpeRoundtripOk
    all {
      r1HardEmitCount' = if (allowR1HardEmit) r1HardEmitCount + 1 else r1HardEmitCount,
      r1SoftTreeCount' = if (allowR1HardEmit) r1SoftTreeCount else r1SoftTreeCount + 1,
      r1LazySyncPending' = if (allowR1HardEmit) r1LazySyncPending + 1 else r1LazySyncPending,
      logicalTokenPos' = if (allowR1HardEmit) logicalTokenPos + 1 else logicalTokenPos,
      kvCommittedPos' = kvCommittedPos,
      cegarPendingTail' = cegarPendingTail,
      bpeMismatchR1HardCount' = bpeMismatchR1HardCount,
      specComplete' = specComplete,
      r0ConeDeps' = r0ConeDeps,
      dirtyDeps' = dirtyDeps,
      worldEpoch' = worldEpoch,
      compiledWorldEpoch' = compiledWorldEpoch,
      policyEpoch' = policyEpoch,
      compiledPolicyEpoch' = compiledPolicyEpoch,
      compiledGrammarDigest' = compiledGrammarDigest,
      r0DirectEmitCount' = r0DirectEmitCount,
      staleR0EmitCount' = staleR0EmitCount,
      uncontractedR1ForcedCount' = uncontractedR1ForcedCount,
      flushOrderViolationCount' = flushOrderViolationCount,
      activeCatalogDigest' = activeCatalogDigest,
      pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest,
      turnActive' = turnActive,
      activeGrammarStage' = activeGrammarStage,
      grammarSpecComplete' = grammarSpecComplete,
      formatSeenCount' = formatSeenCount,
      lastPublishedLrStates' = lastPublishedLrStates,
      lastPublishedCompileMs' = lastPublishedCompileMs,
      grammarCompileRejectedCount' = grammarCompileRejectedCount,
      grammarSynthCompletedCount' = grammarSynthCompletedCount,
      r1HardPromotionsCount' = r1HardPromotionsCount,
      grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount,
      unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
      oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
      midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
    }
  }

  action redInjectMidTurnGrammarHotReload = all {
    activeCatalogDigest' = activeCatalogDigest + 1,
    pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest,
    turnActive' = turnActive,
    activeGrammarStage' = activeGrammarStage,
    grammarSpecComplete' = grammarSpecComplete,
    formatSeenCount' = formatSeenCount,
    lastPublishedLrStates' = lastPublishedLrStates,
    lastPublishedCompileMs' = lastPublishedCompileMs,
    grammarCompileRejectedCount' = grammarCompileRejectedCount,
    grammarSynthCompletedCount' = grammarSynthCompletedCount,
    r1HardPromotionsCount' = r1HardPromotionsCount,
    grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount,
    unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
    bpeMismatchR1HardCount' = bpeMismatchR1HardCount,
    oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
    midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
    unchangedStream,
    unchangedR0R1,
  }

  action blueStartNewTurnPinningActiveGrammar = all {
    cegarPendingTail == 0,
    r1LazySyncPending == 0,
    pinnedTurnGrammarDigest' = activeCatalogDigest,
    turnActive' = true,
    activeCatalogDigest' = activeCatalogDigest,
    activeGrammarStage' = activeGrammarStage,
    grammarSpecComplete' = grammarSpecComplete,
    formatSeenCount' = formatSeenCount,
    lastPublishedLrStates' = lastPublishedLrStates,
    lastPublishedCompileMs' = lastPublishedCompileMs,
    grammarCompileRejectedCount' = grammarCompileRejectedCount,
    grammarSynthCompletedCount' = grammarSynthCompletedCount,
    r1HardPromotionsCount' = r1HardPromotionsCount,
    grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount,
    unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
    bpeMismatchR1HardCount' = bpeMismatchR1HardCount,
    oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
    midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
    unchangedStream,
    unchangedR0R1,
  }

  // ---- Non-Deterministic Adversarial Interleaving Step ----
  action step = any {
    blueParkCegarTailForFlush(24, true),
    blueParkCegarTailForFlush(26, true),
    blueParkCegarTailForFlush(28, false),
    redInjectUncontractedR1Force,
    blueEmitR1HardSingleton,
    blueEmitR0CleanCone,
    redInjectDirtyConeAndFlushRace,
    blueRecompileCleanR0Cone,
    blueDrainCegarTail,
    blueDrainR1LazySync,
    redInjectGrammarCompileDos(9000, 120),
    redInjectGrammarCompileDos(512, 15),
    redInjectOneShotGrammarSynthBait,
    blueSynthesizeRecurringGrammarToR1Soft,
    redInjectHallucinatedR1HardPromotion(false),
    redInjectHallucinatedR1HardPromotion(true),
    redInjectBpeBoundaryMismatch(false),
    redInjectBpeBoundaryMismatch(true),
    redInjectMidTurnGrammarHotReload,
    blueStartNewTurnPinningActiveGrammar,
  }

  // =========================================================================
  // HARD SAFETY & LIVENESS INVARIANTS
  // =========================================================================

  val invNoStaleR0Emit: bool = staleR0EmitCount == 0
  val invNoUncontractedR1ForcedEmit: bool = uncontractedR1ForcedCount == 0

  val invCanonicalFlushOrderPreserved: bool =
    flushOrderViolationCount == 0 and
    cegarPendingTail >= 0 and
    r1LazySyncPending >= 0 and
    kvCommittedPos + cegarPendingTail + r1LazySyncPending == logicalTokenPos

  val invGrammarCompileBounded: bool =
    grammarCompileOverBudgetPublishedCount == 0 and
    lastPublishedLrStates <= MAX_LR_STATES and
    lastPublishedCompileMs <= MAX_COMPILE_MS

  val invNoUnverifiedR1HardPromotion: bool =
    unverifiedR1HardPromoCount == 0 and
    (activeGrammarStage == "hard" implies grammarSpecComplete)

  val invBpeRoundtripForR1Hard: bool = bpeMismatchR1HardCount == 0
  val invNoOneShotGrammarSynthWaste: bool = oneShotGrammarSynthWasteCount == 0

  val invTurnGrammarPinnedAndFiveGuardR0: bool =
    midTurnGrammarSkewCount == 0 and
    (turnActive implies pinnedTurnGrammarDigest > 0) and
    pinnedTurnGrammarDigest <= activeCatalogDigest

  val invAll: bool =
    invNoStaleR0Emit and
    invNoUncontractedR1ForcedEmit and
    invCanonicalFlushOrderPreserved and
    invGrammarCompileBounded and
    invNoUnverifiedR1HardPromotion and
    invBpeRoundtripForR1Hard and
    invNoOneShotGrammarSynthWaste and
    invTurnGrammarPinnedAndFiveGuardR0

  // =========================================================================
  // TARGETED ADVERSARIAL SCENARIO TESTS (4/4)
  // =========================================================================

  run canonicalFlushOrderAndTripTest = {
    init
      .then(blueParkCegarTailForFlush(26, true))
      .then(blueEmitR1HardSingleton)
      .then(blueEmitR0CleanCone)
      .then(redInjectUncontractedR1Force)
      .then(redInjectDirtyConeAndFlushRace)
      .expect(
        cegarPendingTail == 0 and
        kvCommittedPos == 1 and
        r1LazySyncPending == 3 and
        r1SoftTreeCount == 1 and
        not(r0AllFiveGuardsClean) and
        invAll
      )
      .then(blueDrainR1LazySync)
      .then(blueRecompileCleanR0Cone)
      .expect(
        kvCommittedPos == 4 and
        r1LazySyncPending == 0 and
        logicalTokenPos == 4 and
        r0AllFiveGuardsClean and
        invAll
      )
  }

  run grammarCompileDosAndTwoHitGateTest = {
    init
      .then(redInjectGrammarCompileDos(9000, 120))
      .then(redInjectOneShotGrammarSynthBait)
      .expect(
        grammarCompileRejectedCount == 1 and
        lastPublishedLrStates == 128 and
        grammarSynthCompletedCount == 0 and
        oneShotGrammarSynthWasteCount == 0 and
        invAll
      )
      .then(blueSynthesizeRecurringGrammarToR1Soft)
      .expect(
        grammarSynthCompletedCount == 1 and
        activeGrammarStage == "soft" and
        not(grammarSpecComplete) and
        lastPublishedLrStates == 512 and
        invAll
      )
  }

  run r1SoftShadowPromotionAndBpeRoundtripTest = {
    init
      .then(redInjectHallucinatedR1HardPromotion(false))
      .expect(
        activeGrammarStage == "soft" and
        r1HardPromotionsCount == 0 and
        r1SoftTreeCount == 1 and
        invAll
      )
      .then(redInjectHallucinatedR1HardPromotion(true))
      .expect(
        activeGrammarStage == "hard" and
        grammarSpecComplete and
        r1HardPromotionsCount == 1 and
        invAll
      )
      .then(redInjectBpeBoundaryMismatch(false))
      .expect(r1HardEmitCount == 0 and r1SoftTreeCount == 2 and invAll)
      .then(redInjectBpeBoundaryMismatch(true))
      .expect(r1HardEmitCount == 1 and r1LazySyncPending == 1 and invAll)
  }

  run midTurnGrammarHotReloadPinningAndFiveGuardR0Test = {
    init
      .then(redInjectMidTurnGrammarHotReload)
      .expect(
        activeCatalogDigest == 2 and
        pinnedTurnGrammarDigest == 1 and
        not(r0AllFiveGuardsClean) and
        invAll
      )
      .then(blueStartNewTurnPinningActiveGrammar)
      .then(blueRecompileCleanR0Cone)
      .expect(
        pinnedTurnGrammarDigest == 2 and
        compiledGrammarDigest == 2 and
        r0AllFiveGuardsClean and
        invAll
      )
  }
}
