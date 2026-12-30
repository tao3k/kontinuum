// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaSTileShackleExcision.lean`.
// Scheme-Core Shackle Excision: 3-Warp Peer-Only M=32 TC + EMMU Q8-GDN (B=32 636.87/765.91)
// + Unified B=1 EMMU (0 BLIT_COPY, -440 MiB) + Hetero (K_b) Packing + Live OOPP Super32 + 6 mutants.

module beyond_transformer_cuda_stile_shackle_excision_positive {
  var peakVramMib: int
  var totalVramMib: int
  var deadSnapVramMib: int
  var physicalDramGbs: int
  var b1BlitRollbacks: int
  var b32DivExactTpsX100: int
  var b32CohEffGbs: int
  var heteroRingUsed: int
  var heteroRingCap: int
  var heteroWaves: int
  var heteroStructPerUserX100: int
  var oopp8kSpeedupX100: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var barrierCount: int
  var barrierBudget: int
  var gdnQ8MsX100: int
  var q8SlotKb: int
  var f16SlotKb: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 0,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 0,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = 24,
    heteroRingCap' = 32,
    heteroWaves' = 16,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 8,
    barrierBudget' = 10,
    gdnQ8MsX100' = 461,
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = 0,
  }

  action stepUnifiedB32HeteroWave(isM32Wave: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 0,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 0,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = (if (isM32Wave) 32 else 24),
    heteroRingCap' = 32,
    heteroWaves' = 16,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes,
    barrierCount' = barrierCount, barrierBudget' = barrierBudget, gdnQ8MsX100' = gdnQ8MsX100, q8SlotKb' = q8SlotKb, f16SlotKb' = f16SlotKb, kernelCycles' = kernelCycles,
  }

  action stepPortableShackleKernel(wideM32: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 8,
    barrierBudget' = 10,
    gdnQ8MsX100' = (if (wideM32) 461 else 455),
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, deadSnapVramMib' = deadSnapVramMib, physicalDramGbs' = physicalDramGbs, b1BlitRollbacks' = b1BlitRollbacks, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32CohEffGbs' = b32CohEffGbs, heteroRingUsed' = heteroRingUsed, heteroRingCap' = heteroRingCap, heteroWaves' = heteroWaves, heteroStructPerUserX100' = heteroStructPerUserX100, oopp8kSpeedupX100' = oopp8kSpeedupX100,
    decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isM32Wave = oneOf(Set(false, true))
      stepUnifiedB32HeteroWave(isM32Wave)
    },
    {
      nondet wideM32 = oneOf(Set(false, true))
      stepPortableShackleKernel(wideM32)
    },
  }

  val invUnifiedB32HeteroServe = and {
    (peakVramMib < totalVramMib),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000),
    (b32CohEffGbs > (6 * physicalDramGbs)),
    (heteroRingUsed <= heteroRingCap),
    (heteroWaves > 0),
    (heteroStructPerUserX100 >= 9000),
    (oopp8kSpeedupX100 >= 700)
  }
  val invPortableShackleKernel = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    (barrierCount <= barrierBudget),
    (gdnQ8MsX100 <= 470),
    ((q8SlotKb * 100) < (f16SlotKb * 52))
  }

  val invAll = all {
    invUnifiedB32HeteroServe,
    invPortableShackleKernel,
  }

  run positiveCudaSTileShackleExcisionTest =
    init
      .then(stepPortableShackleKernel(false))
      .then(stepPortableShackleKernel(true))
      .then(stepUnifiedB32HeteroWave(false))
      .then(stepUnifiedB32HeteroWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000)
  })
}

