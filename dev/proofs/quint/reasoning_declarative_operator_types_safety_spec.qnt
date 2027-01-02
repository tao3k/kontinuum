// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module reasoning_declarative_operator_types_safety_spec {
  var minDelta: int
  var maxDelta: int
  var violationCount: int
  var verdictValid: bool
  var rejectedTokens: int
  var unsafeObserved: bool

  action init: bool = all {
    minDelta' = 0,
    maxDelta' = 10,
    violationCount' = 0,
    verdictValid' = true,
    rejectedTokens' = 0,
    unsafeObserved' = false,
  }

  action stepValid(lo: int, hi: int, vc: int, rej: int): bool = all {
    lo <= hi,
    vc >= 0,
    rej >= 0,
    minDelta' = lo,
    maxDelta' = hi,
    violationCount' = vc,
    verdictValid' = (vc == 0),
    rejectedTokens' = rej,
    unsafeObserved' = if (lo > hi or vc < 0 or rej < 0) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(-5, 5, 0, 0),
    stepValid(0, 100, 0, 2),
    stepValid(-10, 0, 2, 1),
  }

  val invAll: bool =
    minDelta <= maxDelta and
    violationCount >= 0 and
    rejectedTokens >= 0 and
    (verdictValid == (violationCount == 0)) and
    not(unsafeObserved)
}
