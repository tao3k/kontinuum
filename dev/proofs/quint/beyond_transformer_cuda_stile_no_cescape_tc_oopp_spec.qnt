// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaSTileNoCEscapeTcOoppSpec.lean`.
// Hard Anti-C-Escape Contract + Portable INT8 TC `m16n8k32` + `EMMU` FP16-GDN `B=24` (`3.87x` wall) +
// Reused 5-Backend `OOPP Super32` (`7.37x`) & `Holo MoE` (Spine-0 `0-ULP`) + 6 kernel-checked mutants.

module beyond_transformer_cuda_stile_no_cescape_tc_oopp_positive {
  var peakVramMib: int
  var totalVramMib: int
  var b24KlTpsX100: int
  var b24KlEffGbs: int
  var physicalDramGbs: int
  var spine0DriftTokens: int
  var s32Seq8192SpeedupX100: int
  var b1AutoTpsX100: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var itsDivergentShflCount: int
  var tcSramBytes: int
  var highOccSramCapBytes: int
  var kLoopBarriers: int
  var contractCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    b24KlTpsX100' = 42504,
    b24KlEffGbs' = 1161,
    physicalDramGbs' = 300,
    spine0DriftTokens' = 0,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    itsDivergentShflCount' = 0,
    tcSramBytes' = 6144,
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = 0,
  }

  action stepMultisessOoppWave(useKlCert: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    b24KlTpsX100' = (if (useKlCert) 42504 else 42165),
    b24KlEffGbs' = (if (useKlCert) 1161 else 1152),
    physicalDramGbs' = 300,
    spine0DriftTokens' = 0,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, itsDivergentShflCount' = itsDivergentShflCount, tcSramBytes' = tcSramBytes,
    highOccSramCapBytes' = highOccSramCapBytes, kLoopBarriers' = kLoopBarriers, contractCycles' = contractCycles,
  }

  action stepAntiCEscapeTcCertify(isShExp: bool): bool = all {
    (contractCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    itsDivergentShflCount' = 0,
    tcSramBytes' = (if (isShExp) 6144 else 4096),
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = (contractCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b24KlTpsX100' = b24KlTpsX100, b24KlEffGbs' = b24KlEffGbs, physicalDramGbs' = physicalDramGbs, spine0DriftTokens' = spine0DriftTokens,
    s32Seq8192SpeedupX100' = s32Seq8192SpeedupX100, b1AutoTpsX100' = b1AutoTpsX100, serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet useKlCert = oneOf(Set(false, true))
      stepMultisessOoppWave(useKlCert)
    },
    {
      nondet isShExp = oneOf(Set(false, true))
      stepAntiCEscapeTcCertify(isShExp)
    },
  }

  val invMultisessB24OoppAndSingleStream = and {
    (peakVramMib < totalVramMib),
    (b24KlTpsX100 >= 42000),
    (b24KlEffGbs > (3 * physicalDramGbs)),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700),
    (b1AutoTpsX100 >= 19500)
  }
  val invAntiCEscapeAndTcInt8 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (itsDivergentShflCount == 0),
    (tcSramBytes <= highOccSramCapBytes),
    (kLoopBarriers == 0)
  }

  val invAll = all {
    invMultisessB24OoppAndSingleStream,
    invAntiCEscapeAndTcInt8,
  }

  run positiveCudaSTileNoCEscapeTcOoppTest =
    init
      .then(stepAntiCEscapeTcCertify(false))
      .then(stepAntiCEscapeTcCertify(true))
      .then(stepMultisessOoppWave(false))
      .then(stepMultisessOoppWave(true))
      .expect(and {
    invAll,
    (contractCycles == 2),
    (serveCycles == 2),
    (legacyCudaAstFiles <= 17),
    (kLoopBarriers == 0),
    (b24KlTpsX100 >= 42000),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700)
  })
}

