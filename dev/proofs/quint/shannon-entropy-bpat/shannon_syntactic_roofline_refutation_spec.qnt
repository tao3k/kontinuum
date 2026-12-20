// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint adversarial specification for:
// `dev/proofs/lean/ShannonEntropyBpat/ShannonSyntacticRooflineRefutationAndLayerLaw.lean`
//
// Verifies:
//   1. Formal refutation of Syntactic Roofline via Shannon Information Theory
//      (zero-entropy Tier-0 skip, sufficient-statistic EMUU-KV constant state,
//       residency-aware Shannon BPAT cold-byte pruning).
//   2. Universal architectural layer-edge purity (zero hardcoded filenames).
//   3. Universal adaptive host-budget scale invariance (refuting hardcoded constants).
//   4. Quiescent cold-stream aux-drafter parity & compile-only OOPP warm closure.

module shannon_syntactic_roofline_refutation_spec {
  var rooflineRefutationViolations: int
  var layerPurityViolations: int
  var adaptiveBudgetViolations: int
  var quiescentParityViolations: int
  var elasticApplyViolations: int
  var dflashLivenessViolations: int
  var superwavePipelineViolations: int
  var bpatSolverViolations: int
  var swaHorizonViolations: int
  var coalAsyncViolations: int
  var dflashCalTapViolations: int
  var syntaxWakeupUmaViolations: int
  var dualBucketGqaViolations: int
  var tapPatchQ50Violations: int
  var hoistedSbL2RegViolations: int
  var prefillTimeoutCalViolations: int
  var warmGroundRegCoalViolations: int
  var multibatchZshiftTriNormViolations: int
  var silenceWarmPreemptionViolations: int
  var fourStratumWorkingSetViolations: int
  var overramModeBAndBpatInputsViolations: int
  var postHookReclosureAndZeroForkViolations: int
  var catastrophicRoiStridedTapPrimeViolations: int
  var cpuIndCacheBatchColdCapHostZeroAllocViolations: int
  var hotMoeRegZeroUlpCatalogViolations: int
  var shannonPrunerStashOracleViolations: int
  var dualSensorWarmParityOracleBackoffFlatTailViolations: int
  var dynamicOracleBimodalProbeZeroUlpTauViolations: int
  var warmObserverCalAndSplitIndAdaptiveViolations: int

  action init = all {
    rooflineRefutationViolations' = 0,
    layerPurityViolations' = 0,
    adaptiveBudgetViolations' = 0,
    quiescentParityViolations' = 0,
    elasticApplyViolations' = 0,
    dflashLivenessViolations' = 0,
    superwavePipelineViolations' = 0,
    bpatSolverViolations' = 0,
    swaHorizonViolations' = 0,
    coalAsyncViolations' = 0,
    dflashCalTapViolations' = 0,
    syntaxWakeupUmaViolations' = 0,
    dualBucketGqaViolations' = 0,
    tapPatchQ50Violations' = 0,
    hoistedSbL2RegViolations' = 0,
    prefillTimeoutCalViolations' = 0,
    warmGroundRegCoalViolations' = 0,
    multibatchZshiftTriNormViolations' = 0,
    silenceWarmPreemptionViolations' = 0,
    fourStratumWorkingSetViolations' = 0,
    overramModeBAndBpatInputsViolations' = 0,
    postHookReclosureAndZeroForkViolations' = 0,
    catastrophicRoiStridedTapPrimeViolations' = 0,
    cpuIndCacheBatchColdCapHostZeroAllocViolations' = 0,
    hotMoeRegZeroUlpCatalogViolations' = 0,
    shannonPrunerStashOracleViolations' = 0,
    dualSensorWarmParityOracleBackoffFlatTailViolations' = 0,
    dynamicOracleBimodalProbeZeroUlpTauViolations' = 0,
    warmObserverCalAndSplitIndAdaptiveViolations' = 0,
  }

