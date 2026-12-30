// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaSTileTcMoeQ6kSpec.lean`.
// Portable `s-tile-lang` `mpe=24` MoE + `Q6_K` TC LM-Head (`3.47x`) + Single-Stream `B=1` (`290.97 tok/s`)
// + Multi-Stream `B=24` (`5.20x`–`6.11x` wall) & `EMMU` FP16-GDN `B x K = 24` (`580.39 tok/s`) + 6 mutants.

module beyond_transformer_cuda_stile_tc_moe_q6k_spec_positive {
  var peakVramMib: int
  var totalVramMib: int
  var physicalDramGbs: int
  var b1Turn2TpsX100: int
  var b1ReplayFallbacks: int
  var b24DivKlEffGbs: int
  var b24CohExactEffGbs: int
  var bxkRingSlotsUsed: int
  var bxkRingCapacity: int
  var bxkStructTpsX100: int
  var bxkReplayFallbacks: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var lmheadTcMsX100: int
  var lmheadVce2MsX100: int
  var logitsDramWriteBytes: int
  var q6kParityHits: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 0,
    b24DivKlEffGbs' = 1559,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 24,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = 56494,
    bxkReplayFallbacks' = 0,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    sramMaxBytes' = 6240,
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = 426,
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 0,
    q6kParityHits' = 24,
    kernelCycles' = 0,
  }

  action stepSingleAndMultiStreamWave(isB8K3: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 0,
    b24DivKlEffGbs' = 1559,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 24,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = (if (isB8K3) 58039 else 56494),
    bxkReplayFallbacks' = 0,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes, lmheadTcMsX100' = lmheadTcMsX100,
    lmheadVce2MsX100' = lmheadVce2MsX100, logitsDramWriteBytes' = logitsDramWriteBytes, q6kParityHits' = q6kParityHits, kernelCycles' = kernelCycles,
  }

  action stepPortableTcMoeQ6k(wideM: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    sramMaxBytes' = (if (wideM) 6240 else 6144),
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = (if (wideM) 426 else 418),
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 0,
    q6kParityHits' = 24,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, physicalDramGbs' = physicalDramGbs, b1Turn2TpsX100' = b1Turn2TpsX100, b1ReplayFallbacks' = b1ReplayFallbacks, b24DivKlEffGbs' = b24DivKlEffGbs,
    b24CohExactEffGbs' = b24CohExactEffGbs, bxkRingSlotsUsed' = bxkRingSlotsUsed, bxkRingCapacity' = bxkRingCapacity, bxkStructTpsX100' = bxkStructTpsX100, bxkReplayFallbacks' = bxkReplayFallbacks, decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isB8K3 = oneOf(Set(false, true))
      stepSingleAndMultiStreamWave(isB8K3)
    },
    {
      nondet wideM = oneOf(Set(false, true))
      stepPortableTcMoeQ6k(wideM)
    },
  }

  val invSingleAndMultiStreamDecode = and {
    (peakVramMib < totalVramMib),
    (b1Turn2TpsX100 >= 26000),
    (b1ReplayFallbacks == 0),
    (b24DivKlEffGbs > (5 * physicalDramGbs)),
    (b24CohExactEffGbs > (6 * physicalDramGbs)),
    (bxkRingSlotsUsed <= bxkRingCapacity),
    (bxkStructTpsX100 >= 55000),
    (bxkReplayFallbacks == 0)
  }
  val invPortableTcMoeAndQ6kLmHead = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    ((3 * lmheadTcMsX100) < lmheadVce2MsX100),
    (logitsDramWriteBytes == 0),
    (q6kParityHits == 24)
  }

  val invAll = all {
    invSingleAndMultiStreamDecode,
    invPortableTcMoeAndQ6kLmHead,
  }

  run positiveCudaSTileTcMoeQ6kSpecTest =
    init
      .then(stepPortableTcMoeQ6k(false))
      .then(stepPortableTcMoeQ6k(true))
      .then(stepSingleAndMultiStreamWave(false))
      .then(stepSingleAndMultiStreamWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (logitsDramWriteBytes == 0),
    (b1Turn2TpsX100 >= 26000),
    (bxkStructTpsX100 >= 55000)
  })
}

