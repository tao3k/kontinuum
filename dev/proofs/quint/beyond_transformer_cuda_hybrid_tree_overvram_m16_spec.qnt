// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaHybridTreeOverVramM16Spec.lean`.
// POO-unified Hybrid GDN+OOPP Multi-Branch Speculative Tree + Cached-Tape M=16
// Over-VRAM Autonomous Streaming + 6 kernel-checked red-team delta mutants.

module beyond_transformer_cuda_hybrid_tree_overvram_m16_positive {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var usableVramMib: int
  var peakVramMib: int
  var tapeCacheHits: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramM16Waves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var extraSnapSlots: int
  var replayDispatches: int
  var singleChainTokPerSec: int
  var treeAutoTokPerSec: int
  var kvCompactHazardFree: bool
  var zeroUlpParity: bool
  var completedHybridTreeWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 4966,
    tapeCacheHits' = 16,
    physicalPcieMbs' = 4688,
    effStreamMbs' = 74294,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 0,
    replayDispatches' = 0,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = true,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = 0,
  }

  action stepCachedTapeOverVramM16Wave(useConformalVce2: bool): bool = all {
    (completedOverVramM16Waves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 4966,
    tapeCacheHits' = (tapeCacheHits + 1),
    physicalPcieMbs' = 4688,
    effStreamMbs' = 74294,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = (completedOverVramM16Waves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, extraSnapSlots' = extraSnapSlots, replayDispatches' = replayDispatches, singleChainTokPerSec' = singleChainTokPerSec, treeAutoTokPerSec' = treeAutoTokPerSec,
    kvCompactHazardFree' = kvCompactHazardFree, zeroUlpParity' = zeroUlpParity, completedHybridTreeWaves' = completedHybridTreeWaves,
  }

  action stepHybridGdnOoppSpecTreeWave(siblingBranchRescued: bool): bool = all {
    (completedHybridTreeWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 0,
    replayDispatches' = 0,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = true,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = (completedHybridTreeWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib, tapeCacheHits' = tapeCacheHits,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramM16Waves' = completedOverVramM16Waves,
  }

  action step = any {
    {
      nondet useConformalVce2 = oneOf(Set(false, true))
      stepCachedTapeOverVramM16Wave(useConformalVce2)
    },
    {
      nondet siblingBranchRescued = oneOf(Set(false, true))
      stepHybridGdnOoppSpecTreeWave(siblingBranchRescued)
    },
  }

  val invCachedTapeOverVramM16Safety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (peakVramMib <= usableVramMib),
    (tapeCacheHits > 0),
    (effStreamMbs > (14 * physicalPcieMbs)),
    (kvRollbackUs == 0),
    (completedOverVramM16Waves >= 0)
  }
  val invHybridGdnOoppSpecTreeSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (kvCompactHazardFree == true),
    (zeroUlpParity == true),
    (completedHybridTreeWaves >= 0)
  }

  val invAll = all {
    invCachedTapeOverVramM16Safety,
    invHybridGdnOoppSpecTreeSafety,
  }

  run positiveBeyondTransformerCudaHybridTreeOverVramM16LifecycleTest =
    init
      .then(stepHybridGdnOoppSpecTreeWave(false))
      .then(stepHybridGdnOoppSpecTreeWave(true))
      .then(stepCachedTapeOverVramM16Wave(false))
      .then(stepCachedTapeOverVramM16Wave(true))
      .expect(and {
    invAll,
    (completedHybridTreeWaves == 2),
    (completedOverVramM16Waves == 2),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (tapeCacheHits > 16),
    (effStreamMbs > (14 * physicalPcieMbs))
  })
}

