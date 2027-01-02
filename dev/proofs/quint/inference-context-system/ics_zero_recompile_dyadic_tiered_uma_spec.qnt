// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsZeroRecompileDyadicTieredUmaSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_zero_recompile_dyadic_tiered_uma_base {
  var prewarmedComplete: int
  var dyadicPrefillWaves: int
  var mconeZeroRecompileWaves: int
  var arm1BeyondSwaHops: int
  var arm2UmaSlabHits: int
  var arm2UmaSlabEvicts: int
  var arm3GdnFallbacks: int
  var activeSlabUnits: int
  var maxSlabUnits: int
  var allocatedSlabUnits: int
  var freedSlabUnits: int
  var denseMtmpChurnErr: int
  var super32CacheWipeErr: int
  var unchunkedPrefillErr: int
  var unsafeSwaBleedErr: int
  var umaBudgetOverflowErr: int
  var slabLeakOrActiveEvictErr: int
  var weakCertFloorErr: int

  action init = all {
    prewarmedComplete' = 0,
    dyadicPrefillWaves' = 0,
    mconeZeroRecompileWaves' = 0,
    arm1BeyondSwaHops' = 0,
    arm2UmaSlabHits' = 0,
    arm2UmaSlabEvicts' = 0,
    arm3GdnFallbacks' = 0,
    activeSlabUnits' = 0,
    maxSlabUnits' = 3,
    allocatedSlabUnits' = 0,
    freedSlabUnits' = 0,
    denseMtmpChurnErr' = 0,
    super32CacheWipeErr' = 0,
    unchunkedPrefillErr' = 0,
    unsafeSwaBleedErr' = 0,
    umaBudgetOverflowErr' = 0,
    slabLeakOrActiveEvictErr' = 0,
    weakCertFloorErr' = 0,
  }

  action prewarmCompleteDyadicAndSplitK: bool = all {
    (prewarmedComplete < 4),
    prewarmedComplete' = (prewarmedComplete + 1),
    dyadicPrefillWaves' = dyadicPrefillWaves, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabHits' = arm2UmaSlabHits, arm2UmaSlabEvicts' = arm2UmaSlabEvicts, arm3GdnFallbacks' = arm3GdnFallbacks,
    activeSlabUnits' = activeSlabUnits, maxSlabUnits' = maxSlabUnits, allocatedSlabUnits' = allocatedSlabUnits, freedSlabUnits' = freedSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr, super32CacheWipeErr' = super32CacheWipeErr,
    unchunkedPrefillErr' = unchunkedPrefillErr, unsafeSwaBleedErr' = unsafeSwaBleedErr, umaBudgetOverflowErr' = umaBudgetOverflowErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action executeDyadicPrefillTile: bool = all {
    (prewarmedComplete >= 1),
    (dyadicPrefillWaves < 12),
    dyadicPrefillWaves' = (dyadicPrefillWaves + 1),
    prewarmedComplete' = prewarmedComplete, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabHits' = arm2UmaSlabHits, arm2UmaSlabEvicts' = arm2UmaSlabEvicts, arm3GdnFallbacks' = arm3GdnFallbacks,
    activeSlabUnits' = activeSlabUnits, maxSlabUnits' = maxSlabUnits, allocatedSlabUnits' = allocatedSlabUnits, freedSlabUnits' = freedSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr, super32CacheWipeErr' = super32CacheWipeErr,
    unchunkedPrefillErr' = unchunkedPrefillErr, unsafeSwaBleedErr' = unsafeSwaBleedErr, umaBudgetOverflowErr' = umaBudgetOverflowErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action executeZeroRecompileMconeWave: bool = all {
    (prewarmedComplete >= 1),
    (mconeZeroRecompileWaves < 12),
    mconeZeroRecompileWaves' = (mconeZeroRecompileWaves + 1),
    prewarmedComplete' = prewarmedComplete, dyadicPrefillWaves' = dyadicPrefillWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabHits' = arm2UmaSlabHits, arm2UmaSlabEvicts' = arm2UmaSlabEvicts, arm3GdnFallbacks' = arm3GdnFallbacks,
    activeSlabUnits' = activeSlabUnits, maxSlabUnits' = maxSlabUnits, allocatedSlabUnits' = allocatedSlabUnits, freedSlabUnits' = freedSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr, super32CacheWipeErr' = super32CacheWipeErr,
    unchunkedPrefillErr' = unchunkedPrefillErr, unsafeSwaBleedErr' = unsafeSwaBleedErr, umaBudgetOverflowErr' = umaBudgetOverflowErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action executeArm1BeyondSwaSuper32Hop: bool = all {
    (arm1BeyondSwaHops < 12),
    arm1BeyondSwaHops' = (arm1BeyondSwaHops + 1),
    prewarmedComplete' = prewarmedComplete, dyadicPrefillWaves' = dyadicPrefillWaves, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm2UmaSlabHits' = arm2UmaSlabHits, arm2UmaSlabEvicts' = arm2UmaSlabEvicts, arm3GdnFallbacks' = arm3GdnFallbacks,
    activeSlabUnits' = activeSlabUnits, maxSlabUnits' = maxSlabUnits, allocatedSlabUnits' = allocatedSlabUnits, freedSlabUnits' = freedSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr, super32CacheWipeErr' = super32CacheWipeErr,
    unchunkedPrefillErr' = unchunkedPrefillErr, unsafeSwaBleedErr' = unsafeSwaBleedErr, umaBudgetOverflowErr' = umaBudgetOverflowErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action executeArm2UmaSlabHit: bool = all {
    (activeSlabUnits >= 1),
    (arm2UmaSlabHits < 12),
    arm2UmaSlabHits' = (arm2UmaSlabHits + 1),
    prewarmedComplete' = prewarmedComplete, dyadicPrefillWaves' = dyadicPrefillWaves, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabEvicts' = arm2UmaSlabEvicts, arm3GdnFallbacks' = arm3GdnFallbacks,
    activeSlabUnits' = activeSlabUnits, maxSlabUnits' = maxSlabUnits, allocatedSlabUnits' = allocatedSlabUnits, freedSlabUnits' = freedSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr, super32CacheWipeErr' = super32CacheWipeErr,
    unchunkedPrefillErr' = unchunkedPrefillErr, unsafeSwaBleedErr' = unsafeSwaBleedErr, umaBudgetOverflowErr' = umaBudgetOverflowErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action executeArm2UmaSlabCaptureWithinBudget: bool = all {
    (activeSlabUnits < maxSlabUnits),
    (allocatedSlabUnits < 20),
    activeSlabUnits' = (activeSlabUnits + 1),
    allocatedSlabUnits' = (allocatedSlabUnits + 1),
    prewarmedComplete' = prewarmedComplete, dyadicPrefillWaves' = dyadicPrefillWaves, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabHits' = arm2UmaSlabHits, arm2UmaSlabEvicts' = arm2UmaSlabEvicts,
    arm3GdnFallbacks' = arm3GdnFallbacks, maxSlabUnits' = maxSlabUnits, freedSlabUnits' = freedSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr, super32CacheWipeErr' = super32CacheWipeErr, unchunkedPrefillErr' = unchunkedPrefillErr,
    unsafeSwaBleedErr' = unsafeSwaBleedErr, umaBudgetOverflowErr' = umaBudgetOverflowErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action executeArm2UmaSlabLruEvictAndCapture: bool = all {
    (activeSlabUnits == maxSlabUnits),
    (arm2UmaSlabEvicts < 12),
    (allocatedSlabUnits < 20),
    arm2UmaSlabEvicts' = (arm2UmaSlabEvicts + 1),
    freedSlabUnits' = (freedSlabUnits + 1),
    allocatedSlabUnits' = (allocatedSlabUnits + 1),
    prewarmedComplete' = prewarmedComplete, dyadicPrefillWaves' = dyadicPrefillWaves, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabHits' = arm2UmaSlabHits, arm3GdnFallbacks' = arm3GdnFallbacks,
    activeSlabUnits' = activeSlabUnits, maxSlabUnits' = maxSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr, super32CacheWipeErr' = super32CacheWipeErr, unchunkedPrefillErr' = unchunkedPrefillErr, unsafeSwaBleedErr' = unsafeSwaBleedErr,
    umaBudgetOverflowErr' = umaBudgetOverflowErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action executeArm3GdnFallback: bool = all {
    (arm3GdnFallbacks < 8),
    arm3GdnFallbacks' = (arm3GdnFallbacks + 1),
    prewarmedComplete' = prewarmedComplete, dyadicPrefillWaves' = dyadicPrefillWaves, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabHits' = arm2UmaSlabHits, arm2UmaSlabEvicts' = arm2UmaSlabEvicts,
    activeSlabUnits' = activeSlabUnits, maxSlabUnits' = maxSlabUnits, allocatedSlabUnits' = allocatedSlabUnits, freedSlabUnits' = freedSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr, super32CacheWipeErr' = super32CacheWipeErr,
    unchunkedPrefillErr' = unchunkedPrefillErr, unsafeSwaBleedErr' = unsafeSwaBleedErr, umaBudgetOverflowErr' = umaBudgetOverflowErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action baseStep = any {
    prewarmCompleteDyadicAndSplitK,
    executeDyadicPrefillTile,
    executeZeroRecompileMconeWave,
    executeArm1BeyondSwaSuper32Hop,
    executeArm2UmaSlabHit,
    executeArm2UmaSlabCaptureWithinBudget,
    executeArm2UmaSlabLruEvictAndCapture,
    executeArm3GdnFallback,
  }

  val invUmaSlabBudgetBounded = (activeSlabUnits <= maxSlabUnits)
  val invZeroSlabMemoryLeak = (allocatedSlabUnits == (activeSlabUnits + freedSlabUnits))
  val invZeroDenseMtmpChurn = (denseMtmpChurnErr == 0)
  val invZeroSuper32CacheWipe = (super32CacheWipeErr == 0)
  val invZeroUnchunkedPrefillMiss = (unchunkedPrefillErr == 0)
  val invZeroUnsafeSwaBleed = (unsafeSwaBleedErr == 0)
  val invZeroUmaBudgetOverflow = (umaBudgetOverflowErr == 0)
  val invZeroSlabLeakOrActiveEvict = (slabLeakOrActiveEvictErr == 0)
  val invZeroWeakCertFloor = (weakCertFloorErr == 0)

  val invAll = all {
    invUmaSlabBudgetBounded,
    invZeroSlabMemoryLeak,
    invZeroDenseMtmpChurn,
    invZeroSuper32CacheWipe,
    invZeroUnchunkedPrefillMiss,
    invZeroUnsafeSwaBleed,
    invZeroUmaBudgetOverflow,
    invZeroSlabLeakOrActiveEvict,
    invZeroWeakCertFloor,
  }
}

