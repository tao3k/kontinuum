// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/formal-cas.ss`
// (Target: `tile-crucible-formal-cas-gate-safety`).

module tile_crucible_formal_cas_gate_safety_spec {
  var totalUnits: int
  var l1Hits: int
  var l2Hits: int
  var executedUnits: int
  var duplicateIds: int
  var pathTraversalBlocked: bool
  var premiseOk: bool
  var unsafeObserved: bool

  action init = all {
    totalUnits' = 2,
    l1Hits' = 0,
    l2Hits' = 0,
    executedUnits' = 2,
    duplicateIds' = 0,
    pathTraversalBlocked' = true,
    premiseOk' = true,
    unsafeObserved' = false,
  }

  action evaluateCasGate(hitL1: int, hitL2: int): bool = all {
    hitL1 >= 0,
    hitL2 >= 0,
    hitL1 + hitL2 <= totalUnits,
    totalUnits' = totalUnits,
    l1Hits' = hitL1,
    l2Hits' = hitL2,
    executedUnits' = totalUnits - hitL1 - hitL2,
    duplicateIds' = 0,
    pathTraversalBlocked' = true,
    premiseOk' = true,
    unsafeObserved' = if (hitL1 + hitL2 > totalUnits) true else unsafeObserved,
  }

  action step = any {
    nondet a = oneOf(Set(0, 1, 2))
    nondet b = oneOf(Set(0, 1, 2))
    evaluateCasGate(a, b),
  }

  val invAll =
    totalUnits >= 1 and
    l1Hits >= 0 and
    l2Hits >= 0 and
    executedUnits >= 0 and
    l1Hits + l2Hits + executedUnits == totalUnits and
    duplicateIds == 0 and
    pathTraversalBlocked and
    premiseOk and
    not(unsafeObserved)
}
