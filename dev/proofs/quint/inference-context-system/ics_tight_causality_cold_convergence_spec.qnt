// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsTightCausalityColdConvergenceSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_tight_causality_cold_convergence_base {
  var liveEpoch: int
  var styleSlotsUsed: int
  var styleSlotsCap: int
  var activeUnionCap: int
  var envCap: int
  var mconeSumHoleWaves: int
  var mconeBatchWaves: int
  var elisionSafetyErr: int
  var headNounRecurrentErr: int
  var hysteresisClobberErr: int
  var gdnDirtySkipErr: int
  var memoIsolationErr: int
  var spineFloorBreachErr: int
  var unionCapBreachErr: int
  var waveOvercountErr: int

  action init = all {
    liveEpoch' = 1,
    styleSlotsUsed' = 0,
    styleSlotsCap' = 2,
    activeUnionCap' = 0,
    envCap' = 29,
    mconeSumHoleWaves' = 0,
    mconeBatchWaves' = 0,
    elisionSafetyErr' = 0,
    headNounRecurrentErr' = 0,
    hysteresisClobberErr' = 0,
    gdnDirtySkipErr' = 0,
    memoIsolationErr' = 0,
    spineFloorBreachErr' = 0,
    unionCapBreachErr' = 0,
    waveOvercountErr' = 0,
  }

  action elideNonAdjacentTopicPrefix: bool = all {
    liveEpoch' = liveEpoch, styleSlotsUsed' = styleSlotsUsed, styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves,
    mconeBatchWaves' = mconeBatchWaves, elisionSafetyErr' = elisionSafetyErr, headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr,
    spineFloorBreachErr' = spineFloorBreachErr, unionCapBreachErr' = unionCapBreachErr, waveOvercountErr' = waveOvercountErr,
  }

  action expandPureAttnHeadNounTree: bool = all {
    liveEpoch' = liveEpoch, styleSlotsUsed' = styleSlotsUsed, styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves,
    mconeBatchWaves' = mconeBatchWaves, elisionSafetyErr' = elisionSafetyErr, headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr,
    spineFloorBreachErr' = spineFloorBreachErr, unionCapBreachErr' = unionCapBreachErr, waveOvercountErr' = waveOvercountErr,
  }

  action observeMajorityStyleVote: bool = all {
    styleSlotsUsed' = 2,
    liveEpoch' = liveEpoch, styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves, mconeBatchWaves' = mconeBatchWaves,
    elisionSafetyErr' = elisionSafetyErr, headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr, spineFloorBreachErr' = spineFloorBreachErr,
    unionCapBreachErr' = unionCapBreachErr, waveOvercountErr' = waveOvercountErr,
  }

  action skipCleanIdempotentGdnRestore: bool = all {
    liveEpoch' = liveEpoch, styleSlotsUsed' = styleSlotsUsed, styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves,
    mconeBatchWaves' = mconeBatchWaves, elisionSafetyErr' = elisionSafetyErr, headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr,
    spineFloorBreachErr' = spineFloorBreachErr, unionCapBreachErr' = unionCapBreachErr, waveOvercountErr' = waveOvercountErr,
  }

  action reuseTurnScopedCutPlanMemo: bool = all {
    liveEpoch' = liveEpoch, styleSlotsUsed' = styleSlotsUsed, styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves,
    mconeBatchWaves' = mconeBatchWaves, elisionSafetyErr' = elisionSafetyErr, headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr,
    spineFloorBreachErr' = spineFloorBreachErr, unionCapBreachErr' = unionCapBreachErr, waveOvercountErr' = waveOvercountErr,
  }

  action executeTightMoeFusedWave: bool = all {
    activeUnionCap' = envCap,
    liveEpoch' = liveEpoch, styleSlotsUsed' = styleSlotsUsed, styleSlotsCap' = styleSlotsCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves, mconeBatchWaves' = mconeBatchWaves,
    elisionSafetyErr' = elisionSafetyErr, headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr, spineFloorBreachErr' = spineFloorBreachErr,
    unionCapBreachErr' = unionCapBreachErr, waveOvercountErr' = waveOvercountErr,
  }

  action attributeMconeWaveShare: bool = all {
    mconeSumHoleWaves' = (mconeSumHoleWaves + 30),
    mconeBatchWaves' = (mconeBatchWaves + 30),
    liveEpoch' = liveEpoch, styleSlotsUsed' = styleSlotsUsed, styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, elisionSafetyErr' = elisionSafetyErr,
    headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr, spineFloorBreachErr' = spineFloorBreachErr, unionCapBreachErr' = unionCapBreachErr,
    waveOvercountErr' = waveOvercountErr,
  }

  action bumpEpochReset: bool = all {
    liveEpoch' = (liveEpoch + 1),
    styleSlotsUsed' = 0,
    styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves, mconeBatchWaves' = mconeBatchWaves, elisionSafetyErr' = elisionSafetyErr,
    headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr, spineFloorBreachErr' = spineFloorBreachErr, unionCapBreachErr' = unionCapBreachErr,
    waveOvercountErr' = waveOvercountErr,
  }

  action baseStep = any {
    elideNonAdjacentTopicPrefix,
    expandPureAttnHeadNounTree,
    observeMajorityStyleVote,
    skipCleanIdempotentGdnRestore,
    reuseTurnScopedCutPlanMemo,
    executeTightMoeFusedWave,
    attributeMconeWaveShare,
    bumpEpochReset,
  }

  val nd7TightCausalityAndWaveConservationInv = and {
    (styleSlotsUsed <= styleSlotsCap),
    (activeUnionCap <= envCap),
    (mconeSumHoleWaves == mconeBatchWaves)
  }
  val zeroNd7FaultsInv = and {
    (elisionSafetyErr == 0),
    (headNounRecurrentErr == 0),
    (hysteresisClobberErr == 0),
    (gdnDirtySkipErr == 0),
    (memoIsolationErr == 0),
    (spineFloorBreachErr == 0),
    (unionCapBreachErr == 0),
    (waveOvercountErr == 0)
  }

  val invAll = all {
    nd7TightCausalityAndWaveConservationInv,
    zeroNd7FaultsInv,
  }
}