module ics_zero_recompile_dyadic_tiered_uma_spec {
  import ics_zero_recompile_dyadic_tiered_uma_base.*
  export ics_zero_recompile_dyadic_tiered_uma_base.*

  action step = baseStep

  run endToEndZeroRecompileAndTieredUmaWitnessTest =
    init
      .then(prewarmCompleteDyadicAndSplitK)
      .then(executeDyadicPrefillTile)
      .then(executeZeroRecompileMconeWave)
      .then(executeArm1BeyondSwaSuper32Hop)
      .then(executeArm2UmaSlabCaptureWithinBudget)
      .then(executeArm2UmaSlabHit)
      .then(executeArm2UmaSlabCaptureWithinBudget)
      .then(executeArm2UmaSlabCaptureWithinBudget)
      .then(executeArm2UmaSlabLruEvictAndCapture)
      .then(executeArm3GdnFallback)
      .expect(and {
    (mconeZeroRecompileWaves >= 1),
    (arm1BeyondSwaHops >= 1),
    (arm2UmaSlabEvicts >= 1),
    (allocatedSlabUnits == (activeSlabUnits + freedSlabUnits)),
    invAll
  })
}

module neg1_dense_model_reallocates_moe_tmp_buf {
  import ics_zero_recompile_dyadic_tiered_uma_base.*