module neg_new_legacy_ast_escape {
  var peakVramMib: int
  var totalVramMib: int
  var physicalDramGbs: int
  var b1Turn2TpsX100: int
  var b1ReplayFallbacks: int
  var b24DivKlEffGbs: int
  var b24CohExactEffGbs: int
  var bxkRingSlotsUsed: int
  var bxkRingCapacity: int
  var bxkStructTpsX100: int
  var bxkReplayFallbacks: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var lmheadTcMsX100: int
  var lmheadVce2MsX100: int
  var logitsDramWriteBytes: int
  var q6kParityHits: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 0,
    b24DivKlEffGbs' = 1559,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 24,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = 56494,
    bxkReplayFallbacks' = 0,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    sramMaxBytes' = 6240,
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = 426,
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 0,
    q6kParityHits' = 24,
    kernelCycles' = 0,
  }

  action stepSingleAndMultiStreamWave(isB8K3: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 0,
    b24DivKlEffGbs' = 1559,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 24,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = (if (isB8K3) 58039 else 56494),
    bxkReplayFallbacks' = 0,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes, lmheadTcMsX100' = lmheadTcMsX100,
    lmheadVce2MsX100' = lmheadVce2MsX100, logitsDramWriteBytes' = logitsDramWriteBytes, q6kParityHits' = q6kParityHits, kernelCycles' = kernelCycles,
  }

  action stepPortableTcMoeQ6k(wideM: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 18,
    portableVendorTokens' = 0,
    sramMaxBytes' = (if (wideM) 6240 else 6144),
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = (if (wideM) 426 else 418),
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 0,
    q6kParityHits' = 24,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, physicalDramGbs' = physicalDramGbs, b1Turn2TpsX100' = b1Turn2TpsX100, b1ReplayFallbacks' = b1ReplayFallbacks, b24DivKlEffGbs' = b24DivKlEffGbs,
    b24CohExactEffGbs' = b24CohExactEffGbs, bxkRingSlotsUsed' = bxkRingSlotsUsed, bxkRingCapacity' = bxkRingCapacity, bxkStructTpsX100' = bxkStructTpsX100, bxkReplayFallbacks' = bxkReplayFallbacks, decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isB8K3 = oneOf(Set(false, true))
      stepSingleAndMultiStreamWave(isB8K3)
    },
    {
      nondet wideM = oneOf(Set(false, true))
      stepPortableTcMoeQ6k(wideM)
    },
  }

  val invSingleAndMultiStreamDecode = and {
    (peakVramMib < totalVramMib),
    (b1Turn2TpsX100 >= 26000),
    (b1ReplayFallbacks == 0),
    (b24DivKlEffGbs > (5 * physicalDramGbs)),
    (b24CohExactEffGbs > (6 * physicalDramGbs)),
    (bxkRingSlotsUsed <= bxkRingCapacity),
    (bxkStructTpsX100 >= 55000),
    (bxkReplayFallbacks == 0)
  }
  val invPortableTcMoeAndQ6kLmHead = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    ((3 * lmheadTcMsX100) < lmheadVce2MsX100),
    (logitsDramWriteBytes == 0),
    (q6kParityHits == 24)
  }

  val invAll = all {
    invSingleAndMultiStreamDecode,
    invPortableTcMoeAndQ6kLmHead,
  }

  run positiveCudaSTileTcMoeQ6kSpecTest =
    init
      .then(stepPortableTcMoeQ6k(false))
      .then(stepPortableTcMoeQ6k(true))
      .then(stepSingleAndMultiStreamWave(false))
      .then(stepSingleAndMultiStreamWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (logitsDramWriteBytes == 0),
    (b1Turn2TpsX100 >= 26000),
    (bxkStructTpsX100 >= 55000)
  })
}

