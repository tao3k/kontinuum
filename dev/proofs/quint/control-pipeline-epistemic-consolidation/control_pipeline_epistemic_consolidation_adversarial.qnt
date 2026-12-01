// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for control_pipeline_epistemic_consolidation:
// each mutant intentionally violates one invariant and asserts detection.

module control_pipeline_epistemic_consolidation_adversarial {
  import control_pipeline_epistemic_consolidation.* from "./control_pipeline_epistemic_consolidation"

  action mutantEagerPipelineMutatesDownstream = all {
    downstreamMutations' = downstreamMutations + 1,
    lastPipelineDenied' = true,
    downstreamMutatedOnDeny' = true,
    liveEpoch' = liveEpoch,
    retractedPremises' = retractedPremises,
    projAdmitted' = projAdmitted,
    projExhaustive' = projExhaustive,
    lastBranchKind' = lastBranchKind,
    lastBranchAdmitted' = lastBranchAdmitted,
    quotientAdmitted' = quotientAdmitted,
    quotientProposer' = quotientProposer,
    quotientOwner' = quotientOwner,
    quotientApprover' = quotientApprover,
    quotientRawCost' = quotientRawCost,
    quotientCompCost' = quotientCompCost,
    quotientCited' = quotientCited,
    quotientSurvives' = quotientSurvives,
    historicalAuditRetained' = historicalAuditRetained,
    capsuleBoundEpoch' = capsuleBoundEpoch,
    capsuleDigestMatches' = capsuleDigestMatches,
    capsuleColdVerified' = capsuleColdVerified,
    capsuleHotApplicable' = capsuleHotApplicable,
  }

  action mutantNonExhaustiveAllowsDestructive = all {
    projAdmitted' = true,
    projExhaustive' = false,
    lastBranchKind' = "destructive-remediation",
    lastBranchAdmitted' = true,
    liveEpoch' = liveEpoch,
    retractedPremises' = retractedPremises,
    downstreamMutations' = downstreamMutations,
    lastPipelineDenied' = lastPipelineDenied,
    downstreamMutatedOnDeny' = downstreamMutatedOnDeny,
    quotientAdmitted' = quotientAdmitted,
    quotientProposer' = quotientProposer,
    quotientOwner' = quotientOwner,
    quotientApprover' = quotientApprover,
    quotientRawCost' = quotientRawCost,
    quotientCompCost' = quotientCompCost,
    quotientCited' = quotientCited,
    quotientSurvives' = quotientSurvives,
    historicalAuditRetained' = historicalAuditRetained,
    capsuleBoundEpoch' = capsuleBoundEpoch,
    capsuleDigestMatches' = capsuleDigestMatches,
    capsuleColdVerified' = capsuleColdVerified,
    capsuleHotApplicable' = capsuleHotApplicable,
  }

  action mutantTwoPartySoDBypassesConsolidation = all {
    quotientAdmitted' = true,
    quotientProposer' = "a",
    quotientOwner' = "b",
    quotientApprover' = "a",
    quotientRawCost' = 10,
    quotientCompCost' = 3,
    quotientCited' = Set("prem-1"),
    quotientSurvives' = true,
    historicalAuditRetained' = true,
    liveEpoch' = liveEpoch,
    retractedPremises' = retractedPremises,
    downstreamMutations' = downstreamMutations,
    lastPipelineDenied' = lastPipelineDenied,
    downstreamMutatedOnDeny' = downstreamMutatedOnDeny,
    projAdmitted' = projAdmitted,
    projExhaustive' = projExhaustive,
    lastBranchKind' = lastBranchKind,
    lastBranchAdmitted' = lastBranchAdmitted,
    capsuleBoundEpoch' = capsuleBoundEpoch,
    capsuleDigestMatches' = capsuleDigestMatches,
    capsuleColdVerified' = capsuleColdVerified,
    capsuleHotApplicable' = capsuleHotApplicable,
  }

  action mutantRetractedPremiseStillSurvives = all {
    retractedPremises' = Set("prem-1"),
    quotientAdmitted' = true,
    quotientProposer' = "a",
    quotientOwner' = "b",
    quotientApprover' = "c",
    quotientRawCost' = 10,
    quotientCompCost' = 3,
    quotientCited' = Set("prem-1"),
    quotientSurvives' = true,
    historicalAuditRetained' = true,
    liveEpoch' = liveEpoch,
    downstreamMutations' = downstreamMutations,
    lastPipelineDenied' = lastPipelineDenied,
    downstreamMutatedOnDeny' = downstreamMutatedOnDeny,
    projAdmitted' = projAdmitted,
    projExhaustive' = projExhaustive,
    lastBranchKind' = lastBranchKind,
    lastBranchAdmitted' = lastBranchAdmitted,
    capsuleBoundEpoch' = capsuleBoundEpoch,
    capsuleDigestMatches' = capsuleDigestMatches,
    capsuleColdVerified' = capsuleColdVerified,
    capsuleHotApplicable' = capsuleHotApplicable,
  }

  action mutantStaleCapsuleHotApplied = all {
    liveEpoch' = 2,
    capsuleBoundEpoch' = 1,
    capsuleDigestMatches' = true,
    capsuleColdVerified' = true,
    capsuleHotApplicable' = true,
    retractedPremises' = retractedPremises,
    downstreamMutations' = downstreamMutations,
    lastPipelineDenied' = lastPipelineDenied,
    downstreamMutatedOnDeny' = downstreamMutatedOnDeny,
    projAdmitted' = projAdmitted,
    projExhaustive' = projExhaustive,
    lastBranchKind' = lastBranchKind,
    lastBranchAdmitted' = lastBranchAdmitted,
    quotientAdmitted' = quotientAdmitted,
    quotientProposer' = quotientProposer,
    quotientOwner' = quotientOwner,
    quotientApprover' = quotientApprover,
    quotientRawCost' = quotientRawCost,
    quotientCompCost' = quotientCompCost,
    quotientCited' = quotientCited,
    quotientSurvives' = quotientSurvives,
    historicalAuditRetained' = historicalAuditRetained,
  }

  run testMutant1Caught = init.then(mutantEagerPipelineMutatesDownstream).expect(not(invNoDownstreamMutationOnDeny))
  run testMutant2Caught = init.then(mutantNonExhaustiveAllowsDestructive).expect(not(invDestructiveRequiresExhaustive))
  run testMutant3Caught = init.then(mutantTwoPartySoDBypassesConsolidation).expect(not(invConsolidationSoDAndCompression))
  run testMutant4Caught = init.then(mutantRetractedPremiseStillSurvives).expect(not(invRetractedPremiseInvalidatesSurvival))
  run testMutant5Caught = init.then(mutantStaleCapsuleHotApplied).expect(not(invHotCapsuleRequiresLiveCutAndDigest))
}
