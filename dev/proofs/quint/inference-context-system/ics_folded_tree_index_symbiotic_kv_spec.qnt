// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsFoldedTreeIndexSymbioticKvSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_folded_tree_index_symbiotic_kv_base {
  var indexBuilt: int
  var residentUncompKv: int
  var residentHasRetracted: int
  var kvCompressionLoss: int
  var activeBranch: int
  var committedOrgEpoch: int
  var enrichedEdgeCount: int
  var prunedSubtrees: int
  var witnessBlocksPinned: int
  var baseRePrefillCount: int
  var falsePruneErr: int
  var symbioticCalibErr: int
  var gqlRoundtripErr: int
  var unpinnedWitnessErr: int
  var retractedKvLeakErr: int

  action init = all {
    indexBuilt' = 0,
    residentUncompKv' = 0,
    residentHasRetracted' = 0,
    kvCompressionLoss' = 0,
    activeBranch' = 0,
    committedOrgEpoch' = 1,
    enrichedEdgeCount' = 0,
    prunedSubtrees' = 0,
    witnessBlocksPinned' = 0,
    baseRePrefillCount' = 0,
    falsePruneErr' = 0,
    symbioticCalibErr' = 0,
    gqlRoundtripErr' = 0,
    unpinnedWitnessErr' = 0,
    retractedKvLeakErr' = 0,
  }

  action actBuildIndexAndMountUncompressedKv: bool = all {
    (indexBuilt == 0),
    indexBuilt' = 1,
    residentUncompKv' = 1,
    residentHasRetracted' = 0,
    witnessBlocksPinned' = 1,
    kvCompressionLoss' = kvCompressionLoss, activeBranch' = activeBranch, committedOrgEpoch' = committedOrgEpoch, enrichedEdgeCount' = enrichedEdgeCount, prunedSubtrees' = prunedSubtrees, baseRePrefillCount' = baseRePrefillCount,
    falsePruneErr' = falsePruneErr, symbioticCalibErr' = symbioticCalibErr, gqlRoundtripErr' = gqlRoundtripErr, unpinnedWitnessErr' = unpinnedWitnessErr, retractedKvLeakErr' = retractedKvLeakErr,
  }

  action actFoldedTreeIndexedQueryInPlace: bool = all {
    (indexBuilt == 1),
    (residentUncompKv == 1),
    (residentHasRetracted == 0),
    (prunedSubtrees < 32),
    prunedSubtrees' = (prunedSubtrees + 4),
    witnessBlocksPinned' = 1,
    indexBuilt' = indexBuilt, residentUncompKv' = residentUncompKv, residentHasRetracted' = residentHasRetracted, kvCompressionLoss' = kvCompressionLoss, activeBranch' = activeBranch, committedOrgEpoch' = committedOrgEpoch,
    enrichedEdgeCount' = enrichedEdgeCount, baseRePrefillCount' = baseRePrefillCount, falsePruneErr' = falsePruneErr, symbioticCalibErr' = symbioticCalibErr, gqlRoundtripErr' = gqlRoundtripErr, unpinnedWitnessErr' = unpinnedWitnessErr,
    retractedKvLeakErr' = retractedKvLeakErr,
  }

  action actLlmEnrichCalibratedCommitted: bool = all {
    (indexBuilt == 1),
    (committedOrgEpoch < 8),
    (enrichedEdgeCount < 8),
    activeBranch' = 0,
    committedOrgEpoch' = (committedOrgEpoch + 1),
    enrichedEdgeCount' = (enrichedEdgeCount + 1),
    indexBuilt' = indexBuilt, residentUncompKv' = residentUncompKv, residentHasRetracted' = residentHasRetracted, kvCompressionLoss' = kvCompressionLoss, prunedSubtrees' = prunedSubtrees, witnessBlocksPinned' = witnessBlocksPinned,
    baseRePrefillCount' = baseRePrefillCount, falsePruneErr' = falsePruneErr, symbioticCalibErr' = symbioticCalibErr, gqlRoundtripErr' = gqlRoundtripErr, unpinnedWitnessErr' = unpinnedWitnessErr, retractedKvLeakErr' = retractedKvLeakErr,
  }

  action actLlmEnrichCalibratedWhatIfQuarantined: bool = all {
    (indexBuilt == 1),
    (enrichedEdgeCount < 8),
    activeBranch' = 2,
    enrichedEdgeCount' = (enrichedEdgeCount + 1),
    indexBuilt' = indexBuilt, residentUncompKv' = residentUncompKv, residentHasRetracted' = residentHasRetracted, kvCompressionLoss' = kvCompressionLoss, committedOrgEpoch' = committedOrgEpoch, prunedSubtrees' = prunedSubtrees,
    witnessBlocksPinned' = witnessBlocksPinned, baseRePrefillCount' = baseRePrefillCount, falsePruneErr' = falsePruneErr, symbioticCalibErr' = symbioticCalibErr, gqlRoundtripErr' = gqlRoundtripErr, unpinnedWitnessErr' = unpinnedWitnessErr,
    retractedKvLeakErr' = retractedKvLeakErr,
  }

  action actMarkSectionRetractedInKv: bool = all {
    (residentUncompKv == 1),
    (residentHasRetracted == 0),
    residentHasRetracted' = 1,
    indexBuilt' = indexBuilt, residentUncompKv' = residentUncompKv, kvCompressionLoss' = kvCompressionLoss, activeBranch' = activeBranch, committedOrgEpoch' = committedOrgEpoch, enrichedEdgeCount' = enrichedEdgeCount,
    prunedSubtrees' = prunedSubtrees, witnessBlocksPinned' = witnessBlocksPinned, baseRePrefillCount' = baseRePrefillCount, falsePruneErr' = falsePruneErr, symbioticCalibErr' = symbioticCalibErr, gqlRoundtripErr' = gqlRoundtripErr,
    unpinnedWitnessErr' = unpinnedWitnessErr, retractedKvLeakErr' = retractedKvLeakErr,
  }

  action actDredReassembleResidentKv: bool = all {
    (residentHasRetracted == 1),
    (baseRePrefillCount < 8),
    residentHasRetracted' = 0,
    witnessBlocksPinned' = 1,
    baseRePrefillCount' = (baseRePrefillCount + 1),
    indexBuilt' = indexBuilt, residentUncompKv' = residentUncompKv, kvCompressionLoss' = kvCompressionLoss, activeBranch' = activeBranch, committedOrgEpoch' = committedOrgEpoch, enrichedEdgeCount' = enrichedEdgeCount,
    prunedSubtrees' = prunedSubtrees, falsePruneErr' = falsePruneErr, symbioticCalibErr' = symbioticCalibErr, gqlRoundtripErr' = gqlRoundtripErr, unpinnedWitnessErr' = unpinnedWitnessErr, retractedKvLeakErr' = retractedKvLeakErr,
  }

  action baseStep = any {
    actBuildIndexAndMountUncompressedKv,
    actFoldedTreeIndexedQueryInPlace,
    actLlmEnrichCalibratedCommitted,
    actLlmEnrichCalibratedWhatIfQuarantined,
    actMarkSectionRetractedInKv,
    actDredReassembleResidentKv,
  }

  val invZeroKvCompressionLoss = (kvCompressionLoss == 0)
  val invZeroFalsePrune = (falsePruneErr == 0)
  val invZeroSymbioticCalibViolation = (symbioticCalibErr == 0)
  val invZeroGqlRoundtripDrift = (gqlRoundtripErr == 0)
  val invZeroUnpinnedWitnessOrRetractedLeak = ((unpinnedWitnessErr == 0) and (retractedKvLeakErr == 0))

  val invAll = all {
    invZeroKvCompressionLoss,
    invZeroFalsePrune,
    invZeroSymbioticCalibViolation,
    invZeroGqlRoundtripDrift,
    invZeroUnpinnedWitnessOrRetractedLeak,
  }
}

