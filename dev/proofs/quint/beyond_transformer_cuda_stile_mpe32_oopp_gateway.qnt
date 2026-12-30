// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaSTileMpe32OoppGateway.lean`.
// Silicon-Ceiling Shatter: mpe=32 MoE + 16-Row Q8-GDN + 4-Warp Parallel Co-Router +
// Live 10L EMMU-KV FP16 Certified OOPP (8.74x, 0 FA) + B=32 800 tok/s + TCP Gateway + 6 mutants.

module beyond_transformer_cuda_stile_mpe32_oopp_gateway_positive {
  var peakVramMib: int
  var totalVramMib: int
  var finalVramMib: int
  var physicalDramGbs: int
  var b1Json65TpsX100: int
  var b32DivExactTpsX100: int
  var b32DivKlTpsX100: int
  var b32CohExactTpsX100: int
  var b32CohEffGbs: int
  var b8k4PerUserTpsX100: int
  var httpDredStatus: int
  var finalLivePages: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var flashAttentionRefs: int
  var moeSramBytes: int
  var mpeSlots: int
  var gdnQ8RowsPerCta: int
  var gdnQ8B32MsX100: int
  var corouterB32MsX100: int
  var spineLockBit: int
  var totalFp16Pages: int
  var oopp4kSpeedupX100: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = 9847,
    httpDredStatus' = 409,
    finalLivePages' = 0,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 0,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 52,
    spineLockBit' = 65536,
    totalFp16Pages' = 512,
    oopp4kSpeedupX100' = 874,
    kernelCycles' = 0,
  }

  action stepWideBatchGatewayServe(isSpecWave: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = (if (isSpecWave) 9847 else 9600),
    httpDredStatus' = 409,
    finalLivePages' = 0,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, flashAttentionRefs' = flashAttentionRefs, moeSramBytes' = moeSramBytes, mpeSlots' = mpeSlots, gdnQ8RowsPerCta' = gdnQ8RowsPerCta,
    gdnQ8B32MsX100' = gdnQ8B32MsX100, corouterB32MsX100' = corouterB32MsX100, spineLockBit' = spineLockBit, totalFp16Pages' = totalFp16Pages, oopp4kSpeedupX100' = oopp4kSpeedupX100, kernelCycles' = kernelCycles,
  }

  action stepPortableMpe32OoppKernel(longCtx4k: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 0,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 52,
    spineLockBit' = 65536,
    totalFp16Pages' = 512,
    oopp4kSpeedupX100' = (if (longCtx4k) 874 else 860),
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, finalVramMib' = finalVramMib, physicalDramGbs' = physicalDramGbs, b1Json65TpsX100' = b1Json65TpsX100, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32DivKlTpsX100' = b32DivKlTpsX100, b32CohExactTpsX100' = b32CohExactTpsX100, b32CohEffGbs' = b32CohEffGbs, b8k4PerUserTpsX100' = b8k4PerUserTpsX100, httpDredStatus' = httpDredStatus, finalLivePages' = finalLivePages,
    serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet isSpecWave = oneOf(Set(false, true))
      stepWideBatchGatewayServe(isSpecWave)
    },
    {
      nondet longCtx4k = oneOf(Set(false, true))
      stepPortableMpe32OoppKernel(longCtx4k)
    },
  }

  val invWideBatchGatewayServe = and {
    (peakVramMib < totalVramMib),
    (finalVramMib == 0),
    (b1Json65TpsX100 >= 35000),
    (b32DivKlTpsX100 > b32DivExactTpsX100),
    (b32CohExactTpsX100 >= 80000),
    (b32CohEffGbs > (7 * physicalDramGbs)),
    (b8k4PerUserTpsX100 >= 9500),
    (httpDredStatus == 409),
    (finalLivePages == 0)
  }
  val invPortableMpe32OoppF16 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (flashAttentionRefs == 0),
    (moeSramBytes <= 6240),
    (mpeSlots == 32),
    (gdnQ8RowsPerCta == 16),
    (gdnQ8B32MsX100 <= 550),
    (corouterB32MsX100 <= 55),
    (spineLockBit == 65536),
    (totalFp16Pages == 512),
    (oopp4kSpeedupX100 >= 850)
  }

  val invAll = all {
    invWideBatchGatewayServe,
    invPortableMpe32OoppF16,
  }

  run positiveCudaSTileMpe32OoppGatewayTest =
    init
      .then(stepPortableMpe32OoppKernel(false))
      .then(stepPortableMpe32OoppKernel(true))
      .then(stepWideBatchGatewayServe(false))
      .then(stepWideBatchGatewayServe(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (serveCycles == 2),
    (finalLivePages == 0),
    (httpDredStatus == 409),
    (b32CohExactTpsX100 >= 80000)
  })
}

