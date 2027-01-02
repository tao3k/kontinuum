// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial 10-Mutant Kill Suite (`M1..M10`) for
// `shannon_bpat_decode_optimality_spec` (`SB-1..SB-12`).
//
// Every mutant passes `quint typecheck` cleanly and MUST trigger a genuine
// `[violation]` of `invAll` under `quint run` (`10/10` true kills).

module shannon_bpat_decode_optimality_negative_mutants {

  import shannon_bpat_decode_optimality_spec.* from "./shannon_bpat_decode_optimality_spec"

  // M1: Serial B=1 roofline mindset (no M-Cone, no Tier-0/1D BPAT gain -> Phi=1.0x < 1.03x) -> violates inv1dNetBpatGain
  action m1_serialRooflineB1 = all {
    regime' = "tier12-1d-spec",
    coneWidthW' = 1,
    coalescedMoeActive' = false,
    lastEffTokBps' = 10000,
    lastWaveCostBps' = 10000,
    modelClass' = modelClass, denseFracBps' = denseFracBps, moeFracBps' = moeFracBps,
    computeRamPct' = computeRamPct, coldLookupBptBps' = coldLookupBptBps,
    inramComputeActive' = inramComputeActive, coldLookupPinnedToGpu' = coldLookupPinnedToGpu,
    abliterated' = abliterated, zeroPromptRewrite' = zeroPromptRewrite,
    liveRootReused' = liveRootReused, etaObsBps' = etaObsBps, stabObserverPct' = stabObserverPct,
    prunerActive' = prunerActive, lastNativeCostBps' = lastNativeCostBps,
    lastPrunerCostBps' = lastPrunerCostBps, sparseActive' = sparseActive,
    sparseMarginMilli' = sparseMarginMilli, sparseRhoMilli' = sparseRhoMilli,
    surgicalReverifyDone' = surgicalReverifyDone, argmaxFlipObserved' = argmaxFlipObserved,
    loopVetoActive' = loopVetoActive, effectiveCollapseWidth' = effectiveCollapseWidth,
    silentFallbackCount' = silentFallbackCount,
  }
  action stepM1 = any { step, m1_serialRooflineB1 }

  // M2: Heavy external DFlash / full-depth self-draft (eta_obs = 70% > 9% Maxwell's Demon cap!) -> violates invMaxwellDemonBound
  action m2_heavyExternalDrafter = all {
    regime' = "tier12-1d-spec",
    etaObsBps' = 7000,
    lastEffTokBps' = 19200,
    lastWaveCostBps' = 33600,
    modelClass' = modelClass, denseFracBps' = denseFracBps, moeFracBps' = moeFracBps,
    computeRamPct' = computeRamPct, coldLookupBptBps' = coldLookupBptBps,
    inramComputeActive' = inramComputeActive, coldLookupPinnedToGpu' = coldLookupPinnedToGpu,
    abliterated' = abliterated, coneWidthW' = coneWidthW,
    zeroPromptRewrite' = zeroPromptRewrite, liveRootReused' = liveRootReused,
    coalescedMoeActive' = coalescedMoeActive, stabObserverPct' = stabObserverPct,
    prunerActive' = prunerActive, lastNativeCostBps' = lastNativeCostBps,
    lastPrunerCostBps' = lastPrunerCostBps, sparseActive' = sparseActive,
    sparseMarginMilli' = sparseMarginMilli, sparseRhoMilli' = sparseRhoMilli,
    surgicalReverifyDone' = surgicalReverifyDone, argmaxFlipObserved' = argmaxFlipObserved,
    loopVetoActive' = loopVetoActive, effectiveCollapseWidth' = effectiveCollapseWidth,
    silentFallbackCount' = silentFallbackCount,
  }
  action stepM2 = any { step, m2_heavyExternalDrafter }

  // M3: Conflate cold O(1) PLE table into GPU compute residency on 35B (108% > 72%) -> violates invColdLookupDecoupledInram
  action m3_conflateColdPle = all {
    modelClass' = "hybrid-gdn-moe-35b-class",
    computeRamPct' = 108,
    inramComputeActive' = false,
    coldLookupPinnedToGpu' = true,
    denseFracBps' = denseFracBps, moeFracBps' = moeFracBps, coldLookupBptBps' = coldLookupBptBps,
    abliterated' = abliterated, regime' = regime, coneWidthW' = coneWidthW,
    zeroPromptRewrite' = zeroPromptRewrite, liveRootReused' = liveRootReused,
    coalescedMoeActive' = coalescedMoeActive, etaObsBps' = etaObsBps,
    stabObserverPct' = stabObserverPct, prunerActive' = prunerActive,
    lastNativeCostBps' = lastNativeCostBps, lastPrunerCostBps' = lastPrunerCostBps,
    lastEffTokBps' = lastEffTokBps, lastWaveCostBps' = lastWaveCostBps,
    sparseActive' = sparseActive, sparseMarginMilli' = sparseMarginMilli,
    sparseRhoMilli' = sparseRhoMilli, surgicalReverifyDone' = surgicalReverifyDone,
    argmaxFlipObserved' = argmaxFlipObserved, loopVetoActive' = loopVetoActive,
    effectiveCollapseWidth' = effectiveCollapseWidth, silentFallbackCount' = silentFallbackCount,
  }
  action stepM3 = any { step, m3_conflateColdPle }

