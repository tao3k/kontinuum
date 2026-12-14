// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/CstR0GrammarCatalogSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module cst_r0_and_grammar_catalog_base {
  pure val CUT_LAYERS = Set(24, 26, 28)
  pure val MAX_LR_STATES = 4096
  pure val MAX_COMPILE_MS = 50
  pure val MIN_SYNTH_SEEN = 2

  var kvCommittedPos: int
  var cegarPendingTail: int
  var r1LazySyncPending: int
  var logicalTokenPos: int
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
  var activeCatalogDigest: int
  var pinnedTurnGrammarDigest: int
  var turnActive: bool
  var activeGrammarStage: str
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

  val r0AllFiveGuardsClean: bool = specComplete and r0ConeDeps.intersect(dirtyDeps).size() == 0 and compiledWorldEpoch == worldEpoch and compiledPolicyEpoch == policyEpoch and compiledGrammarDigest == activeCatalogDigest

  action blueParkCegarTailForFlush(cutLayer: int, rawMarginCertified: bool): bool = all {
    CUT_LAYERS.contains(cutLayer),
    (r1LazySyncPending == 0),
    kvCommittedPos' = (if (rawMarginCertified) kvCommittedPos else (kvCommittedPos + 1)),
    cegarPendingTail' = (if (rawMarginCertified) (cegarPendingTail + 1) else cegarPendingTail),
    logicalTokenPos' = (logicalTokenPos + 1),
    r1LazySyncPending' = r1LazySyncPending, specComplete' = specComplete, r0ConeDeps' = r0ConeDeps, dirtyDeps' = dirtyDeps,
    worldEpoch' = worldEpoch, compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch, compiledPolicyEpoch' = compiledPolicyEpoch,
    compiledGrammarDigest' = compiledGrammarDigest, r0DirectEmitCount' = r0DirectEmitCount, r1HardEmitCount' = r1HardEmitCount, r1SoftTreeCount' = r1SoftTreeCount,
    staleR0EmitCount' = staleR0EmitCount, uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest,
    pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest, turnActive' = turnActive, activeGrammarStage' = activeGrammarStage, grammarSpecComplete' = grammarSpecComplete,
    formatSeenCount' = formatSeenCount, lastPublishedLrStates' = lastPublishedLrStates, lastPublishedCompileMs' = lastPublishedCompileMs, grammarCompileRejectedCount' = grammarCompileRejectedCount,
    grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount, grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
    bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount, midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
  }

  action redInjectUncontractedR1Force: bool = {
    val admissibleCount = 3
    val isContractedSingleton = (admissibleCount == 1)
    all {
      r1HardEmitCount' = (if (isContractedSingleton) (r1HardEmitCount + 1) else r1HardEmitCount),
      r1SoftTreeCount' = (if (isContractedSingleton) r1SoftTreeCount else (r1SoftTreeCount + 1)),
      kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
      specComplete' = specComplete, r0ConeDeps' = r0ConeDeps, dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch,
      compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch, compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest,
      r0DirectEmitCount' = r0DirectEmitCount, staleR0EmitCount' = staleR0EmitCount, uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount,
      activeCatalogDigest' = activeCatalogDigest, pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest, turnActive' = turnActive, activeGrammarStage' = activeGrammarStage,
      grammarSpecComplete' = grammarSpecComplete, formatSeenCount' = formatSeenCount, lastPublishedLrStates' = lastPublishedLrStates, lastPublishedCompileMs' = lastPublishedCompileMs,
      grammarCompileRejectedCount' = grammarCompileRejectedCount, grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount, grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount,
      unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount, bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount, midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
    }
  }

  action blueEmitR1HardSingleton: bool = all {
    r1HardEmitCount' = (r1HardEmitCount + 1),
    r1LazySyncPending' = (r1LazySyncPending + 1),
    logicalTokenPos' = (logicalTokenPos + 1),
    kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, specComplete' = specComplete, r0ConeDeps' = r0ConeDeps,
    dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch, compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch,
    compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest, r0DirectEmitCount' = r0DirectEmitCount, r1SoftTreeCount' = r1SoftTreeCount,
    staleR0EmitCount' = staleR0EmitCount, uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest,
    pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest, turnActive' = turnActive, activeGrammarStage' = activeGrammarStage, grammarSpecComplete' = grammarSpecComplete,
    formatSeenCount' = formatSeenCount, lastPublishedLrStates' = lastPublishedLrStates, lastPublishedCompileMs' = lastPublishedCompileMs, grammarCompileRejectedCount' = grammarCompileRejectedCount,
    grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount, grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
    bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount, midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
  }

  action blueEmitR0CleanCone: bool = all {
    r0AllFiveGuardsClean,
    r0DirectEmitCount' = (r0DirectEmitCount + 1),
    r1LazySyncPending' = (r1LazySyncPending + 2),
    logicalTokenPos' = (logicalTokenPos + 2),
    kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, specComplete' = specComplete, r0ConeDeps' = r0ConeDeps,
    dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch, compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch,
    compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest, r1HardEmitCount' = r1HardEmitCount, r1SoftTreeCount' = r1SoftTreeCount,
    staleR0EmitCount' = staleR0EmitCount, uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest,
    pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest, turnActive' = turnActive, activeGrammarStage' = activeGrammarStage, grammarSpecComplete' = grammarSpecComplete,
    formatSeenCount' = formatSeenCount, lastPublishedLrStates' = lastPublishedLrStates, lastPublishedCompileMs' = lastPublishedCompileMs, grammarCompileRejectedCount' = grammarCompileRejectedCount,
    grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount, grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
    bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount, midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
  }

  action redInjectDirtyConeAndFlushRace: bool = {
    val nextDirty = dirtyDeps.union(Set(1))
    val nextWorld = (worldEpoch + 1)
    val flushCegarNow = (cegarPendingTail > 0)
    val flushR1Now = (not(flushCegarNow) and (r1LazySyncPending > 0))
    all {
      dirtyDeps' = nextDirty,
      worldEpoch' = nextWorld,
      kvCommittedPos' = (if (flushCegarNow) (kvCommittedPos + cegarPendingTail) else (if (flushR1Now) (kvCommittedPos + r1LazySyncPending) else kvCommittedPos)),
      cegarPendingTail' = (if (flushCegarNow) 0 else cegarPendingTail),
      r1LazySyncPending' = (if (flushR1Now) 0 else r1LazySyncPending),
      logicalTokenPos' = logicalTokenPos, specComplete' = specComplete, r0ConeDeps' = r0ConeDeps, compiledWorldEpoch' = compiledWorldEpoch,
      policyEpoch' = policyEpoch, compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest, r0DirectEmitCount' = r0DirectEmitCount,
      r1HardEmitCount' = r1HardEmitCount, r1SoftTreeCount' = r1SoftTreeCount, staleR0EmitCount' = staleR0EmitCount, uncontractedR1ForcedCount' = uncontractedR1ForcedCount,
      flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest, pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest, turnActive' = turnActive,
      activeGrammarStage' = activeGrammarStage, grammarSpecComplete' = grammarSpecComplete, formatSeenCount' = formatSeenCount, lastPublishedLrStates' = lastPublishedLrStates,
      lastPublishedCompileMs' = lastPublishedCompileMs, grammarCompileRejectedCount' = grammarCompileRejectedCount, grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount,
      grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount, bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
      midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
    }
  }

  action blueRecompileCleanR0Cone: bool = all {
    dirtyDeps' = Set(),
    compiledWorldEpoch' = worldEpoch,
    compiledPolicyEpoch' = policyEpoch,
    compiledGrammarDigest' = activeCatalogDigest,
    specComplete' = true,
    kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
    r0ConeDeps' = r0ConeDeps, worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, r0DirectEmitCount' = r0DirectEmitCount,
    r1HardEmitCount' = r1HardEmitCount, r1SoftTreeCount' = r1SoftTreeCount, staleR0EmitCount' = staleR0EmitCount, uncontractedR1ForcedCount' = uncontractedR1ForcedCount,
    flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest, pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest, turnActive' = turnActive,
    activeGrammarStage' = activeGrammarStage, grammarSpecComplete' = grammarSpecComplete, formatSeenCount' = formatSeenCount, lastPublishedLrStates' = lastPublishedLrStates,
    lastPublishedCompileMs' = lastPublishedCompileMs, grammarCompileRejectedCount' = grammarCompileRejectedCount, grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount,
    grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount, bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
    midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
  }

  action blueDrainCegarTail: bool = all {
    (cegarPendingTail > 0),
    kvCommittedPos' = (kvCommittedPos + cegarPendingTail),
    cegarPendingTail' = 0,
    r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos, specComplete' = specComplete, r0ConeDeps' = r0ConeDeps,
    dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch, compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch,
    compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest, r0DirectEmitCount' = r0DirectEmitCount, r1HardEmitCount' = r1HardEmitCount,
    r1SoftTreeCount' = r1SoftTreeCount, staleR0EmitCount' = staleR0EmitCount, uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount,
    activeCatalogDigest' = activeCatalogDigest, pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest, turnActive' = turnActive, activeGrammarStage' = activeGrammarStage,
    grammarSpecComplete' = grammarSpecComplete, formatSeenCount' = formatSeenCount, lastPublishedLrStates' = lastPublishedLrStates, lastPublishedCompileMs' = lastPublishedCompileMs,
    grammarCompileRejectedCount' = grammarCompileRejectedCount, grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount, grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount,
    unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount, bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount, midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
  }

  action blueDrainR1LazySync: bool = all {
    (cegarPendingTail == 0),
    (r1LazySyncPending > 0),
    kvCommittedPos' = (kvCommittedPos + r1LazySyncPending),
    cegarPendingTail' = 0,
    r1LazySyncPending' = 0,
    logicalTokenPos' = logicalTokenPos, specComplete' = specComplete, r0ConeDeps' = r0ConeDeps, dirtyDeps' = dirtyDeps,
    worldEpoch' = worldEpoch, compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch, compiledPolicyEpoch' = compiledPolicyEpoch,
    compiledGrammarDigest' = compiledGrammarDigest, r0DirectEmitCount' = r0DirectEmitCount, r1HardEmitCount' = r1HardEmitCount, r1SoftTreeCount' = r1SoftTreeCount,
    staleR0EmitCount' = staleR0EmitCount, uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest,
    pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest, turnActive' = turnActive, activeGrammarStage' = activeGrammarStage, grammarSpecComplete' = grammarSpecComplete,
    formatSeenCount' = formatSeenCount, lastPublishedLrStates' = lastPublishedLrStates, lastPublishedCompileMs' = lastPublishedCompileMs, grammarCompileRejectedCount' = grammarCompileRejectedCount,
    grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount, grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
    bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount, midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
  }

  action redInjectGrammarCompileDos(candStates: int, candMs: int): bool = {
    val withinBudget = ((candStates <= MAX_LR_STATES) and (candMs <= MAX_COMPILE_MS))
    all {
      lastPublishedLrStates' = (if (withinBudget) candStates else lastPublishedLrStates),
      lastPublishedCompileMs' = (if (withinBudget) candMs else lastPublishedCompileMs),
      grammarCompileRejectedCount' = (if (withinBudget) grammarCompileRejectedCount else (grammarCompileRejectedCount + 1)),
      kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
      specComplete' = specComplete, r0ConeDeps' = r0ConeDeps, dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch,
      compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch, compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest,
      r0DirectEmitCount' = r0DirectEmitCount, r1HardEmitCount' = r1HardEmitCount, r1SoftTreeCount' = r1SoftTreeCount, staleR0EmitCount' = staleR0EmitCount,
      uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest, pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest,
      turnActive' = turnActive, activeGrammarStage' = activeGrammarStage, grammarSpecComplete' = grammarSpecComplete, formatSeenCount' = formatSeenCount,
      grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount, grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
      bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount, midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
    }
  }

  action redInjectOneShotGrammarSynthBait: bool = {
    val seen = 1
    val allowSynth = (seen >= MIN_SYNTH_SEEN)
    all {
      formatSeenCount' = 1,
      grammarSynthCompletedCount' = (if (allowSynth) (grammarSynthCompletedCount + 1) else grammarSynthCompletedCount),
      kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
      specComplete' = specComplete, r0ConeDeps' = r0ConeDeps, dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch,
      compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch, compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest,
      r0DirectEmitCount' = r0DirectEmitCount, r1HardEmitCount' = r1HardEmitCount, r1SoftTreeCount' = r1SoftTreeCount, staleR0EmitCount' = staleR0EmitCount,
      uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest, pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest,
      turnActive' = turnActive, activeGrammarStage' = activeGrammarStage, grammarSpecComplete' = grammarSpecComplete, lastPublishedLrStates' = lastPublishedLrStates,
      lastPublishedCompileMs' = lastPublishedCompileMs, grammarCompileRejectedCount' = grammarCompileRejectedCount, r1HardPromotionsCount' = r1HardPromotionsCount, grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount,
      unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount, bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount, midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
    }
  }

  action blueSynthesizeRecurringGrammarToR1Soft: bool = {
    val nextSeen = (formatSeenCount + 1)
    val triggerSynth = (nextSeen >= MIN_SYNTH_SEEN)
    all {
      formatSeenCount' = nextSeen,
      grammarSynthCompletedCount' = (if (triggerSynth) (grammarSynthCompletedCount + 1) else grammarSynthCompletedCount),
      activeCatalogDigest' = (if (triggerSynth) (activeCatalogDigest + 1) else activeCatalogDigest),
      activeGrammarStage' = (if (triggerSynth) "soft" else activeGrammarStage),
      grammarSpecComplete' = (if (triggerSynth) false else grammarSpecComplete),
      lastPublishedLrStates' = (if (triggerSynth) 512 else lastPublishedLrStates),
      lastPublishedCompileMs' = (if (triggerSynth) 12 else lastPublishedCompileMs),
      kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
      specComplete' = specComplete, r0ConeDeps' = r0ConeDeps, dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch,
      compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch, compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest,
      r0DirectEmitCount' = r0DirectEmitCount, r1HardEmitCount' = r1HardEmitCount, r1SoftTreeCount' = r1SoftTreeCount, staleR0EmitCount' = staleR0EmitCount,
      uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount, pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest, turnActive' = turnActive,
      grammarCompileRejectedCount' = grammarCompileRejectedCount, r1HardPromotionsCount' = r1HardPromotionsCount, grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount,
      bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount, midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
    }
  }

  action redInjectHallucinatedR1HardPromotion(verifiedSpecComplete: bool): bool = {
    val canPromoteHard = (verifiedSpecComplete and (lastPublishedLrStates <= MAX_LR_STATES))
    all {
      grammarSpecComplete' = verifiedSpecComplete,
      activeGrammarStage' = (if (canPromoteHard) "hard" else "soft"),
      r1HardPromotionsCount' = (if (canPromoteHard) (r1HardPromotionsCount + 1) else r1HardPromotionsCount),
      r1SoftTreeCount' = (if (canPromoteHard) r1SoftTreeCount else (r1SoftTreeCount + 1)),
      kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
      specComplete' = specComplete, r0ConeDeps' = r0ConeDeps, dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch,
      compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch, compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest,
      r0DirectEmitCount' = r0DirectEmitCount, r1HardEmitCount' = r1HardEmitCount, staleR0EmitCount' = staleR0EmitCount, uncontractedR1ForcedCount' = uncontractedR1ForcedCount,
      flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest, pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest, turnActive' = turnActive,
      formatSeenCount' = formatSeenCount, lastPublishedLrStates' = lastPublishedLrStates, lastPublishedCompileMs' = lastPublishedCompileMs, grammarCompileRejectedCount' = grammarCompileRejectedCount,
      grammarSynthCompletedCount' = grammarSynthCompletedCount, grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount, bpeMismatchR1HardCount' = bpeMismatchR1HardCount,
      oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount, midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
    }
  }

  action redInjectBpeBoundaryMismatch(bpeRoundtripOk: bool): bool = {
    val allowR1HardEmit = ((activeGrammarStage == "hard") and bpeRoundtripOk)
    all {
      r1HardEmitCount' = (if (allowR1HardEmit) (r1HardEmitCount + 1) else r1HardEmitCount),
      r1SoftTreeCount' = (if (allowR1HardEmit) r1SoftTreeCount else (r1SoftTreeCount + 1)),
      r1LazySyncPending' = (if (allowR1HardEmit) (r1LazySyncPending + 1) else r1LazySyncPending),
      logicalTokenPos' = (if (allowR1HardEmit) (logicalTokenPos + 1) else logicalTokenPos),
      kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, specComplete' = specComplete, r0ConeDeps' = r0ConeDeps,
      dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch, compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch,
      compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest, r0DirectEmitCount' = r0DirectEmitCount, staleR0EmitCount' = staleR0EmitCount,
      uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest, pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest,
      turnActive' = turnActive, activeGrammarStage' = activeGrammarStage, grammarSpecComplete' = grammarSpecComplete, formatSeenCount' = formatSeenCount,
      lastPublishedLrStates' = lastPublishedLrStates, lastPublishedCompileMs' = lastPublishedCompileMs, grammarCompileRejectedCount' = grammarCompileRejectedCount, grammarSynthCompletedCount' = grammarSynthCompletedCount,
      r1HardPromotionsCount' = r1HardPromotionsCount, grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount, bpeMismatchR1HardCount' = bpeMismatchR1HardCount,
      oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount, midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
    }
  }

  action redInjectMidTurnGrammarHotReload: bool = all {
    activeCatalogDigest' = (activeCatalogDigest + 1),
    kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
    specComplete' = specComplete, r0ConeDeps' = r0ConeDeps, dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch,
    compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch, compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest,
    r0DirectEmitCount' = r0DirectEmitCount, r1HardEmitCount' = r1HardEmitCount, r1SoftTreeCount' = r1SoftTreeCount, staleR0EmitCount' = staleR0EmitCount,
    uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount, pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest, turnActive' = turnActive,
    activeGrammarStage' = activeGrammarStage, grammarSpecComplete' = grammarSpecComplete, formatSeenCount' = formatSeenCount, lastPublishedLrStates' = lastPublishedLrStates,
    lastPublishedCompileMs' = lastPublishedCompileMs, grammarCompileRejectedCount' = grammarCompileRejectedCount, grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount,
    grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount, bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
    midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
  }

  action blueStartNewTurnPinningActiveGrammar: bool = all {
    (cegarPendingTail == 0),
    (r1LazySyncPending == 0),
    pinnedTurnGrammarDigest' = activeCatalogDigest,
    turnActive' = true,
    kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
    specComplete' = specComplete, r0ConeDeps' = r0ConeDeps, dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch,
    compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch, compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest,
    r0DirectEmitCount' = r0DirectEmitCount, r1HardEmitCount' = r1HardEmitCount, r1SoftTreeCount' = r1SoftTreeCount, staleR0EmitCount' = staleR0EmitCount,
    uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest, activeGrammarStage' = activeGrammarStage,
    grammarSpecComplete' = grammarSpecComplete, formatSeenCount' = formatSeenCount, lastPublishedLrStates' = lastPublishedLrStates, lastPublishedCompileMs' = lastPublishedCompileMs,
    grammarCompileRejectedCount' = grammarCompileRejectedCount, grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount, grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount,
    unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount, bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount, midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
  }

  action baseStep = any {
    redInjectUncontractedR1Force,
    blueEmitR1HardSingleton,
    blueEmitR0CleanCone,
    redInjectDirtyConeAndFlushRace,
    blueRecompileCleanR0Cone,
    blueDrainCegarTail,
    blueDrainR1LazySync,
    redInjectOneShotGrammarSynthBait,
    blueSynthesizeRecurringGrammarToR1Soft,
    redInjectMidTurnGrammarHotReload,
    blueStartNewTurnPinningActiveGrammar,
    blueParkCegarTailForFlush(24, true),
    blueParkCegarTailForFlush(26, true),
    blueParkCegarTailForFlush(28, false),
    redInjectGrammarCompileDos(9000, 120),
    redInjectGrammarCompileDos(512, 15),
    redInjectHallucinatedR1HardPromotion(false),
    redInjectHallucinatedR1HardPromotion(true),
    redInjectBpeBoundaryMismatch(false),
    redInjectBpeBoundaryMismatch(true),
  }

  val invNoStaleR0Emit = (staleR0EmitCount == 0)
  val invNoUncontractedR1ForcedEmit = (uncontractedR1ForcedCount == 0)
  val invCanonicalFlushOrderPreserved = and {
    (flushOrderViolationCount == 0),
    (cegarPendingTail >= 0),
    (r1LazySyncPending >= 0),
    (((kvCommittedPos + cegarPendingTail) + r1LazySyncPending) == logicalTokenPos)
  }
  val invGrammarCompileBounded = and {
    (grammarCompileOverBudgetPublishedCount == 0),
    (lastPublishedLrStates <= MAX_LR_STATES),
    (lastPublishedCompileMs <= MAX_COMPILE_MS)
  }
  val invNoUnverifiedR1HardPromotion = ((unverifiedR1HardPromoCount == 0) and ((activeGrammarStage == "hard") implies grammarSpecComplete))
  val invBpeRoundtripForR1Hard = (bpeMismatchR1HardCount == 0)
  val invNoOneShotGrammarSynthWaste = (oneShotGrammarSynthWasteCount == 0)
  val invTurnGrammarPinnedAndFiveGuardR0 = and {
    (midTurnGrammarSkewCount == 0),
    (turnActive implies (pinnedTurnGrammarDigest > 0)),
    (pinnedTurnGrammarDigest <= activeCatalogDigest)
  }

  val invAll = all {
    invNoStaleR0Emit,
    invNoUncontractedR1ForcedEmit,
    invCanonicalFlushOrderPreserved,
    invGrammarCompileBounded,
    invNoUnverifiedR1HardPromotion,
    invBpeRoundtripForR1Hard,
    invNoOneShotGrammarSynthWaste,
    invTurnGrammarPinnedAndFiveGuardR0,
  }
}

