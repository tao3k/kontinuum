// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHolographicBranchCoRoutingClosureSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_holographic_branch_corouting_closure_base {
  var liveBranches: int
  var maxBranches: int
  var liveCacheMib: int
  var maxCacheMib: int
  var allocBundles: int
  var freedBundles: int
  var liveEpoch: int
  var wavePromotes: int
  var maxWavePromotes: int
  var wiredMib: int
  var umaBudgetMib: int
  var completedEpoch: int
  var submitEpoch: int
  var staleBranchHitErr: int
  var foldMaskMismatchErr: int
  var umaOverflowErr: int
  var turnZeroCollideErr: int
  var staleScopeHitErr: int
  var singleWaveThrashErr: int
  var waveCapBreachErr: int
  var inflightEvictErr: int

  action init = all {
    liveBranches' = 0,
    maxBranches' = 8,
    liveCacheMib' = 0,
    maxCacheMib' = 256,
    allocBundles' = 0,
    freedBundles' = 0,
    liveEpoch' = 1,
    wavePromotes' = 0,
    maxWavePromotes' = 4,
    wiredMib' = 6602,
    umaBudgetMib' = 10325,
    completedEpoch' = 0,
    submitEpoch' = 0,
    staleBranchHitErr' = 0,
    foldMaskMismatchErr' = 0,
    umaOverflowErr' = 0,
    turnZeroCollideErr' = 0,
    staleScopeHitErr' = 0,
    singleWaveThrashErr' = 0,
    waveCapBreachErr' = 0,
    inflightEvictErr' = 0,
  }

  action insertBranchBundle: bool = all {
    (liveBranches < maxBranches),
    ((liveCacheMib + 32) <= maxCacheMib),
    liveBranches' = (liveBranches + 1),
    liveCacheMib' = (liveCacheMib + 32),
    allocBundles' = (allocBundles + 1),
    maxBranches' = maxBranches, maxCacheMib' = maxCacheMib, freedBundles' = freedBundles, liveEpoch' = liveEpoch, wavePromotes' = wavePromotes, maxWavePromotes' = maxWavePromotes,
    wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch, submitEpoch' = submitEpoch, staleBranchHitErr' = staleBranchHitErr, foldMaskMismatchErr' = foldMaskMismatchErr,
    umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr, staleScopeHitErr' = staleScopeHitErr, singleWaveThrashErr' = singleWaveThrashErr, waveCapBreachErr' = waveCapBreachErr, inflightEvictErr' = inflightEvictErr,
  }

  action evictLruBranchBundle: bool = all {
    (liveBranches >= 1),
    (liveCacheMib >= 32),
    liveBranches' = (liveBranches - 1),
    liveCacheMib' = (liveCacheMib - 32),
    freedBundles' = (freedBundles + 1),
    maxBranches' = maxBranches, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, liveEpoch' = liveEpoch, wavePromotes' = wavePromotes, maxWavePromotes' = maxWavePromotes,
    wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch, submitEpoch' = submitEpoch, staleBranchHitErr' = staleBranchHitErr, foldMaskMismatchErr' = foldMaskMismatchErr,
    umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr, staleScopeHitErr' = staleScopeHitErr, singleWaveThrashErr' = singleWaveThrashErr, waveCapBreachErr' = waveCapBreachErr, inflightEvictErr' = inflightEvictErr,
  }

  action blitMountCachedBranch: bool = all {
    (liveBranches >= 1),
    (completedEpoch <= submitEpoch),
    wavePromotes' = 0,
    submitEpoch' = (submitEpoch + 1),
    liveBranches' = liveBranches, maxBranches' = maxBranches, liveCacheMib' = liveCacheMib, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, freedBundles' = freedBundles,
    liveEpoch' = liveEpoch, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch, staleBranchHitErr' = staleBranchHitErr,
    foldMaskMismatchErr' = foldMaskMismatchErr, umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr, staleScopeHitErr' = staleScopeHitErr, singleWaveThrashErr' = singleWaveThrashErr, waveCapBreachErr' = waveCapBreachErr,
    inflightEvictErr' = inflightEvictErr,
  }

  action bumpEpochFlushCache: bool = all {
    liveBranches' = 0,
    liveCacheMib' = 0,
    freedBundles' = (freedBundles + liveBranches),
    liveEpoch' = (liveEpoch + 1),
    wavePromotes' = 0,
    maxBranches' = maxBranches, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib,
    completedEpoch' = completedEpoch, submitEpoch' = submitEpoch, staleBranchHitErr' = staleBranchHitErr, foldMaskMismatchErr' = foldMaskMismatchErr, umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr,
    staleScopeHitErr' = staleScopeHitErr, singleWaveThrashErr' = singleWaveThrashErr, waveCapBreachErr' = waveCapBreachErr, inflightEvictErr' = inflightEvictErr,
  }

  action scopedTraceW16Wave: bool = all {
    (completedEpoch <= submitEpoch),
    wavePromotes' = 0,
    submitEpoch' = (submitEpoch + 1),
    liveBranches' = liveBranches, maxBranches' = maxBranches, liveCacheMib' = liveCacheMib, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, freedBundles' = freedBundles,
    liveEpoch' = liveEpoch, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch, staleBranchHitErr' = staleBranchHitErr,
    foldMaskMismatchErr' = foldMaskMismatchErr, umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr, staleScopeHitErr' = staleScopeHitErr, singleWaveThrashErr' = singleWaveThrashErr, waveCapBreachErr' = waveCapBreachErr,
    inflightEvictErr' = inflightEvictErr,
  }

  action budgetedMoePromote: bool = all {
    (wavePromotes < maxWavePromotes),
    (completedEpoch == submitEpoch),
    wavePromotes' = (wavePromotes + 1),
    liveBranches' = liveBranches, maxBranches' = maxBranches, liveCacheMib' = liveCacheMib, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, freedBundles' = freedBundles,
    liveEpoch' = liveEpoch, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch, submitEpoch' = submitEpoch,
    staleBranchHitErr' = staleBranchHitErr, foldMaskMismatchErr' = foldMaskMismatchErr, umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr, staleScopeHitErr' = staleScopeHitErr, singleWaveThrashErr' = singleWaveThrashErr,
    waveCapBreachErr' = waveCapBreachErr, inflightEvictErr' = inflightEvictErr,
  }

  action affinityPrewarmAdvise: bool = all {
    (wiredMib <= umaBudgetMib),
    liveBranches' = liveBranches, maxBranches' = maxBranches, liveCacheMib' = liveCacheMib, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, freedBundles' = freedBundles,
    liveEpoch' = liveEpoch, wavePromotes' = wavePromotes, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch,
    submitEpoch' = submitEpoch, staleBranchHitErr' = staleBranchHitErr, foldMaskMismatchErr' = foldMaskMismatchErr, umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr, staleScopeHitErr' = staleScopeHitErr,
    singleWaveThrashErr' = singleWaveThrashErr, waveCapBreachErr' = waveCapBreachErr, inflightEvictErr' = inflightEvictErr,
  }

  action completeGpuEpoch: bool = all {
    (completedEpoch <= submitEpoch),
    completedEpoch' = submitEpoch,
    liveBranches' = liveBranches, maxBranches' = maxBranches, liveCacheMib' = liveCacheMib, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, freedBundles' = freedBundles,
    liveEpoch' = liveEpoch, wavePromotes' = wavePromotes, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, submitEpoch' = submitEpoch,
    staleBranchHitErr' = staleBranchHitErr, foldMaskMismatchErr' = foldMaskMismatchErr, umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr, staleScopeHitErr' = staleScopeHitErr, singleWaveThrashErr' = singleWaveThrashErr,
    waveCapBreachErr' = waveCapBreachErr, inflightEvictErr' = inflightEvictErr,
  }

  action baseStep = any {
    insertBranchBundle,
    evictLruBranchBundle,
    blitMountCachedBranch,
    bumpEpochFlushCache,
    scopedTraceW16Wave,
    budgetedMoePromote,
    affinityPrewarmAdvise,
    completeGpuEpoch,
  }

  val hcBranchUmaAndPromotionInv = and {
    (liveBranches <= maxBranches),
    (liveCacheMib <= maxCacheMib),
    ((freedBundles + liveBranches) == allocBundles),
    (wavePromotes <= maxWavePromotes),
    (wiredMib <= umaBudgetMib),
    (completedEpoch <= submitEpoch)
  }
  val zeroHcFaultsInv = and {
    (staleBranchHitErr == 0),
    (foldMaskMismatchErr == 0),
    (umaOverflowErr == 0),
    (turnZeroCollideErr == 0),
    (staleScopeHitErr == 0),
    (singleWaveThrashErr == 0),
    (waveCapBreachErr == 0),
    (inflightEvictErr == 0)
  }

  val invAll = all {
    hcBranchUmaAndPromotionInv,
    zeroHcFaultsInv,
  }
}

