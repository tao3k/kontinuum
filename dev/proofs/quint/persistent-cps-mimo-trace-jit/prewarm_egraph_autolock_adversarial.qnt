// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/PrewarmEgraphAutoLockSpec.lean`.
// Red-Team Adversarial Tests for Prewarm E-Graph Top-3 PSO Auto-Locking.

module prewarm_egraph_autolock_adversarial {
  import prewarm_egraph_autolock.* from "./prewarm_egraph_autolock"

  action bugLockOneUlpCandidate: bool = all {
    prewarmActive,
    testedCount' = (testedCount + 1),
    elapsedMs' = (elapsedMs + 400),
    locked' = true,
    lockedKRes' = 3,
    lockedUs' = 900,
    lockedZeroUlp' = false,
    rewriterInstalled' = true,
    weightDigest' = weightDigest, initWeightDigest' = initWeightDigest, progPos' = progPos, initProgPos' = initProgPos, baseUs' = baseUs, prewarmActive' = prewarmActive,
  }

  action bugLockSlowerCandidate: bool = all {
    prewarmActive,
    testedCount' = (testedCount + 1),
    elapsedMs' = (elapsedMs + 400),
    locked' = true,
    lockedKRes' = 2,
    lockedUs' = 1950,
    lockedZeroUlp' = true,
    rewriterInstalled' = true,
    weightDigest' = weightDigest, initWeightDigest' = initWeightDigest, progPos' = progPos, initProgPos' = initProgPos, baseUs' = baseUs, prewarmActive' = prewarmActive,
  }

  action bugLockOccupancyOverflow: bool = all {
    prewarmActive,
    testedCount' = (testedCount + 1),
    elapsedMs' = (elapsedMs + 400),
    locked' = true,
    lockedKRes' = 8,
    lockedUs' = 1050,
    lockedZeroUlp' = true,
    rewriterInstalled' = true,
    weightDigest' = weightDigest, initWeightDigest' = initWeightDigest, progPos' = progPos, initProgPos' = initProgPos, baseUs' = baseUs, prewarmActive' = prewarmActive,
  }

  action bugLeakProgPosOnExit: bool = all {
    prewarmActive,
    prewarmActive' = false,
    progPos' = (initProgPos + 1),
    rewriterInstalled' = locked,
    weightDigest' = weightDigest, initWeightDigest' = initWeightDigest, initProgPos' = initProgPos, locked' = locked, lockedKRes' = lockedKRes, lockedUs' = lockedUs,
    lockedZeroUlp' = lockedZeroUlp, baseUs' = baseUs, testedCount' = testedCount, elapsedMs' = elapsedMs,
  }

  run neg27OneUlpCaughtTest =
    init
      .then(beginPrewarm)
      .then(bugLockOneUlpCandidate)
      .expect(not(invAll))

  run neg28SlowerCandidateCaughtTest =
    init
      .then(beginPrewarm)
      .then(bugLockSlowerCandidate)
      .expect(not(invAll))

  run neg29OccupancyOverflowCaughtTest =
    init
      .then(beginPrewarm)
      .then(bugLockOccupancyOverflow)
      .expect(not(invAll))

  run neg30ProgPosLeakCaughtTest =
    init
      .then(beginPrewarm)
      .then(bugLeakProgPosOnExit)
      .expect(not(invAll))

  run positiveTop3AutoLockTest =
    init
      .then(beginPrewarm)
      .then(probeCandidate(2, 44, 16384, true, 1380, 420))
      .then(probeCandidate(3, 44, 16384, false, 900, 350))
      .then(probeCandidate(3, 44, 16384, true, 1210, 410))
      .then(finishPrewarm)
      .expect(and {
    invAll,
    locked,
    (lockedKRes == 3),
    (lockedUs == 1210),
    (progPos == 42)
  })

  run positiveFailClosedWhenAllSlowerTest =
    init
      .then(beginPrewarm)
      .then(probeCandidate(2, 44, 16384, true, 1950, 420))
      .then(probeCandidate(3, 44, 16384, false, 900, 350))
      .then(finishPrewarm)
      .expect(and {
    invAll,
    not(locked),
    not(rewriterInstalled),
    (progPos == 42)
  })
}
