// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsEntropyWeightedLayerQuotaSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_entropy_weighted_layer_quota_base {
  var budgetBytes: int
  var strideBytes: int
  var topK: int
  var nExperts: int
  var capLayerLow: int
  var capLayerHigh: int
  var dcapLow: int
  var dcapHigh: int
  var bcapLow: int
  var bcapHigh: int
  var dynQuotaLow: int
  var dynQuotaHigh: int
  var submitEpoch: int
  var compEpoch: int
  var observedScopes: int
  var minSupport: int
  var defaultSupportMin: int
  var rebalancePhase: int
  var byteOvershootErr: int
  var capBoundErr: int
  var growBeforeShrinkErr: int
  var perLayerBloatErr: int
  var bcapMismatchErr: int
  var singleScopeHijackErr: int
  var unquiescedRebalErr: int

  action init = all {
    budgetBytes' = 166400,
    strideBytes' = 3200,
    topK' = 8,
    nExperts' = 128,
    capLayerLow' = 26,
    capLayerHigh' = 26,
    dcapLow' = 9,
    dcapHigh' = 9,
    bcapLow' = 9,
    bcapHigh' = 9,
    dynQuotaLow' = 14,
    dynQuotaHigh' = 14,
    submitEpoch' = 1,
    compEpoch' = 1,
    observedScopes' = 1,
    minSupport' = 2,
    defaultSupportMin' = 1,
    rebalancePhase' = 0,
    byteOvershootErr' = 0,
    capBoundErr' = 0,
    growBeforeShrinkErr' = 0,
    perLayerBloatErr' = 0,
    bcapMismatchErr' = 0,
    singleScopeHijackErr' = 0,
    unquiescedRebalErr' = 0,
  }

  action observeMultiScopeRouting: bool = all {
    (observedScopes < 4),
    observedScopes' = (observedScopes + 1),
    defaultSupportMin' = minSupport,
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerLow' = capLayerLow, capLayerHigh' = capLayerHigh,
    dcapLow' = dcapLow, dcapHigh' = dcapHigh, bcapLow' = bcapLow, bcapHigh' = bcapHigh, dynQuotaLow' = dynQuotaLow, dynQuotaHigh' = dynQuotaHigh,
    submitEpoch' = submitEpoch, compEpoch' = compEpoch, minSupport' = minSupport, rebalancePhase' = rebalancePhase, byteOvershootErr' = byteOvershootErr, capBoundErr' = capBoundErr,
    growBeforeShrinkErr' = growBeforeShrinkErr, perLayerBloatErr' = perLayerBloatErr, bcapMismatchErr' = bcapMismatchErr, singleScopeHijackErr' = singleScopeHijackErr, unquiescedRebalErr' = unquiescedRebalErr,
  }

  action rebalancePhaseShrinkLowLayer: bool = all {
    (rebalancePhase == 0),
    (submitEpoch <= compEpoch),
    (capLayerLow == 26),
    (capLayerHigh == 26),
    capLayerLow' = 16,
    dcapLow' = 5,
    bcapLow' = 5,
    dynQuotaLow' = 11,
    rebalancePhase' = 1,
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerHigh' = capLayerHigh, dcapHigh' = dcapHigh,
    bcapHigh' = bcapHigh, dynQuotaHigh' = dynQuotaHigh, submitEpoch' = submitEpoch, compEpoch' = compEpoch, observedScopes' = observedScopes, minSupport' = minSupport,
    defaultSupportMin' = defaultSupportMin, byteOvershootErr' = byteOvershootErr, capBoundErr' = capBoundErr, growBeforeShrinkErr' = growBeforeShrinkErr, perLayerBloatErr' = perLayerBloatErr, bcapMismatchErr' = bcapMismatchErr,
    singleScopeHijackErr' = singleScopeHijackErr, unquiescedRebalErr' = unquiescedRebalErr,
  }

  action rebalancePhaseGrowHighLayer: bool = all {
    (rebalancePhase == 1),
    (submitEpoch <= compEpoch),
    (capLayerLow == 16),
    (capLayerHigh == 26),
    (((capLayerLow + 36) * strideBytes) <= budgetBytes),
    capLayerHigh' = 36,
    dcapHigh' = 12,
    bcapHigh' = 12,
    dynQuotaHigh' = 24,
    rebalancePhase' = 0,
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerLow' = capLayerLow, dcapLow' = dcapLow,
    bcapLow' = bcapLow, dynQuotaLow' = dynQuotaLow, submitEpoch' = submitEpoch, compEpoch' = compEpoch, observedScopes' = observedScopes, minSupport' = minSupport,
    defaultSupportMin' = defaultSupportMin, byteOvershootErr' = byteOvershootErr, capBoundErr' = capBoundErr, growBeforeShrinkErr' = growBeforeShrinkErr, perLayerBloatErr' = perLayerBloatErr, bcapMismatchErr' = bcapMismatchErr,
    singleScopeHijackErr' = singleScopeHijackErr, unquiescedRebalErr' = unquiescedRebalErr,
  }

  action allocatePerLayerDynamicQuotas: bool = all {
    dynQuotaLow' = (capLayerLow - dcapLow),
    dynQuotaHigh' = (capLayerHigh - dcapHigh),
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerLow' = capLayerLow, capLayerHigh' = capLayerHigh,
    dcapLow' = dcapLow, dcapHigh' = dcapHigh, bcapLow' = bcapLow, bcapHigh' = bcapHigh, submitEpoch' = submitEpoch, compEpoch' = compEpoch,
    observedScopes' = observedScopes, minSupport' = minSupport, defaultSupportMin' = defaultSupportMin, rebalancePhase' = rebalancePhase, byteOvershootErr' = byteOvershootErr, capBoundErr' = capBoundErr,
    growBeforeShrinkErr' = growBeforeShrinkErr, perLayerBloatErr' = perLayerBloatErr, bcapMismatchErr' = bcapMismatchErr, singleScopeHijackErr' = singleScopeHijackErr, unquiescedRebalErr' = unquiescedRebalErr,
  }

  action promoteCrossScopeDefaultExpert: bool = all {
    (submitEpoch <= compEpoch),
    (observedScopes >= minSupport),
    defaultSupportMin' = minSupport,
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerLow' = capLayerLow, capLayerHigh' = capLayerHigh,
    dcapLow' = dcapLow, dcapHigh' = dcapHigh, bcapLow' = bcapLow, bcapHigh' = bcapHigh, dynQuotaLow' = dynQuotaLow, dynQuotaHigh' = dynQuotaHigh,
    submitEpoch' = submitEpoch, compEpoch' = compEpoch, observedScopes' = observedScopes, minSupport' = minSupport, rebalancePhase' = rebalancePhase, byteOvershootErr' = byteOvershootErr,
    capBoundErr' = capBoundErr, growBeforeShrinkErr' = growBeforeShrinkErr, perLayerBloatErr' = perLayerBloatErr, bcapMismatchErr' = bcapMismatchErr, singleScopeHijackErr' = singleScopeHijackErr, unquiescedRebalErr' = unquiescedRebalErr,
  }

  action completeGpuEpoch: bool = all {
    submitEpoch' = (submitEpoch + 1),
    compEpoch' = (submitEpoch + 1),
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerLow' = capLayerLow, capLayerHigh' = capLayerHigh,
    dcapLow' = dcapLow, dcapHigh' = dcapHigh, bcapLow' = bcapLow, bcapHigh' = bcapHigh, dynQuotaLow' = dynQuotaLow, dynQuotaHigh' = dynQuotaHigh,
    observedScopes' = observedScopes, minSupport' = minSupport, defaultSupportMin' = defaultSupportMin, rebalancePhase' = rebalancePhase, byteOvershootErr' = byteOvershootErr, capBoundErr' = capBoundErr,
    growBeforeShrinkErr' = growBeforeShrinkErr, perLayerBloatErr' = perLayerBloatErr, bcapMismatchErr' = bcapMismatchErr, singleScopeHijackErr' = singleScopeHijackErr, unquiescedRebalErr' = unquiescedRebalErr,
  }

  action baseStep = any {
    observeMultiScopeRouting,
    rebalancePhaseShrinkLowLayer,
    rebalancePhaseGrowHighLayer,
    allocatePerLayerDynamicQuotas,
    promoteCrossScopeDefaultExpert,
    completeGpuEpoch,
  }

  val entropyLayerQuotaConservationInv = and {
    (topK <= capLayerLow),
    (capLayerLow <= nExperts),
    (topK <= capLayerHigh),
    (capLayerHigh <= nExperts),
    (((capLayerLow + capLayerHigh) * strideBytes) <= budgetBytes),
    (dcapLow == bcapLow),
    (dcapHigh == bcapHigh),
    ((dcapLow + dynQuotaLow) <= capLayerLow),
    ((dcapHigh + dynQuotaHigh) <= capLayerHigh),
    ((observedScopes >= minSupport) implies (defaultSupportMin >= minSupport))
  }
  val zeroEntropyLayerQuotaFaultsInv = and {
    (byteOvershootErr == 0),
    (capBoundErr == 0),
    (growBeforeShrinkErr == 0),
    (perLayerBloatErr == 0),
    (bcapMismatchErr == 0),
    (singleScopeHijackErr == 0),
    (unquiescedRebalErr == 0)
  }

  val invAll = all {
    entropyLayerQuotaConservationInv,
    zeroEntropyLayerQuotaFaultsInv,
  }
}

