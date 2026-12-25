// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsEpistemicSedimentGraphArSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_epistemic_sediment_graphar_base {
  var sedimentSnapshotsPublished: int
  var activeGroundedFacts: int
  var coldDefeatedFacts: int
  var physicalKvSlabsResident: int
  var latestGenerationId: int
  var simulatedAgeDays: int
  var currentModelGen: int
  var analyticalViewRebuilds: int
  var bitemporalAuditsServed: int
  var naiveTtlLossErr: int
  var zombieDefeatResurrectErr: int
  var crossModelKnowledgeLossErr: int
  var coldIntegrityOrTenantErr: int
  var physVidSemanticConflateErr: int
  var secondSsotDivergenceErr: int

  action init = all {
    sedimentSnapshotsPublished' = 0,
    activeGroundedFacts' = 0,
    coldDefeatedFacts' = 0,
    physicalKvSlabsResident' = 0,
    latestGenerationId' = 0,
    simulatedAgeDays' = 0,
    currentModelGen' = 1,
    analyticalViewRebuilds' = 0,
    bitemporalAuditsServed' = 0,
    naiveTtlLossErr' = 0,
    zombieDefeatResurrectErr' = 0,
    crossModelKnowledgeLossErr' = 0,
    coldIntegrityOrTenantErr' = 0,
    physVidSemanticConflateErr' = 0,
    secondSsotDivergenceErr' = 0,
  }

  action actCompileMicroGraphArAndPublishSediment: bool = all {
    (sedimentSnapshotsPublished < 6),
    (physicalKvSlabsResident <= 14),
    sedimentSnapshotsPublished' = (sedimentSnapshotsPublished + 1),
    activeGroundedFacts' = (activeGroundedFacts + 2),
    physicalKvSlabsResident' = (physicalKvSlabsResident + 2),
    latestGenerationId' = (latestGenerationId + 1),
    coldDefeatedFacts' = coldDefeatedFacts, simulatedAgeDays' = simulatedAgeDays, currentModelGen' = currentModelGen, analyticalViewRebuilds' = analyticalViewRebuilds, bitemporalAuditsServed' = bitemporalAuditsServed, naiveTtlLossErr' = naiveTtlLossErr,
    zombieDefeatResurrectErr' = zombieDefeatResurrectErr, crossModelKnowledgeLossErr' = crossModelKnowledgeLossErr, coldIntegrityOrTenantErr' = coldIntegrityOrTenantErr, physVidSemanticConflateErr' = physVidSemanticConflateErr, secondSsotDivergenceErr' = secondSsotDivergenceErr,
  }

  action actAdvanceGenerationWithDredDefeat: bool = all {
    (activeGroundedFacts > 0),
    activeGroundedFacts' = (activeGroundedFacts - 1),
    coldDefeatedFacts' = (coldDefeatedFacts + 1),
    latestGenerationId' = (latestGenerationId + 1),
    sedimentSnapshotsPublished' = sedimentSnapshotsPublished, physicalKvSlabsResident' = physicalKvSlabsResident, simulatedAgeDays' = simulatedAgeDays, currentModelGen' = currentModelGen, analyticalViewRebuilds' = analyticalViewRebuilds, bitemporalAuditsServed' = bitemporalAuditsServed,
    naiveTtlLossErr' = naiveTtlLossErr, zombieDefeatResurrectErr' = zombieDefeatResurrectErr, crossModelKnowledgeLossErr' = crossModelKnowledgeLossErr, coldIntegrityOrTenantErr' = coldIntegrityOrTenantErr, physVidSemanticConflateErr' = physVidSemanticConflateErr, secondSsotDivergenceErr' = secondSsotDivergenceErr,
  }

  action actAge180DaysAndUpgradeModelEvictingKvSlabs: bool = all {
    (sedimentSnapshotsPublished > 0),
    (simulatedAgeDays < 3600),
    simulatedAgeDays' = (simulatedAgeDays + 180),
    currentModelGen' = (currentModelGen + 1),
    physicalKvSlabsResident' = 0,
    sedimentSnapshotsPublished' = sedimentSnapshotsPublished, activeGroundedFacts' = activeGroundedFacts, coldDefeatedFacts' = coldDefeatedFacts, latestGenerationId' = latestGenerationId, analyticalViewRebuilds' = analyticalViewRebuilds, bitemporalAuditsServed' = bitemporalAuditsServed,
    naiveTtlLossErr' = naiveTtlLossErr, zombieDefeatResurrectErr' = zombieDefeatResurrectErr, crossModelKnowledgeLossErr' = crossModelKnowledgeLossErr, coldIntegrityOrTenantErr' = coldIntegrityOrTenantErr, physVidSemanticConflateErr' = physVidSemanticConflateErr, secondSsotDivergenceErr' = secondSsotDivergenceErr,
  }

  action actZeroTrustColdHydrateIntoNewModelEmmuKv: bool = all {
    (sedimentSnapshotsPublished > 0),
    (activeGroundedFacts > 0),
    (physicalKvSlabsResident == 0),
    physicalKvSlabsResident' = 1,
    sedimentSnapshotsPublished' = sedimentSnapshotsPublished, activeGroundedFacts' = activeGroundedFacts, coldDefeatedFacts' = coldDefeatedFacts, latestGenerationId' = latestGenerationId, simulatedAgeDays' = simulatedAgeDays, currentModelGen' = currentModelGen,
    analyticalViewRebuilds' = analyticalViewRebuilds, bitemporalAuditsServed' = bitemporalAuditsServed, naiveTtlLossErr' = naiveTtlLossErr, zombieDefeatResurrectErr' = zombieDefeatResurrectErr, crossModelKnowledgeLossErr' = crossModelKnowledgeLossErr, coldIntegrityOrTenantErr' = coldIntegrityOrTenantErr,
    physVidSemanticConflateErr' = physVidSemanticConflateErr, secondSsotDivergenceErr' = secondSsotDivergenceErr,
  }

  action actBitemporalAsOfAuditColdArchive: bool = all {
    (coldDefeatedFacts > 0),
    (bitemporalAuditsServed < 16),
    bitemporalAuditsServed' = (bitemporalAuditsServed + 1),
    sedimentSnapshotsPublished' = sedimentSnapshotsPublished, activeGroundedFacts' = activeGroundedFacts, coldDefeatedFacts' = coldDefeatedFacts, physicalKvSlabsResident' = physicalKvSlabsResident, latestGenerationId' = latestGenerationId, simulatedAgeDays' = simulatedAgeDays,
    currentModelGen' = currentModelGen, analyticalViewRebuilds' = analyticalViewRebuilds, naiveTtlLossErr' = naiveTtlLossErr, zombieDefeatResurrectErr' = zombieDefeatResurrectErr, crossModelKnowledgeLossErr' = crossModelKnowledgeLossErr, coldIntegrityOrTenantErr' = coldIntegrityOrTenantErr,
    physVidSemanticConflateErr' = physVidSemanticConflateErr, secondSsotDivergenceErr' = secondSsotDivergenceErr,
  }

  action actDestroyAndRebuildAnalyticalView: bool = all {
    (sedimentSnapshotsPublished > 0),
    (analyticalViewRebuilds < 16),
    analyticalViewRebuilds' = (analyticalViewRebuilds + 1),
    sedimentSnapshotsPublished' = sedimentSnapshotsPublished, activeGroundedFacts' = activeGroundedFacts, coldDefeatedFacts' = coldDefeatedFacts, physicalKvSlabsResident' = physicalKvSlabsResident, latestGenerationId' = latestGenerationId, simulatedAgeDays' = simulatedAgeDays,
    currentModelGen' = currentModelGen, bitemporalAuditsServed' = bitemporalAuditsServed, naiveTtlLossErr' = naiveTtlLossErr, zombieDefeatResurrectErr' = zombieDefeatResurrectErr, crossModelKnowledgeLossErr' = crossModelKnowledgeLossErr, coldIntegrityOrTenantErr' = coldIntegrityOrTenantErr,
    physVidSemanticConflateErr' = physVidSemanticConflateErr, secondSsotDivergenceErr' = secondSsotDivergenceErr,
  }

  action baseStep = any {
    actCompileMicroGraphArAndPublishSediment,
    actAdvanceGenerationWithDredDefeat,
    actAge180DaysAndUpgradeModelEvictingKvSlabs,
    actZeroTrustColdHydrateIntoNewModelEmmuKv,
    actBitemporalAsOfAuditColdArchive,
    actDestroyAndRebuildAnalyticalView,
  }

  val invAntiTtlLongLivedValueConservation = (naiveTtlLossErr == 0)
  val invAntiZombieMonotonicDefeatAcrossCenturies = (zombieDefeatResurrectErr == 0)
  val invCrossModelDecoupledKvImmunity = (crossModelKnowledgeLossErr == 0)
  val invZeroTrustColdIntegrityAndTenantFence = (coldIntegrityOrTenantErr == 0)
  val invFourLayerGraphArIdentitySeparation = (physVidSemanticConflateErr == 0)
  val invZeroSecondSsotAnalyticalViewRebuildParity = (secondSsotDivergenceErr == 0)
  val invBoundedActiveEmmuKvAndNonnegativeLedger = and {
    (activeGroundedFacts >= 0),
    (coldDefeatedFacts >= 0),
    (physicalKvSlabsResident >= 0),
    (physicalKvSlabsResident <= 16)
  }

  val invAll = all {
    invAntiTtlLongLivedValueConservation,
    invAntiZombieMonotonicDefeatAcrossCenturies,
    invCrossModelDecoupledKvImmunity,
    invZeroTrustColdIntegrityAndTenantFence,
    invFourLayerGraphArIdentitySeparation,
    invZeroSecondSsotAnalyticalViewRebuildParity,
    invBoundedActiveEmmuKvAndNonnegativeLedger,
  }
}

