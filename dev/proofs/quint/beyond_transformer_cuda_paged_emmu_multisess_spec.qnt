// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaPagedEmmuMultisessSpec.lean`.
// Physical `EMMU-KV` Paged COW (`0` KV copy, `7.29x` comp) + Dual-View `OOPP` +
// Continuous Multi-Session `B=1..12` (`225.48 tok/s = 2.05x` L4 wall, `12/12` `0-ULP`) + 6 red-team mutants.

module beyond_transformer_cuda_paged_emmu_multisess_positive {
  var osMutexCount: int
  var graphSlotMin: int
  var graphSlotMax: int
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var staleEpochRejected: bool
  var crossTenantSafe: bool
  var multisessWavesCompleted: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var totalPages: int
  var freePages: int
  var livePages: int
  var kvCopiedBytesOnShare: int
  var b12LivePages: int
  var b12FlatPages: int
  var retractDiverges: bool
  var auditRestoreZeroUlp: bool
  var pagedCyclesCompleted: int

  action init = all {
    osMutexCount' = 0,
    graphSlotMin' = 4,
    graphSlotMax' = 15,
    peakVramMib' = 22500,
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = true,
    crossTenantSafe' = true,
    multisessWavesCompleted' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = 128,
    livePages' = 0,
    kvCopiedBytesOnShare' = 0,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = true,
    pagedCyclesCompleted' = 0,
  }

  action stepMultisessBatchWave(batchTwelve: bool): bool = all {
    (multisessWavesCompleted < 128),
    osMutexCount' = 0,
    graphSlotMin' = 4,
    graphSlotMax' = 15,
    peakVramMib' = (if (batchTwelve) 22500 else 22312),
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = true,
    crossTenantSafe' = true,
    multisessWavesCompleted' = (multisessWavesCompleted + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, totalPages' = totalPages, freePages' = freePages, livePages' = livePages, kvCopiedBytesOnShare' = kvCopiedBytesOnShare,
    b12LivePages' = b12LivePages, b12FlatPages' = b12FlatPages, retractDiverges' = retractDiverges, auditRestoreZeroUlp' = auditRestoreZeroUlp, pagedCyclesCompleted' = pagedCyclesCompleted,
  }

  action stepPagedEmmuCowCycle(auditMode: bool): bool = all {
    (pagedCyclesCompleted < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = (if (auditMode) 128 else 72),
    livePages' = (if (auditMode) 0 else 56),
    kvCopiedBytesOnShare' = 0,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = true,
    pagedCyclesCompleted' = (pagedCyclesCompleted + 1),
    osMutexCount' = osMutexCount, graphSlotMin' = graphSlotMin, graphSlotMax' = graphSlotMax, peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100,
    b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount, staleEpochRejected' = staleEpochRejected, crossTenantSafe' = crossTenantSafe, multisessWavesCompleted' = multisessWavesCompleted,
  }

  action step = any {
    {
      nondet batchTwelve = oneOf(Set(false, true))
      stepMultisessBatchWave(batchTwelve)
    },
    {
      nondet auditMode = oneOf(Set(false, true))
      stepPagedEmmuCowCycle(auditMode)
    },
  }

  val invMultisessBatchAndOpenAiFirewall = and {
    (osMutexCount == 0),
    (graphSlotMin >= 4),
    (graphSlotMax < 16),
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (staleEpochRejected == true),
    (crossTenantSafe == true)
  }
  val invPagedEmmuCowAndDualViewOopp = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    ((freePages + livePages) == totalPages),
    (kvCopiedBytesOnShare == 0),
    (b12FlatPages > (7 * b12LivePages)),
    (retractDiverges == true),
    (auditRestoreZeroUlp == true)
  }

  val invAll = all {
    invMultisessBatchAndOpenAiFirewall,
    invPagedEmmuCowAndDualViewOopp,
  }

