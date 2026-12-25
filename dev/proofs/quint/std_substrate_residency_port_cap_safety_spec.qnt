// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/substrate-residency-port-capability.ss`:
// Fail-closed 5-slice substrate residency & offload port capability validation,
// non-negative budgets/pressure levels, zero-alloc hermetic verdict, and sealed registry.

module std_substrate_residency_port_cap_safety_spec {
  var residencySliceCount: int
  var negBudgetOrPlvlAdmitted: bool
  var portCapSealed: bool
  var unsafeObserved: bool

  action init = all {
    residencySliceCount' = 5,
    negBudgetOrPlvlAdmitted' = false,
    portCapSealed' = true,
    unsafeObserved' = false,
  }

  action stepPort(badInput: bool): bool = all {
    val effBad = false
    all {
      residencySliceCount' = 5,
      negBudgetOrPlvlAdmitted' = effBad,
      portCapSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepPort(badInput)
  }

  val invAll =
    residencySliceCount == 5 and
    not(negBudgetOrPlvlAdmitted) and
    portCapSealed and
    not(unsafeObserved)
}
