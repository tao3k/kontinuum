// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsOrgNativeUnifiedMetadataSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_org_native_unified_metadata_base {
  pure val HOLOGRAM_WIRE_MAX_BYTES = 128

  var liveModelFp: int
  var liveTenant: int
  var liveRawDigest: int
  var callerCertEps: int
  var persistedPresent: int
  var persistedModelFp: int
  var persistedTenant: int
  var persistedRawDig: int
  var persistedWireB: int
  var persistedCertEps: int
  var planeZeroHydrated: int
  var hydratedCertEps: int
  var dredEpoch: int
  var sidecarCount: int
  var metaTokenTaxErr: int
  var spuriousDredErr: int
  var staleHydrateErr: int
  var isolationLeakErr: int
  var certOrWireErr: int

  action init = all {
    liveModelFp' = 1,
    liveTenant' = 1,
    liveRawDigest' = 100,
    callerCertEps' = 500,
    persistedPresent' = 0,
    persistedModelFp' = 0,
    persistedTenant' = 0,
    persistedRawDig' = 0,
    persistedWireB' = 0,
    persistedCertEps' = 0,
    planeZeroHydrated' = 0,
    hydratedCertEps' = 0,
    dredEpoch' = 1,
    sidecarCount' = 0,
    metaTokenTaxErr' = 0,
    spuriousDredErr' = 0,
    staleHydrateErr' = 0,
    isolationLeakErr' = 0,
    certOrWireErr' = 0,
  }

  action actPersistMetaToOrg: bool = all {
    (metaTokenTaxErr == 0),
    persistedPresent' = 1,
    persistedModelFp' = liveModelFp,
    persistedTenant' = liveTenant,
    persistedRawDig' = liveRawDigest,
    persistedWireB' = 96,
    persistedCertEps' = 20000,
    liveModelFp' = liveModelFp, liveTenant' = liveTenant, liveRawDigest' = liveRawDigest, callerCertEps' = callerCertEps, planeZeroHydrated' = planeZeroHydrated, hydratedCertEps' = hydratedCertEps,
    dredEpoch' = dredEpoch, sidecarCount' = sidecarCount, metaTokenTaxErr' = metaTokenTaxErr, spuriousDredErr' = spuriousDredErr, staleHydrateErr' = staleHydrateErr, isolationLeakErr' = isolationLeakErr,
    certOrWireErr' = certOrWireErr,
  }

  action actColdRestartHydrateAdmitted: bool = all {
    (persistedPresent == 1),
    (persistedWireB <= HOLOGRAM_WIRE_MAX_BYTES),
    (persistedModelFp == liveModelFp),
    (persistedTenant == liveTenant),
    (persistedRawDig == liveRawDigest),
    planeZeroHydrated' = 1,
    hydratedCertEps' = callerCertEps,
    liveModelFp' = liveModelFp, liveTenant' = liveTenant, liveRawDigest' = liveRawDigest, callerCertEps' = callerCertEps, persistedPresent' = persistedPresent, persistedModelFp' = persistedModelFp,
    persistedTenant' = persistedTenant, persistedRawDig' = persistedRawDig, persistedWireB' = persistedWireB, persistedCertEps' = persistedCertEps, dredEpoch' = dredEpoch, sidecarCount' = sidecarCount,
    metaTokenTaxErr' = metaTokenTaxErr, spuriousDredErr' = spuriousDredErr, staleHydrateErr' = staleHydrateErr, isolationLeakErr' = isolationLeakErr, certOrWireErr' = certOrWireErr,
  }

  action actEditSemanticProse: bool = all {
    (dredEpoch < 8),
    liveRawDigest' = (liveRawDigest + 1),
    dredEpoch' = (dredEpoch + 1),
    planeZeroHydrated' = 0,
    hydratedCertEps' = 0,
    liveModelFp' = liveModelFp, liveTenant' = liveTenant, callerCertEps' = callerCertEps, persistedPresent' = persistedPresent, persistedModelFp' = persistedModelFp, persistedTenant' = persistedTenant,
    persistedRawDig' = persistedRawDig, persistedWireB' = persistedWireB, persistedCertEps' = persistedCertEps, sidecarCount' = sidecarCount, metaTokenTaxErr' = metaTokenTaxErr, spuriousDredErr' = spuriousDredErr,
    staleHydrateErr' = staleHydrateErr, isolationLeakErr' = isolationLeakErr, certOrWireErr' = certOrWireErr,
  }

  action actColdRestartRejectStale: bool = all {
    (persistedPresent == 1),
    (persistedRawDig < liveRawDigest),
    planeZeroHydrated' = 0,
    hydratedCertEps' = 0,
    liveModelFp' = liveModelFp, liveTenant' = liveTenant, liveRawDigest' = liveRawDigest, callerCertEps' = callerCertEps, persistedPresent' = persistedPresent, persistedModelFp' = persistedModelFp,
    persistedTenant' = persistedTenant, persistedRawDig' = persistedRawDig, persistedWireB' = persistedWireB, persistedCertEps' = persistedCertEps, dredEpoch' = dredEpoch, sidecarCount' = sidecarCount,
    metaTokenTaxErr' = metaTokenTaxErr, spuriousDredErr' = spuriousDredErr, staleHydrateErr' = staleHydrateErr, isolationLeakErr' = isolationLeakErr, certOrWireErr' = certOrWireErr,
  }

  action actSwitchTenantAndReject: bool = all {
    (isolationLeakErr == 0),
    liveTenant' = 2,
    planeZeroHydrated' = 0,
    hydratedCertEps' = 0,
    liveModelFp' = liveModelFp, liveRawDigest' = liveRawDigest, callerCertEps' = callerCertEps, persistedPresent' = persistedPresent, persistedModelFp' = persistedModelFp, persistedTenant' = persistedTenant,
    persistedRawDig' = persistedRawDig, persistedWireB' = persistedWireB, persistedCertEps' = persistedCertEps, dredEpoch' = dredEpoch, sidecarCount' = sidecarCount, metaTokenTaxErr' = metaTokenTaxErr,
    spuriousDredErr' = spuriousDredErr, staleHydrateErr' = staleHydrateErr, isolationLeakErr' = isolationLeakErr, certOrWireErr' = certOrWireErr,
  }

  action actSwitchModelAndReject: bool = all {
    (isolationLeakErr == 0),
    liveModelFp' = 2,
    planeZeroHydrated' = 0,
    hydratedCertEps' = 0,
    liveTenant' = liveTenant, liveRawDigest' = liveRawDigest, callerCertEps' = callerCertEps, persistedPresent' = persistedPresent, persistedModelFp' = persistedModelFp, persistedTenant' = persistedTenant,
    persistedRawDig' = persistedRawDig, persistedWireB' = persistedWireB, persistedCertEps' = persistedCertEps, dredEpoch' = dredEpoch, sidecarCount' = sidecarCount, metaTokenTaxErr' = metaTokenTaxErr,
    spuriousDredErr' = spuriousDredErr, staleHydrateErr' = staleHydrateErr, isolationLeakErr' = isolationLeakErr, certOrWireErr' = certOrWireErr,
  }

  action baseStep = any {
    actPersistMetaToOrg,
    actColdRestartHydrateAdmitted,
    actEditSemanticProse,
    actColdRestartRejectStale,
    actSwitchTenantAndReject,
    actSwitchModelAndReject,
  }

  val invZeroSidecarsAndMonotoneCert = ((sidecarCount == 0) and (hydratedCertEps <= callerCertEps))
  val invZeroMetaTokenTax = (metaTokenTaxErr == 0)
  val invZeroSpuriousDredOnMetaWriteback = (spuriousDredErr == 0)
  val invStaleSemanticEditRejected = (staleHydrateErr == 0)
  val invCrossModelAndTenantIsolated = (isolationLeakErr == 0)
  val invBoundedWireAndCertMonotone = (certOrWireErr == 0)

  val invAll = all {
    invZeroSidecarsAndMonotoneCert,
    invZeroMetaTokenTax,
    invZeroSpuriousDredOnMetaWriteback,
    invStaleSemanticEditRejected,
    invCrossModelAndTenantIsolated,
    invBoundedWireAndCertMonotone,
  }
}