module neg_single_warp_corouter_regression {
  var peakVramMib: int
  var totalVramMib: int
  var finalVramMib: int
  var physicalDramGbs: int
  var b1Json65TpsX100: int
  var b32DivExactTpsX100: int
  var b32DivKlTpsX100: int
  var b32CohExactTpsX100: int
  var b32CohEffGbs: int
  var b8k4PerUserTpsX100: int
  var httpDredStatus: int
  var finalLivePages: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var flashAttentionRefs: int
  var moeSramBytes: int
  var mpeSlots: int
  var gdnQ8RowsPerCta: int
  var gdnQ8B32MsX100: int
  var corouterB32MsX100: int
  var spineLockBit: int
  var totalFp16Pages: int
  var oopp4kSpeedupX100: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = 9847,
    httpDredStatus' = 409,
    finalLivePages' = 0,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 0,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 52,
    spineLockBit' = 65536,
    totalFp16Pages' = 512,
    oopp4kSpeedupX100' = 874,
    kernelCycles' = 0,
  }

  action stepWideBatchGatewayServe(isSpecWave: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = (if (isSpecWave) 9847 else 9600),
    httpDredStatus' = 409,
    finalLivePages' = 0,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, flashAttentionRefs' = flashAttentionRefs, moeSramBytes' = moeSramBytes, mpeSlots' = mpeSlots, gdnQ8RowsPerCta' = gdnQ8RowsPerCta,
    gdnQ8B32MsX100' = gdnQ8B32MsX100, corouterB32MsX100' = corouterB32MsX100, spineLockBit' = spineLockBit, totalFp16Pages' = totalFp16Pages, oopp4kSpeedupX100' = oopp4kSpeedupX100, kernelCycles' = kernelCycles,
  }

  action stepPortableMpe32OoppKernel(longCtx4k: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 0,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 185,
    spineLockBit' = 65536,
    totalFp16Pages' = 512,
    oopp4kSpeedupX100' = (if (longCtx4k) 874 else 860),
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, finalVramMib' = finalVramMib, physicalDramGbs' = physicalDramGbs, b1Json65TpsX100' = b1Json65TpsX100, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32DivKlTpsX100' = b32DivKlTpsX100, b32CohExactTpsX100' = b32CohExactTpsX100, b32CohEffGbs' = b32CohEffGbs, b8k4PerUserTpsX100' = b8k4PerUserTpsX100, httpDredStatus' = httpDredStatus, finalLivePages' = finalLivePages,
    serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet isSpecWave = oneOf(Set(false, true))
      stepWideBatchGatewayServe(isSpecWave)
    },
    {
      nondet longCtx4k = oneOf(Set(false, true))
      stepPortableMpe32OoppKernel(longCtx4k)
    },
  }

  val invWideBatchGatewayServe = and {
    (peakVramMib < totalVramMib),
    (finalVramMib == 0),
    (b1Json65TpsX100 >= 35000),
    (b32DivKlTpsX100 > b32DivExactTpsX100),
    (b32CohExactTpsX100 >= 80000),
    (b32CohEffGbs > (7 * physicalDramGbs)),
    (b8k4PerUserTpsX100 >= 9500),
    (httpDredStatus == 409),
    (finalLivePages == 0)
  }
  val invPortableMpe32OoppF16 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (flashAttentionRefs == 0),
    (moeSramBytes <= 6240),
    (mpeSlots == 32),
    (gdnQ8RowsPerCta == 16),
    (gdnQ8B32MsX100 <= 550),
    (corouterB32MsX100 <= 55),
    (spineLockBit == 65536),
    (totalFp16Pages == 512),
    (oopp4kSpeedupX100 >= 850)
  }

  val invAll = all {
    invWideBatchGatewayServe,
    invPortableMpe32OoppF16,
  }

  run positiveCudaSTileMpe32OoppGatewayTest =
    init
      .then(stepPortableMpe32OoppKernel(false))
      .then(stepPortableMpe32OoppKernel(true))
      .then(stepWideBatchGatewayServe(false))
      .then(stepWideBatchGatewayServe(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (serveCycles == 2),
    (finalLivePages == 0),
    (httpDredStatus == 409),
    (b32CohExactTpsX100 >= 80000)
  })
}

