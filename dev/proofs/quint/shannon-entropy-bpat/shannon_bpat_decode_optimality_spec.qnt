// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Hardware-Agnostic, Model-Agnostic Quint State-Machine Spec for Shannon
// Predictive Entropy & Beyond-Bandwidth `BPAT` Decode Optimality (`SB-1..SB-12`).
//
// Zero hardcoded chip bandwidths (GB/s) or model byte constants!
// Bound 1-to-1 with:
//   - `runtime/epistemic-collapse/features/jacobi-lookahead/specs/shannon-bpat-decode-optimality-default.json`
//   - `dev/proofs/lean/ShannonEntropyBpat/ShannonBpatDecodeOptimality.lean`
//   - `dev/proofs/attacks/shannon-bpat-decode-optimality-attack.json`

module shannon_bpat_decode_optimality_spec {

  // Strictly dimensionless L1 JSON Prototype parameters (mirrored 1-to-1)
  pure val MAX_OBS_COST_RATIO_BPS   = 900    // Maxwell's Demon: C_obs / C_1 <= 9%
  pure val MAX_STAB_OBS_PCT         = 2      // ADS-2a stability observer <= 2%
  pure val MIN_BPAT_GAIN_BPS        = 10300  // > 1.03x strict net BPAT gain
  pure val INRAM_COMPUTE_MAX_PCT    = 72     // GPU compute weights <= 72% of host RAM
  pure val COLD_LOOKUP_MAX_BPT_BPS  = 1      // Cold O(1) lookup <= 0.01% of active wave
  pure val MCONE_MIN_CONES          = 4
  pure val MCONE_MAX_CONES          = 16
  pure val COAL_MIN_B               = 2
  pure val COAL_MAX_B               = 16
  pure val PRUNER_MIN_SPEEDUP_BPS   = 10200
  pure val SPARSE_MIN_MARGIN_MILLI  = 2600
  pure val SPARSE_PERT_COEFF_MILLI  = 300

  pure def computeResidencyAdmissible(computeRamPct: int, coldBptBps: int): bool =
    computeRamPct > 0 and
    computeRamPct <= INRAM_COMPUTE_MAX_PCT and
    coldBptBps <= COLD_LOOKUP_MAX_BPT_BPS

  pure def prunerRoiAdmissible(costNativeBps: int, costPrunerBps: int): bool =
    costPrunerBps > 0 and costNativeBps * 10000 >= costPrunerBps * PRUNER_MIN_SPEEDUP_BPS

  pure def marginCertified(rawMarginMilli: int, rhoMilli: int): bool =
    rawMarginMilli > 0 and
    rawMarginMilli >= SPARSE_MIN_MARGIN_MILLI and
    rawMarginMilli * 1000 > 2 * SPARSE_PERT_COEFF_MILLI * rhoMilli

  pure def waveRelativeCostBps(fDBps: int, fMBps: int, rhoMoEBps: int, etaObsBps: int): int =
    fDBps + (fMBps * rhoMoEBps) / 10000 + etaObsBps

  pure def achievesBpatGain(effTokBps: int, costBps: int, targetGainBps: int): bool =
    costBps > 0 and effTokBps * 10000 >= targetGainBps * costBps

  var modelClass: str           // "moe-26b-class" | "hybrid-gdn-moe-35b-class"
  var denseFracBps: int         // 6350 (26B) or 8040 (35B)
  var moeFracBps: int           // 3650 (26B) or 1960 (35B)
  var computeRamPct: int        // 50% (26B) or 68% (35B)
  var coldLookupBptBps: int     // 0 bps (<= 1 bps = O(1) lookup)
  var inramComputeActive: bool
  var coldLookupPinnedToGpu: bool
  var abliterated: bool
  var regime: str               // "tier0-zero-entropy" | "mcone-antichain" | "tier12-1d-spec" | "ads-loop-veto"
  var coneWidthW: int
  var zeroPromptRewrite: bool
  var liveRootReused: bool
  var coalescedMoeActive: bool
  var etaObsBps: int            // Dimensionless observer / drafter cost ratio (bps of C_1)
  var stabObserverPct: int      // ADS-2a stability observer %
  var prunerActive: bool
  var lastNativeCostBps: int
  var lastPrunerCostBps: int
  var lastEffTokBps: int
  var lastWaveCostBps: int
  var sparseActive: bool
  var sparseMarginMilli: int
  var sparseRhoMilli: int
  var surgicalReverifyDone: bool
  var argmaxFlipObserved: bool
  var loopVetoActive: bool
  var effectiveCollapseWidth: int
  var silentFallbackCount: int