module ics_tight_causality_cold_convergence_spec {
  import ics_tight_causality_cold_convergence_base.*
  export ics_tight_causality_cold_convergence_base.*

  action step = baseStep

  run happyPathTightCausalityColdConvergenceRun =
    init
      .then(elideNonAdjacentTopicPrefix)
      .then(expandPureAttnHeadNounTree)
      .then(observeMajorityStyleVote)
      .then(skipCleanIdempotentGdnRestore)
      .then(reuseTurnScopedCutPlanMemo)
      .then(executeTightMoeFusedWave)
      .then(attributeMconeWaveShare)
      .then(bumpEpochReset)
      .expect(and {
    (styleSlotsUsed <= styleSlotsCap),
    (activeUnionCap <= envCap),
    (mconeSumHoleWaves == mconeBatchWaves),
    (elisionSafetyErr == 0),
    (headNounRecurrentErr == 0),
    (hysteresisClobberErr == 0),
    (gdnDirtySkipErr == 0),
    (memoIsolationErr == 0),
    (spineFloorBreachErr == 0),
    (unionCapBreachErr == 0),
    (waveOvercountErr == 0)
  })
}

module neg1_nd7_prop_or_adjacent_elision {
  import ics_tight_causality_cold_convergence_base.*

  action attackPropOrAdjacentElision: bool = all {
    elisionSafetyErr' = 1,
    liveEpoch' = liveEpoch, styleSlotsUsed' = styleSlotsUsed, styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves,
    mconeBatchWaves' = mconeBatchWaves, headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr, spineFloorBreachErr' = spineFloorBreachErr,
    unionCapBreachErr' = unionCapBreachErr, waveOvercountErr' = waveOvercountErr,
  }

  action step = any {
    baseStep,
    attackPropOrAdjacentElision,
  }
}

module neg2_nd7_recurrent_head_noun_tree {
  import ics_tight_causality_cold_convergence_base.*

  action attackRecurrentHeadNounTree: bool = all {
    headNounRecurrentErr' = 1,
    liveEpoch' = liveEpoch, styleSlotsUsed' = styleSlotsUsed, styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves,
    mconeBatchWaves' = mconeBatchWaves, elisionSafetyErr' = elisionSafetyErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr, spineFloorBreachErr' = spineFloorBreachErr,
    unionCapBreachErr' = unionCapBreachErr, waveOvercountErr' = waveOvercountErr,
  }

  action step = any {
    baseStep,
    attackRecurrentHeadNounTree,
  }
}

module neg3_nd7_outlier_hysteresis_clobber {
  import ics_tight_causality_cold_convergence_base.*

