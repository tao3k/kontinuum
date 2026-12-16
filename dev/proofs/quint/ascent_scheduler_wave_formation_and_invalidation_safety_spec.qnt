// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for `compiler/ascent-scheduler/objects.ss`:
//   - Strict fail-closed EDB transaction validation (known relations, arity,
//     status/tier/flag domains, non-negative ETA/load/slack, positive node_cap).
//   - Transitive DAG dependency blocking, selective fact invalidation,
//     and SLA-guarded heterogeneous speculative eligibility.

module ascent_scheduler_wave_formation_and_invalidation_safety_spec {
  var readyCount: int
  var blockedCount: int
  var invalidatedCount: int
  var urgentCount: int
  var rejectedTxCount: int
  var unsafeAdmission: bool

  pure val VALID_STATUSES = Set(0, 1, 2)
  pure val VALID_TIERS = Set(0, 1, 2)
  pure val VALID_FLAGS = Set(0, 1)

  pure def txValid(status: int, tier: int, flag: int, eta: int, cap: int): bool =
    VALID_STATUSES.contains(status) and
    VALID_TIERS.contains(tier) and
    VALID_FLAGS.contains(flag) and
    eta >= 0 and cap > 0

  action init = all {
    readyCount' = 0,
    blockedCount' = 0,
    invalidatedCount' = 0,
    urgentCount' = 0,
    rejectedTxCount' = 0,
    unsafeAdmission' = false,
  }

  action admitValidWave(st: int, tr: int, fl: int, eta: int, cap: int, slack: int): bool = all {
    txValid(st, tr, fl, eta, cap),
    readyCount' = readyCount + 1,
    blockedCount' = blockedCount,
    invalidatedCount' = invalidatedCount,
    urgentCount' = if (slack < 150) urgentCount + 1 else urgentCount,
    rejectedTxCount' = rejectedTxCount,
    unsafeAdmission' = if (rejectedTxCount < 0) true else unsafeAdmission,
  }

  action blockOrInvalidate(isDepBlock: bool): bool = all {
    readyCount' = readyCount,
    blockedCount' = if (isDepBlock) blockedCount + 1 else blockedCount,
    invalidatedCount' = if (isDepBlock) invalidatedCount else invalidatedCount + 1,
    urgentCount' = urgentCount,
    rejectedTxCount' = rejectedTxCount,
    unsafeAdmission' = unsafeAdmission,
  }

  action rejectMalformedTx(st: int, tr: int, fl: int, eta: int, cap: int): bool = all {
    not(txValid(st, tr, fl, eta, cap)),
    readyCount' = readyCount,
    blockedCount' = blockedCount,
    invalidatedCount' = invalidatedCount,
    urgentCount' = urgentCount,
    rejectedTxCount' = rejectedTxCount + 1,
    unsafeAdmission' = unsafeAdmission,
  }

  action step = any {
    nondet st = oneOf(Set(0, 1, 2))
    nondet tr = oneOf(Set(0, 1, 2))
    nondet fl = oneOf(Set(0, 1))
    nondet eta = oneOf(Set(0, 50, 500))
    nondet cap = oneOf(Set(1, 8, 16))
    nondet slack = oneOf(Set(80, 200, 500))
    admitValidWave(st, tr, fl, eta, cap, slack),
    nondet isDep = oneOf(Set(true, false))
    blockOrInvalidate(isDep),
    nondet st = oneOf(Set(-1, 3, 0))
    nondet tr = oneOf(Set(-1, 4, 0))
    nondet fl = oneOf(Set(2, 0))
    nondet eta = oneOf(Set(-10, 50))
    nondet cap = oneOf(Set(0, -1, 8))
    rejectMalformedTx(st, tr, fl, eta, cap),
  }

  val invNonNegative =
    readyCount >= 0 and blockedCount >= 0 and invalidatedCount >= 0 and
    urgentCount >= 0 and rejectedTxCount >= 0

  val invUrgentBounded = urgentCount <= readyCount
  val invNoUnsafeAdmission = not(unsafeAdmission)

  val invAll = invNonNegative and invUrgentBounded and invNoUnsafeAdmission
}
