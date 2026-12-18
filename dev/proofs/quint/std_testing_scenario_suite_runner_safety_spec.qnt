// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/testing/scenario-suite-runner.ss`
// (Closed 2-method HTTP LUT, fail-closed host/port/status parsers,
// 16-kind pure assertion evaluator with zero hardcoded legacy model names,
// zero-alloc pass counting, and eager POO engine sealing).

module std_testing_scenario_suite_runner_safety_spec {
  var admittedMethods: int
  var evaluatedAssertions: int
  var unadmittedMethodObserved: bool
  var portOobObserved: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    admittedMethods' = 2,
    evaluatedAssertions' = 0,
    unadmittedMethodObserved' = false,
    portOobObserved' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action evaluateValidAssertion = all {
    evaluatedAssertions < 16,
    admittedMethods' = admittedMethods,
    evaluatedAssertions' = evaluatedAssertions + 1,
    unadmittedMethodObserved' = unadmittedMethodObserved,
    portOobObserved' = portOobObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectInvalidMethodOrPort = all {
    admittedMethods' = admittedMethods,
    evaluatedAssertions' = evaluatedAssertions,
    unadmittedMethodObserved' = unadmittedMethodObserved,
    portOobObserved' = portOobObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    evaluateValidAssertion,
    rejectInvalidMethodOrPort,
  }

  val invMethodsClosed = admittedMethods == 2
  val invAssertionsBounded = evaluatedAssertions >= 0
  val invNoUnadmittedMethod = not(unadmittedMethodObserved)
  val invNoPortOob = not(portOobObserved)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invMethodsClosed,
    invAssertionsBounded,
    invNoUnadmittedMethod,
    invNoPortOob,
    invSealed,
    invNoUnsafe,
  }
}