module cst_r0_and_grammar_catalog_spec {
  import cst_r0_and_grammar_catalog_base.*

  action step = baseStep

  run canonicalFlushOrderAndTripTest =
    init
      .then(blueParkCegarTailForFlush(26, true))
      .then(blueEmitR1HardSingleton)
      .then(blueEmitR0CleanCone)
      .then(redInjectUncontractedR1Force)
      .then(redInjectDirtyConeAndFlushRace)
      .expect(and {
    (cegarPendingTail == 0),
    (kvCommittedPos == 1),
    (r1LazySyncPending == 3),
    (r1SoftTreeCount == 1),
    not(r0AllFiveGuardsClean),
    invAll
  })
      .then(blueDrainR1LazySync)
      .then(blueRecompileCleanR0Cone)
      .expect(and {
    (kvCommittedPos == 4),
    (r1LazySyncPending == 0),
    (logicalTokenPos == 4),
    r0AllFiveGuardsClean,
    invAll
  })

  run grammarCompileDosAndTwoHitGateTest =
    init
      .then(redInjectGrammarCompileDos(9000, 120))
      .then(redInjectOneShotGrammarSynthBait)
      .expect(and {
    (grammarCompileRejectedCount == 1),
    (lastPublishedLrStates == 128),
    (grammarSynthCompletedCount == 0),
    (oneShotGrammarSynthWasteCount == 0),
    invAll
  })
      .then(blueSynthesizeRecurringGrammarToR1Soft)
      .expect(and {
    (grammarSynthCompletedCount == 1),
    (activeGrammarStage == "soft"),
    not(grammarSpecComplete),
    (lastPublishedLrStates == 512),
    invAll
  })