module neg_logits_dram_spill {
  var peakVramMib: int
  var totalVramMib: int
  var physicalDramGbs: int
  var b1Turn2TpsX100: int
  var b1ReplayFallbacks: int
  var b24DivKlEffGbs: int
  var b24CohExactEffGbs: int
  var bxkRingSlotsUsed: int
  var bxkRingCapacity: int
  var bxkStructTpsX100: int
  var bxkReplayFallbacks: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var lmheadTcMsX100: int
  var lmheadVce2MsX100: int
  var logitsDramWriteBytes: int
  var q6kParityHits: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 0,
    b24DivKlEffGbs' = 1559,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 24,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = 56494,
    bxkReplayFallbacks' = 0,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    sramMaxBytes' = 6240,
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = 426,
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 0,
    q6kParityHits' = 24,
    kernelCycles' = 0,
  }

  action stepSingleAndMultiStreamWave(isB8K3: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 0,
    b24DivKlEffGbs' = 1559,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 24,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = (if (isB8K3) 58039 else 56494),
    bxkReplayFallbacks' = 0,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes, lmheadTcMsX100' = lmheadTcMsX100,
    lmheadVce2MsX100' = lmheadVce2MsX100, logitsDramWriteBytes' = logitsDramWriteBytes, q6kParityHits' = q6kParityHits, kernelCycles' = kernelCycles,
  }

  action stepPortableTcMoeQ6k(wideM: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    sramMaxBytes' = (if (wideM) 6240 else 6144),
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = (if (wideM) 426 else 418),
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 23838720,
    q6kParityHits' = 24,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, physicalDramGbs' = physicalDramGbs, b1Turn2TpsX100' = b1Turn2TpsX100, b1ReplayFallbacks' = b1ReplayFallbacks, b24DivKlEffGbs' = b24DivKlEffGbs,
    b24CohExactEffGbs' = b24CohExactEffGbs, bxkRingSlotsUsed' = bxkRingSlotsUsed, bxkRingCapacity' = bxkRingCapacity, bxkStructTpsX100' = bxkStructTpsX100, bxkReplayFallbacks' = bxkReplayFallbacks, decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isB8K3 = oneOf(Set(false, true))
      stepSingleAndMultiStreamWave(isB8K3)
    },
    {
      nondet wideM = oneOf(Set(false, true))
      stepPortableTcMoeQ6k(wideM)
    },
  }

  val invSingleAndMultiStreamDecode = and {
    (peakVramMib < totalVramMib),
    (b1Turn2TpsX100 >= 26000),
    (b1ReplayFallbacks == 0),
    (b24DivKlEffGbs > (5 * physicalDramGbs)),
    (b24CohExactEffGbs > (6 * physicalDramGbs)),
    (bxkRingSlotsUsed <= bxkRingCapacity),
    (bxkStructTpsX100 >= 55000),
    (bxkReplayFallbacks == 0)
  }
  val invPortableTcMoeAndQ6kLmHead = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    ((3 * lmheadTcMsX100) < lmheadVce2MsX100),
    (logitsDramWriteBytes == 0),
    (q6kParityHits == 24)
  }

  val invAll = all {
    invSingleAndMultiStreamDecode,
    invPortableTcMoeAndQ6kLmHead,
  }

  run positiveCudaSTileTcMoeQ6kSpecTest =
    init
      .then(stepPortableTcMoeQ6k(false))
      .then(stepPortableTcMoeQ6k(true))
      .then(stepSingleAndMultiStreamWave(false))
      .then(stepSingleAndMultiStreamWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (logitsDramWriteBytes == 0),
    (b1Turn2TpsX100 >= 26000),
    (bxkStructTpsX100 >= 55000)
  })
}