module ics_folded_tree_index_symbiotic_kv_spec {
  import ics_folded_tree_index_symbiotic_kv_base.*
  export ics_folded_tree_index_symbiotic_kv_base.*

  action step = baseStep

  run foldedTreeSymbioticUncompressedKvRun =
    init
      .then(actBuildIndexAndMountUncompressedKv)
      .expect(and {
    (indexBuilt == 1),
    (residentUncompKv == 1),
    (kvCompressionLoss == 0),
    invAll
  })
      .then(actFoldedTreeIndexedQueryInPlace)
      .expect(and {
    (prunedSubtrees == 4),
    (witnessBlocksPinned == 1),
    (baseRePrefillCount == 0),
    invAll
  })
      .then(actLlmEnrichCalibratedWhatIfQuarantined)
      .expect(and {
    (activeBranch == 2),
    (committedOrgEpoch == 1),
    (enrichedEdgeCount == 1),
    invAll
  })
      .then(actLlmEnrichCalibratedCommitted)
      .expect(and {
    (activeBranch == 0),
    (committedOrgEpoch == 2),
    (enrichedEdgeCount == 2),
    invAll
  })
      .then(actMarkSectionRetractedInKv)
      .expect(and {
    (residentHasRetracted == 1),
    invAll
  })
      .then(actDredReassembleResidentKv)
      .expect(and {
    (residentHasRetracted == 0),
    (witnessBlocksPinned == 1),
    invAll
  })
      .then(actFoldedTreeIndexedQueryInPlace)
      .expect(and {
    (prunedSubtrees == 8),
    (witnessBlocksPinned == 1),
    invAll
  })
}