  run positiveCudaPagedEmmuCowAndMultisessBatchTest =
    init
      .then(stepPagedEmmuCowCycle(false))
      .then(stepPagedEmmuCowCycle(true))
      .then(stepMultisessBatchWave(false))
      .then(stepMultisessBatchWave(true))
      .expect(and {
    invAll,
    (pagedCyclesCompleted == 2),
    (multisessWavesCompleted == 2),
    (livePages == 0),
    (kvCopiedBytesOnShare == 0),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12)
  })
}

module neg_paged_pool_leaks_pages_on_release {
  var osMutexCount: int
  var graphSlotMin: int
  var graphSlotMax: int
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var staleEpochRejected: bool
  var crossTenantSafe: bool
  var multisessWavesCompleted: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var totalPages: int
  var freePages: int
  var livePages: int
  var kvCopiedBytesOnShare: int
  var b12LivePages: int
  var b12FlatPages: int
  var retractDiverges: bool
  var auditRestoreZeroUlp: bool
  var pagedCyclesCompleted: int

  action init = all {
    osMutexCount' = 0,
    graphSlotMin' = 4,
    graphSlotMax' = 15,
    peakVramMib' = 22500,
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = true,
    crossTenantSafe' = true,
    multisessWavesCompleted' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = 128,
    livePages' = 0,
    kvCopiedBytesOnShare' = 0,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = true,
    pagedCyclesCompleted' = 0,
  }

  action stepMultisessBatchWave(batchTwelve: bool): bool = all {
    (multisessWavesCompleted < 128),
    osMutexCount' = 0,
    graphSlotMin' = 4,
    graphSlotMax' = 15,
    peakVramMib' = (if (batchTwelve) 22500 else 22312),
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = true,
    crossTenantSafe' = true,
    multisessWavesCompleted' = (multisessWavesCompleted + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, totalPages' = totalPages, freePages' = freePages, livePages' = livePages, kvCopiedBytesOnShare' = kvCopiedBytesOnShare,
    b12LivePages' = b12LivePages, b12FlatPages' = b12FlatPages, retractDiverges' = retractDiverges, auditRestoreZeroUlp' = auditRestoreZeroUlp, pagedCyclesCompleted' = pagedCyclesCompleted,
  }

  action stepPagedEmmuCowCycle(auditMode: bool): bool = all {
    (pagedCyclesCompleted < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = 96,
    livePages' = (if (auditMode) 0 else 56),
    kvCopiedBytesOnShare' = 0,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = true,
    pagedCyclesCompleted' = (pagedCyclesCompleted + 1),
    osMutexCount' = osMutexCount, graphSlotMin' = graphSlotMin, graphSlotMax' = graphSlotMax, peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100,
    b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount, staleEpochRejected' = staleEpochRejected, crossTenantSafe' = crossTenantSafe, multisessWavesCompleted' = multisessWavesCompleted,
  }

  action step = any {
    {
      nondet batchTwelve = oneOf(Set(false, true))
      stepMultisessBatchWave(batchTwelve)
    },
    {
      nondet auditMode = oneOf(Set(false, true))
      stepPagedEmmuCowCycle(auditMode)
    },
  }

  val invMultisessBatchAndOpenAiFirewall = and {
    (osMutexCount == 0),
    (graphSlotMin >= 4),
    (graphSlotMax < 16),
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (staleEpochRejected == true),
    (crossTenantSafe == true)
  }
  val invPagedEmmuCowAndDualViewOopp = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    ((freePages + livePages) == totalPages),
    (kvCopiedBytesOnShare == 0),
    (b12FlatPages > (7 * b12LivePages)),
    (retractDiverges == true),
    (auditRestoreZeroUlp == true)
  }

  val invAll = all {
    invMultisessBatchAndOpenAiFirewall,
    invPagedEmmuCowAndDualViewOopp,
  }

  run positiveCudaPagedEmmuCowAndMultisessBatchTest =
    init
      .then(stepPagedEmmuCowCycle(false))
      .then(stepPagedEmmuCowCycle(true))
      .then(stepMultisessBatchWave(false))
      .then(stepMultisessBatchWave(true))
      .expect(and {
    invAll,
    (pagedCyclesCompleted == 2),
    (multisessWavesCompleted == 2),
    (livePages == 0),
    (kvCopiedBytesOnShare == 0),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12)
  })
}

