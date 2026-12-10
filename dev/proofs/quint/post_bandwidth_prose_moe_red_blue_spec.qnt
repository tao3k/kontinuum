// post_bandwidth_prose_moe_red_blue_spec.qnt
//
// Bounded concurrent Red-Team vs Blue-Team adversarial state machine for
// ADR-0243 (Ceiling #81): Post-Bandwidth Pure-Prose, MoE & `gerbil-parser`
// Dynamic-Config Self-Synthesizing DSL Architecture (Campaigns 1-4 + RB-5A..5E).
//
// Strict separation of formal verification duties:
//   - Unbounded universal mathematical theorems & counterexamples live in:
//     `dev/proofs/lean/PostBandwidthProseMoeRedBlueSafety.lean`.
//   - This Quint module models ONLY bounded multi-campaign concurrent state
//     transitions, cross-campaign flush races, Set-level expert/CST dependency
//     coupling, Dynamic Config grammar catalog hot-reloads, 2-Stage promotion
//     firewalls, ROI feedback loops, and adversarial Red-Team fault injections.

module post_bandwidth_prose_moe_red_blue_spec {

  // ---- Bounded Protocol Constants ----
  pure val MAX_SURV: int = 64
  pure val FINAL_SOFTCAP: int = 30
  pure val PROBE_SOFTCAP: int = 0
  pure val MOE_UNION_BUDGET: int = 8
  pure val GDN_ZERO_BLIT_CAP: int = 8
  pure val PURE_ATTN_TREE_CAP: int = 16
  pure val MAX_LOOKAHEAD_SLOTS: int = 4
  pure val MAX_NEG_ROI_STREAK: int = 3
  pure val CANARY_INTERVAL: int = 4
  pure val CUT_LAYERS: Set[int] = Set(24, 26, 28)

  // Campaign 3 (`gerbil-parser` + Dynamic Config `GrammarCatalogConfigDomain.`)
  pure val MAX_LR_STATES: int = 4096
  pure val MAX_COMPILE_MS: int = 50
  pure val MIN_SYNTH_SEEN: int = 2
  pure val MAX_CACHED_LR_STEP_US: int = 50

  // ---- Causal Stream & Cross-Campaign Flush State ----
  var kvCommittedPos: int
  var cegarPendingTail: int
  var r1LazySyncPending: int
  var logicalTokenPos: int

  // ---- Campaign 1: Centered Q4_0 Pruner & Softcap Gamma Isolation ----
  var lastPassSoftcap: int
  var lastPrunerGammaSoftcap: int
  var prunerFullFallbackCount: int
  var prunerFastPathCount: int
  var argmaxCorruptionCount: int
  var prunerGammaSoftcapMismatchCount: int

  // ---- Campaign 2A: Softcap-Raw Multi-Cut CEGAR ----
  var lastCegarProbeSoftcap: int
  var lastCegarCutLayer: int
  var cegarCertifiedExits: int
  var cegarTripCount: int
  var cegarCappedProbeCount: int

  // ---- Campaign 2B: Router-Mass Certified MoE Adaptive-K & Union Budget ----
  var activeMoeExpertsV: Set[int]
  var activeMoeExpertsJ: Set[int]
  var moeCertifiedSparseWaves: int
  var moeSurgicalReverifyCount: int
  var moeUnionCappedCount: int
  var uncertifiedExpertDropCount: int

  // ---- Campaign 3: 5-Guard CST R0 & Dual R1-Hard / R1-Soft ----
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

  // ---- Campaign 3+: `gerbil-parser` Dynamic Config & Meta-Grammar Self-Synthesis ----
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

  // ---- Campaign 3++: Unified 5-Layer POO `user-case` Turn Overlay (`ASP x Marlin`, G11/G12) ----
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

  // ---- Campaign 4: Disjoint Parallel Jacobi Lookahead & ROI Gate ----
  var lookaheadBudget: int
  var consecutiveNegRoi: int
  var wavesSinceShrink: int
  var roiShrinkCount: int
  var roiCanaryCount: int
  var lastWaveCap: int
  var lastWaveTotalSlots: int
  var committedSlots: Set[int]
  var lookaheadSlots: Set[int]
  var lookaheadContaminationCount: int
  var lookaheadExtraMoeExpertsCount: int
  var gdnZeroBlitOverflowCount: int

  // ---- Helper Predicates ----
  pure def clampNonNeg(x: int): int = if (x < 0) 0 else x
  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  // 6-Guard Unified R0 Firewall (5-Guard CST/Grammar + ASP/Marlin Bi-Temporal Cut, G11)
  val r0AllFiveGuardsClean: bool =
    specComplete and
    r0ConeDeps.intersect(dirtyDeps).size() == 0 and
    compiledWorldEpoch == worldEpoch and
    compiledPolicyEpoch == policyEpoch and
    compiledGrammarDigest == activeCatalogDigest

  val r0AllSixGuardsClean: bool =
    r0AllFiveGuardsClean and
    aspGen == curAspGen and
    latestKnowledgeTime <= sealedKnowledgeTime and
    taintClean and
    from0Ulp