module ics_entropy_weighted_layer_quota_spec {
  import ics_entropy_weighted_layer_quota_base.*
  export ics_entropy_weighted_layer_quota_base.*

  action step = baseStep

  run entropyWeightedLayerQuotaLifecycleRun =
    init
      .then(observeMultiScopeRouting)
      .then(rebalancePhaseShrinkLowLayer)
      .then(rebalancePhaseGrowHighLayer)
      .then(allocatePerLayerDynamicQuotas)
      .then(promoteCrossScopeDefaultExpert)
      .then(completeGpuEpoch)
      .expect(and {
    (capLayerLow == 16),
    (capLayerHigh == 36),
    (((capLayerLow + capLayerHigh) * strideBytes) <= budgetBytes),
    (dcapLow == bcapLow),
    (dcapHigh == bcapHigh),
    (defaultSupportMin >= minSupport),
    (byteOvershootErr == 0),
    (capBoundErr == 0),
    (growBeforeShrinkErr == 0),
    (perLayerBloatErr == 0),
    (bcapMismatchErr == 0),
    (singleScopeHijackErr == 0),
    (unquiescedRebalErr == 0)
  })
}

module neg1_global_byte_overshoot {
  import ics_entropy_weighted_layer_quota_base.*

  action attackGlobalByteOvershoot: bool = all {
    byteOvershootErr' = 1,
    capLayerHigh' = 40,
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerLow' = capLayerLow, dcapLow' = dcapLow,
    dcapHigh' = dcapHigh, bcapLow' = bcapLow, bcapHigh' = bcapHigh, dynQuotaLow' = dynQuotaLow, dynQuotaHigh' = dynQuotaHigh, submitEpoch' = submitEpoch,
    compEpoch' = compEpoch, observedScopes' = observedScopes, minSupport' = minSupport, defaultSupportMin' = defaultSupportMin, rebalancePhase' = rebalancePhase, capBoundErr' = capBoundErr,
    growBeforeShrinkErr' = growBeforeShrinkErr, perLayerBloatErr' = perLayerBloatErr, bcapMismatchErr' = bcapMismatchErr, singleScopeHijackErr' = singleScopeHijackErr, unquiescedRebalErr' = unquiescedRebalErr,
  }

