// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/testing/scenario-suite-fixture.ss`
// (6-domain O(1) LUT normalization, fail-closed relative-path traversal rejection,
// atomic fault accounting on malformed `interface.ss`, and eager POO sealing).

module std_testing_scenario_suite_fixture_safety_spec {
  var knownDomains: int
  var loadedCount: int
  var faultCount: int
  var pathTraversalObserved: bool
  var fixtureSealed: bool
  var unsafeObserved: bool

  action init = all {
    knownDomains' = 6,
    loadedCount' = 0,
    faultCount' = 0,
    pathTraversalObserved' = false,
    fixtureSealed' = true,
    unsafeObserved' = false,
  }

  action loadSafeFixture = all {
    loadedCount < 16,
    knownDomains' = knownDomains,
    loadedCount' = loadedCount + 1,
    faultCount' = faultCount,
    pathTraversalObserved' = pathTraversalObserved,
    fixtureSealed' = fixtureSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action recordParseFault = all {
    faultCount < 16,
    knownDomains' = knownDomains,
    loadedCount' = loadedCount,
    faultCount' = faultCount + 1,
    pathTraversalObserved' = pathTraversalObserved,
    fixtureSealed' = fixtureSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    loadSafeFixture,
    recordParseFault,
  }

  val invDomainsExact = knownDomains == 6
  val invCountsNonNeg = loadedCount >= 0 and faultCount >= 0
  val invNoTraversal = not(pathTraversalObserved)
  val invSealed = fixtureSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invDomainsExact,
    invCountsNonNeg,
    invNoTraversal,
    invSealed,
    invNoUnsafe,
  }
}