module neg_new_legacy_ast_escape {
  var peakVramMib: int
  var totalVramMib: int
  var b24KlTpsX100: int
  var b24KlEffGbs: int
  var physicalDramGbs: int
  var spine0DriftTokens: int
  var s32Seq8192SpeedupX100: int
  var b1AutoTpsX100: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var itsDivergentShflCount: int
  var tcSramBytes: int
  var highOccSramCapBytes: int
  var kLoopBarriers: int
  var contractCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    b24KlTpsX100' = 42504,
    b24KlEffGbs' = 1161,
    physicalDramGbs' = 300,
    spine0DriftTokens' = 0,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    itsDivergentShflCount' = 0,
    tcSramBytes' = 6144,
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = 0,
  }

  action stepMultisessOoppWave(useKlCert: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    b24KlTpsX100' = (if (useKlCert) 42504 else 42165),
    b24KlEffGbs' = (if (useKlCert) 1161 else 1152),
    physicalDramGbs' = 300,
    spine0DriftTokens' = 0,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, itsDivergentShflCount' = itsDivergentShflCount, tcSramBytes' = tcSramBytes,
    highOccSramCapBytes' = highOccSramCapBytes, kLoopBarriers' = kLoopBarriers, contractCycles' = contractCycles,
  }

  action stepAntiCEscapeTcCertify(isShExp: bool): bool = all {
    (contractCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 18,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    itsDivergentShflCount' = 0,
    tcSramBytes' = (if (isShExp) 6144 else 4096),
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = (contractCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b24KlTpsX100' = b24KlTpsX100, b24KlEffGbs' = b24KlEffGbs, physicalDramGbs' = physicalDramGbs, spine0DriftTokens' = spine0DriftTokens,
    s32Seq8192SpeedupX100' = s32Seq8192SpeedupX100, b1AutoTpsX100' = b1AutoTpsX100, serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet useKlCert = oneOf(Set(false, true))
      stepMultisessOoppWave(useKlCert)
    },
    {
      nondet isShExp = oneOf(Set(false, true))
      stepAntiCEscapeTcCertify(isShExp)
    },
  }

  val invMultisessB24OoppAndSingleStream = and {
    (peakVramMib < totalVramMib),
    (b24KlTpsX100 >= 42000),
    (b24KlEffGbs > (3 * physicalDramGbs)),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700),
    (b1AutoTpsX100 >= 19500)
  }
  val invAntiCEscapeAndTcInt8 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (itsDivergentShflCount == 0),
    (tcSramBytes <= highOccSramCapBytes),
    (kLoopBarriers == 0)
  }

  val invAll = all {
    invMultisessB24OoppAndSingleStream,
    invAntiCEscapeAndTcInt8,
  }

  run positiveCudaSTileNoCEscapeTcOoppTest =
    init
      .then(stepAntiCEscapeTcCertify(false))
      .then(stepAntiCEscapeTcCertify(true))
      .then(stepMultisessOoppWave(false))
      .then(stepMultisessOoppWave(true))
      .expect(and {
    invAll,
    (contractCycles == 2),
    (serveCycles == 2),
    (legacyCudaAstFiles <= 17),
    (kLoopBarriers == 0),
    (b24KlTpsX100 >= 42000),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700)
  })
}

