// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded state-machine specification for the stateless SynthesisOracle gate,
// complete competing-branch hypothesis matrix, and inert ContextTrunk journal
// handoff & crash recovery.

module synthesis_oracle_trunk_recovery {
  var lastProposalKind: str
  var lastProposalAdmitted: bool
  var lastBranchCount: int
  var lastMaxBranches: int
  var lastHypCount: int
  var lastMatrixAssessedCount: int

  var handoffPlanned: bool
  var handoffRuntimeExecuted: bool
  var openRequiredBranches: int
  var recovered: bool
  var needsReconciliation: bool

  action init = all {
    lastProposalKind' = "none",
    lastProposalAdmitted' = false,
    lastBranchCount' = 0,
    lastMaxBranches' = 4,
    lastHypCount' = 2,
    lastMatrixAssessedCount' = 0,
    handoffPlanned' = false,
    handoffRuntimeExecuted' = false,
    openRequiredBranches' = 0,
    recovered' = false,
    needsReconciliation' = false,
  }

  action evaluateOracleProposal(kind: str, secOk: bool, bCount: int, maxB: int, hCount: int): bool =
    val admitted =
      if (kind == "raw-single-step-tool-call") false
      else if (kind == "typed-funflow-dag-patch") (secOk and bCount > 0)
      else (secOk and bCount > 0 and bCount <= maxB)
    all {
      lastProposalKind' = kind,
      lastProposalAdmitted' = admitted,
      lastBranchCount' = bCount,
      lastMaxBranches' = maxB,
      lastHypCount' = hCount,
      lastMatrixAssessedCount' = if (admitted and kind == "bounded-competing-branches") (bCount * hCount) else 0,
      handoffPlanned' = handoffPlanned,
      handoffRuntimeExecuted' = handoffRuntimeExecuted,
      openRequiredBranches' = openRequiredBranches,
      recovered' = recovered,
      needsReconciliation' = needsReconciliation,
    }

  action planHandoff(openReq: int): bool = all {
    handoffPlanned' = true,
    handoffRuntimeExecuted' = false,
    openRequiredBranches' = openReq,
    recovered' = false,
    needsReconciliation' = false,
    lastProposalKind' = lastProposalKind,
    lastProposalAdmitted' = lastProposalAdmitted,
    lastBranchCount' = lastBranchCount,
    lastMaxBranches' = lastMaxBranches,
    lastHypCount' = lastHypCount,
    lastMatrixAssessedCount' = lastMatrixAssessedCount,
  }

  action recoverFromSnapshot = all {
    handoffPlanned,
    recovered' = true,
    needsReconciliation' = (openRequiredBranches > 0),
    handoffPlanned' = handoffPlanned,
    handoffRuntimeExecuted' = false,
    openRequiredBranches' = openRequiredBranches,
    lastProposalKind' = lastProposalKind,
    lastProposalAdmitted' = lastProposalAdmitted,
    lastBranchCount' = lastBranchCount,
    lastMaxBranches' = lastMaxBranches,
    lastHypCount' = lastHypCount,
    lastMatrixAssessedCount' = lastMatrixAssessedCount,
  }

  action step = any {
    nondet k = oneOf(Set("raw-single-step-tool-call", "typed-funflow-dag-patch", "bounded-competing-branches"))
    nondet s = oneOf(Set(true, false))
    nondet b = oneOf(Set(0, 2, 5))
    nondet h = oneOf(Set(1, 2, 3))
    evaluateOracleProposal(k, s, b, 4, h),
    nondet o = oneOf(Set(0, 1, 2))
    planHandoff(o),
    recoverFromSnapshot,
  }

  val invNoRawReactToolCall =
    (lastProposalKind == "raw-single-step-tool-call") implies not(lastProposalAdmitted)

  val invCompetingBranchesBounded =
    (lastProposalAdmitted and lastProposalKind == "bounded-competing-branches") implies
      (lastBranchCount > 0 and lastBranchCount <= lastMaxBranches)

  val invMatrixCoversAllHypotheses =
    (lastProposalAdmitted and lastProposalKind == "bounded-competing-branches") implies
      (lastMatrixAssessedCount == lastBranchCount * lastHypCount)

  val invHandoffIsZeroCodeReplay =
    handoffPlanned implies not(handoffRuntimeExecuted)

  val invRecoveryFlagsOpenRequired =
    recovered implies (needsReconciliation == (openRequiredBranches > 0))

  val invAll =
    invNoRawReactToolCall and
    invCompetingBranchesBounded and
    invMatrixCoversAllHypotheses and
    invHandoffIsZeroCodeReplay and
    invRecoveryFlagsOpenRequired
}