  action step = any {
    baseStep,
    attackGlobalByteOvershoot,
  }
}

module neg2_cap_below_topk {
  import ics_entropy_weighted_layer_quota_base.*

  action attackCapBelowTopK: bool = all {
    capBoundErr' = 1,
    capLayerLow' = 6,
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerHigh' = capLayerHigh, dcapLow' = dcapLow,
    dcapHigh' = dcapHigh, bcapLow' = bcapLow, bcapHigh' = bcapHigh, dynQuotaLow' = dynQuotaLow, dynQuotaHigh' = dynQuotaHigh, submitEpoch' = submitEpoch,
    compEpoch' = compEpoch, observedScopes' = observedScopes, minSupport' = minSupport, defaultSupportMin' = defaultSupportMin, rebalancePhase' = rebalancePhase, byteOvershootErr' = byteOvershootErr,
    growBeforeShrinkErr' = growBeforeShrinkErr, perLayerBloatErr' = perLayerBloatErr, bcapMismatchErr' = bcapMismatchErr, singleScopeHijackErr' = singleScopeHijackErr, unquiescedRebalErr' = unquiescedRebalErr,
  }

  action step = any {
    baseStep,
    attackCapBelowTopK,
  }
}

module neg3_cap_above_experts {
  import ics_entropy_weighted_layer_quota_base.*