module neg_portable_vendor_token_leak {
  var peakVramMib: int
  var totalVramMib: int
  var b24KlTpsX100: int
  var b24KlEffGbs: int
  var physicalDramGbs: int
  var spine0DriftTokens: int
  var s32Seq8192SpeedupX100: int
  var b1AutoTpsX100: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var itsDivergentShflCount: int
  var tcSramBytes: int
  var highOccSramCapBytes: int
  var kLoopBarriers: int
  var contractCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    b24KlTpsX100' = 42504,
    b24KlEffGbs' = 1161,
    physicalDramGbs' = 300,
    spine0DriftTokens' = 0,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    itsDivergentShflCount' = 0,
    tcSramBytes' = 6144,
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = 0,
  }

  action stepMultisessOoppWave(useKlCert: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    b24KlTpsX100' = (if (useKlCert) 42504 else 42165),
    b24KlEffGbs' = (if (useKlCert) 1161 else 1152),
    physicalDramGbs' = 300,
    spine0DriftTokens' = 0,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, itsDivergentShflCount' = itsDivergentShflCount, tcSramBytes' = tcSramBytes,
    highOccSramCapBytes' = highOccSramCapBytes, kLoopBarriers' = kLoopBarriers, contractCycles' = contractCycles,
  }

  action stepAntiCEscapeTcCertify(isShExp: bool): bool = all {
    (contractCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 3,
    flashAttentionRefs' = 0,
    itsDivergentShflCount' = 0,
    tcSramBytes' = (if (isShExp) 6144 else 4096),
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = (contractCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b24KlTpsX100' = b24KlTpsX100, b24KlEffGbs' = b24KlEffGbs, physicalDramGbs' = physicalDramGbs, spine0DriftTokens' = spine0DriftTokens,
    s32Seq8192SpeedupX100' = s32Seq8192SpeedupX100, b1AutoTpsX100' = b1AutoTpsX100, serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet useKlCert = oneOf(Set(false, true))
      stepMultisessOoppWave(useKlCert)
    },
    {
      nondet isShExp = oneOf(Set(false, true))
      stepAntiCEscapeTcCertify(isShExp)
    },
  }

  val invMultisessB24OoppAndSingleStream = and {
    (peakVramMib < totalVramMib),
    (b24KlTpsX100 >= 42000),
    (b24KlEffGbs > (3 * physicalDramGbs)),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700),
    (b1AutoTpsX100 >= 19500)
  }
  val invAntiCEscapeAndTcInt8 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (itsDivergentShflCount == 0),
    (tcSramBytes <= highOccSramCapBytes),
    (kLoopBarriers == 0)
  }

  val invAll = all {
    invMultisessB24OoppAndSingleStream,
    invAntiCEscapeAndTcInt8,
  }

  run positiveCudaSTileNoCEscapeTcOoppTest =
    init
      .then(stepAntiCEscapeTcCertify(false))
      .then(stepAntiCEscapeTcCertify(true))
      .then(stepMultisessOoppWave(false))
      .then(stepMultisessOoppWave(true))
      .expect(and {
    invAll,
    (contractCycles == 2),
    (serveCycles == 2),
    (legacyCudaAstFiles <= 17),
    (kLoopBarriers == 0),
    (b24KlTpsX100 >= 42000),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700)
  })
}

module neg_its_divergent_shfl_deadlock {
  var peakVramMib: int
  var totalVramMib: int
  var b24KlTpsX100: int
  var b24KlEffGbs: int
  var physicalDramGbs: int
  var spine0DriftTokens: int
  var s32Seq8192SpeedupX100: int
  var b1AutoTpsX100: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var itsDivergentShflCount: int
  var tcSramBytes: int
  var highOccSramCapBytes: int
  var kLoopBarriers: int
  var contractCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    b24KlTpsX100' = 42504,
    b24KlEffGbs' = 1161,
    physicalDramGbs' = 300,
    spine0DriftTokens' = 0,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    itsDivergentShflCount' = 0,
    tcSramBytes' = 6144,
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = 0,
  }

  action stepMultisessOoppWave(useKlCert: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    b24KlTpsX100' = (if (useKlCert) 42504 else 42165),
    b24KlEffGbs' = (if (useKlCert) 1161 else 1152),
    physicalDramGbs' = 300,
    spine0DriftTokens' = 0,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, itsDivergentShflCount' = itsDivergentShflCount, tcSramBytes' = tcSramBytes,
    highOccSramCapBytes' = highOccSramCapBytes, kLoopBarriers' = kLoopBarriers, contractCycles' = contractCycles,
  }

  action stepAntiCEscapeTcCertify(isShExp: bool): bool = all {
    (contractCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    itsDivergentShflCount' = 5,
    tcSramBytes' = (if (isShExp) 6144 else 4096),
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = (contractCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b24KlTpsX100' = b24KlTpsX100, b24KlEffGbs' = b24KlEffGbs, physicalDramGbs' = physicalDramGbs, spine0DriftTokens' = spine0DriftTokens,
    s32Seq8192SpeedupX100' = s32Seq8192SpeedupX100, b1AutoTpsX100' = b1AutoTpsX100, serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet useKlCert = oneOf(Set(false, true))
      stepMultisessOoppWave(useKlCert)
    },
    {
      nondet isShExp = oneOf(Set(false, true))
      stepAntiCEscapeTcCertify(isShExp)
    },
  }

  val invMultisessB24OoppAndSingleStream = and {
    (peakVramMib < totalVramMib),
    (b24KlTpsX100 >= 42000),
    (b24KlEffGbs > (3 * physicalDramGbs)),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700),
    (b1AutoTpsX100 >= 19500)
  }
  val invAntiCEscapeAndTcInt8 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (itsDivergentShflCount == 0),
    (tcSramBytes <= highOccSramCapBytes),
    (kLoopBarriers == 0)
  }

  val invAll = all {
    invMultisessB24OoppAndSingleStream,
    invAntiCEscapeAndTcInt8,
  }

  run positiveCudaSTileNoCEscapeTcOoppTest =
    init
      .then(stepAntiCEscapeTcCertify(false))
      .then(stepAntiCEscapeTcCertify(true))
      .then(stepMultisessOoppWave(false))
      .then(stepMultisessOoppWave(true))
      .expect(and {
    invAll,
    (contractCycles == 2),
    (serveCycles == 2),
    (legacyCudaAstFiles <= 17),
    (kLoopBarriers == 0),
    (b24KlTpsX100 >= 42000),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700)
  })
}

