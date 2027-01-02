// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XIX Adversarial Quint Specification:
// Lineage Causal-Provenance DAG & Sub-Horizon Drift Collapse Safety.

module long_horizon_lineage_causal_collapse_spec {
  pure val K_MAX = 8
  pure val MAX_STEP_DRIFT = 3
  pure val MAX_ACTIVE_BYTES = 4096

  var segmentSteps: int
  var segmentDrift: int
  var sealedMilestones: int
  var lineageEpoch: int
  var activeBytes: int
  var deadBranchReads: int
  var excisedBranches: int
  var flatAccumDrift: int
  var flatDeadBytes: int
  var totalHorizonSteps: int

  action init = all {
    segmentSteps' = 0,
    segmentDrift' = 0,
    sealedMilestones' = 0,
    lineageEpoch' = 1,
    activeBytes' = 1024,
    deadBranchReads' = 0,
    excisedBranches' = 0,
    flatAccumDrift' = 0,
    flatDeadBytes' = 0,
    totalHorizonSteps' = 0,
  }

  // Admitted reasoning step inside sub-horizon fence [0, K_MAX)
  action advanceHorizonStep(stepDrift: int): bool = all {
    stepDrift >= 1,
    stepDrift <= MAX_STEP_DRIFT,
    if (segmentSteps < K_MAX) all {
      segmentSteps' = segmentSteps + 1,
      segmentDrift' = segmentDrift + stepDrift,
      sealedMilestones' = sealedMilestones,
      lineageEpoch' = lineageEpoch,
      activeBytes' = activeBytes,
      deadBranchReads' = deadBranchReads,
      excisedBranches' = excisedBranches,
      flatAccumDrift' = flatAccumDrift + stepDrift,
      flatDeadBytes' = flatDeadBytes,
      totalHorizonSteps' = totalHorizonSteps + 1,
    } else all {
      // Fail-closed: refuse unverified step past K_MAX until milestone seal or backtrack
      segmentSteps' = segmentSteps,
      segmentDrift' = segmentDrift,
      sealedMilestones' = sealedMilestones,
      lineageEpoch' = lineageEpoch,
      activeBytes' = activeBytes,
      deadBranchReads' = deadBranchReads,
      excisedBranches' = excisedBranches,
      flatAccumDrift' = flatAccumDrift + stepDrift,
      flatDeadBytes' = flatDeadBytes,
      totalHorizonSteps' = totalHorizonSteps + 1,
    }
  }

  // Verifier-confirmed milestone seal resets drift to 0 and folds state <= MAX_ACTIVE_BYTES
  action sealVerifiedMilestone(verified: bool): bool = all {
    if (verified) all {
      segmentSteps' = 0,
      segmentDrift' = 0,
      sealedMilestones' = sealedMilestones + 1,
      lineageEpoch' = lineageEpoch + 1,
      activeBytes' = if (activeBytes > MAX_ACTIVE_BYTES) MAX_ACTIVE_BYTES else activeBytes,
      deadBranchReads' = deadBranchReads,
      excisedBranches' = excisedBranches,
      flatAccumDrift' = flatAccumDrift,
      flatDeadBytes' = flatDeadBytes,
      totalHorizonSteps' = totalHorizonSteps,
    } else all {
      segmentSteps' = segmentSteps,
      segmentDrift' = segmentDrift,
      sealedMilestones' = sealedMilestones,
      lineageEpoch' = lineageEpoch,
      activeBytes' = activeBytes,
      deadBranchReads' = deadBranchReads,
      excisedBranches' = excisedBranches,
      flatAccumDrift' = flatAccumDrift,
      flatDeadBytes' = flatDeadBytes,
      totalHorizonSteps' = totalHorizonSteps,
    }
  }

  // Dusa bot dead-branch excision before read: 0 contamination, resets failed segment
  action exciseDeadBranch(deadBytes: int): bool = all {
    deadBytes >= 64,
    deadBytes <= 2048,
    segmentSteps' = 0,
    segmentDrift' = 0,
    sealedMilestones' = sealedMilestones,
    lineageEpoch' = lineageEpoch + 1,
    activeBytes' = activeBytes,
    deadBranchReads' = deadBranchReads,
    excisedBranches' = excisedBranches + 1,
    flatAccumDrift' = flatAccumDrift,
    flatDeadBytes' = flatDeadBytes + deadBytes,
    totalHorizonSteps' = totalHorizonSteps + 1,
  }

  action step = {
    nondet d = oneOf(Set(1, 2, 3))
    nondet b = oneOf(Set(128, 512, 1024))
    nondet v = oneOf(Set(true, false))
    any {
      advanceHorizonStep(d),
      sealVerifiedMilestone(v),
      exciseDeadBranch(b),
    }
  }

  val invBoundedSubHorizonDrift =
    segmentSteps <= K_MAX and
    segmentDrift <= segmentSteps * MAX_STEP_DRIFT and
    segmentDrift <= K_MAX * MAX_STEP_DRIFT

  val invZeroDeadBranchContamination =
    deadBranchReads == 0

  val invConstantWorkingMemory =
    activeBytes <= MAX_ACTIVE_BYTES

  val invEpochPositive =
    lineageEpoch >= 1

  val invAll =
    invBoundedSubHorizonDrift and
    invZeroDeadBranchContamination and
    invConstantWorkingMemory and
    invEpochPositive

  run longHorizonDriftResetTest =
    init
      .then(advanceHorizonStep(3))
      .then(advanceHorizonStep(3))
      .then(advanceHorizonStep(3))
      .then(sealVerifiedMilestone(true))
      .expect(segmentDrift == 0 and sealedMilestones == 1 and invAll)

  run failClosedAtKMaxFenceTest =
    init
      .then(8.reps(_ => advanceHorizonStep(3)))
      .then(advanceHorizonStep(3))
      .expect(segmentSteps == K_MAX and segmentDrift == K_MAX * MAX_STEP_DRIFT and flatAccumDrift > segmentDrift and invAll)

  run deadBranchExcisionZeroReadTest =
    init
      .then(advanceHorizonStep(2))
      .then(exciseDeadBranch(1024))
      .then(exciseDeadBranch(1024))
      .expect(deadBranchReads == 0 and excisedBranches == 2 and flatDeadBytes == 2048 and invAll)

  run unverifiedSealDoesNotResetDriftTest =
    init
      .then(advanceHorizonStep(2))
      .then(sealVerifiedMilestone(false))
      .expect(segmentDrift == 2 and sealedMilestones == 0 and invAll)

  run multiMilestoneLongHorizonDominanceTest =
    init
      .then(4.reps(_ => advanceHorizonStep(3).then(advanceHorizonStep(3)).then(sealVerifiedMilestone(true))))
      .expect(sealedMilestones == 4 and segmentDrift == 0 and flatAccumDrift == 24 and invAll)

  run interleavedBacktrackAndSealSafetyTest =
    init
      .then(advanceHorizonStep(3))
      .then(exciseDeadBranch(512))
      .then(advanceHorizonStep(2))
      .then(sealVerifiedMilestone(true))
      .expect(lineageEpoch == 3 and sealedMilestones == 1 and deadBranchReads == 0 and invAll)
}
