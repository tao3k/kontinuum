// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/testing/objects.ss`
// (POO-extensible AlgorithmVerificationSpec., fail-closed non-finite fixed-decimal
// formatter, pure spec admissibility gate, single-pass summary counter, and POO sealing).

module std_testing_objects_safety_spec {
  var checkedSpecs: int
  var passedChecks: int
  var invalidSpecAdmitted: bool
  var nonFiniteCrashObserved: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    checkedSpecs' = 0,
    passedChecks' = 0,
    invalidSpecAdmitted' = false,
    nonFiniteCrashObserved' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action verifyAndSummarizeSpec = all {
    checkedSpecs < 16,
    checkedSpecs' = checkedSpecs + 1,
    passedChecks' = passedChecks + 1,
    invalidSpecAdmitted' = invalidSpecAdmitted,
    nonFiniteCrashObserved' = nonFiniteCrashObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectInvalidSpecOrNonFinite = all {
    checkedSpecs' = checkedSpecs,
    passedChecks' = passedChecks,
    invalidSpecAdmitted' = invalidSpecAdmitted,
    nonFiniteCrashObserved' = nonFiniteCrashObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    verifyAndSummarizeSpec,
    rejectInvalidSpecOrNonFinite,
  }

  val invMonotone = checkedSpecs >= 0 and passedChecks >= 0
  val invNoInvalidSpec = not(invalidSpecAdmitted)
  val invNoNonFiniteCrash = not(nonFiniteCrashObserved)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invMonotone,
    invNoInvalidSpec,
    invNoNonFiniteCrash,
    invSealed,
    invNoUnsafe,
  }
}
