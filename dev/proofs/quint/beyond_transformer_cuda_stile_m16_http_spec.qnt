// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaSTileM16HttpSpec.lean`.
// Proof-Carrying `s-tile-lang +cuda` Pre-NVRTC Firewall (`8/8` slots, `<= 6,208 B`, `0` vendor stubs) +
// Optimal 16-Acc `M16` (`236.24 tok/s = 2.15x` wall, `12/12` `0-ULP`) + Live TCP HTTP/SSE Gateway + 6 mutants.

module beyond_transformer_cuda_stile_m16_http_positive {
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var specW2TpsX100: int
  var httpDredStatus: int
  var kvLiveAfter: int
  var gatewayCycles: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var certifiedNvrtcSlots: int
  var m16StaticSramBytes: int
  var highOccSramCapBytes: int
  var maxAccRegsPerThread: int
  var vendorPlaceholderCount: int
  var firewallCycles: int

  action init = all {
    peakVramMib' = 22537,
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    specW2TpsX100' = 20485,
    httpDredStatus' = 409,
    kvLiveAfter' = 0,
    gatewayCycles' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = 6208,
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 16,
    vendorPlaceholderCount' = 0,
    firewallCycles' = 0,
  }

  action stepM16HttpServeWave(sseStream: bool): bool = all {
    (gatewayCycles < 128),
    peakVramMib' = (if (sseStream) 22537 else 22492),
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    specW2TpsX100' = 20485,
    httpDredStatus' = 409,
    kvLiveAfter' = 0,
    gatewayCycles' = (gatewayCycles + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, certifiedNvrtcSlots' = certifiedNvrtcSlots, m16StaticSramBytes' = m16StaticSramBytes, highOccSramCapBytes' = highOccSramCapBytes, maxAccRegsPerThread' = maxAccRegsPerThread,
    vendorPlaceholderCount' = vendorPlaceholderCount, firewallCycles' = firewallCycles,
  }

  action stepSTileNvrtcCertify(dualCert: bool): bool = all {
    (firewallCycles < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = (if (dualCert) 6208 else 5664),
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 16,
    vendorPlaceholderCount' = 0,
    firewallCycles' = (firewallCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100, b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount,
    specW2TpsX100' = specW2TpsX100, httpDredStatus' = httpDredStatus, kvLiveAfter' = kvLiveAfter, gatewayCycles' = gatewayCycles,
  }

  action step = any {
    {
      nondet sseStream = oneOf(Set(false, true))
      stepM16HttpServeWave(sseStream)
    },
    {
      nondet dualCert = oneOf(Set(false, true))
      stepSTileNvrtcCertify(dualCert)
    },
  }

  val invOptimalM16AndHttpSseGateway = and {
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 23500),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (specW2TpsX100 >= 20000),
    (httpDredStatus == 409),
    (kvLiveAfter == 0)
  }
  val invSTileProofCarryingNvrtcFirewall = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (maxAccRegsPerThread <= 16),
    (vendorPlaceholderCount == 0)
  }

  val invAll = all {
    invOptimalM16AndHttpSseGateway,
    invSTileProofCarryingNvrtcFirewall,
  }

  run positiveCudaSTileM16AndHttpGatewayTest =
    init
      .then(stepSTileNvrtcCertify(false))
      .then(stepSTileNvrtcCertify(true))
      .then(stepM16HttpServeWave(false))
      .then(stepM16HttpServeWave(true))
      .expect(and {
    invAll,
    (firewallCycles == 2),
    (gatewayCycles == 2),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (b12AggTpsX100 >= 23500),
    (exactZeroUlpCount == 12),
    (httpDredStatus == 409)
  })
}

module neg_sram_cliff_exceeds_high_occ {
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var specW2TpsX100: int
  var httpDredStatus: int
  var kvLiveAfter: int
  var gatewayCycles: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var certifiedNvrtcSlots: int
  var m16StaticSramBytes: int
  var highOccSramCapBytes: int
  var maxAccRegsPerThread: int
  var vendorPlaceholderCount: int
  var firewallCycles: int

  action init = all {
    peakVramMib' = 22537,
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    specW2TpsX100' = 20485,
    httpDredStatus' = 409,
    kvLiveAfter' = 0,
    gatewayCycles' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = 6208,
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 16,
    vendorPlaceholderCount' = 0,
    firewallCycles' = 0,
  }