  action attackCapAboveExperts: bool = all {
    capBoundErr' = 1,
    capLayerHigh' = 140,
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerLow' = capLayerLow, dcapLow' = dcapLow,
    dcapHigh' = dcapHigh, bcapLow' = bcapLow, bcapHigh' = bcapHigh, dynQuotaLow' = dynQuotaLow, dynQuotaHigh' = dynQuotaHigh, submitEpoch' = submitEpoch,
    compEpoch' = compEpoch, observedScopes' = observedScopes, minSupport' = minSupport, defaultSupportMin' = defaultSupportMin, rebalancePhase' = rebalancePhase, byteOvershootErr' = byteOvershootErr,
    growBeforeShrinkErr' = growBeforeShrinkErr, perLayerBloatErr' = perLayerBloatErr, bcapMismatchErr' = bcapMismatchErr, singleScopeHijackErr' = singleScopeHijackErr, unquiescedRebalErr' = unquiescedRebalErr,
  }

  action step = any {
    baseStep,
    attackCapAboveExperts,
  }
}

module neg4_grow_before_shrink_overshoot {
  import ics_entropy_weighted_layer_quota_base.*

  action attackGrowBeforeShrink: bool = all {
    growBeforeShrinkErr' = 1,
    capLayerHigh' = 36,
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerLow' = capLayerLow, dcapLow' = dcapLow,
    dcapHigh' = dcapHigh, bcapLow' = bcapLow, bcapHigh' = bcapHigh, dynQuotaLow' = dynQuotaLow, dynQuotaHigh' = dynQuotaHigh, submitEpoch' = submitEpoch,
    compEpoch' = compEpoch, observedScopes' = observedScopes, minSupport' = minSupport, defaultSupportMin' = defaultSupportMin, rebalancePhase' = rebalancePhase, byteOvershootErr' = byteOvershootErr,
    capBoundErr' = capBoundErr, perLayerBloatErr' = perLayerBloatErr, bcapMismatchErr' = bcapMismatchErr, singleScopeHijackErr' = singleScopeHijackErr, unquiescedRebalErr' = unquiescedRebalErr,
  }

  action step = any {
    baseStep,
    attackGrowBeforeShrink,
  }
}

module neg5_per_layer_bloat {
  import ics_entropy_weighted_layer_quota_base.*

  action attackPerLayerBloat: bool = all {
    perLayerBloatErr' = 1,
    dynQuotaHigh' = (capLayerHigh + 1),
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerLow' = capLayerLow, capLayerHigh' = capLayerHigh,
    dcapLow' = dcapLow, dcapHigh' = dcapHigh, bcapLow' = bcapLow, bcapHigh' = bcapHigh, dynQuotaLow' = dynQuotaLow, submitEpoch' = submitEpoch,
    compEpoch' = compEpoch, observedScopes' = observedScopes, minSupport' = minSupport, defaultSupportMin' = defaultSupportMin, rebalancePhase' = rebalancePhase, byteOvershootErr' = byteOvershootErr,
    capBoundErr' = capBoundErr, growBeforeShrinkErr' = growBeforeShrinkErr, bcapMismatchErr' = bcapMismatchErr, singleScopeHijackErr' = singleScopeHijackErr, unquiescedRebalErr' = unquiescedRebalErr,
  }

