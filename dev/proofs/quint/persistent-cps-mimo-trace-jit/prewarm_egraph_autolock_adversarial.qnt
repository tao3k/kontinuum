// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Team Adversarial Negative Mutants `[NEG 27..30]` for Prewarm E-Graph
// Top-3 PSO Auto-Locking. Every mutant MUST be caught by `invAll`.

module prewarm_egraph_autolock_adversarial {
  import prewarm_egraph_autolock.* from "./prewarm_egraph_autolock"

  // [NEG 27]: Fast candidate with 1-ULP drift mistakenly locked
  action bugLockOneUlpCandidate = all {
    prewarmActive,
    testedCount' = testedCount + 1,
    elapsedMs' = elapsedMs + 400,
    locked' = true,
    lockedKRes' = 3,
    lockedUs' = 900,
    lockedZeroUlp' = false,
    rewriterInstalled' = true,
    weightDigest' = weightDigest,
    initWeightDigest' = initWeightDigest,
    progPos' = progPos,
    initProgPos' = initProgPos,
    baseUs' = baseUs,
    prewarmActive' = prewarmActive
  }

  // [NEG 28]: Slower-than-baseline candidate mistakenly locked (regression)
  action bugLockSlowerCandidate = all {
    prewarmActive,
    testedCount' = testedCount + 1,
    elapsedMs' = elapsedMs + 400,
    locked' = true,
    lockedKRes' = 2,
    lockedUs' = 1950,
    lockedZeroUlp' = true,
    rewriterInstalled' = true,
    weightDigest' = weightDigest,
    initWeightDigest' = initWeightDigest,
    progPos' = progPos,
    initProgPos' = initProgPos,
    baseUs' = baseUs,
    prewarmActive' = prewarmActive
  }

  // [NEG 29]: Occupancy-overflow kRes (8 * 19 = 152 > 95) mistakenly locked
  action bugLockOccupancyOverflow = all {
    prewarmActive,
    testedCount' = testedCount + 1,
    elapsedMs' = elapsedMs + 400,
    locked' = true,
    lockedKRes' = 8,
    lockedUs' = 1050,
    lockedZeroUlp' = true,
    rewriterInstalled' = true,
    weightDigest' = weightDigest,
    initWeightDigest' = initWeightDigest,
    progPos' = progPos,
    initProgPos' = initProgPos,
    baseUs' = baseUs,
    prewarmActive' = prewarmActive
  }

  // [NEG 30]: Prewarm exits without restoring progPos (caller state leak)
  action bugLeakProgPosOnExit = all {
    prewarmActive,
    prewarmActive' = false,
    progPos' = initProgPos + 1,
    rewriterInstalled' = locked,
    weightDigest' = weightDigest,
    initWeightDigest' = initWeightDigest,
    initProgPos' = initProgPos,
    locked' = locked,
    lockedKRes' = lockedKRes,
    lockedUs' = lockedUs,
    lockedZeroUlp' = lockedZeroUlp,
    baseUs' = baseUs,
    testedCount' = testedCount,
    elapsedMs' = elapsedMs
  }

  run neg27OneUlpCaughtTest =
    init.then(beginPrewarm).then(bugLockOneUlpCandidate).expect(not(invAll))

  run neg28SlowerCandidateCaughtTest =
    init.then(beginPrewarm).then(bugLockSlowerCandidate).expect(not(invAll))

  run neg29OccupancyOverflowCaughtTest =
    init.then(beginPrewarm).then(bugLockOccupancyOverflow).expect(not(invAll))

  run neg30ProgPosLeakCaughtTest =
    init.then(beginPrewarm).then(bugLeakProgPosOnExit).expect(not(invAll))

  run positiveTop3AutoLockTest =
    init
      .then(beginPrewarm)
      .then(probeCandidate(2, 44, 16384, true, 1380, 420))
      .then(probeCandidate(3, 44, 16384, false, 900, 350))
      .then(probeCandidate(3, 44, 16384, true, 1210, 410))
      .then(finishPrewarm)
      .expect(and { invAll, locked, lockedKRes == 3, lockedUs == 1210, progPos == 42 })

  run positiveFailClosedWhenAllSlowerTest =
    init
      .then(beginPrewarm)
      .then(probeCandidate(2, 44, 16384, true, 1950, 420))
      .then(probeCandidate(3, 44, 16384, false, 900, 350))
      .then(finishPrewarm)
      .expect(and { invAll, not(locked), not(rewriterInstalled), progPos == 42 })
}
