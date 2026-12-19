// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsRooflineAndEngineeringConstitutionSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + 10 oracle-preserving delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_roofline_and_engineering_constitution_base {
  var memDeficit: int
  var maxDraftPct: int
  var maxKvPct: int
  var minAccPct: int
  var draftOverheadPct: int
  var kvOverheadPct: int
  var acceptedGainPct: int
  var activeAuthorities: int
  var fragmentedSliceHandles: int
  var cpuLayerSyncs: int
  var tileOccupancyPct: int
  var uncoveredDeps: int
  var ffiAdditions: int
  var silentFallbackErr: int
  var draftInversionErr: int
  var kvDominanceErr: int
  var multiAuthorityStackErr: int
  var zeroDeficitControlTaxErr: int
  var tileStarvationErr: int
  var partialDepClosureErr: int
  var verifyRollbackErr: int
  var heavyFfiCreepErr: int
  var strictContractBypassErr: int

  action init = all {
    memDeficit' = 0,
    maxDraftPct' = 25,
    maxKvPct' = 25,
    minAccPct' = 180,
    draftOverheadPct' = 0,
    kvOverheadPct' = 10,
    acceptedGainPct' = 200,
    activeAuthorities' = 0,
    fragmentedSliceHandles' = 0,
    cpuLayerSyncs' = 0,
    tileOccupancyPct' = 100,
    uncoveredDeps' = 0,
    ffiAdditions' = 0,
    silentFallbackErr' = 0,
    draftInversionErr' = 0,
    kvDominanceErr' = 0,
    multiAuthorityStackErr' = 0,
    zeroDeficitControlTaxErr' = 0,
    tileStarvationErr' = 0,
    partialDepClosureErr' = 0,
    verifyRollbackErr' = 0,
    heavyFfiCreepErr' = 0,
    strictContractBypassErr' = 0,
  }

  action enterZeroDeficitRegime: bool = all {
    memDeficit' = 0,
    activeAuthorities' = 0,
    fragmentedSliceHandles' = 0,
    cpuLayerSyncs' = 0,
    maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, kvOverheadPct' = kvOverheadPct, acceptedGainPct' = acceptedGainPct,
    tileOccupancyPct' = tileOccupancyPct, uncoveredDeps' = uncoveredDeps, ffiAdditions' = ffiAdditions, silentFallbackErr' = silentFallbackErr, draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr,
    multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr, tileStarvationErr' = tileStarvationErr, partialDepClosureErr' = partialDepClosureErr, verifyRollbackErr' = verifyRollbackErr, heavyFfiCreepErr' = heavyFfiCreepErr,
    strictContractBypassErr' = strictContractBypassErr,
  }

  action enterMemoryDeficitSingleAuth: bool = all {
    memDeficit' = 1,
    activeAuthorities' = 1,
    maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, kvOverheadPct' = kvOverheadPct, acceptedGainPct' = acceptedGainPct,
    fragmentedSliceHandles' = fragmentedSliceHandles, cpuLayerSyncs' = cpuLayerSyncs, tileOccupancyPct' = tileOccupancyPct, uncoveredDeps' = uncoveredDeps, ffiAdditions' = ffiAdditions, silentFallbackErr' = silentFallbackErr,
    draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr, tileStarvationErr' = tileStarvationErr, partialDepClosureErr' = partialDepClosureErr,
    verifyRollbackErr' = verifyRollbackErr, heavyFfiCreepErr' = heavyFfiCreepErr, strictContractBypassErr' = strictContractBypassErr,
  }

  action executeTileSaturatedPrefill: bool = all {
    tileOccupancyPct' = 100,
    cpuLayerSyncs' = 0,
    memDeficit' = memDeficit, maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, kvOverheadPct' = kvOverheadPct,
    acceptedGainPct' = acceptedGainPct, activeAuthorities' = activeAuthorities, fragmentedSliceHandles' = fragmentedSliceHandles, uncoveredDeps' = uncoveredDeps, ffiAdditions' = ffiAdditions, silentFallbackErr' = silentFallbackErr,
    draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr, tileStarvationErr' = tileStarvationErr, partialDepClosureErr' = partialDepClosureErr,
    verifyRollbackErr' = verifyRollbackErr, heavyFfiCreepErr' = heavyFfiCreepErr, strictContractBypassErr' = strictContractBypassErr,
  }

  action retuneDynamicBudgetConservative: bool = all {
    maxDraftPct' = 10,
    maxKvPct' = 15,
    minAccPct' = 150,
    draftOverheadPct' = 8,
    kvOverheadPct' = 10,
    acceptedGainPct' = 160,
    memDeficit' = memDeficit, activeAuthorities' = activeAuthorities, fragmentedSliceHandles' = fragmentedSliceHandles, cpuLayerSyncs' = cpuLayerSyncs, tileOccupancyPct' = tileOccupancyPct, uncoveredDeps' = uncoveredDeps,
    ffiAdditions' = ffiAdditions, silentFallbackErr' = silentFallbackErr, draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr,
    tileStarvationErr' = tileStarvationErr, partialDepClosureErr' = partialDepClosureErr, verifyRollbackErr' = verifyRollbackErr, heavyFfiCreepErr' = heavyFfiCreepErr, strictContractBypassErr' = strictContractBypassErr,
  }

  action retuneDynamicBudgetAggressive: bool = all {
    maxDraftPct' = 40,
    maxKvPct' = 30,
    minAccPct' = 220,
    draftOverheadPct' = 35,
    kvOverheadPct' = 25,
    acceptedGainPct' = 240,
    memDeficit' = memDeficit, activeAuthorities' = activeAuthorities, fragmentedSliceHandles' = fragmentedSliceHandles, cpuLayerSyncs' = cpuLayerSyncs, tileOccupancyPct' = tileOccupancyPct, uncoveredDeps' = uncoveredDeps,
    ffiAdditions' = ffiAdditions, silentFallbackErr' = silentFallbackErr, draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr,
    tileStarvationErr' = tileStarvationErr, partialDepClosureErr' = partialDepClosureErr, verifyRollbackErr' = verifyRollbackErr, heavyFfiCreepErr' = heavyFfiCreepErr, strictContractBypassErr' = strictContractBypassErr,
  }

  action verifyCausalDependencyClosure: bool = all {
    uncoveredDeps' = 0,
    memDeficit' = memDeficit, maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, kvOverheadPct' = kvOverheadPct,
    acceptedGainPct' = acceptedGainPct, activeAuthorities' = activeAuthorities, fragmentedSliceHandles' = fragmentedSliceHandles, cpuLayerSyncs' = cpuLayerSyncs, tileOccupancyPct' = tileOccupancyPct, ffiAdditions' = ffiAdditions,
    silentFallbackErr' = silentFallbackErr, draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr, tileStarvationErr' = tileStarvationErr,
    partialDepClosureErr' = partialDepClosureErr, verifyRollbackErr' = verifyRollbackErr, heavyFfiCreepErr' = heavyFfiCreepErr, strictContractBypassErr' = strictContractBypassErr,
  }

  action enforceStrictFastPathContract: bool = all {
    silentFallbackErr' = 0,
    strictContractBypassErr' = 0,
    memDeficit' = memDeficit, maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, kvOverheadPct' = kvOverheadPct,
    acceptedGainPct' = acceptedGainPct, activeAuthorities' = activeAuthorities, fragmentedSliceHandles' = fragmentedSliceHandles, cpuLayerSyncs' = cpuLayerSyncs, tileOccupancyPct' = tileOccupancyPct, uncoveredDeps' = uncoveredDeps,
    ffiAdditions' = ffiAdditions, draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr, tileStarvationErr' = tileStarvationErr,
    partialDepClosureErr' = partialDepClosureErr, verifyRollbackErr' = verifyRollbackErr, heavyFfiCreepErr' = heavyFfiCreepErr,
  }

  action baseStep = any {
    enterZeroDeficitRegime,
    enterMemoryDeficitSingleAuth,
    executeTileSaturatedPrefill,
    retuneDynamicBudgetConservative,
    retuneDynamicBudgetAggressive,
    verifyCausalDependencyClosure,
    enforceStrictFastPathContract,
  }

  val invAr7DynamicBudgetConservation = (((100 + maxDraftPct) + maxKvPct) < minAccPct)
  val invAr7aDraftWithinDynamicBudget = (draftOverheadPct <= maxDraftPct)
  val invAr7bKvWithinDynamicBudget = (kvOverheadPct <= maxKvPct)
  val invAr7cNetBandwidthAmplification = (((100 + draftOverheadPct) + kvOverheadPct) < acceptedGainPct)
  val invAr8SingleAuthorityBound = (activeAuthorities <= 1)
  val invAr2Ar8ZeroDeficitZeroTax = ((memDeficit == 1) or ((activeAuthorities == 0) and (fragmentedSliceHandles == 0)))
  val invAr3ZeroCpuLayerSyncs = (cpuLayerSyncs == 0)
  val invAr9MatrixTileSaturation = (100 <= tileOccupancyPct)
  val invAr10CausalDependencyClosure = (uncoveredDeps == 0)
  val invAr6ZeroFfiAdditions = (ffiAdditions == 0)
  val invAr5ZeroSilentFallback = (silentFallbackErr == 0)
  val invZeroDraftInversion = (draftInversionErr == 0)
  val invZeroKvDominance = (kvDominanceErr == 0)
  val invZeroMultiAuthorityStack = (multiAuthorityStackErr == 0)
  val invZeroDeficitControlTax = (zeroDeficitControlTaxErr == 0)
  val invZeroTileStarvation = (tileStarvationErr == 0)
  val invZeroPartialDepClosure = (partialDepClosureErr == 0)
  val invZeroVerifyRollback = (verifyRollbackErr == 0)
  val invZeroHeavyFfiCreep = (heavyFfiCreepErr == 0)
  val invZeroStrictContractBypass = (strictContractBypassErr == 0)

  val invAll = all {
    invAr7DynamicBudgetConservation,
    invAr7aDraftWithinDynamicBudget,
    invAr7bKvWithinDynamicBudget,
    invAr7cNetBandwidthAmplification,
    invAr8SingleAuthorityBound,
    invAr2Ar8ZeroDeficitZeroTax,
    invAr3ZeroCpuLayerSyncs,
    invAr9MatrixTileSaturation,
    invAr10CausalDependencyClosure,
    invAr6ZeroFfiAdditions,
    invAr5ZeroSilentFallback,
    invZeroDraftInversion,
    invZeroKvDominance,
    invZeroMultiAuthorityStack,
    invZeroDeficitControlTax,
    invZeroTileStarvation,
    invZeroPartialDepClosure,
    invZeroVerifyRollback,
    invZeroHeavyFfiCreep,
    invZeroStrictContractBypass,
  }
}