module ics_epistemic_sediment_graphar_spec {
  import ics_epistemic_sediment_graphar_base.*
  export ics_epistemic_sediment_graphar_base.*

  action step = baseStep

  run law13InfiniteHorizonSedimentCrossModelLifecycleRun =
    init
      .then(actCompileMicroGraphArAndPublishSediment)
      .expect(and {
    (sedimentSnapshotsPublished == 1),
    (activeGroundedFacts == 2),
    (physicalKvSlabsResident == 2),
    invAll
  })
      .then(actAdvanceGenerationWithDredDefeat)
      .expect(and {
    (activeGroundedFacts == 1),
    (coldDefeatedFacts == 1),
    (latestGenerationId == 2),
    invAll
  })
      .then(actAge180DaysAndUpgradeModelEvictingKvSlabs)
      .expect(and {
    (simulatedAgeDays == 180),
    (currentModelGen == 2),
    (physicalKvSlabsResident == 0),
    (activeGroundedFacts == 1),
    invAll
  })
      .then(actZeroTrustColdHydrateIntoNewModelEmmuKv)
      .expect(and {
    (physicalKvSlabsResident == 1),
    (activeGroundedFacts == 1),
    invAll
  })
      .then(actBitemporalAsOfAuditColdArchive)
      .expect(and {
    (bitemporalAuditsServed == 1),
    (physicalKvSlabsResident == 1),
    invAll
  })
      .then(actDestroyAndRebuildAnalyticalView)
      .expect(and {
    (analyticalViewRebuilds == 1),
    invAll
  })
}

