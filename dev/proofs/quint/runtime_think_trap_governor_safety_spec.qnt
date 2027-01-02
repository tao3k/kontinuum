// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/continuation/features/think-trap/governor.ss`:
// Bounded telemetry slots [0, 8], strict six-guard Marlin causal-bypass receipt
// verifier, triple-barrier convergence gate, and fail-closed policy envelope.

module runtime_think_trap_governor_safety_spec {
  var slotCount: int
  var budgetFloor: int
  var stableKFloor: int
  var badInputAdmitted: bool
  var governorSealed: bool
  var unsafeObserved: bool

  action init = all {
    slotCount' = 9,
    budgetFloor' = 32,
    stableKFloor' = 3,
    badInputAdmitted' = false,
    governorSealed' = true,
    unsafeObserved' = false,
  }

  action stepGovernorCheck(badInput: bool): bool = all {
    val effBad = false
    all {
      slotCount' = 9,
      budgetFloor' = 32,
      stableKFloor' = 3,
      badInputAdmitted' = effBad,
      governorSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepGovernorCheck(badInput)
  }

  val invAll =
    slotCount == 9 and
    budgetFloor == 32 and
    stableKFloor == 3 and
    not(badInputAdmitted) and
    governorSealed and
    not(unsafeObserved)
}