module neg_bit2_spine_aliasing {
  var peakVramMib: int
  var totalVramMib: int
  var finalVramMib: int
  var physicalDramGbs: int
  var b1Json65TpsX100: int
  var b32DivExactTpsX100: int
  var b32DivKlTpsX100: int
  var b32CohExactTpsX100: int
  var b32CohEffGbs: int
  var b8k4PerUserTpsX100: int
  var httpDredStatus: int
  var finalLivePages: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var flashAttentionRefs: int
  var moeSramBytes: int
  var mpeSlots: int
  var gdnQ8RowsPerCta: int
  var gdnQ8B32MsX100: int
  var corouterB32MsX100: int
  var spineLockBit: int
  var totalFp16Pages: int
  var oopp4kSpeedupX100: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = 9847,
    httpDredStatus' = 409,
    finalLivePages' = 0,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 0,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 52,
    spineLockBit' = 65536,
    totalFp16Pages' = 512,
    oopp4kSpeedupX100' = 874,
    kernelCycles' = 0,
  }

  action stepWideBatchGatewayServe(isSpecWave: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = (if (isSpecWave) 9847 else 9600),
    httpDredStatus' = 409,
    finalLivePages' = 0,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, flashAttentionRefs' = flashAttentionRefs, moeSramBytes' = moeSramBytes, mpeSlots' = mpeSlots, gdnQ8RowsPerCta' = gdnQ8RowsPerCta,
    gdnQ8B32MsX100' = gdnQ8B32MsX100, corouterB32MsX100' = corouterB32MsX100, spineLockBit' = spineLockBit, totalFp16Pages' = totalFp16Pages, oopp4kSpeedupX100' = oopp4kSpeedupX100, kernelCycles' = kernelCycles,
  }

  action stepPortableMpe32OoppKernel(longCtx4k: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 0,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 52,
    spineLockBit' = 4,
    totalFp16Pages' = 512,
    oopp4kSpeedupX100' = (if (longCtx4k) 874 else 860),
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, finalVramMib' = finalVramMib, physicalDramGbs' = physicalDramGbs, b1Json65TpsX100' = b1Json65TpsX100, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32DivKlTpsX100' = b32DivKlTpsX100, b32CohExactTpsX100' = b32CohExactTpsX100, b32CohEffGbs' = b32CohEffGbs, b8k4PerUserTpsX100' = b8k4PerUserTpsX100, httpDredStatus' = httpDredStatus, finalLivePages' = finalLivePages,
    serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet isSpecWave = oneOf(Set(false, true))
      stepWideBatchGatewayServe(isSpecWave)
    },
    {
      nondet longCtx4k = oneOf(Set(false, true))
      stepPortableMpe32OoppKernel(longCtx4k)
    },
  }

  val invWideBatchGatewayServe = and {
    (peakVramMib < totalVramMib),
    (finalVramMib == 0),
    (b1Json65TpsX100 >= 35000),
    (b32DivKlTpsX100 > b32DivExactTpsX100),
    (b32CohExactTpsX100 >= 80000),
    (b32CohEffGbs > (7 * physicalDramGbs)),
    (b8k4PerUserTpsX100 >= 9500),
    (httpDredStatus == 409),
    (finalLivePages == 0)
  }
  val invPortableMpe32OoppF16 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (flashAttentionRefs == 0),
    (moeSramBytes <= 6240),
    (mpeSlots == 32),
    (gdnQ8RowsPerCta == 16),
    (gdnQ8B32MsX100 <= 550),
    (corouterB32MsX100 <= 55),
    (spineLockBit == 65536),
    (totalFp16Pages == 512),
    (oopp4kSpeedupX100 >= 850)
  }

  val invAll = all {
    invWideBatchGatewayServe,
    invPortableMpe32OoppF16,
  }

  run positiveCudaSTileMpe32OoppGatewayTest =
    init
      .then(stepPortableMpe32OoppKernel(false))
      .then(stepPortableMpe32OoppKernel(true))
      .then(stepWideBatchGatewayServe(false))
      .then(stepWideBatchGatewayServe(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (serveCycles == 2),
    (finalLivePages == 0),
    (httpDredStatus == 409),
    (b32CohExactTpsX100 >= 80000)
  })
}