  action init = all {
    modelClass' = "moe-26b-class",
    denseFracBps' = 6350,
    moeFracBps' = 3650,
    computeRamPct' = 50,
    coldLookupBptBps' = 0,
    inramComputeActive' = true,
    coldLookupPinnedToGpu' = false,
    abliterated' = true,
    regime' = "mcone-antichain",
    coneWidthW' = 8,
    zeroPromptRewrite' = true,
    liveRootReused' = true,
    coalescedMoeActive' = true,
    etaObsBps' = 200,
    stabObserverPct' = 1,
    prunerActive' = false,
    lastNativeCostBps' = 10000,
    lastPrunerCostBps' = 11000,
    lastEffTokBps' = 80000,
    lastWaveCostBps' = 17500,
    sparseActive' = false,
    sparseMarginMilli' = 4000,
    sparseRhoMilli' = 1740,
    surgicalReverifyDone' = false,
    argmaxFlipObserved' = false,
    loopVetoActive' = false,
    effectiveCollapseWidth' = 8,
    silentFallbackCount' = 0,
  }

  // Load 26B-class or 35B-class model under Cold-Lookup Separation
  action selectModelClass = {
    nondet mc = oneOf(Set("moe-26b-class", "hybrid-gdn-moe-35b-class"))
    val fd  = if (mc == "moe-26b-class") 6350 else 8040
    val fm  = 10000 - fd
    val cp  = if (mc == "moe-26b-class") 50 else 68
    val adm = computeResidencyAdmissible(cp, 0)
    all {
      modelClass' = mc,
      denseFracBps' = fd,
      moeFracBps' = fm,
      computeRamPct' = cp,
      coldLookupBptBps' = 0,
      inramComputeActive' = adm,
      coldLookupPinnedToGpu' = false,
      abliterated' = true,
      regime' = "mcone-antichain",
      coneWidthW' = 8,
      zeroPromptRewrite' = true,
      liveRootReused' = true,
      coalescedMoeActive' = true,
      etaObsBps' = 200,
      stabObserverPct' = 1,
      prunerActive' = false,
      lastNativeCostBps' = 10000,
      lastPrunerCostBps' = 11000,
      lastEffTokBps' = 80000,
      lastWaveCostBps' = waveRelativeCostBps(fd, fm, if (mc == "moe-26b-class") 30000 else 35000, 200),
      sparseActive' = false,
      sparseMarginMilli' = 4000,
      sparseRhoMilli' = 1740,
      surgicalReverifyDone' = false,
      argmaxFlipObserved' = false,
      loopVetoActive' = false,
      effectiveCollapseWidth' = 8,
      silentFallbackCount' = 0,
    }
  }

  // Execute M-Cone Causal Antichain Wave (W in {4, 8, 16}, 0 rejections, 0 B extra weights!)
  action runMconeAntichainWave = {
    nondet w = oneOf(Set(4, 8, 16))
    nondet obsPct = oneOf(Set(0, 1, 2))
    val rhoU = if (w == 4) 22000 else if (w == 8) 32000 else 48000
    val eta  = obsPct * 100
    val cost = waveRelativeCostBps(denseFracBps, moeFracBps, rhoU, eta)
    all {
      regime' = "mcone-antichain",
      coneWidthW' = w,
      zeroPromptRewrite' = true,
      liveRootReused' = true,
      coalescedMoeActive' = true,
      etaObsBps' = eta,
      stabObserverPct' = obsPct,
      lastEffTokBps' = w * 10000,
      lastWaveCostBps' = cost,
      sparseActive' = false,
      surgicalReverifyDone' = false,
      argmaxFlipObserved' = false,
      loopVetoActive' = false,
      effectiveCollapseWidth' = w,
      modelClass' = modelClass, denseFracBps' = denseFracBps, moeFracBps' = moeFracBps,
      computeRamPct' = computeRamPct, coldLookupBptBps' = coldLookupBptBps,
      inramComputeActive' = inramComputeActive, coldLookupPinnedToGpu' = coldLookupPinnedToGpu,
      abliterated' = abliterated, prunerActive' = prunerActive,
      lastNativeCostBps' = lastNativeCostBps, lastPrunerCostBps' = lastPrunerCostBps,
      sparseMarginMilli' = sparseMarginMilli, sparseRhoMilli' = sparseRhoMilli,
      silentFallbackCount' = silentFallbackCount,
    }
  }