module neg_q6k_parity_drop {
  var peakVramMib: int
  var totalVramMib: int
  var physicalDramGbs: int
  var b1Turn2TpsX100: int
  var b1ReplayFallbacks: int
  var b24DivKlEffGbs: int
  var b24CohExactEffGbs: int
  var bxkRingSlotsUsed: int
  var bxkRingCapacity: int
  var bxkStructTpsX100: int
  var bxkReplayFallbacks: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var lmheadTcMsX100: int
  var lmheadVce2MsX100: int
  var logitsDramWriteBytes: int
  var q6kParityHits: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 0,
    b24DivKlEffGbs' = 1559,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 24,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = 56494,
    bxkReplayFallbacks' = 0,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    sramMaxBytes' = 6240,
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = 426,
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 0,
    q6kParityHits' = 24,
    kernelCycles' = 0,
  }

  action stepSingleAndMultiStreamWave(isB8K3: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 0,
    b24DivKlEffGbs' = 1559,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 24,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = (if (isB8K3) 58039 else 56494),
    bxkReplayFallbacks' = 0,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes, lmheadTcMsX100' = lmheadTcMsX100,
    lmheadVce2MsX100' = lmheadVce2MsX100, logitsDramWriteBytes' = logitsDramWriteBytes, q6kParityHits' = q6kParityHits, kernelCycles' = kernelCycles,
  }

  action stepPortableTcMoeQ6k(wideM: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    sramMaxBytes' = (if (wideM) 6240 else 6144),
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = (if (wideM) 426 else 418),
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 0,
    q6kParityHits' = 22,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, physicalDramGbs' = physicalDramGbs, b1Turn2TpsX100' = b1Turn2TpsX100, b1ReplayFallbacks' = b1ReplayFallbacks, b24DivKlEffGbs' = b24DivKlEffGbs,
    b24CohExactEffGbs' = b24CohExactEffGbs, bxkRingSlotsUsed' = bxkRingSlotsUsed, bxkRingCapacity' = bxkRingCapacity, bxkStructTpsX100' = bxkStructTpsX100, bxkReplayFallbacks' = bxkReplayFallbacks, decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isB8K3 = oneOf(Set(false, true))
      stepSingleAndMultiStreamWave(isB8K3)
    },
    {
      nondet wideM = oneOf(Set(false, true))
      stepPortableTcMoeQ6k(wideM)
    },
  }

  val invSingleAndMultiStreamDecode = and {
    (peakVramMib < totalVramMib),
    (b1Turn2TpsX100 >= 26000),
    (b1ReplayFallbacks == 0),
    (b24DivKlEffGbs > (5 * physicalDramGbs)),
    (b24CohExactEffGbs > (6 * physicalDramGbs)),
    (bxkRingSlotsUsed <= bxkRingCapacity),
    (bxkStructTpsX100 >= 55000),
    (bxkReplayFallbacks == 0)
  }
  val invPortableTcMoeAndQ6kLmHead = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    ((3 * lmheadTcMsX100) < lmheadVce2MsX100),
    (logitsDramWriteBytes == 0),
    (q6kParityHits == 24)
  }

  val invAll = all {
    invSingleAndMultiStreamDecode,
    invPortableTcMoeAndQ6kLmHead,
  }

  run positiveCudaSTileTcMoeQ6kSpecTest =
    init
      .then(stepPortableTcMoeQ6k(false))
      .then(stepPortableTcMoeQ6k(true))
      .then(stepSingleAndMultiStreamWave(false))
      .then(stepSingleAndMultiStreamWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (logitsDramWriteBytes == 0),
    (b1Turn2TpsX100 >= 26000),
    (bxkStructTpsX100 >= 55000)
  })
}

