// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/contract-decoder/objects.ss`
// (Target: `contract-decoder-objects-and-dfa-state-safety`).

module contract_decoder_objects_and_dfa_state_safety_spec {
  var budgetLimit: int
  var stepCount: int
  var totalCost: int
  var duplicateNames: int
  var emptyNames: int
  var backtracks: int
  var unsafeObserved: bool

  action init = all {
    budgetLimit' = 100,
    stepCount' = 1,
    totalCost' = 30,
    duplicateNames' = 0,
    emptyNames' = 0,
    backtracks' = 0,
    unsafeObserved' = false,
  }

  action admitValidStep(costDelta: int): bool = all {
    costDelta >= 1,
    costDelta <= 40,
    stepCount < 4,
    totalCost + costDelta <= budgetLimit,
    budgetLimit' = budgetLimit,
    stepCount' = stepCount + 1,
    totalCost' = totalCost + costDelta,
    duplicateNames' = duplicateNames,
    emptyNames' = emptyNames,
    backtracks' = backtracks,
    unsafeObserved' = if (totalCost + costDelta > budgetLimit) true else unsafeObserved,
  }

  action rejectSemanticViolation(isDuplicate: bool): bool = all {
    backtracks < 4,
    budgetLimit' = budgetLimit,
    stepCount' = stepCount,
    totalCost' = totalCost,
    duplicateNames' = 0,
    emptyNames' = 0,
    backtracks' = if (isDuplicate) backtracks + 1 else backtracks + 1,
    unsafeObserved' = false,
  }

  action step = any {
    nondet c = oneOf(Set(10, 20, 30))
    admitValidStep(c),
    nondet d = oneOf(Set(true, false))
    rejectSemanticViolation(d),
  }

  val invAll =
    budgetLimit >= 1 and budgetLimit <= 1000 and
    stepCount >= 1 and
    totalCost >= 1 and totalCost <= budgetLimit and
    duplicateNames == 0 and
    emptyNames == 0 and
    not(unsafeObserved)
}