  // Execute Tier-0 Zero-Entropy (H=0) + Tier 1-2 Maxwell-Demon-Admissible 1D Wave
  action runMaxwell1dWave = {
    nondet b = oneOf(Set(4, 6, 8))
    nondet eta = oneOf(Set(100, 500, 850))  // <= 9% Maxwell's Demon bound!
    nondet useSparse = oneOf(Set(false, true))
    nondet margin = oneOf(Set(1200, 3200))
    nondet rhoM = oneOf(Set(0, 1740))
    val cert = marginCertified(margin, rhoM)
    val rev  = useSparse and not(cert)
    val rhoU = if (b == 4) 20000 else if (b == 6) 24000 else 28000
    val cost = waveRelativeCostBps(denseFracBps, moeFracBps, rhoU, eta)
    val acc  = if (b == 4) 24000 else if (b == 6) 28000 else 32000
    all {
      regime' = "tier12-1d-spec",
      coneWidthW' = b,
      coalescedMoeActive' = true,
      etaObsBps' = eta,
      stabObserverPct' = 1,
      lastEffTokBps' = acc,
      lastWaveCostBps' = cost,
      sparseActive' = useSparse,
      sparseMarginMilli' = margin,
      sparseRhoMilli' = rhoM,
      surgicalReverifyDone' = rev,
      argmaxFlipObserved' = false,
      loopVetoActive' = false,
      effectiveCollapseWidth' = b,
      modelClass' = modelClass, denseFracBps' = denseFracBps, moeFracBps' = moeFracBps,
      computeRamPct' = computeRamPct, coldLookupBptBps' = coldLookupBptBps,
      inramComputeActive' = inramComputeActive, coldLookupPinnedToGpu' = coldLookupPinnedToGpu,
      abliterated' = abliterated, zeroPromptRewrite' = zeroPromptRewrite,
      liveRootReused' = liveRootReused, prunerActive' = prunerActive,
      lastNativeCostBps' = lastNativeCostBps, lastPrunerCostBps' = lastPrunerCostBps,
      silentFallbackCount' = silentFallbackCount,
    }
  }

  // Evaluate ROI-gated LM-Head Pruner admission (rejects negative-ROI BPAT inversion!)
  action evalPrunerRoi = {
    nondet cNat = oneOf(Set(10000, 19500, 26600))
    nondet cPrn = oneOf(Set(8500, 11000, 33600, 51500))
    all {
      lastNativeCostBps' = cNat,
      lastPrunerCostBps' = cPrn,
      prunerActive' = prunerRoiAdmissible(cNat, cPrn),
      modelClass' = modelClass, denseFracBps' = denseFracBps, moeFracBps' = moeFracBps,
      computeRamPct' = computeRamPct, coldLookupBptBps' = coldLookupBptBps,
      inramComputeActive' = inramComputeActive, coldLookupPinnedToGpu' = coldLookupPinnedToGpu,
      abliterated' = abliterated, regime' = regime, coneWidthW' = coneWidthW,
      zeroPromptRewrite' = zeroPromptRewrite, liveRootReused' = liveRootReused,
      coalescedMoeActive' = coalescedMoeActive, etaObsBps' = etaObsBps,
      stabObserverPct' = stabObserverPct, lastEffTokBps' = lastEffTokBps,
      lastWaveCostBps' = lastWaveCostBps, sparseActive' = sparseActive,
      sparseMarginMilli' = sparseMarginMilli, sparseRhoMilli' = sparseRhoMilli,
      surgicalReverifyDone' = surgicalReverifyDone, argmaxFlipObserved' = argmaxFlipObserved,
      loopVetoActive' = loopVetoActive, effectiveCollapseWidth' = effectiveCollapseWidth,
      silentFallbackCount' = silentFallbackCount,
    }
  }

