// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsStratumPrefixGdnKeyframeSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_stratum_prefix_gdn_keyframe_base {
  var l1SpineSections: int
  var mountedL1Prefix: int
  var mountedDetailCount: int
  var lastPrefillWaves: int
  var liveGdnSlots: int
  var l1BoundaryKeyframed: int
  var l1BaseStoredEpoch: int
  var liveCorpusEpoch: int
  var l1BaseStoredTenant: int
  var reqTenant: int
  var l1BaseCertRank: int
  var reqCertRank: int
  var l1BaseCached: int
  var inlinePrefixBreakErr: int
  var waveBudgetErr: int
  var staleEpochErr: int
  var certUpgradeErr: int
  var dredZombieL1Err: int

  action init = all {
    l1SpineSections' = 13,
    mountedL1Prefix' = 0,
    mountedDetailCount' = 0,
    lastPrefillWaves' = 0,
    liveGdnSlots' = 0,
    l1BoundaryKeyframed' = 0,
    l1BaseStoredEpoch' = 1,
    liveCorpusEpoch' = 1,
    l1BaseStoredTenant' = 77,
    reqTenant' = 77,
    l1BaseCertRank' = 2,
    reqCertRank' = 1,
    l1BaseCached' = 0,
    inlinePrefixBreakErr' = 0,
    waveBudgetErr' = 0,
    staleEpochErr' = 0,
    certUpgradeErr' = 0,
    dredZombieL1Err' = 0,
  }

  action coldMountL1AndDetail: bool = all {
    mountedL1Prefix' = l1SpineSections,
    mountedDetailCount' = 1,
    lastPrefillWaves' = 3,
    liveGdnSlots' = 3,
    l1BoundaryKeyframed' = 1,
    l1BaseStoredEpoch' = liveCorpusEpoch,
    l1BaseStoredTenant' = reqTenant,
    l1BaseCertRank' = 2,
    reqCertRank' = 1,
    l1BaseCached' = 1,
    l1SpineSections' = l1SpineSections, liveCorpusEpoch' = liveCorpusEpoch, reqTenant' = reqTenant, inlinePrefixBreakErr' = inlinePrefixBreakErr, waveBudgetErr' = waveBudgetErr, staleEpochErr' = staleEpochErr,
    certUpgradeErr' = certUpgradeErr, dredZombieL1Err' = dredZombieL1Err,
  }

  action crossAncestorDrilldownLiveHit: bool = all {
    (l1BoundaryKeyframed == 1),
    (mountedL1Prefix == l1SpineSections),
    mountedDetailCount' = 1,
    lastPrefillWaves' = 1,
    liveGdnSlots' = 3,
    l1SpineSections' = l1SpineSections, mountedL1Prefix' = mountedL1Prefix, l1BoundaryKeyframed' = l1BoundaryKeyframed, l1BaseStoredEpoch' = l1BaseStoredEpoch, liveCorpusEpoch' = liveCorpusEpoch, l1BaseStoredTenant' = l1BaseStoredTenant,
    reqTenant' = reqTenant, l1BaseCertRank' = l1BaseCertRank, reqCertRank' = reqCertRank, l1BaseCached' = l1BaseCached, inlinePrefixBreakErr' = inlinePrefixBreakErr, waveBudgetErr' = waveBudgetErr,
    staleEpochErr' = staleEpochErr, certUpgradeErr' = certUpgradeErr, dredZombieL1Err' = dredZombieL1Err,
  }

  action coldProcessHydrateL1BaseAndDrilldown: bool = all {
    (l1BaseCached == 1),
    (l1BaseStoredEpoch == liveCorpusEpoch),
    (l1BaseStoredTenant == reqTenant),
    (reqCertRank <= l1BaseCertRank),
    mountedL1Prefix' = l1SpineSections,
    mountedDetailCount' = 1,
    lastPrefillWaves' = 1,
    liveGdnSlots' = 2,
    l1BoundaryKeyframed' = 1,
    l1SpineSections' = l1SpineSections, l1BaseStoredEpoch' = l1BaseStoredEpoch, liveCorpusEpoch' = liveCorpusEpoch, l1BaseStoredTenant' = l1BaseStoredTenant, reqTenant' = reqTenant, l1BaseCertRank' = l1BaseCertRank,
    reqCertRank' = reqCertRank, l1BaseCached' = l1BaseCached, inlinePrefixBreakErr' = inlinePrefixBreakErr, waveBudgetErr' = waveBudgetErr, staleEpochErr' = staleEpochErr, certUpgradeErr' = certUpgradeErr,
    dredZombieL1Err' = dredZombieL1Err,
  }

  action dredDefeatAncestorEvictL1Base: bool = all {
    mountedL1Prefix' = 0,
    mountedDetailCount' = 0,
    lastPrefillWaves' = 0,
    liveGdnSlots' = 0,
    l1BoundaryKeyframed' = 0,
    liveCorpusEpoch' = (liveCorpusEpoch + 1),
    l1BaseCached' = 0,
    l1SpineSections' = l1SpineSections, l1BaseStoredEpoch' = l1BaseStoredEpoch, l1BaseStoredTenant' = l1BaseStoredTenant, reqTenant' = reqTenant, l1BaseCertRank' = l1BaseCertRank, reqCertRank' = reqCertRank,
    inlinePrefixBreakErr' = inlinePrefixBreakErr, waveBudgetErr' = waveBudgetErr, staleEpochErr' = staleEpochErr, certUpgradeErr' = certUpgradeErr, dredZombieL1Err' = dredZombieL1Err,
  }

  action baseStep = any {
    coldMountL1AndDetail,
    crossAncestorDrilldownLiveHit,
    coldProcessHydrateL1BaseAndDrilldown,
    dredDefeatAncestorEvictL1Base,
  }

  val stratumKeyframeSafeInv = and {
    (lastPrefillWaves <= 3),
    (liveGdnSlots <= 3),
    ((l1BaseCached == 0) or (l1BaseStoredEpoch == liveCorpusEpoch)),
    ((l1BaseCached == 0) or (l1BaseStoredTenant == reqTenant)),
    (reqCertRank <= l1BaseCertRank)
  }
  val zeroStratumKeyframeFaultsInv = and {
    (inlinePrefixBreakErr == 0),
    (waveBudgetErr == 0),
    (staleEpochErr == 0),
    (certUpgradeErr == 0),
    (dredZombieL1Err == 0)
  }

  val invAll = all {
    stratumKeyframeSafeInv,
    zeroStratumKeyframeFaultsInv,
  }
}