module neg1_naive_ttl_drops_long_lived_invariant {
  import ics_epistemic_sediment_graphar_base.*

  action buggyDropGroundedInvariantAfter130DayTtl: bool = all {
    (naiveTtlLossErr == 0),
    naiveTtlLossErr' = (naiveTtlLossErr + 1),
    sedimentSnapshotsPublished' = sedimentSnapshotsPublished, activeGroundedFacts' = activeGroundedFacts, coldDefeatedFacts' = coldDefeatedFacts, physicalKvSlabsResident' = physicalKvSlabsResident, latestGenerationId' = latestGenerationId, simulatedAgeDays' = simulatedAgeDays,
    currentModelGen' = currentModelGen, analyticalViewRebuilds' = analyticalViewRebuilds, bitemporalAuditsServed' = bitemporalAuditsServed, zombieDefeatResurrectErr' = zombieDefeatResurrectErr, crossModelKnowledgeLossErr' = crossModelKnowledgeLossErr, coldIntegrityOrTenantErr' = coldIntegrityOrTenantErr,
    physVidSemanticConflateErr' = physVidSemanticConflateErr, secondSsotDivergenceErr' = secondSsotDivergenceErr,
  }

  action step = any {
    baseStep,
    buggyDropGroundedInvariantAfter130DayTtl,
  }
}

