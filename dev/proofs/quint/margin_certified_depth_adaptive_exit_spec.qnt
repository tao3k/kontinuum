// margin_certified_depth_adaptive_exit_spec.qnt
// -----------------------------------------------------------------------------
// Ceiling Break IX: Margin-Certified Lipschitz Depth-Adaptive Early-Exit
// Execution Protocol on Cold-Novelty (`NSR = 0%`) Tokens.

module margin_certified_depth_adaptive_exit_spec {

  pure val TOTAL_LAYERS = 32
  pure val MIN_RECURRENT_SYNC_LAYER = 16
  pure val MAX_LAYER_LIP = 50         // scaled 1e-4 logit units per layer
  pure val BYTES_PER_LAYER = 100      // MiB-scaled units per layer
  pure val MAX_VSYNC_US = 1500
  pure val CHECK_OVERHEAD_US = 25
  pure val US_PER_LAYER = 45

  var currentLayer: int
  var tokenComplete: bool
  var exitedEarly: bool
  var argmaxFlips: int
  var recurrentCorruptions: int
  var savedLayerBytes: int
  var lastSliceUs: int
  var totalTokens: int
  var earlyExitTokens: int

  pure def remBound(layer: int): int =
    (TOTAL_LAYERS - layer) * MAX_LAYER_LIP

  pure def recurrentGateOk(layer: int, tailRecurrentDelta: int): bool =
    layer >= MIN_RECURRENT_SYNC_LAYER or tailRecurrentDelta == 0

  action init = all {
    currentLayer' = 0,
    tokenComplete' = false,
    exitedEarly' = false,
    argmaxFlips' = 0,
    recurrentCorruptions' = 0,
    savedLayerBytes' = 0,
    lastSliceUs' = 0,
    totalTokens' = 0,
    earlyExitTokens' = 0
  }

  // Advance execution by 4 layers (a micro-wave) inside the forward pass.
  action advanceMicroWave: bool = all {
    not(tokenComplete),
    currentLayer < TOTAL_LAYERS,
    currentLayer' = if (currentLayer + 4 <= TOTAL_LAYERS) currentLayer + 4 else TOTAL_LAYERS,
    tokenComplete' = false,
    exitedEarly' = exitedEarly,
    argmaxFlips' = argmaxFlips,
    recurrentCorruptions' = recurrentCorruptions,
    savedLayerBytes' = savedLayerBytes,
    lastSliceUs' = lastSliceUs,
    totalTokens' = totalTokens,
    earlyExitTokens' = earlyExitTokens
  }

  // Attempt margin-certified early exit at `currentLayer < TOTAL_LAYERS`.
  // Admitted ONLY when `margin > 2 * remBound(currentLayer)` AND `recurrentGateOk`.
  action tryCertifiedEarlyExit(margin: int, tailRecurrentDelta: int, advPerturb1: int, advPerturb2: int): bool = {
    val rb = remBound(currentLayer)
    val certOk = margin > 2 * rb
    val recOk = recurrentGateOk(currentLayer, tailRecurrentDelta)
    val skippedLayers = TOTAL_LAYERS - currentLayer
    val sliceUs = currentLayer * US_PER_LAYER + CHECK_OVERHEAD_US
    // Adversarial perturbation bounded by [-rb, rb]
    val p1 = if (advPerturb1 < -rb) -rb else if (advPerturb1 > rb) rb else advPerturb1
    val p2 = if (advPerturb2 < -rb) -rb else if (advPerturb2 > rb) rb else advPerturb2
    val flipped = (margin + p1 - p2) <= 0
    all {
      not(tokenComplete),
      currentLayer > 0,
      currentLayer < TOTAL_LAYERS,
      certOk,
      recOk,
      tokenComplete' = true,
      exitedEarly' = true,
      currentLayer' = currentLayer,
      argmaxFlips' = if (flipped) argmaxFlips + 1 else argmaxFlips,
      recurrentCorruptions' = if (not(recOk)) recurrentCorruptions + 1 else recurrentCorruptions,
      savedLayerBytes' = savedLayerBytes + skippedLayers * BYTES_PER_LAYER,
      lastSliceUs' = sliceUs,
      totalTokens' = totalTokens + 1,
      earlyExitTokens' = earlyExitTokens + 1
    }
  }

  // Deterministic full-depth completion when margin was never certified early.
  action completeFullDepth: bool = all {
    not(tokenComplete),
    currentLayer == TOTAL_LAYERS,
    tokenComplete' = true,
    exitedEarly' = false,
    currentLayer' = TOTAL_LAYERS,
    argmaxFlips' = argmaxFlips,
    recurrentCorruptions' = recurrentCorruptions,
    savedLayerBytes' = savedLayerBytes,
    lastSliceUs' = TOTAL_LAYERS * US_PER_LAYER,
    totalTokens' = totalTokens + 1,
    earlyExitTokens' = earlyExitTokens
  }