module ics_roofline_and_engineering_constitution_spec {
  import ics_roofline_and_engineering_constitution_base.*
  export ics_roofline_and_engineering_constitution_base.*

  action step = baseStep

  run rooflineAndEngineeringConstitutionRun =
    init
      .then(enterZeroDeficitRegime)
      .then(executeTileSaturatedPrefill)
      .then(retuneDynamicBudgetConservative)
      .then(retuneDynamicBudgetAggressive)
      .then(verifyCausalDependencyClosure)
      .then(enforceStrictFastPathContract)
      .then(enterMemoryDeficitSingleAuth)
      .then(enterZeroDeficitRegime)
      .expect(and {
    (((100 + maxDraftPct) + maxKvPct) < minAccPct),
    (draftOverheadPct <= maxDraftPct),
    (kvOverheadPct <= maxKvPct),
    (minAccPct <= acceptedGainPct),
    (((100 + draftOverheadPct) + kvOverheadPct) < acceptedGainPct),
    (activeAuthorities <= 1),
    ((memDeficit == 1) or ((activeAuthorities == 0) and (fragmentedSliceHandles == 0))),
    (cpuLayerSyncs == 0),
    (100 <= tileOccupancyPct),
    (uncoveredDeps == 0),
    (ffiAdditions == 0),
    (silentFallbackErr == 0),
    (draftInversionErr == 0),
    (kvDominanceErr == 0),
    (multiAuthorityStackErr == 0),
    (zeroDeficitControlTaxErr == 0),
    (tileStarvationErr == 0),
    (partialDepClosureErr == 0),
    (verifyRollbackErr == 0),
    (heavyFfiCreepErr == 0),
    (strictContractBypassErr == 0)
  })
}