module neg_barrier_budget_overflow {
  var peakVramMib: int
  var totalVramMib: int
  var deadSnapVramMib: int
  var physicalDramGbs: int
  var b1BlitRollbacks: int
  var b32DivExactTpsX100: int
  var b32CohEffGbs: int
  var heteroRingUsed: int
  var heteroRingCap: int
  var heteroWaves: int
  var heteroStructPerUserX100: int
  var oopp8kSpeedupX100: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var barrierCount: int
  var barrierBudget: int
  var gdnQ8MsX100: int
  var q8SlotKb: int
  var f16SlotKb: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 0,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 0,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = 24,
    heteroRingCap' = 32,
    heteroWaves' = 16,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 8,
    barrierBudget' = 10,
    gdnQ8MsX100' = 461,
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = 0,
  }

  action stepUnifiedB32HeteroWave(isM32Wave: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 0,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 0,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = (if (isM32Wave) 32 else 24),
    heteroRingCap' = 32,
    heteroWaves' = 16,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes,
    barrierCount' = barrierCount, barrierBudget' = barrierBudget, gdnQ8MsX100' = gdnQ8MsX100, q8SlotKb' = q8SlotKb, f16SlotKb' = f16SlotKb, kernelCycles' = kernelCycles,
  }

  action stepPortableShackleKernel(wideM32: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 14,
    barrierBudget' = 10,
    gdnQ8MsX100' = (if (wideM32) 461 else 455),
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, deadSnapVramMib' = deadSnapVramMib, physicalDramGbs' = physicalDramGbs, b1BlitRollbacks' = b1BlitRollbacks, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32CohEffGbs' = b32CohEffGbs, heteroRingUsed' = heteroRingUsed, heteroRingCap' = heteroRingCap, heteroWaves' = heteroWaves, heteroStructPerUserX100' = heteroStructPerUserX100, oopp8kSpeedupX100' = oopp8kSpeedupX100,
    decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isM32Wave = oneOf(Set(false, true))
      stepUnifiedB32HeteroWave(isM32Wave)
    },
    {
      nondet wideM32 = oneOf(Set(false, true))
      stepPortableShackleKernel(wideM32)
    },
  }

  val invUnifiedB32HeteroServe = and {
    (peakVramMib < totalVramMib),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000),
    (b32CohEffGbs > (6 * physicalDramGbs)),
    (heteroRingUsed <= heteroRingCap),
    (heteroWaves > 0),
    (heteroStructPerUserX100 >= 9000),
    (oopp8kSpeedupX100 >= 700)
  }
  val invPortableShackleKernel = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    (barrierCount <= barrierBudget),
    (gdnQ8MsX100 <= 470),
    ((q8SlotKb * 100) < (f16SlotKb * 52))
  }

  val invAll = all {
    invUnifiedB32HeteroServe,
    invPortableShackleKernel,
  }

  run positiveCudaSTileShackleExcisionTest =
    init
      .then(stepPortableShackleKernel(false))
      .then(stepPortableShackleKernel(true))
      .then(stepUnifiedB32HeteroWave(false))
      .then(stepUnifiedB32HeteroWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000)
  })
}

module neg_flash_attention_contamination {
  var peakVramMib: int
  var totalVramMib: int
  var deadSnapVramMib: int
  var physicalDramGbs: int
  var b1BlitRollbacks: int
  var b32DivExactTpsX100: int
  var b32CohEffGbs: int
  var heteroRingUsed: int
  var heteroRingCap: int
  var heteroWaves: int
  var heteroStructPerUserX100: int
  var oopp8kSpeedupX100: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var barrierCount: int
  var barrierBudget: int
  var gdnQ8MsX100: int
  var q8SlotKb: int
  var f16SlotKb: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 0,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 0,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = 24,
    heteroRingCap' = 32,
    heteroWaves' = 16,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 8,
    barrierBudget' = 10,
    gdnQ8MsX100' = 461,
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = 0,
  }

  action stepUnifiedB32HeteroWave(isM32Wave: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 0,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 0,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = (if (isM32Wave) 32 else 24),
    heteroRingCap' = 32,
    heteroWaves' = 16,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes,
    barrierCount' = barrierCount, barrierBudget' = barrierBudget, gdnQ8MsX100' = gdnQ8MsX100, q8SlotKb' = q8SlotKb, f16SlotKb' = f16SlotKb, kernelCycles' = kernelCycles,
  }

  action stepPortableShackleKernel(wideM32: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 1,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 8,
    barrierBudget' = 10,
    gdnQ8MsX100' = (if (wideM32) 461 else 455),
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, deadSnapVramMib' = deadSnapVramMib, physicalDramGbs' = physicalDramGbs, b1BlitRollbacks' = b1BlitRollbacks, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32CohEffGbs' = b32CohEffGbs, heteroRingUsed' = heteroRingUsed, heteroRingCap' = heteroRingCap, heteroWaves' = heteroWaves, heteroStructPerUserX100' = heteroStructPerUserX100, oopp8kSpeedupX100' = oopp8kSpeedupX100,
    decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isM32Wave = oneOf(Set(false, true))
      stepUnifiedB32HeteroWave(isM32Wave)
    },
    {
      nondet wideM32 = oneOf(Set(false, true))
      stepPortableShackleKernel(wideM32)
    },
  }

  val invUnifiedB32HeteroServe = and {
    (peakVramMib < totalVramMib),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000),
    (b32CohEffGbs > (6 * physicalDramGbs)),
    (heteroRingUsed <= heteroRingCap),
    (heteroWaves > 0),
    (heteroStructPerUserX100 >= 9000),
    (oopp8kSpeedupX100 >= 700)
  }
  val invPortableShackleKernel = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    (barrierCount <= barrierBudget),
    (gdnQ8MsX100 <= 470),
    ((q8SlotKb * 100) < (f16SlotKb * 52))
  }

  val invAll = all {
    invUnifiedB32HeteroServe,
    invPortableShackleKernel,
  }

  run positiveCudaSTileShackleExcisionTest =
    init
      .then(stepPortableShackleKernel(false))
      .then(stepPortableShackleKernel(true))
      .then(stepUnifiedB32HeteroWave(false))
      .then(stepUnifiedB32HeteroWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000)
  })
}