  action buggyDenseModelReallocatesUnusedMoeTmpBuf: bool = all {
    (denseMtmpChurnErr == 0),
    denseMtmpChurnErr' = (denseMtmpChurnErr + 1),
    prewarmedComplete' = prewarmedComplete, dyadicPrefillWaves' = dyadicPrefillWaves, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabHits' = arm2UmaSlabHits, arm2UmaSlabEvicts' = arm2UmaSlabEvicts,
    arm3GdnFallbacks' = arm3GdnFallbacks, activeSlabUnits' = activeSlabUnits, maxSlabUnits' = maxSlabUnits, allocatedSlabUnits' = allocatedSlabUnits, freedSlabUnits' = freedSlabUnits, super32CacheWipeErr' = super32CacheWipeErr,
    unchunkedPrefillErr' = unchunkedPrefillErr, unsafeSwaBleedErr' = unsafeSwaBleedErr, umaBudgetOverflowErr' = umaBudgetOverflowErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action step = any {
    baseStep,
    buggyDenseModelReallocatesUnusedMoeTmpBuf,
  }
}

module neg2_super32_splitk_or_linb1_wipes_tape_cache {
  import ics_zero_recompile_dyadic_tiered_uma_base.*

  action buggySuper32InvalidatesWholeTapeCacheOnTransition: bool = all {
    (super32CacheWipeErr == 0),
    super32CacheWipeErr' = (super32CacheWipeErr + 1),
    prewarmedComplete' = prewarmedComplete, dyadicPrefillWaves' = dyadicPrefillWaves, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabHits' = arm2UmaSlabHits, arm2UmaSlabEvicts' = arm2UmaSlabEvicts,
    arm3GdnFallbacks' = arm3GdnFallbacks, activeSlabUnits' = activeSlabUnits, maxSlabUnits' = maxSlabUnits, allocatedSlabUnits' = allocatedSlabUnits, freedSlabUnits' = freedSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr,
    unchunkedPrefillErr' = unchunkedPrefillErr, unsafeSwaBleedErr' = unsafeSwaBleedErr, umaBudgetOverflowErr' = umaBudgetOverflowErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action step = any {
    baseStep,
    buggySuper32InvalidatesWholeTapeCacheOnTransition,
  }
}

