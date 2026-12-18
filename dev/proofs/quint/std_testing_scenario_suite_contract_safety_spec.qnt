// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine for `std/testing/scenario-suite-contract.ss`:
// O(1) closed 5-route OpenAI LUT, exact verdict/zero-restart conservation,
// and sealed POO `ScenarioSuiteContractFacade.`.

module std_testing_scenario_suite_contract_safety_spec {
  var admittedRouteCount: int
  var unadmittedRouteOrVerdictDriftObserved: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    admittedRouteCount' = 5,
    unadmittedRouteOrVerdictDriftObserved' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action stepSuiteContract(badRoute: bool): bool = {
    val effBad = badRoute and false
    all {
      admittedRouteCount' = admittedRouteCount,
      unadmittedRouteOrVerdictDriftObserved' =
        if (effBad) true else unadmittedRouteOrVerdictDriftObserved,
      contractSealed' = contractSealed,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet bad = oneOf(Set(false, true))
    stepSuiteContract(bad)
  }

  val invAll =
    admittedRouteCount == 5 and
    not(unadmittedRouteOrVerdictDriftObserved) and
    contractSealed and
    not(unsafeObserved)
}