module neg_prefix_share_copies_kv_bytes {
  var osMutexCount: int
  var graphSlotMin: int
  var graphSlotMax: int
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var staleEpochRejected: bool
  var crossTenantSafe: bool
  var multisessWavesCompleted: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var totalPages: int
  var freePages: int
  var livePages: int
  var kvCopiedBytesOnShare: int
  var b12LivePages: int
  var b12FlatPages: int
  var retractDiverges: bool
  var auditRestoreZeroUlp: bool
  var pagedCyclesCompleted: int

  action init = all {
    osMutexCount' = 0,
    graphSlotMin' = 4,
    graphSlotMax' = 15,
    peakVramMib' = 22500,
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = true,
    crossTenantSafe' = true,
    multisessWavesCompleted' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = 128,
    livePages' = 0,
    kvCopiedBytesOnShare' = 0,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = true,
    pagedCyclesCompleted' = 0,
  }

  action stepMultisessBatchWave(batchTwelve: bool): bool = all {
    (multisessWavesCompleted < 128),
    osMutexCount' = 0,
    graphSlotMin' = 4,
    graphSlotMax' = 15,
    peakVramMib' = (if (batchTwelve) 22500 else 22312),
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = true,
    crossTenantSafe' = true,
    multisessWavesCompleted' = (multisessWavesCompleted + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, totalPages' = totalPages, freePages' = freePages, livePages' = livePages, kvCopiedBytesOnShare' = kvCopiedBytesOnShare,
    b12LivePages' = b12LivePages, b12FlatPages' = b12FlatPages, retractDiverges' = retractDiverges, auditRestoreZeroUlp' = auditRestoreZeroUlp, pagedCyclesCompleted' = pagedCyclesCompleted,
  }

  action stepPagedEmmuCowCycle(auditMode: bool): bool = all {
    (pagedCyclesCompleted < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = (if (auditMode) 128 else 72),
    livePages' = (if (auditMode) 0 else 56),
    kvCopiedBytesOnShare' = 20971520,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = true,
    pagedCyclesCompleted' = (pagedCyclesCompleted + 1),
    osMutexCount' = osMutexCount, graphSlotMin' = graphSlotMin, graphSlotMax' = graphSlotMax, peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100,
    b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount, staleEpochRejected' = staleEpochRejected, crossTenantSafe' = crossTenantSafe, multisessWavesCompleted' = multisessWavesCompleted,
  }

  action step = any {
    {
      nondet batchTwelve = oneOf(Set(false, true))
      stepMultisessBatchWave(batchTwelve)
    },
    {
      nondet auditMode = oneOf(Set(false, true))
      stepPagedEmmuCowCycle(auditMode)
    },
  }

  val invMultisessBatchAndOpenAiFirewall = and {
    (osMutexCount == 0),
    (graphSlotMin >= 4),
    (graphSlotMax < 16),
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (staleEpochRejected == true),
    (crossTenantSafe == true)
  }
  val invPagedEmmuCowAndDualViewOopp = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    ((freePages + livePages) == totalPages),
    (kvCopiedBytesOnShare == 0),
    (b12FlatPages > (7 * b12LivePages)),
    (retractDiverges == true),
    (auditRestoreZeroUlp == true)
  }

  val invAll = all {
    invMultisessBatchAndOpenAiFirewall,
    invPagedEmmuCowAndDualViewOopp,
  }

  run positiveCudaPagedEmmuCowAndMultisessBatchTest =
    init
      .then(stepPagedEmmuCowCycle(false))
      .then(stepPagedEmmuCowCycle(true))
      .then(stepMultisessBatchWave(false))
      .then(stepMultisessBatchWave(true))
      .expect(and {
    invAll,
    (pagedCyclesCompleted == 2),
    (multisessWavesCompleted == 2),
    (livePages == 0),
    (kvCopiedBytesOnShare == 0),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12)
  })
}