module neg3_unchunked_gt64_prefill_causes_cold_recompile {
  import ics_zero_recompile_dyadic_tiered_uma_base.*

  action buggySubmitUnchunked395TokenPrefillPast64Cap: bool = all {
    (unchunkedPrefillErr == 0),
    unchunkedPrefillErr' = (unchunkedPrefillErr + 1),
    prewarmedComplete' = prewarmedComplete, dyadicPrefillWaves' = dyadicPrefillWaves, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabHits' = arm2UmaSlabHits, arm2UmaSlabEvicts' = arm2UmaSlabEvicts,
    arm3GdnFallbacks' = arm3GdnFallbacks, activeSlabUnits' = activeSlabUnits, maxSlabUnits' = maxSlabUnits, allocatedSlabUnits' = allocatedSlabUnits, freedSlabUnits' = freedSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr,
    super32CacheWipeErr' = super32CacheWipeErr, unsafeSwaBleedErr' = unsafeSwaBleedErr, umaBudgetOverflowErr' = umaBudgetOverflowErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action step = any {
    baseStep,
    buggySubmitUnchunked395TokenPrefillPast64Cap,
  }
}

module neg4_near_frontier_swa_uses_global_only_arm1 {
  import ics_zero_recompile_dyadic_tiered_uma_base.*

  action buggyUseGlobalOnlySuper32WhenMinExclDistLtSwaWindow: bool = all {
    (unsafeSwaBleedErr == 0),
    unsafeSwaBleedErr' = (unsafeSwaBleedErr + 1),
    prewarmedComplete' = prewarmedComplete, dyadicPrefillWaves' = dyadicPrefillWaves, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabHits' = arm2UmaSlabHits, arm2UmaSlabEvicts' = arm2UmaSlabEvicts,
    arm3GdnFallbacks' = arm3GdnFallbacks, activeSlabUnits' = activeSlabUnits, maxSlabUnits' = maxSlabUnits, allocatedSlabUnits' = allocatedSlabUnits, freedSlabUnits' = freedSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr,
    super32CacheWipeErr' = super32CacheWipeErr, unchunkedPrefillErr' = unchunkedPrefillErr, umaBudgetOverflowErr' = umaBudgetOverflowErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action step = any {
    baseStep,
    buggyUseGlobalOnlySuper32WhenMinExclDistLtSwaWindow,
  }
}