module neg1_draft_bandwidth_inversion {
  import ics_roofline_and_engineering_constitution_base.*

  action attackExcessiveDraftRatio: bool = all {
    draftInversionErr' = 1,
    draftOverheadPct' = 150,
    memDeficit' = memDeficit, maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, kvOverheadPct' = kvOverheadPct, acceptedGainPct' = acceptedGainPct,
    activeAuthorities' = activeAuthorities, fragmentedSliceHandles' = fragmentedSliceHandles, cpuLayerSyncs' = cpuLayerSyncs, tileOccupancyPct' = tileOccupancyPct, uncoveredDeps' = uncoveredDeps, ffiAdditions' = ffiAdditions,
    silentFallbackErr' = silentFallbackErr, kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr, tileStarvationErr' = tileStarvationErr, partialDepClosureErr' = partialDepClosureErr,
    verifyRollbackErr' = verifyRollbackErr, heavyFfiCreepErr' = heavyFfiCreepErr, strictContractBypassErr' = strictContractBypassErr,
  }

  action step = any {
    baseStep,
    attackExcessiveDraftRatio,
  }
}

module neg2_kv_bandwidth_dominance {
  import ics_roofline_and_engineering_constitution_base.*

  action attackUnboundedKvDominance: bool = all {
    kvDominanceErr' = 1,
    kvOverheadPct' = 120,
    memDeficit' = memDeficit, maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, acceptedGainPct' = acceptedGainPct,
    activeAuthorities' = activeAuthorities, fragmentedSliceHandles' = fragmentedSliceHandles, cpuLayerSyncs' = cpuLayerSyncs, tileOccupancyPct' = tileOccupancyPct, uncoveredDeps' = uncoveredDeps, ffiAdditions' = ffiAdditions,
    silentFallbackErr' = silentFallbackErr, draftInversionErr' = draftInversionErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr, tileStarvationErr' = tileStarvationErr, partialDepClosureErr' = partialDepClosureErr,
    verifyRollbackErr' = verifyRollbackErr, heavyFfiCreepErr' = heavyFfiCreepErr, strictContractBypassErr' = strictContractBypassErr,
  }