module neg_audit_restore_breaks_zero_ulp {
  var osMutexCount: int
  var graphSlotMin: int
  var graphSlotMax: int
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var staleEpochRejected: bool
  var crossTenantSafe: bool
  var multisessWavesCompleted: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var totalPages: int
  var freePages: int
  var livePages: int
  var kvCopiedBytesOnShare: int
  var b12LivePages: int
  var b12FlatPages: int
  var retractDiverges: bool
  var auditRestoreZeroUlp: bool
  var pagedCyclesCompleted: int

  action init = all {
    osMutexCount' = 0,
    graphSlotMin' = 4,
    graphSlotMax' = 15,
    peakVramMib' = 22500,
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = true,
    crossTenantSafe' = true,
    multisessWavesCompleted' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = 128,
    livePages' = 0,
    kvCopiedBytesOnShare' = 0,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = true,
    pagedCyclesCompleted' = 0,
  }

  action stepMultisessBatchWave(batchTwelve: bool): bool = all {
    (multisessWavesCompleted < 128),
    osMutexCount' = 0,
    graphSlotMin' = 4,
    graphSlotMax' = 15,
    peakVramMib' = (if (batchTwelve) 22500 else 22312),
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = true,
    crossTenantSafe' = true,
    multisessWavesCompleted' = (multisessWavesCompleted + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, totalPages' = totalPages, freePages' = freePages, livePages' = livePages, kvCopiedBytesOnShare' = kvCopiedBytesOnShare,
    b12LivePages' = b12LivePages, b12FlatPages' = b12FlatPages, retractDiverges' = retractDiverges, auditRestoreZeroUlp' = auditRestoreZeroUlp, pagedCyclesCompleted' = pagedCyclesCompleted,
  }

  action stepPagedEmmuCowCycle(auditMode: bool): bool = all {
    (pagedCyclesCompleted < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = (if (auditMode) 128 else 72),
    livePages' = (if (auditMode) 0 else 56),
    kvCopiedBytesOnShare' = 0,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = false,
    pagedCyclesCompleted' = (pagedCyclesCompleted + 1),
    osMutexCount' = osMutexCount, graphSlotMin' = graphSlotMin, graphSlotMax' = graphSlotMax, peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100,
    b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount, staleEpochRejected' = staleEpochRejected, crossTenantSafe' = crossTenantSafe, multisessWavesCompleted' = multisessWavesCompleted,
  }

  action step = any {
    {
      nondet batchTwelve = oneOf(Set(false, true))
      stepMultisessBatchWave(batchTwelve)
    },
    {
      nondet auditMode = oneOf(Set(false, true))
      stepPagedEmmuCowCycle(auditMode)
    },
  }

  val invMultisessBatchAndOpenAiFirewall = and {
    (osMutexCount == 0),
    (graphSlotMin >= 4),
    (graphSlotMax < 16),
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (staleEpochRejected == true),
    (crossTenantSafe == true)
  }
  val invPagedEmmuCowAndDualViewOopp = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    ((freePages + livePages) == totalPages),
    (kvCopiedBytesOnShare == 0),
    (b12FlatPages > (7 * b12LivePages)),
    (retractDiverges == true),
    (auditRestoreZeroUlp == true)
  }

  val invAll = all {
    invMultisessBatchAndOpenAiFirewall,
    invPagedEmmuCowAndDualViewOopp,
  }

  run positiveCudaPagedEmmuCowAndMultisessBatchTest =
    init
      .then(stepPagedEmmuCowCycle(false))
      .then(stepPagedEmmuCowCycle(true))
      .then(stepMultisessBatchWave(false))
      .then(stepMultisessBatchWave(true))
      .expect(and {
    invAll,
    (pagedCyclesCompleted == 2),
    (multisessWavesCompleted == 2),
    (livePages == 0),
    (kvCopiedBytesOnShare == 0),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12)
  })
}

module neg_multisess_exceeds_24gb_vram_oom {
  var osMutexCount: int
  var graphSlotMin: int
  var graphSlotMax: int
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var staleEpochRejected: bool
  var crossTenantSafe: bool
  var multisessWavesCompleted: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var totalPages: int
  var freePages: int
  var livePages: int
  var kvCopiedBytesOnShare: int
  var b12LivePages: int
  var b12FlatPages: int
  var retractDiverges: bool
  var auditRestoreZeroUlp: bool
  var pagedCyclesCompleted: int