module neg_dead_fp32_snap_regression {
  var peakVramMib: int
  var totalVramMib: int
  var deadSnapVramMib: int
  var physicalDramGbs: int
  var b1BlitRollbacks: int
  var b32DivExactTpsX100: int
  var b32CohEffGbs: int
  var heteroRingUsed: int
  var heteroRingCap: int
  var heteroWaves: int
  var heteroStructPerUserX100: int
  var oopp8kSpeedupX100: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var barrierCount: int
  var barrierBudget: int
  var gdnQ8MsX100: int
  var q8SlotKb: int
  var f16SlotKb: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 0,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 0,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = 24,
    heteroRingCap' = 32,
    heteroWaves' = 16,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 8,
    barrierBudget' = 10,
    gdnQ8MsX100' = 461,
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = 0,
  }

  action stepUnifiedB32HeteroWave(isM32Wave: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 440,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 0,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = (if (isM32Wave) 32 else 24),
    heteroRingCap' = 32,
    heteroWaves' = 16,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes,
    barrierCount' = barrierCount, barrierBudget' = barrierBudget, gdnQ8MsX100' = gdnQ8MsX100, q8SlotKb' = q8SlotKb, f16SlotKb' = f16SlotKb, kernelCycles' = kernelCycles,
  }

  action stepPortableShackleKernel(wideM32: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 8,
    barrierBudget' = 10,
    gdnQ8MsX100' = (if (wideM32) 461 else 455),
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, deadSnapVramMib' = deadSnapVramMib, physicalDramGbs' = physicalDramGbs, b1BlitRollbacks' = b1BlitRollbacks, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32CohEffGbs' = b32CohEffGbs, heteroRingUsed' = heteroRingUsed, heteroRingCap' = heteroRingCap, heteroWaves' = heteroWaves, heteroStructPerUserX100' = heteroStructPerUserX100, oopp8kSpeedupX100' = oopp8kSpeedupX100,
    decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isM32Wave = oneOf(Set(false, true))
      stepUnifiedB32HeteroWave(isM32Wave)
    },
    {
      nondet wideM32 = oneOf(Set(false, true))
      stepPortableShackleKernel(wideM32)
    },
  }

  val invUnifiedB32HeteroServe = and {
    (peakVramMib < totalVramMib),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000),
    (b32CohEffGbs > (6 * physicalDramGbs)),
    (heteroRingUsed <= heteroRingCap),
    (heteroWaves > 0),
    (heteroStructPerUserX100 >= 9000),
    (oopp8kSpeedupX100 >= 700)
  }
  val invPortableShackleKernel = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    (barrierCount <= barrierBudget),
    (gdnQ8MsX100 <= 470),
    ((q8SlotKb * 100) < (f16SlotKb * 52))
  }

  val invAll = all {
    invUnifiedB32HeteroServe,
    invPortableShackleKernel,
  }

  run positiveCudaSTileShackleExcisionTest =
    init
      .then(stepPortableShackleKernel(false))
      .then(stepPortableShackleKernel(true))
      .then(stepUnifiedB32HeteroWave(false))
      .then(stepUnifiedB32HeteroWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000)
  })
}