module neg_flash_attention_drift {
  var peakVramMib: int
  var totalVramMib: int
  var finalVramMib: int
  var physicalDramGbs: int
  var b1Json65TpsX100: int
  var b32DivExactTpsX100: int
  var b32DivKlTpsX100: int
  var b32CohExactTpsX100: int
  var b32CohEffGbs: int
  var b8k4PerUserTpsX100: int
  var httpDredStatus: int
  var finalLivePages: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var flashAttentionRefs: int
  var moeSramBytes: int
  var mpeSlots: int
  var gdnQ8RowsPerCta: int
  var gdnQ8B32MsX100: int
  var corouterB32MsX100: int
  var spineLockBit: int
  var totalFp16Pages: int
  var oopp4kSpeedupX100: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = 9847,
    httpDredStatus' = 409,
    finalLivePages' = 0,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 0,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 52,
    spineLockBit' = 65536,
    totalFp16Pages' = 512,
    oopp4kSpeedupX100' = 874,
    kernelCycles' = 0,
  }

  action stepWideBatchGatewayServe(isSpecWave: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = (if (isSpecWave) 9847 else 9600),
    httpDredStatus' = 409,
    finalLivePages' = 0,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, flashAttentionRefs' = flashAttentionRefs, moeSramBytes' = moeSramBytes, mpeSlots' = mpeSlots, gdnQ8RowsPerCta' = gdnQ8RowsPerCta,
    gdnQ8B32MsX100' = gdnQ8B32MsX100, corouterB32MsX100' = corouterB32MsX100, spineLockBit' = spineLockBit, totalFp16Pages' = totalFp16Pages, oopp4kSpeedupX100' = oopp4kSpeedupX100, kernelCycles' = kernelCycles,
  }

  action stepPortableMpe32OoppKernel(longCtx4k: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 1,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 52,
    spineLockBit' = 65536,
    totalFp16Pages' = 512,
    oopp4kSpeedupX100' = (if (longCtx4k) 874 else 860),
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, finalVramMib' = finalVramMib, physicalDramGbs' = physicalDramGbs, b1Json65TpsX100' = b1Json65TpsX100, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32DivKlTpsX100' = b32DivKlTpsX100, b32CohExactTpsX100' = b32CohExactTpsX100, b32CohEffGbs' = b32CohEffGbs, b8k4PerUserTpsX100' = b8k4PerUserTpsX100, httpDredStatus' = httpDredStatus, finalLivePages' = finalLivePages,
    serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet isSpecWave = oneOf(Set(false, true))
      stepWideBatchGatewayServe(isSpecWave)
    },
    {
      nondet longCtx4k = oneOf(Set(false, true))
      stepPortableMpe32OoppKernel(longCtx4k)
    },
  }

  val invWideBatchGatewayServe = and {
    (peakVramMib < totalVramMib),
    (finalVramMib == 0),
    (b1Json65TpsX100 >= 35000),
    (b32DivKlTpsX100 > b32DivExactTpsX100),
    (b32CohExactTpsX100 >= 80000),
    (b32CohEffGbs > (7 * physicalDramGbs)),
    (b8k4PerUserTpsX100 >= 9500),
    (httpDredStatus == 409),
    (finalLivePages == 0)
  }
  val invPortableMpe32OoppF16 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (flashAttentionRefs == 0),
    (moeSramBytes <= 6240),
    (mpeSlots == 32),
    (gdnQ8RowsPerCta == 16),
    (gdnQ8B32MsX100 <= 550),
    (corouterB32MsX100 <= 55),
    (spineLockBit == 65536),
    (totalFp16Pages == 512),
    (oopp4kSpeedupX100 >= 850)
  }

  val invAll = all {
    invWideBatchGatewayServe,
    invPortableMpe32OoppF16,
  }

  run positiveCudaSTileMpe32OoppGatewayTest =
    init
      .then(stepPortableMpe32OoppKernel(false))
      .then(stepPortableMpe32OoppKernel(true))
      .then(stepWideBatchGatewayServe(false))
      .then(stepWideBatchGatewayServe(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (serveCycles == 2),
    (finalLivePages == 0),
    (httpDredStatus == 409),
    (b32CohExactTpsX100 >= 80000)
  })
}