module neg_b1_replay_regression {
  var peakVramMib: int
  var totalVramMib: int
  var physicalDramGbs: int
  var b1Turn2TpsX100: int
  var b1ReplayFallbacks: int
  var b24DivKlEffGbs: int
  var b24CohExactEffGbs: int
  var bxkRingSlotsUsed: int
  var bxkRingCapacity: int
  var bxkStructTpsX100: int
  var bxkReplayFallbacks: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var lmheadTcMsX100: int
  var lmheadVce2MsX100: int
  var logitsDramWriteBytes: int
  var q6kParityHits: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 0,
    b24DivKlEffGbs' = 1559,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 24,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = 56494,
    bxkReplayFallbacks' = 0,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    sramMaxBytes' = 6240,
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = 426,
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 0,
    q6kParityHits' = 24,
    kernelCycles' = 0,
  }

  action stepSingleAndMultiStreamWave(isB8K3: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 2,
    b24DivKlEffGbs' = 1559,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 24,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = (if (isB8K3) 58039 else 56494),
    bxkReplayFallbacks' = 0,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes, lmheadTcMsX100' = lmheadTcMsX100,
    lmheadVce2MsX100' = lmheadVce2MsX100, logitsDramWriteBytes' = logitsDramWriteBytes, q6kParityHits' = q6kParityHits, kernelCycles' = kernelCycles,
  }

  action stepPortableTcMoeQ6k(wideM: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    sramMaxBytes' = (if (wideM) 6240 else 6144),
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = (if (wideM) 426 else 418),
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 0,
    q6kParityHits' = 24,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, physicalDramGbs' = physicalDramGbs, b1Turn2TpsX100' = b1Turn2TpsX100, b1ReplayFallbacks' = b1ReplayFallbacks, b24DivKlEffGbs' = b24DivKlEffGbs,
    b24CohExactEffGbs' = b24CohExactEffGbs, bxkRingSlotsUsed' = bxkRingSlotsUsed, bxkRingCapacity' = bxkRingCapacity, bxkStructTpsX100' = bxkStructTpsX100, bxkReplayFallbacks' = bxkReplayFallbacks, decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isB8K3 = oneOf(Set(false, true))
      stepSingleAndMultiStreamWave(isB8K3)
    },
    {
      nondet wideM = oneOf(Set(false, true))
      stepPortableTcMoeQ6k(wideM)
    },
  }

  val invSingleAndMultiStreamDecode = and {
    (peakVramMib < totalVramMib),
    (b1Turn2TpsX100 >= 26000),
    (b1ReplayFallbacks == 0),
    (b24DivKlEffGbs > (5 * physicalDramGbs)),
    (b24CohExactEffGbs > (6 * physicalDramGbs)),
    (bxkRingSlotsUsed <= bxkRingCapacity),
    (bxkStructTpsX100 >= 55000),
    (bxkReplayFallbacks == 0)
  }
  val invPortableTcMoeAndQ6kLmHead = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    ((3 * lmheadTcMsX100) < lmheadVce2MsX100),
    (logitsDramWriteBytes == 0),
    (q6kParityHits == 24)
  }

  val invAll = all {
    invSingleAndMultiStreamDecode,
    invPortableTcMoeAndQ6kLmHead,
  }

  run positiveCudaSTileTcMoeQ6kSpecTest =
    init
      .then(stepPortableTcMoeQ6k(false))
      .then(stepPortableTcMoeQ6k(true))
      .then(stepSingleAndMultiStreamWave(false))
      .then(stepSingleAndMultiStreamWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (logitsDramWriteBytes == 0),
    (b1Turn2TpsX100 >= 26000),
    (bxkStructTpsX100 >= 55000)
  })
}