module ics_holographic_branch_corouting_closure_spec {
  import ics_holographic_branch_corouting_closure_base.*
  export ics_holographic_branch_corouting_closure_base.*

  action step = baseStep

  run happyPathHolographicBranchCoRoutingClosureRun =
    init
      .then(insertBranchBundle)
      .then(insertBranchBundle)
      .then(affinityPrewarmAdvise)
      .then(blitMountCachedBranch)
      .then(completeGpuEpoch)
      .then(scopedTraceW16Wave)
      .then(completeGpuEpoch)
      .then(budgetedMoePromote)
      .then(evictLruBranchBundle)
      .then(bumpEpochFlushCache)
      .expect(and {
    (liveBranches == 0),
    (liveCacheMib == 0),
    (freedBundles == allocBundles),
    (wavePromotes <= maxWavePromotes),
    (wiredMib <= umaBudgetMib),
    (completedEpoch == submitEpoch),
    (staleBranchHitErr == 0),
    (foldMaskMismatchErr == 0),
    (umaOverflowErr == 0),
    (turnZeroCollideErr == 0),
    (staleScopeHitErr == 0),
    (singleWaveThrashErr == 0),
    (waveCapBreachErr == 0),
    (inflightEvictErr == 0)
  })
}

module neg1_stale_branch_epoch_hit {
  import ics_holographic_branch_corouting_closure_base.*