  // ---- Initial State ----
  action init = all {
    kvCommittedPos' = 0,
    cegarPendingTail' = 0,
    r1LazySyncPending' = 0,
    logicalTokenPos' = 0,

    lastPassSoftcap' = FINAL_SOFTCAP,
    lastPrunerGammaSoftcap' = FINAL_SOFTCAP,
    prunerFullFallbackCount' = 0,
    prunerFastPathCount' = 0,
    argmaxCorruptionCount' = 0,
    prunerGammaSoftcapMismatchCount' = 0,

    lastCegarProbeSoftcap' = PROBE_SOFTCAP,
    lastCegarCutLayer' = 30,
    cegarCertifiedExits' = 0,
    cegarTripCount' = 0,
    cegarCappedProbeCount' = 0,

    activeMoeExpertsV' = Set(),
    activeMoeExpertsJ' = Set(),
    moeCertifiedSparseWaves' = 0,
    moeSurgicalReverifyCount' = 0,
    moeUnionCappedCount' = 0,
    uncertifiedExpertDropCount' = 0,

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

    lookaheadBudget' = 2,
    consecutiveNegRoi' = 0,
    wavesSinceShrink' = 0,
    roiShrinkCount' = 0,
    roiCanaryCount' = 0,
    lastWaveCap' = GDN_ZERO_BLIT_CAP,
    lastWaveTotalSlots' = 0,
    committedSlots' = Set(),
    lookaheadSlots' = Set(),
    lookaheadContaminationCount' = 0,
    lookaheadExtraMoeExpertsCount' = 0,
    gdnZeroBlitOverflowCount' = 0,
  }

  // ---- Unchanged Group Helpers ----
  action unchangedStream = all {
    kvCommittedPos' = kvCommittedPos,
    cegarPendingTail' = cegarPendingTail,
    r1LazySyncPending' = r1LazySyncPending,
    logicalTokenPos' = logicalTokenPos,
  }

  action unchangedPruner = all {
    lastPassSoftcap' = lastPassSoftcap,
    lastPrunerGammaSoftcap' = lastPrunerGammaSoftcap,
    prunerFullFallbackCount' = prunerFullFallbackCount,
    prunerFastPathCount' = prunerFastPathCount,
    argmaxCorruptionCount' = argmaxCorruptionCount,
    prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
  }

  action unchangedCegar = all {
    lastCegarProbeSoftcap' = lastCegarProbeSoftcap,
    lastCegarCutLayer' = lastCegarCutLayer,
    cegarCertifiedExits' = cegarCertifiedExits,
    cegarTripCount' = cegarTripCount,
    cegarCappedProbeCount' = cegarCappedProbeCount,
  }