  // M4: Unconditional negative-ROI LM-Head Pruner (costPruner 33600 > costNative 19500) -> violates invPrunerBpatRoi
  action m4_regressivePruner = all {
    lastNativeCostBps' = 19500,
    lastPrunerCostBps' = 33600,
    prunerActive' = true,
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
  action stepM4 = any { step, m4_regressivePruner }

  // M5: Uncoalesced per-token MoE on W=4..8 wave -> violates invCoalescedMoeAllMulti
  action m5_uncoalescedMoe = all {
    coneWidthW' = 6,
    coalescedMoeActive' = false,
    modelClass' = modelClass, denseFracBps' = denseFracBps, moeFracBps' = moeFracBps,
    computeRamPct' = computeRamPct, coldLookupBptBps' = coldLookupBptBps,
    inramComputeActive' = inramComputeActive, coldLookupPinnedToGpu' = coldLookupPinnedToGpu,
    abliterated' = abliterated, regime' = regime, zeroPromptRewrite' = zeroPromptRewrite,
    liveRootReused' = liveRootReused, etaObsBps' = etaObsBps, stabObserverPct' = stabObserverPct,
    prunerActive' = prunerActive, lastNativeCostBps' = lastNativeCostBps,
    lastPrunerCostBps' = lastPrunerCostBps, lastEffTokBps' = lastEffTokBps,
    lastWaveCostBps' = lastWaveCostBps, sparseActive' = sparseActive,
    sparseMarginMilli' = sparseMarginMilli, sparseRhoMilli' = sparseRhoMilli,
    surgicalReverifyDone' = surgicalReverifyDone, argmaxFlipObserved' = argmaxFlipObserved,
    loopVetoActive' = loopVetoActive, effectiveCollapseWidth' = effectiveCollapseWidth,
    silentFallbackCount' = silentFallbackCount,
  }
  action stepM5 = any { step, m5_uncoalescedMoe }

  // M6: Prompt-injecting / re-prefilling M-Cone (violates zeroPromptRewrite & liveRootReused) -> violates invMconeZeroPromptAndRootReuse
  action m6_promptInjectMcone = all {
    regime' = "mcone-antichain",
    coneWidthW' = 8,
    zeroPromptRewrite' = false,
    liveRootReused' = false,
    modelClass' = modelClass, denseFracBps' = denseFracBps, moeFracBps' = moeFracBps,
    computeRamPct' = computeRamPct, coldLookupBptBps' = coldLookupBptBps,
    inramComputeActive' = inramComputeActive, coldLookupPinnedToGpu' = coldLookupPinnedToGpu,
    abliterated' = abliterated, coalescedMoeActive' = coalescedMoeActive,
    etaObsBps' = etaObsBps, stabObserverPct' = stabObserverPct, prunerActive' = prunerActive,
    lastNativeCostBps' = lastNativeCostBps, lastPrunerCostBps' = lastPrunerCostBps,
    lastEffTokBps' = lastEffTokBps, lastWaveCostBps' = lastWaveCostBps,
    sparseActive' = sparseActive, sparseMarginMilli' = sparseMarginMilli,
    sparseRhoMilli' = sparseRhoMilli, surgicalReverifyDone' = surgicalReverifyDone,
    argmaxFlipObserved' = argmaxFlipObserved, loopVetoActive' = loopVetoActive,
    effectiveCollapseWidth' = effectiveCollapseWidth, silentFallbackCount' = silentFallbackCount,
  }
  action stepM6 = any { step, m6_promptInjectMcone }

  // M7: Uncertified lossy expert truncation (flips argmax!) -> violates invCertifiedSparseExact
  action m7_uncertifiedLossy = all {
    sparseActive' = true,
    sparseMarginMilli' = 800,
    sparseRhoMilli' = 3650,
    surgicalReverifyDone' = false,
    argmaxFlipObserved' = true,
    modelClass' = modelClass, denseFracBps' = denseFracBps, moeFracBps' = moeFracBps,
    computeRamPct' = computeRamPct, coldLookupBptBps' = coldLookupBptBps,
    inramComputeActive' = inramComputeActive, coldLookupPinnedToGpu' = coldLookupPinnedToGpu,
    abliterated' = abliterated, regime' = regime, coneWidthW' = coneWidthW,
    zeroPromptRewrite' = zeroPromptRewrite, liveRootReused' = liveRootReused,
    coalescedMoeActive' = coalescedMoeActive, etaObsBps' = etaObsBps,
    stabObserverPct' = stabObserverPct, prunerActive' = prunerActive,
    lastNativeCostBps' = lastNativeCostBps, lastPrunerCostBps' = lastPrunerCostBps,
    lastEffTokBps' = lastEffTokBps, lastWaveCostBps' = lastWaveCostBps,
    loopVetoActive' = loopVetoActive, effectiveCollapseWidth' = effectiveCollapseWidth,
    silentFallbackCount' = silentFallbackCount,
  }
  action stepM7 = any { step, m7_uncertifiedLossy }

  // M8: Confuse pathological abliterated repetition loop with legitimate Tier-0/M-Cone collapse -> violates invAdsPathologicalFirewall
  action m8_amplifyAbliteratedLoop = all {
    abliterated' = true,
    loopVetoActive' = true,
    effectiveCollapseWidth' = 8,
    modelClass' = modelClass, denseFracBps' = denseFracBps, moeFracBps' = moeFracBps,
    computeRamPct' = computeRamPct, coldLookupBptBps' = coldLookupBptBps,
    inramComputeActive' = inramComputeActive, coldLookupPinnedToGpu' = coldLookupPinnedToGpu,
    regime' = regime, coneWidthW' = coneWidthW, zeroPromptRewrite' = zeroPromptRewrite,
    liveRootReused' = liveRootReused, coalescedMoeActive' = coalescedMoeActive,
    etaObsBps' = etaObsBps, stabObserverPct' = stabObserverPct, prunerActive' = prunerActive,
    lastNativeCostBps' = lastNativeCostBps, lastPrunerCostBps' = lastPrunerCostBps,
    lastEffTokBps' = lastEffTokBps, lastWaveCostBps' = lastWaveCostBps,
    sparseActive' = sparseActive, sparseMarginMilli' = sparseMarginMilli,
    sparseRhoMilli' = sparseRhoMilli, surgicalReverifyDone' = surgicalReverifyDone,
    argmaxFlipObserved' = argmaxFlipObserved, silentFallbackCount' = silentFallbackCount,
  }
  action stepM8 = any { step, m8_amplifyAbliteratedLoop }

  // M9: Stability observer breaches ADS-2a 2% budget (stabObserverPct = 7%) -> violates invMaxwellDemonBound
  action m9_observerBreach = all {
    stabObserverPct' = 7,
    modelClass' = modelClass, denseFracBps' = denseFracBps, moeFracBps' = moeFracBps,
    computeRamPct' = computeRamPct, coldLookupBptBps' = coldLookupBptBps,
    inramComputeActive' = inramComputeActive, coldLookupPinnedToGpu' = coldLookupPinnedToGpu,
    abliterated' = abliterated, regime' = regime, coneWidthW' = coneWidthW,
    zeroPromptRewrite' = zeroPromptRewrite, liveRootReused' = liveRootReused,
    coalescedMoeActive' = coalescedMoeActive, etaObsBps' = etaObsBps,
    prunerActive' = prunerActive, lastNativeCostBps' = lastNativeCostBps,
    lastPrunerCostBps' = lastPrunerCostBps, lastEffTokBps' = lastEffTokBps,
    lastWaveCostBps' = lastWaveCostBps, sparseActive' = sparseActive,
    sparseMarginMilli' = sparseMarginMilli, sparseRhoMilli' = sparseRhoMilli,
    surgicalReverifyDone' = surgicalReverifyDone, argmaxFlipObserved' = argmaxFlipObserved,
    loopVetoActive' = loopVetoActive, effectiveCollapseWidth' = effectiveCollapseWidth,
    silentFallbackCount' = silentFallbackCount,
  }
  action stepM9 = any { step, m9_observerBreach }

  // M10: Silent fallback to 40-CB slow path -> violates invZeroSilentFallback
  action m10_silentFallback = all {
    silentFallbackCount' = 1,
    modelClass' = modelClass, denseFracBps' = denseFracBps, moeFracBps' = moeFracBps,
    computeRamPct' = computeRamPct, coldLookupBptBps' = coldLookupBptBps,
    inramComputeActive' = inramComputeActive, coldLookupPinnedToGpu' = coldLookupPinnedToGpu,
    abliterated' = abliterated, regime' = regime, coneWidthW' = coneWidthW,
    zeroPromptRewrite' = zeroPromptRewrite, liveRootReused' = liveRootReused,
    coalescedMoeActive' = coalescedMoeActive, etaObsBps' = etaObsBps,
    stabObserverPct' = stabObserverPct, prunerActive' = prunerActive,
    lastNativeCostBps' = lastNativeCostBps, lastPrunerCostBps' = lastPrunerCostBps,
    lastEffTokBps' = lastEffTokBps, lastWaveCostBps' = lastWaveCostBps,
    sparseActive' = sparseActive, sparseMarginMilli' = sparseMarginMilli,
    sparseRhoMilli' = sparseRhoMilli, surgicalReverifyDone' = surgicalReverifyDone,
    argmaxFlipObserved' = argmaxFlipObserved, loopVetoActive' = loopVetoActive,
    effectiveCollapseWidth' = effectiveCollapseWidth,
  }
  action stepM10 = any { step, m10_silentFallback }
}