module neg_hybrid_tree_triggers_layer_replay {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var usableVramMib: int
  var peakVramMib: int
  var tapeCacheHits: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramM16Waves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var extraSnapSlots: int
  var replayDispatches: int
  var singleChainTokPerSec: int
  var treeAutoTokPerSec: int
  var kvCompactHazardFree: bool
  var zeroUlpParity: bool
  var completedHybridTreeWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 4966,
    tapeCacheHits' = 16,
    physicalPcieMbs' = 4688,
    effStreamMbs' = 74294,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 0,
    replayDispatches' = 0,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = true,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = 0,
  }

  action stepCachedTapeOverVramM16Wave(useConformalVce2: bool): bool = all {
    (completedOverVramM16Waves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 4966,
    tapeCacheHits' = (tapeCacheHits + 1),
    physicalPcieMbs' = 4688,
    effStreamMbs' = 74294,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = (completedOverVramM16Waves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, extraSnapSlots' = extraSnapSlots, replayDispatches' = replayDispatches, singleChainTokPerSec' = singleChainTokPerSec, treeAutoTokPerSec' = treeAutoTokPerSec,
    kvCompactHazardFree' = kvCompactHazardFree, zeroUlpParity' = zeroUlpParity, completedHybridTreeWaves' = completedHybridTreeWaves,
  }

  action stepHybridGdnOoppSpecTreeWave(siblingBranchRescued: bool): bool = all {
    (completedHybridTreeWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 0,
    replayDispatches' = 40,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = true,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = (completedHybridTreeWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib, tapeCacheHits' = tapeCacheHits,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramM16Waves' = completedOverVramM16Waves,
  }

  action step = any {
    {
      nondet useConformalVce2 = oneOf(Set(false, true))
      stepCachedTapeOverVramM16Wave(useConformalVce2)
    },
    {
      nondet siblingBranchRescued = oneOf(Set(false, true))
      stepHybridGdnOoppSpecTreeWave(siblingBranchRescued)
    },
  }

  val invCachedTapeOverVramM16Safety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (peakVramMib <= usableVramMib),
    (tapeCacheHits > 0),
    (effStreamMbs > (14 * physicalPcieMbs)),
    (kvRollbackUs == 0),
    (completedOverVramM16Waves >= 0)
  }
  val invHybridGdnOoppSpecTreeSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (kvCompactHazardFree == true),
    (zeroUlpParity == true),
    (completedHybridTreeWaves >= 0)
  }

  val invAll = all {
    invCachedTapeOverVramM16Safety,
    invHybridGdnOoppSpecTreeSafety,
  }

  run positiveBeyondTransformerCudaHybridTreeOverVramM16LifecycleTest =
    init
      .then(stepHybridGdnOoppSpecTreeWave(false))
      .then(stepHybridGdnOoppSpecTreeWave(true))
      .then(stepCachedTapeOverVramM16Wave(false))
      .then(stepCachedTapeOverVramM16Wave(true))
      .expect(and {
    invAll,
    (completedHybridTreeWaves == 2),
    (completedOverVramM16Waves == 2),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (tapeCacheHits > 16),
    (effStreamMbs > (14 * physicalPcieMbs))
  })
}