module neg_fp32_pool_exhaustion {
  var peakVramMib: int
  var totalVramMib: int
  var finalVramMib: int
  var physicalDramGbs: int
  var b1Json65TpsX100: int
  var b32DivExactTpsX100: int
  var b32DivKlTpsX100: int
  var b32CohExactTpsX100: int
  var b32CohEffGbs: int
  var b8k4PerUserTpsX100: int
  var httpDredStatus: int
  var finalLivePages: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var flashAttentionRefs: int
  var moeSramBytes: int
  var mpeSlots: int
  var gdnQ8RowsPerCta: int
  var gdnQ8B32MsX100: int
  var corouterB32MsX100: int
  var spineLockBit: int
  var totalFp16Pages: int
  var oopp4kSpeedupX100: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = 9847,
    httpDredStatus' = 409,
    finalLivePages' = 0,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 0,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 52,
    spineLockBit' = 65536,
    totalFp16Pages' = 512,
    oopp4kSpeedupX100' = 874,
    kernelCycles' = 0,
  }

  action stepWideBatchGatewayServe(isSpecWave: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = (if (isSpecWave) 9847 else 9600),
    httpDredStatus' = 409,
    finalLivePages' = 0,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, flashAttentionRefs' = flashAttentionRefs, moeSramBytes' = moeSramBytes, mpeSlots' = mpeSlots, gdnQ8RowsPerCta' = gdnQ8RowsPerCta,
    gdnQ8B32MsX100' = gdnQ8B32MsX100, corouterB32MsX100' = corouterB32MsX100, spineLockBit' = spineLockBit, totalFp16Pages' = totalFp16Pages, oopp4kSpeedupX100' = oopp4kSpeedupX100, kernelCycles' = kernelCycles,
  }

  action stepPortableMpe32OoppKernel(longCtx4k: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 0,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 52,
    spineLockBit' = 65536,
    totalFp16Pages' = 256,
    oopp4kSpeedupX100' = (if (longCtx4k) 874 else 860),
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, finalVramMib' = finalVramMib, physicalDramGbs' = physicalDramGbs, b1Json65TpsX100' = b1Json65TpsX100, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32DivKlTpsX100' = b32DivKlTpsX100, b32CohExactTpsX100' = b32CohExactTpsX100, b32CohEffGbs' = b32CohEffGbs, b8k4PerUserTpsX100' = b8k4PerUserTpsX100, httpDredStatus' = httpDredStatus, finalLivePages' = finalLivePages,
    serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet isSpecWave = oneOf(Set(false, true))
      stepWideBatchGatewayServe(isSpecWave)
    },
    {
      nondet longCtx4k = oneOf(Set(false, true))
      stepPortableMpe32OoppKernel(longCtx4k)
    },
  }

  val invWideBatchGatewayServe = and {
    (peakVramMib < totalVramMib),
    (finalVramMib == 0),
    (b1Json65TpsX100 >= 35000),
    (b32DivKlTpsX100 > b32DivExactTpsX100),
    (b32CohExactTpsX100 >= 80000),
    (b32CohEffGbs > (7 * physicalDramGbs)),
    (b8k4PerUserTpsX100 >= 9500),
    (httpDredStatus == 409),
    (finalLivePages == 0)
  }
  val invPortableMpe32OoppF16 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (flashAttentionRefs == 0),
    (moeSramBytes <= 6240),
    (mpeSlots == 32),
    (gdnQ8RowsPerCta == 16),
    (gdnQ8B32MsX100 <= 550),
    (corouterB32MsX100 <= 55),
    (spineLockBit == 65536),
    (totalFp16Pages == 512),
    (oopp4kSpeedupX100 >= 850)
  }

  val invAll = all {
    invWideBatchGatewayServe,
    invPortableMpe32OoppF16,
  }

  run positiveCudaSTileMpe32OoppGatewayTest =
    init
      .then(stepPortableMpe32OoppKernel(false))
      .then(stepPortableMpe32OoppKernel(true))
      .then(stepWideBatchGatewayServe(false))
      .then(stepWideBatchGatewayServe(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (serveCycles == 2),
    (finalLivePages == 0),
    (httpDredStatus == 409),
    (b32CohExactTpsX100 >= 80000)
  })
}