  action step = any {
    baseStep,
    attackUnboundedKvDominance,
  }
}

module neg3_multi_authority_stacking {
  import ics_roofline_and_engineering_constitution_base.*

  action attackStackMultipleAuthorities: bool = all {
    multiAuthorityStackErr' = 1,
    memDeficit' = 1,
    activeAuthorities' = 2,
    maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, kvOverheadPct' = kvOverheadPct, acceptedGainPct' = acceptedGainPct,
    fragmentedSliceHandles' = fragmentedSliceHandles, cpuLayerSyncs' = cpuLayerSyncs, tileOccupancyPct' = tileOccupancyPct, uncoveredDeps' = uncoveredDeps, ffiAdditions' = ffiAdditions, silentFallbackErr' = silentFallbackErr,
    draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr, tileStarvationErr' = tileStarvationErr, partialDepClosureErr' = partialDepClosureErr, verifyRollbackErr' = verifyRollbackErr,
    heavyFfiCreepErr' = heavyFfiCreepErr, strictContractBypassErr' = strictContractBypassErr,
  }

  action step = any {
    baseStep,
    attackStackMultipleAuthorities,
  }
}

module neg4_zero_deficit_control_tax {
  import ics_roofline_and_engineering_constitution_base.*

  action attackFragmentedControlOnZeroDeficit: bool = all {
    zeroDeficitControlTaxErr' = 1,
    memDeficit' = 0,
    activeAuthorities' = 1,
    fragmentedSliceHandles' = 1,
    maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, kvOverheadPct' = kvOverheadPct, acceptedGainPct' = acceptedGainPct,
    cpuLayerSyncs' = cpuLayerSyncs, tileOccupancyPct' = tileOccupancyPct, uncoveredDeps' = uncoveredDeps, ffiAdditions' = ffiAdditions, silentFallbackErr' = silentFallbackErr, draftInversionErr' = draftInversionErr,
    kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, tileStarvationErr' = tileStarvationErr, partialDepClosureErr' = partialDepClosureErr, verifyRollbackErr' = verifyRollbackErr, heavyFfiCreepErr' = heavyFfiCreepErr,
    strictContractBypassErr' = strictContractBypassErr,
  }