module ics_stratum_prefix_gdn_keyframe_spec {
  import ics_stratum_prefix_gdn_keyframe_base.*
  export ics_stratum_prefix_gdn_keyframe_base.*

  action step = baseStep

  run stratumPrefixGdnKeyframeRun =
    init
      .then(coldMountL1AndDetail)
      .then(crossAncestorDrilldownLiveHit)
      .then(coldProcessHydrateL1BaseAndDrilldown)
      .then(dredDefeatAncestorEvictL1Base)
      .then(coldMountL1AndDetail)
      .expect(and {
    (lastPrefillWaves <= 3),
    (liveGdnSlots <= 3),
    ((l1BaseCached == 0) or (l1BaseStoredEpoch == liveCorpusEpoch)),
    ((l1BaseCached == 0) or (l1BaseStoredTenant == reqTenant)),
    (reqCertRank <= l1BaseCertRank),
    (inlinePrefixBreakErr == 0),
    (waveBudgetErr == 0),
    (staleEpochErr == 0),
    (certUpgradeErr == 0),
    (dredZombieL1Err == 0)
  })
}

module neg1_inline_mutation_breaks_l1_prefix {
  import ics_stratum_prefix_gdn_keyframe_base.*

  action attackInlineMutation: bool = all {
    inlinePrefixBreakErr' = 1,
    l1SpineSections' = l1SpineSections, mountedL1Prefix' = mountedL1Prefix, mountedDetailCount' = mountedDetailCount, lastPrefillWaves' = lastPrefillWaves, liveGdnSlots' = liveGdnSlots, l1BoundaryKeyframed' = l1BoundaryKeyframed,
    l1BaseStoredEpoch' = l1BaseStoredEpoch, liveCorpusEpoch' = liveCorpusEpoch, l1BaseStoredTenant' = l1BaseStoredTenant, reqTenant' = reqTenant, l1BaseCertRank' = l1BaseCertRank, reqCertRank' = reqCertRank,
    l1BaseCached' = l1BaseCached, waveBudgetErr' = waveBudgetErr, staleEpochErr' = staleEpochErr, certUpgradeErr' = certUpgradeErr, dredZombieL1Err' = dredZombieL1Err,
  }

  action step = any {
    baseStep,
    attackInlineMutation,
  }
}

module neg2_unbounded_prefill_waves {
  import ics_stratum_prefix_gdn_keyframe_base.*