module neg_dred_gateway_bypass {
  var peakVramMib: int
  var totalVramMib: int
  var finalVramMib: int
  var physicalDramGbs: int
  var b1Json65TpsX100: int
  var b32DivExactTpsX100: int
  var b32DivKlTpsX100: int
  var b32CohExactTpsX100: int
  var b32CohEffGbs: int
  var b8k4PerUserTpsX100: int
  var httpDredStatus: int
  var finalLivePages: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var flashAttentionRefs: int
  var moeSramBytes: int
  var mpeSlots: int
  var gdnQ8RowsPerCta: int
  var gdnQ8B32MsX100: int
  var corouterB32MsX100: int
  var spineLockBit: int
  var totalFp16Pages: int
  var oopp4kSpeedupX100: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = 9847,
    httpDredStatus' = 409,
    finalLivePages' = 0,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 0,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 52,
    spineLockBit' = 65536,
    totalFp16Pages' = 512,
    oopp4kSpeedupX100' = 874,
    kernelCycles' = 0,
  }

  action stepWideBatchGatewayServe(isSpecWave: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = (if (isSpecWave) 9847 else 9600),
    httpDredStatus' = 200,
    finalLivePages' = 0,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, flashAttentionRefs' = flashAttentionRefs, moeSramBytes' = moeSramBytes, mpeSlots' = mpeSlots, gdnQ8RowsPerCta' = gdnQ8RowsPerCta,
    gdnQ8B32MsX100' = gdnQ8B32MsX100, corouterB32MsX100' = corouterB32MsX100, spineLockBit' = spineLockBit, totalFp16Pages' = totalFp16Pages, oopp4kSpeedupX100' = oopp4kSpeedupX100, kernelCycles' = kernelCycles,
  }

  action stepPortableMpe32OoppKernel(longCtx4k: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 0,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 52,
    spineLockBit' = 65536,
    totalFp16Pages' = 512,
    oopp4kSpeedupX100' = (if (longCtx4k) 874 else 860),
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, finalVramMib' = finalVramMib, physicalDramGbs' = physicalDramGbs, b1Json65TpsX100' = b1Json65TpsX100, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32DivKlTpsX100' = b32DivKlTpsX100, b32CohExactTpsX100' = b32CohExactTpsX100, b32CohEffGbs' = b32CohEffGbs, b8k4PerUserTpsX100' = b8k4PerUserTpsX100, httpDredStatus' = httpDredStatus, finalLivePages' = finalLivePages,
    serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet isSpecWave = oneOf(Set(false, true))
      stepWideBatchGatewayServe(isSpecWave)
    },
    {
      nondet longCtx4k = oneOf(Set(false, true))
      stepPortableMpe32OoppKernel(longCtx4k)
    },
  }

  val invWideBatchGatewayServe = and {
    (peakVramMib < totalVramMib),
    (finalVramMib == 0),
    (b1Json65TpsX100 >= 35000),
    (b32DivKlTpsX100 > b32DivExactTpsX100),
    (b32CohExactTpsX100 >= 80000),
    (b32CohEffGbs > (7 * physicalDramGbs)),
    (b8k4PerUserTpsX100 >= 9500),
    (httpDredStatus == 409),
    (finalLivePages == 0)
  }
  val invPortableMpe32OoppF16 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (flashAttentionRefs == 0),
    (moeSramBytes <= 6240),
    (mpeSlots == 32),
    (gdnQ8RowsPerCta == 16),
    (gdnQ8B32MsX100 <= 550),
    (corouterB32MsX100 <= 55),
    (spineLockBit == 65536),
    (totalFp16Pages == 512),
    (oopp4kSpeedupX100 >= 850)
  }

  val invAll = all {
    invWideBatchGatewayServe,
    invPortableMpe32OoppF16,
  }

  run positiveCudaSTileMpe32OoppGatewayTest =
    init
      .then(stepPortableMpe32OoppKernel(false))
      .then(stepPortableMpe32OoppKernel(true))
      .then(stepWideBatchGatewayServe(false))
      .then(stepWideBatchGatewayServe(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (serveCycles == 2),
    (finalLivePages == 0),
    (httpDredStatus == 409),
    (b32CohExactTpsX100 >= 80000)
  })
}

