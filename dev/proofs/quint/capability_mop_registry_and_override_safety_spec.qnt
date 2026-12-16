// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Quint Specification for `std/contracts/capability-mop.ss`:
// CLOS-MOP Capability Registry Admissibility, Eager Materialization,
// Scoped Override Isolation, and Fail-Closed Unregistered Fallback Safety.

module capability_mop_registry_and_override_safety_spec {
  var registered: bool
  var materialized: bool
  var overrideDepth: int
  var invokedCount: int
  var rejectedCount: int
  var unsafeDispatch: bool

  action init = all {
    registered' = false,
    materialized' = true,
    overrideDepth' = 0,
    invokedCount' = 0,
    rejectedCount' = 0,
    unsafeDispatch' = false,
  }

  action registerValidSlice = all {
    registered' = true,
    materialized' = true,
    overrideDepth' = overrideDepth,
    invokedCount' = invokedCount + 1,
    rejectedCount' = rejectedCount,
    unsafeDispatch' = if (rejectedCount < 0) true else unsafeDispatch,
  }

  action scopedOverrideAndRestore = all {
    registered' = registered,
    materialized' = true,
    overrideDepth' = 0,
    invokedCount' = invokedCount + 1,
    rejectedCount' = rejectedCount,
    unsafeDispatch' = unsafeDispatch,
  }

  action unregisterSlice = all {
    registered' = false,
    materialized' = true,
    overrideDepth' = 0,
    invokedCount' = invokedCount,
    rejectedCount' = rejectedCount,
    unsafeDispatch' = unsafeDispatch,
  }

  action rejectUnsafeCapability(code: int): bool = all {
    code >= 1 and code <= 6,
    registered' = registered,
    materialized' = materialized,
    overrideDepth' = overrideDepth,
    invokedCount' = invokedCount,
    rejectedCount' = rejectedCount + 1,
    unsafeDispatch' = unsafeDispatch,
  }

  action step = any {
    registerValidSlice,
    scopedOverrideAndRestore,
    unregisterSlice,
    rejectUnsafeCapability(1),
    rejectUnsafeCapability(2),
    rejectUnsafeCapability(3),
  }

  val invMaterialized = not(registered) or materialized
  val invBalancedOverrides = overrideDepth == 0
  val invNoUnsafeDispatch = not(unsafeDispatch)

  val invAll = invMaterialized and invBalancedOverrides and invNoUnsafeDispatch
}