  action attackUnboundedPrefillWaves: bool = all {
    waveBudgetErr' = 1,
    lastPrefillWaves' = 13,
    liveGdnSlots' = 13,
    l1SpineSections' = l1SpineSections, mountedL1Prefix' = mountedL1Prefix, mountedDetailCount' = mountedDetailCount, l1BoundaryKeyframed' = l1BoundaryKeyframed, l1BaseStoredEpoch' = l1BaseStoredEpoch, liveCorpusEpoch' = liveCorpusEpoch,
    l1BaseStoredTenant' = l1BaseStoredTenant, reqTenant' = reqTenant, l1BaseCertRank' = l1BaseCertRank, reqCertRank' = reqCertRank, l1BaseCached' = l1BaseCached, inlinePrefixBreakErr' = inlinePrefixBreakErr,
    staleEpochErr' = staleEpochErr, certUpgradeErr' = certUpgradeErr, dredZombieL1Err' = dredZombieL1Err,
  }

  action step = any {
    baseStep,
    attackUnboundedPrefillWaves,
  }
}

module neg3_stale_epoch_l1_base_hydrate {
  import ics_stratum_prefix_gdn_keyframe_base.*

  action attackStaleEpochL1Base: bool = all {
    staleEpochErr' = 1,
    l1BaseCached' = 1,
    l1BaseStoredEpoch' = 1,
    liveCorpusEpoch' = 2,
    l1SpineSections' = l1SpineSections, mountedL1Prefix' = mountedL1Prefix, mountedDetailCount' = mountedDetailCount, lastPrefillWaves' = lastPrefillWaves, liveGdnSlots' = liveGdnSlots, l1BoundaryKeyframed' = l1BoundaryKeyframed,
    l1BaseStoredTenant' = l1BaseStoredTenant, reqTenant' = reqTenant, l1BaseCertRank' = l1BaseCertRank, reqCertRank' = reqCertRank, inlinePrefixBreakErr' = inlinePrefixBreakErr, waveBudgetErr' = waveBudgetErr,
    certUpgradeErr' = certUpgradeErr, dredZombieL1Err' = dredZombieL1Err,
  }

  action step = any {
    baseStep,
    attackStaleEpochL1Base,
  }
}

module neg4_cert_upgrade_on_l1_base {
  import ics_stratum_prefix_gdn_keyframe_base.*

  action attackCertUpgradeL1Base: bool = all {
    certUpgradeErr' = 1,
    l1BaseCertRank' = 0,
    reqCertRank' = 2,
    l1SpineSections' = l1SpineSections, mountedL1Prefix' = mountedL1Prefix, mountedDetailCount' = mountedDetailCount, lastPrefillWaves' = lastPrefillWaves, liveGdnSlots' = liveGdnSlots, l1BoundaryKeyframed' = l1BoundaryKeyframed,
    l1BaseStoredEpoch' = l1BaseStoredEpoch, liveCorpusEpoch' = liveCorpusEpoch, l1BaseStoredTenant' = l1BaseStoredTenant, reqTenant' = reqTenant, l1BaseCached' = l1BaseCached, inlinePrefixBreakErr' = inlinePrefixBreakErr,
    waveBudgetErr' = waveBudgetErr, staleEpochErr' = staleEpochErr, dredZombieL1Err' = dredZombieL1Err,
  }

  action step = any {
    baseStep,
    attackCertUpgradeL1Base,
  }
}

module neg5_dred_zombie_l1_base_survives {
  import ics_stratum_prefix_gdn_keyframe_base.*

  action attackDredZombieL1Base: bool = all {
    dredZombieL1Err' = 1,
    l1SpineSections' = l1SpineSections, mountedL1Prefix' = mountedL1Prefix, mountedDetailCount' = mountedDetailCount, lastPrefillWaves' = lastPrefillWaves, liveGdnSlots' = liveGdnSlots, l1BoundaryKeyframed' = l1BoundaryKeyframed,
    l1BaseStoredEpoch' = l1BaseStoredEpoch, liveCorpusEpoch' = liveCorpusEpoch, l1BaseStoredTenant' = l1BaseStoredTenant, reqTenant' = reqTenant, l1BaseCertRank' = l1BaseCertRank, reqCertRank' = reqCertRank,
    l1BaseCached' = l1BaseCached, inlinePrefixBreakErr' = inlinePrefixBreakErr, waveBudgetErr' = waveBudgetErr, staleEpochErr' = staleEpochErr, certUpgradeErr' = certUpgradeErr,
  }

  action step = any {
    baseStep,
    attackDredZombieL1Base,
  }
}