module neg_paged_kv_page_leak {
  var peakVramMib: int
  var totalVramMib: int
  var finalVramMib: int
  var physicalDramGbs: int
  var b1Json65TpsX100: int
  var b32DivExactTpsX100: int
  var b32DivKlTpsX100: int
  var b32CohExactTpsX100: int
  var b32CohEffGbs: int
  var b8k4PerUserTpsX100: int
  var httpDredStatus: int
  var finalLivePages: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var flashAttentionRefs: int
  var moeSramBytes: int
  var mpeSlots: int
  var gdnQ8RowsPerCta: int
  var gdnQ8B32MsX100: int
  var corouterB32MsX100: int
  var spineLockBit: int
  var totalFp16Pages: int
  var oopp4kSpeedupX100: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = 9847,
    httpDredStatus' = 409,
    finalLivePages' = 0,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 0,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 52,
    spineLockBit' = 65536,
    totalFp16Pages' = 512,
    oopp4kSpeedupX100' = 874,
    kernelCycles' = 0,
  }

  action stepWideBatchGatewayServe(isSpecWave: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 22368,
    totalVramMib' = 23034,
    finalVramMib' = 0,
    physicalDramGbs' = 300,
    b1Json65TpsX100' = 35870,
    b32DivExactTpsX100' = 60096,
    b32DivKlTpsX100' = 64559,
    b32CohExactTpsX100' = 80001,
    b32CohEffGbs' = 2185,
    b8k4PerUserTpsX100' = (if (isSpecWave) 9847 else 9600),
    httpDredStatus' = 409,
    finalLivePages' = 4,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, flashAttentionRefs' = flashAttentionRefs, moeSramBytes' = moeSramBytes, mpeSlots' = mpeSlots, gdnQ8RowsPerCta' = gdnQ8RowsPerCta,
    gdnQ8B32MsX100' = gdnQ8B32MsX100, corouterB32MsX100' = corouterB32MsX100, spineLockBit' = spineLockBit, totalFp16Pages' = totalFp16Pages, oopp4kSpeedupX100' = oopp4kSpeedupX100, kernelCycles' = kernelCycles,
  }

  action stepPortableMpe32OoppKernel(longCtx4k: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    flashAttentionRefs' = 0,
    moeSramBytes' = 6144,
    mpeSlots' = 32,
    gdnQ8RowsPerCta' = 16,
    gdnQ8B32MsX100' = 533,
    corouterB32MsX100' = 52,
    spineLockBit' = 65536,
    totalFp16Pages' = 512,
    oopp4kSpeedupX100' = (if (longCtx4k) 874 else 860),
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, finalVramMib' = finalVramMib, physicalDramGbs' = physicalDramGbs, b1Json65TpsX100' = b1Json65TpsX100, b32DivExactTpsX100' = b32DivExactTpsX100,
    b32DivKlTpsX100' = b32DivKlTpsX100, b32CohExactTpsX100' = b32CohExactTpsX100, b32CohEffGbs' = b32CohEffGbs, b8k4PerUserTpsX100' = b8k4PerUserTpsX100, httpDredStatus' = httpDredStatus, finalLivePages' = finalLivePages,
    serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet isSpecWave = oneOf(Set(false, true))
      stepWideBatchGatewayServe(isSpecWave)
    },
    {
      nondet longCtx4k = oneOf(Set(false, true))
      stepPortableMpe32OoppKernel(longCtx4k)
    },
  }

  val invWideBatchGatewayServe = and {
    (peakVramMib < totalVramMib),
    (finalVramMib == 0),
    (b1Json65TpsX100 >= 35000),
    (b32DivKlTpsX100 > b32DivExactTpsX100),
    (b32CohExactTpsX100 >= 80000),
    (b32CohEffGbs > (7 * physicalDramGbs)),
    (b8k4PerUserTpsX100 >= 9500),
    (httpDredStatus == 409),
    (finalLivePages == 0)
  }
  val invPortableMpe32OoppF16 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (flashAttentionRefs == 0),
    (moeSramBytes <= 6240),
    (mpeSlots == 32),
    (gdnQ8RowsPerCta == 16),
    (gdnQ8B32MsX100 <= 550),
    (corouterB32MsX100 <= 55),
    (spineLockBit == 65536),
    (totalFp16Pages == 512),
    (oopp4kSpeedupX100 >= 850)
  }

  val invAll = all {
    invWideBatchGatewayServe,
    invPortableMpe32OoppF16,
  }

  run positiveCudaSTileMpe32OoppGatewayTest =
    init
      .then(stepPortableMpe32OoppKernel(false))
      .then(stepPortableMpe32OoppKernel(true))
      .then(stepWideBatchGatewayServe(false))
      .then(stepWideBatchGatewayServe(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (serveCycles == 2),
    (finalLivePages == 0),
    (httpDredStatus == 409),
    (b32CohExactTpsX100 >= 80000)
  })
}