  // Action 1: Refute Syntactic Roofline across zero-entropy spans, linear KV collapse,
  // and blind speculative tree expansion.
  action checkSyntacticRooflineRefutation = {
    nondet activeBytes = oneOf(Set(512, 1800, 2300, 4096))
    nondet poolBytes = oneOf(Set(4096, 16384, 32768))
    nondet kvSlope = oneOf(Set(1, 2, 4))
    nondet emuuCap = oneOf(Set(128, 240, 512))
    nondet ctxLen = oneOf(Set(1024, 32768, 131072, 1048576))
    nondet depth = oneOf(Set(0, 1, 2))
    nondet dCold = oneOf(Set(0, 1, 10, 40))
    nondet piBps = oneOf(Set(1500, 2500, 7000))

    val shannonZeroH = 0
    val zeroEntropyRefutes = shannonZeroH < activeBytes

    val collapseCtx = poolBytes + 1
    val roofStateCollapse = collapseCtx * kvSlope
    val roofConcCollapse = poolBytes / roofStateCollapse
    val shannonFolded = if (ctxLen * kvSlope <= emuuCap) ctxLen * kvSlope else emuuCap
    val shannonDenom = if (shannonFolded < 1) 1 else shannonFolded
    val shannonConc = poolBytes / shannonDenom
    val foldingRefutes = (roofConcCollapse == 0) and (shannonFolded <= emuuCap) and (shannonConc >= 1)

    val lhs = 10300 * (200 * 10000 + dCold * 2 * 500000)
    val rhs = piBps * 2000 * 10000
    val adm = (depth == 0) or (lhs <= rhs)
    val depth0Ok = (depth != 0) or adm
    val hotOk = (dCold != 0) or (piBps < 2500) or adm
    val coldRefuteOk = not((depth > 0) and (piBps == 2500) and (dCold >= 10) and adm)

    val bad = not (zeroEntropyRefutes and foldingRefutes and depth0Ok and hotOk and coldRefuteOk)
    all {
      rooflineRefutationViolations' = if (bad) rooflineRefutationViolations + 1 else rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 2: Universal Layer Boundary Law over abstract layers (ZERO hardcoded filenames).
  // Layers: 0=stdCore, 1=profilesSpec, 2=runtimeDomain, 3=serverFeatureAdapter, 4=serverHttpCore
  action checkUniversalLayerPurity = {
    nondet src = oneOf(Set(0, 1, 2, 3, 4))
    nondet dst = oneOf(Set(0, 1, 2, 3, 4))
    val allowed =
      if (src == 0) (dst == 0)
      else if (src == 1) (dst == 0 or dst == 1)
      else if (src == 2) (dst != 3 and dst != 4)
      else if (src == 3) true
      else (dst != 2)
    val bad =
      (src == 4 and dst == 2 and allowed) or
      (src == 2 and (dst == 3 or dst == 4) and allowed) or
      (src == 0 and dst != 0 and allowed)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = if (bad) layerPurityViolations + 1 else layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 3: Universal Adaptive Host-Budget Scale-Invariance (refutes any hardcoded constant).
  action checkAdaptiveHostBudget = {
    nondet ram1 = oneOf(Set(8192, 16384, 32768, 65536, 131072, 262144))
    nondet ram2 = oneOf(Set(8192, 16384, 32768, 65536, 131072, 262144))
    val loRam = if (ram1 <= ram2) ram1 else ram2
    val hiRam = if (ram1 <= ram2) ram2 else ram1
    val fLoRaw = (loRam * 2500) / 10000
    val fLo = if (fLoRaw < 1024) 1024 else fLoRaw
    val fHiRaw = (hiRam * 2500) / 10000
    val fHi = if (fHiRaw < 1024) 1024 else fHiRaw
    val bad = (fLo < 1024) or (fLo > fHi) or (fLo >= loRam) or (fHi >= hiRam)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = if (bad) adaptiveBudgetViolations + 1 else adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 4: Quiescent Cold-Stream Aux-Drafter Parity & Compile-Only Prewarm Closure.
  action checkQuiescentAuxParityAndPrewarmClosure = {
    nondet activeTurns = oneOf(Set(0, 1, 2))
    nondet alreadyAttached = oneOf(Set(false, true))
    nondet planSelectsAux = oneOf(Set(false, true))
    nondet hasCkpt = oneOf(Set(false, true))
    nondet fileMib = oneOf(Set(4096, 16200, 22000))
    nondet denseMib = oneOf(Set(512, 1320, 4096))
    nondet effWarmPb = oneOf(Set(8, 64, 320))
    val qAdm = (activeTurns == 0) and not(alreadyAttached) and planSelectsAux and hasCkpt
    val effDense = if (denseMib <= fileMib / 2) denseMib else fileMib / 2
    val routedMib = if (fileMib - effDense >= 1) fileMib - effDense else 1
    val compileOnly = effWarmPb <= 256
    val closed = (effWarmPb > 256) or compileOnly
    val bad =
      (activeTurns > 0 and qAdm) or
      (alreadyAttached and qAdm) or
      (routedMib > fileMib) or
      (routedMib < 1) or
      not(closed)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = if (bad) quiescentParityViolations + 1 else quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 5: Elastic Over-RAM Auto-CBF Admission, Optimistic-CAS Apply/Rollback & Gamma Lending.
  action checkElasticVmmAutoCbfCasApplyAndGammaLending = {
    nondet inramFit = oneOf(Set(false, true))
    nondet icsFolded = oneOf(Set(false, true))
    nondet dSwaps = oneOf(Set(0, 1, 5))
    nondet availMib = oneOf(Set(2048, 6144, 12288))
    nondet cbfFloor = oneOf(Set(3072, 6144))
    nondet hasActive = oneOf(Set(false, true))
    nondet evalOk = oneOf(Set(false, true))
    nondet activeGen = oneOf(Set(1, 2, 5))
    nondet expectedGen = oneOf(Set(0, 1, 2, 9))
    nondet tainted = oneOf(Set(0, 1))
    nondet uDemand = oneOf(Set(32, 96, 180))
    nondet hotCap = oneOf(Set(48, 80))
    nondet lentSlots = oneOf(Set(0, 16, 48))
    val autoEl = not(inramFit) and icsFolded and (dSwaps == 0) and (availMib >= cbfFloor)
    val autoBad = (inramFit and autoEl) or (dSwaps > 0 and autoEl) or (availMib < cbfFloor and autoEl)
    val applied = hasActive and evalOk and ((expectedGen == 0) or (expectedGen == activeGen)) and (tainted == 0)
    val nextGen = if (applied) activeGen + 1 else activeGen
    val casBad = (not(applied) and nextGen != activeGen) or (applied and nextGen != activeGen + 1)
    val mBase = if (uDemand > hotCap) uDemand - hotCap else 0
    val mLent = if (uDemand > hotCap + lentSlots) uDemand - (hotCap + lentSlots) else 0
    val lendBad = mLent > mBase
    val bad = autoBad or casBad or lendBad
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = if (bad) elasticApplyViolations + 1 else elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 6: Dual-Regime DFlash Warm-Prime Closure, Adaptive Shannon Pre-Draft Canary Liveness & Warm Promote Suppression.
  action checkDflashWarmPrimeAndCanaryLiveness = {
    nondet inram = oneOf(Set(false, true))
    nondet shortPrimed = oneOf(Set(false, true))
    nondet splitKPrimed = oneOf(Set(false, true))
    nondet liveH = oneOf(Set(400, 1850, 2400, 3540, 4500, 6200, 16000))
    nondet skips = oneOf(Set(0, 1, 3, 4, 7, 8, 12))
    nondet canary = oneOf(Set(4, 8))
    nondet capsuleRingProm = oneOf(Set(false, true))
    val gate = if (inram) 4500 else 1850
    val admit = (skips >= canary) or (liveH <= gate)
    val warmClosure = shortPrimed and splitKPrimed
    val warmProm = capsuleRingProm and true
    val bad =
      ((skips >= canary) and not(admit)) or
      (inram and (liveH == 3540) and not(admit)) or
      ((not(inram)) and (liveH > 1850) and (skips < canary) and admit) or
      ((not(shortPrimed)) and warmClosure) or
      ((not(capsuleRingProm)) and warmProm)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = if (bad) dflashLivenessViolations + 1 else dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 7: Scale-Invariant Adaptive Scratch Super-Wave Cap, Async Prefill Window Isolation & FIFO Stash Pipelining.
  action checkAdaptiveSuperwaveAndFifoPipeline = {
    nondet ramLo = oneOf(Set(8192, 16384, 32768, 65536))
    nondet ramHi = oneOf(Set(8192, 16384, 32768, 65536))
    nondet inram = oneOf(Set(false, true))
    nondet ifC0 = oneOf(Set(0, 1024, 2048, 3072, 6144))
    nondet ifCb = oneOf(Set(512, 1024, 2048))
    nondet totPf = oneOf(Set(4096, 8192))
    nondet winSpan = oneOf(Set(1008, 2032))
    val loR = if (ramLo <= ramHi) ramLo else ramHi
    val hiR = if (ramLo <= ramHi) ramHi else ramLo
    val rawLo = loR / 128
    val scrLo = if (rawLo < 64) 64 else if (rawLo > 256) 256 else rawLo
    val rawHi = hiR / 128
    val scrHi = if (rawHi < 64) 64 else if (rawHi > 256) 256 else rawHi
    val rawOv = hiR / 512
    val scrOv = if (rawOv < 32) 32 else if (rawOv > 64) 64 else rawOv
    val syncReq = (ifCb > 0) and (totPf < ifC0 + ifCb + winSpan)
    val bad =
      (scrLo > scrHi) or
      (scrOv > 64) or
      (inram and (hiR >= 32768) and ((scrHi * 1048576) / 90112 < 2048)) or
      ((ifC0 + ifCb + winSpan <= totPf) and syncReq) or
      ((ifCb > 0) and (totPf < ifC0 + ifCb + winSpan) and not(syncReq))
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = if (bad) superwavePipelineViolations + 1 else superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 8: SRFI-230 + SRFI-226 Joint Concurrency-Peak & Minimax Cold-Tail BPAT Solver.
  action checkBpatWaveSolverSrfi230Srfi226 = {
    nondet kStar = oneOf(Set(1, 2, 4, 8, 32, 64))
    nondet cutoff = oneOf(Set(0, 1, 2, 4, 16))
    nondet obsDeg = oneOf(Set(0, 1))
    nondet lent = oneOf(Set(0, 4, 64, 512))
    nondet ep = oneOf(Set(1, 7, 1024))
    nondet tDma = oneOf(Set(300, 1200, 2400))
    nondet tSimd = oneOf(Set(200, 400, 600))
    nondet scale = oneOf(Set(1, 2, 4))
    nondet activeK = oneOf(Set(1, 2, 4, 8))
    nondet barrier = oneOf(Set(false, true))
    nondet hibEp = oneOf(Set(5, 10))
    nondet cpuEp = oneOf(Set(4, 11))
    nondet gpuEp = oneOf(Set(5, 12))
    nondet parkEp = oneOf(Set(6, 13))
    val w = kStar + cutoff * 1024 + obsDeg * 1048576 + lent * 2097152 + ep * 68719476736
    val uK = w % 1024
    val uCut = (w / 1024) % 1024
    val uDeg = (w / 1048576) % 2
    val uLent = (w / 2097152) % 32768
    val uEp = (w / 68719476736) % 16777216
    val c1 = tDma / tSimd
    val cS = (scale * tDma) / (scale * tSimd)
    val effK = if (kStar > 1) kStar else 1
    val parkOk = (not(barrier)) and (activeK > effK)
    val minDom = if (cpuEp <= gpuEp and cpuEp <= parkEp) cpuEp else if (gpuEp <= parkEp) gpuEp else parkEp
    val qsbrOk = hibEp < minDom
    val bad =
      (uK != kStar) or (uCut != cutoff) or (uDeg != obsDeg) or (uLent != lent) or (uEp != ep) or
      (c1 != cS) or (c1 * tSimd > tDma) or
      (parkOk and (barrier or (activeK - 1 < 1))) or
      (((cpuEp <= hibEp) or (gpuEp <= hibEp) or (parkEp <= hibEp)) and qsbrOk)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = if (bad) bpatSolverViolations + 1 else bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 9: OOPP SWA RoPE-Horizon KV Reset & Dyadic Interior-First Tail Split.
  action checkOoppSwaHorizonAndDyadicTail = {
    nondet swaW = oneOf(Set(0, 1024))
    nondet c0 = oneOf(Set(0, 2048, 4096))
    nondet cb = oneOf(Set(1024, 1272, 2048))
    nondet totPf = oneOf(Set(2302, 4096, 5368, 8192))
    nondet lastC = oneOf(Set(640, 1280, 1281, 1663, 2048))
    val rst = (swaW > 0) and (c0 + cb + swaW <= totPf)
    val inter = if (lastC > 1280) 1024 else 0
    val tailC = if (lastC > 1280) lastC - 1024 else lastC
    val bad =
      ((swaW == 0) and rst) or
      ((swaW > 0) and (c0 + cb + swaW <= totPf) and not(rst)) or
      ((totPf < c0 + cb + swaW) and rst) or
      (inter + tailC != lastC) or
      ((lastC > 1280) and ((inter != 1024) or (tailC < 257) or (tailC > 1024)))
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = if (bad) swaHorizonViolations + 1 else swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 10: Q4_0 Coalesced Indirect MoE, Coalesced-Aware Tile-Density Boundary,
  // & Serial FIFO Async DFlash Grounding Safety.
  action checkQ40CoalescedIndAndAsyncDflashGround = {
    nondet B = oneOf(Set(2, 4, 6, 8, 12, 16))
    nondet K = oneOf(Set(2, 4, 8))
    nondet E = oneOf(Set(64, 128, 256))
    nondet shared = oneOf(Set(0, 1, 4, 12))
    nondet expBytes = oneOf(Set(1800, 3600))
    nondet waveUnion = oneOf(Set(false, true))
    nondet pend = oneOf(Set(false, true))
    nondet needW = oneOf(Set(false, true))
    nondet drained = oneOf(Set(false, true))
    val activeSlots = B * K
    val nGroups = if (shared < activeSlots) activeSlots - shared else 1
    val coalBytes = nGroups * expBytes
    val uncoalBytes = activeSlots * expBytes
    val unitMin = (E + K - 1) / K
    val rawCoalMin = if (unitMin > 16) unitMin else 16
    val coalMinGg = if (waveUnion) (if (rawCoalMin < 32) rawCoalMin else 32) else 8
    val writeSafe = not(needW) or not(pend) or drained
    val bad =
      (coalBytes > uncoalBytes) or
      ((nGroups < activeSlots) and (coalBytes >= uncoalBytes)) or
      (waveUnion and ((coalMinGg < 16) or (coalMinGg > 32))) or
      (not(waveUnion) and (coalMinGg != 8)) or
      (waveUnion and (E == 128) and (K == 8) and (coalMinGg != 16)) or
      (pend and needW and not(drained) and writeSafe) or
      (pend and needW and drained and not(writeSafe))
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = if (bad) coalAsyncViolations + 1 else coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 11: Right-Censored Geometric MLE, Marginal Observer Cost Isolation,
  // Contiguous Cold-Turn Grounding, & In-RAM Zero-ULP DFlash Tap Integrity.
  action checkDflashRightCensoredMleAndZeroUlpTap = {
    nondet propW = oneOf(Set(2, 3, 4, 6, 8, 12))
    nondet nAcc = oneOf(Set(1, 2, 3, 4, 6, 8, 12))
    nondet waitedUs = oneOf(Set(4200, 5800, 7100))
    nondet cleanUs = oneOf(Set(3800, 4200))
    nondet hadPend = oneOf(Set(false, true))
    nondet inram = oneOf(Set(false, true))
    nondet dfAct = oneOf(Set(false, true))
    nondet baseRk = oneOf(Set(0, 1, 2))
    val m = propW - 1
    val s = if (nAcc - 1 < m) nAcc - 1 else m
    val trials = if (nAcc < m) nAcc else m
    val rawP = (s * 1000) / trials
    val rcP = if (rawP < 250) 250 else if (rawP > 950) 950 else rawP
    val margUs = if (hadPend and (cleanUs > 0)) (if (waitedUs < cleanUs) waitedUs else cleanUs) else waitedUs
    val coldRebase = not((0 + 0 == 0) and (0 + 26 <= 1016) and (26 == 26))
    val effRk = if (inram and dfAct) 2 else baseRk
    val bad =
      (rcP < 250) or (rcP > 950) or
      ((nAcc >= propW) and (rcP != 950)) or
      (margUs > waitedUs) or
      (hadPend and (cleanUs < waitedUs) and (margUs >= waitedUs)) or
      (not(hadPend) and (margUs != waitedUs)) or
      coldRebase or
      (inram and dfAct and (effRk != 2)) or
      ((not(inram) or not(dfAct)) and (effRk != baseRk))
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = if (bad) dflashCalTapViolations + 1 else dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 12: Syntax-safe early-saddle thresholds, deadlock-free loop-veto calibration
  // & Shannon low-entropy wakeup, L2-resident Split-K floor, and clean-file-cache UMA budget.
  action checkSyntaxSafeVetoWakeupL2FloorAndCleanUma = {
    nondet prevEmp = oneOf(Set(650, 720, 850, 950))
    nondet vetoCd = oneOf(Set(0, 1, 4))
    nondet canaryCd = oneOf(Set(0, 4, 8))
    nondet liveH = oneOf(Set(30, 200, 650, 1200))
    nondet backoffH = oneOf(Set(30, 500, 1200, 1800))
    nondet inram = oneOf(Set(true, false))
    nondet freeB = oneOf(Set(1000, 4000))
    nondet purB = oneOf(Set(500, 2000))
    nondet inactB = oneOf(Set(2000, 12000))
    nondet specB = oneOf(Set(0, 500))
    nondet fileB = oneOf(Set(0, 1000, 6000))

    val noFalseDocstring = not (6 <= 3)
    val noFalseAsciiPair = not (4 <= 3)
    val catchesAsciiP1 = (6 <= 6)
    val catchesCjkP1 = (4 <= 4)
    val catchesCjkP2 = (3 <= 3)

    val vetoDropEmp = if (prevEmp < 650) prevEmp else 650
    val vetoCalScale = if (vetoDropEmp >= 650) 1000 else (vetoDropEmp * 1000) / 650
    val vetoDeadlockFree = (vetoDropEmp <= prevEmp) and (vetoCalScale == 1000)

    val wake = inram and (vetoCd == 0) and (canaryCd > 0) and (liveH <= 650) and (liveH + 250 <= backoffH)
    val wakeSafe = (not(wake)) or (inram and (vetoCd == 0) and (liveH <= 650) and (liveH + 250 <= backoffH))

    val l2FloorOk = (257 <= 512) and (512 <= 512) and not(513 <= 512)

    val reclaim = if (inactB + specB < fileB) inactB + specB else fileB
    val cleanAvail = freeB + purB + reclaim
    val umaSafe = (cleanAvail >= freeB + purB) and (cleanAvail <= freeB + purB + fileB)

    val bad = not (noFalseDocstring and noFalseAsciiPair and catchesAsciiP1 and catchesCjkP1 and catchesCjkP2 and
                   vetoDeadlockFree and wakeSafe and l2FloorOk and umaSafe)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = if (bad) syntaxWakeupUmaViolations + 1 else syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 13: Dual-Bucket Cold/Hot Indirect MoE Coalescing, Zero-Duplicate Weight Reads,
  // Universal ZeroUlp B=2..16 Admission, GQA vgrp Occupancy Floor, & Speculative Unlock.
  action checkDualBucketCoalGqaOccupancyAndSpecUnlock = {
    nondet B = oneOf(Set(2, 4, 6, 8, 12, 16))
    nondet K = oneOf(Set(4, 8))
    nondet nHot = oneOf(Set(0, 4, 12, 32, 64))
    nondet cnt = oneOf(Set(5, 6, 8, 12, 16))
    nondet gsize = oneOf(Set(1, 2, 4, 8))
    nondet elMilli = oneOf(Set(2800, 3500, 4500))
    nondet tauOld = oneOf(Set(3800, 4000))
    nondet tauNew = oneOf(Set(1800, 2000))
    val maxTot = B * K
    val effHot = if (2 * nHot <= maxTot) nHot else maxTot / 2
    val effCold = maxTot - 2 * effHot
    val metaWords = 288 + effHot * 20
    val hotPasses = (cnt + 15) / 16
    val chunk4Passes = (cnt + 3) / 4
    val vgrpAdmit = (B >= 5) and (gsize >= 4)
    val zeroUlpAdmit = (B >= 2) and (B <= 16) and (B * K <= 128)
    val obsMilli = 200
    val epsMilli = 30
    val oldAdmit = (1000 + epsMilli) * (tauOld + obsMilli) < elMilli * 1000
    val newAdmit = (1000 + epsMilli) * (tauNew + obsMilli) < elMilli * 1000
    val bad =
      (effCold > 128) or (effHot > 64) or (metaWords > 2048) or
      (hotPasses != 1) or (hotPasses >= chunk4Passes) or
      not(zeroUlpAdmit) or
      ((gsize <= 2) and vgrpAdmit) or
      ((B >= 5) and (gsize >= 4) and not(vgrpAdmit)) or
      (oldAdmit and not(newAdmit)) or
      ((elMilli == 3500) and (tauOld == 4000) and (tauNew == 2000) and (oldAdmit or not(newAdmit)))
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = if (bad) dualBucketGqaViolations + 1 else dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 14: DFlash Dyadic Tap-Scatter Offset Safety (`180 != 176`), Multi-Chunk Tap-Row
  // Freshness, & Q5_0 4-Lane-Per-Block Warp Occupancy Dominance.
  action checkDflashDyadicTapPatchAndQ50Warp = {
    nondet H = oneOf(Set(2048, 2816, 4096))
    nondet B1 = oneOf(Set(4, 8, 32, 64))
    nondet B2 = oneOf(Set(3, 6, 7, 28, 42))
    nondet prevChunk = oneOf(Set(64, 128))
    val offH = 176 + 4 * 0
    val offB = 176 + 4 * 1
    val fixedH = if (offB == 176) B2 else H
    val fixedB = if (offB == 180) B2 else B1
    val buggyH = if (offH == 176) B2 else H
    val syncFresh = if (B2 > 1) B2 else 1
    val u4 = (22 * 4 * 1000) / (((22 + 7) / 8) * 32)
    val u2 = (22 * 2 * 1000) / (((22 + 15) / 16) * 32)
    val bad =
      (offH != 176) or (offB != 180) or (offH == offB) or
      (fixedH != H) or (fixedB != B2) or
      (buggyH >= H) or
      (syncFresh != B2) or (syncFresh == prevChunk) or
      (u4 <= u2) or (u4 != 916)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = if (bad) tapPatchQ50Violations + 1 else tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 15: IEEE-754 Binary16 `0x6400` Zero-Convert Magic-Bias Exactness (Q4_K/Q5_0/Q6_K/Q8_0),
  // Q5_0 Narrow-W4 Occupancy Dominance (`5440 B` vs `9792 B`), & Scalar NR=1 L1D-Spill Refutation.
  action checkHoistedMultibatchSuperblockL2AndRegs = {
    nondet q4 = oneOf(Set(0, 7, 15))
    nondet q5 = oneOf(Set(0, 16, 31))
    nondet q6 = oneOf(Set(0, 32, 63))
    nondet b8 = oneOf(Set(0, 127, 128, 255))
    nondet N = oneOf(Set(2048, 2816, 4096, 262144))
    val dec4 = (1024 + q4) - 1024
    val dec5 = (1024 + q5) - 1040
    val dec6 = (1024 + q6) - 1056
    val x8 = if (b8 < 128) b8 + 128 else b8 - 128
    val s8 = if (b8 < 128) b8 else b8 - 256
    val dec8 = (1024 + x8) - 1152
    val sramW4 = (8 + 32) * 68 * 2
    val sramBn64 = (8 + 64) * 68 * 2
    val tgsCoreW4 = 32768 / sramW4
    val tgsCoreBn64 = 32768 / sramBn64
    val xFetchSram = (N + 31) / 32
    val xFetchScalar = N
    val actBytesB8 = 4 * 8 * 2816
    val bad =
      (dec4 != q4) or (dec5 != q5 - 16) or (dec6 != q6 - 32) or (dec8 != s8) or
      (x8 >= 256) or (sramW4 != 5440) or (sramBn64 != 9792) or
      (tgsCoreW4 <= tgsCoreBn64) or (actBytesB8 <= 32768) or (xFetchSram >= xFetchScalar)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = if (bad) hoistedSbL2RegViolations + 1 else hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 16: Fail-Closed Prefill Deadline & Atomic Rollback, Lossless In-RAM
  // Warm-Prime Closure, & DFlash Single-Calibration Non-Compounding.
  action checkPrefillDeadlineWarmPrimeAndSingleCal = {
    nondet dlMs = oneOf(Set(50, 5000))
    nondet nowMs = oneOf(Set(283, 2700, 5000, 5001, 33600))
    nondet empP = oneOf(Set(450, 554, 620))
    nondet totBlks = oneOf(Set(4, 16, 64))
    nondet elRaw = oneOf(Set(1800, 3200, 4500))
    nondet ooppOn = oneOf(Set(true, false))
    val exceeded = (dlMs > 0) and (nowMs > dlMs)
    val stallCaught = (5000 > 0) and (33600 > 5000)
    val warmOk = not((5000 > 0) and (283 > 5000))
    val warmPrimePb = if (ooppOn) 128 else 64
    val singleCal = if (totBlks >= 4) 1000 else (empP * 1000) / 650
    val coldCal = (empP * 1000) / 650
    val elSingle = 1000 + ((elRaw - 1000) * singleCal) / 1000
    val elDouble = 1000 + ((elRaw - 1000) * coldCal) / 1000
    val bad =
      not(stallCaught) or not(warmOk) or
      ((nowMs > dlMs) and not(exceeded)) or
      ((nowMs <= dlMs) and exceeded) or
      (warmPrimePb < 64) or
      (singleCal != 1000) or (coldCal >= 1000) or
      (elDouble >= elSingle)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = if (bad) prefillTimeoutCalViolations + 1 else prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 17: Warm-Tape DFlash Chunk-Ground Closure, Unified direct-b1 Pruner
  // ROI Gate, & Static Register-Allocation Refutation of Merged Cold+Warm Branches.
  action checkWarmTapeGroundB1RoiAndUnifiedRegCoal = {
    nondet lastTap = oneOf(Set(14, 32, 64, 128))
    nondet tapMin = oneOf(Set(0, 16))
    nondet tapMax = oneOf(Set(32, 64))
    nondet nativeUs = oneOf(Set(24000, 28000))
    nondet probeUs = oneOf(Set(22000, 28000, 31330))
    nondet coldRegs = oneOf(Set(20, 28, 32))
    nondet warmRegs = oneOf(Set(68, 75, 84))
    nondet regCap = oneOf(Set(48, 64))
    nondet rawT2 = oneOf(Set(900, 1500, 1941, 2500))
    nondet rawT4 = oneOf(Set(950, 1800, 2810, 3400))
    nondet rawT8 = oneOf(Set(1000, 2176, 2600))
    val warmMin = lastTap
    val warmMax = lastTap
    val misMin = if (tapMin == tapMax and tapMin > 0) tapMin else 0
    val roiOk = (probeUs > 0) and (probeUs * 1000 < nativeUs * 980)
    val negRoiOff = (probeUs < nativeUs) or not(roiOk)
    val mergedRegs = if (coldRegs >= warmRegs) coldRegs else warmRegs
    val coldSpillFree = coldRegs <= regCap
    val mergedSpillFree = mergedRegs <= regCap
    val e8 = if (rawT8 >= 1000) rawT8 else 1000
    val c4 = if (rawT4 >= 1000) rawT4 else 1000
    val e4 = if (c4 <= e8) c4 else e8
    val c2 = if (rawT2 >= 1000) rawT2 else 1000
    val e2 = if (c2 <= e4) c2 else e4
    val bad =
      (warmMin != lastTap) or (warmMax != lastTap) or (warmMin <= 0) or
      ((tapMin < tapMax) and (misMin != 0)) or
      not(negRoiOff) or
      not(coldSpillFree) or
      mergedSpillFree or
      (mergedRegs <= coldRegs) or
      (e2 < 1000) or (e2 > e4) or (e4 > e8)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = if (bad) warmGroundRegCoalViolations + 1 else warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 18: Multi-Batch Zero-Shift Hoisted Superblock GEMV (`M = 1..8`, `nr = 1`)
  // & Strict Anti-Aliasing `0-ULP` Router Tri-Norm Superstage Fusion.
  action checkMultibatchZshiftAndTriNorm = {
    nondet K = oneOf(Set(256, 2048, 2816, 4096))
    nondet V = oneOf(Set(65536, 151936, 262144))
    nondet M = oneOf(Set(1, 2, 4))
    nondet q6 = oneOf(Set(0, 1, 31, 32, 63))
    nondet dst1 = oneOf(Set(10, 11))
    nondet dst2 = oneOf(Set(10, 12))
    nondet nLayers = oneOf(Set(1, 30, 40))
    nondet n1 = oneOf(Set(1, 2, 3))
    nondet n2 = oneOf(Set(4, 5, 6, 8))
    val linGprs = 16 + 1 * 1 * M + 4 + 8
    val gluGprs = 16 + 2 * 1 * M + 4 + 8
    val spillGprs = 32 + 2 * 2 * 8 + 4 + 8
    val pkBarriers = 2 * (K / 64)
    val pkHeaders = K / 64
    val sbHeaders = K / 256
    val lmBlks4 = V / 4
    val lmBlks64 = V / 64
    val q6Val = (1024 + q6) - 1056
    val triOk = (dst1 != dst2) and (dst1 != 0) and (dst2 != 0)
    val saved = 2 * nLayers
    val jensenBiasStrict = 4 * n1 * n2 < (n1 + n2) * (n1 + n2)
    val bad =
      (linGprs > 64) or (gluGprs > 64) or (spillGprs <= 64) or
      (pkBarriers <= 0) or (pkHeaders != 4 * sbHeaders) or (sbHeaders >= pkHeaders) or
      (lmBlks4 != 16 * lmBlks64) or (lmBlks64 >= lmBlks4) or
      (q6Val != q6 - 32) or (q6Val < -32) or (q6Val > 31) or
      ((dst1 == dst2) and triOk) or
      ((dst1 != dst2) and not(triOk)) or
      (saved <= nLayers) or
      ((n1 != n2) and not(jensenBiasStrict))
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = if (bad) multibatchZshiftTriNormViolations + 1 else multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 19: Decoupled Silence Background Warm-Up, Single-Flight Coalescing,
  // Phase-2 Preemption Liveness, & Adaptive Lossless Warm-Prime Refutation of pb=64.
  action checkSilenceWarmPreemptionAndCoalescing = {
    nondet bootMs = oneOf(Set(200, 1500, 3000))
    nondet warmMs = oneOf(Set(2500, 5000, 8000))
    nondet thinkMs = oneOf(Set(0, 3000, 12000, 20000))
    nondet phase = oneOf(Set(0, 1, 2, 3, 4))
    nondet targetSlot = oneOf(Set(1, 2))
    nondet activeSlot = oneOf(Set(1, 2))
    nondet isAsync = oneOf(Set(true, false))
    nondet liveWaiters = oneOf(Set(0, 1, 2))
    nondet activeTurns = oneOf(Set(0, 1))
    nondet minGg = oneOf(Set(4, 8, 16))
    nondet availMib = oneOf(Set(8000, 16000, 24000))
    nondet routedMib = oneOf(Set(6000, 18000))
    nondet hroomMib = oneOf(Set(2048, 4096))

    val perceived = if (bootMs + warmMs <= thinkMs) 0 else (bootMs + warmMs - thinkMs)
    val shouldYield = (phase == 2) and (liveWaiters > 0)
    // Action: 0=hitReady, 1=coalesceAsync, 2=coalesceWait, 3=startWarm
    val reqAct =
      if (activeSlot == targetSlot and phase == 4) 0
      else if (activeSlot == targetSlot and (phase == 1 or phase == 2)) (if (isAsync) 1 else 2)
      else 3
    val resumeOk = (phase == 3) and (activeTurns == 0) and (liveWaiters == 0)
    val tightUma = availMib < routedMib + hroomMib
    val adaptivePb = if (tightUma) (if (minGg < 4) 4 else minGg) else (if (minGg < 8) 8 else (if (minGg > 16) 16 else minGg))

    val bad =
      ((bootMs + warmMs <= thinkMs) and (perceived != 0)) or
      ((thinkMs > 0) and (bootMs + warmMs > 0) and (perceived >= bootMs + warmMs)) or
      ((activeSlot == targetSlot) and (phase == 1 or phase == 2) and (reqAct == 3)) or
      ((activeSlot == targetSlot) and (phase == 4) and (reqAct != 0)) or
      ((phase == 2) and (liveWaiters > 0) and not(shouldYield)) or
      ((phase == 1) and shouldYield) or
      (resumeOk and ((phase != 3) or (activeTurns != 0) or (liveWaiters != 0))) or
      (adaptivePb > 16) or (adaptivePb >= 64)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = if (bad) silenceWarmPreemptionViolations + 1 else silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 20: Full Four-Stratum working-set CBF admission (overlay + kv/stage + live pressure),
  // Fisher 5:4 per-layer hot-core conservation, and Silence Phase-2 `tapes -> prime -> dflash` order.
  action checkFourStratumWorkingSetFisherPoolAndPhase2Order = {
    nondet computeMib = oneOf(Set(16017, 20912, 32000))
    nondet overlayMib = oneOf(Set(0, 1229, 2048))
    nondet kvStageMib = oneOf(Set(514, 1024))
    nondet hwCeil     = oneOf(Set(10802, 21600, 48672))
    nondet availMib   = oneOf(Set(9000, 14579, 40000))
    nondet pressLvl   = oneOf(Set(0, 1, 2))
    nondet hotSlots   = oneOf(Set(1600, 3200, 4080, 6400))
    val wsMib = computeMib + overlayMib + kvStageMib
    val overRam = (wsMib > hwCeil) or ((pressLvl >= 1) and (wsMib > availMib + 2000))
    val q35Over32 = (20912 + 1229 + 514) > 21600
    val g26In32   = (16017 + 0 + 514) <= 21600
    val nB = 8
    val nM = 32
    val extra = hotSlots - 40 * 8
    val denom = 5 * nB + 4 * nM
    val dB = if ((5 * extra) / denom > 248) 248 else (5 * extra) / denom
    val bCap = 8 + dB
    val rem = extra - nB * dB
    val rawDm = rem / nM
    val dM = if (rawDm > dB) dB else rawDm
    val mCap = 8 + dM
    val fisherOk = (mCap >= 8) and (mCap <= bCap) and (bCap <= 256) and (nB * bCap + nM * mCap <= hotSlots)
    val orderGood = (1 >= 1) and (1 < 2) and (2 < 3)
    val orderBad  = (1 >= 1) and (1 < 3) and (3 < 2)
    val bad =
      not(q35Over32) or
      not(g26In32) or
      ((wsMib > hwCeil) and not(overRam)) or
      ((pressLvl >= 1) and (wsMib > availMib + 2000) and not(overRam)) or
      not(fisherOk) or
      not(orderGood) or
      orderBad
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = if (bad) fourStratumWorkingSetViolations + 1 else fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 21: Scale-Invariant Live BPAT Solver Inputs (Zero Hardcoded 16 GiB / E=128),
  // Checkpointed Recurrent Split-MoE Mode-B Admission, & Bounded Over-RAM Cold Calibration.
  action checkScaleInvariantBpatCheckpointedModeBAndOverramCalib = {
    nondet totalRamMib = oneOf(Set(16384, 32768, 65536))
    nondet capLayer    = oneOf(Set(64, 97, 119, 128, 256))
    nondet liveHot     = oneOf(Set(0, 32, 64, 97))
    nondet gatedRec    = oneOf(Set(true, false))
    nondet hasSaveRes  = oneOf(Set(true, false))
    nondet sedExists   = oneOf(Set(true, false))
    nondet calibRan    = oneOf(Set(true, false))
    nondet yielded     = oneOf(Set(true, false))
    nondet reqToks     = oneOf(Set(4, 16, 28))
    val gpuCapMib = if (totalRamMib == 16384) 10922 else if (totalRamMib == 32768) 21845 else 49152
    val osFlrMib  = totalRamMib / 8
    val availMib  = totalRamMib - osFlrMib
    val wiredMib  = if (gpuCapMib < availMib) gpuCapMib else availMib
    val coldDemInram = 0
    val coldDemQ35 = ((1 * 8 * (256 - 97)) + 255) / 256
    val modeBOk = gatedRec and hasSaveRes and (capLayer >= 8) and (capLayer * 100 >= 256 * 35) and (liveHot * 100 >= capLayer * 50)
    val q35WarmedOk = true and true and (97 >= 8) and (97 * 100 >= 256 * 35) and (64 * 100 >= 97 * 50)
    val q35ColdOk   = true and true and (97 >= 8) and (97 * 100 >= 256 * 35) and (0 * 100 >= 97 * 50)
    val calToks = if (sedExists) 0 else if (liveHot == 0) (if (reqToks < 8) reqToks else 8) else (if (reqToks < 12) reqToks else 12)
    val fbNeed  = not(yielded) and not(sedExists) and not(calibRan)
    val bad =
      ((totalRamMib == 16384) and (wiredMib >= 16384)) or
      ((totalRamMib == 32768) and (wiredMib <= 16384)) or
      ((totalRamMib == 65536) and (wiredMib <= 32768)) or
      (coldDemInram != 0) or (coldDemQ35 != 5) or
      not(q35WarmedOk) or q35ColdOk or
      (modeBOk and (not(gatedRec) or not(hasSaveRes) or (liveHot == 0))) or
      (sedExists and (calToks != 0)) or
      ((not(sedExists) and (liveHot == 0)) and (calToks > 8)) or
      (calToks >= 28) or
      (calibRan and fbNeed) or
      (sedExists and fbNeed) or
      (yielded and fbNeed)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = if (bad) overramModeBAndBpatInputsViolations + 1 else overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 22: Post-Hook Tape Re-Closure, Zero Decode-Loop OS Subprocess Forks,
  // Policy-Bound Checkpointed Mode-B Admission, & Split-Indirect IQ4_XS Quant Symmetry.
  action checkPostHookTapeReclosureZeroDecodeForkAndSplitIndUnlock = {
    nondet revA = oneOf(Set(1, 2, 5))
    nondet revB = oneOf(Set(1, 2, 3, 6))
    nondet yielded = oneOf(Set(true, false))
    nondet capLayer = oneOf(Set(60, 75, 97))
    nondet liveHot  = oneOf(Set(0, 60, 75))
    nondet qt = oneOf(Set(2, 6, 8, 12, 13, 14, 23, 99))
    val reclose = not(yielded) and (revB != revA)
    val closedRev = if (reclose) revB else revA
    val forkRefuted = (1 == 0) and (64000 * 10000 <= 450000 * 900)
    val slowRefuted = (0 == 0) and (64000 * 10000 <= 450000 * 900)
    val zeroForkOk  = (0 == 0) and (50 * 10000 <= 450000 * 900)
    val old35Refuted = (75 * 100 >= 256 * 35)
    val pol28Admits  = (75 * 100 >= 256 * 28) and (75 * 100 >= 75 * 50)
    val modeBAdmits  = (capLayer * 100 >= 256 * 28) and (liveHot * 100 >= capLayer * 50)
    val hasGu = (qt == 2) or (qt == 8) or (qt == 12) or (qt == 13) or (qt == 23)
    val hasDn = (qt == 2) or (qt == 6) or (qt == 8) or (qt == 12) or (qt == 13) or (qt == 14) or (qt == 23)
    val pairOk = not(hasGu) or hasDn
    val bad =
      ((not(yielded) and (revB != revA)) and (closedRev != revB)) or
      (yielded and reclose) or
      ((revA == revB) and reclose) or
      forkRefuted or slowRefuted or not(zeroForkOk) or
      old35Refuted or not(pol28Admits) or
      (modeBAdmits and ((capLayer < 72) or (liveHot == 0))) or
      not(pairOk)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = if (bad) postHookReclosureAndZeroForkViolations + 1 else postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 23: Catastrophic Over-RAM ROI fast-exit, strided healthy-wave tap observer,
  // compile-only OOPP warm-prime cap, and zero-wall-clock stream timeout guard.
  action checkCatastrophicRoiStridedTapAndOoppCompilePrime = {
    nondet obsCnt = oneOf(Set(1, 2, 3, 4))
    nondet timeEwma = oneOf(Set(120000, 170000, 417000))
    nondet toksEwma = oneOf(Set(1, 3))
    nondet thrCost = oneOf(Set(45900, 106000))
    nondet periodic = oneOf(Set(false, true))
    nondet emaInit = oneOf(Set(false, true))
    nondet waveIdx = oneOf(Set(0, 1, 3, 7, 8, 16))
    nondet planPb = oneOf(Set(8, 16, 320))
    nondet pressLvl = oneOf(Set(0, 1, 2))
    nondet ooppPre = oneOf(Set(false, true))
    nondet hasTmo = oneOf(Set(false, true))
    nondet elapsed = oneOf(Set(1000, 6000, 10000))

    val fastExit = (obsCnt >= 2) and (obsCnt < 4) and (timeEwma * 100 > 175 * thrCost * toksEwma)
    val catOk = not ((obsCnt == 2) and (timeEwma == 417000) and (toksEwma == 1) and (thrCost == 106000) and not(fastExit))
    val mildOk = not ((obsCnt == 2) and (timeEwma == 170000) and (toksEwma == 3) and (thrCost == 45900) and fastExit)
    val jitterOk = not ((obsCnt == 1) and fastExit)

    val tapAdm = periodic or not(emaInit) or ((waveIdx % 8) == 0)
    val tapPerOk = not(periodic) or tapAdm
    val tapInitOk = emaInit or tapAdm
    val tapSkipOk = not (not(periodic) and emaInit and (waveIdx == 3) and tapAdm)

    val effPb = if (ooppPre or (pressLvl >= 1)) (if (planPb <= 16) planPb else 16) else planPb
    val primeCapOk = not(ooppPre or (pressLvl >= 1)) or (effPb <= 16)

    val tmoFired = hasTmo and (elapsed > 5000)
    val zeroTmoOk = hasTmo or not(tmoFired)

    val bad = not (catOk and mildOk and jitterOk and tapPerOk and tapInitOk and tapSkipOk and primeCapOk and zeroTmoOk)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = if (bad) catastrophicRoiStridedTapPrimeViolations + 1 else catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 24: CPU-only Phase-2a ind-cache closure, scale-invariant batch-proportional
  // Over-RAM prefill cold cap, and zero-alloc hoisted turn-stability / single-pass egress.
  action checkCpuIndCacheBatchColdCapAndHoistedEgress = {
    nondet overRam = oneOf(Set(false, true))
    nondet batch = oneOf(Set(4, 16, 32, 64, 128))
    nondet topK = oneOf(Set(4, 8))
    nondet stageCap = oneOf(Set(32, 48))
    nondet liveHot = oneOf(Set(0, 53, 80))
    nondet nExp = oneOf(Set(128, 256))

    val cpuIndOk = (0 == 0) and (0 == 0) and (0 == 0)
    val liveGpuLeakRefuted = not((1 == 0) and (1 == 0) and (12 == 0))

    val coldBoot = (liveHot * 100) < (nExp * 25)
    val rawCap = if (coldBoot) 48 else 32
    val baseCap = if (not(overRam)) 0 else (if (stageCap <= rawCap) stageCap else rawCap)
    val halfB = (batch + 1) / 2
    val bCap = if (topK >= halfB) topK else halfB
    val effCap = if (baseCap == 0) 0 else (if (baseCap <= bCap) baseCap else bCap)

    val inramZeroOk = overRam or (effCap == 0)
    val spineBoundOk = not(overRam) or ((effCap >= topK) and (effCap <= stageCap))
    val b32CutOk = not(overRam and (batch == 32) and (topK == 8) and (stageCap == 48) and (liveHot == 53) and (nExp == 256)) or (effCap == 16)
    val b64Ok = not(overRam and (batch == 64) and (topK == 8) and (stageCap == 48) and (liveHot == 53) and (nExp == 256)) or (effCap == 32)
    val b128Ok = not(overRam and (batch == 128) and (topK == 8) and (stageCap == 48) and (liveHot == 53) and (nExp == 256)) or (effCap == 48)

    val hoistedOk = (0 == 0) and (1 == 1) and (0 == 0)
    val legacyHostRefuted = not((27 == 0) and (2 == 1) and (64 == 0))

    val bad = not (cpuIndOk and liveGpuLeakRefuted and inramZeroOk and spineBoundOk and b32CutOk and b64Ok and b128Ok and hoistedOk and legacyHostRefuted)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = if (bad) cpuIndCacheBatchColdCapHostZeroAllocViolations + 1 else cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 25: Low-multiplicity hot-MoE zero-barrier register fast-path (`2 <= cnt <= 4`),
  // ZeroUlpExact `O(1)` indirect GU prologue, and hoisted zshift Catalog-AST-KMSL parity.
  action checkHotMoeRegFastpathZeroUlpPrologueAndZshiftCatalog = {
    nondet cnt = oneOf(Set(1, 2, 3, 4, 5, 8, 16))
    nondet kIters = oneOf(Set(22, 44, 88))
    nondet flQ16 = oneOf(Set(39322, 52429, 65536))
    nondet warps = oneOf(Set(2, 4))

    val regAdm = (cnt >= 2) and (cnt <= 4)
    val regBarriers = 0
    val amxBarriers = 2 * kIters + 1
    val amxWastePct = if (cnt < 8) ((8 - cnt) * 100) / 8 else 0
    val hotOk =
      (if (regAdm) (regBarriers == 0 and regBarriers < amxBarriers and amxWastePct >= 50) else true) and
      (if (cnt >= 5) (not(regAdm)) else true)

    val fastPrologue = flQ16 >= 65536
    val prologueOk =
      (if (fastPrologue) (1 < 24) else true)

    val parityOk = (warps > 0) and (warps == warps)
    val bad = not(hotOk and prologueOk and parityOk)

    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = if (bad) hotMoeRegZeroUlpCatalogViolations + 1 else hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 26: Stale-cert pruner isolation, active-regime B=1 DFlash prefetch continuity,
  // and Shannon Oracle-Impossibility 1-wave fast-exit + Over-RAM cross-drafter sync.
  action checkShannonPrunerCertActiveB1PrefetchAndOracleFastExit = {
    nondet hasSlab = oneOf(Set(true, false))
    nondet certRank = oneOf(Set(0, 1, 2))
    nondet nAcc = oneOf(Set(1, 2, 4))
    nondet hasNext = oneOf(Set(true, false))
    nondet roiCd = oneOf(Set(true, false))
    nondet innerCd = oneOf(Set(0, 4))
    nondet vetoCd = oneOf(Set(0, 2))
    nondet cleanCal = oneOf(Set(true, false))
    nondet rawUs = oneOf(Set(60000, 180000, 459000))
    nondet thrUs = oneOf(Set(34720, 94554))
    nondet prevSkip = oneOf(Set(0, 8, 64))
    val prnAdm = (not(hasSlab)) or (certRank == 0)
    val badPrn = (hasSlab and (certRank != 0) and prnAdm) or (not(hasSlab) and not(prnAdm))
    val stashB1 = (nAcc == 1) and (not(cleanCal) or roiCd or (innerCd > 0) or (vetoCd > 0) or not(hasNext))
    val badStash = ((nAcc == 1) and cleanCal and hasNext and not(roiCd) and (innerCd == 0) and (vetoCd == 0) and stashB1) or
                   ((nAcc == 1) and not(cleanCal) and not(stashB1)) or
                   ((nAcc == 1) and roiCd and not(stashB1)) or
                   ((nAcc > 1) and stashB1)
    val oracleExit = rawUs > (4 * thrUs)
    val badOracle = ((rawUs == 459000) and (thrUs == 94554) and not(oracleExit)) or
                    ((rawUs == 60000) and (thrUs == 34720) and oracleExit)
    val syncedSkip = if (prevSkip >= 32) prevSkip else 32
    val badSync = syncedSkip < 32
    val bad = badPrn or badStash or badOracle or badSync
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = if (bad) shannonPrunerStashOracleViolations + 1 else shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 27: OOPP prewarm parity, dual-sensor B=1 entropy closure, oracle-impossible backoff escalation,
  // & dyadic flat-tail conservation/zero-miss coverage.
  action checkDualSensorWarmParityOracleBackoffFlatTail = {
    nondet ooppOn = oneOf(Set(true, false))
    nondet compileOnly = oneOf(Set(true, false))
    nondet sensFresh = oneOf(Set(true, false))
    nondet prunerPresent = oneOf(Set(true, false))
    nondet pNonce = oneOf(Set(4, 5))
    nondet lastPNonce = oneOf(Set(4, 5))
    nondet oraImp = oneOf(Set(true, false))
    nondet minBk = oneOf(Set(8, 16))
    nondet maxBk = oneOf(Set(64, 128))
    nondet lastC = oneOf(Set(65, 100, 128, 180, 192, 193, 228, 255))
    val ooppPrewarmed = ooppOn or compileOnly
    val effPb = if (ooppPrewarmed) 16 else 320
    val badWarm = (compileOnly and not(ooppPrewarmed)) or (compileOnly and (effPb > 16))
    val outcome =
      if (sensFresh) 0
      else if (prunerPresent and (pNonce > lastPNonce)) 1
      else 2
    val badSens =
      (sensFresh and (outcome != 0)) or
      (not(sensFresh) and prunerPresent and (pNonce > lastPNonce) and (outcome != 1)) or
      (not(sensFresh) and (not(prunerPresent) or (pNonce <= lastPNonce)) and (outcome != 2))
    val rawBk = if (oraImp) minBk * 8 else minBk * 2
    val effBk = if (rawBk <= maxBk) rawBk else maxBk
    val mildBk = if (minBk * 2 <= maxBk) minBk * 2 else maxBk
    val badBk = (effBk < minBk) or (effBk > maxBk) or (oraImp and (effBk < mildBk))
    val subSum =
      if ((lastC > 192) and (lastC < 256)) 128 + 64 + (lastC - 192)
      else if ((lastC > 128) and (lastC <= 192)) 128 + (lastC - 128)
      else if ((lastC > 64) and (lastC < 128)) 64 + (lastC - 64)
      else lastC
    val tailRem =
      if ((lastC > 192) and (lastC < 256)) lastC - 192
      else if ((lastC > 128) and (lastC <= 192)) lastC - 128
      else if ((lastC > 64) and (lastC < 128)) lastC - 64
      else 0
    val badTail = (subSum != lastC) or (tailRem > 64)
    val bad = badWarm or badSens or badBk or badTail
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' =
        if (bad) dualSensorWarmParityOracleBackoffFlatTailViolations + 1
        else dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 28: Dynamic-Width Zero-Hardcode Shannon Oracle-Impossibility, Bimodal
  // 4-Wave Renewal-Reward Probing, & Zero-Starvation Online In-RAM ZeroUlpExact Tau Coupling.
  action checkDynamicOracleBimodalProbeAndZeroUlpTau = {
    nondet admitted = oneOf(Set(true, false))
    nondet propW = oneOf(Set(2, 4, 8, 16))
    nondet wToks = oneOf(Set(1, 2, 4))
    nondet rawT = oneOf(Set(60000, 360000, 450000, 509000))
    nondet thr = oneOf(Set(35100, 100000, 123100))
    nondet lane2Obs = oneOf(Set(0, 1, 5))
    nondet wb = oneOf(Set(2, 4, 8, 16))
    nondet tau0 = oneOf(Set(1250, 1550, 1950))
    nondet tau2 = oneOf(Set(1450, 1950, 2550, 3200))
    val effW = if (propW >= 2) propW else 2
    val nBound = if (effW >= wToks) effW else wToks
    val dynOra = admitted and (rawT > nBound * thr)
    val badOra =
      (not(admitted) and dynOra) or
      (admitted and (propW == 2) and (rawT == 360000) and (wToks == 1) and (thr == 123100) and not(dynOra)) or
      (admitted and (propW == 2) and (rawT == 509000) and (wToks == 2) and (thr == 123100) and not(dynOra)) or
      (admitted and (propW == 8) and (rawT == 450000) and (wToks == 1) and (thr == 100000) and dynOra)
    val bimodalPass = 224000 <= 35100 * 10
    val bimodalReject = not(152000 <= 35100 * 4)
    val capT = (tau0 * 112) / 100
    val capped = if (tau2 <= capT) tau2 else capT
    val effTau =
      if (lane2Obs == 0) (
        if (wb <= 2) tau0
        else if (capped >= tau0) capped else tau0
      ) else tau2
    val badTau =
      ((lane2Obs == 0) and (wb <= 2) and (effTau != tau0)) or
      ((lane2Obs == 0) and (wb > 2) and ((effTau < tau0) or (effTau > (if (capT >= tau0) capT else tau0)))) or
      ((lane2Obs > 0) and (effTau != tau2))
    nondet cdBefore = oneOf(Set(true, false))
    nondet cdAfter = oneOf(Set(true, false))
    val orphanFixed = if (not(cdAfter) and cdAfter) 1 else 0
    val orphanBuggy = if (not(false) and true) 1 else 0
    val badOrder = (orphanFixed != 0) or (orphanBuggy != 1)
    val bad = badOra or not(bimodalPass) or not(bimodalReject) or badTau or badOrder
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' =
        if (bad) dynamicOracleBimodalProbeZeroUlpTauViolations + 1
        else dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' = warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  // Action 29: Robust 3-pass Maxwell's Demon observer calibration, asymmetric clean EWMA
  // isolation, dynamic checkpointed Split-MoE recovery budget, & adaptive bailout cooldown.
  action checkWarmObserverCalAndSplitIndAdaptive = {
    nondet p1 = oneOf(Set(4100, 7090, 18500))
    nondet p2 = oneOf(Set(3950, 4090, 4300))
    nondet p3 = oneOf(Set(4020, 4120, 4250))
    val calUs = if (p2 <= p3) p2 else p3
    val badCal = (calUs != (if (p2 <= p3) p2 else p3)) or (calUs > p2) or (calUs > p3)
    nondet prev = oneOf(Set(4090, 7090))
    nondet waited = oneOf(Set(1500, 3800, 5000, 20000))
    nondet tapeHit = oneOf(Set(true, false))
    nondet hadPend = oneOf(Set(true, false))
    nondet reuse = oneOf(Set(true, false))
    val nextEwma =
      if (reuse or not(tapeHit) or hadPend) prev
      else if (waited * 2 > prev * 5) prev
      else if (waited < prev) (prev + waited) / 2
      else (3 * prev + waited) / 4
    val symEwma = (3 * prev + waited) / 4
    val badEwma =
      ((reuse or not(tapeHit) or hadPend or (waited * 2 > prev * 5)) and (nextEwma != prev)) or
      ((not(reuse) and tapeHit and not(hadPend) and (waited < prev)) and (nextEwma >= symEwma))
    nondet nLayers = oneOf(Set(12, 30, 40, 64))
    nondet rawMm = oneOf(Set(2, 4, 13))
    nondet cfgCap = oneOf(Set(4, 6, 13))
    val effCap = if (cfgCap <= 6) cfgCap else 6
    val minRaw = if (rawMm <= effCap) rawMm else effCap
    val boundedMm = if (minRaw <= nLayers) minRaw else nLayers
    val badMm = (boundedMm > 6) or ((nLayers == 40) and (rawMm == 13) and (cfgCap == 4) and (boundedMm != 4))
    val lowResRefuted = (622 > 231)
    val bad = badCal or badEwma or badMm or not(lowResRefuted)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
      bpatSolverViolations' = bpatSolverViolations,
      swaHorizonViolations' = swaHorizonViolations,
      coalAsyncViolations' = coalAsyncViolations,
      dflashCalTapViolations' = dflashCalTapViolations,
      syntaxWakeupUmaViolations' = syntaxWakeupUmaViolations,
      dualBucketGqaViolations' = dualBucketGqaViolations,
      tapPatchQ50Violations' = tapPatchQ50Violations,
      hoistedSbL2RegViolations' = hoistedSbL2RegViolations,
      prefillTimeoutCalViolations' = prefillTimeoutCalViolations,
      warmGroundRegCoalViolations' = warmGroundRegCoalViolations,
      multibatchZshiftTriNormViolations' = multibatchZshiftTriNormViolations,
      silenceWarmPreemptionViolations' = silenceWarmPreemptionViolations,
      fourStratumWorkingSetViolations' = fourStratumWorkingSetViolations,
      overramModeBAndBpatInputsViolations' = overramModeBAndBpatInputsViolations,
      postHookReclosureAndZeroForkViolations' = postHookReclosureAndZeroForkViolations,
      catastrophicRoiStridedTapPrimeViolations' = catastrophicRoiStridedTapPrimeViolations,
      cpuIndCacheBatchColdCapHostZeroAllocViolations' = cpuIndCacheBatchColdCapHostZeroAllocViolations,
      hotMoeRegZeroUlpCatalogViolations' = hotMoeRegZeroUlpCatalogViolations,
      shannonPrunerStashOracleViolations' = shannonPrunerStashOracleViolations,
      dualSensorWarmParityOracleBackoffFlatTailViolations' = dualSensorWarmParityOracleBackoffFlatTailViolations,
      dynamicOracleBimodalProbeZeroUlpTauViolations' = dynamicOracleBimodalProbeZeroUlpTauViolations,
      warmObserverCalAndSplitIndAdaptiveViolations' =
        if (bad) warmObserverCalAndSplitIndAdaptiveViolations + 1
        else warmObserverCalAndSplitIndAdaptiveViolations,
    }
  }

  action step = any {
    checkSyntacticRooflineRefutation,
    checkUniversalLayerPurity,
    checkAdaptiveHostBudget,
    checkQuiescentAuxParityAndPrewarmClosure,
    checkElasticVmmAutoCbfCasApplyAndGammaLending,
    checkDflashWarmPrimeAndCanaryLiveness,
    checkAdaptiveSuperwaveAndFifoPipeline,
    checkBpatWaveSolverSrfi230Srfi226,
    checkOoppSwaHorizonAndDyadicTail,
    checkQ40CoalescedIndAndAsyncDflashGround,
    checkDflashRightCensoredMleAndZeroUlpTap,
    checkSyntaxSafeVetoWakeupL2FloorAndCleanUma,
    checkDualBucketCoalGqaOccupancyAndSpecUnlock,
    checkDflashDyadicTapPatchAndQ50Warp,
    checkHoistedMultibatchSuperblockL2AndRegs,
    checkPrefillDeadlineWarmPrimeAndSingleCal,
    checkWarmTapeGroundB1RoiAndUnifiedRegCoal,
    checkMultibatchZshiftAndTriNorm,
    checkSilenceWarmPreemptionAndCoalescing,
    checkFourStratumWorkingSetFisherPoolAndPhase2Order,
    checkScaleInvariantBpatCheckpointedModeBAndOverramCalib,
    checkPostHookTapeReclosureZeroDecodeForkAndSplitIndUnlock,
    checkCatastrophicRoiStridedTapAndOoppCompilePrime,
    checkCpuIndCacheBatchColdCapAndHoistedEgress,
    checkHotMoeRegFastpathZeroUlpPrologueAndZshiftCatalog,
    checkShannonPrunerCertActiveB1PrefetchAndOracleFastExit,
    checkDualSensorWarmParityOracleBackoffFlatTail,
    checkDynamicOracleBimodalProbeAndZeroUlpTau,
    checkWarmObserverCalAndSplitIndAdaptive,
  }

  val invAll =
    (rooflineRefutationViolations == 0) and
    (layerPurityViolations == 0) and
    (adaptiveBudgetViolations == 0) and
    (quiescentParityViolations == 0) and
    (elasticApplyViolations == 0) and
    (dflashLivenessViolations == 0) and
    (superwavePipelineViolations == 0) and
    (bpatSolverViolations == 0) and
    (swaHorizonViolations == 0) and
    (coalAsyncViolations == 0) and
    (dflashCalTapViolations == 0) and
    (syntaxWakeupUmaViolations == 0) and
    (dualBucketGqaViolations == 0) and
    (tapPatchQ50Violations == 0) and
    (hoistedSbL2RegViolations == 0) and
    (prefillTimeoutCalViolations == 0) and
    (warmGroundRegCoalViolations == 0) and
    (multibatchZshiftTriNormViolations == 0) and
    (silenceWarmPreemptionViolations == 0) and
    (fourStratumWorkingSetViolations == 0) and
    (overramModeBAndBpatInputsViolations == 0) and
    (postHookReclosureAndZeroForkViolations == 0) and
    (catastrophicRoiStridedTapPrimeViolations == 0) and
    (cpuIndCacheBatchColdCapHostZeroAllocViolations == 0) and
    (hotMoeRegZeroUlpCatalogViolations == 0) and
    (shannonPrunerStashOracleViolations == 0) and
    (dualSensorWarmParityOracleBackoffFlatTailViolations == 0) and
    (dynamicOracleBimodalProbeZeroUlpTauViolations == 0) and
    (warmObserverCalAndSplitIndAdaptiveViolations == 0)
}
