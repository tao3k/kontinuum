// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsMultiStratumVirtualEmmuKvCompositionSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_multi_stratum_virtual_emmu_kv_composition_base {
  var activeUmaUnits: int
  var maxUmaUnits: int
  var stageCapUnits: int
  var maxStageUnits: int
  var allocatedGpuUnits: int
  var freedGpuUnits: int
  var speculativeGpuUnits: int
  var cachedComposedCones: int
  var maxCachedCones: int
  var exactComposedHits: int
  var sharedPrefixStitches: int
  var coldConeCompositions: int
  var pinnedAnchorCoverageOps: int
  var transitiveDefeatPurges: int
  var epochFencePurges: int
  var fgDiskReadUnitsOnHit: int
  var ropePhaseErr: int
  var gdnSpliceErr: int
  var defeatedConeAdmitErr: int
  var staleOrForeignConeErr: int
  var unpinnedAnchorErr: int
  var c4OrderErr: int

  action init = all {
    activeUmaUnits' = 0,
    maxUmaUnits' = 2,
    stageCapUnits' = 0,
    maxStageUnits' = 1,
    allocatedGpuUnits' = 0,
    freedGpuUnits' = 0,
    speculativeGpuUnits' = 0,
    cachedComposedCones' = 0,
    maxCachedCones' = 4,
    exactComposedHits' = 0,
    sharedPrefixStitches' = 0,
    coldConeCompositions' = 0,
    pinnedAnchorCoverageOps' = 0,
    transitiveDefeatPurges' = 0,
    epochFencePurges' = 0,
    fgDiskReadUnitsOnHit' = 0,
    ropePhaseErr' = 0,
    gdnSpliceErr' = 0,
    defeatedConeAdmitErr' = 0,
    staleOrForeignConeErr' = 0,
    unpinnedAnchorErr' = 0,
    c4OrderErr' = 0,
  }

  action composeColdConeAndMemoize: bool = all {
    (cachedComposedCones < maxCachedCones),
    cachedComposedCones' = (cachedComposedCones + 1),
    coldConeCompositions' = (coldConeCompositions + 1),
    pinnedAnchorCoverageOps' = (pinnedAnchorCoverageOps + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, maxCachedCones' = maxCachedCones, exactComposedHits' = exactComposedHits, sharedPrefixStitches' = sharedPrefixStitches, transitiveDefeatPurges' = transitiveDefeatPurges, epochFencePurges' = epochFencePurges,
    fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, ropePhaseErr' = ropePhaseErr, gdnSpliceErr' = gdnSpliceErr, defeatedConeAdmitErr' = defeatedConeAdmitErr, staleOrForeignConeErr' = staleOrForeignConeErr, unpinnedAnchorErr' = unpinnedAnchorErr,
    c4OrderErr' = c4OrderErr,
  }

  action stitchSharedPrefixFirstStage: bool = all {
    (cachedComposedCones < maxCachedCones),
    (stageCapUnits == 0),
    (maxStageUnits >= 1),
    stageCapUnits' = 1,
    allocatedGpuUnits' = (allocatedGpuUnits + 1),
    cachedComposedCones' = (cachedComposedCones + 1),
    sharedPrefixStitches' = (sharedPrefixStitches + 1),
    pinnedAnchorCoverageOps' = (pinnedAnchorCoverageOps + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, maxStageUnits' = maxStageUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, maxCachedCones' = maxCachedCones,
    exactComposedHits' = exactComposedHits, coldConeCompositions' = coldConeCompositions, transitiveDefeatPurges' = transitiveDefeatPurges, epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, ropePhaseErr' = ropePhaseErr,
    gdnSpliceErr' = gdnSpliceErr, defeatedConeAdmitErr' = defeatedConeAdmitErr, staleOrForeignConeErr' = staleOrForeignConeErr, unpinnedAnchorErr' = unpinnedAnchorErr, c4OrderErr' = c4OrderErr,
  }

  action stitchSharedPrefixReuseStage: bool = all {
    (cachedComposedCones < maxCachedCones),
    (stageCapUnits >= 1),
    cachedComposedCones' = (cachedComposedCones + 1),
    sharedPrefixStitches' = (sharedPrefixStitches + 1),
    pinnedAnchorCoverageOps' = (pinnedAnchorCoverageOps + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, maxCachedCones' = maxCachedCones, exactComposedHits' = exactComposedHits, coldConeCompositions' = coldConeCompositions, transitiveDefeatPurges' = transitiveDefeatPurges, epochFencePurges' = epochFencePurges,
    fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, ropePhaseErr' = ropePhaseErr, gdnSpliceErr' = gdnSpliceErr, defeatedConeAdmitErr' = defeatedConeAdmitErr, staleOrForeignConeErr' = staleOrForeignConeErr, unpinnedAnchorErr' = unpinnedAnchorErr,
    c4OrderErr' = c4OrderErr,
  }

  action mountExactComposedPoolHitReuseStage: bool = all {
    (cachedComposedCones >= 1),
    (stageCapUnits >= 1),
    exactComposedHits' = (exactComposedHits + 1),
    pinnedAnchorCoverageOps' = (pinnedAnchorCoverageOps + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, cachedComposedCones' = cachedComposedCones, maxCachedCones' = maxCachedCones, sharedPrefixStitches' = sharedPrefixStitches, coldConeCompositions' = coldConeCompositions, transitiveDefeatPurges' = transitiveDefeatPurges,
    epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, ropePhaseErr' = ropePhaseErr, gdnSpliceErr' = gdnSpliceErr, defeatedConeAdmitErr' = defeatedConeAdmitErr, staleOrForeignConeErr' = staleOrForeignConeErr,
    unpinnedAnchorErr' = unpinnedAnchorErr, c4OrderErr' = c4OrderErr,
  }

  action transitiveDefeatPurgeOneCone: bool = all {
    (cachedComposedCones >= 1),
    cachedComposedCones' = (cachedComposedCones - 1),
    transitiveDefeatPurges' = (transitiveDefeatPurges + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, maxCachedCones' = maxCachedCones, exactComposedHits' = exactComposedHits, sharedPrefixStitches' = sharedPrefixStitches, coldConeCompositions' = coldConeCompositions, pinnedAnchorCoverageOps' = pinnedAnchorCoverageOps,
    epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, ropePhaseErr' = ropePhaseErr, gdnSpliceErr' = gdnSpliceErr, defeatedConeAdmitErr' = defeatedConeAdmitErr, staleOrForeignConeErr' = staleOrForeignConeErr,
    unpinnedAnchorErr' = unpinnedAnchorErr, c4OrderErr' = c4OrderErr,
  }

  action bumpEpochFencePurgeAllCones: bool = all {
    (epochFencePurges < 8),
    cachedComposedCones' = 0,
    epochFencePurges' = (epochFencePurges + 1),
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, maxCachedCones' = maxCachedCones, exactComposedHits' = exactComposedHits, sharedPrefixStitches' = sharedPrefixStitches, coldConeCompositions' = coldConeCompositions, pinnedAnchorCoverageOps' = pinnedAnchorCoverageOps,
    transitiveDefeatPurges' = transitiveDefeatPurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, ropePhaseErr' = ropePhaseErr, gdnSpliceErr' = gdnSpliceErr, defeatedConeAdmitErr' = defeatedConeAdmitErr, staleOrForeignConeErr' = staleOrForeignConeErr,
    unpinnedAnchorErr' = unpinnedAnchorErr, c4OrderErr' = c4OrderErr,
  }

  action releaseAllZeroLeak: bool = all {
    activeUmaUnits' = 0,
    stageCapUnits' = 0,
    freedGpuUnits' = ((freedGpuUnits + activeUmaUnits) + stageCapUnits),
    cachedComposedCones' = 0,
    maxUmaUnits' = maxUmaUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits, maxCachedCones' = maxCachedCones, exactComposedHits' = exactComposedHits,
    sharedPrefixStitches' = sharedPrefixStitches, coldConeCompositions' = coldConeCompositions, pinnedAnchorCoverageOps' = pinnedAnchorCoverageOps, transitiveDefeatPurges' = transitiveDefeatPurges, epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit,
    ropePhaseErr' = ropePhaseErr, gdnSpliceErr' = gdnSpliceErr, defeatedConeAdmitErr' = defeatedConeAdmitErr, staleOrForeignConeErr' = staleOrForeignConeErr, unpinnedAnchorErr' = unpinnedAnchorErr, c4OrderErr' = c4OrderErr,
  }

  action baseStep = any {
    composeColdConeAndMemoize,
    stitchSharedPrefixFirstStage,
    stitchSharedPrefixReuseStage,
    mountExactComposedPoolHitReuseStage,
    transitiveDefeatPurgeOneCone,
    bumpEpochFencePurgeAllCones,
    releaseAllZeroLeak,
  }

  val invUmaCapBounded = (activeUmaUnits <= maxUmaUnits)
  val invStageCapBounded = (stageCapUnits <= maxStageUnits)
  val invGpuConservation = (allocatedGpuUnits == ((activeUmaUnits + stageCapUnits) + freedGpuUnits))
  val invSpeculativeGpuZero = (speculativeGpuUnits == 0)
  val invCachedConesBounded = (cachedComposedCones <= maxCachedCones)
  val invZeroFgDiskOnPoolHit = (fgDiskReadUnitsOnHit == 0)
  val invZeroRopePhaseError = (ropePhaseErr == 0)
  val invZeroGdnSpliceError = (gdnSpliceErr == 0)
  val invZeroDefeatedConeZombie = (defeatedConeAdmitErr == 0)
  val invZeroStaleOrForeignCone = (staleOrForeignConeErr == 0)
  val invZeroUnpinnedStratumAnchor = (unpinnedAnchorErr == 0)
  val invZeroNonCanonicalC4Order = (c4OrderErr == 0)

  val invAll = all {
    invUmaCapBounded,
    invStageCapBounded,
    invGpuConservation,
    invSpeculativeGpuZero,
    invCachedConesBounded,
    invZeroFgDiskOnPoolHit,
    invZeroRopePhaseError,
    invZeroGdnSpliceError,
    invZeroDefeatedConeZombie,
    invZeroStaleOrForeignCone,
    invZeroUnpinnedStratumAnchor,
    invZeroNonCanonicalC4Order,
  }
}