  action step = any {
    baseStep,
    attackPerLayerBloat,
  }
}

module neg6_bcap_mismatch {
  import ics_entropy_weighted_layer_quota_base.*

  action attackBcapMismatch: bool = all {
    bcapMismatchErr' = 1,
    bcapLow' = (dcapLow + 1),
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerLow' = capLayerLow, capLayerHigh' = capLayerHigh,
    dcapLow' = dcapLow, dcapHigh' = dcapHigh, bcapHigh' = bcapHigh, dynQuotaLow' = dynQuotaLow, dynQuotaHigh' = dynQuotaHigh, submitEpoch' = submitEpoch,
    compEpoch' = compEpoch, observedScopes' = observedScopes, minSupport' = minSupport, defaultSupportMin' = defaultSupportMin, rebalancePhase' = rebalancePhase, byteOvershootErr' = byteOvershootErr,
    capBoundErr' = capBoundErr, growBeforeShrinkErr' = growBeforeShrinkErr, perLayerBloatErr' = perLayerBloatErr, singleScopeHijackErr' = singleScopeHijackErr, unquiescedRebalErr' = unquiescedRebalErr,
  }

  action step = any {
    baseStep,
    attackBcapMismatch,
  }
}

module neg7_single_scope_default_hijack {
  import ics_entropy_weighted_layer_quota_base.*

  action attackSingleScopeDefaultHijack: bool = all {
    singleScopeHijackErr' = 1,
    observedScopes' = 3,
    defaultSupportMin' = 1,
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerLow' = capLayerLow, capLayerHigh' = capLayerHigh,
    dcapLow' = dcapLow, dcapHigh' = dcapHigh, bcapLow' = bcapLow, bcapHigh' = bcapHigh, dynQuotaLow' = dynQuotaLow, dynQuotaHigh' = dynQuotaHigh,
    submitEpoch' = submitEpoch, compEpoch' = compEpoch, minSupport' = minSupport, rebalancePhase' = rebalancePhase, byteOvershootErr' = byteOvershootErr, capBoundErr' = capBoundErr,
    growBeforeShrinkErr' = growBeforeShrinkErr, perLayerBloatErr' = perLayerBloatErr, bcapMismatchErr' = bcapMismatchErr, unquiescedRebalErr' = unquiescedRebalErr,
  }

  action step = any {
    baseStep,
    attackSingleScopeDefaultHijack,
  }
}

module neg8_unquiesced_rebalance {
  import ics_entropy_weighted_layer_quota_base.*

  action attackUnquiescedRebalance: bool = all {
    unquiescedRebalErr' = 1,
    submitEpoch' = (compEpoch + 1),
    budgetBytes' = budgetBytes, strideBytes' = strideBytes, topK' = topK, nExperts' = nExperts, capLayerLow' = capLayerLow, capLayerHigh' = capLayerHigh,
    dcapLow' = dcapLow, dcapHigh' = dcapHigh, bcapLow' = bcapLow, bcapHigh' = bcapHigh, dynQuotaLow' = dynQuotaLow, dynQuotaHigh' = dynQuotaHigh,
    compEpoch' = compEpoch, observedScopes' = observedScopes, minSupport' = minSupport, defaultSupportMin' = defaultSupportMin, rebalancePhase' = rebalancePhase, byteOvershootErr' = byteOvershootErr,
    capBoundErr' = capBoundErr, growBeforeShrinkErr' = growBeforeShrinkErr, perLayerBloatErr' = perLayerBloatErr, bcapMismatchErr' = bcapMismatchErr, singleScopeHijackErr' = singleScopeHijackErr,
  }

  action step = any {
    baseStep,
    attackUnquiescedRebalance,
  }
}