  action attackStaleBranchEpochHit: bool = all {
    staleBranchHitErr' = 1,
    liveBranches' = liveBranches, maxBranches' = maxBranches, liveCacheMib' = liveCacheMib, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, freedBundles' = freedBundles,
    liveEpoch' = liveEpoch, wavePromotes' = wavePromotes, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch,
    submitEpoch' = submitEpoch, foldMaskMismatchErr' = foldMaskMismatchErr, umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr, staleScopeHitErr' = staleScopeHitErr, singleWaveThrashErr' = singleWaveThrashErr,
    waveCapBreachErr' = waveCapBreachErr, inflightEvictErr' = inflightEvictErr,
  }

  action step = any {
    baseStep,
    attackStaleBranchEpochHit,
  }
}

module neg2_fold_mask_mismatch_hit {
  import ics_holographic_branch_corouting_closure_base.*

  action attackFoldMaskMismatchHit: bool = all {
    foldMaskMismatchErr' = 1,
    liveBranches' = liveBranches, maxBranches' = maxBranches, liveCacheMib' = liveCacheMib, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, freedBundles' = freedBundles,
    liveEpoch' = liveEpoch, wavePromotes' = wavePromotes, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch,
    submitEpoch' = submitEpoch, staleBranchHitErr' = staleBranchHitErr, umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr, staleScopeHitErr' = staleScopeHitErr, singleWaveThrashErr' = singleWaveThrashErr,
    waveCapBreachErr' = waveCapBreachErr, inflightEvictErr' = inflightEvictErr,
  }

  action step = any {
    baseStep,
    attackFoldMaskMismatchHit,
  }
}

module neg3_uma_cache_overflow {
  import ics_holographic_branch_corouting_closure_base.*

  action attackUmaCacheOverflow: bool = all {
    umaOverflowErr' = 1,
    liveBranches' = liveBranches, maxBranches' = maxBranches, liveCacheMib' = liveCacheMib, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, freedBundles' = freedBundles,
    liveEpoch' = liveEpoch, wavePromotes' = wavePromotes, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch,
    submitEpoch' = submitEpoch, staleBranchHitErr' = staleBranchHitErr, foldMaskMismatchErr' = foldMaskMismatchErr, turnZeroCollideErr' = turnZeroCollideErr, staleScopeHitErr' = staleScopeHitErr, singleWaveThrashErr' = singleWaveThrashErr,
    waveCapBreachErr' = waveCapBreachErr, inflightEvictErr' = inflightEvictErr,
  }

  action step = any {
    baseStep,
    attackUmaCacheOverflow,
  }
}

module neg4_turn_zero_topic_collision {
  import ics_holographic_branch_corouting_closure_base.*

