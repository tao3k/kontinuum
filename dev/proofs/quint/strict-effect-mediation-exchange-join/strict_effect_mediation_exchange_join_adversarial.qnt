// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for strict_effect_mediation_exchange_join:
// each mutant intentionally violates one invariant and asserts detection.

module strict_effect_mediation_exchange_join_adversarial {
  import strict_effect_mediation_exchange_join.* from "./strict_effect_mediation_exchange_join"

  action mutantAllowNonceReplay = all {
    lastReplaySucceeded' = true,
    executionRoot' = executionRoot,
    sequence' = sequence,
    consumedNonces' = consumedNonces,
    liveRevocationEpoch' = liveRevocationEpoch,
    lastOutcome' = "committed",
    lastCode' = "root-committed",
    lastForkSucceeded' = lastForkSucceeded,
    lastStaleEpochSucceeded' = lastStaleEpochSucceeded,
    lastIndeterminateUnfenced' = lastIndeterminateUnfenced,
    lastJoinHasConflict' = lastJoinHasConflict,
    lastJoinAllComplete' = lastJoinAllComplete,
    lastJoinPublished' = lastJoinPublished,
  }

  action mutantAllowExecutionRootFork = all {
    lastForkSucceeded' = true,
    executionRoot' = executionRoot,
    sequence' = sequence,
    consumedNonces' = consumedNonces,
    liveRevocationEpoch' = liveRevocationEpoch,
    lastOutcome' = "committed",
    lastCode' = "root-committed",
    lastReplaySucceeded' = lastReplaySucceeded,
    lastStaleEpochSucceeded' = lastStaleEpochSucceeded,
    lastIndeterminateUnfenced' = lastIndeterminateUnfenced,
    lastJoinHasConflict' = lastJoinHasConflict,
    lastJoinAllComplete' = lastJoinAllComplete,
    lastJoinPublished' = lastJoinPublished,
  }

  action mutantAllowStaleRevocationEpoch = all {
    lastStaleEpochSucceeded' = true,
    executionRoot' = executionRoot,
    sequence' = sequence,
    consumedNonces' = consumedNonces,
    liveRevocationEpoch' = liveRevocationEpoch,
    lastOutcome' = "committed",
    lastCode' = "root-committed",
    lastReplaySucceeded' = lastReplaySucceeded,
    lastForkSucceeded' = lastForkSucceeded,
    lastIndeterminateUnfenced' = lastIndeterminateUnfenced,
    lastJoinHasConflict' = lastJoinHasConflict,
    lastJoinAllComplete' = lastJoinAllComplete,
    lastJoinPublished' = lastJoinPublished,
  }

  action mutantIndeterminateDropsNonceFence = all {
    lastIndeterminateUnfenced' = true,
    executionRoot' = executionRoot,
    sequence' = sequence,
    consumedNonces' = consumedNonces,
    liveRevocationEpoch' = liveRevocationEpoch,
    lastOutcome' = "indeterminate",
    lastCode' = "observation-unavailable",
    lastReplaySucceeded' = lastReplaySucceeded,
    lastForkSucceeded' = lastForkSucceeded,
    lastStaleEpochSucceeded' = lastStaleEpochSucceeded,
    lastJoinHasConflict' = lastJoinHasConflict,
    lastJoinAllComplete' = lastJoinAllComplete,
    lastJoinPublished' = lastJoinPublished,
  }

  action mutantPublishConflictingProviderRetry = all {
    lastJoinHasConflict' = true,
    lastJoinAllComplete' = true,
    lastJoinPublished' = true,
    executionRoot' = executionRoot,
    sequence' = sequence,
    consumedNonces' = consumedNonces,
    liveRevocationEpoch' = liveRevocationEpoch,
    lastOutcome' = lastOutcome,
    lastCode' = lastCode,
    lastReplaySucceeded' = lastReplaySucceeded,
    lastForkSucceeded' = lastForkSucceeded,
    lastStaleEpochSucceeded' = lastStaleEpochSucceeded,
    lastIndeterminateUnfenced' = lastIndeterminateUnfenced,
  }

  run testMutant1Caught = init.then(mutantAllowNonceReplay).expect(not(invNoNonceReplay))
  run testMutant2Caught = init.then(mutantAllowExecutionRootFork).expect(not(invNoExecutionRootFork))
  run testMutant3Caught = init.then(mutantAllowStaleRevocationEpoch).expect(not(invNoStaleRevocationEpoch))
  run testMutant4Caught = init.then(mutantIndeterminateDropsNonceFence).expect(not(invIndeterminateFencesNonce))
  run testMutant5Caught = init.then(mutantPublishConflictingProviderRetry).expect(not(invJoinRequiresCleanComplete))
}