module ics_org_native_unified_metadata_spec {
  import ics_org_native_unified_metadata_base.*
  export ics_org_native_unified_metadata_base.*

  action step = baseStep

  run orgNativeUnifiedMetadataLifecycleRun =
    init
      .then(actPersistMetaToOrg)
      .expect(and {
    (persistedPresent == 1),
    (dredEpoch == 1),
    invAll
  })
      .then(actColdRestartHydrateAdmitted)
      .expect(and {
    (planeZeroHydrated == 1),
    (hydratedCertEps == 500),
    invAll
  })
      .then(actEditSemanticProse)
      .expect(and {
    (dredEpoch == 2),
    (planeZeroHydrated == 0),
    invAll
  })
      .then(actColdRestartRejectStale)
      .expect(and {
    (planeZeroHydrated == 0),
    (staleHydrateErr == 0),
    invAll
  })
      .then(actSwitchTenantAndReject)
      .expect(and {
    (planeZeroHydrated == 0),
    (isolationLeakErr == 0),
    invAll
  })
}

module neg1_leak_meta_tokens_or_spurious_dred {
  import ics_org_native_unified_metadata_base.*

  action buggyMetaLeaksIntoPromptAndRawDigest: bool = all {
    (metaTokenTaxErr == 0),
    metaTokenTaxErr' = (metaTokenTaxErr + 1),
    spuriousDredErr' = (spuriousDredErr + 1),
    liveModelFp' = liveModelFp, liveTenant' = liveTenant, liveRawDigest' = liveRawDigest, callerCertEps' = callerCertEps, persistedPresent' = persistedPresent, persistedModelFp' = persistedModelFp,
    persistedTenant' = persistedTenant, persistedRawDig' = persistedRawDig, persistedWireB' = persistedWireB, persistedCertEps' = persistedCertEps, planeZeroHydrated' = planeZeroHydrated, hydratedCertEps' = hydratedCertEps,
    dredEpoch' = dredEpoch, sidecarCount' = sidecarCount, staleHydrateErr' = staleHydrateErr, isolationLeakErr' = isolationLeakErr, certOrWireErr' = certOrWireErr,
  }