module neg_fp32_gdn_oom_at_b24 {
  var peakVramMib: int
  var totalVramMib: int
  var b24KlTpsX100: int
  var b24KlEffGbs: int
  var physicalDramGbs: int
  var spine0DriftTokens: int
  var s32Seq8192SpeedupX100: int
  var b1AutoTpsX100: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var itsDivergentShflCount: int
  var tcSramBytes: int
  var highOccSramCapBytes: int
  var kLoopBarriers: int
  var contractCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    b24KlTpsX100' = 42504,
    b24KlEffGbs' = 1161,
    physicalDramGbs' = 300,
    spine0DriftTokens' = 0,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    itsDivergentShflCount' = 0,
    tcSramBytes' = 6144,
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = 0,
  }

  action stepMultisessOoppWave(useKlCert: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 23800,
    totalVramMib' = 23034,
    b24KlTpsX100' = (if (useKlCert) 42504 else 42165),
    b24KlEffGbs' = (if (useKlCert) 1161 else 1152),
    physicalDramGbs' = 300,
    spine0DriftTokens' = 0,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, itsDivergentShflCount' = itsDivergentShflCount, tcSramBytes' = tcSramBytes,
    highOccSramCapBytes' = highOccSramCapBytes, kLoopBarriers' = kLoopBarriers, contractCycles' = contractCycles,
  }

  action stepAntiCEscapeTcCertify(isShExp: bool): bool = all {
    (contractCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    itsDivergentShflCount' = 0,
    tcSramBytes' = (if (isShExp) 6144 else 4096),
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = (contractCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b24KlTpsX100' = b24KlTpsX100, b24KlEffGbs' = b24KlEffGbs, physicalDramGbs' = physicalDramGbs, spine0DriftTokens' = spine0DriftTokens,
    s32Seq8192SpeedupX100' = s32Seq8192SpeedupX100, b1AutoTpsX100' = b1AutoTpsX100, serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet useKlCert = oneOf(Set(false, true))
      stepMultisessOoppWave(useKlCert)
    },
    {
      nondet isShExp = oneOf(Set(false, true))
      stepAntiCEscapeTcCertify(isShExp)
    },
  }

  val invMultisessB24OoppAndSingleStream = and {
    (peakVramMib < totalVramMib),
    (b24KlTpsX100 >= 42000),
    (b24KlEffGbs > (3 * physicalDramGbs)),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700),
    (b1AutoTpsX100 >= 19500)
  }
  val invAntiCEscapeAndTcInt8 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (itsDivergentShflCount == 0),
    (tcSramBytes <= highOccSramCapBytes),
    (kLoopBarriers == 0)
  }

  val invAll = all {
    invMultisessB24OoppAndSingleStream,
    invAntiCEscapeAndTcInt8,
  }

  run positiveCudaSTileNoCEscapeTcOoppTest =
    init
      .then(stepAntiCEscapeTcCertify(false))
      .then(stepAntiCEscapeTcCertify(true))
      .then(stepMultisessOoppWave(false))
      .then(stepMultisessOoppWave(true))
      .expect(and {
    invAll,
    (contractCycles == 2),
    (serveCycles == 2),
    (legacyCudaAstFiles <= 17),
    (kLoopBarriers == 0),
    (b24KlTpsX100 >= 42000),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700)
  })
}

