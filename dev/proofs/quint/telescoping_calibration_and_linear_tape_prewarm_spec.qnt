// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine specification for:
//   1. Monotone Telescoping Stochastic-Dominance Calibration (`telescopingCalibratedElMilli`)
//   2. Linear-Plan & Shortlist Tape Prewarm Closure + Zero Telemetry Pollution

module telescoping_calibration_and_linear_tape_prewarm_spec {

  pure val CAL_Q16_MIN : int = 65536
  pure val CAL_B2_MAX  : int = 95027
  pure val CAL_FR_MAX  : int = 88474
  pure val P1_FLOOR    : int = 300

  pure def clampInt(x: int, lo: int, hi: int): int =
    if (x < lo) lo else if (x > hi) hi else x

  pure def effCalB2(p1: int, calB2: int): int =
    if (p1 < P1_FLOOR) CAL_Q16_MIN else clampInt(calB2, CAL_Q16_MIN, CAL_B2_MAX)

  pure def effCalFr(p1: int, calFr: int): int =
    if (p1 < P1_FLOOR) CAL_Q16_MIN else clampInt(calFr, CAL_Q16_MIN, CAL_FR_MAX)

  pure def legacyEl(rawElK: int, p1: int, k: int, calB2: int, calFr: int): int =
    if (k <= 1) 1000
    else
      val rel = clampInt(rawElK, 1000, k * 1000)
      val cq = if (k >= 3) effCalFr(p1, calFr) else effCalB2(p1, calB2)
      val sc = 1000 + ((rel - 1000) * cq) / CAL_Q16_MIN
      if (sc > k * 1000) k * 1000 else sc

  pure def telescopingEl(rawEl2: int, rawElK: int, p1: int, k: int, calB2: int, calFr: int): int =
    if (k <= 1) 1000
    else
      val el2 = clampInt(rawEl2, 1000, 2000)
      val elK = clampInt(rawElK, el2, k * 1000)
      val d1 = el2 - 1000
      val dTail = elK - el2
      val cB2 = effCalB2(p1, calB2)
      val cFr = effCalFr(p1, calFr)
      val sc = 1000 + (d1 * cB2) / CAL_Q16_MIN + (dTail * cFr) / CAL_Q16_MIN
      if (sc > k * 1000) k * 1000 else sc

  pure def linearPrewarmAdmissible(bw: int): bool =
    bw >= 1 and bw <= 8

  pure def shortlistWidthAdmissible(bw: int): bool =
    bw >= 2 and bw <= 8

  pure def kvPosBucket(pos: int): int =
    if (pos < 256) 0 else if (pos < 1024) 256 else 1088

  // State variables
  var p1Milli: int
  var rawEl2: int
  var rawElK1: int
  var rawElK2: int
  var k1: int
  var k2: int
  var calB2: int
  var calFr: int
  var warmedBase: Set[(int, int, bool)]        // (bw, posBucket, linPlan)
  var warmedShortlist: Set[(int, int, bool)]   // (bw, posBucket, linPlan)
  var warmComplete: bool
  var liveMisses: int
  var savedBeforeShortlistWarm: int
  var shortlistWarmRan: bool

  action init = all {
    p1Milli' = 700,
    rawEl2' = 1700,
    rawElK1' = 1700,
    rawElK2' = 1850,
    k1' = 2,
    k2' = 3,
    calB2' = 88474,
    calFr' = 66640,
    warmedBase' = Set(),
    warmedShortlist' = Set(),
    warmComplete' = false,
    liveMisses' = 0,
    savedBeforeShortlistWarm' = 0,
    shortlistWarmRan' = false,
  }

  // SilenceWarm tape and shortlist prewarm closure (unyielded full closure with telemetry save/restore)
  action runFullSilenceWarm = {
    val baseSet =
      tuples(Set(1, 2, 3, 4, 5, 6, 7, 8), Set(0, 256, 1088), Set(false, true))
        .filter(t => t._3 == false or linearPrewarmAdmissible(t._1))
    val slSet =
      tuples(Set(2, 3, 4, 5, 6, 7, 8), Set(0, 256, 1088), Set(false, true))
        .filter(t => shortlistWidthAdmissible(t._1))
    all {
      not(warmComplete),
      warmedBase' = baseSet,
      warmedShortlist' = slSet,
      warmComplete' = true,
      savedBeforeShortlistWarm' = liveMisses,
      shortlistWarmRan' = true,
      // Save/restore guarantees zero pollution from CPU-only shortlist prewarm
      liveMisses' = liveMisses,
      p1Milli' = p1Milli,
      rawEl2' = rawEl2,
      rawElK1' = rawElK1,
      rawElK2' = rawElK2,
      k1' = k1,
      k2' = k2,
      calB2' = calB2,
      calFr' = calFr,
    }
  }