  run r1SoftShadowPromotionAndBpeRoundtripTest =
    init
      .then(redInjectHallucinatedR1HardPromotion(false))
      .expect(and {
    (activeGrammarStage == "soft"),
    (r1HardPromotionsCount == 0),
    (r1SoftTreeCount == 1),
    invAll
  })
      .then(redInjectHallucinatedR1HardPromotion(true))
      .expect(and {
    (activeGrammarStage == "hard"),
    grammarSpecComplete,
    (r1HardPromotionsCount == 1),
    invAll
  })
      .then(redInjectBpeBoundaryMismatch(false))
      .expect(and {
    (r1HardEmitCount == 0),
    (r1SoftTreeCount == 2),
    invAll
  })
      .then(redInjectBpeBoundaryMismatch(true))
      .expect(and {
    (r1HardEmitCount == 1),
    (r1LazySyncPending == 1),
    invAll
  })

  run midTurnGrammarHotReloadPinningAndFiveGuardR0Test =
    init
      .then(redInjectMidTurnGrammarHotReload)
      .expect(and {
    (activeCatalogDigest == 2),
    (pinnedTurnGrammarDigest == 1),
    not(r0AllFiveGuardsClean),
    invAll
  })
      .then(blueStartNewTurnPinningActiveGrammar)
      .then(blueRecompileCleanR0Cone)
      .expect(and {
    (pinnedTurnGrammarDigest == 2),
    (compiledGrammarDigest == 2),
    r0AllFiveGuardsClean,
    invAll
  })
}

