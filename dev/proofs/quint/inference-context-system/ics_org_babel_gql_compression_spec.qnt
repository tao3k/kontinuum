// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsOrgBabelGqlCompressionSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_org_babel_gql_compression_base {
  pure val TIER_L0 = 0
  pure val TIER_L1 = 1
  pure val TIER_L2 = 2
  pure val TIER_L3 = 3

  var activeTenant: int
  var rawBytes: int
  var compressedBytes: int
  var anchorTier: int
  var extraLlmCalls: int
  var dredEpoch: int
  var babelResultsVer: int
  var cycleAdmitErr: int
  var unmatFoldErr: int
  var staleBabelDredErr: int
  var tierAliasErr: int
  var tenantLeakErr: int

  action init = all {
    activeTenant' = 1,
    rawBytes' = 4096,
    compressedBytes' = 4096,
    anchorTier' = 3,
    extraLlmCalls' = 0,
    dredEpoch' = 1,
    babelResultsVer' = 0,
    cycleAdmitErr' = 0,
    unmatFoldErr' = 0,
    staleBabelDredErr' = 0,
    tierAliasErr' = 0,
    tenantLeakErr' = 0,
  }

  action actCompressIsoGqlFourTier: bool = all {
    (rawBytes == 4096),
    compressedBytes' = 800,
    anchorTier' = 3,
    extraLlmCalls' = 0,
    activeTenant' = activeTenant, rawBytes' = rawBytes, dredEpoch' = dredEpoch, babelResultsVer' = babelResultsVer, cycleAdmitErr' = cycleAdmitErr, unmatFoldErr' = unmatFoldErr,
    staleBabelDredErr' = staleBabelDredErr, tierAliasErr' = tierAliasErr, tenantLeakErr' = tenantLeakErr,
  }

  action actPromoteUnmaterializedToL3: bool = all {
    (unmatFoldErr == 0),
    compressedBytes' = 1600,
    anchorTier' = 3,
    activeTenant' = activeTenant, rawBytes' = rawBytes, extraLlmCalls' = extraLlmCalls, dredEpoch' = dredEpoch, babelResultsVer' = babelResultsVer, cycleAdmitErr' = cycleAdmitErr,
    unmatFoldErr' = unmatFoldErr, staleBabelDredErr' = staleBabelDredErr, tierAliasErr' = tierAliasErr, tenantLeakErr' = tenantLeakErr,
  }

  action actMutateUpstreamBabelDred: bool = all {
    (staleBabelDredErr == 0),
    dredEpoch' = (dredEpoch + 1),
    staleBabelDredErr' = staleBabelDredErr,
    activeTenant' = activeTenant, rawBytes' = rawBytes, compressedBytes' = compressedBytes, anchorTier' = anchorTier, extraLlmCalls' = extraLlmCalls, babelResultsVer' = babelResultsVer,
    cycleAdmitErr' = cycleAdmitErr, unmatFoldErr' = unmatFoldErr, tierAliasErr' = tierAliasErr, tenantLeakErr' = tenantLeakErr,
  }

  action actUpsertBabelResultsAuthorized: bool = all {
    (activeTenant == 1),
    babelResultsVer' = (babelResultsVer + 1),
    activeTenant' = activeTenant, rawBytes' = rawBytes, compressedBytes' = compressedBytes, anchorTier' = anchorTier, extraLlmCalls' = extraLlmCalls, dredEpoch' = dredEpoch,
    cycleAdmitErr' = cycleAdmitErr, unmatFoldErr' = unmatFoldErr, staleBabelDredErr' = staleBabelDredErr, tierAliasErr' = tierAliasErr, tenantLeakErr' = tenantLeakErr,
  }

  action actRejectCyclicNoweb: bool = all {
    (cycleAdmitErr == 0),
    cycleAdmitErr' = cycleAdmitErr,
    activeTenant' = activeTenant, rawBytes' = rawBytes, compressedBytes' = compressedBytes, anchorTier' = anchorTier, extraLlmCalls' = extraLlmCalls, dredEpoch' = dredEpoch,
    babelResultsVer' = babelResultsVer, unmatFoldErr' = unmatFoldErr, staleBabelDredErr' = staleBabelDredErr, tierAliasErr' = tierAliasErr, tenantLeakErr' = tenantLeakErr,
  }

  action actRejectCrossTenantUpsert: bool = all {
    (tenantLeakErr == 0),
    activeTenant' = 2,
    tenantLeakErr' = tenantLeakErr,
    rawBytes' = rawBytes, compressedBytes' = compressedBytes, anchorTier' = anchorTier, extraLlmCalls' = extraLlmCalls, dredEpoch' = dredEpoch, babelResultsVer' = babelResultsVer,
    cycleAdmitErr' = cycleAdmitErr, unmatFoldErr' = unmatFoldErr, staleBabelDredErr' = staleBabelDredErr, tierAliasErr' = tierAliasErr,
  }

  action baseStep = any {
    actCompressIsoGqlFourTier,
    actPromoteUnmaterializedToL3,
    actMutateUpstreamBabelDred,
    actUpsertBabelResultsAuthorized,
    actRejectCyclicNoweb,
    actRejectCrossTenantUpsert,
  }

  val invLosslessCompressionMonotone = ((compressedBytes <= rawBytes) and (extraLlmCalls == 0))
  val invAnchorAlwaysL3 = (anchorTier == 3)
  val invBabelDagSccZero = (cycleAdmitErr == 0)
  val invUnmaterializedNeverFolded = (unmatFoldErr == 0)
  val invUnifiedBabelDredSound = (staleBabelDredErr == 0)
  val invDisclosureTierNonAliasing = (tierAliasErr == 0)
  val invBabelTenantIsolated = (tenantLeakErr == 0)

  val invAll = all {
    invLosslessCompressionMonotone,
    invAnchorAlwaysL3,
    invBabelDagSccZero,
    invUnmaterializedNeverFolded,
    invUnifiedBabelDredSound,
    invDisclosureTierNonAliasing,
    invBabelTenantIsolated,
  }
}