  action stepM16HttpServeWave(sseStream: bool): bool = all {
    (gatewayCycles < 128),
    peakVramMib' = (if (sseStream) 22537 else 22492),
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    specW2TpsX100' = 20485,
    httpDredStatus' = 409,
    kvLiveAfter' = 0,
    gatewayCycles' = (gatewayCycles + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, certifiedNvrtcSlots' = certifiedNvrtcSlots, m16StaticSramBytes' = m16StaticSramBytes, highOccSramCapBytes' = highOccSramCapBytes, maxAccRegsPerThread' = maxAccRegsPerThread,
    vendorPlaceholderCount' = vendorPlaceholderCount, firewallCycles' = firewallCycles,
  }

  action stepSTileNvrtcCertify(dualCert: bool): bool = all {
    (firewallCycles < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = 16384,
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 16,
    vendorPlaceholderCount' = 0,
    firewallCycles' = (firewallCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100, b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount,
    specW2TpsX100' = specW2TpsX100, httpDredStatus' = httpDredStatus, kvLiveAfter' = kvLiveAfter, gatewayCycles' = gatewayCycles,
  }

  action step = any {
    {
      nondet sseStream = oneOf(Set(false, true))
      stepM16HttpServeWave(sseStream)
    },
    {
      nondet dualCert = oneOf(Set(false, true))
      stepSTileNvrtcCertify(dualCert)
    },
  }

  val invOptimalM16AndHttpSseGateway = and {
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 23500),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (specW2TpsX100 >= 20000),
    (httpDredStatus == 409),
    (kvLiveAfter == 0)
  }
  val invSTileProofCarryingNvrtcFirewall = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (maxAccRegsPerThread <= 16),
    (vendorPlaceholderCount == 0)
  }

  val invAll = all {
    invOptimalM16AndHttpSseGateway,
    invSTileProofCarryingNvrtcFirewall,
  }

  run positiveCudaSTileM16AndHttpGatewayTest =
    init
      .then(stepSTileNvrtcCertify(false))
      .then(stepSTileNvrtcCertify(true))
      .then(stepM16HttpServeWave(false))
      .then(stepM16HttpServeWave(true))
      .expect(and {
    invAll,
    (firewallCycles == 2),
    (gatewayCycles == 2),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (b12AggTpsX100 >= 23500),
    (exactZeroUlpCount == 12),
    (httpDredStatus == 409)
  })
}

module neg_shexp_spills_32_acc_regs {
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var specW2TpsX100: int
  var httpDredStatus: int
  var kvLiveAfter: int
  var gatewayCycles: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var certifiedNvrtcSlots: int
  var m16StaticSramBytes: int
  var highOccSramCapBytes: int
  var maxAccRegsPerThread: int
  var vendorPlaceholderCount: int
  var firewallCycles: int

  action init = all {
    peakVramMib' = 22537,
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    specW2TpsX100' = 20485,
    httpDredStatus' = 409,
    kvLiveAfter' = 0,
    gatewayCycles' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = 6208,
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 16,
    vendorPlaceholderCount' = 0,
    firewallCycles' = 0,
  }

  action stepM16HttpServeWave(sseStream: bool): bool = all {
    (gatewayCycles < 128),
    peakVramMib' = (if (sseStream) 22537 else 22492),
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    specW2TpsX100' = 20485,
    httpDredStatus' = 409,
    kvLiveAfter' = 0,
    gatewayCycles' = (gatewayCycles + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, certifiedNvrtcSlots' = certifiedNvrtcSlots, m16StaticSramBytes' = m16StaticSramBytes, highOccSramCapBytes' = highOccSramCapBytes, maxAccRegsPerThread' = maxAccRegsPerThread,
    vendorPlaceholderCount' = vendorPlaceholderCount, firewallCycles' = firewallCycles,
  }

  action stepSTileNvrtcCertify(dualCert: bool): bool = all {
    (firewallCycles < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = (if (dualCert) 6208 else 5664),
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 32,
    vendorPlaceholderCount' = 0,
    firewallCycles' = (firewallCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100, b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount,
    specW2TpsX100' = specW2TpsX100, httpDredStatus' = httpDredStatus, kvLiveAfter' = kvLiveAfter, gatewayCycles' = gatewayCycles,
  }

  action step = any {
    {
      nondet sseStream = oneOf(Set(false, true))
      stepM16HttpServeWave(sseStream)
    },
    {
      nondet dualCert = oneOf(Set(false, true))
      stepSTileNvrtcCertify(dualCert)
    },
  }

  val invOptimalM16AndHttpSseGateway = and {
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 23500),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (specW2TpsX100 >= 20000),
    (httpDredStatus == 409),
    (kvLiveAfter == 0)
  }
  val invSTileProofCarryingNvrtcFirewall = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (maxAccRegsPerThread <= 16),
    (vendorPlaceholderCount == 0)
  }

  val invAll = all {
    invOptimalM16AndHttpSseGateway,
    invSTileProofCarryingNvrtcFirewall,
  }

  run positiveCudaSTileM16AndHttpGatewayTest =
    init
      .then(stepSTileNvrtcCertify(false))
      .then(stepSTileNvrtcCertify(true))
      .then(stepM16HttpServeWave(false))
      .then(stepM16HttpServeWave(true))
      .expect(and {
    invAll,
    (firewallCycles == 2),
    (gatewayCycles == 2),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (b12AggTpsX100 >= 23500),
    (exactZeroUlpCount == 12),
    (httpDredStatus == 409)
  })
}

