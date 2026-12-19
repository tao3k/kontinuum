// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module compiler_ascent_scheduler_types_safety_spec {
  var relArity: int
  var statusCode: int
  var planMask: int
  var waveMask: int
  var benchTicks: int
  var unsafeObserved: bool

  action init = all {
    relArity' = 2,
    statusCode' = 0,
    planMask' = 63,
    waveMask' = 31,
    benchTicks' = 10,
    unsafeObserved' = false,
  }

  action stepValid(ar: int, sc: int, pm: int, wm: int, tk: int): bool = all {
    relArity' = ar,
    statusCode' = sc,
    planMask' = pm,
    waveMask' = wm,
    benchTicks' = tk,
    unsafeObserved' = if (ar < 1 or ar > 2 or sc < 0 or sc > 2 or pm != 63 or wm != 31 or tk <= 0) true else unsafeObserved,
  }

  action step = any {
    stepValid(1, 0, 63, 31, 12),
    stepValid(2, 1, 63, 31, 40),
    stepValid(2, 2, 63, 31, 1),
  }

  val invArity = relArity >= 1 and relArity <= 2
  val invStatus = statusCode >= 0 and statusCode <= 2
  val invMasks = planMask == 63 and waveMask == 31
  val invTicks = benchTicks >= 1
  val invAll = invArity and invStatus and invMasks and invTicks and not(unsafeObserved)
}
