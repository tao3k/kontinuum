// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded state-machine specification for strict one-shot AuthorizedEffectToken
// mediation (nonce fence, root linearity, revocation epoch, indeterminate fence)
// and multi-provider same-generation exchange join.

module strict_effect_mediation_exchange_join {
  var executionRoot: int
  var sequence: int
  var consumedNonces: Set[str]
  var liveRevocationEpoch: int
  var lastOutcome: str
  var lastCode: str
  var lastReplaySucceeded: bool
  var lastForkSucceeded: bool
  var lastStaleEpochSucceeded: bool
  var lastIndeterminateUnfenced: bool

  var lastJoinHasConflict: bool
  var lastJoinAllComplete: bool
  var lastJoinPublished: bool

  action init = all {
    executionRoot' = 1,
    sequence' = 0,
    consumedNonces' = Set(),
    liveRevocationEpoch' = 1,
    lastOutcome' = "init",
    lastCode' = "init",
    lastReplaySucceeded' = false,
    lastForkSucceeded' = false,
    lastStaleEpochSucceeded' = false,
    lastIndeterminateUnfenced' = false,
    lastJoinHasConflict' = false,
    lastJoinAllComplete' = false,
    lastJoinPublished' = false,
  }

  action mediateToken(nonce: str, expectedRoot: int, tokEpoch: int, hasObservation: bool): bool =
    val isFork = expectedRoot != executionRoot
    val isReplay = consumedNonces.contains(nonce)
    val isStale = tokEpoch != liveRevocationEpoch
    val ok = not(isFork) and not(isReplay) and not(isStale)
    all {
      executionRoot' = if (ok and hasObservation) executionRoot + 1 else executionRoot,
      sequence' = if (ok) sequence + 1 else sequence,
      consumedNonces' = if (ok) consumedNonces.union(Set(nonce)) else consumedNonces,
      liveRevocationEpoch' = liveRevocationEpoch,
      lastOutcome' = if (not(ok)) "rejected" else if (hasObservation) "committed" else "indeterminate",
      lastCode' = if (isFork) "execution-root-fork"
                  else if (isReplay) "token-reuse"
                  else if (isStale) "stale-revocation-epoch"
                  else if (hasObservation) "root-committed"
                  else "observation-unavailable",
      lastReplaySucceeded' = lastReplaySucceeded,
      lastForkSucceeded' = lastForkSucceeded,
      lastStaleEpochSucceeded' = lastStaleEpochSucceeded,
      lastIndeterminateUnfenced' = lastIndeterminateUnfenced,
      lastJoinHasConflict' = lastJoinHasConflict,
      lastJoinAllComplete' = lastJoinAllComplete,
      lastJoinPublished' = lastJoinPublished,
    }

  action bumpRevocationEpoch = all {
    liveRevocationEpoch' = liveRevocationEpoch + 1,
    executionRoot' = executionRoot,
    sequence' = sequence,
    consumedNonces' = consumedNonces,
    lastOutcome' = lastOutcome,
    lastCode' = lastCode,
    lastReplaySucceeded' = lastReplaySucceeded,
    lastForkSucceeded' = lastForkSucceeded,
    lastStaleEpochSucceeded' = lastStaleEpochSucceeded,
    lastIndeterminateUnfenced' = lastIndeterminateUnfenced,
    lastJoinHasConflict' = lastJoinHasConflict,
    lastJoinAllComplete' = lastJoinAllComplete,
    lastJoinPublished' = lastJoinPublished,
  }

  action joinProviders(conflict: bool, complete: bool): bool = all {
    lastJoinHasConflict' = conflict,
    lastJoinAllComplete' = complete,
    lastJoinPublished' = (not(conflict) and complete),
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

  action step = any {
    nondet n = oneOf(Set("n1", "n2", "n3"))
    nondet r = oneOf(Set(0, executionRoot))
    nondet ep = oneOf(Set(1, liveRevocationEpoch))
    nondet obs = oneOf(Set(true, false))
    mediateToken(n, r, ep, obs),
    bumpRevocationEpoch,
    nondet c = oneOf(Set(true, false))
    nondet comp = oneOf(Set(true, false))
    joinProviders(c, comp),
  }

  val invNoNonceReplay = not(lastReplaySucceeded)
  val invNoExecutionRootFork = not(lastForkSucceeded)
  val invNoStaleRevocationEpoch = not(lastStaleEpochSucceeded)
  val invIndeterminateFencesNonce = not(lastIndeterminateUnfenced)
  val invJoinRequiresCleanComplete =
    lastJoinPublished implies (not(lastJoinHasConflict) and lastJoinAllComplete)

  val invAll =
    invNoNonceReplay and
    invNoExecutionRootFork and
    invNoStaleRevocationEpoch and
    invIndeterminateFencesNonce and
    invJoinRequiresCleanComplete
}