module ics_multi_stratum_virtual_emmu_kv_composition_spec {
  import ics_multi_stratum_virtual_emmu_kv_composition_base.*
  export ics_multi_stratum_virtual_emmu_kv_composition_base.*

  action step = baseStep

  run multiStratumSharedPrefixStitchDefeatAndZeroLeakTest =
    init
      .then(composeColdConeAndMemoize)
      .then(stitchSharedPrefixFirstStage)
      .then(mountExactComposedPoolHitReuseStage)
      .then(transitiveDefeatPurgeOneCone)
      .then(stitchSharedPrefixReuseStage)
      .then(bumpEpochFencePurgeAllCones)
      .then(releaseAllZeroLeak)
      .expect(and {
    (coldConeCompositions == 1),
    (sharedPrefixStitches == 2),
    (exactComposedHits == 1),
    (transitiveDefeatPurges == 1),
    (pinnedAnchorCoverageOps == 4),
    (ropePhaseErr == 0),
    (gdnSpliceErr == 0),
    (defeatedConeAdmitErr == 0),
    (unpinnedAnchorErr == 0),
    (c4OrderErr == 0),
    (activeUmaUnits == 0),
    (stageCapUnits == 0),
    (allocatedGpuUnits == freedGpuUnits),
    invAll
  })
}

