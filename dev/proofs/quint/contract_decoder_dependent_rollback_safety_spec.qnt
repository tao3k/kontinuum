// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/contract-decoder/funcs.ss`
// (Target: `contract-decoder-dependent-rollback-safety`).

module contract_decoder_dependent_rollback_safety_spec {
  var selectCols: int
  var maxLimit: int
  var queryLimit: int
  var invoiceItems: int
  var stmtKindValid: bool
  var rollbacks: int
  var liveBlocks: int
  var unsafeObserved: bool

  action init = all {
    selectCols' = 2,
    maxLimit' = 100,
    queryLimit' = 50,
    invoiceItems' = 2,
    stmtKindValid' = true,
    rollbacks' = 0,
    liveBlocks' = 0,
    unsafeObserved' = false,
  }

  action admitDependentClause(nextCols: int, nextLimit: int): bool = all {
    nextCols >= 1,
    nextCols <= 4,
    nextLimit >= 1,
    nextLimit <= maxLimit,
    selectCols' = nextCols,
    maxLimit' = maxLimit,
    queryLimit' = nextLimit,
    invoiceItems' = invoiceItems,
    stmtKindValid' = true,
    rollbacks' = rollbacks,
    liveBlocks' = 0,
    unsafeObserved' = if (nextCols <= 0 or nextLimit > maxLimit) true else unsafeObserved,
  }

  action rollbackRejectedClause(nextItems: int): bool = all {
    nextItems >= 1,
    nextItems <= 4,
    rollbacks < 4,
    selectCols' = selectCols,
    maxLimit' = maxLimit,
    queryLimit' = queryLimit,
    invoiceItems' = nextItems,
    stmtKindValid' = true,
    rollbacks' = rollbacks + 1,
    liveBlocks' = 0,
    unsafeObserved' = false,
  }

  action step = any {
    nondet c = oneOf(Set(1, 2, 3))
    nondet l = oneOf(Set(10, 50, 100))
    admitDependentClause(c, l),
    nondet n = oneOf(Set(1, 2, 3))
    rollbackRejectedClause(n),
  }

  val invAll =
    selectCols >= 1 and
    maxLimit >= 1 and
    queryLimit >= 1 and queryLimit <= maxLimit and
    invoiceItems >= 1 and
    stmtKindValid and
    liveBlocks == 0 and
    not(unsafeObserved)
}