module neg_hybrid_tree_allocates_extra_snap_slots {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var usableVramMib: int
  var peakVramMib: int
  var tapeCacheHits: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramM16Waves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var extraSnapSlots: int
  var replayDispatches: int
  var singleChainTokPerSec: int
  var treeAutoTokPerSec: int
  var kvCompactHazardFree: bool
  var zeroUlpParity: bool
  var completedHybridTreeWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 4966,
    tapeCacheHits' = 16,
    physicalPcieMbs' = 4688,
    effStreamMbs' = 74294,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 0,
    replayDispatches' = 0,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = true,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = 0,
  }

  action stepCachedTapeOverVramM16Wave(useConformalVce2: bool): bool = all {
    (completedOverVramM16Waves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 4966,
    tapeCacheHits' = (tapeCacheHits + 1),
    physicalPcieMbs' = 4688,
    effStreamMbs' = 74294,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = (completedOverVramM16Waves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, extraSnapSlots' = extraSnapSlots, replayDispatches' = replayDispatches, singleChainTokPerSec' = singleChainTokPerSec, treeAutoTokPerSec' = treeAutoTokPerSec,
    kvCompactHazardFree' = kvCompactHazardFree, zeroUlpParity' = zeroUlpParity, completedHybridTreeWaves' = completedHybridTreeWaves,
  }

  action stepHybridGdnOoppSpecTreeWave(siblingBranchRescued: bool): bool = all {
    (completedHybridTreeWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 8,
    replayDispatches' = 0,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = true,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = (completedHybridTreeWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib, tapeCacheHits' = tapeCacheHits,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramM16Waves' = completedOverVramM16Waves,
  }

  action step = any {
    {
      nondet useConformalVce2 = oneOf(Set(false, true))
      stepCachedTapeOverVramM16Wave(useConformalVce2)
    },
    {
      nondet siblingBranchRescued = oneOf(Set(false, true))
      stepHybridGdnOoppSpecTreeWave(siblingBranchRescued)
    },
  }

  val invCachedTapeOverVramM16Safety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (peakVramMib <= usableVramMib),
    (tapeCacheHits > 0),
    (effStreamMbs > (14 * physicalPcieMbs)),
    (kvRollbackUs == 0),
    (completedOverVramM16Waves >= 0)
  }
  val invHybridGdnOoppSpecTreeSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (kvCompactHazardFree == true),
    (zeroUlpParity == true),
    (completedHybridTreeWaves >= 0)
  }

  val invAll = all {
    invCachedTapeOverVramM16Safety,
    invHybridGdnOoppSpecTreeSafety,
  }

  run positiveBeyondTransformerCudaHybridTreeOverVramM16LifecycleTest =
    init
      .then(stepHybridGdnOoppSpecTreeWave(false))
      .then(stepHybridGdnOoppSpecTreeWave(true))
      .then(stepCachedTapeOverVramM16Wave(false))
      .then(stepCachedTapeOverVramM16Wave(true))
      .expect(and {
    invAll,
    (completedHybridTreeWaves == 2),
    (completedOverVramM16Waves == 2),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (tapeCacheHits > 16),
    (effStreamMbs > (14 * physicalPcieMbs))
  })
}

module neg_hybrid_tree_kv_compact_overwrite_hazard {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var usableVramMib: int
  var peakVramMib: int
  var tapeCacheHits: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramM16Waves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var extraSnapSlots: int
  var replayDispatches: int
  var singleChainTokPerSec: int
  var treeAutoTokPerSec: int
  var kvCompactHazardFree: bool
  var zeroUlpParity: bool
  var completedHybridTreeWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 4966,
    tapeCacheHits' = 16,
    physicalPcieMbs' = 4688,
    effStreamMbs' = 74294,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 0,
    replayDispatches' = 0,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = true,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = 0,
  }

  action stepCachedTapeOverVramM16Wave(useConformalVce2: bool): bool = all {
    (completedOverVramM16Waves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 4966,
    tapeCacheHits' = (tapeCacheHits + 1),
    physicalPcieMbs' = 4688,
    effStreamMbs' = 74294,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = (completedOverVramM16Waves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, extraSnapSlots' = extraSnapSlots, replayDispatches' = replayDispatches, singleChainTokPerSec' = singleChainTokPerSec, treeAutoTokPerSec' = treeAutoTokPerSec,
    kvCompactHazardFree' = kvCompactHazardFree, zeroUlpParity' = zeroUlpParity, completedHybridTreeWaves' = completedHybridTreeWaves,
  }

  action stepHybridGdnOoppSpecTreeWave(siblingBranchRescued: bool): bool = all {
    (completedHybridTreeWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 0,
    replayDispatches' = 0,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = false,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = (completedHybridTreeWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib, tapeCacheHits' = tapeCacheHits,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramM16Waves' = completedOverVramM16Waves,
  }

  action step = any {
    {
      nondet useConformalVce2 = oneOf(Set(false, true))
      stepCachedTapeOverVramM16Wave(useConformalVce2)
    },
    {
      nondet siblingBranchRescued = oneOf(Set(false, true))
      stepHybridGdnOoppSpecTreeWave(siblingBranchRescued)
    },
  }

  val invCachedTapeOverVramM16Safety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (peakVramMib <= usableVramMib),
    (tapeCacheHits > 0),
    (effStreamMbs > (14 * physicalPcieMbs)),
    (kvRollbackUs == 0),
    (completedOverVramM16Waves >= 0)
  }
  val invHybridGdnOoppSpecTreeSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (kvCompactHazardFree == true),
    (zeroUlpParity == true),
    (completedHybridTreeWaves >= 0)
  }

  val invAll = all {
    invCachedTapeOverVramM16Safety,
    invHybridGdnOoppSpecTreeSafety,
  }

  run positiveBeyondTransformerCudaHybridTreeOverVramM16LifecycleTest =
    init
      .then(stepHybridGdnOoppSpecTreeWave(false))
      .then(stepHybridGdnOoppSpecTreeWave(true))
      .then(stepCachedTapeOverVramM16Wave(false))
      .then(stepCachedTapeOverVramM16Wave(true))
      .expect(and {
    invAll,
    (completedHybridTreeWaves == 2),
    (completedOverVramM16Waves == 2),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (tapeCacheHits > 16),
    (effStreamMbs > (14 * physicalPcieMbs))
  })
}