module neg1_naive_rope_blind_kv_concat_corrupts_phase {
  import ics_multi_stratum_virtual_emmu_kv_composition_base.*

  action bugBlindKvConcatWithoutDeltaRopeEvolution: bool = all {
    (ropePhaseErr == 0),
    ropePhaseErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, cachedComposedCones' = cachedComposedCones, maxCachedCones' = maxCachedCones, exactComposedHits' = exactComposedHits, sharedPrefixStitches' = sharedPrefixStitches, coldConeCompositions' = coldConeCompositions,
    pinnedAnchorCoverageOps' = pinnedAnchorCoverageOps, transitiveDefeatPurges' = transitiveDefeatPurges, epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, gdnSpliceErr' = gdnSpliceErr, defeatedConeAdmitErr' = defeatedConeAdmitErr,
    staleOrForeignConeErr' = staleOrForeignConeErr, unpinnedAnchorErr' = unpinnedAnchorErr, c4OrderErr' = c4OrderErr,
  }

  action step = any {
    baseStep,
    bugBlindKvConcatWithoutDeltaRopeEvolution,
  }
}

module neg2_gdn_state_splice_without_delta_recurrence {
  import ics_multi_stratum_virtual_emmu_kv_composition_base.*

  action bugSpliceStandaloneGdnStateWithoutRecurrence: bool = all {
    (gdnSpliceErr == 0),
    gdnSpliceErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, cachedComposedCones' = cachedComposedCones, maxCachedCones' = maxCachedCones, exactComposedHits' = exactComposedHits, sharedPrefixStitches' = sharedPrefixStitches, coldConeCompositions' = coldConeCompositions,
    pinnedAnchorCoverageOps' = pinnedAnchorCoverageOps, transitiveDefeatPurges' = transitiveDefeatPurges, epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, ropePhaseErr' = ropePhaseErr, defeatedConeAdmitErr' = defeatedConeAdmitErr,
    staleOrForeignConeErr' = staleOrForeignConeErr, unpinnedAnchorErr' = unpinnedAnchorErr, c4OrderErr' = c4OrderErr,
  }