  action attackOutlierHysteresisClobber: bool = all {
    hysteresisClobberErr' = 1,
    styleSlotsUsed' = (styleSlotsCap + 1),
    liveEpoch' = liveEpoch, styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves, mconeBatchWaves' = mconeBatchWaves,
    elisionSafetyErr' = elisionSafetyErr, headNounRecurrentErr' = headNounRecurrentErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr, spineFloorBreachErr' = spineFloorBreachErr, unionCapBreachErr' = unionCapBreachErr,
    waveOvercountErr' = waveOvercountErr,
  }

  action step = any {
    baseStep,
    attackOutlierHysteresisClobber,
  }
}

module neg4_nd7_dirty_gdn_restore_skip {
  import ics_tight_causality_cold_convergence_base.*

  action attackDirtyGdnRestoreSkip: bool = all {
    gdnDirtySkipErr' = 1,
    liveEpoch' = liveEpoch, styleSlotsUsed' = styleSlotsUsed, styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves,
    mconeBatchWaves' = mconeBatchWaves, elisionSafetyErr' = elisionSafetyErr, headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, memoIsolationErr' = memoIsolationErr, spineFloorBreachErr' = spineFloorBreachErr,
    unionCapBreachErr' = unionCapBreachErr, waveOvercountErr' = waveOvercountErr,
  }

  action step = any {
    baseStep,
    attackDirtyGdnRestoreSkip,
  }
}

module neg5_nd7_stale_epoch_or_tenant_memo_reuse {
  import ics_tight_causality_cold_convergence_base.*

  action attackStaleEpochOrTenantMemoReuse: bool = all {
    memoIsolationErr' = 1,
    liveEpoch' = liveEpoch, styleSlotsUsed' = styleSlotsUsed, styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves,
    mconeBatchWaves' = mconeBatchWaves, elisionSafetyErr' = elisionSafetyErr, headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, spineFloorBreachErr' = spineFloorBreachErr,
    unionCapBreachErr' = unionCapBreachErr, waveOvercountErr' = waveOvercountErr,
  }

  action step = any {
    baseStep,
    attackStaleEpochOrTenantMemoReuse,
  }
}

module neg6_nd7_spine_or_pred_floor_breach {
  import ics_tight_causality_cold_convergence_base.*

  action attackSpineOrPredFloorBreach: bool = all {
    spineFloorBreachErr' = 1,
    liveEpoch' = liveEpoch, styleSlotsUsed' = styleSlotsUsed, styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves,
    mconeBatchWaves' = mconeBatchWaves, elisionSafetyErr' = elisionSafetyErr, headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr,
    unionCapBreachErr' = unionCapBreachErr, waveOvercountErr' = waveOvercountErr,
  }

  action step = any {
    baseStep,
    attackSpineOrPredFloorBreach,
  }
}

module neg7_nd7_tight_union_cap_overflow {
  import ics_tight_causality_cold_convergence_base.*

  action attackTightUnionCapOverflow: bool = all {
    unionCapBreachErr' = 1,
    activeUnionCap' = (envCap + 12),
    liveEpoch' = liveEpoch, styleSlotsUsed' = styleSlotsUsed, styleSlotsCap' = styleSlotsCap, envCap' = envCap, mconeSumHoleWaves' = mconeSumHoleWaves, mconeBatchWaves' = mconeBatchWaves,
    elisionSafetyErr' = elisionSafetyErr, headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr, spineFloorBreachErr' = spineFloorBreachErr,
    waveOvercountErr' = waveOvercountErr,
  }

  action step = any {
    baseStep,
    attackTightUnionCapOverflow,
  }
}

module neg8_nd7_mcone_wave_double_count {
  import ics_tight_causality_cold_convergence_base.*

  action attackMconeWaveDoubleCount: bool = all {
    waveOvercountErr' = 1,
    mconeSumHoleWaves' = (mconeBatchWaves + 30),
    liveEpoch' = liveEpoch, styleSlotsUsed' = styleSlotsUsed, styleSlotsCap' = styleSlotsCap, activeUnionCap' = activeUnionCap, envCap' = envCap, mconeBatchWaves' = mconeBatchWaves,
    elisionSafetyErr' = elisionSafetyErr, headNounRecurrentErr' = headNounRecurrentErr, hysteresisClobberErr' = hysteresisClobberErr, gdnDirtySkipErr' = gdnDirtySkipErr, memoIsolationErr' = memoIsolationErr, spineFloorBreachErr' = spineFloorBreachErr,
    unionCapBreachErr' = unionCapBreachErr,
  }

  action step = any {
    baseStep,
    attackMconeWaveDoubleCount,
  }
}