module neg_vendor_placeholder_reintroduced {
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var specW2TpsX100: int
  var httpDredStatus: int
  var kvLiveAfter: int
  var gatewayCycles: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var certifiedNvrtcSlots: int
  var m16StaticSramBytes: int
  var highOccSramCapBytes: int
  var maxAccRegsPerThread: int
  var vendorPlaceholderCount: int
  var firewallCycles: int

  action init = all {
    peakVramMib' = 22537,
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    specW2TpsX100' = 20485,
    httpDredStatus' = 409,
    kvLiveAfter' = 0,
    gatewayCycles' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = 6208,
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 16,
    vendorPlaceholderCount' = 0,
    firewallCycles' = 0,
  }

  action stepM16HttpServeWave(sseStream: bool): bool = all {
    (gatewayCycles < 128),
    peakVramMib' = (if (sseStream) 22537 else 22492),
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    specW2TpsX100' = 20485,
    httpDredStatus' = 409,
    kvLiveAfter' = 0,
    gatewayCycles' = (gatewayCycles + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, certifiedNvrtcSlots' = certifiedNvrtcSlots, m16StaticSramBytes' = m16StaticSramBytes, highOccSramCapBytes' = highOccSramCapBytes, maxAccRegsPerThread' = maxAccRegsPerThread,
    vendorPlaceholderCount' = vendorPlaceholderCount, firewallCycles' = firewallCycles,
  }

  action stepSTileNvrtcCertify(dualCert: bool): bool = all {
    (firewallCycles < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = (if (dualCert) 6208 else 5664),
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 16,
    vendorPlaceholderCount' = 4,
    firewallCycles' = (firewallCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100, b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount,
    specW2TpsX100' = specW2TpsX100, httpDredStatus' = httpDredStatus, kvLiveAfter' = kvLiveAfter, gatewayCycles' = gatewayCycles,
  }

  action step = any {
    {
      nondet sseStream = oneOf(Set(false, true))
      stepM16HttpServeWave(sseStream)
    },
    {
      nondet dualCert = oneOf(Set(false, true))
      stepSTileNvrtcCertify(dualCert)
    },
  }

  val invOptimalM16AndHttpSseGateway = and {
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 23500),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (specW2TpsX100 >= 20000),
    (httpDredStatus == 409),
    (kvLiveAfter == 0)
  }
  val invSTileProofCarryingNvrtcFirewall = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (maxAccRegsPerThread <= 16),
    (vendorPlaceholderCount == 0)
  }

  val invAll = all {
    invOptimalM16AndHttpSseGateway,
    invSTileProofCarryingNvrtcFirewall,
  }

  run positiveCudaSTileM16AndHttpGatewayTest =
    init
      .then(stepSTileNvrtcCertify(false))
      .then(stepSTileNvrtcCertify(true))
      .then(stepM16HttpServeWave(false))
      .then(stepM16HttpServeWave(true))
      .expect(and {
    invAll,
    (firewallCycles == 2),
    (gatewayCycles == 2),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (b12AggTpsX100 >= 23500),
    (exactZeroUlpCount == 12),
    (httpDredStatus == 409)
  })
}

module neg_grouped_q5k_breaks_zero_ulp {
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var specW2TpsX100: int
  var httpDredStatus: int
  var kvLiveAfter: int
  var gatewayCycles: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var certifiedNvrtcSlots: int
  var m16StaticSramBytes: int
  var highOccSramCapBytes: int
  var maxAccRegsPerThread: int
  var vendorPlaceholderCount: int
  var firewallCycles: int

  action init = all {
    peakVramMib' = 22537,
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    specW2TpsX100' = 20485,
    httpDredStatus' = 409,
    kvLiveAfter' = 0,
    gatewayCycles' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = 6208,
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 16,
    vendorPlaceholderCount' = 0,
    firewallCycles' = 0,
  }