  action step = any {
    baseStep,
    bugSpliceStandaloneGdnStateWithoutRecurrence,
  }
}

module neg3_defeated_constituent_stratum_zombie_cone {
  import ics_multi_stratum_virtual_emmu_kv_composition_base.*

  action bugAdmitComposedConeWithDefeatedConstituent: bool = all {
    (defeatedConeAdmitErr == 0),
    defeatedConeAdmitErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, cachedComposedCones' = cachedComposedCones, maxCachedCones' = maxCachedCones, exactComposedHits' = exactComposedHits, sharedPrefixStitches' = sharedPrefixStitches, coldConeCompositions' = coldConeCompositions,
    pinnedAnchorCoverageOps' = pinnedAnchorCoverageOps, transitiveDefeatPurges' = transitiveDefeatPurges, epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, ropePhaseErr' = ropePhaseErr, gdnSpliceErr' = gdnSpliceErr,
    staleOrForeignConeErr' = staleOrForeignConeErr, unpinnedAnchorErr' = unpinnedAnchorErr, c4OrderErr' = c4OrderErr,
  }

  action step = any {
    baseStep,
    bugAdmitComposedConeWithDefeatedConstituent,
  }
}

module neg4_stale_epoch_or_foreign_tenant_composed_cone {
  import ics_multi_stratum_virtual_emmu_kv_composition_base.*

  action bugAdmitStaleEpochOrForeignTenantComposedCone: bool = all {
    (staleOrForeignConeErr == 0),
    staleOrForeignConeErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, cachedComposedCones' = cachedComposedCones, maxCachedCones' = maxCachedCones, exactComposedHits' = exactComposedHits, sharedPrefixStitches' = sharedPrefixStitches, coldConeCompositions' = coldConeCompositions,
    pinnedAnchorCoverageOps' = pinnedAnchorCoverageOps, transitiveDefeatPurges' = transitiveDefeatPurges, epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, ropePhaseErr' = ropePhaseErr, gdnSpliceErr' = gdnSpliceErr,
    defeatedConeAdmitErr' = defeatedConeAdmitErr, unpinnedAnchorErr' = unpinnedAnchorErr, c4OrderErr' = c4OrderErr,
  }