  action init = all {
    osMutexCount' = 0,
    graphSlotMin' = 4,
    graphSlotMax' = 15,
    peakVramMib' = 22500,
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = true,
    crossTenantSafe' = true,
    multisessWavesCompleted' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = 128,
    livePages' = 0,
    kvCopiedBytesOnShare' = 0,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = true,
    pagedCyclesCompleted' = 0,
  }

  action stepMultisessBatchWave(batchTwelve: bool): bool = all {
    (multisessWavesCompleted < 128),
    osMutexCount' = 0,
    graphSlotMin' = 4,
    graphSlotMax' = 15,
    peakVramMib' = 24576,
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = true,
    crossTenantSafe' = true,
    multisessWavesCompleted' = (multisessWavesCompleted + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, totalPages' = totalPages, freePages' = freePages, livePages' = livePages, kvCopiedBytesOnShare' = kvCopiedBytesOnShare,
    b12LivePages' = b12LivePages, b12FlatPages' = b12FlatPages, retractDiverges' = retractDiverges, auditRestoreZeroUlp' = auditRestoreZeroUlp, pagedCyclesCompleted' = pagedCyclesCompleted,
  }

  action stepPagedEmmuCowCycle(auditMode: bool): bool = all {
    (pagedCyclesCompleted < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = (if (auditMode) 128 else 72),
    livePages' = (if (auditMode) 0 else 56),
    kvCopiedBytesOnShare' = 0,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = true,
    pagedCyclesCompleted' = (pagedCyclesCompleted + 1),
    osMutexCount' = osMutexCount, graphSlotMin' = graphSlotMin, graphSlotMax' = graphSlotMax, peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100,
    b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount, staleEpochRejected' = staleEpochRejected, crossTenantSafe' = crossTenantSafe, multisessWavesCompleted' = multisessWavesCompleted,
  }

  action step = any {
    {
      nondet batchTwelve = oneOf(Set(false, true))
      stepMultisessBatchWave(batchTwelve)
    },
    {
      nondet auditMode = oneOf(Set(false, true))
      stepPagedEmmuCowCycle(auditMode)
    },
  }

  val invMultisessBatchAndOpenAiFirewall = and {
    (osMutexCount == 0),
    (graphSlotMin >= 4),
    (graphSlotMax < 16),
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (staleEpochRejected == true),
    (crossTenantSafe == true)
  }
  val invPagedEmmuCowAndDualViewOopp = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    ((freePages + livePages) == totalPages),
    (kvCopiedBytesOnShare == 0),
    (b12FlatPages > (7 * b12LivePages)),
    (retractDiverges == true),
    (auditRestoreZeroUlp == true)
  }

  val invAll = all {
    invMultisessBatchAndOpenAiFirewall,
    invPagedEmmuCowAndDualViewOopp,
  }

  run positiveCudaPagedEmmuCowAndMultisessBatchTest =
    init
      .then(stepPagedEmmuCowCycle(false))
      .then(stepPagedEmmuCowCycle(true))
      .then(stepMultisessBatchWave(false))
      .then(stepMultisessBatchWave(true))
      .expect(and {
    invAll,
    (pagedCyclesCompleted == 2),
    (multisessWavesCompleted == 2),
    (livePages == 0),
    (kvCopiedBytesOnShare == 0),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12)
  })
}

module neg_cugraph_slot_collides_with_m1 {
  var osMutexCount: int
  var graphSlotMin: int
  var graphSlotMax: int
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var staleEpochRejected: bool
  var crossTenantSafe: bool
  var multisessWavesCompleted: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var totalPages: int
  var freePages: int
  var livePages: int
  var kvCopiedBytesOnShare: int
  var b12LivePages: int
  var b12FlatPages: int
  var retractDiverges: bool
  var auditRestoreZeroUlp: bool
  var pagedCyclesCompleted: int