module neg_bxk_ring_overflow {
  var peakVramMib: int
  var totalVramMib: int
  var physicalDramGbs: int
  var b1Turn2TpsX100: int
  var b1ReplayFallbacks: int
  var b24DivKlEffGbs: int
  var b24CohExactEffGbs: int
  var bxkRingSlotsUsed: int
  var bxkRingCapacity: int
  var bxkStructTpsX100: int
  var bxkReplayFallbacks: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var lmheadTcMsX100: int
  var lmheadVce2MsX100: int
  var logitsDramWriteBytes: int
  var q6kParityHits: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 0,
    b24DivKlEffGbs' = 1559,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 24,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = 56494,
    bxkReplayFallbacks' = 0,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    sramMaxBytes' = 6240,
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = 426,
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 0,
    q6kParityHits' = 24,
    kernelCycles' = 0,
  }

  action stepSingleAndMultiStreamWave(isB8K3: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 0,
    b24DivKlEffGbs' = 1559,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 25,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = (if (isB8K3) 58039 else 56494),
    bxkReplayFallbacks' = 0,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes, lmheadTcMsX100' = lmheadTcMsX100,
    lmheadVce2MsX100' = lmheadVce2MsX100, logitsDramWriteBytes' = logitsDramWriteBytes, q6kParityHits' = q6kParityHits, kernelCycles' = kernelCycles,
  }

  action stepPortableTcMoeQ6k(wideM: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    sramMaxBytes' = (if (wideM) 6240 else 6144),
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = (if (wideM) 426 else 418),
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 0,
    q6kParityHits' = 24,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, physicalDramGbs' = physicalDramGbs, b1Turn2TpsX100' = b1Turn2TpsX100, b1ReplayFallbacks' = b1ReplayFallbacks, b24DivKlEffGbs' = b24DivKlEffGbs,
    b24CohExactEffGbs' = b24CohExactEffGbs, bxkRingSlotsUsed' = bxkRingSlotsUsed, bxkRingCapacity' = bxkRingCapacity, bxkStructTpsX100' = bxkStructTpsX100, bxkReplayFallbacks' = bxkReplayFallbacks, decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isB8K3 = oneOf(Set(false, true))
      stepSingleAndMultiStreamWave(isB8K3)
    },
    {
      nondet wideM = oneOf(Set(false, true))
      stepPortableTcMoeQ6k(wideM)
    },
  }

  val invSingleAndMultiStreamDecode = and {
    (peakVramMib < totalVramMib),
    (b1Turn2TpsX100 >= 26000),
    (b1ReplayFallbacks == 0),
    (b24DivKlEffGbs > (5 * physicalDramGbs)),
    (b24CohExactEffGbs > (6 * physicalDramGbs)),
    (bxkRingSlotsUsed <= bxkRingCapacity),
    (bxkStructTpsX100 >= 55000),
    (bxkReplayFallbacks == 0)
  }
  val invPortableTcMoeAndQ6kLmHead = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    ((3 * lmheadTcMsX100) < lmheadVce2MsX100),
    (logitsDramWriteBytes == 0),
    (q6kParityHits == 24)
  }

  val invAll = all {
    invSingleAndMultiStreamDecode,
    invPortableTcMoeAndQ6kLmHead,
  }

  run positiveCudaSTileTcMoeQ6kSpecTest =
    init
      .then(stepPortableTcMoeQ6k(false))
      .then(stepPortableTcMoeQ6k(true))
      .then(stepSingleAndMultiStreamWave(false))
      .then(stepSingleAndMultiStreamWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (logitsDramWriteBytes == 0),
    (b1Turn2TpsX100 >= 26000),
    (bxkStructTpsX100 >= 55000)
  })
}