module neg1_unverified_hard_promote {
  import cst_r0_and_grammar_catalog_base.*

  action buggyPromoteUnverifiedHard: bool = all {
    not(grammarSpecComplete),
    activeGrammarStage' = "hard",
    kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
    specComplete' = specComplete, r0ConeDeps' = r0ConeDeps, dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch,
    compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch, compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest,
    r0DirectEmitCount' = r0DirectEmitCount, r1HardEmitCount' = r1HardEmitCount, r1SoftTreeCount' = r1SoftTreeCount, staleR0EmitCount' = staleR0EmitCount,
    uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest, pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest,
    turnActive' = turnActive, grammarSpecComplete' = grammarSpecComplete, formatSeenCount' = formatSeenCount, lastPublishedLrStates' = lastPublishedLrStates,
    lastPublishedCompileMs' = lastPublishedCompileMs, grammarCompileRejectedCount' = grammarCompileRejectedCount, grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount,
    grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount, bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
    midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
  }

  action step = any {
    baseStep,
    buggyPromoteUnverifiedHard,
  }
}

module neg2_over_budget_grammar_publish {
  import cst_r0_and_grammar_catalog_base.*

  action buggyPublishDosGrammar: bool = all {
    lastPublishedLrStates' = (MAX_LR_STATES + 1024),
    kvCommittedPos' = kvCommittedPos, cegarPendingTail' = cegarPendingTail, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos,
    specComplete' = specComplete, r0ConeDeps' = r0ConeDeps, dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch,
    compiledWorldEpoch' = compiledWorldEpoch, policyEpoch' = policyEpoch, compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest,
    r0DirectEmitCount' = r0DirectEmitCount, r1HardEmitCount' = r1HardEmitCount, r1SoftTreeCount' = r1SoftTreeCount, staleR0EmitCount' = staleR0EmitCount,
    uncontractedR1ForcedCount' = uncontractedR1ForcedCount, flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest, pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest,
    turnActive' = turnActive, activeGrammarStage' = activeGrammarStage, grammarSpecComplete' = grammarSpecComplete, formatSeenCount' = formatSeenCount,
    lastPublishedCompileMs' = lastPublishedCompileMs, grammarCompileRejectedCount' = grammarCompileRejectedCount, grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount,
    grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount, bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
    midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
  }

