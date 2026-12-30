// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaZeroReplayOverVramSpec.lean`.
// POO-unified Zero-Replay Multi-Slot GDN Rollback + Batched VCE-2 + Over-VRAM Async
// Double-Buffer Shannon Streaming + 6 kernel-checked red-team delta mutants.

module beyond_transformer_cuda_zero_replay_overvram_positive {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var physicalVramMib: int
  var usableVramMib: int
  var peakVramMib: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var replayDispatches: int
  var dupWeightBytes: int
  var legacyReplayUs: int
  var partialRejectUs: int
  var denseWaveUs: int
  var batchedVce2WaveUs: int
  var zeroUlpParity: bool
  var completedZeroReplayWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 4581,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 37191,
    kvRollbackUs' = 0,
    completedOverVramWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 0,
    dupWeightBytes' = 0,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = true,
    completedZeroReplayWaves' = 0,
  }

  action stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode: bool): bool = all {
    (completedOverVramWaves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 4581,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 37191,
    kvRollbackUs' = 0,
    completedOverVramWaves' = (completedOverVramWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, replayDispatches' = replayDispatches, dupWeightBytes' = dupWeightBytes, legacyReplayUs' = legacyReplayUs, partialRejectUs' = partialRejectUs,
    denseWaveUs' = denseWaveUs, batchedVce2WaveUs' = batchedVce2WaveUs, zeroUlpParity' = zeroUlpParity, completedZeroReplayWaves' = completedZeroReplayWaves,
  }

  action stepZeroReplayGdnAndBatchedVce2(injectPartialReject: bool): bool = all {
    (completedZeroReplayWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 0,
    dupWeightBytes' = 0,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = true,
    completedZeroReplayWaves' = (completedZeroReplayWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, physicalVramMib' = physicalVramMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramWaves' = completedOverVramWaves,
  }

  action step = any {
    {
      nondet pureTwoSlabMode = oneOf(Set(false, true))
      stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode)
    },
    {
      nondet injectPartialReject = oneOf(Set(false, true))
      stepZeroReplayGdnAndBatchedVce2(injectPartialReject)
    },
  }

  val invOverVramAsyncShannonSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (modelBytesMib > physicalVramMib),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs),
    (kvRollbackUs == 0),
    (completedOverVramWaves >= 0)
  }
  val invZeroReplayGdnAndBatchedVce2Safety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (replayDispatches == 0),
    (dupWeightBytes == 0),
    (partialRejectUs < legacyReplayUs),
    (batchedVce2WaveUs < denseWaveUs),
    (zeroUlpParity == true),
    (completedZeroReplayWaves >= 0)
  }

  val invAll = all {
    invOverVramAsyncShannonSafety,
    invZeroReplayGdnAndBatchedVce2Safety,
  }

  run positiveBeyondTransformerCudaZeroReplayOverVramLifecycleTest =
    init
      .then(stepZeroReplayGdnAndBatchedVce2(false))
      .then(stepZeroReplayGdnAndBatchedVce2(true))
      .then(stepOverVramAsyncDoubleBufferWave(false))
      .then(stepOverVramAsyncDoubleBufferWave(true))
      .expect(and {
    invAll,
    (completedZeroReplayWaves == 2),
    (completedOverVramWaves == 2),
    (replayDispatches == 0),
    (batchedVce2WaveUs < denseWaveUs),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs)
  })
}