module neg_b24_wall_regression {
  var peakVramMib: int
  var totalVramMib: int
  var physicalDramGbs: int
  var b1Turn2TpsX100: int
  var b1ReplayFallbacks: int
  var b24DivKlEffGbs: int
  var b24CohExactEffGbs: int
  var bxkRingSlotsUsed: int
  var bxkRingCapacity: int
  var bxkStructTpsX100: int
  var bxkReplayFallbacks: int
  var decodeCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var sramMaxBytes: int
  var highOccSramCapBytes: int
  var lmheadTcMsX100: int
  var lmheadVce2MsX100: int
  var logitsDramWriteBytes: int
  var q6kParityHits: int
  var kernelCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 0,
    b24DivKlEffGbs' = 1559,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 24,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = 56494,
    bxkReplayFallbacks' = 0,
    decodeCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    sramMaxBytes' = 6240,
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = 426,
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 0,
    q6kParityHits' = 24,
    kernelCycles' = 0,
  }

  action stepSingleAndMultiStreamWave(isB8K3: bool): bool = all {
    (decodeCycles < 128),
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    physicalDramGbs' = 300,
    b1Turn2TpsX100' = 29097,
    b1ReplayFallbacks' = 0,
    b24DivKlEffGbs' = 930,
    b24CohExactEffGbs' = 1832,
    bxkRingSlotsUsed' = 24,
    bxkRingCapacity' = 24,
    bxkStructTpsX100' = (if (isB8K3) 58039 else 56494),
    bxkReplayFallbacks' = 0,
    decodeCycles' = (decodeCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, sramMaxBytes' = sramMaxBytes, highOccSramCapBytes' = highOccSramCapBytes, lmheadTcMsX100' = lmheadTcMsX100,
    lmheadVce2MsX100' = lmheadVce2MsX100, logitsDramWriteBytes' = logitsDramWriteBytes, q6kParityHits' = q6kParityHits, kernelCycles' = kernelCycles,
  }

  action stepPortableTcMoeQ6k(wideM: bool): bool = all {
    (kernelCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    sramMaxBytes' = (if (wideM) 6240 else 6144),
    highOccSramCapBytes' = 12288,
    lmheadTcMsX100' = (if (wideM) 426 else 418),
    lmheadVce2MsX100' = 1478,
    logitsDramWriteBytes' = 0,
    q6kParityHits' = 24,
    kernelCycles' = (kernelCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, physicalDramGbs' = physicalDramGbs, b1Turn2TpsX100' = b1Turn2TpsX100, b1ReplayFallbacks' = b1ReplayFallbacks, b24DivKlEffGbs' = b24DivKlEffGbs,
    b24CohExactEffGbs' = b24CohExactEffGbs, bxkRingSlotsUsed' = bxkRingSlotsUsed, bxkRingCapacity' = bxkRingCapacity, bxkStructTpsX100' = bxkStructTpsX100, bxkReplayFallbacks' = bxkReplayFallbacks, decodeCycles' = decodeCycles,
  }

  action step = any {
    {
      nondet isB8K3 = oneOf(Set(false, true))
      stepSingleAndMultiStreamWave(isB8K3)
    },
    {
      nondet wideM = oneOf(Set(false, true))
      stepPortableTcMoeQ6k(wideM)
    },
  }

  val invSingleAndMultiStreamDecode = and {
    (peakVramMib < totalVramMib),
    (b1Turn2TpsX100 >= 26000),
    (b1ReplayFallbacks == 0),
    (b24DivKlEffGbs > (5 * physicalDramGbs)),
    (b24CohExactEffGbs > (6 * physicalDramGbs)),
    (bxkRingSlotsUsed <= bxkRingCapacity),
    (bxkStructTpsX100 >= 55000),
    (bxkReplayFallbacks == 0)
  }
  val invPortableTcMoeAndQ6kLmHead = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (sramMaxBytes <= highOccSramCapBytes),
    ((3 * lmheadTcMsX100) < lmheadVce2MsX100),
    (logitsDramWriteBytes == 0),
    (q6kParityHits == 24)
  }

  val invAll = all {
    invSingleAndMultiStreamDecode,
    invPortableTcMoeAndQ6kLmHead,
  }

  run positiveCudaSTileTcMoeQ6kSpecTest =
    init
      .then(stepPortableTcMoeQ6k(false))
      .then(stepPortableTcMoeQ6k(true))
      .then(stepSingleAndMultiStreamWave(false))
      .then(stepSingleAndMultiStreamWave(true))
      .expect(and {
    invAll,
    (kernelCycles == 2),
    (decodeCycles == 2),
    (logitsDramWriteBytes == 0),
    (b1Turn2TpsX100 >= 26000),
    (bxkStructTpsX100 >= 55000)
  })
}