  // Sample arbitrary monotone decode wave parameters
  action sampleCalibrationWave = {
    nondet p1 = oneOf(Set(150, 299, 300, 550, 700, 880, 960))
    nondet r2 = oneOf(Set(1000, 1300, 1550, 1700, 1920, 2000))
    nondet w1 = oneOf(Set(2, 3, 4, 5, 6, 7, 8))
    nondet w2 = oneOf(Set(2, 3, 4, 5, 6, 7, 8, 12, 16))
    nondet d1 = oneOf(Set(0, 150, 450, 900, 2000))
    nondet d2 = oneOf(Set(0, 100, 350, 800, 1500))
    nondet cb2 = oneOf(Set(65536, 75366, 85000, 95027))
    nondet cfr = oneOf(Set(65536, 66640, 78643, 88474))
    val ka = if (w1 <= w2) w1 else w2
    val kb = if (w1 <= w2) w2 else w1
    val rk1 = clampInt(r2 + d1, r2, ka * 1000)
    val rk2 = clampInt(rk1 + d2, rk1, kb * 1000)
    all {
      p1Milli' = p1,
      rawEl2' = r2,
      k1' = ka,
      k2' = kb,
      rawElK1' = rk1,
      rawElK2' = rk2,
      calB2' = cb2,
      calFr' = cfr,
      warmedBase' = warmedBase,
      warmedShortlist' = warmedShortlist,
      warmComplete' = warmComplete,
      liveMisses' = liveMisses,
      savedBeforeShortlistWarm' = savedBeforeShortlistWarm,
      shortlistWarmRan' = shortlistWarmRan,
    }
  }

  // Live decode/verify wave lookup after SilenceWarm completes
  action runLiveVerifyWave = {
    nondet bw = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8))
    nondet pos = oneOf(Set(0, 32, 64, 256, 381, 1024, 1088, 1800))
    nondet linPlan = oneOf(Set(false, true))
    nondet useSl = oneOf(Set(false, true))
    val pb = kvPosBucket(pos)
    val effSl = useSl and bw >= 2
    val key = (bw, pb, linPlan)
    val hit =
      if (effSl) warmedShortlist.contains(key)
      else warmedBase.contains(key)
    all {
      warmComplete,
      liveMisses' = if (hit) liveMisses else liveMisses + 1,
      p1Milli' = p1Milli,
      rawEl2' = rawEl2,
      rawElK1' = rawElK1,
      rawElK2' = rawElK2,
      k1' = k1,
      k2' = k2,
      calB2' = calB2,
      calFr' = calFr,
      warmedBase' = warmedBase,
      warmedShortlist' = warmedShortlist,
      warmComplete' = warmComplete,
      savedBeforeShortlistWarm' = savedBeforeShortlistWarm,
      shortlistWarmRan' = shortlistWarmRan,
    }
  }

  action step = any {
    runFullSilenceWarm,
    sampleCalibrationWave,
    runLiveVerifyWave,
  }

  val invStochasticDominance : bool =
    telescopingEl(rawEl2, rawElK1, p1Milli, k1, calB2, calFr) <=
    telescopingEl(rawEl2, rawElK2, p1Milli, k2, calB2, calFr)

  val invB2ExactIdentity : bool =
    telescopingEl(rawEl2, rawEl2, p1Milli, 2, calB2, calFr) ==
    legacyEl(rawEl2, p1Milli, 2, calB2, calFr)

  val invBoundsAndLowP1FailClosed : bool =
    val v1 = telescopingEl(rawEl2, rawElK1, p1Milli, k1, calB2, calFr)
    val v2 = telescopingEl(rawEl2, rawElK2, p1Milli, k2, calB2, calFr)
    v1 >= 1000 and v1 <= k1 * 1000 and
    v2 >= 1000 and v2 <= k2 * 1000 and
    (p1Milli < P1_FLOOR implies (v1 == rawElK1 and v2 == rawElK2))

  val invZeroColdMissAfterFullWarm : bool =
    warmComplete implies liveMisses == 0

  val invPrewarmZeroTelemetryPollution : bool =
    shortlistWarmRan implies savedBeforeShortlistWarm == 0

  val invAll : bool =
    invStochasticDominance and
    invB2ExactIdentity and
    invBoundsAndLowP1FailClosed and
    invZeroColdMissAfterFullWarm and
    invPrewarmZeroTelemetryPollution
}