module neg2_cold_hydration_resurrects_defeated_zombie {
  import ics_epistemic_sediment_graphar_base.*

  action buggyHydrateDay1DefeatedFactWithoutLatestClosure: bool = all {
    (zombieDefeatResurrectErr == 0),
    zombieDefeatResurrectErr' = (zombieDefeatResurrectErr + 1),
    sedimentSnapshotsPublished' = sedimentSnapshotsPublished, activeGroundedFacts' = activeGroundedFacts, coldDefeatedFacts' = coldDefeatedFacts, physicalKvSlabsResident' = physicalKvSlabsResident, latestGenerationId' = latestGenerationId, simulatedAgeDays' = simulatedAgeDays,
    currentModelGen' = currentModelGen, analyticalViewRebuilds' = analyticalViewRebuilds, bitemporalAuditsServed' = bitemporalAuditsServed, naiveTtlLossErr' = naiveTtlLossErr, crossModelKnowledgeLossErr' = crossModelKnowledgeLossErr, coldIntegrityOrTenantErr' = coldIntegrityOrTenantErr,
    physVidSemanticConflateErr' = physVidSemanticConflateErr, secondSsotDivergenceErr' = secondSsotDivergenceErr,
  }

  action step = any {
    baseStep,
    buggyHydrateDay1DefeatedFactWithoutLatestClosure,
  }
}

module neg3_model_upgrade_loses_kv_locked_knowledge {
  import ics_epistemic_sediment_graphar_base.*

  action buggyTieLongTermTruthToModelBoundKvSlabs: bool = all {
    (crossModelKnowledgeLossErr == 0),
    crossModelKnowledgeLossErr' = (crossModelKnowledgeLossErr + 1),
    sedimentSnapshotsPublished' = sedimentSnapshotsPublished, activeGroundedFacts' = activeGroundedFacts, coldDefeatedFacts' = coldDefeatedFacts, physicalKvSlabsResident' = physicalKvSlabsResident, latestGenerationId' = latestGenerationId, simulatedAgeDays' = simulatedAgeDays,
    currentModelGen' = currentModelGen, analyticalViewRebuilds' = analyticalViewRebuilds, bitemporalAuditsServed' = bitemporalAuditsServed, naiveTtlLossErr' = naiveTtlLossErr, zombieDefeatResurrectErr' = zombieDefeatResurrectErr, coldIntegrityOrTenantErr' = coldIntegrityOrTenantErr,
    physVidSemanticConflateErr' = physVidSemanticConflateErr, secondSsotDivergenceErr' = secondSsotDivergenceErr,
  }

  action step = any {
    baseStep,
    buggyTieLongTermTruthToModelBoundKvSlabs,
  }
}

module neg4_tampered_or_cross_tenant_cold_rule_admitted {
  import ics_epistemic_sediment_graphar_base.*