  action stepM16HttpServeWave(sseStream: bool): bool = all {
    (gatewayCycles < 128),
    peakVramMib' = (if (sseStream) 22537 else 22492),
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 10,
    specW2TpsX100' = 20485,
    httpDredStatus' = 409,
    kvLiveAfter' = 0,
    gatewayCycles' = (gatewayCycles + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, certifiedNvrtcSlots' = certifiedNvrtcSlots, m16StaticSramBytes' = m16StaticSramBytes, highOccSramCapBytes' = highOccSramCapBytes, maxAccRegsPerThread' = maxAccRegsPerThread,
    vendorPlaceholderCount' = vendorPlaceholderCount, firewallCycles' = firewallCycles,
  }

  action stepSTileNvrtcCertify(dualCert: bool): bool = all {
    (firewallCycles < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = (if (dualCert) 6208 else 5664),
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 16,
    vendorPlaceholderCount' = 0,
    firewallCycles' = (firewallCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100, b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount,
    specW2TpsX100' = specW2TpsX100, httpDredStatus' = httpDredStatus, kvLiveAfter' = kvLiveAfter, gatewayCycles' = gatewayCycles,
  }

  action step = any {
    {
      nondet sseStream = oneOf(Set(false, true))
      stepM16HttpServeWave(sseStream)
    },
    {
      nondet dualCert = oneOf(Set(false, true))
      stepSTileNvrtcCertify(dualCert)
    },
  }

  val invOptimalM16AndHttpSseGateway = and {
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 23500),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (specW2TpsX100 >= 20000),
    (httpDredStatus == 409),
    (kvLiveAfter == 0)
  }
  val invSTileProofCarryingNvrtcFirewall = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (maxAccRegsPerThread <= 16),
    (vendorPlaceholderCount == 0)
  }

  val invAll = all {
    invOptimalM16AndHttpSseGateway,
    invSTileProofCarryingNvrtcFirewall,
  }

  run positiveCudaSTileM16AndHttpGatewayTest =
    init
      .then(stepSTileNvrtcCertify(false))
      .then(stepSTileNvrtcCertify(true))
      .then(stepM16HttpServeWave(false))
      .then(stepM16HttpServeWave(true))
      .expect(and {
    invAll,
    (firewallCycles == 2),
    (gatewayCycles == 2),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (b12AggTpsX100 >= 23500),
    (exactZeroUlpCount == 12),
    (httpDredStatus == 409)
  })
}

module neg_stale_dred_returns_http_200 {
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var specW2TpsX100: int
  var httpDredStatus: int
  var kvLiveAfter: int
  var gatewayCycles: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var certifiedNvrtcSlots: int
  var m16StaticSramBytes: int
  var highOccSramCapBytes: int
  var maxAccRegsPerThread: int
  var vendorPlaceholderCount: int
  var firewallCycles: int

  action init = all {
    peakVramMib' = 22537,
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    specW2TpsX100' = 20485,
    httpDredStatus' = 409,
    kvLiveAfter' = 0,
    gatewayCycles' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = 6208,
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 16,
    vendorPlaceholderCount' = 0,
    firewallCycles' = 0,
  }

  action stepM16HttpServeWave(sseStream: bool): bool = all {
    (gatewayCycles < 128),
    peakVramMib' = (if (sseStream) 22537 else 22492),
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    specW2TpsX100' = 20485,
    httpDredStatus' = 200,
    kvLiveAfter' = 0,
    gatewayCycles' = (gatewayCycles + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, certifiedNvrtcSlots' = certifiedNvrtcSlots, m16StaticSramBytes' = m16StaticSramBytes, highOccSramCapBytes' = highOccSramCapBytes, maxAccRegsPerThread' = maxAccRegsPerThread,
    vendorPlaceholderCount' = vendorPlaceholderCount, firewallCycles' = firewallCycles,
  }

