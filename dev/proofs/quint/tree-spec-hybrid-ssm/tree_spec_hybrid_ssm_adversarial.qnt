// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Regression Suite for `tree_spec_hybrid_ssm.qnt` (Stage XVIII-3).

module tree_spec_hybrid_ssm_adversarial {
  import tree_spec_hybrid_ssm.* from "./tree_spec_hybrid_ssm"

  // Mutant 1: Allocate a 64 MiB per-branch SSM clone instead of zero-clone ring indexing
  action mutantSsmBranchClone = all {
    nodeCount' = nodeCount,
    activeDepth' = activeDepth,
    extraSsmBranchClones' = 1,
    causalityViolated' = causalityViolated,
    depthRaceObserved' = depthRaceObserved,
    crossBranchLeakObserved' = crossBranchLeakObserved,
    linearDominanceViolated' = linearDominanceViolated,
    ringOobObserved' = ringOobObserved,
  }

  // Mutant 2: Non-causal forward parent reference (parent[i] >= i)
  action mutantForwardParentCycle = all {
    nodeCount' = nodeCount,
    activeDepth' = activeDepth,
    extraSsmBranchClones' = extraSsmBranchClones,
    causalityViolated' = true,
    depthRaceObserved' = depthRaceObserved,
    crossBranchLeakObserved' = crossBranchLeakObserved,
    linearDominanceViolated' = linearDominanceViolated,
    ringOobObserved' = ringOobObserved,
  }

  // Mutant 3: Same-depth sibling write/read data race
  action mutantSameDepthRace = all {
    nodeCount' = nodeCount,
    activeDepth' = activeDepth,
    extraSsmBranchClones' = extraSsmBranchClones,
    causalityViolated' = causalityViolated,
    depthRaceObserved' = true,
    crossBranchLeakObserved' = crossBranchLeakObserved,
    linearDominanceViolated' = linearDominanceViolated,
    ringOobObserved' = ringOobObserved,
  }

  // Mutant 4: Cross-branch attention mask leak between sibling branches
  action mutantCrossBranchLeak = all {
    nodeCount' = nodeCount,
    activeDepth' = activeDepth,
    extraSsmBranchClones' = extraSsmBranchClones,
    causalityViolated' = causalityViolated,
    depthRaceObserved' = depthRaceObserved,
    crossBranchLeakObserved' = true,
    linearDominanceViolated' = linearDominanceViolated,
    ringOobObserved' = ringOobObserved,
  }

  // Mutant 5: Winning ring slot exceeds MAX_NODES (OOB ring write/commit)
  action mutantRingSlotOob = all {
    nodeCount' = MAX_NODES + 1,
    activeDepth' = activeDepth,
    extraSsmBranchClones' = extraSsmBranchClones,
    causalityViolated' = causalityViolated,
    depthRaceObserved' = depthRaceObserved,
    crossBranchLeakObserved' = crossBranchLeakObserved,
    linearDominanceViolated' = linearDominanceViolated,
    ringOobObserved' = true,
  }

  run mutantSsmBranchCloneTest =
    init.then(actorAppendTreeNode(0, 0)).then(mutantSsmBranchClone).expect(not(invAll))

  run mutantForwardParentCycleTest =
    init.then(mutantForwardParentCycle).expect(not(invAll))

  run mutantSameDepthRaceTest =
    init.then(actorAppendTreeNode(0, 0)).then(mutantSameDepthRace).expect(not(invAll))

  run mutantCrossBranchLeakTest =
    init.then(actorAppendTreeNode(0, 0)).then(mutantCrossBranchLeak).expect(not(invAll))

  run mutantRingSlotOobTest =
    init.then(mutantRingSlotOob).expect(not(invAll))
}