module neg_zero_replay_triggers_layer_replay {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var physicalVramMib: int
  var usableVramMib: int
  var peakVramMib: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var replayDispatches: int
  var dupWeightBytes: int
  var legacyReplayUs: int
  var partialRejectUs: int
  var denseWaveUs: int
  var batchedVce2WaveUs: int
  var zeroUlpParity: bool
  var completedZeroReplayWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 4581,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 37191,
    kvRollbackUs' = 0,
    completedOverVramWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 0,
    dupWeightBytes' = 0,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = true,
    completedZeroReplayWaves' = 0,
  }

  action stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode: bool): bool = all {
    (completedOverVramWaves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 4581,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 37191,
    kvRollbackUs' = 0,
    completedOverVramWaves' = (completedOverVramWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, replayDispatches' = replayDispatches, dupWeightBytes' = dupWeightBytes, legacyReplayUs' = legacyReplayUs, partialRejectUs' = partialRejectUs,
    denseWaveUs' = denseWaveUs, batchedVce2WaveUs' = batchedVce2WaveUs, zeroUlpParity' = zeroUlpParity, completedZeroReplayWaves' = completedZeroReplayWaves,
  }

  action stepZeroReplayGdnAndBatchedVce2(injectPartialReject: bool): bool = all {
    (completedZeroReplayWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 40,
    dupWeightBytes' = 0,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = true,
    completedZeroReplayWaves' = (completedZeroReplayWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, physicalVramMib' = physicalVramMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramWaves' = completedOverVramWaves,
  }

  action step = any {
    {
      nondet pureTwoSlabMode = oneOf(Set(false, true))
      stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode)
    },
    {
      nondet injectPartialReject = oneOf(Set(false, true))
      stepZeroReplayGdnAndBatchedVce2(injectPartialReject)
    },
  }

  val invOverVramAsyncShannonSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (modelBytesMib > physicalVramMib),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs),
    (kvRollbackUs == 0),
    (completedOverVramWaves >= 0)
  }
  val invZeroReplayGdnAndBatchedVce2Safety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (replayDispatches == 0),
    (dupWeightBytes == 0),
    (partialRejectUs < legacyReplayUs),
    (batchedVce2WaveUs < denseWaveUs),
    (zeroUlpParity == true),
    (completedZeroReplayWaves >= 0)
  }

  val invAll = all {
    invOverVramAsyncShannonSafety,
    invZeroReplayGdnAndBatchedVce2Safety,
  }

  run positiveBeyondTransformerCudaZeroReplayOverVramLifecycleTest =
    init
      .then(stepZeroReplayGdnAndBatchedVce2(false))
      .then(stepZeroReplayGdnAndBatchedVce2(true))
      .then(stepOverVramAsyncDoubleBufferWave(false))
      .then(stepOverVramAsyncDoubleBufferWave(true))
      .expect(and {
    invAll,
    (completedZeroReplayWaves == 2),
    (completedOverVramWaves == 2),
    (replayDispatches == 0),
    (batchedVce2WaveUs < denseWaveUs),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs)
  })
}

module neg_zero_replay_corrupts_gdn_parity {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var physicalVramMib: int
  var usableVramMib: int
  var peakVramMib: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var replayDispatches: int
  var dupWeightBytes: int
  var legacyReplayUs: int
  var partialRejectUs: int
  var denseWaveUs: int
  var batchedVce2WaveUs: int
  var zeroUlpParity: bool
  var completedZeroReplayWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 4581,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 37191,
    kvRollbackUs' = 0,
    completedOverVramWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 0,
    dupWeightBytes' = 0,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = true,
    completedZeroReplayWaves' = 0,
  }

  action stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode: bool): bool = all {
    (completedOverVramWaves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 4581,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 37191,
    kvRollbackUs' = 0,
    completedOverVramWaves' = (completedOverVramWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, replayDispatches' = replayDispatches, dupWeightBytes' = dupWeightBytes, legacyReplayUs' = legacyReplayUs, partialRejectUs' = partialRejectUs,
    denseWaveUs' = denseWaveUs, batchedVce2WaveUs' = batchedVce2WaveUs, zeroUlpParity' = zeroUlpParity, completedZeroReplayWaves' = completedZeroReplayWaves,
  }

  action stepZeroReplayGdnAndBatchedVce2(injectPartialReject: bool): bool = all {
    (completedZeroReplayWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 0,
    dupWeightBytes' = 0,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = false,
    completedZeroReplayWaves' = (completedZeroReplayWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, physicalVramMib' = physicalVramMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramWaves' = completedOverVramWaves,
  }

  action step = any {
    {
      nondet pureTwoSlabMode = oneOf(Set(false, true))
      stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode)
    },
    {
      nondet injectPartialReject = oneOf(Set(false, true))
      stepZeroReplayGdnAndBatchedVce2(injectPartialReject)
    },
  }

  val invOverVramAsyncShannonSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (modelBytesMib > physicalVramMib),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs),
    (kvRollbackUs == 0),
    (completedOverVramWaves >= 0)
  }
  val invZeroReplayGdnAndBatchedVce2Safety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (replayDispatches == 0),
    (dupWeightBytes == 0),
    (partialRejectUs < legacyReplayUs),
    (batchedVce2WaveUs < denseWaveUs),
    (zeroUlpParity == true),
    (completedZeroReplayWaves >= 0)
  }

  val invAll = all {
    invOverVramAsyncShannonSafety,
    invZeroReplayGdnAndBatchedVce2Safety,
  }

  run positiveBeyondTransformerCudaZeroReplayOverVramLifecycleTest =
    init
      .then(stepZeroReplayGdnAndBatchedVce2(false))
      .then(stepZeroReplayGdnAndBatchedVce2(true))
      .then(stepOverVramAsyncDoubleBufferWave(false))
      .then(stepOverVramAsyncDoubleBufferWave(true))
      .expect(and {
    invAll,
    (completedZeroReplayWaves == 2),
    (completedOverVramWaves == 2),
    (replayDispatches == 0),
    (batchedVce2WaveUs < denseWaveUs),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs)
  })
}