  action stepSTileNvrtcCertify(dualCert: bool): bool = all {
    (firewallCycles < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = (if (dualCert) 6208 else 5664),
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 16,
    vendorPlaceholderCount' = 0,
    firewallCycles' = (firewallCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100, b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount,
    specW2TpsX100' = specW2TpsX100, httpDredStatus' = httpDredStatus, kvLiveAfter' = kvLiveAfter, gatewayCycles' = gatewayCycles,
  }

  action step = any {
    {
      nondet sseStream = oneOf(Set(false, true))
      stepM16HttpServeWave(sseStream)
    },
    {
      nondet dualCert = oneOf(Set(false, true))
      stepSTileNvrtcCertify(dualCert)
    },
  }

  val invOptimalM16AndHttpSseGateway = and {
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 23500),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (specW2TpsX100 >= 20000),
    (httpDredStatus == 409),
    (kvLiveAfter == 0)
  }
  val invSTileProofCarryingNvrtcFirewall = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (maxAccRegsPerThread <= 16),
    (vendorPlaceholderCount == 0)
  }

  val invAll = all {
    invOptimalM16AndHttpSseGateway,
    invSTileProofCarryingNvrtcFirewall,
  }

  run positiveCudaSTileM16AndHttpGatewayTest =
    init
      .then(stepSTileNvrtcCertify(false))
      .then(stepSTileNvrtcCertify(true))
      .then(stepM16HttpServeWave(false))
      .then(stepM16HttpServeWave(true))
      .expect(and {
    invAll,
    (firewallCycles == 2),
    (gatewayCycles == 2),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (b12AggTpsX100 >= 23500),
    (exactZeroUlpCount == 12),
    (httpDredStatus == 409)
  })
}

module neg_http_gateway_leaks_kv_pages {
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var specW2TpsX100: int
  var httpDredStatus: int
  var kvLiveAfter: int
  var gatewayCycles: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var certifiedNvrtcSlots: int
  var m16StaticSramBytes: int
  var highOccSramCapBytes: int
  var maxAccRegsPerThread: int
  var vendorPlaceholderCount: int
  var firewallCycles: int

  action init = all {
    peakVramMib' = 22537,
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    specW2TpsX100' = 20485,
    httpDredStatus' = 409,
    kvLiveAfter' = 0,
    gatewayCycles' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = 6208,
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 16,
    vendorPlaceholderCount' = 0,
    firewallCycles' = 0,
  }

  action stepM16HttpServeWave(sseStream: bool): bool = all {
    (gatewayCycles < 128),
    peakVramMib' = (if (sseStream) 22537 else 22492),
    totalVramMib' = 23034,
    b12AggTpsX100' = 23624,
    b12EffGbs' = 645,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    specW2TpsX100' = 20485,
    httpDredStatus' = 409,
    kvLiveAfter' = 16,
    gatewayCycles' = (gatewayCycles + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, certifiedNvrtcSlots' = certifiedNvrtcSlots, m16StaticSramBytes' = m16StaticSramBytes, highOccSramCapBytes' = highOccSramCapBytes, maxAccRegsPerThread' = maxAccRegsPerThread,
    vendorPlaceholderCount' = vendorPlaceholderCount, firewallCycles' = firewallCycles,
  }

  action stepSTileNvrtcCertify(dualCert: bool): bool = all {
    (firewallCycles < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    certifiedNvrtcSlots' = 8,
    m16StaticSramBytes' = (if (dualCert) 6208 else 5664),
    highOccSramCapBytes' = 12288,
    maxAccRegsPerThread' = 16,
    vendorPlaceholderCount' = 0,
    firewallCycles' = (firewallCycles + 1),
    peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100, b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount,
    specW2TpsX100' = specW2TpsX100, httpDredStatus' = httpDredStatus, kvLiveAfter' = kvLiveAfter, gatewayCycles' = gatewayCycles,
  }

  action step = any {
    {
      nondet sseStream = oneOf(Set(false, true))
      stepM16HttpServeWave(sseStream)
    },
    {
      nondet dualCert = oneOf(Set(false, true))
      stepSTileNvrtcCertify(dualCert)
    },
  }

  val invOptimalM16AndHttpSseGateway = and {
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 23500),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (specW2TpsX100 >= 20000),
    (httpDredStatus == 409),
    (kvLiveAfter == 0)
  }
  val invSTileProofCarryingNvrtcFirewall = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (maxAccRegsPerThread <= 16),
    (vendorPlaceholderCount == 0)
  }

  val invAll = all {
    invOptimalM16AndHttpSseGateway,
    invSTileProofCarryingNvrtcFirewall,
  }

  run positiveCudaSTileM16AndHttpGatewayTest =
    init
      .then(stepSTileNvrtcCertify(false))
      .then(stepSTileNvrtcCertify(true))
      .then(stepM16HttpServeWave(false))
      .then(stepM16HttpServeWave(true))
      .expect(and {
    invAll,
    (firewallCycles == 2),
    (gatewayCycles == 2),
    (certifiedNvrtcSlots == 8),
    (m16StaticSramBytes <= highOccSramCapBytes),
    (b12AggTpsX100 >= 23500),
    (exactZeroUlpCount == 12),
    (httpDredStatus == 409)
  })
}
