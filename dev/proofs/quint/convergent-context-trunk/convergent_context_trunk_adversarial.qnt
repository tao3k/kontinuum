// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant tests verifying that each invariant in
// `convergent_context_trunk` catches deliberate safety regressions.

module convergent_context_trunk_adversarial {

  import convergent_context_trunk.* from "./convergent_context_trunk"

  // Mutant 1: Child branch bypasses parent denylist and receives cap 3
  action mutantCapabilityEscalation = {
    val badBranch: Branch = {
      id: nextBranchId,
      boundCut: trunkCut,
      boundEpoch: trunkEpoch,
      kvPrefix: trunkKvPrefix,
      requiredForApex: false,
      status: "active",
      allowedCaps: Set(1, 3),
      deniedCaps: Set()
    }
    all {
      trunkCut' = trunkCut,
      trunkEpoch' = trunkEpoch,
      trunkKvPrefix' = trunkKvPrefix,
      trunkGrantLive' = trunkGrantLive,
      apexOpen' = apexOpen,
      apexEvidenceLive' = apexEvidenceLive,
      branches' = branches.union(Set(badBranch)),
      nextBranchId' = nextBranchId + 1,
      counterexamples' = counterexamples,
      prevCounterexamples' = counterexamples,
      escalationViolations' = escalationViolations + 1,
      finalityViolations' = finalityViolations,
      staleStepViolations' = staleStepViolations,
      prematureApexViolations' = prematureApexViolations,
      counterexampleDropViolations' = counterexampleDropViolations,
    }
  }

  // Mutant 2: Subordinate branch directly finalizes the Trunk
  action mutantDirectFinality = all {
    trunkCut' = trunkCut,
    trunkEpoch' = trunkEpoch,
    trunkKvPrefix' = trunkKvPrefix,
    trunkGrantLive' = trunkGrantLive,
    apexOpen' = false,
    apexEvidenceLive' = apexEvidenceLive,
    branches' = branches,
    nextBranchId' = nextBranchId,
    counterexamples' = counterexamples,
    prevCounterexamples' = counterexamples,
    escalationViolations' = escalationViolations,
    finalityViolations' = finalityViolations + 1,
    staleStepViolations' = staleStepViolations,
    prematureApexViolations' = prematureApexViolations,
    counterexampleDropViolations' = counterexampleDropViolations,
  }

  // Mutant 3: Epoch advances without superseding active stale branch
  action mutantStaleBranchSurvives = {
    val staleBranch: Branch = {
      id: nextBranchId,
      boundCut: trunkCut,
      boundEpoch: trunkEpoch,
      kvPrefix: trunkKvPrefix,
      requiredForApex: true,
      status: "active",
      allowedCaps: Set(1),
      deniedCaps: PARENT_DENIED
    }
    all {
      trunkCut' = trunkCut,
      trunkEpoch' = trunkEpoch + 1,
      trunkKvPrefix' = trunkKvPrefix,
      trunkGrantLive' = trunkGrantLive,
      apexOpen' = apexOpen,
      apexEvidenceLive' = apexEvidenceLive,
      branches' = branches.union(Set(staleBranch)),
      nextBranchId' = nextBranchId + 1,
      counterexamples' = counterexamples,
      prevCounterexamples' = counterexamples,
      escalationViolations' = escalationViolations,
      finalityViolations' = finalityViolations,
      staleStepViolations' = staleStepViolations + 1,
      prematureApexViolations' = prematureApexViolations,
      counterexampleDropViolations' = counterexampleDropViolations,
    }
  }

  // Mutant 4: Apex converges while a required branch is still active
  action mutantPrematureApex = {
    val openReq: Branch = {
      id: nextBranchId,
      boundCut: trunkCut,
      boundEpoch: trunkEpoch,
      kvPrefix: trunkKvPrefix,
      requiredForApex: true,
      status: "active",
      allowedCaps: Set(1),
      deniedCaps: PARENT_DENIED
    }
    all {
      trunkCut' = trunkCut,
      trunkEpoch' = trunkEpoch,
      trunkKvPrefix' = trunkKvPrefix,
      trunkGrantLive' = trunkGrantLive,
      apexOpen' = false,
      apexEvidenceLive' = false,
      branches' = branches.union(Set(openReq)),
      nextBranchId' = nextBranchId + 1,
      counterexamples' = counterexamples,
      prevCounterexamples' = counterexamples,
      escalationViolations' = escalationViolations,
      finalityViolations' = finalityViolations,
      staleStepViolations' = staleStepViolations,
      prematureApexViolations' = prematureApexViolations + 1,
      counterexampleDropViolations' = counterexampleDropViolations,
    }
  }

  // Mutant 5: Cancelled branch drops previously recorded counterexamples
  action mutantCounterexampleDrop = all {
    trunkCut' = trunkCut,
    trunkEpoch' = trunkEpoch,
    trunkKvPrefix' = trunkKvPrefix,
    trunkGrantLive' = trunkGrantLive,
    apexOpen' = apexOpen,
    apexEvidenceLive' = apexEvidenceLive,
    branches' = branches,
    nextBranchId' = nextBranchId,
    counterexamples' = Set(),
    prevCounterexamples' = Set(10),
    escalationViolations' = escalationViolations,
    finalityViolations' = finalityViolations,
    staleStepViolations' = staleStepViolations,
    prematureApexViolations' = prematureApexViolations,
    counterexampleDropViolations' = counterexampleDropViolations + 1,
  }

  run escalationCaughtTest =
    init.then(mutantCapabilityEscalation).then(all { assert(not(invNoCapabilityEscalation)), stutter })

  run finalityCaughtTest =
    init.then(mutantDirectFinality).then(all { assert(not(invNoDirectBranchFinality)), stutter })

  run staleBranchCaughtTest =
    init.then(mutantStaleBranchSurvives).then(all { assert(not(invNoStaleOrZombieActiveBranch)), stutter })

  run prematureApexCaughtTest =
    init.then(mutantPrematureApex).then(all { assert(not(invNoPrematureApexConvergence)), stutter })

  run counterexampleDropCaughtTest =
    init.then(mutantCounterexampleDrop).then(all { assert(not(invCounterexampleMonotonicity)), stutter })
}
