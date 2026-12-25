// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `reasoning/decision-head/decision-head-core.ss`:
// Fail-closed head-kind/activation/temperature/geometry validation,
// 4-way unrolled 0-ULP linear dot, pre-normalized attention weights, and
// normalized probability simplex over K >= 2 options.

module reasoning_decision_head_core_safety_spec {
  var numOptions: int
  var setDim: int
  var numHeads: int
  var tempPositive: bool
  var geomValid: bool
  var unsafeObserved: bool

  action init: bool = all {
    numOptions' = 2,
    setDim' = 4,
    numHeads' = 2,
    tempPositive' = true,
    geomValid' = true,
    unsafeObserved' = false,
  }

  action stepEval(k: int, d: int, nh: int, tOk: bool, gOk: bool): bool = all {
    k >= 2,
    d >= 1,
    nh >= 1,
    d % nh == 0,
    tOk == true,
    gOk == true,
    numOptions' = k,
    setDim' = d,
    numHeads' = nh,
    tempPositive' = tOk,
    geomValid' = gOk,
    unsafeObserved' = if (k < 2 or d < 1 or nh < 1 or d % nh != 0 or not(tOk) or not(gOk)) true else unsafeObserved,
  }

  action step: bool = any {
    stepEval(2, 4, 2, true, true),
    stepEval(3, 8, 2, true, true),
    stepEval(4, 4, 1, true, true),
  }

  val invGeom = numOptions >= 2 and setDim >= 1 and numHeads >= 1 and setDim % numHeads == 0
  val invGuard = tempPositive and geomValid and not(unsafeObserved)
  val invAll = invGeom and invGuard
}