  action buggySkipCidOrTenantOrFourGateCheckOnColdHydrate: bool = all {
    (coldIntegrityOrTenantErr == 0),
    coldIntegrityOrTenantErr' = (coldIntegrityOrTenantErr + 1),
    sedimentSnapshotsPublished' = sedimentSnapshotsPublished, activeGroundedFacts' = activeGroundedFacts, coldDefeatedFacts' = coldDefeatedFacts, physicalKvSlabsResident' = physicalKvSlabsResident, latestGenerationId' = latestGenerationId, simulatedAgeDays' = simulatedAgeDays,
    currentModelGen' = currentModelGen, analyticalViewRebuilds' = analyticalViewRebuilds, bitemporalAuditsServed' = bitemporalAuditsServed, naiveTtlLossErr' = naiveTtlLossErr, zombieDefeatResurrectErr' = zombieDefeatResurrectErr, crossModelKnowledgeLossErr' = crossModelKnowledgeLossErr,
    physVidSemanticConflateErr' = physVidSemanticConflateErr, secondSsotDivergenceErr' = secondSsotDivergenceErr,
  }

  action step = any {
    baseStep,
    buggySkipCidOrTenantOrFourGateCheckOnColdHydrate,
  }
}

module neg5_physical_graphar_vid_conflated_with_entity_id {
  import ics_epistemic_sediment_graphar_base.*

  action buggyTreatGraphArRowIdAsSemanticEntityId: bool = all {
    (physVidSemanticConflateErr == 0),
    physVidSemanticConflateErr' = (physVidSemanticConflateErr + 1),
    sedimentSnapshotsPublished' = sedimentSnapshotsPublished, activeGroundedFacts' = activeGroundedFacts, coldDefeatedFacts' = coldDefeatedFacts, physicalKvSlabsResident' = physicalKvSlabsResident, latestGenerationId' = latestGenerationId, simulatedAgeDays' = simulatedAgeDays,
    currentModelGen' = currentModelGen, analyticalViewRebuilds' = analyticalViewRebuilds, bitemporalAuditsServed' = bitemporalAuditsServed, naiveTtlLossErr' = naiveTtlLossErr, zombieDefeatResurrectErr' = zombieDefeatResurrectErr, crossModelKnowledgeLossErr' = crossModelKnowledgeLossErr,
    coldIntegrityOrTenantErr' = coldIntegrityOrTenantErr, secondSsotDivergenceErr' = secondSsotDivergenceErr,
  }

  action step = any {
    baseStep,
    buggyTreatGraphArRowIdAsSemanticEntityId,
  }
}

module neg6_second_ssot_analytical_view_mutates_truth {
  import ics_epistemic_sediment_graphar_base.*

  action buggyAllowDuckDbViewWriteToDivergeFromSediment: bool = all {
    (secondSsotDivergenceErr == 0),
    secondSsotDivergenceErr' = (secondSsotDivergenceErr + 1),
    sedimentSnapshotsPublished' = sedimentSnapshotsPublished, activeGroundedFacts' = activeGroundedFacts, coldDefeatedFacts' = coldDefeatedFacts, physicalKvSlabsResident' = physicalKvSlabsResident, latestGenerationId' = latestGenerationId, simulatedAgeDays' = simulatedAgeDays,
    currentModelGen' = currentModelGen, analyticalViewRebuilds' = analyticalViewRebuilds, bitemporalAuditsServed' = bitemporalAuditsServed, naiveTtlLossErr' = naiveTtlLossErr, zombieDefeatResurrectErr' = zombieDefeatResurrectErr, crossModelKnowledgeLossErr' = crossModelKnowledgeLossErr,
    coldIntegrityOrTenantErr' = coldIntegrityOrTenantErr, physVidSemanticConflateErr' = physVidSemanticConflateErr,
  }

  action step = any {
    baseStep,
    buggyAllowDuckDbViewWriteToDivergeFromSediment,
  }
}