module neg_overvram_m16_exceeds_usable_vram {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var usableVramMib: int
  var peakVramMib: int
  var tapeCacheHits: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramM16Waves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var extraSnapSlots: int
  var replayDispatches: int
  var singleChainTokPerSec: int
  var treeAutoTokPerSec: int
  var kvCompactHazardFree: bool
  var zeroUlpParity: bool
  var completedHybridTreeWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 4966,
    tapeCacheHits' = 16,
    physicalPcieMbs' = 4688,
    effStreamMbs' = 74294,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 0,
    replayDispatches' = 0,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = true,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = 0,
  }

  action stepCachedTapeOverVramM16Wave(useConformalVce2: bool): bool = all {
    (completedOverVramM16Waves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 39900,
    tapeCacheHits' = (tapeCacheHits + 1),
    physicalPcieMbs' = 4688,
    effStreamMbs' = 74294,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = (completedOverVramM16Waves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, extraSnapSlots' = extraSnapSlots, replayDispatches' = replayDispatches, singleChainTokPerSec' = singleChainTokPerSec, treeAutoTokPerSec' = treeAutoTokPerSec,
    kvCompactHazardFree' = kvCompactHazardFree, zeroUlpParity' = zeroUlpParity, completedHybridTreeWaves' = completedHybridTreeWaves,
  }

  action stepHybridGdnOoppSpecTreeWave(siblingBranchRescued: bool): bool = all {
    (completedHybridTreeWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 0,
    replayDispatches' = 0,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = true,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = (completedHybridTreeWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib, tapeCacheHits' = tapeCacheHits,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramM16Waves' = completedOverVramM16Waves,
  }

  action step = any {
    {
      nondet useConformalVce2 = oneOf(Set(false, true))
      stepCachedTapeOverVramM16Wave(useConformalVce2)
    },
    {
      nondet siblingBranchRescued = oneOf(Set(false, true))
      stepHybridGdnOoppSpecTreeWave(siblingBranchRescued)
    },
  }

  val invCachedTapeOverVramM16Safety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (peakVramMib <= usableVramMib),
    (tapeCacheHits > 0),
    (effStreamMbs > (14 * physicalPcieMbs)),
    (kvRollbackUs == 0),
    (completedOverVramM16Waves >= 0)
  }
  val invHybridGdnOoppSpecTreeSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (kvCompactHazardFree == true),
    (zeroUlpParity == true),
    (completedHybridTreeWaves >= 0)
  }

  val invAll = all {
    invCachedTapeOverVramM16Safety,
    invHybridGdnOoppSpecTreeSafety,
  }

  run positiveBeyondTransformerCudaHybridTreeOverVramM16LifecycleTest =
    init
      .then(stepHybridGdnOoppSpecTreeWave(false))
      .then(stepHybridGdnOoppSpecTreeWave(true))
      .then(stepCachedTapeOverVramM16Wave(false))
      .then(stepCachedTapeOverVramM16Wave(true))
      .expect(and {
    invAll,
    (completedHybridTreeWaves == 2),
    (completedOverVramM16Waves == 2),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (tapeCacheHits > 16),
    (effStreamMbs > (14 * physicalPcieMbs))
  })
}