module neg_batched_vce2_duplicates_weight_vram {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var physicalVramMib: int
  var usableVramMib: int
  var peakVramMib: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var replayDispatches: int
  var dupWeightBytes: int
  var legacyReplayUs: int
  var partialRejectUs: int
  var denseWaveUs: int
  var batchedVce2WaveUs: int
  var zeroUlpParity: bool
  var completedZeroReplayWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 4581,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 37191,
    kvRollbackUs' = 0,
    completedOverVramWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 0,
    dupWeightBytes' = 0,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = true,
    completedZeroReplayWaves' = 0,
  }

  action stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode: bool): bool = all {
    (completedOverVramWaves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 4581,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 37191,
    kvRollbackUs' = 0,
    completedOverVramWaves' = (completedOverVramWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, replayDispatches' = replayDispatches, dupWeightBytes' = dupWeightBytes, legacyReplayUs' = legacyReplayUs, partialRejectUs' = partialRejectUs,
    denseWaveUs' = denseWaveUs, batchedVce2WaveUs' = batchedVce2WaveUs, zeroUlpParity' = zeroUlpParity, completedZeroReplayWaves' = completedZeroReplayWaves,
  }

  action stepZeroReplayGdnAndBatchedVce2(injectPartialReject: bool): bool = all {
    (completedZeroReplayWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 0,
    dupWeightBytes' = 417000000,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = true,
    completedZeroReplayWaves' = (completedZeroReplayWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, physicalVramMib' = physicalVramMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramWaves' = completedOverVramWaves,
  }

  action step = any {
    {
      nondet pureTwoSlabMode = oneOf(Set(false, true))
      stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode)
    },
    {
      nondet injectPartialReject = oneOf(Set(false, true))
      stepZeroReplayGdnAndBatchedVce2(injectPartialReject)
    },
  }

  val invOverVramAsyncShannonSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (modelBytesMib > physicalVramMib),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs),
    (kvRollbackUs == 0),
    (completedOverVramWaves >= 0)
  }
  val invZeroReplayGdnAndBatchedVce2Safety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (replayDispatches == 0),
    (dupWeightBytes == 0),
    (partialRejectUs < legacyReplayUs),
    (batchedVce2WaveUs < denseWaveUs),
    (zeroUlpParity == true),
    (completedZeroReplayWaves >= 0)
  }

  val invAll = all {
    invOverVramAsyncShannonSafety,
    invZeroReplayGdnAndBatchedVce2Safety,
  }

  run positiveBeyondTransformerCudaZeroReplayOverVramLifecycleTest =
    init
      .then(stepZeroReplayGdnAndBatchedVce2(false))
      .then(stepZeroReplayGdnAndBatchedVce2(true))
      .then(stepOverVramAsyncDoubleBufferWave(false))
      .then(stepOverVramAsyncDoubleBufferWave(true))
      .expect(and {
    invAll,
    (completedZeroReplayWaves == 2),
    (completedOverVramWaves == 2),
    (replayDispatches == 0),
    (batchedVce2WaveUs < denseWaveUs),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs)
  })
}