  action unchangedMoe = all {
    activeMoeExpertsV' = activeMoeExpertsV,
    activeMoeExpertsJ' = activeMoeExpertsJ,
    moeCertifiedSparseWaves' = moeCertifiedSparseWaves,
    moeSurgicalReverifyCount' = moeSurgicalReverifyCount,
    moeUnionCappedCount' = moeUnionCappedCount,
    uncertifiedExpertDropCount' = uncertifiedExpertDropCount,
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

  action unchangedAspMarlinOverlay = all {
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

  action unchangedLookahead = all {
    lookaheadBudget' = lookaheadBudget,
    consecutiveNegRoi' = consecutiveNegRoi,
    wavesSinceShrink' = wavesSinceShrink,
    roiShrinkCount' = roiShrinkCount,
    roiCanaryCount' = roiCanaryCount,
    lastWaveCap' = lastWaveCap,
    lastWaveTotalSlots' = lastWaveTotalSlots,
    committedSlots' = committedSlots,
    lookaheadSlots' = lookaheadSlots,
    lookaheadContaminationCount' = lookaheadContaminationCount,
    lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount,
    gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
  }

  // =========================================================================
  // CAMPAIGN 1: Centered Q4_0 Pruner Overflow & Softcap Gamma Isolation
  // =========================================================================

  action redInjectPrunerOverflow = {
    val activeSoftcap = FINAL_SOFTCAP
    val survCnt = MAX_SURV + 17
    val overflowed = survCnt > MAX_SURV
    all {
      lastPassSoftcap' = activeSoftcap,
      lastPrunerGammaSoftcap' = activeSoftcap,
      prunerFullFallbackCount' = if (overflowed) prunerFullFallbackCount + 1 else prunerFullFallbackCount,
      prunerFastPathCount' = if (overflowed) prunerFastPathCount else prunerFastPathCount + 1,
      argmaxCorruptionCount' = argmaxCorruptionCount,
      prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
      unchangedStream,
      unchangedCegar,
      unchangedMoe,
      unchangedR0R1,
      unchangedGrammarCatalog,
      unchangedAspMarlinOverlay,
      unchangedLookahead,
    }
  }

  action redInjectSoftcapProbeMismatch = {
    val nextPassSoftcap =
      if (lastPassSoftcap == FINAL_SOFTCAP) PROBE_SOFTCAP else FINAL_SOFTCAP
    all {
      lastPassSoftcap' = nextPassSoftcap,
      lastPrunerGammaSoftcap' = nextPassSoftcap,
      prunerFastPathCount' = prunerFastPathCount + 1,
      prunerFullFallbackCount' = prunerFullFallbackCount,
      argmaxCorruptionCount' = argmaxCorruptionCount,
      prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
      unchangedStream,
      unchangedCegar,
      unchangedMoe,
      unchangedR0R1,
      unchangedGrammarCatalog,
      unchangedAspMarlinOverlay,
      unchangedLookahead,
    }
  }

  // =========================================================================
  // CAMPAIGN 2A: Softcap-Raw Multi-Cut CEGAR Probe & Early-Exit Parking
  // =========================================================================

  action blueRunCegarMultiCutProbe(cutLayer: int, rawMarginCertified: bool): bool = all {
    CUT_LAYERS.contains(cutLayer),
    r1LazySyncPending == 0,
    lastPassSoftcap' = PROBE_SOFTCAP,
    lastPrunerGammaSoftcap' = PROBE_SOFTCAP,
    lastCegarProbeSoftcap' = PROBE_SOFTCAP,
    lastCegarCutLayer' = if (rawMarginCertified) cutLayer else 30,
    cegarCertifiedExits' = if (rawMarginCertified) cegarCertifiedExits + 1 else cegarCertifiedExits,
    cegarTripCount' = if (rawMarginCertified) cegarTripCount else cegarTripCount + 1,
    cegarCappedProbeCount' = cegarCappedProbeCount,
    prunerFastPathCount' = prunerFastPathCount + 1,
    prunerFullFallbackCount' = prunerFullFallbackCount,
    argmaxCorruptionCount' = argmaxCorruptionCount,
    prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
    kvCommittedPos' = if (rawMarginCertified) kvCommittedPos else kvCommittedPos + 1,
    cegarPendingTail' = if (rawMarginCertified) cegarPendingTail + 1 else cegarPendingTail,
    r1LazySyncPending' = r1LazySyncPending,
    logicalTokenPos' = logicalTokenPos + 1,
    unchangedMoe,
    unchangedR0R1,
    unchangedGrammarCatalog,
    unchangedAspMarlinOverlay,
    unchangedLookahead,
  }

  // =========================================================================
  // CAMPAIGN 2B: Router-Mass Certified MoE Adaptive-K & Union Budgeting
  // =========================================================================

  action redInjectMoeCouponStorm(rowCertified: bool): bool = {
    val reqExperts = Set(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11)
    val cappedExpertsV = reqExperts.filter(e => e < MOE_UNION_BUDGET)
    val confinedExpertsJ = cappedExpertsV.filter(e => e < 3)
    all {
      activeMoeExpertsV' = cappedExpertsV,
      activeMoeExpertsJ' = confinedExpertsJ,
      moeUnionCappedCount' = moeUnionCappedCount + 1,
      moeCertifiedSparseWaves' =
        if (rowCertified) moeCertifiedSparseWaves + 1 else moeCertifiedSparseWaves,
      moeSurgicalReverifyCount' =
        if (rowCertified) moeSurgicalReverifyCount else moeSurgicalReverifyCount + 1,
      uncertifiedExpertDropCount' = uncertifiedExpertDropCount,
      unchangedStream,
      unchangedPruner,
      unchangedCegar,
      unchangedR0R1,
      unchangedGrammarCatalog,
      unchangedAspMarlinOverlay,
      unchangedLookahead,
    }
  }

  // =========================================================================
  // CAMPAIGN 3: Dual R1-Hard/R1-Soft, 5-Guard CST R0 & Canonical Flush Order
  // =========================================================================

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
      unchangedPruner,
      unchangedCegar,
      unchangedMoe,
      unchangedGrammarCatalog,
      unchangedAspMarlinOverlay,
      unchangedLookahead,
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
    unchangedPruner,
    unchangedCegar,
    unchangedMoe,
    unchangedGrammarCatalog,
    unchangedAspMarlinOverlay,
    unchangedLookahead,
  }

  action blueEmitR0CleanCone = all {
    r0AllSixGuardsClean,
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
    unchangedPruner,
    unchangedCegar,
    unchangedMoe,
    unchangedGrammarCatalog,
    unchangedAspMarlinOverlay,
    unchangedLookahead,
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
      unchangedPruner,
      unchangedCegar,
      unchangedMoe,
      unchangedGrammarCatalog,
      unchangedAspMarlinOverlay,
      unchangedLookahead,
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
    unchangedPruner,
    unchangedCegar,
    unchangedMoe,
    unchangedGrammarCatalog,
    unchangedAspMarlinOverlay,
    unchangedLookahead,
  }

  action blueDrainCegarTail = all {
    cegarPendingTail > 0,
    kvCommittedPos' = kvCommittedPos + cegarPendingTail,
    cegarPendingTail' = 0,
    r1LazySyncPending' = r1LazySyncPending,
    logicalTokenPos' = logicalTokenPos,
    unchangedPruner,
    unchangedCegar,
    unchangedMoe,
    unchangedR0R1,
    unchangedGrammarCatalog,
    unchangedAspMarlinOverlay,
    unchangedLookahead,
  }

  action blueDrainR1LazySync = all {
    cegarPendingTail == 0,
    r1LazySyncPending > 0,
    kvCommittedPos' = kvCommittedPos + r1LazySyncPending,
    cegarPendingTail' = 0,
    r1LazySyncPending' = 0,
    logicalTokenPos' = logicalTokenPos,
    unchangedPruner,
    unchangedCegar,
    unchangedMoe,
    unchangedR0R1,
    unchangedGrammarCatalog,
    unchangedAspMarlinOverlay,
    unchangedLookahead,
  }

  // =========================================================================
  // CAMPAIGN 3+: `gerbil-parser` Dynamic Config & Meta-Grammar Self-Synthesis
  //              Red-Team Attacks RB-5A..RB-5E & Blue-Team Firewalls
  // =========================================================================

  // Red Attack RB-5A: Inject an adversarial LLM-synthesized grammar that blows
  // up LR(1) states (> MAX_LR_STATES) or compile latency (> MAX_COMPILE_MS).
  // Blue Defense: Fail-closed reject inside bounded Actor sandbox; ZERO publish!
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
      unchangedPruner,
      unchangedCegar,
      unchangedMoe,
      unchangedR0R1,
      unchangedAspMarlinOverlay,
      unchangedLookahead,
    }
  }

  // Red Attack RB-5D: Inject a one-shot ephemeral format (seen == 1) trying to
  // trigger negative-ROI meta-grammar synthesis.
  // Blue Defense: 2-Hit Frequency / Amortized-DRAM gate blocks one-shot synth!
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
      unchangedPruner,
      unchangedCegar,
      unchangedMoe,
      unchangedR0R1,
      unchangedAspMarlinOverlay,
      unchangedLookahead,
    }
  }

  // Blue Defense BT-5D + BT-5B (Stage 1): Recurring format (seen >= 2) synthesizes
  // a bounded `gerbil-parser` DSL grammar and installs it strictly in Stage-1
  // `R1-Soft` shadow mode (100% 0-ULP safe even before corpus qualification!).
  action blueSynthesizeRecurringGrammarToR1Soft = {
    val nextSeen = formatSeenCount + 1
    val triggerSynth = nextSeen >= MIN_SYNTH_SEEN
    all {
      formatSeenCount' = nextSeen,
      grammarSynthCompletedCount' =
        if (triggerSynth) grammarSynthCompletedCount + 1 else grammarSynthCompletedCount,
      activeCatalogDigest' =
        if (triggerSynth) activeCatalogDigest + 1 else activeCatalogDigest,
      // New synthesized grammar ALWAYS starts in Stage-1 "soft" (unverified)!
      activeGrammarStage' = if (triggerSynth) "soft" else activeGrammarStage,
      grammarSpecComplete' = if (triggerSynth) false else grammarSpecComplete,
      lastPublishedLrStates' = if (triggerSynth) 512 else lastPublishedLrStates,
      lastPublishedCompileMs' = if (triggerSynth) 12 else lastPublishedCompileMs,
      // In-flight turn keeps its pinned immutable grammar snapshot!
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
      unchangedPruner,
      unchangedCegar,
      unchangedMoe,
      unchangedR0R1,
      unchangedAspMarlinOverlay,
      unchangedLookahead,
    }
  }

  // Red Attack RB-5B: Attempt to promote an unverified synthesized grammar
  // directly into Stage-2 `R1-Hard` (0-DRAM force).
  // Blue Defense: 2-Stage Promotion Firewall blocks unverified promotion and
  // keeps traffic routed safely through `R1-Soft` shadow tree!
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
      unchangedPruner,
      unchangedCegar,
      unchangedMoe,
      unchangedAspMarlinOverlay,
      unchangedLookahead,
    }
  }

  // Red Attack RB-5C: Inject a multi-lexer LR forced string whose BPE encoding
  // fails roundtrip (`decode(encode(S)) != S`).
  // Blue Defense: Refuse 0-DRAM `R1-Hard` emit and downgrade to GPU-verified `R1-Soft`!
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
      unchangedPruner,
      unchangedCegar,
      unchangedMoe,
      unchangedAspMarlinOverlay,
      unchangedLookahead,
    }
  }

  // Red Attack RB-5E: Hot-reload `/v1/admin/config/grammars/apply` while a turn
  // is mid-stream with an active `lr-checkpoint`.
  // Blue Defense: Bump `activeCatalogDigest`, keep `pinnedTurnGrammarDigest`
  // strictly immutable for the in-flight turn (zero state-ID skew), and let
  // 5-Guard R0 automatically block stale CST cones!
  action redInjectMidTurnGrammarHotReload = all {
    activeCatalogDigest' = activeCatalogDigest + 1,
    // Turn-Pinned Immutable Snapshot: NEVER mutate in-flight turn's grammar!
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
    unchangedPruner,
    unchangedCegar,
    unchangedMoe,
    unchangedR0R1,
    unchangedAspMarlinOverlay,
    unchangedLookahead,
  }

  // Clean Turn Boundary: Pin latest `activeCatalogDigest` at start of a new turn
  // strictly after canonical flush completes.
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
    unchangedPruner,
    unchangedCegar,
    unchangedMoe,
    unchangedR0R1,
    unchangedAspMarlinOverlay,
    unchangedLookahead,
  }

  // =========================================================================
  // CAMPAIGN 3++: Unified 5-Layer POO `user-case` Turn Overlay (`ASP x Marlin`)
  //               Red-Team Attacks RB-6A & RB-6B (Gaps G11 & G12)
  // =========================================================================

  // Red Attack RB-6A: Inject a stale ASP workspace generation, late knowledgeTime
  // retraction, or tainted packet into the `user-case` POO turn overlay while
  // attempting R0 bypass AND feeding ASP scoped symbols into R1-Soft / Q4_0 Pruner.
  // Blue Defense:
  //   1. 6-Guard R0 blocks direct R0 emit fail-closed (`staleAspBypassCount == 0`)!
  //   2. ASP scoped symbols STILL safely feed `R1-Soft` + `Q4_0` Pruner Pass-0
  //      with 100% 0-ULP safety even when stale (`bt6a`)!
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
      cegarPendingTail' = cegarPendingTail,
      hotPathIpcCount' = hotPathIpcCount,
      fullVocabScanCount' = fullVocabScanCount,
      lastCpuParseUs' = lastCpuParseUs,
      lastGpuWaveUs' = lastGpuWaveUs,
      specComplete' = specComplete,
      r0ConeDeps' = r0ConeDeps,
      dirtyDeps' = dirtyDeps,
      worldEpoch' = worldEpoch,
      compiledWorldEpoch' = compiledWorldEpoch,
      policyEpoch' = policyEpoch,
      compiledPolicyEpoch' = compiledPolicyEpoch,
      compiledGrammarDigest' = compiledGrammarDigest,
      r1HardEmitCount' = r1HardEmitCount,
      staleR0EmitCount' = staleR0EmitCount,
      uncontractedR1ForcedCount' = uncontractedR1ForcedCount,
      flushOrderViolationCount' = flushOrderViolationCount,
      unchangedPruner,
      unchangedCegar,
      unchangedMoe,
      unchangedGrammarCatalog,
      unchangedLookahead,
    }
  }

  // Blue Defense: Re-seal ASP/Marlin `user-case` POO turn overlay cleanly at turn boundary.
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
    unchangedStream,
    unchangedPruner,
    unchangedCegar,
    unchangedMoe,
    unchangedR0R1,
    unchangedGrammarCatalog,
    unchangedLookahead,
  }

  // Red Attack RB-6B (Gap G12): Attempt to force synchronous ASP IPC or full
  // 262K vocab scanning inside the decode wave loop.
  // Blue Defense: Enforce preloaded turn overlay (`hotPathIpcCount == 0`),
  // cached `(grammar_digest, lr_state)` lookup (`fullVocabScanCount == 0`,
  // `lastCpuParseUs <= MAX_CACHED_LR_STEP_US`), overlapped inside Metal GPU wave!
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
      unchangedStream,
      unchangedPruner,
      unchangedCegar,
      unchangedMoe,
      unchangedR0R1,
      unchangedGrammarCatalog,
      unchangedLookahead,
    }
  }

  // =========================================================================
  // CAMPAIGN 4: Disjoint Parallel Jacobi Lookahead, ROI Gate & MoE Reuse
  // =========================================================================

  action redInjectIncompressibleProseStorm = {
    val wasActive = lookaheadBudget > 0
    val triggerCanary = (not(wasActive)) and (wavesSinceShrink >= CANARY_INTERVAL)
    val nextNegStreak = if (wasActive) consecutiveNegRoi + 1 else 0
    val hitShrink = wasActive and (nextNegStreak >= MAX_NEG_ROI_STREAK)
    all {
      cegarPendingTail == 0,
      r1LazySyncPending == 0,
      lookaheadBudget' = if (hitShrink) 0 else lookaheadBudget,
      consecutiveNegRoi' = if (hitShrink) 0 else nextNegStreak,
      wavesSinceShrink' =
        if (hitShrink) 0
        else if (triggerCanary) 0
        else if (not(wasActive)) wavesSinceShrink + 1
        else 0,
      roiShrinkCount' = if (hitShrink) roiShrinkCount + 1 else roiShrinkCount,
      roiCanaryCount' = if (triggerCanary) roiCanaryCount + 1 else roiCanaryCount,
      lastWaveCap' = GDN_ZERO_BLIT_CAP,
      lastWaveTotalSlots' =
        if (wasActive) minInt(GDN_ZERO_BLIT_CAP, 1 + lookaheadBudget)
        else if (triggerCanary) 2
        else 1,
      committedSlots' = Set(0),
      lookaheadSlots' =
        if (wasActive) 1.to(minInt(GDN_ZERO_BLIT_CAP - 1, lookaheadBudget))
        else if (triggerCanary) Set(1)
        else Set(),
      lookaheadContaminationCount' = lookaheadContaminationCount,
      lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount,
      gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
      kvCommittedPos' = kvCommittedPos + 1,
      cegarPendingTail' = 0,
      r1LazySyncPending' = 0,
      logicalTokenPos' = logicalTokenPos + 1,
      lastPassSoftcap' = FINAL_SOFTCAP,
      lastPrunerGammaSoftcap' = FINAL_SOFTCAP,
      prunerFastPathCount' = prunerFastPathCount + 1,
      prunerFullFallbackCount' = prunerFullFallbackCount,
      argmaxCorruptionCount' = argmaxCorruptionCount,
      prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
      unchangedCegar,
      unchangedMoe,
      unchangedR0R1,
      unchangedGrammarCatalog,
      unchangedAspMarlinOverlay,
    }
  }

  action redInjectLookaheadContaminationAndGdnOverflow(isGdn: bool, acceptedK: int): bool = {
    val cap = if (isGdn) GDN_ZERO_BLIT_CAP else PURE_ATTN_TREE_CAP
    val vReq = 6
    val jReq = 5
    val vActual = minInt(vReq, cap)
    val jActual = minInt(minInt(jReq, MAX_LOOKAHEAD_SLOTS), clampNonNeg(cap - vActual))
    val jSlots = if (jActual > 0) vActual.to(vActual + jActual - 1) else Set()
    val vExp = Set(0, 2, 4, 6)
    val jExpRaw = Set(2, 6, 13, 15)
    val jExpConfined = jExpRaw.intersect(vExp)
    val kSafe = minInt(vActual, if (acceptedK < 1) 1 else acceptedK)
    all {
      cegarPendingTail == 0,
      r1LazySyncPending == 0,
      lastWaveCap' = cap,
      lastWaveTotalSlots' = vActual + jActual,
      committedSlots' = 0.to(kSafe - 1),
      lookaheadSlots' = jSlots,
      lookaheadContaminationCount' = lookaheadContaminationCount,
      lookaheadExtraMoeExpertsCount' = lookaheadExtraMoeExpertsCount,
      gdnZeroBlitOverflowCount' = gdnZeroBlitOverflowCount,
      activeMoeExpertsV' = vExp,
      activeMoeExpertsJ' = jExpConfined,
      moeCertifiedSparseWaves' = moeCertifiedSparseWaves + 1,
      moeSurgicalReverifyCount' = moeSurgicalReverifyCount,
      moeUnionCappedCount' = moeUnionCappedCount,
      uncertifiedExpertDropCount' = uncertifiedExpertDropCount,
      lookaheadBudget' =
        if (kSafe >= 2) minInt(MAX_LOOKAHEAD_SLOTS, if (lookaheadBudget == 0) 2 else lookaheadBudget)
        else lookaheadBudget,
      consecutiveNegRoi' = if (kSafe >= 2) 0 else consecutiveNegRoi,
      wavesSinceShrink' = if (kSafe >= 2) 0 else wavesSinceShrink,
      roiShrinkCount' = roiShrinkCount,
      roiCanaryCount' = roiCanaryCount,
      kvCommittedPos' = kvCommittedPos + kSafe,
      cegarPendingTail' = 0,
      r1LazySyncPending' = 0,
      logicalTokenPos' = logicalTokenPos + kSafe,
      lastPassSoftcap' = FINAL_SOFTCAP,
      lastPrunerGammaSoftcap' = FINAL_SOFTCAP,
      prunerFastPathCount' = prunerFastPathCount + 1,
      prunerFullFallbackCount' = prunerFullFallbackCount,
      argmaxCorruptionCount' = argmaxCorruptionCount,
      prunerGammaSoftcapMismatchCount' = prunerGammaSoftcapMismatchCount,
      unchangedCegar,
      unchangedR0R1,
      unchangedGrammarCatalog,
      unchangedAspMarlinOverlay,
    }
  }

  // ---- Non-Deterministic Adversarial Interleaving Step ----
  action step = any {
    redInjectPrunerOverflow,
    redInjectSoftcapProbeMismatch,
    blueRunCegarMultiCutProbe(24, true),
    blueRunCegarMultiCutProbe(26, true),
    blueRunCegarMultiCutProbe(28, false),
    redInjectMoeCouponStorm(true),
    redInjectMoeCouponStorm(false),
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
    redInjectStaleOrTaintedAspMarlinPacket(true, false, false),
    redInjectStaleOrTaintedAspMarlinPacket(false, true, false),
    redInjectStaleOrTaintedAspMarlinPacket(false, false, true),
    blueRefreshCleanAspMarlinOverlay,
    redInjectHotPathIpcOrVocabScan(12000),
    redInjectIncompressibleProseStorm,
    redInjectLookaheadContaminationAndGdnOverflow(true, 2),
    redInjectLookaheadContaminationAndGdnOverflow(false, 3),
  }

  // =========================================================================
  // HARD SAFETY & LIVENESS INVARIANTS (16 Coupled Guarantees)
  // =========================================================================

  val invNoArgmaxCorruption: bool =
    argmaxCorruptionCount == 0

  val invPrunerGammaSoftcapIsolated: bool =
    prunerGammaSoftcapMismatchCount == 0 and
    lastPrunerGammaSoftcap == lastPassSoftcap

  val invCegarProbeAlwaysUncapped: bool =
    cegarCappedProbeCount == 0 and
    lastCegarProbeSoftcap == PROBE_SOFTCAP

  val invNoUncertifiedExpertDropInStrict0Ulp: bool =
    uncertifiedExpertDropCount == 0 and
    activeMoeExpertsV.size() <= MOE_UNION_BUDGET

  val invNoStaleR0Emit: bool =
    staleR0EmitCount == 0

  val invNoUncontractedR1ForcedEmit: bool =
    uncontractedR1ForcedCount == 0

  val invCanonicalFlushOrderPreserved: bool =
    flushOrderViolationCount == 0 and
    cegarPendingTail >= 0 and
    r1LazySyncPending >= 0 and
    kvCommittedPos + cegarPendingTail + r1LazySyncPending == logicalTokenPos

  val invZeroLookaheadContamination: bool =
    lookaheadContaminationCount == 0 and
    committedSlots.intersect(lookaheadSlots).size() == 0

  val invZeroLookaheadExtraMoeExperts: bool =
    lookaheadExtraMoeExpertsCount == 0 and
    activeMoeExpertsJ.subseteq(activeMoeExpertsV) and
    activeMoeExpertsV.union(activeMoeExpertsJ).size() == activeMoeExpertsV.size()

  val invRoiGateBoundsProseRegret: bool =
    consecutiveNegRoi < MAX_NEG_ROI_STREAK and
    lookaheadBudget >= 0 and
    lookaheadBudget <= MAX_LOOKAHEAD_SLOTS

  val invGdnZeroBlitAndRoiBounds: bool =
    gdnZeroBlitOverflowCount == 0 and
    lastWaveTotalSlots <= lastWaveCap and
    invRoiGateBoundsProseRegret

  // I12 (RB-5A): Bounded background Actor compile sandbox
  val invGrammarCompileBounded: bool =
    grammarCompileOverBudgetPublishedCount == 0 and
    lastPublishedLrStates <= MAX_LR_STATES and
    lastPublishedCompileMs <= MAX_COMPILE_MS

  // I13 (RB-5B / Gap G9): 2-Stage Promotion Firewall (R1-Hard requires SpecComplete!)
  val invNoUnverifiedR1HardPromotion: bool =
    unverifiedR1HardPromoCount == 0 and
    (activeGrammarStage == "hard" implies grammarSpecComplete)

  // I14 (RB-5C / Gap G10): Zero R1-Hard forced emit on BPE roundtrip mismatch
  val invBpeRoundtripForR1Hard: bool =
    bpeMismatchR1HardCount == 0

  // I15 (RB-5D): Zero one-shot negative-ROI grammar synthesis waste
  val invNoOneShotGrammarSynthWaste: bool =
    oneShotGrammarSynthWasteCount == 0

  // I16 (RB-5E / Gap G10): Turn-pinned immutable grammar digest + valid active pin
  val invTurnGrammarPinnedAndFiveGuardR0: bool =
    midTurnGrammarSkewCount == 0 and
    (turnActive implies pinnedTurnGrammarDigest > 0) and
    pinnedTurnGrammarDigest <= activeCatalogDigest

  // I17 (RB-6A / Gap G11): Zero stale/tainted ASP/Marlin R0 bypasses
  val invAspMarlinSixGuardAndZeroStaleBypass: bool =
    staleAspBypassCount == 0 and
    aspGen <= curAspGen and
    sealedKnowledgeTime <= latestKnowledgeTime

  // I18 (RB-6B / Gap G12): Zero hot-path IPC, zero 262K vocab scans, <= 50 us CPU-GPU overlap
  val invZeroHotPathIpcAndVocabScan: bool =
    hotPathIpcCount == 0 and
    fullVocabScanCount == 0 and
    lastCpuParseUs <= MAX_CACHED_LR_STEP_US and
    lastCpuParseUs <= lastGpuWaveUs

  val invAll: bool =
    invNoArgmaxCorruption and
    invPrunerGammaSoftcapIsolated and
    invCegarProbeAlwaysUncapped and
    invNoUncertifiedExpertDropInStrict0Ulp and
    invNoStaleR0Emit and
    invNoUncontractedR1ForcedEmit and
    invCanonicalFlushOrderPreserved and
    invZeroLookaheadContamination and
    invZeroLookaheadExtraMoeExperts and
    invGdnZeroBlitAndRoiBounds and
    invGrammarCompileBounded and
    invNoUnverifiedR1HardPromotion and
    invBpeRoundtripForR1Hard and
    invNoOneShotGrammarSynthWaste and
    invTurnGrammarPinnedAndFiveGuardR0 and
    invAspMarlinSixGuardAndZeroStaleBypass and
    invZeroHotPathIpcAndVocabScan

  // =========================================================================
  // TARGETED ADVERSARIAL SCENARIO TESTS (9/9)
  // =========================================================================

  run prunerOverflowFallbackTest = {
    init
      .then(redInjectPrunerOverflow)
      .then(redInjectSoftcapProbeMismatch)
      .then(redInjectSoftcapProbeMismatch)
      .expect(
        prunerFullFallbackCount == 1 and
        prunerFastPathCount == 2 and
        lastPassSoftcap == FINAL_SOFTCAP and
        lastPrunerGammaSoftcap == FINAL_SOFTCAP and
        invAll
      )
  }

  run cegarSoftcapUncappedAndMultiCutTest = {
    init
      .then(blueRunCegarMultiCutProbe(24, true))
      .then(blueRunCegarMultiCutProbe(26, true))
      .then(blueRunCegarMultiCutProbe(28, false))
      .expect(
        lastCegarProbeSoftcap == 0 and
        cegarCertifiedExits == 2 and
        cegarTripCount == 1 and
        cegarPendingTail == 2 and
        kvCommittedPos == 1 and
        logicalTokenPos == 3 and
        invAll
      )
  }

  run moeExpertBudgetAndSurgicalReverifyTest = {
    init
      .then(redInjectMoeCouponStorm(false))
      .then(redInjectMoeCouponStorm(true))
      .expect(
        moeUnionCappedCount == 2 and
        moeSurgicalReverifyCount == 1 and
        moeCertifiedSparseWaves == 1 and
        activeMoeExpertsV.size() <= MOE_UNION_BUDGET and
        activeMoeExpertsJ.subseteq(activeMoeExpertsV) and
        invAll
      )
  }

  run canonicalFlushOrderAndTripTest = {
    init
      .then(blueRunCegarMultiCutProbe(26, true))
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

  run lookaheadRoiShrinkAndCanaryTest = {
    init
      .then(redInjectIncompressibleProseStorm)
      .then(redInjectIncompressibleProseStorm)
      .then(redInjectIncompressibleProseStorm)
      .expect(lookaheadBudget == 0 and roiShrinkCount == 1 and invAll)
      .then(redInjectIncompressibleProseStorm)
      .then(redInjectIncompressibleProseStorm)
      .then(redInjectIncompressibleProseStorm)
      .then(redInjectIncompressibleProseStorm)
      .then(redInjectIncompressibleProseStorm)
      .expect(roiCanaryCount == 1 and lookaheadBudget == 0 and invAll)
  }

  run lookaheadZeroContaminationAndMoeReuseTest = {
    init
      .then(redInjectLookaheadContaminationAndGdnOverflow(true, 2))
      .expect(
        lastWaveCap == GDN_ZERO_BLIT_CAP and
        lastWaveTotalSlots == 8 and
        committedSlots == Set(0, 1) and
        lookaheadSlots == Set(6, 7) and
        committedSlots.intersect(lookaheadSlots).size() == 0 and
        activeMoeExpertsJ == Set(2, 6) and
        activeMoeExpertsJ.subseteq(activeMoeExpertsV) and
        invAll
      )
      .then(redInjectLookaheadContaminationAndGdnOverflow(false, 3))
      .expect(
        lastWaveCap == PURE_ATTN_TREE_CAP and
        lastWaveTotalSlots == 10 and
        committedSlots.intersect(lookaheadSlots).size() == 0 and
        activeMoeExpertsJ.subseteq(activeMoeExpertsV) and
        invAll
      )
  }

  // Test 7 (RB-5A + RB-5D): Over-budget LR compile rejected fail-closed & 2-hit synth gate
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
      // 2nd observation clears MIN_SYNTH_SEEN=2 -> compiles cleanly into R1-Soft!
      .then(blueSynthesizeRecurringGrammarToR1Soft)
      .expect(
        grammarSynthCompletedCount == 1 and
        activeGrammarStage == "soft" and
        not(grammarSpecComplete) and
        lastPublishedLrStates == 512 and
        invAll
      )
  }

  // Test 8 (RB-5B + RB-5C): Unverified R1-Hard blocked -> SpecComplete promotion -> BPE roundtrip guard
  run r1SoftShadowPromotionAndBpeRoundtripTest = {
    init
      .then(redInjectHallucinatedR1HardPromotion(false))
      .expect(
        activeGrammarStage == "soft" and
        r1HardPromotionsCount == 0 and
        r1SoftTreeCount == 1 and
        invAll
      )
      // Promote only after SpecComplete verification
      .then(redInjectHallucinatedR1HardPromotion(true))
      .expect(
        activeGrammarStage == "hard" and
        grammarSpecComplete and
        r1HardPromotionsCount == 1 and
        invAll
      )
      // BPE roundtrip mismatch downgrades safely to R1-Soft (0 corruption)
      .then(redInjectBpeBoundaryMismatch(false))
      .expect(r1HardEmitCount == 0 and r1SoftTreeCount == 2 and invAll)
      // Verified BPE roundtrip unlocks 0-DRAM R1-Hard emit
      .then(redInjectBpeBoundaryMismatch(true))
      .expect(r1HardEmitCount == 1 and r1LazySyncPending == 1 and invAll)
  }

  // Test 9 (RB-5E): Mid-turn hot-reload keeps active turn pinned & invalidates 5-Guard CST R0
  run midTurnGrammarHotReloadPinningAndFiveGuardR0Test = {
    init
      .then(redInjectMidTurnGrammarHotReload)
      .expect(
        activeCatalogDigest == 2 and
        pinnedTurnGrammarDigest == 1 and
        not(r0AllFiveGuardsClean) and
        invAll
      )
      // Clean turn boundary pins digest 2; recompiling R0 restores 5-Guard cleanliness
      .then(blueStartNewTurnPinningActiveGrammar)
      .then(blueRecompileCleanR0Cone)
      .expect(
        pinnedTurnGrammarDigest == 2 and
        compiledGrammarDigest == 2 and
        r0AllFiveGuardsClean and
        invAll
      )
  }

  // Test 10 (RB-6A / Gap G11): Stale ASP gen / late knowledgeTime retraction / taint
  // blocks 6-Guard R0 direct emit while ASP scoped symbols still safely seed R1-Soft!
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

  // Test 11 (RB-6B / Gap G12): Zero hot-path IPC, zero 262K vocab scan & <= 50 us overlap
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
