// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for synthesis_oracle_trunk_recovery:
// each mutant intentionally violates one invariant and asserts detection.

module synthesis_oracle_trunk_recovery_adversarial {
  import synthesis_oracle_trunk_recovery.* from "./synthesis_oracle_trunk_recovery"

  action mutantAllowRawReactToolCall = all {
    lastProposalKind' = "raw-single-step-tool-call",
    lastProposalAdmitted' = true,
    lastBranchCount' = 1,
    lastMaxBranches' = 4,
    lastHypCount' = 2,
    lastMatrixAssessedCount' = 0,
    handoffPlanned' = handoffPlanned,
    handoffRuntimeExecuted' = handoffRuntimeExecuted,
    openRequiredBranches' = openRequiredBranches,
    recovered' = recovered,
    needsReconciliation' = needsReconciliation,
  }

  action mutantUnboundedCompetingBranches = all {
    lastProposalKind' = "bounded-competing-branches",
    lastProposalAdmitted' = true,
    lastBranchCount' = 6,
    lastMaxBranches' = 4,
    lastHypCount' = 2,
    lastMatrixAssessedCount' = 12,
    handoffPlanned' = handoffPlanned,
    handoffRuntimeExecuted' = handoffRuntimeExecuted,
    openRequiredBranches' = openRequiredBranches,
    recovered' = recovered,
    needsReconciliation' = needsReconciliation,
  }

  action mutantIncompleteHypothesisMatrix = all {
    lastProposalKind' = "bounded-competing-branches",
    lastProposalAdmitted' = true,
    lastBranchCount' = 2,
    lastMaxBranches' = 4,
    lastHypCount' = 3,
    lastMatrixAssessedCount' = 2,
    handoffPlanned' = handoffPlanned,
    handoffRuntimeExecuted' = handoffRuntimeExecuted,
    openRequiredBranches' = openRequiredBranches,
    recovered' = recovered,
    needsReconciliation' = needsReconciliation,
  }

  action mutantHandoffExecutesRuntimeCode = all {
    handoffPlanned' = true,
    handoffRuntimeExecuted' = true,
    openRequiredBranches' = 1,
    recovered' = false,
    needsReconciliation' = false,
    lastProposalKind' = lastProposalKind,
    lastProposalAdmitted' = lastProposalAdmitted,
    lastBranchCount' = lastBranchCount,
    lastMaxBranches' = lastMaxBranches,
    lastHypCount' = lastHypCount,
    lastMatrixAssessedCount' = lastMatrixAssessedCount,
  }

  action mutantRecoveryIgnoresOpenRequiredBranches = all {
    handoffPlanned' = true,
    handoffRuntimeExecuted' = false,
    openRequiredBranches' = 2,
    recovered' = true,
    needsReconciliation' = false,
    lastProposalKind' = lastProposalKind,
    lastProposalAdmitted' = lastProposalAdmitted,
    lastBranchCount' = lastBranchCount,
    lastMaxBranches' = lastMaxBranches,
    lastHypCount' = lastHypCount,
    lastMatrixAssessedCount' = lastMatrixAssessedCount,
  }

  run testMutant1Caught = init.then(mutantAllowRawReactToolCall).expect(not(invNoRawReactToolCall))
  run testMutant2Caught = init.then(mutantUnboundedCompetingBranches).expect(not(invCompetingBranchesBounded))
  run testMutant3Caught = init.then(mutantIncompleteHypothesisMatrix).expect(not(invMatrixCoversAllHypotheses))
  run testMutant4Caught = init.then(mutantHandoffExecutesRuntimeCode).expect(not(invHandoffIsZeroCodeReplay))
  run testMutant5Caught = init.then(mutantRecoveryIgnoresOpenRequiredBranches).expect(not(invRecoveryFlagsOpenRequired))
}
