// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsSingleAuthorityCoroutingAndMconeBulkPrefillSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_single_authority_corouting_and_mcone_bulk_prefill_base {
  var liveEpoch: int
  var stageCap: int
  var activeUnion: int
  var mconeScatterNodes: int
  var priorConfirmCount: int
  var stackedCorouteErr: int
  var zeroWeightLeakErr: int
  var unconfinedLookaheadErr: int
  var scatterOverlapErr: int
  var gdnRecycleBulkErr: int
  var zeroUlpTailPruneErr: int
  var outlierHijackErr: int
  var verifyRowMutatedErr: int

  action init = all {
    liveEpoch' = 1,
    stageCap' = 48,
    activeUnion' = 0,
    mconeScatterNodes' = 0,
    priorConfirmCount' = 0,
    stackedCorouteErr' = 0,
    zeroWeightLeakErr' = 0,
    unconfinedLookaheadErr' = 0,
    scatterOverlapErr' = 0,
    gdnRecycleBulkErr' = 0,
    zeroUlpTailPruneErr' = 0,
    outlierHijackErr' = 0,
    verifyRowMutatedErr' = 0,
  }

  action bypassGpuCorouterUnderSlab: bool = all {
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeUnion' = activeUnion, mconeScatterNodes' = mconeScatterNodes, priorConfirmCount' = priorConfirmCount, stackedCorouteErr' = stackedCorouteErr,
    zeroWeightLeakErr' = zeroWeightLeakErr, unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr,
    verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action confineLookaheadToVerify: bool = all {
    activeUnion' = 24,
    liveEpoch' = liveEpoch, stageCap' = stageCap, mconeScatterNodes' = mconeScatterNodes, priorConfirmCount' = priorConfirmCount, stackedCorouteErr' = stackedCorouteErr, zeroWeightLeakErr' = zeroWeightLeakErr,
    unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action execMconeTreeScatter: bool = all {
    mconeScatterNodes' = 49,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeUnion' = activeUnion, priorConfirmCount' = priorConfirmCount, stackedCorouteErr' = stackedCorouteErr, zeroWeightLeakErr' = zeroWeightLeakErr,
    unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action execMconeGdnBulkReverse: bool = all {
    mconeScatterNodes' = 26,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeUnion' = activeUnion, priorConfirmCount' = priorConfirmCount, stackedCorouteErr' = stackedCorouteErr, zeroWeightLeakErr' = zeroWeightLeakErr,
    unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action execPoolFreeTailVerify: bool = all {
    activeUnion' = 36,
    liveEpoch' = liveEpoch, stageCap' = stageCap, mconeScatterNodes' = mconeScatterNodes, priorConfirmCount' = priorConfirmCount, stackedCorouteErr' = stackedCorouteErr, zeroWeightLeakErr' = zeroWeightLeakErr,
    unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action observeOutlierHoldPrior: bool = all {
    priorConfirmCount' = 1,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeUnion' = activeUnion, mconeScatterNodes' = mconeScatterNodes, stackedCorouteErr' = stackedCorouteErr, zeroWeightLeakErr' = zeroWeightLeakErr,
    unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action confirmNativeDisplacePrior: bool = all {
    priorConfirmCount' = 2,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeUnion' = activeUnion, mconeScatterNodes' = mconeScatterNodes, stackedCorouteErr' = stackedCorouteErr, zeroWeightLeakErr' = zeroWeightLeakErr,
    unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action bumpEpochReset: bool = all {
    liveEpoch' = (liveEpoch + 1),
    activeUnion' = 0,
    mconeScatterNodes' = 0,
    priorConfirmCount' = 0,
    stageCap' = stageCap, stackedCorouteErr' = stackedCorouteErr, zeroWeightLeakErr' = zeroWeightLeakErr, unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr,
    zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action baseStep = any {
    bypassGpuCorouterUnderSlab,
    confineLookaheadToVerify,
    execMconeTreeScatter,
    execMconeGdnBulkReverse,
    execPoolFreeTailVerify,
    observeOutlierHoldPrior,
    confirmNativeDisplacePrior,
    bumpEpochReset,
  }

  val nd9SingleAuthorityAndMconeBoundsInv = and {
    (activeUnion <= stageCap),
    (mconeScatterNodes <= 64)
  }
  val zeroNd9FaultsInv = and {
    (stackedCorouteErr == 0),
    (zeroWeightLeakErr == 0),
    (unconfinedLookaheadErr == 0),
    (scatterOverlapErr == 0),
    (gdnRecycleBulkErr == 0),
    (zeroUlpTailPruneErr == 0),
    (outlierHijackErr == 0),
    (verifyRowMutatedErr == 0)
  }

  val invAll = all {
    nd9SingleAuthorityAndMconeBoundsInv,
    zeroNd9FaultsInv,
  }
}

module ics_single_authority_corouting_and_mcone_bulk_prefill_spec {
  import ics_single_authority_corouting_and_mcone_bulk_prefill_base.*
  export ics_single_authority_corouting_and_mcone_bulk_prefill_base.*

  action step = baseStep

  run happyPathSingleAuthorityCoroutingAndMconeBulkPrefillRun =
    init
      .then(bypassGpuCorouterUnderSlab)
      .then(confineLookaheadToVerify)
      .then(execMconeTreeScatter)
      .then(execMconeGdnBulkReverse)
      .then(execPoolFreeTailVerify)
      .then(observeOutlierHoldPrior)
      .then(confirmNativeDisplacePrior)
      .then(bumpEpochReset)
      .expect(and {
    (activeUnion <= stageCap),
    (mconeScatterNodes <= 64),
    (stackedCorouteErr == 0),
    (zeroWeightLeakErr == 0),
    (unconfinedLookaheadErr == 0),
    (scatterOverlapErr == 0),
    (gdnRecycleBulkErr == 0),
    (zeroUlpTailPruneErr == 0),
    (outlierHijackErr == 0),
    (verifyRowMutatedErr == 0)
  })
}

module neg1_nd9_stacked_gpu_host_coroute {
  import ics_single_authority_corouting_and_mcone_bulk_prefill_base.*

  action attackStackedGpuHostCoroute: bool = all {
    stackedCorouteErr' = 1,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeUnion' = activeUnion, mconeScatterNodes' = mconeScatterNodes, priorConfirmCount' = priorConfirmCount, zeroWeightLeakErr' = zeroWeightLeakErr,
    unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action step = any {
    baseStep,
    attackStackedGpuHostCoroute,
  }
}

module neg2_nd9_zero_weight_leak {
  import ics_single_authority_corouting_and_mcone_bulk_prefill_base.*

  action attackZeroWeightLeak: bool = all {
    zeroWeightLeakErr' = 1,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeUnion' = activeUnion, mconeScatterNodes' = mconeScatterNodes, priorConfirmCount' = priorConfirmCount, stackedCorouteErr' = stackedCorouteErr,
    unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action step = any {
    baseStep,
    attackZeroWeightLeak,
  }
}

module neg3_nd9_unconfined_lookahead_spill {
  import ics_single_authority_corouting_and_mcone_bulk_prefill_base.*

  action attackUnconfinedLookaheadSpill: bool = all {
    unconfinedLookaheadErr' = 1,
    activeUnion' = (stageCap + 16),
    liveEpoch' = liveEpoch, stageCap' = stageCap, mconeScatterNodes' = mconeScatterNodes, priorConfirmCount' = priorConfirmCount, stackedCorouteErr' = stackedCorouteErr, zeroWeightLeakErr' = zeroWeightLeakErr,
    scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action step = any {
    baseStep,
    attackUnconfinedLookaheadSpill,
  }
}

module neg4_nd9_mcone_scatter_overlap {
  import ics_single_authority_corouting_and_mcone_bulk_prefill_base.*

  action attackMconeScatterOverlap: bool = all {
    scatterOverlapErr' = 1,
    mconeScatterNodes' = 72,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeUnion' = activeUnion, priorConfirmCount' = priorConfirmCount, stackedCorouteErr' = stackedCorouteErr, zeroWeightLeakErr' = zeroWeightLeakErr,
    unconfinedLookaheadErr' = unconfinedLookaheadErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action step = any {
    baseStep,
    attackMconeScatterOverlap,
  }
}

module neg5_nd9_gdn_bulk_recycled_queue {
  import ics_single_authority_corouting_and_mcone_bulk_prefill_base.*

  action attackGdnBulkRecycledQueue: bool = all {
    gdnRecycleBulkErr' = 1,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeUnion' = activeUnion, mconeScatterNodes' = mconeScatterNodes, priorConfirmCount' = priorConfirmCount, stackedCorouteErr' = stackedCorouteErr,
    zeroWeightLeakErr' = zeroWeightLeakErr, unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action step = any {
    baseStep,
    attackGdnBulkRecycledQueue,
  }
}

module neg6_nd9_zero_ulp_tail_prune {
  import ics_single_authority_corouting_and_mcone_bulk_prefill_base.*

  action attackZeroUlpTailPrune: bool = all {
    zeroUlpTailPruneErr' = 1,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeUnion' = activeUnion, mconeScatterNodes' = mconeScatterNodes, priorConfirmCount' = priorConfirmCount, stackedCorouteErr' = stackedCorouteErr,
    zeroWeightLeakErr' = zeroWeightLeakErr, unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, outlierHijackErr' = outlierHijackErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action step = any {
    baseStep,
    attackZeroUlpTailPrune,
  }
}

module neg7_nd9_single_outlier_hijack {
  import ics_single_authority_corouting_and_mcone_bulk_prefill_base.*

  action attackSingleOutlierHijack: bool = all {
    outlierHijackErr' = 1,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeUnion' = activeUnion, mconeScatterNodes' = mconeScatterNodes, priorConfirmCount' = priorConfirmCount, stackedCorouteErr' = stackedCorouteErr,
    zeroWeightLeakErr' = zeroWeightLeakErr, unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, verifyRowMutatedErr' = verifyRowMutatedErr,
  }

  action step = any {
    baseStep,
    attackSingleOutlierHijack,
  }
}

module neg8_nd9_verify_row_mutated {
  import ics_single_authority_corouting_and_mcone_bulk_prefill_base.*

  action attackVerifyRowMutated: bool = all {
    verifyRowMutatedErr' = 1,
    liveEpoch' = liveEpoch, stageCap' = stageCap, activeUnion' = activeUnion, mconeScatterNodes' = mconeScatterNodes, priorConfirmCount' = priorConfirmCount, stackedCorouteErr' = stackedCorouteErr,
    zeroWeightLeakErr' = zeroWeightLeakErr, unconfinedLookaheadErr' = unconfinedLookaheadErr, scatterOverlapErr' = scatterOverlapErr, gdnRecycleBulkErr' = gdnRecycleBulkErr, zeroUlpTailPruneErr' = zeroUlpTailPruneErr, outlierHijackErr' = outlierHijackErr,
  }

  action step = any {
    baseStep,
    attackVerifyRowMutated,
  }
}