module neg_overvram_peak_exceeds_usable_vram {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var physicalVramMib: int
  var usableVramMib: int
  var peakVramMib: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var replayDispatches: int
  var dupWeightBytes: int
  var legacyReplayUs: int
  var partialRejectUs: int
  var denseWaveUs: int
  var batchedVce2WaveUs: int
  var zeroUlpParity: bool
  var completedZeroReplayWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 4581,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 37191,
    kvRollbackUs' = 0,
    completedOverVramWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 0,
    dupWeightBytes' = 0,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = true,
    completedZeroReplayWaves' = 0,
  }

  action stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode: bool): bool = all {
    (completedOverVramWaves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 39800,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 37191,
    kvRollbackUs' = 0,
    completedOverVramWaves' = (completedOverVramWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, replayDispatches' = replayDispatches, dupWeightBytes' = dupWeightBytes, legacyReplayUs' = legacyReplayUs, partialRejectUs' = partialRejectUs,
    denseWaveUs' = denseWaveUs, batchedVce2WaveUs' = batchedVce2WaveUs, zeroUlpParity' = zeroUlpParity, completedZeroReplayWaves' = completedZeroReplayWaves,
  }

  action stepZeroReplayGdnAndBatchedVce2(injectPartialReject: bool): bool = all {
    (completedZeroReplayWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 0,
    dupWeightBytes' = 0,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = true,
    completedZeroReplayWaves' = (completedZeroReplayWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, physicalVramMib' = physicalVramMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramWaves' = completedOverVramWaves,
  }

  action step = any {
    {
      nondet pureTwoSlabMode = oneOf(Set(false, true))
      stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode)
    },
    {
      nondet injectPartialReject = oneOf(Set(false, true))
      stepZeroReplayGdnAndBatchedVce2(injectPartialReject)
    },
  }

  val invOverVramAsyncShannonSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (modelBytesMib > physicalVramMib),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs),
    (kvRollbackUs == 0),
    (completedOverVramWaves >= 0)
  }
  val invZeroReplayGdnAndBatchedVce2Safety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (replayDispatches == 0),
    (dupWeightBytes == 0),
    (partialRejectUs < legacyReplayUs),
    (batchedVce2WaveUs < denseWaveUs),
    (zeroUlpParity == true),
    (completedZeroReplayWaves >= 0)
  }

  val invAll = all {
    invOverVramAsyncShannonSafety,
    invZeroReplayGdnAndBatchedVce2Safety,
  }

  run positiveBeyondTransformerCudaZeroReplayOverVramLifecycleTest =
    init
      .then(stepZeroReplayGdnAndBatchedVce2(false))
      .then(stepZeroReplayGdnAndBatchedVce2(true))
      .then(stepOverVramAsyncDoubleBufferWave(false))
      .then(stepOverVramAsyncDoubleBufferWave(true))
      .expect(and {
    invAll,
    (completedZeroReplayWaves == 2),
    (completedOverVramWaves == 2),
    (replayDispatches == 0),
    (batchedVce2WaveUs < denseWaveUs),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs)
  })
}

module neg_overvram_trapped_under_pcie_wall {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var physicalVramMib: int
  var usableVramMib: int
  var peakVramMib: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var replayDispatches: int
  var dupWeightBytes: int
  var legacyReplayUs: int
  var partialRejectUs: int
  var denseWaveUs: int
  var batchedVce2WaveUs: int
  var zeroUlpParity: bool
  var completedZeroReplayWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 4581,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 37191,
    kvRollbackUs' = 0,
    completedOverVramWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 0,
    dupWeightBytes' = 0,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = true,
    completedZeroReplayWaves' = 0,
  }

  action stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode: bool): bool = all {
    (completedOverVramWaves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 4581,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 4500,
    kvRollbackUs' = 0,
    completedOverVramWaves' = (completedOverVramWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, replayDispatches' = replayDispatches, dupWeightBytes' = dupWeightBytes, legacyReplayUs' = legacyReplayUs, partialRejectUs' = partialRejectUs,
    denseWaveUs' = denseWaveUs, batchedVce2WaveUs' = batchedVce2WaveUs, zeroUlpParity' = zeroUlpParity, completedZeroReplayWaves' = completedZeroReplayWaves,
  }

  action stepZeroReplayGdnAndBatchedVce2(injectPartialReject: bool): bool = all {
    (completedZeroReplayWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 0,
    dupWeightBytes' = 0,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = true,
    completedZeroReplayWaves' = (completedZeroReplayWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, physicalVramMib' = physicalVramMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramWaves' = completedOverVramWaves,
  }

  action step = any {
    {
      nondet pureTwoSlabMode = oneOf(Set(false, true))
      stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode)
    },
    {
      nondet injectPartialReject = oneOf(Set(false, true))
      stepZeroReplayGdnAndBatchedVce2(injectPartialReject)
    },
  }

  val invOverVramAsyncShannonSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (modelBytesMib > physicalVramMib),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs),
    (kvRollbackUs == 0),
    (completedOverVramWaves >= 0)
  }
  val invZeroReplayGdnAndBatchedVce2Safety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (replayDispatches == 0),
    (dupWeightBytes == 0),
    (partialRejectUs < legacyReplayUs),
    (batchedVce2WaveUs < denseWaveUs),
    (zeroUlpParity == true),
    (completedZeroReplayWaves >= 0)
  }

  val invAll = all {
    invOverVramAsyncShannonSafety,
    invZeroReplayGdnAndBatchedVce2Safety,
  }

  run positiveBeyondTransformerCudaZeroReplayOverVramLifecycleTest =
    init
      .then(stepZeroReplayGdnAndBatchedVce2(false))
      .then(stepZeroReplayGdnAndBatchedVce2(true))
      .then(stepOverVramAsyncDoubleBufferWave(false))
      .then(stepOverVramAsyncDoubleBufferWave(true))
      .expect(and {
    invAll,
    (completedZeroReplayWaves == 2),
    (completedOverVramWaves == 2),
    (replayDispatches == 0),
    (batchedVce2WaveUs < denseWaveUs),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs)
  })
}