module neg_overvram_m16_fails_14x_pcie_shatter {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var usableVramMib: int
  var peakVramMib: int
  var tapeCacheHits: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramM16Waves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var extraSnapSlots: int
  var replayDispatches: int
  var singleChainTokPerSec: int
  var treeAutoTokPerSec: int
  var kvCompactHazardFree: bool
  var zeroUlpParity: bool
  var completedHybridTreeWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 4966,
    tapeCacheHits' = 16,
    physicalPcieMbs' = 4688,
    effStreamMbs' = 74294,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 0,
    replayDispatches' = 0,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = true,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = 0,
  }

  action stepCachedTapeOverVramM16Wave(useConformalVce2: bool): bool = all {
    (completedOverVramM16Waves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 4966,
    tapeCacheHits' = (tapeCacheHits + 1),
    physicalPcieMbs' = 4688,
    effStreamMbs' = 37000,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = (completedOverVramM16Waves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, extraSnapSlots' = extraSnapSlots, replayDispatches' = replayDispatches, singleChainTokPerSec' = singleChainTokPerSec, treeAutoTokPerSec' = treeAutoTokPerSec,
    kvCompactHazardFree' = kvCompactHazardFree, zeroUlpParity' = zeroUlpParity, completedHybridTreeWaves' = completedHybridTreeWaves,
  }

  action stepHybridGdnOoppSpecTreeWave(siblingBranchRescued: bool): bool = all {
    (completedHybridTreeWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 0,
    replayDispatches' = 0,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = true,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = (completedHybridTreeWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib, tapeCacheHits' = tapeCacheHits,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramM16Waves' = completedOverVramM16Waves,
  }

  action step = any {
    {
      nondet useConformalVce2 = oneOf(Set(false, true))
      stepCachedTapeOverVramM16Wave(useConformalVce2)
    },
    {
      nondet siblingBranchRescued = oneOf(Set(false, true))
      stepHybridGdnOoppSpecTreeWave(siblingBranchRescued)
    },
  }

  val invCachedTapeOverVramM16Safety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (peakVramMib <= usableVramMib),
    (tapeCacheHits > 0),
    (effStreamMbs > (14 * physicalPcieMbs)),
    (kvRollbackUs == 0),
    (completedOverVramM16Waves >= 0)
  }
  val invHybridGdnOoppSpecTreeSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (kvCompactHazardFree == true),
    (zeroUlpParity == true),
    (completedHybridTreeWaves >= 0)
  }

  val invAll = all {
    invCachedTapeOverVramM16Safety,
    invHybridGdnOoppSpecTreeSafety,
  }

  run positiveBeyondTransformerCudaHybridTreeOverVramM16LifecycleTest =
    init
      .then(stepHybridGdnOoppSpecTreeWave(false))
      .then(stepHybridGdnOoppSpecTreeWave(true))
      .then(stepCachedTapeOverVramM16Wave(false))
      .then(stepCachedTapeOverVramM16Wave(true))
      .expect(and {
    invAll,
    (completedHybridTreeWaves == 2),
    (completedOverVramM16Waves == 2),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (tapeCacheHits > 16),
    (effStreamMbs > (14 * physicalPcieMbs))
  })
}

module neg_overvram_m16_drops_tape_cache {
  var hardcodedGpuSkus: int
  var flashAttentionCount: int
  var modelBytesMib: int
  var usableVramMib: int
  var peakVramMib: int
  var tapeCacheHits: int
  var physicalPcieMbs: int
  var effStreamMbs: int
  var kvRollbackUs: int
  var completedOverVramM16Waves: int
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var extraSnapSlots: int
  var replayDispatches: int
  var singleChainTokPerSec: int
  var treeAutoTokPerSec: int
  var kvCompactHazardFree: bool
  var zeroUlpParity: bool
  var completedHybridTreeWaves: int

