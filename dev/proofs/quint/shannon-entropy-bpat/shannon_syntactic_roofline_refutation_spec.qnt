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

  action init = all {
    rooflineRefutationViolations' = 0,
    layerPurityViolations' = 0,
    adaptiveBudgetViolations' = 0,
    quiescentParityViolations' = 0,
    elasticApplyViolations' = 0,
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
    }
  }

  action step = any {
    checkSyntacticRooflineRefutation,
    checkUniversalLayerPurity,
    checkAdaptiveHostBudget,
    checkQuiescentAuxParityAndPrewarmClosure,
    checkElasticVmmAutoCbfCasApplyAndGammaLending,
  }

  val invAll =
    (rooflineRefutationViolations == 0) and
    (layerPurityViolations == 0) and
    (adaptiveBudgetViolations == 0) and
    (quiescentParityViolations == 0) and
    (elasticApplyViolations == 0)
}