module neg_b1_blit_rollback_regression {
  var peakVramMib: int
  var totalVramMib: int
  var deadSnapVramMib: int
  var physicalDramGbs: int
  var b1BlitRollbacks: int
  var b32DivExactTpsX100: int
  var b32CohEffGbs: int
  var heteroRingUsed: int
  var heteroRingCap: int
  var heteroWaves: int
  var heteroStructPerUserX100: int
  var oopp8kSpeedupX100: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var barrierCount: int
  var barrierBudget: int
  var gdnQ8MsX100: int
  var q8SlotKb: int
  var f16SlotKb: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 0,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 0,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = 24,
    heteroRingCap' = 32,
    heteroWaves' = 16,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 8,
    barrierBudget' = 10,
    gdnQ8MsX100' = 461,
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = 0,
  }

  action stepUnifiedB32HeteroWave(isM32Wave: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 0,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 60,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = (if (isM32Wave) 32 else 24),
    heteroRingCap' = 32,
    heteroWaves' = 16,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes,
    barrierCount' = barrierCount, barrierBudget' = barrierBudget, gdnQ8MsX100' = gdnQ8MsX100, q8SlotKb' = q8SlotKb, f16SlotKb' = f16SlotKb, kernelCycles' = kernelCycles,
  }

  action stepPortableShackleKernel(wideM32: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 8,
    barrierBudget' = 10,
    gdnQ8MsX100' = (if (wideM32) 461 else 455),
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, deadSnapVramMib' = deadSnapVramMib, physicalDramGbs' = physicalDramGbs, b1BlitRollbacks' = b1BlitRollbacks, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32CohEffGbs' = b32CohEffGbs, heteroRingUsed' = heteroRingUsed, heteroRingCap' = heteroRingCap, heteroWaves' = heteroWaves, heteroStructPerUserX100' = heteroStructPerUserX100, oopp8kSpeedupX100' = oopp8kSpeedupX100,
    decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isM32Wave = oneOf(Set(false, true))
      stepUnifiedB32HeteroWave(isM32Wave)
    },
    {
      nondet wideM32 = oneOf(Set(false, true))
      stepPortableShackleKernel(wideM32)
    },
  }

  val invUnifiedB32HeteroServe = and {
    (peakVramMib < totalVramMib),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000),
    (b32CohEffGbs > (6 * physicalDramGbs)),
    (heteroRingUsed <= heteroRingCap),
    (heteroWaves > 0),
    (heteroStructPerUserX100 >= 9000),
    (oopp8kSpeedupX100 >= 700)
  }
  val invPortableShackleKernel = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    (barrierCount <= barrierBudget),
    (gdnQ8MsX100 <= 470),
    ((q8SlotKb * 100) < (f16SlotKb * 52))
  }

  val invAll = all {
    invUnifiedB32HeteroServe,
    invPortableShackleKernel,
  }

  run positiveCudaSTileShackleExcisionTest =
    init
      .then(stepPortableShackleKernel(false))
      .then(stepPortableShackleKernel(true))
      .then(stepUnifiedB32HeteroWave(false))
      .then(stepUnifiedB32HeteroWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000)
  })
}

module neg_hetero_ring_overflow {
  var peakVramMib: int
  var totalVramMib: int
  var deadSnapVramMib: int
  var physicalDramGbs: int
  var b1BlitRollbacks: int
  var b32DivExactTpsX100: int
  var b32CohEffGbs: int
  var heteroRingUsed: int
  var heteroRingCap: int
  var heteroWaves: int
  var heteroStructPerUserX100: int
  var oopp8kSpeedupX100: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var barrierCount: int
  var barrierBudget: int
  var gdnQ8MsX100: int
  var q8SlotKb: int
  var f16SlotKb: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 0,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 0,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = 24,
    heteroRingCap' = 32,
    heteroWaves' = 16,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 8,
    barrierBudget' = 10,
    gdnQ8MsX100' = 461,
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = 0,
  }

  action stepUnifiedB32HeteroWave(isM32Wave: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 0,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 0,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = 33,
    heteroRingCap' = 32,
    heteroWaves' = 16,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes,
    barrierCount' = barrierCount, barrierBudget' = barrierBudget, gdnQ8MsX100' = gdnQ8MsX100, q8SlotKb' = q8SlotKb, f16SlotKb' = f16SlotKb, kernelCycles' = kernelCycles,
  }

  action stepPortableShackleKernel(wideM32: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 8,
    barrierBudget' = 10,
    gdnQ8MsX100' = (if (wideM32) 461 else 455),
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, deadSnapVramMib' = deadSnapVramMib, physicalDramGbs' = physicalDramGbs, b1BlitRollbacks' = b1BlitRollbacks, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32CohEffGbs' = b32CohEffGbs, heteroRingUsed' = heteroRingUsed, heteroRingCap' = heteroRingCap, heteroWaves' = heteroWaves, heteroStructPerUserX100' = heteroStructPerUserX100, oopp8kSpeedupX100' = oopp8kSpeedupX100,
    decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isM32Wave = oneOf(Set(false, true))
      stepUnifiedB32HeteroWave(isM32Wave)
    },
    {
      nondet wideM32 = oneOf(Set(false, true))
      stepPortableShackleKernel(wideM32)
    },
  }

  val invUnifiedB32HeteroServe = and {
    (peakVramMib < totalVramMib),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000),
    (b32CohEffGbs > (6 * physicalDramGbs)),
    (heteroRingUsed <= heteroRingCap),
    (heteroWaves > 0),
    (heteroStructPerUserX100 >= 9000),
    (oopp8kSpeedupX100 >= 700)
  }
  val invPortableShackleKernel = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    (barrierCount <= barrierBudget),
    (gdnQ8MsX100 <= 470),
    ((q8SlotKb * 100) < (f16SlotKb * 52))
  }

  val invAll = all {
    invUnifiedB32HeteroServe,
    invPortableShackleKernel,
  }

  run positiveCudaSTileShackleExcisionTest =
    init
      .then(stepPortableShackleKernel(false))
      .then(stepPortableShackleKernel(true))
      .then(stepUnifiedB32HeteroWave(false))
      .then(stepUnifiedB32HeteroWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000)
  })
}

