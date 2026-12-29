// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for Global Zero-Raw-Box Atomic Cell Convergence across
// all 8 production planes:
//   - DAG algebraic-effect atomic telemetry cells (`runtime/continuation/features/dag-effects/effects.ss`)
//   - Lock-free `atomic-box-swap!` take-once aux thunk (`runtime/decode/continuation-batch.ss`)
//   - Atomic SplitMix64 seeded RNG cell (`runtime/inference-engine/dtype-bridge.ss`)
//   - Atomic `children-box` response-branch counter (`server/http-plane/features/cluster-gateway/standard-serving-state.ss`)

module global_atomic_cell_zero_raw_box_safety_spec {
  var verifiedCount: int
  var prunedCount: int
  var abortCount: int
  var auxArmed: bool
  var auxExecutions: int
  var rngCalls: int
  var rngZeroSkipped: int
  var childrenBranches: int
  var lastOp: str

  action init = all {
    verifiedCount' = 0,
    prunedCount' = 0,
    abortCount' = 0,
    auxArmed' = true,
    auxExecutions' = 0,
    rngCalls' = 0,
    rngZeroSkipped' = 0,
    childrenBranches' = 0,
    lastOp' = "init",
  }

  action verifyBranchPass = all {
    verifiedCount < 8,
    verifiedCount' = verifiedCount + 1,
    prunedCount' = prunedCount,
    abortCount' = abortCount,
    auxArmed' = auxArmed,
    auxExecutions' = auxExecutions,
    rngCalls' = rngCalls,
    rngZeroSkipped' = rngZeroSkipped,
    childrenBranches' = childrenBranches,
    lastOp' = "verify-pass",
  }

  action verifyBranchFail = all {
    prunedCount < 8,
    verifiedCount' = verifiedCount,
    prunedCount' = prunedCount + 1,
    abortCount' = abortCount,
    auxArmed' = auxArmed,
    auxExecutions' = auxExecutions,
    rngCalls' = rngCalls,
    rngZeroSkipped' = rngZeroSkipped,
    childrenBranches' = childrenBranches,
    lastOp' = "verify-fail",
  }

  action judgeAdmitWinner = all {
    verifiedCount' = verifiedCount,
    prunedCount' = prunedCount,
    abortCount' = abortCount,
    auxArmed' = auxArmed,
    auxExecutions' = auxExecutions,
    rngCalls' = rngCalls,
    rngZeroSkipped' = rngZeroSkipped,
    childrenBranches' = childrenBranches,
    lastOp' = "judge-admit",
  }

  action judgePruneAbort = all {
    abortCount < 8,
    verifiedCount' = verifiedCount,
    prunedCount' = prunedCount,
    abortCount' = abortCount + 1,
    auxArmed' = auxArmed,
    auxExecutions' = auxExecutions,
    rngCalls' = rngCalls,
    rngZeroSkipped' = rngZeroSkipped,
    childrenBranches' = childrenBranches,
    lastOp' = "judge-prune-abort",
  }

  // Atomic `atomic-box-swap! aux-thunk-box #f`: executes at most once even on repeated claims.
  action claimAuxOnce = all {
    verifiedCount' = verifiedCount,
    prunedCount' = prunedCount,
    abortCount' = abortCount,
    auxArmed' = false,
    auxExecutions' = if (auxArmed) auxExecutions + 1 else auxExecutions,
    rngCalls' = rngCalls,
    rngZeroSkipped' = rngZeroSkipped,
    childrenBranches' = childrenBranches,
    lastOp' = if (auxArmed) "aux-claim-first" else "aux-claim-dup",
  }

  action rngSeedStep = all {
    rngCalls < 8,
    verifiedCount' = verifiedCount,
    prunedCount' = prunedCount,
    abortCount' = abortCount,
    auxArmed' = auxArmed,
    auxExecutions' = auxExecutions,
    rngCalls' = rngCalls + 1,
    rngZeroSkipped' = rngZeroSkipped,
    childrenBranches' = childrenBranches,
    lastOp' = "rng-seed-step",
  }

  action rngNegSkip = all {
    rngZeroSkipped < 8,
    verifiedCount' = verifiedCount,
    prunedCount' = prunedCount,
    abortCount' = abortCount,
    auxArmed' = auxArmed,
    auxExecutions' = auxExecutions,
    rngCalls' = rngCalls,
    rngZeroSkipped' = rngZeroSkipped + 1,
    childrenBranches' = childrenBranches,
    lastOp' = "rng-neg-skip",
  }

  action incChildrenBranch = all {
    childrenBranches < 8,
    verifiedCount' = verifiedCount,
    prunedCount' = prunedCount,
    abortCount' = abortCount,
    auxArmed' = auxArmed,
    auxExecutions' = auxExecutions,
    rngCalls' = rngCalls,
    rngZeroSkipped' = rngZeroSkipped,
    childrenBranches' = childrenBranches + 1,
    lastOp' = "children-branch-inc",
  }

  action step = any {
    verifyBranchPass,
    verifyBranchFail,
    judgeAdmitWinner,
    judgePruneAbort,
    claimAuxOnce,
    rngSeedStep,
    rngNegSkip,
    incChildrenBranch,
  }

  val invNoDoubleAuxClaim = auxExecutions <= 1
  val invAuxArmedConsistent = auxArmed implies (auxExecutions == 0)
  val invAuxConsumedConsistent = not(auxArmed) implies (auxExecutions == 1)
  val invCountsNonNegative =
    verifiedCount >= 0 and prunedCount >= 0 and abortCount >= 0 and
    rngCalls >= 0 and rngZeroSkipped >= 0 and childrenBranches >= 0
  val invJudgeAbortCounted =
    (lastOp == "judge-prune-abort") implies (abortCount >= 1)

  val invAll =
    invNoDoubleAuxClaim and
    invAuxArmedConsistent and
    invAuxConsumedConsistent and
    invCountsNonNegative and
    invJudgeAbortCounted
}