module neg_overvram_flash_attention_pollution {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var physicalVramMib: int
  var usableVramMib: int
  var peakVramMib: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramWaves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var replayDispatches: int
  var dupWeightBytes: int
  var legacyReplayUs: int
  var partialRejectUs: int
  var denseWaveUs: int
  var batchedVce2WaveUs: int
  var zeroUlpParity: bool
  var completedZeroReplayWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 4581,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 37191,
    kvRollbackUs' = 0,
    completedOverVramWaves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 0,
    dupWeightBytes' = 0,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = true,
    completedZeroReplayWaves' = 0,
  }

  action stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode: bool): bool = all {
    (completedOverVramWaves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 1,
    modelBytesMib' = 39465,
    physicalVramMib' = 22563,
    usableVramMib' = 18050,
    peakVramMib' = 4581,
    physicalPcieMbs' = 4682,
    effStreamMbs' = 37191,
    kvRollbackUs' = 0,
    completedOverVramWaves' = (completedOverVramWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, replayDispatches' = replayDispatches, dupWeightBytes' = dupWeightBytes, legacyReplayUs' = legacyReplayUs, partialRejectUs' = partialRejectUs,
    denseWaveUs' = denseWaveUs, batchedVce2WaveUs' = batchedVce2WaveUs, zeroUlpParity' = zeroUlpParity, completedZeroReplayWaves' = completedZeroReplayWaves,
  }

  action stepZeroReplayGdnAndBatchedVce2(injectPartialReject: bool): bool = all {
    (completedZeroReplayWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    replayDispatches' = 0,
    dupWeightBytes' = 0,
    legacyReplayUs' = 38600,
    partialRejectUs' = 24688,
    denseWaveUs' = 24022,
    batchedVce2WaveUs' = 23345,
    zeroUlpParity' = true,
    completedZeroReplayWaves' = (completedZeroReplayWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, physicalVramMib' = physicalVramMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramWaves' = completedOverVramWaves,
  }

  action step = any {
    {
      nondet pureTwoSlabMode = oneOf(Set(false, true))
      stepOverVramAsyncDoubleBufferWave(pureTwoSlabMode)
    },
    {
      nondet injectPartialReject = oneOf(Set(false, true))
      stepZeroReplayGdnAndBatchedVce2(injectPartialReject)
    },
  }

  val invOverVramAsyncShannonSafety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (modelBytesMib > physicalVramMib),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs),
    (kvRollbackUs == 0),
    (completedOverVramWaves >= 0)
  }
  val invZeroReplayGdnAndBatchedVce2Safety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (replayDispatches == 0),
    (dupWeightBytes == 0),
    (partialRejectUs < legacyReplayUs),
    (batchedVce2WaveUs < denseWaveUs),
    (zeroUlpParity == true),
    (completedZeroReplayWaves >= 0)
  }

  val invAll = all {
    invOverVramAsyncShannonSafety,
    invZeroReplayGdnAndBatchedVce2Safety,
  }

  run positiveBeyondTransformerCudaZeroReplayOverVramLifecycleTest =
    init
      .then(stepZeroReplayGdnAndBatchedVce2(false))
      .then(stepZeroReplayGdnAndBatchedVce2(true))
      .then(stepOverVramAsyncDoubleBufferWave(false))
      .then(stepOverVramAsyncDoubleBufferWave(true))
      .expect(and {
    invAll,
    (completedZeroReplayWaves == 2),
    (completedOverVramWaves == 2),
    (replayDispatches == 0),
    (batchedVce2WaveUs < denseWaveUs),
    (peakVramMib <= usableVramMib),
    (effStreamMbs > physicalPcieMbs)
  })
}