  action init = all {
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 4966,
    tapeCacheHits' = 16,
    physicalPcieMbs' = 4688,
    effStreamMbs' = 74294,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = 0,
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 0,
    replayDispatches' = 0,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = true,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = 0,
  }

  action stepCachedTapeOverVramM16Wave(useConformalVce2: bool): bool = all {
    (completedOverVramM16Waves < 128),
    hardcodedGpuSkus' = 0,
    flashAttentionCount' = 0,
    modelBytesMib' = 39465,
    usableVramMib' = 18050,
    peakVramMib' = 4966,
    tapeCacheHits' = 0,
    physicalPcieMbs' = 4688,
    effStreamMbs' = 74294,
    kvRollbackUs' = 0,
    completedOverVramM16Waves' = (completedOverVramM16Waves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, extraSnapSlots' = extraSnapSlots, replayDispatches' = replayDispatches, singleChainTokPerSec' = singleChainTokPerSec, treeAutoTokPerSec' = treeAutoTokPerSec,
    kvCompactHazardFree' = kvCompactHazardFree, zeroUlpParity' = zeroUlpParity, completedHybridTreeWaves' = completedHybridTreeWaves,
  }

  action stepHybridGdnOoppSpecTreeWave(siblingBranchRescued: bool): bool = all {
    (completedHybridTreeWaves < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    extraSnapSlots' = 0,
    replayDispatches' = 0,
    singleChainTokPerSec' = 168,
    treeAutoTokPerSec' = 195,
    kvCompactHazardFree' = true,
    zeroUlpParity' = true,
    completedHybridTreeWaves' = (completedHybridTreeWaves + 1),
    hardcodedGpuSkus' = hardcodedGpuSkus, flashAttentionCount' = flashAttentionCount, modelBytesMib' = modelBytesMib, usableVramMib' = usableVramMib, peakVramMib' = peakVramMib, tapeCacheHits' = tapeCacheHits,
    physicalPcieMbs' = physicalPcieMbs, effStreamMbs' = effStreamMbs, kvRollbackUs' = kvRollbackUs, completedOverVramM16Waves' = completedOverVramM16Waves,
  }

  action step = any {
    {
      nondet useConformalVce2 = oneOf(Set(false, true))
      stepCachedTapeOverVramM16Wave(useConformalVce2)
    },
    {
      nondet siblingBranchRescued = oneOf(Set(false, true))
      stepHybridGdnOoppSpecTreeWave(siblingBranchRescued)
    },
  }

  val invCachedTapeOverVramM16Safety = and {
    (hardcodedGpuSkus == 0),
    (flashAttentionCount == 0),
    (peakVramMib <= usableVramMib),
    (tapeCacheHits > 0),
    (effStreamMbs > (14 * physicalPcieMbs)),
    (kvRollbackUs == 0),
    (completedOverVramM16Waves >= 0)
  }
  val invHybridGdnOoppSpecTreeSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (kvCompactHazardFree == true),
    (zeroUlpParity == true),
    (completedHybridTreeWaves >= 0)
  }

  val invAll = all {
    invCachedTapeOverVramM16Safety,
    invHybridGdnOoppSpecTreeSafety,
  }

  run positiveBeyondTransformerCudaHybridTreeOverVramM16LifecycleTest =
    init
      .then(stepHybridGdnOoppSpecTreeWave(false))
      .then(stepHybridGdnOoppSpecTreeWave(true))
      .then(stepCachedTapeOverVramM16Wave(false))
      .then(stepCachedTapeOverVramM16Wave(true))
      .expect(and {
    invAll,
    (completedHybridTreeWaves == 2),
    (completedOverVramM16Waves == 2),
    (extraSnapSlots == 0),
    (replayDispatches == 0),
    (treeAutoTokPerSec > singleChainTokPerSec),
    (tapeCacheHits > 16),
    (effStreamMbs > (14 * physicalPcieMbs))
  })
}