module ics_org_babel_gql_compression_spec {
  import ics_org_babel_gql_compression_base.*
  export ics_org_babel_gql_compression_base.*

  action step = baseStep

  run losslessOrgBabelGqlCompressionLifecycleRun =
    init
      .then(actCompressIsoGqlFourTier)
      .expect(and {
    (compressedBytes == 800),
    (anchorTier == 3),
    invAll
  })
      .then(actUpsertBabelResultsAuthorized)
      .expect(and {
    (babelResultsVer == 1),
    invAll
  })
      .then(actMutateUpstreamBabelDred)
      .expect(and {
    (dredEpoch == 2),
    (staleBabelDredErr == 0),
    invAll
  })
      .then(actRejectCyclicNoweb)
      .expect(and {
    (cycleAdmitErr == 0),
    invAll
  })
      .then(actRejectCrossTenantUpsert)
      .expect(and {
    (tenantLeakErr == 0),
    invAll
  })
}

module neg1_cyclic_noweb_admitted {
  import ics_org_babel_gql_compression_base.*

  action buggyAdmitCyclicNowebGraph: bool = all {
    (cycleAdmitErr == 0),
    cycleAdmitErr' = (cycleAdmitErr + 1),
    activeTenant' = activeTenant, rawBytes' = rawBytes, compressedBytes' = compressedBytes, anchorTier' = anchorTier, extraLlmCalls' = extraLlmCalls, dredEpoch' = dredEpoch,
    babelResultsVer' = babelResultsVer, unmatFoldErr' = unmatFoldErr, staleBabelDredErr' = staleBabelDredErr, tierAliasErr' = tierAliasErr, tenantLeakErr' = tenantLeakErr,
  }

  action step = any {
    baseStep,
    buggyAdmitCyclicNowebGraph,
  }
}

module neg2_fold_unmaterialized_babel_source {
  import ics_org_babel_gql_compression_base.*

  action buggyFoldNoResultsProviderToL2: bool = all {
    (unmatFoldErr == 0),
    unmatFoldErr' = (unmatFoldErr + 1),
    activeTenant' = activeTenant, rawBytes' = rawBytes, compressedBytes' = compressedBytes, anchorTier' = anchorTier, extraLlmCalls' = extraLlmCalls, dredEpoch' = dredEpoch,
    babelResultsVer' = babelResultsVer, cycleAdmitErr' = cycleAdmitErr, staleBabelDredErr' = staleBabelDredErr, tierAliasErr' = tierAliasErr, tenantLeakErr' = tenantLeakErr,
  }

  action step = any {
    baseStep,
    buggyFoldNoResultsProviderToL2,
  }
}

module neg3_stale_babel_var_dred_miss {
  import ics_org_babel_gql_compression_base.*

  action buggyDredIgnoresBabelVarEdge: bool = all {
    (staleBabelDredErr == 0),
    dredEpoch' = (dredEpoch + 1),
    staleBabelDredErr' = (staleBabelDredErr + 1),
    activeTenant' = activeTenant, rawBytes' = rawBytes, compressedBytes' = compressedBytes, anchorTier' = anchorTier, extraLlmCalls' = extraLlmCalls, babelResultsVer' = babelResultsVer,
    cycleAdmitErr' = cycleAdmitErr, unmatFoldErr' = unmatFoldErr, tierAliasErr' = tierAliasErr, tenantLeakErr' = tenantLeakErr,
  }

  action step = any {
    baseStep,
    buggyDredIgnoresBabelVarEdge,
  }
}

module neg4_l2_l3_slab_tier_alias {
  import ics_org_babel_gql_compression_base.*

  action buggyUntaggedL2AliasesL3Slab: bool = all {
    (tierAliasErr == 0),
    tierAliasErr' = (tierAliasErr + 1),
    activeTenant' = activeTenant, rawBytes' = rawBytes, compressedBytes' = compressedBytes, anchorTier' = anchorTier, extraLlmCalls' = extraLlmCalls, dredEpoch' = dredEpoch,
    babelResultsVer' = babelResultsVer, cycleAdmitErr' = cycleAdmitErr, unmatFoldErr' = unmatFoldErr, staleBabelDredErr' = staleBabelDredErr, tenantLeakErr' = tenantLeakErr,
  }

  action step = any {
    baseStep,
    buggyUntaggedL2AliasesL3Slab,
  }
}