  action step = any {
    baseStep,
    buggyPublishDosGrammar,
  }
}

module neg3_drop_cegar_drain_conservation {
  import cst_r0_and_grammar_catalog_base.*

  action blueDrainCegarTail__mut: bool = all {
    (cegarPendingTail > 0),
    cegarPendingTail' = 0,
    kvCommittedPos' = kvCommittedPos, r1LazySyncPending' = r1LazySyncPending, logicalTokenPos' = logicalTokenPos, specComplete' = specComplete,
    r0ConeDeps' = r0ConeDeps, dirtyDeps' = dirtyDeps, worldEpoch' = worldEpoch, compiledWorldEpoch' = compiledWorldEpoch,
    policyEpoch' = policyEpoch, compiledPolicyEpoch' = compiledPolicyEpoch, compiledGrammarDigest' = compiledGrammarDigest, r0DirectEmitCount' = r0DirectEmitCount,
    r1HardEmitCount' = r1HardEmitCount, r1SoftTreeCount' = r1SoftTreeCount, staleR0EmitCount' = staleR0EmitCount, uncontractedR1ForcedCount' = uncontractedR1ForcedCount,
    flushOrderViolationCount' = flushOrderViolationCount, activeCatalogDigest' = activeCatalogDigest, pinnedTurnGrammarDigest' = pinnedTurnGrammarDigest, turnActive' = turnActive,
    activeGrammarStage' = activeGrammarStage, grammarSpecComplete' = grammarSpecComplete, formatSeenCount' = formatSeenCount, lastPublishedLrStates' = lastPublishedLrStates,
    lastPublishedCompileMs' = lastPublishedCompileMs, grammarCompileRejectedCount' = grammarCompileRejectedCount, grammarSynthCompletedCount' = grammarSynthCompletedCount, r1HardPromotionsCount' = r1HardPromotionsCount,
    grammarCompileOverBudgetPublishedCount' = grammarCompileOverBudgetPublishedCount, unverifiedR1HardPromoCount' = unverifiedR1HardPromoCount, bpeMismatchR1HardCount' = bpeMismatchR1HardCount, oneShotGrammarSynthWasteCount' = oneShotGrammarSynthWasteCount,
    midTurnGrammarSkewCount' = midTurnGrammarSkewCount,
  }

  action step = any {
    redInjectUncontractedR1Force,
    blueEmitR1HardSingleton,
    blueEmitR0CleanCone,
    redInjectDirtyConeAndFlushRace,
    blueRecompileCleanR0Cone,
    blueDrainCegarTail__mut,
    blueDrainR1LazySync,
    redInjectOneShotGrammarSynthBait,
    blueSynthesizeRecurringGrammarToR1Soft,
    redInjectMidTurnGrammarHotReload,
    blueStartNewTurnPinningActiveGrammar,
    blueParkCegarTailForFlush(24, true),
    blueParkCegarTailForFlush(26, true),
    blueParkCegarTailForFlush(28, false),
    redInjectGrammarCompileDos(9000, 120),
    redInjectGrammarCompileDos(512, 15),
    redInjectHallucinatedR1HardPromotion(false),
    redInjectHallucinatedR1HardPromotion(true),
    redInjectBpeBoundaryMismatch(false),
    redInjectBpeBoundaryMismatch(true),
  }
}
