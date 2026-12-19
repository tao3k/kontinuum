// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/crystallize.ss`:
// Pareto-optimal tile operator crystallization, transform-step finiteness &
// clamp ordering, unique prototype deduplication, positive calibration factors,
// and admitted-report gating.

module tile_crucible_crystallize_evidence_and_verdict_safety_spec {
  var admitted: bool
  var winnerCount: int
  var uniqueOpCount: int
  var clampLo: int
  var clampHi: int
  var calFactorMilli: int
  var unsafeObserved: bool

  action init = all {
    admitted' = true,
    winnerCount' = 1,
    uniqueOpCount' = 1,
    clampLo' = -6,
    clampHi' = 6,
    calFactorMilli' = 1000,
    unsafeObserved' = false,
  }

  action crystallizeWinner(reusesOp: bool, nextLo: int, nextHi: int, nextCal: int): bool = all {
    admitted,
    winnerCount < 8,
    nextLo <= nextHi,
    nextCal > 0,
    nextCal <= 4000,
    val nextWin = winnerCount + 1
    val nextUniq = if (reusesOp) uniqueOpCount else uniqueOpCount + 1
    all {
      admitted' = admitted,
      winnerCount' = nextWin,
      uniqueOpCount' = nextUniq,
      clampLo' = nextLo,
      clampHi' = nextHi,
      calFactorMilli' = nextCal,
      unsafeObserved' = if (nextUniq > nextWin or nextLo > nextHi or nextCal <= 0) true else unsafeObserved,
    }
  }

  action step = {
    nondet reusesOp = oneOf(Set(false, true))
    nondet nextLo = oneOf(Set(-10, -4, 0, 2))
    nondet nextHi = oneOf(Set(0, 4, 8, 16))
    nondet nextCal = oneOf(Set(500, 1000, 1250, 2000))
    crystallizeWinner(reusesOp, nextLo, nextHi, nextCal)
  }

  val invAdmitted = admitted
  val invUniqueLeWinners = uniqueOpCount >= 1 and uniqueOpCount <= winnerCount
  val invClampOrdered = clampLo <= clampHi
  val invCalibrationPos = calFactorMilli > 0 and calFactorMilli <= 4000
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invAdmitted and invUniqueLeWinners and invClampOrdered and invCalibrationPos and invNoUnsafe
}