  action step = any {
    baseStep,
    buggyMetaLeaksIntoPromptAndRawDigest,
  }
}

module neg2_admit_stale_edited_hologram {
  import ics_org_native_unified_metadata_base.*

  action buggyHydrateStaleEditedSection: bool = all {
    (staleHydrateErr == 0),
    planeZeroHydrated' = 1,
    staleHydrateErr' = (staleHydrateErr + 1),
    liveModelFp' = liveModelFp, liveTenant' = liveTenant, liveRawDigest' = liveRawDigest, callerCertEps' = callerCertEps, persistedPresent' = persistedPresent, persistedModelFp' = persistedModelFp,
    persistedTenant' = persistedTenant, persistedRawDig' = persistedRawDig, persistedWireB' = persistedWireB, persistedCertEps' = persistedCertEps, hydratedCertEps' = hydratedCertEps, dredEpoch' = dredEpoch,
    sidecarCount' = sidecarCount, metaTokenTaxErr' = metaTokenTaxErr, spuriousDredErr' = spuriousDredErr, isolationLeakErr' = isolationLeakErr, certOrWireErr' = certOrWireErr,
  }

  action step = any {
    baseStep,
    buggyHydrateStaleEditedSection,
  }
}

module neg3_admit_cross_model_or_cross_tenant {
  import ics_org_native_unified_metadata_base.*

  action buggyHydrateCrossTenantOrModel: bool = all {
    (isolationLeakErr == 0),
    planeZeroHydrated' = 1,
    isolationLeakErr' = (isolationLeakErr + 1),
    liveModelFp' = liveModelFp, liveTenant' = liveTenant, liveRawDigest' = liveRawDigest, callerCertEps' = callerCertEps, persistedPresent' = persistedPresent, persistedModelFp' = persistedModelFp,
    persistedTenant' = persistedTenant, persistedRawDig' = persistedRawDig, persistedWireB' = persistedWireB, persistedCertEps' = persistedCertEps, hydratedCertEps' = hydratedCertEps, dredEpoch' = dredEpoch,
    sidecarCount' = sidecarCount, metaTokenTaxErr' = metaTokenTaxErr, spuriousDredErr' = spuriousDredErr, staleHydrateErr' = staleHydrateErr, certOrWireErr' = certOrWireErr,
  }

  action step = any {
    baseStep,
    buggyHydrateCrossTenantOrModel,
  }
}

module neg4_weaken_cert_or_oversized_wire {
  import ics_org_native_unified_metadata_base.*

  action buggyAdmitOversizedWireOrWeakenCert: bool = all {
    (certOrWireErr == 0),
    hydratedCertEps' = 20000,
    certOrWireErr' = (certOrWireErr + 1),
    liveModelFp' = liveModelFp, liveTenant' = liveTenant, liveRawDigest' = liveRawDigest, callerCertEps' = callerCertEps, persistedPresent' = persistedPresent, persistedModelFp' = persistedModelFp,
    persistedTenant' = persistedTenant, persistedRawDig' = persistedRawDig, persistedWireB' = persistedWireB, persistedCertEps' = persistedCertEps, planeZeroHydrated' = planeZeroHydrated, dredEpoch' = dredEpoch,
    sidecarCount' = sidecarCount, metaTokenTaxErr' = metaTokenTaxErr, spuriousDredErr' = spuriousDredErr, staleHydrateErr' = staleHydrateErr, isolationLeakErr' = isolationLeakErr,
  }

  action step = any {
    baseStep,
    buggyAdmitOversizedWireOrWeakenCert,
  }
}