module neg_lockstep_barrier_regression {
  var peakVramMib: int
  var totalVramMib: int
  var deadSnapVramMib: int
  var physicalDramGbs: int
  var b1BlitRollbacks: int
  var b32DivExactTpsX100: int
  var b32CohEffGbs: int
  var heteroRingUsed: int
  var heteroRingCap: int
  var heteroWaves: int
  var heteroStructPerUserX100: int
  var oopp8kSpeedupX100: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var barrierCount: int
  var barrierBudget: int
  var gdnQ8MsX100: int
  var q8SlotKb: int
  var f16SlotKb: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 0,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 0,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = 24,
    heteroRingCap' = 32,
    heteroWaves' = 16,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 8,
    barrierBudget' = 10,
    gdnQ8MsX100' = 461,
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = 0,
  }

  action stepUnifiedB32HeteroWave(isM32Wave: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22456,
    totalVramMib' = 23034,
    deadSnapVramMib' = 0,
    physicalDramGbs' = 300,
    b1BlitRollbacks' = 0,
    b32DivExactTpsX100' = 63687,
    b32CohEffGbs' = 2092,
    heteroRingUsed' = (if (isM32Wave) 32 else 24),
    heteroRingCap' = 32,
    heteroWaves' = 0,
    heteroStructPerUserX100' = 9221,
    oopp8kSpeedupX100' = 716,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes,
    barrierCount' = barrierCount, barrierBudget' = barrierBudget, gdnQ8MsX100' = gdnQ8MsX100, q8SlotKb' = q8SlotKb, f16SlotKb' = f16SlotKb, kernelCycles' = kernelCycles,
  }

  action stepPortableShackleKernel(wideM32: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    sramMaxBytes' = 6144,
    highOccSramCapBytes' = 12288,
    barrierCount' = 8,
    barrierBudget' = 10,
    gdnQ8MsX100' = (if (wideM32) 461 else 455),
    q8SlotKb' = 15840,
    f16SlotKb' = 30720,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, deadSnapVramMib' = deadSnapVramMib, physicalDramGbs' = physicalDramGbs, b1BlitRollbacks' = b1BlitRollbacks, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32CohEffGbs' = b32CohEffGbs, heteroRingUsed' = heteroRingUsed, heteroRingCap' = heteroRingCap, heteroWaves' = heteroWaves, heteroStructPerUserX100' = heteroStructPerUserX100, oopp8kSpeedupX100' = oopp8kSpeedupX100,
    decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isM32Wave = oneOf(Set(false, true))
      stepUnifiedB32HeteroWave(isM32Wave)
    },
    {
      nondet wideM32 = oneOf(Set(false, true))
      stepPortableShackleKernel(wideM32)
    },
  }

  val invUnifiedB32HeteroServe = and {
    (peakVramMib < totalVramMib),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000),
    (b32CohEffGbs > (6 * physicalDramGbs)),
    (heteroRingUsed <= heteroRingCap),
    (heteroWaves > 0),
    (heteroStructPerUserX100 >= 9000),
    (oopp8kSpeedupX100 >= 700)
  }
  val invPortableShackleKernel = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    (barrierCount <= barrierBudget),
    (gdnQ8MsX100 <= 470),
    ((q8SlotKb * 100) < (f16SlotKb * 52))
  }

  val invAll = all {
    invUnifiedB32HeteroServe,
    invPortableShackleKernel,
  }

  run positiveCudaSTileShackleExcisionTest =
    init
      .then(stepPortableShackleKernel(false))
      .then(stepPortableShackleKernel(true))
      .then(stepUnifiedB32HeteroWave(false))
      .then(stepUnifiedB32HeteroWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (deadSnapVramMib == 0),
    (b1BlitRollbacks == 0),
    (b32DivExactTpsX100 >= 62000)
  })
}