module neg1_non_monotone_fold_false_prune {
  import ics_folded_tree_index_symbiotic_kv_base.*

  action buggyFoldPrunerDropsDeepLeafMatch: bool = all {
    (falsePruneErr == 0),
    prunedSubtrees' = (prunedSubtrees + 1),
    falsePruneErr' = (falsePruneErr + 1),
    indexBuilt' = indexBuilt, residentUncompKv' = residentUncompKv, residentHasRetracted' = residentHasRetracted, kvCompressionLoss' = kvCompressionLoss, activeBranch' = activeBranch, committedOrgEpoch' = committedOrgEpoch,
    enrichedEdgeCount' = enrichedEdgeCount, witnessBlocksPinned' = witnessBlocksPinned, baseRePrefillCount' = baseRePrefillCount, symbioticCalibErr' = symbioticCalibErr, gqlRoundtripErr' = gqlRoundtripErr, unpinnedWitnessErr' = unpinnedWitnessErr,
    retractedKvLeakErr' = retractedKvLeakErr,
  }

  action step = any {
    baseStep,
    buggyFoldPrunerDropsDeepLeafMatch,
  }
}

module neg2_uncalibrated_llm_cycle_or_auth_override {
  import ics_folded_tree_index_symbiotic_kv_base.*

  action buggyLlmEnrichBypassesMachineCalibrator: bool = all {
    (symbioticCalibErr == 0),
    enrichedEdgeCount' = (enrichedEdgeCount + 1),
    symbioticCalibErr' = (symbioticCalibErr + 1),
    indexBuilt' = indexBuilt, residentUncompKv' = residentUncompKv, residentHasRetracted' = residentHasRetracted, kvCompressionLoss' = kvCompressionLoss, activeBranch' = activeBranch, committedOrgEpoch' = committedOrgEpoch,
    prunedSubtrees' = prunedSubtrees, witnessBlocksPinned' = witnessBlocksPinned, baseRePrefillCount' = baseRePrefillCount, falsePruneErr' = falsePruneErr, gqlRoundtripErr' = gqlRoundtripErr, unpinnedWitnessErr' = unpinnedWitnessErr,
    retractedKvLeakErr' = retractedKvLeakErr,
  }

  action step = any {
    baseStep,
    buggyLlmEnrichBypassesMachineCalibrator,
  }
}

module neg3_lossy_gql_org_translation_drift {
  import ics_folded_tree_index_symbiotic_kv_base.*

  action buggyTranslatorDropsLateralRelation: bool = all {
    (gqlRoundtripErr == 0),
    gqlRoundtripErr' = (gqlRoundtripErr + 1),
    indexBuilt' = indexBuilt, residentUncompKv' = residentUncompKv, residentHasRetracted' = residentHasRetracted, kvCompressionLoss' = kvCompressionLoss, activeBranch' = activeBranch, committedOrgEpoch' = committedOrgEpoch,
    enrichedEdgeCount' = enrichedEdgeCount, prunedSubtrees' = prunedSubtrees, witnessBlocksPinned' = witnessBlocksPinned, baseRePrefillCount' = baseRePrefillCount, falsePruneErr' = falsePruneErr, symbioticCalibErr' = symbioticCalibErr,
    unpinnedWitnessErr' = unpinnedWitnessErr, retractedKvLeakErr' = retractedKvLeakErr,
  }

  action step = any {
    baseStep,
    buggyTranslatorDropsLateralRelation,
  }
}

module neg4_uncompressed_kv_skips_witness_or_leaks_retracted {
  import ics_folded_tree_index_symbiotic_kv_base.*

  action buggyInPlaceRetargetWithRetractedInResidentKv: bool = all {
    (retractedKvLeakErr == 0),
    witnessBlocksPinned' = 0,
    unpinnedWitnessErr' = (unpinnedWitnessErr + 1),
    retractedKvLeakErr' = (retractedKvLeakErr + 1),
    indexBuilt' = indexBuilt, residentUncompKv' = residentUncompKv, residentHasRetracted' = residentHasRetracted, kvCompressionLoss' = kvCompressionLoss, activeBranch' = activeBranch, committedOrgEpoch' = committedOrgEpoch,
    enrichedEdgeCount' = enrichedEdgeCount, prunedSubtrees' = prunedSubtrees, baseRePrefillCount' = baseRePrefillCount, falsePruneErr' = falsePruneErr, symbioticCalibErr' = symbioticCalibErr, gqlRoundtripErr' = gqlRoundtripErr,
  }

  action step = any {
    baseStep,
    buggyInPlaceRetargetWithRetractedInResidentKv,
  }
}