  action step = any {
    baseStep,
    attackFragmentedControlOnZeroDeficit,
  }
}

module neg5_matrix_tile_starvation {
  import ics_roofline_and_engineering_constitution_base.*

  action attackUnderfilledMatrixTilePrefill: bool = all {
    tileStarvationErr' = 1,
    tileOccupancyPct' = 25,
    cpuLayerSyncs' = 1,
    memDeficit' = memDeficit, maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, kvOverheadPct' = kvOverheadPct,
    acceptedGainPct' = acceptedGainPct, activeAuthorities' = activeAuthorities, fragmentedSliceHandles' = fragmentedSliceHandles, uncoveredDeps' = uncoveredDeps, ffiAdditions' = ffiAdditions, silentFallbackErr' = silentFallbackErr,
    draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr, partialDepClosureErr' = partialDepClosureErr, verifyRollbackErr' = verifyRollbackErr,
    heavyFfiCreepErr' = heavyFfiCreepErr, strictContractBypassErr' = strictContractBypassErr,
  }

  action step = any {
    baseStep,
    attackUnderfilledMatrixTilePrefill,
  }
}

module neg6_partial_dependency_closure {
  import ics_roofline_and_engineering_constitution_base.*

  action attackUncoveredCacheDependency: bool = all {
    partialDepClosureErr' = 1,
    uncoveredDeps' = 1,
    memDeficit' = memDeficit, maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, kvOverheadPct' = kvOverheadPct,
    acceptedGainPct' = acceptedGainPct, activeAuthorities' = activeAuthorities, fragmentedSliceHandles' = fragmentedSliceHandles, cpuLayerSyncs' = cpuLayerSyncs, tileOccupancyPct' = tileOccupancyPct, ffiAdditions' = ffiAdditions,
    silentFallbackErr' = silentFallbackErr, draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr, tileStarvationErr' = tileStarvationErr,
    verifyRollbackErr' = verifyRollbackErr, heavyFfiCreepErr' = heavyFfiCreepErr, strictContractBypassErr' = strictContractBypassErr,
  }

  action step = any {
    baseStep,
    attackUncoveredCacheDependency,
  }
}

module neg7_silent_slow_fallback {
  import ics_roofline_and_engineering_constitution_base.*

  action attackSilentFastPathDegradation: bool = all {
    silentFallbackErr' = 1,
    cpuLayerSyncs' = 1,
    memDeficit' = memDeficit, maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, kvOverheadPct' = kvOverheadPct,
    acceptedGainPct' = acceptedGainPct, activeAuthorities' = activeAuthorities, fragmentedSliceHandles' = fragmentedSliceHandles, tileOccupancyPct' = tileOccupancyPct, uncoveredDeps' = uncoveredDeps, ffiAdditions' = ffiAdditions,
    draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr, tileStarvationErr' = tileStarvationErr, partialDepClosureErr' = partialDepClosureErr,
    verifyRollbackErr' = verifyRollbackErr, heavyFfiCreepErr' = heavyFfiCreepErr, strictContractBypassErr' = strictContractBypassErr,
  }