  action attackTurnZeroTopicCollision: bool = all {
    turnZeroCollideErr' = 1,
    liveBranches' = liveBranches, maxBranches' = maxBranches, liveCacheMib' = liveCacheMib, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, freedBundles' = freedBundles,
    liveEpoch' = liveEpoch, wavePromotes' = wavePromotes, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch,
    submitEpoch' = submitEpoch, staleBranchHitErr' = staleBranchHitErr, foldMaskMismatchErr' = foldMaskMismatchErr, umaOverflowErr' = umaOverflowErr, staleScopeHitErr' = staleScopeHitErr, singleWaveThrashErr' = singleWaveThrashErr,
    waveCapBreachErr' = waveCapBreachErr, inflightEvictErr' = inflightEvictErr,
  }

  action step = any {
    baseStep,
    attackTurnZeroTopicCollision,
  }
}

module neg5_stale_scoped_trace_hit {
  import ics_holographic_branch_corouting_closure_base.*

  action attackStaleScopedTraceHit: bool = all {
    staleScopeHitErr' = 1,
    liveBranches' = liveBranches, maxBranches' = maxBranches, liveCacheMib' = liveCacheMib, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, freedBundles' = freedBundles,
    liveEpoch' = liveEpoch, wavePromotes' = wavePromotes, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch,
    submitEpoch' = submitEpoch, staleBranchHitErr' = staleBranchHitErr, foldMaskMismatchErr' = foldMaskMismatchErr, umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr, singleWaveThrashErr' = singleWaveThrashErr,
    waveCapBreachErr' = waveCapBreachErr, inflightEvictErr' = inflightEvictErr,
  }

  action step = any {
    baseStep,
    attackStaleScopedTraceHit,
  }
}

module neg6_single_wave_iommu_thrash {
  import ics_holographic_branch_corouting_closure_base.*

  action attackSingleWaveIommuThrash: bool = all {
    singleWaveThrashErr' = 1,
    liveBranches' = liveBranches, maxBranches' = maxBranches, liveCacheMib' = liveCacheMib, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, freedBundles' = freedBundles,
    liveEpoch' = liveEpoch, wavePromotes' = wavePromotes, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch,
    submitEpoch' = submitEpoch, staleBranchHitErr' = staleBranchHitErr, foldMaskMismatchErr' = foldMaskMismatchErr, umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr, staleScopeHitErr' = staleScopeHitErr,
    waveCapBreachErr' = waveCapBreachErr, inflightEvictErr' = inflightEvictErr,
  }

  action step = any {
    baseStep,
    attackSingleWaveIommuThrash,
  }
}

module neg7_wave_promotion_cap_breach {
  import ics_holographic_branch_corouting_closure_base.*

  action attackWavePromotionCapBreach: bool = all {
    waveCapBreachErr' = 1,
    liveBranches' = liveBranches, maxBranches' = maxBranches, liveCacheMib' = liveCacheMib, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, freedBundles' = freedBundles,
    liveEpoch' = liveEpoch, wavePromotes' = wavePromotes, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch,
    submitEpoch' = submitEpoch, staleBranchHitErr' = staleBranchHitErr, foldMaskMismatchErr' = foldMaskMismatchErr, umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr, staleScopeHitErr' = staleScopeHitErr,
    singleWaveThrashErr' = singleWaveThrashErr, inflightEvictErr' = inflightEvictErr,
  }

  action step = any {
    baseStep,
    attackWavePromotionCapBreach,
  }
}

module neg8_inflight_victim_evict {
  import ics_holographic_branch_corouting_closure_base.*

  action attackInflightVictimEvict: bool = all {
    inflightEvictErr' = 1,
    liveBranches' = liveBranches, maxBranches' = maxBranches, liveCacheMib' = liveCacheMib, maxCacheMib' = maxCacheMib, allocBundles' = allocBundles, freedBundles' = freedBundles,
    liveEpoch' = liveEpoch, wavePromotes' = wavePromotes, maxWavePromotes' = maxWavePromotes, wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, completedEpoch' = completedEpoch,
    submitEpoch' = submitEpoch, staleBranchHitErr' = staleBranchHitErr, foldMaskMismatchErr' = foldMaskMismatchErr, umaOverflowErr' = umaOverflowErr, turnZeroCollideErr' = turnZeroCollideErr, staleScopeHitErr' = staleScopeHitErr,
    singleWaveThrashErr' = singleWaveThrashErr, waveCapBreachErr' = waveCapBreachErr,
  }

  action step = any {
    baseStep,
    attackInflightVictimEvict,
  }
}