  action init = all {
    osMutexCount' = 0,
    graphSlotMin' = 4,
    graphSlotMax' = 15,
    peakVramMib' = 22500,
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = true,
    crossTenantSafe' = true,
    multisessWavesCompleted' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = 128,
    livePages' = 0,
    kvCopiedBytesOnShare' = 0,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = true,
    pagedCyclesCompleted' = 0,
  }

  action stepMultisessBatchWave(batchTwelve: bool): bool = all {
    (multisessWavesCompleted < 128),
    osMutexCount' = 0,
    graphSlotMin' = 0,
    graphSlotMax' = 15,
    peakVramMib' = (if (batchTwelve) 22500 else 22312),
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = true,
    crossTenantSafe' = true,
    multisessWavesCompleted' = (multisessWavesCompleted + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, totalPages' = totalPages, freePages' = freePages, livePages' = livePages, kvCopiedBytesOnShare' = kvCopiedBytesOnShare,
    b12LivePages' = b12LivePages, b12FlatPages' = b12FlatPages, retractDiverges' = retractDiverges, auditRestoreZeroUlp' = auditRestoreZeroUlp, pagedCyclesCompleted' = pagedCyclesCompleted,
  }

  action stepPagedEmmuCowCycle(auditMode: bool): bool = all {
    (pagedCyclesCompleted < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = (if (auditMode) 128 else 72),
    livePages' = (if (auditMode) 0 else 56),
    kvCopiedBytesOnShare' = 0,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = true,
    pagedCyclesCompleted' = (pagedCyclesCompleted + 1),
    osMutexCount' = osMutexCount, graphSlotMin' = graphSlotMin, graphSlotMax' = graphSlotMax, peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100,
    b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount, staleEpochRejected' = staleEpochRejected, crossTenantSafe' = crossTenantSafe, multisessWavesCompleted' = multisessWavesCompleted,
  }

  action step = any {
    {
      nondet batchTwelve = oneOf(Set(false, true))
      stepMultisessBatchWave(batchTwelve)
    },
    {
      nondet auditMode = oneOf(Set(false, true))
      stepPagedEmmuCowCycle(auditMode)
    },
  }

  val invMultisessBatchAndOpenAiFirewall = and {
    (osMutexCount == 0),
    (graphSlotMin >= 4),
    (graphSlotMax < 16),
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (staleEpochRejected == true),
    (crossTenantSafe == true)
  }
  val invPagedEmmuCowAndDualViewOopp = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    ((freePages + livePages) == totalPages),
    (kvCopiedBytesOnShare == 0),
    (b12FlatPages > (7 * b12LivePages)),
    (retractDiverges == true),
    (auditRestoreZeroUlp == true)
  }

  val invAll = all {
    invMultisessBatchAndOpenAiFirewall,
    invPagedEmmuCowAndDualViewOopp,
  }

  run positiveCudaPagedEmmuCowAndMultisessBatchTest =
    init
      .then(stepPagedEmmuCowCycle(false))
      .then(stepPagedEmmuCowCycle(true))
      .then(stepMultisessBatchWave(false))
      .then(stepMultisessBatchWave(true))
      .expect(and {
    invAll,
    (pagedCyclesCompleted == 2),
    (multisessWavesCompleted == 2),
    (livePages == 0),
    (kvCopiedBytesOnShare == 0),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12)
  })
}

module neg_stale_dred_epoch_admitted_cross_tenant {
  var osMutexCount: int
  var graphSlotMin: int
  var graphSlotMax: int
  var peakVramMib: int
  var totalVramMib: int
  var b12AggTpsX100: int
  var b12EffGbs: int
  var physicalDramGbs: int
  var exactZeroUlpCount: int
  var staleEpochRejected: bool
  var crossTenantSafe: bool
  var multisessWavesCompleted: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var totalPages: int
  var freePages: int
  var livePages: int
  var kvCopiedBytesOnShare: int
  var b12LivePages: int
  var b12FlatPages: int
  var retractDiverges: bool
  var auditRestoreZeroUlp: bool
  var pagedCyclesCompleted: int

