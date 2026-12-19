// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/Srfi226OneshotRedTeamSpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for SRFI-226 Lock-Free One-Shot.

module srfi226_lockfree_oneshot_fanout_adversarial {
  import srfi226_lockfree_oneshot_fanout.* from "./srfi226_lockfree_oneshot_fanout"

  action bugResurrectConsumedPromote: bool = all {
    (cellState == STATE_CONSUMED),
    cellState' = STATE_MULTISHOT,
    promoteOkCount' = (promoteOkCount + 1),
    consumedResurrectFault' = true,
    invokeWins' = invokeWins, promoteOnConsumedErr' = promoteOnConsumedErr, mutexAcquires' = mutexAcquires, pframeFrozen' = pframeFrozen, pframeEscapeKAlive' = pframeEscapeKAlive, capturedContRef' = capturedContRef,
    denvMatches' = denvMatches, reclaimedWhileAliasedFault' = reclaimedWhileAliasedFault, denvSkipFault' = denvSkipFault, clearedEscapeKOnFailFault' = clearedEscapeKOnFailFault,
  }

  action bugReclaimAliasedEscapeK: bool = all {
    capturedContRef,
    pframeEscapeKAlive,
    pframeEscapeKAlive' = false,
    reclaimedWhileAliasedFault' = true,
    cellState' = cellState, invokeWins' = invokeWins, promoteOkCount' = promoteOkCount, promoteOnConsumedErr' = promoteOnConsumedErr, mutexAcquires' = mutexAcquires, pframeFrozen' = pframeFrozen,
    capturedContRef' = capturedContRef, denvMatches' = denvMatches, denvSkipFault' = denvSkipFault, clearedEscapeKOnFailFault' = clearedEscapeKOnFailFault, consumedResurrectFault' = consumedResurrectFault,
  }

  action bugReclaimWithMismatchedDenv: bool = all {
    not(denvMatches),
    pframeEscapeKAlive,
    pframeEscapeKAlive' = false,
    denvSkipFault' = true,
    cellState' = cellState, invokeWins' = invokeWins, promoteOkCount' = promoteOkCount, promoteOnConsumedErr' = promoteOnConsumedErr, mutexAcquires' = mutexAcquires, pframeFrozen' = pframeFrozen,
    capturedContRef' = capturedContRef, denvMatches' = denvMatches, reclaimedWhileAliasedFault' = reclaimedWhileAliasedFault, clearedEscapeKOnFailFault' = clearedEscapeKOnFailFault, consumedResurrectFault' = consumedResurrectFault,
  }

  run raceDoubleInvokeRefusedTest =
    init
      .then(invokeOneShot(0))
      .then(invokeOneShot(1))
      .then(invokeOneShot(2))
      .expect(and {
    allInvariants,
    (cellState == STATE_CONSUMED),
    (invokeWins == 1),
    (mutexAcquires == 0)
  })

  run promoteAfterConsumeRejectedTest =
    init
      .then(invokeOneShot(0))
      .then(promoteOneShot(1))
      .expect(and {
    allInvariants,
    (cellState == STATE_CONSUMED),
    (promoteOkCount == 0),
    (promoteOnConsumedErr == 1)
  })

  run promoteThenMultiInvokeFreezesReclaimTest =
    init
      .then(promoteOneShot(0))
      .then(invokeOneShot(1))
      .then(invokeOneShot(2))
      .then(mcReturn1Safe(0, true))
      .expect(and {
    allInvariants,
    (cellState == STATE_MULTISHOT),
    (invokeWins == 2),
    pframeFrozen,
    pframeEscapeKAlive
  })

  run delimitedCaptureBlocksReclaimTest =
    init
      .then(captureDelimitedSafe(0))
      .then(mcReturn1Safe(1, true))
      .expect(and {
    allInvariants,
    capturedContRef,
    pframeFrozen,
    pframeEscapeKAlive
  })

  run denvMismatchAndSatbFallbackReclaimTest =
    init
      .then(toggleDenv(0))
      .then(mcReturn1Safe(1, true))
      .expect(and {
    allInvariants,
    pframeEscapeKAlive
  })
      .then(toggleDenv(0))
      .then(mcReturn1Safe(1, false))
      .expect(and {
    allInvariants,
    pframeEscapeKAlive
  })
      .then(mcReturn1Safe(2, true))
      .expect(and {
    allInvariants,
    not(pframeEscapeKAlive)
  })

  run negResurrectConsumedCaughtTest =
    init
      .then(invokeOneShot(0))
      .then(bugResurrectConsumedPromote)
      .expect(not(allInvariants))

  run negReclaimAliasedCaughtTest =
    init
      .then(captureDelimitedSafe(0))
      .then(bugReclaimAliasedEscapeK)
      .expect(not(allInvariants))

  run negReclaimMismatchedDenvCaughtTest =
    init
      .then(toggleDenv(0))
      .then(bugReclaimWithMismatchedDenv)
      .expect(not(allInvariants))
}