  action step = any {
    baseStep,
    bugAdmitStaleEpochOrForeignTenantComposedCone,
  }
}

module neg5_unpinned_cross_stratum_super32_anchor {
  import ics_multi_stratum_virtual_emmu_kv_composition_base.*

  action bugSkipCrossStratumSuper32AnchorPinning: bool = all {
    (unpinnedAnchorErr == 0),
    unpinnedAnchorErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, cachedComposedCones' = cachedComposedCones, maxCachedCones' = maxCachedCones, exactComposedHits' = exactComposedHits, sharedPrefixStitches' = sharedPrefixStitches, coldConeCompositions' = coldConeCompositions,
    pinnedAnchorCoverageOps' = pinnedAnchorCoverageOps, transitiveDefeatPurges' = transitiveDefeatPurges, epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, ropePhaseErr' = ropePhaseErr, gdnSpliceErr' = gdnSpliceErr,
    defeatedConeAdmitErr' = defeatedConeAdmitErr, staleOrForeignConeErr' = staleOrForeignConeErr, c4OrderErr' = c4OrderErr,
  }

  action step = any {
    baseStep,
    bugSkipCrossStratumSuper32AnchorPinning,
  }
}

module neg6_noncanonical_c4_permutation_ambiguity {
  import ics_multi_stratum_virtual_emmu_kv_composition_base.*

  action bugAdmitNonCanonicalC4StratumPermutation: bool = all {
    (c4OrderErr == 0),
    c4OrderErr' = 1,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, stageCapUnits' = stageCapUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    speculativeGpuUnits' = speculativeGpuUnits, cachedComposedCones' = cachedComposedCones, maxCachedCones' = maxCachedCones, exactComposedHits' = exactComposedHits, sharedPrefixStitches' = sharedPrefixStitches, coldConeCompositions' = coldConeCompositions,
    pinnedAnchorCoverageOps' = pinnedAnchorCoverageOps, transitiveDefeatPurges' = transitiveDefeatPurges, epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, ropePhaseErr' = ropePhaseErr, gdnSpliceErr' = gdnSpliceErr,
    defeatedConeAdmitErr' = defeatedConeAdmitErr, staleOrForeignConeErr' = staleOrForeignConeErr, unpinnedAnchorErr' = unpinnedAnchorErr,
  }

  action step = any {
    baseStep,
    bugAdmitNonCanonicalC4StratumPermutation,
  }
}

module neg7_composed_cone_gpu_or_stage_leak_on_teardown {
  import ics_multi_stratum_virtual_emmu_kv_composition_base.*

  action bugReleaseComposedWorkspaceWithoutFreeingStage: bool = all {
    (stageCapUnits >= 1),
    stageCapUnits' = 0,
    activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, maxStageUnits' = maxStageUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits, speculativeGpuUnits' = speculativeGpuUnits,
    cachedComposedCones' = cachedComposedCones, maxCachedCones' = maxCachedCones, exactComposedHits' = exactComposedHits, sharedPrefixStitches' = sharedPrefixStitches, coldConeCompositions' = coldConeCompositions, pinnedAnchorCoverageOps' = pinnedAnchorCoverageOps,
    transitiveDefeatPurges' = transitiveDefeatPurges, epochFencePurges' = epochFencePurges, fgDiskReadUnitsOnHit' = fgDiskReadUnitsOnHit, ropePhaseErr' = ropePhaseErr, gdnSpliceErr' = gdnSpliceErr, defeatedConeAdmitErr' = defeatedConeAdmitErr,
    staleOrForeignConeErr' = staleOrForeignConeErr, unpinnedAnchorErr' = unpinnedAnchorErr, c4OrderErr' = c4OrderErr,
  }

  action step = any {
    baseStep,
    bugReleaseComposedWorkspaceWithoutFreeingStage,
  }
}