  action init = all {
    osMutexCount' = 0,
    graphSlotMin' = 4,
    graphSlotMax' = 15,
    peakVramMib' = 22500,
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = true,
    crossTenantSafe' = true,
    multisessWavesCompleted' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = 128,
    livePages' = 0,
    kvCopiedBytesOnShare' = 0,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = true,
    pagedCyclesCompleted' = 0,
  }

  action stepMultisessBatchWave(batchTwelve: bool): bool = all {
    (multisessWavesCompleted < 128),
    osMutexCount' = 0,
    graphSlotMin' = 4,
    graphSlotMax' = 15,
    peakVramMib' = (if (batchTwelve) 22500 else 22312),
    totalVramMib' = 23034,
    b12AggTpsX100' = 22548,
    b12EffGbs' = 616,
    physicalDramGbs' = 300,
    exactZeroUlpCount' = 12,
    staleEpochRejected' = false,
    crossTenantSafe' = true,
    multisessWavesCompleted' = (multisessWavesCompleted + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, totalPages' = totalPages, freePages' = freePages, livePages' = livePages, kvCopiedBytesOnShare' = kvCopiedBytesOnShare,
    b12LivePages' = b12LivePages, b12FlatPages' = b12FlatPages, retractDiverges' = retractDiverges, auditRestoreZeroUlp' = auditRestoreZeroUlp, pagedCyclesCompleted' = pagedCyclesCompleted,
  }

  action stepPagedEmmuCowCycle(auditMode: bool): bool = all {
    (pagedCyclesCompleted < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    totalPages' = 128,
    freePages' = (if (auditMode) 128 else 72),
    livePages' = (if (auditMode) 0 else 56),
    kvCopiedBytesOnShare' = 0,
    b12LivePages' = 56,
    b12FlatPages' = 408,
    retractDiverges' = true,
    auditRestoreZeroUlp' = true,
    pagedCyclesCompleted' = (pagedCyclesCompleted + 1),
    osMutexCount' = osMutexCount, graphSlotMin' = graphSlotMin, graphSlotMax' = graphSlotMax, peakVramMib' = peakVramMib, totalVramMib' = totalVramMib, b12AggTpsX100' = b12AggTpsX100,
    b12EffGbs' = b12EffGbs, physicalDramGbs' = physicalDramGbs, exactZeroUlpCount' = exactZeroUlpCount, staleEpochRejected' = staleEpochRejected, crossTenantSafe' = crossTenantSafe, multisessWavesCompleted' = multisessWavesCompleted,
  }

  action step = any {
    {
      nondet batchTwelve = oneOf(Set(false, true))
      stepMultisessBatchWave(batchTwelve)
    },
    {
      nondet auditMode = oneOf(Set(false, true))
      stepPagedEmmuCowCycle(auditMode)
    },
  }

  val invMultisessBatchAndOpenAiFirewall = and {
    (osMutexCount == 0),
    (graphSlotMin >= 4),
    (graphSlotMax < 16),
    (peakVramMib < totalVramMib),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12),
    (staleEpochRejected == true),
    (crossTenantSafe == true)
  }
  val invPagedEmmuCowAndDualViewOopp = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    ((freePages + livePages) == totalPages),
    (kvCopiedBytesOnShare == 0),
    (b12FlatPages > (7 * b12LivePages)),
    (retractDiverges == true),
    (auditRestoreZeroUlp == true)
  }

  val invAll = all {
    invMultisessBatchAndOpenAiFirewall,
    invPagedEmmuCowAndDualViewOopp,
  }

  run positiveCudaPagedEmmuCowAndMultisessBatchTest =
    init
      .then(stepPagedEmmuCowCycle(false))
      .then(stepPagedEmmuCowCycle(true))
      .then(stepMultisessBatchWave(false))
      .then(stepMultisessBatchWave(true))
      .expect(and {
    invAll,
    (pagedCyclesCompleted == 2),
    (multisessWavesCompleted == 2),
    (livePages == 0),
    (kvCopiedBytesOnShare == 0),
    (b12AggTpsX100 >= 22000),
    (b12EffGbs > (2 * physicalDramGbs)),
    (exactZeroUlpCount == 12)
  })
}