  action step = any {
    baseStep,
    attackSilentFastPathDegradation,
  }
}

module neg8_multi_token_verify_rollback {
  import ics_roofline_and_engineering_constitution_base.*

  action attackVerifyRollback: bool = all {
    verifyRollbackErr' = 1,
    memDeficit' = memDeficit, maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, kvOverheadPct' = kvOverheadPct,
    acceptedGainPct' = acceptedGainPct, activeAuthorities' = activeAuthorities, fragmentedSliceHandles' = fragmentedSliceHandles, cpuLayerSyncs' = cpuLayerSyncs, tileOccupancyPct' = tileOccupancyPct, uncoveredDeps' = uncoveredDeps,
    ffiAdditions' = ffiAdditions, silentFallbackErr' = silentFallbackErr, draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr,
    tileStarvationErr' = tileStarvationErr, partialDepClosureErr' = partialDepClosureErr, heavyFfiCreepErr' = heavyFfiCreepErr, strictContractBypassErr' = strictContractBypassErr,
  }

  action step = any {
    baseStep,
    attackVerifyRollback,
  }
}

module neg9_heavy_ffi_actuator_creep {
  import ics_roofline_and_engineering_constitution_base.*

  action attackHeavyFfiExpansion: bool = all {
    heavyFfiCreepErr' = 1,
    ffiAdditions' = 1,
    memDeficit' = memDeficit, maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, kvOverheadPct' = kvOverheadPct,
    acceptedGainPct' = acceptedGainPct, activeAuthorities' = activeAuthorities, fragmentedSliceHandles' = fragmentedSliceHandles, cpuLayerSyncs' = cpuLayerSyncs, tileOccupancyPct' = tileOccupancyPct, uncoveredDeps' = uncoveredDeps,
    silentFallbackErr' = silentFallbackErr, draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr, tileStarvationErr' = tileStarvationErr,
    partialDepClosureErr' = partialDepClosureErr, verifyRollbackErr' = verifyRollbackErr, strictContractBypassErr' = strictContractBypassErr,
  }

  action step = any {
    baseStep,
    attackHeavyFfiExpansion,
  }
}

module neg10_strict_contract_bypass {
  import ics_roofline_and_engineering_constitution_base.*

  action attackSkipFailClosedContractGate: bool = all {
    strictContractBypassErr' = 1,
    memDeficit' = memDeficit, maxDraftPct' = maxDraftPct, maxKvPct' = maxKvPct, minAccPct' = minAccPct, draftOverheadPct' = draftOverheadPct, kvOverheadPct' = kvOverheadPct,
    acceptedGainPct' = acceptedGainPct, activeAuthorities' = activeAuthorities, fragmentedSliceHandles' = fragmentedSliceHandles, cpuLayerSyncs' = cpuLayerSyncs, tileOccupancyPct' = tileOccupancyPct, uncoveredDeps' = uncoveredDeps,
    ffiAdditions' = ffiAdditions, silentFallbackErr' = silentFallbackErr, draftInversionErr' = draftInversionErr, kvDominanceErr' = kvDominanceErr, multiAuthorityStackErr' = multiAuthorityStackErr, zeroDeficitControlTaxErr' = zeroDeficitControlTaxErr,
    tileStarvationErr' = tileStarvationErr, partialDepClosureErr' = partialDepClosureErr, verifyRollbackErr' = verifyRollbackErr, heavyFfiCreepErr' = heavyFfiCreepErr,
  }

  action step = any {
    baseStep,
    attackSkipFailClosedContractGate,
  }
}