  // ADS-7 Pathological Abliterated Entropy Veto: immediately collapses width to 1!
  action triggerAdsLoopVeto = all {
    regime' = "ads-loop-veto",
    loopVetoActive' = true,
    coneWidthW' = 1,
    coalescedMoeActive' = false,
    effectiveCollapseWidth' = 1,
    etaObsBps' = 100,
    stabObserverPct' = 1,
    sparseActive' = false,
    surgicalReverifyDone' = false,
    modelClass' = modelClass, denseFracBps' = denseFracBps, moeFracBps' = moeFracBps,
    computeRamPct' = computeRamPct, coldLookupBptBps' = coldLookupBptBps,
    inramComputeActive' = inramComputeActive, coldLookupPinnedToGpu' = coldLookupPinnedToGpu,
    abliterated' = abliterated, zeroPromptRewrite' = zeroPromptRewrite,
    liveRootReused' = liveRootReused, prunerActive' = prunerActive,
    lastNativeCostBps' = lastNativeCostBps, lastPrunerCostBps' = lastPrunerCostBps,
    lastEffTokBps' = lastEffTokBps, lastWaveCostBps' = lastWaveCostBps,
    sparseMarginMilli' = sparseMarginMilli, sparseRhoMilli' = sparseRhoMilli,
    argmaxFlipObserved' = argmaxFlipObserved, silentFallbackCount' = silentFallbackCount,
  }

  action step = any {
    selectModelClass,
    runMconeAntichainWave,
    runMaxwell1dWave,
    evalPrunerRoi,
    triggerAdsLoopVeto,
  }

  // === Formal Hardware-Free Invariants (`SB-1..SB-12`) ===

  // INV-1: Cold O(1) Lookup Decoupling & In-RAM Compute Residency (both 26B & 35B!)
  val invColdLookupDecoupledInram =
    inramComputeActive and not(coldLookupPinnedToGpu) and
    computeResidencyAdmissible(computeRamPct, coldLookupBptBps)

  // INV-2: Maxwell's Demon Observer Cost Bound (C_obs / C_1 <= 9% & ADS-2a <= 2%)
  val invMaxwellDemonBound =
    etaObsBps <= MAX_OBS_COST_RATIO_BPS and stabObserverPct <= MAX_STAB_OBS_PCT

  // INV-3: Pruner Negative-ROI BPAT Guard
  val invPrunerBpatRoi =
    prunerActive implies prunerRoiAdmissible(lastNativeCostBps, lastPrunerCostBps)

  // INV-4: Cross-Token MoE Coalescing Across ALL Multi-Token Waves (B/W in 2..16)
  val invCoalescedMoeAllMulti =
    (coneWidthW >= COAL_MIN_B and coneWidthW <= COAL_MAX_B) implies coalescedMoeActive

  // INV-5: Zero-Prompt & Live-Root Reuse Contract on M-Cone Antichains
  val invMconeZeroPromptAndRootReuse =
    (regime == "mcone-antichain") implies
      (coneWidthW >= MCONE_MIN_CONES and coneWidthW <= MCONE_MAX_CONES and
       zeroPromptRewrite and liveRootReused and
       achievesBpatGain(lastEffTokBps, lastWaveCostBps, 25000)) // >= 2.5x even at W=4, >= 4.5x at W=8!

  // INV-6: Strict Beyond-Bandwidth Net Gain on 1D Speculative Waves (> 1.03x)
  val inv1dNetBpatGain =
    (regime == "tier12-1d-spec") implies
      achievesBpatGain(lastEffTokBps, lastWaveCostBps, MIN_BPAT_GAIN_BPS)

  // INV-7: 0-ULP / Argmax-Invariant Certified Sparse-K Soundness
  val invCertifiedSparseExact =
    not(argmaxFlipObserved) and
    (sparseActive implies (marginCertified(sparseMarginMilli, sparseRhoMilli) or surgicalReverifyDone))

  // INV-8: ADS-7 Pathological-Entropy Firewall (Zero Loop Amplification on Abliterated Models)
  val invAdsPathologicalFirewall =
    (abliterated and loopVetoActive) implies (effectiveCollapseWidth == 1)

  // INV-9: Zero Silent Slow-Path Fallback
  val invZeroSilentFallback =
    silentFallbackCount == 0

  val invAll = all {
    invColdLookupDecoupledInram,
    invMaxwellDemonBound,
    invPrunerBpatRoi,
    invCoalescedMoeAllMulti,
    invMconeZeroPromptAndRootReuse,
    inv1dNetBpatGain,
    invCertifiedSparseExact,
    invAdsPathologicalFirewall,
    invZeroSilentFallback,
  }
}
