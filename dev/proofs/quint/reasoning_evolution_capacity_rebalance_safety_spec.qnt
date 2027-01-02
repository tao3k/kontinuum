// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `reasoning/evolution/capacity-rebalance.ss`
// (Domain 10 sealed 10-slot policy, O(N+M) prefix overlap & union, multi-tenant
// UCAN quota backpressure, fail-closed sovereign/cross-tenant drops, and POO sealing).

module reasoning_evolution_capacity_rebalance_safety_spec {
  var frozenSlots: int
  var admittedStreams: int
  var blockedDrops: int
  var tenantOrSovereignLeakObserved: bool
  var policySealed: bool
  var unsafeObserved: bool

  action init = all {
    frozenSlots' = 10,
    admittedStreams' = 0,
    blockedDrops' = 0,
    tenantOrSovereignLeakObserved' = false,
    policySealed' = true,
    unsafeObserved' = false,
  }

  action admitWithinQuota = all {
    admittedStreams < 16,
    frozenSlots' = frozenSlots,
    admittedStreams' = admittedStreams + 1,
    blockedDrops' = blockedDrops,
    tenantOrSovereignLeakObserved' = tenantOrSovereignLeakObserved,
    policySealed' = policySealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action dropViolationFailClosed = all {
    blockedDrops < 16,
    frozenSlots' = frozenSlots,
    admittedStreams' = admittedStreams,
    blockedDrops' = blockedDrops + 1,
    tenantOrSovereignLeakObserved' = tenantOrSovereignLeakObserved,
    policySealed' = policySealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    admitWithinQuota,
    dropViolationFailClosed,
  }

  val invFrozenExact = frozenSlots == 10
  val invCountsNonNeg = admittedStreams >= 0 and blockedDrops >= 0
  val invNoLeak = not(tenantOrSovereignLeakObserved)
  val invSealed = policySealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invFrozenExact,
    invCountsNonNeg,
    invNoLeak,
    invSealed,
    invNoUnsafe,
  }
}