module neg5_admit_emmu_slab_without_eviction_overflows_uma {
  import ics_zero_recompile_dyadic_tiered_uma_base.*

  action buggyAdmitSlabPastMaxUmaCapWithoutEviction: bool = all {
    (umaBudgetOverflowErr == 0),
    activeSlabUnits' = (maxSlabUnits + 1),
    umaBudgetOverflowErr' = (umaBudgetOverflowErr + 1),
    prewarmedComplete' = prewarmedComplete, dyadicPrefillWaves' = dyadicPrefillWaves, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabHits' = arm2UmaSlabHits, arm2UmaSlabEvicts' = arm2UmaSlabEvicts,
    arm3GdnFallbacks' = arm3GdnFallbacks, maxSlabUnits' = maxSlabUnits, allocatedSlabUnits' = allocatedSlabUnits, freedSlabUnits' = freedSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr, super32CacheWipeErr' = super32CacheWipeErr,
    unchunkedPrefillErr' = unchunkedPrefillErr, unsafeSwaBleedErr' = unsafeSwaBleedErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action step = any {
    baseStep,
    buggyAdmitSlabPastMaxUmaCapWithoutEviction,
  }
}

module neg6_evict_slab_leaks_gpu_vram_or_evicts_active_focal {
  import ics_zero_recompile_dyadic_tiered_uma_base.*

  action buggyEvictWithoutFreeingGpuSlabBuffer: bool = all {
    (slabLeakOrActiveEvictErr == 0),
    allocatedSlabUnits' = (allocatedSlabUnits + 1),
    slabLeakOrActiveEvictErr' = (slabLeakOrActiveEvictErr + 1),
    prewarmedComplete' = prewarmedComplete, dyadicPrefillWaves' = dyadicPrefillWaves, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabHits' = arm2UmaSlabHits, arm2UmaSlabEvicts' = arm2UmaSlabEvicts,
    arm3GdnFallbacks' = arm3GdnFallbacks, activeSlabUnits' = activeSlabUnits, maxSlabUnits' = maxSlabUnits, freedSlabUnits' = freedSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr, super32CacheWipeErr' = super32CacheWipeErr,
    unchunkedPrefillErr' = unchunkedPrefillErr, unsafeSwaBleedErr' = unsafeSwaBleedErr, umaBudgetOverflowErr' = umaBudgetOverflowErr, weakCertFloorErr' = weakCertFloorErr,
  }

  action step = any {
    baseStep,
    buggyEvictWithoutFreeingGpuSlabBuffer,
  }
}

module neg7_weak_bounded_kl_cert_on_gemma_5_global {
  import ics_zero_recompile_dyadic_tiered_uma_base.*

  action buggyDowngradeLGlobalLe5BelowArgmaxFloor: bool = all {
    (weakCertFloorErr == 0),
    weakCertFloorErr' = (weakCertFloorErr + 1),
    prewarmedComplete' = prewarmedComplete, dyadicPrefillWaves' = dyadicPrefillWaves, mconeZeroRecompileWaves' = mconeZeroRecompileWaves, arm1BeyondSwaHops' = arm1BeyondSwaHops, arm2UmaSlabHits' = arm2UmaSlabHits, arm2UmaSlabEvicts' = arm2UmaSlabEvicts,
    arm3GdnFallbacks' = arm3GdnFallbacks, activeSlabUnits' = activeSlabUnits, maxSlabUnits' = maxSlabUnits, allocatedSlabUnits' = allocatedSlabUnits, freedSlabUnits' = freedSlabUnits, denseMtmpChurnErr' = denseMtmpChurnErr,
    super32CacheWipeErr' = super32CacheWipeErr, unchunkedPrefillErr' = unchunkedPrefillErr, unsafeSwaBleedErr' = unsafeSwaBleedErr, umaBudgetOverflowErr' = umaBudgetOverflowErr, slabLeakOrActiveEvictErr' = slabLeakOrActiveEvictErr,
  }

  action step = any {
    baseStep,
    buggyDowngradeLGlobalLe5BelowArgmaxFloor,
  }
}