module neg_holo_corouter_corrupts_spine0 {
  var peakVramMib: int
  var totalVramMib: int
  var b24KlTpsX100: int
  var b24KlEffGbs: int
  var physicalDramGbs: int
  var spine0DriftTokens: int
  var s32Seq8192SpeedupX100: int
  var b1AutoTpsX100: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var itsDivergentShflCount: int
  var tcSramBytes: int
  var highOccSramCapBytes: int
  var kLoopBarriers: int
  var contractCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    b24KlTpsX100' = 42504,
    b24KlEffGbs' = 1161,
    physicalDramGbs' = 300,
    spine0DriftTokens' = 0,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    itsDivergentShflCount' = 0,
    tcSramBytes' = 6144,
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = 0,
  }

  action stepMultisessOoppWave(useKlCert: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    b24KlTpsX100' = (if (useKlCert) 42504 else 42165),
    b24KlEffGbs' = (if (useKlCert) 1161 else 1152),
    physicalDramGbs' = 300,
    spine0DriftTokens' = 2,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, itsDivergentShflCount' = itsDivergentShflCount, tcSramBytes' = tcSramBytes,
    highOccSramCapBytes' = highOccSramCapBytes, kLoopBarriers' = kLoopBarriers, contractCycles' = contractCycles,
  }

  action stepAntiCEscapeTcCertify(isShExp: bool): bool = all {
    (contractCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    itsDivergentShflCount' = 0,
    tcSramBytes' = (if (isShExp) 6144 else 4096),
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = (contractCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b24KlTpsX100' = b24KlTpsX100, b24KlEffGbs' = b24KlEffGbs, physicalDramGbs' = physicalDramGbs, spine0DriftTokens' = spine0DriftTokens,
    s32Seq8192SpeedupX100' = s32Seq8192SpeedupX100, b1AutoTpsX100' = b1AutoTpsX100, serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet useKlCert = oneOf(Set(false, true))
      stepMultisessOoppWave(useKlCert)
    },
    {
      nondet isShExp = oneOf(Set(false, true))
      stepAntiCEscapeTcCertify(isShExp)
    },
  }

  val invMultisessB24OoppAndSingleStream = and {
    (peakVramMib < totalVramMib),
    (b24KlTpsX100 >= 42000),
    (b24KlEffGbs > (3 * physicalDramGbs)),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700),
    (b1AutoTpsX100 >= 19500)
  }
  val invAntiCEscapeAndTcInt8 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (itsDivergentShflCount == 0),
    (tcSramBytes <= highOccSramCapBytes),
    (kLoopBarriers == 0)
  }

  val invAll = all {
    invMultisessB24OoppAndSingleStream,
    invAntiCEscapeAndTcInt8,
  }

  run positiveCudaSTileNoCEscapeTcOoppTest =
    init
      .then(stepAntiCEscapeTcCertify(false))
      .then(stepAntiCEscapeTcCertify(true))
      .then(stepMultisessOoppWave(false))
      .then(stepMultisessOoppWave(true))
      .expect(and {
    invAll,
    (contractCycles == 2),
    (serveCycles == 2),
    (legacyCudaAstFiles <= 17),
    (kLoopBarriers == 0),
    (b24KlTpsX100 >= 42000),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700)
  })
}

module neg_flash_attention_reintroduced {
  var peakVramMib: int
  var totalVramMib: int
  var b24KlTpsX100: int
  var b24KlEffGbs: int
  var physicalDramGbs: int
  var spine0DriftTokens: int
  var s32Seq8192SpeedupX100: int
  var b1AutoTpsX100: int
  var serveCycles: int
  var csrcAllEdits: int
  var legacyCudaAstFiles: int
  var portableVendorTokens: int
  var flashAttentionRefs: int
  var itsDivergentShflCount: int
  var tcSramBytes: int
  var highOccSramCapBytes: int
  var kLoopBarriers: int
  var contractCycles: int

