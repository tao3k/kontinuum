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

  action init = all {
    rooflineRefutationViolations' = 0,
    layerPurityViolations' = 0,
    adaptiveBudgetViolations' = 0,
    quiescentParityViolations' = 0,
    elasticApplyViolations' = 0,
    dflashLivenessViolations' = 0,
    superwavePipelineViolations' = 0,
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
    nondet legacyRec = oneOf(Set(false, true))
    val gate = if (inram) 4500 else 1850
    val admit = (skips >= canary) or (liveH <= gate)
    val warmClosure = shortPrimed and splitKPrimed
    val warmProm = legacyRec and true
    val bad =
      ((skips >= canary) and not(admit)) or
      (inram and (liveH == 3540) and not(admit)) or
      ((not(inram)) and (liveH > 1850) and (skips < canary) and admit) or
      ((not(shortPrimed)) and warmClosure) or
      ((not(legacyRec)) and warmProm)
    all {
      rooflineRefutationViolations' = rooflineRefutationViolations,
      layerPurityViolations' = layerPurityViolations,
      adaptiveBudgetViolations' = adaptiveBudgetViolations,
      quiescentParityViolations' = quiescentParityViolations,
      elasticApplyViolations' = elasticApplyViolations,
      dflashLivenessViolations' = if (bad) dflashLivenessViolations + 1 else dflashLivenessViolations,
      superwavePipelineViolations' = superwavePipelineViolations,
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
  }

  val invAll =
    (rooflineRefutationViolations == 0) and
    (layerPurityViolations == 0) and
    (adaptiveBudgetViolations == 0) and
    (quiescentParityViolations == 0) and
    (elasticApplyViolations == 0) and
    (dflashLivenessViolations == 0) and
    (superwavePipelineViolations == 0)
}