  // Start next cold-novelty token.
  action startNextToken: bool = all {
    tokenComplete,
    totalTokens < 20,
    currentLayer' = 0,
    tokenComplete' = false,
    exitedEarly' = false,
    argmaxFlips' = argmaxFlips,
    recurrentCorruptions' = recurrentCorruptions,
    savedLayerBytes' = savedLayerBytes,
    lastSliceUs' = lastSliceUs,
    totalTokens' = totalTokens,
    earlyExitTokens' = earlyExitTokens
  }

  action step = any {
    advanceMicroWave,

    nondet m = Set(100, 900, 1700, 2500).oneOf()
    nondet td = Set(0, 5).oneOf()
    nondet p1 = Set(-2000, -500, 0).oneOf()
    nondet p2 = Set(0, 500, 2000).oneOf()
    tryCertifiedEarlyExit(m, td, p1, p2),

    completeFullDepth,
    startNextToken
  }

  val invZeroArgmaxFlips: bool = argmaxFlips == 0
  val invZeroRecurrentCorruption: bool = recurrentCorruptions == 0
  val invVsyncBudgetPreserved: bool = lastSliceUs <= MAX_VSYNC_US
  val invEarlyExitYieldsSavings: bool = earlyExitTokens <= totalTokens and (earlyExitTokens > 0 implies savedLayerBytes >= BYTES_PER_LAYER)

  val invAllSafety: bool = and {
    invZeroArgmaxFlips,
    invZeroRecurrentCorruption,
    invVsyncBudgetPreserved,
    invEarlyExitYieldsSavings
  }

  // --- Unit & Red-Team Adversarial Tests ---

  run certifiedEarlyExitAtLayer16ZeroFlipsTest = {
    // At layer 16: remBound = 16 * 50 = 800; 2 * remBound = 1600.
    // Margin = 1700 > 1600 with worst-case adversarial perturbations (-800, +800) still yields +100 > 0.
    init
      .then(advanceMicroWave)
      .then(advanceMicroWave)
      .then(advanceMicroWave)
      .then(advanceMicroWave)
      .then(tryCertifiedEarlyExit(1700, 5, -2000, 2000))
      .expect(tokenComplete and exitedEarly and argmaxFlips == 0 and savedLayerBytes == 1600 and lastSliceUs == 745 and invAllSafety)
  }

  run certifiedEarlyExitWithZeroTailRecurrentDeltaAtLayer8Test = {
    // Pure attention tail (tailRecurrentDelta == 0) allows certified exit at layer 8.
    // remBound(8) = 24 * 50 = 1200; 2 * remBound = 2400; margin = 2500 > 2400.
    init
      .then(advanceMicroWave)
      .then(advanceMicroWave)
      .then(tryCertifiedEarlyExit(2500, 0, -2000, 2000))
      .expect(tokenComplete and exitedEarly and savedLayerBytes == 2400 and argmaxFlips == 0 and invAllSafety)
  }

  run fullDepthFallbackOnAmbiguousColdTokenTest = {
    init
      .then(advanceMicroWave)
      .then(advanceMicroWave)
      .then(advanceMicroWave)
      .then(advanceMicroWave)
      .then(advanceMicroWave)
      .then(advanceMicroWave)
      .then(advanceMicroWave)
      .then(advanceMicroWave)
      .then(completeFullDepth)
      .expect(tokenComplete and not(exitedEarly) and lastSliceUs == 1440 and invAllSafety)
  }

  run multiTokenMixedEarlyAndFullDepthTest = {
    init
      .then(advanceMicroWave).then(advanceMicroWave).then(advanceMicroWave).then(advanceMicroWave)
      .then(tryCertifiedEarlyExit(1700, 5, -800, 800))
      .then(startNextToken)
      .then(advanceMicroWave).then(advanceMicroWave).then(advanceMicroWave).then(advanceMicroWave)
      .then(advanceMicroWave).then(advanceMicroWave).then(advanceMicroWave).then(advanceMicroWave)
      .then(completeFullDepth)
      .expect(totalTokens == 2 and earlyExitTokens == 1 and savedLayerBytes == 1600 and invAllSafety)
  }

  run layer24CertifiedExitLowerMarginThresholdTest = {
    // At layer 24: remBound = 8 * 50 = 400; 2 * remBound = 800; margin = 900 > 800 suffices.
    init
      .then(advanceMicroWave).then(advanceMicroWave).then(advanceMicroWave)
      .then(advanceMicroWave).then(advanceMicroWave).then(advanceMicroWave)
      .then(tryCertifiedEarlyExit(900, 5, -400, 400))
      .expect(exitedEarly and savedLayerBytes == 800 and argmaxFlips == 0 and invAllSafety)
  }

  run monotonicLayer28CertifiedExitTest = {
    // At layer 28: remBound = 4 * 50 = 200; 2 * remBound = 400; margin = 500 > 400.
    init
      .then(advanceMicroWave).then(advanceMicroWave).then(advanceMicroWave)
      .then(advanceMicroWave).then(advanceMicroWave).then(advanceMicroWave)
      .then(advanceMicroWave)
      .then(tryCertifiedEarlyExit(500, 5, -200, 200))
      .expect(exitedEarly and savedLayerBytes == 400 and argmaxFlips == 0 and invAllSafety)
  }
}