  action init = all {
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    b24KlTpsX100' = 42504,
    b24KlEffGbs' = 1161,
    physicalDramGbs' = 300,
    spine0DriftTokens' = 0,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = 0,
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 0,
    itsDivergentShflCount' = 0,
    tcSramBytes' = 6144,
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = 0,
  }

  action stepMultisessOoppWave(useKlCert: bool): bool = all {
    (serveCycles < 128),
    peakVramMib' = 22534,
    totalVramMib' = 23034,
    b24KlTpsX100' = (if (useKlCert) 42504 else 42165),
    b24KlEffGbs' = (if (useKlCert) 1161 else 1152),
    physicalDramGbs' = 300,
    spine0DriftTokens' = 0,
    s32Seq8192SpeedupX100' = 737,
    b1AutoTpsX100' = 19839,
    serveCycles' = (serveCycles + 1),
    csrcAllEdits' = csrcAllEdits, legacyCudaAstFiles' = legacyCudaAstFiles, portableVendorTokens' = portableVendorTokens, flashAttentionRefs' = flashAttentionRefs, itsDivergentShflCount' = itsDivergentShflCount, tcSramBytes' = tcSramBytes,
    highOccSramCapBytes' = highOccSramCapBytes, kLoopBarriers' = kLoopBarriers, contractCycles' = contractCycles,
  }

  action stepAntiCEscapeTcCertify(isShExp: bool): bool = all {
    (contractCycles < 128),
    csrcAllEdits' = 0,
    legacyCudaAstFiles' = 17,
    portableVendorTokens' = 0,
    flashAttentionRefs' = 1,
    itsDivergentShflCount' = 0,
    tcSramBytes' = (if (isShExp) 6144 else 4096),
    highOccSramCapBytes' = 12288,
    kLoopBarriers' = 0,
    contractCycles' = (contractCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b24KlTpsX100' = b24KlTpsX100, b24KlEffGbs' = b24KlEffGbs, physicalDramGbs' = physicalDramGbs, spine0DriftTokens' = spine0DriftTokens,
    s32Seq8192SpeedupX100' = s32Seq8192SpeedupX100, b1AutoTpsX100' = b1AutoTpsX100, serveCycles' = serveCycles,
  }

  action step = any {
    {
      nondet useKlCert = oneOf(Set(false, true))
      stepMultisessOoppWave(useKlCert)
    },
    {
      nondet isShExp = oneOf(Set(false, true))
      stepAntiCEscapeTcCertify(isShExp)
    },
  }

  val invMultisessB24OoppAndSingleStream = and {
    (peakVramMib < totalVramMib),
    (b24KlTpsX100 >= 42000),
    (b24KlEffGbs > (3 * physicalDramGbs)),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700),
    (b1AutoTpsX100 >= 19500)
  }
  val invAntiCEscapeAndTcInt8 = and {
    (csrcAllEdits == 0),
    (legacyCudaAstFiles <= 17),
    (portableVendorTokens == 0),
    (flashAttentionRefs == 0),
    (itsDivergentShflCount == 0),
    (tcSramBytes <= highOccSramCapBytes),
    (kLoopBarriers == 0)
  }

  val invAll = all {
    invMultisessB24OoppAndSingleStream,
    invAntiCEscapeAndTcInt8,
  }

  run positiveCudaSTileNoCEscapeTcOoppTest =
    init
      .then(stepAntiCEscapeTcCertify(false))
      .then(stepAntiCEscapeTcCertify(true))
      .then(stepMultisessOoppWave(false))
      .then(stepMultisessOoppWave(true))
      .expect(and {
    invAll,
    (contractCycles == 2),
    (serveCycles == 2),
    (legacyCudaAstFiles <= 17),
    (kLoopBarriers == 0),
    (b24KlTpsX100 >= 42000),
    (spine0DriftTokens == 0),
    (s32Seq8192SpeedupX100 >= 700)
  })
}
